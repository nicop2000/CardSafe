import SwiftUI

struct NavRoot: View {
    let accessor = KeychainAccessor()
    private let tip = AddTip()
    @State private var selectedCard: Card?
    @EnvironmentObject var settingsAccessor: SettingsAccessor
    @Binding var isLocked: Bool
    @State var cards: [Card] = []
    @State var toDelete: Card?
    @State private var isNew: Bool = false
    @State private var showSettings = false
    var body: some View {
        NavigationSplitView {
            List(selection: $selectedCard) {
                if cards.isEmpty {
                    Section {
                        Text("Keine Karten gespeichert. Klicker auf das \(Image(systemName: "plus"))-Symbol um eine neue Karte hinzuzufügen.")
                            .foregroundColor(.secondary)
                    }
                } else {
                    ForEach(cards) { card in
                        NavigationLink(value: Route.card(card, false)) {
                            CardListItem(card: card)
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        toDelete = card
                                    } label: {
                                        Label("Löschen", systemImage: "trash")
                                    }
                                }
                        }
                        .tag(card) // important: tag the row with the card
                    }
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                    case .card(let card, let isNew):
                        CardEditView(card: Binding(get: {
                            card
                        }, set: { newCard in
                            cards.removeAll(where: { $0.id == card.id })
                            cards.append(newCard)
                            cards.sort()
                        }), isNew: isNew)
                            .id(card.id) // Force view refresh when card changes
                    case .settings:
                        SettingsView()
                }
            }
            .alert("Sind Sie sicher, dass Sie diese Karte löschen möchten?", isPresented: Binding(get: { toDelete != nil }, set: { _ in  toDelete = nil })) {
                Button("Abbrechen", role: .cancel) { }
                Button(role: .destructive) {
                    if let card = toDelete {
                        accessor.delete(cardId: card.id)
                        if let index = cards.firstIndex(of: card) {
                            cards.remove(at: index)
                        }
                    }
                } label: {
                    Text("Löschen")
                }
            }
            .refreshable {
                cards = accessor.getAllCards()
            }
            .onAppear {
                cards = accessor.getAllCards()
            }
            .task {
                if settingsAccessor.updatedAllCardsSync == false {
                    accessor.setSyncSyncForAll(sync: settingsAccessor.globalSyncIndicator)
                }
            }
            .onChange(of: settingsAccessor.globalSyncIndicator) { _, shouldSync in
                accessor.setSyncSyncForAll(sync: shouldSync)
            }
            .onChange(of: selectedCard) {
                isNew = false
            }
            .navigationTitle("CardSafe")
            .toolbar {
                ToolbarItem(placement: .bottomBar) {
                    VStack {
                        Button {
                            tip.invalidate(reason: .actionPerformed)
                            let card = Card(synchronize: settingsAccessor.globalSyncIndicator)
                            cards.append(card)
                            cards.sort()
                            selectedCard = card
                            isNew = true
                            accessor.save(card: card, sync: settingsAccessor.globalSyncIndicator)
                        } label: {
                            Image(systemName: "plus")
                        }
                        .tint(.accentColor)
                        .popoverTip(tip, arrowEdge: .top)
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        withAnimation {
                            isLocked = true
                        }
                    } label: {
                        Image(systemName: "lock.fill")
                    }
                }
                if #available(iOS 26.0, *) {
                    ToolbarSpacer(.flexible, placement: .topBarLeading)
                }
                ToolbarItem(placement: .navigation) {
                    Button("Einstellungen", systemImage: "gearshape.fill") {
                        showSettings = true
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
        } detail: {
            if let selectedCard {
                CardEditView(card: Binding{
                    selectedCard
                } set: { newCard in
                    cards.removeAll(where: { $0.id == selectedCard.id })
                    cards.append(newCard)
                    cards.sort()
                }, isNew: isNew)
            } else {
                Text("Wähle eine Karte aus, um die Details zu sehen")
            }
        }
    }
}
