import Combine
import WatchConnectivity

@MainActor final class WatchReceiver: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var latest = WatchSnapshotStore.load()
    @Published private var activating = false
    private var needsRefresh = false
    private var lastRequest: Date?

    func start() {
        needsRefresh = true
        activate()
        requestIfNeeded()
    }

    private func activate() {
        let session = WCSession.default
        if session.delegate !== self { session.delegate = self }
        if session.activationState == .activated {
            receive(session.receivedApplicationContext[WatchSnapshot.transferKey] as? Data)
        } else if !activating {
            activating = true
            session.activate()
        }
    }

    /// Keep SwiftUI's .watchConnectivity background task alive until WCSession has drained
    /// its serial delegate queue, including when watchOS launched us to handle a transfer.
    func handleBackgroundTransfer() async {
        activate()
        let session = WCSession.default
        let ready = $activating.combineLatest(session.publisher(for: \.hasContentPending))
            .receive(on: DispatchQueue.main)
            .first { starting, pending in
                !starting && (!pending || session.activationState != .activated)
            }
        for await _ in ready.values { return }
    }

    private func receive(_ data: Data?) {
        guard let data, let snapshot = WatchSnapshot.decode(data),
              WatchSnapshotStore.save(snapshot) else { return }
        latest = snapshot
    }

    // A first launch or missed day rollover may leave the watch without a current context.
    // Only request a fresh reading on foreground use, never on each background transfer.
    private func requestIfNeeded() {
        let session = WCSession.default
        guard needsRefresh, session.activationState == .activated, session.isReachable else { return }
        needsRefresh = false
        let now = Date()
        if let latest, latest.current(at: now) != nil,
           now.timeIntervalSince(latest.sentAt) < WatchSnapshot.refreshInterval { return }
        if let lastRequest, now.timeIntervalSince(lastRequest) < 60 { return }
        lastRequest = now
        session.sendMessageData(WatchSnapshot.request, replyHandler: { data in
            DispatchQueue.main.async { self.receive(data) }
        }, errorHandler: { _ in
            // Automatic context delivery remains active if the phone became unavailable.
        })
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        DispatchQueue.main.async {
            self.activating = false
            guard state == .activated else { return }
            self.receive(WCSession.default.receivedApplicationContext[WatchSnapshot.transferKey] as? Data)
            self.requestIfNeeded()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.requestIfNeeded() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let data = applicationContext[WatchSnapshot.transferKey] as? Data
        DispatchQueue.main.async { self.receive(data) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        let data = userInfo[WatchSnapshot.transferKey] as? Data
        DispatchQueue.main.async { self.receive(data) }
    }
}
