import Foundation

/// Looks up a localized string from the SPM resource bundle (Bundle.module).
/// Use this instead of NSLocalizedString() which only searches the main bundle.
func L(_ key: String) -> String {
    NSLocalizedString(key, bundle: .appResources, comment: "")
}

extension Bundle {
    /// A signed app keeps the package's resource bundle in Contents/Resources. Depending on the
    /// build system, Bundle.module only looks next to the executable's bundle and then crashes.
    static let appResources = Bundle.main.url(forResource: "SwiftTranslate_SwiftTranslate", withExtension: "bundle")
        .flatMap(Bundle.init(url:)) ?? .module
}

/// The version from Info.plist, which only a bundled app has. Updates compare the same value.
let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
