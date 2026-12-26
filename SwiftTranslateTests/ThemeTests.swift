import AppKit
import Testing
@testable import SwiftTranslate

struct ThemeTests {
    @Test func ownColorFollowsTheAppearance() throws {
        let color = Theme.color(0x112233, 0xddeeff)
        for (name, red) in [(NSAppearance.Name.aqua, 0x11), (.darkAqua, 0xdd)] {
            try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                #expect(color.usingColorSpace(.sRGB).map { Int(($0.redComponent * 255).rounded()) } == red)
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
}
