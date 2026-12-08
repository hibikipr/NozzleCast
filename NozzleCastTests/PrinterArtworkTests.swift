import Testing
@testable import NozzleCast

/// Which image a printer gets: Bambu models keep their own art, other servers' printers get a
/// stylised stand-in from the model names and providers PrintBuddy actually offers, and anything
/// unknown gets the generic one.
struct PrinterArtworkTests {
    @Test func bambuModelsKeepTheirOwnArt() {
        #expect(AppStore.assetName(forModel: "P1S") == "PrinterP1S")
        #expect(AppStore.assetName(forModel: "X1C", provider: "bambu") == "PrinterX1C")
        #expect(AppStore.assetName(forModel: "H2D Pro") == "PrinterH2D")
        #expect(AppStore.assetName(forModel: "A1 Mini") == "PrinterA1")
    }

    @Test func enclosedPrintersGetCoreXY() {
        #expect(AppStore.assetName(forModel: "Voron 2.4", provider: "klipper") == "PrinterCoreXY")
        #expect(AppStore.assetName(forModel: "Creality K2 Plus", provider: "fluidd") == "PrinterCoreXY")
        #expect(AppStore.assetName(forModel: "Prusa CORE One", provider: "prusalink") == "PrinterCoreXY")
        #expect(AppStore.assetName(forModel: "Elegoo Centauri Carbon", provider: "elegoo_sdcp") == "PrinterCoreXY")
        #expect(AppStore.assetName(forModel: "Snapmaker U1", provider: "mainsail") == "PrinterCoreXY")
    }

    @Test func openFramePrintersGetCartesian() {
        #expect(AppStore.assetName(forModel: "Creality Ender-3 V2", provider: "klipper") == "PrinterCartesian")
        #expect(AppStore.assetName(forModel: "Elegoo Neptune 4 Pro", provider: "klipper") == "PrinterCartesian")
        #expect(AppStore.assetName(forModel: "Prusa MK4S", provider: "prusalink") == "PrinterCartesian")
        #expect(AppStore.assetName(forModel: "Prusa MINI+", provider: "prusaconnect") == "PrinterCartesian")
        #expect(AppStore.assetName(forModel: "Prusa XL", provider: "prusalink") == "PrinterCartesian")
    }

    @Test func emptyModelFallsBackToTheProvider() {
        #expect(AppStore.assetName(forModel: "", provider: "mainsail") == "PrinterCoreXY")
        #expect(AppStore.assetName(forModel: "", provider: "octoprint") == "PrinterCartesian")
        #expect(AppStore.assetName(forModel: "", provider: "prusalink") == "PrinterCartesian")
    }

    @Test func unknownAndResinGetTheGenericArt() {
        #expect(AppStore.assetName(forModel: "") == "PrinterGeneric")
        #expect(AppStore.assetName(forModel: "Generic FDM Printer", provider: "octoprint") == "PrinterGeneric")
        #expect(AppStore.assetName(forModel: "Prusa SL1S SPEED", provider: "prusalink") == "PrinterGeneric")
        #expect(AppStore.assetName(forModel: "Mystery", provider: "bambu") == "PrinterGeneric")
    }
}
