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
        case relayNow
        case queueNext
        case queueEnd
        case stageOnly

        var id: String { rawValue }

        var title: String {
            switch self {
            case .relayNow: String(localized: "Print Now", comment: "Reprint dispatch mode: start immediately via relay")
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
    @State private var singleRelayTrayID: Int?
    @State private var allowColorMismatch = false
    @State private var mode: DispatchMode = .queueNext
    @State private var isSubmitting = false
    @State private var relayJobStage: String?
    @State private var submitError: String?
    @State private var confirmingPlateClear = false
    @State private var relayPollTask: Task<Void, Never>?

    private var selectedPrinter: Printer? {
        store.printers.first { $0.id == selectedPrinterID }
    }

    private var availableModes: [DispatchMode] {
        selectedPrinter?.canPrintViaRelay == true
            ? [.relayNow, .queueNext, .queueEnd, .stageOnly]
            : [.queueNext, .queueEnd, .stageOnly]
    }

    private var slotOptions: [ReprintAMSMatcher.SlotOption] {
        guard let selectedPrinter else { return [] }
        return ReprintAMSMatcher.loadedOptions(for: selectedPrinter, spoolsByID: store.spoolsByID)
    }

    private var effectiveSlotOptions: [ReprintAMSMatcher.SlotOption] {
        mode == .relayNow
            ? slotOptions.filter { !(128...135).contains($0.globalID) }
            : slotOptions
    }

    private var activeRequirements: [BambuddyRequiredFilamentDTO] {
        requirements.filter { $0.usedInPlate != false && $0.slotId > 0 }.sorted { $0.slotId < $1.slotId }
    }

    private var relayAMSMapping: [Int]? {
        if activeRequirements.isEmpty {
            return singleRelayTrayID.map { [$0] }
        }
        var result: [Int] = []
        for req in activeRequirements {
            guard let gid = slotSelections[req.slotId] else { return nil }
            result.append(gid)
        }
        return result.isEmpty ? nil : result
    }

    private var relayValidationError: String? {
        guard mode == .relayNow else { return nil }
        if activeRequirements.isEmpty {
            guard let tray = singleRelayTrayID else {
                return String(localized: "Choose a filament slot before starting via relay.")
            }
            if (128...135).contains(tray) {
                return String(localized: "AMS HT slots are not supported for relay prints yet.")
            }
            return nil
        }
        guard let mapping = relayAMSMapping else {
            return String(localized: "Choose an explicit AMS or external slot for every filament.")
        }
        if mapping.contains(where: { (128...135).contains($0) }) {
            return String(localized: "AMS HT slots are not supported for relay prints yet.")
        }
        if mapping.count > 1 && Set(mapping).count != mapping.count {
            return String(localized: "Each filament must map to a different AMS slot.")
        }
        return nil
    }

    private var submitButtonTitle: String {
        switch mode {
        case .relayNow: String(localized: "Print Now", comment: "Reprint confirm button when starting via relay")
        case .stageOnly: String(localized: "Stage in Queue", comment: "Reprint confirm button when staging")
        case .queueNext, .queueEnd: String(localized: "Add to Queue", comment: "Reprint confirm button")
        }
    }

    private var relayStageLabel: String {
        switch relayJobStage {
        case "downloading": String(localized: "Downloading 3MF…")
        case "inspecting": String(localized: "Inspecting file…")
        case "checking": String(localized: "Checking printer…")
        case "printing": String(localized: "Uploading & starting print…")
        case "completed": String(localized: "Print started", comment: "Relay print job status when printer accepted the job")
        default: String(localized: "Starting print…")
        }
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
                    if selectedPrinter?.lacksDeveloperMode == true && selectedPrinter?.canPrintViaRelay == true {
                        Text("Print Now dispatches through your relay while keeping Bambu Cloud active. Queuing in Bambuddy requires Developer LAN mode.")
                    } else if selectedPrinter?.lacksDeveloperMode == true {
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
                        if mode == .relayNow {
                            singleRelaySlotPicker
                        }
                    } else if activeRequirements.isEmpty {
                        if mode == .relayNow {
                            singleRelaySlotPicker
                        } else {
                            Text("Your server will match loaded filament automatically.", comment: "Reprint sheet when 3MF reports no explicit slots")
                                .foregroundStyle(NCColor.textSecondary)
                        }
                    } else {
                        ForEach(activeRequirements, id: \.slotId) { req in
                            filamentRow(req)
                        }
                    }
                    if mode == .relayNow {
                        Toggle(String(localized: "Allow color mismatch", comment: "Reprint sheet toggle for relay prints"), isOn: $allowColorMismatch)
                    }
                    if let relayValidationError {
                        Label(relayValidationError, systemImage: "exclamationmark.triangle.fill")
                            .ncFont(size: 12, relativeTo: .caption)
                            .foregroundStyle(NCColor.statusWarning)
                    }
                } header: {
                    Text("AMS Mapping", comment: "Reprint sheet section header")
                } footer: {
                    if mode == .relayNow {
                        Text("Relay prints require an explicit AMS or external spool selection.")
                    } else {
                        Text("Leave a slot on Auto to let your server pick a matching loaded spool when the job starts.", comment: "Reprint sheet AMS mapping footer")
                    }
                }

                Section {
                    Picker(String(localized: "Queue", comment: "Reprint sheet: queue behavior picker"), selection: $mode) {
                        ForEach(availableModes) { option in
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
                        if mode == .relayNow {
                            confirmingPlateClear = true
                        } else {
                            Task { await submit() }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Spacer()
                            if isSubmitting {
                                ProgressView().tint(NCColor.onAccent)
                                if mode == .relayNow {
                                    Text(relayStageLabel)
                                        .fontWeight(.semibold)
                                }
                            } else {
                                Text(submitButtonTitle)
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isSubmitting || selectedPrinterID.isEmpty || !canSubmitSource || relayValidationError != nil)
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
            .confirmationDialog(
                Text("Build plate clear?"),
                isPresented: $confirmingPlateClear,
                titleVisibility: .visible
            ) {
                Button(String(localized: "Start Print")) {
                    startRelayPrint()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Confirm the build plate on \(selectedPrinter?.name ?? "this printer") is clear before starting the print.")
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
                syncModeForSelectedPrinter()
                syncDefaultSingleRelayTray()
            }
            .onChange(of: selectedPrinterID) {
                syncModeForSelectedPrinter()
                slotSelections = ReprintAMSMatcher.autoMap(requirements: activeRequirements, options: effectiveSlotOptions)
                syncDefaultSingleRelayTray()
            }
            .onChange(of: mode) {
                if mode == .relayNow {
                    slotSelections = slotSelections.filter { !(128...135).contains($0.value) }
                    let used = Set(slotSelections.values)
                    let availableOptions = effectiveSlotOptions.filter { !used.contains($0.globalID) }
                    let missingReqs = activeRequirements.filter { slotSelections[$0.slotId] == nil }
                    let auto = ReprintAMSMatcher.autoMap(requirements: missingReqs, options: availableOptions)
                    for (slotID, gid) in auto {
                        slotSelections[slotID] = gid
                    }
                    syncDefaultSingleRelayTray()
                }
            }
            .onDisappear {
                relayPollTask?.cancel()
                relayPollTask = nil
            }
            .task { await loadRequirements() }
        }
        .preferredColorScheme(appearance.colorScheme)
    }

    private func syncModeForSelectedPrinter() {
        guard let selectedPrinter else { return }
        if selectedPrinter.canPrintViaRelay && selectedPrinter.lacksDeveloperMode {
            mode = .relayNow
        } else if mode == .relayNow && !selectedPrinter.canPrintViaRelay {
            mode = .queueNext
        }
    }

    private func syncDefaultSingleRelayTray() {
        let supported = slotOptions.filter { !(128...135).contains($0.globalID) }
        if let current = singleRelayTrayID, supported.contains(where: { $0.globalID == current }) {
            return
        }
        singleRelayTrayID = supported.first?.globalID
    }

    @ViewBuilder
    private var singleRelaySlotPicker: some View {
        let supported = slotOptions.filter { !(128...135).contains($0.globalID) }
        if supported.isEmpty {
            Text("No loaded AMS or external spool found for this printer.")
                .foregroundStyle(NCColor.textTertiary)
        } else {
            Picker(String(localized: "Filament Slot"), selection: $singleRelayTrayID) {
                ForEach(supported) { option in
                    let label = option.material.isEmpty ? option.label : "\(option.label) · \(option.material)"
                    Text(label).tag(Optional(option.globalID))
                }
            }
        }
    }

    @ViewBuilder
    private func filamentRow(_ req: BambuddyRequiredFilamentDTO) -> some View {
        let options = effectiveSlotOptions
        let chosenGlobalID = slotSelections[req.slotId]
        let chosenOption = chosenGlobalID.flatMap { gid in options.first { $0.globalID == gid } }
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
                    if mode != .relayNow {
                        Button {
                            slotSelections.removeValue(forKey: req.slotId)
                        } label: {
                            Label(String(localized: "Auto (Server)", comment: "Reprint AMS picker: let server auto-match"), systemImage: chosenGlobalID == nil ? "checkmark" : "wand.and.stars")
                        }
                        if !options.isEmpty {
                            Divider()
                        }
                    }
                    if !options.isEmpty {
                        ForEach(options) { option in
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
                        Text(chosenOption?.label ?? (mode == .relayNow ? String(localized: "Choose Slot") : String(localized: "Auto", comment: "Reprint AMS picker value when auto")))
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
            slotSelections = ReprintAMSMatcher.autoMap(requirements: activeRequirements, options: effectiveSlotOptions)
        } catch {
            requirementsError = String(localized: "Couldn't read filament slots; your server will match automatically.", comment: "Reprint sheet non-fatal error when filament-requirements fails")
        }
        syncDefaultSingleRelayTray()
        isLoadingRequirements = false
    }

    private func startRelayPrint() {
        guard let mapping = relayAMSMapping, relayValidationError == nil else { return }
        relayPollTask?.cancel()
        isSubmitting = true
        submitError = nil
        relayJobStage = "downloading"

        let relaySource: RelayControlClient.PrintSource
        let sourceID: Int
        let plateID: Int?
        switch source {
        case .archive(let record):
            guard let archiveID = record.archiveID else {
                isSubmitting = false
                return
            }
            relaySource = .archive
            sourceID = archiveID
            plateID = record.plateID
        case .library(let file):
            relaySource = .library
            sourceID = file.id
            plateID = nil
        }

        let targetPrinterID = selectedPrinterID
        relayPollTask = Task {
            defer {
                isSubmitting = false
                relayJobStage = nil
                relayPollTask = nil
            }
            do {
                let useAms = !(mapping.count == 1 && (mapping[0] == 254 || mapping[0] == 255))
                var job = try await store.startPrintViaRelay(
                    source: relaySource,
                    id: sourceID,
                    printerID: targetPrinterID,
                    plateID: plateID,
                    amsMapping: mapping,
                    useAms: useAms,
                    allowColorMismatch: allowColorMismatch
                )
                relayJobStage = job.stage

                for _ in 0..<180 {
                    try Task.checkCancellation()
                    if job.isSucceeded {
                        await store.loadPrints()
                        dismiss()
                        return
                    }
                    if job.isFailed {
                        submitError = job.error ?? String(localized: "Failed to start print via relay.")
                        return
                    }
                    try await Task.sleep(for: .seconds(2))
                    job = try await store.relayPrintJobStatus(jobId: job.jobId)
                    relayJobStage = job.stage
                }
                submitError = String(localized: "Timed out waiting for the relay to start the print.")
            } catch is CancellationError {
                return
            } catch {
                submitError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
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
