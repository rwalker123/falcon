"""Cut the in-between turning poses, sized, coloured and stood to match the sprites on either side of the turn.

    python3 scripts/living_land/turn_poses.py <source dir>        (after cut_walks.py)

Poses: Q angled towards you, N facing you, F / B a carrier walking towards / away, R angled away.
Writes `walk/turn.pkl`.
"""
import pickle
import sys

import numpy as np
from PIL import Image

SRC = sys.argv[1].rstrip("/") + "/"
CELL = 192
WALKS = pickle.load(open(SRC + "walk/cut.pkl", "rb"))
# The carrier row of `turn2` reaches into its neighbours' cells, so its columns are cut where the paint is not.
UNEVEN = {("turn2", 0): (0, .345, .61, 1)}
sheets, out, widths = {}, {}, {}


def cut(name, c, r, cols, rows):
    im = sheets.setdefault(name, Image.open(SRC + f"art/{name}.png").convert("RGBA"))
    w, h = im.width / cols, im.height / rows
    edges = UNEVEN.get((name, r))
    left, right = (edges[c] * im.width, edges[c + 1] * im.width) if edges else (c * w, c * w + w)
    a = np.array(im.crop((round(left), round(r * h), round(right), round(r * h + h))))
    a[a[..., 3] < 10] = 0
    ys, xs = np.where(a[..., 3] > 40)
    return a[ys.min():ys.max() + 1, xs.min():xs.max() + 1]


def mean(a):
    return a[a[..., 3] > 250][:, :3].astype(float).mean(0)


def emit(name, a, h, gain, off, cx=0):
    """h: drawn height, off: feet below the standing point, cx: middle of the sprite right of it, in sprite sizes."""
    a = a.astype(float)
    a[..., :3] = (a[..., :3] * gain).clip(0, 255)
    height, width = a.shape[:2]
    z = (CELL - 12) / max(width, height)
    a[..., :3] *= a[..., 3:] / 255
    c = np.array(Image.fromarray(a.astype(np.uint8), "RGBA").resize((round(width * z), round(height * z)), Image.LANCZOS)).astype(float)
    c[..., :3] = np.where(c[..., 3:] > 0, c[..., :3] * 255 / np.maximum(c[..., 3:], 1), 0).clip(0, 255)
    k = h * CELL / (height * z)
    out[name] = {"stride": 0, "k": round(k, 4), "ax": round((width * z / 2 + 6) / CELL - cx / k, 4),
                 "ay": round((height * z + 6) / CELL - off / k, 4), "frames": [Image.fromarray(c.astype(np.uint8), "RGBA")]}
    return width / height * h


# name -> where its painted side view, its side view on the turn sheet, its front and its angled view are
FIRST = ["boar", "aurochs", "deer", "horse", "wolf", "hen", "cock", "grouse"]
SIDE = {"boar": ("fauna", 0, 0), "aurochs": ("fauna", 2, 0), "deer": ("fauna", 0, 1), "horse": ("fauna", 2, 1),
        "grouse": ("fauna", 2, 2), "wolf": ("fauna", 0, 3), "hen": ("extra", 0, 3), "cock": ("extra", 1, 3)}
TURN = {"boar": (0, 0), "aurochs": (2, 0), "deer": (0, 1), "horse": (2, 1), "wolf": (0, 2), "hen": (2, 2), "cock": (0, 3), "grouse": (2, 3)}
HERDS = {"herd1": ["mammoth", "reindeer", "elk", "runner"], "herd2": ["marsh", "goat", "sheep", "gazelle"],
         "herd3": ["ibex", "rabbit", "hare", "seal"]}
VIEWS = {}
for i, n in enumerate(FIRST):
    c, r = TURN[n]
    VIEWS[n] = (cut(*SIDE[n], 4, 4), cut("turn1", c, r, 4, 4), cut("turn1", c + 1, r, 4, 4), cut("turn3", i % 4, i // 4, 4, 2))
for sheet, names in HERDS.items():
    for r, n in enumerate(names):
        side = cut(sheet, 0, r, 4, 4)
        VIEWS[n] = (side, side, cut(sheet, 3, r, 4, 4), cut(sheet, 2, r, 4, 4))
for n, (still, side, front, mid) in VIEWS.items():
    h, w = still.shape[:2]
    hs, ws = h / max(h, w) * 240 / 256, w / max(h, w) * 240 / 256
    g = mean(still) / mean(side)
    hn = hs * front.shape[0] / side.shape[0]
    off = .05 * (hs + 16 / 256) - 8 / 256
    gm = 1 + ((mean(still) + mean(front) * g) / 2 / mean(mid) - 1) * .7
    hq = (hs + hn) / 2 if n in FIRST else hs * mid.shape[0] / side.shape[0]   # the herd sheets are drawn to one scale
    wn, wq = emit(n + "N", front, hn, g, off), emit(n + "Q", mid, hq, gm, off)
    widths[n] = {"": ws, "Q": wq, "N": wn}
    print(f"{n:9} side {ws:.2f}x{hs:.2f} angled {wq:.2f}x{hq:.2f} front {wn:.2f}x{hn:.2f}")


def box(n):
    """What the walk loop draws, in sprite sizes."""
    w = WALKS[n]
    f = np.array(w["frames"][0])
    ys, xs = np.where(f[..., 3] > 128)
    u = w["k"] / CELL
    return dict(w=(xs.max() - xs.min() + 1) * u, h=(ys.max() - ys.min() + 1) * u, off=(ys.max() + 7 - w["ay"] * CELL) * u,
                cx=((xs.min() + xs.max()) / 2 + 6 - w["ax"] * CELL) * u, m=mean(f))


def between(n, pose, a, s, e):
    g = 1 + ((s["m"] + e["m"]) / 2 / mean(a) - 1) * .8
    return emit(n + pose, a, (s["h"] + e["h"]) / 2, g, (s["off"] + e["off"]) / 2, (s["cx"] + e["cx"]) / 2)


for n, row in (("porter", 0), ("porterw", 1)):
    s, f, b = box(n), box(n + "F"), box(n + "B")
    widths[n] = {"": s["w"], "F": f["w"], "B": b["w"], "Q": between(n, "Q", cut("turn2", 0, row, 3, 3), s, f),
                 "R": between(n, "R", cut("turn2", 1, row, 3, 3), s, b)}
pickle.dump((out, {n: {k: round(v, 3) for k, v in w.items()} for n, w in widths.items()}), open(SRC + "walk/turn.pkl", "wb"))
