import SwiftUI

struct SetupView: View {
    @Binding var step: SetupStep

    var body: some View {
        NavigationStack(path: Binding(
            get: { step == .welcome ? [] : [step] },
            set: { step = $0.last ?? .welcome }
        )) {
            WelcomeView()
                .navigationDestination(for: SetupStep.self) { step in
                    switch step {
                        case .welcome: WelcomeView()
                        case .newPassword: PasswordSetupView(purpose: .firstPassword)
                        case .otherDevice: DeviceGuideView(perspective: .newDevice)
                    }
                }
        }
    }
}

private struct WelcomeView: View {
    var body: some View {
        GuardianPage(spacing: 24) {
            GuardianSpeech(mood: .waving, size: 168, line: "Hallo, ich bin Bo, dein Schlossgeist.")
            PageTitle(
                title: "Willkommen bei Hidden Pocket",
                message: "Deine Karten und Notizen, sicher verschlüsselt. Und ich passe auf sie auf."
            )
            VStack(spacing: 12) {
                NavigationLink(value: SetupStep.newPassword) {
                    ChoiceLabel(title: "Neu anfangen", message: "Ich bin zum ersten Mal hier.", systemImage: "sparkles")
                }
                .accessibilityIdentifier("setup.new")
                NavigationLink(value: SetupStep.otherDevice) {
                    ChoiceLabel(
                        title: "Ich nutze Hidden Pocket schon",
                        message: "Hol meine Einträge hierher.",
                        systemImage: "iphone.and.arrow.forward.inward"
                    )
                }
                .accessibilityIdentifier("setup.otherDevice")
            }
            .buttonStyle(.plain)
        }
    }
}

struct VaultFoundView: View {
    let onContinue: () -> Void
    @EnvironmentObject private var vault: Vault
    @State private var hasArrived = false

    var body: some View {
        GuardianPage(spacing: 24) {
            GuardianSpeech(mood: .happy, size: 150, line: "Gefunden! Deine Daten sind da.")
            if vault.missingSecret == nil {
                PageTitle(
                    title: "Nur noch dein Passwort",
                    message: "Es ist dasselbe wie auf deinem anderen Gerät. Ein neues brauchst du nicht."
                )
            } else {
                PageTitle(
                    title: "Noch zwei Dinge",
                    message: "Zuerst der Tresorschlüssel von deinem anderen Gerät oder von deinem Wiederherstellungsbogen, dann dein Passwort. Es ist dasselbe wie auf deinem anderen Gerät."
                )
            }
            MainActionButton(title: "Weiter", action: onContinue)
                .accessibilityIdentifier("setup.foundContinue")
        }
        .sensoryFeedback(.success, trigger: hasArrived)
        .onAppear { hasArrived = true }
    }
}

/// The closing pages: the vault is open, the entries come next. The device gets its name first.
/// A device that made the vault then has to keep the recovery sheet; one that was given the secret is done.
struct SetupFinishedView: View {
    let onFinish: () -> Void
    @EnvironmentObject private var vault: Vault
    @State private var name = ""
    @State private var suggestedName = ""
    @State private var offersRecoverySheet = false

    var body: some View {
        if offersRecoverySheet {
            RecoverySheetOffer(onFinish: onFinish)
                .transition(.opacity)
        } else {
            devicePage
        }
    }

    private var devicePage: some View {
        GuardianPage(alignment: .top) {
            GuardianSpeech(mood: .happy, size: 110, line: "Geschafft! Ab jetzt passe ich hier auf.")
            VStack(alignment: .leading, spacing: 10) {
                Text("Wie heißt dieses Gerät?")
                    .font(.headline)
                TextField("Name des Geräts", text: $name)
                    .textFieldStyle(.plain)
                    .capitalizesWords()
                    .submitLabel(.done)
                    .padding(12)
                    .background(Color.fieldFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityIdentifier("setup.deviceName")
                Text("Daran erkennst du es später in deiner Geräteliste.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .panel()
            VStack(alignment: .leading, spacing: 12) {
                Label {
                    Text("Hidden Pocket läuft auch auf deinen anderen Geräten")
                } icon: {
                    Image(systemName: "macbook.and.iphone")
                        .foregroundStyle(.tint)
                }
                .font(.headline)
                Text("Schalte die Synchronisierung ein, dann kommen deine Einträge verschlüsselt über iCloud dorthin. Wie du ein Gerät dazuholst, zeige ich dir gleich in der Übersicht.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Divider()
                SyncToggle()
                    .accessibilityIdentifier("setup.sync")
            }
            .panel()
            MainActionButton(title: "Weiter", action: finish)
                .accessibilityIdentifier("setup.finish")
        }
        .onAppear {
            suggestedName = vault.devices().first?.name ?? ""
            name = suggestedName
        }
    }

    private func finish() {
        if name != suggestedName {
            vault.renameThisDevice(name)
        }
        guard !vault.recoverySheetIsKept else {
            onFinish()
            return
        }
        withAnimation(.smooth(duration: 0.35)) {
            offersRecoverySheet = true
        }
    }
}

/// The last page of the setup, and the page a relaunch returns to as long as the sheet is not recorded as kept.
/// There is no way past it: without the sheet, losing this device loses the entries.
struct RecoverySheetOffer: View {
    let onFinish: () -> Void
    @EnvironmentObject private var vault: Vault
    @State private var showsSheet = false

    var body: some View {
        GuardianPage(spacing: 20) {
            GuardianSpeech(mood: .watching, size: 110, line: "Eins noch: dein Tresorschlüssel.")
            PageTitle(
                title: "Wiederherstellungsbogen",
                message: "Ein neues Gerät braucht neben deinem Passwort den Tresorschlüssel. Er liegt nur auf deinen Geräten und nie in iCloud. Der Bogen hält ihn fest, falls du einmal kein Gerät mehr hast."
            )
            if vault.recoverySheetIsKept {
                MainActionButton(title: "Los geht’s", action: onFinish)
                    .accessibilityIdentifier("setup.recovery.done")
                Button("Bogen noch einmal anzeigen", action: show)
                    .font(.footnote.weight(.medium))
                    .tint(.accentInk)
            } else {
                MainActionButton(title: "Bogen anzeigen", systemImage: "doc.text.magnifyingglass", action: show)
                    .accessibilityIdentifier("setup.recovery.show")
                Label("Ohne ein anderes Gerät und ohne diesen Bogen lässt sich dein Hidden Pocket auf keinem neuen Gerät öffnen. Deshalb geht es erst weiter, wenn du den Bogen gesichert und drei Wörter daraus genannt hast.", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .sheet(isPresented: $showsSheet) {
            RecoverySheetView(onFinished: onFinish)
        }
    }

    private func show() {
        Task {
            showsSheet = await vault.secretAfterConfirmation() != nil
        }
    }
}

struct SyncToggle: View {
    @EnvironmentObject private var settingsAccessor: SettingsAccessor

    var body: some View {
        Toggle("Über iCloud synchronisieren", isOn: $settingsAccessor.globalSyncIndicator)
            .toggleStyle(.switch)
            .tint(.green)
    }
}
