---
paths:
  - "clients/godot_thin_client/tools/site_shots.gd"
  - "clients/godot_thin_client/tools/site_shots.tscn"
  - "scripts/site/refresh_shots.sh"
---

# `site_shots` — the website's two screenshots

`scripts/site/refresh_shots.sh` retakes `site/art/shot-map.webp` and `shot-knowledge.webp`: it starts
its own server on `settlement_city_playtest`, and `tools/site_shots.tscn` drives the real `Main.tscn`
against it. It is a picture-taker, not a test: a pass says the framing landed, and a person still has
to look at the pictures before they are committed. It is not run in CI.

- **`Main` lives in a `SubViewport`, not the window.** The picture is then the same size on every
  machine (no Retina or screen-size effects), and the human's mouse cannot reach it.
- **It draws its own frames** (`force_draw` in `_settle`). macOS stops drawing a window that others cover, so
  `await RenderingServer.frame_post_draw` never returns there and the run hangs until the watchdog ends it.
- **It runs on default settings, kept in the run's own output folder** (`_use_default_settings`). Read from
  the real files, the pictures would follow the fog, theme and panel layout of whoever ran it last.
- **The knowledge shot is taken in a 2400 px wide window** (`KNOWLEDGE_SIZE`). At 1920 px, with the band panel
  on the left, the room between the docks is 744 px and the screen needs 856. The shot is refused if the
  screen is wider than its room.
- **The framing is stated in hexes and band positions** (`MAP_HEXES_ACROSS`, `MAP_BANDS_AT`), never as a
  zoom factor or a tile, so it survives a change to the zoom limits or the map generator.
- **The map shot hides every `CanvasLayer`, not only the HUD**, and releases the map's reserved edge
  strips; the side dock, event ribbon and playtest button are layers of their own. A new panel that is
  not on a `CanvasLayer` would show in the picture.
- **It reaches private names by string** (`MapView._show_grid_lines`, `_apply_pan`, `_reservations`, the knowledge
  controller's `_on_tab_selected` / `_on_node_selected` / `_panel`). Renaming one breaks the next
  refresh, not a test, so search `tools/` when you do.
- `site/index.html` states each picture's width and height; a changed size has to change there too.

The shared harness contract is `test-harnesses.md`.
