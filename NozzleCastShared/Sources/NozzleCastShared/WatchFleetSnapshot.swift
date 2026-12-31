import Foundation

/// Non-secret fleet snapshot shared between the iPhone app, Apple Watch app, and Watch
/// complications via WatchConnectivity `applicationContext` and the App Group container.
/// Never stores server URLs, API keys, or relay credentials.
public struct WatchPrinterSnapshot: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var model: String
    public var stateRaw: String
    public var jobName: String?
    /// 0...1 while printing or paused, nil otherwise.
    public var progress: Double?
    public var remainingSeconds: Int?
    public var estimatedEndAt: Date?
    public var layerCurrent: Int?
    public var layerTotal: Int?
    public var nozzleTemp: Int?
    public var bedTemp: Int?
    public var chamberLightOn: Bool
    public var awaitingPlateClear: Bool
    public var hasAlert: Bool
    public var alertIsError: Bool
    /// True when Developer LAN mode is on OR relay print control is active on the iPhone.
    public var canControlPrint: Bool
    public var canToggleLight: Bool

    public init(
        id: String,
        name: String,
        model: String,
        stateRaw: String,
        jobName: String? = nil,
        progress: Double? = nil,
        remainingSeconds: Int? = nil,
        estimatedEndAt: Date? = nil,
        layerCurrent: Int? = nil,
        layerTotal: Int? = nil,
        nozzleTemp: Int? = nil,
        bedTemp: Int? = nil,
        chamberLightOn: Bool = false,
        awaitingPlateClear: Bool = false,
        hasAlert: Bool = false,
        alertIsError: Bool = false,
        canControlPrint: Bool = false,
        canToggleLight: Bool = true
    ) {
        self.id = id
        self.name = name
        self.model = model
        self.stateRaw = stateRaw
        self.jobName = jobName
        self.progress = progress
        self.remainingSeconds = remainingSeconds
        self.estimatedEndAt = estimatedEndAt
        self.layerCurrent = layerCurrent
        self.layerTotal = layerTotal
        self.nozzleTemp = nozzleTemp
        self.bedTemp = bedTemp
        self.chamberLightOn = chamberLightOn
        self.awaitingPlateClear = awaitingPlateClear
        self.hasAlert = hasAlert
        self.alertIsError = alertIsError
        self.canControlPrint = canControlPrint
        self.canToggleLight = canToggleLight
    }

    public var isPrinting: Bool { stateRaw == "printing" }
    public var isPaused: Bool { stateRaw == "paused" }
    public var isActive: Bool { isPrinting || isPaused }
}

public struct WatchFleetSnapshot: Codable, Equatable, Sendable {
    public var capturedAt: Date
    public var printers: [WatchPrinterSnapshot]
    public var todoCount: Int
    public var queuedCount: Int

    public init(
        capturedAt: Date = Date(),
        printers: [WatchPrinterSnapshot],
        todoCount: Int = 0,
        queuedCount: Int = 0
    ) {
        self.capturedAt = capturedAt
        self.printers = printers
        self.todoCount = todoCount
        self.queuedCount = queuedCount
    }

    /// Picks the highest-priority printer for a complication: active alert, printing, paused, then first.
    public var primaryPrinter: WatchPrinterSnapshot? {
        printers.first(where: { $0.hasAlert })
            ?? printers.first(where: { $0.isPrinting })
            ?? printers.first(where: { $0.isPaused })
            ?? printers.first
    }
}

public struct WatchActionCommand: Codable, Equatable, Sendable {
    public enum Action: String, Codable, Sendable {
        case pause
        case resume
        case toggleLight
        case clearPlate
        case refresh
    }

    public var action: Action
    public var printerID: String

    public init(action: Action, printerID: String) {
        self.action = action
        self.printerID = printerID
    }
}

public enum WatchSnapshotStore {
    public static let appGroupID = "group.com.victormanuel.NozzleCast"
    public static let fileName = "watch-fleet-snapshot.json"
    public static let contextKey = "fleetSnapshot"

    public static func fileURL() -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appendingPathComponent(fileName)
    }

    public static func encode(_ snapshot: WatchFleetSnapshot) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(snapshot)
    }

    public static func decode(_ data: Data) -> WatchFleetSnapshot? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WatchFleetSnapshot.self, from: data)
    }

    @discardableResult
    public static func save(_ snapshot: WatchFleetSnapshot) -> Bool {
        guard let url = fileURL(), let data = encode(snapshot) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    public static func load() -> WatchFleetSnapshot? {
        guard let url = fileURL(), let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }
}
