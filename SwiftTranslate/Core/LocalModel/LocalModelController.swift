import AppKit
import Observation
import OSLog

private let logger = Logger(subsystem: "com.philippbev.SwiftTranslate", category: "LocalModel")

/// The memory of the engine, separated from MLX for tests.
struct ModelMemory {
    let used: () -> Int
    /// Called on unloading: gives back what is kept for reuse, now and as soon as the model lets go of it.
    let release: () -> Void
}

/// Owns the local model: remembers its folder, loads it at launch and keeps it until the user unloads it.
@Observable
@MainActor
final class LocalModelController: TextTranslating, SourceWordFinding, WordReplacing {
    enum Status: Equatable {
        case notConfigured, loading, ready, unloaded, failed
    }

    typealias Loader = (URL) async throws -> any TextGenerating

    private(set) var status: Status = .notConfigured
    private(set) var folderName: String?
    /// "Later" in the setup step. Reset once a model has been loaded.
    private(set) var setupSkipped: Bool
    /// Whether the panel should ask for the model folder before anything else.
    var needsSetup: Bool { !setupSkipped && (status == .notConfigured || status == .failed) }
    let download: ModelDownloader
    /// Whether the app uses the model it downloaded itself, not a folder chosen by the user.
    private(set) var usesDownload: Bool
    private var pipeline: LocalTranslationPipeline?
    private var loadTask: Task<Void, Never>?
    private let defaults: UserDefaults
    private let loader: Loader
    private let bookmarkKey = "localModelBookmark"
    private let skippedKey = "localModelSetupSkipped"
    private let unloadedKey = "localModelUnloaded"
    private let usesDownloadKey = "localModelIsDownloaded"
    private let pendingDownloadKey = "localModelDownloadPending"
    private let memory: ModelMemory

    let engine = TranslationEngine.gemma
    var isAvailable: Bool { status == .ready }

    init(defaults: UserDefaults = .standard, memory: ModelMemory = GemmaRuntime.memory,
         download: ModelDownloader? = nil,
         loader: @escaping Loader = { try await GemmaRuntime.load(from: $0) }) {
        self.defaults = defaults
        self.memory = memory
        self.loader = loader
        self.download = download ?? ModelDownloader()
        self.setupSkipped = defaults.bool(forKey: skippedKey)
        self.usesDownload = defaults.bool(forKey: usesDownloadKey)
    }

    func loadSavedModel() {
        // The app was quit during the download.
        if defaults.bool(forKey: pendingDownloadKey) { startDownload() }
        if usesDownload {
            if defaults.bool(forKey: unloadedKey) {
                folderName = download.folder.lastPathComponent
                status = .unloaded
            } else {
                loadDownload()
            }
            return
        }
        guard let data = defaults.data(forKey: bookmarkKey) else { return }
        do {
            var isStale = false
            let url = try URL(resolvingBookmarkData: data, options: .withSecurityScope,
                              relativeTo: nil, bookmarkDataIsStale: &isStale)
            if defaults.bool(forKey: unloadedKey) {
                folderName = url.lastPathComponent
                status = .unloaded
                return
            }
            load(url, saveBookmark: isStale)
        } catch {
            logger.error("Model bookmark could not be resolved: \(error, privacy: .public)")
            status = .failed
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.message = L("model.choose.message")
        panel.prompt = L("model.choose.confirm")
        // The sandbox redirects NSHomeDirectory(), LM Studio stores models in the real home folder.
        if let home = getpwuid(getuid())?.pointee.pw_dir {
            panel.directoryURL = URL(fileURLWithPath: String(cString: home))
                .appending(path: ".lmstudio/models/lmstudio-community/gemma-4-E4B-it-MLX-4bit")
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url, saveBookmark: true)
    }

    // MARK: Download

    /// Downloads the model and loads it afterwards.
    func startDownload() {
        guard !download.isInstalled else { return loadDownload() }
        defaults.set(true, forKey: pendingDownloadKey)
        download.start { [weak self] in
            guard let self else { return }
            defaults.set(false, forKey: pendingDownloadKey)
            loadDownload()
        }
    }

    func cancelDownload() {
        defaults.set(false, forKey: pendingDownloadKey)
        download.cancel()
    }

    func loadDownload() { load(download.folder, saveBookmark: false, isDownload: true) }

    /// Deletes only the downloaded model. A folder chosen by the user stays as it is and in use.
    func deleteDownload() {
        if usesDownload {
            loadTask?.cancel()
            pipeline = nil
            status = .notConfigured
            folderName = nil
            setUsesDownload(false)
            defaults.set(false, forKey: unloadedKey)
            memory.release()
            // Whoever deletes the model does not want to be asked for it right away.
            setSetupSkipped(true)
        }
        download.delete()
    }

    private func setUsesDownload(_ uses: Bool) {
        usesDownload = uses
        defaults.set(uses, forKey: usesDownloadKey)
    }

    func load(_ url: URL, saveBookmark: Bool, isDownload: Bool = false) {
        let previous = loadTask
        previous?.cancel()
        pipeline = nil
        status = .loading
        defaults.set(false, forKey: unloadedKey)
        folderName = url.lastPathComponent
        loadTask = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            let hasScope = url.startAccessingSecurityScopedResource()
            defer { if hasScope { url.stopAccessingSecurityScopedResource() } }
            do {
                try Self.validate(url)
                let generator = try await loader(url)
                guard !Task.isCancelled else { return }
                if saveBookmark {
                    let data = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
                    defaults.set(data, forKey: bookmarkKey)
                }
                if isDownload {
                    defaults.removeObject(forKey: bookmarkKey)
                } else if download.status != .idle {
                    cancelDownload()
                }
                setUsesDownload(isDownload)
                pipeline = LocalTranslationPipeline(generator: generator)
                status = .ready
                setSetupSkipped(false)
            } catch {
                guard !Task.isCancelled else { return }
                logger.error("Loading the local model failed: \(error, privacy: .public)")
                status = .failed
            }
        }
    }

    /// Frees the memory. The chosen folder is kept; the model stays unloaded, also after a restart,
    /// until `loadAgain()`. A translation that is still running holds the model until it ends,
    /// so AppState cancels it first.
    func unload() {
        guard status == .ready else { return }
        defaults.set(true, forKey: unloadedKey)
        status = .unloaded
        pipeline = nil
        memory.release()
    }

    func loadAgain() {
        guard status == .unloaded else { return }
        defaults.set(false, forKey: unloadedKey)
        loadSavedModel()
    }

    /// Memory of the loaded model, e.g. "5,1 GB".
    var memoryText: String? {
        status == .ready ? Int64(memory.used()).formatted(.byteCount(style: .memory, allowedUnits: .gb)) : nil
    }

    func skipSetup() { setSetupSkipped(true) }
    func resumeSetup() { setSetupSkipped(false) }

    private func setSetupSkipped(_ skipped: Bool) {
        setupSkipped = skipped
        defaults.set(skipped, forKey: skippedKey)
    }

    func waitUntilLoaded() async { await loadTask?.value }

    func translate(_ request: TranslationRequest) async throws -> String {
        guard let pipeline else { throw LocalTranslationError.notLoaded }
        return try await pipeline.translate(request)
    }

    func sourceWord(for replaced: String, in request: TranslationRequest, translation: String) async throws -> String {
        guard let pipeline else { throw LocalTranslationError.notLoaded }
        return try await pipeline.sourceWord(for: replaced, in: request, translation: translation)
    }

    func alternatives(for selection: WordSelection, in request: TranslationRequest) async throws -> [String] {
        guard let pipeline else { throw LocalTranslationError.notLoaded }
        return try await pipeline.alternatives(for: selection, in: request)
    }

    func replacing(_ selection: WordSelection, with word: String, in request: TranslationRequest) async throws -> String {
        guard let pipeline else { throw LocalTranslationError.notLoaded }
        return try await pipeline.replacing(selection, with: word, in: request)
    }

    /// The prompt format is specific to Gemma 4, so other models are rejected.
    static func validate(_ url: URL) throws {
        struct Config: Decodable { let model_type: String }
        let config = try JSONDecoder().decode(
            Config.self, from: Data(contentsOf: url.appending(path: "config.json")))
        guard config.model_type.hasPrefix("gemma4") else { throw CocoaError(.fileReadUnsupportedScheme) }
    }
}
