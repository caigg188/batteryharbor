import AppKit

/// A tooltip whose lifetime and position are tied to the menu bar button.
@MainActor
final class StatusItemTooltip: NSObject {
    private struct Anchor: Equatable {
        let buttonFrame: NSRect
        let screenFrame: NSRect
    }

    private static let hoverDelay: TimeInterval = 0.65
    private static let checkInterval: TimeInterval = 0.1
    private static let horizontalPadding: CGFloat = 8
    private static let verticalPadding: CGFloat = 4

    private let statusItem: NSStatusItem
    private let button: NSStatusBarButton
    private let canShow: () -> Bool
    private let text: () -> String
    private let label = NSTextField(labelWithString: "")
    private var panel: NSPanel?
    private var timer: Timer?

    init?(statusItem: NSStatusItem, canShow: @escaping () -> Bool, text: @escaping () -> String) {
        guard let button = statusItem.button else { return nil }
        self.statusItem = statusItem
        self.button = button
        self.canShow = canShow
        self.text = text
        super.init()

        button.addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited],
                                              owner: self, userInfo: nil))
        NotificationCenter.default.addObserver(self, selector: #selector(anchorDidChange(_:)),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(anchorDidChange(_:)),
                              name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(anchorDidChange(_:)),
                              name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(anchorDidChange(_:)),
                              name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    }

    @objc(mouseEntered:) private func mouseEntered(_ event: NSEvent) {
        guard timer == nil, let anchor = hoveredAnchor() else { return }
        let delay = Timer(timeInterval: Self.hoverDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.show(ifStillAt: anchor) }
        }
        timer = delay
        RunLoop.main.add(delay, forMode: .common)
    }

    @objc(mouseExited:) private func mouseExited(_ event: NSEvent) { dismiss() }

    @objc private func anchorDidChange(_ notification: Notification) { dismiss() }

    func dismiss() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
    }

    private func hoveredAnchor() -> Anchor? {
        guard canShow(), statusItem.isVisible, !button.isHiddenOrHasHiddenAncestor,
              NSEvent.pressedMouseButtons == 0, let window = button.window,
              window.isVisible, window.occlusionState.contains(.visible) else { return nil }
        let buttonFrame = window.convertToScreen(button.convert(button.visibleRect, to: nil))
        let pointer = NSEvent.mouseLocation
        let center = NSPoint(x: buttonFrame.midX, y: buttonFrame.midY)
        guard buttonFrame.contains(pointer),
              let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }),
              screen.frame.contains(pointer) else { return nil }
        return Anchor(buttonFrame: buttonFrame, screenFrame: screen.frame)
    }

    private func show(ifStillAt anchor: Anchor) {
        timer = nil
        guard hoveredAnchor() == anchor else { return }

        let panel = panel ?? makePanel()
        self.panel = panel
        label.stringValue = text()
        let textSize = label.intrinsicContentSize
        let size = NSSize(width: ceil(textSize.width) + 2 * Self.horizontalPadding,
                          height: ceil(textSize.height) + 2 * Self.verticalPadding)
        panel.setFrame(Self.frame(for: size, below: anchor.buttonFrame, on: anchor.screenFrame), display: false)
        panel.orderFrontRegardless()
        guard panel.isVisible else { return }

        // A lost mouse-exit must not leave the tooltip visible. The check runs only
        // while shown, and a changed screen or button frame ends this hover.
        let check = Timer(timeInterval: Self.checkInterval, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated {
                if self.panel?.isVisible != true || self.hoveredAnchor() != anchor { self.dismiss() }
            }
        }
        timer = check
        RunLoop.main.add(check, forMode: .common)
    }

    static func frame(for size: NSSize, below buttonFrame: NSRect, on screenFrame: NSRect) -> NSRect {
        let inset: CGFloat = 4
        let width = min(size.width, screenFrame.width - 2 * inset)
        let x = min(max(buttonFrame.midX - width / 2, screenFrame.minX + inset), screenFrame.maxX - inset - width)
        return NSRect(x: x, y: buttonFrame.minY - inset - size.height, width: width, height: size.height)
    }

    private func makePanel() -> NSPanel {
        let surface = NSVisualEffectView()
        surface.material = .toolTip
        surface.blendingMode = .behindWindow
        surface.state = .active
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 5
        surface.layer?.masksToBounds = true

        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: Self.horizontalPadding),
            label.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -Self.horizontalPadding),
            label.topAnchor.constraint(equalTo: surface.topAnchor, constant: Self.verticalPadding),
            label.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -Self.verticalPadding),
        ])

        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.animationBehavior = .none
        panel.contentView = surface
        return panel
    }
}
