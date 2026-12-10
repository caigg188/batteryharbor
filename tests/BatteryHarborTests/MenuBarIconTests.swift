import AppKit
import XCTest
@testable import BatteryHarbor

final class MenuBarIconTests: XCTestCase {
    @MainActor func testBlackAndWhiteUsesWarningTemplateOnlyForUrgentStatus() async throws {
        let normal = try XCTUnwrap(MenuBarIcon(style: .monochrome, status: nil).image)
        let attention = try XCTUnwrap(MenuBarIcon(style: .monochrome, status: .attention(1)).image)
        let warning = try XCTUnwrap(MenuBarIcon(style: .monochrome, status: .urgent(1)).image)

        XCTAssertTrue(normal === attention)
        XCTAssertFalse(normal === warning)
        XCTAssertTrue(normal.isTemplate)
        XCTAssertTrue(warning.isTemplate)
        XCTAssertEqual(normal.size, NSSize(width: 18, height: 18))
        XCTAssertEqual(warning.size, normal.size)
    }

    @MainActor func testColorResolvesForTheDrawingAppearanceAndChargeState() async throws {
        let green = try XCTUnwrap(MenuBarIcon(style: .color, status: .healthy).image)
        let peach = try XCTUnwrap(MenuBarIcon(style: .color, status: .urgent(1)).image)
        XCTAssertFalse(green.isTemplate)
        XCTAssertFalse(peach.isTemplate)

        let colors: [(NSImage, NSAppearance.Name, UInt32)] = [
            (green, .aqua, 0x16804F), (green, .darkAqua, 0x68D5A0),
            (peach, .aqua, 0xD45C50), (peach, .darkAqua, 0xFF9382)
        ]
        for (image, name, hex) in colors {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            XCTAssertTrue(try containsColor(in: image, appearance: appearance, color: NSColor(hex: hex)),
                          "Expected #\(String(hex, radix: 16)) in \(name.rawValue)")
        }
    }

    @MainActor private func containsColor(in image: NSImage, appearance: NSAppearance, color: NSColor) throws -> Bool {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 36, pixelsHigh: 36,
                                                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                    isPlanar: false, colorSpaceName: .deviceRGB,
                                                    bytesPerRow: 0, bitsPerPixel: 0))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        appearance.performAsCurrentDrawingAppearance {
            image.draw(in: NSRect(x: 0, y: 0, width: 36, height: 36))
        }
        NSGraphicsContext.restoreGraphicsState()

        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), pixel.alphaComponent > 0.98 else {
                    continue
                }
                if abs(pixel.redComponent - color.redComponent) < 0.025,
                   abs(pixel.greenComponent - color.greenComponent) < 0.025,
                   abs(pixel.blueComponent - color.blueComponent) < 0.025 { return true }
            }
        }
        return false
    }
}
