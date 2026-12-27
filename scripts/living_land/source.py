"""The living land's source art, in `source/` beside this file.

`sheets/*.webp` are the painted sheets. `walks.webp` holds every walker's loop, one frame a cell, and
`walks.json` says whose frames they are, their size and how they step.
"""
import json
import math
import os

from PIL import Image

SOURCE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "source/")
CELL = 192                                                # a walk frame's cell; the frame sits in its top left
COLS = 16
QUALITY = 95


def sheet(name, mode="RGBA"):
    return Image.open(f"{SOURCE}sheets/{name}.webp").convert(mode)


def load_walks():
    strip = Image.open(SOURCE + "walks.webp").convert("RGBA")
    walks = json.load(open(SOURCE + "walks.json"))
    first = 0
    for w in walks.values():
        (width, height), count = w.pop("size"), w.pop("count")
        cells = [(i % COLS * CELL, i // COLS * CELL) for i in range(first, first + count)]
        w["frames"] = [strip.crop((x, y, x + width, y + height)) for x, y in cells]
        first += count
    return walks


def save_walks(walks):
    frames = [f for w in walks.values() for f in w["frames"]]
    strip = Image.new("RGBA", (COLS * CELL, math.ceil(len(frames) / COLS) * CELL))
    for i, f in enumerate(frames):
        strip.paste(f, (i % COLS * CELL, i // COLS * CELL))
    strip.save(SOURCE + "walks.webp", quality=QUALITY, method=6)
    meta = {n: {**{k: float(w[k]) for k in ("stride", "k", "ax", "ay")}, "size": w["frames"][0].size, "count": len(w["frames"])}
            for n, w in walks.items()}
    json.dump(meta, open(SOURCE + "walks.json", "w"), indent=1)
