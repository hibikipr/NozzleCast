import Charts
import SwiftUI

/// The Prints tab's Statistics segment: Bambuddy's totals, energy, activity charts, and breakdowns.
struct PrintStatsView: View {
    @Environment(AppStore.self) private var store
    @State private var range: StatsRange = .month

    private func title(_ range: StatsRange) -> String {
        switch range {
        case .week: String(localized: "7 days", comment: "Statistics range")
        case .month: String(localized: "30 days", comment: "Statistics range")
        case .quarter: String(localized: "90 days", comment: "Statistics range")
        case .all: String(localized: "All time", comment: "Statistics range")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ForEach(StatsRange.allCases, id: \.self) { option in
                    FilterChip(title: title(option), isActive: range == option) { range = option }
                }
            }
            .padding(.horizontal, 16)

            if store.isShowingDemoData {
                message(String(localized: "Statistics come from your Bambuddy server. Connect one in Settings.", comment: "Statistics tab in demo mode"))
            } else if let stats = store.archiveStats, store.statsRange == range {
                content(stats)
            } else if let error = store.statsLoadError {
                message(String(localized: "Couldn't load statistics: \(error)", comment: "Statistics load error"))
            } else {
                ProgressView().tint(NCColor.accentLight)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
            }
        }
        // Reloads when the range changes, and cancels the load still running for the old one.
        .task(id: range) { await store.loadStats(range: range) }
    }

    @ViewBuilder private func content(_ stats: BambuddyArchiveStatsDTO) -> some View {
        if stats.totalPrints == 0 {
            message(String(localized: "No prints in this period.", comment: "Statistics: empty range"))
        } else {
            let tiles = [
                tile(String(localized: "Prints", comment: "Statistics tile"), "\(stats.totalPrints)"),
                tile(String(localized: "Success rate", comment: "Statistics tile"),
                     stats.successRate.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "–"),
                tile(String(localized: "Print time", comment: "Statistics tile"), Self.hours(stats.totalPrintTimeHours)),
                tile(String(localized: "Filament", comment: "Statistics tile"), Self.grams(stats.totalFilamentGrams)),
            ]
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(tiles.indices, id: \.self) { tiles[$0] }
            }
            .padding(.horizontal, 16)

            let dailyBuckets = DailyPrintActivity.build(from: store.archiveSlimRecords, range: range)
            outcomeCard(stats, buckets: dailyBuckets)

            if !dailyBuckets.isEmpty {
                activityCard(dailyBuckets)
            }

            if let kwh = stats.totalEnergyKwh, kwh > 0 {
                energyCard(kwh: kwh, cost: stats.totalEnergyCost, warmingUp: stats.energyDataWarmingUp == true)
            }

            if stats.totalCost > 0 {
                // Bambuddy doesn't say which currency its cost settings use, so no symbol.
                breakdown(String(localized: "Cost", comment: "Statistics section"), costRows(for: stats))
            }
            if !stats.filamentTypeCounts.isEmpty {
                bars(String(localized: "Prints by filament", comment: "Statistics section"), stats.filamentTypeCounts)
            }
            let printers = stats.printerCounts(liveNames: store.printerNamesByID)
            if printers.count > 1 {
                bars(String(localized: "Prints by printer", comment: "Statistics section"), printers)
            }
            if let reasons = store.failureAnalysis?.reasonCounts, !reasons.isEmpty {
                bars(String(localized: "Why prints failed", comment: "Statistics section"), reasons, tint: NCColor.statusError)
            }
        }
    }

    private func tile(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .ncFont(size: 24, weight: .bold, relativeTo: .title2)
                .foregroundStyle(NCColor.textPrimary)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            Text(label)
                .ncFont(size: 12.5, relativeTo: .caption)
                .foregroundStyle(NCColor.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassCard(cornerRadius: 18)
        .accessibilityElement(children: .combine)
    }

    private struct OutcomeSlice: Identifiable {
        var label: String
        var count: Int
        var color: Color
        var id: String { label }
    }

    private func outcomeCard(_ stats: BambuddyArchiveStatsDTO, buckets: [DailyPrintActivity.Bucket]) -> some View {
        var finished = stats.successfulPrints
        var failed = stats.failedPrints
        var cancelled = stats.cancelledPrints ?? 0
        // Bambuddy counts "aborted" prints as failed, but the activity bars file them under cancelled.
        // When the print records cover the whole range (same total as the server), use their split so the
        // donut and the bars agree. Otherwise keep the server's numbers.
        let recordTotal = buckets.reduce(0) { $0 + $1.total }
        if recordTotal > 0, recordTotal == stats.totalPrints {
            finished = buckets.reduce(0) { $0 + $1.finished }
            failed = buckets.reduce(0) { $0 + $1.failed }
            cancelled = buckets.reduce(0) { $0 + $1.cancelled }
        }
        let slices: [OutcomeSlice] = [
            OutcomeSlice(label: String(localized: "Finished", comment: "Statistics outcome"), count: finished, color: NCColor.statusPrinting),
            OutcomeSlice(label: String(localized: "Failed", comment: "Statistics outcome"), count: failed, color: NCColor.statusError),
            OutcomeSlice(label: String(localized: "Cancelled", comment: "Statistics outcome"), count: cancelled, color: NCColor.statusWarning),
        ]
        let nonZero = slices.filter { $0.count > 0 }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                Chart(nonZero) { slice in
                    SectorMark(
                        angle: .value("Count", slice.count),
                        innerRadius: .ratio(0.62),
                        angularInset: 2
                    )
                    .foregroundStyle(slice.color)
                    .cornerRadius(3)
                }
                .frame(width: 92, height: 92)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 7) {
                    ForEach(slices) { slice in
                        HStack(spacing: 8) {
                            Circle().fill(slice.color).frame(width: 8, height: 8)
                            Text(slice.label)
                                .foregroundStyle(NCColor.textSecondary)
                            Spacer()
                            Text("\(slice.count)")
                                .monospacedDigit()
                                .foregroundStyle(NCColor.textPrimary)
                        }
                        .ncFont(size: 13, relativeTo: .footnote)
                    }
                }
            }
            if let yield = store.failureAnalysis?.yieldRate, let rejected = store.failureAnalysis?.rejectedPrints, rejected > 0 {
                Text("\(rejected) finished prints were rated Rejected, so \((yield / 100).formatted(.percent.precision(.fractionLength(0)))) came out usable.",
                     comment: "Statistics: share of prints rated good, after rejects")
                    .ncFont(size: 12, relativeTo: .caption)
                    .foregroundStyle(NCColor.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassCard(cornerRadius: 18)
        .padding(.horizontal, 16)
    }

    private func energyCard(kwh: Double, cost: Double?, warmingUp: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "bolt.fill")
                    .foregroundStyle(NCColor.statusWarning)
                Text("Energy", comment: "Statistics energy section")
                    .ncFont(size: 13, weight: .semibold, relativeTo: .subheadline)
                    .foregroundStyle(NCColor.textSecondary)
            }
            HStack(alignment: .firstTextBaseline) {
                Text("\(kwh.formatted(.number.precision(.fractionLength(1)))) kWh")
                    .ncFont(size: 22, weight: .bold, relativeTo: .title3)
                    .foregroundStyle(NCColor.textPrimary)
                    .monospacedDigit()
                Spacer()
                if let cost, cost > 0 {
                    Text(cost.formatted(.number.precision(.fractionLength(2))))
                        .ncFont(size: 15, weight: .semibold, relativeTo: .subheadline)
                        .foregroundStyle(NCColor.textSecondary)
                        .monospacedDigit()
                }
            }
            if warmingUp {
                Text("Energy history is still warming up on your server.", comment: "Statistics energy warming up note")
                    .ncFont(size: 11.5, relativeTo: .caption2)
                    .foregroundStyle(NCColor.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassCard(cornerRadius: 18)
        .padding(.horizontal, 16)
    }

    private struct ActivityBarSeries: Identifiable {
        var day: Date
        var outcome: String
        var count: Int
        var color: Color
        var id: String { "\(day.timeIntervalSince1970)-\(outcome)" }
    }

    private func activityCard(_ buckets: [DailyPrintActivity.Bucket]) -> some View {
        let calendar = Calendar.current
        let useMonthlyBars = range == .all && buckets.count > 90
        let chartBuckets = useMonthlyBars ? DailyPrintActivity.monthlyBuckets(from: buckets, calendar: calendar) : buckets
        let barUnit: Calendar.Component = useMonthlyBars ? .month : .day
        let series: [ActivityBarSeries] = chartBuckets.flatMap { bucket in
            [
                ActivityBarSeries(day: bucket.day, outcome: "Finished", count: bucket.finished, color: NCColor.statusPrinting),
                ActivityBarSeries(day: bucket.day, outcome: "Failed", count: bucket.failed, color: NCColor.statusError),
                ActivityBarSeries(day: bucket.day, outcome: "Cancelled", count: bucket.cancelled, color: NCColor.statusWarning),
            ].filter { $0.count > 0 }
        }
        let startDay = chartBuckets.first?.day ?? Date()
        let endDay = chartBuckets.last.flatMap { calendar.date(byAdding: barUnit, value: 1, to: $0.day) } ?? startDay
        let spansMultipleYears = useMonthlyBars && calendar.component(.year, from: startDay) != calendar.component(.year, from: chartBuckets.last?.day ?? startDay)
        let xAxisFormat: Date.FormatStyle = if useMonthlyBars && spansMultipleYears {
            .dateTime.month(.abbreviated).year(.twoDigits)
        } else if useMonthlyBars {
            .dateTime.month(.abbreviated)
        } else {
            .dateTime.month(.abbreviated).day()
        }
        return VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "Print activity", comment: "Statistics activity chart header"))
                .ncFont(size: 13, weight: .semibold, relativeTo: .subheadline)
                .foregroundStyle(NCColor.textSecondary)

            Chart(series) { item in
                BarMark(
                    x: .value("Day", item.day, unit: barUnit),
                    y: .value("Prints", item.count)
                )
                .foregroundStyle(item.color)
                .cornerRadius(2)
            }
            .chartXScale(domain: startDay...endDay)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) {
                    AxisValueLabel(format: xAxisFormat)
                        .foregroundStyle(NCColor.textTertiary)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) {
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.06))
                    AxisValueLabel().foregroundStyle(NCColor.textTertiary)
                }
            }
            .frame(height: 120)

            if range != .week {
                activityHeatmap(buckets)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassCard(cornerRadius: 18)
        .padding(.horizontal, 16)
    }

    private func activityHeatmap(_ buckets: [DailyPrintActivity.Bucket]) -> some View {
        ActivityHeatmap(buckets: buckets)
    }

    private func bars(_ title: String, _ rows: [(name: String, count: Int)], tint: Color = NCColor.accent) -> some View {
        let displayed = Array(rows.prefix(8))
        let maxCount = max(displayed.map(\.count).max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 12) {
            Text(title).ncFont(size: 13, weight: .semibold, relativeTo: .subheadline).foregroundStyle(NCColor.textSecondary)
            VStack(spacing: 10) {
                ForEach(displayed, id: \.name) { row in
                    let fraction = CGFloat(row.count) / CGFloat(maxCount)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(row.name)
                                .ncFont(size: 13.5, weight: .medium, relativeTo: .footnote)
                                .foregroundStyle(NCColor.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 8)
                            Text("\(row.count)")
                                .ncFont(size: 13, weight: .semibold, relativeTo: .footnote)
                                .monospacedDigit()
                                .foregroundStyle(NCColor.textSecondary)
                        }
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.white.opacity(0.08))
                                Capsule()
                                    .fill(tint.opacity(0.88))
                                    .frame(width: max(proxy.size.width * fraction, 6))
                            }
                        }
                        .frame(height: 7)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassCard(cornerRadius: 18)
        .padding(.horizontal, 16)
    }

    private func breakdown(_ title: String, _ rows: [(name: String, value: String)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).ncFont(size: 13, weight: .semibold, relativeTo: .subheadline).foregroundStyle(NCColor.textSecondary)
            ForEach(rows, id: \.name) { row in
                HStack {
                    Text(row.name)
                    Spacer()
                    Text(row.value).monospacedDigit()
                }
                .ncFont(size: 13.5, relativeTo: .footnote)
                .foregroundStyle(NCColor.textPrimary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassCard(cornerRadius: 18)
        .padding(.horizontal, 16)
    }

    private func costRows(for stats: BambuddyArchiveStatsDTO) -> [(name: String, value: String)] {
        var rows: [(name: String, value: String)] = [
            (name: String(localized: "Filament and wear", comment: "Statistics cost row"),
             value: stats.totalCost.formatted(.number.precision(.fractionLength(2)))),
        ]
        if let wear = stats.totalWearCost, wear > 0 {
            rows.append((name: String(localized: "Printer wear", comment: "Statistics wear row"),
                         value: wear.formatted(.number.precision(.fractionLength(2)))))
        }
        return rows
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .ncFont(size: 13, relativeTo: .footnote)
            .foregroundStyle(NCColor.textTertiary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 32)
            .padding(.top, 40)
    }

    /// "142 h" from 142.4, "1,204 h" for large totals.
    static func hours(_ hours: Double) -> String {
        Measurement(value: hours, unit: UnitDuration.hours)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    /// Grams up to 999, then kilograms with one decimal.
    static func grams(_ grams: Double) -> String {
        if grams >= 1000 {
            return Measurement(value: grams / 1000, unit: UnitMass.kilograms)
                .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(1))))
        }
        return Measurement(value: grams, unit: UnitMass.grams)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))))
    }
}


/// Weekday-by-week grid of print counts. It always fits the card width (cells shrink for long ranges, so it never
/// scrolls sideways) and labels the columns with month names.
private struct ActivityHeatmap: View {
    let buckets: [DailyPrintActivity.Bucket]
    @State private var width: CGFloat = 0

    private let labelWidth: CGFloat = 18
    private let labelGap: CGFloat = 6
    private let maxCell: CGFloat = 22

    var body: some View {
        let calendar = Calendar.current
        let weeks = DailyPrintActivity.calendarWeeks(from: buckets, calendar: calendar)
        let maxCount = max(buckets.map(\.total).max() ?? 1, 1)
        let gridWidth = max((width > 0 ? width : 300) - labelWidth - labelGap, 1)
        let count = max(weeks.count, 1)
        let spacing: CGFloat = gridWidth / CGFloat(count) < 9 ? 1.5 : 3
        let cell = min(max((gridWidth - spacing * CGFloat(count - 1)) / CGFloat(count), 2), maxCell)
        let pitch = cell + spacing
        let symbols = calendar.veryShortWeekdaySymbols
        let labels = monthLabels(weeks, calendar: calendar, pitch: pitch, gridWidth: gridWidth)
        return VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topLeading) {
                ForEach(labels, id: \.column) { label in
                    Text(label.text)
                        .ncFont(size: 9.5, weight: .medium, relativeTo: .caption2)
                        .foregroundStyle(NCColor.textTertiary)
                        .fixedSize()
                        .offset(x: CGFloat(label.column) * pitch)
                }
            }
            .padding(.leading, labelWidth + labelGap)
            .frame(maxWidth: .infinity, minHeight: 12, alignment: .topLeading)
            .accessibilityHidden(true)

            HStack(alignment: .top, spacing: labelGap) {
                VStack(spacing: spacing) {
                    ForEach(0..<7, id: \.self) { row in
                        Text(row % 2 == 1 ? symbols[((calendar.firstWeekday - 1) + row) % 7] : "")
                            .ncFont(size: 9.5, weight: .medium, relativeTo: .caption2)
                            .foregroundStyle(NCColor.textTertiary)
                            .lineLimit(1)
                            .fixedSize()
                            .frame(width: labelWidth, height: cell, alignment: .leading)
                    }
                }
                .accessibilityHidden(true)

                HStack(alignment: .top, spacing: spacing) {
                    ForEach(weeks.indices, id: \.self) { weekIndex in
                        let week = weeks[weekIndex]
                        VStack(spacing: spacing) {
                            ForEach(0..<week.count, id: \.self) { dayIndex in
                                if let bucket = week[dayIndex] {
                                    let intensity = bucket.total == 0 ? 0.0 : Double(bucket.total) / Double(maxCount)
                                    RoundedRectangle(cornerRadius: min(3, cell / 4), style: .continuous)
                                        .fill(bucket.total == 0 ? Color.white.opacity(0.06) : NCColor.accent.opacity(0.28 + 0.72 * intensity))
                                        .frame(width: cell, height: cell)
                                        .accessibilityLabel("\(bucket.day.formatted(date: .abbreviated, time: .omitted)): \(bucket.total) prints")
                                } else {
                                    Color.clear.frame(width: cell, height: cell)
                                }
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 2)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private struct MonthLabel {
        var column: Int
        var text: String
    }

    /// One label where a new month starts, skipping any that would overlap the previous label or run past the edge.
    private func monthLabels(_ weeks: [[DailyPrintActivity.Bucket?]], calendar: Calendar, pitch: CGFloat, gridWidth: CGFloat) -> [MonthLabel] {
        let days = weeks.compactMap { $0.compactMap { $0 }.first?.day }
        guard let first = days.first, let last = days.last else { return [] }
        let multiYear = calendar.component(.year, from: first) != calendar.component(.year, from: last)
        let style: Date.FormatStyle = multiYear ? .dateTime.month(.abbreviated).year(.twoDigits) : .dateTime.month(.abbreviated)
        let textWidth: CGFloat = multiYear ? 44 : 30
        var result: [MonthLabel] = []
        var lastMonth: Int?
        var lastEnd: CGFloat = -.infinity
        for (index, week) in weeks.enumerated() {
            guard let day = week.compactMap({ $0 }).first?.day else { continue }
            let month = calendar.component(.month, from: day)
            guard month != lastMonth else { continue }
            lastMonth = month
            let x = CGFloat(index) * pitch
            guard x >= lastEnd, x + textWidth <= gridWidth + 8 else { continue }
            result.append(MonthLabel(column: index, text: day.formatted(style)))
            lastEnd = x + textWidth + 4
        }
        return result
    }
}
