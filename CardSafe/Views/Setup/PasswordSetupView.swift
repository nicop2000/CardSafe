import SwiftUI

struct PasswordSetupView: View {
    enum Purpose {
        case firstPassword
        case change
    }

    let purpose: Purpose
    var onSaved: () -> Void = {}
    @EnvironmentObject private var vault: Vault
    @State private var entry = NewPassword()
    @State private var problem: NewPassword.Problem?
    @State private var isSaving = false
    @FocusState private var focus: NewPasswordFields.Field?

    var body: some View {
        GuardianPage(alignment: .top) {
            GuardianSpeech(
                mood: focus == nil ? .watching : .shy, size: 96,
                line: focus == nil ? "Denk dir etwas aus, das nur du kennst." : "Ich halte mir die Augen zu. Versprochen."
            )
            PageTitle(
                title: purpose == .firstPassword ? "Passwort festlegen" : "Neues Passwort",
                message: "Es verschlüsselt alle deine Einträge und öffnet CardSafe auf jedem deiner Geräte."
            )
            NewPasswordFields(entry: $entry, focus: $focus, onSubmit: savePassword)
            MainActionButton(title: "Passwort speichern", isBusy: isSaving, action: savePassword)
                .disabled(!entry.isComplete)
                .accessibilityIdentifier("setup.save")
            Label("Merke dir das Passwort gut. Vergisst du es, kannst du es nur mit Face ID oder Touch ID und den 24 Wörtern vom Wiederherstellungsbogen ersetzen.", systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .newPasswordAlert($problem)
        .navigationTitle(purpose == .firstPassword ? "" : "Passwort ändern")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func savePassword() {
        guard entry.isComplete, !isSaving else { return }
        problem = entry.problem
        guard problem == nil else { return }
        focus = nil
        isSaving = true
        Task {
            defer { isSaving = false }
            switch purpose {
                case .firstPassword:
                    _ = await vault.createPassword(entry.password)
                case .change:
                    if await vault.changePassword(to: entry.password) {
                        onSaved()
                    }
            }
        }
    }
}
