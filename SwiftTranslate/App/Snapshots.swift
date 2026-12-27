#if SNAPSHOTS
import AppKit
import ScreenCaptureKit
import SwiftUI

/// Takes pictures of the app's own windows with invented texts (.github/scripts/snapshots.sh).
/// The windows stay behind all others, take no input and never become active. Settings, history and
/// pasteboard are temporary, so nothing of an installed copy is touched.
@available(macOS 26.0, *)
@MainActor
enum Snapshots {
    private static let suite = "SwiftTranslateSnapshots"
    private static let output = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] ?? "dist/screenshots/v2")
    private static let margin: CGFloat = 44
    private static var backdrop: NSWindow!
    private static var openWindow: NSWindow?

    private static let word = ("Vorschlag", "Suggestion")
    private static let nutshell = ("In einer Nussschale", "In a nutshell")
    private static let sentence = ("Können wir den Termin auf Freitag verschieben?", "Can we move the appointment to Friday?")
    private static let mail = (
        "Hallo zusammen,\n\nanbei die Zusammenfassung von gestern. Den Zeitplan habe ich angepasst, der Testlauf beginnt jetzt am 12. März. Falls ich etwas vergessen habe, sagt gerne Bescheid.\n\nViele Grüße\nAnna",
        "Hello everyone,\n\nAttached is the summary from yesterday. I have adjusted the schedule, and the test run now starts on March 12. If I forgot anything, please let me know.\n\nBest regards\nAnna")
    private static let others = [
        ("Der Zug hat zehn Minuten Verspätung.", "The train is ten minutes late."),
        ("Bitte schick mir die Unterlagen bis morgen Mittag.", "Please send me the documents by noon tomorrow."),
        ("Besprechungsraum", "Meeting room"),
        ("Das neue Regal passt genau in die Ecke neben dem Fenster.", "The new shelf fits exactly into the corner next to the window.")
    ]

    static func start() {
        // Such an app cannot become active, not even at launch. Stop at once if it ever does.
        NSApp.setActivationPolicy(.prohibited)
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            print("Stopped: the snapshot app became active")
            exit(1)
        }
        Task {
            do { try await run() } catch { print("Snapshots failed: \(error)"); exit(1) }
            exit(0)
        }
    }

    private static func run() async throws {
        looksActive()
        if let folder = ProcessInfo.processInfo.environment["MEMORY_CHECK"] {
            return try await memoryCheck(URL(fileURLWithPath: folder))
        }
        if let folder = ProcessInfo.processInfo.environment["DOWNLOAD_CHECK"] {
            return try await downloadCheck(URL(fileURLWithPath: folder))
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let screen = NSScreen.screens[0].visibleFrame
        backdrop = NSWindow(contentRect: NSRect(x: screen.midX - 370, y: screen.midY - 370, width: 740, height: 740),
                            styleMask: .borderless, backing: .buffered, defer: false)
        backdrop.contentView = NSHostingView(rootView: Backdrop())
        show(backdrop)

        for scheme in ["hell", "dunkel"] {
            NSApp.appearance = NSAppearance(named: scheme == "hell" ? .aqua : .darkAqua)
            NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
                for (name, color) in [("accent", NSColor.controlAccentColor), ("selection", .selectedContentBackgroundColor),
                                      ("text on it", .alternateSelectedControlTextColor), ("menu text", .selectedMenuItemTextColor),
                                      ("text selection", .selectedTextBackgroundColor), ("focus ring", .keyboardFocusIndicatorColor)] {
                    print("system \(name) \(scheme): \(color.usingColorSpace(.sRGB)?.description ?? "-")")
                }
            }
            try await panel("01_wort_\(scheme)") { fill($0, word) }
            try await panel("00_nussschale_\(scheme)") { fill($0, nutshell) }
            try await panel("02_satz_\(scheme)") { fill($0, sentence) }
            try await panel("03_mail_\(scheme)") { fill($0, mail) }
            try await panel("04_korrektur_\(scheme)") { state in
                state.sourceText = sentence.0
                state.translate()
                try await Task.sleep(for: .seconds(1))
                state.resultEdited(sentence.1.replacingOccurrences(of: "appointment", with: "meeting"))
                // Until the suggestion is there and "Copied" has disappeared.
                try await Task.sleep(for: .seconds(2.5))
            }
            try await panel("05_verlauf_\(scheme)") { $0.showsHistory = true }
            try await panel("07_leer_\(scheme)") { _ in }
            try await panel("08_einrichtung_\(scheme)", isSetUp: false) { _ in }
            try await panel("20_download_\(scheme)", isSetUp: false, download: .downloading(received: 2_340_000_000)) { _ in }
            try await panel("21_download_fehler_\(scheme)", isSetUp: false, download: .failed(.connection)) { _ in }
            try await panel("22_download_mit_apple_\(scheme)", isSetUp: false, download: .downloading(received: 2_340_000_000)) {
                $0.localModel.skipSetup()
                fill($0, sentence)
            }
            try await settings(scheme)
            for (name, isSetUp, download) in [("23_modell_fehlt", false, ModelDownloader.Status.idle),
                                              ("24_modell_download", false, .downloading(received: 2_340_000_000)),
                                              ("25_modell_download_fehler", false, .failed(.noSpace(needed: 7_860_000_000))),
                                              ("26_modell_geladen", true, .idle)] where isWanted(name) {
                try await modelTab("\(name)_\(scheme)", try await makeState(isSetUp: isSetUp, download: download, isDownloaded: isSetUp))
            }
        }
        try await panel("10_hoher_kontrast", contrast: .increased) { fill($0, mail) }
        // The panel must not take on the color of what is behind it.
        for (name, color) in [("gruen", Color.green), ("blau", .blue), ("warm", .orange)] {
            backdrop.contentView = NSHostingView(rootView: color)
            for scheme in ["hell", "dunkel"] {
                NSApp.appearance = NSAppearance(named: scheme == "hell" ? .aqua : .darkAqua)
                try await panel("16_grund_\(name)_\(scheme)") { fill($0, sentence) }
            }
        }
        backdrop.contentView = NSHostingView(rootView: Backdrop())
        NSApp.appearance = NSAppearance(named: .aqua)
        let long = (Array(repeating: mail.0, count: 6).joined(separator: "\n\n"), Array(repeating: mail.1, count: 6).joined(separator: "\n\n"))
        try await panel("11_langer_text") { state in
            fill(state, long)
            try await Task.sleep(for: .milliseconds(500))
            for view in textViews(in: openWindow?.contentView) {
                let needed = MultilineTextField.height(of: view.string, font: state.textFont.font(for: long.0), width: Theme.columnWidth)
                print("text view \(view.frame.height), needed \(needed)")
            }
        }
        try await panel("12_fehler") {
            $0.autoTranslateWhileTyping = false
            $0.sourceText = sentence.0
            $0.translationSessionUnavailable()
        }
        try await panel("14_entladen") { fill($0, sentence); $0.unloadModel() }
        try await panel("21_entladen_ohne_sprachpakete") { $0.onboardingCompleted = false; $0.unloadModel() }
        if isWanted("15_modell_entladen") {
            let state = try await makeState(isSetUp: true)
            state.unloadModel()
            try await modelTab("15_modell_entladen", state)
        }
        try await panel("18_update") { fill($0, sentence); $0.updater.found(version: "1.2.0") { _ in } }
        try await panel("13_kopiert") { fill($0, sentence); $0.copyResult() }
        if isWanted("check") { try await check() }
        if ProcessInfo.processInfo.environment["SNAPSHOT_ONLY"] == "menu" { try menus() }
        if ProcessInfo.processInfo.environment["SNAPSHOT_ONLY"] == "focus" { try await focusRing() }
        for font in TextFont.allCases {
            try await panel("schrift_satz_\(font.rawValue)") { $0.textFont = font; fill($0, sentence) }
            try await panel("schrift_mail_\(font.rawValue)") { $0.textFont = font; fill($0, mail) }
            // Changed while the text is shown.
            try await panel("schrift_wechsel_\(font.rawValue)") {
                $0.textFont = font == .sfPro ? .newYork : .sfPro
                fill($0, mail)
                try await Task.sleep(for: .milliseconds(600))
                $0.textFont = font
                try await Task.sleep(for: .milliseconds(500))
                for view in textViews(in: openWindow?.contentView) {
                    let needed = MultilineTextField.height(of: view.string, font: font.font(for: mail.0), width: Theme.columnWidth)
                    print("\(font.name): \(view.font?.familyName ?? "-"), text view \(view.frame.height), needed \(needed)")
                }
            }
        }
        try icons()
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    // MARK: - Operation

    /// Sends events to the own window only; the system's mouse, keyboard and focus are not involved.
    private static func check() async throws {
        let state = try await makeState(isSetUp: true)
        let panel = PopoverPanel()
        panel.setContent(MenuBarView { [weak panel] in panel?.setContentHeight($0) }.environment(state))
        panel.setFrameTopLeftPoint(NSPoint(x: backdrop.frame.minX + 70, y: backdrop.frame.maxY - margin))
        show(panel)
        AppDelegate.shared?.panel = panel
        let pause = Duration.milliseconds(500)
        func report(_ name: String, _ passed: Bool) {
            print("\(passed ? "OK    " : "FAILED") \(name) [focus \(panel.firstResponder.map { String(describing: type(of: $0)) } ?? "none"), active \(NSApp.isActive)]")
        }
        func press(_ code: UInt16, _ characters: String) async throws {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                panel.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: panel.windowNumber, context: nil, characters: characters,
                                                 charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!)
            }
            try await Task.sleep(for: pause)
        }
        /// Distances from the left and upper edge.
        func click(_ x: CGFloat, _ y: CGFloat) async throws {
            func event(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: panel.frame.height - y), modifierFlags: [],
                                   timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                   context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            NSApp.postEvent(event(.leftMouseUp), atStart: false)
            panel.sendEvent(event(.leftMouseDown))
            try await Task.sleep(for: pause)
        }
        let entries = state.history.entries
        report("Start", !NSApp.isActive)

        fill(state, sentence)
        try await Task.sleep(for: pause)
        try await click(274, 24)
        report("Tauschen dreht die Texte", state.sourceText == sentence.1 && state.targetLang == .german)

        try await click(570, 24)
        report("Verlauf öffnet sich", state.showsHistory)
        try await press(125, "\u{F701}")
        try await press(36, "\r")
        report("Pfeil und Return holen den zweiten Eintrag", !state.showsHistory && state.sourceText == entries[1].source)

        try await click(570, 24)
        try await click(200, 48 + 10 + 46 * 2.5)
        report("Klick holt den dritten Eintrag", !state.showsHistory && state.sourceText == entries[2].source)

        try await click(570, 24)
        try await press(53, "\u{1B}")
        report("Esc führt aus dem Verlauf zurück", !state.showsHistory && panel.isVisible)

        fill(state, sentence)
        try await Task.sleep(for: pause)
        let top = panel.frame.maxY
        var heights: Set<CGFloat> = [], isFixed = true
        fill(state, mail)
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(10))
            heights.insert(panel.frame.height)
            if abs(panel.frame.maxY - top) > 0.6 { isFixed = false }
        }
        report("Größe folgt weich (\(heights.count) Zwischenschritte), obere Kante fest", isFixed && heights.count > 3)
        report("Test-App blieb im Hintergrund", !NSApp.isActive)
    }

    // MARK: - Focus

    /// The active shortcut field with the system's focus ring. It takes the focus meanwhile, so only on a quiet Mac.
    private static func focusRing() async throws {
        let window = NSWindow.settings(state: try await makeState(isSetUp: true))
        window.setFrameTopLeftPoint(NSPoint(x: backdrop.frame.midX - window.frame.width / 2, y: backdrop.frame.maxY - margin))
        for scheme in ["hell", "dunkel"] {
            NSApp.appearance = NSAppearance(named: scheme == "hell" ? .aqua : .darkAqua)
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            try await Task.sleep(for: .milliseconds(500)) // The field refuses the focus right after opening
            window.makeFirstResponder(window.contentView.flatMap(searchField))
            try await capture(window, "19_fokusring_\(scheme)")
            print("key \(window.isKeyWindow), active \(NSApp.isActive), focus \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "none")")
        }
    }

    private static func searchField(in view: NSView) -> NSSearchField? {
        view as? NSSearchField ?? view.subviews.lazy.compactMap(searchField).first
    }

    // MARK: - Menus

    /// Opens a real menu for a moment with one item highlighted. It takes the mouse meanwhile, so only on a quiet Mac.
    private static func menus() throws {
        for scheme in ["hell", "dunkel"] {
            NSApp.appearance = NSAppearance(named: scheme == "hell" ? .aqua : .darkAqua)
            let menu = NSMenu()
            menu.autoenablesItems = false
            for title in ["New York", "SF Pro", "SF Pro Rounded"] { menu.addItem(withTitle: title, action: nil, keyEquivalent: "") }
            menu.items[0].state = .on
            let highlight = Timer(timeInterval: 0.4, repeats: false) { _ in
                menu.perform(Selector(("highlightItem:")), with: menu.items[1])
            }
            let close = Timer(timeInterval: 1.4, repeats: false) { _ in
                let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
                for window in windows where window["kCGWindowOwnerPID"] as? pid_t == getpid() && (window["kCGWindowLayer"] as? Int ?? 0) >= 101 {
                    let tool = Process()
                    tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    tool.arguments = ["-x", "-o", "-l\(window["kCGWindowNumber"] ?? 0)", output.appending(path: "17_menue_\(scheme).png").path]
                    try? tool.run()
                    tool.waitUntilExit()
                }
                menu.cancelTrackingWithoutAnimation()
            }
            for timer in [highlight, close] { RunLoop.main.add(timer, forMode: .eventTracking) }
            menu.popUp(positioning: nil, at: NSPoint(x: backdrop.frame.midX, y: backdrop.frame.midY), in: nil)
            print("menu \(scheme), active \(NSApp.isActive)")
        }
    }

    // MARK: - Download

    /// DOWNLOAD_CHECK=<empty folder> downloads the real model there (6.9 GB), as after a restart in the middle of it,
    /// translates with it and deletes it.
    private static func downloadCheck(_ directory: URL) async throws {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        let defaults = UserDefaults(suiteName: suite)!
        func watch(_ model: LocalModelController, until limit: Double) async throws {
            while model.download.isActive, (model.download.progress ?? 1) < limit {
                print("  \(model.download.status), \(model.statusText)")
                try await Task.sleep(for: .seconds(5))
            }
        }
        var model: LocalModelController? = LocalModelController(defaults: defaults, download: ModelDownloader(directory: directory))
        model?.startDownload()
        if ProcessInfo.processInfo.environment["DOWNLOAD_STOP"] != nil {
            // The second run continues here. Settings of this app survive the exit, as those of the real one do.
            try await watch(model!, until: 0.3)
            print("Stopped at \(model!.download.status)")
            exit(0)
        }
        try await watch(model!, until: 2)
        await model?.download.waitUntilFinished()
        await model?.waitUntilLoaded()
        print("Download \(model!.download.status), model \(model!.status), installed \(model!.download.isInstalled)")
        guard model?.status == .ready else { exit(1) }
        let folder = model!.download.folder
        model?.unload()
        model = nil
        try await memoryCheck(folder)
        let last = LocalModelController(defaults: defaults, download: ModelDownloader(directory: directory))
        last.deleteDownload()
        print("Deleted: \(!FileManager.default.fileExists(atPath: folder.path))")
    }

    // MARK: - Memory

    /// MEMORY_CHECK=<model folder> loads and unloads the real model and translates in between.
    /// The app needs the Metal library in its resources, as bundle-prototype.sh puts it there.
    private static func memoryCheck(_ folder: URL) async throws {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)!
        let model = LocalModelController(defaults: defaults)
        let state = AppState(localModel: model, defaults: defaults, pasteboard: NSPasteboard(name: NSPasteboard.Name(suite)))
        state.onboardingCompleted = true
        model.skipSetup()
        let panel = PopoverPanel()
        panel.setContent(MenuBarView { [weak panel] in panel?.setContentHeight($0) }.environment(state))
        panel.setFrameTopLeftPoint(NSPoint(x: NSScreen.screens[0].visibleFrame.midX, y: NSScreen.screens[0].visibleFrame.maxY - margin))
        show(panel)

        func report(_ name: String) {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            _ = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            print("\(name): app \(info.phys_footprint >> 20) MB, model \(GemmaRuntime.memory.used() >> 20) MB, \(model.status), shown \(model.memoryText ?? "-")")
        }
        func translate(_ text: String) async throws {
            state.sourceText = text
            state.translate()
            for _ in 0..<200 where state.isTranslating { try await Task.sleep(for: .milliseconds(50)) }
            print("  \(state.lastResult?.engine.rawValue ?? "none"): \(state.translatedText) \(state.errorMessage ?? "")")
        }
        func wait() async throws { try await Task.sleep(for: .seconds(1.5)) }

        try await wait()
        report("Before loading")
        model.load(folder, saveBookmark: true)
        await model.waitUntilLoaded()
        report("Loaded")
        try await translate("Der Zug kommt um acht.")
        report("After a translation")
        state.unloadModel()
        try await wait()
        report("Unloaded")
        try await translate("Wir fahren morgen nach Hamburg.")
        model.loadAgain()
        await model.waitUntilLoaded()
        report("Loaded again")
        // Unload in the middle of a long translation.
        state.sourceText = (1...40).map { "Punkt \($0): Wir haben gestern lange über den Zeitplan gesprochen." }.joined(separator: " ")
        state.translate()
        try await Task.sleep(for: .seconds(1))
        print("  translating: \(state.isTranslating)")
        state.unloadModel()
        try await wait()
        report("Unloaded while translating")
        for _ in 0..<200 where state.isTranslating { try await Task.sleep(for: .milliseconds(50)) }
        print("  \(state.lastResult?.engine.rawValue ?? "none"): \(state.translatedText.count) characters, active \(NSApp.isActive)")
        let restarted = LocalModelController(defaults: defaults)
        restarted.loadSavedModel()
        print("After a restart: \(restarted.status), \(restarted.folderName ?? "-")")
    }

    // MARK: - Windows

    /// SNAPSHOT_ONLY=03,04 repeats only pictures whose names start like this.
    private static func isWanted(_ name: String) -> Bool {
        guard let only = ProcessInfo.processInfo.environment["SNAPSHOT_ONLY"] else { return true }
        return only.split(separator: ",").contains { name.hasPrefix($0) }
    }

    private static func modelTab(_ name: String, _ state: AppState) async throws {
        let window = NSWindow.settings(state: state)
        (window.contentViewController as? NSTabViewController)?.selectedTabViewItemIndex = 2
        try await Task.sleep(for: .milliseconds(600))
        window.setFrameTopLeftPoint(NSPoint(x: backdrop.frame.minX + 120, y: backdrop.frame.maxY - margin))
        show(window)
        try await capture(window, name)
    }

    private static func panel(_ name: String, isSetUp: Bool = true, download: ModelDownloader.Status = .idle, contrast: ColorSchemeContrast = .standard,
                              prepare: (AppState) async throws -> Void) async throws {
        guard isWanted(name) else { return }
        let state = try await makeState(isSetUp: isSetUp, download: download)
        let panel = PopoverPanel()
        panel.setContent(MenuBarView { [weak panel] in panel?.setContentHeight($0) }.environment(state)
            .environment(\._colorSchemeContrast, contrast))
        panel.setFrameTopLeftPoint(NSPoint(x: backdrop.frame.minX + (backdrop.frame.width - panel.frame.width) / 2,
                                           y: backdrop.frame.maxY - margin))
        show(panel)
        try await prepare(state)
        try await capture(panel, name)
    }

    private static func settings(_ scheme: String) async throws {
        guard isWanted("06_einstellungen") else { return }
        let state = try await makeState(isSetUp: true)
        for (source, replaced, preferred) in [("Termin", "appointment", "meeting"), ("Rechner", "computer", "Mac"), ("Unterlagen", "documents", "files")] {
            state.preferences.save(WordPreference(source: source, replaced: replaced, preferred: preferred, from: "de", to: "en"))
        }
        let window = NSWindow.settings(state: state)
        for (index, tab) in ["allgemein", "woerter", "modell"].enumerated() {
            (window.contentViewController as? NSTabViewController)?.selectedTabViewItemIndex = index
            try await Task.sleep(for: .milliseconds(600))
            window.setFrameTopLeftPoint(NSPoint(x: backdrop.frame.minX + (backdrop.frame.width - window.frame.width) / 2,
                                                y: backdrop.frame.maxY - margin))
            show(window)
            // With the shortcut field active, as after opening
            if index == 0 { try await capture(window, "18_kuerzelfeld_\(scheme)") }
            print("focus: \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "none")")
            window.makeFirstResponder(nil)
            try await capture(window, "06_einstellungen_\(index + 1)_\(tab)_\(scheme)")
        }
    }

    private static func textViews(in view: NSView?) -> [NSTextView] {
        guard let view else { return [] }
        return (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap { textViews(in: $0) }
    }

    private static func show(_ window: NSWindow) {
        if window !== backdrop {
            openWindow?.orderOut(nil)
            openWindow = window
        }
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.stationary, .ignoresCycle]
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + (window === backdrop ? 1 : 2))
        window.orderFrontRegardless()
    }

    /// Only the two own windows are part of the picture, whatever else is on the screen.
    private static func capture(_ window: NSWindow, _ name: String) async throws {
        try await Task.sleep(for: .milliseconds(900))
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let numbers = [backdrop.windowNumber, window.windowNumber].map(CGWindowID.init)
        let own = content.windows.filter { numbers.contains($0.windowID) && $0.owningApplication?.processID == getpid() }
        let screen = NSScreen.screens[0]
        guard own.count == 2, let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let area = window.frame.insetBy(dx: -margin, dy: -margin).intersection(backdrop.frame)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = CGRect(x: area.minX, y: screen.frame.maxY - area.maxY, width: area.width, height: area.height)
        configuration.width = Int(area.width * 2)
        configuration.height = Int(area.height * 2)
        configuration.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(display: display, including: own), configuration: configuration)
        try write(NSBitmapImageRep(cgImage: image), name)
        if ProcessInfo.processInfo.environment["SHADOW_CHECK"] == name {
            let tool = Process()
            tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            tool.arguments = ["-x", "-l\(window.windowNumber)", output.appending(path: "schatten.png").path]
            try tool.run()
            tool.waitUntilExit()
        }
        print("\(name): \(Int(window.frame.width)) x \(Int(window.frame.height))")
    }

    private static func write(_ image: NSBitmapImageRep, _ name: String) throws {
        try image.representation(using: .png, properties: [:])?.write(to: output.appending(path: name + ".png"))
    }

    /// Controls look active although the app never is.
    private static func looksActive() {
        let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
        for name in ["isKeyWindow", "isMainWindow", "hasKeyAppearance", "hasMainAppearance"] {
            guard let method = class_getInstanceMethod(NSWindow.self, Selector(name)) else { continue }
            method_setImplementation(method, imp_implementationWithBlock(yes))
        }
    }

    // MARK: - Content

    private static func fill(_ state: AppState, _ texts: (String, String)) {
        state.showHistoryEntry(HistoryEntry(source: texts.0, translation: texts.1, from: .german, to: .english))
    }

    private static func makeState(isSetUp: Bool, download: ModelDownloader.Status = .idle, isDownloaded: Bool = false) async throws -> AppState {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        let defaults = UserDefaults(suiteName: suite)!
        let models = FileManager.default.temporaryDirectory.appending(path: isDownloaded ? "SnapshotDownload" : "SnapshotNoDownload")
        if isSetUp, isDownloaded {
            try FileManager.default.createDirectory(at: models.appending(path: ModelPackage.gemma.name), withIntermediateDirectories: true)
        }
        let model = LocalModelController(defaults: defaults, memory: ModelMemory(used: { 5_100_000_000 }, release: {}),
                                         download: ModelDownloader(directory: models, status: download), loader: { _ in Engine() })
        if isSetUp {
            let folder = isDownloaded ? model.download.folder : FileManager.default.temporaryDirectory.appending(path: "gemma-4-E4B-it-MLX-4bit")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(#"{"model_type":"gemma4"}"#.utf8).write(to: folder.appending(path: "config.json"))
            model.load(folder, saveBookmark: false, isDownload: isDownloaded)
            await model.waitUntilLoaded()
        }
        let state = AppState(localTranslator: Engine(), localModel: model, defaults: defaults,
                             pasteboard: NSPasteboard(name: NSPasteboard.Name(suite)))
        state.onboardingCompleted = true
        for (source, translation) in others.reversed() + [mail, sentence] {
            state.history.add(HistoryEntry(source: source, translation: translation, from: .german, to: .english))
        }
        return state
    }

    private struct Engine: TextTranslating, SourceWordFinding, TextGenerating {
        var engine: TranslationEngine { .gemma }
        var isAvailable: Bool { true }
        func translate(_ request: TranslationRequest) async throws -> String { sentence.1 }
        func sourceWord(for replaced: String, in request: TranslationRequest, translation: String) async throws -> String { "Termin" }
        nonisolated func generate(instruction: String, content: String) async throws -> String { "" }
    }

    /// Stands in for a desktop picture, so the material has something to blur.
    private struct Backdrop: View {
        @Environment(\.colorScheme) private var scheme
        var body: some View {
            LinearGradient(colors: scheme == .dark ? [.indigo.mix(with: .black, by: 0.6), .teal.mix(with: .black, by: 0.7)]
                                                   : [.blue.mix(with: .white, by: 0.55), .mint.mix(with: .white, by: 0.6)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    /// The menu bar icons of the installed app and the prototype side by side.
    private static func icons() throws {
        let icon = Image(nsImage: AppVariant.menuBarImage ?? NSImage())
        let view = HStack(spacing: 0) {
            icon.padding(16).foregroundStyle(.black).background(Color(white: 0.9))
            icon.padding(16).foregroundStyle(.white).background(Color(white: 0.15))
        }
        let renderer = ImageRenderer(content: view)
        renderer.scale = 4
        if let image = renderer.cgImage { try write(NSBitmapImageRep(cgImage: image), "09_menuesymbol") }
    }
}
#endif
