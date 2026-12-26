import AppKit
import SwiftUI
import BatteryHarborCore

/// A miniature of the real main window, drawn at its own proportions rather than a
/// scaled screenshot: at thumbnail size a scaled 1000×800 page turns into grey mush,
/// while this keeps the sidebar, the device rows and the accent readable.
///
/// It is a preview, not a control: everything is decorative and hidden from VoiceOver.
struct HarborMiniWindow: View {
    let palette: ThemePalette
    @Environment(\.harborBatteryPalette) private var batteryPalette
    @Environment(\.harborSurfaceMaterial) private var surfaceMaterial
    @Environment(\.colorScheme) private var scheme
    var layout: DeviceLayout = .list
    var devices: [UIDevice] = []
    var wash: BackgroundWash?
    var image: NSImage?
    var dim: Double = 0.30
    var blur: Double = 0
    var sample: HarborImageSample?
    var width: CGFloat = 392
    var height: CGFloat = 248

    private var accent: Color { palette.accent }
    private var hasWallpaper: Bool { image != nil || wash != nil }
    private var sidebarWidth: CGFloat { (width * 0.26).rounded() }

    /// Real devices when the store has them, otherwise a plausible sample so the preview
    /// is never empty on a fresh install.
    private var sampleDevices: [UIDevice] {
        // Displays have no battery: a preview of the battery rows should not start with
        // a row whose percentage is a dash.
        let batteryDevices = devices.filter { $0.percent != nil }
        if !batteryDevices.isEmpty { return Array(batteryDevices.prefix(6)) }
        return Array(DemoData.previewDevices.prefix(6))
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            content
        }
        .frame(width: width, height: height)
        .background { backdrop }
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
            .strokeBorder(.white.opacity(scheme == .dark ? 0.16 : 0.75), lineWidth: 1))
        .shadow(color: .black.opacity(0.14), radius: 10, y: 5)
        .environment(\.harborOnBackdrop, hasWallpaper)
        .harborWallpaperTextSource(hasWallpaper
            ? HarborWallpaperTextSource(sample: sample, fallbackBrightness: wash?.nominalLuminance ?? 0.5,
                                        blur: blur, dim: dim)
            : nil)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var backdrop: some View {
        if hasWallpaper {
            HarborWallpaperBackdrop(image: image, wash: wash, sample: sample, blur: blur, dim: dim,
                                    miniature: true)
        } else {
            RadialGradient(colors: [accent.opacity(scheme == .dark ? 0.20 : 0.15), .clear],
                           center: .topLeading, startRadius: 6, endRadius: width * 1.1)
                .background(HarborColor.canvas)
        }
    }

    // MARK: sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: HarborSpacing.inline) {
                Circle().fill(Color(hex: 0xFF5F57)).frame(width: 5.5, height: 5.5)
                Circle().fill(Color(hex: 0xFEBC2E)).frame(width: 5.5, height: 5.5)
                Circle().fill(Color(hex: 0x28C840)).frame(width: 5.5, height: 5.5)
                Spacer(minLength: 0)
            }
            .padding(.top, HarborSpacing.related)
            .padding(.leading, HarborSpacing.related)
            .padding(.bottom, HarborSpacing.related)

            HStack(spacing: HarborSpacing.inline) {
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(scheme == .dark ? Color(hex: 0x0B1220) : Color(hex: 0x111318))
                    .frame(width: 16, height: 16)
                    .overlay(Image(systemName: "battery.75percent")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(Color(hex: 0x9DBBFF)))
                VStack(alignment: .leading, spacing: 0) {
                    Text("BatteryHarbor")
                        .font(.system(size: 7, weight: .bold))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(HarborColor.ink)
                    Text("ONE HARBOR")
                        .font(.system(size: 4.5, weight: .semibold)).tracking(0.4)
                        .foregroundStyle(HarborColor.tertiary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, HarborSpacing.related)

            sectionLabel("工作台").padding(.top, HarborSpacing.compact)
            navRow("square.grid.2x2", "概览", selected: false)
            navRow("dot.radiowaves.left.and.right", "2.4G 设备", count: 5, selected: false)
            navRow("bluetooth", "蓝牙设备", count: 1, selected: false)
            navRow("display", "显示器", count: 1, selected: false)

            sectionLabel("偏好").padding(.top, HarborSpacing.related)
            navRow("paintpalette", "外观与主题", selected: true)
            navRow("gearshape", "通用设置", selected: false)

            Spacer(minLength: 0)
        }
        .frame(width: sidebarWidth)
        .background {
            if surfaceMaterial == .solid {
                HarborColor.surface
            } else if hasWallpaper {
                Rectangle().fill(HarborWallpaperSurface())
            } else {
                HarborColor.surface.opacity(scheme == .dark ? 0.30 : 0.45)
            }
        }
        .overlay(alignment: .trailing) {
            Rectangle().fill(HarborColor.hairlineStrong).frame(width: 0.5)
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 5, weight: .semibold)).tracking(0.4)
            .foregroundStyle(HarborColor.tertiary)
            .padding(.leading, HarborSpacing.related)
            .padding(.bottom, HarborSpacing.inline)
    }

    private func navRow(_ symbol: String, _ title: String, count: Int? = nil, selected: Bool) -> some View {
        HStack(spacing: HarborSpacing.inline) {
            Group {
                if symbol == "bluetooth" {
                    BluetoothRune()
                        .stroke(selected ? Color.white : HarborColor.secondary,
                                style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                        .frame(width: 6.5, height: 9.5)
                } else {
                    Image(systemName: symbol).font(.system(size: 7, weight: .medium))
                }
            }
            .frame(width: 11, alignment: .center)
            Text(title).font(.system(size: 7, weight: selected ? .semibold : .medium)).lineLimit(1)
            Spacer(minLength: 0)
            if let count {
                Text("\(count)")
                    .font(.system(size: 5.8, weight: .semibold).monospacedDigit())
                    .foregroundStyle(selected ? Color.white : HarborColor.tertiary)
            }
        }
        .foregroundStyle(selected ? Color.white : HarborColor.secondary)
        .padding(.horizontal, HarborSpacing.inline)
        .frame(height: 17)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(palette.selectionFill(for: scheme))
                    .shadow(color: accent.opacity(0.35), radius: 3.5, y: 1.5)
            }
        }
        .padding(.horizontal, HarborSpacing.inline)
        .padding(.vertical, 0.8)
    }

    // MARK: content

    private var content: some View {
        VStack(alignment: .leading, spacing: HarborSpacing.related) {
            HarborWallpaperHeading { primary, _ in
                Text("外观与主题")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(primary)
            }
            HStack(spacing: HarborSpacing.inline) {
                swatchDot(accent, selected: true)
                swatchDot(Color(hex: 0x1BB4CE), selected: false)
                swatchDot(Color(hex: 0xE34798), selected: false)
                swatchDot(Color(hex: 0x8554F6), selected: false)
                Spacer(minLength: 0)
            }
            if layout == .list {
                VStack(spacing: HarborSpacing.inline) {
                    ForEach(sampleDevices) { device in
                        miniListRow(device)
                    }
                }
            } else {
                HStack(spacing: HarborSpacing.inline) {
                    ForEach(sampleDevices.prefix(2)) { device in
                        miniCard(device)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, HarborSpacing.related)
        .padding(.top, HarborSpacing.compact)
        .padding(.bottom, HarborSpacing.related)
    }

    private func swatchDot(_ color: Color, selected: Bool) -> some View {
        Circle()
            .fill(color)
            .frame(width: 9, height: 9)
            .padding(1.5)
            .overlay(Circle().strokeBorder(color.opacity(selected ? 0.5 : 0), lineWidth: 1))
    }

    private func miniListRow(_ device: UIDevice) -> some View {
        HStack(spacing: HarborSpacing.inline) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(accent.opacity(0.14))
                .frame(width: 16, height: 16)
                .overlay(DeviceGlyph(device: device, size: 9, tint: accent))
            VStack(alignment: .leading, spacing: 2.5) {
                Text(device.name)
                    .font(.system(size: 6.6, weight: .medium))
                    .foregroundStyle(HarborColor.ink)
                    .lineLimit(1)
                HarborBatteryRail(percent: device.percent, width: 56, height: 2,
                                  isCurrent: device.currentBatteryPercent != nil)
            }
            Spacer(minLength: 0)
            Text(device.percent.map { "\($0)%" } ?? "—")
                .font(.system(size: 7.4, weight: .bold).monospacedDigit())
                .foregroundStyle(batteryPalette.ink(for: device.currentBatteryPercent))
        }
        .padding(.horizontal, 6)
        .frame(height: 25)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(HarborWallpaperSurface()))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(HarborColor.hairline, lineWidth: 0.5))
    }

    private func miniCard(_ device: UIDevice) -> some View {
        VStack(alignment: .leading, spacing: HarborSpacing.inline) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(accent.opacity(0.14))
                .frame(width: 17, height: 17)
                .overlay(DeviceGlyph(device: device, size: 10, tint: accent))
            Text(device.name).font(.system(size: 6.6, weight: .medium)).foregroundStyle(HarborColor.ink).lineLimit(1)
            Text(device.percent.map { "\($0)%" } ?? "—")
                .font(.system(size: 10, weight: .bold).monospacedDigit())
                .foregroundStyle(batteryPalette.ink(for: device.currentBatteryPercent))
            HarborBatteryRail(percent: device.percent, width: 50, height: 2,
                              isCurrent: device.currentBatteryPercent != nil)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(HarborWallpaperSurface()))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(HarborColor.hairline, lineWidth: 0.5))
    }
}
