import SwiftUI
import KeyboardShortcuts
import Translation

@available(macOS 26.0, *)
extension NSWindow {
    /// Settings window with the system's toolbar tabs. The window takes the title and size of its tab.
    static func settings(state: AppState) -> NSWindow {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        func add(_ title: String, _ symbol: String, _ view: some View) {
            let page = NSHostingController(rootView: view.environment(state)
                .scrollContentBackground(.hidden)
                .frame(width: 500)
                .background(.theme(Theme.panel))
                .toggleStyle(InkSwitchStyle()))
            page.sizingOptions = .preferredContentSize
            page.title = title
            let item = NSTabViewItem(viewController: page)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            tabs.addTabViewItem(item)
        }
        add(L("settings.tab.general"), "gearshape", GeneralSettings())
        add(L("settings.tab.words"), "character.book.closed", WordSettings())
        add(L("settings.tab.model"), "cpu", ModelSettings())
        let window = SettingsWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.backgroundColor = Theme.panel
        return window
    }
}

// MARK: - General

@available(macOS 26.0, *)
private struct GeneralSettings: View {
    @Environment(AppState.self) private var state
    @State private var launchAtLogin = LaunchAtLoginManager.isEnabled

    var body: some View {
        @Bindable var state = state
        Form {
            Section {
                KeyboardShortcuts.Recorder(L("settings.shortcut.open"), name: .openTranslator)
                Toggle(L("settings.launchatlogin"), isOn: $launchAtLogin)
                    .disabled(!LaunchAtLoginManager.isSupported)
                    .onChange(of: launchAtLogin) { _, enabled in
                        LaunchAtLoginManager.setEnabled(enabled)
                    }
            }

            Section(L("settings.languages")) {
                Picker(L("settings.sourcelang"), selection: Binding(
                    get: { state.sourceLang },
                    set: { state.sourceLang = $0; state.manualLanguageSwap = true }
                )) {
                    ForEach(SupportedLanguage.all.filter {
                        !SupportedLanguage.validTargets(for: $0).isEmpty
                    }) { lang in
                        Text(lang.localizedName).tag(lang)
                    }
                }
                Picker(L("settings.targetlang"), selection: Binding(
                    get: { state.targetLang },
                    set: { state.targetLang = $0; state.manualLanguageSwap = true }
                )) {
                    ForEach(SupportedLanguage.validTargets(for: state.sourceLang)) { lang in
                        Text(lang.localizedName).tag(lang)
                    }
                }
            }

            Section {
                Picker(L("settings.textfont"), selection: $state.textFont) {
                    ForEach(TextFont.allCases) { Text($0.name).tag($0) }
                }
            }

            Section(L("settings.behavior")) {
                Toggle(L("settings.autotyping"), isOn: $state.autoTranslateWhileTyping)
                Toggle(L("settings.autopaste"), isOn: $state.autoTranslateOnPaste)
                Toggle(L("settings.copyclipboard"), isOn: $state.copyResultToClipboard)
            }

            Section(L("settings.updates")) {
                @Bindable var updater = state.updater
                Toggle(L("settings.updates.automatic"), isOn: $updater.checksAutomatically)
                LabeledContent("Version \(appVersion)") {
                    // An empty text would still take up room and move the row off center.
                    if !updater.statusText.isEmpty {
                        Text(updater.statusText).foregroundStyle(.theme(Theme.inkMuted))
                    }
                    if updater.isWorthMentioning {
                        UpdateButton()
                    } else {
                        Button(L("settings.updates.check")) { updater.checkNow() }
                            .disabled(updater.phase == .checking)
                    }
                }
            }
            .disabled(!state.updater.isRunning)

            Section {
                LabeledContent(L("settings.history")) {
                    Text(String(format: L("settings.history.count %lld"), state.history.entries.count))
                        .foregroundStyle(.theme(Theme.inkMuted))
                    Button(L("settings.history.clear")) { state.history.clear() }
                        .disabled(state.history.entries.isEmpty)
                }
            } footer: {
                Text("\(AppVariant.name) \(appVersion), Philipp Bevier")
                    .font(.footnote)
                    .foregroundStyle(.theme(Theme.inkMuted))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
            }
        }
        .settingsForm()
    }
}

private extension View {
    func settingsForm() -> some View {
        formStyle(.grouped).scrollDisabled(true).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Words

@available(macOS 26.0, *)
private struct WordSettings: View {
    @Environment(AppState.self) private var state

    var body: some View {
        Group {
            if state.preferences.preferences.isEmpty {
                ContentUnavailableView(L("settings.preferences"), systemImage: "character.book.closed",
                                       description: Text(L("preference.empty")))
            } else {
                Form {
                    Section(L("settings.preferences")) {
                        ForEach(state.preferences.preferences) { PreferenceRow(preference: $0) }
                    }
                }
                .formStyle(.grouped)
            }
        }
        .frame(height: 360)
    }
}

/// Reads as a rule; opened, its words can be changed.
@available(macOS 26.0, *)
private struct PreferenceRow: View {
    @Environment(AppState.self) private var state
    let preference: WordPreference
    @State private var draft: WordPreference
    @State private var isExpanded = false

    init(preference: WordPreference) {
        self.preference = preference
        _draft = State(initialValue: preference)
    }

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            Group {
                field("preference.source", $draft.source)
                field("preference.replaced", $draft.replaced)
                field("preference.preferred", $draft.preferred)
                HStack {
                    Button(L("preference.delete"), role: .destructive) { state.preferences.delete(preference.id) }
                    Spacer()
                    Button(L("preference.save")) { save() }
                        .disabled(draft == preference || !draft.isValid)
                }
            }
            .padding(.leading, 12)
        } label: {
            LabeledContent {
                Text("\(name(preference.from)) → \(name(preference.to))").foregroundStyle(.theme(Theme.inkMuted))
            } label: {
                Text("\(preference.source) → \(preference.preferred)")
                Text(String(format: L("preference.instead %@"), preference.replaced)).foregroundStyle(.theme(Theme.inkMuted))
            }
        }
        .onChange(of: preference) { _, saved in draft = saved }
    }

    private func name(_ id: String) -> String { SupportedLanguage.from(id: id)?.localizedName ?? id }

    private func field(_ key: String, _ text: Binding<String>) -> some View {
        TextField(L(key), text: text).onSubmit { save() }
    }

    private func save() {
        guard state.preferences.save(draft) else { return }
        draft = draft.trimmed
        isExpanded = false
    }
}

// MARK: - Model

@available(macOS 26.0, *)
private struct ModelSettings: View {
    @Environment(AppState.self) private var state

    var body: some View {
        Form {
            Section(L("settings.model")) { LocalModelSection() }
            Section(L("settings.languagepacks")) {
                LanguagePacksSection()
                RemovePacksRow()
            }
        }
        .settingsForm()
        .translationTask(state.prepareConfig) { @MainActor session in
            await state.prepareDownload(using: session)
        }
        .task {
            await state.refreshAllPackStatus()
            // Packs may have been removed in System Settings in the meantime.
            for await _ in NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification) {
                await state.refreshAllPackStatus()
            }
        }
    }
}

@available(macOS 26.0, *)
private struct LocalModelSection: View {
    @Environment(AppState.self) private var state
    @State private var asksForDeletion = false
    private var model: LocalModelController { state.localModel }

    var body: some View {
        LabeledContent {
            Button(L("model.choose")) { state.localModel.chooseFolder() }
        } label: {
            Text(state.localModel.statusText)
            if let name = state.localModel.folderName {
                Text(name).foregroundStyle(.theme(Theme.inkMuted))
            }
        }
        switch state.localModel.status {
        case .ready:
            LabeledContent(L("model.memory")) {
                Text(state.localModel.memoryText ?? "").monospacedDigit().foregroundStyle(.theme(Theme.inkMuted))
                Button(L("model.unload")) { state.unloadModel() }
            }
        case .unloaded, .loading:
            LabeledContent(L("model.memory")) {
                Button(L("model.load")) { state.localModel.loadAgain() }
                    .disabled(state.localModel.status == .loading)
            }
        case .notConfigured, .failed:
            EmptyView()
        }
        if model.download.isInstalled { storageRow } else { downloadRow }
    }

    @ViewBuilder
    private var downloadRow: some View {
        if model.download.isActive {
            LabeledContent {
                Button(L("model.download.cancel")) { model.cancelDownload() }
            } label: {
                ModelDownloadProgress(download: model.download)
            }
        } else if case .failed(let failure) = model.download.status {
            LabeledContent {
                Button(L("model.download.cancel")) { model.cancelDownload() }
                Button(L("download.retry")) { model.startDownload() }
            } label: {
                Text(failure.message).foregroundStyle(.theme(Theme.danger))
            }
        } else if model.status == .notConfigured || model.status == .failed {
            LabeledContent {
                Button(L("download.start")) { model.startDownload() }
            } label: {
                Text(L("model.download.title"))
                Text(String(format: L("model.download.hint %@"), model.download.package.sizeText))
                    .foregroundStyle(.theme(Theme.inkMuted))
            }
        }
    }

    private var storageRow: some View {
        LabeledContent {
            Text(model.download.package.sizeText).monospacedDigit().foregroundStyle(.theme(Theme.inkMuted))
            if !model.usesDownload || model.status == .failed {
                Button(L("model.choose.confirm")) { model.loadDownload() }
                    .disabled(model.status == .loading)
            }
            Button(L("model.delete")) { asksForDeletion = true }
        } label: {
            Text(L("model.storage"))
        }
        .confirmationDialog(L("model.delete.title"), isPresented: $asksForDeletion) {
            Button(L("model.delete.confirm"), role: .destructive) { state.deleteDownloadedModel() }
        } message: {
            Text(L("model.delete.message"))
        }
    }
}

extension LocalModelController {
    var statusText: String {
        switch status {
        case .notConfigured: L("model.status.missing")
        case .loading: L("model.status.loading")
        case .ready: L("model.status.ready")
        case .unloaded: L("model.status.unloaded")
        case .failed: L("model.status.failed")
        }
    }
}

@available(macOS 26.0, *)
private struct LanguagePacksSection: View {
    @Environment(AppState.self) private var state

    // Canonical pairs to display (one per direction group, source-alphabetical)
    private let displayPairs: [(source: SupportedLanguage, target: SupportedLanguage)] = {
        SupportedLanguage.all
            .compactMap { lang -> (SupportedLanguage, SupportedLanguage)? in
                guard lang != .english else { return nil }
                return (.english, lang)
            }
    }()

    var body: some View {
        ForEach(displayPairs, id: \.target.id) { (_, target) in
            LangPackRow(target: target)
        }
    }
}

@available(macOS 26.0, *)
private struct LangPackRow: View {
    @Environment(AppState.self) private var state
    let target: SupportedLanguage

    private var forwardPair: LangPair { LangPair("en", target.id) }
    private var reversePair: LangPair { LangPair(target.id, "en") }

    private var combinedStatus: PackStatus {
        let fwd = state.packStatus[forwardPair] ?? .unknown
        let rev = state.packStatus[reversePair] ?? .unknown
        if fwd == .downloading || rev == .downloading { return .downloading }
        if fwd == .installed && rev == .installed { return .installed }
        if fwd == .failed || rev == .failed { return .failed }
        return .notInstalled
    }

    var body: some View {
        LabeledContent("\(SupportedLanguage.english.localizedName) ↔ \(target.localizedName)") { statusView }
    }

    @ViewBuilder
    private var statusView: some View {
        switch combinedStatus {
        case .installed:
            Text(L("pack.installed")).foregroundStyle(.theme(Theme.inkMuted))
        case .downloading:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(L("pack.downloading")).foregroundStyle(.theme(Theme.inkMuted))
            }
        case .notInstalled, .unknown:
            Button(L("pack.download")) {
                Task { await downloadPair() }
            }
            .disabled(state.isDownloading)
        case .failed:
            Button(L("pack.retry")) {
                Task { await downloadPair() }
            }
            .disabled(state.isDownloading)
        }
    }

    private func downloadPair() async {
        state.downloadSinglePair(forwardPair)
    }
}

/// Apple offers apps no way to remove language packs, only its own list in System Settings can.
@available(macOS 26.0, *)
private struct RemovePacksRow: View {
    var body: some View {
        LabeledContent {
            Button(L("pack.remove")) { NSWorkspace.shared.open(LanguagePackChecker.systemSettingsURL) }
        } label: {
            Text(L("pack.remove.title"))
            Text(L("pack.remove.hint")).foregroundStyle(.theme(Theme.inkMuted))
        }
    }
}

private final class SettingsWindow: NSWindow {
    override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
        super.fieldEditor(createFlag, for: object)?.withReadableSelection()
    }
}
