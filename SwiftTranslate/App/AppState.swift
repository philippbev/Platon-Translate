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

/// What was translated by which engine, kept to compare later corrections against.
struct TranslationResult {
    let request: TranslationRequest
    let text: String
    let engine: TranslationEngine
}

/// The list below a word of the result.
struct WordChoice: Equatable {
    enum State: Equatable {
        case loading, unavailable
        /// Empty if the model found nothing.
        case options([String])
    }
    let selection: WordSelection
    var state: State
    var index = 0
    var options: [String] { if case .options(let options) = state { options } else { [] } }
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
                let targets = SupportedLanguage.validTargets(for: sourceLang)
                targetLang = targets.contains(chosenTarget) ? chosenTarget : targets.first ?? .german
            }
            refreshSessionConfig()
        }
    }
    var targetLang: SupportedLanguage = .german {
        didSet {
            defaults.set(targetLang.id, forKey: "targetLang")
            if targetLang != .english { chosenTarget = targetLang }
            refreshSessionConfig()
        }
    }
    /// Last target other than English. Other languages only translate into English,
    /// so this is what an English text goes back to afterwards.
    private var chosenTarget: SupportedLanguage {
        didSet { defaults.set(chosenTarget.id, forKey: "chosenTarget") }
    }
    let updater = Updater()
    var isTranslating = false
    /// The panel shows the history instead of the translator.
    var showsHistory = false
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
    private var pendingPreferences: [WordPreference] = []
    /// Text of the running translation; different input cancels it.
    private var textInTranslation = ""
    /// The result as the engine delivered it, before any manual correction.
    private(set) var lastResult: TranslationResult?
    /// Offered below the result after the user corrected a word. Never saved without confirmation.
    var suggestion: WordPreference?
    /// The open list of alternatives for a word of the result.
    private(set) var wordChoice: WordChoice?
    /// The result after a word was chosen from the list; the text view makes this change undoable.
    private(set) var swappedText: String?
    var manualLanguageSwap = false
    var sourceLangLocked = false {
        didSet { defaults.set(sourceLangLocked, forKey: "sourceLangLocked") }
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

    /// Tries the local model first. Apple translates while it is loading, if its packs are there, or after an error;
    /// for Apple, the matching session is resolved at use time with a bounded wait.
    func performPendingTranslation(requestID: UUID, sessionTimeout: Duration = .seconds(2)) async {
        guard !pendingTranslationText.isEmpty, isCurrent(requestID) else { return }
        defer {
            if Task.isCancelled && translationRequestID == requestID { isTranslating = false }
        }
        let request = TranslationRequest(text: pendingTranslationText, source: pendingSourceLang,
                                         target: pendingTargetLang, preferences: pendingPreferences)
        // Apple cannot step in without its language packs, so the text waits for the model.
        if localModel.status == .loading,
           !(await packChecker.isInstalled(LangPair(request.source.id, request.target.id))) {
            await localModel.waitUntilLoaded()
            guard !Task.isCancelled, isCurrent(requestID) else { return }
        }
        if localTranslator.isAvailable {
            do {
                let result = try await localTranslator.translate(request)
                guard !Task.isCancelled, isCurrent(requestID) else { return }
                translationDidFinish(result, engine: localTranslator.engine)
                return
            } catch {
                guard !Task.isCancelled, isCurrent(requestID) else { return }
                logger.error("Local translation failed, using Apple: \(error, privacy: .public)")
            }
        }

        let source = Locale.Language(identifier: request.source.id)
        let target = Locale.Language(identifier: request.target.id)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: sessionTimeout)

        while !Task.isCancelled && isCurrent(requestID) {
            if let session = activeSession,
               session.sourceLanguage == source, session.targetLanguage == target {
                let translator = AppleTranslator(session: session)
                do {
                    let result = try await translator.translate(request)
                    guard !Task.isCancelled, isCurrent(requestID) else { return }
                    translationDidFinish(result, engine: translator.engine)
                } catch {
                    guard !Task.isCancelled, isCurrent(requestID) else { return }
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

    private func isCurrent(_ requestID: UUID) -> Bool {
        translationRequestID == requestID && isTranslating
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
    let preferences: PreferenceStore
    let localModel: LocalModelController
    private let localTranslator: any TextTranslating
    private let sourceWordFinder: any SourceWordFinding
    private let wordReplacer: any WordReplacing
    private let packChecker: any LanguagePackChecking
    private static let correctionDebounceMs: Int = 900
    private static let autoTranslateDebounceMs: Int = 500
    /// How long a result must stand unchanged before it goes to the history and the clipboard.
    static let commitDelayMs: Int = 2_000
    private static let copiedHideSeconds: Double = 2
    private static let langEN = "en"

    private var autoTranslateDebounceTask: Task<Void, Never>?
    private var activeTranslateTask: Task<Void, Never>?
    private var copiedHideTask: Task<Void, Never>?
    private var correctionTask: Task<Void, Never>?
    private var clipboardTask: Task<Void, Never>?
    private var choiceTask: Task<Void, Never>?
    /// The text when a word was last offered to be remembered. A correction elsewhere is compared with it.
    private var lastCorrectedText: String?
    /// Earlier states of the shown result. Going back to one with ⌘Z is not a new correction.
    private var earlierTexts: Set<String> = []
    /// The word the engine had chosen, by the one that replaced it.
    private var swappedWords: [String: String] = [:]
    private var swappedRange: NSRange?
    private var commitTask: Task<Void, Never>?
    /// The source text the shown result belongs to; nil if the result is missing or outdated.
    private var resultSource: String?
    /// Results of a typing pause may be half sentences, so they are first only shown.
    private var isCommitted = true
    private var commitsImmediately = false
    private var changeCountAtResult = 0
    /// Last entry written after a typing pause or on closing. Continuing the same text replaces it,
    /// starting a new text does not.
    private var pausedEntry: HistoryEntry?
    /// The history entry of the shown result, so that corrections reach it too.
    private var committedEntry: HistoryEntry?
    private let pasteboard: NSPasteboard
    /// State of the clipboard after the current result was copied; nil if it was not copied.
    private var copiedChangeCount: Int?
    private static let clipboardDebounceMs: Int = 300
    private var translationCache: [String: String] = [:]
    private var translationCacheOrder: [String] = []
    private let translationCacheLimit = 50
    static let maxInputLength = 5_000
    private static var tooLongMessage: String { String(format: L("error.text.toolong %@"), maxInputLength.formatted()) }

    // MARK: Settings
    var autoTranslateOnPaste: Bool = true {
        didSet { defaults.set(autoTranslateOnPaste, forKey: "autoTranslateOnPaste") }
    }

    var autoTranslateWhileTyping = true {
        didSet { defaults.set(autoTranslateWhileTyping, forKey: "autoTranslateWhileTyping") }
    }

    var copyResultToClipboard: Bool = true {
        didSet { defaults.set(copyResultToClipboard, forKey: "copyResultToClipboard") }
    }

    /// Typeface of the original and the translation.
    var textFont = TextFont.newYork {
        didSet { defaults.set(textFont.rawValue, forKey: "textFont") }
    }

    /// Apple's language packs are only required while Gemma is not there to translate.
    var needsLanguagePacks: Bool {
        !onboardingCompleted && localModel.status != .ready && localModel.status != .loading
    }

    /// Language packs or the local model still need the user's attention.
    var needsSetup: Bool { needsLanguagePacks || localModel.needsSetup }

    /// An unfinished setup stays open, except while it only shows the download of the model: that takes minutes.
    var keepsPanelOpen: Bool { needsSetup && !(localModel.needsSetup && localModel.download.isActive) }

    var onboardingCompleted = false {
        didSet { OnboardingStore(defaults: defaults).hasCompleted = onboardingCompleted }
    }


    private let defaults: UserDefaults

    init(detector: any LanguageDetecting = LanguageDetector(),
         history: (any HistoryStoring)? = nil,
         packChecker: (any LanguagePackChecking)? = nil,
         localTranslator: (any TextTranslating & SourceWordFinding & WordReplacing)? = nil,
         localModel: LocalModelController? = nil,
         defaults: UserDefaults = .standard,
         pasteboard: NSPasteboard = .general) {
        self.defaults = defaults
        self.pasteboard = pasteboard
        let localModel = localModel ?? LocalModelController(defaults: defaults)
        self.localModel = localModel
        self.localTranslator = localTranslator ?? localModel
        self.sourceWordFinder = localTranslator ?? localModel
        self.wordReplacer = localTranslator ?? localModel
        self.preferences = PreferenceStore(defaults: defaults)
        self.detector = detector
        self.history = history ?? HistoryStore(defaults: defaults)
        self.packChecker = packChecker ?? LanguagePackChecker()
        // German → English is only the default as long as no direction has been saved.
        let isFirstLaunch = defaults.string(forKey: "sourceLang") == nil && defaults.string(forKey: "targetLang") == nil
        let source = isFirstLaunch ? .german
            : SupportedLanguage.from(id: defaults.string(forKey: "sourceLang") ?? "en") ?? .english
        let storedTarget = isFirstLaunch ? .english
            : SupportedLanguage.from(id: defaults.string(forKey: "targetLang") ?? "de") ?? .german
        let target = SupportedLanguage.validTargets(for: source).contains(storedTarget)
            ? storedTarget : SupportedLanguage.validTargets(for: source)[0]
        self.sourceLang = source
        self.targetLang = target
        self.chosenTarget = storedTarget != .english ? storedTarget
            : defaults.string(forKey: "chosenTarget").flatMap(SupportedLanguage.from) ?? .german
        self.sourceLangLocked = defaults.bool(forKey: "sourceLangLocked")
        self.autoTranslateOnPaste = defaults.object(forKey: "autoTranslateOnPaste") == nil
            || defaults.bool(forKey: "autoTranslateOnPaste")
        self.autoTranslateWhileTyping = defaults.object(forKey: "autoTranslateWhileTyping") == nil
            || defaults.bool(forKey: "autoTranslateWhileTyping")
        self.copyResultToClipboard = defaults.object(forKey: "copyResultToClipboard") == nil
            || defaults.bool(forKey: "copyResultToClipboard")
        self.textFont = defaults.string(forKey: "textFont").flatMap(TextFont.init) ?? .newYork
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

    /// - Parameter automatic: Started by a typing pause. The result is only shown at first and
    ///   reaches the history and the clipboard once the input has settled.
    func translate(automatic: Bool = false) {
        let text = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= AppState.maxInputLength else { return }
        autoTranslateDebounceTask?.cancel()
        if automatic && !isTranslating && text == resultSource { return }
        if isTranslating {
            if !automatic { commitsImmediately = true }
            guard text != textInTranslation else { return }
            cancelTranslation()
        }

        isTranslating = true
        commitsImmediately = !automatic
        commitTask?.cancel()
        textInTranslation = text
        dismissSuggestion()
        copiedChangeCount = nil
        errorMessage = nil
        showCopied = false
        copiedHideTask?.cancel()

        activeTranslateTask?.cancel()
        activeTranslateTask = Task {
            // Language detection (async — must check cancellation after). Whoever cancels this
            // task resets isTranslating itself; a late reset here would hit the next request.
            if !manualLanguageSwap && !sourceLangLocked {
                if let detected = await detector.detect(text) {
                    guard !Task.isCancelled else { return }
                    sourceLang = detected
                }
            }
            guard !Task.isCancelled else { return }

            manualLanguageSwap = false

            // Cache hit
            let relevant = preferences.relevant(for: text, from: sourceLang, to: targetLang)
            let engine = localTranslator.isAvailable ? localTranslator.engine : .apple
            let request = TranslationRequest(text: text, source: sourceLang, target: targetLang, preferences: relevant)
            if let cached = translationCache[Self.cacheKey(request, engine: engine)] {
                show(cached, for: request, engine: engine)
                return
            }

            pendingTranslationText = text
            pendingSourceLang = sourceLang
            pendingTargetLang = targetLang
            pendingPreferences = relevant
            translationRequestID = UUID()
        }
    }

    /// Called on every change of the source text.
    func sourceTextChanged() {
        let text = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        if isTranslating && text != textInTranslation { cancelTranslation() }
        autoTranslateDebounceTask?.cancel()
        if let pausedEntry, !text.hasPrefix(pausedEntry.source) { self.pausedEntry = nil }
        if text.isEmpty {
            commitTask?.cancel()
            translatedText = ""
            lastResult = nil
            resultSource = nil
            isCommitted = true
            errorMessage = nil
            dismissSuggestion()
            return
        }
        if text.count > AppState.maxInputLength {
            // The translation of an earlier text must not stand next to one that is not translated.
            commitTask?.cancel()
            translatedText = ""
            lastResult = nil
            resultSource = nil
            isCommitted = true
            errorMessage = Self.tooLongMessage
            dismissSuggestion()
            return
        }
        if errorMessage == Self.tooLongMessage { errorMessage = nil }
        if text == resultSource {
            if !isCommitted { scheduleCommit() }
            return
        }
        commitTask?.cancel()
        guard autoTranslateWhileTyping else { return }
        autoTranslateDebounceTask = Task {
            try? await Task.sleep(for: .milliseconds(AppState.autoTranslateDebounceMs))
            guard !Task.isCancelled else { return }
            translate(automatic: true)
        }
    }

    /// Frees the memory of the local model. Apple finishes a translation that is running.
    func unloadModel() {
        guard localModel.status == .ready else { return }
        let wasTranslating = isTranslating, automatic = !commitsImmediately
        correctionTask?.cancel()
        dismissWordChoice()
        if wasTranslating { cancelTranslation() }
        localModel.unload()
        if wasTranslating { translate(automatic: automatic) }
    }

    /// Deletes the model that the app downloaded, never a folder chosen by the user.
    func deleteDownloadedModel() {
        if localModel.usesDownload { unloadModel() }
        localModel.deleteDownload()
    }

    // MARK: - Showing and committing results

    private func show(_ result: String, for request: TranslationRequest, engine: TranslationEngine) {
        lastResult = TranslationResult(request: request, text: result, engine: engine)
        forgetCorrections()
        translatedText = result
        resultSource = request.text
        isTranslating = false
        isCommitted = false
        committedEntry = nil
        changeCountAtResult = pasteboard.changeCount
        if commitsImmediately { commitResult() } else { scheduleCommit() }
    }

    private func scheduleCommit() {
        commitTask?.cancel()
        commitTask = Task {
            try? await Task.sleep(for: .milliseconds(AppState.commitDelayMs))
            guard !Task.isCancelled else { return }
            commitResult(afterPause: true)
        }
    }

    /// Writes the finished result to the history and the clipboard, once per result.
    private func commitResult(afterPause: Bool = false) {
        guard !isCommitted, let request = lastResult?.request else { return }
        commitTask?.cancel()
        isCommitted = true
        let entry = HistoryEntry(source: request.text, translation: translatedText,
                                 from: request.source, to: request.target)
        if let pausedEntry { history.remove(pausedEntry.id) }
        history.add(entry)
        pausedEntry = afterPause ? entry : nil
        committedEntry = entry
        // Something the user copied in the meantime stays on the clipboard.
        if copyResultToClipboard && pasteboard.changeCount == changeCountAtResult { copyResult() }
    }

    /// Closing the panel means the input is finished.
    func panelClosed() {
        // A word that was just chosen is still put in.
        if wordChoice != nil { dismissWordChoice() }
        if isTranslating { commitsImmediately = true } else { commitResult(afterPause: true) }
    }

    func copyResult() {
        guard !translatedText.isEmpty else { return }
        writeToClipboard(translatedText)
        commitResult()
        showCopied = true
        copiedHideTask?.cancel()
        copiedHideTask = Task {
            try? await Task.sleep(for: .seconds(AppState.copiedHideSeconds))
            guard !Task.isCancelled else { return }
            showCopied = false
        }
    }

    private func cancelTranslation() {
        activeTranslateTask?.cancel()
        translationRequestID = UUID()
        pendingTranslationText = ""
        textInTranslation = ""
        isTranslating = false
    }

    /// Engine and preferences are part of the key, so neither a fallback result nor
    /// a result from before a preference changed is reused.
    private static func cacheKey(_ request: TranslationRequest, engine: TranslationEngine) -> String {
        let rules = engine == .apple ? [] : request.preferences.map { [$0.source, $0.replaced, $0.preferred].joined(separator: "\u{1F}") }
        return ([engine.rawValue, request.source.id, request.target.id] + rules + [request.text])
            .joined(separator: "\u{1E}")
    }

    func translationDidFinish(_ result: String, engine: TranslationEngine) {
        let request = TranslationRequest(text: pendingTranslationText, source: pendingSourceLang,
                                         target: pendingTargetLang, preferences: pendingPreferences)
        let cacheKey = Self.cacheKey(request, engine: engine)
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
        manualLanguageSwap = false
        show(result, for: request, engine: engine)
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
        guard SupportedLanguage.supportedPairs.contains(LangPair(targetLang.id, sourceLang.id)) else { return }
        prepareLanguageChange()
        // An outdated or missing translation cannot become the new source text.
        let text = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        let swapsTexts = !text.isEmpty && text == resultSource
        if swapsTexts {
            Swift.swap(&sourceText, &translatedText)
            lastResult = nil
            forgetCorrections()
            resultSource = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let newSource = targetLang
        let newTarget = sourceLang
        // Set both atomically: assign target first (no pair-validation side effect),
        // then source (didSet checks pair validity but newTarget is already correct)
        targetLang = newTarget
        sourceLang = newSource
        manualLanguageSwap = true
        if !swapsTexts { retranslate() }
    }

    /// nil = detect the source language automatically.
    func selectSource(_ language: SupportedLanguage?) {
        prepareLanguageChange()
        sourceLangLocked = language != nil
        manualLanguageSwap = false
        if let language { sourceLang = language }
        retranslate()
    }

    func selectTarget(_ language: SupportedLanguage) {
        prepareLanguageChange()
        targetLang = language
        retranslate()
    }

    private func prepareLanguageChange() {
        if isTranslating { cancelTranslation() }
        commitResult()
        dismissSuggestion()
    }

    private func retranslate() {
        resultSource = nil
        translate(automatic: true)
    }

    func showHistoryEntry(_ entry: HistoryEntry) {
        cancelTranslation()
        commitResult()
        lastResult = nil
        dismissSuggestion()
        forgetCorrections()
        errorMessage = nil
        sourceLang = entry.from
        targetLang = entry.to
        sourceText = entry.source
        translatedText = entry.translation
        resultSource = entry.source.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func clear() {
        autoTranslateDebounceTask?.cancel()
        activeTranslateTask?.cancel()
        copiedHideTask?.cancel()
        commitTask?.cancel()
        cancelTranslation()
        lastResult = nil
        resultSource = nil
        isCommitted = true
        dismissSuggestion()
        sourceText = ""
        translatedText = ""
        errorMessage = nil
        isTranslating = false
        showCopied = false
        translationCache.removeAll()
        translationCacheOrder.removeAll()
    }

    // MARK: - Learning

    /// Called when the user edits the result. Waits for a pause in typing before looking at the change.
    func resultEdited(_ text: String) {
        guard text != translatedText else { return }
        translatedText = text
        dismissSuggestion()
        guard let lastResult, !isTranslating else { return }
        saveCorrection(text)
        correctionTask = Task {
            try? await Task.sleep(for: .milliseconds(AppState.correctionDebounceMs))
            guard !Task.isCancelled else { return }
            await suggestPreference(for: lastResult, edited: text)
        }
    }

    /// Carries a changed result over to the clipboard and the history.
    private func saveCorrection(_ text: String) {
        if !isCommitted { scheduleCommit() }
        clipboardTask = Task {
            try? await Task.sleep(for: .milliseconds(AppState.clipboardDebounceMs))
            guard !Task.isCancelled else { return }
            copyCorrection(text)
            recordCorrection(text)
        }
    }

    func suggestPreference(for result: TranslationResult, edited: String) async {
        let language = result.request.target
        guard edited != result.text, !earlierTexts.contains(edited) else {
            lastCorrectedText = edited
            return
        }
        if let correction = CorrectionDetector.correction(from: result.text, to: edited, language: language) {
            await suggest(correction, in: result.request, translation: result.text, edited: edited,
                          range: CorrectionDetector.changedRange(from: result.text, to: edited))
        } else if let lastCorrectedText,
                  let correction = CorrectionDetector.correction(from: lastCorrectedText, to: edited, language: language) {
            await suggest(correction, in: result.request, translation: lastCorrectedText, edited: edited,
                          range: CorrectionDetector.changedRange(from: lastCorrectedText, to: edited))
        }
    }

    private func suggest(_ correction: WordCorrection, in request: TranslationRequest, translation: String,
                         edited: String, range: NSRange?) async {
        // If the model is unavailable or names a word that is not in the text, the user fills it in.
        var word = ""
        if localTranslator.isAvailable,
           let found = try? await sourceWordFinder.sourceWord(
            for: correction.replaced, in: request, translation: translation),
           found.count <= 60, PreferenceMatcher.matches(found, in: request.text) {
            word = found
        }
        guard !Task.isCancelled, translatedText == edited else { return }
        suggestion = WordPreference(source: word, replaced: correction.replaced, preferred: correction.preferred,
                                    from: request.source.id, to: request.target.id)
        lastCorrectedText = edited
        earlierTexts.insert(edited)
        swappedRange = range
    }

    /// The corrected words in the result, marked while the suggestion is offered.
    var correctedRange: NSRange? {
        suggestion == nil ? nil : swappedRange
    }

    private func forgetCorrections() {
        lastCorrectedText = nil
        earlierTexts = []
        swappedText = nil
        swappedWords = [:]
    }

    // MARK: - Alternatives

    /// Opens the list of alternatives for the selected word. Without Gemma, the list says so.
    func showAlternatives(for selected: NSRange) {
        dismissWordChoice()
        guard !isTranslating, !showsHistory, let request = shownRequest,
              let selection = WordSelection(selected, in: translatedText) else { return }
        guard localTranslator.isAvailable else {
            wordChoice = WordChoice(selection: selection, state: .unavailable)
            return
        }
        wordChoice = WordChoice(selection: selection, state: .loading)
        choiceTask = Task {
            let options = (try? await wordReplacer.alternatives(for: selection, in: request)) ?? []
            guard !Task.isCancelled, wordChoice?.selection == selection else { return }
            wordChoice?.state = .options(options)
        }
    }

    /// What the shown result is a translation of, also for one from the history.
    private var shownRequest: TranslationRequest? {
        if let lastResult { return lastResult.request }
        guard let resultSource, !resultSource.isEmpty else { return nil }
        return TranslationRequest(text: resultSource, source: sourceLang, target: targetLang)
    }

    func moveWordChoice(by offset: Int) {
        guard let choice = wordChoice, !choice.options.isEmpty else { return }
        wordChoice?.index = (choice.index + offset + choice.options.count) % choice.options.count
    }

    /// Puts the alternative into the result and offers to remember it.
    func chooseAlternative(_ index: Int? = nil) {
        guard let choice = wordChoice, let request = shownRequest,
              choice.options.indices.contains(index ?? choice.index) else { return }
        let selection = choice.selection, option = choice.options[index ?? choice.index]
        dismissSuggestion()
        choiceTask = Task {
            guard let text = try? await wordReplacer.replacing(selection, with: option, in: request),
                  !Task.isCancelled, translatedText == selection.translation, !isTranslating else { return }
            swappedText = text
            translatedText = text
            earlierTexts.formUnion([selection.translation, text])
            if lastResult != nil { saveCorrection(text) }
            let original = swappedWords.removeValue(forKey: selection.word.lowercased()) ?? selection.word
            swappedWords[option.lowercased()] = original
            let range = CorrectionDetector.changedRange(from: selection.translation, to: text)
            guard let correction = CorrectionDetector.correction(
                replacing: original, with: option, language: request.target) else { return }
            correctionTask = Task {
                await suggest(correction, in: request, translation: lastResult?.text ?? selection.translation,
                              edited: text, range: range)
            }
        }
    }

    func loadModelForAlternatives() {
        dismissWordChoice()
        localModel.loadAgain()
    }

    func dismissWordChoice() {
        choiceTask?.cancel()
        if wordChoice != nil { wordChoice = nil }
    }

    func confirmSuggestion() {
        guard let suggestion, preferences.save(suggestion) else { return }
        self.suggestion = nil
    }

    /// Replaces the copied result with its corrected version, unless something else was copied since.
    private func copyCorrection(_ text: String) {
        guard copyResultToClipboard, let copiedChangeCount,
              pasteboard.changeCount == copiedChangeCount else { return }
        writeToClipboard(text)
    }

    /// Updates the entry of a result that is already in the history, unless it was deleted there.
    private func recordCorrection(_ text: String) {
        guard isCommitted, !text.isEmpty, let old = committedEntry,
              history.entries.contains(where: { $0.id == old.id }) else { return }
        let entry = HistoryEntry(source: old.source, translation: text, from: old.from, to: old.to)
        history.remove(old.id)
        history.add(entry)
        if pausedEntry?.id == old.id { pausedEntry = entry }
        committedEntry = entry
    }

    func dismissSuggestion() {
        clipboardTask?.cancel()
        correctionTask?.cancel()
        dismissWordChoice()
        suggestion = nil
    }

    // MARK: - Private

    private func writeToClipboard(_ text: String) {
        guard !text.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        copiedChangeCount = pasteboard.changeCount
    }

    private func userFacingMessage(for error: Error) -> String {
        return L("error.translation.failed")
    }

    // MARK: - Language Pack Verification

    /// Called on app launch — checks core pairs only (EN↔DE).
    /// Re-triggers onboarding if core packs are missing; it is only shown without Gemma.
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
