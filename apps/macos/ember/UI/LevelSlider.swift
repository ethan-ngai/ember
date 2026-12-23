import SwiftUI

/// Brightness slider covering off, Ember's range and the macOS range. It catches on a few marked levels.
struct LevelSlider: View {
    @Binding var level: KeyboardLevel
    let floorDuty: Int

    private static let height = 22.0
    private static let thumbSize = 18.0
    private static let inset = height / 2
    /// Points around a detent that stick to it.
    private static let snapDistance = 4.0

    @FocusState private var isFocused: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        GeometryReader { proxy in
            track(width: proxy.size.width)
                .contentShape(.rect)
                .gesture(drag(width: proxy.size.width))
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
        let travel = width - 2 * Self.inset
        let thumb = Self.inset + level.sliderPosition * travel

        return ZStack(alignment: .leading) {
            Capsule().fill(.track)
            LinearGradient(gradient: Color.glow, startPoint: .leading, endPoint: .trailing)
                .mask(alignment: .leading) {
                    Capsule().frame(width: thumb + Self.inset)
                }
                .opacity(level == .off ? 0 : 1)
            ForEach(KeyboardLevel.detents, id: \.sliderPosition) { detent in
                Circle()
                    .fill(detent.sliderPosition < level.sliderPosition ? .white.opacity(0.35) : .primary.opacity(0.3))
                    .frame(width: 4, height: 4)
                    .offset(x: Self.inset + detent.sliderPosition * travel - 2)
            }
            Circle()
                .fill(.white)
                .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
                .frame(width: Self.thumbSize, height: Self.thumbSize)
                .offset(x: thumb - Self.thumbSize / 2)
        }
        .overlay {
            if isFocused { Capsule().strokeBorder(Color.ember, lineWidth: 2).padding(-3) }
        }
    }

    private func drag(width: Double) -> some Gesture {
        DragGesture(minimumDistance: 0).onChanged { value in
            let travel = width - 2 * Self.inset
            let position = min(max((value.location.x - Self.inset) / travel, 0), 1)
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

private extension KeyboardLevel {
    /// macOS's own percent scale, carried on below its minimum. For VoiceOver, where a name is too coarse.
    func percentage(floorDuty: Int) -> String {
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
