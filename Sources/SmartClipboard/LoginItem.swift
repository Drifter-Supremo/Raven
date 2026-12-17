import Foundation
import ServiceManagement

/// Optional launch at login. Off until the user turns it on from the menu bar icon.
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func setEnabled(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Raven login item change failed: \(error.localizedDescription)")
        }
        // macOS can hold a new login item for approval; send the user where they can allow it.
        if enabled, SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}
