import SwiftUI
import CryptoKit
import TipKit

@main
struct CardSafeApp: App {
    @StateObject private var navigationModel = NavigationModel()
    @StateObject private var settingsAccessor: SettingsAccessor
    @StateObject private var vault: Vault

    init() {
        let settingsAccessor = SettingsAccessor()
        #if DEBUG
        if ProcessInfo().arguments.contains("--reset") {
            try? ResetController(keychainAccessor: .init(), settingsAccessor: settingsAccessor).reset()
        }
        // UI tests on a real device or a Mac cannot answer Face ID or Touch ID.
        if ProcessInfo().arguments.contains("--no-biometrics") {
            settingsAccessor.biometricUnlockEnabled = false
        }
        #endif
        _settingsAccessor = StateObject(wrappedValue: settingsAccessor)
        _vault = StateObject(wrappedValue: Vault(
            syncEnabled: { settingsAccessor.globalSyncIndicator },
            adoptSync: { settingsAccessor.globalSyncIndicator = true },
            biometricsEnabled: { settingsAccessor.biometricUnlockEnabled }
        ))
    }

    var body: some Scene {
        WindowGroup {
            NavRoot()
                .environmentObject(navigationModel)
                .privacy()
                .locked(by: vault)
                .environmentObject(settingsAccessor)
                .environmentObject(vault)
        }
    }
}
