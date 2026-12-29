import SwiftUI

/// Sizes and colors modelled on the aluminum Siri Remote.
enum RemoteStyle {
    static let width: CGFloat = 232
    static let margin: CGFloat = 17
    static let padSize = width - margin * 2
    static let buttonSize: CGFloat = 78
    static let columnGap: CGFloat = 18
    static let rowGap: CGFloat = 13

    static let bodyTop = NSColor(white: 0.91, alpha: 1)
    static let bodyBottom = NSColor(white: 0.66, alpha: 1)

    static func button(pressed: Bool) -> LinearGradient {
        LinearGradient(colors: [Color(white: pressed ? 0.30 : 0.14), Color(white: pressed ? 0.26 : 0.09)],
                       startPoint: .top, endPoint: .bottom)
    }
}
