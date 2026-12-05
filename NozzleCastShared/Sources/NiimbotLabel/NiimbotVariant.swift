import Foundation

// Print-task selection ported from niimbluelib by MultiMote (MIT License),
// https://github.com/MultiMote/niimbluelib, src/print_tasks/index.ts (findPrintTask, modelPrintTasks)
// and src/printer_models.ts (model ids), restricted to the D110 family.

/// Which reference print task drives the job.
public enum NiimbotPrintVariant: String, Sendable, CaseIterable {
    /// B1PrintTask: SetDensity, SetLabelType, PrintStart(7b); per page PageStart, SetPageSize(6b),
    /// rows, PageEnd; then poll PrintStatus until all pages are printed.
    case b1
    /// D110MV4PrintTask: SetLabelType, SetDensity, PrintStart(9b); per page one-way PrintStatus,
    /// SetPageSize(13b), rows, PageEnd; poll; PrintEnd then a one-way Heartbeat.
    case d110mV4
    /// D110PrintTask: SetDensity, SetLabelType, PrintStart(1b); per page PrintClear, PageStart,
    /// SetPageSize(4b), PrintQuantity, rows, PageEnd and a poll for that page.
    case d110

    /// Model ids of the classic D110 (PrinterModel.D110).
    public static let d110ModelIDs: [Int] = [2304, 2305]
    /// Model id of the D110_M (PrinterModel.D110_M).
    public static let d110MModelID: Int = 2320

    /// Mirrors findPrintTask for the D110 family:
    /// - D110 (2304/2305) -> `.d110`
    /// - D110_M (2320) with protocol v4 exactly -> `.d110mV4`, any other protocol -> `.b1`
    /// - any other / unknown model: protocol >= 4 -> `.d110mV4`, otherwise `.b1`
    public static func select(modelID: Int?, protocolVersion: Int) -> NiimbotPrintVariant {
        if let model = modelID {
            if d110ModelIDs.contains(model) {
                return .d110
            }
            if model == d110MModelID {
                return protocolVersion == 4 ? .d110mV4 : .b1
            }
        }
        return protocolVersion >= 4 ? .d110mV4 : .b1
    }
}
