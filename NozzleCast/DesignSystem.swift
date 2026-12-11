import SwiftUI
import UIKit

extension Bundle {
    /// The app's localized display name (falls back to the target name if unset), for
    /// building sentences that reference the app without hardcoding its name inline.
    var displayName: String {
        (object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? "NozzleCast"
    }
}

extension Color {
    nonisolated init(hex: String) {
        var s = hex.trimmingCharacters(in: .alphanumerics.inverted)
        if s.count == 6 { s = "FF" + s }
        var value: UInt64 = 0
        Scanner(string: s).scanHexInt64(&value)
        let a = Double((value >> 24) & 0xFF) / 255
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    /// Relative sRGB luminance in `0...1` (`0` black, `1` white).
    nonisolated var relativeLuminance: CGFloat {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a) else { return 0.5 }
        return 0.299 * r + 0.587 * g + 0.114 * b
    }

    /// True if this color reads as light enough that black foreground text has better contrast than white.
    nonisolated var isLight: Bool {
        relativeLuminance > 0.6
    }

    /// Preserves the filament's true color for remaining-percentage bars; low-contrast extremes
    /// (black/charcoal in Obsidian Dark, pure white in Daylight Frost) rely on
    /// `barOutlineColor(for:)` so the bar never changes to a different color.
    nonisolated func contrastSafeBarTint(for colorScheme: ColorScheme) -> Color {
        self
    }

    /// Crisp hairline stroke for remaining-percentage bars whose fill sits very close to the track
    /// brightness (dark charcoal/black in dark mode or near-white in light mode).
    nonisolated func barOutlineColor(for colorScheme: ColorScheme) -> Color? {
        let luminance = relativeLuminance
        if colorScheme == .dark && luminance < 0.16 {
            return Color.white.opacity(0.38)
        }
        if colorScheme == .light && luminance > 0.80 {
            return Color(hex: "#0F172A").opacity(0.24)
        }
        return nil
    }

    /// "#RRGGBB" for this color, in the sRGB space used everywhere else in the app.
    func toHexString() -> String {
        let converted = UIColor(self).cgColor.converted(to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil)
        guard let components = converted?.components, components.count >= 3 else { return "#808080" }
        let r = Int((components[0] * 255).rounded())
        let g = Int((components[1] * 255).rounded())
        let b = Int((components[2] * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

enum NCAppearance: String, CaseIterable, Identifiable {
    case system
    case dark
    case light

    static let storageKey = "appAppearance"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: String(localized: "System", comment: "App appearance option: follow iOS Light/Dark mode")
        case .dark: String(localized: "Obsidian", comment: "App appearance option: dark Liquid Glass theme")
        case .light: String(localized: "Daylight", comment: "App appearance option: light Liquid Glass theme")
        }
    }

    var systemImage: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .dark: "moon.stars.fill"
        case .light: "sun.max.fill"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }

    var userInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .dark: .dark
        case .light: .light
        }
    }

    /// Ensures UIKit-hosted sheets, alerts, and trait-dependent `UIColor`s match Obsidian or Daylight
    /// regardless of the device's system-wide Light/Dark setting.
    @MainActor
    func applyToConnectedWindows() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.overrideUserInterfaceStyle = userInterfaceStyle
            }
        }
    }
}

private extension Color {
    /// Dynamic color that adapts automatically between Obsidian Dark and Daylight Frost modes.
    /// Marked `nonisolated` because SwiftUI/QuartzCore may evaluate dynamic `UIColor` trait closures
    /// off the main actor when resolving CALayer fills during rendering or animations.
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

nonisolated enum NCColor {
    static let canvasBackground = Color.adaptiveHex(dark: "#0B0D12", light: "#EEF2F8")
    static let cardFill = Color.adaptiveHex(dark: "#1A1F2B", darkAlpha: 0.56, light: "#FFFFFF", lightAlpha: 0.72)
    static let cardBorder = Color.adaptive(
        dark: UIColor.white.withAlphaComponent(0.14),
        light: UIColor.white.withAlphaComponent(0.88)
    )
    static let surfaceSubtle = Color.adaptive(
        dark: UIColor.white.withAlphaComponent(0.08),
        light: UIColor(Color(hex: "#0F172A")).withAlphaComponent(0.06)
    )
    static let well = Color.adaptiveHex(dark: "#121620", light: "#E2E8F0")
    static let wellAlt = Color.adaptiveHex(dark: "#171C28", light: "#E6ECF5")
    /// Printer thumbnails use a distinct container fill + hairline border so dark-housing
    /// printers (notably the H2C) remain clearly legible in both Obsidian and Daylight themes.
    static let printerWell = Color.adaptiveHex(dark: "#1E2433", light: "#DCE4F0")
    static let printerWellBorder = Color.adaptive(
        dark: UIColor.white.withAlphaComponent(0.14),
        light: UIColor(Color(hex: "#0F172A")).withAlphaComponent(0.10)
    )

    static let textPrimary = Color.adaptive(
        dark: .white,
        light: UIColor(Color(hex: "#0F172A"))
    )
    static let textSecondary = Color.adaptive(
        dark: UIColor(red: 235.0 / 255, green: 240.0 / 255, blue: 255.0 / 255, alpha: 0.68),
        light: UIColor(red: 15.0 / 255, green: 23.0 / 255, blue: 42.0 / 255, alpha: 0.64)
    )
    static let textTertiary = Color.adaptive(
        dark: UIColor(red: 235.0 / 255, green: 240.0 / 255, blue: 255.0 / 255, alpha: 0.48),
        light: UIColor(red: 15.0 / 255, green: 23.0 / 255, blue: 42.0 / 255, alpha: 0.46)
    )

    /// Interactive control accent (luminous sky-cyan), distinct from emerald live printing telemetry.
    static let accent = Color.adaptiveHex(dark: "#38BDF8", light: "#0284C7")
    /// A brighter step for accent-coloured text, spinners, and icons on dark or light glass.
    static let accentLight = Color.adaptiveHex(dark: "#7DD3FC", light: "#0369A1")
    static let accentDark = Color.adaptiveHex(dark: "#0284C7", light: "#075985")
    /// Text and icons on a solid `accent` fill.
    static let onAccent = Color.white

    /// Semantic telemetry channels — separated from interactive chrome so status reads at a glance.
    static let statusPrinting = Color.adaptiveHex(dark: "#10B981", light: "#059669")
    static let statusWarning = Color.adaptiveHex(dark: "#F59E0B", light: "#D97706")
    static let statusError = Color.adaptiveHex(dark: "#F43F5E", light: "#E11D48")
    static let statusOffline = Color.adaptiveHex(dark: "#64748B", light: "#64748B")
    static let statusOfflineDark = Color.adaptiveHex(dark: "#475569", light: "#94A3B8")

    static let destructive = statusError

    static let settingsBackground = Color.adaptiveHex(dark: "#0E1118", light: "#EEF2F8")
    static let settingsSeparator = Color.adaptive(
        dark: UIColor(red: 148.0 / 255, green: 163.0 / 255, blue: 184.0 / 255, alpha: 0.22),
        light: UIColor(red: 15.0 / 255, green: 23.0 / 255, blue: 42.0 / 255, alpha: 0.12)
    )

    static let segmentTrack = Color.adaptive(
        dark: UIColor.white.withAlphaComponent(0.10),
        light: UIColor(Color(hex: "#0F172A")).withAlphaComponent(0.08)
    )
    static let segmentThumb = Color.adaptive(
        dark: UIColor.white.withAlphaComponent(0.22),
        light: UIColor.white
    )
}

/// Native iOS 26 Liquid Glass surface used for cards, floating HUDs, and telemetry tiles.
struct GlassCard: ViewModifier {
    var cornerRadius: CGFloat = 22
    var tint: Color? = nil
    var interactive: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let baseGlass: Glass = {
            var glass: Glass = .regular
            if let tint {
                glass = glass.tint(tint.opacity(colorScheme == .dark ? 0.18 : 0.14))
            }
            if interactive {
                glass = glass.interactive()
            }
            return glass
        }()

        content
            .glassEffect(baseGlass, in: shape)
            .overlay {
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.22 : 0.85),
                                Color.white.opacity(colorScheme == .dark ? 0.05 : 0.25),
                                Color.white.opacity(colorScheme == .dark ? 0.10 : 0.45)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
            }
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.07),
                radius: colorScheme == .dark ? 18 : 14,
                x: 0,
                y: colorScheme == .dark ? 8 : 6
            )
    }
}

/// Soft ambient glow canvas behind scrolling content so Liquid Glass surfaces refract real color
/// and depth in both Obsidian Dark and Daylight Frost modes.
struct AmbientCanvasBackdrop: View {
    var primaryTint: Color = NCColor.accent
    var secondaryTint: Color = NCColor.statusPrinting

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            NCColor.canvasBackground
            GeometryReader { geo in
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    primaryTint.opacity(colorScheme == .dark ? 0.22 : 0.24),
                                    .clear
                                ],
                                center: .center,
                                startRadius: 10,
                                endRadius: max(geo.size.width * 0.65, 220)
                            )
                        )
                        .frame(width: max(geo.size.width * 1.1, 360), height: max(geo.size.width * 1.1, 360))
                        .offset(x: geo.size.width * 0.25, y: -geo.size.height * 0.12)

                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    secondaryTint.opacity(colorScheme == .dark ? 0.16 : 0.18),
                                    .clear
                                ],
                                center: .center,
                                startRadius: 10,
                                endRadius: max(geo.size.width * 0.6, 200)
                            )
                        )
                        .frame(width: max(geo.size.width, 320), height: max(geo.size.width, 320))
                        .offset(x: -geo.size.width * 0.28, y: geo.size.height * 0.36)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// Environment hook allowing any tab or sheet to present the unified Liquid Glass Scan drawer.
struct OpenScannerAction: Sendable {
    var handler: @MainActor @Sendable () -> Void
    @MainActor func callAsFunction() { handler() }
}

extension EnvironmentValues {
    @Entry var openScanner = OpenScannerAction(handler: {})
}

extension String {
    /// Turns raw slicer filenames like `Honeycomb_Organizer.gcode.3mf` into a clean display title
    /// (`Honeycomb Organizer`) while keeping the original string if stripping leaves nothing.
    nonisolated var humanizedJobTitle: String {
        var cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [".gcode.3mf", ".3mf", ".gcode", ".bgcode", ".stl"] {
            if cleaned.lowercased().hasSuffix(suffix) {
                cleaned = String(cleaned.dropLast(suffix.count))
                break
            }
        }
        cleaned = cleaned
            .replacingOccurrences(of: "_", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return cleaned.isEmpty ? self : cleaned
    }
}

extension View {
    func glassCard(cornerRadius: CGFloat = 22, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(GlassCard(cornerRadius: cornerRadius, tint: tint, interactive: interactive))
    }

    func sectionEyebrow() -> some View {
        self
            .ncFont(size: 12.5, weight: .semibold, relativeTo: .footnote)
            .tracking(0.7)
            .foregroundStyle(NCColor.textSecondary)
            .textCase(.uppercase)
    }
}

extension PrinterState {
    var color: Color {
        switch self {
        // Distinct semantic channel: Signal Emerald for active printing, separated from the
        // interactive sky-cyan control accent so status and actions never compete.
        case .printing: NCColor.statusPrinting
        case .paused: NCColor.statusWarning
        case .idle: NCColor.statusOffline
        case .finished: NCColor.accentLight
        case .failed: NCColor.statusError
        case .offline: NCColor.statusOfflineDark
        }
    }

    var label: String {
        switch self {
        case .printing: String(localized: "Printing", comment: "Printer status")
        case .paused: String(localized: "Paused", comment: "Printer status")
        case .idle: String(localized: "Idle", comment: "Printer status")
        case .finished: String(localized: "Finished", comment: "Printer status: the last print completed")
        case .failed: String(localized: "Failed", comment: "Printer status: the last print failed or was cancelled")
        case .offline: String(localized: "Offline", comment: "Printer status")
        }
    }

    var pulses: Bool { self == .printing }
}
