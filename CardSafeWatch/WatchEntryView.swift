import SwiftUI

/// One entry, read from the iPhone when the view opens. It is held by this view only, so it is gone
/// when the view closes.
struct WatchEntryView: View {
    private enum Loaded {
        case entry(WatchEntry)
        case notAvailable
    }

    let item: WatchListItem
    @ObservedObject var client: WatchClient
    @State private var loaded: Loaded?

    var body: some View {
        Group {
            switch loaded {
                case nil:
                    ProgressView()
                case .entry(.card(let card)):
                    WatchCardView(card: card)
                case .entry(.note(let note)):
                    WatchNoteView(note: note)
                case .notAvailable:
                    WatchExplanation(
                        mood: .searching,
                        title: "Eintrag nicht lesbar",
                        paragraphs: ["Das iPhone hat diesen Eintrag gerade nicht herausgegeben. Vielleicht ist es außer Reichweite, oder der Eintrag ist nicht mehr für die Watch freigegeben."])
            }
        }
        .navigationTitle(item.title)
        .task {
            if let entry = await client.entry(id: item.id) {
                loaded = .entry(entry)
            } else {
                loaded = .notAvailable
                await client.refresh()
            }
        }
    }
}

private struct WatchCardView: View {
    let card: WatchCard
    @State private var uncovered: WatchCardSecret?

    var body: some View {
        List {
            if card.maskedNumber != card.number {
                WatchHiddenValue(
                    label: "Kartennummer", value: card.number, cover: card.maskedNumber,
                    isShown: uncovered == .number) { tap(.number) }
            } else if !card.number.isEmpty {
                WatchValue(label: "Kartennummer", value: card.number, isMonospaced: true)
            }
            WatchValue(label: "Gültig bis", value: card.expiry, isMonospaced: true)
            if !card.securityCode.isEmpty {
                WatchHiddenValue(label: "CVV", value: card.securityCode, isShown: uncovered == .securityCode) {
                    tap(.securityCode)
                }
            }
            if !card.pin.isEmpty {
                WatchHiddenValue(label: "PIN", value: card.pin, isShown: uncovered == .pin) {
                    tap(.pin)
                }
            }
            if !card.holder.isEmpty {
                WatchValue(label: "Karteninhaber:in", value: card.holder, isMonospaced: false)
            }
        }
    }

    private func tap(_ secret: WatchCardSecret) {
        uncovered = secret.tapped(whileUncovered: uncovered)
    }
}

private struct WatchNoteView: View {
    let note: WatchNote
    @State private var isShown = false

    var body: some View {
        List {
            WatchHiddenValue(label: "Inhalt", value: note.content, isShown: isShown) {
                isShown.toggle()
            }
        }
    }
}

private struct WatchValue: View {
    let label: LocalizedStringKey
    let value: String
    let isMonospaced: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(isMonospaced ? .body.monospaced() : .body)
                .privacySensitive()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Covered or not as its owner says. A tap asks the owner to change that.
private struct WatchHiddenValue: View {
    let label: LocalizedStringKey
    let value: String
    /// What stands in place of the value while it is covered. Without it the row says how to uncover it.
    var cover: String?
    let isShown: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if let text = isShown ? value : cover {
                    Text(text)
                        .font(.body.monospaced())
                        .privacySensitive()
                } else {
                    Text("Tippen zum Anzeigen")
                        .foregroundStyle(.tint)
                }
            }
        }
    }
}
