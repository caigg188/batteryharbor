import AppKit
import BatteryHarborCore
import XCTest
@testable import BatteryHarbor

/// Regression guard for issue #4: ambient motion must stay on Core Animation layers instead
/// of SwiftUI's `repeatForever`, which rebuilt the whole hosting view's display list every
/// frame. The CPU side is checked by `scripts/perf_window_cpu.sh`; these assertions keep the
/// layer wiring itself honest on every `swift test` run.
@MainActor
final class AmbientAnimationTests: XCTestCase {
    func testWatchBarsAnimateAllFourLayersOnlyWhenRequested() {
        let view = HarborWatchBarsHostView(frame: NSRect(x: 0, y: 0, width: 14, height: 11))
        view.layout()
        XCTAssertEqual(view.activeAnimationCount, 0)

        view.setAnimating(true)
        XCTAssertEqual(view.activeAnimationCount, 4)

        view.setAnimating(false)
        XCTAssertEqual(view.activeAnimationCount, 0)
    }

    func testSweepRequiresCurrentChargingAndAnUnfinishedFill() {
        let active = HarborLevelBar(percent: 68, charge: .charging)
        XCTAssertTrue(active.showsSweep(visible: true, reduceMotion: false, offscreen: false))
        XCTAssertFalse(active.showsSweep(visible: false, reduceMotion: false, offscreen: false))
        XCTAssertFalse(active.showsSweep(visible: true, reduceMotion: true, offscreen: false))
        XCTAssertFalse(active.showsSweep(visible: true, reduceMotion: false, offscreen: true))
        for percent in [nil, 0, 100, 101] as [Int?] {
            let bar = HarborLevelBar(percent: percent, charge: .charging)
            XCTAssertFalse(bar.showsSweep(visible: true, reduceMotion: false, offscreen: false))
        }
        for state in [nil, .full, .discharging, .unknown] as [ChargeState?] {
            let bar = HarborLevelBar(percent: 68, charge: state)
            XCTAssertFalse(bar.showsSweep(visible: true, reduceMotion: false, offscreen: false))
        }
        let cached = HarborLevelBar(percent: 68, charge: .charging, isCurrent: false)
        XCTAssertFalse(cached.showsSweep(visible: true, reduceMotion: false, offscreen: false))
        let detached = HarborChargeSweepHostView(frame: NSRect(x: 0, y: 0, width: 30, height: 3))
        detached.layout()
        XCTAssertEqual(detached.activeAnimationCount, 0)
    }
}
