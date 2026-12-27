import SwiftUI
import Translation

/// Content of the panel. The panel follows the height this content asks for.
@available(macOS 26.0, *)
struct MenuBarView: View {
    @Environment(AppState.self) private var state
    let onHeightChange: (CGFloat) -> Void

    var body: some View {
        PanelLayout(onHeightChange: onHeightChange) {
            Group {
                if state.localModel.needsSetup {
                    ModelSetupView()
                } else if state.needsLanguagePacks {
                    OnboardingView()
                } else {
                    TranslatorView()
                        .translationTask(state.sessionConfig) { @MainActor session in
                            state.sessionReady(session)
                            defer { state.sessionEnded(session) }
                            while !Task.isCancelled {
                                try? await Task.sleep(for: .seconds(60))
                            }
                        }
                        .task(id: state.translationRequestID) { @MainActor in
                            await state.performPendingTranslation(requestID: state.translationRequestID)
                        }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .background {
            Button("") { AppDelegate.shared?.openSettings() }
                .keyboardShortcut(",", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Model Setup

@available(macOS 26.0, *)
struct ModelSetupView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        SetupPage(title: L("model.setup.title"), subtitle: L("model.setup.subtitle")) {
            if model.download.isActive {
                ModelDownloadProgress(download: model.download)
                Text(L("model.download.background")).foregroundStyle(.theme(Theme.inkMuted))
            } else {
                if case .failed(let failure) = model.download.status {
                    Label(failure.message, systemImage: "exclamationmark.triangle").foregroundStyle(.theme(Theme.danger))
                } else if model.status == .failed {
                    Label(L("model.setup.failed"), systemImage: "exclamationmark.triangle").foregroundStyle(.theme(Theme.danger))
                }
                Label(String(format: L("model.download.hint %@"), model.download.package.sizeText), systemImage: "arrow.down.circle")
                Label(L("model.setup.memory"), systemImage: "memorychip")
                Label(L("model.setup.lmstudio"), systemImage: "folder")
            }
        } actions: {
            if model.download.isActive {
                Button(L("model.download.cancel")) { model.cancelDownload() }
                    .quietButton()
                Button(L("model.setup.meanwhile")) { model.skipSetup() }
                    .prominentButton()
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(L("model.setup.later")) { model.skipSetup() }
                    .quietButton()
                Button(L("model.choose.folder")) { AppDelegate.shared?.chooseModelFolder() }
                    .quietButton()
                Button(L(model.download.status == .idle ? "download.start" : "download.retry")) { model.startDownload() }
                    .prominentButton()
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var model: LocalModelController { state.localModel }
}

/// Bar and amount, in the setup step and in the settings.
struct ModelDownloadProgress: View {
    let download: ModelDownloader

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ProgressView(value: download.progress ?? 1)
                .tint(.theme(Theme.accent))
                .accessibilityLabel(L("model.status.downloading"))
            Text(detail).monospacedDigit().foregroundStyle(.theme(Theme.inkMuted))
        }
    }

    private var detail: String {
        guard case .downloading(let received) = download.status else { return L("model.download.checking") }
        return String(format: L("model.download.progress %@ %@"),
                      received.formatted(.byteCount(style: .file)), download.package.sizeText)
    }
}

extension ModelDownloader.Failure {
    var message: String {
        switch self {
        case .connection: L("model.download.failed.connection")
        case .damaged: L("model.download.failed.damaged")
        case .noSpace(let needed):
            String(format: L("model.download.failed.space %@"), needed.formatted(.byteCount(style: .file)))
        case .other: L("model.download.failed.other")
        }
    }
}

// MARK: - Translator

@available(macOS 26.0, *)
struct TranslatorView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        ZStack(alignment: .top) {
            if state.showsHistory {
                HistoryView().transition(.opacity)
            } else {
                VStack(spacing: 6) {
                    LanguageBar()
                    TextColumns()
                    if state.updater.isWorthMentioning { UpdateRow().transition(.opacity) }
                }
                .transition(.opacity)
            }
        }
        .padding(Theme.margin)
        .quickAnimation(value: state.showsHistory)
        .quickAnimation(value: state.updater.isWorthMentioning)
        .onChange(of: state.sourceText) { state.sourceTextChanged() }
        // The setup ends in the open panel; typing can start right away.
        .onAppear { AppDelegate.shared?.focusInput() }
        .background {
            Button("") { state.translate() }
                .keyboardShortcut(.return, modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
                .disabled(state.showsHistory)
        }
    }
}

// MARK: - Language Bar

@available(macOS 26.0, *)
private struct LanguageBar: View {
    @Environment(AppState.self) private var state

    var body: some View {
        // Each language stands above its text.
        HStack(spacing: Theme.columnGap) {
            HStack(spacing: 0) {
                languageMenu(state.sourceLang, label: "a11y.sourcelang") {
                    item(L("lang.automatic"), isSelected: !state.sourceLangLocked) { state.selectSource(nil) }
                    Divider()
                    ForEach(SupportedLanguage.all.filter { !SupportedLanguage.validTargets(for: $0).isEmpty }) { lang in
                        item(lang.localizedName, isSelected: state.sourceLangLocked && lang == state.sourceLang) {
                            state.selectSource(lang)
                        }
                    }
                }
                Spacer(minLength: 8)
                Button { state.swap() } label: {
                    Label(L("swap.languages"), systemImage: "arrow.left.arrow.right").foregroundStyle(.theme(Theme.inkMuted))
                }
                .help(Text(L("swap.languages")))
                .accessibilityHint(L("a11y.swap.hint"))
            }
            .frame(width: Theme.columnWidth)
            HStack(spacing: 0) {
                languageMenu(state.targetLang, label: "a11y.targetlang") {
                    ForEach(SupportedLanguage.validTargets(for: state.sourceLang)) { lang in
                        item(lang.localizedName, isSelected: lang == state.targetLang) { state.selectTarget(lang) }
                    }
                }
                Spacer(minLength: 8)
                Button { state.showsHistory = true } label: {
                    Label(L("history"), systemImage: "clock").foregroundStyle(.theme(Theme.inkMuted))
                }
                    .help(Text(L("history")))
            }
            .frame(width: Theme.columnWidth)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.accessoryBar)
        .frame(height: 28)
    }

    private func languageMenu(_ language: SupportedLanguage, label: String,
                              @ViewBuilder items: () -> some View) -> some View {
        Menu(content: items) { Text(language.localizedName) }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .fixedSize()
            // The button has 3 points of its own.
            .padding(.leading, Theme.textInset.width - 3)
            .accessibilityLabel(String(format: L(label), language.localizedName))
    }

    private func item(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { isSelected }, set: { _ in action() }))
    }
}

// MARK: - Update

/// Mentions a new version below the texts. It never opens by itself or asks in a dialog.
@available(macOS 26.0, *)
private struct UpdateRow: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 8) {
            Text(state.updater.statusText)
                .font(.callout)
                .foregroundStyle(.theme(Theme.inkMuted))
                .lineLimit(1)
            Spacer(minLength: 0)
            UpdateButton()
        }
        .controlSize(.small)
        .padding(.leading, Theme.textInset.width)
        .padding(.trailing, 6)
        .frame(height: 28)
    }
}

/// Installs the new version, or tries again after a failure. Shown only when that is possible.
@available(macOS 26.0, *)
struct UpdateButton: View {
    @Environment(AppState.self) private var state

    var body: some View {
        switch state.updater.phase {
        case .available: Button(L("update.install")) { state.updater.install() }.quietButton()
        case .installFailed: Button(L("update.retry")) { state.updater.install() }.quietButton()
        default: EmptyView()
        }
    }
}

// MARK: - Text Columns

/// The original stands directly on the window, the translation on its own surface.
@available(macOS 26.0, *)
private struct TextColumns: View {
    @Environment(AppState.self) private var state
    private static let minHeight: CGFloat = 76

    /// The original decides for both sides, so their lines stay level.
    private var font: NSFont { state.textFont.font(for: state.sourceText) }

    /// Both columns are as tall as the longer text needs, and scroll beyond the maximum.
    private var height: CGFloat {
        let needed = max(MultilineTextField.height(of: state.sourceText, font: font, width: Theme.columnWidth),
                         MultilineTextField.height(of: state.translatedText, font: font, width: Theme.columnWidth))
        return min(max(needed, Self.minHeight), Theme.maxTextHeight)
    }

    var body: some View {
        @Bindable var state = state
        HStack(spacing: Theme.columnGap) {
            VStack(alignment: .leading, spacing: 0) {
                MultilineTextField(
                    text: $state.sourceText,
                    placeholder: L("input.placeholder"),
                    label: L("a11y.source"),
                    font: font,
                    onPaste: { if state.autoTranslateOnPaste { state.translate() } }
                )
                if state.sourceText.count > AppState.maxInputLength - 500 { characterCount }
            }
            .frame(width: Theme.columnWidth)
            VStack(spacing: 0) {
                MultilineTextField(
                    text: Binding(get: { state.translatedText }, set: { state.resultEdited($0) }),
                    placeholder: state.errorMessage == nil ? L("output.placeholder") : "",
                    placeholderColor: Theme.inkMuted,
                    label: L("a11y.result"),
                    font: font,
                    isEditable: !state.isTranslating && !state.translatedText.isEmpty,
                    highlight: state.correctedRange,
                    undoableText: state.swappedText,
                    alternatives: MultilineTextField.Alternatives(
                        choice: state.wordChoice,
                        canLoad: state.localModel.status == .unloaded,
                        isLoading: state.localModel.status == .loading,
                        request: { state.showAlternatives(for: $0) },
                        move: { state.moveWordChoice(by: $0) },
                        choose: { state.chooseAlternative($0) },
                        dismiss: { state.dismissWordChoice() },
                        loadModel: { state.loadModelForAlternatives() }
                    )
                )
                .frame(idealHeight: height, maxHeight: .infinity)
                .overlay(alignment: .topLeading) { if state.translatedText.isEmpty { errorText } }
                if state.suggestion != nil {
                    SuggestionRow().transition(.opacity)
                }
                ResultBar()
            }
            .frame(width: Theme.columnWidth)
            .surfaceBackground()
            .quickAnimation(value: state.suggestion != nil)
        }
    }

    /// Without a translation there is room for the whole message.
    @ViewBuilder
    private var errorText: some View {
        if let message = state.errorMessage {
            Text(message)
                .foregroundStyle(.theme(Theme.inkMuted))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Theme.textInset.width)
                .padding(.vertical, Theme.textInset.height)
        }
    }

    private var characterCount: some View {
        Text("\(state.sourceText.count.formatted()) / \(AppState.maxInputLength.formatted())")
            .font(.callout)
            .monospacedDigit()
            .foregroundStyle(state.sourceText.count > AppState.maxInputLength ? .theme(Theme.danger) : .theme(Theme.inkMuted))
            .accessibilityLabel(String(format: L("a11y.charcount"), state.sourceText.count))
            .padding(.leading, Theme.textInset.width)
            .frame(height: ResultBar.height)
    }
}

// MARK: - Preference Suggestion

@available(macOS 26.0, *)
private struct SuggestionRow: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let source = state.suggestion?.source ?? ""
        HStack(spacing: 5) {
            if !L("preference.ask.before").isEmpty { Text(L("preference.ask.before")) }
            // The hidden text gives the field the width of its content.
            Text(source.isEmpty ? L("preference.source") : source)
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .opacity(0)
                .accessibilityHidden(true)
                .overlay {
                    TextField(L("preference.source"), text: Binding(
                        get: { state.suggestion?.source ?? "" },
                        set: { state.suggestion?.source = $0 }
                    ))
                    .textFieldStyle(.plain)
                    .foregroundStyle(.theme(Theme.ink))
                    .padding(.horizontal, 7)
                    .onSubmit { state.confirmSuggestion() }
                }
                .background(.theme(Theme.field), in: .rect(cornerRadius: 6))
                .frame(maxWidth: 120, alignment: .leading)
                .fixedSize()
                .help(Text(L("preference.source")))
            Text(String(format: L("preference.ask.after %@"), state.suggestion?.preferred ?? ""))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.theme(Theme.inkMuted))
        .padding(.horizontal, Theme.textInset.width)
        .frame(height: 30)
    }
}

// MARK: - Result Bar

/// Last row of the translation. Always there, so nothing moves when a message appears.
@available(macOS 26.0, *)
private struct ResultBar: View {
    static let height: CGFloat = 34
    @Environment(AppState.self) private var state
    @State private var showsProgress = false

    var body: some View {
        HStack(spacing: 8) {
            if state.suggestion != nil {
                Button(L("preference.remember")) { state.confirmSuggestion() }
                    .prominentButton()
                    .disabled(state.suggestion?.isValid != true)
                Button(L("preference.no")) { state.dismissSuggestion() }
                    .quietButton()
            } else {
                status.font(.callout).foregroundStyle(.theme(Theme.inkMuted)).lineLimit(1)
            }
            Spacer(minLength: 0)
            copyButton
        }
        .controlSize(.small)
        .padding(.leading, Theme.textInset.width)
        .padding(.trailing, 6)
        .frame(height: Self.height)
        // Most translations take less than a second; a hint would only flicker.
        .task(id: state.isTranslating) {
            showsProgress = false
            guard state.isTranslating else { return }
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { showsProgress = true }
        }
    }

    private var copyButton: some View {
        Button { state.copyResult() } label: {
            HStack(spacing: 5) {
                if state.showCopied { Text(L("copied")).font(.callout) }
                Image(systemName: state.showCopied ? "checkmark" : "document.on.document")
                    .contentTransition(.symbolEffect(.replace))
            }
            .foregroundStyle(.theme(Theme.inkMuted))
        }
        .buttonStyle(.accessoryBar)
        .controlSize(.regular)
        .help(Text(L("copy")))
        .accessibilityLabel(state.showCopied ? L("copied") : L("copy"))
        .disabled(state.translatedText.isEmpty)
        .opacity(state.translatedText.isEmpty ? 0 : 1)
        .quickAnimation(value: state.showCopied)
    }

    /// Only what needs attention: errors, slow translations and Apple standing in for Gemma.
    @ViewBuilder
    private var status: some View {
        if let message = state.errorMessage {
            if !state.translatedText.isEmpty {
                Label(message, systemImage: "exclamationmark.triangle").help(Text(message))
            }
        } else if showsProgress {
            ProgressView().accessibilityLabel(L("translating"))
            Text(L("translating"))
        } else {
            switch state.localModel.status {
            case .notConfigured where state.localModel.download.isActive, .failed where state.localModel.download.isActive:
                Text(downloadStatus)
            case .notConfigured, .failed:
                Button(L("model.setup.open")) { state.localModel.resumeSetup() }
                    .buttonStyle(.link)
                    .foregroundStyle(.theme(Theme.accent))
            case .loading:
                Text(L("model.status.loading"))
            case .unloaded:
                Text(L("engine.apple.unloaded")).help(Text(L("engine.apple.unloaded.help")))
            case .ready:
                if state.lastResult?.engine == .apple {
                    Text(L("engine.apple")).help(Text(L("engine.apple.help")))
                }
            }
        }
    }

    private var downloadStatus: String {
        guard let progress = state.localModel.download.progress else { return L("model.download.checking") }
        return "\(L("model.status.downloading")) \(progress.formatted(.percent.precision(.fractionLength(0))))"
    }
}
