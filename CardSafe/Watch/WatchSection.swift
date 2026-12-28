import SwiftUI

/// The watch's part of the settings. It is left out on a device that cannot pair a watch.
struct WatchSection: View {
    @EnvironmentObject private var vault: Vault

    var body: some View {
        if let watch = vault.watch, watch.isSupported {
            WatchSwitch(watch: watch)
        }
    }
}

private struct WatchSwitch: View {
    @ObservedObject var watch: WatchShare
    @State private var showsGuide = false
    @State private var asksToSwitchOff = false

    var body: some View {
        Section {
            // Switching on leads through the explanation and the password, so the switch does not move by itself.
            Toggle("Einträge auf der Watch zeigen", isOn: Binding(get: { watch.isOn }, set: { wantsOn in
                if wantsOn {
                    showsGuide = true
                } else {
                    asksToSwitchOff = true
                }
            }))
            .accessibilityIdentifier("settings.watch")
            .sheet(isPresented: $showsGuide) {
                WatchGuideView(watch: watch)
            }
            .confirmationDialog("Apple Watch ausschalten?", isPresented: $asksToSwitchOff, titleVisibility: .visible) {
                Button("Ausschalten", role: .destructive) {
                    watch.switchOff()
                }
                .accessibilityIdentifier("settings.watch.switchOff")
            } message: {
                Text("Das iPhone löscht alle Kopien für die Watch und merkt sich nicht, welche Einträge freigegeben waren. Die Watch zeigt danach nichts mehr.")
            }
            if watch.isOn {
                Button("So funktioniert die Watch") {
                    showsGuide = true
                }
                .accessibilityIdentifier("settings.watch.guide")
            }
        } header: {
            Label("Apple Watch", systemImage: "applewatch")
        } footer: {
            if watch.isOn {
                Text("Die Watch zeigt nur Einträge, bei denen „Auf der Watch zeigen“ eingeschaltet ist. Das stellst du in der Detailansicht einer Karte oder Notiz ein.")
            } else if watch.watchKeyChanged {
                Text("CardSafe wurde auf der Watch neu installiert oder die Watch hat ihren Code verloren. Deshalb ist sie hier ausgeschaltet, und alle Freigaben sind gelöscht. Schalte sie wieder ein, wenn du sie weiter nutzen möchtest.")
                    .accessibilityIdentifier("settings.watch.keyChanged")
            } else {
                Text("Ausgeschaltet. Die Watch bekommt nichts zu sehen.")
            }
        }
        .onAppear(perform: watch.reload)
    }
}

/// Marks one entry for the watch. Shown only while the watch is switched on.
struct WatchShareSection: View {
    let entryID: String
    let footer: LocalizedStringKey
    @EnvironmentObject private var vault: Vault

    var body: some View {
        if let watch = vault.watch, watch.isOn {
            WatchShareToggle(watch: watch, entryID: entryID, footer: footer)
        }
    }
}

private struct WatchShareToggle: View {
    @ObservedObject var watch: WatchShare
    let entryID: String
    let footer: LocalizedStringKey
    @EnvironmentObject private var vault: Vault

    var body: some View {
        Section {
            Toggle("Auf der Watch zeigen", isOn: Binding(get: { watch.sharedIDs.contains(entryID) }, set: { shows in
                guard shows else {
                    vault.showOnWatch(false, entryID: entryID)
                    return
                }
                // From here on the entry can be read without the app's password, so it asks like revealing a secret does.
                Task {
                    let reason = String(localized: "Bestätige, um den Eintrag auf der Watch zu zeigen")
                    guard await DeviceAuthentication.confirm(reason: reason, orPasswordOf: vault) else { return }
                    vault.showOnWatch(true, entryID: entryID)
                }
            }))
            .accessibilityIdentifier("entry.watch")
        } header: {
            Label("Apple Watch", systemImage: "applewatch")
        } footer: {
            Text(footer)
        }
    }
}
