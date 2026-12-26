import SwiftUI

/// The window below the menu bar icon: system material and shadow.
final class PopoverPanel: NSPanel {
    static let resizeDuration = 0.2
    /// Height the content asks for. The panel follows it, its top edge stays in place.
    private(set) var contentHeight: CGFloat = 170

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    /// Esc
    override func cancelOperation(_ sender: Any?) { AppDelegate.shared?.closePanel() }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Theme.panelWidth, height: 170),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .popUpMenu
        // Opens where the user is, also above another app in full screen.
        // macOS may refuse to activate the app; by default a panel would then stay hidden.
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        isMovable = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        // This panel contains an editor and must receive keyboard events after
        // activation, including when opened from another app or another Space.
        becomesKeyOnlyIfNeeded = false
        title = AppVariant.name
    }

    override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
        super.fieldEditor(createFlag, for: object)?.withReadableSelection()
    }

    func setContent(_ content: some View) {
        let bounds = NSRect(origin: .zero, size: frame.size)
        // The material of system menus and popovers. It respects "Reduce transparency" and
        // "Increase contrast" by itself.
        let glass = NSGlassEffectView(frame: bounds)
        glass.cornerRadius = Theme.cornerRadius
        // The panel color in between keeps text readable above any background.
        let host = NSHostingView(rootView: content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(.theme(Theme.ink))
            .background(.theme(Theme.panel).opacity(0.97)))
        host.sizingOptions = []
        host.frame = bounds
        // Without the clip, the window shadow would follow the square corners.
        let clip = NSView(frame: bounds)
        clip.wantsLayer = true
        clip.layer?.cornerRadius = Theme.cornerRadius
        clip.layer?.cornerCurve = .continuous
        clip.layer?.masksToBounds = true
        for view in [glass, host] {
            view.autoresizingMask = [.width, .height]
            clip.addSubview(view)
        }
        contentView = clip
    }

    func setContentHeight(_ height: CGFloat) {
        // Called during layout, where a window must not be resized.
        DispatchQueue.main.async { [self] in
            let height = height.rounded(.up)
            guard height != contentHeight else { return }
            contentHeight = height
            let target = NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
            guard isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
                setFrame(target, display: true)
                invalidateShadow()
                return
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Self.resizeDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().setFrame(target, display: true)
            } completionHandler: { [weak self] in
                self?.invalidateShadow()
            }
        }
    }
}

/// Fills the panel with its content and reports the height the content would like to have.
struct PanelLayout: Layout {
    let onHeightChange: (CGFloat) -> Void

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let content = subviews.first else { return }
        onHeightChange(content.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height)
        content.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
