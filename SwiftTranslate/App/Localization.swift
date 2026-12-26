import Foundation

/// Looks up a localized string from the SPM resource bundle (Bundle.module).
/// Use this instead of NSLocalizedString() which only searches the main bundle.
func L(_ key: String) -> String {
    let text = NSLocalizedString(key, bundle: .appResources, comment: "")
    // The onboarding texts name the default shortcut.
    return AppVariant.isPrototype ? text.replacingOccurrences(of: "⌥⇧T", with: "⌥⇧G") : text
}

extension Bundle {
    /// A signed app keeps the package's resource bundle in Contents/Resources. Depending on the
    /// build system, Bundle.module only looks next to the executable's bundle and then crashes.
    static let appResources = Bundle.main.url(forResource: "SwiftTranslate_SwiftTranslate", withExtension: "bundle")
        .flatMap(Bundle.init(url:)) ?? .module
}

/// App version — single source of truth.
/// Bundle.main.infoDictionary is unavailable in SPM debug builds.
let appVersion = "1.1.0"
