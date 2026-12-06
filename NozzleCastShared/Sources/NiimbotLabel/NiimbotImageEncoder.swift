import Foundation

// Port of niimbluelib's ImageEncoder.encode (single colour, no "check" rows).
// Reference: https://github.com/MultiMote/niimbluelib, src/utils/image_encoder.ts (MIT).

/// How the reading-orientation bitmap is mapped onto the printer's row/column grid.
public enum NiimbotImageRotation: Equatable, Sendable {
    /// niimbluelib printDirection "left": printer image = source rotated 90 degrees clockwise.
    case clockwise90
    /// niimbluelib printDirection "top": printer row = source row, printer column = source column.
    case none
}

public enum NiimbotImageEncoder {
    /// Maximum repeat count of one run (one packet).
    public static let maxRepeat: Int = 255

    /// Mapping, printer row r / printer column c -> source pixel:
    /// - `.clockwise90` ("left"): the reference's CanvasImageSource.getPixelColor(x: c, y: r, "left")
    ///   uses idx = (height - 1 - c) * width + r, i.e. source x = r, source y = height - 1 - c.
    ///   rows = source width, cols = ceil(source height / 8) * 8.
    /// - `.none` ("top"): idx = r * width + c, i.e. source x = c, source y = r.
    ///   rows = source height, cols = ceil(source width / 8) * 8.
    /// Columns beyond the source extent are white padding. Pixels are packed MSB first
    /// (bit 7 = leftmost column). Consecutive identical rows merge into one run (split at 255);
    /// all-white rows are `.void`. `blackPixelCount` is the count in ONE row of the run
    /// (the reference likewise keeps the first row's count).
    public static func encode(_ bitmap: LabelBitmap, rotation: NiimbotImageRotation = .clockwise90) -> NiimbotEncodedImage {
        let rows: Int
        let originalCols: Int
        switch rotation {
        case .clockwise90:
            rows = bitmap.width
            originalCols = bitmap.height
        case .none:
            rows = bitmap.height
            originalCols = bitmap.width
        }
        let cols: Int = ((originalCols + 7) / 8) * 8
        let bytesPerRow: Int = cols / 8

        var runs: [NiimbotImageRow] = []

        for row in 0..<rows {
            var data: [UInt8] = [UInt8](repeating: 0, count: bytesPerRow)
            var black: Int = 0
            for col in 0..<originalCols {
                let isBlack: Bool
                switch rotation {
                case .clockwise90:
                    isBlack = bitmap[row, bitmap.height - 1 - col]
                case .none:
                    isBlack = bitmap[col, row]
                }
                if isBlack {
                    data[col / 8] |= UInt8(0x80) >> UInt8(col % 8)
                    black += 1
                }
            }
            let isVoid: Bool = (black == 0)

            if let lastIndex = runs.indices.last {
                let last: NiimbotImageRow = runs[lastIndex]
                let sameKind: Bool = (last.kind == .void) == isVoid
                let sameData: Bool = isVoid || (last.data ?? []) == data
                if sameKind && sameData && last.repeatCount < maxRepeat {
                    runs[lastIndex].repeatCount += 1
                    continue
                }
            }
            runs.append(NiimbotImageRow(
                kind: isVoid ? .void : .pixels,
                rowNumber: row,
                repeatCount: 1,
                blackPixelCount: black,
                data: isVoid ? nil : data
            ))
        }

        return NiimbotEncodedImage(cols: cols, rows: rows, rowRuns: runs)
    }
}
