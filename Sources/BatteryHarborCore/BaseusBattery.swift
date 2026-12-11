import Foundation
import CoreBluetooth

/// One row published by the Baseus vendor channel.
public struct BaseusBatteryRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var left: Int?
    public var right: Int?
    public var caseLevel: Int?
    public var caseCharging: Bool?
    public var connected: Bool
    public var fresh: Bool
    public var status: String
    public var updated: Date?

    /// The single percentage macOS shows for the same accessory: the higher bud.
    public var headline: Int? { [left, right].compactMap { $0 }.max() }
}

/// Reads per-bud battery from Baseus accessories that expose their vendor GATT service.
///
/// Unlike `BluetoothBattery` (standard `0x180F`), this channel is never a
/// system-connected peripheral: macOS keeps the accessory on Classic Bluetooth for
/// audio, so the app has to scan for the vendor service and hold a second, BLE-only
/// link. The device pushes its battery right after the notify characteristic is
/// subscribed to; read queries are only used for manual refreshes.
///
/// Ownership: only advertised names already known to `system_profiler` may be
/// connected to, so a neighbour's earbuds are never touched. TWS pairs that share
/// one product name are treated as one device, because they report the same state.
public final class BaseusBattery: NSObject, @unchecked Sendable {
    private let serviceUUID = CBUUID(string: "53527AA4-29F7-AE11-4E74-997334782568")
    private let writeUUID = CBUUID(string: "EE684B1A-1E9B-ED3E-EE55-F894667E92AC")
    private let notifyUUID = CBUUID(string: "654B749C-E37F-AE1F-EBAB-40CA133E3690")

    /// A reading older than this is shown as the previous value, even while linked.
    public static let staleAfter: TimeInterval = 1800
    /// How long one discovery pass listens before yielding the radio.
    private static let scanWindow: TimeInterval = 8
    /// Re-read interval for a linked device; the device also pushes on its own.
    private static let linkPollInterval: TimeInterval = 60
    /// Retry interval while an already-known Baseus device is offline.
    private static let retryInterval: TimeInterval = 60
    /// Discovery cadence when no Baseus device has been seen yet.
    private static let idleInterval: TimeInterval = 120
    /// How often the timer wakes the housekeeping pass.
    private static let tickInterval: TimeInterval = 30

    private struct Link {
        let peripheral: CBPeripheral
        var name: String
        var write: CBCharacteristic?
        var reading = BaseusBatteryReading()
        var linked = false
        var lastQuery: Date?
    }

    private let lock = NSLock()
    private var central: CBCentralManager?
    private var links: [UUID: Link] = [:]
    private var scanning = false
    private var lastScan: Date?
    private var scanStop: DispatchWorkItem?
    private var timer: Timer?
    private var knownNames: [String] = []
    private var rows: [BaseusBatteryRow] = []

    public override init() {
        super.init()
    }

    public var snapshot: [BaseusBatteryRow] {
        lock.lock()
        defer { lock.unlock() }
        return rows
    }

    /// Starts only the timer. Bluetooth is opened by `refresh()` after the user has
    /// already granted access, matching `BluetoothBattery`'s first-use behaviour.
    public func refreshAuthorization() {
        switch CBManager.authorization {
        case .allowedAlways:
            start()
        case .denied, .restricted:
            if timer != nil { stop() }
        default:
            break
        }
    }

    /// Names `system_profiler` reports for paired Bluetooth devices. The vendor channel
    /// is only adopted when the advertisement matches one of them.
    public func updateKnownNames(_ names: Set<String>?) {
        guard let names else { return }
        lock.lock()
        let changed = Set(knownNames) != names
        knownNames = Array(names)
        lock.unlock()
        // The first profiler answer usually arrives just after launch; without this the
        // first discovery pass would wait for the next timer tick.
        if changed, timer != nil, !scanning {
            refresh()
        }
    }

    public func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        scanStop?.cancel()
        scanStop = nil
        central?.stopScan()
        scanning = false
        lastScan = nil
        if let central {
            for link in links.values { central.cancelPeripheralConnection(link.peripheral) }
        }
        links.removeAll()
        publish()
    }

    /// Re-reads linked devices, or looks for them when a link is down.
    public func refresh(force: Bool = false) {
        guard CBManager.authorization == .allowedAlways else { return }
        let central = ensureCentral()
        guard central.state == .poweredOn else {
            publish()
            return
        }
        let now = Date()
        for identifier in Array(links.keys) {
            guard var link = links[identifier], link.peripheral.state == .connected else { continue }
            if force || link.lastQuery.map({ now.timeIntervalSince($0) >= Self.linkPollInterval }) ?? true {
                link.lastQuery = now
                links[identifier] = link
                queryBattery(link)
            }
        }
        let needsDiscovery = links.isEmpty
            || links.values.contains { $0.peripheral.state != .connected }
        if needsDiscovery, !scanning {
            let interval = links.isEmpty ? Self.idleInterval : Self.retryInterval
            if force || lastScan.map({ now.timeIntervalSince($0) >= interval }) ?? true {
                startScan()
            }
        }
        publish()
    }

    // MARK: - Discovery

    private func ensureCentral() -> CBCentralManager {
        if let central { return central }
        let manager = CBCentralManager(delegate: nil, queue: .main,
                                       options: [CBCentralManagerOptionShowPowerAlertKey: false])
        central = manager
        manager.delegate = self
        return manager
    }

    private func startScan() {
        guard let central, central.state == .poweredOn else { return }
        lock.lock()
        let hasKnownNames = !knownNames.isEmpty
        lock.unlock()
        guard hasKnownNames else { return }
        scanning = true
        lastScan = Date()
        central.scanForPeripherals(withServices: [serviceUUID], options: nil)
        let work = DispatchWorkItem { [weak self] in
            self?.central?.stopScan()
            self?.scanning = false
            self?.scanStop = nil
        }
        scanStop = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.scanWindow, execute: work)
    }

    /// Picks the paired display name for an advertisement, ignoring the vendor prefix
    /// the advertisement may drop ("Bowie MC2" vs "Baseus Bowie MC2").
    private func knownName(for advertised: String) -> String? {
        lock.lock()
        let names = knownNames
        lock.unlock()
        return names.first { BaseusName.matches($0, advertised) }
    }

    private func queryBattery(_ link: Link) {
        guard let write = link.write, link.peripheral.state == .connected else { return }
        for command in [BaseusCommand.budBattery, BaseusCommand.caseBattery] {
            link.peripheral.writeValue(BaseusWire.readQuery(command), for: write, type: .withResponse)
        }
    }

    // MARK: - Publishing

    private func publish() {
        let now = Date()
        var next: [BaseusBatteryRow] = []
        for (identifier, link) in links {
            guard link.linked || link.reading.updated != nil else { continue }
            let fresh = link.linked && link.reading.updated.map {
                now.timeIntervalSince($0) <= Self.staleAfter
            } ?? false
            let status: String
            if link.linked {
                status = fresh ? "已连接 · 蓝牙电量" : "已连接 · 暂无新读数"
            } else {
                status = "蓝牙未连接 · 上次电量"
            }
            next.append(BaseusBatteryRow(id: "baseus:" + identifier.uuidString, name: link.name,
                                         left: link.reading.left, right: link.reading.right,
                                         caseLevel: link.reading.caseLevel,
                                         caseCharging: link.reading.caseCharging,
                                         connected: link.linked, fresh: fresh, status: status,
                                         updated: link.reading.updated))
        }
        next.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        lock.lock()
        rows = next
        lock.unlock()
    }
}

extension BaseusBattery: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn, timer != nil, !scanning {
            startScan()
        }
        publish()
    }

    public func centralManager(_ central: CBCentralManager,
                               didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        if links[peripheral.identifier] != nil {
            if peripheral.state == .disconnected {
                central.connect(peripheral, options: nil)
            }
            return
        }
        let advertised = peripheral.name
            ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
        guard let advertised, let name = knownName(for: advertised) else { return }
        // A TWS pair advertises under one product name; keep a single row for it.
        guard !links.values.contains(where: { $0.name == name }) else { return }
        peripheral.delegate = self
        links[peripheral.identifier] = Link(peripheral: peripheral, name: name)
        central.connect(peripheral, options: nil)
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([serviceUUID])
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral,
                               error: Error?) {
        if var link = links[peripheral.identifier] {
            link.linked = false
            link.write = nil
            links[peripheral.identifier] = link
        }
        publish()
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                               error: Error?) {
        if var link = links[peripheral.identifier] {
            link.linked = false
            link.write = nil
            links[peripheral.identifier] = link
        }
        publish()
    }
}

extension BaseusBattery: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for service in peripheral.services ?? [] where service.uuid == serviceUUID {
            peripheral.discoverCharacteristics([writeUUID, notifyUUID], for: service)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral,
                           didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for characteristic in service.characteristics ?? [] {
            if characteristic.uuid == writeUUID {
                links[peripheral.identifier]?.write = characteristic
            }
            if characteristic.uuid == notifyUUID {
                peripheral.setNotifyValue(true, for: characteristic)
            }
        }
    }

    public func peripheral(_ peripheral: CBPeripheral,
                           didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.isNotifying, error == nil else { return }
        if var link = links[peripheral.identifier] {
            link.linked = true
            link.lastQuery = Date()
            links[peripheral.identifier] = link
            queryBattery(link)
        }
        publish()
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
                           error: Error?) {
        guard let data = characteristic.value, let frame = BaseusWire.decode(data),
              var link = links[peripheral.identifier],
              BaseusBatteryParser.apply(frame, to: &link.reading) else { return }
        links[peripheral.identifier] = link
        publish()
    }
}
