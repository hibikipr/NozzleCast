import Foundation
import Testing
@testable import NozzleCast

/// Bambuddy 1.3.0's held queue jobs and per-print verdicts. The 409 bodies follow
/// `start_queue_item` in its `backend/app/api/routes/print_queue.py` (v1.3.0).
struct QueueStartFilamentHoldTests {
    @Test func readsUnmatchedFilament() throws {
        let body = #"{"detail":{"code":"unmatched_filament","missing":["PLA #A4AAAC","PETG Black"]}}"#
        let hold = try #require(QueueStartFilamentHold(body: body))
        #expect(hold == QueueStartFilamentHold(kind: .notLoaded, problems: ["PLA #A4AAAC", "PETG Black"]))
    }

    @Test func readsInsufficientFilament() throws {
        let body = #"{"detail":{"code":"insufficient_filament","deficit":[{"slot_id":2,"ams_id":0,"tray_id":1,"filament_type":"PETG","required_grams":120.4,"remaining_grams":39.6}]}}"#
        let hold = try #require(QueueStartFilamentHold(body: body))
        #expect(hold.kind == .tooShort)
        #expect(hold.problems.count == 1)
        #expect(hold.problems[0].contains("PETG"))
        #expect(hold.problems[0].contains("120"))
        #expect(hold.problems[0].contains("40"))
    }

    @Test func ignoresOtherConflicts() {
        #expect(QueueStartFilamentHold(body: #"{"detail":"Can only start pending items"}"#) == nil)
        #expect(QueueStartFilamentHold(body: #"{"detail":{"code":"budget_exceeded"}}"#) == nil)
        #expect(QueueStartFilamentHold(body: "not json") == nil)
    }
}

struct PerPrintVerdictTests {
    private func record(_ log: Int, archive: Int?, _ outcome: PrintRecord.Outcome = .completed) -> PrintRecord {
        PrintRecord(id: "log-\(log)", logID: log, archiveID: archive, name: "Clip", printerID: nil, printerName: nil, outcome: outcome, startedAt: nil, finishedAt: Date(), duration: nil, filamentGrams: nil, filamentType: nil, filamentColorHex: nil, cost: nil, failureReason: nil, verdict: nil, acceptsVerdict: false)
    }

    /// Newest first: two prints of archive 7, one of archive 8, a failed one, one without an archive.
    private var history: [PrintRecord] {
        [record(5, archive: 7), record(4, archive: 7), record(3, archive: 8, .failed), record(2, archive: 8), record(1, archive: nil)]
    }

    @Test func beforeBambuddy130OnlyTheLatestPrintOfAnArchive() {
        let marked = AppStore.markingVerdictEligibility(history)
        #expect(marked.map(\.acceptsVerdict) == [true, false, false, false, false])
    }

    @Test func fromBambuddy130EveryCompletedPrint() {
        let marked = AppStore.markingVerdictEligibility(history, eachPrint: true)
        #expect(marked.map(\.acceptsVerdict) == [true, true, false, true, false])
    }

    @Test func pageSaysWhetherBambuddyRatesEachPrint() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let new = try decoder.decode(BambuddyPrintLogPageDTO.self, from: Data(#"{"items":[],"total":0,"deleted_archive_ids":[]}"#.utf8))
        let old = try decoder.decode(BambuddyPrintLogPageDTO.self, from: Data(#"{"items":[],"total":0}"#.utf8))
        #expect(new.ratesEachPrint)
        #expect(!old.ratesEachPrint)
    }
}

/// AMS drying (Bambuddy 1.4): plan decoding and the server's human-readable error details.
struct AMSDryingTests {
    @Test func decodesPlanWithMissingFields() throws {
        let decoder = BambuddyAPIClient.makeDecoder()
        let full = #"{"printer_id":1,"ams_id":128,"dryer":"n3s","printing":false,"temp":55,"hours":8,"filament":"PLA","trays":[]}"#
        let plan = try decoder.decode(BambuddyAPIClient.DryingPlanDTO.self, from: Data(full.utf8))
        #expect(plan.temp == 55 && plan.hours == 8 && plan.filament == "PLA" && plan.dryer == "n3s")
        let sparse = try decoder.decode(BambuddyAPIClient.DryingPlanDTO.self, from: Data(#"{"dryer":"n3f"}"#.utf8))
        #expect(sparse.temp == nil && sparse.hours == nil)
    }

    @Test func readsFastAPIDetail() {
        #expect(BambuddyAPIClient.serverDetail(fromBody: #"{"detail":"AMS is busy"}"#) == "AMS is busy")
        #expect(BambuddyAPIClient.serverDetail(fromBody: "not json") == nil)
        #expect(BambuddyAPIClient.serverDetail(fromBody: #"{"detail":[{"msg":"x"}]}"#) == nil)
    }
}

/// Bambuddy 1.4.1 adds `queue_item_id` to print-log rows.
struct PrintLogQueueJobTests {
    private func decode(_ extra: String) throws -> BambuddyPrintLogEntryDTO {
        let json = #"{"id":9,"status":"completed","created_at":"2026-12-23T00:00:00"\#(extra)}"#
        return try BambuddyAPIClient.makeDecoder().decode(BambuddyPrintLogEntryDTO.self, from: Data(json.utf8))
    }

    @Test func readsQueueItemID() throws {
        #expect(try decode(#","queue_item_id":42"#).queueItemId == 42)
    }

    @Test func absentOrNullMeansNotQueued() throws {
        #expect(try decode("").queueItemId == nil)
        #expect(try decode(#","queue_item_id":null"#).queueItemId == nil)
    }
}

/// The queue job a History row opens (`GET /queue/{id}`): finished jobs map too.
@MainActor
struct QueueJobMappingTests {
    private func decode(_ json: String) throws -> BambuddyQueueItemDTO {
        try BambuddyAPIClient.makeDecoder().decode(BambuddyQueueItemDTO.self, from: Data(json.utf8))
    }

    @Test func mapsAFailedJobWithItsError() throws {
        let dto = try decode(#"{"id":7,"printer_id":2,"printer_name":"H2C","archive_name":"Clip.gcode.3mf","position":0,"status":"failed","manual_start":false,"label":" Order 12 ","error_message":"Filament runout","started_at":"2026-12-20T10:00:00","completed_at":"2026-12-20T11:00:00","created_by_username":"victor"}"#)
        let job = AppStore.mapQueueJob(dto)
        #expect(job.status == .failed)
        #expect(job.destination == "H2C")
        #expect(job.label == "Order 12")
        #expect(job.errorMessage == "Filament runout")
        #expect(job.createdBy == "victor")
        #expect(job.startedAt != nil && job.finishedAt != nil)
    }

    @Test func statusesAndModelDestination() throws {
        let dto = try decode(#"{"id":8,"target_model":"X1C","position":1,"status":"skipped","manual_start":false}"#)
        let job = AppStore.mapQueueJob(dto)
        #expect(job.status == .skipped)
        #expect(job.destination.contains("X1C"))
        #expect(QueueJob.Status("Canceled") == .cancelled)
        #expect(QueueJob.Status("weird") == .other("weird"))
    }
}
