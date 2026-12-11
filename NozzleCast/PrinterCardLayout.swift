import SwiftUI

/// How the Monitor tab arranges printer cards in NozzleCast's Liquid Glass fleet view.
/// Picked from the Monitor header or Settings; both read and write `@AppStorage(PrinterCardLayout.storageKey)`.
enum PrinterCardLayout: CaseIterable, Identifiable, RawRepresentable, Hashable {
    /// Camera-first hero Liquid Glass cards with floating HUDs and inline quick controls.
    case studio
    /// Compact 2-column modular Bento Glass tiles with circular progress rings for multi-printer farms.
    case bento

    static let storageKey = "printerCardLayout"

    var rawValue: String {
        switch self {
        case .studio: "studio"
        case .bento: "bento"
        }
    }

    init?(rawValue: String) {
        switch rawValue {
        case "studio", "classic", "hero":
            self = .studio
        case "bento", "twinTiles", "pictureInPicture":
            self = .bento
        default:
            return nil
        }
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .studio: String(localized: "Studio Lens", comment: "Printer card layout: camera-first Liquid Glass cards")
        case .bento: String(localized: "Bento Command", comment: "Printer card layout: compact 2-column modular glass tiles")
        }
    }

    var systemImage: String {
        switch self {
        case .studio: "rectangle.grid.1x2"
        case .bento: "square.grid.2x2"
        }
    }
}
