import SwiftUI
import AppKit
import UniformTypeIdentifiers
import BatteryHarborCore

// MARK: - Appearance

/// The appearance page ships two structures: `preview` (a live window at the top, then
/// the settings that change it) and `compact` (one row per setting, System Settings
/// style). The switch lives in the page header so it is impossible to miss, and the
/// choice is remembered.
struct HarborAppearancePage: View {
    @ObservedObject var store: DeviceStore
    @ObservedObject var appearance: AppearanceStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.harborInk) private var ink

    var body: some View {
        HarborScrollSurface {
            VStack(alignment: .leading, spacing: HarborType.sectionGap) {
                header
                if appearance.pageStyle == .preview {
                    previewHero
                    themeColorPicker
                    wallpaperGallery
                    layoutPicker
                    footerNote
                } else {
                    compactGroups
                    resetRow
                }
            }
            .padding(.horizontal, 26)
            .padding(.top, 18)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: header

    private var header: some View {
        HarborPageHeader("外观与主题", "改一个地方，整扇窗立刻跟着变") {
            styleSwitcher
            resetButton
        }
    }

    private var styleSwitcher: some View {
        HarborSegmented(items: AppearancePageStyle.allCases,
                        selection: Binding(get: { appearance.pageStyle },
                                           set: { appearance.setPageStyle($0) }),
                        label: { _ in "" },
                        symbol: { $0.symbol },
                        itemLabel: { $0.title },
                        tint: appearance.palette.selectionFill(for: scheme),
                        height: HarborType.segmentHeight,
                        compact: true)
            .help("预览优先：顶部一扇实时预览窗；精简：一行一项")
    }

    private var resetButton: some View {
        Button {
            resetAppearance()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.counterclockwise").font(.system(size: 10, weight: .semibold))
                Text("恢复默认")
            }
        }
        .buttonStyle(HarborGlassButtonStyle(height: HarborType.headerControlHeight))
        .help("港湾蓝 · 每台设备一行 · 无应用内壁纸 · 跟随系统外观")
    }

    private func resetAppearance() {
        appearance.select(.harbor)
        appearance.setLayout(.list)
        appearance.clearAnyBackground()
        appearance.setBackgroundBlur(0)
        appearance.setBackgroundDim(Preferences.backgroundDimDefault)
        appearance.setMode(.system)
    }

    // MARK: preview hero (structure A)

    private var previewHero: some View {
        HStack(alignment: .center, spacing: 18) {
            HarborMiniWindow(palette: appearance.palette, scheme: scheme, layout: appearance.layout,
                             devices: store.all, wash: appearance.wash, image: appearance.backgroundThumbImage,
                             dim: appearance.backgroundDim, blur: appearance.backgroundBlur * 0.5,
                             tone: appearance.backdropTone, width: 430, height: 272)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Circle().fill(Color.harborGreen).frame(width: 5, height: 5)
                    Text("实时预览").font(HarborType.chipSemibold).foregroundStyle(Color.harborGreen)
                }
                Text("这扇窗就是你的主界面")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(HarborColor.ink)
                Text("主题色、外观模式、壁纸与布局都会立刻反映在左边这扇窗里。")
                    .font(HarborType.rowDetail)
                    .foregroundStyle(HarborColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                modeControl
                Spacer(minLength: 0)
            }
            .frame(minWidth: 232, maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .harborCard(radius: 18)
    }

    private var modeControl: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("外观模式").font(HarborType.caption).foregroundStyle(HarborColor.tertiary)
            HarborSegmented(items: AppearanceMode.allCases,
                            selection: Binding(get: { appearance.mode },
                                               set: { appearance.setMode($0) }),
                            label: { $0.title },
                            tint: appearance.palette.selectionFill(for: scheme),
                            height: 24)
        }
    }

    // MARK: theme colour (01-B)

    private var themeColorPicker: some View {
        VStack(alignment: .leading, spacing: 9) {
            HarborSettingsSectionLabel(title: "主题色", detail: "选中即生效，右边是整扇窗的样子")
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("预设").font(HarborType.chipSemibold).foregroundStyle(HarborColor.tertiary)
                        HStack(spacing: 12) {
                            ForEach(ThemePreset.allCases) { preset in
                                presetSwatch(preset)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        Text("自定义").font(HarborType.chipSemibold).foregroundStyle(HarborColor.tertiary)
                        HStack(spacing: 8) {
                            ForEach(Array(HarborCuratedColors.all.enumerated()), id: \.offset) { _, hex in
                                curatedSwatch(hex)
                            }
                            customSwatch
                        }
                    }
                    Rectangle().fill(HarborColor.hairline).frame(width: 214, height: 1)
                    HStack(spacing: 6) {
                        Circle().fill(appearance.palette.accent).frame(width: 10, height: 10)
                        Text(appearance.isCustom ? "自定义" : appearance.preset.name)
                            .font(HarborType.rowTitleSemibold).foregroundStyle(HarborColor.ink)
                        Text(appearance.palette.caption)
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(HarborColor.tertiary)
                    }
                    Text("低电琥珀与严重低电红不跟随主题，警告永远不会被主题吞掉。")
                        .font(HarborType.caption)
                        .foregroundStyle(HarborColor.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 240, alignment: .leading)
                    Spacer(minLength: 0)
                }
                .frame(width: 250, alignment: .leading)

                HarborMiniWindow(palette: appearance.palette, scheme: scheme, layout: appearance.layout,
                                 devices: store.all, wash: appearance.wash, image: appearance.backgroundThumbImage,
                                 dim: appearance.backgroundDim, blur: appearance.backgroundBlur * 0.5,
                                 tone: appearance.backdropTone, width: 392, height: 248)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .harborCard(radius: 16)
        }
    }

    private func presetSwatch(_ preset: ThemePreset) -> some View {
        let selected = !appearance.isCustom && appearance.preset == preset
        let palette = preset.palette
        return Button { appearance.select(preset) } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle().fill(palette.accent)
                        .frame(width: 30, height: 30)
                        .shadow(color: palette.accent.opacity(0.4), radius: selected ? 7 : 3, y: 1)
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .padding(3)
                .overlay(Circle().strokeBorder(selected ? palette.accent.opacity(0.55) : .clear, lineWidth: 1.5))
                Text(preset.name)
                    .font(.system(size: 10, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? HarborColor.ink : HarborColor.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(preset.name)主题")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func curatedSwatch(_ hex: UInt32) -> some View {
        let selected = appearance.isCustom && appearance.palette.caption == String(format: "#%06X", hex)
        return Button { appearance.selectCustom(Color(hex: hex)) } label: {
            Circle().fill(Color(hex: hex))
                .frame(width: 20, height: 20)
                .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: selected ? 1.5 : 0))
                .padding(2)
                .overlay(Circle().strokeBorder(selected ? Color(hex: hex).opacity(0.55) : HarborColor.hairline,
                                               lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(String(format: "#%06X", hex))
        .accessibilityLabel("自定义颜色 \(String(format: "#%06X", hex))")
    }

    private var customSwatch: some View {
        HarborColorSwatch(color: appearance.customColor, active: appearance.isCustom,
                          target: appearance.palette.accent) { appearance.selectCustom($0) }
            .help("用系统取色器自定义主题色")
    }

    // MARK: wallpaper (02-A)

    private var wallpaperGallery: some View {
        VStack(alignment: .leading, spacing: 9) {
            HarborSettingsSectionLabel(title: "应用内壁纸", detail: "四款内置壁纸，或用自己的图片")
            VStack(alignment: .leading, spacing: 13) {
                HStack(spacing: 10) {
                    wallpaperTile(wash: nil)
                    ForEach(BackgroundWash.allCases) { wash in
                        wallpaperTile(wash: wash)
                    }
                    imageTile
                }
                if appearance.hasBackground {
                    HStack(spacing: 14) {
                        sliderLabel("模糊", symbol: "drop.halffull")
                        Slider(value: Binding(get: { appearance.backgroundBlur },
                                              set: { appearance.setBackgroundBlur($0) }), in: 0...30)
                            .controlSize(.small).frame(width: 110)
                        Text("\(Int(appearance.backgroundBlur))")
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(HarborColor.tertiary)
                            .frame(width: 18, alignment: .leading)
                        sliderLabel("暗度", symbol: "circle.lefthalf.filled")
                        Slider(value: Binding(get: { appearance.backgroundDim },
                                              set: { appearance.setBackgroundDim($0) }), in: 0...0.7)
                            .controlSize(.small).frame(width: 110)
                        Text("\(Int(appearance.backgroundDim * 100))%")
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(HarborColor.tertiary)
                            .frame(width: 32, alignment: .leading)
                        Spacer(minLength: 0)
                        if appearance.backgroundImage != nil {
                            Button("移除图片") { appearance.clearBackground() }
                                .buttonStyle(HarborGlassButtonStyle(height: 24))
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .harborCard(radius: 15)
        }
    }

    private func sliderLabel(_ text: String, symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 9, weight: .medium))
            Text(text).font(HarborType.caption)
        }
        .foregroundStyle(HarborColor.secondary)
    }

    private func wallpaperTile(wash: BackgroundWash?) -> some View {
        let selected = wash == nil
            ? (appearance.wash == nil && appearance.backgroundImage == nil)
            : (appearance.wash == wash && appearance.backgroundImage == nil)
        return Button {
            if let wash {
                appearance.setWash(wash)
            } else {
                appearance.clearAnyBackground()
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    if let wash {
                        HarborWashArtwork(wash: wash, detailed: false, thumb: true)
                    } else {
                        HarborColor.ink.opacity(0.05)
                    }
                    if wash == nil {
                        VStack(spacing: 3) {
                            Image(systemName: "slash.circle").font(.system(size: 15, weight: .light))
                            Text("不使用壁纸").font(.system(size: 9, weight: .medium))
                        }
                        .foregroundStyle(selected ? appearance.palette.accent : HarborColor.tertiary)
                    }
                    if selected && wash != nil {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.3), radius: 3)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(selected ? appearance.palette.accent.opacity(0.85) : .white.opacity(0.5),
                                  lineWidth: selected ? 2 : 1))
                Text(wash?.title ?? "无壁纸")
                    .font(.system(size: 10, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? HarborColor.ink : HarborColor.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(wash?.title ?? "无壁纸")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var imageTile: some View {
        let selected = appearance.backgroundImage != nil
        return Button { chooseBackground() } label: {
            VStack(spacing: 6) {
                ZStack {
                    if let image = appearance.backgroundImage {
                        Image(nsImage: image).resizable().scaledToFill()
                            .frame(maxWidth: .infinity).frame(height: 62).clipped()
                            .overlay(Color.black.opacity(appearance.backgroundDim * 0.7))
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.3), radius: 3)
                        }
                    } else {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(HarborColor.ink.opacity(0.04))
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .foregroundStyle(HarborColor.ink.opacity(0.18))
                        VStack(spacing: 4) {
                            Image(systemName: "photo.badge.plus").font(.system(size: 15, weight: .light))
                            Text("自己的图片").font(.system(size: 9, weight: .medium))
                        }
                        .foregroundStyle(HarborColor.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(selected ? appearance.palette.accent.opacity(0.85) : .white.opacity(0.5),
                                  lineWidth: selected ? 2 : 1))
                Text(appearance.backgroundImage == nil ? "选择图片…" : "更换图片…")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(HarborColor.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(appearance.backgroundImage == nil ? "选择壁纸图片" : "更换壁纸图片")
    }

    private func chooseBackground() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "选择一张壁纸"
        if panel.runModal() == .OK, let url = panel.url {
            appearance.setBackgroundImage(url)
        }
    }

    // MARK: layout (03-A)

    private var layoutPicker: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                HarborSettingsSectionLabel(title: "设备布局", detail: "两种排法，数据完全一样")
                Spacer(minLength: 8)
                HarborSegmented(items: DeviceLayout.allCases,
                                selection: Binding(get: { appearance.layout },
                                                   set: { appearance.setLayout($0) }),
                                label: { $0 == .list ? "一行一台" : "一台一卡" },
                                symbol: { $0.symbol },
                                tint: appearance.palette.selectionFill(for: scheme),
                                height: 26)
            }
            VStack(alignment: .leading, spacing: 8) {
                if appearance.layout == .list {
                    ForEach(sampleDevices) { device in
                        HarborLayoutSampleRow(device: device, palette: appearance.palette)
                    }
                } else {
                    HStack(spacing: 10) {
                        ForEach(sampleDevices) { device in
                            HarborLayoutSampleCard(device: device, palette: appearance.palette)
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .harborCard(radius: 14)
        }
    }

    /// Real devices when the store has them, so the sample shows the user's own gear.
    private var sampleDevices: [UIDevice] {
        let live = store.all.filter { $0.percent != nil }
        if !live.isEmpty { return Array(live.prefix(3)) }
        return Array(DemoData.previewDevices.prefix(3))
    }

    // MARK: compact structure (B)

    private var compactGroups: some View {
        VStack(alignment: .leading, spacing: HarborType.sectionGap) {
            HarborSettingsGroup {
                HarborSettingsRow(title: "外观模式", detail: "跟随系统，或固定浅色 / 深色") {
                    HarborSegmented(items: AppearanceMode.allCases,
                                    selection: Binding(get: { appearance.mode },
                                                       set: { appearance.setMode($0) }),
                                    label: { $0.title },
                                    tint: appearance.palette.selectionFill(for: scheme),
                                    height: 24)
                }
                HarborSettingsDivider()
                HarborSettingsRow(title: "主题色",
                                  detail: appearance.isCustom
                                  ? "自定义 \(appearance.palette.caption)"
                                  : "\(appearance.preset.name) · \(appearance.palette.caption)") {
                    HStack(spacing: 9) {
                        presetSwatchStrip
                        customSwatch
                    }
                }
                HarborSettingsDivider()
                HarborSettingsRow(title: "设备布局",
                                  detail: appearance.layout == .list ? "一行一台，信息密度高" : "一台一卡，状态更清楚") {
                    HarborSegmented(items: DeviceLayout.allCases,
                                    selection: Binding(get: { appearance.layout },
                                                       set: { appearance.setLayout($0) }),
                                    label: { $0 == .list ? "列表" : "卡片" },
                                    symbol: { $0.symbol },
                                    tint: appearance.palette.selectionFill(for: scheme),
                                    height: 24)
                }
            }

            HarborSettingsGroup {
                HarborSettingsRow(title: "应用内壁纸",
                                  detail: wallpaperSummary) {
                    HStack(spacing: 8) {
                        wallpaperThumb
                        Button(appearance.hasBackground ? "更换…" : "选择…") { chooseBackground() }
                            .buttonStyle(HarborGlassButtonStyle(height: 26))
                        if appearance.hasBackground {
                            Button("移除") { appearance.clearAnyBackground() }
                                .buttonStyle(HarborGlassButtonStyle(height: 26))
                        }
                    }
                }
                if appearance.hasBackground {
                    HarborSettingsDivider()
                    HarborSettingsRow(title: "模糊", detail: "背景越糊，前景文字越清楚") {
                        HStack(spacing: 8) {
                            Slider(value: Binding(get: { appearance.backgroundBlur },
                                                  set: { appearance.setBackgroundBlur($0) }), in: 0...30)
                                .controlSize(.small).frame(width: 132)
                            Text("\(Int(appearance.backgroundBlur))")
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundStyle(HarborColor.tertiary).frame(width: 18, alignment: .trailing)
                        }
                    }
                    HarborSettingsDivider()
                    HarborSettingsRow(title: "暗度", detail: "压暗背景，让卡片浮起来") {
                        HStack(spacing: 8) {
                            Slider(value: Binding(get: { appearance.backgroundDim },
                                                  set: { appearance.setBackgroundDim($0) }), in: 0...0.7)
                                .controlSize(.small).frame(width: 132)
                            Text("\(Int(appearance.backgroundDim * 100))%")
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundStyle(HarborColor.tertiary).frame(width: 32, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    private var wallpaperSummary: String {
        if appearance.backgroundImage != nil { return "已使用自己的图片" }
        if let wash = appearance.wash { return "内置壁纸 · \(wash.title)" }
        return "给主界面铺一张图，卡片与侧栏保留玻璃质感"
    }

    private var presetSwatchStrip: some View {
        HStack(spacing: 7) {
            ForEach(ThemePreset.allCases) { preset in
                let selected = !appearance.isCustom && appearance.preset == preset
                Button { appearance.select(preset) } label: {
                    Circle().fill(preset.palette.accent)
                        .frame(width: 18, height: 18)
                        .overlay(Circle().strokeBorder(.white.opacity(selected ? 0.9 : 0), lineWidth: 1.5))
                        .padding(2)
                        .overlay(Circle().strokeBorder(selected ? preset.palette.accent.opacity(0.5) : .clear,
                                                       lineWidth: 1.2))
                }
                .buttonStyle(.plain)
                .help(preset.name)
                .accessibilityLabel("\(preset.name)主题")
            }
        }
    }

    private var wallpaperThumb: some View {
        ZStack {
            if let image = appearance.backgroundThumbImage {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: 64, height: 36).clipped()
                    .overlay(Color.black.opacity(appearance.backgroundDim))
            } else if let wash = appearance.wash {
                HarborWashArtwork(wash: wash, detailed: false, thumb: true)
                    .frame(width: 64, height: 36)
            } else {
                LinearGradient(colors: [appearance.palette.accent.opacity(0.22), HarborColor.innerGlass],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "photo")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(appearance.palette.accent.opacity(0.7))
            }
        }
        .frame(width: 64, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(HarborColor.hairline, lineWidth: 1))
    }

    private var resetRow: some View {
        HarborSettingsGroup(radius: 14) {
            HStack(spacing: 11) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(HarborColor.secondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(HarborColor.ink.opacity(0.05)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("恢复默认外观").font(HarborType.rowTitle).foregroundStyle(HarborColor.ink)
                    Text("港湾蓝 · 每台设备一行 · 无应用内壁纸").font(HarborType.caption)
                        .foregroundStyle(HarborColor.tertiary)
                }
                Spacer()
                Button("恢复") { resetAppearance() }
                    .buttonStyle(HarborGlassButtonStyle(height: 26))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private var footerNote: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle").font(.system(size: 10))
            Text("主题、壁纸与布局会即时保存；低电琥珀与严重低电红不跟随主题。")
                .font(HarborType.caption)
            Spacer(minLength: 0)
        }
        .foregroundStyle(ink.tertiary)
        .shadow(color: ink.shadow, radius: 6, y: 1)
        .padding(.horizontal, 4)
    }
}

// MARK: - Layout samples

/// Mirrors the real device row at the same type sizes, without the hover state,
/// context menu or mapping switch: this is a picture of the layout, not a control.
struct HarborLayoutSampleRow: View {
    let device: UIDevice
    let palette: ThemePalette
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 10) {
            HarborIconTile(device: device, size: 30, tint: palette.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(device.name).font(HarborType.rowTitle).foregroundStyle(HarborColor.ink).lineLimit(1)
                HarborMiniBar(percent: device.percent ?? 0,
                              color: HarborColor.battery(percent: device.percent),
                              width: 110, height: 3)
            }
            Spacer(minLength: 0)
            Text(device.percent.map { "\($0)%" } ?? "—")
                .font(HarborType.number)
                .foregroundStyle(HarborColor.battery(percent: device.percent))
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(HarborColor.surface.opacity(scheme == .dark ? 0.5 : 0.72)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(HarborColor.hairline, lineWidth: 1))
        .accessibilityHidden(true)
    }
}

struct HarborLayoutSampleCard: View {
    let device: UIDevice
    let palette: ThemePalette
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HarborIconTile(device: device, size: 30, tint: palette.accent)
            Text(device.name).font(HarborType.rowTitle).foregroundStyle(HarborColor.ink).lineLimit(1)
            Text(device.percent.map { "\($0)%" } ?? "—")
                .font(HarborType.bigNumber)
                .foregroundStyle(HarborColor.battery(percent: device.percent))
            HarborMiniBar(percent: device.percent ?? 0,
                          color: HarborColor.battery(percent: device.percent),
                          width: 90, height: 3)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(HarborColor.surface.opacity(scheme == .dark ? 0.5 : 0.72)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(HarborColor.hairline, lineWidth: 1))
        .accessibilityHidden(true)
    }
}

// MARK: - Curated colours

enum HarborCuratedColors {
    /// Eight accents that stay distinguishable next to the battery semantics
    /// (amber warning, critical red): no muddy browns, no warning-adjacent orange.
    static let all: [UInt32] = [0x2F6FED, 0x00A3A3, 0x7A5AF8, 0xD6407E,
                                0x1F6F4A, 0x2E9E5B, 0x1F2937, 0x8A8A8E]
}

// MARK: - General

struct HarborGeneralPage: View {
    @ObservedObject var store: DeviceStore
    @ObservedObject var appearance: AppearanceStore
    @Environment(\.colorScheme) private var scheme

    private let intervals: [(String, Double)] = [
        ("每 30 分钟", 1800), ("每 1 小时", 3600), ("每 2 小时", 7200), ("每 3 小时", 10800)
    ]

    var body: some View {
        HarborScrollSurface {
            VStack(alignment: .leading, spacing: HarborType.sectionGap) {
                HarborPageHeader("通用设置", "后台刷新、启动与权限") {
                    HarborRefreshButton(store: store)
                }
                groupingSection

                HarborSettingsSectionLabel(title: "菜单栏面板", detail: "只影响面板，不改主界面")
                HarborSettingsGroup {
                    HarborSettingsRow(title: "充电提醒阈值", detail: "有当前电量读数的在线设备低于该值时，计入面板的「需要充电」。") {
                        HarborPopup(items: [10, 15, 20, 25, 30],
                                    selection: Binding(get: { store.chargeReminderThreshold },
                                                       set: { store.setChargeReminderThreshold($0) }),
                                    label: { "\($0)%" }, width: 74)
                    }
                    HarborSettingsDivider()
                    HarborSettingsRow(title: "面板显示范围", detail: "只影响面板列表；顶部计数仍按全部设备") {
                        HarborSegmented(items: PanelDeviceScope.allCases,
                                        selection: Binding(get: { store.panelScope },
                                                           set: { store.setPanelScope($0) }),
                                        label: { $0.title },
                                        tint: appearance.palette.selectionFill(for: scheme),
                                        height: 24)
                    }
                }

                HarborSettingsSectionLabel(title: "刷新与启动")
                HarborSettingsGroup {
                    HarborSettingsRow(title: "自动更新周期", detail: "后台按此周期重新查询电量") {
                        HarborPopup(items: intervals.map(\.1),
                                    selection: Binding(get: { store.reportInterval },
                                                       set: { store.setInterval($0) }),
                                    label: { value in intervals.first { $0.1 == value }?.0 ?? "" },
                                    width: 110)
                    }
                    HarborSettingsDivider()
                    HarborSettingsRow(title: "登录时启动", detail: autoStartDetail,
                                      detailTint: autoStartNeedsAttention ? Color.harborAmberText : nil) {
                        HStack(spacing: 10) {
                            if store.autoStartNeedsApproval || (store.autoStartUnavailable && store.autoStart) {
                                Button("打开系统设置") { store.openLoginItems() }
                                    .buttonStyle(HarborGlassButtonStyle(height: 24))
                            }
                            HarborSwitch(isOn: Binding(get: { store.autoStart },
                                                       set: { store.setAutoStart($0) }),
                                         tint: appearance.palette.accent, label: "登录时启动")
                        }
                    }
                }

                permissionsSection
                aboutSection
            }
            .padding(.horizontal, 26)
            .padding(.top, 18)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
    }

    /// Why the login switch may not take effect right away. macOS owns the login item, so
    /// the honest answer is either "on", "waiting for approval" or "this copy can't".
    private var autoStartDetail: String {
        if store.autoStartUnavailable && store.autoStart {
            return "当前副本不在「应用程序」文件夹，系统无法登记登录项"
        }
        if store.autoStartNeedsApproval {
            return "需要在系统设置的登录项中批准"
        }
        return store.autoStart ? "登录 macOS 后自动运行 BatteryHarbor" : "已关闭，不会随登录启动"
    }

    private var autoStartNeedsAttention: Bool {
        store.autoStartNeedsApproval || (store.autoStartUnavailable && store.autoStart)
    }

    // MARK: grouping (05-C)
    private var groupingSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HarborSettingsSectionLabel(title: "侧栏分组", detail: "当前：\(appearance.grouping.detail)")
            HStack(spacing: 10) {
                ForEach(DeviceGrouping.allCases) { option in
                    groupingCard(option)
                }
            }
        }
    }

    private func groupingCard(_ option: DeviceGrouping) -> some View {
        let selected = appearance.grouping == option
        return Button { appearance.setGrouping(option) } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: option.symbol)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(selected ? appearance.palette.accent : HarborColor.secondary)
                    Text(option.title).font(HarborType.rowTitleSemibold).foregroundStyle(HarborColor.ink)
                    Spacer(minLength: 2)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 11))
                        .foregroundStyle(selected ? appearance.palette.accent : HarborColor.ink.opacity(0.12))
                }
                HStack(spacing: 4) {
                    ForEach(groupingChips(option), id: \.self) { chip in
                        Text(chip)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(HarborColor.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 2.5)
                            .background(Capsule().fill(HarborColor.ink.opacity(0.05)))
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .harborCard(radius: 13)
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(selected ? appearance.palette.accent.opacity(0.55) : .clear, lineWidth: 1.6))
            .shadow(color: selected ? appearance.palette.accent.opacity(0.12) : .clear, radius: 8, y: 3)
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func groupingChips(_ option: DeviceGrouping) -> [String] {
        option == .connection ? ["2.4G", "蓝牙", "显示器"] : ["鼠标", "键盘", "耳机", "手柄"]
    }

    // MARK: Permissions

    private var permissionsSection: some View {
        let bluetooth = HarborBluetoothFeature.presentation(for: store.bluetoothScanState)
        return VStack(alignment: .leading, spacing: 9) {
            HarborSettingsSectionLabel(title: "权限", detail: "仅在使用对应功能时请求授权")
            HarborSettingsGroup {
                permissionRow(title: "蓝牙", detail: "用于读取蓝牙设备电量，不影响 2.4G 电量读取。",
                              symbol: "bluetooth", status: bluetooth.badge, tint: bluetooth.tint) {
                    if let action = bluetooth.action {
                        HarborBluetoothActionButton(action: action, palette: appearance.palette) { store.activateBluetooth() }
                    }
                }
                HarborSettingsDivider()
                inputMonitoringPermission
                HarborSettingsDivider()
                mediaKeysPermission
            }
        }
    }

    private var inputMonitoringPermission: some View {
        let state = store.inputMonitoringState
        let needsReset = store.readAuthorizationNeedsReset
        let badge: (text: String, tint: Color, symbol: String)
        switch state {
        case .granted: badge = ("已授权", .harborGreen, "checkmark.shield.fill")
        case .denied: badge = ("已拒绝", .harborAmberText, "exclamationmark.shield")
        case .notDetermined: badge = ("尚未授权", HarborColor.secondary, "shield")
        }
        // The app cannot see whether the switch is on, only that this build is denied after
        // the user was sent there. Say what that would mean instead of asserting it.
        let detail = needsReset
            ? "如果系统设置里已经打开开关，说明那条记录属于另一个版本签名，对这个构建无效。重置后会重新请求一次授权。"
            : "用于读取 2.4G 接收器电量，不影响蓝牙电量读取。"
        return permissionRow(title: "输入监控", detail: detail, symbol: badge.symbol,
                             status: badge.text, tint: badge.tint) {
            switch state {
            case .granted:
                EmptyView()
            case .denied:
                if needsReset {
                    Button("重置并重新授权…") { store.resetReadAuthorization() }
                        .buttonStyle(HarborPrimaryButtonStyle(tint: appearance.palette.selectionFill(for: scheme), height: 26))
                } else {
                    HarborNextStepButton(title: "打开输入监控设置", palette: appearance.palette) { store.authorizeRead() }
                }
            case .notDetermined:
                Button("授权读取…") { store.authorizeRead() }
                    .buttonStyle(HarborPrimaryButtonStyle(tint: appearance.palette.selectionFill(for: scheme), height: 26))
            }
        }
    }

    private var mediaKeysPermission: some View {
        let configured = store.mediaKeysConfigured
        let authorized = store.mediaKeysAuthorized
        let status = !configured ? "媒体键未启用 · 无需授权" : authorized ? "已授权" : "尚未授权"
        let tint = !configured ? HarborColor.secondary : authorized ? Color.harborGreen : Color.harborAmberText
        return permissionRow(title: "辅助功能", detail: "用于将亮度键和音量键转发到外接显示器。手动滑块无需此权限。",
                             symbol: "keyboard", status: status, tint: tint) {
            if configured && !authorized {
                Button("授权快捷键…") { store.authorizeShortcut() }
                    .buttonStyle(HarborPrimaryButtonStyle(tint: appearance.palette.selectionFill(for: scheme), height: 26))
            }
        }
    }

    private func permissionRow<Trailing: View>(title: String, detail: String, symbol: String,
                                               status: String, tint: Color,
                                               @ViewBuilder action: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            HarborFeatureGlyph(symbol: symbol, tint: tint)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(HarborType.rowTitleSemibold).foregroundStyle(HarborColor.ink)
                Text(detail).font(HarborType.rowDetail).foregroundStyle(HarborColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 10)
            HStack(spacing: 8) {
                HarborStatusChip(text: status, tint: tint)
                action()
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(minHeight: HarborType.rowHeight)
        .accessibilityElement(children: .contain)
    }

    // MARK: about (08-A)

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HarborSettingsSectionLabel(title: "关于")
            HStack(spacing: 12) {
                HarborAppMark(size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("BatteryHarbor").font(HarborType.rowTitleSemibold)
                            .foregroundStyle(HarborColor.ink)
                        Text("\(harborAppVersion) preview")
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(HarborColor.tertiary)
                    }
                    Text("本地优先 · 无账号 · 无遥测")
                        .font(HarborType.caption)
                        .foregroundStyle(HarborColor.tertiary)
                }
                Spacer(minLength: 10)
                HarborStatusChip(text: "本地", tint: appearance.palette.textColor(for: scheme),
                                 symbol: "lock.shield")
                Button("更新日志") { NSWorkspace.shared.open(HarborProject.releasesURL) }
                    .buttonStyle(HarborGlassButtonStyle(height: 26))
                Button {
                    NSWorkspace.shared.open(HarborProject.repoURL)
                } label: {
                    HStack(spacing: 5) {
                        GitHubMark().fill(HarborColor.ink).frame(width: 11, height: 11)
                        Text("源码").font(HarborType.chip)
                    }
                }
                .buttonStyle(HarborGlassButtonStyle(height: 26))
                .help("在浏览器中打开 github.com/\(HarborProject.repoOwner)/\(HarborProject.repoName)")
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .harborCard(radius: 15)
            .contextMenu {
                Button("复制仓库地址") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(HarborProject.repoURL.absoluteString, forType: .string)
                }
            }
        }
    }
}

// MARK: - Project links

/// Where the project lives. Kept in one place so the about row, the help text and the
/// copy action can never drift apart.
enum HarborProject {
    static let repoOwner = "caigg188"
    static let repoName = "batteryharbor"
    static let repoURL = URL(string: "https://github.com/\(repoOwner)/\(repoName)")!
    static let releasesURL = URL(string: "https://github.com/\(repoOwner)/\(repoName)/releases")!
    static let compatibilityURL: URL = {
        var destination = URLComponents(url: repoURL, resolvingAgainstBaseURL: false)!
        destination.fragment = "兼容的接收器协议"
        return destination.url!
    }()
}

// MARK: - Colour panel

struct HarborColorSwatch: View {
    let color: Color
    let active: Bool
    let target: Color
    var onChange: (Color) -> Void

    @StateObject private var panel = ColorPanelController()

    var body: some View {
        Button {
            panel.onChange = onChange
            let panelWindow = NSColorPanel.shared
            panelWindow.showsAlpha = false
            panelWindow.color = NSColor(color)
            panelWindow.setTarget(panel)
            panelWindow.setAction(#selector(ColorPanelController.changed(_:)))
            panelWindow.makeKeyAndOrderFront(nil)
        } label: {
            ZStack {
                Circle()
                    .fill(active
                          ? AnyShapeStyle(color)
                          : AnyShapeStyle(LinearGradient(colors: [.red, .orange, .yellow, .green,
                                                                  .blue, .purple, .red],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing)))
                    .frame(width: 20, height: 20)
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
            }
            .padding(2)
            .overlay(Circle().strokeBorder(HarborColor.hairline, lineWidth: 1))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("用系统取色器自定义主题色")
        .accessibilityLabel("自定义主题色")
        .accessibilityValue(active ? "已启用" : "未启用")
    }
}

@MainActor
final class ColorPanelController: ObservableObject {
    var onChange: ((Color) -> Void)?

    @objc func changed(_ sender: NSColorPanel) {
        onChange?(Color(nsColor: sender.color))
    }
}
