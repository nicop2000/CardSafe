import SwiftUI

/// What Bo has to report on the overview.
enum HomeStatus: Equatable {
    case newDevice(DeviceRecord)
    /// A device that came with a vault that was joined with this one here. No password was entered on it for this vault.
    case joinedDevice(DeviceRecord)
    /// A device that was confirmed here shows another public key than it did then.
    case changedDevice(DeviceRecord)
    /// The record of an excluded device is in the list again.
    case excludedDevice(DeviceRecord)
    /// A vault that another device set up on its own lies next to this one.
    case separateVault(Vault.SeparateVault)
    /// No unknown device has shown up. It says nothing more than that.
    case allQuiet

    /// A device nobody has confirmed comes first: it may be somebody else's.
    init(unacknowledged: [DeviceRecord], standing: (DeviceRecord) -> Vault.DeviceStanding, separateVaults: [Vault.SeparateVault] = []) {
        guard let device = unacknowledged.first else {
            self = separateVaults.first { !$0.isIgnored }.map(HomeStatus.separateVault) ?? .allQuiet
            return
        }
        self = switch standing(device) {
            case .excluded: .excludedDevice(device)
            case .keyChanged: .changedDevice(device)
            case .joined: .joinedDevice(device)
            case .new, .known: .newDevice(device)
        }
    }
}

struct HomeStatusSection: View {
    let status: HomeStatus
    let entryCount: Int
    let deviceCount: Int
    /// Opens the exclusion, at the given choice or, without one, at the question which it is.
    let onExclude: (DeviceRecord, ExclusionChoice?) -> Void
    let onJoin: (Vault.SeparateVault) -> Void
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
                    notice(
                        "home.newDevice", title: "Ein neues Gerät ist dabei",
                        text: Text("Auf „\(device.name)“ wurde dein Passwort eingegeben. Warst du das?"),
                        keep: "Ja, das war ich", exclude: "Kenne ich nicht", device: device, choice: .unknown)
                case .joinedDevice(let device):
                    notice(
                        "home.joinedDevice", title: "Ein Gerät aus dem anderen Hidden Pocket",
                        text: Text("„\(device.name)“ kam mit dem Hidden Pocket dazu, das du hier mit deinem zusammengeführt hast. Ob es deins ist, habe ich nicht geprüft. Solange du es nicht bestätigst, bekommt es von diesem Gerät keinen neuen Tresorschlüssel, wenn du einmal ein Gerät ausschließt. Kennst du es?"),
                        keep: "Ja, das ist meins", exclude: "Kenne ich nicht", device: device, choice: .unknown)
                case .changedDevice(let device):
                    notice(
                        "home.changedDevice", title: "Ein bekanntes Gerät hat sich verändert",
                        text: Text("„\(device.name)“ weist sich anders aus als bisher. Das ist harmlos, wenn du es aus einem Backup wiederhergestellt oder seine Daten auf ein neues Gerät übertragen hast. Sonst gibt sich vielleicht jemand als dieses Gerät aus und bekäme beim nächsten Ausschluss den neuen Tresorschlüssel. Warst du das?"),
                        keep: "Behalten", exclude: "Ausschließen", device: device, choice: .unknown)
                case .excludedDevice(let device):
                    // It cannot be confirmed: whoever holds it could have put the record back.
                    notice(
                        "home.excludedDevice", title: "Ein ausgeschlossenes Gerät ist wieder da",
                        text: Text("„\(device.name)“ wurde ausgeschlossen und steht jetzt wieder in der Liste. Vielleicht hat es sich nur verspätet gemeldet, vielleicht hat jemand den Eintrag zurückgelegt. Einen neuen Tresorschlüssel bekommt es von diesem Gerät nicht."),
                        keep: nil, exclude: "Wieder ausschließen", device: device, choice: nil)
                case .separateVault(let separate):
                    VStack(alignment: .leading, spacing: 14) {
                        row(.worried, title: "Hier liegt ein zweites Hidden Pocket",
                            text: Text("Neben deinem Hidden Pocket liegt im selben Schlüsselbund ein zweites, das dieses Gerät nicht lesen kann. Stammt es von einem deiner Geräte, kannst du beide zusammenführen. Gelöscht oder verändert ist nichts."))
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("home.separateVault")
                        Button {
                            onJoin(separate)
                        } label: {
                            Text("Was bedeutet das?")
                                .foregroundStyle(Color.onAccentInk)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.accentInk)
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("home.separateVault.open")
                    }
                    .padding(.vertical, 4)
            }
        }
        .selectionDisabled()
    }

    private func notice(
        _ identifier: String, title: LocalizedStringKey, text: Text, keep: LocalizedStringKey?, exclude: LocalizedStringKey,
        device: DeviceRecord, choice: ExclusionChoice?) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            row(.worried, title: title, text: text)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(identifier)
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                if let keep {
                    Button {
                        withAnimation {
                            vault.acknowledge(device)
                        }
                    } label: {
                        Text(keep)
                            .foregroundStyle(Color.onAccentInk)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.accentInk)
                    .accessibilityIdentifier("home.acknowledge")
                }
                Button {
                    onExclude(device, choice)
                } label: {
                    Text(exclude).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .accessibilityIdentifier("home.unknownDevice")
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(.vertical, 4)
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
