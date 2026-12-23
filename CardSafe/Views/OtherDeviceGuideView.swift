import SwiftUI

/// Explains how the entries of an already set up device get here, instead of creating a second password.
struct OtherDeviceGuideView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Lege hier kein neues Passwort fest. Deine Einträge kommen über iCloud auf dieses Gerät und lassen sich mit deinem bisherigen Passwort öffnen.")
                }
                Section("So geht es") {
                    step(1, "Öffne CardSafe auf deinem anderen Gerät und schalte in den Einstellungen die Synchronisierung ein.")
                    step(2, "Beide Geräte müssen mit demselben Apple-Account angemeldet sein, und in den iCloud-Einstellungen muss „Passwörter & Schlüsselbund“ eingeschaltet sein.")
                    step(3, "Lass diese Seite geöffnet. Sobald deine Daten angekommen sind, fragt CardSafe nach deinem bisherigen Passwort.")
                }
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Suche nach deinen Daten …")
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("guide.searching")
                } footer: {
                    Text("Das dauert meist weniger als eine Minute, manchmal aber auch einige Minuten.")
                }
            }
            .navigationTitle("Weiteres Gerät einrichten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen", systemImage: "xmark") {
                        dismiss()
                    }
                    .accessibilityIdentifier("guide.close")
                }
            }
        }
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "\(number).circle.fill")
                .foregroundStyle(.tint)
        }
    }
}
