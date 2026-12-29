import AppKit
import SwiftUI

// MARK: - Color helpers

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }

    static func adaptive(light: UInt32, dark: UInt32, opacity: Double = 1) -> Color {
        Color(nsColor: .adaptive(light: light, dark: dark, alpha: opacity))
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }

    static func adaptive(light: UInt32, dark: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light, alpha: alpha)
        }
    }
}

/// Foregrounds shared by the glass panel and the compact device readouts.
enum HarborPanelInk {
    static let title = Color.adaptive(light: 0x121B23, dark: 0xF7F9FB)
    static let text = Color.adaptive(light: 0x354352, dark: 0xD8E1E8)
    static let muted = Color.adaptive(light: 0x475463, dark: 0xC1CFD8)
    static let partLabel = Color.adaptive(light: 0x52606E, dark: 0xB5C3CD)
    static let green = Color.adaptive(light: 0x075F3D, dark: 0x76E9AD)
    static let amber = Color.adaptive(light: 0x794300, dark: 0xFFCF87)
    static let track = Color.dynamic(light: NSColor(hex: 0x405457, alpha: 0.17),
                                     dark: NSColor(hex: 0xA3BCC1, alpha: 0.26))
}

extension Color {
    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
}
