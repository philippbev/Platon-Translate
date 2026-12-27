import AppKit

enum AppVariant {
    private static let isBeta = Bundle.main.bundleIdentifier?.hasSuffix(".Beta") == true
    static let name = isBeta ? "Platon Translate Beta" : "Platon Translate"

    /// Monochrome template image, so the menu bar colors it.
    static var menuBarImage: NSImage? {
        let image = Bundle.appResources.image(forResource: "MenuBarTemplate")
        image?.isTemplate = true
        image?.accessibilityDescription = name
        return image
    }
}
