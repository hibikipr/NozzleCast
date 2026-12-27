import SwiftUI
import NozzleCastShared

/// What Bambuddy pairs a spool with per printer: its K profiles (pressure advance, one per hotend,
/// read-only) and its slicer presets per printer model, which can be chosen from here. Hidden for
/// demo data; when the server can't be read, it says why instead of vanishing.
struct SpoolPrinterProfilesSection: View {
    let spool: Spool

    @Environment(AppStore.self) private var store
    @State private var state: SpoolPrinterProfilesState = .loading
    @State private var pickerTarget: PresetTarget?

    /// One per-model preset row being chosen: a printer model and a nozzle size (empty: any).
    struct PresetTarget: Identifiable {
        var model: String
        var nozzleDiameter: String
        var currentCode: String?
        var id: String { "\(model)/\(nozzleDiameter)" }
    }

    var body: some View {
        Group {
            if case .loading = state {
                // Not optional: with nothing drawn, SwiftUI never starts this view's `.task`.
                ProgressView().tint(NCColor.accentLight).frame(maxWidth: .infinity)
            } else if case .failed(let reason) = state {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Printers", comment: "Spool card section: the K profiles and slicer presets this spool uses per printer").sectionEyebrow()
                    Text(reason)
                        .ncFont(size: 13, relativeTo: .footnote)
                        .foregroundStyle(NCColor.textTertiary)
                }
            } else if case .loaded(let profiles) = state {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Printers", comment: "Spool card section: the K profiles and slicer presets this spool uses per printer").sectionEyebrow()
                    if !profiles.isEmpty {
                        let rows = entries(for: profiles)
                        VStack(spacing: 0) {
                            ForEach(rows) { entry in
                                if let target = entry.target {
                                    Button { pickerTarget = target } label: {
                                        row(title: entry.title, subtitle: entry.subtitle, value: entry.value)
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    row(title: entry.title, subtitle: entry.subtitle, value: entry.value)
                                }
                                if entry.id != rows.last?.id { divider }
                            }
                        }
                        .padding(.horizontal, 14)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(NCColor.cardFill))
                    }
                    addPresetMenu
                }
            }
        }
        .task(id: spool.id) { await reload() }
        .sheet(item: $pickerTarget) { target in
            SpoolPresetPickerSheet(spoolID: spool.id, target: target) {
                Task { await reload() }
            }
        }
    }

    private func reload() async {
        state = await store.spoolPrinterProfiles(spool.id)
    }

    /// Models of the user's own printers, each once, in the order the printers are listed.
    private var printerModels: [String] {
        var seen = Set<String>()
        return store.printers.map(\.model).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    @ViewBuilder private var addPresetMenu: some View {
        if !printerModels.isEmpty {
            Menu {
                ForEach(printerModels, id: \.self) { model in
                    Button(model) { pickerTarget = PresetTarget(model: model, nozzleDiameter: "", currentCode: nil) }
                }
            } label: {
                Label(String(localized: "Choose a slicer preset for a printer model", comment: "Spool card: opens a menu of the user's printer models, then the preset picker"), systemImage: "plus.circle")
                    .ncFont(size: 14, relativeTo: .subheadline)
                    .foregroundStyle(NCColor.accentLight)
            }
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
        /// Set on a slicer preset row, which can be tapped to choose another preset.
        var target: PresetTarget?
    }

    private func entries(for profiles: SpoolPrinterProfiles) -> [Entry] {
        profiles.kProfiles.map { Entry(id: "k/\($0.id)", title: kTitle($0, in: profiles), subtitle: $0.name, value: kValue($0.kValue), target: nil) }
            + profiles.presets.map {
                Entry(id: "p/\($0.id)", title: presetTitle($0), subtitle: nil, value: $0.presetName,
                      target: PresetTarget(model: $0.printerModel, nozzleDiameter: $0.nozzleDiameter, currentCode: $0.presetCode))
            }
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
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .ncFont(size: 12, relativeTo: .caption)
                        .foregroundStyle(NCColor.textTertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            // Preset names end in the part that tells them apart ("... @BBL H2C 0.4 nozzle"), so wrap.
            Text(value)
                .ncFont(size: 14, weight: .semibold, relativeTo: .subheadline)
                .foregroundStyle(NCColor.textSecondary)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 10)
    }
}


/// Chooses the slicer preset a spool uses on one printer model: every Bambu Cloud, imported local
/// and built-in filament preset, with the ones whose name says they're for this model first.
/// Saving replaces only this model's row; see `AppStore.setSpoolModelPreset`.
struct SpoolPresetPickerSheet: View {
    let spoolID: String
    let target: SpoolPrinterProfilesSection.PresetTarget
    let onSaved: () -> Void

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var options: [SpoolPresetOption]?
    @State private var unavailable: [SpoolPresetOption.Source] = []
    @State private var loadFailed = false
    @State private var search = ""
    @State private var isSaving = false
    @State private var errorMessage: String?
    /// Nil: the size the preset's name states, else 0.4. Only used for a model with no row yet.
    @State private var sizeChoice: String?

    private var isNewRow: Bool { target.currentCode == nil }

    private func effectiveSize(for option: SpoolPresetOption) -> String {
        sizeChoice ?? SpoolPresetCatalog.nozzleSize(inPresetName: option.name) ?? "0.4"
    }

    private var sizes: [String] { SpoolPresetCatalog.standardNozzleDiameters }

    private var filtered: [SpoolPresetOption] {
        let term = search.trimmingCharacters(in: .whitespaces)
        guard let options else { return [] }
        return term.isEmpty ? options : options.filter { $0.name.localizedCaseInsensitiveContains(term) }
    }

    var body: some View {
        NavigationStack {
            List {
                if let options {
                    if !unavailable.isEmpty {
                        Section {
                            Text(unavailableNote)
                                .ncFont(size: 12, relativeTo: .caption)
                                .foregroundStyle(NCColor.textTertiary)
                        }
                    }
                    if isNewRow {
                        Section {
                            Picker(selection: $sizeChoice) {
                                Text("From the preset name", comment: "Picker: nozzle size taken from the preset name, else 0.4").tag(String?.none)
                                ForEach(sizes, id: \.self) { size in
                                    Text("\(size) mm", comment: "Nozzle diameter").tag(String?.some(size))
                                }
                            } label: {
                                Text("Nozzle size", comment: "Picker: which nozzle diameter this preset is saved for")
                            }
                        } footer: {
                            Text("Bambuddy keeps presets per nozzle size. Automatic uses the size in the preset's name, or 0.4 mm.", comment: "Picker footer explaining the nozzle size choice")
                        }
                    } else {
                        if target.nozzleDiameter.isEmpty {
                            Section {
                                ForEach(sizes, id: \.self) { size in
                                    Button { move(to: size) } label: {
                                        Text("\(size) mm", comment: "Nozzle diameter").foregroundStyle(NCColor.textPrimary)
                                    }
                                }
                            } header: {
                                Text("Move to a nozzle size", comment: "Picker: moves an any-nozzle preset to one nozzle size")
                            } footer: {
                                Text("This preset is saved for any nozzle, which Bambuddy's spool form doesn't show. Move it to a size to see it there.", comment: "Picker footer about any-nozzle rows")
                            }
                        }
                        Section {
                            Button(role: .destructive) { save(nil) } label: {
                                Text("Use the spool's own preset", comment: "Picker: removes this printer model's preset so the spool's own applies")
                            }
                        }
                    }
                    let suggested = filtered.filter { SpoolPresetCatalog.isSuggested($0.name, forModel: target.model) }
                    if !suggested.isEmpty {
                        Section(String(localized: "For \(target.model)", comment: "Picker section: presets whose name says they're for this printer model")) {
                            ForEach(suggested) { optionRow($0) }
                        }
                    }
                    Section(String(localized: "All presets", comment: "Picker section: every filament preset")) {
                        ForEach(filtered) { optionRow($0) }
                    }
                    if options.isEmpty {
                        Text("No filament presets found on the server.", comment: "Picker: all three preset sources came back empty")
                            .foregroundStyle(NCColor.textTertiary)
                    }
                } else if loadFailed {
                    Text("Couldn't load presets from Bambuddy.", comment: "Picker: none of the three preset sources could be read")
                        .foregroundStyle(NCColor.textTertiary)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .searchable(text: $search, prompt: Text("Search presets", comment: "Picker search field"))
            .disabled(isSaving)
            .navigationTitle(Text(verbatim: title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Text("Cancel", comment: "Closes the preset picker") }
                }
            }
            .alert(
                String(localized: "Couldn't save the preset", comment: "Picker error title"),
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .task {
            if let result = await store.spoolPresetOptions() {
                options = result.options
                unavailable = result.unavailable
            } else {
                loadFailed = true
            }
        }
    }

    private var title: String {
        target.nozzleDiameter.isEmpty ? target.model : "\(target.model) · \(target.nozzleDiameter) mm"
    }

    private var unavailableNote: String {
        let names = unavailable.map { source -> String in
            switch source {
            case .cloud: String(localized: "Bambu Cloud", comment: "Preset source; needs the server signed in to Bambu Cloud")
            case .local: String(localized: "imported", comment: "Preset source: presets imported into Bambuddy")
            case .builtin: String(localized: "built-in", comment: "Preset source: Bambuddy's built-in filament table")
            }
        }
        return String(localized: "Not available: \(names.joined(separator: ", ")) presets.", comment: "Picker note listing preset sources the server couldn't provide")
    }

    private func optionRow(_ option: SpoolPresetOption) -> some View {
        Button { save(option) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.name).foregroundStyle(NCColor.textPrimary)
                    Text(sourceLabel(option.source))
                        .ncFont(size: 12, relativeTo: .caption)
                        .foregroundStyle(NCColor.textTertiary)
                }
                Spacer()
                if option.code == target.currentCode {
                    Image(systemName: "checkmark").foregroundStyle(NCColor.accentLight)
                }
            }
        }
    }

    private func sourceLabel(_ source: SpoolPresetOption.Source) -> String {
        switch source {
        case .cloud: String(localized: "Bambu Cloud", comment: "Preset source label")
        case .local: String(localized: "Imported", comment: "Preset source label: imported into Bambuddy")
        case .builtin: String(localized: "Built-in", comment: "Preset source label: Bambuddy's built-in table")
        }
    }

    private func save(_ option: SpoolPresetOption?) {
        isSaving = true
        Task {
            let size = isNewRow ? option.map(effectiveSize(for:)) ?? target.nozzleDiameter : target.nozzleDiameter
            let error = await store.setSpoolModelPreset(spoolID: spoolID, model: target.model, nozzleDiameter: size, option: option)
            finish(error)
        }
    }

    private func move(to size: String) {
        isSaving = true
        Task {
            let error = await store.moveSpoolModelPreset(spoolID: spoolID, model: target.model, from: target.nozzleDiameter, to: size)
            finish(error)
        }
    }

    private func finish(_ error: String?) {
        isSaving = false
        if let error {
            errorMessage = error
        } else {
            onSaved()
            dismiss()
        }
    }
}
