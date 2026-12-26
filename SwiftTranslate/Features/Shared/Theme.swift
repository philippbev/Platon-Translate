import SwiftUI

/// Colors and measures of the app. Every text color has at least 4.5:1 contrast to its background.
enum Theme {
    static let panelWidth: CGFloat = 540
    static let cornerRadius: CGFloat = 14
    static let padding: CGFloat = 20
    static let dividerWidth: CGFloat = 1
    static let columnWidth = (panelWidth - dividerWidth) / 2

    static let backgroundNS = dynamic(0xFFFFFF, 0x242426)
    static let mutedNS = dynamic(0x62626A, 0xA9A9B1)
    static let placeholderNS = dynamic(0x74747C, 0x929299)
    static let highlightNS = dynamic(0xDBE8FD, 0x26436E)

    static let background = Color(nsColor: backgroundNS)
    static let hairline = Color(nsColor: dynamic(0xE6E6E9, 0x3A3A3D))
    static let muted = Color(nsColor: mutedNS)
    static let accent = Color(nsColor: dynamic(0x0A5BD3, 0x7DB2FF))
    static let onAccent = Color(nsColor: dynamic(0xFFFFFF, 0x16253D))
    static let hover = Color(nsColor: dynamic(0xF3F3F5, 0x2E2E31))
    static let error = Color(nsColor: dynamic(0xB3261E, 0xFF9A92))

    private static func dynamic(_ light: Int, _ dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
    }
}

struct Hairline: View {
    var body: some View { Theme.hairline.frame(height: 1).accessibilityHidden(true) }
}

/// The one filled button of a setup step.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(isEnabled ? Theme.onAccent : Theme.muted)
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(isEnabled ? Theme.accent : Theme.hover, in: .rect(cornerRadius: 7))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(.rect(cornerRadius: 7))
    }
}

/// Text or symbol that only shows a background under the pointer.
struct QuietButtonStyle: ButtonStyle {
    var color = Theme.muted
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .frame(minWidth: 28, minHeight: 26)
            .background(isHovered || configuration.isPressed ? Theme.hover : .clear, in: .rect(cornerRadius: 6))
            .contentShape(.rect(cornerRadius: 6))
            .onHover { isHovered = $0 }
    }
}
