import Foundation

// Pure layout for a filament-spool label on a NIIMBOT D110. Decides WHAT goes WHERE on the
// canvas, as a person reads it (landscape). Text width comes from an injected measurer so this
// file stays free of UIKit/CoreGraphics; the app-side renderer draws the result with real fonts.

/// A label stock size. `widthMm` runs across the print head, `lengthMm` along the feed.
public struct LabelSize: Hashable, Sendable {
    /// Width across the print head, in millimetres.
    public let widthMm: Int
    /// Length along the feed, in millimetres.
    public let lengthMm: Int

    /// The D110 prints at 203 dpi, which is 8 dots per millimetre.
    public static let pixelsPerMm = 8

    public init(widthMm: Int, lengthMm: Int) {
        self.widthMm = widthMm
        self.lengthMm = lengthMm
    }

    /// The label is read landscape, so its length runs horizontally.
    public var canvasWidthPx: Int {
        lengthMm * LabelSize.pixelsPerMm
    }

    /// The label is read landscape, so its width across the head runs vertically.
    public var canvasHeightPx: Int {
        widthMm * LabelSize.pixelsPerMm
    }

    /// For UI text, for example "12 x 22 mm".
    public var displayName: String {
        "\(widthMm) x \(lengthMm) mm"
    }

    public static let d110_12x22 = LabelSize(widthMm: 12, lengthMm: 22)
    public static let d110_12x30 = LabelSize(widthMm: 12, lengthMm: 30)
    public static let d110_12x40 = LabelSize(widthMm: 12, lengthMm: 40)
    public static let d110_12x50 = LabelSize(widthMm: 12, lengthMm: 50)
}

/// The text the label shows. Empty or whitespace-only fields are left off the label.
public struct SpoolLabelContent: Equatable, Sendable {
    /// Brand name, for example "Bambu Lab". Drawn bold.
    public var brand: String
    /// Material line, for example "PLA Basic". Drawn bold.
    public var materialLine: String
    /// Colour name. Drawn regular.
    public var colorName: String
    /// Optional spool identifier, shown as "#<spoolID>" when `SpoolLabelOptions.showSpoolID` is set.
    public var spoolID: String?

    public init(
        brand: String = "",
        materialLine: String = "",
        colorName: String = "",
        spoolID: String? = nil
    ) {
        self.brand = brand
        self.materialLine = materialLine
        self.colorName = colorName
        self.spoolID = spoolID
    }
}

/// Switches and sizing limits for the layout. All geometry is in canvas pixels.
public struct SpoolLabelOptions: Equatable, Sendable {
    /// Whether to reserve a square on the right for a QR code.
    public var includeQR: Bool
    /// What the QR code encodes, for example a deep link. Built by the caller. The layout only
    /// reserves space for it; the renderer draws it from this same value.
    public var qrPayload: String?
    /// Whether to show "#<spoolID>" when the content has a spool ID.
    public var showSpoolID: Bool
    /// Margin on every side of the canvas, in pixels.
    public var margin: Double
    /// Smallest font size before text is truncated with an ellipsis, in pixels.
    public var minFontSize: Double
    /// Largest font size, in pixels.
    public var maxFontSize: Double
    /// When no QR code is placed, put the brand in a short header row at the top right (as a logo
    /// when `brandLogoAspectRatio` is set, otherwise as bold text), with the spool number (when
    /// it is switched on) at the top left, above a larger material line and the colour name. When a QR
    /// code is placed this is ignored and the label keeps its stacked text lines.
    public var brandHeader: Bool
    /// Width divided by height of the brand's logo image, or nil when the brand has no logo. Only
    /// used with `brandHeader`; the renderer draws the logo into `SpoolLabelLayout.logoFrame`.
    public var brandLogoAspectRatio: Double?

    public init(
        includeQR: Bool = false,
        qrPayload: String? = nil,
        showSpoolID: Bool = false,
        margin: Double = 4,
        minFontSize: Double = 12,
        maxFontSize: Double = 30,
        brandHeader: Bool = false,
        brandLogoAspectRatio: Double? = nil
    ) {
        self.includeQR = includeQR
        self.qrPayload = qrPayload
        self.showSpoolID = showSpoolID
        self.margin = margin
        self.minFontSize = minFontSize
        self.maxFontSize = maxFontSize
        self.brandHeader = brandHeader
        self.brandLogoAspectRatio = brandLogoAspectRatio
    }
}

/// Semantic font weight for a label text line.
public enum LabelFontWeight: Equatable, Hashable, Sendable {
    case regular
    case semibold
    case bold
}

/// Returns the rendered width in pixels of `text` at `fontSize`.
public typealias LabelTextMeasurer = @Sendable (_ text: String, _ fontSize: Double, _ bold: Bool) -> Double

/// Returns the rendered width in pixels of `text` at `fontSize` for a specific semantic weight.
public typealias WeightedLabelTextMeasurer = @Sendable (_ text: String, _ fontSize: Double, _ weight: LabelFontWeight) -> Double

/// A rectangle on the canvas, in pixels, with its origin at the top left.
public struct LabelRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// One line of text with its font size and slot.
public struct PlacedLabelText: Equatable, Sendable {
    /// The text to draw. May be shortened with a trailing ellipsis.
    public var text: String
    public var bold: Bool
    public var weight: LabelFontWeight
    public var fontSize: Double
    /// The text box. Its height is the line's slot height.
    public var frame: LabelRect
    /// True when `text` was shortened to fit.
    public var wasTruncated: Bool

    public init(
        text: String,
        bold: Bool,
        fontSize: Double,
        frame: LabelRect,
        wasTruncated: Bool,
        weight: LabelFontWeight? = nil
    ) {
        self.text = text
        self.bold = bold
        self.weight = weight ?? (bold ? .bold : .regular)
        self.fontSize = fontSize
        self.frame = frame
        self.wasTruncated = wasTruncated
    }
}

/// The complete placement of a spool label.
public struct SpoolLabelLayout: Equatable, Sendable {
    public var canvasWidth: Int
    public var canvasHeight: Int
    /// Text lines, top to bottom, in reading order.
    public var lines: [PlacedLabelText]
    /// Where the QR code goes, or nil when there is none.
    public var qrFrame: LabelRect?
    /// Why a requested QR code was left off, or nil.
    public var qrOmittedReason: String?
    /// Where the brand logo goes, in whole pixels and with the logo's aspect ratio, or nil when
    /// there is none. Only set in the brand-header layout (see `SpoolLabelOptions.brandHeader`).
    public var logoFrame: LabelRect?

    public init(
        canvasWidth: Int,
        canvasHeight: Int,
        lines: [PlacedLabelText],
        qrFrame: LabelRect?,
        qrOmittedReason: String?,
        logoFrame: LabelRect? = nil
    ) {
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
        self.lines = lines
        self.qrFrame = qrFrame
        self.qrOmittedReason = qrOmittedReason
        self.logoFrame = logoFrame
    }

    /// Height of the brand-header row as a share of the inner height: 24 px on a 12 mm label,
    /// the 3 mm a solid logo mark still reads at.
    public static let headerHeightFraction: Double = 0.27
    /// The most of the inner width the logo or brand text may take in the header row.
    public static let headerBrandWidthFraction: Double = 0.55
    /// Share of the body (below the header) given to the material line; the colour name gets the rest.
    public static let headerMaterialFraction: Double = 0.53

    /// Smallest module size, in pixels, that a QR code is drawn at.
    public static let minimumQRModulePixels: Int = 2

    /// Modules per side of the smallest QR code (error correction L, byte mode) that holds
    /// `byteCount` bytes, or nil if it is longer than version 10 can. The renderer reads the real
    /// module count from the generated code; this is only used to reserve space, and it is never
    /// smaller than the real one.
    public static func estimatedQRModules(byteCount: Int) -> Int? {
        let capacities: [Int] = [17, 32, 53, 78, 106, 134, 154, 192, 230, 271]
        for (index, capacity) in capacities.enumerated() where byteCount <= capacity {
            return 21 + 4 * index
        }
        return nil
    }

    public static func make(
        content: SpoolLabelContent,
        size: LabelSize,
        options: SpoolLabelOptions,
        measure: LabelTextMeasurer
    ) -> SpoolLabelLayout {
        make(content: content, size: size, options: options) { text, fontSize, weight in
            measure(text, fontSize, weight != .regular)
        }
    }

    public static func make(
        content: SpoolLabelContent,
        size: LabelSize,
        options: SpoolLabelOptions,
        measureWeighted measure: WeightedLabelTextMeasurer
    ) -> SpoolLabelLayout {
        let canvasW: Double = Double(size.canvasWidthPx)
        let canvasH: Double = Double(size.canvasHeightPx)

        // Clamp the margin so that the inner area is never negative and every frame stays on the canvas.
        let marginLimit: Double = min(canvasW, canvasH) / 2
        let margin: Double = max(0, min(options.margin, marginLimit))
        let innerW: Double = canvasW - 2 * margin
        let innerH: Double = canvasH - 2 * margin

        // Text fields in reading order. Empty fields are dropped here.
        let fields: [LabelField] = textFields(content: content, options: options)

        // QR code: a square on the right, vertically centred, with a gap of `margin`. Its side is a
        // whole number of pixels per module so the renderer can draw crisp squares; modules smaller
        // than 2 px don't scan reliably off a thermal head, so then the QR is left off instead.
        var qrFrame: LabelRect? = nil
        var qrOmittedReason: String? = nil
        var textWidth: Double = innerW
        let payload: String = trimmed(options.qrPayload ?? "")
        if options.includeQR && !payload.isEmpty {
            let minimumTextArea: Double = 0.45 * canvasW
            let maxSide: Double = min(innerH, innerW - margin - minimumTextArea)
            if let modules = SpoolLabelLayout.estimatedQRModules(byteCount: payload.utf8.count),
               maxSide >= Double(modules * SpoolLabelLayout.minimumQRModulePixels) {
                let moduleSize: Double = (maxSide / Double(modules)).rounded(.down)
                let side: Double = Double(modules) * moduleSize
                qrFrame = LabelRect(x: canvasW - margin - side, y: margin + (innerH - side) / 2, width: side, height: side)
                textWidth = innerW - side - margin
            } else {
                qrOmittedReason = "The label is too small for a scannable QR code plus text, so the QR code was left off."
            }
        }

        if options.brandHeader && qrFrame == nil {
            return headerLayout(
                content: content,
                size: size,
                options: options,
                margin: margin,
                measure: measure,
                qrOmittedReason: qrOmittedReason
            )
        }

        // Text lines. Each semantic field receives a proportional slot and font scale so the
        // material line leads the hierarchy instead of letting a short colour name dominate.
        // Fit the material line first so a width-constrained material caps brand and colour too.
        var lines: [PlacedLabelText] = []
        if !fields.isEmpty {
            let minFont: Double = options.minFontSize
            let totalWeight: Double = fields.reduce(0) { $0 + $1.slotWeight }
            var y: Double = margin
            let bottom: Double = margin + innerH

            var frames: [LabelRect] = []
            var startFonts: [Double] = []
            for (index, field) in fields.enumerated() {
                let slot: Double
                if index == fields.count - 1 {
                    slot = max(0, bottom - y)
                } else {
                    slot = max(0, (innerH * field.slotWeight / totalWeight).rounded())
                }
                let fontCap: Double = min(options.maxFontSize, slot * field.fontScale)
                let startFont: Double = max(minFont, fontCap.rounded(.down))

                frames.append(LabelRect(
                    x: margin,
                    y: y,
                    width: textWidth,
                    height: slot
                ))
                startFonts.append(startFont)
                y += slot
            }

            var fittedResults: [PlacedLabelText?] = Array(repeating: nil, count: fields.count)
            var materialFontSize: Double? = nil

            if let materialIndex = fields.firstIndex(where: { $0.kind == .material }) {
                let field = fields[materialIndex]
                let placed = fitted(
                    field.text,
                    weight: field.weight,
                    start: startFonts[materialIndex],
                    minFont: minFont,
                    maxWidth: textWidth,
                    measure: measure
                )
                materialFontSize = placed.fontSize
                fittedResults[materialIndex] = PlacedLabelText(
                    text: placed.text,
                    bold: field.bold,
                    fontSize: placed.fontSize,
                    frame: frames[materialIndex],
                    wasTruncated: placed.wasTruncated,
                    weight: field.weight
                )
            }

            for (index, field) in fields.enumerated() where fittedResults[index] == nil {
                var startFont: Double = startFonts[index]
                if let materialFontSize {
                    switch field.kind {
                    case .brand:
                        startFont = min(startFont, max(minFont, materialFontSize - 1))
                    case .color, .spoolID:
                        startFont = min(startFont, max(minFont, materialFontSize))
                    case .material:
                        break
                    }
                }

                // Shrink one pixel at a time until the text fits or the minimum is reached.
                let placed = fitted(
                    field.text,
                    weight: field.weight,
                    start: startFont,
                    minFont: minFont,
                    maxWidth: textWidth,
                    measure: measure
                )

                fittedResults[index] = PlacedLabelText(
                    text: placed.text,
                    bold: field.bold,
                    fontSize: placed.fontSize,
                    frame: frames[index],
                    wasTruncated: placed.wasTruncated,
                    weight: field.weight
                )
            }

            lines = fittedResults.compactMap { $0 }
        }

        return SpoolLabelLayout(
            canvasWidth: size.canvasWidthPx,
            canvasHeight: size.canvasHeightPx,
            lines: lines,
            qrFrame: qrFrame,
            qrOmittedReason: qrOmittedReason
        )
    }

    // MARK: - Brand header

    /// The layout without a QR code: brand logo (or brand text) at the top right, the spool number
    /// (when switched on) at the top left, then a large bold material line and the colour name below.
    private static func headerLayout(
        content: SpoolLabelContent,
        size: LabelSize,
        options: SpoolLabelOptions,
        margin: Double,
        measure: WeightedLabelTextMeasurer,
        qrOmittedReason: String?
    ) -> SpoolLabelLayout {
        let canvasW: Double = Double(size.canvasWidthPx)
        let canvasH: Double = Double(size.canvasHeightPx)
        let innerW: Double = canvasW - 2 * margin
        let innerH: Double = canvasH - 2 * margin
        let headerH: Double = (innerH * headerHeightFraction).rounded()
        let brandBoxW: Double = (innerW * headerBrandWidthFraction).rounded(.down)
        let right: Double = canvasW - margin
        let minFont: Double = options.minFontSize
        let headerFont: Double = min(options.maxFontSize, (headerH * 0.75).rounded(.down))

        var lines: [PlacedLabelText] = []
        var logoFrame: LabelRect? = nil
        // Width taken at the right of the header by the logo or brand text.
        var usedRight: Double = 0
        var brandLine: PlacedLabelText? = nil

        let brand: String = trimmed(content.brand)
        if !brand.isEmpty {
            if let aspect = options.brandLogoAspectRatio, aspect.isFinite, aspect > 0, headerH >= 1, brandBoxW >= 1 {
                var logoH: Double = headerH
                var logoW: Double = (logoH * aspect).rounded()
                if logoW > brandBoxW {
                    logoW = brandBoxW
                    logoH = (logoW / aspect).rounded()
                }
                logoW = max(1, logoW)
                logoH = max(1, min(headerH, logoH))
                let y: Double = margin + ((headerH - logoH) / 2).rounded(.down)
                logoFrame = LabelRect(x: right - logoW, y: y, width: logoW, height: logoH)
                usedRight = logoW
            } else {
                let fontMin: Double = min(minFont, headerFont)
                let placed = fitted(brand, weight: .semibold, start: headerFont, minFont: fontMin, maxWidth: brandBoxW, measure: measure)
                let width: Double = min(brandBoxW, measure(placed.text, placed.fontSize, .semibold))
                brandLine = PlacedLabelText(
                    text: placed.text,
                    bold: true,
                    fontSize: placed.fontSize,
                    frame: LabelRect(x: right - width, y: margin, width: width, height: headerH),
                    wasTruncated: placed.wasTruncated,
                    weight: .semibold
                )
                usedRight = width
            }
        }

        // Top left: the spool number when it is switched on, otherwise nothing. The label never
        // prints a storage location.
        var cornerText: String = ""
        var cornerBold: Bool = false
        if options.showSpoolID, let spoolRaw = content.spoolID {
            let number: String = trimmed(String(trimmed(spoolRaw).drop(while: { $0 == "#" })))
            if !number.isEmpty {
                cornerText = "#" + number
                cornerBold = true
            }
        }
        let cornerW: Double = innerW - usedRight - (usedRight > 0 ? margin : 0)
        let cornerMin: Double = min(minFont, headerFont)
        if !cornerText.isEmpty && cornerW >= cornerMin * 2 {
            let cornerWeight: LabelFontWeight = cornerBold ? .semibold : .regular
            let placed = fitted(cornerText, weight: cornerWeight, start: headerFont, minFont: cornerMin, maxWidth: cornerW, measure: measure)
            if !placed.text.isEmpty {
                lines.append(PlacedLabelText(
                    text: placed.text,
                    bold: cornerBold,
                    fontSize: placed.fontSize,
                    frame: LabelRect(x: margin, y: margin, width: cornerW, height: headerH),
                    wasTruncated: placed.wasTruncated,
                    weight: cornerWeight
                ))
            }
        }
        if let brandLine {
            lines.append(brandLine)
        }

        // Body: material (bold) and colour name (regular). One of them alone takes the whole body.
        var body: [(kind: LabelFieldKind, text: String, bold: Bool, weight: LabelFontWeight)] = []
        let material: String = trimmed(content.materialLine)
        if !material.isEmpty { body.append((.material, material, true, .bold)) }
        let color: String = trimmed(content.colorName)
        if !color.isEmpty { body.append((.color, color, false, .regular)) }

        let bodyTop: Double = margin + headerH
        let bodyH: Double = innerH - headerH
        var y: Double = bodyTop
        var materialFontSize: Double? = nil
        for (index, field) in body.enumerated() {
            let slot: Double = body.count == 1
                ? bodyH
                : (index == 0 ? (bodyH * headerMaterialFraction).rounded() : bodyH - (bodyH * headerMaterialFraction).rounded())
            var start: Double = max(minFont, min(options.maxFontSize, (slot * 0.9).rounded(.down)))
            if field.kind == .color, let materialFontSize {
                start = min(start, max(minFont, materialFontSize))
            }
            let placed = fitted(field.text, weight: field.weight, start: start, minFont: minFont, maxWidth: innerW, measure: measure)
            if field.kind == .material {
                materialFontSize = placed.fontSize
            }
            lines.append(PlacedLabelText(
                text: placed.text,
                bold: field.bold,
                fontSize: placed.fontSize,
                frame: LabelRect(x: margin, y: y, width: innerW, height: slot),
                wasTruncated: placed.wasTruncated,
                weight: field.weight
            ))
            y += slot
        }

        return SpoolLabelLayout(
            canvasWidth: size.canvasWidthPx,
            canvasHeight: size.canvasHeightPx,
            lines: lines,
            qrFrame: nil,
            qrOmittedReason: qrOmittedReason,
            logoFrame: logoFrame
        )
    }

    /// Shrinks `text` one pixel at a time from `start` until it fits, then truncates it.
    private static func fitted(
        _ text: String,
        weight: LabelFontWeight,
        start: Double,
        minFont: Double,
        maxWidth: Double,
        measure: WeightedLabelTextMeasurer
    ) -> (text: String, fontSize: Double, wasTruncated: Bool) {
        var fontSize: Double = max(minFont, start)
        while fontSize > minFont && measure(text, fontSize, weight) > maxWidth {
            fontSize = max(minFont, fontSize - 1)
        }
        if measure(text, fontSize, weight) > maxWidth {
            return (truncate(text, fontSize: fontSize, weight: weight, maxWidth: maxWidth, measure: measure), fontSize, true)
        }
        return (text, fontSize, false)
    }

    // MARK: - Helpers

    private static func textFields(content: SpoolLabelContent, options: SpoolLabelOptions) -> [LabelField] {
        var fields: [LabelField] = []

        let brand: String = trimmed(content.brand)
        if !brand.isEmpty {
            fields.append(LabelField(kind: .brand, text: brand, bold: true, weight: .semibold, slotWeight: 0.27, fontScale: 0.80))
        }

        let material: String = trimmed(content.materialLine)
        if !material.isEmpty {
            fields.append(LabelField(kind: .material, text: material, bold: true, weight: .bold, slotWeight: 0.39, fontScale: 0.78))
        }

        let color: String = trimmed(content.colorName)
        if !color.isEmpty {
            fields.append(LabelField(kind: .color, text: color, bold: false, weight: .regular, slotWeight: 0.34, fontScale: 0.68))
        }

        if options.showSpoolID, let spoolRaw = content.spoolID {
            // Drop any leading "#" the caller already added, so the label never shows "##".
            let withoutHash: String = String(trimmed(spoolRaw).drop(while: { $0 == "#" }))
            let spoolNumber: String = trimmed(withoutHash)
            if !spoolNumber.isEmpty {
                fields.append(LabelField(kind: .spoolID, text: "#" + spoolNumber, bold: true, weight: .semibold, slotWeight: 0.24, fontScale: 0.75))
            }
        }

        return fields
    }

    /// Shortens `text` to fit `maxWidth`, dropping whole characters from the end and adding "…".
    /// Returns "" only when even the ellipsis does not fit.
    private static func truncate(
        _ text: String,
        fontSize: Double,
        weight: LabelFontWeight,
        maxWidth: Double,
        measure: WeightedLabelTextMeasurer
    ) -> String {
        let ellipsis: String = "\u{2026}"
        let characters: [Character] = Array(text)
        var keep: Int = characters.count
        while keep > 0 {
            let prefix: String = trimmed(String(characters[0..<keep]))
            let candidate: String = prefix + ellipsis
            if measure(candidate, fontSize, weight) <= maxWidth {
                return candidate
            }
            keep -= 1
        }
        return measure(ellipsis, fontSize, weight) <= maxWidth ? ellipsis : ""
    }

    private static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

fileprivate enum LabelFieldKind: Equatable {
    case brand
    case material
    case color
    case spoolID
}

/// A non-empty text field waiting to be placed.
fileprivate struct LabelField: Equatable {
    var kind: LabelFieldKind
    var text: String
    var bold: Bool
    var weight: LabelFontWeight
    var slotWeight: Double
    var fontScale: Double
}
