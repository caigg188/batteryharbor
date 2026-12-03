import Foundation
import BatteryHarborCore

struct DeviceRuntime: Equatable, Sendable {
    enum Basis: Sendable { case typicalDays, typicalHours, early, changing }
    enum Projection: Equatable, Sendable {
        case learning
        case estimate(hours: Double, reported: Bool)
        case range(ClosedRange<Double>, Basis)
    }

    let projection: Projection
    var part: String?
    var observation: DischargeEstimator.Observation?

    static let learning = Self(projection: .learning)
    static func estimate(hours: Double, part: String? = nil, reported: Bool = false) -> Self {
        Self(projection: .estimate(hours: hours, reported: reported), part: part)
    }

    static func range(hours: ClosedRange<Double>, basis: Basis, part: String? = nil) -> Self {
        Self(projection: .range(hours, basis), part: part)
    }

    /// Coarse full-battery reference ranges. Calendar-life references must never be
    /// blended into the connected-hour model. Both transports use the same table.
    static func reference(for device: UIDevice, percent: Int) -> Self {
        let full: ClosedRange<Double>
        let basis: Basis
        switch DeviceCategoryCatalog.canonical(device.category) {
        case "Remote":    (full, basis) = (60...180, .typicalDays)
        case "Keyboard":  (full, basis) = (7...150, .typicalDays)
        case "Trackpad":  (full, basis) = (14...60, .typicalDays)
        case "Mouse":     (full, basis) = (30...250, .typicalHours)
        case "Joystick", "Gamepad": (full, basis) = (8...40, .typicalHours)
        case "Headset":   (full, basis) = (device.earbudComponents == nil ? 4...40 : 4...10, .typicalHours)
        default: return .learning
        }
        let fraction = Double(percent) / 100 * (basis == .typicalDays ? 24 : 1)
        return .range(hours: (full.lowerBound * fraction)...(full.upperBound * fraction), basis: basis)
    }

    var label: String? {
        switch projection {
        case .learning: return "等待放电读数"
        case let .estimate(hours, _):
            guard hours.isFinite, hours >= 0 else { return nil }
            if hours < 1 { return (part ?? "") + "不到 1 小时" }
            let days = hours >= 72
            let value = (days ? hours / 24 : hours).rounded()
            guard let number = Int(exactly: value) else { return nil }
            return "\(part ?? "")约 \(number) \(days ? "天" : "小时")"
        case let .range(hours, basis):
            let prefix = (part ?? "") + (basis == .typicalDays || basis == .typicalHours ? "参考 " : "初估 ")
            let weeks = basis == .typicalDays && hours.lowerBound >= 14 * 24
            let days = basis == .typicalDays || (basis != .typicalHours && hours.lowerBound >= 72)
            let unit = weeks ? "周" : days ? "天" : "小时"
            let scale: Double = weeks ? 168 : days ? 24 : 1
            guard let low = Int(exactly: (hours.lowerBound / scale).rounded(.down)),
                  let high = Int(exactly: (hours.upperBound / scale).rounded(.up)) else { return nil }
            if low < 1 { return "\(prefix)\(max(high, 1)) \(unit)内" }
            return prefix + (low == high ? "\(low)" : "\(low)–\(high)") + " " + unit
        }
    }

    var detail: String {
        let text: String
        switch projection {
        case .learning: text = "该设备暂无可用的同类续航参考。取得连续放电读数后会显示初估。"
        case .estimate(_, true): text = "由设备报告的剩余时间。"
        case .estimate: text = "根据这台设备近期的电量变化估算剩余连接时长。每 24 个连接小时折算为 1 天。"
        case .range(_, .typicalDays): text = "同类设备典型日常用法的日历时长，仅供参考。取得本机放电记录后改为估算剩余连接时长。"
        case .range(_, .typicalHours): text = "同类设备的使用时长范围，仅供参考。取得本机放电记录后按实际耗电速度校准。"
        case .range(_, .early): text = "按这台设备已观测的电量下降初估剩余连接时长。读数较少或剩余电量接近一个上报档位。"
        case .range(_, .changing): text = "按本机放电记录估算剩余连接时长。近期耗电速度变化，当前给出较宽范围。"
        }
        var detail = "\(label ?? "")。\(text)"
        if let observation, observation.seconds >= 3600 {
            let hours = Int(observation.seconds / 3600)
            let subject = part == "双耳" ? "续航较短的一侧" : ""
            detail += " \(subject)已观测 \(hours) 个连接小时，累计下降 \(observation.drop) 个百分点。"
            if let rate = observation.pointsPerHour {
                let points = (rate < 0.1 ? rate * 24 : rate).formatted(.number.precision(.fractionLength(0...2)))
                detail += rate < 0.1 ? " 近期每 24 个连接小时约下降 \(points) 个百分点。" : " 近期每个连接小时约下降 \(points) 个百分点。"
            }
        }
        return detail
    }

    private var bounds: ClosedRange<Double>? {
        switch projection {
        case .learning: nil
        case let .estimate(hours, _): hours...hours
        case let .range(hours, _): hours
        }
    }

    private func labeled(_ part: String) -> Self {
        var result = self
        result.part = part
        return result
    }

    static func earbuds(left: Self?, right: Self?) -> Self? {
        guard let left, let l = left.bounds else { return right?.labeled("右耳") ?? left }
        guard let right, let r = right.bounds else { return left.labeled("左耳") }
        if l.upperBound <= r.lowerBound { return left.labeled("双耳") }
        if r.upperBound <= l.lowerBound { return right.labeled("双耳") }
        // Both buds can limit listening time. Keep the weaker provenance when bounding
        // that minimum. A per-ear observation would misdescribe the combined range.
        let bases = [left, right].compactMap { item -> Basis? in
            if case let .range(_, basis) = item.projection { return basis }
            return nil
        }
        let basis = bases.contains(.typicalHours) ? Basis.typicalHours : bases.contains(.changing) ? .changing : .early
        return .range(hours: min(l.lowerBound, r.lowerBound)...min(l.upperBound, r.upperBound), basis: basis, part: "双耳")
    }
}
