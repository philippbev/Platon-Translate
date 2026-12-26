import Foundation
import NaturalLanguage

struct WordCorrection: Equatable {
    let replaced: String
    let preferred: String
}

/// Recognizes that one word or short phrase of a translation was replaced by another.
enum CorrectionDetector {
    private static let maxWords = 3
    private static let articles: Set<String> = [
        "a", "an", "the", "der", "die", "das", "den", "dem", "des",
        "ein", "eine", "einen", "einem", "einer", "eines"
    ]

    static func correction(from original: String, to edited: String, language: SupportedLanguage) -> WordCorrection? {
        var old = words(original)[...], new = words(edited)[...]
        while let a = old.first, let b = new.first, a == b { old.removeFirst(); new.removeFirst() }
        while let a = old.last, let b = new.last, a == b { old.removeLast(); new.removeLast() }
        // "an appointment" → "a meeting" is a change of one word, not of the article.
        if old.count > 1, new.count > 1, articles.contains(old.first!.lowercased()),
           articles.contains(new.first!.lowercased()) {
            old.removeFirst(); new.removeFirst()
        }
        guard (1...maxWords).contains(old.count), (1...maxWords).contains(new.count) else { return nil }
        let replaced = singular(old.joined(separator: " "), language)
        let preferred = singular(new.joined(separator: " "), language)
        guard replaced.caseInsensitiveCompare(preferred) != .orderedSame,
              replaced.contains(where: \.isLetter), preferred.contains(where: \.isLetter) else { return nil }
        return WordCorrection(replaced: replaced, preferred: preferred)
    }

    private static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { !$0.isEmpty }
    }

    /// Stores English nouns in the singular, so the rule also covers the other number.
    private static func singular(_ word: String, _ language: SupportedLanguage) -> String {
        guard language == .english, !word.contains(" "), word.hasSuffix("s"), !word.hasSuffix("ss") else { return word }
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = word
        tagger.setLanguage(.english, range: word.startIndex..<word.endIndex)
        let lemma = tagger.tag(at: word.startIndex, unit: .word, scheme: .lemma).0?.rawValue
        guard let lemma, !lemma.isEmpty else { return word }
        return word.first!.isUppercase ? lemma.prefix(1).uppercased() + lemma.dropFirst() : lemma
    }
}
