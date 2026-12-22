import AppIntents
import SwiftUI
import WidgetKit
import NozzleCastShared

// MARK: - Scan Spool Control

struct ScanSpoolControl: ControlWidget {
    static let kind = "com.victormanuel.NozzleCast.ScanSpoolControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenScanFromControlIntent()) {
                Label("Scan Spool", systemImage: "barcode.viewfinder")
            }
        }
        .displayName("Scan Spool")
        .description("Open NozzleCast's filament barcode and label scanner.")
    }
}

// MARK: - Chamber Light Control

struct ChamberLightControlConfiguration: ControlConfigurationIntent {
    static var title: LocalizedStringResource { "Chamber Light" }
    static var description: IntentDescription { IntentDescription("Toggle a printer's chamber light.") }

    @Parameter(title: "Printer", description: "Leave empty for the primary printer.")
    var printer: PrintStatusPrinterEntity?

    init() { self.printer = nil }
    init(printer: PrintStatusPrinterEntity?) { self.printer = printer }
}

struct ChamberLightControlState {
    var printer: PrintStatusPrinterEntity?
    var printerName: String
    var isOn: Bool
}

struct ChamberLightControlProvider: AppIntentControlValueProvider {
    func previewValue(configuration: ChamberLightControlConfiguration) -> ChamberLightControlState {
        ChamberLightControlState(
            printer: configuration.printer,
            printerName: configuration.printer?.printerName ?? String(localized: "Printer"),
            isOn: true
        )
    }

    func currentValue(configuration: ChamberLightControlConfiguration) async throws -> ChamberLightControlState {
        let picked = PrintStatusSnapshot.pick(PrintStatusWidgetStore.load(), printerID: configuration.printer?.id)
        return ChamberLightControlState(
            printer: configuration.printer,
            printerName: picked?.printerName ?? configuration.printer?.printerName ?? String(localized: "Printer"),
            isOn: picked?.lightOn ?? false
        )
    }
}

struct SetControlChamberLightIntent: SetValueIntent {
    static var title: LocalizedStringResource { "Set Chamber Light" }
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Printer")
    var printer: PrintStatusPrinterEntity?

    @Parameter(title: "Light On")
    var value: Bool

    init() {
        self.printer = nil
        self.value = false
    }

    init(printer: PrintStatusPrinterEntity?, value: Bool = false) {
        self.printer = printer
        self.value = value
    }

    func perform() async throws -> some IntentResult {
        if let picked = PrintStatusSnapshot.pick(PrintStatusWidgetStore.load(), printerID: printer?.id),
           let bbID = picked.bambuddyPrinterID {
            try? await WidgetBambuddyClient.shared.setChamberLight(printerID: bbID, on: value)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: "PrintStatusWidget")
        ControlCenter.shared.reloadAllControls()
        return .result()
    }
}

struct ChamberLightControl: ControlWidget {
    static let kind = "com.victormanuel.NozzleCast.ChamberLightControl"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(
            kind: Self.kind,
            provider: ChamberLightControlProvider()
        ) { value in
            ControlWidgetToggle(
                value.printerName,
                isOn: value.isOn,
                action: SetControlChamberLightIntent(printer: value.printer)
            ) { isOn in
                Label(
                    isOn ? "Light On" : "Light Off",
                    systemImage: isOn ? "lightbulb.fill" : "lightbulb"
                )
            }
        }
        .displayName("Chamber Light")
        .description("Toggle your printer's chamber light from Control Center or Lock Screen.")
    }
}

// MARK: - Live Camera Control

struct LiveCameraControlConfiguration: ControlConfigurationIntent {
    static var title: LocalizedStringResource { "Live Camera" }
    static var description: IntentDescription { IntentDescription("Open a printer's live camera stream.") }

    @Parameter(title: "Printer", description: "Leave empty for the primary printer.")
    var printer: PrintStatusPrinterEntity?

    init() { self.printer = nil }
    init(printer: PrintStatusPrinterEntity?) { self.printer = printer }
}

struct LiveCameraControlState {
    var printer: PrintStatusPrinterEntity?
    var printerName: String
}

struct LiveCameraControlProvider: AppIntentControlValueProvider {
    func previewValue(configuration: LiveCameraControlConfiguration) -> LiveCameraControlState {
        LiveCameraControlState(
            printer: configuration.printer,
            printerName: configuration.printer?.printerName ?? String(localized: "Live Camera")
        )
    }

    func currentValue(configuration: LiveCameraControlConfiguration) async throws -> LiveCameraControlState {
        let picked = PrintStatusSnapshot.pick(PrintStatusWidgetStore.load(), printerID: configuration.printer?.id)
        return LiveCameraControlState(
            printer: configuration.printer,
            printerName: picked?.printerName ?? configuration.printer?.printerName ?? String(localized: "Live Camera")
        )
    }
}

struct LiveCameraControl: ControlWidget {
    static let kind = "com.victormanuel.NozzleCast.LiveCameraControl"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(
            kind: Self.kind,
            provider: LiveCameraControlProvider()
        ) { value in
            ControlWidgetButton(action: OpenCameraFromControlIntent(printer: value.printer)) {
                Label(value.printerName, systemImage: "video.fill")
            }
        }
        .displayName("Live Camera")
        .description("Jump straight to a printer's live camera feed.")
    }
}
