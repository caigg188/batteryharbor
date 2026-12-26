import AppKit
import SwiftUI
import BatteryHarborCore

// MARK: - Tokens (BoardUI neutral scale + semantic feedback colors)

enum HarborColor {
    static let canvas = Color.adaptive(light: 0xF4F5F7, dark: 0x121214)
    static let surface = Color.adaptive(light: 0xFFFFFF, dark: 0x202024)
    static let surfaceSubtle = Color.adaptive(light: 0xF7F8FA, dark: 0x26262B)
    static let surfaceRaised = Color.adaptive(light: 0xFFFFFF, dark: 0x2B2B31)
    static let ink = Color.adaptive(light: 0x121212, dark: 0xF5F5F5)
    static let secondary = Color.adaptive(light: 0x33363E, dark: 0xD5D7DD)
    static let lightTertiary: UInt32 = 0x464951
    static let darkTertiary: UInt32 = 0xB8BDC7
    static let tertiary = Color.adaptive(light: lightTertiary, dark: darkTertiary)
    static let hairline = Color.dynamic(light: NSColor(hex: 0x121212, alpha: 0.08),
                                       dark: NSColor(hex: 0xFFFFFF, alpha: 0.14))
    static let hairlineStrong = Color.dynamic(light: NSColor(hex: 0x121212, alpha: 0.14),
                                              dark: NSColor(hex: 0xFFFFFF, alpha: 0.22))
    static let sidebar = Color.dynamic(light: NSColor(hex: 0xFFFFFF, alpha: 0.58),
                                       dark: NSColor(hex: 0x1A1A1D, alpha: 0.62))
    static let innerGlass = Color.dynamic(light: NSColor(hex: 0xFFFFFF, alpha: 0.30),
                                          dark: NSColor(hex: 0xFFFFFF, alpha: 0.08))
    static let shadow = Color.black.opacity(0.08)
}

/// Foregrounds shared by the glass panel and the compact device readouts.
enum HarborPanelInk {
    static let title = Color.adaptive(light: 0x121B23, dark: 0xF7F9FB)
    static let text = Color.adaptive(light: 0x354352, dark: 0xD8E1E8)
    static let muted = Color.adaptive(light: 0x475463, dark: 0xC1CFD8)
    static let partLabel = Color.adaptive(light: 0x52606E, dark: 0xB5C3CD)
    static let green = Color.adaptive(light: 0x075F3D, dark: 0x76E9AD)
    static let amber = Color.adaptive(light: 0x794300, dark: 0xFFCF87)
    static let track = Color.dynamic(light: NSColor(hex: 0x405457, alpha: 0.17),
                                     dark: NSColor(hex: 0xA3BCC1, alpha: 0.26))
}

extension Color {
    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
}

// MARK: - Environment

private struct HarborMaterialOnlyKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Offscreen `cacheDisplay` cannot composite native Liquid Glass; snapshots use material.
    var harborMaterialOnly: Bool {
        get { self[HarborMaterialOnlyKey.self] }
        set { self[HarborMaterialOnlyKey.self] = newValue }
    }
}

private struct HarborOffscreenKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var harborOffscreen: Bool {
        get { self[HarborOffscreenKey.self] }
        set { self[HarborOffscreenKey.self] = newValue }
    }
}

/// ImageRenderer cannot capture the platform scroll host. Reuse the same content, laid
/// out and clipped at the top of the viewport, for static offscreen snapshots only.
struct HarborScrollSurface<Content: View>: View {
    @Environment(\.harborOffscreen) private var offscreen
    var compactScroller = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        if offscreen {
            GeometryReader { viewport in
                content().frame(width: viewport.size.width, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: viewport.size.width, height: viewport.size.height, alignment: .topLeading)
                    .clipped()
            }
        } else {
            ScrollView {
                content()
                    .background(HarborScrollViewConfigurator(compactScroller: compactScroller))
            }
        }
    }
}

/// SwiftUI's macOS `ScrollView` is an `NSScrollView`, and an `NSScrollView` draws its opaque
/// `controlBackgroundColor` until SwiftUI clears it. During a page swap that first frame can
/// surface as a white band over the wallpaper; clear the flag as soon as the host joins the
/// hierarchy. Zero-sized and invisible: it exists only to reach the ancestor scroll view.
private struct HarborScrollViewConfigurator: NSViewRepresentable {
    let compactScroller: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let coordinator = context.coordinator
        DispatchQueue.main.async { [weak view, weak coordinator] in
            guard let view else { return }
            var ancestor = view.superview
            while let current = ancestor {
                if let scroll = current as? NSScrollView {
                    scroll.drawsBackground = false
                    scroll.backgroundColor = .clear
                    if compactScroller { coordinator?.useCompactScroller(in: scroll) }
                    break
                }
                ancestor = current.superview
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    @MainActor
    final class Coordinator {
        private var styleObservation: NSKeyValueObservation?

        func useCompactScroller(in scroll: NSScrollView) {
            // The hosting scroll view can restore the system style after its initial layout.
            styleObservation = scroll.observe(\.scrollerStyle) { scroll, _ in
                DispatchQueue.main.async { [weak scroll] in
                    if let scroll { Self.applyCompactStyle(to: scroll) }
                }
            }
            Self.applyCompactStyle(to: scroll)
        }

        private static func applyCompactStyle(to scroll: NSScrollView) {
            let alwaysVisible = UserDefaults.standard.string(forKey: "AppleShowScrollBars") == "Always"
            let style: NSScroller.Style = alwaysVisible ? .legacy : .overlay
            if scroll.scrollerStyle != style {
                scroll.scrollerStyle = style
            }
            if let scroller = scroll.verticalScroller, scroller.controlSize != .small {
                scroller.controlSize = .small
                scroll.tile()
            }
        }
    }
}

/// Holds the value a DDC slider is showing while the hardware is still catching up.
///
/// DDC writes are serial and verified with a read-back, so the measured value can be a
/// second behind the mouse. Binding a slider directly to the measured value makes the
/// thumb jump back to that stale number every time the store publishes. This state keeps
/// the requested value on screen immediately, follows any measured confirmation, and
/// clears itself after a short grace period if the display never confirms.
@MainActor
final class DDCSliderState: ObservableObject {
    @Published private(set) var requestedValue: Double?
    private(set) var isEditing = false
    private var settleTask: Task<Void, Never>?
    private let settleDelay: Duration

    init(settleDelay: Duration = .seconds(2)) {
        self.settleDelay = settleDelay
    }

    var isPending: Bool { requestedValue != nil }

    func displayed(measured: Double?) -> Double? {
        requestedValue ?? measured
    }

    func userChanged(to value: Double) {
        requestedValue = value
        if !isEditing { scheduleSettle() }
    }

    func beginEditing() {
        isEditing = true
        settleTask?.cancel()
        settleTask = nil
    }

    func endEditing() {
        guard isEditing else { return }
        isEditing = false
        scheduleSettle()
    }

    /// A measured value wins only when it confirms the request or the control goes away.
    /// Stale readings that arrive while the user is still dragging must not move the thumb.
    func synchronize(with measured: Double?) {
        guard let requestedValue else { return }
        guard let measured else { clear(); return }
        // A matching reading is a real confirmation even while the drag is still active;
        // clearing to the same value cannot move the thumb. A different reading is stale
        // until the user lets go, so it must not pull the thumb backwards.
        if abs(measured - requestedValue) <= 0.75 {
            clear()
        }
    }

    private func scheduleSettle() {
        settleTask?.cancel()
        let delay = settleDelay
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, !self.isEditing else { return }
            self.requestedValue = nil
            self.settleTask = nil
        }
    }

    private func clear() {
        settleTask?.cancel()
        settleTask = nil
        requestedValue = nil
    }
}

/// Interactive on macOS; a read-only drawing of the confirmed value in demo PNGs.
struct HarborDDCSlider: View {
    @Environment(\.harborOffscreen) private var offscreen
    @Binding var value: Double
    let label: String
    let tint: Color
    var mini = false
    var onEditingChanged: (Bool) -> Void = { _ in }

    var body: some View {
        if offscreen {
            let thumb: CGFloat = mini ? 5 : 10
            GeometryReader { proxy in
                let range = max(0, proxy.size.width - thumb)
                let fraction = min(1, max(0, value / 100))
                let progress = range * fraction
                ZStack(alignment: .leading) {
                    Capsule().fill(HarborColor.hairlineStrong).frame(height: 4)
                    Capsule().fill(tint).frame(width: progress + thumb / 2, height: 4)
                    Circle().fill(HarborColor.surface).frame(width: thumb, height: thumb)
                        .shadow(color: .black.opacity(0.16), radius: 1).offset(x: progress)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: mini ? 14 : 18)
        } else {
            Slider(value: $value, in: 0...100, onEditingChanged: onEditingChanged) { Text(label) }
                .labelsHidden()
                .controlSize(mini ? .mini : .small)
                .tint(tint)
        }
    }
}

/// A small, shared motion vocabulary. macOS animates its own chrome at 0.25s, so the
/// value changes land there; hover has to be quicker than the rest, and selection moves
/// keep a short spring so they still feel physical.
///
/// Navigation settles the selected row and the incoming page together. A full-opacity
/// entrance lets the shared scroll view replace the outgoing content immediately.
enum HarborMotion {
    static let hover = Animation.easeOut(duration: 0.16)
    static let value = Animation.easeInOut(duration: 0.25)
    static let selection = Animation.spring(response: 0.26, dampingFraction: 0.90)
    static let list = Animation.spring(response: 0.26, dampingFraction: 0.90)
    static let navigation = Animation.easeOut(duration: 0.16)
}

// MARK: - Aurora

struct HarborAurora: View {
    let palette: ThemePalette
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            HarborColor.canvas
            RadialGradient(colors: [palette.accent.opacity(scheme == .dark ? 0.18 : 0.14), .clear],
                           center: .topLeading, startRadius: 20, endRadius: 620)
            RadialGradient(colors: [Color(hex: 0x1BB4CE).opacity(scheme == .dark ? 0.10 : 0.10), .clear],
                           center: .topTrailing, startRadius: 10, endRadius: 600)
            RadialGradient(colors: [Color(hex: 0xF09E38).opacity(scheme == .dark ? 0.05 : 0.07), .clear],
                           center: .bottomTrailing, startRadius: 10, endRadius: 540)
            LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.02 : 0.24), .clear],
                           startPoint: .top, endPoint: .center)
        }
        .ignoresSafeArea()
    }
}

/// The wallpaper and its previews share the user's blur and dim settings.
struct HarborWallpaperBackdrop: View {
    let image: NSImage?
    let wash: BackgroundWash?
    let sample: HarborImageSample?
    let blur: Double
    let dim: Double
    var miniature = false

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width + blur * 2
            let height = geo.size.height + blur * 2
            Group {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                } else if let wash {
                    HarborWashArtwork(wash: wash, detailed: !miniature)
                }
            }
            // Overscan so the blur never fades the window edges.
            .frame(width: width, height: height)
            .clipped()
            .blur(radius: blur)
            .offset(x: -blur, y: -blur)
        }
        .clipped()
        .background(sample.map { Color(nsColor: $0.averageColor) } ?? wash?.fallbackColor ?? HarborColor.canvas)
        .overlay(Color.black.opacity(dim))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Surface material

enum HarborSurfaceMaterial: Hashable {
    case liquidGlass, classic, solid

    static var supportsLiquidGlass: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    init(preference: InterfaceMaterial, reduceTransparency: Bool, supportsLiquidGlass: Bool) {
        if preference == .solid || reduceTransparency {
            self = .solid
        } else {
            self = supportsLiquidGlass ? .liquidGlass : .classic
        }
    }
}

private struct HarborSurfaceMaterialKey: EnvironmentKey {
    static let defaultValue: HarborSurfaceMaterial = .classic
}

extension EnvironmentValues {
    var harborSurfaceMaterial: HarborSurfaceMaterial {
        get { self[HarborSurfaceMaterialKey.self] }
        set { self[HarborSurfaceMaterialKey.self] = newValue }
    }
}

/// Foreground surfaces provide contrast where they hold content, leaving the wallpaper in
/// the gaps drawn at the user's chosen brightness and blur.
struct HarborWallpaperSurface: ShapeStyle {
    var base = HarborColor.surface

    func resolve(in environment: EnvironmentValues) -> Color {
        if environment.harborSurfaceMaterial == .solid || environment.colorSchemeContrast == .increased {
            return base
        }
        return base.opacity(environment.colorScheme == .dark ? 0.86 : 0.76)
    }
}

struct HarborWallpaperTextSource {
    let sample: HarborImageSample?
    let fallbackBrightness: Double
    let blur: Double
    let dim: Double
}

private enum HarborWallpaperSpace { case canvas }

private struct HarborWallpaperTextSourceKey: EnvironmentKey {
    static let defaultValue: HarborWallpaperTextSource? = nil
}

private extension EnvironmentValues {
    var harborWallpaperTextSource: HarborWallpaperTextSource? {
        get { self[HarborWallpaperTextSourceKey.self] }
        set { self[HarborWallpaperTextSourceKey.self] = newValue }
    }
}

extension View {
    func harborWallpaperTextSource(_ source: HarborWallpaperTextSource?) -> some View {
        environment(\.harborWallpaperTextSource, source)
            .coordinateSpace(.named(HarborWallpaperSpace.canvas))
    }
}

private struct HarborWallpaperPlacement: Equatable, Sendable {
    let frame: CGRect
    let canvas: CGSize
}

/// Samples the wallpaper beneath the view so headings and glass controls can share a palette.
private struct HarborWallpaperForeground<Content: View>: View {
    @Environment(\.harborWallpaperTextSource) private var source
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var placement: HarborWallpaperPlacement?
    var horizontalInset: CGFloat = 0
    @ViewBuilder var content: (_ ink: HarborWallpaperInk?) -> Content

    var body: some View {
        if let source {
            content(ink(from: source))
                .onGeometryChange(for: HarborWallpaperPlacement?.self) { geometry in
                    let space = NamedCoordinateSpace.named(HarborWallpaperSpace.canvas)
                    guard let bounds = geometry.bounds(of: space), !bounds.isEmpty else { return nil }
                    // A few points of scroll movement within the same sample don't need a redraw.
                    let frame = geometry.frame(in: space)
                    let origin = CGPoint(x: (frame.minX / 4).rounded() * 4, y: (frame.minY / 4).rounded() * 4)
                    return HarborWallpaperPlacement(frame: CGRect(origin: origin, size: frame.size), canvas: bounds.size)
                } action: { placement = $0 }
        } else {
            content(nil)
        }
    }

    private func ink(from source: HarborWallpaperTextSource) -> HarborWallpaperInk {
        var luminances: [Double] = []
        if let placement, let grid = source.sample?.grid {
            let textFrame = placement.frame.insetBy(dx: horizontalInset, dy: 0)
            luminances = grid.luminances(behind: textFrame, in: placement.canvas,
                                         blur: source.blur, dim: source.dim)
        }
        if luminances.isEmpty {
            let brightness = (source.sample?.luminance ?? source.fallbackBrightness) * (1 - source.dim)
            let gray = UInt32((brightness * 255).rounded()) * 0x010101
            luminances = [ThemePalette.luminance(gray)]
        }
        return HarborWallpaperInk(luminances: luminances, minimumContrast: contrast == .increased ? 7 : 4.5)
    }
}

struct HarborWallpaperHeading<Content: View>: View {
    @ViewBuilder var content: (_ primary: Color, _ secondary: Color) -> Content

    var body: some View {
        HarborWallpaperForeground { ink in
            content(ink.map { Color(hex: $0.primary) } ?? HarborColor.ink,
                    ink.map { Color(hex: $0.secondary) } ?? HarborColor.secondary)
        }
    }
}

/// The data layer uses a denser material with a quiet border so values remain readable.
struct HarborPaper: ViewModifier {
    var radius: CGFloat = 16
    var base: Color = HarborColor.surface

    @Environment(\.colorScheme) private var scheme
    @Environment(\.harborMaterialOnly) private var materialOnly
    @Environment(\.harborOnBackdrop) private var onBackdrop
    @Environment(\.harborSurfaceMaterial) private var surfaceMaterial
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .clipShape(shape)
            .background {
                ZStack {
                    if reduceTransparency || surfaceMaterial == .solid {
                        shape.fill(base)
                    } else if onBackdrop {
                        shape.fill(HarborWallpaperSurface(base: base))
                    } else if materialOnly {
                        // Offscreen snapshots cannot composite a material.
                        shape.fill(base.opacity(0.90))
                        shape.fill(Color.white.opacity(scheme == .dark ? 0.03 : 0.04))
                    } else {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(base.opacity(scheme == .dark ? 0.56 : 0.72))
                        shape.fill(Color.white.opacity(scheme == .dark ? 0.03 : 0.05))
                    }
                }
                .shadow(color: .black.opacity(0.06), radius: 8, y: 3)
            }
            .overlay {
                shape.strokeBorder(contrast == .increased ? HarborColor.hairlineStrong : HarborColor.hairline,
                                   lineWidth: contrast == .increased ? 1.5 : 1)
            }
    }
}

extension View {
    func harborCard(radius: CGFloat = 16, fill: Color = HarborColor.surface) -> some View {
        modifier(HarborPaper(radius: radius, base: fill))
    }
}

struct HarborVisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar
    var blending: NSVisualEffectView.BlendingMode = .withinWindow
    var cornerRadius: CGFloat = 0

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blending
        view.state = .followsWindowActiveState
        if cornerRadius > 0 {
            view.wantsLayer = true
            view.layer?.cornerRadius = cornerRadius
            view.layer?.cornerCurve = .continuous
            view.layer?.masksToBounds = true
        }
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blending
        if cornerRadius > 0 {
            view.wantsLayer = true
            view.layer?.cornerRadius = cornerRadius
            view.layer?.cornerCurve = .continuous
            view.layer?.masksToBounds = true
        }
    }
}

// MARK: - Controls

struct HarborLevelBar: View {
    let percent: Int?
    var height: CGFloat = 4
    var width: CGFloat? = nil
    var charge: ChargeState? = nil
    var boltSize: CGFloat = 8
    var isCurrent = true
    var reservesBoltSpace = true
    @Environment(\.harborBatteryPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.harborAnimationsEnabled) private var animationsEnabled
    @Environment(\.harborOffscreen) private var offscreen

    func showsSweep(visible: Bool, reduceMotion: Bool, offscreen: Bool) -> Bool {
        isCurrent && visible && !reduceMotion && !offscreen && charge == .charging && (1..<100).contains(percent ?? 0)
    }

    var body: some View {
        let showsBolt = isCurrent && percent != nil && (charge == .charging || charge == .full)
        HStack(spacing: 2) {
            if showsBolt || reservesBoltSpace {
                ZStack {
                    if showsBolt {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: boltSize, weight: .semibold))
                            .foregroundStyle(palette.fill(for: percent))
                    }
                }
                .frame(width: ceil(boltSize * 0.75), height: boltSize)
            }
            GeometryReader { geo in
                HarborBatteryRail(percent: percent, width: geo.size.width, height: height,
                                  track: HarborPanelInk.track, isCurrent: isCurrent,
                                  showsSweep: showsSweep(visible: animationsEnabled, reduceMotion: reduceMotion,
                                                         offscreen: offscreen))
            }
            .frame(width: width, height: height)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityHidden(true)
    }
}

/// Leave a small gap in the empty portion so the fill never needs an outline.
struct HarborBatteryRail: View {
    let percent: Int?
    let width: CGFloat
    let height: CGFloat
    var track: Color = HarborColor.ink.opacity(0.10)
    var isCurrent = true
    var showsSweep = false
    @Environment(\.harborBatteryPalette) private var palette

    var body: some View {
        let filled = width * CGFloat(min(100, max(0, percent ?? 0))) / 100
        let gap: CGFloat = filled > 0 ? (width <= 25 ? 1 : 1.5) : 0
        ZStack(alignment: .leading) {
            Capsule()
                .fill(palette.emptyTrack ?? track)
                .frame(width: max(0, width - filled - gap))
                .frame(maxWidth: .infinity, alignment: .trailing)
            if filled > 0 {
                Capsule()
                    .fill(palette.fill(for: isCurrent ? percent : nil))
                    .overlay {
                        if showsSweep { HarborChargeSweep().allowsHitTesting(false) }
                    }
                    .frame(width: filled)
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}

struct HarborSlider: View {
    @Binding var value: Double
    var tint: Color
    var enabled = true
    var label: String
    var range: ClosedRange<Double> = 0...100

    @State private var dragging = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            let knob: CGFloat = 12
            let span = max(1, geo.size.width - knob)
            let fraction = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            let x = span * min(max(fraction, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(HarborColor.ink.opacity(0.08)).frame(height: 4)
                Capsule()
                    .fill(LinearGradient(colors: [tint.opacity(0.72), tint],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: knob / 2 + x, height: 4)
                Circle()
                    .fill(.white)
                    .overlay(Circle().strokeBorder(.black.opacity(0.06), lineWidth: 0.5))
                    .shadow(color: .black.opacity(dragging ? 0.22 : 0.14), radius: dragging ? 3 : 2, y: 1)
                    .frame(width: knob, height: knob)
                    .offset(x: x)
            }
            .frame(height: 18)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { event in
                        guard enabled else { return }
                        dragging = true
                        let position = min(max(event.location.x - knob / 2, 0), span)
                        value = range.lowerBound + (position / span) * (range.upperBound - range.lowerBound)
                    }
                    .onEnded { _ in dragging = false }
            )
        }
        .frame(height: 18)
        .opacity(enabled ? 1 : 0.42)
        .allowsHitTesting(enabled)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int(value))%")
        .accessibilityAdjustableAction { direction in
            guard enabled else { return }
            switch direction {
            case .increment: value = min(range.upperBound, value + 5)
            case .decrement: value = max(range.lowerBound, value - 5)
            @unknown default: break
            }
        }
    }
}

struct HarborIconTile: View {
    let device: UIDevice
    var size: CGFloat = 38
    var tint: Color

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.31, style: .continuous)
            .fill(tint.opacity(0.12))
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.31, style: .continuous)
                    .strokeBorder(tint.opacity(0.08), lineWidth: 1)
            }
            .frame(width: size, height: size)
            .overlay(DeviceGlyph(device: device, size: size * 0.56, tint: tint))
            .accessibilityHidden(true)
    }
}

struct HarborRing: View {
    let progress: Double
    var tint: Color
    var lineWidth: CGFloat = 6.5
    var size: CGFloat = 68

    /// Starts at zero and sweeps to the first real reading, then follows updates.
    @State private var drawn: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var target: Double { max(0, min(progress, 1)) }

    var body: some View {
        ZStack {
            Circle().strokeBorder(HarborColor.ink.opacity(0.11), lineWidth: lineWidth)
            Circle()
                .inset(by: lineWidth / 2)
                .trim(from: 0, to: max(0.0001, drawn))
                .stroke(LinearGradient(colors: [tint.opacity(0.55), tint],
                                       startPoint: .top, endPoint: .bottom),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .onAppear {
            if reduceMotion {
                drawn = target
            } else {
                drawn = 0
                withAnimation(.easeOut(duration: 0.85)) { drawn = target }
            }
        }
        .onChange(of: target) { _, newValue in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { drawn = newValue }
        }
    }
}

struct HarborGlassButtonStyle: ButtonStyle {
    var tint: Color = .white
    var height: CGFloat = 30
    var inChrome = false
    @Environment(\.harborOnBackdrop) private var onBackdrop
    @Environment(\.harborSurfaceMaterial) private var surfaceMaterial
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 26.0, *), inChrome, surfaceMaterial == .liquidGlass {
            let horizontalPadding = HarborSpacing.compact
            HarborWallpaperForeground(horizontalInset: horizontalPadding) { ink in
                // The regular glass keeps its window appearance. Tint its surface to
                // match the locally selected ink even inside a pinned light or dark window.
                let glassTint = ink.map {
                    $0.usesLightInk ? Color.black.opacity(0.50) : Color.white.opacity(0.40)
                }
                configuration.label
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ink.map { Color(hex: $0.primary) } ?? Color.primary)
                    .padding(.horizontal, horizontalPadding)
                    .frame(height: height)
                    .contentShape(Capsule())
                    .glassEffect(.regular.tint(glassTint).interactive(!reduceMotion), in: Capsule())
            }
        } else {
            materialButton(configuration)
        }
    }

    private func materialButton(_ configuration: Configuration) -> some View {
        let opaque = onBackdrop || surfaceMaterial == .solid
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return configuration.label
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(HarborColor.ink)
            .padding(.horizontal, HarborSpacing.compact)
            .frame(height: height)
            .background {
                shape
                    .fill(HarborColor.surface.opacity(opaque ? 1 : 0.96))
                    .overlay(shape.fill(tint.opacity(opaque ? 0.04 : 0.10)))
                    .shadow(color: .black.opacity(0.10), radius: 5, y: 2)
            }
            .overlay(shape.strokeBorder(contrast == .increased ? HarborColor.hairlineStrong : HarborColor.hairline,
                                        lineWidth: contrast == .increased ? 1.5 : 1))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.8),
                       value: configuration.isPressed)
    }
}

struct HarborPrimaryButtonStyle: ButtonStyle {
    var tint: Color
    var height: CGFloat = 30

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, HarborSpacing.compact)
            .frame(height: height)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LinearGradient(colors: [tint.opacity(0.92), tint],
                                         startPoint: .top, endPoint: .bottom))
            )
            .shadow(color: tint.opacity(0.28), radius: 6, y: 3)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

/// A small themed switch. Native `Toggle(.switch)` renders grey when the hosting
/// window is not key, which made the mapping state unreadable in snapshots.
struct HarborSwitch: View {
    @Binding var isOn: Bool
    var tint: Color
    var label: String = "开关"
    var height: CGFloat = 18
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : HarborMotion.selection) {
                isOn.toggle()
            }
        } label: {
            Capsule()
                .fill(isOn ? tint : HarborColor.ink.opacity(0.14))
                .frame(width: height * 1.72, height: height)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle()
                        .fill(.white)
                        .frame(width: height - 4, height: height - 4)
                        .shadow(color: .black.opacity(0.18), radius: 1.2, y: 0.8)
                        .padding(.horizontal, 2)
                }
                .overlay(Capsule().strokeBorder(.black.opacity(0.04), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "开" : "关")
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

/// Detail on demand: a 16pt ⓘ that explains itself in a native popover.
///
/// The page-level rule this belongs to: a row says what it is and offers its control. The
/// reason, the caveat or the tradeoff lives one click away, not as a permanent grey
/// paragraph under every control. Warnings that need attention never move here — they stay
/// inline and amber.
struct HarborInfoButton: View {
    let title: String
    let message: String
    var symbol = "info.circle"
    var width: CGFloat = 264
    @State private var showing = false

    var body: some View {
        Button { showing.toggle() } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(HarborColor.tertiary)
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: HarborSpacing.inline) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(HarborColor.ink)
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(HarborColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(1.5)
            }
            .padding(HarborSpacing.compact)
            .frame(width: width, alignment: .leading)
        }
        .accessibilityLabel(title)
        .accessibilityHint(message)
    }
}

// MARK: - Section

struct HarborSectionHeader<Trailing: View>: View {
    let title: String
    var count: Int? = nil
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: String, count: Int? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.count = count
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: HarborSpacing.related) {
            HarborWallpaperHeading { primary, secondary in
                HStack(spacing: HarborSpacing.related) {
                    Text(title).font(HarborType.section)
                        .foregroundStyle(primary)
                    if let count {
                        Text("\(count)")
                            .font(HarborType.chipSemibold.monospacedDigit())
                            .foregroundStyle(secondary)
                            .padding(.horizontal, 6).padding(.vertical, 1.5)
                            .background(Capsule().fill(primary.opacity(0.06)))
                    }
                }
            }
            Spacer()
            HStack(spacing: HarborSpacing.related) { trailing() }
        }
    }
}

/// An icon-only control for a section header. Sections own their data source (HID receivers,
/// CoreBluetooth, DDC), so each one can be refreshed on its own instead of only from the
/// page header that may already be scrolled out of view.
struct HarborSectionActionButton: View {
    let symbol: String
    let help: String
    /// Spin the glyph once per click, so a refresh that returns the same numbers still
    /// looks like it did something.
    var rotates = false
    var action: () -> Void

    @State private var angle = 0.0
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            if rotates {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) { angle += 360 }
            }
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .rotationEffect(.degrees(angle))
                .foregroundStyle(hover ? HarborColor.ink : HarborColor.secondary)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(HarborColor.surface.opacity(hover ? 0.98 : 0.88)))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(HarborColor.hairline, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

extension HarborSectionHeader where Trailing == EmptyView {
    init(_ title: String, count: Int? = nil) {
        self.init(title, count: count) { EmptyView() }
    }
}
/// The bolt's visual at a given 0…1 breathing progress, drawn without any animation so the same
/// styling can be rendered at an exact phase (snapshots, GIF frames). `progress` == 0 is the dim
/// trough, 1 the bright peak: opacity 0.55→1, glow 0.15→0.85, scale 0.94→1.12.
struct BoltShape: View {
    var progress: Double
    var size: CGFloat = 12

    var body: some View {
        Image(systemName: "bolt.fill")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(Color.harborGreen)
            .shadow(color: Color.harborGreen.opacity(0.15 + 0.70 * progress),
                    radius: size * (0.15 + 0.40 * progress))
            .opacity(0.55 + 0.45 * progress)
            .scaleEffect(0.94 + 0.18 * progress)
    }
}

// MARK: - Layout

/// The parent owns the space between siblings. Icon artwork, text baselines and
/// control hit targets keep their own optical insets.
enum HarborSpacing {
    static let inline: CGFloat = 4
    static let related: CGFloat = 8
    static let compact: CGFloat = 12
    static let group: CGFloat = 16
    static let cardInset: CGFloat = 16
    static let pageTop: CGFloat = 20
    static let pageInset: CGFloat = 24
}

/// A heading, optional notices and their content occupy one slot in the page stack.
struct HarborSectionStack<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: HarborSpacing.related) { content() }
    }
}

// MARK: - Typography

/// The settings pages follow the macOS text ladder measured in System Settings:
/// 13pt body, 11pt explanation, 10.5pt caption. Nothing below 10pt — the old pages
/// ran 9pt captions, which is under the platform's readability floor.
enum HarborType {
    static let pageTitle = Font.system(size: 26, weight: .bold)
    static let pageSubtitle = Font.system(size: 11.5)
    static let section = Font.system(size: 13, weight: .semibold)
    static let rowTitle = Font.system(size: 13, weight: .medium)
    static let rowTitleSemibold = Font.system(size: 13, weight: .semibold)
    static let rowDetail = Font.system(size: 11)
    static let caption = Font.system(size: 10.5)
    static let chip = Font.system(size: 10.5, weight: .medium)
    static let chipSemibold = Font.system(size: 10.5, weight: .semibold)
    static let number = Font.system(size: 13, weight: .bold).monospacedDigit()
    static let bigNumber = Font.system(size: 16, weight: .bold).monospacedDigit()

    /// Settings row height: title + explanation on two lines.
    static let rowHeight: CGFloat = 58
    /// Every control that sits in a page header is this tall, so the trailing cluster of
    /// two pages can never drift apart again.
    static let headerControlHeight: CGFloat = 30
    /// Inner height of a segmented control; its 2pt trough padding brings it to 30.
    static let segmentHeight: CGFloat = 26
    static let cardRadius: CGFloat = 14
}

// MARK: - Segmented control

/// Two to four mutually exclusive choices. Drawn in the app's own language instead of
/// AppKit's grey trough, and it keeps the sliding selection the rest of the app uses.
struct HarborSegmented<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    var label: (Item) -> String
    var symbol: ((Item) -> String)? = nil
    /// Spoken label when the visible label is empty (icon-only segments).
    var itemLabel: ((Item) -> String)? = nil
    var tint: Color
    var height: CGFloat = 26
    var compact = false
    @Namespace private var pill
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.harborOnBackdrop) private var onBackdrop

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                let active = item == selection
                Button {
                    withAnimation(reduceMotion ? nil : HarborMotion.selection) { selection = item }
                } label: {
                    HStack(spacing: HarborSpacing.inline) {
                        if let symbol {
                            Image(systemName: symbol(item)).font(.system(size: 10, weight: .semibold))
                        }
                        Text(label(item)).font(HarborType.chip)
                    }
                    .foregroundStyle(active ? Color.white : HarborColor.secondary)
                    .padding(.horizontal, compact ? 8 : 10)
                    .frame(height: height)
                    .background {
                        if active {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(tint)
                                .shadow(color: tint.opacity(0.28), radius: 4, y: 1.5)
                                .matchedGeometryEffect(id: "harbor-segment", in: pill)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel((itemLabel ?? label)(item))
                .accessibilityAddTraits(active ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(onBackdrop ? HarborColor.surface.opacity(0.86)
                          : HarborColor.ink.opacity(scheme == .dark ? 0.10 : 0.055)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(HarborColor.hairline, lineWidth: 1))
        .fixedSize()
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Popup

/// A value control for lists that are too long to show as segments (refresh interval,
/// charge threshold). The menu is native, the closed state is drawn here.
struct HarborPopup<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    var label: (Item) -> String
    var width: CGFloat = 128

    var body: some View {
        Button {
            let titles = items.map(label)
            let current = items.firstIndex(of: selection) ?? 0
            HarborMenuPresenter.shared.present(titles: titles, selected: current) { index in
                guard items.indices.contains(index) else { return }
                selection = items[index]
            }
        } label: {
            HStack(spacing: HarborSpacing.inline) {
                Text(label(selection))
                    .font(HarborType.chip)
                    .foregroundStyle(HarborColor.ink)
                Spacer(minLength: 2)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(HarborColor.tertiary)
            }
            .padding(.horizontal, HarborSpacing.related)
            .frame(width: width, height: 26)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(HarborColor.surface.opacity(0.92)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(HarborColor.hairline, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(label(selection))
        .accessibilityAddTraits(.isButton)
    }
}

/// Pops a native menu at the pointer and reports the chosen index.
@MainActor
final class HarborMenuPresenter: NSObject, NSMenuDelegate {
    static let shared = HarborMenuPresenter()
    private var handler: ((Int) -> Void)?

    func present(titles: [String], selected: Int, onPick: @escaping (Int) -> Void) {
        handler = onPick
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (index, title) in titles.enumerated() {
            let item = NSMenuItem(title: title, action: #selector(pick(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = index == selected ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func pick(_ sender: NSMenuItem) {
        handler?(sender.tag)
        handler = nil
    }
}

// MARK: - Status chip

struct HarborStatusChip: View {
    let text: String
    let tint: Color
    var symbol: String? = nil
    var filled = true

    var body: some View {
        HStack(spacing: HarborSpacing.inline) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 9, weight: .bold))
            } else {
                Circle().fill(tint).frame(width: 5, height: 5)
            }
            Text(text).font(HarborType.chip).foregroundStyle(tint)
        }
        .padding(.horizontal, HarborSpacing.related).padding(.vertical, HarborSpacing.inline)
        .background(Capsule().fill(tint.opacity(filled ? 0.12 : 0)))
    }
}

// MARK: - Settings group

/// One card holding settings rows, separated by hairlines. Every settings group on the
/// two preference pages is built from this so the rhythm can never drift again.
struct HarborSettingsGroup<Content: View>: View {
    var radius: CGFloat = HarborType.cardRadius
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .harborCard(radius: radius)
    }
}

struct HarborSettingsRow<Trailing: View>: View {
    let title: String
    /// Only for text a person must read to use the row correctly: a state the control
    /// cannot show (waiting for approval) or a warning. An explanation of how the setting
    /// works belongs in `help`, which costs no vertical space.
    var detail: String? = nil
    /// Warnings (a permission that was denied, a login item the system refuses) read in
    /// amber; ordinary explanations stay tertiary.
    var detailTint: Color? = nil
    /// Detail on demand for a row that needs no permanent second line.
    var help: String? = nil
    var symbol: String? = nil
    var tint: Color = HarborColor.tertiary
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: HarborSpacing.compact) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(tint.opacity(0.12)))
            }
            VStack(alignment: .leading, spacing: HarborSpacing.inline) {
                Text(title)
                    .font(HarborType.rowTitle)
                    .foregroundStyle(HarborColor.ink)
                if let detail {
                    Text(detail)
                        .font(HarborType.rowDetail)
                        .foregroundStyle(detailTint ?? HarborColor.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.horizontal, HarborSpacing.cardInset)
        .frame(minHeight: detail == nil ? 44 : HarborType.rowHeight)
        .help(help ?? "")
    }
}

struct HarborSettingsDivider: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Rectangle()
            .fill(contrast == .increased ? HarborColor.hairlineStrong : HarborColor.hairline)
            .frame(height: contrast == .increased ? 1.5 : 1)
            .padding(.leading, HarborSpacing.cardInset)
    }
}

/// Section title + one-line explanation, used above every settings group.
struct HarborSettingsSectionLabel: View {
    let title: String
    var detail: String? = nil

    var body: some View {
        HarborWallpaperHeading { primary, secondary in
            HStack(alignment: .firstTextBaseline, spacing: HarborSpacing.related) {
                Text(title)
                    .font(HarborType.section)
                    .foregroundStyle(primary)
                if let detail {
                    Text(detail)
                        .font(HarborType.caption)
                        .foregroundStyle(secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Applies a pinned appearance to the whole app; `system` hands it back to macOS.
enum AppearanceModeApplier {
    @MainActor
    static func apply(_ mode: AppearanceMode) {
        NSApp.appearance = mode.nsAppearance
    }
}
