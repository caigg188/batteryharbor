import BatteryHarborCore
import Combine
import CryptoKit
import Foundation
import OSLog
import WidgetKit

extension WidgetDevice {
    @MainActor
    init?(_ device: UIDevice, interval: TimeInterval) {
        guard device.kind != .display else { return nil }
        let current = device.currentBatteryPercent
        let lifetime: TimeInterval
        if device.kind == .wireless {
            lifetime = interval + ReportPolicy.freshnessGrace
        } else if device.viaAdvertisement {
            lifetime = AppleBatteryScanner.advertisementFreshness
        } else if device.id.hasPrefix("apple:personal:") {
            lifetime = device.category == "Watch" ? ApplePersonalDevice.watchFreshness : AppleBatteryScanner.personalFreshness
        } else if device.baseusAddress != nil && device.earbuds != nil {
            lifetime = BaseusBatteryReading.staleAfter
        } else if device.id.hasPrefix("apple:") && device.classicHIDAccess == nil {
            lifetime = 3 * AppleBatteryScanner.interval
        } else {
            lifetime = BluetoothBattery.staleAfter
        }
        // AppEntity identifiers survive a rename. Never put an address, USB path or UDID in an intent.
        let token = Data(SHA256.hash(data: Data(device.id.utf8))).base64EncodedString()
        let earSymbol = device.airPodsFamily?.symbol ?? (device.earbuds == nil ? nil : "earbuds")
        self.init(id: token, name: String(device.name.prefix(120)), symbol: earSymbol ?? device.symbol,
                  asset: earSymbol == nil ? DeviceIcon.names[device.category] : nil,
                  level: WidgetLevel(device.percent, charging: current != nil && device.charging == true),
                  approximate: device.approximate, online: DeviceOrder.isOnline(device),
                  sampled: device.updated, expires: current == nil ? nil : device.updated?.addingTimeInterval(lifetime))
        if let pair = device.earbudComponents {
            func part(_ key: EarbudPart) -> WidgetEarbuds.Part {
                let reading = key.reading(in: pair.levels)
                return .init(symbol: pair.family?.symbol(for: key) ?? key.genericSymbol,
                             level: WidgetLevel(current == nil ? nil : reading.value, charging: reading.charging))
            }
            buds = WidgetEarbuds(left: part(.left), right: part(.right), box: part(.chargingCase),
                                 boxExpires: pair.levels.caseUpdated?.addingTimeInterval(BaseusBatteryReading.staleAfter))
        }
        if current != nil, device.charging != true, device.full != true, let estimate = device.runtime,
           case .estimate = estimate.projection, let label = estimate.label {
            runtime = "约 " + label.replacingOccurrences(of: " h", with: " 小时").replacingOccurrences(of: " d", with: " 天")
        }
    }

    /// Moving timestamps alone must not trigger a reload for each Bluetooth advertisement.
    var withoutDates: WidgetDevice {
        var row = self
        row.sampled = nil
        // Retain the selected reporting interval even when the percentage stays the same.
        if let sampled, let expires { row.expires = Date(timeIntervalSince1970: expires.timeIntervalSince(sampled)) }
        row.buds?.boxExpires = nil
        return row
    }
}

extension WidgetSnapshot {
    func shouldPublish(after previous: Self) -> Bool {
        let elapsed = written.timeIntervalSince(previous.written)
        if elapsed < 0 || elapsed >= Self.lifetime / 2 { return true }
        if devices == previous.devices { return false }
        if devices.map(\.withoutDates) != previous.devices.map(\.withoutDates) { return true }
        // Extend the timeline before the previously reported level expires. A stream of
        // identical advertisements alone should not invalidate every widget every few seconds.
        if elapsed >= 600 { return true }
        let threshold = written.addingTimeInterval(150)
        return zip(previous.devices, devices).contains { old, new in
            if let expiry = old.expires, expiry <= threshold, new.expires != expiry { return true }
            if let expiry = old.buds?.boxExpires, expiry <= threshold, new.buds?.boxExpires != expiry { return true }
            return false
        }
    }
}

/// Only the interactive app publishes. The widget never launches a hardware reader.
@MainActor
final class WidgetPublisher {
    private let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(WidgetSnapshot.relativePath)
    private var subscription: AnyCancellable?
    private var previous: WidgetSnapshot?
    private let writer = DispatchQueue(label: "BatteryHarbor.widget-snapshot", qos: .utility)
    private let logger = Logger(subsystem: Preferences.bundleIdentifier, category: "Widgets")

    init(store: DeviceStore, mac: MacBatteryMonitor) {
        let changes = Publishers.CombineLatest4(store.$wireless, store.$bluetooth, store.$reportInterval, mac.$state)
        // An unchanged Mac battery can stay at 100% on AC all day without emitting another event.
        let heartbeat = Timer.publish(every: 600, tolerance: 30, on: .main, in: .common).autoconnect()
            .map { _ in (store.wireless, store.bluetooth, store.reportInterval, mac.state) }
        subscription = changes.merge(with: heartbeat)
            .throttle(for: .seconds(2), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] wireless, bluetooth, interval, battery in
                let now = Date()
                var rows = DeviceOrder.sorted(wireless + bluetooth).compactMap { WidgetDevice($0, interval: interval) }
                if let battery {
                    rows.append(WidgetDevice(id: "mac", name: "MacBook", symbol: "macbook",
                                             level: WidgetLevel(battery.percent, charging: battery.isCharging),
                                             sampled: now, expires: now.addingTimeInterval(1800)))
                }
                self?.publish(WidgetSnapshot(written: now, devices: rows))
            }
    }

    private func publish(_ snapshot: WidgetSnapshot) {
        if let previous, !snapshot.shouldPublish(after: previous) { return }
        previous = snapshot
        writer.async { [url, logger, weak self] in
            do {
                try snapshot.save(to: url)
                WidgetCenter.shared.reloadAllTimelines()
            } catch {
                logger.error("Widget snapshot unavailable: \(error.localizedDescription, privacy: .private)")
                Task { @MainActor [weak self] in
                    if self?.previous?.written == snapshot.written { self?.previous = nil }
                }
            }
        }
    }

    func stop() {
        subscription?.cancel()
        writer.sync {
            try? FileManager.default.removeItem(at: url)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }
}
