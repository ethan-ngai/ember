import SwiftUI

/// Who decides the brightness.
struct BrightnessModes: View {
    let model: AppModel
    @Binding var brightness: Brightness
    /// Where the brightness stays when it stops following.
    let manualLevel: KeyboardLevel

    var body: some View {
        Picker("Brightness follows", selection: Binding(get: { brightness.source }, set: { source in
            guard source != brightness.source else { return }
            brightness = source.map(Brightness.following) ?? .fixed(manualLevel)
        })) {
            Image(systemName: "slider.horizontal.3")
                .help("Manual")
                .accessibilityLabel("Manual")
                .tag(LightSource?.none)
            ForEach(LightSource.allCases, id: \.self) { source in
                Image(systemName: source.symbol)
                    .help(source.title)
                    .accessibilityLabel(source.title)
                    .tag(LightSource?.some(source))
                    .selectionDisabled(brightness.source != source && model.light(of: source) == nil)
            }
        }
        .pickerStyle(.segmented)
        .tint(.segment)
        .labelsHidden()
        .fixedSize()
    }
}

/// The level, who decides it, and everything there is to set about that.
struct BrightnessEditor: View {
    let model: AppModel
    @Binding var brightness: Brightness
    let manualLevel: KeyboardLevel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                // Nothing announces changes of a light that the keys do not follow yet.
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in readout(of: level) }
                Spacer()
                if let source = brightness.source, model.settings.curve(for: source) != .standard(for: source) {
                    Button("Reset") { model.resetCurve(for: source) }
                        .accessibilityLabel("Reset the curve")
                        .transition(.pop)
                }
                BrightnessModes(model: model, brightness: $brightness, manualLevel: manualLevel)
            }
            switch brightness {
            case .fixed(let level):
                VStack(spacing: 6) {
                    LevelSlider(
                        level: Binding(get: { level }, set: { brightness = .fixed($0) }), floorDuty: model.floorDuty
                    )
                    // The slider's middle.
                    Text("macOS minimum").font(.system(size: 11)).foregroundStyle(.detail)
                }
                .transition(.opacity)
            case .following(let source):
                CurveEditor(model: model, source: source).transition(.opacity)
            }
        }
        .padding(Metrics.cardPadding)
    }

    /// What the keys are set to, or what the light right now asks for.
    private var level: KeyboardLevel {
        switch brightness {
        case .fixed(let level): level
        case .following(let source):
            KeyboardLevel(sliderPosition: model.settings.curve(for: source).position(at: model.light(of: source) ?? 0.5))
        }
    }

    private func readout(of level: KeyboardLevel) -> some View {
        LevelLabel(level: level, floorDuty: model.floorDuty, font: .title3, numberFont: .callout)
    }
}

extension LightSource {
    var title: String {
        switch self {
        case .room: "Room light"
        case .screen: "Screen"
        }
    }

    /// The title inside a sentence.
    var phrase: String {
        switch self {
        case .room: "the room light"
        case .screen: "the screen"
        }
    }

    var symbol: String {
        switch self {
        case .room: "lightbulb"
        case .screen: "display"
        }
    }

    var unavailable: String {
        switch self {
        case .room: "The light sensor gives no reading."
        case .screen: "The built-in screen is off."
        }
    }
}
