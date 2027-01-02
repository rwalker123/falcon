"""Pack the living land's painted sheets, walk loops and ground patches into the two textures the game loads.

    python3 scripts/living_land/build_atlas.py

Everything it reads is in `source/` beside it.
Writes `clients/godot_thin_client/assets/living_land/{atlas.webp,ground.webp,atlas.json}`. The native extension
compiles `atlas.json` in, so rebuild it (`cargo xtask godot-build`) and re-import after running this.
"""
import json
import math
import os

import numpy as np
from PIL import Image, ImageEnhance, ImageFilter

import source
import turn_poses

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../clients/godot_thin_client/assets/living_land/")
# sheet -> the name of each of its 4 x 4 cells; "-" is painted but not used by the game
SHEETS = {
    "plants": "emmer grass reeds rice tuber berry hazel pulses tobacco flax sunflower hay shells fungi gourd -",
    "timber": "oak trees conifer - deadfall stumps coppice logs pebbles outcrop boulders - quarry blocks rubble -",
    "fauna": "boar boar2 aurochs aurochs2 deer deer2 horse horse2 - - grouse grouse2 wolf wolf2 - -",
    "works": "hut tent longhouse - - granary - - - - - - - - rack firepit",
    "people": "gather - - - - - herder - fence fence2 fence_end sheaves apple - monument -",
    "extra": "stalk throw haystack emmerwild ridge mossrock slabs knoll birch gnarled conifers saplings hen cock house -",
    "plants2": "cotton tea greens kelp cloudberry herbs lichen palm grape fig chestnut mesquite seakale fish gather2 hoe",
    "herd1": "mammoth mammoth2 - - reindeer reindeer2 - - elk elk2 - - runner runner2 - -",
    "herd2": "marsh marsh2 - - goat goat2 - - sheep sheep2 - - gazelle gazelle2 - -",
    "herd3": "ibex ibex2 - - rabbit rabbit2 - - hare hare2 - - seal seal2 - -",
    "places": "offerings cave cave2 sinkhole - - - - - - - - - - - -",
    "wonder_life": "cloud cloud2 cloud3 cloud4 egret egret2 egret3 egret4 blossom daisies bigfern moss drift ice snowrock snowpine",
    "stores": "- - storage_pit - - - - pit_dug - - - storehouse storehouse_frame - granary_frame -",
    "city": "- cityhouse - - - cityhall - - - - - - - cityhouse2 - townhouse",
}
WONDERS = "great_peak verdant_basin".split()              # one whole painting each, drawn larger than a hex
WONDER_CELL, WONDER_COLS, WONDER_BASE = 768, 4, 2048      # their own grid under the walks, numbered from WONDER_BASE
SOFT = "cloud"                                            # no dark halo: it has no edge to pick out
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


def no_halo(mask):
    return mask.point(lambda v: 0)


def walk_halo(mask):
    return mask.filter(ImageFilter.MaxFilter(7)).filter(ImageFilter.GaussianBlur(2)).point(lambda v: int(v * .8))


def fence_end():
    sheet = source.sheet("people")
    q, i = sheet.width // 4, SHEETS["people"].split().index("fence2")
    post = sheet.crop((i % 4 * q, i // 4 * q, i % 4 * q + q, i // 4 * q + q)).crop(END_POST)
    row = Image.new("RGBA", (post.width, post.height + END_STEP * (END_POSTS - 1)))
    for k in range(END_POSTS):
        row.alpha_composite(post, (0, k * END_STEP))
    return row


def stills():
    cells, meta = [], {}
    for sheet, names in SHEETS.items():
        im = source.sheet(sheet)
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
            halo = figure_halo if n in PEOPLE or n in BEASTS else no_halo if n.startswith(SOFT) else scenery_halo
            cell = on_ink(c, PAINT, 8, halo)
            meta[n] = {"i": len(cells), "w": round((c.width + 16) / PAINT, 4), "h": round((c.height + 16) / PAINT, 4)}
            cells.append(shrink(cell, DRAWN))
    y, x = np.mgrid[0:DRAWN, 0:DRAWN]                      # the soft disc: shadows, smoke, glow
    mid = (DRAWN - 1) / 2
    disc = np.full((DRAWN, DRAWN, 4), 255, np.uint8)
    disc[..., 3] = (np.clip(1 - np.hypot(x - mid, y - mid) / mid, 0, 1) ** 1.4 * 255).astype(np.uint8)
    meta["disc"] = {"i": len(cells), "w": 1, "h": 1}
    cells.append(Image.fromarray(disc))
    return cells, meta


def wonders():
    cells, meta = [], {}
    for n in WONDERS:
        a = np.array(source.sheet(n))
        a[a[..., 3] < 10] = 0
        ys, xs = np.where(a[..., 3] > 40)
        c = Image.fromarray(a[ys.min():ys.max() + 1, xs.min():xs.max() + 1])
        s = (WONDER_CELL - 16) / max(c.size)
        c = c.resize((round(c.width * s), round(c.height * s)), Image.LANCZOS)
        meta[n] = {"i": WONDER_BASE + len(cells), "w": round((c.width + 16) / WONDER_CELL, 4), "h": round((c.height + 16) / WONDER_CELL, 4)}
        cells.append(on_ink(c, WONDER_CELL, 8, scenery_halo))
    return cells, meta


def walks():
    loops, widths = {**turn_poses.WALKS, **turn_poses.out}, turn_poses.widths
    cells, meta = [], {}
    for n, w in loops.items():
        meta[n] = {"i": len(cells), "n": len(w["frames"]), **{k: w[k] for k in ("stride", "k", "ax", "ay")}}
        k = 1.14 if n.startswith(DARK) else 1.12 if n.startswith("porter") else 1.16 if n in ("chop", "dig") else 1.0
        cells += [shrink(on_ink(lift(f, k), WALK_PAINT, 6, walk_halo), WALK_DRAWN) for f in w["frames"]]
    return cells, meta, widths


PATCH = 512
PATCHES = "- gold plough garden pasture yard stonefloor chips -".split()     # the ground sheet's 3 x 3 cells
SNOW, SNOW_SHADE = (240, 245, 252), (176, 196, 226)
PETALS = [(236, 110, 178), (250, 236, 240), (250, 206, 96), (196, 130, 232)]
PETAL_COUNT = 420
BORDER = 40
BRIGHT = {"plough": 1.35, "garden": 1.3, "pasture": .86, "meadow": .72, "gold": 1.0, "yard": 1.05, "stonefloor": .9, "chips": 1.1}
EDGE = {"yard": (.86, .35, .35), "chips": (.86, .4, .4), "stonefloor": (.86, .28, .35), "garden": (.92, .2, .26),
        "pasture": (.95, .2, .24), "meadow": (.86, .55, .5), "snow": (.88, .2, .4), "bloom": (.88, .3, .4)}              # size, softness, raggedness; else a field's crisp edge
FIELD_EDGE = (.97, .13, .17)


def patches():
    sheet, rng = source.sheet("ground", "RGB"), np.random.default_rng(4)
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
    ramp = np.minimum(np.arange(PATCH), np.arange(PATCH)[::-1])
    border = np.minimum(ramp[None, :], ramp[:, None])

    def lay(n, rgb):
        size, soft, rough = EDGE[n]
        mask = np.clip((size - (hexd + rough * (noise(64) + .6 * noise(24)))) / soft, 0, 1)
        mask *= np.clip(border / BORDER, 0, 1)            # these spill, so nothing may be cut off straight by its cell
        meta[n] = len(out)
        out.append(Image.fromarray(np.dstack([rgb, mask * 255]).clip(0, 255).astype(np.uint8)))

    drifts = np.clip(.5 + noise(90) + .7 * noise(34) + .35 * noise(10), 0, 1)[..., None]
    lay("snow", np.array(SNOW) * drifts + np.array(SNOW_SHADE) * (1 - drifts))
    lawn = np.array(out[meta["pasture"]].convert("RGB")).astype(float)
    lawn = lawn.mean(-1, keepdims=True) / lawn.mean() * np.array((74, 128, 52)) * (.85 + .5 * noise(40)[..., None])
    for px, py, kind, r in zip(*rng.integers(6, PATCH - 6, (2, PETAL_COUNT)), rng.integers(0, len(PETALS), PETAL_COUNT), rng.integers(2, 5, PETAL_COUNT)):
        yy, xx = np.mgrid[-r:r + 1, -r:r + 1]
        dot = (xx * xx + yy * yy <= r * r)[..., None]
        spot = lawn[py - r:py + r + 1, px - r:px + r + 1]
        spot[:] = np.where(dot, np.array(PETALS[kind]) * (1 - .1 * (yy[..., None] / r)), spot)
    lay("bloom", lawn)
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
    great, wonder_meta = wonders()
    sprites.update(wonder_meta)
    last = grid(great, WONDER_COLS, WONDER_CELL)
    atlas = Image.new("RGBA", (top.width, (top.height + under.height + last.height + 3) // 4 * 4))      # block compression wants fours
    atlas.paste(top, (0, 0))
    atlas.paste(under, (0, top.height))
    atlas.paste(last, (0, top.height + under.height))
    atlas.save(OUT + "atlas.webp", quality=90, method=6)
    ground, patch_index = patches()
    grid(ground, 4, PATCH).save(OUT + "ground.webp", quality=88, method=6)
    meta = {"width": atlas.width, "height": atlas.height, "cell": DRAWN, "cols": COLS, "walk_top": top.height, "walk_cell": WALK_DRAWN,
            "walk_cols": walk_cols, "wonder_top": top.height + under.height, "wonder_cell": WONDER_CELL, "wonder_cols": WONDER_COLS,
            "patch_cols": 4, "patch_rows": math.ceil(len(ground) / 4), "sprites": sprites, "walks": loops,
            "turn_widths": widths, "patches": patch_index}
    json.dump(meta, open(OUT + "atlas.json", "w"), indent=1)
    print(atlas.size, len(still), "sprites", len(walk), "walk frames", {f: os.path.getsize(OUT + f) // 1024 for f in os.listdir(OUT)})


if __name__ == "__main__":
    main()
