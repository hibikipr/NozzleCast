import Foundation
import Testing
@testable import NozzleCast

/// A simulated PrintBuddy server's answers for a multi-tool Klipper printer (a Snapmaker U1-style
/// machine), shaped like `PrinterStatus.tool_slots` and `GET /archives/` in PrintBuddy's source.
struct PrintBuddyKlipperTests {
    private static let statusJSON = #"""
    {
      "id": 4, "name": "U1", "connected": true, "state": "RUNNING",
      "subtask_name": "bracket_v2", "progress": 41.5, "remaining_time": 62,
      "temperatures": {"nozzle": 231.0, "bed": 60.0},
      "cover_url": "/api/v1/printers/4/cover",
      "nozzles": [{"nozzle_type": "", "nozzle_diameter": "0.4"}, {"nozzle_type": "", "nozzle_diameter": "0.6"}],
      "tool_slots": [
        {"id": 1, "extruder": "extruder1", "nozzle_diameter": "0.6", "active": false,
         "filament_present": null, "docked": true, "path_present": null},
        {"id": 0, "extruder": "extruder", "nozzle_diameter": "0.4", "active": true,
         "filament_present": true, "docked": false, "path_present": null}
      ]
    }
    """#

    private static let archivesJSON = #"""
    [
      {"id": 31, "printer_id": 4, "filename": "bracket_v2.gcode", "print_name": "bracket_v2",
       "thumbnail_path": "archives/31/thumbnail.png", "status": "printing"},
      {"id": 30, "printer_id": 4, "filename": "benchy.gcode", "print_name": null, "thumbnail_path": null}
    ]
    """#

    @Test func decodesAndOrdersToolSlots() throws {
        let decoder = BambuddyAPIClient.makeDecoder()
        let status = try decoder.decode(BambuddyStatusDTO.self, from: Data(Self.statusJSON.utf8))
        let tools = AppStore.mapToolSlots(status.toolSlots)
        #expect(tools.map(\.id) == [0, 1])
        #expect(tools[0] == ToolSlot(id: 0, nozzleDiameter: "0.4", isActive: true, filamentPresent: true, isDocked: false))
        #expect(tools[1].filamentPresent == nil)
        #expect(tools[1].isDocked == true)
    }

    @Test func aStatusWithoutToolSlotsMapsToNone() {
        #expect(AppStore.mapToolSlots(nil).isEmpty)
    }

    @Test func decodesTheArchiveList() throws {
        let decoder = BambuddyAPIClient.makeDecoder()
        let archives = try decoder.decode([BambuddyArchiveSummaryDTO].self, from: Data(Self.archivesJSON.utf8))
        #expect(archives.map(\.id) == [31, 30])
        #expect(archives[0].thumbnailPath != nil)
        #expect(archives[1].printName == nil)
    }
}
