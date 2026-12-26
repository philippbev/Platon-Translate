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
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .foregroundStyle(Theme.muted)
                .padding(.top, 8)
            VStack(alignment: .leading, spacing: 8) { details }
                .padding(.top, 20)
            HStack(spacing: 8) {
                Spacer()
                actions
            }
            .padding(.top, 24)
        }
        .font(.system(size: 13))
        .lineSpacing(3)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(28)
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
                welcome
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
        SetupPage(title: "SwiftTranslate", subtitle: L("onboarding.welcome.subtitle")) {
            Text(L("feature.offline"))
            Text(L("feature.autotranslate"))
            Text(L("feature.hotkey"))
        } actions: {
            Button(L("onboarding.continue")) { showsWelcome = false }
                .buttonStyle(PrimaryButtonStyle())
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
                    Text(message).foregroundStyle(Theme.error)
                case .idle, .ready:
                    Text(L("download.size.hint"))
                }
            }
            .foregroundStyle(Theme.muted)
        } actions: {
            Button(downloadTitle) { Task { await state.startDownload() } }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(state.isDownloading)
        }
    }

    private var ready: some View {
        SetupPage(title: L("ready.title"), subtitle: L("ready.subtitle")) {
            Text(L("feature.hotkey"))
            Text(L("tip.autocopy"))
        } actions: {
            Button(L("onboarding.finish")) { state.onboardingCompleted = true }
                .buttonStyle(PrimaryButtonStyle())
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
