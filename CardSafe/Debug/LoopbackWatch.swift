#if DEBUG
import Foundation

/// A watch that lives in this process, with the app a real watch runs and a key store in memory.
/// A simulator cannot pair a watch, so this is what a UI test switches on, and what the unit tests read with.
/// Everything between the two sides goes through the same encoding as between two devices.
@MainActor
final class LoopbackWatch: WatchLink, PhoneLink {
    final class Keys: WatchKeyStoring {
        var deviceHasPasscode = true
        var key: WatchKey?

        func load() -> WatchKey? { key }

        func loadOrCreate() throws -> WatchKey {
            if let key { return key }
            let made = try WatchKey()
            key = made
            return made
        }

        func delete() { key = nil }
    }

    static let launchArgument = "--watch-in-reach"

    let keys = Keys()
    private(set) lazy var client = WatchClient(keys: keys, phone: self)
    var obstacle: WatchLinkObstacle?
    var answer: ((WatchRequest) -> PhoneReply?)?
    private(set) var phoneState: PhoneState?

    var isSupported: Bool { true }
    var connection: PhoneConnection { .up }
    var isReachable: Bool { obstacle == nil }

    func connect() {}

    func askWatch(_ request: PhoneRequest) async -> WatchReply? {
        guard isReachable, let request = Self.sent(request) else { return nil }
        return Self.sent(client.answer(request))
    }

    func publish(_ state: PhoneState) {
        phoneState = Self.sent(state)
    }

    func ask(_ request: WatchRequest) async -> PhoneReply? {
        guard isReachable, let request = Self.sent(request) else { return nil }
        return answer?(request).flatMap(Self.sent)
    }

    private static func sent<Value: Codable>(_ value: Value) -> Value? {
        WatchWire.decode(Value.self, from: WatchWire.message(value))
    }
}
#endif
