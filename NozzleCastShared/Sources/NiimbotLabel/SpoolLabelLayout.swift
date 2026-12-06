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
    /// Optional extra line, for example a storage location. Drawn regular, smaller.
    public var detail: String?
    /// Optional spool identifier, shown as "#<spoolID>" when `SpoolLabelOptions.showSpoolID` is set.
    public var spoolID: String?

    public init(
        brand: String = "",
        materialLine: String = "",
        colorName: String = "",
        detail: String? = nil,
        spoolID: String? = nil
    ) {
        self.brand = brand
        self.materialLine = materialLine
        self.colorName = colorName
        self.detail = detail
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

    public init(
        includeQR: Bool = false,
        qrPayload: String? = nil,
        showSpoolID: Bool = false,
        margin: Double = 4,
        minFontSize: Double = 14,
        maxFontSize: Double = 30
    ) {
        self.includeQR = includeQR
        self.qrPayload = qrPayload
        self.showSpoolID = showSpoolID
        self.margin = margin
        self.minFontSize = minFontSize
        self.maxFontSize = maxFontSize
    }
}

/// Returns the rendered width in pixels of `text` at `fontSize`.
public typealias LabelTextMeasurer = @Sendable (_ text: String, _ fontSize: Double, _ bold: Bool) -> Double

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
    public var fontSize: Double
    /// The text box. Its height is the line's slot height.
    public var frame: LabelRect
    /// True when `text` was shortened to fit.
    public var wasTruncated: Bool

    public init(text: String, bold: Bool, fontSize: Double, frame: LabelRect, wasTruncated: Bool) {
        self.text = text
        self.bold = bold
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

    public init(
        canvasWidth: Int,
        canvasHeight: Int,
        lines: [PlacedLabelText],
        qrFrame: LabelRect?,
        qrOmittedReason: String?
    ) {
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
        self.lines = lines
        self.qrFrame = qrFrame
        self.qrOmittedReason = qrOmittedReason
    }

    /// Lays out `content` on a label of `size`.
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

        // Text lines. Every line gets the same slot height and starts at the same font size.
        var lines: [PlacedLabelText] = []
        let count: Int = fields.count
        if count > 0 {
            let slot: Double = innerH / Double(count)
            let minFont: Double = options.minFontSize
            let fontCap: Double = min(options.maxFontSize, slot * 0.85)
            let startFont: Double = max(minFont, fontCap.rounded(.down))

            for (index, field) in fields.enumerated() {
                // The detail line is drawn smaller than the others.
                let start: Double = field.isDetail
                    ? max(minFont, (startFont * 0.8).rounded(.down))
                    : startFont

                let frame = LabelRect(
                    x: margin,
                    y: margin + Double(index) * slot,
                    width: textWidth,
                    height: slot
                )

                // Shrink one pixel at a time until the text fits or the minimum is reached.
                var fontSize: Double = start
                while fontSize > minFont && measure(field.text, fontSize, field.bold) > textWidth {
                    fontSize = max(minFont, fontSize - 1)
                }

                var text: String = field.text
                var wasTruncated: Bool = false
                if measure(text, fontSize, field.bold) > textWidth {
                    text = truncate(text, fontSize: fontSize, bold: field.bold, maxWidth: textWidth, measure: measure)
                    wasTruncated = true
                }

                lines.append(PlacedLabelText(
                    text: text,
                    bold: field.bold,
                    fontSize: fontSize,
                    frame: frame,
                    wasTruncated: wasTruncated
                ))
            }
        }

        return SpoolLabelLayout(
            canvasWidth: size.canvasWidthPx,
            canvasHeight: size.canvasHeightPx,
            lines: lines,
            qrFrame: qrFrame,
            qrOmittedReason: qrOmittedReason
        )
    }

    // MARK: - Helpers

    private static func textFields(content: SpoolLabelContent, options: SpoolLabelOptions) -> [LabelField] {
        var fields: [LabelField] = []

        let brand: String = trimmed(content.brand)
        if !brand.isEmpty {
            fields.append(LabelField(text: brand, bold: true, isDetail: false))
        }

        let material: String = trimmed(content.materialLine)
        if !material.isEmpty {
            fields.append(LabelField(text: material, bold: true, isDetail: false))
        }

        let color: String = trimmed(content.colorName)
        if !color.isEmpty {
            fields.append(LabelField(text: color, bold: false, isDetail: false))
        }

        if let detailRaw = content.detail {
            let detail: String = trimmed(detailRaw)
            if !detail.isEmpty {
                fields.append(LabelField(text: detail, bold: false, isDetail: true))
            }
        }

        if options.showSpoolID, let spoolRaw = content.spoolID {
            // Drop any leading "#" the caller already added, so the label never shows "##".
            let withoutHash: String = String(trimmed(spoolRaw).drop(while: { $0 == "#" }))
            let spoolNumber: String = trimmed(withoutHash)
            if !spoolNumber.isEmpty {
                fields.append(LabelField(text: "#" + spoolNumber, bold: true, isDetail: false))
            }
        }

        return fields
    }

    /// Shortens `text` to fit `maxWidth`, dropping whole characters from the end and adding "…".
    /// Returns "" only when even the ellipsis does not fit.
    private static func truncate(
        _ text: String,
        fontSize: Double,
        bold: Bool,
        maxWidth: Double,
        measure: LabelTextMeasurer
    ) -> String {
        let ellipsis: String = "\u{2026}"
        let characters: [Character] = Array(text)
        var keep: Int = characters.count
        while keep > 0 {
            let prefix: String = trimmed(String(characters[0..<keep]))
            let candidate: String = prefix + ellipsis
            if measure(candidate, fontSize, bold) <= maxWidth {
                return candidate
            }
            keep -= 1
        }
        return measure(ellipsis, fontSize, bold) <= maxWidth ? ellipsis : ""
    }

    private static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A non-empty text field waiting to be placed.
fileprivate struct LabelField: Equatable {
    var text: String
    var bold: Bool
    var isDetail: Bool
}
