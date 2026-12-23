import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var accessor: SettingsAccessor
    @EnvironmentObject private var vault: Vault
    @StateObject private var navigationModel: NavigationModel = NavigationModel()
    @State private var showDeleteConfirmation = false

    var body: some View {
        NavigationStack(path: $navigationModel.path) {
            List {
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
                } header: {
                    Label("Sicherheit", systemImage: "lock.fill")
                } footer: {
                    Text("Die App sperrt sich, wenn sie länger als eingestellt im Hintergrund war.")
                }
                Section {
                    Toggle("Synchronisierung für die ganze App", isOn: $accessor.globalSyncIndicator)
                        .accessibilityIdentifier("settings.sync")
                } header: {
                    Label("Synchronisation", systemImage: "network.badge.shield.half.filled")
                } footer: {
                    Text("Ist die Synchronisierung ausgeschaltet, werden deine Karten aus iCloud entfernt und bleiben nur auf diesem Gerät gespeichert.")
                }
                Section {
                    Button("Alle Daten löschen", role: .destructive) {
                        showDeleteConfirmation = true
                    }
                    .accessibilityIdentifier("settings.deleteAll")
                    .confirmationDialog("Alle Daten löschen?", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
                        Button("Alles löschen", role: .destructive, action: deleteEverything)
                    } message: {
                        Text("Alle Karten und das App-Passwort werden gelöscht. Ist die Synchronisierung eingeschaltet, gilt das für alle deine Geräte.")
                    }
                } footer: {
                    Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 24)
                }
            }
            .navigationDestination(for: SecuredDestination.self) { destination in
                switch destination {
                    case .setNewPassword:
                        SetNewPasswordView(navPath: $navigationModel.path)
                }
            }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen", systemImage: "xmark") {
                        dismiss.callAsFunction()
                    }
                    .accessibilityIdentifier("settings.close")
                }
            }
        }
    }

    private func deleteEverything() {
        Task {
            guard await DeviceAuthentication.confirm(reason: String(localized: "Bestätige, dass alle gespeicherten Karten gelöscht werden sollen")) else { return }
            dismiss()
            vault.wipe()
        }
    }
}
struct SetNewPasswordView: View {
    @Binding var navPath: NavigationPath
    @State private var changedPassword = false
    var body: some View {
        PasswordSetupView(passwordSet: $changedPassword, isSetUp: false)
            .onChange(of: changedPassword) { _, changed in
                if changed {
                    navPath.removeLast()
                }
            }
    }
}

#Preview {
    SettingsView()
}
