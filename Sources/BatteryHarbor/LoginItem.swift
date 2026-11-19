import Foundation
import ServiceManagement
import BatteryHarborCore

enum LoginItem {
    static var service: SMAppService { .mainApp }
    static var needsApproval: Bool { service.status == .requiresApproval }
    static var isRegistered: Bool {
        service.status == .enabled || service.status == .requiresApproval
    }
    static func setEnabled(_ enabled: Bool) {
        guard enabled != isRegistered else { return }
        do {
            if enabled { try service.register() } else { try service.unregister() }
        } catch {
            // The system owns the decision; the UI re-reads the real status afterwards.
        }
    }
    static func openSettings() { SMAppService.openSystemSettingsLoginItems() }
    /// Registers the login item on first launch when the user has not disabled it.
    static func applyStoredPreference() {
        if Preferences.autoStart && !isRegistered { try? service.register() }
    }
}