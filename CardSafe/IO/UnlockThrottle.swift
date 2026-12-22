import Foundation
import KeychainManager

/// Seconds since the device started, counting time asleep. Unlike the wall clock, nobody can set it.
enum DeviceUptime {
    static var now: TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }
}

/// Wrong password attempts in a row and the waiting time they cost.
struct FailedAttempts: Codable, Equatable {
    static let freeAttempts = 5
    private static let delays: [TimeInterval] = [60, 5 * 60, 15 * 60, 60 * 60]

    var count = 0
    var uptimeAtLastFailure: TimeInterval = 0

    var delay: TimeInterval {
        guard count >= Self.freeAttempts else { return 0 }
        return Self.delays[min(count - Self.freeAttempts, Self.delays.count - 1)]
    }

    /// An uptime below the stored one means the device restarted since the last failure.
    func deviceRestarted(uptime: TimeInterval) -> Bool {
        uptime < uptimeAtLastFailure
    }

    /// Seconds until another attempt is allowed, nil when it is allowed now. A restart starts the wait over.
    func remainingWait(uptime: TimeInterval) -> TimeInterval? {
        let waited = deviceRestarted(uptime: uptime) ? 0 : uptime - uptimeAtLastFailure
        return waited < delay ? delay - waited : nil
    }

    func adding(failureAtUptime uptime: TimeInterval) -> FailedAttempts {
        FailedAttempts(count: count + 1, uptimeAtLastFailure: uptime)
    }
}

/// Keeps the count in the keychain of this device only, so that neither a reinstall nor iCloud resets it.
struct FailedAttemptStore {
    private static let key = "failedAttempts"
    private let keychainManager: KeychainManager

    init(service: String) {
        keychainManager = KeychainManager(serviceName: service, accessGroup: nil)
    }

    func load() -> FailedAttempts {
        (try? keychainManager.genericItems.fetchItem(key: Self.key, synchronize: false)) ?? FailedAttempts()
    }

    func save(_ attempts: FailedAttempts) {
        do {
            try keychainManager.genericItems.saveItem(
                item: attempts, key: Self.key, accessLevel: .whenUnlockedThisDeviceOnly, synchronize: false, updateWhenExists: true)
        } catch {
            print("Error saving failed attempts: \(error)")
        }
    }

    func reset() {
        try? keychainManager.wipeKeychain()
    }
}
