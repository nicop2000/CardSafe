import CryptoKit
import Foundation
import KeychainManager
import LocalAuthentication

/// Keeps a copy of the data key this device writes with behind Face ID or Touch ID.
/// Enrolling a new face or finger invalidates the copy, so the app password is needed again.
struct BiometricKeyStore {
    private let items: BiometricItemsManager
    private let itemKey = "dataKeys"

    init(service: String) {
        items = BiometricItemsManager(serviceName: service)
    }

    @discardableResult
    func save(_ key: DataKey) -> Bool {
        (try? items.saveItem(item: [key.id: key.key.withUnsafeBytes { Data($0) }], key: itemKey)) != nil
    }

    var hasKeys: Bool {
        items.hasItem(key: itemKey)
    }

    /// Returns once the system has asked for Face ID or Touch ID, in the given context.
    func load(reason: String, context: LAContext = LAContext()) async -> DataKey? {
        guard let stored: [UUID: Data] = try? await items.fetchItem(key: itemKey, reason: reason, context: context),
              stored.count == 1, let (id, key) = stored.first else {
            return nil
        }
        return DataKey(id: id, key: SymmetricKey(data: key))
    }

    func delete() {
        try? items.deleteItem(key: itemKey)
    }
}
