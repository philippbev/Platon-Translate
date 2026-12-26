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

    // One color per role, with its light and dark value. For now the system's neutral colors, which adapt by
    // themselves; `color(light, dark)` makes one of the app's own.
    static let panel = NSColor.windowBackgroundColor
    static let surface = NSColor.quinaryLabel
    static let field = NSColor.quaternaryLabelColor
    static let ink = NSColor.labelColor
    static let inkMuted = NSColor.secondaryLabelColor
    static let placeholder = NSColor.placeholderTextColor
    /// At most one filled area per view.
    static let accent = NSColor.controlAccentColor
    static let onAccent = NSColor.alternateSelectedControlTextColor
    static let onAccentMuted = NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.8)
    /// Behind the corrected word.
    static let highlight = NSColor.controlAccentColor.withAlphaComponent(0.2)
    static let danger = NSColor.systemRed

    static func color(_ light: Int, _ dark: Int) -> NSColor {
        func rgb(_ value: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(value >> 16 & 0xff) / 255, green: CGFloat(value >> 8 & 0xff) / 255,
                    blue: CGFloat(value & 0xff) / 255, alpha: 1)
        }
        return NSColor(name: nil) { rgb($0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light) }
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
