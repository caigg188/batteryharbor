import SwiftUI

struct HarborEarbudReadout: View {
    enum Placement { case menu, list, card }
    let family: AirPodsFamily?
    let levels: EarbudLevels
    let current: Bool
    let placement: Placement

    private var sizes: (digits: CGFloat, suffix: CGFloat, glyph: CGFloat, label: CGFloat) {
        switch placement {
        case .menu: (14.5, 10, 10.5, 8.5)
        case .list: (17.5, 12, 12, 9.5)
        case .card: (12.5, 9, 11, 9)
        }
    }

    var body: some View {
        if placement == .card {
            VStack(spacing: 5) {
                HStack(spacing: 10) {
                    cell(.left).frame(maxWidth: .infinity)
                    cell(.right).frame(maxWidth: .infinity)
                }
                cell(.chargingCase)
            }
        } else {
            HStack(spacing: placement == .menu ? 5 : 9) {
                ForEach(EarbudPart.allCases, id: \.self) { part in
                    cell(part).frame(width: placement == .menu ? 49 : 60)
                }
            }
            .fixedSize()
        }
    }

    private func cell(_ part: EarbudPart) -> some View {
        let reading = part.reading(in: levels)
        let value = reading.value
        let onPower = current && value != nil && reading.charging == true
        let color = HarborPanelInk.battery(percent: current ? value : nil)
        let state = value.map { "\(current ? "" : "上次电量 ")\($0)%" } ?? "暂无读数"

        let label = HStack(spacing: 1.5) {
            Image(systemName: family?.symbol(for: part) ?? part.genericSymbol)
                .symbolRenderingMode(.monochrome)
                .resizable().scaledToFit().frame(width: sizes.glyph, height: sizes.glyph)
                .foregroundStyle(HarborPanelInk.text)
            Text(part.label)
                .font(.system(size: sizes.label, weight: .medium))
                .foregroundStyle(HarborPanelInk.partLabel)
        }
        .fixedSize()

        let percentage = HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(verbatim: value.map(String.init) ?? "—")
                .font(.system(size: sizes.digits, weight: .semibold).monospacedDigit())
            if value != nil {
                Text("%").font(.system(size: sizes.suffix, weight: .semibold))
            }
        }
        .foregroundStyle(color)
        .fixedSize()

        let menu = placement == .menu
        let bar = HarborLevelBar(percent: value, color: color, height: menu ? 2.5 : 3,
                                 width: placement == .card ? nil : (menu ? 18 : 25),
                                 charge: onPower ? .charging : nil,
                                 boltSize: placement == .list ? 7 : 6, track: HarborPanelInk.track)
        return Group {
            if placement == .card {
                VStack(spacing: 0.5) {
                    HStack(spacing: 3) {
                        label
                        Spacer(minLength: 3)
                        percentage
                    }
                    bar
                }
            } else {
                VStack(spacing: menu ? 1.5 : 2) {
                    percentage
                    HStack(spacing: menu ? 1 : 2) {
                        label
                        bar
                    }
                    .fixedSize()
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(part.name)
        .accessibilityValue(onPower ? "\(state)，充电中" : state)
        .help("\(part.name) · \(state)\(onPower ? " · 充电中" : "")")
    }
}
