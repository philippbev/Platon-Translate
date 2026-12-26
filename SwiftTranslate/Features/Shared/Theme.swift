import SwiftUI

/// Measures of the panel. Colors come from the system, so appearance, accent color and
/// contrast settings apply by themselves.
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

    static let surface = RoundedRectangle(cornerRadius: surfaceRadius, style: .continuous)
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
            .background(.quinary, in: Theme.surface)
            .overlay { if contrast == .increased { Theme.surface.strokeBorder(.secondary) } }
    }
}
