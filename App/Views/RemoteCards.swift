import SwiftUI

// What the remote shows in place of its buttons.

/// Asks for the code of an additional Apple TV, right in the popover.
struct PairingCard: View {
    @EnvironmentObject var model: RemoteModel
    @State private var pin = ""
    @State private var submitted = false

    private var name: String { model.pairingDevice?.name ?? "your Apple TV" }

    private var failure: String? {
        if case .failed(let message) = model.status { return message }
        return nil
    }

    var body: some View {
        VStack(spacing: 14) {
            Text("Enter the code shown on \(name)")
                .font(.system(size: 13, weight: .semibold))
                .multilineTextAlignment(.center)
            PINField(pin: $pin, enabled: model.status == .awaitingPIN && !model.busy, compact: true) { code in
                submitted = true
                model.submitPIN(code)
            }
            Group {
                if let failure {
                    Text(failure).foregroundStyle(Color(red: 0.72, green: 0.05, blue: 0.05))
                } else if model.status != .awaitingPIN || model.busy {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(submitted ? "Pairing…" : "Asking for a code…")
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 11))
            .multilineTextAlignment(.center)
            HStack {
                Button("Cancel") { model.cancelPairing() }
                    .keyboardShortcut(.cancelAction)
                if failure != nil, let device = model.pairingDevice {
                    Button("Get a New Code") {
                        submitted = false
                        pin = ""
                        model.beginPairing(with: device)
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .onChange(of: model.pairingDevice) { submitted = false; pin = "" }
    }
}

/// Shown in the popover when the selected Apple TV isn't paired. The very first setup has its own window.
struct SetupPromptCard: View {
    @EnvironmentObject var model: RemoteModel

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "appletv.fill")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
                .padding(.top, 8)
            Text("\(model.selectedDevice?.name ?? "This Apple TV") isn't set up yet")
                .font(.system(size: 13, weight: .semibold))
                .multilineTextAlignment(.center)
            Button("Set Up…") {
                if !model.needsSetup, let device = model.selectedDevice {
                    model.beginPairing(with: device)
                } else {
                    AppDelegate.shared?.showSetup(pairing: model.selectedDevice)
                }
            }
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }
}

struct SearchingCard: View {
    var body: some View {
        VStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Looking for Apple TVs…")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}
