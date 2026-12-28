import Foundation

/// Where the watch stands, which is also what it shows.
enum WatchSituation: Equatable {
    /// Not asked yet, or put away because the watch is no longer looked at.
    case loading
    /// The iPhone shares nothing with this watch.
    case off
    case noPasscode
    /// The connection to the iPhone did not start.
    case notConnected
    /// Switched on, but the iPhone does not answer.
    case unreachable
    /// The iPhone answers, but has to be unlocked before it can read anything.
    case phoneLocked
    /// Switched on, and no entry is marked for the watch.
    case empty
    case list([WatchListItem])
}

/// Nothing is known about the iPhone before the connection is up.
enum PhoneConnection {
    case starting
    case failed
    case up
}

@MainActor
protocol PhoneLink: AnyObject {
    var connection: PhoneConnection { get }
    func connect()
    var isReachable: Bool { get }
    /// What the iPhone last told about itself, nil if it never has.
    var phoneState: PhoneState? { get }
    /// Nil when the iPhone did not answer.
    func ask(_ request: WatchRequest) async -> PhoneReply?
}

protocol WatchKeyStoring {
    /// Without a passcode the watch keeps no key.
    var deviceHasPasscode: Bool { get }
    /// Nil when no key is stored. It throws when the key could not be read, which says nothing about whether it is there.
    func load() throws -> WatchKey?
    func loadOrCreate() throws -> WatchKey
    func delete()
}

/// The watch's side: it asks the iPhone for the list and for single entries, opens them with its key
/// and keeps them in memory only.
@MainActor
final class WatchClient: ObservableObject {
    @Published private(set) var situation = WatchSituation.loading
    private let keys: WatchKeyStoring
    private let phone: PhoneLink
    private var isLookedAt = false
    /// How often the iPhone has asked for the key. It is about to share with a key it was just given,
    /// so an "off" it sent before that says nothing about that key.
    private var keyRequests = 0
    private var refreshes = 0

    init(keys: WatchKeyStoring, phone: PhoneLink) {
        self.keys = keys
        self.phone = phone
    }

    /// Call when the app comes to the front and when it leaves it, which it also does when the arm goes down.
    /// Nothing is read while nobody looks, and what was read before is forgotten then.
    func setLookedAt(_ isLookedAt: Bool) async {
        self.isLookedAt = isLookedAt
        if !isLookedAt {
            situation = .loading
        }
        await refresh()
    }

    /// Call as well when the iPhone comes into reach, goes out of it, or says something new about itself.
    func refresh() async {
        guard isLookedAt, phone.connection != .starting else { return }
        refreshes += 1
        let refresh = refreshes
        let found = await phone.connection == .up ? currentSituation() : .notConnected
        // An answer that a later question has overtaken no longer counts.
        if isLookedAt, refresh == refreshes, found != situation {
            situation = found
        }
    }

    func retry() async {
        if phone.connection == .failed {
            situation = .loading
            phone.connect()
        }
        await refresh()
    }

    private func currentSituation() async -> WatchSituation {
        let key: WatchKey?
        do {
            key = try keys.load()
        } catch {
            return .unreachable
        }
        let keyRequestsBefore = keyRequests
        // The iPhone is asked even without a key: if it still shares with a key this watch has lost,
        // it drops those copies on hearing so.
        guard phone.isReachable, let reply = await phone.ask(.list(watchKey: key?.fingerprint ?? Data())) else {
            guard keys.deviceHasPasscode else { return .noPasscode }
            guard let key, phone.phoneState == .on(watchKey: key.fingerprint) else { return .off }
            return .unreachable
        }
        guard keys.deviceHasPasscode else { return .noPasscode }
        switch reply {
            case .off:
                if keyRequests == keyRequestsBefore {
                    // Nothing is sealed to this key any more.
                    keys.delete()
                }
                return .off
            case .phoneLocked:
                return .phoneLocked
            case .list(let copy):
                guard let opened = key?.open(copy, as: .list),
                      let items = try? JSONDecoder().decode([WatchListItem].self, from: opened), !items.isEmpty else {
                    return .empty
                }
                return .list(items)
            case .nothing, .entry:
                return .empty
        }
    }

    /// The entry, read from the iPhone now. Nil when the iPhone does not answer, no longer shares it,
    /// or hands out something that was not sealed to this watch as this entry.
    func entry(id: String) async -> WatchEntry? {
        guard isLookedAt, let key = try? keys.load(),
              case .entry(let copy) = await phone.ask(.entry(id: id, watchKey: key.fingerprint)),
              let opened = key.open(copy, as: .entry(id: id)),
              let entry = try? JSONDecoder().decode(WatchEntry.self, from: opened), entry.id == id else {
            return nil
        }
        return entry
    }

    /// The key pair is made here, when the iPhone asks for its public half while switching the watch on.
    func answer(_ request: PhoneRequest) -> WatchReply {
        switch request {
            case .publicKey:
                keyRequests += 1
                guard keys.deviceHasPasscode else { return .noPasscode }
                guard let key = try? keys.loadOrCreate() else { return .failed }
                return .publicKey(key.publicKey)
        }
    }
}
