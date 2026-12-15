import Foundation
@testable import KatasymbolLabel

/// A stand-in E11 on a `KatasymbolLink`, for testing the print flow without hardware. Ported from
/// the reference driver's `scripts/t15-emulator.ts`: state changes only on commands, never on time;
/// START sets printing, the buffer is never full, and the BUF_FULL that commits a buffer with the
/// job-end flag clears printing. Replies are queued on write and handed out by `receive`.
final class FakePrinter: KatasymbolLink, @unchecked Sendable {
    var busy = false
    var printing = false
    /// Extra status bits OR-ed into status bytes 0...3 (error injection).
    var extra: [UInt8] = [0, 0, 0, 0]
    var batteryMv = 4000
    /// `RETURN_MAT` payload (frame bytes from 10 on); nil: no reply.
    var material: [UInt8]?
    /// `READ_DPI` answer, hundredths of a dot per mm.
    var dpi = 0
    var silent: Set<UInt8> = []
    var ackData = true
    /// Called for every command, before it is handled.
    var onCommand: ((UInt8, Int, Int) -> Void)?

    private(set) var events: [String] = []
    private(set) var commands: [UInt8] = []
    private(set) var writeSizes: [Int] = []
    private(set) var streams: [[UInt8]] = []
    private(set) var buffers: [[UInt8]] = []

    private var inbox: [[UInt8]] = []
    private var pending: [UInt8] = []
    private var stream: [UInt8] = []
    private var expectFrames = 0
    private var gotFrames = 0
    var decodeFailure: String?

    // MARK: KatasymbolLink

    func write(_ bytes: [UInt8]) async throws {
        writeSizes.append(bytes.count)
        pending += bytes
        var i = 0
        while pending.count - i >= 4 {
            precondition(pending[i] == 0x7E && pending[i + 1] == 0x5A, "bad frame start")
            let total = (Int(pending[i + 2]) | (Int(pending[i + 3]) << 8)) + 4
            if pending.count - i < total { break }
            let frame = Array(pending[i..<(i + total)])
            i += total
            handle(frame)
        }
        pending = Array(pending[i...])
    }

    func receive(timeout: TimeInterval) async throws -> [UInt8] {
        if inbox.isEmpty { throw KatasymbolLinkTimeout() }
        return inbox.removeFirst()
    }

    func discardPending() async {
        inbox.removeAll()
    }

    // MARK: Printer

    private func u16(_ f: [UInt8], _ at: Int) -> Int { Int(f[at]) | (Int(f[at + 1]) << 8) }

    private func handle(_ f: [UInt8]) {
        if f.count == 512 && f[5] == 2 { return data(f) }
        precondition(KatasymbolPacket.sum16(f, from: 10, to: f.count) == u16(f, 8), "bad command checksum")
        let cmd = f[7]
        let a = u16(f, 12)
        let b = f.count >= 16 ? u16(f, 14) : 0
        events.append(String(format: "cmd %02x %d %d", cmd, a, b))
        commands.append(cmd)
        onCommand?(cmd, a, b)
        if silent.contains(cmd) { return }
        switch cmd {
        case 0x11: return reply(cmd, status())
        case 0x13: printing = true
        case 0x14: printing = false
        case 0x5C:
            precondition(a == 512, "0x5c block size \(a)")
            expectFrames = b
            gotFrames = 0
            stream = []
        case 0x10: commit()
        case 0x30:
            if let material { return reply(cmd, material) }
        case 0x22:
            var p = [UInt8](repeating: 0, count: 16)
            p[12] = UInt8(truncatingIfNeeded: dpi)
            p[13] = UInt8(truncatingIfNeeded: dpi >> 8)
            return reply(cmd, p)
        default: break
        }
        reply(cmd, [UInt8](repeating: 0, count: 16))
    }

    private func status() -> [UInt8] {
        var p = [UInt8](repeating: 0, count: 16)
        p[4] = extra[0]
        p[5] = (busy ? 4 : 0) | extra[1]
        p[6] = (printing ? 0x40 : 0) | extra[2]
        p[7] = extra[3]
        p[14] = UInt8(truncatingIfNeeded: batteryMv)
        p[15] = UInt8(truncatingIfNeeded: batteryMv >> 8)
        return p
    }

    /// `7E 5A <len> 10 01 AA <cmd> <sum>` then the payload from byte 10.
    private func reply(_ cmd: UInt8, _ payload: [UInt8]) {
        let len = payload.count + 6
        var r: [UInt8] = [0x7E, 0x5A, UInt8(truncatingIfNeeded: len), UInt8(truncatingIfNeeded: len >> 8), 0x10, 0x01, 0xAA, cmd, 0, 0] + payload
        let s = KatasymbolPacket.sum16(r, from: 10, to: r.count)
        r[8] = UInt8(truncatingIfNeeded: s)
        r[9] = UInt8(truncatingIfNeeded: s >> 8)
        inbox.append(r)
    }

    private func data(_ f: [UInt8]) {
        precondition(f[6] == 0xAA && f[7] == 0xBB, "bad data frame header")
        precondition(KatasymbolPacket.sum16(f, from: 10, to: 512) == u16(f, 8), "bad data checksum")
        precondition(Int(f[10]) == gotFrames && Int(f[11]) == expectFrames, "frame index \(f[10])/\(f[11])")
        stream += f[12..<512]
        gotFrames += 1
        if ackData { reply(0xBB, [UInt8](repeating: 0, count: 16)) }
    }

    private func commit() {
        precondition(gotFrames == expectFrames, "got \(gotFrames) of \(expectFrames) frames")
        do {
            let raw = try TestLZMADecoder.decode(stream)
            streams.append(stream)
            buffers.append(raw)
            if raw[2] & 0x08 != 0 { printing = false }
        } catch {
            decodeFailure = "LZMA stream does not decode: \(error)"
        }
    }
}

/// A `RETURN_MAT` payload (frame bytes from 10 on) for a tape with a chip.
func tapePayload(labelID: Int, type: UInt8, width: UInt8, length: UInt8, gap: UInt8) -> [UInt8] {
    var p = [UInt8](repeating: 0, count: 40)
    for i in 12..<19 { p[i] = UInt8(0x10 + i) }               // uuid, frame bytes 22...28
    for i in 19..<27 { p[i] = UInt8(0x30 + i) }               // code, frame bytes 29...36
    p[27] = UInt8(truncatingIfNeeded: labelID)                 // frame 37
    p[28] = UInt8(truncatingIfNeeded: labelID >> 8)            // frame 38
    p[29] = type                                               // frame 39
    p[30] = width                                              // frame 40
    p[31] = length                                             // frame 41
    p[32] = gap                                                // frame 42
    return p
}
