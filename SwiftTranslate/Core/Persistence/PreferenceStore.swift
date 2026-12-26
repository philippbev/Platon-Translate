import Foundation
import Observation
import OSLog

private let logger = Logger(subsystem: "com.philippbev.SwiftTranslate", category: "PreferenceStore")

/// "Where `source` would become `replaced`, use `preferred`."
struct WordPreference: Identifiable, Codable, Equatable {
    var id = UUID()
    var source: String
    var replaced: String
    var preferred: String
    let from: String
    let to: String

    var trimmed: WordPreference {
        var copy = self
        copy.source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.replaced = replaced.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.preferred = preferred.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }

    var isValid: Bool {
        let value = trimmed
        return !value.source.isEmpty && !value.replaced.isEmpty && !value.preferred.isEmpty
            && value.replaced != value.preferred
    }

    fileprivate func hasSameRule(as other: WordPreference) -> Bool {
        from == other.from && to == other.to
            && source.caseInsensitiveCompare(other.source) == .orderedSame
            && replaced.caseInsensitiveCompare(other.replaced) == .orderedSame
    }
}

@Observable
@MainActor
final class PreferenceStore {
    private(set) var preferences: [WordPreference] = []
    private let key = "wordPreferences_v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        guard let data = defaults.data(forKey: key) else { return }
        do {
            preferences = try JSONDecoder().decode([WordPreference].self, from: data)
        } catch {
            logger.error("Loading preferences failed: \(error, privacy: .public)")
        }
    }

    /// Adds a preference or updates the one with the same id. A rule for the same words is replaced.
    @discardableResult
    func save(_ preference: WordPreference) -> Bool {
        let value = preference.trimmed
        guard value.isValid else { return false }
        let index = preferences.firstIndex { $0.id == value.id }
        preferences.removeAll { $0.id == value.id || $0.hasSameRule(as: value) }
        preferences.insert(value, at: min(index ?? preferences.count, preferences.count))
        persist()
        return true
    }

    func delete(_ id: WordPreference.ID) {
        preferences.removeAll { $0.id == id }
        persist()
    }

    /// Preferences for this language pair whose source word occurs in the text.
    func relevant(for text: String, from: SupportedLanguage, to: SupportedLanguage) -> [WordPreference] {
        preferences.filter {
            $0.from == from.id && $0.to == to.id && PreferenceMatcher.matches($0.source, in: text)
        }
    }

    private func persist() {
        do {
            defaults.set(try JSONEncoder().encode(preferences), forKey: key)
        } catch {
            logger.error("Saving preferences failed: \(error, privacy: .public)")
        }
    }
}
