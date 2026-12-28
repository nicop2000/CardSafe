import Foundation

/// What the watch shows of one entry. It holds only what the watch has a use for: a card's PIN is not in it.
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

    var lastFourDigits: String {
        String(number.filter(\.isWholeNumber).suffix(4))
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
