import AppKit
import Testing
@testable import SwiftTranslate

struct ThemeTests {
    /// Text on its background has to reach 4.5:1 in both appearances.
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func contrast(appearance: NSAppearance.Name) throws {
        let pairs: [(String, NSColor, NSColor)] = [
            ("ink on panel", Theme.ink, Theme.panel), ("ink on surface", Theme.ink, Theme.surface),
            ("ink on field", Theme.ink, Theme.field), ("ink on highlight", Theme.ink, Theme.highlight),
            ("muted on panel", Theme.inkMuted, Theme.panel), ("muted on surface", Theme.inkMuted, Theme.surface),
            ("placeholder on panel", Theme.placeholder, Theme.panel), ("danger on panel", Theme.danger, Theme.panel),
            ("danger on surface", Theme.danger, Theme.surface), ("accent on panel", Theme.accent, Theme.panel),
            ("on accent", Theme.onAccent, Theme.accent), ("muted on accent", Theme.onAccentMuted, Theme.accent)
        ]
        try #require(NSAppearance(named: appearance)).performAsCurrentDrawingAppearance {
            for (name, text, background) in pairs {
                let (a, b) = (luminance(text), luminance(background))
                #expect((max(a, b) + 0.05) / (min(a, b) + 0.05) >= 4.5, "\(name), \(appearance.rawValue)")
            }
        }
    }

    @Test func nameAndMenuBarIcon() throws {
        #expect(AppVariant.name == "Platon Translate")
        let image = try #require(AppVariant.menuBarImage)
        #expect(image.isTemplate)
        #expect(image.size == NSSize(width: 18, height: 18))
        #expect(image.representations.contains { $0.pixelsWide == 36 })
    }

    private func luminance(_ color: NSColor) -> Double {
        let color = color.usingColorSpace(.sRGB)!
        func linear(_ value: CGFloat) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent) + 0.0722 * linear(color.blueComponent)
    }
}
