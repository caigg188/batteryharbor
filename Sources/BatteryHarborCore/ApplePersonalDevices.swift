import Foundation

/// Where an iPhone / iPad / Watch reading came from. The first source is the public BLE
/// Battery Service that some iOS devices expose; the other two use libimobiledevice over
/// USB or the paired Wi-Fi link.
public enum ApplePersonalSource: String, Codable, Sendable, Equatable {
    case bluetooth
    case usb
    case network

    public var transportLabel: String {
        switch self {
        case .bluetooth: return "蓝牙"
        case .usb: return "USB"
        case .network: return "Wi-Fi"
        }
    }
}

/// A personal device this Mac already knows. `system_profiler` supplies these targets;
/// the BLE scanner only connects to a device whose advertised name matches one of them.
/// A neighbour's iPhone is not in this list, so it can never be adopted.
public struct ApplePersonalTarget: Equatable, Sendable {
    public let displayName: String
    public let kind: AppleDeviceKind
    public let model: String?
    public let connected: Bool

    public init(displayName: String, kind: AppleDeviceKind, model: String? = nil,
                connected: Bool = false) {
        self.displayName = displayName
        self.kind = kind
        self.model = model
        self.connected = connected
    }

    public var key: String { AppleDeviceClassifier.normalizedName(displayName) }
}

/// One battery reading for a personal Apple device.
public struct ApplePersonalReading: Equatable, Sendable {
    public var displayName: String
    public var kind: AppleDeviceKind
    public var percent: Int
    public var charging: Bool?
    public var connected: Bool
    public var lastSeen: Date
    public var source: ApplePersonalSource
    public var model: String?
    public var parentName: String?
    public var reportedTime: BatteryTimeStatus?
    public var udid: String?

    public init(displayName: String, kind: AppleDeviceKind, percent: Int,
                charging: Bool? = nil, connected: Bool, lastSeen: Date,
                source: ApplePersonalSource, model: String? = nil,
                parentName: String? = nil, udid: String? = nil, reportedTime: BatteryTimeStatus? = nil) {
        self.displayName = displayName
        self.kind = kind
        self.percent = percent
        self.charging = charging
        self.connected = connected
        self.lastSeen = lastSeen
        self.source = source
        self.model = model
        self.parentName = parentName
        self.reportedTime = reportedTime
        self.udid = udid
    }

    public var key: String { AppleDeviceClassifier.normalizedName(displayName) }

    /// Stable across transports and relaunches: the user-assigned name and the device
    /// class are the only identifiers that do not change when the link moves between BLE,
    /// USB and Wi-Fi.
    public var stableID: String { ApplePersonalDevice.identity(kind: kind, name: displayName) }
}

public enum ApplePersonalDevice {
    /// A Watch is read through its phone on a slower five-minute cadence than the phone's
    /// own two-minute poll. Keep a Watch reading current with one missed poll of margin;
    /// expiring it exactly at the poll boundary makes the percentage flicker out just
    /// before every refresh.
    public static let watchFreshness: TimeInterval = 10 * 60

    public static func identity(kind: AppleDeviceKind, name: String) -> String {
        let part: String
        switch kind {
        case .phone: part = "phone"
        case .tablet: part = "tablet"
        case .watch: part = "watch"
        default: part = kind.rawValue
        }
        return "apple:personal:\(part):" + AppleDeviceClassifier.normalizedName(name)
    }

    /// Watch battery is read through its paired iPhone. A Watch never exposes a usable
    /// Battery Service to macOS, so the BLE scanner must not even connect to it.
    public static func supportsBluetoothBattery(_ kind: AppleDeviceKind) -> Bool {
        kind == .phone || kind == .tablet
    }
}

/// Apple's iOS personal-hotspot advertisement (`0x10`) and the cellular-iPad variant
/// (`0x0C`). The payload does not contain a battery level; it is only a wake-up signal
/// that the device is nearby, after which the standard Battery Service can be read.
public enum ApplePersonalAdvertisement {
    public static func isPersonalHotspot(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(3))
        guard bytes.count == 3 else { return false }
        return bytes[0] == 0x4C && bytes[1] == 0x00 && (bytes[2] == 0x10 || bytes[2] == 0x0C)
    }

    /// CoreBluetooth sometimes reports only the local-name key and not `peripheral.name`
    /// for a device that has not been connected yet.
    public static func name(peripheralName: String?, localName: String?) -> String? {
        let candidates = [peripheralName, localName]
        for candidate in candidates {
            guard let candidate else { continue }
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }
}

// MARK: - libimobiledevice output

public struct IDeviceInfo: Equatable, Sendable {
    public let name: String
    public let productType: String
    public let deviceClass: String

    public init(name: String, productType: String, deviceClass: String) {
        self.name = name
        self.productType = productType
        self.deviceClass = deviceClass
    }

    public var kind: AppleDeviceKind? {
        if let kind = AppleDeviceClassifier.kind(forProductType: productType) {
            return kind
        }
        let lower = deviceClass.lowercased()
        if lower.contains("iphone") { return .phone }
        if lower.contains("ipad") { return .tablet }
        if lower.contains("watch") { return .watch }
        return nil
    }
}

public struct IDeviceBatteryInfo: Equatable, Sendable {
    public let percent: Int
    public let charging: Bool?

    public init(percent: Int, charging: Bool?) {
        self.percent = percent
        self.charging = charging
    }
}

public struct CompanionWatchInfo: Equatable, Sendable {
    public let identifier: String
    public let productType: String
    public let percent: Int
    public let charging: Bool?

    public init(identifier: String, productType: String, percent: Int, charging: Bool?) {
        self.identifier = identifier
        self.productType = productType
        self.percent = percent
        self.charging = charging
    }
}

/// Parses the text output of `ideviceinfo` and `comptest`. Kept pure so every field the
/// app depends on can be tested without an iPhone or a bundled binary.
public enum IDeviceOutput {
    /// `Key: value` lines. The first colon is the separator: a device name may itself
    /// contain `: ` and must not be truncated.
    public static func fields(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !value.isEmpty else { continue }
            result[key] = value
        }
        return result
    }

    public static func deviceInfo(_ text: String) -> IDeviceInfo? {
        let fields = fields(text)
        guard let name = fields["DeviceName"], let productType = fields["ProductType"] else {
            return nil
        }
        return IDeviceInfo(name: name, productType: productType,
                           deviceClass: fields["DeviceClass"] ?? "")
    }

    public static func battery(_ text: String) -> IDeviceBatteryInfo? {
        let fields = fields(text)
        guard let raw = fields["BatteryCurrentCapacity"],
              let percent = Int(raw.filter(\.isNumber)), (0...100).contains(percent) else {
            return nil
        }
        return IDeviceBatteryInfo(percent: percent,
                                  charging: boolean(fields["BatteryIsCharging"]))
    }

    public static func boolean(_ raw: String?) -> Bool? {
        guard let raw else { return nil }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true", "yes", "1": return true
        case "false", "no", "0": return false
        default: return nil
        }
    }

    /// `comptest` prints one block per paired Watch:
    ///     Checking watch abcdexxxxxxxxxxxx
    ///     ProductType: Watch7,4
    ///     BatteryCurrentCapacity: 80
    ///     BatteryIsCharging: false
    /// A block without both a product type and a usable capacity is incomplete and is
    /// skipped instead of producing a placeholder row.
    public static func companionWatches(_ text: String) -> [CompanionWatchInfo] {
        var watches: [CompanionWatchInfo] = []
        var identifier: String?
        var fields: [String: String] = [:]

        func flush() {
            defer {
                identifier = nil
                fields = [:]
            }
            guard let identifier,
                  let productType = fields["ProductType"],
                  let raw = fields["BatteryCurrentCapacity"],
                  let percent = Int(raw.filter(\.isNumber)), (0...100).contains(percent) else {
                return
            }
            watches.append(CompanionWatchInfo(identifier: identifier, productType: productType,
                                              percent: percent,
                                              charging: boolean(fields["BatteryIsCharging"])))
        }

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Checking watch ") {
                flush()
                identifier = line.split(whereSeparator: \.isWhitespace).last.map(String.init)
                continue
            }
            guard identifier != nil, let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !value.isEmpty else { continue }
            fields[key] = value
        }
        flush()
        return watches
    }
}

// MARK: - Toolchain discovery

/// The libimobiledevice executables. The app ships an optional copy under
/// `Contents/Resources/libimobiledevice`; a Homebrew install on PATH also works, which is
/// useful for local builds. `idevice_id` and `ideviceinfo` are required; the Wi-Fi and
/// Watch helpers are optional and simply disable those paths when absent.
public struct IDeviceToolchain: Equatable, Sendable {
    public enum Layout: String, Sendable, Equatable {
        /// `<root>/bin/...` plus `<root>/lib/*.dylib` (the bundled copy).
        case bundled
        /// Executables directly in the directory (Homebrew's bin, /usr/local/bin).
        case flat
    }

    public let root: URL
    public let binDirectory: URL
    public let libraryDirectory: URL?
    public let layout: Layout

    public var ideviceID: URL { binDirectory.appendingPathComponent("idevice_id") }
    public var ideviceInfo: URL { binDirectory.appendingPathComponent("ideviceinfo") }
    public var wirelessConnection: URL? { executable("wificonnection") }
    public var companionTest: URL? { executable("comptest") }

    public var hasWirelessConnection: Bool { wirelessConnection != nil }
    public var hasCompanionTest: Bool { companionTest != nil }

    public var summary: String {
        var tools = ["idevice_id", "ideviceinfo"]
        if hasWirelessConnection { tools.append("wificonnection") }
        if hasCompanionTest { tools.append("comptest") }
        return tools.joined(separator: ", ")
    }

    private func executable(_ name: String) -> URL? {
        let url = binDirectory.appendingPathComponent(name)
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    public static func locate(bundleResourceURL: URL? = Bundle.main.resourceURL,
                              environment: [String: String] = ProcessInfo.processInfo.environment,
                              fileManager: FileManager = .default) -> IDeviceToolchain? {
        var candidates: [URL] = []
        if let override = environment["BATTERYHARBOR_IDEVICE_DIR"], !override.isEmpty {
            candidates.append(URL(fileURLWithPath: override, isDirectory: true))
        }
        if let bundleResourceURL {
            candidates.append(bundleResourceURL.appendingPathComponent("libimobiledevice",
                                                                       isDirectory: true))
        }
        // Homebrew's linked bin directories and the versioned opt paths. The helper tools
        // are not in the formula, so a bundled copy remains the only way to read a Watch.
        candidates.append(URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true))
        candidates.append(URL(fileURLWithPath: "/usr/local/bin", isDirectory: true))
        candidates.append(URL(fileURLWithPath: "/opt/homebrew/opt/libimobiledevice/bin",
                              isDirectory: true))
        candidates.append(URL(fileURLWithPath: "/usr/local/opt/libimobiledevice/bin",
                              isDirectory: true))
        if let path = environment["PATH"] {
            for entry in path.split(separator: ":") where !entry.isEmpty {
                candidates.append(URL(fileURLWithPath: String(entry), isDirectory: true))
            }
        }

        var seen = Set<String>()
        for candidate in candidates {
            let standardized = candidate.standardizedFileURL
            guard seen.insert(standardized.path).inserted else { continue }
            if let toolchain = at(root: standardized, fileManager: fileManager) {
                return toolchain
            }
        }
        return nil
    }

    public static func at(root: URL, fileManager: FileManager = .default) -> IDeviceToolchain? {
        let bundledBin = root.appendingPathComponent("bin", isDirectory: true)
        if isComplete(bin: bundledBin, fileManager: fileManager) {
            return IDeviceToolchain(root: root, binDirectory: bundledBin,
                                    libraryDirectory: root.appendingPathComponent("lib",
                                                                                  isDirectory: true),
                                    layout: .bundled)
        }
        if isComplete(bin: root, fileManager: fileManager) {
            return IDeviceToolchain(root: root, binDirectory: root,
                                    libraryDirectory: nil, layout: .flat)
        }
        return nil
    }

    private static func isComplete(bin: URL, fileManager: FileManager) -> Bool {
        ["idevice_id", "ideviceinfo"].allSatisfy {
            fileManager.isExecutableFile(atPath: bin.appendingPathComponent($0).path)
        }
    }
}
