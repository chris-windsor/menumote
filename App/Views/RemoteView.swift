import SwiftUI

/// Everything inside the popover.
struct RemoteView: View {
    @EnvironmentObject var model: RemoteModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 13) {
            header
            switch content {
            case .pairing: PairingCard()
            case .setupPrompt: SetupPromptCard()
            case .searching: SearchingCard()
            case .remote: remote
            }
            if model.pairingDevice == nil, let problem = model.problem {
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundStyle(.black.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, RemoteStyle.margin)
        .padding(.top, 13)
        .padding(.bottom, 20)
        .frame(width: RemoteStyle.width)
        .preferredColorScheme(.light)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onChange(of: model.pairingDevice) { _, device in if device == nil { focused = true } }
        .onKeyPress(phases: [.down, .repeat], action: handleKey)
    }

    private enum Content { case pairing, setupPrompt, searching, remote }

    private var content: Content {
        if model.pairingDevice != nil { return .pairing }
        switch model.status {
        case .needsPairing, .awaitingPIN: return .setupPrompt
        case .searching where model.devices.isEmpty: return .searching
        default: return .remote
        }
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Menu {
                if model.devices.isEmpty {
                    Text("Searching…")
                }
                ForEach(model.devices) { device in
                    Button {
                        model.choose(device)
                    } label: {
                        if device.id == model.selectedID {
                            Label(device.name, systemImage: "checkmark")
                        } else {
                            Text(device.name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "appletv.fill")
                    Text(model.selectedName ?? "No Apple TV")
                        .lineLimit(1)
                }
                .font(.system(size: 13, weight: .semibold))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Spacer()

            if content == .remote {
                PowerButton()
            } else {
                Menu { OptionsMenu() } label: { Image(systemName: "ellipsis.circle").font(.system(size: 15)) }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("More")
            }
        }
        .frame(height: 34)
    }

    // MARK: Remote body

    private var remote: some View {
        VStack(spacing: RemoteStyle.rowGap) {
            ClickPad()
            HStack(alignment: .top, spacing: RemoteStyle.columnGap) {
                VStack(spacing: RemoteStyle.rowGap) {
                    RemoteButton(symbol: "chevron.left", command: .menu, help: "Back (⌫ / Esc)")
                    RemoteButton(symbol: "playpause", command: .playPause, help: "Play/Pause (Space)")
                    RemoteButton(symbol: "speaker.slash", command: .mute, help: "Mute (M)")
                }
                VStack(spacing: RemoteStyle.rowGap) {
                    RemoteButton(symbol: "tv", command: .home, help: "TV / Home (H)")
                    VolumeRocker()
                }
            }
        }
        .disabled(model.status == .connecting && model.selectedDevice == nil)
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard model.pairingDevice == nil, model.status != .needsPairing else { return .ignored }
        let command: HIDCommand?
        switch press.key {
        case .upArrow: command = .up
        case .downArrow: command = .down
        case .leftArrow: command = .left
        case .rightArrow: command = .right
        case .return: command = .select
        case .escape, .delete: command = .menu
        case .space: command = .playPause
        default:
            switch press.characters.lowercased() {
            case "h": command = .home
            case "=", "+": command = .volumeUp
            case "-": command = .volumeDown
            case "m":
                guard press.phase == .down else { return .handled }  // holding M shouldn't flicker
                command = .mute
            default: command = nil
            }
        }
        guard let command else { return .ignored }
        model.press(command)
        return .handled
    }
}
