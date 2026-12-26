import AppKit
import Testing
@testable import SwiftTranslate

struct ThemeTests {
    @Test func nameAndMenuBarIcon() throws {
        #expect(AppVariant.name == "Platon Translate")
        let image = try #require(AppVariant.menuBarImage)
        #expect(image.isTemplate)
        #expect(image.size == NSSize(width: 18, height: 18))
        #expect(image.representations.contains { $0.pixelsWide == 36 })
    }
}
