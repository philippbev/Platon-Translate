import Foundation

/// The prototype runs next to the installed app and must not be mistaken for it.
enum AppVariant {
    static let isPrototype = Bundle.main.bundleIdentifier?.hasSuffix(".Prototype") == true
    static let name = isPrototype ? "SwiftTranslate Prototyp" : "SwiftTranslate"
}
