"""The film's music and sound, played on recordings of real instruments: uv run score.py footage/score.wav

A slow three: a beat is 0.8 s and a bar 2.4 s, so every bar starts where the film (100 BPM) can cut. The keys and clicks
fall between those beats and are the only percussion. The recordings are in footage/sound, see README.md."""
# /// script
# dependencies = ["numpy", "scipy"]
# ///
import subprocess, sys
from functools import cache
from pathlib import Path
import numpy as np
from scipy.signal import butter, fftconvolve, resample_poly, sosfilt, sosfiltfilt
from cues import *

SR = 48000; N = int(SR * DURATION); BEAT, BAR = .8, 2.4
sounds = Path(__file__).resolve().parent / "footage/sound"
time = np.arange(N) / SR; dice = np.random.default_rng(11)

def cut(x, f, kind="low", order=2): return sosfilt(butter(order, np.array(f) / (SR / 2), kind, output="sos"), x, axis=0)
def db(x): return 10 ** (x / 20)
def line(*points):
    """A level over time: (when, how loud in dB)."""
    t, level = zip(*points); return db(np.interp(time, t, level))[:, None]
@cache
def read(path):
    if not (sounds / path).exists(): sys.exit(f"Missing footage/sound/{path}, see README.md")
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", str(sounds / path), "-f", "f32le", "-ac", "2", "-ar", str(SR), "-"], capture_output=True, check=True).stdout
    return np.frombuffer(raw, "f4").reshape(-1, 2).astype(float)

# ---- instruments: (pitch, recording), as MIDI notes ----
PITCH = {"C": 0, "C#": 1, "D": 2, "E": 4, "F": 5, "F#": 6, "G": 7, "G#": 8, "A": 9, "A#": 10, "B": 11}
def named(folder, start, names): return tuple((12 * (int(n[-1]) + 2) + PITCH[n[:-1]], f"vsco/{folder}/{start.format(n.replace('#', 's'))}.wav") for n in names.split())
PIANO = tuple((21 + 2 * i, f"vsco/Keys/Upright_Piano/Player_dyn1_rr1_{i:03}.wav") for i in range(0, 32, 2))
CELLO = named("Strings/Cello_Section/susvib", "susvib_{}_v1_1", "C1 E1 G1 B1 D2 F2 A2 C3 E3 G3 B3")
VIOLA = named("Strings/Viola_Section/susvib", "ViolaEns_susvib_{}_v1_1", "C2 D2 E2 G2 B2 D3 F3 A3 C4 E4 G4")
BASS = named("Strings/Solo_Contrabass/SusNV", "BKCtbss_SusNV_{}_v1_rr1", "G0 A#0 C1 D1 F#1 G#1 A1")
SOLO = named("Strings/Solo_Contrabass/SusNV", "BKCtbss_SusNV_{}_v1_rr1", "A1 C#2 E2 G#2 B2")  # High on the contrabass: close and grainy.
WOOD = ((72, "vsco/Percussion/Marimba/Marimba_hit_Outrigger_C4_loud_01.wav"), (79, "vsco/Percussion/Marimba/Marimba_hit_Outrigger_G4_loud_01.wav"))
GLASS = ((79, "vsco/Percussion/Glock/glock_medium_G4.wav"), (84, "vsco/Percussion/Glock/glock_medium_C5.wav"), (91, "vsco/Percussion/Glock/glock_medium_G5.wav"))

@cache
def note(instrument, pitch):
    """The nearest recording at this pitch, from its attack on, at one loudness."""
    source, path = min(instrument, key=lambda s: abs(s[0] - pitch)); x = read(path)
    if pitch != source:
        x = resample_poly(x, 1000, int(round(1000 * 2 ** ((pitch - source) / 12))), axis=0)
    loud = np.abs(x).max(1); first = int(np.argmax(loud > loud.max() * .12)); x = x[max(first - int(.012 * SR), 0):]
    first, last = (.01, .35) if instrument is PIANO else (.05, 1.2)  # High piano notes die fast: measured longer, they come out too loud.
    return x / np.sqrt((x[int(first * SR):int(last * SR)] ** 2).mean())
def place(track, x, t, level, pan=0.0):
    i = int(round(t * SR)); x = x[max(-i, 0):]; i = max(i, 0); x = x[:max(N - i, 0)]
    track[i:i + len(x)] += x * np.array([1 - max(pan, 0), 1 + min(pan, 0)]) * db(level)
def strike(track, instrument, pitch, t, level, length=5.0, soft=3200, attack=.004, pan=0.0):
    """A piano or glass note. Quieter notes are duller too, as on the instrument."""
    x = note(instrument, pitch)[:int((length + 1.2) * SR)].copy(); n = int(1.2 * SR)
    x[-n:] *= np.cos(np.linspace(0, np.pi / 2, n))[:, None] ** 2; x[:int(attack * SR)] *= np.linspace(0, 1, int(attack * SR))[:, None]
    place(track, cut(x, soft * 2 ** (level / 14), order=1), t - .012 + dice.normal(0, .009), level + dice.normal(0, .6), pan)
def bow(track, instrument, pitch, start, end, level, rise=1.1, fall=1.5, pan=0.0):
    """A held string note that swells in and dies away over the next one."""
    x = note(instrument, pitch)[int(.15 * SR):]; n = min(int((end - start + fall) * SR), len(x)); x = x[:n].copy()
    t = np.arange(n) / SR; x *= (np.clip(t / rise, 0, 1) ** 1.5 * np.clip((n / SR - t) / fall, 0, 1) ** 1.5)[:, None]
    place(track, x, start, level, pan)

piano, strings, low, glass = (np.zeros((N, 2)) for _ in range(4))

# ---- harmony: when, until, bass, strings ----
CHORDS = [
    (0.0, 7.2, 38, (57, 64)),            # D, open: no third, and it does not move while the light is stuck.
    (7.2, 9.6, 34, (53, 57, 62)),        # B flat: the flame opens it.
    (9.6, 12.0, 33, (53, 60)),           # F over A
    (12.0, 14.4, 31, (53, 58)),          # G minor
    (14.4, 16.8, 36, (52, 62)),          # C with a ninth
    (16.8, 19.2, 34, (53, 62)),
    (19.2, 21.6, 33, (53, 60)),
    (21.6, 24.0, 31, (53, 58, 62)),
    (24.0, 26.4, 33, (52, 60, 64)),      # A minor seventh
    (26.4, 28.8, 34, (50, 57, 62)),      # The lamp goes out: lower, fewer.
    (28.8, 31.2, 31, (50, 58)),
    (31.2, 33.6, 38, (53, 57)),          # D minor: the exception.
    (33.6, DARK - .2, 36, (53, 55)),     # C, suspended: it waits for the last chord.
]
OPENNESS = {0.0: -6, 7.2: -4.5, 9.6: -7, 14.4: -5.5, 16.8: -6, 21.6: -4, 24.0: -3, 26.4: -3, 28.8: -4, 31.2: -5, 33.6: -6.5}
level = -7
for start, end, bass, held in CHORDS:
    level = OPENNESS.get(start, level); early = .35 if start else 0
    for i, pitch in enumerate(held):
        section = CELLO if pitch < 57 else VIOLA
        bow(strings, section, pitch, start - early, end, -27 + level - 1.5 * i, rise=1.6 if start else 2.2, pan=(-.35, .3, -.15, .35)[i])
    bow(low, BASS, bass, start - .1, end, -28 + level / 2, rise=.5 if start else 2)
    t = np.arange(int((end - start + 1.2) * SR)) / SR  # A little sine under the bass, for the octave its strings lack.
    sine = np.sin(2 * np.pi * 440 * 2 ** ((bass - 69) / 12) * t) * np.clip(t / (.35 if start else 2), 0, 1) * np.clip((t[-1] - t) / 1.1, 0, 1)
    place(low, np.stack([sine, sine], 1), start, -32 + level / 2)
# One bowed voice. It moves with the hand: down with the slider, up with the curve, and lands where they are let go.
for start, end, pitch, loud in (
    (GRAB, 10.8, 60, -7), (10.8, 11.4, 58, -5), (11.4, 12.0, 57, -3.5), (12.0, DROP - .05, 55, -2), (DROP - .05, 14.3, 53, -1),
    (16.8, 19.2, 53, -4), (19.2, 21.4, 52, -5),
    (DRAG, 24.15, 52, -3.5), (24.15, 24.45, 53, -2), (24.45, DRAG_END, 55, -.5), (DRAG_END, 26.4, 57, -1), (26.4, 28.8, 53, -4)):
    bow(strings, SOLO, pitch, start - .08, end, -27 + loud, rise=.22 if end - start < .9 else .6, fall=.35 if end - start < .9 else 1.2, pan=.08)

# ---- piano ----
def play(bar, notes, level=0.0):
    for beat, pitch, loud in notes: strike(piano, PIANO, pitch, bar + beat * BEAT, -22 + level + loud, pan=(pitch - 62) / 70)
# The first keys take the piano down with the light, as far as E. The next two get the same E: macOS goes no lower.
for t, pitch, loud in zip(STEPS_DOWN + STUCK, (69, 67, 65, 64, 64, 64), (-8, -9, -10, -11, -9, -12)): strike(piano, PIANO, pitch, t + .03, -22 + loud, pan=.05)
play(4.8, ((1, 64, -11),))
# It opens with the flame: a chord, slightly broken, and the three notes that the rest is made from.
play(BURN, ((0, 46, -6), (.04, 53, -8), (.1, 62, -4), (.15, 74, -3), (1, 69, -4), (2, 72, -3)))
play(9.6, ((0, 45, -5), (.5, 53, -9), (0, 67, -1), (1.5, 60, -9), (2.5, 69, -5)))
play(12.0, ((0, 43, -5), (.5, 50, -9), (1, 70, -1), (2, 65, -4)))
play(14.4, ((0, 48, -5), (.5, 55, -9), (1, 67, -3), (2, 74, 0)))
play(16.8, ((0, 46, -8), (.5, 53, -9), (0, 77, -4), (1, 74, -4), (2, 72, -5)))
play(19.2, ((0, 45, -5), (.5, 53, -9), (1, 69, -2), (1.5, 60, -9), (2, 72, -2)))
play(21.6, ((0, 43, -4), (.5, 50, -8), (0, 74, 1), (1, 70, -3), (1.5, 58, -8), (2, 72, 0)))
play(24.0, ((0, 45, -4), (.5, 52, -8), (.5, 76, 1), (1.5, 60, -8), (2, 72, -2), (2.5, 67, -5)))
# The same three notes again, an octave down and further apart, as the lights go.
play(26.4, ((0, 46, -6), (.5, 62, -4), (2, 57, -6)))
play(28.8, ((0, 43, -8), (1, 60, -6)))
play(31.2, ((0, 50, -13), (.5, 62, -8), (1.5, 60, -10), (2, 57, -10)))
play(33.6, ((0, 55, -8), (1, 53, -10)))
# The name lights up: F, at last.
play(NAME, ((0, 41, -4), (.02, 53, -6), (.05, 60, -5), (.09, 67, -3), (.14, 69, 0)), -1)

# ---- glass and wood: only where something lights up ----
for t, kind, pitch, loud in ((BURN + .12, GLASS, 86, -10.5), (DROP + .05, WOOD, 69, -7), (BACK, GLASS, 84, -12), (20.4, WOOD, 72, -9), (DRAG_END + .05, GLASS, 81, -11), (SLOGAN + .6, GLASS, 84, -7)):
    strike(glass, kind, pitch, t, -27 + loud, length=3, soft=4200, attack=.022, pan=.25)
# One chord played backwards leads into the flame.
swell = np.zeros((N, 2)); gust = np.zeros((int(2.2 * SR), 2))
for pitch in (53, 62, 69): gust += note(PIANO, pitch)[:len(gust)]
gust = gust[::-1] * np.linspace(0, 1, len(gust))[:, None] ** 2; gust[-int(.03 * SR):] *= np.linspace(1, 0, int(.03 * SR))[:, None]
place(swell, cut(gust, 1400), BURN - .04 - len(gust) / SR, -37)

def hall(x, seconds, gain, bright=4200, seed=3, wait=.022):
    """A room: high tones die first, as they do in one."""
    t = np.arange(int(seconds * 1.3 * SR)) / SR; noise = np.random.default_rng(seed).standard_normal((len(t), 2)); room = np.zeros_like(noise)
    for f, share, life in ((220, .5, 1.0), (900, 1, 1.0), (2200, .8, .7), (bright, .5, .4)):
        room += share * cut(cut(noise, f), f / 3, "high") * np.exp(-t * 6.9 / (seconds * life))[:, None]
    room *= np.clip(t / .03, 0, 1)[:, None]; room /= np.sqrt((room ** 2).sum(0)); i = int(wait * SR)
    wet = np.stack([fftconvolve(x[:, c], room[:, c])[:N] for c in (0, 1)], 1)
    return gain * np.concatenate([np.zeros((i, 2)), wet[:-i]])
def closing(x, *points):
    """A low-pass that opens and closes: (when, up to which frequency). Mixes fixed filters, which cannot click."""
    steps = np.geomspace(250, 16000, 14); t, f = zip(*points); where = np.interp(np.interp(time, t, np.log(f)), np.log(steps), np.arange(len(steps))); out = np.zeros_like(x)
    for i, step in enumerate(steps):
        share = np.clip(1 - np.abs(where - i), 0, 1)
        if share.any(): out += sosfiltfilt(butter(1, step / (SR / 2), output="sos"), x, axis=0) * share[:, None]
    return out
strings = closing(cut(strings, 110, "high"), (0, 450), (BURN - .2, 700), (BURN + 1, 2600), (KEYS, 2600), (DRAG_END, 3400), (DUSK, 2800), (NIGHT, 1100), (DARK, 420), (DURATION, 420))
strings *= line((0, 0), (PRESSES[0] - .5, 0), (PRESSES[0], -2), (PRESSES[-1], -2), (PRESSES[-1] + .8, 0))
music = piano + strings + low + glass + swell + hall(piano, 3.4, .30) + hall(strings, 3.8, .35, 3000, 4) + hall(glass, 4.2, .6, 6000, 5) + hall(swell, 3, .5)
music *= line((0, 0), (DARK, 0), (DARK + 1.1, -9), (NAME - .25, -14), (NAME - .05, 0), (DURATION, 0))

# ---- what is touched: a MacBook's own keys and trackpad ----
touch = np.zeros((N, 2))
def piece(path, first, last, dull):
    x = cut(cut(read(path)[int((first - .012) * SR):int(last * SR)].mean(1, keepdims=True), dull), 90, "high"); n = int(.03 * SR)
    x[-n:] *= np.linspace(1, 0, n)[:, None]; x[:200] *= np.linspace(0, 1, 200)[:, None]
    return np.repeat(x / np.sqrt(np.sort((x ** 2).ravel())[-int(.02 * SR):].mean()), 2, 1)
KEYS_HEARD = [piece("macbook-keys.mp3", t, t + .2, 6500) for t in (24.81, 25.36, 35.4, 35.965, 43.86, 45.35, 46.515, 47.86, 49.035, 51.35, 26.57, 19.37, 10.46, 16.16)]
def thin(x): return x - .5 * cut(cut(x, 1100, order=1), 350, "high", 1)  # Less box, so that it clicks and does not knock.
PADS = [(thin(piece("macbook-trackpad.mp3", a, a + .12, 9000)), thin(piece("macbook-trackpad.mp3", b, b + .1, 9000))) for a, b in ((.625, .78), (1.07, 1.245), (1.775, 1.94))]
def key(i, t, level, pan=0.0, loose=.005): place(touch, KEYS_HEARD[i % 14], t - .012 + float(np.clip(dice.normal(0, loose), -.018, .018)), level, pan)
def click(i, t, level=-26, held=.11): place(touch, PADS[i % 3][0], t - .012, level, .12); place(touch, PADS[i % 3][1], t + held, level - 5, .12)
# Each step down is pressed more lightly; the two that do nothing are firmer.
for i, (t, loud) in enumerate(zip(STEPS_DOWN + STUCK, (-26, -28, -27.5, -30, -25, -27))): key((0, 5, 2, 8, 11, 6)[i], t, loud, .12)
for i, t in enumerate((OPEN, BURN, FOLLOW, TO_AUTOMATION, TIMES, SHIFT, MENU, PICK)): click(i, t)
click(1, GRAB - .06, -28, DROP - GRAB + .06); click(2, DRAG - .06, -28, DRAG_END - DRAG + .06)
for i, t in enumerate(PRESSES): key((3, 9, 1, 12, 7, 4, 10, 13, 5)[i], t, -25.5 + (0, -4, -2, -5.5, .5, -3, -6, -2.5, 1)[i], -.2 + .05 * i, .012)
click(0, DARK, -25, .13)
touch += hall(touch, .5, .16, 5000, 7, .006)

mix = cut(music + touch, 28, "high"); fade = int(1.6 * SR); mix[-fade:] *= np.cos(np.linspace(0, np.pi / 2, fade))[:, None] ** 2
for name, x in dict(piano=piano, strings=strings, low=low, glass=glass, touch=touch).items(): print(f"{name:8} peak {20 * np.log10(np.abs(x).max()):.1f}, mean {10 * np.log10((x ** 2).mean()):.1f} dB")
# One gain for all of it, so that the quiet parts stay quiet; only the highest peaks are held.
def save(gain):
    ffmpeg = subprocess.run(["ffmpeg", "-hide_banner", "-y", "-f", "f32le", "-ar", str(SR), "-ac", "2", "-i", "-", "-af", f"volume={gain}dB,alimiter=limit=0.8:level=0:attack=5:release=80,ebur128", "-c:a", "pcm_s24le", sys.argv[1]],
        input=mix.astype("f4").tobytes(), capture_output=True, check=True)
    return float(ffmpeg.stderr.decode().rsplit("I:", 1)[1].split()[0])
gain = -18 - save(0); print("%+.1f dB, %.1f LUFS" % (gain, save(gain)))
