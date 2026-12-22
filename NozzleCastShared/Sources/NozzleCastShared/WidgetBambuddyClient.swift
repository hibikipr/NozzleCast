import Foundation
import Security

/// Reads Bambuddy credentials from the shared Keychain access group (with default-group fallback
/// for unsigned simulator/test environments where `AppIdentifierPrefix` is unexpanded).
public struct WidgetBambuddyCredentials: Sendable, Equatable {
    public let baseURL: URL
    public let apiKey: String

    private static let sharedService = "com.victormanuel.NozzleCast"
    private static let legacyService = "com.noozlecast.bambuddy"
    private static let serverKey = "bambuddy.serverURL"
    private static let apiKeyKey = "bambuddy.apiKey"
    private static let sharedAccessGroupSuffix = "com.victormanuel.NozzleCast.shared"

    public init(baseURL: URL, apiKey: String) {
        self.baseURL = baseURL
        self.apiKey = apiKey
    }

    private static var sharedAccessGroup: String? {
        guard let prefix = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String,
              !prefix.isEmpty,
              !prefix.contains("$(")
        else { return nil }
        return prefix + sharedAccessGroupSuffix
    }

    public static func loadFromKeychain() -> WidgetBambuddyCredentials? {
        let accessGroup = sharedAccessGroup
        let rawURL = readKeychain(serverKey, service: sharedService, accessGroup: accessGroup)
            ?? readKeychain(serverKey, service: legacyService, accessGroup: nil)
        let rawKey = readKeychain(apiKeyKey, service: sharedService, accessGroup: accessGroup)
            ?? readKeychain(apiKeyKey, service: legacyService, accessGroup: nil)

        guard let rawURL, let rawKey else { return nil }
        let trimmedKey = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty, let url = normalizedServerURL(from: rawURL) else { return nil }
        return WidgetBambuddyCredentials(baseURL: url, apiKey: trimmedKey)
    }

    public static func normalizedServerURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var s = trimmed.contains("://") ? trimmed : "https://" + trimmed
        while s.hasSuffix("/") { s.removeLast() }
        guard var components = URLComponents(string: s),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty
        else { return nil }
        components.scheme = scheme
        return components.url
    }

    private static func readKeychain(_ key: String, service: String, accessGroup: String?) -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecMissingEntitlement, accessGroup != nil {
            return readKeychain(key, service: service, accessGroup: nil)
        }
        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8)
        else { return nil }
        return value
    }
}

/// Lightweight, Foundation-only Bambuddy API client used by the widget extension and Control
/// Center controls for in-place refreshes, chamber light toggles, and pause/resume actions.
public actor WidgetBambuddyClient {
    public static let shared = WidgetBambuddyClient()

    private struct PrinterDTO: Decodable, Sendable {
        var id: Int
        var name: String
    }

    private struct TemperaturesDTO: Decodable, Sendable {
        var bed: Double?
        var nozzle: Double?
        var nozzle2: Double?
    }

    private struct TrayDTO: Decodable, Sendable {
        var id: Int
        var trayColor: String?
        var trayType: String?
        var exists: Bool?
    }

    private struct AMSUnitDTO: Decodable, Sendable {
        var id: Int
        var tray: [TrayDTO]
        var isAmsHt: Bool?
        var amsType: Int?
    }

    private struct HMSErrorDTO: Decodable, Sendable {
        var severity: Int
        var fullCode: String
    }

    private struct QueuePreheatDTO: Decodable, Sendable {
        var stage: String?
    }

    private struct StatusDTO: Decodable, Sendable {
        var id: Int
        var name: String
        var connected: Bool
        var state: String
        var subtaskName: String?
        var progress: Double?
        var remainingTime: Int?
        var layerNum: Int?
        var totalLayers: Int?
        var temperatures: TemperaturesDTO?
        var ams: [AMSUnitDTO]?
        var developerMode: Bool?
        var hmsErrors: [HMSErrorDTO]?
        var chamberLight: Bool?
        var trayNow: Int?
        var stgCurName: String?
        var queuePreheat: QueuePreheatDTO?
    }

    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 10
            config.timeoutIntervalForResource = 12
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: config)
        }
    }

    @discardableResult
    public func refreshSnapshots(credentials: WidgetBambuddyCredentials? = nil, now: Date = .now) async throws -> Bool {
        guard let creds = credentials ?? WidgetBambuddyCredentials.loadFromKeychain() else {
            return false
        }

        let printers: [PrinterDTO] = try await get("/api/v1/printers/", credentials: creds)
        let statuses = await withTaskGroup(of: (Int, StatusDTO?).self) { group in
            for printer in printers {
                group.addTask {
                    let status: StatusDTO? = try? await self.get("/api/v1/printers/\(printer.id)/status", credentials: creds)
                    return (printer.id, status)
                }
            }
            var map: [Int: StatusDTO] = [:]
            for await (id, status) in group {
                if let status { map[id] = status }
            }
            return map
        }

        guard !statuses.isEmpty else { return false }

        let existingStatus = PrintStatusWidgetStore.load()
        let existingAMS = AMSWidgetStore.load()

        let updatedStatus = Self.mergePrintStatus(printers: printers.map { ($0.id, $0.name) }, statuses: statuses, existing: existingStatus, now: now)
        PrintStatusWidgetStore.save(updatedStatus)

        let updatedAMS = Self.mergeAMS(printers: printers.map { ($0.id, $0.name) }, statuses: statuses, existing: existingAMS)
        if !updatedAMS.isEmpty {
            AMSWidgetStore.save(updatedAMS)
        }
        return true
    }

    public func setChamberLight(printerID: Int, on: Bool, credentials: WidgetBambuddyCredentials? = nil) async throws {
        guard let creds = credentials ?? WidgetBambuddyCredentials.loadFromKeychain() else { return }
        _ = try await send(
            "/api/v1/printers/\(printerID)/chamber-light",
            method: "POST",
            query: [URLQueryItem(name: "on", value: on ? "true" : "false")],
            credentials: creds
        )
        var snapshots = PrintStatusWidgetStore.load()
        if let idx = snapshots.firstIndex(where: { $0.bambuddyPrinterID == printerID }) {
            snapshots[idx].lightOn = on
            PrintStatusWidgetStore.save(snapshots)
        }
    }

    public func setPrintPaused(printerID: Int, pause: Bool, credentials: WidgetBambuddyCredentials? = nil) async throws {
        guard let creds = credentials ?? WidgetBambuddyCredentials.loadFromKeychain() else { return }
        let path = pause ? "/api/v1/printers/\(printerID)/print/pause" : "/api/v1/printers/\(printerID)/print/resume"
        _ = try await send(path, method: "POST", credentials: creds)
        var snapshots = PrintStatusWidgetStore.load()
        if let idx = snapshots.firstIndex(where: { $0.bambuddyPrinterID == printerID }) {
            snapshots[idx].stateLabel = pause ? "Paused" : "Printing"
            if pause {
                snapshots[idx].estimatedEndAt = nil
            }
            PrintStatusWidgetStore.save(snapshots)
        }
    }

    // MARK: - HTTP

    private func get<T: Decodable>(_ path: String, credentials: WidgetBambuddyCredentials) async throws -> T {
        let data = try await send(path, method: "GET", credentials: credentials)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }

    private func send(
        _ path: String,
        method: String,
        query: [URLQueryItem] = [],
        credentials: WidgetBambuddyCredentials
    ) async throws -> Data {
        guard var components = URLComponents(url: credentials.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw URLError(.badURL)
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw URLError(.badURL) }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 10
        req.setValue("Bearer \(credentials.apiKey)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 421 {
            let fresh = URLSession(configuration: .ephemeral)
            defer { fresh.finishTasksAndInvalidate() }
            let (data2, response2) = try await fresh.data(for: req)
            guard let http2 = response2 as? HTTPURLResponse, (200..<300).contains(http2.statusCode) else {
                throw URLError(.badServerResponse)
            }
            return data2
        }
        guard (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    // MARK: - Snapshot merging

    private static func mapState(_ status: StatusDTO) -> (label: String, isActive: Bool, isOffline: Bool) {
        guard status.connected else { return ("Offline", false, true) }
        switch status.state.uppercased() {
        case "RUNNING", "PRINTING", "PREPARE", "SLICING":
            return ("Printing", true, false)
        case "PAUSE", "PAUSED":
            return ("Paused", true, false)
        case "FINISH", "FINISHED", "COMPLETE":
            return ("Complete", false, false)
        case "FAILED", "ERROR":
            return ("Failed", false, false)
        default:
            return ("Idle", false, false)
        }
    }

    private static func mergePrintStatus(
        printers: [(id: Int, name: String)],
        statuses: [Int: StatusDTO],
        existing: [PrintStatusSnapshot],
        now: Date
    ) -> [PrintStatusSnapshot] {
        let existingByID = Dictionary(existing.map { ($0.printerID, $0) }, uniquingKeysWith: { first, _ in first })
        return printers.map { printer in
            let normalizedID = PrinterAMSSnapshot.normalizedID(printer.name)
            let previous = existingByID[normalizedID]
            guard let status = statuses[printer.id] else {
                return previous ?? PrintStatusSnapshot(
                    printerID: normalizedID,
                    printerName: printer.name,
                    stateLabel: "Offline",
                    isActive: false,
                    bambuddyPrinterID: printer.id,
                    isOffline: true
                )
            }

            let stateInfo = mapState(status)
            let progress = min(max((status.progress ?? 0) / 100.0, 0), 1)
            let isPrinting = stateInfo.label == "Printing"
            let rawRemainingSeconds = status.remainingTime.map { TimeInterval($0) * 60 }
            let estimatedEndAt: Date? = (isPrinting && (rawRemainingSeconds ?? 0) > 0)
                ? now.addingTimeInterval(rawRemainingSeconds!)
                : nil

            let qualifyingHMS = (status.hmsErrors ?? []).filter { error in
                let code = error.fullCode.replacingOccurrences(of: "_", with: "").uppercased()
                if status.developerMode == false && code == "0500050000010007" { return false }
                return error.severity == 1 || error.severity == 2
            }
            let issueSeverity: String? = qualifyingHMS.contains { $0.severity == 1 }
                ? "error"
                : (qualifyingHMS.isEmpty ? nil : "warning")
            let issueCount = qualifyingHMS.isEmpty ? nil : qualifyingHMS.count

            let stageDetail: String? = {
                guard let name = status.stgCurName?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !name.isEmpty,
                      name.caseInsensitiveCompare(stateInfo.label) != .orderedSame
                else { return nil }
                return name
            }()

            let preheatStage: String? = {
                guard !stateInfo.isActive, let stage = status.queuePreheat?.stage else { return nil }
                return stage == "soak" ? "soak" : "preheat"
            }()

            let startedAt = previous?.isActive == true && stateInfo.isActive
                ? (previous?.startedAt ?? now)
                : now

            return PrintStatusSnapshot(
                printerID: normalizedID,
                printerName: printer.name,
                stateLabel: stateInfo.label,
                isActive: stateInfo.isActive,
                progress: progress,
                jobName: status.subtaskName ?? previous?.jobName,
                startedAt: startedAt,
                estimatedEndAt: estimatedEndAt,
                currentLayer: status.layerNum,
                totalLayers: status.totalLayers,
                nozzleTempC: status.temperatures?.nozzle.map { Int($0.rounded()) },
                rightNozzleTempC: status.temperatures?.nozzle2.map { Int($0.rounded()) },
                bedTempC: status.temperatures?.bed.map { Int($0.rounded()) },
                issueSeverity: issueSeverity,
                issueCount: issueCount,
                stageDetail: stageDetail,
                lastJobName: stateInfo.isActive ? nil : (previous?.lastJobName ?? status.subtaskName),
                finishedAt: stateInfo.isActive ? nil : previous?.finishedAt,
                lastOutcome: stateInfo.isActive ? nil : previous?.lastOutcome,
                queuePreheatStage: preheatStage,
                bambuddyPrinterID: printer.id,
                isOffline: stateInfo.isOffline,
                lightOn: status.chamberLight ?? previous?.lightOn,
                lacksDeveloperMode: status.developerMode.map { !$0 } ?? previous?.lacksDeveloperMode
            )
        }
    }

    private static func mergeAMS(
        printers: [(id: Int, name: String)],
        statuses: [Int: StatusDTO],
        existing: [PrinterAMSSnapshot]
    ) -> [PrinterAMSSnapshot] {
        let existingByID = Dictionary(existing.map { ($0.resolvedPrinterID, $0) }, uniquingKeysWith: { first, _ in first })
        return printers.compactMap { printer in
            let normalizedID = PrinterAMSSnapshot.normalizedID(printer.name)
            let previous = existingByID[normalizedID]
            guard let status = statuses[printer.id] else { return previous }
            guard let units = status.ams, !units.isEmpty else { return previous }

            let stateInfo = mapState(status)
            let isPrinting = stateInfo.label == "Printing"
            var regularIndex = 0
            let mergedUnits: [AMSUnitSnapshot] = units.enumerated().map { unitPos, unit in
                let isRack = unit.amsType == 6 || unit.amsType == 7
                let isHT = unit.isAmsHt == true
                if !isHT && !isRack { regularIndex += 1 }
                let previousUnit = previous?.amsUnits.indices.contains(unitPos) == true
                    ? previous?.amsUnits[unitPos]
                    : nil
                let fallbackName: String = {
                    if isRack { return unit.amsType == 7 ? "AMS 3P" : "AMS 3H" }
                    return isHT ? "AMS-HT" : "AMS \(regularIndex)"
                }()
                let trays: [AMSTraySnapshot] = unit.tray.enumerated().map { trayPos, tray in
                    let globalID = isHT ? unit.id : (unit.id * 4 + tray.id)
                    let isFeeding = status.trayNow != nil && status.trayNow == globalID
                    let rawHex: String? = tray.trayColor.map { raw in
                        let clean = raw.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                        return "#" + String(clean.prefix(6))
                    }
                    let isEmpty = tray.exists == false || (rawHex == nil && (tray.trayType?.isEmpty ?? true))
                    if !isEmpty,
                       let prevTray = previousUnit?.trays.indices.contains(trayPos) == true ? previousUnit?.trays[trayPos] : nil,
                       let prevHex = prevTray.colorHex,
                       let rawHex,
                       prevHex.caseInsensitiveCompare(rawHex) == .orderedSame {
                        var copy = prevTray
                        copy.isFeeding = isFeeding
                        if copy.materialLabel == nil { copy.materialLabel = tray.trayType }
                        return copy
                    }
                    if isEmpty {
                        return AMSTraySnapshot(colorHex: nil, materialLabel: nil)
                    }
                    return AMSTraySnapshot(colorHex: rawHex, materialLabel: tray.trayType, isFeeding: isFeeding)
                }
                return AMSUnitSnapshot(
                    displayName: previousUnit?.displayName ?? fallbackName,
                    isHighTemp: isHT,
                    isRack: isRack,
                    trays: trays
                )
            }
            return PrinterAMSSnapshot(
                printerID: normalizedID,
                printerName: printer.name,
                stateLabel: stateInfo.label,
                isPrinting: isPrinting,
                amsUnits: mergedUnits
            )
        }
    }
}
