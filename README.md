<p align="center"><img src=".github/readme/icon.png" width="80" alt="Ember app icon" /></p>

<h1 align="center">Ember</h1>

<p align="center">Dim your MacBook keyboard below the macOS minimum.</p>

<p align="center"><a href="https://github.com/ethan-ngai/ember/releases/latest/download/Ember.dmg"><strong>Download</strong></a> · <a href="https://github.com/ethan-ngai/ember/releases">Releases</a> · <a href="CONTRIBUTING.md">Contributing</a> · <a href="https://github.com/ethan-ngai/ember/issues/new?template=bug_report.yml">Report a bug</a></p>

<p align="center"><img src=".github/readme/hero.webp" width="100%" alt="Ember’s menu bar panel set to low brightness above a dimly lit MacBook keyboard" /></p>

In a dark room, even the lowest keyboard brightness can feel too bright. Ember is a free, open-source menu bar app that lets you leave just enough light to see the keys.

## What you get

- **One slider.** Go from off to full brightness, including the levels below the macOS minimum.
- **Keyboard shortcuts.** Hold Command and press a display brightness key to adjust the keyboard. You can also record your own shortcuts.
- **Automatic dimming.** Pick a brightness for set times, Dark Mode, Night Shift, Sleep or any other Focus.
- **Room light or screen.** Let the keys follow the light in the room or the built-in screen. You draw the curve between light and brightness. This uses the Mac’s light sensor, not the camera.
- **Idle timer.** Choose how long the keys stay lit after you stop typing or moving the pointer, and whether the pointer alone lights them again.
- **Exceptions.** Pause dimming or turn the keys off while an external keyboard or display is connected or while Low Power Mode is on.
- **Control Center.** Ember steps aside when you adjust keyboard brightness there. When you quit Ember, it restores your previous brightness.
- **Update checks.** Turn off automatic checks in Settings > General.

## Install

You’ll need an Apple silicon MacBook with a backlit keyboard and macOS 14 or later.

To install with Homebrew, run the following command.

```sh
brew install --cask ethan-ngai/tap/ember
```

Or download [Ember.dmg](https://github.com/ethan-ngai/ember/releases/latest/download/Ember.dmg), open it and drag Ember into Applications.

Open Ember and click its menu bar icon to set the brightness. Only shortcuts that use the display brightness keys need Accessibility access, which macOS 27.3 and later call System & App Protection Override. Ember uses it to catch those keys before they change the display.

## How it works

macOS has a minimum brightness for the keyboard, but the backlight itself can go lower. Ember asks macOS to rest at that minimum, then sets the lower level on the backlight directly, where it stays without flicker. At its dimmest, the backlight uses one step of the dimmer, about 2% of the light at the macOS minimum. [DirectHolder.swift](apps/macos/ember/Backlight/DirectHolder.swift) has the details. If a Mac does not allow that, Ember [holds the level with fades](apps/macos/ember/Backlight/DutyHolder.swift) instead.

Ember relies on Apple’s private CoreBrightness framework. A macOS update could break dimming.

## Build from source

The Mac app lives in [apps/macos](apps/macos) and the landing page in [apps/marketing](apps/marketing).

Open [ember.xcodeproj](apps/macos/ember.xcodeproj) in Xcode, select the `ember` scheme, choose your signing team and run the app. See the [contributing guide](CONTRIBUTING.md) for setup and tests.

## Contributing

[Report a bug](https://github.com/ethan-ngai/ember/issues/new?template=bug_report.yml) with diagnostics from Settings > General > Diagnostics. For code changes, see [CONTRIBUTING.md](CONTRIBUTING.md). Report vulnerabilities privately as described in [SECURITY.md](SECURITY.md).

## License

[GNU Affero General Public License v3.0 (AGPL-3.0)](LICENSE). See also the [third-party notices](THIRD_PARTY_NOTICES.md).
