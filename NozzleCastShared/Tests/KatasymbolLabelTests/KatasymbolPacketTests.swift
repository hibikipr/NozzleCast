import XCTest
@testable import KatasymbolLabel

final class KatasymbolPacketTests: XCTestCase {
    // Vectors from the reference driver's btCommandFrame and t15DataFrames.
    func testCommandFramesMatchTheReferenceDriver() {
        XCTAssertEqual(hexString(KatasymbolPacket.command(0x11)), "7e5a0c001001aa110100000100000000")
        XCTAssertEqual(hexString(KatasymbolPacket.command(0x5C, 512, 3)), "7e5a0c001001aa5c0600000100020300")
        XCTAssertEqual(hexString(KatasymbolPacket.command(0x38, 0xFFFE)), "7e5a0c001001aa38fe010001feff0000")
        XCTAssertEqual(hexString(KatasymbolPacket.command(0x10, 0)), "7e5a0c001001aa100100000100000000")
    }

    func testDataFramesMatchTheReferenceDriver() {
        let stream: [UInt8] = (0..<1234).map { UInt8(truncatingIfNeeded: $0 &* 13 &+ 5) }
        let frames = KatasymbolPacket.dataFrames(for: stream)
        XCTAssertEqual(frames.map(fnv), ["d8ad8f37f8393425", "8942dd04e02036eb", "c1e39eb1729f67fb"])
        XCTAssertTrue(frames.allSatisfy { $0.count == 512 })
    }

    func testDataFrameCarriesIndexCountAndPayload() {
        let stream = [UInt8](repeating: 0x55, count: 700)
        let frames = KatasymbolPacket.dataFrames(for: stream)
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(Array(frames[0][0..<8]), [0x7E, 0x5A, 0xFC, 0x01, 0x10, 0x02, 0xAA, 0xBB])
        XCTAssertEqual(frames[0][10], 0)
        XCTAssertEqual(frames[0][11], 2)
        XCTAssertEqual(frames[1][10], 1)
        XCTAssertEqual(frames[0][12], 0x55)
        var sum = 0
        for i in 10..<512 { sum += Int(frames[1][i]) }
        XCTAssertEqual(Int(frames[1][8]) | (Int(frames[1][9]) << 8), sum & 0xFFFF)
    }

    func testParserReassemblesFramesSplitAcrossChunksAndResynchronises() {
        let a = KatasymbolPacket.command(0x11)
        let b = KatasymbolPacket.command(0x12, 7, 9)
        var parser = KatasymbolFrameParser()
        let garbage: [UInt8] = [0x00, 0x7E, 0x01]
        let stream = garbage + a + b
        var frames: [[UInt8]] = []
        for byte in stream { frames += parser.push([byte]) }
        XCTAssertEqual(frames, [a, b])
        XCTAssertEqual(parser.push(a + b), [a, b])
    }

    func testParserWaitsForTheRestOfAFrame() {
        let a = KatasymbolPacket.command(0x11)
        var parser = KatasymbolFrameParser()
        XCTAssertTrue(parser.push(Array(a[0..<10])).isEmpty)
        XCTAssertEqual(parser.push(Array(a[10...])), [a])
    }

    func testImplausibleLengthIsSkipped() {
        var parser = KatasymbolFrameParser()
        let a = KatasymbolPacket.command(0x11)
        // 7E 5A with a length of 0xFFFF is not a frame; the real one behind it is still found.
        XCTAssertEqual(parser.push([0x7E, 0x5A, 0xFF, 0xFF, 0x00] + a), [a])
    }
}
