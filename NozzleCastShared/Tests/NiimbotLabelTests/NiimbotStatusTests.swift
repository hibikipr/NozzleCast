import XCTest
@testable import NiimbotLabel

// Reply vectors from niimbluelib by MultiMote (MIT License), src/test/dumps.ts
// (D110M_V4_23, B1_V5_22, C1_V3_12, D110_V13_14). Serial-number and Bluetooth-address
// replies from those dumps are deliberately not used.

final class NiimbotStatusTests: XCTestCase {
    private func packet(_ text: String) throws -> NiimbotPacket {
        return try NiimbotPacket.decode(hex(text))
    }

    func testConnectResult() throws {
        XCTAssertEqual(try NiimbotParse.connectResult(packet("55 55 c2 01 03 c0 aa aa")), NiimbotConnectResult.connectedV3)
        XCTAssertEqual(try NiimbotParse.connectResult(packet("55 55 c2 01 02 c1 aa aa")), NiimbotConnectResult.connectedNew)
    }

    func testPrinterStatusDataProtocolVersions() throws {
        // D110_M v4 dump: bytes 11,12 = 03 01 -> 301 -> v4
        let d110m: NiimbotPrinterStatusData = NiimbotPrinterStatusData.parse(
            try packet("55 55 b5 10 30 30 23 28 00 c8 00 00 00 0a 00 03 01 12 ee 00 92 aa aa"))
        XCTAssertEqual(d110m, NiimbotPrinterStatusData(protocolVersion: 4, supportColor: false))
        // B1 dump: 02 04 -> 204 -> v3, colour flag set
        let b1: NiimbotPrinterStatusData = NiimbotPrinterStatusData.parse(
            try packet("55 55 b5 10 30 30 03 20 00 c8 00 00 00 0f 01 02 04 01 98 00 df aa aa"))
        XCTAssertEqual(b1, NiimbotPrinterStatusData(protocolVersion: 3, supportColor: true))
        // C1 dump (13 bytes): 03 02 -> 302 -> v5
        let c1: NiimbotPrinterStatusData = NiimbotPrinterStatusData.parse(
            try packet("5555 b5 0d 3030032000c80000000a000302 58 aaaa"))
        XCTAssertEqual(c1.protocolVersion, 5)
        // too short -> 0
        XCTAssertEqual(NiimbotPrinterStatusData.parse(NiimbotPacket(command: 0xB5, data: [1, 2, 3])).protocolVersion, 0)

        XCTAssertEqual(NiimbotPrinterStatusData.protocolVersion(fromStatusNumber: 203), 0)
        XCTAssertEqual(NiimbotPrinterStatusData.protocolVersion(fromStatusNumber: 299), 3)
        XCTAssertEqual(NiimbotPrinterStatusData.protocolVersion(fromStatusNumber: 300), 4)
        XCTAssertEqual(NiimbotPrinterStatusData.protocolVersion(fromStatusNumber: 302), 5)
    }

    func testModelID() throws {
        XCTAssertEqual(try NiimbotParse.modelID(packet("5555 48 02 0910 53 aaaa")), 2320)
        XCTAssertEqual(try NiimbotParse.modelID(packet("55 55 48 01 09 40 aa aa")), 2304)
        XCTAssertThrowsError(try NiimbotParse.modelID(NiimbotPacket(command: 0x48, data: [])))
    }

    func testHeartbeatPrinterInfo() throws {
        // D110_M v4 dump: hw 4.01, sw 4.23, 96 px head
        let d110m: NiimbotHeartbeatPrinterInfo = try NiimbotHeartbeatPrinterInfo.parse(
            packet("5555 de 0a 04010417006002020100 a3 aaaa"))
        XCTAssertEqual(d110m.hardwareVersion, "4.01")
        XCTAssertEqual(d110m.softwareVersion, "4.23")
        XCTAssertEqual(d110m.printheadWidth, 96)
        XCTAssertEqual(d110m.resolutionClass, 2)
        XCTAssertTrue(d110m.supportsRFID)
        XCTAssertFalse(d110m.supportsWriteRFID)

        // B1 dump: hw 5.10, sw 5.22, 384 px head
        let b1: NiimbotHeartbeatPrinterInfo = try NiimbotHeartbeatPrinterInfo.parse(
            packet("55 55 de 0a 05 0a 05 16 01 80 02 02 01 00 48 aa aa"))
        XCTAssertEqual(b1.hardwareVersion, "5.10")
        XCTAssertEqual(b1.softwareVersion, "5.22")
        XCTAssertEqual(b1.printheadWidth, 384)

        // D110 dump answers HeartbeatAdvanced1 with 10 bytes too; the parser only checks length,
        // like the reference, so the session relies on the request/response pairing.
        XCTAssertThrowsError(try NiimbotHeartbeatPrinterInfo.parse(NiimbotPacket(command: 0xDE, data: [1, 2, 3])))
    }

    func testBatteryLevel() throws {
        XCTAssertEqual(try NiimbotParse.batteryLevel(packet("55 55 4a 01 04 4f aa aa")), 100)
        XCTAssertEqual(try NiimbotParse.batteryLevel(packet("5555 4a 01 64 2f aaaa")), 100)
        XCTAssertEqual(try NiimbotParse.batteryLevel(NiimbotPacket(command: 0x4A, data: [2])), 50)
        XCTAssertEqual(try NiimbotParse.batteryLevel(NiimbotPacket(command: 0x4A, data: [57])), 57)
    }

    func testPrintStatus() throws {
        XCTAssertEqual(try NiimbotPrintStatus.parse(packet("55 55 b3 04 00 02 64 64 b5 aa aa")),
                       NiimbotPrintStatus(page: 2, pagePrintProgress: 100, pageFeedProgress: 100, error: 0))
        // 10-byte variant carries the error at offset 6
        let failed: NiimbotPrintStatus = try NiimbotPrintStatus.parse(
            packet("55 55 b3 0a 00 01 32 00 00 00 00 00 02 00 88 aa aa"))
        XCTAssertEqual(failed.page, 1)
        XCTAssertEqual(failed.pagePrintProgress, 50)
        XCTAssertEqual(failed.error, 0x02)
        XCTAssertThrowsError(try NiimbotPrintStatus.parse(NiimbotPacket(command: 0xB3, data: [0, 1])))
    }

    func testVersionFallbackFormat() throws {
        // D110 dump: PrinterInfo hardware version reply 05 1e
        XCTAssertEqual(try NiimbotParse.printerVersion(packet("55 55 4c 02 05 1e 55 aa aa")), "5.30/13.10")
    }

    func testPrinterErrorCodes() {
        XCTAssertEqual(NiimbotParse.printError(NiimbotPacket(command: 0xDB, data: [0x01])), NiimbotPrinterErrorCode.coverOpen)
        XCTAssertEqual(NiimbotPrinterErrorCode.lackPaper.name, "lackPaper")
        XCTAssertEqual(NiimbotPrinterErrorCode.nonDedicatedRibbon.rawValue, 0x35)
        XCTAssertEqual(NiimbotPrinterErrorCode(rawValue: 0x42).name, "unknown(0x42)")
        XCTAssertTrue(NiimbotPrinterErrorCode.coverOpen.description.contains("coverOpen"))
    }

    // MARK: Variant selection (findPrintTask)

    func testVariantSelectionTable() {
        let cases: [(Int?, Int, NiimbotPrintVariant)] = [
            (2320, 4, .d110mV4), // D110_M + protocol 4 -> exact match
            (2320, 3, .b1),
            (2320, 5, .b1), // only v4 is listed for D110_M
            (2320, 0, .b1),
            (2304, 0, .d110),
            (2305, 4, .d110),
            (nil, 4, .d110mV4),
            (nil, 5, .d110mV4),
            (nil, 3, .b1),
            (9999, 0, .b1),
            (9999, 4, .d110mV4),
        ]
        for (model, version, expected) in cases {
            XCTAssertEqual(NiimbotPrintVariant.select(modelID: model, protocolVersion: version), expected,
                           "model \(String(describing: model)) protocol \(version)")
        }
    }
}
