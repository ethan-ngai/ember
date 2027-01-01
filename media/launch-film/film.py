"""Puts the film together on the GPU. Each frame is the average, in linear light, of many moments while a shutter is
open, so everything that moves has real motion blur.

uv run film.py out/raw.mp4 [--scale 2]      the film; scale 1 is 1080p, 2 is 4K
uv run film.py sheet.png --at 1.5,6.2       stills
"""
# /// script
# dependencies = ["moderngl", "numpy", "opencv-python-headless", "openexr"]
# ///
import argparse, json, math, random, subprocess, sys
from pathlib import Path
import cv2, moderngl, numpy as np, OpenEXR
import glide_path
from cues import *

here = Path(__file__).resolve().parent
assets = here / "../../apps/marketing/src/assets"
args = argparse.ArgumentParser()
args.add_argument("output"); args.add_argument("--scale", type=float, default=1); args.add_argument("--at"); args.add_argument("--span")
args = args.parse_args()
FPS, SHUTTER, MOMENTS = 60, 1.3, 72
W, H = int(1920 * args.scale), int(1080 * args.scale)
gl = moderngl.create_standalone_context(require=410)

# ---- drawing ----
layer = gl.program(vertex_shader="""#version 410
in vec2 at; uniform mat4 view; uniform vec4 rect; uniform vec4 crop; out vec2 uv; out vec2 own;
void main() { own = at; uv = crop.xy + at * crop.zw; gl_Position = view * vec4(rect.xy + at * rect.zw, 0, 1); }""", fragment_shader="""#version 410
in vec2 uv; in vec2 own; out vec4 color; uniform sampler2D tex; uniform float opacity; uniform int kind; uniform vec4 a; uniform vec4 b; uniform vec4 tint;
void main() {
  vec4 c = texture(tex, uv, -0.4);
  float o = opacity;
  // The burning edge, as in the landing page's `sweep.ts`: a is its center, height over width and front; b the edge, light before and after.
  float d = length((own - a.xy) * vec2(1, a.z)), f = a.w, e = b.x;
  if (kind == 1) o *= mix(b.z, b.y, clamp((d - f + e) / e, 0, 1));
  if (kind == 2) o *= d < f - e * .8 ? .55 * clamp((d - f + 2 * e) / (1.2 * e), 0, 1) : d < f - e * .25 ? mix(.55, 1, (d - f + .8 * e) / (.55 * e)) : clamp((f + .15 * e - d) / (.4 * e), 0, 1);
  // A shade: a is where it begins and ends, along x or y.
  if (kind == 3) { float s = clamp((dot(own, a.zw) - a.x) / (a.y - a.x), 0, 1); c = tint * (s * s * (3 - 2 * s)); }
  // A spark.
  if (kind == 4) c = tint * pow(max(0, 1 - 2 * length(own - .5)), 2.2);
  // A shape with round corners: a is its size and radius, b how soft its edge is.
  if (kind == 5) { vec2 q = abs(own - .5) * a.xy - a.xy / 2 + a.z; float s = length(max(q, 0)) + min(max(q.x, q.y), 0) - a.z;
    c = tint * (b.x > 0 ? pow(clamp(-s / b.x, 0, 1), 2.4) : 1 - smoothstep(-.5, .5, s / fwidth(s))); }
  color = c * o;
}""")
square = gl.vertex_array(layer, [(gl.buffer(np.array([0, 0, 1, 0, 0, 1, 1, 1], "f4")), "2f", "at")])
flat = """#version 410
in vec2 at; out vec2 uv; void main() { uv = at; gl_Position = vec4(at * 2 - 1, 0, 1); }"""
gather = gl.program(vertex_shader=flat, fragment_shader="""#version 410
in vec2 uv; out vec4 color; uniform sampler2D tex; uniform float share;
void main() { vec3 c = clamp(texture(tex, uv).rgb, 0, 1); color = vec4(mix(c / 12.92, pow((c + .055) / 1.055, vec3(2.4)), step(.04045, c)) * share, 1); }""")
finish = gl.program(vertex_shader=flat, fragment_shader="""#version 410
in vec2 uv; out vec4 color; uniform sampler2D tex; uniform float seed; uniform float fade;
float r(vec2 p) { vec3 q = fract(vec3(p.xyx) * .1031 + seed); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
void main() { vec3 c = texture(tex, vec2(uv.x, 1 - uv.y)).rgb; c = mix(c * 12.92, 1.055 * pow(c, vec3(1 / 2.4)) - .055, step(.0031308, c));
  vec2 p = (uv - .5) * vec2(1.1, 1); c *= fade * (1 - .2 * smoothstep(.35, .95, length(p) * 1.35));
  // Grain hides the bands in the dark gradients.
  color = vec4(c + (r(gl_FragCoord.xy) + r(gl_FragCoord.xy + 71.7) - 1) * 1.7 / 255, 1); }""")
passes = [gl.vertex_array(p, [(gl.buffer(np.array([0, 0, 1, 0, 0, 1, 1, 1], "f4")), "2f", "at")]) for p in (gather, finish)]
target = lambda kind, n: gl.framebuffer([gl.texture((W, H), n, dtype=kind)])
moment, sum_, final = target("f2", 4), target("f4", 4), target("f1", 3)
gl.enable(moderngl.BLEND)

# The lens of the opening shot. How blurred a point is follows from where it is on the plane of the keys, so the blur is
# the same in every frame and cannot wobble. Each point gathers the light of all that spread as far as it.
EDGE = 1.12  # Past the frame, for what moves in while the shutter is open.
AROUND = 1.3  # What the blur can reach.
merge = gl.program(vertex_shader=flat, fragment_shader="""#version 410
in vec2 uv; out vec4 color; uniform sampler2D near[4]; uniform float share[4]; uniform mat3 plane; uniform mat3 to[4]; uniform vec2 size; uniform float around;
void main() {
  vec3 m = plane * vec3((uv - .5) * size * around + size / 2, 1), sum = vec3(0), a; m /= m.z;
  a = to[0] * m; sum += share[0] * texture(near[0], a.xy / a.z).rgb; a = to[1] * m; sum += share[1] * texture(near[1], a.xy / a.z).rgb;
  a = to[2] * m; sum += share[2] * texture(near[2], a.xy / a.z).rgb; a = to[3] * m; sum += share[3] * texture(near[3], a.xy / a.z).rgb;
  color = vec4(sum, 1);
}""")
lens = gl.program(vertex_shader=flat, fragment_shader="""#version 410
in vec2 uv; out vec4 color; uniform sampler2D tex; uniform mat3 plane; uniform vec3 depth; uniform float focus; uniform float open; uniform vec2 size; uniform float edge; uniform float around;
float blur(vec2 p) { vec3 m = plane * vec3(p, 1); return clamp(open * abs(1 / focus - 1 / dot(depth, vec3(m.xy / m.z, 1))), .6, 150 * size.y / 1080); }
void main() {
  vec2 p = (uv - .5) * size * edge + size / 2;
  float r = blur(p) * 1.12, all = 0; vec3 sum = vec3(0);
  // As many samples as the blur is wide: with fewer, small lights ripple as they pass between them.
  int taps = int(clamp(r * r * .35, 24, 2400)); float level = max(log2(r * sqrt(3.14 / taps)), 0);
  for (int i = 0; i < taps; i++) {
    float d = sqrt((i + .5) / taps) * r, t = i * 2.39996323; vec2 q = p + d * vec2(cos(t), sin(t));
    float c = blur(q), w = clamp((c - d) / max(1, .16 * c) + .5, 0, 1) / (c * c);
    sum += textureLod(tex, (q - size / 2) / (size * around) + .5, level).rgb * w; all += w;
  }
  vec3 c = clamp(sum / max(all, 1e-9), 0, 1);
  color = vec4(mix(c * 12.92, 1.055 * pow(c, vec3(1 / 2.4)) - .055, step(.0031308, c)), 1);
}""")
merge_pass, lens_pass = (gl.vertex_array(p, [(gl.buffer(np.array([0, 0, 1, 0, 0, 1, 1, 1], "f4")), "2f", "at")]) for p in (merge, lens))

def upload(image, mip=True):
    """BGR(A), 0 to 1, colors not yet multiplied by alpha."""
    image = image.astype("f4")
    if image.shape[2] == 4: image[..., :3] *= image[..., 3:]
    else: image = np.dstack([image, np.ones(image.shape[:2], "f4")])
    t = gl.texture(image.shape[1::-1], 4, image[..., [2, 1, 0, 3]].astype("f2").tobytes(), dtype="f2")
    t.repeat_x = t.repeat_y = False
    if mip: t.build_mipmaps(); t.filter = (moderngl.LINEAR_MIPMAP_LINEAR, moderngl.LINEAR); t.anisotropy = 16
    return t

def cached(size):
    """The last few textures; the rest gives its memory back."""
    def wrap(make):
        kept = {}
        def get(*key):
            if key in kept: kept[key] = kept.pop(key)
            else:
                kept[key] = make(*key)
                if len(kept) > size: kept.pop(next(iter(kept))).release()
            return kept[key]
        return get
    return wrap

def read(path):
    if not Path(path).exists(): sys.exit(f"Missing {path}")
    image = cv2.imread(str(path), cv2.IMREAD_UNCHANGED)
    return image.astype("f4") / (65535 if image.dtype == np.uint16 else 255)

@cached(240)  # More than one frame needs, or it would lose those it still has to draw.
def ui(name): return upload(read(here / f"footage/ui/{name}.png"))

@cached(48)
def pane(name):
    """The settings window with its sidebar and title, and round corners."""
    image = read(here / f"footage/ui/set-{name}.png")[..., :3]
    page = 1 if name.split("-")[0] in ("page", "auto", "hours", "night", "scroll") else 0
    for over, left in ((f"title-{page}", 576), (f"side-{page}", 0)):
        over = read(here / f"footage/ui/{over}.png")[..., :3]; image[:over.shape[0], left:left + over.shape[1]] = over[:, :image.shape[1] - left]
    h, w = image.shape[:2]; r = 44
    y, x = np.mgrid[:h, :w]
    away = np.hypot(np.maximum(r - np.minimum(x, w - 1 - x), 0), np.maximum(r - np.minimum(y, h - 1 - y), 0))
    return upload(np.dstack([image, np.clip(r - away + .5, 0, 1)]))

CARD_BOX = (164.2, 41.1, 515.8, 279.7)  # The curve in the settings window.
@cached(24)
def card(name):
    """Only the curve, with its own round corners."""
    x, y, w, h = (round(v * 4) for v in CARD_BOX)
    image = read(here / f"footage/ui/set-{name}.png")[y:y + h, x:x + w, :3]; r = 48
    down, along = np.mgrid[:h, :w]
    away = np.hypot(np.maximum(r - np.minimum(along, w - 1 - along), 0), np.maximum(r - np.minimum(down, h - 1 - down), 0))
    return upload(np.dstack([image, np.clip(r - away + .5, 0, 1)]))

@cached(30)
def render(name, blur=0):
    """The landing page's own pictures. ffmpeg reads AVIF."""
    path = here / f"footage/render/{name}.png"
    if not path.exists():
        path.parent.mkdir(exist_ok=True)
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", assets / f"render/{name}-3840.avif", "-frames:v", "1", path], check=True)
    image = read(path)[..., :3]
    if blur: image = cv2.GaussianBlur(cv2.resize(image, None, fx=.25, fy=.25, interpolation=cv2.INTER_AREA), (0, 0), blur)
    return upload(image)



@cached(12)
def sharp(layer, frame):
    """A picture of the opening move, before the lens, in linear light."""
    path = here / f"footage/sharp/{layer}-{frame:04d}.exr"
    if not path.exists(): sys.exit(f"Missing {path}")
    image = OpenEXR.File(str(path)).channels()["RGB"].pixels[..., ::-1].astype("f4")
    if layer == "light":
        # All the LEDs have one color; what the few samples say about it differs from frame to frame.
        image = (image @ np.array([.07, .72, .21], 'f4'))[..., None] * np.array([1.12, 1.01, .92], 'f4')
        k = image.shape[0] / 1080
        image = image + .16 * cv2.GaussianBlur(image, (0, 0), 2.5 * k) + .12 * cv2.GaussianBlur(image, (0, 0), 9.6 * k)
    return upload(image)

def shot_from(frame, focal):
    """The camera of the opening move: from the plane of the keys to pixels of 1920 x 1080, how deep each point of the plane is, and the focus."""
    at, to, focus = (np.array(v, float) for v in glide_path.at(frame))
    ahead = (to - at) / np.linalg.norm(to - at); right = np.cross(ahead, (0, 0, 1)); right /= np.linalg.norm(right); up = np.cross(right, ahead)
    f = focal / 36 * 1920
    eye = np.array([right, -up, ahead]); eye = np.column_stack([eye[:, 0], eye[:, 1], -eye @ at])
    return np.array([[f, 0, 960], [0, f, 540], [0, 0, 1]]) @ eye, eye[2], np.linalg.norm(focus - at)

STEP = {"dark": 2, "light": 1}  # How far apart the rendered frames are.
APERTURE = 5.2  # Half the width of the lens, in millimetres.
glide_kept = {}
def glide(layer, t):
    """The opening move at a time, through the lens."""
    if glide_kept.get("t") != t:
        glide_kept["t"] = t; frame = min(t * FPS, 287.0)
        to_pixels, depth, focus = shot_from(frame, glide_path.LENS)
        k = W / 1920; plane = np.linalg.inv(np.diag([k, k, 1]) @ to_pixels).T.astype("f4").tobytes()
        whole = glide_kept.setdefault("whole", gl.framebuffer([gl.texture((int(W * AROUND), int(H * AROUND)), 4, dtype="f2")]))
        gl.disable(moderngl.BLEND)
        for name in ("dark", "light"):
            # A steady mean of four neighbors (a cubic B-spline) takes out what the renderer's noise changes between frames.
            # Its weights do not favor the rendered frames, or the picture would pulse with them.
            step = STEP[name]; first = int(frame // step) * step; u = (frame - first) / step
            merge["share"].value = [(1 - u) ** 3 / 6, (3 * u ** 3 - 6 * u ** 2 + 4) / 6, (-3 * u ** 3 + 3 * u ** 2 + 3 * u + 1) / 6, u ** 3 / 6]
            ways = b""
            for unit in range(4):
                f = min(max(first + (unit - 1) * step, 0), 288)
                sharp(name, f).use(unit)
                ways += (np.diag([1 / 1920, 1 / 1080, 1]) @ shot_from(f, glide_path.WIDER)[0]).T.astype("f4").tobytes()
            merge["to"].write(ways); merge["near"].value = [0, 1, 2, 3]
            merge["plane"].write(plane); merge["size"].value = (W, H); merge["around"].value = AROUND
            whole.use(); merge_pass.render(moderngl.TRIANGLE_STRIP)
            tex = whole.color_attachments[0]; tex.repeat_x = tex.repeat_y = False; tex.build_mipmaps(); tex.filter = (moderngl.LINEAR_MIPMAP_LINEAR, moderngl.LINEAR); tex.use(0)
            lens["plane"].write(plane); lens["depth"].value = tuple(depth); lens["focus"].value = focus; lens["open"].value = APERTURE * glide_path.LENS / 36 * W
            lens["size"].value = (W, H); lens["edge"].value = EDGE; lens["around"].value = AROUND
            glide_kept.setdefault(name, gl.framebuffer([gl.texture((int(W * EDGE), int(H * EDGE)), 4, dtype="f2")])).use()
            lens_pass.render(moderngl.TRIANGLE_STRIP); gl.finish()
        gl.enable(moderngl.BLEND)
    return glide_kept[layer].color_attachments[0]

def glide_view(t, now):
    """Moves the frame made for `t` to where it is `now`, so the glide has motion blur as well."""
    move = shot_from(min(now * FPS, 287.0), glide_path.LENS)[0] @ np.linalg.inv(shot_from(min(t * FPS, 287.0), glide_path.LENS)[0])
    m = np.eye(4); m[np.ix_([0, 1, 3], [0, 1, 3])] = move; m[2] = 0
    return np.array([[1 / 960, 0, 0, -1], [0, -1 / 540, 0, 1], [0, 0, 0, 0], [0, 0, 0, 1]]) @ m

white = upload(np.ones((2, 2, 4), "f4"))
icon = upload(read(assets / "icon.png"))
DEPTH = 2200
GROUND = (7 / 255, 8 / 255, 9 / 255)

def camera(x=960, y=540, s=1, rx=0, ry=0, rz=0, ox=0, oy=0):
    """Looks at (x, y) of a stage in 1080p pixels. Returns the view for a plane at height z above the stage."""
    a, b, c = (math.radians(v) for v in (rx, ry, rz))
    X = np.array([[1, 0, 0], [0, math.cos(a), -math.sin(a)], [0, math.sin(a), math.cos(a)]])
    Y = np.array([[math.cos(b), 0, math.sin(b)], [0, 1, 0], [-math.sin(b), 0, math.cos(b)]])
    Z = np.array([[math.cos(c), -math.sin(c), 0], [math.sin(c), math.cos(c), 0], [0, 0, 1]])
    turn = X @ Y @ Z * s
    def view(z=0):
        m = np.eye(4); m[:3, :3] = turn; m[:3, 3] = turn @ (-x, -y, z) + (ox, oy, 0)
        lens = np.array([[1 / 960, 0, 0, 0], [0, -1 / 540, 0, 0], [0, 0, 0, 0], [0, 0, -1 / DEPTH, 1]])
        return lens @ m
    return view
SCREEN = camera()

def put(tex, view, x, y, w, h, opacity=1.0, add=False, kind=0, a=(0, 0, 0, 0), b=(0, 0, 0, 0), tint=(0, 0, 0, 1), crop=(0, 0, 1, 1)):
    if opacity <= 0: return
    calls.append((tex, tuple(view.T.astype("f4").ravel()), (x, y, w, h), opacity, add, kind, a, b, tint, crop))

def flush():
    moment.use(); gl.clear(*GROUND, 1)
    for tex, view, rect, opacity, add, kind, a, b, tint, crop in calls:
        tex.use(0)
        gl.blend_func = (moderngl.ONE, moderngl.ONE if add else moderngl.ONE_MINUS_SRC_ALPHA)
        for name, value in dict(view=view, rect=rect, opacity=opacity, kind=kind, a=a, b=b, tint=tint, crop=crop).items(): layer[name].value = value
        square.render(moderngl.TRIANGLE_STRIP)

# ---- time ----
clamp = lambda v, lo=0.0, hi=1.0: min(max(v, lo), hi)
linear = lambda t: t
out = lambda t: 1 if t >= 1 else (1 - 2 ** (-10 * t)) / (1 - 2 ** -10)
into = lambda t: t ** 3
both = lambda t: 8 * t ** 4 if t < .5 else 1 - 8 * (1 - t) ** 4
soft = lambda t: t * t * (3 - 2 * t)

def go(t, start, *moves):
    """A value that begins at `start` and makes moves of (from when, until when, to what, how)."""
    value = start
    for t0, t1, to, *how in moves:
        if t < t0: break
        value = value + (to - value) * (how[0] if how else both)(clamp((t - t0) / (t1 - t0)))
    return value

def path(t, start, *moves):
    """The same for a camera: moves of (from when, until when, {what changes}, how)."""
    now = dict(start)
    for t0, t1, to, *how in moves:
        if t < t0: break
        e = (how[0] if how else both)(clamp((t - t0) / (t1 - t0)))
        for key, value in to.items(): old = now.get(key, 1 if key == "s" else 0); now[key] = old + (value - old) * e
    return now

def drawn(p):
    """`drawnLight` in `level.ts`: the true ratios would not fit on a screen."""
    return 0 if p <= 0 else .18 + (p - .05) / .45 * .34 if p < .5 else .52 + (p - .5) / .5 * .48

# ---- pieces ----
def title(name, t, start, end, x, y, delay=0, scale=1.0, center=False):
    """Rises out of a blur is not needed: it slides fast enough for the shutter."""
    tex = ui("t-" + name)
    w, h = tex.width / 2 * scale, tex.height / 2 * scale
    e = out(clamp((t - start - delay) / .8)); gone = into(clamp((t - end) / .28))
    if center: x -= w / 2
    put(tex, SCREEN(), x, y + 46 * (1 - e) - 30 * gone, w, h, min(clamp((t - start - delay) / .22), 1 - gone))

def pointer(view, x, y, press=0.0, opacity=1.0, size=2.2):
    s = size * (1 - .13 * press)
    put(ui("arrow"), view, x - 5 * s, y - 5 * s, 28 * s, 40 * s, opacity)

def pill(view, x, y, w, h, radius, color, opacity=1.0, soft_edge=0.0, add=False):
    put(white, view, x, y, w, h, opacity, add, 5, (w, h, radius, 0), (soft_edge, 0, 0, 0), (*color, 1))

def part(tex, view, x, y, size, at, opacity=1.0, scale=1.0):
    """A piece of a picture: `size` is all of it, `at` the piece in the same units, x and y where the whole would be."""
    (w, h), (px, py, pw, ph) = size, at
    put(tex, view, x + px * scale, y + py * scale, pw * scale, ph * scale, opacity, crop=(px / w, py / h, pw / w, ph / h))

def clicks(t, times):
    """How far down the button is, for clicks at these times."""
    return max([clamp((t - c + .09) / .07) * (1 - clamp((t - c - .05) / .12)) for c in times] + [0])

def shade(edge, opacity=1.0):
    """Darkens the bottom, for a title over the picture."""
    put(white, SCREEN(), 0, 0, 1920, 1080, opacity * .97, kind=3, a=(edge, .9, 0, 1), tint=(*GROUND, 1))

COLORS = [np.array(c) / 255 for c in ((255, 204, 107), (255, 107, 41), (140, 33, 13))]
def sparks(t, count, floor=1100, strength=1.0):
    dice = random.Random(4)
    for _ in range(count):
        x, life, speed, size, sway, phase, first = dice.uniform(0, 1920), dice.uniform(5, 9), dice.uniform(60, 125), dice.uniform(3, 8), dice.uniform(8, 34), dice.uniform(0, 7), dice.uniform(-8, 1)
        age = (t - first) % life if t > first else -1
        if age < 0: continue
        share = age / life; place = min(share * 1.15, .999) * 2; i = int(place)
        c = COLORS[i] + (COLORS[i + 1] - COLORS[i]) * (place - i)
        light = min(age / .8, 1) * (1 - share ** 2) * (.85 + .15 * math.sin(age * 9 + phase)) * strength
        left = x + sway * (math.sin(age * .9 + phase) + .4 * math.sin(age * 2.3 + phase * 2)); r = size * (1 - .4 * share)
        put(white, SCREEN(), left - 3 * r, floor - age * speed - 3 * r, 6 * r, 6 * r, light * .5, add=True, kind=4, tint=(*c, 0))
        put(white, SCREEN(), left - r, floor - age * speed - r, 2 * r, 2 * r, light, add=True, kind=4, tint=(*np.minimum(c * 1.3, 1), 0))

def duty(level):
    """How long the LEDs are on, of 54 at the macOS minimum: `DutyScale` in the app, with the floor of a MacBook Pro."""
    depth = clamp((level - .05) / .45)
    return 54 if level >= .4999 else 1 + round((math.exp(3.2 * depth) - 1) / (math.exp(3.2) - 1) * 52)

PANEL_SIZE = (256, 80)
def slider(view, level, x, y, scale):
    """The panel's level and slider. x and y are those of its panel."""
    for piece in ((0, 5, 137, 32), (0, 37, 256, 34)): part(ui(f"panel-{round(level * 400)}"), view, x, y, PANEL_SIZE, piece, scale=scale)

def mark(view, x, y, scale, e, length=48.0):
    """Shows on a slider where macOS stops and what is left to Ember. x and y are those of its panel."""
    if e <= 0: return
    at = lambda p: x + scale * (15 + p * 226)
    k = scale / 2; top = y + scale * 72
    pill(view, at(.5) - 1.1 * k, top, 2.2 * k, length * k * e, 1.1 * k, (.86, .86, .87), e)
    tex = ui("t-mark"); w, h = tex.width / 2.5 * k, tex.height / 2.5 * k
    put(tex, view, at(.5) - 9 * k, top + length * k - 9 * k + 8 * (1 - e), w, h, e)
    glow = (1, .45, .18)
    wide = (at(.5) - 9 * k - at(.02)) * e
    pill(view, at(.5) - 9 * k - wide, top + 7 * k, wide, 2.6 * k, 1.3 * k, glow, e)
    tex = ui("t-only"); w, h = tex.width / 2.5 * k, tex.height / 2.5 * k
    put(tex, view, at(.02) - 9 * k, top + length * k - 9 * k + 8 * (1 - e), w, h, e)

SIZE = (700, 532)  # The settings window.
CARD = tuple(v / 255 for v in (27, 28, 30))
FILMED = json.loads((here / "footage/ui/times.json").read_text())
def filmed(name, age):
    """The picture of one of the app's own animations, so long after the click."""
    times = FILMED[name]
    i = int(np.clip(np.searchsorted(times, age), 0, len(times) - 1))
    return f"{name}-{i - i % 2}"

def switch(view, x, y, e):
    """A switch that turns on. The system animates it, so it is not in the filmed pictures."""
    if e <= 0: return
    x, y = WINDOW[0] + 2 * x, WINDOW[1] + 2 * y
    pill(view, x - 1, y - 1, 90, 42, 21, CARD)
    pill(view, x, y, 88, 40, 20, tuple(p + (q - p) * e for p, q in zip((49 / 255,) * 3, (240 / 255, 122 / 255, 69 / 255))))
    pill(view, x + 4.5 + 28 * e, y + 4, 51 + 5 * math.sin(e * math.pi), 32, 16, (1, 1, 1))

CURVE = [.1, .18, .44, .45, .5]
def curve(amount):
    """`LightCurve.position` in the app, for the curve as it is after the drag."""
    place = clamp(amount) * 4; i = min(int(place), 3); u = place - i
    def slope(k):
        before, after = CURVE[k] - CURVE[k - 1] if k else None, CURVE[k + 1] - CURVE[k] if k < 4 else None
        if before is None or after is None: return after if before is None else before
        return 2 * before * after / (before + after) if before * after > 0 else 0
    a, b = CURVE[i], CURVE[i + 1]
    return clamp(a + (b - a) * u * u * (3 - 2 * u) + u * (1 - u) * ((1 - u) * slope(i) - u * slope(i + 1)), min(a, b), max(a, b))

# ---- shots ----
def shot_glide(t):
    p = go(t, 1.0, *[(c, c + .16, 1 - .125 * (i + 1), soft) for i, c in enumerate(STEPS_DOWN)])
    view = glide_view(middle, t); area = (-960 * (EDGE - 1), -540 * (EDGE - 1), 1920 * EDGE, 1080 * EDGE)
    put(glide("dark", middle), view, *area, .34 * go(t, 0, (.1, 1.2, 1, soft)))
    put(glide("light", middle), view, *area, 1.2 * drawn(p) * go(t, 0, (.25, 1.0, 1, soft)), add=True)
    shade(.5, .9 * go(t, 0, (2.2, 3.2, 1, soft)))
    title("macos", t, STEPS_DOWN[-1], DESK - .3, 96, 872)
    # The macOS scale. At its end it only shakes.
    e = go(t, 0, (.7, 1.2, 1, soft), (DESK - .3, DESK - .05, 0, soft)); x, y, w = 1290, 944, 534
    push = sum(math.sin(clamp((t - s) / .22) * math.pi) * (1 - clamp((t - s) / .22)) for s in STUCK)
    x -= 14 * push; end = x + 14 + (w - 28) * (p - .5) / .5
    pill(SCREEN(), x, y, w, 28, 14, (.2, .205, .215), e * .85)
    pill(SCREEN(), x, y, end - x + 14, 28, 14, (.62, .63, .65), e)
    pill(SCREEN(), end - 11, y + 3, 22, 22, 11, (1, 1, 1), e)
    tex = ui("t-mark"); near = go(t, .0, (2.7, 3.1, 1, soft)) * e
    pill(SCREEN(), 1290 + 13, y + 38, 2.4, 22, 1.2, (.86, .86, .87), near)
    put(tex, SCREEN(), 1290 + 3, y + 50, tex.width / 1.45, tex.height / 1.45, near)

LIFT = 1.25  # Small screens lose the faintest light.
BOARD = (80, 400, 1760, 1760 * 1843 / 3840)  # The keyboard on its stage.
PANEL, BAR = (1290, 106), (1230, 30)
thumb = lambda p: PANEL[0] + 2 * (15 + p * 226)
FLAME = (PANEL[0] + 2 * 151, PANEL[1] + 2 * 21)

def keyboard(view, light, opacity=1.0):
    put(render("hero-dark"), view, *BOARD, opacity, add=True)
    put(render("hero-light"), view, *BOARD, light * LIFT, add=True)

def shot_desk(t):
    level_at = lambda t: go(t, .5, (BURN + .02, BURN + 1.5, .23, soft), (GRAB, 11.1, .05, soft), (11.35, 11.95, .41, soft), (12.0, DROP - .1, .05, soft))
    level = level_at(t)
    shown = go(t, .5, (BURN + .02, BURN + .3, .23, out)) if t < GRAB else level  # The app's own animation is quicker than the edge.
    view = camera(**path(t, dict(x=975, y=545, s=1.0, rx=4, ry=-3),
        (DESK, 5.5, dict(s=1.02), linear), (5.35, 6.35, dict(x=1520, y=310, s=1.95, rx=0, ry=4)), (6.35, 7.1, dict(s=2.0, ry=2), linear),
        (7.1, 8.1, dict(x=960, y=540, s=1.0, rx=4, ry=-2)), (8.1, 9.3, dict(s=1.03), linear),
        (9.2, 10.15, dict(x=1400, y=330, s=1.9, rx=2, ry=-4)), (10.15, 12.75, dict(s=1.97, ry=2, x=1415), soft),
        (12.75, 13.65, dict(x=960, y=735, s=1.16, rx=0, ry=0)), (13.65, KEYS - .4, dict(s=1.19), linear),
        (KEYS - .34, KEYS + .02, dict(ox=-1700, ry=16), into)))
    back, front = view(-60), view(0)
    e = clamp((t - BURN - .04) / 1.7)
    if 0 < e < 1:
        x, y = (FLAME[0] - BOARD[0]) / BOARD[2], (FLAME[1] - BOARD[1]) / BOARD[3]
        ratio = BOARD[3] / BOARD[2]; edge = .11
        reach = math.hypot(max(x, 1 - x), (1 - y) * ratio); start = -y * ratio
        head = start - edge * .2 + (reach + 2 * edge - start) * soft(e)
        a, b = (x, y, ratio, head), (edge, drawn(.5), drawn(.23), 0)
        keyboard(back, 0)
        put(render("hero-light"), back, *BOARD, LIFT, True, 1, a, b)
        put(render("hero-burn"), back, *BOARD, 1.6, True, 2, a, b)
    else: keyboard(back, drawn(level if e > 0 else .5))
    # The macOS minimum on the left of a line, Ember on the right.
    line = go(t, -.02, (SPLIT, SPLIT + .9, .5), (OVER, OVER + .75, .7), (BACK, BACK + .75, .36))
    if t > SPLIT:
        x, y, w, h = BOARD
        put(render("hero-light"), back, x, y, w * max(line, 0), h, LIFT * (drawn(.5) - drawn(level)), add=True, crop=(0, 0, max(line, 0), 1))
        X = x + w * line; fade_ = clamp((t - SPLIT) / .3)
        pill(back, X - 90, y - 300, 180, h + 700, 90, (1, .36, .1), .3 * fade_, 90, True)
        pill(back, X - 1.6, y - 200, 3.2, h + 500, 1.6, (1, .62, .36), fade_)
    lit = clamp((t - BURN - .02) / .22)
    pill(front, BAR[0] + 90, BAR[1] + 6, 46, 48, 12, (1, 1, 1), .16 * clamp((t - OPEN) / .1) * (1 - clamp((t - 12.95) / .16)))
    put(ui("bar-off"), front, *BAR, 660, 60)
    part(ui("bar-on"), front, *BAR, (330, 30), (44, 0, 25, 30), lit, 2)
    o = clamp((t - OPEN - .02) / .13)
    o *= 1 - clamp((t - 12.95) / .16)
    if o:
        grow = .94 + .06 * out(clamp((t - OPEN - .02) / .4)); cx, cy = PANEL[0] + 52, PANEL[1]
        place = lambda x, y, w, h: (cx + (x - cx) * grow, cy + (y - cy) * grow, w * grow, h * grow)
        lifted = view(26)
        put(ui("panel-plate"), lifted, *place(PANEL[0] - 120, PANEL[1] - 120, 752, 400), o)
        X, Y, w, _ = place(*PANEL, 512, 160); k = w / 256; now = round(shown * 400)
        # The ticks under the pointer rise.
        near = clamp((t - 9.86) / .15); down = clicks(t, [BURN])
        for piece in ((0, 0, 137, 36), (165, 0, 91, 36), (0, 36, 256, 44)):
            for name, share in ((f"panel-{now}", 1 - near), (f"drag-{now}", near)):
                if share: part(ui(name), lifted, X, Y, PANEL_SIZE, piece, o * share, k)
        # The flame, in its circle.
        over = clamp((t - 6.85) / .12) * (1 - clamp((t - 7.68) / .15)); small = 1 - .12 * down
        pill(lifted, X + (151 - 13 * small) * k, Y + (21 - 13 * small) * k, 26 * small * k, 26 * small * k, 13 * small * k, (1, 1, 1), .12 * over * o)
        for name, share in (("panel-200", 1 - lit), ("panel-92", lit)):
            part(ui(name), lifted, X + 151 * k * (1 - small), Y + 21 * k * (1 - small), PANEL_SIZE, (137, 7, 28, 28), o * share, k * small)
        mark(lifted, *PANEL, 2, go(t, 0, (9.75, 10.2, 1, soft), (12.75, 13.05, 0, soft)))
    icon_, flame = (BAR[0] + 112, BAR[1] + 34), (FLAME[0] + 2, FLAME[1] + 4)
    hold = GRAB - .12 < t < DROP
    x = go(t, 1020, (5.0, 5.92, icon_[0]), (6.4, 7.05, flame[0]), (7.6, 8.5, flame[0] + 70, soft), (9.35, 10.05, thumb(.23)))
    y = go(t, 640, (5.0, 5.92, icon_[1], soft), (6.4, 7.05, flame[1], soft), (7.6, 8.5, flame[1] + 120, soft), (9.35, 10.05, PANEL[1] + 128, soft))
    if t > GRAB: x = thumb(level)
    if t > DROP: x = go(t, x, (12.85, 13.6, 1500)); y = go(t, y, (12.85, 13.6, 240))
    pointer(view(40), x, y, max(clicks(t, [OPEN, BURN]), .9 * clamp((t - GRAB + .15) / .08) * (1 - clamp((t - DROP) / .1))), go(t, 0, (4.95, 5.15, 1, linear), (12.9, 13.3, 0, linear)))
    title("ember", t, 7.95, 9.1, 90, 96)
    shade(.55, go(t, 0, (9.9, 10.4, 1, soft), (12.7, 13.0, 0, soft)))
    title(f"times-{duty(level_at(middle))}", t, 10.1, 12.7, 60, 740)
    title("times", t, 10.1, 12.7, 90, 922, .08)
    if t > SPLIT:
        shade(.62, clamp((t - SPLIT) / .5))
        X = BOARD[0] + BOARD[2] * line; spot = view(-60) @ (X, 700, 0, 1); X = 960 + 960 * spot[0] / spot[3]
        e = out(clamp((t - SPLIT - .35) / .8)); o = clamp((t - SPLIT - .35) / .25)
        left, right = ui("t-left"), ui("t-right")
        put(left, SCREEN(), X - 26 - left.width / 2, 900 + 40 * (1 - e), left.width / 2, left.height / 2, o)
        put(right, SCREEN(), X + 26, 900 + 40 * (1 - e), right.width / 2, right.height / 2, o)

places = json.loads((assets / "render/places.json").read_text())["keys"]
def shot_keys(t):
    view = camera(**path(t, dict(x=960, y=540, s=1.12, ox=620, ry=-12, rx=2), (KEYS - .02, KEYS + .75, dict(ox=0, ry=-3), out), (KEYS, SETTINGS, dict(s=1.03, x=975, rx=0), soft),
        (SETTINGS - .34, SETTINGS + .02, dict(ox=-1700, ry=16), into)))(0)
    box = (-250, -30, 2400, 2400 * 1800 / 3840)
    level = go(t, .5333, *[(c, c + .1, .5 - .045 * i, soft) for i, c in enumerate(PRESSES)])
    light = drawn(level) * 1.1
    put(render("keys-dark"), view, *box, 1, add=True); put(render("keys-light"), view, *box, light, add=True)
    down = max(clamp((t - c + .06) / .06) * (1 - clamp((t - c - .1) / .12)) for c in PRESSES)
    step = math.ceil(down * 5 - .01)
    if step:
        left, top, w, h = places["F1"]["area"]
        spot, part = (box[0] + left * box[2], box[1] + top * box[3], w * box[2], h * box[3]), (0, (step - 1) / 5 + .0004, 1, .2 - .0008)
        # Covers the still key, then lays the pressed one down.
        put(white, view, *spot, 1, kind=3, a=(-2, -1, 1, 0), tint=(*GROUND, 1))
        put(render("keys-F1-dark"), view, *spot, 1, add=True, crop=part)
        put(render("keys-F1-light"), view, *spot, light, add=True, crop=part)
    put(white, SCREEN(), 0, 0, 1920, 1080, 1, kind=3, a=(.45, .6, 1, 0), tint=(*GROUND, 1))
    shade(.74)
    title("keys1", t, KEYS + .5, SETTINGS - .36, 1066, 376)
    title("keys2", t, KEYS + .5, SETTINGS - .36, 1066, 466, .08)
    tex = ui("tiles"); e = out(clamp((t - KEYS - .35) / .8)); gone = into(clamp((t - SETTINGS + .36) / .28)); o = min(clamp((t - KEYS - .35) / .22), 1 - gone)
    # The two keys go down on screen as well: Command stays down, the other one follows the finger.
    w, h = tex.width / 16, tex.height / 16; k = 3.9; X, Y = 1078, 252 + 46 * (1 - e) - 30 * gone
    for left, wide, held in ((0, 27, clamp((t - PRESSES[0] + .35) / .12)), (27, 14.5, 0), (41.5, w - 41.5, down)):
        small = 1 - .07 * held; cx, cy = X + (left + wide / 2) * k, Y + h / 2 * k
        put(tex, SCREEN(), cx - wide / 2 * k * small, cy - h / 2 * k * small, wide * k * small, h * k * small, o, crop=(left / w, 0, wide / w, 1))
        if not held: continue
        x0, x1 = (4, 24.2) if not left else (44.8, 67.5); x0, x1 = (cx + (v - left - wide / 2) * k * small for v in (x0, x1))
        pill(SCREEN(), x0, cy - 10 * k * small, x1 - x0, 20 * k * small, 6 * k * small, (1, 1, 1), .2 * held * o)
    if o and t < SETTINGS - .36:
        place = (1082 - 14 * 2.7, 600 + 46 * (1 - e), 2.7)
        slider(SCREEN(), level, *place)
        mark(SCREEN(), *place, go(t, 0, (KEYS + .8, KEYS + 1.2, 1, soft)))

WINDOW = (260, 8)
at = lambda x, y: (WINDOW[0] + 2 * x, WINDOW[1] + 2 * y)
stop = lambda p: at(422, 255 - 146 * p)[1]  # A level on the curve.
def shot_settings(t):
    dragged = go(t, 0, (DRAG, DRAG_END, 1, soft))
    # How much light the room has. The sun comes in as the camera goes back; then it is evening, and the lamp goes out.
    room = go(t, .5, (24.8, 25.55, 1, soft), (DUSK + .25, 26.45, .5, soft), (26.55, NIGHT + .05, 0, soft))
    level = go(t, .41, (FOLLOW, FOLLOW + .3, .3, out)) if t < DRAG else .3 + .14 * dragged if t < DRAG_END else curve(room)
    view = camera(**path(t, dict(x=960, y=560, s=.86, ox=1700, ry=-18, rx=5), (SETTINGS - .02, SETTINGS + .75, dict(ox=0, ry=-7), out),
        (21.95, 22.75, dict(x=1330, y=250, s=1.5, ry=5, rx=3)), (22.75, 23.2, dict(s=1.53), linear), (23.1, 23.85, dict(x=1110, y=420, s=1.5, ry=2, rx=1)), (23.85, 24.8, dict(s=1.56, ry=-1), linear),
        (24.7, 25.6, dict(x=1104, y=370, s=.77, ry=-5, rx=2, ox=466, oy=-106)), (25.6, 27.4, dict(s=.79, ry=-3), linear),
        (27.35, 28.15, dict(x=620, y=330, s=1.4, ry=5, rx=2, ox=0, oy=0)), (28.3, 29.05, dict(x=1200, y=370, s=1.5, ry=-3, rx=1)), (29.05, 30.1, dict(s=1.56, ry=0), linear),
        (30.1, 30.95, dict(x=1200, y=850, s=1.5, ry=3, rx=-2)), (30.95, MENU - .1, dict(s=1.52, ry=2.5), linear),
        (MENU - .1, MENU + .8, dict(x=1196, y=900, s=1.53, ry=0), soft), (MENU + .8, IDLE, dict(s=1.55, ry=-2), linear)))
    # The desk from the landing page, lit as in its `Follow.astro`: behind the window at first, then the curve alone lies on it.
    wide = go(t, 0, (24.75, 25.4, 1, soft), (27.45, 28.0, 0, soft))
    desk = camera(**path(t, dict(x=960, y=560, s=1.34, ry=-4), (SETTINGS, 24.7, dict(s=1.38, ry=0), linear), (24.7, 25.6, dict(y=540, s=1.03, ry=-2)),
        (25.6, 27.4, dict(s=1.06, ry=-1), linear), (27.35, 28.15, dict(x=900, s=1.36)), (28.15, IDLE, dict(s=1.4), linear)))(0)
    for blur, o in ((10, .4 * (1 - wide)), (0, wide)):
        for name, share in (("dark", 1), ("day", max(room * 2 - 1, 0)), ("lamp", max(1 - abs(room - .5) / .4, 0)), ("light", LIFT * drawn(level))):
            put(render("desk-" + name, blur), desk, 0, 0, 1920, 1080, o * share, add=True)
    front = view(0)
    alone = go(t, 0, (24.8, 25.3, 1, soft), (27.5, 28.0, 0, soft))  # The rest of the window leaves the curve.
    left, top, w, h = (2 * v for v in CARD_BOX); left += WINDOW[0]; top += WINDOW[1]
    pill(front, left - 130, top - 70, w + 260, h + 250, 220, (0, 0, 0), .9 * alone, 240)
    put(ui("window-plate"), front, WINDOW[0] - 120, WINDOW[1] - 120, 1640, 1304, 1 - alone)
    whole = lambda name, o=1.0: put(pane(name), front, *WINDOW, 1400, 1064, o)
    piece = lambda name, box, o: part(pane(name), front, *WINDOW, SIZE, box, o, 2)
    if t < FOLLOW: whole("manual")
    elif t < DRAG:
        whole(filmed("follow", t - FOLLOW)); piece("manual", (572, 55, 100, 28), 1 - clamp((t - FOLLOW) / .14))
        whole("near", clamp((t - DRAG + .3) / .12))
    elif t < DRAG_END + .05:
        whole(f"drag-{round(dragged * 50)}"); whole("light-125", clamp((t - DRAG_END - .01) / .04))
        piece("near", (500, 55, 74, 28), 1 - clamp((t - DRAG - .1) / .2))  # Reset comes in.
    elif t < TO_AUTOMATION: 
        now = f"light-{round((1 - room) * 250)}"; whole(now, 1 - alone)
        if alone: put(card(now), front, left, top, w, h)
    elif t < TIMES: whole(filmed("page", t - TO_AUTOMATION))
    elif t < SHIFT: whole(filmed("hours", t - TIMES))
    else: whole(filmed("night", t - SHIFT) if t < SCROLL else f"scroll-{round(60 * go(t, 0, (SCROLL, SCROLL + .7, 1, both)))}")
    up = 2 * 44 * go(t, 0, (SCROLL, SCROLL + .7, 1, both)) / 2
    for top, c in ((75, TIMES), (155, SHIFT)):
        if t > c and top - up > 33: switch(front, 603, top - up, out(clamp((t - c) / .3)))
    if t > PICK: whole("picked", clamp((t - PICK - .06) / .08))
    if t > SCROLL: piece("scroll-60", (144, 0, 556, 32), 1)
    # The symbol in the sidebar hops when it is chosen.
    chosen = 1 if t >= TO_AUTOMATION else 0; age = t - TO_AUTOMATION
    hop = math.sin(clamp(age / .22) * math.pi) * 5 + math.sin(clamp((age - .22) / .16) * math.pi) * 1.6 if chosen else 0
    put(ui(f"symbol-{chosen}"), front, *at(16, 42 + 32 * chosen - hop), 52, 64, 1 - alone)
    stops = [(22.0, 22.7, at(621, 70)), (23.1, 23.7, at(423, 255 - 146 * .3 + 1)), (24.95, 25.7, at(560, 440)), (27.4, 28.1, at(74, 92)), (28.35, 29.0, at(627, 87)), (29.25, 29.62, at(627, 167)), (30.2, 31.0, at(540, 350)), (31.0, 31.42, at(572, 414)), (MENU + .24, PICK - .12, at(566, 463)), (PICK + .5, PICK + 1.3, at(604, 476))]
    x = go(t, 1500, *[(a, b, p[0]) for a, b, p in stops[:2]]); y = go(t, 980, *[(a, b, p[1], soft) for a, b, p in stops[:2]])
    if t > DRAG: y = stop(.3 + .14 * dragged) + 2
    x = go(t, x, *[(a, b, p[0]) for a, b, p in stops[2:]]); y = go(t, y, *[(a, b, p[1], soft) for a, b, p in stops[2:]])
    # The menu opens over its button, with the choice made before on top of it, and closes after one more blink, as they do.
    o = clamp((t - MENU - .02) / .07) * (1 - clamp((t - PICK - .12) / .16))
    if o:
        grow = .96 + .04 * out(clamp((t - MENU - .02) / .25)); left, top = at(489.3, 394.3); cx, cy = at(577, 412)
        place = lambda x, y, w, h: (cx + (x - cx) * grow, cy + (y - cy) * grow, w * grow, h * grow)
        row = int(clamp((y / 2 - WINDOW[1] / 2 - 399.3) / 24, 0, 2)) + 1
        if PICK + .03 < t < PICK + .08: row = 0
        put(ui("menu-plate"), view(8), *place(left - 120, top - 120, 278 + 240, 164 + 240), o)
        put(ui(f"menu-{row}"), view(8), *place(left, top, 278, 164), o)
    press = max(clicks(t, [FOLLOW, TO_AUTOMATION, TIMES, SHIFT, MENU, PICK]), .9 * clamp((t - DRAG + .1) / .08) * (1 - clamp((t - DRAG_END) / .1)))
    pointer(view(24), x, y, press)
    shade(.62, go(t, 0, (24.9, 25.4, 1, soft), (27.4, 27.7, 0, soft), (28.5, 28.9, 1, soft)))
    title("follow", t, 25.1, 27.5, 88, 896)
    title("schedule", t, 28.75, 30.2, 88, 896)
    title("exceptions", t, 30.5, IDLE - .3, 88, 896)

def shot_idle(t):
    view = camera(**path(t, dict(x=960, y=540, s=1.02), (IDLE, END, dict(s=1.09, x=985), linear)))(0)
    box = (-420, -40, 2987, 1120)
    light = go(t, .8, (DARK, DARK + .75, 0, soft))
    put(render("side-dark"), view, *box, .8 * go(t, 1, (DARK + .5, END - .1, .35, soft)), add=True)
    put(render("side-light"), view, *box, light, add=True)
    shade(.6)
    title("idle", t, IDLE + .2, END - .3, 88, 880)

def shot_end(t):
    sparks(t - END + 5, 34, strength=go(t, 0, (END, END + 1.2, 1, soft)))
    s = 1 + .022 * (t - END) / 5
    view = camera(s=s)(0)
    e = out(clamp((t - END - .15) / 1.0)); size = 250 * (.86 + .14 * e)
    put(icon, view, 960 - size / 2, 330 - size / 2 + 40 * (1 - e), size, size, clamp((t - END - .15) / .35))
    for name, start, y in (("name", NAME - .15, 448), ("slogan", SLOGAN - .1, 632), ("url", LINK, 780), ("free", LINK + .12, 838)):
        title(name, t, start, 99, 960, y, center=True, scale=1.2 if y > 700 else 1)

SHOTS = [(GLIDE, shot_glide), (DESK, shot_desk), (KEYS, shot_keys), (SETTINGS, shot_settings), (IDLE, shot_idle), (END, shot_end)]

middle = 0.0
def frame(t):
    global calls, middle
    middle = t
    begin = [s for s in SHOTS if s[0] <= t + 1e-6][-1]
    end = min([s[0] for s in SHOTS if s[0] > begin[0]] + [DURATION])
    lists = []
    for i in range(MOMENTS):
        # The shutter never looks past a cut.
        calls = []; begin[1](clamp(t + ((i + .5) / MOMENTS - .5) * SHUTTER / FPS, begin[0], end - 1e-4)); lists.append(calls)
    if all(one == lists[0] for one in lists[1:]): lists = lists[:1]
    sum_.use(); gl.clear(0, 0, 0, 0)
    for calls in lists:
        flush()
        sum_.use(); gl.blend_func = (moderngl.ONE, moderngl.ONE); moment.color_attachments[0].use(0)
        gather["share"].value = 1 / len(lists); passes[0].render(moderngl.TRIANGLE_STRIP)
    final.use(); gl.blend_func = (moderngl.ONE, moderngl.ZERO); sum_.color_attachments[0].use(0)
    finish["seed"].value = (t * 7.13) % 1; finish["fade"].value = go(t, 1, (DURATION - .5, DURATION - .02, 0, soft))
    passes[1].render(moderngl.TRIANGLE_STRIP)
    return final.read(components=3, alignment=1)

if args.at:
    stills = [np.frombuffer(frame(float(t)), "u1").reshape(H, W, 3)[..., ::-1] for t in args.at.split(",")]
    n = 1 if len(stills) == 1 else 2 if len(stills) <= 6 else 3
    stills += [np.zeros_like(stills[0])] * (-len(stills) % n)
    cv2.imwrite(args.output, np.vstack([np.hstack(stills[i:i + n]) for i in range(0, len(stills), n)]))
else:
    first, last = (float(v) for v in args.span.split("-")) if args.span else (0, DURATION)
    pipe = subprocess.Popen(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-",
        "-vf", "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p,setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709", "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709",
        "-c:v", "libx264", "-preset", "fast", "-crf", "12", args.output], stdin=subprocess.PIPE)
    for i in range(round(first * FPS), round(last * FPS)):
        pipe.stdin.write(frame(i / FPS))
        if i % 120 == 0: print(f"{i / FPS:.0f} s", flush=True)
    pipe.stdin.close(); sys.exit(pipe.wait())
