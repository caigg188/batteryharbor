import Foundation
import CoreBluetooth
import BatteryHarborCore

/// Reads the standard Battery Service (0x180F / 0x2A19) from an iPhone or iPad that this
/// Mac already knows. This is the same public GATT path AirBattery uses for its
/// "iPhone / iPad over Bluetooth" option, with one important difference: a connection is
/// only made when the advertised name matches a personal device `system_profiler` already
/// lists for this Mac. A stranger's iPhone never enters the allowlist.
///
/// The monitor never writes to the device and does not request pairing. It keeps the link
/// while the phone is nearby, polls every minute, and retains the last percentage after the
/// link drops so the row can show an honest "上次读数" instead of disappearing.
final class ApplePersonalBluetoothMonitor: NSObject, @unchecked Sendable {
    static let scanWindow: TimeInterval = 15
    static let scanInterval: TimeInterval = 60
    static let readInterval: TimeInterval = 60
    static let staleAfter: TimeInterval = 24 * 60 * 60

    private let service = CBUUID(string: "180F")
    private let battery = CBUUID(string: "2A19")
    private let genericAccess = CBUUID(string: "180A")
    private let model = CBUUID(string: "2A24")
    private let timeStatus = CBUUID(string: "2BEE")

    private let lock = NSLock()
    private var targets: [String: ApplePersonalTarget] = [:]
    private var readings: [String: ApplePersonalReading] = [:]
    private var central: CBCentralManager?
    private var scanTimer: Timer?
    private var windowWorkItem: DispatchWorkItem?
    private var notifyWorkItem: DispatchWorkItem?
    private var running = false
    private var managerState: CBManagerState?

    // Main-queue-confined CoreBluetooth state.
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var peripheralKeys: [UUID: String] = [:]
    private var batteryCharacteristic: [UUID: CBCharacteristic] = [:]
    private var timeCharacteristic: [UUID: CBCharacteristic] = [:]
    private var lastTimeRead: [UUID: Date] = [:]
    private var reportedTimes: [UUID: BatteryTimeStatus] = [:]
    private var lastRead: [UUID: TimeInterval] = [:]
    private var rejected: Set<UUID> = []

    /// Called on the main actor with a consistent snapshot after an accepted reading.
    var onReadingsChanged: (@MainActor @Sendable ([String: ApplePersonalReading]) -> Void)?

    func start() {
        guard !running else { return }
        running = true
        let manager: CBCentralManager
        if let central {
            manager = central
        } else {
            manager = CBCentralManager(delegate: nil, queue: .main,
                                       options: [CBCentralManagerOptionShowPowerAlertKey: false])
            central = manager
            manager.delegate = self
        }
        managerState = manager.state
        scanTimer?.invalidate()
        let timer = Timer(timeInterval: Self.scanInterval, repeats: true) { [weak self] _ in
            self?.scanCycle()
        }
        RunLoop.main.add(timer, forMode: .common)
        scanTimer = timer
        if manager.state == .poweredOn { scanCycle() }
    }

    func stop() {
        guard running || central != nil else { return }
        running = false
        scanTimer?.invalidate()
        scanTimer = nil
        windowWorkItem?.cancel()
        windowWorkItem = nil
        notifyWorkItem?.cancel()
        notifyWorkItem = nil
        central?.stopScan()
        for peripheral in peripherals.values { central?.cancelPeripheralConnection(peripheral) }
        clearLinks()
        central?.delegate = nil
        central = nil
        managerState = nil
        lock.lock()
        targets.removeAll()
        readings.removeAll()
        lock.unlock()
    }

    /// Replaces the ownership allowlist. Only phone/tablet targets are kept: a Watch does
    /// not expose a usable Battery Service, so connecting to one would only disturb it.
    func updateTargets(_ newTargets: [String: ApplePersonalTarget]) {
        let normalized = Dictionary(newTargets.compactMap { key, target -> (String, ApplePersonalTarget)? in
            let normalizedKey = AppleDeviceClassifier.normalizedName(key)
            guard !normalizedKey.isEmpty,
                  ApplePersonalDevice.supportsBluetoothBattery(target.kind) else { return nil }
            return (normalizedKey, target)
        }, uniquingKeysWith: { first, _ in first })

        lock.lock()
        let changed = normalized != targets
        targets = normalized
        if changed {
            readings = readings.filter { normalized[$0.key] != nil }
        }
        let snapshot = readings
        lock.unlock()
        guard changed else { return }

        for (identifier, key) in peripheralKeys where normalized[key] == nil {
            if let peripheral = peripherals[identifier] {
                central?.cancelPeripheralConnection(peripheral)
            }
            forgetLink(identifier)
        }
        notify(snapshot)
        if normalized.isEmpty {
            central?.stopScan()
        } else {
            scanCycle()
        }
    }

    func snapshot() -> [String: ApplePersonalReading] {
        lock.lock(); defer { lock.unlock() }
        return readings
    }

    /// Reads every already-connected phone now instead of waiting for the next minute.
    /// Newly discovered devices still need the scan window, which `scanCycle` starts.
    func refreshNow() {
        guard running else { return }
        scanCycle(forceRead: true)
    }

    static func accepts(kind: AppleDeviceKind, advertisedName: String?,
                        target: ApplePersonalTarget?) -> Bool {
        guard ApplePersonalDevice.supportsBluetoothBattery(kind),
              let target, target.kind == kind,
              let advertisedName,
              AppleDeviceClassifier.normalizedName(advertisedName) == target.key else {
            return false
        }
        return true
    }

    private func scanCycle(forceRead: Bool = false) {
        guard running, let central, central.state == .poweredOn else { return }
        refreshConnected()
        readDue(force: forceRead)
        lock.lock()
        let hasTargets = !targets.isEmpty
        lock.unlock()
        guard hasTargets, !central.isScanning else { return }
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        windowWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.central?.stopScan()
            self?.readDue()
        }
        windowWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.scanWindow, execute: item)
    }

    /// `retrieveConnectedPeripherals` is system-wide. The name allowlist is what keeps a
    /// phone macOS connected for Continuity but the user does not know out of the table.
    private func refreshConnected() {
        guard running, let central, central.state == .poweredOn else { return }
        for peripheral in central.retrieveConnectedPeripherals(withServices: [service]) {
            guard adopt(peripheral) else { continue }
            if peripheral.state == .connected { readBattery(peripheral) }
        }
    }

    private func adopt(_ peripheral: CBPeripheral) -> Bool {
        guard !rejected.contains(peripheral.identifier) else { return false }
        let name = ApplePersonalAdvertisement.name(peripheralName: peripheral.name, localName: nil)
        guard let name else { return false }
        let key = AppleDeviceClassifier.normalizedName(name)
        lock.lock()
        let target = targets[key]
        lock.unlock()
        guard let target, ApplePersonalDevice.supportsBluetoothBattery(target.kind) else {
            return false
        }
        if peripherals[peripheral.identifier] == nil {
            peripheral.delegate = self
            peripherals[peripheral.identifier] = peripheral
            peripheralKeys[peripheral.identifier] = key
        }
        return true
    }

    private func readDue(force: Bool = false) {
        let now = Date().timeIntervalSince1970
        for (identifier, peripheral) in peripherals
        where peripheral.state == .connected && !rejected.contains(identifier) {
            guard force || now - (lastRead[identifier] ?? 0) >= Self.readInterval else { continue }
            readBattery(peripheral)
        }
    }

    private func readBattery(_ peripheral: CBPeripheral) {
        guard peripheral.state == .connected else { return }
        let now = Date(), id = peripheral.identifier
        lastRead[id] = now.timeIntervalSince1970
        if let time = timeCharacteristic[id], time.properties.contains(.read),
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

    private func publish(peripheral: CBPeripheral, percent: Int) {
        let identifier = peripheral.identifier
        let now = Date()
        let reported = reportedTimes[identifier].flatMap { $0.isFresh(at: now) ? $0 : nil }
        let key: String
        let target: ApplePersonalTarget
        lock.lock()
        key = peripheralKeys[identifier] ?? ""
        target = targets[key] ?? ApplePersonalTarget(displayName: peripheral.name ?? "iPhone",
                                                     kind: .phone)
        let reading = ApplePersonalReading(
            displayName: target.displayName, kind: target.kind, percent: percent,
            charging: reported?.charging, connected: true, lastSeen: now,
            source: .bluetooth, model: target.model, reportedTime: reported)
        readings[key] = reading
        pruneLocked(now: now)
        let snapshot = readings
        lock.unlock()
        notify(snapshot)
    }

    private func markDisconnected(_ peripheral: CBPeripheral) {
        let identifier = peripheral.identifier
        lock.lock()
        let key = peripheralKeys[identifier]
        if let key, var reading = readings[key] {
            reading.connected = false
            reading.reportedTime = nil
            reading.charging = nil
            readings[key] = reading
        }
        let snapshot = readings
        lock.unlock()
        forgetLink(identifier)
        if key != nil { notify(snapshot) }
    }

    private func updateReportedTime(_ status: BatteryTimeStatus?, for identifier: UUID) {
        reportedTimes[identifier] = status
        lock.lock()
        guard let key = peripheralKeys[identifier], var reading = readings[key],
              reading.reportedTime != status || reading.charging != status?.charging else {
            lock.unlock()
            return
        }
        reading.reportedTime = status
        reading.charging = status?.charging
        readings[key] = reading
        let snapshot = readings
        lock.unlock()
        notify(snapshot)
    }

    private func reject(_ peripheral: CBPeripheral) {
        let identifier = peripheral.identifier
        rejected.insert(identifier)
        lock.lock()
        if let key = peripheralKeys[identifier] {
            readings.removeValue(forKey: key)
        }
        let snapshot = readings
        lock.unlock()
        central?.cancelPeripheralConnection(peripheral)
        forgetLink(identifier)
        notify(snapshot)
    }

    private func forgetLink(_ identifier: UUID) {
        peripherals.removeValue(forKey: identifier)
        peripheralKeys.removeValue(forKey: identifier)
        batteryCharacteristic.removeValue(forKey: identifier)
        timeCharacteristic.removeValue(forKey: identifier)
        lastTimeRead.removeValue(forKey: identifier)
        reportedTimes.removeValue(forKey: identifier)
        lastRead.removeValue(forKey: identifier)
    }

    private func clearLinks() {
        peripherals.removeAll()
        peripheralKeys.removeAll()
        batteryCharacteristic.removeAll()
        timeCharacteristic.removeAll()
        lastTimeRead.removeAll()
        reportedTimes.removeAll()
        lastRead.removeAll()
        rejected.removeAll()
    }

    private func pruneLocked(now: Date) {
        readings = readings.filter { now.timeIntervalSince($0.value.lastSeen) <= Self.staleAfter }
    }

    private func notify(_ snapshot: [String: ApplePersonalReading]) {
        notifyWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            MainActor.assumeIsolated {
                self.onReadingsChanged?(snapshot)
            }
        }
        notifyWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    deinit {
        if let scanTimer {
            if Thread.isMainThread {
                scanTimer.invalidate()
            } else {
                DispatchQueue.main.async { scanTimer.invalidate() }
            }
        }
    }
}

extension ApplePersonalBluetoothMonitor: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        managerState = central.state
        guard central.state == .poweredOn else {
            central.stopScan()
            return
        }
        scanCycle()
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        guard running, !rejected.contains(peripheral.identifier) else { return }
        // AirPods and other Apple accessories share the 4C:00 company ID but use different
        // message types. Require the personal-hotspot signal so a random peripheral that
        // happens to reuse the user's device name is not even considered.
        guard let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              ApplePersonalAdvertisement.isPersonalHotspot(data) else { return }
        let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = ApplePersonalAdvertisement.name(peripheralName: peripheral.name,
                                                   localName: localName)
        guard let name else { return }
        let key = AppleDeviceClassifier.normalizedName(name)
        lock.lock()
        let target = targets[key]
        lock.unlock()
        guard let target,
              Self.accepts(kind: target.kind, advertisedName: name, target: target) else { return }

        if peripherals[peripheral.identifier] == nil {
            peripheral.delegate = self
            peripherals[peripheral.identifier] = peripheral
            peripheralKeys[peripheral.identifier] = key
        }
        if peripheral.state == .connected {
            readBattery(peripheral)
        } else if peripheral.state == .disconnected {
            central.connect(peripheral, options: nil)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard running, peripherals[peripheral.identifier] === peripheral,
              !rejected.contains(peripheral.identifier) else { return }
        peripheral.discoverServices([service, genericAccess])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        guard peripherals[peripheral.identifier] === peripheral else { return }
        markDisconnected(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        guard peripherals[peripheral.identifier] === peripheral else { return }
        markDisconnected(peripheral)
    }
}

extension ApplePersonalBluetoothMonitor: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard peripherals[peripheral.identifier] === peripheral,
              invalidatedServices.contains(where: { $0.uuid == service }) else { return }
        batteryCharacteristic.removeValue(forKey: peripheral.identifier)
        timeCharacteristic.removeValue(forKey: peripheral.identifier)
        lastTimeRead.removeValue(forKey: peripheral.identifier)
        updateReportedTime(nil, for: peripheral.identifier)
        peripheral.discoverServices([service, genericAccess])
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, peripherals[peripheral.identifier] === peripheral,
              !rejected.contains(peripheral.identifier) else { return }
        guard peripheral.services?.contains(where: { $0.uuid == service }) == true else {
            // No standard Battery Service: stop treating this link as readable instead of
            // leaving a permanent "no reading" row.
            reject(peripheral)
            return
        }
        for service in peripheral.services ?? [] where service.uuid == self.service
            || service.uuid == genericAccess {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil, peripherals[peripheral.identifier] === peripheral,
              !rejected.contains(peripheral.identifier) else { return }
        for characteristic in service.characteristics ?? [] {
            if service.uuid == self.service, characteristic.uuid == battery {
                batteryCharacteristic[peripheral.identifier] = characteristic
                peripheral.readValue(for: characteristic)
                if characteristic.properties.contains(.notify) {
                    peripheral.setNotifyValue(true, for: characteristic)
                }
            } else if service.uuid == self.service, characteristic.uuid == timeStatus,
                      peripheral.services?.filter({ $0.uuid == self.service }).count == 1,
                      timeCharacteristic[peripheral.identifier] !== characteristic {
                timeCharacteristic[peripheral.identifier] = characteristic
                if characteristic.properties.contains(.read) {
                    lastTimeRead[peripheral.identifier] = Date()
                    peripheral.readValue(for: characteristic)
                }
                if !characteristic.properties.intersection([.notify, .indicate]).isEmpty {
                    peripheral.setNotifyValue(true, for: characteristic)
                }
            } else if characteristic.uuid == model, characteristic.properties.contains(.read) {
                peripheral.readValue(for: characteristic)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripherals[peripheral.identifier] === peripheral,
              !rejected.contains(peripheral.identifier) else { return }
        if characteristic.uuid == timeStatus {
            guard timeCharacteristic[peripheral.identifier] === characteristic else { return }
            let status = error == nil
                ? characteristic.value.flatMap { BatteryTimeStatus(data: $0, at: Date()) } : nil
            updateReportedTime(status, for: peripheral.identifier)
            return
        }
        guard error == nil, let value = characteristic.value, !value.isEmpty else { return }
        if characteristic.uuid == battery {
            let percent = Int(value[value.startIndex])
            guard (0...100).contains(percent) else { return }
            publish(peripheral: peripheral, percent: percent)
        } else if characteristic.uuid == model {
            guard let text = String(data: value, encoding: .utf8), !text.isEmpty else { return }
            // The advertised name can be renamed to anything. The Device Information model
            // is the second gate: a Watch or a Mac must never be kept on this link.
            if AppleDeviceClassifier.isPersonalDeviceName(text) {
                let kind = AppleDeviceClassifier.kind(forProductType: text)
                if kind == .watch || !ApplePersonalDevice.supportsBluetoothBattery(kind ?? .phone) {
                    reject(peripheral)
                }
            }
        }
    }
}
