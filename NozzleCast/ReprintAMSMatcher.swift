import Foundation

/// Matches archived 3MF filament requirements against a target printer's loaded AMS and external
/// trays to pre-fill and encode Bambuddy's `ams_mapping` array for `POST /api/v1/queue/`.
nonisolated enum ReprintAMSMatcher {
    struct SlotOption: Identifiable, Equatable, Sendable {
        var globalID: Int
        var label: String
        var material: String
        var colorHex: String?
        var isExternal: Bool

        var id: Int { globalID }
    }

    @MainActor
    static func loadedOptions(for printer: Printer, spoolsByID: [String: Spool]) -> [SlotOption] {
        var options: [SlotOption] = []
        for unit in printer.amsUnits {
            let unitLabel = printer.amsUnitName(amsIndex: unit.index) ?? "AMS \(unit.index + 1)"
            for tray in unit.trays where tray.isLoaded {
                let spool = tray.spoolID.flatMap { spoolsByID[$0] }
                let material = spool?.material ?? tray.rawMaterialLabel ?? ""
                let colorHex = spool?.colorHex ?? tray.rawColorHex
                let slotLabel = unit.isHT ? unitLabel : "\(unitLabel) · Slot \(tray.trayIndex + 1)"
                options.append(
                    SlotOption(
                        globalID: tray.globalID(isExternal: false),
                        label: slotLabel,
                        material: material,
                        colorHex: colorHex,
                        isExternal: false
                    )
                )
            }
        }
        for tray in printer.externalTrays where tray.isLoaded {
            let spool = tray.spoolID.flatMap { spoolsByID[$0] }
            let material = spool?.material ?? tray.rawMaterialLabel ?? ""
            let colorHex = spool?.colorHex ?? tray.rawColorHex
            let label: String = printer.externalTrays.count > 1
                ? (tray.trayIndex == 0 ? "External (Left)" : "External (Right)")
                : "External Spool"
            options.append(
                SlotOption(
                    globalID: tray.globalID(isExternal: true),
                    label: label,
                    material: material,
                    colorHex: colorHex,
                    isExternal: true
                )
            )
        }
        return options
    }

    /// Returns a `slotId -> tray globalID` map for active requirements (`usedInPlate != false`).
    /// Prefers unused trays matching the same base material family and closest RGB color.
    static func autoMap(requirements: [BambuddyRequiredFilamentDTO], options: [SlotOption]) -> [Int: Int] {
        let active = requirements
            .filter { $0.usedInPlate != false && $0.slotId > 0 }
            .sorted { $0.slotId < $1.slotId }
        guard !active.isEmpty, !options.isEmpty else { return [:] }

        var usedGlobalIDs = Set<Int>()
        var mapping: [Int: Int] = [:]

        for req in active {
            let candidates = options.filter {
                !usedGlobalIDs.contains($0.globalID) && sameMaterialFamily($0.material, req.type)
            }
            guard !candidates.isEmpty else { continue }
            let chosen = candidates.min { lhs, rhs in
                let distL = rgbDistance(hexA: lhs.colorHex, hexB: req.color) ?? Double.greatestFiniteMagnitude
                let distR = rgbDistance(hexA: rhs.colorHex, hexB: req.color) ?? Double.greatestFiniteMagnitude
                if abs(distL - distR) > 0.001 { return distL < distR }
                return lhs.globalID < rhs.globalID
            }
            if let chosen {
                mapping[req.slotId] = chosen.globalID
                usedGlobalIDs.insert(chosen.globalID)
            }
        }
        return mapping
    }

    /// Encodes `slotId -> tray globalID` into Bambuddy's 0-indexed `ams_mapping` array
    /// (`position = slotId - 1`, `-1` for unused/unmapped positions). Returns `nil` when empty so
    /// Bambuddy performs its own server-side matching.
    static func buildAMSMapping(requirements: [BambuddyRequiredFilamentDTO], selections: [Int: Int]) -> [Int]? {
        let chosen = selections.filter { $0.key > 0 }
        guard !chosen.isEmpty else { return nil }
        let maxSlot = max(
            requirements.map(\.slotId).max() ?? 0,
            chosen.keys.max() ?? 0
        )
        guard maxSlot > 0 else { return nil }
        var array = Array(repeating: -1, count: maxSlot)
        for (slotID, globalID) in chosen {
            array[slotID - 1] = globalID
        }
        return array
    }

    static func sameMaterialFamily(_ a: String, _ b: String) -> Bool {
        func family(_ raw: String) -> String? {
            raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: { $0 == " " || $0 == "-" })
                .first
                .map { $0.uppercased() }
        }
        guard let fa = family(a), let fb = family(b) else { return false }
        return fa == fb
    }

    static func rgbDistance(hexA: String?, hexB: String?) -> Double? {
        guard let a = parseRGB(hexA), let b = parseRGB(hexB) else { return nil }
        let dr = a.r - b.r
        let dg = a.g - b.g
        let db = a.b - b.b
        return (dr * dr + dg * dg + db * db).squareRoot()
    }

    private static func parseRGB(_ raw: String?) -> (r: Double, g: Double, b: Double)? {
        guard let raw else { return nil }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard cleaned.count >= 6 else { return nil }
        let prefix = String(cleaned.prefix(6))
        guard let value = UInt32(prefix, radix: 16) else { return nil }
        return (
            r: Double((value >> 16) & 0xFF) / 255.0,
            g: Double((value >> 8) & 0xFF) / 255.0,
            b: Double(value & 0xFF) / 255.0
        )
    }
}
