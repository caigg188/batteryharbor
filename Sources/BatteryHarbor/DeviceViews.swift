import SwiftUI
import BatteryHarborCore

private func levelTint(_ device: UIDevice, _ palette: ThemePalette) -> Color {
    HarborColor.battery(percent: device.percent)
}

struct HarborAppMark: View {
    var size: CGFloat = 34

    private static let icon: NSImage? = {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: url) { return image }
        #if DEBUG
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        if let image = NSImage(contentsOf: root.appendingPathComponent("Assets/AppIcon.icns")) {
            return image
        }
        #endif
        return nil
    }()

    var body: some View {
        if let image = Self.icon {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Color(hex: 0x0B1220))
                .overlay(Image(systemName: "battery.75percent")
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(Color(hex: 0x6E9BFF)))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Hero

struct HarborTideRailHero: View {
    @ObservedObject var store: DeviceStore
    let palette: ThemePalette
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var hoveredIndex: Int?

    private var orderedDevices: [UIDevice] {
        store.wireless + store.bluetooth + store.displays
    }
    private var percents: [Int] { store.all.compactMap(\.percent) }
    private var average: Int {
        percents.isEmpty ? 0 : percents.reduce(0, +) / percents.count
    }
    private var lowest: Int? { percents.min() }
    private var averageTint: Color {
        store.all.isEmpty ? .secondary : HarborColor.battery(percent: average)
    }
    private var statusText: String {
        if store.all.isEmpty { return "等待设备" }
        if store.needsReadAuthorization || store.needsShortcutAuthorization { return "有设备需要授权" }
        if let lowest, lowest <= 20 { return "有设备电量偏低" }
        return "全部设备状态良好"
    }
    private var statusTint: Color {
        if store.all.isEmpty { return .secondary }
        if store.needsReadAuthorization || store.needsShortcutAuthorization { return .harborAmberText }
        if let lowest, lowest <= 20 { return .harborAmberText }
        return .harborGreen
    }
    private var breakdown: String {
        "\(store.wireless.count) 台 2.4G · \(store.bluetooth.count) 台蓝牙 · \(store.displays.count) 台显示器"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text("\(average)")
                        .font(.system(size: 34, weight: .semibold).monospacedDigit())
                        .tracking(-1.2)
                        .foregroundStyle(averageTint)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                    Text("%")
                        .font(.system(size: 15, weight: .semibold).monospacedDigit())
                        .foregroundStyle(averageTint.opacity(0.82))
                        .baselineOffset(8)
                }
                Text("平均电量")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(HarborColor.secondary)
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Circle().fill(statusTint).frame(width: 5.5, height: 5.5)
                        .shadow(color: statusTint.opacity(0.45), radius: 3)
                    Text(statusText)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(statusTint)
                    Text("\(store.all.count) 台设备")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(HarborColor.tertiary)
                }
            }

            GeometryReader { geo in
                let items = orderedDevices
                let gap: CGFloat = 2
                let count = max(1, items.count)
                let width = max(2, (geo.size.width - gap * CGFloat(count - 1)) / CGFloat(count))
                HStack(spacing: gap) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, device in
                        railSegment(device, index: index, width: width)
                    }
                }
            }
            .frame(height: 22)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    if let hoveredIndex, orderedDevices.indices.contains(hoveredIndex) {
                        hoverBadge(orderedDevices[hoveredIndex])
                            .frame(width: 188)
                            .offset(x: tooltipX(index: hoveredIndex,
                                                 width: geo.size.width,
                                                 count: orderedDevices.count))
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .scale(scale: 0.95, anchor: .bottomLeading)),
                                removal: .opacity
                            ))
                    } else {
                        bottomLegend
                            .transition(.opacity)
                    }
                }
            }
            .frame(height: 32)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .harborGlass(radius: 20, tint: .white, tintOpacity: 0.44, shadow: 0.10)
        .animation(reduceMotion ? nil : HarborMotion.hover, value: hoveredIndex)
        .accessibilityElement(children: .combine)
    }

    private var bottomLegend: some View {
        HStack(spacing: 8) {
            legend("最低 \(lowest.map { "\($0)%" } ?? "—")",
                   tint: HarborColor.battery(percent: lowest))
            legendDot
            legend("系统映射 \(store.mappedCount) 台", tint: palette.accent)
            legendDot
            Text(breakdown)
                .font(.system(size: 10))
                .foregroundStyle(HarborColor.tertiary)
            Spacer(minLength: 0)
            Text("悬停查看设备")
                .font(.system(size: 9.5))
                .foregroundStyle(HarborColor.tertiary.opacity(0.78))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func railSegment(_ device: UIDevice, index: Int, width: CGFloat) -> some View {
        // Every segment is fully filled; color is the reading. The rail is a status
        // constellation, not a set of progress tracks, so no grey remainder is shown.
        let tint = device.percent.map { HarborColor.battery(percent: $0) }
            ?? (device.kind == .display ? Color(hex: 0x8554F6) : HarborColor.tertiary.opacity(0.55))
        let hovered = hoveredIndex == index
        return ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(LinearGradient(colors: [tint.opacity(hovered ? 0.88 : 0.68), tint],
                                     startPoint: .leading, endPoint: .trailing))
                .frame(width: width, height: hovered ? 10 : 7)
                .shadow(color: tint.opacity(hovered ? 0.42 : 0), radius: hovered ? 5 : 0, y: 1)
        }
        .frame(width: width, height: 22, alignment: .bottom)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                hoveredIndex = index
            } else if hoveredIndex == index {
                hoveredIndex = nil
            }
        }
        .accessibilityElement()
        .accessibilityLabel(device.name)
        .accessibilityValue(device.percent.map { "\($0)%" } ?? "亮度 \(Int(device.brightness ?? 0))%")
    }

    private func hoverBadge(_ device: UIDevice) -> some View {
        let tint = device.percent.map { HarborColor.battery(percent: $0) }
            ?? HarborColor.tertiary.opacity(0.65)
        return HStack(spacing: 7) {
            ZStack {
                Circle().fill(tint.opacity(0.14)).frame(width: 22, height: 22)
                DeviceGlyph(device: device, size: 11, tint: tint)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(HarborColor.ink)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(device.percent.map { "\($0)%" }
                         ?? device.brightness.map { "亮度 \(Int($0))%" } ?? "—")
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .tracking(-0.3)
                        .foregroundStyle(tint)
                    Text(DeviceCategoryCatalog.title(device.category))
                        .font(.system(size: 9.5))
                        .foregroundStyle(HarborColor.tertiary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(width: 188, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(HarborColor.surface.opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(HarborColor.hairline, lineWidth: 1))
        .overlay(alignment: .top) {
            HarborTooltipCaret()
                .fill(HarborColor.surface.opacity(0.96))
                .frame(width: 9, height: 5)
                .offset(y: -4)
        }
        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
    }

    private func tooltipX(index: Int, width: CGFloat, count: Int) -> CGFloat {
        let gap: CGFloat = 2
        let segmentWidth = (width - gap * CGFloat(max(count - 1, 0))) / CGFloat(max(count, 1))
        let center = CGFloat(index) * (segmentWidth + gap) + segmentWidth / 2
        let tooltipWidth: CGFloat = 188
        return min(max(0, center - tooltipWidth / 2), max(0, width - tooltipWidth))
    }

    private var legendDot: some View {
        Circle().fill(HarborColor.tertiary.opacity(0.42)).frame(width: 2, height: 2)
    }

    private func legend(_ text: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(tint).frame(width: 4, height: 4)
            Text(text).font(.system(size: 10)).foregroundStyle(HarborColor.tertiary)
        }
    }
}

private struct HarborTooltipCaret: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

struct HarborHeroCard: View {
    @ObservedObject var store: DeviceStore
    let palette: ThemePalette
    @State private var hoveredIndex: Int?

    var body: some View {
        HarborTideRailHero(store: store, palette: palette, hoveredIndex: $hoveredIndex)
    }
}

// MARK: - Display

struct HarborDisplayCard: View {
    @ObservedObject var store: DeviceStore
    let device: UIDevice
    let palette: ThemePalette
    var compact = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if compact {
                VStack(alignment: .leading, spacing: 7) {
                    displayIdentity(size: 28, nameSize: 10.5)
                    VStack(spacing: 5) {
                        slider("sun.max", value: device.brightness, enabled: device.brightnessEnabled, code: 0x10)
                        slider("speaker.wave.2", value: device.volume, enabled: device.volumeEnabled, code: 0x62)
                    }
                    .padding(.leading, 1)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .harborCard(radius: 13)
            } else {
                HStack(spacing: 15) {
                    HarborIconTile(device: device, size: 42, tint: palette.accent)
                    VStack(alignment: .leading, spacing: 2.5) {
                        Text(device.name).font(HarborType.rowTitleSemibold)
                            .foregroundStyle(HarborColor.ink).lineLimit(1)
                        HStack(spacing: 4) {
                            Circle().fill(device.connected ? Color.harborGreen : Color.secondary)
                                .frame(width: 4.5, height: 4.5)
                            Text(device.scanning ? "正在读取显示器…"
                                 : (device.connected ? "已连接 · DDC 硬件控制" : "显示器未连接"))
                                .font(.system(size: 11)).foregroundStyle(HarborColor.secondary)
                                .lineLimit(1)
                        }
                        Text("亮度与音量通过 DDC/CI 直接控制")
                            .font(HarborType.caption).foregroundStyle(HarborColor.tertiary).lineLimit(1)
                    }
                    Spacer(minLength: 12)
                    VStack(spacing: 8) {
                        slider("sun.max", value: device.brightness, enabled: device.brightnessEnabled, code: 0x10, width: 150)
                        slider("speaker.wave.2", value: device.volume, enabled: device.volumeEnabled, code: 0x62, width: 150)
                    }
                    VStack(spacing: 2) {
                        HarborSwitch(isOn: Binding(get: { device.mapped },
                                                   set: { store.setMapping($0, for: device) }),
                                     tint: palette.accent, label: "媒体键")
                        Text("媒体键").font(.system(size: 9.5)).foregroundStyle(HarborColor.tertiary)
                    }
                    .frame(width: 42)
                    .help("开启后媒体键与内建亮度变化会同步到这台显示器")
                    Button { store.refresh(device) } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 11))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(HarborColor.secondary)
                    .help("重新发现显示器并读取亮度、音量")
                }
                .padding(.horizontal, 16).padding(.vertical, 14)
                .harborCard()
            }
        }
    }

    private func displayIdentity(size: CGFloat, nameSize: CGFloat) -> some View {
        HStack(spacing: 8) {
            HarborIconTile(device: device, size: size, tint: palette.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name).font(.system(size: nameSize, weight: .semibold))
                    .foregroundStyle(HarborColor.ink).lineLimit(1)
                HStack(spacing: 4) {
                    Circle().fill(device.connected ? Color.harborGreen : Color.secondary)
                        .frame(width: 4, height: 4)
                    Text(device.scanning ? "正在读取…" : (device.connected ? "DDC 已读取" : "未连接"))
                        .font(.system(size: 10)).foregroundStyle(HarborColor.secondary)
                }
            }
            Spacer(minLength: 4)
        }
    }

    private func slider(_ symbol: String, value: Double?, enabled: Bool, code: UInt8,
                        width: CGFloat? = nil) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(HarborColor.secondary)
                .frame(width: 13)
            HarborSlider(value: Binding(get: { value ?? 0 },
                                        set: { store.setDisplay(device, code: code, percent: $0) }),
                         tint: palette.accent, enabled: enabled,
                         label: symbol == "sun.max" ? "显示器亮度" : "显示器音量")
                .frame(width: width)
            Text(enabled ? String(format: "%.0f%%", value ?? 0) : "—")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(enabled ? HarborColor.secondary : HarborColor.tertiary)
                .frame(width: 30, alignment: .trailing)
        }
        .help(symbol == "sun.max" ? "显示器亮度" : "显示器音量")
    }
}

// MARK: - Device row / card

/// How a row exposes "publish this device's battery to macOS".
///
/// A mapping switch sitting in every row reads as a second, unexplained control: it is a
/// preference, not a per-device reading. Three ways to keep the ability without the clutter.
enum MappingAffordance: String, CaseIterable, Identifiable {
    /// A: the switch becomes a state badge, the action moves to the context menu.
    case menu
    /// B: a single icon toggle in the same column, no label.
    case icon
    /// C: a trailing action cluster (mapping chip, refresh, menu) that lights up on hover.
    case actions

    var id: String { rawValue }

    var title: String {
        switch self {
        case .menu: return "状态徽标 + 右键菜单"
        case .icon: return "单图标开关"
        case .actions: return "行尾操作区"
        }
    }

    var detail: String {
        switch self {
        case .menu: return "行内只显示是否已映射，切换放进右键菜单"
        case .icon: return "保留原位，用一枚图标代替开关和文字"
        case .actions: return "映射、刷新、更多收进行尾的一组按钮"
        }
    }
}

/// The mapping state, drawn as a badge. Deliberately not a switch: nothing in a device row
/// should look like a settings control when it is really a state.
struct HarborMappingBadge: View {
    let mapped: Bool
    var interactive = false
    var action: (() -> Void)?

    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tint = mapped ? Color.harborGreen : HarborColor.tertiary
        Group {
            if interactive {
                Button { action?() } label: { glyph(tint) }
                    .buttonStyle(.plain)
                    .onHover { hover = $0 }
                    .help(mapped ? "已映射到系统电量，点击取消" : "映射到系统电量，让菜单栏与系统电池组件读到它")
            } else {
                glyph(tint)
                    .help(mapped ? "已映射到系统电量 · 右键可取消" : "未映射 · 右键可映射")
            }
        }
        .accessibilityElement()
        .accessibilityLabel("映射到系统电量")
        .accessibilityValue(mapped ? "开" : "关")
        .accessibilityAddTraits(interactive ? .isButton : [])
    }

    private func glyph(_ tint: Color) -> some View {
        // A: a bare state mark (no container, dim when off).
        // B: a real control, so it gets a container and full-strength ink when off.
        Image(systemName: mapped ? "battery.100percent.bolt" : "battery.0percent")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(mapped ? tint
                                   : (interactive ? HarborColor.tertiary : HarborColor.tertiary.opacity(0.30)))
            .frame(width: interactive ? 26 : 20, height: 20)
            .background {
                if interactive {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(mapped ? tint.opacity(0.14)
                                     : HarborColor.ink.opacity(hover ? 0.07 : 0.035))
                }
            }
            .overlay {
                if interactive {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(mapped ? tint.opacity(0.32) : HarborColor.hairline, lineWidth: 1)
                }
            }
            .animation(reduceMotion ? nil : HarborMotion.hover, value: hover)
    }
}

/// A tiny borderless action used inside a device row (refresh, more).
struct HarborRowActionButton: View {
    let symbol: String
    let help: String
    var enabled = true
    var action: () -> Void

    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(hover && enabled ? HarborColor.ink : HarborColor.tertiary)
                .frame(width: 22, height: 22)
                .background {
                    if hover && enabled {
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .fill(HarborColor.ink.opacity(0.06))
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.38)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The mapping toggle in option C: a small chip that reads as an action, not a setting.
struct HarborMappingChip: View {
    let mapped: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: mapped ? "battery.100percent.bolt" : "battery.0percent")
                    .font(.system(size: 9.5, weight: .semibold))
                Text("映射").font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(mapped ? Color.harborGreen : HarborColor.secondary)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(Capsule().fill(mapped ? Color.harborGreen.opacity(0.12)
                                              : HarborColor.ink.opacity(0.05)))
            .overlay(Capsule().strokeBorder(mapped ? Color.harborGreen.opacity(0.28)
                                                   : HarborColor.hairline, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(mapped ? "已映射到系统电量，点击取消" : "映射到系统电量")
        .accessibilityLabel("映射到系统电量")
        .accessibilityValue(mapped ? "开" : "关")
    }
}

struct HarborDeviceRow: View {
    @ObservedObject var store: DeviceStore
    let device: UIDevice
    let palette: ThemePalette
    var showMapping = true
    var mapping: MappingAffordance = .menu
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hover = false
    @State private var renaming = false
    @State private var deleting = false
    @State private var draftName = ""
    @Environment(\.colorScheme) private var scheme

    private var tint: Color { levelTint(device, palette) }
    private var canMap: Bool { showMapping && device.selectable && !device.isBluetooth }
    private var offline: (status: String, detail: String, compact: String)? {
        DeviceOrder.offlineState(device)
    }

    var body: some View {
        HStack(spacing: 12) {
            HarborIconTile(device: device, size: 36,
                           tint: device.connected ? palette.accent : HarborColor.secondary)
            VStack(alignment: .leading, spacing: 2.5) {
                Text(device.name).font(HarborType.rowTitleSemibold)
                    .foregroundStyle(HarborColor.ink).lineLimit(1)
                Text(offline?.status ?? (device.batteryDetail != nil
                                         ? (device.connected ? "系统蓝牙 · 已连接" : "系统蓝牙 · 未连接")
                                         : (device.status.isEmpty ? (device.connected ? "已连接" : "未连接") : device.status)))
                    .font(.system(size: 11, weight: offline == nil ? .regular : .medium))
                    .foregroundStyle(offline == nil ? HarborColor.secondary : Color.harborAmberText)
                    .lineLimit(1)
                if let offline {
                    Text(offline.detail).font(HarborType.caption)
                        .foregroundStyle(HarborColor.tertiary).lineLimit(1)
                } else if let detail = device.batteryDetail {
                    Text(detail).font(HarborType.caption)
                        .foregroundStyle(HarborColor.tertiary).lineLimit(1)
                } else if !device.status.contains("上次读取") && !device.status.contains("更新于") {
                    Text(device.caption).font(HarborType.caption)
                        .foregroundStyle(HarborColor.tertiary).lineLimit(1)
                }
            }
            Spacer(minLength: 10)
            VStack(alignment: .trailing, spacing: 4) {
                Text(device.percent.map { "\($0)%" } ?? "—")
                    .font(.system(size: 20, weight: .bold).monospacedDigit())
                    .foregroundStyle(tint)
                    .contentTransition(reduceMotion ? .identity : .numericText())
                HStack(spacing: 5) {
                    if let charge = device.chargeIndicator {
                        HarborChargeBolt(charge: charge, size: 11)
                    }
                    HarborLevelBar(percent: device.percent, color: tint, height: 3, width: 64)
                }
            }
            trailingControls
        }
        .padding(.horizontal, 14)
        .frame(height: 68)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.accent.opacity(hover ? 0.045 : 0))
                .padding(.horizontal, 4)
        }
        .onHover { hover = $0 }
        .contextMenu {
            Button {
                draftName = device.name
                renaming = true
            } label: { Label("重命名…", systemImage: "pencil") }
            Button { store.refresh(device) } label: { Label("重新读取", systemImage: "arrow.clockwise") }
            if canMap {
                Divider()
                Toggle(isOn: Binding(get: { device.mapped },
                                     set: { store.setMapping($0, for: device) })) {
                    Text("映射到系统电量")
                }
            }
            Divider()
            Button(role: .destructive) { deleting = true } label: { Label("删除设备", systemImage: "trash") }
        }
        .sheet(isPresented: $renaming) {
            RenameDeviceSheet(store: store, device: device, palette: palette)
        }
        .confirmationDialog("删除“\(device.name)”？", isPresented: $deleting, titleVisibility: .visible) {
            Button("删除设备", role: .destructive) { store.deleteDevice(device) }
            Button("取消", role: .cancel) {}
        } message: {
            Text(device.isLive
                 ? "删除后可以在页面右上角用「重新扫描」找回。"
                 : "该设备当前未连接，重新扫描不会添加；如果它以后重新连接，会自动出现。")
        }
    }

    @ViewBuilder
    private var trailingControls: some View {
        switch mapping {
        case .menu:
            if canMap {
                HarborMappingBadge(mapped: device.mapped)
            }
            if !device.isBluetooth {
                HarborRowActionButton(symbol: "arrow.clockwise", help: "刷新此设备电量",
                                      enabled: device.connected) { store.refresh(device) }
            }
        case .icon:
            if canMap {
                HarborMappingBadge(mapped: device.mapped, interactive: true) {
                    store.setMapping(!device.mapped, for: device)
                }
            }
            if !device.isBluetooth {
                HarborRowActionButton(symbol: "arrow.clockwise", help: "刷新此设备电量",
                                      enabled: device.connected) { store.refresh(device) }
            }
        case .actions:
            HStack(spacing: 6) {
                if canMap {
                    HarborMappingChip(mapped: device.mapped) {
                        store.setMapping(!device.mapped, for: device)
                    }
                }
                if !device.isBluetooth {
                    HarborRowActionButton(symbol: "arrow.clockwise", help: "刷新此设备电量",
                                          enabled: device.connected) { store.refresh(device) }
                }
            }
            .opacity(hover ? 1 : 0.62)
            .animation(reduceMotion ? nil : HarborMotion.hover, value: hover)
        }
    }
}

struct HarborDeviceCard: View {
    @ObservedObject var store: DeviceStore
    let device: UIDevice
    let palette: ThemePalette
    var showMapping = true
    var mapping: MappingAffordance = .menu
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var renaming = false
    @State private var deleting = false
    @State private var draftName = ""
    @State private var hover = false

    private var tint: Color { levelTint(device, palette) }
    private var canMap: Bool { showMapping && device.selectable && !device.isBluetooth }
    private var offline: (status: String, detail: String, compact: String)? {
        DeviceOrder.offlineState(device)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 9) {
                HarborIconTile(device: device, size: 32,
                               tint: device.connected ? palette.accent : HarborColor.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.name).font(HarborType.rowTitleSemibold)
                        .foregroundStyle(HarborColor.ink).lineLimit(1)
                    Text(offline?.status ?? (device.batteryDetail != nil
                                             ? (device.connected ? "系统蓝牙 · 已连接" : "系统蓝牙 · 未连接")
                                             : (device.status.isEmpty ? (device.connected ? "已连接" : "未连接") : device.status)))
                        .font(.system(size: 11, weight: offline == nil ? .regular : .medium))
                        .foregroundStyle(offline == nil ? HarborColor.tertiary : Color.harborAmberText)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(device.percent.map { "\($0)%" } ?? "—")
                    .font(.system(size: 23, weight: .bold).monospacedDigit())
                    .foregroundStyle(tint)
                    .contentTransition(reduceMotion ? .identity : .numericText())
            }
            HStack(spacing: 5) {
                if let charge = device.chargeIndicator {
                    HarborChargeBolt(charge: charge, size: 12)
                }
                HarborLevelBar(percent: device.percent, color: tint, height: 3)
            }
            HStack(spacing: 6) {
                Text(device.batteryDetail ?? offline?.compact ?? device.caption)
                    .font(HarborType.caption)
                    .foregroundStyle(offline == nil ? HarborColor.tertiary : Color.harborAmberText)
                    .lineLimit(1)
                Spacer(minLength: 6)
                cardControls
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .harborCard(radius: 15)
        .scaleEffect(hover ? 1.004 : 1)
        .animation(HarborMotion.hover, value: hover)
        .onHover { hover = $0 }
        .contextMenu {
            Button {
                draftName = device.name
                renaming = true
            } label: { Label("重命名…", systemImage: "pencil") }
            Button { store.refresh(device) } label: { Label("重新读取", systemImage: "arrow.clockwise") }
            if canMap {
                Divider()
                Toggle(isOn: Binding(get: { device.mapped },
                                     set: { store.setMapping($0, for: device) })) {
                    Text("映射到系统电量")
                }
            }
            Divider()
            Button(role: .destructive) { deleting = true } label: { Label("删除设备", systemImage: "trash") }
        }
        .sheet(isPresented: $renaming) {
            RenameDeviceSheet(store: store, device: device, palette: palette)
        }
        .confirmationDialog("删除“\(device.name)”？", isPresented: $deleting, titleVisibility: .visible) {
            Button("删除设备", role: .destructive) { store.deleteDevice(device) }
            Button("取消", role: .cancel) {}
        } message: {
            Text(device.isLive
                 ? "删除后可以在页面右上角用「重新扫描」找回。"
                 : "该设备当前未连接，重新扫描不会添加；如果它以后重新连接，会自动出现。")
        }
    }

    @ViewBuilder
    private var cardControls: some View {
        switch mapping {
        case .menu:
            if canMap { HarborMappingBadge(mapped: device.mapped) }
            if !device.isBluetooth {
                HarborRowActionButton(symbol: "arrow.clockwise", help: "刷新此设备电量",
                                      enabled: device.connected) { store.refresh(device) }
            }
        case .icon:
            if canMap {
                HarborMappingBadge(mapped: device.mapped, interactive: true) {
                    store.setMapping(!device.mapped, for: device)
                }
            }
            if !device.isBluetooth {
                HarborRowActionButton(symbol: "arrow.clockwise", help: "刷新此设备电量",
                                      enabled: device.connected) { store.refresh(device) }
            }
        case .actions:
            HStack(spacing: 6) {
                if canMap {
                    HarborMappingChip(mapped: device.mapped) {
                        store.setMapping(!device.mapped, for: device)
                    }
                }
                if !device.isBluetooth {
                    HarborRowActionButton(symbol: "arrow.clockwise", help: "刷新此设备电量",
                                          enabled: device.connected) { store.refresh(device) }
                }
            }
            .opacity(hover ? 1 : 0.62)
            .animation(reduceMotion ? nil : HarborMotion.hover, value: hover)
        }
    }
}

struct HarborDeviceCollection: View {
    @ObservedObject var store: DeviceStore
    let devices: [UIDevice]
    let palette: ThemePalette
    let layout: DeviceLayout
    var showMapping = true
    var mapping: MappingAffordance = .menu
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Offline devices always sit below the live ones inside the same section.
    private var ordered: [UIDevice] { DeviceOrder.sorted(devices) }

    private var columns: [GridItem] {
        if ordered.count == 1 {
            return [GridItem(.flexible())]
        }
        return [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
    }

    var body: some View {
        Group {
            if ordered.isEmpty {
                HarborEmptyState(symbol: "dot.radiowaves.left.and.right",
                                 title: "未发现设备",
                                 detail: "插入 2.4G 接收器或连接蓝牙键鼠后会自动出现")
            } else if layout == .list {
                VStack(spacing: 0) {
                    ForEach(Array(ordered.enumerated()), id: \.element.id) { index, device in
                        if index > 0 {
                            Divider().overlay(HarborColor.hairline).padding(.leading, 62)
                        }
                        HarborDeviceRow(store: store, device: device, palette: palette,
                                        showMapping: showMapping, mapping: mapping)
                            .staggeredRow(appeared: appeared, index: index)
                    }
                }
                .harborCard()
            } else {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(Array(ordered.enumerated()), id: \.element.id) { index, device in
                        HarborDeviceCard(store: store, device: device, palette: palette,
                                         showMapping: showMapping, mapping: mapping)
                            .staggeredRow(appeared: appeared, index: index)
                    }
                }
            }
        }
        .animation(HarborMotion.list, value: ordered.map(\.id))
        .animation(reduceMotion ? nil : HarborMotion.selection, value: layout)
        .onAppear { appeared = true }
    }
}

struct RenameDeviceSheet: View {
    @ObservedObject var store: DeviceStore
    let device: UIDevice
    let palette: ThemePalette
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @FocusState private var focused: Bool

    init(store: DeviceStore, device: UIDevice, palette: ThemePalette) {
        self.store = store
        self.device = device
        self.palette = palette
        _name = State(initialValue: device.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                HarborIconTile(device: device, size: 32, tint: palette.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("重命名设备").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(HarborColor.ink)
                    Text("只改显示名称，不影响设备识别、映射或电量读取。")
                        .font(HarborType.caption).foregroundStyle(HarborColor.tertiary)
                }
            }
            TextField("设备名称", text: $name)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
                .focused($focused)
            Text("留空保存会恢复设备原名。")
                .font(HarborType.caption).foregroundStyle(HarborColor.tertiary)
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(HarborGlassButtonStyle(height: 27))
                Button("保存") {
                    store.renameDevice(device, to: name)
                    dismiss()
                }
                .buttonStyle(HarborPrimaryButtonStyle(tint: palette.accent, height: 27))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { focused = true }
    }
}

struct HarborEmptyState: View {
    var symbol: String
    var title: String
    var detail: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(HarborColor.tertiary)
                .frame(width: 34, height: 34)
                .background(Circle().fill(HarborColor.ink.opacity(0.05)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(HarborType.rowTitleSemibold).foregroundStyle(HarborColor.ink)
                Text(detail).font(HarborType.rowDetail).foregroundStyle(HarborColor.tertiary)
            }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .harborCard()
    }
}

private struct HarborStaggeredRow: ViewModifier {
    let appeared: Bool
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 8)
                .animation(HarborMotion.selection.delay(Double(index) * 0.035), value: appeared)
        }
    }
}

private extension View {
    func staggeredRow(appeared: Bool, index: Int) -> some View {
        modifier(HarborStaggeredRow(appeared: appeared, index: index))
    }
}

// MARK: - Layout switcher

struct HarborLayoutSwitcher: View {
    @ObservedObject var appearance: AppearanceStore
    let palette: ThemePalette
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(DeviceLayout.allCases) { layout in
                Button {
                    appearance.setLayout(layout)
                } label: {
                    Image(systemName: layout.symbol)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(appearance.layout == layout ? palette.textColor(for: scheme)
                                                                     : HarborColor.tertiary)
                        .frame(width: 24, height: 20)
                        .background {
                            if appearance.layout == layout {
                                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    .fill(palette.tintedSurface(for: scheme))
                            }
                        }
                }
                .buttonStyle(.plain)
                .help(layout.detail)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous)
            .fill(HarborColor.surface.opacity(scheme == .dark ? 0.72 : 0.96)))
        .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous)
            .strokeBorder(HarborColor.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 5, y: 2)
    }
}