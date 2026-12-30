import Foundation

/// What the watch shows of one entry. It holds only what the watch has a use for.
enum WatchEntry: Codable, Equatable, Identifiable {
    case card(WatchCard)
    case note(WatchNote)

    var id: String {
        switch self {
            case .card(let card): card.id
            case .note(let note): note.id
        }
    }

    var listItem: WatchListItem {
        switch self {
            case .card(let card): WatchListItem(id: card.id, kind: .card, title: card.title, detail: card.lastFourDigits)
            case .note(let note): WatchListItem(id: note.id, kind: .note, title: note.title, detail: "")
        }
    }
}

struct WatchCard: Codable, Equatable {
    let id: String
    let title: String
    let holder: String
    /// Grouped the way the card prints it.
    let number: String
    let expiry: String
    let securityCode: String
    let pin: String

    var lastFourDigits: String {
        String(number.filter(\.isWholeNumber).suffix(4))
    }

    /// The number with its middle covered. Below twelve digits the first and last four would leave next to
    /// nothing covered, so only the last four stay readable then.
    var maskedNumber: String {
        let count = number.filter(\.isWholeNumber).count
        let leading = count >= 12 ? 4 : 0
        var position = 0
        return String(number.map { character in
            guard character.isWholeNumber else { return character }
            defer { position += 1 }
            return position < leading || position >= count - 4 ? character : "*"
        })
    }
}

/// The values of a card that the watch covers. At most one of them is uncovered at a time.
enum WatchCardSecret {
    case number
    case securityCode
    case pin

    /// What is uncovered after this value was tapped while `uncovered` was.
    func tapped(whileUncovered uncovered: WatchCardSecret?) -> WatchCardSecret? {
        uncovered == self ? nil : self
    }
}

struct WatchNote: Codable, Equatable {
    let id: String
    let title: String
    let content: String
}

/// One line of the list on the watch. It names an entry without anything secret of it.
struct WatchListItem: Codable, Equatable, Identifiable, Hashable {
    enum Kind: String, Codable {
        case card
        case note
    }

    let id: String
    let kind: Kind
    let title: String
    /// The last four digits of a card, empty for a note.
    let detail: String
}
