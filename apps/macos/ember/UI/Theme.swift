import SwiftUI

/// The tokens of `DESIGN.md`. Surfaces and controls are neutral; light is drawn as light.
extension Color {
    /// Says that Ember is at work: dimming is on, a level below the macOS minimum, "now" on a curve. Never the
    /// fill of a selected control. Used instead of the system accent, whatever that is.
    static let ember = Color(light: 0xD4561E, dark: 0xF07A45)

    /// The chosen part of a segmented picker, as the system draws it without an accent.
    static let segment = Color(light: 0xD3D2D0, dark: 0x636468)

    /// The settings window, and the cards on it.
    static let ground = Color(light: 0xF4F3F1, dark: 0x111213)
    static let card = Color(light: 0xFFFFFF, dark: 0x1B1C1E)

    private init(light: Int, dark: Int) {
        let light = NSColor(hex: light), dark = NSColor(hex: dark)
        self.init(nsColor: NSColor(name: nil) { @Sendable appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
}

private extension NSColor {
    convenience init(hex: Int) {
        self.init(
            srgbRed: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255, alpha: 1
        )
    }
}

/// Made of the text color, so that they work on cards as well as on the panel's translucent material, which washes
/// out the fainter system styles.
extension ShapeStyle where Self == Color {
    static var hairline: Color { .primary.opacity(0.08) }
    static var tile: Color { .primary.opacity(0.07) }
    static var hoveredTile: Color { .primary.opacity(0.12) }
    static var track: Color { .primary.opacity(0.1) }
    static var detail: Color { .primary.opacity(0.7) }
}

enum Metrics {
    static let panelWidth = 256.0
    static let panelPadding = 14.0
    static let spacing = 8.0
    static let cardRadius = 14.0
    static let cardPadding = 16.0
    static let pagePadding = 20.0
}

// MARK: - Motion

extension Animation {
    /// Answers the pointer: hovering, pressing, focus.
    static let touch = Animation.snappy(duration: 0.15)
    /// What an action leads to: a new level, a new selection, rows that come and go.
    static let level = Animation.snappy(duration: 0.25)
    /// Smooths what is being dragged without falling behind the pointer.
    static let follow = Animation.interactiveSpring(response: 0.12, dampingFraction: 0.9)
}

extension AnyTransition {
    /// For small things that appear in place.
    static var pop: AnyTransition { .scale(scale: 0.8).combined(with: .opacity) }
}

extension View {
    /// Animates what changes along with `value`, whoever changed it, unless the user prefers less motion.
    func motion(_ animation: Animation = .level, value: some Equatable) -> some View {
        modifier(Motion(animation: animation, value: value))
    }
}

private struct Motion<Value: Equatable>: ViewModifier {
    let animation: Animation
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

// MARK: - Buttons

/// A symbol in a circle that shows under the pointer or while it is on.
struct SymbolButton: View {
    let title: String
    let image: Image
    var color: Color?
    var isOn = false
    var size = 26.0
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            image
                .font(.system(size: size * 0.5, weight: .medium))
                .foregroundStyle(color ?? (isHovered || isOn ? .primary : .detail))
                .frame(width: size, height: size)
                .symbolVariant(isOn ? .fill : .none)
                .contentTransition(.symbolEffect(.replace))
                .background(isHovered ? .hoveredTile : isOn ? .tile : .clear, in: .circle)
                .contentShape(.circle)
                .motion(value: isOn)
                .motion(value: color)
                .motion(.touch, value: isHovered)
        }
        .buttonStyle(PressableStyle())
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

/// Removes or closes what it is on.
struct CloseButton: View {
    let title: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(isHovered ? .primary : .secondary)
                .contentShape(.circle)
                .motion(.touch, value: isHovered)
        }
        .buttonStyle(PressableStyle())
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

/// Gives way under the pointer. Unlike `plain`, it does not fade disabled buttons, on top of the fade of the row
/// they are in.
struct PressableStyle: ButtonStyle {
    var scale = 0.88

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .motion(.touch, value: configuration.isPressed)
    }
}
