import WidgetKit
import SwiftUI
import NozzleCastShared

/// "Will this spool last?": each AMS slot with its colour name and what's left, a bar that turns
/// orange below the spool's low-stock level, and a count of low spools. Same data, timeline and
/// printer choice as the AMS Colors widget (`AMSProvider`), drawn for stock instead of colour.
/// A slot without an inventory spool shows its material only.

// MARK: - Pieces

/// "720g", or nil when the slot has no inventory spool.
private func grams(_ tray: AMSTraySnapshot) -> String? {
    tray.remainingGrams.map { "\($0)g" }
}

private func spokenStock(_ tray: AMSTraySnapshot) -> String {
    if tray.isEmpty { return String(localized: "Empty slot") }
    var parts = [tray.materialLabel, tray.colorName].compactMap { $0 }
    if let g = tray.remainingGrams { parts.append(String(localized: "\(g) grams left")) }
    if tray.isLow == true { parts.append(String(localized: "low")) }
    return parts.joined(separator: ", ")
}

/// Small: a ring per slot that empties as the spool does, the spool's colour inside.
private struct StockRing: View {
    let tray: AMSTraySnapshot
    let size: CGFloat

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                if tray.isEmpty {
                    Circle().stroke(Color.white.opacity(0.2), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                } else {
                    Circle().stroke(Color.white.opacity(0.1), lineWidth: 4)
                    if let fraction = tray.remainingFraction {
                        Circle()
                            .trim(from: 0, to: max(fraction, 0.02))
                            .stroke(tray.isLow == true ? lowStockOrange : accentBlue, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    SlotSwatch(tray: tray, shape: Circle())
                        .padding(6)
                }
            }
            .frame(width: size, height: size)
            Text(tray.isEmpty ? String(localized: "Empty") : (grams(tray) ?? MaterialLabel.short(tray.materialLabel) ?? "—"))
                .font(.system(size: 9.5, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(tray.isLow == true ? lowStockOrange : Color.white.opacity(0.6))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenStock(tray))
    }
}

/// Medium and large: swatch, "PLA Sunset Orange", the bar, grams.
private struct StockRow: View {
    let tray: AMSTraySnapshot

    var body: some View {
        HStack(spacing: 8) {
            SlotSwatch(tray: tray, shape: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .frame(width: 18, height: 18)
            if tray.isEmpty {
                Text("Empty slot")
                    .font(.caption2.italic())
                    .foregroundStyle(Color.white.opacity(0.4))
                Spacer(minLength: 0)
            } else {
                let material = Text(MaterialLabel.short(tray.materialLabel) ?? "—").fontWeight(.semibold).foregroundColor(.white)
                let colorName = Text(tray.colorName.map { " " + $0 } ?? "").foregroundColor(Color.white.opacity(0.45))
                Text("\(material)\(colorName)")
                    .font(.caption2)
                    .lineLimit(1)
                    .frame(width: 128, alignment: .leading)
                if let fraction = tray.remainingFraction {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.1))
                            Capsule()
                                .fill(tray.isLow == true ? lowStockOrange : accentBlue)
                                .frame(width: max(proxy.size.width * fraction, 3))
                        }
                    }
                    .frame(height: 5)
                    Text(grams(tray) ?? "")
                        .font(.caption2.weight(tray.isLow == true ? .bold : .regular))
                        .monospacedDigit()
                        .foregroundStyle(tray.isLow == true ? lowStockOrange : Color.white.opacity(0.6))
                        .frame(width: 42, alignment: .trailing)
                } else {
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(height: 22)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenStock(tray))
    }
}

private struct LowBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text("\(count) low")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(lowStockOrange)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(lowStockOrange.opacity(0.15), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
}

// MARK: - Sizes

private struct StockSmallView: View {
    let printer: PrinterAMSSnapshot

    var body: some View {
        let slots = printer.slots
        let columns = slots.count <= 4 ? 2 : 3
        let lowCount = slots.reduce(0) { $0 + ($1.tray.isLow == true ? 1 : 0) }

        // The small canvas differs by device (an iPad mini's is shorter than an iPhone's), so try
        // the roomy layout first and fall back to smaller rings rather than clip the labels.
        ViewThatFits(in: .vertical) {
            content(slots: slots, columns: columns, lowCount: lowCount, ring: columns == 2 ? 44 : 30, gap: 8)
            content(slots: slots, columns: columns, lowCount: lowCount, ring: columns == 2 ? 34 : 26, gap: 4)
            content(slots: slots, columns: columns, lowCount: lowCount, ring: columns == 2 ? 28 : 22, gap: 3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func content(slots: [AMSSlot], columns: Int, lowCount: Int, ring: CGFloat, gap: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: gap) {
            HStack {
                Text(printer.printerName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                LowBadge(count: lowCount)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: gap) {
                ForEach(slots) { slot in
                    StockRing(tray: slot.tray, size: ring)
                }
            }
        }
    }
}

/// Up to `rowLimit` rows across the printers (each printer's name counts as one), then
/// "+N more slots".
private struct StockList: View {
    let printers: [PrinterAMSSnapshot]
    let rowLimit: Int
    var showsPrinterNames: Bool

    private func computeShown() -> (items: [(printer: PrinterAMSSnapshot, slots: [AMSSlot])], hidden: Int) {
        var left = rowLimit
        var out: [(PrinterAMSSnapshot, [AMSSlot])] = []
        var shownSlots = 0
        for printer in printers {
            let header = showsPrinterNames ? 1 : 0
            guard left > header else { break }
            let slots = printer.slots
            let take = min(slots.count, left - header)
            out.append((printer, Array(slots.prefix(take))))
            shownSlots += take
            left -= header + take
        }
        let totalSlots = printers.reduce(0) { $0 + $1.slotCount }
        return (out, totalSlots - shownSlots)
    }

    var body: some View {
        let result = computeShown()
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(result.items.enumerated()), id: \.offset) { index, entry in
                if showsPrinterNames {
                    if index > 0 { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.vertical, 2) }
                    PrinterHeader(printer: entry.printer, trailing: nil)
                }
                ForEach(entry.slots) { slot in StockRow(tray: slot.tray) }
            }
            if result.hidden > 0 {
                Text("+^[\(result.hidden) more slot](inflect: true)", comment: "Filament Stock widget: slots that didn't fit")
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.4))
            }
        }
    }
}

private struct StockMediumView: View {
    let printer: PrinterAMSSnapshot
    let capturedAt: Date?

    var body: some View {
        // On a shorter canvas (iPad mini) the staleness stamp is the first thing to go.
        ViewThatFits(in: .vertical) {
            content(showsStamp: true)
            content(showsStamp: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func content(showsStamp: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                PrinterHeader(printer: printer, trailing: nil)
                LowBadge(count: printer.lowCount)
            }
            StockList(printers: [printer], rowLimit: 4, showsPrinterNames: false)
            Spacer(minLength: 0)
            if showsStamp { StaleStamp(capturedAt: capturedAt, compact: true) }
        }
    }
}

private struct StockLargeView: View {
    let printers: [PrinterAMSSnapshot]
    let capturedAt: Date?

    var body: some View {
        // An iPad mini's large canvas is shorter than an iPhone's: show fewer rows, then drop the
        // staleness stamp, instead of letting WidgetKit clip the top and bottom.
        ViewThatFits(in: .vertical) {
            content(rowLimit: 11, showsStamp: true)
            content(rowLimit: 9, showsStamp: true)
            content(rowLimit: 8, showsStamp: false)
            content(rowLimit: 7, showsStamp: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func content(rowLimit: Int, showsStamp: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("FILAMENT IN AMS")
                    .font(.caption2.weight(.semibold))
                    .tracking(0.5)
                    .foregroundStyle(Color.white.opacity(0.4))
                Spacer()
                LowBadge(count: printers.reduce(0) { $0 + $1.lowCount })
            }
            StockList(printers: printers, rowLimit: rowLimit, showsPrinterNames: true)
            Spacer(minLength: 0)
            if showsStamp {
                HStack {
                    Spacer()
                    StaleStamp(capturedAt: capturedAt)
                }
            }
        }
    }
}

// MARK: - Entry & widget

struct FilamentStockEntryView: View {
    var entry: AMSEntry
    @Environment(\.widgetFamily) private var family

    /// Printers with low spools first, then printing ones.
    private var ordered: [PrinterAMSSnapshot] {
        entry.printers
            .map { (printer: $0, hasLow: $0.hasLowStock) }
            .sorted { a, b in
                if a.hasLow != b.hasLow { return a.hasLow }
                return a.printer.isPrinting && !b.printer.isPrinting
            }
            .map(\.printer)
    }

    var body: some View {
        Group {
            if let first = ordered.first {
                switch family {
                case .systemSmall: StockSmallView(printer: first)
                case .systemLarge: StockLargeView(printers: ordered, capturedAt: entry.capturedAt)
                default: StockMediumView(printer: first, capturedAt: entry.capturedAt)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "printer")
                        .font(.title2)
                        .foregroundStyle(Color.white.opacity(0.3))
                    Text("Open NozzleCast to see your filament")
                        .font(.caption.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Color.white.opacity(0.75))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .containerBackground(widgetBG, for: .widget)
        .widgetURL(amsDeepLink)
    }
}

struct FilamentStockWidget: Widget {
    let kind = "FilamentStockWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: AMSWidgetIntent.self, provider: AMSProvider()) { entry in
            FilamentStockEntryView(entry: entry)
        }
        .configurationDisplayName("Filament Stock")
        .description("What's left on each spool in your AMS, and which are running low.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

#Preview("Stock – Small", as: .systemSmall) {
    FilamentStockWidget()
} timeline: {
    AMSEntry(date: .now, capturedAt: .now.addingTimeInterval(-240), printers: AMSProvider.mockPrinters())
}

#Preview("Stock – Medium", as: .systemMedium) {
    FilamentStockWidget()
} timeline: {
    AMSEntry(date: .now, capturedAt: .now.addingTimeInterval(-240), printers: AMSProvider.mockPrinters())
}

#Preview("Stock – Large", as: .systemLarge) {
    FilamentStockWidget()
} timeline: {
    AMSEntry(date: .now, capturedAt: .now.addingTimeInterval(-240), printers: AMSProvider.mockPrinters())
}
