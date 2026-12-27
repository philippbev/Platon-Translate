import AppKit
import SwiftUI

/// The list below a word of the translation. Its window never takes the keyboard, so typing goes on in the text.
@MainActor
final class AlternativesPopup {
    struct Actions {
        let choose: (Int) -> Void
        let loadModel: () -> Void
    }

    private(set) var window: NSPanel?
    private static let gap: CGFloat = 4

    func show(_ choice: WordChoice, canLoad: Bool, isLoading: Bool, below textView: NSTextView, actions: Actions) {
        guard let parent = textView.window, parent.isVisible else { return close() }
        let window = window ?? makeWindow()
        let view = ClickThroughHostingView(rootView: AlternativesList(choice: choice, canLoad: canLoad, isLoading: isLoading, actions: actions))
        window.contentView = view
        window.appearance = parent.effectiveAppearance
        let size = view.fittingSize
        // The first line of the selection, in screen coordinates
        let word = textView.firstRect(forCharacterRange: choice.selection.nsRange, actualRange: nil)
        let screen = (parent.screen ?? NSScreen.main)?.visibleFrame ?? parent.frame
        var origin = NSPoint(x: word.minX - AlternativesList.inset, y: word.minY - Self.gap - size.height)
        if origin.y < screen.minY { origin.y = word.maxY + Self.gap }
        origin.x = max(screen.minX, min(origin.x, screen.maxX - size.width))
        window.setFrame(NSRect(origin: origin, size: size), display: true)
        if window.parent == nil {
            window.level = parent.level
            parent.addChildWindow(window, ordered: .above)
        }
        window.invalidateShadow()
    }

    func close() {
        guard let window else { return }
        window.parent?.removeChildWindow(window)
        window.orderOut(nil)
        self.window = nil
    }

    private func makeWindow() -> NSPanel {
        let window = PassivePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        self.window = window
        return window
    }
}

private final class PassivePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The window is never the active one, so its first click has to count.
private final class ClickThroughHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct AlternativesList: View {
    static let inset: CGFloat = 14
    private static let rowHeight: CGFloat = 26
    let choice: WordChoice
    let canLoad: Bool
    let isLoading: Bool
    let actions: AlternativesPopup.Actions
    @State private var hovered: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch choice.state {
            case .loading:
                ProgressView()
                    .controlSize(.small)
                    .frame(height: Self.rowHeight)
                    .padding(.horizontal, Self.inset - 5)
                    .accessibilityLabel(L("alternatives.loading"))
            case .unavailable:
                message(L(isLoading ? "model.status.loading" : "alternatives.needsmodel"))
                if canLoad { row(L("model.load"), isMarked: true) { actions.loadModel() } }
            case .options(let options) where options.isEmpty:
                message(L("alternatives.none"))
            case .options(let options):
                ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                    row(option, isMarked: index == (hovered ?? choice.index)) { actions.choose(index) }
                        .onHover { hovered = $0 ? index : nil }
                }
            }
        }
        .padding(5)
        .frame(minWidth: 130, alignment: .leading)
        .fixedSize()
        .foregroundStyle(.theme(Theme.ink))
        .background(.theme(Theme.panel), in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.theme(Theme.field)) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(format: L("alternatives.label %@"), choice.selection.word))
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.theme(Theme.inkMuted))
            .frame(height: Self.rowHeight)
            .padding(.horizontal, Self.inset - 5)
    }

    private func row(_ title: String, isMarked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
                .padding(.horizontal, Self.inset - 5)
                .background(.theme(Theme.field).opacity(isMarked ? 1 : 0), in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isMarked ? .isSelected : [])
    }
}
