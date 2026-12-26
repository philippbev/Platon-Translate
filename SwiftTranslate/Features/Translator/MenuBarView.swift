import SwiftUI
import Translation

@available(macOS 26.0, *)
struct MenuBarView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(spacing: 0) {
            if AppVariant.isPrototype {
                Text(AppVariant.name)
                    .font(.caption).fontWeight(.semibold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 3)
                    .background(.purple)
            }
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
                    .frame(maxHeight: .infinity)
                    .onAppear { AppDelegate.shared?.setPanelHeight(AppDelegate.onboardingPanelHeight) }
                    .onDisappear { AppDelegate.shared?.setPanelHeight(AppDelegate.defaultPanelHeight) }
            }
        }
        .frame(width: 340)
    }
}

// MARK: - Model Setup

@available(macOS 26.0, *)
struct ModelSetupView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "cpu")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(.blue)
            Text(L("model.setup.title"))
                .font(.title2).fontWeight(.bold)
            Text(L("model.setup.subtitle"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if state.localModel.status == .failed {
                Text(L("model.setup.failed"))
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(L("model.choose")) { AppDelegate.shared?.chooseModelFolder() }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            Button(L("model.setup.later")) { state.localModel.skipSetup() }
                .buttonStyle(.plain)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@available(macOS 26.0, *)
struct TranslatorView: View {
    @Environment(AppState.self) private var state
    @State private var showHistory = false

    var body: some View {
        @Bindable var state = state

        VStack(spacing: 0) {
            LanguageBar()

            if showHistory {
                HistoryView(onSelect: { entry in
                    state.showHistoryEntry(entry)
                    showHistory = false
                })
                .frame(height: 280)
                .transition(.move(edge: .trailing))
            } else {
                Divider()
                InputOutputArea()
                    .transition(.move(edge: .leading))
                Divider()
            }

            BottomBar(showHistory: $showHistory)
        }
        .alert(L("error.title"), isPresented: Binding(
            get: { state.errorMessage != nil },
            set: { if !$0 { state.errorMessage = nil } }
        )) {
            Button(L("ok")) { state.errorMessage = nil }
        } message: {
            Text(state.errorMessage ?? "")
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .onChange(of: state.sourceText) { _, _ in
            state.updateDetectedLang()
        }
    }
}

// MARK: - Language Bar

@available(macOS 26.0, *)
private struct LanguageBar: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state

        HStack(spacing: 6) {
            // Source language picker
            Menu {
                let validSources = SupportedLanguage.all.filter {
                    !SupportedLanguage.validTargets(for: $0).isEmpty
                }
                ForEach(validSources) { lang in
                    Button {
                        state.sourceLang = lang
                        state.sourceLangLocked = true
                        state.manualLanguageSwap = true
                    } label: {
                        Label("\(lang.flag) \(lang.displayName)",
                              systemImage: lang == state.sourceLang ? "checkmark" : "")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    let displaySource = state.detectedLang ?? state.sourceLang
                    Text("\(displaySource.flag) \(displaySource.displayName)")
                        .font(.callout).fontWeight(.medium)
                    if state.detectedLang != nil && !state.isTranslating && !state.sourceLangLocked {
                        Text(L("detected"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel(String(format: L("a11y.sourcelang"),
                                       (state.detectedLang ?? state.sourceLang).displayName))

            Button {
                state.sourceLangLocked.toggle()
            } label: {
                Image(systemName: state.sourceLangLocked ? "lock.fill" : "lock.open")
                    .font(.caption)
                    .foregroundStyle(state.sourceLangLocked
                                     ? Color.accentColor : Color.secondary.opacity(0.4))
            }
            .buttonStyle(.plain)
            .help(Text(state.sourceLangLocked ? L("lang.lock.on") : L("lang.lock.off")))

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.15)) { state.swap() }
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.footnote.weight(.medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(Text(L("swap.languages")))
            .accessibilityLabel(L("swap.languages"))
            .accessibilityHint(L("a11y.swap.hint"))
            .disabled(!SupportedLanguage.supportedPairs.contains(
                LangPair(state.targetLang.id, state.sourceLang.id)))

            Spacer()

            // Target language picker
            Menu {
                ForEach(SupportedLanguage.validTargets(for: state.sourceLang)) { lang in
                    Button {
                        state.targetLang = lang
                    } label: {
                        Label("\(lang.flag) \(lang.displayName)",
                              systemImage: lang == state.targetLang ? "checkmark" : "")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("\(state.targetLang.flag) \(state.targetLang.displayName)")
                        .font(.callout).fontWeight(.medium)
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel(String(format: L("a11y.targetlang"), state.targetLang.displayName))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial)
    }
}

// MARK: - Input / Output Area

@available(macOS 26.0, *)
private struct InputOutputArea: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state

        VStack(spacing: 0) {
            ZStack(alignment: .bottomTrailing) {
                MultilineTextField(
                    text: $state.sourceText,
                    placeholder: L("input.placeholder"),
                    isEditable: true,
                    onPaste: {
                        if state.autoTranslateOnPaste && !state.sourceText.isEmpty {
                            state.translate()
                        }
                    }
                )
                .frame(minHeight: 120)
                .frame(maxHeight: .infinity)

                if !state.sourceText.isEmpty {
                    let count = state.sourceText.count
                    let limit = AppState.maxInputLength
                    Text("\(count) / \(limit)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(
                            count > limit - 200  ? Color.red :
                            count > limit - 1000 ? Color.orange :
                            Color.secondary.opacity(0.5)
                        )
                        .padding(.trailing, 10)
                        .padding(.bottom, 6)
                        .accessibilityLabel(String(format: L("a11y.charcount"), count))
                }
            }
            .background(.regularMaterial)

            Divider()

            ZStack {
                MultilineTextField(
                    text: Binding(get: { state.translatedText }, set: { state.resultEdited($0) }),
                    placeholder: L("output.placeholder"),
                    isEditable: !state.isTranslating && !state.translatedText.isEmpty
                )
                .frame(minHeight: 120)
                .frame(maxHeight: .infinity)

                if state.isTranslating {
                    ProgressView().scaleEffect(0.8)
                }
            }
            .background(.regularMaterial)

            if state.suggestion != nil {
                SuggestionBar()
            }
        }
    }
}

// MARK: - Preference Suggestion

@available(macOS 26.0, *)
private struct SuggestionBar: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 6) {
            TextField(L("preference.source"), text: Binding(
                get: { state.suggestion?.source ?? "" },
                set: { state.suggestion?.source = $0 }
            ))
            .textFieldStyle(.roundedBorder)
            .frame(width: 100)
            .onSubmit { state.confirmSuggestion() }
            Text("→ \(state.suggestion?.preferred ?? "")?")
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            Button(L("preference.remember")) { state.confirmSuggestion() }
                .buttonStyle(.borderedProminent)
                .help(Text(L("preference.confirm")))
                .accessibilityLabel(L("preference.confirm"))
                .disabled(state.suggestion?.isValid != true)
            Button { state.dismissSuggestion() } label: {
                Image(systemName: "xmark").frame(width: 20, height: 20).contentShape(.rect)
            }
                .help(Text(L("preference.dismiss")))
                .accessibilityLabel(L("preference.dismiss"))
        }
        .buttonStyle(.plain)
        .font(.caption)
        .foregroundStyle(.secondary)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.regularMaterial)
    }
}

// MARK: - Engine Label

/// Shows which engine produced the result, or why the local model is not in use yet.
@available(macOS 26.0, *)
private struct EngineLabel: View {
    @Environment(AppState.self) private var state

    var body: some View {
        // Without a model the button has to stay reachable, also after Apple translated.
        if state.localModel.status == .notConfigured || state.localModel.status == .failed {
            Button(L("model.choose")) { AppDelegate.shared?.chooseModelFolder() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        } else if let engine = state.lastResult?.engine {
            Text(engine == .gemma ? "Gemma" : "Apple")
                .help(Text(L(engine == .gemma ? "engine.gemma.help" : "engine.apple.help")))
                .modifier(CaptionStyle())
        } else if state.localModel.status == .loading {
            Text(L("model.status.loading")).modifier(CaptionStyle())
        }
    }

    private struct CaptionStyle: ViewModifier {
        func body(content: Content) -> some View {
            content.font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

// MARK: - Bottom Bar

@available(macOS 26.0, *)
private struct BottomBar: View {
    @Environment(AppState.self) private var state
    @Binding var showHistory: Bool

    var body: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showHistory.toggle() }
            } label: {
                Image(systemName: showHistory ? "xmark" : "clock")
                    .font(.callout)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .foregroundStyle(showHistory ? .primary : .secondary)
            .help(showHistory ? Text(L("close")) : Text(L("history")))
            .accessibilityLabel(showHistory ? L("close") : L("history"))

            if !showHistory { EngineLabel() }

            Spacer()

            if showHistory {
                Text(String(format: L("history.entries %lld"), state.history.entries.count))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if !state.history.entries.isEmpty {
                    Button { state.history.clear() } label: {
                        Text(L("history.clear.all")).font(.callout)
                    }
                    .buttonStyle(.plain).foregroundStyle(.red)
                }
            } else {
                if state.showCopied {
                    Label(L("copied"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.caption)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
                Spacer()
                Button { state.clear() } label: {
                    Image(systemName: "xmark.circle").font(.callout)
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help(Text(L("clear")))
                .accessibilityLabel(L("clear"))
                .disabled(state.sourceText.isEmpty && state.translatedText.isEmpty)

                if state.sourceText.isEmpty || state.isTranslating {
                    Button(L("translate")) { state.translate() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .keyboardShortcut(.return, modifiers: .command)
                        .accessibilityHint(L("a11y.translate.hint"))
                        .disabled(true)
                } else {
                    Button(L("translate")) { state.translate() }
                        .buttonStyle(.glassProminent)
                        .controlSize(.small)
                        .keyboardShortcut(.return, modifiers: .command)
                        .accessibilityHint(L("a11y.translate.hint"))
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial)
    }
}

// MARK: - Bottom Bar
