import AppIntents
import Darwin
import Foundation
import WidgetKit

enum WidgetStore {
    static func read() -> WidgetSnapshot? {
        // FileManager.homeDirectoryForCurrentUser resolves to the sandbox container here.
        // The extension has one file-specific, read-only entitlement under the user's real home.
        var user = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 16384)
        let home: String? = buffer.withUnsafeMutableBufferPointer { storage in
            guard getpwuid_r(getuid(), &user, storage.baseAddress!, storage.count, &result) == 0,
                  result != nil, let path = user.pw_dir else { return nil }
            return String(cString: path)
        }
        guard let home, home.hasPrefix("/") else { return nil }
        let url = URL(fileURLWithPath: home).appendingPathComponent(WidgetSnapshot.relativePath)
        guard let snapshot = WidgetSnapshot.load(from: url), snapshot.valid(at: Date()) else { return nil }
        return snapshot
    }
}

struct BatteryEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "电池设备"
    static let defaultQuery = BatteryQuery()
    let id: String
    let name: String
    let symbol: String
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: symbol))
    }

    init(_ device: WidgetDevice) {
        id = device.id
        name = device.name
        symbol = device.symbol
    }

    init(missing id: String) {
        self.id = id
        name = "设备不可用"
        symbol = "questionmark.circle"
    }
}

struct BatteryQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [BatteryEntity] {
        let devices = WidgetStore.read()?.devices ?? []
        return identifiers.map { id in
            devices.first(where: { $0.id == id }).map(BatteryEntity.init) ?? BatteryEntity(missing: id)
        }
    }

    func suggestedEntities() async throws -> [BatteryEntity] {
        (WidgetStore.read()?.devices ?? []).map(BatteryEntity.init)
    }
}

struct EarbudOptions: DynamicOptionsProvider {
    func results() async throws -> [BatteryEntity] {
        (WidgetStore.read()?.devices ?? []).filter { $0.buds != nil }.map(BatteryEntity.init)
    }
}

protocol HarborConfiguration: WidgetConfigurationIntent {
    var slots: [String?] { get }
}

struct DeviceSelection: HarborConfiguration {
    static let title: LocalizedStringResource = "选择设备"
    static let description = IntentDescription("留空时自动选择，优先显示有当前电量的设备。")
    @Parameter(title: "第一台") var first: BatteryEntity?
    @Parameter(title: "第二台") var second: BatteryEntity?
    @Parameter(title: "第三台") var third: BatteryEntity?
    @Parameter(title: "第四台") var fourth: BatteryEntity?
    var slots: [String?] { [first?.id, second?.id, third?.id, fourth?.id] }
}

struct RulerSelection: HarborConfiguration {
    static let title: LocalizedStringResource = "选择设备"
    @Parameter(title: "第一台") var first: BatteryEntity?
    @Parameter(title: "第二台") var second: BatteryEntity?
    @Parameter(title: "第三台") var third: BatteryEntity?
    @Parameter(title: "第四台") var fourth: BatteryEntity?
    var slots: [String?] { [first?.id, second?.id, third?.id, fourth?.id] }

    static var parameterSummary: some ParameterSummary {
        When(widgetFamily: .equalTo, .systemSmall) {
            Summary {
                \.$first
                \.$second
                \.$third
            }
        } otherwise: {
            Summary {
                \.$first
                \.$second
                \.$third
                \.$fourth
            }
        }
    }
}

struct TideSelection: HarborConfiguration {
    static let title: LocalizedStringResource = "选择关注的设备"
    @Parameter(title: "主要设备") var first: BatteryEntity?
    @Parameter(title: "第二台") var second: BatteryEntity?
    @Parameter(title: "第三台") var third: BatteryEntity?
    @Parameter(title: "第四台") var fourth: BatteryEntity?
    var slots: [String?] { [first?.id, second?.id, third?.id, fourth?.id] }

    static var parameterSummary: some ParameterSummary {
        When(widgetFamily: .equalTo, .systemSmall) {
            Summary { \.$first }
        } otherwise: {
            Summary {
                \.$first
                \.$second
                \.$third
                \.$fourth
            }
        }
    }
}

struct EarbudSelection: HarborConfiguration {
    static let title: LocalizedStringResource = "选择耳机"
    @Parameter(title: "分耳设备", optionsProvider: EarbudOptions()) var device: BatteryEntity?
    var slots: [String?] { [device?.id] }
}
