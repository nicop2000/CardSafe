import Foundation

enum CardType: Codable, Hashable, CaseIterable {

    case credit, debit, prepaid, gift, other

    var display: String {
        switch self {
        case .credit:
            return String(localized: "Kreditkarte")
        case .debit:
            return String(localized: "Debitkarte")
        case .prepaid:
            return String(localized: "Prepaid-Karte")
        case .gift:
            return String(localized: "Geschenkkarte")
        case .other:
            return String(localized: "Sonstige Karte")
        }
    }
}
