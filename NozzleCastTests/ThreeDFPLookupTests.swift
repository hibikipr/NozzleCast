import Foundation
import Testing
@testable import NozzleCast

struct ThreeDFPLookupTests {
    @Test func decodesLookupSummariesWithSnakeCaseKeys() throws {
        let json = #"""
        {"results":[{"id":42,"brand_name":"Bambu Lab","material":"PLA","material_type":"Matte","color":"Charcoal","rgb":"#000000","discontinued":false,"bambu_filament_id":"A01-K1","stores":[]}]}
        """#
        let response = try BambuddyAPIClient.makeDecoder().decode(ThreeDFPLookupResponseForTests.self, from: Data(json.utf8))
        #expect(response.results.first?.id == 42)
        #expect(response.results.first?.brandName == "Bambu Lab")
        #expect(response.results.first?.materialType == "Matte")
    }

    @Test func mapsFullRecordToFields() {
        let dto = ThreeDFPFilamentDTO(
            id: 7, brandName: " Polymaker ", material: "PLA", materialType: "Pro", color: "Teal", rgb: "#1a2b3c",
            discontinued: false, nominalWeight: 1000, tempMin: 190, tempMax: 230.4
        )
        let fields = ThreeDFPMapper.fields(from: dto)
        #expect(fields.brand == "Polymaker")
        #expect(fields.rgba == "1A2B3C")
        #expect(fields.labelWeight == 1000)
        #expect(fields.nozzleTempMax == 230)
        #expect(fields.title == "Polymaker Pro Teal")
    }

    @Test func summaryWithoutWeightLeavesDefaultsToCaller() {
        let dto = ThreeDFPFilamentDTO(id: 1, brandName: nil, material: "PETG", materialType: nil, color: "", rgb: "zzz", discontinued: nil, nominalWeight: nil, tempMin: 0, tempMax: nil)
        let fields = ThreeDFPMapper.fields(from: dto)
        #expect(fields.labelWeight == nil)
        #expect(fields.rgba == nil)
        #expect(fields.colorName == nil)
        #expect(fields.nozzleTempMin == nil)
    }

    @Test func prefersCurrentOverDiscontinued() {
        let old = ThreeDFPFilamentDTO(id: 1, discontinued: true)
        let current = ThreeDFPFilamentDTO(id: 2, discontinued: false)
        #expect(ThreeDFPMapper.preferred([old, current])?.id == 2)
        #expect(ThreeDFPMapper.preferred([old])?.id == 1)
        #expect(ThreeDFPMapper.preferred([]) == nil)
    }

    @Test func mapsServerErrorsToIssues() {
        #expect(ThreeDFPLookupIssue.from(BambuddyAPIError.http(404, "")) == nil)
        #expect(ThreeDFPLookupIssue.from(BambuddyAPIError.http(409, "")) == .notConnected)
        #expect(ThreeDFPLookupIssue.from(BambuddyAPIError.http(403, "")) == .needsCloudScope)
        #expect(ThreeDFPLookupIssue.from(BambuddyAPIError.http(429, "")) == .rateLimited)
        #expect(ThreeDFPLookupIssue.from(BambuddyAPIError.http(502, "")) == .unavailable)
        #expect(ThreeDFPLookupIssue.from(URLError(.notConnectedToInternet)) == .unavailable)
    }
}

private struct ThreeDFPLookupResponseForTests: Decodable {
    var results: [ThreeDFPFilamentDTO]
}
