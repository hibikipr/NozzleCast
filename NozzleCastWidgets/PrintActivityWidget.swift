import ActivityKit
import WidgetKit
import SwiftUI
import CoreGraphics
import ImageIO
import NozzleCastShared

private func deepLinkURL(for attributes: PrintActivityAttributes) -> URL? {
    URL(string: "nozzlecast://printer/\(attributes.printerID)")
}

private func cameraDeepLinkURL(for attributes: PrintActivityAttributes) -> URL? {
    URL(string: "nozzlecast://camera/\(attributes.printerID)")
}

struct PrintActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PrintActivityAttributes.self) { context in
            PrintActivityBannerView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(Color(hex: "#0B0D12").opacity(0.86))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(deepLinkURL(for: context.attributes))
        } dynamicIsland: { context in
            let statusColor = semanticTint(for: context.state)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    SafeSection {
                        BuildUpThumbnail(
                            cover: coverArt(context.attributes, context.state, maxPixelSize: 240),
                            fraction: buildFraction(context.state),
                            width: 52, height: 52, cornerRadius: 14,
                            edgeColor: statusColor
                        )
                        .overlay(alignment: .topTrailing) {
                            issueBadge(context.state).padding(-3)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    SafeSection {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(context.attributes.printerName)
                                .font(.headline)
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            JobSubtitle(state: context.state, font: .caption)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    SafeSection {
                        VStack(alignment: .trailing, spacing: 2) {
                            Countdown(state: context.state)
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 100, alignment: .trailing)
                            LiveProgressText(state: context.state)
                                .font(.caption2)
                                .foregroundStyle(statusColor)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    SafeSection {
                        VStack(alignment: .leading, spacing: 8) {
                            SegmentedProgress(
                                progress: context.state.progress,
                                height: 8,
                                spacing: 3,
                                fillColor: statusColor
                            )
                            HStack(spacing: 8) {
                                layerCounter(context.state)
                                Spacer(minLength: 4)
                                if countdownEnd(context.state) != nil, let end = context.state.estimatedEndAt {
                                    HStack(spacing: 3) {
                                        Image(systemName: "stopwatch")
                                        Text(end, style: .time)
                                    }
                                }
                                if let cameraURL = cameraDeepLinkURL(for: context.attributes) {
                                    Link(destination: cameraURL) {
                                        Image(systemName: "video.fill")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(Color(hex: "#7DD3FC"))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(Capsule().fill(Color.white.opacity(0.12)))
                                    }
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.72))
                        }
                        .padding(.horizontal, 8)
                    }
                }
            } compactLeading: {
                SafeSection {
                    BuildUpThumbnail(
                        cover: coverArt(context.attributes, context.state, maxPixelSize: 66),
                        fraction: buildFraction(context.state),
                        width: 22, height: 22, cornerRadius: 6, showsBuildUp: false
                    )
                }
            } compactTrailing: {
                SafeSection {
                    if countdownEnd(context.state) != nil {
                        Countdown(state: context.state, compact: true)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(statusColor)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 42, alignment: .trailing)
                    } else {
                        LiveProgressText(state: context.state)
                            .font(.caption2)
                            .foregroundStyle(statusColor)
                    }
                }
            } minimal: {
                SafeSection {
                    BuildUpThumbnail(
                        cover: coverArt(context.attributes, context.state, maxPixelSize: 66),
                        fraction: buildFraction(context.state),
                        width: 22, height: 22, cornerRadius: 6, showsBuildUp: false
                    )
                }
            }
        }
        .supplementalActivityFamilies([.small])
    }
}

private struct PrintActivityBannerView: View {
    var attributes: PrintActivityAttributes
    var state: PrintActivityAttributes.ContentState

    @Environment(\.activityFamily) private var activityFamily

    var body: some View {
        if activityFamily == .small {
            WatchSmartStackView(attributes: attributes, state: state)
        } else {
            LockScreenView(attributes: attributes, state: state)
        }
    }
}

/// Compact Apple Watch Smart Stack layout (`.supplementalActivityFamilies([.small])`).
private struct WatchSmartStackView: View {
    var attributes: PrintActivityAttributes
    var state: PrintActivityAttributes.ContentState

    var body: some View {
        let statusColor = semanticTint(for: state)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                SafeSection {
                    BuildUpThumbnail(
                        cover: coverArt(attributes, state, maxPixelSize: 96),
                        fraction: buildFraction(state),
                        width: 38, height: 38, cornerRadius: 10,
                        edgeColor: statusColor
                    )
                    .overlay(alignment: .topTrailing) {
                        issueBadge(state).padding(-2)
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(attributes.printerName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    SafeSection {
                        Countdown(state: state, compact: true)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(statusColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                Spacer(minLength: 0)
            }
            SafeSection {
                SegmentedProgress(
                    progress: state.progress,
                    height: 5,
                    spacing: 2,
                    fillColor: statusColor
                )
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }
}

private struct LockScreenView: View {
    var attributes: PrintActivityAttributes
    var state: PrintActivityAttributes.ContentState

    var body: some View {
        let statusColor = semanticTint(for: state)
        HStack(alignment: .top, spacing: 14) {
            SafeSection {
                BuildUpThumbnail(
                    cover: coverArt(attributes, state, maxPixelSize: 240),
                    fraction: buildFraction(state),
                    width: 96, height: 128, cornerRadius: 16,
                    edgeColor: statusColor
                )
                .overlay(alignment: .topTrailing) {
                    issueBadge(state).padding(-3)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                SafeSection {
                    HStack {
                        Text(attributes.printerName)
                            .font(.headline)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer()
                        LiveProgressText(state: state)
                            .font(.caption)
                            .foregroundStyle(statusColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(statusColor.opacity(0.20)))
                            .overlay(Capsule().strokeBorder(statusColor.opacity(0.32), lineWidth: 0.5))
                            .widgetAccentable()
                    }
                }
                SafeSection {
                    JobSubtitle(state: state, font: .caption)
                }
                SafeSection {
                    Countdown(state: state)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.white)
                }
                SafeSection {
                    HStack {
                        if countdownEnd(state) != nil, let end = state.estimatedEndAt {
                            HStack(spacing: 3) {
                                Image(systemName: "stopwatch")
                                Text(end, style: .time)
                            }
                        }
                        Spacer()
                        layerCounter(state)
                    }
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.72))
                }
                SafeSection {
                    SegmentedProgress(
                        progress: state.progress,
                        height: 7,
                        spacing: 2,
                        fillColor: statusColor
                    )
                }
                SafeSection {
                    temperatureChips(state)
                }
            }
        }
        .padding(14)
    }
}

#Preview("Lock Screen", as: .content, using: PrintActivityAttributes(printerID: "mock-workshop-x1c", printerName: "Workshop X1C")) {
    PrintActivityWidget()
} contentStates: {
    PrintActivityAttributes.ContentState(
        progress: 0.64,
        stateLabel: "Printing",
        jobName: "Articulated_Dragon_v2.3.mf",
        startedAt: .now - 3600,
        estimatedEndAt: .now + 4320,
        currentLayer: 82,
        totalLayers: 128,
        nozzleTempC: 245,
        bedTempC: 60
    )
    PrintActivityAttributes.ContentState(
        progress: 0.31,
        stateLabel: "Paused",
        jobName: "Vase_Mode_Twist.mf",
        startedAt: .now - 1800,
        estimatedEndAt: .now + 8700,
        nozzleTempC: 220,
        bedTempC: 55,
        issueSeverity: "warning",
        issueCount: 1
    )
}

#Preview("Dynamic Island – Expanded", as: .dynamicIsland(.expanded), using: PrintActivityAttributes(printerID: "mock-workshop-x1c", printerName: "Workshop X1C")) {
    PrintActivityWidget()
} contentStates: {
    PrintActivityAttributes.ContentState(
        progress: 0.64,
        stateLabel: "Printing",
        jobName: "Articulated_Dragon_v2.3.mf",
        startedAt: .now - 3600,
        estimatedEndAt: .now + 4320,
        currentLayer: 82,
        totalLayers: 128,
        nozzleTempC: 245,
        bedTempC: 60
    )
}

#Preview("Dynamic Island – Compact", as: .dynamicIsland(.compact), using: PrintActivityAttributes(printerID: "mock-workshop-x1c", printerName: "Workshop X1C")) {
    PrintActivityWidget()
} contentStates: {
    PrintActivityAttributes.ContentState(
        progress: 0.64,
        stateLabel: "Printing",
        jobName: "Articulated_Dragon_v2.3.mf",
        startedAt: .now - 3600,
        estimatedEndAt: .now + 4320,
        nozzleTempC: 245,
        bedTempC: 60
    )
}
