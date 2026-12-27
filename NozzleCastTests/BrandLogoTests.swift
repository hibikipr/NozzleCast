import CoreGraphics
import Foundation
import NiimbotLabel
import Testing
import UIKit
@testable import NozzleCast

@MainActor
struct BrandLogoTests {
    /// A white `size` image with black rectangles, at scale 1 so points are pixels.
    private func image(size: CGSize, black rects: [CGRect]) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill()
            for rect in rects { context.fill(rect) }
        }
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("BrandLogoTests-\(UUID().uuidString)", isDirectory: true)
    }

    // MARK: - Preparing

    @Test func prepareCropsToTheInk() throws {
        let source = image(size: CGSize(width: 200, height: 100), black: [CGRect(x: 50, y: 20, width: 40, height: 30)])
        let prepared = try BrandLogoStore.prepare(source)
        #expect(prepared.width == 40)
        #expect(prepared.height == 30)
    }

    @Test func prepareShrinksLargeImagesToTheStoredHeight() throws {
        let source = image(size: CGSize(width: 800, height: 800), black: [CGRect(x: 0, y: 0, width: 800, height: 800)])
        let prepared = try BrandLogoStore.prepare(source)
        #expect(prepared.height <= BrandLogoStore.storedMaxHeight)
        #expect(prepared.width <= BrandLogoStore.storedMaxWidth)
        #expect(abs(prepared.width - prepared.height) <= 1)
    }

    @Test func prepareRejectsABlankImage() {
        let blank = image(size: CGSize(width: 64, height: 64), black: [])
        #expect(throws: BrandLogoStore.ImportError.blank) {
            try BrandLogoStore.prepare(blank)
        }
    }

    // MARK: - Saving once per brand

    @Test func aLogoIsSavedOncePerBrandAndReusedAcrossSpellings() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = BrandLogoStore(directory: directory)
        let logo = image(size: CGSize(width: 120, height: 40), black: [CGRect(x: 10, y: 5, width: 100, height: 30)])

        try store.save(logo, forBrand: "Bambu Lab")

        #expect(store.hasLogo(forBrand: "Bambu Lab"))
        #expect(store.hasLogo(forBrand: "BambuLab"))
        #expect(store.hasLogo(forBrand: "bambu-lab"))
        #expect(!store.hasLogo(forBrand: "Polymaker"))
        #expect(store.image(forBrand: "BAMBU LAB") != nil)
        #expect(store.brands == ["bambulab": "Bambu Lab"])
    }

    @Test func savedLogosSurviveANewStore() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let logo = image(size: CGSize(width: 90, height: 30), black: [CGRect(x: 0, y: 0, width: 90, height: 30)])
        try BrandLogoStore(directory: directory).save(logo, forBrand: "Polymaker")

        let reopened = BrandLogoStore(directory: directory)
        let loaded = try #require(reopened.image(forBrand: "polymaker"))
        #expect(loaded.width == 90)
        #expect(loaded.height == 30)

        reopened.removeLogo(forBrand: "Polymaker")
        #expect(!reopened.hasLogo(forBrand: "Polymaker"))
        #expect(!BrandLogoStore(directory: directory).hasLogo(forBrand: "Polymaker"))
    }

    // MARK: - Rendering

    @Test func labelFontsAreBundledAndRegistered() {
        #expect(LabelFonts.isAvailable)
        #expect(LabelFonts.font(size: 20, weight: .bold).fontName == LabelFonts.boldName)
        #expect(LabelFonts.font(size: 20, weight: .semibold).fontName == LabelFonts.semiboldName)
        #expect(LabelFonts.font(size: 20, weight: .regular).fontName == LabelFonts.regularName)
        #expect(LabelFonts.font(size: 20, bold: true).fontName == LabelFonts.boldName)
        #expect(LabelFonts.font(size: 20, bold: false).fontName == LabelFonts.regularName)
    }

    @Test func logoIsDrawnInItsFrameAndNothingStraysOutsideTheLayout() throws {
        let logo = try BrandLogoStore.prepare(image(size: CGSize(width: 90, height: 30), black: [CGRect(x: 0, y: 0, width: 90, height: 30)]))
        let content = SpoolLabelContent(brand: "Polymaker", materialLine: "PLA Pro", colorName: "Sparkle Green", spoolID: "42")
        var options = SpoolLabelOptions(showSpoolID: true)
        options = SpoolLabelRenderer.logoOptions(options, logo: logo)
        let layout = SpoolLabelRenderer.makeLayout(content: content, size: .d110_12x22, options: options)
        let frame = try #require(layout.logoFrame)
        #expect(!layout.lines.contains { $0.text == "Polymaker" })

        let bitmap = SpoolLabelRenderer.render(layout: layout, qrPayload: nil, logo: logo)
        func inside(_ x: Int, _ y: Int, _ rect: LabelRect) -> Bool {
            Double(x) >= rect.x && Double(x) < rect.x + rect.width && Double(y) >= rect.y && Double(y) < rect.y + rect.height
        }
        var logoBlack = 0
        for y in 0..<bitmap.height {
            for x in 0..<bitmap.width where bitmap[x, y] {
                if inside(x, y, frame) {
                    logoBlack += 1
                } else {
                    // Ascenders and descenders may reach a few pixels past a line's slot.
                    let nearText = layout.lines.contains { line in
                        var slot = line.frame
                        slot.y -= 4
                        slot.height += 8
                        return inside(x, y, slot)
                    }
                    #expect(nearText, "stray black pixel at \(x),\(y)")
                }
            }
        }
        // A solid black logo fills its frame.
        #expect(logoBlack >= Int(frame.width * frame.height * 0.9))
    }

    @Test func withoutALogoTheBrandIsPrintedAsText() {
        let content = SpoolLabelContent(brand: "VoxelPLA", materialLine: "PLA+ HS", colorName: "Gunmetal Blue")
        let options = SpoolLabelRenderer.logoOptions(SpoolLabelOptions(), logo: nil)
        let layout = SpoolLabelRenderer.makeLayout(content: content, size: .d110_12x22, options: options)
        #expect(layout.logoFrame == nil)
        #expect(layout.lines.contains { $0.text == "VoxelPLA" })
        #expect(SpoolLabelRenderer.render(layout: layout, qrPayload: nil).blackPixelCount > 0)
    }
}
