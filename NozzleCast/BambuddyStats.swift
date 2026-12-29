import Foundation

/// `GET /api/v1/archives/stats`: totals over Bambuddy's print log for a date range. Bambuddy counts
/// one row per print, so a reprint adds to the totals. Counts per filament type and per printer are
/// numbers of prints, not grams.
nonisolated struct BambuddyArchiveStatsDTO: Codable, Sendable, Equatable {
    var totalPrints: Int
    var successfulPrints: Int
    var failedPrints: Int
    var cancelledPrints: Int?
    var totalPrintTimeHours: Double
    var totalFilamentGrams: Double
    var totalCost: Double
    var printsByFilamentType: [String: Int]?
    var printsByPrinter: [String: Int]?
    /// The name each printer id was last recorded under; keeps a deleted printer's history labelled.
    var printerNames: [String: String]?
    var totalEnergyKwh: Double?
}

/// `GET /api/v1/archives/analysis/failures`. `rejects_by_reason` and `yield_rate` come from the
/// verdicts people gave finished prints.
nonisolated struct BambuddyFailureAnalysisDTO: Codable, Sendable, Equatable {
    var totalPrints: Int
    var failedPrints: Int
    var failureRate: Double?
    var rejectedPrints: Int?
    var yieldRate: Double?
    var failuresByReason: [String: Int]?
    var rejectsByReason: [String: Int]?
}

/// The date ranges the Statistics view offers.
nonisolated enum StatsRange: CaseIterable, Hashable, Sendable {
    case week, month, quarter, all

    var days: Int? {
        switch self {
        case .week: 7
        case .month: 30
        case .quarter: 90
        case .all: nil
        }
    }

    /// `date_from` / `date_to` as calendar days in the device's time zone, plus `tz`, which tells
    /// Bambuddy to read those days in this zone rather than its own. All time sends nothing.
    func queryItems(now: Date = Date(), calendar: Calendar = .current) -> [URLQueryItem] {
        guard let days else { return [] }
        let start = calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: now)) ?? now
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return [
            URLQueryItem(name: "date_from", value: formatter.string(from: start)),
            URLQueryItem(name: "date_to", value: formatter.string(from: now)),
            URLQueryItem(name: "tz", value: calendar.timeZone.identifier),
        ]
    }
}

extension BambuddyArchiveStatsDTO {
    /// Share of prints that finished, 0...1. Nil with no prints, so a quiet week doesn't read "0%".
    var successRate: Double? {
        totalPrints > 0 ? Double(successfulPrints) / Double(totalPrints) : nil
    }

    /// Filament types, most prints first (ties by name so the order is stable).
    var filamentTypeCounts: [(name: String, count: Int)] {
        (printsByFilamentType ?? [:]).map { (name: $0.key, count: $0.value) }
            .sorted { ($0.count, $1.name) > ($1.count, $0.name) }
    }

    /// Printers, most prints first. `liveNames` (current printer names by id) wins over the name the
    /// print log recorded, so a rename shows straight away.
    func printerCounts(liveNames: [String: String]) -> [(name: String, count: Int)] {
        (printsByPrinter ?? [:]).map { id, count in
            (name: liveNames[id] ?? printerNames?[id] ?? "#\(id)", count: count)
        }
        .sorted { ($0.count, $1.name) > ($1.count, $0.name) }
    }
}

extension BambuddyFailureAnalysisDTO {
    /// Failure reasons, most common first.
    var reasonCounts: [(name: String, count: Int)] {
        (failuresByReason ?? [:]).map { (name: $0.key, count: $0.value) }
            .sorted { ($0.count, $1.name) > ($1.count, $0.name) }
    }
}
