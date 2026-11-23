import Foundation
import IOKit.hid

public struct DeviceSample: Equatable, Sendable {
    public var percent: Int?
    public var charging: Bool?
    public var full: Bool?
    public var approximate: Bool = false
    public var updated: Date

    public init(reading: BatteryReading, at date: Date = Date()) {
        percent = reading.percent
        charging = reading.charging
        full = reading.full
        approximate = reading.approximate
        updated = date
    }

    public var charge: ChargeState { ChargeState(charging: charging, full: full) }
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

/// 2.4 GHz receiver engine: enumerate, schedule, query, cache, publish.
///
/// One thread owns every HID channel (the listener protocols need a run loop that stays alive),
/// but each receiver keeps its own due time and a pass has a time budget. A sleeping mouse can
/// therefore cost its own slot and nothing else, instead of delaying every other receiver.
public final class BatteryEngine: @unchecked Sendable {
    /// One receiver and when it is next due.
    private struct Job {
        var device: ReceiverEndpoint
        var kind: ReceiverKind
        var name: String
        var dueAt: TimeInterval
        var failures: Int
    }

    private let lock = NSLock()
    private let source: ReceiverSource
    private let preferences: ReceiverPreferences
    private let publisher: any ReceiverPowerSourceSink
    private let clock: ReceiverClock
    private var known: [String: (physical: String, name: String, category: String)] = [:]
    private var samples: [String: DeviceSample] = [:]
    private var errors: [String: String] = [:]
    private var published: [String: BatteryReading] = [:]
    private var listeners: [String: any ReceiverChannel] = [:]
    /// Resolved HID++ feature indices and device names, so a due pass does not rediscover them.
    private var features: [String: [UInt16: UInt8]] = [:]
    private var names: [String: (name: String, category: String)] = [:]
    private var jobs: [String: Job] = [:]
    /// Last enumeration, kept for the ASUS OMNI paired-keyboard lookup.
    private var enumerated: [ReceiverEndpoint] = []
    /// Receivers that look wireless but have no protocol; surfaced once so users can report them.
    private var unsupported: Set<String> = []
    private var refreshTargets: Set<String> = []
    private var deletionTargets: Set<String> = []
    private var linkAttempts: [String: TimeInterval] = [:]
    private var rows: [WirelessRow] = []
    private var stopping = false
    private var forcePoll = true
    private var lastEnumerate: TimeInterval = 0
    private var lastAccess: IOHIDAccessType
    private var thread: Thread?
    private var running = false
    private var scans = 0
    private var access: IOHIDAccessType

    /// Errors surface only after this grace period without a fresh sample.
    public static let errorGrace: TimeInterval = 1800
    /// How often the HID device list is rebuilt. Plug/unplug shows up within this window.
    public static let enumerateInterval: TimeInterval = 10
    /// Loop wake-up. Kept short so a forced refresh is served in about a second.
    public static let tickInterval: TimeInterval = 1
    /// Query work allowed per pass. Whatever is left over runs on the next tick.
    public static let passBudget: TimeInterval = 2
    public var diagnostic = false
    /// Completed passes over the HID device list, exposed so the scan cadence can be checked.
    public var scanCount: Int { lock.lock(); defer { lock.unlock() }; return scans }
    /// Read from the UI and the diagnostics writer, so it lives behind the lock too.
    public var hidAccess: IOHIDAccessType { lock.withLock { access } }

    public var snapshot: [WirelessRow] { lock.lock(); defer { lock.unlock() }; return rows }

    public convenience init() {
        self.init(source: .system, preferences: .system, publisher: PowerSourcePublisher(), diagnostic: false)
    }

    init(source: ReceiverSource, preferences: ReceiverPreferences, publisher: any ReceiverPowerSourceSink,
         clock: ReceiverClock = .system, diagnostic: Bool = true) {
        self.source = source
        self.preferences = preferences
        self.publisher = publisher
        self.clock = clock
        self.diagnostic = diagnostic
        let initialAccess = source.inputAccess()
        lastAccess = initialAccess
        access = initialAccess
        preferences.migrateHiddenDevicesIfNeeded()
        loadPersisted()
    }

    // MARK: lifecycle
    public func start() {
        lock.lock()
        guard !running else { lock.unlock(); return }   // a second call must not spawn a second scan loop
        running = true
        stopping = false                                // a restart after stop() has to clear the old flag
        forcePoll = true                                // a fresh start enumerates on its first tick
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
            // temporaries a pass creates would otherwise live until the process exits.
            autoreleasepool { pollOnce() }
            lock.lock(); let finished = stopping; lock.unlock()
            if finished { break }
            CFRunLoopRunInMode(.defaultMode, Self.tickInterval, false)
        }
        // Listener channels stay open across passes; close them on the scan thread (the thread
        // that scheduled them) before dropping the references.
        for channel in listeners.values { channel.close() }
        listeners.removeAll()
        for key in published.keys { publisher.withdraw(identity: key) }
        published.removeAll()
        lock.lock(); running = false; lock.unlock()
    }

    // MARK: scheduling
    /// One scheduler step. Only call on the engine thread, or drive steps directly in a
    /// replay that has not started the thread.
    func pollOnce() {
        let now = clock.date().timeIntervalSince1970
        let forced = lock.withLock { () -> Bool in
            let value = forcePoll
            forcePoll = false
            return value
        }
        if forced || now - lastEnumerate >= Self.enumerateInterval {
            enumerate(now: now, forced: forced)
        }
        applyRefreshTargets(now: clock.date().timeIntervalSince1970)
        drain(now: clock.date().timeIntervalSince1970)
    }

    /// A refresh request has to reach the scheduler before the due-time scan picks a job.
    private func applyRefreshTargets(now: TimeInterval) {
        lock.lock()
        let targets = refreshTargets
        for identity in targets {
            guard let physical = Self.physicalID(of: identity) else { continue }
            if var job = jobs[physical], job.dueAt > now { job.dueAt = now; jobs[physical] = job }
        }
        lock.unlock()
    }

    private func drain(now: TimeInterval) {
        let deadline = clock.date().timeIntervalSince1970 + Self.passBudget
        while !isStopping {
            lock.lock()
            var picked: (String, Job)?
            for (physical, job) in jobs where job.dueAt <= now {
                if let current = picked {
                    if job.dueAt < current.1.dueAt { picked = (physical, job) }
                } else {
                    picked = (physical, job)
                }
            }
            // Take it out of the due set first: a query that fails must not be retried in a loop.
            if let physical = picked?.0 { jobs[physical]?.dueAt = .greatestFiniteMagnitude }
            lock.unlock()
            guard let (physical, job) = picked else { break }

            let targets = targets(for: physical)
            let produced = run(job, physical: physical, targets: targets)
            consumeTargets(for: physical)
            schedule(physical: physical, produced: produced)

            let interval = preferences.interval
            let present = presentSet()
            reconcile(present: present, interval: interval)
            buildRows(present: present, interval: interval)
            if clock.date().timeIntervalSince1970 >= deadline { break }
        }
    }

    private func targets(for physical: String) -> Set<String> {
        lock.withLock { refreshTargets.filter { Self.physicalID(of: $0) == physical } }
    }

    private func consumeTargets(for physical: String) {
        lock.lock()
        refreshTargets = refreshTargets.filter { Self.physicalID(of: $0) != physical }
        lock.unlock()
    }

    /// Per-receiver due time: a full interval after a reading, a short bounded backoff after an
    /// empty pass so a sleeping device is picked up quickly without a tight retry loop.
    private func schedule(physical: String, produced: Bool) {
        let now = clock.date().timeIntervalSince1970
        let interval = preferences.interval
        lock.lock()
        guard var job = jobs[physical] else { lock.unlock(); return }
        if produced {
            job.failures = 0
            job.dueAt = ReportPolicy.nextDue(now: now, produced: true, failures: 0, interval: interval,
                                             jitter: Double.random(in: 0...60))
        } else {
            job.failures += 1
            job.dueAt = ReportPolicy.nextDue(now: now, produced: false, failures: job.failures, interval: interval)
        }
        jobs[physical] = job
        lock.unlock()
    }

    private func presentSet() -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        return Set(jobs.keys).union(unsupported)
    }

    /// `app.batteryharbor.<vid>:<pid>:<location>.<slot>` → `<vid>:<pid>:<location>`.
    static func physicalID(of identity: String) -> String? {
        guard identity.hasPrefix(Preferences.identityPrefix) else { return nil }
        let rest = identity.dropFirst(Preferences.identityPrefix.count)
        guard let dot = rest.lastIndex(of: ".") else { return nil }
        let physical = String(rest[rest.startIndex..<dot])
        return physical.isEmpty ? nil : physical
    }

    private func latestStamp(physical: String) -> TimeInterval {
        lock.lock(); defer { lock.unlock() }
        let prefix = "\(Preferences.identityPrefix)\(physical)."
        var latest: TimeInterval = 0
        for (identity, sample) in samples where identity.hasPrefix(prefix) {
            latest = max(latest, sample.updated.timeIntervalSince1970)
        }
        return latest
    }

    // MARK: enumeration
    private func enumerate(now: TimeInterval, forced: Bool) {
        lock.lock(); scans += 1; lock.unlock()
        lastEnumerate = now
        let devices = source.enumerate()
        enumerated = devices
        let classified = devices.map { (device: $0, profile: ReceiverTable.profile(for: $0.info)) }
        // One USB receiver can expose several interfaces. Prefer its known vendor protocol
        // over the standard-HID fallback even if IOKit enumerated the fallback first.
        let ordered = classified.filter { $0.profile != nil && $0.profile?.kind != .standardHID }
            + classified.filter { $0.profile?.kind == .standardHID }
            + classified.filter { $0.profile == nil }

        var present = Set(classified.compactMap { $0.profile == nil ? nil : $0.device.info.physicalID })
        applyDeletions(present: present)
        adoptMovedReceivers(present: present)

        let granted = source.inputAccess()
        lock.lock(); access = granted; lock.unlock()
        let becameGranted = granted == kIOHIDAccessTypeGranted && lastAccess != granted
        lastAccess = granted
        let forceAll = forced || becameGranted

        var seen = Set<String>()
        var unrecognized = Set<String>()
        var changedProtocols = Set<String>()
        for (device, profile) in ordered {
            let info = device.info
            guard info.isUSB else { continue }
            let kind = profile?.kind ?? .none
            if kind == .none {
                // Only flag a dongle that has no matched interface at all: a receiver's second
                // vendor collection must not shadow the interface that carries the protocol.
                if ReceiverTable.looksLikeReceiver(info), !present.contains(info.physicalID),
                   unrecognized.insert(info.physicalID).inserted {
                    // It must count as present, or the placeholder row says "receiver not
                    // connected" while the dongle is sitting in a port.
                    present.insert(info.physicalID)
                    remember(identity: logicalID(info.physicalID, 0), physical: info.physicalID,
                             name: info.product ?? "USB Receiver", category: "Accessory")
                }
                continue
            }
            let physical = info.physicalID
            guard seen.insert(physical).inserted else { continue }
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

            lock.lock()
            if var job = jobs[physical] {
                job.device = device
                if job.kind != kind {
                    changedProtocols.insert(physical)
                    job.kind = kind
                    job.failures = 0
                    job.dueAt = now
                    linkAttempts.removeValue(forKey: physical)
                }
                job.name = name
                if forceAll { job.dueAt = now }
                jobs[physical] = job
            } else {
                // A receiver seen for the first time is queried on the next tick.
                jobs[physical] = Job(device: device, kind: kind, name: name, dueAt: now, failures: 0)
            }
            lock.unlock()
        }

        lock.lock()
        let gone = jobs.keys.filter { !seen.contains($0) }
        for physical in gone {
            jobs.removeValue(forKey: physical)
            linkAttempts.removeValue(forKey: physical)
        }
        unsupported = unrecognized
        lock.unlock()

        // Do not keep an old listener or protocol cache once its matching interface is gone.
        for physical in changedProtocols.union(gone) {
            listeners.removeValue(forKey: physical)?.close()
            invalidateCaches(physical: physical)
            errors.removeValue(forKey: physical)
        }

        let interval = preferences.interval
        reconcile(present: present, interval: interval)
        buildRows(present: present, interval: interval)

        if ProcessInfo.processInfo.environment["BB_DEBUG"] != nil {
            FileHandle.standardError.write("scan: \(devices.count) devices, present=\(present)\n".data(using: .utf8)!)
        }
    }

    /// A dongle moved to another USB port changes its locationID, which is part of every stored
    /// identity. When exactly one absent port-scoped group and one present receiver share a
    /// vid:pid (and slot), move the old entries over instead of making the user re-map.
    private func adoptMovedReceivers(present: Set<String>) {
        let identities = lock.withLock { Array(known.keys) }
        for pair in Self.adoptableIdentities(known: identities, present: present) {
            guard let physical = Self.physicalID(of: pair.new),
                  lock.withLock({ known[pair.new] == nil }) else { continue }
            migrate(identity: pair.old, to: pair.new, physical: physical)
        }
    }

    /// Pure form of the adoption rule, so the ambiguity guard can be tested without hardware.
    /// Returns nothing when two receivers of the same model make the match ambiguous.
    static func adoptableIdentities(known identities: [String], present: Set<String>) -> [(old: String, new: String)] {
        var groups: [String: [String]] = [:]
        for identity in identities {
            guard let physical = physicalID(of: identity) else { continue }
            let slot = identity.split(separator: ".").last.map(String.init) ?? "0"
            let parts = physical.split(separator: ":")
            guard parts.count == 3 else { continue }
            groups["\(parts[0]):\(parts[1]):\(slot)", default: []].append(identity)
        }
        var result: [(old: String, new: String)] = []
        for (_, group) in groups {
            let missing = group.filter { identity in
                guard let physical = physicalID(of: identity) else { return false }
                return !present.contains(physical)
            }
            guard missing.count == 1, missing.count == group.count, let old = missing.first,
                  let oldPhysical = physicalID(of: old) else { continue }
            let parts = oldPhysical.split(separator: ":")
            guard parts.count == 3 else { continue }
            let candidates = present.filter { $0.hasPrefix("\(parts[0]):\(parts[1]):") }
            guard candidates.count == 1, let newPhysical = candidates.first, newPhysical != oldPhysical else { continue }
            let slot = old.split(separator: ".").last.map(String.init) ?? "0"
            result.append((old, "\(Preferences.identityPrefix)\(newPhysical).\(slot)"))
        }
        return result.sorted { $0.old < $1.old }
    }

    private func migrate(identity old: String, to new: String, physical: String) {
        lock.lock()
        guard let info = known.removeValue(forKey: old) else { lock.unlock(); return }
        known[new] = (physical, info.name, info.category)
        if let sample = samples.removeValue(forKey: old) { samples[new] = sample }
        if let cached = features.removeValue(forKey: old) { features[new] = cached }
        if let name = names.removeValue(forKey: old) { names[new] = name }
        let wasPublished = published.removeValue(forKey: old) != nil
        lock.unlock()
        if wasPublished { publisher.withdraw(identity: old) }

        if preferences.mapped(old) {
            preferences.setMapped(old, false)
            preferences.setMapped(new, true)
        }
        var names = preferences.deviceNames
        if let custom = names.removeValue(forKey: old) {
            names[new] = custom
            preferences.deviceNames = names
        }
        preferences.moveDeletion(from: old, to: new)
    }

    private func invalidateCaches(physical: String) {
        lock.lock()
        let prefix = "\(Preferences.identityPrefix)\(physical)."
        features = features.filter { !$0.key.hasPrefix(prefix) }
        names = names.filter { !$0.key.hasPrefix(prefix) }
        lock.unlock()
    }

    private func inputReports(for kind: ReceiverKind) -> Set<UInt32> {
        switch kind {
        case .logitech: return [0x10, 0x11]
        case .qhw: return [0x4d]
        case .keychronLink: return [0]
        case .pmo: return [0]
        case .yjx: return [0xab, 0xf0]
        case .aulaF75: return [0x13]
        case .keychron: return [0xb4]
        case .steelSeries: return [0]
        case .compx: return [8]
        case .atkKeyboard: return [4]
        case .asusMouse: return [3]
        case .asusOmni: return [1]
        case .endgameGear, .vaxee, .nordicDongle, .standardHID: return []
        default: return []
        }
    }

    // MARK: one receiver
    /// Runs one receiver's query. Returns whether a fresh sample was stored.
    private func run(_ job: Job, physical: String, targets: Set<String>) -> Bool {
        let kind = job.kind
        let before = latestStamp(physical: physical)
        switch kind {
        case .keychronLink:
            handleKeychronLink(job.device, physical: physical, name: job.name,
                               fullSweep: targets.isEmpty, targets: targets)
        case .yjx:
            handleYJX(job.device, physical: physical, name: job.name,
                      fullSweep: targets.isEmpty, targets: targets)
        default:
            let channel = makeChannel(job.device, reports: inputReports(for: kind))
            guard channel.open() else {
                errors[physical] = "设备访问被拒绝 \(String(format: "0x%08x", channel.lastError))；请检查输入监控权限"
                return false
            }
            defer { channel.close() }
            switch kind {
            case .logitech:
                queryLogitech(channel, physical: physical, fullSweep: targets.isEmpty, targets: targets)
            case .qhw:
                var reading: BatteryReading?
                let sequence = UInt8.random(in: 0...255)
                _ = channel.exchange(reportID: 0x4d, payload: QHW.query(sequence: sequence)) { _, data in
                    reading = QHW.decode(data, reportID: 0x4d, sequence: sequence); return reading != nil
                }
                if let reading {
                    store(reading, physical: physical, slot: 0, name: job.name, category: "Keyboard")
                    errors.removeValue(forKey: physical)
                } else {
                    errors[physical] = "未收到有效电量；可能休眠或官方驱动正在使用设备"
                }
            case .aulaF75, .aulaSC580:
                queryAula(channel, kind: kind, physical: physical, name: job.name)
            default:
                guard let profile = ReceiverTable.profile(for: job.device.info) else {
                    errors[physical] = "未识别该接收器的电量协议"
                    return false
                }
                query(profile: profile, channel: channel, physical: physical, name: job.name)
            }
        }
        return latestStamp(physical: physical) > before
    }

    private func makeChannel(_ device: ReceiverEndpoint, reports: Set<UInt32>) -> any ReceiverChannel {
        let channel = device.makeChannel()
        channel.allowedInputReports = reports
        channel.isCancelled = { [weak self] in self?.isStopping ?? true }
        return channel
    }

    // MARK: per-protocol queries
    private func query(profile: ReceiverProfile, channel: any ReceiverChannel, physical: String, name: String) {
        var reading: BatteryReading?
        var displayName = name
        var message: String?
        switch profile.kind {
        case .pmo:
            // PMO HUB wraps a start / battery / stop sequence in 32-byte reports.
            _ = channel.exchange(reportID: 0, payload: PMO.query(0x10), timeout: 0.3) { _, _ in true }
            _ = channel.exchange(reportID: 0, payload: PMO.query(0x30), timeout: 0.8) { _, data in
                reading = PMO.decode(data)
                return reading != nil
            }
            _ = channel.exchange(reportID: 0, payload: PMO.query(0x11), timeout: 0.2) { _, _ in true }
        case .standardHID:
            if let field = profile.standard { reading = StandardBattery.read(field, from: channel) }
            message = "标准 HID 电量字段暂无可读值；请唤醒设备后重试"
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
            let result = compxBattery(channel)
            reading = result.reading
            message = result.message
        case .mchose:
            guard let reportID = profile.reportID,
                  let query = MCHOSE.query(payloadLength: reportID == 0x11 ? 20 : 64),
                  let reply = channel.featureQuery(query, reportID: reportID, delay: 0.03) else { return }
            reading = MCHOSE.decode(reply, reportID: reportID)
        case .atkKeyboard:
            let sequence = UInt16.random(in: 1...65535)
            let length = profile.payloadLength ?? 31
            _ = channel.exchange(reportID: 4, payload: ATKKeyboard.query(sequence: sequence, length: length)) { _, data in
                reading = ATKKeyboard.decode(data, reportID: 4, sequence: sequence, length: length)
                return reading != nil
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
            if let paired, let keyboard = enumerated.first(where: {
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
        case .endgameGear:
            // The first read only wakes the receiver; a second one carries the level.
            var reply = channel.featureQuery(EndgameGear.query(), reportID: 0xa1, delay: 0.35)
            if reply.flatMap(EndgameGear.decode) == nil {
                reply = channel.featureQuery(EndgameGear.query(), reportID: 0xa1, delay: 0.35)
            }
            reading = EndgameGear.decode(reply)
            if reading == nil, reply != nil { message = "接收器已应答但设备休眠或未就绪，稍后自动重试" }
        case .vaxee:
            reading = VAXEE.decode(channel.featureQuery(VAXEE.query(), reportID: 0x0e, delay: 0.12))
        case .nordicDongle:
            reading = NordicDongle.decode(channel.featureQuery(NordicDongle.query(), reportID: 0x05, delay: 0.09))
        case .keychron:
            _ = channel.exchange(reportID: 0xb3, payload: Keychron.query()) { _, data in
                reading = Keychron.decode(data, reportID: 0xb4); return reading != nil
            }
        case .steelSeries:
            // The 0x92 family answers the older command; 0xD2 the modern one. Some models
            // reply to only one of them, so try both before giving up.
            for command in SteelSeries.commands {
                _ = channel.exchange(reportID: 0, payload: SteelSeries.query(command: command)) { reportID, data in
                    guard reportID == 0 else { return false }
                    reading = SteelSeries.decode(data); return reading != nil
                }
                if reading != nil { break }
            }
        default:
            break
        }
        if let reading {
            store(reading, physical: physical, slot: 0, name: displayName, category: profile.category)
            errors.removeValue(forKey: physical)
        } else {
            errors[physical] = message ?? "未收到有效电量（\(String(format: "0x%08x", channel.lastError))）；请唤醒设备或关闭占用接收器的网页驱动"
        }
    }

    /// Two commands: "is the paired device online" then "what is its battery". Telling the two
    /// failures apart is what lets the row say "device is off" instead of a bare timeout.
    private func compxBattery(_ channel: any ReceiverChannel) -> (reading: BatteryReading?, message: String?) {
        guard let onlineQuery = Compx.query(command: 3) else { return (nil, "未识别该接收器的电量协议") }
        var online: BatteryReading?
        _ = channel.exchange(reportID: 8, payload: onlineQuery) { _, data in
            online = Compx.decode(data, reportID: 8, command: 3); return online != nil
        }
        guard let online else {
            return (nil, "接收器无回复（\(String(format: "0x%08x", channel.lastError))）；请关闭占用接收器的网页驱动后重试")
        }
        guard online.online == true else { return (nil, "设备未开机或未切到 2.4G") }
        guard let batteryQuery = Compx.query(command: 4) else { return (nil, nil) }
        var reading: BatteryReading?
        _ = channel.exchange(reportID: 8, payload: batteryQuery) { _, data in
            reading = Compx.decode(data, reportID: 8, command: 4); return reading != nil
        }
        return (reading, reading == nil ? "设备在线，但这次没有回报电量；稍后会自动重试" : nil)
    }

    private func queryAula(_ channel: any ReceiverChannel, kind: ReceiverKind, physical: String, name: String) {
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
        if reading?.percent != nil {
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
            message[2] = Logitech.subID(function)
            for (index, value) in params.prefix(3).enumerated() { message[3 + index] = value }
            return Data(message)
        }
        static func featureIndex(_ channel: any ReceiverChannel, slot: UInt8, feature: UInt16, timeout: TimeInterval = 0.3) -> UInt8 {
            let sub = Logitech.subID(0)
            let query = short(slot: slot, feature: 0, function: 0,
                              params: [UInt8(feature >> 8), UInt8(feature & 0xff), 0])
            guard let reply = channel.verifiedExchange(reportID: 0x10, payload: query, timeout: timeout, match: { _, data in
                guard let envelope = Logitech.envelope(data, reportID: 0x11) ?? Logitech.envelope(data, reportID: 0x10) else { return false }
                return envelope.slot == Int(slot) && envelope.feature == 0 && envelope.function == Int(sub)
            }, reject: { _, data in Logitech.isError(data, slot: slot, subID: sub) }),
               let envelope = Logitech.envelope(reply.data, reportID: UInt8(truncatingIfNeeded: reply.reportID)),
               !envelope.payload.isEmpty else { return 0 }
            return [UInt8](envelope.payload)[0]
        }
        static func call(_ channel: any ReceiverChannel, slot: UInt8, feature: UInt8, function: UInt8,
                         params: [UInt8] = [], timeout: TimeInterval = 0.3) -> Data? {
            let sub = Logitech.subID(function)
            let query = short(slot: slot, feature: feature, function: function, params: params)
            guard let reply = channel.verifiedExchange(reportID: 0x10, payload: query, timeout: timeout, match: { _, data in
                guard let envelope = Logitech.envelope(data, reportID: 0x11) ?? Logitech.envelope(data, reportID: 0x10) else { return false }
                return envelope.slot == Int(slot) && envelope.feature == Int(feature) && envelope.function == Int(sub)
            }, reject: { _, data in Logitech.isError(data, slot: slot, subID: sub) }),
               let envelope = Logitech.envelope(reply.data, reportID: UInt8(truncatingIfNeeded: reply.reportID)) else { return nil }
            return envelope.payload
        }
    }

    private func cachedFeature(_ identity: String, _ feature: UInt16) -> UInt8? {
        lock.withLock { features[identity]?[feature] }
    }

    private func dropFeature(_ identity: String, _ feature: UInt16) {
        lock.lock(); features[identity]?.removeValue(forKey: feature); lock.unlock()
    }

    /// Outcome of asking a receiver for one feature index.
    private enum FeatureProbe {
        case index(UInt8)
        /// The receiver answered but the feature is not present on this device.
        case absent
        /// The receiver answered with an error frame for this *slot* (no device there).
        case rejected
    }

    /// Asks for a feature index without letting the channel-wide `rejected` flag leak into the
    /// caller's control flow. A device that lacks 0x1004 but has 0x1000 (the G304 is one) must
    /// still be read, so "feature absent" and "slot empty" are separate outcomes.
    private func probeFeature(_ channel: any ReceiverChannel, slot: UInt8, feature: UInt16,
                              identity: String, timeout: TimeInterval) -> FeatureProbe {
        if let cached = cachedFeature(identity, feature), cached != 0 { return .index(cached) }
        let sub = Logitech.subID(0)
        let query = HIDPP.short(slot: slot, feature: 0, function: 0,
                                params: [UInt8(feature >> 8), UInt8(feature & 0xff)])
        let reply = channel.verifiedExchange(reportID: 0x10, payload: query, timeout: timeout, match: { _, data in
            guard let envelope = Logitech.envelope(data, reportID: 0x11) ?? Logitech.envelope(data, reportID: 0x10) else { return false }
            return envelope.slot == Int(slot) && envelope.feature == 0 && envelope.function == Int(sub)
        }, reject: { _, data in Logitech.isError(data, slot: slot, subID: sub) })
        if channel.rejected { return .rejected }
        guard let reply,
              let envelope = Logitech.envelope(reply.data, reportID: UInt8(truncatingIfNeeded: reply.reportID)),
              let first = envelope.payload.first else { return .absent }
        guard first != 0 else { return .absent }
        lock.lock(); features[identity, default: [:]][feature] = first; lock.unlock()
        return .index(first)
    }

    /// One slot's battery answer.
    private enum BatteryProbe {
        case reading(BatteryReading)
        /// Slot is alive but no supported battery feature answered.
        case absent
        /// Every feature query was answered with an error frame: nothing is paired to the slot.
        case rejected
    }

    /// Tries 0x1004 (unified battery) then 0x1000 (battery status) on one slot. Both are tried
    /// regardless of the first one being absent — that is the difference between a G304, which
    /// only has 0x1000, reading reliably and reading only when a lookup happens to time out.
    private func readLogitechBattery(_ channel: any ReceiverChannel, slot: UInt8,
                                     identity: String, timeout: TimeInterval) -> BatteryProbe {
        var sawRejection = false
        for feature: UInt16 in [0x1004, 0x1000] {
            switch probeFeature(channel, slot: slot, feature: feature, identity: identity, timeout: timeout) {
            case .rejected:
                sawRejection = true
                continue
            case .absent:
                continue
            case .index(let index):
                let function: UInt8 = feature == 0x1004 ? 1 : 0
                if let payload = HIDPP.call(channel, slot: slot, feature: index, function: function, timeout: timeout),
                   let decoded = Logitech.decodeBattery(payload, feature: feature) {
                    return .reading(decoded)
                }
                // A cached index can go stale after re-pairing: drop it and resolve once more.
                guard cachedFeature(identity, feature) != nil else { continue }
                dropFeature(identity, feature)
                if case .index(let retry) = probeFeature(channel, slot: slot, feature: feature,
                                                         identity: identity, timeout: timeout),
                   let payload = HIDPP.call(channel, slot: slot, feature: retry, function: function, timeout: timeout),
                   let decoded = Logitech.decodeBattery(payload, feature: feature) {
                    return .reading(decoded)
                }
            }
        }
        return sawRejection ? .rejected : .absent
    }

    private func queryLogitech(_ channel: any ReceiverChannel, physical: String, fullSweep: Bool, targets: Set<String>) {
        // Visit slots this receiver already answered on first: five empty slots cost a round trip
        // each, which is what makes the first reading after launch feel slow.
        lock.lock()
        let knownSlots = known.keys.filter { $0.hasPrefix("\(Preferences.identityPrefix)\(physical).") }
            .compactMap { UInt8($0.split(separator: ".").last ?? "") }
            .filter { $0 >= 1 && $0 <= 6 }
            .sorted()
        lock.unlock()
        var order = knownSlots
        if fullSweep { for slot in UInt8(1)...UInt8(6) where !order.contains(slot) { order.append(slot) } }

        var found = false
        var rejected = 0
        var probed = 0
        for slot in order {
            if isStopping { break }
            let identity = logicalID(physical, Int(slot))
            if !fullSweep && !targets.contains(identity) && lock.withLock({ samples[identity] != nil }) { continue }
            probed += 1
            // Slots with no history are probed with a short timeout: an awake device answers
            // in milliseconds, so waiting the full window per empty slot only delays the UI.
            let timeout: TimeInterval = knownSlots.contains(slot) ? 0.3 : 0.15
            switch readLogitechBattery(channel, slot: slot, identity: identity, timeout: timeout) {
            case .reading(let reading):
                let device = logitechDevice(channel, slot: slot, identity: identity, timeout: timeout)
                    ?? (name: "Logitech 设备 \(slot)", category: "Accessory")
                store(reading, physical: physical, slot: Int(slot), name: device.name, category: device.category)
                found = true
                if !fullSweep { return }
            case .rejected:
                rejected += 1
            case .absent:
                break
            }
        }
        if found {
            errors.removeValue(forKey: physical)
        } else if probed > 0, rejected == probed {
            // Every slot answered "no such device": the receiver is fine, the device is off.
            errors[physical] = "接收器已连接，但未检测到已配对设备；请开启设备或重新配对"
        } else {
            let hasCached = lock.withLock { samples.contains { $0.key.hasPrefix("\(Preferences.identityPrefix)\(physical).") } }
            if !hasCached { errors[physical] = "未找到支持的电量回复；可能休眠或协议尚未适配" }
        }
    }

    private func logitechDevice(_ channel: any ReceiverChannel, slot: UInt8, identity: String,
                                timeout: TimeInterval) -> (name: String, category: String)? {
        if let cached = lock.withLock({ names[identity] }) { return cached }
        guard case .index(let index) = probeFeature(channel, slot: slot, feature: 0x0005,
                                                    identity: identity, timeout: timeout),
              let countPayload = HIDPP.call(channel, slot: slot, feature: index, function: 0, timeout: timeout),
              let count = countPayload.first, count >= 1, count <= 96 else { return nil }
        var name = [UInt8]()
        while name.count < Int(count) {
            guard let part = HIDPP.call(channel, slot: slot, feature: index, function: 1,
                                        params: [UInt8(name.count)], timeout: timeout), !part.isEmpty else { return nil }
            name.append(contentsOf: part.prefix(Int(count) - name.count))
        }
        guard let text = String(bytes: name, encoding: .utf8), !text.isEmpty else { return nil }
        let type = HIDPP.call(channel, slot: slot, feature: index, function: 2, timeout: timeout)?.first ?? 0xff
        let device = (name: text, category: Logitech.category(forType: type))
        lock.lock(); names[identity] = device; lock.unlock()
        return device
    }

    // MARK: Keychron Link
    private func handleKeychronLink(_ device: ReceiverEndpoint, physical: String, name: String,
                                    fullSweep: Bool, targets: Set<String>) {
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
        let now = clock.date().timeIntervalSince1970
        let missing = lock.withLock { samples[logicalID(physical, 0)] == nil }
        let identity = logicalID(physical, 0)
        if missing, fullSweep || targets.contains(identity) || now - (linkAttempts[physical] ?? 0) >= 120 {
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
    private func handleYJX(_ device: ReceiverEndpoint, physical: String, name: String,
                           fullSweep: Bool, targets: Set<String>) {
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
        let identity = logicalID(physical, 0)
        guard fullSweep || targets.contains(identity) else { return }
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
        if reading != nil {
            errors.removeValue(forKey: physical)
        } else {
            errors[physical] = "接口已打开，未收到有效 0x30 电量回复；请唤醒设备或关闭占用接收器的网页驱动"
        }
    }

    // MARK: storage
    private func logicalID(_ physical: String, _ slot: Int) -> String { "\(Preferences.identityPrefix)\(physical).\(slot)" }

    private var isStopping: Bool { lock.withLock { stopping } }

    private func remember(identity: String, physical: String, name: String, category: String) {
        guard category != "Unknown" else { return }
        lock.lock(); known[identity] = (physical, name, category); lock.unlock()
    }

    private func store(_ reading: BatteryReading, physical: String, slot: Int, name: String, category: String) {
        guard category != "Unknown" else { return }
        let identity = logicalID(physical, slot)
        // A newer protocol table can classify a device the cache stored as "Accessory"; let the
        // better category win instead of keeping the old one for the life of the install.
        let effective = lock.withLock { () -> String in
            guard let previous = known[identity]?.category else { return category }
            if previous == category || previous == "Accessory" { return category }
            return category == "Accessory" ? previous : category
        }
        remember(identity: identity, physical: physical, name: name, category: effective)
        lock.lock(); samples[identity] = DeviceSample(reading: reading, at: clock.date()); lock.unlock()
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
            preferences.setMapped(identity, false)
        }
    }

    private func reconcile(present: Set<String>, interval: TimeInterval) {
        let now = clock.date().timeIntervalSince1970
        lock.lock()
        let knownCopy = known
        let sampleCopy = samples
        lock.unlock()
        for (identity, info) in knownCopy {
            let sample = sampleCopy[identity]
            let fresh = sample.map { ReportPolicy.isFresh(sample: $0.updated.timeIntervalSince1970, now: now, interval: interval) } ?? false
            guard preferences.mapped(identity), present.contains(info.physical), fresh, let sample else {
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
        let now = clock.date().timeIntervalSince1970
        var result: [WirelessRow] = []
        lock.lock()
        let knownCopy = known
        let sampleCopy = samples
        let errorCopy = errors
        let publishedCopy = published
        let unsupportedCopy = unsupported
        lock.unlock()

        for identity in knownCopy.keys.sorted() {
            guard let info = knownCopy[identity] else { continue }
            let sample = sampleCopy[identity]
            let connected = present.contains(info.physical)
            let fresh = sample.map { ReportPolicy.isFresh(sample: $0.updated.timeIntervalSince1970, now: now, interval: interval) } ?? false
            let isPublished = publishedCopy[identity] != nil
            let mapped = preferences.mapped(identity)
            let unrecognized = unsupportedCopy.contains(info.physical)
            var status: String
            if !connected {
                status = "接收器未连接"
            } else if unrecognized {
                status = "未识别该接收器的电量协议，可导出诊断反馈"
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
                                      mapped: mapped, published: isPublished, selectable: !unrecognized, fresh: fresh))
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
        if var legacy = preferences.defaults.object(forKey: Preferences.knownKey) as? [String: [String: String]] {
            let logitechPhysicals = Set(legacy.values.compactMap { info -> String? in
                guard let physical = info["physical"], physical.hasPrefix("046d:") else { return nil }
                return physical
            })
            for physical in logitechPhysicals {
                let placeholder = "\(Preferences.identityPrefix)\(physical).0"
                let hasRealSlot = legacy.keys.contains { $0.hasPrefix("\(Preferences.identityPrefix)\(physical).") && !$0.hasSuffix(".0") }
                if hasRealSlot { legacy.removeValue(forKey: placeholder) }
            }
            preferences.defaults.set(legacy, forKey: Preferences.knownKey)
        }
        if let stored = preferences.defaults.object(forKey: Preferences.knownKey) as? [String: [String: String]] {
            for (identity, info) in stored {
                guard let physical = info["physical"], let name = info["name"], let category = info["category"] else { continue }
                known[identity] = (physical, name, category)
            }
        }
        if let stored = preferences.defaults.object(forKey: Preferences.samplesKey) as? [String: [String: Any]] {
            for (identity, raw) in stored {
                // Earlier builds stored {reading: {...}, updated: n}; accept both shapes so a
                // cached percentage survives the rewrite.
                let reading = raw["reading"] as? [String: Any] ?? raw
                let percent = (reading["percent"] as? NSNumber)?.intValue
                let stamp = (raw["updated"] as? NSNumber)?.doubleValue ?? 0
                guard stamp > 0 else { continue }
                samples[identity] = DeviceSample(
                    reading: BatteryReading(percent: percent,
                                            charging: (reading["charging"] as? NSNumber)?.boolValue,
                                            full: (reading["full"] as? NSNumber)?.boolValue,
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
            var entry: [String: Any] = ["percent": sample.percent as Any, "approximate": sample.approximate,
                                        "updated": sample.updated.timeIntervalSince1970]
            if let charging = sample.charging { entry["charging"] = charging }
            if let full = sample.full { entry["full"] = full }
            samplesOut[identity] = entry
        }
        lock.unlock()
        preferences.defaults.set(knownOut, forKey: Preferences.knownKey)
        preferences.defaults.set(samplesOut, forKey: Preferences.samplesKey)
    }

    private func writeDiagnostics() {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/BatteryHarbor", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let report: [String: Any] = [
            "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0",
            "time": clock.date().timeIntervalSince1970,
            "hidAccess": Int(hidAccess.rawValue),
            "devices": snapshot.map { row -> [String: Any] in
                var entry: [String: Any] = ["identity": row.id, "physical": row.physical, "name": row.name,
                                            "category": row.category, "status": row.status,
                                            "connected": row.connected, "fresh": row.fresh, "mapped": row.mapped]
                if let sample = row.sample {
                    entry["percent"] = sample.percent as Any
                    entry["charge"] = sample.charge.label as Any
                    if let charging = sample.charging { entry["charging"] = charging }
                    if let full = sample.full { entry["full"] = full }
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
