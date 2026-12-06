import XCTest
@testable import NiimbotLabel

final class NiimbotImageEncoderTests: XCTestCase {

    // MARK: Helpers

    private func bitmap(_ lines: [String]) -> LabelBitmap {
        let h: Int = lines.count
        let w: Int = lines.first?.count ?? 0
        var b: LabelBitmap = LabelBitmap(width: w, height: h)
        for (y, line) in lines.enumerated() {
            for (x, ch) in line.enumerated() where ch == "#" {
                b[x, y] = true
            }
        }
        return b
    }

    private func hex(_ data: [UInt8]?) -> String {
        guard let data = data else { return "" }
        return data.map { String(format: "%02x", $0) }.joined()
    }

    /// Expands runs back into per-printer-row byte arrays (void rows -> zeros).
    private func expandRows(_ image: NiimbotEncodedImage) -> [[UInt8]] {
        var out: [[UInt8]] = []
        for run in image.rowRuns {
            let row: [UInt8] = run.data ?? [UInt8](repeating: 0, count: image.cols / 8)
            for _ in 0..<run.repeatCount { out.append(row) }
        }
        return out
    }

    /// Inverse of the "left" rotation: rebuilds the reading-orientation bitmap.
    private func decodeClockwise90(_ image: NiimbotEncodedImage, width: Int, height: Int) -> LabelBitmap {
        var b: LabelBitmap = LabelBitmap(width: width, height: height)
        let rows: [[UInt8]] = expandRows(image)
        for r in 0..<image.rows {
            for c in 0..<image.cols {
                let on: Bool = (rows[r][c / 8] & (UInt8(0x80) >> UInt8(c % 8))) != 0
                if on { b[r, height - 1 - c] = true }
            }
        }
        return b
    }

    private typealias Golden = (row: Int, repeats: Int, kind: String, hex: String, black: Int)

    private func assertGolden(_ image: NiimbotEncodedImage, cols: Int, rows: Int, _ golden: [Golden],
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(image.cols, cols, file: file, line: line)
        XCTAssertEqual(image.rows, rows, file: file, line: line)
        XCTAssertEqual(image.rowRuns.count, golden.count, file: file, line: line)
        for (run, g) in zip(image.rowRuns, golden) {
            XCTAssertEqual(run.rowNumber, g.row, file: file, line: line)
            XCTAssertEqual(run.repeatCount, g.repeats, file: file, line: line)
            XCTAssertEqual(run.kind == .void ? "void" : "pixels", g.kind, file: file, line: line)
            XCTAssertEqual(hex(run.data), g.hex, file: file, line: line)
            XCTAssertEqual(run.blackPixelCount, g.black, file: file, line: line)
        }
    }

    // MARK: LabelBitmap

    func testSubscriptBoundsAndAscii() {
        var b: LabelBitmap = LabelBitmap(width: 3, height: 2)
        XCTAssertEqual(b.blackPixelCount, 0)
        b[0, 0] = true
        b[2, 1] = true
        b[5, 5] = true   // ignored
        b[-1, 0] = true  // ignored
        XCTAssertTrue(b[0, 0])
        XCTAssertFalse(b[9, 9])
        XCTAssertFalse(b[-1, 0])
        XCTAssertEqual(b.blackPixelCount, 2)
        XCTAssertEqual(b.asciiArt(), "#..\n..#")
    }

    func testGrayscaleThreshold() {
        let b: LabelBitmap = LabelBitmap(grayscale: [0, 127, 128, 255], width: 2, height: 2)
        XCTAssertEqual(b.asciiArt(), "##\n..")
        let c: LabelBitmap = LabelBitmap(grayscale: [0, 127, 128, 255], width: 2, height: 2, threshold: 128)
        XCTAssertEqual(b, c)
        let d: LabelBitmap = LabelBitmap(grayscale: [10, 50, 100, 200], width: 4, height: 1, threshold: 60)
        XCTAssertEqual(d.asciiArt(), "##..")
    }

    func testRGBAThresholdAndTransparency() {
        let rgba: [UInt8] = [
            0, 0, 0, 255,        // opaque black -> black
            255, 255, 255, 255,  // opaque white -> white
            0, 0, 0, 0,          // fully transparent -> white
            200, 200, 200, 255,  // light grey -> white
            255, 0, 0, 255,      // red: luminance 76 -> black
            0, 0, 0, 40,         // mostly transparent black: 255*(1-40/255)=215 -> white
        ]
        let b: LabelBitmap = LabelBitmap(rgba: rgba, width: 6, height: 1)
        XCTAssertEqual(b.asciiArt(), "#...#.")
        // Premultiplied transparent pixel is also white.
        let p: LabelBitmap = LabelBitmap(rgba: [0, 0, 0, 0], width: 1, height: 1, premultiplied: true)
        XCTAssertEqual(p.blackPixelCount, 0)
    }

    // MARK: Exact bytes

    func testTiny3x2Rotated() {
        let img: NiimbotEncodedImage = NiimbotImageEncoder.encode(bitmap(["#.#", ".##"]))
        XCTAssertEqual(img.cols, 8)
        XCTAssertEqual(img.rows, 3)
        XCTAssertEqual(img.rowRuns.map { hex($0.data) }, ["40", "80", "c0"])
    }

    func testPaddingToMultipleOfEight() {
        let b: LabelBitmap = LabelBitmap(width: 4, height: 9)
        XCTAssertEqual(NiimbotImageEncoder.encode(b).cols, 16)
        XCTAssertEqual(NiimbotImageEncoder.encode(b).rows, 4)
        XCTAssertEqual(NiimbotImageEncoder.encode(b, rotation: .none).cols, 8)
        XCTAssertEqual(NiimbotImageEncoder.encode(b, rotation: .none).rows, 9)
    }

    func testVoidRowsAndMerging() {
        let img: NiimbotImageEncoder.Type = NiimbotImageEncoder.self
        let out: NiimbotEncodedImage = img.encode(bitmap(["............", "#...........", "#...........",
                                                          "............", "............", "###.#..#..##"]),
                                                  rotation: .none)
        XCTAssertEqual(out.rowRuns.count, 4)
        XCTAssertEqual(out.rowRuns[0].kind, .void)
        XCTAssertNil(out.rowRuns[0].data)
        XCTAssertEqual(out.rowRuns[0].blackPixelCount, 0)
        XCTAssertEqual(out.rowRuns[1].repeatCount, 2)
        XCTAssertEqual(out.rowRuns[1].rowNumber, 1)
        XCTAssertEqual(out.rowRuns[2].kind, .void)
        XCTAssertEqual(out.rowRuns[2].repeatCount, 2)
        XCTAssertEqual(out.rowRuns[3].rowNumber, 5)
    }

    func testRepeatSplitsAt255() {
        // 300 identical black rows with .none: one source row repeated.
        var b: LabelBitmap = LabelBitmap(width: 8, height: 300)
        for y in 0..<300 { b[0, y] = true }
        let img: NiimbotEncodedImage = NiimbotImageEncoder.encode(b, rotation: .none)
        XCTAssertEqual(img.rowRuns.map { $0.repeatCount }, [255, 45])
        XCTAssertEqual(img.rowRuns.map { $0.rowNumber }, [0, 255])
        XCTAssertEqual(img.rowRuns[0].blackPixelCount, 1)
        // 300 white rows split too.
        let w: NiimbotEncodedImage = NiimbotImageEncoder.encode(LabelBitmap(width: 8, height: 300), rotation: .none)
        XCTAssertEqual(w.rowRuns.map { $0.repeatCount }, [255, 45])
        XCTAssertEqual(w.rowRuns[0].kind, .void)
    }

    func testBlackPixelCountPerRowOfRun() {
        let img: NiimbotEncodedImage = NiimbotImageEncoder.encode(
            bitmap(["#.........", "#.........", "#.........", "#.........", "##########"]), rotation: .none)
        XCTAssertEqual(img.rowRuns.count, 2)
        XCTAssertEqual(img.rowRuns[0].repeatCount, 4)
        XCTAssertEqual(img.rowRuns[0].blackPixelCount, 1)  // one row, not 4
        XCTAssertEqual(img.rowRuns[1].blackPixelCount, 10)
    }

    // MARK: Golden vectors from niimbluelib ImageEncoder.encode (node port of the reference)
    // Each tuple: (rowNumber, repeat, dataType, black row data hex, blackPixelsCount).

    func testGoldenTiny3x2() {
        let b: LabelBitmap = bitmap(["#.#", ".##"])
        assertGolden(NiimbotImageEncoder.encode(b), cols: 8, rows: 3, [
            (0, 1, "pixels", "40", 1),
            (1, 1, "pixels", "80", 1),
            (2, 1, "pixels", "c0", 2),
        ])
        assertGolden(NiimbotImageEncoder.encode(b, rotation: .none), cols: 8, rows: 2, [
            (0, 1, "pixels", "a0", 2),
            (1, 1, "pixels", "60", 2),
        ])
    }

    func testGoldenLShape10x5() {
        let b: LabelBitmap = bitmap(["#.........", "#.........", "#.........", "#.........", "##########"])
        assertGolden(NiimbotImageEncoder.encode(b), cols: 8, rows: 10, [
            (0, 1, "pixels", "f8", 5),
            (1, 9, "pixels", "80", 1),
        ])
        assertGolden(NiimbotImageEncoder.encode(b, rotation: .none), cols: 16, rows: 5, [
            (0, 4, "pixels", "8000", 1),
            (4, 1, "pixels", "ffc0", 10),
        ])
    }

    func testGoldenMixed12x6() {
        let b: LabelBitmap = bitmap(["............", "#...........", "#...........",
                                     "............", "............", "###.#..#..##"])
        assertGolden(NiimbotImageEncoder.encode(b), cols: 8, rows: 12, [
            (0, 1, "pixels", "98", 3),
            (1, 2, "pixels", "80", 1),
            (3, 1, "void", "", 0),
            (4, 1, "pixels", "80", 1),
            (5, 2, "void", "", 0),
            (7, 1, "pixels", "80", 1),
            (8, 2, "void", "", 0),
            (10, 2, "pixels", "80", 1),
        ])
        assertGolden(NiimbotImageEncoder.encode(b, rotation: .none), cols: 16, rows: 6, [
            (0, 1, "void", "", 0),
            (1, 2, "pixels", "8000", 1),
            (3, 2, "void", "", 0),
            (5, 1, "pixels", "e930", 7),
        ])
    }

    func testGoldenPattern20x9() {
        let b: LabelBitmap = bitmap([
            "#.#.#.#.#.#.#.#.#.#.", ".##..##..##..##..##.", "....................",
            "....................", "#...................", "#...................",
            "####################", "...##...##...##...##", "#..#.#..#.#..#.#..#.",
        ])
        assertGolden(NiimbotImageEncoder.encode(b), cols: 16, rows: 20, [
            (0, 1, "pixels", "b880", 5),
            (1, 1, "pixels", "2100", 2),
            (2, 1, "pixels", "2180", 3),
            (3, 1, "pixels", "e000", 3),
            (4, 1, "pixels", "6080", 3),
            (5, 1, "pixels", "a100", 3),
            (6, 1, "pixels", "2180", 3),
            (7, 1, "pixels", "2000", 1),
            (8, 1, "pixels", "e080", 4),
            (9, 1, "pixels", "6100", 3),
            (10, 1, "pixels", "a180", 4),
            (11, 1, "pixels", "2000", 1),
            (12, 1, "pixels", "2080", 2),
            (13, 1, "pixels", "e100", 4),
            (14, 1, "pixels", "6180", 4),
            (15, 1, "pixels", "a000", 2),
            (16, 1, "pixels", "2080", 2),
            (17, 1, "pixels", "2100", 2),
            (18, 1, "pixels", "e180", 5),
            (19, 1, "pixels", "6000", 2),
        ])
        assertGolden(NiimbotImageEncoder.encode(b, rotation: .none), cols: 24, rows: 9, [
            (0, 1, "pixels", "aaaaa0", 10),
            (1, 1, "pixels", "666660", 10),
            (2, 2, "void", "", 0),
            (4, 2, "pixels", "800000", 1),
            (6, 1, "pixels", "fffff0", 20),
            (7, 1, "pixels", "18c630", 8),
            (8, 1, "pixels", "94a520", 8),
        ])
    }

    // MARK: Label-sized round trip

    func testRoundTrip176x96() {
        var b: LabelBitmap = LabelBitmap(width: 176, height: 96)
        // Deterministic pseudo-pattern: frame, diagonal, text-like blocks, blank band.
        for x in 0..<176 { b[x, 0] = true; b[x, 95] = true }
        for y in 0..<96 { b[0, y] = true; b[175, y] = true }
        for i in 0..<96 { b[i + 20, i] = true }
        for y in 30..<50 { for x in 100..<140 where (x + y) % 3 != 0 { b[x, y] = true } }
        let img: NiimbotEncodedImage = NiimbotImageEncoder.encode(b)
        XCTAssertEqual(img.rows, 176)
        XCTAssertEqual(img.cols, 96)
        XCTAssertEqual(expandRows(img).count, 176)
        let total: Int = img.rowRuns.reduce(0) { $0 + $1.repeatCount }
        XCTAssertEqual(total, 176)
        for run in img.rowRuns {
            XCTAssertTrue(run.repeatCount >= 1 && run.repeatCount <= 255)
            XCTAssertEqual(run.data?.count ?? 12, 12)
        }
        let decoded: LabelBitmap = decodeClockwise90(img, width: 176, height: 96)
        XCTAssertEqual(decoded, b)
        XCTAssertEqual(decoded.blackPixelCount, b.blackPixelCount)
    }
}
