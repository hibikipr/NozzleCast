import Foundation

/// Where a spool can be bought, from Bambuddy's supplier records.
struct SpoolSupplier: Equatable, Hashable {
    var name: String
    var articleNumber: String?
    var pricePerKg: Double?
    /// The supplier this spool was actually bought from, as opposed to another place that sells it.
    var isPurchaseSource: Bool
}

/// One print's draw on a spool.
struct SpoolUsageRecord: Identifiable, Equatable {
    var id: Int
    var printName: String
    var printerName: String?
    var grams: Double
    var cost: Double?
    var date: Date?
    var outcome: PrintRecord.Outcome
}

/// A spool's K profile (pressure advance) on one hotend of one printer. A K value is measured on
/// an individual hotend, so it never carries over to another printer of the same model.
struct SpoolKProfile: Identifiable, Equatable {
    var id: String { "\(printerID)/\(extruder)/\(nozzleDiameter)" }
    var printerID: String
    var printerName: String
    var extruder: Int
    var nozzleDiameter: String
    var kValue: Double
    var name: String?
}

/// A spool's slicer preset for one printer model, from Bambuddy's per-model overrides. The spool's
/// own preset (`Spool.slicerFilamentID`) applies to every model without a row here.
struct SpoolModelPreset: Identifiable, Equatable {
    var id: String { "\(printerModel)/\(nozzleDiameter)" }
    var printerModel: String
    /// Empty means any nozzle of the model.
    var nozzleDiameter: String
    /// The preset's name when Bambuddy stored one, else its raw id.
    var presetName: String
    /// What Bambuddy stored in `slicer_filament`, to mark the current choice in the picker.
    var presetCode: String? = nil
}

/// What Bambuddy pairs a spool with per printer. Shown on the spool card.
struct SpoolPrinterProfiles: Equatable {
    var kProfiles: [SpoolKProfile]
    var presets: [SpoolModelPreset]
    var isEmpty: Bool { kProfiles.isEmpty && presets.isEmpty }
}

/// What the spool card's Printers section has to show: the pairings, or why it can't.
enum SpoolPrinterProfilesState: Equatable {
    /// Still asking. The section draws a spinner for it: a view with nothing to draw never runs
    /// the `.task` that does the asking.
    case loading
    /// Nothing to ask for (demo data, no server), so the section stays out of the way.
    case unavailable
    case loaded(SpoolPrinterProfiles)
    /// The server was asked and didn't answer usefully; the text says why, in a few words.
    case failed(String)

    /// A short reason for a failed read of both the K profiles and the presets, from the status
    /// code of the first one: 403 is an API key without read access, 404 a server without the
    /// routes (older Bambuddy, or a fork), anything else is shown as the server's own error.
    static func reason(for error: Error) -> String {
        if case BambuddyAPIError.http(let code, _) = error {
            switch code {
            case 401, 403:
                return String(localized: "The server refused this key's request for profiles. The API key needs read access.", comment: "Printers section: the server answered 401 or 403")
            case 404:
                return String(localized: "This server doesn't offer spool profiles. They need a newer Bambuddy.", comment: "Printers section: the server answered 404")
            default:
                break
            }
        }
        if case BambuddyAPIError.decoding = error {
            return String(localized: "Couldn't read the server's answer about this spool's profiles.", comment: "Printers section: the response couldn't be decoded")
        }
        return String(localized: "Couldn't load this spool's profiles: \(error.localizedDescription)", comment: "Printers section: a request failed, with the error text")
    }
}

/// A filament to buy, on Bambuddy's shopping list. Describes a SKU (material, brand, color), not
/// a particular spool — buying it means adding a new spool.
struct ShoppingListItem: Identifiable, Equatable {
    enum Status: String, CaseIterable {
        case pending, purchased, received

        var title: String {
            switch self {
            case .pending: String(localized: "To Buy", comment: "Shopping list status: not bought yet")
            case .purchased: String(localized: "Ordered", comment: "Shopping list status: bought, not arrived")
            case .received: String(localized: "Received", comment: "Shopping list status: arrived")
            }
        }
    }

    var id: String
    var bambuddyID: Int
    var material: String
    var subtype: String?
    var brand: String?
    var colorName: String?
    var quantity: Int
    var note: String?
    var status: Status
    var addedAt: Date?

    /// "Bambu Lab PLA Basic · Jade White"
    var title: String {
        let trimmedBrand = brand?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSubtype = subtype?.trimmingCharacters(in: .whitespacesAndNewlines)
        let materialPart: String
        if let trimmedSubtype, !trimmedSubtype.isEmpty {
            materialPart = MaterialFamily.containsMaterialToken(material, in: trimmedSubtype)
                ? trimmedSubtype
                : "\(material) \(trimmedSubtype)"
        } else {
            materialPart = material
        }
        let product = [trimmedBrand, materialPart]
            .compactMap { $0?.isEmpty == false ? $0 : nil }
            .joined(separator: " ")
        guard let color = colorName?.trimmingCharacters(in: .whitespacesAndNewlines), !color.isEmpty else { return product }
        return "\(product) · \(color)"
    }

    /// Whether this entry is for the same filament as `spool` — same material, brand, subtype and
    /// color name, ignoring case. What keeps "Add to Shopping List" from adding a duplicate.
    func describes(_ spool: Spool) -> Bool {
        func same(_ a: String?, _ b: String?) -> Bool {
            (a ?? "").trimmingCharacters(in: .whitespaces).caseInsensitiveCompare((b ?? "").trimmingCharacters(in: .whitespaces)) == .orderedSame
        }
        // The app shows a spool with no brand as "Unknown"; Bambuddy stores no brand at all.
        let spoolBrand = spool.brand == "Unknown" ? nil : spool.brand
        return same(material, spool.material) && same(brand, spoolBrand) && same(subtype, spool.subtype) && same(colorName, spool.colorName)
    }
}
