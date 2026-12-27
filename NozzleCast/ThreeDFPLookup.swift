import Foundation

// 3D Filament Profiles through Bambuddy (1.4.0+): `/api/v1/threedfp/*`. Each Bambuddy user connects
// their own 3DFP account in Bambuddy's web Settings; the token never reaches the app. The free plan
// allows 100 requests a month, so lookups run only after the local databases found nothing.

nonisolated struct ThreeDFPFilamentDTO: Decodable, Sendable, Equatable {
    var id: Int
    var brandName: String? = nil
    var material: String? = nil
    var materialType: String? = nil
    var color: String? = nil
    var rgb: String? = nil
    var discontinued: Bool? = nil
    var nominalWeight: Double? = nil
    var tempMin: Double? = nil
    var tempMax: Double? = nil
}

nonisolated private struct ThreeDFPLookupResponse: Decodable, Sendable {
    var results: [ThreeDFPFilamentDTO]
}

/// Why a 3DFP lookup couldn't answer, in words for the review screen.
nonisolated enum ThreeDFPLookupIssue: Equatable, Sendable {
    case notConnected
    case needsCloudScope
    case rateLimited
    case unavailable

    var message: String {
        switch self {
        case .notConnected:
            String(localized: "No match in the open databases. Connect 3D Filament Profiles in Bambuddy's web Settings to look up more barcodes.")
        case .needsCloudScope:
            String(localized: "No match in the open databases. This API key needs Bambuddy's cloud access to use 3D Filament Profiles.")
        case .rateLimited:
            String(localized: "No match in the open databases, and this month's 3D Filament Profiles lookups are used up.")
        case .unavailable:
            String(localized: "No match in the open databases, and 3D Filament Profiles couldn't be reached through Bambuddy.")
        }
    }

    /// nil means "not found / not offered": 404 is Bambuddy older than 1.4.0 (or PrintBuddy).
    static func from(_ error: Error) -> ThreeDFPLookupIssue? {
        guard case BambuddyAPIError.http(let code, _) = error else { return .unavailable }
        switch code {
        case 404, 405: return nil
        case 409: return .notConnected
        case 403: return .needsCloudScope
        case 429: return .rateLimited
        default: return .unavailable
        }
    }
}

nonisolated extension BambuddyAPIClient {
    /// Filament summaries for a barcode (8 to 14 digits). Empty when 3DFP doesn't know it.
    func threeDFPLookup(barcode: String) async throws -> [ThreeDFPFilamentDTO] {
        let response: ThreeDFPLookupResponse = try await get("/api/v1/threedfp/lookup", query: [URLQueryItem(name: "q", value: barcode)])
        return response.results
    }

    /// One filament with its weights and temperatures (a barcode lookup returns summaries only).
    func threeDFPFilament(id: Int) async throws -> ThreeDFPFilamentDTO {
        try await get("/api/v1/threedfp/filaments/\(id)")
    }
}

nonisolated enum ThreeDFPMapper {
    /// Picks the filament to use for a barcode: a current product over a discontinued one.
    static func preferred(_ results: [ThreeDFPFilamentDTO]) -> ThreeDFPFilamentDTO? {
        results.first { $0.discontinued != true } ?? results.first
    }

    static func fields(from dto: ThreeDFPFilamentDTO) -> FilamentDBFields {
        func clean(_ s: String?) -> String? {
            let t = s?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (t?.isEmpty == false) ? t : nil
        }
        var fields = FilamentDBFields()
        fields.brand = clean(dto.brandName)
        fields.material = clean(dto.material)
        fields.subtype = clean(dto.materialType)
        fields.colorName = clean(dto.color)
        if let rgb = dto.rgb?.trimmingCharacters(in: CharacterSet(charactersIn: "#")), rgb.count == 6 {
            fields.rgba = rgb.uppercased()
        }
        fields.labelWeight = dto.nominalWeight.map { Int($0.rounded()) }.flatMap { $0 > 0 ? $0 : nil }
        fields.nozzleTempMin = dto.tempMin.map { Int($0.rounded()) }.flatMap { $0 > 0 ? $0 : nil }
        fields.nozzleTempMax = dto.tempMax.map { Int($0.rounded()) }.flatMap { $0 > 0 ? $0 : nil }
        fields.title = [fields.brand, fields.subtype, fields.colorName].compactMap { $0 }.joined(separator: " ")
        return fields
    }
}
