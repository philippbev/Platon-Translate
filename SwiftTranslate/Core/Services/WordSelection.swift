import Foundation

/// A word or short phrase of a translation that the user wants to replace.
struct WordSelection: Equatable {
    static let maxWords = 5
    let translation: String
    let range: Range<String.Index>
    /// The sentence around it, so that neither a request nor a change reaches further.
    let sentenceRange: Range<String.Index>

    /// nil if the selection holds no word, is too long or crosses the end of a sentence.
    init?(_ selected: NSRange, in translation: String) {
        guard var range = Range(selected, in: translation) else { return nil }
        while let last = translation[range].last, !Self.belongsToWord(last) {
            range = range.lowerBound..<translation.index(before: range.upperBound)
        }
        while let first = translation[range].first, !Self.belongsToWord(first) {
            range = translation.index(after: range.lowerBound)..<range.upperBound
        }
        let text = translation[range]
        guard text.contains(where: \.isLetter), text.count <= 60,
              text.split(whereSeparator: \.isWhitespace).count <= Self.maxWords,
              let sentence = LocalTranslationPipeline.sentenceRanges(in: translation)
                .first(where: { $0.lowerBound <= range.lowerBound && range.upperBound <= $0.upperBound })
        else { return nil }
        self.translation = translation
        self.range = range
        self.sentenceRange = sentence
    }

    private static func belongsToWord(_ character: Character) -> Bool { character.isLetter || character.isNumber }

    var word: String { String(translation[range]) }
    var sentence: String { String(translation[sentenceRange]) }
    var nsRange: NSRange { NSRange(range, in: translation) }
    private var before: Substring { translation[sentenceRange.lowerBound..<range.lowerBound] }
    private var after: Substring { translation[range.upperBound..<sentenceRange.upperBound] }

    /// The sentence with a gap where the word stood.
    var gap: String { "\(before)___\(after)" }

    /// The sentence with another word and nothing else changed.
    func plain(_ word: String) -> String { "\(before)\(word)\(after)" }

    /// As `plain`, but with "a" and "an" exchanged; nil if no such article stands before the word.
    func withOtherArticle(_ word: String) -> String? {
        for (article, other) in [("a", "an"), ("an", "a"), ("A", "An"), ("An", "A")] {
            let lead = article + " "
            guard before.hasSuffix(lead) else { continue }
            let rest = before.dropLast(lead.count)
            if let last = rest.last, Self.belongsToWord(last) { continue }
            return "\(rest)\(other) \(word)\(after)"
        }
        return nil
    }

    func replacingSentence(with sentence: String) -> String {
        translation.replacingCharacters(in: sentenceRange, with: sentence)
    }

    /// The part of the original that belongs to the sentence, as far as lines and sentences can be
    /// matched. Keeps requests about a long text short.
    func source(in text: String) -> String {
        func lines(_ text: String) -> [Range<String.Index>] {
            text.split(whereSeparator: \.isNewline)
                .filter { $0.contains { !$0.isWhitespace } }.map { $0.startIndex..<$0.endIndex }
        }
        let own = lines(translation), other = lines(text)
        guard own.count == other.count,
              let line = own.firstIndex(where: { $0.lowerBound <= sentenceRange.lowerBound && sentenceRange.upperBound <= $0.upperBound })
        else { return text }
        let ownLine = String(translation[own[line]]), otherLine = String(text[other[line]])
        let ownSentences = LocalTranslationPipeline.sentenceRanges(in: ownLine)
        let otherSentences = LocalTranslationPipeline.sentenceRanges(in: otherLine)
        let offset = translation.distance(from: own[line].lowerBound, to: sentenceRange.lowerBound)
        guard ownSentences.count == otherSentences.count,
              let index = ownSentences.firstIndex(where: { ownLine.distance(from: ownLine.startIndex, to: $0.lowerBound) == offset })
        else { return otherLine }
        return String(otherLine[otherSentences[index]])
    }

    /// Without the article or word that already stands before the gap; models like to repeat it.
    private func withoutLead(_ option: String) -> String {
        guard let previous = before.split(whereSeparator: \.isWhitespace).last?.lowercased(),
              let space = option.firstIndex(of: " ") else { return option }
        let first = option[..<space].lowercased(), articles = CorrectionDetector.articles
        guard first == previous || articles.contains(first) && articles.contains(previous) else { return option }
        return option[space...].trimmingCharacters(in: .whitespaces)
    }

    /// The model's answer as a list, without numbering, repetitions and the word itself.
    func options(from answer: String) -> [String] {
        let startsSentence = range.lowerBound == sentenceRange.lowerBound && word.first?.isUppercase == true
        var seen: Set<String> = [word.lowercased()], options: [String] = []
        for line in answer.split(whereSeparator: \.isNewline) {
            var option = line.replacingOccurrences(of: #"^\s*(?:[-*•]|\d+[.)])\s+"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"“”„*_.,;:")))
            option = withoutLead(option)
            if startsSentence { option = option.prefix(1).uppercased() + option.dropFirst() }
            guard option.contains(where: \.isLetter), option.count <= 60,
                  option.split(separator: " ").count <= Self.maxWords + 1,
                  seen.insert(option.lowercased()).inserted else { continue }
            options.append(option)
            if options.count == 5 { break }
        }
        return options
    }
}
