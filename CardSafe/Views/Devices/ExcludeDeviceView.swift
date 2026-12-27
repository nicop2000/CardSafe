import SwiftUI

enum ExclusionChoice: Hashable {
    /// One's own device that is out of use.
    case mine
    /// A device nobody here knows.
    case unknown
}

struct ExcludeDeviceView: View {
    private enum Step: Hashable {
        case confirm(ExclusionChoice)
        case done(ExclusionChoice)
    }

    let device: DeviceRecord
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var settingsAccessor: SettingsAccessor
    @EnvironmentObject private var vault: Vault
    @State private var path: [Step]
    @State private var entry = NewPassword()
    @State private var problem: NewPassword.Problem?
    @State private var isWorking = false
    @State private var failure: Vault.ExclusionResult?
    @FocusState private var focus: NewPasswordFields.Field?

    init(device: DeviceRecord, choice: ExclusionChoice? = nil) {
        self.device = device
        _path = State(initialValue: choice.map { [.confirm($0)] } ?? [])
    }

    var body: some View {
        // The exclusion travels through iCloud like everything else. Without sync it would never arrive.
        if settingsAccessor.globalSyncIndicator {
            flow
        } else {
            NavigationStack {
                syncNeeded.toolbar { closeButton }
            }
        }
    }

    private var flow: some View {
        NavigationStack(path: $path) {
            choices
                .toolbar { closeButton }
                .navigationDestination(for: Step.self) { step in
                    switch step {
                        case .confirm(.mine): confirmMine.toolbar { closeButton }
                        case .confirm(.unknown): confirmUnknown.toolbar { closeButton }
                        case .done(let choice): done(choice).navigationBarBackButtonHidden()
                    }
                }
        }
        .interactiveDismissDisabled(isWorking)
        .newPasswordAlert($problem)
        .alert(
            failure == .passwordReplacedOnly ? "Das Passwort ist ersetzt, das Gerät aber noch nicht ausgeschlossen" : "Das Gerät konnte nicht ausgeschlossen werden",
            isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } }), presenting: failure
        ) { _ in
            Button("OK", role: .cancel) { }
        } message: { failure in
            if failure == .passwordReplacedOnly {
                Text("Ab jetzt gilt nur dein neues Passwort. Schließe das Gerät noch einmal aus und wähle „Es ist meins, aber ausgedient“: Das nimmt es von der Liste, ohne das Passwort ein weiteres Mal zu ersetzen.")
            } else {
                Text("Es hat sich nichts geändert. Versuche es bitte noch einmal.")
            }
        }
        .sensoryFeedback(.success, trigger: path) { _, new in
            if case .done = new.last { true } else { false }
        }
    }

    private var closeButton: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Schließen", systemImage: "xmark") {
                dismiss()
            }
            .disabled(isWorking)
            .accessibilityIdentifier("exclude.close")
        }
    }

    // MARK: - Steps

    private var syncNeeded: some View {
        GuardianPage {
            GuardianSpeech(mood: .worried, size: 104, line: "So erreiche ich das Gerät nicht.")
            PageTitle(title: "„\(device.name)“ ausschließen", message: "Um dieses Gerät auszuschließen, schalte zuerst die Synchronisierung ein. Sonst kommt der Ausschluss dort nie an.")
            MainActionButton(title: "Fertig") {
                dismiss()
            }
            .accessibilityIdentifier("exclude.syncNeeded")
        }
    }

    private var choices: some View {
        GuardianPage {
            GuardianSpeech(mood: .watching, size: 104, line: "Sag mir, was mit diesem Gerät ist.")
            PageTitle(title: "„\(device.name)“ ausschließen")
            VStack(spacing: 12) {
                NavigationLink(value: Step.confirm(.mine)) {
                    ChoiceLabel(title: "Es ist meins, aber ausgedient",
                                message: "Es verschwindet aus der Liste. Dein Passwort bleibt gleich.",
                                systemImage: "archivebox")
                }
                .accessibilityIdentifier("exclude.mine")
                NavigationLink(value: Step.confirm(.unknown)) {
                    ChoiceLabel(title: "Ich kenne dieses Gerät nicht",
                                message: "Wir tauschen Passwort und Schlüssel aus. Was du ab dann speicherst oder änderst, kann es nicht mehr lesen.",
                                systemImage: "exclamationmark.shield")
                }
                .accessibilityIdentifier("exclude.unknown")
            }
            .buttonStyle(.plain)
        }
    }

    private var confirmMine: some View {
        GuardianPage {
            GuardianSpeech(mood: .watching, size: 104, line: "Alles klar, ich nehme es von der Liste.")
            PageTitle(title: "„\(device.name)“ ausschließen")
            VStack(alignment: .leading, spacing: 14) {
                consequence("lock", "Das Gerät sollte sich sperren, sobald es wieder online ist.")
                consequence("key", "Mit deinem Passwort kommt es jederzeit zurück.")
                consequence("checkmark.circle", "Auf deinen anderen Geräten ändert sich nichts.")
            }
            .panel()
            Text("Hat das Gerät jetzt jemand anderes, der dein Passwort kennen könnte? Dann geh zurück und wähle „Ich kenne dieses Gerät nicht“.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            MainActionButton(title: "Gerät ausschließen", role: .destructive, isBusy: isWorking) {
                exclude(.noLongerUsed, choice: .mine)
            }
            .accessibilityIdentifier("exclude.confirm")
        }
    }

    private var confirmUnknown: some View {
        GuardianPage {
            GuardianSpeech(
                mood: focus == nil ? .alarmed : .shy, size: 104,
                line: focus == nil ? "Dann tauschen wir jetzt das Schloss aus." : "Ich halte mir die Augen zu. Versprochen."
            )
            PageTitle(title: "„\(device.name)“ ausschließen",
                      message: "Jemand kennt dein App-Passwort und hat Zugriff auf deinen Apple-Account.")
            VStack(alignment: .leading, spacing: 14) {
                consequence("key", "Du legst ein neues Passwort fest, und alle Einträge bekommen einen neuen Schlüssel. Was du ab dann speicherst oder änderst, kann dieses Gerät nicht mehr lesen.")
                consequence("doc.text", "Auch der Tresorschlüssel wird ersetzt. Dein bisheriger Wiederherstellungsbogen gilt danach nicht mehr.")
                consequence("eye", "Was dort schon zu sehen war, kann ich nicht zurückholen.")
            }
            .panel()
            remainingDevices
            NewPasswordFields(entry: $entry, focus: $focus, onSubmit: excludeUnknown)
            MainActionButton(title: "Ausschließen und Passwort ersetzen", role: .destructive, isBusy: isWorking, action: excludeUnknown)
                .disabled(!entry.isComplete)
                .accessibilityIdentifier("exclude.confirm")
        }
    }

    private func done(_ choice: ExclusionChoice) -> some View {
        GuardianPage {
            GuardianSpeech(mood: .happy, size: 130, line: choice == .mine ? "Erledigt. Es steht nicht mehr auf der Liste." : "Neues Schloss, neuer Schlüssel. Was ab jetzt dazukommt, kann es nicht mehr lesen.")
            PageTitle(title: "„\(device.name)“ ist ausgeschlossen")
            if choice == .unknown {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Das solltest du jetzt noch tun")
                        .font(.headline)
                    consequence("person.crop.circle.badge.exclamationmark", "Sieh in den iOS-Einstellungen unter deinem Namen nach, welche Geräte bei deinem Apple-Account angemeldet sind. Entferne fremde und ändere dort das Passwort.")
                    consequence("doc.text", "Sichere den Wiederherstellungsbogen neu. Der Tresorschlüssel wurde ersetzt, der alte Bogen gilt nicht mehr.")
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("exclude.newSheet")
                    consequence("laptopcomputer.and.iphone", "Gib auf deinen anderen Geräten das neue CardSafe-Passwort ein.")
                    let needingWords = names(of: vault.remainingDevices(afterExcluding: device.id).needingWords)
                    if !needingWords.isEmpty {
                        consequence("list.number", "Auf diesen Geräten brauchst du außerdem die 24 Wörter des neuen Tresorschlüssels: \(needingWords). Du findest sie hier in den Einstellungen unter „Weiteres Gerät hinzufügen“.")
                    }
                }
                .panel()
                .accessibilityIdentifier("exclude.nextSteps")
            }
            MainActionButton(title: "Fertig") {
                dismiss()
            }
            .accessibilityIdentifier("exclude.done")
        }
    }

    /// Which of the other devices are sent the new secret, and which have to be given its words.
    @ViewBuilder
    private var remainingDevices: some View {
        let remaining = vault.remainingDevices(afterExcluding: device.id)
        if !remaining.keepingAccess.isEmpty || !remaining.needingWords.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("Deine anderen Geräte")
                    .font(.headline)
                if !remaining.keepingAccess.isEmpty {
                    consequence("checkmark.circle", "Bleiben dabei, dort gibst du nur das neue Passwort ein: \(names(of: remaining.keepingAccess))")
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("exclude.keepingAccess")
                }
                if !remaining.needingWords.isEmpty {
                    consequence("list.number", "Brauchen danach das neue Passwort und die 24 Wörter des neuen Tresorschlüssels, weil du sie auf diesem Gerät noch nicht als deine bestätigt hast: \(names(of: remaining.needingWords))")
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("exclude.needingWords")
                }
            }
            .panel()
        }
    }

    private func names(of devices: [DeviceRecord]) -> String {
        devices.map { String(localized: "„\($0.name)“") }.formatted(.list(type: .and))
    }

    private func consequence(_ systemImage: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: systemImage)
                .foregroundStyle(.tint)
                .frame(width: 26)
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Actions

    private func excludeUnknown() {
        guard entry.isComplete, !isWorking else { return }
        problem = entry.problem
        guard problem == nil else { return }
        focus = nil
        isWorking = true
        Task {
            // Whoever holds the device knows the current password, so keeping it would keep them in.
            let isUnchanged = await vault.verify(password: entry.password)
            isWorking = false
            guard !isUnchanged else {
                problem = .unchanged
                return
            }
            exclude(.unknown(newPassword: entry.password), choice: .unknown)
        }
    }

    private func exclude(_ exclusion: Vault.Exclusion, choice: ExclusionChoice) {
        guard !isWorking else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            guard await DeviceAuthentication.confirm(reason: String(localized: "Bestätige, dass das Gerät ausgeschlossen werden soll"), orPasswordOf: vault) else { return }
            switch await vault.exclude(deviceID: device.id, exclusion) {
                case .excluded:
                    path = [.done(choice)]
                case .nothingChanged:
                    failure = .nothingChanged
                case .passwordReplacedOnly:
                    // The new password is in force, so asking for another one would be wrong. Only the list is left to do.
                    entry = NewPassword()
                    path = []
                    failure = .passwordReplacedOnly
            }
        }
    }
}
