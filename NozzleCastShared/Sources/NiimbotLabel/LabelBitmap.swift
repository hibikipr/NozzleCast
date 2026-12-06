import Foundation

/// A 1-bit-per-pixel label image, row-major, `true` = black.
///
/// The bitmap is the label as a person reads it (landscape): `width` runs along the feed
/// direction, `height` runs across the print head. Foundation only; callers supply pixels
/// (for example from CoreGraphics) as 8-bit luminance or RGBA bytes.
public struct LabelBitmap: Equatable, Sendable {
    public let width: Int
    public let height: Int
    /// One entry per pixel, row-major (`y * width + x`), `true` = black.
    private var pixels: [Bool]

    /// Creates an all-white bitmap. Negative sizes are clamped to 0.
    public init(width: Int, height: Int) {
        let w: Int = max(0, width)
        let h: Int = max(0, height)
        self.width = w
        self.height = h
        self.pixels = [Bool](repeating: false, count: w * h)
    }

    /// Reads: out-of-range coordinates read as white (`false`).
    /// Writes: out-of-range coordinates are silently ignored.
    public subscript(x: Int, y: Int) -> Bool {
        get {
            if x < 0 || y < 0 || x >= width || y >= height { return false }
            return pixels[y * width + x]
        }
        set {
            if x < 0 || y < 0 || x >= width || y >= height { return }
            pixels[y * width + x] = newValue
        }
    }

    /// `grayscale` holds one 8-bit luminance byte per pixel, row-major. A pixel is black when
    /// its value is strictly less than `threshold`.
    public init(grayscale: [UInt8], width: Int, height: Int, threshold: UInt8 = 128) {
        precondition(width >= 0 && height >= 0, "negative size")
        precondition(grayscale.count == width * height, "grayscale.count must equal width * height")
        self.width = width
        self.height = height
        var out: [Bool] = [Bool](repeating: false, count: width * height)
        for i in 0..<(width * height) {
            out[i] = grayscale[i] < threshold
        }
        self.pixels = out
    }

    /// `rgba` holds 4 bytes per pixel (R, G, B, A), row-major. Each pixel is composited onto
    /// WHITE using its alpha (a fully transparent pixel becomes white), then converted to
    /// luminance (0.299 R + 0.587 G + 0.114 B); black when luminance < `threshold`.
    /// Set `premultiplied` when the colour channels are already multiplied by alpha.
    public init(rgba: [UInt8], width: Int, height: Int, threshold: UInt8 = 128, premultiplied: Bool = false) {
        precondition(width >= 0 && height >= 0, "negative size")
        precondition(rgba.count == width * height * 4, "rgba.count must equal width * height * 4")
        self.width = width
        self.height = height
        var out: [Bool] = [Bool](repeating: false, count: width * height)
        let limit: Double = Double(threshold)
        for i in 0..<(width * height) {
            let base: Int = i * 4
            let alpha: Double = Double(rgba[base + 3]) / 255.0
            let r: Double = LabelBitmap.compositeOnWhite(Double(rgba[base]), alpha: alpha, premultiplied: premultiplied)
            let g: Double = LabelBitmap.compositeOnWhite(Double(rgba[base + 1]), alpha: alpha, premultiplied: premultiplied)
            let b: Double = LabelBitmap.compositeOnWhite(Double(rgba[base + 2]), alpha: alpha, premultiplied: premultiplied)
            let luminance: Double = 0.299 * r + 0.587 * g + 0.114 * b
            out[i] = luminance < limit
        }
        self.pixels = out
    }

    private static func compositeOnWhite(_ channel: Double, alpha: Double, premultiplied: Bool) -> Double {
        if premultiplied {
            return channel + 255.0 * (1.0 - alpha)
        }
        return channel * alpha + 255.0 * (1.0 - alpha)
    }

    /// Total number of black pixels.
    public var blackPixelCount: Int {
        var n: Int = 0
        for p in pixels where p { n += 1 }
        return n
    }

    /// Debug/test helper: one line per row, '#' = black, '.' = white, lines joined by "\n"
    /// (no trailing newline).
    public func asciiArt() -> String {
        var lines: [String] = []
        for y in 0..<height {
            var line: String = ""
            for x in 0..<width {
                line.append(pixels[y * width + x] ? "#" : ".")
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }
}
