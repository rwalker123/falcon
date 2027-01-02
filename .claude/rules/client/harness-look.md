---
paths:
  - "clients/godot_thin_client/tools/look_preview.gd"
  - "clients/godot_thin_client/tools/look_preview.tscn"
  - "clients/godot_thin_client/tools/look_shots.gd"
  - "clients/godot_thin_client/tools/look_shots.tscn"
  - "scripts/look_shots.sh"
---

# `look_preview` and `look_shots` — the new look over real pictures

The flat backdrop of the other harnesses cannot show a blur, so the new surfaces are judged here.
Both are windowed (never `--headless`) and both pictures are for a person to look at. Neither runs in
CI. The shared harness contract is `test-harnesses.md`.

## `look_preview`

`scripts/preview.sh res://tools/look_preview.tscn` puts `site/art/shot-map.webp` behind the glass with
every `LookStyle` builder and a sample of the paintings, and writes `ui_preview_out/look_*.png` at
1920x1080 and 1280x800, plus one with the blur off. No server. Pass
`--rendering-method gl_compatibility` after the scene to see it in that renderer; it prints the one it
ran under.

## `look_shots`

`scripts/look_shots.sh [--scenario <file>] [--out <folder>] [--only=<kind>] [--size=<WxH>]
[--dock=<left|top|right|bottom>]` starts its
own server on its own port block, drives the real `Main.tscn` and saves one PNG per kind of
selection at 1920x1080, 1280x800 and 3840x1050 (default folder `ui_preview_out/look_shots`). It is
modelled on `site_shots` (`harness-site-shots.md`), and the same points hold: `Main` lives in a
`SubViewport`, it draws its own frames, and its preference files are the run's own.

- **`--dock=` docks the Band/City panel on that side** before anything is shot; without it the panel
  is where a new player finds it.
- **`--only=map`** shoots the small map and the map view. `LOOK_SHOTS_SCENE` swaps the scene the script runs;
  `scripts/overlay_thumbs.sh` uses it to make the map view's overlay pictures.
- **The `SubViewport` carries its factor** (`UiScaler.FACTOR_META`), so the canvas and the map's
  counter-scale are what a real window of that size gets.
- **Selections are found on the map** (the first hex of each kind, row by row) and a kind the world
  lacks is listed, not failed. A war or pens scenario reaches the ones the default does not.
- **An occupant is picked as its roster row picks it**, not by clicking round the hex, which would
  open the order of battle on the way past an army.
- **Every "nothing selected" picture is taken first**: once a hex is held no click lets it go.
- **It reaches private names by string** (`MapView._tile_info_at`, `_occupants_on_tile`,
  `_visibility_state_at`, `Main._on_map_*_selected`). Renaming one breaks the next run, not a test.

The big view of what is picked is shot over the land, a band, a herd, a rival band and a rival army
(`about_*`), after the glass pane's
fade has run by the clock. A full run also prints the mean drawn frame time with the panel open and closed at
1920x1080 and 3840x1050.
