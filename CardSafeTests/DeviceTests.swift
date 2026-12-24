import CryptoKit
import Foundation
import KeychainManager
import Testing
@testable import CardSafe

/// Two devices are two vaults over the same keychain items, each with its own defaults.
@Suite("Devices", .serialized)
@MainActor
final class DeviceTests {
    private let manager = KeychainManager(serviceName: "DeviceTests", accessGroup: nil)
    private let storage: KeychainAccessor
    private var clock = Date(timeIntervalSince1970: 1_000_000)

    init() {
        try? manager.wipeKeychain()
        storage = KeychainAccessor(keychainManager: manager, biometricKeys: BiometricKeyStore(service: "DeviceTests.biometric"),
                                  failedAttempts: FailedAttemptStore(service: "DeviceTests.attempts"))
        storage.failedAttempts.reset()
    }

    deinit {
        try? manager.wipeKeychain()
        storage.failedAttempts.reset()
    }

    private func makeDefaults() -> UserDefaults {
        let name = "DeviceTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func makeVault(_ name: String, kind: DeviceKind = .phone, defaults: UserDefaults? = nil) -> Vault {
        Vault(storage: storage, iterations: 10, syncEnabled: { false }, defaults: defaults ?? makeDefaults(),
              device: { DeviceDescription(name: name, kind: kind) }, now: { [unowned self] in clock })
    }

    /// A phone that created the vault and a tablet that joined it, both unlocked.
    private func makePair() async -> (phone: Vault, tablet: Vault) {
        let phone = makeVault("Phone")
        _ = await phone.createPassword("secret-12")
        clock += 60
        let tablet = makeVault("Tablet", kind: .tablet)
        _ = await tablet.unlock(password: "secret-12")
        return (phone, tablet)
    }

    private var note: SecureNote {
        SecureNote(id: "note.1", title: "Wallet", category: .recoveryKey, content: "apfel birne", updatedAt: Date(timeIntervalSince1970: 1_000))
    }

    // MARK: - Registry

    @Test("A device is listed once it has opened the vault, not before")
    func deviceAppearsAfterUnlock() async {
        let phone = makeVault("Phone")
        _ = await phone.createPassword("secret-12")
        let tablet = makeVault("Tablet", kind: .tablet)
        #expect(phone.devices().map(\.name) == ["Phone"])

        #expect(await tablet.unlock(password: "secret-12"))

        #expect(Set(phone.devices().map(\.name)) == ["Phone", "Tablet"])
        #expect(phone.devices().first { $0.name == "Tablet" }?.kind == .tablet)
    }

    @Test("Each device lists itself first and the others by when they were last seen")
    func ownDeviceComesFirst() async {
        let (phone, tablet) = await makePair()
        clock += 60
        let mac = makeVault("Mac", kind: .mac)
        _ = await mac.unlock(password: "secret-12")

        #expect(phone.devices().map(\.name) == ["Phone", "Mac", "Tablet"])
        #expect(tablet.devices().map(\.name) == ["Tablet", "Mac", "Phone"])
        #expect(phone.devices().first?.id == phone.thisDeviceID)
        #expect(tablet.devices().first?.id == tablet.thisDeviceID)
    }

    @Test("The device list is empty while locked")
    func noDevicesWhileLocked() async {
        let (phone, _) = await makePair()

        phone.lock()

        #expect(phone.devices().isEmpty)
        #expect(phone.unacknowledgedDevices.isEmpty)
    }

    @Test("A chosen name wins over the device's own and is kept by the next launch")
    func renamePersists() async {
        let defaults = makeDefaults()
        let phone = makeVault("Phone", defaults: defaults)
        _ = await phone.createPassword("secret-12")

        phone.renameThisDevice("  Work phone ")
        #expect(phone.devices().map(\.name) == ["Work phone"])

        let relaunched = makeVault("Phone", defaults: defaults)
        #expect(await relaunched.unlock(password: "secret-12"))
        #expect(relaunched.devices().map(\.name) == ["Work phone"])
        #expect(relaunched.thisDeviceID == phone.thisDeviceID)

        relaunched.renameThisDevice("")
        #expect(relaunched.devices().map(\.name) == ["Phone"])
    }

    @Test("The time a device was last seen is refreshed at most once an hour")
    func lastSeenIsNotRewrittenWithinTheHour() async {
        let phone = makeVault("Phone")
        _ = await phone.createPassword("secret-12")
        let added = clock

        clock += 59 * 60
        phone.lock()
        _ = await phone.unlock(password: "secret-12")
        #expect(phone.devices().first?.lastSeenAt == added)

        clock += 2 * 60
        phone.lock()
        _ = await phone.unlock(password: "secret-12")
        #expect(phone.devices().first?.lastSeenAt == clock)
        #expect(phone.devices().first?.addedAt == added)
    }

    @Test("A device kind from a newer version shows up as an unspecified device")
    func unknownKind() throws {
        let json = Data(#"{"id":"7F0F5E0A-3B0B-4C55-9E4C-0C6B6E1D2A11","name":"Glasses","kind":"headset","addedAt":0,"lastSeenAt":0}"#.utf8)

        #expect(try JSONDecoder().decode(DeviceRecord.self, from: json).kind == .other)
    }

    // MARK: - New devices

    @Test("A device that joins later is reported on the others until it is acknowledged")
    func unacknowledgedDevices() async {
        let (phone, tablet) = await makePair()
        #expect(phone.unacknowledgedDevices.isEmpty)

        phone.refreshDevices()
        #expect(phone.unacknowledgedDevices.map(\.name) == ["Tablet"])
        #expect(tablet.unacknowledgedDevices.isEmpty)

        phone.acknowledge(tablet.thisDeviceID)
        #expect(phone.unacknowledgedDevices.isEmpty)
        phone.lock()
        _ = await phone.unlock(password: "secret-12")
        #expect(phone.unacknowledgedDevices.isEmpty)
    }

    // MARK: - Excluding

    @Test("A device cannot exclude itself, and nothing can be excluded while locked")
    func excludeIsRefused() async {
        let (phone, tablet) = await makePair()

        #expect(await phone.exclude(deviceID: phone.thisDeviceID, .noLongerUsed) == .nothingChanged)
        phone.lock()
        #expect(await phone.exclude(deviceID: tablet.thisDeviceID, .noLongerUsed) == .nothingChanged)

        tablet.checkAccess()
        #expect(tablet.state == .unlocked)
    }

    @Test("A device excluded as no longer used is shut out and returns with the password as a new device")
    func excludeNoLongerUsed() async throws {
        let (phone, tablet) = await makePair()
        try phone.save(Card.visa)
        phone.acknowledge(tablet.thisDeviceID)
        let excludedID = tablet.thisDeviceID

        #expect(await phone.exclude(deviceID: excludedID, .noLongerUsed) == .excluded)
        #expect(phone.devices().map(\.name) == ["Phone"])
        #expect(tablet.state == .unlocked)

        tablet.checkAccess()
        #expect(tablet.state == .excluded)
        #expect(tablet.cards().isEmpty)
        #expect(tablet.passwordChangedElsewhere == false)

        #expect(await tablet.unlock(password: "wrong-one") == false)
        #expect(tablet.state == .excluded)
        #expect(await tablet.unlock(password: "secret-12"))
        #expect(tablet.state == .unlocked)
        #expect(tablet.thisDeviceID != excludedID)
        #expect(tablet.cards() == [Card.visa])
        tablet.checkAccess()
        #expect(tablet.state == .unlocked)

        phone.refreshDevices()
        #expect(phone.unacknowledgedDevices.map(\.id) == [tablet.thisDeviceID])
    }

    @Test("Renaming does not bring an excluded device back without the password")
    func renameWhileExcluded() async {
        let (phone, tablet) = await makePair()
        #expect(await phone.exclude(deviceID: tablet.thisDeviceID, .noLongerUsed) == .excluded)

        tablet.renameThisDevice("Back again")

        #expect(tablet.state == .excluded)
        #expect(phone.devices().map(\.name) == ["Phone"])
    }

    @Test("An excluded device finds out at its next launch")
    func excludedAtLaunch() async {
        let defaults = makeDefaults()
        let phone = makeVault("Phone")
        _ = await phone.createPassword("secret-12")
        let tablet = makeVault("Tablet", defaults: defaults)
        _ = await tablet.unlock(password: "secret-12")

        #expect(await phone.exclude(deviceID: tablet.thisDeviceID, .noLongerUsed) == .excluded)

        #expect(makeVault("Tablet", defaults: defaults).state == .excluded)
    }

    @Test("Excluding an unknown device replaces the password and the key without losing an entry")
    func excludeUnknownRotates() async throws {
        let (phone, tablet) = await makePair()
        try phone.save(Card.visa)
        try tablet.save(Card.amex)
        try phone.save(note)
        let oldKeyIDs = Set(storage.vaultRecords().map(\.id))

        #expect(await phone.exclude(deviceID: tablet.thisDeviceID, .unknown(newPassword: "1234567")) == .nothingChanged)
        #expect(await phone.exclude(deviceID: tablet.thisDeviceID, .unknown(newPassword: "secret-34")) == .excluded)

        #expect(storage.vaultRecords().count == 1)
        #expect(oldKeyIDs.isDisjoint(with: storage.vaultRecords().map(\.id)))
        #expect(Set(phone.cards()) == [Card.visa, Card.amex])
        #expect(phone.notes() == [note])
        #expect(phone.devices().map(\.name) == ["Phone"])
        try phone.save(Card.discover)

        tablet.checkAccess()
        #expect(tablet.state == .excluded)
        #expect(await tablet.unlock(password: "secret-12") == false)
        #expect(tablet.state == .excluded)

        phone.lock()
        #expect(await phone.unlock(password: "secret-12") == false)
        #expect(await phone.unlock(password: "secret-34"))
        #expect(Set(phone.cards()) == [Card.visa, Card.amex, Card.discover])
        #expect(phone.notes() == [note])
        #expect(phone.devices().map(\.name) == ["Phone"])
    }

    @Test("Nothing stays readable with the replaced key")
    func replacedKeyReadsNothing() async throws {
        let (phone, tablet) = await makePair()
        try phone.save(Card.visa)
        try phone.save(note)
        let record = try #require(storage.vaultRecords().first)
        let oldKey = try #require(VaultCrypto.unwrap(record, password: "secret-12"))

        #expect(await phone.exclude(deviceID: tablet.thisDeviceID, .unknown(newPassword: "secret-34")) == .excluded)

        #expect(storage.getAllCards(keys: [record.id: oldKey], newCardsKeyID: record.id, sync: false).isEmpty)
        #expect(storage.getAllNotes(keys: [record.id: oldKey]).isEmpty)
        #expect(storage.deviceRecords(keys: [record.id: oldKey]).isEmpty)
    }

    @Test("A rotation that stopped after its first step is finished by the next unlock")
    func interruptedRotationIsFinished() async throws {
        let defaults = makeDefaults()
        let phone = makeVault("Phone", defaults: defaults)
        _ = await phone.createPassword("secret-12")
        try phone.save(Card.visa)
        try phone.save(note)

        #expect(await phone.beginRotation(newPassword: "secret-34"))
        #expect(storage.vaultRecords().count == 2)

        let relaunched = makeVault("Phone", defaults: defaults)
        #expect(await relaunched.unlock(password: "secret-12") == false)
        #expect(await relaunched.unlock(password: "secret-34"))

        let records = storage.vaultRecords()
        #expect(records.count == 1)
        #expect(relaunched.cards() == [Card.visa])
        #expect(relaunched.notes() == [note])
        #expect(relaunched.devices().map(\.name) == ["Phone"])
        let record = try #require(records.first)
        let key = try #require(VaultCrypto.unwrap(record, password: "secret-34"))
        #expect(storage.getAllCards(keys: [record.id: key], newCardsKeyID: record.id, sync: false) == [Card.visa])
    }

    @Test("A rotation begun on one device can be finished by another")
    func rotationIsFinishedByAnotherDevice() async throws {
        let (phone, tablet) = await makePair()
        try phone.save(Card.visa)

        #expect(await phone.beginRotation(newPassword: "secret-34"))
        tablet.lock()
        #expect(await tablet.unlock(password: "secret-34"))

        #expect(storage.vaultRecords().count == 1)
        #expect(tablet.cards() == [Card.visa])
        try tablet.save(Card.amex)
        #expect(Set(phone.cards()) == [Card.visa, Card.amex])
    }

    @Test("A device still holding the replaced key is locked and told that the password changed")
    func staleKeysLockTheOtherDevice() async throws {
        let (phone, tablet) = await makePair()
        let mac = makeVault("Mac", kind: .mac)
        _ = await mac.unlock(password: "secret-12")
        try phone.save(Card.visa)
        mac.checkAccess()
        #expect(mac.state == .unlocked)
        #expect(mac.passwordChangedElsewhere == false)

        #expect(await phone.exclude(deviceID: tablet.thisDeviceID, .unknown(newPassword: "secret-34")) == .excluded)

        mac.checkAccess()
        #expect(mac.state == .locked)
        #expect(mac.passwordChangedElsewhere)
        #expect(await mac.unlock(password: "secret-12") == false)
        #expect(mac.passwordChangedElsewhere)
        #expect(await mac.unlock(password: "secret-34"))
        #expect(mac.passwordChangedElsewhere == false)
        #expect(mac.cards() == [Card.visa])
        #expect(Set(mac.devices().map(\.name)) == ["Phone", "Mac"])
    }

    @Test("A device still holding the replaced key cannot overwrite an entry with it")
    func staleKeysCannotSave() async throws {
        let (phone, tablet) = await makePair()
        let mac = makeVault("Mac", kind: .mac)
        _ = await mac.unlock(password: "secret-12")
        try phone.save(Card.visa)
        #expect(await phone.exclude(deviceID: tablet.thisDeviceID, .unknown(newPassword: "secret-34")) == .excluded)

        #expect(throws: VaultError.self) { try mac.save(Card.visa) }

        #expect(mac.state == .locked)
        #expect(phone.cards() == [Card.visa])
    }

    @Test("A plain password change leaves the other devices unlocked")
    func passwordChangeDoesNotLockOthers() async throws {
        let (phone, tablet) = await makePair()

        #expect(await phone.changePassword(to: "secret-34"))

        tablet.checkAccess()
        #expect(tablet.state == .unlocked)
        #expect(tablet.passwordChangedElsewhere == false)
    }

    // MARK: - Compatibility

    @Test("Key records and cards written by the previous version still open and take part in a rotation")
    func previousVersionItems() async throws {
        let keyID = UUID()
        let key = SymmetricKey(size: .bits256)
        let record = try VaultCrypto.makeRecord(id: keyID, password: "secret-12", dataKey: key, iterations: 10)
        let fields = try #require(try JSONSerialization.jsonObject(with: try JSONEncoder().encode(record)) as? [String: Any])
        #expect(Set(fields.keys) == ["id", "salt", "iterations", "wrappedKey"])
        try manager.genericItems.saveItem(
            item: try JSONSerialization.data(withJSONObject: fields), key: "vaultKey." + keyID.uuidString, synchronize: false)
        try storage.save(card: Card.visa, sync: false, keyID: keyID, key: key)
        try manager.genericItems.saveItem(item: try JSONEncoder().encode(Card.mastercard), key: Card.mastercard.id, synchronize: false)

        let phone = makeVault("Phone")
        #expect(phone.state == .locked)
        #expect(await phone.unlock(password: "secret-12"))
        #expect(Set(phone.cards()) == [Card.visa, Card.mastercard])
        #expect(phone.devices().map(\.name) == ["Phone"])

        #expect(await phone.exclude(deviceID: UUID(), .unknown(newPassword: "secret-34")) == .excluded)
        phone.lock()
        #expect(await phone.unlock(password: "secret-34"))
        #expect(Set(phone.cards()) == [Card.visa, Card.mastercard])
        #expect(storage.vaultRecords().count == 1)
        #expect(storage.vaultRecords().map(\.id).contains(keyID) == false)
    }

    @Test("Wiping forgets this device's id, its name and the devices it knew")
    func wipeForgetsTheDevice() async {
        let defaults = makeDefaults()
        let phone = makeVault("Phone", defaults: defaults)
        _ = await phone.createPassword("secret-12")
        phone.renameThisDevice("Work phone")
        let id = phone.thisDeviceID

        phone.wipe()

        #expect(await phone.createPassword("secret-12"))
        #expect(phone.thisDeviceID != id)
        #expect(phone.devices().map(\.name) == ["Phone"])
        #expect(phone.unacknowledgedDevices.isEmpty)
    }
}
