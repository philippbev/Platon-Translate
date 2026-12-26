import AppKit

enum AppVariant {
    static let name = "Platon Translate"

    /// Monochrome template image, so the menu bar colors it.
    static var menuBarImage: NSImage? {
        let image = Bundle.appResources.image(forResource: "MenuBarTemplate")
        image?.isTemplate = true
        image?.accessibilityDescription = name
        return image
    }
}
