import os
import Foundation

// MARK: - DTOs (snake_case JSON decoded via .convertFromSnakeCase)

nonisolated struct BambuddyAuthMeDTO: Codable, Sendable {
    var username: String
    var permissions: [String]
}

nonisolated struct BambuddyPrinterDTO: Codable, Sendable {
    var id: Int
    var name: String
    var model: String
    var serialNumber: String? = nil
    /// PrintBuddy's printer provider ("bambu", "moonraker", "prusalink", ...). Bambuddy doesn't
    /// send it, and nil means a Bambu printer.
    var provider: String?
}

nonisolated struct BambuddyTemperaturesDTO: Codable, Sendable {
    var bed: Double?
    var bedTarget: Double?
    var nozzle: Double?
    var nozzleTarget: Double?
    /// Right nozzle's reading on a dual-nozzle printer (Bambuddy's `nozzle_2`/`nozzle_2_target`).
    var nozzle2: Double?
    var nozzle2Target: Double?
    var chamber: Double?
    var chamberTarget: Double?
}

nonisolated struct BambuddyTrayDTO: Codable, Sendable {
    var id: Int
    var trayColor: String?
    var trayType: String?
    var traySubBrands: String?
    var remain: Int?
    var exists: Bool?
}

nonisolated struct BambuddyAMSUnitDTO: Codable, Sendable {
    var id: Int
    var tray: [BambuddyTrayDTO]
    var isAmsHt: Bool?
    var humidity: Int?
    var temp: Double?
    /// 0 when idle; any other value means the unit is actively running a drying cycle.
    var dryStatus: Int?
    var dryTargetTemp: Int?
    var dryFilament: String?
    /// Bambu Studio's AMS type (`ams_type`; 6 is the H3C's AMS 3H, 7 the P3C's AMS 3P). Absent
    /// from Bambuddy versions before the P3C.
    var amsType: Int?
}

nonisolated struct BambuddyHMSErrorDTO: Codable, Sendable {
    var severity: Int
    var fullCode: String
    var description: String?
}

nonisolated struct BambuddyNozzleDTO: Codable, Sendable {
    var nozzleType: String
    var nozzleDiameter: String
}

/// One tool of a multi-tool Klipper printer (PrintBuddy's `tool_slots`, e.g. a Snapmaker U1). Every
/// field is optional: the server builds them from whatever sensors the machine has.
nonisolated struct BambuddyToolSlotDTO: Codable, Sendable {
    var id: Int
    var extruder: String?
    var nozzleDiameter: String?
    var active: Bool?
    var filamentPresent: Bool?
    var docked: Bool?
    var pathPresent: Bool?
}

/// An archived print as `GET /archives/` lists it, newest first — only what choosing its thumbnail needs.
nonisolated struct BambuddyArchiveSummaryDTO: Codable, Sendable {
    var id: Int
    var filename: String?
    var printName: String?
    var thumbnailPath: String?
    var fileSize: Int?
}

nonisolated struct BambuddyNozzleRackSlotDTO: Codable, Sendable {
    var id: Int
    var nozzleDiameter: String
    var maxTemp: Int
    var serialNumber: String
    var filamentColor: String
}

nonisolated struct BambuddyStatusDTO: Codable, Sendable {
    var id: Int
    var name: String
    var connected: Bool
    var state: String
    var subtaskName: String?
    var progress: Double?
    var remainingTime: Int?
    var layerNum: Int?
    var totalLayers: Int?
    var temperatures: BambuddyTemperaturesDTO?
    var ams: [BambuddyAMSUnitDTO]?
    /// Spool bays fed directly rather than through an AMS (fixed ids 254/255 = left/right nozzle).
    var vtTray: [BambuddyTrayDTO]?
    var wifiSignal: Int?
    var doorOpen: Bool?
    var firmwareVersion: String?
    /// The printer's Developer LAN mode: true = on, false = off, nil = not reported. With it off,
    /// Bambu firmware rejects print-control commands (pause/resume/stop, homing) over LAN, while
    /// reads, the camera and the chamber light keep working.
    var developerMode: Bool?
    var hmsErrors: [BambuddyHMSErrorDTO]?
    var nozzles: [BambuddyNozzleDTO]?
    var nozzleRack: [BambuddyNozzleRackSlotDTO]?
    /// PrintBuddy only, and only for a Klipper machine with more than one extruder.
    var toolSlots: [BambuddyToolSlotDTO]?
    /// AMS/HT unit id (as a string key) -> "A" (left nozzle) or "B" (right nozzle).
    var amsSwitchInlet: [String: String]?
    var coolingFanSpeed: Int?
    var bigFan1Speed: Int?
    var bigFan2Speed: Int?
    var chamberLight: Bool?
    var awaitingPlateClear: Bool?
    /// The AMS slot currently feeding, as Bambu's global tray id: `ams_id * 4 + slot`, an AMS HT
    /// unit's own id (128+), 254+ for an external spool, 255 for none.
    var trayNow: Int?
    /// Human-readable name for the printer's current internal stage (Bambuddy's `stg_cur`
    /// resolved server-side), e.g. "Purifying the chamber air", "Heating chamber", "Cooling
    /// heatbed" — detail beyond the coarse RUNNING/PAUSE/FINISH `state`. In particular this is
    /// what's actually happening during the awkward window after a print reaches 100% but before
    /// `gcode_state` moves off RUNNING, where the printer is auto-running its post-print chamber
    /// purification. Nil when there's no derived stage worth naming (idle, or a plain "Printing"
    /// that would only repeat what `state` already says).
    var stgCurName: String?
    /// A queue job heating this printer before it is sent (Bambuddy 1.3.3); nil otherwise and on
    /// older servers. The printer itself still reports its last print as finished or idle.
    var queuePreheat: BambuddyQueuePreheatDTO?
    /// Current speed mode (1=Silent, 2=Standard, 3=Sport, 4=Ludicrous).
    var speedLevel: Int?
    /// Whether the current job allows skipping failed parts.
    var allowSkipParts: Bool?
    /// Number of printable objects on the active plate.
    var printableObjectsCount: Int?
}

nonisolated struct BambuddyPrintableObjectDTO: Codable, Sendable {
    var id: Int
    var name: String
    var x: Double?
    var y: Double?
    var skipped: Bool
}

nonisolated struct BambuddyPrintableObjectsResponseDTO: Codable, Sendable {
    var objects: [BambuddyPrintableObjectDTO]
    var total: Int
    var skippedCount: Int
    var isPrinting: Bool?
    var bboxAll: [Double]?
}

nonisolated struct BambuddySkipObjectsResponseDTO: Codable, Sendable {
    var success: Bool?
    var message: String?
    var skippedObjects: [Int]?
}

nonisolated struct BambuddyLibraryFolderDTO: Codable, Sendable {
    var id: Int
    var name: String
    var parentId: Int?
    var projectId: Int?
    var projectName: String?
    var isExternal: Bool?
    var externalReadonly: Bool?
    var fileCount: Int?
    var children: [BambuddyLibraryFolderDTO]?
}

nonisolated struct BambuddyLibraryFileDTO: Codable, Sendable {
    var id: Int
    var folderId: Int?
    var isExternal: Bool?
    var filename: String
    var fileType: String
    var fileSize: Int
    var thumbnailPath: String?
    var printCount: Int?
    var printName: String?
    var printTimeSeconds: Int?
    var filamentUsedGrams: Double?
    var slicedForModel: String?
    var clearsPlate: Bool?
    var externalUrl: String?
    var createdAt: String?
}

nonisolated struct BambuddyFileUploadDTO: Codable, Sendable {
    var id: Int
    var filename: String
    var fileType: String
    var fileSize: Int
    var duplicateOf: Int?
}

nonisolated struct BambuddyProjectSummaryDTO: Codable, Sendable {
    var id: Int
    var name: String
    var description: String?
    var color: String?
    var status: String
    var targetCount: Int?
    var completedCount: Int?
    var failedCount: Int?
    var queueCount: Int?
    var archiveCount: Int?
    var progressPercent: Double?
    var parentId: Int?
    var childCount: Int?
    var url: String?
}

nonisolated struct BambuddyMakerWorldInstanceDTO: Codable, Sendable, Identifiable {
    var id: Int?
    var profileId: Int?
    var title: String?
    var name: String?
    var prediction: Int?
    var weight: Double?

    var stableID: Int { profileId ?? id ?? 0 }
    var displayTitle: String {
        if let title, !title.isEmpty { return title }
        if let name, !name.isEmpty { return name }
        return "Profile \(stableID)"
    }
}

nonisolated struct BambuddyMakerWorldResolveDTO: Decodable, Sendable {
    private struct DesignSnippet: Decodable, Sendable {
        var title: String?
    }

    var modelId: Int
    var profileId: Int?
    var designTitle: String?
    var instances: [BambuddyMakerWorldInstanceDTO]
    var alreadyImportedLibraryIds: [Int]?

    enum CodingKeys: String, CodingKey {
        case modelId, profileId, design, instances, alreadyImportedLibraryIds
    }

    init(modelId: Int, profileId: Int?, designTitle: String?, instances: [BambuddyMakerWorldInstanceDTO], alreadyImportedLibraryIds: [Int]?) {
        self.modelId = modelId
        self.profileId = profileId
        self.designTitle = designTitle
        self.instances = instances
        self.alreadyImportedLibraryIds = alreadyImportedLibraryIds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        modelId = try container.decode(Int.self, forKey: .modelId)
        profileId = try container.decodeIfPresent(Int.self, forKey: .profileId)
        let design = try? container.decodeIfPresent(DesignSnippet.self, forKey: .design)
        designTitle = design?.title
        instances = (try? container.decode([BambuddyMakerWorldInstanceDTO].self, forKey: .instances)) ?? []
        alreadyImportedLibraryIds = try container.decodeIfPresent([Int].self, forKey: .alreadyImportedLibraryIds)
    }
}

nonisolated struct BambuddyMakerWorldImportDTO: Codable, Sendable {
    var libraryFileId: Int
    var filename: String
    var folderId: Int?
    var profileId: Int?
    var wasExisting: Bool
}

nonisolated struct BambuddyUIFlagsDTO: Codable, Sendable {
    var labelPrinterConfigured: Bool?
    var labelPrinterTape: String?
}

nonisolated struct BambuddyLabelRollSpec: Codable, Sendable, Equatable {
    var tape: String
    var lengthMm: Double
}

nonisolated struct BambuddyLabelPrintRequest: Encodable, Sendable {
    var spoolIds: [Int]
    var template: String
    var roll: BambuddyLabelRollSpec
    var monochrome: Bool
}

nonisolated struct BambuddyLabelPrintJobDTO: Codable, Sendable, Equatable {
    var jobId: String
    var state: String
    var printed: Int
    var total: Int
    var error: String?
}

/// Every field optional: a surprise in this nested object must never fail the whole status.
nonisolated struct BambuddyQueuePreheatDTO: Codable, Sendable {
    var queueItemId: Int?
    var jobName: String?
    /// "preheat", then "soak".
    var stage: String?
    var bedTarget: Int?
    var chamberTarget: Int?
    /// False when the printer has no chamber sensor, so its chamber temperature means nothing.
    var chamberMeasured: Bool?
    /// ISO 8601 with an offset; set once the soak has started.
    var soakEndsAt: String?
}

nonisolated struct BambuddyMaintenanceSummaryDTO: Codable, Sendable {
    var totalPrintHours: Double
    var dueCount: Int
    var warningCount: Int
    var maintenanceItems: [BambuddyMaintenanceItemDTO]?
}

/// One maintenance task on a printer, with Bambuddy's own due/warning verdict.
nonisolated struct BambuddyMaintenanceItemDTO: Codable, Sendable {
    var id: Int
    var maintenanceTypeName: String
    /// A lucide icon name from Bambuddy's web UI, e.g. "Droplet", "Flame".
    var maintenanceTypeIcon: String?
    var maintenanceTypeWikiUrl: String?
    var enabled: Bool
    /// The interval, in print hours — or in days when `intervalType` is "days".
    var intervalHours: Double
    /// "hours" (print hours) or "days" (calendar days).
    var intervalType: String
    var hoursSinceMaintenance: Double
    var hoursUntilDue: Double
    var daysSinceMaintenance: Double?
    var daysUntilDue: Double?
    var isDue: Bool
    var isWarning: Bool
    var lastPerformedAt: String?
}

nonisolated struct BambuddySmartPlugSummaryDTO: Codable, Sendable {
    var id: Int
    var name: String
}

nonisolated struct BambuddySmartPlugEnergyDTO: Codable, Sendable {
    var power: Double?
}

nonisolated struct BambuddySmartPlugStatusDTO: Codable, Sendable {
    var state: String?
    var reachable: Bool
    var energy: BambuddySmartPlugEnergyDTO?
}

/// Decodes any JSON value while discarding its content — used for `per_printer`, whose entry
/// shape isn't documented and isn't needed here; only which printer ids are present as keys
/// (currently-monitored printers) matters.
nonisolated struct BambuddyIgnoredValue: Codable, Sendable {
    init(from decoder: Decoder) throws {}
    func encode(to encoder: Encoder) throws {}
}

/// Bambuddy's integration with Obico, a self-hosted AI print-failure ("spaghetti") detection
/// service — optional and account-wide, not a native printer feature.
nonisolated struct BambuddyObicoStatusDTO: Codable, Sendable {
    var enabled: Bool
    /// Keyed by Bambuddy printer id (as a string) — presence of a key means that printer is
    /// currently being monitored.
    var perPrinter: [String: BambuddyIgnoredValue]
    var lastError: String?
}

nonisolated struct BambuddySpoolDTO: Codable, Sendable {
    var id: Int
    var material: String
    var subtype: String?
    var colorName: String?
    var rgba: String?
    var brand: String?
    var labelWeight: Int?
    var weightUsed: Double?
    var locationId: Int?
    var archivedAt: String?
    /// Free-text location. Spoolman mode's only location when Bambuddy couldn't match it to one
    /// of its own locations (`locationId` nil); unused in built-in mode.
    var storageLocation: String?
    /// True when `colorName` isn't a real color name but Bambuddy's stand-in: Spoolman has no
    /// color-name field, so its proxy copies the filament's name (e.g. "Matte Desert Tan") into
    /// it. Always false/absent in built-in mode.
    var colorNameIsSynthesized: Bool?
    var slicerFilament: String?
    var nozzleTempMin: Int?
    var nozzleTempMax: Int?
    var costPerKg: Double?
    var category: String?
    var note: String?
    /// Comma-separated hex stops, e.g. "EC984C,6CD4BC,A66EB9" — a dual/multi-color spool.
    var extraColors: String?
    /// Swatch finish, e.g. "silk", "sparkle", "matte", "translucent". Nil for a plain filament.
    var effectType: String?
    /// This spool's own low-stock alert level in percent; nil uses the server-wide
    /// `low_stock_threshold` setting. Spoolman spools never carry one.
    var lowStockThresholdPct: Int?
    /// The manufacturer's article/material number (Bambuddy 1.2.5.7).
    var materialNumber: String?
    var lastUsed: String?
    /// Where this spool can be bought (Bambuddy 1.2.5.7). Built-in inventory only — Spoolman
    /// mode keeps suppliers behind a separate per-spool endpoint.
    var suppliers: [BambuddySpoolSupplierDTO]?
    /// The NFC tag linked to this spool: a chip UID, and for a Bambu spool the tray UUID both of
    /// its tags share. Both nil for a spool with no tag.
    var tagUid: String?
    var trayUuid: String?
}

nonisolated struct BambuddySpoolSupplierDTO: Codable, Sendable {
    var supplierId: Int
    var supplierName: String
    var supplierArticleNumber: String?
    var quotedPricePerKg: Double?
    var isPurchaseSource: Bool?
}

/// One print's draw on a spool (`GET /inventory/spools/{id}/usage`).
nonisolated struct BambuddySpoolUsageDTO: Codable, Sendable {
    var id: Int
    var printerId: Int?
    var printName: String?
    var weightUsed: Double
    var percentUsed: Int?
    var status: String
    var cost: Double?
    var createdAt: String
}

/// A spool's K profile (pressure advance) for one hotend of one printer
/// (`GET /inventory/spools/{id}/k-profiles`). Built-in inventory only.
nonisolated struct BambuddySpoolKProfileDTO: Decodable, Sendable {
    var printerId: Int
    var extruder: Int?
    var nozzleDiameter: String?
    var nozzleType: String?
    var kValue: Double
    var name: String?
    var caliIdx: Int?
}

/// A spool's slicer preset for one printer model and nozzle size
/// (`GET /inventory/spools/{id}/filament-presets`). An empty `nozzleDiameter` means any nozzle of
/// that model.
nonisolated struct BambuddySpoolPresetDTO: Decodable, Sendable {
    var printerModel: String
    var nozzleDiameter: String?
    var slicerFilament: String?
    var slicerFilamentName: String?
}

/// The filament presets of a Bambu Cloud account (`GET /cloud/settings`; the other slots are ignored).
/// 401 when the server isn't signed in to Bambu Cloud.
nonisolated struct BambuddyCloudSettingsDTO: Decodable, Sendable {
    nonisolated struct Preset: Decodable, Sendable {
        var settingId: String
        var name: String
        var isCustom: Bool?
        var filamentId: String?
    }
    var filament: [Preset]?
}

/// Imported OrcaSlicer / Bambu Studio presets (`GET /local-presets/`; filament slot only).
nonisolated struct BambuddyLocalPresetsDTO: Decodable, Sendable {
    nonisolated struct Preset: Decodable, Sendable {
        var id: Int
        var name: String
    }
    var filament: [Preset]?
}

/// A row of Bambuddy's built-in filament table (`GET /cloud/builtin-filaments`).
nonisolated struct BambuddyBuiltinFilamentDTO: Decodable, Sendable {
    var filamentId: String
    var name: String
}

/// One row of `PUT /inventory/spools/{id}/filament-presets`, which replaces the spool's whole set.
nonisolated struct BambuddySpoolPresetWriteDTO: Encodable, Sendable {
    var printerModel: String
    var nozzleDiameter: String
    var slicerFilament: String?
    var slicerFilamentName: String?
}

/// An entry on Bambuddy's filament shopping list — a SKU to buy, not a spool.
nonisolated struct BambuddyShoppingListItemDTO: Codable, Sendable {
    var id: Int
    var material: String
    var subtype: String?
    var brand: String?
    var colorName: String?
    var quantitySpools: Int
    var note: String?
    /// pending, purchased, received.
    var status: String
    var purchasedAt: String?
    var addedAt: String?
}

nonisolated struct ShoppingListItemCreateBody: Codable, Sendable {
    var material: String
    var subtype: String?
    var brand: String?
    var colorName: String?
    var quantitySpools: Int
}

nonisolated private struct ShoppingListStatusBody: Codable, Sendable {
    var status: String
}

/// Partial update for a spool — only non-nil fields are sent, matching Bambuddy's PATCH
/// semantics (an omitted field leaves the existing value alone). Scoped to the fields
/// NozzleCast's edit screen actually exposes; Bambuddy's full SpoolUpdate schema has several
/// more (core_weight, weight_locked, low_stock_threshold_pct, location_id, tag/RFID fields) not
/// editable here yet.
nonisolated struct BambuddySpoolUpdateBody: Encodable, Sendable {
    var material: String?
    var subtype: String?
    var colorName: String?
    var rgba: String?
    var extraColors: String?
    /// The swatch's finish ("matte", "dual-color"…). An empty string clears it: Bambuddy reads a
    /// blank effect as none, and nil would leave the old one in place.
    var effectType: String?
    var brand: String?
    var labelWeight: Int?
    var slicerFilament: String?
    var nozzleTempMin: Int?
    var nozzleTempMax: Int?
    var costPerKg: Double?
    var category: String?
    var note: String?
}

nonisolated struct BambuddyAssignmentDTO: Codable, Sendable {
    var id: Int
    var spoolId: Int
    var printerId: Int
    var printerName: String?
    var amsId: Int
    var trayId: Int
    var spool: BambuddySpoolDTO?
}

nonisolated struct BambuddyLocationDTO: Codable, Sendable {
    var id: Int
    var name: String
    /// Parent location id for nested storage trees (Bambuddy 1.4.2+ / dev #4164).
    var parentId: Int? = nil
    /// Pre-formatted path such as `"Garage / Rack 1 / Shelf 2"`.
    var path: String? = nil
    var spoolCount: Int? = nil
    var maxSpools: Int? = nil
}

nonisolated struct BambuddyNotificationProviderConfigDTO: Codable, Sendable {
    var server: String?
    var topic: String?
    var authToken: String?
}

/// One configured notification destination (ntfy, Pushover, Discord, …) from Bambuddy's
/// `/api/v1/notifications/` endpoint. Only the fields NozzleCast needs are modeled — the
/// endpoint also returns ~35 `on_*` event-type flags and quiet-hours/digest settings we don't
/// use here (Bambuddy's server does its own event filtering before publishing to ntfy).
nonisolated struct BambuddyNotificationProviderDTO: Codable, Sendable {
    var id: Int
    var name: String
    var providerType: String
    var enabled: Bool
    var config: BambuddyNotificationProviderConfigDTO
}

/// Which inventory Bambuddy is serving: its own database, or Spoolman.
///
/// In Spoolman mode Bambuddy keeps the same spool format but serves it from a translating proxy
/// at `/api/v1/spoolman/inventory`, so spool reads and edits differ only by base path; slot
/// assignments are the one shape that differs (see `assignments()`, `assignSpool`, `unassign`).
/// Locations and the color catalog stay on the built-in routes in both modes — Bambuddy mirrors
/// Spoolman's locations into its own table and adds `location_id` to proxied spools.
nonisolated enum InventoryBackend: Equatable, Sendable {
    case builtIn
    case spoolman

    var basePath: String {
        switch self {
        case .builtIn: "/api/v1/inventory"
        case .spoolman: "/api/v1/spoolman/inventory"
        }
    }
}

/// `GET /api/v1/spoolman/status`. `enabled` is Bambuddy's "use Spoolman for inventory" switch;
/// `connected` is only evaluated while it's on.
nonisolated struct BambuddySpoolmanStatusDTO: Codable, Sendable {
    var enabled: Bool
    var connected: Bool
}

/// One row of `GET /api/v1/spoolman/inventory/slot-assignments/all` — Spoolman mode's
/// equivalent of `BambuddyAssignmentDTO`, keyed by the Spoolman spool id.
nonisolated private struct SpoolmanSlotAssignmentDTO: Codable, Sendable {
    var printerId: Int
    var printerName: String?
    var amsId: Int
    var trayId: Int
    var spoolmanSpoolId: Int
}

nonisolated private struct SpoolmanSlotAssignBody: Codable, Sendable {
    var spoolmanSpoolId: Int
    var printerId: Int
    var amsId: Int
    var trayId: Int
}

nonisolated enum InventoryBackendError: LocalizedError, Sendable {
    case unassignNeedsSpool

    var errorDescription: String? {
        String(localized: "That slot has no known spool to unassign.")
    }
}

nonisolated private struct AssignmentCreateBody: Codable, Sendable {
    var spoolId: Int
    var printerId: Int
    var amsId: Int
    var trayId: Int
}

nonisolated private struct SpoolCreateBody: Codable, Sendable {
    var material: String
    var colorName: String?
    var rgba: String?
    var brand: String?
    var labelWeight: Int
    // Only sent when set (synthesized Codable skips nil), so a plain add is the same request as
    // before. Spoolman mode takes subtype, core weight and the slicer profile, and ignores the rest.
    var subtype: String?
    var extraColors: String?
    var effectType: String?
    var coreWeight: Int?
    var coreWeightCatalogId: Int?
    var slicerFilament: String?
    var slicerFilamentName: String?
    var nozzleTempMin: Int?
    var nozzleTempMax: Int?
}

/// The spool fields a new spool can carry beyond the review form's material, colour, brand and
/// weight — what a decoded Bambu tag says (see `SpoolBuddyTagDataDTO.createExtras`).
nonisolated struct SpoolCreateExtras: Equatable, Sendable {
    /// RRGGBBAA to save instead of the form's colour with an opaque alpha: a tag's own colour,
    /// whose alpha says a translucent filament is translucent.
    var rgba: String?
    var subtype: String?
    var extraColors: String?
    var effectType: String?
    var coreWeight: Int?
    var coreWeightCatalogId: Int?
    var slicerFilament: String?
    var slicerFilamentName: String?
    var nozzleTempMin: Int?
    var nozzleTempMax: Int?
}

// MARK: - Notification log

/// One alert Bambuddy sent to one of its notification providers (ntfy, Pushover, Discord, email,
/// …) — `GET /notifications/logs`. The same alert sent to two providers is two rows.
nonisolated struct BambuddyNotificationLogDTO: Codable, Sendable {
    var id: Int
    var eventType: String
    var title: String
    var message: String
    var success: Bool
    var printerId: Int?
    var printerName: String?
    var createdAt: String
}

// MARK: - Print queue & history

/// One job in Bambuddy's print queue (`GET /queue/`). Only what the Queue screen shows; the
/// response carries much more (plate, calibration flags, AMS mapping, batch, …).
nonisolated struct BambuddyQueueItemDTO: Codable, Sendable {
    var id: Int
    var printerId: Int?
    var printerName: String?
    /// A job queued for "any printer of this model" rather than one printer.
    var targetModel: String?
    /// Other models of the same G-code family the job may also run on (Bambuddy 1.4.1, "Also print on").
    /// Absent on older servers.
    var extraTargetModels: [String]?
    var archiveId: Int?
    var libraryFileId: Int?
    var archiveName: String?
    var libraryFileName: String?
    var position: Int
    /// pending, printing, completed, failed, skipped, cancelled.
    var status: String
    /// Staged: waits for someone to press Start rather than dispatching when the printer frees up.
    var manualStart: Bool
    var scheduledTime: String?
    var waitingReason: String?
    var printTimeSeconds: Int?
    var filamentUsedGrams: Double?
    var filamentType: String?
    var filamentColor: String?
    var confirmOutcome: Bool?
    var errorMessage: String?
    /// An optional tag the user gave the job, such as an order number (Bambuddy 1.3.3).
    var label: String?
    var startedAt: String?
    var completedAt: String?
    /// Who queued the job, when the server has users.
    var createdByUsername: String?
}

/// One row of Bambuddy's print log (`GET /print-log/`) — a single run of a print. Reprints of the
/// same file are separate rows sharing an `archiveId`.
nonisolated struct BambuddyPrintLogEntryDTO: Codable, Sendable {
    var id: Int
    var archiveId: Int?
    var printName: String?
    var printerName: String?
    var printerId: Int?
    /// completed, failed, cancelled, … as Bambuddy recorded it.
    var status: String
    var startedAt: String?
    var completedAt: String?
    var durationSeconds: Int?
    var filamentType: String?
    var filamentColor: String?
    var filamentUsedGrams: Double?
    var cost: Double?
    var failureReason: String?
    /// The user's "how did it come out" answer (Bambuddy #1898): good, reject, or nil.
    var userVerdict: String?
    var thumbnailPath: String?
    /// Relative path to this run's archived timelapse video (when present).
    var timelapsePath: String?
    /// 1-indexed plate inside a multi-plate 3MF file.
    var plateId: Int?
    /// The queue job that started this print (Bambuddy 1.4.1+); nil for a print started elsewhere and
    /// absent on older servers and PrintBuddy.
    var queueItemId: Int?
    /// Optional archive file size / presence metadata when reported by the server.
    var fileSize: Int?
    var hasFile: Bool?
    var createdAt: String
}

// MARK: - Queue To Do (Bambuddy 1.4+)

nonisolated struct BambuddyQueueTodoJobDTO: Codable, Sendable {
    var id: Int
    var name: String
    var canStart: Bool?
}

nonisolated struct BambuddyQueueTodoFilamentDTO: Codable, Sendable {
    var type: String
    var color: String?
    var colorName: String?
    var noStock: Bool?
    var nozzle: Int?
    var short: Bool?
    var requiredGrams: Double?
}

nonisolated struct BambuddyQueueTodoPrinterDTO: Codable, Sendable {
    var id: Int
    var name: String
}

nonisolated struct BambuddyQueueTodoEntryDTO: Codable, Sendable {
    var kind: String
    var jobs: [BambuddyQueueTodoJobDTO]
    var filaments: [BambuddyQueueTodoFilamentDTO]?
    var printers: [BambuddyQueueTodoPrinterDTO]?
    var detail: String?
    var plateCapacity: Int?
    var model: String?
}

nonisolated struct BambuddyQueueTodoGroupDTO: Codable, Sendable {
    var printerId: Int?
    var printerName: String
    var targetModel: String?
    var printerModel: String?
    var entries: [BambuddyQueueTodoEntryDTO]
}

nonisolated struct BambuddyQueueTodoResponseDTO: Codable, Sendable {
    var count: Int
    var groups: [BambuddyQueueTodoGroupDTO]
}

// MARK: - Reprint / Archive Filament Requirements

nonisolated struct BambuddyRequiredFilamentDTO: Codable, Sendable {
    var slotId: Int
    var type: String
    var color: String?
    var usedGrams: Double?
    var usedInPlate: Bool?
    var nozzleId: Int?
}

nonisolated struct BambuddyFilamentRequirementsDTO: Codable, Sendable {
    var archiveId: Int
    var filename: String?
    var plateId: Int?
    var filaments: [BambuddyRequiredFilamentDTO]
}

nonisolated struct BambuddyQueueCreateBody: Encodable, Sendable {
    var archiveId: Int? = nil
    var libraryFileId: Int? = nil
    var printerId: Int
    var amsMapping: [Int]?
    var plateId: Int?
    var manualStart: Bool
    var insertAtTop: Bool
    var useAms: Bool
}

nonisolated struct BambuddyPrintLogPageDTO: Codable, Sendable {
    var items: [BambuddyPrintLogEntryDTO]
    var total: Int
    /// Sent on every page from Bambuddy 1.3.0, which is also when each print of an archive got
    /// its own verdict — so its presence says `setVerdict` may name the print (`runID`).
    var deletedArchiveIds: [Int]?

    var ratesEachPrint: Bool { deletedArchiveIds != nil }
}

/// Bambuddy refused to start a staged job over its filament (HTTP 409 from `/queue/{id}/start`):
/// a spool too short for the job (`insufficient_filament`), or, from 1.3.0, filament the printer
/// has no tray loaded with (`unmatched_filament`, the jobs it now holds instead of printing on the
/// wrong filament). Starting again with `skipFilamentCheck` is its "Print Anyway".
nonisolated struct QueueStartFilamentHold: LocalizedError, Equatable, Sendable {
    nonisolated enum Kind: Equatable, Sendable { case notLoaded, tooShort }
    var kind: Kind
    /// One line per filament, ready to show.
    var problems: [String]

    var errorDescription: String? {
        switch kind {
        case .notLoaded: String(localized: "The filament this job needs isn't loaded.", comment: "Why Bambuddy didn't start a queued print")
        case .tooShort: String(localized: "A spool doesn't have enough filament left for this job.", comment: "Why Bambuddy didn't start a queued print")
        }
    }

    init(kind: Kind, problems: [String]) {
        self.kind = kind
        self.problems = problems
    }

    /// Reads Bambuddy's 409 body, `{"detail": {"code": …, …}}`; nil for any other 409.
    init?(body: String) {
        guard let data = body.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let detail = root["detail"] as? [String: Any],
              let code = detail["code"] as? String else { return nil }
        switch code {
        case "unmatched_filament":
            kind = .notLoaded
            // Already worded by Bambuddy the way its queue row says it, e.g. "PLA #A4AAAC".
            problems = (detail["missing"] as? [Any] ?? []).compactMap { $0 as? String }
        case "insufficient_filament":
            kind = .tooShort
            problems = (detail["deficit"] as? [[String: Any]] ?? []).map(Self.describeDeficit)
        default:
            return nil
        }
    }

    private static func describeDeficit(_ slot: [String: Any]) -> String {
        let type = (slot["filament_type"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? String(localized: "Filament", comment: "Stands in for an unknown filament type")
        let needed = Int(((slot["required_grams"] as? NSNumber)?.doubleValue ?? 0).rounded())
        let left = Int(((slot["remaining_grams"] as? NSNumber)?.doubleValue ?? 0).rounded())
        return String(localized: "\(type): needs \(needed) g, \(left) g left", comment: "A spool too short for a queued print, e.g. 'PETG: needs 120 g, 40 g left'")
    }
}

nonisolated private struct QueueReorderBody: Codable, Sendable {
    nonisolated struct Item: Codable, Sendable { var id: Int; var position: Int }
    var items: [Item]
}

// MARK: - Errors

nonisolated enum BambuddyAPIError: LocalizedError, Sendable {
    case notConfigured
    case invalidResponse
    case http(Int, String)
    case decoding(Error)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            String(localized: "Printer server isn't configured.")
        case .invalidResponse:
            String(localized: "Received an unexpected response from the server.")
        case .http(let code, let message):
            message.isEmpty
                ? String(localized: "Server returned \(code)")
                : String(localized: "Server returned \(code): \(message)")
        case .decoding(let error):
            String(localized: "Couldn't parse the server response (\(error.localizedDescription)).")
        }
    }
}

// MARK: - Client

nonisolated struct BambuddyAPIClient: Sendable {
    var baseURL: URL
    var apiKey: String
    /// Where spool and slot-assignment requests go — see `InventoryBackend`. Resolved from the
    /// server on every refresh (`inventoryBackend()`), so switching Bambuddy between its own
    /// inventory and Spoolman is followed without any setting in the app.
    var inventory: InventoryBackend = .builtIn

    nonisolated private struct LowStockThresholdResponse: Decodable, Sendable {
        var lowStockThreshold: Double?
    }

    nonisolated private struct ColorCatalogResponse: Decodable, Sendable {
        var colors: [String: String]
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }

    private func request(_ path: String, method: String = "GET", query: [URLQueryItem] = [], body: Data? = nil) throws -> URLRequest {
        guard var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw BambuddyAPIError.notConfigured
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else {
            throw BambuddyAPIError.notConfigured
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        // URLSession's default is 60s. Most calls run inside a refresh made of several dependent
        // rounds of requests, sometimes from a background wake with ~30s to live in total, where
        // one stalled request at the default would outlast the whole budget on its own.
        req.timeoutInterval = 15
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    @concurrent
    private func send(_ req: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw BambuddyAPIError.invalidResponse }
        if http.statusCode == 421 {
            // HTTP/2 connection coalescing: iOS reused a stale channel for a different hostname
            // and the server (openresty/nginx) rejected it. RFC 9113 says the client SHOULD retry
            // with a fresh connection — URLSession.shared doesn't do this automatically, so we
            // open an ephemeral session that forces a new TCP+TLS handshake.
            AppLog.network.debug("421 Misdirected Request, retrying with fresh session")
            let fresh = URLSession(configuration: .ephemeral)
            defer { fresh.finishTasksAndInvalidate() }
            let (data2, response2) = try await fresh.data(for: req)
            guard let http2 = response2 as? HTTPURLResponse else { throw BambuddyAPIError.invalidResponse }
            guard (200..<300).contains(http2.statusCode) else {
                throw BambuddyAPIError.http(http2.statusCode, String(data: data2, encoding: .utf8) ?? "")
            }
            return data2
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = String(data: data, encoding: .utf8) ?? ""
            throw BambuddyAPIError.http(http.statusCode, message)
        }
        return data
    }

    @concurrent
    private func send(_ path: String, method: String = "GET", query: [URLQueryItem] = [], body: Data? = nil) async throws -> Data {
        try await send(try request(path, method: method, query: query, body: body))
    }

    @concurrent
    private func sendJSON<Body: Encodable & Sendable>(_ path: String, method: String, query: [URLQueryItem] = [], body: Body) async throws -> Data {
        let encoded = try Self.makeEncoder().encode(body)
        return try await send(try request(path, method: method, query: query, body: encoded))
    }

    @concurrent
    func get<T: Decodable & Sendable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        let data = try await send(try request(path, query: query))
        do {
            return try Self.makeDecoder().decode(T.self, from: data)
        } catch {
            throw BambuddyAPIError.decoding(error)
        }
    }

    // MARK: Reads

    func me() async throws -> BambuddyAuthMeDTO {
        try await get("/api/v1/auth/me")
    }

    /// Probes the unauthenticated version route to tell Bambuddy from a PrintBuddy fork. Never
    /// throws: a missing route (404), network failure or undecodable body all mean `.bambuddy`.
    func serverFlavor() async -> ServerFlavor {
        do {
            let dto: ServerVersionDTO = try await get("/api/v1/updates/version")
            return ServerFlavor.detect(repo: dto.repo)
        } catch {
            return .bambuddy
        }
    }

    func printers() async throws -> [BambuddyPrinterDTO] {
        try await get("/api/v1/printers/")
    }

    func status(printerID: Int) async throws -> BambuddyStatusDTO {
        try await get("/api/v1/printers/\(printerID)/status")
    }

    func maintenanceSummary(printerID: Int) async throws -> BambuddyMaintenanceSummaryDTO {
        try await get("/api/v1/maintenance/printers/\(printerID)")
    }

    /// Records a maintenance task as done now, restarting its interval.
    func performMaintenance(itemID: Int) async throws {
        _ = try await send("/api/v1/maintenance/items/\(itemID)/perform", method: "POST", body: Data("{}".utf8))
    }

    func obicoStatus() async throws -> BambuddyObicoStatusDTO {
        try await get("/api/v1/obico/printer-status")
    }

    /// Nil when the printer has no smart plug configured (the endpoint returns a bare `null`).
    func smartPlug(printerID: Int) async throws -> BambuddySmartPlugSummaryDTO? {
        try await get("/api/v1/smart-plugs/by-printer/\(printerID)")
    }

    func smartPlugStatus(plugID: Int) async throws -> BambuddySmartPlugStatusDTO {
        try await get("/api/v1/smart-plugs/\(plugID)/status")
    }

    /// Every spool, or active spools only when `includeArchived` is false. Bambuddy's list excludes
    /// archived spools unless `include_archived=true` is passed, and `AppStore.refresh()` splits the
    /// result into `spools` and `archivedSpools` itself.
    func spools(includeArchived: Bool = true) async throws -> [BambuddySpoolDTO] {
        let query = includeArchived ? [URLQueryItem(name: "include_archived", value: "true")] : []
        return try await get("\(inventory.basePath)/spools", query: query)
    }

    /// Which inventory the server is serving. Asks `/spoolman/status`, which needs the
    /// `filaments:read` permission; an API key without it (401/403) falls back to checking
    /// whether the Spoolman inventory proxy answers, which needs only `inventory:read` and
    /// replies 400 "not enabled" in built-in mode. Anything inconclusive means built-in — the
    /// default every Bambuddy has. Nil when the server couldn't be asked (a timeout, no network,
    /// a 5xx): the caller keeps the inventory it already had rather than switching a Spoolman
    /// user to the built-in one over a blip.
    @concurrent
    func inventoryBackend() async -> InventoryBackend? {
        do {
            let status: BambuddySpoolmanStatusDTO = try await get("/api/v1/spoolman/status")
            return status.enabled ? .spoolman : .builtIn
        } catch BambuddyAPIError.http(let code, _) where code == 401 || code == 403 {
            do {
                _ = try await send("/api/v1/spoolman/inventory/spools")
                return .spoolman
            } catch {
                return Self.serverAnswered(error) ? .builtIn : nil
            }
        } catch {
            return Self.serverAnswered(error) ? .builtIn : nil
        }
    }

    /// Whether a failed request still told us something about the server: it answered with a
    /// 4xx, or with a body that isn't what we expected. A timeout, a dropped connection or a 5xx
    /// says nothing about how it's set up.
    nonisolated static func serverAnswered(_ error: Error) -> Bool {
        switch error {
        case BambuddyAPIError.http(let code, _): (400..<500).contains(code)
        case BambuddyAPIError.decoding: true
        default: false
        }
    }

    @concurrent
    func assignments() async throws -> [BambuddyAssignmentDTO] {
        switch inventory {
        case .builtIn:
            return try await get("/api/v1/inventory/assignments")
        case .spoolman:
            let rows: [SpoolmanSlotAssignmentDTO] = try await get("/api/v1/spoolman/inventory/slot-assignments/all")
            // Mapped onto the built-in shape: only the slot and the spool id are ever read.
            return rows.map {
                BambuddyAssignmentDTO(id: 0, spoolId: $0.spoolmanSpoolId, printerId: $0.printerId, printerName: $0.printerName, amsId: $0.amsId, trayId: $0.trayId, spool: nil)
            }
        }
    }

    /// The server-wide low-stock alert level (percent remaining), from Bambuddy's settings. The
    /// settings response is large; only this field is decoded.
    func lowStockThreshold() async throws -> Double? {
        let response: LowStockThresholdResponse = try await get("/api/v1/settings/")
        return response.lowStockThreshold
    }

    // MARK: Server-side Label Printing (Brother QL)

    func uiFlags() async throws -> BambuddyUIFlagsDTO {
        try await get("/api/v1/settings/ui-flags")
    }

    func printServerSpoolLabels(
        spoolIDs: [Int],
        tape: String,
        lengthMm: Double,
        backend: InventoryBackend
    ) async throws -> BambuddyLabelPrintJobDTO {
        let path: String
        switch backend {
        case .builtIn: path = "/api/v1/inventory/labels/print"
        case .spoolman: path = "/api/v1/spoolman/labels/print"
        }
        let body = BambuddyLabelPrintRequest(
            spoolIds: spoolIDs,
            template: "roll",
            roll: BambuddyLabelRollSpec(tape: tape, lengthMm: lengthMm),
            monochrome: true
        )
        return try await Self.withServerDetail {
            let data = try await sendJSON(path, method: "POST", body: body)
            do {
                return try Self.makeDecoder().decode(BambuddyLabelPrintJobDTO.self, from: data)
            } catch {
                throw BambuddyAPIError.decoding(error)
            }
        }
    }

    func labelPrintJob(jobID: String) async throws -> BambuddyLabelPrintJobDTO {
        try await get("/api/v1/labels/print-jobs/\(jobID)")
    }

    func testServerLabelPrinter() async throws {
        _ = try await Self.withServerDetail {
            try await send("/api/v1/settings/label-printer/test", method: "POST")
        }
    }

    /// Newest first. Built-in inventory only; Bambuddy has no Spoolman equivalent.
    func spoolUsage(spoolID: Int, limit: Int) async throws -> [BambuddySpoolUsageDTO] {
        try await get("/api/v1/inventory/spools/\(spoolID)/usage", query: [URLQueryItem(name: "limit", value: String(limit))])
    }

    /// The per-spool routes live under `/inventory` for Bambuddy's own inventory and under
    /// `/spoolman/inventory` in Spoolman mode, with the same row shapes.
    private var spoolRoutesRoot: String {
        switch inventory {
        case .builtIn: "/api/v1/inventory"
        case .spoolman: "/api/v1/spoolman/inventory"
        }
    }

    func spoolKProfiles(spoolID: Int) async throws -> [BambuddySpoolKProfileDTO] {
        try await get("\(spoolRoutesRoot)/spools/\(spoolID)/k-profiles")
    }

    func spoolFilamentPresets(spoolID: Int) async throws -> [BambuddySpoolPresetDTO] {
        try await get("\(spoolRoutesRoot)/spools/\(spoolID)/filament-presets")
    }

    /// Replaces the spool's whole per-model preset set; callers send every row they want kept.
    func setSpoolFilamentPresets(spoolID: Int, rows: [BambuddySpoolPresetWriteDTO]) async throws {
        _ = try await sendJSON("\(spoolRoutesRoot)/spools/\(spoolID)/filament-presets", method: "PUT", body: rows)
    }

    func cloudFilamentPresets() async throws -> BambuddyCloudSettingsDTO {
        try await get("/api/v1/cloud/settings")
    }

    func localFilamentPresets() async throws -> BambuddyLocalPresetsDTO {
        try await get("/api/v1/local-presets/")
    }

    func builtinFilaments() async throws -> [BambuddyBuiltinFilamentDTO] {
        try await get("/api/v1/cloud/builtin-filaments")
    }

    /// Newest first. The same list in both inventory modes.
    func shoppingList() async throws -> [BambuddyShoppingListItemDTO] {
        try await get("/api/v1/inventory/shopping-list")
    }

    /// Bambuddy doesn't merge duplicates — callers check the list first.
    func addToShoppingList(_ item: ShoppingListItemCreateBody) async throws {
        _ = try await sendJSON("/api/v1/inventory/shopping-list", method: "POST", body: item)
    }

    /// `pending`, `purchased` or `received`.
    func setShoppingListStatus(itemID: Int, status: String) async throws {
        _ = try await sendJSON("/api/v1/inventory/shopping-list/\(itemID)/status", method: "PATCH", body: ShoppingListStatusBody(status: status))
    }

    func removeFromShoppingList(itemID: Int) async throws {
        _ = try await send("/api/v1/inventory/shopping-list/\(itemID)", method: "DELETE")
    }

    func locations() async throws -> [BambuddyLocationDTO] {
        try await get("/api/v1/inventory/locations")
    }

    /// Compact `{hex(lowercase, 6 chars, no '#'): color name}` map from Bambuddy's own curated
    /// color catalog — the same one its own web UI loads to resolve a spool's display name when
    /// `color_name` is missing or is a raw internal code (e.g. "A06-D0") rather than something
    /// presentable, falling back to the color's hex instead. Fetched once and cached by the
    /// caller (`AppStore`): it's small, curated data that essentially never changes mid-session,
    /// so re-fetching it on every 30s refresh tick would be pure waste.
    func colorCatalogMap() async throws -> [String: String] {
        let response: ColorCatalogResponse = try await get("/api/v1/inventory/colors/map")
        return response.colors
    }

    func notificationProviders() async throws -> [BambuddyNotificationProviderDTO] {
        try await get("/api/v1/notifications/")
    }

    // MARK: Controls

    func pause(printerID: Int) async throws {
        _ = try await send("/api/v1/printers/\(printerID)/print/pause", method: "POST")
    }

    func resume(printerID: Int) async throws {
        _ = try await send("/api/v1/printers/\(printerID)/print/resume", method: "POST")
    }

    func stop(printerID: Int) async throws {
        _ = try await send("/api/v1/printers/\(printerID)/print/stop", method: "POST")
    }

    func setChamberLight(printerID: Int, on: Bool) async throws {
        _ = try await send(
            "/api/v1/printers/\(printerID)/chamber-light",
            method: "POST",
            query: [URLQueryItem(name: "on", value: on ? "true" : "false")]
        )
    }

    func homeAxes(printerID: Int) async throws {
        _ = try await send("/api/v1/printers/\(printerID)/home-axes", method: "POST")
    }

    func setPrintSpeed(printerID: Int, mode: Int) async throws {
        _ = try await Self.withServerDetail {
            try await send(
                "/api/v1/printers/\(printerID)/print-speed",
                method: "POST",
                query: [URLQueryItem(name: "mode", value: String(mode))]
            )
        }
    }

    func printableObjects(printerID: Int, reload: Bool = false) async throws -> BambuddyPrintableObjectsResponseDTO {
        let query = reload ? [URLQueryItem(name: "reload", value: "true")] : []
        return try await Self.withServerDetail {
            try await get("/api/v1/printers/\(printerID)/print/objects", query: query)
        }
    }

    func skipObjects(printerID: Int, objectIDs: [Int]) async throws -> BambuddySkipObjectsResponseDTO {
        try await Self.withServerDetail {
            let data = try await sendJSON("/api/v1/printers/\(printerID)/print/skip-objects", method: "POST", body: objectIDs)
            do {
                return try Self.makeDecoder().decode(BambuddySkipObjectsResponseDTO.self, from: data)
            } catch {
                throw BambuddyAPIError.decoding(error)
            }
        }
    }

    func clearPlate(printerID: Int) async throws {
        _ = try await send("/api/v1/printers/\(printerID)/clear-plate", method: "POST")
    }

    func rereadRFID(printerID: Int, amsID: Int, trayID: Int) async throws {
        _ = try await send("/api/v1/printers/\(printerID)/ams/\(amsID)/slot/\(trayID)/refresh", method: "POST")
    }

    // MARK: AMS drying (Bambuddy 1.4)

    /// What Bambuddy would dry this AMS unit at (`GET /printers/{id}/ams/{ams}/drying-plan`). 400 means the
    /// unit isn't a dryer, 404 that it isn't reported. Every field is optional: `temp` is nil when no
    /// loaded tray has settings.
    nonisolated struct DryingPlanDTO: Decodable, Sendable, Equatable {
        var dryer: String?
        var printing: Bool?
        var temp: Int?
        var hours: Int?
        var filament: String?
    }

    func dryingPlan(printerID: Int, amsID: Int) async throws -> DryingPlanDTO {
        try await Self.withServerDetail { try await get("/api/v1/printers/\(printerID)/ams/\(amsID)/drying-plan") }
    }

    /// Starts a drying cycle. Bambuddy answers 400 for a model or firmware that can't dry from the app and
    /// 409 with the reason when the AMS is busy, short of power or has filament at its outlet.
    func startDrying(printerID: Int, amsID: Int, temp: Int, hours: Int, filament: String) async throws {
        _ = try await Self.withServerDetail {
            try await send(
                "/api/v1/printers/\(printerID)/drying/start",
                method: "POST",
                query: [
                    URLQueryItem(name: "ams_id", value: String(amsID)),
                    URLQueryItem(name: "temp", value: String(temp)),
                    URLQueryItem(name: "duration", value: String(hours)),
                    URLQueryItem(name: "filament", value: filament),
                ]
            )
        }
    }

    func stopDrying(printerID: Int, amsID: Int) async throws {
        _ = try await Self.withServerDetail {
            try await send("/api/v1/printers/\(printerID)/drying/stop", method: "POST", query: [URLQueryItem(name: "ams_id", value: String(amsID))])
        }
    }

    /// FastAPI errors arrive as `{"detail":"..."}`; the drying routes' details are written for people
    /// ("AMS is busy"), so show them instead of the raw body.
    static func serverDetail(fromBody body: String) -> String? {
        guard let data = body.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let detail = object["detail"] as? String, !detail.isEmpty else { return nil }
        return detail
    }

    private static func withServerDetail<T>(_ operation: () async throws -> T) async throws -> T {
        do {
            return try await operation()
        } catch BambuddyAPIError.http(let code, let body) {
            throw BambuddyAPIError.http(code, serverDetail(fromBody: body) ?? body)
        }
    }

    func setSmartPlug(plugID: Int, on: Bool) async throws {
        _ = try await sendJSON("/api/v1/smart-plugs/\(plugID)/control", method: "POST", body: ["action": on ? "on" : "off"])
    }

    // MARK: Camera

    nonisolated private struct StreamTokenResponse: Decodable, Sendable { var token: String }

    /// Snapshots require a short-lived token (separate from the API key) minted by this endpoint.
    @concurrent
    func cameraStreamToken() async throws -> String {
        let data = try await send("/api/v1/printers/camera/stream-token", method: "POST")
        do {
            return try Self.makeDecoder().decode(StreamTokenResponse.self, from: data).token
        } catch {
            throw BambuddyAPIError.decoding(error)
        }
    }

    /// The live MJPEG stream (`multipart/x-mixed-replace`) for a printer's camera. Authenticated
    /// by the stream token in the URL alone, so it can be loaded directly in a web view — unlike
    /// Bambuddy's `/camera/<id>` page, which only gets a token when the browser is logged in.
    func cameraStreamURL(printerID: Int, token: String, fps: Int = 15) -> URL? {
        var components = URLComponents(url: baseURL.appendingPathComponent("/api/v1/printers/\(printerID)/camera/stream"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "fps", value: String(fps)), URLQueryItem(name: "token", value: token)]
        return components?.url
    }

    /// Tells Bambuddy this viewer is done with the printer's stream, as its own camera page does
    /// on close. Reference-counted server-side: it never cuts off another viewer, and Bambuddy
    /// also shuts an unwatched stream down on its own after a few seconds.
    func stopCameraStream(printerID: Int) async throws {
        _ = try await send("/api/v1/printers/\(printerID)/camera/stop", method: "POST")
    }

    func cameraSnapshotData(printerID: Int, token: String) async throws -> Data {
        try await send("/api/v1/printers/\(printerID)/camera/snapshot", query: [URLQueryItem(name: "token", value: token)])
    }

    /// The rendered plate preview for the current (or most recently finished) print job —
    /// the angled 3D perspective view by default.
    ///
    /// Authenticated by the API key's Bearer header alone, like every other printer read — no
    /// camera stream token. Bambuddy moved `/cover` from `camera:view` (via the stream token) to
    /// `printers:read` (its #3025: seeing what's on the plate isn't a camera permission), and the
    /// relay confirmed live that a plain Bearer request succeeds with no token (nozzlecast-relay
    /// #23). Minting a token first was a wasted request per cover fetch.
    func coverImageData(printerID: Int, view: String? = nil) async throws -> Data {
        let query = view.map { [URLQueryItem(name: "view", value: $0)] } ?? []
        return try await send("/api/v1/printers/\(printerID)/cover", query: query)
    }

    // MARK: Library, Projects & MakerWorld

    func libraryFolders() async throws -> [BambuddyLibraryFolderDTO] {
        try await get("/api/v1/library/folders")
    }

    func libraryFiles(folderID: Int? = nil, projectID: Int? = nil, includeRoot: Bool = true) async throws -> [BambuddyLibraryFileDTO] {
        var query: [URLQueryItem] = []
        if let folderID {
            query.append(URLQueryItem(name: "folder_id", value: String(folderID)))
        } else if let projectID {
            query.append(URLQueryItem(name: "project_id", value: String(projectID)))
            query.append(URLQueryItem(name: "include_root", value: "false"))
        } else {
            query.append(URLQueryItem(name: "include_root", value: includeRoot ? "true" : "false"))
        }
        return try await get("/api/v1/library/files", query: query)
    }

    func libraryFileFilamentRequirements(fileID: Int, plateID: Int? = nil) async throws -> BambuddyFilamentRequirementsDTO {
        var query: [URLQueryItem] = []
        if let plateID { query.append(URLQueryItem(name: "plate_id", value: String(plateID))) }
        return try await Self.withServerDetail {
            try await get("/api/v1/library/files/\(fileID)/filament-requirements", query: query)
        }
    }

    func uploadLibraryFile(data: Data, filename: String, folderID: Int? = nil) async throws -> BambuddyFileUploadDTO {
        let boundary = "NozzleCast-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        let safeName = filename.replacingOccurrences(of: "\"", with: "_")
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\n".utf8))
        body.append(Data("Content-Type: application/octet-stream\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        let query = folderID.map { [URLQueryItem(name: "folder_id", value: String($0))] } ?? []
        var req = try request("/api/v1/library/files", method: "POST", query: query, body: body)
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 60

        return try await Self.withServerDetail {
            let responseData = try await send(req)
            do {
                return try Self.makeDecoder().decode(BambuddyFileUploadDTO.self, from: responseData)
            } catch {
                throw BambuddyAPIError.decoding(error)
            }
        }
    }

    func projects() async throws -> [BambuddyProjectSummaryDTO] {
        try await get("/api/v1/projects/")
    }

    func resolveMakerWorldURL(_ url: String) async throws -> BambuddyMakerWorldResolveDTO {
        struct Body: Encodable, Sendable { var url: String }
        return try await Self.withServerDetail {
            let data = try await sendJSON("/api/v1/makerworld/resolve", method: "POST", body: Body(url: url))
            do {
                return try Self.makeDecoder().decode(BambuddyMakerWorldResolveDTO.self, from: data)
            } catch {
                throw BambuddyAPIError.decoding(error)
            }
        }
    }

    func importMakerWorld(modelID: Int, profileID: Int?, sourceType: String = "makerworld", folderID: Int? = nil) async throws -> BambuddyMakerWorldImportDTO {
        struct Body: Encodable, Sendable {
            var modelId: Int
            var profileId: Int?
            var sourceType: String
            var folderId: Int?
        }
        return try await Self.withServerDetail {
            let data = try await sendJSON(
                "/api/v1/makerworld/import",
                method: "POST",
                body: Body(modelId: modelID, profileId: profileID, sourceType: sourceType, folderId: folderID)
            )
            do {
                return try Self.makeDecoder().decode(BambuddyMakerWorldImportDTO.self, from: data)
            } catch {
                throw BambuddyAPIError.decoding(error)
            }
        }
    }

    // MARK: Notification log

    /// Newest first, from the last `days` days. Needs the API key's `notifications:read`.
    func notificationLog(limit: Int, days: Int = 7) async throws -> [BambuddyNotificationLogDTO] {
        try await get("/api/v1/notifications/logs", query: [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "days", value: String(days)),
        ])
    }

    // MARK: Print queue & history

    /// The whole queue, every status — the caller picks out what's still to come.
    func queue() async throws -> [BambuddyQueueItemDTO] {
        try await get("/api/v1/queue/")
    }

    /// One job of any status, finished ones included (`GET /queue/{id}`). 404 when the job was deleted
    /// from the queue or the caller may not see it.
    func queueItem(id: Int) async throws -> BambuddyQueueItemDTO {
        try await get("/api/v1/queue/\(id)")
    }

    /// Newest first.
    func printLog(limit: Int, offset: Int) async throws -> BambuddyPrintLogPageDTO {
        try await get("/api/v1/print-log/", query: [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
        ])
    }

    /// Totals over a date range (Bambuddy's Statistics page). Needs the `stats:read` permission.
    func archiveStats(range: StatsRange) async throws -> BambuddyArchiveStatsDTO {
        try await get("/api/v1/archives/stats", query: range.queryItems())
    }

    /// Per-print slim records for activity charts and heatmaps.
    func archivesSlim(range: StatsRange) async throws -> [BambuddyArchiveSlimDTO] {
        try await get("/api/v1/archives/slim", query: range.queryItems())
    }

    func failureAnalysis(range: StatsRange) async throws -> BambuddyFailureAnalysisDTO {
        // Without a range the server looks back 30 days, so "All time" asks for a century.
        let query = range == .all ? [URLQueryItem(name: "days", value: "36500")] : range.queryItems()
        return try await get("/api/v1/archives/analysis/failures", query: query)
    }

    /// The plate thumbnail saved with a print-log row. 404 when the print was archived without one.
    func printLogThumbnailData(entryID: Int) async throws -> Data {
        try await send("/api/v1/print-log/\(entryID)/thumbnail")
    }

    /// The printer's newest archived prints. PrintBuddy archives a Klipper/Prusa print when it starts
    /// and keeps the slicer's thumbnail on it.
    func recentArchives(printerID: Int, limit: Int = 10) async throws -> [BambuddyArchiveSummaryDTO] {
        try await get("/api/v1/archives/", query: [
            URLQueryItem(name: "printer_id", value: String(printerID)),
            URLQueryItem(name: "limit", value: String(limit)),
        ])
    }

    /// Maps archive IDs to their reported 3MF `file_size` so Print History hides Reprint when an archive has no file.
    func archiveFileSizes(limit: Int = 500) async throws -> [Int: Int] {
        let archives: [BambuddyArchiveSummaryDTO] = try await get("/api/v1/archives/", query: [
            URLQueryItem(name: "limit", value: String(limit)),
        ])
        var map: [Int: Int] = [:]
        map.reserveCapacity(archives.count)
        for archive in archives {
            if let size = archive.fileSize {
                map[archive.id] = size
            }
        }
        return map
    }

    func archiveThumbnailData(archiveID: Int) async throws -> Data {
        try await send("/api/v1/archives/\(archiveID)/thumbnail")
    }

    /// Downloads one print run's archived timelapse video, falling back from the per-run route
    /// (`GET /archives/{id}/runs/{run_id}/timelapse`) to the archive-level route
    /// (`GET /archives/{id}/timelapse`) when the per-run endpoint returns 404.
    func downloadTimelapse(archiveID: Int, runID: Int?) async throws -> (data: Data, filename: String) {
        if let runID {
            do {
                return try await fetchBinaryDownload(
                    path: "/api/v1/archives/\(archiveID)/runs/\(runID)/timelapse",
                    fallbackStem: "timelapse-\(archiveID)-run-\(runID)"
                )
            } catch BambuddyAPIError.http(404, _) {
                // Fall back to the archive's latest timelapse below.
            }
        }
        return try await fetchBinaryDownload(
            path: "/api/v1/archives/\(archiveID)/timelapse",
            fallbackStem: "timelapse-\(archiveID)"
        )
    }

    private func fetchBinaryDownload(path: String, fallbackStem: String) async throws -> (data: Data, filename: String) {
        var req = try request(path)
        req.timeoutInterval = 60
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw BambuddyAPIError.invalidResponse }
        if http.statusCode == 421 {
            let fresh = URLSession(configuration: .ephemeral)
            defer { fresh.finishTasksAndInvalidate() }
            let (data2, response2) = try await fresh.data(for: req)
            guard let http2 = response2 as? HTTPURLResponse else { throw BambuddyAPIError.invalidResponse }
            return try Self.validateTimelapseResponse(data: data2, http: http2, fallbackStem: fallbackStem)
        }
        return try Self.validateTimelapseResponse(data: data, http: http, fallbackStem: fallbackStem)
    }

    nonisolated private static func validateTimelapseResponse(data: Data, http: HTTPURLResponse, fallbackStem: String) throws -> (data: Data, filename: String) {
        switch http.statusCode {
        case 200..<300:
            let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
            let fallbackExt: String = {
                if contentType.contains("msvideo") || contentType.contains("avi") { return "avi" }
                if contentType.contains("matroska") || contentType.contains("mkv") { return "mkv" }
                return "mp4"
            }()
            let disposition = http.value(forHTTPHeaderField: "Content-Disposition") ?? ""
            let parsedName = Self.filename(fromContentDisposition: disposition)
            let safeName = (parsedName?.isEmpty == false ? parsedName! : "\(fallbackStem).\(fallbackExt)")
                .replacingOccurrences(of: "/", with: "-")
            return (data, safeName)
        case 404:
            throw BambuddyAPIError.http(404, String(localized: "No timelapse was found for this print."))
        case 403:
            throw BambuddyAPIError.http(403, String(localized: "Your API key doesn't have permission to view timelapses."))
        default:
            throw BambuddyAPIError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
    }

    nonisolated private static func filename(fromContentDisposition header: String) -> String? {
        if let range = header.range(of: #"filename\*=UTF-8''([^;]+)"#, options: [.regularExpression, .caseInsensitive]) {
            let match = String(header[range])
            if let eq = match.range(of: "''") {
                let encoded = String(match[eq.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                return encoded.removingPercentEncoding ?? encoded
            }
        }
        if let range = header.range(of: #"filename="?([^";]+)"?"#, options: [.regularExpression, .caseInsensitive]) {
            let match = String(header[range])
            if let eq = match.range(of: "=") {
                return String(match[eq.upperBound...])
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\" \t\r\n"))
            }
        }
        return nil
    }

    /// What the waiting print queue needs a person for, grouped by printer (Bambuddy 1.4+).
    func queueTodo() async throws -> BambuddyQueueTodoResponseDTO {
        try await get("/api/v1/queue/todo")
    }

    /// Filament slots used by an archived 3MF, optionally filtered to one plate.
    func archiveFilamentRequirements(archiveID: Int, plateID: Int? = nil) async throws -> BambuddyFilamentRequirementsDTO {
        let query = plateID.map { [URLQueryItem(name: "plate_id", value: String($0))] } ?? []
        return try await get("/api/v1/archives/\(archiveID)/filament-requirements", query: query)
    }

    /// Adds an archived print to Bambuddy's print queue (replacement for removed 410 `/reprint`).
    func createQueueItem(_ body: BambuddyQueueCreateBody) async throws -> BambuddyQueueItemDTO {
        let data = try await Self.withServerDetail {
            try await sendJSON("/api/v1/queue/", method: "POST", body: body)
        }
        return try Self.makeDecoder().decode(BambuddyQueueItemDTO.self, from: data)
    }

    func libraryFileThumbnailData(fileID: Int) async throws -> Data {
        try await send("/api/v1/library/files/\(fileID)/thumbnail")
    }

    /// Records "how did it come out" on a print's archive: `"good"`, `"reject"`, or nil to clear
    /// it, and retires the one-tap link in any notification Bambuddy sent for the print. `runID`
    /// (the print-log row's id) puts it on that one print of the archive — Bambuddy 1.3.0+, where
    /// each print of a file has its own outcome. Without it, Bambuddy puts it on the archive's
    /// latest print, as before 1.3.0. `dialog` is the source Bambuddy's own prompt claims — a
    /// person answered it, as opposed to a script (`api`).
    @concurrent
    func setVerdict(archiveID: Int, runID: Int? = nil, verdict: String?) async throws {
        var payload: [String: Any] = verdict.map { ["user_verdict": $0, "user_verdict_source": "dialog"] } ?? ["user_verdict": NSNull()]
        if let runID { payload["run_id"] = runID }
        let body = try JSONSerialization.data(withJSONObject: payload)
        _ = try await send("/api/v1/archives/\(archiveID)", method: "PATCH", body: body)
    }

    /// Releases a staged (`manualStart`) job: Bambuddy clears the flag and its scheduler sends the
    /// job to the printer once the printer is free. Unless `skipFilamentCheck` is set, Bambuddy first
    /// checks the job's filament and refuses with `QueueStartFilamentHold` when a spool runs short
    /// or (1.3.0+) the printer has no tray loaded with it; `skipFilamentCheck` is its
    /// "Print Anyway".
    @concurrent
    func startQueueItem(itemID: Int, skipFilamentCheck: Bool = false) async throws {
        let query = skipFilamentCheck ? [URLQueryItem(name: "skip_filament_check", value: "true")] : []
        do {
            _ = try await send("/api/v1/queue/\(itemID)/start", method: "POST", query: query)
        } catch BambuddyAPIError.http(409, let body) {
            if let hold = QueueStartFilamentHold(body: body) { throw hold }
            throw BambuddyAPIError.http(409, body)
        }
    }

    /// Ends a job's queue preheat or heat soak and sends it now (Bambuddy 1.3.3). Bambuddy answers
    /// 409 when the stage has just ended, so a late tap is not an error.
    func startQueueItemNow(itemID: Int) async throws {
        do {
            _ = try await send("/api/v1/queue/\(itemID)/start-now", method: "POST")
        } catch BambuddyAPIError.http(409, _) {
            return
        }
    }

    /// Takes a job out of the queue. Bambuddy refuses for a job that's printing.
    func removeQueueItem(itemID: Int) async throws {
        _ = try await send("/api/v1/queue/\(itemID)", method: "DELETE")
    }

    /// Sets the given pending jobs' positions; Bambuddy ignores ids that aren't pending.
    func reorderQueue(_ positions: [(id: Int, position: Int)]) async throws {
        let body = QueueReorderBody(items: positions.map { .init(id: $0.id, position: $0.position) })
        _ = try await sendJSON("/api/v1/queue/reorder", method: "POST", body: body)
    }

    // MARK: Inventory mutations

    @concurrent
    func assignSpool(spoolID: Int, printerID: Int, amsID: Int, trayID: Int) async throws {
        switch inventory {
        case .builtIn:
            _ = try await sendJSON("/api/v1/inventory/assignments", method: "POST", body: AssignmentCreateBody(spoolId: spoolID, printerId: printerID, amsId: amsID, trayId: trayID))
        case .spoolman:
            _ = try await sendJSON("/api/v1/spoolman/inventory/slot-assignments", method: "POST", body: SpoolmanSlotAssignBody(spoolmanSpoolId: spoolID, printerId: printerID, amsId: amsID, trayId: trayID))
        }
    }

    /// Built-in mode removes an assignment by its slot; Spoolman mode only by the assigned
    /// spool's id, so `spoolID` is required there.
    func unassign(printerID: Int, amsID: Int, trayID: Int, spoolID: Int?) async throws {
        switch inventory {
        case .builtIn:
            _ = try await send("/api/v1/inventory/assignments/\(printerID)/\(amsID)/\(trayID)", method: "DELETE")
        case .spoolman:
            guard let spoolID else { throw InventoryBackendError.unassignNeedsSpool }
            _ = try await send("/api/v1/spoolman/inventory/slot-assignments/\(spoolID)", method: "DELETE")
        }
    }

    /// Sends what Bambuddy's own SpoolBuddy Quick Add sends for the same values: no colour name
    /// rather than an empty one (a tag whose colour the catalog doesn't know), and in Spoolman mode
    /// no core weight — Bambuddy writes a sent one to the Spoolman spool's own `spool_weight`, which
    /// stops it inheriting its filament's (Bambuddy #2908), so its kiosk leaves it out.
    @discardableResult
    @concurrent
    func createSpool(material: String, colorName: String, rgba: String, brand: String, labelWeight: Int, extras: SpoolCreateExtras = SpoolCreateExtras()) async throws -> BambuddySpoolDTO {
        let spoolman = inventory == .spoolman
        let payload = SpoolCreateBody(
            material: material, colorName: colorName.isEmpty ? nil : colorName, rgba: rgba, brand: brand, labelWeight: labelWeight,
            subtype: extras.subtype, extraColors: extras.extraColors, effectType: extras.effectType,
            coreWeight: spoolman ? nil : extras.coreWeight, coreWeightCatalogId: spoolman ? nil : extras.coreWeightCatalogId,
            slicerFilament: extras.slicerFilament, slicerFilamentName: extras.slicerFilamentName,
            nozzleTempMin: extras.nozzleTempMin, nozzleTempMax: extras.nozzleTempMax
        )
        let data = try await sendJSON("\(inventory.basePath)/spools", method: "POST", body: payload)
        do {
            return try Self.makeDecoder().decode(BambuddySpoolDTO.self, from: data)
        } catch {
            throw BambuddyAPIError.decoding(error)
        }
    }

    /// Soft delete: Bambuddy sets the spool's `archived_at`, and it drops out of the inventory
    /// list (`AppStore.refresh()` filters archived spools). Reversible with `restoreSpool`.
    func archiveSpool(spoolID: Int) async throws {
        _ = try await send("\(inventory.basePath)/spools/\(spoolID)/archive", method: "POST")
    }

    /// Clears `archived_at` on a spool archived with `archiveSpool`.
    func restoreSpool(spoolID: Int) async throws {
        _ = try await send("\(inventory.basePath)/spools/\(spoolID)/restore", method: "POST")
    }

    /// Permanently deletes the spool record. Not reversible — callers confirm first.
    func deleteSpool(spoolID: Int) async throws {
        _ = try await send("\(inventory.basePath)/spools/\(spoolID)", method: "DELETE")
    }

    @discardableResult
    @concurrent
    func updateSpool(spoolID: Int, _ update: BambuddySpoolUpdateBody) async throws -> BambuddySpoolDTO {
        let data = try await sendJSON("\(inventory.basePath)/spools/\(spoolID)", method: "PATCH", body: update)
        do {
            return try Self.makeDecoder().decode(BambuddySpoolDTO.self, from: data)
        } catch {
            throw BambuddyAPIError.decoding(error)
        }
    }
}

// MARK: - SpoolBuddy

/// A SpoolBuddy (Raspberry Pi with an NFC reader and a scale) registered with Bambuddy.
nonisolated struct BambuddySpoolBuddyDeviceDTO: Codable, Equatable, Sendable {
    var deviceId: String
    var hostname: String
    var online: Bool
    /// Whether the device has a scale, and whether its last heartbeat said it works. Either is
    /// false when the scale is turned off or broken; the scale then sends no readings.
    var hasScale: Bool?
    var scaleOk: Bool?
}

nonisolated private struct SpoolTagLinkBody: Codable, Sendable {
    var tagUid: String
    var trayUuid: String?
    // Built-in inventory only, labelled as Bambuddy's SpoolBuddy kiosk labels its own links.
    var tagType: String?
    var dataOrigin: String?
}

/// Why a tag is being linked, recorded as the spool's `data_origin` the way Bambuddy's SpoolBuddy
/// kiosk records it.
nonisolated enum TagLinkOrigin: String, Sendable {
    /// A new spool added for the tag (the kiosk's Quick Add).
    case newSpool = "spoolbuddy"
    /// The tag linked to a spool already in the inventory.
    case existingSpool = "nfc_link"
}

extension BambuddyAPIClient {
    nonisolated private struct WebSocketTokenResponse: Decodable, Sendable { var token: String }

    /// Mints the short-lived token `/api/v1/ws` takes as `?token=`. The API key needs Bambuddy's
    /// `websocket:connect` permission. Nil from a server that predates the endpoint, whose socket
    /// takes no token.
    @concurrent
    func webSocketToken() async throws -> String? {
        let data: Data
        do {
            data = try await send("/api/v1/auth/ws-token", method: "POST")
        } catch BambuddyAPIError.http(404, _) {
            return nil
        }
        do {
            return try Self.makeDecoder().decode(WebSocketTokenResponse.self, from: data).token
        } catch {
            throw BambuddyAPIError.decoding(error)
        }
    }

    func spoolBuddyDevices() async throws -> [BambuddySpoolBuddyDeviceDTO] {
        try await get("/api/v1/spoolbuddy/devices")
    }

    /// Stores an NFC tag on a spool, so the next scan of that tag finds it. The two inventories
    /// name the route differently; a Bambu spool is matched by `trayUUID` (the same on both of
    /// its tags) ahead of the chip UID.
    /// In the built-in inventory the spool also gets the kiosk's `tag_type` ("bambulab" when the
    /// tag has a tray UUID, "generic" otherwise) and `data_origin`. Spoolman's tag route takes only
    /// the tag itself, as the kiosk sends it.
    @concurrent
    func linkTag(spoolID: Int, tagUID: String, trayUUID: String?, origin: TagLinkOrigin) async throws {
        let trayUUID = trayUUID?.isEmpty == false ? trayUUID : nil
        let path: String
        var link = SpoolTagLinkBody(tagUid: tagUID, trayUuid: trayUUID)
        switch inventory {
        case .builtIn:
            path = "\(inventory.basePath)/spools/\(spoolID)/link-tag"
            link.tagType = trayUUID != nil ? "bambulab" : "generic"
            link.dataOrigin = origin.rawValue
        case .spoolman:
            path = "\(inventory.basePath)/spools/\(spoolID)/tag"
        }
        _ = try await sendJSON(path, method: "PATCH", body: link)
    }
}

/// The spool Bambuddy found for a scanned tag, as `spoolbuddy_tag_matched` carries it. Every field
/// but the id is optional: Spoolman-backed spools can leave any of them empty.
nonisolated struct SpoolBuddyMatchedSpoolDTO: Codable, Equatable, Sendable {
    var id: Int
    var material: String?
    var subtype: String?
    var colorName: String?
    var colorNameIsSynthesized: Bool?
    var rgba: String?
    var extraColors: String?
    var effectType: String?
    var brand: String?
    var labelWeight: Int?
    var coreWeight: Int?
    var weightUsed: Double?
}

/// What a scanned Bambu Lab tag says about its roll, decoded by Bambuddy: the `tag_data` of a
/// `spoolbuddy_unknown_tag` event (Bambuddy's #2685). It holds the spool values Bambuddy's AMS
/// auto-creation would set for the same roll — material, colour (named from Bambuddy's colour
/// catalog), slicer profile, temperatures, and the empty spool's weight. Nil from a Bambuddy older
/// than that, for a tag that isn't Bambu's, or from a SpoolBuddy daemon that doesn't send the tag's
/// data blocks.
nonisolated struct SpoolBuddyTagDataDTO: Codable, Equatable, Sendable {
    var material: String
    var subtype: String?
    var colorName: String?
    /// RRGGBBAA.
    var rgba: String?
    var extraColors: String?
    var effectType: String?
    var brand: String?
    var labelWeight: Int?
    var slicerFilament: String?
    var slicerFilamentName: String?
    var nozzleTempMin: Int?
    var nozzleTempMax: Int?
    var coreWeight: Int?
    var coreWeightCatalogId: Int?
    /// Bambu's variant code, e.g. "A00-B08". Shown only; Bambuddy has no spool field for it.
    var variantId: String?
    var diameter: Double?
    var dryingTemp: Int?
    var dryingTime: Int?

    /// "#RRGGBB" from `rgba`, or nil when it isn't a hex colour.
    var colorHex: String? {
        guard let rgba, rgba.count >= 6, rgba.prefix(6).allSatisfy(\.isHexDigit) else { return nil }
        return "#" + rgba.prefix(6).uppercased()
    }
}

@MainActor
extension SpoolBuddyTagDataDTO {
    /// What the review form starts with for this roll.
    var scannedResult: ScannedResult {
        ScannedResult(
            material: BambuddyMaterials.canonical(material),
            colorName: colorName ?? "",
            colorHex: colorHex ?? "#808080",
            brand: brand ?? "Bambu Lab",
            netWeightGrams: labelWeight ?? 1000,
            barcode: nil,
            alsoMatches: nil
        )
    }

    /// The material to save: the tag's own, exactly as written, while the form still shows it, and
    /// the form's after an edit.
    func material(for form: ScannedResult) -> String {
        keepsTagMaterial(form) ? material : form.material
    }

    private func keepsTagMaterial(_ form: ScannedResult) -> Bool {
        BambuddyMaterials.canonical(material).caseInsensitiveCompare(form.material.trimmingCharacters(in: .whitespaces)) == .orderedSame
    }

    /// The tag's other spool fields, for the spool created from `form`. The core weight always
    /// applies — it's the spool, not the filament. The profile (subtype, slicer preset,
    /// temperatures) only while the form keeps the tag's material, and the tag's exact colour
    /// (with its alpha — translucent filaments' is below FF) and multicolour/effect details only
    /// while it keeps the tag's colour: after an edit they'd describe another filament.
    func createExtras(for form: ScannedResult) -> SpoolCreateExtras {
        var extras = SpoolCreateExtras(coreWeight: coreWeight, coreWeightCatalogId: coreWeightCatalogId)
        if keepsTagMaterial(form) {
            extras.subtype = subtype
            extras.slicerFilament = slicerFilament
            extras.slicerFilamentName = slicerFilamentName
            extras.nozzleTempMin = nozzleTempMin
            extras.nozzleTempMax = nozzleTempMax
        }
        if let colorHex, colorHex.caseInsensitiveCompare(form.colorHex) == .orderedSame {
            extras.rgba = rgba?.uppercased()
            extras.extraColors = extraColors
            extras.effectType = effectType
        }
        return extras
    }
}

/// The SpoolBuddy messages Bambuddy broadcasts on `/api/v1/ws` (see its
/// `backend/app/api/routes/spoolbuddy.py`). Every other message on the socket is ignored.
nonisolated enum SpoolBuddyEvent: Equatable, Sendable {
    case tagMatched(deviceID: String, tagUID: String, trayUUID: String?, spool: SpoolBuddyMatchedSpoolDTO)
    /// A tag no spool carries. `trayUUID` is only set for a genuine Bambu tag, and `tagData` only
    /// when Bambuddy could decode one (see `SpoolBuddyTagDataDTO`).
    case unknownTag(deviceID: String, tagUID: String, trayUUID: String?, tagType: String?, tagData: SpoolBuddyTagDataDTO? = nil)
    case tagRemoved(deviceID: String, tagUID: String)
    /// The scale's gross reading: filament plus the empty spool.
    case weight(deviceID: String, grams: Double, stable: Bool)
    /// The tag was read but the lookup failed — `spoolmanUnavailable` when Bambuddy couldn't reach
    /// Spoolman, which says nothing about whether the tag is known.
    case lookupError(deviceID: String, spoolmanUnavailable: Bool)
    case online(deviceID: String, hostname: String?)
    case offline(deviceID: String)

    var deviceID: String {
        switch self {
        case .tagMatched(let id, _, _, _), .unknownTag(let id, _, _, _, _), .tagRemoved(let id, _),
             .weight(let id, _, _), .lookupError(let id, _), .online(let id, _), .offline(let id):
            id
        }
    }

    nonisolated private struct Envelope: Decodable, Sendable {
        var type: String
        var deviceId: String?
        var tagUid: String?
        var trayUuid: String?
        var tagType: String?
        var spool: SpoolBuddyMatchedSpoolDTO?
        var weightGrams: Double?
        var stable: Bool?
        var hostname: String?
        var context: String?
    }

    /// Decoded on its own, so a `tag_data` this build doesn't understand costs only the prefill,
    /// never the unknown-tag event itself.
    nonisolated private struct TagDataEnvelope: Decodable, Sendable {
        var tagData: SpoolBuddyTagDataDTO?
    }

    /// Nil for anything that isn't a well-formed SpoolBuddy event.
    static func decode(_ data: Data) -> SpoolBuddyEvent? {
        let decoder = BambuddyAPIClient.makeDecoder()
        guard let e = try? decoder.decode(Envelope.self, from: data), let device = e.deviceId else { return nil }
        switch e.type {
        case "spoolbuddy_tag_matched":
            guard let tag = e.tagUid, let spool = e.spool else { return nil }
            return .tagMatched(deviceID: device, tagUID: tag, trayUUID: e.trayUuid, spool: spool)
        case "spoolbuddy_unknown_tag":
            guard let tag = e.tagUid else { return nil }
            let tagData = (try? decoder.decode(TagDataEnvelope.self, from: data))?.tagData
            return .unknownTag(deviceID: device, tagUID: tag, trayUUID: e.trayUuid, tagType: e.tagType, tagData: tagData)
        case "spoolbuddy_tag_removed":
            guard let tag = e.tagUid else { return nil }
            return .tagRemoved(deviceID: device, tagUID: tag)
        case "spoolbuddy_weight":
            guard let grams = e.weightGrams else { return nil }
            return .weight(deviceID: device, grams: grams, stable: e.stable ?? false)
        case "spoolbuddy_lookup_error":
            return .lookupError(deviceID: device, spoolmanUnavailable: false)
        case "spoolman_unavailable":
            // Also sent for Spoolman outages that have nothing to do with a scan.
            guard e.context == "nfc_tag_scanned" else { return nil }
            return .lookupError(deviceID: device, spoolmanUnavailable: true)
        case "spoolbuddy_online":
            return .online(deviceID: device, hostname: e.hostname)
        case "spoolbuddy_offline":
            return .offline(deviceID: device)
        default:
            return nil
        }
    }
}

// MARK: - WebSocket

/// One open socket. A seam for tests; the app uses `URLSessionBambuddyWebSocket`.
protocol BambuddyWebSocket: AnyObject, Sendable {
    /// The next text message. Throws once the socket is closed.
    func receive() async throws -> String
    func send(_ text: String) async throws
    func cancel()
}

final class URLSessionBambuddyWebSocket: BambuddyWebSocket {
    private let task: URLSessionWebSocketTask

    init(url: URL, session: URLSession = .shared) {
        task = session.webSocketTask(with: url)
        task.resume()
    }

    func receive() async throws -> String {
        switch try await task.receive() {
        case .string(let text): text
        case .data(let data): String(decoding: data, as: UTF8.self)
        @unknown default: ""
        }
    }

    func send(_ text: String) async throws {
        try await task.send(.string(text))
    }

    func cancel() {
        task.cancel(with: .goingAway, reason: nil)
    }
}

/// Bambuddy's live event socket, kept open with reconnects until `stop()`.
///
/// Every connection attempt mints a new token: Bambuddy refuses an expired one by dropping the
/// handshake, which looks no different from a network failure, so a cached token could fail
/// forever. Failed attempts back off exponentially (see `backoff(attempt:)`), and the count resets
/// once a connection answers. Run it only while something on screen needs it — iOS drops sockets
/// of a backgrounded app anyway.
@Observable
final class BambuddyEventStream {
    enum State: Equatable {
        case idle
        case connecting
        case connected
        /// Waiting to retry after `attempt` failures in a row.
        case retrying(attempt: Int, reason: String?)
    }

    private(set) var state: State = .idle
    /// Called for each SpoolBuddy event, on the main actor.
    @ObservationIgnored var onEvent: ((SpoolBuddyEvent) -> Void)?

    @ObservationIgnored private let baseURL: URL
    @ObservationIgnored private let fetchToken: () async throws -> String?
    @ObservationIgnored private let makeSocket: (URL) -> BambuddyWebSocket
    @ObservationIgnored private let sleep: (Duration) async throws -> Void
    @ObservationIgnored private let pingInterval: Duration
    @ObservationIgnored nonisolated(unsafe) private var runTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var socket: (any BambuddyWebSocket)?
    @ObservationIgnored private var runGeneration: UInt64 = 0

    init(
        baseURL: URL,
        fetchToken: @escaping () async throws -> String?,
        makeSocket: @escaping (URL) -> BambuddyWebSocket = { URLSessionBambuddyWebSocket(url: $0) },
        sleep: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        pingInterval: Duration = .seconds(25)
    ) {
        self.baseURL = baseURL
        self.fetchToken = fetchToken
        self.makeSocket = makeSocket
        self.sleep = sleep
        self.pingInterval = pingInterval
    }

    convenience init(client: BambuddyAPIClient) {
        self.init(baseURL: client.baseURL, fetchToken: { try await client.webSocketToken() })
    }

    nonisolated deinit {
        runTask?.cancel()
        if let socket {
            Task { @MainActor in
                socket.cancel()
            }
        }
    }

    func start() {
        guard runTask == nil else { return }
        runGeneration &+= 1
        let generation = runGeneration
        runTask = Task { [weak self] in
            await self?.run()
            guard let self, self.runGeneration == generation else { return }
            self.runTask = nil
        }
    }

    func stop() {
        runGeneration &+= 1
        runTask?.cancel()
        runTask = nil
        socket?.cancel()
        socket = nil
        state = .idle
    }

    /// 1, 2, 4, 8, 16, then 30 seconds between attempts.
    static func backoff(attempt: Int) -> Duration {
        .seconds(min(30, 1 << min(max(attempt - 1, 0), 5)))
    }

    /// `/api/v1/ws` under `baseURL` (which may carry a path prefix behind a reverse proxy), on
    /// `ws`/`wss` to match `http`/`https`.
    static func webSocketURL(baseURL: URL, token: String?) -> URL? {
        guard var components = URLComponents(url: baseURL.appendingPathComponent("/api/v1/ws"), resolvingAgainstBaseURL: false) else { return nil }
        switch components.scheme?.lowercased() {
        case "https": components.scheme = "wss"
        case "http": components.scheme = "ws"
        default: return nil
        }
        if let token { components.queryItems = [URLQueryItem(name: "token", value: token)] }
        return components.url
    }

    /// Connects and reconnects until cancelled, or until the sleeper throws.
    func run() async {
        var failures = 0
        while !Task.isCancelled {
            if failures == 0 { state = .connecting }
            var reason: String?
            do {
                guard let url = Self.webSocketURL(baseURL: baseURL, token: try await fetchToken()) else {
                    throw BambuddyAPIError.notConfigured
                }
                try Task.checkCancellation()
                let socket = makeSocket(url)
                self.socket = socket
                let pingInterval = pingInterval
                // An immediate ping, so the pong confirms the connection even when no printer
                // status follows; then one now and then, so idle proxies don't drop the socket.
                let pinger = Task {
                    while !Task.isCancelled {
                        try? await socket.send(#"{"type":"ping"}"#)
                        try? await Task.sleep(for: pingInterval)
                    }
                }
                defer {
                    pinger.cancel()
                    socket.cancel()
                }
                while !Task.isCancelled {
                    let text = try await socket.receive()
                    if state != .connected {
                        failures = 0
                        state = .connected
                    }
                    if let event = SpoolBuddyEvent.decode(Data(text.utf8)) {
                        onEvent?(event)
                    }
                }
            } catch {
                reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            socket = nil
            if Task.isCancelled { break }
            failures += 1
            state = .retrying(attempt: failures, reason: reason)
            do {
                try await sleep(Self.backoff(attempt: failures))
            } catch {
                break
            }
        }
    }
}
