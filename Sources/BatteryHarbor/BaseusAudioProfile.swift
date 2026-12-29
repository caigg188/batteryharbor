import Foundation
import BatteryHarborCore

/// Collect before system_profiler rows are deduplicated. A missing address or
/// two matching headsets must not reduce to one apparent owner after merging.
struct BaseusAudioProfile: Sendable {
    private(set) var paired = Set<String>()
    private(set) var connected: String?
    private var connectedCount = 0

    mutating func record(name: String, address: String?, online: Bool) {
        guard BaseusName.isMC2(name) else { return }
        if let address { paired.insert(address) }
        guard online else { return }
        connectedCount += 1
        connected = connectedCount == 1 ? address : nil
    }

    /// Only decorate an existing row after the normal BLE, system, HID and
    /// Magic merge. Names are still the original ones at this point.
    func index(in rows: [UIDevice]) -> Int? {
        guard let connected else { return nil }
        let matches = rows.indices.filter { BaseusName.isMC2(rows[$0].name) }
        guard matches.count == 1, let index = matches.first else { return nil }
        let row = rows[index]
        guard row.kind == .bluetooth, row.connected, row.earbuds == nil,
              row.airPodsFamily == nil, row.classicHIDAccess == nil,
              row.magicProduct == nil, row.bluetoothUnavailable == nil else { return nil }
        if row.id.hasPrefix("apple:") {
            guard SystemAccessoryBattery.bluetoothAddress(String(row.id.dropFirst(6))) == connected else { return nil }
        } else if !row.id.hasPrefix("bt:") {
            return nil
        }
        return index
    }
}

extension UIDevice {
    /// A case-only report must not switch either presentation to three cells
    /// with empty ears. Keep the working single percentage until the buds arrive.
    mutating func applyBaseus(_ reading: BaseusBatteryReading?) {
        guard let reading, let headline = reading.headline, let stamp = reading.budsUpdated else { return }
        earbuds = EarbudLevels(left: reading.left, right: reading.right, caseLevel: reading.caseLevel,
                               caseCharging: reading.caseCharging, caseUpdated: reading.caseUpdated)
        percent = headline
        fresh = true
        updated = stamp
        status = "已连接 · 分耳电量"
        batteryDetail = nil
        charging = nil
        full = nil
        reportedTime = nil
        runtimeEligible = false
    }
}
