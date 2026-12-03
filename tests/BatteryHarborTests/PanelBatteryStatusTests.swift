import XCTest
@testable import BatteryHarbor

final class PanelBatteryStatusTests: XCTestCase {
    private func device(_ id: String, _ percent: Int?, kind: UIDevice.Kind = .bluetooth,
                        connected: Bool = true, fresh: Bool = true) -> UIDevice {
        UIDevice(id: id, kind: kind, name: id, category: "", status: "",
                 percent: percent, charging: nil, full: nil, fresh: fresh, connected: connected,
                 mapped: false, selectable: false, updated: nil, brightness: nil, volume: nil,
                 brightnessEnabled: false, volumeEnabled: false, scanning: false)
    }

    func testThresholdBoundaries() {
        let cases: [(Int, PanelBatteryStatus)] = [
            (0, .urgent(1)), (19, .urgent(1)), (20, .attention(1)),
            (39, .attention(1)), (40, .healthy), (100, .healthy)
        ]
        for (percent, expected) in cases {
            XCTAssertEqual(PanelBatteryStatus(devices: [device("mouse", percent)]), expected, "\(percent)%")
        }
    }

    func testOnlyCountsDevicesInTheHighestPriorityBand() {
        var airPods = device("AirPods Pro", 12)
        airPods.airPodsFamily = .pro
        airPods.charging = true
        airPods.earbuds = EarbudLevels(left: 12, right: 18, caseLevel: 72, leftCharging: true, rightCharging: true)
        let otherDevices = [device("mouse", 20, kind: .wireless), device("keyboard", 39), device("phone", 80)]

        XCTAssertEqual(PanelBatteryStatus(devices: otherDevices), .attention(2))
        XCTAssertEqual(PanelBatteryStatus(devices: otherDevices + [airPods, device("watch", 19)]), .urgent(2))
    }

    func testOfflineMissingAndHistoricalReadingsDoNotAffectTheBadge() {
        var receiver = device("receiver", 4, kind: .wireless)
        receiver.peripheralLink = .offline
        receiver.wirelessReadingAvailability = .current
        var keyboard = device("keyboard", 15, kind: .wireless)
        keyboard.peripheralLink = .online
        keyboard.wirelessReadingAvailability = .cached
        let ignored = [
            receiver, keyboard, device("display", 5, kind: .display), device("offline", 9, connected: false),
            device("old", 10, fresh: false), device("unknown", nil), device("invalid", 101)
        ]

        XCTAssertNil(PanelBatteryStatus(devices: []))
        XCTAssertNil(PanelBatteryStatus(devices: ignored))
        XCTAssertEqual(PanelBatteryStatus(devices: ignored + [device("watch", 40)]), .healthy)
    }

    func testNearbyAirPodsCountWhileTheirAdvertisementIsFresh() {
        var airPods = device("nearby", 18, connected: false)
        airPods.viaAdvertisement = true
        XCTAssertEqual(PanelBatteryStatus(devices: [airPods]), .urgent(1))

        airPods.fresh = false
        XCTAssertNil(PanelBatteryStatus(devices: [airPods]))
    }
}
