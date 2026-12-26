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
    /// Esc
    override func cancelOperation(_ sender: Any?) { AppDelegate.shared?.closePanel() }
}

// MARK: - AppDelegate

@available(macOS 26.0, *)
@Observable
@MainActor
class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static var shared: AppDelegate?

    private let panelWidth = Theme.panelWidth
    private var panelHeight: CGFloat = 170
    private let menuBarGap: CGFloat = 6
    private let screenMargin: CGFloat = 8

    private var statusItem: NSStatusItem?
    private var panel: PopoverPanel?
    private(set) var appState_: AppState?
    private var settingsWindow: NSWindow?
    private var clickOutsideMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        NSApp.setActivationPolicy(.accessory)

        let state = AppState()
        self.appState_ = state
        state.localModel.loadSavedModel()

        let p = PopoverPanel(
            contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        p.level = .popUpMenu
        // Opens where the user is, also above another app in full screen.
        // macOS may refuse to activate the app; by default a panel would then stay hidden.
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        p.isMovable = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        // This panel contains an editor and must receive keyboard events after
        // activation, including when opened from another app or another Space.
        p.becomesKeyOnlyIfNeeded = false
        p.delegate = self
        p.title = AppVariant.name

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
        p.contentView = hc.view

        panel = p

        // Status item
        let item = NSStatusBar.system.statusItem(
            withLength: AppVariant.isPrototype ? NSStatusItem.variableLength : NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: AppVariant.isPrototype ? "flask.fill" : "character.bubble.fill",
                                   accessibilityDescription: AppVariant.name)
            if AppVariant.isPrototype {
                button.title = "Proto"
                button.imagePosition = .imageLeading
            }
            button.action = #selector(handleStatusItemClick)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item

        Task {
            await state.verifyLanguagePacks()
            if state.needsSetup { await openPanelAtLaunch() }
        }
    }

    /// A menu bar app shows nothing at launch, so an unfinished setup has to open by itself.
    private func openPanelAtLaunch() async {
        // The menu bar places the new icon asynchronously; the panel is aligned to it.
        for _ in 0..<20 where (statusItem?.button?.window?.frame.minY ?? 0) <= 0 {
            try? await Task.sleep(for: .milliseconds(100))
        }
        if panel?.isVisible == false { showPanel() }
    }

    /// Opening the app again while it is running shows the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if panel?.isVisible == false, settingsWindow == nil { showPanel() }
        return false
    }

    /// The panel floats above normal dialogs, so it makes room while the folder is being chosen.
    func chooseModelFolder() {
        closePanel()
        Task {
            NSApp.activate(ignoringOtherApps: true)
            appState_?.localModel.chooseFolder()
            showPanel()
        }
    }

    @objc func handleStatusItemClick() {
        // Accessibility clients press the icon without a mouse event.
        if NSApp.currentEvent?.type == .rightMouseUp { showContextMenu() } else { togglePanel() }
    }

    private func showContextMenu() {
        let menu = NSMenu()
        let settingsItem = NSMenuItem(title: L("menu.settings"), action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: String(format: L("menu.quit %@"), AppVariant.name), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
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
        win.title = AppVariant.isPrototype ? "\(AppVariant.name) – \(L("settings"))" : L("settings")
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

        // Panel hangs below the menu bar, clamped to stay inside the visible frame
        let top = min(buttonRect.minY, visible.maxY) - menuBarGap
        let panelY = max(visible.minY + screenMargin, top - panelHeight)
        panel.setFrame(NSRect(x: originX, y: panelY, width: panelWidth, height: panelHeight), display: false)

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
                // An unfinished setup stays open until it is completed, skipped or closed by its icon.
                if self.appState_?.needsSetup == true { return }
                let loc = event.locationInWindow
                let screenLoc = event.window?.convertToScreen(NSRect(origin: loc, size: .zero)).origin ?? loc
                if !panel.frame.contains(screenLoc) {
                    self.closePanel()
                }
            }
        }
    }

    /// Follows the height of the content. The top edge stays in place.
    func setPanelHeight(_ height: CGFloat) {
        // Called during layout, where a window must not be resized.
        DispatchQueue.main.async { [self] in
            guard let panel, height != panelHeight else { return }
            panelHeight = height
            let frame = panel.frame
            panel.setFrame(NSRect(x: frame.minX, y: frame.maxY - height, width: panelWidth, height: height), display: true)
            panel.invalidateShadow()
        }
    }

    func closePanel() {
        if panel?.isVisible == true { appState_?.panelClosed() }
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
            // The next text replaces the previous one, as in Spotlight.
            if panel.firstResponder === tv { tv.selectAll(nil); return }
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
        // Switching to another app closes the panel like a click outside does.
        if appState_?.needsSetup == false { closePanel() }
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
