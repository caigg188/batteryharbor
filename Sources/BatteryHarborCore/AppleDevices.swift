import Foundation

/// What an Apple Bluetooth entry actually is. `system_profiler` and the BLE stack both
/// report personal devices (iPhone / iPad / Watch / Mac) next to real accessories; treating
/// all of them as "a battery to display" is what let a stranger's phone into the list.
public enum AppleDeviceKind: String, Sendable, Equatable {
    case audio
    case phone
    case tablet
    case watch
    case mac
    case homePod
    case appleTV
    case accessory

    /// Personal devices can be system-connected for Continuity/Handoff/Hotspot without being
    /// paired to this Mac. They are never BLE battery accessories and must not be used to
    /// build the ownership allowlist.
    public var isPersonalDevice: Bool {
        switch self {
        case .phone, .tablet, .watch, .mac, .homePod, .appleTV: return true
        case .audio, .accessory: return false
        }
    }
}

/// Name/model classification shared by the BLE filter and the `system_profiler` parser.
/// The rules are deliberately conservative: a false negative only hides a row, while a
/// false positive puts a device the user does not own back into the list.
public enum AppleDeviceClassifier {
    /// Lower-cases and collapses every whitespace run to a single space. Apple device names
    /// often contain a non-breaking space (`Apple\u{00A0}Watch`) while `system_profiler`,
    /// CoreBluetooth and the user's own typing use a plain space; comparing the raw strings
    /// would let a personal device slip past the name filter.
    public static func normalizedName(_ name: String) -> String {
        name.split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .lowercased()
    }

    /// Personal Apple devices. These can be *system-connected* for Continuity, Handoff or
    /// Personal Hotspot without being paired to this Mac, and `retrieveConnectedPeripherals`
    /// will happily return them. They are never Bluetooth accessories, so the BLE GATT path
    /// must not adopt them.
    public static func isPersonalDeviceName(_ name: String) -> Bool {
        let lower = normalizedName(name)
        guard !lower.isEmpty else { return false }

        if lower.contains("iphone") || lower.contains("ipad") || lower.contains("ipod") { return true }
        if lower.contains("apple watch") || lower.contains("applewatch") || lower == "watch" { return true }
        if lower.contains("macbook") || lower == "mac"
            || lower.contains("homepod") || lower.contains("apple tv") || lower.contains("appletv") {
            return true
        }
        if lower.hasSuffix("的 mac") || lower.hasSuffix("'s mac") || lower.hasSuffix("’s mac")
            || lower.hasSuffix("的mac") || lower.hasSuffix("'smac") || lower.hasSuffix("’smac") {
            return true
        }

        // Apple's product-type identifiers double as the advertised name when the user's
        // own name has not been shared: iPhone16,2, iPad14,3, Watch7,4, Mac16,1, …
        let pattern = #"^(iPhone|iPad|Watch|iPod|Mac|MacBook|AudioAccessory|AppleTV)\d+,\d+$"#
        if lower.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil { return true }

        return false
    }

    /// True for AirPods / Beats-style audio, whose `system_profiler` entry carries
    /// `device_batteryLevelLeft` / `Right` / `Case`.
    public static func isAudioName(_ name: String) -> Bool {
        let lower = normalizedName(name)
        return lower.contains("airpods") || lower.contains("beats") || lower.contains("powerbeats")
    }

    /// Maps Apple's product-type identifiers (`iPhone16,2`, `Watch7,4`, `Mac16,1`,
    /// `AudioAccessory5,1`, …) to a kind. These appear as the advertised name when the
    /// device has not shared its user-assigned name.
    public static func kind(forProductType raw: String) -> AppleDeviceKind? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(iPhone|iPad|Watch|iPod|Mac|MacBook|AudioAccessory|AppleTV)\d+,\d+$"#
        guard trimmed.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil else {
            return nil
        }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("iphone") || lower.hasPrefix("ipod") { return .phone }
        if lower.hasPrefix("ipad") { return .tablet }
        if lower.hasPrefix("watch") { return .watch }
        if lower.hasPrefix("mac") { return .mac }
        if lower.hasPrefix("audioaccessory") { return .homePod }
        if lower.hasPrefix("appletv") { return .appleTV }
        return nil
    }

    /// Classifies a `system_profiler` Bluetooth entry. `hasAudioComponents` is true when the
    /// entry carries left/right/case levels, which is the reliable signal that this is an
    /// audio accessory rather than a phone that happens to report one battery percentage.
    public static func kind(name: String,
                            model: String? = nil,
                            minorType: String? = nil,
                            hasAudioComponents: Bool = false,
                            vendorID: String? = nil) -> AppleDeviceKind? {
        let lowerName = normalizedName(name)
        let lowerModel = normalizedName(model ?? "")
        let lowerType = normalizedName(minorType ?? "")

        if hasAudioComponents
            || lowerType.contains("headphone")
            || lowerType.contains("headset")
            || lowerType.contains("earbud")
            || lowerName.contains("airpods")
            || lowerName.contains("beats")
            || lowerName.contains("powerbeats")
            || lowerModel.contains("airpods")
            || lowerModel.contains("beats") {
            return .audio
        }

        if let product = kind(forProductType: name) { return product }
        if let model, let product = kind(forProductType: model) { return product }

        if lowerType.contains("phone") || lowerName.contains("iphone") || lowerModel.hasPrefix("iphone") {
            return .phone
        }
        if lowerType.contains("tablet") || lowerName.contains("ipad") || lowerModel.hasPrefix("ipad") {
            return .tablet
        }
        if lowerType.contains("watch") || lowerName.contains("apple watch")
            || lowerName.contains("applewatch") || lowerName == "watch"
            || lowerModel.hasPrefix("watch") {
            return .watch
        }
        if lowerName.contains("macbook") || lowerName == "mac"
            || lowerName.hasSuffix("的 mac") || lowerName.hasSuffix("的mac")
            || lowerName.hasSuffix("'s mac") || lowerName.hasSuffix("'smac")
            || lowerName.hasSuffix("’s mac") || lowerName.hasSuffix("’smac")
            || lowerModel.hasPrefix("macbook") || (lowerModel.hasPrefix("mac") && lowerModel.contains(",")) {
            return .mac
        }
        if lowerName.contains("homepod") || lowerModel.hasPrefix("audioaccessory") {
            return .homePod
        }
        if lowerName.contains("apple tv") || lowerName.contains("appletv")
            || lowerModel.hasPrefix("appletv") {
            return .appleTV
        }

        if magicCategory(name: name, minorType: minorType, vendorID: vendorID) != nil { return .accessory }
        return nil
    }

    public static func isAppleInputVendor(_ vendorID: String) -> Bool {
        isAppleVendor(vendorID) || ["0x05ac", "0x5ac", "05ac", "1452"].contains(normalizedName(vendorID))
    }

    /// Bluetooth and USB vendor numbers can both appear in macOS input-device metadata.
    /// A generic "Keyboard" alone is not sufficient to identify an Apple accessory.
    public static func magicCategory(name: String, minorType: String? = nil, vendorID: String? = nil) -> String? {
        if let vendorID, !isAppleInputVendor(vendorID) { return nil }
        let product = normalizedName(name).replacingOccurrences(of: " ", with: "")
        if product.contains("magickeyboard") || product.contains("妙控键盘") { return "Keyboard" }
        if product.contains("magictrackpad") || product.contains("妙控板") || product.contains("妙控触控板") { return "Trackpad" }
        if product.contains("magicmouse") || product.contains("妙控鼠标") { return "Mouse" }
        guard vendorID != nil else { return nil }
        let type = category(for: .accessory, minorType: minorType)
        return type == "Accessory" ? nil : type
    }

    public static func isAppleVendor(_ vendorID: String?) -> Bool {
        guard let vendorID else { return false }
        let normalized = vendorID
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "0x", with: "")
        return normalized == "4c" || normalized == "004c" || normalized == "76"
    }

    /// Category used by the device list and sidebar.
    public static func category(for kind: AppleDeviceKind, minorType: String? = nil) -> String {
        switch kind {
        case .audio: return "Headset"
        case .phone: return "Phone"
        case .tablet: return "Tablet"
        case .watch: return "Watch"
        case .accessory:
            let type = (minorType ?? "").lowercased()
            if type.contains("keyboard") { return "Keyboard" }
            if type.contains("mouse") { return "Mouse" }
            if type.contains("trackpad") { return "Trackpad" }
            return "Accessory"
        case .mac, .homePod, .appleTV:
            return "System"
        }
    }
}
