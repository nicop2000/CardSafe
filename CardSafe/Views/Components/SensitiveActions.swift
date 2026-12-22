import LocalAuthentication
import UIKit
import UniformTypeIdentifiers

enum Clipboard {
    /// Stays on this device and is cleared after a minute.
    static func copy(_ text: String) {
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: text]],
            options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(60)]
        )
    }
}

@MainActor
enum DeviceAuthentication {
    /// True while the system prompt covers the app. The app is inactive then without the user having left it.
    private(set) static var isPrompting = false

    /// Asks for Face ID, Touch ID or the device passcode. A device without any of them has nothing to ask.
    static func confirm(reason: String) async -> Bool {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return true }
        isPrompting = true
        defer { isPrompting = false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}
