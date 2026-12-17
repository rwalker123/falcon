---
paths:
  - "clients/godot_thin_client/tools/map_preview.gd"
  - "clients/godot_thin_client/tools/blend_probe.gd"
  - "clients/godot_thin_client/tools/map_preview.tscn"
  - "clients/godot_thin_client/tools/blend_probe.tscn"
---

<!-- Split out of .claude/rules/client/test-harnesses.md, which was itself extracted from
     clients/godot_thin_client/CLAUDE.md at blob 20553fb8f9b193b80338a8c06765d511b81b601e.
     The pseudo-table cells this file carries were re-wrapped at 100 columns; no wording changed. -->

# The `map_preview` and `blend_probe` harnesses

The two map-side render probes: marker//overlay states and the edge-blend renderer.

## `tools/map_preview.gd` / `.tscn`

Dev-only **MapView** preview harness (HUD-only ui_preview's companion): instances the real
`MapView`, feeds a canned `display_snapshot` + selects a band, and dumps PNGs (`map_*.png`) to
`ui_preview_out/`. Verifies the selected-band labor highlights (work-range ring / worked forage
tiles / hunted-herd ring+link; scouting draws no disc — it extends sight in the fog), the
terrain/blend states, and the **rivers** state (`map_rivers*.png` — hex-edge Minor/Major rivers +
the NavigableRiver terrain chain, incl. `map_rivers_join.png`: a zoomed, hex-anchored close-up of
the trunk HEAD, where two tributaries hand over at corners — the frame the `river_inflow` spurs are
judged on — `map_rivers_head_minor.png`: a second navigable head fed by a **Minor tributary only**,
the frame the HEAD TAPER is judged on; **`map_rivers_midchain.png`**: a Minor tributary handing over
at a vertex of a **MID-CHAIN** trunk hex (upstream *and* downstream channel exits) — the frame the
head-taper's **exit-count gate** is judged on: the trunk must hold **constant full width through the
junction** (any pinch-and-swell at the hex centre is the HOURGLASS the gate exists to prevent) while
the spur still reaches its vertex. The case the drainage-network rewrite created and the fixtures
never had; **`map_rivers_notch.png`**: a chain HEAD whose tributary hands over at its BOTTOM vertex
(corner 1) and whose single channel exit is the ADJACENT SW side — both flanking the same corner,
the geometry the old centre-hub routing drew a NOTCH / inverted-V on. The direct
inflow-corner→exit-midpoint routing must draw ONE smooth tapered channel with no notch (zoomed via
`NOTCH_ZOOM_IN`); **`map_rivers_lake_alongside.png`**: a one-hex `inland_sea` ringed by three
navigable hexes whose `river_channel` exits all run along their own chain / out to the sea — NONE
into the lake (the @21,61 case). The shore pass's per-edge MOUTH test must draw the lake's FULL
beach/foam ring INCLUDING the navigable-adjacent edges (the old "any navigable adjacency" exclusion
ate them); the true mouth into the eastern sea in the same frame STAYS open; and
`map_rivers_web.png`: a solid CLUMP of adjacent navigable hexes with `river_channel` winding through
it as ONE snake — the **regression guard** for the spider-web bug, since the other river fixtures
build their chain by hand and are paths by construction, which is why the harness never caught it.
Any cross-link/triangle there = the terrain-inferred arm rule is back) and the **starving-pen
distress badge** (`map_herd_starving` — a starving pen beside a fed one, **plus a third starving pen
(boar)**: every species now has bundled sprite art, so all three pens are `FaunaSprites` markers and
the frame proves the ring/badge reads over a sprite — it no longer exercises the emoji fallback at
all) and **`map_fauna_sprites`** (the SPRITE ROSTER: one herd per bundled-art ALIAS GROUP on its own
hex — the only frame where the whole art set is judged at once for swapped/clipped/fringed sprites.

**The four cervids lead the list, adjacent** (issue #439): Red Deer / Wild Elk / Wild Reindeer /
Desert Gazelle all drew `deer.png` for the life of the roster, and what hid it was that no frame
ever stood them side by side. It is **rows of eleven from origin (3, 4)** (21 entries, so two rows
with the second one short) — the roster outgrew a single spaced row across `GRID_W` (16), and `seal`
+ `catfish` were absent entirely from a frame whose whole job is coverage, as later were
`steppe_runner` + `marsh_grazer`, and later still `snow_hare` + `ibex` + `grouse`.
It STARTS on row **4, not 5**, because the band camp stands on `(BAND_X, BAND_Y) = (8, 6)` and a
roster entry landing there renders STACKED under the camp marker instead of alone at true marker
size — which is what happened to the Jungle Fowl when the origin was 5.

**Eleven columns keep the whole roster on rows 4-5, so the camp's row 6 is EMPTY** — a stronger
property than dodging one column on an occupied row, and the reason to widen rather than shift when
it next overflows. The span is columns 3-13, inside the known-surviving crop.

> ### ⛔ THE PREDICTED COLLISION HAPPENED, AND THE HARNESS DID NOT CATCH IT
>
> This section used to say *"past 20 entries the wrap reaches column 8 on row 6 and the collision
> returns, so move the origin or widen `FAUNA_ROSTER_COLUMNS` at that point rather than discovering
> it in a frame."* The roster then went to 21 in one commit and **entry 20 (Marsh Grazers) landed on
> `(8, 6)`** — `col = 4 + (20 % 8) = 8`, `row = 4 + (20 / 8) = 6` — rendering stacked under the camp
> marker in the one frame that judges the whole sprite set.
>
> **It shipped because `map_preview` asserts no marker POSITIONS.** The run completed, printed no
> `FAIL`, and exited 0, and that clean status was cited as evidence the new art rendered correctly.
> This is `test-harnesses.md`'s *"the exit status IS the verdict"* one turn further out: the status
> is the right thing to read for an assertion that exists, and says nothing about a defect no
> assertion covers. A prediction written in a rule file is not a check — nothing enforced it, so the
> arithmetic had to be redone by hand in review to find it.
>
> **The next recurrence is index 27 (roster size 28).** If a guard is wanted rather than another
> prediction, the natural one is a `PASS` line in the fauna-sprites state asserting that no roster
> hex equals `(BAND_X, BAND_Y)` — it is pure arithmetic over the constants and needs no pixels.

**This frame does NOT prove coverage** — it enumerates a hand-written CLIENT-side list, so it is
blind to a species that list has never heard of; that claim belongs to `cargo xtask
fauna-icon-guard`, which checks against the sim's `fauna_config.json`. What the frame is for is
judging art that EXISTS, at true marker size. On this state's `DEFAULT_CANVAS_SIZE` the cover-fit
crops the **columns**, not the rows — all twelve rows are on screen and roughly cols 2–14 survive —
so a third row is affordable and a wider row is not) and its food twin **`map_site_sprites`** (the
same idea for `SiteSprites`: one food site per bundled art key in one row, including a `game_trail`
site — which must draw the fauna DEER — and an unknown module, which must fall to the `default`
sprig; the riverine fish↔reeds pair is judged separately on `map_riverine_split`, since one module
drawing two icons needs two terrains, not two hexes) Also state **"pasture"** (`map_pasture.png`) —
the **graze distribution** on an earthlike-shaped fixture map under the `pasture` overlay channel
(see Overlay Channels): the frame Phase 2a exists to be judged on (is prairie really pasture? is the
alluvial fallback dominant? are glacier/lava/water distinct from merely-poor ground?). It stages a
**woodland block a live map does not have** (the palette thins forest out), sizes the window to the
grid's aspect (MapView is **cover-fit**, so a mismatch CROPS exactly the distribution you came to
see), and **saves the legend as its own frame** (`map_pasture_legend`, the picker's popover — it PRINTED the dict for as long as this harness had no surface to draw it into). Also state
**"forage"** (`map_forage.png`) — the **human-food distribution**, the SAME earthlike fixture
painted from the human-food table under the `forage` channel, so it compares tile-for-tile with
`map_pasture` and the two food webs' divergence reads directly (forest/river rich on forage / poor
on pasture; the shelf column glows on forage where it is barren on pasture) without a server:
`scripts/preview.sh res://tools/map_preview.tscn`.

Also the four **TEMPERATURE states** (issue #614), which are where the two-reading treatment is
judged. The fixture is a latitude gradient with a **cold pocket** dropped into the survivable middle,
so one frame carries a lethal cold tail, a lethal heat tail, and a closed lethal RING — a contour
that is a boundary rather than a stripe. It publishes per-tile °C on the tiles and NOTHING else: no
`channels` entry, so what is painted has to be the channel `MapView` synthesized, and the mortality
model rides in the snapshot's `overlays` as the four `survivability_*` scalars, driving the real
`_ingest_overlay_channels` adoption rather than seeding `TileSurvivability` behind the renderer.
`map_temperature` is the whole field; `map_temperature_pocket` crops to the ring; `map_temperature_legend`
opens the picker's popover on it; `map_temperature_farzoom` is the LOD half, on a grid large enough
that the COVER fit lands under the hatch's detail gate — the hatch is gone and the contour alone is
still drawing the survival lines.

**Sixteen assertions ride them, because the frames cannot carry any of it.** Two on the roster (the
channel is offered on a world with tile temperatures and NOT on one without — the negative asked
first, since a positive alone passes against a row that is simply always present); three that the
legend's swatches are what `_tile_color` paints the map's own coldest and warmest tiles and that its
rows state real degrees (the map-and-legend-share-one-ramp rule); two that its Lethal row follows the
sim's model, asked by RETUNING `TileSurvivability` and re-reading the row, which a transcribed range
cannot answer; and three PIXEL probes in a box around the pocket — hatch and contour present close
in, hatch gone and contour still present far out, with the fit radius asserted against the gate as an
explicit premise first. The pixel probes are boxed rather than whole-frame because a targeted box
makes the ABSENCE claim sharper (the hatch is asked for exactly where a lethal hex is being drawn) as
well as thousands of times cheaper in GDScript. The last six are the LETHAL SWATCH's: that the row
asks for a hatched swatch rather than a solid block, that its colour, angle and edge are the very
`MapView` constants the map's own passes draw with (a PNG shows the swatch but cannot say the lines
were struck from the same constants — a transcribed copy renders identically and drifts later), and
that the opt-in did not leak, every other row here and on a channel that predates the kind keeping
the default solid.

Sabotage-verified in four runs, each restored: removing the two draw calls fails the three pixel
claims; forcing the hatch past its gate, hardcoding the legend's degrees and making
`has_temperature_data` answer true fails the LOD, retune and negative-roster claims (and three
PRE-EXISTING roster assertions besides, which is the registry's own guards policing the new row);
painting the swatches from the forage ramp and formatting the rows as fractions fails the three
legend-parity claims; and making `has_temperature_data` answer false fails the positive-roster claim
and cascades through the rest, the channel then being unpaintable. The swatch's six took two more:
reverting the row to a solid kind with hand-written colour, angle and edge (4 fail), and leaking the
hatched kind onto a temperature ramp row AND a forage row (2 fail, one per leak guard).

Also the four **ANNOTATION states**, added by the
`AnnotationRenderer` extraction because that family had **no fixture at all** and so no refactor of
it could be pixel-checked. **Three remain; there were four.**

`map_trade_overlay` and its whole fixture (`_trade_link` / `_trade_links` / `_snapshot_trade_overlay`
/ `_tile_entity` / `_entity_tiles` and the `TRADE_*` consts) went with the trade-link overlay itself:
the sim publishes no link network, so the frame covered a draw that is handed the empty set on every
live frame (`overlay-channels.md` → "RETIRED", `docs/plan_contact_and_logistics.md`). Issue #232's
route-network overlay is what earns a frame back here, and it will need its own fixture rather than
this one restored — the retired one addressed endpoints by tile ENTITY through `tile_lookup`, which
is why it was the only flat-backdrop state publishing a `tiles` array.

**`map_crisis_annotations`** (all four shapes the draw can produce in one frame: a
multi-hop path in the `PackedInt32Array` wire form, a multi-hop path in the Array-of-`[col,row]`
form, a single-tile halo+core marker, and a single-tile marker with an unknown severity — the
`CRISIS_COLOR` fallback — and no label; the `crisis` channel is selected AFTER the snapshot, because
`display_snapshot` clears the active overlay every time); **`map_terrain_highlight`** (the Terrain
tab's highlight tool on the four-band biome map, so the MATCHED band and the three UNMATCHED ones
are both in frame); and **`map_routes`** (three multi-hop turning order paths covering
`faction_color`'s ID form, its legacy NAME form and an unknown faction's amber default, plus a
one-waypoint order the draw must bail on). They run LAST, each clearing its own state afterwards,
and they switch the canvas back to `DEFAULT_CANVAS_SIZE` (the river states leave the pasture aspect
pinned).

**THESE FOUR PROVE "UNCHANGED", NOT "CORRECT"** — they were written AFTER the code they cover, so
they encode current behaviour including any bugs in it. That is exactly the right tool for a
decomposition safety net and the wrong one to mistake for a correctness test; the same caveat
applies to any fixture added to protect a refactor rather than to pin a decision.

**It carries the HANG GUARD** (`tools/preview_watchdog.gd`, a `Watchdog` node in `map_preview.tscn`;
`test-harnesses.md` → `tools/preview_watchdog.gd`). `_settle` is its sign of life and `_finish` disarms
it. A parse error in `map_preview.gd` is killed at 181 s with `FAIL watchdog` and exit 1, instead of
idling forever.

**It PINS ITS CANVAS AND WAITS FOR THE WM** — the `blend_probe` treatment (`_pin_canvas` /
`_ensure_canvas` from `_settle` / the `_capture` geometry guard / `CANVAS_PIN_MAX_FRAMES`), because
`project.godot` opens MAXIMIZED and macOS applies — and RE-applies — that asynchronously, so the
bare `get_window().size = …` + two `process_frame`s it used to do in `_ready` was a RACE it mostly
LOST: measured on a clean run, **33 of 41 saved frames came out at the monitor's 3840×1050 instead
of the intended 1000×800**, and the four earliest states flipped between the two from run to run.
`_canvas_size` (not a const) tracks the per-state canvas, so the aspect-matched pasture/forage
states still switch to `PASTURE_WINDOW_SIZE` via `_set_canvas` — MapView is cover-fit, so a
mismatched aspect CROPS the very distribution those states exist to show — and, as before, never
switch back.

**`content_scale_size` / `content_scale_factor` are deliberately NOT pinned here** (blend_probe pins
both for its 1:1 canvas): `project.godot` stretches `canvas_items` with an `expand` aspect, so
pinning them would re-project EVERY frame — a mass pixel change, not a race fix. That is also why
the `_capture` guard measures the **window-sized canvas** rather than copying blend_probe's
viewport-rect test: with content scaling live the captured image matches the WINDOW (1:1 measured),
while the viewport's logical rect is the `expand` projection and matches neither (a 1000×800 window
reports a 1920×1536 rect), so a viewport-rect guard here could never be satisfied.

**It also FREEZES ANIMATION TIME** (`Engine.time_scale = 0.0` in `_ready`), which is what closes the
last 14: with the canvas pinned, the only remaining run-to-run difference was genuinely ANIMATED
content — the 11 `map_rivers*` frames (the shader's `TIME × river_flow_speed` channel scroll) plus
`map_quarry_targeting` / `map_expeditions` (the `delta`-driven targeting and awaiting-expedition
pulses).

**The frame set is consequently a STRICT BIT-IDENTITY REFERENCE — 72/72 frames byte-identical across
runs** (verified over consecutive runs, most recently while fixing the herd trail's seam handling —
which added no states, the count having read a stale 65 since some run before that, as it had read a
stale 62 before that; note the harness has 54 `_save` CALL SITES and saves 72 frames, because
several states save inside a loop, so the two numbers are not meant to match), which is the property
the decomposition passes rely on: a frame that varies cannot be pixel-diffed to prove a refactor
changed nothing.

**The cost is that every animation renders at a FIXED PHASE** rather than wherever the clock landed,
so those 14 frames moved once when it landed (a deliberate re-baseline; the other 42 are
byte-identical with or without it).

**Freezing at phase 0 erases nothing, and that was checked against the draw code before it was
taken** — both pulses use the `0.5 + 0.5 * sin(t)` idiom, so `t = 0` is the MIDPOINT, not zero
amplitude (the awaiting ring draws at 1.46× radius / 0.65 alpha, the quarry glow at 0.60× / 0.675),
and the river's phase is a UV OFFSET whose coverage alpha is a purely geometric `smoothstep`, so
channel, banks and taper are untouched.

**If a future animated element is added, re-check it the same way**: an amplitude term (`A ·
sin(t)`) WOULD vanish at phase 0, and a frame that is deterministic because its subject disappeared
is worse than one that varies.

**A THIRD determinism source was the DEVELOPER'S OWN PREFS FILE**, and it is the
`band_panel_preview` / `ui_preview` config-isolation bug wearing a different hat: `ClientSettings`
is an autoload that has already loaded the real `user://client_settings.cfg` by the time `_ready`
runs. When it was found, `MapView.zoom_step` scaled `ZOOM_BUTTON_STEP` by `zoom_speed_multiplier`,
so every state reaching its zoom through `zoom_step` (the three
`map_rivers_join`/`_head_minor`/`_midchain` close-ups and both `map_swim_*panzoom` frames) rendered
at a DIFFERENT zoom on a machine whose Options slider had been moved: measured at the slider's max
(3.0), `RIVER_JOIN_ZOOM_STEPS × 0.5 × 3.0` asked for 4.5 and was CLAMPED by `MAX_ZOOM_FACTOR`, so
those frames silently tracked the cap rather than the 3 steps their const names.

**That mechanism is GONE** — the rail is now a snapped ladder that ignores the slider entirely (see
`map-renderers.md` → Zoom rail), and no state here currently reaches a scaled input path — so the
pin is now PRECAUTIONARY rather than load-bearing for those five frames.

**It stays**, by the same "state the condition, never inherit it" rule as the fog line one row
above: the next state to use a continuous zoom path would silently re-acquire the bug. `_ready` pins
`zoom_speed_multiplier` / `pan_speed_multiplier` to their `*_DEFAULT`s by assigning the MEMBERS
DIRECTLY — never the setters, which `_save` over the player's own file.

**A FOURTH source was the OS CURSOR**, the treatment `blend_probe` already carried and this harness
did not: it renders in a REAL window, so `MapView._unhandled_input` picked up the pointer and drew a
faint HOVER hex outline into whichever frame was rendering. Measured here, `map_riverine_split` came
back with a brightened hex outline on ~1 run in 5 — **319 pixels at a max channel delta of 37**, on
a DIFFERENT hex each time, i.e. far too small to catch by eye and easily large enough to break the
byte-diff. `_ready` now calls `_map.set_process_unhandled_input(false)`; three consecutive runs
after it are 62/62 identical.

**The lesson generalises: a harness that renders in a real window must drop input, not try to park
the pointer.** Also state **`map_max_zoom`** — the OTHER END OF THE ZOOM RAIL, added with issue
#375's raise of `MAX_ZOOM_FACTOR` from 4.0 to 7.0. Every other state renders at the cover fit
(`MIN_ZOOM_FACTOR`), so nothing judged the cap; this one sits at exactly `MAX_ZOOM_FACTOR`
(referenced through `MAP_VIEW`, never a literal) with textured terrain + edge blending, the worked
band's per-source yield labels, and BOTH marker families, then centres the band hex — at the cap the
viewport holds a handful of hexes, so an unpanned frame is an arbitrary corner with none of the
subject in it.

**The GRID is the load-bearing choice**: `zoom_factor` is a multiple of the COVER FIT, so what 7×
means in pixels is decided by the grid, and `MAX_ZOOM_GRID` therefore mirrors `MapSizes`' SMALLEST
offered map (Tiny, 56×36) — the smallest map has the largest fitted radius, hence the most magnified
terrain texture the rail can reach in a real game. A bigger grid would flatter the cap; this
harness's own 16×12 grid would slander it (one hex comes out WIDER THAN THE VIEWPORT, so every label
and marker falls off-frame and the state judges nothing). A `push_warning` fires if
`last_hex_radius` drifts from `base_hex_radius × MAX_ZOOM_FACTOR`, so the state cannot silently stop
sitting at the cap the way `map_band_yield_farzoom` once stopped guarding the LOD gate. It shares
`_snapshot_work_on_grid(w, h)` with that LOD state — one fixture, the same subject at the two ends
of the rail.

**A PNG-LESS `_assert_zoom_ladder` block rides after it** (no `_save`, deliberately, so the frame
count stays 62 and the bit-identity claim is untouched): six assertions that the rail's LADDER holds
— an on-rung click moves exactly one rung in each direction, an OFF-GRID start (mid-way between two
rungs, so neither a round-up nor a round-down bug can pass by luck) SNAPS to the adjacent rung in
the direction of travel, and a click at either limit is a clean no-op. It also prints the ladder as
a player walks it (`1.0 → 1.5 → … → 7.0`). A picture could never carry these claims — every rung
renders as a plausible map — and the harness pins the speed slider, so an assertion is the ONLY
thing here that can see the rail regress **THE WORKED-BAND FIXTURES STATE A HARVEST FLOOR, AND TWO
DIFFERENT ONES.** Every yield label ends in its assignment's floor ZONE mark
(`BandOverlayRenderer._entry_floor_glyph`), so these fixtures are the only thing deciding which
marks the frame set ever renders — and they carried the retired `policy` stance strings (`sustain` /
`deplete`), which no client code reads, long after `band_panel_preview` had migrated. Every row
therefore fell through to `DEFAULT_HARVEST_FLOOR` and the frames were frozen on ONE glyph. They now
carry `WORK_PEAK_FLOOR` / `WORK_DRAWDOWN_FLOOR` (0.15, the floor
`band_panel_preview.LEGACY_STANCE_FLOORS` maps `deplete` onto), split across both the flat-grid
fixture and `_snapshot_work_on_grid`, so `map_band_work` reads `+0.48 ♻` beside `+0.27 ⚠ ⇊` and
`map_max_zoom` draws both marks large.

**A SECOND PNG-LESS BLOCK, `_assert_work_floor_marks`, is what stops it regressing to
one-glyph-everywhere**: it asks the RENDERER (`_entry_floor_glyph`) rather than the fixtures' floats
— the fixtures differing is the premise, not the claim — and makes TWO assertions, that the rows
render at least `WORK_FLOOR_MARKS_MIN` (2) DISTINCT marks and that none resolves to `""`. Both
sabotage-verified and they fail independently: pinning the glyph to the peak zone fails the first
alone, resolving an unknown zone fails both.

**Writing it exposed a live defect** — the retired on-tile pill re-resolved its already-resolved glyph
through `FoodIcons.for_policy`, so the map had drawn NO harvest mark at all (`overlay-channels.md` →
"The floor MARK is resolved ONCE"); the before/after frames were byte-identical until it was fixed,
which is exactly how a one-glyph frame set hides a no-glyph one. `map_band_yield_farzoom` is
deliberately NOT in the changed set: it LOD-suppresses every label, so a floor it cannot draw cannot
move it.

**A THIRD PNG-less block rides beside them, `_assert_yield_label_component`** (issue #449): the
label has room for exactly ONE rate, so WHICH account it states is the whole claim, and `+0.00` and
`+0.40 fodder` are the same badge at map scale. It asks `BandOverlayRenderer._yield_label_rate_text`
directly — the choice is split out of the composer for that reason, a draw call rendering to
a canvas nothing can read a glyph back off — over values rather than a fixture, and pairs every
fall-through with the case that must NOT change: food still leads wherever there is food (which is
what stops "always show fodder" passing), food still leads a source paying food AND a material,
fodder still beats a material in the wire's own order, and a source paying into no account at all
still prints its food zero. (A TRADE branch sat between food and fodder and won the slot ahead of it;
arc #527 retired that account, and its follow-up put MATERIALS at the END of the cascade instead —
`food → fodder → materials` — so an inedible quarry states `+0.22 hide` rather than falling through
to the zero.) `_entry_materials` is asked beside `_entry_fodder`, for the same reason: a
fall-through is unreachable if the entry's vector is never read, and neither has a realized fallback
to make. `_entry_fodder` is asked beside them,
since the fall-through is unreachable if the entry's feed rate is never read — and it has no
realized fallback to make, fodder being plant-only.

**A THIRD WORKED FORAGE TILE RENDERS THE LABEL, because the guard's claim is not the frame's**
(`FODDER_FIELD_*`, a sown hay Field paying feed and no provisions). The guard pins
WHICH account fills the one slot; only a frame can say whether the chosen STRING fits beside its
neighbours, and `_draw_pill_plate` sizes to the measured run rather than clipping, so a label that
spans hexes overdraws an adjacent marker with every assertion green — the class
`map_band_label_overlap` exists for. Measured on `map_band_work`: the plate is **67px against a 74px
hex-column pitch**, i.e. just inside its own hex's band, against 49px for `+0.27 ⚠ ⇊` (the 47px
`⇄+0.22 ⇊` it was also measured against went with arc #527's retired account).

**The 2.5× figure that motivated the state is wrong — it is 1.4×** — and the reason is the plate
rather than the text: padding is a fixed fraction of the font size, so it does not scale with the
run. Nothing is overdrawn on any of the four frames. It sits three hexes west of forage tile B on
the same row, deliberately NOT touching it: two adjacent hexes' labels crowd each other whatever
they say, so an adjacent pair could not separate the plate's own REACH from ordinary neighbour
crowding

### `_assert_selection_outline_wraps` — the selection outline at the SEAM, read off the pixels

A **PNG-less** block riding the `map_travel_seam` fixture (it repans the camera, so it comes after
the frame it borrows the snapshot from; the next state's `_fit_map_to_view` puts the camera back).
It pans half a map width so the low columns' WRAPPED copies sit in the middle of the frame, converts
the centre pixel to a tile the way a click does (`_point_to_offset`), and makes three assertions: the
PREMISE that the probe really is over a wrapped copy — without it the other two pass on any map at
all — then, deselected against selected, that ink appears **inside the clicked hex's own box** and
**nowhere else in the frame**.

**It reads pixels because a geometry assertion could only re-ask `_hex_center_wrapped` the question
the draw asks it**, and would stay green the moment the draw stopped calling it — which is precisely
the regression. Sabotage-verified: reverting `_draw_tile_selection_highlight` to the unwrapped
`_outline_hex` reports **0 px changed anywhere in the frame**, i.e. the reported bug exactly — a
click that draws nothing at all. The box is **two radii** around the pressed pixel, since the press
lands anywhere inside the hex and the outline reaches a full radius past it on the far side; at one
radius the ring is split and the "inks nothing else" half fails on the outline's own far edge.

**It saves no PNG and moves none** — the frame set was byte-identical across the fix, the outline
being unwrapped and wrapped to the same place on every non-wrapping fixture here.

### `_assert_herd_draws_no_trail` — a herd is drawn from the CURRENT snapshot alone

Issue #215 deleted the client-side herd breadcrumb (`MapView.herd_trails`); a herd's trail is now the
road rows its Migrate legs wear in (`roads.md`, frame `map_herd_corridor_trail`). This PNG-less
block, run right after that frame, guards the deletion: it walks one herd down the corridor column
one `display_snapshot` per step, captures, then shows the same FINAL snapshot to a map just put
through `reset_world_state` and captures again. Any differing pixel is ink the walk left behind —
exactly what the breadcrumb drew — so the claim is **0 px differ**.

**A diff of zero also passes when the herd draws nothing**, so a liveness half comes first: the
fresh frame must differ from the same snapshot with its `herds` emptied (the marker's own ink, 170 px
at the cover fit). The fixture carries no `routes`, so no road ink can mask or fake either half.

A draw fed by ACCUMULATED state is invisible to a single-snapshot PNG whatever else it renders — the
breadcrumb had no frame at all until a seeded probe covered it — and this multi-snapshot walk is how
the absence of such state is covered. `map_preview`'s other accumulator (`culture_layer_map`) is in
the position the breadcrumb was.

**It saves no PNG**; it ends on the herd-less snapshot and the next state re-fits the camera.

### `map_deny_highlight` / `map_trade_highlight` — the verb sheets' PASSIVE highlight (issue #529)

An open Deny or Trade sheet highlights every target its pick would accept, with NO pick armed
(`targeting.md` → "THE BAND VERBS' TARGET IS THE LAST STEP"). Both states set the passive descriptor
straight after `map_quarry_targeting` and clear it again, so no later frame inherits it:

- **`map_deny_highlight`** — `need: "herd"` at the denial raid's `QUARRY_NO_REACH_BOUND`, so BOTH herds
  of the quarry snapshot glow (a hunt pick glows only the far one). Asserted: the overlay is drawn but
  `is_targeting_active()` is false; `MapView.targeting_click_captures` takes a click on either glowing
  herd and refuses one on an empty hex.
- **`map_trade_highlight`** — `need: "tile"` with an explicit `TARGETING_HIGHLIGHT_TILES_KEY` set of one
  hex, ringed the herd glow's way. Asserted: a click there is captured, a click on a herd or the band's
  own hex is not.

Both rings pulse off `delta`, so both frames rely on the frozen animation time above.

### `map_expedition_art` — the expedition markers' bundled art

One party per mission beside the band: scout, deny, trade, station and envoy wear their
`ExpeditionSprites` art in the disc and ring, and the trade party is AWAITING so its orders pulse
draws over an art face. Asserted: scout, deny and trade resolve a texture, and station and envoy each
resolve their OWN texture rather than the scout's (an envoy wore the scout's art before it had a
marker branch).

### `map_overlay_picker` — the channel picker OPEN, and the two claims a picture cannot carry

`docs/plan_knowledge_screen.md` §6. The picker is mounted on the MINIMAP, so its `◐` button rides
**every frame this harness saves** — which is also why the migration moved all 65 of them, and why
they were re-read rather than re-baselined. Only this state opens the popover, which is where the
channel list, the `stub data` marker and the legend are; one fixture carries a live ramp channel, a
`placeholder` one and terrain-tag data, so all three render together.

**The popover is IN the capture only because `OverlayPicker` is a `Control` and not a `PopupPanel`.**
A `PopupPanel` is a Window and renders to its own surface — the shipped popover would have been absent
from this frame and unjudgeable. That is the reason for the `TurnOrb` catcher shape, recorded here
because this harness is the thing that would have silently lost.

A block of assertions rides beside it — **count them from a run, not from this line** — and the
load-bearing ones are the pair no frame can hold: **that a
chosen channel SURVIVES the next snapshot**, and **that a channel the picker did NOT set stands**:

- `_ingest_overlay_channels` clears `active_overlay_key` on every frame it ingests, so without the
  picker's re-apply a chosen channel is painted for one turn and reverts, which reads as a click that
  did nothing rather than as a bug.
- The mirror of it is the one that shipped: re-asserting on `overlay_legend_changed` — which fires on
  every channel change, not just an ingest — made the picker overwrite **every other caller**, and
  `map_pasture`, `map_forage`, `map_hunt_danger`, `map_threat`, `map_crisis_annotations` and the two
  pasture-selection frames all came out as bare terrain. **Every one of them is a plausible picture of
  a map with no overlay on it**, and this harness's own assertions were silent, so nothing but a pixel
  diff against a pre-change render could see it. `overlay-channels.md` → "two signals, two rules" is
  the fix; the assertion here is what pins it.

The **ROSTER's composition** is the third no-picture claim (four plausible names render identically in
any order, and the empty key leading / `terrain_tags` trailing are the two placements
`OverlayChannels` decides). The last one pairs *"a world with no tag data is not offered
`terrain_tags`"* with *"…and keeps the empty key"* on purpose: **the empty key is spelled `""`, so a
one-entry roster and a zero-entry one print identically**, and the absence claim alone is satisfied by
a merge that dropped everything on the floor.

**JUDGE THIS MIGRATION BY A PIXEL DIFF, NEVER BY THE HASH LIST.** The button moves all 65 frames, so
"which frames changed" answers nothing here — capture the PNGs before the change and diff each pair,
where a button-sized bounding box is the expected result and a whole-image one is a real regression.
That is exactly how the stomp above was caught.

**IT DRIVES REAL POINTER INPUT NOW, AND THE CONVERSION IS THE WHOLE TRICK.** `_click_canvas` presses
through `Viewport.push_input` so the GUI pass picks the top control exactly as it does for a player —
which is the only way to test the overlay picker's catcher, a full-screen `STOP` on a layer above its
own buttons. **`push_input` takes WINDOW coordinates and a control's rect is in CANVAS ones**, and
this harness pins a canvas the window does not match, so an unconverted press lands somewhere else
entirely: measured, it missed the bar on every leg and every claim failed with nothing open. The
conversion is `ui_preview`'s `InputProbe.canvas_to_window` — SHARED rather than copied, for the reason
`band_panel_preview` already shares `fixtures_band.gd`, and it made this the second cross-harness
preload in the tree. The third is `fixtures_rung.gd`, which this harness's patch and herd fixtures
derive their `current_rung` through — `_patch_rung_key` / `_herd_rung_key` were local to this file
until the whole client started reading that one field (`test-harnesses.md` → "A fixture's STANDING
RUNG is DERIVED, never typed").

**THE LEGEND IS ITS OWN FRAME NOW, AND `ui_preview` LOST THREE STATES TO THIS ONE.**
`map_overlay_legend` is the legend popover open on the channel menu's own selection, and
`map_pasture_legend` / `map_forage_legend` / `map_temperature_legend` ride the `pasture` / `forage` /
`temperature` states as `_save_overlay_legend`. Those last two were a `print` of the legend dict here and a hand-TRANSCRIBED
fixture in `ui_preview`'s `pasture_legend` / `forage_legend`, kept in step by hope; this harness owns
a real MapView, so it can open the picker on the real builder's rows. `_save_overlay_legend` CLOSES
the popover again — the picker rides a long-lived MapView, so one left open renders in every later
frame. (`ui_preview`'s five `terrain_legend_*` sort-control frames went with the `L` card itself and
have no successor: the sort header was that card's, not the legend's.)

**AND THE CHROME CLAIMS ARE STRUCTURAL, BECAUSE THIS HARNESS HAS NO HUD.** It stands up a bare
MapView, so the minimap takes its FLOATING bottom-right mount and none of the docked CanvasLayers
exist — which means the second reported defect, the popover drawing UNDER the Band/City panel,
renders here as a perfectly correct frame. Two assertions cover it without one:

- The popover's **layer** is compared against `BandCityPanel.LAYER_INDEX` / `EventDockPanel.LAYER_INDEX`
  / `Main.WORKBENCH_LAYER` / `Main.INSPECTOR_LAYER` / `Main.HUD_LAYER` — **those files' own constants,
  never a number written twice** — plus `Main.LOADING_OVERLAY_LAYER` from the other side, so raising a
  dock's layer fails this rather than silently re-burying the popover. `map_preview` therefore
  `preload`s `Main.gd` for its layer roster alone.
- The **position** clamp reserves an edge through `MapView.set_reserved_inset`, exactly as `Main` does
  for the real panel. It reserves the **RIGHT** edge, which is *not* the shipped case: the reported bug
  was a LEFT dock over an embedded minimap, and with the minimap floating bottom-right here a left-edge
  claim passes with the clamp deleted. The near edge drives the same `_play_area()` bound from the side
  a fixture can actually move, and it is **paired with a precondition** asserting the UNRESERVED popover
  really does reach into the strip — without which the probe passes whenever the two positions coincide.

Both were sabotage-verified: dropping the layer to 101 fails the first naming all five surfaces it is
under, and short-circuiting `_play_area()` to the raw viewport fails the second at `1907 <= 1425`.

## `tools/blend_probe.gd` / `.tscn`

Dev-only **edge-blend probe rendered at the GAME's on-screen hex radius** — the other harnesses
*fit* their grid to the window (r ≈ 83–178) and the blend look is radius-relative, so every
judgement made in a fitted frame was wrong. Pins a 1:1 1920×1080 canvas + a grid sized so
`_fit_map_to_view` lands on the target radius (it prints the achieved radius and warns if it
drifts).

**Two states:** (1) a **band strip** of flat biomes at r≈45 (desert · prairie · scrub · alluvial ·
tundra · salt flat — every adjacent pair is a flat↔flat seam) → `blend_bands_*.png`; (2) **ISOLATED
prairie hexes surrounded on all six sides by dark rocky soil** at **r≈75** (the user's on-screen
size) → `blend_isolated_shipped.png` + one full frame & native-res close-up per tuning variant + a
labelled contact sheet (`V6_*.png`).

**State 2 is mandatory for any blend change**: a straight band seam looks fine even when the blend
is tearing holes in hex interiors — only a surrounded hex exposes it (that is how the shredding
regression shipped).

**Two more states (V7, water↔water):** (3) an irregular **deep-ocean region embedded in continental
shelf** (plus isolated deep hexes) at r≈77 → `V7_water_W1.png` (water on the shared LAND levers —
still a soft-edged hexagon) vs `V7_water_W2.png` (the shipped `water_blend` block — the silhouette
dissolves); (4) a ragged **coast** frame with a single water id → `V7_coast_unchanged.png`, the
**bit-identical reference** any blend-eligibility change is pixel-diffed against (it must not move
the shoreline).

**Two more states:** (5, V8) the water patch rendered **FoW OFF vs FoW ON** (a mix of active +
discovered hexes, nothing unexplored) → `V8_water_fow_off.png` / `V8_water_fow_on.png` — the FoW
tint comes from a **per-hex, NEAREST-sampled vis-map**, which used to make every discovered↔active
adjacency a **hard hex-shaped tint boundary that is not a terrain seam**. Any "hard straight edges
are back" report must be checked against this pair BEFORE the blend is touched. This is also the
frame the **FoW boundary softening** is judged on (see Fog-of-war softening: the steps must be gone,
pure states unchanged); (6, V10) the shipped **shoreline profile** on the ragged coast at r≈75,
rendered against TWO land biomes → `V10_shore.png` + `V10_shore_closeup.png` (prairie) and
**`V10_shore_dark_land.png` + `V10_shore_dark_land_closeup.png`** (rocky_regolith). The close-ups
are where the "is there a hard line anywhere on land→sand→foam→water?" call is made (the downscaled
full frame hides a 1px line; see Shoreline), and **the DARK-land one is decisive** — prairie's tan
hides sand-vs-land contrast and masked an invisible-beach bug through several passes, so never judge
the beach on prairie alone. `_render_variant(overrides, name, crop…)` overrides any `terrain_config`
lever (incl. the nested `water_blend` / `shore` blocks) live, which is how the shipped values were
swept.

**One more state (8, W): the FoW hex-step BEFORE vs AFTER the boundary softening** — one camera, one
terrain, one visibility map, only `fow_softness` varying → `W_fow_off.png` (FoW off, the
terrain-only reference: the deep-ocean blob's edges are already soft, which **exonerates the
blend**), `W_fow_on.png` (softness `0` — reproduces the **unsmoothed per-hex tint**, i.e. the hard
hexagonal brightness steps), `W_fow_fixed.png` (the shipped softness — steps gone, mist preserved).
Each also dumps a `_closeup` and, decisively, a **`_same_terrain`** crop straddling hexes **(4,3)
Active / (3,3) Discovered — BOTH continental shelf**, so the only thing that can draw an edge
between them is the FoW tint. That crop answers any "hard straight edges in open water, even between
hexes of the same terrain" report.

**One more state (9, X): the DARK-WATER report on REAL game terrain** → `X_dark_water.png` +
`X_dark_water_closeup.png`, rendered from a **verbatim 14×10 window of a LIVE snapshot's id-map**
(`X_WATER_IDS`), FoW OFF, r≈75. The synthetic water states (3/5/8) never reproduced the "dark
patches of open water with hard full-hexagon edges" report because their deep-ocean region is ONE
clean ragged blob; the real ocean is **salt-and-pepper** shelf/deep, and a lone deep hex ringed by
shelf can only read as a dark HEXAGON.

**Any "dark water hexagons" report must be rendered on THIS state** — a synthetic blob will not show
it. It is the frame the water **depth field** (see Edge Blending → water) was verified against.

**One more state (10, L): the PER-WATER-TERRAIN shore profile on a SMALL INLAND SEA** →
`L1_current.png` / `L2_no_wisp.png` / `L3_half.png` / `L4_tenth.png` (+ `*_full.png`), a 7-hex
`inland_sea` lake in a field of **dark rocky_regolith** (prairie's tan camouflages both sand and
foam) at r≈75, one camera/crop across all four. `_render_lake_variant` overrides the inland_sea
entry's `shore_profile` in the live config and calls
`TerrainTextureManager.rebuild_layer_shore_map()` — the sweep for choosing a lake's coast (now in
the three-scale scheme; **L3 IS the shipped lake**, `sand 0.5 / foam 0.5 / wisp 0`, and L4 = the
whole profile scaled so its OUTERMOST reach, `wisp_center + wisp_half` = 0.68·r, lands at ~0.10·r →
0.147).

**The harness disables `MapView._unhandled_input`** — it renders in a REAL window, so the OS cursor
otherwise drew a faint HOVER hex outline into the frames, a run-to-run difference of a few thousand
pixels that silently defeats the pixel-diff the coast states exist for. With it off, consecutive
runs are **byte-identical**, so `V7_coast_unchanged.png` / `V10_shore*.png` are usable as strict
bit-identity references.

**One more state (11, H): ROLLING HILLS "cut off at the hex edge"** → `H_*.png`, a `rolling_hills`
(24) blob + **isolated** hills hexes + an **isolated alpine (26)** hex in a field that is dark
`rocky_reg` west / tan `prairie` east, at r≈75 with the **hex grid overlay OFF** (a drawn hexagon
would answer the very question under test). Frames: `H_before` (the artifact), **`H_base_only`**
(peaks skipped by pushing `peak_min_radius` above the render radius — isolates the BASE floor, and
is what proved the cut is the rugged base hexagon, **not** a weak mound overhang), `H_peaks_only`
(the amplified `before − base_only` pixel diff = the peak pass's exact footprint: it shows the
mounds DO overhang, and that the peak **cast shadow darkens the whole neighbour hex**, a second hard
hexagon), and the candidate fixes `H_fix_overhang` / **`H_fix_base`** (`blend_rugged_land`) /
`H_fix_both`. Each renders a full frame + a seam close-up + the **isolated-hex** and **alpine**
close-ups (the mandatory shred checks). `H_gate_bands_full` / `H_gate_coast` re-render the flat↔flat
strip and the coast with the rugged gate ON — they must byte-compare **identical** to
`blend_bands_full` / `V7_coast_unchanged`.

**One more state (12, R): the RUGGED-GATE SWEEP** — `blend_rugged_land` is GLOBAL, so shipping it
lets EVERY rugged biome's base floor blend, and the failure mode is SHREDDING. R renders **each
rugged biome as an ISOLATED hex** (even col + even row ⇒ never adjacent to another subject) in TWO
fields, each **gate OFF vs gate ON** so every biome is a controlled A/B: `R_flatoff_*` / `R_flat_*`
(dark `rocky_reg` west, tan `prairie` east) and `R_ruggedoff_*` / `R_rugged_*` (a field of
`canyon_badlands` — the rugged↔rugged case), plus `R_*_field_full`.

**The gate-OFF pair is not optional**: several biomes' own art (e.g. `karst_highland`'s
semi-transparent overhanging spires) *looks* like neighbour texture leaking into the hex, and only
the A/B tells art from tear.

**One more state (13, S): the PEAK CAST-SHADOW HEXAGONS** — an alpine massif + an isolated
`rolling_hills` hex in a light prairie field, grid OFF → `S_shadow.png` + `_closeup` + `_iso`, and
decisively **`S_shadow_footprint*.png`**, the amplified diff against a `shadow_strength = 0` render
(the cast shadow **in isolation** — the only frame on which "is it hex-shaped? is it still
directional?" can actually be answered, since the semi-transparent mound fringe contaminates every
other measurement).

**Two harness bugs were fixed here and must not regress:** (a) `project.godot` opens the window
**MAXIMIZED** (`window/size/mode=3`) and the WM applies that a few frames into the run — *after*
`_ready` sized it — so the viewport became the whole monitor and every state after the second
silently rendered at **r ≈ 154, not the game's 75** (and the taller states overflowed the canvas,
clipping the close-ups). `_pin_canvas` re-asserts WINDOWED + 1920×1080 on every `_refit`. (b) Lever
overrides now go through **`_override_config`/`_restore_config`**, which **ERASE** a key that was
absent instead of writing `null` back: TerrainRenderer reads levers as `bool(config.get(key,
DEFAULT))`, the default only applies when the key is **missing**, and a present-but-null key reaches
`bool(null)` — a **runtime error that aborts `TerrainRenderer.update_shader_quad` before it pushes a
single uniform**, so every later frame renders with STALE uniforms and lies.

**One more state (14, G): the REAL NEIGHBOURHOOD from the user's screenshot** — the "hills are STILL
cut off, with the rugged gate ON" report → `G_*.png`. State H could not see why: its hills blob sits
in FLAT fields only, so every peak edge in it is a peak↔non-peak one (which the overhang feathers).
G rebuilds the screenshot — a `rolling_hills` blob against `canyon_badlands` (rugged, **no** peak
asset), **`alpine_mountain` (which HAS one → the peak↔PEAK case)**, `high_plateau` (a peak at ~the
SAME elevation as the hills → the near-zero-Δ case), `alluvial_plain`, `rocky_reg` and an
`inland_sea` lake hex — at r ≈ 75, grid OFF. It is the **only** probe state that ships a real
**elevation raster** (`G_ELEVATION_BY_ID` + `elevation_sea_level`): every other snapshot omits the
channel, so MapView falls back to `PEAK_ELEV_FALLBACK` for EVERY hex and **no elevation asymmetry
can be judged in them**. Frames: `G_before` (shipped), **`G_no_peaks`** (peak pass skipped — it
renders the same seam as a soft ecotone, which **exonerated the base blend** and convicted the peak
overlay), `G_no_shadow` (cast shadow off, peaks on — attributes a residual line to the shadow vs the
art), `G_peaks_only` (the amplified diff = the peak pass's exact footprint), each with native-res
crops `_peakpeak` (hills↔alpine, big Δelev), `_sameelev` (hills↔plateau, Δ≈0 → must stay a soft
symmetric cross-fade), `_canyon` (peak↔non-peak — the control), `_lake` (the shoreline — hard BY
DESIGN), `_iso` + `_iso_alpine` (the mandatory isolated-hex shred checks; both sit on the LEFT of
the frame because MapView's minimap CanvasLayer is NOT hidden and a bottom-right crop captures IT).

**It carries the HANG GUARD** (`tools/preview_watchdog.gd`, a `Watchdog` node in `blend_probe.tscn`;
`test-harnesses.md` → `tools/preview_watchdog.gd`), because it HUNG.
- **What happened:** a parse error left the root node scriptless, and a run sat for 20+ minutes printing
  nothing — no frames, no `FAIL`, no status.
- **How it is wired:** `_settle` is the sign of life, and `_finish` disarms it.
- **Verified:** the same parse error is now killed at **181 s** with `FAIL watchdog` and exit 1.
- **Gaps between signs of life:** the longest PNG-less assertion blocks settle between their captures, so
  no gap comes near the 180 s limit.

**A `--only=` state filter** (`scripts/preview.sh res://tools/blend_probe.tscn -- --only=G`, or
`--only=1,4,G`; keys are `<number>/<letter>`, no filter = every state) renders one state instead of
all 14 — a diagnosis loop re-renders one state many times.

**A third harness bug was fixed here and must not regress:** `project.godot` opens the window
**MAXIMIZED** and macOS applies — and **RE-applies** — that asynchronously, many frames in, so a
fixed pair of `process_frame`s is a RACE that does not stay won. A filtered run puts a
radius-critical state FIRST and it fitted at **r ≈ 154, not the game's 75**; a re-maximize BETWEEN
two frames of one state rendered them at different resolutions (the pixel-diff then dies on a size
mismatch); and one DURING a crop sequence made the captured image the monitor's while the viewport
still reported the pinned size (`content_scale_size` pins the viewport, so **only
`get_window().size` can see the maximize**) — the crop then landed off-frame as a 686×1 sliver.
`_ensure_canvas` (called from `_settle`) re-pins and WAITS on the window; `_capture` re-draws until
the captured geometry is the canvas's (or an integer HiDPI multiple) instead of silently saving a
bad frame.

**A FOURTH determinism fix closes that arc, and it is what makes the set a STRICT BIT-IDENTITY
REFERENCE: ANIMATION TIME IS FROZEN** (`Engine.time_scale = 0.0` at the top of `_ready` — the same
treatment `map_preview` got, and taken for the same reason). With the canvas pinned, animated
content was the ONLY remaining run-to-run difference, and it left the set at **205 stable frames and
25 that drifted**: the `BANK_*` state is the only one here carrying a navigable river, hence the
only consumer of the shader's `TIME * river_flow_speed` channel scroll. Frozen, the whole set is
**230/230 byte-identical across runs** (verified over three consecutive runs) — the property every
MapView decomposition pass leans on, since a frame that varies cannot be pixel-diffed to prove a
refactor changed nothing, and the reference any NEW fixture gets judged against.

**The cost is that animation renders at a FIXED PHASE**; it moved exactly the 25 `BANK_*` frames
once, a deliberate re-baseline, and **the other 205 were byte-identical with and without it**
(measured — the prediction was made first and held: every bit-identity reference,
`V7_coast_unchanged` / `V10_shore*` / `H_gate_*` / `blend_bands_*` / `blend_isolated_shipped`, moved
0 bytes, as none contains a river).

**Freezing at phase 0 erases nothing, and that was checked against the shader before it was taken**:
`terrain_blend.gdshader` reads `TIME` in exactly TWO places (the edge-class river pass and the
navigable-channel pass) and both enter identically as a **UV OFFSET** into the `river_tex` sample,
while every term deciding whether water DRAWS is purely geometric — the channel `alpha` and the bank
`bank_alpha` are both `smoothstep(-river_softness, river_softness, <signed coverage>)` and
`class_mix` comes from coverage differences — so channel, banks, taper and corridor blend are
untouched and only which texels of the water art land where is pinned (confirmed visually on
`BANK_shipped` + `BANK_shipped_iso_dark`). This harness has no time-dependent GDScript of its own
(no `Time.` reads, no tween, no pulse), and `_settle` waits on `process_frame`, which still fires at
`time_scale` 0.

**RE-CHECK RULE for anything animated added later** (the same one `map_preview` carries): an
AMPLITUDE term (`A * sin(t)`) VANISHES at phase 0 and a frame that is deterministic because its
subject disappeared is worse than one that varies, whereas an offset or a midpoint idiom (`0.5 + 0.5
* sin(t)` → 0.5 at t = 0) survives — classify the new term before trusting the freeze.

**The water surface was classified that way when it landed** (`terrain-blend-shader.md` → Water
surface): it is the third reader of `TIME`, and every one of its terms is an offset — the waves a UV
scroll, the chop and the shore pulse positions on their noise fields' time axis — so phase 0 still draws
them. The set stayed bit-identical run to run (308/308 across consecutive runs with state 29 in it).
States 29 and 30 reach other phases through the `water_time_offset` uniform, not by un-freezing the
clock.

**One more state (15, D): the THREE-SCALE shore profile — CLIFF vs BEACH vs LAKE, and the MIXED
coast** → `D*.png`, the ragged coast against **dark `rocky_reg`** (prairie's tan camouflages both
sand and foam) at r≈75, **grid overlay OFF**, one camera/crop per comparison set.
`_snapshot_coast(shore_id, water_id)` now takes the SEA's id, which is what selects the
`shore_profile` under test. Frames:

**`D1_cliff`** (`deep_ocean` meeting land — NO sand anywhere, big surf, and the full-strength surf
peak must still conceal the base's own step at the waterline, since there is no sand out there to
hide it); **`D2_shelf_C1/C2/C3`** (the shelf's muting ladder, `foam_scale` 0.85/0.75/0.65 ×
`wisp_scale` 0.5 — the surf's measured footprint falls 18.0k → 15.8k → 13.9k → 12.2k px against the
cliff's; **C2 ships**); **`D3_mixed_coast`** — THE DECISIVE FRAME: a `deep_ocean` hex and a
`continental_shelf` hex **adjacent along ONE coastline**, both touching the same land
(`_snapshot_mixed_coast` swaps the sea by row), where a nearest-water PICK would jump the profile at
their bisector and make the sand appear along a **hard line**; the weighted-mean profile field must
instead **fade the beach in** along the shore (measured: the land-pixel difference vs `D1_cliff`
ramps from 0.00 over ~220px ≈ 3 hex radii — not a step); and **`D4_lake_unchanged`** (the lake,
shipped config — the two-lever → three-scale migration must be a no-op).

**One more state (16, SURF): THE BRIGHT WHITE SHORELINE OUTLINE** → `W_*.png`, the state the
**waterline base cross-fade** + **`foam_opacity`** were built and chosen on (r≈75, grid OFF; the
archipelago frames also render at **r≈30 — map scale**, which is the zoom the complaint was made
at). The report was that the surf reads as "an obvious bright white outline on most land". Every
frame uses the **MIXED coast** (`_snapshot_mixed_coast`: deep_ocean CLIFF in the north rows,
continental_shelf BEACH in the south, both against **dark rocky_reg**) so each rung is cropped on
**both coast types at once** (`_cliff` / `_beach`) — they fail differently. Frames: `W_base` (the
shipped near-white ring — the complaint, and it is unmistakable); **`W_optA_1/2/3`** (option A, the
**recolour-only** ladder: still an OPAQUE ring, just greyer — rendered so the "just make it grey"
idea can be *seen* to be insufficient); **`W_optB_1/2/3`** (option B's `foam_opacity` ladder
0.35/0.55/0.75 on the cross-fade + muted colour; **0.55 ships**); and **THE MAKE-OR-BREAK PAIR —
`W_step_control` vs `W_optB_step_check`**, the CLIFF coast with the **foam disabled entirely**
(`foam_opacity 0` kills surf *and* wisp): the control (cross-fade also off) shows the **raw base
step — a razor-straight hex-edge cut**, which is what the opaque foam was hiding all along, and the
step check must show it GONE.

**Any change to the surf must re-render that pair** — a translucent surf over a live base step is
exactly the bug that broke this shoreline four times. `W_step_wl_1/2/3` is the `waterline_width`
sweep it was chosen on (0.08 dissolves the step, **0.14** reads as a wet-rock rim, 0.20 ghosts land
pebbles out to sea).

**Judge the step check at 4× magnification** — at 1:1 the cross-fade and the razor step look nearly
identical, and the first (too-narrow) cut was wrongly passed by eye before the magnified strip
caught it. `W_base_wide` / `W_optB_wide` (+ `_farzoom`) are the **archipelago**
(`_snapshot_archipelago` — islands on a lattice, alternating shelf-ringed BEACH coasts and
deep-touching CLIFF coasts, so both types are in one frame; deterministic and grid-size independent,
so the same map renders at r≈75 and at map scale):

**`W_base_farzoom` vs `W_optB_farzoom` is the frame that actually answers the complaint.** **One
more state (17, BANK): the NAVIGABLE-RIVER BANK CORRIDOR reading as a CHAIN OF HEXAGONS** →
`BANK_*.png`, the state the per-terrain **`blend_profile`** (see Edge Blending) was diagnosed and
chosen on. A navigable hex is a silty **bank** whose `blend_class` is `flat`, so the flat↔flat
interlock IS eligible on its land edges — and a shader probe (tint the mix factor `t` on id 37)
confirmed it **FIRES**: this was never a gate/eligibility bug, and no amount of re-checking
`blend_class` or the water gates will find one. It is a LOOK failure — the global ecotone is
~`0.35·r` wide and near-straight, which is invisible between two tan grasslands and glaring between
grey gravel and orange grass. The frame renders the corridor (a real `river_channel` chain, so the
water draws) at the game's **r ≈ 75** crossing a field that is **floodplain (9, luma 58) in its west
half and prairie (11, luma 112) in its east** — **both ends of the brightness range a river corridor
actually touches, in ONE frame**, because the bank is *darker* than prairie but *brighter* than
floodplain and a fix tuned against only one of them fails on the other. Plus an **ISOLATED bank hex
in each field** (the mandatory shred crops — a corridor seam cannot show a torn interior; they sit
in the TOP rows because a bottom-right crop captures MapView's minimap). `_render_bank_variant`
sweeps the profile live via `_set_blend_profile` +
`TerrainTextureManager.rebuild_layer_blend_map()`:

**`BANK_off` is the NEUTRAL profile — i.e. the BEFORE**, the shipped global levers, in the same
camera, and it reproduces the report exactly. `BANK_v1/v2/v3` are the ladder (**v2 = 2.6/2.2/2.6
shipped** until state 28 retired it; v1 still traces the hexagon, v3 dissolves the bank) and `BANK_shipped`
is config's — now neutral, so it renders as `BANK_off`. This fixture's tiles carry no `underlying_terrain`,
so its navigable hexes still render and key on the bank layer; no live map can reach that state.
`scripts/preview.sh res://tools/blend_probe.tscn` (or `-- --only=SURF` / `-- --only=BANK`)

**One more state (22, ECO): ALLUVIAL ↔ PRAIRIE, every edge orientation in one frame** → `ECO_*.png`,
the live report of a prairie hex between two alluvial hexes whose seams (the vertical E/W ones worst)
read as razor hexagon edges. At r ≈ 75, **grid overlay OFF** (restored after), a prairie field (west)
meets an alluvial field (east) along a column split — in odd-r that boundary alternates a vertical
E/W edge with a diagonal NE/SE pair, so it zigzags through both orientations — plus an ISOLATED
alluvial hex in the prairie and an ISOLATED prairie hex in the alluvial (the screenshot's own
configuration, and the mandatory shred checks; an isolated hex also meets its field across all six
edges, so vertical and diagonal edges of ONE hex compare directly). Each rung saves the full frame
and `_iso_alluvial` / `_iso_prairie` / `_split` crops; `ECO_sheet_iso_prairie` puts every rung's
isolated-prairie crop side by side. **`ECO_off` is the neutral profile, i.e. the global levers — the
BEFORE**; `ECO_v1/v2/v3` sweep alluvial's `blend_profile` (1.6/1.4/1.8, **2.2/1.9/2.2 ships**,
2.6/2.2/2.6) and `ECO_shipped` is config's, byte-identical to `ECO_v2`.

**This state is where the symmetric seam WOBBLE was caught** (`terrain-blend-shader.md` → the
invariant). The measurement that caught it is worth reusing on any "hard edges" report: for each edge,
compare the mean `|ΔL|` of adjacent pixel pairs that STRADDLE the edge line against pairs lying wholly
2–8 px beside it. A continuous blend gives a ratio near 1 (0.7–1.4 here, texture noise); a step at the
edge gives 2–3 — and it was 1.3–3.0 on EVERY orientation, so the "vertical edges are worse" read was the
pixel grid, not the math. Repeat it with `blend_noise_amount = 0` and `blend_height_influence = 0`
before blaming a term.

**One more state (23, ICE): a LAND terrain switches its beach off** → `ICE_before` / `ICE_shipped` (+ crops
`_lake_ice_tundra`, `_lake_tundra_prairie`, `_shelf_ice_tundra`, `_shelf_tundra_prairie`), r ≈ 75, grid OFF.
Column-striped land (glacier → tundra → prairie) cut by an `inland_sea` lake (rows 1–2) and a
`continental_shelf` coast (rows 6–7), so each coastline crosses all three. `ICE_before` neutralises the three
sand-less land profiles through `_set_shore_profile(id, {})` — the beach as drawn before the land gate — and
must stay byte-identical to a render on the pre-gate shader. The claim is the prairie beach GROWING IN along
the coast at the tundra→prairie hand-over, with no sand line switching on at the bisector
(`terrain-blend-shader.md` → shore).

**One more state (24, PKLAKE): a lake beside MOUNTAINS** → `PKLAKE` + `_north` / `_east` (the lake↔alpine
shores) / `_glacier` (the lake↔glacier control), r ≈ 75, grid OFF, with a real elevation raster (the G idiom).
The frame the blocky peak footline was reproduced and fixed on (`terrain-blend-shader.md` → the peak footline
wobble's cell); judge it at 2–4×, where the blocks are unmistakable and a downscaled full frame hides them.

**One more state (25, CORNER): three DIFFERENT biomes at one hex vertex** → `CORNER` + `_report` / `_control`,
r ≈ 75, grid OFF. `_report` is the live report's neighbourhood in a prairie field: a `fumarole_basin` hex with
floodplain NE, `alluvial_plain` (the 2.2 profile) E and freshwater marsh SE, so both of its right-hand vertices
are three-layer corners, one of them profiled. `_control` is a three-layer corner with no profile on any side
(desert, scrub E, prairie around). The frame the corner triple (`terrain-blend-shader.md` → the invariant) was
chosen on: judge the vertices at 4×, and measure with the straddle-pixel ratio restricted to ~30 px of each
vertex, along all three edges out of it. The hex's two-biome corners (its W side) are the in-frame control and
must not move.

**One more state (26, TREELINE): a forest edge at play zoom** → `TREELINE` + `_edge` / `_iso`, a
`mixed_woodland` block and one isolated woodland hex in prairie, r ≈ 75, grid OFF. The frame the canopy
treeline's radius-relative noise cell was confirmed and fixed on; judge at 3×, where the old fixed-cell fringe
of crown fragments is visible.

**One more state (27, HILLFIELD): seams along hex edges INSIDE a one-biome relief field** → `HILLFIELD` +
`_centre`, r ≈ 75, grid OFF: a `rolling_hills` field (rows 3–5, cols 5–8) between prairie (west) and alluvial
(east), with an elevation raster that VARIES hex to hex (`HILLFIELD_ELEVATIONS`, cycled) — a live map gives
every hex its own elevation, and a fixture at one elevation cannot show a per-hex step at all. Beside the
shipped frame: `_nopeaks` (relief pass skipped), `_noshadow` (`shadow_strength 0`), `_fullprom`
(`min_prominence 1`) and `_flat` (the same ids at ONE elevation — the control). The frame the relief's
elevation field was proved and fixed on: measure the straddle-pixel ratio on the field's internal VERTICAL
edges ((6,3)|(7,3), (7,3)|(8,3), (5,4)|(6,4), (6,4)|(7,4), (7,5)|(8,5)) and judge the cuts at 3×.

**One more state (28, NAVBASE): a navigable river whose VALLEY biome changes along it** → `NAVBASE` +
`_crop0..2` + `_karst0..1`, r ≈ 75, grid OFF. A bending chain (`NAVBASE_WALK`) crosses prairie → alluvial →
mixed_woodland, each hex's `underlying_terrain` the field biome under it, runs alongside a two-hex
`inland_sea`, and walls in two `karst_cavern_mouth` POCKETS with a `salt_flat` beside each (the reported
neighbourhood). It is the frame three reports were reproduced and fixed on (`terrain-blend-shader.md` →
Rivers): the grey silt patches and razor valley seams (every cross-hex comparison keyed on id 37), the
channel and bank CUT at exit edges (each hex drew only its own strokes, from a meander-warped point), and the
rectangular block in the pockets (the bank's 2.6 profile stepping at the corner triple's nearest-vertex
lines). Measure the straddle-pixel ratio on the chain's exit edges ((3,4)E, (4,5)E, (8,5)E), its nav↔land
edges, and the pockets' six edges; `_crop0` is the bend whose exit edge the meander carried the channel
across. Before any fix it read up to **2.99** on an exit edge and **5.27** on a pocket edge; after, **≤ 0.96**
and **≤ 1.37**.

**One more state (29, OCEAN): the open-ocean REPEAT GRID and the water surface that breaks it** →
`OCEAN_*.png`, at the GAME's r ≈ 45 (`GRID_W × GRID_H`), grid OFF. A field of `deep_ocean` — the terrain
with nothing on it to hide the base art's exact-copy repeat — with a ragged `continental_shelf` band down
the east side and a five-hex prairie island on it, so the deep↔shelf depth field and a real coast share
the frame with the open water (`terrain-blend-shader.md` → Water surface). Frames, each a
`water_surface` block laid over the shipped one:

| frame | levers | read for |
|---|---|---|
| `OCEAN_off` (+ `_open` / `_seam` / `_coast`) | variation, waves and chop all 0 | the BEFORE: the grid, unmistakable |
| `OCEAN_static` (+ crops) | waves and chop 0 | the anti-tiling alone; no flat blotches where the patches meet |
| `OCEAN_waves`, `_t2`, `_motion_diff` | chop 0, two phases | the scrolled-texture term alone (it ships off) — kept because it is the term that measured as invisible |
| `OCEAN_chop`, `_t2`, `_motion_diff` | waves 0, two phases | the chop alone |
| `OCEAN_shipped` (+ crops), `_t2`, `OCEAN_motion_diff` | shipped, two phases | the whole surface, and the coast / seam crops against `OCEAN_off`'s; `OCEAN_shipped_open` is the r ≈ 45 open-water crop |
| `OCEAN_seq0..3` | shipped, four phases a second apart | the look-at sequence the chop was tuned on |
| `OCEAN_zoomed_out`, `_t2`, `_motion_diff` | shipped, on a 42×28 grid at r ≈ 25.7 | the 1.0×-like frame: just above `motion_min_radius` (24), so the chop is ON — the zoom where the retired swell drew a map-wide diagonal, and where the chop must show no map-scale patches. Below the gate (the r ≈ 22.8 far-zoom grid) the motion is off and the water is static |
| `OCEAN_live` (+ `_open`) | shipped, on a 31×21 grid at r ≈ 35 | the LIVE-like frame, the radius of Ray's 1.5× screenshots: open water, chop only |
| `OCEAN_live_2x` | shipped, on a 23×16 grid at r ≈ 47 | Ray's 2.0× (radius = cover-fit base × zoom_factor, so 35 px at 1.5× → ~47 at 2.0×). `_snapshot_ocean` floors its scale at 1, so a grid smaller than `GRID_W` keeps the base geography |

The second phase is `OCEAN_MOTION_DT` (**2 s**) set on the `water_time_offset` uniform, since the
harness clock is frozen. The frames that show the open surface's own terms (`OCEAN_off` / `_static` / `_waves` /
`_chop`) switch the shore pulse off too, so the island's surf does not muddy them. Eight PNG-less
claims ride it, and each fails on its own:

- **The repeat measure.** Over a deep-only box, mean |ΔL| between each pixel and the one ONE TEXTURE
  PERIOD east (`2·r / base_scale` px), over the same at half a period. An exact copy scores ~0, an
  unrelated texture ~1. The premise is asserted first — `OCEAN_off` must read as a repeat
  (≤ `OCEAN_REPEAT_OFF_MAX`, measured **0.15**) — or the ON claim passes on a frame that never repeated;
  then `OCEAN_static` must reach `OCEAN_REPEAT_ON_MIN` (0.6; measured **0.73**). **It is blind to sample
  B's own period**, which is rotated off the horizontal: at `variation_cell` 4 it scored 0.84 on a frame
  where B covered most of the water and its repeat showed on a diagonal. Judge the frame, not only the
  number, when retuning the cell.
- **Motion at game zoom, measured as MAGNITUDE.** Over the deep-ocean box, the mean |ΔL| between two
  phases `OCEAN_MOTION_DT` (2 s) apart must reach `OCEAN_MOTION_MIN_MEAN_DL` (**1.5 levels** on this
  water, luma ≈ 30); measured **3.28** at `chop_strength` 0.05. The bar guards against the term going
  invisible, NOT the tuned look — that is Ray's live call: at `chop_strength` 0.06 / `chop_rate` 0.8 (~4
  levels/s) the chop read in play as clouds changing too fast, so it went to 0.035 / 0.4 and the window
  doubled with the rate; 0.035 was too faint once the caps left open water, and it ships at 0.05.
  ⛔ **It was a changed-pixel COUNT, and the count passed a sea that looked still.** A scrolled texture
  moves nearly every pixel by a level or two, so the first claim read 1.55M of 2.07M pixels changed
  while the whole frame had moved **1.18 levels mean over eight seconds** — Ray ran it live and saw no
  waves. A count answers *did anything change*; what a player sees is *how far the brightness moved*,
  so the claim is on that. **Sabotaged** by shipping the old texture term alone: **0.94 levels**, fail —
  while **1.44M pixels** changed, which the count would have passed.
- **Steady motion.** One 1 s sample of a rate can land anywhere in a pulse, so the same surface is
  measured over `OCEAN_STEADY_INTERVALS` (12) consecutive `OCEAN_STEADY_DT` (0.5 s) intervals — 6 s,
  2.4 lattice periods of the coarse octave at `chop_rate` 0.4 and 3.3 of the fine one, four samples a
  period — each read as a rate (mean |ΔL| / dt). The slowest must reach the magnitude bar's own rate,
  `OCEAN_MOTION_MIN_MEAN_DL / OCEAN_MOTION_DT` (`OCEAN_STEADY_MIN_FRACTION` 1.0: a window's change is at
  most the sum of its interval changes, so only a pause drops one below it), and max/min ≤
  `OCEAN_STEADY_MAX_RATIO` (1.5). Shipped: **2.09–2.19 levels/s** — ratio **1.05** (at 0.035 it held
  1.47–1.53, ratio 1.04). (At the earlier 0.06 / 0.8 tuning it held
  5.01–5.23, and the single-copy sabotage swung 2.59–6.74, ratio 2.60.)
  **Sabotaged** with one noise copy per octave (the form before `CHOP_PAIR_*`): **2.74, 6.21, 6.74, 4.86,
  3.59, 4.62, 5.57, 5.82, 6.10, 4.46, 2.59, 5.13** — ratio **2.60**, fail; slowest 2.59, under the floor
  too.
- **No net direction.** The MOTION field — a phase minus its motion-off twin (`OCEAN_STATIC_SURFACE`:
  chop and waves off), so the art cancels and only the motion is left — at two phases
  `OCEAN_DIRECTION_DT` (1 s) apart is cross-correlated at every offset within ±24 px; the best
  correlation more than 4 px from zero may not beat zero's by more than 0.02. Shipped (chop only, 0.05):
  **0.739 at zero, 0.618 at best elsewhere**. **Sabotaged** with a single travelling sine train at the chop's own size:
  **−0.807 at zero, 0.999 at (10, 12) px**, fail; and with the retired swell: **0.800 vs 0.984**, fail.
- **No map-scale pattern.** The same motion field block-averaged over 2-hex-radius blocks — a low-pass —
  and its std taken as a FRACTION of the per-pixel std (an absolute bar would scale with
  `chop_strength`). Independent ~0.5 r patches keep about feature/block ≈ 0.25 of their std; bands or
  blobs the size of a block survive nearly whole. Bar **0.35**; shipped **0.29**; **sabotaged** with the
  retired swell: **0.43**, fail. (The small travelling train reads 0.02 here and fails only the
  direction claim — the two measure different things.) The margin is honest rather than wide: a 3 r
  wavelength is partly averaged by 2 r blocks, and `chop_scale` near 0.7 r approaches the bar.
- **Open water has NO caps.** At two phases (0 and 1.3 s), the shipped frame against its pulse-off twin
  (`SHORE_PULSE_OFF` over `shore`): over the deep-ocean box they must be byte-identical — the pulse moves only
  the surf. The premise is that the pair DOES differ somewhere, at the island's surf. Shipped: **0 deep px differ,
  14 023 in the whole frame**. **Sabotaged** by feeding the pulse into the open-water motion: **1 363 738 deep
  px**, fail. A SWELL is state 31's claim (f): with the swell in both frames it would cancel here.
  - **What went with the open-water caps.** Their seven claims and the `OCEAN_no_whitecaps` and
    `OCEAN_cap_life0..4` frames are retired from this state. Two followed the generator to state 31 and were
    retired again with the coastal foam.
- **The `O` toggle.** With `TerrainRenderer.set_water_motion_enabled(false)`, two phases of the SHIPPED
  surface `OCEAN_MOTION_DT` apart differ by **exactly 0 px** (the magnitude claim is its premise:
  toggled on, they differ). The toggle is restored after.
- **No motion at far zoom.** The same geography on a grid twice the size fits at r ≈ 22.8, under
  `motion_min_radius` (24) and above `EDGE_BLEND_MIN_RADIUS`, and the two phases must differ by **exactly
  0 px**. The static anti-tiling reads no `TIME`, so any pixel there is the LOD gate leaking. The pair is
  the claim: a gate that never opened passes this half, one that never closed passes the one above.

Sabotaged by zeroing the surface strengths in `terrain_config.json`: the repeat claim fails at 0.152 and
the game-zoom motion claim at 0 px, and the other 291 frames came back byte-identical to the render
before the water surface existed.

**One more state (30, OCEANTEMP): the WATER TEMPERATURE GRADE** → `OCEANTEMP_*.png`, state 29's ocean at
r ≈ 45, grid OFF, waves at phase 0, on a temperature gradient running polar (top row) → tropical (bottom
row), plus a five-hex `coral_shelf` patch in the warm rows (ungraded water, so the graded-ness must ramp
across its seam). **The climate anchors are read out of `core_sim/src/data/simulation_config.json` at run
time** (`climate.polar/boreal/temperate_max_temp` — 0 / 3 / 18 °C) and published through the same
`climate_*_max_temp` overlay keys the decoder emits, so the fixture cannot drift from what the server
sends; the gradient overshoots each end anchor by `OCEANTEMP_OVERSHOOT` of that side's span, so the top
and bottom rows sit at FULL cold and FULL warm (`terrain-blend-shader.md` → Water temperature grade).

| frame | reads for |
|---|---|
| `OCEANTEMP_off` / `OCEANTEMP` (+ `_open` / `_seam` / `_coast` / `_coral`) | strength 0 against shipped: slate polar sea, turquoise tropics, neither garish |
| `OCEANTEMP_zero` | the no-coral geography at strength 0 — claim (a)'s subject |
| `OCEANTEMP_split_off` / `OCEANTEMP_split` | top half polar, bottom half tropical — the largest step two neighbouring hexes can carry, claim (c)'s subject |

Three PNG-less claims, each sabotage-verified to fail on its own:

- **(a) Strength 0 is bit-exact** — the temperature fixture WITH temperatures and published anchors, at
  strength 0, against state 29's own fixture captured first: **0 px** differ.
- **(b) Monotone cold → warm.** Per hex row over the deep-ocean columns, the mean luma and saturation
  SHIFT (graded minus the strength-0 frame, so the texture cancels) must be negative at the top,
  positive at the bottom, and never fall row to row by more than `OCEANTEMP_LUMA_TOLERANCE` /
  `OCEANTEMP_SAT_TOLERANCE`. Measured **−4.4 / −0.27 → +4.7 / +0.14**. The saturation tolerance is 0.02
  because the full-cold rows share one grade over different texture and wobble by ~0.01. **Sabotaged**
  by swapping the cold and warm weights: 23 failures.
- **(c) No hex step.** On the SPLIT fixture, along 216 lines crossing the cold|warm hex edges, on the
  graded-minus-off luma: the 2-px |Δ| straddling the edge over the largest 2-px |Δ| elsewhere on the
  same line (the ECO straddle-ratio idea, asked of the grade alone). A blended edge is no steeper than
  the ramp around it: measured **0.13** against a bar of 1.5. **Sabotaged** by grading each hex on its
  own temperature (no neighbour blend): **6.61**, fail.

- **RETIRED — (d), the caps on the graded sea.** Its subject was the open-water caps. It moved to state 31
  (COAST) with the coastal foam and went when that foam was removed: with no foam laid on the water there
  is no colour for the grade to tint.
- **(d) The grade reaches the waterline.** The waterline cross-fade rebuilds its water side from an
  estimate of the water base, and before the fix that estimate was ungraded — every cold or warm coast
  wore a rim where the sea lost its grade over the last ~5 px before land. At the island's coast, the
  fixture at full cold and then full warm, surf off, S = graded minus its strength-0 twin: water within
  0.05 r of the shoreline against water 0.3–0.6 r out, ratio ≥ 0.5 with the reference carrying ≥ 3
  levels (`OCEANTEMP_RIM_*`). Shipped **0.64 / 0.64** (cold / warm); under 1 legitimately, since up to
  half of the cross-fade at the waterline is the ungraded LAND base. **Sabotaged** by reverting the fix:
  **0.00 / 0.00**, fail.

**One more state (31, SHORE): the SHORE PULSE** → `SHORE*.png`, at the game's r ≈ 45, grid OFF
(`terrain-blend-shader.md` → Shore pulse). It replaced the COAST state, whose incoming-swell claims went with the
swell. The fixture is a JAGGED coastline: land from the east edge in by `COAST_LAND_DEPTH[row]` hexes (bays,
headlands, a one-hex inlet), a `COAST_SHELF_WIDTH`-hex shelf off it, deep ocean beyond, a three-hex island and a
three-hex `inland_sea` lake, all placed from the EAST edge so the geography fits the narrower grids.

| frame | reads for |
|---|---|
| `SHORE_off` | the pulse off — the reference for what it adds |
| `SHORE`, `_t2`, `SHORE_motion_diff` | two phases 2 s apart: the surf surging on some stretches and drawing back on others |
| `SHORE_seq0..3` | a 5-radius crop of a jagged stretch at 0 / 1.1 / 2.3 / 3.4 s (about a quarter cycle apart): the crashes STAGGERED along the coast |
| `SHORE_lake` | the lake: its surf never surges |
| `SHORE_2x` / `SHORE_live` | the same fixture at r ≈ 47 (Ray's 2.0×) and r ≈ 35 (his 1.5×) |

**S** below is the shipped frame minus its pulse-off twin (`SHORE_PULSE_OFF`, over the `shore` block). Six claims,
each sabotage-verified to fail on its own:

- **(a) The pulse moves the surf on sea coasts**, (b) **never on the lake**, (c) **never a land pixel**: shipped vs
  pulse-off at 0.7 / 1.9 / 3.1 s. At least 1 000 sea pixels must change; 0 lake and 0 land. A land pixel counts only
  if the land reaches 2 px past it in every direction (a pixel ON the hex line is rasterised by the shader's own
  point-in-hex pick, which need not be this probe's).
  - **Shipped:** **90 020 sea px, 0 lake, 0 land**.
  - **Sabotaged** with `surge` 0: **0 sea px**, fail.
  - **Sabotaged** with the lake's `surge_scale` 1: **11 600 lake px**, fail.
  - **Sabotaged** by surging the inland wash too: **42 666 land px**, fail.
  - **Reported, not asserted:** the brightest 5% of the surged surf renders saturation **0.131**, RGB about
    **(126, 142, 145)** — the shoreline's own muted grey-blue `foam_color`, an earlier decision.
- **(d) Not in unison.** S (chop off) at 12 phases evenly across one crash cycle. The frame is binned into 1 r
  cells; a cell whose summed |S| peaks at 200 levels·px or more is a coastal sample point, and its peak sample is
  its crash time. The circular spread of those times (1 − the mean resultant length: 0 = the whole coast crashes
  together) must reach 0.5.
  - **Shipped:** **0.83** over 94 points.
  - **Sabotaged** with a constant offset (no along-shore noise): **0.00**, fail.
- **(e) `O` off gives byte-identical phases.** Two phases 2 s apart with motion toggled off: **0 px**.
  **Sabotaged** by leaving the pulse ungated by the motion switch: **34 390 px**, fail.
- **(f) No swell anywhere.** With the chop off, two phases 2 s apart may differ only on the coast's own hexes (the
  surf). In every water hex with no land neighbour — beyond the foam band, whose reach is well under one hex —
  **0 px** may change; the premise is that the pair differs somewhere.
  - **Shipped:** 34 390 px move, **0** of them beyond the coast's own hexes.
  - **Sabotaged** by adding a travelling swell to the water motion (and running it with the chop off): **1 175 901
    px**, fail. It also fails (d) at 0.06: a swell makes the whole coast crash together.

## Worked-source mark states (issue #412)

**`map_preview`** — `map_worked_ready` (the ⌃ CONTRAST: a tended patch offers Sow, a tamed
"pen"-ceiling deer offers Corral, a "wild"-ceiling wolf offers nothing; a chevron on every marker would
prove nothing) · **`map_worked_unstaffed`** (its A/B twin: the SAME three sources with the working
patch's **`builders_staffed`** taken to zero (`_stamp_patch_builders`), so the one plate that can differ
goes from `🌱42%` in the deep signal ink to `🌱⚠` in WARN — see `overlay-channels.md`. **The pair is the
claim**, a plate that always warned passing either frame alone. **See the autopsy below — this pair went
dead and both PNGs hashed the same for a while**) · `map_raid_party_quarry` (an outbound denial party's quarry marked beside a resident
band's local hunt — two routes to a worked source, one grammar) · `map_overflow_worked` (three wonders
take every visible slot, so both worked sources roll into the chip as `+2 ⌃`). **Both new states push
`set_faction_knowledge` explicitly**: `map_preview` has no HUD, so without it every source reads "not
ready" — the correct degradation, but an unreadable frame. `map_band_work`'s fixture gained a food site
on each worked tile: the first cut of the ring rendered nothing at all because the fixture had none.
Since #979 a worked tile with no site still gets a marker with the generic forage face
(`map_offsite_farm_worked`), so the sites now pick the face rather than decide whether a ring draws.

> #### ⛔ THE A/B THAT WENT DEAD: `map_worked_ready` AND `map_worked_unstaffed` HASHED THE SAME
>
> Verified by `md5`, and it had been true for some time. The rule above calls the pair the claim, and
> the pair was claiming nothing.
>
> **Cause.** The fixture's only difference is dropping the source's builders, and
> `SourceForecast.build_is_stalled` stopped answering `true` for that state:
> `BUILD_UNSTAFFED_SLIDING` — *work banked and nobody on it* — was RETIRED as an inference that is
> wrong when the keeping is pooled, leaving only `BUILD_UNSTAFFED_UNSTARTED` (declared, nobody on it, meter
> never moved) and the WIRE's own rot verdict. The fixture stages a **42%** build, so neither arm
> fires and the two frames rendered identically. **A predicate can be retired correctly and leave a
> fixture staging a state nothing answers for; nothing errors, and the frames simply agree.**
>
> **Fix.** `_snapshot_work_unstaffed` now publishes `SourceForecast.BUILD_TURNS_ROTS` on that patch —
> the sim's own `-3`, which is precisely *nobody is holding it and it is going back the way it came* —
> through the named constant, never a literal. (`BUILD_UNSTAFFED_UNSTARTED`, progress 0 with no
> builders, was the alternative and was rejected: it changes the frame's subject from a build that is
> SLIDING to one never begun, and the pair is about a build in flight.)
>
> **And the liveness assertion that stops it going dead again.** The two frames' badge FACES are
> compared off the renderer (`BandOverlayRenderer.badge_rung`, which exists so a probe can read a
> plate that is otherwise only a canvas draw): the ready frame's names the verb under way, the
> unstaffed one wears the stalled `⚠`, and **they must DIFFER**. A diff-based claim between two
> fixtures silently becomes true the moment the feature under it breaks; pairing it with *and the two
> are not equal* is the whole of what makes that detectable.

### `map_working_*` — the WORKED-WORKING markers (issue #650)

The last states in the run (`_worked_working_states`, appended after `_ready_for_improvement_state`
so no existing frame moves), on their own fixture: one band, TWO deposit-bearing hexes carrying the
SAME wood+stone pair, and the only thing that differs between them is whether anybody is cutting.
That contrast is the frame — `map-markers.md` has the decision it renders.

| frame | stages | read for |
|---|---|---|
| `map_working_worked` | ONE crewed working (wood, `⚒3`) beside the bare pair | a single wood mark (cut-log art) in an edge slot with its plate, and the neighbour hex **empty** |
| `map_working_pair` | BOTH workings on one hex crewed | wood `⚒3` and stone `⚒2` in two DIFFERENT slots, round log ends against squared blocks — a hex cutting timber and quarrying rock cannot read as one working. Asserted: both materials resolve `WorkingsSprites` art (two different textures) and an unknown material resolves `null` |
| `map_working_overflow` | the `_snapshot_mixed` crowded hex, plus a crewed wood working | the `+3 ⚒` chip, which is what stops a capped marker reading as *nothing is happening here* |
| `map_working_farzoom` | the same crewed pair on a 110×80 grid (fit r **12.7** < the 16.0 gate) | nothing but the band token, its range border and the faint tile outline the LOD fallback leaves |
| `map_working_unselected` | ONE crewed wood working, NO band selected | the thin slate ring and the `⚒3` plate — the marks that belong to the SOURCE — and no link, no pill, no range borders |
| `map_working_beside_herd` | one selected band cutting a wood working on the left hex and hunting a deer on the right | **the parity claim**: both wear a ring, a hex outline and a link to the band's token, differing only in colour — plus the claim that the working's rate TEXT states its MATERIAL and not a food one (`_yield_label_rate_text`'s output, which the docked `BandSourceList` row renders; the working's noun came off in issue #650, its marker being the material). **No pill is drawn over a marker in any of these frames** — the rates left the map with that issue |
| `map_working_pair_marked` | both workings on one hex crewed, band SELECTED | two complete sets that keep apart — two rings, two plates and two links, each in its own edge slot, with the two workings' ANCHORS asserted to clear a ring's diameter (which is what the docked rows' leader lines need) |
| `map_working_pills` | **Ray's own frame**: a worked WOOD and a worked STONE on ADJACENT hexes, a worked forage PATCH three columns over, band selected | three rates of ONE shape (`+0.40` · `+0.30 ♻` · `+0.42 ♻`), asserted against `_yield_label_rate_text`'s output rather than against anything drawn over a marker, **no material noun on any of them** where the marker names it — and the `♻` on the renewing wood and the patch but NOT on the rate-0 rock between them |
| `map_working_pills_crowded` | the same two workings in the two edge slots of ONE hex, fitted to r **28.2** (above the 16.0 detail gate) | TWO SOURCES, TWO ROWS, TWO LEADER LINES: each working produces its own row in `BandSourceList` with its own anchor at its own marker's slot centre, the two anchors clearing a ring's diameter, and each row stating its own rate. This is the crowding the whole rework exists for — it once asserted a pill LIFT, then the ACCEPTED OVERLAP that replaced it, and neither has a subject now that the rates are a docked list (issue #650) |

**THE UNWORKED HEX'S CLAIM IS STRUCTURAL, NOT PHOTOGRAPHIC, and it is the one Ray's decision turns
on.** `_assert_working_slots` reads `MapView.secondary_slot_of` for each `(tile, material)` key —
`0..cap-1` for a marker that drew, `-1` for one that never existed — and asserts the two hexes of the
SAME frame against each other. That pairing is what makes it falsifiable: a renderer marking ground
lights the bare hex's keys, a renderer marking nothing darkens the worked hex's, and neither passes.
It also asks for the **stone on the WORKED hex**, which nobody is cutting, because every other
assertion in that state is satisfied by a renderer keyed on the TILE rather than the pair.

**THE RATE'S OWN CLAIMS ARE ASKED OF THE RENDERER, NOT OF THE PNG** (issue #650). `+0.30` and
`+0.30 wood` are the same badge at map scale, so `map_working_pills` drives
`_yield_label_rate_text` directly as an A/B on `marker_names_material` — the marked form states the
figure alone, the marker-less form still names the material — and does it for the RATE and for the
ACCOUNT'S ZERO, since a pill that dropped the noun off one and kept it on the other would name the
account only on the turns the working produced nothing. The two food webs are asserted UNCHANGED
beside them (a food rate is the same figure either way; fodder keeps its WORD, an account's name not
a material's), which is what stops "always drop the noun" passing. The `♻` fork is a third pair on
the same frame: `HudDepositVocab.floor_mark` asked of both rows at the SAME floor, with the
floor-ALONE reading asserted as the premise — without that premise a mark missing for any other
reason would pass.

**AND WHERE EACH CROWDED ROW POINTS IS ASKED OF THE ROW MODEL, NOT OF THE PNG.** Two leader lines
converging on one hex are not separable in a picture, and `compute_source_rows` hands back the anchor
as a NUMBER — which is the whole reason the rate moved somewhere a probe can read it at all; the
retired pill was drawn into a canvas and could only ever be photographed.
`map_working_pills_crowded` asserts four things off the model: both workings on the shared hex
produce a row of their OWN (the premise — a tile-keyed renderer collapses them and the rest passes
vacuously), each row anchors to its OWN marker's slot centre and never to the shared hex centre, the
two anchors clear a ring's DIAMETER (the widest thing either source draws there, so "apart" means
apart by something), and each row states its own rate rather than sharing one.

⛔ **THE STATE HAS NOW OUTLIVED TWO CLAIMS AND WAS RETARGETED BOTH TIMES.** First a placement pass
(`_lift_clear_of_placed`) raised a colliding pill clear of the plates already inked — Ray, on the
live frame: *"having 1 way up there is worse then letting them overlapp a bit"* — and it went. Then
the ACCEPTED OVERLAP that replaced it (both pills at the SAME height over their own markers, the
plates measured as genuinely intersecting through `MapView.pill_half_extent`) went with the pills
themselves, because ~90px plates over markers ~55px apart is not solvable by placement and is what
moved the rates off the map. The frame survives both because the crowded geometry is still the only
place two co-located sources can be looked at.

**AND THE LOD CLAIM IS NOW A PAIRING IN `map_working_farzoom`.** The retired pill carried the
markers' own far-zoom gate; the list is screen-space and does not, so that state asserts BOTH halves
in one frame — every marker suppressed at r 12.7, every row still built — and additionally that a
working's row still carries its own icon there, which is what lets its rate keep dropping the
material's noun at a zoom where the HEX's marker is long gone.

**The pair frame adds the two claims a slot index cannot carry**: that the two markers hold DIFFERENT
slots (a tile-keyed renderer collapses them and still passes the presence claims), and that the two
materials wear DIFFERENT non-empty marks — two markers in two corners drawing one emoji is exactly as
unreadable as one marker, and `FoodIcons.for_material` is asked directly since a canvas draw cannot
be read back for a glyph.

**The far-zoom claim is structural too, which is why r 12.7 is far enough under the gate.** The
`map_band_lethal_mark*` rule — *an absence is only worth asserting where a presence would have been
visible* — governs PIXEL probes, and an antialiased glyph at r 12.7 is invisible either way; a slot
index is not, so removing the LOD gate flips it to `>= 0` and the assertion fails. It states the
measured radius in its own label and `push_warning`s if the grid ever stops fitting under the gate.

Sabotage-verified in two runs, each restored, and they fail independently:

- **marking bare ground** (emitting a working for every `deposit_tile_lookup` row at crew 0) → exit
  1 with **five** failures, all of them the unworked claims, on both the single and the pair frames.
  The far-zoom claims stay green, correctly: LOD hides everything there whatever the ground says.
- **deleting `compute_slots`' LOD early-return** → exit 1 with the **two CREWED far-zoom** claims
  failing and the unworked ones still passing, which is the split that proves the two guards are
  measuring different things.

**THE PARITY FRAMES ARE PROBED BY COLOUR, AND THE PROBE HAD TO CHANGE SHAPE ONCE.** *"Both wear the
same parts"* is not a slot index, so `map_working_beside_herd` reads PIXELS: `_closest_mark_distance`
takes the closest pixel around a hex to a mark's colour, and the claim is the RATIO between the hex a
mark is drawn on and the hex it is not — 53× for the extraction mark and 14× for the hunt mark on the
shipped frame, against a `WORKING_MARK_CONTRAST_MIN` of 3.0, so nothing absolute has to be tuned. It
is a distance rather than `_frame_paints_near_hex`'s exact match because every mark in this family is
drawn at an alpha (0.95 ring, 0.60 link, 0.35 outline) and therefore blends with the terrain under
it.

**And for the UNSELECTED ring the distance probe does not work at all** — that ring is drawn at
`WORKED_RING_OTHER_ALPHA`, so it measured 0.141 from `EXTRACT_WORKED_COLOR` against 0.267 for bare
ground, a ratio under 2 that no threshold separates from terrain variation. What survives the blend
is the HUE, so `_max_blue_excess` asks for `max(b - r)` instead: the extraction mark is the only cool
thing on this map and every terrain on it reads warm. Measured separation 0.079 (+0.024 on the ringed
hex, −0.055 on bare ground) against a `WORKING_MARK_BLUE_MARGIN` of 0.02. This is
`_frame_marks_warning_near_hex`'s lesson reaching a second mark: when a mark is blended or
antialiased past its own ink, ask for the property that distinguishes it rather than for the colour.

**The fixture states an honest `deposits` row even though the marker path reads only `tile_x` /
`tile_y` / `material`** — every field it fills comes from `HudDepositVocab`'s own constants rather
than a literal, the same rule `fixtures_rung.gd` enforces for a standing rung: a fixture staging a
row the server could not publish proves something about a world that does not exist. The join is why
the row has to be there at all — the map draws a working the SNAPSHOT carries, never one a labor row
asserts.

### `map_source_list*` / `map_build_arc` — the DOCKED SOURCE LIST (issue #650)

The last states in the run (`_source_list_states`, appended after `_worked_working_states` so no
existing frame moves). The rates left the map for a panel docked beside the selected band, and the
claims that matter about a LIST — its sort, its pager, its footer's total, where it opens — are not
things a picture carries. These four states render the panel at 1:1 and ask each claim of the row
model or of `place()` directly.

> #### ⛔ EVERY OTHER FRAME IN THIS HARNESS RENDERS ITS CONTROLS AT 0.52×
>
> `project.godot` declares a **1920×1080** base with `stretch/mode="canvas_items"` and
> `aspect="expand"`, and `DEFAULT_CANVAS_SIZE` is **1000×800** — so the stretch scale is
> `min(1000/1920, 800/1080)` = **0.52** and every `Control` in a captured frame is just over half
> size. A 12 px row lands at ~6 px. **Colour, legibility and layout judgments off those PNGs are
> unreliable**, which is the trap this file's own rules exist to avoid.
>
> `SOURCE_LIST_WINDOW_SIZE` is the project's own base, so the scale is exactly 1.0 and a Control is
> captured at the size a player sees. The block `_set_canvas`es to it and restores
> `DEFAULT_CANVAS_SIZE` after, the way the pasture states switch aspect; `_ensure_canvas` is bounded
> by `CANVAS_PIN_MAX_FRAMES`, and the block `push_warning`s with the size actually granted and the
> resulting scale if the WM refuses — a frame silently captured at 0.52× being the whole defect.
>
> **The same arithmetic applies to `map_overlay_picker`**, whose popover attachment and legend rows
> are judged at that same 0.52×. Those claims are measured GAPS rather than legibility, so the frames
> stand as they are — recorded here so the next person judging a Control off a map frame knows.

| frame | stages | read for |
|---|---|---|
| `map_source_list` | one band working SIX sources — both food webs plus a wood working — selected | the panel at 1:1: six rows of `icon · ⚒N · rate · build-or-attention`, the attention row above the divider, and a leader line from each row to its own hex |
| `map_source_list_quadrant` | the same band, zoomed in and panned so the camp sits well off centre | the placement rule as a PICTURE — the panel opens into the diagonally opposite direction, clear of the band's nameplate |
| `map_source_list_paged` | twelve sources, four of them overdrawing | ten rows and a `1/2` pager, every attention row on page 1, and a footer total that is the BAND's |
| `map_source_list_homeward` | the six-source band with its wolf crew unassigned to 0 and three hands walking home with 2.40 food, free next turn | the wolf row kept at `⚒0`, its detail cell reading `3 walking home wit…` in the quiet ink, the whole line on its hover |
| `map_build_arc` | a rung in flight, a worked source with none, and a build the wire says is ROTTING | the ring carries the meter now: a green arc at 42% beside a DANGER arc at 75%, and a `🌱⚠` plate beside a plain `🌱` one — no percent on either |

**THE PLACEMENT RULE IS ASKED AS ARITHMETIC, NOT BY PANNING.** `place()` is driven directly against a
synthetic `bounds` with a non-zero origin, because where the panel opens is a calculation and a
picture of one corner proves nothing about the other three. Each of the four quadrants is asserted by
name; then the DEAD ZONE, which is the part a picture could never carry:

- **It HOLDS a side.** The band is shoved past the zone to take a side, then nudged to either side of
  centre INSIDE it, and the panel must not move. ⛔ **This is the leg that fails when the dead zone is
  deleted** — without it the four corner claims all pass on a renderer that flips on every pixel.
- **And it YIELDS past the zone, both ways.** A dead zone that never yields is a fixed side, and a
  fixed side passes the hold claim.
- **A fresh selection picks fresh.** The held side is put on the LEFT, the band ENTITY changes, and
  the panel is asked from inside the zone — where nothing would move a side that was merely held.
- **The rect never leaves `bounds`**, including one deliberately cramped room, whose PREMISE is
  asserted first: 340 px cannot hold the band's box plus `BAND_GAP` plus the 300 px panel, so the
  unclamped rect must overflow and the clamp is the only thing that can put it back.

**THE FOOTER'S TOTAL IS DRIVEN THROUGH THE PAGER AND COMPARED AS STRINGS.** Its invariance is the
entire justification for putting a total on a paged list — *the number stays the same whichever page
you are on, which is what makes it worth reading* — and nothing else would catch a total that had
quietly become the page's. It is also asserted AGAINST `SourceForecast.yield_components` composed
from the merged rows, with the fixture staged so at least two different accounts are non-zero (food
and a material): on a single-account band the "it sums no accounts together" claim passes vacuously.

**AND THE BADGE CLAIMS ARE PAIRED, both halves in one frame.** `map_build_arc` asserts that the
building source's plate carries its verb glyph and NO `%`, and that the non-building control's
carries no verb glyph at all — the absence is only worth asserting because the presence is visible
beside it, and the control's badge ENTRY is asserted to exist first so an empty face is not an absent
plate. Faction knowledge is deliberately NOT pushed on this state, unlike `map_worked_ready`: with it
every climbable source wears a ⌃ and the control has no claim left to make.

**The arc itself is PIXELS, through `_closest_mark_distance`'s ratio idiom.** Every mark in this
family is drawn at an alpha and blends with the terrain, so the claim is the DANGER distance on the
rotting hex against the same distance on the hex whose arc is its own web's green — measured **0.024
against 0.274, a ratio of 11.4×**, against a `BUILD_ARC_CONTRAST_MIN` of 2.5. A contrast inside one
frame needs no absolute tolerance tuned.

Sabotage-verified in two runs, each restored, and they fail independently:

- **deleting the dead zone** (taking the side unconditionally) → exit 1 with **2** failures, both in
  `map_source_list_quadrant`: the hold claim, and the fresh-selection claim that also rests on a side
  being held inside the zone. The four corner claims and both yield claims stay green, correctly.
- **making the footer total the PAGE's** (composed over `page_rows()`) → exit 1 with **2** failures,
  both in `map_source_list_paged`: the invariance (`+2.65 /turn` against `+0.00 /turn`) and the
  states-every-account claim. Nothing in the quadrant block moves.

**Two defects the frames themselves surfaced, both fixed rather than filed.** A working's row printed
`⚒0` beside a marker printing `⚒3` — the extraction arm never filled `_source_crew`, which is the map
the row reads (`overlay-channels.md`). And the pager re-rendered only its ROWS, leaving `1/2` showing
on page 2 with `‹` still greyed out and every leader line pointing at the page that had just left.

### `map_ready_for_improvement` — the AGGREGATE ⌃, and why the frame is a contrast rather than a glow

`docs/plan_knowledge_screen.md` §7. The `ready_for_improvement` channel painted over the ⌃-mark fixture, plus
`map_ready_for_improvement_legend`, its `facts` card. It **extends `_snapshot_work_ready` rather than
replacing it**, so the badges and the channel are asked about the SAME sources. The two do not answer
identically: a lit hex is a strict SUBSET of the hexes wearing a ⌃, because the channel also asks
whether the source has been IMPROVED at all and whether it is the player's
(`.claude/rules/client/overlay-channels.md` → `ready_for_improvement`).

What the extension adds is a source per outcome, **each staged so every OTHER term passes** — a dark
control proves only its own term if nothing else is refusing it too.

| source | staged as | outcome |
|---|---|---|
| `FORAGE_A` `(7, 6)` | worked, tended, sowable | **LIT** — the ordinary case |
| `READY_FIRST_RUNG` | **wild**, worked by band 2 | **LIT** — worked, not improved |
| `READY_FIRST_RUNG_HERD` | **wild** herd, hunted by band 1 | **LIT** — the reported defect |
| `READY_UNWORKED_NEAR` | tended, sowable, **nobody on it** | **LIT** — improved, not worked |
| `READY_UNWORKED_HERD` | tamed, penable, **nobody hunting it** | **LIT** — its herd twin |
| `READY_MID_FIELD` | tended, Field meter part-filled, **nothing declared** | **LIT** — no in-progress test |
| the deer `(13, 6)` | tamed, worked, ceiling `pen` | **LIT** |
| `READY_FOREIGN` | worked, tended, sowable — **faction 1's** | dark — ownership |
| `READY_BARREN_LADDER` | worked, tended, **no crop may climb** | dark — the ladder |
| `(9, 8)` | worked, **crew DECLARES `cultivate`** | dark — `next_rung_ready` declines a declared verb |
| `READY_HALF_BUILT` | wild, half-cultivated, **nobody on it** | dark — neither half of the union |
| the wolf `(11, 4)` | worked, **`husbandry_ceiling: wild`** | dark — the ceiling |

> #### ⛔ BOTH HALVES OF THE CANDIDATE UNION ARE ASSERTED POSITIVELY AND SEPARATELY, and that is the
> whole lesson of this state
>
> The channel's candidate set was wrong three times — every tile on the map, then improved-only, then
> worked-only — and **each wrong version shipped with a fixture built around its own set**, which
> confirmed it instead of catching it. A count assertion cannot tell those apart: it moves for any
> reason and reads plausibly at every wrong value.
>
> So `READY_FIRST_RUNG` / `READY_FIRST_RUNG_HERD` (worked, not improved) and `READY_UNWORKED_NEAR` /
> `READY_UNWORKED_HERD` (improved, not worked) are asserted BY NAME as things that must LIGHT.
> Sabotage-verified in both directions: dropping either half of `_is_candidate` fails its own pair and
> leaves the other passing.
>
> **The same trap ate a control twice on the dark side.** `READY_MID_FIELD` was written to isolate an
> "already being built" test, having watched the two mid-Cultivate patches stop isolating it when a
> condition moved in FRONT of them; then that test was removed entirely and the control became a LIT
> case instead. **When a term is added or removed anywhere in the chain, re-run the sabotage before
> believing any control still guards what its name says.**

**A LIT MAP IS A PLAUSIBLE PICTURE OF A CHANNEL THAT LIGHTS EVERYTHING**, which is why the assertions
ask for TILES rather than a count. `_lit_ready_tiles` reads them back off the **raster the map
paints**, never off the model's own counters, so the claim cannot be the assertion agreeing with
itself.

**THE WOLF'S `husbandry_ceiling` IS STATED, NOT INHERITED.** `SourceForecast.husbandry_ceiling`
normalizes an ABSENT field to `"pen"` — the FULL ladder, so an untagged herd behaves as it did before
the field existed — which made `_pelt_only_wolf_herd` offer `Tame` and wear a `⌃` of its own, in
`map_worked_ready` as well as here. `_snapshot_work_ready` now says `"wild"` outright. Stated there
rather than on `_pelt_only_wolf_herd` so only the two frames that push knowledge move; the frames that
push none had no chevron on anything either way.

The block beside it drives four things no picture can carry:

- **THE KNOWLEDGE PUSH THAT ARRIVES LATE.** The snapshot goes in with the knowledge row EMPTY and the
  row is pushed after it — the shipped order, since `Main._apply_snapshot` renders the map first and
  fans the HUD out behind it. A channel derived only at ingest stays empty here, which is the state it
  would be in for the whole turn a discovery lands on. The empty case is asserted first (the channel
  is offered, states its empty sentence, lights nothing), so the push is a real A/B.
- **THE COUNTS SPLIT BY WEB.** One web answering for both produces a perfectly plausible total.
- **THE SECOND BAND, and it exists for one claim**: *nearest* is measured from the SELECTED band. With
  one band the anchor and its fallback are the same tile and a hardcoded first-band read passes. The
  leg changes the selection and **nothing else** — no snapshot, no re-derive — which also pins that
  the facts are answered off the CACHED model rather than stamped into it at ingest.
- **A WORLD WITH NO SOURCES OFFERS NO CHANNEL**, paired with the empty key surviving, for the reason
  the `terrain_tags` claim beside it is paired: `""` prints identically to nothing at all.

**`_assert_ready_for_improvement_scale` IS A REPORT, NOT A THRESHOLD.** §7 says to measure the all-sources
pass before assuming it is cheap, so the probe builds a **full-size 256×192 world with a patch on
every tile — every one of them tended and player-owned, so every source QUALIFIES**; a probe whose
patches were refused by the improved test would measure the cost of rejecting them early rather than
the cost of the full walk, and the ceiling would stop being a ceiling. That world is the ceiling on
what the derivation can ever be handed, since the sim seeds a patch on every food-module tile that
carries capacity and caps none of them, and the probe prints the microseconds it took. A
timing ASSERTION on a shared machine fails for reasons that have nothing to do with the code under
test, and a harness that cries wolf stops being read; what is asserted instead is the thing a number
cannot drift on, that the probe really walked a full-size world. It is the last thing the state does,
because it leaves `_map` on that world.

### `map_band_lethal_mark*` — the ⚠ a band wears on killing ground (issue #614)

Three frames on the temperature field with **two bands on it**, one in the cold pocket and one on the
temperate middle. The pair is the test: a mark asserted on the lethal band alone passes on a renderer
that draws it for every band, which is the one way this could be wrong and still look right.
`map_band_lethal_mark` is the close read (⚠ up-left, food dot up-right, banner below, no collision);
`map_band_lethal_mark_gate` is the mark at the SMALLEST size it is ever drawn at; and
`map_band_lethal_mark_farzoom` is one notch below the gate, where it is gone.

> #### ⛔ TWO PROBES THAT PASSED WITH THE FEATURE DELETED, AND WHAT REPLACED THEM
>
> **The absence was asserted where nothing was visible either way.** The far-zoom state first sat at
> radius 12.7, well past `BAND_LETHAL_MARK_MIN_RADIUS`, and the "the mark is gone" claim **passed with
> the LOD gate deleted** — the glyph is drawn there and blends into the terrain completely. An absence
> is only worth asserting where a PRESENCE would have shown, so the two LOD grids now fit just either
> side of the gate (measured ~29.0 and ~26.7) and each states its measured radius in a premise
> assertion. They had to be re-measured rather than computed: the harness canvas carries a ~1.9×
> content scale the arithmetic missed, and they moved AGAIN when the mark took a gate of its own.
>
> **A colour-distance probe cannot see an antialiased glyph.** `draw_string` blends, so a small ⚠
> never reaches its own ink — measured, the closest pixel to `HudStyle.DANGER` inside the marked
> token's box was 0.192 away and bare khaki terrain was 0.235, i.e. no threshold separates them and
> the loose tolerance that finally "passed" was matching terrain. `_frame_marks_warning_near_hex` asks
> for REDNESS instead (`r − max(g, b)`, ~100/255 on the glyph against ~18/255 on the terrain), and
> `_frame_paints_near_hex` went back to the EXACT match that is right for the flat-filled hatch and
> contour lines it was written for.
>
> The "legible at the smallest zoom it is drawn at" assertion is what then caught the real defect: at
> the banner's gate with a 9 px floor the mark was unreadable, which is why the mark now has its own
> higher gate and no size floor at all (`map-markers.md`).

Sabotage-verified in two runs: dropping the LOD gate and the `is_lethal` test together (2 fail — the
survivable band's absence and the far-zoom absence, the latter only biting once the grid moved beside
the gate); and skipping the draw entirely (2 fail — the close mark and the smallest-size mark).

### `map_faction_palette` — EVERY PEOPLE IN ONE FRAME (`map-markers.md`)

Twelve bands, one per faction id 0..11, spread three to a row so no pill culls another; each is named
for the id it is drawn from, so the frame says which colour belongs to whom. It exists because the
colours past the seeded three are GENERATED, and the thing worth checking about a generated palette
is not that the values differ but that a player can tell them apart — which only a frame with several
pills in it can answer.

**The assertions cover the range the frame cannot.** The New Game screen can ask for 17 rivals on a
Huge map — and more under a preset with more land, since the ceiling is a packing count over a map's
LAND rather than a fixed number — and that many pills do not fit in a still, so the walk over 0..27 is asserted rather
than rendered: ids 0/1/2 still equal their literal blue/orange/green (every game in progress and
every committed frame is drawn in them), the legacy NAME spelling still resolves to the same people,
an absent faction still gets the caller's fallback, no two ids share a colour, no id falls through to
the unknown-faction tint, and successive ids stay at least `PALETTE_MIN_NEIGHBOUR_HUE_GAP` of the hue
wheel apart. It was appended after every earlier state so no existing frame moved; only the
exchange-network states (below) run after it.

### `map_exchange_network*` / `map_layers_popover` — the `trade_network` layer and its switch (issue #624)

Three player camps pooling in one network (a giver, a taker, one netting under `EVEN_FLOOR`; one link
on a road rung, two on open ground, each listed by BOTH ends) plus another people's camp a shipment
reaches, with the giver selected — and a second shipment cancelled in camp (its whole cargo returned
the same turn). The same frame is saved again in loam (`map_exchange_network_loam`, by re-applying the
palette — the map reads `HudStyle` live), the theme where the links first read as rivers, and the
default is put back before the next frame. Rendered at `SOURCE_LIST_WINDOW_SIZE`, so the popover and the `☰` glyph are captured
at 1:1. **The layer's choices are asserted off `ExchangeNetworkRenderer.collect_marks`**, which names
bands: each pair ONE line with its rung, the selected camp's two links flagged, ONE arrow giver →
foreign camp (the cancelled one netted away), rings on the giver (warm) and taker (cool) and NOT on
the even camp. Then the `MAP LAYERS` popover's glyph, three-button layout, attachment gap and
checkbox; the uncheck driven through the box into a scratch prefs file (`EXCHANGE_PREFS_PATH`, so the
developer's own `client_settings.cfg` is never written) turning the layer off and emptying the marks
(`map_exchange_network_off`); and the swap/close leg as real presses. The state pins
`ClientSettings.map_toggles = {}` first — the autoload read the developer's real prefs. It was
appended so no existing frame moved; `map_band_ancestors` follows it.

### `map_band_ancestors` — the selected band's anchor mark and reach outline (issue #699)

The selected band carries a belief anchor at `ANCESTORS_ANCHOR` and a reach set built in the harness:
a hex disk around the anchor plus the tiles within one of a dirt road (`ANCESTORS_ROAD_TILES`) that
runs east and bends south — the shape the sim's road-aware reach takes, and one a circle cannot
follow. The road is in the snapshot, so the frame shows the outline following it. Textures and edge
blending on. Three claims, each a pixel DIFF against the same band rendered with no anchor: the anchor
hex changed (the mark), the hex just below the bend changed (`ANCESTORS_BEND_TILE` — perimeter that
exists only because the road bends), and the no-anchor band re-rendered is byte-identical to its
control (nothing drawn without an anchor). Appended after `map_exchange_network*`.

**`map_band_ancestors_ground`** follows it, PNG-less of claims: the same anchored region over four
column bands of ground (`ANCESTORS_GROUND_IDS` — glacier · prairie · mixed woodland · deep ocean, the
anchor on the glacier/prairie seam), so the violet outline and the urn marker are judged over snow,
grass, forest and water and not only the desert.

**`map_band_ancestors_kin`** follows it: the anchored band back on the desert with a relayed region
(`belief_relay_reach_x/y`) built in the harness as every tile within `ANCESTORS_KIN_REACH` of two kin
bands south of the direct region, minus the direct region — so the faint outline both borders the
strong one and reaches past it. One claim: diffed against the no-relay `map_band_ancestors` frame,
the hex just outside the relayed region's southern edge (`ANCESTORS_KIN_PROBE_TILE`) changed. It is
the LAST state in the run.

### `map_band_names*` — the fixed-screen-size BAND NAME PILL (`map-markers.md`)

Four frames. `map_band_names` is the look: three separately-factioned bands carrying the name pool's
shortest and longest entries ("Lowfen", "Shepherd's Fold") plus a four-band stack whose
`Thornhollow ×4` has to read as ONE nameplate. `map_band_names_overlap` is the cull.
`map_band_names_gate` / `map_band_names_below_gate` straddle `BAND_NAME_PILL_MIN_RADIUS`.

**EVERY FIXTURE BAND IS NAMED, and `_with_stage` is where that is stamped** — the one builder all
five band fixtures funnel through. The map's nameplate IS the sim's name for the band
(`HudFormat.band_name` → the marker's `id`), so before this the whole frame set rendered the
`Band #-1` id fallback under every token. Names come from the sim's own pool
(`core_sim/src/data/band_names.json`) rather than invented, so the frames render label widths the
shipped game can actually produce; a caller that sets `name` itself keeps it, because the pill states
pick specific lengths.

**THE CULL'S CLAIM IS STRUCTURAL.** A culled label leaves no ink, so `MapView.band_label_tiles()` —
which tiles actually placed a label — is what the frame asserts on; a pixel probe cannot tell
"dropped" from "drawn somewhere I did not look", and the surviving pill overhangs the culled band's
hex anyway, so a probe at that hex would find the WRONG label and pass. The crowded fixture puts the
selected band **second in snapshot order**, so a renderer with no selected-first priority keeps the
west label and fails.

**IT ALSO CARRIES AN END-CAP BAND, and its position is the whole assertion.** A plate inks a cap
radius further on each side than its body, so a cull measuring bodies clears labels that visibly
overlap — a bug no ordinary crowded fixture can catch, because bands close enough to collide at all
collide by far more than a cap. The third band sits in the **21.4 px window** between a
"Shepherd's Fold" plate's body (**98.0 px**) and its ink (**119.4 px**): two columns out is 109.7 px,
which is 11.7 clear of the body threshold and 9.7 inside the inked one. It is placed two columns
**west**, on the same side as the adjacent band, so the three claims cannot cross-talk — two columns
east it would clear the west band outright and a broken PRIORITY rule would fail the end-cap
assertion for an unrelated reason.

> #### ⛔ TWO GRIDS THAT HAD TO BE MEASURED, NOT DERIVED
>
> **The cull needs a grid that actually crowds.** At the 16×12 grid the rest of this harness uses,
> the fit is radius **83** — `SQRT3 × 83 = 144 px` between neighbours, half again the ~100 px a
> 15-character pill spans, so two adjacent bands never collide and the state proved nothing. The
> crowded fixture uses 35×32 (fit ~31.7, ~54.9 px apart) and states the measured spacing in its
> premise. The grid is tuned to the END-CAP band's window above as well as to the collision itself,
> which is why it is not the roundest number that crowds.
>
> **The LOD pair straddles the gate by a hair**, the `map_band_lethal_mark*` rule: 45×41 fits at
> ~24.8 and 47×43 at ~23.6, either side of 24.0. Below the gate the scaled faction BAR is plainly
> drawn under the same token, which is what makes the pill's absence there a claim about which FORM
> the nameplate took rather than about a zoom where nothing would have shown.
>
> **Both gate fixtures build with `STAGE_NOMADIC`, and that is load-bearing, not incidental.** The
> bar is measured by REDNESS, and a village's roofs are redder than the bar is — so with a village
> token the probe passed with the banner deleted. The tent's sprite has zero pixels over the margin,
> and the probe window moved below the glyph besides (`_frame_inks_red_below_hex`, against the ⚠'s
> `_frame_inks_red_near_hex`, which must contain its token). See `map-markers.md` for the
> measurements and for `FACTION_BAR_INK_RED_MARGIN`'s re-derivation to 0.12.

## The overlay's overstaffed flag measures the GEARED cap (issue #663)

`map_source_list`'s worn pair publishes `useful_cutters` (`SOURCE_LIST_WORN_USEFUL`, 3) on both
`extract` rows, over a stand whose room is worth about five BARE cutters (`SOURCE_LIST_WORN_STOCK`
311). The overstaffed crew is the published cap plus two, so it sits inside the bare quotient: an
overlay still measuring `room ÷ perWorkerBiomass` would not flag it. A premise asserts exactly that
against a local bare quotient (`_worn_bare_cap`), beside the existing *prices a real ceiling* premise,
and the fully-staffed twin on the published cap still carries nothing.

## `map_follow_herd` — migration mode's two marks (`docs/plan_roaming_bands.md`, #797)

One frame and three claims in `map_preview`, after `map_travel_band`: a player band whose hunt row has
`move_with_herd` beside a mammoth herd on its tile (next waypoint one hex east), and a second band
working a herd that is NOT followed as the control. The frame shows the 👣 disc at the token's
upper-right, the dashed ring round the herd and its orange arrow drawn with nothing hovered or selected.
The claims are `MapView.unit_follows_herd` true for the first band and false for the second, the
followed set equal to exactly the one herd, and — on the same snapshot with the flag off — an empty set
and no badge, the pair without which "the badge draws" passes on a renderer that draws it for everyone.

## `map_remembered_bands` (map_preview) and `remembered_band_hover` (ui_preview, station chapter)

`map_preview._remembered_band_states` — turn 40; one live band (own tile), three ghosts whose news is
0 / 15 / 30 turns old at tie strengths 0.0 / 0.5 / 1.0 (strength runs opposite to freshness on purpose),
a subject that is live (no ghost), an older sighting of the 15-turn subject (no ghost there), a host the
viewer has a `stationed` party with on its tile (ghost token drawn, the party badged onto it; `station_badge_tiles()`
holds that tile) and one a party is only `outbound` to (ghost stays, no badge).
Asserts the mean |dL| against the tie-less frame grades by age (fresh > middle > oldest > 0), the
suppression pair, the latest-sighting / `news_age` resolution, the tile-info rows and the hover sentence.
`ui_preview/chapters/station.gd` renders the HUD tooltip for the same shape (`remembered_band_hover.png`).

## `map_worked_wire_quotes` -- the patches as the wire shapes them (issue #175)

Every other worked-source state hands MapView a row `fixtures_rung.gd` has already stamped, so a reader of
a retired key, or a catalog join that never ran, passes them all. This state strips each patch's quotes to
what the decoder emits (`rung_key` and its per-quote numbers), delivers the catalog as `ladder_rungs`, and
joins them with `RungQuotes.enrich_sources` exactly as `Main` does before `display_snapshot`. It asserts the
mid-Cultivate patch's badge carries the build glyph and its meter, a tended patch holds `cultivate`, a Farm
holds `sow`, and wild ground holds nothing. The same chain was replayed once against a recorded live
session's decoded frames (every frame, fog on and off, selected and not) and wore the build glyph and the
meter on the building patch throughout; a held rung draws no badge glyph by design (`badge_rung` states a
rung under way or on offer, never one already held).

## `map_remembered_band_names` — a ghost's dimmed name pill

`_remembered_band_name_states` runs after `map_remembered_bands` on the crowded 35x32 grid (pill zoom): a live
band, a ghost on the adjacent tile (skipped against the live pill), a clear ghost with a faction border
(placed), an older ghost beside it (skipped, ghost-vs-ghost), and a nameless tie (the `Band near (x, y)`
fallback). Asserts read `ghost_label_rects()`, and the dimming is the ghost plate's peak luminance under the
live plate's. A host with our stationed party on its tile is named there like any other.

## `map_station_badge` — a stationed delegate is a badge on its host's token

`_station_badge_states` (after `map_remembered_bands`): a LIVE foreign host with our party stationed on its
tile, a REMEMBERED host with our party on its ghost's tile, and a STALE ghost whose host our party is stationed
with on a different tile. Structural asserts: `MapView.station_badge_tiles()` holds exactly the first two tiles,
`station_badges()` (the one predicate) names the two parties, the badged party is still in
`_units_on_tile` (selectable), the stale ghost still places its pill, and at the pill zoom AND just above `ICON_MIN_DETAIL_RADIUS` (a food site staged on each host hex) the badge centre stays within ~1 token radius of its token and its disc clears every secondary slot's marker box (`station_badge_geometry()`). Look at the crops
`map_station_badge_live` / `_ghost` / `_stale_party`: the anchor disc with our faction's rim sits upper-left on
the host token, and the stale party draws its own ⚓ expedition disc.

## `map_preview` camp story and scout symbols (#850)

`map_camp_story` renders the reach ring and arrow, the occupier's flag and a battlefield mark through `MapView.set_camp_story`, and asserts an empty story draws nothing. The unit-symbol state gained an own scouting party following the raider (`map_unit_symbols_scouts`, caption Recon, `Ø`, arrow) and another people's sighted scouts (`map_unit_symbols_seen_scouts`, diamond, `their recon`).

`_unit_symbol_camp_states` (`map_unit_symbols_camp|sally|gates_{near,mid,far}`) renders the band unit and home guard garrisoned (asserts no symbol), the guard sallied to an adjacent hex (asserts its symbol on that tile) and an enemy `at_gates` army with no band row (the sim publishes an army only as its sighted entry; asserts exactly one symbol and no band label on that hex), then the same army beside a real foreign camp on its hex (asserts the camp keeps its token).

`_unit_symbol_shared_hex_state` (`map_unit_symbols_shared_hex`) stands a city band, an own marching unit (6 soldiers), a herd and a crewed wood working on ONE hex, plus an `attack` march party on another. It asserts the herd takes slot 0 and the working slot 1 (no slot key names an army), the city camp and the unit are ONE deck of two centred on the deck anchor, the unit's spec carries 6 soldiers, the march party yields no team-mark (recon) spec, no unit on its hex and no band label there, and the camp keeps its name pill. `_unit_symbol_far_stack_state` (`map_deck_far`) puts the band, my unit and a sighted army on one hex at r 12.7 and asserts one deck of three, centred, no plate at far zoom, a badge, and the lit people's card leading. `_unit_symbol_centre_states` (`map_deck_camp_ten`, `_camp_on_top`, `_camp_ten_enemy`, `_camp_three_own`, `_lone_enemy`, `_lone_own`; r 83) mutates one camp's hex and asserts, off `MapView.unit_deck_info`: camp + Ten is two cards centred with the Ten on top, one card behind and a badge of at least 16 px, the plate the Ten's mark above the farthest card's top edge, no separate home-guard row, the heading arrow's target, the name pill under the deck foot; the band selected puts the camp on top with the guard's shield-and-mark plate; camp + Ten + enemy rotates (`[own, enemy, camp]`, the enemy's row lit `[enemy, camp, own]`, the band selected `[camp, own, enemy]`); camp + three Tens is four cards with exactly two drawn behind the top and a badge; a lone enemy and a lone own unit (`map_deck_lone_enemy`, `map_deck_lone_own`) are the plain symbol: no card or badge, a plate, a caption and no name pill. Each saves a PNG; the harness prints a `deck_probe` line with the deck centre and the capture scale to crop by. `_assert_deck_clear_of_secondaries` asserts the card rects, the badge and the plate above the deck touch no secondary slot icon and no crew tag, and the camp's name pill touches no slot icon or crew tag (`MapView.source_badge_rects()`, the `⚒N` tag) on the shared hex (an urn, a herd and a crewed wood working on the camp's hex with a Ten) and on the 3-card decks; `_assert_pip_on_deck` asserts the camp's food dot is on the top card's top-right corner, `_assert_pip_at_token` that a lone camp keeps it at the token's spot, `_assert_pill_inside_hex` that the name pill's top corners are in the hex and its bottom edge above the bottom vertex, and `_assert_lone_unit` that a lone own and a lone enemy unit are the plain symbol (no deck info, at the deck anchor, a plate and a caption); two units on a hex with no camp are asked to be a deck. `_unit_symbol_mixed_hex_states` (`map_deck_mixed`) asserts four hexes: an own scout party + a sighted enemy, sighted units of two peoples, and two own non-scout units are each ONE deck of 2 (badge, no lone symbol), and a scout party alone is the plain symbol; the scout leads the ring ahead of the enemy, and selecting it puts its card on top of an own unit's. `_city_guard_state` (`map_city_guard_rows`) feeds the wire's city guard (a Hundred with no home band over two Tens homed at two wards) and asserts both camps wear a row and no deck (a camp with no unit on its hex draws today's token), a battle at one leaving it up, an emptied Ten (0 standing, 6 wanted) still drawing a CRITICAL row and a want-0, standing-0 unit drawing none. `_home_guard_badge_states` (`map_readiness_near|mid|far`) asserts the readiness rule (14 cases: full, over-staffed, SHORT and CRITICAL by soldiers, the exact cut, a home guard with `in_supply` false (as the wire sends it) READY, an away unit out of supply CRITICAL and in supply READY, SHORT and CRITICAL by weapons, weapons held beyond the request, want 0, no equipment, a pooled pair), then three camps with a field unit each (one camp wears a stationed party's anchor badge): the marks (`•••` one Ten, `I` a Hundred whose two Tens are home, `XX` one XX unit), fills (HEALTHY, WARN, DANGER), the plate hugging its mark (`I` < `XX` < `XXXX` < `XXXXX`, `•••` < `XXXXX`), the row's rect geometry (above the token, centred, clear of the food dot, the name pill and the station badge), the field bars (1.0 / 0.7 / 0.3 and the three colours), the enemy bar neutral, the shield following status (home unit: no symbol; marching unit: symbol and no row; both: row stays; a unit homed elsewhere: none), no plate at far zoom. Two PIXEL claims: the plate above a unit's deck sits on a dark plate (its left cap is far darker than the ground beside it) and the strength bar inside the card has an edge row far darker than its fill. **No soldier count is drawn** is a PIXEL claim: the same scene at 10 and at 55 soldiers on the staffed units (want 10) must render byte-identical frames; sabotaged by re-adding the count text, which fails it.

A script error inside a state aborts that state's coroutine but the run still exits 0 here, so read the log for `SCRIPT ERROR` as well as the status.
