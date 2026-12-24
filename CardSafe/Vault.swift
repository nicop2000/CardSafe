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

    /// How the keys a device holds stand towards the key records that are stored.
    private enum Standing {
        case valid
        /// Another key has provably taken over from them.
        case replaced
        /// No vault is stored any more.
        case vaultGone
        /// Their records are gone and other records are there, without proof that those took over.
        case orphaned
        /// The records could not be read.
        case unknown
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
    /// Set when the password opened a vault that is not the one this device used last and did not grow out of it.
    /// Nothing but the user can tell a vault that was set up anew from one that somebody else put there.
    @Published private(set) var foundDifferentVault = false
    /// Devices that joined since this one last looked and that nobody here has confirmed yet.
    @Published private(set) var unacknowledgedDevices: [DeviceRecord] = []

    private var currentKeys: [UUID: SymmetricKey] = [:]
    /// Keys that a current key replaced: they read what has not been moved yet and never write.
    private var retiredKeys: [UUID: SymmetricKey] = [:]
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
    private static let pinnedKeyKey = "vaultPinnedKeys"
    private static let replacedKeysKey = "vaultReplacedKeyIDs"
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
        guard !unlocked.isEmpty, admit(unlocked, records: records) else {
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
        guard state == .locked, settle(standing(of: unlocked)) else { return false }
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
        currentKeys = [:]
        retiredKeys = [:]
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
        } else if state == .unlocked, settle(standing(of: currentKeys)) {
            currentKeys = currentKeys.filter { !replacedKeyIDs.contains($0.key) }
        }
    }

    private func standing(of held: [UUID: SymmetricKey]) -> Standing {
        let records = storage.vaultRecords()
        noteHandovers(from: held, in: records)
        let current = held.keys.filter { !replacedKeyIDs.contains($0) }
        if current.isEmpty {
            return .replaced
        }
        if records.contains(where: { current.contains($0.id) }) {
            return .valid
        }
        guard current.allSatisfy({ storage.hasRecord(id: $0) == false }) else { return .unknown }
        return storage.hasPassword ? .orphaned : .vaultGone
    }

    /// Acts on what became of the held keys. True when they are still the vault's.
    @discardableResult
    private func settle(_ standing: Standing) -> Bool {
        switch standing {
            case .valid:
                return true
            case .unknown:
                // The biometric copy stays: once the keychain can be read again it may well still fit.
                return false
            case .replaced:
                lock()
                passwordChangedElsewhere = true
            case .orphaned:
                lock()
            case .vaultGone:
                dropKeys()
                passwordChangedElsewhere = false
                state = .setupRequired
        }
        forgetBiometricCopy()
        return false
    }

    /// Remembers which of the held keys another key has taken over from. Only a handover counts:
    /// making one takes the replaced key itself, while a record that merely names a key as replaced
    /// can be written by anyone who reaches the keychain.
    private func noteHandovers(from held: [UUID: SymmetricKey], in records: [VaultKeyRecord]) {
        let handovers = records.flatMap { $0.handovers ?? [] }
        for (id, key) in held {
            let handoverKey = VaultCrypto.handoverKey(for: key)
            let successors = VaultCrypto.successors(of: id, handoverKey: handoverKey, in: handovers)
            guard !successors.isEmpty else { continue }
            if !replacedKeyIDs.contains(id) {
                replacedKeyIDs.insert(id)
            }
            // Whoever holds the replaced key can add handovers of their own later on.
            // Moving the pin to what took over when this device first saw it keeps those out.
            if pinnedKeys[id] == handoverKey {
                pinnedKeys = pinnedKeys.filter { $0.key != id }.merging(successors) { pinned, _ in pinned }
            }
        }
    }

    /// Decides whether keys that a password has opened may be used on this device.
    private func admit(_ opened: [UUID: SymmetricKey], records: [VaultKeyRecord]) -> Bool {
        noteHandovers(from: opened, in: records)
        let current = opened.filter { !replacedKeyIDs.contains($0.key) }
        guard !current.isEmpty else {
            passwordChangedElsewhere = true
            return false
        }
        guard isKnownVault(current, handovers: records.flatMap { $0.handovers ?? [] }) else {
            foundDifferentVault = true
            return false
        }
        // The password has opened these records, so what they name as replaced is authentic.
        let succeeded = Set(records.filter { current[$0.id] != nil }.flatMap { $0.replaces ?? [] })
        if !succeeded.isSubset(of: replacedKeyIDs) {
            replacedKeyIDs.formUnion(succeeded)
        }
        return true
    }

    /// True when one of the keys is a pinned one or took over from it through genuine handovers.
    /// The id alone would not do: a record with a pinned id can hold any key under any password.
    private func isKnownVault(_ current: [UUID: SymmetricKey], handovers: [Handover]) -> Bool {
        let pinned = pinnedKeys
        guard !pinned.isEmpty else { return true }
        var known = pinned
        for (id, handoverKey) in pinned {
            known.merge(VaultCrypto.successors(of: id, handoverKey: handoverKey, in: handovers)) { pinned, _ in pinned }
        }
        return current.contains { id, key in known[id] == VaultCrypto.handoverKey(for: key) }
    }

    /// The user confirms that the vault found here is theirs, for example after resetting the app on another device.
    /// The password has to be entered once more afterwards.
    func acceptDifferentVault() {
        guard foundDifferentVault else { return }
        defaults.removeObject(forKey: Self.pinnedKeyKey)
        foundDifferentVault = false
    }

    func verify(password: String) async -> Bool {
        let records = storage.vaultRecords()
        return await Task.detached { !VaultCrypto.unwrapAll(records, password: password).isEmpty }.value
    }

    func changePassword(to newPassword: String) async -> Bool {
        guard state == .unlocked, newPassword.count >= Self.minimumPasswordLength else { return false }
        // Handovers prove themselves to whoever can check them, so they are carried over as they are.
        // What the new records name as replaced comes from this device's own knowledge, not from the stored records.
        let handovers = storedHandovers()
        for (id, key) in currentKeys {
            guard await makeRecord(password: newPassword, id: id, dataKey: key, handovers: handovers) != nil else {
                return false
            }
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
        foundDifferentVault = false
        for key in [Self.openedHereKey, Self.deviceIDKey, Self.deviceNameKey, Self.knownDevicesKey,
                    Self.pinnedKeyKey, Self.replacedKeysKey] {
            defaults.removeObject(forKey: key)
        }
        awaitsFirstUnlockHere = true
        refreshLockout()
        state = storage.hasPassword ? .locked : .setupRequired
    }

    /// The record names every key this device knows to be replaced, and those in `replacing` on top.
    private func makeRecord(
        password: String, id: UUID, dataKey: SymmetricKey,
        replacing: Set<UUID> = [], handovers: [Handover] = []) async -> [UUID: SymmetricKey]? {
        let iterations = iterations
        let replaces = replacedKeyIDs.union(replacing).subtracting([id]).sorted { $0.uuidString < $1.uuidString }
        let record = await Task.detached {
            try? VaultCrypto.makeRecord(
                id: id, password: password, dataKey: dataKey, iterations: iterations,
                replaces: replaces.isEmpty ? nil : replaces, handovers: handovers.isEmpty ? nil : handovers)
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

    private func open(with opened: [UUID: SymmetricKey], refreshingBiometricCopy: Bool) {
        currentKeys = opened.filter { !replacedKeyIDs.contains($0.key) }
        reconcileSync()
        moveEntriesFromReplacedKeys()
        pinWriteKey()
        markOpenedHere()
        registerThisDevice()
        passwordChangedElsewhere = false
        foundDifferentVault = false
        state = .unlocked
        refreshDevices()
        if refreshingBiometricCopy {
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
        canUnlockWithBiometrics = storage.biometricKeys.save(currentKeys)
    }

    static var deviceHasBiometrics: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    // MARK: - Key rotation

    /// The newest key this device has written with, kept as its id and handover key. A vault that holds
    /// neither it nor a key that took over from it is not the one this device knows, whatever password opens it.
    /// Several are pinned only between learning that the key was replaced and opening what replaced it.
    private var pinnedKeys: [UUID: SymmetricKey] {
        get {
            let stored = defaults.dictionary(forKey: Self.pinnedKeyKey) as? [String: Data] ?? [:]
            return Dictionary(uniqueKeysWithValues: stored.compactMap { id, key in UUID(uuidString: id).map { ($0, SymmetricKey(data: key)) } })
        }
        set {
            let stored = newValue.map { id, key in (id.uuidString, key.withUnsafeBytes { Data($0) }) }
            defaults.set(Dictionary(uniqueKeysWithValues: stored), forKey: Self.pinnedKeyKey)
        }
    }

    private func pinWriteKey() {
        guard let writeKeyID, let key = currentKeys[writeKeyID] else { return }
        let pin = [writeKeyID: VaultCrypto.handoverKey(for: key)]
        if pinnedKeys != pin {
            pinnedKeys = pin
        }
    }

    private func storedHandovers() -> [Handover] {
        var handovers: [Handover] = []
        let own = storage.vaultRecords().filter { currentKeys[$0.id] != nil }
        for handover in own.flatMap({ $0.handovers ?? [] }) where !handovers.contains(handover) {
            handovers.append(handover)
        }
        return handovers
    }

    /// Every key this device has learned to be replaced. It never writes with one of them again,
    /// even if its record turns up once more and the old password opens it.
    private var replacedKeyIDs: Set<UUID> {
        get { Set((defaults.stringArray(forKey: Self.replacedKeysKey) ?? []).compactMap(UUID.init)) }
        set { defaults.set(newValue.map(\.uuidString), forKey: Self.replacedKeysKey) }
    }

    /// Replaces the password and the data key. The steps are ordered so that stopping after any of them
    /// leaves a vault that the next unlock brings to the same end: the old keys are first sealed with the new one,
    /// then the new key is stored under the new password, and only then do the old records go.
    /// No record that the new password opens ever holds an old key, so bringing back a copy of any item
    /// cannot make the new password open the vault with a key the excluded device knows.
    /// True once the old password has stopped working.
    private func replaceKeys(newPassword: String) async -> Bool {
        checkAccess()
        guard state == .unlocked, newPassword.count >= Self.minimumPasswordLength else { return false }
        let old = currentKeys
        let id = UUID()
        let key = SymmetricKey(size: .bits256)
        var handovers = storedHandovers()
        do {
            for (oldID, oldKey) in old {
                try storage.save(
                    retired: VaultCrypto.retire(oldKey, id: oldID, at: now(), sealedBy: id, sealer: key), sync: syncEnabled())
                handovers.append(try VaultCrypto.makeHandover(from: oldID, key: oldKey, to: id, key: key))
            }
        } catch {
            print("Error retiring keys: \(error)")
            return false
        }
        guard await makeRecord(
            password: newPassword, id: id, dataKey: key, replacing: Set(old.keys), handovers: handovers) != nil else {
            return false
        }
        replacedKeyIDs.formUnion(old.keys)
        old.keys.forEach(storage.deleteRecord)
        // The vault may have been locked while the new key was derived. The next unlock then does the rest.
        guard state == .unlocked else { return true }
        currentKeys = [id: key]
        moveEntriesFromReplacedKeys()
        pinWriteKey()
        applyBiometricSetting()
        return true
    }

    /// Finishes what replacing a key leaves to do and takes over entries that a device behind on sync
    /// has saved with a replaced key since. Runs on every open and whenever the lists are loaded.
    func moveEntriesFromReplacedKeys() {
        guard let writeKeyID, let key = currentKeys[writeKeyID] else { return }
        // A record of a replaced key has no business here: either its rotation stopped halfway or somebody put it back.
        let replaced = replacedKeyIDs
        for record in storage.vaultRecords() where replaced.contains(record.id) {
            storage.deleteRecord(id: record.id)
        }
        retiredKeys = storage.retiredKeys(under: currentKeys, now: now())
        guard !retiredKeys.isEmpty else { return }
        storage.reseal(from: retiredKeys, to: writeKeyID, key: key, sync: syncEnabled())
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
        return storage.deviceRecords(keys: readableKeys).sorted { first, second in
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
        guard let writeKeyID, let key = currentKeys[writeKeyID] else { return }
        let present = storage.deviceRecords(keys: readableKeys)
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
            try storage.save(device: record, sync: syncEnabled(), keyID: writeKeyID, key: key)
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
            guard await replaceKeys(newPassword: newPassword) else { return .nothingChanged }
            passwordReplaced = true
        }
        do {
            try storage.revoke(deviceID: deviceID, at: now(), sync: syncEnabled())
        } catch {
            print("Error excluding device: \(error)")
            return passwordReplaced ? .passwordReplacedOnly : .nothingChanged
        }
        storage.deleteDevice(id: deviceID)
        if state == .unlocked {
            refreshDevices()
        }
        return .excluded
    }

    // MARK: - Cards

    /// New cards use the same key on every device, whichever key records that device could open.
    private var writeKeyID: UUID? {
        currentKeys.keys.min { $0.uuidString < $1.uuidString }
    }

    private var readableKeys: [UUID: SymmetricKey] {
        currentKeys.merging(retiredKeys) { current, _ in current }
    }

    func cards() -> [Card] {
        guard let writeKeyID else { return [] }
        return storage.getAllCards(keys: readableKeys, newCardsKeyID: writeKeyID, sync: syncEnabled())
    }

    func save(_ card: Card) throws {
        // Sealed with a key that was replaced elsewhere, the card would be readable by whoever was shut out.
        checkAccess()
        guard let writeKeyID, let key = currentKeys[writeKeyID] else { throw VaultError.locked }
        try storage.save(card: card, sync: syncEnabled(), keyID: writeKeyID, key: key)
    }

    func notes() -> [SecureNote] {
        storage.getAllNotes(keys: readableKeys)
    }

    func save(_ note: SecureNote) throws {
        checkAccess()
        guard let writeKeyID, let key = currentKeys[writeKeyID] else { throw VaultError.locked }
        try storage.save(note: note, sync: syncEnabled(), keyID: writeKeyID, key: key)
    }

    func delete(itemID: String) {
        guard state == .unlocked else { return }
        storage.delete(itemID: itemID)
    }

    func applySyncSetting() {
        storage.setSync(syncEnabled())
    }
}
