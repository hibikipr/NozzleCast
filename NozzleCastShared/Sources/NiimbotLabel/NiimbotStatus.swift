import Foundation

// Ported from niimbluelib by MultiMote (MIT License), https://github.com/MultiMote/niimbluelib
// src/packets/packet_parser.ts (PacketParser) and src/packets/dto.ts.
// Like the reference, parsers check payload length only, not the response command id.

/// In_PrintStatus (0xB3) payload.
public struct NiimbotPrintStatus: Equatable, Sendable {
    /// Pages printed so far (u16).
    public var page: Int
    public var pagePrintProgress: Int
    public var pageFeedProgress: Int
    /// Error byte, only present when the payload is 10 bytes long; 0 otherwise.
    public var error: UInt8

    public init(page: Int, pagePrintProgress: Int, pageFeedProgress: Int, error: UInt8) {
        self.page = page
        self.pagePrintProgress = pagePrintProgress
        self.pageFeedProgress = pageFeedProgress
        self.error = error
    }

    public static func parse(_ packet: NiimbotPacket) throws -> NiimbotPrintStatus {
        let d: [UInt8] = packet.data
        if d.count < 4 {
            throw NiimbotError.unexpectedResponse("print status needs >= 4 bytes, got \(d.count)")
        }
        let page: Int = Int(d[0]) << 8 | Int(d[1])
        var error: UInt8 = 0
        if d.count == 10 {
            error = d[6]
        }
        return NiimbotPrintStatus(page: page, pagePrintProgress: Int(d[2]), pageFeedProgress: Int(d[3]), error: error)
    }
}

/// In_PrinterStatusData (0xB5) payload.
public struct NiimbotPrinterStatusData: Equatable, Sendable {
    /// 0 when the payload is shorter than 13 bytes or the version number is below 204.
    public var protocolVersion: Int
    public var supportColor: Bool

    public init(protocolVersion: Int, supportColor: Bool) {
        self.protocolVersion = protocolVersion
        self.supportColor = supportColor
    }

    /// `n = data[11] * 100 + data[12]`: 204..<300 -> 3, 300..<302 -> 4, >= 302 -> 5.
    public static func protocolVersion(fromStatusNumber n: Int) -> Int {
        if n >= 204 && n < 300 {
            return 3
        }
        if n >= 300 && n < 302 {
            return 4
        }
        if n >= 302 {
            return 5
        }
        return 0
    }

    public static func parse(_ packet: NiimbotPacket) -> NiimbotPrinterStatusData {
        let d: [UInt8] = packet.data
        if d.count < 13 {
            return NiimbotPrinterStatusData(protocolVersion: 0, supportColor: false)
        }
        let n: Int = Int(d[11]) * 100 + Int(d[12])
        return NiimbotPrinterStatusData(protocolVersion: protocolVersion(fromStatusNumber: n), supportColor: d[10] > 0)
    }
}

/// Reply to Heartbeat(type: .printerInfo). The printer may answer with any heartbeat response id;
/// the payload must be exactly 10 bytes.
public struct NiimbotHeartbeatPrinterInfo: Equatable, Sendable {
    /// "H.LL" formatted, e.g. bytes 04 01 -> "4.01".
    public var hardwareVersion: String
    public var softwareVersion: String
    public var printheadWidth: Int
    public var resolutionClass: UInt8
    public var printheadAlignment: UInt8
    public var supportsRFID: Bool
    public var supportsWriteRFID: Bool

    public init(
        hardwareVersion: String,
        softwareVersion: String,
        printheadWidth: Int,
        resolutionClass: UInt8,
        printheadAlignment: UInt8,
        supportsRFID: Bool,
        supportsWriteRFID: Bool
    ) {
        self.hardwareVersion = hardwareVersion
        self.softwareVersion = softwareVersion
        self.printheadWidth = printheadWidth
        self.resolutionClass = resolutionClass
        self.printheadAlignment = printheadAlignment
        self.supportsRFID = supportsRFID
        self.supportsWriteRFID = supportsWriteRFID
    }

    public static func parse(_ packet: NiimbotPacket) throws -> NiimbotHeartbeatPrinterInfo {
        let d: [UInt8] = packet.data
        if d.count != 10 {
            throw NiimbotError.unexpectedResponse("heartbeat printer info needs 10 bytes, got \(d.count)")
        }
        return NiimbotHeartbeatPrinterInfo(
            hardwareVersion: NiimbotParse.version(major: d[0], minor: d[1]),
            softwareVersion: NiimbotParse.version(major: d[2], minor: d[3]),
            printheadWidth: Int(d[4]) << 8 | Int(d[5]),
            resolutionClass: d[6],
            printheadAlignment: d[7],
            supportsRFID: d[8] != 0,
            supportsWriteRFID: d[9] != 0)
    }
}

/// Small single-value parsers.
public enum NiimbotParse {
    /// `(minor / 100 + major).toFixed(2)`.
    public static func version(major: UInt8, minor: UInt8) -> String {
        let value: Double = Double(major) + Double(minor) / 100.0
        return String(format: "%.2f", value)
    }

    /// In_Connect: first byte.
    public static func connectResult(_ packet: NiimbotPacket) throws -> NiimbotConnectResult {
        guard let first = packet.data.first else {
            throw NiimbotError.unexpectedResponse("empty connect response")
        }
        return NiimbotConnectResult(rawValue: first)
    }

    /// PrinterInfo(.printerModelId): 1 byte -> `b0 << 8`, 2 bytes -> big-endian u16.
    public static func modelID(_ packet: NiimbotPacket) throws -> Int {
        let d: [UInt8] = packet.data
        if d.count == 1 {
            return Int(d[0]) << 8
        }
        if d.count == 2 {
            return Int(d[0]) << 8 | Int(d[1])
        }
        throw NiimbotError.unexpectedResponse("model id needs 1 or 2 bytes, got \(d.count)")
    }

    /// PrinterInfo(.batteryChargeLevel): one byte; values 0...4 are quarters (x25).
    public static func batteryLevel(_ packet: NiimbotPacket) throws -> Int {
        let d: [UInt8] = packet.data
        if d.count != 1 {
            throw NiimbotError.unexpectedResponse("battery level needs 1 byte, got \(d.count)")
        }
        let value: Int = Int(d[0])
        return value <= 4 ? value * 25 : value
    }

    /// PageStart / PageEnd / PrintEnd replies: one byte, 1 = accepted.
    public static func boolean(_ packet: NiimbotPacket) throws -> Bool {
        let d: [UInt8] = packet.data
        if d.count != 1 {
            throw NiimbotError.unexpectedResponse("boolean response needs 1 byte, got \(d.count)")
        }
        return d[0] == 1
    }

    /// PrinterInfo(.hardwareVersion / .softwareVersion) fallback: "v1/v2" as the reference prints it,
    /// v1 = b1 / 100 + b0, v2 = (b0 * 256 + b1) / 100.
    public static func printerVersion(_ packet: NiimbotPacket) throws -> String {
        let d: [UInt8] = packet.data
        if d.count != 2 {
            throw NiimbotError.unexpectedResponse("version needs 2 bytes, got \(d.count)")
        }
        let v1: Double = Double(d[1]) / 100.0 + Double(d[0])
        let v2: Double = Double(Int(d[0]) * 256 + Int(d[1])) / 100.0
        return String(format: "%.2f", v1) + "/" + String(format: "%.2f", v2)
    }

    /// In_PrintError: one error-code byte.
    public static func printError(_ packet: NiimbotPacket) -> NiimbotPrinterErrorCode {
        return NiimbotPrinterErrorCode(rawValue: packet.data.first ?? 0)
    }
}
