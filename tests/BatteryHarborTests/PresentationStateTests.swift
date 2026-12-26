import Combine
import XCTest
@testable import BatteryHarbor

final class PresentationStateTests: XCTestCase {
    func testInterfaceMaterialRespectsSystemAvailabilityAndAccessibility() {
        XCTAssertEqual(HarborSurfaceMaterial(preference: .system, reduceTransparency: false,
                                             supportsLiquidGlass: true), .liquidGlass)
        XCTAssertEqual(HarborSurfaceMaterial(preference: .system, reduceTransparency: false,
                                             supportsLiquidGlass: false), .classic)
        XCTAssertEqual(HarborSurfaceMaterial(preference: .system, reduceTransparency: true,
                                             supportsLiquidGlass: true), .solid)
        XCTAssertEqual(HarborSurfaceMaterial(preference: .system, reduceTransparency: true,
                                             supportsLiquidGlass: false), .solid)
        XCTAssertEqual(HarborSurfaceMaterial(preference: .solid, reduceTransparency: false,
                                             supportsLiquidGlass: true), .solid)
        XCTAssertEqual(HarborSurfaceMaterial(preference: .solid, reduceTransparency: false,
                                             supportsLiquidGlass: false), .solid)
    }

    func testNavigationPublishesOneRoutePerSelection() async {
        await MainActor.run {
            let router = AppRouter()
            var routes: [MainRoute] = []
            let observation = router.$route.dropFirst().sink { routes.append($0) }
            defer { observation.cancel() }

            router.select(.devices, group: .wireless)
            router.select(.devices, group: .wireless)
            router.select(.devices, group: .bluetooth)
            router.select(.general)

            XCTAssertEqual(routes, [MainRoute(section: .devices, group: .wireless),
                                    MainRoute(section: .devices, group: .bluetooth),
                                    MainRoute(section: .general)])
        }
    }

    func testPanelChargesOneHeadingPerGroupAndOnlyScrollsAtTheHeightLimit() async {
        await MainActor.run {
            let store = DeviceStore(demo: .full)
            let full = PanelMetrics(store: store).height
            XCTAssertEqual(full, 520, "Five receivers, one Bluetooth device and one display fit without scrolling")

            let device = store.wireless.removeLast()
            XCTAssertEqual(PanelMetrics(store: store).height, full - PanelMetrics.rowHeight)

            store.bluetooth.removeAll()
            let group = PanelMetrics.sectionGap + PanelMetrics.sectionLabel + PanelMetrics.labelGap
            let reduced = full - 2 * PanelMetrics.rowHeight - group
            XCTAssertEqual(PanelMetrics(store: store).height, reduced)

            store.needsReadAuthorization = true
            XCTAssertEqual(PanelMetrics(store: store).height,
                           reduced + PanelMetrics.sectionGap + PanelMetrics.permissionHeight)
            for index in 0..<5 {
                var extra = device
                extra.id = "preview-\(index)"
                store.wireless.append(extra)
            }
            XCTAssertEqual(PanelMetrics(store: store).height, PanelMetrics.maxHeight)
        }
    }

    func testOnlyOnlineRevealDoesNotChangeTheSavedScope() async {
        await MainActor.run {
            let store = DeviceStore(demo: .offlinePanel)
            let initial = PanelMetrics(store: store)
            XCTAssertTrue(initial.isEmpty)
            XCTAssertEqual(initial.onlineCount, 0)
            XCTAssertEqual(initial.totalCount, 3)
            XCTAssertEqual(initial.hiddenCount, 3)
            XCTAssertNil(store.batteryCoverage.average)
            XCTAssertFalse(initial.includesUnconfirmedRecords)

            store.setPanelOfflineRecordsVisible(true)
            let revealed = PanelMetrics(store: store)
            XCTAssertFalse(revealed.isEmpty)
            XCTAssertEqual(revealed.onlineCount, initial.onlineCount)
            XCTAssertEqual(revealed.totalCount, initial.totalCount)
            XCTAssertNotEqual(revealed.height, initial.height)
            XCTAssertEqual(store.panelScope, .online)

            store.setPanelOfflineRecordsVisible(false)
            XCTAssertEqual(store.effectivePanelScope, .online)
            XCTAssertTrue(PanelMetrics(store: store).isEmpty)
        }
    }

    func testDisplayAndHistoricalLowLevelsDoNotEnterTheBatteryCoverage() async {
        await MainActor.run {
            let store = DeviceStore(demo: .partial)
            XCTAssertEqual(store.all.count, 3)
            let coverage = store.batteryCoverage
            XCTAssertEqual(coverage.deviceCount, 2)
            XCTAssertEqual(coverage.readingCount, 1)
            XCTAssertEqual(coverage.lowest, 81)
            XCTAssertEqual(coverage.average, 81)
            XCTAssertEqual(coverage.lowCount, 0)
            XCTAssertTrue(coverage.isPartial)
            XCTAssertTrue(PanelMetrics(store: store).includesUnconfirmedRecords)
            let record = store.wireless.last!
            XCTAssertFalse(DeviceOrder.isOnline(record))
            XCTAssertNil(record.currentBatteryPercent)
            XCTAssertEqual(record.percent, 12)
            XCTAssertEqual(DeviceOrder.offlineState(record)?.status, "接收器在位 · 外设状态未确认")
        }
    }

    func testDisplayWithNoDDCIsConnectedAndDoesNotAskForAccessibility() async {
        await MainActor.run {
            let store = DeviceStore(demo: .ddcPanel)
            let unavailable = store.displays[0]
            let partial = store.displays[1]
            XCTAssertTrue(DeviceOrder.isOnline(unavailable))
            XCTAssertEqual(unavailable.ddcStatus, "已连接 · DDC 不可用")
            XCTAssertNil(unavailable.brightness)
            XCTAssertNil(unavailable.volume)
            XCTAssertTrue(partial.brightnessEnabled)
            XCTAssertFalse(partial.volumeEnabled)
            XCTAssertFalse(store.needsShortcutAuthorization)
            XCTAssertEqual(PanelMetrics(store: store).onlineCount, 3)
        }
    }
}
