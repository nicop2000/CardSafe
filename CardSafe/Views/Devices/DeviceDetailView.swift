import SwiftUI

extension DeviceKind {
    var systemImage: String {
        switch self {
            case .phone: "iphone"
            case .tablet: "ipad"
            case .mac: "laptopcomputer"
            case .other: "display"
        }
    }
}

extension DeviceRecord {
    /// The time is only written about once an hour, so anything more precise would be made up.
    var activity: String {
        lastSeenAt.timeIntervalSinceNow > -2 * 3600
            ? String(localized: "Vor Kurzem aktiv")
            : String(localized: "Zuletzt aktiv \(lastSeenAt.formatted(.relative(presentation: .named)))")
    }
}

struct DeviceRow: View {
    let device: DeviceRecord
    let isThisDevice: Bool
    /// The device was excluded and its record is in the list all the same.
    let isExcluded: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: device.kind.systemImage)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(.body.weight(.medium))
                if isExcluded {
                    Text("Ausgeschlossen, aber wieder in der Liste")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                } else {
                    Text(isThisDevice ? String(localized: "Dieses Gerät") : device.activity)
                        .font(.subheadline)
                        .foregroundStyle(isThisDevice ? AnyShapeStyle(Color.accentInk) : AnyShapeStyle(.secondary))
                }
            }
        }
    }
}

struct DeviceDetailView: View {
    let device: DeviceRecord
    let isThisDevice: Bool
    let onChange: () -> Void

    @EnvironmentObject private var settingsAccessor: SettingsAccessor
    @EnvironmentObject private var vault: Vault
    @State private var name: String
    @State private var isExcluding = false

    init(device: DeviceRecord, isThisDevice: Bool, onChange: @escaping () -> Void) {
        self.device = device
        self.isThisDevice = isThisDevice
        self.onChange = onChange
        _name = State(initialValue: device.name)
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Image(systemName: device.kind.systemImage)
                        .font(.system(size: 56))
                        .foregroundStyle(.tint)
                    Text(device.name)
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                    if isThisDevice {
                        Text("Dieses Gerät")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.tint.opacity(0.16), in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            if isThisDevice {
                Section {
                    TextField("Name des Geräts", text: $name)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .onSubmit(rename)
                        .accessibilityIdentifier("device.name")
                } header: {
                    Text("Name")
                } footer: {
                    Text("So erscheint dieses Gerät auch auf deinen anderen Geräten.")
                }
            }
            Section {
                LabeledContent("Hinzugefügt", value: device.addedAt.formatted(date: .long, time: .shortened))
                if !isThisDevice {
                    LabeledContent("Aktivität", value: device.activity)
                }
            }
            if !isThisDevice {
                // The exclusion travels through iCloud like everything else. Without sync it would never arrive.
                if settingsAccessor.globalSyncIndicator {
                    Section {
                        Button("Gerät ausschließen", role: .destructive) {
                            isExcluding = true
                        }
                        .accessibilityIdentifier("device.exclude")
                    } footer: {
                        Text("Für ein Gerät, das du nicht mehr benutzt oder nicht kennst.")
                    }
                } else {
                    Section {
                        Text("Um dieses Gerät auszuschließen, schalte zuerst die Synchronisierung ein. Sonst kommt der Ausschluss dort nie an.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("device.syncNeeded")
                    }
                }
            }
        }
        .navigationTitle(isThisDevice ? "" : "Gerät")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear(perform: rename)
        .sheet(isPresented: $isExcluding, onDismiss: onChange) {
            ExcludeDeviceView(device: device)
        }
    }

    private func rename() {
        guard isThisDevice, name != device.name else { return }
        vault.renameThisDevice(name)
        onChange()
    }
}
