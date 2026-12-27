import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import NiimbotLabel
import UIKit

/// Draws a `SpoolLabelLayout` into a 1-bit `LabelBitmap` for the NIIMBOT printer.
/// Pure drawing: no UIGraphicsImageRenderer, no screen scale, one canvas pixel per bitmap pixel.
nonisolated enum SpoolLabelRenderer {

    private static func textAttributes(font: UIFont, includeColor: Bool) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font
        ]
        if includeColor {
            attributes[.foregroundColor] = UIColor.black
        }
        return attributes
    }

    // MARK: - Layout

    /// Text width in canvas pixels, using the label font (a pixel is a point at scale 1).
    static func measurer() -> WeightedLabelTextMeasurer {
        return { (text: String, fontSize: Double, weight: LabelFontWeight) -> Double in
            let font: UIFont = LabelFonts.font(size: fontSize, weight: weight)
            let size: CGSize = (text as NSString).size(withAttributes: textAttributes(font: font, includeColor: false))
            return ceil(Double(size.width))
        }
    }

    static func makeLayout(content: SpoolLabelContent, size: LabelSize, options: SpoolLabelOptions) -> SpoolLabelLayout {
        return SpoolLabelLayout.make(content: content, size: size, options: options, measureWeighted: measurer())
    }

    // MARK: - Rendering

    /// Draws `layout` (and the QR code, when the layout reserved a frame and `qrPayload` is non-empty,
    /// and the brand logo, when the layout reserved a frame and `logo` is given).
    static func render(layout: SpoolLabelLayout, qrPayload: String?, logo: CGImage? = nil, threshold: UInt8 = 124) -> LabelBitmap {
        let width: Int = max(0, layout.canvasWidth)
        let height: Int = max(0, layout.canvasHeight)
        if width == 0 || height == 0 {
            return LabelBitmap(width: width, height: height)
        }

        var pixels: [UInt8] = [UInt8](repeating: 255, count: width * height)
        let colorSpace: CGColorSpace = CGColorSpaceCreateDeviceGray()

        pixels.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) -> Void in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else {
                return
            }

            // White background.
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))

            // Flip to a top-left origin, like UIKit. Memory row 0 is then the top row.
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)

            drawText(layout.lines, in: context)

            if let qrFrame = layout.qrFrame, let payload = qrPayload, !payload.isEmpty {
                drawQR(payload: payload, in: qrFrame, context: context)
            }

            if let logoFrame = layout.logoFrame, let logo {
                drawLogo(logo, in: logoFrame, context: context)
            }
        }

        return LabelBitmap(grayscale: pixels, width: width, height: height, threshold: threshold)
    }

    /// `logo` is drawn only when `options.brandHeader` is set and no QR code is placed; pass its
    /// aspect ratio in `options.brandLogoAspectRatio` (see `logoOptions`).
    static func render(content: SpoolLabelContent, size: LabelSize, options: SpoolLabelOptions, logo: CGImage? = nil) -> LabelBitmap {
        let layout: SpoolLabelLayout = makeLayout(content: content, size: size, options: options)
        return render(layout: layout, qrPayload: options.qrPayload, logo: logo)
    }

    /// `options` with the brand header on and the logo's aspect ratio filled in from `logo`.
    static func logoOptions(_ options: SpoolLabelOptions, logo: CGImage?) -> SpoolLabelOptions {
        var result = options
        result.brandHeader = true
        if let logo, logo.width > 0, logo.height > 0 {
            result.brandLogoAspectRatio = Double(logo.width) / Double(logo.height)
        } else {
            result.brandLogoAspectRatio = nil
        }
        return result
    }

    /// A crisp nearest-neighbour upscale, black on white, for showing in the UI.
    static func previewImage(_ bitmap: LabelBitmap, scale: Int = 3) -> CGImage? {
        let factor: Int = max(1, scale)
        let outW: Int = bitmap.width * factor
        let outH: Int = bitmap.height * factor
        if outW <= 0 || outH <= 0 { return nil }

        var pixels: [UInt8] = [UInt8](repeating: 255, count: outW * outH)
        for y in 0..<bitmap.height {
            for x in 0..<bitmap.width {
                if !bitmap[x, y] { continue }
                for dy in 0..<factor {
                    let rowStart: Int = (y * factor + dy) * outW + x * factor
                    for dx in 0..<factor {
                        pixels[rowStart + dx] = 0
                    }
                }
            }
        }

        let colorSpace: CGColorSpace = CGColorSpaceCreateDeviceGray()
        var image: CGImage? = nil
        pixels.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) -> Void in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: outW,
                height: outH,
                bitsPerComponent: 8,
                bytesPerRow: outW,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else {
                return
            }
            image = context.makeImage()
        }
        return image
    }

    // MARK: - Drawing helpers

    /// `context` must already be flipped to a top-left origin.
    private static func drawText(_ lines: [PlacedLabelText], in context: CGContext) {
        if lines.isEmpty { return }
        context.saveGState()
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setAllowsFontSmoothing(false)
        context.setShouldSmoothFonts(false)
        context.setAllowsFontSubpixelPositioning(false)
        context.setShouldSubpixelPositionFonts(false)
        context.setAllowsFontSubpixelQuantization(false)
        context.setShouldSubpixelQuantizeFonts(false)
        UIGraphicsPushContext(context)
        for line in lines {
            if line.text.isEmpty { continue }
            let font: UIFont = LabelFonts.font(size: line.fontSize, weight: line.weight)
            let attributes = textAttributes(font: font, includeColor: true)
            let lineHeight: CGFloat = font.lineHeight
            let originX: CGFloat = CGFloat(line.frame.x).rounded()
            let originY: CGFloat = (CGFloat(line.frame.y) + (CGFloat(line.frame.height) - lineHeight) / 2).rounded()
            (line.text as NSString).draw(at: CGPoint(x: originX, y: originY), withAttributes: attributes)
        }
        UIGraphicsPopContext()
        context.restoreGState()
    }

    /// Scales `logo` into `frame` with smooth resampling; the threshold then turns it to 1-bit with
    /// the rest of the label. `context` must already be flipped to a top-left origin.
    private static func drawLogo(_ logo: CGImage, in frame: LabelRect, context: CGContext) {
        if frame.width < 1 || frame.height < 1 { return }
        context.saveGState()
        context.interpolationQuality = .high
        // CGContext.draw puts the image upside down in a flipped context, so flip locally.
        context.translateBy(x: CGFloat(frame.x), y: CGFloat(frame.y + frame.height))
        context.scaleBy(x: 1, y: -1)
        context.draw(logo, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
        context.restoreGState()
    }

    /// `context` must already be flipped to a top-left origin.
    private static func drawQR(payload: String, in frame: LabelRect, context: CGContext) {
        guard let data = payload.data(using: .utf8) else { return }

        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "L"
        guard let output: CIImage = filter.outputImage else { return }

        let modules: Int = Int(output.extent.width)
        if modules <= 0 { return }
        let moduleSize: Int = Int((min(frame.width, frame.height) / Double(modules)).rounded(.down))
        if moduleSize < 1 { return }

        let ciContext: CIContext = CIContext(options: [CIContextOption.useSoftwareRenderer: false])
        guard let qrImage: CGImage = ciContext.createCGImage(output, from: output.extent) else { return }

        let drawn: Int = modules * moduleSize
        let originX: Int = Int((frame.x + (frame.width - Double(drawn)) / 2).rounded())
        let originY: Int = Int((frame.y + (frame.height - Double(drawn)) / 2).rounded())

        context.saveGState()
        context.interpolationQuality = .none
        context.setShouldAntialias(false)
        // CGContext.draw puts the image upside down in a flipped context, so flip locally.
        context.translateBy(x: CGFloat(originX), y: CGFloat(originY + drawn))
        context.scaleBy(x: 1, y: -1)
        context.draw(qrImage, in: CGRect(x: 0, y: 0, width: drawn, height: drawn))
        context.restoreGState()
    }
}

// MARK: - Content from the app's spool model

extension SpoolLabelContent {
    /// `Spool` is main-actor isolated by default in this target, so this init is too.
    @MainActor
    init(spool: Spool) {
        // The spool's storage location is deliberately not on the label.
        self.init(
            brand: spool.brand,
            materialLine: spool.materialWithSubtype,
            colorName: spool.colorName,
            spoolID: spool.id
        )
    }

    /// The link the app opens as a spool (`nozzlecast://spool/<id>`, see `MyApp`'s `onOpenURL`).
    nonisolated static func spoolDeepLink(id: String) -> String {
        var allowed: CharacterSet = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded: String = id.addingPercentEncoding(withAllowedCharacters: allowed) ?? id
        return "nozzlecast://spool/" + encoded
    }
}
