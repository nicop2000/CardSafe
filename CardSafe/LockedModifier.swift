import SwiftUI
import LocalAuthentication
import UIKit

struct LockedModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    @EnvironmentObject private var vault: Vault
    @EnvironmentObject private var settingsAccessor: SettingsAccessor
    @FocusState private var passwordFocused: Bool
    @State private var password = ""
    @State private var faceIdFailed: Bool = false
    @State private var showWrongPassword = false
    @State private var showPasswordForgottenAlert = false
    @State private var leftActiveAt: ContinuousClock.Instant?

    func body(content: Content) -> some View {
        Group {
            if vault.state != .setupRequired {
                ZStack {
                    if vault.state == .locked {
                        VStack(spacing: 24) {
                            Image(systemName: "lock.fill")
                                .symbolRenderingMode(.hierarchical)
                                .font(.system(size: 56, weight: .semibold))
                                .foregroundStyle(.primary)
                                .padding(.top, 8)

                            VStack(spacing: 6) {
                                Text("Gesperrt")
                                    .font(.largeTitle).bold()
                                Text("Deine Daten sind geschützt – entsperre, um fortzufahren")
                                    .font(.callout)
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal)
                                if vault.awaitsFirstUnlockHere {
                                    Label("Du richtest CardSafe auf diesem Gerät ein. Gib das Passwort ein, das du auf deinem anderen Gerät festgelegt hast.", systemImage: "iphone.and.arrow.forward")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.leading)
                                        .padding(.top, 6)
                                        .accessibilityIdentifier("lock.firstUnlockHint")
                                }
                            }

                            VStack(spacing: 12) {
                                SecureField("Passwort eingeben", text: $password)
                                    .textContentType(.password)
                                    .submitLabel(.go)
                                    .focused($passwordFocused)
                                    .disabled(vault.lockedOutUntil != nil)
                                    .onSubmit(unlockWithPassword)
                                    .accessibilityIdentifier("lock.password")
                                    .privacySensitive()
                                    .padding(14)
                                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.35), Color.white.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    )
                                    .shadow(color: Color.black.opacity(0.08), radius: 10, x: 0, y: 4)
                                if let lockedOutUntil = vault.lockedOutUntil {
                                    Label {
                                        Text("Zu viele Fehlversuche. Neuer Versuch möglich in \(Text(timerInterval: Date.now...max(lockedOutUntil, .now)))")
                                    } icon: {
                                        Image(systemName: "hourglass")
                                    }
                                    .font(.footnote)
                                    .foregroundStyle(.red)
                                    .multilineTextAlignment(.center)
                                    .accessibilityIdentifier("lock.lockout")
                                } else if showWrongPassword {
                                    Label("Falsches Passwort", systemImage: "exclamationmark.circle.fill")
                                        .font(.footnote)
                                        .foregroundStyle(.red)
                                        .accessibilityIdentifier("lock.error")
                                }
                                Button {
                                    unlockWithPassword()
                                } label: {
                                    Label("Entsperren", systemImage: "lock.open.fill")
                                }
                                .buttonStyle(.glassProminent)
                                .accessibilityIdentifier("lock.unlock")
                                .disabled(password.isEmpty || vault.lockedOutUntil != nil)
                                if vault.canUnlockWithBiometrics {
                                    Button {
                                        let generator = UIImpactFeedbackGenerator(style: .light); generator.impactOccurred()
                                        authenticate()
                                    } label: {
                                        switch LAContext().biometryType {
                                            case .touchID:
                                                Image(systemName: "touchid")
                                            case .opticID:
                                                Image(systemName: "opticID")
                                            default:
                                                Image(systemName: "faceid")
                                        }
                                    }
                                    .buttonBorderShape(.circle)
                                    .padding()
                                    .glassEffect(.regular.interactive())
                                    .tint(.accentColor)
                                }
                            }
                            .padding(.horizontal)
                            Button("Passwort vergessen?") {
                                showPasswordForgottenAlert = true
                            }
                            .font(.footnote)
                            .accessibilityIdentifier("lock.forgotPassword")
                            .confirmationDialog("Passwort vergessen?", isPresented: $showPasswordForgottenAlert, titleVisibility: .visible) {
                                Button("Ja, Passwort zurücksetzen", role: .destructive, action: resetEverything)
                            } message: {
                                Text("Du hast dein Passwort vergessen? Du kannst es zurücksetzen, aber alle deine gespeicherten Karten werden gelöscht.")
                            }
                            .padding(.bottom, 8)
                        }
                        .padding(20)
                        .background(
                            .regularMaterial
                                .shadow(.inner(color: Color.black.opacity(0.25), radius: 10, x: 0, y: 1))
                                .opacity(0.9), in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.08))
                        )
                        .shadow(color: Color.black.opacity(0.15), radius: 30, x: 0, y: 20)
                        .padding(.horizontal)
                        .frame(maxWidth: 440)
                        .transition(.opacity)
                        .onAppear {
                            passwordFocused = !vault.canUnlockWithBiometrics
                        }
                    } else {
                        content
                    }
                }
            } else {
                PasswordSetupView(passwordSet: .constant(false), isSetUp: true)
            }

        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            if newPhase == .active {
                let wasAwayTooLong = leftActiveAt.map { ContinuousClock.now - $0 >= settingsAccessor.autoLockDelay.duration } ?? false
                leftActiveAt = nil
                vault.refreshLockout()
                if wasAwayTooLong {
                    vault.lock()
                }
                if vault.state == .locked && vault.canUnlockWithBiometrics && !faceIdFailed {
                    authenticate()
                }
            } else if newPhase == .background {
                leftActiveAt = leftActiveAt ?? .now
            } else if oldPhase == .active, !DeviceAuthentication.isPrompting {
                // An authentication prompt of the app's own makes it inactive too; that is not time away.
                leftActiveAt = .now
            }
        }
    }

    func unlockWithPassword() {
        let entered = password
        Task {
            if await vault.unlock(password: entered) {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                didUnlock()
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                password = ""
                withAnimation {
                    showWrongPassword = true
                }
            }
        }
    }

    func authenticate() {
        Task {
            if await vault.unlockWithBiometrics(reason: String(localized: "Entsperre deine Karten")) {
                didUnlock()
            } else {
                faceIdFailed = true
            }
        }
    }

    private func didUnlock() {
        password = ""
        showWrongPassword = false
        faceIdFailed = false
    }

    func resetEverything() {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            // No device passcode at all: there is nothing to authenticate against.
            wipe()
            return
        }
        let reason = String(localized: "Bestätige, dass alle gespeicherten Karten gelöscht werden sollen")
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
            guard success else { return }
            DispatchQueue.main.async {
                wipe()
            }
        }
    }

    private func wipe() {
        vault.wipe()
        password = ""
        faceIdFailed = false
    }
}

extension View {
    func locked() -> some View {
        modifier(LockedModifier())
    }
}
