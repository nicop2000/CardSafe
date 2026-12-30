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
        /// Somebody else may hold the device, and with it the password, the data key and the secret: all three are replaced.
        case unknown(newPassword: String)
    }

    enum ExclusionResult: Equatable {
        case excluded
        case nothingChanged
        /// The password and the key are already replaced, but the device could not be taken off the list.
        case passwordReplacedOnly
    }

    /// Why no password opens the vault on this device yet.
    enum MissingSecret: Equatable {
        /// The vault came through iCloud and its secret has not been shown to this device.
        case neverReceived
        /// The secret stored here belongs to another vault than the one that is found now.
        case ofAnotherVault
        /// Another device has replaced the secret while excluding a device, and has left none for this one.
        case replacedElsewhere
        /// This device's vault was set up on its own, and another vault has taken its entries over.
        /// The secret that is wanted is that vault's.
        case joinedElsewhere
    }

    /// A vault that was set up on its own and lies in the same keychain as the one that is open here:
    /// a second device was set up before the first one's vault had reached it, or while sync was off.
    /// Each device reads only what its own vault holds until the two are joined.
    struct SeparateVault: Equatable, Identifiable {
        let keyID: UUID
        /// Joining leaves one of the two vaults, and which one does not depend on the device that joins them:
        /// it is the one whose key has the lower id. True when that is this vault and not the open one.
        /// Its password and its recovery sheet are then the ones that go on being valid.
        let remainsAfterJoin: Bool
        /// The user has said on this device that they do not know it. It is no longer reported, and it is still there.
        let isIgnored: Bool

        var id: UUID { keyID }
    }

    /// Why a separate vault was not taken over.
    enum JoinRejection: Error, Equatable {
        /// Not the words of a secret.
        case unreadable
        /// The words of the vault that is open here.
        case ownSecret
        /// A secret, but no separate vault here was wrapped with it.
        case ofAnotherVault
        case wrongPassword
        /// This vault was locked or replaced while the password was tried.
        case interrupted
        /// The open vault is the one that would remain, and nobody has shown that its recovery sheet exists.
        /// The other vault's sheet stops being valid, so joining would leave no sheet at all.
        case sheetNotKept
        case notStored
    }

    /// Whether a recovery sheet exists for the secret in use.
    enum RecoverySheetStanding: Equatable {
        /// The vault was made on this device and nobody has shown yet that its sheet exists.
        /// Until then the entries are not shown: without the sheet, losing this device loses them.
        case required
        /// No sheet is known of, on a device that did not make the vault. The app reminds and stays usable.
        case missing
        /// A sheet was kept, but for a secret that has been replaced since. Its words open nothing any more.
        case outdated
        case kept
    }

    /// How a device record stands towards what this device remembers of the other devices.
    enum DeviceStanding: Equatable {
        /// Taken note of here, with the public key its record carries now.
        case known
        case new
        /// Not taken note of here. It came with a vault that was joined with the open one on this device,
        /// so nobody has entered a password on it for this device to see.
        case joined
        /// Taken note of here, but with another public key than its record carries now.
        case keyChanged
        /// Excluded, and in the list all the same. It is never sent a secret and cannot be confirmed, only excluded again.
        case excluded
    }

    enum ForgottenPasswordResult {
        case replaced
        /// Neither Face ID nor Touch ID recognised the user.
        case notConfirmed
        /// The vault here is no longer the one the words belong to, or another device has replaced its key.
        case vaultChanged
        case notStored
    }

    /// Why words were not taken for the vault's secret.
    enum SecretRejection: Error, Equatable {
        /// Not the words of a secret: one is unknown, their number is wrong or the checksum fails.
        case unreadable
        /// A secret, but none of the key records here was wrapped with it.
        case ofAnotherVault
        case notStored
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

    @Published private(set) var state: State {
        didSet { refreshMissingSecret() }
    }
    /// Set while the vault is locked and this device lacks the secret its key records were wrapped with.
    /// Until the user enters the secret's words, the password is not asked for.
    @Published private(set) var missingSecret: MissingSecret?
    @Published private(set) var canUnlockWithBiometrics: Bool
    /// True while a vault exists that this device has never opened: it came from another device,
    /// and the lock screen says that the password chosen there is the one to enter.
    @Published private(set) var awaitsFirstUnlockHere: Bool
    /// Set while too many wrong passwords block further attempts.
    @Published private(set) var lockedOutUntil: Date?
    /// Set when the key this device writes with was replaced on another device, so only the password chosen there opens the vault.
    @Published private(set) var passwordChangedElsewhere = false
    /// Set when this device's vault was joined into another one elsewhere, until a vault is opened here.
    /// The secret and the password of the vault that remains are the ones to enter.
    @Published private(set) var joinedElsewhere: Bool
    /// The vaults that lie next to the open one and that this device cannot read. Empty while the vault is shut.
    @Published private(set) var separateVaults: [SeparateVault] = []
    /// Set when the last password opened a vault that is not the one this device used last and did not grow out of it.
    /// Nothing but the user can tell a vault that was set up anew from one that somebody else put there.
    @Published private(set) var foundDifferentVault = false
    /// Devices that joined since this one last looked and that nobody here has confirmed yet.
    @Published private(set) var unacknowledgedDevices: [DeviceRecord] = []
    /// Kept once the user has shown, by naming words from it, that the recovery sheet of the current secret exists,
    /// on this device or on another. A device that was given the secret's words counts it as kept from the start:
    /// the words came from the sheet, or from a device whose user was made to keep it.
    /// It says nothing while the vault is shut, and starts out as the standing that shows no entries.
    @Published private(set) var recoverySheet = RecoverySheetStanding.required

    var recoverySheetIsKept: Bool {
        recoverySheet == .kept
    }

    /// The key this device seals with while unlocked. It is always the pinned key.
    private var writeKey: DataKey?
    /// The secret the write key's record is wrapped with. An open vault always has it.
    private var writeSecret: VaultSecret?
    /// Keys that read what has not been moved to the write key yet and never write: those it replaced,
    /// and others that the password opened along with it.
    private var readOnlyKeys: [UUID: SymmetricKey] = [:]
    private let storage: KeychainAccessor
    /// What this device shares with its Apple Watch. Nil where there is nothing to share with.
    let watch: WatchShare?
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
    private let pickRecoveryPositions: () -> [Int]
    private let assumesRecoverySheet: Bool
    private static let openedHereKey = "vaultOpenedOnThisDevice"
    private static let deviceIDKey = "vaultDeviceID"
    private static let deviceNameKey = "vaultDeviceName"
    private static let knownDevicesKey = "vaultKnownDeviceKeys"
    private static let excludedDevicesKey = "vaultExcludedDeviceKeys"
    private static let pinnedKeyKey = "vaultPinnedPublicKey"
    private static let replacedKeysKey = "vaultReplacedKeyIDs"
    private static let keptSheetsKey = "vaultKeptRecoverySheets"
    private static let requiredSheetKey = "vaultRequiredRecoverySheet"
    private static let joinedElsewhereKey = "vaultJoinedElsewhere"
    private static let ignoredVaultsKey = "vaultIgnoredSeparateVaults"
    private static let joinedDevicesKey = "vaultDevicesFromJoin"
    private static let lastSeenInterval: TimeInterval = 3600
    private var lockoutExpiry: Task<Void, Never>?
    /// Set when the keychain could not be read when it was looked for a vault, as when the watch wakes the app
    /// on a locked iPhone. The vault counts as locked until it is known whether there is one.
    private var vaultIsUncertain: Bool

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
             await store.load(reason: reason)
         },
         stretch: @escaping (String, Int) async -> PasswordKey = { password, iterations in
             await Task.detached { VaultCrypto.stretch(password, iterations: iterations) }.value
         },
         recoveryPositions: @escaping () -> [Int] = { RecoveryCheck.randomPositions() },
         assumesRecoverySheet: Bool = false,
         watch: WatchShare? = nil) {
        self.watch = watch
        self.pickRecoveryPositions = recoveryPositions
        self.assumesRecoverySheet = assumesRecoverySheet
        self.storage = storage
        self.promptForBiometricKey = promptForBiometricKey
        self.stretch = stretch
        self.describeDevice = device
        self.now = now
        self.uptime = uptime
        self.defaults = defaults
        self.awaitsFirstUnlockHere = !defaults.bool(forKey: Self.openedHereKey)
        self.joinedElsewhere = defaults.bool(forKey: Self.joinedElsewhereKey)
        self.iterations = iterations
        self.syncEnabled = syncEnabled
        self.adoptSync = adoptSync
        self.biometricsEnabled = biometricsEnabled
        let storedVault = storage.storedVault
        self.state = storedVault == .absent ? .setupRequired : .locked
        self.vaultIsUncertain = storedVault == .unreadable
        self.canUnlockWithBiometrics = biometricsEnabled() && storage.biometricKeys.hasKeys
        refreshLockout()
        checkAccess()
        // The watch asks while the app is in the background, where nothing else looks for an exclusion.
        watch?.mayAnswer = { [weak self] in self?.mayAnswerWatch() ?? false }
    }

    /// Call before the app is seen. Takes in what could not be read when the app was started.
    func catchUpWithLaunch() {
        guard vaultIsUncertain else { return }
        let found = lookForVault()
        guard !vaultIsUncertain else { return }
        awaitsFirstUnlockHere = !defaults.bool(forKey: Self.openedHereKey)
        canUnlockWithBiometrics = biometricsEnabled() && storage.biometricKeys.hasKeys
        if state == .locked, found != state {
            state = found
        }
        refreshLockout()
        checkAccess()
    }

    private func lookForVault() -> State {
        let storedVault = storage.storedVault
        vaultIsUncertain = storedVault == .unreadable
        return storedVault == .absent ? .setupRequired : .locked
    }

    // MARK: - Locking

    /// While the setup screen is showing, a vault from another device can arrive through iCloud.
    /// Creating a second password then would leave two vaults that cannot read each other's entries.
    func checkForExistingVault() {
        guard state == .setupRequired, lookForVault() == .locked else { return }
        state = .locked
    }

    func createPassword(_ password: String) async -> Bool {
        checkForExistingVault()
        guard state == .setupRequired, password.count >= Self.minimumPasswordLength else { return false }
        return createVault(wrappedWith: await stretch(password, iterations))
    }

    private func createVault(wrappedWith passwordKey: PasswordKey) -> Bool {
        // A vault can arrive while the password is stretched.
        checkForExistingVault()
        let secret = VaultSecret()
        guard state == .setupRequired, let created = makeVault(wrappedWith: passwordKey, secret: secret) else {
            return false
        }
        open(with: created, secret: secret, refreshingBiometricCopy: true)
        return true
    }

    #if DEBUG
    /// Leaves what `createPassword` leaves, before the first screen is drawn, so that a UI test that is not
    /// about the setup starts at the entries.
    func createPasswordAtLaunch(_ password: String) {
        _ = createVault(wrappedWith: VaultCrypto.stretch(password, iterations: iterations))
    }
    #endif

    func unlock(password: String) async -> Bool {
        refreshLockout()
        guard lockedOutUntil == nil else { return false }
        // Other devices write while the password is being tried: key records, and envelopes that bring a secret.
        // What it opened only counts if everything it was tried on is still what is there.
        var ground = unlockGround()
        var opened: [UUID: SymmetricKey] = [:]
        while true {
            let tried = ground
            opened = await Task.detached {
                VaultCrypto.unwrapAll(tried.records, password: password, secrets: tried.secrets)
            }.value
            ground = unlockGround()
            if ground == tried {
                break
            }
        }
        let records = ground.records
        let secrets = ground.secrets
        // Without the secret of a record here, a password can be neither right nor wrong, so none is counted,
        // and the screen is told that the secret is what is missing.
        guard ground.missing == nil, records.contains(where: { record in secrets.contains { $0.id == record.secretID } }) else {
            if !records.isEmpty, records.allSatisfy({ replacedKeyIDs.contains($0.id) }) {
                // Only records of replaced keys are stored, and this device opens none of them.
                passwordChangedElsewhere = true
            }
            refreshMissingSecret()
            return false
        }
        foundDifferentVault = false
        guard !opened.isEmpty, let admitted = admit(opened, records: records) else {
            // A password that fits a different vault is not a wrong one: the user has to accept that vault first.
            if !foundDifferentVault {
                countFailedAttempt()
            }
            return false
        }
        // The password opened the record with one of these secrets, so the secret it names is among them.
        let secretID = records.first { $0.id == admitted.key.id }?.secretID
        guard let secret = secrets.first(where: { $0.id == secretID }) else { return false }
        clearFailedAttempts()
        open(with: admitted.key, secret: secret, alsoReading: admitted.extras, refreshingBiometricCopy: true)
        return true
    }

    /// Everything an unlock decides on. Taken before and after the password is tried, and compared.
    private struct UnlockGround: Equatable {
        let records: [VaultKeyRecord]
        let secrets: [VaultSecret]
        let missing: MissingSecret?
    }

    private func unlockGround() -> UnlockGround {
        let records = storage.vaultRecords()
        let atHand = secretsAtHand(for: records)
        return UnlockGround(
            records: records, secrets: atHand.secrets.sorted { $0.id.lexicographicallyPrecedes($1.id) }, missing: atHand.missing)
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

    private func countFailedAttempt() {
        storage.failedAttempts.save(storage.failedAttempts.load().adding(failureAtUptime: uptime()))
        refreshLockout()
    }

    private func clearFailedAttempts() {
        storage.failedAttempts.reset()
        refreshLockout()
    }

    /// Asks with a dialog of the system, unless `ask` does it in another way.
    func unlockWithBiometrics(reason: String, ask: ((BiometricKeyStore, String) async -> DataKey?)? = nil) async -> Bool {
        checkAccess()
        let biometricKeys = storage.biometricKeys
        guard state == .locked, let copy = await (ask ?? promptForBiometricKey)(biometricKeys, reason) else {
            canUnlockWithBiometrics = biometricKeys.hasKeys
            return false
        }
        // An exclusion or a replacement can arrive while the prompt is on screen. The copy counts only
        // while its key is the pinned one.
        checkAccess()
        let records = storage.vaultRecords()
        guard state == .locked, settle(standing(of: copy, in: records)) else { return false }
        // The copy is the data key itself and reads the entries without the secret. A vault opened without it
        // could show no words, change no password and tell nothing about its recovery sheet, so it stays shut,
        // and the lock screen asks for the secret.
        let secretID = records.first { $0.id == copy.id }?.secretID
        guard let secret = storage.secret.all().first(where: { $0.id == secretID }) else {
            refreshMissingSecret()
            return false
        }
        clearFailedAttempts()
        open(with: copy, secret: secret, refreshingBiometricCopy: false)
        return true
    }

    /// Which key the vault is open with. It tells an unlock that returns to the same vault from one that
    /// opens what has taken its place.
    var openKeyID: UUID? {
        writeKey?.id
    }

    func lock() {
        guard state == .unlocked else { return }
        dropKeys()
        state = .locked
    }

    private func dropKeys() {
        writeKey = nil
        writeSecret = nil
        readOnlyKeys = [:]
        unacknowledgedDevices = []
        separateVaults = []
    }

    private func forgetBiometricCopy() {
        storage.biometricKeys.delete()
        canUnlockWithBiometrics = false
    }

    /// What opens entries on this device without the password goes when the device is shut out or its key
    /// was replaced: the copy behind Face ID, and the copies the watch reads.
    private func forgetAccessWithoutPassword() {
        forgetBiometricCopy()
        watch?.switchOff()
    }

    /// Finds out whether another device has shut this one out or replaced the keys it holds.
    /// Call it when the app returns to the foreground and from time to time while it is open:
    /// both arrive through iCloud at any moment.
    func checkAccess() {
        defer {
            endWatchWithoutVault()
            noteExclusionsElsewhere()
            refreshMissingSecret()
            // Another device may have recorded the sheet as kept in the meantime.
            if state == .unlocked {
                refreshRecoverySheet()
                refreshSeparateVaults()
            }
        }
        guard state != .setupRequired else { return }
        if let storedDeviceID, storage.isRevoked(deviceID: storedDeviceID) == true {
            guard state != .excluded else { return }
            dropKeys()
            forgetAccessWithoutPassword()
            state = .excluded
        } else if let writeKey {
            settle(standing(of: writeKey, in: storage.vaultRecords()))
        } else if state == .locked {
            // A locked device holds no key, but its pin is enough to see a replacement as soon as it arrives.
            followHandovers(in: storage.vaultRecords())
        }
    }

    /// The watch reads its copies without a key of the vault, so a locked vault that is deleted elsewhere
    /// has to end that by itself. The pinned key's record is what tells: a device without a pin knows no
    /// vault, unless the pin is out of reach because the device was not unlocked since it restarted.
    private func endWatchWithoutVault() {
        guard let watch, watch.isOn else { return }
        let isGone = pin.map { storage.hasRecord(id: $0.key.id) == false } ?? (storage.storedVault != .unreadable)
        if isGone {
            watch.switchOff()
        }
    }

    /// False when it could not be read whether another device has excluded this one.
    private func mayAnswerWatch() -> Bool {
        checkAccess()
        guard let storedDeviceID else { return pin != nil }
        return storage.isRevoked(deviceID: storedDeviceID) == false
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
        forgetAccessWithoutPassword()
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
            let handovers = handovers(in: records)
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

    /// The user confirms that the vault found here is theirs, for example after resetting the app on another device.
    /// The password has to be entered once more afterwards.
    func acceptDifferentVault() {
        guard foundDifferentVault else { return }
        pin = nil
        foundDifferentVault = false
        setJoinedElsewhere(false)
    }

    /// Whether this is the vault's password. It counts nothing, so it is not for letting somebody in:
    /// that is what `confirm(password:)` is for.
    func verify(password: String) async -> Bool {
        let secrets = storage.secret.all()
        let records = storage.vaultRecords()
        return await Task.detached { !VaultCrypto.unwrapAll(records, password: password, secrets: secrets).isEmpty }.value
    }

    /// The password asked for inside the open app. A wrong one counts like a wrong one on the lock screen,
    /// and once the count costs a wait the vault locks, so the wait is spent there.
    func confirm(password: String) async -> Bool {
        guard state == .unlocked else { return false }
        let isRight = await verify(password: password)
        guard state == .unlocked else { return false }
        guard isRight else {
            countFailedAttempt()
            if lockedOutUntil != nil {
                lock()
            }
            return false
        }
        clearFailedAttempts()
        return true
    }

    /// A match counts only if it gives out the copy of the key the vault is open with. The system drops that copy
    /// when a face or finger is added, so nobody confirms anything with one they have just enrolled.
    func confirmWithBiometrics(reason: String) async -> Bool {
        guard state == .unlocked else { return false }
        let biometricKeys = storage.biometricKeys
        guard let copy = await promptForBiometricKey(biometricKeys, reason) else {
            canUnlockWithBiometrics = biometricKeys.hasKeys
            return false
        }
        return state == .unlocked && copy.id == writeKey?.id
    }

    func changePassword(to newPassword: String) async -> Bool {
        guard newPassword.count >= Self.minimumPasswordLength else { return false }
        checkAccess()
        guard let asked = writeKey, let secret = writeSecret else { return false }
        let passwordKey = await stretch(newPassword, iterations)
        // The key may have been replaced while the new password was stretched.
        // Its record must not come back then, least of all under a password the user goes on to trust.
        checkAccess()
        guard let key = writeKey, key.identity == asked.identity,
              let record = try? makeRecord(
                of: key, wrappedWith: passwordKey, secret: secret, handovers: storedHandovers(of: key)) else {
            return false
        }
        return save(record)
    }

    /// Whether a forgotten password can be replaced here without losing the entries. It takes the copy of the
    /// data key that Face ID or Touch ID gives out, and the lock screen must have no other question open.
    var canReplaceForgottenPassword: Bool {
        canUnlockWithBiometrics && isOnlyShutOrOpen
    }

    /// Whether nothing but the password stands between the user and the vault this device knows. A device that
    /// has no pin knows none yet: it has to be shown the password once, and could not tell whose words it is given.
    private var isOnlyShutOrOpen: Bool {
        guard state == .locked || state == .unlocked else { return false }
        return pin != nil && missingSecret == nil && !passwordChangedElsewhere && !foundDifferentVault && !joinedElsewhere
    }

    /// The secret in the words of the recovery sheet, if it is the one this device's vault is wrapped with.
    func secretOfThisVault(phrase: String) -> Result<VaultSecret, SecretRejection> {
        guard let secret = VaultSecret(phrase: phrase) else { return .failure(.unreadable) }
        let secretID = storage.vaultRecords().first { $0.id == pin?.key.id }?.secretID
        return secretID == secret.id ? .success(secret) : .failure(.ofAnotherVault)
    }

    /// Replaces a password nobody knows any more. The secret comes from the recovery sheet and the data key from
    /// the biometric copy, which the system gives out for a face or a finger and never for the device passcode.
    /// It is asked for last, so the key is in memory only while the record is written. The data key and the secret
    /// stay, so entries, other devices and the sheet are untouched. The vault is left as it was, locked or open.
    func replaceForgottenPassword(
        with newPassword: String, secret: VaultSecret, reason: String) async -> ForgottenPasswordResult {
        guard newPassword.count >= Self.minimumPasswordLength, isOnlyShutOrOpen else { return .vaultChanged }
        let passwordKey = await stretch(newPassword, iterations)
        let biometricKeys = storage.biometricKeys
        guard let copy = await promptForBiometricKey(biometricKeys, reason) else {
            canUnlockWithBiometrics = biometricKeys.hasKeys
            return .notConfirmed
        }
        // Another device can have excluded this one or replaced the key in the meantime.
        checkAccess()
        let records = storage.vaultRecords()
        guard isOnlyShutOrOpen, settle(standing(of: copy, in: records)),
              records.first(where: { $0.id == copy.id })?.secretID == secret.id else {
            return .vaultChanged
        }
        guard let record = try? makeRecord(
            of: copy, wrappedWith: passwordKey, secret: secret, handovers: storedHandovers(of: copy)) else {
            return .notStored
        }
        // Saving can fail after the record is stored, while its unsynced or synced twin is removed.
        guard save(record) || storage.vaultRecords().contains(record) else { return .notStored }
        clearFailedAttempts()
        return .replaced
    }

    func wipe() {
        do {
            try storage.resetEverything()
        } catch {
            print("Error resetting everything: \(error)")
        }
        watch?.switchOff()
        dropKeys()
        canUnlockWithBiometrics = false
        passwordChangedElsewhere = false
        foundDifferentVault = false
        joinedElsewhere = false
        for key in [Self.openedHereKey, Self.deviceIDKey, Self.deviceNameKey, Self.knownDevicesKey,
                    Self.excludedDevicesKey, Self.pinnedKeyKey, Self.replacedKeysKey, Self.keptSheetsKey,
                    Self.requiredSheetKey, Self.joinedElsewhereKey, Self.ignoredVaultsKey, Self.joinedDevicesKey] {
            defaults.removeObject(forKey: key)
        }
        awaitsFirstUnlockHere = true
        recoverySheet = .required
        refreshLockout()
        state = lookForVault()
        refreshMissingSecret()
    }

    /// A vault that starts on this device. Its key and its secret are made here, so nobody else holds them,
    /// and the key becomes the pin. The secret is stored first: a record whose secret was lost opens for nobody.
    /// A secret that is already here stays. Its vault may have been out of reach only for a while.
    private func makeVault(wrappedWith passwordKey: PasswordKey, secret: VaultSecret) -> DataKey? {
        let key = DataKey(id: UUID(), key: SymmetricKey(size: .bits256))
        guard (try? storage.secret.save(secret)) != nil,
              let record = try? VaultCrypto.makeRecord(id: key.id, wrappedWith: passwordKey, secret: secret, dataKey: key.key),
              save(record) else {
            return nil
        }
        pin = Pin(key: key.identity)
        if assumesRecoverySheet {
            recordSheetAsKept(of: secret)
        } else {
            defaults.set(secret.id, forKey: Self.requiredSheetKey)
        }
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

    /// A secret that an envelope brought is stored here and not before: by now the password has opened
    /// the pinned key with it.
    private func open(
        with key: DataKey, secret: VaultSecret, alsoReading extras: [UUID: SymmetricKey] = [:], refreshingBiometricCopy: Bool) {
        writeKey = key
        writeSecret = secret
        if !storage.secret.all().contains(secret) {
            do {
                try storage.secret.save(secret)
            } catch {
                print("Error saving the secret: \(error)")
            }
        }
        readOnlyKeys = extras
        reconcileSync()
        moveEntriesToWriteKey()
        retire(extras, under: key)
        markOpenedHere()
        registerThisDevice()
        passwordChangedElsewhere = false
        foundDifferentVault = false
        setJoinedElsewhere(false)
        // Before the state, so that no screen sees an open vault whose sheet is still required as anything else.
        refreshRecoverySheet()
        state = .unlocked
        refreshDevices()
        refreshSeparateVaults()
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

    nonisolated static var deviceHasBiometrics: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    // MARK: - Secret

    private func refreshMissingSecret() {
        let isShut = state == .locked || state == .excluded
        let missing = isShut ? secretsAtHand(for: storage.vaultRecords()).missing : nil
        if missing != missingSecret {
            missingSecret = missing
        }
    }

    /// The secrets a password can be tried with on the given records, and why none of them will do.
    /// A device that has a pin goes by the record of the pinned key: the secret of any other record is of
    /// no use to it. For that record it also takes the secret an envelope brings. The envelope decides
    /// nothing: which record is followed is settled by the pin and the handovers before it is looked at,
    /// and what it brings is only stored once the password has opened the pinned key with it.
    private func secretsAtHand(for records: [VaultKeyRecord]) -> (secrets: [VaultSecret], missing: MissingSecret?) {
        let held = storage.secret.all()
        followHandovers(in: records)
        let replaced = replacedKeyIDs
        let current = records.filter { !replaced.contains($0.id) }
        if let pin, !pin.isContested, let followed = current.first(where: { $0.id == pin.key.id }) {
            if held.contains(where: { $0.id == followed.secretID }) {
                return (held, nil)
            }
            if let received = secretFromEnvelope(for: [followed]) {
                return (held + [received], nil)
            }
            guard !held.isEmpty else { return (held, .neverReceived) }
            return (held, joinedElsewhere ? .joinedElsewhere : .replacedElsewhere)
        }
        // Without a record to follow, every record is a candidate, as it is for a new device: whichever the
        // password opens is held against the pin, or asked about, afterwards.
        let secrets = held + [secretFromEnvelope(for: current)].compactMap { $0 }
        let wanted = Set(current.map(\.secretID))
        guard !wanted.isEmpty, !secrets.contains(where: { wanted.contains($0.id) }) else { return (secrets, nil) }
        return (secrets, secrets.isEmpty ? .neverReceived : .ofAnotherVault)
    }

    /// The secret another device has left for this one when it replaced the secret, if it is the one that
    /// one of the records names. Anyone who reaches the keychain can put an envelope there, so one that names
    /// another data key or another secret than these records is not even opened.
    private func secretFromEnvelope(for records: [VaultKeyRecord]) -> VaultSecret? {
        guard let deviceID = storedDeviceID, let envelope = storage.envelope(for: deviceID),
              records.contains(where: { $0.id == envelope.keyID && $0.secretID == envelope.secretID }),
              !storage.secret.all().contains(where: { $0.id == envelope.secretID }) else {
            return nil
        }
        return storage.deviceKey.load()?.open(envelope, for: deviceID)
    }

    /// Takes the secret from the words another device or the recovery sheet shows. It is only kept if a
    /// key record here was wrapped with it. A record states that itself and anyone who reaches the keychain
    /// can write one, but a secret taken on their word still opens nothing without the password, and what
    /// the password then opens is held against the pin like any other vault. It is kept next to the secrets
    /// already here: the vault those belong to may come back.
    /// Nil when the secret was taken.
    func enterSecret(phrase: String) -> SecretRejection? {
        guard let secret = VaultSecret(phrase: phrase) else { return .unreadable }
        guard storage.vaultRecords().contains(where: { $0.secretID == secret.id }) else { return .ofAnotherVault }
        do {
            try storage.secret.save(secret)
        } catch {
            print("Error saving the secret: \(error)")
            return .notStored
        }
        // Whoever can give a device the words has the sheet, or a device that was made to keep it.
        rememberSheetAsKept(of: secret)
        refreshMissingSecret()
        return nil
    }

    /// The secret, to be shown so that another device or a sheet of paper can take it. Only an open vault gives it out.
    var secretToShow: VaultSecret? {
        state == .unlocked ? writeSecret : nil
    }

    /// Which words of the recovery sheet the user is asked for.
    func makeRecoveryCheck() -> RecoveryCheck {
        RecoveryCheck(positions: pickRecoveryPositions())
    }

    /// Records the sheet as kept if every answer is the word at its position. The record names the secret,
    /// so it does not carry over to another one, and it is passed on to the other devices.
    func confirmRecoverySheet(_ check: RecoveryCheck, answers: [String]) -> Bool {
        guard let secret = secretToShow, check.isPassed(by: answers, for: secret) else { return false }
        recordSheetAsKept(of: secret)
        refreshRecoverySheet()
        return true
    }

    /// The ids of the secrets whose sheet this device takes as kept.
    private var keptSheets: [Data] {
        defaults.array(forKey: Self.keptSheetsKey) as? [Data] ?? []
    }

    private func rememberSheetAsKept(of secret: VaultSecret) {
        guard !keptSheets.contains(secret.id) else { return }
        defaults.set(keptSheets + [secret.id], forKey: Self.keptSheetsKey)
    }

    private func recordSheetAsKept(of secret: VaultSecret) {
        rememberSheetAsKept(of: secret)
        do {
            try storage.markSheetKept(secretID: secret.id, sync: syncEnabled())
        } catch {
            print("Error passing on that the sheet is kept: \(error)")
        }
    }

    /// The sheet a vault made here requires is lifted by nothing but the check passed on this device.
    /// The note in the synced keychain can be written by anyone who reaches it, so it only ever spares a reminder.
    private func refreshRecoverySheet() {
        guard let secret = writeSecret else {
            recoverySheet = .required
            return
        }
        let kept = keptSheets
        let standing: RecoverySheetStanding = if kept.contains(secret.id) {
            .kept
        } else if defaults.data(forKey: Self.requiredSheetKey) == secret.id {
            .required
        } else if storage.isSheetKept(secretID: secret.id) {
            .kept
        } else {
            kept.isEmpty ? .missing : .outdated
        }
        if standing != recoverySheet {
            recoverySheet = standing
        }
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

    /// Set in seven places and nowhere else: by a vault made on this device, by the first password that opens
    /// a vault here, by handovers that lead away from it, by this device replacing its key, by this device joining
    /// its vault into one with a lower key id, and, to nothing, by the user accepting a different vault or
    /// resetting the app. Nothing sets it to whatever key happens to be at hand.
    private var pin: Pin? {
        get { defaults.data(forKey: Self.pinnedKeyKey).flatMap { try? JSONDecoder().decode(Pin.self, from: $0) } }
        set {
            defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.pinnedKeyKey)
            // The key that is followed is never one of those that are neither written with nor read.
            if let id = newValue?.key.id, replacedKeyIDs.contains(id) {
                replacedKeyIDs.remove(id)
            }
        }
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
        switch VaultCrypto.succession(of: pin.key.id, publicKey: pin.key.publicKey, in: handovers(in: records)) {
            case .none:
                break
            case .line(let successors, let viaJoin):
                guard let newest = successors.last else { return }
                watch?.switchOff()
                replacedKeyIDs.formUnion([pin.key.id] + successors.dropLast().map(\.id))
                self.pin = Pin(key: newest)
                // A key is only ever replaced together with the password, and a vault that took this one over has its own.
                passwordChangedElsewhere = true
                // This only picks what the lock screen says. It stays until a vault is opened here: a replacement
                // that is followed later does not undo that this device's vault went into another one.
                if viaJoin {
                    setJoinedElsewhere(true)
                }
            case .contested:
                watch?.switchOff()
                pin.isContested = true
                self.pin = pin
        }
    }

    /// The handovers the pin is moved along: those of replacements, which the key records carry,
    /// and those of joined vaults, which are stored by themselves.
    private func handovers(in records: [VaultKeyRecord]) -> [Handover] {
        records.flatMap { $0.handovers ?? [] } + storage.joinHandovers()
    }

    /// Handovers prove themselves to whoever can check them, so a new record for a key carries over
    /// the stored ones as they are.
    private func storedHandovers(of key: DataKey) -> [Handover] {
        storage.vaultRecords().first { $0.id == key.id }?.handovers ?? []
    }

    /// The record names every key this device knows to be replaced, and those in `replacing` on top.
    /// That comes from this device's own knowledge, not from the stored records.
    private func makeRecord(
        of key: DataKey, wrappedWith passwordKey: PasswordKey, secret: VaultSecret,
        replacing: Set<UUID> = [], handovers: [Handover]) throws -> VaultKeyRecord {
        let replaces = replacedKeyIDs.union(replacing).subtracting([key.id]).sorted { $0.uuidString < $1.uuidString }
        return try VaultCrypto.makeRecord(
            id: key.id, wrappedWith: passwordKey, secret: secret, dataKey: key.key,
            replaces: replaces.isEmpty ? nil : replaces, handovers: handovers.isEmpty ? nil : handovers)
    }

    /// Replaces the password, the data key and the secret. The new password is stretched first, because that
    /// takes time in which this device can be locked and other devices write. Everything after it happens
    /// without a wait: the new secret is stored next to the old one, the old key is sealed with the new one,
    /// the new secret is sealed to every remaining device this one has taken note of, the new key is stored
    /// under the new password and the new secret, this device moves its pin, and only then do the old record
    /// and the old secret go. Stopping after any of these leaves a vault that the next unlock brings to the
    /// same end, and this device holds the secret of whichever record is stored: the new secret is only
    /// forgotten again when the new record is known not to be there. No record that the new
    /// password opens ever holds an old key.
    /// The excluded device knows the old secret and never gets the new one, so the new password alone opens
    /// nothing for whoever holds it, and the stored record gives them nothing to guess the password against.
    /// It is remembered as excluded before anything is written, so that a replacement which stops halfway
    /// does not leave it among the devices that are sent the next secret.
    /// A device that has seen the replacement, open or locked, keeps to the new key: its pin is on it,
    /// and the excluded device cannot sign a handover away from it.
    /// A device that has not seen it yet cannot tell the genuine handover from one the excluded device signs
    /// with the old key, nor an old record put back from the current one. Finding two handovers it asks the user;
    /// finding only the false one, or only the old record, it follows that.
    /// True once the old password has stopped working. When false, nothing was replaced.
    private func replaceKeys(newPassword: String, excluding excluded: UUID) async -> Bool {
        checkAccess()
        guard let asked = writeKey, newPassword.count >= Self.minimumPasswordLength else { return false }
        let passwordKey = await stretch(newPassword, iterations)
        checkAccess()
        guard let old = writeKey, old.identity == asked.identity else { return false }
        let oldSecret = writeSecret
        let new = DataKey(id: UUID(), key: SymmetricKey(size: .bits256))
        let secret = VaultSecret()
        let remembered = (known: knownDevices, excluded: excludedDevices)
        // A vault that was set up on its own is not this vault's to delete: nothing here holds its key, so with
        // its record its entries would be gone for good. It is told by its secret. A record wrapped with the
        // secret that is replaced here is one the excluded device can have written, whatever it looks like.
        let separate = separateRecords().filter { $0.secretID != oldSecret?.id }
        rememberAsExcluded(excluded, fingerprint: fingerprint(ofDevice: excluded))
        let recipients = remainingDevices(afterExcluding: excluded).keepingAccess
        do {
            try storage.secret.save(secret)
            let handover = try VaultCrypto.makeHandover(from: old.id, key: old.key, to: new.id, key: new.key)
            let record = try makeRecord(
                of: new, wrappedWith: passwordKey, secret: secret, replacing: [old.id],
                handovers: storedHandovers(of: old) + [handover])
            try storage.save(
                retired: VaultCrypto.retire(old.key, id: old.id, at: now(), sealedBy: new.id, sealer: new.key), sync: syncEnabled())
            // Before the record, so that a device which sees the record finds its envelope.
            for device in recipients {
                try storage.save(
                    envelope: DeviceKey.seal(secret, for: device.id, publicKey: device.publicKey, keyID: new.id), sync: syncEnabled())
            }
            try storage.save(record: record, sync: syncEnabled())
        } catch {
            print("Error replacing the key: \(error)")
            // Storing an item is two steps, and the record is in the keychain after the first. Reported as
            // failed after that, it is there all the same: the other devices follow it, and so does this one.
            switch storage.hasRecord(id: new.id) {
                case true?:
                    break
                case false?:
                    storage.secret.forget(secret)
                    knownDevices = remembered.known
                    excludedDevices = remembered.excluded
                    return false
                case nil:
                    // Whether the record is there cannot be told now. The secret stays in case it is.
                    return false
            }
        }
        replacedKeyIDs.insert(old.id)
        pin = Pin(key: new.identity)
        writeKey = new
        writeSecret = secret
        // No other record of this vault stays: whatever the old password and the old secret still open, the
        // excluded device opens too, and a device that started out on such a key would go on writing with it.
        let separateKeys = Set(separate.map(\.id))
        for id in storage.keyRecordIDs() where id != new.id && !separateKeys.contains(id) {
            storage.deleteRecord(id: id)
        }
        if let oldSecret {
            storage.secret.forget(oldSecret)
        }
        // What an earlier replacement left for the excluded device, or for one that is no longer taken note of.
        let kept = Set(recipients.map { VaultItemKind.envelope.key(for: $0.id) })
        for key in storage.envelopeKeys() where !kept.contains(key) {
            if let keyID = storage.keyID(ofEnvelope: key), separateKeys.contains(keyID) {
                continue
            }
            storage.deleteEnvelope(key: key)
        }
        storage.forgetKeptSheets(except: [secret.id] + separate.map(\.secretID))
        moveEntriesToWriteKey()
        applyBiometricSetting()
        refreshRecoverySheet()
        return true
    }

    /// Brings what the read-only keys seal under the write key: what replacing a key leaves to do, what a device
    /// behind on sync has saved with a replaced key since, and what belongs to a vault that was joined with
    /// this one. Runs on every open and whenever the lists are loaded.
    func moveEntriesToWriteKey() {
        guard let writeKey else { return }
        finishTakeOvers(under: writeKey)
        // A record of a replaced key has no business here: either its rotation stopped halfway or somebody put it back.
        let replaced = replacedKeyIDs.subtracting([writeKey.id])
        for record in storage.vaultRecords() where replaced.contains(record.id) {
            storage.deleteRecord(id: record.id)
        }
        readOnlyKeys.merge(storage.retiredKeys(under: readableKeys, now: now())) { held, _ in held }
        // A key whose record still stands belongs to a vault that is not joined with this one, although the
        // password opens it here. Its devices read by it alone, so its entries stay under it until it is put away.
        let stored = Set(storage.vaultRecords().map(\.id))
        let movable = readOnlyKeys.filter { !stored.contains($0.key) }
        guard !movable.isEmpty else { return }
        // The record of an excluded device stays under the key it came with, and goes when that key does.
        storage.reseal(from: movable, to: writeKey.id, key: writeKey.key, sync: syncEnabled()) { device in
            standing(of: device) == .excluded
        }
    }

    /// Another key under the same password comes from a device that set up a vault of its own. Its entries are
    /// taken over like those of a replaced key, and it is put away like one, so that what its device saves
    /// before it finds out is not lost. Only a device whose key has the lower id does this, as in every join.
    /// A device whose key has the higher id reads the other entries and goes on with its own key and its own
    /// recovery sheet until the other device or the user joins the two.
    private func retire(_ extras: [UUID: SymmetricKey], under writeKey: DataKey) {
        for (id, key) in extras where VaultCrypto.precedes(writeKey.id, id) {
            do {
                try putAway(DataKey(id: id, key: key), under: writeKey)
                replacedKeyIDs.insert(id)
            } catch {
                print("Error retiring key \(id): \(error)")
            }
        }
    }

    // MARK: - Separate vaults

    private var ignoredVaults: Set<UUID> {
        get { Set((defaults.stringArray(forKey: Self.ignoredVaultsKey) ?? []).compactMap(UUID.init)) }
        set { defaults.set(newValue.map(\.uuidString), forKey: Self.ignoredVaultsKey) }
    }

    private func setJoinedElsewhere(_ joined: Bool) {
        defaults.set(joined, forKey: Self.joinedElsewhereKey)
        if joined != joinedElsewhere {
            joinedElsewhere = joined
        }
    }

    /// The records of keys this device neither writes with nor reads, and that nothing here has replaced.
    /// A record that the password opened along with the pinned one is not among them: its entries are read already.
    private func separateRecords() -> [VaultKeyRecord] {
        guard let writeKey else { return [] }
        let replaced = replacedKeyIDs
        let readable = readableKeys
        return storage.vaultRecords().filter { $0.id != writeKey.id && !replaced.contains($0.id) && readable[$0.id] == nil }
    }

    private func refreshSeparateVaults() {
        let ignored = ignoredVaults
        let own = writeKey?.id
        let found = separateRecords().map { record in
            SeparateVault(
                keyID: record.id, remainsAfterJoin: own.map { VaultCrypto.precedes(record.id, $0) } ?? false,
                isIgnored: ignored.contains(record.id))
        }
        if found != separateVaults {
            separateVaults = found
        }
    }

    /// The user does not know the vault. Nothing is deleted: it is only no longer reported on this device.
    func ignore(_ vault: SeparateVault) {
        ignoredVaults.insert(vault.keyID)
        refreshSeparateVaults()
    }

    /// Reads the words of a separate vault's secret. Nothing is stored yet: if the open vault remains, the
    /// secret is only needed until the other key is put away, and if the other one remains, it is kept
    /// once the two are joined.
    func secret(ofSeparateVault phrase: String) -> Result<VaultSecret, JoinRejection> {
        guard let secret = VaultSecret(phrase: phrase) else { return .failure(.unreadable) }
        guard separateRecords().contains(where: { $0.secretID == secret.id }) else {
            return .failure(secret == writeSecret ? .ownSecret : .ofAnotherVault)
        }
        return .success(secret)
    }

    /// How many more wrong passwords are free before the next one costs a wait.
    var attemptsBeforeWait: Int {
        max(0, FailedAttempts.freeAttempts - storage.failedAttempts.load().count)
    }

    /// Joins a separate vault with the open one. Whoever enters its secret and its password has shown that it is
    /// theirs. The vault whose key has the lower id remains, whichever device does the joining: two devices
    /// that each join before they have heard of the other then write the same handover, put the same key away
    /// and delete the same record, so nothing they write contradicts the other.
    /// If the open vault remains, its recovery sheet has to be kept first, because the other one's stops being valid.
    /// A wrong password counts like a wrong one on the lock screen: this is the one place where somebody who
    /// holds the open device and the other vault's sheet can try passwords on that vault.
    /// The right one clears no count, because it is not the password of the vault that is open.
    /// Nil once the vaults are joined.
    func join(vaultWith secret: VaultSecret, password: String) async -> JoinRejection? {
        checkAccess()
        guard let asked = writeKey else { return .interrupted }
        let records = separateRecords().filter { $0.secretID == secret.id }
        guard !records.isEmpty else { return .ofAnotherVault }
        guard recoverySheetIsKept || records.allSatisfy({ VaultCrypto.precedes($0.id, asked.id) }) else { return .sheetNotKept }
        let opened = await Task.detached { VaultCrypto.unwrapAll(records, password: password, secrets: [secret]) }.value
        // This vault can be locked or replaced while the password is tried.
        checkAccess()
        guard let key = writeKey, key.identity == asked.identity else { return .interrupted }
        guard !opened.isEmpty else {
            countFailedAttempt()
            if lockedOutUntil != nil {
                lock()
            }
            return .wrongPassword
        }
        for (id, other) in opened.sorted(by: { VaultCrypto.precedes($0.key, $1.key) }) {
            do {
                try join(DataKey(id: id, key: other), wrappedWith: secret)
            } catch {
                print("Error joining with key \(id): \(error)")
                return .notStored
            }
        }
        moveEntriesToWriteKey()
        registerThisDevice()
        refreshDevices()
        refreshSeparateVaults()
        return nil
    }

    /// The devices that came with a vault this device joined with its own. They are shown to the user
    /// to be confirmed, and until then none of them is sent a secret: whoever holds the other vault's
    /// data key can have written a device record there, and a device that vault had excluded still holds it.
    private var devicesFromJoin: Set<UUID> {
        get { Set((defaults.stringArray(forKey: Self.joinedDevicesKey) ?? []).compactMap(UUID.init)) }
        set { defaults.set(newValue.map(\.uuidString), forKey: Self.joinedDevicesKey) }
    }

    /// Joins the vault of the given key with the open one. If the open vault remains, the other key is put
    /// away under the write key and read from then on. If the other vault remains, this device moves over:
    /// its own key is put away under the other one, which becomes the pinned key it writes with, and the
    /// other vault's secret, whose words the user has just given, becomes the one it holds.
    private func join(_ other: DataKey, wrappedWith secret: VaultSecret) throws {
        guard let own = writeKey else { throw VaultError.locked }
        let arriving = storage.deviceRecords(keys: [other.id: other.key]).filter { standing(of: $0) == .new }
        if VaultCrypto.precedes(own.id, other.id) {
            try putAway(other, under: own)
            replacedKeyIDs.insert(other.id)
            readOnlyKeys[other.id] = other.key
        } else {
            let ownSecret = writeSecret
            // The secret is stored after the handover: stopped in between, this device follows the handover
            // at its next look and asks for the words again, which is better than holding two secrets
            // for two vaults that still stand.
            try putAway(own, under: other)
            do {
                try storage.secret.save(secret)
            } catch {
                print("Error saving the secret: \(error)")
            }
            // Whoever can give a device the words has the sheet, or a device that was made to keep it.
            rememberSheetAsKept(of: secret)
            replacedKeyIDs.insert(own.id)
            pin = Pin(key: other.identity)
            writeKey = other
            writeSecret = secret
            readOnlyKeys[own.id] = own.key
            if let ownSecret, ownSecret != secret {
                storage.secret.forget(ownSecret)
            }
            // What an earlier replacement in the vault that is left behind had sealed to this device.
            storage.deleteEnvelope(key: VaultItemKind.envelope.key(for: thisDeviceID))
            applyBiometricSetting()
            refreshRecoverySheet()
        }
        devicesFromJoin.formUnion(arriving.map(\.id))
    }

    /// Puts the key of one vault away under the key of the vault that remains and leads its devices there.
    /// The key is sealed with the remaining key first, so that from then on every device of that vault reads
    /// what the other one holds, and whatever its devices save before they find out. Then the handover is
    /// signed with the key that is put away: a device that goes by that key follows it, locks and asks for
    /// the remaining vault's secret and password. Only then does the other record go. The remaining vault's
    /// record is not written at all, so a password that is changed at the same time on another device is not undone.
    /// Stopping after any of these leaves a state that `finishTakeOvers` or a second run brings to the same end.
    private func putAway(_ absorbed: DataKey, under remaining: DataKey) throws {
        // Without the remaining record there would be nothing for the handover to lead to, and no record at all afterwards.
        guard storage.vaultRecords().contains(where: { $0.id == remaining.id }) else { throw VaultError.locked }
        if storage.retiredKeys(under: [remaining.id: remaining.key], now: now())[absorbed.id] == nil {
            try storage.save(
                retired: VaultCrypto.retire(absorbed.key, id: absorbed.id, at: now(), sealedBy: remaining.id, sealer: remaining.key),
                sync: syncEnabled())
        }
        let stored = VaultCrypto.succession(of: absorbed.id, publicKey: absorbed.identity.publicKey, in: storage.joinHandovers())
        if stored != .line([remaining.identity], viaJoin: true) {
            try storage.save(
                joinHandover: VaultCrypto.makeHandover(
                    from: absorbed.id, key: absorbed.key, to: remaining.id, key: remaining.key, kind: .join),
                sync: syncEnabled())
        }
        storage.deleteRecord(id: absorbed.id)
    }

    /// A key that is put away under the write key while its record still stands and nothing here knows it as
    /// replaced: joining stopped halfway, on this device or on another one. The key is at hand, so the rest is done here.
    private func finishTakeOvers(under writeKey: DataKey) {
        let records = storage.vaultRecords()
        guard records.count > 1 else { return }
        let replaced = replacedKeyIDs
        let retired = storage.retiredKeys(under: [writeKey.id: writeKey.key], now: now())
        for record in records where VaultCrypto.precedes(writeKey.id, record.id) && !replaced.contains(record.id) {
            guard let key = retired[record.id] else { continue }
            do {
                try putAway(DataKey(id: record.id, key: key), under: writeKey)
                replacedKeyIDs.insert(record.id)
            } catch {
                print("Error taking over key \(record.id): \(error)")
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

    /// The devices this one has taken note of, each with the fingerprint of the public key its record carried then.
    /// A record is sealed with the data key alone, and whoever holds a device that is about to be excluded has
    /// that key: they can write a record of their own or put their public key into another device's.
    /// Such a record is not among these, so no new secret is sealed to it.
    private var knownDevices: [UUID: Data] {
        get { fingerprints(forKey: Self.knownDevicesKey) }
        set { setFingerprints(newValue, forKey: Self.knownDevicesKey) }
    }

    /// The devices excluded on this device, each with the fingerprint of the public key its record carried,
    /// or with none if it had no record. Whoever holds an excluded device can put its record back and delete
    /// the note in the keychain that it is excluded. This list is out of their reach.
    private var excludedDevices: [UUID: Data] {
        get { fingerprints(forKey: Self.excludedDevicesKey) }
        set { setFingerprints(newValue, forKey: Self.excludedDevicesKey) }
    }

    private func fingerprint(ofDevice id: UUID) -> Data? {
        devices().first { $0.id == id }.map { DeviceKey.fingerprint(of: $0.publicKey) }
    }

    private func fingerprints(forKey key: String) -> [UUID: Data] {
        let stored = defaults.dictionary(forKey: key) as? [String: Data] ?? [:]
        return Dictionary(uniqueKeysWithValues: stored.compactMap { id, fingerprint in UUID(uuidString: id).map { ($0, fingerprint) } })
    }

    private func setFingerprints(_ fingerprints: [UUID: Data], forKey key: String) {
        defaults.set(Dictionary(uniqueKeysWithValues: fingerprints.map { ($0.key.uuidString, $0.value) }), forKey: key)
    }

    private func rememberAsExcluded(_ id: UUID, fingerprint: Data?) {
        knownDevices[id] = nil
        excludedDevices[id] = fingerprint ?? Data()
    }

    /// Another device's exclusion reaches this one as a note in the keychain, which whoever holds the excluded
    /// device can delete again. Once this device has seen the note for a device it knows, it keeps that itself.
    private func noteExclusionsElsewhere() {
        for (id, fingerprint) in knownDevices where storage.isRevoked(deviceID: id) == true {
            rememberAsExcluded(id, fingerprint: fingerprint)
        }
    }

    /// A record counts as excluded by its id and by its public key: the key of an excluded device under a
    /// new id is still a key its holder can open envelopes with. The note in the keychain is the weaker sign,
    /// for a device that did not do the excluding itself. This device's own record is its own whatever key
    /// somebody wrote into it: it puts its key back there the next time it opens the vault.
    func standing(of device: DeviceRecord) -> DeviceStanding {
        guard device.id != storedDeviceID else { return .known }
        let fingerprint = DeviceKey.fingerprint(of: device.publicKey)
        let excluded = excludedDevices
        if excluded[device.id] != nil || excluded.values.contains(fingerprint) || storage.isRevoked(deviceID: device.id) == true {
            return .excluded
        }
        guard let remembered = knownDevices[device.id] else { return devicesFromJoin.contains(device.id) ? .joined : .new }
        return remembered == fingerprint ? .known : .keyChanged
    }

    /// The devices that have opened the vault, this one first. A device that only received the items
    /// through iCloud and never entered the password is not among them: it cannot write a record.
    /// The record of an excluded device that is found again is among them, so that it does not go unseen.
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
        let own = storedDeviceID
        let unacknowledged = devices().filter { $0.id != own && standing(of: $0) != .known }
        if unacknowledged != unacknowledgedDevices {
            unacknowledgedDevices = unacknowledged
        }
    }

    /// The user says that the device is theirs. What is remembered is the record they were shown, with its
    /// public key: a record of the same device that carries another key later on is not the known one.
    /// An excluded device does not become known this way.
    func acknowledge(_ device: DeviceRecord) {
        guard standing(of: device) != .excluded else { return }
        knownDevices[device.id] = DeviceKey.fingerprint(of: device.publicKey)
        refreshDevices()
    }

    /// What becomes of the other devices when the given one is excluded as unknown and the secret is replaced:
    /// those this device has taken note of are sent the new secret, the others have to be given its words.
    /// A record with the public key of the one that is excluded goes with it, and one that was excluded
    /// before is in neither list.
    func remainingDevices(afterExcluding excluded: UUID) -> (keepingAccess: [DeviceRecord], needingWords: [DeviceRecord]) {
        let own = storedDeviceID
        let all = devices()
        let leaving = Set(all.filter { $0.id == excluded }.map { DeviceKey.fingerprint(of: $0.publicKey) })
        let others = all.filter { $0.id != own && $0.id != excluded && standing(of: $0) != .excluded }
        let keeping = others.filter {
            standing(of: $0) == .known && !leaving.contains(DeviceKey.fingerprint(of: $0.publicKey))
                && DeviceKey.isPublicKey($0.publicKey)
        }
        return (keeping, others.filter { !keeping.contains($0) })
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
        if let storedDeviceID, storage.isRevoked(deviceID: storedDeviceID) == true {
            // The excluded id stays excluded, and so does its key pair: the device that excluded this one
            // remembers both. This device returns as a new entry that the others get to see.
            defaults.removeObject(forKey: Self.deviceIDKey)
            storage.deviceKey.delete()
        }
        guard let writeKey else { return }
        // The key pair is made here, the first time the device opens the vault, and again if its private half is gone.
        let deviceKey: DeviceKey
        do {
            deviceKey = try storage.deviceKey.loadOrCreate()
        } catch {
            // A key that cannot be read now may be readable later. Replacing it would lose what is sealed to it.
            print("Error reading the device key: \(error)")
            return
        }
        let present = storage.deviceRecords(keys: readableKeys)
        if defaults.object(forKey: Self.knownDevicesKey) == nil {
            // The devices that are there when this one joins are taken as the user's, with the public keys
            // their records carry now. The user has just given this device the words and the password,
            // and a record that somebody slipped in before shows up as a new device on every older device.
            knownDevices = Dictionary(present.map { ($0.id, DeviceKey.fingerprint(of: $0.publicKey)) }) { first, _ in first }
        }
        let id = thisDeviceID
        let description = describeDevice()
        let stored = present.first { $0.id == id }
        let name = chosenDeviceName ?? description.name
        var record = stored ?? DeviceRecord(
            id: id, name: name, kind: description.kind, publicKey: deviceKey.publicKey, addedAt: now(), lastSeenAt: now())
        record.name = name
        record.kind = description.kind
        // Also puts this device's key back where somebody has written another into its record.
        record.publicKey = deviceKey.publicKey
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
    /// For a device that may be in somebody else's hands the password, the data key and the secret are replaced first:
    /// the device is only reported as excluded once what it knows has stopped working.
    func exclude(deviceID: UUID, _ exclusion: Exclusion) async -> ExclusionResult {
        guard state == .unlocked, deviceID != storedDeviceID else { return .nothingChanged }
        let fingerprint = fingerprint(ofDevice: deviceID)
        var passwordReplaced = false
        if case .unknown(let newPassword) = exclusion {
            guard await replaceKeys(newPassword: newPassword, excluding: deviceID) else { return .nothingChanged }
            passwordReplaced = true
        }
        do {
            try storage.revoke(deviceID: deviceID, at: now(), sync: syncEnabled())
        } catch {
            print("Error excluding device: \(error)")
            return passwordReplaced ? .passwordReplacedOnly : .nothingChanged
        }
        if !passwordReplaced {
            rememberAsExcluded(deviceID, fingerprint: fingerprint)
        }
        storage.deleteDevice(id: deviceID)
        storage.deleteEnvelope(key: VaultItemKind.envelope.key(for: deviceID))
        if state == .unlocked {
            refreshDevices()
            refreshSeparateVaults()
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
        return storage.getAllCards(keys: readableKeys)
    }

    func save(_ card: Card) throws {
        // Sealed with a key that was replaced elsewhere, the card would be readable by whoever was shut out.
        checkAccess()
        guard let writeKey else { throw VaultError.locked }
        try storage.save(card: card, sync: syncEnabled(), keyID: writeKey.id, key: writeKey.key)
        refreshWatchCopies()
    }

    func notes() -> [SecureNote] {
        storage.getAllNotes(keys: readableKeys)
    }

    func save(_ note: SecureNote) throws {
        checkAccess()
        guard let writeKey else { throw VaultError.locked }
        try storage.save(note: note, sync: syncEnabled(), keyID: writeKey.id, key: writeKey.key)
        refreshWatchCopies()
    }

    func delete(itemID: String) {
        guard state == .unlocked else { return }
        storage.delete(itemID: itemID)
        refreshWatchCopies()
    }

    func applySyncSetting() {
        storage.setSync(syncEnabled())
    }
}
