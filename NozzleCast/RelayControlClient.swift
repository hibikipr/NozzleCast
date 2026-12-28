import Foundation
import os
import NozzleCastShared

/// Routes print-job controls (`pause`, `resume`, `stop`) through the user's `nozzlecast-relay`
/// (`GET /control/status`, `POST /control/:printerID/:action`) when the relay has an optional
/// control bridge configured (e.g. `control-sidecar` on Tower). This keeps Bambu Lab printers in
/// Cloud Mode (preserving Bambu Handy) without requiring Developer LAN mode for job controls.
nonisolated enum RelayControlClient {
    enum Action: String, Codable, Hashable, Sendable {
        case pause
        case resume
        case stop
    }

    struct ControlledPrinter: Codable, Equatable, Sendable {
        var id: String
        var name: String
        var serial: String?
    }

    struct Status: Equatable, Sendable {
        var enabled: Bool
        var reachable: Bool
        var actions: Set<Action>
        var printers: [ControlledPrinter]

        static let disabled = Status(enabled: false, reachable: false, actions: [], printers: [])

        func actions(forPrinterName name: String, serial: String?) -> Set<Action> {
            guard enabled, reachable else { return [] }
            let normalizedName = PrintActivityAttributes.normalizedID(name)
            let normalizedSerial = serial.flatMap { value -> String? in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : PrintActivityAttributes.normalizedID(trimmed)
            }
            let matches = printers.contains { entry in
                if PrintActivityAttributes.normalizedID(entry.id) == normalizedName { return true }
                if PrintActivityAttributes.normalizedID(entry.name) == normalizedName { return true }
                if let normalizedSerial,
                   let entrySerial = entry.serial?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !entrySerial.isEmpty,
                   PrintActivityAttributes.normalizedID(entrySerial) == normalizedSerial {
                    return true
                }
                return false
            }
            return matches ? actions : []
        }
    }

    struct ControlError: LocalizedError, Equatable {
        var message: String
        var errorDescription: String? { message }
    }

    private struct StatusDTO: Decodable {
        var enabled: Bool
        var reachable: Bool
        var actions: [String]?
        var printers: [ControlledPrinter]?
    }

    private struct ErrorDTO: Decodable {
        var error: String
    }

    /// Queries the relay's optional control bridge capability status.
    /// Returns `.disabled` when no relay is configured or the relay predates `/control/status` (404),
    /// and `nil` when the relay couldn't be asked or returned an unreadable response.
    static func status(
        configProvider: @Sendable () -> RelayConfigStore.Config? = RelayConfigStore.load,
        session: URLSession = .shared
    ) async -> Status? {
        guard let config = configProvider() else { return .disabled }
        let url = config.url.appendingPathComponent("control").appendingPathComponent("status")
        var request = URLRequest(url: url)
        request.setValue("Bearer \(config.authSecret)", forHTTPHeaderField: "Authorization")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15

        do {
            let (data, response) = try await session.data(for: request)
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200?:
                guard let dto = try? JSONDecoder().decode(StatusDTO.self, from: data) else {
                    AppLog.network.error("relay control status: unreadable 200 response")
                    return nil
                }
                let parsedActions = Set((dto.actions ?? []).compactMap { Action(rawValue: $0.lowercased()) })
                return Status(
                    enabled: dto.enabled,
                    reachable: dto.reachable,
                    actions: parsedActions,
                    printers: dto.printers ?? []
                )
            case 404?:
                return .disabled
            default:
                return nil
            }
        } catch {
            AppLog.network.error("relay control status failed: \(String(describing: error), privacy: .private)")
            return nil
        }
    }

    /// Sends a `pause`, `resume`, or `stop` command through the relay.
    static func send(
        _ action: Action,
        printerName: String,
        configProvider: @Sendable () -> RelayConfigStore.Config? = RelayConfigStore.load,
        session: URLSession = .shared
    ) async throws {
        guard let config = configProvider() else {
            throw ControlError(message: String(localized: "Relay is not configured."))
        }
        let normalizedPrinterID = PrintActivityAttributes.normalizedID(printerName)
        let url = config.url
            .appendingPathComponent("control")
            .appendingPathComponent(normalizedPrinterID)
            .appendingPathComponent(action.rawValue)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(config.authSecret)", forHTTPHeaderField: "Authorization")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 55

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200...299).contains(status) else {
            if let dto = try? JSONDecoder().decode(ErrorDTO.self, from: data),
               !dto.error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw ControlError(message: dto.error)
            }
            throw ControlError(message: String(localized: "Relay answered HTTP \(status)"))
        }
    }
}
