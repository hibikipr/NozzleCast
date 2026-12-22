import ActivityKit
import WidgetKit
import SwiftUI
import CoreGraphics
import ImageIO
import NozzleCastShared

/// v2.0 interactive accent (sky-cyan) matching `NCColor.accent`.
let accent = WidgetPalette.accent
/// `NCColor.accentLight`: accent-coloured text and highlights.
let accentLight = WidgetPalette.accentLight
/// Semantic live printing telemetry (emerald) matching `NCColor.statusPrinting`.
let printingTint = WidgetPalette.statusPrinting
/// Semantic warning/paused telemetry (amber) matching `NCColor.statusWarning`.
let warningTint = WidgetPalette.statusWarning
/// Semantic error telemetry (rose) matching `NCColor.statusError`.
let errorTint = WidgetPalette.statusError

/// Evaluates its content at init time; if construction throws the section renders as
/// EmptyView so every other section in the widget can still appear.
struct SafeSection: View {
    private let _body: AnyView

    init<Content: View>(@ViewBuilder _ content: () throws -> Content) {
        _body = (try? AnyView(content())) ?? AnyView(EmptyView())
    }

    var body: some View { _body }
}

/// The cover as the tile draws it: the image, its shape, and the backdrop it was flattened onto
/// (so the tile around it can match).
struct CoverArt {
    var image: Image
    /// Width over height.
    var aspectRatio: CGFloat
    var backdrop: Color
    var backdropIsLight: Bool
}

/// The sharp copy the app saved for this printer's job if there is one, else the small
/// `coverImage` from the content-state.
func coverArt(
    _ attributes: PrintActivityAttributes,
    _ state: PrintActivityAttributes.ContentState,
    maxPixelSize: CGFloat? = nil
) -> CoverArt? {
    coverArt(
        printerID: attributes.printerID,
        jobName: state.jobName,
        fallback: state.coverImage,
        maxPixelSize: maxPixelSize
    )
}

/// The saved cover for a printer's job, or `fallback` (a content-state's small cover) when none is saved.
func coverArt(
    printerID: String,
    jobName: String?,
    fallback: Data? = nil,
    maxPixelSize: CGFloat? = nil
) -> CoverArt? {
    let loaded = LiveActivityCoverStore.loadCover(printerID: printerID, jobName: jobName)
        ?? fallback.map { LiveActivityCoverStore.LoadedCover(data: $0, backdropIsLight: nil) }
    guard let loaded,
          let source = CGImageSourceCreateWithData(loaded.data as CFData, nil)
    else { return nil }

    let cgImage: CGImage?
    if let maxPixelSize {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int(maxPixelSize.rounded(.up))),
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    } else {
        cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    guard let cgImage, cgImage.width > 0, cgImage.height > 0 else { return nil }

    let backdrop: CoverImageProcessing.RGB
    if let backdropIsLight = loaded.backdropIsLight {
        backdrop = backdropIsLight ? CoverImageProcessing.backdropLight : CoverImageProcessing.backdropDark
    } else {
        backdrop = CoverImageProcessing.backdrop(of: cgImage)
    }
    return CoverArt(
        image: Image(decorative: cgImage, scale: 1.0),
        aspectRatio: CGFloat(cgImage.width) / CGFloat(cgImage.height),
        backdrop: Color(red: Double(backdrop.red) / 255, green: Double(backdrop.green) / 255, blue: Double(backdrop.blue) / 255),
        backdropIsLight: backdrop == CoverImageProcessing.backdropLight
    )
}

/// How much of the model has been printed: layers when the printer reports them, overall % otherwise.
func buildFraction(_ state: PrintActivityAttributes.ContentState) -> Double {
    if let current = state.currentLayer, let total = state.totalLayers, total > 0 {
        return min(max(Double(current) / Double(total), 0), 1)
    }
    return min(max(state.progress, 0), 1)
}

/// Semantic tint for a Live Activity content state.
func semanticTint(for state: PrintActivityAttributes.ContentState) -> Color {
    WidgetPalette.statusColor(stateLabel: state.stateLabel, issueSeverity: state.issueSeverity)
}

/// The sliced-plate cover, drawn greyed out and refilled in colour from the bottom up to the
/// current layer.
struct BuildUpThumbnail: View {
    var cover: CoverArt?
    var fraction: Double
    var width: CGFloat
    var height: CGFloat
    var cornerRadius: CGFloat
    var showsBuildUp = true
    var edgeColor: Color = printingTint
    var isOnDarkSurface = true

    private static let insetRatio: CGFloat = 0.08

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        ZStack {
            if let cover {
                shape.fill(cover.backdrop)
                model(cover)
            } else {
                shape.fill(isOnDarkSurface ? Color.white.opacity(0.08) : WidgetPalette.surfaceSubtle)
                Image(systemName: "printer.fill")
                    .font(.system(size: min(width, height) * 0.44))
                    .foregroundStyle(isOnDarkSurface ? Color(hex: "#38BDF8") : accent)
            }
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                isOnDarkSurface ? Color.white.opacity(0.10) : WidgetPalette.divider,
                lineWidth: 0.5
            )
        )
        .animation(.smooth(duration: 1.1), value: fraction)
    }

    @ViewBuilder
    private func model(_ cover: CoverArt) -> some View {
        let inset = min(width, height) * Self.insetRatio
        let boxWidth = width - inset * 2, boxHeight = height - inset * 2
        let fitsWidth = cover.aspectRatio > boxWidth / boxHeight
        let modelWidth = fitsWidth ? boxWidth : boxHeight * cover.aspectRatio
        let modelHeight = fitsWidth ? boxWidth / cover.aspectRatio : boxHeight
        let filled = modelHeight * (showsBuildUp ? fraction : 1)

        if !showsBuildUp {
            cover.image
                .resizable()
                .interpolation(.high)
                .widgetAccentedRenderingMode(.fullColor)
                .frame(width: modelWidth, height: modelHeight)
        } else {
            ZStack(alignment: .bottom) {
                cover.image
                    .resizable()
                    .interpolation(.high)
                    .widgetAccentedRenderingMode(.fullColor)
                    .frame(width: modelWidth, height: modelHeight)
                    .grayscale(1)
                    .opacity(cover.backdropIsLight ? 0.4 : 0.32)
                cover.image
                    .resizable()
                    .interpolation(.high)
                    .widgetAccentedRenderingMode(.fullColor)
                    .frame(width: modelWidth, height: modelHeight)
                    .mask(alignment: .bottom) {
                        Rectangle().frame(height: filled)
                    }
                if showsBuildUp, fraction > 0, fraction < 1 {
                    Capsule()
                        .fill(edgeColor)
                        .frame(width: modelWidth + 4, height: 2)
                        .shadow(color: edgeColor.opacity(0.85), radius: 4)
                        .offset(y: -filled + 1)
                }
            }
            .frame(width: modelWidth, height: modelHeight)
        }
    }
}

/// Small colored count badge for qualifying HMS issues (error = rose, warning = amber).
@MainActor
@ViewBuilder
func issueBadge(_ state: PrintActivityAttributes.ContentState) -> some View {
    if let severity = state.issueSeverity, let count = state.issueCount, count > 0 {
        let color: Color = severity == "error" ? Color(hex: "#F43F5E") : Color(hex: "#F59E0B")
        Text("\(count)")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white)
            .frame(minWidth: 15, minHeight: 15)
            .background(Circle().fill(color))
            .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 1))
            .widgetAccentable()
    }
}

struct TelemetryChip: View {
    var icon: String
    var text: String
    var isOnDarkSurface: Bool = true

    var body: some View {
        HStack(spacing: 3.5) {
            Image(systemName: icon).font(.system(size: 8.5, weight: .semibold))
            Text(text).font(.system(size: 10, weight: .semibold)).monospacedDigit()
        }
        .foregroundStyle(isOnDarkSurface ? Color.white.opacity(0.84) : WidgetPalette.textSecondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            Capsule().fill(isOnDarkSurface ? Color.white.opacity(0.11) : WidgetPalette.surfaceSubtle)
        )
        .overlay(
            Capsule().strokeBorder(
                isOnDarkSurface ? Color.white.opacity(0.08) : WidgetPalette.divider,
                lineWidth: 0.5
            )
        )
    }
}

/// Nozzle and bed chips — adaptive for Home Screen widgets and dark for Live Activity surfaces.
@ViewBuilder
func temperatureChips(_ state: PrintActivityAttributes.ContentState, isOnDarkSurface: Bool = true) -> some View {
    HStack(spacing: 5) {
        if let left = state.nozzleTempC, let right = state.rightNozzleTempC {
            TelemetryChip(icon: "flame.fill", text: "L \(left)°", isOnDarkSurface: isOnDarkSurface)
            TelemetryChip(icon: "flame.fill", text: "R \(right)°", isOnDarkSurface: isOnDarkSurface)
        } else if let nozzle = state.nozzleTempC {
            TelemetryChip(icon: "flame.fill", text: "\(nozzle)°", isOnDarkSurface: isOnDarkSurface)
        }
        if let bed = state.bedTempC {
            TelemetryChip(icon: "square.stack", text: "\(bed)°", isOnDarkSurface: isOnDarkSurface)
        }
    }
}

/// The printer's actual last-reported progress.
struct LiveProgressText: View {
    var state: PrintActivityAttributes.ContentState

    var body: some View {
        Text(state.progress, format: .percent.precision(.fractionLength(0)))
            .fontWeight(.bold)
            .monospacedDigit()
            .contentTransition(.numericText(value: state.progress))
            .animation(.smooth, value: state.progress)
    }
}

/// "82/128" beside a layers icon, rolling to each new value on update.
@ViewBuilder
func layerCounter(_ state: PrintActivityAttributes.ContentState) -> some View {
    if let current = state.currentLayer, let total = state.totalLayers {
        HStack(spacing: 0) {
            Image(systemName: "square.3.layers.3d")
                .padding(.trailing, 3)
            Text("\(current)")
                .contentTransition(.numericText(value: Double(current)))
                .animation(.smooth, value: current)
            Text("/\(total)")
        }
        .monospacedDigit()
    }
}

/// The main app's bundle, two levels up from this extension's (`NozzleCast.app/PlugIns/…appex`).
let appBundle: Bundle = {
    let url = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
    return Bundle(url: url) ?? .main
}()

/// States where the time remaining stops counting down.
let stoppedStateLabels: Set<String> = [
    "Paused", "Complete", "Failed", "Cancelled", "Stopped", "Disconnected", "Offline",
    String(localized: "Paused", bundle: appBundle, comment: "Live Activity status"),
]

/// The end date to count down to, or nil when a ticking countdown would lie.
func countdownEnd(_ state: PrintActivityAttributes.ContentState, at referenceDate: Date = .now) -> Date? {
    guard let end = state.estimatedEndAt,
          end > referenceDate,
          end > state.startedAt,
          state.progress < 1,
          !stoppedStateLabels.contains(state.stateLabel)
    else { return nil }
    return end
}

/// Time remaining, ticking on-device between pushes.
struct Countdown: View {
    var state: PrintActivityAttributes.ContentState
    var compact = false
    var referenceDate: Date = .now
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    var body: some View {
        if let end = countdownEnd(state, at: referenceDate), compact {
            let minutes = max(1, Int((end.timeIntervalSince(referenceDate) / 60).rounded(.up)))
            Text(
                Duration.seconds(Double(minutes) * 60)
                    .formatted(.units(allowed: [.hours, .minutes], width: .narrow))
            )
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
        } else if let end = countdownEnd(state, at: referenceDate) {
            Text(
                .currentDate,
                format: .timer(
                    countingDownIn: state.startedAt..<end,
                    maxPrecision: isLuminanceReduced ? .seconds(60) : .seconds(1)
                )
            )
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        } else {
            Text(state.stateLabel)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
    }
}

/// The job name, swapped for Bambuddy's stage detail while there is one.
struct JobSubtitle: View {
    var state: PrintActivityAttributes.ContentState
    var font: Font
    var isOnDarkSurface: Bool = true

    var body: some View {
        let isStage = state.stageDetail != nil
        if let text = state.stageDetail ?? state.jobName {
            Text(text)
                .font(font)
                .fontWeight(isStage ? .semibold : .regular)
                .foregroundStyle(
                    isStage
                        ? (isOnDarkSurface ? Color(hex: "#7DD3FC") : accentLight)
                        : (isOnDarkSurface ? Color.white.opacity(0.72) : WidgetPalette.textSecondary)
                )
                .lineLimit(1)
                .truncationMode(.middle)
                .id(text)
                .transition(.push(from: .bottom))
                .animation(.smooth, value: text)
        }
    }
}

/// Progress as 20 segments, tinted semantically (emerald printing, amber paused, rose error).
struct SegmentedProgress: View {
    var progress: Double
    var height: CGFloat
    var spacing: CGFloat
    var fillColor: Color = Color(hex: "#10B981")
    var trackColor: Color = Color.white.opacity(0.14)

    private static let segmentCount = 20

    var body: some View {
        let filled = Int((min(max(progress, 0), 1) * Double(Self.segmentCount)).rounded())
        HStack(spacing: spacing) {
            ForEach(0..<Self.segmentCount, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(index < filled ? fillColor : trackColor)
                    .frame(height: height)
            }
        }
        .widgetAccentable()
        .animation(.easeInOut(duration: 0.6), value: filled)
    }
}

extension Color {
    nonisolated init(hex: String) {
        var s = hex.trimmingCharacters(in: .alphanumerics.inverted)
        if s.count == 6 { s = "FF" + s }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let a = Double((v >> 24) & 0xFF) / 255
        let r = Double((v >> 16) & 0xFF) / 255
        let g = Double((v >> 8) & 0xFF) / 255
        let b = Double(v & 0xFF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}
