import AppKit
import XCTest
@testable import BatteryHarbor
@testable import BatteryHarborCore

// MARK: - BLE proximity advertisement parsing

final class AirPodsAdvertisementTests: XCTestCase {
    /// 29-byte open message. `flipBit == true` means the high-nibble 0x02 bit is set, which
    /// keeps bytes 14/15 in left/right order; when clear, they are swapped.
    private func openFrame(model: UInt16 = 0x1420, flipBit: Bool,
                           coarse: UInt8 = 1,
                           left: UInt8, right: UInt8, caseLevel: UInt8) -> Data {
        var bytes = [UInt8](repeating: 0, count: 29)
        bytes[0] = 0x4C
        bytes[1] = 0x00
        bytes[2] = 0x07
        bytes[5] = UInt8(model & 0xFF)
        bytes[6] = UInt8(model >> 8)
        bytes[7] = (flipBit ? 0x20 : 0x00) | (coarse & 0x0F)
        bytes[14] = left
        bytes[15] = right
        bytes[16] = caseLevel
        return Data(bytes)
    }

    /// 25-byte close message: [4] bud state, [12] case, [13] left, [14] right.
    private func closeFrame(budState: UInt8, left: UInt8, right: UInt8, caseLevel: UInt8) -> Data {
        var bytes = [UInt8](repeating: 0, count: 25)
        bytes[0] = 0x4C
        bytes[1] = 0x00
        bytes[2] = 0x12
        bytes[4] = budState
        bytes[12] = caseLevel
        bytes[13] = left
        bytes[14] = right
        return Data(bytes)
    }

    func testClassifyOpenAndClose() {
        XCTAssertEqual(AirPodsAdvertisement.classify(openFrame(flipBit: true, left: 80, right: 60, caseLevel: 2)),
                       .airPodsOpen)
        XCTAssertEqual(AirPodsAdvertisement.classify(closeFrame(budState: 0x2E, left: 80, right: 60, caseLevel: 2)),
                       .airPodsClose)
        XCTAssertNil(AirPodsAdvertisement.classify(Data()))
        XCTAssertNil(AirPodsAdvertisement.classify(Data([0x4C, 0x00])))
        XCTAssertNil(AirPodsAdvertisement.classify(Data([0x4C, 0x00, 0x07])))
    }

    func testOpenFrameLevelsModelAndCharging() throws {
        let state = try XCTUnwrap(AirPodsAdvertisement.parse(
            openFrame(flipBit: true, left: 0xD0, right: 0x3C, caseLevel: 0x02)))
        XCTAssertEqual(state.left.percentage, 80)
        XCTAssertEqual(state.left.charging, true)   // 0xD0: charging bit + 80
        XCTAssertEqual(state.right.percentage, 60)
        XCTAssertEqual(state.right.charging, false)
        XCTAssertEqual(state.caseLevel.percentage, 2)
        XCTAssertEqual(state.modelID, 0x1420)
        XCTAssertEqual(state.modelName, "AirPods Pro (2nd generation)")
        XCTAssertTrue(state.lidOpen)
    }

    func testOpenFrameFlipBitSwapsLeftAndRight() throws {
        let straight = try XCTUnwrap(AirPodsAdvertisement.parse(
            openFrame(flipBit: true, left: 80, right: 60, caseLevel: 2)))
        XCTAssertEqual(straight.left.percentage, 80)
        XCTAssertEqual(straight.right.percentage, 60)

        let flipped = try XCTUnwrap(AirPodsAdvertisement.parse(
            openFrame(flipBit: false, left: 80, right: 60, caseLevel: 2)))
        XCTAssertEqual(flipped.left.percentage, 60)
        XCTAssertEqual(flipped.right.percentage, 80)
    }

    func testOpenFrameAbsentBatteryIsNotZero() throws {
        let state = try XCTUnwrap(AirPodsAdvertisement.parse(
            openFrame(flipBit: true, left: 0xFF, right: 60, caseLevel: 0xFF)))
        XCTAssertNil(state.left.percentage)
        XCTAssertNil(state.left.charging)
        XCTAssertEqual(state.right.percentage, 60)
        XCTAssertNil(state.caseLevel.percentage)
    }

    func testOpenFrameInCaseRules() throws {
        // Coarse nibble 5: both buds are in the case.
        let bothIn = try XCTUnwrap(AirPodsAdvertisement.parse(
            openFrame(flipBit: true, coarse: 5, left: 80, right: 60, caseLevel: 2)))
        XCTAssertEqual(bothIn.left.inCase, true)
        XCTAssertEqual(bothIn.right.inCase, true)

        // Coarse nibble 1: only a charging bud can be known to be in the case.
        let out = try XCTUnwrap(AirPodsAdvertisement.parse(
            openFrame(flipBit: true, coarse: 1, left: 0xD0, right: 0x3C, caseLevel: 2)))
        XCTAssertEqual(out.left.inCase, true)
        XCTAssertNil(out.right.inCase)
    }

    func testCloseFrameBudStates() throws {
        let bothIn = try XCTUnwrap(AirPodsAdvertisement.parse(
            closeFrame(budState: 0x2E, left: 80, right: 60, caseLevel: 2)))
        XCTAssertEqual(bothIn.left.inCase, true)
        XCTAssertEqual(bothIn.right.inCase, true)
        XCTAssertFalse(bothIn.lidOpen)
        XCTAssertEqual(bothIn.caseLevel.percentage, 2)

        let leftOut = try XCTUnwrap(AirPodsAdvertisement.parse(
            closeFrame(budState: 0x2C, left: 80, right: 60, caseLevel: 2)))
        XCTAssertEqual(leftOut.left.inCase, false)
        XCTAssertEqual(leftOut.right.inCase, true)

        let rightOut = try XCTUnwrap(AirPodsAdvertisement.parse(
            closeFrame(budState: 0x26, left: 80, right: 60, caseLevel: 2)))
        XCTAssertEqual(rightOut.left.inCase, true)
        XCTAssertEqual(rightOut.right.inCase, false)

        let bothOut = try XCTUnwrap(AirPodsAdvertisement.parse(
            closeFrame(budState: 0x24, left: 80, right: 60, caseLevel: 2)))
        XCTAssertEqual(bothOut.left.inCase, false)
        XCTAssertEqual(bothOut.right.inCase, false)

        // Unknown state bytes are never guessed.
        let unknown = try XCTUnwrap(AirPodsAdvertisement.parse(
            closeFrame(budState: 0x00, left: 80, right: 60, caseLevel: 2)))
        XCTAssertNil(unknown.left.inCase)
        XCTAssertNil(unknown.right.inCase)
    }

    func testInvalidFramesAreRejected() {
        var wrongCompany = [UInt8](repeating: 0, count: 29)
        wrongCompany[0] = 0x00
        wrongCompany[1] = 0x4C
        wrongCompany[2] = 0x07
        XCTAssertNil(AirPodsAdvertisement.parse(Data(wrongCompany)))

        var wrongType = [UInt8](repeating: 0, count: 29)
        wrongType[0] = 0x4C
        wrongType[1] = 0x00
        wrongType[2] = 0x08
        XCTAssertNil(AirPodsAdvertisement.parse(Data(wrongType)))

        // A valid open frame truncated to 28 bytes is not a valid message.
        XCTAssertNil(AirPodsAdvertisement.parse(
            openFrame(flipBit: true, left: 80, right: 60, caseLevel: 2).prefix(28)))

        // A level above 100 in the low seven bits is treated as absent, not 121%.
        let invalidLevel = openFrame(flipBit: true, left: 0x79, right: 60, caseLevel: 2)
        XCTAssertNil(AirPodsAdvertisement.parse(invalidLevel)?.left.percentage)
    }

    func testUnknownModelStillParses() throws {
        let state = try XCTUnwrap(AirPodsAdvertisement.parse(
            openFrame(model: 0xFFFF, flipBit: true, left: 80, right: 60, caseLevel: 2)))
        XCTAssertNil(state.modelName)
        XCTAssertEqual(state.left.percentage, 80)
    }

    func testOverEarModelsUseSingleBattery() throws {
        let max = try XCTUnwrap(AirPodsAdvertisement.parse(
            openFrame(model: 0x0A20, flipBit: true, left: 80, right: 0xFF, caseLevel: 0xFF)))
        XCTAssertTrue(max.usesSingleBattery)
        XCTAssertEqual(max.modelName, "AirPods Max")

        let buds = try XCTUnwrap(AirPodsAdvertisement.parse(
            openFrame(model: 0x1420, flipBit: true, left: 80, right: 60, caseLevel: 2)))
        XCTAssertFalse(buds.usesSingleBattery)
    }
}

// MARK: - Name / model classification

final class AppleDeviceClassificationTests: XCTestCase {
    func testPersonalDeviceNames() {
        for name in ["Alice 的 iPhone", "iPhone", "iPhone16,2", "iPad14,3", "Watch7,4",
                     "Apple Watch", "alice的Apple\u{00A0}Watch",
                     "Alice 的 MacBook Pro", "Alice的Mac", "Mac16,1", "客厅的 HomePod",
                     "Apple TV", "AppleTV6,2", "iPod touch"] {
            XCTAssertTrue(AppleDeviceClassifier.isPersonalDeviceName(name), name)
        }
        for name in ["AirPods Pro", "Alice 的 AirPods", "Beats Studio Pro", "Magic Keyboard",
                     "MX Master 3S", "Studio Display"] {
            XCTAssertFalse(AppleDeviceClassifier.isPersonalDeviceName(name), name)
        }
    }

    func testNameNormalisationCollapsesAppleWhitespace() {
        XCTAssertEqual(AppleDeviceClassifier.normalizedName("alice的Apple\u{00A0}Watch"),
                       "alice的apple watch")
        XCTAssertEqual(AppleDeviceClassifier.normalizedName("  Alice   的  AirPods  Pro "),
                       "alice 的 airpods pro")
        XCTAssertEqual(AppleDeviceClassifier.kind(name: "alice的Apple\u{00A0}Watch"), .watch)
    }

    func testKinds() {
        XCTAssertEqual(AppleDeviceClassifier.kind(name: "AirPods Pro", hasAudioComponents: true), .audio)
        XCTAssertEqual(AppleDeviceClassifier.kind(name: "Alice 的 AirPods"), .audio)
        XCTAssertEqual(AppleDeviceClassifier.kind(name: "Beats Studio Pro"), .audio)
        XCTAssertEqual(AppleDeviceClassifier.kind(name: "Alice 的 iPhone",
                                                  minorType: "Phone"), .phone)
        XCTAssertEqual(AppleDeviceClassifier.kind(name: "iPad14,3"), .tablet)
        XCTAssertEqual(AppleDeviceClassifier.kind(name: "Watch7,4"), .watch)
        XCTAssertEqual(AppleDeviceClassifier.kind(name: "Mac16,1"), .mac)
        XCTAssertEqual(AppleDeviceClassifier.kind(name: "AudioAccessory5,1"), .homePod)
        XCTAssertEqual(AppleDeviceClassifier.kind(name: "AppleTV6,2"), .appleTV)
        XCTAssertEqual(AppleDeviceClassifier.kind(name: "iPod9,1"), .phone)
        XCTAssertEqual(AppleDeviceClassifier.kind(name: "Alice 的 MacBook Pro"), .mac)
        XCTAssertEqual(AppleDeviceClassifier.kind(name: "Alice的Mac"), .mac)
        XCTAssertEqual(AppleDeviceClassifier.kind(name: "客厅的 HomePod"), .homePod)
        XCTAssertEqual(AppleDeviceClassifier.kind(name: "Apple TV"), .appleTV)
        XCTAssertEqual(AppleDeviceClassifier.kind(name: "Magic Keyboard", minorType: "Keyboard",
                                                  vendorID: "0x004C"), .accessory)
        XCTAssertEqual(AppleDeviceClassifier.kind(name: "Magic Mouse", minorType: "Mouse",
                                                  vendorID: "76"), .accessory)
        XCTAssertNil(AppleDeviceClassifier.kind(name: "MX Keys", minorType: "Keyboard",
                                                vendorID: "0x046D"))
        XCTAssertNil(AppleDeviceClassifier.kind(name: "Unknown"))
    }

    func testPersonalKindCoversEveryNonAccessory() {
        for kind in [AppleDeviceKind.phone, .tablet, .watch, .mac, .homePod, .appleTV] {
            XCTAssertTrue(kind.isPersonalDevice, kind.rawValue)
        }
        XCTAssertFalse(AppleDeviceKind.audio.isPersonalDevice)
        XCTAssertFalse(AppleDeviceKind.accessory.isPersonalDevice)
    }
}

// MARK: - BLE ownership policy

final class BluetoothOwnershipPolicyTests: XCTestCase {
    private let known: Set<String> = ["magic keyboard", "alice 的 airpods pro"]

    func testPersonalDevicesAreNeverAllowed() {
        for name in ["Alice 的 iPhone", "iPhone", "iPhone16,2", "iPad14,3", "Watch7,4",
                     "Alice 的 MacBook Pro", "Mac16,1"] {
            XCTAssertFalse(BluetoothBattery.isAllowed(name: name, knownNames: known,
                                                      resolved: true, cached: true, linked: true),
                           name)
            XCTAssertFalse(BluetoothBattery.isAllowed(name: name, knownNames: known,
                                                      resolved: true, cached: true, linked: false),
                           name)
            XCTAssertFalse(BluetoothBattery.isAllowed(name: name, knownNames: known,
                                                      resolved: true, cached: true, linked: true,
                                                      hasReading: true),
                           name)
        }
    }

    func testUnnamedAndEmptyNamesAreRejected() {
        XCTAssertFalse(BluetoothBattery.isAllowed(name: nil, knownNames: known,
                                                  resolved: false, cached: true, linked: true))
        XCTAssertFalse(BluetoothBattery.isAllowed(name: "  ", knownNames: known,
                                                  resolved: true, cached: true, linked: true))
    }

    func testUnresolvedProfilerKeepsPreviousPolicy() {
        // `nil` from the profiler means "could not read this round": non-personal links stay.
        XCTAssertTrue(BluetoothBattery.isAllowed(name: "MX Keys", knownNames: known,
                                                 resolved: false, cached: false, linked: true))
    }

    func testResolvedAllowlistGatesLiveLinks() {
        XCTAssertTrue(BluetoothBattery.isAllowed(name: "Magic Keyboard", knownNames: known,
                                                 resolved: true, cached: false, linked: true))
        // A live link the Mac does not know is not adopted, even if it is not personal.
        XCTAssertFalse(BluetoothBattery.isAllowed(name: "Neighbour Speaker", knownNames: known,
                                                  resolved: true, cached: false, linked: true))
        // A cached row for a device that is offline is useful history and stays.
        XCTAssertTrue(BluetoothBattery.isAllowed(name: "Old Mouse", knownNames: known,
                                                 resolved: true, cached: true, linked: false))
        // The same cached name on a live link must still be known or read before.
        XCTAssertFalse(BluetoothBattery.isAllowed(name: "Old Mouse", knownNames: known,
                                                  resolved: true, cached: true, linked: true))
        // A device the app read successfully before is ours even if `system_profiler` no
        // longer lists it (e.g. a BLE keyboard macOS does not keep in its paired list).
        XCTAssertTrue(BluetoothBattery.isAllowed(name: "Aurora80 RGB-3", knownNames: known,
                                                 resolved: true, cached: true, linked: true,
                                                 hasReading: true))
    }

    func testEmptyResolvedAllowlistDoesNotHideEverything() {
        XCTAssertTrue(BluetoothBattery.isAllowed(name: "MX Keys", knownNames: [],
                                                 resolved: true, cached: false, linked: true))
    }
}


@MainActor
final class AppleBatteryScannerSnapshotTests: XCTestCase {
    private let json = #"""
    {"SPBluetoothDataType":[{
      "device_connected":[
        {"Alice 的 AirPods Pro":{"device_address":"aa-1","device_batteryLevelLeft":"80%","device_batteryLevelRight":"60%","device_batteryLevelCase":"2%","device_minorType":"Headphones"}},
        {"Alice 的 iPhone":{"device_address":"aa-2","device_batteryLevelMain":"58%","device_minorType":"Phone"}}
      ],
      "device_not_connected":[
        {"iPhone16,2":{"device_address":"aa-3","device_batteryLevelMain":"100%"}},
        {"Magic Keyboard":{"device_address":"aa-4","device_batteryLevelMain":"77%","device_minorType":"Keyboard","device_vendorID":"0x004C"}}
      ]
    }]}
    """#

    func testSnapshotKeepsOwnDevicesAndDropsCachedPhones() throws {
        let snapshot = AppleBatteryScanner.parseSnapshot(Data(json.utf8))
        let names = snapshot.devices.map(\.name)
        XCTAssertEqual(Set(names), Set(["Alice 的 AirPods Pro", "Alice 的 iPhone", "Magic Keyboard"]))
        XCTAssertFalse(names.contains("iPhone16,2"))

        let phone = try XCTUnwrap(snapshot.devices.first { $0.name == "Alice 的 iPhone" })
        XCTAssertEqual(phone.percent, 58)
        XCTAssertEqual(phone.category, "Phone")
        XCTAssertFalse(phone.runtimeEligible)

        let buds = try XCTUnwrap(snapshot.devices.first { $0.name == "Alice 的 AirPods Pro" })
        XCTAssertEqual(buds.earbuds, EarbudLevels(left: 80, right: 60, caseLevel: 2))
        XCTAssertEqual(buds.percent, 2)

        let keyboard = try XCTUnwrap(snapshot.devices.first { $0.name == "Magic Keyboard" })
        XCTAssertEqual(keyboard.percent, 77)
        XCTAssertFalse(keyboard.connected)

        XCTAssertEqual(snapshot.audioNames, ["alice 的 airpods pro": "Alice 的 AirPods Pro"])
        // The allowlist keeps accessories but never personal devices.
        XCTAssertEqual(snapshot.knownNames, Set(["alice 的 airpods pro", "magic keyboard"]))
    }

    func testAirPodsHardwareSurvivesRenamingAndSingleBatteryModelsKeepOneReadout() throws {
        let data = Data(#"""
        {"SPBluetoothDataType":[{"device_connected":[
          {"通勤耳机":{"device_productID":"0x2024","device_minorType":"Headphones","device_batteryLevelLeft":"100%","device_batteryLevelCase":"10%"}},
          {"头戴耳机":{"device_model":"Device1,8223","device_minorType":"Headphones","device_batteryLevelMain":"85%"}},
          {"运动耳机":{"device_model":"Powerbeats Pro","device_minorType":"Headphones","device_batteryLevelLeft":"50%"}}
        ]}]}
        """#.utf8)
        let rows = AppleBatteryScanner.parse(data)
        var pods = try XCTUnwrap(rows.first { $0.name == "通勤耳机" })
        pods.name = "桌面耳机"
        let parts = try XCTUnwrap(pods.earbudComponents)
        XCTAssertEqual(parts.family, .pro)
        XCTAssertEqual(parts.levels.left, 100)
        XCTAssertNil(parts.levels.right)
        XCTAssertNil(parts.levels.leftCharging)
        XCTAssertEqual(parts.levels.caseLevel, 10)
        XCTAssertNil(pods.captionDetail)
        let max = try XCTUnwrap(rows.first { $0.name == "头戴耳机" })
        XCTAssertEqual(max.airPodsFamily, .max)
        XCTAssertEqual(max.currentBatteryPercent, 85)
        XCTAssertNil(max.earbudComponents)
        var beats = try XCTUnwrap(rows.first { $0.name == "运动耳机" })
        XCTAssertNil(beats.airPodsFamily)
        XCTAssertEqual(beats.earbudComponents?.levels.left, 50)
        XCTAssertNil(beats.captionDetail)
        beats.earbuds = nil
        for detail in ["50%", "50%⚡"] {
            beats.batteryDetail = detail
            XCTAssertNil(beats.captionDetail)
        }
        beats.batteryDetail = "经 iPhone"
        XCTAssertEqual(beats.captionDetail, "经 iPhone")
    }

    func testFullMaxAdvertisementWithoutChargingBitHasNoPowerMarker() throws {
        let now = Date()
        let sample = AirPodsAdvertisementReading(displayName: "Studio Max", state: AirPodsAdvertisementState(
            left: .init(percentage: 100, charging: false), right: .absent, caseLevel: .absent,
            lidOpen: false, modelID: 0x1F20), lastSeen: now)
        let snapshot = AppleBatteryScanner.parseSnapshot(Data(#"""
        {"SPBluetoothDataType":[{"device_connected":[{"Studio Max":{"device_minorType":"Headphones"}}]}]}
        """#.utf8))
        let row = try XCTUnwrap(AppleBatteryScanner.merge(snapshot, advertisements: ["studio max": sample], at: now).first)
        XCTAssertEqual(row.currentBatteryPercent, 100)
        XCTAssertEqual(row.airPodsFamily, .max)
        XCTAssertNil(row.earbudComponents)
        XCTAssertNil(row.chargeIndicator)
    }

    func testAirPodsSymbolsResolveForTheRunningSystem() {
        for family in [AirPodsFamily.standard, .third, .fourth, .pro, .proThird, .max] {
            XCTAssertNotNil(NSImage(systemSymbolName: family.symbol, accessibilityDescription: nil), family.symbol)
            guard family != .max else { continue }
            for part in EarbudPart.allCases {
                let name = family.symbol(for: part)
                XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
            }
        }
        XCTAssertEqual(AirPodsFamily.identify("AirPods Pro（第 3 代）"), .proThird)
        XCTAssertEqual(AirPodsFamily.fromProfiler(["device_productID": "0x201B"], name: "耳机"), .fourth)
        XCTAssertEqual(AirPodsFamily.fromProfiler(["device_productID": "0x2027"], name: "耳机"), .proThird)
    }

    func testDuplicateAirPodsEntriesCollapseToConnectedRow() throws {
        let json = #"""
        {"SPBluetoothDataType":[{
          "device_connected":[
            {"Alice 的 AirPods Pro":{"device_address":"aa-new","device_batteryLevelLeft":"90%","device_batteryLevelRight":"90%","device_batteryLevelCase":"90%","device_minorType":"Headphones"}}
          ],
          "device_not_connected":[
            {"Alice 的 AirPods Pro":{"device_address":"aa-old","device_batteryLevelLeft":"80%","device_batteryLevelRight":"60%","device_batteryLevelCase":"2%","device_minorType":"Headphones"}}
          ]
        }]}
        """#
        let snapshot = AppleBatteryScanner.parseSnapshot(Data(json.utf8))
        // macOS can briefly report the same AirPods twice with different addresses while
        // the connection state changes. Only one row may reach the list, and the connected
        // entry must win over the cached one.
        XCTAssertEqual(snapshot.devices.filter { $0.name == "Alice 的 AirPods Pro" }.count, 1)
        let buds = try XCTUnwrap(snapshot.devices.first { $0.name == "Alice 的 AirPods Pro" })
        XCTAssertTrue(buds.connected)
        XCTAssertEqual(buds.earbuds, EarbudLevels(left: 90, right: 90, caseLevel: 90))
    }

    func testPersonalDeviceNeedsAConnectedBattery() {
        let notConnected = #"{"SPBluetoothDataType":[{"device_not_connected":[{"iPhone":{"device_batteryLevelMain":"90%"}}]}]}"#
        XCTAssertTrue(AppleBatteryScanner.parse(Data(notConnected.utf8)).isEmpty)

        let noBattery = #"{"SPBluetoothDataType":[{"device_connected":[{"Alice 的 iPhone":{"device_minorType":"Phone"}}]}]}"#
        XCTAssertTrue(AppleBatteryScanner.parse(Data(noBattery.utf8)).isEmpty)

        let mac = #"{"SPBluetoothDataType":[{"device_connected":[{"Alice 的 MacBook Pro":{"device_batteryLevelMain":"90%"}}]}]}"#
        XCTAssertTrue(AppleBatteryScanner.parse(Data(mac.utf8)).isEmpty)
    }

    func testFailedProfilerReadReturnsUnresolvedSnapshot() {
        let snapshot = AppleBatteryScanner.parseSnapshot(nil)
        XCTAssertTrue(snapshot.devices.isEmpty)
        XCTAssertTrue(snapshot.audioNames.isEmpty)
        XCTAssertNil(snapshot.knownNames)
    }

    func testAdvertisementOverlaysProfilerRow() throws {
        let snapshot = AppleBatteryScanner.parseSnapshot(Data(json.utf8))
        let now = Date()
        let reading = AirPodsAdvertisementReading(
            displayName: "Alice 的 AirPods Pro",
            state: AirPodsAdvertisementState(
                left: AirPodsComponentState(percentage: 70, charging: false),
                right: AirPodsComponentState(percentage: 50, charging: true),
                caseLevel: AirPodsComponentState(percentage: 3, charging: false),
                lidOpen: true),
            lastSeen: now)
        let merged = AppleBatteryScanner.merge(snapshot,
                                               advertisements: ["alice 的 airpods pro": reading],
                                               at: now)
        let buds = try XCTUnwrap(merged.first { $0.name == "Alice 的 AirPods Pro" })
        XCTAssertEqual(buds.earbuds?.left, 70)
        XCTAssertEqual(buds.earbuds?.right, 50)
        XCTAssertEqual(buds.earbuds?.caseLevel, 3)
        XCTAssertEqual(buds.earbuds?.rightCharging, true)
        XCTAssertEqual(buds.earbuds?.leftCharging, false)
        XCTAssertEqual(buds.charging, true)
        XCTAssertEqual(buds.percent, 3)
        XCTAssertTrue(buds.viaAdvertisement)
        XCTAssertTrue(buds.fresh)
        XCTAssertEqual(buds.status, "已连接 · 系统蓝牙")
        XCTAssertTrue(buds.batteryDetail?.contains("R 50%⚡") == true)
        XCTAssertEqual(buds.earbudComponents?.family, .pro)
        XCTAssertNil(buds.captionDetail)
    }

    func testAdvertisementKeepsProfilerComponentItDoesNotCarry() throws {
        let snapshot = AppleBatteryScanner.parseSnapshot(Data(json.utf8))
        let now = Date()
        let reading = AirPodsAdvertisementReading(
            displayName: "Alice 的 AirPods Pro",
            state: AirPodsAdvertisementState(
                left: AirPodsComponentState(percentage: 70, charging: false),
                right: .absent,
                caseLevel: .absent,
                lidOpen: true),
            lastSeen: now)
        let merged = AppleBatteryScanner.merge(snapshot,
                                               advertisements: ["alice 的 airpods pro": reading],
                                               at: now)
        let buds = try XCTUnwrap(merged.first { $0.name == "Alice 的 AirPods Pro" })
        XCTAssertEqual(buds.earbuds?.left, 70)
        XCTAssertEqual(buds.earbuds?.right, 60)
        XCTAssertEqual(buds.earbuds?.caseLevel, 2)
    }

    func testAdvertisementOwnershipGateAndFreshness() throws {
        let snapshot = AppleBatteryScanner.parseSnapshot(Data(json.utf8))
        let now = Date()
        let state = AirPodsAdvertisementState(
            left: AirPodsComponentState(percentage: 10, charging: false),
            right: AirPodsComponentState(percentage: 10, charging: false),
            caseLevel: .absent,
            lidOpen: true)

        // A neighbour's identically shaped advertisement is not in the paired-audio set.
        let stranger = AirPodsAdvertisementReading(displayName: "Neighbour 的 AirPods",
                                                   state: state, lastSeen: now)
        XCTAssertEqual(AppleBatteryScanner.merge(snapshot,
                                                 advertisements: ["neighbour 的 airpods": stranger],
                                                 at: now).count, snapshot.devices.count)

        // The close frame is sent once at lid close. A reading older than the live window
        // still belongs in the list as "上次读数", but it must not claim to be current.
        // Use a paired AirPods entry with no profiler battery, so the advertisement is the
        // only source for the row.
        let paired = #"{"SPBluetoothDataType":[{"device_not_connected":[{"Alice 的 AirPods Pro":{"device_address":"aa-9","device_minorType":"Headphones"}}]}]}"#
        let pairedSnapshot = AppleBatteryScanner.parseSnapshot(Data(paired.utf8))
        let stale = AirPodsAdvertisementReading(displayName: "Alice 的 AirPods Pro",
                                                state: state,
                                                lastSeen: now.addingTimeInterval(-901))
        let merged = AppleBatteryScanner.merge(pairedSnapshot,
                                               advertisements: ["alice 的 airpods pro": stale],
                                               at: now)
        let buds = try XCTUnwrap(merged.first { $0.name == "Alice 的 AirPods Pro" })
        XCTAssertTrue(buds.viaAdvertisement)
        XCTAssertFalse(buds.fresh)
        XCTAssertEqual(buds.percent, 10)
        XCTAssertNil(buds.currentBatteryPercent)
        XCTAssertFalse(buds.isLive)
        XCTAssertEqual(buds.status, "蓝牙广播 · 上次读数")

        // Past the one-week retention the old frame is no longer useful and is dropped.
        // The profiler's connected row remains untouched.
        let ancient = AirPodsAdvertisementReading(displayName: "Alice 的 AirPods Pro",
                                                  state: state,
                                                  lastSeen: now.addingTimeInterval(-8 * 24 * 3600))
        let old = AppleBatteryScanner.merge(snapshot,
                                            advertisements: ["alice 的 airpods pro": ancient],
                                            at: now)
        let oldBuds = try XCTUnwrap(old.first { $0.name == "Alice 的 AirPods Pro" })
        XCTAssertFalse(oldBuds.viaAdvertisement)
        XCTAssertEqual(oldBuds.earbuds?.left, 80)
    }

    func testOverEarAdvertisementCollapsesToSingleBattery() throws {
        let paired = #"{"SPBluetoothDataType":[{"device_not_connected":[{"Alice 的 AirPods Max":{"device_address":"aa-max","device_minorType":"Headphones","device_batteryLevelMain":"85%"}}]}]}"#
        let snapshot = AppleBatteryScanner.parseSnapshot(Data(paired.utf8))
        XCTAssertEqual(snapshot.devices.count, 1)
        XCTAssertEqual(snapshot.devices.first?.batteryDetail, "85%")

        let now = Date()
        let reading = AirPodsAdvertisementReading(
            displayName: "Alice 的 AirPods Max",
            state: AirPodsAdvertisementState(
                left: AirPodsComponentState(percentage: 80, charging: true),
                right: AirPodsComponentState(percentage: 60, charging: false),
                caseLevel: .absent,
                lidOpen: true,
                modelID: 0x0A20),
            lastSeen: now)
        let merged = AppleBatteryScanner.merge(snapshot,
                                               advertisements: ["alice 的 airpods max": reading],
                                               at: now)
        let headphones = try XCTUnwrap(merged.first)
        XCTAssertEqual(headphones.percent, 80)
        XCTAssertNil(headphones.earbuds)
        XCTAssertEqual(headphones.charging, true)
        XCTAssertEqual(headphones.batteryDetail, "80%⚡")
    }

    func testAdvertisementCreatesRowForPairedAudioWithoutProfilerBattery() throws {
        let paired = #"{"SPBluetoothDataType":[{"device_not_connected":[{"Alice 的 AirPods Pro":{"device_address":"aa-9","device_minorType":"Headphones"}}]}]}"#
        let snapshot = AppleBatteryScanner.parseSnapshot(Data(paired.utf8))
        XCTAssertTrue(snapshot.devices.isEmpty)
        XCTAssertEqual(snapshot.audioNames, ["alice 的 airpods pro": "Alice 的 AirPods Pro"])

        let now = Date()
        let reading = AirPodsAdvertisementReading(
            displayName: "Alice 的 AirPods Pro",
            state: AirPodsAdvertisementState(
                left: AirPodsComponentState(percentage: 55, charging: true),
                right: AirPodsComponentState(percentage: 45, charging: false),
                caseLevel: AirPodsComponentState(percentage: 90, charging: true),
                lidOpen: true),
            lastSeen: now)
        let merged = AppleBatteryScanner.merge(snapshot,
                                               advertisements: ["alice 的 airpods pro": reading],
                                               at: now)
        let buds = try XCTUnwrap(merged.first)
        XCTAssertEqual(buds.name, "Alice 的 AirPods Pro")
        XCTAssertEqual(buds.percent, 45)
        XCTAssertEqual(buds.earbuds, EarbudLevels(left: 55, right: 45, caseLevel: 90,
                                                  leftCharging: true, rightCharging: false,
                                                  caseCharging: true))
        XCTAssertTrue(buds.viaAdvertisement)
        XCTAssertEqual(buds.currentBatteryPercent, 45)
        XCTAssertTrue(buds.isLive)

        // An all-absent advertisement must not add an empty placeholder row.
        let empty = AirPodsAdvertisementReading(
            displayName: "Alice 的 AirPods Pro",
            state: AirPodsAdvertisementState(left: .absent, right: .absent,
                                             caseLevel: .absent, lidOpen: false),
            lastSeen: now)
        XCTAssertTrue(AppleBatteryScanner.merge(snapshot,
                                                advertisements: ["alice 的 airpods pro": empty],
                                                at: now).isEmpty)
    }
}

// MARK: - iPhone / iPad Battery Service and libimobiledevice

final class ApplePersonalAdvertisementTests: XCTestCase {
    private func data(_ type: UInt8) -> Data {
        Data([0x4C, 0x00, type, 0x00, 0x00])
    }

    func testPersonalHotspotTypes() {
        XCTAssertTrue(ApplePersonalAdvertisement.isPersonalHotspot(data(0x10)))
        XCTAssertTrue(ApplePersonalAdvertisement.isPersonalHotspot(data(0x0C)))
        XCTAssertFalse(ApplePersonalAdvertisement.isPersonalHotspot(data(0x07)))
        XCTAssertFalse(ApplePersonalAdvertisement.isPersonalHotspot(data(0x12)))
        XCTAssertFalse(ApplePersonalAdvertisement.isPersonalHotspot(Data([0x00, 0x00, 0x10])))
        XCTAssertFalse(ApplePersonalAdvertisement.isPersonalHotspot(Data()))
    }

    func testOnlyPhoneAndTabletUseTheBatteryService() {
        XCTAssertTrue(ApplePersonalDevice.supportsBluetoothBattery(.phone))
        XCTAssertTrue(ApplePersonalDevice.supportsBluetoothBattery(.tablet))
        XCTAssertFalse(ApplePersonalDevice.supportsBluetoothBattery(.watch))
        XCTAssertFalse(ApplePersonalDevice.supportsBluetoothBattery(.mac))
        XCTAssertFalse(ApplePersonalDevice.supportsBluetoothBattery(.audio))
    }

    func testStableIdentityUsesNormalisedNameAndKind() {
        XCTAssertEqual(ApplePersonalDevice.identity(kind: .phone, name: "Alice 的 iPhone"),
                       "apple:personal:phone:alice 的 iphone")
        XCTAssertEqual(ApplePersonalDevice.identity(kind: .watch, name: "alice的Apple\u{00A0}Watch"),
                       "apple:personal:watch:alice的apple watch")
        XCTAssertEqual(ApplePersonalDevice.identity(kind: .tablet, name: "iPad Pro"),
                       "apple:personal:tablet:ipad pro")
    }

    func testNameHelperPrefersPeripheralThenLocalName() {
        XCTAssertEqual(ApplePersonalAdvertisement.name(peripheralName: "iPhone", localName: "Other"), "iPhone")
        XCTAssertEqual(ApplePersonalAdvertisement.name(peripheralName: nil, localName: "iPhone"), "iPhone")
        XCTAssertNil(ApplePersonalAdvertisement.name(peripheralName: "  ", localName: nil))
    }

    func testMonitorAllowlistRequiresMatchingKindAndName() {
        let target = ApplePersonalTarget(displayName: "Alice 的 iPhone", kind: .phone)
        XCTAssertTrue(ApplePersonalBluetoothMonitor.accepts(kind: .phone,
                                                            advertisedName: "Alice 的 iPhone",
                                                            target: target))
        XCTAssertFalse(ApplePersonalBluetoothMonitor.accepts(kind: .phone,
                                                             advertisedName: "Neighbour 的 iPhone",
                                                             target: target))
        XCTAssertFalse(ApplePersonalBluetoothMonitor.accepts(kind: .watch,
                                                             advertisedName: "Alice 的 iPhone",
                                                             target: target))
        XCTAssertFalse(ApplePersonalBluetoothMonitor.accepts(kind: .phone,
                                                             advertisedName: "Alice 的 iPhone",
                                                             target: nil))
        let watch = ApplePersonalTarget(displayName: "Watch", kind: .watch)
        XCTAssertFalse(ApplePersonalBluetoothMonitor.accepts(kind: .watch,
                                                             advertisedName: "Watch",
                                                             target: watch))
    }
}

final class IDeviceOutputTests: XCTestCase {
    func testDeviceInfoKeepsColonsInTheDeviceName() {
        let text = """
        DeviceName: Alice: 的 iPhone
        ProductType: iPhone16,2
        DeviceClass: iPhone
        """
        let info = IDeviceOutput.deviceInfo(text)
        XCTAssertEqual(info?.name, "Alice: 的 iPhone")
        XCTAssertEqual(info?.productType, "iPhone16,2")
        XCTAssertEqual(info?.kind, .phone)
    }

    func testBatteryFieldsAndBooleans() {
        XCTAssertEqual(IDeviceOutput.battery("BatteryCurrentCapacity: 58\nBatteryIsCharging: true"),
                       IDeviceBatteryInfo(percent: 58, charging: true))
        XCTAssertEqual(IDeviceOutput.battery("BatteryCurrentCapacity: 0\nBatteryIsCharging: 0"),
                       IDeviceBatteryInfo(percent: 0, charging: false))
        XCTAssertNil(IDeviceOutput.battery("BatteryCurrentCapacity: 120\nBatteryIsCharging: true"))
        XCTAssertNil(IDeviceOutput.battery("BatteryCurrentCapacity: nope"))
        XCTAssertNil(IDeviceOutput.battery("BatteryIsCharging: true"))
    }

    func testCompanionWatchBlocks() {
        let text = """
        Waiting for phone...
        Checking watch abcdexxxxxxxxxxxx
        ProductType: Watch7,4
        SerialNumber: F2Lxxxxxxx
        BatteryCurrentCapacity: 80
        BatteryIsCharging: false
        Checking watch fghijxxxxxxxxxxxx
        ProductType: Watch6,18
        BatteryCurrentCapacity: 55
        BatteryIsCharging: true
        Checking watch klmnoxxxxxxxxxxxx
        ProductType: Watch5,1
        """
        let watches = IDeviceOutput.companionWatches(text)
        XCTAssertEqual(watches.count, 2)
        XCTAssertEqual(watches[0].identifier, "abcdexxxxxxxxxxxx")
        XCTAssertEqual(watches[0].productType, "Watch7,4")
        XCTAssertEqual(watches[0].percent, 80)
        XCTAssertEqual(watches[0].charging, false)
        XCTAssertEqual(watches[1].percent, 55)
        XCTAssertEqual(watches[1].charging, true)
    }

    func testIdentifiersFilterNoiseAndAcceptUDIDs() {
        let text = """
        ERROR: No device found.
        No device found
        00008110001A2B3C4D5E6F70
        00008120-000A1B2C3D4E5F60
        not a udid
        """
        XCTAssertEqual(AppleIDeviceBridge.identifiers(text),
                       ["00008110001A2B3C4D5E6F70", "00008120-000A1B2C3D4E5F60"])
    }

    func testToolchainFindsBundledAndFlatLayouts() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent("batteryharbor-idevice-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin")
        try fileManager.createDirectory(at: bin, withIntermediateDirectories: true)
        for tool in ["idevice_id", "ideviceinfo", "comptest", "wificonnection"] {
            let url = bin.appendingPathComponent(tool)
            XCTAssertTrue(fileManager.createFile(atPath: url.path, contents: Data()))
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        let bundled = try XCTUnwrap(IDeviceToolchain.at(root: root))
        XCTAssertEqual(bundled.layout, .bundled)
        XCTAssertTrue(bundled.hasCompanionTest)
        XCTAssertTrue(bundled.hasWirelessConnection)

        let flat = root.appendingPathComponent("flat")
        try fileManager.createDirectory(at: flat, withIntermediateDirectories: true)
        for tool in ["idevice_id", "ideviceinfo"] {
            let url = flat.appendingPathComponent(tool)
            XCTAssertTrue(fileManager.createFile(atPath: url.path, contents: Data()))
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        let flatToolchain = try XCTUnwrap(IDeviceToolchain.at(root: flat))
        XCTAssertEqual(flatToolchain.layout, .flat)
        XCTAssertFalse(flatToolchain.hasCompanionTest)

        // `locate` checks the bundle resource layout first.
        let resources = fileManager.temporaryDirectory
            .appendingPathComponent("batteryharbor-resources-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: resources) }
        let bundledBin = resources.appendingPathComponent("libimobiledevice/bin")
        try fileManager.createDirectory(at: bundledBin, withIntermediateDirectories: true)
        for tool in ["idevice_id", "ideviceinfo"] {
            let url = bundledBin.appendingPathComponent(tool)
            XCTAssertTrue(fileManager.createFile(atPath: url.path, contents: Data()))
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        let located = IDeviceToolchain.locate(bundleResourceURL: resources, environment: [:])
        XCTAssertEqual(located?.layout, .bundled)
        XCTAssertEqual(located?.root.lastPathComponent, "libimobiledevice")
    }
}

@MainActor
final class ApplePersonalMergeTests: XCTestCase {
    private let json = #"""
    {"SPBluetoothDataType":[{
      "device_connected":[
        {"Alice 的 iPhone":{"device_address":"aa-2","device_minorType":"Phone"}}
      ],
      "device_not_connected":[
        {"alice的Apple Watch":{"device_address":"aa-3"}},
        {"Alice 的 iPad":{"device_address":"aa-4","device_minorType":"Tablet"}}
      ]
    }]}
    """#

    private func snapshot() -> AppleBatteryScanner.Snapshot {
        AppleBatteryScanner.parseSnapshot(Data(json.utf8))
    }

    func testTargetsExcludeAudioButIncludePersonalDevices() {
        let snapshot = snapshot()
        XCTAssertTrue(snapshot.devices.isEmpty)
        XCTAssertEqual(Set(snapshot.personalTargets.keys),
                       ["alice 的 iphone", "alice的apple watch", "alice 的 ipad"])
        XCTAssertEqual(snapshot.watchTargets.count, 1)
        XCTAssertEqual(snapshot.watchTargets.first?.displayName, "alice的Apple Watch")
    }

    func testBluetoothReadingCreatesStablePersonalRow() throws {
        let snapshot = snapshot()
        let now = Date()
        let reported = try XCTUnwrap(BatteryTimeStatus(data: Data([0, 45, 0, 0]), at: now))
        let reading = ApplePersonalReading(
            displayName: "Alice 的 iPhone", kind: .phone, percent: 58,
            connected: true, lastSeen: now, source: .bluetooth, model: "iPhone16,2", reportedTime: reported)
        let merged = AppleBatteryScanner.merge(snapshot, advertisements: [:],
                                               personalReadings: ["alice 的 iphone": reading],
                                               at: now)
        let phone = try XCTUnwrap(merged.first { $0.name == "Alice 的 iPhone" })
        XCTAssertEqual(phone.id, "apple:personal:phone:alice 的 iphone")
        XCTAssertEqual(phone.category, "Phone")
        XCTAssertEqual(phone.percent, 58)
        XCTAssertEqual(phone.currentBatteryPercent, 58)
        XCTAssertTrue(phone.isLive)
        XCTAssertEqual(phone.status, "蓝牙 读取 · 已连接")
        XCTAssertFalse(phone.runtimeEligible)
        XCTAssertEqual(phone.reportedTime, reported)
    }

    func testStaleAndDisconnectedReadingsRemainAsLastKnown() throws {
        let snapshot = snapshot()
        let now = Date()
        let stale = ApplePersonalReading(
            displayName: "Alice 的 iPhone", kind: .phone, percent: 58,
            connected: true, lastSeen: now.addingTimeInterval(-10 * 60),
            source: .bluetooth, model: "iPhone16,2")
        let staleMerged = AppleBatteryScanner.merge(snapshot, advertisements: [:],
                                                    personalReadings: ["alice 的 iphone": stale],
                                                    at: now)
        let stalePhone = try XCTUnwrap(staleMerged.first)
        XCTAssertEqual(stalePhone.percent, 58)
        XCTAssertNil(stalePhone.currentBatteryPercent)
        // The link is still up, so the device is online; only the level is old.
        XCTAssertTrue(stalePhone.isLive)
        XCTAssertEqual(stalePhone.status, "蓝牙 读取 · 暂无新读数")
        XCTAssertEqual(DeviceOrder.offlineState(stalePhone)?.status, "暂无新读数")
        XCTAssertEqual(DeviceOrder.offlineState(stalePhone)?.compact, "暂无新读数 · 58%")

        let offline = ApplePersonalReading(
            displayName: "Alice 的 iPhone", kind: .phone, percent: 57,
            connected: false, lastSeen: now.addingTimeInterval(-60),
            source: .bluetooth, model: "iPhone16,2")
        let offlineMerged = AppleBatteryScanner.merge(snapshot, advertisements: [:],
                                                      personalReadings: ["alice 的 iphone": offline],
                                                      at: now)
        let offlinePhone = try XCTUnwrap(offlineMerged.first)
        XCTAssertEqual(offlinePhone.percent, 57)
        XCTAssertNil(offlinePhone.currentBatteryPercent)
        XCTAssertFalse(offlinePhone.isLive)
        XCTAssertEqual(offlinePhone.status, "蓝牙 读取 · 上次读数")
        XCTAssertEqual(DeviceOrder.offlineState(offlinePhone)?.status, "上次读数")
        XCTAssertEqual(DeviceOrder.offlineState(offlinePhone)?.compact, "上次读数 · 57%")

        let ancient = ApplePersonalReading(
            displayName: "Alice 的 iPhone", kind: .phone, percent: 56,
            connected: false, lastSeen: now.addingTimeInterval(-25 * 3600),
            source: .bluetooth, model: "iPhone16,2")
        XCTAssertTrue(AppleBatteryScanner.merge(snapshot, advertisements: [:],
                                                personalReadings: ["alice 的 iphone": ancient],
                                                at: now).isEmpty)
    }

    func testWatchReadingStaysCurrentAcrossOneMissedPoll() throws {
        let snapshot = snapshot()
        let now = Date()
        let watch = ApplePersonalReading(
            displayName: "Watch7,4", kind: .watch, percent: 80, charging: false,
            connected: true, lastSeen: now.addingTimeInterval(-6 * 60), source: .network,
            model: "Watch7,4", parentName: "Alice 的 iPhone", udid: "watch-1")
        let merged = AppleBatteryScanner.merge(snapshot, advertisements: [:],
                                               ideviceReadings: ["watch7,4": watch], at: now)
        let row = try XCTUnwrap(merged.first { $0.category == "Watch" })
        // The Watch poll is five minutes; a six-minute-old reading is still within the
        // one-missed-poll margin and must keep showing its percentage.
        XCTAssertEqual(row.name, "alice的Apple Watch")
        XCTAssertEqual(row.percent, 80)
        XCTAssertEqual(row.currentBatteryPercent, 80)
        XCTAssertTrue(row.isLive)
        XCTAssertEqual(row.status, "Wi-Fi 读取 · 已连接")
    }

    func testStaleBridgeReadingDoesNotDowngradeLiveProfilerRow() throws {
        let json = #"""
        {"SPBluetoothDataType":[{
          "device_connected":[
            {"Alice 的 iPhone":{"device_address":"aa-2","device_minorType":"Phone","device_batteryLevelMain":"60%"}}
          ]
        }]}
        """#
        let snapshot = AppleBatteryScanner.parseSnapshot(Data(json.utf8))
        let now = Date()
        let offline = ApplePersonalReading(
            displayName: "Alice 的 iPhone", kind: .phone, percent: 50,
            connected: false, lastSeen: now.addingTimeInterval(-60),
            source: .usb, model: "iPhone16,2")
        let merged = AppleBatteryScanner.merge(
            snapshot, advertisements: [:], ideviceReadings: [offline.key: offline], at: now)
        let phone = try XCTUnwrap(merged.first { $0.category == "Phone" })
        // The profiler row is live; a cached USB reading from a minute ago must not
        // downgrade it to an offline "上次读数" row or replace its newer percentage.
        XCTAssertEqual(phone.percent, 60)
        XCTAssertTrue(phone.connected)
        XCTAssertTrue(phone.isLive)

        let fresh = ApplePersonalReading(
            displayName: "Alice 的 iPhone", kind: .phone, percent: 50,
            connected: true, lastSeen: now, source: .usb, model: "iPhone16,2")
        let refreshed = AppleBatteryScanner.merge(
            snapshot, advertisements: [:], ideviceReadings: [fresh.key: fresh], at: now)
        XCTAssertEqual(refreshed.first { $0.category == "Phone" }?.percent, 50)
    }

    func testUSBBridgeWinsOverBluetoothAndCarriesCharging() throws {
        let snapshot = snapshot()
        let now = Date()
        let bluetooth = ApplePersonalReading(
            displayName: "Alice 的 iPhone", kind: .phone, percent: 58,
            connected: true, lastSeen: now, source: .bluetooth, model: "iPhone16,2")
        let usb = ApplePersonalReading(
            displayName: "Alice 的 iPhone", kind: .phone, percent: 60, charging: true,
            connected: true, lastSeen: now, source: .usb, model: "iPhone16,2",
            udid: "00008110001A2B3C4D5E6F70")
        let merged = AppleBatteryScanner.merge(
            snapshot, advertisements: [:],
            personalReadings: ["alice 的 iphone": bluetooth],
            ideviceReadings: ["alice 的 iphone": usb], at: now)
        XCTAssertEqual(merged.filter { $0.name == "Alice 的 iPhone" }.count, 1)
        let phone = try XCTUnwrap(merged.first { $0.name == "Alice 的 iPhone" })
        XCTAssertEqual(phone.percent, 60)
        XCTAssertEqual(phone.charging, true)
        XCTAssertEqual(phone.status, "USB 读取 · 已连接")
    }

    func testOfflineBridgeDoesNotOverwriteALiveBluetoothReading() throws {
        let snapshot = snapshot()
        let now = Date()
        let bluetooth = ApplePersonalReading(
            displayName: "Alice 的 iPhone", kind: .phone, percent: 58,
            connected: true, lastSeen: now, source: .bluetooth, model: "iPhone16,2")
        let offlineUSB = ApplePersonalReading(
            displayName: "Alice 的 iPhone", kind: .phone, percent: 40,
            connected: false, lastSeen: now.addingTimeInterval(-10 * 60),
            source: .usb, model: "iPhone16,2")
        let merged = AppleBatteryScanner.merge(
            snapshot, advertisements: [:],
            personalReadings: ["alice 的 iphone": bluetooth],
            ideviceReadings: ["alice 的 iphone": offlineUSB], at: now)
        let phone = try XCTUnwrap(merged.first)
        XCTAssertEqual(phone.percent, 58)
        XCTAssertEqual(phone.status, "蓝牙 读取 · 已连接")
    }

    func testWatchIsResolvedToItsProfilerNameAndParent() throws {
        let snapshot = snapshot()
        let now = Date()
        let watch = ApplePersonalReading(
            displayName: "Watch7,4", kind: .watch, percent: 80, charging: false,
            connected: true, lastSeen: now, source: .usb, model: "Watch7,4",
            parentName: "Alice 的 iPhone", udid: "watch-1")
        let merged = AppleBatteryScanner.merge(snapshot, advertisements: [:],
                                               ideviceReadings: ["watch7,4": watch],
                                               at: now)
        let row = try XCTUnwrap(merged.first { $0.category == "Watch" })
        XCTAssertEqual(row.name, "alice的Apple Watch")
        XCTAssertEqual(row.id, "apple:personal:watch:alice的apple watch")
        XCTAssertEqual(row.percent, 80)
        XCTAssertEqual(row.charging, false)
        XCTAssertEqual(row.batteryDetail, "经 Alice 的 iPhone")
        XCTAssertEqual(row.status, "USB 读取 · 已连接")
    }

    func testUnknownBluetoothReadingIsRejectedByTheOwnershipGate() {
        let snapshot = snapshot()
        let now = Date()
        let stranger = ApplePersonalReading(
            displayName: "Neighbour 的 iPhone", kind: .phone, percent: 99,
            connected: true, lastSeen: now, source: .bluetooth, model: "iPhone16,2")
        let merged = AppleBatteryScanner.merge(snapshot, advertisements: [:],
                                               personalReadings: ["neighbour 的 iphone": stranger],
                                               at: now)
        XCTAssertTrue(merged.isEmpty)
    }

    func testGenericBridgeNameUsesTheOnlyMatchingTarget() throws {
        let snapshot = snapshot()
        let now = Date()
        let generic = ApplePersonalReading(
            displayName: "iPhone", kind: .phone, percent: 58,
            connected: true, lastSeen: now, source: .usb, model: "iPhone16,2")
        let merged = AppleBatteryScanner.merge(snapshot, advertisements: [:],
                                               ideviceReadings: ["iphone": generic],
                                               at: now)
        let phone = try XCTUnwrap(merged.first { $0.category == "Phone" })
        XCTAssertEqual(phone.name, "Alice 的 iPhone")
    }
}

private final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]

    func record(_ name: String) {
        lock.lock(); counts[name, default: 0] += 1; lock.unlock()
    }

    func count(_ name: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return counts[name] ?? 0
    }
}

final class AppleIDeviceBridgeCollectTests: XCTestCase {
    private func toolchain() throws -> IDeviceToolchain {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent("batteryharbor-bridge-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin")
        try fileManager.createDirectory(at: bin, withIntermediateDirectories: true)
        for tool in ["idevice_id", "ideviceinfo", "comptest", "wificonnection"] {
            let url = bin.appendingPathComponent(tool)
            XCTAssertTrue(fileManager.createFile(atPath: url.path, contents: Data()))
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        return try XCTUnwrap(IDeviceToolchain.at(root: root))
    }

    func testCollectParsesUSBPhoneAndWatch() throws {
        let toolchain = try toolchain()
        let runner: AppleIDeviceBridge.Runner = { executable, arguments, _ in
            switch executable.lastPathComponent {
            case "idevice_id":
                return .init(output: arguments.contains("-l") ? "00008110001A2B3C4D5E6F70\n" : "")
            case "ideviceinfo":
                if arguments.contains("com.apple.mobile.battery") {
                    return .init(output: "BatteryCurrentCapacity: 58\nBatteryIsCharging: true\n")
                }
                return .init(output: "DeviceName: Alice 的 iPhone\nProductType: iPhone16,2\nDeviceClass: iPhone\n")
            case "comptest":
                return .init(output: """
                Checking watch abcdexxxxxxxxxxxx
                ProductType: Watch7,4
                BatteryCurrentCapacity: 80
                BatteryIsCharging: false
                """)
            default:
                return .init(output: "")
            }
        }
        let result = AppleIDeviceBridge.collect(toolchain: toolchain, runner: runner)
        XCTAssertEqual(result.readings.count, 2)
        let phone = try XCTUnwrap(result.readings["alice 的 iphone"])
        XCTAssertEqual(phone.percent, 58)
        XCTAssertEqual(phone.charging, true)
        XCTAssertEqual(phone.source, .usb)
        XCTAssertEqual(phone.udid, "00008110001A2B3C4D5E6F70")
        let watch = try XCTUnwrap(result.readings["watch7,4"])
        XCTAssertEqual(watch.kind, .watch)
        XCTAssertEqual(watch.percent, 80)
        XCTAssertEqual(watch.parentName, "Alice 的 iPhone")
        XCTAssertEqual(result.watchPoll.count, 1)
    }

    func testCollectKeepsRecentOfflineReadingAndDropsAncientOne() throws {
        let toolchain = try toolchain()
        let now = Date()
        let recent = ApplePersonalReading(
            displayName: "Alice 的 iPhone", kind: .phone, percent: 50,
            connected: true, lastSeen: now.addingTimeInterval(-60),
            source: .usb, model: "iPhone16,2")
        let ancient = ApplePersonalReading(
            displayName: "Alice 的 iPad", kind: .tablet, percent: 20,
            connected: true, lastSeen: now.addingTimeInterval(-25 * 3600),
            source: .usb, model: "iPad14,3")
        let runner: AppleIDeviceBridge.Runner = { _, _, _ in .init(output: "") }
        let result = AppleIDeviceBridge.collect(
            toolchain: toolchain, runner: runner,
            previous: [recent.key: recent, ancient.key: ancient], now: now)
        XCTAssertEqual(result.readings.count, 1)
        XCTAssertEqual(result.readings[recent.key]?.connected, false)
        XCTAssertNil(result.readings[ancient.key])
    }

    func testNetworkDeviceUsesNetworkSource() throws {
        let toolchain = try toolchain()
        let runner: AppleIDeviceBridge.Runner = { executable, arguments, _ in
            switch executable.lastPathComponent {
            case "idevice_id":
                return .init(output: arguments.contains("-n") ? "0000812000A1B2C3D4E5F607\n" : "")
            case "ideviceinfo":
                if arguments.contains("com.apple.mobile.battery") {
                    return .init(output: "BatteryCurrentCapacity: 33\nBatteryIsCharging: false\n")
                }
                XCTAssertTrue(arguments.contains("-n"))
                return .init(output: "DeviceName: Alice 的 iPad\nProductType: iPad14,3\nDeviceClass: iPad\n")
            default:
                return .init(output: "")
            }
        }
        let result = AppleIDeviceBridge.collect(toolchain: toolchain, runner: runner)
        let iPad = try XCTUnwrap(result.readings["alice 的 ipad"])
        XCTAssertEqual(iPad.kind, .tablet)
        XCTAssertEqual(iPad.source, .network)
    }

    func testWatchReadingCarriesForwardBetweenSlowPolls() throws {
        let toolchain = try toolchain()
        let now = Date()
        let phoneUDID = "00008110001A2B3C4D5E6F70"
        let watch = ApplePersonalReading(
            displayName: "Watch7,4", kind: .watch, percent: 80, charging: false,
            connected: true, lastSeen: now.addingTimeInterval(-60), source: .usb,
            model: "Watch7,4", parentName: "Alice 的 iPhone", udid: "watch-1")
        let runner: AppleIDeviceBridge.Runner = { executable, arguments, _ in
            switch executable.lastPathComponent {
            case "idevice_id":
                return .init(output: arguments.contains("-l") ? "\(phoneUDID)\n" : "")
            case "ideviceinfo":
                if arguments.contains("com.apple.mobile.battery") {
                    return .init(output: "BatteryCurrentCapacity: 58\nBatteryIsCharging: true\n")
                }
                return .init(output: "DeviceName: Alice 的 iPhone\nProductType: iPhone16,2\nDeviceClass: iPhone\n")
            default:
                return .init(output: "")
            }
        }
        let result = AppleIDeviceBridge.collect(
            toolchain: toolchain, runner: runner,
            previous: [watch.key: watch],
            lastWatchPoll: [phoneUDID: now.addingTimeInterval(-60)],
            now: now)
        // The phone was read, but its Watch poll is not due. The previous Watch reading is
        // still current and must not flicker to "上次读数" on this cycle.
        XCTAssertEqual(result.readings[watch.key]?.connected, true)
        XCTAssertEqual(result.readings[watch.key]?.percent, 80)
    }

    func testManualRefreshForcesWatchPollDespiteCadence() throws {
        let toolchain = try toolchain()
        let now = Date()
        let phoneUDID = "00008110001A2B3C4D5E6F70"
        let counter = CallCounter()
        let runner: AppleIDeviceBridge.Runner = { executable, arguments, _ in
            let name = executable.lastPathComponent
            counter.record(name)
            switch name {
            case "idevice_id":
                return .init(output: arguments.contains("-l") ? "\(phoneUDID)\n" : "")
            case "ideviceinfo":
                if arguments.contains("com.apple.mobile.battery") {
                    return .init(output: "BatteryCurrentCapacity: 58\nBatteryIsCharging: true\n")
                }
                return .init(output: "DeviceName: Alice 的 iPhone\nProductType: iPhone16,2\nDeviceClass: iPhone\n")
            case "comptest":
                return .init(output: """
                Checking watch abcdexxxxxxxxxxxx
                ProductType: Watch7,4
                BatteryCurrentCapacity: 77
                BatteryIsCharging: false
                """)
            default:
                return .init(output: "")
            }
        }
        // The phone's Watch was polled a moment ago, so the timer would skip it. A manual
        // refresh must force the companion-proxy read anyway.
        let result = AppleIDeviceBridge.collect(
            toolchain: toolchain, runner: runner,
            lastWatchPoll: [phoneUDID: now],
            forceWatch: true, now: now)
        XCTAssertEqual(counter.count("comptest"), 1)
        let watch = try XCTUnwrap(result.readings["watch7,4"])
        XCTAssertEqual(watch.percent, 77)
        XCTAssertEqual(watch.connected, true)
    }

    func testFailedWatchPollRetriesOnNextPhonePollWhenRecent() throws {
        let toolchain = try toolchain()
        let now = Date()
        let phoneUDID = "00008110001A2B3C4D5E6F70"
        let watch = ApplePersonalReading(
            displayName: "Watch7,4", kind: .watch, percent: 80, charging: false,
            connected: true, lastSeen: now.addingTimeInterval(-60), source: .network,
            model: "Watch7,4", parentName: "Alice 的 iPhone", udid: "watch-1")
        let runner: AppleIDeviceBridge.Runner = { executable, arguments, _ in
            switch executable.lastPathComponent {
            case "idevice_id":
                return .init(output: arguments.contains("-n") ? "\(phoneUDID)\n" : "")
            case "ideviceinfo":
                if arguments.contains("com.apple.mobile.battery") {
                    return .init(output: "BatteryCurrentCapacity: 58\nBatteryIsCharging: true\n")
                }
                return .init(output: "DeviceName: Alice 的 iPhone\nProductType: iPhone16,2\nDeviceClass: iPhone\n")
            case "comptest":
                return .init(output: "", timedOut: true)
            default:
                return .init(output: "")
            }
        }
        let result = AppleIDeviceBridge.collect(
            toolchain: toolchain, runner: runner,
            previous: [watch.key: watch],
            lastWatchPoll: [phoneUDID: now.addingTimeInterval(-400)], now: now)
        // One failed companion-proxy round must not push the next attempt five minutes out
        // while the last Watch reading is still current; retry on the next phone poll.
        XCTAssertEqual(result.readings[watch.key]?.connected, true)
        XCTAssertEqual(result.watchPoll[phoneUDID],
                       now.addingTimeInterval(-(AppleIDeviceBridge.watchPollInterval
                                                  - AppleIDeviceBridge.pollInterval)))
    }

    func testFailedWatchPollUsesSlowCadenceWhenReadingIsStale() throws {
        let toolchain = try toolchain()
        let now = Date()
        let phoneUDID = "00008110001A2B3C4D5E6F70"
        let watch = ApplePersonalReading(
            displayName: "Watch7,4", kind: .watch, percent: 80, charging: false,
            connected: true, lastSeen: now.addingTimeInterval(-11 * 60), source: .network,
            model: "Watch7,4", parentName: "Alice 的 iPhone", udid: "watch-1")
        let runner: AppleIDeviceBridge.Runner = { executable, arguments, _ in
            switch executable.lastPathComponent {
            case "idevice_id":
                return .init(output: arguments.contains("-n") ? "\(phoneUDID)\n" : "")
            case "ideviceinfo":
                if arguments.contains("com.apple.mobile.battery") {
                    return .init(output: "BatteryCurrentCapacity: 58\nBatteryIsCharging: true\n")
                }
                return .init(output: "DeviceName: Alice 的 iPhone\nProductType: iPhone16,2\nDeviceClass: iPhone\n")
            case "comptest":
                return .init(output: "", timedOut: true)
            default:
                return .init(output: "")
            }
        }
        let result = AppleIDeviceBridge.collect(
            toolchain: toolchain, runner: runner,
            previous: [watch.key: watch],
            lastWatchPoll: [phoneUDID: now.addingTimeInterval(-400)], now: now)
        // With no current reading to protect, do not hammer a failing companion proxy.
        XCTAssertEqual(result.watchPoll[phoneUDID], now)
    }

    func testTransientEmptyWatchPollKeepsRecentReading() throws {
        let toolchain = try toolchain()
        let now = Date()
        let phoneUDID = "00008110001A2B3C4D5E6F70"
        let watch = ApplePersonalReading(
            displayName: "Watch7,4", kind: .watch, percent: 80, charging: false,
            connected: true, lastSeen: now.addingTimeInterval(-60), source: .usb,
            model: "Watch7,4", parentName: "Alice 的 iPhone", udid: "watch-1")
        let runner: AppleIDeviceBridge.Runner = { executable, arguments, _ in
            switch executable.lastPathComponent {
            case "idevice_id":
                return .init(output: arguments.contains("-l") ? "\(phoneUDID)\n" : "")
            case "ideviceinfo":
                if arguments.contains("com.apple.mobile.battery") {
                    return .init(output: "BatteryCurrentCapacity: 58\nBatteryIsCharging: true\n")
                }
                return .init(output: "DeviceName: Alice 的 iPhone\nProductType: iPhone16,2\nDeviceClass: iPhone\n")
            case "comptest":
                return .init(output: "")
            default:
                return .init(output: "")
            }
        }
        let result = AppleIDeviceBridge.collect(
            toolchain: toolchain, runner: runner,
            previous: [watch.key: watch], now: now)
        // A companion-proxy round with no Watch right after the phone changes transport is
        // not evidence that the Watch is gone. The recent reading survives and the Watch is
        // retried on the next phone poll instead of staying offline for five minutes.
        XCTAssertEqual(result.readings[watch.key]?.connected, true)
        XCTAssertEqual(result.readings[watch.key]?.percent, 80)
        XCTAssertEqual(result.watchPoll[phoneUDID],
                       now.addingTimeInterval(-(AppleIDeviceBridge.watchPollInterval
                                                  - AppleIDeviceBridge.pollInterval)))
    }

    func testEmptyWatchPollMarksStaleReadingOffline() throws {
        let toolchain = try toolchain()
        let now = Date()
        let phoneUDID = "00008110001A2B3C4D5E6F70"
        let watch = ApplePersonalReading(
            displayName: "Watch7,4", kind: .watch, percent: 80, charging: false,
            connected: true, lastSeen: now.addingTimeInterval(-11 * 60), source: .usb,
            model: "Watch7,4", parentName: "Alice 的 iPhone", udid: "watch-1")
        let runner: AppleIDeviceBridge.Runner = { executable, arguments, _ in
            switch executable.lastPathComponent {
            case "idevice_id":
                return .init(output: arguments.contains("-l") ? "\(phoneUDID)\n" : "")
            case "ideviceinfo":
                if arguments.contains("com.apple.mobile.battery") {
                    return .init(output: "BatteryCurrentCapacity: 58\nBatteryIsCharging: true\n")
                }
                return .init(output: "DeviceName: Alice 的 iPhone\nProductType: iPhone16,2\nDeviceClass: iPhone\n")
            case "comptest":
                return .init(output: "")
            default:
                return .init(output: "")
            }
        }
        let result = AppleIDeviceBridge.collect(
            toolchain: toolchain, runner: runner,
            previous: [watch.key: watch], now: now)
        // Beyond the grace period an empty companion-proxy result really does mean the
        // Watch is no longer reachable through this phone.
        XCTAssertEqual(result.readings[watch.key]?.connected, false)
        XCTAssertEqual(result.readings[watch.key]?.percent, 80)
    }

    func testWirelessEnableRunsOncePerSession() throws {
        let toolchain = try toolchain()
        let counter = CallCounter()
        let runner: AppleIDeviceBridge.Runner = { executable, arguments, _ in
            let name = executable.lastPathComponent
            counter.record(name)
            switch name {
            case "idevice_id":
                return .init(output: arguments.contains("-l") ? "00008110001A2B3C4D5E6F70\n" : "")
            case "ideviceinfo":
                if arguments.contains("com.apple.mobile.battery") {
                    return .init(output: "BatteryCurrentCapacity: 58\nBatteryIsCharging: true\n")
                }
                return .init(output: "DeviceName: Alice 的 iPhone\nProductType: iPhone16,2\nDeviceClass: iPhone\n")
            default:
                return .init(output: "")
            }
        }
        let first = AppleIDeviceBridge.collect(toolchain: toolchain, runner: runner)
        XCTAssertEqual(first.wirelessEnabled.count, 1)
        _ = AppleIDeviceBridge.collect(toolchain: toolchain, runner: runner,
                                       wirelessEnabled: first.wirelessEnabled)
        XCTAssertEqual(counter.count("wificonnection"), 1)
    }
}
