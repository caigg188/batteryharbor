import SwiftUI
import BatteryHarborCore

@MainActor
enum PanelMetrics {
    static let width: CGFloat = 368
    static let maxHeight: CGFloat = 560
    static let minHeight: CGFloat = 372
    static let rowHeight: CGFloat = 42
    static let sectionLabel: CGFloat = 14
    static let sectionGap: CGFloat = 9
    static let displayHeight: CGFloat = 46
    /// Header + summary + dividers + list padding + footer.
    static let chromeHeight: CGFloat = 150
    static let listMaxHeight: CGFloat = maxHeight - chromeHeight

    /// A device is "online" when it is connected and has a fresh reading. Displays only
    /// have a connection state.
    static func isOnline(_ device: UIDevice) -> Bool {
        DeviceOrder.isOnline(device)
    }

    static func visible(_ devices: [UIDevice], scope: PanelDeviceScope) -> [UIDevice] {
        let filtered = scope == .all ? devices : devices.filter(DeviceOrder.isOnline)
        return DeviceOrder.sorted(filtered)
    }

    static func listHeight(store: DeviceStore, scope: PanelDeviceScope) -> CGFloat {
        let wireless = visible(store.wireless, scope: scope)
        let bluetooth = visible(store.bluetooth, scope: scope)
        let displays = visible(store.displays, scope: scope)
        var sections: [CGFloat] = []
        if !wireless.isEmpty {
            sections.append(sectionLabel + CGFloat(wireless.count) * rowHeight)
        }
        if !bluetooth.isEmpty {
            sections.append(sectionLabel + CGFloat(bluetooth.count) * rowHeight)
        }
        if !displays.isEmpty {
            sections.append(sectionLabel + CGFloat(displays.count) * displayHeight)
        }
        var height = sections.reduce(0, +)
        if sections.count > 1 {
            height += CGFloat(sections.count - 1) * sectionGap
        }
        if store.needsReadAuthorization || store.needsShortcutAuthorization {
            height += 44
        }
        return height
    }

    static func height(store: DeviceStore, scope: PanelDeviceScope) -> CGFloat {
        min(maxHeight, max(minHeight, chromeHeight + listHeight(store: store, scope: scope)))
    }
}

/// The menu bar dropdown. The glass itself is hosted by `StatusPanelWindow`; this view
/// only draws content, so it can also be rendered offscreen for visual checks.
///
/// The panel deliberately has no entrance animation of its own: the host animates the
/// whole surface (glass + content) as a single layer, so nothing inside can arrive late.
struct StatusPanel: View {
    @ObservedObject var store: DeviceStore
    @ObservedObject var appearance: AppearanceStore
    var openWindow: () -> Void
    var openSettings: () -> Void
    var quit: () -> Void
    var previewGlass = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var onlineCount: Int { store.all.filter(PanelMetrics.isOnline).count }
    private var totalCount: Int { store.all.count }
    private var chargeCount: Int {
        // Only devices we can actually see right now: a stale cached level must not nag the
        // user to charge a device that may not even be plugged in.
        store.all.filter { PanelMetrics.isOnline($0) && ($0.percent ?? 100) < store.chargeReminderThreshold }.count
    }

    private var visibleWireless: [UIDevice] {
        PanelMetrics.visible(store.wireless, scope: store.panelScope)
    }
    private var visibleBluetooth: [UIDevice] {
        PanelMetrics.visible(store.bluetooth, scope: store.panelScope)
    }
    private var visibleDisplays: [UIDevice] {
        PanelMetrics.visible(store.displays, scope: store.panelScope)
    }

    private var panelHeight: CGFloat {
        PanelMetrics.height(store: store, scope: store.panelScope)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
            summary
                .padding(.horizontal, 14).padding(.top, 1)
            Divider().overlay(HarborColor.hairline).padding(.horizontal, 14).padding(.top, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: PanelMetrics.sectionGap) {
                    if store.needsReadAuthorization || store.needsShortcutAuthorization {
                        permissionHint
                    }
                    group("2.4G 设备", visibleWireless)
                    group("蓝牙设备", visibleBluetooth)
                    displayGroup
                    if visibleWireless.isEmpty && visibleBluetooth.isEmpty && visibleDisplays.isEmpty {
                        Text(store.panelScope == .online ? "当前没有在线设备" : "暂无设备")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(HarborColor.tertiary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 18)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 6)
            }
            .scrollIndicators(.never)
            .frame(maxHeight: PanelMetrics.listMaxHeight)

            Divider().overlay(HarborColor.hairline).padding(.horizontal, 14)
            footer
                .padding(.horizontal, 14).padding(.vertical, 8)
        }
        .frame(width: PanelMetrics.width)
        .frame(height: panelHeight)
        .background {
            if previewGlass {
                ZStack {
                    RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(HarborColor.surface.opacity(scheme == .dark ? 0.12 : 0.30))
                }
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            } else if reduceTransparency {
                HarborColor.surface
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            } else {
                // The host already supplies real Liquid Glass (or an NSVisualEffectView on
                // macOS 14/15). Adding another material here would make it look opaque and
                // hide the desktop behind the panel.
                Color.clear
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.72), .white.opacity(0.10),
                                                      .black.opacity(0.05)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing),
                              lineWidth: 1)
        }
        .overlay(alignment: .topLeading) {
            Capsule()
                .fill(LinearGradient(colors: [.white.opacity(0.52), .white.opacity(0)],
                                     startPoint: .leading, endPoint: .trailing))
                .frame(height: 1)
                .padding(.horizontal, 42).padding(.top, 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private var header: some View {
        HStack(spacing: 9) {
            HarborAppMark(size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text("BatteryHarbor")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(HarborColor.ink)
                Text("2.4G · 蓝牙 · 显示器")
                    .font(.system(size: 9))
                    .foregroundStyle(HarborColor.tertiary)
            }
            Spacer()
            Button { store.refreshAll() } label: {
                Image(systemName: "arrow.clockwise").font(.system(size: 10.5, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(HarborColor.secondary)
            .help("刷新全部设备")
        }
    }

    private var summary: some View {
        HStack(alignment: .center, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(onlineCount)")
                    .font(.system(size: 17, weight: .bold).monospacedDigit())
                    .foregroundStyle(HarborColor.ink)
                Text("/\(totalCount)")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(HarborColor.tertiary)
                Text("在线设备")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(HarborColor.secondary)
                    .padding(.leading, 1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(chargeCount)")
                        .font(.system(size: 17, weight: .bold).monospacedDigit())
                        .foregroundStyle(chargeCount > 0 ? Color.harborAmber : Color.harborGreen)
                    Text("台需要充电")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(HarborColor.secondary)
                }
                Text("低于 \(store.chargeReminderThreshold)%")
                    .font(.system(size: 8.5))
                    .foregroundStyle(HarborColor.tertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(HarborColor.innerGlass))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(.white.opacity(0.55), lineWidth: 1))
    }

    private var permissionHint: some View {
        HStack(spacing: 7) {
            Image(systemName: "exclamationmark.shield")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.harborAmber)
            Text(store.needsReadAuthorization ? "需要输入监控权限" : "需要辅助功能权限")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(HarborColor.secondary)
            Spacer()
            Button(store.needsReadAuthorization ? "授权" : "设置") {
                if store.needsReadAuthorization { store.authorizeRead() }
                else { store.authorizeShortcut() }
            }
            .buttonStyle(HarborGlassButtonStyle(height: 22))
        }
        .padding(.horizontal, 9).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(Color.harborAmber.opacity(0.10)))
    }

    @ViewBuilder
    private func group(_ title: String, _ devices: [UIDevice]) -> some View {
        if !devices.isEmpty {
            VStack(alignment: .leading, spacing: 1) {
                panelLabel(title, count: devices.count)
                ForEach(devices) { device in
                    panelRow(device)
                }
            }
        }
    }

    private func panelRow(_ device: UIDevice) -> some View {
        let live = PanelMetrics.isOnline(device)
        let tint = live ? HarborColor.level(device) : HarborColor.tertiary
        let update = updateLine(device)
        return HStack(spacing: 8) {
            HarborIconTile(device: device, size: 24, tint: appearance.palette.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(HarborColor.ink)
                    .lineLimit(1)
                Text(update.0)
                    .font(.system(size: 9.5))
                    .foregroundStyle(update.1)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let charge = device.chargeIndicator {
                HarborChargeBolt(charge: charge, size: 12)
                    .padding(.trailing, 1)
            }
            Text(device.percent.map { "\($0)%" } ?? "—")
                .font(.system(size: 15.5, weight: .bold).monospacedDigit())
                .foregroundStyle(tint)
                .contentTransition(.numericText())
            HarborLevelBar(percent: device.percent, color: tint, height: 3, width: 44)
        }
        .padding(.horizontal, 6)
        .frame(height: PanelMetrics.rowHeight)
        .contentShape(Rectangle())
        .onTapGesture(perform: openWindow)
        .opacity(live ? 1 : 0.82)
        .help("打开主界面管理映射")
    }

    private func updateLine(_ device: UIDevice) -> (String, Color) {
        if let detail = device.batteryDetail {
            return (detail, DeviceOrder.isOnline(device) ? HarborColor.tertiary : Color.harborAmberText)
        }
        if let offline = DeviceOrder.offlineState(device) {
            if device.batteryDetail != nil { return (offline.detail, Color.harborAmberText) }
            return (offline.compact, Color.harborAmberText)
        }
        if device.kind == .display {
            let text = device.scanning ? "正在读取…"
                : (device.connected ? "DDC 已读取" : "未连接")
            return (text, HarborColor.tertiary)
        }
        guard device.updated != nil else { return ("尚未读取", HarborColor.tertiary) }
        let age = DeviceOrder.signalAge(device) ?? "刚刚"
        return ("更新于 \(age)", HarborColor.tertiary)
    }

    private var displayGroup: some View {
        Group {
            if !visibleDisplays.isEmpty {
                VStack(alignment: .leading, spacing: 1) {
                    panelLabel("显示器", count: visibleDisplays.count)
                    ForEach(visibleDisplays) { display in
                        panelDisplayRow(display)
                    }
                }
            }
        }
    }

    private func panelDisplayRow(_ device: UIDevice) -> some View {
        HStack(spacing: 8) {
            HarborIconTile(device: device, size: 24, tint: appearance.palette.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(HarborColor.ink)
                    .lineLimit(1)
                Text(device.scanning ? "正在读取…" : (device.connected ? "DDC 已读取" : "未连接"))
                    .font(.system(size: 9.5))
                    .foregroundStyle(HarborColor.tertiary)
            }
            Spacer(minLength: 4)
            PanelMiniSlider(symbol: "sun.max", value: device.brightness ?? 0,
                            enabled: device.brightnessEnabled, tint: appearance.palette.accent) {
                store.setDisplay(device, code: 0x10, percent: $0)
            }
            PanelMiniSlider(symbol: "speaker.wave.2", value: device.volume ?? 0,
                            enabled: device.volumeEnabled, tint: appearance.palette.accent) {
                store.setDisplay(device, code: 0x62, percent: $0)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: PanelMetrics.displayHeight)
    }

    private func panelLabel(_ title: String, count: Int) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.3)
                .foregroundStyle(HarborColor.secondary)
            Text("\(count)")
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .foregroundStyle(HarborColor.tertiary)
            Spacer()
        }
        .padding(.leading, 4)
        .frame(height: PanelMetrics.sectionLabel)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button {
                openWindow()
            } label: {
                Label("主界面", systemImage: "macwindow")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(HarborColor.ink)
            }
            .buttonStyle(.plain)
            Spacer()
            Button {
                openSettings()
            } label: {
                Image(systemName: "gearshape").font(.system(size: 11))
                    .foregroundStyle(HarborColor.secondary)
            }
            .buttonStyle(.plain)
            .help("打开外观与设置")
            Button {
                quit()
            } label: {
                Text("退出").font(.system(size: 10.5)).foregroundStyle(HarborColor.secondary)
            }
            .buttonStyle(.plain)
        }
    }
}

/// A compact vertical slider used inside the display row: icon, 3 pt track, value.
struct PanelMiniSlider: View {
    let symbol: String
    let value: Double
    let enabled: Bool
    let tint: Color
    var onSet: (Double) -> Void

    @State private var dragging = false

    private var clamped: Double { min(max(value, 0), 100) }

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(HarborColor.tertiary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(HarborColor.ink.opacity(0.08)).frame(height: 3)
                    Capsule().fill(tint)
                        .frame(width: max(3, geo.size.width * clamped / 100), height: 3)
                    Circle()
                        .fill(.white)
                        .frame(width: 6, height: 6)
                        .overlay(Circle().strokeBorder(tint.opacity(0.55), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
                        .offset(x: max(0, min(geo.size.width - 6, geo.size.width * clamped / 100 - 3)))
                }
                .frame(maxHeight: .infinity, alignment: .center)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { event in
                            guard enabled else { return }
                            dragging = true
                            let fraction = min(max(event.location.x / max(geo.size.width, 1), 0), 1)
                            onSet(fraction * 100)
                        }
                        .onEnded { _ in dragging = false }
                )
            }
            .frame(width: 42, height: 12)
            Text(enabled ? "\(Int(clamped))%" : "—")
                .font(.system(size: 8.5, weight: .medium).monospacedDigit())
                .foregroundStyle(HarborColor.tertiary)
        }
        .frame(width: 46)
        .opacity(enabled ? 1 : 0.42)
        .help(symbol == "sun.max" ? "亮度" : "音量")
    }
}

/// Snapshot-only wrapper: the real panel is hosted by NSGlassEffectView, which cannot be
/// captured with `cacheDisplay`; this shows the same content over a representative backdrop.
struct StatusPanelSnapshot: View {
    @ObservedObject var store: DeviceStore
    @ObservedObject var appearance: AppearanceStore
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0xBBD4FF), Color(hex: 0xDDF0EA), Color(hex: 0xFFE3D4)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(Color(hex: 0x7FA8FF).opacity(0.5)).frame(width: 420, height: 420)
                .blur(radius: 90).offset(x: -180, y: -220)
            Circle().fill(Color(hex: 0x6ED7C6).opacity(0.42)).frame(width: 360, height: 360)
                .blur(radius: 100).offset(x: 230, y: 80)
            Circle().fill(Color(hex: 0xB79CFF).opacity(0.36)).frame(width: 380, height: 380)
                .blur(radius: 110).offset(x: -120, y: 300)
            StatusPanel(store: store, appearance: appearance,
                        openWindow: {}, openSettings: {}, quit: {}, previewGlass: true)
                .padding(40)
                .shadow(color: .black.opacity(0.24), radius: 34, y: 18)
        }
        .frame(width: 448, height: 640)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}