#if os(macOS)
import AppKit
import SwiftUI

/// Whether the user is at the app, in the terms iOS has for it. SwiftUI's own phase follows the window, and
/// that one is out of sight while the lock screen stands in its place. A Mac that sleeps or shows its own
/// lock screen counts as left, although the app stays the active one then.
@MainActor
final class MacPresence: ObservableObject {
    @Published private(set) var phase = ScenePhase.inactive
    private var isAwayFromMac = false
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init() {
        let app = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        let system = DistributedNotificationCenter.default()
        observe(app, NSApplication.didBecomeActiveNotification) { $0.update() }
        observe(app, NSApplication.didResignActiveNotification) { $0.update() }
        for (center, left, returned) in [
            (workspace, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification),
            (system, Notification.Name("com.apple.screenIsLocked"), Notification.Name("com.apple.screenIsUnlocked")),
        ] {
            observe(center, left) { $0.leave() }
            observe(center, returned) { $0.comeBack() }
        }
        // Told after the first render, so that the change into the active phase is seen as one.
        DispatchQueue.main.async { [weak self] in self?.update() }
    }

    deinit {
        for (center, observer) in observers {
            center.removeObserver(observer)
        }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ act: @escaping @MainActor (MacPresence) -> Void) {
        let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { act(self) }
            }
        }
        observers.append((center, observer))
    }

    private func leave() {
        isAwayFromMac = true
        update()
    }

    private func comeBack() {
        isAwayFromMac = false
        update()
    }

    private func update() {
        let now: ScenePhase = isAwayFromMac ? .background : NSApp.isActive ? .active : .inactive
        if phase != now {
            phase = now
        }
    }
}

/// Locks once the user has been away for long enough. Nothing suspends a Mac app, but App Nap would let
/// the lock come late.
@MainActor
final class AwayLock {
    private var waiting: Task<Void, Never>?

    func start(at deadline: ContinuousClock.Instant, lock: @escaping @MainActor () -> Void) {
        cancel()
        let activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Locks while the user is away")
        waiting = Task { @MainActor in
            defer { ProcessInfo.processInfo.endActivity(activity) }
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled else { return }
            lock()
        }
    }

    func cancel() {
        waiting?.cancel()
        waiting = nil
    }
}
#endif
