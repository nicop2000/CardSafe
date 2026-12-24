import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// Keeps a copy of the data key this device writes with on this device only, readable solely after a biometric match.
/// Enrolling a new face or finger invalidates the copy, so the app password is needed again.
struct BiometricKeyStore {
    let service: String
    private let account = "dataKeys"

    @discardableResult
    func save(_ key: DataKey) -> Bool {
        delete()
        guard let accessControl = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .biometryCurrentSet, nil),
              let data = try? JSONEncoder().encode([key.id: key.key.withUnsafeBytes { Data($0) }]) else {
            return false
        }
        var query = baseQuery
        query[kSecAttrAccessControl as String] = accessControl
        query[kSecValueData as String] = data
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    var hasKeys: Bool {
        let context = LAContext()
        context.interactionNotAllowed = true
        var query = baseQuery
        query[kSecUseAuthenticationContext as String] = context
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        return status == errSecSuccess || status == errSecInteractionNotAllowed
    }

    /// Blocks while the system asks for Face ID or Touch ID. Call it off the main thread.
    func load(reason: String) -> DataKey? {
        // The match is checked here first and the same context then opens the item, so there is one prompt.
        // The keychain's own check is what protects the keys on a device; the simulator does not enforce it.
        let context = LAContext()
        let matched = DispatchSemaphore(value: 0)
        var didMatch = false
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, _ in
            didMatch = success
            matched.signal()
        }
        matched.wait()
        guard didMatch else { return nil }
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecUseAuthenticationContext as String] = context
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let stored = try? JSONDecoder().decode([UUID: Data].self, from: data),
              stored.count == 1, let (id, key) = stored.first else {
            return nil
        }
        return DataKey(id: id, key: SymmetricKey(data: key))
    }

    func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
    }
}
