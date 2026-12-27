import Foundation
import Testing
@testable import NozzleCast

struct SpoolPrinterProfilesTests {
    @Test func decodesKProfilesAndModelPresets() throws {
        let k = Data(#"""
        [{"id": 1, "spool_id": 7, "printer_id": 3, "extruder": 1, "nozzle_diameter": "0.4",
          "nozzle_type": "HH01", "nozzle_pos": null, "k_value": 0.02, "name": "Bambu PLA Basic",
          "cali_idx": 12, "setting_id": "x", "created_at": "2026-12-01T10:00:00"}]
        """#.utf8)
        let rows = try BambuddyAPIClient.makeDecoder().decode([BambuddySpoolKProfileDTO].self, from: k)
        #expect(rows.count == 1)
        #expect(rows[0].printerId == 3)
        #expect(rows[0].extruder == 1)
        #expect(rows[0].kValue == 0.02)

        let p = Data(#"""
        [{"id": 1, "spool_id": 7, "printer_model": "H2C", "nozzle_diameter": "",
          "slicer_filament": "GFA00", "slicer_filament_name": null, "created_at": "2026-12-01T10:00:00"}]
        """#.utf8)
        let presets = try BambuddyAPIClient.makeDecoder().decode([BambuddySpoolPresetDTO].self, from: p)
        #expect(presets[0].printerModel == "H2C")
        #expect(presets[0].slicerFilamentName == nil)
        #expect(presets[0].slicerFilament == "GFA00")
    }

    @Test func emptyProfilesAreEmpty() {
        #expect(SpoolPrinterProfiles(kProfiles: [], presets: []).isEmpty)
        let preset = SpoolModelPreset(printerModel: "X1C", nozzleDiameter: "", presetName: "Bambu PLA Basic @BBL X1C")
        #expect(!SpoolPrinterProfiles(kProfiles: [], presets: [preset]).isEmpty)
    }
}
