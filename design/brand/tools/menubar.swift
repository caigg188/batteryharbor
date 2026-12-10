import AppKit

// Renders the BatteryHarbor menu bar templates and an optical-size proof sheet.
// Usage: swift menubar.swift <output-dir>

let outputDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
try? FileManager.default.createDirectory(atPath: outputDir, withIntermediateDirectories: true)

func pixelCanvas(_ pixels: Int, _ body: () -> Void) -> NSImage {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .calibratedRGB,
                               bytesPerRow: pixels * 4, bitsPerPixel: 32)!
    rep.size = NSSize(width: pixels, height: pixels)
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    context.shouldAntialias = true
    body()
    NSGraphicsContext.restoreGraphicsState()
    let image = NSImage(size: NSSize(width: pixels, height: pixels))
    image.addRepresentation(rep)
    return image
}

func save(_ image: NSImage, _ name: String) {
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        fputs("cannot encode \(name)\n", stderr)
        exit(1)
    }
    try? png.write(to: URL(fileURLWithPath: outputDir + "/" + name))
}

// MARK: - mark

/// Geometry lives in an 18 × 18 pt optical box; `rect.width / 18` is the scale.
enum Mark {
    case plain
    case warning
    case boat
}

func drawMark(_ mark: Mark, in rect: NSRect, color: NSColor) {
    // Enlarge the ink in place so the status item keeps its existing 18 pt canvas.
    let scale = rect.width / 18 * (20.0 / 18)
    let inset = (rect.width - 18 * scale) / 2
    func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
        NSPoint(x: rect.minX + inset + x * scale, y: rect.minY + inset + y * scale)
    }
    func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
        NSRect(origin: p(x, y), size: NSSize(width: w * scale, height: h * scale))
    }

    color.setStroke()
    color.setFill()

    // Battery outline and terminal. The ink spans 1.4…16.6 pt horizontally.
    let body = NSBezierPath(roundedRect: r(2.1, 5.6, 12.2, 6.8),
                            xRadius: 1.5 * scale, yRadius: 1.5 * scale)
    body.lineWidth = 1.4 * scale
    body.stroke()
    NSBezierPath(roundedRect: r(14.9, 7.2, 1.7, 3.0),
                 xRadius: 0.55 * scale, yRadius: 0.55 * scale).fill()

    if mark == .warning {
        // The exclamation mark is cut out so the artwork tints as one template.
        let triangle = NSBezierPath()
        triangle.move(to: p(7.76, 11.08))
        triangle.curve(to: p(8.64, 11.08), controlPoint1: p(8.05, 11.42), controlPoint2: p(8.35, 11.42))
        triangle.line(to: p(11.375, 7.18))
        triangle.curve(to: p(11.025, 6.56), controlPoint1: p(11.55, 6.77), controlPoint2: p(11.44, 6.56))
        triangle.line(to: p(5.375, 6.56))
        triangle.curve(to: p(5.025, 7.18), controlPoint1: p(4.96, 6.56), controlPoint2: p(4.85, 6.77))
        triangle.close()
        triangle.appendRoundedRect(r(7.765, 8.71, 0.87, 1.32), xRadius: 0.435 * scale, yRadius: 0.435 * scale)
        triangle.appendOval(in: r(7.765, 7.37, 0.87, 0.87))
        triangle.windingRule = .evenOdd
        triangle.fill()
        return
    }

    // The sea and boat are clipped to the cavity so they never touch the outline.
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: r(2.7, 6.2, 11.0, 5.6),
                 xRadius: 0.9 * scale, yRadius: 0.9 * scale).addClip()

    let sea = NSBezierPath()
    sea.move(to: p(2.4, 8.15))
    sea.curve(to: p(8.2, 7.9), controlPoint1: p(4.4, 8.55), controlPoint2: p(6.4, 7.85))
    sea.curve(to: p(14.0, 8.15), controlPoint1: p(10.2, 7.95), controlPoint2: p(12.0, 8.55))
    sea.line(to: p(14.0, 6.0))
    sea.line(to: p(2.4, 6.0))
    sea.close()
    sea.fill()

    if mark == .boat {
        let hull = NSBezierPath()
        hull.move(to: p(6.1, 8.6))
        hull.line(to: p(9.9, 8.6))
        hull.curve(to: p(6.1, 8.6), controlPoint1: p(9.1, 8.15), controlPoint2: p(6.9, 8.15))
        hull.close()
        hull.fill()

        let main = NSBezierPath()
        main.move(to: p(8.2, 8.8))
        main.line(to: p(8.2, 11.0))
        main.line(to: p(9.7, 8.8))
        main.close()
        main.fill()

        let jib = NSBezierPath()
        jib.move(to: p(8.0, 8.8))
        jib.line(to: p(8.0, 10.7))
        jib.line(to: p(7.0, 8.8))
        jib.close()
        jib.fill()
    }

    NSGraphicsContext.restoreGraphicsState()
}

let variants: [(String, Mark)] = [
    ("plain", .plain),
    ("warning", .warning),
    ("boat", .boat),
]

for (name, mark) in variants {
    save(pixelCanvas(72) {
        drawMark(mark, in: NSRect(x: 0, y: 0, width: 72, height: 72),
                 color: NSColor(calibratedWhite: 0, alpha: 1))
    }, "menu-\(name)-72.png")
    save(pixelCanvas(36) {
        drawMark(mark, in: NSRect(x: 0, y: 0, width: 36, height: 36),
                 color: NSColor(calibratedWhite: 0, alpha: 1))
    }, "menu-\(name)-36.png")
}

/// A point-space canvas rendered at 2× pixels (the sheet's coordinates stay in points).
func pointCanvas(_ points: CGFloat, _ body: () -> Void) -> NSImage {
    let pixels = Int(points * 2)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .calibratedRGB,
                               bytesPerRow: pixels * 4, bitsPerPixel: 32)!
    rep.size = NSSize(width: points, height: points)
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    body()
    NSGraphicsContext.restoreGraphicsState()
    let image = NSImage(size: NSSize(width: points, height: points))
    image.addRepresentation(rep)
    return image
}

// MARK: - proof sheet

let barLight = NSColor(calibratedRed: 0.925, green: 0.925, blue: 0.935, alpha: 1)
let barDark = NSColor(calibratedRed: 0.102, green: 0.102, blue: 0.110, alpha: 1)
let ink = NSColor(calibratedWhite: 0.08, alpha: 1)
let secondary = NSColor(calibratedWhite: 0.42, alpha: 1)
let white = NSColor.white

func text(_ s: String, _ p: NSPoint, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: color,
    ]
    (s as NSString).draw(at: p, withAttributes: attrs)
}

let proof = pointCanvas(900) {
    NSColor(calibratedRed: 0.965, green: 0.965, blue: 0.975, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: 900, height: 900).fill()

    text("Menu bar template · battery + sea", NSPoint(x: 36, y: 848), 22, .semibold, ink)
    text("18 pt optical box; shown at 2× (true menu bar) and 4×.",
         NSPoint(x: 36, y: 824), 12, .regular, secondary)

    for (row, item) in variants.enumerated() {
        let top = 740 - CGFloat(row) * 170
        text(item.0, NSPoint(x: 36, y: top - 12), 13, .medium, ink)

        barLight.setFill()
        NSBezierPath(roundedRect: NSRect(x: 36, y: top - 66, width: 310, height: 48),
                     xRadius: 8, yRadius: 8).fill()
        drawMark(item.1, in: NSRect(x: 54, y: top - 60, width: 36, height: 36), color: ink)

        barDark.setFill()
        NSBezierPath(roundedRect: NSRect(x: 380, y: top - 66, width: 310, height: 48),
                     xRadius: 8, yRadius: 8).fill()
        drawMark(item.1, in: NSRect(x: 398, y: top - 60, width: 36, height: 36), color: white)

        drawMark(item.1, in: NSRect(x: 740, y: top - 72, width: 72, height: 72), color: ink)
    }

    // Current asset for comparison.
    if let old = NSImage(contentsOfFile: "Assets/MenuBarIcon.png") {
        text("current asset", NSPoint(x: 36, y: 230), 13, .medium, ink)
        barLight.setFill()
        NSBezierPath(roundedRect: NSRect(x: 36, y: 164, width: 310, height: 48),
                     xRadius: 8, yRadius: 8).fill()
        old.size = NSSize(width: 36, height: 36)
        old.draw(in: NSRect(x: 54, y: 170, width: 36, height: 36))
    }
}

// The proof canvas is authored in points but rendered at 2x pixels; convert exactly.
let proofRep = NSBitmapImageRep(data: proof.tiffRepresentation!)!
try! proofRep.representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: outputDir + "/menu-proof.png"))
print("wrote \(outputDir)")
