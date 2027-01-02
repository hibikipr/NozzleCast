import Foundation

/// The user's answer to "How did it come out?" for a finished print — Bambuddy's post-print
/// outcome confirmation (its #1898). Separate from whether the printer *finished*: a print can
/// complete without errors and still be a reject (warped, stringy, a layer shift).
enum PrintVerdict: String, Equatable {
    case good, reject
}

/// A job waiting in (or currently running from) Bambuddy's print queue.
struct QueuedPrint: Identifiable, Equatable {
    enum Status: Equatable { case pending, printing }

    enum Thumbnail: Equatable {
        case archive(Int)
        case libraryFile(Int)
    }

    var id: String
    var bambuddyID: Int
    var name: String
    /// Local printer ID (`bb-<n>`) when the job is pinned to one printer; nil for a job queued for
    /// any printer of a model.
    var printerID: String?
    /// The pinned printer's name, or "Any <model>" for a model-targeted job.
    var destination: String
    var status: Status
    var position: Int
    /// Waits for someone to press Start instead of dispatching when the printer frees up.
    var isStaged: Bool
    var scheduledAt: Date?
    /// Bambuddy's explanation for a pending job that can't go yet (wrong filament loaded, printer
    /// busy, …).
    var waitingReason: String?
    var estimatedDuration: TimeInterval?
    var filamentGrams: Double?
    var filamentType: String?
    var filamentColorHex: String?
    var thumbnail: Thumbnail?
    /// A tag the user gave the job in Bambuddy, such as an order number.
    var label: String?

    /// A pending job that is not staged but waits only because a spool is too short (Bambuddy's
    /// "Loaded filament first" setting, #3587). It has no Start, but it can be released with
    /// "Print Anyway", which asks the same insufficient-filament question as a staged one (#3659).
    var waitsForShortFilament: Bool {
        status == .pending && !isStaged && Self.isShortFilamentWait(waitingReason)
    }

    /// Whether a `waiting_reason` says a spool is too short, as Bambuddy's queue page reads it
    /// (`isShortFilamentWaitingReason`): a "Waiting for filament: " part naming "(needs more
    /// filament)", "(20 g left, needs 300 g)" or "(needs 300 g)". A filament that isn't loaded
    /// at all reads "PLA #FFFFFF" and is not one.
    static func isShortFilamentWait(_ reason: String?) -> Bool {
        guard let reason, !reason.isEmpty else { return false }
        let short = #"\(needs more filament\)|\(\d+ g left, needs \d+ g\)|\(needs \d+ g\)"#
        return reason.components(separatedBy: " | ").contains { part in
            part.contains("Waiting for filament: ") && part.range(of: short, options: .regularExpression) != nil
        }
    }
}

/// A queue job of any status, as the History screen opens it from "Queue job #N". Unlike `QueuedPrint`
/// (only what is still to come) this includes finished, failed, skipped and cancelled jobs.
struct QueueJob: Identifiable, Equatable {
    enum Status: Equatable {
        case pending, printing, completed, failed, skipped, cancelled, other(String)

        init(_ raw: String) {
            switch raw.lowercased() {
            case "pending": self = .pending
            case "printing": self = .printing
            case "completed": self = .completed
            case "failed": self = .failed
            case "skipped": self = .skipped
            case "cancelled", "canceled": self = .cancelled
            default: self = .other(raw)
            }
        }
    }

    var id: Int
    var name: String
    var destination: String
    var status: Status
    var label: String?
    var createdBy: String?
    var startedAt: Date?
    var finishedAt: Date?
    var errorMessage: String?
    var duration: TimeInterval?
    var filamentGrams: Double?
    var filamentType: String?
    var filamentColorHex: String?
    var thumbnail: QueuedPrint.Thumbnail?
}

/// What opening a queue job found. A job deleted from the queue, or one the caller may not see, is a
/// normal outcome, not an error.
enum QueueJobLookup: Equatable {
    case found(QueueJob)
    case gone
    case failed(String)
}

/// One run in Bambuddy's print history. Reprints of the same file are separate records sharing an
/// `archiveID`.
struct PrintRecord: Identifiable, Equatable {
    enum Outcome: Equatable {
        case completed, failed, cancelled, other(String)

        init(_ raw: String) {
            switch raw.lowercased() {
            case "completed", "finished", "success": self = .completed
            case "failed", "error": self = .failed
            case "cancelled", "canceled", "aborted", "stopped": self = .cancelled
            default: self = .other(raw)
            }
        }
    }

    var id: String
    var logID: Int
    var archiveID: Int?
    var name: String
    var printerID: String?
    var printerName: String?
    var outcome: Outcome
    var startedAt: Date?
    var finishedAt: Date?
    var duration: TimeInterval?
    var filamentGrams: Double?
    var filamentType: String?
    var filamentColorHex: String?
    var cost: Double?
    var failureReason: String?
    var verdict: PrintVerdict?
    /// Whether "How did it come out?" can be answered for this record. Bambuddy 1.3.0+ keeps a
    /// verdict on each print of an archive; before that it stored one on the archive and copied it
    /// to the archive's *latest* run only, so an older run of a reprinted file couldn't carry its
    /// own. A print that failed or was cancelled already says how it came out.
    var acceptsVerdict: Bool
    /// The queue job that started this print (Bambuddy 1.4.1+), nil when it wasn't queued or the server
    /// doesn't say.
    var queueJobID: Int? = nil
    /// Whether Bambuddy recorded a timelapse video for this print run.
    var hasTimelapse: Bool = false
    /// 1-indexed plate inside a multi-plate 3MF file (when known).
    var plateID: Int? = nil
    /// Whether the backing archive has a downloadable 3MF file (`file_size > 0`), or `nil` when unknown.
    var hasFile: Bool? = nil

    /// Offers Reprint whenever an archive ID exists and the server hasn't reported the file missing.
    var canReprint: Bool { archiveID != nil && hasFile != false }

    /// How long after finishing a print still asks "How did it come out?" up front. Older
    /// unanswered prints can still be rated (long-press in History), they just don't nag — a
    /// server with hundreds of prints from before the feature existed would otherwise ask about
    /// every one of them.
    static let verdictPromptWindow: TimeInterval = 7 * 24 * 60 * 60

    /// Finished recently, can take a verdict, and nobody has given one.
    var isAwaitingVerdict: Bool {
        guard acceptsVerdict, verdict == nil, let finishedAt else { return false }
        return Date().timeIntervalSince(finishedAt) < Self.verdictPromptWindow
    }
}

// MARK: - Queue To Do (Bambuddy 1.4+)

struct QueueTodoJob: Identifiable, Equatable, Sendable {
    var id: Int
    var name: String
    var canStart: Bool
}

struct QueueTodoFilament: Identifiable, Equatable, Sendable {
    var type: String
    var colorHex: String?
    var colorName: String?
    var noStock: Bool
    var nozzle: Int?
    var isShort: Bool
    var requiredGrams: Double?

    var id: String { "\(type)|\(colorHex ?? "")|\(nozzle ?? -1)|\(isShort)" }
}

struct QueueTodoEntry: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case plateClear
        case plateChangerEmpty
        case noSDCard
        case loadFilament
        case startStaged
        case sensorInterlock
        case powerOnFailed
        case lastPrintFailed
        case restoreFile
        case other(String)

        init(_ raw: String) {
            switch raw.lowercased() {
            case "plate_clear": self = .plateClear
            case "plate_changer_empty": self = .plateChangerEmpty
            case "no_sd_card": self = .noSDCard
            case "load_filament": self = .loadFilament
            case "start_staged": self = .startStaged
            case "sensor_interlock": self = .sensorInterlock
            case "power_on_failed": self = .powerOnFailed
            case "last_print_failed": self = .lastPrintFailed
            case "restore_file": self = .restoreFile
            default: self = .other(raw)
            }
        }

        var rawKey: String {
            switch self {
            case .plateClear: "plate_clear"
            case .plateChangerEmpty: "plate_changer_empty"
            case .noSDCard: "no_sd_card"
            case .loadFilament: "load_filament"
            case .startStaged: "start_staged"
            case .sensorInterlock: "sensor_interlock"
            case .powerOnFailed: "power_on_failed"
            case .lastPrintFailed: "last_print_failed"
            case .restoreFile: "restore_file"
            case .other(let raw): raw
            }
        }

        var title: String {
            switch self {
            case .plateClear: String(localized: "Clear build plate", comment: "Queue To Do item title")
            case .plateChangerEmpty: String(localized: "Refill plate changer", comment: "Queue To Do item title")
            case .noSDCard: String(localized: "Insert SD card", comment: "Queue To Do item title")
            case .loadFilament: String(localized: "Load filament", comment: "Queue To Do item title")
            case .startStaged: String(localized: "Start staged job", comment: "Queue To Do item title")
            case .sensorInterlock: String(localized: "Check printer interlock", comment: "Queue To Do item title")
            case .powerOnFailed: String(localized: "Smart plug power-on failed", comment: "Queue To Do item title")
            case .lastPrintFailed: String(localized: "Previous print failed", comment: "Queue To Do item title")
            case .restoreFile: String(localized: "Restore missing file", comment: "Queue To Do item title")
            case .other(let raw): raw.replacingOccurrences(of: "_", with: " ").capitalized
            }
        }

        var symbol: String {
            switch self {
            case .plateClear: "checkmark.square"
            case .plateChangerEmpty: "square.stack.3d.up"
            case .noSDCard: "sdcard"
            case .loadFilament: "circle.dotted"
            case .startStaged: "hand.raised.fill"
            case .sensorInterlock: "exclamationmark.shield"
            case .powerOnFailed: "bolt.slash"
            case .lastPrintFailed: "exclamationmark.triangle.fill"
            case .restoreFile: "arrow.uturn.backward.circle"
            case .other: "wrench.and.screwdriver"
            }
        }

        var isWarning: Bool {
            switch self {
            case .noSDCard, .sensorInterlock, .powerOnFailed, .lastPrintFailed, .restoreFile: true
            default: false
            }
        }
    }

    var kind: Kind
    var jobs: [QueueTodoJob]
    var filaments: [QueueTodoFilament]
    var detail: String?

    var id: String {
        let jobIDs = jobs.map { String($0.id) }.joined(separator: ",")
        return "\(kind.rawKey)|\(jobIDs)"
    }
}

struct QueueTodoGroup: Identifiable, Equatable, Sendable {
    /// Local printer ID (`bb-<n>`) when pinned to one printer.
    var printerID: String?
    var printerName: String
    var targetModel: String?
    var entries: [QueueTodoEntry]

    var id: String {
        printerID ?? "model-\(targetModel ?? printerName)"
    }
}

// MARK: - Library & Projects

nonisolated struct LibraryFolder: Identifiable, Equatable, Sendable {
    var id: Int
    var name: String
    var parentID: Int?
    var projectID: Int?
    var projectName: String?
    var isExternal: Bool = false
    var isReadOnly: Bool = false
    var fileCount: Int = 0
    var children: [LibraryFolder] = []

    nonisolated static func flatten(_ tree: [LibraryFolder], depth: Int = 0) -> [(folder: LibraryFolder, depth: Int)] {
        var result: [(folder: LibraryFolder, depth: Int)] = []
        for folder in tree {
            result.append((folder, depth))
            if !folder.children.isEmpty {
                result.append(contentsOf: flatten(folder.children, depth: depth + 1))
            }
        }
        return result
    }

    nonisolated static func find(id: Int, in tree: [LibraryFolder]) -> LibraryFolder? {
        for folder in tree {
            if folder.id == id { return folder }
            if let nested = find(id: id, in: folder.children) { return nested }
        }
        return nil
    }
}

nonisolated struct LibraryFile: Identifiable, Equatable, Sendable {
    var id: Int
    var folderID: Int?
    var filename: String
    var fileType: String
    var fileSize: Int
    var printCount: Int = 0
    var printName: String?
    var printTimeSeconds: Int?
    var filamentUsedGrams: Double?
    var slicedForModel: String?
    var clearsPlate: Bool = false
    var externalURL: String?
    var thumbnailPath: String?

    var displayName: String {
        if let printName, !printName.isEmpty { return printName }
        return filename
    }

    var isPrintable: Bool {
        let type = fileType.lowercased()
        let lower = filename.lowercased()
        if type == "gcode" || type == "3mf" || type == "gcode.3mf" {
            return true
        }
        return lower.hasSuffix(".gcode") || lower.hasSuffix(".3mf")
    }

    var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(fileSize), countStyle: .file)
    }

    var formattedDuration: String? {
        guard let seconds = printTimeSeconds, seconds > 0 else { return nil }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        return "\(max(minutes, 1))m"
    }

    var formattedGrams: String? {
        guard let grams = filamentUsedGrams, grams > 0 else { return nil }
        if grams >= 1000 {
            return String(format: "%.1f kg", grams / 1000)
        }
        return String(format: "%.0f g", grams)
    }
}

nonisolated struct BambuddyProject: Identifiable, Equatable, Sendable {
    var id: Int
    var name: String
    var description: String?
    var colorHex: String?
    var status: String
    var targetCount: Int?
    var completedCount: Int = 0
    var failedCount: Int = 0
    var queueCount: Int = 0
    var archiveCount: Int = 0
    var progressPercent: Double?
    var parentID: Int?
    var childCount: Int = 0
    var url: String?

    var effectiveProgress: Double? {
        if let progressPercent { return min(max(progressPercent / 100.0, 0), 1) }
        if let target = targetCount, target > 0 { return min(max(Double(completedCount) / Double(target), 0), 1) }
        return nil
    }
}
