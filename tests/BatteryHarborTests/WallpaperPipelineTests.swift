import AppKit
import XCTest
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
@testable import BatteryHarbor

/// Wallpaper decoding must never keep a full-resolution bitmap alive. A 24 MP photo is
/// ~96 MB decoded (width × height × 4) regardless of a 3 MB file size, and the app used to
/// hold exactly that for the whole session.
final class WallpaperPipelineTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wallpaper-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) }
    }

    /// Writes a synthetic image of the given pixel size without checking a fixture into the repo.
    private func writeImage(width: Int, height: Int, orientation: Int? = nil) throws -> URL {
        let url = temporaryDirectory.appendingPathComponent("photo-\(width)x\(height)-\(UUID().uuidString).heic")
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw XCTSkip("cannot synthesise a HEIC in this environment")
        }
        // A gradient, so luminance sampling has something non-uniform to measure.
        for y in stride(from: 0, to: height, by: max(1, height / 8)) {
            context.setFillColor(red: Double(y) / Double(height), green: 0.5, blue: 0.25, alpha: 1)
            context.fill(CGRect(x: 0, y: y, width: width, height: max(1, height / 8)))
        }
        guard let image = context.makeImage() else { throw XCTSkip("no image from context") }
        var properties: [CFString: Any] = [:]
        if let orientation { properties[kCGImagePropertyOrientation] = orientation }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw XCTSkip("HEIC encode failed") }
        return url
    }

    func testDownsampleCapsTheLongEdge() throws {
        let url = try writeImage(width: 6000, height: 4000)
        guard let proxy = HarborImageIO.downsample(url: url, maxPixelSize: HarborImageIO.backgroundMaxPixelSize) else {
            return XCTFail("the downsample failed for a valid file")
        }
        XCTAssertLessThanOrEqual(max(proxy.width, proxy.height), Int(HarborImageIO.backgroundMaxPixelSize))
        // The point of the exercise: a few MB instead of ~96 MB of decoded pixels.
        XCTAssertLessThanOrEqual(proxy.bytesPerRow * proxy.height, 16 * 1024 * 1024,
                                 "the background proxy must fit the 16 MB budget")
    }

    func testPrepareProducesBothSizesAndLuminanceFromOneRead() throws {
        let url = try writeImage(width: 4000, height: 3000)
        let prepared = WallpaperPipeline.prepareImmediately(url: url)
        let image = try XCTUnwrap(prepared)
        XCTAssertLessThanOrEqual(max(image.thumb.width, image.thumb.height), Int(HarborImageIO.thumbMaxPixelSize))
        XCTAssertLessThanOrEqual(max(image.proxy.width, image.proxy.height), Int(HarborImageIO.backgroundMaxPixelSize))
        XCTAssertGreaterThan(image.luminance, 0)
        XCTAssertLessThanOrEqual(image.luminance, 1)
        XCTAssertGreaterThan(image.decodedBytes, 0)
        // Both bitmaps together must stay well under the memory of one full decode.
        XCTAssertLessThanOrEqual(image.decodedBytes, 20 * 1024 * 1024)
    }

    /// EXIF orientation must be applied, or a portrait phone photo renders sideways.
    func testDownsampleAppliesEXIFOrientation() throws {
        // Orientation 6 means "rotate 90°": a 1200×600 file must decode as 600×1200.
        let url = try writeImage(width: 1200, height: 600, orientation: 6)
        guard let image = HarborImageIO.downsample(url: url, maxPixelSize: 4096) else {
            throw XCTSkip("this environment cannot decode the synthetic file")
        }
        XCTAssertLessThan(image.width, image.height,
                          "orientation 6 must swap the axes; got \(image.width)×\(image.height)")
    }

    func testPixelSizeReadsMetadataWithoutDecoding() throws {
        let url = try writeImage(width: 3200, height: 1800)
        let size = try XCTUnwrap(HarborImageIO.pixelSize(url: url))
        XCTAssertEqual(Int(size.width), 3200)
        XCTAssertEqual(Int(size.height), 1800)
    }

    func testMissingAndCorruptFilesFailInsteadOfCrashing() {
        let missing = temporaryDirectory.appendingPathComponent("nope.heic")
        XCTAssertNil(HarborImageIO.downsample(url: missing, maxPixelSize: 2560))
        XCTAssertNil(WallpaperPipeline.prepareImmediately(url: missing))

        let corrupt = temporaryDirectory.appendingPathComponent("corrupt.heic")
        try? Data("not an image".utf8).write(to: corrupt)
        XCTAssertNil(HarborImageIO.downsample(url: corrupt, maxPixelSize: 2560))
    }

    /// The luminance grid is what picks the ink, so it must agree between a thumbnail and the
    /// larger proxy — otherwise the backdrop tone would flip depending on which size ran first.
    func testLuminanceAgreesAcrossSizes() throws {
        let url = try writeImage(width: 2400, height: 1600)
        let prepared = try XCTUnwrap(WallpaperPipeline.prepareImmediately(url: url))
        let fromProxy = HarborLuminance.sample(prepared.proxy)
        XCTAssertEqual(prepared.luminance, fromProxy.luminance, accuracy: 0.05)
    }

    /// SwiftUI compares `Image` by the `NSImage` instance it wraps. Rebuilding the wrapper
    /// on every read made the window reload the wallpaper on any body pass, which is the
    /// white flash this cache exists to prevent.
    func testNSImageWrappersAreCached() throws {
        let url = try writeImage(width: 1200, height: 800)
        let prepared = try XCTUnwrap(WallpaperPipeline.prepareImmediately(url: url))
        XCTAssertTrue(prepared.proxyImage === prepared.proxyImage)
        XCTAssertTrue(prepared.thumbImage === prepared.thumbImage)
        XCTAssertFalse(prepared.proxyImage === prepared.thumbImage)
    }

    @MainActor
    func testAutomaticWindowAppearanceUsesWallpaperAndHonorsPinnedModes() {
        let automatic = AppearanceStore(persist: false)
        XCTAssertNil(automatic.mainWindowColorScheme)
        automatic.setWash(.dune)
        automatic.setBackgroundDim(0)
        XCTAssertEqual(automatic.mainWindowColorScheme, .light)
        automatic.setBackgroundDim(0.7)
        XCTAssertEqual(automatic.mainWindowColorScheme, .dark)
        automatic.setWash(.deepSea)
        automatic.setBackgroundDim(0)
        XCTAssertEqual(automatic.mainWindowColorScheme, .dark)
        automatic.clearAnyBackground()
        XCTAssertNil(automatic.mainWindowColorScheme)

        let pinnedLight = AppearanceStore(persist: false, mode: .light, wash: .deepSea)
        let pinnedDark = AppearanceStore(persist: false, mode: .dark, wash: .dune)
        XCTAssertEqual(pinnedLight.mainWindowColorScheme, .light)
        XCTAssertEqual(pinnedDark.mainWindowColorScheme, .dark)
    }

    func testHeadingInkFollowsTheVisibleCropAndUserDimming() {
        let side = HarborWallpaperGrid.side
        let pixels = (0..<(side * side)).map { index -> UInt32 in
            switch index % side {
            case 0..<(side / 4): return 0xFFFFFF
            case (side / 4)..<(side / 2): return 0xB0B0B0
            default: return 0x152538
            }
        }
        let grid = HarborWallpaperGrid(aspectRatio: 2, pixels: pixels)
        let canvas = CGSize(width: 400, height: 400)
        let left = CGRect(x: 20, y: 18, width: 80, height: 35)
        let right = left.offsetBy(dx: 220, dy: 0)
        let clearLeft = grid.luminances(behind: left, in: canvas, blur: 0, dim: 0)
        XCTAssertEqual(clearLeft.first, ThemePalette.luminance(0xB0B0B0))
        XCTAssertEqual(HarborWallpaperInk(luminances: clearLeft, minimumContrast: 4.5).primary, 0x000000)

        let clearRight = grid.luminances(behind: right, in: canvas, blur: 0, dim: 0)
        XCTAssertEqual(HarborWallpaperInk(luminances: clearRight, minimumContrast: 4.5).primary, 0xFFFFFF)
        let dimmedLeft = grid.luminances(behind: left, in: canvas, blur: 0, dim: 0.65)
        XCTAssertEqual(HarborWallpaperInk(luminances: dimmedLeft, minimumContrast: 4.5).primary, 0xFFFFFF)
    }

    func testHeadingUsesMutedInkOnlyWhenItHasContrast() {
        let dark = HarborWallpaperInk(luminances: [0.02, 0.04], minimumContrast: 4.5)
        XCTAssertEqual(dark.primary, 0xFFFFFF)
        XCTAssertEqual(dark.secondary, 0xD9DDE5)
        let light = HarborWallpaperInk(luminances: [0.70, 0.85], minimumContrast: 4.5)
        XCTAssertEqual(light.primary, 0x000000)
        XCTAssertEqual(light.secondary, 0x33363E)
        let midtone = HarborWallpaperInk(luminances: [0.14, 0.15], minimumContrast: 4.5)
        XCTAssertEqual(midtone.secondary, midtone.primary)
    }

    @MainActor
    func testWallpaperAppliesOnlyTheSelectedDimmingInEitherAppearance() throws {
        let light = try renderWallpaper(scheme: .light, blur: 0, dim: 0)
        let dark = try renderWallpaper(scheme: .dark, blur: 0, dim: 0)
        let dimmedLight = try renderWallpaper(scheme: .light, blur: 0, dim: 0.5)
        let dimmedDark = try renderWallpaper(scheme: .dark, blur: 0, dim: 0.5)

        XCTAssertEqual(try brightness(at: 10, in: light), 0, accuracy: 0.02)
        XCTAssertEqual(try brightness(at: 48, in: dark), 1, accuracy: 0.02)
        for point in [10, 48] {
            XCTAssertEqual(try brightness(at: point, in: light), try brightness(at: point, in: dark),
                           accuracy: 0.02)
            XCTAssertEqual(try brightness(at: point, in: dimmedLight), try brightness(at: point, in: dimmedDark),
                           accuracy: 0.02)
        }
        XCTAssertLessThan(try brightness(at: 48, in: dimmedLight), 0.8)
        XCTAssertGreaterThan(try brightness(at: 48, in: dimmedLight), 0.4)
    }

    @MainActor
    func testWallpaperBlurSoftensAnEdgeAndZeroKeepsItSharp() throws {
        let clear = try renderWallpaper(scheme: .light, blur: 0, dim: 0)
        let blurred = try renderWallpaper(scheme: .light, blur: 12, dim: 0)
        XCTAssertEqual(try brightness(at: 28, in: clear), 0, accuracy: 0.02)
        XCTAssertGreaterThan(try brightness(at: 28, in: blurred), 0.12)
    }

    @MainActor
    func testWallpaperSurfacesProtectMutedTextOverOppositeTones() throws {
        for (scheme, background, text) in [(ColorScheme.light, Color.black, HarborColor.lightTertiary),
                                           (.dark, .white, HarborColor.darkTertiary)] {
            let renderer = ImageRenderer(content: Rectangle().fill(HarborWallpaperSurface())
                .background(background)
                .frame(width: 64, height: 48)
                .environment(\.colorScheme, scheme))
            let fill = HarborLuminance.sample(try XCTUnwrap(renderer.cgImage)).averageColor
            let red = UInt32((fill.redComponent * 255).rounded())
            let green = UInt32((fill.greenComponent * 255).rounded())
            let blue = UInt32((fill.blueComponent * 255).rounded())
            let fillHex = red << 16 | green << 8 | blue
            XCTAssertGreaterThanOrEqual(ThemePalette.contrast(text, fillHex), 4.5)
        }
    }

    @MainActor
    private func renderWallpaper(scheme: ColorScheme, blur: Double, dim: Double) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 32, y: 0, width: 32, height: 48))
        let source = try XCTUnwrap(context.makeImage())
        let image = NSImage(cgImage: source, size: NSSize(width: 64, height: 48))
        let renderer = ImageRenderer(content: HarborWallpaperBackdrop(image: image, wash: nil,
                                                                       sample: HarborLuminance.sample(source),
                                                                       blur: blur, dim: dim)
            .frame(width: 64, height: 48)
            .environment(\.colorScheme, scheme))
        return try XCTUnwrap(renderer.cgImage)
    }

    private func brightness(at x: Int, in image: CGImage) throws -> Double {
        let area = try XCTUnwrap(image.cropping(to: CGRect(x: CGFloat(x), y: 20, width: 2, height: 8)))
        return HarborLuminance.sample(area).luminance
    }
}
