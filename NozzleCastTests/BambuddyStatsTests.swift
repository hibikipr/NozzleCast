import Foundation
import Testing
@testable import NozzleCast

/// Bambuddy's `/archives/stats` and `/archives/analysis/failures` bodies, as `archives.py` and
/// `failure_analysis.py` build them (Bambuddy dev, December 2026).
struct BambuddyStatsTests {
    private func decoder() -> JSONDecoder { BambuddyAPIClient.makeDecoder() }

    private let statsBody = #"""
    {"total_prints":20,"successful_prints":16,"failed_prints":3,"cancelled_prints":1,
     "total_print_time_hours":142.4,"total_filament_grams":1204.5,"total_cost":18.25,
     "prints_by_filament_type":{"PLA":12,"PETG":8,"TPU":1},
     "prints_by_printer":{"1":15,"2":5,"9":2},"printer_names":{"1":"Ultron","9":"Old P1S"},
     "average_time_accuracy":97.1,"total_energy_kwh":3.2,"total_energy_cost":0.8,"total_wear_cost":1.1,
     "energy_data_warming_up":false}
    """#

    @Test func decodesStats() throws {
        let stats = try decoder().decode(BambuddyArchiveStatsDTO.self, from: Data(statsBody.utf8))
        #expect(stats.totalPrints == 20)
        #expect(stats.cancelledPrints == 1)
        #expect(stats.totalFilamentGrams == 1204.5)
        #expect(stats.successRate == 0.8)
    }

    @Test func olderServerWithoutCancelledCount() throws {
        let body = #"{"total_prints":0,"successful_prints":0,"failed_prints":0,"total_print_time_hours":0,"total_filament_grams":0,"total_cost":0,"prints_by_filament_type":{},"prints_by_printer":{}}"#
        let stats = try decoder().decode(BambuddyArchiveStatsDTO.self, from: Data(body.utf8))
        #expect(stats.cancelledPrints == nil)
        #expect(stats.successRate == nil)
    }

    @Test func sortsBreakdownsByCount() throws {
        let stats = try decoder().decode(BambuddyArchiveStatsDTO.self, from: Data(statsBody.utf8))
        #expect(stats.filamentTypeCounts.map(\.name) == ["PLA", "PETG", "TPU"])
        // A live printer name beats the recorded one; a deleted printer keeps its recorded name;
        // one with neither falls back to its id.
        let printers = stats.printerCounts(liveNames: ["1": "Ultron 2"])
        #expect(printers.map(\.name) == ["Ultron 2", "#2", "Old P1S"])
        #expect(printers.map(\.count) == [15, 5, 2])
    }

    @Test func decodesFailureAnalysis() throws {
        let body = #"{"period_days":30,"total_prints":20,"failed_prints":3,"failure_rate":15.0,"rejected_prints":2,"yield_rate":70.0,"rejects_by_reason":{"Stringing":2},"failures_by_reason":{"Spaghetti":2,"Unknown":1},"failures_by_hour":{"9":1},"recent_failures":[],"trend":[]}"#
        let analysis = try decoder().decode(BambuddyFailureAnalysisDTO.self, from: Data(body.utf8))
        #expect(analysis.rejectedPrints == 2)
        #expect(analysis.yieldRate == 70)
        #expect(analysis.reasonCounts.map(\.name) == ["Spaghetti", "Unknown"])
    }

    @Test func rangeSendsCalendarDaysInTheDeviceZone() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Pacific/Auckland"))
        // 31 Dec 2026, 01:30 in Auckland is still 30 Dec in UTC: the day sent must be Auckland's.
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 1, minute: 30)))
        let items = StatsRange.week.queryItems(now: now, calendar: calendar)
        #expect(items.first { $0.name == "date_from" }?.value == "2026-12-25")
        #expect(items.first { $0.name == "date_to" }?.value == "2026-12-31")
        #expect(items.first { $0.name == "tz" }?.value == "Pacific/Auckland")
        #expect(StatsRange.all.queryItems().isEmpty)
    }
}
