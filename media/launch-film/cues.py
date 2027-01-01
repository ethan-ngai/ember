"""Every moment that both the picture (film.py) and the sound (score.py) need. 100 BPM: a beat is 0.6 s."""
DURATION = 41.4
GLIDE, DESK, KEYS, SETTINGS, IDLE, END = 0.0, 4.8, 16.8, 21.6, 34.2, 36.6
STEPS_DOWN = [1.2, 1.8, 2.4, 3.0]  # The light goes down one step at a time, to the macOS minimum.
STUCK = [3.6, 4.2]  # Two more tries: it does not go lower.
OPEN, BURN = 6.0, 7.2  # Clicks on the menu bar icon, then on the flame.
GRAB, DROP = 10.2, 12.75  # Drags the slider.
SPLIT, OVER, BACK = 13.2, 14.55, 15.45  # The macOS minimum next to Ember: the line comes in, goes right, goes left.
PRESSES = [18.0 + .3 * i for i in range(9)]
FOLLOW, DRAG, DRAG_END, DUSK, NIGHT = 22.8, 23.85, 24.75, 25.5, 27.3  # Follows the room, bends the curve, then the lamp goes out.
TO_AUTOMATION, TIMES, SHIFT, SCROLL = 28.2, 29.1, 29.7, 30.3
MENU, PICK = 31.5, 32.4  # Opens the menu of an exception, then chooses from it.
DARK = 35.4
NAME, SLOGAN, LINK = 37.2, 37.8, 38.4
