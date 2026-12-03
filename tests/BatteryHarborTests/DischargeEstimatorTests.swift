import XCTest
@testable import BatteryHarborCore

final class DischargeEstimatorTests: XCTestCase {
    private func date(_ h: Double) -> Date { Date(timeIntervalSince1970: h * 3600) }
    private func read(_ model: inout DischargeEstimator, _ level: Int, _ h: Double,
                      step: Int = 1, charging: Bool? = nil, since: Date? = nil) -> DischargeEstimator.Forecast {
        model.observe(percent: level, at: date(h), charging: charging, full: nil,
                      quantum: step, maxGap: 3601, connectedSince: since)
    }

    func testConnectionBoundariesDeduplicationAndHistoricalForecastOnReturn() throws {
        var m = DischargeEstimator()
        XCTAssertEqual(read(&m, 94, 0), .learning)
        guard case .range = read(&m, 93, 1) else { return XCTFail("First measurable decline should yield a range") }
        for h in 2...10 { _ = read(&m, 94-h, Double(h)) }
        XCTAssertEqual(m.forecast, .hours(84))
        let history = m.summary
        for _ in 0..<100 { _ = read(&m, 84, 10) }
        _ = read(&m, 14, 5)
        XCTAssertEqual(m.summary, history)
        XCTAssertEqual(read(&m, 60, 11, since: date(10.5)), .hours(60))
        XCTAssertEqual(read(&m, 25, 48), .hours(25))
        XCTAssertEqual(m.summary, history)
        XCTAssertEqual(read(&m, 26, 49, charging: true), .unavailable)
        var reopened = DischargeEstimator(summary: m.summary)
        XCTAssertEqual(read(&reopened, 27, 50), .hours(27))
        XCTAssertEqual(reopened.summary, history)
        XCTAssertEqual(read(&reopened, 0, 51), .unavailable)
        XCTAssertEqual(reopened.observe(percent: 100, at: date(52), charging: nil, full: true, quantum: 1, maxGap: 3601), .unavailable)
    }

    func testRoundingNoiseRechargeCoarseStepsAndFlatTails() {
        var m = DischargeEstimator()
        for minute in 0..<120 { _ = read(&m, 80 + minute % 2, Double(minute)/60) }
        XCTAssertEqual(m.observation.drop, 0)
        XCTAssertEqual(m.forecast, .learning)
        m.interrupt()
        for h in 0...15 { _ = read(&m, 80-h, Double(3+h)) }
        XCTAssertEqual(m.forecast, .hours(65))
        for h in 19...26 { _ = read(&m, 65, Double(h)) }
        guard case let .range(low, high, variable) = m.forecast else { return XCTFail("A long hold should widen the range") }
        XCTAssertTrue(variable)
        XCTAssertTrue((low...high).contains(65))
        XCTAssertLessThan(high, 200)
        let drop = m.observation.drop
        _ = read(&m, 95, 27)
        XCTAssertEqual(m.observation.drop, drop)
        _ = read(&m, 40, 27.01)
        XCTAssertEqual(m.observation.drop, drop, "Ignore a gauge correction across a few seconds")
    }

    func testSlowRemoteLearnsAcrossDaysAndExpires() {
        var m = DischargeEstimator()
        for h in 0...1080 {
            let level = 78 - h/96
            let f = read(&m, level, Double(h))
            if h == 15 { XCTAssertEqual(f, .learning); XCTAssertEqual(m.observation.seconds, 15*3600) }
            if h == 96 { guard case .range = f else { return XCTFail("Four-day first step") }; XCTAssertNil(m.observation.pointsPerHour) }
            if h == 1056 { XCTAssertEqual(f, .hours(Double(level)*96)); XCTAssertEqual(m.observation.pointsPerHour ?? 0, 1/96.0, accuracy: 0.0001) }
            XCTAssertLessThanOrEqual(m.summary.buckets.count, 120)
        }
        XCTAssertLessThanOrEqual(m.observation.seconds, 30*86400)
        XCTAssertEqual(read(&m, 50, 2000), .learning)
        XCTAssertFalse(m.summary.hasObservations)
    }

    func testSixHourBoundaryAndFirstPartialStep() {
        var m = DischargeEstimator()
        _ = read(&m, 80, 5.5)
        _ = read(&m, 79, 6.5)
        XCTAssertEqual(m.summary.buckets.map(\.seconds), [1800,1800])
        XCTAssertEqual(m.summary.buckets.map(\.drop), [0,1])
        _ = read(&m, 79, 7.5)
        guard case let .range(l,h,_) = m.forecast else { return XCTFail() }
        XCTAssertTrue((l...h).contains(79), "An open plateau must not double the inferred runtime")
    }

    func testSparseContradictoryDropsWaitUntilTheStepPaceAgrees() {
        var m = DischargeEstimator()
        _ = read(&m, 85, 0)
        _ = read(&m, 84, 1)
        _ = read(&m, 83, 1.1)
        XCTAssertNil(m.observation.pointsPerHour)
        var relaunched = DischargeEstimator(summary: m.summary)
        _ = read(&relaunched, 83, 1.15)
        XCTAssertNil(relaunched.observation.pointsPerHour, "A restart is not new evidence")
        _ = read(&m, 82, 1.2)
        XCTAssertNil(m.observation.pointsPerHour)
        _ = read(&m, 81, 1.3)
        XCTAssertEqual(m.observation.pointsPerHour ?? 0, 10, accuracy: 0.001)
    }

    func testSameTraceCoverageAndAccuracyAgainstV1() {
        for switching in [false, true] {
            var m = DischargeEstimator(), errors: [Double] = [], ranges = 0, contained = 0, eligible = 0
            var first: Double?
            for tick in 0...(switching ? 128 : 200) {
                let hour = Double(tick) / 4
                let truth = switching ? 100 - 2 * min(hour,20) - 5 * max(0,hour-20) : 100 - 2*hour
                let q = switching ? 1 : 5
                let level = Int((truth / Double(q)).rounded()) * q
                let prediction = read(&m, level, hour, step: q)
                guard level > 0, level < 100, !switching || hour > 20 else { continue }
                eligible += 1
                let remaining = truth / (switching ? 5 : 2)
                switch prediction {
                case let .hours(h): errors.append(abs(h-remaining))
                case let .range(l,h,_):
                    if let rate = m.observation.pointsPerHour {
                        errors.append(abs(Double(level) / rate - remaining))
                    } else {
                        ranges += 1
                        if (l...h).contains(remaining) { contained += 1 }
                    }
                default: continue
                }
                if first == nil { first = hour }
            }
            let sorted = errors.sorted()
            guard !sorted.isEmpty else { return XCTFail() }
            let median = (sorted[sorted.count/2]+sorted[(sorted.count-1)/2])/2
            XCTAssertEqual(eligible,switching ? 47 : 190)
            XCTAssertGreaterThanOrEqual(errors.count, switching ? 47 : 170)
            XCTAssertLessThanOrEqual(median,switching ? 0.05001 : 0.62501)
            XCTAssertGreaterThanOrEqual(contained, ranges * 3/4)
            if !switching { XCTAssertLessThanOrEqual(first ?? .infinity,4) }
            print("Replay switch=\(switching) points=\(errors.count)/\(eligible), ranges=\(ranges), truth inside=\(contained), median point error=\(median) h")
        }
    }

    func testBluetoothTimeStatusEncodingAndSentinels() throws {
        let now = Date()
        func status(_ bytes: [UInt8]) -> BatteryTimeStatus? { .init(data: Data(bytes), at: now) }
        XCTAssertEqual(status([0, 0x34, 0x12, 1])?.minutes, 0x11234)
        XCTAssertEqual(status([1, 60, 0, 0, 4, 0, 0])?.minutes, 60)
        XCTAssertEqual(status([3, 2, 0, 0, 5, 0, 0, 10, 0, 0])?.charging, true)
        XCTAssertNil(try XCTUnwrap(status([0, 255, 255, 255])).minutes)
        XCTAssertNil(try XCTUnwrap(status([0, 254, 255, 255])).minutes)
        XCTAssertNil(status([2, 30, 0, 0]))
        XCTAssertNil(status([4, 30, 0, 0]))
        XCTAssertNil(status([0, 30, 0, 0, 0]))
        XCTAssertEqual(status([0, 0, 0, 0])?.minutes, 0)
        XCTAssertFalse(try XCTUnwrap(status([0, 60, 0, 0])).isFresh(at: now.addingTimeInterval(1801)))
    }

    func testHardwareRefreshReusesExistingPollWithBackoff() {
        let t = date(0), recent = BatteryTimeStatus(data: Data([0,60,0,0]), at: t)
        XCTAssertFalse(BatteryTimeStatus.needsRefresh(lastRequest: t, report: nil, now: date(0.2)))
        XCTAssertTrue(BatteryTimeStatus.needsRefresh(lastRequest: t, report: nil, now: date(0.25)))
        XCTAssertFalse(BatteryTimeStatus.needsRefresh(lastRequest: date(-1), report: recent, now: date(0.2)))
        let brief = BatteryTimeStatus(data: Data([0,1,0,0]), at: t)
        XCTAssertTrue(BatteryTimeStatus.needsRefresh(lastRequest: t, report: brief, now: t.addingTimeInterval(60)))
    }
}
