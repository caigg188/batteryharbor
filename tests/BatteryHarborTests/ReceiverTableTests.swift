import XCTest
@testable import BatteryHarborCore

/// The receiver table decides which HID interfaces the engine is allowed to talk to. A wrong
/// match means opening (and querying) a device that belongs to someone else, so the transport
/// and collection checks are pinned here with synthetic devices instead of hardware.
final class ReceiverTableTests: XCTestCase {
    private func device(vendor: UInt16, product: UInt16, name: String?, transport: String = "USB",
                        page: UInt16, usage: UInt16, location: UInt32 = 0x00110000,
                        interface: Int? = 1, descriptor: Data = Data()) -> HIDDeviceInfo {
        HIDDeviceInfo(vendorID: vendor, productID: product, product: name, transport: transport,
                      usagePage: page, usage: usage, locationID: location,
                      interfaceNumber: interface, reportDescriptor: descriptor)
    }

    func testLogitechReceiverMatchesOnlyOverUSB() {
        let receiver = device(vendor: 0x046d, product: 0xc547, name: "USB Receiver",
                              page: 0xff00, usage: 1)
        XCTAssertEqual(ReceiverTable.kind(for: receiver), .logitech)

        // The same peripheral reached over Bluetooth is not a receiver: nothing to query.
        var bluetooth = receiver
        bluetooth.transport = "Bluetooth Low Energy"
        XCTAssertEqual(ReceiverTable.kind(for: bluetooth), .none)
    }

    func testWiredLogitechMouseIsNotAReceiver() {
        let wired = device(vendor: 0x046d, product: 0xc094, name: "PRO X Superlight",
                           page: 1, usage: 2, interface: 0)
        XCTAssertEqual(ReceiverTable.kind(for: wired), .none)
    }

    func testKeychronLinkDongle() {
        let link = device(vendor: 0x3434, product: 0xd030, name: "Keychron Link",
                          page: 0xff60, usage: 0x61, interface: 1)
        XCTAssertEqual(ReceiverTable.kind(for: link), .keychronLink)
    }

    func testPhysicalIDIgnoresTheInterfaceNumber() {
        // One receiver exposes several interfaces at the same location; the engine has to treat
        // them as one device or it would open the dongle once per interface.
        let first = device(vendor: 0x046d, product: 0xc547, name: "USB Receiver",
                           page: 0xff00, usage: 1, interface: 1)
        var second = first
        second.interfaceNumber = 2
        XCTAssertEqual(first.physicalID, second.physicalID)

        var elsewhere = first
        elsewhere.locationID = 0x00220000
        XCTAssertNotEqual(first.physicalID, elsewhere.physicalID)
    }

    /// Vendor collection with a 6-byte output report 0x10 — the HID++ short channel.
    private var hidppShortDescriptor: Data {
        Data([0x06, 0x00, 0xff,   // Usage Page (vendor 0xFF00)
              0x09, 0x01,         // Usage (1)
              0xa1, 0x01,         // Collection (Application)
              0x85, 0x10,         //   Report ID (16)
              0x75, 0x08,         //   Report Size (8)
              0x95, 0x06,         //   Report Count (6)
              0x09, 0x01,         //   Usage (1)
              0x91, 0x02,         //   Output (Data,Var,Abs) → 6 bytes
              0xc0])              // End Collection
    }

    /// Unifying / Bolt receivers may report no product string at all. Their well-known IDs are
    /// accepted only when the HID++ collection is really there.
    func testKnownLogitechReceiverIDsNeedTheHidppCollection() {
        let bolt = device(vendor: 0x046d, product: 0xc548, name: nil,
                          page: 0xff00, usage: 1, descriptor: hidppShortDescriptor)
        XCTAssertEqual(ReceiverTable.kind(for: bolt), .logitech)

        let unifying = device(vendor: 0x046d, product: 0xc52b, name: "USB Receiver",
                              page: 0xff00, usage: 1, descriptor: hidppShortDescriptor)
        XCTAssertEqual(ReceiverTable.kind(for: unifying), .logitech)

        var noHidpp = bolt
        noHidpp.reportDescriptor = Data()
        XCTAssertEqual(ReceiverTable.kind(for: noHidpp), .none,
                       "a Bolt PID without the HID++ collection must not be opened")

        var wrongPage = bolt
        wrongPage.usagePage = 0x0001
        XCTAssertEqual(ReceiverTable.kind(for: wrongPage), .none)
    }

    /// An unrecognised dongle is surfaced as a row (so users can report it) but never matched,
    /// which means the engine will not open or query it.
    func testUnrecognisedDongleIsFlaggedButNotMatched() {
        let dongle = device(vendor: 0x1234, product: 0x5678, name: "Wireless Dongle",
                            page: 0xff00, usage: 1, descriptor: hidppShortDescriptor)
        XCTAssertEqual(ReceiverTable.kind(for: dongle), .none)
        XCTAssertTrue(ReceiverTable.looksLikeReceiver(dongle))

        var hub = dongle
        hub.product = "USB2 Hub"
        hub.usagePage = 0x0001
        XCTAssertFalse(ReceiverTable.looksLikeReceiver(hub), "a hub is not a battery receiver")

        var consumer = dongle
        consumer.product = "Wireless Dongle"
        consumer.usagePage = 0x000c
        XCTAssertFalse(ReceiverTable.looksLikeReceiver(consumer), "only vendor collections are considered")
    }

    /// A vendor dongle nobody has mapped still gets read when its descriptor declares a
    /// standard battery usage — that is the difference between "unsupported" and "works".
    func testStandardBatteryFieldMakesAnUnknownDongleReadable() {
        let descriptor = Data([
            0x06, 0x06, 0x00, 0x09, 0x20, 0xA1, 0x01,
            0x85, 0x0B, 0x75, 0x08, 0x95, 0x01, 0x15, 0x00,
            0x26, 0x64, 0x00, 0x09, 0x20, 0xB1, 0x02, 0xC0,
        ])
        let dongle = device(vendor: 0x1234, product: 0x5678, name: "Wireless Dongle",
                            page: 0xff00, usage: 1, descriptor: descriptor)
        let profile = ReceiverTable.profile(for: dongle)
        XCTAssertEqual(profile?.kind, .standardHID)
        XCTAssertEqual(profile?.standard?.reportID, 0x0B)
        XCTAssertEqual(profile?.standard?.logicalMax, 100)
    }

    /// Without a declared battery usage the dongle stays unknown: we never guess a level
    /// out of an arbitrary vendor report.
    func testUnknownDongleWithoutBatteryUsageStaysUnsupported() {
        let dongle = device(vendor: 0x1234, product: 0x5678, name: "Wireless Dongle",
                            page: 0xff00, usage: 1, descriptor: hidppShortDescriptor)
        XCTAssertEqual(ReceiverTable.kind(for: dongle), .none)
        XCTAssertTrue(ReceiverTable.looksLikeReceiver(dongle), "still surfaced as a placeholder row")
    }
}