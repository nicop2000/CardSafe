import CryptoKit
import Foundation
import KeychainManager
import Testing
@testable import CardSafe

/// Counts down the writes a device still gets through. Once they are used up nothing more reaches
/// its keychain, as if the app had been killed at that point.
private final class Crash {
    var writesLeft = Int.max
    /// The write that this counts down to goes through and is then reported as failed, as when the keychain
    /// stores an item and a step after it fails. The app goes on running, and every later write goes through.
    var writesUntilLateFailure: Int?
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

    /// True when the write that has just gone through is to be reported as failed.
    func reportsFailure() -> Bool {
        guard let left = writesUntilLateFailure else { return false }
        writesUntilLateFailure = left == 0 ? nil : left - 1
        hasHappened = hasHappened || left == 0
        return left == 0
    }
}

private final class CrashingStorage: KeychainAccessor {
    var crash = Crash()
    /// Runs before the vault reads the key records, with the number of the read. The second read of an
    /// unlock is the one after the password was tried, so what happens before it happened meanwhile.
    var beforeRead: ((Int) -> Void)?
    private var reads = 0

    override func vaultRecords() -> [VaultKeyRecord] {
        reads += 1
        beforeRead?(reads)
        return super.vaultRecords()
    }

    func watchReads(_ beforeRead: ((Int) -> Void)?) {
        reads = 0
        self.beforeRead = beforeRead
    }

    override func store<T: Encodable>(_ item: T, key: String, sync: Bool) throws {
        guard crash.allowsWrite() else { throw KeychainError.io }
        try super.store(item, key: key, sync: sync)
        if crash.reportsFailure() {
            throw KeychainError.io
        }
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

    override func forgetKeptSheets(except secretIDs: [Data]) {
        guard crash.allowsWrite() else { return }
        super.forgetKeptSheets(except: secretIDs)
    }
}

private final class CrashingSecrets: VaultSecretStore {
    var crash = Crash()

    override func save(_ secret: VaultSecret) throws {
        guard crash.allowsWrite() else { throw KeychainError.io }
        try super.save(secret)
        if crash.reportsFailure() {
            throw KeychainError.io
        }
    }

    override func forget(_ secret: VaultSecret) {
        guard crash.allowsWrite() else { return }
        super.forget(secret)
    }
}

/// What the device remembers outside the keychain stops being written at the same moment.
private final class CrashingDefaults: UserDefaults {
    var crash = Crash()

    override func set(_ value: Any?, forKey defaultName: String) {
        guard crash.allowsWrite() else { return }
        super.set(value, forKey: defaultName)
    }

    override func set(_ value: Bool, forKey defaultName: String) {
        guard crash.allowsWrite() else { return }
        super.set(value, forKey: defaultName)
    }

    override func removeObject(forKey defaultName: String) {
        guard crash.allowsWrite() else { return }
        super.removeObject(forKey: defaultName)
    }
}

/// One device: its own defaults, its own place for secrets and its own key pair. The keychain items
/// are the ones iCloud carries, so every device works on the same.
@MainActor
private final class Device {
    let name: String
    let defaults: CrashingDefaults
    let secrets: CrashingSecrets
    let keys: DeviceKeyStore
    let storage: CrashingStorage
    private(set) var vault: Vault

    init(_ name: String, manager: KeychainManager) {
        self.name = name
        let suite = "SecretRotationTests." + UUID().uuidString
        defaults = CrashingDefaults(suiteName: suite)!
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
        defaults.crash = crash
        return crash
    }

    /// The write with the given number is stored and then reported as failed. The device goes on running.
    func failLate(atWrite count: Int) -> Crash {
        let crash = crash(afterWrites: .max)
        crash.writesUntilLateFailure = count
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

    private func storedEnvelopes() throws -> [SecretEnvelope] {
        try itemKeys.filter { $0.hasPrefix("envelope.") }.map { itemKey in
            try JSONDecoder().decode(SecretEnvelope.self, from: try manager.genericItems.fetchItem(key: itemKey))
        }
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
        #expect(itemKeys.contains(envelopeKey(mac)))
        for envelope in try storedEnvelopes() {
            #expect(heldDeviceKey.open(envelope, for: envelope.deviceID) == nil)
            // Made out to the tablet by its holder, it is still sealed to another device's key.
            let readdressed = SecretEnvelope(
                deviceID: tablet.id, keyID: envelope.keyID, secretID: envelope.secretID,
                encapsulatedKey: envelope.encapsulatedKey, sealed: envelope.sealed)
            #expect(heldDeviceKey.open(readdressed, for: tablet.id) == nil)
        }

        // The device itself, as the app on it behaves.
        tablet.vault.checkAccess()
        #expect(tablet.vault.state == .excluded)
        #expect(tablet.vault.missingSecret == .replacedElsewhere)
        #expect(LockReason(vault: tablet.vault) == .excluded, "It is told that it was excluded, not that a key is missing")
        #expect(await tablet.vault.unlock(password: "secret-34") == false)
        tablet.relaunch()
        #expect(await tablet.vault.unlock(password: "secret-34") == false)
        #expect(tablet.vault.cards().isEmpty)
        #expect(tablet.secrets.all() == heldSecrets)
    }

    @Test("A device that was excluded is sent nothing at a later replacement either, even when its record is put back")
    func excludedDeviceStaysOutOfLaterReplacements() async throws {
        let phone = try await makePhone()
        let tablet = try await join("Tablet", from: phone)
        try phone.acknowledge(tablet)
        let heldSecrets = tablet.secrets.all()
        let heldDeviceKey = try #require(tablet.keys.load())
        let oldRecord = try #require(storedRecords().first)
        let oldSecret = try #require(heldSecrets.first)
        let oldKey = try #require(VaultCrypto.unwrap(oldRecord, password: "secret-12", secret: oldSecret))
        let tabletItem = "device." + tablet.id.uuidString
        let tabletRecord: Data = try manager.genericItems.fetchItem(key: tabletItem)
        #expect(await phone.vault.exclude(deviceID: tablet.id, .unknown(newPassword: "secret-34")) == .excluded)

        // The holder puts the tablet's record back as it was, takes away the note that it is excluded,
        // and adds a device of their own for the user to exclude.
        try manager.genericItems.saveItem(item: tabletRecord, key: tabletItem, synchronize: false)
        try manager.genericItems.deleteItem(key: "revoked." + tablet.id.uuidString)
        let planted = DeviceRecord(
            id: UUID(), name: "Intruder", kind: .phone, publicKey: try DeviceKey().publicKey, addedAt: .now, lastSeenAt: .now)
        try KeychainAccessor(keychainManager: manager).save(device: planted, sync: false, keyID: oldRecord.id, key: oldKey)
        phone.vault.moveEntriesToWriteKey()
        phone.vault.refreshDevices()

        #expect(Set(phone.vault.unacknowledgedDevices.map(\.id)) == [tablet.id, planted.id], "The record that came back is not passed over")
        #expect(opens(oldKey, itemID: tabletItem), "It is not moved to the new key")
        #expect(phone.vault.remainingDevices(afterExcluding: planted.id).keepingAccess.isEmpty)

        #expect(await phone.vault.exclude(deviceID: planted.id, .unknown(newPassword: "secret-56")) == .excluded)
        try phone.vault.save(Card.amex)

        #expect(itemKeys.contains(envelopeKey(tablet)) == false)
        let opened = try storedEnvelopes().compactMap { heldDeviceKey.open($0, for: $0.deviceID) }
        #expect(opened.isEmpty)
        for password in ["secret-56", "secret-34", "secret-12"] {
            #expect(VaultCrypto.unwrapAll(storedRecords(), password: password, secrets: heldSecrets + opened).isEmpty)
        }
        tablet.vault.checkAccess()
        #expect(tablet.vault.missingSecret == .replacedElsewhere)
        #expect(await tablet.vault.unlock(password: "secret-56") == false)
        #expect(tablet.vault.cards().isEmpty)
        #expect(tablet.secrets.all() == heldSecrets)
    }

    @Test("A record of an excluded device that turns up again is shown as excluded and cannot be confirmed, whichever way it was excluded",
          arguments: [true, false])
    func excludedRecordCannotBeConfirmed(asUnknown: Bool) async throws {
        let phone = try await makePhone()
        let tablet = try await join("Tablet", from: phone)
        try phone.acknowledge(tablet)
        let tabletItem = "device." + tablet.id.uuidString
        let tabletRecord: Data = try manager.genericItems.fetchItem(key: tabletItem)
        let exclusion = asUnknown ? Vault.Exclusion.unknown(newPassword: "secret-34") : .noLongerUsed
        #expect(await phone.vault.exclude(deviceID: tablet.id, exclusion) == .excluded)
        #expect(phone.vault.devices().map(\.id) == [phone.id])

        try manager.genericItems.saveItem(item: tabletRecord, key: tabletItem, synchronize: false)
        try manager.genericItems.deleteItem(key: "revoked." + tablet.id.uuidString)
        phone.vault.moveEntriesToWriteKey()
        phone.vault.refreshDevices()

        let back = try #require(phone.record(of: tablet))
        #expect(phone.vault.standing(of: back) == .excluded)
        #expect(phone.vault.unacknowledgedDevices == [back])
        #expect(HomeStatus(unacknowledged: phone.vault.unacknowledgedDevices, standing: phone.vault.standing(of:)) == .excludedDevice(back))
        phone.vault.acknowledge(back)
        #expect(phone.vault.standing(of: back) == .excluded)
        #expect(phone.vault.unacknowledgedDevices == [back])
        let remaining = phone.vault.remainingDevices(afterExcluding: UUID())
        #expect(remaining.keepingAccess.isEmpty)
        #expect(remaining.needingWords.isEmpty, "Nobody is told to give it the words")

        // The same key under another id is the same device to whoever holds its private half.
        var renamed = back
        renamed = DeviceRecord(
            id: UUID(), name: "Renamed", kind: back.kind, publicKey: back.publicKey, addedAt: back.addedAt, lastSeenAt: back.lastSeenAt)
        #expect(phone.vault.standing(of: renamed) == .excluded)

        // Excluding it again takes it off the list again.
        #expect(await phone.vault.exclude(deviceID: tablet.id, .noLongerUsed) == .excluded)
        #expect(phone.vault.unacknowledgedDevices.isEmpty)
    }

    @Test("A device that has seen another device's exclusion keeps to it when the note about it is taken away")
    func exclusionSeenElsewhereIsKept() async throws {
        let phone = try await makePhone()
        let tablet = try await join("Tablet", from: phone)
        let mac = try await join("Mac", from: phone)
        let tabletItem = "device." + tablet.id.uuidString
        let tabletRecord: Data = try manager.genericItems.fetchItem(key: tabletItem)
        #expect(mac.vault.standing(of: try #require(mac.record(of: tablet))) == .known)
        #expect(await phone.vault.exclude(deviceID: tablet.id, .noLongerUsed) == .excluded)
        mac.vault.checkAccess()

        try manager.genericItems.saveItem(item: tabletRecord, key: tabletItem, synchronize: false)
        try manager.genericItems.deleteItem(key: "revoked." + tablet.id.uuidString)
        mac.vault.refreshDevices()

        let back = try #require(mac.record(of: tablet))
        #expect(mac.vault.standing(of: back) == .excluded)
        #expect(mac.vault.unacknowledgedDevices == [back])
        #expect(await mac.vault.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        #expect(itemKeys.contains(envelopeKey(tablet)) == false)
        #expect(itemKeys.contains(envelopeKey(phone)), "The phone was there when the Mac joined, so it is sent the new secret")
    }

    @Test("A device that comes back after it was excluded is a new device with a new key pair, and can be confirmed as one")
    func excludedDeviceReturnsAsANewOne() async throws {
        let phone = try await makePhone()
        let tablet = try await join("Tablet", from: phone)
        try phone.acknowledge(tablet)
        let oldID = tablet.id
        let oldPublicKey = try #require(phone.record(of: tablet)).publicKey
        #expect(await phone.vault.exclude(deviceID: tablet.id, .noLongerUsed) == .excluded)

        tablet.vault.checkAccess()
        #expect(tablet.vault.state == .excluded)
        #expect(await tablet.vault.unlock(password: "secret-12"))

        #expect(tablet.id != oldID)
        let returned = try #require(phone.record(of: tablet))
        #expect(returned.publicKey != oldPublicKey)
        #expect(tablet.keys.load()?.publicKey == returned.publicKey)
        #expect(phone.vault.standing(of: returned) == .new)
        phone.vault.acknowledge(returned)
        #expect(phone.vault.standing(of: returned) == .known)
        #expect(phone.vault.remainingDevices(afterExcluding: UUID()).keepingAccess == [returned])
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
        let changed = try #require(phone.record(of: mac))
        #expect(phone.vault.standing(of: changed) == .keyChanged)
        #expect(HomeStatus(unacknowledged: [changed], standing: phone.vault.standing(of:)) == .changedDevice(changed),
                "The overview says that a known device has changed, not that a new one has joined")
        #expect(HomeStatus(unacknowledged: [intruder], standing: phone.vault.standing(of:)) == .newDevice(intruder))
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

    /// A Mac whose user has agreed to take over whatever vault is found, after the holder of an excluded device
    /// swapped the record the Mac would have followed for one of their own. It holds no pin from then on.
    private func macThatAcceptedADifferentVault() async throws -> (
        phone: Device, mac: Device, genuineRecord: VaultKeyRecord, genuineEnvelope: Data,
        holderRecord: VaultKeyRecord, holderKey: SymmetricKey) {
        let phone = try await makePhone()
        let mac = try await join("Mac", from: phone)
        try phone.acknowledge(mac)
        let macRecord = try #require(phone.record(of: mac))
        // The holder has the first secret and the first password.
        let firstSecret = try #require(mac.secrets.all().first)
        mac.vault.lock()
        #expect(await phone.vault.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        try phone.vault.save(Card.amex)
        let genuineEnvelope: Data = try manager.genericItems.fetchItem(key: envelopeKey(mac))
        let genuineRecord = try #require(storedRecords().first)

        let holderSecret = VaultSecret()
        let holderKey = SymmetricKey(size: .bits256)
        let swapped = try VaultCrypto.makeRecord(
            id: genuineRecord.id, password: "secret-12", secret: holderSecret, dataKey: holderKey, iterations: 10)
        let holderEnvelope = try JSONEncoder().encode(
            DeviceKey.seal(holderSecret, for: mac.id, publicKey: macRecord.publicKey, keyID: genuineRecord.id))
        try KeychainAccessor(keychainManager: manager).save(record: swapped, sync: false)
        try manager.genericItems.saveItem(item: holderEnvelope, key: envelopeKey(mac), synchronize: false)
        mac.relaunch()
        #expect(await mac.vault.unlock(password: "secret-12") == false)
        #expect(mac.vault.foundDifferentVault)
        mac.vault.acceptDifferentVault()
        mac.storage.failedAttempts.reset()
        // A record of the holder's own, wrapped with the secret the Mac still holds from before.
        let holderRecord = try VaultCrypto.makeRecord(password: "secret-12", secret: firstSecret, dataKey: holderKey, iterations: 10)
        return (phone, mac, genuineRecord, genuineEnvelope, holderRecord, holderKey)
    }

    @Test("After the user agreed to take over a different vault, the holder's vault and envelope still open only with a password the holder knows")
    func envelopeAfterAcceptingADifferentVault() async throws {
        let found = try await macThatAcceptedADifferentVault()
        let mac = found.mac
        let heldByMac = Set(mac.secrets.all().map(\.id))

        // The swapped record and its envelope are still there. The new password, which the holder never had, opens neither.
        #expect(await mac.vault.unlock(password: "secret-34") == false)
        #expect(mac.vault.state == .locked)
        #expect(Set(mac.secrets.all().map(\.id)) == heldByMac, "A secret from an envelope is kept only once the password has opened a key with it")
        #expect(throws: VaultError.self) { try mac.vault.save(Card.discover) }

        // The genuine record and envelope next to a record of the holder's.
        try KeychainAccessor(keychainManager: manager).save(record: found.genuineRecord, sync: false)
        try KeychainAccessor(keychainManager: manager).save(record: found.holderRecord, sync: false)
        try manager.genericItems.saveItem(item: found.genuineEnvelope, key: envelopeKey(mac), synchronize: false)
        mac.relaunch()
        mac.storage.failedAttempts.reset()
        #expect(await mac.vault.unlock(password: "secret-34"))
        #expect(Set(mac.vault.cards()) == [Card.visa, Card.amex])
        #expect(mac.vault.secretToShow != nil)
        #expect(mac.vault.secretToShow == found.phone.vault.secretToShow)
        try mac.vault.save(Card.discover)
        #expect(opens(found.holderKey, itemID: Card.discover.id) == false)
    }

    @Test("An envelope that arrives while the password is being tried does not make the right password count as wrong")
    func envelopeArrivesWhileThePasswordIsTried() async throws {
        let phone = try await makePhone()
        let mac = try await join("Mac", from: phone)
        try phone.acknowledge(mac)
        mac.vault.lock()
        #expect(await phone.vault.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        let envelope: Data = try manager.genericItems.fetchItem(key: envelopeKey(mac))
        try manager.genericItems.deleteItem(key: envelopeKey(mac))
        mac.relaunch()
        #expect(mac.vault.missingSecret == .replacedElsewhere)

        mac.storage.watchReads { [manager, key = envelopeKey(mac)] read in
            if read == 2 {
                try? manager.genericItems.saveItem(item: envelope, key: key, synchronize: false)
            }
        }
        #expect(await mac.vault.unlock(password: "secret-34"))
        mac.storage.watchReads(nil)

        #expect(mac.vault.lockedOutUntil == nil)
        #expect(mac.storage.failedAttempts.load().count == 0, "Nothing was counted as a wrong password")
        #expect(mac.vault.cards() == [Card.visa])
        #expect(mac.vault.secretToShow != nil)
        #expect(mac.vault.secretToShow == phone.vault.secretToShow)
    }

    @Test("An envelope that is taken away while the password is being tried does not leave the vault open without its secret")
    func envelopeVanishesWhileThePasswordIsTried() async throws {
        let found = try await macThatAcceptedADifferentVault()
        let mac = found.mac
        try KeychainAccessor(keychainManager: manager).save(record: found.genuineRecord, sync: false)
        try KeychainAccessor(keychainManager: manager).save(record: found.holderRecord, sync: false)
        try manager.genericItems.saveItem(item: found.genuineEnvelope, key: envelopeKey(mac), synchronize: false)
        mac.relaunch()
        mac.storage.failedAttempts.reset()
        let heldByMac = Set(mac.secrets.all().map(\.id))

        mac.storage.watchReads { [manager, key = envelopeKey(mac)] read in
            if read == 2 {
                try? manager.genericItems.deleteItem(key: key)
            }
        }
        let opened = await mac.vault.unlock(password: "secret-34")
        mac.storage.watchReads(nil)

        #expect(opened == false)
        #expect(mac.vault.state == .locked)
        #expect(Set(mac.secrets.all().map(\.id)) == heldByMac)

        try manager.genericItems.saveItem(item: found.genuineEnvelope, key: envelopeKey(mac), synchronize: false)
        mac.storage.failedAttempts.reset()
        mac.vault.refreshLockout()
        #expect(await mac.vault.unlock(password: "secret-34"))
        #expect(mac.vault.secretToShow != nil)
        #expect(mac.vault.secretToShow == found.phone.vault.secretToShow)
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

    /// What has to hold wherever a replacement stopped: both devices open what is stored, the one with the
    /// old password or the new, the other with the same, and neither needs the words. True when it is the new one.
    private func expectBothOpen(_ phone: Device, _ mac: Device, _ stop: String) async throws -> Bool {
        let records = storedRecords()
        #expect(!records.isEmpty, "\(stop)")
        #expect(records.allSatisfy { record in phone.secrets.all().contains { $0.id == record.secretID } },
                "The device that replaces holds the secret of every stored record, \(stop)")
        phone.relaunch()
        #expect(phone.vault.missingSecret == nil, "\(stop)")
        let oldOpens = await phone.vault.unlock(password: "secret-12")
        let newOpens = oldOpens ? false : await phone.vault.unlock(password: "secret-34")
        #expect(oldOpens || newOpens, "\(stop)")
        #expect(phone.vault.secretToShow != nil, "\(stop)")
        #expect(phone.vault.cards() == [Card.visa], "\(stop)")
        try phone.vault.save(Card.amex)

        mac.relaunch()
        #expect(mac.vault.missingSecret == nil, "\(stop)")
        #expect(await mac.vault.unlock(password: oldOpens ? "secret-34" : "secret-12") == false)
        #expect(await mac.vault.unlock(password: oldOpens ? "secret-12" : "secret-34"), "\(stop)")
        #expect(Set(mac.vault.cards()) == [Card.visa, Card.amex], "\(stop)")
        return newOpens
    }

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

            let newOpens = try await expectBothOpen(phone, mac, "after \(writes) writes")
            if completed {
                #expect(result == .excluded)
                #expect(newOpens)
            }
            writes += 1
        }
        #expect(writes > 12, "The replacement is many writes to the keychain and to what the device remembers, each of which was a place to stop")
    }

    @Test("Whichever write is stored and then reported as failed, the device keeps the secret of the record that is stored")
    func failureAfterEveryWrite() async throws {
        var completed = false
        var writes = 0
        var results: [Vault.ExclusionResult] = []
        while !completed {
            try manager.wipeKeychain()
            let phone = try await makePhone()
            let mac = try await join("Mac", from: phone)
            try phone.acknowledge(mac)
            mac.vault.lock()
            let failure = phone.failLate(atWrite: writes)

            results.append(await phone.vault.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")))
            completed = !failure.hasHappened
            phone.recover()

            let newOpens = try await expectBothOpen(phone, mac, "with write \(writes) reported as failed")
            #expect(newOpens == (results.last != .nothingChanged), "What the device reports is what happened, with write \(writes) reported as failed")
            writes += 1
        }
        #expect(results.last == .excluded)
        #expect(results.contains(.nothingChanged) && results.dropLast().contains { $0 != .nothingChanged },
                "Some of the writes came before the new record and some with or after it")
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

@Suite("The device's key pair")
struct DeviceKeyStoreTests {
    @Test("A key that could not be read is not replaced by a new one")
    func failedReadKeepsTheKey() {
        var stored: [DeviceKey] = []
        #expect(throws: KeychainError.io) {
            try DeviceKeyStore.loadOrCreate(read: { throw KeychainError.io }, store: { stored.append($0) })
        }
        #expect(stored.isEmpty)
    }

    @Test("A new key is made when none is stored, and when what is stored is not a key")
    func missingKeyIsMade() throws {
        for read in [{ throw KeychainError.itemNotFound }, { Data("not a key".utf8) }] as [() throws -> Data] {
            var stored: [DeviceKey] = []
            let key = try DeviceKeyStore.loadOrCreate(read: read, store: { stored.append($0) })
            #expect(stored.map(\.publicKey) == [key.publicKey])
        }
    }

    @Test("A stored key is the one that is used")
    func storedKeyIsUsed() throws {
        let existing = try DeviceKey()
        var stored: [DeviceKey] = []
        let key = try DeviceKeyStore.loadOrCreate(read: { existing.stored }, store: { stored.append($0) })
        #expect(key.publicKey == existing.publicKey)
        #expect(stored.isEmpty)
    }
}
