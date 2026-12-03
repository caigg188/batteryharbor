import Foundation

/// Learns percentage points per connected hour. Only bounded aggregates cross launches.
public struct DischargeEstimator {
    public struct Policy: Sendable {
        public static let version = 2
        public static let current = Policy()
        public static let bucketSeconds: TimeInterval = 6 * 3600
        public static let bucketCount = 120
        public let window: Int
        public let minimumDrop: Int
        public let minimumDuration: TimeInterval
        public let rateTolerance: Double

        public init(window: Int = 2, minimumDrop: Int = 4, minimumDuration: TimeInterval = 900,
                    rateTolerance: Double = 1.6) {
            precondition((1...Self.bucketCount).contains(window) && minimumDrop > 0 && minimumDuration > 0 && rateTolerance >= 1)
            self.window = window
            self.minimumDrop = minimumDrop
            self.minimumDuration = minimumDuration
            self.rateTolerance = rateTolerance
        }
    }

    struct Bucket: Codable, Equatable {
        let slot: Int
        var seconds = 0.0
        var drop = 0
        var falls = 0
        // Exposure when the last downward edge arrived. The open plateau is right-censored.
        var closedSeconds = 0.0
    }

    public struct Summary: Codable, Equatable {
        // Two falls may fit in the same six-hour bucket. Its totals alone cannot
        // reconstruct the complete step or tell us that the two readings disagreed.
        struct InitialStep: Codable, Equatable {
            let slot: Int
            let pointsPerHour: Double?
        }
        var initialStep: InitialStep?
        var buckets: [Bucket] = []
        var legacy: Bucket?
        public init() {}
        public var hasObservations: Bool { !buckets.isEmpty || legacy != nil }

        /// V1 stored no individual dates. Keep one discounted observation with its actual
        /// archive timestamp. Never fabricate dated samples or a cross-launch endpoint.
        public init(legacyDrop: Int, seconds: Double, falls: Int, closedSeconds: Double, updated: Date) {
            if seconds.isFinite, seconds > 0, legacyDrop >= 0, falls >= 0 {
                legacy = Bucket(slot: DischargeEstimator.slot(updated), seconds: seconds, drop: legacyDrop,
                                falls: falls, closedSeconds: min(max(0, closedSeconds), seconds))
            }
        }

        mutating func expire(at slot: Int) {
            let oldest = slot - Policy.bucketCount + 1
            if let first = buckets.first, first.slot < oldest { buckets.removeAll { $0.slot < oldest } }
            if let last = buckets.last, last.slot > slot { buckets.removeAll { $0.slot > slot } }
            if let legacy, !(oldest...slot).contains(legacy.slot) { self.legacy = nil }
            if let initialStep, !(oldest...slot).contains(initialStep.slot) { self.initialStep = nil }
        }

        mutating func add(slot: Int, seconds: Double, drop: Int) {
            if buckets.last?.slot != slot { buckets.append(Bucket(slot: slot)) }
            let i = buckets.count - 1
            buckets[i].seconds += seconds
            if drop > 0 {
                buckets[i].drop += drop
                buckets[i].falls += 1
                buckets[i].closedSeconds = buckets[i].seconds
            }
        }
    }

    public enum Forecast: Equatable {
        case learning, unavailable
        case hours(Double)
        /// A working range in connected hours. A changing load widens it.
        case range(low: Double, high: Double, variable: Bool)
    }

    public struct Observation: Equatable, Sendable {
        public fileprivate(set) var seconds = 0.0
        public fileprivate(set) var drop = 0
        /// Percentage points per connected hour, only when a point estimate is supported.
        public fileprivate(set) var pointsPerHour: Double?
    }

    private struct Edge {
        let start: Date
        let seconds: Double
        let drop: Int
    }

    private struct Evidence {
        var seconds = 0.0
        var drop = 0.0
        var falls = 0
        var observedDrop = 0
        var rate: Double { drop * 3600 / seconds }
        mutating func add(_ b: Bucket, seconds: Double, weight: Double) {
            self.seconds += seconds * weight
            drop += Double(b.drop) * weight
            falls += b.falls
            observedDrop += b.drop
        }
    }

    public private(set) var summary: Summary
    public private(set) var forecast: Forecast = .learning
    public private(set) var observation = Observation()
    public private(set) var didAccumulate = false
    public var isObserving: Bool { last != nil }
    private let policy: Policy
    private var last: Date?
    private var lastLevel: Int?
    private var lastPrediction: Date?
    private var floor = 0
    private var lastFall: Date?
    private var edges: [Edge] = []
    private var stableEdgeRate: Double?

    /// The ends of a complete downward step have comparable quantization error.
    /// Four edges smooth alternating one- and two-point drops at sparse polling rates.
    private mutating func registerFall(drop: Int, at stamp: Date, quantum: Int) {
        defer { lastFall = stamp }
        guard let lastFall else { return }
        let oldest = stamp.addingTimeInterval(-Double(Policy.bucketCount) * Policy.bucketSeconds)
        edges.removeAll { $0.start < oldest }
        stableEdgeRate = nil
        guard lastFall >= oldest else { return }
        edges.append(Edge(start: lastFall, seconds: stamp.timeIntervalSince(lastFall), drop: drop))
        if edges.count > 4 { edges.removeFirst() }
        guard edges.count >= 2 else { return }
        let half = edges.count / 2
        func totals(_ samples: ArraySlice<Edge>) -> (seconds: Double, points: Int) {
            samples.reduce((0, 0)) { ($0.0 + $1.seconds, $0.1 + $1.drop) }
        }
        let older = totals(edges[..<half]), newer = totals(edges[half...])
        let seconds = older.seconds + newer.seconds, points = older.points + newer.points
        guard seconds >= policy.minimumDuration, points >= 2 * quantum else { return }
        let a = Double(older.points) / older.seconds, b = Double(newer.points) / newer.seconds
        if max(a, b) <= policy.rateTolerance * min(a, b) { stableEdgeRate = Double(points) * 3600 / seconds }
    }

    private mutating func endEdges() {
        lastFall = nil
        edges.removeAll(keepingCapacity: true)
        stableEdgeRate = nil
    }

    public init(summary: Summary = Summary(), policy: Policy = .current) {
        self.summary = summary
        self.policy = policy
    }

    static func slot(_ t: Date) -> Int { Int((t.timeIntervalSince1970 / Policy.bucketSeconds).rounded(.down)) }

    /// Apply the same retention window to dormant devices at archive checkpoints.
    @discardableResult
    public mutating func expireHistory(at date: Date) -> Bool {
        let count = summary.buckets.count, hadLegacy = summary.legacy != nil, step = summary.initialStep
        let slot = Self.slot(date)
        summary.expire(at: slot)
        if let first = edges.first, Self.slot(first.start) < slot - Policy.bucketCount + 1 {
            endEdges()
        }
        return count != summary.buckets.count || hadLegacy != (summary.legacy != nil) || step != summary.initialStep
    }

    public mutating func interrupt() {
        last = nil
        lastLevel = nil
        lastPrediction = nil
        endEdges()
        forecast = .learning
        didAccumulate = false
    }

    @discardableResult
    public mutating func observe(percent: Int, at stamp: Date, charging: Bool?, full: Bool?,
                                 quantum: Int, maxGap: TimeInterval, connectedSince: Date? = nil) -> Forecast {
        didAccumulate = false
        guard (0...100).contains(percent), charging != true, full != true else {
            interrupt()
            forecast = .unavailable
            return forecast
        }
        let previous = last
        if let previous, stamp <= previous { return forecast }
        let slot = Self.slot(stamp)
        let q = min(100, max(1, quantum))
        let sameSlot = previous.map(Self.slot) == slot
        let sameLevel = lastLevel == percent
        if !sameSlot { didAccumulate = expireHistory(at: stamp) }
        last = stamp
        lastLevel = percent
        if let previous, previous >= (connectedSince ?? .distantPast),
           stamp.timeIntervalSince(previous) <= min(maxGap, Policy.bucketSeconds), percent <= floor + q {
            let drop = max(0, floor - percent)
            let elapsed = stamp.timeIntervalSince(previous)
            // A sharp jump in a few minutes is more likely a gauge correction. A reading
            // pinned at 100% may be externally powered even without a charging flag.
            if floor > 0, floor < 100, !(drop > max(15, 2 * q) && elapsed < policy.minimumDuration) {
                let boundary = Double(slot) * Policy.bucketSeconds
                let before = min(elapsed, max(0, boundary - previous.timeIntervalSince1970))
                if before > 0 { summary.add(slot: slot - 1, seconds: before, drop: before == elapsed ? drop : 0) }
                if elapsed > before { summary.add(slot: slot, seconds: elapsed - before, drop: drop) }
                didAccumulate = true
                if drop > 0 {
                    summary.initialStep = nil
                    registerFall(drop: drop, at: stamp, quantum: q)
                }
                // A flat reading adds exposure in O(1). Revisit the open plateau at most
                // every 15 minutes, on the sensor callback, never from a timer or a view.
                if drop == 0, sameLevel, sameSlot, let lastPrediction,
                   stamp.timeIntervalSince(lastPrediction) < 900 {
                    observation.seconds += elapsed
                    return forecast
                }
            } else {
                endEdges()
            }
            floor = min(floor, percent)
        } else {
            endEdges()
            floor = percent
        }
        lastPrediction = stamp
        forecast = percent == 0 ? .unavailable : predict(percent: percent, slot: slot, quantum: q, maxGap: maxGap)
        return forecast
    }

    private mutating func predict(percent: Int, slot: Int, quantum: Int, maxGap: TimeInterval) -> Forecast {
        var recent = Evidence(), month = Evidence(), usage = Observation()
        var tail = 0.0, foundFall = false
        func include(_ b: Bucket, legacy: Bool) {
            let age = slot - b.slot
            guard (0..<Policy.bucketCount).contains(age) else { return }
            usage.seconds += b.seconds
            usage.drop += b.drop
            var seconds = b.seconds
            if !foundFall {
                tail += b.seconds - b.closedSeconds
                seconds = b.closedSeconds
                foundFall = b.falls > 0
            }
            // One week half-life, expressed in six-hour slots. An undated v1 aggregate
            // contributes at most one day of exposure and only to the long window.
            let weight = Self.ageWeights[age] * (legacy ? min(0.5, 86400 / max(b.seconds, 1)) : 1)
            month.add(b, seconds: seconds, weight: weight)
            if !legacy && age < policy.window { recent.add(b, seconds: seconds, weight: 1) }
        }
        for b in summary.buckets.reversed() { include(b, legacy: false) }
        if let seed = summary.legacy { include(seed, legacy: true) }
        observation = usage
        guard month.seconds > 0, month.drop > 0 else { return .learning }
        let needed = Double(max(policy.minimumDrop, 2 * quantum))
        let recentReady = recent.drop >= needed && recent.falls >= 2 && recent.seconds >= policy.minimumDuration
        let evidence = recentReady ? recent : month
        guard evidence.seconds >= policy.minimumDuration else { return .learning }
        // A first decline may be the tail of a step that began before connection.
        // Two falls give us a whole step. Prefer its duration if polling resolved it;
        // when both falls were sparsely sampled, require agreement with the aggregate.
        var rate = stableEdgeRate ?? evidence.rate
        var supportsPoint = evidence.falls >= 2 && evidence.observedDrop >= 2 * quantum
        if supportsPoint, let saved = summary.initialStep {
            if let savedRate = saved.pointsPerHour, savedRate > 0, savedRate.isFinite {
                rate = savedRate
            } else {
                supportsPoint = false
            }
        } else if supportsPoint, evidence.falls == 2, edges.count == 1, let edge = edges.first {
            let stepRate = Double(edge.drop) * 3600 / edge.seconds
            if edge.seconds >= max(policy.minimumDuration, 2 * maxGap) {
                rate = stepRate
            } else if max(rate, stepRate) > policy.rateTolerance * min(rate, stepRate) {
                supportsPoint = false
            }
            summary.initialStep = .init(slot: Self.slot(edge.start), pointsPerHour: supportsPoint ? rate : nil)
        } else if Double(evidence.observedDrop) < needed {
            if let stableEdgeRate, let first = edges.first {
                summary.initialStep = .init(slot: Self.slot(first.start), pointsPerHour: stableEdgeRate)
            } else {
                supportsPoint = false
            }
        }
        let hours = Double(percent) / rate
        let changing = stableEdgeRate == nil && recentReady && max(rate, month.rate) > policy.rateTolerance * min(rate, month.rate)
        let plateau = tail / 3600 * rate > Double(max(2, 2 * quantum))
        if supportsPoint { observation.pointsPerHour = rate }
        if !supportsPoint || changing || plateau || percent <= quantum {
            let margin = max(0.25, min(0.75, Double(quantum) / evidence.drop))
            let longHours = changing ? Double(percent) / month.rate : hours
            // An unusually long plateau is censored evidence of lighter use. Compare
            // with a scenario that includes its exposure but still requires real drops.
            let withPlateau = plateau ? Double(percent) * (evidence.seconds + tail) / (3600 * evidence.drop) : hours
            return .range(low: min(hours, longHours) / (1 + margin),
                          high: max(hours, longHours, withPlateau) / (1 - margin), variable: changing || plateau)
        }
        return .hours(hours)
    }

    private static let ageWeights = (0..<Policy.bucketCount).map { exp2(-Double($0) / 28) }
}
