import CryptoKit
import Foundation
import KeychainManager
import Testing
@testable import CardSafe

/// Lets a test stop the vault where a crash would.
private final class InterruptedStorage: KeychainAccessor {
    var failsStoring: (String) -> Bool = { _ in false }
    var keepsKeyRecords = false

    override func store<T: Encodable>(_ item: T, key: String, sync: Bool) throws {
        if failsStoring(key) {
            throw KeychainError.io
        }
        try super.store(item, key: key, sync: sync)
    }

    override func deleteRecord(id: UUID) {
        if !keepsKeyRecords {
            super.deleteRecord(id: id)
        }
    }

    func resume() {
        failsStoring = { _ in false }
        keepsKeyRecords = false
    }
}

/// Two devices that each set up a vault before the other's had reached it. The keychain items are the ones
/// iCloud carries, so both work on the same. Everything else is each device's own: its secret, its password,
/// its key pair, its defaults and its count of wrong passwords.
/// The phone is the device whose key has the lower id, so its vault is the one a join leaves, unless a test asks
/// for the other way round.
@Suite("Two vaults in one keychain", .serialized)
@MainActor
final class SeparateVaultTests {
    enum CrashPoint: CaseIterable {
        case whilePuttingTheKeyAway
        case whileSigningTheHandover
        case beforeTheOtherRecordGoes
    }

    /// One device with what it alone holds.
    private struct Device {
        let name: String
        var password: String
        let storage: InterruptedStorage
        let defaults: UserDefaults
        let card: Card
    }

    private let manager = KeychainManager(serviceName: "SeparateVaultTests", accessGroup: nil)
    private var phone: Device
    private var tablet: Device
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    private let day: TimeInterval = 24 * 3600

    init() {
        func device(_ name: String, password: String, card: Card) -> Device {
            let service = "SeparateVaultTests." + name
            let storage = InterruptedStorage(
                keychainManager: KeychainManager(serviceName: "SeparateVaultTests", accessGroup: nil),
                biometricKeys: BiometricKeyStore(service: service + ".biometric"),
                failedAttempts: FailedAttemptStore(service: service + ".attempts"),
                secret: VaultSecretStore(service: service + ".secret"), deviceKey: DeviceKeyStore(service: service + ".deviceKey"))
            let suite = service + "." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            defaults.removePersistentDomain(forName: suite)
            return Device(name: name, password: password, storage: storage, defaults: defaults, card: card)
        }
        phone = device("Phone", password: "phone-pass-12", card: .visa)
        tablet = device("Tablet", password: "tablet-pass-34", card: .amex)
        cleanUp()
    }

    deinit {
        try? manager.wipeKeychain()
        for device in [phone, tablet] {
            device.storage.failedAttempts.reset()
            device.storage.secret.delete()
            device.storage.deviceKey.delete()
        }
    }

    private func cleanUp() {
        try? manager.wipeKeychain()
        for device in [phone, tablet] {
            device.storage.failedAttempts.reset()
            device.storage.secret.delete()
            device.storage.deviceKey.delete()
        }
    }

    /// The vault of a device as the app has it after a launch.
    private func launch(_ device: Device, assumingSheet: Bool = true) -> Vault {
        Vault(storage: device.storage, iterations: 10, syncEnabled: { false }, defaults: device.defaults,
              device: { DeviceDescription(name: device.name, kind: .phone) }, now: { [unowned self] in clock },
              recoveryPositions: { [2, 9, 17] }, assumesRecoverySheet: assumingSheet)
    }

    private func items() -> [String: Data] {
        var copy: [String: Data] = [:]
        for itemKey in manager.genericItems.allKeys() {
            copy[itemKey] = try? manager.genericItems.fetchItem(key: itemKey)
        }
        return copy
    }

    private func put(_ copy: [String: Data]) throws {
        for (itemKey, data) in copy {
            try manager.genericItems.saveItem(item: data, key: itemKey, synchronize: false)
        }
    }

    private func itemKeys(_ prefix: String) -> [String] {
        manager.genericItems.allKeys().filter { $0.hasPrefix(prefix) }
    }

    /// Each device sets up its vault with one card while the other's is not there, and then both meet.
    /// The ids of their keys are random, so the two are named once it is known whose is the lower one.
    private func makeSeparateVaults(phoneRemains: Bool = true, assumingSheets: Bool = true) async throws -> (phone: Vault, tablet: Vault) {
        var phoneVault = launch(phone, assumingSheet: assumingSheets)
        #expect(await phoneVault.createPassword(phone.password))
        try phoneVault.save(phone.card)
        let phoneItems = items()
        try manager.wipeKeychain()
        var tabletVault = launch(tablet, assumingSheet: assumingSheets)
        #expect(await tabletVault.createPassword(tablet.password))
        try tabletVault.save(tablet.card)
        try put(phoneItems)
        if (try keyID(of: phone).uuidString < keyID(of: tablet).uuidString) != phoneRemains {
            swap(&phone, &tablet)
            swap(&phoneVault, &tabletVault)
        }
        phoneVault.checkAccess()
        tabletVault.checkAccess()
        return (phoneVault, tabletVault)
    }

    private func dataKey(of device: Device) throws -> DataKey {
        let secret = try #require(device.storage.secret.all().first)
        let record = try #require(device.storage.vaultRecords().first { $0.secretID == secret.id })
        return DataKey(id: record.id, key: try #require(VaultCrypto.unwrap(record, password: device.password, secret: secret)))
    }

    private func deviceRecord(of device: Device, in vault: Vault) throws -> DeviceRecord {
        try #require(vault.devices().first { $0.name == device.name })
    }

    private func phrase(of device: Device) throws -> String {
        try #require(device.storage.secret.all().first).phrase
    }

    private func keyID(of device: Device) throws -> UUID {
        let secretID = try #require(device.storage.secret.all().first).id
        return try #require(device.storage.vaultRecords().first { $0.secretID == secretID }).id
    }

    private func status(of vault: Vault) -> HomeStatus {
        HomeStatus(unacknowledged: vault.unacknowledgedDevices, standing: vault.standing(of:), separateVaults: vault.separateVaults)
    }

    /// The device of the given vault joins the other device's vault with its own, as the user does it in the flow.
    private func join(_ vault: Vault, with other: Device, password: String? = nil) async throws -> Vault.JoinRejection? {
        let secret = try vault.secret(ofSeparateVault: try phrase(of: other)).get()
        return await vault.join(vaultWith: secret, password: password ?? other.password)
    }

    // MARK: - Finding the other vault

    @Test("Each of two devices that set up a vault of its own is told that a second one lies here")
    func bothAreTold() async throws {
        let (phoneVault, tabletVault) = try await makeSeparateVaults()
        let (phoneKey, tabletKey) = (try keyID(of: phone), try keyID(of: tablet))

        #expect(phoneVault.state == .unlocked)
        #expect(phoneVault.separateVaults.map(\.keyID) == [tabletKey])
        #expect(tabletVault.separateVaults.map(\.keyID) == [phoneKey])
        #expect(status(of: phoneVault) == .separateVault(try #require(phoneVault.separateVaults.first)))
        #expect(phoneVault.separateVaults.map(\.remainsAfterJoin) == [false], "The phone's vault is the one a join leaves")
        #expect(tabletVault.separateVaults.map(\.remainsAfterJoin) == [true], "And the tablet says the same of it")
        #expect(phoneVault.cards() == [phone.card])
        #expect(tabletVault.cards() == [tablet.card])

        phoneVault.lock()
        #expect(phoneVault.separateVaults.isEmpty, "A shut vault cannot tell what it could read")
        #expect(await phoneVault.unlock(password: phone.password))
        #expect(phoneVault.separateVaults.map(\.keyID) == [tabletKey])
    }

    @Test("A device whose vault is the only one is told nothing")
    func aloneIsQuiet() async throws {
        let vault = launch(phone)
        #expect(await vault.createPassword(phone.password))
        try vault.save(phone.card)
        vault.checkAccess()

        #expect(vault.separateVaults.isEmpty)
        #expect(status(of: vault) == .allQuiet)
    }

    @Test("A second vault arrives while the app is open and is found at the next look")
    func arrivesWhileOpen() async throws {
        let phoneVault = launch(phone)
        #expect(await phoneVault.createPassword(phone.password))
        let phoneItems = items()
        try manager.wipeKeychain()
        #expect(await launch(tablet).createPassword(tablet.password))
        let tabletItems = items()
        try manager.wipeKeychain()
        try put(phoneItems)
        phoneVault.checkAccess()
        #expect(phoneVault.separateVaults.isEmpty)

        try put(tabletItems)
        phoneVault.checkAccess()

        #expect(phoneVault.state == .unlocked)
        #expect(phoneVault.separateVaults.count == 1)
    }

    @Test("A device nobody has confirmed is reported before the second vault")
    func unknownDeviceComesFirst() async throws {
        let (phoneVault, _) = try await makeSeparateVaults()
        let stranger = DeviceRecord(
            id: UUID(), name: "Stranger", kind: .phone, publicKey: try DeviceKey().publicKey, addedAt: clock, lastSeenAt: clock)

        let status = HomeStatus(unacknowledged: [stranger], standing: phoneVault.standing(of:), separateVaults: phoneVault.separateVaults)

        #expect(status == .newDevice(stranger))
    }

    // MARK: - Not knowing it

    @Test("A second vault the user does not know is no longer reported on this device, and nothing of it is deleted")
    func ignoringHidesTheNotice() async throws {
        let (phoneVault, tabletVault) = try await makeSeparateVaults()
        let before = items()

        phoneVault.ignore(try #require(phoneVault.separateVaults.first))

        #expect(status(of: phoneVault) == .allQuiet)
        #expect(phoneVault.separateVaults.map(\.isIgnored) == [true], "It is still known to be there, for the warning before a reset")
        #expect(items() == before)
        tabletVault.checkAccess()
        #expect(tabletVault.cards() == [tablet.card])
        #expect(status(of: tabletVault) != .allQuiet, "The other device goes on reporting it")

        let relaunched = launch(phone)
        #expect(await relaunched.unlock(password: phone.password))
        #expect(status(of: relaunched) == .allQuiet)
        #expect(try await join(relaunched, with: tablet) == nil, "It can still be joined")
    }

    // MARK: - Joining

    @Test("Whichever device joins, the vault whose key has the lower id remains and holds the entries of both", arguments: [true, false])
    func sameVaultRemains(phoneJoins: Bool) async throws {
        let (phoneVault, tabletVault) = try await makeSeparateVaults()
        let phoneKey = try keyID(of: phone)
        let phoneSecret = try #require(phone.storage.secret.all().first)
        let (joiner, own, other) = phoneJoins ? (phoneVault, phone, tablet) : (tabletVault, tablet, phone)

        #expect(try await join(joiner, with: other) == nil)

        #expect(joiner.state == .unlocked)
        #expect(Set(joiner.cards()) == [phone.card, tablet.card])
        #expect(joiner.separateVaults.isEmpty)
        #expect(joiner.devices().count == 2)
        #expect(joiner.recoverySheet == .kept)
        #expect(joiner.secretToShow == phoneSecret)
        #expect(itemKeys("vaultKey.") == ["vaultKey." + phoneKey.uuidString])
        #expect(own.storage.secret.all() == [phoneSecret], "Only the secret of the vault that remains is kept")

        joiner.lock()
        #expect(await joiner.unlock(password: tablet.password) == false)
        #expect(await joiner.unlock(password: phone.password))
        #expect(Set(joiner.cards()) == [phone.card, tablet.card])
        let relaunched = launch(own)
        #expect(relaunched.missingSecret == nil)
        #expect(await relaunched.unlock(password: phone.password))
        #expect(Set(relaunched.cards()) == [phone.card, tablet.card])
    }

    @Test("A device that joins its vault into the other one leaves the other device as it is and shows up there as a new device")
    func movingOver() async throws {
        let (phoneVault, tabletVault) = try await makeSeparateVaults()

        #expect(try await join(tabletVault, with: phone) == nil)
        try tabletVault.save(Card.discover)
        phoneVault.checkAccess()
        phoneVault.moveEntriesToWriteKey()
        phoneVault.refreshDevices()

        #expect(phoneVault.state == .unlocked)
        #expect(phoneVault.joinedElsewhere == false)
        #expect(Set(phoneVault.cards()) == [phone.card, tablet.card, Card.discover])
        #expect(phoneVault.separateVaults.isEmpty)
        #expect(status(of: phoneVault) == .newDevice(try deviceRecord(of: tablet, in: phoneVault)), "The password of this vault was entered on it")
        phoneVault.lock()
        #expect(await phoneVault.unlock(password: phone.password))
    }

    @Test("The devices that come with the other vault are shown to be confirmed and are sent no secret until they are",
          arguments: [true, false])
    func devicesOfTheOtherVaultAreNotKnown(phoneJoins: Bool) async throws {
        let (phoneVault, tabletVault) = try await makeSeparateVaults()
        let (joiner, other) = phoneJoins ? (phoneVault, tablet) : (tabletVault, phone)
        // Whoever holds the other vault's data key can have written a device record there.
        let otherKey = try dataKey(of: other)
        let stranger = DeviceRecord(
            id: UUID(), name: "Stranger", kind: .phone, publicKey: try DeviceKey().publicKey, addedAt: clock, lastSeenAt: clock)
        try other.storage.save(device: stranger, sync: false, keyID: otherKey.id, key: otherKey.key)

        #expect(try await join(joiner, with: other) == nil)

        let arrived = try deviceRecord(of: other, in: joiner)
        #expect(joiner.standing(of: arrived) == .joined)
        #expect(joiner.standing(of: stranger) == .joined)
        #expect(Set(joiner.unacknowledgedDevices.map(\.id)) == [arrived.id, stranger.id])
        #expect(status(of: joiner) == .joinedDevice(try #require(joiner.unacknowledgedDevices.first)))
        #expect(joiner.remainingDevices(afterExcluding: UUID()).keepingAccess.isEmpty)

        joiner.acknowledge(arrived)
        #expect(joiner.standing(of: arrived) == .known)
        #expect(status(of: joiner) == .joinedDevice(stranger))
        #expect(await joiner.exclude(deviceID: UUID(), .unknown(newPassword: "new-shared-pass-99")) == .excluded)
        #expect(phone.storage.envelope(for: stranger.id) == nil)
        #expect(phone.storage.envelope(for: arrived.id) != nil, "The one that was confirmed is sent the new secret")
    }

    @Test("Words that are no secret, this vault's own or those of a vault that is not here are turned down")
    func wrongWords() async throws {
        let (phoneVault, _) = try await makeSeparateVaults()
        let before = items()
        let tabletPhrase = try phrase(of: tablet)

        #expect(phoneVault.secret(ofSeparateVault: tabletPhrase + " abandon") == .failure(.unreadable))
        #expect(phoneVault.secret(ofSeparateVault: "") == .failure(.unreadable))
        #expect(phoneVault.secret(ofSeparateVault: try phrase(of: phone)) == .failure(.ownSecret))
        #expect(phoneVault.secret(ofSeparateVault: VaultSecret().phrase) == .failure(.ofAnotherVault))
        #expect(await phoneVault.join(vaultWith: VaultSecret(), password: tablet.password) == .ofAnotherVault)

        #expect(items() == before)
        #expect(phoneVault.cards() == [phone.card])
        #expect(phoneVault.separateVaults.count == 1)
        #expect(try phoneVault.secret(ofSeparateVault: tabletPhrase.uppercased()).get().phrase == tabletPhrase)
    }

    @Test("A wrong password for the other vault changes nothing and counts like one on the lock screen")
    func wrongPassword() async throws {
        let (phoneVault, tabletVault) = try await makeSeparateVaults()
        let before = items()

        #expect(phoneVault.attemptsBeforeWait == FailedAttempts.freeAttempts)
        for _ in 1..<FailedAttempts.freeAttempts {
            #expect(try await join(phoneVault, with: tablet, password: phone.password) == .wrongPassword)
        }
        #expect(phoneVault.attemptsBeforeWait == 1)
        #expect(phoneVault.state == .unlocked)
        #expect(items() == before)
        #expect(phoneVault.cards() == [phone.card])
        #expect(phoneVault.separateVaults.count == 1)

        #expect(try await join(phoneVault, with: tablet, password: "wrong-one") == .wrongPassword)
        #expect(phoneVault.state == .locked, "Once the count costs a wait, it is spent on the lock screen")
        #expect(phoneVault.lockedOutUntil != nil)
        #expect(items() == before)
        tabletVault.checkAccess()
        #expect(tabletVault.state == .unlocked)
        #expect(tabletVault.lockedOutUntil == nil)
    }

    @Test("The right password of the other vault does not clear the count of wrong ones for this vault")
    func joinClearsNoCount() async throws {
        let (phoneVault, _) = try await makeSeparateVaults()
        #expect(await phoneVault.confirm(password: "wrong-one") == false)

        #expect(try await join(phoneVault, with: tablet) == nil)

        #expect(phone.storage.failedAttempts.load().count == 1)
    }

    @Test("Wherever joining stops, the entries of both stay readable and the next look or a second run ends the same",
          arguments: CrashPoint.allCases, [true, false])
    func interruptedJoin(at point: CrashPoint, phoneJoins: Bool) async throws {
        let (phoneVault, tabletVault) = try await makeSeparateVaults()
        let phoneKey = try keyID(of: phone)
        let (joiner, own, bystander, other) = phoneJoins ? (phoneVault, phone, tabletVault, tablet) : (tabletVault, tablet, phoneVault, phone)
        switch point {
            case .whilePuttingTheKeyAway: own.storage.failsStoring = { $0.hasPrefix("retiredKey.") }
            case .whileSigningTheHandover: own.storage.failsStoring = { $0.hasPrefix("joinedKey.") }
            case .beforeTheOtherRecordGoes: own.storage.keepsKeyRecords = true
        }

        let first = try await join(joiner, with: other)

        #expect(first == (point == .beforeTheOtherRecordGoes ? nil : .notStored))
        #expect(joiner.state == .unlocked)
        #expect(joiner.cards().contains(own.card))
        bystander.checkAccess()
        if bystander.state == .unlocked {
            #expect(bystander.cards().contains(other.card), "Until it is led away, the other device goes on as before")
        }
        #expect(itemKeys("vaultKey.").contains("vaultKey." + phoneKey.uuidString))

        own.storage.resume()
        if first == .notStored {
            #expect(joiner.separateVaults.count == 1, "It is not joined, so it is still reported")
            #expect(try await join(joiner, with: other) == nil)
        } else {
            // What loading the list does.
            joiner.moveEntriesToWriteKey()
        }

        #expect(Set(joiner.cards()) == [phone.card, tablet.card])
        #expect(itemKeys("vaultKey.") == ["vaultKey." + phoneKey.uuidString])
        #expect(itemKeys("retiredKey.").count == 1)
        #expect(itemKeys("joinedKey.").count == 1)
        joiner.checkAccess()
        #expect(joiner.separateVaults.isEmpty)
        let relaunched = launch(own)
        #expect(await relaunched.unlock(password: phone.password))
        #expect(Set(relaunched.cards()) == [phone.card, tablet.card])
    }

    @Test("A join that stopped after the key was put away is finished by the other device of the vault that remains")
    func finishedByTheOtherDevice() async throws {
        let (phoneVault, tabletVault) = try await makeSeparateVaults()
        tablet.storage.failsStoring = { $0.hasPrefix("joinedKey.") }
        #expect(try await join(tabletVault, with: phone) == .notStored)
        tablet.storage.resume()

        phoneVault.moveEntriesToWriteKey()

        #expect(Set(phoneVault.cards()) == [phone.card, tablet.card])
        #expect(itemKeys("vaultKey.") == ["vaultKey." + (try keyID(of: phone)).uuidString])
        tabletVault.checkAccess()
        #expect(tabletVault.state == .locked)
        #expect(tabletVault.missingSecret == .joinedElsewhere)
    }

    @Test("Joining a second time finds nothing left to join and changes nothing")
    func secondRun() async throws {
        let (phoneVault, _) = try await makeSeparateVaults()
        let secret = try phoneVault.secret(ofSeparateVault: try phrase(of: tablet)).get()
        #expect(await phoneVault.join(vaultWith: secret, password: tablet.password) == nil)
        let after = items()

        #expect(await phoneVault.join(vaultWith: secret, password: tablet.password) == .ofAnotherVault)
        phoneVault.moveEntriesToWriteKey()

        #expect(items() == after)
        #expect(Set(phoneVault.cards()) == [phone.card, tablet.card])
    }

    @Test("A vault that locks while the other password is tried takes nothing over")
    func lockedWhileJoining() async throws {
        let (phoneVault, _) = try await makeSeparateVaults()
        let before = items()
        let secret = try phoneVault.secret(ofSeparateVault: try phrase(of: tablet)).get()

        async let result = phoneVault.join(vaultWith: secret, password: tablet.password)
        phoneVault.lock()

        #expect(await result == .interrupted)
        #expect(items() == before)
    }

    // MARK: - The other device

    @Test("The device whose vault was taken over locks and asks for the other vault's secret and then its password")
    func otherDeviceIsLedOver() async throws {
        let (phoneVault, tabletVault) = try await makeSeparateVaults()
        #expect(try await join(phoneVault, with: tablet) == nil)

        tabletVault.checkAccess()
        tabletVault.checkAccess()

        #expect(tabletVault.state == .locked, "Neither in setup nor open and empty")
        #expect(tabletVault.missingSecret == .joinedElsewhere)
        #expect(LockReason(vault: tabletVault) == .secretOfJoinedVault)
        #expect(tabletVault.canUnlockWithBiometrics == false)
        #expect(await tabletVault.unlock(password: tablet.password) == false)
        #expect(tabletVault.lockedOutUntil == nil)
        #expect(tablet.storage.failedAttempts.load().count == 0, "Without the secret no password was tried")
        #expect(tabletVault.enterSecret(phrase: try phrase(of: tablet)) == .ofAnotherVault, "Its own old words open nothing any more")

        #expect(tabletVault.enterSecret(phrase: try phrase(of: phone)) == nil)
        #expect(LockReason(vault: tabletVault) == .joinedElsewhere)
        #expect(await tabletVault.unlock(password: tablet.password) == false)
        #expect(await tabletVault.unlock(password: phone.password))

        #expect(tabletVault.foundDifferentVault == false, "It is not asked whether to accept a different vault")
        #expect(tabletVault.joinedElsewhere == false)
        #expect(Set(tabletVault.cards()) == [phone.card, tablet.card])
        #expect(tabletVault.separateVaults.isEmpty)
        #expect(tabletVault.recoverySheet == .kept)
        try tabletVault.save(Card.discover)
        phoneVault.checkAccess()
        #expect(phoneVault.state == .unlocked)
        #expect(Set(phoneVault.cards()) == [phone.card, tablet.card, Card.discover])
        #expect(phoneVault.devices().count == 2)
    }

    @Test("A device that was not running when its vault was taken over says so after a launch, and again after the next")
    func otherDeviceWasOff() async throws {
        let (phoneVault, tabletVault) = try await makeSeparateVaults()
        tabletVault.lock()
        #expect(try await join(phoneVault, with: tablet) == nil)

        for _ in 1...2 {
            let launched = launch(tablet)
            #expect(launched.state == .locked)
            #expect(launched.missingSecret == .joinedElsewhere)
        }
        let launched = launch(tablet)
        #expect(launched.enterSecret(phrase: try phrase(of: phone)) == nil)
        #expect(LockReason(vault: launch(tablet)) == .joinedElsewhere)
    }

    @Test("What the other device saves before it hears of the join is taken over, for thirty days and no longer")
    func lateEntriesOfTheOtherDevice() async throws {
        let (phoneVault, _) = try await makeSeparateVaults()
        let record = try #require(tablet.storage.vaultRecords().first { $0.id == (try? keyID(of: tablet)) })
        let tabletSecret = try #require(tablet.storage.secret.all().first)
        let tabletKey = try #require(VaultCrypto.unwrap(record, password: tablet.password, secret: tabletSecret))
        #expect(try await join(phoneVault, with: tablet) == nil)

        // The tablet has not heard yet and saves with its old key. It also writes its record once more.
        try tablet.storage.save(card: .discover, sync: false, keyID: record.id, key: tabletKey)
        try tablet.storage.save(record: record, sync: false)
        phoneVault.moveEntriesToWriteKey()

        #expect(Set(phoneVault.cards()) == [phone.card, tablet.card, Card.discover])
        #expect(itemKeys("vaultKey.").count == 1, "The record that came back is put away again")
        #expect(phoneVault.separateVaults.isEmpty)

        clock += 31 * day
        try tablet.storage.save(card: .mastercard, sync: false, keyID: record.id, key: tabletKey)
        // A key that is held is held until the vault is shut. The end applies from the next open.
        phoneVault.lock()
        #expect(await phoneVault.unlock(password: phone.password))
        #expect(Set(phoneVault.cards()) == [phone.card, tablet.card, Card.discover])
    }

    @Test("A handover says whether it is a join, the signature covers that, and one stored without a kind is a replacement")
    func handoverKind() throws {
        let ids = [UUID(), UUID()].sorted { $0.uuidString < $1.uuidString }
        let (new, old) = (ids[0], ids[1])
        let (oldKey, newKey) = (SymmetricKey(size: .bits256), SymmetricKey(size: .bits256))
        let join = try VaultCrypto.makeHandover(from: old, key: oldKey, to: new, key: newKey, kind: .join)
        let replacement = try VaultCrypto.makeHandover(from: old, key: oldKey, to: new, key: newKey)
        var relabelled = join
        relabelled.kind = .replacement

        func succession(_ handover: Handover) -> Succession {
            VaultCrypto.succession(of: old, publicKey: VaultCrypto.publicKey(for: oldKey), in: [handover])
        }
        let successor = Succession.Successor(id: new, publicKey: join.successor)
        #expect(succession(join) == .line([successor], viaJoin: true))
        #expect(succession(relabelled) == .none)

        var stored = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(replacement)) as? [String: Any])
        stored["kind"] = nil
        let read = try JSONDecoder().decode(Handover.self, from: JSONSerialization.data(withJSONObject: stored))
        #expect(read == replacement)
        #expect(succession(read) == .line([successor], viaJoin: false))
    }

    @Test("A join leads from the higher key id to the lower one only, so two joins that point at each other end on the lower id")
    func joinsLeadDownwards() throws {
        let ids = [UUID(), UUID()].sorted { $0.uuidString < $1.uuidString }
        let (lower, higher) = (ids[0], ids[1])
        let (lowerKey, higherKey) = (SymmetricKey(size: .bits256), SymmetricKey(size: .bits256))
        let down = try VaultCrypto.makeHandover(from: higher, key: higherKey, to: lower, key: lowerKey, kind: .join)
        let up = try VaultCrypto.makeHandover(from: lower, key: lowerKey, to: higher, key: higherKey, kind: .join)

        for handovers in [[down, up], [up, down]] {
            #expect(VaultCrypto.succession(of: lower, publicKey: VaultCrypto.publicKey(for: lowerKey), in: handovers) == .none)
            #expect(VaultCrypto.succession(of: higher, publicKey: VaultCrypto.publicKey(for: higherKey), in: handovers)
                    == .line([.init(id: lower, publicKey: down.successor)], viaJoin: true))
        }
    }

    @Test("Two joins that point at each other leave both devices on the vault with the lower key id, however often they look")
    func joinsInACircle() async throws {
        let (phoneVault, tabletVault) = try await makeSeparateVaults()
        let (phoneKey, tabletKey) = (try dataKey(of: phone), try dataKey(of: tablet))
        #expect(try await join(phoneVault, with: tablet) == nil)
        try phone.storage.save(
            joinHandover: VaultCrypto.makeHandover(from: phoneKey.id, key: phoneKey.key, to: tabletKey.id, key: tabletKey.key, kind: .join),
            sync: false)

        for _ in 1...3 {
            phoneVault.checkAccess()
            tabletVault.checkAccess()
        }

        #expect(phoneVault.state == .unlocked)
        #expect(Set(phoneVault.cards()) == [phone.card, tablet.card])
        #expect(tabletVault.missingSecret == .joinedElsewhere)
        #expect(tabletVault.enterSecret(phrase: try phrase(of: phone)) == nil)
        #expect(await tabletVault.unlock(password: phone.password))
        #expect(Set(tabletVault.cards()) == [phone.card, tablet.card])
    }

    @Test("A key that a handover leads to is opened although this device once put a key of that id away")
    func handoverOntoAKeyOncePutAway() async throws {
        let (phoneVault, _) = try await makeSeparateVaults()
        let (phoneKey, tabletKey) = (try dataKey(of: phone), try keyID(of: tablet))
        #expect(try await join(phoneVault, with: tablet) == nil)
        // The phone's key is replaced by one that carries the id of the key the phone has put away.
        let (next, secret) = (SymmetricKey(size: .bits256), VaultSecret())
        let handover = try VaultCrypto.makeHandover(from: phoneKey.id, key: phoneKey.key, to: tabletKey, key: next)
        try phone.storage.save(
            record: VaultCrypto.makeRecord(
                id: tabletKey, password: "replaced-pass-55", secret: secret, dataKey: next, iterations: 10, handovers: [handover]),
            sync: false)
        try phone.storage.save(
            retired: VaultCrypto.retire(phoneKey.key, id: phoneKey.id, at: clock, sealedBy: tabletKey, sealer: next), sync: false)

        phoneVault.checkAccess()
        #expect(phoneVault.state == .locked)
        #expect(phoneVault.enterSecret(phrase: secret.phrase) == nil)

        #expect(await phoneVault.unlock(password: "replaced-pass-55"))
        #expect(phoneVault.cards().contains(phone.card))
    }

    @Test("Only a join that this device's key has signed makes the lock screen speak of joined vaults")
    func forgedJoinIsNotBelieved() async throws {
        let phoneVault = launch(phone)
        #expect(await phoneVault.createPassword(phone.password))
        let phoneKey = try keyID(of: phone)
        let second = launch(tablet)
        #expect(second.enterSecret(phrase: try phrase(of: phone)) == nil)
        #expect(await second.unlock(password: phone.password))
        second.lock()
        #expect(await phoneVault.exclude(deviceID: UUID(), .unknown(newPassword: "new-phone-pass-99")) == .excluded)
        // Anyone who reaches the keychain can write a handover. Nothing but the replaced key can sign one.
        let lower = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
        let forged = Handover(from: phoneKey, to: lower, successor: Data(count: 40), signature: Data(count: 80), kind: .join)
        try phone.storage.save(joinHandover: forged, sync: false)
        var record = try #require(phone.storage.vaultRecords().first)
        record.handovers = (record.handovers ?? []) + [forged]
        try phone.storage.save(record: record, sync: false)

        second.checkAccess()

        #expect(second.joinedElsewhere == false)
        #expect(second.missingSecret == .replacedElsewhere)
        #expect(LockReason(vault: second) == .secretReplaced)
    }

    @Test("A device whose vault was joined goes on saying so when the vault that remains replaces its key",
          arguments: [true, false])
    func joinedThenReplaced(looksInBetween: Bool) async throws {
        let (phoneVault, tabletVault) = try await makeSeparateVaults()
        tabletVault.lock()
        #expect(try await join(phoneVault, with: tablet) == nil)
        if looksInBetween {
            tabletVault.checkAccess()
            #expect(tabletVault.missingSecret == .joinedElsewhere)
        }
        #expect(await phoneVault.exclude(deviceID: UUID(), .unknown(newPassword: "new-phone-pass-99")) == .excluded)

        tabletVault.checkAccess()

        #expect(tabletVault.joinedElsewhere)
        #expect(tabletVault.missingSecret == .joinedElsewhere)
        #expect(launch(tablet).missingSecret == .joinedElsewhere)
        #expect(tabletVault.enterSecret(phrase: try phrase(of: phone)) == nil)
        #expect(await tabletVault.unlock(password: "new-phone-pass-99"))
        #expect(tabletVault.joinedElsewhere == false)
        #expect(Set(tabletVault.cards()) == [phone.card, tablet.card])
    }

    // MARK: - The password and the recovery sheet

    @Test("A password that another device of the remaining vault changes while the vaults are joined is the one that opens afterwards",
          arguments: Conflict.allCases, [true, false])
    func passwordChangedMeanwhile(conflict: Conflict, phoneJoins: Bool) async throws {
        let (phoneVault, tabletVault) = try await makeSeparateVaults()
        let phonePhrase = try phrase(of: phone)
        let base = items()
        #expect(await phoneVault.changePassword(to: "changed-pass-77"))
        let afterChange = items()
        // The joining device has not received the changed record.
        try replaceItems(with: base)

        #expect(try await join(phoneJoins ? phoneVault : tabletVault, with: phoneJoins ? tablet : phone) == nil)
        try replaceItems(with: synced(base: base, earlier: afterChange, later: items(), conflict))

        let relaunchedPhone = launch(phone)
        #expect(await relaunchedPhone.unlock(password: phone.password) == false, "The old password does not come back")
        #expect(await relaunchedPhone.unlock(password: "changed-pass-77"))
        #expect(Set(relaunchedPhone.cards()) == [phone.card, tablet.card])
        // The join can still be followed, whichever write of the record has won.
        let relaunchedTablet = launch(tablet)
        if phoneJoins {
            #expect(relaunchedTablet.missingSecret == .joinedElsewhere)
            #expect(relaunchedTablet.enterSecret(phrase: phonePhrase) == nil)
        }
        #expect(await relaunchedTablet.unlock(password: "changed-pass-77"))
        #expect(Set(relaunchedTablet.cards()) == [phone.card, tablet.card])
    }

    @Test("While the sheet of the vault that would remain is not kept, the vaults are not joined")
    func sheetOfTheRemainingVaultComesFirst() async throws {
        let (phoneVault, tabletVault) = try await makeSeparateVaults(assumingSheets: false)
        let before = items()
        #expect(phoneVault.recoverySheet == .required)

        #expect(try await join(phoneVault, with: tablet) == .sheetNotKept)
        #expect(items() == before)
        #expect(phone.storage.failedAttempts.load().count == 0)

        // The tablet moves over to the phone's vault, and the phone's words have just been given to it.
        #expect(try await join(tabletVault, with: phone) == nil)
        #expect(tabletVault.recoverySheet == .kept)
        #expect(Set(tabletVault.cards()) == [phone.card, tablet.card])
    }

    @Test("Once the sheet of the vault that remains is kept, the vaults are joined")
    func joinAfterTheSheetIsKept() async throws {
        let (phoneVault, _) = try await makeSeparateVaults(assumingSheets: false)
        let check = phoneVault.makeRecoveryCheck()
        let words = try phrase(of: phone).split(separator: " ").map(String.init)
        #expect(phoneVault.confirmRecoverySheet(check, answers: check.positions.map { words[$0 - 1] }))

        #expect(try await join(phoneVault, with: tablet) == nil)
        #expect(Set(phoneVault.cards()) == [phone.card, tablet.card])
    }

    @Test("Two vaults with the same password are joined without asking by the device that holds both secrets and the lower key id, and the other device is asked for the same password")
    func samePassword() async throws {
        tablet.password = phone.password
        let (phoneVault, tabletVault) = try await makeSeparateVaults()
        let (phoneKey, phonePhrase) = (try keyID(of: phone), try phrase(of: phone))
        #expect(phoneVault.enterSecret(phrase: try phrase(of: tablet)) == nil)
        phoneVault.lock()

        #expect(await phoneVault.unlock(password: phone.password))
        phoneVault.moveEntriesToWriteKey()

        #expect(Set(phoneVault.cards()) == [phone.card, tablet.card])
        #expect(itemKeys("vaultKey.") == ["vaultKey." + phoneKey.uuidString])
        tabletVault.checkAccess()
        #expect(tabletVault.state == .locked)
        #expect(LockReason(vault: tabletVault) == .secretOfJoinedVault)
        #expect(tabletVault.enterSecret(phrase: phonePhrase) == nil)
        #expect(LockReason(vault: tabletVault) == .joinedElsewhere)
        #expect(await tabletVault.unlock(password: tablet.password), "The password it had is the one that opens")
        #expect(Set(tabletVault.cards()) == [phone.card, tablet.card])
    }

    @Test("A device that opens both vaults with one password and has the higher key id reads both and takes nothing away from the other device")
    func samePasswordOnTheDeviceThatDoesNotRemain() async throws {
        tablet.password = phone.password
        let (phoneVault, tabletVault) = try await makeSeparateVaults()
        let tabletSecret = try #require(tablet.storage.secret.all().first)
        #expect(tabletVault.enterSecret(phrase: try phrase(of: phone)) == nil)
        tabletVault.lock()

        #expect(await tabletVault.unlock(password: tablet.password))
        tabletVault.moveEntriesToWriteKey()

        #expect(Set(tabletVault.cards()) == [phone.card, tablet.card])
        #expect(itemKeys("vaultKey.").count == 2)
        phoneVault.checkAccess()
        #expect(phoneVault.cards() == [phone.card], "Its entries are still under its own key")
        #expect(await phoneVault.join(vaultWith: tabletSecret, password: tablet.password) == nil,
                "The phone still reports the tablet's vault and can join it")
        #expect(Set(phoneVault.cards()) == [phone.card, tablet.card])
    }

    // MARK: - Both devices join

    /// How iCloud settles an item that two devices have left differently.
    enum Conflict: CaseIterable {
        case laterWriterWins
        case earlierWriterWins
        case deletionWins
        case changeWins
    }

    /// The keychain after two devices have each worked on `base` without seeing the other, and sync has run.
    private func synced(base: [String: Data], earlier: [String: Data], later: [String: Data], _ conflict: Conflict) -> [String: Data] {
        var result: [String: Data] = [:]
        for itemKey in Set(base.keys).union(earlier.keys).union(later.keys) {
            let (before, first, second) = (base[itemKey], earlier[itemKey], later[itemKey])
            result[itemKey] = if first == before {
                second
            } else if second == before || first == second {
                first
            } else {
                switch conflict {
                    case .laterWriterWins: second
                    case .earlierWriterWins: first
                    case .deletionWins: first == nil || second == nil ? nil : second
                    case .changeWins: first ?? second
                }
            }
        }
        return result
    }

    private func replaceItems(with copy: [String: Data]) throws {
        try manager.wipeKeychain()
        try put(copy)
    }

    @Test("Joining on the second device before it has heard of the first join leaves both able to open one vault with all entries",
          arguments: Conflict.allCases, [true, false])
    func bothJoin(conflict: Conflict, phoneFirst: Bool) async throws {
        let (phoneVault, tabletVault) = try await makeSeparateVaults()
        let phoneKey = try keyID(of: phone)
        let (first, second) = phoneFirst ? (phoneVault, tabletVault) : (tabletVault, phoneVault)
        let (firstDevice, secondDevice) = phoneFirst ? (phone, tablet) : (tablet, phone)
        let firstPhrase = try phrase(of: firstDevice)
        let base = items()

        #expect(try await join(first, with: secondDevice) == nil)
        let afterFirst = items()
        // The second device has not heard of it: it still shows the notice and is given the first one's words and password.
        try replaceItems(with: base)
        let secret = try second.secret(ofSeparateVault: firstPhrase).get()
        #expect(await second.join(vaultWith: secret, password: firstDevice.password) == nil)
        try replaceItems(with: synced(base: base, earlier: afterFirst, later: items(), conflict))

        for (vault, device) in [(phoneVault, phone), (tabletVault, tablet)] {
            vault.checkAccess()
            vault.moveEntriesToWriteKey()
            #expect(vault.state == .unlocked, "\(device.name)")
            #expect(Set(vault.cards()) == [phone.card, tablet.card], "\(device.name)")
            #expect(vault.separateVaults.isEmpty, "\(device.name)")
        }
        #expect(itemKeys("vaultKey.") == ["vaultKey." + phoneKey.uuidString])
        for device in [phone, tablet] {
            let relaunched = launch(device)
            #expect(await relaunched.unlock(password: phone.password), "\(device.name)")
            #expect(Set(relaunched.cards()) == [phone.card, tablet.card], "\(device.name)")
        }
    }

    // MARK: - Excluding a device

    @Test("Excluding a device as unknown leaves a second vault that was not joined as it is")
    func exclusionLeavesTheSecondVault() async throws {
        let (phoneVault, tabletVault) = try await makeSeparateVaults()
        let tabletKey = try keyID(of: tablet)

        #expect(await phoneVault.exclude(deviceID: UUID(), .unknown(newPassword: "new-phone-pass-99")) == .excluded)

        #expect(itemKeys("vaultKey.").contains("vaultKey." + tabletKey.uuidString))
        #expect(phoneVault.separateVaults.map(\.keyID) == [tabletKey], "It is still reported, without a further look")
        tabletVault.checkAccess()
        #expect(tabletVault.state == .unlocked)
        #expect(tabletVault.cards() == [tablet.card])
        let relaunched = launch(tablet)
        #expect(await relaunched.unlock(password: tablet.password))
        #expect(relaunched.cards() == [tablet.card])
        #expect(relaunched.recoverySheet == .kept)

        // The phone's secret is new and its sheet is not kept yet, which matters if its vault is the one that remains.
        let check = phoneVault.makeRecoveryCheck()
        let words = try #require(phoneVault.secretToShow).phrase.split(separator: " ").map(String.init)
        #expect(phoneVault.confirmRecoverySheet(check, answers: check.positions.map { words[$0 - 1] }))
        #expect(try await join(phoneVault, with: tablet) == nil, "It can still be joined")
        phoneVault.checkAccess()
        #expect(Set(phoneVault.cards()) == [phone.card, tablet.card])
    }

    @Test("A new device that is given the remaining vault's words starts on it and reads the entries of both")
    func newDeviceAfterTheJoin() async throws {
        let (phoneVault, _) = try await makeSeparateVaults()
        #expect(try await join(phoneVault, with: tablet) == nil)
        let phonePhrase = try phrase(of: phone)
        let third = Device(
            name: "Mac", password: phone.password,
            storage: InterruptedStorage(
                keychainManager: manager, biometricKeys: BiometricKeyStore(service: "SeparateVaultTests.Mac.biometric"),
                failedAttempts: FailedAttemptStore(service: "SeparateVaultTests.Mac.attempts"),
                secret: VaultSecretStore(service: "SeparateVaultTests.Mac.secret"),
                deviceKey: DeviceKeyStore(service: "SeparateVaultTests.Mac.deviceKey")),
            defaults: phone.defaults, card: .other)
        third.storage.secret.delete()
        third.storage.deviceKey.delete()
        defer {
            third.storage.secret.delete()
            third.storage.deviceKey.delete()
        }
        let suite = "SeparateVaultTests.Mac." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let mac = Vault(storage: third.storage, iterations: 10, syncEnabled: { false }, defaults: defaults,
                        device: { DeviceDescription(name: "Mac", kind: .mac) }, now: { [unowned self] in clock })

        #expect(mac.enterSecret(phrase: phonePhrase) == nil)
        #expect(await mac.unlock(password: phone.password))

        #expect(Set(mac.cards()) == [phone.card, tablet.card])
        #expect(mac.separateVaults.isEmpty)
    }
}
