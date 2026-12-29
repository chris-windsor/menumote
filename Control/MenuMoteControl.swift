import AppIntents
import SwiftUI
import WidgetKit

@main
struct RemoteWidgets: WidgetBundle {
    var body: some Widget {
        MenuMoteControl()
    }
}

/// The Control Center / menu bar button.
struct MenuMoteControl: ControlWidget {
    static let kind = "com.siliwafer.MenuMote.Remote"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenRemoteIntent()) {
                Label("MenuMote", systemImage: "appletvremote.gen4.fill")
            }
        }
        .displayName("MenuMote")
        .description("Open your Apple TV remote.")
    }
}
