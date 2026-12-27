import SwiftUI
import NozzleCastShared

/// What Bambuddy pairs a spool with per printer: its K profiles (pressure advance, one per hotend)
/// and its slicer presets per printer model. Read-only. Hidden where Bambuddy keeps neither (demo
/// data, Spoolman mode) and when the spool has no pairing at all, so a spool nobody configured
/// doesn't grow an empty box.
struct SpoolPrinterProfilesSection: View {
    let spool: Spool

    @Environment(AppStore.self) private var store
    @State private var profiles: SpoolPrinterProfiles?

    var body: some View {
        Group {
            if let profiles, !profiles.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Printers", comment: "Spool card section: the K profiles and slicer presets this spool uses per printer").sectionEyebrow()
                    let rows = entries(for: profiles)
                    VStack(spacing: 0) {
                        ForEach(rows) { entry in
                            row(title: entry.title, subtitle: entry.subtitle, value: entry.value)
                            if entry.id != rows.last?.id { divider }
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(NCColor.cardFill))
                }
            }
        }
        .task(id: spool.id) {
            profiles = await store.spoolPrinterProfiles(spool.id)
        }
    }

    @ViewBuilder private var divider: some View {
        Divider().overlay(NCColor.settingsSeparator.opacity(0.65))
    }

    private struct Entry: Identifiable {
        var id: String
        var title: String
        var subtitle: String?
        var value: String
    }

    private func entries(for profiles: SpoolPrinterProfiles) -> [Entry] {
        profiles.kProfiles.map { Entry(id: "k/\($0.id)", title: kTitle($0, in: profiles), subtitle: $0.name, value: kValue($0.kValue)) }
            + profiles.presets.map { Entry(id: "p/\($0.id)", title: presetTitle($0), subtitle: nil, value: $0.presetName) }
    }

    /// "Printer · 0.4 mm", with the hotend numbered only on a printer that has K profiles for more than one.
    private func kTitle(_ profile: SpoolKProfile, in profiles: SpoolPrinterProfiles) -> String {
        var parts = [profile.printerName]
        if profiles.kProfiles.contains(where: { $0.printerID == profile.printerID && $0.extruder != profile.extruder }) {
            parts.append(String(localized: "Nozzle \(profile.extruder + 1)", comment: "Which hotend of a dual-nozzle printer a K profile is for, counted from 1"))
        }
        if !profile.nozzleDiameter.isEmpty {
            parts.append(String(localized: "\(profile.nozzleDiameter) mm", comment: "Nozzle diameter"))
        }
        return parts.joined(separator: " · ")
    }

    private func presetTitle(_ preset: SpoolModelPreset) -> String {
        preset.nozzleDiameter.isEmpty
            ? String(localized: "\(preset.printerModel) · any nozzle", comment: "Slicer preset row: a printer model, any nozzle size")
            : String(localized: "\(preset.printerModel) · \(preset.nozzleDiameter) mm", comment: "Slicer preset row: a printer model and its nozzle diameter")
    }

    private func kValue(_ value: Double) -> String {
        String(localized: "K \(value.formatted(.number.precision(.fractionLength(3))))", comment: "A pressure advance (K) value, e.g. 'K 0.020'")
    }

    private func row(title: String, subtitle: String?, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .ncFont(size: 14, relativeTo: .subheadline)
                    .foregroundStyle(NCColor.textPrimary)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .ncFont(size: 12, relativeTo: .caption)
                        .foregroundStyle(NCColor.textTertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(value)
                .ncFont(size: 14, weight: .semibold, relativeTo: .subheadline)
                .foregroundStyle(NCColor.textSecondary)
                .lineLimit(1)
        }
        .padding(.vertical, 10)
    }
}
