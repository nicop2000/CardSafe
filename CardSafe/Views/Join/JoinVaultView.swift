import SwiftUI

/// Explains what a separate vault is and what joining it changes, and then takes it into this one:
/// its secret is asked for first, its password second.
struct JoinVaultView: View {
    private enum Step: Hashable {
        case secret
        case password
        case done
    }

    let separate: Vault.SeparateVault
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var vault: Vault
    @State private var path: [Step] = []
    /// The other vault's secret, kept here between the two steps and nowhere else.
    @State private var secret: VaultSecret?
    @State private var password = ""
    @State private var rejection: Vault.JoinRejection?
    @State private var isWorking = false
    @FocusState private var passwordFocused: Bool

    var body: some View {
        NavigationStack(path: $path) {
            explanation
                .toolbar { closeButton }
                .navigationDestination(for: Step.self) { step in
                    switch step {
                        case .secret: secretEntry.toolbar { closeButton }
                        case .password: passwordEntry.toolbar { closeButton }
                        case .done: done.navigationBarBackButtonHidden()
                    }
                }
        }
        .interactiveDismissDisabled(isWorking)
        .sensoryFeedback(.success, trigger: path) { _, new in new.last == .done }
    }

    private var closeButton: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Schließen", systemImage: "xmark") {
                dismiss()
            }
            .disabled(isWorking)
            .accessibilityIdentifier("join.close")
        }
    }

    // MARK: - Steps

    private var explanation: some View {
        GuardianPage {
            GuardianSpeech(mood: .worried, size: 104, line: "Hier liegen zwei CardSafes nebeneinander.")
            PageTitle(title: "Ein zweites CardSafe")
            section("Was das bedeutet") {
                ExplainedPoint(systemImage: "rectangle.on.rectangle", text: "Zwei deiner Geräte haben je ein eigenes CardSafe eingerichtet. Beide liegen in deiner iCloud, aber jedes Gerät liest nur die Einträge, die es selbst gespeichert hat.")
                ExplainedPoint(systemImage: "clock.arrow.circlepath", text: "Das passiert, wenn das zweite Gerät eingerichtet wurde, bevor das CardSafe des ersten dort angekommen war, oder während die Synchronisierung ausgeschaltet war.")
                ExplainedPoint(systemImage: "checkmark.circle", text: "Verloren ist nichts. Die Einträge des anderen CardSafe liegen verschlüsselt hier. Dieses Gerät kann sie nur noch nicht lesen.")
            }
            .accessibilityIdentifier("join.meaning")
            section("Was Zusammenführen macht") {
                ExplainedPoint(systemImage: "arrow.triangle.merge", text: "Dieses Gerät holt die Einträge des anderen CardSafe in sein eigenes. Danach gibt es nur noch dieses eine, und alle Einträge stehen darin.")
                ExplainedPoint(systemImage: "key", text: "Dafür gibst du hier einmal den Tresorschlüssel und das Passwort des anderen CardSafe ein. So weiß ich, dass es deins ist.")
            }
            section("Was sich danach ändert") {
                ExplainedPoint(systemImage: "laptopcomputer.and.iphone", text: "Das andere Gerät sperrt sich und braucht dann den Tresorschlüssel und das Passwort von diesem CardSafe. Den Tresorschlüssel findest du hier in den Einstellungen unter „Weiteres Gerät hinzufügen“ oder auf dem Wiederherstellungsbogen von diesem CardSafe.")
                ExplainedPoint(systemImage: "doc.text", text: "Der Wiederherstellungsbogen des anderen CardSafe gilt danach nicht mehr. Der von diesem CardSafe gilt weiter.")
                ExplainedPoint(systemImage: "exclamationmark.triangle", text: "Setze vorher keines der beiden Geräte zurück. Zurücksetzen löscht beide CardSafes mit allen Einträgen.")
                ExplainedPoint(systemImage: "1.circle", text: "Führe nur auf einem der beiden Geräte zusammen, nicht auf beiden zugleich. Übrig bleibt das CardSafe des Geräts, auf dem du es tust.")
            }
            .accessibilityIdentifier("join.consequences")
            MainActionButton(title: "Zusammenführen") {
                path = [.secret]
            }
            .accessibilityIdentifier("join.start")
            VStack(spacing: 10) {
                Text("Du hast nie ein zweites CardSafe eingerichtet? Dann gib nichts ein: Vielleicht hat es jemand anderes angelegt. „Kenne ich nicht“ blendet den Hinweis auf diesem Gerät aus. Gelöscht wird dabei nichts.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Kenne ich nicht") {
                    vault.ignore(separate)
                    dismiss()
                }
                .font(.subheadline.weight(.semibold))
                .tint(.accentInk)
                .accessibilityIdentifier("join.unknown")
            }
        }
    }

    private var secretEntry: some View {
        GuardianPage(alignment: .top) {
            GuardianSpeech(mood: .searching, size: 72, line: "Zeig mir den Tresorschlüssel des anderen CardSafe.")
            PageTitle(
                title: "Tresorschlüssel des anderen CardSafe",
                message: "Du findest ihn auf dem anderen Gerät in den Einstellungen unter „Weiteres Gerät hinzufügen“ oder auf dem Wiederherstellungsbogen, den du dort gesichert hast. Der Tresorschlüssel von diesem Gerät ist nicht gemeint.")
            SecretEntryView(identifier: "join.secret", take: takeSecret)
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var passwordEntry: some View {
        GuardianPage(alignment: .top) {
            GuardianSpeech(mood: passwordFocused ? .shy : .watching, size: 72,
                           line: passwordFocused ? "Ich schaue nicht hin." : "Jetzt noch das Passwort von dort.")
            PageTitle(
                title: "Passwort des anderen CardSafe",
                message: "Gib das Passwort ein, mit dem du CardSafe auf dem anderen Gerät entsperrst. Es kann dasselbe sein wie hier.")
            SecureField("Passwort des anderen CardSafe", text: $password)
                .textContentType(.password)
                .submitLabel(.go)
                .focused($passwordFocused)
                .onSubmit(join)
                .privacySensitive()
                .inputField()
                .accessibilityIdentifier("join.password")
            if let rejection {
                Label(rejection.message, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("join.error")
            }
            MainActionButton(title: "Einträge übernehmen", isBusy: isWorking, action: join)
                .disabled(password.isEmpty)
                .accessibilityIdentifier("join.confirm")
        }
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            passwordFocused = true
        }
    }

    private var done: some View {
        GuardianPage {
            GuardianSpeech(mood: .happy, size: 130, line: "Geschafft. Jetzt passe ich auf alles zusammen auf.")
            PageTitle(title: "Zusammengeführt", message: "Die Einträge des anderen CardSafe stehen jetzt hier in der Liste.")
            section("So geht es auf dem anderen Gerät weiter") {
                ExplainedPoint(systemImage: "1.circle.fill", text: "Öffne CardSafe auf dem anderen Gerät. Sobald es von der Zusammenführung erfahren hat, sperrt es sich und fragt nach einem Tresorschlüssel. Das kann ein paar Minuten dauern.")
                ExplainedPoint(systemImage: "2.circle.fill", text: "Zeig den Tresorschlüssel hier an, in den Einstellungen unter „Weiteres Gerät hinzufügen“, und scanne ihn mit dem anderen Gerät. Oder tippe dort die 24 Wörter ein.")
                ExplainedPoint(systemImage: "3.circle.fill", text: "Gib dort danach das Passwort von diesem Gerät ein.")
                ExplainedPoint(systemImage: "4.circle.fill", text: "Wirf den Wiederherstellungsbogen des anderen CardSafe weg. Er gilt nicht mehr.")
            }
            .accessibilityIdentifier("join.nextSteps")
            Text("Was das andere Gerät bis dahin noch speichert, hole ich nach, sobald es hier ankommt. Das geht 30 Tage lang.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            MainActionButton(title: "Fertig") {
                dismiss()
            }
            .accessibilityIdentifier("join.done")
        }
    }

    private func section(_ title: LocalizedStringKey, @ViewBuilder points: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.headline)
            points()
        }
        .panel()
    }

    // MARK: - Actions

    private func takeSecret(_ phrase: String) -> LocalizedStringKey? {
        switch vault.secret(ofSeparateVault: phrase) {
            case .success(let secret):
                self.secret = secret
                rejection = nil
                path = [.secret, .password]
                return nil
            case .failure(let rejection):
                return rejection.message
        }
    }

    private func join() {
        guard let secret, !password.isEmpty, !isWorking else { return }
        isWorking = true
        Task {
            rejection = await vault.join(vaultWith: secret, password: password)
            isWorking = false
            password = ""
            if rejection == nil {
                passwordFocused = false
                path = [.done]
            }
        }
    }
}

private extension Vault.JoinRejection {
    var message: LocalizedStringKey {
        switch self {
            case .unreadable: Vault.SecretRejection.unreadable.message
            case .ownSecret: "Das ist der Tresorschlüssel von diesem CardSafe. Gebraucht wird der vom anderen Gerät."
            case .ofAnotherVault: "Dieser Tresorschlüssel gehört nicht zu dem zweiten CardSafe, das hier liegt."
            case .wrongPassword: "Das ist nicht das Passwort des anderen CardSafe."
            case .interrupted: "CardSafe wurde währenddessen gesperrt. Versuch es noch einmal."
            case .notStored: "Das Zusammenführen ist nicht fertig geworden. Verloren ist nichts. Versuch es noch einmal."
        }
    }
}
