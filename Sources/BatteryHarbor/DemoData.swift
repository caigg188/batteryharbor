import Foundation

/// Fixed, plausible sample data for README screenshots and UI previews.
/// It never touches HID, DDC, Bluetooth or user defaults.
@MainActor
enum DemoData {
    private static let updated = Date()

    private static func battery(
        id: String, kind: UIDevice.Kind, name: String, category: String, status: String,
        percent: Int?, charging: Bool? = nil, full: Bool? = nil, mapped: Bool, selectable: Bool = true,
        connected: Bool = true, fresh: Bool = true, updated: Date? = nil
    ) -> UIDevice {
        UIDevice(id: id, kind: kind, name: name, category: category, status: status,
                 percent: percent, charging: charging, full: full, fresh: fresh, connected: connected,
                 mapped: mapped, selectable: selectable, updated: updated ?? self.updated,
                 brightness: nil, volume: nil, brightnessEnabled: false, volumeEnabled: false, scanning: false)
    }

    private static var displays: [UIDevice] {
        [UIDevice(id: "display:demo-dell-s2725qs", kind: .display, name: "Dell S2725QS",
                  category: "Display", status: "DDC 已读取", percent: nil, charging: nil, full: nil,
                  fresh: true, connected: true, mapped: true, selectable: true, updated: updated,
                  brightness: 65, volume: 40, brightnessEnabled: true, volumeEnabled: true, scanning: false)]
    }

    private static let minutesAgo = { (m: Double) in Date().addingTimeInterval(-m * 60) }

    private static var wireless: [UIDevice] {
        [
            // Charge state known and charging.
            battery(id: "demo:046d:c547:1", kind: .wireless, name: "G304 X LIGHTSPEED",
                    category: "Mouse", status: "已映射到系统电量", percent: 87, charging: true, mapped: true),
            // Razer: vendor dongle reports no charge state → no chip shown (not "未充电").
            battery(id: "demo:1532:00c1:0", kind: .wireless, name: "Razer Viper V3 Pro",
                    category: "Mouse", status: "已读取，未选择映射", percent: 18, mapped: false),
            // Full is a protocol state bit here.
            battery(id: "demo:3837:1015:0", kind: .wireless, name: "MCHOSE K87 V3",
                    category: "Keyboard", status: "已映射到系统电量", percent: 100, full: true, mapped: true),
            // Discharging, known.
            battery(id: "demo:3710:5406:0", kind: .wireless, name: "Pulsar X2 CrazyLight Mini",
                    category: "Mouse", status: "已读取，未选择映射", percent: 64, charging: false, mapped: false),
            // Offline: receiver present, device asleep; stale sample two hours old.
            battery(id: "demo:046d:c548:2", kind: .wireless, name: "MX Master 3S",
                    category: "Mouse", status: "上次读取", percent: 42, charging: false,
                    mapped: false, connected: true, fresh: false, updated: minutesAgo(122)),
        ]
    }

    private static var bluetooth: [UIDevice] {
        [battery(id: "bt:demo-keychron-k3-max", kind: .bluetooth, name: "Keychron K3 Max",
                 category: "Keyboard", status: "已连接 · 蓝牙电量", percent: 76, mapped: false, selectable: false)]
    }

    /// Four devices for UI thumbnails (settings previews). Decorative only.
    static var previewDevices: [UIDevice] {
        [
            battery(id: "preview:1", kind: .wireless, name: "G304 X LIGHTSPEED", category: "Mouse",
                    status: "已映射到系统电量", percent: 87, charging: true, mapped: true),
            battery(id: "preview:2", kind: .wireless, name: "MCHOSE K87 V3", category: "Keyboard",
                    status: "已映射到系统电量", percent: 100, full: true, mapped: true),
            battery(id: "preview:3", kind: .wireless, name: "Razer Viper V3 Pro", category: "Mouse",
                    status: "已读取", percent: 18, charging: false, mapped: false),
            battery(id: "preview:4", kind: .bluetooth, name: "Keychron K3 Max", category: "Keyboard",
                    status: "已连接 · 蓝牙电量", percent: 76, mapped: false, selectable: false),
        ]
    }

    static func apply(to store: DeviceStore) {
        store.displays = displays
        store.wireless = wireless
        store.bluetooth = bluetooth
        store.needsReadAuthorization = false
        store.needsShortcutAuthorization = false
        store.inputAccess = 0
        store.mediaKeysAuthorized = true
        store.reportInterval = 3600
        // Launch at login is on by default, so the demo shows it on.
        store.autoStart = true
        store.autoStartNeedsApproval = false
        store.autoStartUnavailable = false
    }
}