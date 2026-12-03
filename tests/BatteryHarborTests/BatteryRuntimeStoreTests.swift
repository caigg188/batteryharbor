import XCTest
@testable import BatteryHarbor
@testable import BatteryHarborCore

private final class RuntimeDefaults: UserDefaults {
    var storage: [String: Data] = [:]
    var writes = 0
    override func data(forKey key: String) -> Data? { storage[key] }
    override func set(_ value: Any?, forKey key: String) { storage[key] = value as? Data; writes += 1 }
    override func removeObject(forKey key: String) { storage.removeValue(forKey: key) }
}

@MainActor
final class BatteryRuntimeStoreTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 86400 * 1000)
    private func fixture(_ kind: UIDevice.Kind = .bluetooth, _ category: String = "Remote", id: String = "isolated") -> UIDevice {
        UIDevice(id: id, kind: kind, name: "Fixture", category: category, status: "", percent: 78,
                 charging: nil, full: nil, fresh: true, connected: true, mapped: false, selectable: false,
                 updated: start, brightness: nil, volume: nil, brightnessEnabled: false, volumeEnabled: false, scanning: false)
    }

    func testRemoteAndReceiverHaveTheSameColdStartAndLocalLearning() async throws {
        for source in [BatteryRuntimeStore.Source.ble, .receiver] {
            let defaults = RuntimeDefaults()
            var tracker = BatteryRuntimeStore(defaults: defaults, now: start)
            var item = fixture(source == .ble ? .bluetooth : .wireless)
            func feed(_ h: Double, _ level: Int) -> DeviceRuntime? {
                let now = start.addingTimeInterval(h*3600)
                item.updated = now; item.percent = level
                tracker.update([item], source: source, maxGap: 3601, deleted: [:], now: now)
                return tracker.result(for: item, source: source, now: now)
            }
            XCTAssertEqual(feed(0,78)?.label,"6–21 周")
            for h in 1...15 { _ = feed(Double(h),78) }
            XCTAssertTrue(try XCTUnwrap(feed(15,78)?.detail).contains("15 小时，电量持平"))
            XCTAssertEqual(feed(16,77)?.projection.isEarly, true)
            for h in 17...22 { _ = feed(Double(h),93-h) }
            XCTAssertEqual(feed(22,71)?.label,"3 d")
            tracker.flush()
            let writes = defaults.writes, bytes = defaults.storage[BatteryRuntimeStore.storageKey]
            for _ in 0..<3600 { _ = feed(22,71) }
            tracker.flush()
            XCTAssertEqual(defaults.writes,writes)
            XCTAssertEqual(defaults.storage[BatteryRuntimeStore.storageKey],bytes)
            tracker = BatteryRuntimeStore(defaults: defaults, now: start.addingTimeInterval(23*3600))
            let restored = try XCTUnwrap(feed(23,57))
            XCTAssertNotNil(restored.observation)
            XCTAssertNotNil(restored.observation?.pointsPerHour)
            tracker.interrupt(acceptNewerThan: start.addingTimeInterval(23.5*3600))
            XCTAssertNil(feed(23,57))
            XCTAssertNotNil(feed(24,57)?.label)
            tracker.forget(item.id)
            XCTAssertNil(defaults.storage[BatteryRuntimeStore.storageKey])
            XCTAssertNil(tracker.result(for:item,source:source))
        }
    }

    func testHardwarePrecedenceExpiryAndExclusions() async {
        let tracker = BatteryRuntimeStore(defaults: RuntimeDefaults(), now: start)
        var row = fixture()
        func feed(_ at: Date, source: BatteryRuntimeStore.Source = .ble) -> DeviceRuntime? {
            tracker.update([row], source: source, maxGap: 180, deleted: [:], now: at)
            return tracker.result(for: row, source: source, now: at)
        }
        row.reportedTime = .init(data: Data([0,30,0,0]), at: start)
        XCTAssertEqual(feed(start),.estimate(hours:0.5,source:.hardware))
        XCTAssertEqual(tracker.result(for: row, source: .ble, now: start.addingTimeInterval(1801))?.label,"6–21 周")
        row.reportedTime = .init(data: Data([2,30,0,0,6,0,0]),at:start)
        XCTAssertNil(feed(start))
        row.reportedTime = .init(data: Data([0,255,255,255]),at:start)
        XCTAssertEqual(feed(start)?.label,"6–21 周")
        row.charging = true
        XCTAssertNil(feed(start))
        row.charging = nil; row.full = true
        XCTAssertNil(feed(start))
        row.full = nil; row.connected = false
        XCTAssertNil(feed(start))
        row.connected = true; row.fresh = false
        XCTAssertNil(feed(start))
        row.fresh = true; row.runtimeEligible = false
        XCTAssertNil(feed(start))
        row.reportedTime = .init(data: Data([0,45,0,0]),at:start)
        XCTAssertNil(feed(start),"Ambiguous multi-battery BLE time cannot be associated with a level")
        XCTAssertEqual(feed(start,source:.apple),.estimate(hours:0.75,source:.hardware))
        row.runtimeEligible = true; row.reportedTime = nil; row.percent = 0
        XCTAssertNil(feed(start))
    }

    func testSecondMeasuredDropCanGiveDaysOrHoursAndKeepsUncertaintyInHelp() async throws {
        let defaults = RuntimeDefaults()
        var tracker = BatteryRuntimeStore(defaults: defaults, now: start)
        var row = fixture()
        func read(_ hour: Int, _ percent: Int) throws -> DeviceRuntime {
            let now = start.addingTimeInterval(Double(hour) * 3600)
            row.updated = now
            row.percent = percent
            tracker.update([row], source: .ble, maxGap: 3601, deleted: [:], now: now)
            return try XCTUnwrap(tracker.result(for: row, source: .ble, now: now))
        }

        _ = try read(0, 83)
        XCTAssertTrue(try read(1, 82).projection.isEarly)
        for hour in 2...8 { _ = try read(hour, 82) }
        // The first step was already underway at connection. The complete second step
        // took eight hours, so 81 remaining points give 648 connected hours.
        let days = try read(9, 81)
        XCTAssertEqual(days.label, "27 d")
        XCTAssertEqual(days.observation?.pointsPerHour, 0.125)
        XCTAssertTrue(days.accessibilityText.contains("27 天"))
        tracker.flush()
        tracker = BatteryRuntimeStore(defaults: defaults, now: start.addingTimeInterval(9 * 3600))
        XCTAssertEqual(try read(9, 81).label, "27 d", "Restart must preserve the completed step")

        row = fixture(id: "other-remote")
        _ = try read(10, 20)
        _ = try read(11, 19)
        let hours = try read(12, 18)
        XCTAssertEqual(hours.label, "18 h")
        XCTAssertTrue(hours.accessibilityText.contains("18 小时"))
        for hour in 13...16 { _ = try read(hour, 18) }
        let plateau = try read(17, 18)
        XCTAssertFalse(try XCTUnwrap(plateau.label).contains("–"))
        XCTAssertTrue(plateau.detail.contains("用量有变化"))
    }

    func testCompactRuntimeBoundariesAndSpokenUnits() {
        for (hours, label) in [(0.0, "0 h"), (0.5, "<1 h"), (18, "18 h"), (24, "24 h"),
                               (47, "47 h"), (48, "2 d"), (27 * 24.0, "27 d")] {
            XCTAssertEqual(DeviceRuntime.estimate(hours: hours).label, label)
        }
        XCTAssertTrue(DeviceRuntime.estimate(hours: 0.5, source: .hardware).accessibilityText.contains("不到 1 小时"))
        XCTAssertTrue(DeviceRuntime.reference(for: fixture(), percent: 78).accessibilityText.contains("6 至 21 周"))
    }

    func testPartChargingDoesNotSuppressOtherEarAndCaseCannotSetListeningTime() async throws {
        let tracker = BatteryRuntimeStore(defaults: RuntimeDefaults(), now: start)
        var row = fixture(.bluetooth,"Headset")
        row.airPodsFamily = .pro; row.charging = true; row.percent = 2
        func feed(_ l: Int?, _ r: Int?, leftCharging: Bool?, rightCharging: Bool?) -> DeviceRuntime? {
            row.earbuds = .init(left:l,right:r,caseLevel:2,leftCharging:leftCharging,rightCharging:rightCharging,caseCharging:true)
            tracker.update([row],source:.apple,maxGap:360,deleted:[:],now:start)
            return tracker.result(for:row,source:.apple,now:start)
        }
        let both = try XCTUnwrap(feed(80,60,leftCharging:false,rightCharging:false))
        XCTAssertEqual(both.label, "2–6 h")
        XCTAssertTrue(both.detail.contains("双耳"))
        let right = try XCTUnwrap(feed(80,60,leftCharging:true,rightCharging:false))
        XCTAssertEqual(right.label, "2–6 h")
        XCTAssertTrue(right.accessibilityText.contains("右耳"))
        XCTAssertEqual(feed(80,nil,leftCharging:false,rightCharging:nil)?.part,"左耳")
        XCTAssertNil(feed(nil,nil,leftCharging:nil,rightCharging:nil))
        XCTAssertNil(feed(80,60,leftCharging:true,rightCharging:true))
        row.connected = false; row.viaAdvertisement = true
        XCTAssertNil(feed(80,60,leftCharging:false,rightCharging:false))
    }

    func testLegacyFlatPeriodMigrationAndExpiry() async throws {
        let defaults = RuntimeDefaults()
        let key: [String:Any] = ["source":"ble","id":"isolated","part":"device"]
        let pending = ["drop":0,"seconds":15*3600,"falls":0]
        let record: [String:Any] = ["updated":start,"summary":["recent":[],"pending":pending] as [String:Any]]
        defaults.storage[BatteryRuntimeStore.legacyKey] = try PropertyListSerialization.data(
            fromPropertyList:["algorithmVersion":1,"records":[key,record]],format:.binary,options:0)
        let tracker = BatteryRuntimeStore(defaults:defaults,now:start)
        XCTAssertNil(defaults.storage[BatteryRuntimeStore.legacyKey])
        XCTAssertNotNil(defaults.storage[BatteryRuntimeStore.storageKey])
        let row = fixture()
        tracker.update([row],source:.ble,maxGap:180,deleted:[:],now:start)
        let reading = try XCTUnwrap(tracker.result(for:row,source:.ble,now:start))
        XCTAssertEqual(reading.label,"6–21 周")
        XCTAssertEqual(reading.observation?.seconds,15*3600)
        XCTAssertEqual(reading.observation?.drop,0)
        _ = BatteryRuntimeStore(defaults:defaults,now:start.addingTimeInterval(31*86400))
        XCTAssertNil(defaults.storage[BatteryRuntimeStore.storageKey])
    }

    func testStorageAndCheckpointBudgetForMonthOfMinuteReadings() async throws {
        let defaults = RuntimeDefaults(), tracker = BatteryRuntimeStore(defaults:defaults,now:start)
        var row = fixture()
        for m in 0...30*1440 {
            let now = start.addingTimeInterval(Double(m*60))
            row.updated = now; row.percent = 90 - m/(3*1440)
            tracker.update([row],source:.ble,maxGap:180,deleted:[:],now:now)
        }
        tracker.flush()
        let data = try XCTUnwrap(defaults.storage[BatteryRuntimeStore.storageKey])
        XCTAssertLessThanOrEqual(defaults.writes,121)
        XCTAssertLessThan(data.count,12*1024)
        print("30 days, 43,201 one-minute readings: \(data.count) bytes, \(defaults.writes) archive writes")
    }

    func testAnotherDeviceCheckpointExpiresDormantBuckets() async throws {
        let defaults = RuntimeDefaults()
        let tracker = BatteryRuntimeStore(defaults: defaults, now: start)
        var row = fixture()
        for h in [0, 1, 24, 25] {
            let now = start.addingTimeInterval(Double(h) * 3600)
            row.updated = now
            tracker.update([row], source: .ble, maxGap: 3601, deleted: [:], now: now)
        }
        // The device is still within retention, but its first day has aged out.
        let now = start.addingTimeInterval(30 * 86400)
        tracker.update([], source: .receiver, maxGap: 3601, deleted: [:], now: now)
        let restored = BatteryRuntimeStore(defaults: defaults, now: now)
        row.updated = now
        restored.update([row], source: .ble, maxGap: 3601, deleted: [:], now: now)
        let observation = try XCTUnwrap(restored.result(for: row, source: .ble, now: now)?.observation)
        XCTAssertEqual(observation.seconds, 3600)
        let data = try XCTUnwrap(defaults.storage[BatteryRuntimeStore.storageKey])
        let archive = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let records = try XCTUnwrap(archive["records"] as? [Any])
        let record = try XCTUnwrap(records.last as? [String: Any])
        let summary = try XCTUnwrap(record["summary"] as? [String: Any])
        XCTAssertEqual((summary["buckets"] as? [[String: Any]])?.count, 1)
    }

    func testUnknownCategoryLearnsFromItsOwnReadingsAndAudioAliasesHaveAReference() async {
        let tracker = BatteryRuntimeStore(defaults: RuntimeDefaults(), now: start)
        var row = fixture(.bluetooth, "Accessory")
        tracker.update([row], source: .ble, maxGap: 3601, deleted: [:], now: start)
        XCTAssertNil(tracker.result(for: row, source: .ble, now: start)?.label)
        XCTAssertEqual(tracker.result(for: row, source: .ble, now: start)?.detail, "等待本机放电读数。")
        row.percent = 77
        row.updated = start.addingTimeInterval(3600)
        tracker.update([row], source: .ble, maxGap: 3601, deleted: [:], now: row.updated!)
        XCTAssertEqual(tracker.result(for: row, source: .ble, now: row.updated!)?.projection.isEarly, true)
        for alias in ["Headphones", "Audio", "Headset"] {
            XCTAssertEqual(DeviceRuntime.reference(for: fixture(.bluetooth, alias), percent: 50).label, "2–20 h")
        }
    }

    func testIdentityBoundAndReceiverReplacement() async throws {
        let defaults = RuntimeDefaults(), tracker = BatteryRuntimeStore(defaults:defaults,now:start)
        var rows = (0..<70).map { fixture(.wireless,"Mouse",id:"slot-\($0)") }
        tracker.update(rows,source:.receiver,maxGap:3601,deleted:[:],now:start)
        for i in rows.indices { rows[i].percent = 77; rows[i].updated = start.addingTimeInterval(3600) }
        tracker.update(rows,source:.receiver,maxGap:3601,deleted:[:],now:start.addingTimeInterval(3600))
        tracker.flush()
        let data = try XCTUnwrap(defaults.storage[BatteryRuntimeStore.storageKey])
        let archive = try XCTUnwrap(PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any])
        let records = try XCTUnwrap(archive["records"] as? [Any])
        XCTAssertLessThanOrEqual(records.count/2,BatteryRuntimeStore.maximumBatteries)
        var mouse = rows[0]
        mouse.name = "Other product"; mouse.percent = 60; mouse.updated = start.addingTimeInterval(7200)
        tracker.update([mouse],source:.receiver,maxGap:3601,deleted:[:],now:mouse.updated!)
        XCTAssertEqual(tracker.result(for:mouse,source:.receiver)?.label, "18–150 h")
    }
}

private extension DeviceRuntime.Projection {
    var isEarly: Bool {
        if case .range(_, .early) = self { return true }
        return false
    }
}
