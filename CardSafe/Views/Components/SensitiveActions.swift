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

    /// Asks for Face ID, Touch ID or the device passcode. A device without a passcode has none of them,
    /// so the password of `vault` is asked for instead. Without a vault to ask, as on the lock screen
    /// of somebody who forgot the password, there is nothing left to ask.
    static func confirm(reason: String, orPasswordOf vault: Vault?) async -> Bool {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil), !pretendsToHaveNoPasscode else {
            guard let vault else { return true }
            return await confirmWithPassword(of: vault, reason: reason)
        }
        return await prompting {
            (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
        }
    }

    /// Runs what brings up a system prompt, so that the time under it does not count as time away.
    static func prompting<Answer>(_ ask: () async -> Answer) async -> Answer {
        isPrompting = true
        defer { isPrompting = false }
        return await ask()
    }

    /// A simulator always reports a passcode, so a UI test has to ask for a device without one.
    private static var pretendsToHaveNoPasscode: Bool {
        #if DEBUG
        ProcessInfo().arguments.contains("--device-has-no-passcode")
        #else
        false
        #endif
    }

    private static func confirmWithPassword(of vault: Vault, reason: String) async -> Bool {
        var message = reason
        while vault.state == .unlocked {
            guard let entered = await askForPassword(message: message) else { return false }
            if await vault.confirm(password: entered) {
                return true
            }
            message = String(localized: "Falsches Passwort. Bitte versuche es erneut.")
        }
        return false
    }

    /// An alert, because it has to appear above whatever sheet the question comes from.
    private static func askForPassword(message: String) async -> String? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .filter { $0.windowLevel == .normal && !$0.isHidden }
        guard var presenter = (windows.first(where: \.isKeyWindow) ?? windows.first)?.rootViewController else {
            print("No window to ask for the password in")
            return nil
        }
        while let presented = presenter.presentedViewController {
            presenter = presented
        }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: String(localized: "Passwort eingeben"), message: message, preferredStyle: .alert)
            alert.addTextField { field in
                field.isSecureTextEntry = true
                field.textContentType = .password
                field.placeholder = String(localized: "Passwort")
                field.accessibilityIdentifier = "confirm.password"
            }
            alert.addAction(UIAlertAction(title: String(localized: "Abbrechen"), style: .cancel) { _ in
                continuation.resume(returning: nil)
            })
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default) { [weak alert] _ in
                continuation.resume(returning: alert?.textFields?.first?.text ?? "")
            })
            presenter.present(alert, animated: true)
        }
    }
}
