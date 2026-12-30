import SwiftUI

struct NavRoot: View {
    /// What the list can select and delete: a card or a note.
    private enum Entry: Hashable {
        case card(Card)
        case note(SecureNote)

        var id: String {
            switch self {
                case .card(let card): card.id
                case .note(let note): note.id
            }
        }
    }

    private enum Sheet: Identifiable {
        case settings
        case addDevice
        case exclude(DeviceRecord, ExclusionChoice?)
        case recoverySheet
        case join(Vault.SeparateVault)

        var id: String {
            switch self {
                case .settings: "settings"
                case .addDevice: "addDevice"
                case .exclude(let device, _): device.id.uuidString
                case .recoverySheet: "recoverySheet"
                case .join(let separate): separate.keyID.uuidString
            }
        }
    }

    private let tip = AddTip()
    @EnvironmentObject private var settingsAccessor: SettingsAccessor
    @EnvironmentObject private var vault: Vault
    @State private var cards: [Card] = []
    @State private var notes: [SecureNote] = []
    @State private var selectedID: String?
    @State private var draft: CardDraft?
    @State private var noteDraft: NoteDraft?
    @State private var toDelete: Entry?
    @State private var devices: [DeviceRecord] = []
    @State private var sheet: Sheet?
    @State private var searchText = ""

    var body: some View {
        NavigationSplitView {
            List(selection: $selectedID) {
                if query.isEmpty {
                    overview
                }
                if !visibleCards.isEmpty {
                    Section("Karten") {
                        ForEach(visibleCards) { card in
                            CardListItem(card: card)
                                .tag(card.id)
                                .contextMenu {
                                    Button {
                                        edit(card)
                                    } label: {
                                        Label("Bearbeiten", systemImage: "pencil")
                                    }
                                    if !card.paymentInfo.cardNumber.isEmpty {
                                        Button {
                                            Clipboard.copy(card.paymentInfo.cardNumber)
                                        } label: {
                                            Label("Kartennummer kopieren", systemImage: "doc.on.doc")
                                        }
                                    }
                                    deleteButton(.card(card))
                                }
                                .swipeActions(edge: .trailing) {
                                    deleteButton(.card(card))
                                }
                        }
                    }
                }
                if !visibleNotes.isEmpty {
                    Section("Notizen") {
                        ForEach(visibleNotes) { note in
                            NoteListItem(note: note)
                                .tag(note.id)
                                .contextMenu {
                                    Button {
                                        edit(note)
                                    } label: {
                                        Label("Bearbeiten", systemImage: "pencil")
                                    }
                                    deleteButton(.note(note))
                                }
                                .swipeActions(edge: .trailing) {
                                    deleteButton(.note(note))
                                }
                        }
                    }
                }
            }
            .overlay {
                if !query.isEmpty && visibleCards.isEmpty && visibleNotes.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                }
            }
            #if os(macOS)
            .searchable(text: $searchText, placement: .sidebar, prompt: "Durchsuchen")
            .navigationSplitViewColumnWidth(min: 240, ideal: 290)
            #else
            .searchable(text: $searchText, prompt: "Durchsuchen")
            #endif
            .refreshable(action: reload)
            .task(id: vault.unacknowledgedDevices) {
                while !Task.isCancelled {
                    // On a new device the entries can take longer to arrive than the key that opens them.
                    if isEmpty {
                        reload()
                    }
                    if vault.state == .unlocked {
                        showDevices()
                    }
                    try? await Task.sleep(for: .seconds(5))
                }
            }
            .onAppear(perform: reload)
            .onChange(of: vault.state) {
                // The lock screen leaves this view in place, so what it holds of the entries goes with the key.
                if vault.state == .unlocked {
                    reload()
                } else {
                    forgetEntries()
                }
            }
            .navigationTitle(Bundle.appTitle)
            .toolbar {
                ToolbarItem(placement: .listAdd) {
                    Menu {
                        Button(action: addCard) {
                            Label("Karte", systemImage: "creditcard")
                        }
                        .accessibilityIdentifier("list.addCard")
                        Button(action: addNote) {
                            Label("Notiz", systemImage: "note.text")
                        }
                        .accessibilityIdentifier("list.addNote")
                    } label: {
                        Image(systemName: "plus")
                    }
                    .tint(.accentColor)
                    .accessibilityLabel("Hinzufügen")
                    .accessibilityIdentifier("list.add")
                    .popoverTip(tip, arrowEdge: .top)
                }
                ToolbarItem(placement: .listLock) {
                    Button {
                        withAnimation {
                            vault.lock()
                        }
                    } label: {
                        Image(systemName: "lock.fill")
                    }
                    .accessibilityLabel("Sperren")
                    .accessibilityIdentifier("list.lock")
                }
                #if os(iOS)
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Einstellungen", systemImage: "gearshape.fill") {
                        sheet = .settings
                    }
                    .accessibilityIdentifier("list.settings")
                }
                #endif
            }
            .sheet(item: $sheet, onDismiss: reload) { sheet in
                switch sheet {
                    case .settings: SettingsView()
                    case .addDevice: AddDeviceSheet()
                    case .exclude(let device, let choice): ExcludeDeviceView(device: device, choice: choice)
                    case .recoverySheet: RecoverySheetView()
                    case .join(let separate): JoinVaultView(separate: separate, onKeepSheet: openRecoverySheet)
                }
            }
        } detail: {
            if let card = cards.first(where: { $0.id == selectedID }) {
                CardDetailView(card: card) {
                    edit(card)
                } onDelete: {
                    toDelete = .card(card)
                }
                .id(card)
            } else if let note = notes.first(where: { $0.id == selectedID }) {
                NoteDetailView(note: note) {
                    edit(note)
                } onDelete: {
                    toDelete = .note(note)
                }
                .id(note)
            } else {
                ContentUnavailableView(
                    "Nichts ausgewählt",
                    systemImage: "lock.doc.fill",
                    description: Text("Wähle einen Eintrag aus, um die Details zu sehen")
                )
            }
        }
        #if os(macOS)
        .focusedSceneValue(\.vaultActions, VaultActions(
            addCard: addCard, addNote: addNote, lock: { vault.lock() }, openSettings: { sheet = .settings }))
        #endif
        .sheet(item: $draft) { draft in
            CardEditView(draft: draft, onSave: save)
        }
        .sheet(item: $noteDraft) { draft in
            NoteEditView(draft: draft, onSave: save)
        }
        .alert(deleteTitle, isPresented: Binding(get: { toDelete != nil }, set: { _ in toDelete = nil }), presenting: toDelete) { entry in
            Button("Abbrechen", role: .cancel) { }
            Button("Löschen", role: .destructive) {
                delete(entry)
            }
        } message: { _ in
            Text("Der Eintrag wird auch aus iCloud entfernt, wenn die Synchronisierung eingeschaltet ist.")
        }
    }

    private var isEmpty: Bool { cards.isEmpty && notes.isEmpty }

    @ViewBuilder
    private var overview: some View {
        let status = HomeStatus(
            unacknowledged: vault.unacknowledgedDevices, standing: vault.standing(of:), separateVaults: vault.separateVaults)
        if !isEmpty || status != .allQuiet {
            HomeStatusSection(status: status, entryCount: cards.count + notes.count, deviceCount: devices.count) { device, choice in
                sheet = .exclude(device, choice)
            } onJoin: { separate in
                sheet = .join(separate)
            }
        }
        if isEmpty {
            EmptyHomeSection(showsGuardian: status == .allQuiet, onAddCard: addCard, onAddNote: addNote)
        }
        // Next to a second vault as well: joining voids one of the two sheets, so the one that is missing matters more, not less.
        if !vault.recoverySheetIsKept, status == .allQuiet || isSeparateVault(status) {
            RecoverySheetHint(isOutdated: vault.recoverySheet == .outdated, onOpen: openRecoverySheet)
        }
        if devices.count == 1, status == .allQuiet, !settingsAccessor.addDeviceHintDismissed {
            AddDeviceHint {
                sheet = .addDevice
                settingsAccessor.addDeviceHintDismissed = true
            } onDismiss: {
                withAnimation {
                    settingsAccessor.addDeviceHintDismissed = true
                }
            }
        }
    }

    private func isSeparateVault(_ status: HomeStatus) -> Bool {
        if case .separateVault = status { return true }
        return false
    }

    private func openRecoverySheet() {
        Task {
            if await vault.secretAfterConfirmation() != nil {
                sheet = .recoverySheet
            }
        }
    }

    private var deleteTitle: LocalizedStringKey {
        if case .note = toDelete { return "Diese Notiz wirklich löschen?" }
        return "Diese Karte wirklich löschen?"
    }

    private func deleteButton(_ entry: Entry) -> some View {
        Button(role: .destructive) {
            toDelete = entry
        } label: {
            Label("Löschen", systemImage: "trash")
        }
    }

    private var query: String {
        searchText.trimmingCharacters(in: .whitespaces)
    }

    private var visibleCards: [Card] {
        guard !query.isEmpty else { return cards }
        return cards.filter { card in
            [card.name, card.bank, card.cardHolderName, card.paymentInfo.lastFourDigits]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    /// The content stays out of the search on purpose: typing part of a secret should not be how it is found.
    private var visibleNotes: [SecureNote] {
        guard !query.isEmpty else { return notes }
        return notes.filter { note in
            [note.title, note.category.display].contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    private func forgetEntries() {
        cards = []
        notes = []
        devices = []
        toDelete = nil
    }

    /// Only what has changed is written. Writing what is already there draws the list anew as well, and with it
    /// a menu that stands open, where a tap can then go lost. This runs every few seconds, mostly with nothing new.
    private func reload() {
        guard vault.state == .unlocked else { return }
        vault.moveEntriesToWriteKey()
        let foundCards = vault.cards()
        if foundCards != cards {
            cards = foundCards
        }
        let foundNotes = vault.notes()
        if foundNotes != notes {
            notes = foundNotes
        }
        showDevices()
        vault.refreshWatchCopies()
    }

    private func showDevices() {
        let found = vault.devices()
        if found != devices {
            devices = found
        }
    }

    private func addCard() {
        tip.invalidate(reason: .actionPerformed)
        draft = .newCard()
    }

    private func addNote() {
        tip.invalidate(reason: .actionPerformed)
        noteDraft = NoteDraft(note: SecureNote(), isNew: true)
    }

    private func edit(_ card: Card) {
        draft = CardDraft(card: card)
    }

    private func edit(_ note: SecureNote) {
        noteDraft = NoteDraft(note: note, isNew: false)
    }

    private func save(_ card: Card) -> Bool {
        do {
            try vault.save(card)
        } catch {
            print("Error saving card: \(error)")
            return false
        }
        cards.removeAll { $0.id == card.id }
        cards.append(card)
        cards.sort()
        return true
    }

    private func save(_ note: SecureNote) -> Bool {
        do {
            try vault.save(note)
        } catch {
            print("Error saving note: \(error)")
            return false
        }
        notes.removeAll { $0.id == note.id }
        notes.append(note)
        notes.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return true
    }

    private func delete(_ entry: Entry) {
        vault.delete(itemID: entry.id)
        cards.removeAll { $0.id == entry.id }
        notes.removeAll { $0.id == entry.id }
        if selectedID == entry.id {
            selectedID = nil
        }
    }
}
