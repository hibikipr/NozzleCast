import Foundation
import Testing
import NozzleCastShared
@testable import NozzleCast

/// The Print Status widget keeps a printer's last print when a save happens before the print
/// history is loaded, instead of dropping to a bare "Idle".
@MainActor
struct PrintStatusWidgetSnapshotTests {
    private func idlePrinter(job: String?) -> Printer {
        var printer = MockData.makePrinters()[0]
        printer.state = .idle
        printer.jobPhase = nil
        printer.jobFileName = job
        return printer
    }

    private func earlier(for printer: Printer, job: String?, active: Bool = false) -> PrintStatusSnapshot {
        PrintStatusSnapshot(
            printerID: PrintActivityAttributes.normalizedID(printer.name),
            printerName: printer.name,
            isActive: active,
            lastJobName: job,
            finishedAt: Date(timeIntervalSince1970: 1_000),
            lastOutcome: .completed
        )
    }

    @Test func noHistoryKeepsTheLastSavedPrint() {
        let printer = idlePrinter(job: "iPad Stand.3mf")
        let snapshot = AppStore.makePrintStatusSnapshots(printers: [printer], history: [], previous: [earlier(for: printer, job: "iPad Stand")])[0]
        #expect(snapshot.lastJobName == "iPad Stand")
        #expect(snapshot.lastOutcome == .completed)
        #expect(snapshot.finishedAt == Date(timeIntervalSince1970: 1_000))
    }

    @Test func noHistoryAndNoJobStillKeepsTheLastSavedPrint() {
        let printer = idlePrinter(job: nil)
        let snapshot = AppStore.makePrintStatusSnapshots(printers: [printer], history: [], previous: [earlier(for: printer, job: "iPad Stand")])[0]
        #expect(snapshot.lastJobName == "iPad Stand")
    }

    @Test func aDifferentJobOnThePrinterIsNotReplacedByTheOldOne() {
        let printer = idlePrinter(job: "Bloom Ring.3mf")
        let snapshot = AppStore.makePrintStatusSnapshots(printers: [printer], history: [], previous: [earlier(for: printer, job: "iPad Stand")])[0]
        #expect(snapshot.lastJobName == "Bloom Ring.3mf")
        #expect(snapshot.lastOutcome == nil)
    }

    @Test func aPrintThatWasRunningAtTheLastSaveIsNotCarried() {
        let printer = idlePrinter(job: "iPad Stand.3mf")
        let snapshot = AppStore.makePrintStatusSnapshots(printers: [printer], history: [], previous: [earlier(for: printer, job: "iPad Stand", active: true)])[0]
        #expect(snapshot.lastOutcome == nil)
    }

    @Test func jobNamesMatchWithoutTheirExtension() {
        #expect(AppStore.sameJobName("iPad Stand.gcode.3mf", "ipad stand"))
        #expect(AppStore.sameJobName("Bloom Ring.3mf", "Bloom Ring"))
        #expect(!AppStore.sameJobName("Bloom Ring.3mf", "iPad Stand"))
    }

    @Test func makePrintStatusSnapshotsPopulatesExtendedMetadata() {
        let printer = Printer(
            id: "bb-42",
            name: "Studio H2C",
            model: "H2C",
            state: .offline,
            nozzle: TemperatureReading(current: 25, target: 0),
            bed: TemperatureReading(current: 25, target: 0),
            lightOn: true,
            amsUnits: [],
            lacksDeveloperMode: true
        )

        let snapshot = AppStore.makePrintStatusSnapshots(printers: [printer], history: [])[0]
        #expect(snapshot.bambuddyPrinterID == 42)
        #expect(snapshot.isOffline == true)
        #expect(snapshot.lightOn == true)
        #expect(snapshot.lacksDeveloperMode == true)
    }

    @Test func snapshotDiffDetectsQueuePreheatAndRackChanges() {
        let baseStatus = PrintStatusSnapshot(printerID: "p1", printerName: "P1", queuePreheatStage: nil)
        let preheatingStatus = PrintStatusSnapshot(printerID: "p1", printerName: "P1", queuePreheatStage: "preheat")
        #expect(!AppStore.printStatusSnapshotsEquivalent([baseStatus], [preheatingStatus]))

        let regularAMS = PrinterAMSSnapshot(
            printerID: "p1",
            printerName: "P1",
            stateLabel: "Idle",
            isPrinting: false,
            amsUnits: [AMSUnitSnapshot(displayName: "AMS 1", isRack: false, trays: [])]
        )
        let rackAMS = PrinterAMSSnapshot(
            printerID: "p1",
            printerName: "P1",
            stateLabel: "Idle",
            isPrinting: false,
            amsUnits: [AMSUnitSnapshot(displayName: "AMS 1", isRack: true, trays: [])]
        )
        #expect(!AppStore.amsSnapshotsEqual([regularAMS], [rackAMS]))
    }

    @Test func makeAMSSnapshotsIncludesNormalizedPrinterID() {
        let printer = MockData.makePrinters()[0]
        let snapshots = AppStore.makeAMSSnapshots(printers: [printer], spools: [])
        #expect(!snapshots.isEmpty)
        #expect(snapshots[0].printerID == PrintActivityAttributes.normalizedID(printer.name))
    }

    @Test func handleOpenURLRoutesTabsScannerPrinterCameraAndSpool() {
        let store = AppStore(config: BambuddyConfig(), autoConnect: false)
        // BambuddyConfig() reads the Keychain, so on a machine with a configured server the store
        // starts with no printers. Load the demo printers so the test doesn't depend on that.
        store.loadMockData()
        let firstPrinter = store.printers[0]
        let normalized = PrintActivityAttributes.normalizedID(firstPrinter.name)

        store.handleOpenURL(URL(string: "nozzlecast://monitor")!)
        #expect(store.pendingDeepLinkTab == .monitor)

        store.handleOpenURL(URL(string: "nozzlecast://inventory")!)
        #expect(store.pendingDeepLinkTab == .inventory)

        store.handleOpenURL(URL(string: "nozzlecast://prints")!)
        #expect(store.pendingDeepLinkTab == .prints)

        store.handleOpenURL(URL(string: "nozzlecast://scan")!)
        #expect(store.pendingOpenScanner == true)

        store.handleOpenURL(URL(string: "nozzlecast://printer/\(normalized)")!)
        #expect(store.pendingDeepLinkPrinterID == firstPrinter.id)
        #expect(store.pendingOpenLiveCameraPrinterID == nil)

        store.pendingDeepLinkPrinterID = nil
        store.handleOpenURL(URL(string: "nozzlecast://camera/\(normalized)")!)
        #expect(store.pendingDeepLinkPrinterID == firstPrinter.id)
        #expect(store.pendingOpenLiveCameraPrinterID == firstPrinter.id)

        store.handleOpenURL(URL(string: "nozzlecast://spool/abc-123")!)
        #expect(store.pendingDeepLinkSpoolID == "abc-123")
    }
}
