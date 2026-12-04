import CoreGraphics
import Foundation
import FoundationModels
import ImageIO
import os

@Generable(description: "Structured filament spool label details read from a spool box or label photo.")
struct ExtractedFilamentLabel: Sendable, Equatable {
    @Guide(description: "Filament manufacturer or brand name, e.g. Bambu Lab, Polymaker, eSUN, Prusament, Overture, Elegoo, Sunlu, Hatchbox. Nil if absent.")
    var brand: String?

    @Guide(description: "Base plastic material, e.g. PLA, PETG, ABS, TPU, ASA, PC, PA, PVA, HIPS, PA-CF, PETG-CF, PLA-CF. Nil if uncertain.")
    var material: String?

    @Guide(description: "Product line or variant printed on the label, e.g. Basic, Matte, Silk, HF, Tough, Galaxy, Marble, Glow. Nil if absent.")
    var subtype: String?

    @Guide(description: "Filament color name in plain English, e.g. Matte Charcoal, Jade White, Fire Engine Red. Nil if absent.")
    var colorName: String?

    @Guide(description: "6-digit sRGB hex color code starting with #, e.g. #1F2937, matching the printed color swatch or name. Nil if unknown.")
    var colorHex: String?

    @Guide(description: "Net filament weight in grams as an integer, typically 250, 500, 750, 1000, 2000, or 3000. Nil if absent.")
    var netWeightGrams: Int?

    @Guide(description: "Minimum recommended nozzle printing temperature in degrees Celsius (150-350). Nil if not printed.")
    var nozzleTempMin: Int?

    @Guide(description: "Maximum recommended nozzle printing temperature in degrees Celsius (150-350). Nil if not printed.")
    var nozzleTempMax: Int?

    @Guide(description: "Optional visual finish from this exact list: matte, silk, sparkle, glow, wood, marble, galaxy, metal, translucent, rainbow, dual-color, tri-color, multicolor, gradient. Nil for standard gloss/plain.")
    var effectType: String?
}

struct SanitizedFilamentLabel: Sendable, Equatable {
    var brand: String?
    var material: String?
    var subtype: String?
    var colorName: String?
    var colorHex: String?
    var netWeightGrams: Int?
    var nozzleTempMin: Int?
    var nozzleTempMax: Int?
    var effectType: String?

    var hasAnyField: Bool {
        brand != nil || material != nil || subtype != nil || colorName != nil
            || colorHex != nil || netWeightGrams != nil || nozzleTempMin != nil
            || nozzleTempMax != nil || effectType != nil
    }
}

enum FilamentAILabelExtractor {
    private static let placeholderValues: Set<String> = [
        "unknown", "n/a", "na", "none", "null", "nil", "unspecified", "-", "--"
    ]

    private static let validEffects: Set<String> = [
        "sparkle", "wood", "marble", "glow", "matte", "silk", "galaxy",
        "rainbow", "metal", "translucent", "gradient", "dual-color", "tri-color", "multicolor"
    ]

    static var isModelAvailable: Bool {
        SystemLanguageModel.default.isAvailable
    }

    static func extract(
        ocrText: String,
        image: CGImage? = nil,
        orientation: CGImagePropertyOrientation = .up
    ) async -> SanitizedFilamentLabel? {
        let trimmedOCR = ocrText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SystemLanguageModel.default.isAvailable else { return nil }
        guard !trimmedOCR.isEmpty || image != nil else { return nil }

        let instructions = """
        You extract structured 3D-printer filament spool metadata strictly from the provided spool box or label photo and OCR text.
        Never guess or invent values that aren't supported by the label. Leave absent fields nil.
        Keep brand and colorName concise without marketing slogans. Return weights in grams and nozzle temperatures in Celsius.
        """

        let session = LanguageModelSession(instructions: instructions)
        let options = GenerationOptions(temperature: 0.1)

        do {
            let extracted: ExtractedFilamentLabel
            if #available(iOS 27.0, *), let image {
                let response = try await session.respond(
                    generating: ExtractedFilamentLabel.self,
                    options: options
                ) {
                    Attachment(image, orientation: orientation)
                    "Extract filament spool metadata from this label image. OCR text detected by Vision:\n\(trimmedOCR)"
                }
                extracted = response.content
            } else {
                guard !trimmedOCR.isEmpty else { return nil }
                let response = try await session.respond(
                    to: "Extract filament spool metadata from this OCR label text:\n\(trimmedOCR)",
                    generating: ExtractedFilamentLabel.self,
                    options: options
                )
                extracted = response.content
            }
            let sanitized = sanitize(extracted)
            return sanitized.hasAnyField ? sanitized : nil
        } catch {
            AppLog.ai.error("FoundationModels label extraction failed: \(error.localizedDescription, privacy: .private)")
            return nil
        }
    }

    static func sanitize(_ raw: ExtractedFilamentLabel) -> SanitizedFilamentLabel {
        let brand = cleanText(raw.brand, maxLength: 60)
        let material = cleanText(raw.material, maxLength: 50).map { canonicalMaterial($0) }
        let subtype = cleanText(raw.subtype, maxLength: 60)
        let colorName = cleanText(raw.colorName, maxLength: 60)
        let colorHex = sanitizeHex(raw.colorHex)

        let netWeightGrams: Int? = if let grams = raw.netWeightGrams, (50...10_000).contains(grams) {
            grams
        } else {
            nil
        }

        var minTemp = raw.nozzleTempMin.flatMap { (150...350).contains($0) ? $0 : nil }
        var maxTemp = raw.nozzleTempMax.flatMap { (150...350).contains($0) ? $0 : nil }
        if let lo = minTemp, let hi = maxTemp, lo > hi {
            minTemp = hi
            maxTemp = lo
        }

        let effectType = cleanText(raw.effectType, maxLength: 30)
            .map { $0.lowercased().replacingOccurrences(of: " ", with: "-") }
            .flatMap { validEffects.contains($0) ? $0 : nil }

        return SanitizedFilamentLabel(
            brand: brand,
            material: material,
            subtype: subtype,
            colorName: colorName,
            colorHex: colorHex,
            netWeightGrams: netWeightGrams,
            nozzleTempMin: minTemp,
            nozzleTempMax: maxTemp,
            effectType: effectType
        )
    }

    @discardableResult
    static func merge(
        _ ai: SanitizedFilamentLabel,
        into result: inout ScannedResult,
        hadExplicitMaterial: Bool,
        hadExplicitWeight: Bool
    ) -> Bool {
        var changed = false

        if result.brand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let brand = ai.brand {
            result.brand = brand
            changed = true
        }
        if !hadExplicitMaterial, let material = ai.material, !material.isEmpty {
            result.material = material
            changed = true
        }
        if result.subtype == nil || result.subtype?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true,
           let subtype = ai.subtype {
            result.subtype = subtype
            changed = true
        }
        if result.colorName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let colorName = ai.colorName {
            result.colorName = colorName
            changed = true
        }
        if result.colorHex == "#808080", let colorHex = ai.colorHex {
            result.colorHex = colorHex
            changed = true
        }
        if !hadExplicitWeight, let weight = ai.netWeightGrams {
            result.netWeightGrams = weight
            changed = true
        }
        if result.nozzleTempMin == nil, let minTemp = ai.nozzleTempMin {
            result.nozzleTempMin = minTemp
            changed = true
        }
        if result.nozzleTempMax == nil, let maxTemp = ai.nozzleTempMax {
            result.nozzleTempMax = maxTemp
            changed = true
        }
        if result.effectType == nil, let effect = ai.effectType {
            result.effectType = effect
            changed = true
        }

        return changed
    }

    private static func cleanText(_ value: String?, maxLength: Int) -> String? {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if placeholderValues.contains(raw.lowercased()) {
            return nil
        }
        return String(raw.prefix(maxLength))
    }

    private static func sanitizeHex(_ value: String?) -> String? {
        guard let cleaned = cleanText(value, maxLength: 16) else { return nil }
        let hex = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "#")).uppercased()
        guard hex.count == 6, hex.allSatisfy(\.isHexDigit) else { return nil }
        return "#\(hex)"
    }

    /// Mirrors `BambuddyMaterials.canonical(_:)` in a `nonisolated`-safe form.
    private static func canonicalMaterial(_ raw: String) -> String {
        let common = ["PLA", "PETG", "ABS", "TPU", "ASA", "PC", "PA", "PVA", "HIPS", "PA-CF", "PETG-CF", "PLA-CF"]
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let upper = trimmed.uppercased().replacingOccurrences(of: " ", with: "-")
        if let listed = common.first(where: { $0 == upper }) { return listed }
        let nylon = ["NYLON", "PA6", "PA12", "PA66"]
        if nylon.contains(upper) { return "PA" }
        if nylon.contains(where: { upper == "\($0)-CF" }) { return "PA-CF" }
        return String(trimmed.prefix(50))
    }
}
