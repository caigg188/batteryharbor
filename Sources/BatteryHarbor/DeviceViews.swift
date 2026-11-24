import SwiftUI
import BatteryHarborCore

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

struct HarborHeroCard: View {
    @ObservedObject var store: DeviceStore
    let palette: ThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var coverage: BatteryCoverage { store.batteryCoverage }
    // The panel's configurable charge reminder does not change the overview.
    private var hasLowBattery: Bool { coverage.lowest.map { $0 < 20 } ?? false }
    private var includesApproximate: Bool {
        (store.wireless + store.bluetooth).contains { $0.approximate && $0.currentBatteryPercent != nil }
    }
    private var status: (text: String, tint: Color) {
        if coverage.readingCount == 0 { return ("暂无电量读数", HarborColor.secondary) }
        if coverage.isPartial {
            return ("部分读数 · \(coverage.readingCount)/\(coverage.deviceCount) 台", .harborAmberText)
        }
        if hasLowBattery { return ("有设备电量偏低", .harborAmberText) }
        return ("当前电量读数已就绪", .harborGreen)
    }

    private var breakdown: String {
        [(store.wireless.count, "2.4G"), (store.bluetooth.count, "蓝牙"), (store.displays.count, "显示器")]
            .compactMap { count, title in count > 0 ? "\(count) 台\(title)" : nil }
            .joined(separator: " · ")
    }

    var body: some View {
        let average = coverage.average
        let tint = average == nil ? HarborColor.secondary : HarborColor.battery(percent: average)
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    if includesApproximate {
                        Text("≈").font(.headline).foregroundStyle(tint)
                    }
                    Text(average.map { String($0) } ?? "—")
                        .font(.system(size: 34, weight: .semibold).monospacedDigit())
                        .tracking(-1.2)
                        .foregroundStyle(tint)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                    if average != nil {
                        Text("%")
                            .font(.system(size: 15, weight: .semibold).monospacedDigit())
                            .foregroundStyle(tint.opacity(0.82))
                            .baselineOffset(8)
                    }
                    Text("平均电量")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(HarborColor.secondary)
                        .padding(.leading, 7)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("平均电量")
                .accessibilityValue(average.map { "\(includesApproximate ? "约" : "")\($0)%" } ?? "暂无读数")
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Circle().fill(status.tint).frame(width: 5.5, height: 5.5)
                        .accessibilityHidden(true)
                    Text(status.text)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(status.tint)
                    Text("\(store.all.count) 台设备")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(HarborColor.secondary)
                }
                .accessibilityElement(children: .combine)
            }

            rail
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    legendStats
                    Spacer(minLength: 8)
                    statisticsNote
                }
                VStack(alignment: .leading, spacing: 4) {
                    legendStats
                    statisticsNote
                }
            }
            .frame(minHeight: 32, alignment: .topLeading)
            .padding(.top, 3)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .harborGlass(radius: 20, tint: .white, tintOpacity: 0.44, shadow: 0.10)
        .accessibilityElement(children: .contain)
    }

    private var rail: some View {
        let devices = store.wireless + store.bluetooth
        return HStack(spacing: 2) {
            if devices.isEmpty {
                railSegment(percent: nil)
            } else {
                ForEach(devices) { device in
                    railSegment(percent: device.currentBatteryPercent)
                        .help("\(device.name) · \(device.currentBatteryPercent.map { "\($0)%" } ?? "暂无当前读数")")
                }
            }
        }
        .frame(height: 22, alignment: .bottom)
        .accessibilityHidden(true) // The figures and device rows supply the same data without hover.
    }

    private func railSegment(percent: Int?) -> some View {
        let tint = percent.map { HarborColor.battery(percent: $0) } ?? HarborColor.hairlineStrong
        return RoundedRectangle(cornerRadius: 2.5, style: .continuous)
            .fill(LinearGradient(colors: [tint.opacity(0.72), tint], startPoint: .leading, endPoint: .trailing))
            .frame(height: 7)
            .frame(maxWidth: .infinity)
    }

    private var legendStats: some View {
        let lowest = coverage.lowest
        let mapped = store.mappedCount
        let prefix = includesApproximate ? "≈" : ""
        return HStack(spacing: 8) {
            legend("最低 \(lowest.map { "\(prefix)\($0)%" } ?? "—")", tint: HarborColor.battery(percent: lowest))
                .accessibilityLabel("最低电量 \(lowest.map { "\(includesApproximate ? "约" : "")\($0)%" } ?? "暂无读数")")
            legendDot
            legend("系统映射 \(mapped) 台", tint: mapped > 0 ? palette.accent : HarborColor.tertiary)
            legendDot
                .opacity(breakdown.isEmpty ? 0 : 1)
            if !breakdown.isEmpty {
                Text(breakdown)
                    .font(.system(size: 10))
                    .foregroundStyle(HarborColor.secondary)
            }
        }
    }

    private var statisticsNote: some View {
        Text(store.displays.isEmpty ? "只统计当前电量读数" : "显示器不计入电量统计")
            .font(HarborType.caption)
            .foregroundStyle(HarborColor.secondary)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel("只统计当前电量读数，不包含显示器或上次电量")
    }

    private var legendDot: some View {
        Circle().fill(HarborColor.tertiary.opacity(0.42)).frame(width: 2, height: 2)
            .accessibilityHidden(true)
    }

    private func legend(_ text: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(tint).frame(width: 4, height: 4).accessibilityHidden(true)
            Text(text).font(.system(size: 10)).foregroundStyle(HarborColor.secondary)
        }
        .accessibilityElement(children: .combine)
        .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - Display

struct HarborDisplayCard: View {
    @ObservedObject var store: DeviceStore
    let device: UIDevice
    let palette: ThemePalette
    var compact = false

    private enum Control {
        case brightness, volume

        var label: String { self == .brightness ? "亮度" : "音量" }
        var symbol: String { self == .brightness ? "sun.max" : "speaker.wave.2" }
        var code: UInt8 { self == .brightness ? 0x10 : 0x62 }
    }

    var body: some View {
        let hasMediaKeyTarget = controlValue(.brightness) != nil || controlValue(.volume) != nil
        let canChangeMediaKeys = device.mapped || hasMediaKeyTarget
        let mediaKeysHint = hasMediaKeyTarget ? "媒体键需要辅助功能授权，不影响手动滑块。"
            : device.mapped ? "当前没有可转发的显示器控件；仍可关闭媒体键。"
            : "当前没有可转发的显示器控件，暂不能启用媒体键。"
        Group {
            if compact {
                VStack(alignment: .leading, spacing: 7) {
                    displayIdentity
                    VStack(spacing: 5) {
                        slider(.brightness)
                        slider(.volume)
                    }
                    .padding(.leading, 1)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .harborCard(radius: 13)
            } else {
                HStack(spacing: 15) {
                    displayIdentity
                    VStack(spacing: 8) {
                        slider(.brightness, width: 150)
                        slider(.volume, width: 150)
                    }
                    VStack(spacing: 2) {
                        HarborSwitch(isOn: Binding(get: { device.mapped },
                                                   set: { store.setMapping($0, for: device) }),
                                     tint: palette.accent, label: "\(device.name)的媒体键")
                            .disabled(!canChangeMediaKeys)
                            .opacity(canChangeMediaKeys ? 1 : 0.48)
                            .accessibilityHint(mediaKeysHint)
                        Text("媒体键").font(.system(size: 9.5)).foregroundStyle(HarborColor.secondary)
                            .accessibilityHidden(true)
                    }
                    .frame(width: 42)
                    .help(mediaKeysHint)
                    Button { store.refresh(device) } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(HarborColor.secondary)
                    .help("重新发现显示器并读取亮度、音量")
                    .accessibilityLabel("重新读取\(device.name)的亮度和音量")
                }
                .padding(.horizontal, 16).padding(.vertical, 14)
                .harborCard()
            }
        }
    }

    private var displayIdentity: some View {
        let brightnessAvailable = controlValue(.brightness) != nil
        let volumeAvailable = controlValue(.volume) != nil
        let tint = brightnessAvailable || volumeAvailable ? Color.harborGreen
            : device.connected && !device.scanning ? Color.harborAmberText : HarborColor.secondary
        return HStack(spacing: compact ? 8 : 15) {
            HarborIconTile(device: device, size: compact ? 28 : 42, tint: palette.accent)
            VStack(alignment: .leading, spacing: compact ? 1 : 2.5) {
                Text(device.name).font(compact ? .system(size: 10.5, weight: .semibold) : HarborType.rowTitleSemibold)
                    .foregroundStyle(HarborColor.ink).lineLimit(1)
                HStack(spacing: 4) {
                    Circle().fill(tint).frame(width: 4.5, height: 4.5).accessibilityHidden(true)
                    Text(device.ddcStatus)
                        .font(.system(size: compact ? 10 : 11))
                        .foregroundStyle(HarborColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !compact && brightnessAvailable && volumeAvailable {
                    Text("亮度与音量通过 DDC/CI 直接控制")
                        .font(HarborType.caption).foregroundStyle(HarborColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func controlValue(_ control: Control) -> Double? {
        guard device.connected, !device.scanning else { return nil }
        switch control {
        case .brightness: return device.brightnessEnabled ? device.brightness : nil
        case .volume: return device.volumeEnabled ? device.volume : nil
        }
    }

    private func slider(_ control: Control, width: CGFloat? = nil) -> some View {
        let value = controlValue(control)
        let percentage = value.map { String(format: "%.0f%%", $0) } ?? "—"
        let hint = control == .brightness ? device.brightnessHint : device.volumeHint
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image(systemName: control.symbol)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(HarborColor.secondary)
                    .frame(width: 13)
                    .accessibilityHidden(true)
                Group {
                    if let value {
                        HarborDDCSlider(value: Binding(get: { value },
                                                       set: { store.setDisplay(device, code: control.code, percent: $0) }),
                                        label: control.label, tint: palette.accent)
                            .accessibilityLabel("\(device.name)的\(control.label)")
                            .accessibilityValue(percentage)
                    } else {
                        Capsule().fill(HarborColor.hairlineStrong)
                            .frame(height: 4)
                            .frame(maxWidth: .infinity)
                            .frame(height: 18)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: width)
                Text(percentage)
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(HarborColor.secondary)
                    .frame(width: 30, alignment: .trailing)
                    .accessibilityHidden(true)
            }
            if value == nil {
                let reason = hint ?? (device.scanning ? "等待本次读数"
                                      : device.connected ? "未取得有效 DDC 读数" : "连接后可重新读取")
                Text("\(control.label)不可用：\(reason)")
                    .font(HarborType.caption)
                    .foregroundStyle(HarborColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 21)
            }
        }
        .frame(width: width.map { $0 + 59 })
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
        case .menu: return "行内显示系统映射状态，切换放进右键菜单"
        case .icon: return "保留原位，用一枚图标代替开关和文字"
        case .actions: return "映射、刷新、更多收进行尾的一组按钮"
        }
    }
}

/// The mapping state, drawn as a badge. Deliberately not a switch: nothing in a device row
/// should look like a settings control when it is really a state.
struct HarborMappingBadge: View {
    let mapped: Bool
    let published: Bool
    var interactive = false
    var action: (() -> Void)?

    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let status = published ? "已映射到系统电量" : mapped ? "已开启映射，等待可用电量" : "未开启映射"
        let tint = published ? Color.harborGreen : mapped ? .harborAmberText : HarborColor.tertiary
        Group {
            if interactive {
                Button { action?() } label: { glyph(tint) }
                    .buttonStyle(.plain)
                    .onHover { hover = $0 }
                    .help(mapped ? "\(status)，点击取消" : "开启映射，以在系统电池菜单显示可用电量")
            } else {
                glyph(tint)
                    .help("\(status) · 右键可更改")
            }
        }
        .accessibilityElement()
        .accessibilityLabel("映射到系统电量")
        .accessibilityValue(status)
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
    let published: Bool
    var action: () -> Void

    var body: some View {
        let status = published ? "已映射到系统电量" : mapped ? "已开启映射，等待可用电量" : "未开启映射"
        let tint = published ? Color.harborGreen : mapped ? .harborAmberText : HarborColor.secondary
        return Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: mapped ? "battery.100percent.bolt" : "battery.0percent")
                    .font(.system(size: 9.5, weight: .semibold))
                Text("映射").font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(Capsule().fill(mapped ? tint.opacity(0.12)
                                              : HarborColor.ink.opacity(0.05)))
            .overlay(Capsule().strokeBorder(mapped ? tint.opacity(0.28)
                                                   : HarborColor.hairline, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(mapped ? "\(status)，点击取消" : "开启系统电量映射")
        .accessibilityLabel("映射到系统电量")
        .accessibilityValue(status)
    }
}

private extension UIDevice {
    var hasUnrecognizedBatteryProtocol: Bool {
        kind == .wireless && wirelessReadIssue == .unsupportedProtocol
    }
}

private struct HarborUnsupportedReceiverDetail: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 2.5) {
            HStack(spacing: 5) {
                Circle().fill(Color.harborAmberText).frame(width: 4.5, height: 4.5)
                    .accessibilityHidden(true)
                Text("电量协议未识别")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.harborAmberText)
            }
            Text("已检测到接收器，但无法读取电量。请按设备型号核对兼容列表。")
                .font(HarborType.caption)
                .foregroundStyle(HarborColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct HarborCompatibilityButton: View {
    let palette: ThemePalette
    @Environment(\.openURL) private var openURL

    var body: some View {
        HarborNextStepButton(title: "查看兼容列表", palette: palette) {
            openURL(HarborProject.compatibilityURL)
        }
        .accessibilityHint("在浏览器中打开 BatteryHarbor 官方兼容列表")
    }
}

private struct HarborBatteryReadout: View {
    let device: UIDevice
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let current = device.currentBatteryPercent
        let cached = current == nil && device.percent != nil
        let value = (current ?? device.percent).map(device.batteryText)
        VStack(alignment: .trailing, spacing: 1) {
            if cached {
                Text("上次电量")
                    .font(HarborType.caption)
                    .foregroundStyle(HarborColor.secondary)
            }
            Text(value ?? "—")
                .font(.system(size: size, weight: .bold).monospacedDigit())
                .foregroundStyle(current == nil ? HarborColor.secondary : HarborColor.battery(percent: current))
                .contentTransition(reduceMotion ? .identity : .numericText())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cached ? "上次电量" : "当前电量")
        .accessibilityValue(value ?? "暂无读数")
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

    private var current: Int? { device.currentBatteryPercent }
    private var unrecognized: Bool { device.hasUnrecognizedBatteryProtocol }
    private var canMap: Bool { showMapping && device.selectable && !device.isBluetooth && !unrecognized }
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
                if unrecognized {
                    HarborUnsupportedReceiverDetail()
                } else {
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
            }
            Spacer(minLength: 10)
            if unrecognized {
                HarborCompatibilityButton(palette: palette)
            } else {
                VStack(alignment: .trailing, spacing: 4) {
                    HarborBatteryReadout(device: device, size: 20)
                    HStack(spacing: 5) {
                        if current != nil, let charge = device.chargeIndicator {
                            HarborChargeBolt(charge: charge, size: 11)
                        }
                        HarborLevelBar(percent: current, color: HarborColor.battery(percent: current), height: 3, width: 64)
                    }
                }
                trailingControls
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, unrecognized ? 10 : 0)
        .frame(minHeight: 68)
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
            if !unrecognized {
                Button { store.refresh(device) } label: { Label("重新读取", systemImage: "arrow.clockwise") }
            }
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
                 : "尚未确认该设备在线；之后确认连接时，它会自动出现。")
        }
    }

    @ViewBuilder
    private var trailingControls: some View {
        switch mapping {
        case .menu:
            if canMap {
                HarborMappingBadge(mapped: device.mapped, published: device.systemPublished)
            }
            if !device.isBluetooth {
                HarborRowActionButton(symbol: "arrow.clockwise", help: "刷新此设备电量",
                                      enabled: device.connected) { store.refresh(device) }
            }
        case .icon:
            if canMap {
                HarborMappingBadge(mapped: device.mapped, published: device.systemPublished, interactive: true) {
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
                    HarborMappingChip(mapped: device.mapped, published: device.systemPublished) {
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

    private var current: Int? { device.currentBatteryPercent }
    private var unrecognized: Bool { device.hasUnrecognizedBatteryProtocol }
    private var canMap: Bool { showMapping && device.selectable && !device.isBluetooth && !unrecognized }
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
                    if unrecognized {
                        HarborUnsupportedReceiverDetail()
                    } else {
                        Text(offline?.status ?? (device.batteryDetail != nil
                                                 ? (device.connected ? "系统蓝牙 · 已连接" : "系统蓝牙 · 未连接")
                                                 : (device.status.isEmpty ? (device.connected ? "已连接" : "未连接") : device.status)))
                            .font(.system(size: 11, weight: offline == nil ? .regular : .medium))
                            .foregroundStyle(offline == nil ? HarborColor.tertiary : Color.harborAmberText)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if !unrecognized {
                    HarborBatteryReadout(device: device, size: 23)
                }
            }
            if unrecognized {
                HarborCompatibilityButton(palette: palette)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                HStack(spacing: 5) {
                    if current != nil, let charge = device.chargeIndicator {
                        HarborChargeBolt(charge: charge, size: 12)
                    }
                    HarborLevelBar(percent: current, color: HarborColor.battery(percent: current), height: 3)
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
            if !unrecognized {
                Button { store.refresh(device) } label: { Label("重新读取", systemImage: "arrow.clockwise") }
            }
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
                 : "尚未确认该设备在线；之后确认连接时，它会自动出现。")
        }
    }

    @ViewBuilder
    private var cardControls: some View {
        switch mapping {
        case .menu:
            if canMap { HarborMappingBadge(mapped: device.mapped, published: device.systemPublished) }
            if !device.isBluetooth {
                HarborRowActionButton(symbol: "arrow.clockwise", help: "刷新此设备电量",
                                      enabled: device.connected) { store.refresh(device) }
            }
        case .icon:
            if canMap {
                HarborMappingBadge(mapped: device.mapped, published: device.systemPublished, interactive: true) {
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
                    HarborMappingChip(mapped: device.mapped, published: device.systemPublished) {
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
    @Environment(\.colorScheme) private var scheme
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
                .buttonStyle(HarborPrimaryButtonStyle(tint: palette.selectionFill(for: scheme), height: 27))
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