import Testing
@testable import NozzleCastShared

struct SpoolPresetCatalogTests {
    @Test func builtinThatTheCloudAlreadyListsIsDropped() {
        let options = SpoolPresetCatalog.options(
            cloud: [("GFSA00", "Bambu PLA Basic @BBL X1C", nil, false), ("PFUS1", "My PLA", "P123", true)],
            local: [(7, "Imported PETG")],
            builtin: [("GFA00", "Bambu PLA Basic"), ("GFL99", "Generic PLA"), ("P123", "dup of custom")]
        )
        #expect(options.map(\.code) == ["GFSA00", "PFUS1", "7", "GFL99"])
        #expect(options.first { $0.code == "PFUS1" }?.name == "My PLA (Custom)")
        #expect(options.map(\.source) == [.cloud, .cloud, .local, .builtin])
    }

    @Test func settingIDDerivation() {
        #expect(SpoolPresetCatalog.settingID(forFilamentID: "GFA00") == "GFSA00")
        #expect(SpoolPresetCatalog.settingID(forFilamentID: "GFSNL03") == "GFSNLS03")
        #expect(SpoolPresetCatalog.settingID(forFilamentID: "GFSA00") == "GFSA00")
        #expect(SpoolPresetCatalog.settingID(forFilamentID: "P4d64437") == "P4d64437")
    }

    @Test func suggestionNeedsTheWholeModelToken() {
        #expect(SpoolPresetCatalog.isSuggested("Bambu PLA Basic @BBL X1C", forModel: "X1C"))
        #expect(SpoolPresetCatalog.isSuggested("Bambu PLA Basic @BBL X1C 0.4 nozzle", forModel: "x1c"))
        #expect(!SpoolPresetCatalog.isSuggested("Bambu PLA Basic @BBL X1", forModel: "X1C"))
        #expect(!SpoolPresetCatalog.isSuggested("Bambu PLA Basic @BBL X1C", forModel: "X1"))
        #expect(!SpoolPresetCatalog.isSuggested("Generic PLA", forModel: "X1C"))
        #expect(!SpoolPresetCatalog.isSuggested("Generic PLA @BBL H2C", forModel: ""))
    }

    @Test func savingKeepsEveryOtherRow() {
        let h2c = SpoolModelPresetRow(printerModel: "H2C", nozzleDiameter: "", slicerFilament: "GFA00", slicerFilamentName: "A")
        let x1c = SpoolModelPresetRow(printerModel: "X1C", nozzleDiameter: "0.4", slicerFilament: "GFA01", slicerFilamentName: "B")
        let option = SpoolPresetOption(code: "7", name: "Local", source: .local)

        let replaced = SpoolPresetCatalog.rows(replacing: [h2c, x1c], model: "H2C", diameter: "", with: option)
        #expect(replaced.count == 2)
        #expect(replaced[0].slicerFilament == "7" && replaced[0].printerModel == "H2C")
        #expect(replaced[1] == x1c)

        let added = SpoolPresetCatalog.rows(replacing: [x1c], model: "H2C", diameter: "", with: option)
        #expect(added.map(\.printerModel) == ["X1C", "H2C"])

        // A different nozzle size for the same model is a different row.
        #expect(SpoolPresetCatalog.rows(replacing: [x1c], model: "X1C", diameter: "", with: option).count == 2)

        let cleared = SpoolPresetCatalog.rows(replacing: [h2c, x1c], model: "H2C", diameter: "", with: nil)
        #expect(cleared == [x1c])
    }
}
