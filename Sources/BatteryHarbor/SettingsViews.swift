import SwiftUI
import AppKit
import UniformTypeIdentifiers
import BatteryHarborCore

// MARK: - Appearance

struct HarborAppearancePage: View {
    @ObservedObject var store: DeviceStore
    @ObservedObject var appearance: AppearanceStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.harborOnPhoto) private var onPhoto

    private var sectionInk: Color { onPhoto ? .white : HarborColor.ink }
    private var sectionSub: Color { onPhoto ? .white.opacity(0.68) : HarborColor.tertiary }
    private var sectionShadow: Color { onPhoto ? .black.opacity(0.35) : .clear }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                HarborPageHeader("外观与主题", "让这个港湾更像你的桌面") {
                    HStack(spacing: 5) {
                        Circle().fill(Color.harborGreen).frame(width: 5, height: 5)
                        Text("即时生效")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Color.harborGreen)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(HarborColor.surface.opacity(scheme == .dark ? 0.72 : 0.96)))
                    .overlay(Capsule().strokeBorder(HarborColor.hairline, lineWidth: 1))
                    .shadow(color: .black.opacity(0.08), radius: 5, y: 2)
                }

                themeSection
                backgroundSection
                layoutSection
                panelSection
                aboutThemeSection
                defaultSection
            }
            .padding(.horizontal, 26)
            .padding(.top, 18)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
    }

    private var themeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Text("主题色").font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(sectionInk).shadow(color: sectionShadow, radius: 6, y: 1)
                Text("图标、电量、滑块与关键开关会一起变化")
                    .font(.system(size: 9)).foregroundStyle(sectionSub).shadow(color: sectionShadow, radius: 6, y: 1)
                Spacer()
                customColorControl
            }
            HStack(spacing: 10) {
                ForEach(ThemePreset.allCases) { preset in
                    HarborThemeCard(preset: preset,
                                    selected: !appearance.isCustom && appearance.preset == preset,
                                    action: { appearance.select(preset) })
                }
            }
        }
    }

    private var customColorControl: some View {
        HStack(spacing: 6) {
            HarborColorSwatch(color: appearance.customColor,
                              active: appearance.isCustom,
                              target: appearance.palette.accent) {
                appearance.selectCustom($0)
            }
            .help("用系统取色器自定义主题色")
            Text(appearance.isCustom ? appearance.palette.caption : "自定义…")
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .foregroundStyle(appearance.isCustom ? appearance.palette.textColor(for: scheme)
                                                     : HarborColor.secondary)
            if appearance.isCustom {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(appearance.palette.accent)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(HarborColor.surface.opacity(scheme == .dark ? 0.7 : 0.96)))
        .overlay(Capsule().strokeBorder(HarborColor.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 5, y: 2)
    }

    private var backgroundSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Text("应用内壁纸").font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(sectionInk).shadow(color: sectionShadow, radius: 6, y: 1)
                Text("给主界面铺一张壁纸，卡片与侧栏保留玻璃质感")
                    .font(.system(size: 9)).foregroundStyle(sectionSub).shadow(color: sectionShadow, radius: 6, y: 1)
                Spacer()
                if appearance.backgroundImage != nil {
                    Button("移除") { appearance.clearBackground() }
                        .buttonStyle(HarborGlassButtonStyle(height: 24))
                }
            }

            HStack(alignment: .top, spacing: 14) {
                backgroundPreview
                VStack(alignment: .leading, spacing: 7) {
                    Text(appearance.backgroundImage == nil ? "让这个港湾更像你的桌面" : "已使用应用内壁纸")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(HarborColor.ink)
                    Text("图片会复制到 Application Support，原文件移动或删除也不影响；支持 JPG / PNG / HEIC。")
                        .font(.system(size: 9.5)).foregroundStyle(HarborColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button("选择图片…") { chooseBackground() }
                            .buttonStyle(HarborGlassButtonStyle(height: 26))
                        if appearance.backgroundImage != nil {
                            Button("移除") { appearance.clearBackground() }
                                .buttonStyle(HarborGlassButtonStyle(height: 26))
                        }
                    }
                    if appearance.backgroundImage != nil {
                        VStack(spacing: 5) {
                            HStack(spacing: 8) {
                                Text("模糊").font(.system(size: 9.5)).foregroundStyle(HarborColor.secondary)
                                    .frame(width: 24, alignment: .leading)
                                Slider(value: Binding(get: { appearance.backgroundBlur },
                                                      set: { appearance.setBackgroundBlur($0) }),
                                       in: 0...30)
                                    .controlSize(.small).frame(width: 150)
                                Text("\(Int(appearance.backgroundBlur))")
                                    .font(.system(size: 9).monospacedDigit())
                                    .foregroundStyle(HarborColor.tertiary).frame(width: 22, alignment: .trailing)
                            }
                            HStack(spacing: 8) {
                                Text("暗度").font(.system(size: 9.5)).foregroundStyle(HarborColor.secondary)
                                    .frame(width: 24, alignment: .leading)
                                Slider(value: Binding(get: { appearance.backgroundDim },
                                                      set: { appearance.setBackgroundDim($0) }),
                                       in: 0...0.7)
                                    .controlSize(.small).frame(width: 150)
                                Text("\(Int(appearance.backgroundDim * 100))%")
                                    .font(.system(size: 9).monospacedDigit())
                                    .foregroundStyle(HarborColor.tertiary).frame(width: 30, alignment: .trailing)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .harborCard(radius: 15)
        }
    }

    private var backgroundPreview: some View {
        ZStack {
            if let image = appearance.backgroundImage {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: 168, height: 96).clipped()
                    .blur(radius: appearance.backgroundBlur * 0.5)
                    .overlay(Color.black.opacity(appearance.backgroundDim))
            } else {
                LinearGradient(colors: [appearance.palette.accent.opacity(0.26),
                                        HarborColor.innerGlass],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(appearance.palette.accent.opacity(0.7))
            }
        }
        .frame(width: 168, height: 96)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(.white.opacity(0.6), lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 8, y: 4)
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

    private var layoutSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Text("设备布局").font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(sectionInk).shadow(color: sectionShadow, radius: 6, y: 1)
                Text("当前：\(appearance.layout.detail)").font(.system(size: 9))
                    .foregroundStyle(sectionSub).shadow(color: sectionShadow, radius: 6, y: 1)
            }
            HStack(spacing: 10) {
                ForEach(DeviceLayout.allCases) { layout in
                    HarborLayoutOption(layout: layout,
                                       selected: appearance.layout == layout,
                                       palette: appearance.palette,
                                       action: { appearance.setLayout(layout) })
                }
            }
        }
    }

    private var panelSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("菜单栏面板").font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(sectionInk).shadow(color: sectionShadow, radius: 6, y: 1)
            HStack(spacing: 11) {
                Image(systemName: "menubar.rectangle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(appearance.palette.accent)
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(appearance.palette.tintedSurface(for: scheme)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("电量概览与更新时间")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(HarborColor.ink)
                    Text("在线/总数与充电提醒按全部设备统计；列表可选全部或仅在线，设备行显示更新时间。")
                        .font(.system(size: 9.5)).foregroundStyle(HarborColor.secondary)
                }
                Spacer()
                Text("已简化")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(appearance.palette.textColor(for: scheme))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill(appearance.palette.tintedSurface(for: scheme)))
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .harborCard(radius: 15)
        }
    }

    private var defaultSection: some View {
        HStack(spacing: 11) {
            Image(systemName: "arrow.counterclockwise")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(HarborColor.secondary)
                .frame(width: 30, height: 30)
                .background(Circle().fill(HarborColor.ink.opacity(0.05)))
            VStack(alignment: .leading, spacing: 2) {
                Text("恢复默认外观").font(.system(size: 11, weight: .medium))
                    .foregroundStyle(HarborColor.ink)
                Text("港湾蓝 · 每台设备一行 · 无应用内壁纸").font(.system(size: 9))
                    .foregroundStyle(HarborColor.tertiary)
            }
            Spacer()
            Button("恢复") {
                appearance.select(.harbor)
                appearance.setLayout(.list)
                appearance.clearBackground()
                appearance.setBackgroundBlur(0)
                appearance.setBackgroundDim(0.30)
            }
            .buttonStyle(HarborGlassButtonStyle(height: 26))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .harborCard(radius: 14)
    }

    private var aboutThemeSection: some View {
        HStack(spacing: 11) {
            HarborAppMark(size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text("主题与布局会即时保存").font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(HarborColor.ink)
                Text("低电仍用琥珀、严重低电仍用红，主题不会覆盖电池警告。")
                    .font(.system(size: 9)).foregroundStyle(HarborColor.tertiary)
            }
            Spacer()
            Image(systemName: "checkmark.seal")
                .font(.system(size: 11))
                .foregroundStyle(appearance.palette.accent)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .harborCard(radius: 14)
    }
}

struct HarborThemeCard: View {
    let preset: ThemePreset
    let selected: Bool
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var palette: ThemePalette { preset.palette }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    Circle().fill(palette.accent).frame(width: 17, height: 17)
                        .shadow(color: palette.accent.opacity(0.42), radius: 4)
                    Text(preset.name).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(HarborColor.ink)
                    Spacer(minLength: 2)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11)).foregroundStyle(palette.accent)
                    }
                }
                HStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(palette.tintedSurface(for: scheme))
                        .frame(width: 24, height: 24)
                        .overlay(Image(systemName: "computermouse")
                            .font(.system(size: 11)).foregroundStyle(palette.accent))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("84%").font(.system(size: 13, weight: .bold).monospacedDigit())
                            .foregroundStyle(palette.textColor(for: scheme))
                        HarborLevelBar(percent: 84, color: palette.accent, height: 3, width: 44)
                    }
                    Spacer(minLength: 2)
                    miniToggle
                }
                Text("电量 · 图标 · 关键开关")
                    .font(.system(size: 8)).foregroundStyle(HarborColor.tertiary).lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .harborCard(radius: 14)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? palette.accent.opacity(0.65) : .clear,
                              lineWidth: selected ? 1.5 : 1))
            .shadow(color: selected ? palette.accent.opacity(0.14) : .clear,
                    radius: selected ? 9 : 4, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(preset.name)主题")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var miniToggle: some View {
        Capsule()
            .fill(palette.accent)
            .frame(width: 28, height: 16)
            .overlay(alignment: .trailing) {
                Circle().fill(.white).frame(width: 12, height: 12).padding(.trailing, 2)
            }
    }
}

struct HarborGroupingOption: View {
    let option: DeviceGrouping
    let selected: Bool
    let palette: ThemePalette
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var chips: [String] {
        option == .connection ? ["2.4G", "蓝牙", "显示器"] : ["鼠标", "键盘", "耳机", "手柄"]
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: option.symbol)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(selected ? palette.accent : HarborColor.secondary)
                    Text(option.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(HarborColor.ink)
                    Spacer(minLength: 4)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(palette.accent)
                    }
                }
                Text(option.detail)
                    .font(.system(size: 9))
                    .foregroundStyle(HarborColor.tertiary)
                HStack(spacing: 4) {
                    ForEach(chips, id: \.self) { chip in
                        Text(chip)
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(HarborColor.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Capsule().fill(HarborColor.canvas))
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .harborCard(radius: 14)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? palette.accent.opacity(0.55) : .clear,
                              lineWidth: selected ? 1.5 : 1))
            .shadow(color: selected ? palette.accent.opacity(0.10) : .clear, radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

struct HarborLayoutOption: View {
    let layout: DeviceLayout
    let selected: Bool
    let palette: ThemePalette
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                preview
                    .frame(width: 120, height: 62)
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(HarborColor.canvas))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(HarborColor.hairline, lineWidth: 1))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(layout == .list ? "一行一台设备" : "一台设备一张卡片")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(HarborColor.ink)
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 10)).foregroundStyle(palette.accent)
                        }
                    }
                    Text(layout == .list ? "信息密度高，适合快速扫读" : "信息更清晰，适合一眼看清状态")
                        .font(.system(size: 9)).foregroundStyle(HarborColor.tertiary)
                }
                Spacer()
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .harborCard(radius: 14)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? palette.accent.opacity(0.55) : .clear,
                              lineWidth: selected ? 1.5 : 1))
            .shadow(color: selected ? palette.accent.opacity(0.10) : .clear, radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    @ViewBuilder
    private var preview: some View {
        if layout == .list {
            VStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(palette.tintedSurface(for: scheme))
                            .frame(width: 15, height: 15)
                        Capsule().fill(HarborColor.ink.opacity(0.10)).frame(width: 62, height: 4)
                        Spacer()
                        Capsule().fill(index == 1 ? palette.accent.opacity(0.4) : palette.accent)
                            .frame(width: 18, height: 4)
                    }
                }
            }
        } else {
            HStack(spacing: 5) {
                ForEach(0..<2, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 4).fill(palette.tintedSurface(for: scheme))
                                .frame(width: 12, height: 12)
                            Spacer()
                            Capsule().fill(palette.accent).frame(width: 16, height: 4)
                        }
                        Capsule().fill(HarborColor.ink.opacity(0.10)).frame(height: 3)
                    }
                    .padding(5)
                    .background(RoundedRectangle(cornerRadius: 6).fill(HarborColor.surface))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(HarborColor.hairline, lineWidth: 0.5))
                }
            }
        }
    }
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
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                HarborPageHeader("通用设置", "后台刷新、启动与权限") {
                    HarborRefreshButton(store: store)
                }
                HarborPermissionBanner(store: store, palette: appearance.palette)

                HarborSectionHeader("侧栏分组")
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 10) {
                        ForEach(DeviceGrouping.allCases) { option in
                            HarborGroupingOption(option: option,
                                                 selected: appearance.grouping == option,
                                                 palette: appearance.palette) {
                                appearance.setGrouping(option)
                            }
                        }
                    }
                    Text("只显示当前存在的分组，并按设备数量从多到少排列；空的品类不会出现在侧栏。")
                        .font(.system(size: 9))
                        .foregroundStyle(HarborColor.tertiary)
                }

                HarborSectionHeader("菜单栏面板")
                VStack(spacing: 0) {
                    HarborSettingRow(title: "充电提醒阈值",
                                     detail: "电量低于该值的设备计入面板的「需要充电」") {
                        Picker("", selection: Binding(get: { store.chargeReminderThreshold },
                                                      set: { store.setChargeReminderThreshold($0) })) {
                            ForEach([10, 15, 20, 25, 30], id: \.self) { value in
                                Text("\(value)%").tag(value)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 92)
                    }
                    HarborSettingDivider()
                    HarborSettingRow(title: "面板显示范围",
                                     detail: "只影响面板列表；在线/总数与充电提醒仍按全部设备统计") {
                        Picker("", selection: Binding(get: { store.panelScope },
                                                      set: { store.setPanelScope($0) })) {
                            ForEach(PanelDeviceScope.allCases) { scope in
                                Text(scope.title).tag(scope)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 150)
                    }
                }
                .harborCard(radius: 15)

                HarborSectionHeader("刷新与启动")
                VStack(spacing: 0) {
                    HarborSettingRow(title: "自动更新周期",
                                     detail: "后台按此周期重新查询电量") {
                        Picker("", selection: Binding(get: { store.reportInterval },
                                                      set: { store.setInterval($0) })) {
                            ForEach(intervals, id: \.1) { item in
                                Text(item.0).tag(item.1)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 132)
                    }
                    HarborSettingDivider()
                    HarborSettingRow(title: "登录时启动",
                                     detail: store.autoStartNeedsApproval
                                     ? "需要在系统设置的登录项中批准"
                                     : "登录 macOS 后自动运行 BatteryHarbor") {
                        HarborSwitch(isOn: Binding(get: { store.autoStart },
                                                   set: { store.setAutoStart($0) }),
                                     tint: appearance.palette.accent, label: "登录时启动")
                    }
                    HarborSettingDivider()
                    HarborSettingRow(title: "登录项",
                                     detail: "打开系统设置管理 BatteryHarbor 的开机启动") {
                        Button("打开…") { store.openLoginItems() }
                            .buttonStyle(HarborGlassButtonStyle(height: 26))
                    }
                }
                .harborCard(radius: 15)

                HarborSectionHeader("权限")
                VStack(spacing: 0) {
                    HarborSettingRow(title: "输入监控",
                                     detail: "读取 2.4G 接收器电量所必需") {
                        inputPermissionState
                    }
                    HarborSettingDivider()
                    HarborSettingRow(title: "辅助功能 / 设备控制",
                                     detail: "接管显示器媒体键与外接亮度同步") {
                        mediaPermissionState
                    }
                    HarborSettingDivider()
                    HarborSettingRow(title: "重新请求权限",
                                     detail: "同时弹出输入监控、辅助功能与设备控制授权") {
                        Button("请求…") {
                            store.requestPermissions()
                        }
                        .buttonStyle(HarborGlassButtonStyle(height: 26))
                    }
                }
                .harborCard(radius: 15)

                HarborSectionHeader("关于")
                HarborAboutVersionCard(palette: appearance.palette)

                HarborGitHubCard(palette: appearance.palette)
            }
            .padding(.horizontal, 26)
            .padding(.top, 18)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
    }

    private var inputPermissionState: some View {
        let tint: Color = store.inputAccess == 0 ? .harborGreen : .harborAmber
        let text = store.inputAccess == 0 ? "已授权" : (store.inputAccess == 1 ? "被拒绝" : "未确定")
        return statusChip(text, tint: tint)
    }

    private var mediaPermissionState: some View {
        statusChip(store.mediaKeysAuthorized ? "已授权" : "未授权",
                   tint: store.mediaKeysAuthorized ? .harborGreen : .harborAmber)
    }

    private func statusChip(_ text: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(tint).frame(width: 5, height: 5)
            Text(text).font(.system(size: 9.5, weight: .medium)).foregroundStyle(tint)
        }
    }
}

struct HarborAboutVersionCard: View {
    let palette: ThemePalette
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 12) {
            HarborAppMark(size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text("BatteryHarbor \(harborAppVersion) preview")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(HarborColor.ink)
                Text("本地优先 · 无账号 · 无遥测 · 所有读数只留在这台 Mac")
                    .font(.system(size: 9)).foregroundStyle(HarborColor.tertiary)
            }
            Spacer()
            HStack(spacing: 5) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 9))
                Text("本地")
                    .font(.system(size: 8.5, weight: .medium))
            }
            .foregroundStyle(palette.textColor(for: scheme))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(palette.tintedSurface(for: scheme)))
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .harborCard(radius: 15)
    }
}

/// Where the project lives. Kept in one place so the About card, the help text and
/// the copy action can never drift apart.
enum HarborProject {
    static let repoOwner = "caigg188"
    static let repoName = "batteryharbor"
    static let repoURL = URL(string: "https://github.com/\(repoOwner)/\(repoName)")!
}

/// The GitHub entry in About: the Octocat sits in an app-icon tile so it lines up with
/// the version card above, the title reads as an `owner / repo` breadcrumb, and the only
/// affordance is one outlined "打开" capsule.
struct HarborGitHubCard: View {
    let palette: ThemePalette
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button {
            NSWorkspace.shared.open(HarborProject.repoURL)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(scheme == .dark ? Color.white.opacity(0.10) : HarborColor.surfaceSubtle)
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(HarborColor.hairline, lineWidth: 1)
                    // GitHub's brand rules keep the mark a single flat colour, so it is
                    // never tinted with the accent — the colour lives in the tile instead.
                    GitHubMark()
                        .fill(HarborColor.ink)
                        .frame(width: 20, height: 20)
                }
                .frame(width: 36, height: 36)
                .shadow(color: .black.opacity(0.10), radius: 5, y: 1)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 3) {
                        Text(HarborProject.repoOwner)
                            .font(.system(size: 11.5))
                            .foregroundStyle(HarborColor.secondary)
                        Text("/")
                            .font(.system(size: 11.5))
                            .foregroundStyle(HarborColor.tertiary.opacity(0.6))
                        Text(HarborProject.repoName)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(HarborColor.ink)
                    }
                    Text("源码、更新日志与已知问题")
                        .font(.system(size: 9))
                        .foregroundStyle(HarborColor.secondary)
                }
                Spacer(minLength: 10)
                HStack(spacing: 5) {
                    Text("打开")
                    Image(systemName: "arrow.up.right").font(.system(size: 8, weight: .bold))
                }
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(palette.textColor(for: scheme))
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Capsule().fill(palette.tintedSurface(for: scheme)))
                .overlay(Capsule().strokeBorder(palette.accent.opacity(scheme == .dark ? 0.30 : 0.16),
                                                lineWidth: 1))
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .harborCard(radius: 15)
        .help("在浏览器中打开 github.com/\(HarborProject.repoOwner)/\(HarborProject.repoName)")
        .accessibilityLabel("GitHub 仓库")
        .accessibilityValue("\(HarborProject.repoOwner) / \(HarborProject.repoName)")
        .contextMenu {
            Button("复制仓库地址") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(HarborProject.repoURL.absoluteString, forType: .string)
            }
        }
    }
}

struct HarborSettingRow<Trailing: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var trailing: () -> Trailing

    init(title: String, detail: String, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.detail = detail
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(HarborColor.ink)
                Text(detail).font(.system(size: 9)).foregroundStyle(HarborColor.tertiary)
                    .lineLimit(2)
            }
            Spacer(minLength: 10)
            trailing()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
    }
}

struct HarborSettingDivider: View {
    var body: some View {
        Divider().overlay(HarborColor.hairline).padding(.leading, 14)
    }
}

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
            Circle()
                .fill(active
                      ? AnyShapeStyle(color)
                      : AnyShapeStyle(LinearGradient(colors: [.red, .orange, .yellow, .green,
                                                              .blue, .purple, .red],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing)))
                .frame(width: 18, height: 18)
                .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5))
                .overlay(Circle().strokeBorder(.black.opacity(0.10), lineWidth: 0.5))
                .shadow(color: target.opacity(active ? 0.4 : 0.18), radius: 3)
        }
        .buttonStyle(.plain)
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
