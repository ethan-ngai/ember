import AppKit
import SwiftUI

/// Compact menu bar controls for active dimming.
struct MenuBarContentView: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var model: EmberAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Ember")
                    .font(.headline)

                Spacer()

                Button {
                    openSettingsWindow()
                } label: {
                    Image(systemName: "gearshape")
                        .imageScale(.medium)
                }
                .buttonStyle(.borderless)
                .keyboardShortcut(",", modifiers: .command)
                .help("Settings")
            }

            Picker("Preset", selection: presetSelectionBinding) {
                Label("Custom", systemImage: "slider.horizontal.3")
                    .tag(PresetSelection.custom)

                ForEach(KeyboardBrightnessPreset.allCases) { preset in
                    Label(preset.title, systemImage: preset.systemImage)
                        .tag(PresetSelection.preset(preset))
                }
            }
            .pickerStyle(.menu)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Keyboard Brightness")
                    Spacer()
                    rangeLabel
                }

                BrightnessSlider(value: brightnessBinding)
            }

            Divider()

            HStack {
                Spacer()
                Button("Quit") {
                    model.quit()
                }
            }
        }
        .frame(width: 260)
        .padding()
    }

    private func openSettingsWindow() {
        openWindow(id: "settings")
        NSApp.activate(ignoringOtherApps: true)
    }

    private var rangeLabel: some View {
        Text(model.preferences.isSubMinimum ? "Sub-minimum" : "Normal")
            .font(.caption.weight(.medium))
            .foregroundStyle(model.preferences.isSubMinimum ? .orange : .secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.quaternary, in: Capsule())
    }

    /// Continuous brightness position shared with settings.
    private var brightnessBinding: Binding<Double> {
        Binding(
            get: {
                model.preferences.brightnessPosition
            },
            set: { value in
                model.setBrightnessPosition(value)
            }
        )
    }

    /// Picker selection includes Custom so manual slider changes remain visible.
    private var presetSelectionBinding: Binding<PresetSelection> {
        Binding(
            get: {
                model.preferences.selectedPreset.map(PresetSelection.preset) ?? .custom
            },
            set: { selection in
                if case .preset(let preset) = selection {
                    model.setPreset(preset)
                }
            }
        )
    }
}

/// Shared picker value for preset menus that need a non-actionable Custom state.
enum PresetSelection: Hashable {
    case custom
    case preset(KeyboardBrightnessPreset)
}

/// Unified brightness control with measured sub-minimum anchors shown on the track.
struct BrightnessSlider: View {
    let value: Binding<Double>

    var body: some View {
        VStack(spacing: 1) {
            Slider(value: value, in: 0...1)

            BrightnessSliderTicks()
                .frame(height: 10)
                .padding(.horizontal, 8)
        }
    }
}

/// Tick strip keeps hidden-range anchors visible after removing numbered levels.
private struct BrightnessSliderTicks: View {
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                ForEach(UserBrightnessRange.tickPositions, id: \.self) { position in
                    if position != UserBrightnessRange.firstSubMinimumTickPosition {
                        tick(
                            at: position,
                            height: 4,
                            color: .secondary.opacity(0.45),
                            in: proxy
                        )
                    }
                }

                tick(
                    at: UserBrightnessRange.firstSubMinimumTickPosition,
                    height: 9,
                    color: .orange,
                    in: proxy
                )
            }
        }
        .accessibilityHidden(true)
    }

    private func tick(
        at position: Double,
        height: CGFloat,
        color: Color,
        in proxy: GeometryProxy
    ) -> some View {
        Rectangle()
            .fill(color)
            .frame(width: 1.5, height: height)
            .position(
                x: proxy.size.width * UserBrightnessRange.clamped(position),
                y: proxy.size.height / 2
            )
    }
}
