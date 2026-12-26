import Foundation
import Combine
import CoreBluetooth
import IOBluetooth

/// One discovery window, always started by the user. Do not adopt the first
/// advertisement: there may be another set with the same name a moment later.
struct BaseusDiscovery {
    private(set) var candidates = Set<UUID>()

    mutating func record(_ id: UUID, localName: String?, cachedName: String?) {
        guard let name = localName ?? cachedName, BaseusName.isMC2(name) else { return }
        candidates.insert(id)
    }

    var unique: UUID? { candidates.count == 1 ? candidates.first : nil }
}

/// A new connection always starts with an empty session. Even a known peripheral
/// must send a supported notification before a manual read is allowed.
struct BaseusSession {
    let id: UUID
    private(set) var reading = BaseusBatteryReading()

    mutating func receive(_ data: Data, from sender: UUID, at now: Date) -> Bool {
        guard id == sender, let frame = BaseusWire.decode(data) else { return false }
        return BaseusBatteryParser.apply(frame, to: &reading, at: now)
    }

    func mayQuery(_ sender: UUID) -> Bool {
        id == sender && reading.budsUpdated != nil
    }
}

/// The Classic audio address and CoreBluetooth UUID are different namespaces.
/// Only the user's explicit selection can bind them. Never connect by name.
@MainActor
public final class BaseusBattery: NSObject, ObservableObject {
    public enum State: Equatable {
        case idle, searching, empty, ambiguous, confirm(UUID), connecting, active, failed
    }

    @Published public private(set) var state: State = .idle
    public private(set) var address: String?
    private let serviceUUID = CBUUID(string: "53527AA4-29F7-AE11-4E74-997334782568")
    private let writeUUID = CBUUID(string: "EE684B1A-1E9B-ED3E-EE55-F894667E92AC")
    private let notifyUUID = CBUUID(string: "654B749C-E37F-AE1F-EBAB-40CA133E3690")
    private let defaults: UserDefaults
    private static let bindingsKey = "BaseusMC2Bindings"
    private var bindings: [String: String] {
        didSet {
            if bindings != oldValue { defaults.set(bindings, forKey: Self.bindingsKey) }
        }
    }

    private var disconnectNotice: IOBluetoothUserNotification?
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var discovery = BaseusDiscovery()
    private var candidate: CBPeripheral?
    private var session: BaseusSession?
    private var write: CBCharacteristic?
    private var notify: CBCharacteristic?
    private var timeout: Task<Void, Never>?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        bindings = defaults.dictionary(forKey: Self.bindingsKey) as? [String: String] ?? [:]
        super.init()
    }

    public var enabled: Bool {
        guard let address else { return false }
        return bindings[address] != nil
    }

    /// Called with the one eligible audio device, or nil when disconnected,
    /// ambiguous, deleted, not authorised or the profiler failed. Nil paired
    /// means the profiler failed and must not erase saved choices.
    public func update(address next: String?, paired: Set<String>?) {
        if let paired, !bindings.isEmpty {
            bindings = bindings.filter { paired.contains($0.key) }
        }
        let target = next.flatMap { paired?.contains($0) == true ? $0 : nil }
        guard target != address else { return }
        stop()
        address = target
        if enabled { reconnect() }
    }

    public func forget(_ target: String) {
        bindings[target] = nil
        if address == target { reset() }
    }

    public func stop() {
        reset()
        address = nil
    }

    public func current(for target: String, at now: Date) -> BaseusBatteryReading? {
        guard target == address, state == .active, peripheral?.state == .connected,
              central?.state == .poweredOn, CBManager.authorization == .allowedAlways,
              notify?.isNotifying == true else { return nil }
        return session?.reading.current(at: now)
    }

    public func search(for target: String) {
        guard address == target, !enabled else { return }
        reset()
        state = .searching
        openCentral()
    }

    public func confirm(_ id: UUID, for target: String) {
        guard address == target, state == .confirm(id), discovery.unique == id else { return }
        connect(id)
    }

    public func cancelSetup(for target: String) {
        if address == target, !enabled { reset() }
    }

    /// No polling. Unknown protocol variants (including plain AA frames) never
    /// trigger writes. The two MC2 commands only request battery levels.
    public func refresh() {
        guard enabled, let address else { return }
        if state == .failed { reconnect(); return }
        guard liveAudio() != nil else { reset(.failed); return }
        guard current(for: address, at: Date()) != nil, let write,
              let peripheral, session?.mayQuery(peripheral.identifier) == true else { return }
        for command in [BaseusCommand.budBattery, BaseusCommand.caseBattery] {
            peripheral.writeValue(BaseusWire.readQuery(command), for: write, type: .withResponse)
        }
    }

    private func reconnect() {
        reset()
        state = .connecting
        openCentral()
    }

    // Profiler snapshots can be up to two minutes old. Recheck the actual
    // paired Classic link before scanning, connecting or sending a manual read.
    private func liveAudio() -> IOBluetoothDevice? {
        guard CBManager.authorization == .allowedAlways, let address,
              let device = IOBluetoothDevice(addressString: address),
              device.isPaired(), device.isConnected() else { return nil }
        return device
    }

    @objc private nonisolated func audioDisconnected(_ notice: IOBluetoothUserNotification,
                                                    device: IOBluetoothDevice) {
        let key = ObjectIdentifier(notice)
        Task { @MainActor [weak self] in
            guard let self, let current = self.disconnectNotice, ObjectIdentifier(current) == key else { return }
            self.reset(.failed)
        }
    }

    private func openCentral() {
        guard let audio = liveAudio() else { reset(.failed); return }
        disconnectNotice = audio.register(forDisconnectNotification: self, selector: #selector(audioDisconnected(_:device:)))
        // All delegate callbacks use the main queue. Dropping this manager on
        // stop also invalidates pending callbacks from the previous session.
        central = CBCentralManager(delegate: self, queue: .main,
                                   options: [CBCentralManagerOptionShowPowerAlertKey: false])
        limit(seconds: 12)
    }

    private func limit(seconds: Int) {
        timeout?.cancel()
        timeout = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard !Task.isCancelled, let self else { return }
            if self.state == .searching { self.finishSearch() }
            else { self.reset(.failed) }
        }
    }

    private func finishSearch() {
        central?.stopScan()
        if let id = discovery.unique {
            state = .confirm(id)
        } else {
            reset(discovery.candidates.isEmpty ? .empty : .ambiguous)
        }
    }

    private func connect(_ id: UUID) {
        guard let central, central.state == .poweredOn, liveAudio() != nil,
              let peripheral = candidate ?? central.retrievePeripherals(withIdentifiers: [id]).first,
              peripheral.identifier == id else { reset(.failed); return }
        state = .connecting
        self.peripheral = peripheral
        session = BaseusSession(id: id)
        peripheral.delegate = self
        limit(seconds: 15)
        central.connect(peripheral, options: nil)
    }

    private func reset(_ next: State = .idle) {
        timeout?.cancel()
        timeout = nil
        disconnectNotice?.unregister()
        disconnectNotice = nil
        central?.delegate = nil
        peripheral?.delegate = nil
        if central?.isScanning == true { central?.stopScan() }
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        central = nil
        peripheral = nil
        write = nil
        notify = nil
        session = nil
        candidate = nil
        discovery = BaseusDiscovery()
        state = next
    }
}

extension BaseusBattery: @preconcurrency CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central else { return }
        guard central.state == .poweredOn else { reset(.failed); return }
        if state == .searching {
            central.scanForPeripherals(withServices: [serviceUUID], options: nil)
            limit(seconds: 8)
        } else if state == .connecting, peripheral == nil, let address,
                  let saved = bindings[address], let id = UUID(uuidString: saved) {
            connect(id)
        }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === self.central, state == .searching else { return }
        discovery.record(peripheral.identifier, localName: advertisementData[CBAdvertisementDataLocalNameKey] as? String,
                         cachedName: peripheral.name)
        if discovery.unique == peripheral.identifier { candidate = peripheral }
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === self.central, peripheral === self.peripheral else { return }
        guard liveAudio() != nil else { reset(.failed); return }
        peripheral.discoverServices([serviceUUID])
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral,
                               error: Error?) {
        if central === self.central, peripheral === self.peripheral { reset(.failed) }
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                               error: Error?) {
        if central === self.central, peripheral === self.peripheral { reset(.failed) }
    }
}

extension BaseusBattery: @preconcurrency CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == serviceUUID })
        else { reset(.failed); return }
        peripheral.discoverCharacteristics([writeUUID, notifyUUID], for: service)
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
                           error: Error?) {
        guard peripheral === self.peripheral, service.uuid == serviceUUID else { return }
        guard error == nil, let characteristics = service.characteristics,
              let notify = characteristics.first(where: { $0.uuid == notifyUUID }),
              !notify.properties.intersection([.notify, .indicate]).isEmpty
        else { reset(.failed); return }
        write = characteristics.first { $0.uuid == writeUUID && $0.properties.contains(.write) }
        self.notify = notify
        peripheral.setNotifyValue(true, for: notify)
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                           error: Error?) {
        guard peripheral === self.peripheral, characteristic === notify else { return }
        if error != nil || !characteristic.isNotifying { reset(.failed) }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
                           error: Error?) {
        guard peripheral === self.peripheral, characteristic === notify,
              peripheral.state == .connected, error == nil, let address,
              let data = characteristic.value,
              session?.receive(data, from: peripheral.identifier, at: Date()) == true,
              session?.reading.budsUpdated != nil else { return }
        // Save a selection only after this session actually delivered ear levels.
        if state == .connecting {
            timeout?.cancel()
            timeout = nil
            bindings[address] = peripheral.identifier.uuidString
            state = .active
        }
    }
}
