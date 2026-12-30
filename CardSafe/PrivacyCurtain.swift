#if os(iOS)
import SwiftUI
import UIKit

/// Hides what the app shows while it is not in front, so that the picture iOS takes for the app switcher
/// shows none of it. A window of its own, because sheets and the lock screen would stay readable
/// under anything laid over the main view alone, and one for every scene, because each scene gets its own picture.
@MainActor
final class PrivacyCurtain {
    static let windowLevel = UIWindow.Level.alert + 1
    private var covers: [ObjectIdentifier: UIWindow] = [:]
    private var observers: [NSObjectProtocol] = []

    init() {
        observers = [
            observe(UIScene.willDeactivateNotification) { curtain, scene in curtain.draw(over: scene) },
            observe(UIScene.didActivateNotification) { curtain, scene in curtain.open(over: scene) },
            observe(UIScene.didDisconnectNotification) { curtain, scene in curtain.open(over: scene) },
        ]
    }

    private func observe(
        _ name: Notification.Name, _ act: @escaping @MainActor (PrivacyCurtain, UIWindowScene) -> Void) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
            let scene = notification.object as? UIWindowScene
            MainActor.assumeIsolated {
                guard let self, let scene else { return }
                act(self, scene)
            }
        }
    }

    private func draw(over scene: UIWindowScene) {
        guard covers[ObjectIdentifier(scene)] == nil else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = Self.windowLevel
        window.isUserInteractionEnabled = false
        let controller = UIViewController()
        controller.view = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        // Bo stands guard in a still pose: the picture for the app switcher is taken once.
        let guardian = UIHostingController(rootView: GuardianView(mood: .blocking, size: 180).environment(\.guardianIsStill, true))
        guardian.view.backgroundColor = .clear
        guardian.view.frame = controller.view.bounds
        guardian.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controller.addChild(guardian)
        (controller.view as? UIVisualEffectView)?.contentView.addSubview(guardian.view)
        guardian.didMove(toParent: controller)
        window.rootViewController = controller
        window.isHidden = false
        covers[ObjectIdentifier(scene)] = window
    }

    private func open(over scene: UIWindowScene) {
        covers.removeValue(forKey: ObjectIdentifier(scene))?.isHidden = true
    }
}
#endif
