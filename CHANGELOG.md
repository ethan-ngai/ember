# Changelog

What is new for users in each version. `apps/macos/scripts/release.sh` shows a version's section in the update window and on its GitHub release.

## 1.1.1

- The keys follow changes in room light much sooner.
- Ember no longer uses the processor to update its menu bar panel and Settings while they are closed.

## 1.1

- Draw a curve to let the keys follow the light in the room or the brightness of the built-in screen. Ember uses the ambient light sensor, not the camera, and needs no camera permission.
- Combine set times, Dark Mode, Night Shift and any Focus, including Sleep. In System Settings, add Ember under Focus Filters for that Focus.
- Ember now sets the backlight directly to hold dimmed levels. On Macs that do not allow this, it still uses fades.
- A redesigned menu bar panel and Settings, with a tick for every step of the brightness slider.

## 1.0.3

- Maintenance inside the app. Everything works as before.

## 1.0.2

- On macOS 27.3 and later, clear steps for allowing Ember to use the brightness keys. Dragging Ember into the list no longer works there.
- Check for updates from the General settings, which also show your version of Ember.

## 1.0.1

- A clearer window for installing Ember from the disk image. The app itself is unchanged.

## 1.0

The first release of Ember.

- Dim the keyboard backlight below the macOS minimum, without flicker, from the menu bar.
- Hold ⌘ and press the brightness keys to adjust the keyboard, or record your own shortcuts.
- Dim automatically at set times or in Dark Mode.
- Turn the keys off when you are idle, until you type or move the pointer, or only until you type.
- Pause or turn the keys off for an external keyboard, an external display or Low Power Mode.
