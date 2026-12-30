#if os(iOS)
import SwiftUI
import UIKit

/// Puts the lock screen into a window of its own, above the app's. A sheet covers everything else in its
/// window, so a lock screen inside that window would stand behind an open sheet, and taking the sheet away
/// instead would throw away what was typed in it. While the lock screen is up, the app's window is out of
/// sight, out of reach of touches and keys, and hidden from VoiceOver.
struct LockWindow<Screen: View>: UIViewRepresentable {
    let isLocked: Bool
    @ViewBuilder let screen: Screen

    func makeUIView(context: Context) -> LockWindowAnchor<Screen> {
        LockWindowAnchor()
    }

    func updateUIView(_ anchor: LockWindowAnchor<Screen>, context: Context) {
        anchor.show(isLocked ? screen : nil)
    }

    static func dismantleUIView(_ anchor: LockWindowAnchor<Screen>, coordinator: ()) {
        anchor.show(nil)
    }
}

enum LockWindowLevel {
    /// Above the app's window and its sheets and alerts, below the cover for the app switcher.
    static let level = UIWindow.Level.normal + 1
}

/// Sits in the app's window and tells which window and which scene that is.
final class LockWindowAnchor<Screen: View>: UIView {
    private static var fadeOut: TimeInterval { 0.35 }

    private var wanted: Screen?
    private var cover: UIWindow?
    private var host: UIHostingController<Screen>?
    private var isLeaving = false

    func show(_ screen: Screen?) {
        wanted = screen
        apply()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        apply()
    }

    private func apply() {
        guard let main = window, let scene = main.windowScene else { return }
        if let wanted {
            if let host, let cover {
                host.rootView = wanted
                if isLeaving {
                    isLeaving = false
                    cover.layer.removeAllAnimations()
                    cover.alpha = 1
                    cover.isUserInteractionEnabled = true
                    stand(cover, over: main)
                }
            } else {
                let host = UIHostingController(rootView: wanted)
                let cover = UIWindow(windowScene: scene)
                cover.windowLevel = LockWindowLevel.level
                cover.rootViewController = host
                self.host = host
                self.cover = cover
                stand(cover, over: main)
            }
        } else if let cover, !isLeaving {
            isLeaving = true
            cover.isUserInteractionEnabled = false
            main.accessibilityElementsHidden = false
            main.makeKey()
            UIView.animate(withDuration: Self.fadeOut) {
                cover.alpha = 0
            } completion: { [weak self] _ in
                guard let self, self.isLeaving else { return }
                self.isLeaving = false
                cover.isHidden = true
                self.cover = nil
                self.host = nil
            }
        }
    }

    private func stand(_ cover: UIWindow, over main: UIWindow) {
        main.accessibilityElementsHidden = true
        cover.makeKeyAndVisible()
    }

}
#endif
