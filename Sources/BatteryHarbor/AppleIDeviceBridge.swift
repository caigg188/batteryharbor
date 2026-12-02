import Foundation
import BatteryHarborCore

/// Reads iPhone / iPad battery over USB or the paired Wi-Fi link, and Apple Watch battery
/// through the paired iPhone, using libimobiledevice. Nothing here listens on the network:
/// `idevice_id` and `ideviceinfo` talk to the local usbmuxd service, and the Watch is read
/// through the iPhone's companion-proxy service. A device that has not trusted this Mac
/// cannot be opened, so the bridge never invents an ownership decision of its own.
///
/// The binaries are optional. When they are absent the bridge reports `.unavailable` and
/// the app keeps working with the Bluetooth and system_profiler paths only.
final class AppleIDeviceBridge: @unchecked Sendable {
    enum Status: Equatable, Sendable {
        case disabled
        case unavailable
        case idle(Int)
        case reading
        case failed(String)

        var text: String {
            switch self {
            case .disabled: return "已关闭"
            case .unavailable: return "未找到 USB / Wi-Fi 读取组件"
            case .idle(0): return "组件就绪 · 未发现设备"
            case .idle(let count): return "组件就绪 · \(count) 台设备"
            case .reading: return "正在读取…"
            case .failed(let message): return message
            }
        }
    }

    struct CommandResult: Equatable, Sendable {
        let output: String
        let timedOut: Bool
        let status: Int32

        init(output: String, timedOut: Bool = false, status: Int32 = 0) {
            self.output = output
            self.timedOut = timedOut
            self.status = status
        }
    }

    typealias Runner = @Sendable (URL, [String], TimeInterval) -> CommandResult

    /// Temporary diagnostic switch: `BB_DEBUG_IDEVICE=1` writes the bridge's decisions to
    /// stderr. The app normally has no logging, and a missing toolchain is otherwise
    /// invisible unless the Settings row is open.
    static func debugLog(_ message: String) {
        guard ProcessInfo.processInfo.environment["BB_DEBUG_IDEVICE"] == "1" else { return }
        FileHandle.standardError.write(Data("[idevice] \(message)\n".utf8))
    }

    static let pollInterval: TimeInterval = 120
    static let watchPollInterval: TimeInterval = 5 * 60
    /// How long a recent Watch reading may survive an empty companion-proxy result.
    /// Empty results are common right after the phone moves between USB and Wi-Fi or
    /// while the Watch is waking; only a reading older than this is really offline.
    static let watchGrace: TimeInterval = ApplePersonalDevice.watchFreshness
    static let retention: TimeInterval = 24 * 60 * 60
    private static let infoTimeout: TimeInterval = 8
    private static let listTimeout: TimeInterval = 6
    private static let watchTimeout: TimeInterval = 12

    private let lock = NSLock()
    private var readings: [String: ApplePersonalReading] = [:]
    private var running = false
    private var timer: Timer?
    private var retryTimer: Timer?
    private var polling = false
    private var pollingForceWatch = false
    private var pendingForceWatch = false
    private var toolchain: IDeviceToolchain?
    private var lastWatchPoll: [String: Date] = [:]
    private var wirelessEnabled = Set<String>()
    private let runner: Runner

    var onReadingsChanged: (@MainActor @Sendable ([String: ApplePersonalReading]) -> Void)?
    var onStatusChanged: (@MainActor @Sendable (Status) -> Void)?

    init(runner: @escaping Runner = AppleIDeviceBridge.liveRunner) {
        self.runner = runner
    }

    func start(forceWatch: Bool = false) {
        guard !running else { return }
        running = true
        retryTimer?.invalidate()
        retryTimer = nil
        Self.debugLog("start bundle=\(Bundle.main.resourceURL?.path ?? "nil")")
        guard let located = IDeviceToolchain.locate() else {
            toolchain = nil
            Self.debugLog("toolchain missing")
            postStatus(.unavailable)
            // The tools are optional. Retry quietly: a user may install the Homebrew
            // package while the app is running, and a bundled copy can appear after an
            // in-place update. `stop()` cancels this.
            scheduleRetry()
            return
        }
        Self.debugLog("toolchain=\(located.root.path) [\(located.layout.rawValue)]")
        toolchain = located
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            self?.poll()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        poll(forceWatch: forceWatch)
    }

    func stop() {
        Self.debugLog("stop running=\(running)")
        running = false
        timer?.invalidate()
        timer = nil
        retryTimer?.invalidate()
        retryTimer = nil
        toolchain = nil
        lastWatchPoll.removeAll()
        wirelessEnabled.removeAll()
        polling = false
        pollingForceWatch = false
        pendingForceWatch = false
        lock.lock()
        readings.removeAll()
        lock.unlock()
        postStatus(.disabled)
    }

    private func scheduleRetry() {
        retryTimer?.invalidate()
        let timer = Timer(timeInterval: 60, repeats: false) { [weak self] _ in
            guard let self, self.running, self.toolchain == nil else { return }
            self.retryTimer = nil
            self.running = false
            self.start()
        }
        RunLoop.main.add(timer, forMode: .common)
        retryTimer = timer
    }

    func snapshot() -> [String: ApplePersonalReading] {
        lock.lock(); defer { lock.unlock() }
        return readings
    }

    /// Requests an immediate poll without waiting for the two-minute timer, and forces the
    /// slower five-minute Watch poll so a manual refresh really re-reads the Watch. Safe to
    /// call while a poll is in flight: a timer poll is upgraded to one forced follow-up,
    /// while a forced poll already in flight is left to finish on its own.
    func refreshNow() {
        guard running else { start(forceWatch: true); return }
        if polling {
            // A forced poll already in flight is reading the Watch; queueing another would
            // only make a click burst spawn back-to-back companion-proxy reads. A timer
            // poll, on the other hand, may have skipped the Watch, so upgrade it once.
            if !pollingForceWatch { pendingForceWatch = true }
            return
        }
        poll(forceWatch: true)
    }

    /// One round of discovery and reads. Exposed for `--idevice` and for tests with an
    /// injected runner.
    static func collect(toolchain: IDeviceToolchain,
                        runner: Runner,
                        previous: [String: ApplePersonalReading] = [:],
                        lastWatchPoll: [String: Date] = [:],
                        wirelessEnabled: Set<String> = [],
                        forceWatch: Bool = false,
                        now: Date = Date()) -> (readings: [String: ApplePersonalReading],
                                                watchPoll: [String: Date],
                                                wirelessEnabled: Set<String>) {
        let usb = identifiers(runner(toolchain.ideviceID, ["-l"], listTimeout).output)
        let network = identifiers(runner(toolchain.ideviceID, ["-n"], listTimeout).output)

        var order: [(String, ApplePersonalSource)] = []
        var seen = Set<String>()
        for id in usb where seen.insert(id).inserted {
            order.append((id, .usb))
        }
        for id in network where seen.insert(id).inserted {
            order.append((id, .network))
        }

        var output: [String: ApplePersonalReading] = [:]
        var watchPoll = lastWatchPoll
        var enabledWireless = wirelessEnabled
        /// Phones whose Watch was actually queried this round. Only these may turn a
        /// previous Watch reading into an offline row.
        var polledPhones = Set<String>()
        /// Current phone name → UDID, used to carry a Watch reading between its slower
        /// five-minute polls without pretending the link dropped.
        var phoneUDIDsByName: [String: String] = [:]

        for (udid, source) in order {
            let baseArguments = source == .network ? ["-n", "-u", udid] : ["-u", udid]
            if source == .usb, let wireless = toolchain.wirelessConnection,
               !enabledWireless.contains(udid) {
                // Ask the phone to keep the Wi-Fi link available for the next time it is
                // away from the cable. This is a persistent device setting, so one
                // successful call per session is enough. Failure is normal on iOS
                // versions that ignore it; retry on the next poll.
                let result = runner(wireless, ["-u", udid, "true"], 4)
                if !result.timedOut, result.status == 0 { enabledWireless.insert(udid) }
            }
            let infoText = runner(toolchain.ideviceInfo, baseArguments, infoTimeout).output
            guard let info = IDeviceOutput.deviceInfo(infoText),
                  let kind = info.kind, kind == .phone || kind == .tablet else { continue }
            let batteryText = runner(toolchain.ideviceInfo,
                                     baseArguments + ["-q", "com.apple.mobile.battery"],
                                     infoTimeout).output
            guard let battery = IDeviceOutput.battery(batteryText) else { continue }

            let reading = ApplePersonalReading(
                displayName: info.name, kind: kind, percent: battery.percent,
                charging: battery.charging, connected: true, lastSeen: now,
                source: source, model: info.productType, udid: udid)
            output[reading.key] = reading
            phoneUDIDsByName[AppleDeviceClassifier.normalizedName(info.name)] = udid

            guard kind == .phone, let companion = toolchain.companionTest else { continue }
            let last = watchPoll[udid]
            if !forceWatch, let last, now.timeIntervalSince(last) < watchPollInterval {
                Self.debugLog("watch poll skipped udid=\(udid) elapsed=\(Int(now.timeIntervalSince(last)))s")
                continue
            }
            let result = runner(companion, [udid], watchTimeout)
            let recentWatches = previous.values.filter { previousWatch in
                previousWatch.kind == .watch
                    && previousWatch.parentName.map {
                        phoneUDIDsByName[AppleDeviceClassifier.normalizedName($0)] == udid
                    } == true
                    && now.timeIntervalSince(previousWatch.lastSeen) <= watchGrace
            }
            // A timeout or a failed companion-proxy start is not evidence that the Watch
            // is gone. Keep the previous reading. While it is still recent, retry on the
            // next two-minute phone poll so one failed companion-proxy round does not leave
            // the Watch stale for five minutes; once it is stale, fall back to the slower
            // five-minute cadence instead of spawning a failing process every two minutes.
            guard !result.timedOut, result.status == 0 else {
                Self.debugLog("watch poll failed udid=\(udid) timedOut=\(result.timedOut) status=\(result.status) recent=\(recentWatches.count)")
                watchPoll[udid] = recentWatches.isEmpty
                    ? now
                    : now.addingTimeInterval(-(watchPollInterval - pollInterval))
                continue
            }
            let watches = IDeviceOutput.companionWatches(result.output)
            if watches.isEmpty {
                Self.debugLog("watch poll empty udid=\(udid) recent=\(recentWatches.count)")
            }
            if watches.isEmpty, !recentWatches.isEmpty {
                // The companion proxy answered but listed no Watch. In practice this happens
                // for a cycle or two right after the phone switches between USB and Wi-Fi,
                // or while the Watch is waking up. Keep the recent reading alive and retry
                // on the next two-minute phone poll instead of pinning it offline for the
                // full five-minute Watch cadence.
                Self.debugLog("watch poll empty for \(udid); carrying \(recentWatches.count) recent reading(s)")
                for previousWatch in recentWatches {
                    output[previousWatch.key] = previousWatch
                }
                // Mark the phone as polled so any *stale* Watch reading for it is still
                // downgraded to an offline row by the loop below.
                polledPhones.insert(udid)
                watchPoll[udid] = now.addingTimeInterval(-(watchPollInterval - pollInterval))
                continue
            }
            polledPhones.insert(udid)
            watchPoll[udid] = now
            for watch in watches {
                // `comptest` does not print the Watch's user-assigned name. The scanner
                // resolves the product type against `system_profiler`; if that fails, the
                // row is still readable as "Apple Watch".
                let watchReading = ApplePersonalReading(
                    displayName: watch.productType, kind: .watch, percent: watch.percent,
                    charging: watch.charging, connected: true, lastSeen: now,
                    source: source, model: watch.productType, parentName: info.name,
                    udid: watch.identifier)
                output[watchReading.key] = watchReading
            }
        }

        // Keep a recently seen device as an offline row instead of dropping it the moment
        // the cable is unplugged or the phone leaves Wi-Fi.
        for (key, previousReading) in previous where output[key] == nil {
            let age = now.timeIntervalSince(previousReading.lastSeen)
            guard age >= 0, age <= retention else { continue }
            if previousReading.kind == .watch,
               let parent = previousReading.parentName,
               let parentUDID = phoneUDIDsByName[AppleDeviceClassifier.normalizedName(parent)],
               !polledPhones.contains(parentUDID) {
                // Watches are polled every five minutes, phones every two. Between those
                // polls the previous Watch reading is still current; carrying it forward
                // avoids a false "上次读数" flicker on every other cycle.
                output[key] = previousReading
                continue
            }
            var offline = previousReading
            offline.connected = false
            output[key] = offline
        }

        return (output, watchPoll, enabledWireless)
    }

    static func identifiers(_ text: String) -> [String] {
        var result: [String] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.contains(" ") else { continue }
            let lower = line.lowercased()
            guard !lower.hasPrefix("error"), !lower.contains("no device") else { continue }
            guard line.count >= 8,
                  line.allSatisfy({ $0.isHexDigit || $0 == "-" }) else { continue }
            result.append(line)
        }
        return result
    }

    static let liveRunner: Runner = { executable, arguments, timeout in
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return CommandResult(output: "", status: -1)
        }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        var timedOut = false
        if process.isRunning {
            timedOut = true
            process.terminate()
            let killDeadline = Date().addingTimeInterval(1)
            while process.isRunning, Date() < killDeadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return CommandResult(output: String(decoding: data, as: UTF8.self),
                             timedOut: timedOut,
                             status: process.isRunning ? -1 : process.terminationStatus)
    }

    private func poll(forceWatch: Bool = false) {
        Self.debugLog("poll running=\(running) polling=\(polling) forceWatch=\(forceWatch) toolchain=\(toolchain?.root.path ?? "nil")")
        guard running, !polling, let toolchain else { return }
        polling = true
        pollingForceWatch = forceWatch
        postStatus(.reading)
        let previous = snapshot()
        let watchPoll = lastWatchPoll
        let wirelessEnabled = self.wirelessEnabled
        let runner = self.runner
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Self.collect(toolchain: toolchain, runner: runner,
                                      previous: previous, lastWatchPoll: watchPoll,
                                      wirelessEnabled: wirelessEnabled,
                                      forceWatch: forceWatch)
            Self.debugLog("collect readings=\(result.readings.count) watchPoll=\(result.watchPoll.count) forceWatch=\(forceWatch)")
            for (key, reading) in result.readings.sorted(by: { $0.key < $1.key }) {
                let age = Int(Date().timeIntervalSince(reading.lastSeen))
                Self.debugLog("reading key=\(key) kind=\(reading.kind.rawValue) connected=\(reading.connected) percent=\(reading.percent) source=\(reading.source.rawValue) age=\(age)s")
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.polling = false
                self.pollingForceWatch = false
                let pending = self.pendingForceWatch
                self.pendingForceWatch = false
                guard self.running, self.toolchain == toolchain else {
                    if pending, self.running { self.poll(forceWatch: true) }
                    return
                }
                self.lastWatchPoll = result.watchPoll
                self.wirelessEnabled = result.wirelessEnabled
                self.lock.lock()
                self.readings = result.readings
                let snapshot = self.readings
                self.lock.unlock()
                MainActor.assumeIsolated {
                    self.onReadingsChanged?(snapshot)
                }
                self.postStatus(.idle(snapshot.count))
                if pending { self.poll(forceWatch: true) }
            }
        }
    }

    private func postStatus(_ status: Status) {
        let callback = onStatusChanged
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                callback?(status)
            }
        }
    }
}
