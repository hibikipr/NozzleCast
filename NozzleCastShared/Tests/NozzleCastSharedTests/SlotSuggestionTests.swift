import Testing
@testable import NozzleCastShared

/// The spool card suggests the AMS slot a scanned spool was most likely just loaded into.
struct SlotSuggestionTests {
    private let family: (String, String) -> Bool = { a, b in
        a.split(separator: " ").first?.uppercased() == b.split(separator: " ").first?.uppercased()
    }

    private func tray(_ index: Int, loaded: Bool = true, assigned: String? = nil, material: String? = "PETG", color: String? = "#555555", printer: String = "bb-1", ams: Int = 0) -> SlotCandidate {
        SlotCandidate(printerID: printer, amsIndex: ams, trayIndex: index, isLoaded: loaded, assignedSpoolID: assigned, materialLabel: material, colorHex: color)
    }

    private func rank(_ trays: [SlotCandidate]) -> [Int] {
        SlotSuggestion.rank(trays, spoolMaterial: "PETG HF", spoolColorHex: "#515151", sameFamily: family).map(\.trayIndex)
    }

    @Test func aLoadedUnassignedMatchingTrayIsSuggested() {
        #expect(rank([tray(3)]) == [3])
    }

    @Test func traysThatDontFitAreLeftOut() {
        #expect(rank([
            tray(0, loaded: false),
            tray(1, assigned: "bb-9"),
            tray(2, material: "PLA"),
            tray(3, color: "#000000"),
            tray(4, material: nil),
            tray(5, color: nil),
            tray(6, material: "  "),
        ]).isEmpty)
    }

    @Test func nearestColourComesFirstThenSlotOrder() {
        let trays = [tray(0, color: "#606060"), tray(1, color: "#515151"), tray(2, color: "#515151", ams: 1), tray(3, color: "#525252")]
        #expect(SlotSuggestion.rank(trays, spoolMaterial: "PETG", spoolColorHex: "515151", sameFamily: family).map { "\($0.amsIndex)-\($0.trayIndex)" } == ["0-1", "1-2", "0-3", "0-0"])
    }

    @Test func eightDigitHexWithAlphaIsRead() {
        #expect(rank([tray(2, color: "515151FF")]) == [2])
        #expect(SlotSuggestion.colorDistance("#515151FF", "515151") == 0)
    }

    @Test func unreadableColoursHaveNoDistance() {
        #expect(SlotSuggestion.colorDistance("#12", "#515151") == nil)
        #expect(SlotSuggestion.colorDistance("zzzzzz", "#515151") == nil)
    }
}
