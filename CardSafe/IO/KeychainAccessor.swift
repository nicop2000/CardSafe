import CryptoKit
import Foundation
import KeychainManager

/// What a keychain item holds, told from its key. Cards are the ones without a prefix.
enum VaultItemKind: CaseIterable {
    case card
    case note
    case keyRecord
    case retiredKey
    case joinHandover
    case device
    case revocation
    case envelope
    case keptSheet

    init(key: String) {
        self = Self.allCases.first { kind in kind.prefix.map(key.hasPrefix) ?? false } ?? .card
    }

    private var prefix: String? {
        switch self {
            case .card: nil
            case .note: SecureNote.idPrefix
            case .keyRecord: "vaultKey."
            case .retiredKey: "retiredKey."
            case .joinHandover: "joinedKey."
            case .device: "device."
            case .revocation: "revoked."
            case .envelope: "envelope."
            case .keptSheet: "sheetKept."
        }
    }

    /// The keychain key of the key record, retired key, join handover, device record, revocation or envelope
    /// that belongs to `id`.
    func key(for id: UUID) -> String {
        (prefix ?? "") + id.uuidString
    }
}

/// Reads and writes the vault's keychain items: key records, retired keys, encrypted cards, notes,
/// device records, revocations and the envelopes that carry a new secret to a device.
class KeychainAccessor {
    private let keychainManager: KeychainManager
    let biometricKeys: BiometricKeyStore
    let failedAttempts: FailedAttemptStore
    let secret: VaultSecretStore
    let deviceKey: DeviceKeyStore
    /// Whether the keychain hands out items that need an unlocked device. A listing leaves them out while
    /// the device is locked, so an empty one means nothing then.
    private let isReadable: () -> Bool

    /// Stores that are not given lie under the name of the keychain manager, never under that of the app:
    /// a test that names only the manager and resets everything would otherwise delete the app's secret.
    init(keychainManager: KeychainManager = KeychainManager(serviceName: StorageName.app.base, accessGroup: nil),
         biometricKeys: BiometricKeyStore? = nil,
         failedAttempts: FailedAttemptStore? = nil,
         secret: VaultSecretStore? = nil,
         deviceKey: DeviceKeyStore? = nil,
         isReadable: @escaping () -> Bool = KeychainAccessor.canStoreUnlockedItem) {
        self.isReadable = isReadable
        self.keychainManager = keychainManager
        self.biometricKeys = biometricKeys ?? BiometricKeyStore(service: keychainManager.serviceName + ".biometric")
        self.failedAttempts = failedAttempts ?? FailedAttemptStore(service: keychainManager.serviceName + ".attempts")
        self.secret = secret ?? VaultSecretStore(service: keychainManager.serviceName + ".secret")
        self.deviceKey = deviceKey ?? DeviceKeyStore(service: keychainManager.serviceName + ".deviceKey")
    }

    /// An item of the class the vault's items have can only be stored while such items can be read.
    static func canStoreUnlockedItem() -> Bool {
        let probe = KeychainManager(serviceName: StorageName.app("probe"), accessGroup: nil).genericItems
        // An item of its own for each call: two calls at once on one item take it away from each other,
        // and the one that then fails would report a keychain that cannot be read.
        let key = "probe." + UUID().uuidString
        defer { try? probe.deleteItem(key: key, synchronize: false) }
        return (try? probe.saveItem(
            item: true, key: key, accessLevel: .whenUnlockedThisDeviceOnly, synchronize: false, updateWhenExists: true)) != nil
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
        /// Items with a key record's name are there and could not be read, or the device is locked and
        /// nothing can be said about what is there. It may well be a vault.
        case unreadable
    }

    var storedVault: StoredVault {
        // Before the listing: a device that is unlocked in between has then not been taken for an empty one.
        var unreadable = !isReadable()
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
        return unreadable ? .unreadable : .absent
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

    /// Moves every card, note and device record that is sealed with one of the `retired` keys to the given key,
    /// except the device records that are to be left behind.
    /// What cannot be read or written now stays as it is and is moved by a later call.
    func reseal(
        from retired: [UUID: SymmetricKey], to keyID: UUID, key: SymmetricKey, sync: Bool,
        leavingBehind isLeftBehind: (DeviceRecord) -> Bool = { _ in false }) {
        for itemID in items.allKeys() where [.card, .note, .device].contains(VaultItemKind(key: itemID)) {
            guard let data: Data = try? items.fetchItem(key: itemID),
                  let encrypted = try? JSONDecoder().decode(EncryptedCard.self, from: data),
                  let oldKey = retired[encrypted.keyID] else {
                continue
            }
            if VaultItemKind(key: itemID) == .device,
               let device: DeviceRecord = try? VaultCrypto.open(encrypted, id: itemID, key: oldKey), isLeftBehind(device) {
                continue
            }
            guard let moved = try? VaultCrypto.reseal(encrypted, id: itemID, from: oldKey, to: keyID, key: key) else { continue }
            do {
                try store(try JSONEncoder().encode(moved), key: itemID, sync: sync)
            } catch {
                print("Could not move item \(itemID) to the new key: \(error)")
            }
        }
    }

    // MARK: - Joined vaults

    /// The handover that leads the devices of a joined vault to the vault that took it over, stored under
    /// the key it leads away from. It has an item of its own because every device that joins the two vaults
    /// writes the same one, while a key record is also written when its password changes: kept in the record,
    /// the handover or the new password would be lost whenever two devices write at once.
    func save(joinHandover: Handover, sync: Bool) throws {
        try store(try JSONEncoder().encode(joinHandover), key: VaultItemKind.joinHandover.key(for: joinHandover.from), sync: sync)
    }

    /// Anyone who reaches the keychain can write one. Whether it holds is for its signature to say.
    func joinHandovers() -> [Handover] {
        itemKeys(of: .joinHandover).compactMap { key in
            guard let data: Data = try? items.fetchItem(key: key),
                  let handover = try? JSONDecoder().decode(Handover.self, from: data),
                  handover.kind == .join, VaultItemKind.joinHandover.key(for: handover.from) == key else {
                return nil
            }
            return handover
        }
    }

    // MARK: - Cards

    func getAllCards(keys: [UUID: SymmetricKey]) -> [Card] {
        var cards: [Card] = []
        for cardID in itemKeys(of: .card) {
            guard let data: Data = try? items.fetchItem(key: cardID) else { continue }
            guard let encrypted = try? JSONDecoder().decode(EncryptedCard.self, from: data),
                  let key = keys[encrypted.keyID],
                  let card: Card = try? VaultCrypto.open(encrypted, id: cardID, key: key) else {
                continue
            }
            cards.append(card)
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

    /// Nil when that could not be read. A note that an earlier version of the app stored is not readable
    /// while the device is locked.
    func isRevoked(deviceID: UUID) -> Bool? {
        do {
            let _: Data = try items.fetchItem(key: VaultItemKind.revocation.key(for: deviceID))
            return true
        } catch KeychainError.itemNotFound {
            return false
        } catch {
            return nil
        }
    }

    // MARK: - Envelopes

    func save(envelope: SecretEnvelope, sync: Bool) throws {
        try store(try JSONEncoder().encode(envelope), key: VaultItemKind.envelope.key(for: envelope.deviceID), sync: sync)
    }

    /// Nil as well when the item holds an envelope made out to another device.
    func envelope(for deviceID: UUID) -> SecretEnvelope? {
        guard let data: Data = try? items.fetchItem(key: VaultItemKind.envelope.key(for: deviceID)),
              let envelope = try? JSONDecoder().decode(SecretEnvelope.self, from: data), envelope.deviceID == deviceID else {
            return nil
        }
        return envelope
    }

    /// The keychain keys of the envelopes, whatever they hold.
    func envelopeKeys() -> [String] {
        itemKeys(of: .envelope)
    }

    /// The data key the envelope stored under the given keychain key says it belongs to.
    func keyID(ofEnvelope key: String) -> UUID? {
        guard let data: Data = try? items.fetchItem(key: key) else { return nil }
        return (try? JSONDecoder().decode(SecretEnvelope.self, from: data))?.keyID
    }

    func deleteEnvelope(key: String) {
        try? items.deleteItem(key: key)
    }

    // MARK: - Recovery sheet

    private func keptSheetKey(secretID: Data) -> String {
        "sheetKept." + secretID.map { String(format: "%02x", $0) }.joined()
    }

    /// Tells the other devices that the recovery sheet of this secret exists. The item holds nothing but
    /// the secret's id, which every key record shows as well. Anyone who reaches the keychain can write it,
    /// so it is read for one thing only: whether to remind of a sheet for a secret that replaced another.
    /// The sheet that a new vault requires on the device that made it is not lifted by it.
    func markSheetKept(secretID: Data, sync: Bool) throws {
        try store(secretID, key: keptSheetKey(secretID: secretID), sync: sync)
    }

    func isSheetKept(secretID: Data) -> Bool {
        let stored: Data? = try? items.fetchItem(key: keptSheetKey(secretID: secretID))
        return stored == secretID
    }

    /// Removes the marks of every other secret.
    func forgetKeptSheets(except secretIDs: [Data]) {
        let kept = secretIDs.map(keptSheetKey)
        for key in itemKeys(of: .keptSheet) where !kept.contains(key) {
            try? items.deleteItem(key: key)
        }
    }

    // MARK: - Sync

    /// Makes every stored item match the sync setting: one copy per item, either in iCloud or on this device only.
    func setSync(_ sync: Bool) {
        for key in items.allKeys() {
            do {
                try move(key: key, toSync: sync)
            } catch {
                print("Error changing sync for key \(key): \(error)")
            }
        }
    }

    private func move(key: String, toSync sync: Bool) throws {
        let synced: Data? = try? items.fetchItem(key: key, synchronize: true)
        let local: Data? = try? items.fetchItem(key: key, synchronize: false)
        guard (sync ? local : synced) != nil else { return }
        guard let current = synced ?? local else { return }
        try store(current, key: key, sync: sync)
    }

    func store<T: Encodable>(_ item: T, key: String, sync: Bool) throws {
        // The watch is answered while the device is locked, and an exclusion has to be seen then.
        // The note holds a device's id and a date, neither of which is secret.
        let accessLevel: KeychainItemAccessLevel = VaultItemKind(key: key) == .revocation ? .afterFirstUnlock : .whenUnlocked
        try items.saveItem(item: item, key: key, accessLevel: accessLevel, synchronize: sync, updateWhenExists: true)
        do {
            try items.deleteItem(key: key, synchronize: !sync)
        } catch KeychainError.itemNotFound {
        }
    }

    // MARK: - Reset

    func resetEverything() throws {
        biometricKeys.delete()
        failedAttempts.reset()
        secret.delete()
        deviceKey.delete()
        try keychainManager.wipeKeychain()
    }
}
