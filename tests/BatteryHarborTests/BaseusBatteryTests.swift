import XCTest
@testable import BatteryHarbor
@testable import BatteryHarborCore

final class BaseusLinkTests: XCTestCase {
    private let first = UUID()
    private let other = UUID()
    private let now = Date(timeIntervalSince1970: 1234)
    // Original MC2 notification captures from PR #6.
    private let buds = Data([0x78, 0x9c, 0, 14, 2, 1, 5, 2, 40, 0, 100, 1, 0xbc, 0x40])
    private let box = Data([0x78, 0x9c, 0, 12, 2, 1, 3, 0x27, 80, 0, 0xad, 0x76])

    func testFullDiscoveryWindowDistinguishesDuplicatesFromTwoDevices() {
        var scan = BaseusDiscovery()
        scan.record(other, localName: "Bowie MC1", cachedName: "Baseus Bowie MC2")
        scan.record(other, localName: "Baseus Bass BP1 Pro", cachedName: nil)
        scan.record(other, localName: nil, cachedName: nil)
        XCTAssertNil(scan.unique)
        scan.record(first, localName: "Bowie MC2", cachedName: nil)
        scan.record(first, localName: nil, cachedName: "Baseus Bowie MC2")
        XCTAssertEqual(scan.unique, first)
        scan.record(other, localName: "Baseus  Bowie MC2", cachedName: nil)
        XCTAssertNil(scan.unique)
    }

    func testOnlyCurrentPeerAndValidBudReportEnableManualQuery() {
        var link = BaseusSession(id: first)
        XCTAssertFalse(link.receive(buds, from: other, at: now))
        XCTAssertFalse(link.receive(Data([0xaa, 2, 40, 0, 100, 1]), from: first, at: now))
        XCTAssertFalse(link.receive(BaseusWire.readQuery(2), from: first, at: now))
        XCTAssertTrue(link.receive(box, from: first, at: now))
        XCTAssertFalse(link.mayQuery(first))
        XCTAssertTrue(link.receive(buds, from: first, at: now))
        XCTAssertTrue(link.mayQuery(first))
        XCTAssertFalse(link.mayQuery(other))
        let reconnected = BaseusSession(id: first)
        XCTAssertFalse(reconnected.mayQuery(first))
        XCTAssertEqual(reconnected.reading, BaseusBatteryReading())
    }

    func testCaseCannotMakeExpiredEarsCurrent() {
        var session = BaseusSession(id: first)
        let later = now.addingTimeInterval(BaseusBatteryReading.staleAfter + 1)
        XCTAssertTrue(session.receive(buds, from: first, at: now))
        XCTAssertTrue(session.receive(box, from: first, at: later))
        let sample = session.reading.current(at: later)
        XCTAssertNil(sample.headline)
        XCTAssertNil(sample.budsUpdated)
        XCTAssertEqual(sample.caseLevel, 80)
        XCTAssertEqual(sample.caseCharging, false)
    }

    func testBudsCannotReviveExpiredCaseOrChargingFlag() {
        var session = BaseusSession(id: first)
        let later = now.addingTimeInterval(BaseusBatteryReading.staleAfter + 1)
        XCTAssertTrue(session.receive(box, from: first, at: now))
        XCTAssertTrue(session.receive(buds, from: first, at: later))
        let sample = session.reading.current(at: later)
        XCTAssertNil(sample.caseLevel)
        XCTAssertNil(sample.caseCharging)
        XCTAssertEqual(sample.headline, 100)
        XCTAssertNil(session.reading.current(at: now).headline)
    }

    func testFixedHeaderAndKindCheckedEvenWhenChecksumIsValid() {
        for position in [4, 5] {
            var bytes = Array(buds.dropLast(2))
            bytes[position] = 0xff
            let crc = BaseusWire.checksum(bytes)
            XCTAssertNil(BaseusWire.decode(Data(bytes + [UInt8(crc >> 8), UInt8(crc & 255)])))
        }
    }

    func testMalformedPayloadsNeverRenewSamples() {
        var reading = BaseusBatteryReading()
        for fields: [UInt8] in [[40, 0, 100], [101, 0, 1, 1], [1, 0, 255, 1], [40, 0, 100, 1, 0]] {
            XCTAssertFalse(BaseusBatteryParser.apply(.init(command: 2, payload: fields), to: &reading))
        }
        for fields: [UInt8] in [[80], [80, 0, 1], [80, 2], [255, 1]] {
            XCTAssertFalse(BaseusBatteryParser.apply(.init(command: 0x27, payload: fields), to: &reading))
        }
        XCTAssertEqual(reading, BaseusBatteryReading())
    }
}

@MainActor
final class BaseusIntegrationTests: XCTestCase {
    private let mc2 = "Baseus Bowie MC2"
    private let address = "02:00:00:00:00:01"
    private let now = Date(timeIntervalSince1970: 100)

    private func snapshot(connected: [String], offline: [String] = [],
                          type: String = "Headset") throws -> AppleBatteryScanner.Snapshot {
        func entries(_ addresses: [String]) -> [[String: [String: String]]] {
            addresses.map { [mc2: ["device_minorType": type, "device_address": $0]] }
        }
        let json = try JSONSerialization.data(withJSONObject: [
            "SPBluetoothDataType": [["device_connected": entries(connected),
                                     "device_not_connected": entries(offline)]]
        ])
        let battery = try XCTUnwrap(SystemAccessoryBattery([
            "Name": mc2, "Type": "Accessory Source", "Current Capacity": 90, "Max Capacity": 100
        ]))
        return AppleBatteryScanner.parseSnapshot(json, at: now) { [battery] }
    }

    private func live() throws -> UIDevice {
        try XCTUnwrap(snapshot(connected: [address]).devices.first)
    }

    func testConnectedUniqueHeadsetAndValidAddressAreRequired() throws {
        let system = try snapshot(connected: [address])
        let offline = try snapshot(connected: [], offline: [address])
        XCTAssertEqual(system.baseus.connected, address)
        XCTAssertEqual(offline.baseus.paired, [address])
        XCTAssertNil(offline.baseus.connected)
        XCTAssertNil(try snapshot(connected: [""]).baseus.connected)
        XCTAssertNil(try snapshot(connected: [address], type: "Keyboard").baseus.connected)
        XCTAssertNil(try snapshot(connected: [address, "02:00:00:00:00:02"]).baseus.connected)
        XCTAssertNil(try snapshot(connected: [address, ""]).baseus.connected)
        XCTAssertNil(try snapshot(connected: []).baseus.connected)
        var aliases = system.baseus
        aliases.record(name: "Bowie MC2", address: "02:00:00:00:00:02", online: true)
        XCTAssertNil(aliases.connected)
    }

    func testDifferentAddressOrExistingComponentsAreNeverAdopted() throws {
        let profile = try snapshot(connected: [address]).baseus
        var row = try live()
        row.id = "apple:02:00:00:00:00:02"
        XCTAssertNil(profile.index(in: [row]))
        row = try live()
        row.earbuds = EarbudLevels(left: 10, right: 20)
        XCTAssertNil(profile.index(in: [row]))
        XCTAssertNil(profile.index(in: []))
    }

    func testTwoLiveSameNamedBLERowsStaySeparate() throws {
        let snapshot = try snapshot(connected: [address])
        var one = try live()
        one.viaAccessoryPower = false
        one.id = "bt:one"
        var two = one
        two.id = "bt:two"
        two.percent = 27
        let result = DeviceStore.mergeBluetoothDevices(ble: [one, two], system: snapshot.devices)
        XCTAssertEqual(result, [one, two])
        XCTAssertNil(snapshot.baseus.index(in: result))
    }

    func testNoSampleDisconnectCaseOnlyAndExpiryKeepSystemAndStandardBLE() throws {
        let system = try live()
        var ble = system
        ble.viaAccessoryPower = false
        ble.id = "bt:known"
        ble.percent = 72
        var box = BaseusBatteryReading()
        XCTAssertTrue(BaseusBatteryParser.apply(.init(command: 0x27, payload: [65, 1]), to: &box, at: now))
        var previous = box
        XCTAssertTrue(BaseusBatteryParser.apply(.init(command: 2, payload: [41, 0, 39, 1]), to: &previous, at: now))
        let expired = previous.current(at: now.addingTimeInterval(BaseusBatteryReading.staleAfter + 1))
        let idle = BaseusBattery(defaults: try isolatedDefaults())
        for base in [system, ble] {
            let source = DeviceStore.mergeBluetoothDevices(ble: base.id == ble.id ? [ble] : [], system: [system])
            var row = try XCTUnwrap(source.first)
            XCTAssertEqual(row.currentBatteryPercent, base.id == ble.id ? 72 : 90)
            for missing in [nil, idle.current(for: address, at: now), .init(), box, expired] {
                row.applyBaseus(missing)
                XCTAssertEqual(row, base)
                XCTAssertNil(row.earbudComponents)
            }
        }
    }

    func testCapturedFramesKeepSystemAndBLEPreferenceKeysAndNames() throws {
        let snapshot = try snapshot(connected: [address])
        var ble = try live()
        ble.id = "bt:known"
        ble.viaAccessoryPower = false
        ble.percent = 72
        let id = UUID()
        var link = BaseusSession(id: id)
        XCTAssertTrue(link.receive(Data([0x78, 0x9c, 0, 12, 2, 1, 3, 0x27, 80, 0, 0xad, 0x76]), from: id, at: now))
        XCTAssertTrue(link.receive(Data([0x78, 0x9c, 0, 14, 2, 1, 5, 2, 40, 0, 100, 1, 0xbc, 0x40]), from: id, at: now))
        for inputs in [[], [ble]] {
            var rows = DeviceStore.mergeBluetoothDevices(ble: inputs, system: snapshot.devices)
            let index = try XCTUnwrap(snapshot.baseus.index(in: rows))
            rows[index].applyBaseus(link.reading.current(at: now))
            XCTAssertEqual(rows.map(\.id), [inputs.isEmpty ? "apple:" + address : ble.id])
            XCTAssertEqual(rows[index].name, mc2)
            XCTAssertEqual(rows[index].currentBatteryPercent, 100)
            XCTAssertEqual(rows[index].earbudComponents?.levels,
                           EarbudLevels(left: 40, right: 100, caseLevel: 80, caseCharging: false, caseUpdated: now))
            XCTAssertFalse(rows[index].runtimeEligible)
        }
    }

    private func isolatedDefaults() throws -> UserDefaults {
        let suite = "BaseusTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testNoAutomaticScanOrConnectionWithoutUserSelection() throws {
        let monitor = BaseusBattery(defaults: try isolatedDefaults())
        monitor.update(address: address, paired: [address])
        XCTAssertEqual(monitor.state, .idle)
        monitor.confirm(UUID(), for: address)
        monitor.refresh()
        XCTAssertFalse(monitor.enabled)
        XCTAssertEqual(monitor.state, .idle)
        monitor.update(address: address, paired: [])
        XCTAssertNil(monitor.address)
        XCTAssertNil(monitor.current(for: address, at: now))
    }

    func testOfflinePreservesBindingAndUnpairOrForgetClearsIt() throws {
        let defaults = try isolatedDefaults()
        let key = "BaseusMC2Bindings"
        let record = [address: UUID().uuidString]
        defaults.set(record, forKey: key)
        let monitor = BaseusBattery(defaults: defaults)
        monitor.update(address: nil, paired: [address])
        monitor.update(address: nil, paired: nil)
        XCTAssertEqual(defaults.dictionary(forKey: key) as? [String: String], record)
        monitor.update(address: nil, paired: [])
        XCTAssertEqual(defaults.dictionary(forKey: key)?.count, 0)
        defaults.set(record, forKey: key)
        BaseusBattery(defaults: defaults).forget(address)
        XCTAssertEqual(defaults.dictionary(forKey: key)?.count, 0)
    }
}
