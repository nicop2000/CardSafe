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
    case lock
    case content

    init(state: Vault.State, stage: AppStage) {
        self = switch (state, stage) {
            case (.setupRequired, .setup(let step)): .setup(step)
            case (.setupRequired, _): .setup(.welcome)
            case (.locked, .setup): .vaultFound
            case (.unlocked, .setup): .setupFinished
            case (.unlocked, .open): .content
            case (.locked, _), (.excluded, _), (.unlocked, .lockScreen): .lock
        }
    }
}
