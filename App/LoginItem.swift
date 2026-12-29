import Foundation
import ServiceManagement

/// "Open at Login" via SMAppService, so the menu bar control always has a running app to talk to.
@MainActor
final class LoginItem: ObservableObject {
    @Published private(set) var isEnabled = SMAppService.mainApp.status == .enabled

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("Couldn't change Open at Login: \(error.localizedDescription)")
        }
        isEnabled = SMAppService.mainApp.status == .enabled
        if enabled, SMAppService.mainApp.status == .requiresApproval {
            // The user turned it off in System Settings earlier; send them there to approve.
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}
