import SwiftUI

/// Sends "down" on touch and "up" on release so long-presses work like the real remote.
struct HoldGesture: ViewModifier {
    @EnvironmentObject var model: RemoteModel
    let command: HIDCommand
    @Binding var pressed: Bool

    func body(content: Content) -> some View {
        content.gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !pressed {
                        pressed = true
                        model.buttonDown(command)
                    }
                }
                .onEnded { _ in
                    pressed = false
                    model.buttonUp(command)
                }
        )
    }
}

/// The look shared by the round black buttons.
struct RoundButtonFace<Label: View>: View {
    let pressed: Bool
    @ViewBuilder let label: Label

    var body: some View {
        label
            .font(.system(size: 23, weight: .regular))
            .foregroundStyle(.white)
            .frame(width: RemoteStyle.buttonSize, height: RemoteStyle.buttonSize)
            .background(Circle().fill(RemoteStyle.button(pressed: pressed)))
            .overlay(Circle().strokeBorder(.black.opacity(0.6)))
            .contentShape(Circle())
    }
}

struct RoundButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        RoundButtonFace(pressed: configuration.isPressed) { configuration.label }
    }
}

struct RemoteButton: View {
    let symbol: String
    let command: HIDCommand
    var help: String = ""
    @State private var pressed = false

    var body: some View {
        RoundButtonFace(pressed: pressed) { Image(systemName: symbol) }
            .modifier(HoldGesture(command: command, pressed: $pressed))
            .help(help)
    }
}

/// Wakes or sleeps the Apple TV, depending on its current state.
struct PowerButton: View {
    @EnvironmentObject var model: RemoteModel

    var body: some View {
        Button { model.togglePower() } label: { Image(systemName: "power") }
            .buttonStyle(Style())
            .focusable(false)
            .help("Wake / Sleep")
            .accessibilityLabel("Wake or sleep")
    }

    /// Outlined rather than filled, like the real one.
    private struct Style: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.black.opacity(0.85))
                .frame(width: 34, height: 34)
                .background(Circle().fill(.black.opacity(configuration.isPressed ? 0.18 : 0)))
                .overlay(Circle().strokeBorder(.black.opacity(0.45)))
                .contentShape(Circle())
        }
    }
}

struct VolumeRocker: View {
    @State private var upPressed = false
    @State private var downPressed = false

    private let shape = RoundedRectangle(cornerRadius: RemoteStyle.buttonSize / 2, style: .circular)

    var body: some View {
        VStack(spacing: 0) {
            half(symbol: "plus", command: .volumeUp, pressed: $upPressed)
            half(symbol: "minus", command: .volumeDown, pressed: $downPressed)
        }
        .frame(width: RemoteStyle.buttonSize, height: RemoteStyle.buttonSize * 2 + RemoteStyle.rowGap)
        .background(shape.fill(RemoteStyle.button(pressed: false)))
        .clipShape(shape)
        .overlay(shape.strokeBorder(.black.opacity(0.6)))
    }

    private func half(symbol: String, command: HIDCommand, pressed: Binding<Bool>) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 23, weight: .regular))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(pressed.wrappedValue ? Color(white: 0.28) : .clear)
            .contentShape(Rectangle())
            .modifier(HoldGesture(command: command, pressed: pressed))
    }
}

struct ClickPad: View {
    @EnvironmentObject var model: RemoteModel
    @AppStorage(SwipeSensitivity.key) private var sensitivity = SwipeSensitivity.medium
    @State private var lit: Set<HIDCommand> = []
    private let size = RemoteStyle.padSize
    private let centerSize = RemoteStyle.padSize * 0.57

    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [Color(white: 0.17), Color(white: 0.07)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(Circle().strokeBorder(.black.opacity(0.6)))
            PadDot(pressed: lit.contains(.up)).offset(y: -size * 0.445)
            PadDot(pressed: lit.contains(.down)).offset(y: size * 0.445)
            PadDot(pressed: lit.contains(.left)).offset(x: -size * 0.445)
            PadDot(pressed: lit.contains(.right)).offset(x: size * 0.445)
            CenterButton(size: centerSize, pressed: lit.contains(.select))
            // All pad input (clicks, taps, two-finger scroll, edge swipe) goes through this layer.
            TrackpadSurface(
                centerRadius: centerSize / 2,
                stepDistance: sensitivity.stepDistance,
                onDown: { command in
                    lit.insert(command)
                    model.buttonDown(command)
                },
                onUp: { command in
                    lit.remove(command)
                    model.buttonUp(command)
                },
                onTap: { command in
                    model.press(command)
                    flash(command)
                })
                .clipShape(Circle())
                .help("Two-finger swipe to move · tap to select · swipe in from the left edge to go back")
        }
        .frame(width: size, height: size)
    }

    private func flash(_ command: HIDCommand) {
        guard command != .menu else { return }
        lit.insert(command)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { lit.remove(command) }
    }
}

/// The white dots at the edges of the clickpad; they glow when that direction is pressed.
struct PadDot: View {
    let pressed: Bool

    var body: some View {
        Circle()
            .fill(.white)
            .frame(width: 4, height: 4)
            .scaleEffect(pressed ? 1.8 : 1)
            .shadow(color: .white.opacity(pressed ? 0.9 : 0), radius: 6)
            .animation(.easeOut(duration: 0.1), value: pressed)
    }
}

struct CenterButton: View {
    let size: CGFloat
    let pressed: Bool

    var body: some View {
        Circle()
            .fill(LinearGradient(colors: [Color(white: pressed ? 0.22 : 0.09), Color(white: pressed ? 0.30 : 0.17)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(Circle().strokeBorder(.black, lineWidth: 1))
            .frame(width: size, height: size)
            .animation(.easeOut(duration: 0.1), value: pressed)
    }
}
