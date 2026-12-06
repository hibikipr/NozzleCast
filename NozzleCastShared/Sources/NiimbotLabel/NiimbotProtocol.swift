import Foundation

// Ported from niimbluelib by MultiMote (MIT License), https://github.com/MultiMote/niimbluelib
// src/packets/commands.ts, src/packets/enumerations.ts, src/packets/packet_generator.ts,
// src/utils/utils.ts (countPixelsForBitmapPacket, u16ToBytes) and
// src/utils/image_encoder.ts (indexPixels).

/// Request command ids (client -> printer), RequestCommandId in the reference.
public enum NiimbotCommand {
    /// The whole frame is prefixed with 0x03 on the wire.
    public static let connect: UInt8 = 0xC1
    public static let cancelPrint: UInt8 = 0xDA
    public static let heartbeat: UInt8 = 0xDC
    public static let pageEnd: UInt8 = 0xE3
    public static let pageStart: UInt8 = 0x03
    public static let printBitmapRow: UInt8 = 0x85
    /// Sent when the row has <= 6 black pixels.
    public static let printBitmapRowIndexed: UInt8 = 0x83
    public static let printClear: UInt8 = 0x20
    public static let printEmptyRow: UInt8 = 0x84
    public static let printEnd: UInt8 = 0xF3
    public static let printerInfo: UInt8 = 0x40
    public static let printerStatusData: UInt8 = 0xA5
    public static let printQuantity: UInt8 = 0x15
    public static let printStart: UInt8 = 0x01
    public static let printStatus: UInt8 = 0xA3
    public static let setDensity: UInt8 = 0x21
    public static let setLabelType: UInt8 = 0x23
    public static let setPageSize: UInt8 = 0x13
    public static let printerCheckLine: UInt8 = 0x86
}

/// Response command ids (printer -> client), ResponseCommandId in the reference.
public enum NiimbotResponse {
    public static let notSupported: UInt8 = 0x00
    public static let connect: UInt8 = 0xC2
    public static let cancelPrint: UInt8 = 0xD0
    public static let heartbeatAdvanced1: UInt8 = 0xDD
    public static let heartbeatBasic: UInt8 = 0xDE
    public static let heartbeatPrinterInfo: UInt8 = 0xDF
    public static let heartbeatAdvanced2: UInt8 = 0xD9
    public static let pageStart: UInt8 = 0x04
    public static let printClear: UInt8 = 0x30
    /// Sent by some printers after PageEnd, alongside the PageEnd reply.
    public static let printerCheckLine: UInt8 = 0xD3
    public static let printEnd: UInt8 = 0xF4
    public static let printerInfoAutoShutDownTime: UInt8 = 0x47
    public static let printerInfoBluetoothAddress: UInt8 = 0x4D
    public static let printerInfoSpeed: UInt8 = 0x42
    public static let printerInfoDensity: UInt8 = 0x41
    public static let printerInfoLanguage: UInt8 = 0x46
    public static let printerInfoChargeLevel: UInt8 = 0x4A
    public static let printerInfoHardwareVersion: UInt8 = 0x4C
    public static let printerInfoLabelType: UInt8 = 0x43
    public static let printerInfoPrinterCode: UInt8 = 0x48
    public static let printerInfoSerialNumber: UInt8 = 0x4B
    public static let printerInfoSoftwareVersion: UInt8 = 0x49
    public static let printerInfoPrintMode: UInt8 = 0x4E
    public static let printerInfoArea: UInt8 = 0x4F
    public static let printerStatusData: UInt8 = 0xB5
    public static let printStatus: UInt8 = 0xB3
    /// Asynchronous error report; data is one `NiimbotPrinterErrorCode` byte.
    public static let printError: UInt8 = 0xDB
    public static let printQuantity: UInt8 = 0x16
    public static let printStart: UInt8 = 0x02
    public static let setDensity: UInt8 = 0x31
    public static let setLabelType: UInt8 = 0x33
    public static let setPageSize: UInt8 = 0x14
    public static let pageEnd: UInt8 = 0xE4
    /// Spontaneous page counter some printers push while printing.
    public static let printerPageIndex: UInt8 = 0xE0
    /// Sent before In_PrinterCheckLine.
    public static let resetTimeout: UInt8 = 0xC6
}

/// commandsMap from the reference: request id -> accepted response ids.
public enum NiimbotCommandMap {
    /// Accepted response ids for `command`, or nil when the request is one-way (row data) or unknown.
    public static func expectedResponses(for command: UInt8) -> [UInt8]? {
        switch command {
        case 0x85, 0x83, 0x84, 0x8A, 0x8D: // bitmap / indexed / empty / double colour / gray rows
            return nil
        case 0x91, 0x9B, 0x9C, 0x92: // firmware crc / chunk / no more chunks / commit
            return nil
        case 0xC1: return [0xC2] // Connect
        case 0xDA: return [0xD0] // CancelPrint
        case 0x59: return [0x69] // GetPaperInfo
        case 0xDC: return [0xDE, 0xDF, 0xDD, 0xD9] // Heartbeat
        case 0x8E: return [0x8F] // LabelPositioningCalibration
        case 0xE3: return [0xE4] // PageEnd
        case 0x05: return [0x06] // PrinterLog
        case 0x03: return [0x04] // PageStart
        case 0x20: return [0x30] // PrintClear
        case 0xF3: return [0xF4] // PrintEnd
        case 0x40: // PrinterInfo
            return [0x4F, 0x47, 0x4D, 0x4A, 0x41, 0x4C, 0x43, 0x46, 0x48, 0x4B, 0x49, 0x42, 0x4E]
        case 0xAF: return [0xBF] // GetPrinterCapabilities
        case 0xA5: return [0xB5] // PrinterStatusData
        case 0x28: return [0x38] // PrinterReset
        case 0x15: return [0x16] // PrintQuantity
        case 0x01: return [0x02] // PrintStart
        case 0xA3: return [0xB3] // PrintStatus
        case 0x1A: return [0x1B] // RfidInfo
        case 0x1C: return [0x1D] // RfidInfo2
        case 0x54: return [0x64] // RfidSuccessTimes
        case 0x27: return [0x37] // SetAutoShutdownTime
        case 0x21: return [0x31] // SetDensity
        case 0x22: return [0x32] // SetPrintSpeed
        case 0x23: return [0x33] // SetLabelType
        case 0x26: return [0x36] // SetLanguageType
        case 0x2E: return [0x3E] // SetVolumeLevel
        case 0x2F: return [0x3F] // SetAntiSetter
        case 0x13: return [0x14] // SetPageSize
        case 0x1E: return [0x1E, 0x1F] // SetReversePrinterFeedOrMarginTop
        case 0x58: return [0x68] // SoundSettings
        case 0x0B: return [0x0C] // AntiFake
        case 0x70: return [0x71] // GetVolumeLevel
        case 0x5A: return [0x6A] // PrintTestPage
        case 0xF5: return [0xF6] // StartFirmwareUpgrade
        case 0x86: return [0xD3] // PrinterCheckLine
        case 0x11: return [0x11] // SetCurrentTimeFormat
        case 0x12: return [0x12] // GetCurrentTimeFormatOrTemplateInfo
        case 0x07: return [0x08] // PrinterConfig2
        case 0x09: return [0x0A] // GetKeyFunction
        case 0x0D: return [0x0D] // GetPrintQuality
        case 0xA2: return [0xB2] // GetPrinterConfigurationWifi
        case 0x0F: return [0x0F] // TubeTypeAndWidth
        case 0x5C: return [0x6C] // HalfCut
        case 0x19: return [0x19] // GetPrinterUsage
        case 0x17: return [0x17] // GetTemplateHistory
        case 0x89: return [0x88] // GetCompress
        case 0xC3: return [0xC4] // GetPrinterFree
        case 0x2D: return [0x3D] // SetLabelMaterial
        case 0x0E: return [0x0E] // TubeSettings
        case 0xA6: return [0xB6] // Pause
        default: return nil
        }
    }
}

/// Sent with SetLabelType (LabelType in the reference).
public enum NiimbotLabelType: UInt8, Sendable, CaseIterable {
    case invalid = 0
    /// Default for most label printers.
    case withGaps = 1
    case black = 2
    case continuous = 3
    case perforated = 4
    case transparent = 5
    case pvcTag = 6
    case blackMarkGap = 10
    case heatShrinkTube = 11
}

/// Sent with PrinterInfo (PrinterInfoType in the reference).
public enum NiimbotPrinterInfoType: UInt8, Sendable {
    case density = 1
    case speed = 2
    case labelType = 3
    case language = 6
    case autoShutdownTime = 7
    case printerModelId = 8
    case softwareVersion = 9
    case batteryChargeLevel = 10
    case serialNumber = 11
    case hardwareVersion = 12
    case bluetoothAddress = 13
    case printMode = 14
    case area = 15
}

/// Sent with Heartbeat (HeartbeatType in the reference).
public enum NiimbotHeartbeatType: UInt8, Sendable {
    case advanced1 = 1
    case basic = 2
    case printerInfo = 3
    case advanced2 = 4
}

/// Sent with PrintStart (PageColorType in the reference). Only single colour is encoded here.
public enum NiimbotPageColor: UInt8, Sendable {
    case singleColor = 0
    case doubleColor = 1
    case singleColorAlt = 2
    case grayscale = 3
}

/// In_Connect status byte (ConnectResult in the reference). Unknown values are kept as-is.
public struct NiimbotConnectResult: RawRepresentable, Equatable, Hashable, Sendable, CustomStringConvertible {
    public var rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let disconnect: NiimbotConnectResult = NiimbotConnectResult(rawValue: 0)
    public static let connected: NiimbotConnectResult = NiimbotConnectResult(rawValue: 1)
    public static let connectedNew: NiimbotConnectResult = NiimbotConnectResult(rawValue: 2)
    public static let connectedV3: NiimbotConnectResult = NiimbotConnectResult(rawValue: 3)
    public static let firmwareErrors: NiimbotConnectResult = NiimbotConnectResult(rawValue: 90)

    public var description: String {
        switch rawValue {
        case 0: return "disconnect"
        case 1: return "connected"
        case 2: return "connectedNew"
        case 3: return "connectedV3"
        case 90: return "firmwareErrors"
        default: return "unknown(\(rawValue))"
        }
    }
}

/// In_PrintError codes (PrinterErrorCode in the reference). A struct so unknown codes survive.
public struct NiimbotPrinterErrorCode: RawRepresentable, Equatable, Hashable, Sendable, CustomStringConvertible {
    public var rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let coverOpen: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x01)
    /// No paper.
    public static let lackPaper: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x02)
    public static let lowBattery: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x03)
    public static let batteryException: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x04)
    public static let userCancel: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x05)
    public static let dataError: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x06)
    public static let overheat: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x07)
    public static let paperOutException: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x08)
    public static let printerBusy: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x09)
    public static let noPrinterHead: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x0A)
    public static let temperatureLow: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x0B)
    public static let printerHeadLoose: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x0C)
    public static let noRibbon: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x0D)
    public static let wrongRibbon: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x0E)
    public static let usedRibbon: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x0F)
    public static let wrongPaper: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x10)
    public static let setPaperFail: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x11)
    public static let setPrintModeFail: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x12)
    public static let setPrintDensityFail: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x13)
    public static let writeRfidFail: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x14)
    public static let setMarginFail: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x15)
    public static let communicationException: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x16)
    public static let disconnect: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x17)
    public static let canvasParameterError: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x18)
    public static let rotationParameterException: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x19)
    public static let jsonParameterException: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x1A)
    public static let b3sAbnormalPaperOutput: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x1B)
    public static let eCheckPaper: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x1C)
    public static let rfidTagNotWritten: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x1D)
    public static let setPrintDensityNoSupport: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x1E)
    public static let setPrintModeNoSupport: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x1F)
    public static let setPrintLabelMaterialError: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x20)
    public static let setPrintLabelMaterialNoSupport: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x21)
    public static let notSupportWrittenRfid: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x22)
    public static let illegalPage: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x32)
    public static let illegalRibbonPage: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x33)
    public static let receiveDataTimeout: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x34)
    public static let nonDedicatedRibbon: NiimbotPrinterErrorCode = NiimbotPrinterErrorCode(rawValue: 0x35)

    /// Reference enum name, e.g. "coverOpen", or "unknown(0x42)".
    public var name: String {
        switch rawValue {
        case 0x01: return "coverOpen"
        case 0x02: return "lackPaper"
        case 0x03: return "lowBattery"
        case 0x04: return "batteryException"
        case 0x05: return "userCancel"
        case 0x06: return "dataError"
        case 0x07: return "overheat"
        case 0x08: return "paperOutException"
        case 0x09: return "printerBusy"
        case 0x0A: return "noPrinterHead"
        case 0x0B: return "temperatureLow"
        case 0x0C: return "printerHeadLoose"
        case 0x0D: return "noRibbon"
        case 0x0E: return "wrongRibbon"
        case 0x0F: return "usedRibbon"
        case 0x10: return "wrongPaper"
        case 0x11: return "setPaperFail"
        case 0x12: return "setPrintModeFail"
        case 0x13: return "setPrintDensityFail"
        case 0x14: return "writeRfidFail"
        case 0x15: return "setMarginFail"
        case 0x16: return "communicationException"
        case 0x17: return "disconnect"
        case 0x18: return "canvasParameterError"
        case 0x19: return "rotationParameterException"
        case 0x1A: return "jsonParameterException"
        case 0x1B: return "b3sAbnormalPaperOutput"
        case 0x1C: return "eCheckPaper"
        case 0x1D: return "rfidTagNotWritten"
        case 0x1E: return "setPrintDensityNoSupport"
        case 0x1F: return "setPrintModeNoSupport"
        case 0x20: return "setPrintLabelMaterialError"
        case 0x21: return "setPrintLabelMaterialNoSupport"
        case 0x22: return "notSupportWrittenRfid"
        case 0x32: return "illegalPage"
        case 0x33: return "illegalRibbonPage"
        case 0x34: return "receiveDataTimeout"
        case 0x35: return "nonDedicatedRibbon"
        default: return "unknown(0x" + NiimbotHex.byte(rawValue) + ")"
        }
    }

    public var description: String {
        return name + " (\(rawValue))"
    }
}

/// "Black pixel count" section mode for bitmap row packets (countsMode in the reference).
public enum NiimbotPixelCountMode: Sendable {
    /// Split when the row fits the print head, else total.
    case auto
    case split
    case total
}

/// Result of `NiimbotPacketBuilder.countPixelsForBitmapPacket`.
public struct NiimbotPixelCount: Equatable, Sendable {
    public var total: Int
    /// The three bytes written into the packet.
    public var parts: [UInt8]

    public init(total: Int, parts: [UInt8]) {
        self.total = total
        self.parts = parts
    }
}

/// Packet builders mirroring the reference PacketGenerator (only what the print flow needs).
/// Every builder validates its arguments and throws `NiimbotError` instead of producing a frame
/// that would overflow a u16 field, the repeat byte or the 255-byte payload limit.
public enum NiimbotPacketBuilder {
    // MARK: Helpers

    /// Big-endian u16, as Utils.u16ToBytes.
    public static func u16(_ value: Int) throws -> [UInt8] {
        if value < 0 || value > 0xFFFF {
            throw NiimbotError.invalidArgument("\(value) does not fit in u16")
        }
        return [UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }

    private static func u8(_ value: Int, _ what: String) throws -> UInt8 {
        if value < 0 || value > 0xFF {
            throw NiimbotError.invalidArgument("\(what) \(value) does not fit in u8")
        }
        return UInt8(value)
    }

    private static func make(_ command: UInt8, _ data: [UInt8]) throws -> NiimbotPacket {
        let packet: NiimbotPacket = NiimbotPacket(command: command, data: data)
        try packet.validate()
        return packet
    }

    // MARK: Session / info

    public static func connect() -> NiimbotPacket {
        return NiimbotPacket(command: NiimbotCommand.connect, data: [1])
    }

    public static func printerStatusData() -> NiimbotPacket {
        return NiimbotPacket(command: NiimbotCommand.printerStatusData, data: [1])
    }

    public static func printerInfo(_ type: NiimbotPrinterInfoType) -> NiimbotPacket {
        return NiimbotPacket(command: NiimbotCommand.printerInfo, data: [type.rawValue])
    }

    public static func heartbeat(_ type: NiimbotHeartbeatType) -> NiimbotPacket {
        return NiimbotPacket(command: NiimbotCommand.heartbeat, data: [type.rawValue])
    }

    // MARK: Print setup

    public static func setDensity(_ value: Int) throws -> NiimbotPacket {
        return try make(NiimbotCommand.setDensity, [u8(value, "density")])
    }

    public static func setLabelType(_ value: NiimbotLabelType) -> NiimbotPacket {
        return NiimbotPacket(command: NiimbotCommand.setLabelType, data: [value.rawValue])
    }

    /// D110 task.
    public static func printStart1b() -> NiimbotPacket {
        return NiimbotPacket(command: NiimbotCommand.printStart, data: [1])
    }

    /// B1 task: `[total u16, 0, 0, 0, 0, pageColor]`.
    public static func printStart7b(totalPages: Int, pageColor: NiimbotPageColor = .singleColor) throws -> NiimbotPacket {
        var data: [UInt8] = try u16(totalPages)
        data.append(contentsOf: [0x00, 0x00, 0x00, 0x00, pageColor.rawValue])
        return try make(NiimbotCommand.printStart, data)
    }

    /// D110M V4 task: `[total u16, 0, 0, 0, 0, pageColor, speed, someFlag]`.
    public static func printStart9b(
        totalPages: Int,
        pageColor: NiimbotPageColor = .singleColor,
        speed: UInt8 = 0,
        someFlag: Bool = false
    ) throws -> NiimbotPacket {
        var data: [UInt8] = try u16(totalPages)
        data.append(contentsOf: [0x00, 0x00, 0x00, 0x00, pageColor.rawValue, speed, someFlag ? 0x01 : 0x00])
        return try make(NiimbotCommand.printStart, data)
    }

    public static func printStatus() -> NiimbotPacket {
        return NiimbotPacket(command: NiimbotCommand.printStatus, data: [1])
    }

    public static func printEnd() -> NiimbotPacket {
        return NiimbotPacket(command: NiimbotCommand.printEnd, data: [1])
    }

    public static func pageStart() -> NiimbotPacket {
        return NiimbotPacket(command: NiimbotCommand.pageStart, data: [1])
    }

    public static func pageEnd() -> NiimbotPacket {
        return NiimbotPacket(command: NiimbotCommand.pageEnd, data: [1])
    }

    public static func printClear() -> NiimbotPacket {
        return NiimbotPacket(command: NiimbotCommand.printClear, data: [1])
    }

    /// D110 task: `[rows u16, cols u16]`.
    public static func setPageSize4b(rows: Int, cols: Int) throws -> NiimbotPacket {
        var data: [UInt8] = try u16(rows)
        data.append(contentsOf: try u16(cols))
        return try make(NiimbotCommand.setPageSize, data)
    }

    /// B1 task: `[rows u16, cols u16, copies u16]`.
    public static func setPageSize6b(rows: Int, cols: Int, copies: Int) throws -> NiimbotPacket {
        var data: [UInt8] = try u16(rows)
        data.append(contentsOf: try u16(cols))
        data.append(contentsOf: try u16(copies))
        return try make(NiimbotCommand.setPageSize, data)
    }

    /// D110M V4 task: `[rows u16, cols u16, copies u16, cutHeight u16, cutType, 0x00, sendAll, partHeight u16]`
    /// (the optional 32-byte "local template data id" is not supported).
    public static func setPageSize13b(
        rows: Int,
        cols: Int,
        copies: Int,
        cutHeight: Int = 0,
        cutType: UInt8 = 0,
        sendAll: UInt8 = 0,
        partHeight: Int = 0
    ) throws -> NiimbotPacket {
        var data: [UInt8] = try u16(rows)
        data.append(contentsOf: try u16(cols))
        data.append(contentsOf: try u16(copies))
        data.append(contentsOf: try u16(cutHeight))
        data.append(cutType)
        data.append(0x00)
        data.append(sendAll)
        data.append(contentsOf: try u16(partHeight))
        return try make(NiimbotCommand.setPageSize, data)
    }

    public static func setPrintQuantity(_ quantity: Int) throws -> NiimbotPacket {
        return try make(NiimbotCommand.printQuantity, try u16(quantity))
    }

    // MARK: Rows

    /// `[row u16, repeats]`; repeats must be 1...255.
    public static func printEmptyRow(row: Int, repeatCount: Int) throws -> NiimbotPacket {
        var data: [UInt8] = try u16(row)
        data.append(try repeatByte(repeatCount))
        return try make(NiimbotCommand.printEmptyRow, data)
    }

    /// `[row u16, counts(3), repeats, rowData...]`.
    public static func printBitmapRow(
        row: Int,
        repeatCount: Int,
        data rowData: [UInt8],
        printheadPixels: Int,
        countsMode: NiimbotPixelCountMode = .auto
    ) throws -> NiimbotPacket {
        let counts: NiimbotPixelCount = countPixelsForBitmapPacket(rowData, printheadPixels: printheadPixels, mode: countsMode)
        var data: [UInt8] = try u16(row)
        data.append(contentsOf: counts.parts)
        data.append(try repeatByte(repeatCount))
        data.append(contentsOf: rowData)
        return try make(NiimbotCommand.printBitmapRow, data)
    }

    /// `[row u16, counts(3), repeats, pixelIndex u16...]`. The printer powers off with > 6 indexes,
    /// so this throws if the row has more than 6 black pixels.
    /// Example from the reference: `5555 83 0e 007e 000400 01 0027 0028 0029 002a fa aaaa`.
    public static func printBitmapRowIndexed(
        row: Int,
        repeatCount: Int,
        data rowData: [UInt8],
        printheadPixels: Int,
        countsMode: NiimbotPixelCountMode = .auto
    ) throws -> NiimbotPacket {
        let counts: NiimbotPixelCount = countPixelsForBitmapPacket(rowData, printheadPixels: printheadPixels, mode: countsMode)
        if counts.total > 6 {
            throw NiimbotError.invalidArgument("black pixel count > 6 (\(counts.total)) in indexed row")
        }
        var data: [UInt8] = try u16(row)
        data.append(contentsOf: counts.parts)
        data.append(try repeatByte(repeatCount))
        data.append(contentsOf: indexPixels(rowData))
        return try make(NiimbotCommand.printBitmapRowIndexed, data)
    }

    private static func repeatByte(_ repeatCount: Int) throws -> UInt8 {
        if repeatCount < 1 || repeatCount > 255 {
            throw NiimbotError.invalidArgument("repeat count \(repeatCount) outside 1...255")
        }
        return UInt8(repeatCount)
    }

    /// Packets for one encoder run. Runs longer than 255 rows are split into several packets
    /// (row number advanced by each chunk). Indexed rows are used when the run's
    /// `blackPixelCount` <= 6 (and the data really holds <= 6 black pixels).
    public static func rowPackets(
        for run: NiimbotImageRow,
        printheadPixels: Int,
        countsMode: NiimbotPixelCountMode = .auto
    ) throws -> [NiimbotPacket] {
        if run.repeatCount < 1 {
            throw NiimbotError.invalidArgument("row run at \(run.rowNumber) has repeat count \(run.repeatCount)")
        }
        var packets: [NiimbotPacket] = []
        var row: Int = run.rowNumber
        var remaining: Int = run.repeatCount

        switch run.kind {
        case .void:
            while remaining > 0 {
                let count: Int = min(255, remaining)
                packets.append(try printEmptyRow(row: row, repeatCount: count))
                row += count
                remaining -= count
            }
        case .pixels:
            guard let rowData = run.data else {
                throw NiimbotError.invalidArgument("pixel row run at \(run.rowNumber) has no data")
            }
            let indexed: Bool = run.blackPixelCount <= 6
                && countPixelsForBitmapPacket(rowData, printheadPixels: 0, mode: .total).total <= 6
            while remaining > 0 {
                let count: Int = min(255, remaining)
                if indexed {
                    packets.append(try printBitmapRowIndexed(
                        row: row, repeatCount: count, data: rowData,
                        printheadPixels: printheadPixels, countsMode: countsMode))
                } else {
                    packets.append(try printBitmapRow(
                        row: row, repeatCount: count, data: rowData,
                        printheadPixels: printheadPixels, countsMode: countsMode))
                }
                row += count
                remaining -= count
            }
        }
        return packets
    }

    /// All row packets for a page, in order (writeImageDataSingleColor in the reference).
    public static func imagePackets(
        for image: NiimbotEncodedImage,
        printheadPixels: Int,
        countsMode: NiimbotPixelCountMode = .auto
    ) throws -> [NiimbotPacket] {
        var packets: [NiimbotPacket] = []
        for run in image.rowRuns {
            packets.append(contentsOf: try rowPackets(for: run, printheadPixels: printheadPixels, countsMode: countsMode))
        }
        return packets
    }

    // MARK: Pixel counting

    /// Port of Utils.countPixelsForBitmapPacket.
    ///
    /// Split mode: the row is cut into three chunks of `printheadPixels / 8 / 3` bytes and the set
    /// bits of each chunk are counted (each part truncated to a byte, as Uint8Array does). Only
    /// possible when the row fits in three chunks.
    ///
    /// Total mode (quirk kept from the reference): parts are `[0, totalLow, totalHigh]`.
    public static func countPixelsForBitmapPacket(
        _ buffer: [UInt8],
        printheadPixels: Int,
        mode: NiimbotPixelCountMode = .auto
    ) -> NiimbotPixelCount {
        let chunkSize: Int = max(0, printheadPixels) / 8 / 3
        var split: Bool = buffer.count <= chunkSize * 3

        switch mode {
        case .total:
            split = false
        case .split:
            // The reference only warns when the row does not fit; `split` keeps the auto value.
            if buffer.count <= chunkSize * 3 {
                split = true
            }
        case .auto:
            break
        }

        var total: Int = 0
        var parts: [Int] = [0, 0, 0]

        for byteIndex in 0..<buffer.count {
            let value: UInt8 = buffer[byteIndex]
            if value == 0 {
                continue
            }
            let bits: Int = value.nonzeroBitCount
            total += bits
            if split && chunkSize > 0 {
                let chunkIndex: Int = byteIndex / chunkSize
                if chunkIndex <= 2 {
                    parts[chunkIndex] += bits
                }
            }
        }

        if split {
            return NiimbotPixelCount(
                total: total,
                parts: [
                    UInt8(truncatingIfNeeded: parts[0]),
                    UInt8(truncatingIfNeeded: parts[1]),
                    UInt8(truncatingIfNeeded: parts[2]),
                ])
        }

        // u16ToBytes gives [high, low]; the reference then writes [0, low, high].
        let high: UInt8 = UInt8(truncatingIfNeeded: total >> 8)
        let low: UInt8 = UInt8(truncatingIfNeeded: total)
        return NiimbotPixelCount(total: total, parts: [0, low, high])
    }

    /// Port of ImageEncoder.indexPixels: big-endian u16 index of every set bit, MSB of byte 0 first.
    public static func indexPixels(_ data: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        for bytePos in 0..<data.count {
            let value: UInt8 = data[bytePos]
            if value == 0 {
                continue
            }
            for bitPos in 0..<8 {
                let mask: UInt8 = UInt8(0x80) >> UInt8(bitPos)
                if value & mask != 0 {
                    let index: Int = bytePos * 8 + bitPos
                    result.append(UInt8((index >> 8) & 0xFF))
                    result.append(UInt8(index & 0xFF))
                }
            }
        }
        return result
    }
}
