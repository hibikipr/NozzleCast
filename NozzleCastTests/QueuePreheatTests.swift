import Foundation
import Testing
@testable import NozzleCast

/// Bambuddy 1.3.3's `queue_preheat` on the printer status; every field is optional so a surprise never breaks the status.
struct QueuePreheatDecodingTests {
    private func decode(_ extra: String) throws -> BambuddyStatusDTO {
        let json = #"{"id":1,"name":"A1","connected":true,"state":"IDLE"\#(extra)}"#
        return try BambuddyAPIClient.makeDecoder().decode(BambuddyStatusDTO.self, from: Data(json.utf8))
    }

    @Test func readsSoakStage() throws {
        let dto = try decode(#","queue_preheat":{"queue_item_id":7,"job_name":"Stand","stage":"soak","bed_target":60,"chamber_target":0,"chamber_measured":false,"soak_ends_at":"2026-12-05T10:00:00"}"#)
        let heat = try #require(dto.queuePreheat)
        #expect(heat.queueItemId == 7)
        #expect(heat.stage == "soak")
        #expect(heat.bedTarget == 60)
        #expect(heat.soakEndsAt != nil)
    }

    @Test func absentOrSparseDoesNotFailTheStatus() throws {
        #expect(try decode("").queuePreheat == nil)
        #expect(try decode(#","queue_preheat":{"stage":"preheat"}"#).queuePreheat?.queueItemId == nil)
    }
}
