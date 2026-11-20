import SwiftUI
import BatteryHarborCore

let harborAppVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.9.0"

// MARK: - Root

struct RootView: View {
    @ObservedObject var store: DeviceStore
    @ObservedObject var appearance: AppearanceStore
    @ObservedObject var router: AppRouter

    var body: some View {
        MainWindowView(store: store, appearance: appearance, router: router)
            .environmentObject(appearance)
            .frame(minWidth: 920, minHeight: 640)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(HarborColor.canvas)
    }
}

struct MainWindowView: View {
    @ObservedObject var store: DeviceStore
    @ObservedObject var appearance: AppearanceStore
    @ObservedObject var router: AppRouter

    var body: some View {
        ZStack {
            if let background = appearance.backgroundImage {
                HarborCustomBackground(image: background,
                                       blur: appearance.backgroundBlur,
                                       dim: appearance.backgroundDim,
                                       palette: appearance.palette)
            }
            HStack(spacing: 0) {
                HarborSidebar(store: store, appearance: appearance, router: router)
                ZStack {
                    if appearance.backgroundImage == nil {
                        HarborAurora(palette: appearance.palette)
                    }
                    page
                        // Swap pages in one frame, exactly like switching groups inside
                        // a device page. A cross-fade here replays the whole header —
                        // including its buttons — which reads as a flash.
                        .transition(.identity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(HarborColor.canvas)
        .environment(\.harborOnPhoto, appearance.backgroundImage != nil)
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: appearance.grouping) { _, _ in
            // Only device pages depend on the grouping; changing it from Settings keeps
            // the user where they are.
            if router.section == .devices || router.section == .displays {
                router.group = nil
                router.section = .overview
            }
        }
    }

    @ViewBuilder
    private var page: some View {
        switch router.section {
        case .overview:
            HarborOverviewPage(store: store, appearance: appearance)
        case .devices:
            HarborDeviceGroupPage(store: store, appearance: appearance, router: router)
        case .displays:
            HarborDisplaysPage(store: store, appearance: appearance)
        case .appearance:
            HarborAppearancePage(store: store, appearance: appearance)
        case .general:
            HarborGeneralPage(store: store, appearance: appearance)
        }
    }
}

// MARK: - Sidebar

struct HarborSidebar: View {
    @ObservedObject var store: DeviceStore
    @ObservedObject var appearance: AppearanceStore
    @ObservedObject var router: AppRouter
    @Environment(\.colorScheme) private var scheme
    @Namespace private var navSelection
    @State private var hovered: String?

    private var groups: [DeviceGroup] { store.groups(for: appearance.grouping) }
    private var preferences: [MainSection] { [.appearance, .general] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 38)
            brand
                .padding(.horizontal, 10)
                .padding(.bottom, 26)

            groupLabel("工作台")
            VStack(spacing: 3) {
                navItem(id: "overview", title: "概览", symbol: "square.grid.2x2",
                        count: nil, selected: router.section == .overview) {
                    select(.overview)
                }
                ForEach(groups) { group in
                    navItem(id: group.id, title: group.title, symbol: group.symbol,
                            count: group.count, selected: isSelected(group)) {
                        select(group)
                    }
                }
            }

            groupLabel("偏好")
                .padding(.top, 22)
            VStack(spacing: 3) {
                ForEach(preferences) { section in
                    navItem(id: section.rawValue, title: section.title, symbol: section.symbol,
                            count: nil, selected: router.section == section) {
                        select(section)
                    }
                }
            }

            Spacer(minLength: 22)
            statusCard
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 14)
        .frame(width: 218)
        .frame(maxHeight: .infinity)
        .background {
            ZStack {
                HarborVisualEffect(material: .sidebar, blending: .withinWindow)
                LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.03 : 0.42),
                                        .white.opacity(scheme == .dark ? 0.01 : 0.16)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .overlay(alignment: .trailing) {
            Rectangle().fill(HarborColor.hairline).frame(width: 1)
        }
    }

    private var brand: some View {
        HStack(spacing: 10) {
            HarborAppMark(size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("BatteryHarbor")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(HarborColor.ink)
                Text("ONE HARBOR")
                    .font(.system(size: 8, weight: .semibold))
                    .tracking(1.1)
                    .foregroundStyle(HarborColor.tertiary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { select(.overview) }
        .accessibilityAddTraits(.isButton)
    }

    private func isSelected(_ group: DeviceGroup) -> Bool {
        if group.isDisplay { return router.section == .displays }
        return router.section == .devices && router.group == group.key
    }

    private func groupLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 8.5, weight: .semibold))
            .tracking(0.8)
            .foregroundStyle(HarborColor.tertiary)
            .padding(.leading, 10)
            .padding(.bottom, 7)
    }

    private func navItem(id: String, title: String, symbol: String, count: Int?,
                         selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                navIcon(symbol, selected: selected)
                Text(title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let count, count > 0 {
                    Text("\(count)")
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .foregroundStyle(selected ? .white.opacity(0.78) : HarborColor.tertiary)
                }
            }
            .foregroundStyle(selected ? Color.white : HarborColor.secondary)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background {
                ZStack {
                    if selected {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(appearance.palette.selectionFill(for: scheme))
                            .shadow(color: appearance.palette.accent.opacity(0.32), radius: 7, y: 3)
                            .matchedGeometryEffect(id: "nav-selection", in: navSelection)
                    } else if hovered == id {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(HarborColor.ink.opacity(0.055))
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { hovered = id } else if hovered == id { hovered = nil }
        }
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    @ViewBuilder
    private func navIcon(_ symbol: String, selected: Bool) -> some View {
        if symbol == "bluetooth" {
            BluetoothRune()
                .stroke(selected ? Color.white : HarborColor.secondary,
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                .frame(width: 9.2, height: 13.6)
                .frame(width: 16)
        } else {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .medium))
                .frame(width: 16)
        }
    }

    private func select(_ section: MainSection) {
        guard router.section != section || router.group != nil else { return }
        withAnimation(HarborMotion.selection) {
            router.group = nil
            router.section = section
        }
    }

    private func select(_ group: DeviceGroup) {
        withAnimation(HarborMotion.selection) {
            if group.isDisplay {
                router.group = nil
                router.section = .displays
            } else {
                router.group = group.key
                router.section = .devices
            }
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(Color.harborGreen)
                    .frame(width: 6, height: 6)
                    .shadow(color: Color.harborGreen.opacity(0.55), radius: 3)
                Text("后台读取中")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(HarborColor.secondary)
            }
            Text("每 \(ReportPolicy.label(store.reportInterval)) 检查一次电量")
                .font(.system(size: 9))
                .foregroundStyle(HarborColor.tertiary)
            Divider().overlay(HarborColor.hairline)
            Text("\(harborAppVersion) preview")
                .font(.system(size: 9).monospacedDigit())
                .foregroundStyle(HarborColor.tertiary)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .harborGlass(radius: 12, tint: .white, tintOpacity: 0.34, shadow: 0.04)
    }
}

// MARK: - Page shell

struct HarborPageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.harborOnPhoto) private var onPhoto

    init(_ title: String, _ subtitle: String, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 25, weight: .bold))
                    .foregroundStyle(onPhoto ? Color.white : HarborColor.ink)
                    .shadow(color: onPhoto ? .black.opacity(0.42) : .clear, radius: 9, y: 1)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(onPhoto ? Color.white.opacity(0.78) : HarborColor.secondary)
                    .shadow(color: onPhoto ? .black.opacity(0.35) : .clear, radius: 7, y: 1)
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) { trailing() }
        }
    }
}

extension HarborPageHeader where Trailing == EmptyView {
    init(_ title: String, _ subtitle: String) {
        self.init(title, subtitle) { EmptyView() }
    }
}

struct HarborRefreshButton: View {
    @ObservedObject var store: DeviceStore
    @State private var angle = 0.0

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.5)) { angle += 360 }
            store.refreshAll()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10, weight: .semibold))
                    .rotationEffect(.degrees(angle))
                Text("刷新全部").font(.system(size: 11, weight: .medium))
            }
        }
        .buttonStyle(HarborGlassButtonStyle())
        .help("重新读取全部设备电量与显示器状态")
    }
}

struct HarborRescanButton: View {
    @ObservedObject var store: DeviceStore
    @State private var angle = 0.0

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.55)) { angle += 360 }
            store.rescan()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 10, weight: .semibold))
                    .rotationEffect(.degrees(angle))
                Text("重新扫描").font(.system(size: 11, weight: .medium))
            }
        }
        .buttonStyle(HarborGlassButtonStyle())
        .help("重新发现设备；只恢复当前在线、已删除的设备")
    }
}

struct HarborPermissionBanner: View {
    @ObservedObject var store: DeviceStore
    let palette: ThemePalette
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if store.needsReadAuthorization || store.needsShortcutAuthorization {
            HStack(spacing: 11) {
                Image(systemName: "exclamationmark.shield")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.harborAmber)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.harborAmber.opacity(0.12)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.needsShortcutAuthorization
                         ? "需要「辅助功能 / 设备控制」权限"
                         : "有设备需要「输入监控」权限")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(HarborColor.ink)
                    Text(store.needsShortcutAuthorization
                         ? "授权后才能接管媒体键与外接亮度"
                         : "授权后才能读取 2.4G 接收器的电量")
                        .font(.system(size: 9.5))
                        .foregroundStyle(HarborColor.secondary)
                }
                Spacer()
                if store.needsReadAuthorization {
                    Button("授权读取…") { store.authorizeRead() }
                        .buttonStyle(HarborGlassButtonStyle(height: 27))
                }
                if store.needsShortcutAuthorization {
                    Button("授权快捷键…") { store.authorizeShortcut() }
                        .buttonStyle(HarborPrimaryButtonStyle(tint: palette.selectionFill(for: scheme), height: 27))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .harborCard(radius: 14, fill: HarborColor.surface)
        }
    }
}

// MARK: - Overview

struct HarborOverviewPage: View {
    @ObservedObject var store: DeviceStore
    @ObservedObject var appearance: AppearanceStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                HarborPageHeader("概览", "所有设备，一个港湾") {
                    HarborRescanButton(store: store)
                    HarborRefreshButton(store: store)
                }
                HarborPermissionBanner(store: store, palette: appearance.palette)
                HarborHeroCard(store: store, palette: appearance.palette)

                HarborSectionHeader("显示器", count: store.displays.count) {
                    EmptyView()
                }
                if store.displays.isEmpty {
                    HarborEmptyState(symbol: "display", title: "暂无显示器",
                                     detail: "连接支持 DDC/CI 的外接显示器后会自动出现")
                } else {
                    ForEach(DeviceOrder.sorted(store.displays)) { device in
                        HarborDisplayCard(store: store, device: device, palette: appearance.palette)
                    }
                }

                HarborSectionHeader("2.4G 设备", count: store.wireless.count) {
                    HarborLayoutSwitcher(appearance: appearance, palette: appearance.palette)
                }
                HarborDeviceCollection(store: store, devices: store.wireless,
                                       palette: appearance.palette, layout: appearance.layout)

                if !store.bluetooth.isEmpty {
                    HarborSectionHeader("蓝牙设备", count: store.bluetooth.count)
                    HarborDeviceCollection(store: store, devices: store.bluetooth,
                                           palette: appearance.palette, layout: appearance.layout,
                                           showMapping: false)
                }
            }
            .padding(.horizontal, 26)
            .padding(.top, 18)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
    }
}

// MARK: - All devices

struct HarborDeviceGroupPage: View {
    @ObservedObject var store: DeviceStore
    @ObservedObject var appearance: AppearanceStore
    @ObservedObject var router: AppRouter

    private var groups: [DeviceGroup] { store.groups(for: appearance.grouping) }

    /// The selected group, or the first one when the CLI opened `--section devices`.
    private var current: DeviceGroup? {
        if let group = router.group {
            return groups.first { $0.key == group }
        }
        return groups.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                if let current {
                    HarborPageHeader(current.title, subtitle(current)) {
                        if !current.isDisplay {
                            HarborLayoutSwitcher(appearance: appearance, palette: appearance.palette)
                        }
                        HarborRescanButton(store: store)
                        HarborRefreshButton(store: store)
                    }
                    HarborPermissionBanner(store: store, palette: appearance.palette)

                    if current.isDisplay {
                        displays
                    } else {
                        HarborDeviceCollection(store: store,
                                               devices: store.devices(in: current.key),
                                               palette: appearance.palette,
                                               layout: appearance.layout,
                                               showMapping: !isBluetooth(current.key))
                    }
                } else {
                    HarborPageHeader("设备", "当前分组已经没有设备") {
                        HarborRescanButton(store: store)
                        HarborRefreshButton(store: store)
                    }
                    HarborEmptyState(symbol: "rectangle.stack.badge.minus",
                                     title: "分组已为空",
                                     detail: "设备断开或移除后，这个分组会自动隐藏；回到概览可以查看其他分组。")
                    Button("返回概览") { router.section = .overview; router.group = nil }
                        .buttonStyle(HarborPrimaryButtonStyle(tint: appearance.palette.accent, height: 28))
                }
            }
            .padding(.horizontal, 26)
            .padding(.top, 18)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private var displays: some View {
        ForEach(DeviceOrder.sorted(store.displays)) { device in
            HarborDisplayCard(store: store, device: device, palette: appearance.palette)
        }
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(appearance.palette.accent)
            Text("显示器需要在 OSD 菜单中开启 DDC/CI，并优先直连 HDMI / DisplayPort / USB-C。写入失败或回读不一致时，对应滑块会自动停用。")
                .font(.system(size: 9.5))
                .foregroundStyle(HarborColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .harborCard(radius: 14)
    }

    private func subtitle(_ group: DeviceGroup) -> String {
        if group.isDisplay { return "DDC/CI 硬件控制，亮度与音量回读确认" }
        let devices = store.devices(in: group.key)
        let mapped = store.mappedCount(in: devices)
        switch group.key {
        case .wireless:
            return "\(group.count) 台 2.4G 设备 · \(mapped) 台映射到系统电量"
        case .bluetooth:
            return "\(group.count) 台蓝牙设备 · 只读电量"
        case .category:
            return "\(group.count) 台\(group.title) · \(mapped) 台映射到系统电量"
        case .display:
            return "DDC/CI 硬件控制，亮度与音量回读确认"
        }
    }

    private func isBluetooth(_ key: DeviceGroupKey) -> Bool {
        if case .bluetooth = key { return true }
        return false
    }
}

// MARK: - Displays

struct HarborDisplaysPage: View {
    @ObservedObject var store: DeviceStore
    @ObservedObject var appearance: AppearanceStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                HarborPageHeader("显示器", "DDC/CI 硬件控制，亮度与音量回读确认") {
                    HarborRescanButton(store: store)
                    HarborRefreshButton(store: store)
                }
                if store.displays.isEmpty {
                    HarborEmptyState(symbol: "display", title: "暂无显示器",
                                     detail: "连接支持 DDC/CI 的外接显示器后会自动出现")
                } else {
                    ForEach(DeviceOrder.sorted(store.displays)) { device in
                        HarborDisplayCard(store: store, device: device, palette: appearance.palette)
                    }
                }

                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(appearance.palette.accent)
                    Text("显示器需要在 OSD 菜单中开启 DDC/CI，并优先直连 HDMI / DisplayPort / USB-C。写入失败或回读不一致时，对应滑块会自动停用。")
                        .font(.system(size: 9.5))
                        .foregroundStyle(HarborColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .harborCard(radius: 14)
            }
            .padding(.horizontal, 26)
            .padding(.top, 18)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
    }
}