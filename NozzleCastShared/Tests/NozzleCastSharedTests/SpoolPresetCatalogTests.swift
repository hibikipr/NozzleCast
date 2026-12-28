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

    @Test func nozzleSizeFromThePresetName() {
        #expect(SpoolPresetCatalog.nozzleSize(inPresetName: "Bambu PLA Basic @BBL H2C 0.4 nozzle") == "0.4")
        #expect(SpoolPresetCatalog.nozzleSize(inPresetName: "Panchroma PLA Galaxy @Bambu Lab H2C 0.6mm nozzle (Custom)") == "0.6")
        #expect(SpoolPresetCatalog.nozzleSize(inPresetName: "Generic PLA") == nil)
        #expect(SpoolPresetCatalog.nozzleSize(inPresetName: "Panchroma PLA Galaxy @BBL H2C") == nil)
    }

    @Test func sizesAreTheStandardOnesPlusStoredOnes() {
        let odd = SpoolModelPresetRow(printerModel: "H2C", nozzleDiameter: "1.0", slicerFilament: "1", slicerFilamentName: "x")
        let any = SpoolModelPresetRow(printerModel: "H2C", nozzleDiameter: "", slicerFilament: "1", slicerFilamentName: "x")
        let other = SpoolModelPresetRow(printerModel: "P1S", nozzleDiameter: "0.5", slicerFilament: "1", slicerFilamentName: "x")
        #expect(SpoolPresetCatalog.nozzleSizes(for: "H2C", in: [odd, any, other]) == ["0.2", "0.4", "0.6", "0.8", "1.0"])
        #expect(SpoolPresetCatalog.nozzleSizes(for: "P1S", in: []) == ["0.2", "0.4", "0.6", "0.8"])
    }

    @Test func movingAnAnyNozzleRowKeepsItsPresetAndNothingElse() {
        let any = SpoolModelPresetRow(printerModel: "H2C", nozzleDiameter: "", slicerFilament: "A", slicerFilamentName: "An")
        let p1s = SpoolModelPresetRow(printerModel: "P1S", nozzleDiameter: "", slicerFilament: "B", slicerFilamentName: "Bn")
        let moved = SpoolPresetCatalog.rows(moving: [any, p1s], model: "H2C", from: "", to: "0.4")
        #expect(moved.count == 2)
        #expect(moved[0] == SpoolModelPresetRow(printerModel: "H2C", nozzleDiameter: "0.4", slicerFilament: "A", slicerFilamentName: "An"))
        #expect(moved[1] == p1s)

        let existing = SpoolModelPresetRow(printerModel: "H2C", nozzleDiameter: "0.4", slicerFilament: "Z", slicerFilamentName: "Zn")
        let replaced = SpoolPresetCatalog.rows(moving: [any, existing], model: "H2C", from: "", to: "0.4")
        #expect(replaced.count == 1 && replaced[0].slicerFilament == "A")

        #expect(SpoolPresetCatalog.rows(moving: [p1s], model: "H2C", from: "", to: "0.4") == [p1s])
        #expect(SpoolPresetCatalog.rows(moving: [any], model: "H2C", from: "", to: "") == [any])
    }
}
