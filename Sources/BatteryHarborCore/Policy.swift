import Foundation

/// Reporting cadence and freshness rules, shared by the engine and the UI.
public enum ReportPolicy {
    public static let defaultInterval: TimeInterval = 3600
    public static let allowedIntervals: [TimeInterval] = [1800, 3600, 7200, 10800]
    /// A reading stays usable for the interval plus this grace period.
    public static let freshnessGrace: TimeInterval = 180

    public static func interval(_ value: Any?) -> TimeInterval {
        guard let number = value as? NSNumber else { return defaultInterval }
        let interval = number.doubleValue
        return allowedIntervals.contains(interval) ? interval : defaultInterval
    }

    public static func isFresh(sample: TimeInterval, now: TimeInterval, interval: TimeInterval) -> Bool {
        sample > 0 && sample <= now && now - sample <= self.interval(interval) + freshnessGrace
    }

    public static func queryDue(previous: TimeInterval, now: TimeInterval, interval: TimeInterval,
                                forced: Bool, newReceiver: Bool) -> Bool {
        forced || newReceiver || previous <= 0 || now < previous || now - previous >= self.interval(interval)
    }

    public static func label(_ interval: TimeInterval) -> String {
        switch Int(self.interval(interval)) {
        case 1800: return "30 分钟"
        case 7200: return "2 小时"
        case 10800: return "3 小时"
        default: return "1 小时"
        }
    }
}