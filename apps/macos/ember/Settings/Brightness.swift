import Foundation

/// How the keyboard brightness is decided: by the user or by something Ember watches, never both.
nonisolated enum Brightness: Equatable, Codable {
    case fixed(KeyboardLevel)
    /// Wherever the source's `LightCurve` says, held by Ember even at levels macOS could hold.
    case following(LightSource)

    var source: LightSource? {
        if case .following(let source) = self { source } else { nil }
    }

    /// Nil when it is left to macOS.
    var dimming: Dimming? {
        switch self {
        case .fixed(.dim(let depth)): .fixed(depth: depth)
        case .following(let source): .following(source)
        case .fixed: nil
        }
    }
}

/// The part of `Brightness` that needs Ember.
nonisolated enum Dimming: Equatable, Codable {
    case fixed(depth: Double)
    case following(LightSource)

    var brightness: Brightness {
        switch self {
        case .fixed(let depth): .fixed(.dim(depth: depth))
        case .following(let source): .following(source)
        }
    }
}

nonisolated enum LightSource: String, Codable, CodingKeyRepresentable, CaseIterable {
    case room, screen
}

/// A smooth curve from light to keyboard brightness, through a level the user sets at each of five stops.
nonisolated struct LightCurve: Equatable {
    static let stopCount = 5

    /// Slider positions, 0...1, from the least light to the most. They may go up and down freely: bright keys
    /// by a lamp and none in daylight make sense.
    private(set) var positions: [Double]

    /// - Returns: nil unless there is one position per stop.
    init?(positions: [Double]) {
        guard positions.count == Self.stopCount else { return nil }
        self.positions = positions.map { min(max($0, 0), 1) }
    }

    static func standard(for source: LightSource) -> LightCurve {
        switch source {
        case .room: LightCurve(positions: [0.1, 0.18, 0.3, 0.45, 0.5])!
        case .screen: LightCurve(positions: [0.1, 0.2, 0.3, 0.4, 0.5])!
        }
    }

    func level(ofStop stop: Int) -> KeyboardLevel { KeyboardLevel(sliderPosition: positions[stop]) }

    mutating func set(_ level: KeyboardLevel, atStop stop: Int) {
        positions[stop] = level.sliderPosition
    }

    /// A cubic through the stops. It is level at every peak and dip, so between two stops it never leaves the
    /// range between them: the keys get no brighter or darker than what was set.
    ///
    /// - Parameter amount: of light, 0...1.
    func position(at amount: Double) -> Double {
        let place = min(max(amount, 0), 1) * Double(Self.stopCount - 1)
        let stop = min(Int(place), Self.stopCount - 2)
        let t = place - Double(stop)
        let start = positions[stop], end = positions[stop + 1]
        let bend = t * (1 - t) * ((1 - t) * slope(atStop: stop) - t * slope(atStop: stop + 1))
        return min(max(start + (end - start) * t * t * (3 - 2 * t) + bend, min(start, end)), max(start, end))
    }

    /// Per stop. The harmonic mean of the slopes on both sides is what keeps the cubic from overshooting
    /// (Fritsch and Butland's method).
    private func slope(atStop stop: Int) -> Double {
        let before = stop > 0 ? positions[stop] - positions[stop - 1] : nil
        let after = stop < Self.stopCount - 1 ? positions[stop + 1] - positions[stop] : nil
        guard let before, let after else { return before ?? after ?? 0 }
        return before * after > 0 ? 2 * before * after / (before + after) : 0
    }
}

nonisolated extension LightCurve: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let curve = LightCurve(positions: try container.decode([Double].self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Wrong number of stops")
        }
        self = curve
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(positions)
    }
}
