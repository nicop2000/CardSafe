import SwiftUI

struct WatchRootView: View {
    @ObservedObject var client: WatchClient
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [WatchListItem] = []

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("Hidden Pocket")
                .navigationDestination(for: WatchListItem.self) { item in
                    WatchEntryView(item: item, client: client)
                }
        }
        .task(id: scenePhase) {
            // The app turns inactive when the arm goes down. An open entry is closed then,
            // so nothing of it is left on screen or in memory.
            if scenePhase != .active {
                path = []
            }
            await client.setLookedAt(scenePhase == .active)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch client.situation {
            case .loading:
                ProgressView()
            case .off:
                WatchExplanation(
                    mood: .asleep,
                    title: "Die Watch ist ausgeschaltet",
                    paragraphs: [
                        "Hidden Pocket zeigt hier nur, was du auf dem iPhone für die Watch freigibst. Solange das ausgeschaltet ist, verlässt nichts dein iPhone.",
                        "Einschalten: Öffne Hidden Pocket auf dem iPhone, gehe zu Einstellungen → Apple Watch und schalte „Einträge auf der Watch zeigen“ ein. Lass diese App dabei geöffnet.",
                        "Von sich aus ist das aus, weil freigegebene Einträge dann nicht mehr dein App-Passwort schützt, sondern der Code deiner Watch. Das entscheidest du selbst."
                    ])
            case .noPasscode:
                WatchExplanation(
                    mood: .worried,
                    title: "Die Watch braucht einen Code",
                    paragraphs: [
                        "Hidden Pocket zeigt Einträge nur auf einer Watch, die mit einem Code gesperrt ist. Ohne Code könnte sie jeder lesen, der die Watch in die Hand bekommt.",
                        "Lege in den Einstellungen der Watch unter „Code“ einen Code fest und lass die Handgelenkerkennung eingeschaltet. Schalte die Watch danach in Hidden Pocket auf dem iPhone unter Einstellungen → Apple Watch ein."
                    ])
            case .notConnected:
                WatchExplanation(
                    mood: .worried,
                    title: "Keine Verbindung zum iPhone",
                    paragraphs: [
                        "Die Watch konnte die Verbindung zu Hidden Pocket auf dem iPhone nicht starten. Ohne sie gibt es hier nichts zu zeigen.",
                        "Versuche es erneut. Hilft das nicht, starte die Watch neu."
                    ],
                    retry: retry)
            case .phoneLocked:
                WatchExplanation(
                    mood: .asleep,
                    title: "Entsperre dein iPhone einmal",
                    paragraphs: [
                        "Dein iPhone ist in Reichweite, darf die freigegebenen Einträge aber gerade nicht lesen. Nach einem Neustart ist das so, bis du es einmal entsperrt hast.",
                        "Entsperre dein iPhone und versuche es dann hier erneut."
                    ],
                    retry: retry)
            case .unreachable:
                WatchExplanation(
                    mood: .searching,
                    title: "iPhone nicht erreichbar",
                    paragraphs: [
                        "Die Watch speichert keine Einträge. Sie liest sie jedes Mal frisch vom iPhone, und das erreicht sie gerade nicht.",
                        "Bring dein iPhone in die Nähe und achte darauf, dass Bluetooth eingeschaltet ist."
                    ],
                    retry: retry)
            case .empty:
                WatchExplanation(
                    mood: .waving,
                    title: "Noch nichts freigegeben",
                    paragraphs: [
                        "Die Watch ist eingeschaltet, aber noch kein Eintrag ist für sie freigegeben.",
                        "Öffne auf dem iPhone eine Karte oder Notiz und schalte dort „Auf der Watch zeigen“ ein."
                    ],
                    retry: retry)
            case .list(let items):
                List {
                    Section {
                        ForEach(items) { item in
                            NavigationLink(value: item) {
                                WatchListRow(item: item)
                            }
                        }
                    } footer: {
                        Text("Frisch vom iPhone gelesen. Auf der Watch wird nichts gespeichert.")
                    }
                }
        }
    }

    private func retry() {
        Task {
            await client.retry()
        }
    }
}

private struct WatchListRow: View {
    let item: WatchListItem

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: item.kind == .card ? "creditcard.fill" : "note.text")
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(2)
                if !item.detail.isEmpty {
                    Text(verbatim: "•••• " + item.detail)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .privacySensitive()
    }
}

/// Bo with a plain explanation of why the watch shows no entries and what to do about it.
struct WatchExplanation: View {
    let mood: GuardianMood
    let title: LocalizedStringKey
    let paragraphs: [LocalizedStringKey]
    var retry: (() -> Void)?

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                GuardianView(mood: mood, size: 64)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                ForEach(paragraphs.indices, id: \.self) { index in
                    Text(paragraphs[index])
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let retry {
                    Button("Erneut versuchen", action: retry)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 4)
        }
    }
}
