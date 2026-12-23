import Foundation

class ResetController: ObservableObject {
    let keychainAccessor: KeychainAccessor
    let settingsAccessor: SettingsAccessor

    init(keychainAccessor: KeychainAccessor, settingsAccessor: SettingsAccessor) {
        self.keychainAccessor = keychainAccessor
        self.settingsAccessor = settingsAccessor
    }

    func reset() throws {
        try? keychainAccessor.resetEverything()
        settingsAccessor.reset()

    }
}
