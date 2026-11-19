import XCTest
@testable import BatteryHarborCore

final class AppearancePreferencesTests: XCTestCase {
    private var oldPreset = ""
    private var oldHex: UInt32?
    private var oldLayout = ""

    override func setUp() {
        super.setUp()
        oldPreset = Preferences.themePreset
        oldHex = Preferences.themeCustomHex
        oldLayout = Preferences.deviceLayout
    }

    override func tearDown() {
        Preferences.themePreset = oldPreset
        Preferences.themeCustomHex = oldHex
        Preferences.deviceLayout = oldLayout
        super.tearDown()
    }

    func testAppearancePreferencesRoundTrip() {
        Preferences.themePreset = "lagoon"
        XCTAssertEqual(Preferences.themePreset, "lagoon")

        Preferences.themeCustomHex = 0x12AB34
        XCTAssertEqual(Preferences.themeCustomHex, 0x12AB34)

        Preferences.themeCustomHex = nil
        XCTAssertNil(Preferences.themeCustomHex)

        Preferences.deviceLayout = "cards"
        XCTAssertEqual(Preferences.deviceLayout, "cards")
    }

    func testUnknownStoredValuesAreReadBackVerbatim() {
        // The app validates and falls back to defaults; Preferences only stores strings.
        Preferences.themePreset = "not-a-theme"
        XCTAssertEqual(Preferences.themePreset, "not-a-theme")
        Preferences.deviceLayout = "not-a-layout"
        XCTAssertEqual(Preferences.deviceLayout, "not-a-layout")
    }
}
