import XCTest
import NiimbotLabel
@testable import KatasymbolLabel

final class KatasymbolEncoderTests: XCTestCase {
    /// The synthetic bitmap the vector script drew.
    private func bitmap(_ w: Int, _ h: Int) -> LabelBitmap {
        var b = LabelBitmap(width: w, height: h)
        for y in 0..<h {
            for x in 0..<w where ((x * 7 + y * 3) % 11 < 4 || x == 20 || y == 5) { b[x, y] = true }
        }
        return b
    }

    private typealias Vector = (name: String, width: Int, height: Int, continuous: Bool, last: Bool, density: Int, lengthMm: Int, columns: Int, left: Int, right: Int, buffers: [(String, String)])

    /// Made by the reference driver's `e11Raster`, `e11Margins` and `encodeE11Label` (uncompressed).
    private let vectors: [Vector] = [
        ("cont-176x96", 176, 96, true, true, 4, 22, 144, 16, 16, [("ec72ece46e74fbeb", "37030e5390000c00100010000000")]),
        ("die-480x88", 480, 88, false, true, 7, 60, 448, 16, 16, [("c9c2a971a6d6debd", "4906025f4c010c00100010000000"), ("e40e78798d9da3cd", "4e030c5f74000c00100010000000")]),
        ("long-1000x96", 1000, 96, false, false, 1, 125, 968, 16, 16, [("848ec847697133d0", "840602474c010c00100010000000"), ("cc0465adc727dfba", "9d0600474c010c00100010000000"), ("95ee1d12a69d06ce", "6e05044730010c00100010000000")]),
        ("thin-100x40", 100, 40, true, true, 3, 12, 68, 16, 16, [("90a656248ca72ebb", "11010e4f44000c00100010000000")]),
    ]

    func testBuffersMatchTheReferenceDriver() throws {
        for v in vectors {
            let raster = try KatasymbolEncoder.columnBytes(for: bitmap(v.width, v.height))
            XCTAssertEqual(raster.columns, v.columns, v.name)
            let margins = KatasymbolEncoder.margins(lengthMm: v.lengthMm, columns: raster.columns, continuous: v.continuous)
            XCTAssertEqual(margins.left, v.left, "\(v.name) left")
            XCTAssertEqual(margins.right, v.right, "\(v.name) right")
            let encoded = KatasymbolEncoder.encode(
                columnBytes: raster.bytes, columns: raster.columns, density: v.density, last: v.last,
                margins: margins, compress: { $0 }
            )
            XCTAssertEqual(encoded.buffers.count, v.buffers.count, v.name)
            for (i, expected) in v.buffers.enumerated() where i < encoded.buffers.count {
                XCTAssertEqual(fnv(encoded.buffers[i]), expected.0, "\(v.name) buffer \(i)")
                XCTAssertEqual(hexString(Array(encoded.buffers[i][0..<14])), expected.1, "\(v.name) header \(i)")
            }
        }
    }

    // (length mm, columns, continuous, dots per mm, left, right) from the reference e11Margins.
    private let marginVectors: [(Int, Int, Bool, Double, Int, Int)] = [
        (22, 144, false, 8, 16, 16),
        (30, 224, false, 7.9, 6, 7),
        (30, 224, true, 7.9, 15, 15),
        (12, 100, false, 7.5, 4, 4),
        (25, 160, false, 8, 20, 20),
    ]

    func testMarginsMatchTheReferenceDriver() {
        for (length, columns, continuous, dpmm, left, right) in marginVectors {
            let m = KatasymbolEncoder.margins(lengthMm: length, columns: columns, continuous: continuous, dotsPerMm: dpmm)
            XCTAssertEqual(m.left, left, "\(length) mm \(columns) cols \(dpmm) dpmm continuous \(continuous)")
            XCTAssertEqual(m.right, right, "\(length) mm \(columns) cols \(dpmm) dpmm continuous \(continuous)")
        }
    }

    func testTheDesignSitsInTheMiddle88DotsOfTheHeadAndLosesItsBlankEnds() throws {
        var b = LabelBitmap(width: 100, height: 88)
        b[16, 0] = true          // first printed column, top row
        b[16, 87] = true         // same column, bottom row
        b[15, 3] = true          // inside the first 2 mm: not sent
        b[83, 10] = true         // last printed column
        b[84, 10] = true         // inside the last 2 mm: not sent
        let raster = try KatasymbolEncoder.columnBytes(for: b)
        XCTAssertEqual(raster.columns, 68)
        // 88 rows are centred on 96 dots: row 0 is head dot 4 and row 87 is head dot 91.
        XCTAssertEqual(raster.bytes[0], 1 << 4)
        XCTAssertEqual(raster.bytes[11], 1 << 3)
        XCTAssertEqual(raster.bytes.reduce(0) { $0 + $1.nonzeroBitCount }, 3)
        XCTAssertEqual(raster.bytes[67 * 12 + 1], 1 << 6)   // row 10 -> dot 14 -> byte 1, bit 6
    }

    func testATallBitmapKeepsItsMiddle88Rows() throws {
        var b = LabelBitmap(width: 100, height: 96)
        b[20, 3] = true     // cut off
        b[20, 4] = true     // first kept row
        b[20, 91] = true    // last kept row
        b[20, 92] = true    // cut off
        let raster = try KatasymbolEncoder.columnBytes(for: b)
        XCTAssertEqual(raster.bytes.reduce(0) { $0 + $1.nonzeroBitCount }, 2)
    }

    func testALabelNotLongerThanItsBlankEndsCannotBePrinted() {
        XCTAssertThrowsError(try KatasymbolEncoder.columnBytes(for: LabelBitmap(width: 32, height: 88))) {
            XCTAssertEqual($0 as? KatasymbolEncoderError, .labelTooShort)
        }
    }

    func testOnlyTheLastBufferOfTheLastLabelEndsTheJob() throws {
        let raster = try KatasymbolEncoder.columnBytes(for: bitmap(1000, 96))
        let encoded = KatasymbolEncoder.encode(columnBytes: raster.bytes, columns: raster.columns, density: 4, last: true, margins: (16, 16), compress: { $0 })
        XCTAssertEqual(encoded.buffers.count, 3)
        XCTAssertEqual(encoded.buffers.map { $0[2] }, [0x02, 0x00, 0x0C] as [UInt8])
        let notLast = KatasymbolEncoder.encode(columnBytes: raster.bytes, columns: raster.columns, density: 4, last: false, margins: (16, 16), compress: { $0 })
        XCTAssertEqual(notLast.buffers.map { $0[2] }, [0x02, 0x00, 0x04] as [UInt8])
    }

    func testDensityGoesInThePageRegister() throws {
        let raster = try KatasymbolEncoder.columnBytes(for: bitmap(176, 88))
        let one = KatasymbolEncoder.encode(columnBytes: raster.bytes, columns: raster.columns, density: 1, last: true, margins: (16, 16), compress: { $0 })
        let seven = KatasymbolEncoder.encode(columnBytes: raster.bytes, columns: raster.columns, density: 7, last: true, margins: (16, 16), compress: { $0 })
        XCTAssertEqual(one.buffers[0][3], UInt8(3 | (1 << 2) | (1 << 6)))
        XCTAssertEqual(seven.buffers[0][3], UInt8(3 | (7 << 2) | (1 << 6)))
    }

    func testDesignSizeLeavesRoomForTheBlankEnds() {
        let size = KatasymbolE11.designSize(forLabelLengthMm: 30)
        XCTAssertEqual(size.widthMm, 11)
        XCTAssertEqual(size.lengthMm, 26)
    }

    func testPaddingKeepsTheWholeDesignThroughTheEncoder() throws {
        var design = LabelBitmap(width: 26 * 8, height: 88)
        design[0, 0] = true
        design[26 * 8 - 1, 87] = true
        design[100, 40] = true
        let padded = KatasymbolE11.paddedForBlankEnds(design)
        XCTAssertEqual(padded.width, 30 * 8)
        XCTAssertEqual(padded.blackPixelCount, 3)
        let raster = try KatasymbolEncoder.columnBytes(for: padded)
        XCTAssertEqual(raster.columns, 26 * 8)
        XCTAssertEqual(raster.bytes.reduce(0) { $0 + $1.nonzeroBitCount }, 3)
    }
}
