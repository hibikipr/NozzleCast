import Foundation

/// Pure helpers for the CoreBluetooth transport in the app target, here so they are tested under
/// plain `swift test`. The service table follows `ble.ts` in the reference web driver
/// khromov/supvan-katasymbol-printer-web-ui (MIT), which follows the Supvan Android apps' BLEUtils.
public enum KatasymbolBLE {
    public struct Service: Equatable, Sendable {
        public let service: String
        public let write: String
        public let notify: String
    }

    /// The vendor services the Supvan apps know, in the order they are tried. The T50/T80 and E10
    /// use the first, the E12 the last (FEE7: one characteristic, FEC1, that notifies and takes
    /// writes). The apps take whichever an E11 offers first, and which one that is is unconfirmed.
    /// FEE7 is a common generic service, so it goes last.
    public static let services: [Service] = [
        Service(service: "0000E0FF-3C17-D293-8E48-14FE2E4DA212", write: "FFE9", notify: "FFE1"),
        Service(service: "A002", write: "C302", notify: "C305"),
        Service(service: "FF00", write: "FF02", notify: "FF01"),
        Service(service: "18F0", write: "2AF1", notify: "2AF0"),
        Service(service: "FEE7", write: "FEC1", notify: "FEC1"),
    ]

    /// Standard services that never carry print data (generic access, device information, battery...).
    public static let ignoredServices: Set<String> = ["1800", "1801", "180A", "180F"]

    /// Bluetooth names start with `T0` (for example `T0138A…`).
    public static let namePrefixes: [String] = ["T0"]

    /// Whether an advertised name looks like a KATASYMBOL / Supvan label printer.
    public static func looksLikeKatasymbol(name: String?) -> Bool {
        guard let name = name?.trimmingCharacters(in: .whitespaces).uppercased(), !name.isEmpty else { return false }
        if name.contains("KATASYMBOL") || name.contains("SUPVAN") { return true }
        return namePrefixes.contains { name.hasPrefix($0) }
    }
}
