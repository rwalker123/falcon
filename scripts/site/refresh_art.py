#!/usr/bin/env python3
"""Remake the website's copies of the game's art and title font (site/art/).

Run it after the title painting, app icon, portraits, settlement icons or Fraunces font change,
then look at the result before committing. The screenshots are refresh_shots.sh's job.

Run from anywhere:  python3 scripts/site/refresh_art.py   (needs Pillow, fonttools and brotli)
"""
import shutil
from pathlib import Path

from fontTools import subset
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
ASSETS = ROOT / "clients/godot_thin_client/assets"
OUT = ROOT / "site/art"

PORTRAITS = [
    "leader_01", "leader_02", "leader_03", "leader_05", "leader_07", "leader_08",
    "war_leader_02", "war_leader_05", "war_leader_07",
    "city_leader_01", "city_leader_02", "city_leader_08",
]
PORTRAIT_MAX = 480
STAGES = ["nomadic", "camp", "village", "town", "city"]
STAGE_MAX = 256
# The phone crop of the title painting: its width as a share of the height, and how far its right
# edge sits from the painting's, which keeps the fire and the star in frame.
TALL_ASPECT = 0.62
TALL_RIGHT_MARGIN = 330
# Latin letters plus the dashes, quotes and ellipsis the page uses.
FONT_CHARACTERS = "U+20-7E,U+A0-FF,U+2013,U+2014,U+2018-201D,U+2026"


def webp(image, name, quality):
    image.save(OUT / f"{name}.webp", quality=quality, method=6)


def title():
    art = Image.open(ASSETS / "branding/splash_background.jpg").convert("RGB")
    webp(art.resize((2560, 1440), Image.BICUBIC), "title", 80)
    share = art.resize((1200, 675), Image.BICUBIC).crop((0, 22, 1200, 652))
    share.save(OUT / "share.jpg", quality=85)
    width, height = art.size
    crop_width = int(height * TALL_ASPECT)
    right = width - TALL_RIGHT_MARGIN
    tall = art.crop((right - crop_width, 0, right, height))
    webp(tall.resize((900, 900 * height // crop_width), Image.BICUBIC), "title-tall", 80)


def icons():
    hand = Image.open(ASSETS / "branding/app_icon.png").convert("RGB")
    webp(hand.resize((900, 900), Image.BICUBIC), "hand", 82)
    small = Image.open(ASSETS / "branding/app_icon_small.png").convert("RGB")
    small.resize((96, 96), Image.BICUBIC).save(OUT / "icon.png", optimize=True)


def fit(path, mode, limit, quality):
    image = Image.open(path).convert(mode)
    image.thumbnail((limit, limit), Image.BICUBIC)
    webp(image, path.stem, quality)


def font():
    source = ASSETS / "fonts/fraunces"
    subset.main([
        str(source / "Fraunces.ttf"), f"--unicodes={FONT_CHARACTERS}", "--flavor=woff2",
        "--layout-features=*", f"--output-file={OUT / 'fraunces.woff2'}",
    ])
    shutil.copyfile(source / "OFL.txt", OUT / "fraunces-OFL.txt")


if __name__ == "__main__":
    title()
    icons()
    for name in PORTRAITS:
        fit(ASSETS / f"portraits/{name}.png", "RGB", PORTRAIT_MAX, 82)
    for name in STAGES:
        fit(ASSETS / f"icons/stages/{name}.png", "RGBA", STAGE_MAX, 88)
    font()
    print("Remade the site's art. `git status site/art` lists what changed.")
