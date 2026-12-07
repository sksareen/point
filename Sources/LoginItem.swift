// Menu plumbing: version label, launch at login, quick folder access.

import Cocoa
import ServiceManagement

let APP_VERSION: String = {
    let info = Bundle.main.infoDictionary ?? [:]
    let version = info["CFBundleShortVersionString"] as? String ?? "?"
    let build = info["CFBundleVersion"] as? String ?? "?"
    let channel = info["PointChannel"] as? String ?? "dev"
    return "\(version) (\(channel) · \(build))"
}()

enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// Returns the new state. Registration only sticks for an app at a stable path (/Applications).
    @discardableResult
    static func toggle() -> Bool {
        do {
            if isEnabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSLog("Point: login item toggle failed: \(error)")
            if SMAppService.mainApp.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            }
        }
        return isEnabled
    }
}

extension PointAppDelegate {
    /// The version, greyed out, at the foot of the status menu. Launch at login is in Settings.
    func addVersionItem(to menu: NSMenu) {
        let version = NSMenuItem(title: "Point \(APP_VERSION)", action: nil, keyEquivalent: "")
        version.isEnabled = false
        menu.addItem(version)
    }
}
