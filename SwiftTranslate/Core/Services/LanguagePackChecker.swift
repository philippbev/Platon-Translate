import Foundation
import Translation

@MainActor
protocol LanguagePackChecking {
    func isInstalled(_ pair: LangPair) async -> Bool
}

struct LanguagePackChecker: LanguagePackChecking {
    /// General > Language & Region > Translation Languages. Without the anchor, macOS still opens Language & Region.
    static let systemSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension?translation")!

    func isInstalled(_ pair: LangPair) async -> Bool {
        await LanguageAvailability().status(
            from: Locale.Language(identifier: pair.source),
            to: Locale.Language(identifier: pair.target)
        ) == .installed
    }
}
