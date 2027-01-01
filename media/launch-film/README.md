# Launch film

41 s, 60 fps, in 4K and 1080p. `footage/` and `out/` are not in git.

| Time | Shot | Title |
|---|---|---|
| 0:00 | Low glide over lit keys; the light steps down until the macOS scale ends | This is as dim as macOS goes. |
| 0:05 | Push to the menu bar, click the icon, then the flame: a burning edge dims the keyboard | Ember goes lower. |
| 0:09 | Drag the slider down to Faint, up and down again | 54× dimmer than the macOS minimum |
| 0:13 | A line goes over the keyboard, one side at the macOS minimum, the other at Faint | macOS minimum / Ember |
| 0:17 | F1 goes down nine times, past the macOS minimum | Hold Command and press a brightness key. |
| 0:22 | Settings: follow the room, drag the curve; then it lies on a desk while sunlight turns to lamplight and the dark, and the keys go down with it | Follow the light in the room. |
| 0:28 | Automation: switches, then the menu of an exception: with an external keyboard, turn the keys off | Dim automatically. / Make exceptions. |
| 0:34 | The keys go dark | Go dark when you’re idle. |
| 0:36 | Icon, name, address | Dim your MacBook keyboard below the macOS minimum. |

The app's animations are its own, filmed in slow motion. Only the system's switches and segments are animated in `film.py`, because they jump when they are drawn off screen. The menu is the system’s as well, on a plate that stands in for its glass.

## Change it

- **Timing:** `cues.py`, which picture and sound share.
- **Cameras and titles:** `film.py`. Look at single moments with `uv run film.py still.png --at 7.9,12`. The words are in `capture/main.swift`.
- **Everything again:** `./finish.sh`.
- **Copies for the web (about 6 min):** `./web.sh`, after `finish.sh`. Writes AV1, HEVC, H.264, AVIF and posters to `out/web/`.
- **Only the opening again:** `./opening.sh && ./finish.sh encode`.

## Sound

`score.py` is the score: every note is written there and played on recordings of real instruments. There are no loops. Only the room's echo and a faint sine under the bass are synthesized. It is in three, at 75 BPM, so each bar (2.4 s) starts on the film's grid.

The music follows the light. The piano steps down with the first key presses and repeats one note at the macOS minimum; a solo contrabass moves with the slider and the curve. The keys and clicks are the only percussion.

Recordings, all CC0, in `footage/sound`:

- **`vsco/`:** [VSCO 2 Community Edition](https://github.com/sgossner/VSCO-2-CE), with spaces in its paths as `_` and `#` as `s`. Needs `Keys/Upright Piano` (`dyn1`), `Percussion/Glock`, `Percussion/Marimba`, and the quietest (`v1`) notes of `Strings/Cello Section/susvib`, `Viola Section/susvib` and `Solo Contrabass/SusNV`.
- **`macbook-keys.mp3`:** [MacBook Pro 2018 keystrokes](https://freesound.org/s/565645/) by khenshom.
- **`macbook-trackpad.mp3`:** [MacBook Pro trackpad](https://freesound.org/s/467490/) by neilraouf.

## Make the footage

1. **UI (about 8 minutes):** `capture/build.sh`, then `footage/Film.app/Contents/MacOS/Film footage/ui`. It draws the app's own views with a fake backlight and throwaway settings, so it does not touch your keyboard. Near the end a menu shows in the corner of the screen for a moment: do not click it. It needs Ember in `/Applications`, one earlier Xcode build and the landing page’s `node_modules`. The sidebar and the title bar are drawn separately, because they do not render off screen as they look on it; the menu bar is a drawing. `build.sh` lists what it changes in the app's code and stops if that code is gone.
2. **Glide (about 50 minutes):** as in `apps/marketing/render/render.sh`, write `keys.json` and `legends.png` to `footage/model`. Then `blender -b -P blender/glide.py -- $PWD/footage/model $PWD/footage/sharp 0 290 1 1.25 80`. It keeps the frames that exist, so delete them first for a new camera move. The frames are sharp; `film.py` adds the lens blur, so the focus (`glide_path.py`) and the blur (`APERTURE`) can change without a new render.

The other keyboard pictures are the landing page's own.
