import UIKit
import WatchConnectivity

/// The phone is the single writer. A watch receives only a replaceable day summary.
@MainActor final class PhoneWatchSession: NSObject, WCSessionDelegate {
    static let shared = PhoneWatchSession()

    private var activating = false
    private var latest: WatchSnapshot?

    func start() {
        guard Acknowledgments.isAccepted, WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.delegate !== self { session.delegate = self }
        if session.activationState == .activated {
            sendLatest()
        } else if session.activationState == .notActivated, !activating {
            activating = true
            session.activate()
        }
    }

    func publish(_ day: AinsiDaySnapshot) {
        guard Acknowledgments.isAccepted else { return }
        latest = WatchSnapshot(day: day)
        start()
    }

    private var today: WatchSnapshot? {
        guard Acknowledgments.isAccepted else { return nil }
        let snapshot = latest ?? AinsiWidgetStore.load().map { WatchSnapshot(day: $0) }
        guard snapshot?.current(at: .now) != nil else { return nil }
        return snapshot
    }

    private func sendLatest() {
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let snapshot = today else { return }

        // applicationContext is scoped to the selected watch and survives phone relaunches.
        let key = WatchSnapshot.transferKey
        if let prior = session.applicationContext[key] as? Data,
           WatchSnapshot.decode(prior)?.day == snapshot.day { return }
        guard let data = snapshot.data else { return }
        let payload = [key: data]
        do {
            try session.updateApplicationContext(payload)
        } catch {
            // Keep the latest day in memory for the next publish or session transition.
            return
        }

        guard session.isComplicationEnabled, session.remainingComplicationUserInfoTransfers > 0 else { return }
        // A new transfer only demotes the previous one. Drop superseded summaries while offline.
        for transfer in session.outstandingUserInfoTransfers where transfer.userInfo[key] != nil {
            transfer.cancel()
        }
        session.transferCurrentComplicationUserInfo(payload)
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        DispatchQueue.main.async {
            self.activating = false
            if state == .activated { self.sendLatest() }
        }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.sendLatest() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        DispatchQueue.main.async { self.start() }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data,
                             replyHandler: @escaping (Data) -> Void) {
        DispatchQueue.main.async {
            let session = WCSession.default
            guard Acknowledgments.isAccepted, messageData == WatchSnapshot.request, session.activationState == .activated,
                  session.isPaired, session.isWatchAppInstalled else { return replyHandler(Data()) }
            // The watch may wake a locked phone. Avoid opening the protected diary until unlocked.
            if UIApplication.shared.isProtectedDataAvailable {
                Diary.live.publishWidget()
            }
            replyHandler(self.today?.data ?? Data())
        }
    }
}
