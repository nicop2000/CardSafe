#if os(iOS)
import Foundation
import WatchConnectivity

/// The connection to the watch app. It is made when the app starts, also when the system starts the app
/// in the background because the watch asks for something.
@MainActor
final class WatchSessionLink: NSObject, WatchLink {
    var answer: ((WatchRequest) -> PhoneReply?)?
    private let session: WCSession? = WCSession.isSupported() ? .default : nil
    /// What could not be sent because the session was not up yet.
    private var unpublished: PhoneState?

    override init() {
        super.init()
        session?.delegate = self
        session?.activate()
    }

    var isSupported: Bool { session != nil }

    var obstacle: WatchLinkObstacle? {
        guard let session, session.activationState == .activated, session.isPaired else { return .noWatch }
        guard session.isWatchAppInstalled else { return .noWatchApp }
        return session.isReachable ? nil : .notInReach
    }

    func askWatch(_ request: PhoneRequest) async -> WatchReply? {
        guard let session else { return nil }
        return await WatchWire.ask(request, expecting: WatchReply.self, over: session)
    }

    func publish(_ state: PhoneState) {
        // Without the watch app there is nobody to tell. It is told once it is there.
        guard let session, session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else {
            unpublished = state
            return
        }
        unpublished = nil
        do {
            try session.updateApplicationContext(WatchWire.message(state))
        } catch {
            print("Could not tell the watch whether it is switched on: \(error)")
        }
    }

    private func publishWhatIsLeft() {
        if let unpublished {
            publish(unpublished)
        }
    }
}

extension WatchSessionLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in publishWhatIsLeft() }
    }

    /// Called when a watch is paired or the watch app is installed.
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in publishWhatIsLeft() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// Another watch has taken over. The session is started again for it.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        let request = WatchWire.decode(WatchRequest.self, from: message)
        Task { @MainActor in
            // An empty reply is no answer to the watch, which then takes the iPhone as out of reach for now.
            replyHandler(request.flatMap { answer?($0) }.map(WatchWire.message) ?? [:])
        }
    }
}
#endif
