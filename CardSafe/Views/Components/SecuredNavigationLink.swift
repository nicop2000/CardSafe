import SwiftUI

struct SecuredNavigationLink: View {
    @Binding var path: NavigationPath
    let label: String
    let destination: SecuredDestination
    @State private var showPasswordPrompt = false
    @State private var enteredPassword = ""
    @State private var showError = false
    @State private var replacesPassword = false
    @EnvironmentObject private var vault: Vault

    var body: some View {
        VStack {
            Button {
                showPasswordPrompt = true
            } label: {
                Text(label)
            }
            .accessibilityIdentifier("settings.changePassword")
            .sheet(isPresented: $showPasswordPrompt) {
                NavigationStack {
                    VStack(spacing: 20) {
                        Text("Passwort eingeben")
                            .font(.title3)
                            .bold()

                        SecureField("Passwort", text: $enteredPassword)
                            .textFieldStyle(.roundedBorder)
                            .padding(.horizontal)
                            .onSubmit(verifyPassword)
                            .accessibilityIdentifier("settings.currentPassword")

                        if showError {
                            Text("Falsches Passwort. Bitte versuche es erneut.")
                                .foregroundColor(.red)
                                .font(.caption)
                        }

                        if vault.canReplaceForgottenPassword {
                            Button("Passwort vergessen?") {
                                replacesPassword = true
                            }
                            .font(.footnote.weight(.medium))
                            .tint(.accentInk)
                            .accessibilityIdentifier("settings.forgotPassword")
                        }
                    }
                    // Not on the button: that goes when Face ID turns out to be gone, and the page has to say so.
                    .sheet(isPresented: $replacesPassword) {
                        ForgottenPasswordView()
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Abbrechen", systemImage: "xmark") {
                                showPasswordPrompt = false

                            }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Fertig", systemImage: "arrow.forward") {
                                verifyPassword()
                            }
                            .accessibilityIdentifier("settings.confirmPassword")
                        }
                    }
                }
                .padding()
                #if os(macOS)
                .frame(width: 380, height: 240)
                #endif
                .presentationDetents([.medium])

            }
        }
    }

    private func verifyPassword() {
        let entered = enteredPassword
        Task {
            if await vault.confirm(password: entered) {
                showPasswordPrompt = false
                enteredPassword = ""
                showError = false
                path.append(destination)
            } else {
                showError = true
                enteredPassword = ""
                if vault.state != .unlocked {
                    showPasswordPrompt = false
                }
            }
        }
    }
}
