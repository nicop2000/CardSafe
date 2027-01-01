import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var accessor: SettingsAccessor
    @EnvironmentObject private var vault: Vault
    @StateObject private var navigationModel: NavigationModel = NavigationModel()
    @State private var showDeleteConfirmation = false
    @State private var devices: [DeviceRecord] = []
    @State private var showsRecoverySheet = false

    var body: some View {
        NavigationStack(path: $navigationModel.path) {
            GroupedList {
                Section {
                    Picker("Automatisch sperren", selection: $accessor.autoLockDelay) {
                        ForEach(AutoLockDelay.allCases) { delay in
                            Text(delay.display).tag(delay)
                        }
                    }
                    .accessibilityIdentifier("settings.autoLock")
                    if Vault.deviceHasBiometrics {
                        Toggle("Mit Face ID oder Touch ID entsperren", isOn: $accessor.biometricUnlockEnabled)
                            .accessibilityIdentifier("settings.biometrics")
                            .onChange(of: accessor.biometricUnlockEnabled) {
                                vault.applyBiometricSetting()
                            }
                    }
                    SecuredNavigationLink(path: $navigationModel.path, label: "Passwort ändern", destination: .setNewPassword)
                    Button("Wiederherstellungsbogen") {
                        Task {
                            showsRecoverySheet = await vault.secretAfterConfirmation() != nil
                        }
                    }
                    .accessibilityIdentifier("settings.recoverySheet")
                    .sheet(isPresented: $showsRecoverySheet) {
                        RecoverySheetView()
                    }
                } header: {
                    Label("Sicherheit", systemImage: "lock.fill")
                } footer: {
                    Text("Die App sperrt sich, wenn sie länger als eingestellt im Hintergrund war.")
                }
                DevicesSection(devices: devices)
                WatchSection()
                Section {
                    Toggle("Synchronisierung für die ganze App", isOn: $accessor.globalSyncIndicator)
                        .accessibilityIdentifier("settings.sync")
                } header: {
                    Label("Synchronisation", systemImage: "network.badge.shield.half.filled")
                } footer: {
                    Text("Ist die Synchronisierung ausgeschaltet, werden deine Karten aus iCloud entfernt und bleiben nur auf diesem Gerät gespeichert.")
                }
                Section {
                    Link("Sicherheitslücke melden", destination: URL(string: "https://github.com/nicop2000/CardSafe/security/policy")!)
                        .foregroundStyle(Color.accentInk)
                        .accessibilityIdentifier("settings.reportVulnerability")
                } footer: {
                    Text("Öffnet die Sicherheitsrichtlinie auf GitHub. Dort steht, wie eine Lücke vertraulich gemeldet wird.")
                }
                Section {
                    Button("Alle Daten löschen", role: .destructive) {
                        showDeleteConfirmation = true
                    }
                    .accessibilityIdentifier("settings.deleteAll")
                    .confirmationDialog("Alle Daten löschen?", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
                        Button("Alles löschen", role: .destructive, action: deleteEverything)
                    } message: {
                        if vault.separateVaults.isEmpty {
                            Text("Alle Karten und das App-Passwort werden gelöscht. Ist die Synchronisierung eingeschaltet, gilt das für alle deine Geräte.")
                        } else {
                            Text("Alle Karten und das App-Passwort werden gelöscht. Ist die Synchronisierung eingeschaltet, gilt das für alle deine Geräte. Hier liegt außerdem ein zweites CardSafe von einem anderen Gerät. Es wird mit all seinen Einträgen ebenfalls gelöscht.")
                        }
                    }
                } footer: {
                    VStack(spacing: 8) {
                        Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                        Text("Visa, Mastercard, American Express und Discover sind Marken ihrer jeweiligen Inhaber. Diese App ist mit ihnen nicht verbunden.")
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 24)
                }
            }
            .navigationDestination(for: SecuredDestination.self) { destination in
                switch destination {
                    case .setNewPassword:
                        PasswordSetupView(purpose: .change) {
                            navigationModel.path.removeLast()
                        }
                }
            }
            .navigationDestination(for: DeviceDestination.self) { destination in
                switch destination {
                    case .detail(let device):
                        DeviceDetailView(device: devices.first { $0.id == device.id } ?? device,
                                         isThisDevice: device.id == vault.thisDeviceID) {
                            leaveDetailIfGone(device)
                        }
                    case .guide:
                        DeviceGuideView(perspective: .establishedDevice)
                }
            }
            .task {
                while !Task.isCancelled {
                    devices = vault.devices()
                    try? await Task.sleep(for: .seconds(5))
                }
            }
            .navigationTitle("Einstellungen")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen", systemImage: "xmark") {
                        dismiss.callAsFunction()
                    }
                    .accessibilityIdentifier("settings.close")
                }
            }
        }
        .sheetSize()
    }

    private func leaveDetailIfGone(_ device: DeviceRecord) {
        devices = vault.devices()
        if !devices.contains(where: { $0.id == device.id }), !navigationModel.path.isEmpty {
            navigationModel.path.removeLast()
        }
    }

    private func deleteEverything() {
        Task {
            guard await DeviceAuthentication.confirm(reason: String(localized: "Bestätige, dass alle gespeicherten Karten gelöscht werden sollen"), for: vault) else { return }
            dismiss()
            vault.wipe()
        }
    }
}
#Preview {
    SettingsView()
}
