import Foundation

/// Why the watch cannot be asked for its key.
enum WatchLinkObstacle: Equatable {
    case noWatch
    case noWatchApp
    case notInReach
}

@MainActor
protocol WatchLink: AnyObject {
    /// False on a device that cannot pair a watch, like an iPad.
    var isSupported: Bool { get }
    var obstacle: WatchLinkObstacle? { get }
    /// Answers what the watch asks. Nil when no answer can be given now.
    var answer: ((WatchRequest) -> PhoneReply?)? { get set }
    /// Nil when the watch did not answer.
    func askWatch(_ request: PhoneRequest) async -> WatchReply?
    func publish(_ state: PhoneState)
}

/// The iPhone's side of the watch: whether it is switched on, which entries are marked for it, and the
/// copies it hands out. Switched on, the iPhone keeps a copy of every marked entry that only the watch's
/// key opens. Those copies are not bound to the vault's password: they are what the watch reads while
/// the vault is locked.
@MainActor
final class WatchShare: ObservableObject {
    enum SwitchOnResult: Equatable {
        case on
        case wrongPassword
        case noWatch
        case noWatchApp
        case notInReach
        case noPasscode
        case failed
    }

    @Published private(set) var isOn = false
    /// The entries that are marked for the watch.
    @Published private(set) var sharedIDs: Set<String> = []
    /// Set when the watch was switched off here because its key was no longer the one the copies were sealed to,
    /// as after the app was installed on the watch anew.
    @Published private(set) var watchKeyChanged = false
    /// Asked before every answer to the watch. The vault looks there whether this device was shut out in the
    /// meantime. False when that could not be found out: then nothing is handed out.
    var mayAnswer: (() -> Bool)?
    /// Set from asking the watch for its key until the key is stored. "Off" would be wrong by the time
    /// the watch hears it, and the watch deletes its key on hearing it.
    private var isTakingKey = false
    private let store: WatchShareStore
    private let link: WatchLink

    var isSupported: Bool { link.isSupported }

    init(store: WatchShareStore = WatchShareStore(), link: WatchLink) {
        self.store = store
        self.link = link
        link.answer = { [weak self] request in self?.answer(request) }
        reload()
        publishState()
    }

    /// Reads again what is stored. Until the iPhone was unlocked once after a restart nothing can be read,
    /// and the app may have been started in the background before that.
    func reload() {
        let isOn = (try? store.watchPublicKey()) != nil
        if isOn != self.isOn {
            self.isOn = isOn
        }
        note(sharedIDs: isOn ? store.entryIDs() : [])
        let watchKeyChanged = !isOn && store.watchKeyChanged
        if watchKeyChanged != self.watchKeyChanged {
            self.watchKeyChanged = watchKeyChanged
        }
    }

    private func note(sharedIDs: Set<String>) {
        if sharedIDs != self.sharedIDs {
            self.sharedIDs = sharedIDs
        }
    }

    /// Tells the watch where it stands. Nothing is said while the keychain cannot be read: "off" could be wrong then.
    private func publishState() {
        do {
            let publicKey = try store.watchPublicKey()
            link.publish(publicKey.map { .on(watchKey: WatchKey.fingerprint(of: $0)) } ?? .off)
        } catch {
            print("Could not read whether the watch is switched on: \(error)")
        }
    }

    /// Takes the watch's public key once `confirm` has asked for the vault's password and got it.
    /// The watch is looked for first, so the password is not asked for nothing.
    /// - Parameter isStillAllowed: Asked once more when the key has arrived. The watch can take a while to answer,
    ///   and the vault can be locked, shut out or deleted in that time.
    func switchOn(confirmedBy confirm: () async -> Bool, isStillAllowed: () -> Bool) async -> SwitchOnResult {
        switch link.obstacle {
            case .noWatch: return .noWatch
            case .noWatchApp: return .noWatchApp
            case .notInReach: return .notInReach
            case nil: break
        }
        guard await confirm() else { return .wrongPassword }
        isTakingKey = true
        defer { isTakingKey = false }
        switch await link.askWatch(.publicKey) {
            case nil:
                return .notInReach
            case .noPasscode:
                return .noPasscode
            case .failed:
                return .failed
            case .publicKey(let publicKey):
                guard WatchKey.isPublicKey(publicKey), isStillAllowed() else { return .failed }
                store.deleteEverything()
                do {
                    try store.save(watchPublicKey: publicKey)
                    try store.save(list: try sealedList(of: [], for: publicKey))
                } catch {
                    print("Error switching the watch on: \(error)")
                    store.deleteEverything()
                    reload()
                    return .failed
                }
                reload()
                publishState()
                return .on
        }
    }

    /// Deletes the watch's public key and every copy, and with the copies the marks.
    /// The watch deletes its key the next time it asks and hears that nothing is shared with it.
    func switchOff() {
        store.deleteEverything()
        reload()
        publishState()
    }

    /// Brings the copies in line with the entries as they are now: a marked entry gets a new copy,
    /// and the copy of one that is no longer marked or no longer there is deleted. A copy that cannot be
    /// renewed is deleted as well, so the watch never shows an entry as it used to be.
    /// - Parameter shared: The entries to mark. Without it the marks stay as they are.
    func refresh(with entries: [WatchEntry], shared: Set<String>? = nil) {
        guard isOn, let publicKey = try? store.watchPublicKey() else { return }
        let shared = shared ?? sharedIDs
        guard !shared.isEmpty || !sharedIDs.isEmpty else { return }
        var listed: [WatchListItem] = []
        for entry in entries where shared.contains(entry.id) {
            do {
                let copy = try WatchCopy(sealing: try JSONEncoder().encode(entry), as: .entry(id: entry.id), for: publicKey)
                try store.save(entry: copy, id: entry.id)
                listed.append(entry.listItem)
            } catch {
                print("Error sealing an entry for the watch: \(error)")
            }
        }
        let listedIDs = Set(listed.map(\.id))
        for id in sharedIDs.subtracting(listedIDs) {
            store.deleteEntry(id: id)
        }
        do {
            try store.save(list: try sealedList(of: listed, for: publicKey))
        } catch {
            // Without a list that fits them the copies are of no use, and an older list would name other entries.
            print("Error sealing the list for the watch: \(error)")
            switchOff()
            return
        }
        note(sharedIDs: listedIDs)
    }

    private func sealedList(of items: [WatchListItem], for publicKey: Data) throws -> WatchCopy {
        try WatchCopy(sealing: try JSONEncoder().encode(items), as: .list, for: publicKey)
    }

    /// Answers the watch without the vault: what is handed out is sealed to the watch's key and stays sealed here.
    /// A watch that names another key than the one the copies were sealed to has lost that key, so the copies
    /// are of no use any more: they are deleted, and the watch has to be switched on again.
    func answer(_ request: WatchRequest) -> PhoneReply? {
        guard !isTakingKey else { return nil }
        if !isOn {
            // The app may have been started before the keychain could be read.
            reload()
        }
        let mayAnswer = mayAnswer?() ?? true
        do {
            guard let publicKey = try store.watchPublicKey() else { return .off }
            guard mayAnswer else { return .phoneLocked }
            guard request.watchKey == WatchKey.fingerprint(of: publicKey) else {
                store.deleteEverything()
                store.noteWatchKeyChanged()
                reload()
                publishState()
                return .off
            }
            switch request {
                case .list:
                    return try store.list().map(PhoneReply.list) ?? .nothing
                case .entry(let id, _):
                    return try store.entry(id: id).map(PhoneReply.entry) ?? .nothing
            }
        } catch {
            return .phoneLocked
        }
    }
}
