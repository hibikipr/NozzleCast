import AppIntents
import CoreSpotlight
import Foundation
import Testing
import NozzleCastShared
@testable import NozzleCast

struct SiriAndAppleIntelligenceTests {
    private static func makeDemoStore() -> AppStore {
        let store = AppStore(config: BambuddyConfig(), autoConnect: false)
        store.loadMockData()
        return store
    }

    // MARK: - Entities, Attributes & Transferable

    @Test func printerEntityMapsMetadataAttributesAndTransferSummary() {
        let printer = Printer(
            id: "bb-42",
            name: "Studio X1C",
            model: "X1 Carbon",
            state: .printing,
            jobFileName: "Voron_Mount.3mf",
            progress: 0.74,
            etaMinutesRemaining: 45,
            currentLayer: 140,
            totalLayers: 200,
            stageDetail: "Printing outer wall",
            nozzle: TemperatureReading(current: 220, target: 220),
            bed: TemperatureReading(current: 60, target: 60),
            lightOn: true,
            amsUnits: [],
            hmsErrors: [
                HMSError(fullCode: "0300010000010001", severity: 2, description: "Filament tangle")
            ],
            maintenanceTasks: [
                MaintenanceTask(
                    id: 1,
                    name: "Lubricate lead screws",
                    symbol: "drop.fill",
                    wikiURL: nil,
                    interval: .printHours(200),
                    elapsed: 210,
                    remaining: -10,
                    isDue: true,
                    isWarning: false,
                    lastPerformedAt: nil
                )
            ]
        )

        let entity = NozzleCastPrinterEntity(printer: printer)
        #expect(entity.id == "bb-42")
        #expect(entity.progressPercent == 74)
        #expect(entity.layerText == "140/200")
        #expect(entity.warningCount == 1)
        #expect(entity.dueMaintenanceCount == 1)
        #expect(entity.shareSummary.contains("Studio X1C"))
        #expect(entity.shareSummary.contains("Voron_Mount.3mf"))
        #expect(entity.shareSummary.contains("74%"))

        let attrs = entity.attributeSet
        #expect(attrs.title == "Studio X1C")
        #expect(attrs.contentDescription?.contains("Voron_Mount.3mf") == true)
        #expect(attrs.keywords?.contains("warning") == true)
        #expect(attrs.keywords?.contains("maintenance") == true)
    }

    @Test func spoolEntityAndPrintRecordEntityMapAttributes() {
        let spool = Spool(
            id: "s-7",
            material: "PETG",
            colorName: "Signal Orange",
            colorHex: "#FF6B00",
            brand: "Polymaker",
            remainingPercent: 18,
            netWeightGrams: 1000,
            location: .ams(printerID: "bb-1", amsIndex: 0, trayIndex: 2),
            subtype: "PETG HF",
            effectType: "matte",
            isLowStock: true,
            materialNumber: "PB01234"
        )
        let spoolEntity = SpoolEntity(spool: spool, locationDescription: "Studio X1C · AMS 1 · Slot 3")
        #expect(spoolEntity.remainingGrams == 180)
        #expect(spoolEntity.isLowStock == true)
        #expect(spoolEntity.shareSummary.contains("Polymaker"))
        #expect(spoolEntity.attributeSet.keywords?.contains("low stock") == true)
        #expect(spoolEntity.attributeSet.keywords?.contains("PB01234") == true)

        let record = PrintRecord(
            id: "run-9",
            logID: 9,
            archiveID: 99,
            name: "Gridfinity_Bin.3mf",
            printerID: "bb-1",
            printerName: "Studio X1C",
            outcome: .completed,
            startedAt: nil,
            finishedAt: .now,
            duration: 3600,
            filamentGrams: 84,
            filamentType: "PLA",
            filamentColorHex: "#FFFFFF",
            cost: nil,
            failureReason: nil,
            verdict: .good,
            acceptsVerdict: true
        )
        let recordEntity = PrintRecordEntity(record: record)
        #expect(recordEntity.outcomeText == "Completed")
        #expect(recordEntity.verdictText == "Good")
        #expect(recordEntity.attributeSet.title == "Gridfinity_Bin.3mf")
        #expect(recordEntity.attributeSet.keywords?.contains("Studio X1C") == true)
    }

    // MARK: - Entity Matching & Filtering

    @Test func entityMatchersFilterPrintersSpoolsAndPrintsAccurately() {
        let printers = [
            NozzleCastPrinterEntity(id: "1", name: "Alpha H2C", model: "H2C", status: "Printing", jobName: "Gearbox.3mf", progressPercent: 50, nozzleTempC: 220, bedTempC: 60, lightOn: true),
            NozzleCastPrinterEntity(id: "2", name: "Garage A1", model: "A1", status: "Idle", jobName: nil, nozzleTempC: 30, bedTempC: 25, lightOn: false),
        ]
        #expect(NozzleCastEntityMatcher.matchPrinters(printers, query: "gearbox").map(\.id) == ["1"])
        #expect(NozzleCastEntityMatcher.matchPrinters(printers, query: "A1").map(\.id) == ["2"])

        let spools = [
            SpoolEntity(id: "sp1", colorName: "Matte Charcoal", colorHex: "#222222", material: "PLA", materialWithSubtype: "PLA Matte", brand: "Bambu Lab", remainingGrams: 120, netWeightGrams: 1000, remainingPercent: 12, isLowStock: true, locationDescription: "Alpha H2C · AMS 1 · Slot 1"),
            SpoolEntity(id: "sp2", colorName: "Translucent Blue", colorHex: "#0066CC", material: "PETG-HF", materialWithSubtype: "PETG HF", brand: "eSUN", remainingGrams: 850, netWeightGrams: 1000, remainingPercent: 85, isLowStock: false, locationDescription: "In storage · Shelf B"),
        ]
        #expect(NozzleCastEntityMatcher.matchSpools(spools, query: "bambu charcoal").map(\.id) == ["sp1"])
        #expect(NozzleCastEntityMatcher.filterSpools(spools, material: "PETG", color: "blue", brand: nil, lowStockOnly: false).map(\.id) == ["sp2"])
        #expect(NozzleCastEntityMatcher.filterSpools(spools, material: nil, color: nil, brand: nil, lowStockOnly: true).map(\.id) == ["sp1"])
        #expect(NozzleCastEntityMatcher.filterSpools(spools, material: "ABS", color: nil, brand: nil, lowStockOnly: false).isEmpty)

        let prints = [
            PrintRecordEntity(id: "r1", name: "CableClip.3mf", printerName: "Alpha H2C", outcomeText: "Completed", filamentType: "PETG"),
            PrintRecordEntity(id: "r2", name: "Benchy.3mf", printerName: "Garage A1", outcomeText: "Failed", filamentType: "PLA"),
        ]
        #expect(NozzleCastEntityMatcher.matchPrintRecords(prints, query: "failed benchy").map(\.id) == ["r2"])
    }

    // MARK: - AppStore Intent Helpers & Deep Linking

    @Test func appStoreIntentHelpersEnforceSafetyAndMutateDemoState() async throws {
        let store = Self.makeDemoStore()
        let firstPrinter = try #require(store.printers.first)
        let originalLight = firstPrinter.lightOn

        let newLight = try await store.setChamberLightForIntent(printerID: firstPrinter.id, on: !originalLight)
        #expect(newLight == !originalLight)
        #expect(store.printer(firstPrinter.id)?.lightOn == !originalLight)

        // Developer LAN mode off must block pause/resume and stop commands.
        var lockedPrinter = firstPrinter
        lockedPrinter.state = .printing
        lockedPrinter.lacksDeveloperMode = true
        store.printers[0] = lockedPrinter

        await #expect(throws: NozzleCastIntentError.developerModeRequired(lockedPrinter.name)) {
            try await store.setPauseStateForIntent(printerID: lockedPrinter.id, pause: true)
        }
        await #expect(throws: NozzleCastIntentError.developerModeRequired(lockedPrinter.name)) {
            try await store.stopPrintForIntent(printerID: lockedPrinter.id)
        }

        // With Developer LAN mode available, pause/resume, stop, and clear plate work in demo mode.
        store.printers[0].lacksDeveloperMode = false
        try await store.setPauseStateForIntent(printerID: lockedPrinter.id, pause: true)
        #expect(store.printer(lockedPrinter.id)?.state == .paused)

        try await store.stopPrintForIntent(printerID: lockedPrinter.id)
        #expect(store.printer(lockedPrinter.id)?.state == .idle)

        store.printers[0].awaitingPlateClear = true
        try await store.clearPlateForIntent(printerID: lockedPrinter.id)
        #expect(store.printer(lockedPrinter.id)?.awaitingPlateClear == false)

        // Shopping list intent adds once and rejects duplicates cleanly.
        let spool = try #require(store.spools.first)
        let addedFirst = try await store.addToShoppingListForIntent(spoolID: spool.id)
        let addedSecond = try await store.addToShoppingListForIntent(spoolID: spool.id)
        #expect(addedFirst == true)
        #expect(addedSecond == false)

        // Verdict intent updates eligible finished print record.
        if let eligible = store.printHistory.first(where: { $0.acceptsVerdict && $0.archiveID != nil }) {
            let newVerdict: PrintVerdict = (eligible.verdict == .good) ? .reject : .good
            try await store.setVerdictForIntent(newVerdict, forPrint: eligible.id)
            #expect(store.printHistory.first(where: { $0.id == eligible.id })?.verdict == newVerdict)
        }
        store.printers[0] = firstPrinter
        store.openPrinter(id: firstPrinter.id, openLiveCamera: true)
        #expect(store.pendingDeepLinkPrinterID == firstPrinter.id)
        #expect(store.pendingOpenLiveCameraPrinterID == firstPrinter.id)

        // UserActivity routing sets deep link IDs for printer & spool entities.
        let printerActivity = NSUserActivity(activityType: "com.victormanuel.NozzleCast.viewPrinter")
        printerActivity.appEntityIdentifier = EntityIdentifier(for: NozzleCastPrinterEntity.self, identifier: firstPrinter.id)
        store.pendingDeepLinkPrinterID = nil
        store.handleUserActivity(printerActivity)
        #expect(store.pendingDeepLinkPrinterID == firstPrinter.id)

        let spoolEntity = SpoolEntity(spool: spool, locationDescription: "AMS 1")
        let searchableItem = CSSearchableItem(appEntity: spoolEntity)
        let spoolActivity = NSUserActivity(activityType: CSSearchableItemActionType)
        spoolActivity.userInfo = [
            CSSearchableItemActivityIdentifier: searchableItem.uniqueIdentifier
        ]
        store.handleUserActivity(spoolActivity)
        #expect(store.pendingDeepLinkSpoolID == spool.id)

        let fallbackActivity = NSUserActivity(activityType: "com.victormanuel.NozzleCast.viewSpool")
        fallbackActivity.userInfo = ["spoolID": spool.id]
        store.pendingDeepLinkSpoolID = nil
        store.handleUserActivity(fallbackActivity)
        #expect(store.pendingDeepLinkSpoolID == spool.id)

        #expect(NozzleCastSpotlightIndexer.shouldSkipIndexing(isDemoData: true) == true)
        #expect(NozzleCastSpotlightIndexer.shouldSkipIndexing(isDemoData: false) == true)
    }

    // MARK: - FoundationModels Label Sanitization & Merge

    @Test func aiLabelSanitizerFiltersPlaceholdersAndInvalidNumbers() {
        let raw = ExtractedFilamentLabel(
            brand: "  Polymaker  ",
            material: "nylon",
            subtype: "n/a",
            colorName: " Army Beige ",
            colorHex: "c3b091",
            netWeightGrams: 12000,
            nozzleTempMin: 270,
            nozzleTempMax: 250,
            effectType: "Matte"
        )
        let sanitized = FilamentAILabelExtractor.sanitize(raw)
        #expect(sanitized.brand == "Polymaker")
        #expect(sanitized.material == "PA")
        #expect(sanitized.subtype == nil)
        #expect(sanitized.colorName == "Army Beige")
        #expect(sanitized.colorHex == "#C3B091")
        #expect(sanitized.netWeightGrams == nil) // 12,000g out of bounds
        #expect(sanitized.nozzleTempMin == 250) // swapped to min <= max
        #expect(sanitized.nozzleTempMax == 270)
        #expect(sanitized.effectType == "matte")

        let invalidHexAndEffect = ExtractedFilamentLabel(
            brand: "none",
            material: "PLA",
            subtype: nil,
            colorName: "Unknown",
            colorHex: "#ZZZZZZ",
            netWeightGrams: 1000,
            nozzleTempMin: 40,
            nozzleTempMax: 220,
            effectType: "holographic"
        )
        let cleaned = FilamentAILabelExtractor.sanitize(invalidHexAndEffect)
        #expect(cleaned.brand == nil)
        #expect(cleaned.colorName == nil)
        #expect(cleaned.colorHex == nil)
        #expect(cleaned.netWeightGrams == 1000)
        #expect(cleaned.nozzleTempMin == nil)
        #expect(cleaned.nozzleTempMax == 220)
        #expect(cleaned.effectType == nil)
    }

    @Test func aiLabelMergeFillsGapsWithoutOverwritingKnownFields() {
        var result = ScannedResult(
            material: "PETG",
            colorName: "",
            colorHex: "#808080",
            brand: "ExistingBrand",
            netWeightGrams: 750
        )
        let ai = SanitizedFilamentLabel(
            brand: "ShouldNotOverwrite",
            material: "PLA",
            subtype: "Translucent",
            colorName: "Teal",
            colorHex: "#008080",
            netWeightGrams: 1000,
            nozzleTempMin: 230,
            nozzleTempMax: 250,
            effectType: "translucent"
        )

        let changed = FilamentAILabelExtractor.merge(
            ai,
            into: &result,
            hadExplicitMaterial: true,
            hadExplicitWeight: true
        )
        #expect(changed == true)
        #expect(result.brand == "ExistingBrand")
        #expect(result.material == "PETG")
        #expect(result.netWeightGrams == 750)
        #expect(result.colorName == "Teal")
        #expect(result.colorHex == "#008080")
        #expect(result.subtype == "Translucent")
        #expect(result.nozzleTempMin == 230)
        #expect(result.nozzleTempMax == 250)
        #expect(result.effectType == "translucent")
    }

    // MARK: - VisualIntelligence Spool Matching

    @Test func visualMatcherRanksRelevantSpoolsAndRejectsNoise() {
        let candidates = [
            SpoolVisualMatcher.Candidate(
                spoolID: "s-bambu",
                brand: "Bambu Lab",
                material: "PLA",
                subtype: "PLA Matte",
                colorName: "Jade White",
                effectType: "matte",
                materialNumber: "A01-W0",
                location: "AMS 1"
            ),
            SpoolVisualMatcher.Candidate(
                spoolID: "s-poly",
                brand: "Polymaker",
                material: "PETG",
                subtype: "PolyLite PETG",
                colorName: "Signal Orange",
                effectType: nil,
                materialNumber: "PM-7021",
                location: "Shelf A"
            ),
        ]

        let ocrRanked = SpoolVisualMatcher.rank(
            candidates: candidates,
            labels: ["3D printer filament spool", "filament"],
            ocrText: "Bambu Lab\nPLA Matte\nJade White",
            barcodes: []
        )
        #expect(ocrRanked == ["s-bambu"])

        let barcodeRanked = SpoolVisualMatcher.rank(
            candidates: candidates,
            labels: ["spool"],
            ocrText: "",
            barcodes: ["PM7021"]
        )
        #expect(barcodeRanked == ["s-poly"])

        let unrelatedRanked = SpoolVisualMatcher.rank(
            candidates: candidates,
            labels: ["coffee mug", "wooden desk"],
            ocrText: "Good Morning",
            barcodes: []
        )
        #expect(unrelatedRanked.isEmpty)
    }
}
