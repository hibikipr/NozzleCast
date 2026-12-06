import Testing
@testable import NozzleCastShared

/// A printed label's QR has to resolve back to the same spool, and nothing else may.
struct SpoolDeepLinkTests {
    @Test func aBambuddyIDRoundTrips() {
        #expect(SpoolDeepLink.url(spoolID: "bb-214") == "nozzlecast://spool/bb-214")
        #expect(SpoolDeepLink.spoolID(from: SpoolDeepLink.url(spoolID: "bb-214")) == "bb-214")
    }

    @Test func idsWithSpacesAndSlashesRoundTrip() {
        for id in ["mock spool 1", "a/b", "x?y#z", "ü-1"] {
            #expect(SpoolDeepLink.spoolID(from: SpoolDeepLink.url(spoolID: id)) == id)
        }
    }

    @Test func schemeAndHostAreCaseInsensitiveAndWhitespaceIsTrimmed() {
        #expect(SpoolDeepLink.spoolID(from: "NOZZLECAST://Spool/bb-7") == "bb-7")
        #expect(SpoolDeepLink.spoolID(from: "  nozzlecast://spool/bb-7\n") == "bb-7")
    }

    @Test func otherPayloadsAreNotSpoolLinks() {
        #expect(SpoolDeepLink.spoolID(from: "6975337035117") == nil)
        #expect(SpoolDeepLink.spoolID(from: "https://example.com/spool/bb-7") == nil)
        #expect(SpoolDeepLink.spoolID(from: "nozzlecast://printer/bb-1") == nil)
        #expect(SpoolDeepLink.spoolID(from: "nozzlecast://spool/") == nil)
        #expect(SpoolDeepLink.spoolID(from: "nozzlecast://spool//") == nil)
        #expect(SpoolDeepLink.spoolID(from: "") == nil)
    }

    @Test func displayNumberOnlyForBambuddyIDs() {
        #expect(SpoolDeepLink.displayNumber(spoolID: "bb-214") == "214")
        #expect(SpoolDeepLink.displayNumber(spoolID: "mock-spool-1") == nil)
        #expect(SpoolDeepLink.displayNumber(spoolID: "bb-") == nil)
    }
}
