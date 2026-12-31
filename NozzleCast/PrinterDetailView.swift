import AppIntents
import SwiftUI

struct PrinterDetailView: View {
    var printerID: String
    /// `false` when shown as a `NavigationSplitView` detail column (regular-width iPad/open or
    /// partially-open Duo) — there the tab bar and printer list stay on screen alongside this
    /// view, so hiding the tab bar here would strand the user with no way to reach the other
    /// tabs. `true` (the default) matches every other call site, where this view is a genuine
    /// full-screen push.
    var hidesTabBar: Bool = true
    /// Overrides the video header's back button when this view isn't reached by a real
    /// navigation push — e.g. `MonitorView`'s `NavigationSplitView` detail column sets
    /// `selectedPrinterID` directly rather than pushing, so `@Environment(\.dismiss)` has
    /// nothing to dismiss and silently does nothing. `nil` (the default) matches every other
    /// call site, where this view is a genuine pushed destination and the default `dismiss()`
    /// behavior is correct.
    var onBack: (() -> Void)? = nil
    /// SF Symbol shown by the button that triggers `onBack`. Callers that repurpose `onBack` for
    /// something other than a literal "go back" — e.g. `MonitorView` toggles the list column's
    /// visibility instead of navigating anywhere — should pass an icon that matches what
    /// actually happens (`"sidebar.left"`) rather than the default back chevron.
    var backIcon: String = "chevron.left"
    @Environment(AppStore.self) private var store
    @State private var assignTray: AMSTray?
    @State private var showWarnings = false
    @State private var showCoverFullscreen = false
    @State private var isCameraLive = false
    @State private var showAIDetection = false
    @State private var showLiveStream = false
    @State private var showMaintenance = false
    @State private var showSkipObjects = false

    private var printer: Printer? { store.printer(printerID) }

    var body: some View {
        if let printer {
            PrinterDetailContent(
                printer: printer,
                hidesTabBar: hidesTabBar,
                onBack: onBack,
                backIcon: backIcon,
                isCameraLive: $isCameraLive,
                assignTray: $assignTray,
                showWarnings: $showWarnings,
                showAIDetection: $showAIDetection,
                showMaintenance: $showMaintenance,
                showCoverFullscreen: $showCoverFullscreen,
                showLiveStream: $showLiveStream,
                showSkipObjects: $showSkipObjects
            )
            // Print history feeds the "How did it come out?" card, and a print that just finished
            // isn't in the history the app has yet. Attached here rather than to the card, which
            // renders nothing until that history exists — SwiftUI never runs a task on an empty
            // view, so the card could never load what it needs to appear. Only load on initial open
            // if history hasn't been loaded yet, or when the printer's state transitions, so
            // opening detail doesn't wipe extra paginated pages on the Prints tab.
            .task {
                if !store.hasLoadedPrints {
                    await store.loadPrints()
                }
            }
            .onChange(of: printer.state) { oldState, newState in
                guard oldState != newState else { return }
                Task { await store.loadPrints() }
            }
            .fullScreenCover(isPresented: $showLiveStream) {
                LiveCameraStreamView(printerID: printer.id, printerName: printer.name)
            }
            .sheet(item: $assignTray) { tray in
                AMSAssignSheet(printerID: printerID, amsIndex: tray.amsIndex, trayIndex: tray.trayIndex)
            }
            .sheet(isPresented: $showWarnings) {
                HMSWarningsSheet(printerName: printer.name, errors: printer.hmsErrors)
            }
            .fullScreenCover(isPresented: $showCoverFullscreen) {
                CoverImageViewer(printerID: printer.id, jobIdentity: printer.jobFileName ?? printer.id)
            }
            .sheet(isPresented: $showMaintenance) {
                MaintenanceSheet(printerID: printer.id)
            }
            .sheet(isPresented: $showAIDetection) {
                AIDetectionSheet(printerName: printer.name, isMonitoring: printer.aiMonitoringActive, lastError: printer.aiLastError)
            }
            .sheet(isPresented: $showSkipObjects) {
                SkipObjectsSheet(printerID: printer.id)
            }
            .onAppear {
                if store.pendingOpenLiveCameraPrinterID == printer.id {
                    showLiveStream = true
                    store.pendingOpenLiveCameraPrinterID = nil
                }
            }
            .onChange(of: store.pendingOpenLiveCameraPrinterID) { _, targetID in
                if targetID == printer.id {
                    showLiveStream = true
                    store.pendingOpenLiveCameraPrinterID = nil
                }
            }
            .userActivity("com.victormanuel.NozzleCast.viewPrinter", element: printer) { value, activity in
                activity.title = value.name
                activity.isEligibleForSearch = true
                activity.isEligibleForPrediction = true
                activity.userInfo = ["printerID": value.id]
                activity.appEntityIdentifier = EntityIdentifier(for: NozzleCastPrinterEntity.self, identifier: value.id)
            }
        } else {
            ContentUnavailableView(String(localized: "Printer not found"), systemImage: "printer.fill")
        }
    }
}

/// The whole screen still re-evaluates whenever the store's `printers` array changes at all
/// (since `printer` above is looked up by id from the whole collection), but each section below
/// is its own `View` type with narrow inputs, so a change to a *different* printer — or to a
/// field of *this* printer that a given section doesn't render — only reconstructs that
/// section's input values; it doesn't re-run the section's own body.
struct PrinterDetailContent: View {
    var printer: Printer
    var hidesTabBar: Bool
    var onBack: (() -> Void)?
    var backIcon: String = "chevron.left"
    @Binding var isCameraLive: Bool
    @Binding var assignTray: AMSTray?
    @Binding var showWarnings: Bool
    @Binding var showAIDetection: Bool
    @Binding var showMaintenance: Bool
    @Binding var showCoverFullscreen: Bool
    @Binding var showLiveStream: Bool
    @Binding var showSkipObjects: Bool
    @Environment(AppStore.self) private var store
    @State private var topSafeAreaInset: CGFloat = 0
    @State private var isScrolledPastHeader = false

    var body: some View {
        Group {
            // `ArrangementView`'s `.split` style engages based on aspect ratio alone (it splits
            // vertically whenever the available space is taller than wide) — not on whether a
            // hinge is actually present. Almost every phone screen in portrait is taller than
            // wide, so gating on that alone would pin the video into its own fixed top pane on
            // every pose, not just a genuinely half-open Duo laid flat. Checking for an active
            // `.division` reserved region — the region the hinge itself carves out — is what
            // actually distinguishes "hinge splitting the screen right now" from "just a tall
            // window", and is the only case where we want the video pinned above a separately
            // scrolling controls pane instead of everything scrolling together as one column.
            if #available(iOS 27.1, *) {
                GeometryReader { proxy in
                    if proxy.reservedRegions(kind: .division).isEmpty {
                        plainScrollingContent
                    } else {
                        ArrangementView {
                            PrinterVideoHeader(printerID: printer.id, state: printer.state, jobFileName: printer.jobFileName, printerArtAssetName: printer.imageAssetName, isCameraLive: $isCameraLive, showLiveStream: $showLiveStream, showSkipObjects: $showSkipObjects, onBack: onBack, backIcon: backIcon, fillsAvailableHeight: true)
                        } secondary: {
                            ScrollView {
                                controlsAndInfo
                            }
                        }
                        .arrangementViewStyle(.split.axes(.vertical))
                    }
                }
            } else {
                plainScrollingContent
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { inset in
            if abs(inset - topSafeAreaInset) > 0.5 {
                topSafeAreaInset = inset
            }
        }
        .background(
            AmbientCanvasBackdrop(
                primaryTint: ambientPrimaryTint,
                secondaryTint: printer.state.color
            )
        )
        .navigationBarHidden(true)
        .toolbar(hidesTabBar ? .hidden : .visible, for: .tabBar)
    }

    private var ambientPrimaryTint: Color {
        if printer.needsAttention {
            return printer.alertLevel == .error || printer.state == .failed ? NCColor.statusError : NCColor.statusWarning
        }
        if let activeTrayID = printer.activeTrayID,
           let tray = printer.allTrays.first(where: { $0.globalID() == activeTrayID }),
           let hex = store.spool(tray.spoolID)?.colorHex ?? tray.rawColorHex {
            return Color(hex: hex)
        }
        return NCColor.accent
    }

    private var plainScrollingContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PrinterVideoHeader(printerID: printer.id, state: printer.state, jobFileName: printer.jobFileName, printerArtAssetName: printer.imageAssetName, isCameraLive: $isCameraLive, showLiveStream: $showLiveStream, showSkipObjects: $showSkipObjects, onBack: onBack, backIcon: backIcon, topSafeAreaInset: topSafeAreaInset)
                controlsAndInfo
            }
        }
        .ignoresSafeArea(edges: .top)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 140 } action: { _, scrolled in
            if scrolled != isScrolledPastHeader {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isScrolledPastHeader = scrolled
                }
            }
        }
        .overlay(alignment: .top) {
            if isScrolledPastHeader {
                LinearGradient(
                    colors: [NCColor.canvasBackground, NCColor.canvasBackground.opacity(0.84), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: max(topSafeAreaInset, 16) + 18)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private var controlsAndInfo: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(printer.name)
                            .ncFont(size: 26, weight: .bold, relativeTo: .title)
                            .foregroundStyle(NCColor.textPrimary)
                        Spacer(minLength: 8)
                        // Feedback for the "Refresh Status" menu item, which otherwise changed
                        // nothing visible when the data was already current. Trailing, so it
                        // doesn't shift anything when it comes and goes.
                        if store.isUserRefreshing {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small).tint(NCColor.accentLight)
                                Text("Refreshing…", comment: "Shown next to the printer name while a user-requested refresh runs")
                                    .ncFont(size: 12, relativeTo: .caption)
                                    .foregroundStyle(NCColor.textTertiary)
                            }
                        }
                    }
                PrinterStatusLine(model: printer.model, state: printer.state, stageDetail: printer.stageDetail, queuePreheat: printer.queuePreheat)
                }
                .padding(.horizontal, 16)

                PrinterInfoPillRow(
                    model: printer.model,
                    wifiSignalDBm: printer.wifiSignalDBm,
                    hmsErrorCount: printer.hmsErrors.count,
                    hmsWorstLevel: printer.alertLevel,
                    aiDetectionEnabled: printer.aiDetectionEnabled,
                    aiMonitoringActive: printer.aiMonitoringActive,
                    firmwareVersion: printer.firmwareVersion,
                    totalPrintHours: printer.totalPrintHours,
                    maintenanceOK: printer.maintenanceOK,
                    doorOpen: printer.doorOpen,
                    showWarnings: $showWarnings,
                    showAIDetection: $showAIDetection,
                    showMaintenance: $showMaintenance
                )
                .padding(.horizontal, 16)

                // Ordered by what matters in each state: while printing, the job, its controls
                // and the temperatures; otherwise the last print and the AMS — what's loaded for
                // the next job — ahead of temperatures that are just sitting at room temperature.
                if isRunningJob {
                    if let job = printer.jobFileName {
                        PrinterJobCard(
                            printerID: printer.id,
                            job: job,
                            isPaused: printer.state == .paused,
                            progress: printer.progress,
                            etaDescription: printer.etaDescription,
                            estimatedFinish: printer.estimatedFinish,
                            currentLayer: printer.currentLayer,
                            totalLayers: printer.totalLayers,
                            printerArtAssetName: printer.imageAssetName,
                            showCoverFullscreen: $showCoverFullscreen
                        )
                        .padding(.horizontal, 16)
                    }
                    controls
                    speedAndSkipControls
                    temperatures
                    ams
                    fans
                } else {
                    if printer.state != .offline {
                        PrinterLastPrintCard(printerID: printer.id, awaitingPlateClear: printer.awaitingPlateClear, printerArtAssetName: printer.imageAssetName, showCoverFullscreen: $showCoverFullscreen)
                            .padding(.horizontal, 16)
                    }
                    controls
                    ams
                    temperatures
                    fans
                }

                if !printer.toolSlots.isEmpty {
                    PrinterToolSlotsSection(toolSlots: printer.toolSlots)
                        .padding(.horizontal, 16)
                }

                if !printer.nozzleRack.isEmpty {
                    PrinterNozzleRackSection(nozzleRack: printer.nozzleRack)
                        .padding(.horizontal, 16)
                }

                if let smartPlug = printer.smartPlug {
                    PrinterPowerSection(printerID: printer.id, smartPlug: smartPlug)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 32)
                } else {
                    Color.clear.frame(height: 12)
                }
            }
        }

    private var isRunningJob: Bool { printer.state == .printing || printer.state == .paused }

    private var speedAndSkipControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            PrintSpeedControlRow(
                printerID: printer.id,
                current: printer.speedLevel,
                lacksDeveloperMode: printer.lacksDeveloperMode
            )
            if (printer.printableObjectsCount ?? 0) > 1 || printer.allowSkipParts == true {
                Button {
                    showSkipObjects = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.grid.2x2")
                        Text(
                            (printer.printableObjectsCount ?? 0) > 0
                                ? String(localized: "Skip Objects (\(printer.printableObjectsCount ?? 0))", comment: "Button to open interactive skip objects sheet")
                                : String(localized: "Skip Objects", comment: "Button to open interactive skip objects sheet")
                        )
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(NCColor.textTertiary)
                    }
                    .ncFont(size: 13.5, weight: .semibold, relativeTo: .subheadline)
                    .foregroundStyle(NCColor.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .glassCard(cornerRadius: 14)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
    }

    private var controls: some View {
        PrinterControlsRow(
            printerID: printer.id,
            state: printer.state,
            lightOn: printer.lightOn,
            lacksDeveloperMode: printer.lacksDeveloperMode,
            canPauseOrResume: printer.canPauseOrResume,
            canStop: printer.canStop,
            showLiveStream: $showLiveStream
        )
            .padding(.horizontal, 16)
    }

    private var temperatures: some View {
        PrinterTemperaturesSection(nozzle: printer.nozzle, rightNozzle: printer.rightNozzle, bed: printer.bed, chamber: printer.chamber)
            .padding(.horizontal, 16)
    }

    /// Hidden while nothing is printing and every fan is off: three 0% readings say nothing.
    @ViewBuilder
    private var fans: some View {
        let speeds = printer.fanSpeeds
        let anySpinning = [speeds.partCooling, speeds.auxiliary, speeds.chamber].contains { ($0 ?? 0) > 0 }
        if isRunningJob || anySpinning {
            PrinterFansSection(fanSpeeds: speeds)
                .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private var ams: some View {
        if !printer.amsUnits.isEmpty {
            PrinterAMSSection(printerID: printer.id, amsUnits: printer.amsUnits, isDualNozzle: printer.isDualNozzle, activeTrayID: printer.activeTrayID, assignTray: $assignTray)
                .padding(.horizontal, 16)
        }
        if !printer.externalTrays.isEmpty {
            PrinterExternalSection(externalTrays: printer.externalTrays, activeTrayID: printer.activeTrayID)
                .padding(.horizontal, 16)
        }
    }
}

/// "H2C · ● Printing · Heatbed preheating" — the model, then the state in its own color, as on
/// the Monitor card.
struct PrinterStatusLine: View {
    var model: String
    var state: PrinterState
    var stageDetail: String?
    /// A queue job heating the printer before it is sent; shown instead of Finished or Idle.
    var queuePreheat: QueuePreheat?

    var body: some View {
        HStack(spacing: 6) {
            Text("\(model) ·", comment: "Printer model, before its status")
                .foregroundStyle(NCColor.textSecondary)
            if let queuePreheat, state != .printing, state != .paused {
                StatusDot(state: .printing)
                Text(queuePreheat.label)
                    .foregroundStyle(PrinterState.printing.color)
                    .lineLimit(1)
            } else {
                StatusDot(state: state)
                Text(stageDetail.map { "\(state.label) · \($0)" } ?? state.label)
                    .foregroundStyle(state == .idle || state == .offline ? NCColor.textSecondary : state.color)
                    .lineLimit(1)
            }
        }
        .ncFont(size: 15, relativeTo: .subheadline)
    }
}

/// Shared menu content for the header ellipsis button and the controls row's "More" menu.
/// Only needs the printer's id, not the whole `Printer`.
struct PrinterMoreMenuItems: View {
    var printerID: String
    @Binding var showLiveStream: Bool
    var showSkipObjects: Binding<Bool>? = nil
    @Environment(AppStore.self) private var store

    var body: some View {
        Button {
            Task { await store.refreshFromUser() }
        } label: {
            Label("Refresh Status", systemImage: "arrow.clockwise")
        }

        if let printer = store.printer(printerID),
           printer.state == .printing || printer.state == .paused,
           let showSkipObjects {
            Button {
                showSkipObjects.wrappedValue = true
            } label: {
                Label("Skip Objects…", systemImage: "forward.end")
            }
        }

        if store.isLive {
            if store.printer(printerID)?.lacksDeveloperMode != true {
                Button {
                    store.homeAxes(printerID)
                } label: {
                    Label("Home Axes", systemImage: "house")
                }
            }

            // In-app, rather than Bambuddy's /camera/<id> page in Safari: that page only gets a
            // stream token in a browser logged in to Bambuddy, so opened from here it loaded with
            // no video at all.
            Button {
                showLiveStream = true
            } label: {
                Label("Live Camera", systemImage: "video")
            }
        }
    }
}

struct PrinterVideoHeader: View {
    var printerID: String
    var state: PrinterState
    var jobFileName: String?
    /// The model's image, shown instead of a plain glyph while there's neither a frame nor a cover.
    var printerArtAssetName: String? = nil
    @Binding var isCameraLive: Bool
    @Binding var showLiveStream: Bool
    var showSkipObjects: Binding<Bool>? = nil
    /// Overrides the back button when this view isn't a real pushed destination (see
    /// `PrinterDetailView.onBack`). `nil` (the default) uses `dismiss()` as before.
    var onBack: (() -> Void)? = nil
    /// SF Symbol for the back button; see `PrinterDetailView.backIcon`.
    var backIcon: String = "chevron.left"
    /// `true` when used as an `ArrangementView` primary pane (a partially-open iPhone Duo laid
    /// flat, book/tabletop posture) — there the pane's height comes from the arrangement itself
    /// rather than a fixed card height, so the video should fill whatever space it's given
    /// instead of the fixed height used everywhere else this view appears.
    var fillsAvailableHeight: Bool = false
    var topSafeAreaInset: CGFloat = 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                LinearGradient(colors: [Color(hex: "#202532"), Color(hex: "#0D1017")], startPoint: .top, endPoint: .bottom)
                if state == .offline {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(.white.opacity(0.3))
                } else {
                    LiveCameraView(printerID: printerID, pollInterval: 3, showsErrorDetail: true, coverFallbackJobIdentity: jobFileName ?? printerID, printerArtAssetName: printerArtAssetName, isShowingLiveFrame: $isCameraLive, isPaused: showLiveStream)
                        .font(.system(size: 44))
                        .contentShape(Rectangle())
                        .onTapGesture { showLiveStream = true }
                }
            }

            // Smooth fade into the adaptive canvas so the video edge blends into Liquid Glass
            LinearGradient(
                colors: [.clear, NCColor.canvasBackground.opacity(0.65), NCColor.canvasBackground],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 54)
            .allowsHitTesting(false)
        }
        .frame(height: fillsAvailableHeight ? nil : 284)
        .frame(maxHeight: fillsAvailableHeight ? .infinity : nil)
        .overlay(alignment: .topLeading) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    GlassIconButton(systemName: backIcon) { onBack?() ?? dismiss() }
                        .accessibilityLabel(
                            backIcon == "sidebar.left"
                                ? Text("Toggle printer list", comment: "Accessibility label for the split-view sidebar button")
                                : Text("Back", comment: "Accessibility label for the back button")
                        )
                    Spacer()
                    if state != .offline {
                        GlassIconButton(systemName: "arrow.up.left.and.arrow.down.right") {
                            showLiveStream = true
                        }
                        .accessibilityLabel(Text("Full-screen live camera", comment: "Accessibility label for fullscreen camera expand button"))
                    }
                    Menu {
                        PrinterMoreMenuItems(printerID: printerID, showLiveStream: $showLiveStream, showSkipObjects: showSkipObjects)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(Circle().fill(Color.black.opacity(0.32)))
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .accessibilityLabel(Text("More", comment: "Accessibility label for printer actions menu"))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, fillsAvailableHeight ? 14 : (topSafeAreaInset > 0 ? topSafeAreaInset + 6 : 16))
        }
        .overlay(alignment: .bottomLeading) {
            Group {
                if state == .offline {
                    offlinePill
                } else if isCameraLive {
                    LiveBadge(dotSize: 6.5, fontSize: 9, horizontalPadding: 9, verticalPadding: 4.5)
                }
            }
            .padding(.leading, 16)
            .padding(.bottom, 16)
        }
        .clipped()
    }

    private var offlinePill: some View {
        Text("OFFLINE")
            .ncFont(size: 9, weight: .bold, relativeTo: .caption2)
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(Capsule().fill(Color.black.opacity(0.55)))
            .glassEffect(.regular, in: .capsule)
    }
}

struct PrinterInfoPillRow: View {
    var model: String
    var wifiSignalDBm: Int?
    var hmsErrorCount: Int
    /// The most severe active alert, which colors the alert pill — red for a fault that stopped
    /// the print, orange for one that paused it, blue when only notifications are active.
    var hmsWorstLevel: HMSError.Level?
    var aiDetectionEnabled: Bool
    var aiMonitoringActive: Bool
    var firmwareVersion: String?
    var totalPrintHours: Double?
    var maintenanceOK: Bool?
    var doorOpen: Bool
    @Binding var showWarnings: Bool
    @Binding var showAIDetection: Bool
    @Binding var showMaintenance: Bool
    @State private var showDiagnostics = false

    private var hasDoorSensor: Bool {
        let m = model.uppercased()
        return ["X1", "X2D", "P2S", "P3C", "H2", "H3C"].contains { m.contains($0) }
    }

    private var hasDiagnostics: Bool {
        wifiSignalDBm != nil || !(firmwareVersion ?? "").isEmpty || totalPrintHours != nil || (hasDoorSensor && !doorOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 7, rowSpacing: 7) {
                // Actionable alerts & live health badges come first
                if hmsErrorCount > 0 {
                    Button {
                        showWarnings = true
                    } label: {
                        InfoPill(icon: HMSError.Level.pillSymbol, text: String(AttributedString(localized: "^[\(hmsErrorCount) Warning](inflect: true)", comment: "Printer detail HMS warning badge").inflected().characters), tint: (hmsWorstLevel ?? .warning).color)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("^[\(hmsErrorCount) warning](inflect: true)", comment: "Accessibility label for the HMS warnings pill"))
                    .accessibilityHint(Text("Shows printer warnings", comment: "Accessibility hint on the HMS warnings pill"))
                }

                if hasDoorSensor && doorOpen {
                    InfoPill(
                        icon: "door.left.hand.open",
                        text: String(localized: "Door Open", comment: "Enclosed printer's chamber door status"),
                        tint: NCColor.statusWarning
                    )
                }

                if let ok = maintenanceOK {
                    Button {
                        showMaintenance = true
                    } label: {
                        InfoPill(
                            icon: "wrench.fill",
                            text: ok
                                ? String(localized: "Maintenance OK", comment: "Maintenance status: nothing due")
                                : String(localized: "Maintenance Due", comment: "Maintenance status: something needs attention"),
                            tint: ok ? NCColor.statusPrinting : NCColor.statusWarning
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Text("Shows maintenance tasks", comment: "Accessibility hint on the maintenance status pill"))
                }

                if aiDetectionEnabled {
                    Button {
                        showAIDetection = true
                    } label: {
                        InfoPill(
                            icon: "viewfinder",
                            text: aiMonitoringActive
                                ? String(localized: "AI Watching", comment: "AI failure detection status: actively watching a print")
                                : String(localized: "AI Idle", comment: "AI failure detection status: not currently watching a print"),
                            tint: aiMonitoringActive ? NCColor.statusPrinting : NCColor.textSecondary
                        )
                    }
                    .buttonStyle(.plain)
                }

                if hasDiagnostics {
                    Button {
                        withAnimation(.snappy(duration: 0.22)) { showDiagnostics.toggle() }
                    } label: {
                        InfoPill(
                            icon: showDiagnostics ? "chevron.up" : "info.circle",
                            text: String(localized: "Info", comment: "Disclosure pill revealing firmware, Wi-Fi, and print hours"),
                            tint: NCColor.textSecondary
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            if showDiagnostics && hasDiagnostics {
                FlowLayout(spacing: 7, rowSpacing: 7) {
                    if let dbm = wifiSignalDBm {
                        InfoPill(icon: "wifi", text: String(localized: "\(dbm)dBm", comment: "Wi-Fi signal strength in dBm, e.g. '-58dBm'"))
                    }
                    if let fw = firmwareVersion, !fw.isEmpty {
                        InfoPill(icon: "cpu", text: fw)
                    }
                    if let hours = totalPrintHours {
                        InfoPill(icon: "clock", text: String(localized: "\(Int(hours))h", comment: "Printer total print time in hours, e.g. '124h'"))
                    }
                    if hasDoorSensor && !doorOpen {
                        InfoPill(
                            icon: "door.left.hand.closed",
                            text: String(localized: "Door Closed", comment: "Enclosed printer's chamber door status")
                        )
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

struct PrinterJobCard: View {
    var printerID: String
    var job: String
    var isPaused: Bool
    var progress: Double?
    var etaDescription: String?
    var estimatedFinish: Date?
    var currentLayer: Int?
    var totalLayers: Int?
    var printerArtAssetName: String? = nil
    @Binding var showCoverFullscreen: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button {
                showCoverFullscreen = true
            } label: {
                PrinterCoverImage(printerID: printerID, jobIdentity: job, printerArtAssetName: printerArtAssetName)
                    .frame(width: 58, height: 58)
                    .background(NCColor.printerWell)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(NCColor.printerWellBorder, lineWidth: 0.75))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 7) {
                Text(job.humanizedJobTitle)
                    .ncFont(size: 15.5, weight: .bold, relativeTo: .subheadline)
                    .foregroundStyle(NCColor.textPrimary)
                    .lineLimit(1)
                ProgressBar(progress: progress ?? 0, height: 6, tint: isPaused ? NCColor.statusWarning : NCColor.accent)
                HStack(spacing: 8) {
                    ViewThatFits(in: .horizontal) {
                        progressSummary(layerWord: true)
                        progressSummary(layerWord: false)
                        Text(progress ?? 0, format: .percent.precision(.fractionLength(0)))
                    }
                    Spacer(minLength: 4)
                    HStack(spacing: 4) {
                        Text("\(etaDescription ?? "--") left", comment: "Remaining print time, e.g. '12m left'")
                        if let estimatedFinish {
                            Text("· \(estimatedFinish.formatted(date: .omitted, time: .shortened))", comment: "Clock time the print should finish")
                        }
                    }
                    .fixedSize()
                    .layoutPriority(1)
                }
                .ncFont(size: 12, weight: .medium, relativeTo: .caption)
                .monospacedDigit()
                .foregroundStyle(NCColor.textSecondary)
                .lineLimit(1)
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22, tint: isPaused ? NCColor.statusWarning : nil)
    }

    /// "38% · layer 246/750", or "38% · 246/750" without the word.
    private func progressSummary(layerWord: Bool) -> some View {
        HStack(spacing: 4) {
            Text(progress ?? 0, format: .percent.precision(.fractionLength(0)))
                .foregroundStyle(NCColor.textPrimary)
                .fontWeight(.semibold)
            if let currentLayer, let totalLayers, totalLayers > 0 {
                if layerWord {
                    Text("· layer \(currentLayer)/\(totalLayers)", comment: "Print progress in layers, e.g. '· layer 140/226'")
                } else {
                    Text("· \(currentLayer)/\(totalLayers)", comment: "Print progress in layers, short form, e.g. '· 140/226'")
                }
            }
        }
        .fixedSize()
    }
}

/// Everything about the printer's last print in one card, for whenever it isn't printing: the
/// plate render, the print's name and when it finished, whether the plate is clear for the next
/// job (with the way to say it is), and "How did it come out?" while that's still open.
struct PrinterLastPrintCard: View {
    var printerID: String
    var awaitingPlateClear: Bool
    var printerArtAssetName: String? = nil
    @Binding var showCoverFullscreen: Bool
    @Environment(AppStore.self) private var store
    @State private var askingAbout: String?

    private var lastPrint: PrintRecord? { store.printHistory.first { $0.printerID == printerID } }

    private var verdictRecord: PrintRecord? {
        guard let record = store.recentFinishedPrint(printerID: printerID) else { return nil }
        return record.verdict == nil || record.id == askingAbout ? record : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Button {
                    showCoverFullscreen = true
                } label: {
                    PrinterCoverImage(printerID: printerID, jobIdentity: lastPrint?.name ?? printerID, printerArtAssetName: printerArtAssetName, fallbackRecord: lastPrint)
                        .frame(width: 56, height: 56)
                        .background(NCColor.printerWell)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 3) {
                    if let lastPrint {
                        Group {
                            if let finishedAt = lastPrint.finishedAt {
                                Text("Last print · \(finishedAt.formatted(.relative(presentation: .named)))", comment: "Printer screen: when the last print finished")
                            } else {
                                Text("Last print", comment: "Printer screen: heading for the last print")
                            }
                        }
                        .ncFont(size: 12, relativeTo: .caption)
                        .foregroundStyle(NCColor.textTertiary)
                        HStack(spacing: 6) {
                            Text(lastPrint.name.humanizedJobTitle)
                                .ncFont(size: 15, weight: .semibold, relativeTo: .subheadline)
                                .foregroundStyle(NCColor.textPrimary)
                                .lineLimit(1)
                            if let badge = outcomeBadge(lastPrint) {
                                Text(badge.text)
                                    .ncFont(size: 11.5, weight: .semibold, relativeTo: .caption2)
                                    .foregroundStyle(badge.color)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(Capsule().fill(badge.color.opacity(0.14)))
                                    .fixedSize()
                            }
                        }
                    } else {
                        Text("No recent print", comment: "Printer screen: no print history for this printer")
                            .ncFont(size: 15, weight: .semibold, relativeTo: .subheadline)
                            .foregroundStyle(NCColor.textPrimary)
                    }
                    Label(
                        awaitingPlateClear
                            ? String(localized: "Plate not clear", comment: "Plate status: parts still on the build plate from the last print")
                            : String(localized: "Plate clear", comment: "Plate status: build plate is empty and ready"),
                        systemImage: awaitingPlateClear ? "square.dashed" : "checkmark.square"
                    )
                    .ncFont(size: 12.5, weight: .medium, relativeTo: .caption)
                    .foregroundStyle(awaitingPlateClear ? NCColor.statusWarning : NCColor.statusPrinting)
                }
                Spacer(minLength: 0)
            }

            if let verdictRecord {
                VerdictPicker(record: verdictRecord)
                    .onAppear { askingAbout = verdictRecord.id }
            }

            if awaitingPlateClear {
                Button {
                    store.clearPlate(printerID)
                } label: {
                    HStack {
                        Spacer()
                        Image(systemName: "checkmark.square")
                        Text("Mark plate as cleared")
                        Spacer()
                    }
                    .ncFont(size: 13, weight: .semibold, relativeTo: .footnote)
                    .foregroundStyle(NCColor.statusWarning)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(NCColor.statusWarning.opacity(0.15)))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassCard(cornerRadius: 22, tint: awaitingPlateClear ? NCColor.statusWarning : nil)
    }

    private func outcomeBadge(_ record: PrintRecord) -> (text: String, color: Color)? {
        switch record.outcome {
        case .failed: return (String(localized: "Failed", comment: "Print history status"), NCColor.statusError)
        case .cancelled: return (String(localized: "Cancelled", comment: "Print history status"), NCColor.statusWarning)
        default: break
        }
        guard verdictRecord?.id != record.id else { return nil }
        switch record.verdict {
        case .good?: return (String(localized: "Good", comment: "Print verdict"), NCColor.statusPrinting)
        case .reject?: return (String(localized: "Reject", comment: "Print verdict"), NCColor.statusError)
        case nil: return nil
        }
    }
}

struct PrinterControlsRow: View {
    var printerID: String
    var state: PrinterState
    var lightOn: Bool
    /// See `Printer.lacksDeveloperMode`: pause/resume and stop are disabled, with a note saying
    /// why; the light keeps working without Developer LAN mode.
    var lacksDeveloperMode: Bool
    var canPauseOrResume: Bool
    var canStop: Bool
    @Binding var showLiveStream: Bool
    @Environment(AppStore.self) private var store
    /// Stop cancels the print outright and it can't be resumed, so it always asks first — a stray
    /// tap next to Pause shouldn't be able to end a job.
    @State private var isConfirmingStop = false
    @State private var showsLANModeDetail = false

    private var hasJob: Bool { state == .printing || state == .paused }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            controls
            if lacksDeveloperMode && hasJob && !canPauseOrResume && !canStop {
                Button {
                    withAnimation(.snappy) { showsLANModeDetail.toggle() }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "lock.fill")
                        Text("Developer LAN mode off · pause and stop unavailable", comment: "One-line note under printer controls without Developer LAN mode")
                        Image(systemName: showsLANModeDetail ? "chevron.up.circle" : "info.circle")
                    }
                    .ncFont(size: 12, relativeTo: .caption)
                    .foregroundStyle(NCColor.textTertiary)
                }
                .buttonStyle(.plain)
                if showsLANModeDetail {
                    Text("Without Developer LAN mode the printer won't accept pause, stop, homing or RFID re-reads from NozzleCast. Turn it on in the printer's LAN settings. If it is already on, your server isn't reporting it.", comment: "Explains why printer controls are disabled")
                        .ncFont(size: 12, relativeTo: .caption)
                        .foregroundStyle(NCColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Balanced 4-tile Liquid Glass control row — removes the duplicate More button (which lives
    /// in the video header) and promotes Live Camera / Home Axes directly to thumb level.
    private var controls: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                if hasJob && canPauseOrResume {
                    ControlButton(
                        systemName: state == .printing ? "pause.fill" : "play.fill",
                        label: state == .printing
                            ? String(localized: "Pause", comment: "Printer control button")
                            : String(localized: "Resume", comment: "Printer control button"),
                        accentTint: state == .paused ? NCColor.statusWarning : nil
                    ) {
                        store.togglePause(printerID)
                    }
                }

                if hasJob && canStop {
                    ControlButton(
                        systemName: "stop.fill",
                        label: String(localized: "Stop", comment: "Printer control button"),
                        isDestructiveHint: true
                    ) {
                        isConfirmingStop = true
                    }
                    .confirmationDialog(
                        Text("Stop this print?", comment: "Stop print confirmation title"),
                        isPresented: $isConfirmingStop,
                        titleVisibility: .visible
                    ) {
                        Button(role: .destructive) {
                            store.stop(printerID)
                        } label: {
                            Text("Stop Print", comment: "Stop print confirmation button")
                        }
                        Button(role: .cancel) {} label: { Text("Cancel") }
                    } message: {
                        Text("The print will be cancelled and can't be resumed.", comment: "Stop print confirmation message")
                    }
                }

                ControlButton(
                    systemName: "lightbulb.fill",
                    label: String(localized: "Light", comment: "Printer control button"),
                    isActive: lightOn
                ) {
                    store.toggleLight(printerID)
                }

                if state != .offline {
                    ControlButton(
                        systemName: "video.fill",
                        label: String(localized: "Live", comment: "Printer control button: opens the live camera")
                    ) {
                        showLiveStream = true
                    }
                }

                if !hasJob && store.isLive && state != .offline && !lacksDeveloperMode {
                    ControlButton(
                        systemName: "house.fill",
                        label: String(localized: "Home", comment: "Printer control button: homes the printer axes")
                    ) {
                        store.homeAxes(printerID)
                    }
                }
            }
        }
    }
}

/// Bento Liquid Glass thermal gauge tiles showing live readings against targets with radial arcs.
struct PrinterTemperaturesSection: View {
    var nozzle: TemperatureReading
    var rightNozzle: TemperatureReading?
    var bed: TemperatureReading
    var chamber: TemperatureReading?

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Temperatures").sectionEyebrow()
            LazyVGrid(columns: columns, spacing: 10) {
                if let rightNozzle {
                    ThermalGaugeTile(
                        label: String(localized: "Left Nozzle", comment: "Left nozzle thermal gauge title"),
                        reading: nozzle,
                        maxScale: 300,
                        tint: Color(hex: "#F97316")
                    )
                    ThermalGaugeTile(
                        label: String(localized: "Right Nozzle", comment: "Right nozzle thermal gauge title"),
                        reading: rightNozzle,
                        maxScale: 300,
                        tint: Color(hex: "#FB923C")
                    )
                } else {
                    ThermalGaugeTile(
                        label: String(localized: "Nozzle", comment: "Temperature reading label"),
                        reading: nozzle,
                        maxScale: 300,
                        tint: Color(hex: "#F97316")
                    )
                }
                ThermalGaugeTile(
                    label: String(localized: "Heatbed", comment: "Temperature reading label"),
                    reading: bed,
                    maxScale: 110,
                    tint: NCColor.statusWarning
                )
                if let chamber {
                    ThermalGaugeTile(
                        label: String(localized: "Chamber", comment: "Temperature reading label"),
                        reading: chamber,
                        maxScale: 65,
                        tint: NCColor.accent
                    )
                }
            }
        }
    }
}

private struct ThermalGaugeTile: View {
    var label: String
    var reading: TemperatureReading
    var maxScale: Double
    var tint: Color

    private var isMovingToTarget: Bool {
        guard let target = reading.target, target > 0 else { return false }
        return abs(reading.current - target) > 3
    }

    private var ringProgress: Double {
        if let target = reading.target, target > 0 {
            return min(1, max(0, Double(reading.current) / Double(target)))
        }
        return min(1, max(0, Double(reading.current) / maxScale))
    }

    private var subtitle: String {
        guard let target = reading.target, target > 0 else {
            return String(localized: "Ambient", comment: "Thermal gauge subtitle when no target temperature is set")
        }
        if isMovingToTarget {
            return String(localized: "Heating → \(target)°", comment: "Thermal gauge subtitle while heating toward target")
        }
        return String(localized: "Target \(target)°", comment: "Thermal gauge subtitle when at target temperature")
    }

    var body: some View {
        HStack(spacing: 11) {
            RadialProgressRing(
                progress: ringProgress,
                tint: isMovingToTarget ? NCColor.statusWarning : tint,
                size: 46,
                lineWidth: 4.5,
                label: "\(reading.current)°"
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .ncFont(size: 13.5, weight: .semibold, relativeTo: .footnote)
                    .foregroundStyle(NCColor.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .ncFont(size: 11.5, weight: .medium, relativeTo: .caption2)
                    .monospacedDigit()
                    .foregroundStyle(isMovingToTarget ? NCColor.statusWarning : NCColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .glassCard(cornerRadius: 20, tint: isMovingToTarget ? NCColor.statusWarning : nil)
        .accessibilityElement(children: .combine)
    }
}

/// Fan speeds as one row of adaptive Liquid Glass chips, each with its fan's icon.
struct PrinterFansSection: View {
    var fanSpeeds: FanSpeeds

    var body: some View {
        if fanSpeeds.partCooling != nil || fanSpeeds.auxiliary != nil || fanSpeeds.chamber != nil {
            VStack(alignment: .leading, spacing: 10) {
                Text("Fans").sectionEyebrow()
                FlowLayout(spacing: 8, rowSpacing: 8) {
                    if let speed = fanSpeeds.partCooling {
                        MetricChip(icon: "wind", label: String(localized: "Part", comment: "Part cooling fan, in a fan chip"), value: "\(speed)%")
                    }
                    if let speed = fanSpeeds.auxiliary {
                        MetricChip(icon: "arrow.up.and.down.and.arrow.left.and.right", label: String(localized: "Aux", comment: "Auxiliary fan, in a fan chip"), value: "\(speed)%")
                    }
                    if let speed = fanSpeeds.chamber {
                        MetricChip(icon: "fan.fill", label: String(localized: "Chamber", comment: "Chamber fan, in a fan chip"), value: "\(speed)%")
                    }
                }
            }
        }
    }
}

/// "💨 Part 100%" — a compact adaptive Liquid Glass reading pill.
struct MetricChip: View {
    var icon: String
    var label: String
    var value: String
    var tint: Color?

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(tint ?? NCColor.accent)
            Text(label)
                .foregroundStyle(NCColor.textSecondary)
            Text(value)
                .foregroundStyle(tint ?? NCColor.textPrimary)
                .fontWeight(.semibold)
                .monospacedDigit()
        }
        .ncFont(size: 13, weight: .medium, relativeTo: .footnote)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .overlay(Capsule().strokeBorder(NCColor.cardBorder.opacity(0.45), lineWidth: 0.75))
        .accessibilityElement(children: .combine)
    }
}

struct PrinterAMSSection: View {
    var printerID: String
    var amsUnits: [AMSUnit]
    var isDualNozzle: Bool
    /// The slot feeding the current print (`Printer.activeTrayID`), outlined; nil outlines none.
    var activeTrayID: Int?
    @Binding var assignTray: AMSTray?
    @Environment(AppStore.self) private var store
    @State private var dryingUnit: AMSUnit?

    /// Units that can dry report humidity (AMS 2 Pro, AMS HT, the rack AMS units); an AMS Lite doesn't. The
    /// server has the final say: its drying-plan route answers 400 for a unit that can't dry.
    private func offersDrying(_ unit: AMSUnit) -> Bool {
        store.canControlDrying(printerID) && (unit.humidity != nil || unit.isHT || unit.rack != nil)
    }

    private var standardUnitOrder: [Int: Int] {
        Dictionary(uniqueKeysWithValues: amsUnits.filter { !$0.isHT }.enumerated().map { ($1.id, $0) })
    }

    private func dryingDetail(_ unit: AMSUnit) -> String {
        switch (unit.dryFilament, unit.dryTargetTemp) {
        case let (filament?, temp?):
            return String(localized: "\(filament) to \(temp)°C", comment: "Drying detail: filament type and target temperature, e.g. 'PLA to 55°C'")
        case let (filament?, nil):
            return filament
        case let (nil, temp?):
            return String(localized: "Target \(temp)°C", comment: "Drying detail: target temperature only")
        case (nil, nil):
            return ""
        }
    }

    private func humidityTint(_ humidity: Int) -> Color {
        if humidity <= 30 { return NCColor.statusPrinting }
        if humidity < 55 { return NCColor.statusWarning }
        return NCColor.statusError
    }

    var body: some View {
        let order = standardUnitOrder
        VStack(alignment: .leading, spacing: 12) {
            Text("AMS Filament").sectionEyebrow()
            ForEach(amsUnits) { unit in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Text(unit.displayName(position: order[unit.id] ?? 0))
                            .ncFont(size: 13.5, weight: .bold, relativeTo: .footnote)
                            .foregroundStyle(NCColor.textPrimary)
                        if isDualNozzle, let feedsRight = unit.feedsRightNozzle {
                            InfoPill(
                                icon: feedsRight ? "arrow.right" : "arrow.left",
                                text: feedsRight
                                    ? String(localized: "R", comment: "Right nozzle, in a temperature chip")
                                    : String(localized: "L", comment: "Left nozzle, in a temperature chip")
                            )
                        }
                        if unit.isDrying {
                            InfoPill(icon: "wind", text: String(localized: "Drying", comment: "AMS unit is actively running a drying cycle"), tint: NCColor.accentLight)
                        }
                        Spacer()
                        if let humidity = unit.humidity {
                            let hTint = humidityTint(humidity)
                            let tempSuffix = unit.temperature.map { " · \(Int($0.rounded()))°C" } ?? ""
                            InfoPill(
                                icon: "drop.fill",
                                text: "\(humidity)%\(tempSuffix)",
                                tint: hTint
                            )
                        }
                    }

                    if unit.isDrying, unit.dryFilament != nil || unit.dryTargetTemp != nil {
                        Text(dryingDetail(unit))
                            .ncFont(size: 11.5, relativeTo: .caption2)
                            .foregroundStyle(NCColor.accentLight)
                    }

                    if offersDrying(unit) {
                        if unit.isDrying {
                            Button(role: .destructive) {
                                store.stopDrying(printerID: printerID, amsIndex: unit.index)
                            } label: {
                                Label("Stop drying", systemImage: "stop.circle")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        } else {
                            Button {
                                dryingUnit = unit
                            } label: {
                                Label("Dry filament", systemImage: "wind")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }

                    LazyVGrid(columns: AMSSlotGrid.columns, spacing: 8) {
                        ForEach(unit.trays) { tray in
                            Button {
                                assignTray = tray
                            } label: {
                                AMSSlotCard(
                                    spool: store.spool(tray.spoolID),
                                    slotIndex: tray.trayIndex,
                                    isActive: tray.globalID() == activeTrayID,
                                    tray: tray,
                                    fillsWidth: true
                                )
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                if store.printer(printerID)?.isBambuProvider != false && store.printer(printerID)?.lacksDeveloperMode != true {
                                    Button {
                                        store.rereadRFID(printerID: printerID, amsIndex: tray.amsIndex, trayIndex: tray.trayIndex)
                                    } label: {
                                        Label("Re-read RFID", systemImage: "wave.3.right")
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(12)
                .glassCard(cornerRadius: 22)
            }
        }
        .sheet(item: $dryingUnit) { unit in
            AMSDryingSheet(printerID: printerID, unit: unit)
        }
    }
}

/// Starts an AMS drying cycle: temperature and time start from the server's plan (the same one its
/// auto-drying uses). Needs Developer LAN mode like pause and stop, and has not been tested on a printer.
struct AMSDryingSheet: View {
    var printerID: String
    var unit: AMSUnit
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var temp = 55
    @State private var hours = 8
    @State private var filament = ""
    @State private var isLoadingPlan = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $temp, in: 45...85, step: 5) {
                        LabeledContent("Temperature", value: "\(temp)°C")
                    }
                    Stepper(value: $hours, in: 1...24) {
                        LabeledContent("Time", value: String(localized: "\(hours) h", comment: "Drying duration in hours"))
                    }
                    if !filament.isEmpty {
                        LabeledContent("Filament", value: filament)
                    }
                } footer: {
                    Text("Starts from the server's suggestion for the spools in this unit. The AMS 2 Pro dries up to 65°C; the server or printer refuses a cycle it can't run and says why.", comment: "Footer under the AMS drying settings")
                }
            }
            .navigationTitle("Dry filament")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") {
                        store.startDrying(printerID: printerID, amsIndex: unit.index, temp: temp, hours: hours, filament: filament)
                        dismiss()
                    }
                    .disabled(isLoadingPlan)
                }
            }
            .task {
                if let plan = await store.dryingPlan(printerID: printerID, amsIndex: unit.index) {
                    if let planned = plan.temp { temp = min(max(planned, 45), 85) }
                    if let plannedHours = plan.hours { hours = min(max(plannedHours, 1), 24) }
                    filament = plan.filament ?? ""
                }
                isLoadingPlan = false
            }
        }
        .presentationDetents([.medium])
    }
}

/// Four equal columns across the full width — an AMS unit's four slots fill a row, and a
/// one-slot AMS HT or the external spools line up under its first columns.
enum AMSSlotGrid {
    static let columns = Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 4)
}

struct PrinterExternalSection: View {
    var externalTrays: [AMSTray]
    var activeTrayID: Int? = nil
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("External").sectionEyebrow()
            LazyVGrid(columns: AMSSlotGrid.columns, spacing: 8) {
                ForEach(externalTrays) { tray in
                    AMSSlotCard(spool: store.spool(tray.spoolID), slotIndex: tray.trayIndex, isActive: tray.globalID(isExternal: true) == activeTrayID, tray: tray, fillsWidth: true)
                }
            }
            .padding(12)
            .glassCard(cornerRadius: 22)
        }
    }
}

struct PrinterNozzleRackSection: View {
    var nozzleRack: [NozzleRackSlot]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Nozzle Rack").sectionEyebrow()
            FlowLayout(spacing: 8, rowSpacing: 8) {
                ForEach(Array(nozzleRack.enumerated()), id: \.element.id) { index, slot in
                    NozzleRackChip(slot: slot, slotNumber: index + 1)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: 20)
        }
    }
}

/// The tools of a multi-tool Klipper printer: which one is active, its nozzle, and what its
/// sensors say about filament and docking (a sensor the machine lacks shows nothing).
struct PrinterToolSlotsSection: View {
    var toolSlots: [ToolSlot]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tools", comment: "Section title: the tools (toolheads) of a multi-tool printer").sectionEyebrow()
            FlowLayout(spacing: 8, rowSpacing: 8) {
                ForEach(toolSlots) { slot in
                    ToolSlotChip(slot: slot)
                }
            }
        }
    }
}

private struct ToolSlotChip: View {
    var slot: ToolSlot

    private var detail: String {
        var parts: [String] = []
        if !slot.nozzleDiameter.isEmpty { parts.append("\(slot.nozzleDiameter) mm") }
        if slot.isActive { parts.append(String(localized: "Active", comment: "Tool chip: this tool is the one printing")) }
        if slot.isDocked == true { parts.append(String(localized: "Docked", comment: "Tool chip: this tool is parked in its dock")) }
        if let present = slot.filamentPresent {
            parts.append(present
                ? String(localized: "Filament loaded", comment: "Tool chip: filament detected at this tool")
                : String(localized: "No filament", comment: "Tool chip: no filament detected at this tool"))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("T\(slot.id)")
                .ncFont(size: 14, weight: .semibold, relativeTo: .subheadline)
                .foregroundStyle(NCColor.textPrimary)
            if !detail.isEmpty {
                Text(detail)
                    .ncFont(size: 11, relativeTo: .caption)
                    .foregroundStyle(NCColor.textTertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassCard(cornerRadius: 18, tint: slot.isActive ? NCColor.accent : nil)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(slot.isActive ? NCColor.accent : .clear, lineWidth: 1.5)
        )
        .accessibilityElement(children: .combine)
    }
}

struct PrinterPowerSection: View {
    var printerID: String
    var smartPlug: SmartPlugInfo
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Power").sectionEyebrow()
            HStack(spacing: 12) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(smartPlug.isOn ? NCColor.statusPrinting : NCColor.textTertiary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(smartPlug.name)
                        .ncFont(size: 14, weight: .semibold, relativeTo: .subheadline)
                        .foregroundStyle(NCColor.textPrimary)
                    if let watts = smartPlug.watts {
                        Text("\(watts.formatted(.number.precision(.fractionLength(0))))W")
                            .ncFont(size: 12, relativeTo: .caption)
                            .foregroundStyle(NCColor.textTertiary)
                    }
                }
                Spacer()
                Toggle(String(localized: "Smart Plug", comment: "Accessibility label for smart plug power switch"), isOn: Binding(
                    get: { smartPlug.isOn },
                    set: { _ in store.toggleSmartPlug(printerID) }
                ))
                .labelsHidden()
                .tint(NCColor.accent)
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }
}

// MARK: - Print Speed Control

struct PrintSpeedControlRow: View {
    var printerID: String
    var current: PrintSpeedLevel?
    var lacksDeveloperMode: Bool
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Speed", comment: "Section header for print speed profile selector")
                    .ncFont(size: 12, weight: .semibold, relativeTo: .caption)
                    .foregroundStyle(NCColor.textSecondary)
                if let current {
                    Text("· \(current.percentLabel)")
                        .ncFont(size: 12, relativeTo: .caption)
                        .foregroundStyle(NCColor.textTertiary)
                        .monospacedDigit()
                }
                Spacer()
                if lacksDeveloperMode {
                    Text("Dev LAN off", comment: "Short badge indicating speed control requires Developer LAN mode")
                        .ncFont(size: 11, relativeTo: .caption2)
                        .foregroundStyle(NCColor.statusWarning)
                }
            }
            HStack(spacing: 6) {
                ForEach(PrintSpeedLevel.allCases) { level in
                    let isSelected = current == level
                    Button {
                        store.setPrintSpeed(printerID, level: level)
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: level.systemImage)
                                .font(.system(size: 13, weight: .semibold))
                            Text(level.title)
                                .ncFont(size: 11, weight: isSelected ? .bold : .medium, relativeTo: .caption2)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .foregroundStyle(isSelected ? .white : (lacksDeveloperMode ? NCColor.textTertiary : NCColor.textSecondary))
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(isSelected ? NCColor.accent : Color.white.opacity(0.05))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(lacksDeveloperMode)
                    .accessibilityLabel("\(level.title) speed (\(level.percentLabel))")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .padding(12)
        .glassCard(cornerRadius: 16)
    }
}

#Preview("Printing") {
    NavigationStack {
        PrinterDetailView(printerID: MockData.workshopX1C)
    }
    .environment(AppStore(config: BambuddyConfig()))
    .preferredColorScheme(.dark)
}

#Preview("Paused") {
    NavigationStack {
        PrinterDetailView(printerID: MockData.officeP1S)
    }
    .environment(AppStore(config: BambuddyConfig()))
    .preferredColorScheme(.dark)
}
