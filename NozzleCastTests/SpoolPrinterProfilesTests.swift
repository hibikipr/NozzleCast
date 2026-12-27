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

struct SpoolPresetWriteTests {
    @Test func writeBodyIsSnakeCase() throws {
        let body = BambuddySpoolPresetWriteDTO(printerModel: "H2C", nozzleDiameter: "", slicerFilament: "GFSA00", slicerFilamentName: nil)
        let json = try #require(JSONSerialization.jsonObject(with: BambuddyAPIClient.makeEncoder().encode([body])) as? [[String: Any]])
        #expect(json[0]["printer_model"] as? String == "H2C")
        #expect(json[0]["nozzle_diameter"] as? String == "")
        #expect(json[0]["slicer_filament"] as? String == "GFSA00")
    }

    @Test func decodesThePresetSources() throws {
        let cloud = Data(#"{"filament":[{"setting_id":"PFUS1","name":"Mine","type":"filament","is_custom":true,"filament_id":"P1"}],"printer":[],"process":[]}"#.utf8)
        let decoded = try BambuddyAPIClient.makeDecoder().decode(BambuddyCloudSettingsDTO.self, from: cloud)
        #expect(decoded.filament?.first?.settingId == "PFUS1")
        #expect(decoded.filament?.first?.isCustom == true)
        let local = Data(#"{"filament":[{"id":4,"name":"PETG","preset_type":"filament","source":"x"}],"printer":[],"process":[]}"#.utf8)
        #expect(try BambuddyAPIClient.makeDecoder().decode(BambuddyLocalPresetsDTO.self, from: local).filament?.first?.id == 4)
        let builtin = Data(#"[{"filament_id":"GFA00","name":"Bambu PLA Basic"}]"#.utf8)
        #expect(try BambuddyAPIClient.makeDecoder().decode([BambuddyBuiltinFilamentDTO].self, from: builtin).first?.filamentId == "GFA00")
    }
}

struct SpoolPrinterProfilesReasonTests {
    @Test func refusedKeyAndOldServerGetDifferentReasons() {
        let refused = SpoolPrinterProfilesState.reason(for: BambuddyAPIError.http(403, "Forbidden"))
        let missing = SpoolPrinterProfilesState.reason(for: BambuddyAPIError.http(404, "Not Found"))
        #expect(refused != missing)
        #expect(refused == SpoolPrinterProfilesState.reason(for: BambuddyAPIError.http(401, "")))
        #expect(!refused.isEmpty && !missing.isEmpty)
    }

    @Test func otherFailuresCarryTheErrorText() {
        let reason = SpoolPrinterProfilesState.reason(for: BambuddyAPIError.http(500, "boom"))
        #expect(reason.contains("500"))
    }
}
