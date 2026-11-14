import Foundation
import Translation

/// Allows session coordination to be tested without downloading language packs.
@MainActor
protocol TranslationServing: AnyObject {
    var sourceLanguage: Locale.Language? { get }
    var targetLanguage: Locale.Language? { get }
    func translateText(_ text: String) async throws -> String
    func prepareTranslation() async throws
}

extension TranslationSession: TranslationServing {
    func translateText(_ text: String) async throws -> String {
        try await translate(text).targetText
    }
}
