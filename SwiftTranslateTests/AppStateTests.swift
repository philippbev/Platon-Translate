import AppKit
import Testing
@testable import SwiftTranslate

private struct StubDetector: LanguageDetecting {
    func detect(_ text: String) async -> SupportedLanguage? { nil }
}

private enum SessionError: Error { case failed }

@MainActor
private final class MutablePackChecker: LanguagePackChecking {
    var installed: Set<LangPair> = []
    var continuation: CheckedContinuation<Bool, Never>?
    var suspendsCheck = false

    func isInstalled(_ pair: LangPair) async -> Bool {
        if suspendsCheck {
            suspendsCheck = false
            return await withCheckedContinuation { continuation = $0 }
        }
        return installed.contains(pair)
    }
}

private struct StubPackChecker: LanguagePackChecking {
    var installed = true
    func isInstalled(_ pair: LangPair) async -> Bool { installed }
}

@MainActor
private final class StubSession: TranslationServing {
    let sourceLanguage: Locale.Language?
    let targetLanguage: Locale.Language?
    var texts: [String] = []
    var prepareCalls = 0
    var result = "Hallo"
    var failsPreparation = false
    var suspendsTranslation = false
    var suspendsPreparation = false
    var translationContinuation: CheckedContinuation<String, Error>?
    var preparationContinuation: CheckedContinuation<Void, Error>?

    init(_ source: String = "en", _ target: String = "de") {
        sourceLanguage = Locale.Language(identifier: source)
        targetLanguage = Locale.Language(identifier: target)
    }

    func translateText(_ text: String) async throws -> String {
        texts.append(text)
        if suspendsTranslation {
            return try await withCheckedThrowingContinuation { translationContinuation = $0 }
        }
        return result
    }

    func prepareTranslation() async throws {
        prepareCalls += 1
        if suspendsPreparation {
            try await withCheckedThrowingContinuation { preparationContinuation = $0 }
        }
        if failsPreparation { throw SessionError.failed }
    }
}

@MainActor
@Suite("AppState coordination")
struct AppStateTests {
    let preferences = TestDefaults()

    private func makeState() -> AppState {
        preferences.store.set(false, forKey: "copyResultToClipboard")
        // These tests exercise en → de; the first-launch default is covered separately.
        if preferences.store.string(forKey: "sourceLang") == nil {
            preferences.store.set("en", forKey: "sourceLang")
            preferences.store.set("de", forKey: "targetLang")
        }
        return AppState(detector: StubDetector(), packChecker: StubPackChecker(), defaults: preferences.store)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(2))
        while !condition() && clock.now < deadline { await Task.yield() }
        try #require(condition())
    }

    private func request(_ state: AppState, text: String = "Hello") async throws -> UUID {
        let previousID = state.translationRequestID
        state.sourceText = text
        state.translate()
        try await waitUntil { state.translationRequestID != previousID }
        return state.translationRequestID
    }

    @Test("Sprachwechsel verwendet die neue Sitzung")
    func languageChangeUsesNewSession() async throws {
        let state = makeState()
        let old = StubSession()
        state.sessionReady(old)
        state.sourceLang = .german
        #expect(state.activeSession == nil)
        let id = try await request(state, text: "Hallo")
        let translation = Task { await state.performPendingTranslation(requestID: id) }
        await Task.yield()
        let replacement = StubSession("de", "en")
        replacement.result = "Hello"
        state.sessionReady(replacement)
        await translation.value
        #expect(old.texts.isEmpty)
        #expect(replacement.texts == ["Hallo"])
        #expect(state.translatedText == "Hello")
        #expect(state.history.entries.first?.from == .german)
        #expect(!state.isTranslating)
    }

    @Test("Verspätete alte Sitzung wird nicht als neue Sitzung registriert")
    func staleSessionIsIgnored() {
        let state = makeState()
        let old = StubSession()
        state.sourceLang = .german
        state.sessionReady(old)
        #expect(state.activeSession == nil)
        let replacement = StubSession("de", "en")
        state.sessionReady(replacement)
        state.sessionEnded(old)
        #expect(state.activeSession === replacement)
    }

    @Test("Fehlende Sitzung beendet die Anfrage nach einem Zeitlimit")
    func sessionWaitTimesOut() async throws {
        let state = makeState()
        let id = try await request(state)
        await state.performPendingTranslation(requestID: id, sessionTimeout: .milliseconds(10))
        #expect(!state.isTranslating)
        #expect(state.errorMessage != nil)
        #expect(state.history.entries.isEmpty)
    }

    @Test("Nicht passendes Sprachpaar wartet ebenfalls nur bis zum Zeitlimit")
    func changedPairTimesOut() async throws {
        let state = makeState()
        let id = try await request(state)
        state.sourceLang = .german
        let replacement = StubSession("de", "en")
        state.sessionReady(replacement)
        await state.performPendingTranslation(requestID: id, sessionTimeout: .milliseconds(10))
        #expect(replacement.texts.isEmpty)
        #expect(!state.isTranslating)
        #expect(state.errorMessage != nil)
    }

    @Test("Löschen verwirft ein verspätetes Ergebnis und schützt die nächste Anfrage")
    func clearDiscardsLateResult() async throws {
        let state = makeState()
        let session = StubSession()
        session.suspendsTranslation = true
        state.sessionReady(session)
        let id = try await request(state)
        let translation = Task { await state.performPendingTranslation(requestID: id) }
        try await waitUntil { session.translationContinuation != nil }
        state.clear()
        let nextID = try await request(state, text: "Goodbye")
        session.translationContinuation?.resume(returning: "Hallo")
        await translation.value
        #expect(state.translationRequestID == nextID)
        #expect(state.isTranslating)
        #expect(state.translatedText.isEmpty)
        #expect(state.history.entries.isEmpty)
        state.clear()
    }

    @Test("Abbruch verwirft einen verspäteten Übersetzungsfehler")
    func cancellationDiscardsLateError() async throws {
        let state = makeState()
        let session = StubSession()
        session.suspendsTranslation = true
        state.sessionReady(session)
        let id = try await request(state)
        let translation = Task { await state.performPendingTranslation(requestID: id) }
        try await waitUntil { session.translationContinuation != nil }
        translation.cancel()
        session.translationContinuation?.resume(throwing: SessionError.failed)
        await translation.value
        #expect(state.errorMessage == nil)
        #expect(!state.isTranslating)
    }

    @Test("Downloadfehler erlaubt Wiederholung in beiden Richtungen")
    func failedDownloadCanRetry() async {
        let state = makeState()
        let pair = LangPair("en", "fr")
        let session = StubSession("en", "fr")
        session.failsPreparation = true
        state.downloadSinglePair(pair)
        await state.prepareDownload(using: session)
        #expect(state.packStatus[pair] == .failed)
        #expect(!state.isDownloading)
        #expect(state.prepareConfig == nil)
        state.downloadSinglePair(pair)
        session.failsPreparation = false
        await state.prepareDownload(using: session)
        #expect(state.packStatus[pair] == .installed)
        #expect(state.downloadQueueIndex == 1)
        await state.prepareDownload(using: StubSession("fr", "en"))
        #expect(state.downloadStatus == .ready)
        #expect(state.packStatus[LangPair("fr", "en")] == .installed)
        #expect(!state.onboardingCompleted)
    }

    @Test("Doppelte Rückmeldung und zweiter Download ersetzen die laufende Queue nicht")
    func queueCannotBeOverwritten() {
        let state = makeState()
        let pair = LangPair("en", "fr")
        state.downloadSinglePair(pair)
        state.downloadSinglePair(LangPair("en", "es"))
        #expect(state.downloadQueue == [pair, LangPair("fr", "en")])
        state.pairReady(LangPair("en", "es"))
        #expect(state.downloadQueueIndex == 0)
        state.pairReady(pair)
        state.pairReady(pair)
        #expect(state.downloadQueueIndex == 1)
    }

    @Test("Geschlossener Apple-Dialog ohne installierte Pakete erzeugt einen wiederholbaren Fehler")
    func preparationWithoutInstalledPacksFails() async {
        let state = AppState(detector: StubDetector(), packChecker: StubPackChecker(installed: false),
                             defaults: preferences.store)
        let pair = LangPair("en", "fr")
        state.downloadSinglePair(pair)
        await state.prepareDownload(using: StubSession("en", "fr"))
        #expect(state.packStatus[pair] == .failed)
        #expect(!state.isDownloading)
        #expect(state.downloadQueueIndex == 0)
        #expect(state.prepareConfig == nil)
        state.downloadSinglePair(pair)
        #expect(state.downloadStatus == .downloading(pair: pair))
    }

    @Test("Verspäteter Downloadfehler verändert die nächste Richtung nicht")
    func staleDownloadFailureIsIgnored() async throws {
        let state = makeState()
        let pair = LangPair("en", "fr")
        let session = StubSession("en", "fr")
        session.suspendsPreparation = true
        state.downloadSinglePair(pair)
        let preparation = Task { await state.prepareDownload(using: session) }
        try await waitUntil { session.preparationContinuation != nil }
        state.pairReady(pair)
        session.preparationContinuation?.resume(throwing: SessionError.failed)
        await preparation.value
        #expect(state.downloadStatus == .downloading(pair: LangPair("fr", "en")))
        #expect(state.packStatus[pair] == .installed)
    }

    @Test("Mehrere Fenster starten pro Richtung nur eine Vorbereitung")
    func onlyOnePreparationPerRequest() async throws {
        let state = makeState()
        let pair = LangPair("en", "fr")
        let owner = StubSession("en", "fr")
        owner.suspendsPreparation = true
        state.downloadSinglePair(pair)
        let preparation = Task { await state.prepareDownload(using: owner) }
        try await waitUntil { owner.preparationContinuation != nil }
        let duplicate = StubSession("en", "fr")
        await state.prepareDownload(using: duplicate)
        #expect(duplicate.prepareCalls == 0)
        owner.preparationContinuation?.resume()
        await preparation.value
        #expect(owner.prepareCalls == 1)
        #expect(state.downloadQueueIndex == 1)
    }

    @Test("Abgebrochener Download erzeugt keinen falschen Fehlerstatus")
    func cancelledDownloadIsIgnored() async throws {
        let state = makeState()
        let pair = LangPair("en", "fr")
        let session = StubSession("en", "fr")
        session.suspendsPreparation = true
        state.downloadSinglePair(pair)
        let preparation = Task { await state.prepareDownload(using: session) }
        try await waitUntil { session.preparationContinuation != nil }
        preparation.cancel()
        session.preparationContinuation?.resume(throwing: CancellationError())
        await preparation.value
        #expect(state.downloadStatus == .idle)
        #expect(state.packStatus[pair] == .notInstalled)
        #expect(state.prepareConfig == nil)
        #expect(state.downloadQueueIndex == 0)
    }

    @Test("Gespeichertes ungültiges Sprachpaar und unbekannte Sprache werden normalisiert")
    func storedLanguagesAreValidated() {
        preferences.store.set("fr", forKey: "sourceLang")
        preferences.store.set("de", forKey: "targetLang")
        let state = makeState()
        #expect(state.sourceLang == .french)
        #expect(state.targetLang == .english)
        #expect(state.sessionConfig.source == Locale.Language(identifier: "fr"))
        #expect(state.sessionConfig.target == Locale.Language(identifier: "en"))
        preferences.store.set("invalid", forKey: "sourceLang")
        let fallback = makeState()
        #expect(fallback.sourceLang == .english)
        #expect(fallback.sessionConfig.source == Locale.Language(identifier: "en"))
    }

    @Test("Erststart lädt beide fehlenden Richtungen und bleibt nach dem Neustart bereit")
    func firstRunThroughRestart() async throws {
        let checker = MutablePackChecker()
        preferences.store.set(false, forKey: "copyResultToClipboard")
        preferences.store.set("en", forKey: "sourceLang")
        preferences.store.set("de", forKey: "targetLang")
        let state = AppState(detector: StubDetector(), packChecker: checker, defaults: preferences.store)
        await state.verifyLanguagePacks()
        #expect(!state.onboardingCompleted)
        await state.startDownload()
        #expect(state.downloadQueue == AppState.corePairs)
        #expect(state.downloadStatus == .downloading(pair: LangPair("en", "de")))
        checker.installed.insert(LangPair("en", "de"))
        await state.prepareDownload(using: StubSession())
        #expect(state.downloadQueueIndex == 1)
        #expect(state.downloadProgress == 0.5)
        checker.installed.insert(LangPair("de", "en"))
        await state.prepareDownload(using: StubSession("de", "en"))
        #expect(state.downloadStatus == .ready)
        #expect(!state.onboardingCompleted)
        state.onboardingCompleted = true
        let restarted = AppState(detector: StubDetector(), packChecker: checker, defaults: preferences.store)
        await restarted.verifyLanguagePacks()
        #expect(restarted.onboardingCompleted)
        restarted.sessionReady(StubSession())
        let id = try await request(restarted)
        await restarted.performPendingTranslation(requestID: id)
        #expect(restarted.translatedText == "Hallo")
        #expect(restarted.history.entries.count == 1)
    }

    @Test("Vorhandene Sprachpakete werden beim Erststart nicht erneut vorbereitet")
    func installedCoreNeedsNoDownload() async {
        let state = makeState()
        await state.startDownload()
        #expect(state.downloadStatus == .ready)
        #expect(state.prepareConfig == nil)
        #expect(state.downloadQueue.isEmpty)
        #expect(!state.onboardingCompleted)
    }

    @Test("Eine vorhandene Richtung wird übersprungen")
    func oneMissingCoreDirection() async {
        let checker = MutablePackChecker()
        checker.installed.insert(LangPair("en", "de"))
        let state = AppState(packChecker: checker, defaults: preferences.store)
        await state.startDownload()
        #expect(state.downloadQueue == [LangPair("de", "en")])
        checker.installed.insert(LangPair("de", "en"))
        await state.prepareDownload(using: StubSession("de", "en"))
        #expect(state.downloadStatus == .ready)
        #expect(state.downloadProgress == 1)
    }

    @Test("Nach Entfernen der Sprachpakete wird die Einrichtung erneut erforderlich")
    func missingPackRequiresSetupAgain() async {
        preferences.store.set(true, forKey: "onboarding_completed_v1")
        let state = AppState(packChecker: StubPackChecker(installed: false), defaults: preferences.store)
        await state.verifyLanguagePacks()
        #expect(!state.onboardingCompleted)
        #expect(!OnboardingStore(defaults: preferences.store).hasCompleted)
    }

    @Test("Abgebrochene Verfügbarkeitsprüfung lässt die Einrichtung wieder starten")
    func cancelledAvailabilityCanRetry() async throws {
        let checker = MutablePackChecker()
        checker.suspendsCheck = true
        let state = AppState(packChecker: checker, defaults: preferences.store)
        let check = Task { await state.startDownload() }
        try await waitUntil { checker.continuation != nil }
        check.cancel()
        checker.continuation?.resume(returning: false)
        await check.value
        #expect(state.downloadStatus == .idle)
        await state.startDownload()
        #expect(state.downloadQueue == AppState.corePairs)
    }

    @Test("Ein verspäteter Status überschreibt keinen laufenden Download")
    func refreshCannotOverwriteDownload() async throws {
        let checker = MutablePackChecker()
        checker.suspendsCheck = true
        let state = AppState(packChecker: checker, defaults: preferences.store)
        let refresh = Task { await state.refreshAllPackStatus() }
        try await waitUntil { checker.continuation != nil }
        let pairs = SupportedLanguage.supportedPairs
        // Query iteration order is unspecified: start whichever pair is being queried.
        // Mark every pair as changed before releasing the suspended query.
        for pair in pairs { state.packStatus[pair] = .downloading }
        checker.continuation?.resume(returning: false)
        await refresh.value
        #expect(pairs.allSatisfy { state.packStatus[$0] == .downloading })
    }

    @Test("Einstellungen bleiben nach dem Neustart erhalten")
    func settingsPersist() {
        let state = makeState()
        state.sourceLang = .german
        state.sourceLangLocked = true
        state.autoTranslateOnPaste = false
        state.autoTranslateWhileTyping = true
        state.onboardingCompleted = true
        let reloaded = AppState(detector: StubDetector(), defaults: preferences.store)
        #expect(reloaded.sourceLang == .german)
        #expect(reloaded.targetLang == .english)
        #expect(reloaded.sourceLangLocked)
        #expect(!reloaded.autoTranslateOnPaste)
        #expect(reloaded.autoTranslateWhileTyping)
        #expect(!reloaded.copyResultToClipboard)
        #expect(reloaded.onboardingCompleted)
    }

    @Test("Ausgeschaltetes Übersetzen beim Tippen wirkt und bleibt nach dem Neustart aus")
    func typingSwitch() async throws {
        let state = makeState()
        state.autoTranslateWhileTyping = false
        let reloaded = AppState(detector: StubDetector(), defaults: preferences.store)
        #expect(!reloaded.autoTranslateWhileTyping)
        for state in [state, reloaded] {
            state.sourceText = "Hello"
            state.sourceTextChanged()
        }
        try await Task.sleep(for: .milliseconds(800))
        #expect(!state.isTranslating && !reloaded.isTranslating)
        reloaded.autoTranslateWhileTyping = true
        reloaded.sourceTextChanged()
        try await Task.sleep(for: .milliseconds(800))
        #expect(reloaded.isTranslating)
    }

    @Test("Textschrift ist zuerst New York, die Auswahl bleibt nach dem Neustart erhalten", arguments: TextFont.allCases)
    func textFont(font: TextFont) {
        let state = makeState()
        #expect(state.textFont == .newYork)
        state.textFont = font
        #expect(AppState(detector: StubDetector(), defaults: preferences.store).textFont == font)
    }

    @Test("Jede Textschrift ist eine eigene Schrift, die Höhe folgt ihr")
    func textFontMetrics() {
        let text = String(repeating: "Der Zug hat zehn Minuten Verspätung. ", count: 20)
        let fonts = TextFont.allCases.map { $0.font(for: text) }
        #expect(Set(fonts.map(\.fontName)).count == TextFont.allCases.count)
        for font in fonts {
            let lineHeight = NSLayoutManager().defaultLineHeight(for: font)
            let height = MultilineTextField.height(of: "Ein Wort", font: font, width: 285) - 2 * Theme.textInset.height
            #expect(abs(height - lineHeight) <= 1)
        }
    }
}
