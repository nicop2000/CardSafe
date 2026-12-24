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
        /// Another device has excluded this one. The password opens the vault again, as a new device.
        case excluded
    }

    enum Exclusion {
        /// The device is one's own and merely out of use: it is taken off the list and has to ask for the password again.
        case noLongerUsed
        /// Somebody else may hold the device, and with it the password and the data key: both are replaced.
        case unknown(newPassword: String)
    }

    enum ExclusionResult: Equatable {
        case excluded
        case nothingChanged
        /// The password and the key are already replaced, but the device could not be taken off the list.
        case passwordReplacedOnly
    }

    nonisolated static let minimumPasswordLength = 8

    @Published private(set) var state: State
    @Published private(set) var canUnlockWithBiometrics: Bool
    /// True while a vault exists that this device has never opened: it came from another device,
    /// and the lock screen says that the password chosen there is the one to enter.
    @Published private(set) var awaitsFirstUnlockHere: Bool
    /// Set while too many wrong passwords block further attempts.
    @Published private(set) var lockedOutUntil: Date?
    /// Set when the keys this device held were replaced on another device, so only the password chosen there opens the vault.
    @Published private(set) var passwordChangedElsewhere = false
    /// Devices that joined since this one last looked and that nobody here has confirmed yet.
    @Published private(set) var unacknowledgedDevices: [DeviceRecord] = []

    private var keys: [UUID: SymmetricKey] = [:]
    /// Held keys that a newer key replaces: still needed to read what has not been moved yet, never used to write.
    private var retiredKeyIDs: Set<UUID> = []
    private let storage: KeychainAccessor
    private let syncEnabled: () -> Bool
    private let biometricsEnabled: () -> Bool
    private let adoptSync: () -> Void
    private let iterations: Int
    private let uptime: () -> TimeInterval
    private let defaults: UserDefaults
    private let describeDevice: @MainActor () -> DeviceDescription
    private let now: () -> Date
    private let promptForBiometricKeys: (BiometricKeyStore, String) async -> [UUID: SymmetricKey]?
    private static let openedHereKey = "vaultOpenedOnThisDevice"
    private static let deviceIDKey = "vaultDeviceID"
    private static let deviceNameKey = "vaultDeviceName"
    private static let knownDevicesKey = "vaultKnownDeviceIDs"
    private static let lastSeenInterval: TimeInterval = 3600
    private var lockoutExpiry: Task<Void, Never>?

    init(storage: KeychainAccessor = KeychainAccessor(),
         iterations: Int = VaultCrypto.defaultIterations,
         syncEnabled: @escaping () -> Bool,
         adoptSync: @escaping () -> Void = {},
         biometricsEnabled: @escaping () -> Bool = { true },
         uptime: @escaping () -> TimeInterval = { DeviceUptime.now },
         defaults: UserDefaults = .standard,
         device: @escaping @MainActor () -> DeviceDescription = { .current },
         now: @escaping () -> Date = { .now },
         promptForBiometricKeys: @escaping (BiometricKeyStore, String) async -> [UUID: SymmetricKey]? = { store, reason in
             await Task.detached { store.load(reason: reason) }.value
         }) {
        self.storage = storage
        self.promptForBiometricKeys = promptForBiometricKeys
        self.describeDevice = device
        self.now = now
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
        checkAccess()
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
        open(with: created, refreshingBiometricCopy: true)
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
        open(with: unlocked, refreshingBiometricCopy: true)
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
        checkAccess()
        let biometricKeys = storage.biometricKeys
        guard state == .locked, let unlocked = await promptForBiometricKeys(biometricKeys, reason), !unlocked.isEmpty else {
            canUnlockWithBiometrics = biometricKeys.hasKeys
            return false
        }
        // An exclusion can arrive while the prompt is on screen.
        checkAccess()
        guard state == .locked else { return false }
        guard !isSuperseded(Set(unlocked.keys)) else {
            forgetBiometricCopy()
            passwordChangedElsewhere = true
            return false
        }
        clearFailedAttempts()
        open(with: unlocked, refreshingBiometricCopy: false)
        return true
    }

    func lock() {
        guard state == .unlocked else { return }
        dropKeys()
        state = .locked
    }

    private func dropKeys() {
        keys = [:]
        retiredKeyIDs = []
        unacknowledgedDevices = []
    }

    private func forgetBiometricCopy() {
        storage.biometricKeys.delete()
        canUnlockWithBiometrics = false
    }

    /// Finds out whether another device has shut this one out or replaced the keys it holds.
    /// Call it when the app returns to the foreground and from time to time while it is open:
    /// both arrive through iCloud at any moment.
    func checkAccess() {
        guard state != .setupRequired else { return }
        if let storedDeviceID, storage.isRevoked(deviceID: storedDeviceID) {
            guard state != .excluded else { return }
            dropKeys()
            forgetBiometricCopy()
            state = .excluded
        } else if state == .unlocked, isSuperseded(Set(keys.keys)) {
            lock()
            forgetBiometricCopy()
            passwordChangedElsewhere = true
        }
    }

    /// True when the given keys are no longer the vault's: their records are gone,
    /// or a key that is not among them has taken over from one of them.
    private func isSuperseded(_ held: Set<UUID>) -> Bool {
        let records = storage.vaultRecords()
        return !records.contains { held.contains($0.id) }
            || records.contains { !held.contains($0.id) && !held.isDisjoint(with: $0.replaces ?? []) }
    }

    func verify(password: String) async -> Bool {
        let records = storage.vaultRecords()
        return await Task.detached { !VaultCrypto.unwrapAll(records, password: password).isEmpty }.value
    }

    func changePassword(to newPassword: String) async -> Bool {
        guard state == .unlocked, newPassword.count >= Self.minimumPasswordLength else { return false }
        return await rewrap(keys, password: newPassword)
    }

    private func rewrap(_ held: [UUID: SymmetricKey], password: String) async -> Bool {
        let replaced = Dictionary(storage.vaultRecords().map { ($0.id, $0.replaces) }, uniquingKeysWith: { first, _ in first })
        for (id, key) in held {
            guard await makeRecord(password: password, id: id, dataKey: key, replaces: replaced[id] ?? nil) != nil else { return false }
        }
        return true
    }

    func wipe() {
        do {
            try storage.resetEverything()
        } catch {
            print("Error resetting everything: \(error)")
        }
        dropKeys()
        canUnlockWithBiometrics = false
        passwordChangedElsewhere = false
        for key in [Self.openedHereKey, Self.deviceIDKey, Self.deviceNameKey, Self.knownDevicesKey] {
            defaults.removeObject(forKey: key)
        }
        awaitsFirstUnlockHere = true
        refreshLockout()
        state = storage.hasPassword ? .locked : .setupRequired
    }

    private func makeRecord(
        password: String, id: UUID, dataKey: SymmetricKey, replaces: [UUID]? = nil) async -> [UUID: SymmetricKey]? {
        let iterations = iterations
        let record = await Task.detached {
            try? VaultCrypto.makeRecord(id: id, password: password, dataKey: dataKey, iterations: iterations, replaces: replaces)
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

    private func open(with unlocked: [UUID: SymmetricKey], refreshingBiometricCopy: Bool) {
        keys = unlocked
        reconcileSync()
        let droppedKeys = finishRotation()
        markOpenedHere()
        registerThisDevice()
        passwordChangedElsewhere = false
        state = .unlocked
        refreshDevices()
        if refreshingBiometricCopy || droppedKeys {
            applyBiometricSetting()
        }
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

    // MARK: - Key rotation

    /// The first step of replacing the data key. Once it has run, the old password opens nothing
    /// and the new key's record names the keys it replaces, so whichever device opens the vault next
    /// can finish the move, even if this one never gets to.
    func beginRotation(newPassword: String) async -> Bool {
        guard state == .unlocked, newPassword.count >= Self.minimumPasswordLength else { return false }
        let held = keys
        guard await rewrap(held, password: newPassword) else { return false }
        let id = UUID()
        guard let created = await makeRecord(
            password: newPassword, id: id, dataKey: SymmetricKey(size: .bits256), replaces: Array(held.keys)) else {
            return false
        }
        if state == .unlocked {
            keys.merge(created) { _, new in new }
            retiredKeyIDs.formUnion(held.keys)
        }
        return true
    }

    /// Moves everything still sealed with a replaced key to the current one and then deletes the replaced keys.
    /// Runs on every open, because the device that began a rotation may have stopped anywhere.
    /// Returns whether keys were let go of.
    @discardableResult
    private func finishRotation() -> Bool {
        let heldRecords = storage.vaultRecords().filter { keys[$0.id] != nil }
        retiredKeyIDs = Set(heldRecords.flatMap { record in (record.replaces ?? []).filter { $0 != record.id } })
        // A replaced key that is not held stays where it is: nothing sealed with it could be moved.
        let retired = keys.filter { retiredKeyIDs.contains($0.key) }
        guard !retired.isEmpty, let newCardsKeyID, let key = keys[newCardsKeyID],
              storage.reseal(from: retired, to: newCardsKeyID, key: key, sync: syncEnabled()) else {
            return false
        }
        retired.keys.forEach(storage.deleteRecord)
        keys = keys.filter { !retiredKeyIDs.contains($0.key) }
        return true
    }

    // MARK: - Devices

    private var storedDeviceID: UUID? {
        defaults.string(forKey: Self.deviceIDKey).flatMap(UUID.init)
    }

    /// Made on first need, so a device that never opens the vault does not get one.
    var thisDeviceID: UUID {
        if let storedDeviceID {
            return storedDeviceID
        }
        let id = UUID()
        defaults.set(id.uuidString, forKey: Self.deviceIDKey)
        return id
    }

    private var chosenDeviceName: String? {
        defaults.string(forKey: Self.deviceNameKey)
    }

    private var knownDeviceIDs: Set<UUID> {
        get { Set((defaults.stringArray(forKey: Self.knownDevicesKey) ?? []).compactMap(UUID.init)) }
        set { defaults.set(newValue.map(\.uuidString), forKey: Self.knownDevicesKey) }
    }

    /// The devices that have opened the vault, this one first. A device that only received the items
    /// through iCloud and never entered the password is not among them: it cannot write a record.
    func devices() -> [DeviceRecord] {
        let own = storedDeviceID
        return storage.deviceRecords(keys: keys).sorted { first, second in
            if (first.id == own) != (second.id == own) {
                return first.id == own
            }
            return first.lastSeenAt > second.lastSeenAt
        }
    }

    /// Call when other devices may have joined, such as on return to the foreground.
    func refreshDevices() {
        let known = knownDeviceIDs
        let own = storedDeviceID
        let unacknowledged = devices().filter { $0.id != own && !known.contains($0.id) }
        if unacknowledged != unacknowledgedDevices {
            unacknowledgedDevices = unacknowledged
        }
    }

    func acknowledge(_ id: UUID) {
        knownDeviceIDs.insert(id)
        refreshDevices()
    }

    /// An empty name returns to the one the device reports itself.
    func renameThisDevice(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            defaults.removeObject(forKey: Self.deviceNameKey)
        } else {
            defaults.set(trimmed, forKey: Self.deviceNameKey)
        }
        // An excluded device would otherwise register as a new one here, without being asked for the password.
        checkAccess()
        guard state == .unlocked else { return }
        objectWillChange.send()
        registerThisDevice()
    }

    private func registerThisDevice() {
        if let storedDeviceID, storage.isRevoked(deviceID: storedDeviceID) {
            // The excluded id stays excluded. This device returns as a new entry that the others get to see.
            defaults.removeObject(forKey: Self.deviceIDKey)
        }
        guard let newCardsKeyID, let key = keys[newCardsKeyID] else { return }
        let present = storage.deviceRecords(keys: keys)
        if defaults.object(forKey: Self.knownDevicesKey) == nil {
            knownDeviceIDs = Set(present.map(\.id))
        }
        let id = thisDeviceID
        let description = describeDevice()
        let stored = present.first { $0.id == id }
        let name = chosenDeviceName ?? description.name
        var record = stored ?? DeviceRecord(id: id, name: name, kind: description.kind, addedAt: now(), lastSeenAt: now())
        record.name = name
        record.kind = description.kind
        // Every write travels through iCloud to all devices, so the time is only kept roughly current.
        if now().timeIntervalSince(record.lastSeenAt) > Self.lastSeenInterval {
            record.lastSeenAt = now()
        }
        guard record != stored else { return }
        do {
            try storage.save(device: record, sync: syncEnabled(), keyID: newCardsKeyID, key: key)
        } catch {
            print("Error saving device record: \(error)")
        }
    }

    /// Takes a device off the list and makes it ask for the password again.
    /// For a device that may be in somebody else's hands the password and the data key are replaced first:
    /// the device is only reported as excluded once what it knows has stopped working.
    func exclude(deviceID: UUID, _ exclusion: Exclusion) async -> ExclusionResult {
        guard state == .unlocked, deviceID != storedDeviceID else { return .nothingChanged }
        var passwordReplaced = false
        if case .unknown(let newPassword) = exclusion {
            guard await beginRotation(newPassword: newPassword) else { return .nothingChanged }
            passwordReplaced = true
        }
        do {
            try storage.revoke(deviceID: deviceID, at: now(), sync: syncEnabled())
        } catch {
            print("Error excluding device: \(error)")
            return passwordReplaced ? .passwordReplacedOnly : .nothingChanged
        }
        storage.deleteDevice(id: deviceID)
        // The vault may have been locked while the new key was derived. The next open then finishes the rotation.
        guard state == .unlocked else { return .excluded }
        if finishRotation() {
            applyBiometricSetting()
        }
        refreshDevices()
        return .excluded
    }

    // MARK: - Cards

    /// New cards use the same key on every device, whichever key records that device could open.
    private var newCardsKeyID: UUID? {
        keys.keys.filter { !retiredKeyIDs.contains($0) }.min { $0.uuidString < $1.uuidString }
    }

    func cards() -> [Card] {
        guard let newCardsKeyID else { return [] }
        return storage.getAllCards(keys: keys, newCardsKeyID: newCardsKeyID, sync: syncEnabled())
    }

    func save(_ card: Card) throws {
        // Sealed with a key that was replaced elsewhere, the card would be lost once that key's record is gone.
        checkAccess()
        guard let newCardsKeyID, let key = keys[newCardsKeyID] else { throw VaultError.locked }
        try storage.save(card: card, sync: syncEnabled(), keyID: newCardsKeyID, key: key)
    }

    func notes() -> [SecureNote] {
        storage.getAllNotes(keys: keys)
    }

    func save(_ note: SecureNote) throws {
        checkAccess()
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
