import SwiftUI

enum DeviceDestination: Hashable {
    case detail(DeviceRecord)
    case guide
}

struct DevicesSection: View {
    let devices: [DeviceRecord]
    @EnvironmentObject private var settingsAccessor: SettingsAccessor
    @EnvironmentObject private var vault: Vault

    var body: some View {
        Section {
            ForEach(devices) { device in
                NavigationLink(value: DeviceDestination.detail(device)) {
                    DeviceRow(device: device, isThisDevice: device.id == vault.thisDeviceID,
                              isExcluded: vault.standing(of: device) == .excluded)
                }
                .accessibilityIdentifier(device.id == vault.thisDeviceID ? "devices.this" : "devices.other")
            }
            NavigationLink(value: DeviceDestination.guide) {
                Label("Weiteres Gerät hinzufügen", systemImage: "plus.circle.fill")
                    .foregroundStyle(Color.accentInk)
            }
            .accessibilityIdentifier("devices.add")
        } header: {
            Label("Geräte", systemImage: "macbook.and.iphone")
        } footer: {
            if settingsAccessor.globalSyncIndicator {
                Text("Die Liste zeigt die Geräte, auf denen das App-Passwort eingegeben wurde.")
            } else if devices.count > 1 {
                Text("Die Synchronisierung ist aus. Die Liste wird deshalb nicht mehr aktualisiert.")
            } else {
                Text("Die Synchronisierung ist aus. Deshalb steht hier nur dieses Gerät.")
            }
        }
    }
}
