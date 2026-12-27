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
    /// A new text equal to this one is entered like typed text, so ⌘Z takes it back.
    var undoableText: String?
    /// Only for the translation: the list of other words for one that was double-clicked.
    var alternatives: Alternatives?

    struct Alternatives {
        let choice: WordChoice?
        let canLoad: Bool
        let isLoading: Bool
        let request: (NSRange) -> Void
        let move: (Int) -> Void
        /// nil = the marked one
        let choose: (Int?) -> Void
        let dismiss: () -> Void
        let loadModel: () -> Void
    }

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
        sv.onScroll = { [weak coordinator = context.coordinator] in coordinator?.dismissAlternatives() }
        return sv
    }

    static func dismantleNSView(_ sv: NSScrollView, coordinator: Coordinator) { coordinator.popup.close() }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        guard let tv = sv.documentView as? PlaceholderTextView else { return }
        let coordinator = context.coordinator
        coordinator.parent = self
        if tv.isEditable != isEditable { tv.isEditable = isEditable }
        if tv.placeholderText != placeholder { tv.placeholderText = placeholder }
        tv.placeholderColor = placeholderColor
        if tv.placeholderFont != font { tv.placeholderFont = font }
        tv.onPaste = { coordinator.parent.onPaste?() }
        tv.onAlternatives = alternatives == nil ? nil : { coordinator.parent.alternatives?.request($0) }
        tv.onResign = { [weak coordinator] in coordinator?.dismissAlternatives() }
        defer { showAlternatives(in: tv, coordinator: coordinator) }

        // The binding reflects native edits already. A different value is a
        // programmatic change (swap or history selection), even while focused.
        let isNewText = tv.string != text
        if isNewText {
            if text == undoableText {
                enter(text, in: tv)
            } else {
                tv.string = text
                // Earlier edits belong to another text; ⌘Z would bring parts of it back.
                coordinator.undoManager.removeAllActions()
            }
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

    /// Replaces only what differs, as an edit of the user.
    private func enter(_ text: String, in tv: NSTextView) {
        let old = tv.string as NSString, new = text as NSString
        let shared = min(old.length, new.length)
        var prefix = 0, suffix = 0
        while prefix < shared, old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
        while suffix < shared - prefix,
              old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix) { suffix += 1 }
        let range = NSRange(location: prefix, length: old.length - prefix - suffix)
        let replacement = new.substring(with: NSRange(location: prefix, length: new.length - prefix - suffix))
        tv.breakUndoCoalescing()
        guard tv.shouldChangeText(in: range, replacementString: replacement) else { tv.string = text; return }
        tv.textStorage?.replaceCharacters(in: range, with: replacement)
        tv.didChangeText()
        tv.breakUndoCoalescing()
        tv.setSelectedRange(NSRange(location: prefix + (replacement as NSString).length, length: 0))
    }

    private func showAlternatives(in tv: NSTextView, coordinator: Coordinator) {
        guard let alternatives, let choice = alternatives.choice else { return coordinator.popup.close() }
        coordinator.popup.show(choice, canLoad: alternatives.canLoad, isLoading: alternatives.isLoading, below: tv,
                               actions: .init(choose: { alternatives.choose($0) }, loadModel: alternatives.loadModel))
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

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MultilineTextField
        var highlight: NSRange?
        var font: NSFont?
        let popup = AlternativesPopup()
        /// One for each column. By default both would share the window's.
        let undoManager = UndoManager()

        init(_ parent: MultilineTextField) { self.parent = parent }

        func undoManager(for view: NSTextView) -> UndoManager? { undoManager }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string
        }

        func dismissAlternatives() {
            guard popup.window != nil else { return }
            // Not while SwiftUI is updating its views.
            DispatchQueue.main.async { [weak self] in self?.parent.alternatives?.dismiss() }
        }

        /// The list belongs to the selected word.
        func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView, let choice = parent.alternatives?.choice,
                  NSIntersectionRange(tv.selectedRange(), choice.selection.nsRange) != choice.selection.nsRange else { return }
            dismissAlternatives()
        }

        /// While the list is open, it gets the arrow keys, Return and Esc.
        private func handledByAlternatives(_ selector: Selector) -> Bool {
            guard let alternatives = parent.alternatives, let choice = alternatives.choice else { return false }
            switch selector {
            case #selector(NSResponder.cancelOperation(_:)): alternatives.dismiss()
            case #selector(NSResponder.moveDown(_:)) where !choice.options.isEmpty: alternatives.move(1)
            case #selector(NSResponder.moveUp(_:)) where !choice.options.isEmpty: alternatives.move(-1)
            case #selector(NSResponder.insertNewline(_:)) where !choice.options.isEmpty: alternatives.choose(nil)
            // Return must not delete the word while the list is still empty.
            case #selector(NSResponder.insertNewline(_:)): alternatives.dismiss()
            default: return false
            }
            return true
        }

        /// Tab moves between the columns instead of inserting a tab, Esc is left to the panel.
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if handledByAlternatives(selector) { return true }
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
    var onScroll: (() -> Void)?

    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        onScroll?()
    }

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
    var onAlternatives: ((NSRange) -> Void)?
    var onResign: (() -> Void)?

    /// Returns only after the button was released, so a double click may also select several words.
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2 { showAlternatives(nil) }
    }

    @objc private func showAlternatives(_ sender: Any?) {
        guard isEditable, selectedRange().length > 0 else { return }
        onAlternatives?(selectedRange())
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        guard onAlternatives != nil, isEditable, selectedRange().length > 0 else { return menu }
        menu?.insertItem(.separator(), at: 0)
        menu?.insertItem(NSMenuItem(title: L("alternatives.show"), action: #selector(showAlternatives(_:)), keyEquivalent: ""), at: 0)
        return menu
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        item.action == #selector(showAlternatives(_:)) || super.validateUserInterfaceItem(item)
    }

    override func resignFirstResponder() -> Bool {
        let resigns = super.resignFirstResponder()
        if resigns { onResign?() }
        return resigns
    }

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
