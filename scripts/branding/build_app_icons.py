#!/usr/bin/env python3
"""Build the app icon files from the square source art.

The source art (clients/godot_thin_client/assets/branding/app_icon.png, 1024 full-bleed, and
app_icon_small.png, the brightened crop for 16-64px) stays square. Neither macOS nor Windows
masks an app icon: the shape ships in the file. This script draws it:

  app_icon.icns  macOS. Apple's grid: an 824/1024 rounded tile (corner radius 22.5%) centred on
                 a transparent canvas, with a soft drop shadow.
  app_icon.ico   Windows. The same tile filling the square with a 4% margin.
  app_icon_tile.png  1024 tile, the project's config/icon (window and Linux icon).

The tile carries a light 3D finish: lit from above (a brighter top, a darker bottom, a soft sheen
over the top third) and a bevelled rim, warm-bright along the top edge and dark along the bottom.

Run from the repo root:  python3 scripts/branding/build_app_icons.py   (needs Pillow; iconutil on
macOS for the .icns).
"""
import os
import shutil
import subprocess
import tempfile

from PIL import Image, ImageChops, ImageDraw, ImageFilter

BRANDING = "clients/godot_thin_client/assets/branding"
SS = 4  # supersample factor for smooth mask edges
CORNER = 0.225  # corner radius as a fraction of the tile (Apple's 185/824)
MAC_TILE = 824 / 1024  # Apple's icon grid: tile size within the canvas
MAC_SHADOW_DROP = 0.012
MAC_SHADOW_BLUR = 0.014
MAC_SHADOW_ALPHA = 0.5
MAC_LIFT = 0.004  # the tile sits a touch above centre, over its shadow
WIN_MARGIN = 0.04
TOP_LIGHT = 0.22  # white mixed in at the very top, fading to none at the bottom
BOTTOM_SHADE_FROM = 110  # gradient level (0-255) where the bottom shade starts
BOTTOM_SHADE = 0.55
SHEEN = 0.14
RIM_LIGHT = 0.55
RIM_SHADE = 0.6
RIM_COLOR = (255, 236, 205)  # warm bone, the star's light
SMALL_MAX = 64  # slots this size or less draw the small crop
ICNS_SLOTS = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
ICO_SIZES = [16, 24, 32, 48, 64, 128, 256]
FULL = 1024


def rounded_mask(size):
    s = size * SS
    m = Image.new("L", (s, s), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, s - 1, s - 1), radius=int(s * CORNER), fill=255)
    return m.resize((size, size), Image.LANCZOS)


def tile(art, size):
    """The art as a rounded tile with the 3D finish."""
    art = art.convert("RGB").resize((size, size), Image.LANCZOS)
    mask = rounded_mask(size)
    grad = Image.linear_gradient("L").resize((size, size))  # 0 at top, 255 at bottom
    white = Image.new("RGB", (size, size), (255, 255, 255))
    black = Image.new("RGB", (size, size), (0, 0, 0))
    out = Image.composite(white, art, ImageChops.invert(grad).point(lambda v: int(v * TOP_LIGHT)))
    out = Image.composite(black, out, grad.point(lambda v: int(max(0, v - BOTTOM_SHADE_FROM) * BOTTOM_SHADE)))
    sheen = Image.new("L", (size, size), 0)
    ImageDraw.Draw(sheen).ellipse((-size * 0.25, -size * 0.62, size * 1.25, size * 0.42), fill=255)
    sheen = sheen.filter(ImageFilter.GaussianBlur(size * 0.05)).point(lambda v: int(v * SHEEN))
    out = Image.composite(white, out, sheen)
    rim_width = 3 if size < 128 else 2 * int(size / 170) + 1
    edge = ImageChops.subtract(mask, mask.filter(ImageFilter.MinFilter(rim_width)))
    edge = edge.filter(ImageFilter.GaussianBlur(max(0.5, size / 400)))
    rim_hi = ImageChops.multiply(edge, ImageChops.invert(grad)).point(lambda v: int(v * RIM_LIGHT))
    rim_lo = ImageChops.multiply(edge, grad).point(lambda v: int(v * RIM_SHADE))
    out = Image.composite(Image.new("RGB", (size, size), RIM_COLOR), out, rim_hi)
    out = Image.composite(black, out, rim_lo).convert("RGBA")
    out.putalpha(mask)
    return out


def mac_canvas(art, canvas):
    t = int(round(canvas * MAC_TILE))
    off = (canvas - t) // 2
    body = tile(art, t)
    out = Image.new("RGBA", (canvas, canvas), (0, 0, 0, 0))
    shadow = Image.new("L", (canvas, canvas), 0)
    shadow.paste(body.getchannel("A"), (off, off + int(canvas * MAC_SHADOW_DROP)))
    shadow = shadow.filter(ImageFilter.GaussianBlur(canvas * MAC_SHADOW_BLUR))
    shadow = shadow.point(lambda v: int(v * MAC_SHADOW_ALPHA))
    out.paste(Image.new("RGBA", (canvas, canvas), (0, 0, 0, 255)), (0, 0), shadow)
    out.alpha_composite(body, (off, off - int(canvas * MAC_LIFT)))
    return out


def win_canvas(art, canvas):
    pad = int(round(canvas * WIN_MARGIN))
    out = Image.new("RGBA", (canvas, canvas), (0, 0, 0, 0))
    out.alpha_composite(tile(art, canvas - 2 * pad), (pad, pad))
    return out


def main():
    big = Image.open(os.path.join(BRANDING, "app_icon.png"))
    small = Image.open(os.path.join(BRANDING, "app_icon_small.png"))

    def art_for(px):
        return small if px <= SMALL_MAX else big

    win_canvas(big, FULL).save(os.path.join(BRANDING, "app_icon_tile.png"))

    ico_frames = [win_canvas(art_for(s), s) for s in ICO_SIZES]
    ico_frames[-1].save(
        os.path.join(BRANDING, "app_icon.ico"),
        sizes=[(s, s) for s in ICO_SIZES],
        append_images=ico_frames[:-1],
    )

    work = tempfile.mkdtemp()
    iconset = os.path.join(work, "AppIcon.iconset")
    os.mkdir(iconset)
    for pt, scale in ICNS_SLOTS:
        px = pt * scale
        name = f"icon_{pt}x{pt}{'@2x' if scale == 2 else ''}.png"
        mac_canvas(art_for(px), px).save(os.path.join(iconset, name))
    subprocess.run(["iconutil", "-c", "icns", iconset, "-o", os.path.join(BRANDING, "app_icon.icns")], check=True)
    shutil.rmtree(work)


if __name__ == "__main__":
    main()
