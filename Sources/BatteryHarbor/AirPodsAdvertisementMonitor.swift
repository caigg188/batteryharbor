import Foundation
import CoreBluetooth
import BatteryHarborCore

/// Passive listener for AirPods/Beats proximity advertisements. It never connects to the
/// advertised peripheral: the manufacturer data already contains the left/right/case levels
/// and charging bits, and leaving the link alone avoids competing with macOS audio.
///
/// Ownership gate: advertisements are only accepted when their advertised name exactly
/// matches an Apple audio device that `system_profiler` already reports as paired with this
/// Mac. A neighbour's AirPods broadcast the same packet shape and must not be shown.
///
/// Concurrency: the `CBCentralManager` uses the main queue, so delegate callbacks and the
/// timer are main-queue confined. `knownNames` and `readings` are also read by the
/// `@MainActor` scanner; they are protected by `lock` so the copy passed to the callback is
/// always a consistent snapshot.
final class AirPodsAdvertisementMonitor: NSObject, @unchecked Sendable {
    /// Scan for this long every `scanInterval`. AirPods stop broadcasting shortly after the
    /// lid closes and send the close message only once, so the window is long enough to catch
    /// a lid event in most 30-second cycles without leaving the radio in a continuous
    /// high-duty scan.
    private static let scanWindow: TimeInterval = 15
    private static let scanInterval: TimeInterval = 30
    /// Readings are retained for a week. The close frame is sent once when the lid closes;
    /// after that the buds stop broadcasting, so the last values are the only ones the user
    /// can see while the case sits closed. The scanner marks readings older than 15 minutes
    /// as "上次读数" instead of presenting them as live.
    private static let staleAfter: TimeInterval = 7 * 24 * 60 * 60

    private let lock = NSLock()
    private var knownNames: [String: String] = [:]
    private var readings: [String: AirPodsAdvertisementReading] = [:]
    private var central: CBCentralManager?
    private var scanTimer: Timer?
    private var windowWorkItem: DispatchWorkItem?
    private var notifyWorkItem: DispatchWorkItem?
    private var running = false

    /// Called on the main actor with a consistent snapshot after an accepted advertisement.
    var onReadingsChanged: (@MainActor @Sendable ([String: AirPodsAdvertisementReading]) -> Void)?

    func start() {
        guard !running else { return }
        running = true
        let manager: CBCentralManager
        if let central {
            manager = central
        } else {
            // Created on first start, which only happens after Bluetooth is authorised.
            // `showPowerAlert` is off: the app already explains the Bluetooth state in its
            // own UI and must not pop a second system alert.
            manager = CBCentralManager(delegate: nil, queue: .main,
                                       options: [CBCentralManagerOptionShowPowerAlertKey: false])
            central = manager
            manager.delegate = self
        }
        scanTimer?.invalidate()
        let timer = Timer(timeInterval: Self.scanInterval, repeats: true) { [weak self] _ in
            self?.beginScanWindow()
        }
        RunLoop.main.add(timer, forMode: .common)
        scanTimer = timer
        if manager.state == .poweredOn { beginScanWindow() }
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
        central?.delegate = nil
        central = nil
        lock.lock()
        knownNames.removeAll()
        readings.removeAll()
        lock.unlock()
    }

    /// Replaces the paired-audio allowlist (normalised name → display name). Readings for
    /// devices that are no longer known are discarded immediately.
    func updateKnownNames(_ names: [String: String]) {
        // Two display names can normalise to the same key; keep the first instead of
        // trapping on a duplicate in `Dictionary(uniqueKeysWithValues:)`.
        let normalized = Dictionary(names.map {
            (AppleDeviceClassifier.normalizedName($0.key), $0.value)
        }, uniquingKeysWith: { first, _ in first })
        lock.lock()
        let changed = normalized != knownNames
        knownNames = normalized
        if changed {
            readings = readings.filter { normalized[$0.key] != nil }
        }
        let snapshot = readings
        lock.unlock()
        guard changed else { return }
        notify(snapshot)
        if normalized.isEmpty {
            central?.stopScan()
        } else {
            beginScanWindow()
        }
    }

    func snapshot() -> [String: AirPodsAdvertisementReading] {
        lock.lock(); defer { lock.unlock() }
        return readings
    }

    /// Starts a scan window now instead of waiting for the next 30-second cycle. If a
    /// window is already running, extends it so a manual refresh always gets a full
    /// listening period.
    func refreshNow() {
        guard running else { return }
        beginScanWindow(extend: true)
    }

    private func beginScanWindow(extend: Bool = false) {
        guard running, let central, central.state == .poweredOn else { return }
        lock.lock()
        let hasKnown = !knownNames.isEmpty
        lock.unlock()
        guard hasKnown else { return }
        if !central.isScanning {
            central.scanForPeripherals(withServices: nil,
                                       options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        } else if !extend {
            return
        }
        windowWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.central?.stopScan() }
        windowWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.scanWindow, execute: item)
    }

    private func notify(_ snapshot: [String: AirPodsAdvertisementReading]) {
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

    private func pruneLocked(now: Date) {
        readings = readings.filter { now.timeIntervalSince($0.value.lastSeen) <= Self.staleAfter }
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

extension AirPodsAdvertisementMonitor: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else {
            central.stopScan()
            return
        }
        beginScanWindow()
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        guard running else { return }
        let advertisedName = peripheral.name
            ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
        guard let advertisedName, !advertisedName.isEmpty else { return }
        guard let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              let state = AirPodsAdvertisement.parse(data) else { return }

        let key = AppleDeviceClassifier.normalizedName(advertisedName)
        lock.lock()
        guard let displayName = knownNames[key] else { lock.unlock(); return }
        let reading = AirPodsAdvertisementReading(displayName: displayName, state: state,
                                                  lastSeen: Date())
        readings[key] = reading
        pruneLocked(now: reading.lastSeen)
        let snapshot = readings
        lock.unlock()
        notify(snapshot)
    }
}
