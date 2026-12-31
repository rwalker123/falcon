---
paths:
  - "clients/godot_thin_client/src/scripts/ui/ScreenLayout.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/ScreenLayoutController.gd"
  - "clients/godot_thin_client/src/scripts/ui/LookStyle.gd"
  - "clients/godot_thin_client/src/scripts/ui/GlassLayer.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/hud_painting_vocab.gd"
  - "clients/godot_thin_client/assets/overlay/glass*"
  - "clients/godot_thin_client/assets/paintings/**"
  - "clients/godot_thin_client/assets/fonts/alegreya/**"
  - "clients/godot_thin_client/tools/screen_layout_guard.gd"
---

# The new look and the land panel

The map is the screen: new surfaces lie on it as glass, in their own type. The design is
`docs/plan_interface_look.md`, with pictures and source in `docs/prototypes/interface_look/`.

## Key scripts

| Script | What it owns |
|--------|--------------|
| `ui/ScreenLayout.gd` | Every new surface's rectangle, as pure maths in canvas px |
| `ui/hud/ScreenLayoutController.gd` | The live layout: gathers the inputs, places the corner and the events pane, says when the rects changed |
| `ui/LookStyle.gd` | Colours, type sizes, the Alegreya fonts, the widget builders, the Theme |
| `ui/GlassLayer.gd` | The panes under the surfaces (`assets/overlay/glass*.gdshader*`) |
| `ui/hud/hud_painting_vocab.gd` | Which painting each selection wears |

## One layout owner

`ScreenLayout.compute` takes the canvas, the reserved edges (keyed by `Side`), the events height, the
size of what stands in the corner and whether the panel is open. A new surface reads a rect from it
and places nothing itself; the band-dock rules in `Main.gd` are not extended for it.

- **`small` is the canvas under 1600x900**, so a high Interface scale reaches the small layout too.
- **A short room costs painting, not text.** The panel is 336 high at most and its text block keeps
  176 from the foot, so the heading line stays put under a bottom-docked band panel.
- **`clear` never falls below 320x240**, and then lies under the events or the panel. A bottom or top
  dock at 720 high leaves less room than the panel and a map view need together.
- **The detail card rises over the events** rather than shrink below `SHEET_MIN_HEIGHT`.
- **The small layout's text ends at the room's right edge less 20**, or at the panel's edge when the
  panel is narrower than the room.
- `cargo xtask screen-layout-guard` checks every canvas and dock edge, and `UiScaler`'s size rule.

## The live layout

`Hud` holds one `ScreenLayoutController` (`screen_layout()`). A surface reads `rect(key)` and
`is_small()` and follows `layout_changed`; inputs coalesce into one pass a frame.

- **Inputs**: every reserver's true size (`set_reservation`), the events' height and whether they
  stand on glass (`set_events`), whether the bottom panel is open (`set_panel_open`), whether a stage
  screen is showing (`set_stage_showing`), the canvas and the corner's size.
- **A stage screen hides the panel** (`panel_allowed()` and `panel_allowed_changed`).
- **The corner** is the small map with its zoom rail above the turn orb, bottom right. In the small
  layout with the panel open the orb stands alone above the panel.
- **A stage screen keeps off the corner** (`stage_cut`): beside the small map while that leaves
  `HudStageVocab.BESIDE_MAP_MIN_WIDTH`, otherwise above the orb alone, the small map hidden until
  the screen goes.
- **The map takes `clear`** and what covers it (`Main.forward_screen_layout`, `map-renderers.md`).
- **The glass layer is the controller's** (`glass()`), the first child of the HUD layer.

## The look

- **A surface sets `LookStyle.theme()` on its own root**, never globally, so old screens and map
  labels keep their fonts. `HudStyle` is not read or changed.
- **A font loaded from a file has no fallbacks.** `LookStyle` adds the symbol chain with
  `SymbolFonts.add_to`; any other new font must do the same or ✕ and − draw from the OS.
- **Nothing under 18 px**: the builders clamp to `MIN_FONT_SIZE`.
- **A link's underline is drawn by the button**, `UNDERLINE_GAP` under the word's baseline; a
  disabled one has none and carries its reason as the tooltip (`set_link_enabled`).

## The glass

- **It goes first in the HUD layer.** A pane reads the screen as drawn so far, so anything under it
  in draw order is blurred and anything above it is not. Popups and tooltips are windows of their
  own and are not read.
- **The blur is mipmap plus two rings of taps**, sized in canvas px through `fwidth`, so it holds at
  every stretch. It draws the same under Forward+ and `gl_compatibility`.
- **A screen-reading shader costs a screen copy even when its branch is off**, so blur off
  (`GlassLayer.blur_enabled`) is a second shader; the fade is shared in `glass_fade.gdshaderinc`.
- **The fade is a uniform (`pane_alpha`)**: a shader that assigns `COLOR` drops `modulate`.
- **No pane takes the mouse.** The surface over it takes clicks where it is solid.

## The paintings

One row per file and per terrain id. `focus_y` is the fraction of the picture's height that stands in
the middle of the panel's strip.

- **No painting is better than the wrong ground.** A missing file, a herd species with no picture or
  a party answers `{}` and the panel shows glass.
- **People appear only for work done on the hex.** `hills`, `emmer`, `land0` and `land1` show workers
  and are reached only through `for_land`'s `jobs`.
- **`pen.webp` shows aurochs**, so only an aurochs pen wears it.
