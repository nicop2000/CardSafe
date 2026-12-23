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
        accessor = KeychainAccessor(keychainManager: manager, biometricKeys: BiometricKeyStore(service: "KeychainAccessorTests.biometric"))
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

        let cards = accessor.getAllCards(keys: [keyID: SymmetricKey(size: .bits256)], newCardsKeyID: keyID, sync: false)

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

    @Test("Plain cards from older versions are returned and encrypted in place")
    func plainCardIsMigrated() throws {
        try manager.genericItems.saveItem(item: try JSONEncoder().encode(Card.visa), key: Card.visa.id, synchronize: false)

        #expect(allCards() == [Card.visa])

        let stored: Data = try manager.genericItems.fetchItem(key: Card.visa.id)
        #expect((try? JSONDecoder().decode(Card.self, from: stored)) == nil)
        #expect(allCards() == [Card.visa])
    }

    @Test("Key records and unreadable entries are not listed as cards")
    func onlyCardsAreListed() throws {
        try accessor.save(record: try VaultCrypto.makeRecord(password: "secret", dataKey: key, iterations: 10), sync: false)
        try manager.genericItems.saveItem(item: Data("not json".utf8), key: "bad", synchronize: false)
        try manager.genericItems.saveItem(item: "HASH", key: KeychainAccessor.legacyPasswordKey, synchronize: false)

        #expect(allCards().isEmpty)
        #expect(manager.genericItems.allKeys().contains("bad"))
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

    @Test("setSync moves key records and the legacy hash along with the cards")
    func setSyncMovesEverything() throws {
        let record = try VaultCrypto.makeRecord(password: "secret", dataKey: key, iterations: 10)
        try accessor.save(record: record, sync: false)
        try accessor.save(card: Card.visa, sync: false, keyID: keyID, key: key)
        try manager.genericItems.saveItem(item: "HASH", key: KeychainAccessor.legacyPasswordKey, synchronize: false)

        accessor.setSync(true)

        for itemKey in manager.genericItems.allKeys() where itemKey != KeychainAccessor.legacyPasswordKey {
            #expect(copy(of: itemKey, synced: true) != nil)
            #expect(copy(of: itemKey, synced: false) == nil)
        }
        let localHash: String? = try? manager.genericItems.fetchItem(key: KeychainAccessor.legacyPasswordKey, synchronize: false)
        #expect(localHash == nil)
        #expect(accessor.legacyPasswordHash() == "HASH")
        #expect(accessor.vaultRecords() == [record])
    }

    // MARK: - Reset

    @Test("resetEverything wipes the keychain")
    func resetEverything() throws {
        try accessor.save(card: Card.visa, sync: false, keyID: keyID, key: key)

        try accessor.resetEverything()

        #expect(manager.genericItems.allKeys().isEmpty)
        #expect(!accessor.hasPassword)
    }

    private func allCards() -> [Card] {
        accessor.getAllCards(keys: [keyID: key], newCardsKeyID: keyID, sync: false)
    }

    private func copy(of key: String, synced: Bool) -> Data? {
        try? manager.genericItems.fetchItem(key: key, synchronize: synced)
    }
}
