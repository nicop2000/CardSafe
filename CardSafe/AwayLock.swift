#if os(iOS)
import UIKit

/// Locks while the app is off screen. iOS suspends an app shortly after it leaves the screen, and a lock
/// that waits for the return leaves the key in memory until then. Asking for background time lets the lock
/// happen at the deadline. A deadline later than that time allows is met on return instead.
@MainActor
final class AwayLock {
    private var waiting: Task<Void, Never>?

    func start(at deadline: ContinuousClock.Instant, lock: @escaping @MainActor () -> Void) {
        cancel()
        let waiting = Task { @MainActor in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled else { return }
            lock()
        }
        let backgroundTime = UIApplication.shared.beginBackgroundTask { waiting.cancel() }
        Task { @MainActor in
            await waiting.value
            UIApplication.shared.endBackgroundTask(backgroundTime)
        }
        self.waiting = waiting
    }

    func cancel() {
        waiting?.cancel()
        waiting = nil
    }
}
#endif
