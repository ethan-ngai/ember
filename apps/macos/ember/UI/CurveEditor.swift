import SwiftUI

/// The curve the keys follow, drawn as it is used, with a point to drag at every stop and a dot at the light
/// right now.
struct CurveEditor: View {
    let model: AppModel
    let source: LightSource

    private static let pointSize = 14.0
    /// Points around the macOS minimum that stick to it.
    private static let snapDistance = 3.0
    private static let minimum = KeyboardLevel.native(brightness: KeyboardLevel.nativeMinimum)

    private enum Target: Equatable { case stop(Int), light }

    /// Tied to where the drag began, so an interrupted one cannot leave a point grabbed.
    @State private var grabbed: (start: CGPoint, stop: Int)?
    @GestureState private var isDragging = false
    @State private var hovered: Target?
    @FocusState private var focused: Int?

    private var curve: LightCurve { model.settings.curve(for: source) }

    var body: some View {
        // The light may be of a source that nothing follows yet, so nothing else announces its changes.
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let light = model.light(of: source)
            VStack(spacing: 8) {
                GeometryReader { proxy in plot(width: proxy.size.width, light: light) }
                    .frame(height: Plot.height)
                HStack(spacing: 0) {
                    ForEach(source.stops.indices, id: \.self) { stop in
                        VStack(spacing: 3) {
                            Image(systemName: source.stops[stop].symbol)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(height: 14)
                            Text(source.stops[stop].name).contentTransition(.opacity)
                        }
                        .font(.caption)
                        .foregroundStyle(hovered == .stop(stop) ? .primary : .secondary)
                        .frame(maxWidth: .infinity)
                    }
                }
                .motion(value: source)
                .motion(.touch, value: hovered)
                if light == nil {
                    Text(source.unavailable + " The keys keep their last brightness.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                }
            }
            .motion(value: light == nil)
        }
    }

    // MARK: - Plot

    private func amount(ofStop stop: Int) -> Double { Double(stop) / Double(LightCurve.stopCount - 1) }

    private func plot(width: Double, light: Double?) -> some View {
        let minimumY = Plot.y(Self.minimum.sliderPosition)

        return ZStack(alignment: .topLeading) {
            Rectangle().fill(.primary.opacity(0.04))
            CurveShape(curve: curve, isFilled: true).fill(.primary.opacity(0.06))
            Path { path in
                path.move(to: CGPoint(x: 0, y: minimumY))
                path.addLine(to: CGPoint(x: width, y: minimumY))
            }
            .stroke(.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            Text("macOS minimum")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .offset(x: 8, y: minimumY - 15)
            CurveShape(curve: curve, isFilled: false)
                .stroke(.primary.opacity(0.75), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            ForEach(source.stops.indices, id: \.self) { point($0, width: width) }
            if let light {
                let level = KeyboardLevel(sliderPosition: curve.position(at: light))
                let place = CGPoint(x: Plot.x(light, width), y: Plot.y(curve.position(at: light)))
                Circle()
                    .fill(Color.ember)
                    .frame(width: 8, height: 8)
                    .background { Circle().fill(Color.ember.opacity(0.22)).frame(width: 18, height: 18) }
                    .overlay { if hovered == .light { tag("Now: \(level.name)", at: place) } }
                    .position(place)
                    .motion(value: light)
                    .transition(.opacity)
                    .allowsHitTesting(false)
                    .accessibilityElement()
                    .accessibilityLabel("Now")
                    .accessibilityValue(level.name)
            }
        }
        .motion(isDragging ? .follow : .level, value: curve)
        .motion(value: light == nil)
        .motion(.touch, value: hovered)
        .motion(.touch, value: focused)
        .motion(.touch, value: isDragging)
        .clipShape(.rect(cornerRadius: 10))
        .contentShape(.rect)
        .onContinuousHover { phase in
            guard case .active(let place) = phase else { return hovered = nil }
            let isOnLight = light.map {
                hypot(place.x - Plot.x($0, width), place.y - Plot.y(curve.position(at: $0))) < 10
            } ?? false
            hovered = isOnLight ? .light : .stop(stop(at: place.x, width))
        }
        .gesture(drag(width: width))
    }

    private func drag(width: Double) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
            .onChanged { value in
                let stop = grabbed.flatMap { $0.start == value.startLocation ? $0.stop : nil }
                    ?? stop(at: value.startLocation.x, width)
                grabbed = (value.startLocation, stop)
                let position = min(max((Plot.height - Plot.inset - value.location.y) / Plot.travel, 0), 1)
                let isNearMinimum = abs(position - Self.minimum.sliderPosition) * Plot.travel <= Self.snapDistance
                set(isNearMinimum ? Self.minimum : KeyboardLevel(sliderPosition: position), at: stop)
            }
    }

    private func stop(at x: Double, _ width: Double) -> Int {
        min(max(Int(x / width * Double(LightCurve.stopCount)), 0), LightCurve.stopCount - 1)
    }

    private func point(_ stop: Int, width: Double) -> some View {
        let level = curve.level(ofStop: stop)
        let place = CGPoint(x: Plot.x(amount(ofStop: stop), width), y: Plot.y(level.sliderPosition))
        let isGrabbed = isDragging && grabbed?.stop == stop
        return Circle()
            .fill(.white)
            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            .frame(width: Self.pointSize, height: Self.pointSize)
            .scaleEffect(isGrabbed ? 1.3 : hovered == .stop(stop) ? 1.15 : 1)
            .overlay {
                if focused == stop {
                    Circle().strokeBorder(.primary.opacity(0.5), lineWidth: 2).padding(-4).transition(.opacity)
                }
            }
            .overlay {
                if hovered == .stop(stop) || (focused == stop && hovered == nil) { tag(level.name, at: place) }
            }
            .focusable(interactions: .activate)
            .focusEffectDisabled()
            .focused($focused, equals: stop)
            .onKeyPress(.downArrow) { step(stop, up: false) }
            .onKeyPress(.upArrow) { step(stop, up: true) }
            .accessibilityRepresentation {
                Slider(value: Binding(
                    get: { level.sliderPosition }, set: { set(KeyboardLevel(sliderPosition: $0), at: stop) }
                ), in: 0...1) { Text(source.stops[stop].name) }
                .accessibilityValue(level.name)
            }
            .position(place)
    }

    /// Goes below its point where there is no room above.
    private func tag(_ text: String, at place: CGPoint) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.regularMaterial, in: .capsule)
            .fixedSize()
            .contentTransition(.opacity)
            .transition(.pop)
            .offset(y: place.y < 34 ? 21 : -21)
    }

    private func step(_ stop: Int, up: Bool) -> KeyPress.Result {
        set(curve.level(ofStop: stop).stepped(up: up), at: stop)
        return .handled
    }

    private func set(_ level: KeyboardLevel, at stop: Int) {
        model.setCurve(level, atStop: stop, for: source)
    }
}

/// Where things are on the plot.
private nonisolated enum Plot {
    static let height = 170.0
    static let inset = 12.0
    static let travel = height - 2 * inset

    /// Stops sit above their labels, in the middle of equal columns.
    static func x(_ amount: Double, _ width: Double) -> Double {
        let column = width / Double(LightCurve.stopCount)
        return column / 2 + amount * (width - column)
    }

    static func y(_ position: Double) -> Double { height - inset - position * travel }
}

/// Moves from one curve to another by way of the curves between them.
private nonisolated struct CurveShape: Shape {
    var curve: LightCurve
    /// Down to the bottom of the plot.
    let isFilled: Bool

    typealias Pair = AnimatablePair<Double, Double>

    var animatableData: AnimatablePair<Pair, AnimatablePair<Pair, Double>> {
        get {
            let stops = curve.positions
            return AnimatablePair(Pair(stops[0], stops[1]), AnimatablePair(Pair(stops[2], stops[3]), stops[4]))
        }
        set {
            let (start, middle, end) = (newValue.first, newValue.second.first, newValue.second.second)
            curve = LightCurve(positions: [start.first, start.second, middle.first, middle.second, end]) ?? curve
        }
    }

    func path(in rect: CGRect) -> Path {
        Path { path in
            // Flat out to the edges: there is no less light than none, and more than daylight changes nothing.
            path.move(to: CGPoint(x: 0, y: Plot.y(curve.position(at: 0))))
            for step in 0...100 {
                let amount = Double(step) / 100
                path.addLine(to: CGPoint(x: Plot.x(amount, rect.width), y: Plot.y(curve.position(at: amount))))
            }
            path.addLine(to: CGPoint(x: rect.width, y: Plot.y(curve.position(at: 1))))
            guard isFilled else { return }
            path.addLine(to: CGPoint(x: rect.width, y: rect.height))
            path.addLine(to: CGPoint(x: 0, y: rect.height))
            path.closeSubpath()
        }
    }
}

private extension LightSource {
    /// One for each of `LightCurve.stopCount`.
    var stops: [(name: String, symbol: String)] {
        switch self {
        case .room: [
            ("Dark", "moon.fill"), ("Dusky", "moon.haze"), ("Lamplight", "lamp.table"),
            ("Bright", "lightbulb.max"), ("Daylight", "sun.max.fill"),
        ]
        case .screen: [
            ("Dimmest", "sun.min"), ("25%", "sun.min"), ("50%", "sun.max"), ("75%", "sun.max"),
            ("Brightest", "sun.max.fill"),
        ]
        }
    }
}
