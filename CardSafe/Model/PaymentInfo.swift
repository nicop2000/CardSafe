import Foundation

struct PaymentInfo: Codable, Hashable {
    let cardNumber: String
    let expirationDate: Expiration
    let cvv: String

    func isValidCardNumber() -> Bool {
        let sanitized = cardNumber.replacingOccurrences(of: "\\D", with: "", options: .regularExpression)
        guard !sanitized.isEmpty, sanitized.allSatisfy(\.isNumber) else {
            return false
        }
        var sum = 0
        let reversedDigits = sanitized.reversed().map { Int(String($0))! }
        for (index, digit) in reversedDigits.enumerated() {
            if index % 2 == 1 {
                let doubled = digit * 2
                sum += (doubled > 9) ? (doubled - 9) : doubled
            } else {
                sum += digit
            }
        }

        return sum % 10 == 0
    }

    init(cardNumber: String, expirationDate: Expiration, cvv: String) {
        self.cardNumber = cardNumber
        self.expirationDate = expirationDate
        self.cvv = cvv
    }
    init() {
        self.cardNumber = ""
        self.expirationDate = Expiration(
            month: Calendar.current.component(.month, from: .now),
            year: Calendar.current.component(.year, from: .now)
        )
        self.cvv = ""
    }

    static let maximumDigits = 19

    var lastFourDigits: String {
        String(cardNumber.filter(\.isWholeNumber).suffix(4))
    }

    /// "•••• 4242", or an empty string when no number is stored.
    var shortMaskedNumber: String {
        lastFourDigits.isEmpty ? "" : "•••• \(lastFourDigits)"
    }

    var maskedCardNumber: String {
        let digits = cardNumber.filter(\.isWholeNumber)
        guard digits.count > 4 else { return cardNumber }
        let masked = String(repeating: "•", count: digits.count - 4) + digits.suffix(4)
        return Self.grouped(masked, branding: CardBranding.from(number: digits))
    }

    /// Strips everything but digits and groups them the way the card prints them.
    static func formattedCardNumber(_ input: String) -> String {
        let digits = String(input.filter(\.isWholeNumber).prefix(maximumDigits))
        return grouped(digits, branding: CardBranding.from(number: digits))
    }

    private static func grouped(_ characters: String, branding: CardBranding) -> String {
        let groupSizes = branding == .amex ? [4, 6, 5] : [4, 4, 4, 4, 3]
        var groups: [Substring] = []
        var rest = Substring(characters)
        for size in groupSizes where !rest.isEmpty {
            groups.append(rest.prefix(size))
            rest = rest.dropFirst(size)
        }
        if !rest.isEmpty {
            groups.append(rest)
        }
        return groups.joined(separator: " ")
    }

}
