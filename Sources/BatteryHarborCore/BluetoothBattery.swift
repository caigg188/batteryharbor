import Foundation
import CoreBluetooth
import Combine
import IOKit.hid

/// The scanning feature can be unavailable independently of a peripheral's link or cache.
public enum BluetoothScanState: String, Codable, Sendable {
    case notDetermined
    case denied
    case restricted
    case poweredOff
    case unsupported
    case initializing
    case ready

    var legacyStatus: String {
        switch self {
        case .denied: return "蓝牙权限未授权：系统设置 → 隐私与安全性 → 蓝牙"
        case .restricted: return "系统限制了蓝牙访问"
        case .unsupported: return "此 Mac 不支持蓝牙低功耗"
        case .poweredOff: return "蓝牙已关闭"
        default: return ""
        }
    }

    static func resolve(authorization: CBManagerAuthorization, state: CBManagerState?) -> Self {
        switch authorization {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .restricted: return .restricted
        case .allowedAlways:
            switch state {
            case .poweredOn: return .ready
            case .poweredOff: return .poweredOff
            case .unsupported: return .unsupported
            case .unauthorized: return .denied
            default: return .initializing
            }
        @unknown default: return .initializing
        }
    }
}

public struct BluetoothRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var category: String
    public var sample: DeviceSample?
    public var connected: Bool
    public var fresh: Bool
    public var status: String
    public var reportedTime: BatteryTimeStatus?
    public var singleBattery = true
    public var isBluetooth: Bool { true }
}

/// BLE HID batteries. macOS exposes no battery for most BLE keyboards through IOHID, but the
/// standard Battery Service (0x180F / 0x2A19) is readable over GATT; readings are cached so a
/// sleeping device keeps a value instead of an error.
///
/// The link state and the reading are tracked separately: a keyboard that is connected but has
/// not pushed a new level yet must still show as online, and a keyboard that slept must be
/// re-read as soon as it comes back instead of keeping a stale value until the app restarts.
///
/// Concurrency contract (`@unchecked Sendable`):
/// - CoreBluetooth state (`central`, `peripherals`, `batteryCharacteristic`, `lastRead`,
///   `sampledThisConnection`, `categoryCache`, `timer`) is confined to the main queue: the
///   manager is created with `queue: .main`, so every delegate callback arrives there, and
///   `start()`/`stop()`/`refresh()` are main-queue entry points from the UI and the lifecycle.
/// - The cache and the published rows are shared: `cache` and `rows` are read and written
///   under `lock`, and rows are immutable values so a reader never sees a half-built row.
///   `publish()` reads the CoreBluetooth side only from the main queue, which is why it can
///   take a consistent snapshot without also holding a lock across the callback.
public final class BluetoothBattery: NSObject, @unchecked Sendable {
    public static let errorGrace: TimeInterval = 1800
    /// How often a connected peripheral is asked for its level again. Notifications cover the
    /// devices that push; this covers the ones that only answer a read.
    public static let readInterval: TimeInterval = 60
    /// A reading older than this is shown as stale even while the link is up.
    public static let staleAfter: TimeInterval = 1800

    private let service = CBUUID(string: "180F")
    private let battery = CBUUID(string: "2A19")
    private let timeStatus = CBUUID(string: "2BEE")
    private var timeCharacteristics: [UUID: CBCharacteristic] = [:]
    private var lastTimeRead: [UUID: Date] = [:]
    private var reportedTimes: [UUID: BatteryTimeStatus] = [:]
    private let changes = PassthroughSubject<[BluetoothRow], Never>()
    public var rowChanges: AnyPublisher<[BluetoothRow], Never> { changes.eraseToAnyPublisher() }

    private let model = CBUUID(string: "2A24")
    private let genericAccess = CBUUID(string: "180A")
    /// CLI-only GATT inventory: discover every service and read every readable characteristic.
    /// No writes and no notification changes; used by `--ble` when adding a new device.
    public var debugGATT = false

    private var central: CBCentralManager?
    private var cache: [String: [String: Any]] = [:]
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var batteryCharacteristic: [UUID: CBCharacteristic] = [:]
    private var lastRead: [UUID: TimeInterval] = [:]
    private var sampledThisConnection: Set<UUID> = []
    private var categoryCache: [String: String] = [:]
    private var timer: Timer?
    private let lock = NSLock()
    private var rows: [BluetoothRow] = []
    private var managerState: CBManagerState?
    /// Names of devices the Mac knows (paired/connected according to `system_profiler`).
    /// `retrieveConnectedPeripherals` is system-wide: it also returns phones and other
    /// devices macOS keeps connected for Continuity. Until this allowlist is resolved we
    /// accept any non-personal device; once it is, a new peripheral must be known or have
    /// been read successfully before it is adopted.
    private var knownNames: Set<String> = []
    private var knownNamesResolved = false

    /// Reading the permission does not instantiate a CBCentralManager or request an alert.
    public var scanState: BluetoothScanState {
        lock.lock(); let state = managerState; lock.unlock()
        return BluetoothScanState.resolve(authorization: CBManager.authorization, state: state)
    }
    public var status: String { scanState.legacyStatus }

    /// Checking authorization does not create a manager. The UI can resume an already
    /// authorized feature on launch without displaying the first-use system prompt.
    public var canStartWithoutPrompt: Bool { CBManager.authorization == .allowedAlways }

    public func refreshAuthorization() {
        switch CBManager.authorization {
        case .allowedAlways: start()
        case .denied, .restricted:
            if timer != nil || !peripherals.isEmpty { stop() }
        default:
            break  // A first-use prompt may still be in flight; do not create a manager here.
        }
    }

    public override init() {
        super.init()
        if let stored = UserDefaults.standard.dictionary(forKey: Preferences.bluetoothKey) as? [String: [String: Any]] {
            cache = stored
        }
        purgePersonalCache()  // Older builds cached phones returned by the system-wide API.
        publish()  // Seed offline cache rows without creating a manager or opening Bluetooth.
    }

    /// Replaces the `system_profiler` allowlist. Passing `nil` means the source could not be
    /// read this round (keep the previous policy); an empty set is a resolved "no known
    /// devices". Main-queue entry point, like `start()` / `refresh()`.
    public func updateKnownNames(_ names: Set<String>?) {
        guard let names else { return }
        let normalized = Set(names.map(AppleDeviceClassifier.normalizedName).filter { !$0.isEmpty })
        guard normalized != knownNames || !knownNamesResolved else { return }
        knownNames = normalized
        knownNamesResolved = true
        purgePersonalCache()
        dropDisallowedPeripherals()
        publish()
    }

    /// The ownership policy shared by the live-link path and the cached-row path.
    /// Internal so the phantom-device rules can be tested without a Bluetooth radio.
    static func isAllowed(name: String?, knownNames: Set<String>, resolved: Bool,
                          cached: Bool, linked: Bool, hasReading: Bool = false) -> Bool {
        if let name, AppleDeviceClassifier.isPersonalDeviceName(name) { return false }
        guard let name, !name.isEmpty else { return false }
        if !resolved { return true }
        // `system_profiler` answered but listed nothing: do not hide every accessory just
        // because the paired list is empty (some Macs report no devices in this section).
        if knownNames.isEmpty { return true }
        if knownNames.contains(AppleDeviceClassifier.normalizedName(name)) { return true }
        // A device this app has already read a battery from is ours, even if the profiler no
        // longer lists it (e.g. a BLE keyboard that macOS does not keep in its paired list).
        // Without this, a real accessory would vanish the moment it reconnects.
        if cached && hasReading { return true }
        // An offline cached row is useful history even if the device is not paired now.
        // A new live link, however, must be known or previously read; that is the gate that
        // keeps a system-connected stranger's device out of the list.
        return cached && !linked
    }

    private static func hasBatteryReading(_ entry: [String: Any]?) -> Bool {
        guard let percent = (entry?["percent"] as? NSNumber)?.intValue else { return false }
        return (0...100).contains(percent)
    }

    private func isAllowed(_ peripheral: CBPeripheral, identity: String) -> Bool {
        let cached = cache[identity]
        let cachedName = cached?["name"] as? String
        if let cachedName, AppleDeviceClassifier.isPersonalDeviceName(cachedName) { return false }
        return Self.isAllowed(name: peripheral.name ?? cachedName, knownNames: knownNames,
                              resolved: knownNamesResolved, cached: cached != nil, linked: true,
                              hasReading: Self.hasBatteryReading(cached))
    }

    private func isAllowedCached(identity: String, name: String?) -> Bool {
        Self.isAllowed(name: name, knownNames: knownNames, resolved: knownNamesResolved,
                       cached: true, linked: false)
    }

    /// Drops cached rows for phones/watches/Macs that older builds adopted through the
    /// system-wide connected-peripheral API. Cached accessory rows are kept so offline
    /// devices still show their last reading.
    private func purgePersonalCache() {
        lock.lock()
        let before = cache.count
        cache = cache.filter { entry in
            guard let name = entry.value["name"] as? String else { return true }
            return !AppleDeviceClassifier.isPersonalDeviceName(name)
        }
        let changed = cache.count != before
        lock.unlock()
        if changed { persist() }
    }

    private func dropDisallowedPeripherals() {
        for (identifier, peripheral) in peripherals {
            let identity = "bt:" + identifier.uuidString
            guard !isAllowed(peripheral, identity: identity) else { continue }
            central?.cancelPeripheralConnection(peripheral)
            forgetConnection(identifier)
        }
    }

    /// Created on first use: a screenshot or a preference-only launch must not touch Bluetooth.
    private func ensureCentral() -> CBCentralManager {
        if let central { return central }
        let manager = CBCentralManager(delegate: nil, queue: .main,
                                       options: [CBCentralManagerOptionShowPowerAlertKey: false])
        central = manager
        manager.delegate = self
        return manager
    }

    deinit {
        // The timer lives on the main run loop; invalidating it from another thread is not
        // defined, and `deinit` can run anywhere. Hop when that is the case.
        if let timer {
            if Thread.isMainThread {
                timer.invalidate()
            } else {
                DispatchQueue.main.async { timer.invalidate() }
            }
        }
    }

    public var snapshot: [BluetoothRow] { lock.lock(); defer { lock.unlock() }; return rows }

    public func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: Self.readInterval, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    public func stop() {
        timer?.invalidate(); timer = nil
        if central?.state == .poweredOn {
            for peripheral in peripherals.values { central?.cancelPeripheralConnection(peripheral) }
        }
        clearConnections()
        publish()
    }

    private func clearConnections() {
        peripherals.removeAll()
        batteryCharacteristic.removeAll()
        timeCharacteristics.removeAll()
        lastTimeRead.removeAll()
        reportedTimes.removeAll()
        lastRead.removeAll()
        sampledThisConnection.removeAll()
    }

    private func forgetConnection(_ identifier: UUID) {
        peripherals.removeValue(forKey: identifier)
        batteryCharacteristic.removeValue(forKey: identifier)
        timeCharacteristics.removeValue(forKey: identifier)
        lastTimeRead.removeValue(forKey: identifier)
        reportedTimes.removeValue(forKey: identifier)
        lastRead.removeValue(forKey: identifier)
        sampledThisConnection.remove(identifier)
    }

    private func isCurrent(_ peripheral: CBPeripheral) -> Bool {
        CBManager.authorization == .allowedAlways && central?.state == .poweredOn
            && peripherals[peripheral.identifier] === peripheral && peripheral.state == .connected
    }

    /// `force` bypasses the one-minute read cadence, for a user-initiated refresh. It does
    /// not change which devices are eligible; the ownership allowlist still applies.
    public func refresh(force: Bool = false) {
        let central = ensureCentral()
        let authorization = CBManager.authorization
        if authorization == .denied || authorization == .restricted {
            if timer != nil || !peripherals.isEmpty { stop() }
            return
        }
        publish()
        guard authorization == .allowedAlways, central.state == .poweredOn else { return }
        let connected = central.retrieveConnectedPeripherals(withServices: [service])
        let now = Date().timeIntervalSince1970
        // `retrieveConnectedPeripherals` is system-wide, so it can include a phone or tablet
        // that macOS connected for Continuity. Drop those (and anything not in the paired
        // allowlist) before touching a link, so the app never adopts a stranger's device.
        dropDisallowedPeripherals()
        for peripheral in connected {
            let identity = "bt:" + peripheral.identifier.uuidString
            guard isAllowed(peripheral, identity: identity) else { continue }
            if let known = peripherals[peripheral.identifier] {
                // Already ours: re-read on the poll cadence instead of waiting for a notification
                // that some devices never send.
                if known.state != .disconnected {
                    if known.state == .connected,
                       force || now - (lastRead[peripheral.identifier] ?? 0) >= Self.readInterval {
                        readBattery(known)
                    }
                    continue
                }
                forgetConnection(peripheral.identifier)
            }
            peripheral.delegate = self
            peripherals[peripheral.identifier] = peripheral
            central.connect(peripheral, options: nil)
        }
        // Drop links the system no longer lists, so the next wake-up reconnects instead of being
        // skipped because a stale object is still in the table.
        let live = Set(connected.map(\.identifier))
        for (identifier, peripheral) in peripherals
        where peripheral.state == .disconnected && !live.contains(identifier) {
            forgetConnection(identifier)
        }
    }

    private func readBattery(_ peripheral: CBPeripheral) {
        guard peripheral.state == .connected else { return }
        let now = Date(), id = peripheral.identifier
        lastRead[id] = now.timeIntervalSince1970
        if let time = timeCharacteristics[id], time.properties.contains(.read),
           BatteryTimeStatus.needsRefresh(lastRequest: lastTimeRead[id], report: reportedTimes[id], now: now) {
            lastTimeRead[id] = now
            peripheral.readValue(for: time)
        }
        if let characteristic = batteryCharacteristic[peripheral.identifier] {
            peripheral.readValue(for: characteristic)
        } else {
            peripheral.discoverServices([service, genericAccess])
        }
    }

    private func publish() {
        let now = Date().timeIntervalSince1970
        let linked = Dictionary(uniqueKeysWithValues: peripherals.values.filter { peripheral in
            let identity = "bt:" + peripheral.identifier.uuidString
            return isCurrent(peripheral) && isAllowed(peripheral, identity: identity)
        }.map {
            ("bt:" + $0.identifier.uuidString, $0)
        })
        lock.lock()
        let entries = cache.filter { entry in
            isAllowedCached(identity: entry.key, name: entry.value["name"] as? String)
        }
        lock.unlock()
        var result: [BluetoothRow] = []
        for identity in Set(entries.keys).union(linked.keys) {
            let peripheral = linked[identity]
            var entry = entries[identity] ?? [:]
            if let peripheral, entry["name"] == nil {
                let name = peripheral.name ?? "蓝牙设备"
                entry["name"] = name
                entry["category"] = category(forProduct: name)
            }
            guard var row = Self.row(identity: identity, entry: entry, linked: peripheral != nil,
                                     sampled: peripheral.map { sampledThisConnection.contains($0.identifier) } ?? false,
                                     now: now) else { continue }
            if let peripheral {
                row.singleBattery = peripheral.services?.filter { $0.uuid == service }.count == 1
                if row.singleBattery, row.fresh, let time = reportedTimes[peripheral.identifier],
                   time.isFresh(at: Date(timeIntervalSince1970: now)) {
                    row.reportedTime = time
                    if time.charging { row.sample?.charging = true }
                }
            }
            result.append(row)
        }
        result.sort { $0.name < $1.name }
        lock.lock()
        let changed = rows != result
        rows = result
        lock.unlock()
        if changed { changes.send(result) }
    }

    /// One cached entry plus the live link state becomes one row. Pure so the status rules can
    /// be tested without a Bluetooth radio.
    static func row(identity: String, entry: [String: Any], linked: Bool, sampled: Bool, now: TimeInterval) -> BluetoothRow? {
        let stamp = (entry["updated"] as? NSNumber)?.doubleValue
        let percent = (entry["percent"] as? NSNumber)?.intValue
        let sample: DeviceSample? = if let stamp, stamp.isFinite, stamp > 0,
                                       let percent, (0...100).contains(percent) {
            DeviceSample(reading: BatteryReading(percent: percent), at: Date(timeIntervalSince1970: stamp))
        } else { nil }
        guard linked || sample != nil else { return nil }
        let name = entry["name"] as? String ?? "蓝牙设备"
        let category = entry["category"] as? String ?? "Accessory"
        let fresh = linked && sampled && sample.map {
            let age = now - $0.updated.timeIntervalSince1970
            return age >= 0 && age <= staleAfter
        } == true
        let status = if linked {
            fresh ? "已连接 · 蓝牙电量" : "已连接 · 暂无新读数"
        } else { "蓝牙未连接 · 上次电量" }
        return BluetoothRow(id: identity, name: name, category: category, sample: sample,
                            connected: linked, fresh: fresh, status: status)
    }

    private func persist() {
        lock.lock(); let copy = cache; lock.unlock()
        UserDefaults.standard.set(copy, forKey: Preferences.bluetoothKey)
    }

    /// A BLE remote presents itself as a keyboard HID collection (it sends media/voice keys),
    /// so the usage alone would file it under "Keyboard". Name and consumer-page hints are the
    /// only way to tell the two apart before the descriptor is inspected in depth.
    static func looksLikeRemote(_ product: String) -> Bool {
        if product.contains("遥控") { return true }
        let lower = product.lowercased()
        // Whole word only: "Remote-Controlled Mouse" must not become a remote.
        let words = lower.split { !$0.isLetter }
        guard words.contains("remote") else { return false }
        return !lower.contains("mouse") && !lower.contains("keyboard")
    }

    /// Category from the matching BLE HID interface, so the icon reflects the device class.
    private func category(forProduct product: String) -> String {
        if let cached = categoryCache[product] { return cached }
        if Self.looksLikeRemote(product) {
            categoryCache[product] = "Remote"
            return "Remote"
        }
        var result = "Accessory"
        for device in HIDEnumerator.all() {
            guard device.info.transport == "Bluetooth Low Energy", device.info.product == product else { continue }
            switch (device.info.usagePage, device.info.usage) {
            case (1, 6): result = "Keyboard"
            case (1, 2): result = "Mouse"
            case (1, 0x80): result = "System"
            default: continue
            }
            break
        }
        categoryCache[product] = result
        return result
    }
}

extension BluetoothBattery: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        lock.lock(); managerState = central.state; lock.unlock()
        if central.state != .poweredOn { clearConnections() }
        refresh()
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard isCurrent(peripheral) else { return }
        sampledThisConnection.remove(peripheral.identifier)
        publish()
        if debugGATT {
            print("didConnect \(peripheral.name ?? "-") id=\(peripheral.identifier.uuidString)")
        }
        peripheral.discoverServices(debugGATT ? nil : [service, genericAccess])
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        // Let the next poll try again: a keyboard that was asleep when we connected is normal.
        guard peripherals[peripheral.identifier] === peripheral else { return }
        forgetConnection(peripheral.identifier)
        publish()
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        // Keep the cached value; a dropped link is not an error worth showing. The object is
        // dropped so the next wake-up reconnects and re-reads instead of staying stale.
        guard peripherals[peripheral.identifier] === peripheral else { return }
        forgetConnection(peripheral.identifier)
        publish()
    }
}

extension BluetoothBattery: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard isCurrent(peripheral), invalidatedServices.contains(where: { $0.uuid == service }) else { return }
        batteryCharacteristic.removeValue(forKey: peripheral.identifier)
        timeCharacteristics.removeValue(forKey: peripheral.identifier)
        lastTimeRead.removeValue(forKey: peripheral.identifier)
        reportedTimes.removeValue(forKey: peripheral.identifier)
        sampledThisConnection.remove(peripheral.identifier)
        publish()
        peripheral.discoverServices([service, genericAccess])
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, isCurrent(peripheral) else { return }
        for service in peripheral.services ?? [] {
            if debugGATT {
                print("service [\(peripheral.name ?? "-")] \(service.uuid.uuidString)")
            }
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil, isCurrent(peripheral) else { return }
        for characteristic in service.characteristics ?? [] {
            if debugGATT {
                let properties = characteristic.properties
                var flags: [String] = []
                if properties.contains(.read) { flags.append("read") }
                if properties.contains(.write) { flags.append("write") }
                if properties.contains(.writeWithoutResponse) { flags.append("writeNoResp") }
                if properties.contains(.notify) { flags.append("notify") }
                if properties.contains(.indicate) { flags.append("indicate") }
                print("  [\(peripheral.name ?? "-")] \(service.uuid.uuidString) / \(characteristic.uuid.uuidString) props=[\(flags.joined(separator: ","))]")
                if properties.contains(.read) {
                    peripheral.readValue(for: characteristic)
                }
            }
            if characteristic.uuid == battery, service.uuid == self.service {
                batteryCharacteristic[peripheral.identifier] = characteristic
                peripheral.readValue(for: characteristic)
                if characteristic.properties.contains(.notify) {
                    peripheral.setNotifyValue(true, for: characteristic)
                }
            } else if characteristic.uuid == timeStatus, service.uuid == self.service,
                      timeCharacteristics[peripheral.identifier] !== characteristic,
                      peripheral.services?.filter({ $0.uuid == self.service }).count == 1 {
                timeCharacteristics[peripheral.identifier] = characteristic
                if !debugGATT, characteristic.properties.contains(.read) {
                    lastTimeRead[peripheral.identifier] = Date()
                    peripheral.readValue(for: characteristic)
                }
                if !debugGATT, !characteristic.properties.intersection([.notify, .indicate]).isEmpty {
                    peripheral.setNotifyValue(true, for: characteristic)
                }
            } else if characteristic.uuid == model, characteristic.properties.contains(.read) {
                peripheral.readValue(for: characteristic)
            }
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard isCurrent(peripheral) else { return }
        if debugGATT {
            if let error {
                print("  value [\(peripheral.name ?? "-")] \(characteristic.uuid.uuidString) error=\(error.localizedDescription)")
            } else {
                let data = characteristic.value ?? Data()
                let hex = data.map { String(format: "%02x", $0) }.joined(separator: " ")
                print("  value [\(peripheral.name ?? "-")] \(characteristic.uuid.uuidString) len=\(data.count) [\(hex)]")
            }
        }
        if characteristic.uuid == timeStatus {
            guard timeCharacteristics[peripheral.identifier] === characteristic else { return }
            reportedTimes[peripheral.identifier] = error == nil
                ? characteristic.value.flatMap { BatteryTimeStatus(data: $0, at: Date()) } : nil
            publish()
            return
        }
        guard error == nil, let value = characteristic.value, !value.isEmpty else { return }
        let identity = "bt:" + peripheral.identifier.uuidString
        lock.lock()
        var entry = cache[identity] ?? [:]
        lock.unlock()

        if characteristic.uuid == battery {
            guard characteristic.service?.uuid == service,
                  peripheral.services?.contains(where: { $0 === characteristic.service }) == true else { return }
            if peripheral.services?.filter({ $0.uuid == service }).count == 1,
               batteryCharacteristic[peripheral.identifier] !== characteristic { return }
            let percent = Int(value[value.startIndex])
            guard percent <= 100 else { return }
            entry["name"] = entry["name"] ?? (peripheral.name ?? "蓝牙设备")
            if let previous = entry["percent"] as? Int, percent > previous,
               reportedTimes[peripheral.identifier]?.charging == false {
                reportedTimes.removeValue(forKey: peripheral.identifier)
            }
            entry["percent"] = percent
            entry["charging"] = false
            entry["full"] = percent == 100
            entry["updated"] = Date().timeIntervalSince1970
            // Always re-derive: an older build may have cached a wrong category (a remote
            // stored as "Keyboard"), and the per-product cache makes this cheap.
            if let name = entry["name"] as? String {
                entry["category"] = category(forProduct: name)
            }
            lock.lock(); cache[identity] = entry; lock.unlock()
            sampledThisConnection.insert(peripheral.identifier)
            persist()
            publish()
        } else if characteristic.uuid == model {
            if let text = String(data: value, encoding: .utf8), !text.isEmpty {
                // A custom-named phone can slip past the name filter. Its Device Information
                // model (`iPhone16,2`, `Watch7,4`, …) is the second gate: remove the cache
                // row and drop the link instead of publishing a personal device.
                if AppleDeviceClassifier.isPersonalDeviceName(text) {
                    lock.lock(); cache.removeValue(forKey: identity); lock.unlock()
                    persist()
                    forgetConnection(peripheral.identifier)
                    central?.cancelPeripheralConnection(peripheral)
                    publish()
                    return
                }
                if (entry["name"] as? String)?.isEmpty ?? true {
                    entry["name"] = text
                    lock.lock(); cache[identity] = entry; lock.unlock()
                    publish()
                }
            }
        }
    }
}
