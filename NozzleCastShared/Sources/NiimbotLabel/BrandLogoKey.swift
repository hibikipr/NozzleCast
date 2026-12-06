import Foundation

/// The key a brand's saved label logo is stored under, so one logo is reused on every spool of that
/// brand however the brand is typed: "Bambu Lab", "BambuLab" and "bambu-lab" share one logo.
public enum BrandLogoKey {
    /// Longest key, in characters; it is also a file name.
    public static let maxLength: Int = 64

    /// Lowercased, accents removed, only letters and digits kept. nil for a brand with none.
    public static func make(_ brand: String) -> String? {
        let folded: String = brand.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
        var key: String = ""
        for scalar in folded.unicodeScalars where CharacterSet.alphanumerics.contains(scalar) {
            key.unicodeScalars.append(scalar)
            if key.count >= maxLength { break }
        }
        return key.isEmpty ? nil : key
    }
}
