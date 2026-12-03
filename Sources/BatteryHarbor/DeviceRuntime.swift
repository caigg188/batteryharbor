import Foundation
import BatteryHarborCore

struct DeviceRuntime: Equatable, Sendable {
    enum Basis: Sendable { case typicalDays, typicalHours, early, changing }
    enum EstimateSource: Sendable { case learned, hardware, changing, lastStep }
    enum Projection: Equatable, Sendable {
        case learning
        case estimate(hours: Double, source: EstimateSource)
        case range(ClosedRange<Double>, Basis)
    }

    let projection: Projection
    var part: String?
    var observation: DischargeEstimator.Observation?

    static let learning = Self(projection: .learning)
    static func estimate(hours: Double, part: String? = nil, source: EstimateSource = .learned) -> Self {
        Self(projection: .estimate(hours: hours, source: source), part: part)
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

    var label: String? { durationText(spoken: false) }

    var accessibilityText: String {
        guard let time = durationText(spoken: true) else { return detail }
        return "预计续航 \(time)。\(detail)"
    }

    private func durationText(spoken: Bool) -> String? {
        switch projection {
        case .learning:
            return nil
        case let .estimate(hours, _):
            guard hours >= 0, hours.isFinite else { return nil }
            let unit = hours >= 48 ? (spoken ? "天" : "d") : (spoken ? "小时" : "h")
            if hours > 0, hours < 1 { return spoken ? "不到 1 小时" : "<1 h" }
            guard let n = Int(exactly: (hours >= 48 ? hours / 24 : hours).rounded()) else { return nil }
            return "\(n) \(unit)"
        case let .range(hours, basis):
            let scale: Double
            let unit: String
            if basis == .typicalDays, hours.lowerBound >= 14 * 24 {
                (scale, unit) = (168, "周")
            } else if hours.lowerBound >= 48 {
                (scale, unit) = (24, spoken ? "天" : "d")
            } else {
                (scale, unit) = (1, spoken ? "小时" : "h")
            }
            guard let low = Int(exactly: (hours.lowerBound / scale).rounded(.down)),
                  let high = Int(exactly: (hours.upperBound / scale).rounded(.up)) else { return nil }
            if low == high { return "\(low) \(unit)" }
            if low < 1 { return spoken ? "\(high) \(unit)以内" : "≤\(high) \(unit)" }
            return "\(low)\(spoken ? " 至 " : "–")\(high) \(unit)"
        }
    }

    var detail: String {
        let basis: String
        switch projection {
        case .learning: return "等待本机放电读数。"
        case .estimate(_, .hardware): basis = "设备报告的剩余续航"
        case .estimate(_, .learned): basis = "按本机耗电速度估算剩余连接时长"
        case .estimate(_, .changing): basis = "按近期耗电估算连接时长，用量有变化"
        case .estimate(_, .lastStep): basis = "按本机耗电估算连接时长，电量已到最后一档"
        case .range(_, .typicalDays): basis = "同类设备日常使用的参考范围"
        case .range(_, .typicalHours): basis = "同类设备使用时长的参考范围"
        case .range(_, .early): basis = "初步估算连接时长，放电读数较少"
        case .range(_, .changing): basis = "近期用量有变化，暂估剩余连接时长"
        }
        let scope = part.map { $0 == "双耳" ? "双耳取较短续航，" : "\($0)，" } ?? ""
        guard let observation, observation.seconds >= 3600 else { return scope + basis + "。" }
        let drop = observation.drop == 0 ? "电量持平" : "下降 \(observation.drop) 个百分点"
        return "\(scope)\(basis)。已观测 \(Int(observation.seconds / 3600)) 小时，\(drop)。"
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
