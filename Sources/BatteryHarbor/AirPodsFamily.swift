import Foundation
import BatteryHarborCore

/// Resolved from the original Bluetooth record, before any user-facing rename.
enum AirPodsFamily: Equatable {
    case standard, third, fourth, pro, proThird, max

    static func identify(_ description: String?) -> Self? {
        guard let description else { return nil }
        let name = AppleDeviceClassifier.normalizedName(description)
            .folding(options: .widthInsensitive, locale: nil)
            .replacingOccurrences(of: " ", with: "")
        guard let range = name.range(of: "airpods") else { return nil }
        let suffix = name[range.upperBound...]
        if suffix.hasPrefix("max") { return .max }
        func generation(_ tail: Substring, _ n: Int) -> Bool {
            let han = n == 3 ? "第三代" : "第四代"
            return ["\(n)", "(\(n)", "第\(n)代", "(第\(n)代", han, "(" + han].contains { tail.hasPrefix($0) }
        }
        if suffix.hasPrefix("pro") { return generation(suffix.dropFirst(3), 3) ? .proThird : .pro }
        if generation(suffix, 4) { return .fourth }
        if generation(suffix, 3) { return .third }
        return .standard
    }

    static func fromProfiler(_ info: [String: Any], name: String) -> Self? {
        let model = info["device_model"] as? String
        if let vendor = info["device_vendorID"] as? String, !AppleDeviceClassifier.isAppleVendor(vendor) { return nil }
        let product = (info["device_productID"] as? String) ?? (info["device_productID"] as? NSNumber)?.stringValue
        let productType = model.flatMap { $0.hasPrefix("Device1,") ? String($0.dropFirst(8)) : nil }
        if let value = product ?? productType {
            let id = value.lowercased().hasPrefix("0x") ? UInt16(value.dropFirst(2), radix: 16) : UInt16(value)
            // system_profiler prints the normal Bluetooth PID; proximity model IDs
            // in AirPodsModel use the two bytes in the opposite order.
            if let id, let hardware = AirPodsModel.name(for: id.byteSwapped) { return identify(hardware) }
        }
        if let model, AppleDeviceClassifier.isAudioName(model) { return identify(model) }
        return identify(name)
    }

    var symbol: String {
        switch self {
        case .standard: return "airpods"
        case .third: return "airpods.gen3"
        case .fourth:
            if #available(macOS 15.2, *) { return "airpods.gen4" }
            return "airpods"
        case .proThird:
            if #available(macOS 27.0, *) { return "airpods.pro.gen3" }
            return "airpodspro"
        case .pro: return "airpodspro"
        case .max: return "airpodsmax"
        }
    }

    func symbol(for part: EarbudPart) -> String {
        switch self {
        case .fourth:
            if #available(macOS 15.2, *) { return "airpods.gen4." + part.suffix }
        case .third:
            return part == .chargingCase ? "airpods.gen3.chargingcase.wireless.fill" : "airpod.gen3." + part.suffix
        case .proThird:
            if #available(macOS 27.0, *) { return "airpods.pro.gen3." + part.suffix }
            fallthrough
        case .pro:
            return part == .chargingCase ? "airpodspro.chargingcase.wireless.fill" : "airpodpro." + part.suffix
        case .standard, .max: break
        }
        return part == .chargingCase ? "airpods.chargingcase.fill" : "airpod." + part.suffix
    }
}

enum EarbudPart: CaseIterable {
    case left, right, chargingCase
    var suffix: String {
        switch self { case .left: "left"; case .right: "right"; case .chargingCase: "chargingcase.wireless.fill" }
    }
    var genericSymbol: String {
        if self == .chargingCase { return "earbuds.case.fill" }
        if #available(macOS 26.0, *) { return "earbud." + suffix }
        return "earbuds"
    }
    var label: String? {
        switch self {
        case .left: "L"
        case .right: "R"
        case .chargingCase: nil
        }
    }
    var name: String {
        switch self { case .left: "左耳"; case .right: "右耳"; case .chargingCase: "充电盒" }
    }
    func reading(in levels: EarbudLevels) -> (value: Int?, charging: Bool?) {
        switch self {
        case .left: (levels.left, levels.leftCharging)
        case .right: (levels.right, levels.rightCharging)
        case .chargingCase: (levels.caseLevel, levels.caseCharging)
        }
    }
}
