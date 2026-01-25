//import SwiftUI
//import TipKit
//
//struct ContentView: View {
//    let accessor = KeychainAccessor()
//    private let tip = AddTip()
//    @State var cards: [Card] = []
//    @EnvironmentObject var settingsAccessor: SettingsAccessor
//    @State var toDelete: Card?
//    @Binding var isLocked: Bool
//    init(isLocked: Binding<Bool>) {
//        self._isLocked = isLocked
//        try? Tips.configure()
//    }
//    var body: some View {
//        List {
//            if cards.isEmpty {
//                Section {
//                    Text("No cards available. Tap the \(Image(systemName: "plus")) button to add a new card.")
//                        .foregroundColor(.secondary)
//                }
//            }
//            ForEach(cards) { card in
//                NavigationLink(value: Route.card(card, false)) {
//                    CardListItem(card: card)
//                        .swipeActions(edge: .trailing) {
//                            Button(role: .destructive) {
//                                toDelete = card
//                            } label: {
//                                Label("Delete", systemImage: "trash")
//                            }
//                        }
//                }
//            }
//        }
//        .toolbar {
//            ToolbarItem(placement: .primaryAction) {
//                VStack {
//                    Button {
//                        tip.invalidate(reason: .actionPerformed)
//                        let card = Card(synchronize: settingsAccessor.globalSyncIndicator)
//                        navigationModel.path.append(Route.card(card, true))
//                    } label: {
//                        Image(systemName: "plus")
//                    }
//                    .popoverTip(tip, arrowEdge: .top)
//                }
//            }
//            ToolbarItem(placement: .topBarLeading) {
//                Button {
//                    withAnimation {
//                        isLocked = true
//                    }
//                } label: {
//                    Image(systemName: "lock.fill")
//                }
//            }
//            if #available(iOS 26.0, *) {
//                ToolbarSpacer(.flexible, placement: .topBarLeading)
//            }
//            ToolbarItem(placement: .navigation) {
//                Button("Einstellungen", systemImage: "gearshape.fill") {
//                    navigationModel.path.append(Route.settings)
//                }
//            }
//        }
//    }
//}
//
//#Preview {
//    ContentView(isLocked: .constant(false))
//}
