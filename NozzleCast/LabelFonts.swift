import CoreText
import Foundation
import os
import UIKit

/// The typeface printed on spool labels: Outfit (SIL Open Font License 1.1, see
/// `Fonts/Outfit-OFL.txt`), SemiBold for bold lines and Regular for the rest. It is a geometric
/// sans with open shapes and even strokes, close to the NIIMBOT app's own templates, and its
/// Regular weight keeps 2 px stems at label sizes so nothing breaks up on a 203 dpi head. The fonts
/// are registered for this process on first use, so they need no Info.plist entry. If they are
/// missing or fail to register, labels fall back to the system font. Characters Outfit lacks (CJK,
/// for example) fall back through Core Text's usual cascade, in measuring and drawing alike.
nonisolated enum LabelFonts {
    static let boldName = "Outfit-SemiBold"
    static let regularName = "Outfit-Regular"

    /// True when both label fonts are registered and usable.
    static let isAvailable: Bool = {
        for name in [boldName, regularName] {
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
    static func font(size: Double, bold: Bool) -> UIFont {
        let pointSize = CGFloat(size)
        if isAvailable, let font = UIFont(name: bold ? boldName : regularName, size: pointSize) {
            return font
        }
        return UIFont.systemFont(ofSize: pointSize, weight: bold ? .bold : .regular)
    }
}
