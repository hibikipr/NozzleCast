import Foundation
import NozzleCastShared
#if canImport(WatchConnectivity)
import WatchConnectivity
#endif

/// Bridges non-secret fleet snapshots and user-initiated watch commands over WatchConnectivity.
/// Never sends credentials, server URLs, API keys, or relay tokens to the watch.
@MainActor
final class WatchSyncManager: NSObject {
    static let shared = WatchSyncManager()

    private weak var store: AppStore?
    #if canImport(WatchConnectivity)
    private var session: WCSession?
    #endif

    private override init() {
        super.init()
    }

    func attach(to store: AppStore) {
        self.store = store
        #if canImport(WatchConnectivity)
        guard WCSession.isSupported() else { return }
        let wc = WCSession.default
        wc.delegate = self
        if wc.activationState != .activated {
            wc.activate()
        }
        session = wc
        #endif
    }

    func push(snapshot: WatchFleetSnapshot) {
        WatchSnapshotStore.save(snapshot)
        #if canImport(WatchConnectivity)
        guard let session, session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else {
            return
        }
        guard let data = WatchSnapshotStore.encode(snapshot) else { return }
        try? session.updateApplicationContext([WatchSnapshotStore.contextKey: data])
        #endif
    }

    fileprivate func handle(command: WatchActionCommand) async -> WatchFleetSnapshot? {
        guard let store else { return nil }
        switch command.action {
        case .pause, .resume:
            store.togglePause(command.printerID)
        case .toggleLight:
            store.toggleLight(command.printerID)
        case .clearPlate:
            store.clearPlate(command.printerID)
        case .refresh:
            await store.refreshFromUser()
        }
        let snapshot = store.makeWatchFleetSnapshot()
        push(snapshot: snapshot)
        return snapshot
    }
}

#if canImport(WatchConnectivity)
extension WatchSyncManager: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        Task { @MainActor in
            if let store = WatchSyncManager.shared.store {
                WatchSyncManager.shared.push(snapshot: store.makeWatchFleetSnapshot())
            }
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard let raw = message["command"] as? Data,
              let command = try? JSONDecoder().decode(WatchActionCommand.self, from: raw)
        else {
            replyHandler(["ok": false])
            return
        }
        nonisolated struct ReplyBox: @unchecked Sendable {
            let call: ([String: Any]) -> Void
        }
        let reply = ReplyBox(call: replyHandler)
        Task { @MainActor in
            if let updated = await WatchSyncManager.shared.handle(command: command),
               let encoded = WatchSnapshotStore.encode(updated) {
                reply.call(["ok": true, WatchSnapshotStore.contextKey: encoded])
            } else {
                reply.call(["ok": false])
            }
        }
    }
}
#endif
