import Foundation
import AppKit
import Combine
import BatteryHarborCore

/// One row the SwiftUI layer renders, regardless of which engine produced it.
struct UIDevice: Identifiable, Equatable {
    enum Kind { case display, wireless, bluetooth }

    let id: String
    let kind: Kind
    var name: String
    var category: String
    var status: String
    var percent: Int?
    var charging: Bool?
    var full: Bool?
    var fresh: Bool
    var connected: Bool
    var mapped: Bool
    var selectable: Bool
    var updated: Date?
    var brightness: Double?
    var volume: Double?
    var brightnessEnabled: Bool
    var volumeEnabled: Bool
    var scanning: Bool
    /// Left/right/case detail for Apple audio devices (AirPods), where one percentage
    /// cannot tell the whole story.
    var batteryDetail: String? = nil

    var isBluetooth: Bool { kind == .bluetooth }

    var symbol: String {
        switch category {
        case "Display": return "display"
        case "Keyboard": return "keyboard"
        case "Mouse": return "computermouse"
        case "System": return "computermouse"
        case "Gamepad": return "gamecontroller"
        case "Joystick": return "arcade.stick.console"
        case "Remote": return "appletvremote.gen1"
        case "Headset": return "headphones"
        case "Trackpad": return "rectangle.and.hand.point.up.left"
        default: return "cable.connector"
        }
    }

    var caption: String {
        guard let updated else { return "尚未读取" }
        let clock = DateFormatter.localizedString(from: updated, dateStyle: .none, timeStyle: .short)
        return fresh || isBluetooth ? "更新于 \(clock)" : "上次读取 \(clock)"
    }

    var charge: ChargeState { ChargeState(charging: charging, full: full) }

    /// The charge state worth drawing a bolt for. "未充电" is the normal resting state and
    /// "unknown" means the protocol told us nothing — neither deserves a marker, so they collapse
    /// to nil and the UI simply draws nothing. Only on-power states (charging / full) show a bolt.
    var chargeIndicator: ChargeState? {
        guard connected, fresh || isBluetooth else { return nil }
        switch charge {
        case .charging, .full: return charge
        case .discharging, .unknown: return nil
        }
    }
}

/// Shared ordering for every device list: live/online devices first, offline last, and
/// otherwise keep the order the engine published so rows only move when they go offline.
enum DeviceOrder {
    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func isOnline(_ device: UIDevice) -> Bool {
        if device.kind == .display { return device.connected }
        return device.connected && device.fresh
    }

    /// "25 小时", "35 分钟", "3 天" — how long since the last battery sample.
    static func signalAge(_ device: UIDevice) -> String? {
        guard let updated = device.updated else { return nil }
        let seconds = max(0, Date().timeIntervalSince(updated))
        if seconds < 90 { return "刚刚" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) 分钟" }
        let hours = Int(seconds / 3600)
        if hours < 48 { return "\(hours) 小时" }
        return "\(Int(seconds / 86400)) 天"
    }

    /// Receiver/host connection and the device's own radio are two different things.
    /// Returns nil for online devices and for displays.
    static func offlineState(_ device: UIDevice) -> (status: String, detail: String, compact: String)? {
        guard device.kind != .display, !isOnline(device) else { return nil }
        if let batteryDetail = device.batteryDetail {
            return ("系统蓝牙 · 上次电量", batteryDetail, "系统蓝牙 · \(batteryDetail)")
        }
        let age = signalAge(device)
        let ageText = age.map { "\($0)没有收到信号" } ?? "尚未读取"
        let last = device.updated.map { "上次 \(clock.string(from: $0))" } ?? "尚未读取"
        let shortAge = age.map { "\($0)无信号" } ?? "无信号"
        switch device.kind {
        case .wireless:
            if device.connected {
                return ("接收器在线 · 设备已离线", "\(ageText) · \(last)", "接收器在线 · \(shortAge)")
            }
            return ("接收器未连接", device.updated == nil ? "尚未读取" : last,
                    device.updated == nil ? "接收器未连接" : "接收器未连接 · \(last)")
        case .bluetooth:
            if device.connected {
                return ("蓝牙在线 · 设备已离线", "\(ageText) · \(last)", "蓝牙在线 · \(shortAge)")
            }
            return ("蓝牙未连接", device.updated == nil ? "尚未读取" : last,
                    device.updated == nil ? "蓝牙未连接" : "蓝牙未连接 · \(last)")
        case .display:
            return nil
        }
    }

    static func sorted(_ devices: [UIDevice]) -> [UIDevice] {
        devices.enumerated().sorted { lhs, rhs in
            let lhsOnline = isOnline(lhs.element)
            let rhsOnline = isOnline(rhs.element)
            if lhsOnline != rhsOnline { return lhsOnline }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
}

@MainActor
final class DeviceStore: ObservableObject {
    @Published var displays: [UIDevice] = []
    @Published var wireless: [UIDevice] = []
    @Published var bluetooth: [UIDevice] = []
    @Published var needsReadAuthorization = false
    @Published var needsShortcutAuthorization = false
    @Published var inputAccess = 0
    @Published var mediaKeysAuthorized = false
    @Published var reportInterval: Double = 3600
    @Published var autoStart = false
    @Published var autoStartNeedsApproval = false
    @Published var chargeReminderThreshold = 20
    @Published var panelScope: PanelDeviceScope = .all

    let engine: BatteryEngine
    let displayController: DisplayController
    let bluetoothBattery: BluetoothBattery
    let appleBattery: AppleBatteryScanner
    private let isDemo: Bool
    private var timer: Timer?
    private var appleCancellable: AnyCancellable?

    init(engine: BatteryEngine, displayController: DisplayController, bluetoothBattery: BluetoothBattery,
         demo: Bool = false) {
        self.engine = engine
        self.displayController = displayController
        self.bluetoothBattery = bluetoothBattery
        self.isDemo = demo
        let appleBattery = AppleBatteryScanner()
        self.appleBattery = appleBattery
        guard !demo else {
            DemoData.apply(to: self)
            return
        }
        appleBattery.start()
        appleCancellable = appleBattery.$devices
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reload() }
        reload()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    convenience init(demo: Bool) {
        self.init(engine: BatteryEngine(), displayController: DisplayController(),
                  bluetoothBattery: BluetoothBattery(), demo: demo)
    }

    func reload() {
        guard !isDemo else { return }
        let displays = customize(displayController.snapshot.map { row in
            UIDevice(id: row.id, kind: .display, name: row.name, category: "Display", status: row.status,
                     percent: nil, charging: nil, full: nil, fresh: row.connected,
                     connected: row.connected, mapped: row.mappingEnabled, selectable: true,
                     updated: row.updated,
                     brightness: row.brightness?.percent, volume: row.volume?.percent,
                     brightnessEnabled: row.brightness != nil && row.brightnessError == nil && !row.scanning,
                     volumeEnabled: row.volume != nil && row.volumeError == nil && !row.scanning,
                     scanning: row.scanning)
        })
        let wireless = customize(engine.snapshot.map { row in
            UIDevice(id: row.id, kind: .wireless, name: row.name, category: row.category, status: row.status,
                     percent: row.sample?.percent, charging: row.sample?.charging,
                     full: row.sample?.full, fresh: row.fresh, connected: row.connected,
                     mapped: row.mapped, selectable: row.selectable, updated: row.sample?.updated,
                     brightness: nil, volume: nil, brightnessEnabled: false, volumeEnabled: false, scanning: false)
        })
        var bluetoothRows = bluetoothBattery.snapshot.map { row in
            UIDevice(id: row.id, kind: .bluetooth, name: row.name, category: row.category, status: row.status,
                     percent: row.sample.percent, charging: row.sample.charging, full: row.sample.full,
                     fresh: row.fresh, connected: row.connected, mapped: false, selectable: false,
                     updated: row.sample.updated, brightness: nil, volume: nil,
                     brightnessEnabled: false, volumeEnabled: false, scanning: false)
        }
        // Apple audio devices come from system_profiler; drop a duplicate BLE row with
        // the same name so AirPods don't appear twice.
        let appleNames = Set(appleBattery.devices.map { $0.name.lowercased() })
        if !appleNames.isEmpty {
            bluetoothRows.removeAll { appleNames.contains($0.name.lowercased()) }
            bluetoothRows.append(contentsOf: appleBattery.devices)
        }
        let bluetooth = customize(bluetoothRows)
        // A 1 Hz reload that republishes identical arrays redraws the whole window every
        // second; compare first so an idle app costs nothing.
        assign(\.displays, displays)
        assign(\.wireless, wireless)
        assign(\.bluetooth, bluetooth)
        assign(\.needsReadAuthorization, wireless.contains { $0.status.contains("访问被拒绝") })
        assign(\.inputAccess, Int(engine.hidAccess.rawValue))
        assign(\.mediaKeysAuthorized, displayController.mediaKeysAuthorized)
        assign(\.needsShortcutAuthorization, !displayController.mediaKeysAuthorized
            && displays.contains { $0.mapped && $0.connected })
        assign(\.reportInterval, Preferences.interval)
        assign(\.autoStart, Preferences.autoStart)
        assign(\.autoStartNeedsApproval, LoginItem.needsApproval)
        assign(\.chargeReminderThreshold, Preferences.chargeReminderThreshold)
        assign(\.panelScope, PanelDeviceScope(rawValue: Preferences.panelScope) ?? .all)
    }

    private func assign<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<DeviceStore, T>, _ value: T) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }

    /// Applies user renames and removes devices hidden with "delete". Kept in reload so
    /// every engine snapshot goes through the same filter.
    private func customize(_ devices: [UIDevice]) -> [UIDevice] {
        let hidden = Set(Preferences.hiddenDeviceIDs)
        let names = Preferences.deviceNames
        return devices.compactMap { device in
            guard !hidden.contains(device.id) else { return nil }
            var copy = device
            if let name = names[device.id], !name.isEmpty { copy.name = name }
            return copy
        }
    }

    func renameDevice(_ device: UIDevice, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var names = Preferences.deviceNames
        if trimmed.isEmpty { names.removeValue(forKey: device.id) }
        else { names[device.id] = trimmed }
        Preferences.deviceNames = names
        reload()
    }

    func deleteDevice(_ device: UIDevice) {
        var hidden = Set(Preferences.hiddenDeviceIDs)
        hidden.insert(device.id)
        Preferences.hiddenDeviceIDs = Array(hidden)
        reload()
    }

    /// Clears the delete list, rescans every source, and restores devices that are still
    /// present. User renames are kept.
    func rescan() {
        Preferences.hiddenDeviceIDs = []
        engine.kick()
        displayController.refreshControls()
        bluetoothBattery.refresh()
        appleBattery.refresh()
        reload()
    }

    var all: [UIDevice] { displays + wireless + bluetooth }
    var healthyCount: Int {
        all.filter { $0.connected && !$0.status.contains("请检查") && !$0.status.contains("未收到") }.count
    }
    var mappedCount: Int { all.filter { $0.mapped }.count }

    // MARK: actions
    func setMapping(_ enabled: Bool, for device: UIDevice) {
        switch device.kind {
        case .display: displayController.setMapping(enabled, identity: device.id)
        case .wireless: Preferences.setMapped(device.id, enabled); engine.settingsChanged()
        case .bluetooth: break
        }
        reload()
    }
    func refreshAll() {
        engine.kick()
        displayController.refreshControls()
        bluetoothBattery.refresh()
        appleBattery.refresh()
        reload()
    }
    func refresh(_ device: UIDevice) {
        switch device.kind {
        case .wireless: engine.refresh(identity: device.id)
        case .display: displayController.refreshControls()
        case .bluetooth:
            bluetoothBattery.refresh()
            appleBattery.refresh()
        }
    }
    func setInterval(_ interval: Double) {
        Preferences.interval = interval
        engine.kick()
        reload()
    }
    func setAutoStart(_ enabled: Bool) {
        LoginItem.setEnabled(enabled)
        reload()
    }
    func setChargeReminderThreshold(_ value: Int) {
        Preferences.chargeReminderThreshold = value
        chargeReminderThreshold = value
    }
    func setPanelScope(_ scope: PanelDeviceScope) {
        Preferences.panelScope = scope.rawValue
        panelScope = scope
    }
    func authorizeRead() {
        if IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) { engine.kick() }
        else { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!) }
        reload()
    }
    func authorizeShortcut() {
        displayController.authorizeMediaKeys()
        reload()
    }
    func requestPermissions() {
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        _ = IOHIDRequestAccess(kIOHIDRequestTypePostEvent)
        displayController.authorizeMediaKeys()
        reload()
    }
    func openLoginItems() { LoginItem.openSettings() }
    func setDisplay(_ device: UIDevice, code: UInt8, percent: Double) {
        displayController.setPercent(percent, code: code, identity: device.id)
    }
}