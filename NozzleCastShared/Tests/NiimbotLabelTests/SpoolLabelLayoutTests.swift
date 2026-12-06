import XCTest
import NiimbotLabel

final class SpoolLabelLayoutTests: XCTestCase {

    /// Width is `characters * fontSize * 0.5`, which is simple enough to check by hand.
    private let measure: LabelTextMeasurer = { text, fontSize, _ in
        Double(text.count) * fontSize * 0.5
    }

    private let epsilon: Double = 1e-9

    private func makeLayout(
        _ content: SpoolLabelContent,
        size: LabelSize = .d110_12x22,
        options: SpoolLabelOptions = SpoolLabelOptions()
    ) -> SpoolLabelLayout {
        SpoolLabelLayout.make(content: content, size: size, options: options, measure: measure)
    }

    private func assertInsideCanvas(_ layout: SpoolLabelLayout, file: StaticString = #filePath, line: UInt = #line) {
        let canvasW: Double = Double(layout.canvasWidth)
        let canvasH: Double = Double(layout.canvasHeight)
        for placed in layout.lines {
            let frame: LabelRect = placed.frame
            XCTAssertGreaterThanOrEqual(frame.x, -epsilon, file: file, line: line)
            XCTAssertGreaterThanOrEqual(frame.y, -epsilon, file: file, line: line)
            XCTAssertLessThanOrEqual(frame.x + frame.width, canvasW + epsilon, file: file, line: line)
            XCTAssertLessThanOrEqual(frame.y + frame.height, canvasH + epsilon, file: file, line: line)
        }
        if let qr = layout.qrFrame {
            XCTAssertGreaterThanOrEqual(qr.x, -epsilon, file: file, line: line)
            XCTAssertGreaterThanOrEqual(qr.y, -epsilon, file: file, line: line)
            XCTAssertLessThanOrEqual(qr.x + qr.width, canvasW + epsilon, file: file, line: line)
            XCTAssertLessThanOrEqual(qr.y + qr.height, canvasH + epsilon, file: file, line: line)
        }
    }

    // MARK: - Sizes

    func testPresetCanvasSizes() {
        let size: LabelSize = .d110_12x22
        XCTAssertEqual(LabelSize.pixelsPerMm, 8)
        XCTAssertEqual(size.canvasWidthPx, 176)
        XCTAssertEqual(size.canvasHeightPx, 96)
        XCTAssertEqual(size.displayName, "12 x 22 mm")
        XCTAssertEqual(LabelSize.d110_12x30.canvasWidthPx, 240)
        XCTAssertEqual(LabelSize.d110_12x40.canvasWidthPx, 320)
        XCTAssertEqual(LabelSize.d110_12x50.canvasWidthPx, 400)
    }

    func testCanvasSizeIsCopiedIntoLayout() {
        let layout = makeLayout(SpoolLabelContent(brand: "Bambu"))
        XCTAssertEqual(layout.canvasWidth, 176)
        XCTAssertEqual(layout.canvasHeight, 96)
    }

    // MARK: - Line slots and font sizes

    func testThreeLinesGetEqualSlotsAndDoNotOverlap() {
        let content = SpoolLabelContent(brand: "Bambu", materialLine: "PLA Basic", colorName: "Black")
        let layout = makeLayout(content)

        XCTAssertEqual(layout.lines.map { $0.text }, ["Bambu", "PLA Basic", "Black"])
        XCTAssertEqual(layout.lines.map { $0.bold }, [true, true, false])

        // Inner height is 96 - 2 * 4 = 88, so each of the three slots is 88 / 3.
        let expectedSlot: Double = 88.0 / 3.0
        for placed in layout.lines {
            XCTAssertEqual(placed.frame.height, expectedSlot, accuracy: epsilon)
            XCTAssertEqual(placed.frame.x, 4, accuracy: epsilon)
            XCTAssertEqual(placed.frame.width, 168, accuracy: epsilon)
            XCTAssertFalse(placed.wasTruncated)
        }

        // Font starts at min(30, slot * 0.85) = 24.93, floored to 24. Every line fits, so it stays there.
        for placed in layout.lines {
            XCTAssertEqual(placed.fontSize, 24, accuracy: epsilon)
        }

        // Stacked top to bottom with no overlap.
        for index in 0..<(layout.lines.count - 1) {
            let upper = layout.lines[index].frame
            let lower = layout.lines[index + 1].frame
            XCTAssertLessThanOrEqual(upper.y + upper.height, lower.y + epsilon)
        }
        XCTAssertEqual(layout.lines[0].frame.y, 4, accuracy: epsilon)
        XCTAssertEqual(layout.lines[2].frame.y + layout.lines[2].frame.height, 92, accuracy: epsilon)
    }

    func testLongTextShrinksWithoutTruncatingWhenItFits() {
        // 20 characters at size 16 is 160 px, which fits in the 168 px text area.
        // At size 17 it would be 170 px, so the shrink must stop at 16.
        let content = SpoolLabelContent(brand: "Long Brand Name Here", materialLine: "PLA Basic", colorName: "Black")
        let layout = makeLayout(content)
        let brand = layout.lines[0]

        XCTAssertEqual(brand.fontSize, 16, accuracy: epsilon)
        XCTAssertEqual(brand.text, "Long Brand Name Here")
        XCTAssertFalse(brand.wasTruncated)
    }

    func testLongBrandShrinksThenTruncatesWithEllipsis() {
        let longBrand: String = String(repeating: "Supercalifragilistic", count: 3)
        let content = SpoolLabelContent(brand: longBrand, materialLine: "PLA Basic", colorName: "Black")
        let layout = makeLayout(content)
        let brand = layout.lines[0]

        XCTAssertTrue(brand.wasTruncated)
        XCTAssertEqual(brand.fontSize, 14, accuracy: epsilon)
        XCTAssertTrue(brand.text.hasSuffix("\u{2026}"))
        XCTAssertLessThan(brand.text.count, longBrand.count)
        XCTAssertLessThanOrEqual(measure(brand.text, brand.fontSize, brand.bold), brand.frame.width + epsilon)
        XCTAssertLessThanOrEqual(brand.frame.x + brand.frame.width, 176 - 4 + epsilon)
    }

    func testEmptyColorCollapsesToTwoLinesWithBiggerSlots() {
        let content = SpoolLabelContent(brand: "Bambu", materialLine: "PLA Basic", colorName: "   ")
        let layout = makeLayout(content)

        XCTAssertEqual(layout.lines.map { $0.text }, ["Bambu", "PLA Basic"])
        // 88 / 2 = 44 px slots, which is bigger than the 29.3 px slots of three lines.
        for placed in layout.lines {
            XCTAssertEqual(placed.frame.height, 44, accuracy: epsilon)
            // min(30, 44 * 0.85) = 30, the maximum.
            XCTAssertEqual(placed.fontSize, 30, accuracy: epsilon)
        }
    }

    func testWhitespaceOnlyBrandIsOmitted() {
        let content = SpoolLabelContent(brand: "  \n ", materialLine: " PLA ", colorName: "Red")
        let layout = makeLayout(content)
        XCTAssertEqual(layout.lines.map { $0.text }, ["PLA", "Red"])
    }

    func testAllEmptyContentReturnsNoLines() {
        let layout = makeLayout(SpoolLabelContent())
        XCTAssertEqual(layout.lines, [])
        XCTAssertNil(layout.qrFrame)
        XCTAssertNil(layout.qrOmittedReason)
        XCTAssertEqual(layout.canvasWidth, 176)
        XCTAssertEqual(layout.canvasHeight, 96)
    }

    // MARK: - Detail and spool ID

    func testDetailAndSpoolIDLines() {
        let content = SpoolLabelContent(
            brand: "Bambu",
            materialLine: "PLA Basic",
            colorName: "Black",
            detail: "Shelf B2",
            spoolID: "1234abcd"
        )
        var options = SpoolLabelOptions()
        options.showSpoolID = true
        let layout = makeLayout(content, options: options)

        XCTAssertEqual(layout.lines.map { $0.text }, ["Bambu", "PLA Basic", "Black", "Shelf B2", "#1234abcd"])
        XCTAssertEqual(layout.lines.map { $0.bold }, [true, true, false, false, true])
        // The detail line is never larger than the main lines.
        XCTAssertLessThanOrEqual(layout.lines[3].fontSize, layout.lines[0].fontSize)
        for placed in layout.lines {
            XCTAssertFalse(placed.wasTruncated)
        }
    }

    func testSpoolIDIsHiddenUnlessEnabled() {
        let content = SpoolLabelContent(brand: "Bambu", colorName: "Black", spoolID: "1234abcd")
        let layout = makeLayout(content)
        XCTAssertEqual(layout.lines.map { $0.text }, ["Bambu", "Black"])
    }

    func testSpoolIDDoesNotDoubleTheHash() {
        let content = SpoolLabelContent(brand: "Bambu", spoolID: " #7 ")
        var options = SpoolLabelOptions()
        options.showSpoolID = true
        let layout = makeLayout(content, options: options)
        XCTAssertEqual(layout.lines.map { $0.text }, ["Bambu", "#7"])
    }

    func testBlankDetailIsOmitted() {
        let content = SpoolLabelContent(brand: "Bambu", detail: "   ")
        let layout = makeLayout(content)
        XCTAssertEqual(layout.lines.map { $0.text }, ["Bambu"])
    }

    // MARK: - QR code

    func testQRIsPlacedOnTheRightAsASquare() {
        // 12 x 30 is wide enough: text area is 240 - 8 - 88 - 4 = 140 px, which is at least 45% of 240.
        // The 12 x 22 label caps the QR at 70 px instead, see testQRFitsOnThe12x22LabelAtReducedSize.
        var options = SpoolLabelOptions()
        options.includeQR = true
        options.qrPayload = "https://example.invalid/spool/1"
        let content = SpoolLabelContent(brand: "Bambu", materialLine: "PLA Basic", colorName: "Black")
        let layout = makeLayout(content, size: .d110_12x30, options: options)

        XCTAssertNil(layout.qrOmittedReason)
        guard let qr = layout.qrFrame else {
            XCTFail("expected a QR frame")
            return
        }
        // 31 bytes -> 25 modules; the room is 88 px, so 3 px per module = 75 px, centred vertically.
        XCTAssertEqual(qr.width, qr.height, accuracy: epsilon)
        XCTAssertEqual(qr.width, 75, accuracy: epsilon)
        XCTAssertEqual(qr.y, 4 + (88 - 75) / 2, accuracy: epsilon)
        XCTAssertEqual(qr.x, 240 - 4 - 75, accuracy: epsilon)

        // Text never reaches into the QR square, and there is at least one margin of gap.
        for placed in layout.lines {
            XCTAssertLessThanOrEqual(placed.frame.x + placed.frame.width, qr.x - 4 + epsilon)
        }
        assertInsideCanvas(layout)
    }

    func testQRFitsOnThe12x22Label() {
        // "NC:1" is 4 bytes -> 21 modules. Room is min(88, 168 - 4 - 79.2) = 84.8 px, so 4 px per
        // module = 84 px, leaving 168 - 84 - 4 = 80 px of text, just over the 45% (79.2 px) floor.
        var options = SpoolLabelOptions()
        options.includeQR = true
        options.qrPayload = "NC:1"
        let layout = makeLayout(SpoolLabelContent(brand: "Bambu", colorName: "Black"), options: options)

        XCTAssertNil(layout.qrOmittedReason)
        guard let qr = layout.qrFrame else {
            XCTFail("expected a QR frame on the 12 x 22 label")
            return
        }
        XCTAssertEqual(qr.width, 84, accuracy: epsilon)
        XCTAssertEqual(qr.height, 84, accuracy: epsilon)
        XCTAssertEqual(qr.x, 176 - 4 - 84, accuracy: epsilon)
        XCTAssertEqual(qr.y, 4 + (88 - 84) / 2, accuracy: epsilon)
        for placed in layout.lines {
            XCTAssertEqual(placed.frame.width, 80, accuracy: epsilon)
            XCTAssertLessThanOrEqual(placed.frame.x + placed.frame.width, qr.x - 4 + epsilon)
        }
        assertInsideCanvas(layout)
    }

    func testDeepLinkQRStillFitsOn12x22AtThreePixelModules() {
        // A 20-byte deep link is a version 2 code: 25 modules. 84.8 / 25 -> 3 px each = 75 px.
        var options = SpoolLabelOptions()
        options.includeQR = true
        options.qrPayload = "nozzlecast://spool/1"
        let layout = makeLayout(SpoolLabelContent(brand: "Bambu", colorName: "Black"), options: options)
        XCTAssertEqual(layout.qrFrame?.width ?? 0, 75, accuracy: epsilon)
        XCTAssertNil(layout.qrOmittedReason)
    }

    func testTooLongPayloadDropsTheQRWithAReason() {
        // 200 bytes needs a version 9 code (53 modules); 2 px per module would be 106 px, which
        // doesn't fit the 84.8 px of room.
        var options = SpoolLabelOptions()
        options.includeQR = true
        options.qrPayload = String(repeating: "a", count: 200)
        let layout = makeLayout(SpoolLabelContent(brand: "Bambu", colorName: "Black"), options: options)
        XCTAssertNil(layout.qrFrame)
        XCTAssertNotNil(layout.qrOmittedReason)
        assertInsideCanvas(layout)
    }

    func testEstimatedQRModules() {
        XCTAssertEqual(SpoolLabelLayout.estimatedQRModules(byteCount: 1), 21)
        XCTAssertEqual(SpoolLabelLayout.estimatedQRModules(byteCount: 17), 21)
        XCTAssertEqual(SpoolLabelLayout.estimatedQRModules(byteCount: 18), 25)
        XCTAssertEqual(SpoolLabelLayout.estimatedQRModules(byteCount: 271), 57)
        XCTAssertNil(SpoolLabelLayout.estimatedQRModules(byteCount: 272))
    }

    func testQRIsDroppedWhenMarginIsLarge() {
        // 12 x 30 with a 40 px margin: inner height 96 - 80 = 16, so side 16 and
        // text area 240 - 80 - 16 - 40 = 104 px, which is under 108 px (45% of 240). The QR is dropped.
        var options = SpoolLabelOptions()
        options.includeQR = true
        options.qrPayload = "payload"
        options.margin = 40
        let layout = makeLayout(SpoolLabelContent(brand: "Bambu"), size: .d110_12x30, options: options)

        XCTAssertNil(layout.qrFrame)
        XCTAssertNotNil(layout.qrOmittedReason)
        assertInsideCanvas(layout)
    }

    func testNoQRWhenPayloadIsEmptyAndNoReasonIsGiven() {
        var options = SpoolLabelOptions()
        options.includeQR = true
        options.qrPayload = "   "
        let layout = makeLayout(SpoolLabelContent(brand: "Bambu"), options: options)

        XCTAssertNil(layout.qrFrame)
        XCTAssertNil(layout.qrOmittedReason)
    }

    func testNoQRWhenNotRequested() {
        var options = SpoolLabelOptions()
        options.qrPayload = "https://example.invalid"
        let layout = makeLayout(SpoolLabelContent(brand: "Bambu"), size: .d110_12x40, options: options)

        XCTAssertNil(layout.qrFrame)
        XCTAssertNil(layout.qrOmittedReason)
        for placed in layout.lines {
            XCTAssertEqual(placed.frame.width, 312, accuracy: epsilon)
        }
    }

    // MARK: - Bounds and robustness

    func testAllFramesStayInsideTheCanvas() {
        let contents: [SpoolLabelContent] = [
            SpoolLabelContent(brand: "Bambu", materialLine: "PLA Basic", colorName: "Black"),
            SpoolLabelContent(
                brand: String(repeating: "Wide", count: 30),
                materialLine: String(repeating: "Long", count: 30),
                colorName: String(repeating: "Colour", count: 30),
                detail: "Shelf B2",
                spoolID: "42"
            ),
            SpoolLabelContent(brand: "A", materialLine: "B", colorName: "C", detail: "D", spoolID: "E"),
        ]
        let sizes: [LabelSize] = [.d110_12x22, .d110_12x30, .d110_12x40, .d110_12x50]

        for content in contents {
            for size in sizes {
                for includeQR in [false, true] {
                    var options = SpoolLabelOptions()
                    options.includeQR = includeQR
                    options.qrPayload = "https://example.invalid/spool/1"
                    options.showSpoolID = true
                    assertInsideCanvas(makeLayout(content, size: size, options: options))
                }
            }
        }
    }

    func testOversizedMarginIsClampedAndStaysInside() {
        var options = SpoolLabelOptions()
        options.margin = 1000
        options.includeQR = true
        options.qrPayload = "payload"
        let layout = makeLayout(SpoolLabelContent(brand: "Bambu", colorName: "Black"), options: options)
        assertInsideCanvas(layout)
    }

    func testUnicodeTextDoesNotCrash() {
        let content = SpoolLabelContent(
            brand: "\u{1F9F5} Bambu Lab \u{2728} \u{00DC}n\u{00EF}c\u{00F8}d\u{00E9} \u{65E5}\u{672C}\u{8A9E} caf\u{00E9}",
            materialLine: "PLA \u{1F680}",
            colorName: "\u{6570}\u{5B57}",
            detail: "\u{1F4E6}\u{1F4E6}\u{1F4E6}\u{1F4E6}\u{1F4E6}\u{1F4E6}\u{1F4E6}\u{1F4E6}\u{1F4E6}",
            spoolID: "\u{7A7A}"
        )
        var options = SpoolLabelOptions()
        options.showSpoolID = true
        options.includeQR = true
        options.qrPayload = "payload"
        let layout = makeLayout(content, options: options)

        XCTAssertEqual(layout.lines.count, 5)
        for placed in layout.lines {
            XCTAssertLessThanOrEqual(measure(placed.text, placed.fontSize, placed.bold), placed.frame.width + epsilon)
        }
        assertInsideCanvas(layout)
    }
}
