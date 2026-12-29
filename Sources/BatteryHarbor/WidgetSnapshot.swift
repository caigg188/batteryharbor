import Foundation

/// Shared by the app and the extension. Only display data crosses the process boundary.
struct WidgetLevel: Codable, Equatable, Sendable {
    var percent: Int?
    var charging: Bool

    init(_ value: Int?, charging: Bool? = nil) {
        percent = value.flatMap { (0...100).contains($0) ? $0 : nil }
        self.charging = percent != nil && charging == true
    }

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(data.decodeIfPresent(Int.self, forKey: .percent),
                      charging: data.decode(Bool.self, forKey: .charging))
    }
}

struct WidgetEarbuds: Codable, Equatable, Sendable {
    struct Part: Codable, Equatable, Sendable {
        var symbol: String
        var level: WidgetLevel
    }
    var left: Part
    var right: Part
    var box: Part
    var boxExpires: Date?
}

struct WidgetDevice: Codable, Equatable, Identifiable, Sendable {
    let id: String
    var name: String
    var symbol: String
    var asset: String?
    var level: WidgetLevel
    var approximate = false
    var online = true
    var sampled: Date?
    /// nil means there is no current reading. A previous value is only for the labelled history view.
    var expires: Date?
    var runtime: String?
    var buds: WidgetEarbuds?

    var current: Int? { expires == nil ? nil : level.percent }
    var charging: Bool { current != nil && level.charging }
    var status: String { !online ? "已离线" : level.percent == nil ? "暂无读数" : "读数已过期" }

    func evaluated(at date: Date) -> Self {
        var row = self
        if let end = buds?.boxExpires, end <= date {
            row.buds?.box.level = WidgetLevel(nil)
        }
        if !online || expires.map({ $0 > date }) != true || sampled.map({ $0 > date }) == true
            || !(0...100).contains(level.percent ?? -1) {
            row.expires = nil
            row.runtime = nil
            row.level.charging = false
            // Tide may explicitly label a recent reading with its original time.
            let recent = sampled.map { (0..<WidgetSnapshot.lifetime).contains(date.timeIntervalSince($0)) } ?? false
            if !recent || !(0...100).contains(level.percent ?? -1) {
                row.level.percent = nil
            }
            row.buds?.left.level = WidgetLevel(nil)
            row.buds?.right.level = WidgetLevel(nil)
            row.buds?.box.level = WidgetLevel(nil)
        }
        return row
    }
}

struct WidgetSnapshot: Codable, Sendable {
    static let relativePath = "Library/Application Support/BatteryHarbor/Widgets/snapshot-v1.json"
    static let lifetime: TimeInterval = 24 * 3600
    var written: Date
    var devices: [WidgetDevice]

    /// Resolve pinned slots first, then fill empty slots in the app's order, current readings first.
    /// A missing pinned device must not silently become another person's phone or headphones.
    func selection(at date: Date, slots: [String?], earsOnly: Bool = false) -> [WidgetDevice] {
        let rows = devices.filter { !earsOnly || $0.buds != nil }.map { $0.evaluated(at: date) }
        var taken = Set<String>()
        let pins = slots.map { id -> String? in
            guard let id, taken.insert(id).inserted else { return nil }
            return id
        }
        let pool = rows.filter { taken.insert($0.id).inserted }
        var automatic = (pool.filter { $0.current != nil } + pool.filter { $0.current == nil }).makeIterator()
        return pins.compactMap { id in
            guard let id else { return automatic.next() }
            return rows.first { $0.id == id } ?? WidgetDevice(
                id: id, name: "设备不可用", symbol: "questionmark.circle", level: WidgetLevel(nil), online: false
            )
        }
    }

    /// Expiration entries work even if the host quits unexpectedly or the next reload is delayed.
    func entryDates(from now: Date) -> [Date] {
        let end = written.addingTimeInterval(Self.lifetime)
        var dates: Set<Date> = [now]
        if end > now { dates.insert(end) }
        for device in devices {
            let historyEnd = device.sampled?.addingTimeInterval(Self.lifetime)
            for date in [device.expires, device.buds?.boxExpires, historyEnd].compactMap({ $0 })
                where date > now && date < end {
                dates.insert(date)
            }
        }
        return dates.sorted()
    }

    func valid(at date: Date) -> Bool {
        (0..<Self.lifetime).contains(date.timeIntervalSince(written))
    }

    static func load(from url: URL) -> Self? {
        guard let data = try? Data(contentsOf: url), data.count <= 2_000_000 else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func save(to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
