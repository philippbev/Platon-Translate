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

    // Soot ink: black, white and neutral gray. One color per role, each with its light and dark value.
    static let panel = color(0xf6f6f7, 0x242426)
    static let surface = color(0xeaeaec, 0x313134)
    static let field = color(0xdbdbdf, 0x434348)
    static let ink = color(0x1a1a1c, 0xf0f0f2)
    static let inkMuted = color(0x59595f, 0xb9b9bf)
    static let placeholder = color(0x6a6a70, 0xa0a0a6)
    /// Nearly white in the dark appearance, so everything on it needs `onAccent`. At most one filled area per view.
    /// AccentColor in Assets.xcassets has the same values for the system's own menus, tabs and focus rings.
    /// An accent color chosen in the System Settings wins, with the system's text color on it.
    static let accent = color(0x1f1f23, 0xededf0, ifChosen: .controlAccentColor)
    static let onAccent = color(0xffffff, 0x1a1a1c, ifChosen: .alternateSelectedControlTextColor)
    static let onAccentMuted = color(0xd2d2d8, 0x4c4c52, ifChosen: .alternateSelectedControlTextColor)
    /// Behind the corrected word and selected text.
    static let highlight = color(0xcfcfd6, 0x5a5a62)
    static let danger = color(0xa8281c, 0xffa396)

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

    /// Any other button next to it. Only the prominent style shows a tint as it is.
    func quietButton() -> some View {
        buttonStyle(.borderedProminent).tint(.theme(Theme.field)).foregroundStyle(.theme(Theme.ink))
    }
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

/// The system's switch always has a white knob, which would vanish on the nearly white accent color of the
/// dark appearance. On is filled, off is only an outline, so the state is clear without any color.
struct InkSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        LabeledContent {
            Button { configuration.isOn.toggle() } label: { InkSwitch(isOn: configuration.isOn) }
                .buttonStyle(.plain)
        } label: {
            configuration.label
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }
}

private struct InkSwitch: View {
    @Environment(\.isEnabled) private var isEnabled
    let isOn: Bool

    var body: some View {
        Capsule()
            .fill(.theme(Theme.accent).opacity(isOn ? 1 : 0))
            .strokeBorder(.theme(isOn ? Theme.accent : Theme.inkMuted), lineWidth: 1.5)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(.theme(isOn ? Theme.onAccent : Theme.inkMuted))
                    .frame(width: 19, height: 10)
                    .padding(3)
            }
            .frame(width: 36, height: 16)
            .contentShape(.capsule)
            .opacity(isEnabled ? 1 : 0.4)
            .quickAnimation(value: isOn)
    }
}

extension NSText {
    /// For single-line fields: the system writes white on its light gray selection, which it makes from the accent color.
    func withReadableSelection() -> NSText {
        (self as? NSTextView)?.selectedTextAttributes = [.backgroundColor: Theme.highlight, .foregroundColor: Theme.ink]
        return self
    }
}
