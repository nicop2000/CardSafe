import SwiftUI

/// Why the password is asked for.
enum LockReason: CaseIterable {
    /// The password is not asked for yet: the secret comes first.
    case secretMissing
    case secretOfAnotherVault
    case secretReplaced
    /// Another device has taken this device's vault into its own. That vault's secret comes first.
    case secretOfJoinedVault
    case routine
    case firstUnlock
    case passwordChangedElsewhere
    /// The secret of the vault that took this one over is here, and its password is asked for.
    case joinedElsewhere
    case differentVault
    case excluded

    @MainActor
    init(vault: Vault) {
        // An excluded device mostly lacks the secret as well. That it was excluded is what its user has to hear.
        self = if vault.state == .excluded {
            .excluded
        } else if let missing = vault.missingSecret {
            switch missing {
                case .neverReceived: .secretMissing
                case .ofAnotherVault: .secretOfAnotherVault
                case .replacedElsewhere: .secretReplaced
                case .joinedElsewhere: .secretOfJoinedVault
            }
        } else if vault.foundDifferentVault {
            .differentVault
        } else if vault.joinedElsewhere {
            .joinedElsewhere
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
    /// Someone opened the app and has not shown yet who they are.
    case guarding
    case typing(behindShield: Bool)
    case rejected(behindShield: Bool)
    case lockedOut
    case opened

    init(state: Vault.State, reason: LockReason, isLockedOut: Bool, attempt: UnlockAttempt, hasInput: Bool,
         isOnGuard: Bool = false) {
        // The other reasons call for an explanation, not for a shield.
        let hasShield = isOnGuard && reason == .routine
        self = if state == .unlocked {
            .opened
        } else if isLockedOut {
            .lockedOut
        } else if attempt == .checking || hasInput {
            .typing(behindShield: hasShield)
        } else if attempt == .rejected {
            .rejected(behindShield: hasShield)
        } else if hasShield {
            .guarding
        } else {
            .waiting(reason)
        }
    }

    var mood: GuardianMood {
        switch self {
            case .waiting(.secretMissing): .searching
            case .waiting(.secretOfAnotherVault): .worried
            case .waiting(.secretReplaced): .watching
            case .waiting(.secretOfJoinedVault), .waiting(.joinedElsewhere): .watching
            case .waiting(.routine): .asleep
            case .waiting(.firstUnlock): .waving
            case .waiting(.passwordChangedElsewhere): .watching
            case .waiting(.differentVault): .worried
            case .waiting(.excluded): .worried
            case .guarding: .defending
            case .typing(let behindShield): behindShield ? .ducking : .shy
            case .rejected(let behindShield): behindShield ? .blocking : .worried
            case .lockedOut: .alarmed
            case .opened: .happy
        }
    }

    var line: LocalizedStringKey {
        switch self {
            case .waiting(.secretMissing): "Mir fehlt noch dein Tresorschlüssel."
            case .waiting(.secretOfAnotherVault), .waiting(.differentVault): "Das hier kenne ich nicht."
            case .waiting(.secretReplaced): "Es gibt einen neuen Tresorschlüssel."
            case .waiting(.secretOfJoinedVault), .waiting(.joinedElsewhere): "Deine beiden Hidden Pockets sind jetzt eins."
            case .waiting(.routine): "Zzz … Dein Passwort weckt mich."
            case .waiting(.firstUnlock): "Hallo! Hier kennen wir uns noch nicht."
            case .waiting(.passwordChangedElsewhere): "Es gibt ein neues Passwort."
            case .waiting(.excluded): "Ich darf dich gerade nicht hereinlassen."
            case .guarding: "Halt! Wer da?"
            case .typing: "Ich schaue nicht hin."
            case .rejected(behindShield: true): "Halt! So kommst du hier nicht vorbei."
            case .rejected(behindShield: false): "Das war es nicht. Probier es noch einmal."
            case .lockedOut: "Stopp! Das war zu oft falsch."
            case .opened: "Da bist du ja!"
        }
    }

    var spokenLine: LocalizedStringKey? {
        self == .guarding ? "Bo bewacht deine Karten. Entsperre Hidden Pocket, um sie zu sehen." : nil
    }
}
