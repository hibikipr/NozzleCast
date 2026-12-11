import SwiftUI
import NozzleCastShared

/// Wraps its children left-to-right, starting a new row when the next child would overflow
/// the available width. Used for the AMS dot row so printers with many trays wrap instead of
/// scrolling off-screen.
struct FlowLayout: Layout {
    var spacing: CGFloat = 7
    var rowSpacing: CGFloat = 7

    /// Subview sizes measured once per layout pass and reused across `sizeThatFits` and
    /// `placeSubviews`, instead of calling `sizeThatFits(.unspecified)` on every subview 2-3x
    /// per pass.
    func makeCache(subviews: Subviews) -> [CGSize] {
        subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func updateCache(_ cache: inout [CGSize], subviews: Subviews) {
        cache = subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) -> CGSize {
        let width = proposal.width ?? .infinity
        var rows = rowsFitting(width: width, subviews: subviews, sizes: cache)
        if rows.isEmpty { rows = [[]] }
        let height = rows.reduce(0) { partial, row in
            partial + (row.map { cache[$0].height }.max() ?? 0)
        } + rowSpacing * CGFloat(max(0, rows.count - 1))
        let maxRowWidth = rows.map { row in
            row.reduce(CGFloat(0)) { $0 + cache[$1].width } + spacing * CGFloat(max(0, row.count - 1))
        }.max() ?? 0
        return CGSize(width: width.isFinite ? width : maxRowWidth, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for (index, subview) in subviews.enumerated() {
            let size = cache[index]
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + rowSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: .unspecified)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }

    private func rowsFitting(width: CGFloat, subviews: Subviews, sizes: [CGSize]) -> [[Int]] {
        var rows: [[Int]] = []
        var current: [Int] = []
        var x: CGFloat = 0
        for index in subviews.indices {
            let w = sizes[index].width
            if x + w > width, !current.isEmpty {
                rows.append(current)
                current = []
                x = 0
            }
            current.append(index)
            x += w + spacing
        }
        if !current.isEmpty { rows.append(current) }
        return rows
    }
}

/// An image that fills whatever space it's offered, cropping the overflow, without ever asking
/// for more.
///
/// A bare `.resizable().aspectRatio(contentMode: .fill)` sizes itself to *cover* its proposal,
/// so in a container constrained only in height it grows sideways: the printer detail header is
/// 250pt tall with no width limit, and a 16:9 camera frame (a P1S's 1280×720) filled it at 444pt
/// wide — wider than the screen, which widened and shifted the entire detail page left. A 4:3-ish
/// frame (an H2C's 1680×1080) happened to fit, which is why only some printers showed it. Letting
/// `Color.clear` take the proposed size and drawing the image as an overlay keeps the layout at
/// exactly the offered size.
struct FillingImage: View {
    var image: UIImage

    var body: some View {
        Color.clear
            .overlay {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
            .clipped()
    }
}

/// Polls a printer's chamber camera snapshot endpoint and shows the latest frame, falling back
/// to a dim camera glyph when live mode is off or no frame has loaded yet.
struct LiveCameraView: View {
    var printerID: String
    var pollInterval: Double = 3
    /// Longest edge, in pixels, frames are decoded at — pass roughly the displayed size × screen
    /// scale. Decoding full camera frames for a small thumbnail was pure main-thread waste.
    var maxPixelSize: CGFloat = 1200
    /// Shows the underlying failure reason under the placeholder icon instead of just the
    /// icon alone — only worth doing where there's room to read it (the detail view header),
    /// not the small Monitor-list thumbnail. Only used when there's no cover fallback to show
    /// instead (see below).
    var showsErrorDetail: Bool = false
    /// When set, falls back to the printer's plate render instead of a plain camera glyph once
    /// there's no live frame to show — a camera integration being down (as this was built for,
    /// on a P1S) shouldn't leave the thumbnail solid black when a render is already available.
    var coverFallbackJobIdentity: String?
    /// The printer's model image, shown printing (see `AnimatedPrinterImage`) when there's
    /// neither a live frame nor a cover — rather than a generic box glyph.
    var printerArtAssetName: String?
    /// Reflects whether an actual live frame is currently on screen (as opposed to the cover
    /// fallback or the plain icon) — callers use this to gate a "LIVE" badge, which shouldn't
    /// show over a static plate render.
    @Binding var isShowingLiveFrame: Bool
    /// Stops fetching snapshots, keeping the last frame on screen — for while something else is
    /// already showing this camera, like the full-screen live stream opened over the printer
    /// screen, which otherwise kept polling underneath it every few seconds for nothing.
    var isPaused: Bool = false

    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var image: UIImage?

    private var error: String? { store.cameraErrors[printerID] }

    var body: some View {
        ZStack {
            if let image {
                FillingImage(image: image)
            } else if let jobIdentity = coverFallbackJobIdentity {
                PrinterCoverImage(printerID: printerID, jobIdentity: jobIdentity, maxPixelSize: maxPixelSize, printerArtAssetName: printerArtAssetName)
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "camera.fill")
                        .foregroundStyle(.white.opacity(0.3))
                    if showsErrorDetail, let error {
                        Text(error)
                            .ncFont(size: 11, relativeTo: .caption)
                            .foregroundStyle(.white.opacity(0.4))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                }
            }
        }
        .task(id: printerID) {
            image = nil
            isShowingLiveFrame = false
        }
        .task(id: PollKey(printerID: printerID, isPaused: isPaused, isSceneActive: scenePhase == .active)) {
            guard !isPaused, scenePhase == .active else { return }
            while !Task.isCancelled {
                if let frame = await store.cameraSnapshot(printerID: printerID, maxPixelSize: maxPixelSize) {
                    image = frame
                    isShowingLiveFrame = true
                } else {
                    isShowingLiveFrame = image != nil
                }
                try? await Task.sleep(for: .seconds(pollInterval))
            }
        }
    }
}

private struct PollKey: Hashable {
    var printerID: String
    var isPaused: Bool
    var isSceneActive: Bool
}

/// The rendered plate preview for a printer's current or most recently finished job — refetched
/// whenever the job identity changes (a new job means a new render; the same job's render never
/// changes, so there's no need to poll). Falls back to a package glyph when nothing's loaded yet,
/// the fetch fails, or the printer has no completed job to show a render for.
struct PrinterCoverImage: View {
    var printerID: String
    /// Identifies the current job so the view knows when to refetch — pass something that
    /// changes when the job does, e.g. the job filename (or printer id alone if idle).
    var jobIdentity: String
    /// Longest edge, in pixels, to decode the render at (see `LiveCameraView.maxPixelSize`).
    var maxPixelSize: CGFloat = 600
    /// When set, the printer's model image (animated printing) stands in while there's no render.
    var printerArtAssetName: String?
    /// When set, the print log's plate thumbnail for this print stands in when the printer has no
    /// cover — an idle printer whose job was cleared.
    var fallbackRecord: PrintRecord?

    @Environment(AppStore.self) private var store
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var scenePhase
    @State private var image: UIImage?
    @State private var backdrop: Color?
    /// The tile's size in pixels (capped at `maxPixelSize`): the relay composes the cover to this
    /// shape, so the model is centred and nothing of it is cropped.
    @State private var pixelSize: CGSize = .zero
    @State private var resizeTask: Task<Void, Never>?
    @State private var currentJobKey: JobKey?
    @State private var loadedContentKey: ContentKey?

    private struct JobKey: Equatable {
        var printerID: String
        var jobIdentity: String
    }

    private struct ContentKey: Equatable {
        var printerID: String
        var jobIdentity: String
        var fallbackRecordID: String
        var width: Int
        var height: Int
    }

    private struct TaskKey: Hashable {
        var printerID: String
        var jobIdentity: String
        var fallbackRecordID: String
        var width: Int
        var height: Int
        var isSceneActive: Bool
    }

    var body: some View {
        ZStack {
            if let image {
                backdrop
                FillingImage(image: image)
            } else if let printerArtAssetName {
                AnimatedPrinterImage(assetName: printerArtAssetName, state: .printing)
                    .padding(10)
            } else {
                Image(systemName: "shippingbox.fill")
                    .foregroundStyle(NCColor.textTertiary)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            let scale = min(displayScale, maxPixelSize / max(size.width, size.height, 1))
            let next = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
            guard next.width >= 1, next.height >= 1 else { return }
            if pixelSize == .zero {
                resizeTask?.cancel()
                resizeTask = nil
                pixelSize = next
                return
            }
            guard abs(next.width - pixelSize.width) > 16 || abs(next.height - pixelSize.height) > 16 else { return }
            if image != nil {
                resizeTask?.cancel()
                resizeTask = Task {
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled else { return }
                    pixelSize = next
                }
            } else {
                resizeTask?.cancel()
                resizeTask = nil
                pixelSize = next
            }
        }
        // A new size (the picture-in-picture swap) keeps the old picture up until its replacement
        // arrives, rather than flashing the placeholder.
        .task(id: TaskKey(
            printerID: printerID,
            jobIdentity: jobIdentity,
            fallbackRecordID: fallbackRecord?.id ?? "",
            width: Int(pixelSize.width),
            height: Int(pixelSize.height),
            isSceneActive: scenePhase == .active
        )) {
            let jobKey = JobKey(printerID: printerID, jobIdentity: jobIdentity)
            if currentJobKey != jobKey {
                image = nil
                backdrop = nil
                loadedContentKey = nil
                currentJobKey = jobKey
            }
            guard scenePhase == .active, pixelSize.width >= 1, pixelSize.height >= 1 else { return }
            let contentKey = ContentKey(
                printerID: printerID,
                jobIdentity: jobIdentity,
                fallbackRecordID: fallbackRecord?.id ?? "",
                width: Int(pixelSize.width),
                height: Int(pixelSize.height)
            )
            if image != nil, loadedContentKey == contentKey { return }
            // A tile reports a few sizes while it settles (a push, a layout pass); waiting a beat
            // lets those cancel here instead of as relay requests.
            try? await Task.sleep(for: .milliseconds(150))
            // A print that has only just finished may have neither a cover nor a print-log
            // thumbnail yet, so with nothing to show, look again every half minute for a while.
            for attempt in 0..<10 {
                if attempt > 0 { try? await Task.sleep(for: .seconds(30)) }
                guard !Task.isCancelled, scenePhase == .active else { return }
                if await loadImage() {
                    loadedContentKey = contentKey
                    return
                }
            }
        }
    }

    /// Loads the cover, or the print-log thumbnail standing in for it; false when neither is there.
    private func loadImage() async -> Bool {
        if let cover = await store.displayCover(printerID: printerID, pixelSize: pixelSize) {
            // A composed cover has its backdrop already; a raw render gets the same one here.
            backdrop = cover.isComposed ? nil : await coverBackdrop(for: cover.image)
            image = cover.image
            return true
        }
        if let fallbackRecord,
           let thumbnail = await store.printThumbnail(for: fallbackRecord, maxPixelSize: max(pixelSize.width, pixelSize.height)) {
            backdrop = await coverBackdrop(for: thumbnail)
            image = thumbnail
            return true
        }
        return false
    }
}

/// The backdrop the Live Activity puts behind this cover — dark for a light model, light for a
/// dark one (`CoverImageProcessing.backdrop(forRender:)`) — so a cover looks the same in the app
/// as on the Lock Screen. Off the main thread: it reads every pixel of the render.
func coverBackdrop(for image: UIImage) async -> Color? {
    guard let cgImage = image.cgImage else { return nil }
    let rgb = await Task.detached(priority: .utility) { CoverImageProcessing.backdrop(forRender: cgImage) }.value
    return Color(red: Double(rgb.red) / 255, green: Double(rgb.green) / 255, blue: Double(rgb.blue) / 255)
}

/// Full-screen, pinch-to-zoom presentation of a printer's plate render, opened by tapping the
/// thumbnail in the job card.
struct CoverImageViewer: View {
    var printerID: String
    var jobIdentity: String

    @Environment(AppStore.self) private var store
    @State private var image: UIImage?
    @State private var backdrop: Color?
    @State private var didFinishLoading = false

    var body: some View {
        ZoomableImageViewer(image: image, backdrop: backdrop ?? .black, didFinishLoading: didFinishLoading)
            .task(id: "\(printerID)-\(jobIdentity)") {
                didFinishLoading = false
                let loaded = await store.printerCoverImage(printerID: printerID)
                image = loaded
                backdrop = if let loaded { await coverBackdrop(for: loaded) } else { nil }
                didFinishLoading = true
            }
    }
}

/// A full-screen picture to pinch-zoom (up to 5x), drag while zoomed and double-tap back to fit,
/// with a close button. A spinner until `image` arrives, or an unavailable state if loading fails.
struct ZoomableImageViewer: View {
    var image: UIImage?
    var backdrop: Color = .black
    var didFinishLoading: Bool = false

    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        ZStack {
            backdrop.ignoresSafeArea()

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                scale = max(1, min(5, lastScale * value))
                            }
                            .onEnded { _ in
                                lastScale = scale
                                if scale == 1 {
                                    offset = .zero
                                    lastOffset = .zero
                                }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture()
                            .onChanged { value in
                                guard scale > 1 else { return }
                                offset = CGSize(width: lastOffset.width + value.translation.width, height: lastOffset.height + value.translation.height)
                            }
                            .onEnded { _ in lastOffset = offset }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(duration: 0.25)) {
                            scale = 1
                            lastScale = 1
                            offset = .zero
                            lastOffset = .zero
                        }
                    }
            } else if didFinishLoading {
                VStack(spacing: 12) {
                    Image(systemName: "photo")
                        .font(.system(size: 36))
                        .foregroundStyle(.white.opacity(0.4))
                    Text("Image unavailable", comment: "Placeholder when a cover or notification photo couldn't be loaded")
                        .ncFont(size: 14, weight: .medium, relativeTo: .subheadline)
                        .foregroundStyle(.white.opacity(0.6))
                }
            } else {
                ProgressView().tint(.white)
            }
        }
        .overlay(alignment: .topTrailing) {
            GlassIconButton(systemName: "xmark") { dismiss() }
                .accessibilityLabel(Text("Close"))
                .padding(16)
                .padding(.top, 8)
        }
    }
}

/// The filament slot tile used for AMS slots on Detail, the AMS sheet, and the post-scan slot picker.
struct AMSSlotCard: View {
    var spool: Spool?
    var slotIndex: Int
    var isActive: Bool = false
    /// The tray's raw hardware-reported state — when it says a spool is loaded but `spool`
    /// is nil, the printer read a color/type off the RFID (or it was set manually) that
    /// hasn't been matched to anything in inventory yet, distinct from a genuinely empty bay.
    var tray: AMSTray? = nil
    /// Takes the width its container offers (the printer screen's four-column AMS grid) instead
    /// of the compact fixed width — at larger text sizes the fixed width broke colour names
    /// mid-word ("Turquois / e") while the row left empty space beside it.
    var fillsWidth: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    private var needsAssignment: Bool { spool == nil && (tray?.needsAssignment ?? false) }

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let spool {
                    Text(spool.materialWithSubtype)
                        .ncFont(size: 10, weight: .bold, relativeTo: .caption2)
                        .foregroundStyle(Color(hex: spool.colorHex).isLight ? .black : .white)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .padding(4)
                } else if needsAssignment {
                    VStack(spacing: 2) {
                        Image(systemName: "questionmark.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                        if let material = tray?.rawMaterialLabel {
                            Text(material)
                                .ncFont(size: 9, weight: .bold, relativeTo: .caption2)
                        }
                    }
                    .foregroundStyle((tray?.rawColorHex.map { Color(hex: $0).isLight } ?? false) ? .black : .white)
                    .padding(4)
                } else {
                    VStack(spacing: 2) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(NCColor.textTertiary)
                        Text("Empty")
                            .ncFont(size: 9.5, weight: .semibold, relativeTo: .caption2)
                            .foregroundStyle(NCColor.textTertiary)
                    }
                    .padding(4)
                }
            }
            .frame(width: fillsWidth ? nil : 62)
            .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: 50)
            .background {
                if let spool {
                    spool.swatch
                } else if needsAssignment {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(tray?.rawColorHex.map { Color(hex: $0) } ?? NCColor.well)
                } else {
                    StripePattern()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(NCColor.printerWellBorder, lineWidth: 0.75)
            }

            if let spool {
                let pct = min(100, max(0, spool.remainingPercent))
                HStack(spacing: 4) {
                    ProgressBar(
                        progress: Double(pct) / 100.0,
                        height: 4,
                        tint: spool.isLowStock ? NCColor.statusWarning : Color(hex: spool.colorHex).contrastSafeBarTint(for: colorScheme)
                    )
                    Text("\(pct)%")
                        .ncFont(size: 9, weight: .semibold, relativeTo: .caption2)
                        .monospacedDigit()
                        .foregroundStyle(spool.isLowStock ? NCColor.statusWarning : NCColor.textTertiary)
                        .fixedSize()
                }
                .frame(width: fillsWidth ? nil : 62)
                .frame(maxWidth: fillsWidth ? .infinity : nil)
            }

            Text(
                spool?.colorName
                    ?? (needsAssignment
                        ? String(localized: "Unassigned", comment: "AMS slot: printer reports a spool loaded but it isn't matched to inventory")
                        : String(localized: "Slot \(slotIndex + 1)", comment: "Fallback label for an empty AMS slot"))
            )
            .ncFont(size: 9.5, weight: .semibold, relativeTo: .caption2)
            .foregroundStyle(needsAssignment ? NCColor.statusWarning : NCColor.textSecondary)
            .multilineTextAlignment(.center)
            // In the grid every card keeps room for two lines, so a row of one- and two-line
            // names still lines up.
            .lineLimit(2, reservesSpace: fillsWidth)
            .minimumScaleFactor(0.85)
            .frame(width: fillsWidth ? nil : 62)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
        }
        .padding(7)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isActive ? NCColor.accent.opacity(0.12) : NCColor.surfaceSubtle)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isActive ? NCColor.accent : (needsAssignment ? NCColor.statusWarning : NCColor.cardBorder.opacity(0.55)),
                    lineWidth: isActive || needsAssignment ? 2 : 0.75
                )
        )
        .shadow(color: isActive ? NCColor.accent.opacity(0.24) : .clear, radius: 8, y: 2)
    }
}

/// 45°-stripe fill for empty AMS slot wells, adapting cleanly to Obsidian and Daylight modes.
struct StripePattern: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let baseColor = colorScheme == .dark ? Color(hex: "#1E2433") : Color(hex: "#E2E8F0")
        let stripeColor = colorScheme == .dark ? Color(hex: "#141925") : Color(hex: "#D5DFEC")
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(baseColor))
            let stripeWidth: CGFloat = 8
            var x: CGFloat = -size.height
            while x < size.width {
                var path = Path()
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                path.addLine(to: CGPoint(x: x + size.height + stripeWidth, y: 0))
                path.addLine(to: CGPoint(x: x + stripeWidth, y: size.height))
                path.closeSubpath()
                context.fill(path, with: .color(stripeColor))
                x += stripeWidth * 2
            }
        }
    }
}

struct StatusDot: View {
    var state: PrinterState
    var size: CGFloat = 7

    var body: some View {
        Circle()
            .fill(state.color)
            .frame(width: size, height: size)
            .modifier(PulseEffect(active: state.pulses))
    }
}

struct PulseEffect: ViewModifier {
    var active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animate = false

    func body(content: Content) -> some View {
        content
            .overlay(
                Circle()
                    .stroke(NCColor.statusPrinting, lineWidth: 2)
                    .scaleEffect(animate ? 2.2 : 1)
                    .opacity(active && !reduceMotion ? (animate ? 0 : 0.6) : 0)
            )
            .onChange(of: active && !reduceMotion, initial: true) { _, shouldPulse in
                if shouldPulse {
                    animate = false
                    withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) {
                        animate = true
                    }
                } else {
                    withAnimation(.linear(duration: 0)) {
                        animate = false
                    }
                }
            }
    }
}

struct LiveBadge: View {
    var dotSize: CGFloat = 5.5
    var fontSize: CGFloat = 8.5
    var horizontalPadding: CGFloat = 7
    var verticalPadding: CGFloat = 3.5

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(NCColor.statusPrinting)
                .frame(width: dotSize, height: dotSize)
                .modifier(PulseEffect(active: true))
            Text("LIVE")
                .ncFont(size: fontSize, weight: .bold, relativeTo: .caption2)
                .foregroundStyle(.white)
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)
        .background(Capsule().fill(Color.black.opacity(0.45)))
        .glassEffect(.regular, in: .capsule)
    }
}

/// Shown above Monitor/Inventory content whenever `AppStore.isShowingDemoData` — the sample
/// printers and spools look exactly like real ones, so without this a first-run user (or App
/// Review) has no way to tell they aren't looking at their own farm. The whole card is the button
/// that takes them to Settings to connect a server.
struct DemoDataBanner: View {
    var connectionStatus: ConnectionStatus
    var action: () -> Void

    private var message: String {
        if case .failed = connectionStatus {
            return String(localized: "Couldn't reach your server, so NozzleCast is showing sample printers and spools. Check your server in Settings.", comment: "Demo data banner: configured server failed to connect")
        }
        return String(localized: "These printers and spools are samples. Connect your server in Settings to see your own.", comment: "Demo data banner: no server configured")
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(NCColor.statusWarning)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Demo Data", comment: "Demo data banner title")
                        .ncFont(size: 15, weight: .semibold, relativeTo: .subheadline)
                        .foregroundStyle(NCColor.textPrimary)
                    Text(message)
                        .ncFont(size: 13, relativeTo: .footnote)
                        .foregroundStyle(NCColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Open Settings", comment: "Demo data banner button")
                        .ncFont(size: 13, weight: .semibold, relativeTo: .footnote)
                        .foregroundStyle(NCColor.accentLight)
                        .padding(.top, 3)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: 20, tint: NCColor.statusWarning, interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Opens Settings to connect your server", comment: "Demo data banner accessibility hint"))
    }
}

/// Shown above Monitor/Inventory while a configured server can't be reached — the data below it
/// (if any) is the last successful refresh, kept on screen rather than swapped for sample data.
/// Tapping it opens Settings, same as `DemoDataBanner`.
struct ServerUnreachableBanner: View {
    var message: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(NCColor.statusWarning)
                Text(message)
                    .ncFont(size: 13, relativeTo: .footnote)
                    .foregroundStyle(NCColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: 20, tint: NCColor.statusWarning, interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Opens Settings to check your server", comment: "Server unreachable banner accessibility hint"))
    }
}

/// Small rounded status badge — wifi strength, firmware version, warning count, etc.
struct InfoPill: View {
    var icon: String
    var text: String
    var tint: Color = NCColor.textSecondary

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
            Text(text)
                .ncFont(size: 11.5, weight: .medium, relativeTo: .caption)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
        .background(Capsule().fill(NCColor.surfaceSubtle))
        .overlay(Capsule().strokeBorder(NCColor.cardBorder.opacity(0.45), lineWidth: 0.75))
    }
}

struct NozzleRackChip: View {
    var slot: NozzleRackSlot
    var slotNumber: Int? = nil

    private var displayNumber: Int { slotNumber ?? (slot.id + 1) }

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(slot.filamentColorHex.map { Color(hex: $0) } ?? NCColor.well)
                if slot.isEmpty {
                    Text("—")
                        .ncFont(size: 12, weight: .semibold, relativeTo: .footnote)
                        .foregroundStyle(NCColor.textTertiary)
                } else {
                    Text(slot.diameter)
                        .ncFont(size: 11, weight: .bold, relativeTo: .caption2)
                        .foregroundStyle(
                            (slot.filamentColorHex.map { Color(hex: $0).isLight } ?? false) ? .black.opacity(0.7) : .white
                        )
                }
            }
            .frame(width: 40, height: 40)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(NCColor.cardBorder.opacity(0.4), lineWidth: 0.75))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            slot.isEmpty
                ? Text("Nozzle slot \(displayNumber), empty", comment: "Accessibility label for an empty nozzle rack slot")
                : Text("Nozzle slot \(displayNumber), \(slot.diameter)", comment: "Accessibility label for a populated nozzle rack slot")
        )
    }
}

struct FilterChip: View {
    var title: String
    var isActive: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .ncFont(size: 13, weight: .semibold, relativeTo: .footnote)
                .foregroundStyle(isActive ? NCColor.onAccent : NCColor.textSecondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background {
                    if isActive {
                        Capsule().fill(NCColor.accent)
                    }
                }
                .glassEffect(isActive ? .regular.tint(NCColor.accent).interactive() : .regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
    }
}

struct GlassIconButton: View {
    var systemName: String
    var size: CGFloat = 38
    var tint: Color? = nil
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Circle().fill(Color.black.opacity(0.32)))
                .glassEffect(
                    tint.map { .regular.tint($0.opacity(0.35)).interactive() } ?? .regular.interactive(),
                    in: .circle
                )
        }
        .buttonStyle(.plain)
    }
}

/// Detached floating Liquid Glass Scan orb placed in the thumb zone across Monitor, Prints,
/// and Filament so spool scanning is one tap away without occupying a 5th navigation tab.
struct ScanOrbButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(NCColor.accent)
                .frame(width: 54, height: 54)
                .glassEffect(.regular.tint(NCColor.accent.opacity(0.18)).interactive(), in: .circle)
                .overlay(
                    Circle()
                        .strokeBorder(NCColor.accent.opacity(0.35), lineWidth: 0.75)
                        .allowsHitTesting(false)
                )
                .shadow(color: Color.black.opacity(0.24), radius: 14, y: 6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Scan filament", comment: "Accessibility label for the floating Scan orb"))
        .accessibilityHint(Text("Opens the filament barcode, label, and SpoolBuddy scanner", comment: "Accessibility hint for the floating Scan orb"))
    }
}

/// Crisp circular progress or thermal ring used in Bento printer tiles and thermal telemetry cards.
struct RadialProgressRing: View {
    var progress: Double
    var tint: Color
    var size: CGFloat = 46
    var lineWidth: CGFloat = 4.5
    var label: String

    var body: some View {
        let clamped = max(0, min(1, progress))
        ZStack {
            Circle()
                .stroke(NCColor.surfaceSubtle, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(label)
                .ncFont(size: size * 0.25, weight: .bold, relativeTo: .caption2)
                .monospacedDigit()
                .foregroundStyle(NCColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(width: size, height: size)
    }
}

struct ControlButton: View {
    var systemName: String
    var label: String
    var isActive: Bool = false
    var isDestructiveHint: Bool = false
    var accentTint: Color? = nil
    var action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    private var effectiveTint: Color? {
        if isDestructiveHint { return NCColor.destructive }
        if let accentTint { return accentTint }
        if isActive { return NCColor.accent }
        return nil
    }

    private var iconTint: Color {
        effectiveTint ?? NCColor.textPrimary
    }

    private var labelColor: Color {
        if isDestructiveHint { return NCColor.destructive }
        if let accentTint { return accentTint }
        if isActive { return NCColor.accentLight }
        return NCColor.textSecondary
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 9) {
                let baseGlass: Glass = if let effectiveTint {
                    .regular.tint(effectiveTint.opacity(isDestructiveHint ? 0.18 : 0.28))
                } else {
                    .regular
                }
                Image(systemName: systemName)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(iconTint)
                    .opacity(isEnabled ? 1 : 0.35)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .glassEffect(
                        isEnabled ? baseGlass.interactive() : baseGlass,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(
                                effectiveTint?.opacity(isDestructiveHint ? 0.45 : 0.6) ?? NCColor.cardBorder.opacity(0.6),
                                lineWidth: effectiveTint != nil ? 1.15 : 0.75
                            )
                            .allowsHitTesting(false)
                    )
                Text(label)
                    .ncFont(size: 11.5, weight: .medium, relativeTo: .caption2)
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
                    .opacity(isEnabled ? 1 : 0.35)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Printer product photo when a known asset exists, otherwise a generic glyph.
struct PrinterThumbnailImage: View {
    var assetName: String?

    var body: some View {
        if let assetName {
            Image(assetName)
                .resizable()
                .aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: "printer.fill")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(NCColor.textTertiary)
                .padding(6)
        }
    }
}

struct ProgressBar: View {
    var progress: Double
    var height: CGFloat = 5
    var tint: Color = NCColor.accent
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let clamped = max(0, min(1, progress))
        let outlineColor = tint.barOutlineColor(for: colorScheme)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(outlineColor != nil && colorScheme == .dark ? Color.white.opacity(0.14) : NCColor.surfaceSubtle)
                if clamped > 0 {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [tint, tint.opacity(outlineColor != nil ? 0.96 : 0.82)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .overlay {
                            if let outlineColor {
                                Capsule().strokeBorder(outlineColor, lineWidth: 0.75)
                            }
                        }
                        .frame(width: geo.size.width * clamped)
                }
            }
        }
        .frame(height: height)
    }
}

#Preview("AMSSlotCard") {
    let spools = MockData.makeSpools()
    HStack(spacing: 8) {
        AMSSlotCard(spool: spools[0], slotIndex: 0, isActive: true)
        AMSSlotCard(spool: spools[1], slotIndex: 1)
        AMSSlotCard(spool: nil, slotIndex: 2)
        AMSSlotCard(
            spool: nil, slotIndex: 3,
            tray: AMSTray(amsIndex: 0, trayIndex: 3, spoolID: nil, isLoaded: true,
                          rawColorHex: "#FF5733", rawMaterialLabel: "PLA")
        )
    }
    .padding()
    .background(.black)
    .environment(AppStore(config: BambuddyConfig()))
}

#Preview("StatusDot") {
    HStack(spacing: 16) {
        ForEach(PrinterState.allCases, id: \.self) { state in
            VStack(spacing: 6) {
                StatusDot(state: state, size: 10)
                Text(state.rawValue)
                    .font(.caption2)
                    .foregroundStyle(.white)
            }
        }
    }
    .padding()
    .background(.black)
}

#Preview("InfoPill") {
    HStack {
        InfoPill(icon: "wifi", text: "-62 dBm")
        InfoPill(icon: "clock", text: "1h 12m")
        InfoPill(icon: "exclamationmark.triangle", text: "2 warnings", tint: .yellow)
    }
    .padding()
    .background(.black)
}

#Preview("ControlButton") {
    HStack(spacing: 20) {
        ControlButton(systemName: "pause.fill", label: "Pause", action: {})
        ControlButton(systemName: "stop.fill", label: "Stop", isDestructiveHint: true, action: {})
        ControlButton(systemName: "lightbulb.fill", label: "Light", isActive: true, action: {})
    }
    .padding()
    .background(.black)
}

#Preview("ProgressBar") {
    VStack(spacing: 12) {
        ProgressBar(progress: 0.64)
        ProgressBar(progress: 0.31)
        ProgressBar(progress: 1.0)
    }
    .padding()
    .frame(width: 300)
    .background(.black)
}
