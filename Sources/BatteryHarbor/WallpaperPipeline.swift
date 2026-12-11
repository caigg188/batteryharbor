import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Downsampled wallpaper decoding.
///
/// Decoded image memory is width × height × 4 bytes regardless of file size, so a 24 MP
/// phone photo is ~96 MB once decoded — and the app used to keep exactly that alive for the
/// whole session while blurring it in real time. Everything here goes through ImageIO's
/// thumbnail path instead, which never materialises the full-resolution bitmap.
enum HarborImageIO {
    /// Longest-edge cap for the image behind the window. 2400 px covers a 1200 pt window on a
    /// 2× display and costs ~15.4 MB decoded at 3:2; 2560 px measured 17.5 MB, over budget.
    static let backgroundMaxPixelSize: CGFloat = 2400
    /// Longest-edge cap for gallery tiles and the 392 pt mini-window preview.
    static let thumbMaxPixelSize: CGFloat = 800

    /// Decodes `url` straight to a bitmap no larger than `maxPixelSize` on its long edge.
    /// `kCGImageSourceCreateThumbnailFromImageAlways` is required: without it ImageIO refuses
    /// to synthesise a thumbnail for a source that has no embedded one. The transform key
    /// applies the EXIF orientation, which a plain CGImage draw would ignore.
    static func downsample(url: URL, maxPixelSize: CGFloat) -> CGImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            // Decode here, on whatever thread this runs on, rather than later on the main thread.
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The file's pixel dimensions without decoding it, for the support report and diagnostics.
    static func pixelSize(url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double else { return nil }
        return CGSize(width: width, height: height)
    }
}

/// Mean wallpaper color and a small grid for text that sits directly on the image.
struct HarborImageSample {
    let luminance: Double
    let averageColor: NSColor
    let grid: HarborWallpaperGrid?
}

struct HarborWallpaperGrid: Sendable {
    static let side = 32
    let aspectRatio: CGFloat
    let pixels: [UInt32]

    func luminances(behind text: CGRect, in canvas: CGSize, blur: Double, dim: Double) -> [Double] {
        let width = canvas.width + 2 * blur
        let height = canvas.height + 2 * blur
        let imageWidth = max(width, height * aspectRatio)
        let imageHeight = max(height, width / aspectRatio)
        // Match the background's centered, aspect-fill crop and blur overscan.
        let image = CGRect(x: (canvas.width - imageWidth) / 2, y: (canvas.height - imageHeight) / 2,
                           width: imageWidth, height: imageHeight)
        let area = text.insetBy(dx: -blur, dy: -blur).intersection(CGRect(origin: .zero, size: canvas))
        guard !area.isEmpty else { return [] }

        let side = Self.side
        func index(_ offset: CGFloat, in extent: CGFloat) -> Int {
            min(side - 1, max(0, Int(offset / extent * CGFloat(side))))
        }
        let columns = index(area.minX - image.minX, in: image.width)...index(area.maxX - image.minX, in: image.width)
        let rows = index(area.minY - image.minY, in: image.height)...index(area.maxY - image.minY, in: image.height)
        return rows.flatMap { row in
            columns.map { column in
                let pixel = pixels[row * side + column]
                return ThemePalette.luminance(ThemePalette.mix(pixel, with: 0, amount: dim))
            }
        }
    }
}

struct HarborWallpaperInk: Equatable, Sendable {
    let primary: UInt32
    let secondary: UInt32
    var usesLightInk: Bool { primary == 0xFFFFFF }

    init(luminances: [Double], minimumContrast: Double) {
        let darkest = luminances.min() ?? 0
        let brightest = luminances.max() ?? darkest
        let blackContrast = (darkest + 0.05) / 0.05
        let whiteContrast = 1.05 / (brightest + 0.05)
        let useWhite: Bool
        if max(blackContrast, whiteContrast) >= minimumContrast {
            useWhite = whiteContrast > blackContrast
        } else {
            // Mixed highlights and shadows can span both tones under one label.
            let average = luminances.reduce(0, +) / Double(max(1, luminances.count))
            useWhite = 1.05 / (average + 0.05) > (average + 0.05) / 0.05
        }
        primary = useWhite ? 0xFFFFFF : 0x000000
        let gray: UInt32 = useWhite ? 0xD9DDE5 : 0x33363E
        let grayLuminance = ThemePalette.luminance(gray)
        let grayContrast = useWhite ? (grayLuminance + 0.05) / (brightest + 0.05)
                                    : (darkest + 0.05) / (grayLuminance + 0.05)
        secondary = grayContrast >= minimumContrast ? gray : primary
    }
}

/// Encoded brightness and average color from a small grid.
enum HarborLuminance {
    static func sample(_ image: CGImage) -> HarborImageSample {
        let side = HarborWallpaperGrid.side
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        let sample: HarborImageSample? = pixels.withUnsafeMutableBytes { buffer -> HarborImageSample? in
            guard let base = buffer.baseAddress,
                  let context = CGContext(data: base, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: space, bitmapInfo: info) else { return nil }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            let bytes = buffer.bindMemory(to: UInt8.self)
            var total = 0.0
            var red = 0.0
            var green = 0.0
            var blue = 0.0
            for index in 0..<(side * side) {
                let offset = index * 4
                let r = Double(bytes[offset]) / 255
                let g = Double(bytes[offset + 1]) / 255
                let b = Double(bytes[offset + 2]) / 255
                total += 0.2126 * r + 0.7152 * g + 0.0722 * b
                red += r
                green += g
                blue += b
            }
            let count = Double(side * side)
            let mean = (red: red / count, green: green / count, blue: blue / count)
            // The renderer fills transparent pixels with the same average color.
            let colors = (0..<(side * side)).map { index -> UInt32 in
                let offset = index * 4
                let uncovered = Double(255 - bytes[offset + 3])
                let r = UInt32(min(255, (Double(bytes[offset]) + uncovered * mean.red).rounded()))
                let g = UInt32(min(255, (Double(bytes[offset + 1]) + uncovered * mean.green).rounded()))
                let b = UInt32(min(255, (Double(bytes[offset + 2]) + uncovered * mean.blue).rounded()))
                return r << 16 | g << 8 | b
            }
            return HarborImageSample(luminance: total / count,
                                     averageColor: NSColor(srgbRed: mean.red, green: mean.green, blue: mean.blue, alpha: 1),
                                     grid: HarborWallpaperGrid(aspectRatio: CGFloat(image.width) / CGFloat(image.height),
                                                               pixels: colors))
        }
        return sample ?? HarborImageSample(luminance: 0.5, averageColor: .black, grid: nil)
    }
}

/// One decoded wallpaper at the two sizes the UI actually draws. `CGImage` is immutable and
/// thread-safe once created, so passing it across the decode boundary is safe; the type is
/// marked accordingly rather than making the store `@unchecked Sendable`.
///
/// `proxyImage`/`thumbImage` are cached, not rebuilt. SwiftUI compares `Image` by the
/// `NSImage` instance it wraps; returning a fresh wrapper on every read made the window
/// reload the wallpaper on any body pass (a section switch re-evaluates the whole window),
/// which showed up as a one-frame white flash over the photo.
final class WallpaperImage: @unchecked Sendable {
    /// Behind the window: ≤2400 px long edge.
    let proxy: CGImage
    /// Gallery tile and mini-window preview: ≤800 px long edge.
    let thumb: CGImage
    let sample: HarborImageSample
    var luminance: Double { sample.luminance }

    /// Built once on first use, on the main thread that draws it.
    private(set) lazy var proxyImage = NSImage(cgImage: proxy,
                                               size: NSSize(width: proxy.width, height: proxy.height))
    private(set) lazy var thumbImage = NSImage(cgImage: thumb,
                                               size: NSSize(width: thumb.width, height: thumb.height))

    init(proxy: CGImage, thumb: CGImage, sample: HarborImageSample) {
        self.proxy = proxy
        self.thumb = thumb
        self.sample = sample
    }

    /// Decoded bytes this instance keeps alive.
    var decodedBytes: Int { proxy.bytesPerRow * proxy.height + thumb.bytesPerRow * thumb.height }
}

enum WallpaperPipeline {
    /// Decodes off the main thread. Both sizes and the luminance come from one pass, so the
    /// file is read once per selection instead of once per size.
    static func prepare(url: URL) async -> WallpaperImage? {
        await Task.detached(priority: .userInitiated) {
            prepareImmediately(url: url)
        }.value
    }

    /// Synchronous variant for launch, where the store must publish a usable backdrop before
    /// the first frame. Same downsampling, so it still never decodes the full image.
    static func prepareImmediately(url: URL) -> WallpaperImage? {
        guard let proxy = HarborImageIO.downsample(url: url, maxPixelSize: HarborImageIO.backgroundMaxPixelSize),
              let thumb = HarborImageIO.downsample(url: url, maxPixelSize: HarborImageIO.thumbMaxPixelSize)
        else { return nil }
        return WallpaperImage(proxy: proxy, thumb: thumb, sample: HarborLuminance.sample(thumb))
    }
}
