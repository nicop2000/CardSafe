import Foundation

@propertyWrapper public struct SyncableUserDefaultsValue<T: LosslessStringConvertible> {
    public var key: String
    public var defaultValue: T
    public var store: NSUbiquitousKeyValueStore = .default
    public var wrappedValue: T {
        get {
            guard let value = store.string(forKey: key) else {
                return defaultValue
            }
            return T(value) ?? defaultValue
        }
        set {
            store.set(newValue.description, forKey: key)
        }
    }

    public init(key: String, defaultValue: T) {
        self.key = key
        self.defaultValue = defaultValue
    }
}
