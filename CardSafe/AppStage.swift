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
        self = state == .setupRequired ? .setup(.welcome) : .lockScreen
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
    init(state: Vault.State, stage: AppStage, sheet: Vault.RecoverySheetStanding = .kept) {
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
