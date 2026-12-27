import SwiftUI
import Translation

/// Shared layout of all setup steps: heading, details, actions at the bottom right.
struct SetupPage<Details: View, Actions: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let details: Details
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 56, height: 56)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text(subtitle).foregroundStyle(.theme(Theme.inkMuted))
                    VStack(alignment: .leading, spacing: 8) { details }
                        .labelIconToTitleSpacing(8)
                        .labelReservedIconWidth(18)
                        .padding(.top, 14)
                }
                .padding(.top, 4)
            }
            HStack(spacing: 8) {
                Spacer()
                actions
            }
            .controlSize(.large)
            .padding(.top, 20)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(24)
    }
}

@available(macOS 26.0, *)
struct OnboardingView: View {
    @Environment(AppState.self) private var state
    @State private var showsWelcome = true

    var body: some View {
        Group {
            if state.downloadStatus == .ready {
                ready
            } else if showsWelcome {
                if state.localModel.status == .unloaded { unloaded } else { welcome }
            } else {
                download
            }
        }
        // Single .translationTask that reacts to state.prepareConfig.
        // AppState.triggerNextDownload() swaps prepareConfig to advance the queue.
        .translationTask(state.prepareConfig) { @MainActor session in
            await state.prepareDownload(using: session)
        }
    }

    private var welcome: some View {
        SetupPage(title: AppVariant.name, subtitle: L("onboarding.welcome.subtitle")) {
            Label(L("feature.offline"), systemImage: "lock")
            Label(L("feature.autotranslate"), systemImage: "text.cursor")
            Label(L("feature.hotkey"), systemImage: "keyboard")
        } actions: {
            Button(L("onboarding.continue")) { showsWelcome = false }
                .prominentButton()
                .keyboardShortcut(.defaultAction)
        }
    }

    /// Without the language packs, Apple cannot stand in for the unloaded model.
    private var unloaded: some View {
        SetupPage(title: L("unloaded.title"), subtitle: L("unloaded.subtitle")) {
            Text(L("unloaded.packs")).foregroundStyle(.theme(Theme.inkMuted))
        } actions: {
            Button(L("unloaded.packs.button")) { showsWelcome = false }
                .quietButton()
            Button(L("model.load")) { state.localModel.loadAgain() }
                .prominentButton()
                .keyboardShortcut(.defaultAction)
        }
    }

    private var download: some View {
        SetupPage(title: L("download.title"), subtitle: L("download.subtitle")) {
            Group {
                switch state.downloadStatus {
                case .checkingAvailability:
                    Text(L("download.checking"))
                case .downloading(let pair):
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(progressLabel(pair))
                    }
                    Text(L("download.apple.instructions"))
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.theme(Theme.danger))
                case .idle, .ready:
                    Text(L("download.size.hint"))
                }
            }
            .foregroundStyle(.theme(Theme.inkMuted))
        } actions: {
            if state.localModel.status == .unloaded && !state.isDownloading {
                Button(L("model.load")) { state.localModel.loadAgain() }
                    .quietButton()
            }
            Button(downloadTitle) { Task { await state.startDownload() } }
                .prominentButton()
                .keyboardShortcut(.defaultAction)
                .disabled(state.isDownloading)
        }
    }

    private var ready: some View {
        SetupPage(title: L("ready.title"), subtitle: L("ready.subtitle")) {
            Label(L("feature.hotkey"), systemImage: "keyboard")
            Label(L("tip.autocopy"), systemImage: "document.on.document")
        } actions: {
            Button(L("onboarding.finish")) { state.onboardingCompleted = true }
                .prominentButton()
                .keyboardShortcut(.defaultAction)
        }
    }

    private var downloadTitle: String {
        switch state.downloadStatus {
        case .checkingAvailability: L("download.checking.button")
        case .downloading: L("download.loading.button")
        case .failed: L("download.retry")
        case .idle, .ready: L("download.start")
        }
    }

    private func progressLabel(_ pair: LangPair) -> String {
        let source = SupportedLanguage.from(id: pair.source)?.localizedName ?? pair.source
        let target = SupportedLanguage.from(id: pair.target)?.localizedName ?? pair.target
        return "\(source) → \(target) (\(state.downloadQueueIndex + 1)/\(state.downloadQueue.count))"
    }
}
