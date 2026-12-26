import Foundation
import NaturalLanguage

enum PreferenceMatcher {
    /// Whether a source word occurs in the text, also inflected or inside a compound.
    /// Matching too much is harmless: the pipeline checks the translation before changing it.
    static func matches(_ word: String, in text: String) -> Bool {
        let needle = fold(word.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty else { return false }
        // Very short words would match inside unrelated words.
        if needle.count < 4, needle.allSatisfy(\.isASCII) {
            return words(in: text).contains { fold($0) == needle } || lemmas(in: text).contains(needle)
        }
        return fold(text).contains(stem(needle)) || lemmas(in: text).contains(needle)
    }

    /// Whole-word search in a translation, including regular plural forms.
    static func contains(_ term: String, in text: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: term)
        var pattern = "(?<![\\p{L}\\p{N}])\(escaped)(?:s|es|n|en)?(?![\\p{L}\\p{N}])"
        if term.lowercased().hasSuffix("y") {
            pattern += "|(?<![\\p{L}\\p{N}])\(NSRegularExpression.escapedPattern(for: String(term.dropLast())))ies(?![\\p{L}\\p{N}])"
        }
        // Japanese and Chinese do not separate words.
        if term.unicodeScalars.contains(where: { $0.value >= 0x3040 }) { pattern = escaped }
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
    }

    private static func stem(_ word: String) -> String {
        for suffix in ["en", "e", "n"] where word.hasSuffix(suffix) && word.count - suffix.count >= 4 {
            return String(word.dropLast(suffix.count))
        }
        return word
    }

    private static func words(in text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex).map { String(text[$0]) }
    }

    private static func lemmas(in text: String) -> Set<String> {
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = text
        return Set(tagger.tags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lemma)
            .compactMap { $0.0.map { fold($0.rawValue) } })
    }
}
