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
        let password: String
        let storage: InterruptedStorage
        let defaults: UserDefaults
        let card: Card
    }

    private let manager = KeychainManager(serviceName: "SeparateVaultTests", accessGroup: nil)
    private let phone: Device
    private let tablet: Device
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
    private func launch(_ device: Device) -> Vault {
        Vault(storage: device.storage, iterations: 10, syncEnabled: { false }, defaults: device.defaults,
              device: { DeviceDescription(name: device.name, kind: .phone) }, now: { [unowned self] in clock },
              assumesRecoverySheet: true)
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
    private func makeSeparateVaults() async throws -> (phone: Vault, tablet: Vault) {
        let phoneVault = launch(phone)
        #expect(await phoneVault.createPassword(phone.password))
        try phoneVault.save(phone.card)
        let phoneItems = items()
        try manager.wipeKeychain()
        let tabletVault = launch(tablet)
        #expect(await tabletVault.createPassword(tablet.password))
        try tabletVault.save(tablet.card)
        try put(phoneItems)
        phoneVault.checkAccess()
        tabletVault.checkAccess()
        return (phoneVault, tabletVault)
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

    /// The phone takes the tablet's vault into its own, as the user does it in the flow.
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

    @Test("Whichever device joins takes the other vault's entries over, whatever the order of the key ids", arguments: [true, false])
    func joinRegardlessOfOrder(phoneJoins: Bool) async throws {
        let (phoneVault, tabletVault) = try await makeSeparateVaults()
        let (joiner, joined) = phoneJoins ? (phoneVault, tablet) : (tabletVault, phone)
        let ownKey = try keyID(of: phoneJoins ? phone : tablet)

        #expect(try await join(joiner, with: joined) == nil)

        #expect(Set(joiner.cards()) == [phone.card, tablet.card])
        #expect(joiner.state == .unlocked)
        #expect(joiner.separateVaults.isEmpty)
        #expect(status(of: joiner) == .allQuiet, "The other vault's device is the user's and is not reported as new")
        #expect(joiner.devices().count == 2)
        #expect((phoneJoins ? phone : tablet).storage.vaultRecords().map(\.id) == [ownKey])
        #expect((phoneJoins ? phone : tablet).storage.secret.all().count == 1, "The other vault's secret is not kept")

        joiner.lock()
        #expect(await joiner.unlock(password: joined.password) == false)
        #expect(await joiner.unlock(password: (phoneJoins ? phone : tablet).password))
        #expect(Set(joiner.cards()) == [phone.card, tablet.card])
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

        for _ in 1..<FailedAttempts.freeAttempts {
            #expect(try await join(phoneVault, with: tablet, password: phone.password) == .wrongPassword)
        }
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
          arguments: CrashPoint.allCases)
    func interruptedJoin(at point: CrashPoint) async throws {
        let (phoneVault, tabletVault) = try await makeSeparateVaults()
        let phoneKey = try keyID(of: phone)
        switch point {
            case .whilePuttingTheKeyAway: phone.storage.failsStoring = { $0.hasPrefix("retiredKey.") }
            case .whileSigningTheHandover: phone.storage.failsStoring = { $0.hasPrefix("vaultKey.") }
            case .beforeTheOtherRecordGoes: phone.storage.keepsKeyRecords = true
        }

        let first = try await join(phoneVault, with: tablet)

        #expect(first == (point == .beforeTheOtherRecordGoes ? nil : .notStored))
        #expect(phoneVault.cards().contains(phone.card))
        tabletVault.checkAccess()
        if tabletVault.state == .unlocked {
            #expect(tabletVault.cards() == [tablet.card], "Until it is led away, the other device goes on as before")
        }
        #expect(itemKeys("vaultKey.").contains("vaultKey." + phoneKey.uuidString))

        phone.storage.resume()
        if point == .whilePuttingTheKeyAway {
            #expect(phoneVault.separateVaults.count == 1, "Nothing was written, so it is still reported")
            #expect(try await join(phoneVault, with: tablet) == nil)
        } else {
            // What loading the list does.
            phoneVault.moveEntriesToWriteKey()
        }

        #expect(Set(phoneVault.cards()) == [phone.card, tablet.card])
        #expect(itemKeys("vaultKey.") == ["vaultKey." + phoneKey.uuidString])
        #expect(itemKeys("retiredKey.").count == 1)
        phoneVault.checkAccess()
        #expect(phoneVault.separateVaults.isEmpty)
        let relaunched = launch(phone)
        #expect(await relaunched.unlock(password: phone.password))
        #expect(Set(relaunched.cards()) == [phone.card, tablet.card])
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
        let (old, new) = (UUID(), UUID())
        let (oldKey, newKey) = (SymmetricKey(size: .bits256), SymmetricKey(size: .bits256))
        let join = try VaultCrypto.makeHandover(from: old, key: oldKey, to: new, key: newKey, kind: .join)
        let replacement = try VaultCrypto.makeHandover(from: old, key: oldKey, to: new, key: newKey)
        var relabelled = join
        relabelled.kind = .replacement

        func succession(_ handover: Handover) -> Succession {
            VaultCrypto.succession(of: old, publicKey: VaultCrypto.publicKey(for: oldKey), in: [handover])
        }
        let followed = Succession.line([.init(id: new, publicKey: join.successor)])
        #expect(succession(join) == followed)
        #expect(succession(relabelled) == .none)

        var stored = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(replacement)) as? [String: Any])
        stored["kind"] = nil
        let read = try JSONDecoder().decode(Handover.self, from: JSONSerialization.data(withJSONObject: stored))
        #expect(read == replacement)
        #expect(succession(read) == followed)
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
