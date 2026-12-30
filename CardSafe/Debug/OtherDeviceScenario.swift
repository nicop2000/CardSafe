#if DEBUG
import CryptoKit
import Foundation

/// Lets a UI test see what another device does. A second vault with its own defaults works on the
/// same keychain items, so everything it does is what a real second device would do.
/// The two also share the vault's secret, as devices do once one has scanned the other's code,
/// except where the other device has a vault of its own.
/// The launch argument is followed by the password the other device uses.
enum OtherDeviceScenario {
    /// Another device sets up the vault while this one is still in its setup.
    case createsVault(password: String)
    /// Another device opens the vault after this one has.
    case joins(password: String)
    /// Two other devices open the vault after this one has.
    case twoJoin(password: String)
    /// Another device opens the vault and excludes this one.
    case excludesThisDevice(password: String)
    /// Another device deletes the vault this one has open and sets up a new one.
    case replacesVault(password: String)
    /// Another device has set up a vault of its own, with a secret this device was never shown, and it arrives now.
    /// `remains` says which of the two vaults a join leaves: the other one, or the one of this device.
    case setsUpSeparately(password: String, remains: Bool)
    /// Another device has set up a vault of its own, which is the one a join leaves, and joins the two.
    /// Its password is followed by the one of this device, which its user enters there.
    case takesThisVaultOver(password: String, thisPassword: String)

    static let launched = OtherDeviceScenario(arguments: ProcessInfo().arguments)

    init?(arguments: [String]) {
        func password(after flag: String, at offset: Int = 1) -> String? {
            arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + offset) ? arguments[$0 + offset] : nil }
        }
        if let password = password(after: "--other-device-creates-vault") {
            self = .createsVault(password: password)
        } else if let password = password(after: "--other-device-joins") {
            self = .joins(password: password)
        } else if let password = password(after: "--two-other-devices-join") {
            self = .twoJoin(password: password)
        } else if let password = password(after: "--other-device-excludes-this") {
            self = .excludesThisDevice(password: password)
        } else if let password = password(after: "--other-device-replaces-vault") {
            self = .replacesVault(password: password)
        } else if let password = password(after: "--other-device-sets-up-separately") {
            self = .setsUpSeparately(password: password, remains: arguments.contains("--other-vault-remains"))
        } else if let thisPassword = password(after: "--other-device-takes-this-vault-over", at: 2),
                  let password = password(after: "--other-device-takes-this-vault-over") {
            self = .takesThisVaultOver(password: password, thisPassword: thisPassword)
        } else {
            return nil
        }
    }

    @MainActor private static var hasPlayed = false

    @MainActor
    func play(against vault: Vault) async {
        guard !Self.hasPlayed else { return }
        switch self {
            case .createsVault(let password):
                guard vault.state == .setupRequired else { return }
                Self.hasPlayed = true
                try? await Task.sleep(for: .seconds(6))
                _ = await Self.makeOtherVault().createPassword(password)
            case .joins(let password):
                guard vault.state == .unlocked else { return }
                Self.hasPlayed = true
                _ = await Self.makeOtherVault().unlock(password: password)
            case .twoJoin(let password):
                guard vault.state == .unlocked else { return }
                Self.hasPlayed = true
                _ = await Self.makeOtherVault().unlock(password: password)
                _ = await Self.makeOtherVault(name: "Mac von Kim", kind: .mac).unlock(password: password)
            case .excludesThisDevice(let password):
                guard vault.state == .unlocked else { return }
                Self.hasPlayed = true
                let other = Self.makeOtherVault()
                _ = await other.unlock(password: password)
                _ = await other.exclude(deviceID: vault.thisDeviceID, .noLongerUsed)
            case .replacesVault(let password):
                guard vault.state == .unlocked else { return }
                Self.hasPlayed = true
                try? await Task.sleep(for: .seconds(6))
                try? Self.plantReplacement(password: password)
            case .setsUpSeparately(let password, let remains):
                guard vault.state == .unlocked else { return }
                Self.hasPlayed = true
                try? Self.plantSeparateVault(password: password, remains: remains)
            case .takesThisVaultOver(let password, let thisPassword):
                guard vault.state == .unlocked, let secret = vault.secretToShow else { return }
                Self.hasPlayed = true
                try? Self.plantSeparateVault(password: password, remains: true)
                let other = Self.makeOtherVault(holding: Self.separateSecret)
                _ = await other.unlock(password: password)
                _ = await other.join(vaultWith: secret, password: thisPassword)
        }
    }

    /// What BIP-39 gives for 32 zero bytes: 23 times "abandon" and then "art". A test can type that.
    private static let separateSecret = VaultSecret(bytes: Data(count: 32))!

    /// The items a device leaves that set up its own vault and saved a card: put there as iCloud would bring them.
    /// A vault of its own cannot make them, because it refuses to create a second password next to the first.
    /// Key and ids are fixed, so a relaunch puts the same vault there again and not a third one. The key id
    /// is below or above every id a device makes up for itself, which decides the vault a join leaves.
    private static func plantSeparateVault(password: String, remains: Bool) throws {
        let keyID = UUID(uuidString: remains ? "00000000-0000-4000-8000-000000000001" : "FFFFFFFF-FFFF-4FFF-8FFF-FFFFFFFFFFF1")!
        let key = SymmetricKey(data: Data(repeating: 7, count: 32))
        let storage = KeychainAccessor()
        guard storage.hasRecord(id: keyID) != true else { return }
        try storage.save(card: .amex, sync: false, keyID: keyID, key: key)
        let device = DeviceRecord(
            id: UUID(uuidString: "5E9A7A7E-0000-4000-8000-000000000002")!, name: "iPad von Kim", kind: .tablet,
            publicKey: try DeviceKey().publicKey, addedAt: .now, lastSeenAt: .now)
        try storage.save(device: device, sync: false, keyID: keyID, key: key)
        try storage.save(
            record: VaultCrypto.makeRecord(id: keyID, password: password, secret: separateSecret, dataKey: key), sync: false)
        // The other device was made to keep its recovery sheet when it set up its vault.
        try storage.markSheetKept(secretID: separateSecret.id, sync: false)
    }

    /// The vault is deleted and the new one stored without a moment in between. A look for news in such a moment
    /// finds no vault at all and leads to the setup, which is another case than a vault that was replaced.
    private static func plantReplacement(password: String) throws {
        let storage = KeychainAccessor(deviceKey: DeviceKeyStore(service: "OtherDeviceScenario.replacement.deviceKey"))
        try storage.resetEverything()
        let secret = VaultSecret()
        try storage.secret.save(secret)
        try storage.save(
            record: VaultCrypto.makeRecord(id: UUID(), password: password, secret: secret, dataKey: SymmetricKey(size: .bits256)),
            sync: false)
        // The other device was made to keep its recovery sheet when it set up its vault.
        try storage.markSheetKept(secretID: secret.id, sync: false)
    }

    @MainActor
    private static func makeOtherVault(
        name: String = "iPad von Kim", kind: DeviceKind = .tablet, holding ownSecret: VaultSecret? = nil) -> Vault {
        let suite = "OtherDeviceScenario." + name
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        // Its own key pair, as on a real device: two devices with one key are one device to whoever excludes one of them.
        let deviceKey = DeviceKeyStore(service: suite + ".deviceKey")
        deviceKey.delete()
        // Its Face ID is off, and with the store of this device it would delete the copy kept here.
        let biometricKeys = BiometricKeyStore(service: suite + ".biometric")
        let storage: KeychainAccessor
        if let ownSecret {
            // A device with a vault of its own holds that vault's secret and has never been shown this one's.
            let secrets = VaultSecretStore(service: suite + ".secret")
            secrets.delete()
            try? secrets.save(ownSecret)
            storage = KeychainAccessor(biometricKeys: biometricKeys, secret: secrets, deviceKey: deviceKey)
        } else {
            storage = KeychainAccessor(biometricKeys: biometricKeys, deviceKey: deviceKey)
        }
        // A device that sets up a vault is not let past its recovery sheet. The other device has been through that.
        return Vault(storage: storage, syncEnabled: { false }, biometricsEnabled: { false }, defaults: defaults,
                     device: { DeviceDescription(name: name, kind: kind) }, assumesRecoverySheet: true)
    }
}
#endif
