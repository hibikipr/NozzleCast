import XCTest
@testable import NiimbotLabel

final class NiimbotBLETests: XCTestCase {
    func testNameMatching() {
        XCTAssertTrue(NiimbotBLE.looksLikeNiimbot(name: "D110_M-H000000000"))
        XCTAssertTrue(NiimbotBLE.looksLikeNiimbot(name: "d110"))
        XCTAssertTrue(NiimbotBLE.looksLikeNiimbot(name: " B21-ABC "))
        XCTAssertFalse(NiimbotBLE.looksLikeNiimbot(name: nil))
        XCTAssertFalse(NiimbotBLE.looksLikeNiimbot(name: ""))
        XCTAssertFalse(NiimbotBLE.looksLikeNiimbot(name: "AirPods Pro"))
        XCTAssertFalse(NiimbotBLE.looksLikeNiimbot(name: "Bose QC"))
    }

    func testChunking() {
        let bytes: [UInt8] = Array(0..<10)
        XCTAssertEqual(NiimbotBLE.chunks(of: bytes, maxLength: 4), [[0, 1, 2, 3], [4, 5, 6, 7], [8, 9]])
        XCTAssertEqual(NiimbotBLE.chunks(of: bytes, maxLength: 10), [bytes])
        XCTAssertEqual(NiimbotBLE.chunks(of: bytes, maxLength: 100), [bytes])
        XCTAssertEqual(NiimbotBLE.chunks(of: [], maxLength: 4), [])
        // Nonsense limits fall back to 20 instead of looping forever.
        XCTAssertEqual(NiimbotBLE.chunks(of: Array(repeating: 7, count: 45), maxLength: 0).map(\.count), [20, 20, 5])
        XCTAssertEqual(NiimbotBLE.chunks(of: bytes, maxLength: 3).joined().map { $0 }, bytes)
    }

    func testSessionMapsLinkTimeoutToRequestTimeout() async {
        let session = NiimbotSession(link: SilentLink())
        do {
            _ = try await session.connect()
            XCTFail("connect should time out")
        } catch let error as NiimbotError {
            XCTAssertEqual(error, NiimbotError.timeout(command: NiimbotCommand.connect))
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }
}

/// A printer that never answers.
private struct SilentLink: NiimbotLink {
    func write(_ bytes: [UInt8]) async throws {}
    func receive(timeout: TimeInterval) async throws -> [UInt8] { throw NiimbotLinkTimeout() }
}
