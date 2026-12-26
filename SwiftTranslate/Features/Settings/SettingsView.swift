import SwiftUI
import KeyboardShortcuts
import Translation

@available(macOS 26.0, *)
struct SettingsView: View {
    @Environment(AppState.self) private var state
    @State private var launchAtLogin = LaunchAtLoginManager.isEnabled

    var body: some View {
        @Bindable var state = state
        Form {
            Section(L("settings.shortcuts")) {
                KeyboardShortcuts.Recorder(L("settings.shortcut.open"), name: .openTranslator)
                Button(role: .destructive) {
                    KeyboardShortcuts.reset(.openTranslator)
                } label: {
                    Text(L("settings.reset.shortcut"))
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

            Section(L("settings.behavior")) {
                Toggle(isOn: Binding(
                    get: { state.autoTranslateOnPaste },
                    set: { state.autoTranslateOnPaste = $0 }
                )) {
                    Text(L("settings.autopaste"))
                }
                Toggle(isOn: Binding(
                    get: { state.autoTranslateWhileTyping },
                    set: { state.autoTranslateWhileTyping = $0 }
                )) {
                    Text(L("settings.autotyping"))
                }
                Toggle(isOn: Binding(
                    get: { state.copyResultToClipboard },
                    set: { state.copyResultToClipboard = $0 }
                )) {
                    Text(L("settings.copyclipboard"))
                }
                Toggle(isOn: $launchAtLogin) {
                    Text(L("settings.launchatlogin"))
                }
                .disabled(!LaunchAtLoginManager.isSupported)
                .onChange(of: launchAtLogin) { _, enabled in
                    LaunchAtLoginManager.setEnabled(enabled)
                }
            }

            Section(L("settings.model")) {
                LocalModelSection()
            }

            Section(L("settings.preferences")) {
                PreferencesSection()
            }

            Section(L("settings.languagepacks")) {
                LanguagePacksSection()
            }

            Section(L("settings.history")) {
                LabeledContent {
                    Text(String(format: L("settings.history.count %lld"), state.history.entries.count))
                        .foregroundStyle(.secondary)
                } label: {
                    Text(L("settings.history.entries"))
                }
                Button(role: .destructive) {
                    state.history.clear()
                } label: {
                    Text(L("settings.history.clear"))
                }
            }

            Section {
                Text("v\(appVersion) — Philipp Bevier")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 580)
        .translationTask(state.prepareConfig) { @MainActor session in
            await state.prepareDownload(using: session)
        }
        .onAppear {
            NSApp.activate(ignoringOtherApps: true)
            Task { await state.refreshAllPackStatus() }
        }
    }
}

// MARK: - Local Model Section

@available(macOS 26.0, *)
private struct LocalModelSection: View {
    @Environment(AppState.self) private var state

    var body: some View {
        LabeledContent {
            Button(L("model.choose")) { state.localModel.chooseFolder() }
                .controlSize(.small)
        } label: {
            Text(statusText)
            if let name = state.localModel.folderName {
                Text(name).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var statusText: String {
        switch state.localModel.status {
        case .notConfigured: L("model.status.missing")
        case .loading: L("model.status.loading")
        case .ready: L("model.status.ready")
        case .failed: L("model.status.failed")
        }
    }
}

// MARK: - Word Preferences Section

@available(macOS 26.0, *)
private struct PreferencesSection: View {
    @Environment(AppState.self) private var state

    /// The fields stay out of the way while the window opens. Otherwise the first one takes the
    /// focus and the page opens scrolled down.
    @State private var acceptsFocus = false

    var body: some View {
        if state.preferences.preferences.isEmpty {
            Text(L("preference.empty")).font(.callout).foregroundStyle(.secondary)
        } else {
            ForEach(state.preferences.preferences) { PreferenceRow(preference: $0) }
                .disabled(!acceptsFocus)
                .task {
                    try? await Task.sleep(for: .milliseconds(400))
                    acceptsFocus = true
                }
        }
    }
}

@available(macOS 26.0, *)
private struct PreferenceRow: View {
    @Environment(AppState.self) private var state
    let preference: WordPreference
    @State private var draft: WordPreference

    init(preference: WordPreference) {
        self.preference = preference
        _draft = State(initialValue: preference)
    }

    var body: some View {
        HStack(spacing: 6) {
            Text("\(preference.from.uppercased())→\(preference.to.uppercased())")
                .font(.caption2).foregroundStyle(.secondary)
            field("preference.source", $draft.source)
            field("preference.replaced", $draft.replaced)
            Text("→").foregroundStyle(.secondary)
            field("preference.preferred", $draft.preferred)
            if draft != preference {
                Button { save() } label: { Image(systemName: "checkmark") }
                    .help(Text(L("preference.save")))
                    .accessibilityLabel(L("preference.save"))
                    .disabled(!draft.isValid)
            }
            Button { state.preferences.delete(preference.id) } label: { Image(systemName: "trash") }
                .help(Text(L("preference.delete")))
                .accessibilityLabel(L("preference.delete"))
        }
        .buttonStyle(.plain)
        .onChange(of: preference) { _, saved in draft = saved }
    }

    private func field(_ key: String, _ text: Binding<String>) -> some View {
        TextField(L(key), text: text, prompt: Text(L(key)))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .help(Text(L(key)))
            .onSubmit { save() }
    }

    private func save() {
        if state.preferences.save(draft) { draft = draft.trimmed }
    }
}

// MARK: - Language Packs Section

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
        HStack(spacing: 10) {
            Text("\(SupportedLanguage.english.localizedName) ↔ \(target.localizedName)")
                .font(.callout)
            Spacer()
            statusView
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch combinedStatus {
        case .installed:
            Text(L("pack.installed")).font(.callout).foregroundStyle(.secondary)
        case .downloading:
            HStack(spacing: 6) {
                ProgressView().scaleEffect(0.7).frame(width: 14, height: 14)
                Text(L("pack.downloading")).font(.caption).foregroundStyle(.secondary)
            }
        case .notInstalled, .unknown:
            Button(L("pack.download")) {
                Task { await downloadPair() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(state.isDownloading)
        case .failed:
            Button(L("pack.retry")) {
                Task { await downloadPair() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(state.isDownloading)
            .tint(.orange)
        }
    }

    private func downloadPair() async {
        state.downloadSinglePair(forwardPair)
    }
}
