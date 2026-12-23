# Contributing

Thanks for improving Ember. This project talks directly to macOS keyboard backlight behavior, so small changes can have hardware-specific effects.

The Mac app is in `apps/macos` and the landing page in `apps/marketing`. Paths and commands below are relative to `apps/macos`, except for the landing page.

## Setup

1. Open `ember.xcodeproj` in Xcode.
2. Select the `ember` scheme.
3. Under Signing & Capabilities, choose your own team.
4. Build and run on macOS 14 or newer.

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

## Landing page

The page needs [Bun](https://bun.sh). From `apps/marketing`:

```sh
bun install
bun run dev
```

Run `bun run build` before opening a pull request; it also checks types. All text is in `src/copy.ts`. `src/lib/level.ts` mirrors `KeyboardLevel.swift` and `DutyScale`, so change them together.

Set `SITE_URL` to the site's address, such as `https://example.com`, when building for production. Without it, the canonical address, the link preview image and the sitemap entries are left out.

After changing the hero or app icon, run `bun run preview-image` with Chrome installed. It captures the hero for the link preview (`src/assets/preview.jpg`) and README (`.github/readme/hero.webp`) and exports the app icon to `.github/readme/icon.png`.

The pictures of the keyboard come from the layout in `render/keyboard.ts`. After changing it, run `render/render.sh`, which needs a Mac with [Blender](https://www.blender.org) and Chrome.

The app icon on the page is exported from `ember.icon`. After changing it in Icon Composer, run this from `apps/marketing`. Generation 27 is the macOS 27 style:

```sh
"$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool" ../macos/ember/ember.icon \
  --export-image --output-file src/assets/icon.png --platform macOS --rendition Dark --width 1024 --height 1024 --scale 1 --design-generation 27
```

## Releasing

For maintainers. It takes a paid Apple Developer Program membership, a "Developer ID Application" certificate (Xcode > Settings > Accounts > Manage Certificates) and, once, `xcrun notarytool store-credentials ember`.

1. Raise `MARKETING_VERSION` of the `ember` target, commit and push. The build number follows the number of commits.
2. Run `scripts/release.sh` and try the app in `build/release/Ember.dmg`.
3. Run `scripts/release.sh --publish`. It builds again, creates the GitHub release with the update feed and updates the cask in `ethan-ngai/homebrew-tap` from `scripts/ember.rb`.

Installed copies update themselves with [Sparkle](https://sparkle-project.org), from the `appcast.xml` of the latest GitHub release. They only accept updates signed with the private key "ember" in the maintainer's login keychain. Keep a backup of it, outside the repository: `build/packages/artifacts/sparkle/Sparkle/bin/generate_keys --account ember -x <file>`. Builds from Xcode do not update.

`scripts/release.sh --dry-run` tests the build without a certificate. Keep the archives in Xcode's Organizer: only their symbols make crash reports readable.

## Pull Requests

Include:

- What changed.
- Why the change is needed.
- How you verified it.
- Any hardware or macOS version notes relevant to the behavior.
