"""Renders each view of the keyboard twice: the machine in a dark room, and its backlight alone.

On the desk, there are also the daylight and a lamp, each alone. Added together in any proportion, they show the keyboard at any brightness. Run through `render.sh`:
blender -b -P keyboard.py -- <folder with keys.json and legends.png> <scale> <samples> [views...]
"""

import json
import math
import sys
from pathlib import Path

import bmesh
import bpy
from bpy_extras.object_utils import world_to_camera_view
from mathutils import Quaternion, Vector

folder, scale, samples, *chosen = sys.argv[sys.argv.index("--") + 1:]
folder = Path(folder)
layout = json.loads((folder / "keys.json").read_text())

# Millimetres. x runs right, y away from the user, z up from the deck's surface.
MM_X, MM_Y = 19.05 / layout["unit"], 18.8 / layout["unit"]
WIDTH, DEPTH = layout["columns"] * layout["unit"] * MM_X, 6 * layout["unit"] * MM_Y
CAP_TOP, CAP_BOTTOM = 0.3, -1.1
# A black web fills the space between the keys, each in its own opening.
WEB_TOP, WEB_BOTTOM = -0.6, -1.2
FLOOR = -2.4
SLIT = 0.36
# How far the black goes on around the outer keys' share of the layout.
MARGIN = 1.9
# The caps' sides as (inset, height) from the bottom: nearly upright, with a small round edge.
SIDES = [(0, CAP_BOTTOM), (0, -0.1), (0.03, 0.06), (0.1, 0.18), (0.2, 0.26), (0.34, CAP_TOP)]
# How much lower the middle of a cap is, for the fingertip.
DISH = 0.3
# How much of the light below a cap gets out through its legend.
TRANSMISSION = 0.0092
# How far a key goes down, and in how many pictures.
TRAVEL, STEPS = 1.0, 5
DECK_WIDTH, DECK_DEPTH = 312.6, 221.2
# The speaker holes on each side: columns and rows, the distances between two of them and their radius.
HOLES, PITCH, HOLE_RADIUS = (15, 114), (0.935, 0.945), 0.22

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene


# Points on each corner of an outline, and on the straight side after it.
CORNER, STRAIGHT = 17, 11


def outline(x, y, w, h, radii):
    """Counterclockwise from the near right corner. `radii` are those of the near and of the far corners."""
    points = []
    near, far = radii
    for cx, cy, r, start in (
        (x + w - near, y + near, near, -90), (x + w - far, y + h - far, far, 0),
        (x + far, y + h - far, far, 90), (x + near, y + near, near, 180),
    ):
        for i in range(CORNER):
            a = math.radians(start + 90 * i / (CORNER - 1))
            points.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    # Without points along the sides, a dished top would fold where its corners meet.
    whole = []
    for i, point in enumerate(points):
        whole.append(point)
        if i % CORNER == CORNER - 1:
            end = points[(i + 1) % len(points)]
            whole += [tuple(a + (b - a) * step / (STRAIGHT + 1) for a, b in zip(point, end)) for step in range(1, STRAIGHT + 1)]
    return whole


def slab(name, rect, radius, bottom, top, material=None, bevel=0.0, sides=None, is_open=False):
    """A plate with round corners, whose upper edge is rounded off by `bevel` or shaped by `sides`."""
    x, y, w, h = rect
    near, far = radius if isinstance(radius, tuple) else (radius, radius)
    rings = sides or [(0, bottom)]
    if not sides:
        for i in range(6 if bevel else 1):
            a = math.radians(18 * i)
            rings.append((bevel * (1 - math.cos(a)), top - bevel * (1 - math.sin(a))))
    vertices = [
        (px, py, z)
        for inset, z in rings
        for px, py in outline(x + inset, y + inset, w - 2 * inset, h - 2 * inset, (max(near - inset, 0.02), max(far - inset, 0.02)))
    ]
    n = len(vertices) // len(rings)
    faces = [
        (ring * n + i, ring * n + (i + 1) % n, (ring + 1) * n + (i + 1) % n, (ring + 1) * n + i)
        for ring in range(len(rings) - 1)
        for i in range(n)
    ]
    if not is_open:
        faces += [tuple(range(n))[::-1], tuple(range(len(vertices) - n, len(vertices)))]
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], faces)
    for polygon in mesh.polygons:
        polygon.use_smooth = len(polygon.vertices) == 4
    if material:
        mesh.materials.append(material)
    thing = bpy.data.objects.new(name, mesh)
    scene.collection.objects.link(thing)
    return thing


def cap(name, rect, radii, material):
    """A key whose top is a shallow dish."""
    x, y, w, h = rect
    thing = slab(name, rect, radii, 0, 0, material, sides=SIDES, is_open=True)
    n = 4 * (CORNER + STRAIGHT)
    edge = [v.co.copy() for v in thing.data.vertices][-n:]
    middle = Vector((x + w / 2, y + h / 2, CAP_TOP))
    mesh = bmesh.new()
    mesh.from_mesh(thing.data)
    mesh.verts.ensure_lookup_table()
    outer = mesh.verts[-n:]
    for step in range(1, 21):
        inner = []
        for point in edge:
            px, py, _ = point.lerp(middle, step / 20.5)
            u, v = 2 * (px - middle.x) / w, 2 * (py - middle.y) / h
            inner.append(mesh.verts.new((px, py, CAP_TOP - DISH * (1 - u ** 2) * (1 - v ** 2))))
        for i in range(n):
            mesh.faces.new((outer[i], outer[(i + 1) % n], inner[(i + 1) % n], inner[i]))
        outer = inner
    mesh.faces.new(outer)
    for face in mesh.faces:
        face.smooth = True
    mesh.to_mesh(thing.data)
    mesh.free()
    return thing


def cut(target, cutter):
    modifier = target.modifiers.new("cut", "BOOLEAN")
    modifier.object, modifier.solver = cutter, "EXACT"
    bpy.context.view_layer.objects.active = target
    bpy.ops.object.modifier_apply(modifier="cut")
    bpy.data.objects.remove(cutter)


class Surface:
    """A material with a fine grain, and helpers for adding to it."""

    def __init__(self, name, color, roughness, metallic=0.0, grain=0.0, size=0.1, shine=0.5):
        """`grain` is how deep the texture is, `size` how wide its bumps are, in millimetres."""
        self.material = bpy.data.materials.new(name)
        self.material.use_nodes = True
        self.nodes, self.links = self.material.node_tree.nodes, self.material.node_tree.links
        self.shader = self.nodes["Principled BSDF"]
        self.color = (*color, 1)
        self.shader.inputs["Base Color"].default_value = self.color
        self.shader.inputs["Roughness"].default_value = roughness
        self.shader.inputs["Metallic"].default_value = metallic
        self.shader.inputs["Specular IOR Level"].default_value = shine
        geometry = self.nodes.new("ShaderNodeNewGeometry")
        # Every object has its origin at 0, so these are the scene's coordinates, but they move with a pressed key.
        self.position = self.nodes.new("ShaderNodeTexCoord").outputs["Object"]
        self.normal = geometry.outputs["True Normal"]
        if grain:
            bump = self.nodes.new("ShaderNodeBump")
            bump.inputs["Distance"].default_value = grain
            self.links.new(self.noise(1 / size), bump.inputs["Height"])
            self.links.new(bump.outputs[0], self.shader.inputs["Normal"])

    def noise(self, scale):
        node = self.nodes.new("ShaderNodeTexNoise")
        node.inputs["Scale"].default_value = scale
        self.links.new(self.position, node.inputs["Vector"])
        return node.outputs[0]

    def math(self, operation, *values):
        node = self.nodes.new("ShaderNodeMath")
        node.operation = operation
        for i, value in enumerate(values):
            if isinstance(value, (int, float)):
                node.inputs[i].default_value = value
            else:
                self.links.new(value, node.inputs[i])
        return node.outputs[0]

    def split(self, vector):
        node = self.nodes.new("ShaderNodeSeparateXYZ")
        self.links.new(vector, node.inputs[0])
        return node.outputs

    def paint(self, where, color):
        node = self.nodes.new("ShaderNodeMix")
        node.data_type = "RGBA"
        self.links.new(where, node.inputs["Factor"])
        node.inputs[6].default_value, node.inputs[7].default_value = self.color, (*color, 1)
        self.links.new(node.outputs[2], self.shader.inputs["Base Color"])


def anodized(name, roughness, grain):
    """Aluminium blasted with fine beads, then dyed: metal under a thin clear layer of oxide."""
    s = Surface(name, (0.135, 0.133, 0.135), roughness, 1, grain, 0.09)
    s.shader.inputs["Coat Weight"].default_value = 0.25
    s.shader.inputs["Coat Roughness"].default_value = 0.38
    s.shader.inputs["Coat IOR"].default_value = 1.6
    return s


def aluminium():
    """Space black, with the speaker holes on both sides of the keyboard."""
    s = anodized("aluminium", 0.36, 0.02)
    x, y, _ = s.split(s.position)
    beside = s.math("ABSOLUTE", s.math("SUBTRACT", x, WIDTH / 2))
    inside, distance = [], []
    # Each hole is the nearest whole step from the first, which is the closest to the keys and to the user.
    for value, first, count, pitch in (
        (beside, WIDTH / 2 + 3.4, HOLES[0], PITCH[0]), (y, (DEPTH - (HOLES[1] - 1) * PITCH[1]) / 2, HOLES[1], PITCH[1]),
    ):
        place = s.math("DIVIDE", s.math("SUBTRACT", value, first), pitch)
        nearest = s.math("ROUND", place)
        inside += [s.math("GREATER_THAN", nearest, -0.5), s.math("LESS_THAN", nearest, count - 0.5)]
        distance.append(s.math("MULTIPLY", s.math("SUBTRACT", place, nearest), pitch))
    hole = s.math("LESS_THAN", s.math("ADD", *(s.math("MULTIPLY", d, d) for d in distance)), HOLE_RADIUS ** 2)
    for condition in inside:
        hole = s.math("MULTIPLY", hole, condition)
    # No metal, no oxide and no sheen: whatever light goes in stays there.
    s.paint(hole, (0.0005, 0.0005, 0.0005))
    metal = s.math("SUBTRACT", 1, hole)
    s.links.new(metal, s.shader.inputs["Metallic"])
    s.links.new(s.math("MULTIPLY", metal, 0.5), s.shader.inputs["Specular IOR Level"])
    s.links.new(s.math("MULTIPLY", metal, 0.25), s.shader.inputs["Coat Weight"])
    return s.material


def plastic():
    """The keycaps: clear plastic painted black, where the legends are gaps in the paint."""
    s = Surface("plastic", (0.0085, 0.0085, 0.009), 0.34, 0, 0.034, 0.12, 0.42)
    picture = s.nodes.new("ShaderNodeTexImage")
    picture.image = bpy.data.images.load(str(folder / "legends.png"))
    picture.image.colorspace_settings.name = "Non-Color"
    picture.extension = "CLIP"
    scaled = s.nodes.new("ShaderNodeVectorMath")
    scaled.operation = "DIVIDE"
    scaled.inputs[1].default_value = (WIDTH, DEPTH, 1)
    s.links.new(s.position, scaled.inputs[0])
    s.links.new(scaled.outputs[0], picture.inputs["Vector"])
    # Only the top face carries the legend, not the sides below it.
    ink = s.math("MULTIPLY", picture.outputs[0], s.math("GREATER_THAN", s.split(s.normal)[2], 0.97))
    # Through the gaps comes whatever light there is below the cap.
    window = s.nodes.new("ShaderNodeBsdfTranslucent")
    window.inputs["Color"].default_value = (*[TRANSMISSION * c for c in (0.94, 0.97, 1)], 1)
    both = s.nodes.new("ShaderNodeMixShader")
    s.links.new(ink, both.inputs[0])
    s.links.new(s.shader.outputs[0], both.inputs[1])
    # Without light from below, the gaps are a pale grey with the same sheen as the paint.
    s.paint(ink, (0.42, 0.42, 0.42))
    pale = s.nodes.new("ShaderNodeAddShader")
    s.links.new(window.outputs[0], pale.inputs[0])
    s.links.new(s.shader.outputs[0], pale.inputs[1])
    s.links.new(pale.outputs[0], both.inputs[2])
    s.links.new(both.outputs[0], s.nodes["Material Output"].inputs["Surface"])
    return s.material


lamp_material = bpy.data.materials.new("lamp")
lamp_material.use_nodes = True
lamp_material.node_tree.nodes.clear()
emission = lamp_material.node_tree.nodes.new("ShaderNodeEmission")
emission.inputs["Color"].default_value = (0.8, 0.9, 1, 1)
# No two LEDs are equally bright.
info = lamp_material.node_tree.nodes.new("ShaderNodeObjectInfo")
strength = lamp_material.node_tree.nodes.new("ShaderNodeMapRange")
strength.inputs["To Min"].default_value, strength.inputs["To Max"].default_value = 72, 94
lamp_material.node_tree.links.new(info.outputs["Random"], strength.inputs["Value"])
lamp_material.node_tree.links.new(strength.outputs[0], emission.inputs["Strength"])
lamp_material.node_tree.links.new(emission.outputs[0], lamp_material.node_tree.nodes.new("ShaderNodeOutputMaterial").inputs[0])

# Its edge is barely rounded: a wider curve reflects only the dark, and the metal seems to end before it.
deck = slab("deck", ((WIDTH - DECK_WIDTH) / 2, DEPTH + MARGIN + 15 - DECK_DEPTH, DECK_WIDTH, DECK_DEPTH), 11, -9, 0, aluminium(), 0.2)
black = Surface("black", (0.006, 0.006, 0.0065), 0.46, 0, 0.03, 0.11, 0.25).material
# The middle of the far edge makes room for the hinge.
back = DEPTH + MARGIN + 15
cut(deck, slab("hinge", (WIDTH / 2 - 119.5, back - 4, 239, 10), 0.3, -12, 3))
hollow = (-MARGIN, -MARGIN, WIDTH + 2 * MARGIN, DEPTH + 2 * MARGIN)
cut(deck, slab("hollow", hollow, 4, FLOOR, 3))
slab("floor", hollow, 4, FLOOR - 0.4, FLOOR + 0.01, black)
web = slab("web", hollow, 4, WEB_BOTTOM, WEB_TOP, black)
# The black curves up from the web to the aluminium. A straight slope would catch the light as a band of its own.
RIM, RIM_STEPS = 1.6, 24
curve = [step / RIM_STEPS for step in range(RIM_STEPS + 1)]
slab("rim", hollow, 4, 0, 0, black, sides=[(RIM * t, WEB_TOP - 0.004 + (-0.03 - WEB_TOP) * (1 - t) ** 3.2) for t in curve], is_open=True)
x, y, w, h = pad = (WIDTH / 2 - 65, -MARGIN - 3.8 - 81, 130, 81)
cut(deck, slab("pad hole", pad, 5, -1, 3))
slab("pad gap", pad, 5, -1.2, -0.9, Surface("gap", (0.001, 0.001, 0.001), 0.9).material)
slab("pad", (x + 0.22, y + 0.22, w - 0.44, h - 0.44), 4.8, -0.95, -0.02, anodized("pad", 0.33, 0.004).material, 0.12)

caps = plastic()
lamps = []
movable = {}
for index, key in enumerate(layout["keys"]):
    w, h = key["w"] * MM_X, key["h"] * MM_Y
    x, y = key["x"] * MM_X, DEPTH - key["y"] * MM_Y - h
    far, near = (r * MM_X for r in key["radii"])
    if key["isSensor"]:
        # Touch ID is flat, with a round sensor set a hair lower: only its edge catches the light.
        sensor = slab("sensor", (x, y, w, h), (near, far), 0, 0, caps, sides=SIDES)
        cx, cy = x + w / 2, y + h / 2
        cut(sensor, slab("recess", (cx - 5, cy - 5, 10, 10), 4.99, 0, 0, sides=[(0.14, CAP_TOP - 0.05), (0, CAP_TOP + 0.001), (0, CAP_TOP + 1)]))
    else:
        movable[key.get("name")] = cap(f"key {index}", (x, y, w, h), (near, far), caps)
    cut(web, slab("opening", (x - SLIT, y - SLIT, w + 2 * SLIT, h + 2 * SLIT), (near + SLIT, far + SLIT), -3, 1))
    if key["isHome"]:
        slab("bar", (x + w / 2 - 1.8, y + 15 * MM_Y, 3.6, 0.8), 0.39, 0, CAP_TOP + 0.12, caps, 0.16)
    if key["isSensor"]:
        continue
    # The light sits under the middle of the cap: legends near its edges get less, and through the slit
    # only comes what bounces around below.
    inset = min(2.3, 0.2 * h)
    lamps.append(slab(f"lamp {index}", (x + inset, y + inset, w - 2 * inset, h - 2 * inset), 0.8, FLOOR + 0.1, FLOOR + 0.4, lamp_material))


def aim(thing, target):
    thing.rotation_euler = (Vector(target) - thing.location).to_track_quat("-Z", "Y").to_euler()


def area(name, location, size, power, color):
    light = bpy.data.lights.new(name, "AREA")
    light.shape, light.size, light.size_y, light.energy, light.color = "RECTANGLE", *size, power, color
    thing = bpy.data.objects.new(name, light)
    thing.location = location
    scene.collection.objects.link(thing)
    aim(thing, (WIDTH / 2, DEPTH / 2, 0))
    return thing


# A faint screen behind the keyboard, a trace of light from the left, and a dim ceiling for the aluminium to reflect.
room = [
    area("screen", (WIDTH / 2, DEPTH + 150, 120), (300, 110), 1.3e5, (0.9, 0.94, 1)),
    area("left", (-330, 40, 210), (120, 260), 1.0e5, (1, 0.96, 0.92)),
    area("ceiling", (WIDTH / 2, 330, 520), (620, 260), 1.7e5, (0.95, 0.97, 1)),
]

# What is only in the view of the desk: the sun through a window, the sky beside it, and a lamp.
SUN = Vector((-1, -0.12, 0.95)).normalized()
# The window's panes, as they fall on the desk: how many, their size and the bars between them, in millimetres.
PANES, PANE, BAR = (2, 3), (150, 118), 15


def window():
    """Everything around the panes, across the sun's way to the machine. Only its shadow is ever seen."""
    (columns, rows), (w, h) = PANES, PANE
    wide, high = columns * (w + BAR) + BAR, rows * (h + BAR) + BAR
    far = 2500
    rects = [(-far, -far, 2 * far, far - high / 2), (-far, high / 2, 2 * far, far), (-far, -high / 2, far - wide / 2, high), (wide / 2, -high / 2, far, high)]
    rects += [(-wide / 2 + i * (w + BAR), -high / 2, BAR, high) for i in range(columns + 1)]
    rects += [(-wide / 2, -high / 2 + i * (h + BAR), wide, BAR) for i in range(rows + 1)]
    mesh = bpy.data.meshes.new("window")
    mesh.from_pydata(
        [(px, py, 0) for x, y, w, h in rects for px, py in ((x, y), (x + w, y), (x + w, y + h), (x, y + h))], [],
        [tuple(range(4 * i, 4 * i + 4)) for i in range(len(rects))],
    )
    mesh.materials.append(black)
    thing = bpy.data.objects.new("window", mesh)
    scene.collection.objects.link(thing)
    thing.location = Vector(WINDOW_AT) + SUN * 900
    thing.rotation_euler = SUN.to_track_quat("Z", "Y").to_euler()
    for kind in ("camera", "diffuse", "glossy", "transmission"):
        setattr(thing, f"visible_{kind}", False)
    return thing


def screen():
    """The open lid with its dark display, turned around the hinge."""
    lean = math.radians(112)
    parts = [
        slab("lid", ((WIDTH - DECK_WIDTH) / 2, 0, DECK_WIDTH, DECK_DEPTH - 4), (3, 11), -4.5, 0, anodized("lid", 0.36, 0.02).material, 0.3),
        slab("glass", ((WIDTH - DECK_WIDTH) / 2 + 1, 1, DECK_WIDTH - 2, DECK_DEPTH - 6), (2, 10), 0, 0.3, Surface("glass", (0.002, 0.002, 0.002), 0.06).material, 0.1),
        slab("hinge bar", (WIDTH / 2 - 119, -3.5, 238, 5), 1, -4.5, -0.5, black, 0.5),
    ]
    for part in parts:
        part.location = (0, back - 1, 1.5)
        part.rotation_euler = (math.pi - lean, 0, 0)
    return parts


# Where the middle of the window's light falls.
WINDOW_AT = (125, -5, 0)
sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN"))
sun.data.energy, sun.data.angle, sun.data.color = 12, math.radians(0.9), (1, 0.93, 0.84)
sun.rotation_euler = SUN.to_track_quat("Z", "Y").to_euler()
scene.collection.objects.link(sun)
day = [sun, area("sky", (-460, 30, 400), (420, 420), 2e6, (0.72, 0.85, 1))]
lamp = [area("bulb", (-190, 110, 290), (90, 90), 1.15e6, (1, 0.62, 0.3))]
desk = slab("desk", (-3000, -3000, 6000, 6000), 1, -40, -10.5, Surface("desk", (0.05, 0.046, 0.043), 0.55, 0, 0.05, 0.5, 0.3).material)
around = [desk, window(), *screen()]

scene.world = bpy.data.worlds.new("dark")
scene.world.use_nodes = True
scene.world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0

camera = bpy.data.objects.new("camera", bpy.data.cameras.new("camera"))
scene.collection.objects.link(camera)
scene.camera = camera
camera.data.clip_end = 5000

# `room` is the strength of the light in the room.
VIEWS = {
    # Above and in front of it, like someone sitting at it, but closer for more perspective.
    "hero": dict(at=(WIDTH / 2, -138, 322), to=(WIDTH / 2, 37, 0), lens=37.5, shift=(0, -0.03), size=(3840, 1843), room=1.25),
    # The brightness keys, close up, with room for words to their right.
    "keys": dict(at=(47, 24, 88), to=(50.5, 90, 0), lens=39, shift=(0.15, 0), size=(3840, 1800), room=1.9, focus=(50, 101, 0), aperture=5.6),
    # Along the rows, from beside it.
    "side": dict(at=(-52, 22, 33), to=(120, 60, -4), lens=46, size=(3840, 1440), room=3.4, focus=(62, 46, 0), aperture=2.6),
    # On a desk, at an angle, with room for the settings to its right.
    "desk": dict(at=(150, -165, 440), to=(165, 2, 0), roll=-15, lens=32, shift=(0.13, 0), size=(3840, 2160), room=1.1),
}

scene.render.engine = "CYCLES"
cycles = bpy.context.preferences.addons["cycles"].preferences
cycles.compute_device_type = "METAL"
cycles.get_devices()
for device in cycles.devices:
    device.use = True
scene.cycles.device = "GPU"
scene.cycles.use_denoising = True
# It gives up on dark pixels before the little light that gets there is found.
scene.cycles.use_adaptive_sampling = False
scene.cycles.max_bounces = 10
scene.cycles.sample_clamp_indirect = 8
scene.view_settings.view_transform = "Standard"
# Grain, or the dark gradients show bands.
scene.render.dither_intensity = 2

room_power = [light.data.energy for light in room]


def place(view):
    camera.location = view["at"]
    aim(camera, view["to"])
    camera.rotation_euler = (camera.rotation_euler.to_quaternion() @ Quaternion((0, 0, 1), math.radians(view.get("roll", 0)))).to_euler()
    camera.data.lens = view["lens"]
    camera.data.shift_x, camera.data.shift_y = view.get("shift", (0, 0))
    camera.data.dof.use_dof = "focus" in view
    # Blur needs more samples to come out smooth.
    scene.cycles.samples = int(samples) * (4 if "focus" in view else 1)
    if "focus" in view:
        camera.data.dof.focus_distance = (Vector(view["focus"]) - Vector(view["at"])).length
        # Blender counts the aperture in metres of a scene that is in millimetres here.
        camera.data.dof.aperture_fstop = view["aperture"] / 1000
    scene.render.resolution_x, scene.render.resolution_y = (int(side * float(scale)) for side in view["size"])
    for light, power in zip(room, room_power):
        light.data.energy = power * view["room"]
    bpy.context.view_layer.update()


def corners(key):
    """Where a key is in the picture, as shares of its width and height from the top left."""
    left, right = (x * MM_X for x in (key["x"], key["x"] + key["w"]))
    top, bottom = (DEPTH - y * MM_Y for y in (key["y"], key["y"] + key["h"]))
    points = (world_to_camera_view(scene, camera, Vector((x, y, CAP_TOP))) for x, y in ((left, top), (right, top), (right, bottom), (left, bottom)))
    return [[round(p.x, 4), round(1 - p.y, 4)] for p in points]


def surroundings(points):
    """The part of the picture that changes with a key: left, top, width and height as shares of it."""
    shares = []
    for values, size in zip(zip(*points), VIEWS["keys"]["size"]):
        # In whole pixels at each of the widths in `encode.ts`.
        low, high = (3 * round((edge * size) / 3) for edge in (min(values) - 0.026, max(values) + 0.026))
        shares.append((low / size, (high - low) / size))
    (left, width), (top, height) = shares
    return [left, top, width, height]


def shoot(name):
    sources = {"dark": room, "light": lamps, **({"day": day, "lamp": lamp} if name == "desk" else {})}
    for thing in around:
        thing.hide_render = name != "desk"
    for layer, chosen_lights in sources.items():
        for light in (*room, *lamps, *day, *lamp):
            light.hide_render = light not in chosen_lights
        scene.render.filepath = str(folder / f"{name}-{layer}.png")
        bpy.ops.render.render(write_still=True)


for name in chosen or VIEWS:
    place(VIEWS[name])
    shoot(name)
    if name != "keys":
        continue
    places = {}
    for key in layout["keys"]:
        if key.get("name") not in ("F1", "F2"):
            continue
        shape = corners(key)
        places[key["name"]] = {"shape": shape, "area": surroundings(shape)}
        left, top, width, height = places[key["name"]]["area"]
        scene.render.use_border = True
        scene.render.border_min_x, scene.render.border_max_x = left, left + width
        scene.render.border_min_y, scene.render.border_max_y = 1 - top - height, 1 - top
        for step in range(1, STEPS + 1):
            movable[key["name"]].location.z = -TRAVEL * step / STEPS
            shoot(f"keys-{key['name']}-{step}")
        movable[key["name"]].location.z = 0
        scene.render.use_border = False
    (folder / "places.json").write_text(json.dumps({"steps": STEPS, "keys": places}, indent=2) + "\n")
