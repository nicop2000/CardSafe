import Foundation
import Security

/// Keeps the watch's private key in the keychain of this watch only, in the one class that exists only
/// while the watch has a passcode: the key can be read while the watch is unlocked, no backup carries it,
/// and the system deletes it when the passcode is removed.
struct WatchKeyStore: WatchKeyStoring {
    private struct Unreadable: Error {
        let status: OSStatus
    }

    private static let service = StorageName.app("watchKey")
    private static let keyAccount = "watchKey"
    private static let probeAccount = "passcodeProbe"

    private func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrAccount: account,
         kSecAttrSynchronizable: false]
    }

    private func add(_ data: Data, account: String) -> OSStatus {
        var item = query(account)
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil)
    }

    private func remove(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }

    /// An item of this class can only be stored on a watch with a passcode, so storing one is the test.
    var deviceHasPasscode: Bool {
        remove(Self.probeAccount)
        defer { remove(Self.probeAccount) }
        return add(Data([1]), account: Self.probeAccount) == errSecSuccess
    }

    func load() throws -> WatchKey? {
        var search = query(Self.keyAccount)
        search[kSecReturnData] = true
        search[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &found)
        guard status != errSecItemNotFound else { return nil }
        guard status == errSecSuccess, let stored = found as? Data else { throw Unreadable(status: status) }
        // What is stored and is not a key never will be one.
        return try? WatchKey(stored: stored)
    }

    /// A new key is only made when none is stored. One that cannot be read now may be readable the next time,
    /// and replacing it would lose what the iPhone has sealed to it.
    func loadOrCreate() throws -> WatchKey {
        if let key = try load() {
            return key
        }
        let key = try WatchKey()
        remove(Self.keyAccount)
        let status = add(key.stored, account: Self.keyAccount)
        guard status == errSecSuccess else { throw Unreadable(status: status) }
        return key
    }

    func delete() {
        remove(Self.keyAccount)
    }
}
