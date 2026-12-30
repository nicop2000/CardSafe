import LocalAuthentication
#if os(iOS)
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
#endif

@MainActor
enum DeviceAuthentication {
    /// True while the system prompt covers the app. The app is inactive then without the user having left it.
    private(set) static var isPrompting = false

    /// Asks for Face ID or Touch ID, and for the password of `vault` when there is no match. The device passcode
    /// is never enough: it is easily watched, and whoever knows it can add a face of their own.
    static func confirm(reason: String, for vault: Vault) async -> Bool {
        if vault.canUnlockWithBiometrics, await prompting({ await vault.confirmWithBiometrics(reason: reason) }) {
            return true
        }
        return await confirmWithPassword(of: vault, reason: reason)
    }

    /// For the lock screen of somebody who has no password that could be asked for, because it is forgotten or
    /// belongs to a vault that is gone. It takes the device passcode, so it must not lead to any entry.
    static func confirmWithoutPassword(reason: String) async -> Bool {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return true }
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

    private static func confirmWithPassword(of vault: Vault, reason: String) async -> Bool {
        var message = reason
        while vault.state == .unlocked {
            guard let entered = await PasswordQuestion.ask(message: message) else { return false }
            if await vault.confirm(password: entered) {
                return true
            }
            message = String(localized: "Falsches Passwort. Bitte versuche es erneut.")
        }
        return false
    }
}

#if os(iOS)
@MainActor
enum PasswordQuestion {
    /// An alert, because it has to appear above whatever sheet the question comes from.
    static func ask(message: String) async -> String? {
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
#endif
