import Testing
@testable import NozzleCast

/// The inventory search covers the same fields as Bambuddy's, so the same query finds the same spools.
struct SpoolSearchTests {
    static func spool(
        id: String = "48", colorName: String = "Red", subtype: String? = "Galaxy",
        location: SpoolLocation = .ams(printerID: "1", amsIndex: 0, trayIndex: 1)
    ) -> Spool {
        Spool(
            id: id, material: "PLA", colorName: colorName, colorHex: "#FF0000", brand: "Panchroma",
            remainingPercent: 39, netWeightGrams: 1000, location: location, subtype: subtype
        )
    }

    @Test func subtypeIsSearched() {
        #expect(Self.spool().matchesSearch("galaxy"))
        #expect(Self.spool(subtype: nil).matchesSearch("galaxy") == false)
    }

    @Test func storageLocationNoteAndSuppliersAreSearched() {
        #expect(Self.spool(location: .storage(name: "Shelf B")).matchesSearch("shelf"))
        var withNote = Self.spool()
        withNote.note = "Dried twice"
        #expect(withNote.matchesSearch("dried"))
        var withSupplier = Self.spool()
        withSupplier.suppliers = [SpoolSupplier(name: "Filamentive", articleNumber: "A-77", pricePerKg: nil, isPurchaseSource: true)]
        #expect(withSupplier.matchesSearch("filamen"))
        #expect(withSupplier.matchesSearch("a-77"))
    }

    @Test func idSearchIsPartialUnlessHashPrefixed() {
        #expect(Self.spool(id: "48").matchesSearch("4"))
        #expect(Self.spool(id: "48").matchesSearch("#48"))
        #expect(Self.spool(id: "148").matchesSearch("#48") == false)
    }

    @Test func emptyQueryMatches() {
        #expect(Self.spool().matchesSearch("  "))
    }
}
