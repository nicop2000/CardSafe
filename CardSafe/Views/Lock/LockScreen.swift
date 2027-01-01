import LocalAuthentication
import SwiftUI

struct LockScreen: View {
    /// Whether the app was opened while locked, as opposed to locked by hand just now.
    let wasOpened: Bool
    /// Whether the page is open that replaces a forgotten password. Face ID must not open the app meanwhile.
    @Binding var replacesPassword: Bool
    /// Whether the user is at the app. Only then does the Mac wait for a finger.
    let isAttended: Bool
    let authenticate: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var vault: Vault
    @FocusState private var passwordFocused: Bool
    @State private var password = ""
    @State private var attempt = UnlockAttempt.none
    @State private var rejections = 0
    @State private var showPasswordForgotten = false
    @State private var showAdoptVault = false

    private var reason: LockReason { LockReason(vault: vault) }

    private var moment: LockMoment {
        LockMoment(state: vault.state, reason: reason, isLockedOut: vault.lockedOutUntil != nil,
                   attempt: attempt, hasInput: !password.isEmpty,
                   isOnGuard: wasOpened || rejections > 0)
    }

    var body: some View {
        GuardianPage(alignment: .top) {
            GuardianSpeech(mood: moment.mood, size: 132, line: moment.line, spokenLine: moment.spokenLine)
                .modifier(Shake(progress: reduceMotion ? 0 : CGFloat(rejections)))
            VStack(spacing: 10) {
                PageTitle(title: title)
                hint
            }
            if vault.missingSecret != nil {
                SecretEntryView(identifier: "lock.secret") { vault.enterSecret(phrase: $0)?.message }
            } else {
                passwordEntry
            }
            if vault.canUnlockWithBiometrics {
                #if os(macOS)
                TouchIDWaiter(isWaiting: isAttended && !replacesPassword && vault.state == .locked)
                #else
                Button(action: authenticate) {
                    Image(systemName: Self.biometrySymbol)
                        .font(.title)
                        .padding(8)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityIdentifier("faceid")
                #endif
            }
            if reason == .differentVault {
                Button("Neues Hidden Pocket übernehmen") {
                    showAdoptVault = true
                }
                .font(.footnote.weight(.medium))
                .tint(.accentInk)
                .accessibilityIdentifier("lock.adoptVault")
                .confirmationDialog("Neues Hidden Pocket übernehmen?", isPresented: $showAdoptVault, titleVisibility: .visible) {
                    Button("Ja, übernehmen", action: adoptVault)
                } message: {
                    Text("Tu das nur, wenn du Hidden Pocket selbst zurückgesetzt und neu eingerichtet hast. Danach gibst du das Passwort noch einmal ein.")
                }
            }
            // Resetting deletes the entries on every device and asks for no more than this device's code.
            // An excluded device must not be able to do that.
            if vault.state != .excluded {
                Button("Passwort vergessen?") {
                    showPasswordForgotten = true
                }
                .font(.footnote.weight(.medium))
                .tint(.accentInk)
                .accessibilityIdentifier("lock.forgotPassword")
                .confirmationDialog("Passwort vergessen?", isPresented: $showPasswordForgotten, titleVisibility: .visible) {
                    if vault.canReplaceForgottenPassword {
                        Button("Neues Passwort festlegen") {
                            passwordFocused = false
                            replacesPassword = true
                        }
                    }
                    Button("Ja, Passwort zurücksetzen", role: .destructive, action: resetEverything)
                } message: {
                    if reason == .secretOfJoinedVault || reason == .joinedElsewhere {
                        Text("Das Hidden Pocket von diesem Gerät wurde mit einem zweiten zusammengeführt. Zurücksetzen löscht hier das gemeinsame Hidden Pocket mit allen Einträgen, bei eingeschalteter Synchronisierung auf allen deinen Geräten. Du brauchst dein bisheriges Passwort nicht mehr: Weiter kommst du mit dem Tresorschlüssel und dem Passwort des anderen Hidden Pocket.")
                    } else if vault.canReplaceForgottenPassword {
                        Text("Mit den 24 Wörtern von deinem Wiederherstellungsbogen und Face ID oder Touch ID legst du ein neues Passwort fest, und alle Einträge bleiben. Hast du den Bogen nicht mehr, entsperre Hidden Pocket mit Face ID oder Touch ID: In den Einstellungen findest du ihn noch einmal. Zurücksetzen löscht alle deine Einträge.")
                    } else {
                        Text("Du hast dein Passwort vergessen? Du kannst es zurücksetzen, aber alle deine gespeicherten Karten werden gelöscht.")
                    }
                }
            }
        }
        .sheet(isPresented: $replacesPassword) {
            ForgottenPasswordView()
        }
        .animation(.smooth(duration: 0.25), value: moment)
        .sensoryFeedback(.error, trigger: rejections)
        .sensoryFeedback(.success, trigger: vault.state) { _, new in new == .unlocked }
        .onAppear {
            passwordFocused = !vault.canUnlockWithBiometrics && vault.state != .excluded
        }
        .onChange(of: vault.missingSecret) { _, missing in
            passwordFocused = missing == nil
        }
    }

    private var passwordEntry: some View {
        VStack(spacing: 12) {
            SecureField("Passwort eingeben", text: $password)
                .textContentType(.password)
                .submitLabel(.go)
                .focused($passwordFocused)
                .disabled(vault.lockedOutUntil != nil)
                .onSubmit(unlock)
                .privacySensitive()
                .inputField()
                .accessibilityIdentifier("lock.password")
            // Keeps its place while there is nothing to say, so the button does not move under the finger.
            ZStack {
                Text(verbatim: " ").font(.footnote).accessibilityHidden(true)
                feedback
            }
            MainActionButton(title: "Entsperren", systemImage: "lock.open.fill", isBusy: attempt == .checking, action: unlock)
                .disabled(password.isEmpty || vault.lockedOutUntil != nil)
                .accessibilityIdentifier("lock.unlock")
        }
    }

    private var title: LocalizedStringKey {
        if vault.state == .unlocked { return "Entsperrt" }
        return switch reason {
            case .secretMissing, .secretOfAnotherVault: "Tresorschlüssel fehlt"
            case .secretReplaced: "Neuer Tresorschlüssel fehlt"
            case .secretOfJoinedVault, .joinedElsewhere: "Zusammengeführt"
            case .excluded: "Dieses Gerät wurde ausgeschlossen"
            default: "Gesperrt"
        }
    }

    @ViewBuilder
    private var hint: some View {
        switch reason {
            case .secretMissing:
                hintText("Dieses Gerät kennt den Tresorschlüssel deines Hidden Pocket noch nicht. Du findest ihn auf deinem anderen Gerät in den Einstellungen unter „Weiteres Gerät hinzufügen“ oder auf deinem Wiederherstellungsbogen. Danach gibst du dein Passwort ein.")
                    .accessibilityIdentifier("lock.secretHint")
            case .secretOfAnotherVault:
                hintText("Hier liegt ein anderes Hidden Pocket als das, das dieses Gerät zuletzt geöffnet hat, und sein Tresorschlüssel fehlt hier. Hast du Hidden Pocket auf einem anderen Gerät zurückgesetzt und neu eingerichtet, findest du den Tresorschlüssel dort. Wenn nicht, hat es jemand anderes angelegt: Gib dann nichts ein.")
                    .accessibilityIdentifier("lock.secretOfAnotherVaultHint")
            case .secretReplaced:
                hintText("Der Tresorschlüssel deines Hidden Pocket wurde ersetzt, als auf einem anderen Gerät ein Gerät ausgeschlossen wurde. Dieses Gerät hat den neuen nicht bekommen. Du findest ihn auf dem Gerät, das ausgeschlossen hat, in den Einstellungen unter „Weiteres Gerät hinzufügen“ oder auf dem neuen Wiederherstellungsbogen. Der alte Bogen gilt nicht mehr. Danach gibst du das neue Passwort ein.")
                    .accessibilityIdentifier("lock.secretReplacedHint")
            case .secretOfJoinedVault:
                hintText("Das Hidden Pocket von diesem Gerät wurde mit einem zweiten Hidden Pocket zusammengeführt. Geblieben ist das andere, und deine Einträge von hier liegen jetzt darin. Verloren ist nichts. Damit dieses Gerät wieder dazugehört, braucht es zuerst den Tresorschlüssel des anderen Hidden Pocket. Du findest ihn auf einem Gerät, das es schon öffnet, in den Einstellungen unter „Weiteres Gerät hinzufügen“ oder auf dessen Wiederherstellungsbogen. Der Bogen von diesem Gerät gilt nicht mehr. Danach gibst du das Passwort des anderen Hidden Pocket ein. Setze dieses Gerät nicht zurück: Das löscht das gemeinsame Hidden Pocket mit allen Einträgen, bei eingeschalteter Synchronisierung auf allen deinen Geräten.")
                    .accessibilityIdentifier("lock.secretOfJoinedVaultHint")
            case .joinedElsewhere:
                hintText("Das Hidden Pocket von diesem Gerät wurde mit einem zweiten Hidden Pocket zusammengeführt, und geblieben ist das andere. Gib hier dessen Passwort ein. War das bisherige Passwort von diesem Gerät ein anderes, gilt es nicht mehr. Setze dieses Gerät nicht zurück: Das löscht das gemeinsame Hidden Pocket mit allen Einträgen, bei eingeschalteter Synchronisierung auf allen deinen Geräten.")
                    .accessibilityIdentifier("lock.joinedElsewhereHint")
            case .routine:
                EmptyView()
            case .firstUnlock:
                hintText("Du richtest Hidden Pocket auf diesem Gerät ein. Gib das Passwort ein, das du auf deinem anderen Gerät festgelegt hast.")
                    .accessibilityIdentifier("lock.firstUnlockHint")
            case .passwordChangedElsewhere:
                hintText("Auf einem anderen Gerät wurde das Passwort ersetzt. Gib hier das neue ein, das bisherige gilt nicht mehr.")
                    .accessibilityIdentifier("lock.passwordChangedHint")
            case .differentVault:
                hintText("Hier liegt nicht mehr das Hidden Pocket, das dieses Gerät zuletzt geöffnet hat. Hast du Hidden Pocket auf einem anderen Gerät zurückgesetzt und neu eingerichtet, kannst du es hier übernehmen. Wenn nicht, hat es jemand anderes angelegt: Übernimm es dann nicht.")
                    .accessibilityIdentifier("lock.differentVaultHint")
            case .excluded:
                hintText(vault.missingSecret == nil
                    ? "Ein anderes Gerät hat dieses hier aus Hidden Pocket entfernt. Soll es wieder dazugehören, gib das aktuelle Passwort ein. Wurde dabei ein neues festgelegt, gilt nur das neue."
                    : "Ein anderes Gerät hat dieses hier aus Hidden Pocket entfernt und dabei den Tresorschlüssel ersetzt. Soll es wieder dazugehören, brauchst du zuerst die 24 Wörter des neuen Tresorschlüssels. Du findest sie auf dem Gerät, das ausgeschlossen hat, in den Einstellungen unter „Weiteres Gerät hinzufügen“ oder auf dem neuen Wiederherstellungsbogen. Danach gibst du das neue Passwort ein.")
                    .accessibilityIdentifier("lock.excludedHint")
        }
    }

    private func hintText(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var feedback: some View {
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
        } else if case .rejected = moment {
            Label("Falsches Passwort", systemImage: "exclamationmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(.red)
                .accessibilityIdentifier("lock.error")
        }
    }

    private static var biometrySymbol: String {
        switch LAContext().biometryType {
            case .touchID: "touchid"
            case .opticID: "opticid"
            default: "faceid"
        }
    }

    private func unlock() {
        guard !password.isEmpty, attempt != .checking else { return }
        attempt = .checking
        Task {
            if await vault.unlock(password: password) {
                attempt = .none
            } else if vault.missingSecret != nil {
                // No password was tried: the secret it would be tried with is not here. The screen asks for that now.
                attempt = .none
            } else if vault.foundDifferentVault {
                // The password was right for the vault that lies here. The screen asks whether to take that one over.
                attempt = .none
            } else {
                attempt = .rejected
                withAnimation(.linear(duration: 0.45)) {
                    rejections += 1
                }
                AccessibilityNotification.Announcement(String(localized: "Falsches Passwort")).post()
            }
            password = ""
        }
    }

    private func adoptVault() {
        passwordFocused = false
        Task {
            guard await DeviceAuthentication.confirmWithoutPassword(reason: String(localized: "Bestätige, dass dieses Gerät das neue Hidden Pocket übernehmen soll")) else { return }
            vault.acceptDifferentVault()
        }
    }

    private func resetEverything() {
        passwordFocused = false
        Task {
            guard await DeviceAuthentication.confirmWithoutPassword(reason: String(localized: "Bestätige, dass alle gespeicherten Karten gelöscht werden sollen")) else { return }
            vault.wipe()
        }
    }
}

private struct Shake: GeometryEffect {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 9 * sin(progress * .pi * 6), y: 0))
    }
}
