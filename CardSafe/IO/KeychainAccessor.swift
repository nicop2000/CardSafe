import CryptoKit
import Foundation
import KeychainManager

/// What a keychain item holds, told from its key. Cards have no prefix because they were there first.
enum VaultItemKind: CaseIterable {
    case card
    case note
    case keyRecord
    case retiredKey
    case device
    case revocation
    case legacyPassword

    init(key: String) {
        self = key == KeychainAccessor.legacyPasswordKey
            ? .legacyPassword
            : Self.allCases.first { kind in kind.prefix.map(key.hasPrefix) ?? false } ?? .card
    }

    private var prefix: String? {
        switch self {
            case .card, .legacyPassword: nil
            case .note: SecureNote.idPrefix
            case .keyRecord: "vaultKey."
            case .retiredKey: "retiredKey."
            case .device: "device."
            case .revocation: "revoked."
        }
    }

    /// The keychain key of the key record, retired key, device record or revocation that belongs to `id`.
    func key(for id: UUID) -> String {
        (prefix ?? "") + id.uuidString
    }
}

/// Reads and writes the vault's keychain items: key records, retired keys, encrypted cards, notes
/// and device records, revocations and the legacy password hash.
class KeychainAccessor {
    static let legacyPasswordKey = "lockPassword"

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

    private func itemKeys(of kind: VaultItemKind) -> [String] {
        items.allKeys().filter { VaultItemKind(key: $0) == kind }
    }

    // MARK: - Key records

    /// A record that sits under another key's name is left out: a copy of a real record's id written
    /// under a made-up name would otherwise stand in for the real one.
    func vaultRecords() -> [VaultKeyRecord] {
        let records: [VaultKeyRecord] = itemKeys(of: .keyRecord).compactMap { key in
            guard let data = try? keyRecordData(itemKey: key) else { return nil }
            return record(from: data, itemKey: key)
        }
        return records.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    func keyRecordData(itemKey: String) throws -> Data {
        try items.fetchItem(key: itemKey)
    }

    private func record(from data: Data, itemKey: String) -> VaultKeyRecord? {
        guard let record = try? JSONDecoder().decode(VaultKeyRecord.self, from: data),
              VaultItemKind.keyRecord.key(for: record.id) == itemKey else {
            return nil
        }
        return record
    }

    /// Whether the key record is stored. Nil when the keychain could not be read, which says nothing either way.
    func hasRecord(id: UUID) -> Bool? {
        do {
            _ = try keyRecordData(itemKey: VaultItemKind.keyRecord.key(for: id))
            return true
        } catch KeychainError.itemNotFound {
            return false
        } catch {
            return nil
        }
    }

    enum StoredVault {
        case present
        case absent
        /// Items with a key record's name are there and could not be read. They may well be a vault.
        case unreadable
    }

    var storedVault: StoredVault {
        var unreadable = false
        for key in itemKeys(of: .keyRecord) {
            do {
                if record(from: try keyRecordData(itemKey: key), itemKey: key) != nil {
                    return .present
                }
            } catch KeychainError.itemNotFound {
            } catch {
                unreadable = true
            }
        }
        if legacyPasswordHash()?.isEmpty == false {
            return .present
        }
        return unreadable ? .unreadable : .absent
    }

    var hasPassword: Bool {
        storedVault != .absent
    }

    /// True when a key record lives in iCloud, which only happens while sync is turned on on some device.
    var hasSyncedRecords: Bool {
        itemKeys(of: .keyRecord).contains { key in
            let synced: Data? = try? items.fetchItem(key: key, synchronize: true)
            return synced != nil
        }
    }

    func save(record: VaultKeyRecord, sync: Bool) throws {
        try store(try JSONEncoder().encode(record), key: VaultItemKind.keyRecord.key(for: record.id), sync: sync)
    }

    /// The ids that key records are stored under, whether the records can be read or not.
    func keyRecordIDs() -> [UUID] {
        let prefix = VaultItemKind.keyRecord.key(for: UUID()).dropLast(UUID().uuidString.count)
        return itemKeys(of: .keyRecord).compactMap { UUID(uuidString: String($0.dropFirst(prefix.count))) }
    }

    func deleteRecord(id: UUID) {
        try? items.deleteItem(key: VaultItemKind.keyRecord.key(for: id))
    }

    // MARK: - Retired keys

    // Entries sealed with a replaced key are taken over for this long and no longer. Without an end,
    // whoever holds the replaced key could keep adding entries to the vault for good.
    // What a device saves that stays offline for longer than this is skipped, which is accepted.
    static let retiredKeyLifetime: TimeInterval = 30 * 24 * 3600

    func save(retired: RetiredKey, sync: Bool) throws {
        try store(try JSONEncoder().encode(retired), key: VaultItemKind.retiredKey.key(for: retired.keyID), sync: sync)
    }

    /// The replaced keys that the given keys lead to, each through the key that replaced it.
    /// Those whose time is over are left out, together with the keys only they lead to. Their items stay:
    /// a device whose clock runs ahead would otherwise take them away from every other device.
    func retiredKeys(under current: [UUID: SymmetricKey], now: Date) -> [UUID: SymmetricKey] {
        let stored: [RetiredKey] = itemKeys(of: .retiredKey).compactMap { key in
            guard let data: Data = try? items.fetchItem(key: key),
                  let retired = try? JSONDecoder().decode(RetiredKey.self, from: data),
                  VaultItemKind.retiredKey.key(for: retired.keyID) == key else {
                return nil
            }
            return retired
        }
        var usable: [UUID: SymmetricKey] = [:]
        var reached = Set(current.keys)
        var sealers = current.map { (id: $0.key, key: $0.value, isExpired: false) }
        while let sealer = sealers.popLast() {
            for retired in stored where retired.sealedBy == sealer.id && !reached.contains(retired.keyID) {
                guard let key = VaultCrypto.open(retired, with: sealer.key) else { continue }
                reached.insert(retired.keyID)
                let isExpired = sealer.isExpired || now.timeIntervalSince(retired.retiredAt) >= Self.retiredKeyLifetime
                if !isExpired {
                    usable[retired.keyID] = key
                }
                sealers.append((retired.keyID, key, isExpired))
            }
        }
        return usable
    }

    /// Moves every card, note and device record that is sealed with one of the `retired` keys to the given key.
    /// What cannot be read or written now stays as it is and is moved by a later call.
    func reseal(from retired: [UUID: SymmetricKey], to keyID: UUID, key: SymmetricKey, sync: Bool) {
        for itemID in items.allKeys() where [.card, .note, .device].contains(VaultItemKind(key: itemID)) {
            guard let data: Data = try? items.fetchItem(key: itemID),
                  let encrypted = try? JSONDecoder().decode(EncryptedCard.self, from: data),
                  let oldKey = retired[encrypted.keyID],
                  let moved = try? VaultCrypto.reseal(encrypted, id: itemID, from: oldKey, to: keyID, key: key) else {
                continue
            }
            do {
                try store(try JSONEncoder().encode(moved), key: itemID, sync: sync)
            } catch {
                print("Could not move item \(itemID) to the new key: \(error)")
            }
        }
    }

    func legacyPasswordHash() -> String? {
        try? items.fetchItem(key: Self.legacyPasswordKey)
    }

    func deleteLegacyPasswordHash() {
        try? items.deleteItem(key: Self.legacyPasswordKey)
    }

    // MARK: - Cards

    /// Cards stored by older versions are plain JSON. They are returned and encrypted on the way,
    /// so the migration also covers cards that arrive later from a device that has not updated yet.
    func getAllCards(keys: [UUID: SymmetricKey], newCardsKeyID: UUID, sync: Bool) -> [Card] {
        var cards: [Card] = []
        for cardID in itemKeys(of: .card) {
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
        itemKeys(of: .note).compactMap { noteID in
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

    // MARK: - Devices

    func deviceRecords(keys: [UUID: SymmetricKey]) -> [DeviceRecord] {
        itemKeys(of: .device).compactMap { itemID in
            guard let data: Data = try? items.fetchItem(key: itemID),
                  let encrypted = try? JSONDecoder().decode(EncryptedCard.self, from: data),
                  let key = keys[encrypted.keyID],
                  let record: DeviceRecord = try? VaultCrypto.open(encrypted, id: itemID, key: key),
                  VaultItemKind.device.key(for: record.id) == itemID else {
                return nil
            }
            return record
        }
    }

    func save(device: DeviceRecord, sync: Bool, keyID: UUID, key: SymmetricKey) throws {
        let itemID = VaultItemKind.device.key(for: device.id)
        let encrypted = try VaultCrypto.seal(device, id: itemID, keyID: keyID, key: key)
        try store(try JSONEncoder().encode(encrypted), key: itemID, sync: sync)
    }

    func deleteDevice(id: UUID) {
        try? items.deleteItem(key: VaultItemKind.device.key(for: id))
    }

    /// Revocations are not encrypted: the excluded device has to read its own while locked,
    /// and after a key rotation it no longer has a key that fits.
    func revoke(deviceID: UUID, at date: Date, sync: Bool) throws {
        let revocation = DeviceRevocation(deviceID: deviceID, revokedAt: date)
        try store(try JSONEncoder().encode(revocation), key: VaultItemKind.revocation.key(for: deviceID), sync: sync)
    }

    func isRevoked(deviceID: UUID) -> Bool {
        let stored: Data? = try? items.fetchItem(key: VaultItemKind.revocation.key(for: deviceID))
        return stored != nil
    }

    // MARK: - Sync

    /// Makes every stored item match the sync setting: one copy per item, either in iCloud or on this device only.
    func setSync(_ sync: Bool) {
        for key in items.allKeys() {
            do {
                if VaultItemKind(key: key) == .legacyPassword {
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

    func store<T: Encodable>(_ item: T, key: String, sync: Bool) throws {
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
