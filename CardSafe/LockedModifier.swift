import SwiftUI
import LocalAuthentication
import UIKit

struct LockedModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    @Binding private var isLocked: Bool
    @State private var password = ""
    @State private var passwordSet: Bool
    @State private var faceIdFailed: Bool = false
    @State private var showWrongPasswordAlert = false
    let keychainAccess = KeychainAccessor()
    @State var timerToLock: Timer?

    init(isLocked: Binding<Bool>) {
        self._passwordSet = State(initialValue: keychainAccess.isLockPasswordSet())
        self._isLocked = isLocked
    }

    func body(content: Content) -> some View {
        Group {
            if passwordSet {
                ZStack {
                    if isLocked {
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
                            }

                            VStack(spacing: 12) {
                                SecureField("Passwort eingeben", text: $password)
                                    .textContentType(.password)
                                    .privacySensitive()
                                    .padding(14)
                                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.35), Color.white.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    )
                                    .shadow(color: Color.black.opacity(0.08), radius: 10, x: 0, y: 4)
                                Button {
                                    if keychainAccess.checkIfLockPasswordCorrect(password) {
                                        let generator = UINotificationFeedbackGenerator(); generator.notificationOccurred(.success)
                                        unlock()
                                    } else {
                                        let generator = UINotificationFeedbackGenerator(); generator.notificationOccurred(.error)
                                        showWrongPasswordAlert = true
                                    }
                                } label: {
                                    Label("Entsperren", systemImage: "lock.open.fill")
                                }
                                .buttonStyle(.glassProminent)
                                .alert("Falsches Passwort", isPresented: $showWrongPasswordAlert) {
                                    Button("OK", role: .cancel) {}
                                }
                                    
                                if LAContext().biometryType != .none {
                                    Button {
                                        let generator = UIImpactFeedbackGenerator(style: .light); generator.impactOccurred()
                                        authenticate()
                                    } label: {
                                        Image(systemName: "faceid")
                                    }
                                    .buttonBorderShape(.circle)
                                    .padding()
                                    .glassEffect(.regular.tint(.accentColor).interactive())
                                    .foregroundStyle(.background)
                                }
                            }
                            .padding(.horizontal)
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
                        .transition(.opacity)
                    } else {
                        content
                    }
                }
            } else {
                PasswordSetupView(passwordSet: $passwordSet)
            }
            
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .inactive {
                withAnimation {
                    timerToLock = .scheduledTimer(withTimeInterval: 5.0, repeats: false, block: { _ in
                        lock()
                    })
                }
            } else if newPhase == .active {
                timerToLock?.invalidate()
                timerToLock = nil
                if !isLocked || faceIdFailed {
                    return
                }
                authenticate()
            }
        }
    }

    func authenticate() {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            faceIdFailed = true
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Unlock with Face ID") { success, err in
            DispatchQueue.main.sync {
                if let err {
                    print("Authentication failed: \(err.localizedDescription)")
                    faceIdFailed = true
                }
                if success {
                    unlock()
                }
            }
        }
    }

    func lock() {
        withAnimation {
            self.isLocked = true
            self.password = ""
            self.timerToLock?.invalidate()
            self.timerToLock = nil
        }
    }

    func unlock() {
        withAnimation {
            self.isLocked = false
            self.password = ""
            self.faceIdFailed = false
        }
    }
}

extension View {
    public func locked(isLocked: Binding<Bool>) -> some View {
        modifier(LockedModifier(isLocked: isLocked))
    }
}
