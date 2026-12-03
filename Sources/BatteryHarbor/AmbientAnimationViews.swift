import AppKit
import SwiftUI

/// Observes `HarborWindowActivity` and republishes its current value as the SwiftUI
/// environment flag. Observing must happen in a view: `.environment(\.key, activity.value)`
/// applied once at window creation captures a plain `Bool` and never refreshes.
struct HarborAnimationGate<Content: View>: View {
    @ObservedObject var activity: HarborWindowActivity
    private let content: Content

    init(activity: HarborWindowActivity, @ViewBuilder content: () -> Content) {
        self.activity = activity
        self.content = content()
    }

    var body: some View {
        content.environment(\.harborAnimationsEnabled, activity.animationsEnabled)
    }
}

/// Keeps ambient animations alive while a window is visible, without the per-frame SwiftUI
/// cost of `repeatForever`. Core Animation runs these animations in the render server; the
/// app process only contributes when the layer tree changes.
///
/// These views deliberately use plain `CALayer`s instead of SwiftUI `Shape` animations:
/// animating a SwiftUI view's `scaleEffect` invalidates the hosting view's whole display
/// list on every frame (measured at ~30% CPU for four 2×11 pt bars on an M4), while a layer
/// animation of the same bars stays below 1%.
struct HarborWatchBarsLayer: NSViewRepresentable {
    let animating: Bool

    func makeNSView(context: Context) -> HarborWatchBarsHostView {
        HarborWatchBarsHostView()
    }

    func updateNSView(_ nsView: HarborWatchBarsHostView, context: Context) {
        nsView.setAnimating(animating)
    }
}

final class HarborWatchBarsHostView: NSView {
    private let heights: [CGFloat] = [5, 9, 6, 11]
    private let barWidth: CGFloat = 2
    private let spacing: CGFloat = 2
    private var bars: [CALayer] = []
    private var animating = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        for _ in heights.indices {
            let bar = CALayer()
            bar.anchorPoint = CGPoint(x: 0.5, y: 0)
            bar.cornerRadius = barWidth / 2
            bar.masksToBounds = false
            layer?.addSublayer(bar)
            bars.append(bar)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * spacing,
               height: heights.max() ?? 0)
    }

    override func layout() {
        super.layout()
        // Rebuilding a layer tree must not introduce implicit fades every time SwiftUI
        // re-evaluates the parent view.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var x: CGFloat = 0
        for (index, bar) in bars.enumerated() {
            bar.bounds = CGRect(x: 0, y: 0, width: barWidth, height: heights[index])
            bar.position = CGPoint(x: x + barWidth / 2, y: 0)
            bar.backgroundColor = fillColor(at: index).cgColor
            if !animating { bar.transform = CATransform3DMakeScale(1, 0.55, 1) }
            x += barWidth + spacing
        }
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }

    func setAnimating(_ on: Bool) {
        guard on != animating else { return }
        animating = on
        if on { startAnimations() } else { stopAnimations() }
    }

    /// Internal, for the Core Animation regression test: zero when stopped, four when
    /// every bar is breathing.
    var activeAnimationCount: Int {
        bars.reduce(0) { $0 + (($1.animationKeys() ?? []).count) }
    }

    private func fillColor(at index: Int) -> NSColor {
        let opacity = 0.55 + CGFloat(index) * 0.10
        return NSColor(Color.harborGreen).withAlphaComponent(opacity)
    }

    private func startAnimations() {
        let now = CACurrentMediaTime()
        for (index, bar) in bars.enumerated() {
            bar.removeAnimation(forKey: "breathe")
            bar.transform = CATransform3DIdentity
            let animation = CABasicAnimation(keyPath: "transform.scale.y")
            animation.fromValue = 0.55
            animation.toValue = 1.0
            animation.duration = 0.9
            animation.autoreverses = true
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            // Same 0.10 s stagger as the old SwiftUI version.
            animation.beginTime = now + Double(index) * 0.10
            animation.fillMode = .both
            bar.add(animation, forKey: "breathe")
        }
    }

    private func stopAnimations() {
        for bar in bars {
            bar.removeAnimation(forKey: "breathe")
            bar.transform = CATransform3DMakeScale(1, 0.55, 1)
        }
    }
}

/// Moves a small band of light across the existing fill. The render server interpolates
/// one layer position; SwiftUI does not receive animation ticks.
struct HarborChargeSweep: NSViewRepresentable {
    func makeNSView(context: Context) -> HarborChargeSweepHostView { HarborChargeSweepHostView() }
    func updateNSView(_ view: HarborChargeSweepHostView, context: Context) {}
    static func dismantleNSView(_ view: HarborChargeSweepHostView, coordinator: ()) { view.stop() }
}

final class HarborChargeSweepHostView: NSView {
    private let shine = CAGradientLayer()
    private weak var observedClip: NSClipView?
    private var runningSize: CGSize?
    private static let key = "chargeSweep"

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.masksToBounds = true
        shine.startPoint = CGPoint(x: 0, y: 0.5)
        shine.endPoint = CGPoint(x: 1, y: 0.5)
        shine.colors = [0.0, 0.56, 0.0].map { NSColor.white.withAlphaComponent($0).cgColor }
        layer?.addSublayer(shine)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self)
        observedClip = window == nil ? nil : enclosingScrollView?.contentView
        if let clip = observedClip {
            clip.postsBoundsChangedNotifications = true
            center.addObserver(self, selector: #selector(updateVisibility),
                               name: NSView.boundsDidChangeNotification, object: clip)
        }
        if let window {
            center.addObserver(self, selector: #selector(updateVisibility),
                               name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        updateVisibility()
    }

    override func layout() {
        super.layout()
        updateVisibility()
    }

    @objc private func updateVisibility() {
        guard let window, window.isVisible, !window.isMiniaturized,
              window.occlusionState.contains(.visible), !isHiddenOrHasHiddenAncestor,
              !visibleRect.isEmpty, bounds.width > 0, bounds.height > 0 else { stop(); return }
        guard runningSize != bounds.size else { return }
        runningSize = bounds.size
        let band = max(5, bounds.width * 0.58)
        let start = -band / 2, end = bounds.width + band / 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = min(bounds.width, bounds.height) / 2
        shine.bounds = CGRect(x: 0, y: 0, width: band, height: bounds.height)
        shine.position = CGPoint(x: start, y: bounds.midY)
        let sweep = CAKeyframeAnimation(keyPath: "position.x")
        sweep.values = [start, end, end]
        sweep.keyTimes = [0, NSNumber(value: 1.35 / 3.20), 1]
        sweep.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .linear)]
        sweep.duration = 3.20
        sweep.repeatCount = .infinity
        shine.add(sweep, forKey: Self.key)
        CATransaction.commit()
    }

    func stop() {
        guard runningSize != nil else { return }
        runningSize = nil
        shine.removeAnimation(forKey: Self.key)
    }

    var activeAnimationCount: Int { shine.animationKeys()?.count ?? 0 }
}
