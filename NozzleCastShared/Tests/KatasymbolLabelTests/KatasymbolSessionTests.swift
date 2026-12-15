import XCTest
import NiimbotLabel
@testable import KatasymbolLabel

final class KatasymbolSessionTests: XCTestCase {
    private func bitmap(_ w: Int, _ h: Int) -> LabelBitmap {
        var b = LabelBitmap(width: w, height: h)
        for y in 0..<h {
            for x in 0..<w where ((x * 7 + y * 3) % 11 < 4 || x == 20 || y == 5) { b[x, y] = true }
        }
        return b
    }

    private final class Log: @unchecked Sendable {
        var lines: [String] = []
    }

    private func makeSession(_ printer: FakePrinter, log: Log = Log()) -> KatasymbolSession {
        KatasymbolSession(link: printer, timing: .none, log: { log.lines.append($0) })
    }

    private func expectedBuffers(_ bitmap: LabelBitmap, density: Int = 4, last: Bool = true, lengthMm: Int, continuous: Bool, dotsPerMm: Double = 8) throws -> KatasymbolLabelBuffers {
        let raster = try KatasymbolEncoder.columnBytes(for: bitmap)
        let margins = KatasymbolEncoder.margins(lengthMm: lengthMm, columns: raster.columns, continuous: continuous, dotsPerMm: dotsPerMm)
        return KatasymbolEncoder.encode(columnBytes: raster.bytes, columns: raster.columns, density: density, last: last, margins: margins, compress: { $0 })
    }

    // MARK: - A job

    func testOneLabelIsSentAsTheEncoderBuildsItAndTheJobEnds() async throws {
        let printer = FakePrinter()
        printer.material = tapePayload(labelID: 25004, type: 0, width: 12, length: 0, gap: 0)
        let log = Log()
        let image = bitmap(176, 96)
        let progress = ProgressBox()
        let report = try await makeSession(printer, log: log).print(
            bitmap: image,
            options: KatasymbolPrintOptions(density: 5, lengthMm: 22),
            progress: { progress.values.append($0) }
        )

        XCTAssertNil(printer.decodeFailure)
        let expected = try expectedBuffers(image, density: 5, lengthMm: 22, continuous: true)
        XCTAssertEqual(printer.buffers, expected.buffers)
        XCTAssertFalse(printer.printing)
        XCTAssertEqual(report.bufferCount, 1)
        XCTAssertEqual(report.tape?.labelID, 25004)
        XCTAssertTrue(report.continuous)
        XCTAssertEqual(progress.values.last, 1)
        XCTAssertEqual(progress.values, progress.values.sorted())
        // Data goes out in pieces of at most 128 bytes.
        XCTAssertLessThanOrEqual(printer.writeSizes.max() ?? 0, 128)
        XCTAssertTrue(log.lines.contains { $0.hasPrefix("tape: id 25004, continuous, 12 x 0 mm") }, "\(log.lines)")
        XCTAssertTrue(log.lines.contains { $0.contains("-> LZMA") })
    }

    func testCommandOrderFollowsTheApps() async throws {
        let printer = FakePrinter()
        _ = try await makeSession(printer).print(bitmap: bitmap(176, 96), options: KatasymbolPrintOptions(lengthMm: 22))
        let commands = printer.commands.filter { $0 != 0x11 }
        XCTAssertEqual(commands, [
            0x30, 0x18,                 // read tape, read it again
            0x37, 0x38, 0x39,           // BLT control, print position
            0x12,                       // check device
            0x22,                       // dot pitch
            0x13,                       // start
            0x5C, 0x10,                 // announce, commit: one buffer
        ])
        XCTAssertTrue(printer.events.contains("cmd 5c 512 \(KatasymbolPacket.dataFrames(for: printer.streams[0]).count)"))
        XCTAssertTrue(printer.events.contains("cmd 10 0 0"))
    }

    func testSeveralLabelsAreCollatedAndOnlyTheLastEndsTheJob() async throws {
        let printer = FakePrinter()
        let image = bitmap(1000, 96)
        let report = try await makeSession(printer).print(bitmap: image, options: KatasymbolPrintOptions(lengthMm: 125, copies: 2))
        XCTAssertNil(printer.decodeFailure)
        let first = try expectedBuffers(image, last: false, lengthMm: 125, continuous: true)
        let last = try expectedBuffers(image, last: true, lengthMm: 125, continuous: true)
        XCTAssertEqual(printer.buffers, first.buffers + last.buffers)
        XCTAssertEqual(report.bufferCount, 6)
        // Page flags per buffer: start, middle, end; then the same with the job end on the final one.
        XCTAssertEqual(printer.buffers.map { $0[2] }, [0x02, 0x00, 0x04, 0x02, 0x00, 0x0C])
        XCTAssertFalse(printer.printing)
    }

    func testDieCutTapeUsesTheLabelLengthForTheMarginsAndTheReportedDotPitch() async throws {
        let printer = FakePrinter()
        printer.material = tapePayload(labelID: 25001, type: 1, width: 12, length: 30, gap: 3)
        printer.dpi = 790
        let image = bitmap(240, 88)
        let report = try await makeSession(printer).print(bitmap: image, options: KatasymbolPrintOptions(lengthMm: 30))
        XCTAssertFalse(report.continuous)
        XCTAssertEqual(report.dotsPerMm, 7.9)
        let expected = try expectedBuffers(image, lengthMm: 30, continuous: false, dotsPerMm: 7.9)
        XCTAssertEqual(printer.buffers, expected.buffers)
        // 30 mm at 7.9 dots/mm over 208 columns leaves 29 dots: 14 on the left, 15 on the right.
        XCTAssertEqual(Array(printer.buffers[0][8..<12]), [14, 0, 15, 0])
    }

    func testTheTapeTypeCanBeForced() async throws {
        let printer = FakePrinter()
        printer.material = tapePayload(labelID: 25001, type: 1, width: 12, length: 30, gap: 3)
        let report = try await makeSession(printer).print(bitmap: bitmap(240, 88), options: KatasymbolPrintOptions(lengthMm: 30, continuousOverride: true))
        XCTAssertTrue(report.continuous)
        XCTAssertEqual(Array(printer.buffers[0][8..<12]), [16, 0, 16, 0])
    }

    func testATapeWithoutAChipIsNotAnError() async throws {
        let printer = FakePrinter()
        printer.material = [UInt8](repeating: 0, count: 40)
        let report = try await makeSession(printer).print(bitmap: bitmap(176, 96), options: KatasymbolPrintOptions(lengthMm: 22))
        XCTAssertNil(report.tape)
    }

    // MARK: - Failures

    func testAnOpenCoverStopsTheJobBeforeAnyDataIsSent() async {
        let printer = FakePrinter()
        printer.extra[2] = 0x08
        await assertFails(printer, .device("Cover is open"))
        XCTAssertTrue(printer.buffers.isEmpty)
        XCTAssertFalse(printer.commands.contains(0x13))
    }

    func testMissingTapeLabelsUsedUpAndLowBatteryAreReported() async {
        for (index, bit, message) in [(3, UInt8(0x01), "No label tape installed"), (0, 0x02, "No label tape installed"), (0, 0x04, "Labels used up"), (0, 0x40, "Low battery, please charge")] {
            let printer = FakePrinter()
            printer.extra[index] = bit
            await assertFails(printer, .device(message))
        }
    }

    func testAPrinterThatIsAlreadyPrintingIsBusy() async {
        let printer = FakePrinter()
        printer.printing = true
        await assertFails(printer, .busy)
    }

    func testAPrinterThatNeverGoesIdleTimesOut() async {
        let printer = FakePrinter()
        printer.busy = true
        await assertFails(printer, .notReady)
    }

    func testASilentPrinterIsATimeoutOnTheFirstStatusRequest() async {
        let printer = FakePrinter()
        printer.silent = [0x11]
        await assertFails(printer, .timeout(command: 0x11))
        XCTAssertFalse(printer.commands.contains(0x13))
    }

    func testMissingAcknowledgementsFailAndStopThePrinter() async {
        let printer = FakePrinter()
        printer.ackData = false
        await assertFails(printer, .noAcknowledgement)
        XCTAssertTrue(printer.commands.contains(0x14), "STOP_PRINT should follow a failed job")
        XCTAssertFalse(printer.printing)
    }

    func testAPrinterThatDropsOutOfPrintingMidJobIsReportedAsStopped() async {
        let printer = FakePrinter()
        printer.onCommand = { command, _, _ in
            if command == 0x5C { printer.printing = false }
        }
        // The first buffer's wait already happened; the second label's check sees the stop.
        let session = makeSession(printer)
        do {
            _ = try await session.print(bitmap: bitmap(1000, 96), options: KatasymbolPrintOptions(lengthMm: 125))
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? KatasymbolError, .stopped)
        }
    }

    func testCancellingStopsThePrinter() async {
        let printer = FakePrinter()
        let box = TaskBox()
        printer.onCommand = { command, _, _ in
            if command == 0x5C { box.task?.cancel() }
        }
        let session = makeSession(printer)
        let image = bitmap(1000, 96)
        let task = Task { try await session.print(bitmap: image, options: KatasymbolPrintOptions(lengthMm: 125)) }
        box.task = task
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertTrue(printer.commands.contains(0x14))
    }

    func testALabelShorterThanItsBlankEndsIsRefusedBeforeTalkingToThePrinter() async {
        let printer = FakePrinter()
        do {
            _ = try await makeSession(printer).print(bitmap: bitmap(30, 88), options: KatasymbolPrintOptions(lengthMm: 4))
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? KatasymbolError, .labelTooShort)
        }
        XCTAssertTrue(printer.commands.isEmpty)
    }

    func testStatusPollsStayOutOfTheLogButChangesAreLogged() async throws {
        let printer = FakePrinter()
        let log = Log()
        _ = try await makeSession(printer, log: log).print(bitmap: bitmap(176, 96), options: KatasymbolPrintOptions(lengthMm: 22))
        XCTAssertFalse(log.lines.contains { $0.hasPrefix("-> 7e 5a 0c 00 10 01 aa 11") })
        XCTAssertTrue(log.lines.contains { $0.hasPrefix("status:") })
        XCTAssertTrue(log.lines.contains { $0.hasPrefix("-> 7e 5a 0c 00 10 01 aa 13") })
    }

    // MARK: - Helpers

    private final class ProgressBox: @unchecked Sendable {
        var values: [Double] = []
    }

    private final class TaskBox: @unchecked Sendable {
        var task: Task<KatasymbolPrintReport, Error>?
    }

    private func assertFails(_ printer: FakePrinter, _ expected: KatasymbolError, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await makeSession(printer).print(bitmap: bitmap(176, 96), options: KatasymbolPrintOptions(lengthMm: 22))
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? KatasymbolError, expected, file: file, line: line)
        }
    }
}

final class KatasymbolStatusTests: XCTestCase {
    private func frame(_ bytes: [UInt8], millivolts: Int = 4000) -> [UInt8] {
        var f = [UInt8](repeating: 0, count: 26)
        for (i, b) in bytes.enumerated() { f[14 + i] = b }
        f[24] = UInt8(truncatingIfNeeded: millivolts)
        f[25] = UInt8(truncatingIfNeeded: millivolts >> 8)
        return f
    }

    func testFlagsAreReadFromTheStatusBytes() {
        let s = KatasymbolStatus.parse(frame([0x01, 0x04, 0x50, 0, 7, 1]))
        XCTAssertTrue(s.bufferFull)
        XCTAssertTrue(s.busy)
        XCTAssertTrue(s.printing)
        XCTAssertTrue(s.charging)
        XCTAssertFalse(s.coverOpen)
        XCTAssertEqual(s.pagesPrinted, 263)
        XCTAssertTrue(s.errors.isEmpty)
    }

    func testErrorsFollowTheAppsOrder() {
        XCTAssertEqual(KatasymbolStatus.parse(frame([0, 0, 0x08, 0])).errors, ["Cover is open"])
        XCTAssertEqual(KatasymbolStatus.parse(frame([0, 0, 0, 0x01])).errors, ["No label tape installed"])
        XCTAssertEqual(KatasymbolStatus.parse(frame([0x02, 0, 0, 0])).errors, ["No label tape installed"])
        XCTAssertEqual(KatasymbolStatus.parse(frame([0x04, 0, 0, 0])).errors, ["Labels used up"])
        XCTAssertEqual(KatasymbolStatus.parse(frame([0x40, 0, 0, 0])).errors, ["Low battery, please charge"])
        // The cover comes first when several apply.
        XCTAssertEqual(KatasymbolStatus.parse(frame([0x04, 0, 0x08, 0])).errors, ["Cover is open"])
    }

    func testAnUnrecognisedTapeIsOnlyAWarning() {
        let s = KatasymbolStatus.parse(frame([0x08, 0, 0, 0]))
        XCTAssertTrue(s.errors.isEmpty)
        XCTAssertEqual(s.warnings, ["Label not recognized"])
    }

    func testBatteryIsReadInVoltsAndLowBatteryWarns() {
        XCTAssertEqual(KatasymbolStatus.parse(frame([0, 0, 0, 0], millivolts: 4000)).batteryVolts, 4.0)
        XCTAssertTrue(KatasymbolStatus.parse(frame([0, 0, 0, 0], millivolts: 3750)).warnings.contains("Low battery, please charge"))
        XCTAssertFalse(KatasymbolStatus.parse(frame([0, 0, 0, 0], millivolts: 3900)).warnings.contains("Low battery, please charge"))
    }

    func testWhileSendingTheJobMustStillBeRunning() {
        let idle = KatasymbolStatus.parse(frame([0, 0, 0, 0]))
        XCTAssertEqual(idle.printError(sending: true), "Printing was stopped on the device")
        XCTAssertNil(idle.printError(sending: false))
        XCTAssertNil(KatasymbolStatus.parse(frame([0, 0x04, 0, 0])).printError(sending: true))
        XCTAssertNil(KatasymbolStatus.parse(frame([0, 0, 0x40, 0])).printError(sending: true))
    }

    func testTapeIsReadFromTheMaterialReply() {
        let payload = tapePayload(labelID: 25004, type: 129, width: 20, length: 40, gap: 12)
        let f = [UInt8](repeating: 0, count: 10) + payload
        let tape = KatasymbolTape.parse(f)
        XCTAssertEqual(tape?.labelID, 25004)
        XCTAssertEqual(tape?.dieCut, true)
        XCTAssertEqual(tape?.widthMm, 15, "width is capped at 15 mm")
        XCTAssertEqual(tape?.lengthMm, 40)
        XCTAssertEqual(tape?.gap, 3, "a gap over 8 reads as 3")
    }

    func testTheCustomTapeCodeIsKeptEvenWithoutAChip() {
        var payload = [UInt8](repeating: 0, count: 40)
        payload[27] = UInt8(21930 & 0xFF)
        payload[28] = UInt8(21930 >> 8)
        XCTAssertEqual(KatasymbolTape.parse([UInt8](repeating: 0, count: 10) + payload)?.labelID, 21930)
    }

    func testDotPitchIsOnlyTrustedBetween7And8() {
        func reply(_ v: Int) -> [UInt8] {
            var f = [UInt8](repeating: 0, count: 26)
            f[22] = UInt8(truncatingIfNeeded: v)
            f[23] = UInt8(truncatingIfNeeded: v >> 8)
            return f
        }
        XCTAssertEqual(katasymbolDotsPerMm(fromReply: reply(790)), 7.9)
        XCTAssertEqual(katasymbolDotsPerMm(fromReply: reply(800)), 8)
        XCTAssertEqual(katasymbolDotsPerMm(fromReply: reply(0)), 8)
        XCTAssertEqual(katasymbolDotsPerMm(fromReply: reply(1200)), 8)
        XCTAssertEqual(katasymbolDotsPerMm(fromReply: nil), 8)
    }
}
