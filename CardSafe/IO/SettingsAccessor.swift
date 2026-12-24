import Foundation

enum GlobalSettingsKeys: String {
    case globalSynchronize
}

enum LocalSettingsKeys: String {
    case autoLockDelay
    case biometricUnlockDisabled
    case addDeviceHintDismissed
}

/// How long the app may be out of sight before it locks.
enum AutoLockDelay: Int, CaseIterable, Identifiable {
    case immediately = 0
    case fiveSeconds = 5
    case thirtySeconds = 30
    case oneMinute = 60
    case fiveMinutes = 300

    var id: Int { rawValue }
    var duration: Duration { .seconds(rawValue) }

    var display: String {
        switch self {
            case .immediately: String(localized: "Sofort")
            case .fiveSeconds: String(localized: "Nach 5 Sekunden")
            case .thirtySeconds: String(localized: "Nach 30 Sekunden")
            case .oneMinute: String(localized: "Nach 1 Minute")
            case .fiveMinutes: String(localized: "Nach 5 Minuten")
        }
    }
}

class SettingsAccessor: ObservableObject {
    @SyncableUserDefaultsValue(key: GlobalSettingsKeys.globalSynchronize.rawValue, defaultValue: false) private var storedGlobalSync: Bool
    private let defaults: UserDefaults
    private var externalChangeObserver: NSObjectProtocol?

    /// Shared across the user's devices through iCloud.
    var globalSyncIndicator: Bool {
        get { storedGlobalSync }
        set {
            objectWillChange.send()
            storedGlobalSync = newValue
        }
    }

    var autoLockDelay: AutoLockDelay {
        get {
            guard defaults.object(forKey: LocalSettingsKeys.autoLockDelay.rawValue) != nil else { return .fiveSeconds }
            return AutoLockDelay(rawValue: defaults.integer(forKey: LocalSettingsKeys.autoLockDelay.rawValue)) ?? .fiveSeconds
        }
        set {
            objectWillChange.send()
            defaults.set(newValue.rawValue, forKey: LocalSettingsKeys.autoLockDelay.rawValue)
        }
    }

    var biometricUnlockEnabled: Bool {
        get { !defaults.bool(forKey: LocalSettingsKeys.biometricUnlockDisabled.rawValue) }
        set {
            objectWillChange.send()
            defaults.set(!newValue, forKey: LocalSettingsKeys.biometricUnlockDisabled.rawValue)
        }
    }

    var addDeviceHintDismissed: Bool {
        get { defaults.bool(forKey: LocalSettingsKeys.addDeviceHintDismissed.rawValue) }
        set {
            objectWillChange.send()
            defaults.set(newValue, forKey: LocalSettingsKeys.addDeviceHintDismissed.rawValue)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        externalChangeObserver = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: NSUbiquitousKeyValueStore.default,
            queue: .main
        ) { [weak self] _ in
            self?.objectWillChange.send()
        }
        NSUbiquitousKeyValueStore.default.synchronize()
    }

    deinit {
        if let externalChangeObserver {
            NotificationCenter.default.removeObserver(externalChangeObserver)
        }
    }

    func reset() {
        globalSyncIndicator = false
        defaults.removeObject(forKey: LocalSettingsKeys.autoLockDelay.rawValue)
        defaults.removeObject(forKey: LocalSettingsKeys.biometricUnlockDisabled.rawValue)
        defaults.removeObject(forKey: LocalSettingsKeys.addDeviceHintDismissed.rawValue)
        objectWillChange.send()
    }
}
