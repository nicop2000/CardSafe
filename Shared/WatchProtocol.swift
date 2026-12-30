import Foundation
#if canImport(WatchConnectivity)
import WatchConnectivity
#endif

/// What the iPhone tells the watch about itself without being asked, so the watch knows where it stands
/// while the iPhone is out of reach.
enum PhoneState: Codable, Equatable {
    case off
    /// Switched on for the watch key with this fingerprint.
    case on(watchKey: Data)
}

/// What the watch asks the iPhone for. Every request names the key the watch holds by its fingerprint,
/// which is empty when it holds none: an iPhone that shares with another key learns that way that its watch
/// has lost the key the copies were sealed to.
enum WatchRequest: Codable, Equatable {
    case list(watchKey: Data)
    case entry(id: String, watchKey: Data)

    var watchKey: Data {
        switch self {
            case .list(let watchKey), .entry(_, let watchKey): watchKey
        }
    }
}

enum PhoneReply: Codable, Equatable {
    /// Nothing is shared with the key the request named.
    case off
    case list(WatchCopy)
    case entry(WatchCopy)
    /// Switched on, but what was asked for is not there: no list yet, or an entry that is no longer shared.
    case nothing
    /// The iPhone is there but cannot read its keychain, as after a restart until it is unlocked once.
    case phoneLocked
}

/// What the iPhone asks the watch for.
enum PhoneRequest: Codable, Equatable {
    case publicKey
}

enum WatchReply: Codable, Equatable {
    case publicKey(Data)
    /// The watch has no passcode, so it cannot keep a key.
    case noPasscode
    case failed
}

/// How requests, replies and the iPhone's state travel between the two apps.
enum WatchWire {
    private static let field = "cardsafe"

    static func message<Value: Encodable>(_ value: Value) -> [String: Any] {
        guard let encoded = try? JSONEncoder().encode(value) else { return [:] }
        return [field: encoded]
    }

    static func decode<Value: Decodable>(_ type: Value.Type, from message: [String: Any]) -> Value? {
        (message[field] as? Data).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    #if canImport(WatchConnectivity)
    /// Nil when the other side did not answer, or not with a `Reply`.
    static func ask<Request: Encodable, Reply: Decodable>(
        _ request: Request, expecting reply: Reply.Type, over session: WCSession) async -> Reply? {
        await withCheckedContinuation { continuation in
            session.sendMessage(message(request)) { answer in
                continuation.resume(returning: decode(reply, from: answer))
            } errorHandler: { _ in
                continuation.resume(returning: nil)
            }
        }
    }
    #endif
}
