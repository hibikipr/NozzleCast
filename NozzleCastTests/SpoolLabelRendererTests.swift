import CoreGraphics
import Foundation
import NiimbotLabel
import CoreImage
import Testing
@testable import NozzleCast

struct SpoolLabelRendererTests {
    private let sampleContent = SpoolLabelContent(
        brand: "Bambu Lab",
        materialLine: "PLA Basic",
        colorName: "Jade White",
        spoolID: "42"
    )

    private func qrOptions() -> SpoolLabelOptions {
        return SpoolLabelOptions(
            includeQR: true,
            qrPayload: SpoolLabelContent.spoolDeepLink(id: "42"),
            showSpoolID: true
        )
    }

    private func inside(_ x: Int, _ y: Int, _ rect: LabelRect) -> Bool {
        let px = Double(x)
        let py = Double(y)
        return px >= rect.x && px < rect.x + rect.width && py >= rect.y && py < rect.y + rect.height
    }

    @Test func rendersAtCanvasSize() {
        let bitmap = SpoolLabelRenderer.render(content: sampleContent, size: .d110_12x22, options: SpoolLabelOptions())
        #expect(bitmap.width == 176)
        #expect(bitmap.height == 96)
    }

    @Test func textProducesBlackPixelsAndEmptyContentIsWhite() {
        let withText = SpoolLabelRenderer.render(content: sampleContent, size: .d110_12x22, options: SpoolLabelOptions())
        #expect(withText.blackPixelCount > 0)

        let empty = SpoolLabelRenderer.render(content: SpoolLabelContent(), size: .d110_12x22, options: SpoolLabelOptions())
        #expect(empty.blackPixelCount == 0)
    }

    @Test func qrFrameHasBothColorsAndNothingStrayElsewhere() throws {
        let options = qrOptions()
        let layout = SpoolLabelRenderer.makeLayout(content: sampleContent, size: .d110_12x22, options: options)
        let qrFrame = try #require(layout.qrFrame)
        let bitmap = SpoolLabelRenderer.render(layout: layout, qrPayload: options.qrPayload)

        var black = 0
        var white = 0
        for y in 0..<bitmap.height {
            for x in 0..<bitmap.width {
                let isBlack = bitmap[x, y]
                if inside(x, y, qrFrame) {
                    if isBlack { black += 1 } else { white += 1 }
                } else if isBlack {
                    var inText = false
                    for line in layout.lines where inside(x, y, line.frame) {
                        inText = true
                    }
                    #expect(inText, "stray black pixel at \(x),\(y)")
                    if !inText { return }
                }
            }
        }
        #expect(black > 0)
        #expect(white > 0)
    }

    @Test func qrFinderPatternCornersAreBlack() throws {
        let options = qrOptions()
        let layout = SpoolLabelRenderer.makeLayout(content: sampleContent, size: .d110_12x22, options: options)
        let qrFrame = try #require(layout.qrFrame)
        let bitmap = SpoolLabelRenderer.render(layout: layout, qrPayload: options.qrPayload)

        // Bounding box of the black pixels inside the frame is the drawn code area.
        var minX = Int.max
        var minY = Int.max
        var maxX = Int.min
        var maxY = Int.min
        for y in 0..<bitmap.height {
            for x in 0..<bitmap.width where inside(x, y, qrFrame) && bitmap[x, y] {
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }
        #expect(minX <= maxX)
        #expect(bitmap[minX, minY])
        #expect(bitmap[maxX, minY])
        #expect(bitmap[minX, maxY])
    }

    @Test func renderingIsDeterministic() {
        let options = qrOptions()
        let first = SpoolLabelRenderer.render(content: sampleContent, size: .d110_12x22, options: options)
        let second = SpoolLabelRenderer.render(content: sampleContent, size: .d110_12x22, options: options)
        #expect(first == second)
    }

    @Test func previewImageHasScaledPixelSize() throws {
        let bitmap = SpoolLabelRenderer.render(content: sampleContent, size: .d110_12x22, options: SpoolLabelOptions())
        let image = try #require(SpoolLabelRenderer.previewImage(bitmap, scale: 3))
        #expect(image.width == 176 * 3)
        #expect(image.height == 96 * 3)
    }

    @Test func deepLinkPercentEncodesTheID() {
        #expect(SpoolLabelContent.spoolDeepLink(id: "42") == "nozzlecast://spool/42")
        #expect(SpoolLabelContent.spoolDeepLink(id: "a b/c") == "nozzlecast://spool/a%20b%2Fc")
    }

    /// Renders a real label, then reads the QR code back with CoreImage's detector, the way a phone
    /// camera would. Catches a mirrored, inverted or mis-scaled code that would print fine and never
    /// scan. (Vision's barcode request returns nothing in the simulator, even for a perfect code.)
    @Test func renderedQRDecodesToTheSpoolDeepLink() throws {
        let bitmap = SpoolLabelRenderer.render(content: sampleContent, size: .d110_12x22, options: qrOptions())
        let image = try #require(SpoolLabelRenderer.previewImage(bitmap, scale: 3))

        let detector = try #require(CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        let payloads = detector.features(in: CIImage(cgImage: image)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        #expect(payloads == [SpoolLabelContent.spoolDeepLink(id: "42")])
    }

    @Test func supportForPLAFitsWithoutTruncationOn12x22WithQR() throws {
        let content = SpoolLabelContent(
            brand: "Bambu Lab",
            materialLine: "Support for PLA",
            colorName: "Clear",
            spoolID: "42"
        )
        let options = SpoolLabelOptions(
            includeQR: true,
            qrPayload: SpoolLabelContent.spoolDeepLink(id: "42"),
            showSpoolID: false
        )
        let layout = SpoolLabelRenderer.makeLayout(content: content, size: .d110_12x22, options: options)
        #expect(layout.lines.map(\.text) == ["Bambu Lab", "Support for PLA", "Clear"])
        #expect(layout.lines.map(\.weight) == [.semibold, .bold, .regular])
        #expect(layout.lines.allSatisfy { !$0.wasTruncated })
        #expect(layout.lines[0].fontSize < layout.lines[1].fontSize)
        #expect(layout.lines[2].fontSize <= layout.lines[1].fontSize)

        let bitmap = SpoolLabelRenderer.render(layout: layout, qrPayload: options.qrPayload)
        let image = try #require(SpoolLabelRenderer.previewImage(bitmap, scale: 3))
        let detector = try #require(CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        let payloads = detector.features(in: CIImage(cgImage: image)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        #expect(payloads == [SpoolLabelContent.spoolDeepLink(id: "42")])
    }
}
