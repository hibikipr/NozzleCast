import SwiftUI

// MARK: - Snippet Snapshots

nonisolated struct PrintStatusSnippetSnapshot: Sendable {
    struct PrinterSummary: Sendable, Identifiable {
        let id: String
        let name: String
        let model: String
        let status: String
        let stateRaw: String
        let jobName: String?
        let progress: Double?
        let etaText: String?
        let layerText: String?
        let stageDetail: String?
        let nozzleTempC: Int
        let bedTempC: Int
        let warningCount: Int
    }

    let title: String
    let printers: [PrinterSummary]
    let isSinglePrinter: Bool
}

nonisolated struct FilamentSearchSnippetSnapshot: Sendable {
    struct Row: Sendable, Identifiable {
        let id: String
        let brand: String
        let materialWithSubtype: String
        let colorName: String
        let colorHex: String
        let remainingGrams: Int
        let remainingPercent: Int
        let isLowStock: Bool
        let location: String
    }

    let heading: String
    let totalCount: Int
    let rows: [Row]
}

nonisolated struct PrinterAlertsSnippetSnapshot: Sendable {
    struct AlertRow: Sendable, Identifiable {
        let id: String
        let printerName: String
        let title: String
        let detail: String
        let isCritical: Bool
    }

    let heading: String
    let rows: [AlertRow]
}

nonisolated struct PrintQueueSnippetSnapshot: Sendable {
    struct QueueRow: Sendable, Identifiable {
        let id: String
        let name: String
        let destination: String
        let statusLabel: String
        let waitingReason: String?
    }

    let heading: String
    let totalCount: Int
    let rows: [QueueRow]
}

// MARK: - Shared Snippet Chrome

private struct SnippetContainer<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NCColor.canvasBackground)
        .preferredColorScheme(.dark)
    }
}

private func stateColor(for stateRaw: String) -> Color {
    switch stateRaw {
    case "printing": NCColor.statusPrinting
    case "paused": NCColor.statusWarning
    case "failed": NCColor.statusError
    case "finished": NCColor.accentLight
    case "offline": NCColor.statusOffline
    default: NCColor.textSecondary
    }
}

// MARK: - Print Status Snippet

struct PrintStatusSnippetView: View {
    let snapshot: PrintStatusSnippetSnapshot

    var body: some View {
        SnippetContainer {
            if snapshot.printers.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "printer.fill")
                        .foregroundStyle(NCColor.textSecondary)
                    Text("No printers available")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                }
            } else if snapshot.isSinglePrinter, let p = snapshot.printers.first {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name)
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.white)
                            Text(p.model)
                                .font(.caption)
                                .foregroundStyle(NCColor.textSecondary)
                        }
                        Spacer()
                        Text(p.status)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(stateColor(for: p.stateRaw))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(stateColor(for: p.stateRaw).opacity(0.16)))
                    }

                    if let jobName = p.jobName {
                        Text(jobName)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }

                    if let progress = p.progress {
                        VStack(alignment: .leading, spacing: 4) {
                            ProgressView(value: min(max(progress, 0), 1))
                                .tint(stateColor(for: p.stateRaw))
                            HStack(spacing: 6) {
                                Text(progress, format: .percent.precision(.fractionLength(0)))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                if let layerText = p.layerText {
                                    Text("· Layer \(layerText)")
                                        .font(.caption)
                                        .foregroundStyle(NCColor.textSecondary)
                                }
                                Spacer()
                                if let etaText = p.etaText {
                                    Text("\(etaText) left")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(NCColor.accentLight)
                                }
                            }
                        }
                    }

                    if let stageDetail = p.stageDetail {
                        Text(stageDetail)
                            .font(.caption)
                            .foregroundStyle(NCColor.textSecondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 12) {
                        Label("\(p.nozzleTempC)°C", systemImage: "flame.fill")
                        Label("\(p.bedTempC)°C", systemImage: "square.grid.2x2")
                        if p.warningCount > 0 {
                            Label("\(p.warningCount) warning", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(NCColor.statusWarning)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(NCColor.textSecondary)
                }
            } else {
                Text(snapshot.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)

                ForEach(snapshot.printers.prefix(4)) { p in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(stateColor(for: p.stateRaw))
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white)
                            Text(p.jobName ?? "\(p.model) · \(p.status)")
                                .font(.caption)
                                .foregroundStyle(NCColor.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if let progress = p.progress {
                            Text(progress, format: .percent.precision(.fractionLength(0)))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(stateColor(for: p.stateRaw))
                        } else {
                            Text(p.status)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(stateColor(for: p.stateRaw))
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Filament Search Snippet

struct FilamentSearchSnippetView: View {
    let snapshot: FilamentSearchSnippetSnapshot

    var body: some View {
        SnippetContainer {
            HStack {
                Text(snapshot.heading)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text("\(snapshot.totalCount)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(NCColor.textSecondary)
            }

            if snapshot.rows.isEmpty {
                Text("No matching spools in your inventory.")
                    .font(.caption)
                    .foregroundStyle(NCColor.textSecondary)
            } else {
                ForEach(snapshot.rows.prefix(5)) { row in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(Color(hex: row.colorHex))
                            .frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(row.brand) \(row.materialWithSubtype) · \(row.colorName)")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(row.location)
                                .font(.caption)
                                .foregroundStyle(NCColor.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            Text("\(row.remainingGrams)g")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(row.isLowStock ? NCColor.statusWarning : .white)
                            Text("\(row.remainingPercent)%")
                                .font(.caption2)
                                .foregroundStyle(NCColor.textSecondary)
                        }
                    }
                }
                if snapshot.totalCount > snapshot.rows.prefix(5).count {
                    Text("+\(snapshot.totalCount - snapshot.rows.prefix(5).count) more")
                        .font(.caption)
                        .foregroundStyle(NCColor.textTertiary)
                }
            }
        }
    }
}

// MARK: - Printer Alerts Snippet

struct PrinterAlertsSnippetView: View {
    let snapshot: PrinterAlertsSnippetSnapshot

    var body: some View {
        SnippetContainer {
            Text(snapshot.heading)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)

            if snapshot.rows.isEmpty {
                Label("All printers clear — no active warnings or due maintenance.", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(NCColor.statusPrinting)
            } else {
                ForEach(snapshot.rows.prefix(5)) { row in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: row.isCritical ? "exclamationmark.triangle.fill" : "wrench.and.screwdriver.fill")
                            .font(.caption)
                            .foregroundStyle(row.isCritical ? NCColor.statusError : NCColor.statusWarning)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(row.printerName) · \(row.title)")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(row.detail)
                                .font(.caption)
                                .foregroundStyle(NCColor.textSecondary)
                                .lineLimit(2)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Print Queue Snippet

struct PrintQueueSnippetView: View {
    let snapshot: PrintQueueSnippetSnapshot

    var body: some View {
        SnippetContainer {
            HStack {
                Text(snapshot.heading)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text("\(snapshot.totalCount)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(NCColor.textSecondary)
            }

            if snapshot.rows.isEmpty {
                Text("The print queue is empty.")
                    .font(.caption)
                    .foregroundStyle(NCColor.textSecondary)
            } else {
                ForEach(snapshot.rows.prefix(5)) { row in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(row.waitingReason ?? row.destination)
                                .font(.caption)
                                .foregroundStyle(row.waitingReason != nil ? NCColor.statusWarning : NCColor.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text(row.statusLabel)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(NCColor.accentLight)
                    }
                }
            }
        }
    }
}
