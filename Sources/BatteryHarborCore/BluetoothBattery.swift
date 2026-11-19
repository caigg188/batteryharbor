import Foundation
import CoreBluetooth
import IOKit.hid

public struct BluetoothRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var category: String
    public var sample: DeviceSample
    public var connected: Bool
    public var fresh: Bool
    public var status: String
    public var isBluetooth: Bool { true }
}

/// BLE HID batteries. macOS exposes no battery for most BLE keyboards through IOHID, but the
/// standard Battery Service (0x180F / 0x2A19) is readable over GATT; readings are cached so a
/// sleeping device keeps a value instead of an error.
public final class BluetoothBattery: NSObject, @unchecked Sendable {
    public static let errorGrace: TimeInterval = 1800
    private static let pollInterval: TimeInterval = 60

    private let service = CBUUID(string: "180F")
    private let battery = CBUUID(string: "2A19")
    private let model = CBUUID(string: "2A24")
    private let genericAccess = CBUUID(string: "180A")

    private var central: CBCentralManager?
    private var cache: [String: [String: Any]] = [:]
    private var reading: [UUID: CBPeripheral] = [:]
    private var timer: Timer?
    private let lock = NSLock()
    private var rows: [BluetoothRow] = []
    public private(set) var status = ""

    public override init() {
        super.init()
        if let stored = UserDefaults.standard.dictionary(forKey: Preferences.bluetoothKey) as? [String: [String: Any]] {
            cache = stored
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

    deinit { timer?.invalidate() }

    public var snapshot: [BluetoothRow] { lock.lock(); defer { lock.unlock() }; return rows }

    public func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    public func stop() {
        timer?.invalidate(); timer = nil
        for peripheral in reading.values { central?.cancelPeripheralConnection(peripheral) }
        reading.removeAll()
    }

    public func refresh() {
        publish()
        let central = ensureCentral()
        guard central.state == .poweredOn else { return }
        let peripherals = central.retrieveConnectedPeripherals(withServices: [service])
        for peripheral in peripherals where reading[peripheral.identifier] == nil {
            peripheral.delegate = self
            reading[peripheral.identifier] = peripheral
            central.connect(peripheral, options: nil)
        }
    }

    private func publish() {
        let now = Date().timeIntervalSince1970
        var result: [BluetoothRow] = []
        for (identity, entry) in cache {
            guard let stamp = (entry["updated"] as? NSNumber)?.doubleValue, stamp > 0 else { continue }
            let updated = Date(timeIntervalSince1970: stamp)
            let percent = (entry["percent"] as? NSNumber)?.intValue
            let age = now - stamp
            let name = entry["name"] as? String ?? "蓝牙设备"
            let category = entry["category"] as? String ?? Self.category(forProduct: name)
            let status = age > Self.errorGrace
                ? "超过 \(Int(Self.errorGrace / 60)) 分钟没有收到电量，请检查键盘开关与蓝牙连接"
                : "已连接 · 蓝牙电量"
            result.append(BluetoothRow(
                id: identity, name: name, category: category,
                sample: DeviceSample(reading: BatteryReading(percent: percent), at: updated),
                connected: age < Self.pollInterval * 10, fresh: age < Self.pollInterval * 10, status: status))
        }
        result.sort { $0.name < $1.name }
        lock.lock(); rows = result; lock.unlock()
    }

    private func persist() {
        lock.lock(); let copy = cache; lock.unlock()
        UserDefaults.standard.set(copy, forKey: Preferences.bluetoothKey)
    }

    /// Category from the matching BLE HID interface, so the icon reflects the device class.
    private static func category(forProduct product: String) -> String {
        for device in HIDEnumerator.all() {
            guard device.info.transport == "Bluetooth Low Energy", device.info.product == product else { continue }
            switch (device.info.usagePage, device.info.usage) {
            case (1, 6): return "Keyboard"
            case (1, 2): return "Mouse"
            case (1, 0x80): return "System"
            default: continue
            }
        }
        return "Accessory"
    }
}

extension BluetoothBattery: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: status = ""
        case .unauthorized: status = "蓝牙权限未授权：系统设置 → 隐私与安全性 → 蓝牙"
        case .unsupported: status = "此 Mac 不支持蓝牙低功耗"
        default: status = ""
        }
        refresh()
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([service, genericAccess])
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        reading.removeValue(forKey: peripheral.identifier)
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        // Keep the cached value; a dropped link is not an error worth showing.
    }
}

extension BluetoothBattery: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for service in peripheral.services ?? [] {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for characteristic in service.characteristics ?? [] {
            if characteristic.uuid == battery {
                peripheral.readValue(for: characteristic)
                if characteristic.properties.contains(.notify) {
                    peripheral.setNotifyValue(true, for: characteristic)
                }
            } else if characteristic.uuid == model, characteristic.properties.contains(.read) {
                peripheral.readValue(for: characteristic)
            }
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let value = characteristic.value, !value.isEmpty else { return }
        let identity = "bt:" + peripheral.identifier.uuidString
        lock.lock()
        var entry = cache[identity] ?? [:]
        cache[identity] = entry
        lock.unlock()

        if characteristic.uuid == battery {
            let percent = Int(value[value.startIndex])
            guard percent <= 100 else { return }
            entry["name"] = entry["name"] ?? (peripheral.name ?? "蓝牙设备")
            entry["percent"] = percent
            entry["charging"] = false
            entry["full"] = percent == 100
            entry["updated"] = Date().timeIntervalSince1970
            if entry["category"] == nil, let name = entry["name"] as? String {
                entry["category"] = Self.category(forProduct: name)
            }
            lock.lock(); cache[identity] = entry; lock.unlock()
            persist()
            publish()
        } else if characteristic.uuid == model {
            if let text = String(data: value, encoding: .utf8), !text.isEmpty, (entry["name"] as? String)?.isEmpty ?? true {
                entry["name"] = text
                lock.lock(); cache[identity] = entry; lock.unlock()
                publish()
            }
        }
    }
}