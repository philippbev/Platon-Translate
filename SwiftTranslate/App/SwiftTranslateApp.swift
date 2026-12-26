import SwiftUI
import KeyboardShortcuts
import AppKit

@available(macOS 26.0, *)
@main
struct SwiftTranslateApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}

// MARK: - Popover Panel

final class PopoverPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// The decorative child window must never take keyboard focus from the editor.
final class ArrowPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Arrow View

/// Draws only the upward-pointing arrow tip, positioned above the panel content.
final class ArrowView: NSView {
    var arrowX: CGFloat = 170 { didSet { needsDisplay = true } }
    private let arrowHeight: CGFloat = 8
    private let arrowWidth: CGFloat = 16

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let ax = max(arrowWidth / 2, min(arrowX, bounds.width - arrowWidth / 2))
        ctx.beginPath()
        ctx.move(to: CGPoint(x: ax - arrowWidth / 2, y: 0))
        ctx.addLine(to: CGPoint(x: ax, y: arrowHeight))
        ctx.addLine(to: CGPoint(x: ax + arrowWidth / 2, y: 0))
        ctx.closePath()
        // Match the visual effect view's popover material colour (approximated)
        NSColor.windowBackgroundColor.withAlphaComponent(0.82).setFill()
        ctx.fillPath()
    }
}

// MARK: - AppDelegate

@available(macOS 26.0, *)
@Observable
@MainActor
class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static var shared: AppDelegate?

    private let panelWidth: CGFloat = 340
    private let panelHeight: CGFloat = 400
    private let arrowHeight: CGFloat = 8
    private let cornerRadius: CGFloat = 12
    private let screenMargin: CGFloat = 8

    private var statusItem: NSStatusItem?
    private var panel: PopoverPanel?
    private var arrowView: ArrowView?
    private(set) var appState_: AppState?
    private var settingsWindow: NSWindow?
    private var clickOutsideMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        NSApp.setActivationPolicy(.accessory)

        let state = AppState()
        self.appState_ = state
        Task { await state.verifyLanguagePacks() }
        state.localModel.loadSavedModel()

        // Panel sized to content only — no extra arrow space inside
        let p = PopoverPanel(
            contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight),
            styleMask: [.borderless],
            backing: .buffered,
            defer: true
        )
        p.level = .popUpMenu
        p.isMovable = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        // This panel contains an editor and must receive keyboard events after
        // activation, including when opened from another app or another Space.
        p.becomesKeyOnlyIfNeeded = false
        p.delegate = self

        // Blur background with rounded corners — clips everything inside uniformly
        let blur = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight))
        blur.material = .popover
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = cornerRadius
        blur.layer?.masksToBounds = true

        // SwiftUI content fills the blur view exactly
        let hc = NSHostingController(
            rootView: MenuBarView()
                .environment(state)
                .task {
                    HotkeyManager.shared.setup {
                        AppDelegate.shared?.togglePanel()
                    }
                }
        )
        hc.sizingOptions = []
        hc.view.frame = NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight)
        hc.view.autoresizingMask = [.width, .height]
        hc.view.wantsLayer = true
        hc.view.layer?.backgroundColor = NSColor.clear.cgColor
        blur.addSubview(hc.view)
        p.contentView = blur

        panel = p

        // Separate arrow window that floats above the panel, no interaction
        let arrowWin = ArrowPanel(
            contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: arrowHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        arrowWin.level = .popUpMenu
        arrowWin.isMovable = false
        arrowWin.isOpaque = false
        arrowWin.backgroundColor = .clear
        arrowWin.hasShadow = false
        arrowWin.isReleasedWhenClosed = false
        arrowWin.ignoresMouseEvents = true

        let av = ArrowView(frame: NSRect(x: 0, y: 0, width: panelWidth, height: arrowHeight))
        arrowWin.contentView = av
        arrowView = av
        p.addChildWindow(arrowWin, ordered: .above)

        // Status item
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "character.bubble.fill",
                                   accessibilityDescription: "SwiftTranslate")
            button.action = #selector(handleStatusItemClick)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
    }

    @objc func handleStatusItemClick() {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp { showContextMenu() } else { togglePanel() }
    }

    private func showContextMenu() {
        let menu = NSMenu()
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit SwiftTranslate", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    @objc func openSettings() {
        if panel?.isVisible == true { closePanel() }
        if let win = settingsWindow, win.isVisible {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        guard let state = appState_ else { return }
        let hc = NSHostingController(rootView: SettingsView().environment(state))
        let win = NSWindow(contentViewController: hc)
        win.title = "Settings"
        win.styleMask = [.titled, .closable]
        win.setContentSize(NSSize(width: 420, height: 580))
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self
        settingsWindow = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func togglePanel() {
        guard let panel else { return }
        if panel.isVisible { closePanel() } else { showPanel() }
    }

    private func showPanel() {
        guard let panel, let button = statusItem?.button else { return }

        let buttonRect = button.window?.convertToScreen(button.frame) ?? .zero
        let buttonMid = NSPoint(x: buttonRect.midX, y: buttonRect.midY)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(buttonMid) })
            ?? NSScreen.screens.first(where: { $0.frame.contains(buttonRect.origin) })
            ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame

        // Horizontal: use full screen width (menu bar doesn't reduce horizontal space)
        let screenFrame = screen.frame
        let idealX = buttonRect.midX - panelWidth / 2
        let maxX = screenFrame.maxX - panelWidth - screenMargin
        let minX = screenFrame.minX + screenMargin
        let originX = max(minX, min(idealX, maxX))

        // Arrow points at button center
        arrowView?.arrowX = buttonRect.midX - originX

        // Panel sits directly below the arrow, clamped to stay inside the visible frame
        let rawPanelY = buttonRect.minY - panelHeight - arrowHeight - 2
        let panelY = max(visible.minY + screenMargin, min(rawPanelY, visible.maxY - panelHeight - arrowHeight))
        panel.setFrameOrigin(NSPoint(x: originX, y: panelY))

        // Arrow window sits between menu bar and panel
        if let arrowWin = panel.childWindows?.first {
            arrowWin.setFrameOrigin(NSPoint(x: originX, y: panelY + panelHeight))
        }

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)

        // Focus the input text view. Retry a few times because SwiftUI lays out
        // the view tree asynchronously and the panel needs to be key first.
        focusInputField(in: panel, attempt: 0)

        // Short delay so the click that opened the panel doesn't immediately close it
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, panel.isVisible else { return }
            self.clickOutsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard let self, let panel = self.panel else { return }
                let loc = event.locationInWindow
                let screenLoc = event.window?.convertToScreen(NSRect(origin: loc, size: .zero)).origin ?? loc
                let expanded = NSRect(x: panel.frame.minX, y: panel.frame.minY,
                                      width: panel.frame.width, height: panel.frame.height + self.arrowHeight + 2)
                if !expanded.contains(screenLoc) {
                    self.closePanel()
                }
            }
        }
    }

    private func closePanel() {
        panel?.orderOut(nil)
        if let monitor = clickOutsideMonitor {
            NSEvent.removeMonitor(monitor)
            clickOutsideMonitor = nil
        }
    }

    private func focusInputField(in panel: NSPanel, attempt: Int) {
        guard attempt < 8, panel.isVisible else { return }
        if let tv = panel.contentView?.firstDescendant(ofType: NSTextView.self, where: { $0.isEditable }) {
            panel.makeFirstResponder(tv)
            if panel.firstResponder === tv { return }
        }
        let delay = 0.05 * Double(attempt + 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak panel] in
            guard let self, let panel else { return }
            self.focusInputField(in: panel, attempt: attempt + 1)
        }
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === settingsWindow { settingsWindow = nil }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if settingsWindow?.isVisible == true {
            NSApp.setActivationPolicy(.regular)
            settingsWindow?.makeKeyAndOrderFront(nil)
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

// MARK: - NSView helper

private extension NSView {
    func firstDescendant<T: NSView>(ofType type: T.Type, where predicate: (T) -> Bool = { _ in true }) -> T? {
        for sub in subviews {
            if let match = sub as? T, predicate(match) { return match }
            if let found = sub.firstDescendant(ofType: type, where: predicate) { return found }
        }
        return nil
    }
}
