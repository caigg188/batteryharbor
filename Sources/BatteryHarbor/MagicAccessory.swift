import Foundation
import IOKit
import BatteryHarborCore

/// Properties published by Apple's input-device drivers. Never open a HID device
/// or subscribe to input events to read these values.
struct MagicAccessory {
    let product: String
    let category: String?
    let address: String?
    let percent: Int?
    let bluetooth: Bool

    private static let legacy = [
        "AppleBluetoothHIDKeyboard": "Keyboard",
        "BNBMouseDevice": "Mouse",
        "BNBTrackpadDevice": "Trackpad"
    ]

    static func read() -> [Self] {
        var records: [Self] = []
        for service in ["AppleDeviceManagementHIDEventService"] + legacy.keys.sorted() {
            guard let match = IOServiceMatching(service) else { continue }
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, match, &iterator) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iterator) }
            while case let entry = IOIteratorNext(iterator), entry != 0 {
                defer { IOObjectRelease(entry) }
                func property(_ key: String) -> Any? {
                    IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
                }
                var properties: [String: Any] = [:]
                for key in ["Product", "Transport", "VendorID", "DeviceAddress", "Built-In", "BatteryPercent"] {
                    properties[key] = property(key)
                }
                if properties["DeviceAddress"] == nil { properties["SerialNumber"] = property("SerialNumber") }
                if properties["BatteryPercent"] == nil {
                    properties["HIDEventServiceProperties"] = property("HIDEventServiceProperties")
                }
                if let record = Self(properties, service: service) { records.append(record) }
            }
        }
        return records
    }

    init?(_ properties: [String: Any], service: String = "AppleDeviceManagementHIDEventService") {
        let transport = (properties["Transport"] as? String)?.lowercased()
        let legacyType = Self.legacy[service]
        bluetooth = transport == "bluetooth" || transport == "bluetooth low energy" || (transport == nil && legacyType != nil)
        guard bluetooth || transport == nil, properties["Built-In"] as? Bool != true else { return nil }
        let vendor = properties["VendorID"] as? String ?? (properties["VendorID"] as? NSNumber)?.stringValue
        if let vendor, !AppleDeviceClassifier.isAppleInputVendor(vendor) { return nil }
        product = (properties["Product"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !product.localizedCaseInsensitiveContains("Internal"),
              !AppleDeviceClassifier.isPersonalDeviceName(product) else { return nil }
        category = legacyType ?? AppleDeviceClassifier.magicCategory(name: product)
        address = SystemAccessoryBattery.bluetoothAddress(properties["DeviceAddress"] as? String)
            ?? SystemAccessoryBattery.bluetoothAddress(properties["SerialNumber"] as? String)
        guard address != nil || !product.isEmpty else { return nil }
        let event = properties["HIDEventServiceProperties"] as? [String: Any]
        percent = Self.level(properties["BatteryPercent"]) ?? Self.level(event?["BatteryPercent"])
    }

    /// The driver may expose "Magic Keyboard" while Bluetooth adds an owner's
    /// name. Only match a factory model, never two different owners' names.
    static func sameName(_ lhs: String, _ rhs: String) -> Bool {
        let a = AppleDeviceClassifier.normalizedName(lhs)
        let b = AppleDeviceClassifier.normalizedName(rhs)
        if a == b { return true }
        let (short, long) = a.count < b.count ? (a, b) : (b, a)
        guard short.hasPrefix("magic ") || short.hasPrefix("妙控"),
              AppleDeviceClassifier.magicCategory(name: short) != nil else { return false }
        return long.hasSuffix(" " + short) || long.hasSuffix("的" + short)
    }

    static func profilerLevel(_ raw: Any?) -> Int? {
        guard let text = raw as? String else { return level(raw) }
        var digits = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.last == "%" { digits.removeLast() }
        guard let value = Int(digits.trimmingCharacters(in: .whitespaces)), (0...100).contains(value) else { return nil }
        return value
    }

    private static func level(_ raw: Any?) -> Int? {
        guard let number = raw as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID(),
              let value = Int(exactly: number.doubleValue), (0...100).contains(value) else { return nil }
        return value
    }

    /// A modern and a legacy service can describe the same physical device.
    /// Never transfer a reading between different addresses, even for identical products.
    static func coalesced(_ records: [Self]) -> [Self] {
        var result: [Self] = []
        for record in records {
            if let index = result.firstIndex(where: {
                if let address = record.address { return $0.address == address }
                return $0.address == nil &&
                    AppleDeviceClassifier.normalizedName($0.product) == AppleDeviceClassifier.normalizedName(record.product)
            }) {
                if result[index].percent == nil, record.percent != nil { result[index] = record }
            } else {
                result.append(record)
            }
        }
        return result
    }
}
