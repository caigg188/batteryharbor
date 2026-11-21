import AppKit
import QuartzCore
import SwiftUI

final class HarborPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// A borderless, non-activating glass panel anchored under the status item. Replaces
/// NSPopover so the whole surface can be one Liquid Glass block.
@MainActor
final class StatusPanelController: NSWindowController {
    private let panelWindow: HarborPanel
    private let store: DeviceStore
    private let appearance: AppearanceStore
    private let router: AppRouter

    private var outsideMonitor: Any?
    private var localMonitor: Any?
    private var hideWorkItem: DispatchWorkItem?
    private weak var anchorButton: NSStatusBarButton?

    /// One spring-like curve is shared by the surface scale and the window fade so the
    /// glass and everything inside it move as a single card.
    private static let entranceDuration: CFTimeInterval = 0.24
    private static let exitDuration: CFTimeInterval = 0.16
    private static let entranceScale: CGFloat = 0.965
    private static let exitScale: CGFloat = 0.978
    private static let motionCurve = CAMediaTimingFunction(controlPoints: 0.18, 0.92, 0.26, 1)

    private static let maxPanelSize = NSSize(width: PanelMetrics.width, height: PanelMetrics.maxHeight)

    var isShown: Bool { panelWindow.isVisible }

    init(store: DeviceStore, appearance: AppearanceStore, router: AppRouter,
         openWindow: @escaping () -> Void, openSettings: @escaping () -> Void,
         quit: @escaping () -> Void) {
        self.store = store
        self.appearance = appearance
        self.router = router

        let content = StatusPanel(store: store, appearance: appearance,
                                  openWindow: openWindow, openSettings: openSettings, quit: quit)
            .environmentObject(appearance)
        let hosting = NSHostingView(rootView: content)
        hosting.frame = NSRect(origin: .zero, size: Self.maxPanelSize)

        let panel = HarborPanel(contentRect: NSRect(origin: .zero, size: Self.maxPanelSize),
                                styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.becomesKeyOnlyIfNeeded = false
        panel.isMovable = false
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.contentView = Self.makeSurface(content: hosting)
        self.panelWindow = panel
        super.init(window: panel)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: surface

    private static func makeSurface(content: NSView) -> NSView {
        content.translatesAutoresizingMaskIntoConstraints = false
        let surface: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = 26
            glass.tintColor = NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(white: 0.05, alpha: 0.10)
                    : NSColor(white: 1.0, alpha: 0.06)
            }
            // NSGlassEffectView rounds its glass, but its hosted content and the
            // backing layer stay rectangular unless we clip them explicitly. Without
            // this, a square halo shows behind the rounded panel.
            glass.wantsLayer = true
            glass.layer?.cornerRadius = 26
            glass.layer?.cornerCurve = .continuous
            glass.layer?.masksToBounds = true
            glass.contentView = content
            content.wantsLayer = true
            content.layer?.cornerRadius = 26
            content.layer?.cornerCurve = .continuous
            content.layer?.masksToBounds = true
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
                content.topAnchor.constraint(equalTo: glass.topAnchor),
                content.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
            ])
            surface = glass
        } else {
            let effect = NSVisualEffectView()
            effect.material = .hudWindow
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = 26
            effect.layer?.cornerCurve = .continuous
            effect.layer?.masksToBounds = true
            effect.addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
                content.topAnchor.constraint(equalTo: effect.topAnchor),
                content.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            ])
            surface = effect
        }

        // The window's content view is the animation container: scaling it scales the
        // glass surface and the SwiftUI content together, so nothing can lag behind.
        let container = NSView(frame: NSRect(origin: .zero, size: Self.maxPanelSize))
        container.wantsLayer = true
        container.layer?.cornerRadius = 26
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        container.autoresizingMask = [.width, .height]
        surface.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(surface)
        NSLayoutConstraint.activate([
            surface.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            surface.topAnchor.constraint(equalTo: container.topAnchor),
            surface.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    // MARK: motion

    /// A transform that scales around the top edge, where the panel meets the menu bar.
    private func surfaceTransform(scale: CGFloat) -> CATransform3D {
        let bounds = panelWindow.contentView?.bounds ?? NSRect(origin: .zero, size: Self.maxPanelSize)
        let layerIsFlipped = panelWindow.contentView?.layer?.isGeometryFlipped ?? false
        let anchor = CGPoint(x: bounds.midX, y: layerIsFlipped ? bounds.minY : bounds.maxY)
        var transform = CATransform3DIdentity
        transform = CATransform3DTranslate(transform, anchor.x, anchor.y, 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        transform = CATransform3DTranslate(transform, -anchor.x, -anchor.y, 0)
        return transform
    }

    private func applySurfaceScale(_ scale: CGFloat, animated: Bool, duration: CFTimeInterval) {
        guard let layer = panelWindow.contentView?.layer else { return }
        let from = layer.transform
        let target = surfaceTransform(scale: scale)
        layer.removeAnimation(forKey: "surfaceScale")

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = target
        CATransaction.commit()

        guard animated, !CATransform3DEqualToTransform(from, target) else { return }
        let animation = CABasicAnimation(keyPath: "transform")
        animation.fromValue = NSValue(caTransform3D: from)
        animation.toValue = NSValue(caTransform3D: target)
        animation.duration = duration
        animation.timingFunction = Self.motionCurve
        layer.add(animation, forKey: "surfaceScale")
    }

    // MARK: show / hide

    func toggle(relativeTo button: NSStatusBarButton) {
        if panelWindow.isVisible {
            hide()
        } else {
            show(relativeTo: button)
        }
    }

    func show(relativeTo button: NSStatusBarButton) {
        store.reload()
        anchorButton = button
        guard let buttonWindow = button.window,
              let screen = buttonWindow.screen ?? NSScreen.main else { return }
        let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = screen.visibleFrame
        let height = PanelMetrics.height(store: store, scope: store.panelScope)
        let size = NSSize(width: PanelMetrics.width, height: height)
        var x = buttonRect.midX - size.width / 2
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        var y = visible.maxY - size.height - 8
        if y < visible.minY + 8 {
            y = visible.minY + 8
        }
        panelWindow.setContentSize(size)
        let finalOrigin = NSPoint(x: x, y: y)

        hideWorkItem?.cancel()
        hideWorkItem = nil
        panelWindow.setFrameOrigin(finalOrigin)
        applySurfaceScale(Self.entranceScale, animated: false, duration: 0)
        panelWindow.alphaValue = 0
        panelWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        // One animation group: the surface grows from the menu bar and fades in as a
        // whole. There is no second animation inside SwiftUI, so no content lags behind.
        applySurfaceScale(1, animated: true, duration: Self.entranceDuration)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.entranceDuration
            context.timingFunction = Self.motionCurve
            panelWindow.animator().alphaValue = 1
        }
        installMonitors()
    }

    func hide() {
        guard panelWindow.isVisible else { return }
        hideWorkItem?.cancel()
        applySurfaceScale(Self.exitScale, animated: true, duration: Self.exitDuration)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.exitDuration
            context.timingFunction = Self.motionCurve
            panelWindow.animator().alphaValue = 0
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.panelWindow.orderOut(nil)
            self.panelWindow.alphaValue = 1
            self.applySurfaceScale(1, animated: false, duration: 0)
            self.removeMonitors()
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.exitDuration + 0.02, execute: work)
    }

    // MARK: monitors

    private func installMonitors() {
        removeMonitors()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            Task { @MainActor in
                guard let self else { return }
                if self.isPointInStatusItem(NSEvent.mouseLocation) { return }
                if self.panelWindow.frame.contains(NSEvent.mouseLocation) { return }
                self.hide()
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown, event.keyCode == 53 {
                self.hide()
                return nil
            }
            if event.type == .keyDown { return event }
            let point = NSEvent.mouseLocation
            if self.isPointInStatusItem(point) { return event }
            if event.window != self.panelWindow {
                self.hide()
            }
            return event
        }
    }

    private func removeMonitors() {
        if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        outsideMonitor = nil
        localMonitor = nil
    }

    private func isPointInStatusItem(_ point: NSPoint) -> Bool {
        guard let button = anchorButton, let window = button.window else { return false }
        return window.convertToScreen(button.convert(button.bounds, to: nil)).contains(point)
    }
}
