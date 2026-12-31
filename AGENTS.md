# Overview

Ember is a MacOS app that achieves sub-minimum keyboard brightness by writing the PWM duty of the backlight directly, with CoreBrightness parked at its minimum. Where that is refused, it falls back to repeatedly reversing the brightness-off animation.

# Layout

- `apps/macos`: the Mac app and its Xcode project. Run `xcodebuild` from here.
- `apps/marketing`: the Astro landing page. Uses Bun.
