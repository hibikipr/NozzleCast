import Foundation
import Testing
@testable import NozzleCast

/// `GET /api/v1/updates/version` tells Bambuddy from the PrintBuddy fork by its `repo` field.
struct ServerFlavorDetectionTests {
    @Test func printBuddyRepoIsDetected() {
        #expect(ServerFlavor.detect(repo: "vmhomelab/Printbuddy") == .printbuddy)
    }

    @Test func detectionIgnoresCaseAndSurroundingWhitespace() {
        #expect(ServerFlavor.detect(repo: " VMHOMELAB/printbuddy ") == .printbuddy)
    }

    @Test func upstreamMissingOrUnknownRepoIsBambuddy() {
        #expect(ServerFlavor.detect(repo: "maziggy/bambuddy") == .bambuddy)
        #expect(ServerFlavor.detect(repo: "") == .bambuddy)
        #expect(ServerFlavor.detect(repo: nil) == .bambuddy)
        #expect(ServerFlavor.detect(repo: "vmhomelab/other") == .bambuddy)
    }
}

struct ServerVersionDecodingTests {
    private func decode(_ json: String) throws -> ServerVersionDTO {
        try BambuddyAPIClient.makeDecoder().decode(ServerVersionDTO.self, from: Data(json.utf8))
    }

    @Test func decodesPrintBuddyPayload() throws {
        let dto = try decode(#"{"version":"0.2.5.6","display_version":"0.2.5.6 (abc1234)","source_ref":"abc1234def","source_ref_short":"abc1234","repo":"vmhomelab/Printbuddy"}"#)
        #expect(dto.version == "0.2.5.6")
        #expect(dto.displayVersion == "0.2.5.6 (abc1234)")
        #expect(dto.sourceRef == "abc1234def")
        #expect(dto.sourceRefShort == "abc1234")
        #expect(dto.repo == "vmhomelab/Printbuddy")
        #expect(ServerFlavor.detect(repo: dto.repo) == .printbuddy)
    }

    @Test func sparsePayloadsDecodeWithoutRepo() throws {
        let empty = try decode("{}")
        #expect(empty.repo == nil)
        #expect(empty.version == nil)
        let versionOnly = try decode(#"{"version":"1.3.3"}"#)
        #expect(versionOnly.version == "1.3.3")
        #expect(versionOnly.repo == nil)
        #expect(ServerFlavor.detect(repo: versionOnly.repo) == .bambuddy)
    }
}
