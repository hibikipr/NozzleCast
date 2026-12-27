import CoreText
import Foundation
import NiimbotLabel
import os
import UIKit

/// The typeface printed on spool labels: Barlow Semi Condensed (SIL Open Font License 1.1, see
/// `Fonts/BarlowSemiCondensed-OFL.txt`), Bold for the material line, SemiBold for brand and spool
/// ID, and Medium for the colour name so stems stay at least 2 px on a 203 dpi thermal head. The
/// fonts are registered for this process on first use, so they need no Info.plist entry. If they
/// are missing or fail to register, labels fall back to the system font. Characters Barlow Semi
/// Condensed lacks (CJK, for example) fall back through Core Text's usual cascade, in measuring
/// and drawing alike.
nonisolated enum LabelFonts {
    static let boldName = "BarlowSemiCondensed-Bold"
    static let semiboldName = "BarlowSemiCondensed-SemiBold"
    static let regularName = "BarlowSemiCondensed-Medium"

    /// True when all label font weights are registered and usable.
    static let isAvailable: Bool = {
        for name in [boldName, semiboldName, regularName] {
            if UIFont(name: name, size: 12) != nil { continue }
            let url: URL? = Bundle.main.url(forResource: name, withExtension: "ttf")
                ?? Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts")
            guard let url else {
                AppLog.labelPrinter.error("Label font \(name, privacy: .public) is not in the app bundle")
                return false
            }
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                let message: String = error.map { String(describing: $0.takeRetainedValue()) } ?? "unknown"
                AppLog.labelPrinter.error("Label font \(name, privacy: .public) failed to register: \(message, privacy: .public)")
            }
            if UIFont(name: name, size: 12) == nil { return false }
        }
        return true
    }()

    /// The label font at `size` pixels (one canvas pixel is one point at scale 1).
    static func font(size: Double, weight: LabelFontWeight) -> UIFont {
        let pointSize = CGFloat(size)
        let name: String
        let fallbackWeight: UIFont.Weight
        switch weight {
        case .bold:
            name = boldName
            fallbackWeight = .bold
        case .semibold:
            name = semiboldName
            fallbackWeight = .semibold
        case .regular:
            name = regularName
            fallbackWeight = .medium
        }
        if isAvailable, let font = UIFont(name: name, size: pointSize) {
            return font
        }
        return UIFont.systemFont(ofSize: pointSize, weight: fallbackWeight)
    }

    /// Backwards-compatible helper mapping `bold` to `.bold` or `.regular`.
    static func font(size: Double, bold: Bool) -> UIFont {
        font(size: size, weight: bold ? .bold : .regular)
    }
}
