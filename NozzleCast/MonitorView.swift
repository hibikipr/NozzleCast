import os
import SwiftUI

struct MonitorView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.openScanner) private var openScanner
    @State private var showNotifications = false
    @State private var showWallMode = false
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
    @AppStorage(PrinterCardLayout.storageKey) private var cardLayout: PrinterCardLayout = .studio
    @AppStorage(NCAppearance.storageKey) private var appearance: NCAppearance = .system
    @Binding var selectedTab: RootTab
    /// Alert keys (see `Printer.attentionAlertKey`) the user closed on the attention banner,
    /// newline-separated. A new or different alert has a different key, so it shows again.
    @AppStorage("monitor.dismissedAttentionAlerts") private var dismissedAlertsRaw = ""

    private var dismissedAlertKeys: Set<String> {
        Set(dismissedAlertsRaw.split(separator: "\n").map(String.init))
    }

    private func dismissAttentionAlert(_ printer: Printer) {
        // Drop keys for alerts that are no longer active so the list can't grow without bound.
        let active = Set(store.printers.map(\.attentionAlertKey))
        var keys = dismissedAlertKeys.intersection(active)
        keys.insert(printer.attentionAlertKey)
        dismissedAlertsRaw = keys.sorted().joined(separator: "\n")
    }

    private struct ListSnapshot {
        var sortedPrinters: [Printer]
        var printingCount: Int
        var attentionCount: Int
        var urgentPrinter: Printer?
        var primaryHeroPrinterID: String?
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
            if printer.needsAttention || printer.state == .paused { attentionCount += 1 }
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

        let urgentPrinter = sortedPrinters.first { $0.needsAttention || $0.state == .paused }
        let primaryHeroPrinterID = sortedPrinters.first(where: { $0.state == .printing })?.id
            ?? sortedPrinters.first(where: { $0.state == .paused })?.id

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
            urgentPrinter: urgentPrinter,
            primaryHeroPrinterID: primaryHeroPrinterID,
            latestPrintByPrinterID: latestPrintByPrinterID
        )
    }

    /// Dominant filament or alert color used to gently tint the ambient backdrop behind Liquid Glass.
    private func ambientPrimaryTint(for snapshot: ListSnapshot) -> Color {
        if let urgent = snapshot.urgentPrinter {
            return urgent.state == .failed || urgent.alertLevel == .error ? NCColor.statusError : NCColor.statusWarning
        }
        if let heroID = snapshot.primaryHeroPrinterID,
           let hero = snapshot.sortedPrinters.first(where: { $0.id == heroID }),
           let activeTrayID = hero.activeTrayID,
           let tray = hero.allTrays.first(where: { $0.globalID() == activeTrayID }),
           let hex = store.spool(tray.spoolID)?.colorHex ?? tray.rawColorHex {
            return Color(hex: hex)
        }
        return NCColor.accent
    }

    /// The printer's most recent print from the precomputed map, for its idle card.
    private func lastPrint(for printerID: String, in latestPrintByPrinterID: [String: PrintRecord]) -> LastPrintSummary? {
        latestPrintByPrinterID[printerID].map {
            LastPrintSummary(name: $0.name, outcome: $0.outcome, verdict: $0.verdict, finishedAt: $0.finishedAt, record: $0)
        }
    }

    private var isConnecting: Bool { store.isLoadingPrinters }

    private let bentoColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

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
                        .navigationSplitViewColumnWidth(min: 380, ideal: 410, max: 460)
                } detail: {
                    if let selectedPrinterID {
                        PrinterDetailView(printerID: selectedPrinterID, hidesTabBar: false, onBack: {
                            columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
                        }, backIcon: "sidebar.left")
                        .id(selectedPrinterID)
                    } else {
                        GeometryReader { proxy in
                            if columnVisibility == .all && proxy.size.width < proxy.size.height {
                                Color.clear
                            } else {
                                ContentUnavailableView(String(localized: "Select a Printer"), systemImage: "printer.fill")
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(AmbientCanvasBackdrop())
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
            .preferredColorScheme(appearance.colorScheme)
        }
        .fullScreenCover(isPresented: $showWallMode) {
            WallModeView()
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
            openPrinter(id)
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
            if store.isLive {
                Task { await store.refresh() }
            } else if case .failed = store.connectionStatus {
                Task { await store.testConnectionAndRefresh() }
            }
        }
    }

    private func openPrinter(_ id: String) {
        if horizontalSizeClass == .compact {
            path = [id]
        } else {
            selectedPrinterID = id
        }
    }

    /// Shared between compact push stack and regular split view.
    private func printerList(_ snapshot: ListSnapshot) -> some View {
        let isMonitorLive = (selectedTab == .monitor) && !showNotifications && (horizontalSizeClass == .regular || path.isEmpty)
        return ZStack(alignment: .bottomTrailing) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    header(snapshot)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 2)

                    if store.showsDemoDataBanner {
                        DemoDataBanner(connectionStatus: store.connectionStatus) { selectedTab = .settings }
                            .padding(.horizontal, 16)
                    } else if let message = store.serverUnreachableMessage {
                        ServerUnreachableBanner(message: message) { selectedTab = .settings }
                            .padding(.horizontal, 16)
                    }

                    if !isConnecting, let urgent = snapshot.sortedPrinters.first(where: {
                        ($0.needsAttention || $0.state == .paused) && !dismissedAlertKeys.contains($0.attentionAlertKey)
                    }) {
                        AttentionPriorityBanner(
                            printer: urgent,
                            onInspect: { openPrinter(urgent.id) },
                            onDismiss: { withAnimation { dismissAttentionAlert(urgent) } },
                            onResume: urgent.state == .paused && urgent.canPauseOrResume
                                ? { store.togglePause(urgent.id) }
                                : nil
                        )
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
                    } else if cardLayout == .bento {
                        LazyVGrid(columns: bentoColumns, spacing: 12) {
                            ForEach(snapshot.sortedPrinters) { printer in
                                bentoTileWrapper(
                                    printer,
                                    lastPrint: lastPrint(for: printer.id, in: snapshot.latestPrintByPrinterID),
                                    isMonitorLive: isMonitorLive
                                )
                            }
                        }
                        .padding(.horizontal, 16)
                    } else {
                        ForEach(snapshot.sortedPrinters) { printer in
                            let isHero = printer.id == snapshot.primaryHeroPrinterID
                            studioRowWrapper(
                                printer,
                                isHero: isHero,
                                lastPrint: lastPrint(for: printer.id, in: snapshot.latestPrintByPrinterID),
                                isMonitorLive: isMonitorLive
                            )
                            .padding(.horizontal, 16)
                        }
                    }
                }
                .padding(.bottom, 108)
            }
            .background(
                AmbientCanvasBackdrop(
                    primaryTint: ambientPrimaryTint(for: snapshot),
                    secondaryTint: NCColor.statusPrinting
                )
            )
            .navigationBarHidden(true)
            .refreshable { await store.testConnectionAndRefresh() }

            ScanOrbButton { openScanner() }
                .padding(.trailing, 20)
                .padding(.bottom, 16)
        }
    }

    private func header(_ snapshot: ListSnapshot) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("NozzleCast")
                    .ncFont(size: 34, weight: .bold, relativeTo: .largeTitle)
                    .foregroundStyle(NCColor.textPrimary)

                if isConnecting {
                    Text("Connecting to server…")
                        .ncFont(size: 14, relativeTo: .subheadline)
                        .foregroundStyle(NCColor.textSecondary)
                } else {
                    FlowLayout(spacing: 6, rowSpacing: 6) {
                        if snapshot.printingCount > 0 {
                            headerPill(
                                text: String(localized: "\(snapshot.printingCount) Printing", comment: "Monitor header pill when printers are printing"),
                                tint: NCColor.statusPrinting
                            )
                        }
                        if snapshot.attentionCount > 0 {
                            headerPill(
                                text: String(localized: "\(snapshot.attentionCount) Attention", comment: "Monitor header pill when printers need attention"),
                                tint: NCColor.statusWarning
                            )
                        }
                        if snapshot.printingCount == 0 && snapshot.attentionCount == 0 {
                            Text("^[\(snapshot.sortedPrinters.count) printer](inflect: true)")
                                .ncFont(size: 14, relativeTo: .subheadline)
                                .foregroundStyle(NCColor.textSecondary)
                        } else {
                            Text("^[\(snapshot.sortedPrinters.count) printer](inflect: true)")
                                .ncFont(size: 13, weight: .medium, relativeTo: .footnote)
                                .foregroundStyle(NCColor.textTertiary)
                        }
                    }
                }
            }

            Spacer(minLength: 8)

            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 8) {
                    Button {
                        withAnimation(.snappy(duration: 0.25)) {
                            cardLayout = cardLayout == .studio ? .bento : .studio
                        }
                    } label: {
                        Image(systemName: cardLayout == .studio ? "square.grid.2x2" : "rectangle.grid.1x2")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(NCColor.textPrimary)
                            .frame(width: 38, height: 38)
                            .glassEffect(.regular.interactive(), in: .circle)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        cardLayout == .studio
                            ? Text("Switch to Bento Command grid", comment: "Accessibility label for Monitor layout toggle")
                            : Text("Switch to Studio Lens cards", comment: "Accessibility label for Monitor layout toggle")
                    )

                    Button {
                        showWallMode = true
                    } label: {
                        Image(systemName: "rectangle.on.rectangle.angled")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(NCColor.textPrimary)
                            .frame(width: 38, height: 38)
                            .glassEffect(.regular.interactive(), in: .circle)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Wall Mode", comment: "Accessibility label for Wall Mode kiosk button"))

                    Button {
                        showNotifications = true
                    } label: {
                        Image(systemName: unreadCount > 0 ? "bell.fill" : "bell")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(unreadCount > 0 ? NCColor.accent : NCColor.textPrimary)
                            .frame(width: 38, height: 38)
                            .glassEffect(.regular.interactive(), in: .circle)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        unreadCount > 0
                            ? Text("Notifications, ^[\(unreadCount) unread](inflect: true)", comment: "Accessibility label for the Monitor header's notifications button when unread alerts exist")
                            : Text("Notifications", comment: "Accessibility label for the Monitor header's notifications button")
                    )
                }
            }
            .overlay(alignment: .topTrailing) {
                if unreadCount > 0 {
                    Circle()
                        .fill(NCColor.statusError)
                        .frame(width: 8, height: 8)
                        .offset(x: -4, y: 4)
                        .allowsHitTesting(false)
                }
            }
            .padding(.top, 4)
        }
    }

    private func headerPill(text: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(text)
                .ncFont(size: 12, weight: .semibold, relativeTo: .caption)
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(tint.opacity(0.14)))
        .lineLimit(1)
        .fixedSize()
    }

    @ViewBuilder
    private func studioRowWrapper(_ printer: Printer, isHero: Bool, lastPrint: LastPrintSummary?, isMonitorLive: Bool) -> some View {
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
            lightOn: printer.lightOn,
            lacksDeveloperMode: printer.lacksDeveloperMode,
            canPauseOrResume: printer.canPauseOrResume,
            queuePreheat: printer.queuePreheat,
            awaitingPlateClear: printer.awaitingPlateClear,
            lastPrint: lastPrint,
            allTrays: printer.allTrays,
            imageAssetName: printer.imageAssetName,
            isStudioHero: isHero,
            isCameraPaused: !isMonitorLive,
            isActive: isMonitorLive,
            onSelect: { openPrinter(printer.id) }
        )
        card
            .contextMenu { printerContextMenu(printer) }
    }

    @ViewBuilder
    private func bentoTileWrapper(_ printer: Printer, lastPrint: LastPrintSummary?, isMonitorLive: Bool) -> some View {
        let tile = BentoPrinterTile(
            id: printer.id,
            name: printer.name,
            state: printer.state,
            jobFileName: printer.jobFileName,
            progress: printer.progress,
            etaDescription: printer.etaDescription,
            alertCount: printer.hmsErrors.count,
            alertLevel: printer.alertLevel,
            nozzleTemp: printer.nozzle.current,
            bedTemp: printer.bed.current,
            awaitingPlateClear: printer.awaitingPlateClear,
            lastPrint: lastPrint,
            allTrays: printer.allTrays,
            imageAssetName: printer.imageAssetName,
            isCameraPaused: !isMonitorLive,
            isActive: isMonitorLive
        )
        wrapNavigation(printer: printer) { tile }
            .contextMenu { printerContextMenu(printer) }
    }

    @ViewBuilder
    private func wrapNavigation<Content: View>(printer: Printer, @ViewBuilder content: () -> Content) -> some View {
        if horizontalSizeClass == .compact {
            NavigationLink(value: printer.id) { content() }
                .buttonStyle(.plain)
        } else {
            Button { selectedPrinterID = printer.id } label: { content() }
                .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func printerContextMenu(_ printer: Printer) -> some View {
        if printer.state != .offline {
            Button {
                store.toggleLight(printer.id)
            } label: {
                Label(
                    printer.lightOn
                        ? String(localized: "Turn Light Off", comment: "Printer context menu")
                        : String(localized: "Turn Light On", comment: "Printer context menu"),
                    systemImage: printer.lightOn ? "lightbulb.slash" : "lightbulb.fill"
                )
            }
        }
        if (printer.state == .printing || printer.state == .paused) && printer.canPauseOrResume {
            Button {
                store.togglePause(printer.id)
            } label: {
                Label(
                    printer.state == .printing
                        ? String(localized: "Pause Print", comment: "Printer context menu")
                        : String(localized: "Resume Print", comment: "Printer context menu"),
                    systemImage: printer.state == .printing ? "pause.fill" : "play.fill"
                )
            }
        }
        if printer.awaitingPlateClear {
            Button {
                store.clearPlate(printer.id)
            } label: {
                Label("Mark Plate Cleared", systemImage: "checkmark.square")
            }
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

/// Top priority Liquid Glass banner surfacing the first paused or faulted printer with a direct action.
private struct AttentionPriorityBanner: View {
    var printer: Printer
    var onInspect: () -> Void
    var onDismiss: () -> Void
    var onResume: (() -> Void)?

    private var isError: Bool {
        printer.state == .failed || printer.alertLevel == .error
    }

    private var tint: Color { isError ? NCColor.statusError : NCColor.statusWarning }

    private var subtitle: String {
        if let firstError = printer.hmsErrors.first?.readableDescription, !firstError.isEmpty {
            return firstError
        }
        if printer.state == .paused {
            let job = printer.jobFileName?.humanizedJobTitle ?? String(localized: "Print", comment: "Generic print fallback")
            if let pct = printer.progress {
                return String(localized: "\(job) paused at \(Int((pct * 100).rounded()))%", comment: "Attention banner subtitle for paused print")
            }
            return String(localized: "\(job) is paused", comment: "Attention banner subtitle for paused print without progress")
        }
        if printer.state == .failed {
            return String(localized: "Last print failed — tap to inspect", comment: "Attention banner subtitle for failed print")
        }
        return String(AttributedString(localized: "^[\(printer.hmsErrors.count) alert](inflect: true) active", comment: "Attention banner subtitle for active HMS warnings").inflected().characters)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isError ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint)

            Button(action: onInspect) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(printer.name) · \(printer.state.label)")
                        .ncFont(size: 14, weight: .bold, relativeTo: .subheadline)
                        .foregroundStyle(NCColor.textPrimary)
                        .lineLimit(1)
                    Text(subtitle)
                        .ncFont(size: 12.5, relativeTo: .caption)
                        .foregroundStyle(NCColor.textSecondary)
                        .lineLimit(1)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let onResume {
                Button(action: onResume) {
                    Text("Resume", comment: "Attention banner action to resume paused print")
                        .ncFont(size: 12.5, weight: .semibold, relativeTo: .caption)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(tint))
                }
                .buttonStyle(.plain)
            } else {
                Button(action: onInspect) {
                    Text("Inspect", comment: "Attention banner action to open printer detail")
                        .ncFont(size: 12.5, weight: .semibold, relativeTo: .caption)
                        .foregroundStyle(tint)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(tint.opacity(0.16)))
                }
                .buttonStyle(.plain)
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(NCColor.textSecondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Dismiss", comment: "Attention banner close button accessibility label"))
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 12)
        .glassCard(cornerRadius: 22, tint: tint, interactive: true)
    }
}

/// The last finished print on a printer, as the idle card's one-line recap.
struct LastPrintSummary: Equatable {
    var name: String
    var outcome: PrintRecord.Outcome
    var verdict: PrintVerdict?
    var finishedAt: Date?
    var record: PrintRecord
}

/// Studio Lens card: camera-first Liquid Glass hero for the primary active print, and sleek
/// horizontal Liquid Glass cards with inline quick controls for the rest of the fleet.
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
    var stageDetail: String?
    var alertCount: Int
    var alertLevel: HMSError.Level?
    var nozzleTemp: Int?
    var bedTemp: Int?
    var chamberTemp: Int?
    var lightOn: Bool = false
    var lacksDeveloperMode: Bool = false
    var canPauseOrResume: Bool = true
    var queuePreheat: QueuePreheat?
    var awaitingPlateClear: Bool
    var lastPrint: LastPrintSummary?
    var allTrays: [AMSTray]
    var imageAssetName: String?
    var isStudioHero: Bool = false
    var isCameraPaused: Bool = false
    var isActive: Bool = true
    var onSelect: () -> Void = {}
    @Environment(AppStore.self) private var store
    @State private var isCameraLive = false

    private static let thumbnailSize: CGFloat = 76
    private static let heroHeight: CGFloat = 236

    private var hasJob: Bool { state == .printing || state == .paused }
    private var showsLiveFrame: Bool { state == .printing && isCameraLive }
    private var progressTint: Color { state == .paused ? NCColor.statusWarning : NCColor.accent }
    private var heating: QueuePreheat? { hasJob ? nil : queuePreheat }
    private var cardTint: Color? {
        if state == .failed || alertLevel == .error { return NCColor.statusError }
        if state == .paused || alertLevel == .warning { return NCColor.statusWarning }
        return nil
    }

    var body: some View {
        if isStudioHero && hasJob {
            studioHeroCard
        } else {
            compactGlassCard
        }
    }

    /// Full-bleed live chamber feed with top status/temp pills and a floating bottom Liquid Glass HUD.
    private var studioHeroCard: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                NCColor.printerWell
                if state == .printing {
                    LiveCameraView(
                        printerID: id,
                        pollInterval: 5,
                        maxPixelSize: 1000,
                        coverFallbackJobIdentity: jobFileName ?? id,
                        printerArtAssetName: imageAssetName,
                        isShowingLiveFrame: $isCameraLive,
                        isPaused: isCameraPaused
                    )
                } else {
                    PrinterCoverImage(
                        printerID: id,
                        jobIdentity: jobFileName ?? id,
                        maxPixelSize: 1000,
                        printerArtAssetName: imageAssetName
                    )
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.heroHeight)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture(perform: onSelect)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 6) {
                    if showsLiveFrame {
                        LiveBadge()
                    } else {
                        HStack(spacing: 5) {
                            StatusDot(state: state, size: 6)
                            Text(state.label.uppercased())
                                .ncFont(size: 9, weight: .bold, relativeTo: .caption2)
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.black.opacity(0.45)))
                        .glassEffect(.regular, in: .capsule)
                    }
                    if alertCount > 0, let alertLevel {
                        InfoPill(icon: HMSError.Level.pillSymbol, text: "\(alertCount)", tint: alertLevel.color)
                    }
                }
                .padding(12)
            }
            .overlay(alignment: .topTrailing) {
                if let nozzleTemp, let bedTemp {
                    HStack(spacing: 6) {
                        Label("\(nozzleTemp)°", systemImage: "flame.fill")
                        Label("\(bedTemp)°", systemImage: "square.3.layers.3d.bottom.filled")
                    }
                    .labelStyle(CompactIconLabelStyle())
                    .ncFont(size: 11.5, weight: .semibold, relativeTo: .caption2)
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.black.opacity(0.45)))
                    .glassEffect(.regular, in: .capsule)
                    .padding(12)
                }
            }

            // Floating Liquid Glass HUD inside bottom edge of camera card
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                            .ncFont(size: 16, weight: .bold, relativeTo: .headline)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if let job = jobFileName {
                            Text(job.humanizedJobTitle)
                                .ncFont(size: 12.5, weight: .medium, relativeTo: .caption)
                                .foregroundStyle(Color.white.opacity(0.78))
                                .lineLimit(1)
                        }
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onSelect)

                    GlassEffectContainer(spacing: 8) {
                        HStack(spacing: 8) {
                            GlassIconButton(
                                systemName: "lightbulb.fill",
                                size: 34,
                                tint: lightOn ? NCColor.accent : nil
                            ) {
                                store.toggleLight(id)
                            }
                            .accessibilityLabel(Text("Toggle chamber light", comment: "Hero card quick light button"))

                            if canPauseOrResume {
                                GlassIconButton(
                                    systemName: state == .printing ? "pause.fill" : "play.fill",
                                    size: 34,
                                    tint: state == .paused ? NCColor.statusWarning : nil
                                ) {
                                    store.togglePause(id)
                                }
                                .accessibilityLabel(
                                    state == .printing
                                        ? Text("Pause print", comment: "Hero card quick pause button")
                                        : Text("Resume print", comment: "Hero card quick resume button")
                                )
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    ProgressBar(progress: progress ?? 0, height: 5, tint: progressTint)

                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            Text(progress ?? 0, format: .percent.precision(.fractionLength(0)))
                                .fontWeight(.semibold)
                                .foregroundStyle(.white)
                            if let currentLayer, let totalLayers, totalLayers > 0 {
                                Text("· \(currentLayer)/\(totalLayers)")
                                    .foregroundStyle(Color.white.opacity(0.72))
                            }
                        }
                        .lineLimit(1)
                        Spacer(minLength: 4)
                        if let etaDescription {
                            HStack(spacing: 4) {
                                Text(etaDescription)
                                if let estimatedFinish {
                                    Text("· \(estimatedFinish.formatted(date: .omitted, time: .shortened))")
                                }
                            }
                            .foregroundStyle(Color.white.opacity(0.84))
                            .fixedSize()
                        }
                    }
                    .ncFont(size: 12, weight: .medium, relativeTo: .caption)
                    .monospacedDigit()
                }
                .contentShape(Rectangle())
                .onTapGesture(perform: onSelect)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.black.opacity(0.46))
            )
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
                    .allowsHitTesting(false)
            )
            .padding(10)
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(NCColor.cardBorder, lineWidth: 0.9)
                .allowsHitTesting(false)
        )
        .shadow(color: Color.black.opacity(0.32), radius: 20, y: 10)
    }

    private var compactGlassCard: some View {
        HStack(alignment: .top, spacing: 14) {
            thumbnail
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(name)
                        .ncFont(size: 16, weight: .semibold, relativeTo: .headline)
                        .foregroundStyle(NCColor.textPrimary)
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
                        Text(job.humanizedJobTitle)
                            .ncFont(size: 12.5, relativeTo: .caption)
                            .foregroundStyle(NCColor.textSecondary)
                            .lineLimit(1)
                    }
                    ProgressBar(progress: progress ?? 0, tint: progressTint)
                        .padding(.top, 2)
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
                                else { Circle().fill(NCColor.surfaceSubtle) }
                            }
                            .frame(width: 12, height: 12)
                            .overlay(Circle().strokeBorder(NCColor.cardBorder.opacity(0.5), lineWidth: 0.5))
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(NCColor.textTertiary)
                .frame(height: Self.thumbnailSize)
        }
        .padding(14)
        .glassCard(cornerRadius: 22, tint: cardTint, interactive: true)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture(perform: onSelect)
    }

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

    private func preheatDetail(_ preheat: QueuePreheat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let job = preheat.jobName {
                Text(job.humanizedJobTitle)
                    .ncFont(size: 12.5, relativeTo: .caption)
                    .foregroundStyle(NCColor.textSecondary)
                    .lineLimit(1)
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

    private var progressFooter: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Text(progress ?? 0, format: .percent.precision(.fractionLength(0)))
                if let currentLayer, let totalLayers, totalLayers > 0 {
                    Text("· \(currentLayer)/\(totalLayers)", comment: "Print progress in layers on a printer card, e.g. '· 140/226'")
                        .accessibilityLabel(Text("layer \(currentLayer) of \(totalLayers)", comment: "Accessibility label for the layer count on a printer card"))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.85)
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
                .minimumScaleFactor(0.82)
            }
        }
        .ncFont(size: 12, weight: .medium, relativeTo: .caption)
        .monospacedDigit()
        .foregroundStyle(NCColor.textTertiary)
    }

    @ViewBuilder
    private var idleDetail: some View {
        HStack(spacing: 8) {
            Label(
                awaitingPlateClear
                    ? String(localized: "Plate not clear", comment: "Printer card: parts still on the build plate")
                    : String(localized: "Plate clear", comment: "Printer card: build plate is empty"),
                systemImage: awaitingPlateClear ? "square.dashed" : "checkmark.square"
            )
            .ncFont(size: 12.5, weight: .medium, relativeTo: .caption)
            .foregroundStyle(awaitingPlateClear ? NCColor.statusWarning : NCColor.textSecondary)
            .labelStyle(.titleAndIcon)

            if awaitingPlateClear {
                Button {
                    store.clearPlate(id)
                } label: {
                    Text("Clear", comment: "Quick button to mark build plate cleared on a printer card")
                        .ncFont(size: 11.5, weight: .semibold, relativeTo: .caption2)
                        .foregroundStyle(NCColor.statusWarning)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(NCColor.statusWarning.opacity(0.16)))
                }
                .buttonStyle(.plain)
            }
        }

        if let lastPrint {
            HStack(spacing: 4) {
                Text("Last: \(lastPrint.name.humanizedJobTitle)", comment: "Printer card: the printer's most recent print")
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
        .fixedSize()
        .ncFont(size: 11.5, weight: .medium, relativeTo: .caption2)
        .monospacedDigit()
        .foregroundStyle(NCColor.textTertiary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Nozzle \(nozzle) degrees, bed \(bed) degrees", comment: "Accessibility label for a printer card's temperatures"))
    }

    private var printerBackdrop: Color { PrinterArtBackdrop.color(for: imageAssetName) }

    @ViewBuilder
    private var thumbnail: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(printerBackdrop)
            if state == .printing {
                LiveCameraView(
                    printerID: id,
                    pollInterval: 5,
                    maxPixelSize: Self.thumbnailSize * 3,
                    coverFallbackJobIdentity: jobFileName ?? id,
                    printerArtAssetName: imageAssetName,
                    isShowingLiveFrame: $isCameraLive,
                    isPaused: isCameraPaused
                )
                .font(.system(size: 22))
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
                LiveBadge(dotSize: 4.5, fontSize: 7.5, horizontalPadding: 5, verticalPadding: 2.5)
                    .padding(5)
            }
        }
    }
}

/// Concept B Bento Command tile: 2-column modular Liquid Glass tile with a crisp circular progress
/// ring, humanized job title, and zero text truncation for multi-printer farms.
private struct BentoPrinterTile: View {
    var id: String
    var name: String
    var state: PrinterState
    var jobFileName: String?
    var progress: Double?
    var etaDescription: String?
    var alertCount: Int
    var alertLevel: HMSError.Level?
    var nozzleTemp: Int?
    var bedTemp: Int?
    var awaitingPlateClear: Bool
    var lastPrint: LastPrintSummary?
    var allTrays: [AMSTray]
    var imageAssetName: String?
    var isCameraPaused: Bool
    var isActive: Bool
    @Environment(AppStore.self) private var store
    @State private var isCameraLive = false

    private var hasJob: Bool { state == .printing || state == .paused }
    private var tileTint: Color? {
        if state == .failed || alertLevel == .error { return NCColor.statusError }
        if state == .paused || alertLevel == .warning { return NCColor.statusWarning }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                tileThumbnail
                Spacer(minLength: 6)
                if hasJob {
                    let pct = Int(((progress ?? 0) * 100).rounded())
                    RadialProgressRing(
                        progress: progress ?? 0,
                        tint: state == .paused ? NCColor.statusWarning : NCColor.accent,
                        size: 46,
                        lineWidth: 4.5,
                        label: "\(pct)%"
                    )
                } else {
                    statusChip
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                    .ncFont(size: 15, weight: .bold, relativeTo: .headline)
                    .foregroundStyle(NCColor.textPrimary)
                    .lineLimit(1)
                if hasJob, let job = jobFileName {
                    Text(job.humanizedJobTitle)
                        .ncFont(size: 12, relativeTo: .caption)
                        .foregroundStyle(NCColor.textSecondary)
                        .lineLimit(1)
                } else if state == .offline {
                    Text("Offline")
                        .ncFont(size: 12, relativeTo: .caption)
                        .foregroundStyle(NCColor.textTertiary)
                        .lineLimit(1)
                } else {
                    Text(
                        awaitingPlateClear
                            ? String(localized: "Plate not clear", comment: "Bento tile plate status")
                            : (lastPrint?.name.humanizedJobTitle ?? String(localized: "Plate clear", comment: "Bento tile plate status"))
                    )
                    .ncFont(size: 12, relativeTo: .caption)
                    .foregroundStyle(awaitingPlateClear ? NCColor.statusWarning : NCColor.textSecondary)
                    .lineLimit(1)
                }
            }

            Divider()
                .overlay(NCColor.cardBorder.opacity(0.5))

            HStack(spacing: 6) {
                if hasJob {
                    Text(state == .paused ? String(localized: "Paused", comment: "Printer status") : (etaDescription ?? "—"))
                        .ncFont(size: 11.5, weight: .medium, relativeTo: .caption2)
                        .foregroundStyle(state == .paused ? NCColor.statusWarning : NCColor.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if let nozzleTemp {
                        Text("\(nozzleTemp)°")
                            .ncFont(size: 11.5, weight: .semibold, relativeTo: .caption2)
                            .monospacedDigit()
                            .foregroundStyle(NCColor.textPrimary)
                    }
                } else if !allTrays.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(allTrays.prefix(4)) { tray in
                            let spool = store.spool(tray.spoolID)
                            Group {
                                if let spool { spool.swatch.clipShape(Circle()) }
                                else { Circle().fill(NCColor.surfaceSubtle) }
                            }
                            .frame(width: 11, height: 11)
                        }
                        if allTrays.count > 4 {
                            Text("+\(allTrays.count - 4)")
                                .ncFont(size: 10, weight: .semibold, relativeTo: .caption2)
                                .foregroundStyle(NCColor.textTertiary)
                        }
                    }
                    Spacer(minLength: 0)
                } else {
                    Text(state.label)
                        .ncFont(size: 11.5, weight: .medium, relativeTo: .caption2)
                        .foregroundStyle(NCColor.textTertiary)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 22, tint: tileTint, interactive: true)
    }

    private var statusChip: some View {
        let chipText: String
        let chipColor: Color
        if alertCount > 0, let alertLevel {
            chipText = "\(alertCount)!"
            chipColor = alertLevel.color
        } else if awaitingPlateClear {
            chipText = String(localized: "Plate", comment: "Bento tile short badge when plate needs clearing")
            chipColor = NCColor.statusWarning
        } else if state == .idle || state == .finished {
            chipText = String(localized: "Ready", comment: "Bento tile short badge when printer is idle and clear")
            chipColor = NCColor.statusPrinting
        } else {
            chipText = state.label
            chipColor = state.color
        }
        return Text(chipText)
            .ncFont(size: 11, weight: .semibold, relativeTo: .caption2)
            .foregroundStyle(chipColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(chipColor.opacity(0.15)))
    }

    private var tileThumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(PrinterArtBackdrop.color(for: imageAssetName))
            if state == .printing {
                LiveCameraView(
                    printerID: id,
                    pollInterval: 6,
                    maxPixelSize: 160,
                    coverFallbackJobIdentity: jobFileName ?? id,
                    printerArtAssetName: imageAssetName,
                    isShowingLiveFrame: $isCameraLive,
                    isPaused: isCameraPaused
                )
            } else if let imageAssetName {
                AnimatedPrinterImage(assetName: imageAssetName, state: state, isActive: isActive)
                    .padding(6)
            } else {
                PrinterThumbnailImage(assetName: nil)
                    .padding(6)
            }
        }
        .frame(width: 46, height: 46)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(NCColor.printerWellBorder, lineWidth: 0.75)
        )
        .overlay(alignment: .topLeading) {
            if state == .printing && isCameraLive {
                Circle()
                    .fill(NCColor.statusPrinting)
                    .frame(width: 7, height: 7)
                    .padding(4)
            }
        }
    }
}

private struct CompactIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2.5) {
            configuration.icon.font(.system(size: 10, weight: .semibold))
            configuration.title
        }
    }
}

#Preview {
    MonitorView(selectedTab: .constant(.monitor))
        .environment(AppStore(config: BambuddyConfig()))
}
