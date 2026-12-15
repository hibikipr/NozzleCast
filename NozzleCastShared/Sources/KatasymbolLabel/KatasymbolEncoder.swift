import Foundation
import NiimbotLabel

// Print-buffer layout ported from `families/e11.ts` in the reference web driver
// khromov/supvan-katasymbol-printer-web-ui (MIT), itself a port of the Katasymbol (1.4.29) and
// SUPRINT (1.5.0) Android apps' `G15Print` for the E11. Not verified on an E11 printer.

public enum KatasymbolE11 {
    /// Dots across the print head.
    public static let headDots = 96
    /// Rows the apps draw into (11 mm), centred on the head.
    public static let printDots = 88
    /// Dots per millimetre (203 dpi).
    public static let dotsPerMm = 8
    /// Blank millimetres at each end of a label that are fed rather than sent.
    public static let endMarginMm = 2
    public static let densityRange = 1...7
    public static let defaultDensity = 4

    static let bufferLength = 4000
    static let maxColumns = 332
    static let bytesPerColumn = headDots / 8
    /// Page register byte 3, bits 0...1: the editors' "first paragraph white space" less one.
    static let firstCut = 3

    /// Columns trimmed from each end of a label (the blank ends).
    public static var endDots: Int { endMarginMm * dotsPerMm }
}

extension KatasymbolE11 {
    /// Draw area for a label `lengthMm` long: the printer feeds the first and last 2 mm blank and the
    /// head prints 88 of its 96 dots, so a design is laid out on 11 mm x (length - 4 mm) and
    /// `paddedForBlankEnds` adds the blank ends back.
    public static func designSize(forLabelLengthMm lengthMm: Int) -> (widthMm: Int, lengthMm: Int) {
        (printDots / dotsPerMm, max(lengthMm - 2 * endMarginMm, 1))
    }

    /// `design` with `endDots` blank columns added at each end, so the columns the printer drops are
    /// the added ones and nothing of the design is lost.
    public static func paddedForBlankEnds(_ design: LabelBitmap) -> LabelBitmap {
        let pad = endDots
        var out = LabelBitmap(width: design.width + 2 * pad, height: design.height)
        for y in 0..<design.height {
            for x in 0..<design.width where design[x, y] { out[x + pad, y] = true }
        }
        return out
    }
}

public enum KatasymbolEncoderError: Error, Equatable, Sendable {
    case labelTooShort
}

public struct KatasymbolLabelBuffers: Sendable {
    /// The 4000-byte print buffers before compression, in print order.
    public var buffers: [[UInt8]]
    /// One LZMA stream per buffer.
    public var streams: [[UInt8]]
}

public enum KatasymbolEncoder {
    /// The label's dots as the head takes them: 12 bytes per column, row `r` in byte `r / 8`, bit
    /// `r % 8` (`ImgConverter.GetAllBytes`), after centring the middle 88 rows of the design on the
    /// 96-dot head and dropping `endDots` columns at either end. Column 0 prints first.
    public static func columnBytes(for bitmap: LabelBitmap, endDots: Int = KatasymbolE11.endDots) throws -> (bytes: [UInt8], columns: Int) {
        let cols = bitmap.width - 2 * endDots
        if cols <= 0 { throw KatasymbolEncoderError.labelTooShort }
        let rows = min(bitmap.height, KatasymbolE11.printDots)
        let sourceTop = (bitmap.height - rows) / 2
        let top = (KatasymbolE11.headDots - rows) >> 1
        var bytes = [UInt8](repeating: 0, count: cols * KatasymbolE11.bytesPerColumn)
        for r in 0..<rows {
            let headRow = top + r
            for c in 0..<cols where bitmap[c + endDots, sourceTop + r] {
                bytes[c * KatasymbolE11.bytesPerColumn + (headRow >> 3)] |= UInt8(1 << (headRow & 7))
            }
        }
        return (bytes, cols)
    }

    /// Margin fields of the buffer header, in dots (`G15Print.initLZMADataB`, in Java float
    /// arithmetic): continuous tape gets the end margin times the dots per mm on both sides, die-cut
    /// labels whatever the label length leaves around the image, at least 4.
    public static func margins(lengthMm: Int, columns: Int, continuous: Bool, dotsPerMm: Double = 8) -> (left: Int, right: Int) {
        let f = Float(dotsPerMm)
        if continuous {
            let m = Int((Float(KatasymbolE11.endMarginMm) * f).rounded(.towardZero))
            return (m, m)
        }
        let span = Float(lengthMm) * f - Float(columns)
        let left = Int((span / 2).rounded(.towardZero))
        let right = Int((span - Float(left)).rounded(.towardZero))
        return (max(4, left), max(4, right))
    }

    /// One label's print buffers and their LZMA streams (`G15Print.initLZMADataB`). The 4000-byte
    /// buffer is cleared for every label but not between its buffers, so a short last buffer keeps
    /// columns of the one before beyond its length; every stream is the whole 4000 bytes.
    public static func encode(
        columnBytes bytes: [UInt8],
        columns total: Int,
        density: Int,
        last: Bool,
        margins: (left: Int, right: Int),
        compress: ([UInt8]) -> [UInt8] = KatasymbolLZMA.compress
    ) -> KatasymbolLabelBuffers {
        let bpc = KatasymbolE11.bytesPerColumn
        var buf = [UInt8](repeating: 0, count: KatasymbolE11.bufferLength)
        var buffers: [[UInt8]] = []
        var streams: [[UInt8]] = []
        var current = 0
        while current < total {
            let pageStart = current == 0
            let cols = min(KatasymbolE11.maxColumns, total - current)
            let pageEnd = current + cols == total
            for (k, byte) in bytes[(current * bpc)..<((current + cols) * bpc)].enumerated() { buf[14 + k] = byte }
            current += cols
            // Page register: start / end / job end flags, cut 0, no paper saving; first cut, density
            // and material 1.
            buf[2] = (pageStart ? 0x02 : 0) | (pageEnd ? 0x04 : 0) | (pageEnd && last ? 0x08 : 0)
            buf[3] = UInt8(truncatingIfNeeded: KatasymbolE11.firstCut | ((density & 0xFF) << 2) | (1 << 6))
            buf[4] = UInt8(truncatingIfNeeded: cols)
            buf[5] = UInt8(truncatingIfNeeded: cols >> 8)
            buf[6] = UInt8(bpc)
            buf[8] = UInt8(truncatingIfNeeded: margins.left)
            buf[9] = UInt8(truncatingIfNeeded: margins.left >> 8)
            buf[10] = UInt8(truncatingIfNeeded: margins.right)
            buf[11] = UInt8(truncatingIfNeeded: margins.right >> 8)
            // Checksum: header bytes 2...13 plus the last byte of every full 256-byte block.
            let length = cols * bpc + 14
            var sum = 0
            for j in 2..<14 { sum += Int(buf[j]) }
            if length >= 256 { for k in 1...(length / 256) { sum += Int(buf[k * 256 - 1]) } }
            buf[0] = UInt8(truncatingIfNeeded: sum)
            buf[1] = UInt8(truncatingIfNeeded: sum >> 8)
            buffers.append(buf)
            streams.append(compress(buf))
        }
        return KatasymbolLabelBuffers(buffers: buffers, streams: streams)
    }
}
