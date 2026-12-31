import Foundation
import NozzleCastShared
import Observation
import WatchConnectivity
import WidgetKit

@Observable
final class WatchSessionStore: NSObject {
    private(set) var snapshot: WatchFleetSnapshot
    private(set) var isSending = false
    var statusMessage: String?

    override init() {
        snapshot = WatchSnapshotStore.load() ?? WatchFleetSnapshot(printers: [])
        super.init()
        if WCSession.isSupported() {
            let wc = WCSession.default
            wc.delegate = self
            wc.activate()
        }
    }

    func send(_ action: WatchActionCommand.Action, printerID: String = "") {
        guard WCSession.isSupported() else { return }
        let wc = WCSession.default
        guard wc.isReachable else {
            statusMessage = "Open NozzleCast on iPhone."
            return
        }
        let command = WatchActionCommand(action: action, printerID: printerID)
        guard let encoded = try? JSONEncoder().encode(command) else { return }
        isSending = true
        statusMessage = nil
        wc.sendMessage(["command": encoded], replyHandler: { [weak self] reply in
            Task { @MainActor in
                guard let self else { return }
                self.isSending = false
                if let data = reply[WatchSnapshotStore.contextKey] as? Data,
                   let updated = WatchSnapshotStore.decode(data) {
                    self.apply(updated)
                }
            }
        }, errorHandler: { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSending = false
                self.statusMessage = "Couldn't reach iPhone."
            }
        })
    }

    fileprivate func apply(_ next: WatchFleetSnapshot) {
        snapshot = next
        WatchSnapshotStore.save(next)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

extension WatchSessionStore: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated,
              let data = session.receivedApplicationContext[WatchSnapshotStore.contextKey] as? Data,
              let decoded = WatchSnapshotStore.decode(data)
        else { return }
        Task { @MainActor in
            self.apply(decoded)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext[WatchSnapshotStore.contextKey] as? Data,
              let decoded = WatchSnapshotStore.decode(data)
        else { return }
        Task { @MainActor in
            self.apply(decoded)
        }
    }
}
