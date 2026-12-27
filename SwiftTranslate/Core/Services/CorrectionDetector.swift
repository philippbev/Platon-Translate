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
        return correction(replacing: old.joined(separator: " "), with: new.joined(separator: " "), language: language)
    }

    /// The rule behind one replaced word; nil if it is too long or not a different word.
    static func correction(replacing old: String, with new: String, language: SupportedLanguage) -> WordCorrection? {
        guard (1...maxWords).contains(words(old).count), (1...maxWords).contains(words(new).count) else { return nil }
        let replaced = singular(old, language), preferred = singular(new, language)
        guard replaced.caseInsensitiveCompare(preferred) != .orderedSame,
              replaced.contains(where: \.isLetter), preferred.contains(where: \.isLetter) else { return nil }
        return WordCorrection(replaced: replaced, preferred: preferred)
    }

    /// How many words lie between the first and the last difference, in the longer of both texts.
    static func changedWordCount(from original: String, to edited: String) -> Int {
        var old = words(original)[...], new = words(edited)[...]
        while let a = old.first, let b = new.first, a == b { old.removeFirst(); new.removeFirst() }
        while let a = old.last, let b = new.last, a == b { old.removeLast(); new.removeLast() }
        return max(old.count, new.count)
    }

    /// Position of the changed words in the edited text.
    static func changedRange(from original: String, to edited: String) -> NSRange? {
        let old = original.split(whereSeparator: \.isWhitespace), new = edited.split(whereSeparator: \.isWhitespace)
        let limit = min(old.count, new.count)
        var prefix = 0, suffix = 0
        while prefix < limit, old[prefix] == new[prefix] { prefix += 1 }
        while suffix < limit - prefix, old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }
        guard prefix < new.count - suffix else { return nil }
        let changed = NSRange(new[prefix].startIndex..<new[new.count - 1 - suffix].endIndex, in: edited)
        // Punctuation next to the words is not part of the correction.
        let text = edited as NSString
        let letters = text.substring(with: changed).trimmingCharacters(in: .punctuationCharacters)
        return letters.isEmpty ? changed : text.range(of: letters, range: changed)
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
