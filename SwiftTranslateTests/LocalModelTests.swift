import AppKit
import Foundation
import Testing
@testable import SwiftTranslate

private struct NoDetection: LanguageDetecting {
    func detect(_ text: String) async -> SupportedLanguage? { nil }
}

private struct InstalledPacks: LanguagePackChecking {
    func isInstalled(_ pair: LangPair) async -> Bool { true }
}

private enum StubError: Error { case failed }

/// Waits for something the app does after a pause. A busy Mac can delay it well beyond that pause.
@MainActor
private func eventually(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    try #require(condition())
}

@MainActor
private final class StubLocal: TextTranslating, SourceWordFinding, WordReplacing {
    let engine = TranslationEngine.gemma
    var isAvailable = true
    var result: Result<String, Error> = .success("local")
    var word = "Termin"
    var requests: [TranslationRequest] = []
    var suspends = false
    var wasCancelled = false

    func translate(_ request: TranslationRequest) async throws -> String {
        requests.append(request)
        if suspends {
            do { try await Task.sleep(for: .seconds(30)) } catch { wasCancelled = true; throw error }
        }
        return try result.get()
    }

    func sourceWord(for replaced: String, in request: TranslationRequest, translation: String) async throws -> String { word }

    var options = ["meeting", "session"]
    func alternatives(for selection: WordSelection, in request: TranslationRequest) async throws -> [String] { options }
    func replacing(_ selection: WordSelection, with word: String, in request: TranslationRequest) async throws -> String {
        let plain = selection.plain(word), fitting = word.first.map { "aeiou".contains($0) } == true ? " an \(word)" : " a \(word)"
        return selection.replacingSentence(with: plain.contains(fitting) ? plain : selection.withOtherArticle(word) ?? plain)
    }
}

@MainActor
private final class AppleStub: TranslationServing {
    let sourceLanguage: Locale.Language? = Locale.Language(identifier: "de")
    let targetLanguage: Locale.Language? = Locale.Language(identifier: "en")
    var texts: [String] = []
    func translateText(_ text: String) async throws -> String { texts.append(text); return "apple" }
    func prepareTranslation() async throws {}
}

private func termin(_ preferred: String = "meeting") -> WordPreference {
    WordPreference(source: "Termin", replaced: "appointment", preferred: preferred, from: "de", to: "en")
}

@MainActor
@Suite("Engine selection, cancellation and cache")
struct EngineTests {
    let preferences = TestDefaults()
    private let local = StubLocal()
    private let apple = AppleStub()

    private func makeState() -> AppState {
        preferences.store.set(false, forKey: "copyResultToClipboard")
        let state = AppState(detector: NoDetection(), packChecker: InstalledPacks(),
                             localTranslator: local, defaults: preferences.store)
        state.sessionReady(apple)
        return state
    }

    /// Runs one translation; returns whether an engine was asked (false = cache hit).
    @discardableResult
    private func run(_ state: AppState, _ text: String) async throws -> Bool {
        let id = try await start(state, text)
        await state.performPendingTranslation(requestID: id ?? UUID())
        return id != nil
    }

    private func start(_ state: AppState, _ text: String) async throws -> UUID? {
        let previous = state.translationRequestID
        state.sourceText = text
        state.translate()
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while state.isTranslating && (state.translationRequestID == previous || state.pendingTranslationText != text) && ContinuousClock.now < deadline { await Task.yield() }
        return state.isTranslating && state.translationRequestID != previous ? state.translationRequestID : nil
    }

    @Test("Standardrichtung ist Deutsch → Englisch, gespeicherte Richtung bleibt")
    func defaultDirection() {
        #expect(makeState().sourceLang == .german)
        #expect(makeState().targetLang == .english)
        preferences.store.set("en", forKey: "sourceLang")
        preferences.store.set("fr", forKey: "targetLang")
        #expect(makeState().sourceLang == .english)
        #expect(makeState().targetLang == .french)
    }

    @Test("Geladenes Modell übersetzt, Apple bleibt unbenutzt")
    func localIsPreferred() async throws {
        let state = makeState()
        try await run(state, "Hallo")
        #expect(state.translatedText == "local")
        #expect(state.lastResult?.engine == .gemma)
        #expect(apple.texts.isEmpty)
    }

    @Test("Apple übersetzt, solange das Modell lädt; das Ergebnis bleibt danach stehen")
    func appleWhileLoading() async throws {
        let state = makeState()
        local.isAvailable = false
        try await run(state, "Hallo")
        #expect(state.translatedText == "apple")
        #expect(state.lastResult?.engine == .apple)
        local.isAvailable = true
        await Task.yield()
        #expect(state.translatedText == "apple")
        #expect(local.requests.isEmpty)
    }

    @Test("Apple übernimmt bei einem Modellfehler")
    func appleAfterFailure() async throws {
        let state = makeState()
        local.result = .failure(StubError.failed)
        try await run(state, "Hallo")
        #expect(state.translatedText == "apple")
        #expect(state.errorMessage == nil)
        #expect(!state.isTranslating)
    }

    @Test("Neue Eingabe und Löschen brechen ab, ohne dass Apple übernimmt", arguments: ["Neuer Text", ""])
    func inputCancels(newText: String) async throws {
        let state = makeState()
        local.suspends = true
        let id = try #require(try await start(state, "Hallo"))
        let task = Task { await state.performPendingTranslation(requestID: id) }
        while local.requests.isEmpty { await Task.yield() }
        state.sourceText = newText
        state.sourceTextChanged()
        #expect(!state.isTranslating)
        #expect(state.translationRequestID != id)
        task.cancel() // SwiftUI's .task(id:) does this when the request ID changes.
        await task.value
        #expect(local.wasCancelled)
        #expect(state.translatedText.isEmpty)
        #expect(apple.texts.isEmpty)
        #expect(state.history.entries.isEmpty)
    }

    @Test("Einfügen während einer Übersetzung startet den neuen Text")
    func pasteReplacesRunningRequest() async throws {
        let state = makeState()
        let first = try await start(state, "Hallo")
        let second = try await start(state, "Guten Tag")
        #expect(first != second)
        #expect(state.pendingTranslationText == "Guten Tag")
        state.sourceTextChanged() // The matching change notification must not cancel it again.
        #expect(state.isTranslating)
        state.clear()
    }

    @Test("Cache unterscheidet Engine und Vorlieben")
    func cacheKey() async throws {
        let state = makeState()
        local.isAvailable = false
        #expect(try await run(state, "Der Termin steht"))
        #expect(try await !run(state, "Der Termin steht"))
        local.isAvailable = true
        #expect(try await run(state, "Der Termin steht"))
        #expect(state.translatedText == "local")
        #expect(try await !run(state, "Der Termin steht"))
        state.preferences.save(termin())
        #expect(try await run(state, "Der Termin steht"))
        #expect(local.requests.last?.preferences.count == 1)
        state.preferences.save(WordPreference(source: "Kunde", replaced: "customer", preferred: "client", from: "de", to: "en"))
        #expect(try await !run(state, "Der Termin steht"), "An unrelated preference must not invalidate the cache")
        state.preferences.save(termin("session"))
        #expect(try await run(state, "Der Termin steht"))
    }

    @Test("Korrektur wird vorgeschlagen und erst nach Bestätigung gespeichert")
    func learning() async throws {
        let state = makeState()
        local.result = .success("I have an appointment tomorrow.")
        try await run(state, "Ich habe morgen einen Termin.")
        state.resultEdited("I have a meeting tomorrow.")
        await state.suggestPreference(for: try #require(state.lastResult), edited: "I have a meeting tomorrow.")
        #expect(state.suggestion?.source == "Termin")
        #expect(state.suggestion?.replaced == "appointment")
        #expect(state.suggestion?.preferred == "meeting")
        #expect(state.preferences.preferences.isEmpty)
        state.suggestion?.source = "Termine"
        state.confirmSuggestion()
        #expect(state.suggestion == nil)
        #expect(PreferenceStore(defaults: preferences.store).preferences.first?.source == "Termine")
    }

    @Test("Unpassendes Quellwort bleibt leer und Verwerfen speichert nichts")
    func suggestionWithoutSourceWord() async throws {
        let state = makeState()
        local.result = .success("I have an appointment tomorrow.")
        local.word = "Besprechung"
        try await run(state, "Ich habe morgen einen Termin.")
        state.resultEdited("I have a meeting tomorrow.")
        await state.suggestPreference(for: try #require(state.lastResult), edited: "I have a meeting tomorrow.")
        #expect(state.suggestion?.source == "")
        state.confirmSuggestion()
        #expect(state.suggestion != nil)
        state.dismissSuggestion()
        #expect(state.suggestion == nil)
        #expect(state.preferences.preferences.isEmpty)
    }

    private func until(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
    }

    private func swap(_ word: String, _ index: Int, in state: AppState) async throws {
        state.showAlternatives(for: (state.translatedText as NSString).range(of: word))
        try await until { state.wordChoice?.options.isEmpty == false }
        let before = state.translatedText
        state.chooseAlternative(index)
        try await until { state.translatedText != before && state.suggestion != nil }
    }

    @Test("Alternative wird eingesetzt und zum Merken angeboten, auch an einer zweiten Stelle")
    func swappingWords() async throws {
        let state = makeState()
        local.result = .success("I have an appointment tomorrow. The documents are on the table over there.")
        try await run(state, "Ich habe morgen einen Termin. Die Unterlagen liegen dort auf dem Tisch.")
        try await swap("appointment", 1, in: state)
        #expect(state.translatedText.hasPrefix("I have a session tomorrow."))
        #expect(state.suggestion?.replaced == "appointment" && state.suggestion?.preferred == "session")
        #expect(state.preferences.preferences.isEmpty)
        // The same word again: the rule still starts from the word the engine chose.
        local.options = ["meeting"]
        try await swap("session", 0, in: state)
        #expect(state.suggestion?.replaced == "appointment" && state.suggestion?.preferred == "meeting")
        state.confirmSuggestion()
        local.word = "Unterlagen"
        local.options = ["files"]
        try await swap("documents", 0, in: state)
        #expect(state.translatedText == "I have a meeting tomorrow. The files are on the table over there.")
        #expect(state.suggestion?.source == "Unterlagen")
        #expect(state.suggestion?.replaced == "document" && state.suggestion?.preferred == "file")
        let range = try #require(state.correctedRange)
        #expect((state.translatedText as NSString).substring(with: range) == "files")
        #expect(state.history.entries.map(\.translation).contains(state.translatedText) || state.history.entries.count == 1)
    }

    @Test("Auch getippte Korrekturen an zwei Stellen werden beide angeboten")
    func typedCorrectionsInTwoPlaces() async throws {
        let state = makeState()
        local.result = .success("I have an appointment tomorrow. The documents are on the table over there.")
        try await run(state, "Ich habe morgen einen Termin. Die Unterlagen liegen dort auf dem Tisch.")
        let result = try #require(state.lastResult)
        let first = "I have a meeting tomorrow. The documents are on the table over there."
        state.resultEdited(first)
        await state.suggestPreference(for: result, edited: first)
        #expect(state.suggestion?.preferred == "meeting")
        let second = first.replacingOccurrences(of: "documents", with: "files")
        state.resultEdited(second)
        await state.suggestPreference(for: result, edited: second)
        #expect(state.suggestion?.replaced == "document" && state.suggestion?.preferred == "file")
    }

    @Test("Widerrufen bietet das ursprüngliche Wort nicht zum Merken an")
    func undoIsNoCorrection() async throws {
        let state = makeState()
        let original = "I have an appointment tomorrow. The documents are on the table over there."
        local.result = .success(original)
        try await run(state, "Ich habe morgen einen Termin. Die Unterlagen liegen dort auf dem Tisch.")
        let result = try #require(state.lastResult)
        try await swap("appointment", 0, in: state)
        let first = state.translatedText
        local.options = ["files"]
        try await swap("documents", 0, in: state)
        for earlier in [first, original] {
            state.resultEdited(earlier)
            await state.suggestPreference(for: result, edited: earlier)
            #expect(state.suggestion == nil)
        }
        // A new correction afterwards is still offered.
        let typed = original.replacingOccurrences(of: "documents", with: "papers")
        state.resultEdited(typed)
        await state.suggestPreference(for: result, edited: typed)
        #expect(state.suggestion?.preferred == "paper")
    }

    @Test("Ohne Gemma erscheint ein Hinweis, Weitertippen schließt die Liste")
    func alternativesWithoutModel() async throws {
        let state = makeState()
        local.result = .success("I have an appointment.")
        try await run(state, "Ich habe einen Termin.")
        local.isAvailable = false
        state.showAlternatives(for: NSRange(location: 10, length: 11))
        #expect(state.wordChoice?.state == .unavailable)
        state.resultEdited("I have an x.")
        #expect(state.wordChoice == nil)
        state.showAlternatives(for: NSRange(location: 6, length: 1)) // a space
        #expect(state.wordChoice == nil)
    }

    @Test("Eine Übersetzung aus dem Verlauf hat auch Alternativen")
    func alternativesFromHistory() async throws {
        let state = makeState()
        state.showHistoryEntry(HistoryEntry(source: "Ich habe einen Termin.", translation: "I have an appointment.", from: .german, to: .english))
        try await swap("appointment", 0, in: state)
        #expect(state.translatedText == "I have a meeting.")
        #expect(state.suggestion?.replaced == "appointment")
    }

    @Test("Auswahl mit den Pfeiltasten läuft im Kreis")
    func movingInTheList() async throws {
        let state = makeState()
        local.result = .success("I have an appointment.")
        try await run(state, "Ich habe einen Termin.")
        state.showAlternatives(for: NSRange(location: 10, length: 11))
        try await until { state.wordChoice?.options.isEmpty == false }
        state.moveWordChoice(by: -1)
        #expect(state.wordChoice?.index == 1)
        state.moveWordChoice(by: 1)
        #expect(state.wordChoice?.index == 0)
    }
}

@MainActor
@Suite("Setup and clipboard")
struct SetupAndClipboardTests {
    private struct Generator: TextGenerating {
        func generate(instruction: String, content: String) async throws -> String { "x" }
    }
    let preferences = TestDefaults()
    let pasteboard = NSPasteboard.withUniqueName()

    private func modelFolder(type: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data("{\"model_type\":\"\(type)\"}".utf8).write(to: url.appending(path: "config.json"))
        return url
    }

    @Test("Ohne Modell ist die Einrichtung nötig, „Später“ bleibt gespeichert")
    func setupCanBeSkipped() {
        let model = LocalModelController(defaults: preferences.store)
        #expect(model.needsSetup)
        model.skipSetup()
        #expect(!model.needsSetup)
        #expect(!LocalModelController(defaults: preferences.store).needsSetup)
    }

    @Test("Falscher Ordner fragt erneut, passender beendet die Einrichtung")
    func folderDecidesSetup() async throws {
        let model = LocalModelController(defaults: preferences.store, loader: { _ in Generator() })
        model.load(try modelFolder(type: "llama"), saveBookmark: false)
        await model.waitUntilLoaded()
        #expect(model.status == .failed)
        #expect(model.needsSetup)
        model.load(try modelFolder(type: "gemma4"), saveBookmark: false)
        #expect(!model.needsSetup)
        await model.waitUntilLoaded()
        #expect(model.status == .ready)
    }

    private final class Marker: TextGenerating {
        func generate(instruction: String, content: String) async throws -> String { "x" }
    }

    @Test("Entladen gibt das Modell frei, bleibt nach dem Neustart bestehen und behält den Ordner")
    func unloading() async throws {
        weak var generator: Marker?
        var releases = 0
        let folder = try modelFolder(type: "gemma4")
        func makeModel() -> LocalModelController {
            LocalModelController(defaults: preferences.store, memory: ModelMemory(used: { 1 << 30 }, release: { releases += 1 }),
                                 loader: { _ in let new = Marker(); generator = new; return new })
        }
        let model = makeModel()
        model.load(folder, saveBookmark: true)
        await model.waitUntilLoaded()
        try #require(model.status == .ready)
        #expect(generator != nil && model.memoryText != nil)

        model.unload()
        #expect(model.status == .unloaded && !model.isAvailable && !model.needsSetup)
        #expect(generator == nil && releases == 1 && model.memoryText == nil)

        let restarted = makeModel()
        restarted.loadSavedModel()
        await restarted.waitUntilLoaded()
        #expect(restarted.status == .unloaded && generator == nil)
        #expect(restarted.folderName == folder.lastPathComponent)

        restarted.loadAgain()
        await restarted.waitUntilLoaded()
        #expect(restarted.status == .ready && generator != nil)
        let again = makeModel()
        again.loadSavedModel()
        await again.waitUntilLoaded()
        #expect(again.status == .ready)
    }

    /// Generates until it is cancelled.
    private struct Endless: TextGenerating {
        func generate(instruction: String, content: String) async throws -> String {
            try await Task.sleep(for: .seconds(30))
            return "gemma"
        }
    }

    @Test("Beim Entladen übernimmt Apple die laufende Übersetzung")
    func unloadingWhileTranslating() async throws {
        let model = LocalModelController(defaults: preferences.store, memory: ModelMemory(used: { 0 }, release: {}),
                                         loader: { _ in Endless() })
        model.load(try modelFolder(type: "gemma4"), saveBookmark: false)
        await model.waitUntilLoaded()
        let state = AppState(detector: NoDetection(), packChecker: InstalledPacks(), localModel: model,
                             defaults: preferences.store, pasteboard: pasteboard)
        state.sessionReady(AppleStub())
        state.sourceText = "Hallo"
        state.translate()
        while state.pendingTranslationText != "Hallo" { await Task.yield() }
        let first = state.translationRequestID
        let running = Task { await state.performPendingTranslation(requestID: first) }
        try await Task.sleep(for: .milliseconds(100))

        state.unloadModel()
        running.cancel() // The view does this when the request changes.
        await running.value
        #expect(state.isTranslating && model.status == .unloaded)
        while state.pendingTranslationText != "Hallo" { await Task.yield() }
        #expect(state.translationRequestID != first)
        await state.performPendingTranslation(requestID: state.translationRequestID)
        #expect(state.translatedText == "apple" && state.lastResult?.engine == .apple)
        #expect(state.history.entries.map(\.translation) == ["apple"])
    }

    @Test("Offene Sprachpakete oder ein fehlendes Modell öffnen die Einrichtung")
    func needsSetup() {
        let state = AppState(packChecker: InstalledPacks(), defaults: preferences.store, pasteboard: pasteboard)
        #expect(state.needsSetup)
        state.onboardingCompleted = true
        #expect(state.needsSetup)
        state.localModel.skipSetup()
        #expect(!state.needsSetup)
    }

    private func translated() async throws -> AppState {
        let state = AppState(detector: NoDetection(), packChecker: InstalledPacks(), localTranslator: StubLocal(),
                             defaults: preferences.store, pasteboard: pasteboard)
        state.sourceText = "Hallo"
        state.translate()
        while state.pendingTranslationText != "Hallo" { await Task.yield() }
        await state.performPendingTranslation(requestID: state.translationRequestID)
        return state
    }

    @Test("Korrigierte Fassung ersetzt die kopierte Übersetzung")
    func correctionIsCopied() async throws {
        let state = try await translated()
        #expect(pasteboard.string(forType: .string) == "local")
        state.resultEdited("local one")
        state.resultEdited("local two")
        try await eventually { pasteboard.string(forType: .string) == "local two" }
    }

    @Test("Inzwischen Kopiertes wird nicht überschrieben")
    func foreignClipboardIsKept() async throws {
        let state = try await translated()
        pasteboard.clearContents()
        pasteboard.setString("fremd", forType: .string)
        state.resultEdited("local two")
        try await Task.sleep(for: .milliseconds(600))
        #expect(pasteboard.string(forType: .string) == "fremd")
    }

    @Test("Ausgeschaltetes Kopieren gilt auch für Korrekturen")
    func disabledCopyIsRespected() async throws {
        preferences.store.set(false, forKey: "copyResultToClipboard")
        let before = pasteboard.changeCount
        let state = try await translated()
        state.resultEdited("local two")
        try await Task.sleep(for: .milliseconds(600))
        #expect(pasteboard.changeCount == before)
    }
}

@MainActor
@Suite("Typing and settling")
struct TypingTests {
    let preferences = TestDefaults()
    let pasteboard = NSPasteboard.withUniqueName()
    private let local = StubLocal()

    private func makeState() -> AppState {
        AppState(detector: NoDetection(), packChecker: InstalledPacks(), localTranslator: local,
                 defaults: preferences.store, pasteboard: pasteboard)
    }

    /// Types a text as the view does and answers the translation that follows the pause.
    private func type(_ text: String, in state: AppState, translation: String) async throws {
        local.result = .success(translation)
        state.sourceText = text
        state.sourceTextChanged()
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while state.pendingTranslationText != text, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        await state.performPendingTranslation(requestID: state.translationRequestID)
        try #require(state.translatedText == translation)
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(AppState.commitDelayMs + 400))
    }

    @Test("Tippen zeigt das Ergebnis, Verlauf und Zwischenablage folgen erst nach der Ruhe")
    func halfSentencesAreNotCommitted() async throws {
        let state = makeState()
        let before = pasteboard.changeCount
        try await type("Können wir", in: state, translation: "Can we")
        #expect(state.history.entries.isEmpty)
        #expect(pasteboard.changeCount == before)
        try await type("Können wir reden?", in: state, translation: "Can we talk?")
        try await settle()
        #expect(state.history.entries.map(\.source) == ["Können wir reden?"])
        #expect(pasteboard.string(forType: .string) == "Can we talk?")
        // Continuing after a long pause replaces the earlier part instead of adding a second entry.
        try await type("Können wir reden? Heute?", in: state, translation: "Can we talk? Today?")
        try await settle()
        #expect(state.history.entries.map(\.source) == ["Können wir reden? Heute?"])
    }

    @Test("Schließen übernimmt das gezeigte Ergebnis sofort, aber nur einmal")
    func closingCommits() async throws {
        let state = makeState()
        try await type("Hallo", in: state, translation: "Hello")
        state.panelClosed()
        #expect(state.history.entries.count == 1)
        #expect(pasteboard.string(forType: .string) == "Hello")
        let count = pasteboard.changeCount
        state.panelClosed()
        #expect(pasteboard.changeCount == count)
        // Reopening and continuing extends the entry, a new text adds one.
        try await type("Hallo du", in: state, translation: "Hello you")
        state.panelClosed()
        #expect(state.history.entries.map(\.source) == ["Hallo du"])
        state.sourceText = "H"
        state.sourceTextChanged()
        try await type("Hallo du da", in: state, translation: "Hello you there")
        state.panelClosed()
        #expect(state.history.entries.map(\.source) == ["Hallo du da", "Hallo du"])
    }

    @Test("Vor der Ruhe Kopiertes bleibt in der Zwischenablage")
    func copiedMeanwhileIsKept() async throws {
        let state = makeState()
        try await type("Hallo", in: state, translation: "Hello")
        pasteboard.clearContents()
        pasteboard.setString("fremd", forType: .string)
        try await settle()
        #expect(pasteboard.string(forType: .string) == "fremd")
        #expect(state.history.entries.count == 1)
    }

    @Test("Altes Ergebnis bleibt beim Weitertippen stehen, Löschen leert alles")
    func oldResultStays() async throws {
        let state = makeState()
        try await type("Hallo", in: state, translation: "Hello")
        state.sourceText = "Hallo du"
        state.sourceTextChanged()
        #expect(state.translatedText == "Hello")
        state.sourceText = ""
        state.sourceTextChanged()
        #expect(state.translatedText.isEmpty)
        try await settle()
        #expect(!state.isTranslating)
        #expect(state.history.entries.isEmpty)
    }

    @Test("Tauschen dreht beide Texte ohne neue Übersetzung")
    func swapExchangesTexts() async throws {
        let state = makeState()
        try await type("Hallo", in: state, translation: "Hello")
        state.swap()
        state.sourceTextChanged()
        #expect(state.sourceText == "Hello")
        #expect(state.translatedText == "Hallo")
        #expect(state.sourceLang == .english)
        #expect(state.targetLang == .german)
        try await Task.sleep(for: .milliseconds(700))
        #expect(local.requests.count == 1)
    }

    @Test("Quellsprache festlegen und wieder automatisch erkennen")
    func sourceSelectionLocks() {
        let state = makeState()
        state.selectSource(.french)
        #expect(state.sourceLangLocked)
        #expect(state.sourceLang == .french)
        state.selectSource(nil)
        #expect(!state.sourceLangLocked)
        #expect(state.sourceLang == .french)
    }

    @Test("Mehrdeutige Einzelwörter ändern die Sprache nicht", arguments: [
        ("Termin", nil), ("Rechnung", "de"), ("Please send", "en"), ("Bonjour à tous", "fr")
    ] as [(String, String?)])
    func uncertainDetection(text: String, expected: String?) async {
        #expect(await LanguageDetector().detect(text)?.id == expected)
    }

    @Test("Geändertes Wort wird gefunden", arguments: [
        ("The appointment is tomorrow.", "The meeting is tomorrow.", "meeting"),
        ("Cancel the appointment.", "Cancel the meeting.", "meeting"),
        ("See you.", "See you soon.", "you soon")
    ])
    func changedRange(original: String, edited: String, expected: String) throws {
        let range = try #require(CorrectionDetector.changedRange(from: original, to: edited))
        #expect((edited as NSString).substring(with: range) == expected)
    }
}

@MainActor
@Suite("PreferenceStore")
struct PreferenceStoreTests {
    let defaults = TestDefaults()

    @Test("Speichern, Ändern und Löschen überstehen einen Neustart")
    func roundTrip() throws {
        let store = PreferenceStore(defaults: defaults.store)
        #expect(store.save(termin()))
        var saved = try #require(PreferenceStore(defaults: defaults.store).preferences.first)
        saved.preferred = " session "
        #expect(store.save(saved))
        #expect(PreferenceStore(defaults: defaults.store).preferences.map(\.preferred) == ["session"])
        store.delete(saved.id)
        #expect(PreferenceStore(defaults: defaults.store).preferences.isEmpty)
    }

    @Test("Gleiche Regel wird ersetzt, unvollständige abgelehnt")
    func duplicatesAndInvalid() {
        let store = PreferenceStore(defaults: defaults.store)
        store.save(termin())
        store.save(termin("session"))
        #expect(store.preferences.map(\.preferred) == ["session"])
        #expect(!store.save(termin(" ")))
        #expect(!store.save(termin("appointment")))
        #expect(store.preferences.count == 1)
    }

    @Test("Nur Vorlieben mit passendem Quellwort und Sprachpaar")
    func relevance() {
        let store = PreferenceStore(defaults: defaults.store)
        store.save(termin())
        #expect(store.relevant(for: "Drei Terminvorschläge", from: .german, to: .english).count == 1)
        #expect(store.relevant(for: "Drei Vorschläge", from: .german, to: .english).isEmpty)
        #expect(store.relevant(for: "Der Termin", from: .german, to: .french).isEmpty)
    }
}

@Suite("Matching and corrections")
struct MatchingTests {
    @Test("Quellwort gebeugt und in Zusammensetzungen", arguments: [
        ("Termin", "Mein Arzttermin"), ("Termin", "alle TERMINE"), ("Rückmeldung", "Danke für die Rückmeldungen"),
        ("Kunde", "mit den Kunden"), ("Haus", "zwei Häuser"), ("absagen", "Ich sage nicht, dass er absagt")
    ])
    func matches(word: String, text: String) { #expect(PreferenceMatcher.matches(word, in: text)) }

    @Test("Kein Treffer", arguments: [("Termin", "Die Unterlagen"), ("Tag", "Der Vertrag"), ("", "Text")])
    func noMatch(word: String, text: String) { #expect(!PreferenceMatcher.matches(word, in: text)) }

    @Test("Ersetztes Wort nur als ganzes Wort")
    func contains() {
        #expect(PreferenceMatcher.contains("appointment", in: "Two Appointments."))
        #expect(PreferenceMatcher.contains("company", in: "Many companies"))
        #expect(!PreferenceMatcher.contains("bill", in: "The billing address"))
    }

    @Test("Korrektur erkennen", arguments: [
        ("I have an appointment tomorrow.", "I have a meeting tomorrow.", "appointment", "meeting"),
        ("Our customers wait.", "Our clients wait.", "customer", "client"),
        ("We must cancel it.", "We must call off it.", "cancel", "call off")
    ])
    func correction(old: String, new: String, replaced: String, preferred: String) {
        #expect(CorrectionDetector.correction(from: old, to: new, language: .english)
            == WordCorrection(replaced: replaced, preferred: preferred))
    }

    @Test("Keine Korrektur bei Zusatz, Löschung, Satzzeichen, Umformulierung", arguments: [
        "I have an appointment.", "I have an appointment tomorrow at ten.", "I have an appointment tomorrow!",
        "Tomorrow there is something in my calendar."
    ])
    func noCorrection(new: String) {
        #expect(CorrectionDetector.correction(from: "I have an appointment tomorrow.", to: new, language: .english) == nil)
    }

    @Test("Steuerzeichen des Modells werden entschärft, normaler Text nicht")
    func controlTokens() {
        #expect(GemmaRuntime.neutralized("a<turn|>b<|turn>c<bos>") == "a< turn|>b< |turn>c< bos>")
        #expect(GemmaRuntime.neutralized("x |> y <b>z</b> a<b") == "x |> y <b>z</b> a<b")
    }
}

/// Answers from a script and records how often it was asked.
private actor ScriptedGenerator: TextGenerating {
    let category: String
    let translation: String
    private(set) var calls = 0
    init(_ translation: String, category: String) { self.translation = translation; self.category = category }

    func generate(instruction: String, content: String) async throws -> String {
        calls += 1
        if instruction.hasPrefix("Translate") { return translation }
        if instruction.hasPrefix("Rewrite") { return content.replacingOccurrences(of: "an appointment", with: "a meeting") }
        return category
    }
}

@Suite("Applying preferences")
struct PipelineTests {
    private func request() -> TranslationRequest {
        TranslationRequest(text: "Ich habe einen Termin.", source: .german, target: .english, preferences: [termin()])
    }

    @Test("Arbeitskontext wird angepasst, Zeilenumbrüche bleiben")
    func work() async throws {
        let generator = ScriptedGenerator("Hi,\n\nI have an appointment. See you.\n\nBye", category: "W")
        let result = try await LocalTranslationPipeline(generator: generator).translate(request())
        #expect(result == "Hi,\n\nI have a meeting. See you.\n\nBye")
        #expect(await generator.calls == 3)
    }

    @Test("Anderer Kontext bleibt unverändert")
    func other() async throws {
        let generator = ScriptedGenerator("I have an appointment.", category: "H")
        #expect(try await LocalTranslationPipeline(generator: generator).translate(request()) == "I have an appointment.")
    }

    @Test("Ohne das ersetzte Wort gibt es keine weiteren Modellaufrufe")
    func notNeeded() async throws {
        let generator = ScriptedGenerator("The deadline is Friday.", category: "W")
        #expect(try await LocalTranslationPipeline(generator: generator).translate(request()) == "The deadline is Friday.")
        #expect(await generator.calls == 1)
    }

    @Test("Leeres Ergebnis ist ein Fehler, damit Apple übernimmt")
    func empty() async {
        let generator = ScriptedGenerator(" \n", category: "W")
        await #expect(throws: LocalTranslationError.self) {
            try await LocalTranslationPipeline(generator: generator).translate(request())
        }
    }
}

/// Returns the same answer to everything and keeps what it was asked.
private actor FixedGenerator: TextGenerating {
    let answer: String
    private(set) var contents: [String] = []
    init(_ answer: String) { self.answer = answer }
    func generate(instruction: String, content: String) async throws -> String {
        contents.append(content)
        return answer
    }
}

@Suite("Alternatives for a word")
struct AlternativeTests {
    private func select(_ word: String, in text: String) throws -> WordSelection {
        try #require(WordSelection((text as NSString).range(of: word), in: text))
    }

    private func replace(_ word: String, with new: String, in text: String, answer: String,
                         target: SupportedLanguage = .english) async throws -> String {
        let request = TranslationRequest(text: "", source: target == .english ? .german : .english, target: target)
        return try await LocalTranslationPipeline(generator: FixedGenerator(answer))
            .replacing(try select(word, in: text), with: new, in: request)
    }

    @Test("Auswahl ohne Leer- und Satzzeichen, nur innerhalb eines Satzes")
    func selection() throws {
        #expect(try select(" bank.", in: "The bank. It is closed.").word == "bank")
        #expect(WordSelection(NSRange(location: 4, length: 9), in: "The bank. It is closed.") == nil)
        #expect(WordSelection(NSRange(location: 8, length: 1), in: "The bank. It is closed.") == nil)
        #expect(WordSelection(NSRange(location: 90, length: 5), in: "The bank.") == nil)
    }

    @Test("Nur der passende Satz des Originals geht ans Modell")
    func sourceSentence() throws {
        let german = "Hallo Anna,\n\nder Zug kommt. Der Termin steht.\n\nViele Grüße"
        let english = "Hi Anna,\n\nThe train is coming. The appointment is set.\n\nBest regards"
        #expect(try select("appointment", in: english).source(in: german) == "Der Termin steht.")
        #expect(try select("appointment", in: english).source(in: "Hallo Anna,\n\nder Termin steht.\n\nGruß") == "der Termin steht.")
        #expect(try select("appointment", in: english).source(in: "Der Termin steht.") == "Der Termin steht.")
    }

    @Test("Antwort wird zur Liste ohne Nummern, Dopplungen und das Wort selbst")
    func options() throws {
        let word = try select("shortly", in: "We will reply shortly.")
        #expect(word.options(from: "1. soon\n- promptly.\nSoon\nshortly\n\n\"in due course\"") == ["soon", "promptly", "in due course"])
        #expect(try select("Feedback", in: "Feedback is welcome.").options(from: "input\ncomments") == ["Input", "Comments"])
        #expect(word.options(from: "a\nb\nc\nd\ne\nf").count == 5)
        // The article already stands before the gap.
        #expect(try select("Termin", in: "Der Termin steht.").options(from: "Der Besuch\nDie Besprechung\nBesuch\nTermin der Woche\nDer Termin")
            == ["Besuch", "Besprechung", "Termin der Woche"])
        #expect(try select("offer", in: "We got a good offer.").options(from: "good proposal\nthe bid") == ["proposal", "the bid"])
    }

    @Test("Einsetzen ändert im Englischen nur Wort und Artikel, auch wenn das Modell mehr umbaut")
    func englishReplacement() async throws {
        let text = "Hello.\n\nI have an appointment on Friday, the appointment is short."
        #expect(try await replace("appointment", with: "meeting", in: text, answer: "I have a meeting on Friday, the appointment is short.")
            == "Hello.\n\nI have a meeting on Friday, the appointment is short.")
        #expect(try await replace("appointment", with: "meeting", in: text, answer: "On Friday there is a meeting.")
            == "Hello.\n\nI have a meeting on Friday, the appointment is short.")
        #expect(try await replace("actually", with: "in reality", in: "That's actually fine.", answer: "In reality, that's fine.")
            == "That's in reality fine.")
        #expect(try await replace("meeting", with: "hour", in: "It is a meeting.", answer: "It is an hour.") == "It is an hour.")
    }

    @Test("Im Deutschen darf sich die Beugung anpassen, der Satz aber nicht")
    func germanReplacement() async throws {
        #expect(try await replace("Termin", with: "Besprechung", in: "Der Termin ist morgen um zehn in Hamburg.",
                                  answer: "Die Besprechung ist morgen um zehn in Hamburg.", target: .german)
            == "Die Besprechung ist morgen um zehn in Hamburg.")
        #expect(try await replace("Termin", with: "Meeting", in: "Der Termin ist morgen um zehn in Hamburg.",
                                  answer: "In Hamburg gibt es morgen um zehn ein Meeting.", target: .german)
            == "Der Meeting ist morgen um zehn in Hamburg.")
    }
}

@MainActor
@Suite("Long texts and corrected history")
struct LimitTests {
    let preferences = TestDefaults()
    let pasteboard = NSPasteboard.withUniqueName()
    private let local = StubLocal()

    private func makeState() -> AppState {
        AppState(detector: NoDetection(), packChecker: InstalledPacks(), localTranslator: local,
                 defaults: preferences.store, pasteboard: pasteboard)
    }

    private func translate(_ text: String, in state: AppState) async throws {
        state.sourceText = text
        state.translate()
        while state.pendingTranslationText != text { await Task.yield() }
        await state.performPendingTranslation(requestID: state.translationRequestID)
    }

    @Test("Eine Übersetzung über 5.000 Zeichen wird vollständig kopiert")
    func longResultIsCopied() async throws {
        let long = String(repeating: "Wort ", count: 1_020)
        local.result = .success(long)
        let state = makeState()
        try await translate("Hallo", in: state)
        #expect(state.showCopied)
        #expect(pasteboard.string(forType: .string) == long)
    }

    @Test("Zu langer Text zeigt nicht die Übersetzung des vorherigen")
    func tooLongTextDropsOldResult() async throws {
        let state = makeState()
        try await translate("Hallo", in: state)
        state.sourceText = String(repeating: "a", count: AppState.maxInputLength + 1)
        state.sourceTextChanged()
        state.translate()
        #expect(state.translatedText.isEmpty)
        #expect(state.errorMessage != nil)
        state.sourceText = "Hallo du"
        state.sourceTextChanged()
        #expect(state.errorMessage == nil)
    }

    @Test("Korrektur nach dem Speichern steht auch im Verlauf")
    func correctionReachesHistory() async throws {
        let state = makeState()
        try await translate("Hallo", in: state)
        state.resultEdited("local two")
        try await eventually { state.history.entries.map(\.translation) == ["local two"] }
    }

    @Test("Eine Korrektur holt gelöschte Einträge nicht zurück")
    func correctionRespectsClearedHistory() async throws {
        let state = makeState()
        try await translate("Hallo", in: state)
        state.history.clear()
        state.resultEdited("local two")
        try await Task.sleep(for: .milliseconds(600))
        #expect(state.history.entries.isEmpty)
    }
}

@MainActor
@Suite("Gemma without language packs and the chosen target language")
struct OptionalPacksAndTargetTests {
    /// German for texts that start with "Hallo", English otherwise.
    private struct Detection: LanguageDetecting {
        func detect(_ text: String) async -> SupportedLanguage? { text.hasPrefix("Hallo") ? .german : .english }
    }
    private struct NoPacks: LanguagePackChecking {
        func isInstalled(_ pair: LangPair) async -> Bool { false }
    }
    private struct Generator: TextGenerating {
        func generate(instruction: String, content: String) async throws -> String { "gemma" }
    }
    /// Holds the loading of the model until the test opens it.
    @MainActor
    private final class Gate {
        var isOpen = false
        func wait() async { while !isOpen { await Task.yield() } }
    }

    let preferences = TestDefaults()
    let pasteboard = NSPasteboard.withUniqueName()

    private func modelFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data("{\"model_type\":\"gemma4\"}".utf8).write(to: url.appending(path: "config.json"))
        return url
    }

    private func makeModel(gate: Gate? = nil, fails: Bool = false) -> LocalModelController {
        LocalModelController(defaults: preferences.store, memory: ModelMemory(used: { 0 }, release: {})) { _ in
            await gate?.wait()
            if fails { throw StubError.failed }
            return Generator()
        }
    }

    private func makeState(model: LocalModelController? = nil, packs: (any LanguagePackChecking)? = nil) -> AppState {
        AppState(detector: Detection(), packChecker: packs ?? InstalledPacks(), localModel: model ?? makeModel(),
                 defaults: preferences.store, pasteboard: pasteboard)
    }

    private func start(_ text: String, in state: AppState) async throws {
        state.sourceText = text
        state.translate()
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while state.pendingTranslationText != text && ContinuousClock.now < deadline { await Task.yield() }
        try #require(state.pendingTranslationText == text)
    }

    @Test("Mit Gemma sind Apples Sprachpakete keine Voraussetzung, ohne Gemma schon")
    func packsAreOptionalWithGemma() async throws {
        let model = makeModel()
        let state = makeState(model: model, packs: NoPacks())
        state.localModel.skipSetup()
        await state.verifyLanguagePacks()
        #expect(state.needsLanguagePacks && state.needsSetup)

        model.load(try modelFolder(), saveBookmark: false)
        #expect(model.status == .loading && !state.needsSetup)
        await model.waitUntilLoaded()
        await state.verifyLanguagePacks()
        #expect(model.status == .ready && !state.needsSetup)

        model.unload()
        #expect(state.needsLanguagePacks)
    }

    @Test("Ohne Sprachpakete führt das erneute Laden zurück zum Übersetzer")
    func loadingAgainEndsTheSetup() async throws {
        let model = makeModel()
        let state = makeState(model: model, packs: NoPacks())
        model.load(try modelFolder(), saveBookmark: true)
        await model.waitUntilLoaded()
        await state.verifyLanguagePacks()
        state.unloadModel()
        #expect(model.status == .unloaded && state.needsLanguagePacks)
        model.loadAgain()
        #expect(!state.needsSetup)
        await model.waitUntilLoaded()
        #expect(model.status == .ready && !state.needsSetup)
    }

    @Test("Ohne Sprachpakete wartet der Text, bis Gemma geladen ist")
    func waitsForTheModelWithoutPacks() async throws {
        let gate = Gate()
        let model = makeModel(gate: gate)
        let state = makeState(model: model, packs: NoPacks())
        model.load(try modelFolder(), saveBookmark: false)
        try await start("Hallo", in: state)
        let running = Task {
            await state.performPendingTranslation(requestID: state.translationRequestID, sessionTimeout: .zero)
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(state.isTranslating && state.errorMessage == nil)
        gate.isOpen = true
        await running.value
        #expect(state.translatedText == "gemma" && state.lastResult?.engine == .gemma)
    }

    @Test("Mit Sprachpaketen übersetzt Apple, während Gemma lädt")
    func appleTranslatesWhileLoading() async throws {
        let gate = Gate()
        let model = makeModel(gate: gate)
        let state = makeState(model: model)
        model.load(try modelFolder(), saveBookmark: false)
        try await start("Hallo", in: state)
        state.sessionReady(AppleStub())
        await state.performPendingTranslation(requestID: state.translationRequestID)
        #expect(model.status == .loading)
        #expect(state.translatedText == "apple")
        gate.isOpen = true
        await model.waitUntilLoaded()
    }

    @Test("Scheitert das Laden ohne Sprachpakete, endet die Übersetzung mit einer Meldung")
    func failedLoadingEndsTheWait() async throws {
        let model = makeModel(fails: true)
        let state = makeState(model: model, packs: NoPacks())
        model.load(try modelFolder(), saveBookmark: false)
        try await start("Hallo", in: state)
        await state.performPendingTranslation(requestID: state.translationRequestID, sessionTimeout: .zero)
        #expect(!state.isTranslating && state.errorMessage != nil)
        #expect(state.needsSetup)
    }

    @Test("Gewählte Zielsprache gilt nach einem deutschen Text wieder, auch nach dem Neustart")
    func chosenTargetReturns() async throws {
        let state = makeState()
        try await start("Good morning", in: state)
        state.selectTarget(.french)
        try await start("Hallo", in: state)
        #expect(state.sourceLang == .german && state.targetLang == .english)
        try await start("Good evening", in: state)
        #expect(state.sourceLang == .english && state.targetLang == .french)

        try await start("Hallo zusammen", in: state)
        let restarted = makeState()
        #expect(restarted.targetLang == .english)
        try await start("Good night", in: restarted)
        #expect(restarted.targetLang == .french)
    }

    @Test("Ohne eigene Wahl werden englische Texte ins Deutsche übersetzt")
    func germanIsTheDefault() async throws {
        let state = makeState()
        try await start("Hallo", in: state)
        #expect(state.targetLang == .english)
        try await start("Good morning", in: state)
        #expect(state.sourceLang == .english && state.targetLang == .german)
    }
}
