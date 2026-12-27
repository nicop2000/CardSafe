#if DEBUG
import Foundation

/// Lets a UI test see what another device does. A second vault with its own defaults works on the
/// same keychain items, so everything it does is what a real second device would do.
/// The two also share the vault's secret, as devices do once one has scanned the other's code.
/// The launch argument is followed by the password the other device uses.
enum OtherDeviceScenario {
    /// Another device sets up the vault while this one is still in its setup.
    case createsVault(password: String)
    /// Another device opens the vault after this one has.
    case joins(password: String)
    /// Another device opens the vault and excludes this one.
    case excludesThisDevice(password: String)
    /// Another device deletes the vault this one has open and sets up a new one.
    case replacesVault(password: String)

    static let launched = OtherDeviceScenario(arguments: ProcessInfo().arguments)

    init?(arguments: [String]) {
        func password(after flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        if let password = password(after: "--other-device-creates-vault") {
            self = .createsVault(password: password)
        } else if let password = password(after: "--other-device-joins") {
            self = .joins(password: password)
        } else if let password = password(after: "--other-device-excludes-this") {
            self = .excludesThisDevice(password: password)
        } else if let password = password(after: "--other-device-replaces-vault") {
            self = .replacesVault(password: password)
        } else {
            return nil
        }
    }

    @MainActor private static var hasPlayed = false

    @MainActor
    func play(against vault: Vault) async {
        guard !Self.hasPlayed else { return }
        switch self {
            case .createsVault(let password):
                guard vault.state == .setupRequired else { return }
                Self.hasPlayed = true
                try? await Task.sleep(for: .seconds(6))
                _ = await Self.makeOtherVault().createPassword(password)
            case .joins(let password):
                guard vault.state == .unlocked else { return }
                Self.hasPlayed = true
                _ = await Self.makeOtherVault().unlock(password: password)
            case .excludesThisDevice(let password):
                guard vault.state == .unlocked else { return }
                Self.hasPlayed = true
                let other = Self.makeOtherVault()
                _ = await other.unlock(password: password)
                _ = await other.exclude(deviceID: vault.thisDeviceID, .noLongerUsed)
            case .replacesVault(let password):
                guard vault.state == .unlocked else { return }
                Self.hasPlayed = true
                try? await Task.sleep(for: .seconds(6))
                let other = Self.makeOtherVault()
                other.wipe()
                _ = await other.createPassword(password)
        }
    }

    @MainActor
    private static func makeOtherVault() -> Vault {
        let suite = "OtherDeviceScenario"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return Vault(syncEnabled: { false }, biometricsEnabled: { false }, defaults: defaults,
                     device: { DeviceDescription(name: "iPad von Kim", kind: .tablet) })
    }
}
#endif
