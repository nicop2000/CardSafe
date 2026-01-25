import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var accessor: SettingsAccessor
    @StateObject private var navigationModel: NavigationModel = NavigationModel()
    let keychainAccessor = KeychainAccessor()
    var body: some View {
        NavigationStack(path: $navigationModel.path) {
            List {
                Section {
                    Toggle("Synchronisierung für die ganze App", isOn: $accessor.globalSyncIndicator)
                } header: {
                    Label("Synchronisation", systemImage: "network.badge.shield.half.filled")
                }
                Section {
                    SecuredNavigationLink(path: $navigationModel.path, label: "Passwort ändern", destination: .setNewPassword)
                } header: {
                    Label("App-Passwort", systemImage: "lock.fill")
                }
                Button("Test") {
                    navigationModel.path.append(SecuredDestination.setNewPassword)
                }
            }
            .navigationDestination(for: SecuredDestination.self) { destination in
                switch destination {
                    case .setNewPassword:
                        SetNewPasswordView(navPath: $navigationModel.path)
                }
            }
            .navigationTitle("Einstellungen")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen", systemImage: "xmark") {
                        dismiss.callAsFunction()
                    }
                }
            }
        }
    }
}
struct SetNewPasswordView: View {
    @Binding var navPath: NavigationPath
    @State private var changedPassword = false
    var body: some View {
        PasswordSetupView(passwordSet: $changedPassword)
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
