import AppKit

/// The prototype has its own bundle ID and default shortcut, so it can run next to the installed app.
enum AppVariant {
    static let isPrototype = Bundle.main.bundleIdentifier?.hasSuffix(".Prototype") == true
    static let name = "Platon Translate"

    /// Monochrome template image, so the menu bar colors it.
    static var menuBarImage: NSImage? {
        let image = Bundle.appResources.image(forResource: "MenuBarTemplate")
        image?.isTemplate = true
        image?.accessibilityDescription = name
        return image
    }
}
