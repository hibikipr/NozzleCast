import os
import SwiftUI

struct MonitorView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var showNotifications = false
    @State private var unreadCount = 0
    @State private var unreadCountTask: Task<Void, Never>?
    /// Drives the compact (iPhone, folded Duo) push/pop stack.
    @State private var path: [String] = []
    /// Drives the regular-width (iPad, unfolded Duo) split-view detail column.
    @State private var selectedPrinterID: String?
    /// Whether the printer list column is showing in the regular-width split view. The detail
    /// pane's back button toggles this instead of clearing `selectedPrinterID`, so bringing the
    /// list back up never blanks the detail the user was already looking at.
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @AppStorage(PrinterCardLayout.storageKey) private var cardLayout: PrinterCardLayout = .classic
    @Binding var selectedTab: RootTab

    private struct ListSnapshot {
        var sortedPrinters: [Printer]
        var printingCount: Int
        var attentionCount: Int
        var latestPrintByPrinterID: [String: PrintRecord]
    }

    /// Grouped like Bambuddy's printer page: anything needing attention first, then what's
    /// printing, then what just finished, then idle and offline — each group in server order.
    private func makeListSnapshot() -> ListSnapshot {
        let printers = store.printers
        var printingCount = 0
        var attentionCount = 0
        for printer in printers {
            if printer.state == .printing { printingCount += 1 }
            if printer.needsAttention { attentionCount += 1 }
        }
        func rank(_ printer: Printer) -> Int {
            if printer.needsAttention { return 0 }
            switch printer.state {
            case .printing, .paused: return 1
            case .finished, .failed: return 2
            case .idle: return 3
            case .offline: return 4
            }
        }
        let sortedPrinters = printers.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)

        var latestPrintByPrinterID: [String: PrintRecord] = [:]
        for record in store.printHistory {
            if let printerID = record.printerID, latestPrintByPrinterID[printerID] == nil {
                latestPrintByPrinterID[printerID] = record
            }
        }

        return ListSnapshot(
            sortedPrinters: sortedPrinters,
            printingCount: printingCount,
            attentionCount: attentionCount,
            latestPrintByPrinterID: latestPrintByPrinterID
        )
    }

    /// The printer's most recent print from the precomputed map, for its idle card.
    private func lastPrint(for printerID: String, in latestPrintByPrinterID: [String: PrintRecord]) -> LastPrintSummary? {
        latestPrintByPrinterID[printerID].map {
            LastPrintSummary(name: $0.name, outcome: $0.outcome, verdict: $0.verdict, finishedAt: $0.finishedAt, record: $0)
        }
    }

    private var isConnecting: Bool { store.isLoadingPrinters }

    var body: some View {
        let snapshot = makeListSnapshot()
        Group {
            if horizontalSizeClass == .compact {
                NavigationStack(path: $path) {
                    printerList(snapshot)
                        .navigationDestination(for: String.self) { id in
                            PrinterDetailView(printerID: id)
                        }
                }
            } else {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    printerList(snapshot)
                        // Cards need ~370pt to fit name, temperatures and progress footer on
                        // one line; the default sidebar width (and the open-pose overlay) is narrower.
                        .navigationSplitViewColumnWidth(min: 380, ideal: 400, max: 460)
                } detail: {
                    if let selectedPrinterID {
                        PrinterDetailView(printerID: selectedPrinterID, hidesTabBar: false, onBack: {
                            columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
                        }, backIcon: "sidebar.left")
                        .id(selectedPrinterID)
                    } else {
                        // In portrait the list slides over the detail pane instead of sitting
                        // beside it, and this centered placeholder pokes out past the overlay's
                        // edge. Leave it blank while the list is up there; it returns once the
                        // overlay is dismissed.
                        GeometryReader { proxy in
                            if columnVisibility == .all && proxy.size.width < proxy.size.height {
                                Color.clear
                            } else {
                                ContentUnavailableView(String(localized: "Select a Printer"), systemImage: "printer.fill")
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                    }
                }
                .toolbar(removing: .sidebarToggle)
            }
        }
        .sheet(isPresented: $showNotifications, onDismiss: refreshUnreadCount) {
            NavigationStack {
                NotificationsView(showsDoneButton: true)
            }
        }
        .task { await loadUnreadCount() }
        // Idle cards recap each printer's last print from the print history; a print that just
        // finished isn't in it until it's reloaded.
        .task(id: store.printers.map(\.state)) { await store.loadPrints() }
        // Without Firebase, alerts land in the history during a refresh (BambuddyAlertFeed),
        // not through the notification extension — re-read the badge after each one.
        .onChange(of: store.lastSuccessfulRefreshAt) { refreshUnreadCount() }
        .onChange(of: store.pendingDeepLinkPrinterID) { _, id in
            guard let id else { return }
            if horizontalSizeClass == .compact {
                path = [id]
            } else {
                selectedPrinterID = id
            }
            store.pendingDeepLinkPrinterID = nil
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { break }
                if case .connected = store.connectionStatus, !store.isRefreshing {
                    AppLog.app.debug("poll: foreground refresh tick")
                    await store.refresh()
                } else if case .failed = store.connectionStatus {
                    // 421 / transient network errors drop connectionStatus to .failed;
                    // rather than waiting for the next foreground event, reconnect here.
                    AppLog.app.error("poll: reconnect attempt after failed state")
                    await store.testConnectionAndRefresh()
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: AppLog.app.debug("scenePhase -> active (connectionStatus=\(String(describing: store.connectionStatus), privacy: .private))")
            case .inactive: AppLog.app.debug("scenePhase -> inactive")
            case .background:
                AppLog.app.debug("scenePhase -> background")
                BambuddyAlertFeed.scheduleBackgroundCheck()
            @unknown default: break
            }
            guard phase == .active else { return }
            refreshUnreadCount()
            // ActivityKit only allows starting a *new* Live Activity while the app is
            // foreground (Notification Service Extension attempts to do it while
            // backgrounded/locked always throw `.visibility` — see
            // NotificationService.updateLiveActivity). This is what actually catches up a
            // print that started while the app was backgrounded: a cold launch already
            // triggers AppStore.init()'s refresh, but resuming an app the system kept alive
            // in memory doesn't re-run init, so without this a still-live process would sit
            // there showing no Live Activity until manually pulled-to-refresh.
            if store.isLive {
                Task { await store.refresh() }
            } else if case .failed = store.connectionStatus {
                // A transient launch failure (e.g. network not yet routed) leaves
                // connectionStatus as .failed, which makes isLive false and blocks
                // the refresh above — so the app stays stuck on mock data forever
                // without a pull-to-refresh. Retry the full connection here instead.
                Task { await store.testConnectionAndRefresh() }
            }
        }
    }

    /// Shared between both layouts: pushes to `PrinterDetailView` on compact width (unchanged
    /// from before), and sets `selectedPrinterID` — which the split view's detail column reads —
    /// on regular width (iPad, unfolded Duo), so the printer list stays visible alongside the
    /// selected printer's detail instead of being replaced by it.
    private func printerList(_ snapshot: ListSnapshot) -> some View {
        let isMonitorLive = (selectedTab == .monitor) && !showNotifications && (horizontalSizeClass == .regular || path.isEmpty)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("NozzleCast")
                            .ncFont(size: 34, weight: .bold, relativeTo: .largeTitle)
                        Group {
                            if isConnecting {
                                Text("Connecting to server…")
                            } else {
                                // Automatic grammar agreement: "1 printer", "2 printers".
                                if snapshot.attentionCount == 1 {
                                    Text("\(snapshot.printingCount) printing · 1 needs attention", comment: "Monitor header when one printer needs attention")
                                } else if snapshot.attentionCount > 1 {
                                    Text("\(snapshot.printingCount) printing · \(snapshot.attentionCount) need attention", comment: "Monitor header when several printers need attention")
                                } else {
                                    Text("\(snapshot.printingCount) printing · ^[\(snapshot.sortedPrinters.count) printer](inflect: true)")
                                }
                            }
                        }
                        .ncFont(size: 15, relativeTo: .subheadline)
                        .foregroundStyle(NCColor.textSecondary)
                    }
                    Spacer()
                    Menu {
                        Picker(selection: $cardLayout) {
                            ForEach(PrinterCardLayout.allCases) { layout in
                                Label(layout.title, systemImage: layout.systemImage).tag(layout)
                            }
                        } label: {
                            Text("Card Layout", comment: "Monitor header menu: choose how printer cards look")
                        }
                    } label: {
                        Image(systemName: cardLayout.systemImage)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(NCColor.cardFill))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(Text("Card layout", comment: "Accessibility label for the Monitor header's card layout menu"))
                    .padding(.top, 5)
                    Button {
                        showNotifications = true
                    } label: {
                        Image(systemName: unreadCount > 0 ? "bell.badge.fill" : "bell")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(unreadCount > 0 ? NCColor.accentLight : .white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(NCColor.cardFill))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(
                        unreadCount > 0
                            ? Text("Notifications, ^[\(unreadCount) unread](inflect: true)", comment: "Accessibility label for the Monitor header's notifications button when unread alerts exist")
                            : Text("Notifications", comment: "Accessibility label for the Monitor header's notifications button")
                    )
                    .padding(.top, 5)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 4)

                if store.showsDemoDataBanner {
                    DemoDataBanner(connectionStatus: store.connectionStatus) { selectedTab = .settings }
                        .padding(.horizontal, 16)
                } else if let message = store.serverUnreachableMessage {
                    ServerUnreachableBanner(message: message) { selectedTab = .settings }
                        .padding(.horizontal, 16)
                }

                if isConnecting {
                    VStack(spacing: 14) {
                        ProgressView().tint(NCColor.accentLight)
                        Text("Loading your printers…")
                            .ncFont(size: 13, relativeTo: .footnote)
                            .foregroundStyle(NCColor.textTertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
                } else {
                    ForEach(snapshot.sortedPrinters) { printer in
                        printerRow(
                            printer,
                            lastPrint: lastPrint(for: printer.id, in: snapshot.latestPrintByPrinterID),
                            isMonitorLive: isMonitorLive
                        )
                        .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.bottom, 100)
        }
        .background(NCColor.canvasBackground.ignoresSafeArea())
        .navigationBarHidden(true)
        .refreshable { await store.testConnectionAndRefresh() }
    }

    @ViewBuilder
    private func printerRow(_ printer: Printer, lastPrint: LastPrintSummary?, isMonitorLive: Bool) -> some View {
        let card = PrinterCard(
            id: printer.id,
            name: printer.name,
            state: printer.state,
            jobFileName: printer.jobFileName,
            progress: printer.progress,
            etaDescription: printer.etaDescription,
            estimatedFinish: printer.estimatedFinish,
            currentLayer: printer.currentLayer,
            totalLayers: printer.totalLayers,
            stageDetail: printer.stageDetail,
            alertCount: printer.hmsErrors.count,
            alertLevel: printer.alertLevel,
            nozzleTemp: printer.nozzle.current,
            bedTemp: printer.bed.current,
            chamberTemp: printer.chamber?.current,
            queuePreheat: printer.queuePreheat,
            awaitingPlateClear: printer.awaitingPlateClear,
            lastPrint: lastPrint,
            allTrays: printer.allTrays,
            imageAssetName: printer.imageAssetName,
            layout: cardLayout,
            isCameraPaused: !isMonitorLive,
            isActive: isMonitorLive
        )
        if horizontalSizeClass == .compact {
            NavigationLink(value: printer.id) { card }
                .buttonStyle(.plain)
        } else {
            Button { selectedPrinterID = printer.id } label: { card }
                .buttonStyle(.plain)
        }
    }

    private func refreshUnreadCount() {
        unreadCountTask?.cancel()
        unreadCountTask = Task {
            await loadUnreadCount()
        }
    }

    private func loadUnreadCount() async {
        let count = await Task.detached(priority: .utility) {
            PushSharedStore.unreadCount()
        }.value
        guard !Task.isCancelled else { return }
        unreadCount = count
    }
}

/// The last finished print on a printer, as the idle card's one-line recap.
struct LastPrintSummary: Equatable {
    var name: String
    var outcome: PrintRecord.Outcome
    var verdict: PrintVerdict?
    var finishedAt: Date?
    /// For the print log's plate thumbnail, which the layouts with a picture tile show once the
    /// printer's own cover is gone.
    var record: PrintRecord
}

/// One printer on the Monitor tab, laid out like Bambuddy's printer card: the printer's state on
/// its own line and any HMS alert as a separate pill, never one in place of the other. Every card
/// has the same minimum height whatever the state, so the list doesn't jump as prints start and
/// finish.
///
/// Narrow, per-field inputs rather than the whole `Printer` struct, so the card doesn't re-render
/// when a field it doesn't show (fans, Wi-Fi, maintenance, …) changes on a refresh.
struct PrinterCard: View {
    var id: String
    var name: String
    var state: PrinterState
    var jobFileName: String?
    var progress: Double?
    var etaDescription: String?
    var estimatedFinish: Date?
    var currentLayer: Int?
    var totalLayers: Int?
    /// Extra detail beyond `state.label` — e.g. "Heatbed preheating", or "Purifying the chamber
    /// air" after progress hits 100%. Nil most of the time.
    var stageDetail: String?
    var alertCount: Int
    var alertLevel: HMSError.Level?
    var nozzleTemp: Int?
    var bedTemp: Int?
    var chamberTemp: Int?
    /// A queue job heating this printer before it is sent. Shown in place of the finished or idle
    /// recap, which would otherwise make a printer that is working on its next job look stuck.
    var queuePreheat: QueuePreheat?
    var awaitingPlateClear: Bool
    var lastPrint: LastPrintSummary?
    var allTrays: [AMSTray]
    var imageAssetName: String?
    var layout: PrinterCardLayout = .classic
    var isCameraPaused: Bool = false
    var isActive: Bool = true
    @Environment(AppStore.self) private var store
    @State private var isCameraLive = false
    /// Picture in picture: whether a tap has brought the camera or cover up to the big tile.
    @State private var isMediaSwapped = false

    private static let thumbnailSize: CGFloat = 80
    private static let twinTileHeight: CGFloat = 116
    private static let heroHeight: CGFloat = 160
    private static let pipSize: CGFloat = 88
    private static let pipInsetSize: CGFloat = 42
    /// How far the picture-in-picture inset hangs past the big tile's corner.
    private static let pipOverhang: CGFloat = 10

    private var hasJob: Bool { state == .printing || state == .paused }
    /// The camera frame on screen is live, not the cover standing in for it.
    private var showsLiveFrame: Bool { state == .printing && isCameraLive }

    var body: some View {
        Group {
            switch layout {
            case .classic:
                rowCard(tileHeight: Self.thumbnailSize) { thumbnail }
            case .pictureInPicture:
                rowCard(tileHeight: Self.pipSize + Self.pipOverhang) { pictureInPicture }
            case .twinTiles:
                stackedCard { twinTiles }
            case .hero:
                stackedCard { hero }
            }
        }
        .padding(14)
        .glassCard()
    }

    /// A tile on the left, the details beside it and a chevron — the classic card's shape.
    private func rowCard(tileHeight: CGFloat, @ViewBuilder tile: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 14) {
            tile()
            details(showsProgressBar: true)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(NCColor.textTertiary)
                .frame(height: tileHeight)
        }
        .frame(minHeight: tileHeight, alignment: .top)
    }

    /// Pictures across the top, the details underneath. The hero draws progress along its
    /// picture's bottom edge, so it drops the bar.
    private func stackedCard(@ViewBuilder media: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            media()
            details(showsProgressBar: layout != .hero)
        }
    }

    private func details(showsProgressBar: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(name)
                    .ncFont(size: 16, weight: .semibold, relativeTo: .headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if hasJob, let nozzleTemp, let bedTemp {
                    temperatures(nozzle: nozzleTemp, bed: bedTemp)
                }
                if alertCount > 0, let alertLevel {
                    InfoPill(icon: HMSError.Level.pillSymbol, text: "\(alertCount)", tint: alertLevel.color)
                        .accessibilityLabel(Text("^[\(alertCount) alert](inflect: true)", comment: "Accessibility label for a printer card's alert pill"))
                }
            }

            statusLine

            if let heating {
                preheatDetail(heating)
            } else if hasJob {
                if let job = jobFileName {
                    Text(job)
                        .ncFont(size: 12.5, relativeTo: .caption)
                        .foregroundStyle(NCColor.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if showsProgressBar {
                    ProgressBar(progress: progress ?? 0, tint: progressTint)
                        .padding(.top, 2)
                }
                progressFooter
            } else if state != .offline {
                idleDetail
            }

            if !allTrays.isEmpty {
                FlowLayout(spacing: 6, rowSpacing: 6) {
                    ForEach(allTrays) { tray in
                        let spool = store.spool(tray.spoolID)
                        Group {
                            if let spool { spool.swatch.clipShape(Circle()) }
                            else { Circle().fill(Color.white.opacity(0.08)) }
                        }
                        .frame(width: 13, height: 13)
                    }
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var progressTint: Color { state == .paused ? NCColor.statusWarning : NCColor.accent }

    /// "● Printing · Heatbed preheating" — the phase in its own color.
    private var statusLine: some View {
        HStack(spacing: 6) {
            if let heating {
                StatusDot(state: .printing)
                Text(heating.label)
                    .ncFont(size: 13, weight: .medium, relativeTo: .footnote)
                    .foregroundStyle(PrinterState.printing.color)
                    .lineLimit(1)
            } else {
                StatusDot(state: state)
                Text(stageDetail.map { "\(state.label) · \($0)" } ?? state.label)
                    .ncFont(size: 13, weight: .medium, relativeTo: .footnote)
                    .foregroundStyle(state == .idle || state == .offline ? NCColor.textSecondary : state.color)
                    .lineLimit(1)
            }
        }
    }

    /// The queue job heating this printer, unless a print is already running on it.
    private var heating: QueuePreheat? { hasJob ? nil : queuePreheat }

    /// The job, the bed and chamber against their targets, the soak's time left, and Start now.
    private func preheatDetail(_ preheat: QueuePreheat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let job = preheat.jobName {
                Text(job)
                    .ncFont(size: 12.5, relativeTo: .caption)
                    .foregroundStyle(NCColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            HStack(spacing: 10) {
                Text("\(Text("Bed"))\(Text(verbatim: " \(bedTemp ?? 0)° / \(preheat.bedTarget)°"))")
                if preheat.chamberMeasured, preheat.chamberTarget > 0, let chamberTemp {
                    Text("\(Text("Chamber"))\(Text(verbatim: " \(chamberTemp)° / \(preheat.chamberTarget)°"))")
                }
            }
            .ncFont(size: 12, relativeTo: .caption)
            .foregroundStyle(NCColor.textSecondary)
            .lineLimit(1)
            if let end = preheat.soakEndsAt, end > Date() {
                Label {
                    Text(end, style: .timer).monospacedDigit()
                } icon: {
                    Image(systemName: "timer")
                }
                .ncFont(size: 12, relativeTo: .caption)
                .foregroundStyle(NCColor.textSecondary)
            }
            if store.serverFlavor != .printbuddy {
                Button {
                    store.startQueuePreheatNow(preheat.queueItemID)
                } label: {
                    Label("Start now", systemImage: "play.fill")
                        .ncFont(size: 13, weight: .semibold, relativeTo: .footnote)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(NCColor.accent))
                        .foregroundStyle(NCColor.onAccent)
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
    }

    /// "62% · 140/226" on the left, "48m · 10:42" on the right — terse, as the card is narrow;
    /// the printer screen's job card spells it out. The times never truncate; the layer count
    /// gives way first.
    private var progressFooter: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Text(progress ?? 0, format: .percent.precision(.fractionLength(0)))
                    .fixedSize()
                if let currentLayer, let totalLayers, totalLayers > 0 {
                    Text("· \(currentLayer)/\(totalLayers)", comment: "Print progress in layers on a printer card, e.g. '· 140/226'")
                        .accessibilityLabel(Text("layer \(currentLayer) of \(totalLayers)", comment: "Accessibility label for the layer count on a printer card"))
                }
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            if let etaDescription {
                HStack(spacing: 4) {
                    Text(etaDescription)
                        .accessibilityLabel(Text("\(etaDescription) left", comment: "Remaining print time, e.g. '12m left'"))
                    if let estimatedFinish {
                        Text("· \(estimatedFinish.formatted(date: .omitted, time: .shortened))", comment: "Clock time the print should finish")
                    }
                }
                .lineLimit(1)
                .fixedSize()
                .layoutPriority(1)
            }
        }
        .ncFont(size: 12, weight: .medium, relativeTo: .caption)
        .foregroundStyle(NCColor.textTertiary)
    }

    /// What's worth knowing about a printer that isn't printing: whether the plate is clear for
    /// the next job, and how the last print came out.
    @ViewBuilder
    private var idleDetail: some View {
        Label(
            awaitingPlateClear
                ? String(localized: "Plate not clear", comment: "Printer card: parts still on the build plate")
                : String(localized: "Plate clear", comment: "Printer card: build plate is empty"),
            systemImage: awaitingPlateClear ? "square.dashed" : "checkmark.square"
        )
        .ncFont(size: 12.5, relativeTo: .caption)
        .foregroundStyle(awaitingPlateClear ? NCColor.statusWarning : NCColor.textSecondary)
        .labelStyle(.titleAndIcon)

        if let lastPrint {
            // Only the name gives way to a narrow card; the outcome and time always show.
            HStack(spacing: 4) {
                Text("Last: \(lastPrint.name)", comment: "Printer card: the printer's most recent print")
                    .lineLimit(1)
                    .truncationMode(.tail)
                let suffix = lastPrintSuffix(lastPrint)
                if !suffix.isEmpty {
                    Text("· \(suffix)")
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .ncFont(size: 12, relativeTo: .caption)
            .foregroundStyle(NCColor.textTertiary)
        }
    }

    /// "Good · 19 hours ago", the part of the last-print line after its name.
    private func lastPrintSuffix(_ last: LastPrintSummary) -> String {
        var parts: [String] = []
        switch (last.outcome, last.verdict) {
        case (.failed, _): parts.append(String(localized: "Failed", comment: "Print history status"))
        case (.cancelled, _): parts.append(String(localized: "Cancelled", comment: "Print history status"))
        case (_, .good?): parts.append(String(localized: "Good", comment: "Print verdict"))
        case (_, .reject?): parts.append(String(localized: "Reject", comment: "Print verdict"))
        default: break
        }
        if let finishedAt = last.finishedAt {
            parts.append(finishedAt.formatted(.relative(presentation: .named)))
        }
        return parts.joined(separator: " · ")
    }

    private func temperatures(nozzle: Int, bed: Int) -> some View {
        HStack(spacing: 6) {
            Label("\(nozzle)°", systemImage: "flame")
            Label("\(bed)°", systemImage: "square.3.layers.3d.bottom.filled")
        }
        .labelStyle(CompactIconLabelStyle())
        .lineLimit(1)
        // Never wrap digits vertically; the name truncates instead.
        .fixedSize()
        .ncFont(size: 11.5, weight: .medium, relativeTo: .caption2)
        .foregroundStyle(NCColor.textTertiary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Nozzle \(nozzle) degrees, bed \(bed) degrees", comment: "Accessibility label for a printer card's temperatures"))
    }

    @ViewBuilder
    private var thumbnail: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(printerBackdrop)
            if state == .printing {
                LiveCameraView(printerID: id, pollInterval: 5, maxPixelSize: Self.thumbnailSize * 3, coverFallbackJobIdentity: jobFileName ?? id, printerArtAssetName: imageAssetName, isShowingLiveFrame: $isCameraLive, isPaused: isCameraPaused)
                    .font(.system(size: 24))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let imageAssetName {
                AnimatedPrinterImage(assetName: imageAssetName, state: state, isActive: isActive)
                    .padding(10)
            } else {
                PrinterThumbnailImage(assetName: nil)
                    .padding(10)
            }
        }
        .frame(width: Self.thumbnailSize, height: Self.thumbnailSize)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(NCColor.printerWellBorder, lineWidth: 1)
        )
        .overlay(alignment: .topLeading) {
            if showsLiveFrame {
                LiveBadge().padding(5)
            }
        }
    }

    // MARK: - Printer and picture layouts

    /// Behind the printer art: light for a dark model, dark for a light one (see
    /// `PrinterArtBackdrop`).
    private var printerBackdrop: Color { PrinterArtBackdrop.color(for: imageAssetName) }

    @ViewBuilder
    private var printerArt: some View {
        if let imageAssetName {
            AnimatedPrinterImage(assetName: imageAssetName, state: state, isActive: isActive)
        } else {
            PrinterThumbnailImage(assetName: nil)
        }
    }

    /// The camera while printing (the cover standing in when there's no frame), otherwise the
    /// cover of the printer's job, or the last print's plate thumbnail from the print log once the
    /// printer has none (an idle printer whose job was cleared). Never the printer art: in
    /// these layouts the printer has a tile of its own.
    @ViewBuilder
    private func media(maxPixelSize: CGFloat) -> some View {
        Group {
            if state == .printing {
                LiveCameraView(printerID: id, pollInterval: 5, maxPixelSize: maxPixelSize, coverFallbackJobIdentity: jobFileName ?? id, isShowingLiveFrame: $isCameraLive, isPaused: isCameraPaused)
            } else {
                PrinterCoverImage(printerID: id, jobIdentity: jobFileName ?? lastPrint?.name ?? id, maxPixelSize: maxPixelSize, fallbackRecord: hasJob ? nil : lastPrint?.record)
            }
        }
        .font(.system(size: 22))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NCColor.printerWell)
    }

    @ViewBuilder
    private var liveBadge: some View {
        if showsLiveFrame {
            LiveBadge().padding(6)
        }
    }

    private var twinTiles: some View {
        HStack(spacing: 10) {
            printerArt
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(printerBackdrop)
                .wellTile(cornerRadius: 14)
            media(maxPixelSize: 500)
                .wellTile(cornerRadius: 14)
                .overlay(alignment: .topLeading) { liveBadge }
        }
        .frame(height: Self.twinTileHeight)
    }

    private var hero: some View {
        media(maxPixelSize: 1000)
            .frame(height: Self.heroHeight)
            .overlay(alignment: .topLeading) { liveBadge }
            .overlay(alignment: .topTrailing) {
                if state == .printing, let etaDescription {
                    Text("\(etaDescription) left", comment: "Remaining print time, e.g. '12m left'")
                        .ncFont(size: 12, weight: .semibold, relativeTo: .caption)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.black.opacity(0.55)))
                        .padding(8)
                }
            }
            .overlay(alignment: .bottomLeading) {
                printerArt
                    .padding(6)
                    .frame(width: 86, height: 64)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(printerBackdrop.opacity(0.9)))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1))
                    .padding(8)
                    .padding(.bottom, hasJob ? 3 : 0)
            }
            .overlay(alignment: .bottom) {
                if hasJob {
                    ProgressBar(progress: progress ?? 0, height: 4, tint: progressTint)
                }
            }
            .wellTile(cornerRadius: 14)
    }

    /// The big tile with a small one hanging off its corner; a tap swaps which is which. Both
    /// layers keep their place in the stack, so swapping never restarts the camera or refetches
    /// the cover.
    private var pictureInPicture: some View {
        Button {
            withAnimation(.snappy) { isMediaSwapped.toggle() }
        } label: {
            ZStack(alignment: .topLeading) {
                pipLayer(isBig: !isMediaSwapped) {
                    printerArt
                        .padding(isMediaSwapped ? 4 : 10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(printerBackdrop)
                }
                pipLayer(isBig: isMediaSwapped) {
                    media(maxPixelSize: Self.pipSize * 3)
                        .overlay(alignment: .topLeading) {
                            if showsLiveFrame {
                                if isMediaSwapped {
                                    LiveBadge().padding(5)
                                } else {
                                    Circle()
                                        .fill(NCColor.statusPrinting)
                                        .frame(width: 7, height: 7)
                                        .padding(5)
                                }
                            }
                        }
                }
            }
            .frame(width: Self.pipSize + Self.pipOverhang, height: Self.pipSize + Self.pipOverhang, alignment: .topLeading)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Swap the printer and the picture", comment: "Accessibility label for the picture-in-picture tile on a printer card"))
    }

    private func pipLayer(isBig: Bool, @ViewBuilder content: () -> some View) -> some View {
        let size = isBig ? Self.pipSize : Self.pipInsetSize
        let radius: CGFloat = isBig ? 16 : 11
        let inset = Self.pipSize + Self.pipOverhang - Self.pipInsetSize
        return content()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(isBig ? NCColor.printerWellBorder : .white.opacity(0.22), lineWidth: 1)
            )
            // A ring of the page colour lifts the inset off the tile underneath.
            .background {
                if !isBig {
                    RoundedRectangle(cornerRadius: radius + 3, style: .continuous)
                        .fill(NCColor.canvasBackground)
                        .padding(-3)
                }
            }
            .offset(x: isBig ? 0 : inset, y: isBig ? 0 : inset)
            .zIndex(isBig ? 0 : 1)
    }
}

private extension View {
    /// Clipped to a rounded tile with the printer well's hairline border.
    func wellTile(cornerRadius: CGFloat) -> some View {
        clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(NCColor.printerWellBorder, lineWidth: 1)
            )
    }
}

private struct CompactIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) {
            configuration.icon.font(.system(size: 10, weight: .semibold))
            configuration.title
        }
    }
}

#Preview {
    MonitorView(selectedTab: .constant(.monitor))
        .environment(AppStore(config: BambuddyConfig()))
        .preferredColorScheme(.dark)
}
