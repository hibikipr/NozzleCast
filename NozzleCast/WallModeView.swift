import SwiftUI
import UIKit

/// Always-on landscape-optimized fleet kiosk dashboard for a mounted iPad or docked iPhone.
struct WallModeView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var previousIdleTimerDisabled = false
    @State private var controlsVisible = true
    @State private var hideControlsTask: Task<Void, Never>?

    private var printingCount: Int {
        store.printers.filter { $0.state == .printing }.count
    }

    private var attentionCount: Int {
        store.printers.filter { $0.needsAttention || $0.state == .paused }.count
    }

    var body: some View {
        ZStack {
            AmbientCanvasBackdrop(
                primaryTint: attentionCount > 0 ? NCColor.statusWarning : NCColor.accent,
                secondaryTint: NCColor.statusPrinting
            )

            VStack(spacing: 14) {
                topBar
                    .opacity(controlsVisible ? 1.0 : 0.4)
                    .animation(.easeInOut(duration: 0.25), value: controlsVisible)

                GeometryReader { proxy in
                    let colCount = proxy.size.width >= 1000 ? 3 : (proxy.size.width >= 620 ? 2 : 1)
                    let columns = Array(repeating: GridItem(.flexible(), spacing: 14), count: colCount)

                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 14) {
                            ForEach(store.printers) { printer in
                                WallPrinterTile(printer: printer)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                    }
                }

                if store.queueTodoCount > 0 || !store.queue.isEmpty {
                    bottomStrip
                }
            }
            .padding(.top, 10)
            .padding(.bottom, 12)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            bumpControlsVisibility()
        }
        .onAppear {
            previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            bumpControlsVisibility()
        }
        .onDisappear {
            hideControlsTask?.cancel()
            UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
        }
        .onChange(of: scenePhase) { _, next in
            UIApplication.shared.isIdleTimerDisabled = (next == .active) ? true : previousIdleTimerDisabled
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, scenePhase == .active else { continue }
                await store.refresh()
            }
        }
        .statusBarHidden(true)
    }

    private var topBar: some View {
        // Wide layouts keep everything on one row; a narrow iPhone portrait
        // width drops the status pills onto their own row instead of wrapping.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                clock
                statusPills
                Spacer(minLength: 0)
                topBarButtons
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    clock
                    Spacer(minLength: 0)
                    topBarButtons
                }
                statusPills
            }
        }
        // Accessibility sizes overflow even the two-row layout, so the top bar stops scaling at xxxLarge.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 16)
    }

    private var clock: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Text(context.date, format: .dateTime.hour().minute())
                .ncFont(size: 28, weight: .bold, relativeTo: .title)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(NCColor.textPrimary)
        }
    }

    private var statusPills: some View {
        HStack(spacing: 10) {
            Label("\(printingCount) printing", systemImage: "cube.fill")
                .foregroundStyle(printingCount > 0 ? NCColor.statusPrinting : NCColor.textSecondary)
            if attentionCount > 0 {
                Label("\(attentionCount) attention", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(NCColor.statusWarning)
            }
        }
        .ncFont(size: 13.5, weight: .semibold, relativeTo: .subheadline)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .glassCard(cornerRadius: 14)
    }

    private var topBarButtons: some View {
        HStack(spacing: 14) {
            Button {
                Task { await store.refreshFromUser() }
                bumpControlsVisibility()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(NCColor.textPrimary)
                    .frame(width: 40, height: 40)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Refresh fleet", comment: "Wall mode refresh button"))

            Button {
                dismiss()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "xmark")
                    Text("Exit", comment: "Wall mode exit button")
                }
                .ncFont(size: 14, weight: .semibold, relativeTo: .subheadline)
                .lineLimit(1)
                .foregroundStyle(NCColor.textPrimary)
                .padding(.horizontal, 14)
                .frame(height: 40)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
            .buttonStyle(.plain)
        }
    }

    private var bottomStrip: some View {
        HStack(spacing: 14) {
            if store.queueTodoCount > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "checklist")
                        .foregroundStyle(NCColor.statusWarning)
                    Text("\(store.queueTodoCount) need action", comment: "Wall mode queue todo count")
                        .ncFont(size: 13, weight: .semibold, relativeTo: .footnote)
                        .foregroundStyle(NCColor.textPrimary)
                }
            }
            if let next = store.queue.first(where: { $0.status == .pending }) {
                Divider().frame(height: 16).overlay(Color.white.opacity(0.15))
                HStack(spacing: 6) {
                    Text("Next:", comment: "Wall mode next queued job prefix")
                        .foregroundStyle(NCColor.textTertiary)
                    Text(next.name.humanizedJobTitle)
                        .foregroundStyle(NCColor.textPrimary)
                        .lineLimit(1)
                }
                .ncFont(size: 13, relativeTo: .footnote)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassCard(cornerRadius: 16)
        .padding(.horizontal, 16)
    }

    private func bumpControlsVisibility() {
        controlsVisible = true
        hideControlsTask?.cancel()
        hideControlsTask = Task {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            controlsVisible = false
        }
    }
}

private struct WallPrinterTile: View {
    var printer: Printer
    @Environment(AppStore.self) private var store
    @State private var isCameraLive = false

    private var isRunning: Bool {
        printer.state == .printing || printer.state == .paused
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if printer.state != .offline {
                    LiveCameraView(
                        printerID: printer.id,
                        pollInterval: 8,
                        coverFallbackJobIdentity: printer.jobFileName ?? printer.id,
                        printerArtAssetName: printer.imageAssetName,
                        isShowingLiveFrame: $isCameraLive
                    )
                    .frame(width: 96, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    Image(systemName: "printer.fill")
                        .font(.title2)
                        .foregroundStyle(NCColor.textTertiary)
                        .frame(width: 96, height: 72)
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(printer.name)
                        .ncFont(size: 18, weight: .bold, relativeTo: .headline)
                        .foregroundStyle(NCColor.textPrimary)
                        .lineLimit(1)
                    PrinterStatusLine(
                        model: printer.model,
                        state: printer.state,
                        stageDetail: printer.stageDetail,
                        queuePreheat: printer.queuePreheat
                    )
                    if let job = printer.jobFileName, isRunning {
                        Text(job.humanizedJobTitle)
                            .ncFont(size: 12.5, relativeTo: .caption)
                            .foregroundStyle(NCColor.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
            }

            if isRunning {
                HStack(spacing: 14) {
                    ZStack {
                        let progress = printer.progress ?? 0
                        Circle()
                            .stroke(Color.white.opacity(0.1), lineWidth: 6)
                        Circle()
                            .trim(from: 0, to: progress)
                            .stroke(printer.state.color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text("\(Int((progress * 100).rounded()))%")
                            .ncFont(size: 15, weight: .bold, relativeTo: .subheadline)
                            .monospacedDigit()
                            .foregroundStyle(NCColor.textPrimary)
                    }
                    .frame(width: 60, height: 60)

                    VStack(alignment: .leading, spacing: 3) {
                        if let eta = printer.etaDescription {
                            Text(eta)
                                .ncFont(size: 16, weight: .semibold, relativeTo: .subheadline)
                                .foregroundStyle(NCColor.textPrimary)
                        }
                        if let current = printer.currentLayer, let total = printer.totalLayers, total > 0 {
                            Text("Layer \(current)/\(total)", comment: "Wall mode layer counter")
                                .ncFont(size: 12.5, relativeTo: .caption)
                                .monospacedDigit()
                                .foregroundStyle(NCColor.textSecondary)
                        }
                    }
                    Spacer()
                }
            }

            HStack(spacing: 10) {
                Label("\(printer.nozzle.current)°", systemImage: "flame.fill")
                    .foregroundStyle(NCColor.textSecondary)
                Label("\(printer.bed.current)°", systemImage: "square.grid.2x2")
                    .foregroundStyle(NCColor.textSecondary)
                if let chamber = printer.chamber {
                    Label("\(chamber.current)°", systemImage: "thermometer.medium")
                        .foregroundStyle(NCColor.textSecondary)
                }
                Spacer()
                if printer.needsAttention {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(printer.alertLevel == .error ? NCColor.statusError : NCColor.statusWarning)
                }
            }
            .ncFont(size: 12.5, weight: .medium, relativeTo: .caption)
            .monospacedDigit()

            HStack(spacing: 8) {
                Button {
                    store.toggleLight(printer.id)
                } label: {
                    Label(
                        printer.lightOn ? String(localized: "Light On") : String(localized: "Light Off"),
                        systemImage: printer.lightOn ? "lightbulb.fill" : "lightbulb"
                    )
                    .ncFont(size: 12.5, weight: .semibold, relativeTo: .caption)
                    .foregroundStyle(printer.lightOn ? NCColor.accentLight : NCColor.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)

                if isRunning && printer.canPauseOrResume {
                    Button {
                        store.togglePause(printer.id)
                    } label: {
                        Label(
                            printer.state == .printing ? String(localized: "Pause") : String(localized: "Resume"),
                            systemImage: printer.state == .printing ? "pause.fill" : "play.fill"
                        )
                        .ncFont(size: 12.5, weight: .semibold, relativeTo: .caption)
                        .foregroundStyle(printer.state == .paused ? NCColor.statusWarning : NCColor.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
    }
}
