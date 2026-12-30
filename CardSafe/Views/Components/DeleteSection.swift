import SwiftUI

/// The button at the end of an entry that deletes it.
struct DeleteSection: View {
    let title: LocalizedStringKey
    let identifier: String
    let action: () -> Void

    var body: some View {
        #if os(macOS)
        // On the Mac a button that acts on the whole page stands below the panels, at their trailing edge.
        Section {} footer: {
            HStack {
                Spacer()
                button
            }
        }
        #else
        Section {
            button
                .frame(maxWidth: .infinity)
        }
        #endif
    }

    private var button: some View {
        Button(title, role: .destructive, action: action)
            .accessibilityIdentifier(identifier)
    }
}
