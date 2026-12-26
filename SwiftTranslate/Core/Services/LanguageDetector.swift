import Foundation
import NaturalLanguage

protocol LanguageDetecting {
    func detect(_ text: String) async -> SupportedLanguage?
}

struct LanguageDetector: LanguageDetecting {
    private static let minimumConfidence = 0.75

    func detect(_ text: String) async -> SupportedLanguage? {
        guard text.count > 3 else { return nil }
        // NLLanguageRecognizer.processString can be slow on long text — run fully off main thread
        return await Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return nil }
            let recognizer = NLLanguageRecognizer()
            recognizer.languageConstraints = SupportedLanguage.all.map { NLLanguage($0.id == "zh" ? "zh-Hans" : $0.id) }
            recognizer.processString(text)
            guard !Task.isCancelled else { return nil }
            // Single words are often ambiguous ("Termin" looks French). The current language stays then.
            guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first,
                  confidence >= Self.minimumConfidence else { return nil }
            return SupportedLanguage.from(id: language == .simplifiedChinese ? "zh" : language.rawValue)
        }.value
    }
}
