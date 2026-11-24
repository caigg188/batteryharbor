import AppKit
import Combine

/// Tracks whether any of the app's windows is actually on screen, so ambient animations can
/// stop when they cannot be seen.
///
/// `onDisappear` is not enough: a panel that stays ordered-in behind another app, or a main
/// window that is minimised, keeps its SwiftUI views alive and its `repeatForever` animations
/// compositing. `NSWindow.occlusionState` is the only signal that covers those cases.
@MainActor
final class HarborWindowActivity: ObservableObject {
    /// True when at least one visible window is not occluded.
    @Published private(set) var animationsEnabled = true

    /// Written only on the main actor. Marked unsafe because `deinit` is non-isolated and must
    /// still unregister: this instance lives as long as the app, but leaving blocks registered
    /// in NotificationCenter outlives the object otherwise.
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification
        ]
        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // Deferred: the notification is delivered before the window's state settles.
                DispatchQueue.main.async { self?.update() }
            }
            observers.append(token)
        }
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    /// Called after a window is ordered in or out, where no notification is guaranteed.
    func update() {
        let visible = NSApp.windows.contains { window in
            window.isVisible
                && !window.isMiniaturized
                && window.occlusionState.contains(.visible)
                // Ignore AppKit's own hidden helper windows (menus, panels we never show).
                && window.frame.width > 1 && window.frame.height > 1
        }
        if visible != animationsEnabled { animationsEnabled = visible }
    }
}