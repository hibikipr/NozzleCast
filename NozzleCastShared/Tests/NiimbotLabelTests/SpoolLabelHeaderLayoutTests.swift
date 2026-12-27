import XCTest
import NiimbotLabel

/// The layout used when no QR code is placed: brand logo or brand text in a header row at the top
/// right, spool number at the top left, then the material and colour lines.
final class SpoolLabelHeaderLayoutTests: XCTestCase {

    /// Width is `characters * fontSize * 0.5`, which is simple enough to check by hand.
    private let measure: LabelTextMeasurer = { text, fontSize, _ in
        Double(text.count) * fontSize * 0.5
    }

    private let epsilon: Double = 1e-9

    private let sample = SpoolLabelContent(
        brand: "Bambu Lab",
        materialLine: "PLA Basic",
        colorName: "Jade White",
        spoolID: "42"
    )

    private func headerOptions(logoAspect: Double? = nil, showSpoolID: Bool = false) -> SpoolLabelOptions {
        SpoolLabelOptions(showSpoolID: showSpoolID, brandHeader: true, brandLogoAspectRatio: logoAspect)
    }

    private func makeLayout(
        _ content: SpoolLabelContent,
        size: LabelSize = .d110_12x22,
        options: SpoolLabelOptions
    ) -> SpoolLabelLayout {
        SpoolLabelLayout.make(content: content, size: size, options: options, measure: measure)
    }

    private func assertSane(_ layout: SpoolLabelLayout, file: StaticString = #filePath, line: UInt = #line) {
        let canvasW = Double(layout.canvasWidth)
        let canvasH = Double(layout.canvasHeight)
        var frames: [LabelRect] = layout.lines.map(\.frame)
        if let logo = layout.logoFrame { frames.append(logo) }
        for frame in frames {
            XCTAssertGreaterThanOrEqual(frame.x, -epsilon, file: file, line: line)
            XCTAssertGreaterThanOrEqual(frame.y, -epsilon, file: file, line: line)
            XCTAssertLessThanOrEqual(frame.x + frame.width, canvasW + epsilon, file: file, line: line)
            XCTAssertLessThanOrEqual(frame.y + frame.height, canvasH + epsilon, file: file, line: line)
        }
        for placed in layout.lines {
            XCTAssertLessThanOrEqual(measure(placed.text, placed.fontSize, placed.bold), placed.frame.width + epsilon, file: file, line: line)
        }
        if let logo = layout.logoFrame {
            for placed in layout.lines {
                let overlapsX = placed.frame.x < logo.x + logo.width && logo.x < placed.frame.x + placed.frame.width
                let overlapsY = placed.frame.y < logo.y + logo.height && logo.y < placed.frame.y + placed.frame.height
                XCTAssertFalse(overlapsX && overlapsY, "\(placed.text) overlaps the logo", file: file, line: line)
            }
        }
    }

    // MARK: - Logo

    func testLogoSitsTopRightAtFullHeaderHeight() throws {
        let layout = makeLayout(sample, options: headerOptions(logoAspect: 3.5))
        let logo = try XCTUnwrap(layout.logoFrame)
        // 12 x 22 mm: 176 x 96 px, margin 4, header 24 px, logo 24 * 3.5 = 84 px wide.
        XCTAssertEqual(logo, LabelRect(x: 88, y: 4, width: 84, height: 24))
        XCTAssertNil(layout.qrFrame)
        XCTAssertEqual(layout.lines.map(\.text), ["PLA Basic", "Jade White"])
        assertSane(layout)
    }

    func testWideLogoIsCappedAtTheBrandBoxWidthAndCentredVertically() throws {
        let layout = makeLayout(sample, options: headerOptions(logoAspect: 6))
        let logo = try XCTUnwrap(layout.logoFrame)
        // Brand box is 55% of 168 = 92 px; 92 / 6 = 15.3 -> 15 px tall, centred in the 24 px row.
        XCTAssertEqual(logo, LabelRect(x: 80, y: 8, width: 92, height: 15))
        assertSane(layout)
    }

    func testLogoFrameIsWholePixels() throws {
        for aspect in [0.5, 1, 1.7, 2.33, 4.1, 9.9] {
            for size in [LabelSize.d110_12x22, .d110_12x30, .d110_12x40, .d110_12x50] {
                let layout = makeLayout(sample, size: size, options: headerOptions(logoAspect: aspect))
                let logo = try XCTUnwrap(layout.logoFrame)
                for value in [logo.x, logo.y, logo.width, logo.height] {
                    XCTAssertEqual(value, value.rounded(), "aspect \(aspect) size \(size.displayName)")
                }
                assertSane(layout)
            }
        }
    }

    func testInvalidAspectFallsBackToBrandText() {
        for aspect in [0, -2, Double.nan, Double.infinity] {
            let layout = makeLayout(sample, options: headerOptions(logoAspect: aspect))
            XCTAssertNil(layout.logoFrame)
            XCTAssertTrue(layout.lines.contains { $0.text == "Bambu Lab" })
        }
    }

    func testNoBrandMeansNoLogoEvenWithAnAspect() {
        var content = sample
        content.brand = "   "
        let layout = makeLayout(content, options: headerOptions(logoAspect: 3))
        XCTAssertNil(layout.logoFrame)
    }

    // MARK: - Brand as text

    func testBrandTextIsRightAlignedInTheHeader() throws {
        var content = sample
        content.brand = "VoxelPLA"
        let layout = makeLayout(content, options: headerOptions())
        let brand = try XCTUnwrap(layout.lines.first { $0.text == "VoxelPLA" })
        XCTAssertTrue(brand.bold)
        XCTAssertEqual(brand.weight, .semibold)
        // Header font is 24 * 0.75 = 18 px; 8 chars * 18 * 0.5 = 72 px, ending at the right margin.
        XCTAssertEqual(brand.fontSize, 18)
        XCTAssertEqual(brand.frame, LabelRect(x: 100, y: 4, width: 72, height: 24))
        XCTAssertNil(layout.logoFrame)
        assertSane(layout)
    }

    func testLongBrandTextShrinksThenTruncatesInsideTheBrandBox() throws {
        var content = sample
        content.brand = "An Extremely Long Filament Brand Name"
        let layout = makeLayout(content, options: headerOptions())
        let brand = try XCTUnwrap(layout.lines.first { $0.bold && $0.frame.y == 4 })
        XCTAssertTrue(brand.wasTruncated)
        XCTAssertTrue(brand.text.hasSuffix("\u{2026}"))
        XCTAssertLessThanOrEqual(brand.frame.width, 92)
        XCTAssertEqual(brand.frame.x + brand.frame.width, 172, accuracy: epsilon)
        assertSane(layout)
    }

    // MARK: - Top-left corner

    func testSpoolNumberFillsTheCorner() throws {
        let layout = makeLayout(sample, options: headerOptions(logoAspect: 3.5, showSpoolID: true))
        let corner = try XCTUnwrap(layout.lines.first)
        XCTAssertEqual(corner.text, "#42")
        XCTAssertTrue(corner.bold)
        XCTAssertEqual(corner.weight, .semibold)
        // Room left of the 84 px logo, minus a 4 px gap: 168 - 84 - 4 = 80.
        XCTAssertEqual(corner.frame, LabelRect(x: 4, y: 4, width: 80, height: 24))
        assertSane(layout)
    }

    func testCornerIsEmptyWhenSpoolNumberIsOff() {
        let layout = makeLayout(sample, options: headerOptions(logoAspect: 3.5))
        XCTAssertEqual(layout.lines.map(\.text), ["PLA Basic", "Jade White"])
        XCTAssertTrue(layout.lines.allSatisfy { $0.frame.y > 4 })
    }

    func testNoLabelLayoutPrintsALocation() {
        // SpoolLabelContent has no location field, so a storage location can't reach a label in
        // either layout: every placed line is one of the four fields.
        let allowed: Set<String> = ["Bambu Lab", "PLA Basic", "Jade White", "#42"]
        for header in [true, false] {
            var options = SpoolLabelOptions(showSpoolID: true)
            options.brandHeader = header
            let layout = makeLayout(sample, options: options)
            XCTAssertTrue(layout.lines.allSatisfy { allowed.contains($0.text) }, "header \(header)")
        }
    }

    func testLeadingHashIsNotDoubled() {
        var content = sample
        content.spoolID = "#7"
        let layout = makeLayout(content, options: headerOptions(showSpoolID: true))
        XCTAssertTrue(layout.lines.contains { $0.text == "#7" })
    }

    // MARK: - Body

    func testMaterialIsLargerThanColourAndBelowTheHeader() throws {
        let layout = makeLayout(sample, options: headerOptions(logoAspect: 3.5))
        let material = try XCTUnwrap(layout.lines.first { $0.text == "PLA Basic" })
        let colour = try XCTUnwrap(layout.lines.first { $0.text == "Jade White" })
        XCTAssertTrue(material.bold)
        XCTAssertEqual(material.weight, .bold)
        XCTAssertFalse(colour.bold)
        XCTAssertEqual(colour.weight, .regular)
        // Body is 88 - 24 = 64 px: material 34 px (53%), colour 30 px.
        XCTAssertEqual(material.frame, LabelRect(x: 4, y: 28, width: 168, height: 34))
        XCTAssertEqual(colour.frame, LabelRect(x: 4, y: 62, width: 168, height: 30))
        XCTAssertEqual(material.fontSize, 30)
        XCTAssertEqual(colour.fontSize, 27)
        XCTAssertGreaterThan(material.fontSize, colour.fontSize)
    }

    func testSingleBodyLineTakesTheWholeBody() throws {
        let content = SpoolLabelContent(brand: "Bambu Lab", materialLine: "PETG")
        let layout = makeLayout(content, options: headerOptions(logoAspect: 2))
        let material = try XCTUnwrap(layout.lines.last)
        XCTAssertEqual(material.frame, LabelRect(x: 4, y: 28, width: 168, height: 64))
    }

    func testLongMaterialShrinksToTheMinimumThenTruncates() throws {
        var content = sample
        content.materialLine = "PLA Silk+ Dual Colour Extra Long Name"
        let layout = makeLayout(content, options: headerOptions(logoAspect: 3))
        let material = try XCTUnwrap(layout.lines.first { $0.bold && $0.frame.y == 28 })
        XCTAssertEqual(material.fontSize, 12)
        XCTAssertTrue(material.wasTruncated)
        assertSane(layout)
    }

    // MARK: - When the header is used

    func testPlacedQRKeepsTheStackedLayout() {
        var options = headerOptions(logoAspect: 3)
        options.includeQR = true
        options.qrPayload = "nozzlecast://spool/42"
        let layout = makeLayout(sample, options: options)
        XCTAssertNotNil(layout.qrFrame)
        XCTAssertNil(layout.logoFrame)
        XCTAssertEqual(layout.lines.first?.text, "Bambu Lab")
    }

    func testQRThatDoesNotFitFallsBackToTheHeaderLayoutAndKeepsTheReason() {
        var options = headerOptions(logoAspect: 3)
        options.includeQR = true
        options.qrPayload = String(repeating: "x", count: 400)
        let layout = makeLayout(sample, options: options)
        XCTAssertNil(layout.qrFrame)
        XCTAssertNotNil(layout.logoFrame)
        XCTAssertNotNil(layout.qrOmittedReason)
    }

    func testHeaderOffKeepsTheStackedLayout() {
        var options = SpoolLabelOptions()
        options.brandLogoAspectRatio = 3
        let layout = makeLayout(sample, options: options)
        XCTAssertNil(layout.logoFrame)
        XCTAssertEqual(layout.lines.first?.text, "Bambu Lab")
    }

    func testEmptyContentGivesNoLines() {
        let layout = makeLayout(SpoolLabelContent(), options: headerOptions(logoAspect: 3))
        XCTAssertTrue(layout.lines.isEmpty)
        XCTAssertNil(layout.logoFrame)
    }

    func testEverySizeStaysInsideTheCanvas() {
        let contents: [SpoolLabelContent] = [
            sample,
            SpoolLabelContent(brand: "Polymaker", materialLine: "PolyTerra PLA Matte Dual", colorName: "Sunrise (Yellow-Orange)", spoolID: "123456"),
            SpoolLabelContent(brand: "X", colorName: "Black"),
        ]
        for size in [LabelSize.d110_12x22, .d110_12x30, .d110_12x40, .d110_12x50] {
            for content in contents {
                for aspect in [nil, 1.0, 5.0] as [Double?] {
                    assertSane(makeLayout(content, size: size, options: headerOptions(logoAspect: aspect, showSpoolID: true)))
                }
            }
        }
    }

    // MARK: - Brand logo key

    func testBrandKeyIgnoresCaseSpacingPunctuationAndAccents() {
        XCTAssertEqual(BrandLogoKey.make("Bambu Lab"), "bambulab")
        XCTAssertEqual(BrandLogoKey.make("BambuLab"), "bambulab")
        XCTAssertEqual(BrandLogoKey.make("  bambu-lab "), "bambulab")
        XCTAssertEqual(BrandLogoKey.make("Fillamentum Élan"), "fillamentumelan")
        XCTAssertEqual(BrandLogoKey.make("eSUN"), "esun")
    }

    func testBrandKeyIsNilWithoutLettersOrDigits() {
        XCTAssertNil(BrandLogoKey.make(""))
        XCTAssertNil(BrandLogoKey.make("  - / . "))
    }

    func testBrandKeyKeepsNonLatinLettersAndIsBounded() throws {
        XCTAssertEqual(BrandLogoKey.make("日本 製"), "日本製")
        let long = try XCTUnwrap(BrandLogoKey.make(String(repeating: "ab", count: 100)))
        XCTAssertEqual(long.count, BrandLogoKey.maxLength)
        XCTAssertFalse(long.contains("/"))
    }
}
