---
paths:
  - "clients/godot_thin_client/src/scripts/ui_scaler.gd"
  - "clients/godot_thin_client/src/scripts/ClientSettings.gd"
  - "clients/godot_thin_client/src/scripts/ui/MenuShell.gd"
  - "clients/godot_thin_client/src/scripts/MapView.gd"
  - "clients/godot_thin_client/src/scripts/CachedMapRenderer.gd"
---

# Interface scale — the UI scales, the map is held still

## The size rule

`UiScaler.factor_for(window, base, ui_scale)` is the one source of `content_scale_factor`.
`stretch = min(window / base)` is what the engine already applies; below 1 the factor cancels it, so a
window from 1280x800 up to the base draws the layout at full size. A smaller window shrinks from
1280x800, a bigger screen scales up, the slider multiplies, and the logical canvas never falls under
1280x720. It is recomputed on the window's `size_changed` and on every settings change, and
`factor_changed` says when it moved.

**The fit applies only when booted as the game** (the window floor's test), so the harnesses keep the
plain `ui_scale` factor and their frames keep their size; `UiScaler.fit_in_harness` opts one in.

**`MapView` undoes the factor, not `ui_scale`** (`UiScaler.factor_of`), so hexes keep their physical
size. A `SubViewport` standing in for a window says its factor with `FACTOR_META`.

The Options pane's **Interface scale** slider makes the whole HUD bigger or smaller without
touching the map. Four scripts share the flow — the preference store, the menu row that writes it,
the autoload that applies it to the window, and the map that undoes it for itself — and the last of
those is the half that is easy to lose. A change that scales the UI and forgets the map does not
look broken; it looks like the map zoomed, which is exactly the bug that got the previous
implementation deleted.

## Key scripts

| Script | Its part in the scale flow |
|--------|----------------------------|
| `ClientSettings.gd` | Holds `ui_scale` (default `1.0`, clamped to [0.75, 1.50], `[ui]` section of `user://client_settings.cfg`). Its own section, not `[map]` — it is not a map setting |
| `ui_scaler.gd` (`UiScaler` autoload) | The **only** writer of `Window.content_scale_factor`, computed by the size rule above. Applies on `_ready`, on `ClientSettings.changed` and on the window's `size_changed`. Also sets the window's `min_size` (`MIN_WINDOW_SIZE`, 1280x720 in screen points) — see "The window has a floor" |
| `ui/MenuShell.gd` | The Options pane's "Interface scale" row — the first row in the pane, since it governs the legibility of every row under it. Writes `ClientSettings` **and stops**. Its arrival is why `_make_speed_slider_row` takes a `step` parameter: the builder is the pane's general slider row now, and a type-size increment is not a speed granularity. **The row reads in PERCENT** (`75%` … `150%`), not the speed rows' `%.2f×` — a UI scale is a percentage everywhere else a user has met one. That is a per-row `format_readout` `Callable`, carried on the slider's meta beside the label, because the "Restore defaults" path reads the label back off meta rather than through the builder: a formatter passed only to the builder renders `135%` on drag and `1.00×` after a reset |
| `MapView.gd` | Counter-scales **itself** so the map is immune, and owns `screen_size_local()` — the one expression that converts the screen into map-local units |
| `CachedMapRenderer.gd` | Sizes the cache SubViewport from `map_view.screen_size_local()`, never from the raw viewport rect |

## The lever is `content_scale_factor`, and the UI needed no changes at all

The project runs stretch mode `canvas_items` at a 1920×1080 base with `aspect = expand`. Under that
mode `Window.content_scale_factor = s` **shrinks the logical viewport by exactly `s`** — measured in
Godot 4.7 against this project: 1920 → 1280 at `s = 1.5`, and 1920 → 2560 at `s = 0.75`. A Control
hosted directly by a `CanvasLayer` resolves its anchors against that logical rect, so it re-lays-out
on its own.

That is why **no UI layout code is part of this feature**. Every anchor, every panel that positions
itself from `get_visible_rect()`, and every GUI input coordinate is already expressed in the logical
space the engine just resized. `Main`'s loading overlay is a `CanvasLayer` too, so it scales with
the rest without being mentioned anywhere. **If a UI script starts compensating for
`content_scale_factor`, that is a bug** — it is double-counting a scale the engine already applied.

The alternative — scaling each UI `CanvasLayer` and resizing its root Control to `viewport / s` —
was measured and rejected. A `CanvasLayer.scale` of 1.5 leaves its full-rect child Control at the
full 1920: the anchors still resolve against the viewport, so the layer renders 50% past the window
edge unless every root Control is resized by hand. That is a per-layer correction in six layers
plus every popover that reads the viewport, to buy nothing `content_scale_factor` does not already
give.

## Responsive breakpoints are NOT compensated for the scale

The UI's layout thresholds — `BandCityPanel.wide_shell_min_width()`, `EventDockPanel`'s
`MIN_STRIP_WIDTH` / `MAX_STRIP_WIDTH`, the zone widths, the HUD's authored column widths — are in
logical units and **stay there**. (`wide_shell_min_width()` is a function, not a constant: it sums
the LIVE zone list, so the fork is per-subject — a band's three zones fork narrower than the faction
page's four. Freezing it at the three-zone number is the defect its own docstring exists to refuse.) Dividing one by `ui_scale` is the tempting fix and it is wrong: it
would let the layout pretend the window had not shrunk, which guarantees overflow rather than
preventing it. **A responsive fallback firing at a high interface scale is the system working.**

What the setting does do is make the narrow end of the responsive range reachable on an ordinary
monitor, and that is how it found two real defects in the fallbacks themselves — a bottom-docked band
panel whose narrow shell paid for its own tab bar out of the zone box
(`band-city-panel.md` → "`PANEL_HEIGHT_WIDE` is the BODY's budget"), and an event-dock strip with no
lower bound at all (`event-dock.md` → "…and FLOORED"). **Both are reachable at `ui_scale` 1.0 in a
narrow enough window**; neither was a scale bug, and neither was fixed by scaling a constant.

## The map counter-scales, and that is the whole point

`content_scale_factor` is viewport-global: the map is a `Node2D` (`MapLayer`, running `MapView.gd`)
in the same canvas, so it would grow with the chrome. It must not. The player already has a zoom
control, and an interface setting that silently also zooms the map is precisely what commit
`dc9f1e1b` removed — its message records the widget as "`content_scale_factor` masquerading as
zoom". **Interface scale returning without the counter-scale would re-create that bug under a new
label.**

So `MapView` sets its own `scale` to `Vector2.ONE / factor`. It subscribes to
`ClientSettings.changed` and `UiScaler.factor_changed`; **`UiScaler` has no handle to `MapView` and must not grow one**,
the same boundary the fog row keeps (see `fog-of-war.md`). `MIN_UI_SCALE` guards the reciprocal
against a hand-edited config file only — the slider and `ClientSettings` both clamp far above it —
and refuses rather than dividing by ~0.

The counter-scale means the screen, measured in map-local units, is a constant — and
`screen_size_local()` is that measurement:

```
get_viewport_rect().size / get_global_transform_with_canvas().get_scale()
```

Measured across `ui_scale` ∈ {0.75, 1.0, 1.5}, that expression returns a flat 1920 while the raw
viewport rect swings from 2560 to 1280. `get_global_transform_with_canvas()` composes the canvas
transform **with the node's own transform**, so it *subsumes* the camera-scale division
`_get_adjusted_viewport_size` used to do by hand — that is why the two lines collapsed into one
call rather than stacking. Every map-side consumer of "how big is the screen" goes through it:
`_get_adjusted_viewport_size`, the map-cache sizing and its pan-buffer test, the keyboard-zoom
centre, and `CachedMapRenderer`. **A raw `get_viewport_rect().size` in map code is a defect** — it
reads the shrunken logical rect and the map silently mis-sizes its cache or clamps pan to the wrong
bounds.

Mouse handling needed nothing. `MapView` hit-tests through `get_local_mouse_position()`, which
composes ancestor transforms, so the node's own scale is already in it.

### The insets cross the coordinate boundary — but the node's `position` does not

`set_reserved_inset` is fed by docked UI panels, so its values are in **canvas** units; the map
subtracts them in **map-local** units. Those two spaces are the same only at `ui_scale = 1.0`, so
`_reserved_inset_span_local()` converts them — **at the point of use, not at set time**, because the
scale can change after a panel reports its width and a value converted on arrival would be stale the
moment the slider moves.

**The node's own `position = Vector2(_inset_left, _inset_top)` stays raw, and that is correct, not
an oversight.** `position` is expressed in the PARENT's space, which is the canvas space the insets
already arrive in; converting it would apply the scale twice. The rule is the space the number is
consumed in, not the number's origin: lengths compared against `screen_size_local()` convert, the
translation does not.

## Three traps that fail quietly

**Autoload order.** `UiScaler._ready` reads `ClientSettings`, and autoload `_ready` runs in
declaration order, so the `UiScaler=` line in `project.godot` sits **after** `ClientSettings=`.
Reordering them back gives a client that boots at scale 1.0 and only obeys the setting after the
player next moves the slider.

**Handler order on `changed` — and why it is safe.** `MapView._apply_ui_scale` recomputes layout
metrics through `screen_size_local()`, which reads the viewport rect, in the same emission that
`UiScaler` uses to resize that rect. Two measured facts make that ordering sound: assigning
`content_scale_factor` updates `get_viewport().get_visible_rect()` **synchronously, within the same
statement** (no deferred frame), and `UiScaler` is an autoload so it connects to `changed` before any
scene node does — including a `MapView` built later by the `LandingScreen` → `Main` swap. The map
therefore never recomputes against a stale rect. **Anything that makes `UiScaler` connect later
re-opens this**, and the symptom would be a map drawn at the wrong hex size until the next pan, zoom
or snapshot happened to recompute the metrics.

**Harness contamination.** `ClientSettings` is an autoload that reads the developer's real
`user://client_settings.cfg`, and `UiScaler` pushes whatever it finds onto the window — so **every
offline PNG would re-project on a machine whose slider has been moved**. `ui_preview`,
`map_preview`, `band_panel_preview` and `menu_preview` each pin `ui_scale` to its default in their
prologue: assign the **member**, never `set_ui_scale` (the setter would `_save()` over the
developer's own file), then re-emit `changed` so the pin travels the real path. `menu_preview` reads
the real config for the row *values* on purpose — its docstring says to judge the rows, not the
numbers — but rendering at the real config's *scale* is a different thing, and it would push the
Options pane out of the one frame that exists to show it.

The mirror of that: a harness state that *exercises* the scale must restore 1.0 when it is done.
`content_scale_factor` is window state, not scene state, so a leak corrupts every PNG after it in
the same run with no error and no failed assertion — the same class of silent failure as the fog
default that blanked five `map_preview` frames (`fog-of-war.md` → the offline harnesses must state
their fog condition). `tools/ui_preview/chapters/interface_scale.gd` walks 0.75 and 1.50 and
restores the default; it is appended **last** in `CHAPTERS` so no existing frame moves.

## The autoload was dead before this

`ui_scaler.gd` existed and was registered as the `UiScaler` autoload, but had never had any effect:
it set `ProjectSettings.set_setting("display/window/gui/theme_scale", …)` from the screen DPI — no
such project setting exists in Godot 4 — and then assigned `get_tree().root.theme = null`, which
was already null. The name and the autoload slot were right, so this work replaced the body rather
than adding a fifth script. Worth knowing if you go looking for when scaling "regressed": it never
worked.


## The frame-rate cap rides the same settings store

The Options pane's **Frame rate** row (30 / 60 / 120 fps / Unlimited) writes `ClientSettings.max_fps`
(`[display] max_fps`, default 60; a saved value outside `MAX_FPS_CHOICES` falls back to the default).
Without a cap Godot redraws at the display refresh and every frame runs the whole-screen terrain
shader, which heats an idle laptop.

`ClientSettings` is also the governor: `Engine.max_fps` is the pick while the app is focused and
`UNFOCUSED_MAX_FPS` (10) after `NOTIFICATION_APPLICATION_FOCUS_OUT`, including when the pick is
Unlimited (0). It is re-applied on `set_max_fps` and `restore_defaults`.

The governor is active only when the client booted as the game: a deferred check in `_ready` requires
`get_tree().current_scene.scene_file_path` to equal `application/run/main_scene`. The preview
harnesses run the same project and load this autoload, and a 10 fps unfocused throttle would slow their
windows ~10x and could trip their watchdogs; they instantiate LandingScreen/Main as children, so they
are never the current scene and `Engine.max_fps` stays untouched there.

## The window has a floor, and it is the font's floor

The stretch shrinks the whole 1920x1080 layout to fit the window's tighter side, so a window dragged
narrow renders every font at a fraction of its size — a 650-wide window drew the title screen at
about a third. `UiScaler` therefore sets `Window.min_size` to `MIN_WINDOW_SIZE` (1280x720), which
keeps the stretch at two-thirds or above. It is in screen POINTS (times `screen_get_scale`), since a
pixel floor on a 2x Retina screen would allow a window half that size. It applies only when the
client booted as the game (`current_scene` is `run/main_scene`, the frame-rate governor's test):
the preview harnesses pin windows smaller than the floor, and a floor there would move their frames.

