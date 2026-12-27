import Foundation

/// What is typed into the two fields for a new app password, and whether it may be used.
struct NewPassword {
    enum Problem {
        case mismatch
        case tooShort
        case unchanged

        var display: String {
            switch self {
                case .mismatch: String(localized: "Die Passwörter stimmen nicht überein")
                case .tooShort: String(localized: "Das Passwort muss mindestens \(Vault.minimumPasswordLength) Zeichen lang sein")
                case .unchanged: String(localized: "Das ist dein bisheriges Passwort. Wähle ein anderes.")
            }
        }
    }

    var password = "" {
        didSet {
            if password != oldValue {
                acceptsWeakness = false
            }
        }
    }
    var confirmation = ""
    var acceptsWeakness = false

    var strength: PasswordStrength? {
        password.isEmpty ? nil : PasswordStrength(password)
    }

    var needsConsent: Bool { strength == .weak }

    var isComplete: Bool {
        !password.isEmpty && !confirmation.isEmpty && (!needsConsent || acceptsWeakness)
    }

    var problem: Problem? {
        if password != confirmation { return .mismatch }
        if password.count < Vault.minimumPasswordLength { return .tooShort }
        return nil
    }
}
