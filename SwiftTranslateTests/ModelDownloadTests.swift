import CryptoKit
import Foundation
import Testing
@testable import SwiftTranslate

/// Stands in for Hugging Face: serves files with Range support and can interrupt, damage or refuse.
private final class ServerStub: URLProtocol {
    struct Behavior {
        var files: [String: Data] = [:]
        /// The connection breaks once after this many bytes of a file.
        var breaksOnceAfter: [String: Int] = [:]
        var statusCode: Int?
        var ignoresRange = false
        /// Sends the first part of the weights and then nothing more.
        var hangs = false
        var requests: [(name: String, range: String?)] = []
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var behaviors: [String: Behavior] = [:]

    static func edit<T>(_ host: String, _ change: (inout Behavior) -> T) -> T {
        lock.withLock { change(&behaviors[host, default: Behavior()]) }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!, name = url.lastPathComponent, range = request.value(forHTTPHeaderField: "Range")
        let (behavior, cut) = Self.edit(url.host()!) { behavior in
            behavior.requests.append((name, range))
            return (behavior, behavior.breaksOnceAfter.removeValue(forKey: name))
        }
        let start = behavior.ignoresRange ? 0 : range.flatMap { Int($0.dropFirst(6).dropLast()) } ?? 0
        let status = behavior.statusCode ?? (start > 0 ? 206 : 200)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                                               headerFields: ["Content-Type": "application/octet-stream"])!,
                            cacheStoragePolicy: .notAllowed)
        guard status < 300, let data = behavior.files[name] else { return client!.urlProtocolDidFinishLoading(self) }
        let rest = data.dropFirst(start)
        if behavior.hangs, name == "weights" {
            client?.urlProtocol(self, didLoad: Data(rest.prefix(40_000)))
        } else if let cut {
            client?.urlProtocol(self, didLoad: Data(rest.prefix(cut)))
            // Without the pause, the loading system drops the data that came right before the error.
            Thread.sleep(forTimeInterval: 0.1)
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        } else {
            client?.urlProtocol(self, didLoad: Data(rest))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

@MainActor
@Suite("Model download")
final class ModelDownloadTests {
    private struct Generator: TextGenerating {
        func generate(instruction: String, content: String) async throws -> String { "x" }
    }

    private let preferences = TestDefaults()
    private let host = UUID().uuidString.lowercased() + ".test"
    private let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private let config = Data(#"{"model_type":"gemma4"}"#.utf8)
    private let weights = Data((0..<100_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    private var folder: URL { directory.appending(path: "model") }
    private var partial: URL { directory.appending(path: "model.download") }

    init() {
        ServerStub.edit(host) { [config, weights] in $0.files = ["config.json": config, "weights": weights] }
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    private func makeDownload(freeSpace: Int64? = nil) -> ModelDownloader {
        func file(_ name: String, _ data: Data) -> ModelPackage.File {
            .init(name: name, size: Int64(data.count), sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ServerStub.self]
        return ModelDownloader(package: ModelPackage(name: "model", source: URL(string: "https://\(host)/")!,
                                                     files: [file("config.json", config), file("weights", weights)]),
                               directory: directory, configuration: configuration,
                               freeSpace: { _ in freeSpace }, retryDelay: .milliseconds(1))
    }

    private func makeModel(_ download: ModelDownloader? = nil) -> LocalModelController {
        LocalModelController(defaults: preferences.store, memory: ModelMemory(used: { 0 }, release: {}),
                             download: download ?? makeDownload(), loader: { _ in Generator() })
    }

    private func finish(_ model: LocalModelController) async {
        await model.download.waitUntilFinished()
        await model.waitUntilLoaded()
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    /// Waits until the hanging server has delivered something.
    private func waitForData() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ((try? Data(contentsOf: partial.appending(path: "weights")))?.count ?? 0) == 0 {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test("Herunterladen richtet Gemma ein, auch nach einem Neustart")
    func downloadLoadsModel() async throws {
        let model = makeModel()
        model.skipSetup()
        model.startDownload()
        #expect(model.download.isActive)
        await finish(model)
        #expect(model.status == .ready && model.usesDownload && model.download.isInstalled && model.download.status == .idle)
        #expect(try Data(contentsOf: folder.appending(path: "weights")) == weights)
        #expect(!exists(partial))
        #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)

        let restarted = makeModel()
        restarted.loadSavedModel()
        await finish(restarted)
        #expect(restarted.status == .ready && restarted.usesDownload)
        #expect(ServerStub.edit(host) { $0.requests.count } == 2)

        restarted.unload()
        let unloaded = makeModel()
        unloaded.loadSavedModel()
        #expect(unloaded.status == .unloaded)
        unloaded.loadAgain()
        await finish(unloaded)
        #expect(unloaded.status == .ready)
    }

    @Test("Nach einer Unterbrechung geht es an derselben Stelle weiter")
    func continuesAfterInterruption() async throws {
        ServerStub.edit(host) { $0.breaksOnceAfter = ["weights": 40_000] }
        let model = makeModel()
        model.startDownload()
        await finish(model)
        #expect(model.status == .ready)
        #expect(ServerStub.edit(host) { $0.requests.map(\.range) } == [nil, nil, "bytes=40000-"])
        #expect(try Data(contentsOf: folder.appending(path: "weights")) == weights)
    }

    @Test("Ohne Range-Unterstützung beginnt die Datei von vorn")
    func startsOverWithoutRange() async throws {
        ServerStub.edit(host) { $0.breaksOnceAfter = ["weights": 40_000]; $0.ignoresRange = true }
        let model = makeModel()
        model.startDownload()
        await finish(model)
        #expect(model.status == .ready)
        #expect(try Data(contentsOf: folder.appending(path: "weights")) == weights)
    }

    @Test("Ein nicht erreichbarer Server meldet einen Fehler, ein neuer Versuch klappt")
    func serverFailure() async {
        ServerStub.edit(host) { $0.statusCode = 503 }
        let model = makeModel()
        model.startDownload()
        await finish(model)
        #expect(model.download.status == .failed(.connection))
        #expect(model.status == .notConfigured && model.needsSetup)
        ServerStub.edit(host) { $0.statusCode = nil }
        model.startDownload()
        await finish(model)
        #expect(model.status == .ready)
    }

    @Test("Eine beschädigte Datei wird nie verwendet und beim nächsten Versuch einzeln neu geladen")
    func damagedFile() async {
        ServerStub.edit(host) { [weights] in $0.files["weights"] = Data(weights.reversed()) }
        let model = makeModel()
        model.startDownload()
        await finish(model)
        #expect(model.download.status == .failed(.damaged))
        #expect(!exists(folder) && model.status == .notConfigured)
        ServerStub.edit(host) { [weights] in $0.files["weights"] = weights; $0.requests = [] }
        model.startDownload()
        await finish(model)
        #expect(model.status == .ready)
        #expect(ServerStub.edit(host) { $0.requests.map(\.name) } == ["weights"])
    }

    @Test("Zu wenig Speicherplatz fällt vor dem Download auf")
    func noSpace() async {
        let model = makeModel(makeDownload(freeSpace: ModelDownloader.reserve))
        model.startDownload()
        await finish(model)
        #expect(model.download.status == .failed(.noSpace(needed: model.download.package.size + ModelDownloader.reserve)))
        #expect(ServerStub.edit(host) { $0.requests.isEmpty })
    }

    @Test("Abbrechen entfernt die Reste und startet nach einem Neustart nicht von selbst")
    func cancelling() async throws {
        ServerStub.edit(host) { $0.hangs = true }
        let model = makeModel()
        model.startDownload()
        try await waitForData()
        model.cancelDownload()
        #expect(model.download.status == .idle)
        await finish(model)
        #expect(!exists(partial) && !exists(folder) && model.status == .notConfigured)

        let restarted = makeModel()
        restarted.loadSavedModel()
        #expect(!restarted.download.isActive)

        // Right after cancelling, it can start again.
        ServerStub.edit(host) { $0.hangs = false }
        model.startDownload()
        model.cancelDownload()
        model.startDownload()
        await finish(model)
        #expect(model.status == .ready)
    }

    @Test("Beenden während des Downloads: der nächste Start macht weiter")
    func continuesAfterRestart() async throws {
        try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
        try config.write(to: partial.appending(path: "config.json"))
        try weights.prefix(60_000).write(to: partial.appending(path: "weights"))
        preferences.store.set(true, forKey: "localModelDownloadPending")
        let model = makeModel()
        model.loadSavedModel()
        #expect(model.download.status == .downloading(received: Int64(config.count + 60_000)))
        await finish(model)
        #expect(model.status == .ready)
        #expect(ServerStub.edit(host) { $0.requests.map(\.range) } == ["bytes=60000-"])
    }

    @Test("Löschen entfernt das heruntergeladene Modell und fragt nicht gleich wieder danach")
    func deleting() async {
        let model = makeModel()
        model.startDownload()
        await finish(model)
        let state = AppState(localModel: model, defaults: preferences.store)
        state.deleteDownloadedModel()
        #expect(!exists(folder) && !model.download.isInstalled)
        #expect(model.status == .notConfigured && !model.needsSetup && !model.usesDownload)
        let restarted = makeModel()
        restarted.loadSavedModel()
        #expect(restarted.status == .notConfigured)
    }

    @Test("Ein gewählter Ordner bleibt beim Löschen unberührt und in Benutzung")
    func deletingKeepsChosenFolder() async throws {
        let chosen = directory.appending(path: "LM Studio")
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
        try config.write(to: chosen.appending(path: "config.json"))
        let model = makeModel()
        model.startDownload()
        await finish(model)
        model.load(chosen, saveBookmark: true)
        await model.waitUntilLoaded()
        #expect(model.status == .ready && !model.usesDownload && model.download.isInstalled)
        AppState(localModel: model, defaults: preferences.store).deleteDownloadedModel()
        #expect(!exists(folder) && exists(chosen.appending(path: "config.json")))
        #expect(model.status == .ready && model.folderName == "LM Studio")
    }

    @Test("Wer während des Downloads einen Ordner wählt, braucht den Download nicht mehr")
    func choosingFolderEndsDownload() async throws {
        ServerStub.edit(host) { $0.hangs = true }
        let chosen = directory.appending(path: "LM Studio")
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
        try config.write(to: chosen.appending(path: "config.json"))
        let model = makeModel()
        model.startDownload()
        try await waitForData()
        model.load(chosen, saveBookmark: true)
        await model.waitUntilLoaded()
        await model.download.waitUntilFinished()
        #expect(model.status == .ready && !model.usesDownload && model.download.status == .idle && !exists(partial))
    }

    @Test("Während des Downloads darf sich das Fenster schließen")
    func panelMayCloseWhileDownloading() async {
        ServerStub.edit(host) { $0.hangs = true }
        let model = makeModel()
        let state = AppState(localModel: model, defaults: preferences.store)
        #expect(state.keepsPanelOpen)
        model.startDownload()
        #expect(state.needsSetup && !state.keepsPanelOpen)
        // The language packs are next; Apple's dialog for them must not close the panel.
        model.skipSetup()
        #expect(state.keepsPanelOpen == state.needsLanguagePacks)
        model.resumeSetup()
        model.cancelDownload()
        await finish(model)
        #expect(state.keepsPanelOpen)
    }

    @Test("Alle Dateien von Gemma haben Größe und Prüfsumme")
    func gemmaPackage() {
        let package = ModelPackage.gemma
        #expect(package.files.allSatisfy { $0.size > 0 && $0.sha256.wholeMatch(of: #/[0-9a-f]{64}/#) != nil })
        #expect(Set(package.files.map(\.name)).count == package.files.count)
    }
}
