import Foundation
import AppKit
import CoreGraphics
import CoreAudio
import IOKit
import IOKit.graphics
import ApplicationServices

public struct DisplayRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var category: String { "Display" }
    public var connected: Bool
    public var mappingEnabled: Bool
    public var scanning: Bool
    public var brightness: DDC.Reply?
    public var volume: DDC.Reply?
    public var brightnessError: String?
    public var volumeError: String?
    public var status: String
    public var updated: Date?
}

/// DDC/CI control for external displays, plus media-key forwarding to a mapped display.
public final class DisplayController: @unchecked Sendable {
    private typealias AVCreate = @convention(c) (CFAllocator?, io_service_t) -> CFTypeRef?
    private typealias AVI2C = @convention(c) (CFTypeRef?, UInt32, UInt32, UnsafeMutableRawPointer?, UInt32) -> IOReturn

    private let avCreate: AVCreate?
    private let avRead: AVI2C?
    private let avWrite: AVI2C?
    private let displayInfo: (@convention(c) (CGDirectDisplayID) -> CFDictionary?)?
    private let nativeBrightness: (@convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32)?

    private let queue = DispatchQueue(label: "app.batteryharbor.ddc")
    private let lock = NSLock()
    private var rows: [DisplayRow] = []
    private var channels: [String: DDCChannel] = [:]
    private var pending: [String: Double] = [:]
    private var controlErrors: [String: [String: String]] = [:]
    private var discoveryTimer: Timer?
    private var systemTimer: Timer?
    private var generation = 0
    private var eventTap: CFMachPort?
    private var eventSource: CFRunLoopSource?
    private var consumedKeys: Set<Int> = []
    private var nativeSource: CGDirectDisplayID = 0
    private var nativeLevel: Float = -1
    private var running = false
    private var lastTapAttempt: CFTimeInterval = 0

    public var snapshot: [DisplayRow] { lock.lock(); defer { lock.unlock() }; return rows }
    public var mappingChoices: [String: Bool] {
        get { UserDefaults.standard.dictionary(forKey: "MappedDisplays") as? [String: Bool] ?? [:] }
    }

    public init() {
        // IOAVService is an undocumented IOKit SPI. RTLD_DEFAULT does not expose it to a
        // Swift binary, so load IOKit's Mach-O image explicitly before resolving.
        let iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
        avCreate = dlsym(iokit, "IOAVServiceCreateWithService").map { unsafeBitCast($0, to: AVCreate.self) }
        avRead = dlsym(iokit, "IOAVServiceReadI2C").map { unsafeBitCast($0, to: AVI2C.self) }
        avWrite = dlsym(iokit, "IOAVServiceWriteI2C").map { unsafeBitCast($0, to: AVI2C.self) }
        let core = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY | RTLD_LOCAL)
        displayInfo = dlsym(core, "CoreDisplay_DisplayCreateInfoDictionary").map {
            unsafeBitCast($0, to: (@convention(c) (CGDirectDisplayID) -> CFDictionary?).self)
        }
        let services = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY | RTLD_LOCAL)
        nativeBrightness = dlsym(services, "DisplayServicesGetBrightness").map {
            unsafeBitCast($0, to: (@convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32).self)
        }
        rows = cachedRows()
    }

    // MARK: lifecycle
    public func start() {
        guard !running else { return }
        running = true
        CGDisplayRegisterReconfigurationCallback({ _, _, context in
            guard let context else { return }
            let controller = Unmanaged<DisplayController>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { controller.rescan() }
        }, Unmanaged.passUnretained(self).toOpaque())
        NotificationCenter.default.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.rescan()
        }
        discoveryTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.rescan() }
        RunLoop.main.add(discoveryTimer!, forMode: .common)
        systemTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.refreshSystemControls() }
        RunLoop.main.add(systemTimer!, forMode: .common)
        rescan()
    }

    public func stop() {
        running = false
        discoveryTimer?.invalidate(); systemTimer?.invalidate()
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
            if let eventSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), eventSource, .commonModes) }
            CFMachPortInvalidate(eventTap)
        }
        eventTap = nil; eventSource = nil
    }

    public var mediaKeysAuthorized: Bool {
        AXIsProcessTrusted() || eventTap.map { CGEvent.tapIsEnabled(tap: $0) } == true
    }

    public func refreshMediaKeyAuthorization() { refreshSystemControls() }

    public func authorizeMediaKeys() {
        let promptKey = "AXTrustedCheckOptionPrompt" as CFString
        let options = [promptKey: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        _ = IOHIDRequestAccess(kIOHIDRequestTypePostEvent)
        if !mediaKeysAuthorized {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
    }

    public func refreshControls() {
        queue.async { self.controlErrors.removeAll() }
        rescan()
    }

    // MARK: discovery
    public func rescan() {
        guard running else { return }
        lock.lock()
        generation += 1
        let currentGeneration = generation
        let previous = rows
        rows = previous.map { row in var copy = row; copy.scanning = true; return copy }
        lock.unlock()
        publish(rows)

        let screens = connectedScreens()
        let choices = mappingChoices
        queue.async {
            for row in self.snapshot where true {
                _ = row  // capabilities are rebuilt below; retained rows keep their identity
            }
            var ports = self.displayChannels()
            var used = Set<Int>()
            var result: [DisplayRow] = []
            var newChannels: [String: DDCChannel] = [:]

            for screen in screens {
                let identity = screen["identity"] as? String ?? ""
                var candidates: [DDCChannel] = []
                for (index, port) in ports.enumerated() where !used.contains(index) {
                    if DDC.identitiesMatch(screen, port.identity) { candidates.append(port) }
                }
                var channel: DDCChannel?
                if candidates.count == 1 {
                    let matches = screens.filter { DDC.identitiesMatch($0, candidates[0].identity) }.count
                    if matches == 1 { channel = candidates[0] }
                } else if screens.count == 1, ports.count == 1, candidates.isEmpty {
                    let port = ports[0].identity
                    let anonymous = (port["name"] as? String ?? "").isEmpty
                        && (port["vendor"] as? NSNumber) == nil && (port["product"] as? NSNumber) == nil
                        && (port["serial"] as? NSNumber)?.intValue ?? 0 == 0
                        && (port["textSerial"] as? String ?? "").isEmpty
                    let screenLocation = screen["location"] as? String ?? ""
                    let portLocation = port["location"] as? String ?? ""
                    let conflict = !screenLocation.isEmpty && !portLocation.isEmpty && screenLocation != portLocation
                    if anonymous, !conflict { channel = ports[0] }
                }

                var row = DisplayRow(id: identity, name: screen["name"] as? String ?? "外接显示器",
                                     connected: true, mappingEnabled: choices[identity] ?? false, scanning: false,
                                     brightness: nil, volume: nil, brightnessError: nil, volumeError: nil,
                                     status: "", updated: nil)
                if let channel, let index = ports.firstIndex(where: { $0 === channel }) {
                    used.insert(index)
                    newChannels[identity] = channel
                    if let name = channel.identity["name"] as? String, !name.isEmpty { row.name = name }
                    row.brightness = channel.read(0x10)
                    row.volume = channel.read(0x62)
                    if let errors = self.controlErrors[identity] {
                        row.brightnessError = errors["brightness"]
                        row.volumeError = errors["volume"]
                    }
                    if row.brightness == nil { row.brightnessError = "亮度不可用 · 未取得有效 DDC 读数" }
                    if row.volume == nil { row.volumeError = "音量不可用 · 未取得有效 DDC 读数" }
                    if row.brightness != nil || row.volume != nil { row.updated = Date() }
                    row.status = (row.brightness != nil || row.volume != nil) ? "DDC 已读取"
                        : "DDC 无响应 · 请开启显示器 DDC/CI，检查线缆或转接器"
                    if let errors = self.controlErrors[identity], let first = errors.values.first { row.status = first }
                } else {
                    row.status = "未找到可唯一匹配的 DDC 通道 · 可尝试直连后刷新"
                }
                result.append(row)
            }
            ports.removeAll()
            self.lock.lock()
            if currentGeneration == self.generation {
                self.channels = newChannels
                self.rows = result
            }
            self.lock.unlock()
            if currentGeneration == self.generation { self.publish(result) }
        }
    }

    private func publish(_ rows: [DisplayRow]) { self.publishRows(rows) }

    /// Rows are cached so the window can show them before the first scan finishes.
    private func publishRows(_ rows: [DisplayRow]) {
        lock.lock(); self.rows = rows; lock.unlock()
        saveCache(rows)
        NotificationCenter.default.post(name: .batteryHarborDisplaysChanged, object: nil)
    }

    private func saveCache(_ rows: [DisplayRow]) {
        let encoded: [[String: Any]] = rows.map { row in
            var entry: [String: Any] = ["id": row.id, "name": row.name, "connected": row.connected,
                                        "mapping": row.mappingEnabled, "status": row.status]
            if let brightness = row.brightness { entry["brightness"] = brightness.current; entry["brightnessMax"] = brightness.maximum }
            if let volume = row.volume { entry["volume"] = volume.current; entry["volumeMax"] = volume.maximum }
            if let updated = row.updated { entry["updated"] = updated.timeIntervalSince1970 }
            return entry
        }
        UserDefaults.standard.set(encoded, forKey: "DisplayRowCache")
    }

    private func cachedRows() -> [DisplayRow] {
        guard let stored = UserDefaults.standard.array(forKey: "DisplayRowCache") as? [[String: Any]] else { return [] }
        return stored.compactMap { entry in
            guard let id = entry["id"] as? String else { return nil }
            func reply(_ prefix: String) -> DDC.Reply? {
                guard let current = (entry[prefix] as? NSNumber)?.intValue,
                      let max = (entry[prefix + "Max"] as? NSNumber)?.intValue, max > 0 else { return nil }
                return DDC.Reply(current: current, maximum: max)
            }
            return DisplayRow(id: id, name: entry["name"] as? String ?? "外接显示器",
                              connected: (entry["connected"] as? NSNumber)?.boolValue ?? false,
                              mappingEnabled: (entry["mapping"] as? NSNumber)?.boolValue ?? false,
                              scanning: false, brightness: reply("brightness"), volume: reply("volume"),
                              brightnessError: nil, volumeError: nil,
                              status: entry["status"] as? String ?? "",
                              updated: (entry["updated"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) })
        }
    }

    public func setMapping(_ enabled: Bool, identity: String) {
        guard !identity.isEmpty else { return }
        var choices = mappingChoices
        choices[identity] = enabled
        UserDefaults.standard.set(choices, forKey: "MappedDisplays")
        lock.lock()
        rows = rows.map { row in var copy = row; if copy.id == identity { copy.mappingEnabled = enabled }; return copy }
        lock.unlock()
    }

    public func mappingEnabled(identity: String) -> Bool { mappingChoices[identity] ?? false }

    /// Prints what discovery found, for diagnosing DDC matching.
    public func debugDescription() -> String {
        var lines: [String] = []
        lines.append("screens:")
        for screen in connectedScreens() {
            lines.append("  " + String(describing: screen))
        }
        lines.append("symbols: create=\(avCreate != nil) read=\(avRead != nil) write=\(avWrite != nil)")
        lines.append("ports: \(displayChannels().count)")
        // Registry walk detail so a missing port can be explained rather than guessed.
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        var iterator = io_iterator_t()
        if IORegistryEntryCreateIterator(root, "IOService", IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS {
            var index = 0
            while case let entry = IOIteratorNext(iterator), entry != 0 {
                defer { IOObjectRelease(entry) }
                index += 1
                var name = [CChar](repeating: 0, count: 128)
                IORegistryEntryGetName(entry, &name)
                let nodeName = String(cString: name)
                let conforms = IOObjectConformsTo(entry, "DCPAVServiceProxy") != 0
                if conforms || nodeName.contains("AppleCLCD") || nodeName.contains("MobileFramebuffer") || nodeName.contains("DCP") {
                    let location = (registryProperty(entry, "Location") as? String) ?? "-"
                    lines.append("  node[\(index)] \(nodeName) DCPAV=\(conforms) location=\(location)")
                }
            }
            IOObjectRelease(iterator)
        }
        IOObjectRelease(root)
        for port in displayChannels() {
            lines.append("  " + String(describing: port.identity))
        }
        return lines.joined(separator: "\n")
    }

    // MARK: writes
    public func setPercent(_ percent: Double, code: UInt8, identity: String) {
        guard percent.isFinite, code == 0x10 || code == 0x62, !identity.isEmpty else { return }
        let clamped = min(100, max(0, percent))
        lock.lock()
        let currentGeneration = generation
        lock.unlock()
        queue.async {
            let key = "\(identity)/\(code)"
            if self.pending[key] != nil { self.pending[key] = clamped; return }
            self.pending[key] = clamped
            self.queue.asyncAfter(deadline: .now() + 0.08) {
                let value = self.pending.removeValue(forKey: key)
                guard let value, currentGeneration == self.generation else { return }
                self.apply(value, code: code, identity: identity)
            }
        }
    }

    private func apply(_ percent: Double, code: UInt8, identity: String) {
        guard let channel = channels[identity] else { return }
        let feature = code == 0x10 ? "brightness" : "volume"
        let before = code == 0x10 ? rows.first(where: { $0.id == identity })?.brightness : rows.first(where: { $0.id == identity })?.volume
        guard let before, before.maximum > 0 else { return }
        let target = UInt16((percent * Double(before.maximum) / 100).rounded())
        let sent = channel.write(code, value: target)
        var after = sent ? channel.read(code) : nil
        var verified = after.map { abs($0.current - Int(target)) <= 1 } ?? false
        if sent, after != nil, !verified {
            usleep(100_000)
            after = channel.read(code)
            verified = after.map { abs($0.current - Int(target)) <= 1 } ?? false
        }
        lock.lock()
        var updated = rows
        if verified, let after {
            if let index = updated.firstIndex(where: { $0.id == identity }) {
                if code == 0x10 { updated[index].brightness = after } else { updated[index].volume = after }
                updated[index].status = "DDC 调节已确认"
                updated[index].updated = Date()
            }
            controlErrors[identity]?[feature] = nil
        } else {
            let reason = after == nil ? "DDC 写入或回读失败 · 请刷新后重试" : "显示器未应用目标值 · 请检查 HDR / 显示模式，刷新后重试"
            if let index = updated.firstIndex(where: { $0.id == identity }) {
                if code == 0x10 { updated[index].brightness = nil; updated[index].brightnessError = reason }
                else { updated[index].volume = nil; updated[index].volumeError = reason }
                updated[index].status = reason
            }
            var errors = controlErrors[identity] ?? [:]
            errors[feature] = reason
            controlErrors[identity] = errors
        }
        self.rows = updated
        lock.unlock()
        publishRows(updated)
    }

    // MARK: media keys
    private func refreshSystemControls() {
        guard running else { return }
        let now = CFAbsoluteTimeGetCurrent()
        if eventTap == nil, now - lastTapAttempt >= 2 {
            lastTapAttempt = now
            let systemDefined = CGEventType(rawValue: 14)!  // NX_SYSDEFINED
            let mask = CGEventMask(1 << systemDefined.rawValue)
            let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: { proxy, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let controller = Unmanaged<DisplayController>.fromOpaque(context).takeUnretainedValue()
                return controller.handle(type: type, event: event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
            if let tap {
                eventTap = tap
                eventSource = CFMachPortCreateRunLoopSource(nil, tap, 0)
                if let eventSource {
                    CFRunLoopAddSource(CFRunLoopGetMain(), eventSource, .commonModes)
                    CGEvent.tapEnable(tap: tap, enable: true)
                } else { eventTap = nil }
            }
        }
        // Follow changes made with an existing native built-in slider.
        var source: CGDirectDisplayID = 0
        var level: Float = -1
        if let nativeBrightness {
            for screen in NSScreen.screens {
                guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
                let display = CGDirectDisplayID(number.uint32Value)
                guard CGDisplayIsBuiltin(display) != 0 else { continue }
                var value: Float = 0
                if nativeBrightness(display, &value) == 0, value.isFinite, value >= 0, value <= 1 {
                    source = display; level = value; break
                }
            }
        }
        if source != 0, source == nativeSource, nativeLevel >= 0, abs(level - nativeLevel) > 0.002 {
            for row in snapshot where row.mappingEnabled && row.brightness != nil {
                setPercent(Double(level) * 100, code: 0x10, identity: row.id)
            }
        }
        nativeSource = source
        nativeLevel = level
    }

    private var systemDefinedEvent: CGEventType { CGEventType(rawValue: 14)! }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let eventTap, mediaKeysAuthorized { CGEvent.tapEnable(tap: eventTap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == systemDefinedEvent else { return Unmanaged.passUnretained(event) }
        guard let nsEvent = NSEvent(cgEvent: event), nsEvent.subtype.rawValue == 8 else { return Unmanaged.passUnretained(event) }
        let data = nsEvent.data1
        let key = Int((data >> 16) & 0xffff)
        let state = Int((data >> 8) & 0xff)
        if state == 0x0b {
            if consumedKeys.contains(key) { consumedKeys.remove(key); return nil }
            return Unmanaged.passUnretained(event)
        }
        guard state == 0x0a, let target = target(forKey: key) else { return Unmanaged.passUnretained(event) }
        consumedKeys.insert(key)
        adjust(key: key, row: target)
        return nil
    }

    private func target(forKey key: Int) -> DisplayRow? {
        let mapped = snapshot.filter { $0.mappingEnabled }
        switch key {
        case 0, 1, 7:
            let audioName = defaultDisplayAudioName()
            let candidates = mapped.filter { $0.volume != nil && DDC.nameKey($0.name) == DDC.nameKey(audioName) }
            return candidates.count == 1 ? candidates[0] : (mapped.count == 1 && mapped[0].volume != nil ? mapped[0] : nil)
        case 2, 3:
            guard nativeSource == 0 else { return nil }
            let mouse = NSEvent.mouseLocation
            var selected = CGMainDisplayID()
            for screen in NSScreen.screens where screen.frame.contains(mouse) {
                if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                    selected = CGDirectDisplayID(number.uint32Value)
                }
                break
            }
            return mapped.first { $0.brightness != nil && displayID(for: $0.id) == selected } ?? mapped.first { $0.brightness != nil }
        default:
            return nil
        }
    }

    private func displayID(for identity: String) -> CGDirectDisplayID? {
        let screen = connectedScreens().first { $0["identity"] as? String == identity }
        guard let number = screen?["displayID"] as? NSNumber else { return nil }
        return CGDirectDisplayID(number.uint32Value)
    }

    private func adjust(key: Int, row: DisplayRow) {
        let code: UInt8 = (key == 2 || key == 3) ? 0x10 : 0x62
        let current = Double((code == 0x10 ? row.brightness : row.volume)?.percent ?? 0)
        var next = current
        switch key {
        case 7: next = current > 0 ? 0 : 50
        case 0, 2: next = min(100, current + 6.25)
        default: next = max(0, current - 6.25)
        }
        setPercent(next, code: code, identity: row.id)
    }

    private func defaultDisplayAudioName() -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return nil }
        address.mSelector = kAudioDevicePropertyTransportType
        var transport: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport) == noErr,
              transport == kAudioDeviceTransportTypeHDMI || transport == kAudioDeviceTransportTypeDisplayPort else { return nil }
        address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                             mScope: kAudioObjectPropertyScopeGlobal,
                                             mElement: kAudioObjectPropertyElementMain)
        var name: CFString?
        size = UInt32(MemoryLayout<CFString?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr, let name else { return nil }
        return name as String
    }

    // MARK: screens and ports
    private func connectedScreens() -> [[String: Any]] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return [] }
        var result: [[String: Any]] = []
        for display in displays.prefix(Int(count)) {
            if CGDisplayIsBuiltin(display) != 0 || CGDisplayVendorNumber(display) == 0x610 { continue }
            let info = displayInfo?(display) as? [String: Any] ?? [:]
            let key = CGDisplayCreateUUIDFromDisplayID(display).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String } ?? "session-\(display)"
            let names = info["DisplayProductName"] as? [String: String] ?? [:]
            let edid = DDC.edidIdentity(info["IODisplayEDID"] as? Data)
            result.append([
                "identity": "display:" + key,
                "displayID": display,
                "name": names["en_US"] ?? names.values.first ?? edid?.name ?? "外接显示器",
                "vendor": CGDisplayVendorNumber(display),
                "product": CGDisplayModelNumber(display),
                "serial": CGDisplaySerialNumber(display),
                "location": info["IODisplayLocation"] as? String ?? "",
                "textSerial": edid?.textSerial ?? "",
            ])
        }
        return result
    }

    private func displayChannels() -> [DDCChannel] {
        guard let avCreate, let avRead, let avWrite else { return [] }
        var channels: [DDCChannel] = []
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        var iterator = io_iterator_t()
        guard IORegistryEntryCreateIterator(root, "IOService", IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else {
            IOObjectRelease(root)
            return []
        }
        var metadata: [String: Any] = [:]
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            var name = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(entry, &name)
            let entryName = String(cString: name)
            if entryName.contains("AppleCLCD2") || entryName.contains("IOMobileFramebufferShim") {
                metadata = registryIdentity(entry)
            }
            if IOObjectConformsTo(entry, "DCPAVServiceProxy") != 0,
               registryProperty(entry, "Location") as? String == "External" {
                if let service = avCreate(kCFAllocatorDefault, entry) {
                    channels.append(DDCChannel(service: service, identity: metadata,
                                               read: avRead, write: avWrite))
                }
                metadata = [:]
            }
        }
        IOObjectRelease(iterator)
        IOObjectRelease(root)
        return channels
    }

    private func registryProperty(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private func registryIdentity(_ entry: io_registry_entry_t) -> [String: Any] {
        var identity: [String: Any] = [:]
        if let attributes = registryProperty(entry, "DisplayAttributes") as? [String: Any],
           let product = attributes["ProductAttributes"] as? [String: Any] {
            if let name = product["ProductName"] as? String { identity["name"] = name }
            if let serial = product["SerialNumber"] as? NSNumber { identity["serial"] = serial }
            if let text = product["AlphanumericSerialNumber"] as? String { identity["textSerial"] = text }
        }
        if let edid = DDC.edidIdentity(registryProperty(entry, "IODisplayEDID") as? Data) {
            if let name = edid.name { identity["name"] = name }
            if let serial = edid.serial { identity["serial"] = serial }
            if let text = edid.textSerial { identity["textSerial"] = text }
        }
        var path = [CChar](repeating: 0, count: 512)
        if IORegistryEntryGetPath(entry, "IOService", &path) == KERN_SUCCESS {
            identity["location"] = String(cString: path)
        }
        return identity
    }
}

/// One DDC/CI transport (IOAVService). Reads and writes are serialised by the controller queue.
final class DDCChannel {
    typealias ReadFn = @convention(c) (CFTypeRef?, UInt32, UInt32, UnsafeMutableRawPointer?, UInt32) -> IOReturn
    private let service: CFTypeRef
    let identity: [String: Any]
    private let readFn: ReadFn
    private let writeFn: ReadFn
    private var lastOperation: CFAbsoluteTime = 0

    init(service: CFTypeRef, identity: [String: Any], read: @escaping ReadFn, write: @escaping ReadFn) {
        self.service = service
        self.identity = identity
        self.readFn = read
        self.writeFn = write
    }

    private func gap() {
        let remaining = 0.05 - (CFAbsoluteTimeGetCurrent() - lastOperation)
        if remaining > 0 { usleep(useconds_t(remaining * 1_000_000)) }
    }

    private func exchange(_ packet: Data, reply: UnsafeMutableRawPointer?, length: Int) -> Bool {
        gap()
        var payload = [UInt8](packet.dropFirst())
        if reply != nil, !payload.isEmpty { payload[payload.count - 1] ^= 0x51 }
        let wrote = writeFn(service, 0x37, 0x51, &payload, UInt32(payload.count)) == KERN_SUCCESS
        var ok = wrote
        if wrote, let reply, length > 0 {
            usleep(50_000)
            ok = readFn(service, 0x37, 0, reply, UInt32(length)) == KERN_SUCCESS
        }
        lastOperation = CFAbsoluteTimeGetCurrent()
        return ok
    }

    func read(_ code: UInt8) -> DDC.Reply? {
        for _ in 0..<3 {
            var reply = [UInt8](repeating: 0, count: 11)
            let length = reply.count
            let ok = reply.withUnsafeMutableBytes { raw in
                exchange(DDC.request(code: code, value: nil), reply: raw.baseAddress, length: length)
            }
            if ok, let parsed = DDC.parseReply(Data(reply), code: code) { return parsed }
        }
        return nil
    }

    func write(_ code: UInt8, value: UInt16) -> Bool {
        exchange(DDC.request(code: code, value: value), reply: nil, length: 0)
    }
}

public extension Notification.Name {
    static let batteryHarborDisplaysChanged = Notification.Name("app.batteryharbor.displays")
}