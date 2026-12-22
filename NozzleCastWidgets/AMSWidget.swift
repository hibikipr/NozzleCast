import WidgetKit
import SwiftUI
import AppIntents
import NozzleCastShared

// Shared semantic constants referenced by FilamentStockWidget.
let accentBlue = WidgetPalette.accent
let accentLightBlue = WidgetPalette.accentLight
let lowStockOrange = WidgetPalette.statusWarning
let statusPaused = WidgetPalette.statusWarning
let amsDeepLink = URL(string: "nozzlecast://monitor")!

/// A widget canvas is fixed, so content is bounded by design, never clipped by WidgetKit.
let maxUnitsPerPrinter = 3   // 2× AMS2 Pro + 1× AMS HT = 9 slots, the real fleet's ceiling

// MARK: - Printer entity for widget configuration

struct PrinterEntity: AppEntity {
    var id: String
    var printerName: String

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Printer" }
    static var defaultQuery: PrinterEntityQuery { PrinterEntityQuery() }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(printerName)")
    }
}

struct PrinterEntityQuery: EntityQuery {
    func entities(for identifiers: [PrinterEntity.ID]) async throws -> [PrinterEntity] {
        let stored = AMSWidgetStore.load()
        return stored
            .filter { identifiers.contains($0.resolvedPrinterID) || identifiers.contains($0.printerName) }
            .map { PrinterEntity(id: $0.resolvedPrinterID, printerName: $0.printerName) }
    }

    func suggestedEntities() async throws -> [PrinterEntity] {
        AMSWidgetStore.load().map { PrinterEntity(id: $0.resolvedPrinterID, printerName: $0.printerName) }
    }
}

// MARK: - Configuration intent

struct AMSWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "AMS Colors" }
    static var description: IntentDescription { IntentDescription("Choose which printers to show.") }

    /// Nil or empty = show all printers (the default).
    @Parameter(title: "Printers", description: "Leave empty to show all printers.")
    var printers: [PrinterEntity]?

    init() { self.printers = nil }
    init(printers: [PrinterEntity]?) { self.printers = printers }
}

// MARK: - Timeline entry & provider

struct AMSEntry: TimelineEntry {
    let date: Date
    let capturedAt: Date?
    let printers: [PrinterAMSSnapshot]
    /// Printers the app knows about, with or without AMS data. Only the empty state reads it.
    let knownPrinterCount: Int?
    /// Pre-rendered `FilamentSwatchView` images keyed by `AMSTraySnapshot.swatchCacheKey` so
    /// spool colors remain vivid in iOS 26 Clear and Tinted Home Screen modes.
    let swatches: [String: CGImage]
    let relevance: TimelineEntryRelevance?

    init(
        date: Date,
        capturedAt: Date? = nil,
        printers: [PrinterAMSSnapshot],
        knownPrinterCount: Int? = nil,
        swatches: [String: CGImage] = [:],
        relevance: TimelineEntryRelevance? = nil
    ) {
        self.date = date
        self.capturedAt = capturedAt
        self.printers = printers
        self.knownPrinterCount = knownPrinterCount
        self.swatches = swatches
        self.relevance = relevance
    }
}

struct AMSProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> AMSEntry {
        let mocks = Self.mockPrinters()
        return AMSEntry(date: .now, capturedAt: .now.addingTimeInterval(-120), printers: mocks)
    }

    func snapshot(for configuration: AMSWidgetIntent, in context: Context) async -> AMSEntry {
        let stored = filtered(AMSWidgetStore.load(), by: configuration)
        let printers = stored.isEmpty ? Self.mockPrinters() : stored
        let capturedAt = stored.isEmpty ? Date.now.addingTimeInterval(-240) : (AMSWidgetStore.lastSavedAt ?? .now)
        let swatches = await WidgetSwatchRenderer.renderImages(for: printers)
        return AMSEntry(
            date: .now,
            capturedAt: capturedAt,
            printers: printers,
            swatches: swatches,
            relevance: Self.relevance(for: printers)
        )
    }

    func timeline(for configuration: AMSWidgetIntent, in context: Context) async -> Timeline<AMSEntry> {
        let now = Date.now
        let printers = filtered(AMSWidgetStore.load(), by: configuration)
        let capturedAt = AMSWidgetStore.lastSavedAt
        let swatches = await WidgetSwatchRenderer.renderImages(for: printers)
        let needsStamp = context.family == .systemMedium
            || context.family == .systemLarge
            || context.family == .systemExtraLarge

        let schedule = WidgetTimelineSchedule.entryDatesAndPolicy(
            now: now,
            capturedAt: capturedAt,
            activeEndDates: [],
            needsStamp: needsStamp && !printers.isEmpty
        )
        let relevance = Self.relevance(for: printers)
        let entries = schedule.dates.map {
            AMSEntry(date: $0, capturedAt: capturedAt, printers: printers, knownPrinterCount: AMSWidgetStore.knownPrinterCount, swatches: swatches, relevance: relevance)
        }
        return Timeline(entries: entries, policy: schedule.policy)
    }

    private static func relevance(for printers: [PrinterAMSSnapshot]) -> TimelineEntryRelevance? {
        guard !printers.isEmpty else { return nil }
        if printers.contains(where: \.hasLowStock) {
            return TimelineEntryRelevance(score: 75)
        }
        if printers.contains(where: \.isPrinting) {
            return TimelineEntryRelevance(score: 35)
        }
        return TimelineEntryRelevance(score: 10)
    }

    private func filtered(_ all: [PrinterAMSSnapshot], by intent: AMSWidgetIntent) -> [PrinterAMSSnapshot] {
        let selected = Set((intent.printers ?? []).map(\.id))
        guard !selected.isEmpty else { return all }
        return all.filter { selected.contains($0.resolvedPrinterID) || selected.contains($0.printerName) }
    }

    static func mockPrinters() -> [PrinterAMSSnapshot] {
        [
            PrinterAMSSnapshot(
                printerID: "garageh2c",
                printerName: "Garage H2C",
                stateLabel: "Printing",
                isPrinting: true,
                amsUnits: [
                    AMSUnitSnapshot(displayName: "AMS 1", isHighTemp: false, trays: [
                        AMSTraySnapshot(colorHex: "#E8622C", materialLabel: "PLA", isFeeding: true, colorName: "Sunset Orange", remainingGrams: 720, remainingFraction: 0.72, isLow: false),
                        AMSTraySnapshot(colorHex: "#D9E4E8", colorAlpha: 0.18, effectType: "translucent", materialLabel: "PETG", colorName: "Clear", remainingGrams: 120, remainingFraction: 0.12, isLow: true),
                        AMSTraySnapshot(colorHex: "#E8622C", extraColorHexes: ["#D9A426", "#2A5FCC", "#C22A7A"], subtype: "Multicolor", effectType: "multicolor", materialLabel: "PLA", colorName: "Silk Multicolor", remainingGrams: 650, remainingFraction: 0.65, isLow: false),
                        AMSTraySnapshot(colorHex: "#141414", effectType: "sparkle", materialLabel: "PLA", colorName: "Galaxy Black", remainingGrams: 400, remainingFraction: 0.4, isLow: false),
                    ]),
                    AMSUnitSnapshot(displayName: "AMS 2", isHighTemp: false, trays: [
                        AMSTraySnapshot(colorHex: "#2A5FCC", materialLabel: "PLA", colorName: "Cobalt Blue", remainingGrams: 880, remainingFraction: 0.88, isLow: false),
                        AMSTraySnapshot(colorHex: "#F2F2F2", materialLabel: "Support for PLA"),
                        AMSTraySnapshot(colorHex: nil, materialLabel: nil),
                        AMSTraySnapshot(colorHex: "#22C55E", materialLabel: "PLA"),
                    ]),
                    AMSUnitSnapshot(displayName: "AMS-HT", isHighTemp: true, trays: [
                        AMSTraySnapshot(colorHex: "#3A3A3A", materialLabel: "PAHT-CF"),
                    ]),
                ]
            ),
            PrinterAMSSnapshot(
                printerID: "officep1s",
                printerName: "Office P1S",
                stateLabel: "Paused",
                isPrinting: false,
                amsUnits: [
                    AMSUnitSnapshot(displayName: "AMS 1", isHighTemp: false, trays: [
                        AMSTraySnapshot(colorHex: "#C22A7A", materialLabel: "PLA", colorName: "Magenta", remainingGrams: 200, remainingFraction: 0.2, isLow: true),
                        AMSTraySnapshot(colorHex: "#D9A426", materialLabel: "PLA", colorName: "Amber Gold", remainingGrams: 540, remainingFraction: 0.54, isLow: false),
                        AMSTraySnapshot(colorHex: nil, materialLabel: nil),
                        AMSTraySnapshot(colorHex: "#F2F2F2", materialLabel: "ABS"),
                    ]),
                    AMSUnitSnapshot(displayName: "AMS-HT", isHighTemp: true, trays: [
                        AMSTraySnapshot(colorHex: "#6E6E6E", materialLabel: "PC"),
                    ]),
                ]
            ),
            PrinterAMSSnapshot(
                printerID: "studiop3c",
                printerName: "Studio P3C",
                stateLabel: "Printing",
                isPrinting: true,
                amsUnits: [
                    AMSUnitSnapshot(displayName: "AMS 3P", isRack: true, trays: [
                        AMSTraySnapshot(colorHex: "#E8622C", materialLabel: "PLA", colorName: "Sunset Orange", remainingGrams: 720, remainingFraction: 0.72, isLow: false),
                        AMSTraySnapshot(colorHex: "#2A5FCC", materialLabel: "PLA", colorName: "Cobalt Blue", remainingGrams: 880, remainingFraction: 0.88, isLow: false),
                        AMSTraySnapshot(colorHex: "#22C55E", materialLabel: "PETG"),
                        AMSTraySnapshot(colorHex: nil, materialLabel: nil),
                        AMSTraySnapshot(colorHex: "#141414", effectType: "sparkle", materialLabel: "PLA", isFeeding: true, colorName: "Galaxy Black", remainingGrams: 400, remainingFraction: 0.4, isLow: false),
                        AMSTraySnapshot(colorHex: "#D9A426", materialLabel: "PLA", colorName: "Amber Gold", remainingGrams: 90, remainingFraction: 0.09, isLow: true),
                        AMSTraySnapshot(colorHex: "#F2F2F2", materialLabel: "ABS"),
                    ]),
                ]
            ),
        ]
    }
}

// MARK: - Shared bits (also used by FilamentStockWidget)

struct AMSSlot: Identifiable {
    let id: Int
    let tray: AMSTraySnapshot
    let unitTag: String
    let number: Int
    let startsUnit: Bool
}

extension AMSUnitSnapshot {
    var isRegular: Bool { !isHighTemp && !isRack }

    func tag(regularNumber: Int) -> String {
        if isRack { return displayName }
        return isHighTemp ? "HT" : "A\(regularNumber)"
    }
}

extension PrinterAMSSnapshot {
    var deepLink: URL {
        URL(string: "nozzlecast://printer/\(resolvedPrinterID)") ?? amsDeepLink
    }

    var slots: [AMSSlot] {
        var out: [AMSSlot] = []
        var regular = 0
        for (u, unit) in amsUnits.prefix(maxUnitsPerPrinter).enumerated() {
            if unit.isRegular { regular += 1 }
            let tag = unit.tag(regularNumber: regular)
            for (t, tray) in unit.visibleTrays.enumerated() {
                out.append(AMSSlot(id: out.count, tray: tray, unitTag: tag, number: t + 1, startsUnit: u > 0 && t == 0))
            }
        }
        return out
    }

    private var cappedTrays: [AMSTraySnapshot] {
        amsUnits.prefix(maxUnitsPerPrinter).flatMap(\.visibleTrays)
    }

    var slotCount: Int {
        amsUnits.prefix(maxUnitsPerPrinter).reduce(0) { $0 + $1.visibleTrays.count }
    }
    var loadedCount: Int {
        cappedTrays.reduce(0) { $0 + ($1.isEmpty ? 0 : 1) }
    }
    var lowCount: Int {
        cappedTrays.reduce(0) { $0 + ($1.isLow == true ? 1 : 0) }
    }
    var hasLowStock: Bool {
        cappedTrays.contains { $0.isLow == true }
    }
    var hasSeveralUnits: Bool { min(amsUnits.count, maxUnitsPerPrinter) > 1 }

    var feedingLabel: String? {
        var regular = 0
        for unit in amsUnits.prefix(maxUnitsPerPrinter) {
            if unit.isRegular { regular += 1 }
            for (t, tray) in unit.visibleTrays.enumerated() where tray.isFeeding == true {
                if hasSeveralUnits {
                    let tag = unit.tag(regularNumber: regular)
                    return String(localized: "Feeding \(tag) · \(t + 1)")
                }
                return String(localized: "Feeding slot \(t + 1)")
            }
        }
        return nil
    }
}

struct PrinterHeader: View {
    let printer: PrinterAMSSnapshot
    var trailing: String?
    var trailingIsAccent = false

    private var dotColor: Color {
        if printer.isPrinting { return WidgetPalette.statusPrinting }
        if printer.stateLabel.localizedCaseInsensitiveContains("pause") { return WidgetPalette.statusWarning }
        return WidgetPalette.textTertiary
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(dotColor).frame(width: 7, height: 7).widgetAccentable()
            Text(printer.printerName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(WidgetPalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            if let trailing {
                Text(trailing)
                    .font(.caption2.weight(trailingIsAccent ? .semibold : .regular))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .foregroundStyle(trailingIsAccent ? WidgetPalette.statusPrinting : WidgetPalette.textTertiary)
                    .widgetAccentable(trailingIsAccent)
            }
        }
    }
}

/// The swatch for one slot: uses the pre-rendered `CGImage` when supplied so `.fullColor` keeps
/// spool hues vivid in iOS 26 Clear and Tinted Home Screen modes.
struct SlotSwatch<S: Shape>: View {
    var tray: AMSTraySnapshot
    var shape: S
    var renderedImage: CGImage? = nil

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let hex = tray.colorHex {
            Group {
                if let renderedImage {
                    Image(decorative: renderedImage, scale: 1.0)
                        .resizable()
                        .interpolation(.high)
                        .widgetAccentedRenderingMode(.fullColor)
                } else {
                    FilamentSwatchView(
                        colorHex: hex,
                        alpha: tray.colorAlpha,
                        extraColorHexes: tray.extraColorHexes,
                        subtype: tray.subtype,
                        effectType: tray.effectType
                    )
                }
            }
            .clipShape(shape)
            .overlay(
                shape.stroke(
                    WidgetPalette.barOutlineColor(hex: hex, colorScheme: colorScheme) ?? WidgetPalette.divider,
                    lineWidth: 0.75
                )
            )
        } else {
            shape.fill(WidgetPalette.surfaceSubtle)
                .overlay(
                    shape.stroke(
                        WidgetPalette.textTertiary.opacity(0.6),
                        style: StrokeStyle(lineWidth: 1.2, dash: [3, 3])
                    )
                )
        }
    }
}

// MARK: - Spool Rack

private struct SpoolDisc: View {
    let tray: AMSTraySnapshot
    var renderedImage: CGImage? = nil

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            SlotSwatch(tray: tray, shape: Circle(), renderedImage: renderedImage)
            if !tray.isEmpty, tray.colorHex != nil {
                GeometryReader { proxy in
                    let hub = proxy.size.width * 0.36
                    Circle()
                        .fill(colorScheme == .dark ? Color(hex: "#161B26") : Color(hex: "#EEF2F8"))
                        .overlay(Circle().stroke(Color.black.opacity(colorScheme == .dark ? 0.45 : 0.16), lineWidth: 1))
                        .frame(width: hub, height: hub)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .padding(tray.isFeeding == true ? 3 : 0)
        .overlay {
            if tray.isFeeding == true {
                Circle()
                    .stroke(WidgetPalette.statusPrinting, lineWidth: 2)
                    .shadow(color: WidgetPalette.statusPrinting.opacity(0.75), radius: 4)
                    .widgetAccentable()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            tray.isEmpty
                ? String(localized: "Empty slot")
                : [tray.materialLabel, tray.colorName, tray.isFeeding == true ? String(localized: "feeding") : nil]
                    .compactMap { $0 }
                    .joined(separator: ", ")
        )
    }
}

private struct SpoolRow: View {
    let printer: PrinterAMSSnapshot
    let swatches: [String: CGImage]
    let maxDisc: CGFloat
    var showsMaterial = true

    var body: some View {
        let isDense = printer.slots.count > 6
        HStack(alignment: .top, spacing: isDense ? 4 : 6) {
            ForEach(printer.slots) { slot in
                if slot.startsUnit {
                    Rectangle().fill(WidgetPalette.divider).frame(width: 1, height: maxDisc * 0.8)
                }
                VStack(spacing: 4) {
                    SpoolDisc(tray: slot.tray, renderedImage: swatches[slot.tray.swatchCacheKey])
                        .frame(maxWidth: maxDisc, maxHeight: maxDisc)
                    if showsMaterial {
                        Text(slot.tray.isEmpty ? String(localized: "Empty") : (MaterialLabel.short(slot.tray.materialLabel) ?? "—"))
                            .font(.system(size: isDense ? 8.5 : 9.5, weight: .bold))
                            .foregroundStyle(slot.tray.isEmpty ? WidgetPalette.textTertiary : WidgetPalette.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct AMSSmallView: View {
    let printer: PrinterAMSSnapshot
    let swatches: [String: CGImage]

    var body: some View {
        let slots = printer.slots
        let columns = slots.count <= 4 ? 2 : 3
        let feeding = printer.feedingLabel
        let loaded = slots.reduce(0) { $0 + ($1.tray.isEmpty ? 0 : 1) }

        VStack(alignment: .leading, spacing: 6) {
            PrinterHeader(printer: printer, trailing: "\(loaded)/\(slots.count)")
            Text(feeding ?? printer.stateLabel)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(feeding != nil ? WidgetPalette.statusPrinting : WidgetPalette.textTertiary)
                .lineLimit(1)
                .widgetAccentable(feeding != nil)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 6) {
                ForEach(slots) { slot in
                    SpoolDisc(tray: slot.tray, renderedImage: swatches[slot.tray.swatchCacheKey])
                        .frame(maxWidth: columns == 2 ? 42 : 30)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct AMSMediumView: View {
    let printers: [PrinterAMSSnapshot]
    let swatches: [String: CGImage]
    let capturedAt: Date?
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if printers.count == 1, let printer = printers.first {
                let feeding = printer.feedingLabel
                PrinterHeader(printer: printer, trailing: feeding ?? printer.stateLabel, trailingIsAccent: feeding != nil)
                Spacer(minLength: 0)
                SpoolRow(printer: printer, swatches: swatches, maxDisc: 48)
                Spacer(minLength: 0)
                HStack {
                    StatusStamp(capturedAt: capturedAt, now: now, includePrefix: true)
                    Spacer()
                    Button(intent: RefreshWidgetsIntent()) {
                        WidgetIconActionPill(systemName: "arrow.clockwise", size: 22)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                ForEach(Array(printers.prefix(2).enumerated()), id: \.offset) { index, printer in
                    if index > 0 { Rectangle().fill(WidgetPalette.divider).frame(height: 1) }
                    let feeding = printer.feedingLabel
                    Link(destination: printer.deepLink) {
                        VStack(alignment: .leading, spacing: 5) {
                            PrinterHeader(printer: printer, trailing: feeding ?? printer.stateLabel, trailingIsAccent: feeding != nil)
                            SpoolRow(printer: printer, swatches: swatches, maxDisc: 30, showsMaterial: false)
                        }
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    StatusStamp(capturedAt: capturedAt, now: now)
                    Spacer()
                    if printers.count > 2 {
                        Text("+^[\(printers.count - 2) printer](inflect: true)", comment: "AMS widget: printers that didn't fit")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(WidgetPalette.textSecondary)
                    }
                    Button(intent: RefreshWidgetsIntent()) {
                        WidgetIconActionPill(systemName: "arrow.clockwise", size: 22)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct AMSLargeView: View {
    let printers: [PrinterAMSSnapshot]
    let swatches: [String: CGImage]
    let capturedAt: Date?
    let now: Date

    private var full: [PrinterAMSSnapshot] { Array(printers.prefix(2)) }
    private var compact: [PrinterAMSSnapshot] { Array(printers.dropFirst(2).prefix(2)) }
    private var hidden: Int { max(0, printers.count - 4) }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                Text("AMS COLORS")
                    .font(.caption2.weight(.semibold))
                    .tracking(0.5)
                    .foregroundStyle(WidgetPalette.textTertiary)
                Spacer()
                StatusStamp(capturedAt: capturedAt, now: now, includePrefix: true)
                Button(intent: RefreshWidgetsIntent()) {
                    WidgetIconActionPill(systemName: "arrow.clockwise", size: 22)
                }
                .buttonStyle(.plain)
            }
            ForEach(Array(full.enumerated()), id: \.offset) { index, printer in
                if index > 0 { Rectangle().fill(WidgetPalette.divider).frame(height: 1) }
                let feeding = printer.feedingLabel
                Link(destination: printer.deepLink) {
                    VStack(alignment: .leading, spacing: 8) {
                        PrinterHeader(printer: printer, trailing: feeding ?? printer.stateLabel, trailingIsAccent: feeding != nil)
                        SpoolRow(printer: printer, swatches: swatches, maxDisc: 50)
                    }
                }
                .buttonStyle(.plain)
            }
            ForEach(Array(compact.enumerated()), id: \.offset) { _, printer in
                Rectangle().fill(WidgetPalette.divider).frame(height: 1)
                Link(destination: printer.deepLink) {
                    HStack(spacing: 6) {
                        Text(printer.printerName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(WidgetPalette.textPrimary)
                            .lineLimit(1)
                        Text(printer.stateLabel)
                            .font(.caption2)
                            .foregroundStyle(WidgetPalette.textTertiary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        ForEach(printer.slots.prefix(9)) { slot in
                            SpoolDisc(tray: slot.tray, renderedImage: swatches[slot.tray.swatchCacheKey])
                                .frame(width: 20, height: 20)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
            if hidden > 0 {
                Text("+^[\(hidden) more printer](inflect: true)", comment: "AMS widget: printers that didn't fit")
                    .font(.caption2)
                    .foregroundStyle(WidgetPalette.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct AMSExtraLargeView: View {
    let printers: [PrinterAMSSnapshot]
    let swatches: [String: CGImage]
    let capturedAt: Date?
    let now: Date

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
    ]

    var body: some View {
        let hidden = max(0, printers.count - 4)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text("AMS FLEET COLORS")
                    .font(.caption2.weight(.semibold))
                    .tracking(0.6)
                    .foregroundStyle(WidgetPalette.textTertiary)
                Spacer()
                StatusStamp(capturedAt: capturedAt, now: now, includePrefix: true)
                Button(intent: RefreshWidgetsIntent()) {
                    WidgetIconActionPill(systemName: "arrow.clockwise", size: 22)
                }
                .buttonStyle(.plain)
            }
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(Array(printers.prefix(4).enumerated()), id: \.offset) { _, printer in
                    let feeding = printer.feedingLabel
                    Link(destination: printer.deepLink) {
                        VStack(alignment: .leading, spacing: 8) {
                            PrinterHeader(printer: printer, trailing: feeding ?? printer.stateLabel, trailingIsAccent: feeding != nil)
                            SpoolRow(printer: printer, swatches: swatches, maxDisc: 44)
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(WidgetPalette.surfaceSubtle)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(WidgetPalette.divider, lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
            if hidden > 0 {
                Text("+^[\(hidden) more printer](inflect: true)", comment: "AMS widget: printers that didn't fit")
                    .font(.caption2)
                    .foregroundStyle(WidgetPalette.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Entry view

struct AMSWidgetEntryView: View {
    var entry: AMSEntry
    @Environment(\.widgetFamily) private var family

    private var ordered: [PrinterAMSSnapshot] {
        entry.printers.sorted { $0.isPrinting && !$1.isPrinting }
    }

    var body: some View {
        let singleDeepLink = (family == .systemSmall || (family == .systemMedium && ordered.count == 1))
            ? ordered.first?.deepLink
            : amsDeepLink
        let ambient = ordered.contains(where: \.isPrinting) ? WidgetPalette.statusPrinting : WidgetPalette.accent
        Group {
            if ordered.isEmpty {
                emptyState
            } else {
                switch family {
                case .systemSmall:
                    AMSSmallView(printer: ordered[0], swatches: entry.swatches)
                case .systemLarge:
                    AMSLargeView(printers: ordered, swatches: entry.swatches, capturedAt: entry.capturedAt, now: entry.date)
                case .systemExtraLarge:
                    AMSExtraLargeView(printers: ordered, swatches: entry.swatches, capturedAt: entry.capturedAt, now: entry.date)
                default:
                    AMSMediumView(printers: ordered, swatches: entry.swatches, capturedAt: entry.capturedAt, now: entry.date)
                }
            }
        }
        .containerBackground(for: .widget) {
            WidgetBackgroundView(ambientTint: ambient)
        }
        .widgetURL(singleDeepLink)
    }

    /// A server with printers that are offline (or have no AMS) is not "no server": only say
    /// "connect a server" when the app has seen no printers at all.
    private var emptyState: some View {
        let hasPrinters = (entry.knownPrinterCount ?? 0) > 0
        return VStack(spacing: 8) {
            Image(systemName: "printer")
                .font(.title2)
                .foregroundStyle(WidgetPalette.textTertiary)
            if hasPrinters {
                Text("No AMS data yet")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WidgetPalette.textPrimary)
                Text("Your printers are offline or have no AMS. Open NozzleCast to refresh.")
                    .font(.caption2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(WidgetPalette.textSecondary)
            } else {
                Text("No printers yet")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WidgetPalette.textPrimary)
                Text("Open NozzleCast to connect a server")
                    .font(.caption2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(WidgetPalette.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Widget

struct AMSWidget: Widget {
    let kind = "AMSWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: AMSWidgetIntent.self, provider: AMSProvider()) { entry in
            AMSWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("AMS Colors")
        .description("Shows the filament loaded in every AMS slot.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}

// MARK: - Previews

#Preview("AMS – Small", as: .systemSmall) {
    AMSWidget()
} timeline: {
    AMSEntry(date: .now, capturedAt: .now.addingTimeInterval(-240), printers: AMSProvider.mockPrinters())
}

#Preview("AMS – Medium", as: .systemMedium) {
    AMSWidget()
} timeline: {
    AMSEntry(date: .now, capturedAt: .now.addingTimeInterval(-240), printers: AMSProvider.mockPrinters())
}

#Preview("AMS – Large", as: .systemLarge) {
    AMSWidget()
} timeline: {
    AMSEntry(date: .now, capturedAt: .now.addingTimeInterval(-240), printers: AMSProvider.mockPrinters())
}

#Preview("AMS – Extra Large", as: .systemExtraLarge) {
    AMSWidget()
} timeline: {
    AMSEntry(date: .now, capturedAt: .now.addingTimeInterval(-240), printers: AMSProvider.mockPrinters())
}
