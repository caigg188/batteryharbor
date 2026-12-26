import XCTest
@testable import BatteryHarborCore

/// Golden frames captured from a Baseus Bowie MC2 over its vendor notify channel.
final class BaseusProtocolTests: XCTestCase {
    private func data(_ hex: String) -> Data {
        let bytes = hex.split(separator: " ").compactMap { UInt8($0, radix: 16) }
        return Data(bytes)
    }

    func testDecodesBudBatteryFrame() throws {
        let frame = try XCTUnwrap(BaseusWire.decode(
            data("78 9c 00 0e 02 01 05 02 28 00 64 01 bc 40")))
        XCTAssertEqual(BaseusCommand.budBattery, frame.command)
        XCTAssertEqual([0x28, 0x00, 0x64, 0x01], frame.payload)

        var reading = BaseusBatteryReading()
        XCTAssertTrue(BaseusBatteryParser.apply(frame, to: &reading))
        XCTAssertEqual(40, reading.left)
        XCTAssertEqual(100, reading.right)
        XCTAssertNil(reading.caseLevel)
        XCTAssertEqual(100, reading.headline)
    }

    func testDecodesCaseBatteryFrame() throws {
        let frame = try XCTUnwrap(BaseusWire.decode(
            data("78 9c 00 0c 02 01 03 27 50 00 ad 76")))
        XCTAssertEqual(BaseusCommand.caseBattery, frame.command)

        var reading = BaseusBatteryReading()
        XCTAssertTrue(BaseusBatteryParser.apply(frame, to: &reading))
        XCTAssertEqual(80, reading.caseLevel)
        XCTAssertEqual(false, reading.caseCharging)
    }

    func testIgnoresNonBatteryFrames() throws {
        let frame = try XCTUnwrap(BaseusWire.decode(
            data("78 9c 00 0b 02 01 02 30 00 4c cd")))
        var reading = BaseusBatteryReading()
        XCTAssertFalse(BaseusBatteryParser.apply(frame, to: &reading))
        XCTAssertEqual(BaseusBatteryReading(), reading)
    }

    func testBudFrameKeepsExistingCaseReading() {
        var reading = BaseusBatteryReading(caseLevel: 80, caseCharging: false)
        let frame = BaseusFrame(command: BaseusCommand.budBattery, payload: [0x64, 0x00, 0x00, 0x01])
        XCTAssertTrue(BaseusBatteryParser.apply(frame, to: &reading))
        XCTAssertEqual(100, reading.left)
        XCTAssertEqual(0, reading.right)
        XCTAssertEqual(80, reading.caseLevel)
        XCTAssertEqual(100, reading.headline)
    }

    func testRejectsBudFrameWithUnexpectedMarkers() {
        var reading = BaseusBatteryReading()
        let frame = BaseusFrame(command: BaseusCommand.budBattery, payload: [0x64, 0x01, 0x00, 0x00])
        XCTAssertFalse(BaseusBatteryParser.apply(frame, to: &reading))
        XCTAssertEqual(BaseusBatteryReading(), reading)
    }

    func testReadQueryMatchesCapturedBytes() {
        let query = BaseusWire.readQuery(BaseusCommand.budBattery)
        XCTAssertEqual("78 9c 00 0a 02 01 01 02 a8 52", query.map { String(format: "%02x", $0) }.joined(separator: " "))
    }

    func testRejectsCorruptChecksum() {
        XCTAssertNil(BaseusWire.decode(data("78 9c 00 0e 02 01 05 02 28 00 64 01 bc 41")))
    }

    func testRejectsLengthMismatch() {
        XCTAssertNil(BaseusWire.decode(data("78 9c 00 0f 02 01 05 02 28 00 64 01 bc 40")))
    }

    func testRejectsPlainVariant() {
        XCTAssertNil(BaseusWire.decode(Data([0xAA, 0x02, 0x64, 0x00, 0x64, 0x01])))
    }

    func testMatchesAdvertisementWithoutVendorPrefix() {
        XCTAssertTrue(BaseusName.matches("Baseus Bowie MC2", "Bowie MC2"))
        XCTAssertTrue(BaseusName.matches("  baseus   bowie mc2 ", "Baseus Bowie MC2"))
        XCTAssertTrue(BaseusName.matches("Baseus Bass BP1 Pro", "Bass BP1 Pro"))
        XCTAssertFalse(BaseusName.matches("Baseus Bowie MC2", "Baseus Bowie MC1"))
        XCTAssertFalse(BaseusName.matches("Bass BP1", "BP1"))
        XCTAssertFalse(BaseusName.matches("", "Bowie MC2"))
    }
}
