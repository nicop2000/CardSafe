import SwiftUI

/// A value that stays masked until it is revealed, optionally only after device authentication.
struct SecretRow: View {
    let label: LocalizedStringKey
    let value: String
    let hidden: String
    let needsAuthentication: Bool
    @State private var isRevealed = false
    @State private var didCopy = false
    @EnvironmentObject private var vault: Vault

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
                toggle()
            } label: {
                Image(systemName: isRevealed ? "eye.slash" : "eye")
            }
            .accessibilityLabel(isRevealed ? "Verbergen" : "Anzeigen")
        }
        .buttonStyle(.borderless)
    }

    private func toggle() {
        guard !isRevealed else {
            isRevealed = false
            return
        }
        Task {
            isRevealed = await isAllowed()
        }
    }

    private func copy() {
        Task {
            if !isRevealed {
                guard await isAllowed() else { return }
            }
            Clipboard.copy(value)
            didCopy = true
            try? await Task.sleep(for: .seconds(1.5))
            didCopy = false
        }
    }

    private func isAllowed() async -> Bool {
        guard needsAuthentication else { return true }
        return await DeviceAuthentication.confirm(reason: String(localized: "Bestätige, um die geschützten Daten zu sehen"), orPasswordOf: vault)
    }
}
