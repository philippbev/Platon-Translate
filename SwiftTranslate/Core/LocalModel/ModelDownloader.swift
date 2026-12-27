import CryptoKit
import Foundation
import Observation
import OSLog

private let logger = Logger(subsystem: "com.philippbev.SwiftTranslate", category: "ModelDownload")

/// The files of a model at one fixed revision. The app accepts exactly these.
struct ModelPackage: Sendable {
    struct File: Sendable {
        let name: String
        let size: Int64
        let sha256: String
    }

    /// Name of the folder, the same as in LM Studio.
    let name: String
    let source: URL
    let files: [File]

    var size: Int64 { files.reduce(0) { $0 + $1.size } }
    var sizeText: String { size.formatted(.byteCount(style: .file)) }

    static let gemma = ModelPackage(
        name: "gemma-4-E4B-it-MLX-4bit",
        source: URL(string: "https://huggingface.co/lmstudio-community/gemma-4-E4B-it-MLX-4bit/resolve/ce713a0013bb7090305edfb8e3773a07ccae35c1/")!,
        files: [
            File(name: "config.json", size: 36_493,
                 sha256: "8b2b956fab049146585c693a08d1cd625cef8c84d8eb7ea556cf826d0565b92a"),
            File(name: "generation_config.json", size: 208,
                 sha256: "d4226bbe3117d2d253ba4609720ba82c6c4ce4627a9a6ae05387c78983ac03de"),
            File(name: "chat_template.jinja", size: 16_317,
                 sha256: "781d10940fbc44be40064b5d43a056fc486c84ceaa55538226368b57314132bf"),
            File(name: "tokenizer_config.json", size: 21_700,
                 sha256: "16f4a5a617a11af24b4bf474109800989e7d2b5b1ca22f73a561ec2398308e8d"),
            File(name: "tokenizer.json", size: 32_169_626,
                 sha256: "cc8d3a0ce36466ccc1278bf987df5f71db1719b9ca6b4118264f45cb627bfe0f"),
            File(name: "model.safetensors.index.json", size: 295_363,
                 sha256: "edfcf22ac78bded1b0518358c2672596f9267d361c433fad7e593f7238bc15cb"),
            File(name: "model-00001-of-00002.safetensors", size: 4_280_494_809,
                 sha256: "e58e5ed66324cdc0ce22f51d4d71a9b2db8c24f666278d1b71c3440a18c0f163"),
            File(name: "model-00002-of-00002.safetensors", size: 2_548_805_689,
                 sha256: "5ae9ab6d6e86dd4d8f7eb6957eb7ad151121431df3855516e89c185824d640cf")
        ])
}

/// Downloads a model into the app's own folder and deletes it there. It never touches any other folder.
/// An interrupted download continues where it stopped, also after a restart of the app.
@Observable
@MainActor
final class ModelDownloader {
    enum Status: Equatable {
        case idle
        case downloading(received: Int64)
        /// Everything has arrived and is compared with the known checksums.
        case checking
        case failed(Failure)
    }

    enum Failure: Error, Equatable {
        case connection, damaged, noSpace(needed: Int64), other
    }

    private(set) var status: Status
    private(set) var isInstalled: Bool
    let package: ModelPackage
    /// Exists only with a complete and checked model in it.
    let folder: URL
    private var partialFolder: URL { folder.appendingPathExtension("download") }
    private var task: Task<Void, Never>?
    private let configuration: URLSessionConfiguration
    private let freeSpace: (URL) -> Int64?
    private let retryDelay: Duration
    /// Left free on the disk, so the Mac does not run full.
    static let reserve: Int64 = 1_000_000_000
    private static let maxRetries = 3

    var isActive: Bool {
        switch status {
        case .downloading, .checking: true
        case .idle, .failed: false
        }
    }

    /// 0 to 1 while downloading.
    var progress: Double? {
        guard case .downloading(let received) = status else { return nil }
        return Double(received) / Double(package.size)
    }

    init(package: ModelPackage = .gemma, directory: URL = ModelDownloader.defaultDirectory,
         configuration: URLSessionConfiguration = .ephemeral,
         freeSpace: @escaping (URL) -> Int64? = ModelDownloader.freeSpace, retryDelay: Duration = .seconds(5),
         status: Status = .idle) {
        self.package = package
        self.folder = directory.appending(path: package.name)
        self.configuration = configuration
        self.freeSpace = freeSpace
        self.retryDelay = retryDelay
        self.status = status
        self.isInstalled = FileManager.default.fileExists(atPath: directory.appending(path: package.name).path)
    }

    nonisolated static var defaultDirectory: URL { .applicationSupportDirectory.appending(path: "Platon Translate/Models") }

    nonisolated static func freeSpace(at url: URL) -> Int64? {
        try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
    }

    func start(onFinish: @escaping @MainActor () -> Void) {
        guard !isActive, !isInstalled else { return }
        status = .downloading(received: receivedBytes)
        let previous = task
        task = Task {
            await previous?.value
            // Otherwise the Mac goes to sleep in the middle of it.
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Downloading the model")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                try await install()
                status = .idle
                isInstalled = true
                onFinish()
            } catch {
                guard !Task.isCancelled else { return }
                logger.error("Downloading the model failed: \(error, privacy: .public)")
                status = .failed(Self.failure(for: error))
            }
        }
    }

    /// Stops the download and removes what has arrived so far.
    func cancel() {
        let running = task
        running?.cancel()
        status = .idle
        let partialFolder = partialFolder
        // The running download may still be writing.
        task = Task {
            await running?.value
            try? FileManager.default.removeItem(at: partialFolder)
        }
    }

    func delete() {
        do {
            try FileManager.default.removeItem(at: folder)
        } catch {
            logger.error("Deleting the model failed: \(error, privacy: .public)")
        }
        isInstalled = FileManager.default.fileExists(atPath: folder.path)
    }

    func waitUntilFinished() async { await task?.value }

    // MARK: - Download

    private var receivedBytes: Int64 {
        package.files.reduce(0) { $0 + min(Self.size(of: partialFolder.appending(path: $1.name)), $1.size) }
    }

    private func install() async throws {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: partialFolder, withIntermediateDirectories: true)
        // The model can be downloaded again, so it does not belong in a backup.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excluded = partialFolder
        try? excluded.setResourceValues(values)

        let needed = package.size - receivedBytes + Self.reserve
        if let free = freeSpace(partialFolder), free < needed { throw Failure.noSpace(needed: needed) }

        for file in package.files { try await download(file) }

        status = .checking
        for file in package.files {
            let url = partialFolder.appending(path: file.name)
            guard try await Self.sha256(of: url) == file.sha256 else {
                // The next attempt only downloads this file again.
                try FileManager.default.removeItem(at: url)
                throw Failure.damaged
            }
        }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: partialFolder, to: folder)
    }

    private func download(_ file: ModelPackage.File) async throws {
        let url = partialFolder.appending(path: file.name)
        if Self.size(of: url) > file.size { try FileManager.default.removeItem(at: url) }
        var failures = 0
        while Self.size(of: url) < file.size {
            let start = Self.size(of: url)
            let others = receivedBytes - start
            do {
                try await FileTransfer(target: url, start: start, size: file.size) { [weak self] written in
                    Task { @MainActor in
                        guard let self, case .downloading = self.status else { return }
                        self.status = .downloading(received: others + written)
                    }
                }.run(package.source.appending(path: file.name), configuration: configuration)
            } catch let error as URLError where error.code != .cancelled {
                // Several gigabytes take a while, so short interruptions are normal.
                failures = Self.size(of: url) > start ? 1 : failures + 1
                guard failures <= Self.maxRetries else { throw error }
                try await Task.sleep(for: retryDelay * failures)
            }
        }
        status = .downloading(received: receivedBytes)
    }

    private nonisolated static func size(of url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    private nonisolated static func sha256(of url: URL) async throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while try autoreleasepool(invoking: {
            guard let data = try handle.read(upToCount: 8 << 20), !data.isEmpty else { return false }
            hasher.update(data: data)
            return true
        }) { try Task.checkCancellation() }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func failure(for error: Error) -> Failure {
        if let failure = error as? Failure { return failure }
        if error is URLError { return .connection }
        if (error as? CocoaError)?.code == .fileWriteOutOfSpace { return .noSpace(needed: reserve) }
        return .other
    }
}

/// One request that appends to a file. Continues an earlier part if the server allows it.
private final class FileTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    // Only used on the session's serial delegate queue once the transfer has started.
    private let target: URL
    private let start: Int64
    private let size: Int64
    private let onProgress: @Sendable (Int64) -> Void
    private var handle: FileHandle?
    private var written: Int64
    private var lastReport = ContinuousClock.now
    private var failure: Error?
    private var continuation: CheckedContinuation<Void, Error>?

    init(target: URL, start: Int64, size: Int64, onProgress: @escaping @Sendable (Int64) -> Void) {
        self.target = target
        self.start = start
        self.size = size
        self.written = start
        self.onProgress = onProgress
    }

    func run(_ url: URL, configuration: URLSessionConfiguration) async throws {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        // Compressed answers would have other sizes and could not be continued.
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if start > 0 { request.setValue("bytes=\(start)-", forHTTPHeaderField: "Range") }
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                continuation = $0
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        do {
            switch (response as? HTTPURLResponse)?.statusCode {
            case 206 where start > 0:
                break
            case 200:
                written = 0
            default:
                throw URLError(.badServerResponse)
            }
            if !FileManager.default.fileExists(atPath: target.path) {
                try Data().write(to: target)
            }
            let handle = try FileHandle(forWritingTo: target)
            self.handle = handle
            try handle.truncate(atOffset: UInt64(written))
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do {
            guard written + Int64(data.count) <= size else { throw ModelDownloader.Failure.damaged }
            try handle?.write(contentsOf: data)
            written += Int64(data.count)
        } catch {
            failure = error
            dataTask.cancel()
            return
        }
        if lastReport.duration(to: .now) > .milliseconds(200) {
            lastReport = .now
            onProgress(written)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.close()
        // A connection that ends early without an error counts as an interruption.
        let error = failure ?? error ?? (written < size ? URLError(.networkConnectionLost) : nil)
        if let error { continuation?.resume(throwing: error) } else { continuation?.resume() }
        continuation = nil
    }
}
