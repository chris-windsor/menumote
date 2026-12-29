import SwiftUI

/// Four big digit boxes backed by a hidden text field; submits automatically on the 4th digit.
struct PINField: View {
    @Binding var pin: String
    var enabled: Bool
    var compact = false
    var onComplete: (String) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            TextField("", text: $pin)
                .textFieldStyle(.plain)
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .focused($focused)
                .disabled(!enabled)
                .onChange(of: pin) { _, new in
                    let digits = String(new.filter(\.isNumber).prefix(4))
                    if digits != new { pin = digits; return }
                    if digits.count == 4 { onComplete(digits) }
                }
            HStack(spacing: compact ? 8 : 12) {
                ForEach(0..<4, id: \.self) { i in
                    let chars = Array(pin)
                    let isCurrent = focused && enabled && i == min(chars.count, 3)
                    Text(i < chars.count ? String(chars[i]) : "")
                        .font(.system(size: compact ? 24 : 32, weight: .semibold, design: .rounded))
                        .frame(width: compact ? 42 : 58, height: compact ? 52 : 70)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.06)))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(isCurrent ? Color.accentColor : Color.primary.opacity(0.15),
                                              lineWidth: isCurrent ? 2 : 1)
                        )
                }
            }
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
        }
        .onAppear { focused = true }
        .onChange(of: enabled) { _, isEnabled in
            if isEnabled { pin = ""; focused = true }
        }
    }
}
