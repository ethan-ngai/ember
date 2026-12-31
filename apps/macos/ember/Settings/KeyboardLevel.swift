import Foundation

/// A keyboard brightness as the user picks it: off, below the macOS minimum, or a normal macOS level.
nonisolated enum KeyboardLevel: Equatable, Codable {
    case off
    /// Held by Ember; 0 is the dimmest, 1 is just under the macOS minimum.
    case dim(depth: Double)
    /// Held by macOS, 0...1.
    case native(brightness: Double)

    var isDim: Bool {
        depth != nil
    }

    var depth: Double? {
        if case .dim(let depth) = self { depth } else { nil }
    }
}

/// Places every level on one slider. Dimming gets as much travel as the whole native range, because
/// that is where fine control matters.
nonisolated extension KeyboardLevel {
    /// First step of the macOS brightness control.
    static let nativeMinimum = 1.0 / 16

    static let dimRange = 0.05...0.5
    private static let dimSpan = dimRange.upperBound - dimRange.lowerBound

    init(sliderPosition position: Double) {
        switch position {
        case ..<(Self.dimRange.lowerBound / 2):
            self = .off
        case ..<Self.dimRange.upperBound:
            self = .dim(depth: max(position - Self.dimRange.lowerBound, 0) / Self.dimSpan)
        default:
            let fraction = (min(position, 1) - Self.dimRange.upperBound) / (1 - Self.dimRange.upperBound)
            self = .native(brightness: Self.nativeMinimum + fraction * (1 - Self.nativeMinimum))
        }
    }

    var sliderPosition: Double {
        switch self {
        case .off:
            return 0
        case .dim(let depth):
            return Self.dimRange.lowerBound + min(max(depth, 0), 1) * Self.dimSpan
        case .native(let brightness):
            let fraction = (min(max(brightness, Self.nativeMinimum), 1) - Self.nativeMinimum) / (1 - Self.nativeMinimum)
            return Self.dimRange.upperBound + fraction * (1 - Self.dimRange.upperBound)
        }
    }

    /// Stops for keyboard shortcuts: off, the dimmed levels, then sixteen (or 32) steps like macOS's own.
    private static func stops(fine: Bool) -> [KeyboardLevel] {
        let native = fine ? 32 : 16
        var depths = Array(stride(from: 0, to: 20, by: fine ? 1 : 2))
        // These two would light the LEDs exactly like the step before them.
        depths.removeAll { $0 == 1 || $0 == 3 }

        let dimmed = depths.map { KeyboardLevel.dim(depth: Double($0) / 20) }
        let bright = (native / 16...native).map { KeyboardLevel.native(brightness: Double($0) / Double(native)) }
        return [.off] + dimmed + bright
    }

    func stepped(up: Bool, fine: Bool = false) -> KeyboardLevel {
        let position = sliderPosition, stops = Self.stops(fine: fine)
        let next = up
            ? stops.first { $0.sliderPosition > position + 0.001 }
            : stops.last { $0.sliderPosition < position - 0.001 }
        return next ?? self
    }

    /// Levels the slider catches on: three dimmed ones and the macOS minimum.
    static let detents: [KeyboardLevel] = [
        .dim(depth: 0), standardDim, .dim(depth: 0.7), .native(brightness: nativeMinimum),
    ]
    static let standardDim = KeyboardLevel.dim(depth: 0.4)

    var name: String {
        switch self {
        case .off: "Off"
        case .dim(..<0.2): "Faint"
        case .dim(..<0.55): "Dim"
        case .dim: "Soft"
        case .native(...0.3): "Low"
        case .native(...0.7): "Medium"
        case .native: "Bright"
        }
    }
}
