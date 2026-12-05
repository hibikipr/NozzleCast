import Foundation

// Pure helpers for the CoreBluetooth transport in the app target. They live here so they are
// unit-tested under plain `swift test`. Model names and the service UUID come from niimbluelib
// (MultiMote, MIT, https://github.com/MultiMote/niimbluelib): src/printer_models.ts and
// src/client/bluetooth_impl.ts.

/// Thrown by a `NiimbotLink.receive(timeout:)` implementation when nothing arrived in time.
/// The session turns it into `NiimbotError.timeout(command:)` for the request it was waiting on.
public struct NiimbotLinkTimeout: Error, Equatable, Sendable {
    public init() {}
}

public enum NiimbotBLE {
    /// GATT service the NIIMBOT data characteristic lives in.
    public static let serviceUUID: String = "E7810A71-73AE-499D-8C15-FAA9AEF0C3F2"

    /// Advertised names start with the model name (for example "D110_M-<serial>"). Not every
    /// printer advertises the service UUID, so scanning also matches on these.
    public static let modelNamePrefixes: [String] = [
        "B11", "B16", "B18", "B2", "B203", "B21", "B3", "B31", "B32", "B3S", "B4", "B50", "BETTY",
        "C1", "D101", "D11", "D110", "D41", "D61", "DXX", "EP1C", "EP2M", "EP3M", "ET10", "FUST",
        "H1", "HI_D110", "HI_NB_D11", "JC_M90", "JCB3S", "K2", "K3", "K4", "M2", "M3", "MP3K",
        "N1", "P1", "P18", "S1", "S3", "S6", "T2S", "T6", "T7", "T8", "TP2M", "Z401",
    ]

    /// Whether an advertised local name looks like a NIIMBOT printer.
    public static func looksLikeNiimbot(name: String?) -> Bool {
        guard let name = name?.trimmingCharacters(in: .whitespaces).uppercased(), !name.isEmpty else {
            return false
        }
        for prefix in modelNamePrefixes where name.hasPrefix(prefix) {
            return true
        }
        return false
    }

    /// Splits `bytes` into pieces of at most `maxLength` bytes, in order. CoreBluetooth truncates a
    /// write-without-response longer than the link's maximum write length, so a frame has to be
    /// cut up before it is written. `maxLength` below 1 is treated as 20, the minimum ATT payload.
    public static func chunks(of bytes: [UInt8], maxLength: Int) -> [[UInt8]] {
        let size: Int = maxLength < 1 ? 20 : maxLength
        var result: [[UInt8]] = []
        var offset: Int = 0
        while offset < bytes.count {
            let end: Int = min(offset + size, bytes.count)
            result.append(Array(bytes[offset..<end]))
            offset = end
        }
        return result
    }
}
