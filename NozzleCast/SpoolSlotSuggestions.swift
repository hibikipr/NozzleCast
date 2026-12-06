import Foundation
import NozzleCastShared

/// The AMS slots a spool most likely just went into: slots the printer reports as loaded but that
/// no inventory spool is assigned to, whose material family matches the spool's, closest colour
/// first. The spool card offers the top one; the assign picker badges them.
extension AppStore {
    func suggestedSlots(for spool: Spool) -> [SlotCandidate] {
        guard !spool.isArchived else { return [] }
        let candidates: [SlotCandidate] = printers.flatMap { printer in
            printer.amsUnits.flatMap { unit in
                unit.trays.map { tray in
                    SlotCandidate(
                        printerID: printer.id,
                        amsIndex: tray.amsIndex,
                        trayIndex: tray.trayIndex,
                        isLoaded: tray.isLoaded,
                        assignedSpoolID: tray.spoolID,
                        materialLabel: tray.rawMaterialLabel,
                        colorHex: tray.rawColorHex
                    )
                }
            }
        }
        return SlotSuggestion.rank(
            candidates,
            spoolMaterial: spool.material,
            spoolColorHex: spool.colorHex,
            sameFamily: { MaterialFamily.same($0, $1) }
        )
    }

    /// "Vic H2C · AMS 1 · Slot 4", named the way every AMS screen names a slot.
    func slotTitle(printerID: String, amsIndex: Int, trayIndex: Int) -> String {
        let name = printerName(printerID) ?? String(localized: "Printer", comment: "Fallback name for a printer with no known name")
        let unitName = amsUnitName(printerID: printerID, amsIndex: amsIndex) ?? AMSUnit.fallbackName(rawID: amsIndex)
        let slotLabel = String(localized: "\(unitName) · Slot \(trayIndex + 1)", comment: "AMS unit name and slot number, e.g. 'AMS 1 · Slot 3' or 'AMS-HT · Slot 1'")
        return String(localized: "\(name) · \(slotLabel)", comment: "Spool location: printer name and AMS slot")
    }

    func slotTitle(_ candidate: SlotCandidate) -> String {
        slotTitle(printerID: candidate.printerID, amsIndex: candidate.amsIndex, trayIndex: candidate.trayIndex)
    }
}
