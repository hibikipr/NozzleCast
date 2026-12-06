import Foundation

/// One AMS tray as the slot suggestion sees it: what the printer reports in it, and which
/// inventory spool (if any) is assigned to it.
public struct SlotCandidate: Equatable, Sendable {
    public var printerID: String
    public var amsIndex: Int
    public var trayIndex: Int
    public var isLoaded: Bool
    public var assignedSpoolID: String?
    public var materialLabel: String?
    /// "#RRGGBB", "RRGGBB" or "RRGGBBAA" (Bambu's tray colour carries alpha).
    public var colorHex: String?

    public init(printerID: String, amsIndex: Int, trayIndex: Int, isLoaded: Bool, assignedSpoolID: String?, materialLabel: String?, colorHex: String?) {
        self.printerID = printerID
        self.amsIndex = amsIndex
        self.trayIndex = trayIndex
        self.isLoaded = isLoaded
        self.assignedSpoolID = assignedSpoolID
        self.materialLabel = materialLabel
        self.colorHex = colorHex
    }
}

/// Which AMS slot a scanned spool was probably just loaded into: a tray the printer reports
/// loaded but that no inventory spool is assigned to (Bambuddy's "Assign Spool" case), with the
/// same material family and a close colour. A suggestion only; the user still confirms, because
/// assigning makes Bambuddy push filament settings to that slot.
public enum SlotSuggestion {
    /// Euclidean RGB distance still treated as the same colour. 60 (of ~441) absorbs the
    /// difference between Bambu's catalog hex and what an AMS reads off a tag or a manual entry
    /// (e.g. #515151 vs #555555 is ~7) while keeping neighbours like dark gray and black
    /// (#515151 vs #000000 is ~140) apart.
    public static let colorThreshold: Double = 60

    public static func rank(_ candidates: [SlotCandidate], spoolMaterial: String, spoolColorHex: String, sameFamily: (String, String) -> Bool) -> [SlotCandidate] {
        let scored: [(SlotCandidate, Double)] = candidates.compactMap { candidate in
            guard candidate.isLoaded, candidate.assignedSpoolID == nil,
                  let material = candidate.materialLabel?.trimmingCharacters(in: .whitespaces), !material.isEmpty,
                  sameFamily(material, spoolMaterial),
                  let hex = candidate.colorHex,
                  let distance = colorDistance(hex, spoolColorHex),
                  distance <= colorThreshold else { return nil }
            return (candidate, distance)
        }
        return scored.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
            if lhs.0.printerID != rhs.0.printerID { return lhs.0.printerID < rhs.0.printerID }
            if lhs.0.amsIndex != rhs.0.amsIndex { return lhs.0.amsIndex < rhs.0.amsIndex }
            return lhs.0.trayIndex < rhs.0.trayIndex
        }.map(\.0)
    }

    /// Euclidean distance between two colours in RGB (alpha ignored); nil if either can't be read.
    public static func colorDistance(_ a: String, _ b: String) -> Double? {
        guard let ca = rgb(a), let cb = rgb(b) else { return nil }
        let dr = ca.0 - cb.0, dg = ca.1 - cb.1, db = ca.2 - cb.2
        return (dr * dr + dg * dg + db * db).squareRoot()
    }

    private static func rgb(_ hex: String) -> (Double, Double, Double)? {
        var digits = hex.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 6 || digits.count == 8,
              let value = UInt32(digits.prefix(6), radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF), Double((value >> 8) & 0xFF), Double(value & 0xFF))
    }
}
