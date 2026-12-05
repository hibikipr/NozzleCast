import Foundation

// Contract shared by the bitmap encoder (LabelBitmap.swift) and the print session
// (NiimbotSession.swift). Mirrors niimbluelib's `EncodedImage` / `ImageRow`
// (src/utils/image_encoder.ts, MIT, https://github.com/MultiMote/niimbluelib), single-colour only.

/// One run of identical rows in the page bitmap, in printer orientation.
public struct NiimbotImageRow: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// All-white rows: sent as PrintEmptyRow.
        case void
        /// Rows with ink: sent as PrintBitmapRowIndexed (<= 6 black pixels) or PrintBitmapRow.
        case pixels
    }

    public var kind: Kind
    /// First row index of the run (0-based, in printer orientation).
    public var rowNumber: Int
    /// How many consecutive identical rows this run covers (1...255 per packet; the encoder
    /// splits longer runs).
    public var repeatCount: Int
    /// Number of black pixels in ONE row of the run. 0 for `.void`.
    public var blackPixelCount: Int
    /// Packed 1-bit row data, MSB first, `cols / 8` bytes; nil for `.void`.
    public var data: [UInt8]?

    public init(kind: Kind, rowNumber: Int, repeatCount: Int, blackPixelCount: Int, data: [UInt8]?) {
        self.kind = kind
        self.rowNumber = rowNumber
        self.repeatCount = repeatCount
        self.blackPixelCount = blackPixelCount
        self.data = data
    }
}

/// A page ready to be turned into print-session packets.
public struct NiimbotEncodedImage: Equatable, Sendable {
    /// Width across the print head in pixels, padded up to a multiple of 8.
    public var cols: Int
    /// Length along the feed direction in pixels (number of rows).
    public var rows: Int
    public var rowRuns: [NiimbotImageRow]

    public init(cols: Int, rows: Int, rowRuns: [NiimbotImageRow]) {
        self.cols = cols
        self.rows = rows
        self.rowRuns = rowRuns
    }
}
