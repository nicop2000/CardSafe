import SwiftUI
import CryptoKit
import TipKit

@main
struct CardSafeApp: App {
    @StateObject private var navigationModel = NavigationModel()
    @StateObject private var settingsAccessor: SettingsAccessor
    @StateObject private var vault: Vault
    #if os(macOS)
    @NSApplicationDelegateAdaptor private var appDelegate: MacAppDelegate
    #else
    private let privacyCurtain = PrivacyCurtain()
    #endif

    init() {
        #if DEBUG
        let scratch = ScratchStorage.launched
        let settingsAccessor = SettingsAccessor(defaults: scratch?.defaults ?? .standard)
        #else
        let settingsAccessor = SettingsAccessor()
        #endif
        #if DEBUG
        // UI tests on a real device or a Mac cannot answer Face ID or Touch ID.
        if ProcessInfo().arguments.contains("--no-biometrics") {
            settingsAccessor.biometricUnlockEnabled = false
        }
        #endif
        _settingsAccessor = StateObject(wrappedValue: settingsAccessor)
        #if DEBUG
        let storage = scratch?.keychain ?? KeychainAccessor()
        let defaults = scratch?.defaults ?? .standard
        #else
        let storage = KeychainAccessor()
        let defaults = UserDefaults.standard
        #endif
        #if DEBUG
        // Stands for a device that got the vault through iCloud and was not shown its secret yet.
        if ProcessInfo().arguments.contains("--device-lacks-secret") {
            storage.secret.delete()
        }
        #endif
        #if DEBUG
        // Lets a UI test reach the entries without copying 24 words off the screen every time.
        let assumesRecoverySheet = ProcessInfo().arguments.contains("--recovery-sheet-kept")
        #else
        let assumesRecoverySheet = false
        #endif
        #if DEBUG
        // A simulator cannot pair a watch, so a UI test gets one that lives in this process.
        let testWatch = ProcessInfo().arguments.contains(LoopbackWatch.launchArgument) ? LoopbackWatch() : nil
        #else
        let testWatch: WatchLink? = nil
        #endif
        #if os(macOS)
        // Only an iPhone pairs a watch.
        let watchLink: WatchLink? = testWatch
        #else
        let watchLink: WatchLink? = testWatch ?? WatchSessionLink()
        #endif
        let vault = Vault(
            storage: storage,
            syncEnabled: { settingsAccessor.globalSyncIndicator },
            adoptSync: { settingsAccessor.globalSyncIndicator = true },
            biometricsEnabled: { settingsAccessor.biometricUnlockEnabled },
            defaults: defaults,
            assumesRecoverySheet: assumesRecoverySheet,
            watch: watchLink.map { WatchShare(link: $0) }
        )
        #if DEBUG
        if ProcessInfo().arguments.contains("--reset") {
            settingsAccessor.reset()
            vault.wipe()
        }
        #endif
        #if DEBUG && os(iOS)
        // A UI test waits for every animation to end before its next step.
        if ProcessInfo().arguments.contains("--no-animations") {
            UIView.setAnimationsEnabled(false)
        }
        #endif
        #if DEBUG
        // Spares a UI test that is not about the setup the way through it.
        if let argument = ProcessInfo().arguments.firstIndex(of: "--vault-open"), ProcessInfo().arguments.count > argument + 1 {
            vault.createPasswordAtLaunch(ProcessInfo().arguments[argument + 1])
        }
        #endif
        #if DEBUG
        // Spares a UI test the wait before the app locks behind its back.
        if ProcessInfo().arguments.contains("--locks-at-once") {
            settingsAccessor.autoLockDelay = .immediately
        }
        #endif
        _vault = StateObject(wrappedValue: vault)
    }

    var body: some Scene {
        #if os(macOS)
        // One window: a vault has one lock, and closing the window quits the app and drops the key.
        Window(Bundle.appTitle, id: "main") {
            root
                .frame(minWidth: 640, minHeight: 480)
        }
        .defaultSize(width: 900, height: 680)
        .commands { VaultMenuCommands() }
        #else
        WindowGroup {
            root
        }
        #endif
    }

    private var root: some View {
        NavRoot()
            .environmentObject(navigationModel)
            .locked(by: vault)
            #if DEBUG
            .task(id: vault.state) { await OtherDeviceScenario.launched?.play(against: vault) }
            #endif
            .environmentObject(settingsAccessor)
            .environmentObject(vault)
    }
}
