import UIKit

/// Hides what the app shows while it is not in front, so that the picture iOS takes for the app switcher
/// shows none of it. A window of its own, because sheets and the lock screen would stay readable
/// under anything laid over the main view alone.
@MainActor
final class PrivacyCurtain {
    private var window: UIWindow?
    private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.draw() }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.open() }
            },
        ]
    }

    private func draw() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard window == nil, let scene = scenes.first else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.isUserInteractionEnabled = false
        let controller = UIViewController()
        controller.view = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        window.rootViewController = controller
        window.isHidden = false
        self.window = window
    }

    private func open() {
        window?.isHidden = true
        window = nil
    }
}
