import SwiftUI

/// Queues a reprint from Print History or a print from the Library using Bambuddy's
/// `POST /api/v1/queue/` (since `POST /archives/{id}/reprint` was removed and returns 410 Gone),
/// with optional per-slot AMS mapping pre-filled from the target printer's loaded trays.
struct ReprintSheet: View {
    enum Source {
        case archive(PrintRecord)
        case library(LibraryFile)
    }

    var source: Source
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(NCAppearance.storageKey) private var appearance: NCAppearance = .system

    init(record: PrintRecord) {
        self.source = .archive(record)
    }

    init(libraryFile: LibraryFile) {
        self.source = .library(libraryFile)
    }

    private var record: PrintRecord? {
        if case .archive(let record) = source { return record }
        return nil
    }

    private var libraryFile: LibraryFile? {
        if case .library(let file) = source { return file }
        return nil
    }

    private var canSubmitSource: Bool {
        switch source {
        case .archive(let record): record.archiveID != nil
        case .library: true
        }
    }

    enum DispatchMode: String, CaseIterable, Identifiable {
        case queueNext
        case queueEnd
        case stageOnly

        var id: String { rawValue }

        var title: String {
            switch self {
            case .queueNext: String(localized: "Queue Next", comment: "Reprint dispatch mode: insert at top")
            case .queueEnd: String(localized: "Add to End", comment: "Reprint dispatch mode: append to queue")
            case .stageOnly: String(localized: "Stage Only", comment: "Reprint dispatch mode: waits for manual Start")
            }
        }

        var manualStart: Bool { self == .stageOnly }
        var insertAtTop: Bool { self == .queueNext }
    }

    @State private var selectedPrinterID: String = ""
    @State private var requirements: [BambuddyRequiredFilamentDTO] = []
    @State private var isLoadingRequirements = true
    @State private var requirementsError: String?
    @State private var slotSelections: [Int: Int] = [:]
    @State private var mode: DispatchMode = .queueNext
    @State private var isSubmitting = false
    @State private var submitError: String?

    private var selectedPrinter: Printer? {
        store.printers.first { $0.id == selectedPrinterID }
    }

    private var slotOptions: [ReprintAMSMatcher.SlotOption] {
        guard let selectedPrinter else { return [] }
        return ReprintAMSMatcher.loadedOptions(for: selectedPrinter, spoolsByID: store.spoolsByID)
    }

    private var activeRequirements: [BambuddyRequiredFilamentDTO] {
        requirements.filter { $0.usedInPlate != false && $0.slotId > 0 }.sorted { $0.slotId < $1.slotId }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(alignment: .top, spacing: 12) {
                        if let record {
                            PrintThumbnailView(key: "reprint-\(record.id)", size: 56) {
                                await store.printThumbnail(for: record, maxPixelSize: 168)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(record.name.humanizedJobTitle)
                                    .ncFont(size: 15, weight: .semibold, relativeTo: .headline)
                                    .foregroundStyle(NCColor.textPrimary)
                                    .lineLimit(2)
                                if let plateID = record.plateID {
                                    Text("Plate \(plateID)", comment: "Reprint sheet: plate number inside a multi-plate 3MF")
                                        .ncFont(size: 12.5, relativeTo: .caption)
                                        .foregroundStyle(NCColor.textSecondary)
                                }
                                if let type = record.filamentType, !type.isEmpty {
                                    Text(type)
                                        .ncFont(size: 12, relativeTo: .caption)
                                        .foregroundStyle(NCColor.textTertiary)
                                }
                            }
                        } else if let libraryFile {
                            PrintThumbnailView(key: "lib-\(libraryFile.id)", size: 56) {
                                (await store.libraryThumbnailData(fileID: libraryFile.id)).flatMap(UIImage.init(data:))
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(libraryFile.displayName.humanizedJobTitle)
                                    .ncFont(size: 15, weight: .semibold, relativeTo: .headline)
                                    .foregroundStyle(NCColor.textPrimary)
                                    .lineLimit(2)
                                if let model = libraryFile.slicedForModel, !model.isEmpty {
                                    Text(model)
                                        .ncFont(size: 12.5, relativeTo: .caption)
                                        .foregroundStyle(NCColor.textSecondary)
                                }
                                HStack(spacing: 8) {
                                    if let dur = libraryFile.formattedDuration { Text(dur) }
                                    if let grams = libraryFile.formattedGrams { Text(grams) }
                                }
                                .ncFont(size: 12, relativeTo: .caption)
                                .foregroundStyle(NCColor.textTertiary)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                Section {
                    if store.printers.isEmpty {
                        Text("No printers available.", comment: "Reprint sheet: empty printer list")
                            .foregroundStyle(NCColor.textTertiary)
                    } else {
                        Picker(String(localized: "Printer", comment: "Reprint sheet: target printer picker"), selection: $selectedPrinterID) {
                            ForEach(store.printers) { printer in
                                Text("\(printer.name) (\(printer.model))").tag(printer.id)
                            }
                        }
                    }
                } header: {
                    Text("Target Printer", comment: "Reprint sheet section header")
                } footer: {
                    if selectedPrinter?.lacksDeveloperMode == true {
                        Text("Developer LAN mode is off on this printer. You can add this job to the queue, but your server won't be able to start it until Developer LAN mode is turned on.", comment: "Reprint sheet note when target printer lacks Developer LAN mode")
                    }
                }

                Section {
                    if isLoadingRequirements {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Reading filament requirements…", comment: "Reprint sheet loading state")
                                .foregroundStyle(NCColor.textSecondary)
                        }
                    } else if let requirementsError {
                        Text(requirementsError)
                            .ncFont(size: 12.5, relativeTo: .caption)
                            .foregroundStyle(NCColor.textTertiary)
                    } else if activeRequirements.isEmpty {
                        Text("Your server will match loaded filament automatically.", comment: "Reprint sheet when 3MF reports no explicit slots")
                            .foregroundStyle(NCColor.textSecondary)
                    } else {
                        ForEach(activeRequirements, id: \.slotId) { req in
                            filamentRow(req)
                        }
                    }
                } header: {
                    Text("AMS Mapping", comment: "Reprint sheet section header")
                } footer: {
                    Text("Leave a slot on Auto to let your server pick a matching loaded spool when the job starts.", comment: "Reprint sheet AMS mapping footer")
                }

                Section {
                    Picker(String(localized: "Queue", comment: "Reprint sheet: queue behavior picker"), selection: $mode) {
                        ForEach(DispatchMode.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("When to Print", comment: "Reprint sheet section header")
                }

                if let submitError {
                    Section {
                        Label(submitError, systemImage: "xmark.circle.fill")
                            .foregroundStyle(NCColor.statusError)
                    }
                }

                Section {
                    Button {
                        Task { await submit() }
                    } label: {
                        HStack {
                            Spacer()
                            if isSubmitting {
                                ProgressView().tint(NCColor.onAccent)
                            } else {
                                Text(mode == .stageOnly
                                     ? String(localized: "Stage in Queue", comment: "Reprint confirm button when staging")
                                     : String(localized: "Add to Queue", comment: "Reprint confirm button"))
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isSubmitting || selectedPrinterID.isEmpty || !canSubmitSource)
                    .listRowBackground(NCColor.accent)
                    .foregroundStyle(NCColor.onAccent)
                }
            }
            .scrollContentBackground(.hidden)
            .background(NCColor.canvasBackground.ignoresSafeArea())
            .navigationTitle(
                libraryFile != nil
                    ? Text("Print File", comment: "Print library file sheet navigation title")
                    : Text("Reprint", comment: "Reprint sheet navigation title")
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                if selectedPrinterID.isEmpty {
                    if let original = record?.printerID, store.printers.contains(where: { $0.id == original }) {
                        selectedPrinterID = original
                    } else if let sliced = libraryFile?.slicedForModel?.lowercased(),
                              let match = store.printers.first(where: { $0.model.lowercased().contains(sliced) || sliced.contains($0.model.lowercased()) }) {
                        selectedPrinterID = match.id
                    } else {
                        selectedPrinterID = store.printers.first?.id ?? ""
                    }
                }
            }
            .onChange(of: selectedPrinterID) {
                slotSelections = ReprintAMSMatcher.autoMap(requirements: activeRequirements, options: slotOptions)
            }
            .task { await loadRequirements() }
        }
        .preferredColorScheme(appearance.colorScheme)
    }

    @ViewBuilder
    private func filamentRow(_ req: BambuddyRequiredFilamentDTO) -> some View {
        let chosenGlobalID = slotSelections[req.slotId]
        let chosenOption = chosenGlobalID.flatMap { gid in slotOptions.first { $0.globalID == gid } }
        let isMismatch = chosenOption.map { !ReprintAMSMatcher.sameMaterialFamily($0.material, req.type) } ?? false

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if let hex = req.color, !hex.isEmpty {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(NCColor.printerWellBorder, lineWidth: 0.75))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Slot \(req.slotId) · \(req.type)", comment: "Reprint sheet required filament label")
                        .ncFont(size: 13.5, weight: .semibold, relativeTo: .subheadline)
                        .foregroundStyle(NCColor.textPrimary)
                    if let grams = req.usedGrams, grams > 0 {
                        Text("\(grams, format: .number.precision(.fractionLength(0))) g", comment: "Filament weight in grams")
                            .ncFont(size: 11.5, relativeTo: .caption2)
                            .foregroundStyle(NCColor.textTertiary)
                    }
                }
                Spacer(minLength: 8)
                Menu {
                    Button {
                        slotSelections.removeValue(forKey: req.slotId)
                    } label: {
                        Label(String(localized: "Auto (Server)", comment: "Reprint AMS picker: let server auto-match"), systemImage: chosenGlobalID == nil ? "checkmark" : "wand.and.stars")
                    }
                    if !slotOptions.isEmpty {
                        Divider()
                        ForEach(slotOptions) { option in
                            Button {
                                slotSelections[req.slotId] = option.globalID
                            } label: {
                                let label = option.material.isEmpty ? option.label : "\(option.label) · \(option.material)"
                                Label(label, systemImage: chosenGlobalID == option.globalID ? "checkmark" : "circle.fill")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(chosenOption?.label ?? String(localized: "Auto", comment: "Reprint AMS picker value when auto"))
                            .ncFont(size: 13, weight: .medium, relativeTo: .footnote)
                            .foregroundStyle(isMismatch ? NCColor.statusWarning : NCColor.accentLight)
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(NCColor.textTertiary)
                    }
                }
            }
            if isMismatch, let chosenOption {
                Text("Material mismatch: loaded \(chosenOption.material) for \(req.type).", comment: "Warning when manually mapping a different material family")
                    .ncFont(size: 11.5, relativeTo: .caption2)
                    .foregroundStyle(NCColor.statusWarning)
            }
        }
        .padding(.vertical, 2)
    }

    private func loadRequirements() async {
        isLoadingRequirements = true
        requirementsError = nil
        do {
            let dto: BambuddyFilamentRequirementsDTO
            switch source {
            case .archive(let record):
                guard let archiveID = record.archiveID else {
                    isLoadingRequirements = false
                    return
                }
                dto = try await store.filamentRequirements(archiveID: archiveID, plateID: record.plateID)
            case .library(let file):
                dto = try await store.libraryFilamentRequirements(fileID: file.id, plateID: nil)
            }
            requirements = dto.filaments
            slotSelections = ReprintAMSMatcher.autoMap(requirements: activeRequirements, options: slotOptions)
        } catch {
            requirementsError = String(localized: "Couldn't read filament slots; your server will match automatically.", comment: "Reprint sheet non-fatal error when filament-requirements fails")
        }
        isLoadingRequirements = false
    }

    private func submit() async {
        isSubmitting = true
        submitError = nil
        defer { isSubmitting = false }
        let amsMapping = ReprintAMSMatcher.buildAMSMapping(requirements: activeRequirements, selections: slotSelections)
        do {
            switch source {
            case .archive(let record):
                guard let archiveID = record.archiveID else { return }
                try await store.enqueueReprint(
                    archiveID: archiveID,
                    printerID: selectedPrinterID,
                    plateID: record.plateID,
                    amsMapping: amsMapping,
                    manualStart: mode.manualStart,
                    insertAtTop: mode.insertAtTop,
                    useAms: true
                )
            case .library(let file):
                try await store.enqueueLibraryFile(
                    fileID: file.id,
                    printerID: selectedPrinterID,
                    amsMapping: amsMapping,
                    plateID: nil,
                    manualStart: mode.manualStart,
                    insertAtTop: mode.insertAtTop,
                    useAms: true
                )
            }
            dismiss()
        } catch {
            submitError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
