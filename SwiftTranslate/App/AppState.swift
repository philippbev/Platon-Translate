import SwiftUI
import Translation
import Observation
import OSLog

private let logger = Logger(subsystem: "com.philippbev.SwiftTranslate", category: "AppState")

// MARK: - Download State

@available(macOS 26.0, *)
enum DownloadStatus: Equatable {
    case idle
    case checkingAvailability
    case downloading(pair: LangPair)
    case ready
    case failed(String)
}

// MARK: - Pack availability per pair

@available(macOS 26.0, *)
enum PackStatus: Equatable {
    case unknown
    case installed
    case notInstalled
    case downloading
    case failed
}

// MARK: - AppState

@available(macOS 26.0, *)
@Observable
@MainActor
final class AppState {

    // MARK: Translation state
    var sourceText = ""
    var translatedText = ""
    var sourceLang: SupportedLanguage = .english {
        didSet {
            defaults.set(sourceLang.id, forKey: "sourceLang")
            if !SupportedLanguage.supportedPairs.contains(LangPair(sourceLang.id, targetLang.id)) {
                targetLang = SupportedLanguage.validTargets(for: sourceLang).first ?? .german
                targetLangManuallySet = false
            }
            refreshSessionConfig()
        }
    }
    var targetLang: SupportedLanguage = .german {
        didSet {
            defaults.set(targetLang.id, forKey: "targetLang")
            targetLangManuallySet = true
            refreshSessionConfig()
        }
    }
    var isTranslating = false
    var showCopied = false
    var errorMessage: String? = nil
    /// Live session config for the current source→target pair — drives .translationTask in MenuBarView.
    /// Updated whenever sourceLang or targetLang changes so the session is recreated.
    private(set) var sessionConfig: TranslationSession.Configuration
    /// Bumped on every translate() call — .task(id:) in MenuBarView uses this as trigger.
    private(set) var translationRequestID = UUID()
    /// Text to translate, set atomically with translationRequestID.
    private(set) var pendingTranslationText = ""
    /// Snapshot of the language pair at request time.
    private(set) var pendingSourceLang: SupportedLanguage = .english
    private(set) var pendingTargetLang: SupportedLanguage = .german
    var manualLanguageSwap = false
    var detectedLang: SupportedLanguage? = nil
    var sourceLangLocked = false {
        didSet { defaults.set(sourceLangLocked, forKey: "sourceLangLocked") }
    }
    var targetLangManuallySet = false {
        didSet { defaults.set(targetLangManuallySet, forKey: "targetLangManuallySet") }
    }

    // MARK: Session state
    private(set) var activeSession: (any TranslationServing)?

    func sessionReady(_ session: any TranslationServing) {
        guard session.sourceLanguage == sessionConfig.source,
              session.targetLanguage == sessionConfig.target else { return }
        activeSession = session
    }

    func sessionEnded(_ session: any TranslationServing) {
        if activeSession === session { activeSession = nil }
    }

    /// Resolves the matching session at use time, with a bounded wait after a language change.
    func performPendingTranslation(requestID: UUID, sessionTimeout: Duration = .seconds(2)) async {
        guard !pendingTranslationText.isEmpty, isTranslating,
              translationRequestID == requestID else { return }
        defer {
            if Task.isCancelled && translationRequestID == requestID { isTranslating = false }
        }
        let text = pendingTranslationText
        let source = Locale.Language(identifier: pendingSourceLang.id)
        let target = Locale.Language(identifier: pendingTargetLang.id)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: sessionTimeout)

        while !Task.isCancelled && translationRequestID == requestID && isTranslating {
            if let session = activeSession,
               session.sourceLanguage == source, session.targetLanguage == target {
                do {
                    let result = try await session.translateText(text)
                    guard !Task.isCancelled, translationRequestID == requestID,
                          isTranslating else { return }
                    translationDidFinish(result)
                } catch {
                    guard !Task.isCancelled, translationRequestID == requestID,
                          isTranslating else { return }
                    translationDidFail(error)
                }
                return
            }
            if clock.now >= deadline {
                translationSessionUnavailable()
                return
            }
            do {
                try await Task.sleep(for: .milliseconds(50))
            } catch {
                break
            }
        }
        if translationRequestID == requestID { isTranslating = false }
    }

    // MARK: Download state
    var downloadStatus: DownloadStatus = .idle
    private(set) var prepareConfig: TranslationSession.Configuration? = nil
    private(set) var downloadRequestID = UUID()
    private var preparingDownloadRequestID: UUID?
    /// Per-pair pack status — populated by verifyLanguagePacks() and download flow
    var packStatus: [LangPair: PackStatus] = [:]
    /// Current download queue (pairs to download in order)
    private(set) var downloadQueue: [LangPair] = []
    private(set) var downloadQueueIndex: Int = 0
    /// 0.0 – 1.0, updated during download
    var downloadProgress: Double = 0
    /// Tracks pairs already signalled in the current download session to make pairReady() idempotent.
    private var downloadedPairsInCurrentSession: Set<LangPair> = []

    // MARK: Services
    let detector: any LanguageDetecting
    let history: any HistoryStoring
    private let packChecker: any LanguagePackChecking
    private static let detectionDebounceMs: Int = 300
    private static let autoTranslateDebounceMs: Int = 800
    private static let retriggerDebounceMs: Int = 300
    private static let copiedHideSeconds: Double = 2
    private static let langEN = "en"

    private var detectionDebounceTask: Task<Void, Never>?
    private var autoTranslateDebounceTask: Task<Void, Never>?
    private var activeTranslateTask: Task<Void, Never>?
    private var copiedHideTask: Task<Void, Never>?
    private var translationCache: [String: String] = [:]
    private var translationCacheOrder: [String] = []
    private let translationCacheLimit = 50
    static let maxInputLength = 5_000

    // MARK: Settings
    var autoTranslateOnPaste: Bool = true {
        didSet { defaults.set(autoTranslateOnPaste, forKey: "autoTranslateOnPaste") }
    }

    var autoTranslateWhileTyping = false {
        didSet { defaults.set(autoTranslateWhileTyping, forKey: "autoTranslateWhileTyping") }
    }

    var copyResultToClipboard: Bool = true {
        didSet { defaults.set(copyResultToClipboard, forKey: "copyResultToClipboard") }
    }

    var onboardingCompleted = false {
        didSet { OnboardingStore(defaults: defaults).hasCompleted = onboardingCompleted }
    }


    private let defaults: UserDefaults

    init(detector: any LanguageDetecting = LanguageDetector(),
         history: (any HistoryStoring)? = nil,
         packChecker: (any LanguagePackChecking)? = nil,
         defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.detector = detector
        self.history = history ?? HistoryStore(defaults: defaults)
        self.packChecker = packChecker ?? LanguagePackChecker()
        let source = SupportedLanguage.from(id: defaults.string(forKey: "sourceLang") ?? "en") ?? .english
        let storedTarget = SupportedLanguage.from(id: defaults.string(forKey: "targetLang") ?? "de") ?? .german
        let target = SupportedLanguage.validTargets(for: source).contains(storedTarget)
            ? storedTarget : SupportedLanguage.validTargets(for: source)[0]
        self.sourceLang = source
        self.targetLang = target
        self.sourceLangLocked = defaults.bool(forKey: "sourceLangLocked")
        self.targetLangManuallySet = defaults.bool(forKey: "targetLangManuallySet")
        self.autoTranslateOnPaste = defaults.object(forKey: "autoTranslateOnPaste") == nil
            || defaults.bool(forKey: "autoTranslateOnPaste")
        self.autoTranslateWhileTyping = defaults.bool(forKey: "autoTranslateWhileTyping")
        self.copyResultToClipboard = defaults.object(forKey: "copyResultToClipboard") == nil
            || defaults.bool(forKey: "copyResultToClipboard")
        self.onboardingCompleted = OnboardingStore(defaults: defaults).hasCompleted
        self.sessionConfig = TranslationSession.Configuration(
            source: Locale.Language(identifier: source.id),
            target: Locale.Language(identifier: target.id)
        )
    }

    private func refreshSessionConfig() {
        let config = TranslationSession.Configuration(
            source: Locale.Language(identifier: sourceLang.id),
            target: Locale.Language(identifier: targetLang.id)
        )
        guard sessionConfig != config else { return }
        activeSession = nil
        sessionConfig = config
    }

    /// Core pairs downloaded during onboarding — EN↔DE only.
    static let corePairs: [LangPair] = [LangPair("en", "de"), LangPair("de", "en")]

    // MARK: - Download

    /// Onboarding download: checks and downloads EN↔DE only.
    func startDownload() async {
        guard !isDownloading else { return }
        downloadRequestID = UUID()
        downloadStatus = .checkingAvailability
        downloadQueue = []
        downloadQueueIndex = 0
        downloadProgress = 0
        downloadedPairsInCurrentSession = []

        let requestID = downloadRequestID
        var missing: [LangPair] = []
        for pair in AppState.corePairs {
            let installed = await packChecker.isInstalled(pair)
            guard downloadRequestID == requestID else { return }
            guard !Task.isCancelled else {
                downloadStatus = .idle
                return
            }
            packStatus[pair] = installed ? .installed : .notInstalled
            if !installed { missing.append(pair) }
        }

        logger.debug("[Download] \(missing.count) core pairs need downloading")

        if missing.isEmpty {
            finishDownload()
            return
        }

        downloadQueue = missing
        downloadQueueIndex = 0
        triggerNextDownload()
    }

    /// Called by OnboardingView / SettingsView after the current pair's prepareTranslation() completes.
    func pairReady(_ pair: LangPair) {
        guard case .downloading(let currentPair) = downloadStatus,
              currentPair == pair else { return }
        guard downloadedPairsInCurrentSession.insert(pair).inserted else {
            logger.debug("[Download] Pair \(pair.key) already signalled — ignoring duplicate")
            return
        }
        logger.debug("[Download] Pair \(pair.key) ready")
        packStatus[pair] = .installed
        downloadQueueIndex += 1
        downloadProgress = downloadQueue.isEmpty ? 1.0 :
            Double(downloadQueueIndex) / Double(downloadQueue.count)

        if downloadQueueIndex >= downloadQueue.count {
            finishDownload()
        } else {
            triggerNextDownload()
        }
    }

    /// Called when all packages are ready.
    func finishDownload() {
        downloadProgress = 1.0
        downloadStatus = .ready
        downloadRequestID = UUID()
        prepareConfig = nil
        downloadedPairsInCurrentSession = []
    }

    func downloadFailed(_ error: Error) {
        if case .downloading(let pair) = downloadStatus { packStatus[pair] = .failed }
        downloadStatus = .failed(error.localizedDescription)
        downloadRequestID = UUID()
        prepareConfig = nil
        downloadedPairsInCurrentSession = []
    }

    private func triggerNextDownload() {
        guard downloadQueueIndex < downloadQueue.count else { return }
        let pair = downloadQueue[downloadQueueIndex]
        packStatus[pair] = .downloading
        downloadStatus = .downloading(pair: pair)
        downloadRequestID = UUID()
        prepareConfig = TranslationSession.Configuration(
            source: Locale.Language(identifier: pair.source),
            target: Locale.Language(identifier: pair.target)
        )
        logger.debug("[Download] Triggering download for \(pair.key)")
    }

    /// Download a single bidirectional pair from Settings (bypasses availability check).
    func downloadSinglePair(_ pair: LangPair) {
        guard !isDownloading else { return }
        downloadProgress = 0
        downloadedPairsInCurrentSession = []
        downloadQueue = [LangPair(pair.source, pair.target), LangPair(pair.target, pair.source)]
        downloadQueueIndex = 0
        triggerNextDownload()
    }

    var isDownloading: Bool {
        switch downloadStatus {
        case .checkingAvailability, .downloading: return true
        default: return false
        }
    }

    /// A single owner prepares each pair; stale or cancelled callbacks cannot advance the queue.
    func prepareDownload(using session: any TranslationServing) async {
        guard case .downloading(let pair) = downloadStatus,
              session.sourceLanguage == Locale.Language(identifier: pair.source),
              session.targetLanguage == Locale.Language(identifier: pair.target) else { return }
        let requestID = downloadRequestID
        guard preparingDownloadRequestID != requestID else { return }
        preparingDownloadRequestID = requestID
        defer {
            if preparingDownloadRequestID == requestID { preparingDownloadRequestID = nil }
        }
        do {
            try await session.prepareTranslation()
            guard downloadRequestID == requestID else { return }
            if Task.isCancelled {
                cancelDownload(pair: pair)
                return
            }
            let installed = await packChecker.isInstalled(pair)
            guard downloadRequestID == requestID else { return }
            if Task.isCancelled {
                cancelDownload(pair: pair)
                return
            }
            guard installed else {
                downloadFailed(NSError(
                    domain: "com.philippbev.SwiftTranslate", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: L("download.incomplete")]
                ))
                return
            }
            pairReady(pair)
        } catch {
            guard downloadRequestID == requestID else { return }
            if Task.isCancelled || error is CancellationError {
                cancelDownload(pair: pair)
                return
            }
            downloadFailed(error)
        }
    }

    private func cancelDownload(pair: LangPair) {
        packStatus[pair] = .notInstalled
        downloadStatus = .idle
        downloadRequestID = UUID()
        prepareConfig = nil
        downloadedPairsInCurrentSession = []
    }

    // MARK: - Translation

    func translate() {
        let text = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= AppState.maxInputLength else { return }
        guard !isTranslating else { return }

        isTranslating = true
        errorMessage = nil
        showCopied = false
        copiedHideTask?.cancel()

        activeTranslateTask?.cancel()
        activeTranslateTask = Task {
            // Language detection (async — must check cancellation after)
            if !manualLanguageSwap && !sourceLangLocked {
                if let detected = await detector.detect(text) {
                    guard !Task.isCancelled else { isTranslating = false; return }
                    // Only apply detected lang if it's a supported source
                    if SupportedLanguage.validTargets(for: detected).contains(targetLang) {
                        sourceLang = detected
                    } else if let firstValid = SupportedLanguage.validTargets(for: detected).first {
                        sourceLang = detected
                        if !targetLangManuallySet { targetLang = firstValid }
                    } else {
                        sourceLang = detected
                    }
                    if !targetLangManuallySet && targetLang == detected {
                        targetLang = detected == .english ? .german : .english
                        targetLangManuallySet = false
                    }
                }
            }
            guard !Task.isCancelled else { isTranslating = false; return }

            detectedLang = nil
            manualLanguageSwap = false

            // Cache hit
            let cacheKey = "\(sourceLang.id)>\(targetLang.id):\(text)"
            if let cached = translationCache[cacheKey] {
                translatedText = cached
                isTranslating = false
                if copyResultToClipboard {
                    writeToClipboard(cached)
                    showCopied = true
                    copiedHideTask?.cancel()
                    copiedHideTask = Task {
                        try? await Task.sleep(for: .seconds(AppState.copiedHideSeconds))
                        guard !Task.isCancelled else { return }
                        showCopied = false
                    }
                }
                return
            }

            pendingTranslationText = text
            pendingSourceLang = sourceLang
            pendingTargetLang = targetLang
            translationRequestID = UUID()
        }
    }

    /// Called while user types — debounced 300ms for detection, 800ms for auto-translate.
    func updateDetectedLang() {
        if sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            translatedText = ""
            detectedLang = nil
            return
        }

        if !manualLanguageSwap && !sourceLangLocked {
            detectionDebounceTask?.cancel()
            detectionDebounceTask = Task {
                try? await Task.sleep(for: .milliseconds(AppState.detectionDebounceMs))
                guard !Task.isCancelled else { return }
                if let detected = await detector.detect(sourceText),
                   !SupportedLanguage.validTargets(for: detected).isEmpty {
                    detectedLang = detected
                }
            }
        } else {
            detectedLang = nil
        }

        guard autoTranslateWhileTyping,
              !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        autoTranslateDebounceTask?.cancel()
        autoTranslateDebounceTask = Task {
            try? await Task.sleep(for: .milliseconds(AppState.autoTranslateDebounceMs))
            guard !Task.isCancelled else { return }
            translate()
        }
    }

    func translationDidFinish(_ result: String) {
        let cacheKey = "\(pendingSourceLang.id)>\(pendingTargetLang.id):\(pendingTranslationText)"
        // Remove existing entry for this key to avoid duplicate order entries.
        if let existing = translationCacheOrder.firstIndex(of: cacheKey) {
            translationCacheOrder.remove(at: existing)
        } else if translationCache.count >= translationCacheLimit,
                  let oldest = translationCacheOrder.first {
            translationCache.removeValue(forKey: oldest)
            translationCacheOrder.removeFirst()
        }
        translationCache[cacheKey] = result
        translationCacheOrder.append(cacheKey)
        translatedText = result
        isTranslating = false
        if copyResultToClipboard {
            writeToClipboard(result)
            showCopied = true
            copiedHideTask?.cancel()
            copiedHideTask = Task {
                try? await Task.sleep(for: .seconds(AppState.copiedHideSeconds))
                guard !Task.isCancelled else { return }
                showCopied = false
            }
        }
        history.add(HistoryEntry(
            source: pendingTranslationText, translation: result,
            from: pendingSourceLang, to: pendingTargetLang
        ))
        manualLanguageSwap = false

        if autoTranslateWhileTyping {
            let latestText = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !latestText.isEmpty && latestText != pendingTranslationText {
                autoTranslateDebounceTask?.cancel()
                autoTranslateDebounceTask = Task {
                    try? await Task.sleep(for: .milliseconds(AppState.retriggerDebounceMs))
                    guard !Task.isCancelled else { return }
                    translate()
                }
            }
        }
    }

    func translationDidFail(_ error: Error) {
        errorMessage = userFacingMessage(for: error)
        isTranslating = false
    }

    func translationSessionUnavailable() {
        errorMessage = L("error.session.unavailable")
        isTranslating = false
    }

    func swap() {
        guard !isTranslating else { return }
        guard SupportedLanguage.supportedPairs.contains(LangPair(targetLang.id, sourceLang.id)) else { return }
        // Capture both values first to avoid didSet side-effects during the swap
        let newSource = targetLang
        let newTarget = sourceLang
        Swift.swap(&sourceText, &translatedText)
        manualLanguageSwap = true
        targetLangManuallySet = false
        // Set both atomically: assign target first (no pair-validation side effect),
        // then source (didSet checks pair validity but newTarget is already correct)
        targetLang = newTarget
        targetLangManuallySet = false   // reset flag set by targetLang.didSet
        sourceLang = newSource
        manualLanguageSwap = true       // keep flag set correctly after sourceLang.didSet
    }

    func clear() {
        detectionDebounceTask?.cancel()
        autoTranslateDebounceTask?.cancel()
        activeTranslateTask?.cancel()
        copiedHideTask?.cancel()
        translationRequestID = UUID()
        pendingTranslationText = ""
        detectedLang = nil
        sourceText = ""
        translatedText = ""
        errorMessage = nil
        isTranslating = false
        showCopied = false
        translationCache.removeAll()
        translationCacheOrder.removeAll()
    }

    // MARK: - Private

    private func writeToClipboard(_ text: String) {
        guard !text.isEmpty, text.count <= AppState.maxInputLength else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func userFacingMessage(for error: Error) -> String {
        return L("error.translation.failed")
    }

    // MARK: - Language Pack Verification

    /// Called on app launch — checks core pairs only (EN↔DE).
    /// Re-triggers onboarding if core packs are missing.
    func verifyLanguagePacks() async {
        let requestID = downloadRequestID
        for pair in AppState.corePairs {
            let installed = await packChecker.isInstalled(pair)
            guard !Task.isCancelled, downloadRequestID == requestID else { return }
            packStatus[pair] = installed ? .installed : .notInstalled
        }
        let coreInstalled = packStatus[LangPair("en", "de")] == .installed &&
                            packStatus[LangPair("de", "en")] == .installed
        if !coreInstalled {
            onboardingCompleted = false
        }
    }

    /// Called from Settings to refresh status of all language pairs.
    func refreshAllPackStatus() async {
        for pair in SupportedLanguage.supportedPairs {
            let previousStatus = packStatus[pair]
            guard previousStatus != .downloading else { continue }
            let installed = await packChecker.isInstalled(pair)
            guard !Task.isCancelled else { return }
            // A download may complete while Apple's status query is in flight.
            guard packStatus[pair] == previousStatus else { continue }
            packStatus[pair] = installed ? .installed : .notInstalled
        }
    }
}
