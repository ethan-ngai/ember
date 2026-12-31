# Contributing

Thanks for improving Ember. This project talks directly to macOS keyboard backlight behavior, so small changes can have hardware-specific effects.

The Mac app is in `apps/macos` and the landing page in `apps/marketing`. Paths and commands below are relative to `apps/macos`, except for the landing page.

## Setup

1. Open `ember.xcodeproj` in Xcode.
2. Select the `ember` scheme.
3. Under Signing & Capabilities, choose your own team.
4. Build and run on macOS 14 or newer.

## Layout

- `ember/Backlight`: hardware access. a `LevelHolder` is a pure state machine that holds a level: `DirectHolder` writes the duty itself, and `DutyHolder` does it with fades where that is not allowed. `DimmingEngine` picks one and runs it in real time, and `KeyboardBacklight` wraps the private API.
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
swiftc -O ember/Backlight/{KeyboardBacklight,LevelHolder,DirectHolder,DutyHolder}.swift Tools/backlightprobe/main.swift -o /tmp/backlightprobe
/tmp/backlightprobe 30 1 5 20 50
```

Every line should report `0 changes after`. Repeat it with `--fades` to check `DutyHolder`. Run it with only a duration while Ember is open to watch the app instead.

If you change UI behavior, run the app and check the menu bar panel and Settings.

## Landing page

The page needs [Bun](https://bun.sh). From `apps/marketing`:

```sh
bun install
bun run dev
```

Run `bun run build` before opening a pull request; it also checks types. All text is in `src/copy.ts`. `src/lib/level.ts` mirrors `KeyboardLevel.swift` and `DutyScale`, so change them together.

Cloudflare Workers publishes the page at `https://ember.ethanngai.com` when a push to `main` changes something in `apps/marketing`. The setup is in `wrangler.jsonc`, and the watched path in the Cloudflare dashboard. The address itself is in `astro.config.mjs`. Set `SITE_URL` when building it for another address.

After changing the hero or app icon, run `bun run preview-image` with Chrome installed. It captures the hero for the link preview (`src/assets/preview.jpg`) and README (`.github/readme/hero.webp`) and exports the app icon to `.github/readme/icon.png`.

The pictures of the keyboard come from the layout in `render/keyboard.ts`. After changing it, run `render/render.sh`, which needs a Mac with [Blender](https://www.blender.org) and Chrome.

The app icon on the page is exported from `ember.icon`. After changing it in Icon Composer, run this from `apps/marketing`. Generation 27 is the macOS 27 style:

```sh
"$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool" ../macos/ember/ember.icon \
  --export-image --output-file src/assets/icon.png --platform macOS --rendition Dark --width 1024 --height 1024 --scale 1 --design-generation 27
```

## Releasing

For maintainers. GitHub builds the releases, in [release.yml](.github/workflows/release.yml).

1. Raise `MARKETING_VERSION` of the `ember` target, add a section for it to `CHANGELOG.md`, commit and push. Its text is what users see before they update, so write it for them. The build number follows the number of commits.
2. Tag that commit: `git tag v1.1 && git push origin v1.1`.
3. Approve the `release` environment on the run in GitHub Actions. It tests, builds, signs and notarizes Ember and attaches it to a draft release.
4. Download `Ember.dmg` from the draft and try it on a real keyboard.
5. Approve the `publish` environment. This makes the release public, offers it to installed copies and updates the cask in `ethan-ngai/homebrew-tap` from `scripts/ember.rb`.

To drop a draft instead, reject step 5, then delete the draft and the tag.

Installed copies update themselves with [Sparkle](https://sparkle-project.org), from the `appcast.xml` of the latest GitHub release. They only accept updates signed with the private key "ember" in the maintainer's login keychain. Keep a backup of it, outside the repository: `build/packages/artifacts/sparkle/Sparkle/bin/generate_keys --account ember -x <file>`. Builds from Xcode do not update.

`scripts/dmg` has the window of the disk image: `background.swift` draws its background and `settings.py` places the icons.

`scripts/release.sh --dry-run` tests everything that takes no secrets, as CI does when something in `apps/macos` changes. If GitHub Actions is down, `scripts/release.sh --draft` and `scripts/publish.sh 1.1` do the same from a Mac that has the certificate, the update key and notarization credentials (`xcrun notarytool store-credentials ember`).

The secrets, for replacing one:

| Environment | Secret | Content |
| --- | --- | --- |
| `release` | `CERTIFICATE_P12`, `CERTIFICATE_PASSWORD` | The "Developer ID Application" certificate with its key, exported from Keychain Access, in base64 |
| `release` | `APPLE_ID`, `APPLE_TEAM_ID`, `APPLE_APP_PASSWORD` | For notarization, with an app-specific password from account.apple.com |
| `release` | `SPARKLE_KEY` | The exported update key |
| `publish` | `TAP_DEPLOY_KEY` | The private half of a deploy key with write access to `ethan-ngai/homebrew-tap` |

## Pull Requests

Include:

- What changed.
- Why the change is needed.
- How you verified it.
- Any hardware or macOS version notes relevant to the behavior.
