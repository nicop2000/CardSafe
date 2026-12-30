import Foundation

enum SetupStep: Hashable {
    case welcome
    case newPassword
    case otherDevice
}

/// How far the user has got. The vault alone does not tell: it is already unlocked while the setup
/// still has a closing page, and while the lock screen says hello.
enum AppStage: Equatable {
    case setup(SetupStep)
    case lockScreen
    case open

    init(launchingInto state: Vault.State) {
        self = switch state {
            case .setupRequired: .setup(.welcome)
            case .unlocked: .open
            case .locked, .excluded: .lockScreen
        }
    }

    func following(from old: Vault.State, to new: Vault.State) -> AppStage {
        switch (old, new) {
            case (_, .setupRequired): .setup(.welcome)
            case (.setupRequired, _), (_, .unlocked): self
            case (_, .locked), (_, .excluded): .lockScreen
        }
    }
}

enum AppScreen: Equatable {
    case setup(SetupStep)
    case vaultFound
    case setupFinished
    /// The vault is open, but it was made here and its recovery sheet is not recorded as kept.
    case recoverySheet
    case lock
    case content

    /// The sheet is asked about before the stage: however the vault was opened and wherever the user had got to,
    /// a required sheet stands in front of the entries. Only the setup keeps its own closing pages, which end in it.
    init(state: Vault.State, stage: AppStage, sheet: Vault.RecoverySheetStanding) {
        self = switch (state, stage) {
            case (.setupRequired, .setup(let step)): .setup(step)
            case (.setupRequired, _): .setup(.welcome)
            case (.locked, .setup): .vaultFound
            case (.unlocked, .setup): .setupFinished
            case (.unlocked, _) where sheet == .required: .recoverySheet
            case (.unlocked, .open): .content
            case (.locked, _), (.excluded, _), (.unlocked, .lockScreen): .lock
        }
    }
}

/// The screen that stays in the window while the lock screen stands above it. Unlocking returns to it as it
/// was left, with every sheet that is open on it and with what was typed there. It is given up as soon as
/// the lock is more than the usual one: what was open belonged to a vault that is then no longer the same.
struct ScreenBeneathLock: Equatable {
    private(set) var screen: AppScreen?
    /// Counts up when the vault that was unlocked is not the one that was locked. Whatever is mounted starts over then.
    private(set) var generation = 0
    private var lastOpenKey: UUID?
    private var wasShut = false

    /// Whether the lock screen leaves what is beneath it in place. Only the lock that asks for the password
    /// of the vault that was open does: an exclusion, a missing or replaced secret, a replaced password,
    /// a vault that was joined or set up anew all end where they would without anything having been open.
    static func lockKeepsPlace(state: Vault.State, reason: LockReason) -> Bool {
        switch state {
            case .unlocked: true
            case .locked: reason == .routine
            case .excluded, .setupRequired: false
        }
    }

    /// What the window holds while `target` is the screen to show. The lock screen is not among it:
    /// it stands above, in a window of its own. The closing page of the setup and the page that asks for the
    /// recovery sheet stay until the user leaves them, so that the sheet they have opened is still there
    /// after a lock and can end with a confirmation once it is kept.
    func mounted(for target: AppScreen) -> AppScreen? {
        switch target {
            case .lock: screen
            case .content, .recoverySheet: staysUntilLeft ? screen : target
            default: target
        }
    }

    private var staysUntilLeft: Bool {
        screen == .setupFinished || screen == .recoverySheet
    }

    mutating func follow(_ target: AppScreen, lockKeepsPlace: Bool, openKey: UUID?) {
        if let openKey {
            if wasShut, screen != nil, lastOpenKey != openKey {
                generation += 1
            }
            lastOpenKey = openKey
            wasShut = false
        } else {
            wasShut = true
        }
        if target != .lock {
            screen = mounted(for: target)
        } else if !lockKeepsPlace || (screen != .content && !staysUntilLeft) {
            screen = nil
        }
    }

    /// The user has gone on from the closing page of the setup or from the page that asks for the recovery sheet.
    mutating func leaveClosingPage() {
        if staysUntilLeft {
            screen = .content
        }
    }
}
