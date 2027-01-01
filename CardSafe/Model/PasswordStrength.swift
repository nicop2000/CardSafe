import Foundation

/// A rough estimate of how long a password would hold against guessing, for the hint on the setup screen.
enum PasswordStrength: Int, Comparable {
    case tooShort
    case weak
    case fair
    case strong

    private static let commonParts = ["passwor", "qwert", "asdf", "letmein", "hallo", "cardsafe", "hiddenpocket", "geheim", "iloveyou"]

    init(_ password: String) {
        guard password.count >= Vault.minimumPasswordLength else {
            self = .tooShort
            return
        }
        let scalars = Array(password.unicodeScalars)
        let classes = [CharacterSet.lowercaseLetters, .uppercaseLetters, .decimalDigits]
            .filter { set in scalars.contains(where: set.contains) }
            .count + (scalars.contains { !CharacterSet.alphanumerics.contains($0) } ? 1 : 0)
        let onlyDigits = scalars.allSatisfy(CharacterSet.decimalDigits.contains)
        let lowered = password.lowercased()

        if Set(password).count <= 3 || Self.isSequence(scalars) || Self.commonParts.contains(where: lowered.contains) {
            self = .weak
        } else if onlyDigits {
            self = password.count >= 16 ? .fair : .weak
        } else if classes == 1 {
            self = password.count >= 16 ? .strong : password.count >= 12 ? .fair : .weak
        } else if password.count >= 12 || (classes >= 3 && password.count >= 10) {
            self = .strong
        } else {
            self = .fair
        }
    }

    /// Runs like 12345678 or hgfedcba.
    private static func isSequence(_ scalars: [Unicode.Scalar]) -> Bool {
        let steps = zip(scalars, scalars.dropFirst()).map { Int($1.value) - Int($0.value) }
        return steps.allSatisfy { $0 == 1 } || steps.allSatisfy { $0 == -1 }
    }

    static func < (lhs: PasswordStrength, rhs: PasswordStrength) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var display: String {
        switch self {
            case .tooShort: String(localized: "Zu kurz")
            case .weak: String(localized: "Schwach")
            case .fair: String(localized: "Mittel")
            case .strong: String(localized: "Stark")
        }
    }

    var hint: String {
        switch self {
            case .tooShort: String(localized: "Mindestens \(Vault.minimumPasswordLength) Zeichen")
            case .weak: String(localized: "Leicht zu erraten. Nutze mehr Zeichen und mische Buchstaben, Ziffern und Sonderzeichen.")
            case .fair: String(localized: "In Ordnung. Länger ist sicherer, zum Beispiel ein Satz aus mehreren Wörtern.")
            case .strong: String(localized: "Gutes Passwort.")
        }
    }
}
