import NozzleCastShared
import SwiftUI
import WidgetKit

struct WatchComplicationEntry: TimelineEntry {
    let date: Date
    let snapshot: WatchFleetSnapshot
}

struct WatchComplicationProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchComplicationEntry {
        WatchComplicationEntry(
            date: Date(),
            snapshot: WatchFleetSnapshot(printers: [
                WatchPrinterSnapshot(
                    id: "placeholder",
                    name: "X1C",
                    model: "X1C",
                    stateRaw: "printing",
                    jobName: "Benchy.3mf",
                    progress: 0.64,
                    estimatedEndAt: Date().addingTimeInterval(1800)
                )
            ])
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (WatchComplicationEntry) -> Void) {
        let loaded = WatchSnapshotStore.load() ?? placeholder(in: context).snapshot
        completion(WatchComplicationEntry(date: Date(), snapshot: loaded))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchComplicationEntry>) -> Void) {
        let loaded = WatchSnapshotStore.load() ?? WatchFleetSnapshot(printers: [])
        let now = Date()
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: now) ?? now.addingTimeInterval(900)
        completion(Timeline(entries: [WatchComplicationEntry(date: now, snapshot: loaded)], policy: .after(next)))
    }
}

struct WatchComplicationView: View {
    var entry: WatchComplicationEntry
    @Environment(\.widgetFamily) private var family

    private var printer: WatchPrinterSnapshot? { entry.snapshot.primaryPrinter }

    var body: some View {
        Group {
            if let printer {
                switch family {
                case .accessoryCircular:
                    circular(printer)
                case .accessoryRectangular:
                    rectangular(printer)
                case .accessoryCorner:
                    corner(printer)
                default:
                    inline(printer)
                }
            } else {
                Label("NozzleCast", systemImage: "printer.fill")
                    .font(.caption2)
            }
        }
        .containerBackground(.clear, for: .widget)
    }

    private func circular(_ printer: WatchPrinterSnapshot) -> some View {
        Gauge(value: printer.isActive ? (printer.progress ?? 0) : 0) {
            Image(systemName: printer.hasAlert ? "exclamationmark.triangle.fill" : "printer.fill")
        } currentValueLabel: {
            Text(printer.isActive ? "\(Int(((printer.progress ?? 0) * 100).rounded()))%" : "—")
                .monospacedDigit()
        }
        .gaugeStyle(.accessoryCircular)
    }

    private func rectangular(_ printer: WatchPrinterSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: printer.hasAlert ? "exclamationmark.triangle.fill" : "printer.fill")
                Text(printer.name)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            if printer.isActive {
                ProgressView(value: printer.progress ?? 0)
                HStack {
                    Text("\(Int(((printer.progress ?? 0) * 100).rounded()))%")
                        .monospacedDigit()
                    Spacer()
                    if let end = printer.estimatedEndAt, end > entry.date {
                        Text(end, style: .relative)
                            .lineLimit(1)
                    }
                }
                .font(.caption2)
            } else {
                Text(printer.stateRaw.capitalized)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func corner(_ printer: WatchPrinterSnapshot) -> some View {
        Text(printer.isActive ? "\(Int(((printer.progress ?? 0) * 100).rounded()))%" : "—")
            .widgetLabel {
                Gauge(value: printer.isActive ? (printer.progress ?? 0) : 0) {
                    Text(printer.name)
                }
            }
    }

    private func inline(_ printer: WatchPrinterSnapshot) -> some View {
        if printer.isActive {
            Label("\(printer.name) \(Int(((printer.progress ?? 0) * 100).rounded()))%", systemImage: "printer.fill")
        } else {
            Label("\(printer.name) · \(printer.stateRaw.capitalized)", systemImage: "printer.fill")
        }
    }
}

struct WatchPrintComplication: Widget {
    let kind = "WatchPrintComplication"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchComplicationProvider()) { entry in
            WatchComplicationView(entry: entry)
        }
        .configurationDisplayName("Print Status")
        .description("Live progress and ETA for your active 3D print.")
        .supportedFamilies([
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline,
            .accessoryCorner,
        ])
    }
}

@main
struct NozzleCastWatchWidgetsBundle: WidgetBundle {
    var body: some Widget {
        WatchPrintComplication()
    }
}
