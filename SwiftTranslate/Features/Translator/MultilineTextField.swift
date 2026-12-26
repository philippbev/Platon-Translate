import SwiftUI
import AppKit

/// Multiline plain text editor based on NSTextView, with placeholder and one marked range.
struct MultilineTextField: NSViewRepresentable {
    @Binding var text: String
    var placeholder = ""
    var placeholderColor = Theme.placeholder
    var label = ""
    let font: NSFont
    var isEditable = true
    var highlight: NSRange?
    var onPaste: (() -> Void)?

    /// Height the text needs at this width, including the insets.
    static func height(of text: String, font: NSFont, width: CGFloat) -> CGFloat {
        // An empty last line is not measured, although the cursor stands in it.
        let measured = text.isEmpty || text.last?.isNewline == true ? text + " " : text
        let storage = NSTextStorage(string: measured, attributes: [.font: font])
        let container = NSTextContainer(size: NSSize(width: width - 2 * Theme.textInset.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        let layout = NSLayoutManager()
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        return ceil(layout.usedRect(for: container).height) + 2 * Theme.textInset.height
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let sv = TextScrollView()
        sv.hasVerticalScroller = true
        sv.autohidesScrollers = true
        sv.scrollerStyle = .overlay
        sv.drawsBackground = false
        sv.borderType = .noBorder

        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        let tv = PlaceholderTextView(frame: .zero, textContainer: container)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.autoresizingMask = [.width]
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.delegate = context.coordinator
        tv.isSelectable = true
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isAutomaticTextCompletionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.textContainerInset = Theme.textInset
        tv.drawsBackground = false
        tv.insertionPointColor = Theme.accent
        tv.selectedTextAttributes = [.backgroundColor: Theme.highlight]
        tv.setAccessibilityLabel(label)
        sv.documentView = tv
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        guard let tv = sv.documentView as? PlaceholderTextView else { return }
        let coordinator = context.coordinator
        coordinator.parent = self
        if tv.isEditable != isEditable { tv.isEditable = isEditable }
        if tv.placeholderText != placeholder { tv.placeholderText = placeholder }
        tv.placeholderColor = placeholderColor
        if tv.placeholderFont != font { tv.placeholderFont = font }
        tv.onPaste = { coordinator.parent.onPaste?() }

        // The binding reflects native edits already. A different value is a
        // programmatic change (swap or history selection), even while focused.
        let isNewText = tv.string != text
        if isNewText {
            tv.string = text
            tv.needsDisplay = true
        }
        if isNewText || coordinator.highlight != highlight || coordinator.font != font {
            coordinator.font = font
            coordinator.highlight = highlight
            applyAttributes(to: tv)
            // The height was still that of the text without its font.
            tv.sizeToFit()
        }
    }

    private func applyAttributes(to tv: NSTextView) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: Theme.ink
        ]
        tv.typingAttributes = attributes
        guard let storage = tv.textStorage else { return }
        storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        if let highlight, NSMaxRange(highlight) <= storage.length {
            storage.addAttribute(.backgroundColor, value: Theme.highlight, range: highlight)
        }
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MultilineTextField
        var highlight: NSRange?
        var font: NSFont?

        init(_ parent: MultilineTextField) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string
        }

        /// Tab moves between the columns instead of inserting a tab, Esc is left to the panel.
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertTab(_:)): textView.window?.selectNextKeyView(nil)
            case #selector(NSResponder.insertBacktab(_:)): textView.window?.selectPreviousKeyView(nil)
            case #selector(NSResponder.cancelOperation(_:)): textView.window?.cancelOperation(nil)
            default: return false
            }
            return true
        }
    }
}

/// Keeps the text view at least as tall as the visible area, so a click below the text focuses it.
private final class TextScrollView: NSScrollView {
    override func tile() {
        super.tile()
        guard let tv = documentView as? NSTextView, tv.minSize.height != contentSize.height else { return }
        tv.minSize = NSSize(width: 0, height: contentSize.height)
        tv.sizeToFit()
    }
}

// MARK: - NSTextView subclass with placeholder + paste detection

final class PlaceholderTextView: NSTextView {
    var placeholderText = "" { didSet { needsDisplay = true } }
    var placeholderColor = Theme.placeholder
    var placeholderFont: NSFont? { didSet { needsDisplay = true } }
    var onPaste: (() -> Void)?

    override func paste(_ sender: Any?) {
        super.paste(sender)
        onPaste?()
    }

    /// Always at the inset. By default the text is centered while the view has not reached its final height.
    override var textContainerOrigin: NSPoint { NSPoint(x: textContainerInset.width, y: textContainerInset.height) }

    /// The panel is about to grow for a text that fits; scrolling to the cursor would move it for a moment.
    override func scrollRangeToVisible(_ range: NSRange) {
        guard let layoutManager, let textContainer else { return super.scrollRangeToVisible(range) }
        layoutManager.ensureLayout(for: textContainer)
        let height = layoutManager.usedRect(for: textContainer).height + 2 * textContainerInset.height
        if height > Theme.maxTextHeight { super.scrollRangeToVisible(range) } else { scroll(.zero) }
    }

    override var acceptsFirstResponder: Bool { isSelectable }
    override var needsPanelToBecomeKey: Bool { isEditable }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        NSAttributedString(string: placeholderText, attributes: [
            .foregroundColor: placeholderColor, .font: placeholderFont ?? .systemFont(ofSize: 15)
        ]).draw(at: NSPoint(x: textContainerInset.width, y: textContainerInset.height))
    }
}
