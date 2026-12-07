import Foundation

/// One archived print of a printer, as the server lists it (newest first).
public struct ArchiveCoverCandidate: Equatable, Sendable {
    public var id: Int
    /// The archive's print name or file name.
    public var name: String
    public var hasThumbnail: Bool

    public init(id: Int, name: String, hasThumbnail: Bool) {
        self.id = id
        self.name = name
        self.hasThumbnail = hasThumbnail
    }
}

/// Picks the archive whose slicer thumbnail stands in as a cover for a printer that has no 3MF
/// cover (PrintBuddy's Klipper, Prusa and other non-Bambu providers: `/printers/{id}/cover` is
/// 404 there, but the server saves the slicer's thumbnail on the print's archive).
public enum ArchiveCoverMatcher {
    /// `candidates` newest first. With a job name, only an archive of that same file counts — a
    /// wrong picture on a running print is worse than none. Without one (an idle printer), the
    /// newest archive that has a thumbnail, i.e. its last print.
    public static func pick(_ candidates: [ArchiveCoverCandidate], jobName: String?) -> Int? {
        let withThumbnail = candidates.filter(\.hasThumbnail)
        let job = normalized(jobName ?? "")
        guard !job.isEmpty else { return withThumbnail.first?.id }
        return withThumbnail.first { normalized($0.name) == job }?.id
            ?? withThumbnail.first { let name = normalized($0.name); return name.count >= 4 && (name.contains(job) || job.contains(name)) }?.id
    }

    /// Lowercased, without a path or the `.gcode` / `.3mf` / `.bgcode` suffixes a file name carries.
    static func normalized(_ name: String) -> String {
        var value = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let slash = value.lastIndex(of: "/") { value = String(value[value.index(after: slash)...]) }
        var stripped = true
        while stripped {
            stripped = false
            for suffix in [".3mf", ".gcode", ".bgcode", ".gco"] where value.hasSuffix(suffix) {
                value.removeLast(suffix.count)
                stripped = true
            }
        }
        return value
    }
}
