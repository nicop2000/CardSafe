import SwiftUI

/// A value that stays masked until it is revealed. Whoever shows the row decides whether it is: a list of
/// several rows reveals one of them at a time.
struct SecretRow: View {
    let label: LocalizedStringKey
    let value: String
    let hidden: String
    @Binding var isRevealed: Bool
    @State private var didCopy = false

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(isRevealed ? value : hidden)
                    .font(.body.monospaced())
                    .privacySensitive()
            }
            Spacer()
            Button {
                copy()
            } label: {
                Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
            }
            .accessibilityLabel("Kopieren")
            Button {
                isRevealed.toggle()
            } label: {
                Image(systemName: isRevealed ? "eye.slash" : "eye")
            }
            .accessibilityLabel(isRevealed ? "Verbergen" : "Anzeigen")
        }
        .buttonStyle(.borderless)
    }

    private func copy() {
        Clipboard.copy(value)
        didCopy = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            didCopy = false
        }
    }
}
