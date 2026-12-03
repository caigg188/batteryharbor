import Foundation

/// Bluetooth SIG Battery Service 1.1, Battery Time Status (0x2BEE).
public struct BatteryTimeStatus: Equatable, Sendable {
    public let minutes: Int?
    public let charging: Bool
    public let updated: Date

    public init?(data: Data, at updated: Date) {
        let bytes = [UInt8](data)
        guard let flags = bytes.first, flags & 0xFC == 0,
              bytes.count == 4 + 3 * flags.nonzeroBitCount else { return nil }
        let value = Int(bytes[1]) | Int(bytes[2]) << 8 | Int(bytes[3]) << 16
        // Unknown and "greater than the maximum" have no usable point estimate.
        minutes = value < 0xFFFFFE ? value : nil
        charging = flags & 2 != 0
        self.updated = updated
    }

    /// Called only from the existing battery-level poll on a readable 2BEE. Recent
    /// notifications postpone reads, and a failed read backs off for fifteen minutes.
    public static func needsRefresh(lastRequest: Date?, report: Self?, now: Date) -> Bool {
        let last = max(lastRequest ?? .distantPast, report?.updated ?? .distantPast)
        let interval = min(900, max(60, Double(report?.minutes ?? 15) * 60))
        return now < last || now.timeIntervalSince(last) >= interval
    }

    public func isFresh(at now: Date) -> Bool {
        let age = now.timeIntervalSince(updated)
        let lifetime = !charging ? minutes.map { max(60, Double($0) * 60) } : nil
        return (0...min(BluetoothBattery.staleAfter, lifetime ?? BluetoothBattery.staleAfter)).contains(age)
    }
}
