import SwiftUI

struct KeyTile: View {
    private let content: Text

    init(_ label: String) { content = Text(label) }
    init(systemImage: String) { content = Text(Image(systemName: systemImage)) }

    var body: some View {
        content
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.detail)
            .padding(.horizontal, 5)
            .frame(minWidth: 20, minHeight: 20)
            .background(.tile, in: .rect(cornerRadius: 6))
            .transition(.pop)
    }
}

struct KeyTiles: View {
    let hotKey: HotKey

    var body: some View {
        HStack(spacing: 3) {
            ModifierTiles(modifiers: hotKey.modifiers)
            if hotKey.isBrightnessKey {
                KeyTile(systemImage: hotKey == .brightnessUp(hotKey.modifiers) ? "sun.max" : "sun.min")
                    .accessibilityLabel(hotKey.label)
            } else {
                KeyTile(hotKey.label)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// In the order macOS lists them.
struct ModifierTiles: View {
    let modifiers: Set<ShortcutModifier>

    var body: some View {
        HStack(spacing: 3) {
            ForEach(ShortcutModifier.allCases.filter(modifiers.contains)) { modifier in
                KeyTile(modifier.symbol).accessibilityLabel(modifier.rawValue)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
