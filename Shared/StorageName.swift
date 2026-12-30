import Foundation

/// The service names of the app's keychain items. The system keeps the items of the development app and of the
/// App Store app apart by itself, but Keychain Access shows only this name.
/// The names of the App Store app must stay as they are: under others it would not find what it has stored.
struct StorageName {
    static let app = StorageName(bundleIdentifier: Bundle.main.bundleIdentifier)

    let base: String

    init(bundleIdentifier: String?) {
        let isDevelopment = bundleIdentifier?.split(separator: ".").contains("dev") ?? false
        base = isDevelopment ? "CardSafe Dev" : "CardSafe"
    }

    func callAsFunction(_ part: String) -> String {
        base + "." + part
    }
}
