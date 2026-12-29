import SwiftUI

/// The remote's right-click menu (see `PopoverPanel.sendEvent`), also behind the … button when there are no remote buttons to show.
struct OptionsMenu: View {
    @EnvironmentObject var model: RemoteModel
    @StateObject private var loginItem = LoginItem()
    @AppStorage(SwipeSensitivity.key) private var sensitivity = SwipeSensitivity.medium

    var body: some View {
        if model.isPaired {
            Button("Pair Again…") {
                if let device = model.selectedDevice { model.beginPairing(with: device) }
            }
            Button("Forget This Apple TV", role: .destructive) { model.unpair() }
            Divider()
        }
        if model.needsSetup {
            Button("Set Up…") { AppDelegate.shared?.showSetup() }
        } else {
            Menu("Set Up Another Apple TV") {
                let unpaired = model.devices.filter { !model.isPaired($0) }
                if unpaired.isEmpty { Text("No other Apple TVs found") }
                ForEach(unpaired) { device in
                    Button(device.name) { model.beginPairing(with: device) }
                }
            }
        }
        Divider()
        Picker("Swipe Sensitivity", selection: $sensitivity) {
            ForEach(SwipeSensitivity.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.menu)
        Toggle("Open at Login", isOn: Binding(
            get: { loginItem.isEnabled },
            set: { loginItem.setEnabled($0) }))
        Divider()
        Button("Quit MenuMote") { NSApp.terminate(nil) }
    }
}
