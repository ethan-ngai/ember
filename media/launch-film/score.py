"""Music and sound for the film, made from scratch: uv run score.py footage/score.wav
100 BPM in D minor, warm and small. Every accent comes from cues.py, like the picture."""
# /// script
# dependencies = ["numpy", "scipy"]
# ///
import sys
import numpy as np
from scipy.io import wavfile
from scipy.signal import butter, fftconvolve, sosfilt
from cues import *

SR = 48000; N = int(SR * DURATION); BEAT = .6
dice = np.random.default_rng(7)
dry, wet, music = (np.zeros((N, 2)) for _ in range(3))
duck = np.ones(N)
hz = lambda note: 440 * 2 ** ((note - 69) / 12)
T = lambda d: np.arange(int(d * SR)) / SR
noise = lambda n: dice.standard_normal(n)
def cut(x, f, kind="low", order=2): return sosfilt(butter(order, np.array(f) / (SR / 2), kind, output="sos"), x, axis=0)
def add(x, t, gain=1.0, pan=0.0, room=.2, bus=None):
    i = int(round(t * SR))
    if i >= N: return
    if x.ndim == 1: x = np.stack([x * np.cos((pan + 1) * np.pi / 4), x * np.sin((pan + 1) * np.pi / 4)], 1) * 1.4
    x = x[:N - i] * gain
    (dry if bus is None else bus)[i:i + len(x)] += x; wet[i:i + len(x)] += x * room

def keys(note, d=1.6, bright=1.0):
    """An electric piano: a sine whose overtones die first."""
    t = T(d * 2.2); f = hz(note)
    tone = np.sin(2 * np.pi * f * t + 1.1 * bright * np.exp(-t * 5) * np.sin(2 * np.pi * f * t) + .35 * bright * np.exp(-t * 16) * np.sin(2 * np.pi * f * 7 * t))
    return tone * np.minimum(1, t / .004) * np.exp(-t / d * 1.6) * (1 + .1 * np.sin(2 * np.pi * 4.6 * t)) * .4
def pad(notes, d, bright=700, rise=.8, fall=1.2):
    t = T(d + fall); x = np.zeros((len(t), 2))
    for note in notes:
        for c in (0, 1):
            for detune in (-.09, .02, .11): x[:, c] += 2 * ((t * hz(note + detune) + dice.random()) % 1) - 1
    return cut(x, bright, order=3) * (np.minimum(1, t / rise) * np.clip((d + fall - t) / fall, 0, 1))[:, None] / len(notes) * .5
def bass(note, d):
    t = T(d + .08); x = np.sin(2 * np.pi * hz(note) * t) + .18 * np.sin(4 * np.pi * hz(note) * t)
    return np.tanh(x * 1.2) * np.minimum(1, t / .012) * np.clip((d + .08 - t) / .08, 0, 1) * .5
def kick(): t = T(.36); return np.sin(2 * np.pi * (46 * t + 5.5 * (1 - np.exp(-t * 30)))) * np.exp(-t * 10) + cut(noise(len(t)), 2500) * np.exp(-t * 300) * .15
def rim(): t = T(.14); return (np.sin(2 * np.pi * 1650 * t) * np.exp(-t * 95) * .35 + cut(noise(len(t)), [1200, 5200], "band") * np.exp(-t * 60) * .55)
def shaker(): t = T(.1); return cut(noise(len(t)), 6500, "high") * np.minimum(1, t / .012) * np.exp(-t * 48) * .3
def mouse(up=False): t = T(.03); return (cut(noise(len(t)), [2200, 7500], "band") * np.exp(-t * 420) * .8 + np.sin(2 * np.pi * (2300 if up else 1500) * t) * np.exp(-t * 330) * .25) * (.45 if up else .9)
def click(t, gain=.55): add(mouse(), t, gain, .15, .1); add(mouse(True), t + .085, gain, .15, .1)
def thock(): t = T(.16); return cut(noise(len(t)), [500, 3600], "band") * np.exp(-t * 75) * .8 + np.sin(2 * np.pi * 145 * t) * np.exp(-t * 42) * .6
def whoosh(d=.62):
    t = T(d); u = t / d; x = dice.standard_normal((len(t), 2)); low, high = cut(x, [180, 900], "band"), cut(x, [700, 4200], "band")
    shape = np.where(u < .55, (u / .55) ** 3, np.exp(-(u - .55) * 8))[:, None]
    return (low + high * shape * .7) * shape * .6
def boom(): t = T(2.6); return np.tanh(1.4 * np.sin(2 * np.pi * (36 * t + 5 * (1 - np.exp(-t * 9))))) * np.exp(-t * 2) * .8
def crackle(d, rate):
    x = np.zeros(int(d * SR))
    for at in dice.random(int(d * rate)) * (d - .03):
        n = int(dice.uniform(.001, .006) * SR); i = int(at * SR); x[i:i + n] += noise(n) * np.exp(-np.arange(n) / n * 5) * dice.exponential(.35)
    return cut(x, [900, 7500], "band")

Dm, Bb, F, C = (38, [57, 60, 64, 65]), (34, [57, 60, 62, 65]), (41, [55, 57, 60, 64]), (36, [55, 57, 62, 64])

# The glide: room tone, and a low hit for each step down.
t = T(DESK + 1.4)
hum = cut(dice.standard_normal((len(t), 2)), 240) * .3 + (np.sin(2 * np.pi * 36.7 * t) * .13)[:, None]
add(hum * (np.minimum(1, t / 1.2) * np.clip((DESK + 1.4 - t) / 1.4, 0, 1))[:, None], 0, .34)
add(pad([38, 50, 57, 64], 4.2, 420, 1.6, 1.0), .2, .4, room=.6)
for at, note in zip(STEPS_DOWN, (69, 65, 62, 57)):
    add(thock(), at, .5, room=.35); add(keys(note, .9, .6), at, .5, -.2, .9); add(keys(note - 12, .9, .3), at, .35, .2, .6)
for at in STUCK: add(thock(), at, .4, room=.3); add(keys(45, .5, .2), at, .4, room=.4)  # As low as it gets.
# The desk, until the flame.
add(pad([34, 50, 57, 60], 2.0, 520, .3, .5), DESK, .38, room=.6); add(keys(50, 1.4, .4), DESK, .5, room=.8)
add(whoosh(.75), 5.4, .28); click(OPEN, .7); add(keys(69, .5, .6), OPEN + .03, .2, .3, .8)
add(whoosh(.9), BURN - .42, .42); click(BURN, .8); add(boom(), BURN, .75, room=.3)
add(crackle(2.6, 60) * np.exp(-T(2.6)[:int(2.6 * SR)] * 1.1), BURN, .8, room=.25)
for i, note in enumerate((62, 65, 69, 72, 76)): add(keys(note, 1.8, .8), BURN + .06 * i, .34, -.4 + .2 * i, .9)

# The groove, from the flame to the idle shot.
bars = [(BURN + 2.4 * i, chord) for i, chord in enumerate([Dm, Bb, F, C, Dm, Bb, F, C, Dm, Bb, F])]
for b, (start, (root, chord)) in enumerate(bars):
    if start > IDLE - .3: break
    last = min(start + 2.4, IDLE); add(pad(chord, last - start - .1, 900, .15, .3), start, .32, bus=music, room=.3)
    for q, notes in ((0, chord), (1.5, chord[1:]), (2.75, chord[:3])):
        if start + q * BEAT < IDLE - .1 and (b or q): [add(keys(n, .8, .7), start + q * BEAT + .008 * i, .2 if q else .25, -.3 + .2 * i, .4, music) for i, n in enumerate(notes)]
    for q in range(4):
        at = start + q * BEAT
        if at >= IDLE - .05: break
        if q in (0, 2):
            add(kick(), at, .8, room=.03); i = int(at * SR); e = 1 - .42 * np.exp(-T(.4) * 9); duck[i:i + len(e)] = np.minimum(duck[i:i + len(e)], e[:N - i])
        else: add(rim(), at, .42, .1, .4)
        for e in (0, .5):
            if at + e * BEAT < IDLE - .05: add(shaker(), at + e * BEAT + (.03 if e else 0), .3 if e else .16, -.35, .12)
        if q in (0, 2): add(bass(root + (0 if q == 0 else 7 if b % 2 else 12), .52 if q else .8), at, .75, bus=music, room=.02)

# The slider: a tick for every few levels, higher where it is brighter.
def drag(t0, t1, high, low, count):
    for i in range(count):
        u = i / (count - 1); note = np.interp(u, [0, 1], [high, low]); at = t0 + (t1 - t0) * (.5 - np.sin(np.arcsin(1 - 2 * u) / 3))
        x = T(.05); add(np.sin(2 * np.pi * hz(note) * x) * np.exp(-x * 120), at, .16, .3, .35); add(mouse(True), at, .16, .3, .1)
add(whoosh(.8), 9.3, .26); add(mouse(), GRAB - .1, .7, .2)
drag(GRAB, 11.1, 86, 74, 9); drag(11.35, 11.95, 74, 91, 9); drag(12.0, DROP - .1, 91, 74, 9); add(mouse(True), DROP, .7, .2)
# The line between macOS and Ember: a swell each time it moves.
add(whoosh(.8), 12.8, .3); add(boom(), SPLIT + .45, .4, room=.4); add(crackle(3.0, 40) * np.linspace(1, .3, int(3.0 * SR)), SPLIT, .5, room=.3)
for at, note in ((SPLIT + .45, 69), (OVER + .4, 76), (BACK + .4, 64)): add(whoosh(.6), at - .3, .22); add(keys(note, 1.2, .7), at, .34, .2, .9); add(keys(note - 12, 1.2, .4), at, .25, -.2, .8)
for cut_ in (KEYS, SETTINGS): add(whoosh(.7), cut_ - .39, .7, room=.3)
for at, note in zip(PRESSES, (81, 77, 76, 74, 72, 69, 67, 65, 62)): add(thock(), at - .02, .8, -.35, .15); add(keys(note, .6, .9), at, .32, -.2, .7)
for at, note in ((FOLLOW, 77), (TO_AUTOMATION, 76), (TIMES, 79), (SHIFT, 81)): click(at, .75); add(keys(note, .5, .8), at + .02, .24, .25, .7)
for at in (22.05, 23.2, 24.8, 27.45, 28.4, 30.2): add(whoosh(.7), at - .05, .24)
add(mouse(), DRAG - .05, .6, .2); drag(DRAG, DRAG_END, 79, 88, 10); add(mouse(True), DRAG_END, .6, .2)
# The lamp goes out, and the keys follow.
add(whoosh(1.6), DUSK - .1, .3, room=.4)
for i, note in enumerate((81, 76, 72, 69, 65, 62)): add(keys(note, 1.1, .7 - .08 * i), DUSK + .28 * i + .1, .32, .4 - .16 * i, .9)
add(boom(), NIGHT - .2, .3, room=.4)
add(shaker(), SCROLL + .2, .5, .2, .2)
# Idle: the music is gone but for one chord, and that goes out with the light.
out = pad([34, 53, 57, 62], DARK - IDLE + .1, 800, .02, .8); add(out, IDLE, .5, room=.7); add(boom(), IDLE, .2)
add(keys(69, 1.2, .5), IDLE, .35, room=.9); add(thock(), DARK, .35, room=.6); add(keys(45, 1.2, .2), DARK, .55, room=.8)
# The end: embers.
add(crackle(DURATION - END, 16), END, .5, room=.3); add(boom(), END + .15, .55, room=.4)
add(pad([38, 50, 57, 64, 65], 3.4, 950, .5, 1.3), END + .1, .5, room=.6)
for at, notes in ((END + .15, (50, 57, 62)), (NAME, (65, 69)), (SLOGAN, (72, 76)), (LINK, (81,))): [add(keys(n, 2.0, .7), at + .03 * i, .34, -.3 + .3 * i, .9) for i, n in enumerate(notes)]

music *= duck[:, None]
t = T(2.4); hall = cut(cut(dice.standard_normal((len(t), 2)) * np.exp(-t * 3.2)[:, None], 5200), 200, "high"); hall[:int(.014 * SR)] = 0; hall /= np.sqrt((hall ** 2).sum(0))
mix = dry + music + .5 * np.stack([fftconvolve(wet[:, c], hall[:, c])[:N] for c in (0, 1)], 1)
mix = cut(mix, 28, "high")
print('peak and level before the limiter:', np.abs(mix).max().round(2), np.sqrt((mix ** 2).mean()).round(2))
mix = np.tanh(mix * .7)
mix[-int(.7 * SR):] *= np.linspace(1, 0, int(.7 * SR))[:, None] ** 1.4
wavfile.write(sys.argv[1], SR, (mix * .89 / np.abs(mix).max() * 32767).astype(np.int16))
