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
}