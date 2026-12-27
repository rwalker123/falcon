"""Cut one clean loop per walker out of the treadmill clips, key the green, measure the stride.

    python3 scripts/living_land/cut_walks.py <folder of clips>

Needed only for a new or replaced clip: the loops already cut are in `source/`. The folder holds each clip as
`<name>.mp4` with the `<name>.png` start frame it grew from, named as in CLIPS. Walkers in the clips it finds are
added to `source/walks.*` or replaced there, and the rest are kept. Run `build_atlas.py` after it.
"""
import os
import subprocess
import sys

import numpy as np
from PIL import Image

import source

SRC = sys.argv[1].rstrip("/") + "/"
# clip -> who stands in each quarter (top left, top right, bottom left, bottom right)
CLIPS = {
    "beasts": ["boar", "aurochs", "deer", "horse"],
    "small": ["wolf", "hen", "cock", "grouse"],
    "herdA": ["mammoth", "reindeer", "elk", "runner"],
    "herdB": ["marsh", "goat", "sheep", "gazelle"],
    "herdC": ["ibex", None, "hare", "seal"],     # the rabbit in this clip hardly moves: see RABBIT
    "folk": ["porter", None, None, None],
    "folk2": [None, "porterw", None, None],
    "front": ["porterF", "porterB", "porterwF", "porterwB"],
    "mix": [None, None, "chop", "dig"],
}
# Swings use hand-picked frames, because the fastest ones smear: lift, hold, a quick drop, then rest on the strike.
PICK = {
    "chop": [28, 29, 31, 32, 33, 37, 38, 39, 40, 42, 43, 44, 21, 22, 24, 26],
    "dig": [31, 33, 34, 35, 36, 38, 39, 40, 41, 42, 43, 45, 46, 48, 50, 52],
}
FULL = {"chop": 313, "dig": 313}  # longest side of the standing sprite, in clip px, where it is not FULL_DEFAULT
FULL_DEFAULT = 293
# Measured colour offsets left after the gain match.
TINT = {"boar": (1.05, 1, 1.02), "aurochs": (1.04, 1.02, 1.06), "deer": (1.07, 1.01, 1.05), "horse": (1.05, 1.01, 1.03)}
# Ground covered by one loop where there is no planted foot to measure: a lollop and a belly shuffle.
STRIDE = {"hare": .5, "seal": .3}
# The rabbit borrows the hare's loop in its own coat, sampled off its painted stand (clip `herdC`, top right).
RABBIT = ("herdC", 1)
FRAMES = 16
CELL = source.CELL


def load(name):
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", SRC + name + ".mp4", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
                         capture_output=True, check=True).stdout
    return np.frombuffer(raw, np.uint8).reshape(-1, 960, 960, 3)


def key(f, bg):
    """Alpha from the share of backdrop in each pixel, then take the backdrop back out of the colour."""
    f = f.astype(float)
    green = bg[1] - max(bg[0], bg[2])
    d = (f[..., 1] - np.maximum(f[..., 0], f[..., 2])) / green
    a = 1 - np.clip((d - .08) / .80, 0, 1)
    c = (f - (1 - a[..., None]) * bg) / np.maximum(a[..., None], .05)
    c[..., 1] = np.minimum(c[..., 1], np.maximum(c[..., 0], c[..., 2]) + 3)      # no green edge
    c[..., 1] = np.maximum(c[..., 1], np.minimum(c[..., 0], c[..., 2]))          # no purple hooves
    return np.dstack([c.clip(0, 255), a * 255])


def still_colour(clip, k):
    """Mean colour of the painted original, which the clip is graded back to."""
    im = Image.open(SRC + clip + ".png").convert("RGB")
    im = np.array(im.crop((k % 2 * 720, k // 2 * 720, k % 2 * 720 + 720, k // 2 * 720 + 720))).astype(float)
    m = np.abs(im - np.array([0, 190, 70])).sum(-1) > 90
    return im[m].mean(0)


def recoat(frames, coat):
    """The same drawing in another coat: shade kept, colour replaced."""
    whole = np.concatenate([np.array(f).reshape(-1, 4) for f in frames])
    base, out = whole[whole[:, 3] > 250][:, :3].astype(float).mean(), []
    for f in frames:
        a = np.array(f).astype(float)
        a[..., :3] = (a[..., :3].mean(-1, keepdims=True) / base * coat).clip(0, 255)
        out.append(Image.fromarray(a.astype(np.uint8), "RGBA"))
    return out


def level(frames):
    """People nod half as much: squash about the feet, never shift them."""
    top = [np.array(f.getchannel("A")).max(1).nonzero()[0].min() for f in frames]
    mean, out = np.mean(top), []
    for f, t0 in zip(frames, top):
        w, h = f.size
        k = (h - t0) / (h - (mean + (t0 - mean) * .45))
        out.append(f.transform((w, h), Image.AFFINE, (1, 0, 0, 0, k, h - h * k), Image.BICUBIC))
    return out


def best_loop(small):
    """(start, period) of the pair of moments that look most alike, three frames deep."""
    count, best = len(small), (1e9,)
    for period in range(16, 46):
        for s in range(12, count - period - 2):
            e = sum(np.abs(small[s + d] - small[s + period + d]).mean() for d in (0, 1, -1)) * (1 + .002 * period)
            if e < best[0]:
                best = (e, s, period)
    return best


def main():
    out, kept = {}, source.load_walks()
    for clip, names in CLIPS.items():
        if not os.path.exists(f"{SRC}{clip}.mp4"):
            continue
        video = load(clip)
        for k, n in enumerate(names):
            if not n:
                continue
            y0, x0 = k // 2 * 480, k % 2 * 480
            bg = np.median(video[20:60, 4:40, 4:40].reshape(-1, 3), 0)
            q = np.stack([key(f[y0:y0 + 480, x0:x0 + 480], bg) for f in video])
            solid = q[30:60, ..., 3] > 250
            gain = still_colour(clip.rstrip("2"), k) / q[30:60][solid][:, :3].mean(0)
            q[..., :3] = (q[..., :3] * gain * np.array(TINT.get(n, (1, 1, 1)))).clip(0, 255)
            alpha = q[..., 3] / 255
            lum = q[..., :3].mean(-1) * alpha
            small = lum[:, ::3, ::3]
            err, s, period = best_loop(small)
            # Start the loop on the frame closest to the standing pose, so stopping never pops.
            r = min(range(period), key=lambda i: np.abs(small[s + i] - small[0]).mean())
            order = [s + (r + j * period / FRAMES) % period for j in range(FRAMES)]
            if n in PICK:
                order = PICK[n]
                s, period = min(order), max(order) - min(order)
            ys, xs = np.where(alpha[s:s + period].max(0) > .3)
            bottom = ys.max()
            band, slide = lum[:, int(bottom - .10 * (bottom - ys.min())):bottom + 1, :], []
            for i in range(s, s + period):                     # planted feet slide backwards on the treadmill
                a, b = band[i], band[i + 1]
                slide.append(min((np.abs(a[:, 12:-12] - np.roll(b, d, 1)[:, 12:-12]).mean(), d) for d in range(-2, 13))[1])
            planted = [v for v in slide if v > 0]
            stance = np.mean(planted) if planted else 0.0
            full = FULL.get(n, FULL_DEFAULT)
            xa, ya, xb, yb = max(0, xs.min() - 2), max(0, ys.min() - 2), xs.max() + 3, ys.max() + 3
            w, h = xb - xa, yb - ya
            z, frames = (CELL - 12) / max(w, h), []
            for o in order:
                im = q[int(round(o))]
                im = np.dstack([im[..., :3] * im[..., 3:] / 255, im[..., 3]])[ya:yb, xa:xb]
                c = np.array(Image.fromarray(im.astype(np.uint8), "RGBA").resize((round(w * z), round(h * z)), Image.LANCZOS)).astype(float)
                c[..., :3] = np.where(c[..., 3:] > 0, c[..., :3] * 255 / np.maximum(c[..., 3:], 1), 0).clip(0, 255)
                frames.append(Image.fromarray(c.astype(np.uint8), "RGBA"))
            if n.startswith("porter"):
                frames = level(frames)
            out[n] = {"stride": round(float(stance * period / full), 3), "k": round(CELL / z / (full * 256 / 240), 4),
                      "ax": round(((240 - xa) * z + 6) / CELL, 4), "ay": round(((400 - ya) * z + 6) / CELL, 4), "frames": frames}
            print(f"{n:9} start {s} period {period} loop {err / 3:.2f} stance {stance:.1f}px stride {out[n]['stride']} gain {gain.round(2)}")
    for n in out:
        if n in PICK:
            out[n]["stride"] = 0
        elif n in STRIDE:
            out[n]["stride"] = STRIDE[n]
    if "hare" in out:
        out["rabbit"] = {**out["hare"], "frames": recoat(out["hare"]["frames"], still_colour(*RABBIT))}
    walks = {**kept, **out}
    for n in walks:                                            # front and back views share the side view's stride
        if n[-1] in "FB":
            walks[n]["stride"] = walks[n[:-1]]["stride"]
    source.save_walks(walks)


if __name__ == "__main__":
    main()
