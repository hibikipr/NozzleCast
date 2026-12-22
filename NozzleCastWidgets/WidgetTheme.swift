import SwiftUI
import UIKit
import WidgetKit
import NozzleCastShared

// MARK: - Adaptive v2.0 Liquid Glass Palette

/// Dynamic colors matching `NozzleCast/DesignSystem.swift` for Obsidian Dark and Daylight Frost.
/// Marked `nonisolated` because SwiftUI/QuartzCore may evaluate dynamic `UIColor` trait closures
/// off the main actor during background widget rendering.
nonisolated enum WidgetPalette {
    static let canvasTop = Color.adaptiveHex(dark: "#0E121B", light: "#F4F7FC")
    static let canvasBottom = Color.adaptiveHex(dark: "#090B10", light: "#E6EDF7")

    static let surfaceSubtle = Color.adaptive(
        dark: UIColor.white.withAlphaComponent(0.09),
        light: UIColor(Color(hex: "#0F172A")).withAlphaComponent(0.06)
    )
    static let divider = Color.adaptive(
        dark: UIColor.white.withAlphaComponent(0.10),
        light: UIColor(Color(hex: "#0F172A")).withAlphaComponent(0.10)
    )
    static let track = Color.adaptive(
        dark: UIColor.white.withAlphaComponent(0.12),
        light: UIColor(Color(hex: "#0F172A")).withAlphaComponent(0.10)
    )
    static let trackHighContrastDark = Color.white.opacity(0.18)

    static let textPrimary = Color.adaptive(
        dark: .white,
        light: UIColor(Color(hex: "#0F172A"))
    )
    static let textSecondary = Color.adaptive(
        dark: UIColor(red: 235.0 / 255, green: 240.0 / 255, blue: 255.0 / 255, alpha: 0.70),
        light: UIColor(red: 15.0 / 255, green: 23.0 / 255, blue: 42.0 / 255, alpha: 0.64)
    )
    static let textTertiary = Color.adaptive(
        dark: UIColor(red: 235.0 / 255, green: 240.0 / 255, blue: 255.0 / 255, alpha: 0.46),
        light: UIColor(red: 15.0 / 255, green: 23.0 / 255, blue: 42.0 / 255, alpha: 0.46)
    )

    /// Interactive control accent (luminous sky-cyan), distinct from emerald live printing telemetry.
    static let accent = Color.adaptiveHex(dark: "#38BDF8", light: "#0284C7")
    static let accentLight = Color.adaptiveHex(dark: "#7DD3FC", light: "#0369A1")

    /// Semantic telemetry channels matching v2.0 `NCColor`.
    static let statusPrinting = Color.adaptiveHex(dark: "#10B981", light: "#059669")
    static let statusWarning = Color.adaptiveHex(dark: "#F59E0B", light: "#D97706")
    static let statusError = Color.adaptiveHex(dark: "#F43F5E", light: "#E11D48")
    static let statusOffline = Color(hex: "#64748B")

    /// Crisp hairline stroke for remaining-percentage bars whose fill sits very close to the track
    /// brightness (dark charcoal/black in dark mode or near-white in light mode).
    static func barOutlineColor(hex: String?, colorScheme: ColorScheme) -> Color? {
        guard let luminance = SwatchContrast.relativeLuminance(hex: hex) else { return nil }
        if colorScheme == .dark && luminance < 0.16 {
            return Color.white.opacity(0.38)
        }
        if colorScheme == .light && luminance > 0.80 {
            return Color(hex: "#0F172A").opacity(0.24)
        }
        return nil
    }

    static func trackColor(forHex hex: String?, colorScheme: ColorScheme) -> Color {
        if colorScheme == .dark, let lum = SwatchContrast.relativeLuminance(hex: hex), lum < 0.16 {
            return trackHighContrastDark
        }
        return track
    }

    /// Semantic status tint for a print state / issue severity.
    static func statusColor(
        stateLabel: String,
        isOffline: Bool = false,
        issueSeverity: String? = nil
    ) -> Color {
        if issueSeverity == "error" { return statusError }
        if issueSeverity == "warning" { return statusWarning }
        if isOffline { return statusOffline }
        let lower = stateLabel.lowercased()
        if lower.contains("pause") || lower.contains("preheat") || lower.contains("soak") {
            return statusWarning
        }
        if lower.contains("fail") || lower.contains("error") {
            return statusError
        }
        if lower.contains("print") || lower.contains("running") || lower.contains("prepar") {
            return statusPrinting
        }
        return accent
    }
}

private extension Color {
    nonisolated static func adaptive(dark: UIColor, light: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }

    nonisolated static func adaptiveHex(dark: String, darkAlpha: CGFloat = 1, light: String, lightAlpha: CGFloat = 1) -> Color {
        adaptive(
            dark: UIColor(Color(hex: dark)).withAlphaComponent(darkAlpha),
            light: UIColor(Color(hex: light)).withAlphaComponent(lightAlpha)
        )
    }
}

// MARK: - Container Background (Obsidian / Daylight / Clear / StandBy)

/// Renders the v2.0 Liquid Glass-inspired ambient surface in `.fullColor` mode, and yields to a
/// transparent background in `.accented` (iOS 26 Clear/Tinted) or when the system hides the
/// container background (StandBy, Lock Screen).
struct WidgetBackgroundView: View {
    var ambientTint: Color = WidgetPalette.accent

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.showsWidgetContainerBackground) private var showsContainerBackground

    var body: some View {
        if !showsContainerBackground || renderingMode == .accented {
            Color.clear
        } else {
            ZStack {
                LinearGradient(
                    colors: [WidgetPalette.canvasTop, WidgetPalette.canvasBottom],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [
                        ambientTint.opacity(colorScheme == .dark ? 0.14 : 0.10),
                        ambientTint.opacity(0),
                    ],
                    center: .topLeading,
                    startRadius: 4,
                    endRadius: 210
                )
            }
        }
    }
}

// MARK: - Pre-rendered Swatch Images (Full Color in iOS 26 Clear / Tinted)

extension AMSTraySnapshot {
    /// Deterministic key for caching pre-rendered swatch images across a timeline entry.
    var swatchCacheKey: String {
        "\(colorHex ?? "empty")|\(colorAlpha)|\(extraColorHexes.joined(separator: ","))|\(subtype ?? "")|\(effectType ?? "")"
    }
}

/// Pre-renders `FilamentSwatchView` (SwiftUI `Canvas`) into `CGImage` values (immutable & `Sendable`)
/// so `.widgetAccentedRenderingMode(.fullColor)` keeps spool colors vivid on Clear & Tinted Home Screens.
enum WidgetSwatchRenderer {
    @MainActor
    static func renderImages(for printers: [PrinterAMSSnapshot], pixelSize: CGFloat = 72) -> [String: CGImage] {
        var out: [String: CGImage] = [:]
        for printer in printers {
            for unit in printer.amsUnits {
                for tray in unit.visibleTrays {
                    guard tray.colorHex != nil else { continue }
                    let key = tray.swatchCacheKey
                    if out[key] != nil { continue }
                    if let cgImage = renderImage(for: tray, pixelSize: pixelSize) {
                        out[key] = cgImage
                    }
                }
            }
        }
        return out
    }

    @MainActor
    static func renderImage(for tray: AMSTraySnapshot, pixelSize: CGFloat = 72) -> CGImage? {
        guard let hex = tray.colorHex else { return nil }
        let view = FilamentSwatchView(
            colorHex: hex,
            alpha: tray.colorAlpha,
            extraColorHexes: tray.extraColorHexes,
            subtype: tray.subtype,
            effectType: tray.effectType
        )
        .frame(width: pixelSize, height: pixelSize)

        let renderer = ImageRenderer(content: view)
        renderer.scale = 1.0
        renderer.isOpaque = false
        return renderer.cgImage
    }
}

// MARK: - Shared Minute-Granular Timeline Schedule & Age Stamp

enum WidgetTimelineSchedule {
    static func entryDatesAndPolicy(
        now: Date,
        capturedAt: Date?,
        activeEndDates: [Date],
        needsStamp: Bool
    ) -> (dates: [Date], policy: TimelineReloadPolicy) {
        let hasActive = !activeEndDates.isEmpty
        if !needsStamp {
            if hasActive {
                let reload = now.addingTimeInterval(1800)
                var dates: Set<Date> = [now]
                dates.formUnion(activeEndDates.filter { $0 > now && $0 < reload })
                return (dates.sorted(), .after(reload))
            }
            return ([now], .never)
        }

        if let capturedAt {
            let age = now.timeIntervalSince(capturedAt)
            if age < 3600 {
                // One entry per minute until the 60-minute mark or 30m reload window so "4m ago"
                // counts cleanly without per-second `.relative` churn.
                let reload = now.addingTimeInterval(1800)
                let sixtyMinMark = capturedAt.addingTimeInterval(3600)
                let minuteTickLimit = min(reload, sixtyMinMark)
                var dates: Set<Date> = [now]
                for minuteOffset in 1..<30 {
                    let tick = now.addingTimeInterval(Double(minuteOffset) * 60)
                    guard tick < minuteTickLimit else { break }
                    dates.insert(tick)
                }
                if sixtyMinMark > now, sixtyMinMark < reload {
                    dates.insert(sixtyMinMark)
                }
                dates.formUnion(activeEndDates.filter { $0 > now && $0 < reload })
                return (dates.sorted(), .after(reload))
            }
            let reload = now.addingTimeInterval(3600)
            var dates: Set<Date> = [now]
            dates.formUnion(activeEndDates.filter { $0 > now && $0 < reload })
            return (dates.sorted(), .after(reload))
        }

        if hasActive {
            let reload = now.addingTimeInterval(1800)
            var dates: Set<Date> = [now]
            dates.formUnion(activeEndDates.filter { $0 > now && $0 < reload })
            return (dates.sorted(), .after(reload))
        }

        return ([now], .never)
    }
}

@MainActor
private enum SnapshotAgeFormatter {
    static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()
}

/// "4m ago" (or "Updated 4m ago"): static text updated once per minute by the timeline schedule.
@MainActor
func snapshotAge(_ capturedAt: Date, at now: Date) -> String {
    SnapshotAgeFormatter.relative.localizedString(for: min(capturedAt, now.addingTimeInterval(-60)), relativeTo: now)
}

struct StatusStamp: View {
    let capturedAt: Date?
    let now: Date
    var includePrefix: Bool = false

    var body: some View {
        Group {
            if let capturedAt {
                if includePrefix {
                    Text("Updated \(snapshotAge(capturedAt, at: now))")
                } else {
                    Text(snapshotAge(capturedAt, at: now))
                }
            } else {
                Text("No data yet")
            }
        }
        .font(.caption2)
        .monospacedDigit()
        .foregroundStyle(WidgetPalette.textTertiary)
        .lineLimit(1)
        .fixedSize()
    }
}

// MARK: - Compact Interactive Action Pill

struct WidgetIconActionPill: View {
    let systemName: String
    var tint: Color = WidgetPalette.textSecondary
    var isActive: Bool = false
    var size: CGFloat = 24

    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(isActive ? WidgetPalette.accentLight : tint)
            .frame(width: size, height: size)
            .background(
                Circle().fill(
                    isActive
                        ? WidgetPalette.accent.opacity(renderingMode == .accented ? 0.25 : 0.20)
                        : WidgetPalette.surfaceSubtle
                )
            )
            .overlay(
                Circle().strokeBorder(
                    isActive ? WidgetPalette.accent.opacity(0.45) : WidgetPalette.divider,
                    lineWidth: 0.75
                )
            )
            .widgetAccentable(isActive)
    }
}
