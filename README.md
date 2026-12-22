# Ember

## Overview

Ember is a macOS menu bar app for making the built-in keyboard backlight dimmer than Apple's normal minimum brightness.

It is built for dark rooms: working late without a glowing keyboard, watching a movie with the lights off, or keeping just enough key illumination to stay oriented without lighting up the room.

## How it works

macOS will only hold the keyboard backlight at "off" or at its minimum and above. When it fades between the two, though, it passes through every level in between. Ember starts such a fade, stops at the level you picked, and then keeps reversing the slowest possible fade before it moves the light by even one step. The LEDs see a constant signal, so there is nothing to flicker.

The lowest level is a single step of the backlight's 960-step dimmer, about 2% of the light at Apple's minimum. Ember never pulses the light to go lower, because that is visible as flicker.

The details are documented in [DutyHolder.swift](ember/Backlight/DutyHolder.swift).

## Installation

Ember needs macOS 14 or later and an Apple silicon MacBook with a backlit keyboard. It currently builds from source:

1. Open `ember.xcodeproj` in Xcode.
2. Select the `ember` scheme.
3. Build and run, then click the Ember icon in the menu bar.

## Features

- One slider from off to full brightness. Click the flame to turn dimming on or off. Both are in the menu bar panel and in Settings.
- ⇧ + the brightness keys changes the keyboard instead of the display (needs Accessibility access). The modifier is up to you, and you can record your own shortcuts alongside.
- Dims at set times or in Dark Mode, with its own brightness.
- Turns the keys off when you are idle, if you want it to. While Ember holds a level, the macOS setting for this does not apply.
- Pauses or turns the keys off while an external keyboard or display is connected, or in Low Power Mode, if you want it to.
- Steps aside when you change the brightness in Control Center, and restores your previous brightness when you quit.

Ember relies on the private CoreBrightness framework, so a macOS update can break it. If something looks wrong, include the text from Settings > General > Diagnostics in your report.

## Contributing

Contributions are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md) for setup, style, and verification guidance.

## License

Ember is licensed under the GNU Affero General Public License v3.0. See [LICENSE](LICENSE) for the full license text.
