import AppKit

enum MenuBarIconStyle: String, CaseIterable {
    case monochrome
    case color

    var title: String { self == .monochrome ? "黑白" : "彩色" }
}

struct MenuBarIcon: Equatable {
    let style: MenuBarIconStyle
    let needsCharge: Bool

    init(style: MenuBarIconStyle, status: PanelBatteryStatus?) {
        self.style = style
        if case .urgent = status {
            needsCharge = true
        } else {
            needsCharge = false
        }
    }

    @MainActor var image: NSImage? {
        switch (style, needsCharge) {
        case (.monochrome, false): Self.normal
        case (.monochrome, true): Self.warning
        case (.color, false): Self.green
        case (.color, true): Self.peach
        }
    }

    private static let size = NSSize(width: 18, height: 18)
    @MainActor private static let normal = template(named: "MenuBarIcon", fallback: "battery.75percent")
    @MainActor private static let warning = template(named: "MenuBarWarningIcon", fallback: "exclamationmark.triangle.fill")
    @MainActor private static let green = colored(tint: .adaptive(light: 0x16804F, dark: 0x68D5A0))
    @MainActor private static let peach = colored(tint: .adaptive(light: 0xD45C50, dark: 0xFF9382))

    @MainActor private static func template(named name: String, fallback: String) -> NSImage? {
        let asset = Bundle.main.url(forResource: name, withExtension: "png").flatMap(NSImage.init(contentsOf:))
        let image = asset ?? NSImage(systemSymbolName: fallback, accessibilityDescription: "BatteryHarbor")
        image?.size = size
        image?.isTemplate = true
        return image
    }

    @MainActor private static func colored(tint: NSColor) -> NSImage? {
        guard let normal else { return nil }
        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            normal.draw(in: rect)
            tint.setFill()
            rect.fill(using: .sourceIn)
            context.endTransparencyLayer()
            return true
        }
        // Resolve the color against the menu bar's drawing appearance on each redraw.
        image.cacheMode = .never
        return image
    }
}
