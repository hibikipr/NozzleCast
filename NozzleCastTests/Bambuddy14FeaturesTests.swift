import Foundation
import Testing
@testable import NozzleCast

struct Bambuddy14FeaturesTests {
    // MARK: - HMS code extraction

    @Test func extractsAndNormalizesHMSCodesFromNotificationText() {
        let text = "Printer alert 0500-0500-0001-0007 and duplicate 0500_0500_0001_0007 plus HMS_0700010000020001 (ignore deadbeefcafebabe and 1234)"
        let codes = HMSCodeLookup.extractCodes(from: text)
        #expect(codes == ["0500-0500-0001-0007", "0700-0100-0002-0001"])
        #expect(HMSCodeLookup.extractCodes(from: "Print completed successfully").isEmpty)
    }

    // MARK: - Print log timelapse & plate decoding

    @Test func decodesPrintLogTimelapseAndPlateFieldsWithBackwardCompatibility() throws {
        let decoder = BambuddyAPIClient.makeDecoder()
        let modern = """
        {"id":10,"archive_id":42,"status":"completed","timelapse_path":"timelapses/run10.mp4","plate_id":2,"created_at":"2026-12-30T12:00:00Z"}
        """
        let modernDTO = try decoder.decode(BambuddyPrintLogEntryDTO.self, from: Data(modern.utf8))
        #expect(modernDTO.timelapsePath == "timelapses/run10.mp4")
        #expect(modernDTO.plateId == 2)

        let legacy = """
        {"id":11,"archive_id":43,"status":"completed","created_at":"2026-12-30T12:00:00Z"}
        """
        let legacyDTO = try decoder.decode(BambuddyPrintLogEntryDTO.self, from: Data(legacy.utf8))
        #expect(legacyDTO.timelapsePath == nil)
        #expect(legacyDTO.plateId == nil)
    }

    @Test func decodesFileSizeFieldsAndGatesReprint() throws {
        let decoder = BambuddyAPIClient.makeDecoder()
        let entryJSON = """
        {"id":12,"archive_id":44,"status":"completed","file_size":0,"has_file":false,"created_at":"2026-12-30T12:00:00Z"}
        """
        let entry = try decoder.decode(BambuddyPrintLogEntryDTO.self, from: Data(entryJSON.utf8))
        #expect(entry.fileSize == 0)
        #expect(entry.hasFile == false)

        let archiveJSON = """
        {"id":44,"filename":"part.3mf","file_size":123456}
        """
        let archive = try decoder.decode(BambuddyArchiveSummaryDTO.self, from: Data(archiveJSON.utf8))
        #expect(archive.fileSize == 123456)

        let base = PrintRecord(
            id: "log-1", logID: 1, archiveID: 44, name: "Part",
            printerID: nil, printerName: nil, outcome: .completed,
            startedAt: nil, finishedAt: nil, duration: nil,
            filamentGrams: nil, filamentType: nil, filamentColorHex: nil,
            cost: nil, failureReason: nil, verdict: nil, acceptsVerdict: false
        )
        var missing = base
        missing.hasFile = false
        #expect(missing.canReprint == false)

        var present = base
        present.hasFile = true
        #expect(present.canReprint == true)

        var unknown = base
        unknown.hasFile = nil
        #expect(unknown.canReprint == true)
    }

    // MARK: - Queue To Do decoding

    @Test func decodesQueueTodoResponseAndHandlesUnknownKindsGracefully() throws {
        let json = """
        {
          "count": 2,
          "groups": [
            {
              "printer_id": 1,
              "printer_name": "Vic H2C",
              "entries": [
                {
                  "kind": "plate_clear",
                  "jobs": [{"id": 9, "name": "Lid.3mf", "can_start": false}]
                },
                {
                  "kind": "load_filament",
                  "jobs": [{"id": 10, "name": "Box.3mf", "can_start": false}],
                  "filaments": [{"type": "PETG", "color": "#FF6B00", "color_name": "Orange", "no_stock": true, "short": false, "required_grams": 42.5}]
                },
                {
                  "kind": "future_server_kind",
                  "jobs": []
                }
              ]
            }
          ]
        }
        """
        let dto = try BambuddyAPIClient.makeDecoder().decode(BambuddyQueueTodoResponseDTO.self, from: Data(json.utf8))
        #expect(dto.count == 2)
        #expect(dto.groups.count == 1)
        #expect(dto.groups[0].entries.count == 3)
        #expect(QueueTodoEntry.Kind(dto.groups[0].entries[0].kind) == .plateClear)
        #expect(QueueTodoEntry.Kind(dto.groups[0].entries[1].kind) == .loadFilament)
        #expect(QueueTodoEntry.Kind(dto.groups[0].entries[2].kind) == .other("future_server_kind"))
    }

    // MARK: - Nested storage locations

    @Test func storageLocationHierarchyBuildsPathsOrdersNaturallyAndFiltersDescendants() {
        let dtos = [
            BambuddyLocationDTO(id: 1, name: "Garage", parentId: nil, path: nil, spoolCount: 0, maxSpools: nil),
            BambuddyLocationDTO(id: 2, name: "Drybox 10", parentId: 1, path: nil, spoolCount: 2, maxSpools: 4),
            BambuddyLocationDTO(id: 3, name: "Drybox 2", parentId: 1, path: nil, spoolCount: 1, maxSpools: 4),
            BambuddyLocationDTO(id: 4, name: "Shelf A", parentId: 3, path: "Garage / Drybox 2 / Shelf A", spoolCount: 3, maxSpools: nil),
        ]
        let tree = StorageLocationHierarchy.build(from: dtos)
        #expect(tree.map(\.name) == ["Garage", "Drybox 2", "Shelf A", "Drybox 10"])
        #expect(tree.map(\.depth) == [0, 1, 2, 1])
        #expect(tree.first(where: { $0.id == 2 })?.fullPath == "Garage / Drybox 10")
        #expect(tree.first(where: { $0.id == 4 })?.fullPath == "Garage / Drybox 2 / Shelf A")

        let descendants = StorageLocationHierarchy.descendantIDs(including: 1, in: tree)
        #expect(descendants == [1, 2, 3, 4])

        let childSpool = Spool(
            id: "s-1", material: "PLA", colorName: "Black", colorHex: "#000000",
            brand: "Bambu", remainingPercent: 80, netWeightGrams: 1000,
            location: .storage(name: "Garage / Drybox 2 / Shelf A"), storageLocationID: 4
        )
        let freeTextSpool = Spool(
            id: "s-2", material: "PETG", colorName: "Clear", colorHex: "#FFFFFF",
            brand: "Polymaker", remainingPercent: 50, netWeightGrams: 1000,
            location: .storage(name: "Garage / Drybox 2 / Shelf A"), storageLocationID: nil
        )
        let otherSpool = Spool(
            id: "s-3", material: "ABS", colorName: "Gray", colorHex: "#808080",
            brand: "eSUN", remainingPercent: 50, netWeightGrams: 1000,
            location: .storage(name: "Office"), storageLocationID: nil
        )
        #expect(StorageLocationHierarchy.spool(childSpool, isInLocation: 1, locations: tree) == true)
        #expect(StorageLocationHierarchy.spool(childSpool, isInLocation: 2, locations: tree) == false)
        #expect(StorageLocationHierarchy.spool(freeTextSpool, isInLocation: 3, locations: tree) == true)
        #expect(StorageLocationHierarchy.spool(otherSpool, isInLocation: 1, locations: tree) == false)
    }

    @Test func storageLocationHierarchyHandlesCyclesWithoutLooping() {
        let dtos = [
            BambuddyLocationDTO(id: 1, name: "A", parentId: 2),
            BambuddyLocationDTO(id: 2, name: "B", parentId: 1),
        ]
        let tree = StorageLocationHierarchy.build(from: dtos)
        #expect(tree.count == 2)
        #expect(StorageLocationHierarchy.descendantIDs(including: 1, in: tree) == [1, 2])
    }

    // MARK: - Reprint AMS matching

    @Test func reprintAMSMatcherPrefersMaterialAndNearestColorWithoutReusingTrays() {
        let options = [
            ReprintAMSMatcher.SlotOption(globalID: 0, label: "AMS 1 · Slot 1", material: "PLA Matte", colorHex: "#FFFFFF", isExternal: false),
            ReprintAMSMatcher.SlotOption(globalID: 1, label: "AMS 1 · Slot 2", material: "PLA Basic", colorHex: "#101010", isExternal: false),
            ReprintAMSMatcher.SlotOption(globalID: 2, label: "AMS 1 · Slot 3", material: "PETG HF", colorHex: "#000000", isExternal: false),
        ]
        let requirements = [
            BambuddyRequiredFilamentDTO(slotId: 1, type: "PLA", color: "#000000", usedGrams: 25, usedInPlate: true, nozzleId: nil),
            BambuddyRequiredFilamentDTO(slotId: 3, type: "PLA", color: "#FEFEFE", usedGrams: 10, usedInPlate: true, nozzleId: nil),
            BambuddyRequiredFilamentDTO(slotId: 4, type: "ABS", color: "#FF0000", usedGrams: 5, usedInPlate: true, nozzleId: nil),
            BambuddyRequiredFilamentDTO(slotId: 5, type: "PLA", color: "#111111", usedGrams: 0, usedInPlate: false, nozzleId: nil),
        ]
        let mapped = ReprintAMSMatcher.autoMap(requirements: requirements, options: options)
        #expect(mapped == [1: 1, 3: 0])
        #expect(ReprintAMSMatcher.buildAMSMapping(requirements: requirements, selections: mapped) == [1, -1, 0, -1, -1])
        #expect(ReprintAMSMatcher.buildAMSMapping(requirements: requirements, selections: [:]) == nil)
    }
}
