import Foundation
import IOKit.hid

public struct DeviceSample: Equatable, Sendable {
    public var percent: Int?
    public var charging: Bool = false
    public var full: Bool = false
    public var approximate: Bool = false
    public var updated: Date

    public init(reading: BatteryReading, at date: Date = Date()) {
        percent = reading.percent
        charging = reading.charging
        full = reading.full
        approximate = reading.approximate
        updated = date
    }
}

public struct WirelessRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var physical: String
    public var slot: Int
    public var name: String
    public var category: String
    public var status: String
    public var sample: DeviceSample?
    public var connected: Bool
    public var mapped: Bool
    public var published: Bool
    public var selectable: Bool
    public var fresh: Bool
    public var isBluetooth: Bool { false }
}

/// 2.4 GHz receiver engine: enumerate, query, cache, publish.
public final class BatteryEngine: @unchecked Sendable {
    private let lock = NSLock()
    private let publisher = PowerSourcePublisher()
    private var known: [String: (physical: String, name: String, category: String)] = [:]
    private var samples: [String: DeviceSample] = [:]
    private var errors: [String: String] = [:]
    private var published: [String: BatteryReading] = [:]
    private var listeners: [String: HIDChannel] = [:]
    private var refreshTargets: Set<String> = []
    private var deletionTargets: Set<String> = []
    private var linkAttempts: [String: TimeInterval] = [:]
    private var rows: [WirelessRow] = []
    private var stopping = false
    private var forcePoll = true
    private var lastQuery: TimeInterval = 0
    private var lastAccess = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
    private var thread: Thread?
    private var running = false

    /// Errors surface only after this grace period without a fresh sample.
    public static let errorGrace: TimeInterval = 1800
    public var diagnostic = false
    /// Completed passes over the HID device list, exposed so the scan cadence can be checked.
    public var scanCount: Int { lock.lock(); defer { lock.unlock() }; return scans }
    private var scans = 0
    /// Read from the UI and the diagnostics writer, so it lives behind the lock too.
    public var hidAccess: IOHIDAccessType { lock.withLock { access } }
    private var access = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)

    public var snapshot: [WirelessRow] { lock.lock(); defer { lock.unlock() }; return rows }

    public init() {
        loadPersisted()
    }

    // MARK: lifecycle
    public func start() {
        lock.lock()
        guard !running else { lock.unlock(); return }   // a second call must not spawn a second scan loop
        running = true
        stopping = false                                // a restart after stop() has to clear the old flag
        lock.unlock()
        let thread = Thread { [weak self] in self?.run() }
        thread.name = "BatteryHarbor HID"
        self.thread = thread
        thread.start()
    }
    /// Asynchronous: the loop leaves after the pass in flight. `isRunning` reports when it is gone.
    public func stop() {
        lock.lock(); stopping = true; lock.unlock()
    }
    /// Whether the scan thread is still alive; `start()` after `stop()` needs this to go false.
    public var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }
    public func kick() {
        lock.lock(); forcePoll = true; lock.unlock()
    }
    public func refresh(identity: String) {
        lock.lock(); refreshTargets.insert(identity); lock.unlock()
    }
    public func forget(identity: String) {
        lock.lock(); deletionTargets.insert(identity); lock.unlock()
    }
    /// Called when the mapping switch changes so reconciliation runs on the next tick.
    public func settingsChanged() {
        lock.lock(); forcePoll = true; lock.unlock()
    }

    private func run() {
        // This run loop is also how the listener channels (Keychron Link, YJX) receive their
        // reports, but a mode with no sources or timers makes `CFRunLoopRunInMode` return at
        // once — so the wait below never waited and the scan ran back to back, thousands of
        // times a second. The parking timer keeps the mode alive so the wait actually waits.
        if let parking = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + 1e10, 0, 0, 0, { _ in }) {
            CFRunLoopAddTimer(CFRunLoopGetCurrent(), parking, .defaultMode)
        }
        while true {
            lock.lock(); let done = stopping; lock.unlock()
            if done { break }
            // A background Thread starts without an autorelease pool, so the Foundation
            // temporaries a scan creates would otherwise live until the process exits.
            autoreleasepool { scan() }
            for _ in 0..<10 {
                lock.lock(); let urgent = forcePoll; let stopped = stopping; lock.unlock()
                if urgent || stopped { break }
                CFRunLoopRunInMode(.defaultMode, 1, false)
            }
        }
        // Listener channels stay open across passes; close them on the scan thread (the thread
        // that scheduled them) before dropping the references.
        for channel in listeners.values { channel.close() }
        listeners.removeAll()
        for key in published.keys { publisher.withdraw(identity: key) }
        published.removeAll()
        lock.lock(); running = false; lock.unlock()
    }

    // MARK: scan
    private func scan() {
        lock.lock(); scans += 1; lock.unlock()
        let devices = HIDEnumerator.all()
        var present = Set<String>()
        for device in devices where ReceiverTable.kind(for: device.info) != .none {
            present.insert(device.info.physicalID)
        }
        applyDeletions(present: present)

        let interval = Preferences.interval
        let granted = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
        lock.lock()
        access = granted
        var forced = forcePoll
        forcePoll = false
        let targets = refreshTargets
        refreshTargets.removeAll()
        lock.unlock()
        forced = forced || (granted == kIOHIDAccessTypeGranted && lastAccess != granted)
        lastAccess = granted

        let queryStart = Date().timeIntervalSince1970
        let due = ReportPolicy.queryDue(previous: lastQuery, now: queryStart, interval: interval,
                                        forced: forced, newReceiver: false)
        if due { lastQuery = queryStart }
        reconcile(present: present, interval: interval)
        // Rows are published before the queries: a slow receiver must not blank the window.
        buildRows(present: present, interval: interval)

        if ProcessInfo.processInfo.environment["BB_DEBUG"] != nil {
            FileHandle.standardError.write("scan: \(devices.count) devices, present=\(present)\n".data(using: .utf8)!)
        }
        var seen = Set<String>()
        for device in devices {
            if isStopping { break }
            let info = device.info
            guard info.isUSB else { continue }
            let kind = ReceiverTable.kind(for: info)
            guard kind != .none else { continue }
            let physical = info.physicalID
            guard !seen.contains(physical) else { continue }
            seen.insert(physical)
            let profile = ReceiverTable.profile(for: info)
            var name = profile?.name ?? info.product ?? "USB Receiver"
            if kind == .qhw { name = "MCHOSE K87 V3" }
            if kind == .aulaF75 { name = "AULA F75" }
            if kind == .aulaSC580 { name = "AULA SC580" }
            if kind == .yjx { name = "USB Receiver (YJX)" }

            // Logitech devices live in numbered slots: remember them only after a slot
            // answers, otherwise a placeholder slot-0 row duplicates the real device.
            if let profile, kind != .logitech {
                remember(identity: logicalID(physical, 0), physical: physical, name: name, category: profile.category)
            }

            switch kind {
            case .keychronLink:
                handleKeychronLink(device, physical: physical, name: name, due: due, targets: targets)
                continue
            case .yjx:
                handleYJX(device, physical: physical, name: name, due: due, targets: targets)
                continue
            default: break
            }

            // Logitech receivers only ever answer on numbered slots, so the slot-0 row is
            // never populated for them; asking whether *any* slot has a sample keeps an idle
            // receiver from being opened on every pass.
            let identityPrefix = "\(Preferences.identityPrefix)\(physical)."
            let hasSample = lock.withLock { samples.keys.contains { $0.hasPrefix(identityPrefix) } }
            if !due && hasSample && !targets.contains(where: { $0.hasPrefix(identityPrefix) }) {
                continue
            }
            let channel = makeChannel(device, reports: inputReports(for: kind))
            guard channel.open() else {
                errors[physical] = "设备访问被拒绝 \(String(format: "0x%08x", channel.lastError))；请检查输入监控权限"
                continue
            }
            defer { channel.close() }

            switch kind {
            case .logitech:
                queryLogitech(channel, physical: physical, info: info, due: due, targets: targets)
            case .qhw:
                var reading: BatteryReading?
                let sequence = UInt8.random(in: 0...255)
                _ = channel.exchange(reportID: 0x4d, payload: QHW.query(sequence: sequence)) { _, data in
                    reading = QHW.decode(data, reportID: 0x4d, sequence: sequence); return reading != nil
                }
                if let reading {
                    store(reading, physical: physical, slot: 0, name: name, category: "Keyboard")
                    errors.removeValue(forKey: physical)
                } else {
                    errors[physical] = "未收到有效电量；可能休眠或官方驱动正在使用设备"
                }
            case .aulaF75, .aulaSC580:
                queryAula(channel, kind: kind, physical: physical, name: name)
            default:
                guard let profile else { errors[physical] = "未识别该接收器的电量协议"; continue }
                query(profile: profile, channel: channel, physical: physical, name: name, info: info, devices: devices)
            }
        }

        // Drop listener channels whose receiver disappeared: they hold the device open and
        // would otherwise stay behind for every unplug/replug cycle.
        for (physical, channel) in listeners where !present.contains(physical) {
            channel.close()
            listeners.removeValue(forKey: physical)
        }

        // A due query that produced nothing (devices asleep) should not wait a full
        // reporting interval: retry soon so a device that wakes up appears quickly.
        lock.lock()
        let produced = samples.values.contains { $0.updated.timeIntervalSince1970 >= queryStart - 2 }
        lock.unlock()
        if due && !produced && !present.isEmpty {
            lastQuery = queryStart - ReportPolicy.interval(interval) + 60
        }

        reconcile(present: present, interval: interval)
        buildRows(present: present, interval: interval)
    }

    private func inputReports(for kind: ReceiverKind) -> Set<UInt32> {
        switch kind {
        case .logitech: return [0x10, 0x11]
        case .qhw: return [0x4d]
        case .keychronLink: return [0]
        case .yjx: return [0xab, 0xf0]
        case .aulaF75: return [0x13]
        case .keychron: return [0xb4]
        case .steelSeries: return [0]
        case .compx: return [8]
        case .atkKeyboard: return [4]
        case .asusMouse: return [3]
        case .asusOmni: return [1]
        default: return []
        }
    }

    // MARK: per-protocol queries
    private func query(profile: ReceiverProfile, channel: HIDChannel, physical: String, name: String,
                       info: HIDDeviceInfo, devices: [HIDDevice]) {
        var reading: BatteryReading?
        var displayName = name
        switch profile.kind {
        case .razer:
            guard let transaction = profile.transaction else { return }
            if let query = Razer.query(transaction: transaction, command: 0x80),
               let reply = channel.exchange(reportID: 0, payload: query, match: { _, _ in true }).map({ $0.data }),
               let level = Razer.decode(reply, transaction: transaction, command: 0x80) {
                let chargeQuery = Razer.query(transaction: transaction, command: 0x84) ?? Data()
                let chargeReply = channel.exchange(reportID: 0, payload: chargeQuery, match: { _, _ in true })?.data
                let charge = chargeReply.flatMap { Razer.decode($0, transaction: transaction, command: 0x84) }
                if let charge {
                    reading = BatteryReading(percent: level, charging: charge != 0,
                                             full: level == 100 && charge == 0)
                }
            }
        case .compx:
            reading = compxBattery(channel)
        case .mchose:
            guard let reportID = profile.reportID,
                  let query = MCHOSE.query(payloadLength: reportID == 0x11 ? 20 : 64),
                  let reply = channel.featureQuery(query, reportID: reportID, delay: 0.03) else { return }
            reading = MCHOSE.decode(reply, reportID: reportID)
        case .atkKeyboard:
            let sequence = UInt16.random(in: 1...65535)
            _ = channel.exchange(reportID: 4, payload: ATKKeyboard.query(sequence: sequence)) { _, data in
                reading = ATKKeyboard.decode(data, reportID: 4, sequence: sequence); return reading != nil
            }
        case .asusMouse:
            _ = channel.exchange(reportID: 3, payload: ASUS.query(keyboard: false)) { _, data in
                reading = ASUS.decode(data, reportID: 3, keyboard: false); return reading != nil
            }
        case .asusOmni:
            var paired: (name: String, pid: UInt16)?
            _ = channel.exchange(reportID: 1, payload: ASUS.pairQuery()) { _, data in
                paired = ASUS.pairedKeyboard(data, reportID: 1); return paired != nil
            }
            if let paired, let keyboard = devices.first(where: {
                $0.info.physicalID == physical && $0.info.interfaceNumber == 2 && $0.info.usagePage == 0xff00
                    && $0.info.usage == 2
                    && HIDReportMatcher.matches($0.info.reportDescriptor, reportID: 2, mainTag: 9, payloadLength: 63)
            }) {
                let keyboardChannel = makeChannel(keyboard, reports: [2])
                if keyboardChannel.open() {
                    _ = keyboardChannel.exchange(reportID: 2, payload: ASUS.query(keyboard: true)) { _, data in
                        reading = ASUS.decode(data, reportID: 2, keyboard: true); return reading != nil
                    }
                    keyboardChannel.close()
                }
                if reading != nil { displayName = "ASUS " + paired.name }
            }
        case .glorious:
            if let reply = channel.featureQuery(Glorious.query(), delay: 0.1) { reading = Glorious.decode(reply) }
        case .keychron:
            _ = channel.exchange(reportID: 0xb3, payload: Keychron.query()) { _, data in
                reading = Keychron.decode(data, reportID: 0xb4); return reading != nil
            }
        case .steelSeries:
            _ = channel.exchange(reportID: 0, payload: SteelSeries.query()) { reportID, data in
                guard reportID == 0 else { return false }
                reading = SteelSeries.decode(data); return reading != nil
            }
        default:
            break
        }
        if let reading {
            store(reading, physical: physical, slot: 0, name: displayName, category: profile.category)
            errors.removeValue(forKey: physical)
        } else {
            errors[physical] = "未收到有效电量（\(String(format: "0x%08x", channel.lastError))）；请唤醒设备或关闭占用接收器的网页驱动"
        }
    }

    private func compxBattery(_ channel: HIDChannel) -> BatteryReading? {
        var online: BatteryReading?
        guard let onlineQuery = Compx.query(command: 3) else { return nil }
        _ = channel.exchange(reportID: 8, payload: onlineQuery) { _, data in
            online = Compx.decode(data, reportID: 8, command: 3); return online != nil
        }
        guard online?.online == true, let batteryQuery = Compx.query(command: 4) else { return nil }
        var reading: BatteryReading?
        _ = channel.exchange(reportID: 8, payload: batteryQuery) { _, data in
            reading = Compx.decode(data, reportID: 8, command: 4); return reading != nil
        }
        return reading
    }

    private func queryAula(_ channel: HIDChannel, kind: ReceiverKind, physical: String, name: String) {
        var reading: BatteryReading?
        if kind == .aulaF75 {
            _ = channel.exchange(reportID: 0x13, payload: AulaF75.query()) { _, data in
                reading = AulaF75.decode(data, reportID: 0x13); return reading != nil
            }
        } else {
            let sequence = UInt8.random(in: 0...255)
            let query = AulaSC580.query(sequence: sequence)
            if channel.exchange(reportID: 0x0f, payload: query, timeout: 0.02, match: { _, _ in false }) == nil {
                for _ in 0..<3 {
                    if let reply = channel.featureQuery(Data([0x0f, 1, 0x30, 0, sequence, 1, 0]), reportID: 0x0f, delay: 0.1),
                       let decoded = AulaSC580.decode(reply, sequence: sequence) {
                        reading = decoded
                        break
                    }
                }
            }
        }
        if let percent = reading?.percent {
            store(reading!, physical: physical, slot: 0, name: name, category: kind == .aulaF75 ? "Keyboard" : "Mouse")
            errors.removeValue(forKey: physical)
        } else if reading != nil {
            errors[physical] = "设备已连接充电线，接收器不提供真实百分比；切回 2.4G 后刷新"
        } else {
            errors[physical] = "未收到有效电量（\(String(format: "0x%08x", channel.lastError))）；请切到 2.4G、唤醒设备并关闭其他驱动"
        }
    }

    // MARK: Logitech HID++
    private enum HIDPP {
        static func short(slot: UInt8, feature: UInt8, function: UInt8, params: [UInt8] = []) -> Data {
            var message = [UInt8](repeating: 0, count: 6)
            message[0] = slot
            message[1] = feature
            message[2] = (function << 4) | 0x0d
            for (index, value) in params.prefix(3).enumerated() { message[3 + index] = value }
            return Data(message)
        }
        static func featureIndex(_ channel: HIDChannel, slot: UInt8, feature: UInt16, timeout: TimeInterval = 0.3) -> UInt8 {
            let query = short(slot: slot, feature: 0, function: 0,
                              params: [UInt8(feature >> 8), UInt8(feature & 0xff), 0])
            guard let reply = channel.exchangeVerified(reportID: 0x10, payload: query, timeout: timeout, match: { _, data in
                guard let envelope = Logitech.envelope(data, reportID: 0x11) ?? Logitech.envelope(data, reportID: 0x10) else { return false }
                return envelope.slot == Int(slot) && envelope.feature == 0 && envelope.function == 0x0d
            }), let envelope = Logitech.envelope(reply.data, reportID: UInt8(truncatingIfNeeded: reply.reportID)),
               !envelope.payload.isEmpty else { return 0 }
            return [UInt8](envelope.payload)[0]
        }
        static func call(_ channel: HIDChannel, slot: UInt8, feature: UInt8, function: UInt8,
                         params: [UInt8] = [], timeout: TimeInterval = 0.3) -> Data? {
            let query = short(slot: slot, feature: feature, function: function, params: params)
            guard let reply = channel.exchangeVerified(reportID: 0x10, payload: query, timeout: timeout, match: { _, data in
                guard let envelope = Logitech.envelope(data, reportID: 0x11) ?? Logitech.envelope(data, reportID: 0x10) else { return false }
                return envelope.slot == Int(slot) && envelope.feature == Int(feature)
                    && envelope.function == Int((function << 4) | 0x0d)
            }), let envelope = Logitech.envelope(reply.data, reportID: UInt8(truncatingIfNeeded: reply.reportID)) else { return nil }
            return envelope.payload
        }
    }

    private func queryLogitech(_ channel: HIDChannel, physical: String, info: HIDDeviceInfo,
                               due: Bool, targets: Set<String>) {
        // Visit slots this receiver already answered on first: five empty slots cost a
        // timeout each, which is what makes the first reading after launch feel slow.
        var order: [UInt8] = []
        lock.lock()
        let knownSlots = known.keys.filter { $0.hasPrefix("\(Preferences.identityPrefix)\(physical).") }
            .compactMap { UInt8($0.split(separator: ".").last ?? "") }
            .filter { $0 >= 1 && $0 <= 6 }
        lock.unlock()
        order = knownSlots
        if due || order.isEmpty { for slot in UInt8(1)...UInt8(6) where !order.contains(slot) { order.append(slot) } }

        var found = false
        for slot in order {
            if isStopping { break }
            let identity = logicalID(physical, Int(slot))
            if !due && !targets.contains(identity) && samples[identity] != nil { continue }
            // Slots with no history are probed with a short timeout: an awake device answers
            // in milliseconds, so waiting the full window per empty slot only delays the UI.
            let timeout: TimeInterval = knownSlots.contains(slot) ? 0.3 : 0.15
            var reading: BatteryReading?
            for feature: UInt16 in [0x1004, 0x1000] {
                let index = HIDPP.featureIndex(channel, slot: slot, feature: feature, timeout: timeout)
                guard index != 0 else { continue }
                let payload = HIDPP.call(channel, slot: slot, feature: index, function: feature == 0x1004 ? 1 : 0, timeout: timeout)
                if let decoded = Logitech.decodeBattery(payload, feature: feature) { reading = decoded; break }
            }
            guard let reading else { continue }
            let nameIndex = HIDPP.featureIndex(channel, slot: slot, feature: 0x0005, timeout: timeout)
            guard let device = logitechName(channel, slot: slot, index: nameIndex) else {
                errors[physical] = "已读到电量，设备名称或类型尚未确认"
                continue
            }
            store(reading, physical: physical, slot: Int(slot), name: device.name, category: device.category)
            found = true
            if !due { break }
        }
        if found {
            errors.removeValue(forKey: physical)
        } else {
            let hasCached = lock.withLock { samples.contains { $0.key.hasPrefix("\(Preferences.identityPrefix)\(physical).") } }
            if !hasCached { errors[physical] = "未找到支持的电量回复；可能休眠或协议尚未适配" }
        }
    }

    private func logitechName(_ channel: HIDChannel, slot: UInt8, index: UInt8) -> (name: String, category: String)? {
        guard index != 0, let countPayload = HIDPP.call(channel, slot: slot, feature: index, function: 0),
              let count = countPayload.first, count >= 1, count <= 96 else { return nil }
        var name = [UInt8]()
        while name.count < Int(count) {
            guard let part = HIDPP.call(channel, slot: slot, feature: index, function: 1,
                                        params: [UInt8(name.count)]), !part.isEmpty else { return nil }
            name.append(contentsOf: part.prefix(Int(count) - name.count))
        }
        guard let text = String(bytes: name, encoding: .utf8), !text.isEmpty else { return nil }
        let type = HIDPP.call(channel, slot: slot, feature: index, function: 2)?.first ?? 0xff
        let category: String
        switch type {
        case 0, 2: category = "Keyboard"
        case 3...5: category = "Mouse"
        default: category = "Unknown"
        }
        return (text, category)
    }

    // MARK: Keychron Link
    private func handleKeychronLink(_ device: HIDDevice, physical: String, name: String,
                                    due: Bool, targets: Set<String>) {
        remember(identity: logicalID(physical, 0), physical: physical, name: name, category: "Keyboard")
        var listener = listeners[physical]
        if listener == nil {
            let channel = makeChannel(device, reports: [0])
            guard channel.open() else {
                errors[physical] = "设备访问被拒绝 \(String(format: "0x%08x", channel.lastError))；请检查输入监控权限"
                return
            }
            channel.setInputHandler { [weak self] _, data in
                guard let self, let reading = KeychronLink.decode(data) else { return }
                self.store(reading, physical: physical, slot: 0, name: name, category: "Keyboard")
                self.lock.lock(); self.errors.removeValue(forKey: physical); self.forcePoll = true; self.lock.unlock()
            }
            listeners[physical] = channel
            listener = channel
        }
        // A Link dongle answers only while the keyboard is awake, so poll at a bounded rate.
        let now = Date().timeIntervalSince1970
        let missing = lock.withLock { samples[logicalID(physical, 0)] == nil }
        if missing, due || targets.contains(logicalID(physical, 0)) || now - (linkAttempts[physical] ?? 0) >= 120 {
            linkAttempts[physical] = now
            _ = listener?.exchange(reportID: 0, payload: KeychronLink.query()) { _, data in
                KeychronLink.decode(data) != nil
            }
        }
        if samples[logicalID(physical, 0)] != nil {
            errors.removeValue(forKey: physical)
        } else {
            errors[physical] = "等待键盘主动推送电量（当前固件实测无应答）"
        }
    }

    // MARK: YJX
    private func handleYJX(_ device: HIDDevice, physical: String, name: String,
                           due: Bool, targets: Set<String>) {
        remember(identity: logicalID(physical, 0), physical: physical, name: name, category: "Mouse")
        var listener = listeners[physical]
        if listener == nil {
            let channel = makeChannel(device, reports: [0xab, 0xf0])
            guard channel.open() else {
                errors[physical] = "设备访问被拒绝 \(String(format: "0x%08x", channel.lastError))；请检查输入监控权限"
                return
            }
            channel.setInputHandler { [weak self] reportID, data in
                guard let self, let reading = YJX.decode(data, reportID: UInt8(truncatingIfNeeded: reportID)) else { return }
                self.store(reading, physical: physical, slot: 0, name: name, category: "Mouse")
                self.lock.lock(); self.errors.removeValue(forKey: physical); self.forcePoll = true; self.lock.unlock()
            }
            listeners[physical] = channel
            listener = channel
        }
        guard due || targets.contains(logicalID(physical, 0)) else { return }
        _ = listener?.exchange(reportID: 0xf0, payload: YJX.onlineQuery()) { _, data in
            guard let payload = [UInt8](data).dropFirst().first else { return false }
            return payload == 0xed
        }
        var reading: BatteryReading?
        for _ in 0..<2 where reading == nil {
            _ = listener?.exchange(reportID: 0xf0, payload: YJX.batteryQuery()) { _, data in
                reading = YJX.decode(data, reportID: 0xf0); return reading != nil
            }
        }
        if let reading {
            errors.removeValue(forKey: physical)
        } else {
            errors[physical] = "接口已打开，未收到有效 0x30 电量回复；请唤醒设备或关闭占用接收器的网页驱动"
        }
    }

    // MARK: storage
    private func logicalID(_ physical: String, _ slot: Int) -> String { "\(Preferences.identityPrefix)\(physical).\(slot)" }

    private var isStopping: Bool { lock.withLock { stopping } }

    /// Channels poll `isCancelled` while waiting for replies, so `stop()` abandons a query
    /// instead of leaving the thread to sit out every remaining timeout.
    private func makeChannel(_ device: HIDDevice, reports: Set<UInt32>) -> HIDChannel {
        let channel = HIDChannel(device: device.handle)
        channel.allowedInputReports = reports
        channel.isCancelled = { [weak self] in self?.isStopping ?? true }
        return channel
    }

    private func remember(identity: String, physical: String, name: String, category: String) {
        guard category != "Unknown" else { return }
        lock.lock(); known[identity] = (physical, name, category); lock.unlock()
    }

    private func store(_ reading: BatteryReading, physical: String, slot: Int, name: String, category: String) {
        guard category != "Unknown" else { return }
        let identity = logicalID(physical, slot)
        remember(identity: identity, physical: physical, name: name, category: category)
        lock.lock(); samples[identity] = DeviceSample(reading: reading); lock.unlock()
    }

    private func applyDeletions(present: Set<String>) {
        lock.lock()
        let targets = deletionTargets
        deletionTargets.removeAll()
        lock.unlock()
        for identity in targets {
            guard let info = lock.withLock({ known[identity] }), !present.contains(info.physical) else { continue }
            lock.lock()
            known.removeValue(forKey: identity)
            samples.removeValue(forKey: identity)
            published.removeValue(forKey: identity)
            lock.unlock()
            publisher.withdraw(identity: identity)
            Preferences.setMapped(identity, false)
        }
    }

    private func reconcile(present: Set<String>, interval: TimeInterval) {
        let now = Date().timeIntervalSince1970
        lock.lock()
        let knownCopy = known
        let sampleCopy = samples
        lock.unlock()
        for (identity, info) in knownCopy {
            let sample = sampleCopy[identity]
            let fresh = sample.map { ReportPolicy.isFresh(sample: $0.updated.timeIntervalSince1970, now: now, interval: interval) } ?? false
            guard Preferences.mapped(identity), present.contains(info.physical), fresh, let sample else {
                // `published` is read by buildRows under the lock, so every write takes it too.
                let wasPublished = lock.withLock { published.removeValue(forKey: identity) != nil }
                if wasPublished { publisher.withdraw(identity: identity) }
                continue
            }
            let reading = BatteryReading(percent: sample.percent, charging: sample.charging,
                                         full: sample.full, approximate: sample.approximate)
            if publisher.publish(identity: identity, name: info.name, category: info.category, reading: reading) {
                lock.lock(); published[identity] = reading; lock.unlock()
            }
        }
    }

    private func buildRows(present: Set<String>, interval: TimeInterval) {
        let now = Date().timeIntervalSince1970
        var result: [WirelessRow] = []
        lock.lock()
        let knownCopy = known
        let sampleCopy = samples
        let errorCopy = errors
        let publishedCopy = published
        lock.unlock()

        for identity in knownCopy.keys.sorted() {
            guard let info = knownCopy[identity] else { continue }
            let sample = sampleCopy[identity]
            let connected = present.contains(info.physical)
            let fresh = sample.map { ReportPolicy.isFresh(sample: $0.updated.timeIntervalSince1970, now: now, interval: interval) } ?? false
            let isPublished = publishedCopy[identity] != nil
            let mapped = Preferences.mapped(identity)
            var status: String
            if !connected {
                status = "接收器未连接"
            } else if isPublished {
                status = "已映射到系统电量"
            } else if fresh {
                status = mapped ? "等待系统接收" : "已读取，未选择映射"
            } else if let sample {
                let age = now - sample.updated.timeIntervalSince1970
                let clock = DateFormatter.localizedString(from: sample.updated, dateStyle: .none, timeStyle: .short)
                let relative = age >= 3600 ? "\(Int(age / 3600)) 小时前" : "\(max(1, Int(age / 60))) 分钟前"
                status = "上次读取 \(clock)（\(relative)）"
            } else {
                status = "等待有效电量"
            }
            if connected, let error = errorCopy[info.physical],
               (sample == nil || now - (sample?.updated.timeIntervalSince1970 ?? 0) > Self.errorGrace) {
                status += "；" + error
            }
            let slot = Int(identity.split(separator: ".").last ?? "") ?? 0
            result.append(WirelessRow(id: identity, physical: info.physical, slot: slot, name: info.name,
                                      category: info.category, status: status, sample: sample, connected: connected,
                                      mapped: mapped, published: isPublished, selectable: true, fresh: fresh))
        }
        if ProcessInfo.processInfo.environment["BB_DEBUG"] != nil {
            FileHandle.standardError.write("rows: known=\(knownCopy.count) result=\(result.count)\n".data(using: .utf8)!)
        }
        // Persistence and the diagnostics snapshot only change when the rows do; doing that
        // work on every pass is pure churn.
        guard publishRows(result) else { return }
        persist()
        if !diagnostic { writeDiagnostics() }
    }

    /// Publishes the rows and reports whether they differ from the previously published set.
    @discardableResult
    private func publishRows(_ result: [WirelessRow]) -> Bool {
        lock.lock()
        let changed = result != rows
        rows = result
        lock.unlock()
        return changed
    }

    // MARK: persistence
    private func loadPersisted() {
        // Drop the placeholder slot-0 rows the first Swift build saved for Logitech
        // receivers: those devices only ever live in numbered slots.
        if var legacy = UserDefaults.standard.dictionary(forKey: Preferences.knownKey) as? [String: [String: String]] {
            let logitechPhysicals = Set(legacy.values.compactMap { info -> String? in
                guard let physical = info["physical"], physical.hasPrefix("046d:") else { return nil }
                return physical
            })
            for physical in logitechPhysicals {
                let placeholder = "\(Preferences.identityPrefix)\(physical).0"
                let hasRealSlot = legacy.keys.contains { $0.hasPrefix("\(Preferences.identityPrefix)\(physical).") && !$0.hasSuffix(".0") }
                if hasRealSlot { legacy.removeValue(forKey: placeholder) }
            }
            UserDefaults.standard.set(legacy, forKey: Preferences.knownKey)
        }
        if let stored = UserDefaults.standard.dictionary(forKey: Preferences.knownKey) as? [String: [String: String]] {
            for (identity, info) in stored {
                guard let physical = info["physical"], let name = info["name"], let category = info["category"] else { continue }
                known[identity] = (physical, name, category)
            }
        }
        if let stored = UserDefaults.standard.dictionary(forKey: Preferences.samplesKey) as? [String: [String: Any]] {
            for (identity, raw) in stored {
                // Earlier builds stored {reading: {...}, updated: n}; accept both shapes so a
                // cached percentage survives the rewrite.
                let reading = raw["reading"] as? [String: Any] ?? raw
                let percent = (reading["percent"] as? NSNumber)?.intValue
                let stamp = (raw["updated"] as? NSNumber)?.doubleValue ?? 0
                guard stamp > 0 else { continue }
                samples[identity] = DeviceSample(
                    reading: BatteryReading(percent: percent,
                                            charging: (reading["charging"] as? NSNumber)?.boolValue ?? false,
                                            full: (reading["full"] as? NSNumber)?.boolValue ?? false,
                                            approximate: (reading["approximate"] as? NSNumber)?.boolValue ?? false),
                    at: Date(timeIntervalSince1970: stamp))
            }
        }
    }

    private func persist() {
        var knownOut: [String: [String: String]] = [:]
        var samplesOut: [String: [String: Any]] = [:]
        lock.lock()
        for (identity, info) in known {
            knownOut[identity] = ["identity": identity, "physical": info.physical, "name": info.name, "category": info.category]
        }
        for (identity, sample) in samples {
            samplesOut[identity] = ["percent": sample.percent as Any, "charging": sample.charging,
                                    "full": sample.full, "approximate": sample.approximate,
                                    "updated": sample.updated.timeIntervalSince1970]
        }
        lock.unlock()
        UserDefaults.standard.set(knownOut, forKey: Preferences.knownKey)
        UserDefaults.standard.set(samplesOut, forKey: Preferences.samplesKey)
    }

    private func writeDiagnostics() {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/BatteryHarbor", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let report: [String: Any] = [
            "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0",
            "time": Date().timeIntervalSince1970,
            "hidAccess": Int(hidAccess.rawValue),
            "devices": snapshot.map { row -> [String: Any] in
                var entry: [String: Any] = ["identity": row.id, "physical": row.physical, "name": row.name,
                                            "category": row.category, "status": row.status,
                                            "connected": row.connected, "fresh": row.fresh, "mapped": row.mapped]
                if let sample = row.sample {
                    entry["percent"] = sample.percent as Any
                    entry["charging"] = sample.charging
                    entry["full"] = sample.full
                    entry["updated"] = sample.updated.timeIntervalSince1970
                }
                return entry
            },
        ]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted]) {
            // Atomic: a support snapshot should never be readable half-written.
            try? data.write(to: directory.appendingPathComponent("diagnostics.json"), options: .atomic)
        }
    }
}

private extension NSLock {
    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock(); defer { unlock() }
        return try body()
    }
}