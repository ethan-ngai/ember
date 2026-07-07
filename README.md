# Ember

## Overview

Ember is a macOS menu bar app for making the built-in keyboard backlight dimmer than Apple's normal minimum brightness.

It is built for dark rooms: working late without a glowing keyboard, watching a movie with the lights off, or keeping just enough key illumination to stay oriented without lighting up the room.

Ember achieves sub-minimum brightness with CoreBrightness and keyboard backlight timing behavior. At the lowest levels, it uses brief pulses against the hardware's minimum brightness/off animation. On hardware where the PWM duty probe is available, Ember can also use a servo loop to hold steady hidden duty levels below the native minimum; below that steady floor, it falls back to pulsing individual low-duty frames.

## Installation/Usage

Ember currently builds from source:

1. Open `ember.xcodeproj` in Xcode.
2. Select the `ember` scheme.
3. Build and run the app on macOS 13 or newer.
4. Use the menu bar control to choose a preset or drag the keyboard brightness slider into the sub-minimum range.

The Settings window includes launch-at-login, keyboard brightness shortcut, automation, and diagnostics controls.

Because Ember uses private CoreBrightness behavior, macOS updates or unsupported hardware may change how well the sub-minimum engine works. Use Diagnostics from Settings when reporting hardware-specific behavior.

## Highlights

- Sub-minimum keyboard brightness below Apple's native lowest level.
- Presets for Off, Minimum, Night, Dim, and Standard.
- Unified slider for regular and hidden brightness ranges.
- Keyboard brightness shortcut customization.
- Automation for Battery Saver, external keyboards, external displays, sleep mode, and time windows.

## Contributing

Contributions are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md) for setup, style, and verification guidance.

## License

Ember is licensed under the GNU Affero General Public License v3.0. See [LICENSE](LICENSE) for the full license text.
