import SwiftUI

/// One key of a shortcut, drawn as a keycap.
struct KeyTile: View {
    private let content: Text

    init(_ label: String) { content = Text(label) }
    init(systemImage: String) { content = Text(Image(systemName: systemImage)) }

    var body: some View {
        content
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(.detail)
            .padding(.horizontal, 5)
            .frame(minWidth: 20, minHeight: 20)
            .background(.tile, in: .rect(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.tile) }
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

/// A row of small buttons for choices that a symbol explains better than a word; names are in the tooltips.
struct TilePicker<Value: Hashable>: View {
    struct Option {
        let value: Value
        let name: String
        let label: Text
    }

    let options: [Option]
    let isSelected: (Value) -> Bool
    let onTap: (Value) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.value) { option in
                Tile(option: option, isSelected: isSelected(option.value)) { onTap(option.value) }
            }
        }
    }

    private struct Tile: View {
        let option: Option
        let isSelected: Bool
        let action: () -> Void
        @State private var isHovered = false

        var body: some View {
            Button(action: action) {
                option.label
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(isSelected ? .white : .detail)
                    .frame(width: 32, height: 24)
                    .background(
                        isSelected ? .ember : isHovered ? .hoveredTile : .tile,
                        in: .rect(cornerRadius: 6)
                    )
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .help(option.name)
            .accessibilityLabel(option.name)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }
}
