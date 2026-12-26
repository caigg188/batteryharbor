import SwiftUI
import BatteryHarborCore

struct HarborAppMark: View {
    var size: CGFloat = 34

    private static let icon: NSImage? = {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: url) { return image }
        // Local `swift build` runs and snapshot renders do not have a bundle resource,
        // so fall back to the checked-in master next to the source tree. This also keeps
        // development screenshots on the real white-squircle/black-glyph icon instead of
        // the old blue placeholder.
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        if let image = NSImage(contentsOf: root.appendingPathComponent("Assets/AppIcon.icns")) {
            return image
        }
        return nil
    }()

    var body: some View {
        if let image = Self.icon {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Color.white)
                .overlay(Image(systemName: "battery.75percent")
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(Color(hex: 0x050505)))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Hero

struct HarborHeroCard: View {
    @ObservedObject var store: DeviceStore
    let palette: ThemePalette
    @Environment(\.harborBatteryPalette) private var batteryPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The hovered rail segment, by device id rather than index: a refresh can insert or
    /// drop a device while the pointer is still on the rail.
    @State private var hoveredDeviceID: String?

    private var coverage: BatteryCoverage { store.batteryCoverage }
    private var devices: [UIDevice] { store.wireless + store.bluetooth }
    private var hoveredDevice: UIDevice? {
        guard let hoveredDeviceID else { return nil }
        return devices.first { $0.id == hoveredDeviceID }
    }
    // The panel's configurable charge reminder does not change the overview.
    private var hasLowBattery: Bool { coverage.lowest.map { $0 < 20 } ?? false }
    private var includesApproximate: Bool {
        (store.wireless + store.bluetooth).contains { $0.approximate && $0.currentBatteryPercent != nil }
    }
    private var status: (text: String, tint: Color) {
        if coverage.readingCount == 0 { return ("暂无电量读数", HarborColor.secondary) }
        if coverage.isPartial {
            return ("\(coverage.readingCount)/\(coverage.deviceCount) 台有读数", .harborAmberText)
        }
        if hasLowBattery { return ("\(coverage.deviceCount) 台设备 · 电量偏低", batteryPalette.ink(for: coverage.lowest)) }
        return ("\(coverage.deviceCount) 台设备 · 读数已就绪", .harborGreen)
    }

    private var breakdown: String {
        [(store.wireless.count, "2.4G"), (store.bluetooth.count, "蓝牙"), (store.displays.count, "显示器")]
            .compactMap { count, title in count > 0 ? "\(title) \(count)" : nil }
            .joined(separator: " · ")
    }

    var body: some View {
        let average = coverage.average
        let tint = batteryPalette.ink(for: average, fallback: HarborColor.secondary)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: HarborSpacing.related) {
                HStack(alignment: .firstTextBaseline, spacing: HarborSpacing.related) {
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
                                .foregroundStyle(tint)
                                .baselineOffset(8)
                        }
                    }
                    Text("平均电量")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(HarborColor.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("平均电量")
                .accessibilityValue(average.map { "\(includesApproximate ? "约" : "")\($0)%" } ?? "暂无读数")
                Spacer(minLength: 8)
                HStack(spacing: HarborSpacing.inline) {
                    Circle().fill(status.tint).frame(width: 5.5, height: 5.5)
                        .accessibilityHidden(true)
                    Text(status.text)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(status.tint)
                }
                .accessibilityElement(children: .combine)
            }

            // With nothing measured yet, an empty rail and a row of dashes is decoration
            // pretending to be data. The card says the one true thing and stops.
            if coverage.readingCount > 0 {
                // The centered 7 pt stripe already contributes 7.5 pt per side.
                // Only correct the large digits' baseline, keeping all 22 pt interactive.
                rail
                    .padding(.top, 2)
                hoverArea
            }
        }
        .padding(.horizontal, HarborSpacing.cardInset)
        .padding(.vertical, HarborSpacing.compact)
        .harborCard(radius: 18)
        // Safety net: a pointer that leaves the card in one jump (or while the window
        // activates) can skip a segment's exit event and leave its badge up.
        .onHover { hovering in
            if !hovering { hoveredDeviceID = nil }
        }
        .onDisappear { hoveredDeviceID = nil }
        .accessibilityElement(children: .contain)
    }

    /// The full 22 pt row is the target, not the 7 pt bar. A tooltip on a 7 pt strip was
    /// almost impossible to trigger; the hovered segment now thickens and names itself in the
    /// row below, which is also where the legend sits when nothing is hovered.
    private var rail: some View {
        HStack(spacing: 2) {
            if devices.isEmpty {
                railSegment(nil)
            } else {
                ForEach(devices) { device in
                    railSegment(device)
                }
            }
        }
        .frame(height: 22)
        .animation(reduceMotion ? nil : HarborMotion.hover, value: hoveredDeviceID)
    }

    private func railSegment(_ device: UIDevice?) -> some View {
        let percent = device?.currentBatteryPercent
        let tint = batteryPalette.fill(for: percent, fallback: HarborColor.hairlineStrong)
        let hovered = device.map { $0.id == hoveredDeviceID } ?? false
        return RoundedRectangle(cornerRadius: 2.5, style: .continuous)
            .fill(tint)
            .frame(height: hovered ? 10 : 7)
            .frame(maxWidth: .infinity)
            .frame(height: 22)
            .contentShape(Rectangle())
            .onHover { hovering in
                guard let device else { return }
                if hovering {
                    hoveredDeviceID = device.id
                } else if hoveredDeviceID == device.id {
                    hoveredDeviceID = nil
                }
            }
            .accessibilityElement()
            .accessibilityLabel(device?.name ?? "设备电量")
            .accessibilityValue(percent.map { "\($0)%" } ?? "暂无当前读数")
    }

    /// Fixed height so swapping the legend for a badge never moves the card.
    private var hoverArea: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                if let hoveredDevice,
                   let index = devices.firstIndex(where: { $0.id == hoveredDevice.id }) {
                    let badgeWidth = min(230, geo.size.width)
                    let center = segmentCenter(index: index, width: geo.size.width, count: devices.count)
                    let x = badgeX(center: center, width: geo.size.width, badgeWidth: badgeWidth)
                    hoverBadge(hoveredDevice,
                               badgeWidth: badgeWidth,
                               caretX: min(max(8, center - x), badgeWidth - 8))
                        .offset(x: x)
                        .transition(.opacity)
                } else {
                    HStack(spacing: HarborSpacing.related) {
                        legendStats
                        Spacer(minLength: 8)
                        HarborInfoButton(
                            title: "电量统计口径",
                            message: "平均值、最低值与系统映射只统计当前有读数的设备。显示器不计入电量统计；已离线设备显示的是上一次读数，前面标「上次」，也不进入平均。读出值前的 ≈ 表示该数字由设备估算而非直接上报。")
                    }
                    .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
        }
        .frame(height: 24)
        .animation(reduceMotion ? nil : HarborMotion.hover, value: hoveredDeviceID)
    }

    private func segmentCenter(index: Int, width: CGFloat, count: Int) -> CGFloat {
        let gap: CGFloat = 2
        let segment = (width - gap * CGFloat(max(count - 1, 0))) / CGFloat(max(count, 1))
        return CGFloat(index) * (segment + gap) + segment / 2
    }

    private func badgeX(center: CGFloat, width: CGFloat, badgeWidth: CGFloat) -> CGFloat {
        min(max(0, center - badgeWidth / 2), max(0, width - badgeWidth))
    }

    private func hoverBadge(_ device: UIDevice, badgeWidth: CGFloat, caretX: CGFloat) -> some View {
        let tint = batteryPalette.ink(for: device.currentBatteryPercent,
                                      fallback: device.percent == nil ? HarborColor.tertiary : HarborColor.secondary)
        return HStack(spacing: HarborSpacing.related) {
            ZStack {
                Circle().fill(tint.opacity(0.14)).frame(width: 20, height: 20)
                DeviceGlyph(device: device, size: 10, tint: tint)
            }
            Text(device.name)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(HarborColor.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Text(readingText(device))
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .tracking(-0.2)
                .foregroundStyle(tint)
                .fixedSize()
            Text(DeviceCategoryCatalog.title(device.category))
                .font(.system(size: 8))
                .foregroundStyle(HarborColor.tertiary)
                .fixedSize()
        }
        .padding(.horizontal, HarborSpacing.related)
        .frame(width: badgeWidth, height: 24, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(HarborColor.surface.opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(HarborColor.hairline, lineWidth: 1))
        .overlay(alignment: .topLeading) {
            HarborTooltipCaret()
                .fill(HarborColor.surface.opacity(0.96))
                .frame(width: 9, height: 5)
                .offset(x: caretX - 4.5, y: -4)
        }
        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
        .accessibilityHidden(true)
    }

    private func readingText(_ device: UIDevice) -> String {
        let prefix = device.approximate ? "≈" : ""
        if let current = device.currentBatteryPercent { return "\(prefix)\(current)%" }
        if let last = device.percent { return "上次 \(prefix)\(last)%" }
        return "暂无读数"
    }

    private var legendStats: some View {
        let lowest = coverage.lowest
        let mapped = store.mappedCount
        let prefix = includesApproximate ? "≈" : ""
        let tint = batteryPalette.ink(for: lowest, fallback: HarborColor.tertiary)
        let value = Text(verbatim: lowest.map { "\(prefix)\($0)%" } ?? "—").foregroundStyle(tint)
        return HStack(spacing: HarborSpacing.related) {
            legend(Text("最低 \(value)"), tint: tint)
                .accessibilityLabel("最低电量 \(lowest.map { "\(includesApproximate ? "约" : "")\($0)%" } ?? "暂无读数")")
            legendDot
            legend(Text("系统映射 \(mapped) 台"), tint: mapped > 0 ? palette.accent : HarborColor.tertiary)
            legendDot
                .opacity(breakdown.isEmpty ? 0 : 1)
            if !breakdown.isEmpty {
                Text(breakdown)
                    .font(.system(size: 10))
                    .foregroundStyle(HarborColor.secondary)
            }
        }
    }

    private var legendDot: some View {
        Circle().fill(HarborColor.tertiary.opacity(0.42)).frame(width: 2, height: 2)
            .accessibilityHidden(true)
    }

    private func legend(_ text: Text, tint: Color) -> some View {
        HStack(spacing: HarborSpacing.inline) {
            Circle().fill(tint).frame(width: 4, height: 4).accessibilityHidden(true)
            text.font(.system(size: 10)).foregroundStyle(HarborColor.secondary)
        }
        .accessibilityElement(children: .combine)
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// The little upward point that ties the hover badge to its rail segment.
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

/// Shared by list rows, displays, notices and empty states.
enum DeviceRowMetrics {
    static let iconSize: CGFloat = 36
    static let textInset = HarborSpacing.cardInset + iconSize + HarborSpacing.compact
}

// MARK: - Display

struct HarborDisplayCard: View {
    @ObservedObject var store: DeviceStore
    let device: UIDevice
    let palette: ThemePalette
    var compact = false

    /// DDC writes are asynchronous; these keep the two controls visually ahead of the
    /// measured read-back instead of binding directly to a value that updates on a 1 Hz
    /// store refresh.
    @StateObject private var brightnessSlider = DDCSliderState()
    @StateObject private var volumeSlider = DDCSliderState()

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
                VStack(alignment: .leading, spacing: HarborSpacing.related) {
                    displayIdentity
                    VStack(spacing: HarborSpacing.inline) {
                        slider(.brightness)
                        slider(.volume)
                    }
                }
                .padding(.horizontal, HarborSpacing.compact).padding(.vertical, HarborSpacing.related)
                .harborCard(radius: 13)
            } else {
                HStack(spacing: HarborSpacing.compact) {
                    displayIdentity
                    VStack(spacing: HarborSpacing.related) {
                        slider(.brightness, width: 150)
                        slider(.volume, width: 150)
                    }
                    VStack(spacing: HarborSpacing.inline) {
                        HarborSwitch(isOn: Binding(get: { device.mapped },
                                                   set: { store.setMapping($0, for: device) }),
                                     tint: palette.accent, label: "\(device.name)的媒体键")
                            .disabled(!canChangeMediaKeys)
                            .opacity(canChangeMediaKeys ? 1 : 0.48)
                            .accessibilityHint(mediaKeysHint)
                        Text("媒体键").font(HarborType.caption).foregroundStyle(HarborColor.secondary)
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
                .padding(.horizontal, HarborSpacing.cardInset).padding(.vertical, HarborSpacing.compact)
                .harborCard()
            }
        }
    }

    private var displayIdentity: some View {
        let brightnessAvailable = controlValue(.brightness) != nil
        let volumeAvailable = controlValue(.volume) != nil
        let tint = brightnessAvailable || volumeAvailable ? Color.harborGreen
            : device.connected && !device.scanning ? Color.harborAmberText : HarborColor.secondary
        return HStack(spacing: compact ? HarborSpacing.related : HarborSpacing.compact) {
            HarborIconTile(device: device, size: compact ? 28 : DeviceRowMetrics.iconSize, tint: palette.accent)
            VStack(alignment: .leading, spacing: compact ? 1 : HarborSpacing.inline) {
                Text(device.name).font(compact ? .system(size: 10.5, weight: .semibold) : HarborType.rowTitleSemibold)
                    .foregroundStyle(HarborColor.ink).lineLimit(1)
                HStack(spacing: HarborSpacing.inline) {
                    Circle().fill(tint).frame(width: 4.5, height: 4.5).accessibilityHidden(true)
                    Text(device.ddcStatus)
                        .font(.system(size: compact ? 10 : 11))
                        .foregroundStyle(HarborColor.secondary)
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

    private func sliderState(_ control: Control) -> DDCSliderState {
        switch control {
        case .brightness: return brightnessSlider
        case .volume: return volumeSlider
        }
    }

    private func slider(_ control: Control, width: CGFloat? = nil) -> some View {
        let glyphWidth: CGFloat = 13
        let valueWidth: CGFloat = 30
        let measured = controlValue(control)
        let state = sliderState(control)
        let displayed = measured.map { state.displayed(measured: $0) ?? $0 }
        let percentage = displayed.map { String(format: "%.0f%%", $0) } ?? "—"
        let hint = control == .brightness ? device.brightnessHint : device.volumeHint
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: HarborSpacing.related) {
                Image(systemName: control.symbol)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(HarborColor.secondary)
                    .frame(width: glyphWidth)
                    .accessibilityHidden(true)
                Group {
                    if let measured {
                        HarborDDCSlider(value: Binding(
                            get: { state.displayed(measured: measured) ?? measured },
                            set: { adjusted in
                                state.userChanged(to: adjusted)
                                store.setDisplay(device, code: control.code, percent: adjusted)
                            }),
                            label: control.label, tint: palette.accent,
                            onEditingChanged: { editing in
                                if editing { state.beginEditing() } else { state.endEditing() }
                            })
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
                    .frame(width: valueWidth, alignment: .trailing)
                    .accessibilityHidden(true)
            }
            if measured == nil {
                let reason = hint ?? (device.scanning ? "等待本次读数"
                                      : device.connected ? "未取得有效 DDC 读数" : "连接后可重新读取")
                Text("\(control.label)不可用：\(reason)")
                    .font(HarborType.caption)
                    .foregroundStyle(HarborColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, glyphWidth + HarborSpacing.related)
            }
        }
        .frame(width: width.map { $0 + glyphWidth + valueWidth + 2 * HarborSpacing.related })
        .onChange(of: measured) { _, newValue in
            state.synchronize(with: newValue)
        }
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
            HStack(spacing: HarborSpacing.inline) {
                Image(systemName: mapped ? "battery.100percent.bolt" : "battery.0percent")
                    .font(.system(size: 9.5, weight: .semibold))
                Text("映射").font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, HarborSpacing.related)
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
        VStack(alignment: .leading, spacing: HarborSpacing.inline) {
            HStack(spacing: HarborSpacing.inline) {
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
    @Environment(\.harborBatteryPalette) private var batteryPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let current = device.currentBatteryPercent
        let cached = current == nil && device.percent != nil
        let value = (current ?? device.percent).map(device.batteryText)
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            if cached {
                Text("上次")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(HarborColor.secondary)
            }
            Text(value ?? "—")
                .font(.system(size: size, weight: .bold).monospacedDigit())
                .foregroundStyle(batteryPalette.ink(for: current, fallback: HarborColor.secondary))
                .contentTransition(reduceMotion ? .identity : .numericText())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cached ? "上次电量" : "当前电量")
        .accessibilityValue([value ?? "暂无读数", device.chargeIndicator?.label].compactMap { $0 }.joined(separator: "，"))
    }
}

private struct RuntimeClock: Shape {
    func path(in rect: CGRect) -> Path {
        var clock = Path(ellipseIn: rect.insetBy(dx: 0.44, dy: 0.44))
        clock.move(to: CGPoint(x: rect.midX, y: rect.minY + 1.82))
        clock.addLine(to: CGPoint(x: rect.midX, y: rect.midY))
        clock.addLine(to: CGPoint(x: rect.midX + 1.62, y: rect.midY + 0.92))
        return clock
    }
}

/// Both windows share the runtime and freshness line.
struct HarborRuntimeCaption: View {
    let device: UIDevice
    let label: String
    enum Age { case relative, timestamp, hidden }
    var age: Age = .relative
    var ink = HarborColor.secondary

    private var showsUpdateTime: Bool { age != .hidden && device.updated != nil }

    private var estimate: some View {
        HStack(spacing: HarborSpacing.inline) {
            RuntimeClock()
                .stroke(style: StrokeStyle(lineWidth: 0.75, lineCap: .round, lineJoin: .round))
                .frame(width: 7.75, height: 7.75)
                .accessibilityHidden(true)
            Text(label).monospacedDigit()
        }
        .foregroundStyle(ink)
        .fixedSize()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if showsUpdateTime {
                HStack(spacing: HarborSpacing.inline) {
                    if age == .relative { HarborFreshnessText(device: device) }
                    else { Text(device.caption) }
                    Text("·")
                    estimate
                }.fixedSize()
            }
            estimate
        }
        .font(.system(size: 10.5))
        .foregroundStyle(ink)
        .help(device.runtime?.detail ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([showsUpdateTime ? device.caption : nil,
                             device.runtime?.accessibilityText].compactMap { $0 }.joined(separator: " "))
    }
}

/// "刚刚 / 12 分钟前 / 3 小时前", re-evaluated once a minute.
///
/// Relative time is the one thing here that can go stale on its own: without the timer a
/// row that says "刚刚" keeps saying it an hour later, because nothing else in the view
/// changes until the next refresh.
struct HarborFreshnessText: View {
    let device: UIDevice
    var size: CGFloat = 10

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            Text(DeviceOrder.freshness(device, now: context.date) ?? "")
                .font(.system(size: size, weight: .regular).monospacedDigit())
                .foregroundStyle(HarborColor.tertiary)
                .lineLimit(1)
        }
        .accessibilityLabel("更新于 \(DeviceOrder.freshness(device) ?? "未知")")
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
    @State private var setupBaseus: UIDevice?
    @State private var draftName = ""
    @Environment(\.colorScheme) private var scheme

    private var current: Int? { device.currentBatteryPercent }
    private var unrecognized: Bool { device.hasUnrecognizedBatteryProtocol }
    private var canMap: Bool { showMapping && device.selectable && !device.isBluetooth && !unrecognized }
    private var offline: (status: String, detail: String, compact: String)? {
        DeviceOrder.offlineState(device)
    }

    var body: some View {
        HStack(spacing: HarborSpacing.compact) {
            HarborIconTile(device: device, size: DeviceRowMetrics.iconSize,
                           tint: device.isLive ? palette.accent : HarborColor.secondary)
            VStack(alignment: .leading, spacing: HarborSpacing.inline) {
                Text(device.name).font(HarborType.rowTitleSemibold)
                    .foregroundStyle(HarborColor.ink).lineLimit(1)
                if unrecognized {
                    HarborUnsupportedReceiverDetail()
                } else if let status = DeviceOrder.rowStatus(device) {
                    // Only a row that cannot read says why, in amber.
                    Text(status)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.harborAmberText)
                        .lineLimit(1)
                } else if let label = device.runtime?.label {
                    HarborRuntimeCaption(device: device, label: label)
                } else if let detail = device.captionDetail {
                    Text(detail).font(HarborType.caption)
                        .foregroundStyle(HarborColor.tertiary).lineLimit(1)
                } else if device.updated != nil {
                    // A healthy row still answers "how current is this number?" in the
                    // shortest form that stays unambiguous.
                    HarborFreshnessText(device: device)
                }
            }
            Spacer(minLength: 10)
            if unrecognized {
                HarborCompatibilityButton(palette: palette)
            } else {
                if let parts = device.earbudComponents {
                    HarborEarbudReadout(family: parts.family, levels: parts.levels, current: current != nil, placement: .list)
                } else {
                    VStack(alignment: .trailing, spacing: HarborSpacing.inline) {
                        HarborBatteryReadout(device: device, size: 20)
                        HarborLevelBar(percent: current, height: 3, width: 64, charge: device.chargeIndicator)
                    }
                }
                trailingControls
            }
        }
        .padding(.horizontal, HarborSpacing.cardInset)
        .padding(.vertical, unrecognized ? HarborSpacing.compact : 0)
        .frame(minHeight: unrecognized ? 56 : 54)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.accent.opacity(hover ? 0.045 : 0))
                .padding(.horizontal, 4)
        }
        .onHover { hover = $0 }
        .help(DeviceOrder.rowHelp(device))
        .contextMenu {
            Button {
                draftName = device.name
                renaming = true
            } label: { Label("重命名…", systemImage: "pencil") }
            if device.baseusAddress != nil {
                Button { setupBaseus = device } label: { Label("分耳电量…", systemImage: "earbuds") }
            }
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
        .sheet(item: $setupBaseus) { selected in
            if let address = selected.baseusAddress {
                BaseusSetupSheet(battery: store.baseus, address: address)
            }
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
            HStack(spacing: HarborSpacing.related) {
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
    @State private var setupBaseus: UIDevice?
    @State private var draftName = ""
    @State private var hover = false

    private var current: Int? { device.currentBatteryPercent }
    private var unrecognized: Bool { device.hasUnrecognizedBatteryProtocol }
    private var canMap: Bool { showMapping && device.selectable && !device.isBluetooth && !unrecognized }
    private var offline: (status: String, detail: String, compact: String)? {
        DeviceOrder.offlineState(device)
    }

    var body: some View {
        let parts = device.earbudComponents
        VStack(alignment: .leading, spacing: HarborSpacing.related) {
            HStack(alignment: parts == nil ? .top : .center, spacing: 0) {
                HarborIconTile(device: device, size: parts == nil ? 32 : 24,
                               tint: device.isLive ? palette.accent : HarborColor.secondary)
                    .padding(.trailing, HarborSpacing.related)
                VStack(alignment: .leading, spacing: HarborSpacing.inline) {
                    Text(device.name).font(HarborType.rowTitleSemibold)
                        .foregroundStyle(HarborColor.ink).lineLimit(1)
                    if unrecognized {
                        HarborUnsupportedReceiverDetail()
                    } else if let offline {
                        Text(offline.status)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.harborAmberText)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if parts != nil {
                    cardCaption
                } else if !unrecognized {
                    HarborBatteryReadout(device: device, size: 23)
                }
            }
            if let parts {
                HarborEarbudReadout(family: parts.family, levels: parts.levels,
                                    current: current != nil, placement: .card)
            } else if unrecognized {
                HarborCompatibilityButton(palette: palette)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                HarborLevelBar(percent: current, height: 3, charge: device.chargeIndicator)
                    .frame(height: 12)
                HStack(spacing: HarborSpacing.related) {
                    cardCaption
                    Spacer(minLength: 0)
                    cardControls
                }
            }
        }
        .padding(.horizontal, HarborSpacing.cardInset)
        .padding(.vertical, HarborSpacing.compact)
        .frame(maxWidth: .infinity, alignment: .leading)
        .harborCard()
        .scaleEffect(hover ? 1.004 : 1)
        .animation(HarborMotion.hover, value: hover)
        .onHover { hover = $0 }
        .help(DeviceOrder.rowHelp(device))
        .contextMenu {
            Button {
                draftName = device.name
                renaming = true
            } label: { Label("重命名…", systemImage: "pencil") }
            if device.baseusAddress != nil {
                Button { setupBaseus = device } label: { Label("分耳电量…", systemImage: "earbuds") }
            }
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
        .sheet(item: $setupBaseus) { selected in
            if let address = selected.baseusAddress {
                BaseusSetupSheet(battery: store.baseus, address: address)
            }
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
    private var cardCaption: some View {
        if let label = device.runtime?.label {
            HarborRuntimeCaption(device: device, label: label, age: .hidden)
        } else if let detail = device.captionDetail {
            Text(detail)
                .font(HarborType.caption)
                .foregroundStyle(HarborColor.tertiary)
                .lineLimit(1)
        } else if device.updated != nil {
            HarborFreshnessText(device: device, size: 10.5)
        } else {
            Text(device.caption)
                .font(HarborType.caption)
                .foregroundStyle(HarborColor.tertiary)
                .lineLimit(1)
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
            HStack(spacing: HarborSpacing.related) {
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Offline devices always sit below the live ones inside the same section.
        let ordered = DeviceOrder.sorted(devices)
        Group {
            if ordered.isEmpty {
                HarborEmptyState(symbol: "dot.radiowaves.left.and.right",
                                 title: "未发现设备",
                                 detail: "插入 2.4G 接收器或连接蓝牙键鼠后会自动出现")
            } else if layout == .list {
                VStack(spacing: 0) {
                    ForEach(Array(ordered.enumerated()), id: \.element.id) { index, device in
                        if index > 0 {
                            Divider().overlay(HarborColor.hairline).padding(.leading, DeviceRowMetrics.textInset)
                        }
                        HarborDeviceRow(store: store, device: device, palette: palette,
                                        showMapping: showMapping, mapping: mapping)
                    }
                }
                .harborCard()
            } else {
                let columns = Array(repeating: GridItem(.flexible(), spacing: HarborSpacing.compact),
                                    count: ordered.count == 1 ? 1 : 2)
                LazyVGrid(columns: columns, spacing: HarborSpacing.compact) {
                    ForEach(ordered) { device in
                        HarborDeviceCard(store: store, device: device, palette: palette,
                                         showMapping: showMapping, mapping: mapping)
                    }
                }
            }
        }
        .animation(reduceMotion ? nil : HarborMotion.list, value: ordered.map(\.id))
        .animation(reduceMotion ? nil : HarborMotion.selection, value: layout)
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
        VStack(alignment: .leading, spacing: HarborSpacing.group) {
            HStack(spacing: HarborSpacing.compact) {
                HarborIconTile(device: device, size: 32, tint: palette.accent)
                VStack(alignment: .leading, spacing: HarborSpacing.inline) {
                    Text("重命名设备").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(HarborColor.ink)
                    Text("只改显示名称，不影响设备识别、映射或电量读取。")
                        .font(HarborType.caption).foregroundStyle(HarborColor.tertiary)
                }
            }
            VStack(alignment: .leading, spacing: HarborSpacing.inline) {
                TextField("设备名称", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13))
                    .focused($focused)
                Text("留空保存会恢复设备原名。")
                    .font(HarborType.caption).foregroundStyle(HarborColor.tertiary)
            }
            HStack(spacing: HarborSpacing.related) {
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
        .padding(HarborSpacing.pageInset)
        .frame(width: 380)
        .onAppear { focused = true }
    }
}

struct HarborEmptyState: View {
    var symbol: String
    var title: String
    var detail: String

    var body: some View {
        HStack(spacing: HarborSpacing.compact) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(HarborColor.tertiary)
                .frame(width: DeviceRowMetrics.iconSize, height: DeviceRowMetrics.iconSize)
                .background(Circle().fill(HarborColor.ink.opacity(0.05)))
            VStack(alignment: .leading, spacing: HarborSpacing.inline) {
                Text(title).font(HarborType.rowTitleSemibold).foregroundStyle(HarborColor.ink)
                Text(detail).font(HarborType.rowDetail).foregroundStyle(HarborColor.tertiary)
            }
            Spacer()
        }
        .padding(.horizontal, HarborSpacing.cardInset).padding(.vertical, HarborSpacing.compact)
        .harborCard()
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
