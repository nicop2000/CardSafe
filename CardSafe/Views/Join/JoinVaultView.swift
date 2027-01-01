import SwiftUI

/// Explains what a separate vault is, which of the two remains once they are joined and what that changes
/// on either device, and then joins them: the other vault's secret is asked for first, its password second.
struct JoinVaultView: View {
    private enum Step: Hashable {
        case secret
        case password
        case done
    }

    let separate: Vault.SeparateVault
    /// Leads to the recovery sheet of the open vault, which has to be kept before that vault can be the one that remains.
    let onKeepSheet: () -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var vault: Vault
    @State private var path: [Step] = []
    /// The other vault's secret, kept here between the two steps and nowhere else.
    @State private var secret: VaultSecret?
    @State private var password = ""
    @State private var rejection: Vault.JoinRejection?
    @State private var isWorking = false
    /// Which vault remained, as it stood when the user started: once joined, the separate vault is no longer there to ask.
    @State private var otherRemained = false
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
        .sheetSize()
        .interactiveDismissDisabled(isWorking)
        .sensoryFeedback(.success, trigger: path) { _, new in new.last == .done }
    }

    private var closeButton: some ToolbarContent {
        ToolbarItem(placement: .trailingClose) {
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
            GuardianSpeech(mood: .worried, size: 104, line: "Hier liegen zwei Hidden Pockets nebeneinander.")
            PageTitle(title: "Ein zweites Hidden Pocket")
            section("Was ich hier sehe") {
                ExplainedPoint(systemImage: "rectangle.on.rectangle", text: "Neben deinem Hidden Pocket liegt im selben Schlüsselbund ein zweites. Dieses Gerät kann es nicht lesen, und das andere Gerät liest deins nicht.")
                ExplainedPoint(systemImage: "clock.arrow.circlepath", text: "Das passiert, wenn ein zweites Gerät eingerichtet wurde, bevor das Hidden Pocket des ersten dort angekommen war, oder während die Synchronisierung ausgeschaltet war.")
                ExplainedPoint(systemImage: "exclamationmark.shield", text: "Ob es von dir stammt, kann ich nicht prüfen. Hast du nie ein zweites Hidden Pocket eingerichtet, dann gib nichts ein: Vielleicht hat es jemand anderes angelegt. Mit „Kenne ich nicht“ ganz unten blendest du den Hinweis aus.")
                ExplainedPoint(systemImage: "checkmark.circle", text: "Ist es deins, ist nichts verloren. Seine Einträge liegen verschlüsselt hier. Dieses Gerät kann sie nur noch nicht lesen.")
            }
            .accessibilityIdentifier("join.meaning")
            section("Was Zusammenführen macht") {
                ExplainedPoint(systemImage: "arrow.triangle.merge", text: "Aus den beiden Hidden Pockets wird eines, in dem alle Einträge stehen. Beide Geräte gehören danach dazu.")
                ExplainedPoint(systemImage: "key", text: "Dafür gibst du hier einmal den Tresorschlüssel und das Passwort des anderen Hidden Pocket ein. So weiß ich, dass es deins ist.")
            }
            section(separate.remainsAfterJoin ? "Es bleibt das Hidden Pocket vom anderen Gerät" : "Es bleibt das Hidden Pocket von diesem Gerät") {
                if separate.remainsAfterJoin {
                    ExplainedPoint(systemImage: "arrow.right.circle", text: "Dieses Gerät wechselt in das andere Hidden Pocket und nimmt seine Einträge mit. Danach entsperrst du es mit dem Passwort des anderen Hidden Pocket. Das bisherige Passwort von diesem Gerät gilt dann nicht mehr.")
                    ExplainedPoint(systemImage: "doc.text", text: "Der Wiederherstellungsbogen des anderen Hidden Pocket gilt weiter. Der von diesem Gerät gilt danach nicht mehr.")
                    ExplainedPoint(systemImage: "laptopcomputer.and.iphone", text: "Auf dem anderen Gerät musst du nichts eingeben. Es zeigt dieses Gerät als neues Gerät an. Bestätige es dort.")
                } else {
                    ExplainedPoint(systemImage: "key", text: "Passwort und Wiederherstellungsbogen von diesem Gerät gelten weiter.")
                    ExplainedPoint(systemImage: "laptopcomputer.and.iphone", text: "Das andere Gerät sperrt sich und braucht dann den Tresorschlüssel und das Passwort von diesem Hidden Pocket. Den Tresorschlüssel findest du hier in den Einstellungen unter „Weiteres Gerät hinzufügen“ oder auf dem Wiederherstellungsbogen von diesem Hidden Pocket.")
                    ExplainedPoint(systemImage: "doc.text", text: "Der Wiederherstellungsbogen des anderen Hidden Pocket gilt danach nicht mehr.")
                }
                ExplainedPoint(systemImage: "equal.circle", text: "Welches von beiden bleibt, steht fest und hängt nicht davon ab, auf welchem Gerät du zusammenführst. Führst du auf beiden zusammen, kommt dasselbe heraus.")
                ExplainedPoint(systemImage: "exclamationmark.triangle", text: "Setze keines der beiden Geräte zurück, weder vorher noch danach. Zurücksetzen löscht alles, was Hidden Pocket im Schlüsselbund hat: vorher beide Hidden Pockets, danach das gemeinsame mit allen Einträgen.")
            }
            .accessibilityIdentifier("join.remaining")
            if needsSheetFirst {
                section("Zuerst der Wiederherstellungsbogen") {
                    ExplainedPoint(systemImage: "doc.badge.ellipsis", text: "Nach dem Zusammenführen gilt nur noch der Wiederherstellungsbogen von diesem Hidden Pocket, und den hast du noch nicht gesichert. Ohne ihn gäbe es danach keinen gültigen Bogen mehr. Sichere ihn zuerst und komm dann über den Hinweis in der Übersicht hierher zurück.")
                }
                .accessibilityIdentifier("join.sheetFirst")
                MainActionButton(title: "Bogen sichern") {
                    dismiss()
                    onKeepSheet()
                }
                .accessibilityIdentifier("join.keepSheet")
            } else {
                MainActionButton(title: "Zusammenführen") {
                    otherRemained = separate.remainsAfterJoin
                    path = [.secret]
                }
                .accessibilityIdentifier("join.start")
            }
            VStack(spacing: 10) {
                Text("Du hast nie ein zweites Hidden Pocket eingerichtet? „Kenne ich nicht“ blendet den Hinweis auf diesem Gerät aus. Gelöscht wird dabei nichts.")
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

    /// The open vault would remain and nobody has shown that its sheet exists, while the other one's stops being valid.
    private var needsSheetFirst: Bool {
        !separate.remainsAfterJoin && !vault.recoverySheetIsKept
    }

    private var secretEntry: some View {
        GuardianPage(alignment: .top) {
            GuardianSpeech(mood: .searching, size: 72, line: "Zeig mir den Tresorschlüssel des anderen Hidden Pocket.")
            PageTitle(
                title: "Tresorschlüssel des anderen Hidden Pocket",
                message: otherRemained
                    ? "Du findest ihn auf dem anderen Gerät in den Einstellungen unter „Weiteres Gerät hinzufügen“ oder auf dem Wiederherstellungsbogen, den du dort gesichert hast. Der Tresorschlüssel von diesem Gerät ist nicht gemeint. Dieses Gerät behält ihn: Es ist der Tresorschlüssel des Hidden Pocket, das bleibt."
                    : "Du findest ihn auf dem anderen Gerät in den Einstellungen unter „Weiteres Gerät hinzufügen“ oder auf dem Wiederherstellungsbogen, den du dort gesichert hast. Der Tresorschlüssel von diesem Gerät ist nicht gemeint.")
            SecretEntryView(identifier: "join.secret", take: takeSecret)
        }
        .inlineNavigationTitle()
    }

    private var passwordEntry: some View {
        GuardianPage(alignment: .top) {
            GuardianSpeech(mood: passwordFocused ? .shy : .watching, size: 72,
                           line: passwordFocused ? "Ich schaue nicht hin." : "Jetzt noch das Passwort von dort.")
            PageTitle(
                title: "Passwort des anderen Hidden Pocket",
                message: "Gib das Passwort ein, mit dem du Hidden Pocket auf dem anderen Gerät entsperrst. Es kann dasselbe sein wie hier.")
            SecureField("Passwort des anderen Hidden Pocket", text: $password)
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
            Text("Ein falsches Passwort zählt hier wie eines auf dem Sperrbildschirm. Freie Fehlversuche, bevor Hidden Pocket sich sperrt und dich warten lässt: \(vault.attemptsBeforeWait)")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("join.attempts")
            MainActionButton(title: "Zusammenführen", isBusy: isWorking, action: join)
                .disabled(password.isEmpty)
                .accessibilityIdentifier("join.confirm")
        }
        .inlineNavigationTitle()
        .onAppear {
            passwordFocused = true
        }
    }

    private var done: some View {
        GuardianPage {
            GuardianSpeech(mood: .happy, size: 130, line: "Geschafft. Jetzt passe ich auf alles zusammen auf.")
            if otherRemained {
                PageTitle(
                    title: "Zusammengeführt",
                    message: "Geblieben ist das Hidden Pocket vom anderen Gerät. Dieses Gerät gehört jetzt dazu, und seine Einträge stehen mit denen von dort in der Liste.")
                section("Was ab jetzt gilt") {
                    ExplainedPoint(systemImage: "key", text: "Dieses Gerät entsperrst du ab jetzt mit dem Passwort des anderen Hidden Pocket. War das bisherige Passwort von diesem Gerät ein anderes, gilt es nicht mehr.")
                    ExplainedPoint(systemImage: "doc.text", text: "Der Wiederherstellungsbogen des anderen Hidden Pocket gilt weiter. Wirf den Bogen von diesem Gerät weg: Seine Wörter öffnen nichts mehr.")
                    ExplainedPoint(systemImage: "laptopcomputer.and.iphone", text: "Auf dem anderen Gerät musst du nichts eingeben. Es zeigt dieses Gerät als neues Gerät an. Bestätige es dort.")
                    ExplainedPoint(systemImage: "person.crop.circle.badge.questionmark", text: "Die Geräte des anderen Hidden Pocket zeige ich dir in der Übersicht. Bestätige die, die du kennst.")
                    ExplainedPoint(systemImage: "ipad.and.iphone", text: "Hattest du das Hidden Pocket von diesem Gerät noch auf weiteren Geräten, sperren die sich und brauchen den Tresorschlüssel und das Passwort des anderen Hidden Pocket.")
                    ExplainedPoint(systemImage: "exclamationmark.triangle", text: "Setze keines der Geräte zurück, auch nicht über „Passwort vergessen?“. Zurücksetzen löscht das zusammengeführte Hidden Pocket mit allen Einträgen, bei eingeschalteter Synchronisierung auf allen deinen Geräten.")
                }
                .accessibilityIdentifier("join.nextSteps")
            } else {
                PageTitle(
                    title: "Zusammengeführt",
                    message: "Geblieben ist das Hidden Pocket von diesem Gerät. Sein Passwort und sein Wiederherstellungsbogen gelten weiter, und die Einträge des anderen Hidden Pocket stehen jetzt hier in der Liste.")
                section("So geht es auf dem anderen Gerät weiter") {
                    ExplainedPoint(systemImage: "1.circle.fill", text: "Öffne Hidden Pocket auf dem anderen Gerät. Sobald es von der Zusammenführung erfahren hat, sperrt es sich und fragt nach einem Tresorschlüssel. Das kann ein paar Minuten dauern. Zeigt es bis dahin noch den Hinweis auf ein zweites Hidden Pocket, warte einen Moment.")
                    ExplainedPoint(systemImage: "2.circle.fill", text: "Zeig den Tresorschlüssel hier an, in den Einstellungen unter „Weiteres Gerät hinzufügen“, und scanne ihn mit dem anderen Gerät. Oder tippe dort die 24 Wörter ein.")
                    ExplainedPoint(systemImage: "3.circle.fill", text: "Gib dort danach das Passwort von diesem Gerät ein.")
                    ExplainedPoint(systemImage: "4.circle.fill", text: "Wirf den Wiederherstellungsbogen des anderen Hidden Pocket weg. Er gilt nicht mehr.")
                    ExplainedPoint(systemImage: "exclamationmark.triangle", text: "Setze keines der Geräte zurück, auch nicht über „Passwort vergessen?“. Zurücksetzen löscht das zusammengeführte Hidden Pocket mit allen Einträgen, bei eingeschalteter Synchronisierung auf allen deinen Geräten.")
                }
                .accessibilityIdentifier("join.nextSteps")
                Text("Die Geräte des anderen Hidden Pocket zeige ich dir in der Übersicht. Bestätige die, die du kennst. Was das andere Gerät bis dahin noch speichert, hole ich nach, sobald es hier ankommt. Das geht 30 Tage lang.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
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
            case .ownSecret: "Das ist der Tresorschlüssel von diesem Hidden Pocket. Gebraucht wird der vom anderen Gerät."
            case .ofAnotherVault: "Dieser Tresorschlüssel gehört nicht zu dem zweiten Hidden Pocket, das hier liegt."
            case .wrongPassword: "Das ist nicht das Passwort des anderen Hidden Pocket."
            case .interrupted: "Hidden Pocket wurde währenddessen gesperrt. Versuch es noch einmal."
            case .sheetNotKept: "Sichere zuerst den Wiederherstellungsbogen von diesem Hidden Pocket. Nach dem Zusammenführen ist er der einzige, der gilt."
            case .notStored: "Das Zusammenführen ist nicht fertig geworden. Verloren ist nichts. Versuch es noch einmal."
        }
    }
}
