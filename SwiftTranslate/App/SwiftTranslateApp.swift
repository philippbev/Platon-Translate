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

// MARK: - AppDelegate

@available(macOS 26.0, *)
@Observable
@MainActor
class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static var shared: AppDelegate?

    private let menuBarGap: CGFloat = 6
    private let screenMargin: CGFloat = 8

    private var statusItem: NSStatusItem?
    /// Set outside of this class only by the operation check in Snapshots.
    var panel: PopoverPanel?
    private(set) var appState_: AppState?
    private var settingsWindow: NSWindow?
    private var clickOutsideMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        #if SNAPSHOTS
        Snapshots.start()
        #else
        NSApp.setActivationPolicy(.accessory)
        start()
        #endif
    }

    private func start() {
        let state = AppState()
        self.appState_ = state
        state.localModel.loadSavedModel()
        state.updater.start()

        let p = PopoverPanel()
        p.delegate = self
        p.setContent(
            MenuBarView { [weak p] in p?.setContentHeight($0) }
                .environment(state)
                .task {
                    HotkeyManager.shared.setup {
                        AppDelegate.shared?.togglePanel()
                    }
                }
        )
        panel = p

        // Status item
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = AppVariant.menuBarImage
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
        if let updater = appState_?.updater, case .available(let version) = updater.phase {
            let item = NSMenuItem(title: String(format: L("menu.update %@"), version), action: #selector(installUpdate), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        if let model = appState_?.localModel, [.loading, .ready, .unloaded].contains(model.status) {
            // Without an action, an item is only a line of text.
            let detail = model.memoryText.map { " (\($0))" } ?? ""
            menu.addItem(NSMenuItem(title: model.statusText + detail, action: nil, keyEquivalent: ""))
            if model.status != .loading {
                let isLoaded = model.status == .ready
                let item = NSMenuItem(title: L(isLoaded ? "model.unload" : "model.load"),
                                      action: isLoaded ? #selector(unloadModel) : #selector(loadModel), keyEquivalent: "")
                item.target = self
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        menu.addItem(NSMenuItem(title: String(format: L("menu.quit %@"), AppVariant.name), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func installUpdate() { appState_?.updater.install() }
    @objc private func unloadModel() { appState_?.unloadModel() }
    @objc private func loadModel() { appState_?.localModel.loadAgain() }

    @objc func openSettings() {
        if panel?.isVisible == true { closePanel() }
        if let win = settingsWindow, win.isVisible {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        guard let state = appState_ else { return }
        let win = NSWindow.settings(state: state)
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self
        settingsWindow = win
        win.makeKeyAndOrderFront(nil)
        // Otherwise the shortcut recorder has the focus and the next key press changes the shortcut.
        win.makeFirstResponder(nil)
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
        let idealX = buttonRect.midX - Theme.panelWidth / 2
        let maxX = screenFrame.maxX - Theme.panelWidth - screenMargin
        let minX = screenFrame.minX + screenMargin
        let originX = max(minX, min(idealX, maxX))

        // Panel hangs below the menu bar, clamped to stay inside the visible frame
        let top = min(buttonRect.minY, visible.maxY) - menuBarGap
        let panelY = max(visible.minY + screenMargin, top - panel.contentHeight)
        panel.setFrame(NSRect(x: originX, y: panelY, width: Theme.panelWidth, height: panel.contentHeight), display: false)

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)

        // Focus the input text view. Retry a few times because SwiftUI lays out
        // the view tree asynchronously and the panel needs to be key first.
        focusInput()

        // Short delay so the click that opened the panel doesn't immediately close it
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, panel.isVisible else { return }
            self.clickOutsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard let self, let panel = self.panel else { return }
                // An unfinished setup stays open until it is completed, skipped or closed by its icon.
                if self.appState_?.keepsPanelOpen == true { return }
                let loc = event.locationInWindow
                let screenLoc = event.window?.convertToScreen(NSRect(origin: loc, size: .zero)).origin ?? loc
                if !panel.frame.contains(screenLoc) {
                    self.closePanel()
                }
            }
        }
    }

    func closePanel() {
        if panel?.isVisible == true { appState_?.panelClosed() }
        panel?.orderOut(nil)
        appState_?.showsHistory = false
        if let monitor = clickOutsideMonitor {
            NSEvent.removeMonitor(monitor)
            clickOutsideMonitor = nil
        }
    }

    /// When the panel opens and after leaving the history, typing goes to the original.
    /// The next text replaces the previous one, as in Spotlight.
    func focusInput() {
        focus(NSTextView.self, where: { $0.isEditable }) { $0.selectAll(nil) }
    }

    /// The arrow keys and Return go to the list. SwiftUI's own focus does not reach it in this panel.
    func focusHistory() {
        // The rows draw their selection themselves: the system's text on it would be white in the dark appearance too.
        focus(NSTableView.self) { $0.selectionHighlightStyle = .none }
    }

    private func focus<T: NSView>(_ type: T.Type, attempt: Int = 0, where predicate: @escaping (T) -> Bool = { _ in true },
                                  then action: @escaping (T) -> Void = { _ in }) {
        guard attempt < 8, let panel, panel.isVisible else { return }
        if let view = panel.contentView?.firstDescendant(ofType: type, where: predicate),
           panel.makeFirstResponder(view), panel.firstResponder === view {
            action(view)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * Double(attempt + 1)) { [weak self] in
            self?.focus(type, attempt: attempt + 1, where: predicate, then: action)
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
        if appState_?.keepsPanelOpen == false { closePanel() }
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
