import AppIntents
import Foundation

let showRemoteNotification = Notification.Name("com.siliwafer.MenuMote.showRemote")

/// Shows the remote popover. It deliberately does NOT foreground the app: activating the app
/// would steal focus from the user's window and swap the menu bar, which looks like a flicker.
struct OpenRemoteIntent: AppIntent {
    static var title: LocalizedStringResource = "Open MenuMote Remote"
    static var description = IntentDescription("Shows the Apple TV remote control.")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        #if MAIN_APP
        AppDelegate.shared?.showRemote()
        #else
        // If the system runs the action in the widget extension, hand it to the running app.
        DistributedNotificationCenter.default().postNotificationName(
            showRemoteNotification, object: nil, userInfo: nil, deliverImmediately: true)
        #endif
        return .result()
    }
}
