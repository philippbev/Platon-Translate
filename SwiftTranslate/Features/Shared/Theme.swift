import SwiftUI

/// Measures and colors of the app.
enum Theme {
    static let panelWidth: CGFloat = 600
    static let cornerRadius: CGFloat = 22
    /// Even distance between the window edge and everything inside.
    static let margin: CGFloat = 10
    /// Concentric with the window.
    static let surfaceRadius = cornerRadius - margin
    static let columnGap: CGFloat = 10
    static let columnWidth = (panelWidth - 2 * margin - columnGap) / 2
    static let textInset = NSSize(width: 12, height: 10)
    static let maxTextHeight: CGFloat = 400

    static let surfaceShape = RoundedRectangle(cornerRadius: surfaceRadius, style: .continuous)

    // Marble and olive, each for the light and the dark appearance.
    static let panel = color(0xf7f8f5, 0x1f221c)
    static let surface = color(0xe9ece3, 0x2b2f26)
    static let field = color(0xdce0d3, 0x3b4034)
    static let ink = color(0x1c1f18, 0xedefe8)
    static let inkMuted = color(0x585e4f, 0xabb1a1)
    static let placeholder = color(0x6a7060, 0x969c8b)
    /// Separators, only in the settings.
    static let line = color(0xd3d7ca, 0x3a3f33)
    /// At most one filled area per view. AccentColor in Assets.xcassets has the same values for AppKit's own controls.
    /// An accent color chosen in the System Settings wins, with the system's text color on it.
    static let accent = color(0x566b2a, 0xb3c57c, ifChosen: .controlAccentColor)
    static let onAccent = color(0xffffff, 0x1c220f, ifChosen: .alternateSelectedControlTextColor)
    static let onAccentMuted = color(0xe6ecd6, 0x3a4520, ifChosen: .alternateSelectedControlTextColor)
    /// Behind the corrected word.
    static let highlight = color(0xd3dcb9, 0x4c5832)
    static let danger = color(0xa8281c, 0xff9c8f)

    private static var hasChosenAccent: Bool { UserDefaults.standard.object(forKey: "AppleAccentColor") != nil }

    private static func color(_ light: Int, _ dark: Int, ifChosen chosen: NSColor? = nil) -> NSColor {
        func rgb(_ value: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(value >> 16 & 0xff) / 255, green: CGFloat(value >> 8 & 0xff) / 255,
                    blue: CGFloat(value & 0xff) / 255, alpha: 1)
        }
        let (light, dark) = (rgb(light), rgb(dark))
        return NSColor(name: nil) {
            if let chosen, hasChosenAccent { return chosen }
            return $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }
}

extension ShapeStyle where Self == Color {
    static func theme(_ color: NSColor) -> Color { Color(nsColor: color) }
}

/// Typeface of the original and the translation. Controls always use the system font.
enum TextFont: String, CaseIterable, Identifiable {
    case newYork, sfPro, sfProRounded

    var id: Self { self }

    /// Product names, the same in every language.
    var name: String {
        switch self {
        case .newYork: "New York"
        case .sfPro: "SF Pro"
        case .sfProRounded: "SF Pro Rounded"
        }
    }

    private var design: NSFontDescriptor.SystemDesign {
        switch self {
        case .newYork: .serif
        case .sfPro: .default
        case .sfProRounded: .rounded
        }
    }

    /// Words and single sentences are larger than longer texts.
    func font(for text: String) -> NSFont {
        let isShort = text.count <= 90 && !text.contains(where: \.isNewline)
        let font = NSFont.systemFont(ofSize: isShort ? 18 : 14.5)
        return font.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: 0) } ?? font
    }
}

extension View {
    /// Short system-like animation, none with "Reduce motion".
    func quickAnimation(value: some Equatable) -> some View { modifier(QuickAnimation(value: value)) }

    /// The set-apart area that holds the translation. Outlined only with "Increase contrast".
    func surfaceBackground() -> some View { modifier(SurfaceBackground()) }

    /// The one main button of a view, with readable text on the accent color in both appearances.
    func prominentButton() -> some View { modifier(ProminentButton()) }
}

private struct QuickAnimation<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let value: Value

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : .smooth(duration: PopoverPanel.resizeDuration), value: value)
    }
}

private struct SurfaceBackground: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .background(.theme(Theme.surface), in: Theme.surfaceShape)
            .overlay { if contrast == .increased { Theme.surfaceShape.strokeBorder(.theme(Theme.inkMuted)) } }
    }
}

private struct ProminentButton: ViewModifier {
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .buttonStyle(.borderedProminent)
            .tint(.theme(Theme.accent))
            // Disabled or in the background, the button has no accent color.
            .foregroundStyle(appearsActive && isEnabled ? AnyShapeStyle(.theme(Theme.onAccent)) : AnyShapeStyle(.primary))
    }
}
