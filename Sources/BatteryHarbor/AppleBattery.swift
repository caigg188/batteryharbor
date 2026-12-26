import Foundation
import Combine
import BatteryHarborCore

/// Apple devices that macOS itself reports through `system_profiler`, plus AirPods/Beats
/// levels parsed from their BLE proximity advertisements. The advertisement path is what
/// makes the case and buds readable while they are not connected (or are sitting in the
/// case), and it is the only source that reports per-component charging.
@MainActor
final class AppleBatteryScanner: ObservableObject {
    struct Snapshot: Sendable {
        var devices: [UIDevice]
        var baseus = BaseusAudioProfile()
        /// Normalised name → display name for paired Apple audio devices. The monitor only
        /// accepts advertisements whose name is in this set, so a neighbour's AirPods are
        /// never adopted as the user's.
        var audioNames: [String: String]
        /// Normalised names of every device `system_profiler` knows. `nil` means the
        /// profiler could not be read this round; the BLE scanner then keeps its previous
        /// allowlist instead of hiding everything.
        var knownNames: Set<String>?
        /// Personal devices that this Mac already knows (paired/connected). The BLE
        /// battery reader only connects to one of these; a stranger's phone is not here.
        var personalTargets: [String: ApplePersonalTarget]
        /// Watch targets by product type (`Watch7,4`) and by name, used to give a
        /// `comptest` reading its user-assigned display name.
        var watchTargetsByModel: [String: ApplePersonalTarget]
        var watchTargets: [ApplePersonalTarget]

        init(devices: [UIDevice], audioNames: [String: String], knownNames: Set<String>?,
             personalTargets: [String: ApplePersonalTarget] = [:],
             watchTargetsByModel: [String: ApplePersonalTarget] = [:],
             watchTargets: [ApplePersonalTarget] = []) {
            self.devices = devices
            self.audioNames = audioNames
            self.knownNames = knownNames
            self.personalTargets = personalTargets
            self.watchTargetsByModel = watchTargetsByModel
            self.watchTargets = watchTargets
        }
    }

    private(set) var baseusProfile: BaseusAudioProfile?
    @Published private(set) var devices: [UIDevice] = []
    @Published private(set) var knownBluetoothNames: Set<String>?
    @Published private(set) var audioNames: [String: String] = [:]

    static let interval: TimeInterval = 120
    /// A fresh advertisement is allowed to present itself as a current reading. Older
    /// readings are still kept: the close frame is sent once at lid close, so the last
    /// values are the only ones the user can see while the case sits closed.
    static let advertisementFreshness: TimeInterval = 15 * 60
    static let advertisementRetention: TimeInterval = 7 * 24 * 60 * 60
    /// A BLE Battery Service / libimobiledevice reading this recent is "current"; older
    /// values remain visible as "上次读数" for a day.
    static let personalFreshness: TimeInterval = 5 * 60
    static let personalRetention: TimeInterval = 24 * 60 * 60

    /// The Watch is polled every five minutes, so the phone's five-minute freshness window
    /// would expire the reading at the same moment the next poll is due. A Watch reading
    /// gets one missed poll of margin instead.
    private static func freshness(for reading: ApplePersonalReading) -> TimeInterval {
        reading.kind == .watch ? ApplePersonalDevice.watchFreshness : personalFreshness
    }

    private var timer: Timer?
    private var inFlight = false
    private var generation = 0
    private var lastSnapshot: Snapshot?
    private var advertisements: [String: AirPodsAdvertisementReading] = [:]
    private var personalReadings: [String: ApplePersonalReading] = [:]
    private var ideviceReadings: [String: ApplePersonalReading] = [:]
    private let monitor = AirPodsAdvertisementMonitor()
    private let personalMonitor = ApplePersonalBluetoothMonitor()
    private let ideviceBridge = AppleIDeviceBridge()
    private var bluetoothReady = false

    init() {
        monitor.onReadingsChanged = { @MainActor [weak self] readings in
            self?.apply(readings)
        }
        personalMonitor.onReadingsChanged = { @MainActor [weak self] readings in
            self?.applyPersonal(readings)
        }
        ideviceBridge.onReadingsChanged = { @MainActor [weak self] readings in
            self?.applyIDevice(readings)
        }
    }

    func start() {
        guard timer == nil else { return }
        updateBluetoothMonitors()
        ideviceBridge.start()
        refresh()
        // `system_profiler` is a subprocess, so it runs on a slow cadence: Apple levels
        // move by a few percent an hour, and the BLE advertisement path covers changes.
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// The profiler and libimobiledevice paths do not need Bluetooth. Only the two BLE
    /// listeners are gated by this flag, so a Mac with Bluetooth off can still read an
    /// iPhone over USB or Wi-Fi.
    func setBluetoothReady(_ ready: Bool) {
        guard bluetoothReady != ready else { return }
        bluetoothReady = ready
        baseusProfile = nil
        guard timer != nil else { return }
        updateBluetoothMonitors()
        // The monitor's allowlist was cleared while Bluetooth was off; repopulate it now
        // instead of waiting for the next two-minute profiler tick.
        if ready { refresh() }
    }

    private func updateBluetoothMonitors() {
        if bluetoothReady {
            monitor.start()
            personalMonitor.start()
        } else {
            monitor.stop()
            personalMonitor.stop()
            advertisements = [:]
            personalReadings = [:]
        }
        if lastSnapshot != nil { rebuildDevices() }
    }

    func stop() {
        guard timer != nil else { return }
        timer?.invalidate()
        timer = nil
        generation += 1
        monitor.stop()
        personalMonitor.stop()
        ideviceBridge.stop()
        advertisements = [:]
        personalReadings = [:]
        ideviceReadings = [:]
        lastSnapshot = nil
        baseusProfile = nil
        knownBluetoothNames = nil
        audioNames = [:]
        if !devices.isEmpty { devices = [] }
    }

    func refresh() {
        guard !inFlight else { return }
        inFlight = true
        let attempt = generation
        let started = Date()
        Task.detached(priority: .utility) {
            let snapshot = Self.systemSnapshot(at: started)
            await MainActor.run {
                self.inFlight = false
                guard self.generation == attempt else {
                    if self.timer != nil { self.refresh() }
                    return
                }
                // Keep the last good profiler/advertisement data on failure. A fallback
                // level needs a connected profiler entry from the same refresh.
                guard let known = snapshot.knownNames else {
                    self.baseusProfile = nil
                    if self.lastSnapshot != nil {
                        self.lastSnapshot?.devices.removeAll { $0.viaAccessoryPower || $0.magicProduct != nil }
                        self.rebuildDevices()
                    }
                    return
                }
                self.baseusProfile = self.bluetoothReady ? snapshot.baseus : nil
                self.lastSnapshot = snapshot
                self.knownBluetoothNames = known
                self.audioNames = snapshot.audioNames
                self.monitor.updateKnownNames(snapshot.audioNames)
                self.personalMonitor.updateTargets(snapshot.personalTargets)
                self.personalMonitor.refreshNow()
                self.advertisements = self.monitor.snapshot()
                self.personalReadings = self.personalMonitor.snapshot()
                self.devices = Self.merge(snapshot, advertisements: self.advertisements,
                                          personalReadings: self.personalReadings,
                                          ideviceReadings: self.ideviceReadings, at: Date())
            }
        }
    }

    private func apply(_ readings: [String: AirPodsAdvertisementReading]) {
        advertisements = readings
        rebuildDevices()
    }

    private func applyPersonal(_ readings: [String: ApplePersonalReading]) {
        personalReadings = readings
        rebuildDevices()
    }

    private func applyIDevice(_ readings: [String: ApplePersonalReading]) {
        // The bridge can publish an empty dictionary while it restarts or while the phone
        // is between transports. Keep the previous rows; `merge` still drops anything past
        // the 24-hour retention.
        if readings.isEmpty, !ideviceReadings.isEmpty {
            AppleIDeviceBridge.debugLog("idevice empty; keeping \(ideviceReadings.count) previous reading(s)")
            rebuildDevices()
            return
        }
        ideviceReadings = readings
        rebuildDevices()
    }

    private func rebuildDevices() {
        guard let lastSnapshot else { return }
        devices = Self.merge(lastSnapshot, advertisements: advertisements,
                             personalReadings: personalReadings,
                             ideviceReadings: ideviceReadings, at: Date())
        let watches = devices.filter { $0.category == "Watch" }
        AppleIDeviceBridge.debugLog("devices=\(devices.count) watches=\(watches.map { "\($0.name):\($0.percent ?? -1):connected=\($0.connected):fresh=\($0.fresh):current=\($0.currentBatteryPercent ?? -1)" })")
    }

    /// Manual refresh: re-read every Apple source now instead of waiting for the profiler,
    /// BLE, or libimobiledevice polling cadence. The profiler read is asynchronous; the
    /// BLE listeners and the bridge are kicked synchronously so the click has an immediate
    /// effect even while `system_profiler` is still running.
    func refreshNow() {
        AppleIDeviceBridge.debugLog("manual refresh bluetoothReady=\(bluetoothReady)")
        if bluetoothReady {
            monitor.refreshNow()
            personalMonitor.refreshNow()
        }
        ideviceBridge.refreshNow()
        refresh()
    }

    /// Reads the Bluetooth section of `system_profiler`. Also used by the `--apple` CLI
    /// diagnostic, which must show exactly what the scanner would parse.
    nonisolated static func profilerData() -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return process.terminationStatus == 0 ? data : nil
        } catch {
            return nil
        }
    }

    private nonisolated static func percent(_ raw: Any?) -> Int? {
        guard let string = raw as? String else { return nil }
        let digits = string.filter(\.isNumber)
        guard let value = Int(digits), (0...100).contains(value) else { return nil }
        return value
    }

    // MARK: - system_profiler parsing

    nonisolated static func systemSnapshot(at stamp: Date = Date()) -> Snapshot {
        parseSnapshot(profilerData(), at: stamp, magicAccessories: MagicAccessory.read(),
                      readAccessoryBatteries: SystemAccessoryBattery.read)
    }

    /// Hardware reads stay outside the parser. Accessory power is requested lazily,
    /// at most once per snapshot, for connected devices without a better reading.
    nonisolated static func parseSnapshot(_ data: Data?, at stamp: Date = Date(),
                                         magicAccessories: [MagicAccessory] = [],
                                         readAccessoryBatteries: () -> [SystemAccessoryBattery] = { [] }) -> Snapshot {
        guard let data,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]] else {
            return Snapshot(devices: [], audioNames: [:], knownNames: nil)
        }
        let connectedEntries = sections.flatMap { $0["device_connected"] as? [[String: Any]] ?? [] }
        var connectedNameCounts: [String: Int] = [:]
        for entry in connectedEntries {
            for name in entry.keys {
                connectedNameCounts[AppleDeviceClassifier.normalizedName(name), default: 0] += 1
            }
        }
        let magic = MagicAccessory.coalesced(magicAccessories)
        var profiledAddresses = Set<String>()
        var profiledNames = Set<String>()
        func magicMatch(_ name: String, address: String?) -> MagicAccessory? {
            if let address, let exact = magic.first(where: { $0.address == address }) { return exact }
            guard connectedNameCounts[name] == 1 else { return nil }
            let candidates = magic.filter { MagicAccessory.sameName($0.product, name) }
            guard candidates.count == 1, let match = candidates.first,
                  address == nil || match.address == nil,
                  !connectedNameCounts.keys.contains(where: { $0 != name && MagicAccessory.sameName($0, match.product) })
            else { return nil }
            return match
        }
        var accessoryByName: [String: [SystemAccessoryBattery]]?
        func accessoryPercent(for name: String, address: String?) -> Int? {
            guard connectedNameCounts[name] == 1 else { return nil }
            if accessoryByName == nil {
                accessoryByName = Dictionary(grouping: readAccessoryBatteries(), by: \.name)
            }
            guard let matches = accessoryByName?[name], matches.count == 1,
                  let match = matches.first, match.agreesWithAddress(address) else { return nil }
            return match.percent
        }
        var result: [String: UIDevice] = [:]
        /// Dedupe key (kind + normalised name) → row id. `system_profiler` can briefly
        /// list the same AirPods in both `device_connected` and `device_not_connected`
        /// with different addresses, which used to produce two identical rows: one
        /// overlaid by the advertisement (charging) and one left as the stale base row.
        var resultKeys: [String: String] = [:]
        var audioNames: [String: String] = [:]
        var knownNames = Set<String>()
        var baseus = BaseusAudioProfile()
        var personalTargets: [String: ApplePersonalTarget] = [:]
        var watchTargetsByModel: [String: ApplePersonalTarget] = [:]
        var watchTargets: [String: ApplePersonalTarget] = [:]
        for section in sections {
            // Cached entries first: a currently connected entry for the same address must
            // win, and it carries the fresher state.
            for (key, connected) in [("device_not_connected", false), ("device_connected", true)] {
                guard let entries = section[key] as? [[String: Any]] else { continue }
                for entry in entries {
                    for (name, raw) in entry {
                        guard let info = raw as? [String: Any] else { continue }
                        let normalized = AppleDeviceClassifier.normalizedName(name)
                        guard !normalized.isEmpty else { continue }

                        let hasAudioComponents = ["device_batteryLevelLeft",
                                                  "device_batteryLevelRight",
                                                  "device_batteryLevelCase"].contains { info[$0] != nil }
                        let model = info["device_model"] as? String
                        let minorType = info["device_minorType"] as? String
                        let vendorID = info["device_vendorID"] as? String
                            ?? (info["device_vendorID"] as? NSNumber)?.stringValue
                        let address = SystemAccessoryBattery.bluetoothAddress(info["device_address"] as? String)
                        if let address { profiledAddresses.insert(address) }
                        profiledNames.insert(normalized)
                        let input = connected ? magicMatch(normalized, address: address) : nil
                        var kind = AppleDeviceClassifier.kind(name: name, model: model,
                                                              minorType: minorType,
                                                              hasAudioComponents: hasAudioComponents,
                                                              vendorID: vendorID)
                        // The registry can identify a renamed Magic device even if the
                        // profiler reports only an address and a user-defined name.
                        if kind == nil, let input, vendorID.map(AppleDeviceClassifier.isAppleInputVendor) != false,
                           input.category != nil || AppleDeviceClassifier.category(for: .accessory, minorType: minorType) != "Accessory" {
                            kind = .accessory
                        }
                        // Phones, tablets, watches and Macs are never BLE accessories. Keeping
                        // them out of the allowlist means even a renamed personal device cannot
                        // pass the BLE ownership gate. Unclassified names stay in: they may be
                        // third-party keyboards/mice that `system_profiler` lists but this
                        // classifier does not recognise.
                        if kind?.isPersonalDevice != true { knownNames.insert(normalized) }
                        guard let kind else { continue }
                        if kind == .audio {
                            audioNames[normalized] = name
                            baseus.record(name: name, address: address, online: connected)
                        }
                        if kind == .phone || kind == .tablet || kind == .watch {
                            let target = ApplePersonalTarget(displayName: name, kind: kind,
                                                             model: model, connected: connected)
                            if let existing = personalTargets[normalized] {
                                if connected && !existing.connected {
                                    personalTargets[normalized] = target
                                }
                            } else {
                                personalTargets[normalized] = target
                            }
                            if kind == .watch {
                                if let existing = watchTargets[normalized] {
                                    if connected && !existing.connected {
                                        watchTargets[normalized] = target
                                    }
                                } else {
                                    watchTargets[normalized] = target
                                }
                                if let model, !model.isEmpty {
                                    watchTargetsByModel[AppleDeviceClassifier.normalizedName(model)] = target
                                }
                            }
                        }
                        guard let device = makeDevice(name: name, info: info, kind: kind,
                                                      connected: connected, at: stamp, magic: input, accessoryPercent: {
                            accessoryPercent(for: normalized, address: address ?? input?.address)
                        }) else { continue }
                        let dedupeKey = "\(kind.rawValue)|\(normalized)"
                        if kind == .accessory, connected {
                            // Keep two physical keyboards with the same default product name.
                            // A stale profiler entry must not survive a reconnect or rename.
                            result = result.filter { _, old in
                                old.magicProduct == nil || old.connected ||
                                    (AppleDeviceClassifier.normalizedName(old.name) != normalized &&
                                     (address == nil || old.bluetoothAddress != address))
                            }
                            result[device.id] = device
                            continue
                        }
                        if let existingID = resultKeys[dedupeKey],
                           let existing = result[existingID] {
                            // Keep one row per device. A currently connected entry wins
                            // over the cached one; otherwise the first (cached) entry is
                            // enough for the offline history.
                            if connected && !existing.connected {
                                result.removeValue(forKey: existingID)
                                result[device.id] = device
                                resultKeys[dedupeKey] = device.id
                            }
                            continue
                        }
                        result[device.id] = device
                        resultKeys[dedupeKey] = device.id
                    }
                }
            }
        }
        // Some Bluetooth drivers publish the device only in IORegistry. Do not
        // resurrect explicitly disconnected devices or add their factory name again.
        for input in magic where input.bluetooth && input.category != nil && !input.product.isEmpty {
            let name = AppleDeviceClassifier.normalizedName(input.product)
            if let address = input.address, profiledAddresses.contains(address) { continue }
            guard !profiledNames.contains(where: { MagicAccessory.sameName($0, name) }) else { continue }
            let duplicate = result.values.contains { row in
                guard let product = row.magicProduct, MagicAccessory.sameName(product, name) else { return false }
                return row.bluetoothAddress == nil || input.address == nil || row.bluetoothAddress == input.address
            }
            if duplicate { continue }
            guard let row = makeDevice(name: input.product, info: [:], kind: .accessory, connected: true,
                                       at: stamp, magic: input, accessoryPercent: { nil }) else { continue }
            result[row.id] = row
        }
        var snapshot = Snapshot(
            devices: result.values.sorted {
                let order = $0.name.localizedStandardCompare($1.name)
                return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
            },
            audioNames: audioNames,
            knownNames: knownNames,
            personalTargets: personalTargets,
            watchTargetsByModel: watchTargetsByModel,
            watchTargets: watchTargets.values.sorted {
                $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
            }
        )
        snapshot.baseus = baseus
        return snapshot
    }

    static func parse(_ data: Data?, at stamp: Date = Date()) -> [UIDevice] {
        parseSnapshot(data, at: stamp).devices
    }

    private nonisolated static func makeDevice(name: String, info: [String: Any], kind: AppleDeviceKind,
                                              connected: Bool, at stamp: Date,
                                              magic: MagicAccessory?, accessoryPercent: () -> Int?) -> UIDevice? {
        let address = (info["device_address"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        // Personal rows keep one identity across Bluetooth, USB and Wi-Fi. The link can
        // move between transports, but the user's renames and deletions must stick.
        let id = (kind == .phone || kind == .tablet || kind == .watch)
            ? ApplePersonalDevice.identity(kind: kind, name: name)
            : "apple:" + (address ?? name)
        let minorType = info["device_minorType"] as? String
        let category = AppleDeviceClassifier.category(for: kind, minorType: minorType)

        switch kind {
        case .audio:
            let left = percent(info["device_batteryLevelLeft"])
            let right = percent(info["device_batteryLevelRight"])
            let caseLevel = percent(info["device_batteryLevelCase"])
            let reportedMain = percent(info["device_batteryLevel"]) ?? percent(info["device_batteryLevelMain"])
            let components = [left, right, caseLevel].compactMap { $0 }
            let fallback = connected && components.isEmpty && reportedMain == nil ? accessoryPercent() : nil
            let main = reportedMain ?? fallback
            guard !components.isEmpty || main != nil else { return nil }
            let family = AirPodsFamily.fromProfiler(info, name: name)
            let headline = family == .max ? (main ?? components.max() ?? 0) : (components.min() ?? main ?? 0)
            let earbuds = family != .max && !components.isEmpty
                ? EarbudLevels(left: left, right: right, caseLevel: caseLevel) : nil
            let parts = detail(left: left, right: right, caseLevel: caseLevel)
            return UIDevice(
                id: id, kind: .bluetooth, name: name, category: "Headset",
                status: connected ? "已连接 · 系统蓝牙" : "未连接 · 系统蓝牙",
                percent: headline, charging: nil, full: nil,
                fresh: connected, connected: connected, mapped: false, selectable: false,
                updated: stamp, brightness: nil, volume: nil,
                brightnessEnabled: false, volumeEnabled: false, scanning: false,
                batteryDetail: parts.isEmpty ? main.map { "\($0)%" } : parts,
                earbuds: earbuds, airPodsFamily: family, runtimeEligible: address != nil && fallback == nil,
                viaAccessoryPower: fallback != nil
            )

        case .phone, .tablet, .watch:
            // Personal devices are only shown while the Mac reports them connected. A
            // cached `device_not_connected` phone can be someone else's and must not
            // reappear just because it was paired once.
            guard connected,
                  let level = percent(info["device_batteryLevelMain"]) ?? percent(info["device_batteryLevel"]) else {
                return nil
            }
            return UIDevice(
                id: id, kind: .bluetooth, name: name, category: category,
                status: "已连接 · 系统蓝牙",
                percent: level, charging: nil, full: nil,
                fresh: true, connected: true, mapped: false, selectable: false,
                updated: stamp, brightness: nil, volume: nil,
                brightnessEnabled: false, volumeEnabled: false, scanning: false,
                runtimeEligible: false
            )

        case .accessory:
            let type = magic?.category ?? AppleDeviceClassifier.magicCategory(
                name: name, minorType: minorType, vendorID: info["device_vendorID"] as? String
            ) ?? category
            let reported = ["device_batteryLevelMain", "device_batteryLevel"].lazy.compactMap {
                MagicAccessory.profilerLevel(info[$0])
            }.first
            let fallback = connected && magic?.percent == nil && reported == nil ? accessoryPercent() : nil
            let level = magic?.percent ?? reported ?? fallback
            guard connected || level != nil else { return nil }
            let mac = SystemAccessoryBattery.bluetoothAddress(address) ?? magic?.address
            return UIDevice(
                id: "apple:" + (mac ?? address ?? name), kind: .bluetooth, name: name, category: type,
                status: connected ? (level == nil ? "已连接 · 暂无电量" : "已连接 · 系统蓝牙") : "未连接 · 系统蓝牙",
                percent: level, charging: nil, full: nil,
                fresh: connected && level != nil, connected: connected, mapped: false, selectable: false,
                updated: level == nil ? nil : stamp, brightness: nil, volume: nil,
                brightnessEnabled: false, volumeEnabled: false, scanning: false,
                runtimeEligible: false, viaAccessoryPower: fallback != nil,
                magicProduct: magic.flatMap { $0.product.isEmpty ? nil : $0.product } ?? name, bluetoothAddress: mac
            )

        case .mac, .homePod, .appleTV:
            return nil
        }
    }

    // MARK: - advertisement / personal-device merge

    static func merge(_ snapshot: Snapshot,
                      advertisements: [String: AirPodsAdvertisementReading],
                      personalReadings: [String: ApplePersonalReading] = [:],
                      ideviceReadings: [String: ApplePersonalReading] = [:],
                      at now: Date = Date()) -> [UIDevice] {
        var byName: [String: Int] = [:]
        for (index, device) in snapshot.devices.enumerated() {
            byName[AppleDeviceClassifier.normalizedName(device.name)] = index
        }
        var devices = snapshot.devices

        for (key, reading) in advertisements {
            // The allowlist is the ownership gate: only audio names already paired with this
            // Mac are allowed to contribute advertisement data.
            guard snapshot.audioNames[key] != nil else { continue }
            let age = now.timeIntervalSince(reading.lastSeen)
            guard age >= 0, age <= advertisementRetention else { continue }
            let fresh = age <= advertisementFreshness
            if let index = byName[key] {
                devices[index] = overlay(devices[index], reading: reading, fresh: fresh)
            } else if let device = advertisementDevice(reading, fresh: fresh) {
                byName[key] = devices.count
                devices.append(device)
            }
        }

        // One row per personal device, even when the BLE link and the USB/Wi-Fi bridge
        // both see it. Prefer a live reading over a cached one, then the richer
        // libimobiledevice source (charging state, Watch through its phone), then the
        // newer timestamp.
        var personalByKey: [String: ApplePersonalReading] = [:]
        for reading in personalReadings.values {
            guard let resolved = resolvePersonal(reading, snapshot: snapshot) else { continue }
            let key = AppleDeviceClassifier.normalizedName(resolved.displayName)
            // The BLE monitor already gates on this list. Re-checking here keeps a stale
            // reading from a target that has since been removed out of the list.
            if resolved.source == .bluetooth, snapshot.personalTargets[key] == nil { continue }
            if let existing = personalByKey[key] {
                personalByKey[key] = preferredPersonal(existing, resolved, at: now)
            } else {
                personalByKey[key] = resolved
            }
        }
        for reading in ideviceReadings.values {
            guard let resolved = resolvePersonal(reading, snapshot: snapshot) else { continue }
            let key = AppleDeviceClassifier.normalizedName(resolved.displayName)
            if let existing = personalByKey[key] {
                personalByKey[key] = preferredPersonal(existing, resolved, at: now)
            } else {
                personalByKey[key] = resolved
            }
        }
        for (key, reading) in personalByKey.sorted(by: { $0.key < $1.key }) {
            let age = now.timeIntervalSince(reading.lastSeen)
            guard age >= 0, age <= personalRetention else { continue }
            let fresh = reading.connected && age <= freshness(for: reading)
            if let index = byName[key] {
                let base = devices[index]
                // `system_profiler` can report a phone as connected for Continuity while
                // the USB/Wi-Fi cache still holds an older, now-offline reading. The live
                // row is current evidence; a stale personal reading must not downgrade it
                // to "上次读数" or replace its newer percentage.
                if !fresh, base.connected, base.fresh, base.percent != nil { continue }
                devices[index] = overlayPersonal(base, reading: reading, fresh: fresh)
            } else if let device = personalDevice(reading, fresh: fresh) {
                byName[key] = devices.count
                devices.append(device)
            }
        }

        return devices.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func preferredPersonal(_ a: ApplePersonalReading,
                                          _ b: ApplePersonalReading,
                                          at now: Date) -> ApplePersonalReading {
        let aFresh = a.connected && now.timeIntervalSince(a.lastSeen) <= freshness(for: a)
        let bFresh = b.connected && now.timeIntervalSince(b.lastSeen) <= freshness(for: b)
        if aFresh != bFresh { return aFresh ? a : b }
        if a.connected != b.connected { return a.connected ? a : b }
        let aPriority = a.source == .bluetooth ? 0 : 1
        let bPriority = b.source == .bluetooth ? 0 : 1
        if aPriority != bPriority { return aPriority > bPriority ? a : b }
        return a.lastSeen >= b.lastSeen ? a : b
    }

    /// Resolves the generic names libimobiledevice/Watch output uses (`iPhone16,2`,
    /// `Watch7,4`) against the user-assigned names `system_profiler` already has. A device
    /// whose real name is unrelated to the target is left alone, so a guest phone is never
    /// relabelled as the user's.
    private static func resolvePersonal(_ reading: ApplePersonalReading,
                                        snapshot: Snapshot) -> ApplePersonalReading? {
        guard (0...100).contains(reading.percent) else { return nil }
        var result = reading
        let key = AppleDeviceClassifier.normalizedName(result.displayName)

        if result.kind == .watch {
            let modelKey = AppleDeviceClassifier.normalizedName(result.model ?? result.displayName)
            if let target = snapshot.watchTargetsByModel[modelKey] {
                result.displayName = target.displayName
                result.model = target.model ?? result.model
            } else if snapshot.watchTargets.count == 1, let target = snapshot.watchTargets.first {
                result.displayName = target.displayName
                result.model = target.model ?? result.model
            } else if AppleDeviceClassifier.kind(forProductType: result.displayName) == .watch {
                result.displayName = "Apple Watch"
            }
            return result
        }

        if let target = snapshot.personalTargets[key], target.kind == result.kind {
            result.displayName = target.displayName
            return result
        }
        let candidates = snapshot.personalTargets.values.filter { $0.kind == result.kind }
        if let model = result.model, !model.isEmpty,
           let target = candidates.first(where: {
               AppleDeviceClassifier.normalizedName($0.model ?? "") == AppleDeviceClassifier.normalizedName(model)
           }) {
            result.displayName = target.displayName
            return result
        }
        if candidates.count == 1, isGenericPersonalName(result.displayName),
           let target = candidates.first {
            result.displayName = target.displayName
            return result
        }
        return result
    }

    private static func isGenericPersonalName(_ name: String) -> Bool {
        let normalized = AppleDeviceClassifier.normalizedName(name)
        return AppleDeviceClassifier.kind(forProductType: name) != nil
            || normalized == "iphone" || normalized == "ipad"
            || normalized == "apple watch" || normalized == "watch"
    }

    private static func overlay(_ base: UIDevice, reading: AirPodsAdvertisementReading,
                                fresh: Bool) -> UIDevice {
        var device = base
        let state = reading.state
        let left = state.left.percentage ?? base.earbuds?.left
        let right = state.right.percentage ?? base.earbuds?.right
        let caseLevel = state.caseLevel.percentage ?? base.earbuds?.caseLevel
        let leftCharging = state.left.percentage != nil ? state.left.charging : base.earbuds?.leftCharging
        let rightCharging = state.right.percentage != nil ? state.right.charging : base.earbuds?.rightCharging
        let caseCharging = state.caseLevel.percentage != nil ? state.caseLevel.charging : base.earbuds?.caseCharging
        let components = [left, right, caseLevel].compactMap { $0 }
        if base.viaAccessoryPower && (!fresh || components.isEmpty) { return base }
        if let model = state.modelName { device.airPodsFamily = AirPodsFamily.identify(model) }
        let single = state.usesSingleBattery || device.airPodsFamily == .max
        let headline = single
            ? ([left, right].compactMap { $0 }.max() ?? caseLevel ?? base.percent)
            : (components.min() ?? base.percent)
        let charging = single ? anyCharging(leftCharging, rightCharging)
            : anyCharging(leftCharging, rightCharging, caseCharging)
        let detailText = single
            ? headline.map { "\($0)%\(charging == true ? "⚡" : "")" } ?? ""
            : detail(left: left, right: right, caseLevel: caseLevel,
                     leftCharging: leftCharging, rightCharging: rightCharging, caseCharging: caseCharging)

        device.percent = headline
        device.charging = charging
        device.full = nil // Proximity advertisements report on-power bits, but no full-charge state.
        device.fresh = fresh
        device.viaAdvertisement = true
        device.viaAccessoryPower = false
        device.updated = reading.lastSeen
        device.batteryDetail = detailText.isEmpty ? base.batteryDetail : detailText
        device.earbuds = single || components.isEmpty ? nil : EarbudLevels(
            left: left, right: right, caseLevel: caseLevel,
            leftCharging: leftCharging, rightCharging: rightCharging, caseCharging: caseCharging
        )
        device.status = base.connected
            ? "已连接 · 系统蓝牙"
            : (fresh ? "蓝牙广播 · 附近" : "蓝牙广播 · 上次读数")
        device.runtimeEligible = true
        return device
    }

    /// A paired audio device with no `system_profiler` row yet. Returns nil when the
    /// advertisement carries no level at all (all `0xFF`), so the list does not grow an
    /// empty placeholder row.
    private static func advertisementDevice(_ reading: AirPodsAdvertisementReading,
                                            fresh: Bool) -> UIDevice? {
        let state = reading.state
        let left = state.left.percentage
        let right = state.right.percentage
        let caseLevel = state.caseLevel.percentage
        let leftCharging = state.left.charging
        let rightCharging = state.right.charging
        let caseCharging = state.caseLevel.charging
        let components = [left, right, caseLevel].compactMap { $0 }
        let family = AirPodsFamily.identify(state.modelName ?? reading.displayName)
        let single = state.usesSingleBattery || family == .max
        let headline = single
            ? ([left, right].compactMap { $0 }.max() ?? caseLevel)
            : components.min()
        guard let headline else { return nil }
        let charging = single ? anyCharging(leftCharging, rightCharging)
            : anyCharging(leftCharging, rightCharging, caseCharging)
        let detailText = single
            ? "\(headline)%\(charging == true ? "⚡" : "")"
            : detail(left: left, right: right, caseLevel: caseLevel,
                     leftCharging: leftCharging, rightCharging: rightCharging, caseCharging: caseCharging)
        let id = "apple:adv:" + AppleDeviceClassifier.normalizedName(reading.displayName)
        return UIDevice(
            id: id, kind: .bluetooth, name: reading.displayName, category: "Headset",
            status: fresh ? "蓝牙广播 · 附近" : "蓝牙广播 · 上次读数",
            percent: headline, charging: charging,
            full: nil,
            fresh: fresh, connected: false, mapped: false, selectable: false,
            updated: reading.lastSeen, brightness: nil, volume: nil,
            brightnessEnabled: false, volumeEnabled: false, scanning: false,
            batteryDetail: detailText.isEmpty ? nil : detailText,
            earbuds: single || components.isEmpty ? nil : EarbudLevels(
                left: left, right: right, caseLevel: caseLevel,
                leftCharging: leftCharging, rightCharging: rightCharging, caseCharging: caseCharging
            ),
            airPodsFamily: family, runtimeEligible: true,
            viaAdvertisement: true
        )
    }

    private static func overlayPersonal(_ base: UIDevice, reading: ApplePersonalReading,
                                        fresh: Bool) -> UIDevice {
        var device = base
        device.category = AppleDeviceClassifier.category(for: reading.kind)
        device.percent = reading.percent
        device.charging = reading.charging
        device.full = reading.percent == 100 && reading.charging != true
        device.fresh = fresh
        device.connected = reading.connected
        device.viaAdvertisement = false
        device.earbuds = nil
        device.updated = reading.lastSeen
        device.status = personalStatus(reading, fresh: fresh)
        device.batteryDetail = personalDetail(reading) ?? base.batteryDetail
        device.reportedTime = reading.reportedTime
        device.runtimeEligible = false
        return device
    }

    private static func personalDevice(_ reading: ApplePersonalReading, fresh: Bool) -> UIDevice? {
        guard (0...100).contains(reading.percent) else { return nil }
        return UIDevice(
            id: reading.stableID, kind: .bluetooth, name: reading.displayName,
            category: AppleDeviceClassifier.category(for: reading.kind),
            status: personalStatus(reading, fresh: fresh),
            percent: reading.percent, charging: reading.charging,
            full: reading.percent == 100 && reading.charging != true,
            fresh: fresh, connected: reading.connected, mapped: false, selectable: false,
            updated: reading.lastSeen, brightness: nil, volume: nil,
            brightnessEnabled: false, volumeEnabled: false, scanning: false,
            batteryDetail: personalDetail(reading), reportedTime: reading.reportedTime, runtimeEligible: false
        )
    }

    private static func personalStatus(_ reading: ApplePersonalReading, fresh: Bool) -> String {
        let prefix = "\(reading.source.transportLabel) 读取"
        if fresh { return "\(prefix) · 已连接" }
        if reading.connected { return "\(prefix) · 暂无新读数" }
        return "\(prefix) · 上次读数"
    }

    private static func personalDetail(_ reading: ApplePersonalReading) -> String? {
        guard reading.kind == .watch, let parent = reading.parentName, !parent.isEmpty else {
            return nil
        }
        return "经 \(parent)"
    }

    private static func anyCharging(_ values: Bool?...) -> Bool? {
        let known = values.compactMap { $0 }
        return known.isEmpty ? nil : known.contains(true)
    }

    private nonisolated static func detail(left: Int?, right: Int?, caseLevel: Int?,
                                           leftCharging: Bool? = nil, rightCharging: Bool? = nil,
                                           caseCharging: Bool? = nil) -> String {
        var parts: [String] = []
        if let left { parts.append("L \(left)%\(leftCharging == true ? "⚡" : "")") }
        if let right { parts.append("R \(right)%\(rightCharging == true ? "⚡" : "")") }
        if let caseLevel { parts.append("盒 \(caseLevel)%\(caseCharging == true ? "⚡" : "")") }
        return parts.joined(separator: " · ")
    }
}
