import Foundation

/// How far two fingers travel for each directional step. Stored in UserDefaults by raw value.
enum SwipeSensitivity: String, CaseIterable, Identifiable {
    case veryLow, low, medium, high, veryHigh

    static let key = "swipeSensitivity"

    var id: Self { self }

    var title: String {
        switch self {
        case .veryLow: "Very Low"
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .veryHigh: "Very High"
        }
    }

    /// Points of finger travel per step.
    var stepDistance: CGFloat {
        switch self {
        case .veryLow: 90
        case .low: 54
        case .medium: 32
        case .high: 20
        case .veryHigh: 12
        }
    }
}
