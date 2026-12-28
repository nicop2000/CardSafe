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

    override init() {
        super.init()
        session.delegate = self
        session.activate()
    }

    /// Before the session is up nothing is known about the iPhone yet.
    var isStarted: Bool {
        session.activationState == .activated
    }

    var isReachable: Bool {
        isStarted && session.isReachable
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
        Task { @MainActor in onChange?() }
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
            replyHandler(request.flatMap { answer?($0) }.map(WatchWire.message) ?? [:])
            // The iPhone has just asked for the key, so what it shares is about to change.
            onChange?()
        }
    }
}
