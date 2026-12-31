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
    var totalEnergyCost: Double?
    var totalWearCost: Double?
    var averageTimeAccuracy: Double?
    var energyDataWarmingUp: Bool?
}

/// Lightweight per-print record from `GET /api/v1/archives/slim` used for activity charts.
nonisolated struct BambuddyArchiveSlimDTO: Codable, Sendable, Equatable {
    var printerId: Int?
    var printName: String?
    var printTimeSeconds: Int?
    var filamentUsedGrams: Double?
    var filamentType: String?
    var filamentColor: String?
    var status: String
    var startedAt: String?
    var completedAt: String?
    var cost: Double?
    var energyKwh: Double?
    var energyCost: Double?
    var createdAt: String?
}

nonisolated enum DailyPrintActivity {
    struct Bucket: Identifiable, Equatable, Sendable {
        var day: Date
        var finished: Int
        var failed: Int
        var cancelled: Int
        var total: Int { finished + failed + cancelled }
        var id: Date { day }
    }

    static func parseTimestamp(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) { return date }
        let basic = ISO8601DateFormatter()
        basic.formatOptions = [.withInternetDateTime]
        if let date = basic.date(from: raw) { return date }
        // Handle naive UTC timestamps (e.g. "2026-12-30T14:22:01" without trailing Z)
        let naive = DateFormatter()
        naive.calendar = Calendar(identifier: .gregorian)
        naive.locale = Locale(identifier: "en_US_POSIX")
        naive.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSSSSS", "yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss"] {
            naive.dateFormat = format
            if let date = naive.date(from: raw) { return date }
        }
        return nil
    }

    static func build(
        from records: [BambuddyArchiveSlimDTO],
        range: StatsRange,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [Bucket] {
        guard !records.isEmpty else { return [] }
        let today = calendar.startOfDay(for: now)
        let minAllowedDay: Date?
        if let windowDays = range.days {
            minAllowedDay = calendar.date(byAdding: .day, value: -(windowDays - 1), to: today)
        } else {
            minAllowedDay = calendar.date(byAdding: .year, value: -5, to: today)
        }
        guard let minAllowedDay else { return [] }

        var counts: [Date: (finished: Int, failed: Int, cancelled: Int)] = [:]
        for record in records {
            guard let timestamp = parseTimestamp(record.completedAt ?? record.startedAt ?? record.createdAt) else { continue }
            let day = calendar.startOfDay(for: timestamp)
            guard day >= minAllowedDay && day <= today else { continue }
            var current = counts[day] ?? (0, 0, 0)
            switch record.status.lowercased() {
            case "completed", "finished", "success":
                current.finished += 1
            case "failed":
                current.failed += 1
            case "stopped", "cancelled", "canceled", "aborted", "skipped":
                current.cancelled += 1
            default:
                continue
            }
            counts[day] = current
        }

        guard !counts.isEmpty else { return [] }
        let startDay = range.days != nil ? minAllowedDay : (counts.keys.min() ?? today)
        let totalDays = max((calendar.dateComponents([.day], from: startDay, to: today).day ?? 0) + 1, 1)
        var buckets: [Bucket] = []
        buckets.reserveCapacity(totalDays)
        for offset in 0..<totalDays {
            if let day = calendar.date(byAdding: .day, value: offset, to: startDay) {
                let c = counts[day] ?? (0, 0, 0)
                buckets.append(Bucket(day: day, finished: c.finished, failed: c.failed, cancelled: c.cancelled))
            }
        }
        return buckets
    }

    static func monthlyBuckets(from buckets: [Bucket], calendar: Calendar = .current) -> [Bucket] {
        guard let first = buckets.first, let last = buckets.last else { return [] }
        let firstComponents = calendar.dateComponents([.year, .month], from: first.day)
        let lastComponents = calendar.dateComponents([.year, .month], from: last.day)
        guard let startMonth = calendar.date(from: firstComponents),
              let endMonth = calendar.date(from: lastComponents) else {
            return []
        }

        var counts: [Date: (finished: Int, failed: Int, cancelled: Int)] = [:]
        for bucket in buckets {
            let comps = calendar.dateComponents([.year, .month], from: bucket.day)
            guard let monthStart = calendar.date(from: comps) else { continue }
            var current = counts[monthStart] ?? (0, 0, 0)
            current.finished += bucket.finished
            current.failed += bucket.failed
            current.cancelled += bucket.cancelled
            counts[monthStart] = current
        }

        var result: [Bucket] = []
        var cursor = startMonth
        while cursor <= endMonth {
            let c = counts[cursor] ?? (0, 0, 0)
            result.append(Bucket(day: cursor, finished: c.finished, failed: c.failed, cancelled: c.cancelled))
            guard let next = calendar.date(byAdding: .month, value: 1, to: cursor), next > cursor else { break }
            cursor = next
        }
        return result
    }

    static func calendarWeeks(from buckets: [Bucket], calendar: Calendar = .current) -> [[Bucket?]] {
        guard let first = buckets.first else { return [] }
        let leadingEmpty = (calendar.component(.weekday, from: first.day) - calendar.firstWeekday + 7) % 7
        var flat: [Bucket?] = Array(repeating: nil, count: leadingEmpty)
        flat.append(contentsOf: buckets.map { Optional($0) })
        let remainder = flat.count % 7
        if remainder != 0 {
            flat.append(contentsOf: Array(repeating: nil, count: 7 - remainder))
        }
        return stride(from: 0, to: flat.count, by: 7).map { Array(flat[$0..<$0 + 7]) }
    }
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
