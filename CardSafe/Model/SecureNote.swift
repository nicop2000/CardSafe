import Foundation

enum SecureNoteCategory: String, Codable, CaseIterable {
    case note
    case identityNumber
    case recoveryKey
    case backupCodes

    /// A category added by a newer version on another device still opens here, as a plain note.
    init(from decoder: Decoder) throws {
        self = SecureNoteCategory(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .note
    }

    var display: String {
        switch self {
            case .note: String(localized: "Sichere Notiz")
            case .identityNumber: String(localized: "Ausweis- oder Versicherungsnummer")
            case .recoveryKey: String(localized: "Wiederherstellungsschlüssel")
            case .backupCodes: String(localized: "2FA-Backup-Codes")
        }
    }

    var symbol: String {
        switch self {
            case .note: "note.text"
            case .identityNumber: "person.text.rectangle"
            case .recoveryKey: "key.horizontal"
            case .backupCodes: "number.square"
        }
    }
}

/// Free text that is as secret as a card: a social security number, a wallet recovery phrase, backup codes.
struct SecureNote: Codable, Identifiable, Hashable {
    /// Notes share the keychain with the cards; the prefix tells their items apart.
    static let idPrefix = "note."

    let id: String
    var title: String
    var category: SecureNoteCategory
    var content: String
    var comment: String
    var updatedAt: Date

    init(id: String = SecureNote.idPrefix + UUID().uuidString,
         title: String = "",
         category: SecureNoteCategory = .note,
         content: String = "",
         comment: String = "",
         updatedAt: Date = .now) {
        self.id = id
        self.title = title
        self.category = category
        self.content = content
        self.comment = comment
        self.updatedAt = updatedAt
    }

    var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct NoteDraft: Identifiable {
    var note: SecureNote
    let isNew: Bool
    var id: String { note.id }
}
