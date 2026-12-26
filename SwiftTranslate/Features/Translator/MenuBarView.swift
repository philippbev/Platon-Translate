import SwiftUI
import Translation

/// Content of the panel. Its height follows the content; the panel keeps its top edge.
@available(macOS 26.0, *)
struct MenuBarView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        Group {
            if state.localModel.needsSetup {
                ModelSetupView()
            } else if state.onboardingCompleted {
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
            } else {
                OnboardingView()
            }
        }
        .frame(width: Theme.panelWidth)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            AppDelegate.shared?.setPanelHeight(height)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.background)
        .clipShape(.rect(cornerRadius: Theme.cornerRadius))
        .overlay { RoundedRectangle(cornerRadius: Theme.cornerRadius).strokeBorder(Theme.hairline) }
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
            if state.localModel.status == .failed {
                Text(L("model.setup.failed")).foregroundStyle(Theme.error)
            }
        } actions: {
            Button(L("model.setup.later")) { state.localModel.skipSetup() }
                .buttonStyle(QuietButtonStyle())
            Button(L("model.choose")) { AppDelegate.shared?.chooseModelFolder() }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
        }
    }
}

// MARK: - Translator

@available(macOS 26.0, *)
struct TranslatorView: View {
    @Environment(AppState.self) private var state
    @State private var showHistory = false

    var body: some View {
        VStack(spacing: 0) {
            if showHistory {
                HistoryView(
                    onSelect: { entry in
                        state.showHistoryEntry(entry)
                        showHistory = false
                    },
                    onClose: { showHistory = false }
                )
            } else {
                LanguageBar()
                Hairline()
                TextColumns()
                if state.suggestion != nil {
                    Hairline()
                    SuggestionBar()
                }
                Hairline()
                BottomBar(showHistory: $showHistory)
            }
        }
        .onChange(of: state.sourceText) { state.sourceTextChanged() }
        .background {
            Button("") { state.translate() }
                .keyboardShortcut(.return, modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Language Bar

@available(macOS 26.0, *)
private struct LanguageBar: View {
    @Environment(AppState.self) private var state

    var body: some View {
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
            .frame(maxWidth: .infinity, alignment: .leading)

            languageMenu(state.targetLang, label: "a11y.targetlang") {
                ForEach(SupportedLanguage.validTargets(for: state.sourceLang)) { lang in
                    item(lang.localizedName, isSelected: lang == state.targetLang) { state.selectTarget(lang) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // The names stand above their columns, the arrow above the line between them.
        .overlay {
            Button { state.swap() } label: { Image(systemName: "arrow.left.arrow.right").font(.system(size: 11)) }
                .buttonStyle(QuietButtonStyle())
                .help(Text(L("swap.languages")))
                .accessibilityLabel(L("swap.languages"))
                .accessibilityHint(L("a11y.swap.hint"))
        }
        .frame(height: 42)
    }

    private func languageMenu(_ language: SupportedLanguage, label: String,
                              @ViewBuilder items: () -> some View) -> some View {
        Menu(content: items) {
            HStack(spacing: 5) {
                Text(language.localizedName).font(.system(size: 13))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .medium))
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(QuietButtonStyle())
        .fixedSize()
        .padding(.leading, Theme.padding - 8)
        .accessibilityLabel(String(format: L(label), language.localizedName))
    }

    private func item(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { isSelected }, set: { _ in action() }))
    }
}

// MARK: - Text Columns

@available(macOS 26.0, *)
private struct TextColumns: View {
    @Environment(AppState.self) private var state
    private static let minHeight: CGFloat = 84
    private static let maxHeight: CGFloat = 380

    /// Both columns are as tall as the longer text needs, and scroll beyond the maximum.
    private var height: CGFloat {
        let needed = max(MultilineTextField.height(of: state.sourceText, width: Theme.columnWidth),
                         MultilineTextField.height(of: state.translatedText, width: Theme.columnWidth))
        return min(max(needed, Self.minHeight), Self.maxHeight)
    }

    var body: some View {
        @Bindable var state = state
        HStack(spacing: 0) {
            MultilineTextField(
                text: $state.sourceText,
                placeholder: L("input.placeholder"),
                label: L("a11y.source"),
                color: Theme.mutedNS,
                onPaste: { if state.autoTranslateOnPaste { state.translate() } }
            )
            .frame(width: Theme.columnWidth)
            Theme.hairline.frame(width: Theme.dividerWidth)
            MultilineTextField(
                text: Binding(get: { state.translatedText }, set: { state.resultEdited($0) }),
                placeholder: L("output.placeholder"),
                label: L("a11y.result"),
                isEditable: !state.isTranslating && !state.translatedText.isEmpty,
                highlight: state.correctedRange
            )
            .frame(width: Theme.columnWidth)
        }
        .frame(height: height)
    }
}

// MARK: - Preference Suggestion

@available(macOS 26.0, *)
private struct SuggestionBar: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let source = state.suggestion?.source ?? ""
        HStack(spacing: 5) {
            if !L("preference.ask.before").isEmpty { Text(L("preference.ask.before")) }
            // The hidden text gives the field the width of its content.
            Text(source.isEmpty ? L("preference.source") : source)
                .fontWeight(.medium)
                .lineLimit(1)
                .padding(.trailing, 6)
                .opacity(0)
                .accessibilityHidden(true)
                .overlay {
                    TextField(L("preference.source"), text: Binding(
                        get: { state.suggestion?.source ?? "" },
                        set: { state.suggestion?.source = $0 }
                    ))
                    .textFieldStyle(.plain)
                    .fontWeight(.medium)
                    .foregroundStyle(.primary)
                    .onSubmit { state.confirmSuggestion() }
                }
                .overlay(alignment: .bottom) { Theme.muted.opacity(0.5).frame(height: 1).offset(y: 2) }
                .frame(maxWidth: 170, alignment: .leading)
                .fixedSize()
                .help(Text(L("preference.source")))
            Text(String(format: L("preference.ask.after %@"), state.suggestion?.preferred ?? ""))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Button(L("preference.no")) { state.dismissSuggestion() }
                .buttonStyle(QuietButtonStyle())
            Button { state.confirmSuggestion() } label: { Text(L("preference.remember")).fontWeight(.medium) }
                .buttonStyle(QuietButtonStyle(color: Theme.accent))
                .disabled(state.suggestion?.isValid != true)
        }
        .font(.system(size: 13))
        .foregroundStyle(Theme.muted)
        .padding(.leading, Theme.padding)
        .padding(.trailing, Theme.padding - 8)
        .frame(height: 42)
    }
}

// MARK: - Bottom Bar

@available(macOS 26.0, *)
private struct BottomBar: View {
    @Environment(AppState.self) private var state
    @Binding var showHistory: Bool
    @State private var showsProgress = false

    var body: some View {
        HStack(spacing: 6) {
            Button { showHistory = true } label: { Image(systemName: "clock") }
                .buttonStyle(QuietButtonStyle())
                .help(Text(L("history")))
                .accessibilityLabel(L("history"))
            status
            Spacer(minLength: 8)
            if state.sourceText.count > AppState.maxInputLength - 500 {
                Text("\(state.sourceText.count.formatted()) / \(AppState.maxInputLength.formatted())")
                    .monospacedDigit()
                    .foregroundStyle(state.sourceText.count > AppState.maxInputLength ? Theme.error : Theme.muted)
                    .accessibilityLabel(String(format: L("a11y.charcount"), state.sourceText.count))
            }
            Button { state.copyResult() } label: {
                HStack(spacing: 5) {
                    if state.showCopied { Text(L("copied")).font(.system(size: 12)) }
                    Image(systemName: state.showCopied ? "checkmark" : "doc.on.doc")
                }
            }
            .buttonStyle(QuietButtonStyle())
            .help(Text(L("copy")))
            .accessibilityLabel(state.showCopied ? L("copied") : L("copy"))
            .disabled(state.translatedText.isEmpty)
            .opacity(state.translatedText.isEmpty ? 0.4 : 1)
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.muted)
        .padding(.horizontal, Theme.padding - 8)
        .frame(height: 40)
        // Most translations take less than a second; a hint would only flicker.
        .task(id: state.isTranslating) {
            showsProgress = false
            guard state.isTranslating else { return }
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { showsProgress = true }
        }
    }

    /// Only what needs attention: errors, slow translations and Apple standing in for Gemma.
    @ViewBuilder
    private var status: some View {
        if let message = state.errorMessage {
            Text(message).foregroundStyle(Theme.error).lineLimit(1).help(Text(message))
        } else if showsProgress {
            Text(L("translating"))
        } else {
            switch state.localModel.status {
            case .notConfigured, .failed:
                Button(L("model.choose")) { AppDelegate.shared?.chooseModelFolder() }
                    .buttonStyle(QuietButtonStyle(color: Theme.accent))
            case .loading:
                Text(L("model.status.loading"))
            case .ready:
                if state.lastResult?.engine == .apple {
                    Text(L("engine.apple")).help(Text(L("engine.apple.help")))
                }
            }
        }
    }
}
