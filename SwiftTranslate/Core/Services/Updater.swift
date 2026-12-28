import Foundation
import Observation
import OSLog
import Sparkle

private let logger = Logger(subsystem: "com.philippbev.SwiftTranslate", category: "Updater")

/// Looks for new versions once a day and installs one after a click. Sparkle does the work,
/// this class takes the place of its dialogs so that the app can show a quiet row instead.
@available(macOS 26.0, *)
@Observable
@MainActor
final class Updater: NSObject {
    enum Phase: Equatable {
        case idle
        case checking
        case upToDate
        case checkFailed
        case available(version: String)
        case downloading
        case installing
        case installFailed
    }

    private(set) var phase = Phase.idle
    /// False in builds without an update feed, such as the prototype.
    private(set) var isRunning = false
    var checksAutomatically = false {
        didSet {
            if let sparkle, sparkle.automaticallyChecksForUpdates != checksAutomatically {
                sparkle.automaticallyChecksForUpdates = checksAutomatically
            }
        }
    }

    @ObservationIgnored private var sparkle: SPUUpdater?
    /// Sparkle's open question whether to install the version it found.
    @ObservationIgnored private var answer: ((SPUUserUpdateChoice) -> Void)?
    /// A new attempt after a failure does not ask again.
    @ObservationIgnored private var installsWhenFound = false

    /// The panel only mentions updates that can be installed or are being installed.
    var isWorthMentioning: Bool {
        switch phase {
        case .available, .downloading, .installing, .installFailed: true
        case .idle, .checking, .upToDate, .checkFailed: false
        }
    }

    var statusText: String {
        switch phase {
        case .idle: ""
        case .checking: L("update.checking")
        case .upToDate: L("update.uptodate")
        case .checkFailed: L("update.check.failed")
        case .available(let version): String(format: L("update.available %@"), version)
        case .downloading: L("update.downloading")
        case .installing: L("update.installing")
        case .installFailed: L("update.failed")
        }
    }

    func start() {
        guard sparkle == nil, Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        let sparkle = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: nil)
        do {
            try sparkle.start()
        } catch {
            logger.error("Updates are not available: \(error, privacy: .public)")
            return
        }
        self.sparkle = sparkle
        checksAutomatically = sparkle.automaticallyChecksForUpdates
        isRunning = true
    }

    func checkNow() {
        sparkle?.checkForUpdates()
    }

    func install() {
        if case .available = phase, let answer {
            self.answer = nil
            phase = .downloading
            answer(.install)
        } else if phase == .installFailed {
            installsWhenFound = true
            checkNow()
        }
    }

    func found(version: String, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        answer = reply
        phase = .available(version: version)
        if installsWhenFound {
            installsWhenFound = false
            install()
        }
    }

    private func failed(_ error: Error) {
        logger.error("Update failed: \(error, privacy: .public)")
        let wasInstalling = installsWhenFound || phase == .downloading || phase == .installing
        installsWhenFound = false
        phase = wasInstalling ? .installFailed : .checkFailed
    }
}

// MARK: - Sparkle's questions and messages

@available(macOS 26.0, *)
extension Updater: SPUUserDriver {
    /// Info.plist already answers this, so Sparkle does not ask.
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        phase = .checking
    }

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        found(version: appcastItem.displayVersionString, reply: reply)
    }

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        installsWhenFound = false
        phase = .upToDate
        acknowledgement()
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        failed(error)
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        phase = .downloading
    }

    func showDownloadDidStartExtractingUpdate() {
        phase = .installing
    }

    /// The click on "Update" was the consent, a second question is not needed.
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        phase = .installing
        reply(.install)
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool,
                              retryTerminatingApplication: @escaping () -> Void) {
        phase = .installing
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }

    /// Sparkle also calls this after a failure or an unsuccessful search. Their message stays.
    func dismissUpdateInstallation() {
        answer = nil
        switch phase {
        case .upToDate, .checkFailed, .installFailed: break
        default: phase = .idle
        }
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showExtractionReceivedProgress(_ progress: Double) {}
}
