import SwiftUI
import WidgetKit

private struct WidgetInk {
    var palette: HarborBatteryPalette
    var dark: Bool
    var mono: Bool
    var fg: Color { .primary }
    var sub: Color { fg.opacity(dark ? 0.78 : 0.68) }
    var track: Color { fg.opacity(dark ? 0.17 : 0.105) }

    func ink(_ n: Int?) -> Color { mono ? (n == nil ? sub : fg) : palette.ink(for: n, fallback: sub) }
    func fill(_ n: Int?) -> Color { mono ? fg : palette.fill(for: n, fallback: sub) }
}

extension WidgetDevice {
    fileprivate var spoken: String {
        guard let current else { return name + "，" + status }
        return name + "，" + (approximate ? "约" : "") + "\(current)%" + (charging ? "，充电中" : "")
    }

    fileprivate var clock: String {
        sampled?.formatted(date: .omitted, time: .shortened) ?? ""
    }
}

struct HarborFace: View {
    let design: HarborDesign
    let entry: HarborEntry
    let wide: Bool
    let monochrome: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.harborBatteryPalette) private var palette

    var body: some View {
        GeometryReader { geo in
            let width: CGFloat = wide ? 332 : 158
            let scale = min(geo.size.width / width, geo.size.height / 158)
            content.frame(width: width, height: 158)
                .scaleEffect(scale).position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }

    @ViewBuilder private var content: some View {
        let look = WidgetInk(palette: palette, dark: scheme == .dark, mono: monochrome)
        if let first = entry.rows.first {
            switch design {
            case .rings: Quartet(look: look, wide: wide, rows: entry.rows)
            case .ruler: Ruler(look: look, wide: wide, rows: entry.rows)
            case .tide: Tide(look: look, wide: wide, main: first, others: Array(entry.rows.dropFirst()))
            case .earbuds:
                if let parts = first.buds {
                    EarbudPair(look: look, wide: wide, device: first, parts: parts)
                } else {
                    empty
                }
            }
        } else {
            empty
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: design == .earbuds ? "earbuds" : "battery.0percent").font(.system(size: 26))
            Text(entry.needsApp ? "打开 BatteryHarbor" : design == .earbuds ? "暂无分耳读数" : "暂无电池设备")
                .font(.system(size: 13, weight: .semibold))
            Text(entry.needsApp ? "启动后更新电量" : design == .earbuds ? "请连接支持的耳机" : "连接设备后更新")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }.multilineTextAlignment(.center).padding(10)
    }
}

private struct GlyphView: View {
    let symbol: String
    var asset: String?
    let edge: CGFloat
    var weight: Font.Weight = .medium

    var body: some View {
        Group {
            if let asset, !asset.contains("/"),
                let url = Bundle.main.url(forResource: asset, withExtension: "png", subdirectory: "DeviceIcons"),
                let image = NSImage(contentsOf: url)
            {
                Image(nsImage: image).renderingMode(.template).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName: symbol).symbolRenderingMode(.monochrome).resizable().scaledToFit().fontWeight(weight)
                    .padding(edge * (symbol == "iphone" || symbol == "applewatch" ? 0.05 : 0))
            }
        }.frame(width: edge, height: edge).accessibilityHidden(true)
    }
}
private struct Bolt: View {
    var size: CGFloat
    var body: some View {
        Image(systemName: "bolt.fill").symbolRenderingMode(.monochrome).font(.system(size: size, weight: .bold))
    }
}
private struct Percent: View {
    let value: Int?
    let size: CGFloat
    var approximate = false
    var high = false
    var weight: Font.Weight = .semibold
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: high ? 1 : 0) {
            if value != nil && approximate {
                Text("≈").font(.system(size: size * 0.66, weight: weight, design: .rounded))
            }
            Text(value.map(String.init) ?? "—")
                .font(.system(size: size, weight: weight, design: .rounded)).monospacedDigit()
                .tracking(size > 32 ? -size * 0.043 : -size * 0.018)
            if value != nil {
                Text("%").font(.system(size: max(11, size * (high ? 0.47 : 0.72)), weight: weight, design: .rounded))
                    .baselineOffset(high ? size * 0.26 : 0)
            }
        }.lineLimit(1).fixedSize().accessibilityElement(children: .combine)
    }
}
private struct Rail: View {
    let pct: Int?
    let look: WidgetInk
    var thickness: CGFloat = 4
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                if pct == nil {
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: thickness / 2))
                        p.addLine(to: CGPoint(x: geo.size.width, y: thickness / 2))
                    }
                    .stroke(look.track, style: StrokeStyle(lineWidth: thickness * 0.7, lineCap: .round, dash: [2, 5]))
                } else {
                    Capsule().fill(look.track)
                }
                if let pct, pct > 0 {
                    Capsule().fill(look.fill(pct)).frame(width: max(thickness, geo.size.width * CGFloat(pct) / 100))
                }
            }
        }.frame(height: thickness).accessibilityHidden(true)
    }
}
// A charging bolt occupies a cut in the top of the track. All digits stay centred.
private struct BatteryRing: View {
    let d: WidgetDevice
    let look: WidgetInk
    let edge: CGFloat
    let stroke: CGFloat
    var body: some View {
        let cut: CGFloat = d.charging ? 0.046 : 0
        let val: CGFloat = CGFloat(d.current ?? 0) / 100
        let width = edge - stroke
        ZStack {
            Circle().trim(from: cut, to: 1 - cut)
                .stroke(look.track, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if val > 0 {
                Circle().trim(from: cut, to: cut + val * (1 - cut * 2))
                    .stroke(look.fill(d.current), style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            GlyphView(
                symbol: d.symbol, asset: d.asset,
                edge: edge * (d.asset == "keyboard" ? 0.54 : d.asset == "mouse" ? 0.5 : 0.48)
            )
            .foregroundStyle(look.fg.opacity(d.current == nil ? 0.55 : 0.96))
            if d.charging {
                Bolt(size: edge * 0.225).foregroundStyle(look.fill(d.current)).offset(y: -width / 2)
            }
        }.frame(width: width, height: width).frame(width: edge, height: edge)
    }
}

private struct Quartet: View {
    let look: WidgetInk
    let wide: Bool
    let rows: [WidgetDevice]

    private func cell(_ d: WidgetDevice) -> some View {
        let large = wide || rows.count == 1
        return VStack(spacing: large ? 6 : 2) {
            BatteryRing(d: d, look: look, edge: large ? 60 : 45, stroke: large ? 5.5 : 4)
            VStack(spacing: 0) {
                Percent(value: d.current, size: large ? 21 : 13.5, approximate: d.approximate)
                    .foregroundStyle(d.current.map { $0 < 20 } == true ? look.ink(d.current) : look.fg)
                if large || rows.count == 2 {
                    Text(d.name).font(.system(size: 11.5, weight: .medium))
                        .multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
                        .minimumScaleFactor(0.9).foregroundStyle(look.sub).padding(.horizontal, 3)
                }
            }
        }.frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore).accessibilityLabel(d.spoken)
    }

    var body: some View {
        if wide || rows.count <= 2 {
            HStack(spacing: 0) { ForEach(rows) { cell($0) } }.padding(.horizontal, 10)
        } else {
            VStack(spacing: 9) {
                HStack(spacing: 0) { ForEach(rows.prefix(2)) { cell($0) } }
                HStack(spacing: 0) { ForEach(rows.dropFirst(2)) { cell($0) } }
            }.padding(.horizontal, 9)
        }
    }
}
private struct Ruler: View {
    let look: WidgetInk
    let wide: Bool
    let rows: [WidgetDevice]
    @ViewBuilder func row(_ d: WidgetDevice) -> some View {
        let num = d.current
        let tint = look.ink(num)
        let label = Text(d.name)
            .font(.system(size: wide ? 13.5 : 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.88)
            .foregroundStyle(num == nil ? look.sub : look.fg)
        let reading = Percent(value: num, size: wide ? 16 : 14, approximate: d.approximate)
            .foregroundStyle(tint)
        HStack(spacing: wide ? 10 : 7) {
            GlyphView(symbol: d.symbol, asset: d.asset, edge: wide ? 19 : 17)
                .foregroundStyle(num == nil ? look.sub : look.fg)
            if wide {
                label.frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 5) {
                    if d.charging {
                        Bolt(size: 10).foregroundStyle(tint)
                    } else if num == nil {
                        Text(d.status).font(.system(size: 11, weight: .medium)).foregroundStyle(look.sub)
                    }
                    if num != nil { Rail(pct: num, look: look, thickness: 4.5).frame(width: 72) }
                }
                reading.frame(width: 45, alignment: .trailing)
            } else {
                VStack(spacing: 4) {
                    HStack(spacing: 2) {
                        label
                        Spacer(minLength: 1)
                        if d.charging { Bolt(size: 9).foregroundStyle(tint) }
                        reading
                    }
                    Rail(pct: num, look: look, thickness: 3)
                }
            }
        }
    }

    var body: some View {
        VStack(spacing: wide ? 0 : 15) {
            ForEach(rows.prefix(wide ? 4 : 3)) { d in
                row(d).frame(height: wide ? 32 : 30)
                    .accessibilityElement(children: .ignore).accessibilityLabel(d.spoken)
            }
        }.padding(.horizontal, wide ? 17 : 13)
    }
}
// Two sails and a curved hull, in the proportions of the app icon.
private struct Sails: Shape {
    func path(in r: CGRect) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + r.width * x, y: r.minY + r.height * y) }
        var p = Path()
        p.move(to: pt(0.225, 0.72))
        p.addLine(to: pt(0.495, 0.08))
        p.addLine(to: pt(0.495, 0.72))
        p.closeSubpath()
        p.move(to: pt(0.58, 0))
        p.addLine(to: pt(0.58, 0.72))
        p.addLine(to: pt(1, 0.72))
        p.closeSubpath()
        p.move(to: pt(0, 0.785))
        p.addLine(to: pt(0.98, 0.785))
        p.addCurve(to: pt(0, 0.785), control1: pt(0.75, 1.065), control2: pt(0.23, 1.065))
        p.closeSubpath()
        return p
    }
}
private struct Waterline: View {
    let look: WidgetInk
    let current: Int?
    let wide: Bool
    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let h = g.size.height
            let progress = CGFloat(current ?? 0) / 100
            let center: CGFloat = max(10, min(w - 10, w * progress))
            let amp: CGFloat = wide ? 2.2 : 1.8
            let y: (CGFloat) -> CGFloat = { x in
                h - 5 + amp * sin(CGFloat.pi * 2 * (x / w * (wide ? 2.25 : 1.4) - 0.11))
            }
            let wave = Path { p in
                p.move(to: .init(x: 0, y: y(0)))
                for i in 1...128 {
                    let x = CGFloat(i) * w / 128
                    p.addLine(to: .init(x: x, y: y(x)))
                }
            }
            let stroke = StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)
            ZStack(alignment: .topLeading) {
                wave.stroke(look.track, style: stroke)
                if current != nil {
                    if progress > 0 {
                        wave.trimmedPath(from: 0, to: progress).stroke(look.fill(current), style: stroke)
                    }
                    Sails().fill(look.fg).frame(width: 18, height: 12)
                        .position(x: center, y: y(center) - 10)
                }
            }.frame(width: w, height: h)
        }.frame(height: 24).accessibilityHidden(true)
    }
}
private struct Tide: View {
    let look: WidgetInk
    let wide: Bool
    let main: WidgetDevice
    let others: [WidgetDevice]
    var focus: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                GlyphView(symbol: main.symbol, asset: main.asset, edge: 17)
                Text(main.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.tail)
            }.foregroundStyle(look.fg)
            Spacer(minLength: 0)
            Percent(
                value: main.level.percent, size: main.level.percent == 100 || main.approximate ? 43 : 54,
                approximate: main.approximate, high: true, weight: .semibold
            )
            .foregroundStyle(
                main.current == nil
                    ? look.sub : (main.current.map { $0 < 20 } == true ? look.ink(main.current) : look.fg)
            )
            .frame(height: 57, alignment: .center)
            HStack(spacing: 4) {
                if main.current == nil && main.level.percent != nil {
                    Text("上次读数 · " + main.clock)
                } else if main.current == nil {
                    Text(main.status)
                } else if main.charging {
                    Bolt(size: 11)
                    Text("充电中")
                } else if let runtime = main.runtime {
                    Image(systemName: "hourglass").font(.system(size: 10, weight: .medium))
                    Text(runtime)
                } else {
                    Text(main.clock + " 更新")
                }
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(look.sub).lineLimit(1).minimumScaleFactor(0.83)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    var side: some View {
        VStack(spacing: 0) {
            ForEach(others) { d in
                HStack(spacing: 6) {
                    GlyphView(symbol: d.symbol, asset: d.asset, edge: 16)
                    Text(d.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.88)
                    Spacer(minLength: 1)
                    if d.charging { Bolt(size: 9).foregroundStyle(look.ink(d.current)) }
                    Percent(value: d.current, size: 14, approximate: d.approximate).foregroundStyle(look.ink(d.current))
                }.foregroundStyle(look.fg).frame(height: 32).accessibilityElement(children: .ignore).accessibilityLabel(
                    d.spoken)
            }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 16) {
                focus
                if wide && !others.isEmpty {
                    Rectangle().fill(look.track).frame(width: 0.5, height: 82)
                    side.frame(width: 146)
                }
            }
            Waterline(look: look, current: main.current, wide: wide)
        }.padding(.horizontal, wide ? 18 : 16).padding(.top, 18).padding(.bottom, 14)
    }
}
// Split ears with a single independent case reading. Missing components stay missing.

private struct EarbudPair: View {
    let look: WidgetInk
    let wide: Bool
    let device: WidgetDevice
    let parts: WidgetEarbuds

    private func value(_ part: WidgetEarbuds.Part) -> String {
        guard let value = part.level.percent else { return "暂无读数" }
        return "\(value)%" + (part.level.charging ? "，充电中" : "")
    }

    private func bud(_ part: WidgetEarbuds.Part, _ letter: String = "") -> some View {
        let level = part.level
        return VStack(spacing: wide ? 7 : 4) {
            ZStack {
                GlyphView(symbol: part.symbol, edge: wide ? 36 : 27, weight: .regular)
                if !letter.isEmpty {
                    Text(letter).font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(look.sub)
                        .offset(x: (letter == "L" ? 1 : -1) * (wide ? 17 : 13), y: wide ? 12 : 9)
                }
            }.foregroundStyle(level.percent == nil ? look.sub : look.fg)
            HStack(spacing: 2) {
                if level.charging { Bolt(size: wide ? 13 : 10) }
                Percent(value: level.percent, size: wide ? 23 : 17)
            }.foregroundStyle(look.ink(level.percent))
            Rail(pct: level.percent, look: look, thickness: wide ? 4.5 : 3.5).frame(width: wide ? 69 : 47)
        }.frame(maxWidth: .infinity)
    }

    var body: some View {
        let box = parts.box.level
        VStack(spacing: 0) {
            HStack {
                Text(device.name).font(.system(size: wide ? 15 : 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if wide {
                    Text(device.current == nil ? device.status : device.clock + " 更新")
                        .font(.system(size: 11.5, weight: .medium)).monospacedDigit().foregroundStyle(look.sub)
                        .fixedSize()
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                bud(parts.left, "L")
                bud(parts.right, "R")
                if wide { bud(parts.box) }
            }
            if !wide {
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    GlyphView(symbol: parts.box.symbol, edge: 19)
                    Rail(pct: box.percent, look: look, thickness: 3.5)
                    HStack(spacing: 2) {
                        if box.charging { Bolt(size: 10) }
                        Percent(value: box.percent, size: 14)
                    }.foregroundStyle(look.ink(box.percent))
                }
            }
        }.foregroundStyle(look.fg)
            .padding(.horizontal, wide ? 18 : 15).padding(.top, wide ? 16 : 14).padding(.bottom, wide ? 21 : 14)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                "\(device.name)，左耳 \(value(parts.left))，右耳 \(value(parts.right))，充电盒 \(value(parts.box))")
    }
}
