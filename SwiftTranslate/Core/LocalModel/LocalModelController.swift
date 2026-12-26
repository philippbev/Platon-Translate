import AppKit
import Observation
import OSLog

private let logger = Logger(subsystem: "com.philippbev.SwiftTranslate", category: "LocalModel")

/// Owns the local model: remembers its folder, loads it at launch and keeps it loaded.
@Observable
@MainActor
final class LocalModelController: TextTranslating, SourceWordFinding {
    enum Status: Equatable {
        case notConfigured, loading, ready, failed
    }

    typealias Loader = (URL) async throws -> any TextGenerating

    private(set) var status: Status = .notConfigured
    private(set) var folderName: String?
    /// "Later" in the setup step. Reset once a model has been loaded.
    private(set) var setupSkipped: Bool
    /// Whether the panel should ask for the model folder before anything else.
    var needsSetup: Bool { !setupSkipped && (status == .notConfigured || status == .failed) }
    private var pipeline: LocalTranslationPipeline?
    private var loadTask: Task<Void, Never>?
    private let defaults: UserDefaults
    private let loader: Loader
    private let bookmarkKey = "localModelBookmark"
    private let skippedKey = "localModelSetupSkipped"

    let engine = TranslationEngine.gemma
    var isAvailable: Bool { status == .ready }

    init(defaults: UserDefaults = .standard,
         loader: @escaping Loader = { try await GemmaRuntime.load(from: $0) }) {
        self.defaults = defaults
        self.loader = loader
        self.setupSkipped = defaults.bool(forKey: skippedKey)
    }

    func loadSavedModel() {
        guard let data = defaults.data(forKey: bookmarkKey) else { return }
        do {
            var isStale = false
            let url = try URL(resolvingBookmarkData: data, options: .withSecurityScope,
                              relativeTo: nil, bookmarkDataIsStale: &isStale)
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

    func load(_ url: URL, saveBookmark: Bool) {
        let previous = loadTask
        previous?.cancel()
        pipeline = nil
        status = .loading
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

    func skipSetup() { setSetupSkipped(true) }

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

    /// The prompt format is specific to Gemma 4, so other models are rejected.
    static func validate(_ url: URL) throws {
        struct Config: Decodable { let model_type: String }
        let config = try JSONDecoder().decode(
            Config.self, from: Data(contentsOf: url.appending(path: "config.json")))
        guard config.model_type.hasPrefix("gemma4") else { throw CocoaError(.fileReadUnsupportedScheme) }
    }
}
