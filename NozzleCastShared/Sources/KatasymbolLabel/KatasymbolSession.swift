import Foundation
import NiimbotLabel

// The print flow and link handling are ported from `families/e11.ts` and `families/t5080-bt.ts`
// (FrameChannel) in khromov/supvan-katasymbol-printer-web-ui (MIT), which follow the Katasymbol and
// SUPRINT Android apps. Not verified on an E11 printer: every frame goes to the debug log.

/// Byte transport to the printer (the CoreBluetooth implementation lives in the app).
public protocol KatasymbolLink: Sendable {
    /// Writes bytes to the printer, cutting them into pieces the link accepts.
    func write(_ bytes: [UInt8]) async throws
    /// The next notification chunk, or throws `KatasymbolLinkTimeout` if none arrives within
    /// `timeout` seconds. A chunk may hold part of a frame or several frames.
    func receive(timeout: TimeInterval) async throws -> [UInt8]
    /// Drops notifications received but not yet read (the apps clear their input before each write).
    func discardPending() async
}

public enum KatasymbolError: Error, Equatable, LocalizedError, Sendable {
    case timeout(command: UInt8)
    case noAcknowledgement
    case malformedReply(command: UInt8)
    case busy
    case notReady
    case notStarted
    case device(String)
    case stopped
    case labelTooShort

    public var errorDescription: String? {
        switch self {
        case .timeout(let command):
            return "The label printer didn't answer (command 0x\(String(format: "%02X", command)))."
        case .noAcknowledgement:
            return "The label printer didn't acknowledge the print data."
        case .malformedReply(let command):
            return "The label printer sent a reply NozzleCast couldn't read (command 0x\(String(format: "%02X", command)))."
        case .busy: return "The label printer is busy."
        case .notReady: return "The label printer stayed busy and never became ready."
        case .notStarted: return "The label printer didn't start printing."
        case .device(let message): return message
        case .stopped: return "Printing was stopped on the printer."
        case .labelTooShort: return "The label is too short to print: its first and last 2 mm aren't printed."
        }
    }
}

public struct KatasymbolPrintOptions: Equatable, Sendable {
    /// 1...7 (clamped).
    public var density: Int
    /// Length of the label along the feed, in millimetres. Decides the margin fields for die-cut tape.
    public var lengthMm: Int
    /// Forces the tape type instead of the one the printer reports. nil: use what it reports, and
    /// continuous tape when it doesn't say.
    public var continuousOverride: Bool?
    public var copies: Int

    public init(density: Int = KatasymbolE11.defaultDensity, lengthMm: Int, continuousOverride: Bool? = nil, copies: Int = 1) {
        self.density = min(max(density, KatasymbolE11.densityRange.lowerBound), KatasymbolE11.densityRange.upperBound)
        self.lengthMm = lengthMm
        self.continuousOverride = continuousOverride
        self.copies = max(copies, 1)
    }
}

/// What a print run learned, for the log and the UI.
public struct KatasymbolPrintReport: Equatable, Sendable {
    public var tape: KatasymbolTape?
    public var continuous: Bool
    public var dotsPerMm: Double
    public var bufferCount: Int
    public var streamBytes: [Int]
    public var finalStatus: KatasymbolStatus?
}

/// Timing, kept in one place so tests can run with none.
public struct KatasymbolTiming: Equatable, Sendable {
    /// Reply wait for a command (the apps use 4 s over BLE).
    public var commandTimeout: TimeInterval = 4
    /// Reply wait for each 512-byte data frame (40 s in the apps).
    public var acknowledgementTimeout: TimeInterval = 40
    public var scale: Double = 1

    public init() {}
    public static let none: KatasymbolTiming = {
        var t = KatasymbolTiming()
        t.scale = 0
        t.commandTimeout = 0.5
        t.acknowledgementTimeout = 0.5
        return t
    }()

    func sleep(_ seconds: TimeInterval) async throws {
        let scaled = seconds * scale
        if scaled > 0 { try await Task.sleep(nanoseconds: UInt64(scaled * 1_000_000_000)) } else { try Task.checkCancellation() }
    }
}

/// Runs one print job over a `KatasymbolLink`. One request in flight at a time.
public final class KatasymbolSession: @unchecked Sendable {
    private let link: KatasymbolLink
    private let log: @Sendable (String) -> Void
    private let timing: KatasymbolTiming
    private var parser = KatasymbolFrameParser()
    private var frames: [[UInt8]] = []
    private var lastStatusHex = ""

    public init(link: KatasymbolLink, timing: KatasymbolTiming = KatasymbolTiming(), log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.link = link
        self.timing = timing
        self.log = log
    }

    // MARK: - Public

    /// Prints `bitmap` (landscape, 8 dots per mm, the label as read) `options.copies` times.
    @discardableResult
    public func print(bitmap: LabelBitmap, options: KatasymbolPrintOptions, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> KatasymbolPrintReport {
        let columns: (bytes: [UInt8], columns: Int)
        do {
            columns = try KatasymbolEncoder.columnBytes(for: bitmap)
        } catch {
            throw KatasymbolError.labelTooShort
        }
        note("print: \(bitmap.width)x\(bitmap.height) px label, \(columns.columns) columns after the blank ends, \(options.copies) cop\(options.copies == 1 ? "y" : "ies"), density \(options.density), length \(options.lengthMm) mm")
        progress(0)

        _ = try await handshake()
        // 1. Like the editors: read the tape, BLT control, print position. None of the replies are checked.
        let tape = try? await readTape()
        if let tape {
            note("tape: id \(tape.labelID), \(tape.dieCut ? "die-cut" : "continuous"), \(tape.widthMm) x \(tape.lengthMm) mm, gap \(tape.gap), uuid \(tape.uuidHex)")
        } else {
            note("tape: not read (no chip, or no usable reply)")
        }
        _ = try? await command(KatasymbolCommand.bluetoothControl)
        _ = try? await command(KatasymbolCommand.setHorizontalShift, 0)
        _ = try? await command(KatasymbolCommand.setVerticalShift, 0)

        // 2. Not while printing; CHECK_DEVICE, then up to 6 s for the printer to be idle.
        var status = try await getStatus()
        if status.printing { throw KatasymbolError.busy }
        _ = try await command(KatasymbolCommand.checkDevice)
        for _ in 0..<60 {
            try await timing.sleep(0.1)
            status = try await getStatus()
            if status.printing { _ = try? await command(KatasymbolCommand.stopPrint) }
            if !status.busy { break }
        }
        if status.busy { throw KatasymbolError.notReady }
        if let message = status.printError(sending: false) { throw KatasymbolError.device(message) }
        let dotsPerMm = katasymbolDotsPerMm(fromReply: try? await command(KatasymbolCommand.readDPI))
        let continuous = options.continuousOverride ?? !(tape?.dieCut ?? false)
        note("dots per mm \(dotsPerMm), tape treated as \(continuous ? "continuous" : "die-cut")")

        // 3. START_PRINT(0), then up to 6 s for the printer to report printing.
        _ = try await command(KatasymbolCommand.startPrint, 0)
        var streamSizes: [Int] = []
        do {
            for _ in 0..<60 {
                try await timing.sleep(0.1)
                status = try await getStatus()
                if status.printing { break }
            }
            if !status.printing { throw KatasymbolError.notStarted }

            // 4. Collated copies. Status before each label, then every buffer once there's room.
            let margins = KatasymbolEncoder.margins(lengthMm: options.lengthMm, columns: columns.columns, continuous: continuous, dotsPerMm: dotsPerMm)
            note("margins left \(margins.left), right \(margins.right) dots")
            var cache: [Bool: KatasymbolLabelBuffers] = [:]
            for n in 0..<options.copies {
                let last = n == options.copies - 1
                _ = try await getStatus()
                let encoded: KatasymbolLabelBuffers
                if let cached = cache[last] {
                    encoded = cached
                } else {
                    encoded = KatasymbolEncoder.encode(columnBytes: columns.bytes, columns: columns.columns, density: options.density, last: last, margins: margins)
                    cache[last] = encoded
                    for (i, stream) in encoded.streams.enumerated() {
                        note("buffer \(i + 1)/\(encoded.streams.count) (last: \(last)): \(encoded.buffers[i].count) bytes -> LZMA \(stream.count) bytes, header \(KatasymbolPacket.hex(Array(encoded.buffers[i][0..<14])))")
                    }
                }
                for stream in encoded.streams {
                    try await waitForBuffer()
                    try await transfer(stream)
                    streamSizes.append(stream.count)
                }
                progress(Double(n + 1) / Double(options.copies) * 0.9)
            }

            // 5. Up to 8 s for the printer to finish, failing on any error.
            for _ in 0..<16 {
                try await timing.sleep(0.5)
                status = try await getStatus()
                if let message = status.printError(sending: false) { throw KatasymbolError.device(message) }
                if !status.printing { break }
            }
            progress(1)
            note("done: pages printed \(status.pagesPrinted)")
            return KatasymbolPrintReport(tape: tape, continuous: continuous, dotsPerMm: dotsPerMm, bufferCount: streamSizes.count, streamBytes: streamSizes, finalStatus: status)
        } catch {
            note("print failed: \(error.localizedDescription); stopping the printer")
            // An unstructured task, so the stop still runs when this one was cancelled.
            await Task { await self.stop() }.value
            throw error
        }
    }

    /// Asks the printer to stop, then waits for it to go idle (`G15Print.stopPrint`). Best effort.
    public func stop() async {
        do {
            var status = try await getStatus()
            guard status.printing else { return }
            _ = try await command(KatasymbolCommand.stopPrint)
            var i = 0
            while i < 50 && (status.printing || status.busy) {
                try await timing.sleep(0.02)
                status = try await getStatus()
                i += 1
            }
        } catch {
            note("stop: \(error.localizedDescription)")
        }
    }

    // MARK: - Requests

    /// Polls status until the link carries replies: the first command after connecting may be lost.
    func handshake(attempts: Int = 6) async throws -> KatasymbolStatus {
        var lastError: Error = KatasymbolError.timeout(command: KatasymbolCommand.inquiryStatus)
        for _ in 0..<attempts {
            do {
                let reply = try await command(KatasymbolCommand.inquiryStatus, timeout: 1.5, retry: false)
                guard KatasymbolStatus.isComplete(reply) else { throw KatasymbolError.malformedReply(command: KatasymbolCommand.inquiryStatus) }
                return noteStatus(KatasymbolStatus.parse(reply))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                try await timing.sleep(0.3)
            }
        }
        throw lastError
    }

    func getStatus() async throws -> KatasymbolStatus {
        let reply = try await command(KatasymbolCommand.inquiryStatus, retry: true)
        guard KatasymbolStatus.isComplete(reply) else { throw KatasymbolError.malformedReply(command: KatasymbolCommand.inquiryStatus) }
        return noteStatus(KatasymbolStatus.parse(reply))
    }

    private func noteStatus(_ status: KatasymbolStatus) -> KatasymbolStatus {
        // Status is polled every 20 ms while sending; log only when something changed.
        let key = status.statusBytesHex + " pages \(status.pagesPrinted)"
        if key != lastStatusHex {
            lastStatusHex = key
            var line = "status: \(status.statusBytesHex) printing=\(status.printing) busy=\(status.busy) bufferFull=\(status.bufferFull) pages=\(status.pagesPrinted)"
            if let volts = status.batteryVolts { line += " battery=\(volts) V" }
            if !status.errors.isEmpty { line += " errors=\(status.errors)" }
            if !status.warnings.isEmpty { line += " warnings=\(status.warnings)" }
            note(line)
        }
        return status
    }

    /// Loaded tape (`getE11Material`); the app then has the printer read the tape again, unchecked.
    func readTape() async throws -> KatasymbolTape? {
        let reply = try await command(KatasymbolCommand.returnMaterial)
        _ = try? await command(KatasymbolCommand.startReadMaterial, 0, 0, timeout: 1)
        return KatasymbolTape.parse(reply)
    }

    private func waitForBuffer() async throws {
        while true {
            try await timing.sleep(0.02)
            let status = try await getStatus()
            if let message = status.printError(sending: true) {
                throw message.hasPrefix("Printing was stopped") ? KatasymbolError.stopped : KatasymbolError.device(message)
            }
            if !status.bufferFull { return }
        }
    }

    /// One stream (`G15Print.transfer`): announce it, each frame as four 128-byte writes 50 ms apart,
    /// then `BUF_FULL(0)`.
    private func transfer(_ stream: [UInt8]) async throws {
        let dataFrames = KatasymbolPacket.dataFrames(for: stream)
        _ = try await command(KatasymbolCommand.nextFrameBulk, 512, dataFrames.count)
        for (index, frame) in dataFrames.enumerated() {
            try Task.checkCancellation()
            await clearInput()
            var offset = 0
            while offset < frame.count {
                if offset > 0 { try await timing.sleep(0.05) }
                try await link.write(Array(frame[offset..<min(offset + 128, frame.count)]))
                try await timing.sleep(0.01)
                offset += 128
            }
            // The printer answers every data frame; any input counts as the answer.
            do {
                let chunk = try await link.receive(timeout: timing.acknowledgementTimeout)
                note("data frame \(index + 1)/\(dataFrames.count): ack \(KatasymbolPacket.hex(chunk, limit: 20))")
            } catch is KatasymbolLinkTimeout {
                note("data frame \(index + 1)/\(dataFrames.count): no acknowledgement")
                throw KatasymbolError.noAcknowledgement
            }
        }
        try await timing.sleep(0.02)
        _ = try await command(KatasymbolCommand.bufferFull, 0)
    }

    // MARK: - Frames

    @discardableResult
    func command(_ command: UInt8, _ a: Int = 0, _ b: Int = 0, timeout: TimeInterval? = nil, retry: Bool = false) async throws -> [UInt8] {
        let wait = timeout ?? timing.commandTimeout
        for attempt in 0..<(retry ? 2 : 1) {
            await clearInput()
            let frame = KatasymbolPacket.command(command, a, b)
            note("-> \(KatasymbolPacket.hex(frame))" + (attempt > 0 ? " (retry)" : ""), quiet: command == KatasymbolCommand.inquiryStatus)
            try await link.write(frame)
            try await timing.sleep(0.01)
            if let reply = try await nextFrame(matching: command, timeout: wait) {
                note("<- \(KatasymbolPacket.hex(reply))", quiet: command == KatasymbolCommand.inquiryStatus)
                return reply
            }
            note("no reply to 0x\(String(format: "%02X", command)) within \(wait) s")
        }
        throw KatasymbolError.timeout(command: command)
    }

    private func nextFrame(matching command: UInt8, timeout: TimeInterval) async throws -> [UInt8]? {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            while !frames.isEmpty {
                let f = frames.removeFirst()
                if f.count > 7 && f[7] == command { return f }
                note("dropped unrelated frame: \(KatasymbolPacket.hex(f, limit: 16))")
            }
            let left = deadline.timeIntervalSinceNow
            if left <= 0 { return nil }
            do {
                let chunk = try await link.receive(timeout: left)
                frames.append(contentsOf: parser.push(chunk))
            } catch is KatasymbolLinkTimeout {
                return nil
            }
        }
    }

    private func clearInput() async {
        frames.removeAll()
        parser.reset()
        await link.discardPending()
    }

    /// Debug log line. `quiet` lines (status polls) are left out of the log.
    private func note(_ text: String, quiet: Bool = false) {
        if !quiet { log(text) }
    }
}
