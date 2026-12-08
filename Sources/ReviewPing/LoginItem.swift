import Foundation
import ServiceManagement

/// Opening ReviewPing at login. It's on unless you switch it off, and it's
/// registered again at every launch, so a reinstall can't quietly drop it.
@MainActor
enum LoginItem {
    static let wantedKey = "opensAtLogin"

    static var wanted: Bool {
        get { UserDefaults.standard.object(forKey: wantedKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: wantedKey) }
    }

    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    /// macOS asks you to allow it in System Settings > General > Login Items.
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    /// Makes macOS match what you chose. Only the copy in Applications is
    /// registered, so a build run from elsewhere never replaces it.
    static func sync() throws {
        guard Bundle.main.bundlePath.hasPrefix("/Applications/") else { return }
        let status = SMAppService.mainApp.status
        if wanted, status != .enabled, status != .requiresApproval {
            try SMAppService.mainApp.register()
        } else if !wanted, status == .enabled {
            try SMAppService.mainApp.unregister()
        }
    }

    static func openSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
