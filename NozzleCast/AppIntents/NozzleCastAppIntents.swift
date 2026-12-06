import AppIntents
import Foundation
import SwiftUI

// MARK: - Shared AppEnum

enum PrintVerdictOption: String, AppEnum, Sendable {
    case good
    case reject

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Print Outcome")

    static let caseDisplayRepresentations: [PrintVerdictOption: DisplayRepresentation] = [
        .good: DisplayRepresentation(title: "Good", subtitle: "Printed cleanly", image: .init(systemName: "hand.thumbsup.fill")),
        .reject: DisplayRepresentation(title: "Reject", subtitle: "Failed or defective", image: .init(systemName: "hand.thumbsdown.fill")),
    ]

    var verdict: PrintVerdict {
        switch self {
        case .good: .good
        case .reject: .reject
        }
    }
}

// MARK: - Read & Glance Intents

struct GetPrintStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Print Status"
    static let description = IntentDescription(
        "Check live progress, remaining time, layers, and temperatures for your 3D printers.",
        categoryName: "Monitoring"
    )

    @Parameter(title: "Printer", description: "Leave empty to check all printers.")
    var printer: NozzleCastPrinterEntity?

    @Dependency
    var store: AppStore

    static var parameterSummary: some ParameterSummary {
        Summary("Check print status for \(\.$printer)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        await store.ensureLoadedForIntent()

        let printerID = printer?.id
        let snapshot: PrintStatusSnippetSnapshot = await MainActor.run {
            let targets: [Printer]
            if let printerID, let found = store.printer(printerID) {
                targets = [found]
            } else {
                targets = store.printers
            }

            let summaries = targets.map { p in
                let layerText: String? = if let c = p.currentLayer, let t = p.totalLayers, t > 0 {
                    "\(c)/\(t)"
                } else {
                    nil
                }
                return PrintStatusSnippetSnapshot.PrinterSummary(
                    id: p.id,
                    name: p.name,
                    model: p.model,
                    status: p.state.label,
                    stateRaw: p.state.rawValue,
                    jobName: p.jobFileName,
                    progress: p.progress,
                    etaText: p.etaDescription,
                    layerText: layerText,
                    stageDetail: p.stageDetail,
                    nozzleTempC: p.nozzle.current,
                    bedTempC: p.bed.current,
                    warningCount: p.hmsErrors.filter { $0.level == .error || $0.level == .warning }.count
                )
            }

            let title = printerID != nil
                ? (targets.first?.name ?? "Printer Status")
                : "Fleet Status"
            return PrintStatusSnippetSnapshot(
                title: title,
                printers: summaries,
                isSinglePrinter: printerID != nil && summaries.count == 1
            )
        }

        let dialogText = Self.spokenSummary(for: snapshot)
        return .result(
            dialog: IntentDialog(stringLiteral: dialogText),
            view: PrintStatusSnippetView(snapshot: snapshot)
        )
    }

    private static func spokenSummary(for snapshot: PrintStatusSnippetSnapshot) -> String {
        guard !snapshot.printers.isEmpty else {
            return String(localized: "There are no printers configured in NozzleCast right now.")
        }
        if snapshot.isSinglePrinter, let p = snapshot.printers.first {
            if let job = p.jobName, let progress = p.progress {
                let pct = Int((progress * 100).rounded())
                if let eta = p.etaText {
                    return String(localized: "\(p.name) is \(p.status.localizedLowercase) \(job) at \(pct) percent, with \(eta) remaining.")
                }
                return String(localized: "\(p.name) is \(p.status.localizedLowercase) \(job) at \(pct) percent.")
            }
            return String(localized: "\(p.name) is \(p.status.localizedLowercase). Nozzle \(p.nozzleTempC) degrees, bed \(p.bedTempC) degrees.")
        }

        let printing = snapshot.printers.filter { $0.stateRaw == "printing" }
        if printing.isEmpty {
            let names = snapshot.printers.map {
                String(
                    localized: "\($0.name) is \($0.status.localizedLowercase)",
                    comment: "Spoken fragment: printer name and its status, e.g. 'Garage A1 is idle'")
            }.prefix(3).joined(separator: ", ")
            return String(localized: "Nothing is currently printing. \(names).")
        }
        let details = printing.prefix(3).map { p in
            let pct = p.progress.map { "\(Int(($0 * 100).rounded()))%" } ?? p.status.localizedLowercase
            if let eta = p.etaText {
                return String(localized: "\(p.name) at \(pct) with \(eta) left", comment: "Spoken fragment: printer name, progress, and time remaining")
            }
            return String(localized: "\(p.name) at \(pct)", comment: "Spoken fragment: printer name and progress")
        }.joined(separator: "; ")
        return String(localized: "\(printing.count) printing: \(details).")
    }
}

struct FindFilamentIntent: AppIntent {
    static let title: LocalizedStringResource = "Find Filament Spools"
    static let description = IntentDescription(
        "Search your filament inventory by material, color, brand, or low stock.",
        categoryName: "Inventory"
    )

    @Parameter(title: "Material")
    var material: String?

    @Parameter(title: "Color")
    var color: String?

    @Parameter(title: "Brand")
    var brand: String?

    @Parameter(title: "Low Stock Only", default: false)
    var lowStockOnly: Bool

    @Dependency
    var store: AppStore

    static var parameterSummary: some ParameterSummary {
        Summary("Find \(\.$material) filament in \(\.$color)") {
            \.$brand
            \.$lowStockOnly
        }
    }

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        await store.ensureLoadedForIntent()

        let matches = await MainActor.run {
            let entities = SpoolEntityQuery.entities(in: store)
            return NozzleCastEntityMatcher.filterSpools(
                entities,
                material: material,
                color: color,
                brand: brand,
                lowStockOnly: lowStockOnly
            )
        }

        let heading: String = if lowStockOnly {
            String(localized: "Low Stock Filament")
        } else {
            String(localized: "Filament Inventory")
        }

        let rows = matches.prefix(5).map { entity in
            FilamentSearchSnippetSnapshot.Row(
                id: entity.id,
                brand: entity.brand,
                materialWithSubtype: entity.materialWithSubtype,
                colorName: entity.colorName,
                colorHex: entity.colorHex,
                remainingGrams: entity.remainingGrams,
                remainingPercent: entity.remainingPercent,
                isLowStock: entity.isLowStock,
                location: entity.locationDescription
            )
        }

        let snapshot = FilamentSearchSnippetSnapshot(
            heading: heading,
            totalCount: matches.count,
            rows: rows
        )

        let dialog: String
        if let first = matches.first {
            if matches.count == 1 {
                dialog = String(localized: "You have 1 matching spool: \(first.brand) \(first.materialWithSubtype) in \(first.colorName) with \(first.remainingGrams) grams remaining, \(first.locationDescription).")
            } else {
                dialog = String(localized: "Found \(matches.count) matching spools, including \(first.brand) \(first.colorName) \(first.materialWithSubtype) with \(first.remainingGrams) grams left.")
            }
        } else {
            dialog = lowStockOnly
                ? String(localized: "None of your filament spools are running low right now.")
                : String(localized: "No matching filament spools were found in your inventory.")
        }

        return .result(
            dialog: IntentDialog(stringLiteral: dialog),
            view: FilamentSearchSnippetView(snapshot: snapshot)
        )
    }
}

struct CheckPrinterAlertsIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Printer Warnings & Maintenance"
    static let description = IntentDescription(
        "Check active HMS errors, print alerts, and overdue maintenance tasks.",
        categoryName: "Monitoring"
    )

    @Parameter(title: "Printer", description: "Leave empty to check all printers.")
    var printer: NozzleCastPrinterEntity?

    @Dependency
    var store: AppStore

    static var parameterSummary: some ParameterSummary {
        Summary("Check warnings and maintenance for \(\.$printer)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        await store.ensureLoadedForIntent()

        let printerID = printer?.id
        let snapshot: PrinterAlertsSnippetSnapshot = await MainActor.run {
            let targets: [Printer]
            if let printerID, let found = store.printer(printerID) {
                targets = [found]
            } else {
                targets = store.printers
            }

            var rows: [PrinterAlertsSnippetSnapshot.AlertRow] = []
            for p in targets {
                for err in p.hmsErrors where err.level == .error || err.level == .warning {
                    rows.append(
                        PrinterAlertsSnippetSnapshot.AlertRow(
                            id: "hms-\(p.id)-\(err.id)",
                            printerName: p.name,
                            title: err.displayCode,
                            detail: err.description ?? String(localized: "Printer warning"),
                            isCritical: err.level == .error
                        )
                    )
                }
                for task in p.maintenanceTasks where task.isDue || task.isWarning {
                    let detail = task.isDue
                        ? String(localized: "Maintenance due now")
                        : String(localized: "Maintenance coming due soon")
                    rows.append(
                        PrinterAlertsSnippetSnapshot.AlertRow(
                            id: "maint-\(p.id)-\(task.id)",
                            printerName: p.name,
                            title: task.name,
                            detail: detail,
                            isCritical: false
                        )
                    )
                }
            }

            let heading = printerID != nil
                ? String(localized: "\(targets.first?.name ?? String(localized: "Printer", comment: "Fallback name for a printer with no known name")) Alerts")
                : String(localized: "Warnings & Maintenance")
            return PrinterAlertsSnippetSnapshot(heading: heading, rows: rows)
        }

        let dialog: String
        if snapshot.rows.isEmpty {
            dialog = String(localized: "All checked printers look healthy with no active warnings or due maintenance.")
        } else if let first = snapshot.rows.first {
            dialog = String(localized: "There are \(snapshot.rows.count) items to check, starting with \(first.printerName): \(first.title).")
        } else {
            dialog = String(localized: "No active alerts.")
        }

        return .result(
            dialog: IntentDialog(stringLiteral: dialog),
            view: PrinterAlertsSnippetView(snapshot: snapshot)
        )
    }
}

struct GetPrintQueueIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Print Queue"
    static let description = IntentDescription(
        "Check upcoming jobs waiting in Bambuddy's print queue.",
        categoryName: "Queue"
    )

    @Dependency
    var store: AppStore

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        await store.ensureLoadedForIntent(includePrints: true)

        let snapshot: PrintQueueSnippetSnapshot = await MainActor.run {
            let rows = store.queue.map { item in
                let label: String
                if item.status == .printing {
                    label = String(localized: "Printing")
                } else if item.isStaged {
                    label = String(localized: "Staged")
                } else {
                    label = String(localized: "Queued")
                }
                return PrintQueueSnippetSnapshot.QueueRow(
                    id: item.id,
                    name: item.name,
                    destination: item.destination,
                    statusLabel: label,
                    waitingReason: item.waitingReason
                )
            }
            return PrintQueueSnippetSnapshot(
                heading: String(localized: "Print Queue"),
                totalCount: rows.count,
                rows: rows
            )
        }

        let dialog: String
        if let first = snapshot.rows.first {
            if snapshot.totalCount == 1 {
                dialog = String(localized: "There is 1 job in the queue: \(first.name) for \(first.destination).")
            } else {
                dialog = String(localized: "There are \(snapshot.totalCount) jobs in the queue. Next up is \(first.name) for \(first.destination).")
            }
        } else {
            dialog = String(localized: "Your print queue is empty.")
        }

        return .result(
            dialog: IntentDialog(stringLiteral: dialog),
            view: PrintQueueSnippetView(snapshot: snapshot)
        )
    }
}

// MARK: - Printer & Inventory Control Intents

struct ToggleChamberLightIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Chamber Light"
    static let description = IntentDescription(
        "Turn a printer's chamber light on or off.",
        categoryName: "Controls"
    )

    @Parameter(title: "Printer")
    var printer: NozzleCastPrinterEntity

    @Parameter(title: "State", description: "Leave unset to toggle.")
    var turnOn: Bool?

    @Dependency
    var store: AppStore

    static var parameterSummary: some ParameterSummary {
        Summary("Switch chamber light on \(\.$printer)") {
            \.$turnOn
        }
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        await store.ensureLoadedForIntent()

        let (printerName, targetState) = try await MainActor.run { () -> (String, Bool) in
            guard let live = store.printer(printer.id) else {
                throw NozzleCastIntentError.printerNotFound
            }
            return (live.name, turnOn ?? !live.lightOn)
        }

        let finalState = try await store.setChamberLightForIntent(printerID: printer.id, on: targetState)
        let dialog = finalState
            ? String(localized: "Turned on the chamber light on \(printerName).")
            : String(localized: "Turned off the chamber light on \(printerName).")
        return .result(dialog: IntentDialog(stringLiteral: dialog))
    }
}

struct PauseResumePrintIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause or Resume Print"
    static let description = IntentDescription(
        "Pause an active print or resume a paused print. Requires Developer LAN mode on the printer.",
        categoryName: "Controls"
    )

    @Parameter(title: "Printer")
    var printer: NozzleCastPrinterEntity

    @Dependency
    var store: AppStore

    static var parameterSummary: some ParameterSummary {
        Summary("Pause or resume \(\.$printer)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        await store.ensureLoadedForIntent()

        let (printerName, shouldPause, jobName) = try await MainActor.run { () -> (String, Bool, String?) in
            guard let live = store.printer(printer.id) else {
                throw NozzleCastIntentError.printerNotFound
            }
            if live.lacksDeveloperMode {
                throw NozzleCastIntentError.developerModeRequired(live.name)
            }
            switch live.state {
            case .printing:
                return (live.name, true, live.jobFileName)
            case .paused:
                return (live.name, false, live.jobFileName)
            default:
                throw NozzleCastIntentError.notPrintingOrPaused
            }
        }

        if shouldPause {
            let jobLabel = jobName ?? String(localized: "the current print")
            try await requestConfirmation(
                actionName: .continue,
                dialog: IntentDialog(stringLiteral: String(localized: "Pause \(printerName) while printing \(jobLabel)?"))
            )
        }

        try await store.setPauseStateForIntent(printerID: printer.id, pause: shouldPause)
        let dialog = shouldPause
            ? String(localized: "Paused \(printerName).")
            : String(localized: "Resumed \(printerName).")
        return .result(dialog: IntentDialog(stringLiteral: dialog))
    }
}

struct StopPrintIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Current Print"
    static let description = IntentDescription(
        "Cancel the active print on a printer after confirmation. Cannot be resumed.",
        categoryName: "Controls"
    )

    @Parameter(title: "Printer")
    var printer: NozzleCastPrinterEntity

    @Dependency
    var store: AppStore

    static var parameterSummary: some ParameterSummary {
        Summary("Stop print on \(\.$printer)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        await store.ensureLoadedForIntent()

        let (printerName, jobName) = try await MainActor.run { () -> (String, String?) in
            guard let live = store.printer(printer.id) else {
                throw NozzleCastIntentError.printerNotFound
            }
            if live.lacksDeveloperMode {
                throw NozzleCastIntentError.developerModeRequired(live.name)
            }
            guard live.state == .printing || live.state == .paused else {
                throw NozzleCastIntentError.notPrintingOrPaused
            }
            return (live.name, live.jobFileName)
        }

        let jobLabel = jobName ?? String(localized: "the current job")
        try await requestConfirmation(
            actionName: .continue,
            dialog: IntentDialog(stringLiteral: String(localized: "Stop and cancel \(jobLabel) on \(printerName)? This can't be resumed."))
        )

        try await store.stopPrintForIntent(printerID: printer.id)
        return .result(dialog: IntentDialog(stringLiteral: String(localized: "Stopped the print on \(printerName).")))
    }
}

struct MarkPlateClearIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark Build Plate Clear"
    static let description = IntentDescription(
        "Confirm a printer's build plate is empty so Bambuddy can dispatch queued prints.",
        categoryName: "Queue"
    )

    @Parameter(title: "Printer")
    var printer: NozzleCastPrinterEntity

    @Dependency
    var store: AppStore

    static var parameterSummary: some ParameterSummary {
        Summary("Mark plate clear on \(\.$printer)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        await store.ensureLoadedForIntent()
        let printerName = try await MainActor.run { () -> String in
            guard let live = store.printer(printer.id) else {
                throw NozzleCastIntentError.printerNotFound
            }
            return live.name
        }

        try await store.clearPlateForIntent(printerID: printer.id)
        return .result(dialog: IntentDialog(stringLiteral: String(localized: "Marked \(printerName)'s build plate as clear.")))
    }
}

struct RateLastPrintIntent: AppIntent {
    static let title: LocalizedStringResource = "Rate Last Print"
    static let description = IntentDescription(
        "Record whether a printer's most recent finished print came out good or as a reject.",
        categoryName: "Prints"
    )

    @Parameter(title: "Printer")
    var printer: NozzleCastPrinterEntity

    @Parameter(title: "Outcome")
    var verdict: PrintVerdictOption

    @Dependency
    var store: AppStore

    static var parameterSummary: some ParameterSummary {
        Summary("Rate last print on \(\.$printer) as \(\.$verdict)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        await store.ensureLoadedForIntent(includePrints: true)

        let record = try await MainActor.run { () -> PrintRecord in
            guard store.printer(printer.id) != nil else {
                throw NozzleCastIntentError.printerNotFound
            }
            guard let recent = store.recentFinishedPrint(printerID: printer.id) else {
                throw NozzleCastIntentError.noRecentPrintableVerdict
            }
            return recent
        }

        try await store.setVerdictForIntent(verdict.verdict, forPrint: record.id)
        let outcomeWord = verdict == .good ? String(localized: "good") : String(localized: "reject")
        return .result(dialog: IntentDialog(stringLiteral: String(localized: "Rated \(record.name) as \(outcomeWord).")))
    }
}

struct AddSpoolToShoppingListIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Filament to Shopping List"
    static let description = IntentDescription(
        "Add a spool's filament to your Bambuddy shopping list.",
        categoryName: "Inventory"
    )

    @Parameter(title: "Spool")
    var spool: SpoolEntity

    @Dependency
    var store: AppStore

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$spool) to shopping list")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        await store.ensureLoadedForIntent()
        let added = try await store.addToShoppingListForIntent(spoolID: spool.id)
        let dialog = added
            ? String(localized: "Added \(spool.brand) \(spool.colorName) \(spool.materialWithSubtype) to your shopping list.")
            : String(localized: "\(spool.brand) \(spool.colorName) \(spool.materialWithSubtype) is already on your shopping list.")
        return .result(dialog: IntentDialog(stringLiteral: dialog))
    }
}

// MARK: - Navigation Intents

struct OpenPrinterIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Printer"
    static let description = IntentDescription(
        "Open a printer's live dashboard in NozzleCast.",
        categoryName: "Navigation"
    )

    @Parameter(title: "Printer")
    var target: NozzleCastPrinterEntity

    @Dependency
    var store: AppStore

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$target)")
    }

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            store.openPrinter(id: target.id, openLiveCamera: false)
        }
        return .result()
    }
}

struct OpenLiveCameraIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Live Printer Camera"
    static let description = IntentDescription(
        "Open the live camera feed for a printer in NozzleCast.",
        categoryName: "Navigation"
    )
    static let openAppWhenRun = true

    @Parameter(title: "Printer")
    var printer: NozzleCastPrinterEntity

    @Dependency
    var store: AppStore

    static var parameterSummary: some ParameterSummary {
        Summary("Show live camera for \(\.$printer)")
    }

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            store.openPrinter(id: printer.id, openLiveCamera: true)
        }
        return .result()
    }
}

struct OpenSpoolIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Filament Spool"
    static let description = IntentDescription(
        "Open a filament spool's details in NozzleCast.",
        categoryName: "Navigation"
    )

    @Parameter(title: "Spool")
    var target: SpoolEntity

    @Dependency
    var store: AppStore

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$target)")
    }

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            store.openSpool(id: target.id)
        }
        return .result()
    }
}
