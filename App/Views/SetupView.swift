import ServiceManagement
import SwiftUI

/// First-run setup (later Apple TVs only need `PairingCard`): choose an Apple TV → enter its code → add to menu bar.
/// Every step shares one fixed size so the window never jumps around.
struct SetupView: View {
    enum Step: Int, CaseIterable { case chooseTV, enterCode, done }

    @EnvironmentObject var model: RemoteModel
    @State private var step: Step
    @State private var chosenID: String?
    @State private var pin = ""
    @State private var submitted = false
    @State private var openAtLogin = true
    let onDone: () -> Void

    static let size = CGSize(width: 500, height: 384)  // + title bar ≈ 416 window

    init(step: Step = .chooseTV, device: AppleTV? = nil, pin: String = "", onDone: @escaping () -> Void) {
        _step = State(initialValue: step)
        _chosenID = State(initialValue: device?.id)
        _pin = State(initialValue: pin)
        self.onDone = onDone
    }

    private var chosen: AppleTV? { model.devices.first { $0.id == chosenID } ?? model.selectedDevice }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.bottom, 22)

            Group {
                switch step {
                case .chooseTV: chooseTV
                case .enterCode: enterCode
                case .done: done
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))
            .id(step)

            footer
        }
        .padding(.horizontal, 32)
        .padding(.top, 10)  // the (hidden) title bar above already adds space
        .padding(.bottom, 24)
        .frame(width: Self.size.width, height: Self.size.height)
        .animation(.snappy(duration: 0.35), value: step)
        .onChange(of: model.status) { _, status in
            if step == .enterCode, submitted, status == .connected { step = .done }
        }
    }

    // MARK: Header & footer

    private var header: some View {
        HStack(spacing: 16) {
            Image(nsImage: NSImage(named: "AppIcon") ?? NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 22, weight: .bold))
                Text(subtitle).font(.system(size: 13)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private var title: String {
        switch step {
        case .chooseTV: "Welcome to MenuMote"
        case .enterCode: "Enter the code on your TV"
        case .done: "You're all set"
        }
    }

    private var subtitle: String {
        switch step {
        case .chooseTV: "Control your Apple TV from the menu bar. First, pick which one."
        case .enterCode: "\(chosen?.name ?? "Your Apple TV") is showing a 4-digit code."
        case .done: "MenuMote is paired with \(chosen?.name ?? "your Apple TV")."
        }
    }

    private var footer: some View {
        HStack {
            StepDots(current: step.rawValue, count: Step.allCases.count)
            Spacer()
            switch step {
            case .chooseTV:
                Button("Continue") { startPairing() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosenID == nil)
            case .enterCode:
                Button("Back") {
                    model.cancelPairing()
                    submitted = false
                    pin = ""
                    step = .chooseTV
                }
            case .done:
                Button("Done") {
                    if openAtLogin, SMAppService.mainApp.status != .enabled {
                        try? SMAppService.mainApp.register()
                    }
                    onDone()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large)
    }

    // MARK: Step 1 — choose TV

    private var chooseTV: some View {
        VStack(spacing: 10) {
            if model.devices.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Looking for Apple TVs on your network…").font(.callout)
                    Text("Make sure this Mac and your Apple TV are on the same Wi-Fi network.")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.devices) { device in
                            DeviceRow(device: device, selected: device.id == chosenID)
                                .onTapGesture { chosenID = device.id }
                                .onTapGesture(count: 2) { chosenID = device.id; startPairing() }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .onAppear { if chosenID == nil { chosenID = model.devices.count == 1 ? model.devices[0].id : nil } }
        .onChange(of: model.devices) { _, devices in
            if chosenID == nil, devices.count == 1 { chosenID = devices[0].id }
        }
    }

    private func startPairing() {
        guard let device = model.devices.first(where: { $0.id == chosenID }) else { return }
        pin = ""
        submitted = false
        step = .enterCode
        model.beginPairing(with: device)
    }

    // MARK: Step 2 — code

    private var failure: String? {
        if case .failed(let message) = model.status { return message }
        return nil
    }

    private var enterCode: some View {
        VStack(spacing: 18) {
            PINField(pin: $pin, enabled: model.status == .awaitingPIN && !model.busy) { code in
                submitted = true
                model.submitPIN(code)
            }
            .padding(.top, 18)

            Group {
                if let failure {
                    VStack(spacing: 10) {
                        Label(failure, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                        Button("Get a New Code") { startPairing() }
                    }
                } else if model.busy && submitted {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Pairing…") }
                } else if model.status != .awaitingPIN {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Asking \(chosen?.name ?? "your Apple TV") for a code…")
                    }
                } else {
                    Text("Can't see a code? Make sure your TV is on and showing the Apple TV.")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .frame(minHeight: 60, alignment: .top)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Step 3 — done

    private var done: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Put MenuMote in your menu bar")
                .font(.headline)
            InstructionRow(number: 1, symbol: "switch.2", text: "Click **Control Center** in the menu bar.")
            InstructionRow(number: 2, symbol: "pencil", text: "Click **Edit Controls** at the bottom.")
            InstructionRow(number: 3, symbol: "plus.circle", text: "Add **MenuMote**, then drag it up into the menu bar.")
            Toggle("Open MenuMote when I log in", isOn: $openAtLogin)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Pieces

private struct DeviceRow: View {
    let device: AppleTV
    let selected: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "appletv.fill")
                .font(.system(size: 20))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 10).fill(.black.gradient))
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name).font(.system(size: 14, weight: .semibold))
                Text(device.modelName).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 20))
                .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.5))
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(selected ? Color.accentColor.opacity(0.7) : .clear, lineWidth: 1.5)
        )
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.15), value: selected)
    }
}

private struct InstructionRow: View {
    let number: Int
    let symbol: String
    let text: LocalizedStringKey

    var body: some View {
        HStack(spacing: 12) {
            Text("\(number)")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.accentColor.opacity(0.18)))
                .foregroundStyle(Color.accentColor)
            Text(text).font(.system(size: 13))
            Spacer(minLength: 0)
            Image(systemName: symbol).foregroundStyle(.secondary)
        }
    }
}

private struct StepDots: View {
    let current: Int
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i == current ? Color.accentColor : Color.primary.opacity(0.2))
                    .frame(width: i == current ? 18 : 7, height: 7)
            }
        }
        .animation(.snappy, value: current)
    }
}
