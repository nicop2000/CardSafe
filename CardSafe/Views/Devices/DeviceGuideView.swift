import SwiftUI

/// How a second device gets the entries, told from either end.
struct DeviceGuideView: View {
    enum Perspective {
        /// This device is still empty and waits for the entries of another one.
        case newDevice
        /// This device has the entries and another one is to get them.
        case establishedDevice
    }

    let perspective: Perspective
    @EnvironmentObject private var settingsAccessor: SettingsAccessor

    var body: some View {
        GuardianPage(spacing: 16) {
            header
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                GuideStepCard(number: index + 1, step: step, isDone: step.hasSyncToggle && isSyncOnHere)
            }
            switch perspective {
                case .newDevice:
                    troubleshooting
                case .establishedDevice:
                    Label("Danach steht das neue Gerät in deiner Geräteliste, und ich melde es dir in der Übersicht. Kennst du es nicht, kannst du es dort ausschließen.", systemImage: "bell.badge")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
            }
        }
        .animation(.smooth, value: isSyncOnHere)
        .navigationTitle(perspective == .newDevice ? "" : "Gerät hinzufügen")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// While this device is still empty, the switch that matters is the one on the other device.
    private var isSyncOnHere: Bool {
        perspective == .establishedDevice && settingsAccessor.globalSyncIndicator
    }

    @ViewBuilder
    private var header: some View {
        switch perspective {
            case .newDevice:
                GuardianSpeech(mood: .searching, size: 120, line: "Ich halte Ausschau nach deinen Einträgen.")
                PageTitle(title: "Hol deine Einträge hierher")
                HStack(spacing: 10) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Suche nach deinen Daten …")
                            .font(.subheadline.weight(.semibold))
                            .accessibilityIdentifier("guide.searching")
                        Text("Das dauert meist weniger als eine Minute, manchmal aber auch einige Minuten.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .panel()
            case .establishedDevice:
                GuardianSpeech(
                    mood: isSyncOnHere ? .happy : .waving, size: 110,
                    line: isSyncOnHere ? "Dieses Gerät ist bereit. Weiter geht es mit Schritt 2." : "In drei Schritten bin ich auch auf deinem anderen Gerät."
                )
        }
    }

    private var steps: [GuideStep] {
        switch perspective {
            case .newDevice: [
                GuideStep(scene: .syncSwitch, title: "Synchronisierung einschalten",
                          text: "Öffne CardSafe auf deinem anderen Gerät und schalte in den Einstellungen die Synchronisierung ein."),
                GuideStep(scene: .sameAccount, title: "Derselbe Apple-Account", text: Self.accountText),
                GuideStep(scene: .password, title: "Bisheriges Passwort eingeben",
                          text: "Lass diese Seite geöffnet. Sobald deine Daten da sind, gibst du das Passwort von deinem anderen Gerät ein.")
            ]
            case .establishedDevice: [
                GuideStep(scene: .syncSwitch, title: "Synchronisierung einschalten",
                          text: "Deine Einträge wandern verschlüsselt über iCloud. Ohne dein Passwort kann sie niemand lesen.",
                          hasSyncToggle: true),
                GuideStep(scene: .sameAccount, title: "Derselbe Apple-Account", text: Self.accountText),
                GuideStep(scene: .password, title: "CardSafe dort öffnen",
                          text: "Installiere CardSafe auf dem anderen Gerät, wähle „Ich nutze CardSafe schon“ und gib dein Passwort von hier ein.")
            ]
        }
    }

    private static let accountText: LocalizedStringKey =
        "Beide Geräte müssen mit demselben Apple-Account angemeldet sein, und in den iCloud-Einstellungen muss „Passwörter & Schlüsselbund“ eingeschaltet sein."

    private var troubleshooting: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 14) {
                cause("person.crop.circle.badge.questionmark", "Auf einem der Geräte ist ein anderer Apple-Account angemeldet.")
                cause("key.icloud", "„Passwörter & Schlüsselbund“ ist in den iCloud-Einstellungen aus. Das gilt für beide Geräte.")
                cause("arrow.triangle.2.circlepath", "In CardSafe auf dem anderen Gerät ist die Synchronisierung aus.")
                cause("wifi.slash", "Eines der Geräte ist offline.")
            }
            .padding(.top, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text("Es kommt nichts an?")
                .font(.headline)
                .foregroundStyle(Color.primary)
        }
        .panel()
        .accessibilityIdentifier("guide.help")
    }

    private func cause(_ systemImage: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: systemImage)
                .foregroundStyle(.tint)
                .frame(width: 26)
            Text(text)
                .font(.subheadline)
        }
    }
}

private struct GuideStep {
    let scene: GuideScene
    let title: LocalizedStringKey
    let text: LocalizedStringKey
    var hasSyncToggle = false
}

private struct GuideStepCard: View {
    let number: Int
    let step: GuideStep
    let isDone: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GuideIllustration(scene: step.scene, isSwitchOn: isDone || !step.hasSyncToggle)
            HStack(spacing: 10) {
                Image(systemName: isDone ? "checkmark.circle.fill" : "\(number).circle.fill")
                    .font(.title2)
                    .foregroundStyle(isDone ? AnyShapeStyle(.green) : AnyShapeStyle(.tint))
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityLabel(isDone ? Text("Erledigt") : Text("Schritt \(number)"))
                Text(step.title)
                    .font(.headline)
            }
            Text(step.text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if step.hasSyncToggle {
                Divider()
                SyncToggle()
                    .accessibilityIdentifier("guide.sync")
            }
        }
        .panel()
    }
}

struct AddDeviceSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DeviceGuideView(perspective: .establishedDevice)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Schließen", systemImage: "xmark") {
                            dismiss()
                        }
                        .accessibilityIdentifier("guide.close")
                    }
                }
        }
    }
}
