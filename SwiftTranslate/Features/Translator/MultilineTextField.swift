import SwiftUI
import AppKit

/// Reliable multiline text input using NSTextView with native placeholder support.
struct MultilineTextField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String = ""
    var isEditable: Bool = true
    var onPaste: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSTextView.scrollableTextViewWithPlaceholder()
        guard let tv = sv.documentView as? PlaceholderTextView else { return sv }
        tv.delegate = context.coordinator
        tv.isEditable = isEditable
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
        tv.font = .systemFont(ofSize: 15)
        tv.textContainerInset = NSSize(width: 10, height: 10)
        tv.backgroundColor = .clear
        tv.drawsBackground = false
        sv.drawsBackground = false
        sv.borderType = .noBorder
        tv.placeholderText = placeholder
        tv.onPaste = { context.coordinator.parent.onPaste?() }
        return sv
    }

    static func dismantleNSView(_ sv: NSScrollView, coordinator: Coordinator) { }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        guard let tv = sv.documentView as? PlaceholderTextView else { return }
        tv.isEditable = isEditable
        tv.placeholderText = placeholder
        tv.onPaste = { context.coordinator.parent.onPaste?() }
        context.coordinator.parent = self

        // The binding reflects native edits already. A different value is a
        // programmatic change (swap or history selection), even while focused.
        if tv.string != text {
            tv.string = text
            tv.needsDisplay = true
        }
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MultilineTextField

        init(_ parent: MultilineTextField) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string
        }
    }
}

// MARK: - NSTextView subclass with placeholder + paste detection

final class PlaceholderTextView: NSTextView {
    var placeholderText: String = "" {
        didSet { needsDisplay = true }
    }
    var onPaste: (() -> Void)?

    override func paste(_ sender: Any?) {
        super.paste(sender)
        onPaste?()
    }

    override var acceptsFirstResponder: Bool { isSelectable }

    override var needsPanelToBecomeKey: Bool { isEditable }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        needsDisplay = true
        return result
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        needsDisplay = true
        return result
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.placeholderTextColor,
            .font: font ?? NSFont.systemFont(ofSize: 15)
        ]
        let inset = textContainerInset
        let x = inset.width + (textContainer?.lineFragmentPadding ?? 0)
        let y = inset.height
        NSAttributedString(string: placeholderText, attributes: attrs)
            .draw(at: NSPoint(x: x, y: y))
    }
}

// MARK: - NSScrollView factory

extension NSTextView {
    static func scrollableTextViewWithPlaceholder() -> NSScrollView {
        let sv = NSScrollView()
        sv.hasVerticalScroller = true
        sv.autohidesScrollers = true
        let tv = PlaceholderTextView(frame: sv.contentView.bounds)
        tv.minSize = NSSize(width: 0, height: sv.contentView.bounds.height)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                            height: CGFloat.greatestFiniteMagnitude)
        tv.autoresizingMask = [.width]
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.textContainer?.containerSize = NSSize(width: sv.contentView.bounds.width,
                                                height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        sv.documentView = tv
        return sv
    }
}
