import CryptoKit
import Foundation
import KeychainManager
import Testing
@testable import CardSafe

@Suite("KeychainAccessor", .serialized)
final class KeychainAccessorTests {
    private let manager = KeychainManager(serviceName: "KeychainAccessorTests", accessGroup: nil)
    private let accessor: KeychainAccessor
    private let keyID = UUID()
    private let key = SymmetricKey(size: .bits256)

    init() {
        try? manager.wipeKeychain()
        accessor = KeychainAccessor(keychainManager: manager, biometricKeys: BiometricKeyStore(service: "KeychainAccessorTests.biometric"),
                                   deviceKey: DeviceKeyStore(service: "KeychainAccessorTests.deviceKey"))
    }

    deinit {
        try? manager.wipeKeychain()
    }

    // MARK: - Cards

    @Test("A saved card is stored encrypted and read back with its key")
    func saveAndReadCard() throws {
        try accessor.save(card: Card.amex, sync: false, keyID: keyID, key: key)

        let stored: Data = try manager.genericItems.fetchItem(key: Card.amex.id)
        #expect((try? JSONDecoder().decode(Card.self, from: stored)) == nil)
        #expect(!String(decoding: stored, as: UTF8.self).contains(Card.amex.paymentInfo.cardNumber))
        #expect(allCards() == [Card.amex])
    }

    @Test("Cards cannot be read with another key")
    func wrongKeyReadsNothing() throws {
        try accessor.save(card: Card.amex, sync: false, keyID: keyID, key: key)

        let cards = accessor.getAllCards(keys: [keyID: SymmetricKey(size: .bits256)])

        #expect(cards.isEmpty)
        #expect(manager.genericItems.allKeys().contains(Card.amex.id))
    }

    @Test("A ciphertext moved to another card's slot is rejected")
    func swappedCiphertextIsRejected() throws {
        try accessor.save(card: Card.amex, sync: false, keyID: keyID, key: key)
        let stored: Data = try manager.genericItems.fetchItem(key: Card.amex.id)
        try manager.genericItems.saveItem(item: stored, key: Card.visa.id, synchronize: false)

        #expect(allCards() == [Card.amex])
    }

    @Test("A card stored without encryption is not read")
    func plainCardIsIgnored() throws {
        try manager.genericItems.saveItem(item: try JSONEncoder().encode(Card.visa), key: Card.visa.id, synchronize: false)

        #expect(allCards().isEmpty)
    }

    @Test("Key records and unreadable entries are not listed as cards")
    func onlyCardsAreListed() throws {
        try accessor.save(record: try VaultCrypto.makeRecord(password: "secret", secret: VaultSecret(), dataKey: key, iterations: 10), sync: false)
        try manager.genericItems.saveItem(item: Data("not json".utf8), key: "bad", synchronize: false)

        #expect(allCards().isEmpty)
        #expect(manager.genericItems.allKeys().contains("bad"))
    }

    @Test("Each kind of item is told from its key, and a key without a prefix is a card")
    func itemKinds() {
        let id = UUID()

        #expect(VaultItemKind(key: Card.visa.id) == .card)
        #expect(VaultItemKind(key: SecureNote.idPrefix + id.uuidString) == .note)
        #expect(VaultItemKind(key: "vaultKey." + id.uuidString) == .keyRecord)
        #expect(VaultItemKind(key: VaultItemKind.device.key(for: id)) == .device)
        #expect(VaultItemKind(key: VaultItemKind.revocation.key(for: id)) == .revocation)
    }

    @Test("Device records and revocations are not listed as cards or notes")
    func devicesAreNotCards() throws {
        let device = DeviceRecord(id: UUID(), name: "Phone", kind: .phone, publicKey: Data(), addedAt: .distantPast, lastSeenAt: .distantPast)
        try accessor.save(device: device, sync: false, keyID: keyID, key: key)
        try accessor.revoke(deviceID: UUID(), at: .distantPast, sync: false)

        #expect(allCards().isEmpty)
        #expect(accessor.getAllNotes(keys: [keyID: key]).isEmpty)
        #expect(accessor.deviceRecords(keys: [keyID: key]) == [device])
        #expect(accessor.isRevoked(deviceID: device.id) == false)
    }

    @Test("A device record moved to another device's slot is rejected")
    func swappedDeviceRecordIsRejected() throws {
        let device = DeviceRecord(id: UUID(), name: "Phone", kind: .phone, publicKey: Data(), addedAt: .distantPast, lastSeenAt: .distantPast)
        try accessor.save(device: device, sync: false, keyID: keyID, key: key)
        let stored: Data = try manager.genericItems.fetchItem(key: VaultItemKind.device.key(for: device.id))
        try manager.genericItems.saveItem(item: stored, key: VaultItemKind.device.key(for: UUID()), synchronize: false)

        #expect(accessor.deviceRecords(keys: [keyID: key]) == [device])
    }

    @Test("A revocation can be read without any key")
    func revocation() throws {
        let id = UUID()
        #expect(accessor.isRevoked(deviceID: id) == false)

        try accessor.revoke(deviceID: id, at: Date(timeIntervalSince1970: 5), sync: false)

        #expect(accessor.isRevoked(deviceID: id) == true)
        let stored: Data = try manager.genericItems.fetchItem(key: "revoked." + id.uuidString)
        #expect(try JSONDecoder().decode(DeviceRevocation.self, from: stored).deviceID == id)
    }

    @Test("Deleting a card removes every copy")
    func deleteRemovesAllCopies() throws {
        let data = try JSONEncoder().encode(Card.discover)
        try manager.genericItems.saveItem(item: data, key: Card.discover.id, synchronize: false)
        try manager.genericItems.saveItem(item: data, key: Card.discover.id, synchronize: true)

        accessor.delete(itemID: Card.discover.id)

        #expect(manager.genericItems.allKeys().isEmpty)
    }

    // MARK: - Sync

    @Test("Saving with sync off moves the card out of iCloud")
    func saveWithSyncOffRemovesSyncedCopy() throws {
        try accessor.save(card: Card.visa, sync: true, keyID: keyID, key: key)
        try accessor.save(card: Card.visa, sync: false, keyID: keyID, key: key)

        #expect(copy(of: Card.visa.id, synced: true) == nil)
        #expect(copy(of: Card.visa.id, synced: false) != nil)
    }

    @Test("An exclusion can be read while the device is locked, also one that was stored otherwise before, and stays so when sync changes")
    func exclusionIsReadableWhileLocked() throws {
        let id = UUID()
        let itemKey = VaultItemKind.revocation.key(for: id)
        try manager.genericItems.saveItem(item: Data(), key: itemKey, accessLevel: .whenUnlocked, synchronize: false)

        try accessor.revoke(deviceID: id, at: .distantPast, sync: false)
        #expect(manager.genericItems.accessLevelFor(key: itemKey) == .afterFirstUnlock)

        accessor.setSync(true)
        #expect(manager.genericItems.accessLevelFor(key: itemKey) == .afterFirstUnlock)
        #expect(accessor.isRevoked(deviceID: id) == true)
        #expect(manager.genericItems.allKeys() == [itemKey])
    }

    @Test("setSync merges leftover duplicates and keeps the iCloud version")
    func setSyncResolvesDuplicates() throws {
        let stale = Data("stale".utf8)
        let newer = Data("newer".utf8)
        try manager.genericItems.saveItem(item: stale, key: "card", synchronize: false)
        try manager.genericItems.saveItem(item: newer, key: "card", synchronize: true)

        accessor.setSync(false)

        #expect(copy(of: "card", synced: true) == nil)
        #expect(copy(of: "card", synced: false) == newer)
    }

    @Test("setSync moves key records along with the cards")
    func setSyncMovesEverything() throws {
        let record = try VaultCrypto.makeRecord(password: "secret", secret: VaultSecret(), dataKey: key, iterations: 10)
        try accessor.save(record: record, sync: false)
        try accessor.save(card: Card.visa, sync: false, keyID: keyID, key: key)

        accessor.setSync(true)

        for itemKey in manager.genericItems.allKeys() {
            #expect(copy(of: itemKey, synced: true) != nil)
            #expect(copy(of: itemKey, synced: false) == nil)
        }
        #expect(accessor.vaultRecords() == [record])
    }

    // MARK: - Reset

    @Test("resetEverything wipes the keychain")
    func resetEverything() throws {
        try accessor.save(card: Card.visa, sync: false, keyID: keyID, key: key)

        try accessor.resetEverything()

        #expect(manager.genericItems.allKeys().isEmpty)
        #expect(accessor.storedVault == .absent)
    }

    @Test("Many looks at once whether the keychain can be read all find that it can")
    func readabilityIsFoundByManyAtOnce() async {
        let answers = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<200 {
                group.addTask { KeychainAccessor.canStoreUnlockedItem() }
            }
            return await group.reduce(into: [Bool]()) { $0.append($1) }
        }

        #expect(!answers.contains(false))
    }

    private func allCards() -> [Card] {
        accessor.getAllCards(keys: [keyID: key])
    }

    private func copy(of key: String, synced: Bool) -> Data? {
        try? manager.genericItems.fetchItem(key: key, synchronize: synced)
    }
}
