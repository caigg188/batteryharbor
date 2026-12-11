import Foundation
import BatteryHarborCore

/// `--apple` prints the Apple-device path without opening Bluetooth: the rows parsed from
/// `system_profiler`, the paired-audio allowlist used to accept BLE advertisements, the
/// personal-device allowlist used by the iPhone/iPad Battery Service reader, and whether
/// the optional USB/Wi-Fi bridge is installed. It answers "why is my iPhone/AirPods (not)
/// in the list" without a debugger.
enum AppleProbeCommand {
    @MainActor
    static func run() -> Int32 {
        guard let data = AppleBatteryScanner.profilerData() else {
            print("system_profiler SPBluetoothDataType failed")
            return 1
        }
        let snapshot = AppleBatteryScanner.parseSnapshot(data, readAccessoryBatteries: SystemAccessoryBattery.read)

        print("Apple devices (system_profiler):")
        if snapshot.devices.isEmpty {
            print("  (none)")
        }
        for device in snapshot.devices {
            var line = "  \(device.name) [\(device.category)]"
            if let percent = device.percent { line += " \(percent)%" }
            line += device.connected ? " · connected" : " · offline"
            if let detail = device.batteryDetail { line += " · \(detail)" }
            print(line)
        }

        print("Paired audio allowlist (BLE advertisements):")
        if snapshot.audioNames.isEmpty {
            print("  (none)")
        }
        for key in snapshot.audioNames.keys.sorted() {
            print("  \(key) → \(snapshot.audioNames[key] ?? "")")
        }

        print("Known Bluetooth names (accessory live-link allowlist):")
        if let known = snapshot.knownNames, !known.isEmpty {
            for name in known.sorted() { print("  \(name)") }
        } else {
            print("  (unresolved or empty)")
        }

        // This list is an allowlist, not a verdict that these devices are "hidden": a
        // personal device with a current reading is shown above. The Bluetooth accessory
        // reader never adopts them; the dedicated personal-device paths below do.
        print("Personal devices (system_profiler; excluded from the accessory list):")
        if snapshot.personalTargets.isEmpty {
            print("  (none)")
        }
        for key in snapshot.personalTargets.keys.sorted() {
            guard let target = snapshot.personalTargets[key] else { continue }
            print("  \(target.displayName) [\(target.kind.rawValue)]\(target.connected ? " · connected" : " · paired/offline")")
        }

        print("Personal Bluetooth battery allowlist (iPhone / iPad):")
        let bluetoothTargets = snapshot.personalTargets.values
            .filter { ApplePersonalDevice.supportsBluetoothBattery($0.kind) }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        if bluetoothTargets.isEmpty {
            print("  (none)")
        }
        for target in bluetoothTargets {
            print("  \(target.displayName) [\(target.kind.rawValue)]")
        }

        print("Apple Watch targets (read through a paired iPhone):")
        if snapshot.watchTargets.isEmpty {
            print("  (none)")
        }
        for target in snapshot.watchTargets {
            print("  \(target.displayName)\(target.model.map { " [\($0)]" } ?? "")")
        }

        print("USB / Wi-Fi bridge (libimobiledevice):")
        if let toolchain = IDeviceToolchain.locate() {
            print("  \(toolchain.root.path) (\(toolchain.layout.rawValue))")
            print("  tools: \(toolchain.summary)")
            if !toolchain.hasCompanionTest {
                print("  note: comptest is missing, so Apple Watch battery is unavailable")
            }
        } else {
            print("  (not installed; iPhone/iPad over USB/Wi-Fi and Watch are unavailable)")
        }
        return 0
    }
}

/// `--idevice` performs one real USB/Wi-Fi/Watch poll and prints the parsed readings. It
/// is the fastest way to check whether a phone trusts this Mac and whether `comptest` can
/// reach its paired Watch.
enum AppleIDeviceProbeCommand {
    static func run() -> Int32 {
        guard let toolchain = IDeviceToolchain.locate() else {
            print("libimobiledevice not found")
            print("Set BATTERYHARBOR_IDEVICE_DIR or install it under Contents/Resources/libimobiledevice.")
            return 1
        }
        print("toolchain: \(toolchain.root.path) [\(toolchain.layout.rawValue)]")
        print("tools: \(toolchain.summary)")
        let result = AppleIDeviceBridge.collect(toolchain: toolchain,
                                                runner: AppleIDeviceBridge.liveRunner)
        print("readings: \(result.readings.count)")
        for key in result.readings.keys.sorted() {
            guard let reading = result.readings[key] else { continue }
            var line = "  \(reading.displayName) [\(reading.kind.rawValue)]"
            line += " \(reading.percent)%"
            if let charging = reading.charging { line += charging ? " charging" : " not charging" }
            line += " · \(reading.source.transportLabel)"
            if let model = reading.model { line += " · \(model)" }
            if let parent = reading.parentName { line += " · via \(parent)" }
            print(line)
        }
        if result.readings.isEmpty {
            print("hint: no USB or network device. For Wi-Fi, connect the iPhone with a data cable once, unlock it, tap Trust, and keep it connected until the app sees it; then unplug and keep both on the same LAN. iOS may also require the phone to be charging.")
        }
        return 0
    }
}
