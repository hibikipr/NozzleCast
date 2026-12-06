import Foundation

/// The link a printed spool label's QR code carries (`nozzlecast://spool/<id>`), and the parser
/// that recognises it again: from the system Camera (via `onOpenURL`) or from the app's own
/// scanner, which must not send it to a filament database lookup as if it were a barcode.
public enum SpoolDeepLink {
    private static let prefix = "nozzlecast://spool/"

    /// Same encoding as the app's `SpoolLabelContent.spoolDeepLink`: alphanumerics and `-._~`
    /// kept, everything else percent-encoded, so an id can't add a path component.
    public static func url(spoolID: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return prefix + (spoolID.addingPercentEncoding(withAllowedCharacters: allowed) ?? spoolID)
    }

    /// The spool id in a scanned payload, or nil when it isn't a spool link (an EAN, an https
    /// link, another `nozzlecast://` host). The scheme and host match case-insensitively; the id
    /// is the first path component, percent-decoded. Parsed by hand rather than with `URL`, whose
    /// `pathComponents` would split an encoded `%2F` inside the id.
    public static func spoolID(from payload: String) -> String? {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > prefix.count,
              trimmed.prefix(prefix.count).lowercased() == prefix else { return nil }
        let rest = trimmed.dropFirst(prefix.count)
        let raw = rest.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        guard !raw.isEmpty, let id = String(raw).removingPercentEncoding, !id.isEmpty else { return nil }
        return id
    }

    /// The number Bambuddy shows for a spool ("bb-214" -> "214"), for "Spool #214". Nil for
    /// ids that don't come from Bambuddy (demo data).
    public static func displayNumber(spoolID: String) -> String? {
        guard spoolID.hasPrefix("bb-") else { return nil }
        let number = spoolID.dropFirst(3)
        guard !number.isEmpty, number.allSatisfy(\.isNumber) else { return nil }
        return String(number)
    }
}
