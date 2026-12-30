#if os(macOS)
import AppKit
import SwiftUI

/// Puts the lock screen into a window of its own that takes the place of the app's. The app's window and the
/// sheets on it are off the screen meanwhile, but stay as they were left, with what was typed in them.
struct LockWindow<Screen: View>: NSViewRepresentable {
    let isLocked: Bool
    @ViewBuilder let screen: Screen

    func makeNSView(context: Context) -> LockWindowAnchor<Screen> {
        LockWindowAnchor()
    }

    func updateNSView(_ anchor: LockWindowAnchor<Screen>, context: Context) {
        anchor.show(isLocked ? screen : nil)
    }

    static func dismantleNSView(_ anchor: LockWindowAnchor<Screen>, coordinator: ()) {
        anchor.show(nil)
    }
}

/// The window that is to be seen while the vault is locked.
@MainActor
enum LockCover {
    fileprivate(set) static weak var window: NSWindow?
}

/// Sits in the app's window and tells which window that is.
final class LockWindowAnchor<Screen: View>: NSView, NSWindowDelegate {
    private var wanted: Screen?
    private var cover: NSWindow?
    private var host: NSHostingView<Screen>?
    private var observers: [NSObjectProtocol] = []

    func show(_ screen: Screen?) {
        wanted = screen
        apply()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let window {
            // Full screen would leave an empty space behind while the window is out of sight.
            window.collectionBehavior.insert(.fullScreenNone)
            window.isRestorable = false
            // SwiftUI, the Dock and the Window menu can all bring the window up again.
            observers = [NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.keepHidden() }
                }
            }
        }
        apply()
    }

    private func apply() {
        guard let main = window else { return }
        if let wanted {
            if let host {
                host.rootView = wanted
            } else {
                cover(main, with: wanted)
            }
        } else if let cover {
            uncover(main, from: cover)
        }
    }

    private func cover(_ main: NSWindow, with screen: Screen) {
        let host = NSHostingView(rootView: screen)
        let cover = NSWindow(
            contentRect: main.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        // Not the content view itself: as that it would shrink the window to what the lock screen asks for.
        host.sizingOptions = []
        host.frame = cover.contentView?.bounds ?? .zero
        host.autoresizingMask = [.width, .height]
        cover.contentView?.addSubview(host)
        cover.titlebarAppearsTransparent = true
        cover.title = main.title
        cover.titleVisibility = .hidden
        cover.isReleasedWhenClosed = false
        cover.isRestorable = false
        cover.collectionBehavior.insert(.fullScreenNone)
        cover.minSize = main.minSize
        cover.delegate = self
        cover.setFrame(main.frame, display: true)
        self.host = host
        self.cover = cover
        LockCover.window = cover
        if main.isMiniaturized {
            cover.miniaturize(nil)
        } else {
            // In the place of the app's window: a lock while another app is in front must not come forward.
            cover.order(.above, relativeTo: main.isVisible ? main.windowNumber : 0)
        }
        // Takes its sheets along and brings them back. Ordering out a sheet itself would end it.
        main.orderOut(nil)
        if NSApp.isActive {
            cover.makeKey()
        }
    }

    private func uncover(_ main: NSWindow, from cover: NSWindow) {
        self.cover = nil
        host = nil
        LockCover.window = nil
        main.order(.above, relativeTo: cover.windowNumber)
        // Only once it is back: sheets follow a window that moves, but not one that is out of sight.
        main.setFrame(cover.frame, display: true)
        cover.delegate = nil
        cover.orderOut(nil)
        if NSApp.isActive {
            var front = main
            while let sheet = front.attachedSheet {
                front = sheet
            }
            front.makeKey()
        }
    }

    private func keepHidden() {
        guard let main = window, let cover, main.isVisible else { return }
        main.orderOut(nil)
        cover.makeKeyAndOrderFront(nil)
    }

    /// Closing the app's window quits the app, and to the user this is that window.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(nil)
        return false
    }
}

final class MacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard let cover = LockCover.window else { return true }
        cover.deminiaturize(nil)
        cover.makeKeyAndOrderFront(nil)
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        Clipboard.forgetCopied()
    }
}
#endif
