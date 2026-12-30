import SwiftUI

/// Sets a new password for somebody who has forgotten the old one, and keeps the entries: the words of the
/// recovery sheet come first, then the new password, and Face ID or Touch ID confirms it at the end.
struct ForgottenPasswordView: View {
    private enum Step: Hashable {
        case password
        case done
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var vault: Vault
    @State private var path: [Step] = []
    /// Kept here between the two steps and nowhere else.
    @State private var secret: VaultSecret?
    @State private var entry = NewPassword()
    @State private var problem: NewPassword.Problem?
    @State private var failure: Vault.ForgottenPasswordResult?
    @State private var isWorking = false
    @FocusState private var focus: NewPasswordFields.Field?

    var body: some View {
        NavigationStack(path: $path) {
            wordEntry
                .toolbar { closeButton }
                .navigationDestination(for: Step.self) { step in
                    switch step {
                        case .password: passwordEntry.toolbar { closeButton }
                        case .done: done.navigationBarBackButtonHidden()
                    }
                }
        }
        // Twenty-four typed words are not to be lost to a swipe.
        .interactiveDismissDisabled()
        .sensoryFeedback(.success, trigger: path) { _, new in new.last == .done }
    }

    private var closeButton: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Schließen", systemImage: "xmark") {
                dismiss()
            }
            .disabled(isWorking)
            .accessibilityIdentifier("forgotten.close")
        }
    }

    // MARK: - Steps

    private var wordEntry: some View {
        GuardianPage(alignment: .top) {
            GuardianSpeech(mood: .searching, size: 84, line: "Kein Problem. Hol deinen Wiederherstellungsbogen.")
            PageTitle(
                title: "Passwort vergessen",
                message: "Gib die 24 Wörter von deinem Bogen ein. Danach legst du ein neues Passwort fest und bestätigst es mit Face ID oder Touch ID. Deine Einträge bleiben erhalten.")
            SecretEntryView(identifier: "forgotten.secret", take: takeSecret)
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var passwordEntry: some View {
        GuardianPage(alignment: .top) {
            GuardianSpeech(
                mood: focus == nil ? .watching : .shy, size: 84,
                line: focus == nil ? "Die Wörter stimmen. Jetzt das neue Passwort." : "Ich halte mir die Augen zu. Versprochen.")
            PageTitle(title: "Neues Passwort", message: "Ist die Synchronisierung eingeschaltet, gilt es danach auch auf deinen anderen Geräten.")
            NewPasswordFields(entry: $entry, focus: $focus, onSubmit: replace)
            if let message = failure?.message {
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("forgotten.error")
            }
            MainActionButton(title: "Passwort ersetzen", isBusy: isWorking, action: replace)
                .disabled(!entry.isComplete)
                .accessibilityIdentifier("forgotten.replace")
        }
        .newPasswordAlert($problem)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isWorking)
    }

    private var done: some View {
        GuardianPage {
            GuardianSpeech(mood: .happy, size: 130, line: "Geschafft. Das alte Passwort vergesse ich auch.")
            PageTitle(title: "Neues Passwort festgelegt", message: "Deine Einträge sind alle noch da.")
            VStack(alignment: .leading, spacing: 14) {
                ExplainedPoint(systemImage: "key", text: "Das alte Passwort gilt nicht mehr. Ist die Synchronisierung eingeschaltet, übernehmen deine anderen Geräte das neue, sobald iCloud es dort abliefert.")
                ExplainedPoint(systemImage: "doc.text", text: "Dein Wiederherstellungsbogen gilt weiter. Leg ihn wieder an seinen sicheren Platz.")
            }
            .panel()
            MainActionButton(title: "Fertig") {
                dismiss()
            }
            .accessibilityIdentifier("forgotten.done")
        }
    }

    // MARK: - Actions

    private func takeSecret(_ phrase: String) -> LocalizedStringKey? {
        switch vault.secretOfThisVault(phrase: phrase) {
            case .success(let secret):
                self.secret = secret
                failure = nil
                path = [.password]
                return nil
            case .failure(let rejection):
                return rejection.message
        }
    }

    private func replace() {
        guard let secret, entry.isComplete, !isWorking else { return }
        problem = entry.problem
        guard problem == nil else { return }
        focus = nil
        failure = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            let result = await DeviceAuthentication.prompting {
                await vault.replaceForgottenPassword(
                    with: entry.password, secret: secret,
                    reason: String(localized: "Bestätige, dass du dein Passwort ersetzen willst"))
            }
            if result == .replaced {
                path = [.done]
            } else {
                failure = result
            }
        }
    }
}

private extension Vault.ForgottenPasswordResult {
    var message: LocalizedStringKey? {
        switch self {
            case .replaced: nil
            case .notConfirmed: "Das hat nicht geklappt. Ohne Bestätigung mit Face ID oder Touch ID bleibt das alte Passwort."
            case .vaultChanged: "Dein CardSafe wurde inzwischen auf einem anderen Gerät geändert. Schließe diese Seite und sieh nach, was der Sperrbildschirm sagt."
            case .notStored: "Das neue Passwort konnte nicht gespeichert werden. Das alte gilt weiter. Versuch es noch einmal."
        }
    }
}
