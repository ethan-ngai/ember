# Contributing

Thanks for improving Ember. This project talks directly to macOS keyboard backlight behavior, so small changes can have hardware-specific effects.

## Setup

1. Open `ember.xcodeproj` in Xcode.
2. Select the `ember` scheme.
3. Build and run on macOS 14 or newer.

## Layout

- `ember/Backlight`: hardware access. `DutyHolder` is the pure state machine that holds a level, `DimmingEngine` runs it in real time, and `KeyboardBacklight` wraps the private API.
- `ember/App`: `AppModel` decides which level applies and whether Ember or macOS holds it.
- `ember/Settings`, `ember/System`, `ember/UI`: stored values, macOS integration and views.

## Development Guidelines

- Keep changes focused and easy to verify.
- Comment on measured hardware behavior and private API quirks; let the code explain the rest.
- `emberTests/SimulatedBacklight.swift` models how macOS drives the backlight. If you find the hardware behaving differently, update the simulation first.
- If developing with agents, remember that you are responsible for verifying the correctness of your code.

## Verification

Run the unit tests before opening a pull request:

```sh
xcodebuild test -project ember.xcodeproj -scheme ember -destination 'platform=macOS' -only-testing:emberTests
```

If you change anything in `ember/Backlight`, also check it on a real keyboard. Quit Ember, then hold a few duties for 30 seconds each:

```sh
swiftc -O ember/Backlight/KeyboardBacklight.swift ember/Backlight/DutyHolder.swift Tools/backlightprobe/main.swift -o /tmp/backlightprobe
/tmp/backlightprobe 30 1 5 20 50
```

Every line should report `0 changes after`. Run it with only a duration while Ember is open to watch the app instead.

If you change UI behavior, run the app and check the menu bar panel and Settings.

## Pull Requests

Include:

- What changed.
- Why the change is needed.
- How you verified it.
- Any hardware or macOS version notes relevant to the behavior.
