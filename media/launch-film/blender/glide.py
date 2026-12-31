"""The opening move: low over the keys, from right to left. Reuses the landing page's keyboard, so the two cannot drift.
blender -b -P glide.py -- <model folder> <output folder> <first> <last> <step> [scale] [samples]
Everything is sharp: film.py adds the lens blur, because blur made of a few random samples changes shape from frame to
frame. Render every frame: the gaps are deeper than the keys, so pictures made up from their neighbors wobble. Frames that
exist are kept. The room and the backlight are apart, so the light can change in the edit."""
import sys, time
from pathlib import Path
model, output, first, last, step, scale, samples = (sys.argv[sys.argv.index("--") + 1:] + ["1.5", "128"])[:7]
here = Path(__file__).resolve()
sys.path.insert(0, str(here.parents[1]))
import glide_path
source = here.parents[3] / "apps/marketing/render/keyboard.py"
sys.argv = ["--", model, scale, samples]
exec(compile(source.read_text().split("\ndef corners(key)")[0], str(source), "exec"))

scene.render.use_persistent_data = True
scene.cycles.denoising_use_gpu = True
scene.cycles.max_bounces = 6
scene.render.image_settings.file_format = "OPEN_EXR"
scene.render.image_settings.color_mode = "RGB"
scene.render.image_settings.color_depth = "16"
for frame in range(int(first), int(last) + 1, int(step)):
    at, to, _ = glide_path.at(frame)
    place(dict(at=at, to=to, lens=glide_path.WIDER, size=(1920, 1080), room=2.2))
    for layer, is_lit in (("dark", False), ("light", True)):
        if not is_lit and frame % 2: continue  # The room is so even that half as many do.
        if Path(f"{output}/{layer}-{frame:04d}.exr").exists(): continue
        for light in room: light.hide_render = is_lit
        for lamp in lamps: lamp.hide_render = not is_lit
        scene.render.filepath = f"{output}/{layer}-{frame:04d}.exr"
        # The light has the harder paths; the room converges with half as many.
        scene.cycles.samples = int(samples) if is_lit else int(samples) // 2
        scene.cycles.seed = frame
        began = time.time()
        bpy.ops.render.render(write_still=True)
        print("TIME", frame, layer, round(time.time() - began, 2), flush=True)
