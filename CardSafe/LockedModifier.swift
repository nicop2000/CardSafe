import SwiftUI

/// Decides which screen stands between the user and the entries.
struct LockedModifier: ViewModifier {
    #if os(macOS)
    @StateObject private var presence = MacPresence()
    private var scenePhase: ScenePhase { presence.phase }
    /// The lock screen of the Mac waits for a finger without a dialog.
    private static let promptsOnReturn = false
    #else
    @Environment(\.scenePhase) private var scenePhase
    private static let promptsOnReturn = true
    #endif
    @EnvironmentObject private var settingsAccessor: SettingsAccessor
    @ObservedObject var vault: Vault
    @State private var stage: AppStage
    /// The vault's state that `stage` was last brought in line with.
    @State private var stagedState: Vault.State
    @State private var faceIdFailed = false
    @State private var wasOpened = false
    @State private var replacesPassword = false
    @State private var leftActiveAt: ContinuousClock.Instant?
    @State private var isInactiveForPrompt = false
    @State private var awayLock = AwayLock()
    @State private var beneath = ScreenBeneathLock()

    init(vault: Vault) {
        self.vault = vault
        _stage = State(initialValue: AppStage(launchingInto: vault.state))
        _stagedState = State(initialValue: vault.state)
    }

    /// The stage as the vault's state of this moment makes it. The stored one follows a change of that state
    /// only after the screen was drawn once, and a screen made of the new state and the old stage would be
    /// a third one that takes away what is to stay beneath the lock screen.
    private var currentStage: AppStage {
        stagedState == vault.state ? stage : stage.following(from: stagedState, to: vault.state)
    }

    /// A stage that is chosen is chosen for the vault's state of this moment.
    private func show(_ chosen: AppStage) {
        stage = chosen
        stagedState = vault.state
    }

    private var screen: AppScreen { AppScreen(state: vault.state, stage: currentStage, sheet: vault.recoverySheet) }

    func body(content: Content) -> some View {
        let mounted = beneath.mounted(for: screen)
        return ZStack {
            GuardianBackdrop()
            Group {
                switch mounted {
                    case .setup(let step):
                        SetupView(step: Binding(get: { step }, set: { show(.setup($0)) }))
                            .transition(.opacity)
                    case .vaultFound:
                        VaultFoundView { show(.lockScreen) }
                            .transition(.opacity)
                    case .setupFinished:
                        SetupFinishedView {
                            show(.open)
                            beneath.leaveClosingPage()
                        }
                        .transition(.opacity)
                    case .recoverySheet:
                        RecoverySheetOffer {
                            show(.open)
                            beneath.leaveClosingPage()
                        }
                        .transition(.opacity)
                    case .content:
                        // Fading the entries out would leave them readable for a moment once they are given up.
                        content
                            .transition(.asymmetric(insertion: .opacity, removal: .identity))
                    case .lock, nil:
                        EmptyView()
                }
            }
            .id(beneath.generation)
        }
        .animation(.smooth(duration: 0.35), value: mounted)
        .background {
            LockWindow(isLocked: screen == .lock) {
                LockScreen(wasOpened: wasOpened, replacesPassword: $replacesPassword,
                           isAttended: scenePhase == .active, authenticate: authenticate)
                    .environmentObject(vault)
                    .environmentObject(settingsAccessor)
            }
        }
        .onChange(of: screen, initial: true) {
            followScreen()
        }
        .onChange(of: lockKeepsPlace) {
            followScreen()
        }
        .onChange(of: vault.state) { _, new in
            show(currentStage)
            followScreen()
            replacesPassword = false
            if new == .unlocked || new == .setupRequired {
                faceIdFailed = false
                wasOpened = false
            }
        }
        .task(id: vault.state) {
            guard vault.state == .unlocked, currentStage == .lockScreen else { return }
            try? await Task.sleep(for: .seconds(0.35))
            guard !Task.isCancelled else { return }
            show(.open)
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
                // Nobody has come back who is to be let in: they were here, answering a prompt of the app.
                let wasPrompted = isInactiveForPrompt
                isInactiveForPrompt = false
                awayLock.cancel()
                vault.refreshLockout()
                if wasAwayTooLong {
                    vault.lock()
                }
                wasOpened = vault.state == .locked
                if Self.promptsOnReturn && vault.state == .locked && vault.canUnlockWithBiometrics && !faceIdFailed && !replacesPassword && !wasPrompted {
                    authenticate()
                }
            } else if newPhase == .background {
                isInactiveForPrompt = false
                leftActiveAt = leftActiveAt ?? .now
                lockOnceAwayTooLong()
            } else if oldPhase == .active {
                // An authentication prompt of the app's own makes it inactive too; that is not time away.
                isInactiveForPrompt = DeviceAuthentication.isPrompting
                guard !isInactiveForPrompt else { return }
                leftActiveAt = .now
                lockOnceAwayTooLong()
            }
        }
    }

    private var lockKeepsPlace: Bool {
        ScreenBeneathLock.lockKeepsPlace(state: vault.state, reason: LockReason(vault: vault))
    }

    private func followScreen() {
        beneath.follow(screen, lockKeepsPlace: lockKeepsPlace, openKey: vault.openKeyID)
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
            // Without this the app would take a face that is recognised late for a return from away,
            // and lock again what the face has just opened.
            let opened = await DeviceAuthentication.prompting {
                await vault.unlockWithBiometrics(reason: String(localized: "Entsperre deine Karten"))
            }
            if !opened {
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
