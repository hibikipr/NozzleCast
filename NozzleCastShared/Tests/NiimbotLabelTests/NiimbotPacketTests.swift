import XCTest
@testable import NiimbotLabel

// Golden vectors come from niimbluelib by MultiMote (MIT License), src/test/dumps.ts and the
// comments in src/packets/packet_generator.ts; the others were derived by hand from the
// reference generator and checked with an independent XOR script.

func hex(_ text: String) -> [UInt8] {
    guard let bytes = NiimbotHex.bytes(text) else {
        XCTFail("bad hex literal: \(text)")
        return []
    }
    return bytes
}

final class NiimbotPacketTests: XCTestCase {
    // MARK: Framing

    func testConnectHasLeadingThreeByte() {
        XCTAssertEqual(NiimbotPacketBuilder.connect().bytes(), hex("03 5555 c1 01 01 c1 aaaa"))
    }

    func testSimpleRequestsMatchDumps() {
        XCTAssertEqual(NiimbotPacketBuilder.printerStatusData().bytes(), hex("55 55 a5 01 01 a5 aa aa"))
        XCTAssertEqual(NiimbotPacketBuilder.printerInfo(.printerModelId).bytes(), hex("55 55 40 01 08 49 aa aa"))
        XCTAssertEqual(NiimbotPacketBuilder.printerInfo(.batteryChargeLevel).bytes(), hex("55 55 40 01 0a 4b aa aa"))
        XCTAssertEqual(NiimbotPacketBuilder.printerInfo(.hardwareVersion).bytes(), hex("55 55 40 01 0c 4d aa aa"))
        XCTAssertEqual(NiimbotPacketBuilder.printerInfo(.softwareVersion).bytes(), hex("55 55 40 01 09 48 aa aa"))
        XCTAssertEqual(NiimbotPacketBuilder.heartbeat(.printerInfo).bytes(), hex("55 55 dc 01 03 de aa aa"))
        XCTAssertEqual(NiimbotPacketBuilder.heartbeat(.advanced2).bytes(), hex("55 55 dc 01 04 d9 aa aa"))
        XCTAssertEqual(NiimbotPacketBuilder.heartbeat(.advanced1).bytes(), hex("55 55 dc 01 01 dc aa aa"))
    }

    func testPrintSetupBuilders() throws {
        XCTAssertEqual(try NiimbotPacketBuilder.setDensity(3).bytes(), hex("55 55 21 01 03 23 aa aa"))
        XCTAssertEqual(NiimbotPacketBuilder.setLabelType(.withGaps).bytes(), hex("55 55 23 01 01 23 aa aa"))
        XCTAssertEqual(NiimbotPacketBuilder.printStart1b().bytes(), hex("55 55 01 01 01 01 aa aa"))
        XCTAssertEqual(try NiimbotPacketBuilder.printStart7b(totalPages: 3).bytes(),
                       hex("55 55 01 07 00 03 00 00 00 00 00 05 aa aa"))
        XCTAssertEqual(try NiimbotPacketBuilder.printStart9b(totalPages: 2, speed: 1).bytes(),
                       hex("55 55 01 09 00 02 00 00 00 00 00 01 00 0b aa aa"))
        XCTAssertEqual(try NiimbotPacketBuilder.setPageSize4b(rows: 310, cols: 96).bytes(),
                       hex("55 55 13 04 01 36 00 60 40 aa aa"))
        XCTAssertEqual(try NiimbotPacketBuilder.setPageSize6b(rows: 310, cols: 96, copies: 2).bytes(),
                       hex("55 55 13 06 01 36 00 60 00 02 40 aa aa"))
        XCTAssertEqual(try NiimbotPacketBuilder.setPageSize13b(rows: 310, cols: 96, copies: 2).bytes(),
                       hex("55 55 13 0d 01 36 00 60 00 02 00 00 00 00 00 00 00 4b aa aa"))
        XCTAssertEqual(try NiimbotPacketBuilder.setPrintQuantity(2).bytes(), hex("55 55 15 02 00 02 15 aa aa"))
        XCTAssertEqual(NiimbotPacketBuilder.printStatus().bytes(), hex("55 55 a3 01 01 a3 aa aa"))
        XCTAssertEqual(NiimbotPacketBuilder.printEnd().bytes(), hex("55 55 f3 01 01 f3 aa aa"))
        XCTAssertEqual(NiimbotPacketBuilder.pageStart().bytes(), hex("55 55 03 01 01 03 aa aa"))
        XCTAssertEqual(NiimbotPacketBuilder.pageEnd().bytes(), hex("55 55 e3 01 01 e3 aa aa"))
        XCTAssertEqual(NiimbotPacketBuilder.printClear().bytes(), hex("55 55 20 01 01 20 aa aa"))
    }

    func testDecodeRoundTripAndErrors() throws {
        let packet: NiimbotPacket = try NiimbotPacket.decode(hex("55 55 c2 01 03 c0 aa aa"))
        XCTAssertEqual(packet, NiimbotPacket(command: 0xC2, data: [0x03]))
        XCTAssertEqual(try NiimbotPacket.decode(NiimbotPacketBuilder.connect().bytes()), NiimbotPacketBuilder.connect())

        XCTAssertThrowsError(try NiimbotPacket.decode(hex("55 55 c2 01 03 c1 aa aa"))) // checksum
        XCTAssertThrowsError(try NiimbotPacket.decode(hex("55 55 c2 01 03 c0 aa ab"))) // tail
        XCTAssertThrowsError(try NiimbotPacket.decode(hex("55 54 c2 01 03 c0 aa aa"))) // head
        XCTAssertThrowsError(try NiimbotPacket.decode(hex("55 55 c2 02 03 c0 aa aa"))) // length
        XCTAssertThrowsError(try NiimbotPacket.decode(hex("55 55 c2 01")))
    }

    func testOversizedPayloadIsRejected() {
        let packet: NiimbotPacket = NiimbotPacket(command: 0x85, data: [UInt8](repeating: 0, count: 256))
        XCTAssertThrowsError(try packet.validate()) { error in
            XCTAssertEqual(error as? NiimbotError, NiimbotError.packetTooLarge(256))
        }
        XCTAssertThrowsError(try NiimbotPacketBuilder.printBitmapRow(
            row: 0, repeatCount: 1, data: [UInt8](repeating: 0xFF, count: 250), printheadPixels: 0))
        XCTAssertNoThrow(try NiimbotPacket(command: 0x85, data: [UInt8](repeating: 0, count: 255)).validate())
    }

    // MARK: Rows

    func testIndexedRowGoldenVector() throws {
        // 5555 83 0e 007e 000400 01 0027 0028 0029 002a fa aaaa (packet_generator.ts comment):
        // black pixels 39...42 -> byte 4 = 0x01, byte 5 = 0xE0.
        var row: [UInt8] = [UInt8](repeating: 0, count: 12)
        row[4] = 0x01
        row[5] = 0xE0
        let expected: [UInt8] = hex("5555 83 0e 007e 000400 01 0027 0028 0029 002a fa aaaa")
        // printhead unknown -> total mode [0, low, high]
        XCTAssertEqual(try NiimbotPacketBuilder.printBitmapRowIndexed(
            row: 0x7E, repeatCount: 1, data: row, printheadPixels: 0).bytes(), expected)
        // 96-px head -> split mode, all four pixels in chunk 1 -> same bytes
        XCTAssertEqual(try NiimbotPacketBuilder.printBitmapRowIndexed(
            row: 0x7E, repeatCount: 1, data: row, printheadPixels: 96).bytes(), expected)
    }

    func testIndexedRowRefusesMoreThanSixPixels() {
        XCTAssertThrowsError(try NiimbotPacketBuilder.printBitmapRowIndexed(
            row: 0, repeatCount: 1, data: [0x7F, 0x00], printheadPixels: 0))
    }

    func testBitmapRowSplitAndTotal() throws {
        let full: [UInt8] = [UInt8](repeating: 0xFF, count: 12)
        XCTAssertEqual(try NiimbotPacketBuilder.printBitmapRow(row: 3, repeatCount: 255, data: full, printheadPixels: 96).bytes(),
                       hex("55 55 85 12 00 03 20 20 20 ff ff ff ff ff ff ff ff ff ff ff ff ff 4b aa aa"))
        XCTAssertEqual(try NiimbotPacketBuilder.printBitmapRow(row: 3, repeatCount: 1, data: full, printheadPixels: 0).bytes(),
                       hex("55 55 85 12 00 03 00 60 00 01 ff ff ff ff ff ff ff ff ff ff ff ff f5 aa aa"))
    }

    func testEmptyRow() throws {
        XCTAssertEqual(try NiimbotPacketBuilder.printEmptyRow(row: 0, repeatCount: 2).bytes(), hex("55 55 84 03 00 00 02 85 aa aa"))
        XCTAssertThrowsError(try NiimbotPacketBuilder.printEmptyRow(row: 0, repeatCount: 0))
        XCTAssertThrowsError(try NiimbotPacketBuilder.printEmptyRow(row: 0, repeatCount: 256))
        XCTAssertThrowsError(try NiimbotPacketBuilder.printEmptyRow(row: 70_000, repeatCount: 1))
    }

    func testRunsLongerThan255AreSplit() throws {
        let full: [UInt8] = [UInt8](repeating: 0xFF, count: 12)
        let run: NiimbotImageRow = NiimbotImageRow(kind: .pixels, rowNumber: 3, repeatCount: 300, blackPixelCount: 96, data: full)
        let packets: [NiimbotPacket] = try NiimbotPacketBuilder.rowPackets(for: run, printheadPixels: 96)
        XCTAssertEqual(packets.map { $0.bytes() }, [
            hex("55 55 85 12 00 03 20 20 20 ff ff ff ff ff ff ff ff ff ff ff ff ff 4b aa aa"),
            hex("55 55 85 12 01 02 20 20 20 2d ff ff ff ff ff ff ff ff ff ff ff ff 99 aa aa"),
        ])

        let void: NiimbotImageRow = NiimbotImageRow(kind: .void, rowNumber: 0, repeatCount: 600, blackPixelCount: 0, data: nil)
        let voidPackets: [NiimbotPacket] = try NiimbotPacketBuilder.rowPackets(for: void, printheadPixels: 96)
        XCTAssertEqual(voidPackets.map { $0.data }, [[0x00, 0x00, 255], [0x00, 0xFF, 255], [0x01, 0xFE, 90]])
    }

    func testPixelRowWithoutDataThrows() {
        let run: NiimbotImageRow = NiimbotImageRow(kind: .pixels, rowNumber: 0, repeatCount: 1, blackPixelCount: 3, data: nil)
        XCTAssertThrowsError(try NiimbotPacketBuilder.rowPackets(for: run, printheadPixels: 96))
    }

    // MARK: Pixel counting quirk

    func testPixelCountTotalModeQuirk() {
        let data: [UInt8] = [UInt8](repeating: 0xFF, count: 40) // 320 px > 96-px head -> total
        let count: NiimbotPixelCount = NiimbotPacketBuilder.countPixelsForBitmapPacket(data, printheadPixels: 96)
        XCTAssertEqual(count.total, 320)
        XCTAssertEqual(count.parts, [0x00, 0x40, 0x01]) // [0, low, high]
    }

    func testPixelCountSplitMode() {
        // 96 px head: chunk = 4 bytes
        let data: [UInt8] = [0x01, 0, 0, 0, 0x03, 0, 0, 0, 0xFF, 0, 0, 0x80]
        let count: NiimbotPixelCount = NiimbotPacketBuilder.countPixelsForBitmapPacket(data, printheadPixels: 96)
        XCTAssertEqual(count.total, 12)
        XCTAssertEqual(count.parts, [1, 2, 9])
        let forcedTotal: NiimbotPixelCount = NiimbotPacketBuilder.countPixelsForBitmapPacket(data, printheadPixels: 96, mode: .total)
        XCTAssertEqual(forcedTotal.parts, [0, 12, 0])
        let unknownHead: NiimbotPixelCount = NiimbotPacketBuilder.countPixelsForBitmapPacket(data, printheadPixels: 0)
        XCTAssertEqual(unknownHead.parts, [0, 12, 0])
    }

    func testIndexPixels() {
        XCTAssertEqual(NiimbotPacketBuilder.indexPixels([0x80, 0x01]), [0x00, 0x00, 0x00, 0x0F])
    }

    // MARK: Command map

    func testExpectedResponses() {
        XCTAssertEqual(NiimbotCommandMap.expectedResponses(for: NiimbotCommand.connect), [0xC2])
        XCTAssertEqual(NiimbotCommandMap.expectedResponses(for: NiimbotCommand.heartbeat), [0xDE, 0xDF, 0xDD, 0xD9])
        XCTAssertEqual(NiimbotCommandMap.expectedResponses(for: NiimbotCommand.setPageSize), [0x14])
        XCTAssertEqual(NiimbotCommandMap.expectedResponses(for: NiimbotCommand.printStatus), [0xB3])
        XCTAssertNil(NiimbotCommandMap.expectedResponses(for: NiimbotCommand.printBitmapRow))
        XCTAssertNil(NiimbotCommandMap.expectedResponses(for: NiimbotCommand.printBitmapRowIndexed))
        XCTAssertNil(NiimbotCommandMap.expectedResponses(for: NiimbotCommand.printEmptyRow))
    }

    // MARK: Assembler

    func testAssemblerSplitChunks() {
        var assembler: NiimbotPacketAssembler = NiimbotPacketAssembler()
        XCTAssertEqual(assembler.feed(hex("55")), [])
        XCTAssertEqual(assembler.feed(hex("55 c2 01")), [])
        XCTAssertEqual(assembler.feed(hex("03 c0 aa")), [])
        XCTAssertEqual(assembler.feed(hex("aa")), [NiimbotPacket(command: 0xC2, data: [0x03])])
        XCTAssertEqual(assembler.pendingByteCount, 0)
    }

    func testAssemblerMergedChunk() {
        var assembler: NiimbotPacketAssembler = NiimbotPacketAssembler()
        let packets: [NiimbotPacket] = assembler.feed(hex("55554a01044faaaa5555f40101f4aaaa5555e0"))
        XCTAssertEqual(packets, [NiimbotPacket(command: 0x4A, data: [0x04]), NiimbotPacket(command: 0xF4, data: [0x01])])
        XCTAssertEqual(assembler.feed(hex("02 00 01 e3 aa aa")), [NiimbotPacket(command: 0xE0, data: [0x00, 0x01])])
    }

    func testAssemblerResyncsOnGarbageAndBadChecksum() {
        var assembler: NiimbotPacketAssembler = NiimbotPacketAssembler()
        // garbage, a frame with a bad checksum, a lone 55, then a good frame
        let input: [UInt8] = hex("00 13 aa 55 55 c2 01 03 ff aa aa 55 55 55 f4 01 01 f4 aa aa")
        XCTAssertEqual(assembler.feed(input), [NiimbotPacket(command: 0xF4, data: [0x01])])
        XCTAssertGreaterThan(assembler.droppedByteCount, 0)
        XCTAssertEqual(assembler.pendingByteCount, 0)
    }

    func testAssemblerResetDropsPartialFrame() {
        var assembler: NiimbotPacketAssembler = NiimbotPacketAssembler()
        XCTAssertEqual(assembler.feed(hex("55 55 b5 10 30")), [])
        assembler.reset()
        XCTAssertEqual(assembler.feed(hex("55 55 f4 01 01 f4 aa aa")), [NiimbotPacket(command: 0xF4, data: [0x01])])
    }

    func testHexHelpers() {
        XCTAssertEqual(NiimbotHex.string([0x55, 0x0A, 0xFF]), "55 0a ff")
        XCTAssertNil(NiimbotHex.bytes("5"))
        XCTAssertNil(NiimbotHex.bytes("zz"))
    }
}
