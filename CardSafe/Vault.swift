import CryptoKit
import Foundation
import LocalAuthentication

/// The app's lock state and the only holder of the data keys while unlocked.
@MainActor
final class Vault: ObservableObject {
    enum State: Equatable {
        case setupRequired
        case locked
        case unlocked
    }

    static let minimumPasswordLength = 8

    @Published private(set) var state: State
    @Published private(set) var canUnlockWithBiometrics: Bool
    /// True while a vault exists that this device has never opened: it came from another device,
    /// and the lock screen says that the password chosen there is the one to enter.
    @Published private(set) var awaitsFirstUnlockHere: Bool
    /// Set while too many wrong passwords block further attempts.
    @Published private(set) var lockedOutUntil: Date?

    private var keys: [UUID: SymmetricKey] = [:]
    private let storage: KeychainAccessor
    private let syncEnabled: () -> Bool
    private let biometricsEnabled: () -> Bool
    private let adoptSync: () -> Void
    private let iterations: Int
    private let uptime: () -> TimeInterval
    private let defaults: UserDefaults
    private static let openedHereKey = "vaultOpenedOnThisDevice"
    private var lockoutExpiry: Task<Void, Never>?

    init(storage: KeychainAccessor = KeychainAccessor(),
         iterations: Int = VaultCrypto.defaultIterations,
         syncEnabled: @escaping () -> Bool,
         adoptSync: @escaping () -> Void = {},
         biometricsEnabled: @escaping () -> Bool = { true },
         uptime: @escaping () -> TimeInterval = { DeviceUptime.now },
         defaults: UserDefaults = .standard) {
        self.storage = storage
        self.uptime = uptime
        self.defaults = defaults
        self.awaitsFirstUnlockHere = !defaults.bool(forKey: Self.openedHereKey)
        self.iterations = iterations
        self.syncEnabled = syncEnabled
        self.adoptSync = adoptSync
        self.biometricsEnabled = biometricsEnabled
        self.state = storage.hasPassword ? .locked : .setupRequired
        self.canUnlockWithBiometrics = biometricsEnabled() && storage.biometricKeys.hasKeys
        refreshLockout()
    }

    // MARK: - Locking

    /// While the setup screen is showing, a vault from another device can arrive through iCloud.
    /// Creating a second password then would leave two vaults that cannot read each other's entries.
    func checkForExistingVault() {
        guard state == .setupRequired, storage.hasPassword else { return }
        state = .locked
    }

    func createPassword(_ password: String) async -> Bool {
        checkForExistingVault()
        guard state == .setupRequired, password.count >= Self.minimumPasswordLength else { return false }
        guard let created = await makeRecord(password: password, id: UUID(), dataKey: SymmetricKey(size: .bits256)) else {
            return false
        }
        open(with: created)
        return true
    }

    func unlock(password: String) async -> Bool {
        refreshLockout()
        guard lockedOutUntil == nil else { return false }
        let records = storage.vaultRecords()
        var unlocked = await Task.detached { VaultCrypto.unwrapAll(records, password: password) }.value
        if records.isEmpty, storage.legacyPasswordHash() == VaultCrypto.legacyHash(password) {
            unlocked = await makeRecord(password: password, id: UUID(), dataKey: SymmetricKey(size: .bits256)) ?? [:]
        }
        guard !unlocked.isEmpty else {
            storage.failedAttempts.save(storage.failedAttempts.load().adding(failureAtUptime: uptime()))
            refreshLockout()
            return false
        }
        storage.deleteLegacyPasswordHash()
        clearFailedAttempts()
        open(with: unlocked)
        return true
    }

    /// Call when time may have passed without the app noticing, such as on return from the background.
    func refreshLockout() {
        var attempts = storage.failedAttempts.load()
        if attempts.deviceRestarted(uptime: uptime()) {
            attempts.uptimeAtLastFailure = uptime()
            storage.failedAttempts.save(attempts)
        }
        let wait = attempts.remainingWait(uptime: uptime())
        // The date only feeds the countdown on screen; whether the wait is over is decided by uptime.
        lockedOutUntil = wait.map { Date.now.addingTimeInterval($0) }
        lockoutExpiry?.cancel()
        guard let wait else { return }
        lockoutExpiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait), clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.refreshLockout()
        }
    }

    private func clearFailedAttempts() {
        storage.failedAttempts.reset()
        refreshLockout()
    }

    func unlockWithBiometrics(reason: String) async -> Bool {
        let biometricKeys = storage.biometricKeys
        guard state == .locked,
              let unlocked = await Task.detached(operation: { biometricKeys.load(reason: reason) }).value,
              !unlocked.isEmpty else {
            canUnlockWithBiometrics = biometricKeys.hasKeys
            return false
        }
        keys = unlocked
        clearFailedAttempts()
        reconcileSync()
        markOpenedHere()
        state = .unlocked
        return true
    }

    func lock() {
        guard state == .unlocked else { return }
        keys = [:]
        state = .locked
    }

    func verify(password: String) async -> Bool {
        let records = storage.vaultRecords()
        return await Task.detached { !VaultCrypto.unwrapAll(records, password: password).isEmpty }.value
    }

    func changePassword(to newPassword: String) async -> Bool {
        guard state == .unlocked, newPassword.count >= Self.minimumPasswordLength else { return false }
        for (id, key) in keys {
            guard await makeRecord(password: newPassword, id: id, dataKey: key) != nil else { return false }
        }
        return true
    }

    func wipe() {
        do {
            try storage.resetEverything()
        } catch {
            print("Error resetting everything: \(error)")
        }
        keys = [:]
        canUnlockWithBiometrics = false
        defaults.removeObject(forKey: Self.openedHereKey)
        awaitsFirstUnlockHere = true
        refreshLockout()
        state = storage.hasPassword ? .locked : .setupRequired
    }

    private func makeRecord(password: String, id: UUID, dataKey: SymmetricKey) async -> [UUID: SymmetricKey]? {
        let iterations = iterations
        let record = await Task.detached {
            try? VaultCrypto.makeRecord(id: id, password: password, dataKey: dataKey, iterations: iterations)
        }.value
        guard let record else { return nil }
        do {
            try storage.save(record: record, sync: syncEnabled())
            return [id: dataKey]
        } catch {
            print("Error saving key record: \(error)")
            return nil
        }
    }

    private func open(with unlocked: [UUID: SymmetricKey]) {
        keys = unlocked
        reconcileSync()
        markOpenedHere()
        state = .unlocked
        applyBiometricSetting()
    }

    private func markOpenedHere() {
        defaults.set(true, forKey: Self.openedHereKey)
        awaitsFirstUnlockHere = false
    }

    /// On a newly set up device the keys can arrive from iCloud before the sync setting does.
    /// Treating the setting as off then would pull every item out of iCloud and off the other devices,
    /// so items found in iCloud turn the setting on here instead. Only the switch itself turns sync off.
    private func reconcileSync() {
        if !syncEnabled(), storage.hasSyncedRecords {
            adoptSync()
        }
        storage.setSync(syncEnabled())
    }

    /// Keeps the biometric copy of the keys in step with the setting. Turning it on needs an unlocked vault.
    func applyBiometricSetting() {
        guard biometricsEnabled() else {
            storage.biometricKeys.delete()
            canUnlockWithBiometrics = false
            return
        }
        guard state == .unlocked, Self.deviceHasBiometrics else { return }
        canUnlockWithBiometrics = storage.biometricKeys.save(keys)
    }

    static var deviceHasBiometrics: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    // MARK: - Cards

    /// New cards use the same key on every device, whichever key records that device could open.
    private var newCardsKeyID: UUID? {
        keys.keys.min { $0.uuidString < $1.uuidString }
    }

    func cards() -> [Card] {
        guard let newCardsKeyID else { return [] }
        return storage.getAllCards(keys: keys, newCardsKeyID: newCardsKeyID, sync: syncEnabled())
    }

    func save(_ card: Card) throws {
        guard let newCardsKeyID, let key = keys[newCardsKeyID] else { throw VaultError.locked }
        try storage.save(card: card, sync: syncEnabled(), keyID: newCardsKeyID, key: key)
    }

    func notes() -> [SecureNote] {
        storage.getAllNotes(keys: keys)
    }

    func save(_ note: SecureNote) throws {
        guard let newCardsKeyID, let key = keys[newCardsKeyID] else { throw VaultError.locked }
        try storage.save(note: note, sync: syncEnabled(), keyID: newCardsKeyID, key: key)
    }

    func delete(itemID: String) {
        guard state == .unlocked else { return }
        storage.delete(itemID: itemID)
    }

    func applySyncSetting() {
        storage.setSync(syncEnabled())
    }
}
