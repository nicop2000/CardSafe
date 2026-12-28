import SwiftUI

struct NoteDetailView: View {
    let note: SecureNote
    let onEdit: () -> Void
    let onDelete: () -> Void
    @State private var isRevealed = false

    var body: some View {
        List {
            Section {
                SecretRow(label: "Inhalt", value: note.content, hidden: "••••••••••••", isRevealed: $isRevealed)
                    .accessibilityIdentifier("note.secret")
            } header: {
                Label(note.category.display, systemImage: note.category.symbol)
            }
            if !note.comment.isEmpty {
                Section("Anmerkung") {
                    Text(note.comment)
                        .textSelection(.enabled)
                }
            }
            Section {
                LabeledContent("Zuletzt geändert", value: note.updatedAt.formatted(date: .abbreviated, time: .shortened))
                    .foregroundStyle(.secondary)
            }
            WatchShareSection(entryID: note.id, footer: "Die Watch kann diese Notiz lesen, solange dein iPhone in Reichweite ist.")
            Section {
                Button("Notiz löschen", role: .destructive, action: onDelete)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("note.delete")
            }
        }
        .navigationTitle(note.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Bearbeiten", action: onEdit)
                    .accessibilityIdentifier("note.edit")
            }
        }
    }
}
