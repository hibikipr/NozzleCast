import AppIntents
import WidgetKit
import NozzleCastShared

// MARK: - Shared Widget Refresh

struct RefreshWidgetsIntent: AppIntent {
    static var title: LocalizedStringResource { "Refresh NozzleCast Widgets" }
    static var isDiscoverable: Bool { false }

    func perform() async throws -> some IntentResult {
        _ = try? await WidgetBambuddyClient.shared.refreshSnapshots()
        WidgetCenter.shared.reloadTimelines(ofKind: "PrintStatusWidget")
        WidgetCenter.shared.reloadTimelines(ofKind: "AMSWidget")
        WidgetCenter.shared.reloadTimelines(ofKind: "FilamentStockWidget")
        ControlCenter.shared.reloadAllControls()
        return .result()
    }
}

// MARK: - Widget Quick Controls

struct WidgetToggleChamberLightIntent: AppIntent {
    static var title: LocalizedStringResource { "Toggle Chamber Light" }
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Printer ID")
    var printerID: String

    @Parameter(title: "Turn On")
    var turnOn: Bool

    init() {
        self.printerID = ""
        self.turnOn = true
    }

    init(printerID: String, turnOn: Bool) {
        self.printerID = printerID
        self.turnOn = turnOn
    }

    func perform() async throws -> some IntentResult {
        let snapshots = PrintStatusWidgetStore.load()
        if let bbID = snapshots.first(where: { $0.printerID == printerID })?.bambuddyPrinterID {
            try? await WidgetBambuddyClient.shared.setChamberLight(printerID: bbID, on: turnOn)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: "PrintStatusWidget")
        ControlCenter.shared.reloadAllControls()
        return .result()
    }
}

struct WidgetPauseResumeIntent: AppIntent {
    static var title: LocalizedStringResource { "Pause or Resume Print" }
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Printer ID")
    var printerID: String

    @Parameter(title: "Pause")
    var shouldPause: Bool

    init() {
        self.printerID = ""
        self.shouldPause = true
    }

    init(printerID: String, shouldPause: Bool) {
        self.printerID = printerID
        self.shouldPause = shouldPause
    }

    func perform() async throws -> some IntentResult {
        let snapshots = PrintStatusWidgetStore.load()
        if let snap = snapshots.first(where: { $0.printerID == printerID }),
           snap.lacksDeveloperMode != true,
           let bbID = snap.bambuddyPrinterID {
            try? await WidgetBambuddyClient.shared.setPrintPaused(printerID: bbID, pause: shouldPause)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: "PrintStatusWidget")
        return .result()
    }
}

// MARK: - Control Center Open-App Intents

struct OpenScanFromControlIntent: AppIntent {
    static var title: LocalizedStringResource { "Scan Spool" }
    static var openAppWhenRun: Bool { true }
    static var isDiscoverable: Bool { false }

    func perform() async throws -> some IntentResult & OpensIntent {
        guard let url = URL(string: "nozzlecast://scan") else {
            return .result(opensIntent: OpenURLIntent(URL(string: "nozzlecast://inventory")!))
        }
        return .result(opensIntent: OpenURLIntent(url))
    }
}

struct OpenCameraFromControlIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Live Camera" }
    static var openAppWhenRun: Bool { true }
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Printer")
    var printer: PrintStatusPrinterEntity?

    init() { self.printer = nil }
    init(printer: PrintStatusPrinterEntity?) { self.printer = printer }

    func perform() async throws -> some IntentResult & OpensIntent {
        let targetID = printer?.id
            ?? PrintStatusSnapshot.pick(PrintStatusWidgetStore.load(), printerID: nil)?.printerID
        let urlString = targetID.map { "nozzlecast://camera/\($0)" } ?? "nozzlecast://monitor"
        let url = URL(string: urlString) ?? URL(string: "nozzlecast://monitor")!
        return .result(opensIntent: OpenURLIntent(url))
    }
}
