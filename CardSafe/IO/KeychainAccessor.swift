import CryptoKit
import Foundation
import KeychainManager

/// Reads and writes the vault's keychain items: key records, encrypted cards and the legacy password hash.
class KeychainAccessor {
    static let legacyPasswordKey = "lockPassword"
    static let recordKeyPrefix = "vaultKey."

    private let keychainManager: KeychainManager
    let biometricKeys: BiometricKeyStore
    let failedAttempts: FailedAttemptStore

    init(keychainManager: KeychainManager = KeychainManager(serviceName: "CardSafe", accessGroup: nil),
         biometricKeys: BiometricKeyStore = BiometricKeyStore(service: "CardSafe.biometric"),
         failedAttempts: FailedAttemptStore = FailedAttemptStore(service: "CardSafe.attempts")) {
        self.keychainManager = keychainManager
        self.biometricKeys = biometricKeys
        self.failedAttempts = failedAttempts
    }

    private var items: GenericItemsManager { keychainManager.genericItems }

    private func isCardKey(_ key: String) -> Bool {
        key != Self.legacyPasswordKey && !key.hasPrefix(Self.recordKeyPrefix) && !key.hasPrefix(SecureNote.idPrefix)
    }

    // MARK: - Key records

    func vaultRecords() -> [VaultKeyRecord] {
        items.allKeys()
            .filter { $0.hasPrefix(Self.recordKeyPrefix) }
            .compactMap { key in
                guard let data: Data = try? items.fetchItem(key: key) else { return nil }
                return try? JSONDecoder().decode(VaultKeyRecord.self, from: data)
            }
    }

    /// True when a key record lives in iCloud, which only happens while sync is turned on on some device.
    var hasSyncedRecords: Bool {
        items.allKeys().contains { key in
            guard key.hasPrefix(Self.recordKeyPrefix) else { return false }
            let synced: Data? = try? items.fetchItem(key: key, synchronize: true)
            return synced != nil
        }
    }

    func save(record: VaultKeyRecord, sync: Bool) throws {
        try store(try JSONEncoder().encode(record), key: Self.recordKeyPrefix + record.id.uuidString, sync: sync)
    }

    func legacyPasswordHash() -> String? {
        try? items.fetchItem(key: Self.legacyPasswordKey)
    }

    func deleteLegacyPasswordHash() {
        try? items.deleteItem(key: Self.legacyPasswordKey)
    }

    var hasPassword: Bool {
        !vaultRecords().isEmpty || legacyPasswordHash()?.isEmpty == false
    }

    // MARK: - Cards

    /// Cards stored by older versions are plain JSON. They are returned and encrypted on the way,
    /// so the migration also covers cards that arrive later from a device that has not updated yet.
    func getAllCards(keys: [UUID: SymmetricKey], newCardsKeyID: UUID, sync: Bool) -> [Card] {
        var cards: [Card] = []
        for cardID in items.allKeys().filter(isCardKey) {
            guard let data: Data = try? items.fetchItem(key: cardID) else { continue }
            if let encrypted = try? JSONDecoder().decode(EncryptedCard.self, from: data) {
                guard let key = keys[encrypted.keyID],
                      let card: Card = try? VaultCrypto.open(encrypted, id: cardID, key: key) else {
                    print("Skipping card \(cardID): no matching key")
                    continue
                }
                cards.append(card)
            } else if let card = try? JSONDecoder().decode(Card.self, from: data), card.id == cardID,
                      let key = keys[newCardsKeyID] {
                do {
                    try save(card: card, sync: sync, keyID: newCardsKeyID, key: key)
                } catch {
                    print("Could not encrypt card \(cardID): \(error)")
                }
                cards.append(card)
            }
        }
        return cards.sorted()
    }

    func save(card: Card, sync: Bool, keyID: UUID, key: SymmetricKey) throws {
        let encrypted = try VaultCrypto.seal(card, keyID: keyID, key: key)
        try store(try JSONEncoder().encode(encrypted), key: card.id, sync: sync)
    }

    // MARK: - Notes

    func getAllNotes(keys: [UUID: SymmetricKey]) -> [SecureNote] {
        items.allKeys().filter { $0.hasPrefix(SecureNote.idPrefix) }.compactMap { noteID in
            guard let data: Data = try? items.fetchItem(key: noteID),
                  let encrypted = try? JSONDecoder().decode(EncryptedCard.self, from: data),
                  let key = keys[encrypted.keyID] else {
                print("Skipping note \(noteID): no matching key")
                return nil
            }
            return try? VaultCrypto.open(encrypted, id: noteID, key: key)
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func save(note: SecureNote, sync: Bool, keyID: UUID, key: SymmetricKey) throws {
        let encrypted = try VaultCrypto.seal(note, keyID: keyID, key: key)
        try store(try JSONEncoder().encode(encrypted), key: note.id, sync: sync)
    }

    func delete(itemID: String) {
        do {
            try items.deleteItem(key: itemID)
        } catch {
            print("Error deleting item from keychain: \(error)")
        }
    }

    // MARK: - Sync

    /// Makes every stored item match the sync setting: one copy per item, either in iCloud or on this device only.
    func setSync(_ sync: Bool) {
        for key in items.allKeys() {
            do {
                if key == Self.legacyPasswordKey {
                    try move(String.self, key: key, toSync: sync)
                } else {
                    try move(Data.self, key: key, toSync: sync)
                }
            } catch {
                print("Error changing sync for key \(key): \(error)")
            }
        }
    }

    private func move<T: Codable>(_ type: T.Type, key: String, toSync sync: Bool) throws {
        let synced: T? = try? items.fetchItem(key: key, synchronize: true)
        let local: T? = try? items.fetchItem(key: key, synchronize: false)
        guard (sync ? local : synced) != nil else { return }
        // If both copies exist, the iCloud one is the newer: older versions wrote every edit there.
        guard let current = synced ?? local else { return }
        try store(current, key: key, sync: sync)
    }

    private func store<T: Encodable>(_ item: T, key: String, sync: Bool) throws {
        try items.saveItem(item: item, key: key, synchronize: sync, updateWhenExists: true)
        do {
            try items.deleteItem(key: key, synchronize: !sync)
        } catch KeychainError.itemNotFound {
        }
    }

    // MARK: - Reset

    func resetEverything() throws {
        biometricKeys.delete()
        failedAttempts.reset()
        try keychainManager.wipeKeychain()
    }
}
