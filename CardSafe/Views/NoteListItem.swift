import SwiftUI

struct NoteListItem: View {
    let note: SecureNote

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: note.category.symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 48, height: 34)
                .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(note.title)
                    .font(.headline)
                Text(note.category.display)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
