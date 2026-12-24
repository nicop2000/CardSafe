import SwiftUI

/// Why the password is asked for.
enum LockReason: CaseIterable {
    case routine
    case firstUnlock
    case passwordChangedElsewhere
    case differentVault
    case excluded

    @MainActor
    init(vault: Vault) {
        self = if vault.state == .excluded {
            .excluded
        } else if vault.foundDifferentVault {
            .differentVault
        } else if vault.passwordChangedElsewhere {
            .passwordChangedElsewhere
        } else if vault.awaitsFirstUnlockHere {
            .firstUnlock
        } else {
            .routine
        }
    }
}

/// What the password field has come to since the lock screen appeared.
enum UnlockAttempt {
    case none
    case checking
    case rejected
}

/// What is happening on the lock screen right now. Bo's mood and words both follow from it.
enum LockMoment: Equatable {
    case waiting(LockReason)
    case typing
    case rejected
    case lockedOut
    case opened

    init(state: Vault.State, reason: LockReason, isLockedOut: Bool, attempt: UnlockAttempt, hasInput: Bool) {
        self = if state == .unlocked {
            .opened
        } else if isLockedOut {
            .lockedOut
        } else if attempt == .checking || hasInput {
            .typing
        } else if attempt == .rejected {
            .rejected
        } else {
            .waiting(reason)
        }
    }

    var mood: GuardianMood {
        switch self {
            case .waiting(.routine): .asleep
            case .waiting(.firstUnlock): .waving
            case .waiting(.passwordChangedElsewhere): .watching
            case .waiting(.differentVault): .worried
            case .waiting(.excluded): .worried
            case .typing: .shy
            case .rejected: .worried
            case .lockedOut: .alarmed
            case .opened: .happy
        }
    }

    var line: LocalizedStringKey {
        switch self {
            case .waiting(.routine): "Zzz … Dein Passwort weckt mich."
            case .waiting(.firstUnlock): "Hallo! Hier kennen wir uns noch nicht."
            case .waiting(.passwordChangedElsewhere): "Es gibt ein neues Passwort."
            case .waiting(.differentVault): "Das hier kenne ich nicht."
            case .waiting(.excluded): "Ich darf dich gerade nicht hereinlassen."
            case .typing: "Ich schaue nicht hin."
            case .rejected: "Das war es nicht. Probier es noch einmal."
            case .lockedOut: "Stopp! Das war zu oft falsch."
            case .opened: "Da bist du ja!"
        }
    }
}
