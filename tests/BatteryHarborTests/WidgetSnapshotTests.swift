import BatteryHarborCore
import Foundation
import XCTest

@testable import BatteryHarbor

final class WidgetSnapshotTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 100_000)

    private func device(_ id: String, _ pct: Int? = 60) -> WidgetDevice {
        WidgetDevice(
            id: id, name: id, symbol: "keyboard", level: WidgetLevel(pct),
            sampled: now, expires: pct == nil ? nil : now.addingTimeInterval(60))
    }

    private func input(_ id: String = "bt:ABC", kind: UIDevice.Kind = .bluetooth) -> UIDevice {
        UIDevice(
            id: id, kind: kind, name: "Keys", category: "Keyboard", status: "", percent: 72,
            charging: false, full: nil, fresh: true, connected: true, mapped: false, selectable: true,
            updated: now, brightness: nil, volume: nil, brightnessEnabled: false,
            volumeEnabled: false, scanning: false)
    }

    func testAutoOrderPinningAndDeletedDevices() {
        let snapshot = WidgetSnapshot(written: now, devices: [device("?", nil), device("a"), device("b"), device("c")])
        XCTAssertEqual(snapshot.selection(at: now, slots: [nil, nil, nil, nil]).map(\.id), ["a", "b", "c", "?"])
        XCTAssertEqual(snapshot.selection(at: now, slots: [nil, "a", "a", "b"]).map(\.id), ["c", "a", "?", "b"])
        let missing = snapshot.selection(at: now, slots: ["deleted", nil])
        XCTAssertEqual(missing.map(\.id), ["deleted", "a"])
        XCTAssertNil(missing.first?.current)
        XCTAssertEqual(missing.first?.online, false)
        XCTAssertTrue(snapshot.selection(at: now, slots: [nil], earsOnly: true).isEmpty)
        XCTAssertEqual(
            snapshot.selection(at: now, slots: ["a", nil]).first?.id,
            snapshot.selection(at: now.addingTimeInterval(63), slots: ["a", nil]).first?.id)
    }

    func testIndependentCaseExpiryAndGracefulLossOfHost() throws {
        var buds = device("buds")
        let part = WidgetEarbuds.Part(symbol: "earbuds", level: WidgetLevel(64, charging: true))
        buds.buds = WidgetEarbuds(left: part, right: part, box: part, boxExpires: now.addingTimeInterval(30))
        let snapshot = WidgetSnapshot(written: now, devices: [device("keyboard"), buds])
        let end = now.addingTimeInterval(WidgetSnapshot.lifetime)
        XCTAssertEqual(
            snapshot.entryDates(from: now), [now, now.addingTimeInterval(30), now.addingTimeInterval(60), end])
        let read = try XCTUnwrap(snapshot.selection(at: now.addingTimeInterval(31), slots: [nil], earsOnly: true).first)
        XCTAssertTrue(read.buds?.left.level.charging == true)
        XCTAssertNil(read.buds?.box.level.percent)
        XCTAssertEqual(read.buds?.box.level.charging, false)
        let stale = read.evaluated(at: now.addingTimeInterval(60))
        XCTAssertNil(stale.current)
        XCTAssertNil(stale.buds?.right.level.percent)
        XCTAssertEqual(stale.level.percent, 60)
        XCTAssertNil(stale.evaluated(at: end).level.percent)
        XCTAssertFalse(snapshot.valid(at: end))
        XCTAssertFalse(snapshot.valid(at: now.addingTimeInterval(-1)))
    }

    @MainActor func testProjectionUsesCurrentStatusAndSourceTimeouts() async throws {
        var row = input()
        row.runtime = .estimate(hours: 38)
        var projected = try XCTUnwrap(WidgetDevice(row, interval: 1800))
        XCTAssertEqual(projected.runtime, "约 38 小时")
        XCTAssertEqual(projected.expires, now.addingTimeInterval(BluetoothBattery.staleAfter))
        row.charging = true
        row.updated = now.addingTimeInterval(1)
        let powered = try XCTUnwrap(WidgetDevice(row, interval: 1800))
        XCTAssertTrue(powered.charging)
        XCTAssertNil(powered.runtime)
        XCTAssertNotEqual(projected.withoutDates, powered.withoutDates)
        XCTAssertFalse(powered.evaluated(at: now).charging)
        row.connected = false
        projected = try XCTUnwrap(WidgetDevice(row, interval: 1800))
        XCTAssertNil(projected.current)
        XCTAssertFalse(projected.charging)
        row.viaAdvertisement = true
        row.updated = now
        row.airPodsFamily = .pro
        row.earbuds = EarbudLevels(left: 72, right: 90, caseCharging: true)
        let ad = try XCTUnwrap(WidgetDevice(row, interval: 1800))
        XCTAssertEqual(ad.current, 72)
        XCTAssertEqual(ad.expires, now.addingTimeInterval(AppleBatteryScanner.advertisementFreshness))
        XCTAssertEqual(ad.buds?.box.level, WidgetLevel(nil))
        XCTAssertEqual(ad.buds?.left.symbol, "airpodpro.left")
        var watchRow = input("apple:personal:watch:1")
        watchRow.category = "Watch"
        let watch = try XCTUnwrap(WidgetDevice(watchRow, interval: 1800))
        XCTAssertEqual(watch.expires, now.addingTimeInterval(ApplePersonalDevice.watchFreshness))
        let radio = input(kind: .wireless)
        XCTAssertEqual(
            WidgetDevice(radio, interval: 1800)?.expires, now.addingTimeInterval(1800 + ReportPolicy.freshnessGrace))
        XCTAssertNil(WidgetDevice(input(kind: .display), interval: 1800))
    }

    @MainActor func testPrivateRoundTripRenameAndInvalidFiles() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = dir.appendingPathComponent("snapshot.json")
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = input("apple:12:34:56:78:90:AB")
        let one = try XCTUnwrap(WidgetDevice(original, interval: 1800))
        var renamed = original
        renamed.name = "键盘一"
        let two = try XCTUnwrap(WidgetDevice(renamed, interval: 1800))
        XCTAssertEqual(one.id, two.id)
        XCTAssertNil(WidgetSnapshot.load(from: file))
        try WidgetSnapshot(written: now, devices: [two]).save(to: file)
        XCTAssertEqual(WidgetSnapshot.load(from: file)?.devices, [two])
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains(original.id))
        let attributes = try FileManager.default.attributesOfItem(atPath: dir.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o700)
        let fileAttributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(fileAttributes[.posixPermissions] as? Int, 0o600)
        try WidgetSnapshot(written: now, devices: []).save(to: file)
        XCTAssertEqual(WidgetSnapshot.load(from: file)?.devices, [])
        try Data("bad".utf8).write(to: file)
        XCTAssertNil(WidgetSnapshot.load(from: file))
    }

    func testReadingRefreshCoalescesUnchangedSignalsWithoutLosingExpiry() {
        func snapshot(_ delta: TimeInterval, level: Int = 80, lifetime: TimeInterval = 300) -> WidgetSnapshot {
            var reading = device("mouse", level)
            let stamp = now.addingTimeInterval(delta)
            reading.sampled = stamp
            reading.expires = stamp.addingTimeInterval(lifetime)
            return WidgetSnapshot(written: stamp, devices: [reading])
        }
        let start = snapshot(0)
        XCTAssertFalse(snapshot(20).shouldPublish(after: start))
        XCTAssertTrue(snapshot(20, level: 79).shouldPublish(after: start))
        XCTAssertTrue(snapshot(20, lifetime: 1800).shouldPublish(after: start))
        XCTAssertTrue(snapshot(150).shouldPublish(after: start))
        let empty = WidgetSnapshot(written: now, devices: [])
        XCTAssertFalse(WidgetSnapshot(written: now.addingTimeInterval(600), devices: []).shouldPublish(after: empty))
        XCTAssertTrue(WidgetSnapshot(written: now.addingTimeInterval(43200), devices: []).shouldPublish(after: empty))
    }

    func testInvalidPercentAndZeroDoNotBecomeEachOther() throws {
        XCTAssertEqual(WidgetLevel(0).percent, 0)
        XCTAssertNil(WidgetLevel(-1).percent)
        XCTAssertFalse(WidgetLevel(101, charging: true).charging)
        let invalid = Data(#"{"percent":110,"charging":true}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(WidgetLevel.self, from: invalid), WidgetLevel(nil))
        XCTAssertNil(device("no", nil).evaluated(at: now).current)
    }
}
