"""Pack the living land's painted sheets, walk loops and ground patches into the two textures the game loads.

    python3 scripts/living_land/build_atlas.py <source dir>       (after cut_walks.py and turn_poses.py)

Writes `clients/godot_thin_client/assets/living_land/{atlas.webp,ground.webp,atlas.json}`. The native extension
compiles `atlas.json` in, so rebuild it (`cargo xtask godot-build`) and re-import after running this.
"""
import json
import math
import os
import pickle
import sys

import numpy as np
from PIL import Image, ImageEnhance, ImageFilter

SRC = sys.argv[1].rstrip("/") + "/"
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../clients/godot_thin_client/assets/living_land/")
# sheet -> the name of each of its 4 x 4 cells; "-" is painted but not used by the game
SHEETS = {
    "plants": "emmer grass reeds rice tuber berry hazel pulses tobacco flax sunflower hay shells fungi gourd -",
    "timber": "oak trees conifer - deadfall stumps coppice logs pebbles outcrop boulders - quarry blocks rubble -",
    "fauna": "boar boar2 aurochs aurochs2 deer deer2 horse horse2 - - grouse grouse2 wolf wolf2 - -",
    "works": "hut tent longhouse - - granary - - - - - - - - rack firepit",
    "people": "gather - - - - - herder - fence fence2 fence_end sheaves apple - monument -",
    "extra": "stalk throw haystack emmerwild ridge mossrock slabs knoll birch gnarled conifers saplings hen cock house townhouse",
    "plants2": "cotton tea greens kelp cloudberry herbs lichen palm grape fig chestnut mesquite seakale fish gather2 hoe",
    "herd1": "mammoth mammoth2 - - reindeer reindeer2 - - elk elk2 - - runner runner2 - -",
    "herd2": "marsh marsh2 - - goat goat2 - - sheep sheep2 - - gazelle gazelle2 - -",
    "herd3": "ibex ibex2 - - rabbit rabbit2 - - hare hare2 - - seal seal2 - -",
    "places": "offerings great_peak verdant_basin - - - - - - - - - - - - -",
}
PEOPLE = set("stalk throw gather herder gather2 hoe".split())
BEASTS = {n for s in ("fauna", "herd1", "herd2", "herd3") for n in SHEETS[s].split()} | {"hen", "cock"}
DARK = ("boar", "aurochs", "wolf", "mammoth")            # dark coats are lifted a little so they read on dark grass
PAINT, DRAWN = 256, 192                                   # still sprites: worked at PAINT, stored at DRAWN
WALK_PAINT, WALK_DRAWN = 192, 128                         # walk frames likewise
COLS = 16
INK = (18, 14, 10, 0)
# The side of a pen that runs straight away from you: the hurdle's own end post, stood in a row down the edge.
END_POST, END_STEP, END_POSTS = (70, 255, 120, 450), 90, 10


def shrink(cell, size):
    a = np.array(cell).astype(float)
    a[..., :3] *= a[..., 3:] / 255
    c = np.array(Image.fromarray(a.clip(0, 255).astype(np.uint8), "RGBA").resize((size, size), Image.LANCZOS)).astype(float)
    c[..., :3] = np.where(c[..., 3:] > 0, c[..., :3] * 255 / np.maximum(c[..., 3:], 1), 0).clip(0, 255)
    return Image.fromarray(c.astype(np.uint8), "RGBA")


def lift(im, k):
    """A touch more light and contrast, so a figure separates from busy ground without a drawn outline."""
    rgb = ImageEnhance.Brightness(im.convert("RGB")).enhance(1.10 * k)
    rgb = ImageEnhance.Contrast(ImageEnhance.Color(rgb).enhance(1.12)).enhance(1.06).convert("RGBA")
    rgb.putalpha(im.getchannel("A"))
    return rgb


def on_ink(im, size, pad, halo):
    cell, mask = Image.new("RGBA", (size, size)), Image.new("L", (size, size))
    mask.paste(im.getchannel("A"), (pad, pad))
    ink = Image.new("RGBA", (size, size), INK)
    ink.putalpha(halo(mask))
    cell.alpha_composite(ink)
    cell.alpha_composite(im, (pad, pad))
    return cell


def figure_halo(mask):
    return mask.filter(ImageFilter.MaxFilter(9)).filter(ImageFilter.GaussianBlur(2.5)).point(lambda v: int(v * .8))


def scenery_halo(mask):
    return mask.filter(ImageFilter.GaussianBlur(3)).point(lambda v: min(110, int(v * .62)))


def walk_halo(mask):
    return mask.filter(ImageFilter.MaxFilter(7)).filter(ImageFilter.GaussianBlur(2)).point(lambda v: int(v * .8))


def fence_end():
    sheet = Image.open(SRC + "art/people.png").convert("RGBA")
    q, i = sheet.width // 4, SHEETS["people"].split().index("fence2")
    post = sheet.crop((i % 4 * q, i // 4 * q, i % 4 * q + q, i // 4 * q + q)).crop(END_POST)
    row = Image.new("RGBA", (post.width, post.height + END_STEP * (END_POSTS - 1)))
    for k in range(END_POSTS):
        row.alpha_composite(post, (0, k * END_STEP))
    return row


def stills():
    cells, meta = [], {}
    for sheet, names in SHEETS.items():
        im = Image.open(SRC + f"art/{sheet}.png").convert("RGBA")
        q = im.width // 4
        for i, n in enumerate(names.split()):
            if n == "-":
                continue
            c = fence_end() if n == "fence_end" else im.crop((i % 4 * q, i // 4 * q, i % 4 * q + q, i // 4 * q + q))
            a = np.array(c)
            a[a[..., 3] < 10] = 0
            ys, xs = np.where(a[..., 3] > 40)
            c = Image.fromarray(a[ys.min():ys.max() + 1, xs.min():xs.max() + 1])
            s = (PAINT - 16) / max(c.size)
            c = c.resize((max(1, round(c.width * s)), max(1, round(c.height * s))), Image.LANCZOS)
            if n == "aurochs2":                            # painted a shade redder than its standing twin
                r, *rest = c.split()
                c = Image.merge("RGBA", [r.point(lambda v: int(v * .93)), *rest])
            c = lift(c, 1.14 if n.startswith(DARK) else 1.2 if n in PEOPLE else 1.0)
            cell = on_ink(c, PAINT, 8, figure_halo if n in PEOPLE or n in BEASTS else scenery_halo)
            meta[n] = {"i": len(cells), "w": round((c.width + 16) / PAINT, 4), "h": round((c.height + 16) / PAINT, 4)}
            cells.append(shrink(cell, DRAWN))
    y, x = np.mgrid[0:DRAWN, 0:DRAWN]                      # the soft disc: shadows, smoke, glow
    mid = (DRAWN - 1) / 2
    disc = np.full((DRAWN, DRAWN, 4), 255, np.uint8)
    disc[..., 3] = (np.clip(1 - np.hypot(x - mid, y - mid) / mid, 0, 1) ** 1.4 * 255).astype(np.uint8)
    meta["disc"] = {"i": len(cells), "w": 1, "h": 1}
    cells.append(Image.fromarray(disc))
    return cells, meta


def walks():
    loops = pickle.load(open(SRC + "walk/cut.pkl", "rb"))
    poses, widths = pickle.load(open(SRC + "walk/turn.pkl", "rb"))
    loops.update(poses)
    cells, meta = [], {}
    for n, w in loops.items():
        meta[n] = {"i": len(cells), "n": len(w["frames"]), **{k: w[k] for k in ("stride", "k", "ax", "ay")}}
        k = 1.14 if n.startswith(DARK) else 1.12 if n.startswith("porter") else 1.16 if n in ("chop", "dig") else 1.0
        cells += [shrink(on_ink(lift(f, k), WALK_PAINT, 6, walk_halo), WALK_DRAWN) for f in w["frames"]]
    return cells, meta, widths


PATCH = 512
PATCHES = "- gold plough garden pasture yard stonefloor chips -".split()     # the ground sheet's 3 x 3 cells
BRIGHT = {"plough": 1.35, "garden": 1.3, "pasture": .86, "meadow": .72, "gold": 1.0, "yard": 1.05, "stonefloor": .9, "chips": 1.1}
EDGE = {"yard": (.86, .35, .35), "chips": (.86, .4, .4), "stonefloor": (.86, .28, .35), "garden": (.92, .2, .26),
        "pasture": (.95, .2, .24), "meadow": (.86, .55, .5)}              # size, softness, raggedness; else a field's crisp edge
FIELD_EDGE = (.97, .13, .17)


def patches():
    sheet, rng = Image.open(SRC + "art/ground.png"), np.random.default_rng(4)
    q, out, meta = sheet.width // 3, [], {}

    def noise(step):
        n = rng.random((PATCH // step + 3,) * 2).astype(np.float32)
        return np.array(Image.fromarray((n * 255).astype(np.uint8)).resize((PATCH, PATCH), Image.BICUBIC)).astype(float) / 255 - .5
    y, x = (np.mgrid[0:PATCH, 0:PATCH] - PATCH / 2) / (PATCH / 2)
    hexd = np.maximum(abs(x), abs(x) * .5 + abs(y) * .866) / .866           # pointy-top hex distance, 1 on the edge
    for i, n in [(PATCHES.index(n), n) for n in PATCHES if n != "-"] + [(PATCHES.index("pasture"), "meadow")]:
        t = sheet.crop((i % 3 * q + 6, i // 3 * q + 6, i % 3 * q + q - 6, i // 3 * q + q - 6)).convert("RGB").resize((PATCH, PATCH), Image.LANCZOS)
        t = ImageEnhance.Brightness(t).enhance(BRIGHT[n])
        if n == "pasture":
            t = Image.blend(ImageEnhance.Color(t).enhance(.72), Image.new("RGB", t.size, (118, 104, 58)), .22)
        size, soft, rough = EDGE.get(n, FIELD_EDGE)
        mask = np.clip((size - (hexd + rough * (noise(64) + .6 * noise(24)))) / soft, 0, 1)
        a = np.array(t.convert("RGBA")).astype(float)
        if n in ("gold", "plough", "pasture"):
            a[..., :3] *= 1 - .26 * np.clip((hexd - .80) / .14, 0, 1)[..., None]
        a[..., 3] = mask * 255
        meta[n] = len(out)
        out.append(Image.fromarray(a.astype(np.uint8)))
    return out, meta


def grid(cells, cols, size, rows=None):
    im = Image.new("RGBA", (cols * size, (rows or math.ceil(len(cells) / cols)) * size))
    for i, c in enumerate(cells):
        im.paste(c, (i % cols * size, i // cols * size))
    return im


def main():
    still, sprites = stills()
    walk, loops, widths = walks()
    walk_cols = COLS * DRAWN // WALK_DRAWN
    top, under = grid(still, COLS, DRAWN), grid(walk, walk_cols, WALK_DRAWN)
    atlas = Image.new("RGBA", (top.width, (top.height + under.height + 3) // 4 * 4))      # block compression wants fours
    atlas.paste(top, (0, 0))
    atlas.paste(under, (0, top.height))
    atlas.save(OUT + "atlas.webp", quality=90, method=6)
    ground, patch_index = patches()
    grid(ground, 4, PATCH).save(OUT + "ground.webp", quality=88, method=6)
    meta = {"width": atlas.width, "height": atlas.height, "cell": DRAWN, "cols": COLS, "walk_top": top.height, "walk_cell": WALK_DRAWN,
            "walk_cols": walk_cols, "patch_cols": 4, "patch_rows": math.ceil(len(ground) / 4), "sprites": sprites, "walks": loops,
            "turn_widths": widths, "patches": patch_index}
    json.dump(meta, open(OUT + "atlas.json", "w"), indent=1)
    print(atlas.size, len(still), "sprites", len(walk), "walk frames", {f: os.path.getsize(OUT + f) // 1024 for f in os.listdir(OUT)})


if __name__ == "__main__":
    main()
