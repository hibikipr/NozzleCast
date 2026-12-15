import Foundation

/// A log of what the label printer code did, kept on disk across launches so a tester can share it
/// after something went wrong. TestFlight feedback carries a screenshot and a comment but no logs,
/// so this is how a printer that misbehaves on someone else's phone can be debugged.
///
/// It holds only print commands, the printer's replies, Bluetooth connection steps and the
/// names of nearby devices that look like label printers: no credentials, spool data or server
/// addresses. It is capped (the oldest lines are dropped) and excluded from backups.
nonisolated final class LabelPrinterLog: @unchecked Sendable {
    static let shared = LabelPrinterLog()

    private static let maxBytes = 256 * 1024
    private static let keepBytes = 160 * 1024

    private let queue = DispatchQueue(label: "com.victormanuel.NozzleCast.label-printer-log")
    private let fileURL: URL
    private var approximateSize = 0
    private let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private init() {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        var directory = base.appendingPathComponent("LabelPrinter", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
        fileURL = directory.appendingPathComponent("debug-log.txt")
        approximateSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int) ?? 0
    }

    // MARK: - Writing

    /// Appends one timestamped line. Safe to call from any thread; lines keep the order of the calls.
    func append(_ line: String) {
        queue.async { self.write(line) }
    }

    /// Marks the start of a print or setup run, with the app, OS and phone model, so a shared log is
    /// self-explanatory.
    func beginRun(_ title: String) {
        queue.async {
            self.write("")
            self.write("=== \(title) ===")
            self.write(Self.environmentSummary())
        }
    }

    private func write(_ line: String) {
        let text = line.isEmpty ? "\n" : "\(formatter.string(from: Date())) \(line)\n"
        guard let data = text.data(using: .utf8) else { return }
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            _ = FileManager.default.createFile(atPath: fileURL.path, contents: nil)
            approximateSize = 0
        }
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            approximateSize += data.count
        }
        if approximateSize > Self.maxBytes { trim() }
    }

    /// Keeps the newest `keepBytes`, starting at a line boundary.
    private func trim() {
        guard let all = try? Data(contentsOf: fileURL), all.count > Self.keepBytes else { return }
        var tail = all.suffix(Self.keepBytes)
        if let newline = tail.firstIndex(of: 0x0A) { tail = tail[(newline + 1)...] }
        try? Data(tail).write(to: fileURL, options: .atomic)
        approximateSize = tail.count
    }

    // MARK: - Reading

    /// The log, newest part first dropped when it is longer than `limit` bytes.
    func text(limit: Int = 200 * 1024) -> String {
        queue.sync {
            guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else { return "" }
            var slice = data.suffix(limit)
            if data.count > limit, let newline = slice.firstIndex(of: 0x0A) { slice = slice[(newline + 1)...] }
            return String(decoding: slice, as: UTF8.self)
        }
    }

    var isEmpty: Bool {
        queue.sync { ((try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int) ?? 0) == 0 }
    }

    /// A text file to share: a header naming the app, OS and phone, then the whole log.
    func exportFile() -> URL? {
        let body = queue.sync { () -> String in
            guard let data = try? Data(contentsOf: fileURL) else { return "" }
            return String(decoding: data, as: UTF8.self)
        }
        let header = "NozzleCast label printer debug log\n\(Self.environmentSummary())\n\n"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("NozzleCast-label-printer-log.txt")
        do {
            try (header + body).write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    func clear() {
        queue.async {
            try? FileManager.default.removeItem(at: self.fileURL)
            self.approximateSize = 0
        }
    }

    // MARK: - Environment

    static func environmentSummary() -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return "NozzleCast \(version) (\(build)), \(ProcessInfo.processInfo.operatingSystemVersionString), \(model)"
    }
}
