import SwiftUI

struct SecuredNavigationLink: View {
    @Binding var path: NavigationPath
    let label: String
    let destination: SecuredDestination
    @State private var showPasswordPrompt = false
    @State private var enteredPassword = ""
    @State private var showError = false
    let keychain = KeychainAccessor()

    var body: some View {
        VStack {
            Button {
                showPasswordPrompt = true
            } label: {
                Text(label)
            }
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

                        if showError {
                            Text("Falsches Passwort. Bitte versuche es erneut.")
                                .foregroundColor(.red)
                                .font(.caption)
                        }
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
                        }
                    }
                }
                .padding()
                .presentationDetents([.medium])

            }
        }
    }

    private func verifyPassword() {
        if keychain.checkIfLockPasswordCorrect(enteredPassword) {
            showPasswordPrompt = false
            enteredPassword = ""
            showError = false
            path.append(destination)
        } else {
            showError = true
            enteredPassword = ""
        }
    }
}
