import Foundation

// Print flows ported from niimbluelib by MultiMote (MIT License), https://github.com/MultiMote/niimbluelib
// src/print_tasks/{AbstractPrintTask,B1PrintTask,D110MV4PrintTask,D110PrintTask}.ts,
// src/packets/protocol.ts (connectNegotiate, waitUntilPrintFinishedByStatusPoll, getPrintStatus,
// printEnd) and src/client/abstract_client.ts (fetchPrinterInfo, sendPacketWaitResponse,
// waitForPacket).

/// Byte transport to the printer (the CoreBluetooth implementation lives in the app).
public protocol NiimbotLink: Sendable {
    /// Writes one frame (write-without-response on the NIIMBOT characteristic).
    func write(_ bytes: [UInt8]) async throws
    /// Returns the next raw notification chunk, or throws `NiimbotLinkTimeout` if none arrives within
    /// `timeout` seconds (any other error, such as a lost connection, is passed through as is).
    /// The chunk may hold a partial frame or several frames.
    func receive(timeout: TimeInterval) async throws -> [UInt8]
}

public struct NiimbotPrintOptions: Equatable, Sendable {
    /// 1...5 (clamped). D110_M default is 3.
    public var density: Int
    public var labelType: NiimbotLabelType
    /// PrintStart 9b speed byte, D110M V4 task only (reference default 1).
    public var speed: UInt8
    /// Forces a print task instead of `NiimbotPrinterInfo.suggestedVariant`.
    public var variantOverride: NiimbotPrintVariant?
    /// Print-head width used for the pixel-count section of row packets. Defaults to the width
    /// reported by the heartbeat printer-info reply (0 -> "total" counting, as the reference does
    /// when the width is unknown).
    public var printheadPixelsOverride: Int?
    /// Status poll period (reference 300 ms).
    public var statusPollInterval: TimeInterval
    /// Per-packet timeout while polling print status (reference 5 s).
    public var statusTimeout: TimeInterval
    /// Per-packet timeout while sending a page (reference 10 s).
    public var pageTimeout: TimeInterval
    /// Upper bound for one status-poll wait. The reference polls forever; nil restores that.
    public var statusPollLimit: TimeInterval?

    public init(
        density: Int = 3,
        labelType: NiimbotLabelType = .withGaps,
        speed: UInt8 = 1,
        variantOverride: NiimbotPrintVariant? = nil,
        printheadPixelsOverride: Int? = nil,
        statusPollInterval: TimeInterval = 0.3,
        statusTimeout: TimeInterval = 5.0,
        pageTimeout: TimeInterval = 10.0,
        statusPollLimit: TimeInterval? = 120.0
    ) {
        self.density = min(max(density, 1), 5)
        self.labelType = labelType
        self.speed = speed
        self.variantOverride = variantOverride
        self.printheadPixelsOverride = printheadPixelsOverride
        self.statusPollInterval = statusPollInterval
        self.statusTimeout = statusTimeout
        self.pageTimeout = pageTimeout
        self.statusPollLimit = statusPollLimit
    }

    /// `density` clamped to 1...5 (also applied if the property is changed after init).
    public var clampedDensity: Int {
        return min(max(density, 1), 5)
    }
}

/// One encoded page and how many copies of it to print.
public struct NiimbotPrintPage: Equatable, Sendable {
    public var image: NiimbotEncodedImage
    /// Must be >= 1; `print` throws `invalidArgument` otherwise.
    public var copies: Int

    public init(image: NiimbotEncodedImage, copies: Int = 1) {
        self.image = image
        self.copies = copies
    }
}

/// What `connect()` learned. Optional fields are nil when the printer did not answer that query.
public struct NiimbotPrinterInfo: Equatable, Sendable {
    public var connectResult: NiimbotConnectResult
    /// 1 for ConnectedNew, from PrinterStatusData for ConnectedV3, else 0.
    public var protocolVersion: Int
    public var supportColor: Bool
    public var modelID: Int?
    public var printheadWidth: Int?
    public var hardwareVersion: String?
    public var softwareVersion: String?
    public var batteryPercent: Int?

    public init(
        connectResult: NiimbotConnectResult,
        protocolVersion: Int,
        supportColor: Bool = false,
        modelID: Int? = nil,
        printheadWidth: Int? = nil,
        hardwareVersion: String? = nil,
        softwareVersion: String? = nil,
        batteryPercent: Int? = nil
    ) {
        self.connectResult = connectResult
        self.protocolVersion = protocolVersion
        self.supportColor = supportColor
        self.modelID = modelID
        self.printheadWidth = printheadWidth
        self.hardwareVersion = hardwareVersion
        self.softwareVersion = softwareVersion
        self.batteryPercent = batteryPercent
    }

    /// The variant the reference would pick for this printer.
    public var suggestedVariant: NiimbotPrintVariant {
        return NiimbotPrintVariant.select(modelID: modelID, protocolVersion: protocolVersion)
    }
}

public struct NiimbotPrintReport: Equatable, Sendable {
    public var variant: NiimbotPrintVariant
    /// True when `NiimbotPrintOptions.variantOverride` chose the variant.
    public var variantOverridden: Bool
    public var protocolVersion: Int
    public var modelID: Int?
    public var pagesPrinted: Int
    /// The printer answered PrintEnd with 1. False if it refused or did not answer.
    public var printEndAcknowledged: Bool

    public init(
        variant: NiimbotPrintVariant,
        variantOverridden: Bool,
        protocolVersion: Int,
        modelID: Int?,
        pagesPrinted: Int,
        printEndAcknowledged: Bool
    ) {
        self.variant = variant
        self.variantOverridden = variantOverridden
        self.protocolVersion = protocolVersion
        self.modelID = modelID
        self.pagesPrinted = pagesPrinted
        self.printEndAcknowledged = printEndAcknowledged
    }
}

/// Strictly sequential NIIMBOT session: one outstanding request at a time. Concurrent calls throw
/// `NiimbotError.busy`.
///
/// `trace` receives one line per frame (`"tx 55 55 ..."`, `"rx 55 55 ..."`) plus short notes
/// (skipped packets, garbage bytes, chosen variant) for on-device debugging.
public actor NiimbotSession {
    private let link: any NiimbotLink
    private let trace: (@Sendable (String) -> Void)?
    /// Delay before every write (reference Bluetooth client: 10 ms).
    private let packetInterval: TimeInterval
    /// Default per-request timeout (reference: 1 s).
    private let requestTimeout: TimeInterval

    private var assembler: NiimbotPacketAssembler = NiimbotPacketAssembler()
    private var queue: [NiimbotPacket] = []
    private var busy: Bool = false

    /// Result of the last successful `connect()`.
    public private(set) var printerInfo: NiimbotPrinterInfo?
    /// Variant used by the most recent `print` call.
    public private(set) var lastVariant: NiimbotPrintVariant?

    // Progress bookkeeping for the running print.
    private var progressHandler: (@Sendable (Double) -> Void)?
    private var transferTotal: Int = 0
    private var transferSent: Int = 0
    private var pagesTotal: Int = 0
    private var pagesDone: Int = 0
    private var lastProgress: Double = -1.0

    public init(
        link: any NiimbotLink,
        trace: (@Sendable (String) -> Void)? = nil,
        packetInterval: TimeInterval = 0.01,
        requestTimeout: TimeInterval = 1.0
    ) {
        self.link = link
        self.trace = trace
        self.packetInterval = packetInterval
        self.requestTimeout = requestTimeout
    }

    // MARK: - Connect

    /// Connect, then (for ConnectedV3) PrinterStatusData for the protocol version, then model id,
    /// battery level and heartbeat printer-info (falling back to the hardware/software version
    /// queries). Only the Connect exchange itself must succeed.
    public func connect() async throws -> NiimbotPrinterInfo {
        try beginExclusive()
        defer { busy = false }
        return try await performConnect()
    }

    private func performConnect() async throws -> NiimbotPrinterInfo {
        assembler = NiimbotPacketAssembler()
        queue.removeAll()

        let connectReply: NiimbotPacket = try await request(NiimbotPacketBuilder.connect(), timeout: requestTimeout)
        let result: NiimbotConnectResult = try NiimbotParse.connectResult(connectReply)
        var info: NiimbotPrinterInfo = NiimbotPrinterInfo(connectResult: result, protocolVersion: 0)

        if result == NiimbotConnectResult.connectedNew {
            info.protocolVersion = 1
        } else if result == NiimbotConnectResult.connectedV3 {
            do {
                let reply: NiimbotPacket = try await request(NiimbotPacketBuilder.printerStatusData(), timeout: requestTimeout)
                let status: NiimbotPrinterStatusData = NiimbotPrinterStatusData.parse(reply)
                info.protocolVersion = status.protocolVersion
                info.supportColor = status.supportColor
            } catch {
                try rethrowIfCancelled(error)
                note("printer status data failed: \(error)")
            }
        }

        do {
            let reply: NiimbotPacket = try await request(NiimbotPacketBuilder.printerInfo(.printerModelId), timeout: requestTimeout)
            info.modelID = try NiimbotParse.modelID(reply)
        } catch {
            try rethrowIfCancelled(error)
            note("model id failed: \(error)")
        }

        do {
            let reply: NiimbotPacket = try await request(NiimbotPacketBuilder.printerInfo(.batteryChargeLevel), timeout: requestTimeout)
            info.batteryPercent = try NiimbotParse.batteryLevel(reply)
        } catch {
            try rethrowIfCancelled(error)
            note("battery level failed: \(error)")
        }

        do {
            let reply: NiimbotPacket = try await request(NiimbotPacketBuilder.heartbeat(.printerInfo), timeout: requestTimeout)
            let hb: NiimbotHeartbeatPrinterInfo = try NiimbotHeartbeatPrinterInfo.parse(reply)
            info.printheadWidth = hb.printheadWidth
            info.hardwareVersion = hb.hardwareVersion
            info.softwareVersion = hb.softwareVersion
        } catch {
            try rethrowIfCancelled(error)
            note("heartbeat printer info failed: \(error)")
            do {
                let reply: NiimbotPacket = try await request(NiimbotPacketBuilder.printerInfo(.hardwareVersion), timeout: requestTimeout)
                info.hardwareVersion = try NiimbotParse.printerVersion(reply)
            } catch {
                try rethrowIfCancelled(error)
                note("hardware version failed: \(error)")
            }
            do {
                let reply: NiimbotPacket = try await request(NiimbotPacketBuilder.printerInfo(.softwareVersion), timeout: requestTimeout)
                info.softwareVersion = try NiimbotParse.printerVersion(reply)
            } catch {
                try rethrowIfCancelled(error)
                note("software version failed: \(error)")
            }
        }

        printerInfo = info
        let modelText: String = info.modelID.map { (id: Int) -> String in String(id) } ?? "nil"
        let headText: String = info.printheadWidth.map { (width: Int) -> String in String(width) } ?? "nil"
        var summary: String = "connected: result=\(info.connectResult) protocolVersion=\(info.protocolVersion)"
        summary += " modelID=\(modelText) printhead=\(headText) suggestedVariant=\(info.suggestedVariant.rawValue)"
        note(summary)
        return info
    }

    // MARK: - Print

    /// Prints `pages` with the reference flow of the selected variant (connecting first if needed).
    /// PrintEnd (and, for D110M V4, the trailing one-way heartbeat) is attempted on failure and
    /// cancellation too, like the reference's `finally`.
    public func print(
        pages: [NiimbotPrintPage],
        options: NiimbotPrintOptions = NiimbotPrintOptions(),
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> NiimbotPrintReport {
        try beginExclusive()
        defer {
            busy = false
            progressHandler = nil
        }

        if pages.isEmpty {
            throw NiimbotError.invalidArgument("no pages to print")
        }
        var totalPages: Int = 0
        for page in pages {
            if page.copies < 1 {
                throw NiimbotError.invalidArgument("copies must be >= 1 (got \(page.copies))")
            }
            totalPages += page.copies
        }
        if totalPages > 0xFFFF {
            throw NiimbotError.invalidArgument("too many pages (\(totalPages))")
        }

        let info: NiimbotPrinterInfo
        if let existing = printerInfo {
            info = existing
        } else {
            info = try await performConnect()
        }

        // Packets left over from earlier exchanges (late replies, a trailing heartbeat answer) must
        // not be mistaken for this job's replies or errors; the reference never matches them either.
        if !queue.isEmpty {
            note("discarding \(queue.count) stale packet(s)")
            queue.removeAll()
        }

        let variant: NiimbotPrintVariant = options.variantOverride ?? info.suggestedVariant
        lastVariant = variant
        let printheadPixels: Int = options.printheadPixelsOverride ?? info.printheadWidth ?? 0

        // Build every page's packets before touching the printer, so encoding errors abort cleanly.
        var pagePackets: [[NiimbotPacket]] = []
        for page in pages {
            pagePackets.append(try buildPagePackets(variant: variant, page: page, printheadPixels: printheadPixels))
        }

        progressHandler = progress
        transferTotal = pagePackets.reduce(0) { (sum: Int, list: [NiimbotPacket]) -> Int in sum + list.count }
        transferSent = 0
        pagesTotal = totalPages
        pagesDone = 0
        lastProgress = -1.0
        emitProgress()

        let overrideText: String = options.variantOverride != nil ? " (override)" : ""
        let modelText: String = info.modelID.map { (id: Int) -> String in String(id) } ?? "nil"
        var summary: String = "print: variant=\(variant.rawValue)\(overrideText)"
        summary += " protocolVersion=\(info.protocolVersion) modelID=\(modelText)"
        summary += " totalPages=\(totalPages) printheadPixels=\(printheadPixels) density=\(options.clampedDensity)"
        note(summary)

        var failure: Error? = nil
        do {
            switch variant {
            case .b1:
                try await runB1(pages: pages, pagePackets: pagePackets, totalPages: totalPages, options: options)
            case .d110mV4:
                try await runD110MV4(pages: pages, pagePackets: pagePackets, totalPages: totalPages, options: options)
            case .d110:
                try await runD110(pages: pages, pagePackets: pagePackets, options: options)
            }
        } catch {
            failure = error
            note("print failed: \(error)")
        }

        let acknowledged: Bool = await finishPrint(variant: variant)

        if let failure = failure {
            throw failure
        }

        pagesDone = totalPages
        transferSent = transferTotal
        emitProgress()

        return NiimbotPrintReport(
            variant: variant,
            variantOverridden: options.variantOverride != nil,
            protocolVersion: info.protocolVersion,
            modelID: info.modelID,
            pagesPrinted: totalPages,
            printEndAcknowledged: acknowledged)
    }

    /// Page packets in send order, excluding the V4 one-way PrintStatus that precedes them.
    private func buildPagePackets(
        variant: NiimbotPrintVariant,
        page: NiimbotPrintPage,
        printheadPixels: Int
    ) throws -> [NiimbotPacket] {
        let image: NiimbotEncodedImage = page.image
        var packets: [NiimbotPacket] = []
        switch variant {
        case .b1:
            packets.append(NiimbotPacketBuilder.pageStart())
            packets.append(try NiimbotPacketBuilder.setPageSize6b(rows: image.rows, cols: image.cols, copies: page.copies))
        case .d110mV4:
            packets.append(try NiimbotPacketBuilder.setPageSize13b(rows: image.rows, cols: image.cols, copies: page.copies))
        case .d110:
            packets.append(NiimbotPacketBuilder.printClear())
            packets.append(NiimbotPacketBuilder.pageStart())
            packets.append(try NiimbotPacketBuilder.setPageSize4b(rows: image.rows, cols: image.cols))
            packets.append(try NiimbotPacketBuilder.setPrintQuantity(page.copies))
        }
        packets.append(contentsOf: try NiimbotPacketBuilder.imagePackets(for: image, printheadPixels: printheadPixels))
        packets.append(NiimbotPacketBuilder.pageEnd())
        return packets
    }

    /// B1PrintTask.
    private func runB1(
        pages: [NiimbotPrintPage],
        pagePackets: [[NiimbotPacket]],
        totalPages: Int,
        options: NiimbotPrintOptions
    ) async throws {
        _ = try await request(try NiimbotPacketBuilder.setDensity(options.clampedDensity), timeout: requestTimeout)
        _ = try await request(NiimbotPacketBuilder.setLabelType(options.labelType), timeout: requestTimeout)
        _ = try await request(try NiimbotPacketBuilder.printStart7b(totalPages: totalPages), timeout: requestTimeout)
        for packets in pagePackets {
            try await sendAll(packets, timeout: options.pageTimeout)
        }
        try await waitUntilPrinted(pages: totalPages, options: options)
    }

    /// D110MV4PrintTask.
    private func runD110MV4(
        pages: [NiimbotPrintPage],
        pagePackets: [[NiimbotPacket]],
        totalPages: Int,
        options: NiimbotPrintOptions
    ) async throws {
        _ = try await request(NiimbotPacketBuilder.setLabelType(options.labelType), timeout: requestTimeout)
        _ = try await request(try NiimbotPacketBuilder.setDensity(options.clampedDensity), timeout: requestTimeout)
        _ = try await request(
            try NiimbotPacketBuilder.printStart9b(totalPages: totalPages, pageColor: .singleColor, speed: options.speed),
            timeout: requestTimeout)
        for packets in pagePackets {
            // Reference: "B21_PRO does not respond on first packet after PrintStart if using
            // Bluetooth connection. Originally PrintStatus is sent, no response waited."
            try await transmit(NiimbotPacketBuilder.printStatus())
            try await sendAll(packets, timeout: options.pageTimeout)
        }
        try await waitUntilPrinted(pages: totalPages, options: options)
    }

    /// D110PrintTask: waitForPageFinished after every page, then waitForFinished (which polls again).
    private func runD110(
        pages: [NiimbotPrintPage],
        pagePackets: [[NiimbotPacket]],
        options: NiimbotPrintOptions
    ) async throws {
        _ = try await request(try NiimbotPacketBuilder.setDensity(options.clampedDensity), timeout: requestTimeout)
        _ = try await request(NiimbotPacketBuilder.setLabelType(options.labelType), timeout: requestTimeout)
        _ = try await request(NiimbotPacketBuilder.printStart1b(), timeout: requestTimeout)
        var pagesPrinted: Int = 0
        for index in 0..<pagePackets.count {
            try await sendAll(pagePackets[index], timeout: options.pageTimeout)
            pagesPrinted += pages[index].copies
            try await waitUntilPrinted(pages: pagesPrinted, options: options)
        }
        try await waitUntilPrinted(pages: pagesPrinted, options: options)
    }

    /// PrintEnd (+ V4 trailing one-way Heartbeat), run in an unstructured task so it still goes out
    /// when the print task was cancelled. Never throws.
    private func finishPrint(variant: NiimbotPrintVariant) async -> Bool {
        let cleanup: Task<Bool, Never> = Task { () -> Bool in
            return await self.printEndSequence(variant: variant)
        }
        return await cleanup.value
    }

    private func printEndSequence(variant: NiimbotPrintVariant) async -> Bool {
        var acknowledged: Bool = false
        do {
            let reply: NiimbotPacket = try await request(NiimbotPacketBuilder.printEnd(), timeout: requestTimeout)
            acknowledged = (try? NiimbotParse.boolean(reply)) ?? false
        } catch {
            note("printEnd failed: \(error)")
            return false
        }
        if variant == .d110mV4 {
            // Reference: "B21_PRO drops the first packet after PrintEnd. Originally Heartbeat is
            // sent, no response waited."
            do {
                try await transmit(NiimbotPacketBuilder.heartbeat(.advanced1))
            } catch {
                note("trailing heartbeat failed: \(error)")
            }
        }
        return acknowledged
    }

    /// waitUntilPrintFinishedByStatusPoll: every `statusPollInterval`, PrintStatus (2 attempts,
    /// `statusTimeout` each) until `page` reaches `pages`.
    private func waitUntilPrinted(pages: Int, options: NiimbotPrintOptions) async throws {
        let started: Date = Date()
        while true {
            try await sleepSeconds(options.statusPollInterval)
            let status: NiimbotPrintStatus = try await printStatus(attempts: 2, timeout: options.statusTimeout)
            pagesDone = max(pagesDone, min(status.page, pagesTotal))
            emitProgress()
            if status.page >= pages {
                return
            }
            if let limit = options.statusPollLimit, Date().timeIntervalSince(started) >= limit {
                throw NiimbotError.printTimeout(pagesPrinted: status.page, totalPages: pages)
            }
        }
    }

    /// getPrintStatus(tries): retries any failure, then throws for a nonzero error byte.
    private func printStatus(attempts: Int, timeout: TimeInterval) async throws -> NiimbotPrintStatus {
        var lastError: Error = NiimbotError.timeout(command: NiimbotCommand.printStatus)
        var reply: NiimbotPacket? = nil
        for attempt in 0..<max(1, attempts) {
            do {
                reply = try await request(NiimbotPacketBuilder.printStatus(), timeout: timeout)
                break
            } catch {
                try rethrowIfCancelled(error)
                lastError = error
                note("print status attempt \(attempt + 1) failed: \(error)")
            }
        }
        guard let packet = reply else {
            throw lastError
        }
        let status: NiimbotPrintStatus = try NiimbotPrintStatus.parse(packet)
        if status.error != 0 {
            throw NiimbotError.printer(NiimbotPrinterErrorCode(rawValue: status.error))
        }
        return status
    }

    // MARK: - Transport

    private func sendAll(_ packets: [NiimbotPacket], timeout: TimeInterval) async throws {
        for packet in packets {
            if NiimbotCommandMap.expectedResponses(for: packet.command) == nil {
                try await transmit(packet)
            } else {
                _ = try await request(packet, timeout: timeout)
            }
            transferSent += 1
            emitProgress()
        }
    }

    /// Sends `packet` and waits for one of its expected responses.
    private func request(_ packet: NiimbotPacket, timeout: TimeInterval) async throws -> NiimbotPacket {
        guard let expected = NiimbotCommandMap.expectedResponses(for: packet.command) else {
            throw NiimbotError.invalidArgument("command 0x" + NiimbotHex.byte(packet.command) + " has no response")
        }
        try await transmit(packet)
        return try await waitForResponse(command: packet.command, expected: expected, timeout: timeout)
    }

    private func transmit(_ packet: NiimbotPacket) async throws {
        try packet.validate()
        try Task.checkCancellation()
        try await sleepSeconds(packetInterval)
        let bytes: [UInt8] = packet.bytes()
        trace?("tx " + NiimbotHex.string(bytes))
        try await link.write(bytes)
    }

    /// Reads until a packet with an id in `expected` arrives. In_PrintError throws `.printer`,
    /// In_NotSupported throws `.notSupported`; anything else (page index 0xE0, check line 0xD3,
    /// late replies) is skipped.
    private func waitForResponse(command: UInt8, expected: [UInt8], timeout: TimeInterval) async throws -> NiimbotPacket {
        let deadline: Date = Date().addingTimeInterval(timeout)
        while true {
            while !queue.isEmpty {
                let packet: NiimbotPacket = queue.removeFirst()
                if expected.contains(packet.command) {
                    return packet
                }
                if packet.command == NiimbotResponse.printError {
                    throw NiimbotError.printer(NiimbotParse.printError(packet))
                }
                if packet.command == NiimbotResponse.notSupported {
                    throw NiimbotError.notSupported(command: command)
                }
                note("skipped 0x" + NiimbotHex.byte(packet.command) + " while waiting for reply to 0x" + NiimbotHex.byte(command))
            }

            let remaining: TimeInterval = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                discardPartialFrame()
                throw NiimbotError.timeout(command: command)
            }

            let chunk: [UInt8]
            do {
                chunk = try await link.receive(timeout: remaining)
            } catch is NiimbotLinkTimeout {
                discardPartialFrame()
                throw NiimbotError.timeout(command: command)
            } catch {
                discardPartialFrame()
                throw error
            }

            let droppedBefore: Int = assembler.droppedByteCount
            let packets: [NiimbotPacket] = assembler.feed(chunk)
            let dropped: Int = assembler.droppedByteCount - droppedBefore
            if dropped > 0 {
                note("dropped \(dropped) garbage byte(s)")
            }
            for packet in packets {
                trace?("rx " + NiimbotHex.string(packet.bytes()))
                queue.append(packet)
            }
        }
    }

    private func discardPartialFrame() {
        if assembler.pendingByteCount > 0 {
            note("discarding \(assembler.pendingByteCount) byte(s) of incomplete frame")
            assembler.reset()
        }
    }

    // MARK: - Helpers

    private func beginExclusive() throws {
        if busy {
            throw NiimbotError.busy
        }
        busy = true
    }

    private func note(_ message: String) {
        trace?("note " + message)
    }

    private func rethrowIfCancelled(_ error: Error) throws {
        if error is CancellationError {
            throw error
        }
    }

    private func sleepSeconds(_ seconds: TimeInterval) async throws {
        if seconds <= 0 {
            return
        }
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private func emitProgress() {
        guard let handler = progressHandler else {
            return
        }
        let transfer: Double = transferTotal > 0 ? Double(transferSent) / Double(transferTotal) : 1.0
        let printed: Double = pagesTotal > 0 ? Double(pagesDone) / Double(pagesTotal) : 1.0
        let value: Double = min(1.0, 0.5 * transfer + 0.5 * printed)
        if value >= 1.0 && lastProgress >= 1.0 {
            return
        }
        if value - lastProgress >= 0.01 || (value >= 1.0 && lastProgress < 1.0) {
            lastProgress = value
            handler(value)
        }
    }
}
