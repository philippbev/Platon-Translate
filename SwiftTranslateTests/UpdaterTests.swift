import Foundation
import Sparkle
import Testing
@testable import SwiftTranslate

@MainActor
struct UpdaterTests {
    private struct Failure: Error {}
    private final class Answers { var choices: [SPUUserUpdateChoice] = [] }

    private func updater(offering version: String) -> (Updater, Answers) {
        let updater = Updater(), answers = Answers()
        updater.found(version: version) { answers.choices.append($0) }
        return (updater, answers)
    }

    @Test func waitsForTheClickAndInstallsOnce() {
        let (updater, answers) = updater(offering: "1.2.0")
        #expect(updater.phase == .available(version: "1.2.0"))
        #expect(updater.isWorthMentioning)
        #expect(updater.statusText.contains("1.2.0"))
        #expect(answers.choices.isEmpty)
        updater.install()
        updater.install()
        #expect(updater.phase == .downloading)
        #expect(answers.choices == [.install])
    }

    @Test func relaunchesWithoutASecondQuestion() {
        let (updater, _) = updater(offering: "1.2.0")
        updater.install()
        updater.showDownloadDidStartExtractingUpdate()
        var choice: SPUUserUpdateChoice?
        updater.showReady { choice = $0 }
        #expect(choice == .install)
        #expect(updater.phase == .installing)
    }

    @Test func keepsTheFailureAndInstallsAtTheNextAttempt() {
        let (updater, _) = updater(offering: "1.2.0")
        updater.install()
        updater.showUpdaterError(Failure()) {}
        updater.dismissUpdateInstallation()
        #expect(updater.phase == .installFailed)
        #expect(updater.isWorthMentioning)
        updater.install()
        var choices: [SPUUserUpdateChoice] = []
        updater.found(version: "1.2.0") { choices.append($0) }
        #expect(choices == [.install])
    }

    /// Without internet, a check must not leave a message in the panel.
    @Test func failedCheckStaysOutOfThePanel() {
        let updater = Updater()
        updater.showUserInitiatedUpdateCheck {}
        #expect(updater.phase == .checking)
        updater.showUpdaterError(Failure()) {}
        updater.dismissUpdateInstallation()
        #expect(updater.phase == .checkFailed)
        #expect(!updater.isWorthMentioning)
    }

    @Test func saysWhenThereIsNothingNew() {
        let updater = Updater()
        updater.showUserInitiatedUpdateCheck {}
        var isAcknowledged = false
        updater.showUpdateNotFoundWithError(Failure()) { isAcknowledged = true }
        updater.dismissUpdateInstallation()
        #expect(isAcknowledged)
        #expect(updater.phase == .upToDate)
    }

    /// A test run has no update feed.
    @Test func staysOffWithoutAFeed() {
        let updater = Updater()
        updater.start()
        #expect(!updater.isRunning)
    }
}
