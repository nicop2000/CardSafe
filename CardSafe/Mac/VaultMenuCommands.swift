#if os(macOS)
import SwiftUI

/// What the menu bar can do with the open vault. There is none while it is locked, and the menu is grey then.
struct VaultActions {
    let addCard: () -> Void
    let addNote: () -> Void
    let lock: () -> Void
    let openSettings: () -> Void
}

extension FocusedValues {
    @Entry var vaultActions: VaultActions?
}

struct VaultMenuCommands: Commands {
    @FocusedValue(\.vaultActions) private var actions

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Einstellungen …") { actions?.openSettings() }
                .keyboardShortcut(",")
                .disabled(actions == nil)
        }
        CommandGroup(replacing: .newItem) {
            Button("Neue Karte") { actions?.addCard() }
                .keyboardShortcut("n")
                .disabled(actions == nil)
            Button("Neue Notiz") { actions?.addNote() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Divider()
            Button("Sperren") { actions?.lock() }
                .keyboardShortcut("l")
                .disabled(actions == nil)
        }
    }
}
#endif
