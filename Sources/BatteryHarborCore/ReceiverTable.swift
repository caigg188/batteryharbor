import Foundation

/// One HID interface as reported by IOKit.
public struct HIDDeviceInfo: Equatable, Sendable {
    public var vendorID: UInt16
    public var productID: UInt16
    public var product: String?
    public var transport: String
    public var usagePage: UInt16
    public var usage: UInt16
    public var locationID: UInt32
    public var interfaceNumber: Int?
    public var reportDescriptor: Data

    public var isUSB: Bool { transport == "USB" }
    public var physicalID: String { String(format: "%04x:%04x:%u", vendorID, productID, locationID) }

    public init(vendorID: UInt16, productID: UInt16, product: String?, transport: String = "USB",
                usagePage: UInt16, usage: UInt16, locationID: UInt32 = 0,
                interfaceNumber: Int? = nil, reportDescriptor: Data = Data()) {
        self.vendorID = vendorID
        self.productID = productID
        self.product = product
        self.transport = transport
        self.usagePage = usagePage
        self.usage = usage
        self.locationID = locationID
        self.interfaceNumber = interfaceNumber
        self.reportDescriptor = reportDescriptor
    }
}

public enum ReceiverKind: String, Sendable {
    case none, qhw, logitech, yjx, aulaF75, aulaSC580, razer, keychron
    case glorious, steelSeries, compx, mchose, atkKeyboard, asusMouse, asusOmni, keychronLink
    case endgameGear, vaxee, nordicDongle, pmo
    /// A receiver whose battery lives in a standard HID usage (see `StandardBattery`).
    case standardHID
}

public struct ReceiverProfile: Equatable, Sendable {
    public var kind: ReceiverKind
    public var name: String
    public var category: String
    public var transaction: UInt8?
    public var reportID: UInt8?
    /// Where and how the standard-HID battery field is read (`.standardHID` only).
    public var standard: StandardBattery.Field?
    /// Output report payload length for protocols that exist in more than one report size.
    public var payloadLength: Int?

    public init(kind: ReceiverKind, name: String, category: String, transaction: UInt8? = nil,
                reportID: UInt8? = nil, standard: StandardBattery.Field? = nil,
                payloadLength: Int? = nil) {
        self.kind = kind; self.name = name; self.category = category
        self.transaction = transaction; self.reportID = reportID
        self.standard = standard; self.payloadLength = payloadLength
    }
}

/// Exact receiver identifiers. Wired IDs and Bluetooth transports are deliberately absent:
/// USB describes the host connection, not whether the peripheral is wireless.
public enum ReceiverTable {
    public static func kind(for device: HIDDeviceInfo) -> ReceiverKind {
        profile(for: device)?.kind ?? .none
    }

    static func isASUSOmniBatteryInterface(_ device: HIDDeviceInfo) -> Bool {
        device.isUSB && device.vendorID == 0x0b05 && device.productID == 0x1ace
            && device.interfaceNumber == 2 && device.usagePage == 0xff00 && device.usage == 2
            && HIDReportMatcher.matches(device.reportDescriptor, reportID: 2, mainTag: 9, payloadLength: 63)
    }

    /// A vendor HID collection whose product name says "receiver"/"dongle" but that no protocol
    /// recognises. Surfacing it turns "nothing happens when I plug it in" into a report we can
    /// act on, without opening or querying the device.
    ///
    /// Keyboards hide their vendor collection behind a normal keyboard top-level usage, so the
    /// primary usage page alone is not enough: a dongle whose descriptor declares any vendor
    /// page (0xFF00 and up) counts even when the interface presents as a keyboard.
    public static func looksLikeReceiver(_ device: HIDDeviceInfo) -> Bool {
        guard device.isUSB else { return false }
        let name = (device.product ?? "").lowercased()
        guard name.contains("receiver") || name.contains("dongle") else { return false }
        if device.usagePage >= 0xff00 { return true }
        return hasVendorCollection(device.reportDescriptor)
    }

    /// True when the descriptor declares at least one vendor usage page (0xFF00–0xFFFF).
    public static func hasVendorCollection(_ descriptor: Data) -> Bool {
        let bytes = [UInt8](descriptor)
        var index = 0
        while index + 2 < bytes.count {
            // Usage Page (Global item, tag 0): 0x06 lo hi
            if bytes[index] == 0x06, bytes[index + 2] >= 0xff {
                return true
            }
            index += 1
        }
        return false
    }

    public static func profile(for device: HIDDeviceInfo) -> ReceiverProfile? {        guard device.isUSB else { return nil }
        let descriptor = device.reportDescriptor
        let page = device.usagePage, usage = device.usage
        let vid = device.vendorID, pid = device.productID
        let name = device.product ?? ""

        // Keychron 2.4GHz Link dongle: QMK raw HID collection (0xff60/0x61).
        if vid == 0x3434, pid == 0xd030 || pid == 0xd031, page == 0xff60, usage == 0x61 {
            return ReceiverProfile(kind: .keychronLink, name: "Keychron Link 键盘", category: "Keyboard")
        }
        // PMO / WOBKEY 2.4G receiver: PMO HUB protocol on the raw HID collection.
        if vid == 0x36b0, pid == 0x3002, page == 0xff60, usage == 0x61 {
            return ReceiverProfile(kind: .pmo, name: "PMO80 键盘", category: "Keyboard")
        }

        if vid == 0x3837, pid == 0x1015, name == "MCHOSE K87 V3 2.4G", page == 0xff80, usage == 1 {
            return ReceiverProfile(kind: .qhw, name: "MCHOSE K87 V3", category: "Keyboard")
        }
        let namedReceiver = name.range(of: "receiver", options: .caseInsensitive) != nil
        let superstrike = pid == 0xc54d && HIDReportMatcher.matches(descriptor, reportID: 0x10, mainTag: 9, payloadLength: 6)
        // Unifying (c52b), Bolt (c548) and Lightspeed (c539) receivers may report an empty or
        // localised product string, so accept their well-known IDs — but only when the vendor
        // collection really carries the 6-byte HID++ short report.
        let hidppShort = HIDReportMatcher.matches(descriptor, reportID: 0x10, mainTag: 9, payloadLength: 6)
        let knownReceiver = hidppShort && [0xc52b, 0xc532, 0xc539, 0xc548, 0xc53f].contains(pid)
        if vid == 0x046d, page == 0xff00, usage == 1, namedReceiver || superstrike || knownReceiver {
            return ReceiverProfile(kind: .logitech, name: name.isEmpty ? "Logitech Receiver" : name, category: "Mouse")
        }
        if vid == 0xa8a5, pid == 0x2255, page == 1, usage == 2, YJX.descriptorMatches(descriptor) {
            return ReceiverProfile(kind: .yjx, name: "USB Receiver (YJX)", category: "Mouse")
        }
        if vid == 0x3554, pid == 0xfa09, page == 0xff02,
           HIDReportMatcher.matches(descriptor, reportID: 0x13, mainTag: 9, payloadLength: 19),
           HIDReportMatcher.matches(descriptor, reportID: 0x13, mainTag: 8, payloadLength: 19) {
            return ReceiverProfile(kind: .aulaF75, name: "AULA F75", category: "Keyboard")
        }
        if vid == 0x089d, pid == 0x062f, page == 0xff00, usage == 1,
           HIDReportMatcher.matches(descriptor, reportID: 0x0f, mainTag: 11, payloadLength: 32) {
            return ReceiverProfile(kind: .aulaSC580, name: "AULA SC580", category: "Mouse")
        }
        if let razer = razerProfile(device) { return razer }
        if vid == 0x3434, pid == 0xd028, device.interfaceNumber == 4, page >= 0xff00,
           HIDReportMatcher.matches(descriptor, reportID: 0xb3, mainTag: 9, payloadLength: 63),
           HIDReportMatcher.matches(descriptor, reportID: 0xb4, mainTag: 8, payloadLength: 63) {
            return ReceiverProfile(kind: .keychron, name: "Keychron Ultra-Link 8K (M5 / M6 8K)", category: "Mouse")
        }
        if vid == 0x258a, pid == 0x2022, page == 0xffa0 || page == 0xffff,
           HIDReportMatcher.matches(descriptor, reportID: 0, mainTag: 11, payloadLength: 64) {
            return ReceiverProfile(kind: .glorious, name: "Glorious Model O Wireless", category: "Mouse")
        }
        if vid == 0x1038, page == 0xffc0, HIDReportMatcher.matches(descriptor, reportID: 0, mainTag: 9, payloadLength: 64),
           let name = steelSeriesName(pid) {
            return ReceiverProfile(kind: .steelSeries, name: name, category: "Mouse")
        }
        return modernProfile(device)
    }

    private static func razerProfile(_ device: HIDDeviceInfo) -> ReceiverProfile? {
        guard device.vendorID == 0x1532, device.isUSB, let interface = device.interfaceNumber else { return nil }
        var name: String?
        var control = 2
        var keyboard = true
        switch device.productID {
        case 0x025c: name = "Razer BlackWidow V3 Pro"
        case 0x0271: name = "Razer BlackWidow V3 Mini HyperSpeed"; control = 3
        case 0x02ba: name = "Razer BlackWidow V4 Mini HyperSpeed"; control = 3
        case 0x02d5: name = "Razer BlackWidow V4 Tenkeyless HyperSpeed"
        case 0x0290: name = "Razer DeathStalker V2 Pro"
        case 0x0296: name = "Razer DeathStalker V2 Pro TKL"
        case 0x00a6: name = "Razer Viper V2 Pro"; control = 0; keyboard = false
        case 0x00c1: name = "Razer Viper V3 Pro"; control = 0; keyboard = false
        case 0x00b7: name = "Razer DeathAdder V3 Pro"; control = 0; keyboard = false
        case 0x00c5: name = "Razer DeathAdder V3 HyperSpeed"; control = 0; keyboard = false
        case 0x00e6: name = "Razer Viper V4 Pro"; control = 0; keyboard = false
        case 0x00f0: name = "Razer DeathAdder V4 Pro Carbon Fiber"; control = 0; keyboard = false
        case 0x00ab: name = "Razer Basilisk V3 Pro"; control = 0; keyboard = false
        case 0x00cd: name = "Razer Basilisk V3 Pro 35K"; control = 0; keyboard = false
        case 0x00d7: name = "Razer Basilisk V3 Pro 35K Phantom Green"; control = 0; keyboard = false
        case 0x00b0: name = "Razer Cobra Pro"; control = 0; keyboard = false
        case 0x009f: name = "Razer Viper Mini Signature Edition"; control = 0; keyboard = false
        case 0x00bf: name = "Razer DeathAdder V4 Pro"; control = 0; keyboard = false
        default: break
        }
        guard let name, interface == control else { return nil }
        return ReceiverProfile(kind: .razer, name: name, category: keyboard ? "Keyboard" : "Mouse",
                               transaction: keyboard ? 0x9f : 0x1f)
    }

    private static func steelSeriesName(_ pid: UInt16) -> String? {
        switch pid {
        case 0x1838, 0x1878: return "SteelSeries Aerox 3 Wireless"
        case 0x1852, 0x185c, 0x1860: return "SteelSeries Aerox 5 Wireless"
        case 0x1858, 0x1874: return "SteelSeries Aerox 9 Wireless"
        default: return nil
        }
    }

    /// 2026 receiver expansion. Each entry requires a known RF receiver ID *and* its battery
    /// control collection, never a whole vendor or a mouse/keyboard input collection.
    private static func modernProfile(_ device: HIDDeviceInfo) -> ReceiverProfile? {
        let descriptor = device.reportDescriptor
        let page = device.usagePage, usage = device.usage
        let vid = device.vendorID, pid = device.productID
        let interface = device.interfaceNumber

        let compx = HIDReportMatcher.matches(descriptor, reportID: 8, mainTag: 9, payloadLength: 16)
            && HIDReportMatcher.matches(descriptor, reportID: 8, mainTag: 8, payloadLength: 16)
        if page == 0xff02, usage == 2, compx {
            var name: String?
            if vid == 0x3554 {
                switch pid {
                case 0xf508, 0xf509: name = "Pulsar X2 V2 / X2H / X2A / Xlite V3 Receiver"
                case 0xf58a: name = "VXE R1 Pro Max"
                case 0xf505: name = "VGN Dragonfly 4K Receiver"
                case 0xf523: name = "Teevolution Terra Pro"
                default: break
                }
            }
            if vid == 0x373b {
                switch pid {
                case 0x1085: name = "ATK VXE R1 SE+"
                case 0x101a: name = "ATK X1 Pro 1K"
                case 0x101b: name = "ATK Fire X 8K"
                default: break
                }
            }
            if vid == 0x3710, pid == 0x5406 { name = "Pulsar X2 CrazyLight Mini" }
            if vid == 0x1b1c, pid == 0x2b2a { name = "Corsair SABRE v2 PRO ULTRALIGHT" }
            if vid == 0x3770, pid == 0x0200 { name = "Hitscan Hyperlight" }
            if let name { return ReceiverProfile(kind: .compx, name: name, category: "Mouse") }
        }
        // Same Compx transport, but the composite reports primary usage 0xff05 while the
        // 0xff02/usage-2 collection carrying report 8 still exists in the descriptor.
        if vid == 0x373b, pid == 0x11d9, compx {
            return ReceiverProfile(kind: .compx, name: "ATK A9 Pro / 8K dongle", category: "Mouse")
        }
        if (vid == 0x5253 && pid == 0x1020) || (vid == 0x3837 && pid == 0x100b), page == 0xff01, usage == 1 {
            let reportID: UInt8? = HIDReportMatcher.matches(descriptor, reportID: 0x11, mainTag: 11, payloadLength: 20)
                ? 0x11 : (HIDReportMatcher.matches(descriptor, reportID: 0x12, mainTag: 11, payloadLength: 64) ? 0x12 : nil)
            if let reportID {
                // 5253:1020 is shared by L7/M7 and other paired models: keep the family name.
                let name = pid == 0x100b ? "MCHOSE A7 V2 Ultra Receiver" : "MCHOSE L7 / M7 Receiver"
                return ReceiverProfile(kind: .mchose, name: name, category: "Mouse", reportID: reportID)
            }
        }
        if page == 0xffff, HIDReportMatcher.matches(descriptor, reportID: 0, mainTag: 11, payloadLength: 64) {
            var name: String?
            if vid == 0x373e, pid == 0x001e, interface == 2 { name = "LAMZU Maya X 8K" }
            if vid == 0x36a7 {
                switch pid {
                case 0xa880: name = "WLmouse Beast X Max"
                case 0xa887: name = "WLmouse Beast X"
                case 0xa868: name = "WLmouse Beast X Mini Pro"
                default: break
                }
            }
            if vid == 0x2023, pid == 0xf013 || pid == 0xf015 { name = "MCHOSE A5 Pro Max" }
            if let name { return ReceiverProfile(kind: .glorious, name: name, category: "Mouse") }
        }
        if vid == 0x320f, pid == 0x5088,
           HIDReportMatcher.matches(descriptor, reportID: 4, mainTag: 9, payloadLength: 31),
           HIDReportMatcher.matches(descriptor, reportID: 4, mainTag: 8, payloadLength: 31) {
            return ReceiverProfile(kind: .atkKeyboard, name: "ATK V75X", category: "Keyboard",
                                   reportID: 4, payloadLength: 31)
        }
        // Same Evision-platform keyboard protocol in a 63-byte report: VGN S99 and siblings.
        // The vendor collection is a secondary collection here, so match the descriptor, not
        // the interface's primary usage.
        if vid == 0x320f, pid == 0x5088,
           HIDReportMatcher.matches(descriptor, reportID: 4, mainTag: 9, payloadLength: 63),
           HIDReportMatcher.matches(descriptor, reportID: 4, mainTag: 8, payloadLength: 63),
           hasVendorCollection(descriptor) {
            let product = device.product ?? ""
            let name = product.contains("S99") ? "VGN S99"
                : (product.isEmpty ? "VGN / ATK 2.4G Keyboard" : product)
            return ReceiverProfile(kind: .atkKeyboard, name: name, category: "Keyboard",
                                   reportID: 4, payloadLength: 63)
        }
        // Endgame Gear: VID 0x3367, usage page 0xFF01, 64-byte feature report 0xA1.
        if vid == 0x3367, page == 0xff01, usage == 1,
           HIDReportMatcher.matches(descriptor, reportID: 0xa1, mainTag: 11, payloadLength: 64) {
            return ReceiverProfile(kind: .endgameGear, name: "Endgame Gear XM2w / OP1W Receiver", category: "Mouse")
        }
        // VAXEE / ZYGEN: VID 0x3057, usage page 0xFF05, feature report 0x0E.
        if vid == 0x3057, page == 0xff05,
           HIDReportMatcher.matches(descriptor, reportID: 0x0e, mainTag: 11, payloadLength: 64) {
            return ReceiverProfile(kind: .vaxee, name: "VAXEE / ZYGEN Wireless Receiver", category: "Mouse")
        }
        // Nordic reference dongle: VID 0x1915, usage page 0xFFA0, 32-byte feature report 5.
        if vid == 0x1915, page == 0xffa0,
           HIDReportMatcher.matches(descriptor, reportID: 0x05, mainTag: 11, payloadLength: 32) {
            return ReceiverProfile(kind: .nordicDongle, name: "Nordic 2.4G Receiver", category: "Mouse")
        }
        if vid == 0x0b05, interface == 2 {
            if pid == 0x1ad0, page == 0xff01, usage == 3,
               HIDReportMatcher.matches(descriptor, reportID: 3, mainTag: 9, payloadLength: 63),
               HIDReportMatcher.matches(descriptor, reportID: 3, mainTag: 8, payloadLength: 63) {
                return ReceiverProfile(kind: .asusMouse, name: "ASUS ROG Harpe II Ace / Extreme Receiver", category: "Mouse")
            }
            if pid == 0x1ace, device.locationID != 0, page == 0xff02, usage == 1,
               HIDReportMatcher.matches(descriptor, reportID: 1, mainTag: 9, payloadLength: 63),
               HIDReportMatcher.matches(descriptor, reportID: 1, mainTag: 8, payloadLength: 63) {
                return ReceiverProfile(kind: .asusOmni, name: "ASUS ROG OMNI Keyboard", category: "Keyboard")
            }
        }
        return standardProfile(device)
    }

    /// Last resort: the descriptor itself declares a standard battery usage. This covers
    /// receivers whose vendor frame nobody has mapped, without accepting them by brand.
    /// Top-level mouse/keyboard input collections are skipped so we never open the HID that
    /// drives the pointer, and known wired-only devices stay out (see `looksLikeReceiver`).
    private static func standardProfile(_ device: HIDDeviceInfo) -> ReceiverProfile? {
        guard device.isUSB, device.usagePage >= 0xff00 || device.usagePage == 0x0006 else { return nil }
        guard let field = StandardBattery.field(in: device.reportDescriptor) else { return nil }
        let category = standardCategory(device)
        let name = device.product?.isEmpty == false ? device.product! : "USB Receiver"
        return ReceiverProfile(kind: .standardHID, name: name, category: category, standard: field)
    }

    private static func standardCategory(_ device: HIDDeviceInfo) -> String {
        switch (device.usagePage, device.usage) {
        case (1, 6): return "Keyboard"
        case (1, 2): return "Mouse"
        case (1, 0x80): return "System"
        default: return "Accessory"
        }
    }
}