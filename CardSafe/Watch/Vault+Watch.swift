import Foundation

extension Vault {
    /// Switches the watch on. That takes the vault's password, because from then on the marked entries
    /// can be read without it.
    func switchOnWatch(password: String) async -> WatchShare.SwitchOnResult {
        guard let watch else { return .failed }
        return await watch.switchOn {
            await self.confirm(password: password)
        } isStillAllowed: {
            self.checkAccess()
            return self.state == .unlocked
        }
    }

    /// Marks an entry for the watch or takes the mark away.
    func showOnWatch(_ shows: Bool, entryID: String) {
        guard let watch, watch.isOn, state == .unlocked else { return }
        var shared = watch.sharedIDs
        if shows {
            shared.insert(entryID)
        } else {
            shared.remove(entryID)
        }
        watch.refresh(with: watchEntries, shared: shared)
    }

    /// Call when entries may have changed: after one was saved or deleted, and when the lists are loaded,
    /// which is when changes from other devices are taken in.
    func refreshWatchCopies() {
        guard let watch, state == .unlocked else { return }
        watch.reload()
        guard watch.isOn, !watch.sharedIDs.isEmpty else { return }
        watch.refresh(with: watchEntries)
    }

    private var watchEntries: [WatchEntry] {
        cards().map(WatchEntry.init) + notes().map(WatchEntry.init)
    }
}

extension WatchEntry {
    init(_ card: Card) {
        self = .card(WatchCard(
            id: card.id, title: card.name.isEmpty ? card.cardType.display : card.name, holder: card.cardHolderName,
            number: PaymentInfo.formattedCardNumber(card.paymentInfo.cardNumber),
            expiry: card.paymentInfo.expirationDate.shortDisplay, securityCode: card.paymentInfo.cvv,
            pin: card.additionals.pin))
    }

    init(_ note: SecureNote) {
        self = .note(WatchNote(id: note.id, title: note.title, content: note.content))
    }
}
