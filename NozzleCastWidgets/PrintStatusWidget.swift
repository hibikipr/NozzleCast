import WidgetKit
import SwiftUI
import AppIntents
import NozzleCastShared

// MARK: - Printer entity for widget configuration

struct PrintStatusPrinterEntity: AppEntity {
    var id: String
    var printerName: String

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Printer" }
    static var defaultQuery: PrintStatusPrinterQuery { PrintStatusPrinterQuery() }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(printerName)")
    }
}

struct PrintStatusPrinterQuery: EntityQuery {
    func entities(for identifiers: [PrintStatusPrinterEntity.ID]) async throws -> [PrintStatusPrinterEntity] {
        PrintStatusWidgetStore.load()
            .filter { identifiers.contains($0.printerID) }
            .map { PrintStatusPrinterEntity(id: $0.printerID, printerName: $0.printerName) }
    }

    func suggestedEntities() async throws -> [PrintStatusPrinterEntity] {
        PrintStatusWidgetStore.load()
            .map { PrintStatusPrinterEntity(id: $0.printerID, printerName: $0.printerName) }
    }
}

// MARK: - Configuration intent

struct PrintStatusWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Print Status" }
    static var description: IntentDescription { IntentDescription("Choose which printer to show.") }

    @Parameter(title: "Printer", description: "Leave empty for Automatic, which shows the print that finishes soonest.")
    var printer: PrintStatusPrinterEntity?

    init() { self.printer = nil }
    init(printer: PrintStatusPrinterEntity?) { self.printer = printer }
}

// MARK: - Timeline entry & provider

struct PrintStatusEntry: TimelineEntry {
    let date: Date
    let capturedAt: Date?
    /// One for small/medium/accessories, up to two for large, up to four for extraLarge.
    let snapshots: [PrintStatusSnapshot]
    /// Pre-decoded covers keyed by `snapshot.printerID`.
    let covers: [String: CoverArt]
    let relevance: TimelineEntryRelevance?

    init(
        date: Date,
        capturedAt: Date?,
        snapshots: [PrintStatusSnapshot],
        covers: [String: CoverArt] = [:],
        relevance: TimelineEntryRelevance? = nil
    ) {
        self.date = date
        self.capturedAt = capturedAt
        self.snapshots = snapshots
        self.covers = covers
        self.relevance = relevance
    }
}

struct PrintStatusProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> PrintStatusEntry {
        let chosen = shown(Self.mockSnapshots(), for: context.family, printerID: nil)
        return PrintStatusEntry(date: .now, capturedAt: .now.addingTimeInterval(-120), snapshots: chosen)
    }

    func snapshot(for configuration: PrintStatusWidgetIntent, in context: Context) async -> PrintStatusEntry {
        let stored = PrintStatusWidgetStore.load()
        if stored.isEmpty {
            let chosen = shown(Self.mockSnapshots(), for: context.family, printerID: nil)
            return PrintStatusEntry(
                date: .now,
                capturedAt: .now.addingTimeInterval(-120),
                snapshots: chosen,
                relevance: Self.relevance(for: chosen)
            )
        }
        let chosen = shown(stored, for: context.family, printerID: configuration.printer?.id)
        let covers = Self.preloadCovers(for: chosen, family: context.family)
        return PrintStatusEntry(
            date: .now,
            capturedAt: PrintStatusWidgetStore.lastSavedAt,
            snapshots: chosen,
            covers: covers,
            relevance: Self.relevance(for: chosen)
        )
    }

    func timeline(for configuration: PrintStatusWidgetIntent, in context: Context) async -> Timeline<PrintStatusEntry> {
        let now = Date.now
        let chosen = shown(PrintStatusWidgetStore.load(), for: context.family, printerID: configuration.printer?.id)
        let capturedAt = PrintStatusWidgetStore.lastSavedAt
        let covers = Self.preloadCovers(for: chosen, family: context.family)
        let activeEndDates = chosen.filter(\.isActive).compactMap(\.estimatedEndAt)
        let needsStamp = context.family == .systemMedium
            || context.family == .systemLarge
            || context.family == .systemExtraLarge

        let schedule = WidgetTimelineSchedule.entryDatesAndPolicy(
            now: now,
            capturedAt: capturedAt,
            activeEndDates: activeEndDates,
            needsStamp: needsStamp
        )
        let relevance = Self.relevance(for: chosen)
        let entries = schedule.dates.map {
            PrintStatusEntry(date: $0, capturedAt: capturedAt, snapshots: chosen, covers: covers, relevance: relevance)
        }
        return Timeline(entries: entries, policy: schedule.policy)
    }

    private static func relevance(for snapshots: [PrintStatusSnapshot]) -> TimelineEntryRelevance? {
        guard !snapshots.isEmpty else { return nil }
        if snapshots.contains(where: { $0.issueSeverity == "error" || $0.issueSeverity == "warning" }) {
            return TimelineEntryRelevance(score: 100)
        }
        if snapshots.contains(where: { $0.isActive && $0.estimatedEndAt != nil }) {
            return TimelineEntryRelevance(score: 80)
        }
        if snapshots.contains(where: \.isActive) {
            return TimelineEntryRelevance(score: 65)
        }
        if snapshots.contains(where: { $0.queuePreheatStage != nil }) {
            return TimelineEntryRelevance(score: 50)
        }
        return TimelineEntryRelevance(score: 10)
    }

    private static func coverMaxPixelSize(for family: WidgetFamily) -> CGFloat {
        switch family {
        case .systemSmall: 168
        case .accessoryCircular, .accessoryRectangular, .accessoryInline: 96
        default: 288
        }
    }

    private static func preloadCovers(for snapshots: [PrintStatusSnapshot], family: WidgetFamily) -> [String: CoverArt] {
        guard family != .accessoryInline && family != .accessoryCircular else { return [:] }
        let maxPixelSize = coverMaxPixelSize(for: family)
        var covers: [String: CoverArt] = [:]
        covers.reserveCapacity(snapshots.count)
        for snapshot in snapshots {
            if let cover = coverArt(
                printerID: snapshot.printerID,
                jobName: snapshot.isActive ? snapshot.jobName : snapshot.lastJobName,
                maxPixelSize: maxPixelSize
            ) {
                covers[snapshot.printerID] = cover
            }
        }
        return covers
    }

    private func shown(_ all: [PrintStatusSnapshot], for family: WidgetFamily, printerID: String?) -> [PrintStatusSnapshot] {
        guard let first = PrintStatusSnapshot.pick(all, printerID: printerID) else { return [] }
        let limit: Int
        switch family {
        case .systemLarge: limit = 2
        case .systemExtraLarge: limit = 4
        default: limit = 1
        }
        guard limit > 1 else { return [first] }
        let rest = PrintStatusSnapshot.ranked(all).filter { $0.printerID != first.printerID }.prefix(limit - 1)
        return [first] + rest
    }

    static func mockSnapshots() -> [PrintStatusSnapshot] {
        let now = Date.now
        return [
            PrintStatusSnapshot(
                printerID: "mock-studio-h2c",
                printerName: "Studio H2C",
                stateLabel: "Printing",
                isActive: true,
                progress: 0.64,
                jobName: "Honeycomb_Organizer.3mf",
                startedAt: now.addingTimeInterval(-2 * 3600),
                estimatedEndAt: now.addingTimeInterval(71 * 60),
                currentLayer: 140,
                totalLayers: 226,
                nozzleTempC: 220,
                rightNozzleTempC: 150,
                bedTempC: 60,
                bambuddyPrinterID: 1,
                isOffline: false,
                lightOn: true,
                lacksDeveloperMode: false
            ),
            PrintStatusSnapshot(
                printerID: "mock-workshop-x1c",
                printerName: "Workshop X1C",
                stateLabel: "Printing",
                isActive: true,
                progress: 0.22,
                jobName: "Gridfinity_Bin_2x3.3mf",
                startedAt: now.addingTimeInterval(-30 * 60),
                estimatedEndAt: now.addingTimeInterval(108 * 60),
                currentLayer: 56,
                totalLayers: 248,
                nozzleTempC: 220,
                bedTempC: 60,
                bambuddyPrinterID: 2,
                isOffline: false,
                lightOn: false,
                lacksDeveloperMode: true
            ),
            PrintStatusSnapshot(
                printerID: "mock-garage-p1s",
                printerName: "Garage P1S",
                stateLabel: "Idle",
                isActive: false,
                lastJobName: "Cable_Clips.3mf",
                finishedAt: now.addingTimeInterval(-42 * 60),
                lastOutcome: .completed,
                queuePreheatStage: "preheat",
                bambuddyPrinterID: 3,
                isOffline: false,
                lightOn: false
            ),
            PrintStatusSnapshot(
                printerID: "mock-office-a1",
                printerName: "Office A1",
                stateLabel: "Offline",
                isActive: false,
                lastJobName: "Desk_Hook.3mf",
                finishedAt: now.addingTimeInterval(-6 * 3600),
                lastOutcome: .completed,
                bambuddyPrinterID: 4,
                isOffline: true,
                lightOn: false
            ),
        ]
    }
}

// MARK: - Mapping

private extension PrintStatusSnapshot {
    var contentState: PrintActivityAttributes.ContentState {
        PrintActivityAttributes.ContentState(
            progress: progress,
            stateLabel: isOffline == true ? "Offline" : stateLabel,
            jobName: jobName,
            startedAt: startedAt,
            estimatedEndAt: estimatedEndAt,
            currentLayer: currentLayer,
            totalLayers: totalLayers,
            nozzleTempC: nozzleTempC,
            rightNozzleTempC: rightNozzleTempC,
            bedTempC: bedTempC,
            coverImage: nil,
            issueSeverity: issueSeverity,
            issueCount: issueCount,
            stageDetail: nil
        )
    }

    var statusColor: Color {
        if queuePreheatStage != nil, !isActive, isOffline != true, issueSeverity == nil {
            return WidgetPalette.statusWarning
        }
        return WidgetPalette.statusColor(
            stateLabel: stateLabel,
            isOffline: isOffline == true,
            issueSeverity: issueSeverity
        )
    }

    var deepLink: URL? { URL(string: "nozzlecast://printer/\(printerID)") }
    var cameraDeepLink: URL? { URL(string: "nozzlecast://camera/\(printerID)") }
}

// MARK: - Shared pieces

@MainActor
private func statusCover(
    _ snapshot: PrintStatusSnapshot,
    cover: CoverArt?,
    width: CGFloat,
    height: CGFloat,
    cornerRadius: CGFloat
) -> some View {
    BuildUpThumbnail(
        cover: cover,
        fraction: 1,
        width: width,
        height: height,
        cornerRadius: cornerRadius,
        showsBuildUp: false,
        edgeColor: snapshot.statusColor,
        isOnDarkSurface: false
    )
    .overlay(alignment: .topTrailing) {
        issueBadge(snapshot.contentState).padding(-3)
    }
}

private struct FinishedText: View {
    let snapshot: PrintStatusSnapshot
    let size: CGFloat

    var body: some View {
        Group {
            if snapshot.isOffline == true {
                Text("Offline")
            } else if let stage = snapshot.queuePreheatStage {
                if stage == "soak" { Text("Heat soak") } else { Text("Preheating") }
            } else if let finishedAt = snapshot.finishedAt {
                switch snapshot.lastOutcome {
                case .completed: Text("Finished \(finishedAt, style: .relative) ago")
                case .failed: Text("Failed \(finishedAt, style: .relative) ago")
                case .cancelled: Text("Cancelled \(finishedAt, style: .relative) ago")
                case nil: Text("Last print \(finishedAt, style: .relative) ago")
                }
            } else {
                Text("Idle")
            }
        }
        .font(.system(size: size, weight: .semibold))
        .foregroundStyle(snapshot.isOffline == true ? WidgetPalette.textSecondary : WidgetPalette.textPrimary)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

/// Adaptive status card used by Medium, Large, and ExtraLarge layouts.
private struct StatusCard: View {
    let snapshot: PrintStatusSnapshot
    let cover: CoverArt?
    let capturedAt: Date?
    let now: Date
    let thumbHeight: CGFloat
    let detailed: Bool
    var compact = false
    var showsQuickActions = false

    private var stampBesideName: Bool {
        detailed && snapshot.isActive && (compact || (snapshot.nozzleTempC != nil && snapshot.rightNozzleTempC != nil))
    }

    var body: some View {
        let state = snapshot.contentState
        HStack(alignment: .top, spacing: compact ? 10 : 14) {
            SafeSection {
                statusCover(
                    snapshot,
                    cover: cover,
                    width: compact ? 68 : 94,
                    height: thumbHeight,
                    cornerRadius: compact ? 12 : 16
                )
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 5) {
                    Circle()
                        .fill(snapshot.statusColor)
                        .frame(width: 6.5, height: 6.5)
                        .widgetAccentable()
                    Text(snapshot.printerName)
                        .font(.headline)
                        .foregroundStyle(WidgetPalette.textPrimary)
                        .lineLimit(1)
                    if stampBesideName {
                        Spacer(minLength: 4)
                        StatusStamp(capturedAt: capturedAt, now: now)
                    }
                }

                if snapshot.isActive {
                    SafeSection {
                        JobSubtitle(state: state, font: .caption, isOnDarkSurface: false)
                    }
                    SafeSection {
                        Countdown(state: state, referenceDate: now)
                            .font(.system(size: compact ? 23 : 29, weight: .bold))
                            .minimumScaleFactor(0.7)
                            .lineLimit(1)
                            .foregroundStyle(WidgetPalette.textPrimary)
                    }
                    if !compact {
                        SafeSection {
                            HStack(spacing: 6) {
                                if let end = state.estimatedEndAt {
                                    HStack(spacing: 3) {
                                        Image(systemName: "stopwatch")
                                        Text(end, style: .time)
                                    }
                                }
                                Spacer(minLength: 0)
                                Text(state.progress, format: .percent.precision(.fractionLength(0)))
                                    .fontWeight(.semibold)
                                    .monospacedDigit()
                                    .foregroundStyle(snapshot.statusColor)
                                    .widgetAccentable()
                            }
                            .font(.caption2)
                            .foregroundStyle(WidgetPalette.textSecondary)
                        }
                    }
                    if detailed {
                        SafeSection {
                            HStack(spacing: 5) {
                                if compact {
                                    Text(compactTemperatures(state))
                                        .font(.system(size: 10, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(WidgetPalette.textSecondary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.6)
                                } else {
                                    temperatureChips(state, isOnDarkSurface: false).fixedSize()
                                }
                                Spacer(minLength: 0)
                                if !stampBesideName {
                                    StatusStamp(capturedAt: capturedAt, now: now)
                                }
                            }
                        }
                    }
                } else {
                    if let last = snapshot.lastJobName {
                        Text(last)
                            .font(.caption)
                            .foregroundStyle(WidgetPalette.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    FinishedText(snapshot: snapshot, size: compact ? 17 : 20)
                    if detailed {
                        Spacer(minLength: 0)
                        HStack(spacing: 6) {
                            if showsQuickActions, !compact {
                                quickActionsRow
                            }
                            Spacer(minLength: 0)
                            StatusStamp(capturedAt: capturedAt, now: now)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var quickActionsRow: some View {
        HStack(spacing: 5) {
            if snapshot.isOffline != true, let cameraURL = snapshot.cameraDeepLink {
                Link(destination: cameraURL) {
                    WidgetIconActionPill(systemName: "video.fill", size: 22)
                }
            }
            if snapshot.isOffline != true, snapshot.bambuddyPrinterID != nil {
                let nextLight = !(snapshot.lightOn ?? false)
                Button(intent: WidgetToggleChamberLightIntent(printerID: snapshot.printerID, turnOn: nextLight)) {
                    WidgetIconActionPill(
                        systemName: snapshot.lightOn == true ? "lightbulb.fill" : "lightbulb",
                        isActive: snapshot.lightOn == true,
                        size: 22
                    )
                }
                .buttonStyle(.plain)
            }
            Button(intent: RefreshWidgetsIntent()) {
                WidgetIconActionPill(systemName: "arrow.clockwise", size: 22)
            }
            .buttonStyle(.plain)
        }
    }
}

private let compactCardWidth: CGFloat = 315

private func compactTemperatures(_ state: PrintActivityAttributes.ContentState) -> String {
    var parts: [String] = []
    if let left = state.nozzleTempC, let right = state.rightNozzleTempC {
        parts += ["L \(left)°", "R \(right)°"]
    } else if let nozzle = state.nozzleTempC {
        parts.append("\(nozzle)°")
    }
    if let bed = state.bedTempC { parts.append("\(bed)°") }
    return parts.joined(separator: " · ")
}

// MARK: - Small

private struct PrintStatusSmallView: View {
    let snapshot: PrintStatusSnapshot
    let cover: CoverArt?
    let now: Date

    var body: some View {
        ViewThatFits(in: .vertical) {
            content(cover: (56, 72), nameSize: 14, countSize: 24, finishedSize: 16)
            content(cover: (40, 44), nameSize: 13, countSize: 20, finishedSize: 14)
            content(cover: nil, nameSize: 13, countSize: 20, finishedSize: 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func content(cover size: (CGFloat, CGFloat)?, nameSize: CGFloat, countSize: CGFloat, finishedSize: CGFloat) -> some View {
        let state = snapshot.contentState
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                if let size {
                    SafeSection {
                        statusCover(snapshot, cover: cover, width: size.0, height: size.1, cornerRadius: 12)
                    }
                }
                Spacer(minLength: 4)
                if snapshot.isActive {
                    Text(state.progress, format: .percent.precision(.fractionLength(0)))
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(snapshot.statusColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(snapshot.statusColor.opacity(0.16)))
                        .widgetAccentable()
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Circle().fill(snapshot.statusColor).frame(width: 6, height: 6)
                Text(snapshot.printerName)
                    .font(.system(size: nameSize, weight: .semibold))
                    .foregroundStyle(WidgetPalette.textPrimary)
                    .lineLimit(1)
            }
            if snapshot.isActive {
                SafeSection {
                    Countdown(state: state, referenceDate: now)
                        .font(.system(size: countSize, weight: .bold))
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .foregroundStyle(WidgetPalette.textPrimary)
                }
            } else {
                FinishedText(snapshot: snapshot, size: finishedSize)
            }
        }
    }
}

// MARK: - Medium

private struct PrintStatusMediumView: View {
    let snapshot: PrintStatusSnapshot
    let cover: CoverArt?
    let capturedAt: Date?
    let now: Date

    var body: some View {
        GeometryReader { proxy in
            let isCompact = proxy.size.width < compactCardWidth
            VStack(alignment: .leading, spacing: 0) {
                StatusCard(
                    snapshot: snapshot,
                    cover: cover,
                    capturedAt: capturedAt,
                    now: now,
                    thumbHeight: isCompact ? proxy.size.height : max(82, proxy.size.height - (snapshot.isActive ? 28 : 0)),
                    detailed: true,
                    compact: isCompact,
                    showsQuickActions: !snapshot.isActive
                )
                if snapshot.isActive, !isCompact {
                    Spacer(minLength: 4)
                    HStack(spacing: 6) {
                        if snapshot.isOffline != true, let cameraURL = snapshot.cameraDeepLink {
                            Link(destination: cameraURL) {
                                HStack(spacing: 4) {
                                    Image(systemName: "video.fill")
                                    Text("Camera")
                                }
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(WidgetPalette.accentLight)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(WidgetPalette.accent.opacity(0.15)))
                                .overlay(Capsule().strokeBorder(WidgetPalette.accent.opacity(0.30), lineWidth: 0.5))
                                .widgetAccentable()
                            }
                        }
                        if snapshot.isOffline != true, snapshot.bambuddyPrinterID != nil {
                            let nextLight = !(snapshot.lightOn ?? false)
                            Button(intent: WidgetToggleChamberLightIntent(printerID: snapshot.printerID, turnOn: nextLight)) {
                                WidgetIconActionPill(
                                    systemName: snapshot.lightOn == true ? "lightbulb.fill" : "lightbulb",
                                    isActive: snapshot.lightOn == true,
                                    size: 22
                                )
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 0)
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
}

// MARK: - Large

private struct PrintStatusLargeView: View {
    let snapshots: [PrintStatusSnapshot]
    let covers: [String: CoverArt]
    let capturedAt: Date?
    let now: Date

    var body: some View {
        GeometryReader { proxy in
            let count = max(1, min(snapshots.count, 2))
            let footer: CGFloat = 24
            let dividers = CGFloat(count - 1) * 21
            let thumb = min(124, max(72, (proxy.size.height - footer - dividers) / CGFloat(count)))
            let isCompact = proxy.size.width < compactCardWidth
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(snapshots.prefix(2).enumerated()), id: \.element.printerID) { index, snapshot in
                    if index > 0 {
                        Rectangle()
                            .fill(WidgetPalette.divider)
                            .frame(height: 1)
                            .padding(.vertical, 10)
                    }
                    HStack(alignment: .bottom, spacing: 6) {
                        Link(destination: snapshot.deepLink ?? URL(string: "nozzlecast://monitor")!) {
                            StatusCard(
                                snapshot: snapshot,
                                cover: covers[snapshot.printerID],
                                capturedAt: capturedAt,
                                now: now,
                                thumbHeight: thumb,
                                detailed: false,
                                compact: isCompact
                            )
                        }
                        .buttonStyle(.plain)

                        if !isCompact, snapshot.isOffline != true {
                            VStack(spacing: 6) {
                                if let cameraURL = snapshot.cameraDeepLink {
                                    Link(destination: cameraURL) {
                                        WidgetIconActionPill(systemName: "video.fill", size: 24)
                                    }
                                }
                                if snapshot.bambuddyPrinterID != nil {
                                    let nextLight = !(snapshot.lightOn ?? false)
                                    Button(intent: WidgetToggleChamberLightIntent(printerID: snapshot.printerID, turnOn: nextLight)) {
                                        WidgetIconActionPill(
                                            systemName: snapshot.lightOn == true ? "lightbulb.fill" : "lightbulb",
                                            isActive: snapshot.lightOn == true,
                                            size: 24
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    StatusStamp(capturedAt: capturedAt, now: now, includePrefix: true)
                    Spacer()
                    Button(intent: RefreshWidgetsIntent()) {
                        WidgetIconActionPill(systemName: "arrow.clockwise", size: 22)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

// MARK: - iPad Extra Large

private struct PrintStatusExtraLargeView: View {
    let snapshots: [PrintStatusSnapshot]
    let covers: [String: CoverArt]
    let capturedAt: Date?
    let now: Date

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
    ]

    var body: some View {
        let activeCount = snapshots.filter(\.isActive).count
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("PRINT FLEET")
                    .font(.caption2.weight(.semibold))
                    .tracking(0.6)
                    .foregroundStyle(WidgetPalette.textTertiary)
                if activeCount > 0 {
                    Text("\(activeCount) active")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(WidgetPalette.statusPrinting)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(WidgetPalette.statusPrinting.opacity(0.15)))
                        .widgetAccentable()
                }
                Spacer()
                StatusStamp(capturedAt: capturedAt, now: now, includePrefix: true)
                Button(intent: RefreshWidgetsIntent()) {
                    WidgetIconActionPill(systemName: "arrow.clockwise", size: 22)
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(snapshots.prefix(4), id: \.printerID) { snapshot in
                    VStack(alignment: .leading, spacing: 6) {
                        Link(destination: snapshot.deepLink ?? URL(string: "nozzlecast://monitor")!) {
                            StatusCard(
                                snapshot: snapshot,
                                cover: covers[snapshot.printerID],
                                capturedAt: capturedAt,
                                now: now,
                                thumbHeight: 92,
                                detailed: false,
                                compact: true
                            )
                        }
                        .buttonStyle(.plain)
                        HStack(spacing: 6) {
                            if snapshot.isActive {
                                Text(compactTemperatures(snapshot.contentState))
                                    .font(.system(size: 10, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(WidgetPalette.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if snapshot.isOffline != true, let cameraURL = snapshot.cameraDeepLink {
                                Link(destination: cameraURL) {
                                    WidgetIconActionPill(systemName: "video.fill", size: 22)
                                }
                            }
                            if snapshot.isOffline != true, snapshot.bambuddyPrinterID != nil {
                                let nextLight = !(snapshot.lightOn ?? false)
                                Button(intent: WidgetToggleChamberLightIntent(printerID: snapshot.printerID, turnOn: nextLight)) {
                                    WidgetIconActionPill(
                                        systemName: snapshot.lightOn == true ? "lightbulb.fill" : "lightbulb",
                                        isActive: snapshot.lightOn == true,
                                        size: 22
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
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
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Lock Screen Accessories

private struct PrintStatusAccessoryCircularView: View {
    let snapshot: PrintStatusSnapshot
    let now: Date

    var body: some View {
        let state = snapshot.contentState
        if snapshot.isActive {
            Gauge(value: min(max(snapshot.progress, 0), 1)) {
                Image(systemName: "printer.fill")
            } currentValueLabel: {
                if countdownEnd(state, at: now) != nil {
                    Countdown(state: state, compact: true, referenceDate: now)
                        .font(.system(size: 11, weight: .bold))
                } else {
                    Text(snapshot.progress, format: .percent.precision(.fractionLength(0)))
                        .font(.system(size: 11, weight: .bold))
                        .monospacedDigit()
                }
            }
            .gaugeStyle(.accessoryCircular)
            .widgetAccentable()
        } else {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 1) {
                    Image(systemName: snapshot.isOffline == true ? "wifi.slash" : (snapshot.queuePreheatStage != nil ? "flame.fill" : "checkmark.circle"))
                        .font(.system(size: 16, weight: .semibold))
                    Text(snapshot.isOffline == true ? "Off" : (snapshot.queuePreheatStage != nil ? "Heat" : "Idle"))
                        .font(.system(size: 9, weight: .bold))
                }
            }
        }
    }
}

private struct PrintStatusAccessoryRectangularView: View {
    let snapshot: PrintStatusSnapshot
    let now: Date

    var body: some View {
        let state = snapshot.contentState
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: snapshot.isOffline == true ? "wifi.slash" : (snapshot.issueSeverity != nil ? "exclamationmark.triangle.fill" : "printer.fill"))
                    .font(.caption2)
                Text(snapshot.printerName)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .widgetAccentable()

            if snapshot.isActive {
                if let job = state.jobName {
                    Text(job)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                HStack(spacing: 6) {
                    Countdown(state: state, compact: true, referenceDate: now)
                        .font(.headline.weight(.bold))
                        .monospacedDigit()
                    Text(snapshot.progress, format: .percent.precision(.fractionLength(0)))
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Text(compactTemperatures(state))
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                FinishedText(snapshot: snapshot, size: 14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private struct PrintStatusAccessoryInlineView: View {
    let snapshot: PrintStatusSnapshot
    let now: Date

    var body: some View {
        let state = snapshot.contentState
        if snapshot.isActive {
            if let end = countdownEnd(state, at: now) {
                let mins = max(1, Int((end.timeIntervalSince(now) / 60).rounded(.up)))
                let dur = Duration.seconds(Double(mins) * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
                Label("\(snapshot.printerName) · \(dur)", systemImage: "printer.fill")
            } else {
                Label("\(snapshot.printerName) · \(state.stateLabel)", systemImage: "printer.fill")
            }
        } else if snapshot.isOffline == true {
            Label("\(snapshot.printerName) · Offline", systemImage: "wifi.slash")
        } else if snapshot.queuePreheatStage != nil {
            Label("\(snapshot.printerName) · Preheating", systemImage: "flame.fill")
        } else {
            Label("\(snapshot.printerName) · Idle", systemImage: "printer")
        }
    }
}

// MARK: - Entry view

struct PrintStatusWidgetEntryView: View {
    var entry: PrintStatusEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.showsWidgetContainerBackground) private var showsContainerBackground

    var body: some View {
        let ambientTint = entry.snapshots.first?.statusColor ?? WidgetPalette.accent
        Group {
            if let first = entry.snapshots.first {
                switch family {
                case .systemSmall:
                    if !showsContainerBackground {
                        PrintStatusStandByView(snapshot: first, now: entry.date)
                            .widgetURL(first.deepLink)
                    } else {
                        PrintStatusSmallView(snapshot: first, cover: entry.covers[first.printerID], now: entry.date)
                            .widgetURL(first.deepLink)
                    }
                case .systemLarge:
                    PrintStatusLargeView(snapshots: entry.snapshots, covers: entry.covers, capturedAt: entry.capturedAt, now: entry.date)
                case .systemExtraLarge:
                    PrintStatusExtraLargeView(snapshots: entry.snapshots, covers: entry.covers, capturedAt: entry.capturedAt, now: entry.date)
                case .accessoryCircular:
                    PrintStatusAccessoryCircularView(snapshot: first, now: entry.date)
                        .widgetURL(first.deepLink)
                case .accessoryRectangular:
                    PrintStatusAccessoryRectangularView(snapshot: first, now: entry.date)
                        .widgetURL(first.deepLink)
                case .accessoryInline:
                    PrintStatusAccessoryInlineView(snapshot: first, now: entry.date)
                        .widgetURL(first.deepLink)
                default:
                    PrintStatusMediumView(snapshot: first, cover: entry.covers[first.printerID], capturedAt: entry.capturedAt, now: entry.date)
                        .widgetURL(first.deepLink)
                }
            } else {
                emptyState
            }
        }
        .containerBackground(for: .widget) {
            if family == .accessoryCircular || family == .accessoryRectangular || family == .accessoryInline {
                Color.clear
            } else {
                WidgetBackgroundView(ambientTint: ambientTint)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "printer")
                .font(.title2)
                .foregroundStyle(WidgetPalette.textTertiary)
            Text("Open NozzleCast to see your printers")
                .font(.caption.weight(.semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(WidgetPalette.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - StandBy small view

private struct PrintStatusStandByView: View {
    var snapshot: PrintStatusSnapshot
    var now: Date

    var body: some View {
        let progress = min(max(snapshot.progress, 0), 1)
        let color = snapshot.statusColor
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .stroke(color.opacity(0.24), lineWidth: 9)
                Circle()
                    .trim(from: 0, to: snapshot.isActive ? progress : 1)
                    .stroke(color, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 2) {
                    if snapshot.isActive {
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .minimumScaleFactor(0.6)
                        if let end = snapshot.estimatedEndAt, end > now {
                            Text(end, style: .relative)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(color)
                                .lineLimit(1)
                        }
                    } else {
                        Image(systemName: snapshot.issueSeverity != nil ? "exclamationmark.triangle.fill" : "printer.fill")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(color)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(2)

            HStack(spacing: 4) {
                if snapshot.issueSeverity != nil {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(color)
                }
                Text(snapshot.printerName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Widget

struct PrintStatusWidget: Widget {
    let kind = "PrintStatusWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: PrintStatusWidgetIntent.self, provider: PrintStatusProvider()) { entry in
            PrintStatusWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Print Status")
        .description("Your print's progress and time left, like the Live Activity.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .systemLarge,
            .systemExtraLarge,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline,
        ])
    }
}

// MARK: - Previews

#Preview("Print Status – Small", as: .systemSmall) {
    PrintStatusWidget()
} timeline: {
    PrintStatusEntry(date: .now, capturedAt: .now.addingTimeInterval(-240), snapshots: [PrintStatusProvider.mockSnapshots()[0]])
}

#Preview("Print Status – Medium", as: .systemMedium) {
    PrintStatusWidget()
} timeline: {
    PrintStatusEntry(date: .now, capturedAt: .now.addingTimeInterval(-240), snapshots: [PrintStatusProvider.mockSnapshots()[0]])
}

#Preview("Print Status – Large", as: .systemLarge) {
    PrintStatusWidget()
} timeline: {
    PrintStatusEntry(date: .now, capturedAt: .now.addingTimeInterval(-240), snapshots: Array(PrintStatusProvider.mockSnapshots().prefix(2)))
}

#Preview("Print Status – Extra Large", as: .systemExtraLarge) {
    PrintStatusWidget()
} timeline: {
    PrintStatusEntry(date: .now, capturedAt: .now.addingTimeInterval(-240), snapshots: PrintStatusProvider.mockSnapshots())
}
