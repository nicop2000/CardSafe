import CryptoKit
import Foundation
import KeychainManager
import Testing
@testable import CardSafe

@Suite("Vault", .serialized)
@MainActor
final class VaultTests {
    private let manager = KeychainManager(serviceName: "VaultTests", accessGroup: nil)
    private let storage: KeychainAccessor

    init() {
        try? manager.wipeKeychain()
        storage = KeychainAccessor(keychainManager: manager, biometricKeys: BiometricKeyStore(service: "VaultTests.biometric"),
                                  failedAttempts: FailedAttemptStore(service: "VaultTests.attempts"),
                                  secret: VaultSecretStore(service: "VaultTests.secret"),
                                  deviceKey: DeviceKeyStore(service: "VaultTests.deviceKey"))
        storage.failedAttempts.reset()
        storage.secret.delete()
        storage.deviceKey.delete()
    }

    deinit {
        try? manager.wipeKeychain()
        storage.failedAttempts.reset()
        storage.secret.delete()
        storage.deviceKey.delete()
    }

    private lazy var defaults = freshDefaults()

    private func makeVault() -> Vault {
        Vault(storage: storage, iterations: 10, syncEnabled: { false }, defaults: defaults)
    }

    /// Stands for a device that has never opened the vault.
    private func freshDefaults() -> UserDefaults {
        let name = "VaultTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test("A new vault asks for setup and is unlocked once a password is created")
    func createPassword() async throws {
        let vault = makeVault()
        #expect(vault.state == .setupRequired)

        #expect(await vault.createPassword("secret-12"))

        #expect(vault.state == .unlocked)
        #expect(makeVault().state == .locked)
    }

    @Test("A vault a UI test has made at launch is open, and locked it opens with the password")
    func createPasswordAtLaunch() async throws {
        let vault = makeVault()

        vault.createPasswordAtLaunch("secret-12")

        #expect(vault.state == .unlocked)
        #expect(AppStage(launchingInto: vault.state) == .open)
        try vault.save(Card.visa)
        vault.lock()
        #expect(await vault.unlock(password: "wrong-one") == false)
        #expect(await vault.unlock(password: "secret-12"))
        #expect(vault.cards() == [Card.visa])
    }

    @Test("A vault that exists is not made anew at launch")
    func createPasswordAtLaunchKeepsVault() async {
        _ = await makeVault().createPassword("secret-12")
        let relaunched = makeVault()

        relaunched.createPasswordAtLaunch("other-34")

        #expect(relaunched.state == .locked)
        #expect(await relaunched.unlock(password: "secret-12"))
    }

    @Test("Passwords below the minimum length are refused")
    func shortPasswordIsRefused() async {
        let vault = makeVault()

        #expect(await vault.createPassword("1234567") == false)
        #expect(vault.state == .setupRequired)
    }

    @Test("Only the right password unlocks, and cards survive a lock")
    func unlock() async throws {
        let vault = makeVault()
        _ = await vault.createPassword("secret-12")
        try vault.save(Card.visa)
        vault.lock()
        #expect(vault.cards().isEmpty)

        #expect(await vault.unlock(password: "wrong-one") == false)
        #expect(vault.state == .locked)
        #expect(await vault.unlock(password: "secret-12"))
        #expect(vault.cards() == [Card.visa])
    }

    @Test("Saving while locked fails")
    func saveWhileLocked() async {
        let vault = makeVault()
        _ = await vault.createPassword("secret-12")
        vault.lock()

        #expect(throws: VaultError.self) { try vault.save(Card.visa) }
    }

    @Test("After a password change only the new password works and cards stay readable")
    func changePassword() async throws {
        let vault = makeVault()
        _ = await vault.createPassword("secret-12")
        try vault.save(Card.amex)

        #expect(await vault.changePassword(to: "secret-34"))
        vault.lock()

        #expect(await vault.unlock(password: "secret-12") == false)
        #expect(await vault.unlock(password: "secret-34"))
        #expect(vault.cards() == [Card.amex])
    }

    @Test("A second key record from another device does not make existing cards unreadable")
    func secondRecordKeepsCards() async throws {
        let vault = makeVault()
        _ = await vault.createPassword("secret-12")
        try vault.save(Card.visa)
        vault.lock()

        let foreignKey = SymmetricKey(size: .bits256)
        let foreign = try VaultCrypto.makeRecord(
            password: "secret-12", secret: try #require(storage.secret.all().first), dataKey: foreignKey, iterations: 10)
        try storage.save(record: foreign, sync: false)
        try storage.save(card: Card.amex, sync: false, keyID: foreign.id, key: foreignKey)

        #expect(await vault.unlock(password: "secret-12"))
        #expect(Set(vault.cards()) == [Card.visa, Card.amex])
    }

    @Test("Wiping removes cards and password")
    func wipe() async throws {
        let vault = makeVault()
        _ = await vault.createPassword("secret-12")
        try vault.save(Card.visa)

        vault.wipe()

        #expect(vault.state == .setupRequired)
        #expect(manager.genericItems.allKeys().isEmpty)
    }

    @Test("Five wrong passwords block even the right one until the wait is over")
    func lockoutAfterWrongPasswords() async {
        var uptime: TimeInterval = 1000
        let vault = Vault(storage: storage, iterations: 10, syncEnabled: { false }, uptime: { uptime })
        _ = await vault.createPassword("secret-12")
        vault.lock()

        for _ in 1...4 {
            #expect(await vault.unlock(password: "wrong-one") == false)
        }
        #expect(vault.lockedOutUntil == nil)
        #expect(await vault.unlock(password: "wrong-one") == false)
        #expect(vault.lockedOutUntil != nil)
        uptime += 59
        #expect(await vault.unlock(password: "secret-12") == false)

        uptime += 2
        #expect(await vault.unlock(password: "secret-12"))
        #expect(vault.lockedOutUntil == nil)
    }

    @Test("Wrong passwords inside the open app count like those on the lock screen and end with the vault locked")
    func wrongPasswordsInsideTheApp() async {
        var uptime: TimeInterval = 1000
        let vault = Vault(storage: storage, iterations: 10, syncEnabled: { false }, uptime: { uptime })
        _ = await vault.createPassword("secret-12")

        for _ in 1...4 {
            #expect(await vault.confirm(password: "wrong-one") == false)
        }
        #expect(vault.state == .unlocked)
        #expect(await vault.confirm(password: "wrong-one") == false)
        #expect(vault.state == .locked)
        #expect(vault.lockedOutUntil != nil)
        #expect(await vault.unlock(password: "secret-12") == false)

        uptime += 61
        #expect(await vault.unlock(password: "secret-12"))
    }

    @Test("The right password inside the open app forgets earlier wrong ones")
    func rightPasswordInsideTheApp() async {
        let vault = makeVault()
        _ = await vault.createPassword("secret-12")

        for _ in 1...4 {
            #expect(await vault.confirm(password: "wrong-one") == false)
        }
        #expect(await vault.confirm(password: "secret-12"))
        #expect(storage.failedAttempts.load().count == 0)
        #expect(vault.state == .unlocked)
    }

    @Test("A key record that states a number of rounds out of range opens with no password and stalls nothing",
          arguments: [Int.max, 10_000_001, 0, -1])
    func roundsOutOfRange(iterations: Int) throws {
        let key = SymmetricKey(size: .bits256)
        let secret = VaultSecret()
        let genuine = try VaultCrypto.makeRecord(password: "secret-12", secret: secret, dataKey: key, iterations: 10)
        let planted = VaultKeyRecord(
            id: genuine.id, secretID: genuine.secretID, salt: genuine.salt, iterations: iterations, wrappedKey: genuine.wrappedKey)

        #expect(VaultCrypto.unwrap(planted, password: "secret-12", secret: secret) == nil)
        #expect(VaultCrypto.unwrap(genuine, password: "secret-12", secret: secret) != nil)
    }

    @Test("Away from the screen the lock happens at the deadline, and not at all once the user is back")
    func awayLock() async throws {
        let lock = AwayLock()
        var locked = 0

        lock.start(at: .now + .milliseconds(50)) { locked += 1 }
        // Other tests keep the main actor busy, so the lock is waited for and not given a fixed time.
        let limit = ContinuousClock.now + .seconds(30)
        while locked == 0, ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(locked == 1)

        lock.start(at: .now + .milliseconds(50)) { locked += 1 }
        lock.cancel()
        try await Task.sleep(for: .milliseconds(300))
        #expect(locked == 1)
    }

    @Test("The wait grows with further wrong passwords and survives an app restart")
    func lockoutGrowsAndPersists() async {
        var uptime: TimeInterval = 1000
        let vault = Vault(storage: storage, iterations: 10, syncEnabled: { false }, uptime: { uptime })
        _ = await vault.createPassword("secret-12")
        vault.lock()
        for _ in 1...5 {
            _ = await vault.unlock(password: "wrong-one")
        }
        uptime += 61
        #expect(await vault.unlock(password: "wrong-one") == false)

        uptime += 61
        let restarted = Vault(storage: storage, iterations: 10, syncEnabled: { false }, uptime: { uptime })
        #expect(restarted.lockedOutUntil != nil)
        let remaining = storage.failedAttempts.load().remainingWait(uptime: uptime) ?? 0
        #expect(abs(remaining - 239) < 0.001)
    }

    @Test("A device restart starts the wait over instead of ending it")
    func lockoutSurvivesDeviceRestart() async {
        var uptime: TimeInterval = 50_000
        let vault = Vault(storage: storage, iterations: 10, syncEnabled: { false }, uptime: { uptime })
        _ = await vault.createPassword("secret-12")
        vault.lock()
        for _ in 1...5 {
            _ = await vault.unlock(password: "wrong-one")
        }

        uptime = 10
        let afterRestart = Vault(storage: storage, iterations: 10, syncEnabled: { false }, uptime: { uptime })
        #expect(await afterRestart.unlock(password: "secret-12") == false)
        uptime += 59
        #expect(await afterRestart.unlock(password: "secret-12") == false)
        uptime += 2
        #expect(await afterRestart.unlock(password: "secret-12"))
    }

    @Test("A right password resets the count of wrong ones")
    func successResetsCount() async {
        let vault = makeVault()
        _ = await vault.createPassword("secret-12")
        for _ in 1...2 {
            vault.lock()
            for _ in 1...4 {
                _ = await vault.unlock(password: "wrong-one")
            }
            #expect(await vault.unlock(password: "secret-12"))
        }
    }


    @Test("Notes are stored encrypted, kept apart from cards and survive a lock")
    func notes() async throws {
        let vault = makeVault()
        _ = await vault.createPassword("secret-12")
        let note = SecureNote(title: "Wallet", category: .recoveryKey, content: "apfel birne kirsche", updatedAt: Date(timeIntervalSince1970: 1_000))
        try vault.save(note)
        try vault.save(Card.visa)

        let stored: Data = try manager.genericItems.fetchItem(key: note.id)
        #expect(String(decoding: stored, as: UTF8.self).contains("apfel") == false)
        #expect(vault.cards() == [Card.visa])

        vault.lock()
        #expect(vault.notes().isEmpty)
        #expect(await vault.unlock(password: "secret-12"))
        #expect(vault.notes() == [note])

        vault.delete(itemID: note.id)
        #expect(vault.notes().isEmpty)
        #expect(vault.cards() == [Card.visa])
    }

    @Test("A note category from a newer version opens as a plain note")
    func unknownCategory() throws {
        let json = Data(#"{"id":"note.1","title":"T","category":"somethingNew","content":"C","comment":"","updatedAt":0}"#.utf8)

        #expect(try JSONDecoder().decode(SecureNote.self, from: json).category == .note)
    }

    @Test("Unlocking a device whose sync setting has not arrived yet keeps the items in iCloud")
    func staleSyncSettingDoesNotPullItemsOutOfICloud() async throws {
        let first = Vault(storage: storage, iterations: 10, syncEnabled: { true })
        _ = await first.createPassword("secret-12")
        try first.save(Card.visa)
        first.lock()

        var syncSetting = false
        let second = Vault(storage: storage, iterations: 10, syncEnabled: { syncSetting }, adoptSync: { syncSetting = true })
        #expect(await second.unlock(password: "secret-12"))

        #expect(syncSetting)
        let synced: Data? = try? manager.genericItems.fetchItem(key: Card.visa.id, synchronize: true)
        #expect(synced != nil)
        #expect(second.cards() == [Card.visa])
    }

    @Test("Turning sync off moves the items to this device only")
    func turningSyncOff() async throws {
        var syncSetting = true
        let vault = Vault(storage: storage, iterations: 10, syncEnabled: { syncSetting }, adoptSync: { syncSetting = true })
        _ = await vault.createPassword("secret-12")
        try vault.save(Card.visa)

        syncSetting = false
        vault.applySyncSetting()

        let synced: Data? = try? manager.genericItems.fetchItem(key: Card.visa.id, synchronize: true)
        #expect(synced == nil)
        #expect(storage.hasSyncedRecords == false)
        vault.lock()
        #expect(await vault.unlock(password: "secret-12"))
        #expect(syncSetting == false)
        #expect(vault.cards() == [Card.visa])
    }

    @Test("A second device says that the existing password is wanted until it has been unlocked once")
    func firstUnlockOnSecondDevice() async {
        _ = await makeVault().createPassword("secret-12")

        let defaults = freshDefaults()
        let second = Vault(storage: storage, iterations: 10, syncEnabled: { false }, defaults: defaults)
        #expect(second.state == .locked)
        #expect(second.awaitsFirstUnlockHere)

        #expect(await second.unlock(password: "secret-12"))
        #expect(second.awaitsFirstUnlockHere == false)
        #expect(Vault(storage: storage, iterations: 10, syncEnabled: { false }, defaults: defaults).awaitsFirstUnlockHere == false)
    }

    @Test("A vault that arrives during setup is asked for instead of a second password being created")
    func vaultArrivesDuringSetup() async {
        let second = Vault(storage: storage, iterations: 10, syncEnabled: { false }, defaults: freshDefaults())
        #expect(second.state == .setupRequired)
        _ = await makeVault().createPassword("secret-12")

        #expect(await second.createPassword("another-34") == false)
        #expect(second.state == .locked)
        #expect(storage.vaultRecords().count == 1)
        #expect(await second.unlock(password: "secret-12"))
    }
}
