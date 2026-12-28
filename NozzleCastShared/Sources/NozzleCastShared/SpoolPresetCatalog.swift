import Foundation

/// One filament preset a spool can be paired with for a printer model, from any of the three
/// places Bambuddy's own spool form reads: the Bambu Cloud account, imported local presets and
/// the built-in filament table. `code` is exactly what Bambuddy stores in `slicer_filament`:
/// a cloud preset's setting id, a local preset's numeric id as a string, or a built-in filament id.
public struct SpoolPresetOption: Identifiable, Equatable, Hashable, Sendable {
    public enum Source: String, Sendable { case cloud, local, builtin }

    public var code: String
    public var name: String
    public var source: Source
    public var id: String { "\(source.rawValue)/\(code)" }

    public init(code: String, name: String, source: Source) {
        self.code = code
        self.name = name
        self.source = source
    }
}

/// One stored per-printer-model preset row (`/inventory/spools/{id}/filament-presets`).
/// `nozzleDiameter` is empty for "any nozzle of this model".
public struct SpoolModelPresetRow: Equatable, Hashable, Sendable {
    public var printerModel: String
    public var nozzleDiameter: String
    public var slicerFilament: String?
    public var slicerFilamentName: String?

    public init(printerModel: String, nozzleDiameter: String, slicerFilament: String?, slicerFilamentName: String?) {
        self.printerModel = printerModel
        self.nozzleDiameter = nozzleDiameter
        self.slicerFilament = slicerFilament
        self.slicerFilamentName = slicerFilamentName
    }
}

public enum SpoolPresetCatalog {
    /// Merges the three sources like Bambuddy's spool form: every cloud and local preset is kept,
    /// and a built-in filament is dropped when the cloud already lists it (by its filament id or
    /// by the setting id derived from it), so the same filament isn't offered twice.
    public static func options(
        cloud: [(settingID: String, name: String, filamentID: String?, isCustom: Bool)],
        local: [(id: Int, name: String)],
        builtin: [(filamentID: String, name: String)]
    ) -> [SpoolPresetOption] {
        var cloudCodes = Set<String>()
        var cloudOptions: [SpoolPresetOption] = []
        for preset in cloud where !preset.settingID.isEmpty {
            cloudCodes.insert(preset.settingID)
            if let filamentID = preset.filamentID, !filamentID.isEmpty { cloudCodes.insert(filamentID) }
            let name = preset.isCustom ? "\(preset.name) (Custom)" : preset.name
            cloudOptions.append(SpoolPresetOption(code: preset.settingID, name: name, source: .cloud))
        }
        let localOptions = local.map { SpoolPresetOption(code: String($0.id), name: $0.name, source: .local) }
        let builtinOptions = builtin.compactMap { entry -> SpoolPresetOption? in
            if cloudCodes.contains(entry.filamentID) || cloudCodes.contains(settingID(forFilamentID: entry.filamentID)) { return nil }
            return SpoolPresetOption(code: entry.filamentID, name: entry.name, source: .builtin)
        }
        let byName: (SpoolPresetOption, SpoolPresetOption) -> Bool = {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        return cloudOptions.sorted(by: byName) + localOptions.sorted(by: byName) + builtinOptions.sorted(by: byName)
    }

    /// The setting id Bambu derives from a filament id ("GFA00" is "GFSA00", SUNLU's "GFSNL03" is
    /// "GFSNLS03"); anything that isn't a Bambu filament id comes back unchanged.
    public static func settingID(forFilamentID id: String) -> String {
        if id.hasPrefix("GFSNL"), id.dropFirst(5).allSatisfy(\.isNumber), id.count > 5 { return "GFSNLS" + id.dropFirst(5) }
        if id.hasPrefix("GFS"), let fourth = id.dropFirst(3).first, fourth.isLetter { return id }
        return id.hasPrefix("GF") ? "GFS" + id.dropFirst(2) : id
    }

    /// Whether the preset's name says it is made for this printer model: "Bambu PLA Basic @BBL
    /// X1C 0.4 nozzle" for "X1C". Only a hint to float likely choices to the top; a preset that
    /// names no model, or one this can't read, is still offered under "All presets".
    public static func isSuggested(_ presetName: String, forModel model: String) -> Bool {
        let wanted = model.trimmingCharacters(in: .whitespaces).uppercased()
        guard !wanted.isEmpty else { return false }
        let upper = presetName.uppercased()
        var searchRange = upper.startIndex..<upper.endIndex
        while let tag = upper.range(of: "@BBL ", range: searchRange) {
            let rest = upper[tag.upperBound...]
            if rest.hasPrefix(wanted) {
                let after = rest.dropFirst(wanted.count).first
                if after == nil || !(after!.isLetter || after!.isNumber) { return true }
            }
            searchRange = tag.upperBound..<upper.endIndex
        }
        return false
    }

    /// The full list to send after choosing `option` for (`model`, `diameter`), or clearing that
    /// row when `option` is nil. Bambuddy replaces the whole set on save, so every other row
    /// travels unchanged and the row keeps its place.
    public static func rows(
        replacing rows: [SpoolModelPresetRow],
        model: String,
        diameter: String,
        with option: SpoolPresetOption?
    ) -> [SpoolModelPresetRow] {
        var result = rows.filter { !($0.printerModel == model && $0.nozzleDiameter == diameter) }
        if let option {
            let row = SpoolModelPresetRow(printerModel: model, nozzleDiameter: diameter, slicerFilament: option.code, slicerFilamentName: option.name)
            if let index = rows.firstIndex(where: { $0.printerModel == model && $0.nozzleDiameter == diameter }) {
                result.insert(row, at: min(index, result.count))
            } else {
                result.append(row)
            }
        }
        return result
    }

    /// The nozzle sizes Bambuddy's spool form draws a preset row for on every printer model.
    public static let standardNozzleDiameters = ["0.2", "0.4", "0.6", "0.8"]

    /// The standard sizes plus any other size already stored for `model`, smallest first.
    public static func nozzleSizes(for model: String, in rows: [SpoolModelPresetRow]) -> [String] {
        let stored = rows.filter { $0.printerModel == model && !$0.nozzleDiameter.isEmpty }.map(\.nozzleDiameter)
        return Array(Set(standardNozzleDiameters + stored)).sorted { (Double($0) ?? 0) < (Double($1) ?? 0) }
    }

    /// The nozzle size a preset's name states: "Bambu PLA Basic @BBL H2C 0.4 nozzle" is "0.4",
    /// "...0.2mm nozzle" is "0.2". Nil when the name states none.
    public static func nozzleSize(inPresetName name: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*(?:mm)?\s*nozzle"#, options: .caseInsensitive) else { return nil }
        let range = NSRange(name.startIndex..., in: name)
        guard let match = regex.firstMatch(in: name, range: range), let size = Range(match.range(at: 1), in: name) else { return nil }
        return String(name[size])
    }

    /// The full list to send after moving `model`'s row from nozzle size `from` to `to` (either
    /// may be empty for "any nozzle"): the preset travels with it, any row already at `to` is
    /// replaced, and every other row is unchanged. Unchanged when there's no row to move.
    public static func rows(
        moving rows: [SpoolModelPresetRow],
        model: String,
        from: String,
        to: String
    ) -> [SpoolModelPresetRow] {
        guard from != to, let index = rows.firstIndex(where: { $0.printerModel == model && $0.nozzleDiameter == from }) else { return rows }
        var moved = rows[index]
        moved.nozzleDiameter = to
        var result = rows.filter { !($0.printerModel == model && $0.nozzleDiameter == to) }
        let position = result.firstIndex(where: { $0.printerModel == model && $0.nozzleDiameter == from })
        if let position { result[position] = moved } else { result.append(moved) }
        return result
    }
}
