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

    /// How a key this device holds stands towards its pin and the key records that are stored.
    private enum Standing {
        case valid
        /// It is not the pinned key: handovers have led the pin on to another key, or to two.
        case replaced
        /// No vault is stored any more.
        case vaultGone
        /// Its record is gone and other records are there, without proof that those took over.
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
    /// Set when the key this device writes with was replaced on another device, so only the password chosen there opens the vault.
    @Published private(set) var passwordChangedElsewhere = false
    /// Set when the password opened a vault that is not the one this device used last and did not grow out of it.
    /// Nothing but the user can tell a vault that was set up anew from one that somebody else put there.
    @Published private(set) var foundDifferentVault = false
    /// Devices that joined since this one last looked and that nobody here has confirmed yet.
    @Published private(set) var unacknowledgedDevices: [DeviceRecord] = []

    /// The key this device seals with while unlocked. It is always the pinned key.
    private var writeKey: DataKey?
    /// Keys that read what has not been moved to the write key yet and never write: those it replaced,
    /// and others that the password opened along with it.
    private var readOnlyKeys: [UUID: SymmetricKey] = [:]
    private let storage: KeychainAccessor
    private let syncEnabled: () -> Bool
    private let biometricsEnabled: () -> Bool
    private let adoptSync: () -> Void
    private let iterations: Int
    private let uptime: () -> TimeInterval
    private let defaults: UserDefaults
    private let describeDevice: @MainActor () -> DeviceDescription
    private let now: () -> Date
    private let promptForBiometricKey: (BiometricKeyStore, String) async -> DataKey?
    /// Stretches a password with the given number of rounds. Slow, so it runs off the main thread.
    private let stretch: (String, Int) async -> PasswordKey
    private static let openedHereKey = "vaultOpenedOnThisDevice"
    private static let deviceIDKey = "vaultDeviceID"
    private static let deviceNameKey = "vaultDeviceName"
    private static let knownDevicesKey = "vaultKnownDeviceIDs"
    private static let pinnedKeyKey = "vaultPinnedPublicKey"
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
         promptForBiometricKey: @escaping (BiometricKeyStore, String) async -> DataKey? = { store, reason in
             await Task.detached { store.load(reason: reason) }.value
         },
         stretch: @escaping (String, Int) async -> PasswordKey = { password, iterations in
             await Task.detached { VaultCrypto.stretch(password, iterations: iterations) }.value
         }) {
        self.storage = storage
        self.promptForBiometricKey = promptForBiometricKey
        self.stretch = stretch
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
        let passwordKey = await stretch(password, iterations)
        // A vault can arrive while the password is stretched.
        checkForExistingVault()
        guard state == .setupRequired, let created = makeVault(wrappedWith: passwordKey) else { return false }
        open(with: created, refreshingBiometricCopy: true)
        return true
    }

    func unlock(password: String) async -> Bool {
        refreshLockout()
        guard lockedOutUntil == nil else { return false }
        // Other devices write while the password is being stretched. What it opened only counts
        // if the records are still the ones it was tried on.
        var records = storage.vaultRecords()
        var opened: [UUID: SymmetricKey] = [:]
        while true {
            let tried = records
            opened = await Task.detached { VaultCrypto.unwrapAll(tried, password: password) }.value
            records = storage.vaultRecords()
            if records == tried {
                break
            }
        }
        var admitted = opened.isEmpty ? nil : admit(opened, records: records)
        if records.isEmpty, storage.legacyPasswordHash() == VaultCrypto.legacyHash(password) {
            admitted = await migrateLegacyVault(password: password).map { ($0, [:]) }
        }
        guard let admitted else {
            storage.failedAttempts.save(storage.failedAttempts.load().adding(failureAtUptime: uptime()))
            refreshLockout()
            return false
        }
        storage.deleteLegacyPasswordHash()
        clearFailedAttempts()
        open(with: admitted.key, alsoReading: admitted.extras, refreshingBiometricCopy: true)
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
        guard state == .locked, let copy = await promptForBiometricKey(biometricKeys, reason) else {
            canUnlockWithBiometrics = biometricKeys.hasKeys
            return false
        }
        // An exclusion or a replacement can arrive while the prompt is on screen. The copy counts only
        // while its key is the pinned one.
        checkAccess()
        guard state == .locked, settle(standing(of: copy, in: storage.vaultRecords())) else { return false }
        clearFailedAttempts()
        open(with: copy, refreshingBiometricCopy: false)
        return true
    }

    func lock() {
        guard state == .unlocked else { return }
        dropKeys()
        state = .locked
    }

    private func dropKeys() {
        writeKey = nil
        readOnlyKeys = [:]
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
        } else if let writeKey {
            settle(standing(of: writeKey, in: storage.vaultRecords()))
        } else if state == .locked {
            // A locked device holds no key, but its pin is enough to see a replacement as soon as it arrives.
            followHandovers(in: storage.vaultRecords())
        }
    }

    private func standing(of key: DataKey, in records: [VaultKeyRecord]) -> Standing {
        followHandovers(in: records)
        // A device that has no pin yet has to be shown the password once. Nothing was replaced for it.
        guard let pin else { return .orphaned }
        guard !pin.isContested, pin.key == key.identity else { return .replaced }
        if records.contains(where: { $0.id == key.id }) {
            return .valid
        }
        guard storage.hasRecord(id: key.id) == false else { return .unknown }
        switch storage.storedVault {
            case .present: return .orphaned
            case .unreadable: return .unknown
            case .absent: return .vaultGone
        }
    }

    /// Acts on what became of a key. True when it is still the one to write with.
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

    /// Decides what a password has opened is good for on this device. Only the pinned key is written with,
    /// and a device without a pin takes one here. The other keys come along to be read.
    /// A record that has the pinned id but holds another key is like any other record that is not the pinned one.
    private func admit(
        _ opened: [UUID: SymmetricKey], records: [VaultKeyRecord]) -> (key: DataKey, extras: [UUID: SymmetricKey])? {
        followHandovers(in: records)
        let replaced = replacedKeyIDs
        let usable = opened.filter { !replaced.contains($0.key) }.map { DataKey(id: $0.key, key: $0.value) }
        if pin == nil {
            // A key that handovers lead away from is not one to start with.
            let handovers = records.flatMap { $0.handovers ?? [] }
            let first = usable
                .filter { VaultCrypto.succession(of: $0.id, publicKey: $0.identity.publicKey, in: handovers) == .none }
                .min { $0.id.uuidString < $1.id.uuidString }
            pin = first.map { Pin(key: $0.identity) }
        }
        guard let pin, !usable.isEmpty else {
            passwordChangedElsewhere = true
            return nil
        }
        guard !pin.isContested, let key = usable.first(where: { $0.identity == pin.key }) else {
            foundDifferentVault = true
            return nil
        }
        // The password has opened the pinned key's record, so what it names as replaced is authentic.
        let named = Set(records.first { $0.id == key.id }?.replaces ?? []).subtracting([key.id])
        if !named.isSubset(of: replaced) {
            replacedKeyIDs = replaced.union(named)
        }
        let extras = opened.filter { $0.key != key.id && !replaced.contains($0.key) && !named.contains($0.key) }
        return (key, extras)
    }

    /// A vault from before encryption has no key yet, so one is made for it. Not on a device that knows
    /// another vault: the old password hash is put back as easily as any other item.
    private func migrateLegacyVault(password: String) async -> DataKey? {
        guard pin == nil else {
            foundDifferentVault = true
            return nil
        }
        let passwordKey = await stretch(password, iterations)
        guard pin == nil, storage.vaultRecords().isEmpty else { return nil }
        return makeVault(wrappedWith: passwordKey)
    }

    /// The user confirms that the vault found here is theirs, for example after resetting the app on another device.
    /// The password has to be entered once more afterwards.
    func acceptDifferentVault() {
        guard foundDifferentVault else { return }
        pin = nil
        foundDifferentVault = false
    }

    func verify(password: String) async -> Bool {
        let records = storage.vaultRecords()
        return await Task.detached { !VaultCrypto.unwrapAll(records, password: password).isEmpty }.value
    }

    func changePassword(to newPassword: String) async -> Bool {
        guard newPassword.count >= Self.minimumPasswordLength else { return false }
        checkAccess()
        guard let asked = writeKey else { return false }
        let passwordKey = await stretch(newPassword, iterations)
        // The key may have been replaced while the new password was stretched.
        // Its record must not come back then, least of all under a password the user goes on to trust.
        checkAccess()
        guard let key = writeKey, key.identity == asked.identity,
              let record = try? makeRecord(of: key, wrappedWith: passwordKey, handovers: storedHandovers(of: key)) else {
            return false
        }
        return save(record)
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

    /// A vault that starts on this device. Its key is made here, so nobody else holds it, and it becomes the pin.
    private func makeVault(wrappedWith passwordKey: PasswordKey) -> DataKey? {
        let key = DataKey(id: UUID(), key: SymmetricKey(size: .bits256))
        guard let record = try? VaultCrypto.makeRecord(id: key.id, wrappedWith: passwordKey, dataKey: key.key), save(record) else {
            return nil
        }
        pin = Pin(key: key.identity)
        return key
    }

    private func save(_ record: VaultKeyRecord) -> Bool {
        do {
            try storage.save(record: record, sync: syncEnabled())
            return true
        } catch {
            print("Error saving key record: \(error)")
            return false
        }
    }

    private func open(with key: DataKey, alsoReading extras: [UUID: SymmetricKey] = [:], refreshingBiometricCopy: Bool) {
        writeKey = key
        readOnlyKeys = extras
        reconcileSync()
        moveEntriesToWriteKey()
        retire(extras, under: key)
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

    /// Keeps the biometric copy of the write key in step with the setting. Turning it on needs an unlocked vault.
    func applyBiometricSetting() {
        guard biometricsEnabled() else {
            storage.biometricKeys.delete()
            canUnlockWithBiometrics = false
            return
        }
        guard let writeKey, Self.deviceHasBiometrics else { return }
        canUnlockWithBiometrics = storage.biometricKeys.save(writeKey)
    }

    static var deviceHasBiometrics: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    // MARK: - Key rotation

    /// The one key this device writes with, kept as its id and public signing key: nothing in it can sign a handover.
    /// A vault that does not hold this key is not the one this device knows, whatever password opens it.
    private struct Pin: Codable, Equatable {
        var key: Succession.Successor
        /// Two keys were signed in as the next after this one. That lasts until the user decides,
        /// even if one of the handovers is taken away again.
        var isContested = false
    }

    /// Set in six places and nowhere else: by a vault made on this device, by the first password that opens
    /// a vault here, by handovers that lead away from it, by this device replacing its key, and, to nothing,
    /// by the user accepting a different vault or resetting the app. Nothing sets it to whatever key happens to be at hand.
    private var pin: Pin? {
        get { defaults.data(forKey: Self.pinnedKeyKey).flatMap { try? JSONDecoder().decode(Pin.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.pinnedKeyKey) }
    }

    /// The keys the pin has moved on from, and those that the pinned key's record names as replaced.
    /// What a password opens under one of these ids is neither written with nor read.
    private var replacedKeyIDs: Set<UUID> {
        get { Set((defaults.stringArray(forKey: Self.replacedKeysKey) ?? []).compactMap(UUID.init)) }
        set { defaults.set(newValue.map(\.uuidString), forKey: Self.replacedKeysKey) }
    }

    /// Moves the pin along the handovers that start at it. Only a handover counts: signing one takes the
    /// replaced key itself, while a record that merely names a key as replaced can be written by anyone
    /// who reaches the keychain. Whoever holds a replaced key can sign handovers of their own later on;
    /// by then the pin is on the key that took over, for which they cannot sign.
    private func followHandovers(in records: [VaultKeyRecord]) {
        guard var pin, !pin.isContested else { return }
        let handovers = records.flatMap { $0.handovers ?? [] }
        switch VaultCrypto.succession(of: pin.key.id, publicKey: pin.key.publicKey, in: handovers) {
            case .none:
                break
            case .line(let successors):
                guard let newest = successors.last else { return }
                replacedKeyIDs.formUnion([pin.key.id] + successors.dropLast().map(\.id))
                self.pin = Pin(key: newest)
            case .contested:
                pin.isContested = true
                self.pin = pin
        }
    }

    /// Handovers prove themselves to whoever can check them, so a new record for a key carries over
    /// the stored ones as they are.
    private func storedHandovers(of key: DataKey) -> [Handover] {
        storage.vaultRecords().first { $0.id == key.id }?.handovers ?? []
    }

    /// The record names every key this device knows to be replaced, and those in `replacing` on top.
    /// That comes from this device's own knowledge, not from the stored records.
    private func makeRecord(
        of key: DataKey, wrappedWith passwordKey: PasswordKey,
        replacing: Set<UUID> = [], handovers: [Handover]) throws -> VaultKeyRecord {
        let replaces = replacedKeyIDs.union(replacing).subtracting([key.id]).sorted { $0.uuidString < $1.uuidString }
        return try VaultCrypto.makeRecord(
            id: key.id, wrappedWith: passwordKey, dataKey: key.key,
            replaces: replaces.isEmpty ? nil : replaces, handovers: handovers.isEmpty ? nil : handovers)
    }

    /// Replaces the password and the data key. The new password is stretched first, because that takes time
    /// in which this device can be locked and other devices write. Everything after it happens without a wait:
    /// the old key is sealed with the new one, the new key is stored under the new password, this device moves
    /// its pin, and only then does the old record go. Stopping after any of these leaves a vault that the
    /// next unlock brings to the same end. No record that the new password opens ever holds an old key.
    /// A device that has seen the replacement, open or locked, keeps to the new key: its pin is on it,
    /// and the excluded device cannot sign a handover away from it.
    /// A device that has not seen it yet cannot tell the genuine handover from one the excluded device signs
    /// with the old key, nor an old record put back from the current one. Finding two handovers it asks the user;
    /// finding only the false one, or only the old record, it follows that.
    /// True once the old password has stopped working. When false, nothing was replaced.
    private func replaceKeys(newPassword: String) async -> Bool {
        checkAccess()
        guard let asked = writeKey, newPassword.count >= Self.minimumPasswordLength else { return false }
        let passwordKey = await stretch(newPassword, iterations)
        checkAccess()
        guard let old = writeKey, old.identity == asked.identity else { return false }
        let new = DataKey(id: UUID(), key: SymmetricKey(size: .bits256))
        do {
            let handover = try VaultCrypto.makeHandover(from: old.id, key: old.key, to: new.id, key: new.key)
            let record = try makeRecord(
                of: new, wrappedWith: passwordKey, replacing: [old.id], handovers: storedHandovers(of: old) + [handover])
            try storage.save(
                retired: VaultCrypto.retire(old.key, id: old.id, at: now(), sealedBy: new.id, sealer: new.key), sync: syncEnabled())
            try storage.save(record: record, sync: syncEnabled())
        } catch {
            print("Error replacing the key: \(error)")
            return false
        }
        replacedKeyIDs.insert(old.id)
        pin = Pin(key: new.identity)
        writeKey = new
        // No other record stays: whatever the old password still opens, the excluded device opens too,
        // and a device that started out on such a key would go on writing with it.
        for id in storage.keyRecordIDs() where id != new.id {
            storage.deleteRecord(id: id)
        }
        moveEntriesToWriteKey()
        applyBiometricSetting()
        return true
    }

    /// Brings what the read-only keys seal under the write key: what replacing a key leaves to do, what a device
    /// behind on sync has saved with a replaced key since, and what belongs to another key the password opened.
    /// Runs on every open and whenever the lists are loaded.
    func moveEntriesToWriteKey() {
        guard let writeKey else { return }
        // A record of a replaced key has no business here: either its rotation stopped halfway or somebody put it back.
        let replaced = replacedKeyIDs.subtracting([writeKey.id])
        for record in storage.vaultRecords() where replaced.contains(record.id) {
            storage.deleteRecord(id: record.id)
        }
        readOnlyKeys.merge(storage.retiredKeys(under: readableKeys, now: now())) { held, _ in held }
        guard !readOnlyKeys.isEmpty else { return }
        storage.reseal(from: readOnlyKeys, to: writeKey.id, key: writeKey.key, sync: syncEnabled())
    }

    /// Another key under the same password comes from a device that set up a vault of its own. Its entries are
    /// taken over like those of a replaced key, and it is put away like one, so that what its device saves
    /// before it finds out is not lost. Of two such devices only the one with the lower key id does this:
    /// if each put the other's key away, no record would be left.
    private func retire(_ extras: [UUID: SymmetricKey], under writeKey: DataKey) {
        for (id, key) in extras where writeKey.id.uuidString < id.uuidString {
            do {
                try storage.save(
                    retired: VaultCrypto.retire(key, id: id, at: now(), sealedBy: writeKey.id, sealer: writeKey.key), sync: syncEnabled())
                storage.deleteRecord(id: id)
            } catch {
                print("Error retiring key \(id): \(error)")
            }
        }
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
        guard let writeKey else { return }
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
            try storage.save(device: record, sync: syncEnabled(), keyID: writeKey.id, key: writeKey.key)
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

    private var readableKeys: [UUID: SymmetricKey] {
        guard let writeKey else { return [:] }
        return readOnlyKeys.merging([writeKey.id: writeKey.key]) { _, write in write }
    }

    func cards() -> [Card] {
        guard let writeKey else { return [] }
        return storage.getAllCards(keys: readableKeys, newCardsKeyID: writeKey.id, sync: syncEnabled())
    }

    func save(_ card: Card) throws {
        // Sealed with a key that was replaced elsewhere, the card would be readable by whoever was shut out.
        checkAccess()
        guard let writeKey else { throw VaultError.locked }
        try storage.save(card: card, sync: syncEnabled(), keyID: writeKey.id, key: writeKey.key)
    }

    func notes() -> [SecureNote] {
        storage.getAllNotes(keys: readableKeys)
    }

    func save(_ note: SecureNote) throws {
        checkAccess()
        guard let writeKey else { throw VaultError.locked }
        try storage.save(note: note, sync: syncEnabled(), keyID: writeKey.id, key: writeKey.key)
    }

    func delete(itemID: String) {
        guard state == .unlocked else { return }
        storage.delete(itemID: itemID)
    }

    func applySyncSetting() {
        storage.setSync(syncEnabled())
    }
}
