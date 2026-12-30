#if os(macOS)
import LocalAuthentication
import LocalAuthenticationEmbeddedUI
import SwiftUI

/// Waits for a finger on the lock screen itself, without the dialog of the system. It waits only while the user
/// is at the app: a finger meant for something else must not open the vault.
struct TouchIDWaiter: View {
    let isWaiting: Bool
    @EnvironmentObject private var vault: Vault
    @State private var context: LAContext?
    @State private var hasGivenUp = false

    /// What ends sooner than this was not ended by a finger. The system does not let the app wait then.
    private static let shortestWait = Duration.seconds(1)

    var body: some View {
        VStack(spacing: 10) {
            if hasGivenUp {
                Button("Touch ID erneut versuchen", systemImage: "touchid") {
                    hasGivenUp = false
                }
            } else {
                ZStack {
                    if let context {
                        TouchIDIcon(context: context)
                            .id(ObjectIdentifier(context))
                    }
                }
                // Its place stays when the icon is gone for a moment between two waits.
                .frame(width: TouchIDIcon.side, height: TouchIDIcon.side)
                Text("Lege den Finger auf Touch ID")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: isWaiting && !hasGivenUp) {
            guard isWaiting, !hasGivenUp else { return }
            await wait()
        }
    }

    private func wait() async {
        var endedAtOnce = 0
        while !Task.isCancelled, vault.state == .locked, vault.canUnlockWithBiometrics {
            let asking = LAContext()
            context = asking
            // The icon has to be in the window before the context asks, or the dialog comes after all.
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { break }
            let start = ContinuousClock.now
            let opened = await withTaskCancellationHandler {
                await vault.unlockWithBiometrics(reason: String(localized: "Entsperre deine Karten")) { store, reason in
                    await store.load(reason: reason, context: asking)
                }
            } onCancel: {
                asking.invalidate()
            }
            guard !opened, !Task.isCancelled else { break }
            endedAtOnce = ContinuousClock.now - start < Self.shortestWait ? endedAtOnce + 1 : 0
            if endedAtOnce == 3 {
                hasGivenUp = true
            }
            guard !hasGivenUp else { break }
            try? await Task.sleep(for: .seconds(1))
        }
        context = nil
    }
}

private struct TouchIDIcon: NSViewRepresentable {
    /// The view draws in the size it has for its control size, however little room it is given.
    static let side = LAAuthenticationView(context: LAContext(), controlSize: controlSize).fittingSize.height
    private static let controlSize = NSControl.ControlSize.regular
    let context: LAContext

    func makeNSView(context: Context) -> LAAuthenticationView {
        LAAuthenticationView(context: self.context, controlSize: Self.controlSize)
    }

    func updateNSView(_ view: LAAuthenticationView, context: Context) {}
}
#endif
