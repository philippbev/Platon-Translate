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

@MainActor
private final class StubLocal: TextTranslating, SourceWordFinding {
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
        state.updateDetectedLang()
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
        state.updateDetectedLang() // The matching change notification must not cancel it again.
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
        try await Task.sleep(for: .milliseconds(600))
        #expect(pasteboard.string(forType: .string) == "local two")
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
