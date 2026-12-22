import WidgetKit
import SwiftUI
import NozzleCastShared

private let inventoryDeepLink = URL(string: "nozzlecast://inventory")!

// MARK: - Pieces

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

/// True filament color for non-low bars/rings; amber warning when low.
private func stockBarColor(_ tray: AMSTraySnapshot) -> Color {
    if tray.isLow == true { return WidgetPalette.statusWarning }
    if let hex = tray.colorHex { return Color(hex: hex) }
    return WidgetPalette.accent
}

/// Small: a ring per slot tinted with the spool's true color (amber when low).
private struct StockRing: View {
    let tray: AMSTraySnapshot
    let size: CGFloat
    var renderedImage: CGImage? = nil

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let outline = tray.isLow == true ? nil : WidgetPalette.barOutlineColor(hex: tray.colorHex, colorScheme: colorScheme)
        let track = tray.isLow == true ? WidgetPalette.track : WidgetPalette.trackColor(forHex: tray.colorHex, colorScheme: colorScheme)
        let fill = stockBarColor(tray)

        VStack(spacing: 2) {
            ZStack {
                if tray.isEmpty {
                    Circle()
                        .stroke(WidgetPalette.textTertiary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                } else {
                    Circle().stroke(track, lineWidth: 4)
                    if let fraction = tray.remainingFraction {
                        let clamped = min(max(fraction, 0.02), 1)
                        if let outline {
                            Circle()
                                .trim(from: 0, to: clamped)
                                .stroke(outline, style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        Circle()
                            .trim(from: 0, to: clamped)
                            .stroke(fill, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .widgetAccentable(tray.isLow == true)
                    }
                    SlotSwatch(tray: tray, shape: Circle(), renderedImage: renderedImage)
                        .padding(6)
                }
            }
            .frame(width: size, height: size)
            Text(tray.isEmpty ? String(localized: "Empty") : (grams(tray) ?? MaterialLabel.short(tray.materialLabel) ?? "—"))
                .font(.system(size: 9.5, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(tray.isLow == true ? WidgetPalette.statusWarning : WidgetPalette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenStock(tray))
    }
}

/// Medium and large: proportional swatch, label, true-color bar with outline, and non-clipping grams.
private struct StockRow: View {
    let tray: AMSTraySnapshot
    var renderedImage: CGImage? = nil

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let outline = tray.isLow == true ? nil : WidgetPalette.barOutlineColor(hex: tray.colorHex, colorScheme: colorScheme)
        let track = tray.isLow == true ? WidgetPalette.track : WidgetPalette.trackColor(forHex: tray.colorHex, colorScheme: colorScheme)
        let fill = stockBarColor(tray)

        GeometryReader { rowProxy in
            let available = max(0, rowProxy.size.width - 26)
            let labelWidth = min(132, max(78, available * 0.44))

            HStack(spacing: 8) {
                SlotSwatch(
                    tray: tray,
                    shape: RoundedRectangle(cornerRadius: 5, style: .continuous),
                    renderedImage: renderedImage
                )
                .frame(width: 18, height: 18)

                if tray.isEmpty {
                    Text("Empty slot")
                        .font(.caption2.italic())
                        .foregroundStyle(WidgetPalette.textTertiary)
                    Spacer(minLength: 0)
                } else {
                    let material = Text(MaterialLabel.short(tray.materialLabel) ?? "—")
                        .fontWeight(.semibold)
                        .foregroundColor(WidgetPalette.textPrimary)
                    let colorName = Text(tray.colorName.map { " " + $0 } ?? "")
                        .foregroundColor(WidgetPalette.textSecondary)
                    Text("\(material)\(colorName)")
                        .font(.caption2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(width: labelWidth, alignment: .leading)

                    if let fraction = tray.remainingFraction {
                        let clamped = min(max(fraction, 0), 1)
                        GeometryReader { barProxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(track)
                                if clamped > 0 {
                                    let barWidth = max(barProxy.size.width * clamped, 4)
                                    Capsule()
                                        .fill(fill)
                                        .frame(width: barWidth)
                                        .overlay {
                                            if let outline {
                                                Capsule().strokeBorder(outline, lineWidth: 0.75)
                                            }
                                        }
                                        .widgetAccentable(tray.isLow == true)
                                }
                            }
                        }
                        .frame(minWidth: 36, maxWidth: .infinity)
                        .frame(height: 5.5)

                        Text(grams(tray) ?? "")
                            .font(.caption2.weight(tray.isLow == true ? .bold : .medium))
                            .monospacedDigit()
                            .foregroundStyle(tray.isLow == true ? WidgetPalette.statusWarning : WidgetPalette.textSecondary)
                            .lineLimit(1)
                            .fixedSize()
                            .frame(minWidth: 36, alignment: .trailing)
                    } else {
                        Spacer(minLength: 0)
                    }
                }
            }
            .frame(height: 22)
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
                .foregroundStyle(WidgetPalette.statusWarning)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(WidgetPalette.statusWarning.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(WidgetPalette.statusWarning.opacity(0.32), lineWidth: 0.5))
                .widgetAccentable()
        }
    }
}

// MARK: - Sizes

private struct StockSmallView: View {
    let printer: PrinterAMSSnapshot
    let swatches: [String: CGImage]

    var body: some View {
        let slots = printer.slots
        let columns = slots.count <= 4 ? 2 : 3
        let lowCount = slots.reduce(0) { $0 + ($1.tray.isLow == true ? 1 : 0) }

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
                    .foregroundStyle(WidgetPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                LowBadge(count: lowCount)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: gap) {
                ForEach(slots) { slot in
                    StockRing(tray: slot.tray, size: ring, renderedImage: swatches[slot.tray.swatchCacheKey])
                }
            }
        }
    }
}

private struct StockList: View {
    let printers: [PrinterAMSSnapshot]
    let swatches: [String: CGImage]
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
                    if index > 0 {
                        Rectangle().fill(WidgetPalette.divider).frame(height: 1).padding(.vertical, 2)
                    }
                    Link(destination: entry.printer.deepLink) {
                        PrinterHeader(printer: entry.printer, trailing: nil)
                    }
                    .buttonStyle(.plain)
                }
                ForEach(entry.slots) { slot in
                    StockRow(tray: slot.tray, renderedImage: swatches[slot.tray.swatchCacheKey])
                }
            }
            if result.hidden > 0 {
                Text("+^[\(result.hidden) more slot](inflect: true)", comment: "Filament Stock widget: slots that didn't fit")
                    .font(.caption2)
                    .foregroundStyle(WidgetPalette.textTertiary)
            }
        }
    }
}

private struct StockMediumView: View {
    let printer: PrinterAMSSnapshot
    let swatches: [String: CGImage]
    let capturedAt: Date?
    let now: Date

    var body: some View {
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
            StockList(printers: [printer], swatches: swatches, rowLimit: 4, showsPrinterNames: false)
            Spacer(minLength: 0)
            if showsStamp {
                HStack {
                    StatusStamp(capturedAt: capturedAt, now: now)
                    Spacer()
                    Button(intent: RefreshWidgetsIntent()) {
                        WidgetIconActionPill(systemName: "arrow.clockwise", size: 20)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct StockLargeView: View {
    let printers: [PrinterAMSSnapshot]
    let swatches: [String: CGImage]
    let capturedAt: Date?
    let now: Date

    var body: some View {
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
                    .foregroundStyle(WidgetPalette.textTertiary)
                Spacer()
                LowBadge(count: printers.reduce(0) { $0 + $1.lowCount })
            }
            StockList(printers: printers, swatches: swatches, rowLimit: rowLimit, showsPrinterNames: true)
            Spacer(minLength: 0)
            if showsStamp {
                HStack(spacing: 6) {
                    Spacer()
                    StatusStamp(capturedAt: capturedAt, now: now, includePrefix: true)
                    Button(intent: RefreshWidgetsIntent()) {
                        WidgetIconActionPill(systemName: "arrow.clockwise", size: 22)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Lock Screen Accessories

private struct StockAccessoryCircularView: View {
    let printers: [PrinterAMSSnapshot]

    var body: some View {
        let lowCount = printers.reduce(0) { $0 + $1.lowCount }
        let loaded = printers.reduce(0) { $0 + $1.loadedCount }
        let total = max(1, printers.reduce(0) { $0 + $1.slotCount })

        if lowCount > 0 {
            Gauge(value: Double(min(lowCount, total)), in: 0...Double(total)) {
                Image(systemName: "exclamationmark.triangle.fill")
            } currentValueLabel: {
                Text("\(lowCount)")
                    .font(.system(size: 16, weight: .bold))
                    .monospacedDigit()
            }
            .gaugeStyle(.accessoryCircular)
            .widgetAccentable()
        } else {
            Gauge(value: Double(loaded), in: 0...Double(total)) {
                Image(systemName: "circle.grid.cross")
            } currentValueLabel: {
                Text("\(loaded)")
                    .font(.system(size: 15, weight: .bold))
                    .monospacedDigit()
            }
            .gaugeStyle(.accessoryCircular)
        }
    }
}

private struct StockAccessoryInlineView: View {
    let printers: [PrinterAMSSnapshot]

    var body: some View {
        let lowCount = printers.reduce(0) { $0 + $1.lowCount }
        if lowCount > 0 {
            Label("\(lowCount) low spool\(lowCount == 1 ? "" : "s")", systemImage: "exclamationmark.triangle.fill")
        } else {
            Label("All spools stocked", systemImage: "circle.grid.cross.fill")
        }
    }
}

// MARK: - Entry & widget

struct FilamentStockEntryView: View {
    var entry: AMSEntry
    @Environment(\.widgetFamily) private var family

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
        let hasLow = ordered.contains(where: \.hasLowStock)
        let targetURL = (family == .systemSmall || family == .systemMedium)
            ? (ordered.first?.deepLink ?? inventoryDeepLink)
            : inventoryDeepLink
        let isAccessory = family == .accessoryCircular || family == .accessoryInline

        Group {
            if let first = ordered.first {
                switch family {
                case .systemSmall:
                    StockSmallView(printer: first, swatches: entry.swatches)
                case .systemLarge:
                    StockLargeView(printers: ordered, swatches: entry.swatches, capturedAt: entry.capturedAt, now: entry.date)
                case .accessoryCircular:
                    StockAccessoryCircularView(printers: ordered)
                case .accessoryInline:
                    StockAccessoryInlineView(printers: ordered)
                default:
                    StockMediumView(printer: first, swatches: entry.swatches, capturedAt: entry.capturedAt, now: entry.date)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "printer")
                        .font(.title2)
                        .foregroundStyle(WidgetPalette.textTertiary)
                    Text("Open NozzleCast to see your filament")
                        .font(.caption.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(WidgetPalette.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .containerBackground(for: .widget) {
            if isAccessory {
                Color.clear
            } else {
                WidgetBackgroundView(ambientTint: hasLow ? WidgetPalette.statusWarning : WidgetPalette.accent)
            }
        }
        .widgetURL(targetURL)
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
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .systemLarge,
            .accessoryCircular,
            .accessoryInline,
        ])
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
