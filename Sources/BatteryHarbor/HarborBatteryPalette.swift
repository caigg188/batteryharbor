import SwiftUI

/// The same five charge bands are used on glass, cards and settings previews.
/// Small numerals use a darker ink than their solid bars in light appearances.
struct HarborBatteryPalette {
    private struct Swatch {
        let ink: Color
        let fill: Color

        init(_ ink: UInt32, fill: UInt32? = nil) {
            self.ink = Color(hex: ink)
            self.fill = Color(hex: fill ?? ink)
        }
    }

    private let bands: [Swatch]
    private(set) var emptyTrack: Color? = nil

    // Ordered by the lower bound of each band: 0, 20, 40, 60 and 80 percent.
    private static let light = Self(bands: [
        Swatch(0xB52237, fill: 0xDD414D), Swatch(0xA63E08, fill: 0xD75B20),
        Swatch(0x6E6100, fill: 0xAC9600), Swatch(0x08701D, fill: 0x0B9C35),
        Swatch(0x006F3C, fill: 0x00974A)
    ])
    private static let dark = Self(bands: [
        Swatch(0xFFA4A8), Swatch(0xFFB17B), Swatch(0xF5DE42), Swatch(0x2BE651), Swatch(0x10DF6A)
    ])
    private static let increasedLight = Self(bands: [
        Swatch(0x84142A, fill: 0xBC2B3E), Swatch(0x7A2800, fill: 0xBA4718),
        Swatch(0x4E4400, fill: 0x8B7900), Swatch(0x005016, fill: 0x087E2B),
        Swatch(0x004C28, fill: 0x007B40)
    ], emptyTrack: Color(hex: 0xA9ADB1))
    private static let increasedDark = Self(bands: [
        Swatch(0xFFE2E4), Swatch(0xFFE4D0), Swatch(0xFFF080), Swatch(0x9BFFA9), Swatch(0x8AFFBD)
    ])

    static func resolved(for scheme: ColorScheme, contrast: ColorSchemeContrast) -> Self {
        if contrast == .increased { return scheme == .dark ? increasedDark : increasedLight }
        return scheme == .dark ? dark : light
    }

    private subscript(_ percent: Int) -> Swatch {
        bands[min(max(0, percent) / 20, bands.count - 1)]
    }

    func ink(for percent: Int?, fallback: Color = HarborPanelInk.muted) -> Color {
        percent.map { self[$0].ink } ?? fallback
    }

    func fill(for percent: Int?, fallback: Color = HarborPanelInk.muted) -> Color {
        percent.map { self[$0].fill } ?? fallback
    }
}

extension EnvironmentValues {
    var harborBatteryPalette: HarborBatteryPalette {
        .resolved(for: colorScheme, contrast: colorSchemeContrast)
    }
}
