import CryptoKit
import Foundation
import KeychainManager
import Testing
@testable import CardSafe

/// Lets a test watch what the vault writes, and stop it where a crash would.
private final class ObservedStorage: KeychainAccessor {
    var failsStoring: (String) -> Bool = { _ in false }
    var afterStore: (String) -> Void = { _ in }
    var keepsKeyRecords = false
    var cannotRead: (String) -> Bool = { _ in false }
    /// Runs once, right after the vault has next read the key records: the place where another device's
    /// writes land while this one is busy stretching a password.
    var afterNextRead: (() -> Void)?

    override func keyRecordData(itemKey: String) throws -> Data {
        if cannotRead(itemKey) {
            throw KeychainError.io
        }
        return try super.keyRecordData(itemKey: itemKey)
    }

    override func vaultRecords() -> [VaultKeyRecord] {
        let records = super.vaultRecords()
        if let afterNextRead {
            self.afterNextRead = nil
            afterNextRead()
        }
        return records
    }

    override func store<T: Encodable>(_ item: T, key: String, sync: Bool) throws {
        if failsStoring(key) {
            throw KeychainError.io
        }
        try super.store(item, key: key, sync: sync)
        afterStore(key)
    }

    override func deleteRecord(id: UUID) {
        if !keepsKeyRecords {
            super.deleteRecord(id: id)
        }
    }

    /// From here on nothing reaches the keychain, as if the app had been killed.
    func stop() {
        failsStoring = { _ in true }
        keepsKeyRecords = true
    }

    func resume() {
        failsStoring = { _ in false }
        keepsKeyRecords = false
    }
}

/// Whoever holds an excluded device. They have the password, the data key and the secret from before the
/// replacement, they read, copy, write and delete every keychain item whenever they like, before the exclusion
/// as well as after it, and they work out whatever follows from all of that.
/// The devices in these tests share one place for their secrets, so a device that stayed behind has the new
/// secret as if its envelope had reached it. `SecretRotationTests` gives every device its own.
private final class Holder {
    typealias Copy = [String: Data]

    let manager: KeychainManager
    let password: String
    /// The device they hold was shown the vault's secret like every other. The new one never reaches it,
    /// but what keeps the devices to the new key must not rest on that: a test may hand it to them.
    var secret: VaultSecret
    /// A secret of their own, for records that are to make a device ask its envelope.
    let ownSecret = VaultSecret()
    let keyID: UUID
    let key: SymmetricKey
    /// The keys they made themselves.
    private(set) var ownKeys: [UUID: SymmetricKey] = [:]

    init(manager: KeychainManager, password: String, secret: VaultSecret, keyID: UUID, key: SymmetricKey) {
        self.manager = manager
        self.password = password
        self.secret = secret
        self.keyID = keyID
        self.key = key
    }

    /// An id for a record of their own that sorts before or after a genuine one.
    static func id(sortingBefore other: UUID, _ isBefore: Bool) -> UUID {
        let made = UUID(uuidString: (isBefore ? "00000000" : "FFFFFFFF") + UUID().uuidString.dropFirst(8))!
        precondition((made.uuidString < other.uuidString) == isBefore)
        return made
    }

    /// True when one of the keys they have opens the stored item, whatever key the item says it is sealed with.
    func canRead(itemID: String) -> Bool {
        guard let data: Data = try? manager.genericItems.fetchItem(key: itemID),
              let encrypted = try? JSONDecoder().decode(EncryptedCard.self, from: data) else {
            return false
        }
        return ([key] + ownKeys.values).contains { candidate in
            (try? AES.GCM.open(try AES.GCM.SealedBox(combined: encrypted.sealed), using: candidate, authenticating: Data(itemID.utf8))) != nil
        }
    }

    func copyOfEverything() -> Copy {
        var copy: Copy = [:]
        for itemKey in manager.genericItems.allKeys() {
            copy[itemKey] = try? manager.genericItems.fetchItem(key: itemKey)
        }
        return copy
    }

    func put(_ copy: Copy) throws {
        for (itemKey, data) in copy {
            try manager.genericItems.saveItem(item: data, key: itemKey, synchronize: false)
        }
    }

    func replaceEverything(with copy: Copy) throws {
        for itemKey in manager.genericItems.allKeys() {
            try manager.genericItems.deleteItem(key: itemKey)
        }
        try put(copy)
    }

    func delete(recordOf id: UUID) throws {
        try manager.genericItems.deleteItem(key: "vaultKey." + id.uuidString)
    }

    /// Key records as they are stored, without asking whether anything about them holds.
    var records: [VaultKeyRecord] {
        copyOfEverything().filter { $0.key.hasPrefix("vaultKey.") }.values
            .compactMap { try? JSONDecoder().decode(VaultKeyRecord.self, from: $0) }
    }

    func write(_ record: VaultKeyRecord) throws {
        try put(["vaultKey." + record.id.uuidString: try JSONEncoder().encode(record)])
    }

    /// The handover away from their own key. It is as good as a genuine one: they hold what signs it.
    func handover(to id: UUID, _ newKey: SymmetricKey) throws -> Handover {
        try VaultCrypto.makeHandover(from: keyID, key: key, to: id, key: newKey)
    }

    /// Every handover away from a key they do not hold that their material allows for: signed with each key
    /// they have, with whatever the stored handovers give away used as a key, and with stored signatures reused.
    func handovers(from other: UUID, to id: UUID, _ newKey: SymmetricKey) throws -> [Handover] {
        let stored = records.flatMap { $0.handovers ?? [] }
        let exposed = stored.flatMap { [$0.successor, $0.signature, Data($0.signature.prefix(32))] }
        let signers = [key, newKey] + exposed.map { SymmetricKey(data: $0) }
        var forged = try signers.map { try VaultCrypto.makeHandover(from: other, key: $0, to: id, key: newKey) }
        for handover in stored {
            forged.append(Handover(from: other, to: id, successor: VaultCrypto.publicKey(for: newKey), signature: handover.signature))
            forged.append(Handover(from: other, to: id, successor: handover.successor, signature: handover.signature))
        }
        return forged
    }

    /// A vault of their own under the password they know, made out to have taken over from the given keys.
    func plantVault(
        id: UUID = UUID(), key: SymmetricKey = SymmetricKey(size: .bits256), underTheirOwnSecret: Bool = false,
        replacing replaced: [UUID], handovers: (UUID, SymmetricKey) throws -> [Handover]) throws -> (id: UUID, key: SymmetricKey) {
        let stored = records.flatMap { $0.handovers ?? [] }
        ownKeys[id] = key
        try write(try VaultCrypto.makeRecord(
            id: id, password: password, secret: underTheirOwnSecret ? ownSecret : secret, dataKey: key, iterations: 10,
            replaces: replaced, handovers: stored + (try handovers(id, key))))
        return (id, key)
    }

    /// Their own secret, sealed to a device as if it were the one the record under `keyID` was wrapped with.
    /// Sealing takes nothing but the device's public key, which stood in a record they could read.
    func plantEnvelope(for device: DeviceRecord, keyID: UUID) throws {
        let envelope = try DeviceKey.seal(ownSecret, for: device.id, publicKey: device.publicKey, keyID: keyID)
        try put(["envelope." + device.id.uuidString: try JSONEncoder().encode(envelope)])
    }

    func deleteEnvelopes() throws {
        for itemKey in manager.genericItems.allKeys() where itemKey.hasPrefix("envelope.") {
            try manager.genericItems.deleteItem(key: itemKey)
        }
    }

    /// One more record under the password they know, holding a key of their own. Before the exclusion
    /// nothing sets it apart from the record of a device that set up the vault separately.
    func plantKey(id: UUID, key: SymmetricKey = SymmetricKey(size: .bits256)) throws -> DataKey {
        ownKeys[id] = key
        try write(try VaultCrypto.makeRecord(id: id, password: password, secret: secret, dataKey: key, iterations: 10))
        return DataKey(id: id, key: key)
    }

    /// Takes handovers out of every stored record. Nothing in a record protects them.
    func removeHandovers(where isRemoved: (Handover) -> Bool = { _ in true }) throws {
        for var record in records {
            record.handovers?.removeAll(where: isRemoved)
            try write(record)
        }
    }
}

/// What somebody can do who holds an excluded device and reaches every item in the keychain,
/// and what a device experiences that was behind on sync.
@Suite("Replacing the key", .serialized)
@MainActor
final class KeyReplacementTests {
    enum CrashPoint: CaseIterable {
        case whileRetiringKeys
        case beforeTheNewRecord
        case afterTheNewRecord
        case whileMovingEntries
    }

    private let manager = KeychainManager(serviceName: "KeyReplacementTests", accessGroup: nil)
    private let storage: ObservedStorage
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    /// Runs once, the next time a vault stretches a password for a record it is about to write.
    private var whileStretching: (() async -> Void)?
    private let day: TimeInterval = 24 * 3600
    /// For a device that set up a vault of its own and so holds another secret than the rest.
    private let tabletSecrets = VaultSecretStore(service: "KeyReplacementTests.secret.tablet")
    private let tabletKeys = DeviceKeyStore(service: "KeyReplacementTests.deviceKey.tablet")

    init() {
        try? manager.wipeKeychain()
        storage = ObservedStorage(
            keychainManager: manager, biometricKeys: BiometricKeyStore(service: "KeyReplacementTests.biometric"),
            failedAttempts: FailedAttemptStore(service: "KeyReplacementTests.attempts"),
            secret: VaultSecretStore(service: "KeyReplacementTests.secret"),
            deviceKey: DeviceKeyStore(service: "KeyReplacementTests.deviceKey"))
        storage.failedAttempts.reset()
        storage.secret.delete()
        storage.deviceKey.delete()
        tabletSecrets.delete()
        tabletKeys.delete()
    }

    deinit {
        try? manager.wipeKeychain()
        storage.failedAttempts.reset()
        storage.secret.delete()
        storage.deviceKey.delete()
        tabletSecrets.delete()
        tabletKeys.delete()
    }

    /// The secret of the vault the devices in a test share.
    private var secret: VaultSecret {
        let stored = storage.secret.all()
        let named = storage.vaultRecords().map(\.secretID)
        return stored.first { named.contains($0.id) } ?? stored.first!
    }

    private func makeDefaults() -> UserDefaults {
        let name = "KeyReplacementTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func makeVault(
        _ name: String, defaults: UserDefaults? = nil, storage: KeychainAccessor? = nil,
        biometricKey: (() async -> DataKey?)? = nil) -> Vault {
        Vault(storage: storage ?? self.storage, iterations: 10, syncEnabled: { false }, defaults: defaults ?? makeDefaults(),
              device: { DeviceDescription(name: name, kind: .phone) }, now: { [unowned self] in clock },
              promptForBiometricKey: { _, _ in await biometricKey?() },
              stretch: { [unowned self] password, iterations in
                  if let interruption = whileStretching {
                      whileStretching = nil
                      await interruption()
                  }
                  return VaultCrypto.stretch(password, iterations: iterations)
              })
    }

    /// A phone that created the vault with a card and a note in it, and the key it uses.
    private func makePhone(defaults: UserDefaults? = nil) async throws -> (phone: Vault, keyID: UUID, key: SymmetricKey) {
        let phone = makeVault("Phone", defaults: defaults)
        _ = await phone.createPassword("secret-12")
        try phone.save(Card.visa)
        try phone.save(note)
        let record = try #require(storage.vaultRecords().first)
        return (phone, record.id, try #require(VaultCrypto.unwrap(record, password: "secret-12", secret: secret)))
    }

    private func joined(_ name: String, defaults: UserDefaults? = nil) async -> Vault {
        let vault = makeVault(name, defaults: defaults)
        _ = await vault.unlock(password: "secret-12")
        return vault
    }

    private var note: SecureNote {
        SecureNote(id: "note.1", title: "Wallet", category: .recoveryKey, content: "apfel birne", updatedAt: Date(timeIntervalSince1970: 1_000))
    }

    private func holder(_ keyID: UUID, _ key: SymmetricKey) -> Holder {
        Holder(manager: manager, password: "secret-12", secret: secret, keyID: keyID, key: key)
    }

    private func itemKeys(_ prefix: String) -> [String] {
        manager.genericItems.allKeys().filter { $0.hasPrefix(prefix) }
    }

    private func cards(readableWith keyID: UUID, _ key: SymmetricKey) -> [Card] {
        // A separate accessor, so reading as the attacker does not go through the vault under test.
        KeychainAccessor(keychainManager: manager).getAllCards(keys: [keyID: key])
    }

    // MARK: - Bringing old items back

    @Test("Putting back copies of every key item does not make the new password open the old key")
    func rollbackToTheReplacedKey() async throws {
        var copies: [(key: String, data: Data)] = []
        storage.afterStore = { [manager] key in
            guard key.hasPrefix("vaultKey.") || key.hasPrefix("retiredKey."), let data: Data = try? manager.genericItems.fetchItem(key: key) else { return }
            copies.append((key, data))
        }
        let defaults = makeDefaults()
        let (phone, oldID, oldKey) = try await makePhone(defaults: defaults)
        let tablet = await joined("Tablet")
        #expect(await phone.exclude(deviceID: tablet.thisDeviceID, .unknown(newPassword: "secret-34")) == .excluded)
        let newID = try #require(storage.vaultRecords().first?.id)
        #expect(newID != oldID)

        for copy in copies where copy.key.hasPrefix("vaultKey.") {
            let record = try JSONDecoder().decode(VaultKeyRecord.self, from: copy.data)
            let opened = VaultCrypto.unwrap(record, password: "secret-34", secret: secret)
            #expect(opened == nil || record.id == newID, "No record that the new password opens may hold a replaced key")
        }

        storage.afterStore = { _ in }
        try manager.genericItems.deleteItem(key: "vaultKey." + newID.uuidString)
        for copy in copies where copy.key != "vaultKey." + newID.uuidString {
            try manager.genericItems.saveItem(item: copy.data, key: copy.key, synchronize: false)
        }

        let relaunched = makeVault("Phone", defaults: defaults)
        #expect(await relaunched.unlock(password: "secret-34") == false)
        #expect(await relaunched.unlock(password: "secret-12") == false, "The old password must not bring the replaced key back")
        #expect(relaunched.state == .locked)
        #expect(relaunched.passwordChangedElsewhere)
        #expect(throws: VaultError.self) { try relaunched.save(Card.amex) }
        #expect(await makeVault("Laptop").unlock(password: "secret-34") == false)
        #expect(cards(readableWith: oldID, oldKey).isEmpty)
    }

    @Test("A vault that somebody put in place of the known one is not opened until the user accepts it")
    func differentVaultIsRefused() async throws {
        let defaults = makeDefaults()
        let (phone, keyID, _) = try await makePhone(defaults: defaults)
        phone.lock()
        try manager.genericItems.deleteItem(key: "vaultKey." + keyID.uuidString)
        let planted = SymmetricKey(size: .bits256)
        try storage.save(record: try VaultCrypto.makeRecord(password: "secret-12", secret: secret, dataKey: planted, iterations: 10), sync: false)

        #expect(await phone.unlock(password: "secret-12") == false)
        #expect(phone.state == .locked)
        #expect(phone.foundDifferentVault)
        #expect(phone.passwordChangedElsewhere == false)
        #expect(throws: VaultError.self) { try phone.save(Card.amex) }
        #expect(phone.attemptsBeforeWait == FailedAttempts.freeAttempts, "The password fits the vault found here, so it is not a wrong one")
        #expect(await phone.unlock(password: "secret-99") == false)
        #expect(phone.foundDifferentVault == false, "The last password fits nothing here, so it is a wrong one")
        #expect(phone.attemptsBeforeWait == FailedAttempts.freeAttempts - 1)
        let relaunched = makeVault("Phone", defaults: defaults)
        #expect(await relaunched.unlock(password: "secret-12") == false)

        relaunched.acceptDifferentVault()
        #expect(relaunched.foundDifferentVault == false)
        #expect(await relaunched.unlock(password: "secret-12"))
    }

    @Test("A device that missed several replacements still opens the vault with the newest password")
    func pinFollowsReplacements() async throws {
        let (phone, _, _) = try await makePhone()
        let macDefaults = makeDefaults()
        let mac = await joined("Mac", defaults: macDefaults)
        mac.lock()

        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-56")) == .excluded)
        #expect(await phone.changePassword(to: "secret-78"))

        let relaunched = makeVault("Mac", defaults: macDefaults)
        #expect(await relaunched.unlock(password: "secret-78"))
        #expect(relaunched.foundDifferentVault == false)
        #expect(relaunched.cards() == [Card.visa])
    }

    // MARK: - Devices behind on sync

    @Test("An entry saved with the replaced key after the replacement is taken over at the next open and on reload")
    func lateEntryIsRecovered() async throws {
        let (phone, oldID, oldKey) = try await makePhone()
        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)

        try storage.save(card: Card.amex, sync: false, keyID: oldID, key: oldKey)
        phone.lock()
        #expect(await phone.unlock(password: "secret-34"))
        #expect(Set(phone.cards()) == [Card.visa, Card.amex])
        #expect(cards(readableWith: oldID, oldKey).isEmpty)

        try storage.save(card: Card.discover, sync: false, keyID: oldID, key: oldKey)
        phone.moveEntriesToWriteKey()
        #expect(Set(phone.cards()) == [Card.visa, Card.amex, Card.discover])
        #expect(cards(readableWith: oldID, oldKey).isEmpty)
    }

    @Test("A replaced key is accepted for thirty days and no longer")
    func retiredKeyExpires() async throws {
        let (phone, oldID, oldKey) = try await makePhone()
        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        #expect(itemKeys("retiredKey.") == ["retiredKey." + oldID.uuidString])

        clock += 29 * day
        try storage.save(card: Card.amex, sync: false, keyID: oldID, key: oldKey)
        phone.lock()
        #expect(await phone.unlock(password: "secret-34"))
        #expect(Set(phone.cards()) == [Card.visa, Card.amex])

        clock += 2 * day
        try storage.save(card: Card.discover, sync: false, keyID: oldID, key: oldKey)
        phone.lock()
        #expect(await phone.unlock(password: "secret-34"))
        #expect(Set(phone.cards()) == [Card.visa, Card.amex])
        #expect(cards(readableWith: oldID, oldKey) == [Card.discover])
    }

    @Test("A device whose clock runs ahead does not take the replaced key away from the others")
    func clockAheadKeepsTheRetiredKey() async throws {
        let (phone, oldID, oldKey) = try await makePhone()
        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        try storage.save(card: Card.amex, sync: false, keyID: oldID, key: oldKey)

        clock += 31 * day
        let ahead = makeVault("Mac")
        #expect(await ahead.unlock(password: "secret-34"))
        #expect(ahead.cards() == [Card.visa])

        clock -= 31 * day
        phone.lock()
        #expect(await phone.unlock(password: "secret-34"))
        #expect(Set(phone.cards()) == [Card.visa, Card.amex])
    }

    @Test("A retired key whose date was moved forward is not accepted")
    func retirementDateCannotBeChanged() async throws {
        let (phone, oldID, oldKey) = try await makePhone()
        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        let itemKey = "retiredKey." + oldID.uuidString
        let stored: Data = try manager.genericItems.fetchItem(key: itemKey)
        let retired = try JSONDecoder().decode(RetiredKey.self, from: stored)
        clock += 31 * day
        let forged = RetiredKey(keyID: retired.keyID, sealedBy: retired.sealedBy, retiredAt: clock, wrappedKey: retired.wrappedKey)
        try manager.genericItems.saveItem(item: try JSONEncoder().encode(forged), key: itemKey, synchronize: false)
        try storage.save(card: Card.amex, sync: false, keyID: oldID, key: oldKey)

        phone.lock()
        #expect(await phone.unlock(password: "secret-34"))
        #expect(phone.cards() == [Card.visa])
    }

    @Test("An entry that could not be moved stays readable and is moved by the next open")
    func failedMoveKeepsTheKey() async throws {
        let (phone, oldID, oldKey) = try await makePhone()
        storage.failsStoring = { $0 == Card.visa.id }

        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        #expect(phone.cards() == [Card.visa])
        #expect(cards(readableWith: oldID, oldKey) == [Card.visa])

        storage.resume()
        phone.lock()
        #expect(await phone.unlock(password: "secret-34"))
        #expect(phone.cards() == [Card.visa])
        #expect(cards(readableWith: oldID, oldKey).isEmpty)
    }

    // MARK: - Stopping halfway

    @Test("Wherever replacing the key stops, the next unlock ends with one key and every entry", arguments: CrashPoint.allCases)
    func interruptedReplacement(at point: CrashPoint) async throws {
        let defaults = makeDefaults()
        let (phone, oldID, oldKey) = try await makePhone(defaults: defaults)
        let macDefaults = makeDefaults()
        let mac = await joined("Mac", defaults: macDefaults)
        mac.lock()
        switch point {
            case .whileRetiringKeys: storage.failsStoring = { $0.hasPrefix("retiredKey.") }
            case .beforeTheNewRecord: storage.failsStoring = { $0.hasPrefix("vaultKey.") }
            case .afterTheNewRecord: storage.afterStore = { [storage] key in if key.hasPrefix("vaultKey.") { storage.stop() } }
            case .whileMovingEntries: storage.failsStoring = { $0 == Card.visa.id || $0.hasPrefix("revoked.") }
        }

        let result = await phone.exclude(deviceID: mac.thisDeviceID, .unknown(newPassword: "secret-34"))
        storage.afterStore = { _ in }
        storage.resume()

        let passwordWasReplaced = point == .afterTheNewRecord || point == .whileMovingEntries
        #expect(result == (passwordWasReplaced ? .passwordReplacedOnly : .nothingChanged))
        let password = passwordWasReplaced ? "secret-34" : "secret-12"
        let stale = passwordWasReplaced ? "secret-12" : "secret-34"
        for device in [makeVault("Mac", defaults: macDefaults), makeVault("Phone", defaults: defaults)] {
            #expect(await device.unlock(password: stale) == false)
            #expect(device.state == .locked)
            #expect(throws: VaultError.self) { try device.save(Card.amex) }
            #expect(await device.unlock(password: password))
            #expect(device.cards() == [Card.visa])
            #expect(device.notes() == [note])
            #expect(storage.vaultRecords().count == 1)
            try device.save(Card.discover)
            #expect(Set(cards(readableWith: oldID, oldKey)) == (passwordWasReplaced ? [] : [Card.visa, Card.discover]))
            device.delete(itemID: Card.discover.id)
        }
    }

    @Test("While the old record is not yet gone, the old password is refused and an open device is locked")
    func oldPasswordInTheGap() async throws {
        let (phone, _, _) = try await makePhone()
        let mac = await joined("Mac")
        let tablet = await joined("Tablet")
        tablet.lock()
        storage.keepsKeyRecords = true

        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        #expect(storage.vaultRecords().count == 2)

        #expect(throws: VaultError.self) { try mac.save(Card.amex) }
        #expect(mac.state == .locked)
        #expect(mac.passwordChangedElsewhere)

        #expect(await tablet.unlock(password: "secret-12") == false)
        #expect(tablet.state == .locked)
        #expect(tablet.passwordChangedElsewhere)
        #expect(throws: VaultError.self) { try tablet.save(Card.amex) }

        storage.resume()
        #expect(await tablet.unlock(password: "secret-34"))
        #expect(storage.vaultRecords().count == 1)
        #expect(tablet.cards() == [Card.visa])
    }

    // MARK: - Forged records

    @Test("Whoever holds the replaced key cannot lead a device that has seen the replacement to a vault of their own")
    func holderCannotContinuePastTheNewKey() async throws {
        let (phone, oldID, oldKey) = try await makePhone()
        let holder = holder(oldID, oldKey)
        let macDefaults = makeDefaults()
        let mac = await joined("Mac", defaults: macDefaults)
        mac.lock()
        let tabletDefaults = makeDefaults()
        let tablet = await joined("Tablet", defaults: tabletDefaults)
        let before = holder.copyOfEverything()

        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        let newID = try #require(storage.vaultRecords().first?.id)
        holder.secret = secret
        // The tablet learns of it while open and never hears the new password, the Mac opens the new vault once.
        tablet.checkAccess()
        #expect(tablet.passwordChangedElsewhere)
        #expect(await makeVault("Mac", defaults: macDefaults).unlock(password: "secret-34"))

        try holder.put(before.filter { $0.key.hasPrefix("vaultKey.") })
        let planted = try holder.plantVault(replacing: [oldID, newID]) { id, key in
            try holder.handovers(from: newID, to: id, key) + [try holder.handover(to: id, key)]
        }

        phone.checkAccess()
        #expect(phone.state == .unlocked)
        try phone.save(Card.amex)
        #expect(cards(readableWith: oldID, oldKey).isEmpty)
        #expect(cards(readableWith: planted.id, planted.key).isEmpty)
        phone.lock()
        for defaults in [macDefaults, tabletDefaults] {
            let device = makeVault("Relaunched", defaults: defaults)
            #expect(await device.unlock(password: "secret-12") == false)
            #expect(device.state == .locked)
            #expect(device.passwordChangedElsewhere == false)
            #expect(device.foundDifferentVault)
            #expect(throws: VaultError.self) { try device.save(Card.discover) }
            #expect(await device.unlock(password: "secret-34"))
            #expect(Set(device.cards()) == [Card.visa, Card.amex])
            #expect(storage.vaultRecords().contains { $0.id == newID })
            try device.save(Card.discover)
            #expect(cards(readableWith: oldID, oldKey).isEmpty)
            #expect(cards(readableWith: planted.id, planted.key).isEmpty)
            device.delete(itemID: Card.discover.id)
        }

        try holder.delete(recordOf: newID)
        for defaults in [macDefaults, tabletDefaults] {
            let device = makeVault("Relaunched", defaults: defaults)
            #expect(await device.unlock(password: "secret-12") == false)
            #expect(await device.unlock(password: "secret-34") == false)
            #expect(throws: VaultError.self) { try device.save(Card.discover) }
        }
    }

    @Test("Two keys that both claim to have taken over are not chosen between without the user", arguments: [false, true])
    func twoSuccessorsAtFirstSight(oldRecordIsPutBack: Bool) async throws {
        let (phone, oldID, oldKey) = try await makePhone()
        let holder = holder(oldID, oldKey)
        let macDefaults = makeDefaults()
        let mac = await joined("Mac", defaults: macDefaults)
        mac.lock()
        let before = holder.copyOfEverything()
        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)

        holder.secret = secret
        if oldRecordIsPutBack {
            try holder.put(before.filter { $0.key.hasPrefix("vaultKey.") })
        }
        let planted = try holder.plantVault(replacing: [oldID]) { id, key in [try holder.handover(to: id, key)] }

        let relaunched = makeVault("Mac", defaults: macDefaults)
        for password in ["secret-12", "secret-34"] {
            #expect(await relaunched.unlock(password: password) == false)
            #expect(relaunched.state == .locked)
            #expect(relaunched.foundDifferentVault)
        }
        // Taking the genuine handover away afterwards does not turn the other into the only one.
        try holder.removeHandovers { $0.to != planted.id }
        let again = makeVault("Mac", defaults: macDefaults)
        #expect(await again.unlock(password: "secret-12") == false)
        #expect(again.foundDifferentVault)
        #expect(throws: VaultError.self) { try again.save(Card.amex) }

        again.acceptDifferentVault()
        #expect(await again.unlock(password: "secret-34"))
        #expect(again.cards() == [Card.visa])
        try again.save(Card.amex)
        #expect(cards(readableWith: oldID, oldKey).isEmpty)
        #expect(cards(readableWith: planted.id, planted.key).isEmpty)
    }

    @Test("A locked device that has seen the replacement does not return to the old vault when everything is put back")
    func lockedDeviceDoesNotGoBack() async throws {
        let (phone, oldID, oldKey) = try await makePhone()
        let holder = holder(oldID, oldKey)
        let macDefaults = makeDefaults()
        let mac = await joined("Mac", defaults: macDefaults)
        mac.lock()
        let before = holder.copyOfEverything()
        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        mac.checkAccess()

        try holder.replaceEverything(with: before)

        let relaunched = makeVault("Mac", defaults: macDefaults)
        #expect(await relaunched.unlock(password: "secret-12") == false)
        #expect(relaunched.state == .locked)
        #expect(relaunched.passwordChangedElsewhere)
        #expect(throws: VaultError.self) { try relaunched.save(Card.amex) }
    }

    @Test("Face ID does not open the old key again when its record is put back and the handovers are taken out")
    func biometricsDoNotGoBack() async throws {
        let (phone, oldID, oldKey) = try await makePhone()
        let holder = holder(oldID, oldKey)
        let tabletDefaults = makeDefaults()
        let tablet = await joined("Tablet", defaults: tabletDefaults)
        let before = holder.copyOfEverything()
        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        tablet.checkAccess()
        #expect(tablet.passwordChangedElsewhere)

        try holder.put(before.filter { $0.key.hasPrefix("vaultKey.") })
        try holder.removeHandovers()

        let relaunched = makeVault("Tablet", defaults: tabletDefaults, biometricKey: { DataKey(id: oldID, key: oldKey) })
        #expect(await relaunched.unlockWithBiometrics(reason: "") == false)
        #expect(relaunched.state == .locked)
        #expect(throws: VaultError.self) { try relaunched.save(Card.amex) }
        #expect(await relaunched.unlock(password: "secret-12") == false)
        #expect(relaunched.state == .locked)
    }

    // MARK: - Replaced while a password is being stretched

    @Test("A password that fitted when it was entered does not open keys that were replaced in the meantime")
    func replacedDuringUnlock() async throws {
        let (phone, oldID, oldKey) = try await makePhone()
        let holder = holder(oldID, oldKey)
        let macDefaults = makeDefaults()
        let mac = await joined("Mac", defaults: macDefaults)
        mac.lock()
        let before = holder.copyOfEverything()
        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        let after = holder.copyOfEverything()
        try holder.replaceEverything(with: before)

        let relaunched = makeVault("Mac", defaults: macDefaults)
        storage.afterNextRead = { try? holder.replaceEverything(with: after) }
        #expect(await relaunched.unlock(password: "secret-12") == false)
        #expect(relaunched.state == .locked)
        #expect(throws: VaultError.self) { try relaunched.save(Card.amex) }
        #expect(await relaunched.unlock(password: "secret-34"))
        #expect(relaunched.cards() == [Card.visa])
    }

    @Test("A password change does not bring back the record of a key that was replaced in the meantime")
    func replacedDuringPasswordChange() async throws {
        let (phone, oldID, oldKey) = try await makePhone()
        let holder = holder(oldID, oldKey)
        let mac = await joined("Mac")
        let before = holder.copyOfEverything()
        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        let after = holder.copyOfEverything()
        try holder.replaceEverything(with: before)

        storage.afterNextRead = { try? holder.replaceEverything(with: after) }
        #expect(await mac.changePassword(to: "secret-56") == false)

        #expect(storage.vaultRecords().contains { $0.id == oldID } == false)
        #expect(mac.state == .locked)
        #expect(mac.passwordChangedElsewhere)
        #expect(await mac.unlock(password: "secret-56") == false)
        #expect(await mac.unlock(password: "secret-34"))
    }

    // MARK: - Records in the way

    @Test("A record that carries the known key's id but another key is not taken for the known vault")
    func sameIdWithAnotherKey() async throws {
        let defaults = makeDefaults()
        let (phone, oldID, oldKey) = try await makePhone(defaults: defaults)
        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        let newID = try #require(storage.vaultRecords().first?.id)
        phone.lock()
        try storage.save(record: try VaultCrypto.makeRecord(id: newID, password: "secret-12", secret: secret, dataKey: oldKey, iterations: 10), sync: false)

        #expect(await phone.unlock(password: "secret-12") == false)
        #expect(phone.foundDifferentVault)
        #expect(throws: VaultError.self) { try phone.save(Card.amex) }
        #expect(cards(readableWith: oldID, oldKey).isEmpty)
    }

    @Test("A record stored under another record's name is ignored")
    func recordUnderAnotherName() async throws {
        let (phone, keyID, _) = try await makePhone()
        let impostor = try VaultCrypto.makeRecord(id: keyID, password: "attacker", secret: secret, dataKey: SymmetricKey(size: .bits256), iterations: 10)
        for _ in 0..<8 {
            try manager.genericItems.saveItem(item: try JSONEncoder().encode(impostor), key: "vaultKey." + UUID().uuidString, synchronize: false)
        }

        #expect(storage.vaultRecords().count == 1)
        phone.lock()
        #expect(await phone.unlock(password: "secret-12"))
        #expect(phone.cards() == [Card.visa])
    }

    @Test("A password change does not take over what a tampered record names as replaced")
    func passwordChangeDropsForgedClaims() async throws {
        let (phone, keyID, _) = try await makePhone()
        let otherKey = SymmetricKey(size: .bits256)
        let other = try VaultCrypto.makeRecord(password: "secret-12", secret: secret, dataKey: otherKey, iterations: 10)
        try storage.save(record: other, sync: false)
        try storage.save(card: Card.amex, sync: false, keyID: other.id, key: otherKey)
        var tampered = try #require(storage.vaultRecords().first { $0.id == keyID })
        tampered.replaces = [other.id]
        try storage.save(record: tampered, sync: false)

        #expect(await phone.changePassword(to: "secret-34"))

        #expect(storage.vaultRecords().first { $0.id == keyID }?.replaces == nil)
        #expect(storage.vaultRecords().count == 2)
    }

    // MARK: - A vault that is gone

    @Test("When the vault was deleted elsewhere the device returns to setup without a word about a new password")
    func vaultDeletedElsewhere() async throws {
        let (phone, _, _) = try await makePhone()

        try manager.wipeKeychain()
        phone.checkAccess()

        #expect(phone.state == .setupRequired)
        #expect(phone.passwordChangedElsewhere == false)
        #expect(phone.cards().isEmpty)
    }

    @Test("When only this device's key record is gone it locks without claiming that the password was replaced")
    func ownRecordDeleted() async throws {
        let (phone, keyID, _) = try await makePhone()
        try storage.save(record: try VaultCrypto.makeRecord(password: "other-pass", secret: secret, dataKey: SymmetricKey(size: .bits256), iterations: 10), sync: false)

        try manager.genericItems.deleteItem(key: "vaultKey." + keyID.uuidString)
        phone.checkAccess()

        #expect(phone.state == .locked)
        #expect(phone.passwordChangedElsewhere == false)
    }

    @Test("Key records that cannot be read are not taken for a deleted vault")
    func unreadableRecordsAreNotAMissingVault() async throws {
        let (phone, keyID, _) = try await makePhone()
        let other = try VaultCrypto.makeRecord(password: "other-pass", secret: secret, dataKey: SymmetricKey(size: .bits256), iterations: 10)
        try storage.save(record: other, sync: false)
        storage.cannotRead = { $0 == "vaultKey." + other.id.uuidString }
        try manager.genericItems.deleteItem(key: "vaultKey." + keyID.uuidString)

        phone.checkAccess()
        #expect(phone.state == .unlocked)
        #expect(makeVault("Laptop").state == .locked)

        storage.cannotRead = { _ in false }
        phone.checkAccess()
        #expect(phone.state == .locked)
        #expect(phone.passwordChangedElsewhere == false)
    }

    // MARK: - Other keys under the same password

    @Test("A key planted under the old password before the exclusion is never written with after it", arguments: [true, false])
    func plantedKeyIsNotWrittenWith(sortsFirst: Bool) async throws {
        let (phone, oldID, oldKey) = try await makePhone()
        let holder = holder(oldID, oldKey)
        let tabletDefaults = makeDefaults()
        let tablet = await joined("Tablet", defaults: tabletDefaults)
        let planted = try holder.plantKey(id: Holder.id(sortingBefore: oldID, sortsFirst))
        tablet.lock()
        #expect(await tablet.unlock(password: "secret-12"))
        _ = try holder.plantKey(id: planted.id, key: planted.key)

        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        tablet.checkAccess()

        #expect(tablet.state == .locked)
        #expect(tablet.passwordChangedElsewhere)
        #expect(throws: VaultError.self) { try tablet.save(Card.amex) }
        #expect(holder.canRead(itemID: Card.amex.id) == false)
        for copy in [planted, DataKey(id: oldID, key: oldKey)] {
            let relaunched = makeVault("Tablet", defaults: tabletDefaults, biometricKey: { copy })
            #expect(await relaunched.unlockWithBiometrics(reason: "") == false)
            #expect(await relaunched.unlock(password: "secret-12") == false)
            #expect(relaunched.state == .locked)
            #expect(throws: VaultError.self) { try relaunched.save(Card.amex) }
        }
        let relaunched = makeVault("Tablet", defaults: tabletDefaults)
        #expect(await relaunched.unlock(password: "secret-34"))
        #expect(relaunched.cards() == [Card.visa])
        try relaunched.save(Card.amex)
        #expect(holder.canRead(itemID: Card.amex.id) == false)
    }

    @Test("A device that started out on a planted key does not go on writing with it after the exclusion")
    func deviceThatStartedOnAPlantedKey() async throws {
        let (phone, oldID, oldKey) = try await makePhone()
        let holder = holder(oldID, oldKey)
        let tabletDefaults = makeDefaults()
        let planted = try holder.plantKey(id: Holder.id(sortingBefore: oldID, true))
        let tablet = makeVault("Tablet", defaults: tabletDefaults, biometricKey: { planted })
        // Only the planted record has reached the tablet when the password is first entered there.
        let genuine = holder.copyOfEverything().filter { $0.key.hasPrefix("vaultKey.") && !$0.key.hasSuffix(planted.id.uuidString) }
        try holder.delete(recordOf: oldID)
        #expect(await tablet.unlock(password: "secret-12"))
        try holder.put(genuine)
        try tablet.save(Card.amex)
        #expect(holder.canRead(itemID: Card.amex.id))

        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        tablet.checkAccess()

        #expect(storage.vaultRecords().count == 1)
        #expect(tablet.state == .locked)
        #expect(throws: VaultError.self) { try tablet.save(Card.mastercard) }
        #expect(await tablet.unlockWithBiometrics(reason: "") == false)
        #expect(await tablet.unlock(password: "secret-34") == false)
        #expect(tablet.foundDifferentVault)
        tablet.acceptDifferentVault()
        #expect(await tablet.unlock(password: "secret-34"))
        try tablet.save(Card.mastercard)
        #expect(holder.canRead(itemID: Card.mastercard.id) == false)
    }

    @Test("After a password change the old password opens nothing this device goes by", arguments: [true, false])
    func passwordChangeWithAnotherKeyAround(sortsFirst: Bool) async throws {
        let (phone, oldID, oldKey) = try await makePhone()
        let holder = holder(oldID, oldKey)
        let planted = try holder.plantKey(id: Holder.id(sortingBefore: oldID, sortsFirst))
        phone.lock()
        #expect(await phone.unlock(password: "secret-12"))
        _ = try holder.plantKey(id: planted.id, key: planted.key)

        #expect(await phone.changePassword(to: "secret-34"))

        #expect(storage.vaultRecords().filter { VaultCrypto.unwrap($0, password: "secret-34", secret: secret) != nil }.map(\.id) == [oldID])
        phone.lock()
        #expect(await phone.unlock(password: "secret-12") == false)
        #expect(phone.state == .locked)
        #expect(await phone.unlock(password: "secret-34"))
        try phone.save(Card.amex)
        #expect(cards(readableWith: oldID, oldKey).contains(Card.amex))
        #expect(cards(readableWith: planted.id, planted.key).isEmpty)
    }

    @Test("Two devices that each set up a vault keep opening their own, and neither takes anything from the other")
    func separateVaultsStayApart() async throws {
        let (phone, phoneID, phoneKey) = try await makePhone()
        phone.lock()
        let phoneItems = holder(phoneID, phoneKey).copyOfEverything()
        try manager.wipeKeychain()
        let tabletStorage = KeychainAccessor(
            keychainManager: manager, biometricKeys: BiometricKeyStore(service: "KeyReplacementTests.biometric"),
            failedAttempts: FailedAttemptStore(service: "KeyReplacementTests.attempts"), secret: tabletSecrets, deviceKey: tabletKeys)
        let tablet = makeVault("Tablet", storage: tabletStorage)
        #expect(await tablet.createPassword("secret-12"))
        try tablet.save(Card.amex)
        tablet.lock()
        // Only now does each vault reach the other device.
        try holder(phoneID, phoneKey).put(phoneItems)

        // Each holds the secret of its own vault only, so the shared password opens the other's key for neither.
        #expect(await phone.unlock(password: "secret-12"))
        #expect(await tablet.unlock(password: "secret-12"))
        #expect(phone.cards() == [Card.visa])
        #expect(tablet.cards() == [Card.amex])
        #expect(storage.vaultRecords().count == 2)
        try phone.save(Card.discover)
        try tablet.save(Card.mastercard)
        #expect(Set(phone.cards()) == [Card.visa, Card.discover])
        #expect(Set(tablet.cards()) == [Card.amex, Card.mastercard])
    }

    // MARK: - While the new password is stretched

    @Test("Locking while the new password is stretched leaves everything as it was")
    func lockedWhileReplacing() async throws {
        let (phone, oldID, oldKey) = try await makePhone()
        whileStretching = { phone.lock() }

        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .nothingChanged)

        #expect(phone.state == .locked)
        #expect(storage.vaultRecords().map(\.id) == [oldID])
        #expect(itemKeys("retiredKey.").isEmpty)
        #expect(await phone.unlock(password: "secret-34") == false)
        #expect(await phone.unlock(password: "secret-12"))
        #expect(phone.foundDifferentVault == false)
        #expect(phone.cards() == [Card.visa])

        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        phone.lock()
        #expect(await phone.unlock(password: "secret-34"))
        try phone.save(Card.amex)
        #expect(cards(readableWith: oldID, oldKey).isEmpty)
    }

    @Test("A handover that turns up while the new password is stretched stops the replacement", arguments: [true, false])
    func handoverWhileReplacing(isNoticedDuringTheWait: Bool) async throws {
        let (phone, oldID, oldKey) = try await makePhone()
        let holder = holder(oldID, oldKey)
        whileStretching = {
            _ = try? holder.plantVault(replacing: [oldID]) { id, key in [try holder.handover(to: id, key)] }
            if isNoticedDuringTheWait {
                phone.checkAccess()
            }
        }

        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .nothingChanged)

        #expect(phone.state == .locked)
        #expect(storage.vaultRecords().count == 2)
        #expect(storage.vaultRecords().allSatisfy { VaultCrypto.unwrap($0, password: "secret-34", secret: secret) == nil })
        #expect(itemKeys("retiredKey.").isEmpty)
        #expect(throws: VaultError.self) { try phone.save(Card.amex) }
        #expect(await phone.unlock(password: "secret-34") == false)
    }

    // MARK: - A record in the pinned key's place

    @Test("The old password typed into a record that took the pinned key's place leaves no trace")
    func swappedRecordLeavesNoTrace() async throws {
        let defaults = makeDefaults()
        let (phone, oldID, oldKey) = try await makePhone(defaults: defaults)
        let holder = holder(oldID, oldKey)
        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        let newID = try #require(storage.vaultRecords().first?.id)
        holder.secret = secret
        phone.lock()
        let genuine = holder.copyOfEverything()
        let planted = try holder.plantVault(id: newID, replacing: []) { id, key in
            [try VaultCrypto.makeHandover(from: id, key: key, to: UUID(), key: SymmetricKey(size: .bits256))]
        }

        let relaunched = makeVault("Phone", defaults: defaults)
        #expect(await relaunched.unlock(password: "secret-12") == false)
        #expect(relaunched.state == .locked)
        #expect(relaunched.foundDifferentVault)
        #expect(relaunched.passwordChangedElsewhere == false)
        #expect(await relaunched.unlock(password: "secret-34") == false)

        try holder.replaceEverything(with: genuine)
        let again = makeVault("Phone", defaults: defaults)
        #expect(await again.unlock(password: "secret-34"))
        #expect(again.passwordChangedElsewhere == false)
        #expect(again.cards() == [Card.visa])
        try again.save(Card.amex)
        #expect(holder.canRead(itemID: Card.amex.id) == false)
        #expect(cards(readableWith: planted.id, planted.key).isEmpty)
    }

    @Test("A handover counts only with both of its signatures: breaking one of the two schemes forges nothing")
    func handoverNeedsBothSignatures() throws {
        let (old, new) = (UUID(), UUID())
        let (oldKey, newKey, otherKey) = (SymmetricKey(size: .bits256), SymmetricKey(size: .bits256), SymmetricKey(size: .bits256))
        let genuine = try VaultCrypto.makeHandover(from: old, key: oldKey, to: new, key: newKey)
        let signedByAnother = try VaultCrypto.makeHandover(from: old, key: otherKey, to: new, key: newKey)
        let classicalLength = 64

        func succession(signature: Data) -> Succession {
            let handover = Handover(from: old, to: new, successor: genuine.successor, signature: signature)
            return VaultCrypto.succession(of: old, publicKey: VaultCrypto.publicKey(for: oldKey), in: [handover])
        }

        #expect(succession(signature: genuine.signature) == .line([.init(id: new, publicKey: genuine.successor)], viaJoin: false))
        #expect(succession(signature: genuine.signature.prefix(classicalLength) + signedByAnother.signature.dropFirst(classicalLength)) == .none)
        #expect(succession(signature: signedByAnother.signature.prefix(classicalLength) + genuine.signature.dropFirst(classicalLength)) == .none)
        #expect(succession(signature: genuine.signature.prefix(classicalLength)) == .none)
    }

    // MARK: - Whatever the holder does

    enum HolderMove: CaseIterable {
        case putsBackTheOldRecord
        case putsBackEverythingFromBefore
        case plantsASuccessor
        case swapsTheNewRecord
        case deletesTheNewRecord
        case removesTheHandovers
        case putsBackEverythingFromAfter
        case swapsTheNewRecordAndPlantsAnEnvelope
        case deletesTheEnvelopes
    }

    static let holderScripts: [[HolderMove]] = [
        [.putsBackTheOldRecord, .plantsASuccessor, .removesTheHandovers],
        [.plantsASuccessor, .deletesTheNewRecord, .putsBackTheOldRecord],
        [.swapsTheNewRecord, .putsBackEverythingFromAfter, .swapsTheNewRecord, .plantsASuccessor],
        [.putsBackEverythingFromBefore, .plantsASuccessor, .putsBackEverythingFromAfter],
        [.removesTheHandovers, .putsBackTheOldRecord, .swapsTheNewRecord],
        [.deletesTheNewRecord, .putsBackEverythingFromAfter, .plantsASuccessor],
        [.putsBackEverythingFromBefore, .deletesTheNewRecord, .plantsASuccessor],
        [.swapsTheNewRecordAndPlantsAnEnvelope, .deletesTheEnvelopes, .putsBackTheOldRecord],
        [.deletesTheEnvelopes, .plantsASuccessor, .swapsTheNewRecordAndPlantsAnEnvelope, .removesTheHandovers],
        HolderMove.allCases,
    ]

    @Test("Whatever the holder does, nothing a device on the new key saves can be read with a key they have",
          arguments: holderScripts, [false, true])
    func nothingSavedIsReadableByTheHolder(script: [HolderMove], holderLearnsTheNewSecret: Bool) async throws {
        let (phone, oldID, oldKey) = try await makePhone()
        let holder = holder(oldID, oldKey)
        let macDefaults = makeDefaults()
        let mac = await joined("Mac", defaults: macDefaults)
        let macRecord = try #require(phone.devices().first { $0.id == mac.thisDeviceID })
        mac.lock()
        let before = holder.copyOfEverything()
        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        let newID = try #require(storage.vaultRecords().first?.id)
        if holderLearnsTheNewSecret {
            holder.secret = secret
        }
        #expect(await makeVault("Mac", defaults: macDefaults).unlock(password: "secret-34"))
        let after = holder.copyOfEverything()
        var saved = 0

        /// Saves if the device lets it, and then the entry has to be out of the holder's reach.
        func probe(_ device: Vault) {
            let probe = SecureNote(
                id: SecureNote.idPrefix + UUID().uuidString, title: "Probe", category: .note, content: "kirsche", updatedAt: clock)
            guard (try? device.save(probe)) != nil else { return }
            saved += 1
            #expect(holder.canRead(itemID: probe.id) == false, "after \(script)")
        }

        for move in script {
            switch move {
                case .putsBackTheOldRecord:
                    try holder.put(before.filter { $0.key.hasPrefix("vaultKey.") })
                case .putsBackEverythingFromBefore:
                    try holder.replaceEverything(with: before)
                case .plantsASuccessor:
                    _ = try holder.plantVault(replacing: [oldID, newID]) { id, key in
                        try holder.handovers(from: newID, to: id, key) + [try holder.handover(to: id, key)]
                    }
                case .swapsTheNewRecord:
                    _ = try holder.plantVault(id: newID, replacing: [oldID]) { id, key in
                        [try VaultCrypto.makeHandover(from: id, key: key, to: UUID(), key: SymmetricKey(size: .bits256))]
                    }
                case .deletesTheNewRecord:
                    try? holder.delete(recordOf: newID)
                case .removesTheHandovers:
                    try holder.removeHandovers()
                case .putsBackEverythingFromAfter:
                    try holder.replaceEverything(with: after)
                case .swapsTheNewRecordAndPlantsAnEnvelope:
                    _ = try holder.plantVault(id: newID, underTheirOwnSecret: true, replacing: [oldID]) { _, _ in [] }
                    try holder.plantEnvelope(for: macRecord, keyID: newID)
                case .deletesTheEnvelopes:
                    try holder.deleteEnvelopes()
            }
            phone.checkAccess()
            probe(phone)
            for copy in [DataKey(id: oldID, key: oldKey)] + holder.ownKeys.map(DataKey.init) {
                let device = makeVault("Mac", defaults: macDefaults, biometricKey: { copy })
                #expect(await device.unlockWithBiometrics(reason: "") == false)
                probe(device)
            }
            let device = makeVault("Mac", defaults: macDefaults)
            #expect(await device.unlock(password: "secret-12") == false)
            probe(device)
            _ = await device.unlock(password: "secret-34")
            probe(device)
            storage.failedAttempts.reset()
        }
        try holder.replaceEverything(with: after)
        let device = makeVault("Mac", defaults: macDefaults)
        #expect(await device.unlock(password: "secret-34"), "after \(script)")
        probe(device)
        #expect(saved > 0)
    }

    // MARK: - Face ID

    @Test("An exclusion that arrives while Face ID is asking keeps the device shut")
    func excludedDuringTheBiometricPrompt() async throws {
        let (phone, keyID, key) = try await makePhone()
        var tabletID: UUID?
        let tablet = makeVault("Tablet", biometricKey: {
            _ = await phone.exclude(deviceID: tabletID!, .noLongerUsed)
            return DataKey(id: keyID, key: key)
        })
        _ = await tablet.unlock(password: "secret-12")
        tabletID = tablet.thisDeviceID
        tablet.lock()

        #expect(await tablet.unlockWithBiometrics(reason: "") == false)

        #expect(tablet.state == .excluded)
        #expect(tablet.cards().isEmpty)
    }

    @Test("Keys replaced while Face ID is asking are not opened with the copy Face ID guards")
    func replacedDuringTheBiometricPrompt() async throws {
        let (phone, keyID, key) = try await makePhone()
        let tablet = makeVault("Tablet", biometricKey: {
            _ = await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34"))
            return DataKey(id: keyID, key: key)
        })
        _ = await tablet.unlock(password: "secret-12")
        tablet.lock()

        #expect(await tablet.unlockWithBiometrics(reason: "") == false)

        #expect(tablet.state == .locked)
        #expect(tablet.passwordChangedElsewhere)
    }

    @Test("Face ID opens the vault when nothing has changed")
    func biometricUnlock() async throws {
        let (_, keyID, key) = try await makePhone()
        let tablet = makeVault("Tablet", biometricKey: { DataKey(id: keyID, key: key) })
        _ = await tablet.unlock(password: "secret-12")
        tablet.lock()

        #expect(await tablet.unlockWithBiometrics(reason: ""))
        #expect(tablet.cards() == [Card.visa])
    }

    @Test("Face ID on a device that has not pinned a key yet asks for the password without claiming it was replaced")
    func biometricsWithoutAPin() async throws {
        let (_, keyID, key) = try await makePhone()
        let tablet = makeVault("Tablet", biometricKey: { DataKey(id: keyID, key: key) })

        #expect(await tablet.unlockWithBiometrics(reason: "") == false)
        #expect(tablet.state == .locked)
        #expect(tablet.passwordChangedElsewhere == false)
        #expect(await tablet.unlock(password: "secret-12"))
    }

    // MARK: - What the caller is told

    @Test("Excluding reports whether the password was already replaced when the device could not be taken off the list")
    func exclusionResult() async throws {
        let (phone, _, _) = try await makePhone()
        let tablet = await joined("Tablet")
        storage.failsStoring = { $0.hasPrefix("revoked.") }

        #expect(await phone.exclude(deviceID: tablet.thisDeviceID, .noLongerUsed) == .nothingChanged)
        #expect(await phone.exclude(deviceID: tablet.thisDeviceID, .unknown(newPassword: "secret-34")) == .passwordReplacedOnly)
        phone.lock()
        #expect(await phone.unlock(password: "secret-12") == false)
        #expect(await phone.unlock(password: "secret-34"))

        storage.resume()
        #expect(await phone.exclude(deviceID: tablet.thisDeviceID, .noLongerUsed) == .excluded)
    }
}
