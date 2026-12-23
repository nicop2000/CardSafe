import SwiftUI

struct PasswordSetupView: View {
    @Binding var passwordSet: Bool
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var showMismatchAlert = false
    @State private var showTooShortAlert = false
    @State private var acceptedWeakPassword = false
    @State private var showOtherDeviceGuide = false
    @EnvironmentObject private var vault: Vault
    let isSetUp: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "lock.shield.fill")
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 56))
                    .foregroundStyle(.tint)
                    .padding(.top, 32)
                VStack(spacing: 6) {
                    Text(isSetUp ? "Passwort festlegen" : "Neues Passwort")
                        .font(.title).bold()
                    Text("Setze ein Passwort für die App. Das Passwort wird benötigt, um auf deine gespeicherten Karten zuzugreifen.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                VStack(spacing: 12) {
                    SecureField("Passwort eingeben", text: $password)
                        .textContentType(.newPassword)
                        .padding(14)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityIdentifier("setup.password")
                    SecureField("Passwort wiederholen", text: $confirmPassword)
                        .textContentType(.newPassword)
                        .padding(14)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .onSubmit(savePassword)
                        .accessibilityIdentifier("setup.confirm")
                    PasswordStrengthMeter(strength: password.isEmpty ? nil : PasswordStrength(password))
                    if needsWeakPasswordConsent {
                        Button {
                            acceptedWeakPassword.toggle()
                        } label: {
                            Label {
                                Text("Mir ist bewusst, dass dieses Passwort leicht zu erraten ist und meine Karten damit schlechter geschützt sind.")
                                    .multilineTextAlignment(.leading)
                            } icon: {
                                Image(systemName: acceptedWeakPassword ? "checkmark.square.fill" : "square")
                                    .imageScale(.large)
                                    .foregroundStyle(acceptedWeakPassword ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("setup.acceptWeak")
                        .accessibilityAddTraits(acceptedWeakPassword ? .isSelected : [])
                    }
                }
                Button(action: savePassword) {
                    Text("Passwort speichern")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(password.isEmpty || confirmPassword.isEmpty || (needsWeakPasswordConsent && !acceptedWeakPassword))
                .accessibilityIdentifier("setup.save")
                if isSetUp {
                    Button("Ich nutze CardSafe schon auf einem anderen Gerät") {
                        showOtherDeviceGuide = true
                    }
                    .font(.callout)
                    .accessibilityIdentifier("setup.otherDevice")
                }
                VStack(alignment: .leading, spacing: 6) {
                    Label("Merke Dir das Passwort gut, denn es kann nicht wiederhergestellt werden.", systemImage: "exclamationmark.triangle")
                    Label("Du kannst die App auch mit biometrischen Merkmalen entsperren, wenn Dein Gerät dies unterstützt.", systemImage: "faceid")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
        .onChange(of: password) {
            acceptedWeakPassword = false
        }
        .sheet(isPresented: $showOtherDeviceGuide) {
            OtherDeviceGuideView()
        }
        .task {
            // Entries from another device may arrive while this screen is open. The app then asks for
            // the existing password instead of letting a second one be created.
            while isSetUp, !Task.isCancelled {
                vault.checkForExistingVault()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .alert("Die Passwörter stimmen nicht überein", isPresented: $showMismatchAlert) {
            Button("Erneut versuchen", role: .cancel) { }
        }
        .alert("Das Passwort muss mindestens \(Vault.minimumPasswordLength) Zeichen lang sein", isPresented: $showTooShortAlert) {
            Button("OK", role: .cancel) { }
        }
        .navigationTitle(isSetUp ? "" : "Passwort ändern")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var needsWeakPasswordConsent: Bool {
        PasswordStrength(password) == .weak
    }

    private func savePassword() {
        guard !needsWeakPasswordConsent || acceptedWeakPassword else { return }
        guard password == confirmPassword else {
            showMismatchAlert = true
            return
        }
        guard password.count >= Vault.minimumPasswordLength else {
            showTooShortAlert = true
            return
        }
        let chosen = password
        Task {
            if isSetUp {
                _ = await vault.createPassword(chosen)
            } else if await vault.changePassword(to: chosen) {
                passwordSet = true
            }
        }
    }
}

private struct PasswordStrengthMeter: View {
    let strength: PasswordStrength?

    private var color: Color {
        switch strength {
            case .strong: .green
            case .fair: .orange
            case .weak, .tooShort: .red
            case nil: .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(1...3, id: \.self) { level in
                    Capsule()
                        .fill(level <= (strength?.rawValue ?? 0) ? color : Color.secondary.opacity(0.25))
                        .frame(height: 5)
                }
            }
            .accessibilityHidden(true)
            if let strength {
                Text(strength.display)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(color)
                    .accessibilityIdentifier("setup.strength")
                Text(strength.hint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("Mindestens \(Vault.minimumPasswordLength) Zeichen")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.default, value: strength)
    }
}
