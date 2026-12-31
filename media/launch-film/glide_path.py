"""The camera of the opening move, in millimetres, for both Blender and film.py."""
FRAMES = 288
LENS, WIDER = 50, 44  # What the film shows, and what is rendered, so that there is something past the edges.
ease = lambda t: t * t * (3 - 2 * t)
mix = lambda a, b, t: tuple(x + (y - x) * t for x, y in zip(a, b))
def at(frame):
    """Where the camera is, what it looks at and what is in focus."""
    t = min(max(frame / (FRAMES - 1), 0), 1)
    e = .45 * t + .55 * ease(t)
    return mix((206, -46, 29), (112, -58, 50), e), mix((170, 36, -2), (124, 46, -4), e), mix((180, 32, 0), (120, 52, 0), e)
