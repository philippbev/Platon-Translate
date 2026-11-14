import Foundation
import Testing
@testable import SwiftTranslate

// MARK: - LanguageDetector Tests

@Suite("LanguageDetector")
struct LanguageDetectorTests {
    let detector = LanguageDetector()

    @Test("Erkennt Englisch")
    func detectsEnglish() async {
        let result = await detector.detect("The quick brown fox jumps over the lazy dog")
        #expect(result == .english)
    }

    @Test("Erkennt Deutsch")
    func detectsGerman() async {
        let result = await detector.detect("Der schnelle braune Fuchs springt über den faulen Hund")
        #expect(result == .german)
    }

    @Test("Kurzer Text gibt nil zurück")
    func shortTextReturnsNil() async {
        let result = await detector.detect("Hi")
        #expect(result == nil)
    }

    @Test("Leerer Text gibt nil zurück")
    func emptyTextReturnsNil() async {
        let result = await detector.detect("")
        #expect(result == nil)
    }
}

// MARK: - HistoryStore Tests

@MainActor
@Suite("HistoryStore")
struct HistoryStoreTests {
    let preferences = TestDefaults()

    func makeEntry(source: String = "Hello") -> HistoryEntry {
        HistoryEntry(source: source, translation: "Hallo", from: .english, to: .german)
    }

    @Test("Eintrag wird hinzugefügt")
    func addEntry() {
        let store = HistoryStore(defaults: preferences.store)
        store.clear()
        store.add(makeEntry())
        #expect(store.entries.count == 1)
    }

    @Test("FIFO: Neuester Eintrag ist an erster Stelle")
    func newestEntryFirst() {
        let store = HistoryStore(defaults: preferences.store)
        store.clear()
        store.add(makeEntry(source: "First"))
        store.add(makeEntry(source: "Second"))
        #expect(store.entries.first?.source == "Second")
    }

    @Test("Maximal 50 Einträge, älteste werden entfernt")
    func maxFiftyEntries() {
        let store = HistoryStore(defaults: preferences.store)
        store.clear()
        for i in 1...55 {
            store.add(makeEntry(source: "Text \(i)"))
        }
        #expect(store.entries.count == 50)
        #expect(store.entries.first?.source == "Text 55")
        #expect(store.entries.last?.source == "Text 6")
    }

    @Test("Duplikat wird ersetzt, nicht dupliziert")
    func duplicateReplaced() {
        let store = HistoryStore(defaults: preferences.store)
        store.clear()
        store.add(makeEntry(source: "Hello"))
        store.add(makeEntry(source: "Hello"))
        #expect(store.entries.count == 1)
    }

    @Test("Clear leert alle Einträge")
    func clearRemovesAll() {
        let store = HistoryStore(defaults: preferences.store)
        store.add(makeEntry())
        store.clear()
        #expect(store.entries.isEmpty)
    }

    @Test("Verlauf wird nach dem Neustart geladen und Löschen bleibt gespeichert")
    func persistenceRoundTrip() {
        let store = HistoryStore(defaults: preferences.store)
        let entry = makeEntry()
        store.add(entry)
        let reloaded = HistoryStore(defaults: preferences.store)
        #expect(reloaded.entries == [entry])
        reloaded.clear()
        #expect(HistoryStore(defaults: preferences.store).entries.isEmpty)
    }
}

// Each test instance uses its own persistent domain, never the app's history or settings.
final class TestDefaults {
    let suiteName = "SwiftTranslateTests." + UUID().uuidString
    let store: UserDefaults

    init() {
        store = UserDefaults(suiteName: suiteName)!
    }

    deinit { store.removePersistentDomain(forName: suiteName) }
}
