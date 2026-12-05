import Foundation
import XCTest
@testable import NiimbotLabel

// End-to-end flows against a scripted printer. Expected sequences follow niimbluelib by MultiMote
// (MIT License): src/print_tasks/{B1,D110MV4,D110}PrintTask.ts and src/packets/protocol.ts.

struct FakeLinkTimeout: Error, Equatable {}

/// Plays a printer: every written frame is decoded and recorded, and the handler's reply chunks
/// (raw bytes, possibly several frames or partial frames) are queued for `receive`. `receive`
/// throws immediately when nothing is queued, which the session sees as a timeout.
final class FakePrinter: NiimbotLink, @unchecked Sendable {
    /// (packet, how many times this command was seen before) -> reply chunks
    typealias Handler = (NiimbotPacket, Int) -> [[UInt8]]

    private let lock: NSLock = NSLock()
    private let handler: Handler
    private var pending: [[UInt8]] = []
    private var counts: [UInt8: Int] = [:]
    private var sentPackets: [NiimbotPacket] = []
    private var writes: [[UInt8]] = []

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    var sent: [NiimbotPacket] {
        lock.lock()
        defer { lock.unlock() }
        return sentPackets
    }

    var sentCommands: [UInt8] {
        return sent.map { (packet: NiimbotPacket) -> UInt8 in packet.command }
    }

    var rawWrites: [[UInt8]] {
        lock.lock()
        defer { lock.unlock() }
        return writes
    }

    func write(_ bytes: [UInt8]) async throws {
        try record(bytes)
    }

    func receive(timeout: TimeInterval) async throws -> [UInt8] {
        return try next()
    }

    private func record(_ bytes: [UInt8]) throws {
        let packet: NiimbotPacket = try NiimbotPacket.decode(bytes)
        lock.lock()
        defer { lock.unlock() }
        writes.append(bytes)
        sentPackets.append(packet)
        let seen: Int = counts[packet.command] ?? 0
        counts[packet.command] = seen + 1
        pending.append(contentsOf: handler(packet, seen))
    }

    private func next() throws -> [UInt8] {
        lock.lock()
        defer { lock.unlock() }
        if pending.isEmpty {
            throw FakeLinkTimeout()
        }
        return pending.removeFirst()
    }
}

final class TraceCollector: @unchecked Sendable {
    private let lock: NSLock = NSLock()
    private var storage: [String] = []

    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func append(_ line: String) {
        lock.lock()
        storage.append(line)
        lock.unlock()
    }

    var closure: @Sendable (String) -> Void {
        return { [self] (line: String) in self.append(line) }
    }
}

final class ProgressCollector: @unchecked Sendable {
    private let lock: NSLock = NSLock()
    private var storage: [Double] = []

    var values: [Double] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    var closure: @Sendable (Double) -> Void {
        return { [self] (value: Double) in
            self.lock.lock()
            self.storage.append(value)
            self.lock.unlock()
        }
    }
}

/// Concatenates byte lists (avoids long `+` chains that are slow to type-check).
private func seq(_ parts: [UInt8]...) -> [UInt8] {
    var out: [UInt8] = []
    for part in parts {
        out.append(contentsOf: part)
    }
    return out
}

private func frame(_ command: UInt8, _ data: [UInt8]) -> [UInt8] {
    return NiimbotPacket(command: command, data: data).bytes()
}

private func status(page: Int) -> [UInt8] {
    return frame(0xB3, [UInt8(page >> 8), UInt8(page & 0xFF), 100, 100])
}

// Replies taken from the D110M_V4_23 dump (src/test/dumps.ts).
private let statusDataV4: [UInt8] = hex("55 55 b5 10 30 30 23 28 00 c8 00 00 00 0a 00 03 01 12 ee 00 92 aa aa")
// B1_V5_22 dump: protocol v3.
private let statusDataV3: [UInt8] = hex("55 55 b5 10 30 30 03 20 00 c8 00 00 00 0f 01 02 04 01 98 00 df aa aa")
private let modelD110M: [UInt8] = hex("5555 48 02 0910 53 aaaa")
private let heartbeatInfo96: [UInt8] = hex("5555 de 0a 04010417006002020100 a3 aaaa")

/// 96 x 310 test page: void x2, one indexed row, a 300-row full-black run (split 255 + 45), void x7.
private func testImage() -> NiimbotEncodedImage {
    var sparse: [UInt8] = [UInt8](repeating: 0, count: 12)
    sparse[4] = 0x01
    sparse[5] = 0xE0
    let full: [UInt8] = [UInt8](repeating: 0xFF, count: 12)
    return NiimbotEncodedImage(cols: 96, rows: 310, rowRuns: [
        NiimbotImageRow(kind: .void, rowNumber: 0, repeatCount: 2, blackPixelCount: 0, data: nil),
        NiimbotImageRow(kind: .pixels, rowNumber: 2, repeatCount: 1, blackPixelCount: 4, data: sparse),
        NiimbotImageRow(kind: .pixels, rowNumber: 3, repeatCount: 300, blackPixelCount: 96, data: full),
        NiimbotImageRow(kind: .void, rowNumber: 303, repeatCount: 7, blackPixelCount: 0, data: nil),
    ])
}

private let rowCommands: [UInt8] = [0x84, 0x83, 0x85, 0x85, 0x84]

/// Answers every request the way a well-behaved printer does. `connectResult`, `statusData`,
/// `model`, `heartbeat` and `pages` (PrintStatus page per poll, indexed by occurrence) vary.
private func printerHandler(
    connectResult: UInt8,
    statusData: [UInt8],
    model: [UInt8],
    heartbeat: [[UInt8]],
    pollPages: [Int],
    pageEndReply: [[UInt8]]? = nil,
    printEndReply: [[UInt8]]? = nil
) -> FakePrinter.Handler {
    return { (packet: NiimbotPacket, seen: Int) -> [[UInt8]] in
        switch packet.command {
        case 0xC1: return [frame(0xC2, [connectResult])]
        case 0xA5: return [statusData]
        case 0x40:
            switch packet.data.first ?? 0 {
            case 0x08: return [model]
            case 0x0A: return [frame(0x4A, [0x03])]
            case 0x0C: return [frame(0x4C, [0x05, 0x1E])]
            case 0x09: return [frame(0x49, [0x05, 0x22])]
            default: return [frame(0x00, [0x01])]
            }
        case 0xDC:
            if packet.data == [0x03] {
                return heartbeat
            }
            return [] // trailing one-way heartbeat: no answer needed
        case 0x21: return [frame(0x31, [1])]
        case 0x23: return [frame(0x33, [1])]
        case 0x01: return [frame(0x02, [1])]
        case 0x20: return [frame(0x30, [1])]
        case 0x03: return [frame(0x04, [1])]
        case 0x13:
            // split one reply across two notifications
            let reply: [UInt8] = frame(0x14, [1])
            return [Array(reply[0..<3]), Array(reply[3...])]
        case 0x15: return [frame(0x16, [1])]
        case 0xE3:
            if let custom = pageEndReply {
                return custom
            }
            // page index + check line + PageEnd reply merged in one notification
            return [seq(frame(0xE0, [0x00, 0x01]), frame(0xD3, [0x00, 0x01]), frame(0xE4, [1]))]
        case 0xA3:
            let page: Int = seen < pollPages.count ? pollPages[seen] : (pollPages.last ?? 0)
            return [status(page: page)]
        case 0xF3:
            if let custom = printEndReply {
                return custom
            }
            return [frame(0xF4, [1])]
        default:
            return [] // row data: one-way
        }
    }
}

private func fastOptions(_ override: NiimbotPrintVariant? = nil) -> NiimbotPrintOptions {
    return NiimbotPrintOptions(
        density: 3,
        variantOverride: override,
        statusPollInterval: 0,
        statusTimeout: 1,
        pageTimeout: 1,
        statusPollLimit: 5)
}

final class NiimbotSessionTests: XCTestCase {
    // MARK: D110M V4

    func testD110MV4EndToEnd() async throws {
        // occurrence 0 is the one-way PrintStatus before SetPageSize; its reply must be skipped.
        let printer: FakePrinter = FakePrinter(handler: printerHandler(
            connectResult: 3, statusData: statusDataV4, model: modelD110M,
            heartbeat: [heartbeatInfo96], pollPages: [0, 1, 2]))
        let trace: TraceCollector = TraceCollector()
        let progress: ProgressCollector = ProgressCollector()
        let session: NiimbotSession = NiimbotSession(link: printer, trace: trace.closure, packetInterval: 0)

        let info: NiimbotPrinterInfo = try await session.connect()
        XCTAssertEqual(info.connectResult, NiimbotConnectResult.connectedV3)
        XCTAssertEqual(info.protocolVersion, 4)
        XCTAssertEqual(info.modelID, 2320)
        XCTAssertEqual(info.printheadWidth, 96)
        XCTAssertEqual(info.hardwareVersion, "4.01")
        XCTAssertEqual(info.softwareVersion, "4.23")
        XCTAssertEqual(info.batteryPercent, 75)
        XCTAssertEqual(info.suggestedVariant, .d110mV4)

        let report: NiimbotPrintReport = try await session.print(
            pages: [NiimbotPrintPage(image: testImage(), copies: 2)],
            options: fastOptions(),
            progress: progress.closure)

        XCTAssertEqual(report, NiimbotPrintReport(
            variant: .d110mV4, variantOverridden: false, protocolVersion: 4, modelID: 2320,
            pagesPrinted: 2, printEndAcknowledged: true))
        let lastVariant: NiimbotPrintVariant? = await session.lastVariant
        XCTAssertEqual(lastVariant, .d110mV4)

        let expected: [UInt8] = seq(
            [0xC1, 0xA5, 0x40, 0x40, 0xDC],
            [0x23, 0x21, 0x01, 0xA3, 0x13], rowCommands, [0xE3],
            [0xA3, 0xA3, 0xF3, 0xDC])
        XCTAssertEqual(printer.sentCommands, expected)

        let writes: [[UInt8]] = printer.rawWrites
        XCTAssertEqual(writes[0], hex("03 5555 c1 01 01 c1 aaaa"))
        XCTAssertTrue(writes.contains(hex("55 55 23 01 01 23 aa aa")))
        XCTAssertTrue(writes.contains(hex("55 55 21 01 03 23 aa aa")))
        XCTAssertTrue(writes.contains(hex("55 55 01 09 00 02 00 00 00 00 00 01 00 0b aa aa")))
        // 13-byte page size: 310 rows, 96 cols, 2 copies
        XCTAssertTrue(writes.contains(hex("55 55 13 0d 01 36 00 60 00 02 00 00 00 00 00 00 00 4b aa aa")))
        // split-mode pixel counts with the 96-px head reported by the heartbeat
        XCTAssertTrue(writes.contains(hex("55 55 85 12 00 03 20 20 20 ff ff ff ff ff ff ff ff ff ff ff ff ff 4b aa aa")))
        XCTAssertTrue(writes.contains(hex("55 55 85 12 01 02 20 20 20 2d ff ff ff ff ff ff ff ff ff ff ff ff 99 aa aa")))
        XCTAssertEqual(writes.last, hex("55 55 dc 01 01 dc aa aa"))

        let lines: [String] = trace.lines
        XCTAssertTrue(lines.contains("tx 03 55 55 c1 01 01 c1 aa aa"))
        XCTAssertTrue(lines.contains("rx 55 55 c2 01 03 c0 aa aa"))
        XCTAssertTrue(lines.contains { (line: String) -> Bool in line.hasPrefix("note skipped 0xe0") })
        XCTAssertTrue(lines.contains { (line: String) -> Bool in line.hasPrefix("note skipped 0xd3") })
        XCTAssertTrue(lines.contains { (line: String) -> Bool in line.hasPrefix("note skipped 0xb3") })

        let values: [Double] = progress.values
        XCTAssertEqual(values.last, 1.0)
        XCTAssertEqual(values, values.sorted())
    }

    func testD110MV4PrintErrorStillEndsPrint() async throws {
        let printer: FakePrinter = FakePrinter(handler: printerHandler(
            connectResult: 3, statusData: statusDataV4, model: modelD110M,
            heartbeat: [heartbeatInfo96], pollPages: [0, 1],
            pageEndReply: [frame(0xDB, [0x01])]))
        let session: NiimbotSession = NiimbotSession(link: printer, packetInterval: 0)

        do {
            _ = try await session.print(pages: [NiimbotPrintPage(image: testImage())], options: fastOptions())
            XCTFail("expected a printer error")
        } catch let error as NiimbotError {
            XCTAssertEqual(error, NiimbotError.printer(.coverOpen))
        }

        // print() connected on its own, failed at PageEnd, and still sent PrintEnd + heartbeat.
        let expected: [UInt8] = seq(
            [0xC1, 0xA5, 0x40, 0x40, 0xDC],
            [0x23, 0x21, 0x01, 0xA3, 0x13], rowCommands, [0xE3],
            [0xF3, 0xDC])
        XCTAssertEqual(printer.sentCommands, expected)
    }

    // MARK: B1

    func testB1EndToEndForD110MOnProtocolV3() async throws {
        let printer: FakePrinter = FakePrinter(handler: printerHandler(
            connectResult: 3, statusData: statusDataV3, model: modelD110M,
            heartbeat: [heartbeatInfo96], pollPages: [1, 3]))
        let session: NiimbotSession = NiimbotSession(link: printer, packetInterval: 0)

        let info: NiimbotPrinterInfo = try await session.connect()
        XCTAssertEqual(info.protocolVersion, 3)
        XCTAssertEqual(info.suggestedVariant, .b1)

        let report: NiimbotPrintReport = try await session.print(
            pages: [NiimbotPrintPage(image: testImage(), copies: 2), NiimbotPrintPage(image: testImage(), copies: 1)],
            options: fastOptions())
        XCTAssertEqual(report.variant, .b1)
        XCTAssertEqual(report.pagesPrinted, 3)
        XCTAssertTrue(report.printEndAcknowledged)

        let page: [UInt8] = seq([0x03, 0x13], rowCommands, [0xE3])
        let expected: [UInt8] = seq(
            [0xC1, 0xA5, 0x40, 0x40, 0xDC],
            [0x21, 0x23, 0x01], page, page,
            [0xA3, 0xA3, 0xF3])
        XCTAssertEqual(printer.sentCommands, expected)

        let writes: [[UInt8]] = printer.rawWrites
        XCTAssertTrue(writes.contains(hex("55 55 01 07 00 03 00 00 00 00 00 05 aa aa")))
        XCTAssertTrue(writes.contains(hex("55 55 13 06 01 36 00 60 00 02 40 aa aa")))
    }

    func testVariantOverrideAndUnansweredPrintEnd() async throws {
        let printer: FakePrinter = FakePrinter(handler: printerHandler(
            connectResult: 3, statusData: statusDataV4, model: modelD110M,
            heartbeat: [heartbeatInfo96], pollPages: [1], printEndReply: []))
        let session: NiimbotSession = NiimbotSession(link: printer, packetInterval: 0)
        _ = try await session.connect()

        let report: NiimbotPrintReport = try await session.print(
            pages: [NiimbotPrintPage(image: testImage())], options: fastOptions(.b1))
        XCTAssertEqual(report.variant, .b1)
        XCTAssertTrue(report.variantOverridden)
        XCTAssertEqual(report.protocolVersion, 4)
        XCTAssertFalse(report.printEndAcknowledged)
        XCTAssertEqual(Array(printer.sentCommands.suffix(2)), [0xA3, 0xF3]) // no trailing heartbeat for B1
    }

    func testStatusErrorThrowsAndEndsPrint() async throws {
        let failing: [UInt8] = frame(0xB3, [0x00, 0x00, 0x10, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00])
        let base: FakePrinter.Handler = printerHandler(
            connectResult: 3, statusData: statusDataV3, model: modelD110M,
            heartbeat: [heartbeatInfo96], pollPages: [0])
        let printer: FakePrinter = FakePrinter(handler: { (packet: NiimbotPacket, seen: Int) -> [[UInt8]] in
            if packet.command == 0xA3 {
                return [failing]
            }
            return base(packet, seen)
        })
        let session: NiimbotSession = NiimbotSession(link: printer, packetInterval: 0)

        do {
            _ = try await session.print(pages: [NiimbotPrintPage(image: testImage())], options: fastOptions())
            XCTFail("expected a printer error")
        } catch let error as NiimbotError {
            XCTAssertEqual(error, NiimbotError.printer(.lackPaper))
        }
        XCTAssertEqual(Array(printer.sentCommands.suffix(2)), [0xA3, 0xF3])
    }

    // MARK: D110

    func testD110EndToEnd() async throws {
        // Classic D110: ConnectedNew (protocol 1, no status data), 1-byte model id, heartbeat
        // printer-info not supported -> hardware/software version fallback, unknown head width.
        let printer: FakePrinter = FakePrinter(handler: printerHandler(
            connectResult: 2, statusData: [], model: frame(0x48, [0x09]),
            heartbeat: [frame(0x00, [0x01])], pollPages: [1, 3, 3]))
        let session: NiimbotSession = NiimbotSession(link: printer, packetInterval: 0)

        let info: NiimbotPrinterInfo = try await session.connect()
        XCTAssertEqual(info.connectResult, NiimbotConnectResult.connectedNew)
        XCTAssertEqual(info.protocolVersion, 1)
        XCTAssertEqual(info.modelID, 2304)
        XCTAssertNil(info.printheadWidth)
        XCTAssertEqual(info.hardwareVersion, "5.30/13.10")
        XCTAssertEqual(info.softwareVersion, "5.34/13.14")
        XCTAssertEqual(info.suggestedVariant, .d110)

        let report: NiimbotPrintReport = try await session.print(
            pages: [NiimbotPrintPage(image: testImage(), copies: 1), NiimbotPrintPage(image: testImage(), copies: 2)],
            options: fastOptions())
        XCTAssertEqual(report.variant, .d110)
        XCTAssertEqual(report.protocolVersion, 1)
        XCTAssertEqual(report.pagesPrinted, 3)

        let page: [UInt8] = seq([0x20, 0x03, 0x13, 0x15], rowCommands, [0xE3])
        let expected: [UInt8] = seq(
            [0xC1, 0x40, 0x40, 0xDC, 0x40, 0x40],
            [0x21, 0x23, 0x01],
            page, [0xA3],
            page, [0xA3],
            [0xA3, 0xF3])
        XCTAssertEqual(printer.sentCommands, expected)

        let writes: [[UInt8]] = printer.rawWrites
        XCTAssertTrue(writes.contains(hex("55 55 01 01 01 01 aa aa")))
        XCTAssertTrue(writes.contains(hex("55 55 13 04 01 36 00 60 40 aa aa")))
        XCTAssertTrue(writes.contains(hex("55 55 15 02 00 02 15 aa aa")))
        // unknown head width -> "total" pixel counts [0, low, high]
        XCTAssertTrue(writes.contains(hex("55 55 85 12 00 03 00 60 00 ff ff ff ff ff ff ff ff ff ff ff ff ff 0b aa aa")))
    }

    // MARK: Validation

    func testRejectsZeroCopiesBeforeTalkingToPrinter() async throws {
        let printer: FakePrinter = FakePrinter(handler: { (_: NiimbotPacket, _: Int) -> [[UInt8]] in [] })
        let session: NiimbotSession = NiimbotSession(link: printer, packetInterval: 0)
        do {
            _ = try await session.print(pages: [NiimbotPrintPage(image: testImage(), copies: 0)], options: fastOptions())
            XCTFail("expected invalidArgument")
        } catch let error as NiimbotError {
            if case .invalidArgument = error {
            } else {
                XCTFail("unexpected \(error)")
            }
        }
        XCTAssertTrue(printer.sentCommands.isEmpty)
    }

    func testConnectFailsWithoutConnectReply() async throws {
        let printer: FakePrinter = FakePrinter(handler: { (_: NiimbotPacket, _: Int) -> [[UInt8]] in [] })
        let session: NiimbotSession = NiimbotSession(link: printer, packetInterval: 0)
        do {
            _ = try await session.connect()
            XCTFail("expected failure")
        } catch {
            XCTAssertTrue(error is FakeLinkTimeout)
        }
    }

    func testOptionsClampDensity() {
        XCTAssertEqual(NiimbotPrintOptions(density: 9).density, 5)
        XCTAssertEqual(NiimbotPrintOptions(density: 0).density, 1)
        var options: NiimbotPrintOptions = NiimbotPrintOptions()
        XCTAssertEqual(options.density, 3)
        XCTAssertEqual(options.labelType, .withGaps)
        XCTAssertEqual(options.speed, 1)
        options.density = 42
        XCTAssertEqual(options.clampedDensity, 5)
    }
}
