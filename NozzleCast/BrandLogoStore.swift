import CoreGraphics
import Foundation
import ImageIO
import NiimbotLabel
import Observation
import UIKit

/// Brand logos for spool labels, saved once per brand and reused on every label of that brand.
/// A logo is keyed by `BrandLogoKey`, so "Bambu Lab" and "BambuLab" share one. Logos are imported
/// by the user: NozzleCast ships none, because filament brands' logos are their trademarks.
///
/// Each logo is stored as a greyscale PNG on white, cropped to its ink, in
/// Application Support/BrandLogos/<key>.png, with `index.json` mapping keys to the brand name as
/// typed. Not a credential, so plain files are right here.
@Observable
final class BrandLogoStore {
    nonisolated enum ImportError: LocalizedError, Equatable {
        case unreadable
        case blank

        var errorDescription: String? {
            switch self {
            case .unreadable:
                return String(localized: "That image couldn't be read.", comment: "Brand logo import error: the picked file is not an image")
            case .blank:
                return String(localized: "That image has nothing dark enough to print. Pick a logo in black or a dark colour on a light background.", comment: "Brand logo import error: image is empty or too light")
            }
        }
    }

    /// Saved logos: key to the brand name they were saved for, for listing them.
    private(set) var brands: [String: String] = [:]

    /// The tallest a stored logo is kept, in pixels: 8 times the 24 px header row of a 12 mm label.
    nonisolated static let storedMaxHeight: Int = 192
    /// The widest a stored logo is kept, in pixels.
    nonisolated static let storedMaxWidth: Int = 768
    /// Pixels at or above this grey level count as background when cropping.
    nonisolated static let backgroundLevel: UInt8 = 235

    @ObservationIgnored private var cache: [String: CGImage] = [:]
    private let directory: URL

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BrandLogos", isDirectory: true)
        self.directory = base
        if let data = try? Data(contentsOf: base.appendingPathComponent("index.json")),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            brands = decoded
        }
    }

    func hasLogo(forBrand brand: String) -> Bool {
        guard let key = BrandLogoKey.make(brand) else { return false }
        return brands[key] != nil
    }

    /// The saved logo for `brand`, or nil.
    func image(forBrand brand: String) -> CGImage? {
        guard let key = BrandLogoKey.make(brand), brands[key] != nil else { return nil }
        if let cached = cache[key] { return cached }
        guard let source = CGImageSourceCreateWithURL(fileURL(key) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        cache[key] = image
        return image
    }

    /// Prepares `image` and saves it as `brand`'s logo, replacing any earlier one.
    func save(_ image: UIImage, forBrand brand: String) throws {
        guard let key = BrandLogoKey.make(brand) else { throw ImportError.unreadable }
        let prepared = try Self.prepare(image)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let png = UIImage(cgImage: prepared).pngData() else { throw ImportError.unreadable }
        try png.write(to: fileURL(key), options: .atomic)
        cache[key] = prepared
        brands[key] = brand.trimmingCharacters(in: .whitespacesAndNewlines)
        try writeIndex()
    }

    func remove(key: String) {
        try? FileManager.default.removeItem(at: fileURL(key))
        cache[key] = nil
        brands[key] = nil
        try? writeIndex()
    }

    func removeLogo(forBrand brand: String) {
        guard let key = BrandLogoKey.make(brand) else { return }
        remove(key: key)
    }

    // MARK: - Preparing an image

    /// Flattens `image` onto white in greyscale, applying its orientation, shrinks it to the stored
    /// size limits and crops it to its ink. Throws `.blank` when nothing in it is dark.
    nonisolated static func prepare(_ image: UIImage) throws -> CGImage {
        let size = image.size
        guard size.width >= 1, size.height >= 1 else { throw ImportError.unreadable }
        let scale = min(1, CGFloat(storedMaxHeight) / size.height, CGFloat(storedMaxWidth) / size.width)
        let width = max(1, Int((size.width * scale).rounded()))
        let height = max(1, Int((size.height * scale).rounded()))

        var pixels = [UInt8](repeating: 255, count: width * height)
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .high
            // UIKit drawing applies the image's orientation; flip to UIKit's top-left origin first.
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            image.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
            UIGraphicsPopContext()
            return true
        }
        guard drawn else { throw ImportError.unreadable }

        guard let box = inkBounds(pixels, width: width, height: height) else { throw ImportError.blank }
        var cropped = [UInt8](repeating: 255, count: box.width * box.height)
        for row in 0..<box.height {
            let source = (box.y + row) * width + box.x
            cropped.replaceSubrange(row * box.width..<(row + 1) * box.width, with: pixels[source..<source + box.width])
        }
        guard let provider = CGDataProvider(data: Data(cropped) as CFData),
              let result = CGImage(
                width: box.width,
                height: box.height,
                bitsPerComponent: 8,
                bitsPerPixel: 8,
                bytesPerRow: box.width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else { throw ImportError.unreadable }
        return result
    }

    /// The smallest box holding every pixel darker than `backgroundLevel`, or nil when there is none.
    nonisolated static func inkBounds(_ pixels: [UInt8], width: Int, height: Int) -> (x: Int, y: Int, width: Int, height: Int)? {
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            let rowStart = y * width
            for x in 0..<width where pixels[rowStart + x] < backgroundLevel {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= 0 else { return nil }
        return (minX, minY, maxX - minX + 1, maxY - minY + 1)
    }

    // MARK: - Files

    private func fileURL(_ key: String) -> URL {
        directory.appendingPathComponent(key + ".png")
    }

    private func writeIndex() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(brands)
        try data.write(to: directory.appendingPathComponent("index.json"), options: .atomic)
    }
}
