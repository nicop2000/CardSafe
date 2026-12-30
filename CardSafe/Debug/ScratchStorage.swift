#if DEBUG
import Foundation
import KeychainManager

/// Storage of its own under the given name, next to what the app otherwise uses. On a Mac the app under test shares
/// the keychain with the one in daily use, and a test that starts with `--reset` would empty that one, on every device.
struct ScratchStorage {
    let keychain: KeychainAccessor
    let defaults: UserDefaults

    static var launched: ScratchStorage? {
        let arguments = ProcessInfo().arguments
        guard let argument = arguments.firstIndex(of: "--scratch-storage"), arguments.count > argument + 1 else { return nil }
        return ScratchStorage(name: arguments[argument + 1])
    }

    init(name: String) {
        let service = StorageName.app("scratch." + name)
        keychain = KeychainAccessor(
            keychainManager: KeychainManager(serviceName: service, accessGroup: nil),
            biometricKeys: BiometricKeyStore(service: service + ".biometric"),
            failedAttempts: FailedAttemptStore(service: service + ".attempts"),
            secret: VaultSecretStore(service: service + ".secret"),
            deviceKey: DeviceKeyStore(service: service + ".deviceKey"))
        defaults = UserDefaults(suiteName: service) ?? .standard
    }
}
#endif
