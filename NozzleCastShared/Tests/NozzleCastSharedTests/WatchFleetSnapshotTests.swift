import Foundation
import Testing
@testable import NozzleCastShared

@Suite("WatchFleetSnapshot")
struct WatchFleetSnapshotTests {
    @Test("Round-trips WatchFleetSnapshot and prioritizes alert/printing printers")
    func roundTripAndPrimarySelection() {
        let idle = WatchPrinterSnapshot(
            id: "bb-1",
            name: "Idle A1",
            model: "A1",
            stateRaw: "idle",
            chamberLightOn: false,
            canControlPrint: false
        )
        let printing = WatchPrinterSnapshot(
            id: "bb-2",
            name: "Workshop X1C",
            model: "X1C",
            stateRaw: "printing",
            jobName: "Case.3mf",
            progress: 0.42,
            remainingSeconds: 1800,
            estimatedEndAt: Date(timeIntervalSince1970: 1_800_000_000),
            layerCurrent: 84,
            layerTotal: 200,
            nozzleTemp: 220,
            bedTemp: 60,
            chamberLightOn: true,
            canControlPrint: true
        )
        let snapshot = WatchFleetSnapshot(
            capturedAt: Date(timeIntervalSince1970: 1_799_998_200),
            printers: [idle, printing],
            todoCount: 2,
            queuedCount: 5
        )

        #expect(snapshot.primaryPrinter?.id == "bb-2")

        let data = WatchSnapshotStore.encode(snapshot)
        #expect(data != nil)
        let decoded = WatchSnapshotStore.decode(data!)
        #expect(decoded == snapshot)
    }

    @Test("Round-trips WatchActionCommand")
    func commandRoundTrip() throws {
        let command = WatchActionCommand(action: .pause, printerID: "bb-2")
        let encoded = try JSONEncoder().encode(command)
        let decoded = try JSONDecoder().decode(WatchActionCommand.self, from: encoded)
        #expect(decoded == command)
    }
}
