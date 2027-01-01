import Foundation

enum CardBranding: Codable, Hashable, CaseIterable {
    case visa, mastercard, amex, discover, other

    var display: String {
        switch self {
            case .visa:
                return "Visa"
            case .mastercard:
                return "Mastercard"
            case .amex:
                return "American Express"
            case .discover:
                return "Discover"
            case .other:
                return String(localized: "Anderer Anbieter")
        }
    }

    static func from(number: String) -> Self {
        let sanitized = number.replacingOccurrences(of: "\\D", with: "", options: .regularExpression)
        if sanitized.hasPrefix("4") {
            return .visa
        } else if sanitized.range(of: "^(5[1-5]|2[2-7])", options: .regularExpression) != nil {
            return .mastercard
        } else if sanitized.range(of: "^3[47]", options: .regularExpression) != nil {
            return .amex
        } else if sanitized.range(of: "^(6011|65|64[4-9]|622(12[6-9]|1[3-9][0-9]|[2-8][0-9]{2}|9[0-1][0-9]|92[0-5]))", options: .regularExpression) != nil {
            return .discover
        }
        return .other
    }
}
