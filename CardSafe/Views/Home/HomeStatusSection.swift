import SwiftUI

/// What Bo has to report on the overview.
enum HomeStatus: Equatable {
    case newDevice(DeviceRecord)
    /// No unknown device has shown up. It says nothing more than that.
    case allQuiet

    init(unacknowledged: [DeviceRecord]) {
        self = unacknowledged.first.map(HomeStatus.newDevice) ?? .allQuiet
    }
}

struct HomeStatusSection: View {
    let status: HomeStatus
    let entryCount: Int
    let deviceCount: Int
    let onUnknownDevice: (DeviceRecord) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var vault: Vault

    var body: some View {
        Section {
            switch status {
                case .allQuiet:
                    row(.watching, title: "Alles ruhig", text: Text("\(Text("\(entryCount) Einträge")) · \(Text("\(deviceCount) Geräte"))"))
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("home.status")
                case .newDevice(let device):
                    VStack(alignment: .leading, spacing: 14) {
                        row(.worried, title: "Ein neues Gerät ist dabei",
                            text: Text("Auf „\(device.name)“ wurde dein Passwort eingegeben. Warst du das?"))
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("home.newDevice")
                        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                        layout {
                            Button {
                                withAnimation {
                                    vault.acknowledge(device)
                                }
                            } label: {
                                Text("Ja, das war ich")
                                    .foregroundStyle(Color.onAccentInk)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.accentInk)
                            .accessibilityIdentifier("home.acknowledge")
                            Button {
                                onUnknownDevice(device)
                            } label: {
                                Text("Kenne ich nicht").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(.red)
                            .accessibilityIdentifier("home.unknownDevice")
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    .padding(.vertical, 4)
            }
        }
        .selectionDisabled()
    }

    private func row(_ mood: GuardianMood, title: LocalizedStringKey, text: Text) -> some View {
        HStack(spacing: 14) {
            GuardianView(mood: mood, size: 64)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                text
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Stays until the recovery sheet is recorded as kept: without it, losing every device loses the entries.
struct RecoverySheetHint: View {
    /// A sheet was kept, but the secret it shows has been replaced.
    let isOutdated: Bool
    let onOpen: () -> Void
    private static let missing: LocalizedStringKey = "Dein Wiederherstellungsbogen fehlt noch. Ohne ihn und ohne ein anderes Gerät kommst du auf einem neuen Gerät nicht an deine Einträge."
    private static let outdated: LocalizedStringKey = "Dein Tresorschlüssel wurde ersetzt, als ein Gerät ausgeschlossen wurde. Dein bisheriger Wiederherstellungsbogen gilt nicht mehr. Sichere den neuen: Ohne ihn und ohne ein anderes Gerät kommst du auf einem neuen Gerät nicht an deine Einträge."

    var body: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title3)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text(isOutdated ? Self.outdated : Self.missing)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(isOutdated ? "home.recoverySheet.outdated" : "home.recoverySheet.missing")
                    Button("Bogen sichern", action: onOpen)
                        .tint(.accentInk)
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("home.recoverySheet")
                }
            }
            .buttonStyle(.borderless)
        }
        .selectionDisabled()
    }
}

struct AddDeviceHint: View {
    let onOpen: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "macbook.and.iphone")
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Ich passe auch auf deinen anderen Geräten auf.")
                        .font(.subheadline)
                    Button("Zeig mir, wie", action: onOpen)
                        .tint(.accentInk)
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("home.addDevice")
                }
                Spacer(minLength: 0)
                Button("Hinweis ausblenden", systemImage: "xmark", action: onDismiss)
                    .labelStyle(.iconOnly)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("home.dismissHint")
            }
            .buttonStyle(.borderless)
        }
        .selectionDisabled()
    }
}

struct EmptyHomeSection: View {
    let showsGuardian: Bool
    let onAddCard: () -> Void
    let onAddNote: () -> Void

    var body: some View {
        Section {
            VStack(spacing: 16) {
                if showsGuardian {
                    GuardianSpeech(mood: .watching, size: 130, line: "Hier gibt es noch nichts zu bewachen.")
                }
                Text("Leg deine erste Karte oder Notiz an. Sie wird verschlüsselt gespeichert.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                VStack(spacing: 10) {
                    MainActionButton(title: "Karte hinzufügen", systemImage: "creditcard", action: onAddCard)
                    .accessibilityIdentifier("list.addFirst")
                    Button("Notiz hinzufügen", action: onAddNote)
                        .buttonStyle(.borderless)
                        .fontWeight(.medium)
                        .tint(.accentInk)
                    .accessibilityIdentifier("list.addFirstNote")
                }
                .frame(maxWidth: 320)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .listRowBackground(Color.clear)
        }
        .selectionDisabled()
    }
}
