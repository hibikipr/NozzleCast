import SwiftUI

/// The Prints tab's Statistics segment: Bambuddy's totals for a date range.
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

            outcomeCard(stats)

            if stats.totalCost > 0 {
                // Bambuddy doesn't say which currency its cost settings use, so no symbol.
                breakdown(String(localized: "Cost", comment: "Statistics section"),
                          [(name: String(localized: "Filament and wear", comment: "Statistics cost row"),
                            value: stats.totalCost.formatted(.number.precision(.fractionLength(2))))])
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

    private func outcomeCard(_ stats: BambuddyArchiveStatsDTO) -> some View {
        let cancelled = stats.cancelledPrints ?? 0
        let parts: [(String, Int, Color)] = [
            (String(localized: "Finished", comment: "Statistics outcome"), stats.successfulPrints, NCColor.statusPrinting),
            (String(localized: "Failed", comment: "Statistics outcome"), stats.failedPrints, NCColor.statusError),
            (String(localized: "Cancelled", comment: "Statistics outcome"), cancelled, NCColor.statusWarning),
        ]
        return VStack(alignment: .leading, spacing: 10) {
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    ForEach(parts.indices, id: \.self) { index in
                        if parts[index].1 > 0 {
                            Capsule().fill(parts[index].2)
                                .frame(width: max(4, proxy.size.width * CGFloat(parts[index].1) / CGFloat(max(stats.totalPrints, 1))))
                        }
                    }
                }
            }
            .frame(height: 10)
            .accessibilityHidden(true)
            HStack(spacing: 14) {
                ForEach(parts.indices, id: \.self) { index in
                    Label {
                        Text("\(parts[index].0) \(parts[index].1)")
                    } icon: {
                        Circle().fill(parts[index].2).frame(width: 8, height: 8)
                    }
                    .ncFont(size: 12.5, relativeTo: .caption)
                    .foregroundStyle(NCColor.textSecondary)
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

    private func bars(_ title: String, _ rows: [(name: String, count: Int)], tint: Color = NCColor.accent) -> some View {
        let top = max(rows.map(\.count).max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 10) {
            Text(title).ncFont(size: 13, weight: .semibold, relativeTo: .subheadline).foregroundStyle(NCColor.textSecondary)
            ForEach(rows.prefix(8), id: \.name) { row in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(row.name).lineLimit(1)
                        Spacer(minLength: 8)
                        Text("\(row.count)").monospacedDigit()
                    }
                    .ncFont(size: 13.5, relativeTo: .footnote)
                    .foregroundStyle(NCColor.textPrimary)
                    GeometryReader { proxy in
                        Capsule().fill(tint.opacity(0.85))
                            .frame(width: max(4, proxy.size.width * CGFloat(row.count) / CGFloat(top)))
                    }
                    .frame(height: 6)
                }
                .accessibilityElement(children: .combine)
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
