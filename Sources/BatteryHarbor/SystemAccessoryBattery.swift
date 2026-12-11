import Foundation
import IOKit.ps
import BatteryHarborCore

/// A read-only snapshot of the power sources used by `pmset -g accps`.
struct SystemAccessoryBattery {
    let name: String
    let percent: Int?
    private let address: String?

    private typealias CopyPowerSources = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?
    private static let copyPowerSources: CopyPowerSources? = {
        guard let iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) else { return nil }
        guard let symbol = dlsym(iokit, "IOPSCopyPowerSourcesByType") else {
            dlclose(iokit)
            return nil
        }
        return unsafeBitCast(symbol, to: CopyPowerSources.self)
    }()

    static func read() -> [Self] {
        // kIOPSSourceAll includes accessories. IOPSCopyPowerSourcesInfo only lists the Mac and UPSs.
        guard let records = copyPowerSources?(0)?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return records.compactMap(Self.init)
    }

    init?(_ record: [String: Any]) {
        guard record[kIOPSTypeKey] as? String == "Accessory Source",
              (record[kIOPSIsPresentKey] as? Bool) != false,
              let label = record[kIOPSNameKey] as? String else { return nil }
        // Reject wired sources, including the USB receiver batteries BatteryHarbor publishes.
        if let transport = record[kIOPSTransportTypeKey] as? String,
           transport.caseInsensitiveCompare(kIOPSUSBTransportType) == .orderedSame { return nil }
        name = AppleDeviceClassifier.normalizedName(label)
        guard !name.isEmpty else { return nil }
        address = Self.bluetoothAddress(record["Accessory Identifier"] as? String)
        // Keep the name even if its reading is invalid so it can still make a match ambiguous.
        if let current = Self.capacity(record[kIOPSCurrentCapacityKey]),
           let maximum = Self.capacity(record[kIOPSMaxCapacityKey]), maximum > 0, (0...maximum).contains(current) {
            percent = Int(current) * 100 / Int(maximum)
        } else {
            percent = nil
        }
    }

    func agreesWithAddress(_ profiledAddress: String?) -> Bool {
        guard let address, let other = Self.bluetoothAddress(profiledAddress) else { return true }
        return address == other
    }

    private static func capacity(_ value: Any?) -> Int32? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID() else { return nil }
        return Int32(exactly: number.doubleValue)
    }

    private static func bluetoothAddress(_ value: String?) -> String? {
        let address = value?.filter { $0 != ":" && $0 != "-" }.lowercased() ?? ""
        return address.count == 12 && address.allSatisfy(\.isHexDigit) ? address : nil
    }
}
