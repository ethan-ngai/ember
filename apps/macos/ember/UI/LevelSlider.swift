import SwiftUI

/// Every tick is a step up in light; the chosen one stands out.
struct LevelSlider: View {
    @Binding var level: KeyboardLevel
    let floorDuty: Int

    private static let height = 26.0
    private static let inset = LevelTicks.width / 2
    /// Points around a detent that stick to it.
    private static let snapDistance = 4.0

    @FocusState private var isFocused: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false
    /// 0...1 along the slider, and kept when the pointer leaves, for the ticks to sink back where it was.
    @State private var pointer = 0.0

    var body: some View {
        GeometryReader { proxy in
            track(width: proxy.size.width)
                .contentShape(.rect)
                .gesture(drag(width: proxy.size.width))
                .onContinuousHover { phase in
                    if case .active(let place) = phase { pointer = share(at: place.x, width: proxy.size.width) }
                    isHovered = phase != .ended
                }
        }
        .frame(height: Self.height)
        .opacity(isEnabled ? 1 : 0.5)
        .focusable(interactions: .activate)
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(keys: [.leftArrow, .downArrow]) { _ in step(up: false) }
        .onKeyPress(keys: [.rightArrow, .upArrow]) { _ in step(up: true) }
        .accessibilityRepresentation {
            Slider(value: position, in: 0...1) { Text("Keyboard brightness") }
                .accessibilityValue(level.percentage(floorDuty: floorDuty))
        }
    }

    private var position: Binding<Double> {
        Binding(get: { level.sliderPosition }, set: { level = KeyboardLevel(sliderPosition: $0) })
    }

    private func track(width: Double) -> some View {
        LevelTicks(
            position: level.sliderPosition, glow: level.isDim ? 1 : 0, lift: isHovered ? 1 : 0,
            pointer: pointer, isOff: level == .off
        )
        .motion(value: level)
        .motion(.touch, value: isHovered)
        .overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.5), lineWidth: 2).padding(-5)
                    .transition(.opacity)
            }
        }
        .motion(.touch, value: isFocused)
    }

    private func share(at x: Double, width: Double) -> Double {
        min(max((x - Self.inset) / (width - 2 * Self.inset), 0), 1)
    }

    private func drag(width: Double) -> some Gesture {
        DragGesture(minimumDistance: 0).onChanged { value in
            let travel = width - 2 * Self.inset
            let position = share(at: value.location.x, width: width)
            // Hovering is not reported during a drag.
            pointer = position
            let detent = KeyboardLevel.detents.first {
                abs($0.sliderPosition - position) * travel <= Self.snapDistance
            }
            let next = detent ?? KeyboardLevel(sliderPosition: position)
            guard next != level else { return }
            if detent != nil {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            level = next
        }
    }

    private func step(up: Bool) -> KeyPress.Result {
        level = level.stepped(up: up)
        return .handled
    }
}

private struct LevelTicks: View, Animatable {
    static let width = 2.0
    private static let spacing = 5.0

    var position: Double
    /// How much of the chosen tick's color is ember, 0...1.
    var glow: Double
    /// How far the ticks under the pointer rise, 0...1.
    var lift: Double
    let pointer: Double
    let isOff: Bool

    var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { AnimatablePair(position, AnimatablePair(glow, lift)) }
        set { (position, glow, lift) = (newValue.first, newValue.second.first, newValue.second.second) }
    }

    var body: some View {
        Canvas { context, size in
            // Odd, so that one is in the middle, where macOS stops.
            let last = 2 * Int((size.width / Self.spacing / 2).rounded())
            let place = position * Double(last)
            for tick in 0...last {
                let share = Double(tick) / Double(last)
                let isChosen = tick == Int(place.rounded())
                let resting = tick == last / 2 ? 15 : 5 + 7 * share
                // The ones beside it rise a little too, so that it moves smoothly from one to the next.
                let rise = max(0, 1 - abs(Double(tick) - place) / 1.5)
                let swell = lift * max(0, 1 - abs(Double(tick) - pointer * Double(last)) / 4)
                let height = min(
                    resting + (size.height - resting) * (isChosen ? 1 : rise * 0.5) + 5 * swell, size.height
                )
                let bar = CGRect(
                    x: share * (size.width - Self.width), y: size.height - height, width: Self.width, height: height
                )
                let isLit = Double(tick) <= place.rounded() && !isOff
                let opacity = isChosen && isOff ? 0.6 : isLit ? 0.95 : 0.26 + 0.2 * swell
                let ember = isChosen ? min(max(glow, 0), 1) : 0
                let shape = Capsule().path(in: bar)
                context.fill(shape, with: .color(.primary.opacity(opacity * (1 - ember))))
                context.fill(shape, with: .color(.ember.opacity(ember)))
            }
        }
    }
}

/// The level's name, with its percentage smaller and quieter beside it.
struct LevelLabel: View {
    let level: KeyboardLevel
    let floorDuty: Int
    var font = Font.body
    var numberFont = Font.subheadline

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(level.name).font(font).contentTransition(.opacity)
            if level != .off {
                Text(level.percentage(floorDuty: floorDuty))
                    .font(numberFont)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText(value: level.sliderPosition))
                    .transition(.opacity)
            }
        }
        // Quick, to stay readable during a drag.
        .motion(.touch, value: level)
        .accessibilityElement(children: .combine)
    }
}

extension KeyboardLevel {
    /// macOS's own percent scale, carried on below its minimum of 6%.
    fileprivate func percentage(floorDuty: Int) -> String {
        switch self {
        case .off:
            return name
        case .dim(let depth):
            let share = Double(DutyScale.duty(forDepth: depth, floorDuty: floorDuty)) / Double(floorDuty)
            return (share * Self.nativeMinimum).formatted(.percent.precision(.fractionLength(1)))
        case .native(let brightness):
            return brightness.formatted(.percent.precision(.fractionLength(0)))
        }
    }
}
