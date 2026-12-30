import Foundation
import KeychainManager

/// Keeps what the iPhone holds for the watch: the watch's public key, the list and the copies of the marked
/// entries, each sealed to that key. On this device only and never in iCloud. The items can be read once
/// the iPhone was unlocked after a restart, so the app can hand them out from the background while the vault is locked.
struct WatchShareStore {
    private static let publicKeyItem = "watchKey"
    private static let listItem = "list"
    private static let entryPrefix = "entry."
    private static let keyChangedItem = "keyChanged"
    private let keychainManager: KeychainManager

    init(service: String = StorageName.app("watch")) {
        keychainManager = KeychainManager(serviceName: service, accessGroup: nil)
    }

    private var items: GenericItemsManager { keychainManager.genericItems }

    /// Nil when the item is not there. It throws when the item could not be read, as before the first unlock
    /// after a restart, which says nothing about whether it is there.
    private func read(_ item: String) throws -> Data? {
        do {
            return try items.fetchItem(key: item, synchronize: false)
        } catch KeychainError.itemNotFound {
            return nil
        }
    }

    private func write(_ data: Data, item: String) throws {
        try items.saveItem(
            item: data, key: item, accessLevel: .afterFirstUnlockThisDeviceOnly, synchronize: false, updateWhenExists: true)
    }

    private func copy(_ item: String) throws -> WatchCopy? {
        try read(item).flatMap { try? JSONDecoder().decode(WatchCopy.self, from: $0) }
    }

    /// The watch is switched on exactly while its public key is stored.
    func watchPublicKey() throws -> Data? {
        try read(Self.publicKeyItem)
    }

    func save(watchPublicKey: Data) throws {
        try write(watchPublicKey, item: Self.publicKeyItem)
    }

    func list() throws -> WatchCopy? {
        try copy(Self.listItem)
    }

    func save(list: WatchCopy) throws {
        try write(try JSONEncoder().encode(list), item: Self.listItem)
    }

    func entry(id: String) throws -> WatchCopy? {
        try copy(Self.entryPrefix + id)
    }

    func save(entry: WatchCopy, id: String) throws {
        try write(try JSONEncoder().encode(entry), item: Self.entryPrefix + id)
    }

    func deleteEntry(id: String) {
        try? items.deleteItem(key: Self.entryPrefix + id, synchronize: false)
    }

    /// The ids of the entries a copy is stored for. An entry is marked for the watch exactly while it has one.
    func entryIDs() -> Set<String> {
        Set(items.allKeys().filter { $0.hasPrefix(Self.entryPrefix) }.map { String($0.dropFirst(Self.entryPrefix.count)) })
    }

    /// Set when the watch was switched off because it showed up with another key.
    var watchKeyChanged: Bool {
        (try? read(Self.keyChangedItem)) != nil
    }

    func noteWatchKeyChanged() {
        try? write(Data([1]), item: Self.keyChangedItem)
    }

    func deleteEverything() {
        try? keychainManager.wipeKeychain()
    }
}
