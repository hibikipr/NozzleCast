import Foundation

public struct AMSTraySnapshot: Codable, Sendable, Equatable {
    public var colorHex: String?
    public var colorAlpha: Double
    public var extraColorHexes: [String]
    public var subtype: String?
    public var effectType: String?
    public var materialLabel: String?
    // Optional so a snapshot saved by an earlier build still decodes (synthesized Codable skips a
    // missing optional key).
    /// The slot feeding the current print.
    public var isFeeding: Bool?
    /// The loaded inventory spool's colour name, grams left, share left (0...1) and low-stock flag;
    /// nil for a slot without an inventory spool.
    public var colorName: String?
    public var remainingGrams: Int?
    public var remainingFraction: Double?
    public var isLow: Bool?

    public init(
        colorHex: String?,
        colorAlpha: Double = 1,
        extraColorHexes: [String] = [],
        subtype: String? = nil,
        effectType: String? = nil,
        materialLabel: String?,
        isFeeding: Bool? = nil,
        colorName: String? = nil,
        remainingGrams: Int? = nil,
        remainingFraction: Double? = nil,
        isLow: Bool? = nil
    ) {
        self.colorHex = colorHex
        self.colorAlpha = colorAlpha
        self.extraColorHexes = extraColorHexes
        self.subtype = subtype
        self.effectType = effectType
        self.materialLabel = materialLabel
        self.isFeeding = isFeeding
        self.colorName = colorName
        self.remainingGrams = remainingGrams
        self.remainingFraction = remainingFraction
        self.isLow = isLow
    }

    /// A slot with nothing loaded.
    public var isEmpty: Bool { colorHex == nil && materialLabel == nil }
}

public struct AMSUnitSnapshot: Codable, Sendable, Equatable {
    public var displayName: String
    /// Mirrors `AMSUnit.isHT` — Bambu's high-temperature unit is tagged and styled separately
    /// from numbered AMS units rather than counted alongside them.
    public var isHighTemp: Bool
    /// A rack printer's own AMS, the H3C's AMS 3H (nine slots) or the P3C's AMS 3P (seven):
    /// one slot per hotend rather than the four of a regular unit.
    public var isRack: Bool
    public var trays: [AMSTraySnapshot]

    public init(displayName: String, isHighTemp: Bool = false, isRack: Bool = false, trays: [AMSTraySnapshot]) {
        self.displayName = displayName
        self.isHighTemp = isHighTemp
        self.isRack = isRack
        self.trays = trays
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        displayName = try c.decode(String.self, forKey: .displayName)
        // Tolerate snapshots cached by a previous app version that predates these fields.
        isHighTemp = try c.decodeIfPresent(Bool.self, forKey: .isHighTemp) ?? false
        isRack = try c.decodeIfPresent(Bool.self, forKey: .isRack) ?? false
        trays = try c.decode([AMSTraySnapshot].self, forKey: .trays)
    }

    /// The slots a widget draws: all of a rack unit's, else at most a regular unit's four.
    public var visibleTrays: [AMSTraySnapshot] {
        isRack ? trays : Array(trays.prefix(4))
    }
}

public struct PrinterAMSSnapshot: Codable, Sendable, Equatable {
    /// Stable normalized printer key matching `PrintActivityAttributes.normalizedID`. Optional so
    /// snapshots cached by earlier builds continue to decode cleanly.
    public var printerID: String?
    public var printerName: String
    public var stateLabel: String
    public var isPrinting: Bool
    public var amsUnits: [AMSUnitSnapshot]

    public init(printerID: String? = nil, printerName: String, stateLabel: String, isPrinting: Bool, amsUnits: [AMSUnitSnapshot]) {
        self.printerID = printerID
        self.printerName = printerName
        self.stateLabel = stateLabel
        self.isPrinting = isPrinting
        self.amsUnits = amsUnits
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        printerID = try c.decodeIfPresent(String.self, forKey: .printerID)
        printerName = try c.decode(String.self, forKey: .printerName)
        stateLabel = try c.decodeIfPresent(String.self, forKey: .stateLabel) ?? ""
        isPrinting = try c.decodeIfPresent(Bool.self, forKey: .isPrinting) ?? false
        amsUnits = try c.decodeIfPresent([AMSUnitSnapshot].self, forKey: .amsUnits) ?? []
    }

    public var resolvedPrinterID: String {
        printerID ?? Self.normalizedID(printerName)
    }

    /// The snapshot to save for a printer that currently reports no AMS units. An offline printer
    /// (or a failed status fetch) has an empty AMS list, and dropping it left the widget with no
    /// printers at all and its "No printers yet" empty state. Instead the last known slots stay,
    /// under the printer's current state label, so the widget shows it Offline with the colours it
    /// last saw. Nil when there is nothing earlier to carry forward.
    public func carryingForwardAMS(from previous: [PrinterAMSSnapshot]) -> PrinterAMSSnapshot? {
        guard amsUnits.isEmpty,
              let old = previous.first(where: { $0.resolvedPrinterID == resolvedPrinterID }),
              !old.amsUnits.isEmpty else { return nil }
        var copy = self
        copy.amsUnits = old.amsUnits.map { unit in
            var unit = unit
            unit.trays = unit.trays.map { tray in
                var tray = tray
                tray.isFeeding = false
                return tray
            }
            return unit
        }
        return copy
    }

    /// Pure Foundation equivalent of `PrintActivityAttributes.normalizedID` so this works on macOS too.
    public static func normalizedID(_ printerName: String) -> String {
        printerName.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

public enum AMSWidgetStore {
    private static let appGroup = "group.com.victormanuel.NozzleCast"
    private static let key = "amsWidgetSnapshot"
    private static let savedAtKey = "amsWidgetSnapshotSavedAt"
    private static let knownPrintersKey = "amsWidgetKnownPrinterCount"

    /// Tests on macOS have no App Group, so they inject a plain `UserDefaults` here.
    nonisolated(unsafe) static var defaultsOverride: UserDefaults?

    private static var defaults: UserDefaults? {
        defaultsOverride ?? UserDefaults(suiteName: appGroup)
    }

    public static func save(_ snapshots: [PrinterAMSSnapshot]) {
        guard let data = try? JSONEncoder().encode(snapshots) else { return }
        defaults?.set(data, forKey: key)
        defaults?.set(Date(), forKey: savedAtKey)
    }

    public static func load() -> [PrinterAMSSnapshot] {
        guard let data = defaults?.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([PrinterAMSSnapshot].self, from: data)) ?? []
    }

    /// How many printers the app last saw on the server, whether or not they have AMS data. Lets
    /// the widget tell "connected, but the printers are offline or have no AMS" from "no server
    /// yet". Nil until an app version that writes it has run.
    public static var knownPrinterCount: Int? {
        defaults?.object(forKey: knownPrintersKey) as? Int
    }

    public static func saveKnownPrinterCount(_ count: Int) {
        defaults?.set(count, forKey: knownPrintersKey)
    }

    /// When the app last wrote a snapshot — drives the widget's "Updated Xm ago" staleness stamp.
    public static var lastSavedAt: Date? {
        defaults?.object(forKey: savedAtKey) as? Date
    }
}
