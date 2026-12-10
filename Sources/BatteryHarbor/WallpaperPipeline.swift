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

/// Cached sRGB measurements. The mean resolves the automatic appearance, while the
/// individual samples keep bright or dark areas from disappearing into the text.
struct HarborImageSample {
    let luminance: Double
    let averageColor: NSColor
    let colors: [UInt32]

    static let fallback = Self(luminance: 0.5, averageColor: .black, colors: [0x000000, 0xFFFFFF])

    func veilOpacity(dim: Double, dark: Bool, increasedContrast: Bool) -> Double {
        let ink = ThemePalette.luminance(dark ? HarborColor.darkTertiary : HarborColor.lightTertiary)
        let target = increasedContrast ? 7.0 : 4.9
        let limit = dark ? (ink + 0.05) / target - 0.05 : (ink + 0.05) * target - 0.05
        let veil: UInt32 = dark ? 0x000000 : 0xFFFFFF
        let dimmed = colors.map { ThemePalette.mix($0, with: 0x000000, amount: dim) }

        func hasContrast(_ opacity: Double) -> Bool {
            dimmed.allSatisfy { color in
                let luminance = ThemePalette.luminance(ThemePalette.mix(color, with: veil, amount: opacity))
                return dark ? luminance <= limit : luminance >= limit
            }
        }

        guard !hasContrast(0) else { return 0 }
        var low = 0.0
        var high = 1.0
        for _ in 0..<8 {
            let opacity = (low + high) / 2
            if hasContrast(opacity) { high = opacity } else { low = opacity }
        }
        // Leave room for detail averaged out by sampling and for display rounding.
        return min(1, high + 0.025)
    }
}

/// Encoded brightness and color samples on a small grid from the downsampled image.
enum HarborLuminance {
    static func sample(_ image: CGImage) -> HarborImageSample {
        let side = 16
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
            var colors: [UInt32] = []
            colors.reserveCapacity(side * side)
            for index in 0..<(side * side) {
                let offset = index * 4
                colors.append(UInt32(bytes[offset]) << 16 | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]))
                let r = Double(bytes[offset]) / 255
                let g = Double(bytes[offset + 1]) / 255
                let b = Double(bytes[offset + 2]) / 255
                total += 0.2126 * r + 0.7152 * g + 0.0722 * b
                red += r
                green += g
                blue += b
            }
            let count = Double(side * side)
            return HarborImageSample(luminance: total / count,
                                     averageColor: NSColor(srgbRed: red / count,
                                                           green: green / count,
                                                           blue: blue / count,
                                                           alpha: 1),
                                     colors: colors)
        }
        return sample ?? .fallback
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
