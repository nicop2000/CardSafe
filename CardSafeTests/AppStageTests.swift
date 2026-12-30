import Testing
import Foundation
#if os(iOS)
import UIKit
#endif
@testable import CardSafe

@Suite("Screens around the vault")
struct AppStageTests {
    @Test("A new vault leads over the closing page, not straight to the entries")
    func firstPassword() {
        let stage = AppStage.setup(.newPassword).following(from: .setupRequired, to: .unlocked)
        #expect(AppScreen(state: .unlocked, stage: stage, sheet: .kept) == .setupFinished)
        #expect(AppScreen(state: .unlocked, stage: .open, sheet: .kept) == .content)
    }

    @Test("A vault that arrives during setup is announced before the lock screen", arguments: [SetupStep.welcome, .newPassword, .otherDevice])
    func vaultArrives(step: SetupStep) {
        let stage = AppStage.setup(step).following(from: .setupRequired, to: .locked)
        #expect(AppScreen(state: .locked, stage: stage, sheet: .kept) == .vaultFound)
    }

    @Test("Without an unlocked vault no stage shows the entries",
          arguments: [Vault.State.setupRequired, .locked, .excluded], [AppStage.open, .lockScreen, .setup(.newPassword)])
    func entriesNeedAnUnlockedVault(state: Vault.State, stage: AppStage) {
        #expect(AppScreen(state: state, stage: stage, sheet: .kept) != .content)
    }

    @Test("Locking and excluding lead to the lock screen from everywhere", arguments: [AppStage.open, .setup(.newPassword)])
    func locking(stage: AppStage) {
        for state in [Vault.State.locked, .excluded] {
            let next = stage.following(from: .unlocked, to: state)
            #expect(AppScreen(state: state, stage: next, sheet: .kept) == .lock)
        }
    }

    @Test("A required recovery sheet stands in front of the entries wherever the user had got to", arguments: [AppStage.open, .lockScreen])
    func requiredSheet(stage: AppStage) {
        #expect(AppScreen(state: .unlocked, stage: stage, sheet: .required) == .recoverySheet)
        for state in [Vault.State.locked, .excluded] {
            #expect(AppScreen(state: state, stage: stage, sheet: .required) == .lock)
        }
    }

    @Test("The setup ends in the required sheet by its own closing pages")
    func requiredSheetDuringSetup() {
        #expect(AppScreen(state: .unlocked, stage: .setup(.newPassword), sheet: .required) == .setupFinished)
    }

    @Test("A sheet that is merely missing or outdated leaves the entries reachable",
          arguments: [Vault.RecoverySheetStanding.missing, .outdated, .kept])
    func sheetThatIsNotRequired(sheet: Vault.RecoverySheetStanding) {
        #expect(AppScreen(state: .unlocked, stage: .open, sheet: sheet) == .content)
    }

    @Test("Deleting everything starts over")
    func wipe() {
        #expect(AppStage.open.following(from: .unlocked, to: .setupRequired) == .setup(.welcome))
        #expect(AppStage(launchingInto: .setupRequired) == .setup(.welcome))
        #expect(AppStage(launchingInto: .locked) == .lockScreen)
    }
}

@Suite("What the lock screen leaves in place")
struct ScreenBeneathLockTests {
    private let key = UUID()

    /// The entries are open, as after an unlock.
    private func open(_ screen: AppScreen = .content) -> ScreenBeneathLock {
        var beneath = ScreenBeneathLock()
        beneath.follow(screen, lockKeepsPlace: true, openKey: key)
        return beneath
    }

    @Test("A lock that asks for the same vault's password leaves the screen and its sheets where they were",
          arguments: [AppScreen.content, .recoverySheet, .setupFinished])
    func usualLockKeepsThePlace(screen: AppScreen) {
        var beneath = open(screen)
        beneath.follow(.lock, lockKeepsPlace: true, openKey: nil)
        #expect(beneath.screen == screen)
        #expect(beneath.mounted(for: .lock) == screen)

        beneath.follow(screen, lockKeepsPlace: true, openKey: key)
        #expect(beneath.screen == screen)
        #expect(beneath.generation == 0, "Nothing starts over")
    }

    @Test("Only the usual lock of an existing vault keeps the place", arguments: LockReason.allCases)
    func reasons(reason: LockReason) {
        #expect(ScreenBeneathLock.lockKeepsPlace(state: .locked, reason: reason) == (reason == .routine))
        #expect(!ScreenBeneathLock.lockKeepsPlace(state: .excluded, reason: reason))
        #expect(!ScreenBeneathLock.lockKeepsPlace(state: .setupRequired, reason: reason))
        #expect(ScreenBeneathLock.lockKeepsPlace(state: .unlocked, reason: reason), "The moment between the password and the entries")
    }

    @Test("A lock for any other reason gives up what was open, also when the reason turns up later")
    func otherLocksDiscard() {
        var beneath = open()
        beneath.follow(.lock, lockKeepsPlace: false, openKey: nil)
        #expect(beneath.screen == nil)
        #expect(beneath.mounted(for: .lock) == nil)

        beneath = open()
        beneath.follow(.lock, lockKeepsPlace: true, openKey: nil)
        beneath.follow(.lock, lockKeepsPlace: false, openKey: nil)
        #expect(beneath.screen == nil)
        beneath.follow(.lock, lockKeepsPlace: true, openKey: nil)
        #expect(beneath.screen == nil, "What was given up does not come back")
    }

    @Test("Deleting everything leaves nothing of the entries beneath the setup")
    func wipe() {
        var beneath = open()
        beneath.follow(.setup(.welcome), lockKeepsPlace: false, openKey: nil)
        #expect(beneath.screen == .setup(.welcome))
        #expect(beneath.mounted(for: .setup(.welcome)) == .setup(.welcome))
    }

    @Test("A page that has no open vault behind it is not kept beneath a lock")
    func pageWithoutAVaultIsNotKept() {
        var beneath = ScreenBeneathLock()
        beneath.follow(.vaultFound, lockKeepsPlace: false, openKey: nil)
        beneath.follow(.lock, lockKeepsPlace: true, openKey: nil)
        #expect(beneath.screen == nil)
    }

    @Test("An unlock that opens another key than the one that was locked starts over")
    func anotherKeyStartsOver() {
        var beneath = open()
        beneath.follow(.lock, lockKeepsPlace: true, openKey: nil)
        beneath.follow(.content, lockKeepsPlace: true, openKey: UUID())
        #expect(beneath.generation == 1)

        beneath.follow(.content, lockKeepsPlace: true, openKey: UUID())
        #expect(beneath.generation == 1, "A key that is replaced while the vault is open belongs to what is on screen")
    }

    @Test("The page that asks for the recovery sheet stays once the sheet is kept, until the user leaves it",
          arguments: [AppScreen.recoverySheet, .setupFinished])
    func closingPageStaysUntilLeft(page: AppScreen) {
        var beneath = open(page)
        #expect(beneath.mounted(for: .content) == page)
        beneath.follow(.content, lockKeepsPlace: true, openKey: key)
        #expect(beneath.screen == page)

        beneath.follow(.lock, lockKeepsPlace: true, openKey: nil)
        beneath.follow(.content, lockKeepsPlace: true, openKey: key)
        #expect(beneath.screen == page, "Also across a lock, where the confirmation may still be open")

        beneath.leaveClosingPage()
        #expect(beneath.screen == .content)
        #expect(beneath.mounted(for: .content) == .content)
    }

    @Test("The closing page of the setup is still there after a lock, although the setup is over by then")
    func setupClosingPageSurvivesLock() {
        var beneath = open(.setupFinished)
        beneath.follow(.lock, lockKeepsPlace: true, openKey: nil)
        #expect(beneath.mounted(for: .recoverySheet) == .setupFinished)
        beneath.follow(.recoverySheet, lockKeepsPlace: true, openKey: key)
        #expect(beneath.screen == .setupFinished)
    }

    @Test("Launching into the lock screen has nothing beneath it")
    func launch() {
        var beneath = ScreenBeneathLock()
        beneath.follow(.lock, lockKeepsPlace: true, openKey: nil)
        #expect(beneath.mounted(for: .lock) == nil)
        beneath.follow(.content, lockKeepsPlace: true, openKey: key)
        #expect(beneath.screen == .content)
        #expect(beneath.generation == 0)
    }
}

@Suite("Lock screen")
struct LockMomentTests {
    private func mood(state: Vault.State = .locked, reason: LockReason = .routine, lockedOut: Bool = false,
                      attempt: UnlockAttempt = .none, hasInput: Bool = false, onGuard: Bool = false) -> GuardianMood {
        LockMoment(state: state, reason: reason, isLockedOut: lockedOut, attempt: attempt, hasInput: hasInput,
                   isOnGuard: onGuard).mood
    }

    @Test("Bo shows what is going on")
    func moods() {
        #expect(mood() == .asleep)
        #expect(mood(hasInput: true) == .shy)
        #expect(mood(attempt: .checking) == .shy)
        #expect(mood(attempt: .rejected) == .worried)
        #expect(mood(lockedOut: true, attempt: .rejected) == .alarmed)
        #expect(mood(state: .unlocked, attempt: .checking, hasInput: true) == .happy)
        #expect(mood(state: .excluded, reason: .excluded) == .worried)
    }

    @Test("Typing again after a wrong password clears the complaint")
    func typingAfterRejection() {
        #expect(mood(attempt: .rejected, hasInput: true) == .shy)
    }

    @Test("Opening the app brings up the shield until the user is known")
    func guarding() {
        #expect(mood(onGuard: true) == .defending)
        #expect(mood(hasInput: true, onGuard: true) == .ducking)
        #expect(mood(attempt: .rejected, onGuard: true) == .blocking)
        #expect(mood(lockedOut: true, onGuard: true) == .alarmed)
        #expect(mood(state: .unlocked, onGuard: true) == .happy)
    }

    @Test("Bo raises no shield where the user needs an explanation", arguments: LockReason.allCases.filter { $0 != .routine })
    func noShield(reason: LockReason) {
        #expect(mood(reason: reason, onGuard: true) == mood(reason: reason))
        #expect(mood(reason: reason, attempt: .rejected, onGuard: true) == .worried)
    }
}

@Suite("New password")
struct NewPasswordTests {
    @Test("A weak password needs consent, and changing it takes the consent back")
    func consent() {
        var entry = NewPassword(password: "12345678", confirmation: "12345678")
        #expect(!entry.isComplete)
        entry.acceptsWeakness = true
        #expect(entry.isComplete)
        entry.password = "87654321"
        #expect(!entry.acceptsWeakness)
    }

    @Test("Mismatched and short entries are named")
    func problems() {
        #expect(NewPassword(password: "Tisch-4821", confirmation: "Tisch-4822").problem == .mismatch)
        #expect(NewPassword(password: "Tis-1", confirmation: "Tis-1").problem == .tooShort)
        #expect(NewPassword(password: "Tisch-4821", confirmation: "Tisch-4821").problem == nil)
    }
}

#if os(iOS)
@Suite("Cover for the app switcher")
@MainActor
struct PrivacyCurtainTests {
    private func covers(in scene: UIWindowScene) -> [UIWindow] {
        scene.windows.filter { $0.windowLevel == PrivacyCurtain.windowLevel && !$0.isHidden }
    }

    /// The app the tests run in has its curtain up, so the scenes are told what the system tells them.
    @Test("Every scene that stops being in front is covered by one window, until it is in front again")
    func coversEachScene() throws {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        #expect(!scenes.isEmpty)
        for scene in scenes {
            let before = covers(in: scene).count
            NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: scene)
            NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: scene)
            #expect(covers(in: scene).count == before + 1)
            NotificationCenter.default.post(name: UIScene.didActivateNotification, object: scene)
            #expect(covers(in: scene).count == before)
        }
    }
}
#endif
