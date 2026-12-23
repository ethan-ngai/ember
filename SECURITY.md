# Security policy

Only the latest Ember release receives security fixes.

## Report privately

[Report a vulnerability on GitHub](https://github.com/ethan-ngai/ember/security/advisories/new). Never post vulnerability details in a public issue or pull request.

Include the following details where relevant.

- Ember version, macOS version, Mac model and installation method.
- Steps to reproduce the problem, including any permissions or settings it requires.
- What you expected, what happened and who could be affected.

Remove personal information, credentials and signing keys from examples and attachments.

## Areas to check

- The [Accessibility event tap](apps/macos/ember/System/BrightnessKeyTap.swift) that intercepts brightness keys.
- [Sparkle updates](apps/macos/ember/System/Updater.swift) signed with EdDSA and verified with the public key in [Info.plist](apps/macos/ember/Info.plist).
- The [release script](apps/macos/scripts/release.sh) and [Homebrew cask](apps/macos/scripts/ember.rb).
- Calls to the private CoreBrightness framework in [KeyboardBacklight.swift](apps/macos/ember/Backlight/KeyboardBacklight.swift).
