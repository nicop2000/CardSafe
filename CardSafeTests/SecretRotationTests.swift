import CryptoKit
import Foundation
import KeychainManager
import Testing
@testable import CardSafe

/// Counts down the writes a device still gets through. Once they are used up nothing more reaches
/// its keychain, as if the app had been killed at that point.
private final class Crash {
    var writesLeft = Int.max
    private(set) var hasHappened = false

    /// True when the write may go through.
    func allowsWrite() -> Bool {
        guard writesLeft > 0 else {
            hasHappened = true
            return false
        }
        writesLeft -= 1
        return true
    }
}

private final class CrashingStorage: KeychainAccessor {
    var crash = Crash()

    override func store<T: Encodable>(_ item: T, key: String, sync: Bool) throws {
        guard crash.allowsWrite() else { throw KeychainError.io }
        try super.store(item, key: key, sync: sync)
    }

    override func deleteRecord(id: UUID) {
        guard crash.allowsWrite() else { return }
        super.deleteRecord(id: id)
    }

    override func deleteEnvelope(key: String) {
        guard crash.allowsWrite() else { return }
        super.deleteEnvelope(key: key)
    }

    override func deleteDevice(id: UUID) {
        guard crash.allowsWrite() else { return }
        super.deleteDevice(id: id)
    }

    override func forgetKeptSheets(except secretID: Data) {
        guard crash.allowsWrite() else { return }
        super.forgetKeptSheets(except: secretID)
    }
}

private final class CrashingSecrets: VaultSecretStore {
    var crash = Crash()

    override func save(_ secret: VaultSecret) throws {
        guard crash.allowsWrite() else { throw KeychainError.io }
        try super.save(secret)
    }

    override func forget(_ secret: VaultSecret) {
        guard crash.allowsWrite() else { return }
        super.forget(secret)
    }
}

/// One device: its own defaults, its own place for secrets and its own key pair. The keychain items
/// are the ones iCloud carries, so every device works on the same.
@MainActor
private final class Device {
    let name: String
    let defaults: UserDefaults
    let secrets: CrashingSecrets
    let keys: DeviceKeyStore
    let storage: CrashingStorage
    private(set) var vault: Vault

    init(_ name: String, manager: KeychainManager) {
        self.name = name
        let suite = "SecretRotationTests." + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        secrets = CrashingSecrets(service: "SecretRotationTests.secret." + name)
        keys = DeviceKeyStore(service: "SecretRotationTests.deviceKey." + name)
        secrets.delete()
        keys.delete()
        storage = CrashingStorage(
            keychainManager: manager, biometricKeys: BiometricKeyStore(service: "SecretRotationTests.biometric"),
            failedAttempts: FailedAttemptStore(service: "SecretRotationTests.attempts." + name), secret: secrets, deviceKey: keys)
        storage.failedAttempts.reset()
        vault = Self.makeVault(name, storage: storage, defaults: defaults)
    }

    private static func makeVault(_ name: String, storage: KeychainAccessor, defaults: UserDefaults) -> Vault {
        Vault(storage: storage, iterations: 10, syncEnabled: { false }, defaults: defaults,
              device: { DeviceDescription(name: name, kind: .phone) }, recoveryPositions: { [3, 11, 24] })
    }

    /// The app starts again on this device, with everything it had stored.
    func relaunch() {
        vault = Self.makeVault(name, storage: storage, defaults: defaults)
    }

    /// Crashes after the given number of further writes to its keychain.
    func crash(afterWrites count: Int) -> Crash {
        let crash = Crash()
        crash.writesLeft = count
        storage.crash = crash
        secrets.crash = crash
        return crash
    }

    func recover() {
        _ = crash(afterWrites: .max)
        storage.failedAttempts.reset()
    }

    var id: UUID { vault.thisDeviceID }

    func record(of other: Device) -> DeviceRecord? {
        vault.devices().first { $0.id == other.id }
    }

    func acknowledge(_ other: Device) throws {
        vault.acknowledge(try #require(record(of: other)))
    }

    func passRecoveryCheck() throws -> Bool {
        let words = try #require(vault.secretToShow).words
        let check = vault.makeRecoveryCheck()
        return vault.confirmRecoverySheet(check, answers: check.positions.map { words[$0 - 1] })
    }

    func cleanUp() {
        secrets.delete()
        keys.delete()
        storage.failedAttempts.reset()
    }
}

/// What excluding a device as unknown does to the secret: the device that is excluded never gets the new
/// one, the devices the user has taken note of get it without any doing, and the rest are asked for its words.
@Suite("Replacing the secret", .serialized)
@MainActor
final class SecretRotationTests {
    private let manager = KeychainManager(serviceName: "SecretRotationTests", accessGroup: nil)
    private var devices: [Device] = []

    init() {
        try? manager.wipeKeychain()
    }

    deinit {
        try? manager.wipeKeychain()
        MainActor.assumeIsolated {
            devices.forEach { $0.cleanUp() }
        }
    }

    private func device(_ name: String) -> Device {
        let device = Device(name, manager: manager)
        devices.append(device)
        return device
    }

    /// A phone that created the vault with a card in it.
    private func makePhone() async throws -> Device {
        let phone = device("Phone")
        #expect(await phone.vault.createPassword("secret-12"))
        try phone.vault.save(Card.visa)
        return phone
    }

    /// A device that was given the phone's words and the password.
    private func join(_ name: String, from phone: Device) async throws -> Device {
        let joined = device(name)
        #expect(joined.vault.enterSecret(phrase: try #require(phone.vault.secretToShow).phrase) == nil)
        #expect(await joined.vault.unlock(password: "secret-12"))
        return joined
    }

    private var itemKeys: Set<String> {
        manager.genericItems.allKeys()
    }

    private func envelopeKey(_ device: Device) -> String {
        "envelope." + device.id.uuidString
    }

    private func storedRecords() -> [VaultKeyRecord] {
        KeychainAccessor(keychainManager: manager).vaultRecords()
    }

    /// True when the key opens the stored item, whatever key the item says it is sealed with.
    private func opens(_ key: SymmetricKey, itemID: String) -> Bool {
        guard let data: Data = try? manager.genericItems.fetchItem(key: itemID),
              let encrypted = try? JSONDecoder().decode(EncryptedCard.self, from: data),
              let box = try? AES.GCM.SealedBox(combined: encrypted.sealed) else {
            return false
        }
        return (try? AES.GCM.open(box, using: key, authenticating: Data(itemID.utf8))) != nil
    }

    // MARK: - The excluded device

    @Test("Whoever holds an excluded device and learns the new password opens nothing and reads nothing saved since")
    func excludedDeviceIsShutOutEvenWithTheNewPassword() async throws {
        let phone = try await makePhone()
        let tablet = try await join("Tablet", from: phone)
        let mac = try await join("Mac", from: phone)
        try phone.acknowledge(tablet)
        try phone.acknowledge(mac)
        // Everything the tablet's holder has: its secrets, its data key, its private key.
        let heldSecrets = tablet.secrets.all()
        let oldRecord = try #require(storedRecords().first)
        let oldSecret = try #require(heldSecrets.first)
        let oldKey = try #require(VaultCrypto.unwrap(oldRecord, password: "secret-12", secret: oldSecret))
        let heldDeviceKey = try #require(tablet.keys.load())

        #expect(await phone.vault.exclude(deviceID: tablet.id, .unknown(newPassword: "secret-34")) == .excluded)
        try phone.vault.save(Card.amex)

        for password in ["secret-34", "secret-12"] {
            #expect(VaultCrypto.unwrapAll(storedRecords(), password: password, secrets: heldSecrets).isEmpty)
        }
        #expect(storedRecords().allSatisfy { record in !heldSecrets.contains { $0.id == record.secretID } })
        #expect(opens(oldKey, itemID: Card.amex.id) == false)
        #expect(opens(oldKey, itemID: Card.visa.id) == false)
        #expect(itemKeys.contains(envelopeKey(tablet)) == false)
        for itemKey in itemKeys where itemKey.hasPrefix("envelope.") {
            let envelope = try JSONDecoder().decode(SecretEnvelope.self, from: try manager.genericItems.fetchItem(key: itemKey))
            #expect(heldDeviceKey.open(envelope, for: envelope.deviceID) == nil)
            #expect(heldDeviceKey.open(envelope, for: tablet.id) == nil)
        }

        // The device itself, as the app on it behaves.
        tablet.vault.checkAccess()
        #expect(tablet.vault.state == .excluded)
        #expect(tablet.vault.missingSecret == .replacedElsewhere)
        #expect(await tablet.vault.unlock(password: "secret-34") == false)
        tablet.relaunch()
        #expect(await tablet.vault.unlock(password: "secret-34") == false)
        #expect(tablet.vault.cards().isEmpty)
        #expect(tablet.secrets.all() == heldSecrets)
    }

    // MARK: - The devices that stay

    @Test("A device the user has taken note of opens with the new password without the words, and can exclude in turn")
    func knownDeviceFollowsWithoutWords() async throws {
        let phone = try await makePhone()
        let tablet = try await join("Tablet", from: phone)
        let mac = try await join("Mac", from: phone)
        try phone.acknowledge(mac)
        let oldPhrase = try #require(phone.vault.secretToShow).phrase

        #expect(await phone.vault.exclude(deviceID: tablet.id, .unknown(newPassword: "secret-34")) == .excluded)
        try phone.vault.save(Card.amex)
        let newPhrase = try #require(phone.vault.secretToShow).phrase
        #expect(newPhrase != oldPhrase)

        mac.vault.checkAccess()
        #expect(mac.vault.state == .locked)
        #expect(mac.vault.passwordChangedElsewhere)
        #expect(mac.vault.missingSecret == nil)
        #expect(await mac.vault.unlock(password: "secret-12") == false)
        #expect(await mac.vault.unlock(password: "secret-34"))
        #expect(Set(mac.vault.cards()) == [Card.visa, Card.amex])
        #expect(try #require(mac.vault.secretToShow).phrase == newPhrase)
        mac.relaunch()
        #expect(mac.vault.missingSecret == nil)
        #expect(await mac.vault.unlock(password: "secret-34"))

        // The Mac found the phone in the vault when it joined, so the phone is one it sends a new secret to.
        #expect(await mac.vault.exclude(deviceID: UUID(), .unknown(newPassword: "secret-56")) == .excluded)
        try mac.vault.save(Card.discover)
        phone.vault.checkAccess()
        #expect(phone.vault.state == .locked)
        #expect(phone.vault.missingSecret == nil)
        #expect(await phone.vault.unlock(password: "secret-56"))
        #expect(Set(phone.vault.cards()) == [Card.visa, Card.amex, Card.discover])
        #expect(try #require(phone.vault.secretToShow).phrase != newPhrase)
    }

    @Test("A device the user has not taken note of is asked for the new words and opens with them")
    func unknownDeviceNeedsTheWords() async throws {
        let phone = try await makePhone()
        let tablet = try await join("Tablet", from: phone)
        let mac = try await join("Mac", from: phone)
        let oldPhrase = try #require(phone.vault.secretToShow).phrase
        let remaining = phone.vault.remainingDevices(afterExcluding: tablet.id)
        #expect(remaining.keepingAccess.isEmpty)
        #expect(remaining.needingWords.map(\.id) == [mac.id])

        #expect(await phone.vault.exclude(deviceID: tablet.id, .unknown(newPassword: "secret-34")) == .excluded)

        #expect(itemKeys.contains { $0.hasPrefix("envelope.") } == false)
        mac.vault.checkAccess()
        #expect(mac.vault.missingSecret == .replacedElsewhere)
        for _ in 0...FailedAttempts.freeAttempts {
            #expect(await mac.vault.unlock(password: "secret-34") == false)
        }
        #expect(mac.vault.lockedOutUntil == nil, "No password was tried on anything, so none counts as wrong")
        #expect(mac.vault.enterSecret(phrase: oldPhrase) == .ofAnotherVault)

        #expect(mac.vault.enterSecret(phrase: try #require(phone.vault.secretToShow).phrase) == nil)
        #expect(mac.vault.missingSecret == nil)
        #expect(await mac.vault.unlock(password: "secret-34"))
        #expect(mac.vault.cards() == [Card.visa])
    }

    // MARK: - Records the holder writes

    @Test("A device record the holder wrote, and a known device's record with the holder's key in it, get no envelope")
    func forgedDeviceRecordsGetNoEnvelope() async throws {
        let phone = try await makePhone()
        let tablet = try await join("Tablet", from: phone)
        let mac = try await join("Mac", from: phone)
        try phone.acknowledge(mac)
        let record = try #require(storedRecords().first)
        let secret = try #require(tablet.secrets.all().first)
        let oldKey = try #require(VaultCrypto.unwrap(record, password: "secret-12", secret: secret))
        // The holder writes with the data key the tablet has: a device of their own, and their key into the Mac's record.
        let holderKey = try DeviceKey()
        let asHolder = KeychainAccessor(keychainManager: manager)
        let intruder = DeviceRecord(
            id: UUID(), name: "Intruder", kind: .phone, publicKey: holderKey.publicKey, addedAt: .now, lastSeenAt: .now)
        try asHolder.save(device: intruder, sync: false, keyID: record.id, key: oldKey)
        var swapped = try #require(phone.record(of: mac))
        swapped.publicKey = holderKey.publicKey
        try asHolder.save(device: swapped, sync: false, keyID: record.id, key: oldKey)

        phone.vault.refreshDevices()
        #expect(Set(phone.vault.unacknowledgedDevices.map(\.id)) == [tablet.id, mac.id, intruder.id])
        let remaining = phone.vault.remainingDevices(afterExcluding: tablet.id)
        #expect(remaining.keepingAccess.isEmpty)
        #expect(Set(remaining.needingWords.map(\.id)) == [mac.id, intruder.id])

        #expect(await phone.vault.exclude(deviceID: tablet.id, .unknown(newPassword: "secret-34")) == .excluded)

        #expect(itemKeys.contains { $0.hasPrefix("envelope.") } == false)
        mac.vault.checkAccess()
        #expect(mac.vault.missingSecret == .replacedElsewhere)
    }

    @Test("A device puts its own public key back into its record when somebody has written another there")
    func ownPublicKeyIsRestored() async throws {
        let phone = try await makePhone()
        let mac = try await join("Mac", from: phone)
        try phone.acknowledge(mac)
        let genuine = try #require(phone.record(of: mac))
        let record = try #require(storedRecords().first)
        let secret = try #require(mac.secrets.all().first)
        let key = try #require(VaultCrypto.unwrap(record, password: "secret-12", secret: secret))
        var swapped = genuine
        swapped.publicKey = try DeviceKey().publicKey
        try KeychainAccessor(keychainManager: manager).save(device: swapped, sync: false, keyID: record.id, key: key)

        mac.vault.lock()
        #expect(await mac.vault.unlock(password: "secret-12"))

        #expect(phone.record(of: mac)?.publicKey == genuine.publicKey)
        phone.vault.refreshDevices()
        #expect(phone.vault.unacknowledgedDevices.isEmpty)
    }

    // MARK: - Envelopes the holder writes

    @Test("A damaged, a replayed and a foreign envelope lead a device nowhere and leave no secret behind")
    func envelopesCreateNoTrust() async throws {
        let phone = try await makePhone()
        let mac = try await join("Mac", from: phone)
        try phone.acknowledge(mac)
        let macRecord = try #require(phone.record(of: mac))
        #expect(await phone.vault.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        let firstEnvelope: Data = try manager.genericItems.fetchItem(key: envelopeKey(mac))
        mac.vault.checkAccess()
        #expect(await mac.vault.unlock(password: "secret-34"))
        mac.vault.lock()
        #expect(await phone.vault.exclude(deviceID: UUID(), .unknown(newPassword: "secret-56")) == .excluded)
        try phone.vault.save(Card.amex)
        let genuineEnvelope: Data = try manager.genericItems.fetchItem(key: envelopeKey(mac))
        let genuineRecord = try #require(storedRecords().first)
        let heldByMac = Set(mac.secrets.all().map(\.id))

        func put(_ envelope: Data) throws {
            try manager.genericItems.saveItem(item: envelope, key: envelopeKey(mac), synchronize: false)
            mac.relaunch()
        }

        var damaged = try JSONDecoder().decode(SecretEnvelope.self, from: genuineEnvelope)
        damaged = SecretEnvelope(
            deviceID: damaged.deviceID, keyID: damaged.keyID, secretID: damaged.secretID, encapsulatedKey: damaged.encapsulatedKey,
            sealed: Data(damaged.sealed.dropLast()) + [damaged.sealed.last! ^ 1])
        // The holder's own secret, sealed for the Mac as the one of the genuine record and as the one of a record of theirs.
        let holderSecret = VaultSecret()
        let holderKey = SymmetricKey(size: .bits256)
        let relabelled = try DeviceKey.seal(holderSecret, for: mac.id, publicKey: macRecord.publicKey, keyID: genuineRecord.id)
        let holderRecord = try VaultCrypto.makeRecord(password: "secret-12", secret: holderSecret, dataKey: holderKey, iterations: 10)
        let forOwnRecord = try DeviceKey.seal(holderSecret, for: mac.id, publicKey: macRecord.publicKey, keyID: holderRecord.id)
        try KeychainAccessor(keychainManager: manager).save(record: holderRecord, sync: false)

        for envelope in [try JSONEncoder().encode(damaged), firstEnvelope, try JSONEncoder().encode(relabelled), try JSONEncoder().encode(forOwnRecord)] {
            try put(envelope)
            #expect(mac.vault.missingSecret == .replacedElsewhere)
            for password in ["secret-12", "secret-34", "secret-56"] {
                #expect(await mac.vault.unlock(password: password) == false)
            }
            #expect(mac.vault.state == .locked)
            #expect(mac.vault.lockedOutUntil == nil)
            #expect(Set(mac.secrets.all().map(\.id)) == heldByMac)
        }

        // The record the Mac follows, swapped for one of the holder's under the same id, with the envelope to match.
        let swapped = try VaultCrypto.makeRecord(
            id: genuineRecord.id, password: "secret-12", secret: holderSecret, dataKey: holderKey, iterations: 10)
        try KeychainAccessor(keychainManager: manager).save(record: swapped, sync: false)
        try put(try JSONEncoder().encode(relabelled))
        #expect(await mac.vault.unlock(password: "secret-12") == false)
        #expect(mac.vault.foundDifferentVault)
        #expect(mac.vault.state == .locked)
        #expect(throws: VaultError.self) { try mac.vault.save(Card.discover) }
        #expect(Set(mac.secrets.all().map(\.id)) == heldByMac)

        try KeychainAccessor(keychainManager: manager).save(record: genuineRecord, sync: false)
        try put(genuineEnvelope)
        mac.storage.failedAttempts.reset()
        #expect(mac.vault.missingSecret == nil)
        #expect(await mac.vault.unlock(password: "secret-56"))
        #expect(Set(mac.vault.cards()) == [Card.visa, Card.amex])
        try mac.vault.save(Card.discover)
        #expect(opens(holderKey, itemID: Card.discover.id) == false)
    }

    @Test("Deleting the envelope costs the device nothing once it has opened the vault, and the words before that")
    func deletedEnvelope() async throws {
        let phone = try await makePhone()
        let mac = try await join("Mac", from: phone)
        let tablet = try await join("Tablet", from: phone)
        try phone.acknowledge(mac)
        try phone.acknowledge(tablet)
        #expect(await phone.vault.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        mac.vault.checkAccess()
        #expect(await mac.vault.unlock(password: "secret-34"))

        for itemKey in itemKeys where itemKey.hasPrefix("envelope.") {
            try manager.genericItems.deleteItem(key: itemKey)
        }

        mac.relaunch()
        #expect(mac.vault.missingSecret == nil)
        #expect(await mac.vault.unlock(password: "secret-34"))
        tablet.vault.checkAccess()
        #expect(tablet.vault.missingSecret == .replacedElsewhere)
        #expect(tablet.vault.enterSecret(phrase: try #require(phone.vault.secretToShow).phrase) == nil)
        #expect(await tablet.vault.unlock(password: "secret-34"))
    }

    // MARK: - Stopping halfway

    @Test("Wherever replacing the secret stops, the device that replaced and a device it knows open what is stored, without the words")
    func crashAtEveryWrite() async throws {
        var completed = false
        var writes = 0
        while !completed {
            try manager.wipeKeychain()
            let phone = try await makePhone()
            let mac = try await join("Mac", from: phone)
            try phone.acknowledge(mac)
            mac.vault.lock()
            let crash = phone.crash(afterWrites: writes)

            let result = await phone.vault.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34"))
            completed = !crash.hasHappened
            phone.recover()

            let records = storedRecords()
            #expect(!records.isEmpty, "after \(writes) writes")
            #expect(records.allSatisfy { record in phone.secrets.all().contains { $0.id == record.secretID } },
                    "The device that replaces holds the secret of every stored record, after \(writes) writes")
            phone.relaunch()
            #expect(phone.vault.missingSecret == nil, "after \(writes) writes")
            let oldOpens = await phone.vault.unlock(password: "secret-12")
            let newOpens = oldOpens ? false : await phone.vault.unlock(password: "secret-34")
            #expect(oldOpens || newOpens, "after \(writes) writes")
            #expect(phone.vault.cards() == [Card.visa], "after \(writes) writes")
            try phone.vault.save(Card.amex)

            mac.relaunch()
            #expect(mac.vault.missingSecret == nil, "after \(writes) writes")
            #expect(await mac.vault.unlock(password: oldOpens ? "secret-34" : "secret-12") == false)
            #expect(await mac.vault.unlock(password: oldOpens ? "secret-12" : "secret-34"), "after \(writes) writes")
            #expect(Set(mac.vault.cards()) == [Card.visa, Card.amex], "after \(writes) writes")
            if completed {
                #expect(result == .excluded)
                #expect(newOpens)
            }
            writes += 1
        }
        #expect(writes > 6, "The replacement is more than a handful of writes, each of which was a place to stop")
    }

    // MARK: - Recovery sheet

    @Test("After the secret was replaced the sheet is outdated on every device until the check is passed on one of them")
    func sheetIsOutdatedUntilKeptAnew() async throws {
        let phone = try await makePhone()
        #expect(try phone.passRecoveryCheck())
        let mac = try await join("Mac", from: phone)
        try phone.acknowledge(mac)
        #expect(phone.vault.recoverySheet == .kept)
        #expect(mac.vault.recoverySheet == .kept)

        #expect(await phone.vault.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        #expect(phone.vault.recoverySheet == .outdated)
        mac.vault.checkAccess()
        #expect(await mac.vault.unlock(password: "secret-34"))
        #expect(mac.vault.recoverySheet == .outdated)

        #expect(try mac.passRecoveryCheck())
        #expect(mac.vault.recoverySheet == .kept)
        phone.vault.checkAccess()
        #expect(phone.vault.recoverySheet == .kept)
        phone.relaunch()
        #expect(await phone.vault.unlock(password: "secret-34"))
        #expect(phone.vault.recoverySheet == .kept)
    }

    // MARK: - Reset

    @Test("Resetting removes the device's private key, the envelopes and the note that the sheet is kept")
    func wipeRemovesKeyAndEnvelopes() async throws {
        let phone = try await makePhone()
        #expect(try phone.passRecoveryCheck())
        let mac = try await join("Mac", from: phone)
        try phone.acknowledge(mac)
        #expect(await phone.vault.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        #expect(try phone.passRecoveryCheck())
        #expect(itemKeys.contains(envelopeKey(mac)))
        #expect(itemKeys.contains { $0.hasPrefix("sheetKept.") })
        #expect(phone.keys.load() != nil)

        phone.vault.wipe()

        #expect(phone.keys.load() == nil)
        #expect(phone.secrets.all().isEmpty)
        #expect(itemKeys.isEmpty)
    }
}
