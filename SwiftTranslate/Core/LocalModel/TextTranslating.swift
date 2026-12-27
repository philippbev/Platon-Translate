import Foundation

enum TranslationEngine: String {
    case gemma
    case apple
}

struct TranslationRequest {
    let text: String
    let source: SupportedLanguage
    let target: SupportedLanguage
    var preferences: [WordPreference] = []
}

/// Common interface of all translation engines.
@MainActor
protocol TextTranslating {
    var engine: TranslationEngine { get }
    /// False while an engine is loading, unconfigured or failed.
    var isAvailable: Bool { get }
    func translate(_ request: TranslationRequest) async throws -> String
}

/// Adapter for an Apple session. Apple's framework has no way to pass word preferences.
struct AppleTranslator: TextTranslating {
    let session: any TranslationServing
    var engine: TranslationEngine { .apple }
    var isAvailable: Bool { true }

    func translate(_ request: TranslationRequest) async throws -> String {
        try await session.translateText(request.text)
    }
}

/// Finds the source word behind a correction. Only the local model can do this.
@MainActor
protocol SourceWordFinding {
    func sourceWord(for replaced: String, in request: TranslationRequest, translation: String) async throws -> String
}

/// Offers other words for one in a translation and puts the chosen one in. Only the local model can do this.
@MainActor
protocol WordReplacing {
    func alternatives(for selection: WordSelection, in request: TranslationRequest) async throws -> [String]
    /// The whole translation with the chosen word in place of the selected one.
    func replacing(_ selection: WordSelection, with word: String, in request: TranslationRequest) async throws -> String
}
