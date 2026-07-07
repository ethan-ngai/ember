# Contributing

Thanks for improving Ember. This project talks directly to macOS keyboard backlight behavior, so small changes can have hardware-specific effects.

## Setup

1. Open `ember.xcodeproj` in Xcode.
2. Select the `ember` scheme.
3. Build and run on macOS 13 or newer.

## Development Guidelines

- Keep changes focused and easy to verify.
- Follow the existing Swift and SwiftUI style.
- Document required methods and classes with concise DocC that explains why the behavior exists.
- Preserve comments that capture measured hardware timing, private API behavior, or brightness-control rationale.
- Avoid replacing CoreBrightness or timing logic without matching the existing diagnostic and test coverage.
- If developing with agents, remember that you are responsible for verifying the correctness of your code.

## Verification

Run the unit tests before opening a pull request:

```sh
xcodebuild test -project ember.xcodeproj -scheme ember -destination 'platform=macOS' -only-testing:emberTests
```

If you change UI behavior, also run the app manually and check the menu bar controls, Settings, and diagnostics output.

## Pull Requests

Include:

- What changed.
- Why the change is needed.
- How you verified it.
- Any hardware or macOS version notes relevant to the behavior.
