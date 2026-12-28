import Foundation
import WatchConnectivity

/// The connection to the app on the iPhone.
@MainActor
final class PhoneSessionLink: NSObject, PhoneLink {
    /// Answers what the iPhone asks.
    var answer: ((PhoneRequest) -> WatchReply)?
    /// Called when the iPhone comes into reach, goes out of it, or says something new about itself.
    var onChange: (() -> Void)?
    private let session = WCSession.default
    private var didFail = false

    override init() {
        super.init()
        session.delegate = self
        connect()
    }

    func connect() {
        didFail = false
        session.activate()
    }

    var connection: PhoneConnection {
        guard session.activationState != .activated else { return .up }
        return didFail ? .failed : .starting
    }

    var isReachable: Bool {
        connection == .up && session.isReachable
    }

    var phoneState: PhoneState? {
        WatchWire.decode(PhoneState.self, from: session.receivedApplicationContext)
    }

    func ask(_ request: WatchRequest) async -> PhoneReply? {
        await WatchWire.ask(request, expecting: PhoneReply.self, over: session)
    }
}

extension PhoneSessionLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            didFail = activationState != .activated
            onChange?()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in onChange?() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in onChange?() }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        let request = WatchWire.decode(PhoneRequest.self, from: message)
        Task { @MainActor in
            // The iPhone says itself, through its context, once it shares with the key it is given here.
            replyHandler(request.flatMap { answer?($0) }.map(WatchWire.message) ?? [:])
        }
    }
}
