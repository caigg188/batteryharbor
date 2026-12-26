import XCTest
@testable import BatteryHarbor
@testable import BatteryHarborCore

@MainActor
final class MagicAccessoryTests: XCTestCase {
    private let a = "02:00:00:00:00:01"
    private let b = "02:00:00:00:00:02"
    private let keyboard = "Magic Keyboard"
    private typealias Entry = [String: [String: Any]]

    private func scan(_ connected: [Entry], offline: [Entry] = [], magic: [MagicAccessory] = [],
                      power: () -> [SystemAccessoryBattery] = { [] }) throws -> [UIDevice] {
        let data = try JSONSerialization.data(withJSONObject: [
            "SPBluetoothDataType": [["device_connected": connected, "device_not_connected": offline]]
        ])
        let snapshot = AppleBatteryScanner.parseSnapshot(data, magicAccessories: magic, readAccessoryBatteries: power)
        return AppleBatteryScanner.merge(snapshot, advertisements: [:])
    }

    private func input(_ name: String, _ address: String, _ level: Int) throws -> MagicAccessory {
        try XCTUnwrap(MagicAccessory(["Transport": "Bluetooth", "Product": name,
                                      "DeviceAddress": address, "BatteryPercent": level, "VendorID": 76]))
    }

    func testIssue9RenamedKeyboardAndDuplicateDrivers() throws {
        let name = "Test’s Magic Keyboard"
        let live = try input(keyboard, "02-00-00-00-00-01", 41)
        let old = try input(keyboard, a, 99)
        let rows = try scan([[name: ["device_address": a, "device_vendorID": "0x004C"]]],
                            offline: [[keyboard: ["device_address": a, "device_batteryLevelMain": "95%"]]],
                            magic: [live, old]) { XCTFail("Already read the driver"); return [] }
        XCTAssertEqual(rows.map(\.name), [name])
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.category, "Keyboard")
        XCTAssertEqual(row.currentBatteryPercent, 41)
        XCTAssertNil(row.charging)
        XCTAssertEqual(row.magicProduct, keyboard)
        XCTAssertEqual(row.id, "apple:" + a)
    }

    func testMouseAndTrackpadUseLiveRegistryBeforeCachedLevel() throws {
        let mouse = try input("Magic Mouse 2", a, 0)
        let trackpad = try XCTUnwrap(MagicAccessory([
            "Product": "Magic Trackpad", "Transport": "Bluetooth Low Energy", "SerialNumber": b,
            "HIDEventServiceProperties": ["BatteryPercent": 100], "VendorID": 1452
        ]))
        let rows = try scan([["Office": ["device_address": a, "device_batteryLevelMain": "86%"]],
                             ["Desk": ["device_address": b, "device_minorType": "Mouse"]]], magic: [mouse, trackpad])
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first { $0.category == "Mouse" }?.currentBatteryPercent, 0)
        XCTAssertEqual(rows.first { $0.category == "Trackpad" }?.currentBatteryPercent, 100)
    }

    func testIncompleteProfilerAndPowerFallbackAreIndependentOfHeadsets() throws {
        let power = try XCTUnwrap(SystemAccessoryBattery(["Type": "Accessory Source", "Name": keyboard,
            "Current Capacity": 41, "Max Capacity": 100, "Accessory Identifier": a]))
        var reads = 0
        let rows = try scan([[keyboard: ["device_address": a]], ["妙控鼠标": ["device_vendorID": "0x05AC"]],
                             ["妙控板": ["device_batteryLevel": 52]]]) { reads += 1; return [power] }
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows.first { $0.category == "Keyboard" }?.currentBatteryPercent, 41)
        XCTAssertEqual(rows.first { $0.category == "Trackpad" }?.currentBatteryPercent, 52)
        let mouse = try XCTUnwrap(rows.first { $0.category == "Mouse" })
        XCTAssertTrue(mouse.isLive)
        XCTAssertFalse(mouse.fresh)
        XCTAssertNil(mouse.percent)
        XCTAssertNil(mouse.updated)
        XCTAssertEqual(DeviceOrder.rowStatus(mouse), "已连接 · 暂无电量")
        XCTAssertFalse(DeviceOrder.rowHelp(mouse).contains("上一次"))
    }

    func testOnlyBluetoothExternalAppleInputsCanStandAlone() throws {
        for extra: [String: Any] in [["Transport": "USB"], ["Built-In": true], ["VendorID": 0x046d],
                                      ["Product": "Apple Internal Keyboard / Trackpad"], ["Product": "iPhone"]] {
            XCTAssertNil(MagicAccessory(["Product": keyboard, "Transport": "Bluetooth"]
                .merging(extra, uniquingKeysWith: { _, newer in newer })))
        }
        let unconfirmed = try XCTUnwrap(MagicAccessory(["Product": keyboard, "BatteryPercent": 10]))
        XCTAssertTrue(try scan([], magic: [unconfirmed]).isEmpty)
        XCTAssertTrue(try scan([[keyboard: ["device_vendorID": "0x046D"]],
                                ["Third Party": ["device_minorType": "Keyboard"]]]).isEmpty)
        let mouse = try input("Magic Mouse", a, 40)
        XCTAssertEqual(try scan([], magic: [mouse]).map(\.currentBatteryPercent), [40])
        for (service, category) in [("BNBTrackpadDevice", "Trackpad"), ("BNBMouseDevice", "Mouse"),
                                    ("AppleBluetoothHIDKeyboard", "Keyboard")] {
            let old = try XCTUnwrap(MagicAccessory(["Product": "Legacy", "BatteryPercent": 21], service: service))
            XCTAssertEqual(try scan([], magic: [old]).first?.category, category)
        }
    }

    func testInvalidLevelsNeverBecomeCurrent() throws {
        for value: Any in [true, 101, -1, 4.5, "33%"] {
            let record = try XCTUnwrap(MagicAccessory(["Product": keyboard, "BatteryPercent": value]))
            XCTAssertNil(record.percent)
        }
    }

    func testDisconnectNeverBorrowsAnOldDriverValueAndReconnectKeepsIdentity() throws {
        let profile: Entry = [keyboard: ["device_address": a, "device_minorType": "Keyboard"]]
        let first = try input(keyboard, a, 41)
        let second = try input(keyboard, a, 39)
        let original = try scan([profile], magic: [first])
        XCTAssertTrue(try scan([], offline: [profile], magic: [first]) {
            XCTFail("Disconnected accessory"); return []
        }.isEmpty)
        let fresh = try scan([profile], magic: [second])
        XCTAssertEqual(original.map(\.id), fresh.map(\.id))
        XCTAssertEqual(fresh.map(\.currentBatteryPercent), [39])
    }

    func testConflictAndTwoSameNamedKeyboards() throws {
        let one: Entry = [keyboard: ["device_address": a]]
        let two: Entry = [keyboard: ["device_address": b]]
        let first = try input(keyboard, a, 29)
        let second = try input(keyboard, b, 84)
        let conflict = try scan([one], magic: [second])
        XCTAssertEqual(conflict.count, 1)
        XCTAssertNil(conflict.first?.currentBatteryPercent)
        let both = try scan([two, one], magic: [first, second])
        XCTAssertEqual(both.count, 2)
        XCTAssertEqual(both.first { $0.bluetoothAddress == a }?.currentBatteryPercent, 29)
        XCTAssertEqual(both.first { $0.bluetoothAddress == b }?.currentBatteryPercent, 84)
        let noAddress = try XCTUnwrap(MagicAccessory(["Product": keyboard, "BatteryPercent": 66]))
        let ambiguous = try scan([one, two], magic: [noAddress])
        XCTAssertEqual(ambiguous.count, 2)
        XCTAssertTrue(ambiguous.allSatisfy { $0.percent == nil })
    }

    func testAliasesAcrossBLEAndClassicHIDCollapseAndKeepTheBLEIdentity() throws {
        let profile: Entry = ["Office": ["device_address": a, "device_minorType": "Keyboard", "device_vendorID": "0x004C"]]
        let system = try scan([profile], magic: [input(keyboard, a, 41)])
        var ble = try XCTUnwrap(system.first)
        ble.id = "bt:previous"
        ble.magicProduct = nil
        ble.bluetoothAddress = nil
        ble.fresh = false
        var hid = ble
        hid.name = "MAGIC  Keyboard"
        hid.id = "bthid:previous"
        hid.classicHIDAccess = true
        hid.percent = 23
        hid.fresh = true
        let merged = DeviceStore.mergeBluetoothDevices(ble: [ble], system: system, classicHID: [hid])
        XCTAssertEqual(merged.map(\.id), [ble.id])
        XCTAssertEqual(merged.map(\.name), ["Office"])
        XCTAssertEqual(merged.map(\.currentBatteryPercent), [41])
        hid.bluetoothAddress = a
        let waiting = try scan([profile])
        let fallback = DeviceStore.mergeBluetoothDevices(ble: [ble], system: waiting, classicHID: [hid])
        XCTAssertEqual(fallback.map(\.id), [ble.id])
        XCTAssertEqual(fallback.map(\.currentBatteryPercent), [23])
        ble.fresh = true
        ble.percent = 71
        XCTAssertEqual(DeviceStore.mergeBluetoothDevices(ble: [ble], system: waiting, classicHID: [hid])
            .map(\.currentBatteryPercent), [71])
        hid.bluetoothAddress = b
        let separate = DeviceStore.mergeBluetoothDevices(ble: [], system: system, classicHID: [hid])
        XCTAssertEqual(separate.count, 2)
    }

    func testFactoryNameWithoutRegistryAddressDoesNotDuplicateThePersonalizedName() throws {
        let name = "Test’s Magic Keyboard"
        let input = try XCTUnwrap(MagicAccessory(["Product": keyboard, "Transport": "Bluetooth", "BatteryPercent": 41]))
        let rows = try scan([[name: ["device_address": a]]], magic: [input])
        XCTAssertEqual(rows.map(\.name), [name])
        XCTAssertEqual(rows.map(\.currentBatteryPercent), [41])
        var hid = try XCTUnwrap(rows.first)
        hid.name = keyboard
        hid.magicProduct = nil
        hid.id = "bthid:test"
        hid.bluetoothAddress = nil
        let profiled = try scan([[name: ["device_address": a]]])
        XCTAssertEqual(DeviceStore.mergeBluetoothDevices(ble: [], system: profiled, classicHID: [hid]).count, 1)
    }

    func testOneUnidentifiedSystemRecordCannotAddAThirdPhysicalKeyboard() throws {
        let system = try scan([[keyboard: ["device_minorType": "Keyboard"]]])
        var first = try XCTUnwrap(system.first)
        first.magicProduct = nil
        first.id = "bthid:first"
        first.bluetoothAddress = a
        var second = first
        second.id = "bthid:second"
        second.bluetoothAddress = b
        let merged = DeviceStore.mergeBluetoothDevices(ble: [], system: system, classicHID: [first, second])
        XCTAssertEqual(Set(merged.map(\.id)), [first.id, second.id])
    }

    func testAddressCannotOverridePersonalOrOtherVendorAndMalformedLevelIsUnknown() throws {
        let registry = try input(keyboard, a, 40)
        for entry: Entry in [["My iPhone": ["device_address": a]], ["Other": ["device_address": a, "device_vendorID": "0x046d"]]] {
            XCTAssertTrue(try scan([entry], magic: [registry]).isEmpty)
        }
        let malformed = try scan([[keyboard: ["device_batteryLevel": "-1%"]]])
        XCTAssertNil(malformed.first?.currentBatteryPercent)
    }
}
