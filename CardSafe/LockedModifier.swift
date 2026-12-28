import SwiftUI

/// Decides which screen stands between the user and the entries.
struct LockedModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var settingsAccessor: SettingsAccessor
    @ObservedObject var vault: Vault
    @State private var stage: AppStage
    @State private var faceIdFailed = false
    @State private var wasOpened = false
    @State private var leftActiveAt: ContinuousClock.Instant?
    @State private var awayLock = AwayLock()

    init(vault: Vault) {
        self.vault = vault
        _stage = State(initialValue: AppStage(launchingInto: vault.state))
    }

    private var screen: AppScreen { AppScreen(state: vault.state, stage: stage, sheet: vault.recoverySheet) }

    func body(content: Content) -> some View {
        ZStack {
            GuardianBackdrop()
            switch screen {
                case .setup(let step):
                    SetupView(step: Binding(get: { step }, set: { stage = .setup($0) }))
                        .transition(.opacity)
                case .vaultFound:
                    VaultFoundView { stage = .lockScreen }
                        .transition(.opacity)
                case .setupFinished:
                    SetupFinishedView { stage = .open }
                        .transition(.opacity)
                case .recoverySheet:
                    RecoverySheetOffer { stage = .open }
                        .transition(.opacity)
                case .lock:
                    LockScreen(wasOpened: wasOpened, authenticate: authenticate)
                        .transition(.opacity)
                case .content:
                    // Fading the entries out would leave them readable for a moment after locking.
                    content
                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
        }
        .animation(.smooth(duration: 0.35), value: screen)
        .onChange(of: vault.state) { old, new in
            stage = stage.following(from: old, to: new)
            if new == .unlocked || new == .setupRequired {
                faceIdFailed = false
                wasOpened = false
            }
        }
        .task(id: vault.state) {
            guard vault.state == .unlocked, stage == .lockScreen else { return }
            try? await Task.sleep(for: .seconds(0.35))
            guard !Task.isCancelled else { return }
            stage = .open
        }
        .task(id: scenePhase) {
            while scenePhase == .active, !Task.isCancelled {
                await lookForNews()
            }
        }
        .onChange(of: settingsAccessor.globalSyncIndicator) {
            guard vault.state == .unlocked else { return }
            vault.applySyncSetting()
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            if newPhase != .background {
                vault.catchUpWithLaunch()
            }
            if newPhase == .active {
                let wasAwayTooLong = leftActiveAt.map { ContinuousClock.now - $0 >= settingsAccessor.autoLockDelay.duration } ?? false
                leftActiveAt = nil
                awayLock.cancel()
                vault.refreshLockout()
                if wasAwayTooLong {
                    vault.lock()
                }
                wasOpened = vault.state == .locked
                if vault.state == .locked && vault.canUnlockWithBiometrics && !faceIdFailed {
                    authenticate()
                }
            } else if newPhase == .background {
                leftActiveAt = leftActiveAt ?? .now
                lockOnceAwayTooLong()
            } else if oldPhase == .active, !DeviceAuthentication.isPrompting {
                // An authentication prompt of the app's own makes it inactive too; that is not time away.
                leftActiveAt = .now
                lockOnceAwayTooLong()
            }
        }
    }

    private func lockOnceAwayTooLong() {
        guard let leftActiveAt else { return }
        awayLock.start(at: leftActiveAt + settingsAccessor.autoLockDelay.duration) { vault.lock() }
    }

    /// iCloud delivers without telling: a vault during setup, later exclusions, new keys and new devices.
    private func lookForNews() async {
        if vault.state == .setupRequired {
            vault.checkForExistingVault()
            try? await Task.sleep(for: .seconds(3))
        } else {
            vault.checkAccess()
            vault.refreshDevices()
            try? await Task.sleep(for: .seconds(5))
        }
    }

    private func authenticate() {
        Task {
            if await !vault.unlockWithBiometrics(reason: String(localized: "Entsperre deine Karten")) {
                faceIdFailed = true
            }
        }
    }
}

extension View {
    func locked(by vault: Vault) -> some View {
        modifier(LockedModifier(vault: vault))
    }
}
