import SwiftUI

struct NoteEditView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var note: SecureNote
    @State private var showSaveError = false
    private let original: SecureNote
    private let isNew: Bool
    private let onSave: (SecureNote) -> Bool

    /// - Parameter onSave: Stores the note and returns whether that worked.
    init(draft: NoteDraft, onSave: @escaping (SecureNote) -> Bool) {
        _note = State(initialValue: draft.note)
        original = draft.note
        isNew = draft.isNew
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Titel", text: $note.title, prompt: Text("z. B. Sozialversicherungsnummer"))
                        .accessibilityIdentifier("note.title")
                    Picker("Kategorie", selection: $note.category) {
                        ForEach(SecureNoteCategory.allCases, id: \.self) { category in
                            Label(category.display, systemImage: category.symbol).tag(category)
                        }
                    }
                }
                Section("Inhalt") {
                    TextEditor(text: $note.content)
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                        .neverCapitalizes()
                        .privacySensitive()
                        .frame(minHeight: 140)
                        .accessibilityIdentifier("note.content")
                }
                Section("Anmerkung") {
                    TextField("Anmerkung", text: $note.comment, prompt: Text("Optional, wird ohne Bestätigung angezeigt"), axis: .vertical)
                        .lineLimit(2...6)
                        .accessibilityIdentifier("note.comment")
                }
            }
            .navigationTitle(isNew ? "Neue Notiz" : "Notiz bearbeiten")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") {
                        dismiss()
                    }
                    .accessibilityIdentifier("note.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        var saved = note
                        saved.updatedAt = .now
                        if onSave(saved) {
                            dismiss()
                        } else {
                            showSaveError = true
                        }
                    }
                    .disabled(!note.canSave)
                    .accessibilityIdentifier("note.save")
                }
            }
            .alert("Die Notiz konnte nicht gespeichert werden", isPresented: $showSaveError) {
                Button("OK", role: .cancel) { }
            }
        }
        .formStyle(.grouped)
        .sheetSize()
        .interactiveDismissDisabled(note != original)
    }
}
