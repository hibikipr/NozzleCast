import Testing
@testable import NozzleCast

/// Which image a printer gets: Bambu models keep their own art, other servers' printers get a
/// stylised stand-in by provider and model name, and an unknown model gets the generic one.
struct PrinterArtworkTests {
    @Test func bambuModelsKeepTheirOwnArt() {
        #expect(AppStore.assetName(forModel: "P1S") == "PrinterP1S")
        #expect(AppStore.assetName(forModel: "X1 Carbon", provider: "bambu") == "PrinterX1C")
        #expect(AppStore.assetName(forModel: "A1") == "PrinterA1")
    }

    @Test func moonrakerDefaultsToCoreXY() {
        #expect(AppStore.assetName(forModel: "Voron 2.4", provider: "moonraker") == "PrinterCoreXY")
        #expect(AppStore.assetName(forModel: "Klipper", provider: "moonraker") == "PrinterCoreXY")
        #expect(AppStore.assetName(forModel: "Ender 3 V3", provider: "moonraker") == "PrinterCartesian")
    }

    @Test func prusaAndOctoPrintDefaultToCartesian() {
        #expect(AppStore.assetName(forModel: "MK4S", provider: "prusalink") == "PrinterCartesian")
        #expect(AppStore.assetName(forModel: "Prusa Core One", provider: "prusaconnect") == "PrinterCoreXY")
        #expect(AppStore.assetName(forModel: "Anything", provider: "octoprint") == "PrinterCartesian")
    }

    @Test func unknownModelsGetTheGenericArt() {
        #expect(AppStore.assetName(forModel: "") == "PrinterGeneric")
        #expect(AppStore.assetName(forModel: "Mystery", provider: "elegoo_sdcp") == "PrinterGeneric")
        #expect(AppStore.assetName(forModel: "Mystery", provider: "bambu") == "PrinterGeneric")
    }
}
