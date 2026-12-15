import Foundation

/// What the printer reports for `INQUIRY_STA` (0x11): status bytes at 14...19, pages printed at
/// 18...19, battery millivolts at 24...25. Ported from `parseE11Status` in the reference driver.
public struct KatasymbolStatus: Equatable, Sendable {
    public var raw: [UInt8]
    public var bufferFull: Bool
    public var busy: Bool
    public var printing: Bool
    public var coverOpen: Bool
    public var charging: Bool
    public var pagesPrinted: Int
    public var errors: [String]
    public var warnings: [String]
    public var batteryVolts: Double?

    /// The six status bytes, as hex, for the debug log.
    public var statusBytesHex: String {
        KatasymbolPacket.hex(Array(statusBytes))
    }

    var statusBytes: ArraySlice<UInt8> {
        raw.count >= 20 ? raw[14..<20] : []
    }

    /// Whether a reply is long enough to be a status reply.
    public static func isComplete(_ frame: [UInt8]) -> Bool { frame.count >= 20 }

    public static func parse(_ f: [UInt8]) -> KatasymbolStatus {
        var padded = f
        if padded.count < 20 { padded += [UInt8](repeating: 0, count: 20 - padded.count) }
        let b = Array(padded[14..<20])
        var s = KatasymbolStatus(
            raw: f,
            bufferFull: b[0] & 0x01 != 0,
            busy: b[1] & 0x04 != 0,
            printing: b[2] & 0x40 != 0,
            coverOpen: b[2] & 0x08 != 0,
            charging: b[2] & 0x10 != 0,
            pagesPrinted: Int(b[4]) | (Int(b[5]) << 8),
            errors: [],
            warnings: [],
            batteryVolts: nil
        )
        if let message = s.printError(sending: false) { s.errors.append(message) }
        if b[0] & 0x08 != 0 { s.warnings.append("Label not recognized") }
        if f.count >= 26 {
            // Like the app, round to hundredths of a volt before comparing.
            let mv = Int(f[24]) | (Int(f[25]) << 8)
            let volts = (Double(mv) / 10).rounded() / 100
            if volts > 0 {
                s.batteryVolts = volts
                if Self.batteryIsLow(volts: volts) && s.errors.isEmpty { s.warnings.append("Low battery, please charge") }
            }
        }
        return s
    }

    /// What stops a job (`devE11CheckErrMsg`). While sending, the printer also must not have dropped
    /// out of printing.
    public func printError(sending: Bool) -> String? {
        let b = Array(statusBytes)
        guard b.count == 6 else { return nil }
        if b[2] & 0x08 != 0 { return "Cover is open" }
        if b[3] & 0x01 != 0 { return "No label tape installed" }
        if b[0] & 0x02 != 0 { return "No label tape installed" }
        if b[0] & 0x04 != 0 { return "Labels used up" }
        if b[0] & 0x40 != 0 { return "Low battery, please charge" }
        if sending && !busy && !printing { return "Printing was stopped on the device" }
        return nil
    }

    /// Battery bars (0...4) from the one- or two-cell scale; the printer reports one cell (about 4 V).
    private static func batteryIsLow(volts: Double) -> Bool {
        if volts > 5 {
            return ![6.8, 7.4, 7.6, 7.88].contains { volts > $0 }
        }
        let level = [3.7, 3.8, 3.9, 3.95].filter { volts > $0 }.count
        return level == 1
    }
}

/// The tape in the printer (`RETURN_MAT`, 0x30), read the way `getE11Material` does.
public struct KatasymbolTape: Equatable, Sendable {
    public var labelID: Int
    public var dieCut: Bool
    public var gap: Int
    public var widthMm: Int
    public var lengthMm: Int
    public var uuidHex: String

    /// nil for a short reply or a tape without a chip (an all-zero code and not the custom-tape id).
    public static func parse(_ f: [UInt8]) -> KatasymbolTape? {
        guard f.count >= 43 else { return nil }
        func hex(_ from: Int, _ len: Int) -> String {
            f[from..<(from + len)].map { String(format: "%02X", $0) }.joined()
        }
        let labelID = Int(f[37]) | (Int(f[38]) << 8)
        if hex(29, 8).hasPrefix("0000000000000") && labelID != 21930 { return nil }
        let type = Int(f[39])
        let gap = Int(f[42])
        return KatasymbolTape(
            labelID: labelID,
            dieCut: type == 1 || type == 129,
            gap: gap > 8 ? 3 : gap,
            widthMm: min(15, Int(f[40])),
            lengthMm: Int(f[41]),
            uuidHex: hex(22, 7)
        )
    }
}

/// The printer's dot pitch from `READ_DPI` (0x22): hundredths of a dot per mm at 22...23, 8 unless
/// it reports 7.00...8.00.
public func katasymbolDotsPerMm(fromReply f: [UInt8]?) -> Double {
    guard let f, f.count >= 24 else { return 8 }
    let v = Int(f[22]) | (Int(f[23]) << 8)
    return v >= 700 && v <= 800 ? Double(v) / 100 : 8
}
