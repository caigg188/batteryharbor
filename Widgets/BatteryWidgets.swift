import SwiftUI
import WidgetKit

enum HarborDesign: String {
    case rings, ruler, tide, earbuds

    var title: LocalizedStringKey {
        switch self {
        case .rings: "四环"
        case .ruler: "电量尺"
        case .tide: "潮汐"
        case .earbuds: "分耳"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .rings: "一眼查看最多四台设备的电量和充电状态。"
        case .ruler: "按名称查看设备电量，小号显示三台，中号显示四台。"
        case .tide: "关注常用设备，帆船位置表示剩余电量。有可靠估算时显示续航。"
        case .earbuds: "分别查看左耳、右耳和充电盒的电量。"
        }
    }
}

struct HarborEntry: TimelineEntry {
    let date: Date
    var rows: [WidgetDevice]
    var needsApp = false

    static func preview(_ design: HarborDesign) -> Self {
        let date = Date()
        let end = date.addingTimeInterval(1800)
        if design == .earbuds {
            let parts = WidgetEarbuds(
                left: .init(symbol: "airpodpro.left", level: WidgetLevel(86)),
                right: .init(symbol: "airpodpro.right", level: WidgetLevel(72)),
                box: .init(symbol: "airpodspro.chargingcase.wireless.fill", level: WidgetLevel(35, charging: true)))
            return Self(date: date, rows: [
                WidgetDevice(id: "buds", name: "AirPods Pro", symbol: "airpodspro", level: WidgetLevel(35),
                             sampled: date, expires: end, buds: parts)
            ])
        }
        return Self(date: date, rows: [
            WidgetDevice(id: "mouse", name: "MX Master 4", symbol: "computermouse", asset: "mouse",
                         level: WidgetLevel(86), sampled: date, expires: end, runtime: "约 38 小时"),
            WidgetDevice(id: "keyboard", name: "Keychron K3 Max", symbol: "keyboard", asset: "keyboard",
                         level: WidgetLevel(72, charging: true), sampled: date, expires: end),
            WidgetDevice(id: "phone", name: "iPhone 16 Pro", symbol: "iphone", level: WidgetLevel(54),
                         sampled: date, expires: end),
            WidgetDevice(id: "watch", name: "Apple Watch", symbol: "applewatch", level: WidgetLevel(18),
                         sampled: date, expires: end)
        ])
    }
}

struct HarborProvider<Intent: HarborConfiguration>: AppIntentTimelineProvider {
    let design: HarborDesign

    // Resizing a widget can leave selections from the previous family in its intent.
    private func slots(_ configuration: Intent, in context: Context) -> [String?] {
        guard context.family == .systemSmall else { return configuration.slots }
        switch design {
        case .tide: return Array(configuration.slots.prefix(1))
        case .ruler: return Array(configuration.slots.prefix(3))
        default: return configuration.slots
        }
    }

    func placeholder(in context: Context) -> HarborEntry { .preview(design) }

    func snapshot(for configuration: Intent, in context: Context) async -> HarborEntry {
        if context.isPreview { return .preview(design) }
        return entry(WidgetStore.read(), slots(configuration, in: context), at: Date())
    }

    func timeline(for configuration: Intent, in context: Context) async -> Timeline<HarborEntry> {
        let data = WidgetStore.read()
        let now = Date()
        let dates = data?.entryDates(from: now) ?? [now]
        let chosen = slots(configuration, in: context)
        var entries: [HarborEntry] = []
        for date in dates {
            let next = entry(data, chosen, at: date)
            if let last = entries.last, next.rows == last.rows, next.needsApp == last.needsApp { continue }
            entries.append(next)
        }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60)))
    }

    private func entry(_ snapshot: WidgetSnapshot?, _ slots: [String?], at date: Date) -> HarborEntry {
        guard let snapshot, snapshot.valid(at: date) else { return HarborEntry(date: date, rows: [], needsApp: true) }
        let rows = snapshot.selection(at: date, slots: slots, earsOnly: design == .earbuds)
        return HarborEntry(date: date, rows: rows)
    }
}

private struct WidgetContent: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorScheme) private var scheme
    let design: HarborDesign
    let entry: HarborEntry

    var body: some View {
        HarborFace(design: design, entry: entry, wide: family == .systemMedium, monochrome: mode != .fullColor)
            .containerBackground(for: .widget) {
                if solid {
                    scheme == .dark ? Color(hex: 0x202024) : Color.white
                } else {
                    Rectangle().fill(.regularMaterial)
                }
            }
    }
}

@MainActor
private func configuration<Intent: HarborConfiguration>(_ design: HarborDesign, _ intent: Intent.Type) -> some WidgetConfiguration {
    AppIntentConfiguration(kind: "BatteryHarbor." + design.rawValue, intent: intent,
                           provider: HarborProvider<Intent>(design: design)) { entry in
        WidgetContent(design: design, entry: entry)
    }
    .configurationDisplayName(Text(design.title))
    .description(Text(design.detail))
    .supportedFamilies([.systemSmall, .systemMedium])
    .contentMarginsDisabled()
}

struct RingsWidget: Widget {
    var body: some WidgetConfiguration { configuration(.rings, DeviceSelection.self) }
}
struct RulerWidget: Widget {
    var body: some WidgetConfiguration { configuration(.ruler, RulerSelection.self) }
}
struct TideWidget: Widget {
    var body: some WidgetConfiguration { configuration(.tide, TideSelection.self) }
}
struct EarbudsWidget: Widget {
    var body: some WidgetConfiguration { configuration(.earbuds, EarbudSelection.self) }
}

@main
struct BatteryHarborWidgets: WidgetBundle {
    var body: some Widget {
        RingsWidget()
        RulerWidget()
        TideWidget()
        EarbudsWidget()
    }
}
