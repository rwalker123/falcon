#!/usr/bin/env python3
"""Writes dmg_layout.DS_Store: how Finder shows the opened .dmg (window size, icon positions).

build_macos.sh copies the committed file into every .dmg. Rerun this only to change the layout:

    uv run --with ds_store scripts/macos_dist/make_dmg_layout.py
"""
from pathlib import Path

from ds_store import DSStore

OUT = Path(__file__).with_name("dmg_layout.DS_Store")
# File name in the .dmg -> centre of its icon, in points from the window's top left.
ICONS = {
    "Out of the Cradle.app": (170, 160),
    "Applications": (470, 160),
    "README.txt": (320, 330),
}

OUT.unlink(missing_ok=True)
with DSStore.open(str(OUT), "w+") as store:
    store["."]["bwsp"] = {
        "WindowBounds": "{{240, 160}, {640, 470}}",
        "ShowSidebar": False,
        "ShowStatusBar": False,
        "ShowTabView": False,
        "ShowToolbar": False,
        "ShowPathbar": False,
        "ContainerShowSidebar": False,
        "PreviewPaneVisibility": False,
        "SidebarWidth": 0,
    }
    store["."]["icvp"] = {
        "viewOptionsVersion": 1,
        "backgroundType": 0,
        "backgroundColorRed": 1.0,
        "backgroundColorGreen": 1.0,
        "backgroundColorBlue": 1.0,
        "arrangeBy": "none",
        "gridOffsetX": 0.0,
        "gridOffsetY": 0.0,
        "gridSpacing": 100.0,
        "scrollPositionX": 0.0,
        "scrollPositionY": 0.0,
        "iconSize": 112.0,
        "textSize": 13.0,
        "labelOnBottom": True,
        "showIconPreview": True,
        "showItemInfo": False,
    }
    store["."]["vSrn"] = ("long", 1)
    # Opens in icon view. Without it Finder ignores the icon size above.
    store["."]["icvl"] = ("type", b"icnv")
    for name, position in ICONS.items():
        store[name]["Iloc"] = position
print(f"wrote {OUT}")
