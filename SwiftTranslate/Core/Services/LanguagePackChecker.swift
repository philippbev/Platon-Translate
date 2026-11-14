import Foundation
import Translation

@MainActor
protocol LanguagePackChecking {
    func isInstalled(_ pair: LangPair) async -> Bool
}

struct LanguagePackChecker: LanguagePackChecking {
    func isInstalled(_ pair: LangPair) async -> Bool {
        await LanguageAvailability().status(
            from: Locale.Language(identifier: pair.source),
            to: Locale.Language(identifier: pair.target)
        ) == .installed
    }
}
