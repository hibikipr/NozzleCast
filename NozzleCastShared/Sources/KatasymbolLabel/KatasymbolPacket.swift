import Foundation

// Frame layouts ported from the reference web driver khromov/supvan-katasymbol-printer-web-ui (MIT):
// src/lib/printer/families/t5080-bt.ts (btCommandFrame, FrameChannel) and families/t15.ts
// (t15DataFrames). Those in turn follow the Katasymbol and SUPRINT Android apps.

/// Command bytes the E11 print flow uses.
public enum KatasymbolCommand {
    public static let bufferFull: UInt8 = 0x10
    public static let inquiryStatus: UInt8 = 0x11
    public static let checkDevice: UInt8 = 0x12
    public static let startPrint: UInt8 = 0x13
    public static let stopPrint: UInt8 = 0x14
    public static let readDeviceName: UInt8 = 0x16
    public static let startReadMaterial: UInt8 = 0x18
    public static let readDPI: UInt8 = 0x22
    public static let returnMaterial: UInt8 = 0x30
    public static let bluetoothControl: UInt8 = 0x37
    public static let setHorizontalShift: UInt8 = 0x38
    public static let setVerticalShift: UInt8 = 0x39
    public static let nextFrameBulk: UInt8 = 0x5C
}

/// Thrown by a `KatasymbolLink.receive(timeout:)` implementation when nothing arrived in time.
public struct KatasymbolLinkTimeout: Error, Equatable, Sendable {
    public init() {}
}

public enum KatasymbolPacket {
    /// 16-byte command frame: `7E 5A 0C 00 10 01 AA <cmd> <sum LE> 00 01 <a LE16> <b LE16>`, the sum
    /// taken over bytes 10...15.
    public static func command(_ command: UInt8, _ a: Int = 0, _ b: Int = 0) -> [UInt8] {
        var f: [UInt8] = [
            0x7E, 0x5A, 0x0C, 0x00, 0x10, 0x01, 0xAA, command, 0, 0,
            0x00, 0x01, UInt8(truncatingIfNeeded: a), UInt8(truncatingIfNeeded: a >> 8),
            UInt8(truncatingIfNeeded: b), UInt8(truncatingIfNeeded: b >> 8),
        ]
        let s = sum16(f, from: 10, to: 16)
        f[8] = UInt8(truncatingIfNeeded: s)
        f[9] = UInt8(truncatingIfNeeded: s >> 8)
        return f
    }

    /// Splits an LZMA stream into 512-byte data frames:
    /// `7E 5A FC 01 10 02 | AA BB <sum LE> <index> <count> <500 data bytes>`, the sum over index...end.
    /// Like the apps, one frame buffer is reused, so the unused end of a short last frame repeats the
    /// previous frame's bytes (and counts in its checksum).
    public static func dataFrames(for stream: [UInt8]) -> [[UInt8]] {
        let count = (stream.count + 499) / 500
        var inner = [UInt8](repeating: 0, count: 506)
        inner[0] = 0xAA
        inner[1] = 0xBB
        var frames: [[UInt8]] = []
        for i in 0..<count {
            inner[4] = UInt8(truncatingIfNeeded: i)
            inner[5] = UInt8(truncatingIfNeeded: count)
            let from = i * 500
            let to = min(stream.count, (i + 1) * 500)
            for (k, byte) in stream[from..<to].enumerated() { inner[6 + k] = byte }
            let s = sum16(inner, from: 4, to: 506)
            inner[2] = UInt8(truncatingIfNeeded: s)
            inner[3] = UInt8(truncatingIfNeeded: s >> 8)
            frames.append([0x7E, 0x5A, 0xFC, 0x01, 0x10, 0x02] + inner)
        }
        return frames
    }

    static func sum16(_ bytes: [UInt8], from: Int, to: Int) -> Int {
        var s = 0
        for i in from..<to { s += Int(bytes[i]) }
        return s & 0xFFFF
    }

    /// Lowercase hex with spaces, for the debug log. Long input is cut to `limit` bytes.
    public static func hex(_ bytes: [UInt8], limit: Int = 32) -> String {
        let shown = bytes.prefix(limit).map { String(format: "%02x", $0) }.joined(separator: " ")
        return bytes.count > limit ? "\(shown) … (\(bytes.count) bytes)" : shown
    }
}

/// Reassembles reply frames (`7E 5A`, length u16 LE at 2...3, plus 4) from notification chunks, which
/// may hold part of a frame or several. Resynchronises on the next `7E 5A` after garbage.
public struct KatasymbolFrameParser: Sendable {
    private var pending: [UInt8] = []

    public init() {}

    public mutating func push(_ chunk: [UInt8]) -> [[UInt8]] {
        pending.append(contentsOf: chunk)
        var frames: [[UInt8]] = []
        var i = 0
        while true {
            while i + 1 < pending.count && !(pending[i] == 0x7E && pending[i + 1] == 0x5A) { i += 1 }
            if i + 4 > pending.count { break }
            let total = Int(pending[i + 2]) | (Int(pending[i + 3]) << 8)
            let size = total + 4
            if size < 8 || size > 2048 {
                i += 1
                continue
            }
            if i + size > pending.count { break }
            frames.append(Array(pending[i..<(i + size)]))
            i += size
        }
        pending = Array(pending[min(i, pending.count)...])
        return frames
    }

    public mutating func reset() {
        pending.removeAll()
    }
}
