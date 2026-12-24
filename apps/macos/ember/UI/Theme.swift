import SwiftUI

extension Color {
    /// Used instead of the system accent, so that dimming looks the same whatever accent the user picked.
    static let ember = Color(red: 1, green: 0.42, blue: 0.16)
    private static let coal = Color(red: 0.55, green: 0.13, blue: 0.05)
    private static let flame = Color(red: 1, green: 0.80, blue: 0.42)

    static let glow = Gradient(stops: [
        .init(color: .coal, location: 0),
        .init(color: .ember, location: KeyboardLevel.dimRange.upperBound),
        .init(color: .flame, location: 1),
    ])
}

/// Fills and text for the panel. Its translucent material washes out the fainter system styles.
extension ShapeStyle where Self == Color {
    static var track: Color { .primary.opacity(0.16) }
    static var tile: Color { .primary.opacity(0.09) }
    static var hoveredTile: Color { .primary.opacity(0.16) }
    static var detail: Color { .primary.opacity(0.7) }
}

extension View {
    /// The filled shape behind a symbol button's label, brighter under the pointer.
    func hoverTile(isOn: Bool = false, width: Double, height: Double, in shape: some Shape) -> some View {
        modifier(HoverTile(isOn: isOn, width: width, height: height, shape: shape))
    }
}

private struct HoverTile<Outline: Shape>: ViewModifier {
    let isOn: Bool
    let width: Double
    let height: Double
    let shape: Outline
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .foregroundStyle(isOn ? .white : .detail)
            .frame(width: width, height: height)
            .background(isOn ? .ember : isHovered ? .hoveredTile : .tile, in: shape)
            .contentShape(shape)
            .onHover { isHovered = $0 }
    }
}

enum Metrics {
    static let panelWidth = 272.0
    static let panelPadding = 14.0
    static let spacing = 12.0
}

extension Animation {
    static let level = Animation.snappy(duration: 0.25)
}
