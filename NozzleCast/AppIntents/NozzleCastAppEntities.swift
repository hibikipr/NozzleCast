import os
import AppIntents
import CoreSpotlight
import CoreTransferable
import Foundation

// MARK: - Intent Errors

nonisolated enum NozzleCastIntentError: Error, CustomLocalizedStringResourceConvertible, Sendable, Equatable {
    case printerNotFound
    case spoolNotFound
    case noRecentPrintableVerdict
    case notPrintingOrPaused
    case developerModeRequired(String)
    case notConnected
    case serverRejected(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .printerNotFound:
            "That printer isn't in NozzleCast right now."
        case .spoolNotFound:
            "That filament spool isn't in your inventory."
        case .noRecentPrintableVerdict:
            "There's no recent finished print on this printer awaiting a rating."
        case .notPrintingOrPaused:
            "Nothing is currently printing or paused on that printer."
        case .developerModeRequired(let name):
            "Developer LAN mode is off on \(name), so it won't accept remote print commands."
        case .notConnected:
            "NozzleCast isn't connected to your Bambuddy server."
        case .serverRejected(let message):
            "\(message)"
        }
    }
}

// MARK: - Printer Entity

struct NozzleCastPrinterEntity: IndexedEntity, Transferable, Sendable, Hashable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: "Printer",
        numericFormat: "\(placeholder: .int) printers"
    )

    static let defaultQuery = NozzleCastPrinterQuery()

    let id: String

    @Property(title: "Name")
    var name: String

    @Property(title: "Model")
    var model: String

    @Property(title: "Status")
    var status: String

    @Property(title: "Current Job")
    var jobName: String?

    @Property(title: "Progress")
    var progressPercent: Int?

    @Property(title: "Time Remaining")
    var etaText: String?

    @Property(title: "Layer")
    var layerText: String?

    @Property(title: "Stage")
    var stageDetail: String?

    @Property(title: "Nozzle Temperature")
    var nozzleTempC: Int

    @Property(title: "Bed Temperature")
    var bedTempC: Int

    @Property(title: "Chamber Light On")
    var lightOn: Bool

    @Property(title: "Warning Count")
    var warningCount: Int

    @Property(title: "Due Maintenance Count")
    var dueMaintenanceCount: Int

    @Property(title: "Awaiting Plate Clear")
    var awaitingPlateClear: Bool

    @Property(title: "Developer Mode Off")
    var lacksDeveloperMode: Bool

    init(
        id: String,
        name: String,
        model: String,
        status: String,
        jobName: String? = nil,
        progressPercent: Int? = nil,
        etaText: String? = nil,
        layerText: String? = nil,
        stageDetail: String? = nil,
        nozzleTempC: Int,
        bedTempC: Int,
        lightOn: Bool,
        warningCount: Int = 0,
        dueMaintenanceCount: Int = 0,
        awaitingPlateClear: Bool = false,
        lacksDeveloperMode: Bool = false
    ) {
        self.id = id
        self.name = name
        self.model = model
        self.status = status
        self.jobName = jobName
        self.progressPercent = progressPercent
        self.etaText = etaText
        self.layerText = layerText
        self.stageDetail = stageDetail
        self.nozzleTempC = nozzleTempC
        self.bedTempC = bedTempC
        self.lightOn = lightOn
        self.warningCount = warningCount
        self.dueMaintenanceCount = dueMaintenanceCount
        self.awaitingPlateClear = awaitingPlateClear
        self.lacksDeveloperMode = lacksDeveloperMode
    }

    @MainActor
    init(printer: Printer) {
        let percent = printer.progress.map { Int(($0 * 100).rounded()) }
        let layer: String? = if let current = printer.currentLayer, let total = printer.totalLayers, total > 0 {
            "\(current)/\(total)"
        } else {
            nil
        }
        let warnings = printer.hmsErrors.filter { $0.level == .error || $0.level == .warning }.count
        let dueMaint = printer.maintenanceTasks.filter(\.isDue).count

        self.init(
            id: printer.id,
            name: printer.name,
            model: printer.model,
            status: printer.state.label,
            jobName: printer.jobFileName,
            progressPercent: percent,
            etaText: printer.etaDescription,
            layerText: layer,
            stageDetail: printer.stageDetail,
            nozzleTempC: printer.nozzle.current,
            bedTempC: printer.bed.current,
            lightOn: printer.lightOn,
            warningCount: warnings,
            dueMaintenanceCount: dueMaint,
            awaitingPlateClear: printer.awaitingPlateClear,
            lacksDeveloperMode: printer.lacksDeveloperMode
        )
    }

    var displayRepresentation: DisplayRepresentation {
        let subtitle: String
        if let jobName, let progressPercent {
            subtitle = "\(jobName) · \(progressPercent)%"
        } else if let jobName {
            subtitle = "\(jobName) · \(status)"
        } else {
            subtitle = "\(model) · \(status)"
        }
        let symbol = warningCount > 0 ? "exclamationmark.triangle.fill" : "printer.fill"
        return DisplayRepresentation(
            title: "\(name)",
            subtitle: "\(subtitle)",
            image: .init(systemName: symbol)
        )
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = defaultAttributeSet
        attributes.title = name
        attributes.displayName = name
        var parts = ["\(model) · \(status)"]
        if let jobName {
            parts.append(jobName)
        }
        if let progressPercent {
            parts.append("\(progressPercent)%")
        }
        if let etaText {
            parts.append("\(etaText) left")
        }
        attributes.contentDescription = parts.joined(separator: " · ")

        var keywords = [name, model, status, "3D printer", "Bambu", "NozzleCast"]
        if let jobName { keywords.append(jobName) }
        if warningCount > 0 { keywords.append("warning") }
        if dueMaintenanceCount > 0 { keywords.append("maintenance") }
        attributes.keywords = keywords
        return attributes
    }

    var shareSummary: String {
        var lines = ["\(name) (\(model)) — \(status)"]
        if let jobName {
            var jobLine = "Job: \(jobName)"
            if let progressPercent { jobLine += " (\(progressPercent)%)" }
            if let etaText { jobLine += " · \(etaText) remaining" }
            lines.append(jobLine)
        }
        lines.append("Nozzle \(nozzleTempC)°C · Bed \(bedTempC)°C")
        return lines.joined(separator: "\n")
    }

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.shareSummary)
    }

    static func == (lhs: NozzleCastPrinterEntity, rhs: NozzleCastPrinterEntity) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// MARK: - Spool Entity

struct SpoolEntity: IndexedEntity, Transferable, Sendable, Hashable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: "Filament Spool",
        numericFormat: "\(placeholder: .int) spools"
    )

    static let defaultQuery = SpoolEntityQuery()

    let id: String

    @Property(title: "Color")
    var colorName: String

    @Property(title: "Color Hex")
    var colorHex: String

    @Property(title: "Material")
    var material: String

    @Property(title: "Material Profile")
    var materialWithSubtype: String

    @Property(title: "Brand")
    var brand: String

    @Property(title: "Remaining Grams")
    var remainingGrams: Int

    @Property(title: "Net Weight Grams")
    var netWeightGrams: Int

    @Property(title: "Remaining Percent")
    var remainingPercent: Int

    @Property(title: "Low Stock")
    var isLowStock: Bool

    @Property(title: "Location")
    var locationDescription: String

    @Property(title: "Effect")
    var effectType: String?

    @Property(title: "Material Number")
    var materialNumber: String?

    init(
        id: String,
        colorName: String,
        colorHex: String,
        material: String,
        materialWithSubtype: String,
        brand: String,
        remainingGrams: Int,
        netWeightGrams: Int,
        remainingPercent: Int,
        isLowStock: Bool,
        locationDescription: String,
        effectType: String? = nil,
        materialNumber: String? = nil
    ) {
        self.id = id
        self.colorName = colorName
        self.colorHex = colorHex
        self.material = material
        self.materialWithSubtype = materialWithSubtype
        self.brand = brand
        self.remainingGrams = remainingGrams
        self.netWeightGrams = netWeightGrams
        self.remainingPercent = remainingPercent
        self.isLowStock = isLowStock
        self.locationDescription = locationDescription
        self.effectType = effectType
        self.materialNumber = materialNumber
    }

    @MainActor
    init(spool: Spool, locationDescription: String) {
        self.init(
            id: spool.id,
            colorName: spool.colorName,
            colorHex: spool.colorHex,
            material: spool.material,
            materialWithSubtype: spool.materialWithSubtype,
            brand: spool.brand,
            remainingGrams: spool.remainingGrams,
            netWeightGrams: spool.netWeightGrams,
            remainingPercent: spool.remainingPercent,
            isLowStock: spool.isLowStock,
            locationDescription: locationDescription,
            effectType: spool.effectType,
            materialNumber: spool.materialNumber
        )
    }

    var displayRepresentation: DisplayRepresentation {
        let title = "\(brand) \(materialWithSubtype) — \(colorName)"
        let subtitle = "\(remainingGrams)g (\(remainingPercent)%) · \(locationDescription)"
        let symbol = isLowStock ? "exclamationmark.circle.fill" : "circle.grid.cross.fill"
        return DisplayRepresentation(
            title: "\(title)",
            subtitle: "\(subtitle)",
            image: .init(systemName: symbol)
        )
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = defaultAttributeSet
        attributes.title = "\(brand) \(materialWithSubtype) · \(colorName)"
        attributes.displayName = attributes.title
        attributes.contentDescription = "\(remainingGrams)g of \(netWeightGrams)g remaining (\(remainingPercent)%) · \(locationDescription)"

        var keywords = [
            brand,
            material,
            materialWithSubtype,
            colorName,
            locationDescription,
            "filament",
            "spool",
            "NozzleCast",
        ]
        if let effectType, !effectType.isEmpty { keywords.append(effectType) }
        if let materialNumber, !materialNumber.isEmpty { keywords.append(materialNumber) }
        if isLowStock { keywords.append("low stock") }
        attributes.keywords = keywords
        return attributes
    }

    var shareSummary: String {
        "\(brand) \(materialWithSubtype) (\(colorName)) — \(remainingGrams)g / \(netWeightGrams)g (\(remainingPercent)%) · \(locationDescription)"
    }

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.shareSummary)
    }

    static func == (lhs: SpoolEntity, rhs: SpoolEntity) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// MARK: - Print Record Entity

struct PrintRecordEntity: IndexedEntity, Sendable, Hashable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: "Print",
        numericFormat: "\(placeholder: .int) prints"
    )

    static let defaultQuery = PrintRecordEntityQuery()

    let id: String

    @Property(title: "Job Name")
    var name: String

    @Property(title: "Printer")
    var printerName: String?

    @Property(title: "Outcome")
    var outcomeText: String

    @Property(title: "Filament")
    var filamentType: String?

    @Property(title: "Filament Grams")
    var filamentGrams: Int?

    @Property(title: "Finished")
    var finishedAt: Date?

    @Property(title: "Verdict")
    var verdictText: String?

    init(
        id: String,
        name: String,
        printerName: String? = nil,
        outcomeText: String,
        filamentType: String? = nil,
        filamentGrams: Int? = nil,
        finishedAt: Date? = nil,
        verdictText: String? = nil
    ) {
        self.id = id
        self.name = name
        self.printerName = printerName
        self.outcomeText = outcomeText
        self.filamentType = filamentType
        self.filamentGrams = filamentGrams
        self.finishedAt = finishedAt
        self.verdictText = verdictText
    }

    @MainActor
    init(record: PrintRecord) {
        let outcome: String = switch record.outcome {
        case .completed: "Completed"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        case .other(let raw): raw.capitalized
        }
        let verdict: String? = switch record.verdict {
        case .good: "Good"
        case .reject: "Reject"
        case nil: nil
        }
        self.init(
            id: record.id,
            name: record.name,
            printerName: record.printerName,
            outcomeText: outcome,
            filamentType: record.filamentType,
            filamentGrams: record.filamentGrams.map { Int($0.rounded()) },
            finishedAt: record.finishedAt,
            verdictText: verdict
        )
    }

    var displayRepresentation: DisplayRepresentation {
        let parts = [printerName, outcomeText, filamentType].compactMap { $0 }.filter { !$0.isEmpty }
        return DisplayRepresentation(
            title: "\(name)",
            subtitle: "\(parts.joined(separator: " · "))",
            image: .init(systemName: "doc.text.fill")
        )
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = defaultAttributeSet
        attributes.title = name
        attributes.displayName = name
        var parts = [outcomeText]
        if let printerName, !printerName.isEmpty { parts.append(printerName) }
        if let filamentType, !filamentType.isEmpty { parts.append(filamentType) }
        if let filamentGrams { parts.append("\(filamentGrams)g") }
        attributes.contentDescription = parts.joined(separator: " · ")

        var keywords = [name, outcomeText, "print", "3D print", "NozzleCast"]
        if let printerName, !printerName.isEmpty { keywords.append(printerName) }
        if let filamentType, !filamentType.isEmpty { keywords.append(filamentType) }
        if let verdictText { keywords.append(verdictText) }
        attributes.keywords = keywords
        return attributes
    }

    static func == (lhs: PrintRecordEntity, rhs: PrintRecordEntity) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// MARK: - Pure Search & Filtering Helpers

enum NozzleCastEntityMatcher {
    static func matchPrinters(_ entities: [NozzleCastPrinterEntity], query: String) -> [NozzleCastPrinterEntity] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return entities }
        return entities.filter { entity in
            entity.name.localizedCaseInsensitiveContains(needle)
                || entity.model.localizedCaseInsensitiveContains(needle)
                || entity.status.localizedCaseInsensitiveContains(needle)
                || (entity.jobName?.localizedCaseInsensitiveContains(needle) == true)
        }
    }

    static func matchSpools(_ entities: [SpoolEntity], query: String) -> [SpoolEntity] {
        let tokens = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard !tokens.isEmpty else { return entities }
        return entities.filter { entity in
            let haystack = [
                entity.brand,
                entity.material,
                entity.materialWithSubtype,
                entity.colorName,
                entity.locationDescription,
                entity.effectType ?? "",
                entity.materialNumber ?? "",
                entity.isLowStock ? "low stock" : "",
            ].joined(separator: " ")
            return tokens.allSatisfy { haystack.localizedCaseInsensitiveContains($0) }
        }
    }

    static func filterSpools(
        _ entities: [SpoolEntity],
        material: String?,
        color: String?,
        brand: String?,
        lowStockOnly: Bool
    ) -> [SpoolEntity] {
        let mat = material?.trimmingCharacters(in: .whitespacesAndNewlines)
        let col = color?.trimmingCharacters(in: .whitespacesAndNewlines)
        let brd = brand?.trimmingCharacters(in: .whitespacesAndNewlines)
        return entities.filter { entity in
            if lowStockOnly, !entity.isLowStock { return false }
            if let mat, !mat.isEmpty {
                let directMatch = entity.material.localizedCaseInsensitiveContains(mat)
                    || entity.materialWithSubtype.localizedCaseInsensitiveContains(mat)
                let familyMatch = MaterialFamily.same(entity.material, mat)
                if !directMatch && !familyMatch { return false }
            }
            if let col, !col.isEmpty {
                if !entity.colorName.localizedCaseInsensitiveContains(col) { return false }
            }
            if let brd, !brd.isEmpty {
                if !entity.brand.localizedCaseInsensitiveContains(brd) { return false }
            }
            return true
        }
    }

    static func matchPrintRecords(_ entities: [PrintRecordEntity], query: String) -> [PrintRecordEntity] {
        let tokens = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard !tokens.isEmpty else { return entities }
        return entities.filter { entity in
            let haystack = [
                entity.name,
                entity.printerName ?? "",
                entity.outcomeText,
                entity.filamentType ?? "",
                entity.verdictText ?? "",
            ].joined(separator: " ")
            return tokens.allSatisfy { haystack.localizedCaseInsensitiveContains($0) }
        }
    }
}

// MARK: - Entity Queries

struct NozzleCastPrinterQuery: EntityStringQuery {
    @Dependency
    var store: AppStore

    func entities(for identifiers: [NozzleCastPrinterEntity.ID]) async throws -> [NozzleCastPrinterEntity] {
        let idSet = Set(identifiers)
        return await MainActor.run {
            store.printers.filter { idSet.contains($0.id) }.map { NozzleCastPrinterEntity(printer: $0) }
        }
    }

    func suggestedEntities() async throws -> [NozzleCastPrinterEntity] {
        await store.ensureLoadedForIntent()
        return await MainActor.run {
            store.printers.map { NozzleCastPrinterEntity(printer: $0) }
        }
    }

    func entities(matching string: String) async throws -> [NozzleCastPrinterEntity] {
        await store.ensureLoadedForIntent()
        return await MainActor.run {
            let all = store.printers.map { NozzleCastPrinterEntity(printer: $0) }
            return NozzleCastEntityMatcher.matchPrinters(all, query: string)
        }
    }
}

@available(iOS 27.0, *)
extension NozzleCastPrinterQuery: IndexedEntityQuery {
    func reindexEntities(
        for identifiers: [NozzleCastPrinterEntity.ID],
        indexDescription: CSSearchableIndexDescription
    ) async throws {
        let items = try await entities(for: identifiers)
        guard !items.isEmpty else { return }
        try await CSSearchableIndex.default().indexAppEntities(items)
    }

    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        await store.ensureLoadedForIntent()
        let items = await MainActor.run {
            store.printers.map(NozzleCastPrinterEntity.init)
        }
        guard !items.isEmpty else { return }
        try await CSSearchableIndex.default().indexAppEntities(items)
    }
}

struct SpoolEntityQuery: EntityStringQuery {
    @Dependency
    var store: AppStore

    func entities(for identifiers: [SpoolEntity.ID]) async throws -> [SpoolEntity] {
        let idSet = Set(identifiers)
        return await MainActor.run {
            Self.entities(in: store, filtering: { idSet.contains($0.id) })
        }
    }

    func suggestedEntities() async throws -> [SpoolEntity] {
        await store.ensureLoadedForIntent()
        return await MainActor.run {
            Self.entities(in: store).prefix(25).map { $0 }
        }
    }

    func entities(matching string: String) async throws -> [SpoolEntity] {
        await store.ensureLoadedForIntent()
        return await MainActor.run {
            let all = Self.entities(in: store)
            return NozzleCastEntityMatcher.matchSpools(all, query: string)
        }
    }

    @MainActor
    static func entities(in store: AppStore, filtering predicate: (Spool) -> Bool = { _ in true }) -> [SpoolEntity] {
        store.spools.filter(predicate).map { spool in
            let location = spool.locationCaption(
                printerName: { store.printerName($0) },
                amsUnitName: { store.amsUnitName(printerID: $0, amsIndex: $1) }
            )
            return SpoolEntity(spool: spool, locationDescription: location)
        }
    }
}

@available(iOS 27.0, *)
extension SpoolEntityQuery: IndexedEntityQuery {
    func reindexEntities(
        for identifiers: [SpoolEntity.ID],
        indexDescription: CSSearchableIndexDescription
    ) async throws {
        let items = try await entities(for: identifiers)
        guard !items.isEmpty else { return }
        try await CSSearchableIndex.default().indexAppEntities(items)
    }

    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        await store.ensureLoadedForIntent()
        let items = await MainActor.run { SpoolEntityQuery.entities(in: store) }
        guard !items.isEmpty else { return }
        try await CSSearchableIndex.default().indexAppEntities(items)
    }
}

struct PrintRecordEntityQuery: EntityStringQuery {
    @Dependency
    var store: AppStore

    func entities(for identifiers: [PrintRecordEntity.ID]) async throws -> [PrintRecordEntity] {
        let idSet = Set(identifiers)
        return await MainActor.run {
            store.printHistory.filter { idSet.contains($0.id) }.map { PrintRecordEntity(record: $0) }
        }
    }

    func suggestedEntities() async throws -> [PrintRecordEntity] {
        await store.ensureLoadedForIntent(includePrints: true)
        return await MainActor.run {
            store.printHistory.prefix(25).map { PrintRecordEntity(record: $0) }
        }
    }

    func entities(matching string: String) async throws -> [PrintRecordEntity] {
        await store.ensureLoadedForIntent(includePrints: true)
        return await MainActor.run {
            let all = store.printHistory.map { PrintRecordEntity(record: $0) }
            return NozzleCastEntityMatcher.matchPrintRecords(all, query: string)
        }
    }
}

@available(iOS 27.0, *)
extension PrintRecordEntityQuery: IndexedEntityQuery {
    func reindexEntities(
        for identifiers: [PrintRecordEntity.ID],
        indexDescription: CSSearchableIndexDescription
    ) async throws {
        let items = try await entities(for: identifiers)
        guard !items.isEmpty else { return }
        try await CSSearchableIndex.default().indexAppEntities(items)
    }

    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        await store.ensureLoadedForIntent(includePrints: true)
        let items = await MainActor.run {
            store.printHistory.prefix(50).map(PrintRecordEntity.init)
        }
        guard !items.isEmpty else { return }
        try await CSSearchableIndex.default().indexAppEntities(items)
    }
}

// MARK: - CoreSpotlight Index Coordinator

final class NozzleCastSpotlightIndexer {
    static let shared = NozzleCastSpotlightIndexer()

    private var lastPrinterIDs: Set<String> = []
    private var lastPrinterFingerprints: [String: String] = [:]
    private var lastSpoolIDs: Set<String> = []
    private var lastSpoolFingerprints: [String: String] = [:]
    private var lastPrintIDs: Set<String> = []
    private var lastPrintFingerprints: [String: String] = [:]
    private var pendingTask: Task<Void, Never>?

    nonisolated static func shouldSkipIndexing(isDemoData: Bool) -> Bool {
        if isDemoData { return true }
        return ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    @MainActor
    func scheduleSync(printers: [Printer], spools: [Spool], prints: [PrintRecord], isDemoData: Bool) {
        guard !Self.shouldSkipIndexing(isDemoData: isDemoData) else { return }

        var printerNamesByID: [String: String] = [:]
        var printersByID: [String: Printer] = [:]
        for p in printers {
            printerNamesByID[p.id] = p.name
            printersByID[p.id] = p
        }

        let printerEntities = printers.map(NozzleCastPrinterEntity.init)
        let spoolEntities = spools.map { spool in
            let location = spool.locationCaption(
                printerName: { printerNamesByID[$0] },
                amsUnitName: { printersByID[$0]?.amsUnitName(amsIndex: $1) }
            )
            return SpoolEntity(spool: spool, locationDescription: location)
        }
        let printEntities = prints.prefix(50).map(PrintRecordEntity.init)

        enqueueSync(
            printers: printerEntities,
            spools: spoolEntities,
            prints: printEntities
        )
    }

    private func enqueueSync(
        printers: [NozzleCastPrinterEntity],
        spools: [SpoolEntity],
        prints: [PrintRecordEntity]
    ) {
        pendingTask?.cancel()
        pendingTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await performSync(printers: printers, spools: spools, prints: prints)
        }
    }

    private func performSync(
        printers: [NozzleCastPrinterEntity],
        spools: [SpoolEntity],
        prints: [PrintRecordEntity]
    ) async {
        let index = CSSearchableIndex.default()

        let printerMap = Dictionary(uniqueKeysWithValues: printers.map { ($0.id, Self.fingerprint($0)) })
        let changedPrinters = printers.filter { lastPrinterFingerprints[$0.id] != printerMap[$0.id] }
        let removedPrinters = Array(lastPrinterIDs.subtracting(printerMap.keys))

        let spoolMap = Dictionary(uniqueKeysWithValues: spools.map { ($0.id, Self.fingerprint($0)) })
        let changedSpools = spools.filter { lastSpoolFingerprints[$0.id] != spoolMap[$0.id] }
        let removedSpools = Array(lastSpoolIDs.subtracting(spoolMap.keys))

        let printMap = Dictionary(uniqueKeysWithValues: prints.map { ($0.id, Self.fingerprint($0)) })
        let changedPrints = prints.filter { lastPrintFingerprints[$0.id] != printMap[$0.id] }
        let removedPrints = Array(lastPrintIDs.subtracting(printMap.keys))

        do {
            if !changedPrinters.isEmpty { try await index.indexAppEntities(changedPrinters) }
            if !removedPrinters.isEmpty {
                try await index.deleteAppEntities(identifiedBy: removedPrinters, ofType: NozzleCastPrinterEntity.self)
            }
            if !changedSpools.isEmpty { try await index.indexAppEntities(changedSpools) }
            if !removedSpools.isEmpty {
                try await index.deleteAppEntities(identifiedBy: removedSpools, ofType: SpoolEntity.self)
            }
            if !changedPrints.isEmpty { try await index.indexAppEntities(changedPrints) }
            if !removedPrints.isEmpty {
                try await index.deleteAppEntities(identifiedBy: removedPrints, ofType: PrintRecordEntity.self)
            }

            lastPrinterIDs = Set(printerMap.keys)
            lastPrinterFingerprints = printerMap
            lastSpoolIDs = Set(spoolMap.keys)
            lastSpoolFingerprints = spoolMap
            lastPrintIDs = Set(printMap.keys)
            lastPrintFingerprints = printMap
        } catch {
            AppLog.intents.error("Spotlight indexing failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    private static func fingerprint(_ p: NozzleCastPrinterEntity) -> String {
        "\(p.name)|\(p.model)|\(p.status)|\(p.jobName ?? "")|\(p.progressPercent ?? -1)|\(p.warningCount)|\(p.dueMaintenanceCount)|\(p.awaitingPlateClear)"
    }

    private static func fingerprint(_ s: SpoolEntity) -> String {
        "\(s.brand)|\(s.materialWithSubtype)|\(s.colorName)|\(s.remainingPercent)|\(s.isLowStock)|\(s.locationDescription)|\(s.effectType ?? "")|\(s.materialNumber ?? "")"
    }

    private static func fingerprint(_ r: PrintRecordEntity) -> String {
        "\(r.name)|\(r.printerName ?? "")|\(r.outcomeText)|\(r.filamentType ?? "")|\(r.verdictText ?? "")"
    }
}
