extends Node2D

## Dev-only MapView preview harness (companion to tools/ui_preview.gd, which is HUD-only).
##
## Instances the real MapView, feeds a canned snapshot via display_snapshot(), selects a
## player band, renders each state, and saves a PNG to ui_preview_out/. Lets us visually
## verify the selected-band labor highlights (work-range ring / worked forage tiles /
## hunted-herd ring + link) without a server. Run windowed (NOT headless —
## the dummy renderer can't read back the viewport). FROM THE REPO ROOT:
##
##   scripts/preview.sh res://tools/map_preview.tscn
##
## then read ui_preview_out/map_*.png.

const MAP_VIEW := preload("res://src/scripts/MapView.gd")
# For its CanvasLayer roster only (`HUD_LAYER` / `INSPECTOR_LAYER` / `WORKBENCH_LAYER` /
# `LOADING_OVERLAY_LAYER`) — this harness stands up no `Main`, and the map view has
# to be asserted against the layers it must clear rather than against a number written twice.
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
# `ui_preview`'s real-pointer probe, for the map view's presses: it owns the canvas→window
# conversion `push_input` needs, and a second copy of that arithmetic is a second thing to keep right.
const INPUT_PROBE := preload("res://tools/ui_preview/input_probe.gd")
## The whole test tree's one transcription of the sim's rung derivation — every fixture patch and
## herd states its `current_rung` through it, never as a literal (see `fixtures_rung.gd`).
const RUNG_FX := preload("res://tools/ui_preview/fixtures_rung.gd")
const OUT_DIR := "res://ui_preview_out"
const WARMUP_SETTLES := 3   # frames burned before the first capture (the window is still sizing)

# The canvas every state renders at unless it asks for another (see PASTURE_WINDOW_SIZE). MapView is
# cover-fit, so the canvas ASPECT decides what a frame shows — which is why this is pinned rather than
# left to whatever the WM hands us.
const DEFAULT_CANVAS_SIZE := Vector2i(1000, 800)
# How many frames _ensure_canvas will keep re-asserting the pinned canvas while it waits for the WM to
# honour it (a window mode/size change lands asynchronously, whatever mode the process booted in). Bounded
# so a WM that refuses to shrink the window fails loudly rather than hanging.
const CANVAS_PIN_MAX_FRAMES := 60
# The canvas the SOURCE-LIST states render at, and it is the project's OWN base
# (`project.godot` → `window/size/viewport_*`, 1920×1080, stretch `canvas_items` + aspect `expand`).
# **That makes the stretch scale exactly 1.0, so a `Control` is captured at the size a player sees.**
# At `DEFAULT_CANVAS_SIZE` the scale is `min(1000/1920, 800/1080)` = **0.52**, and every Control in
# the frame renders at just over half size — a 12px row lands at ~6px, which is not a legible thing to
# judge colour, type or layout from. Every frame in this harness that carries a Control is subject to
# the same arithmetic (the map view's key rows are the other ones); those
# states judge measured GAPS rather than legibility, so they stay where they are.
const SOURCE_LIST_WINDOW_SIZE := Vector2i(1920, 1080)
# What the stretch scale COMES OUT AT when the canvas is the project's base — asserted rather than
# assumed, because a window the WM refused to grant silently returns the frame to ~0.52 and a frame
# captured at half size is the whole defect this const exists to close.
const SOURCE_LIST_EXPECTED_SCALE := 1.0
# How far the measured stretch scale may sit from `SOURCE_LIST_EXPECTED_SCALE` before the state warns
# that its frames are not 1:1. Float slop only — the two sizes are integers and the quotient is exact
# when the WM honours the request.
const SOURCE_LIST_SCALE_EPSILON := 0.01

## The run's exit status. **A clean run exits 0 and a run with any `FAIL` in it exits non-zero**, so
## the status and the output agree — a harness that printed an error and still exited 0 was
## indistinguishable from a green one to anything but a human reading stdout.
const EXIT_OK := 0
const EXIT_FAILED := 1

const GRID_W := 16
const GRID_H := 12
const BAND_ENTITY := 9001
const BAND_X := 8
const BAND_Y := 6
const TERRAIN_ID := 5  # arbitrary land biome for a legible backdrop
const STACK_ENTITY_BASE := 9100   # co-located band entities are STACK_ENTITY_BASE + i
const TRAVEL_SEAM_BAND_X := 1      # band column near the left edge for the seam-crossing case
const TRAVEL_SEAM_TARGET_X := 14   # target near the right edge → short path wraps LEFT across seam
# The seam-selection guard's probe: a point at the middle of the frame, after a half-map-width pan
# has put the WRAPPED copies of the low columns there (see `_assert_selection_outline_wraps`).
const SEAM_PROBE_FRACTION := Vector2(0.5, 0.5)
const SEAM_PAN_MAP_WIDTHS := 0.5
# A 3px-wide outline around a fitted hex runs to a few thousand pixels; the floor only has to be
# clear of antialiasing noise, so it is set an order of magnitude under the measured count.
const SEAM_OUTLINE_MIN_PIXELS := 200
# The clicked box, in hex radii from the pressed pixel — see `_assert_selection_outline_wraps`.
const SEAM_BOX_RADII := 2.0
const TRAVEL_EXPEDITION_ENTITY := 9301
const HERD_ON_TILE_ID := "game_boar_03"   # herd id used by the selected-hex herd fixture
# Two herd offsets from the band, one near and one far, for the Trade highlight's "no herd is captured".
const HERD_NEAR_OFFSET := 2
const HERD_FAR_OFFSET := 6
# First worked forage tile of the work fixture — named because the draw-order guard (State A-overlap)
# parks a herd on exactly this tile so its glyph collides with that tile's yield label.
const FORAGE_A_X := 7
const FORAGE_A_Y := 6
const OVERLAP_HERD_ID := "game_boar_11"   # the herd parked on the worked forage tile
const OVERLAP_MOVE_X := 10                # pending-move target; band→target dash crosses forage tile B's label
const OVERLAP_MOVE_Y := 10
# THE HAY FIELD — the work fixture's THIRD worked forage tile (issue #449), and the only source in
# either preview harness whose yield label states its FEED rate. It shares a row with forage tile B
# (three hexes west of it) rather than touching it: `+0.40 fodder ♻` is roughly 2.5× the width of
# the widest label this plate had ever drawn, and `_draw_pill_plate` sizes to the measured run, so
# what a frame has to answer is how far the plate REACHES — a question two touching hexes could not
# separate from ordinary neighbour crowding, and which a claim about WHICH account was chosen
# (`_assert_yield_label_component`) cannot see at all.
const FODDER_FIELD_X := 6
const FODDER_FIELD_Y := 8
const FODDER_FIELD_RATE := 0.40
# ---- THE WORKED BAND'S ESCAPEMENT FLOORS --------------------------------------------------------
# Where each worked source's crew stops, as a fraction of that source's capacity
# (`docs/plan_harvest_floor.md`). Every yield label on the map ends in the ZONE MARK of its
# assignment's floor (`BandOverlayRenderer._entry_floor_glyph`), so these fixtures are the only thing
# deciding which marks the frame set ever renders — and they are picked to land in TWO DIFFERENT
# zones deliberately. A fixture set that sat entirely on one floor would draw ONE mark everywhere and
# could not tell a working glyph from a broken one, which is exactly what these rows did while they
# still carried the retired `policy` stance strings: nothing on the client reads `policy` any more, so
# every row fell through to the default floor and rendered the peak mark.
const WORK_PEAK_FLOOR := SourceForecast.FLOOR_FOOD_PEAK
# Below the peak → the drawdown mark. 0.15 is the floor `band_panel_preview.LEGACY_STANCE_FLOORS`
# maps the retired `deplete` stance onto, so the rows that used to say "deplete" still mean it.
const WORK_DRAWDOWN_FLOOR := 0.15
## The SECOND worked forage tile — the DRAWDOWN patch of `_snapshot_work`, which `_snapshot_work_ready`
## then puts mid-Cultivate and `_snapshot_work_unstaffed` leaves rotting. Named because four fixtures
## and every build-state probe have to mean the same hex.
const WORK_CULTIVATE_X := 9
## The off-site Farm nobody works (the `map_offsite_farm_worked` control) and the crew on the worked one
## (`_snapshot_work`'s forage row on patch A).
const OFFSITE_UNWORKED_X := 4
const OFFSITE_UNWORKED_Y := 3
const OFFSITE_FARM_CREW := 5
## The workers on the mid-Cultivate patch's labor row in `_snapshot_work`.
const WORK_CULTIVATE_WORKERS := 3
const WORK_CULTIVATE_Y := 8
## The wolf pack `_snapshot_work` hunts — a "wild"-ceiling herd that offers no rung and builds nothing,
## which is what makes it the CONTROL wherever a verb glyph's ABSENCE is the claim.
const WOLF_HERD_ID := "game_wolf_03"
# How many DISTINCT floor marks the worked-band fixture must render. Two is the smallest number that
# makes the mark falsifiable at all; the guard is `_assert_work_floor_marks`.
const WORK_FLOOR_MARKS_MIN := 2
# ---- THE YIELD LABEL'S ONE SLOT (issue #449) ----------------------------------------------------
# The three account rates `_assert_yield_label_component` drives the fall-through with, and the faces
# they must produce. Deliberately DISTINCT values, so a branch that returned the wrong account is
# visible as the wrong NUMBER rather than only as the wrong wording, and the faces are written out
# rather than composed through the renderer's own formatter — a needle built by the code under test
# agrees with whatever that code emits.
const YIELD_LABEL_FOOD_RATE := 0.31
const YIELD_LABEL_FOOD_FACE := "+0.31"
const YIELD_LABEL_FODDER_RATE := 0.40
const YIELD_LABEL_FODDER_FACE := "+0.40 fodder"
# What a source paying into NO account still prints: the food zero, which is the honest reading of a
# worked tile that produced nothing this turn and is what this label has always said.
const YIELD_LABEL_EMPTY_FACE := "+0.00"
# ---- …AND ITS THIRD ARM, THE MATERIALS (arc #527 follow-up) -------------------------------------
# What an INEDIBLE quarry pays: a vector, not a scalar, so the probe drives it with a row of the
# wire's own shape. The face is written out rather than composed, for the reason the two above are.
const YIELD_LABEL_MATERIAL_ROWS := [{"material_id": "hide", "amount": 0.22}]
const YIELD_LABEL_MATERIAL_FACE := "+0.22 hide"
# Canned settlement-stage tokens (the native bridge doesn't run here, so preview band dicts must
# carry settlement_stage_* directly). Icons are opaque sim strings — the emoji here just mirror the
# current config so the map token glyphs render. EMPTY exercises the neutral non-circular fallback marker (square).
const STAGE_NOMADIC := {"id": "nomadic", "label": "Nomadic band", "icon": "⛺"}
const STAGE_CAMP := {"id": "camp", "label": "Seasonal camp", "icon": "🛖"}
const STAGE_VILLAGE := {"id": "village", "label": "Village", "icon": "🏘️"}
const STAGE_NONE := {"id": "", "label": "", "icon": ""}   # pre-stage / missing → neutral non-circular fallback marker
# Stage cycle used to fan mixed glyphs across a co-located band stack.
const STACK_STAGE_CYCLE := [STAGE_NOMADIC, STAGE_CAMP, STAGE_VILLAGE, STAGE_NONE]
# Far-zoom LOD grid: large enough that fitted hexes fall under ICON_MIN_DETAIL_RADIUS.
const FAR_GRID_W := 72
const FAR_GRID_H := 52
# Yield-label LOD guard grid. `_fit_map_to_view` IS the minimum zoom (MIN_ZOOM_FACTOR == 1.0), so the
# only way to push the fitted radius under the LOD gate is a bigger grid — and at this harness's
# 1000×800 window FAR_GRID (72×52) fits at radius ≈19.6, i.e. ABOVE the gate, so the state had
# silently stopped guarding anything. This grid fits at radius ≈13 (< LOD_MIN_RADIUS), so the
# yield-label suppression is genuinely exercised. `_ready` asserts the radius, so a future window/grid
# change can't silently un-guard it again.
const YIELD_FAR_GRID_W := 110
const YIELD_FAR_GRID_H := 80
# State "max zoom" grid. MIRRORS MapSizes' SMALLEST offered map (Tiny, 56×36), and that is the whole
# reason the state can judge the cap. `zoom_factor` is a multiple of the COVER FIT, so what
# MAX_ZOOM_FACTOR means in pixels is decided by the grid: the SMALLEST map the player can start has
# the largest fitted radius, hence the largest hexes — and therefore the most magnified terrain
# texture — the zoom rail can ever reach in a real game. Judging the cap on a bigger grid would flatter
# it; judging it on this harness's 16×12 grid would slander it (a single hex comes out wider than the
# viewport, so every label and marker falls off-frame and the state judges nothing).
const MAX_ZOOM_GRID_W := 56
const MAX_ZOOM_GRID_H := 36
# Mirrors MapView.ICON_MIN_DETAIL_RADIUS (the LOD threshold under which the annotation is suppressed).
const LOD_MIN_RADIUS := 16.0
# Multi-biome baseline: the four terrain ids that today have REAL base textures (the other 33 are
# noise placeholders), laid out as four vertical bands 4 columns wide each across GRID_W (16).
const BIOME_BAND_IDS := [15, 11, 12, 0]  # hot_desert_erg / prairie_steppe / mixed_woodland / deep_ocean
const BIOME_BAND_COLS := 4               # GRID_W (16) / 4 bands
const BIOME_OCEAN_ID := 0                # deep_ocean, blend_class "water"
# An ocean bay carved into the upper cols 8+ (rows 0..BIOME_BAY_ROWS-1) so the ocean ALSO borders the
# prairie band (a flat-land↔water coast at col 7↔8) alongside the woodland↔ocean coast at col 11↔12 —
# exercises beach+foam on BOTH a grassy and a wooded shore.
const BIOME_BAY_ROWS := 6
const BIOME_BAY_COL_MIN := 8
# State S (terrain-repetition repro): a large field of a DETAILED rugged texture (alpine, id 26 — staged
# to reproduce the per-hex repeating grid) bordering a flat prairie band (id 11). BEFORE the world-space
# base fix every alpine hex was an identical texture copy → an obvious grid with diagonal seams; AFTER,
# the base samples continuous world space so one texture spans several hexes and the grid is gone.
const REPEAT_ALPINE_ID := 26   # rugged, detailed staged texture
const REPEAT_PRAIRIE_ID := 11  # flat prairie boundary band
const REPEAT_PRAIRIE_COLS := 4 # left columns prairie; the rest alpine
# State "swatch" (reusable AI-texture check): a LARGE field of a single configurable biome bordering a
# known-good prairie band, so we can judge (a) the biome's own tiling and (b) cohesion + the flat↔flat
# blend against prairie. SWATCH_BIOME_ID is the ONE lever — change it to preview a different biome.
const SWATCH_BIOME_ID := 2            # the biome id rendered in the swatch harness — one-line change to preview any biome
const SWATCH_PRAIRIE_ID := 11         # prairie_steppe, the accepted flat neighbour to blend against
const SWATCH_PRAIRIE_COLS := 4        # left columns prairie (of GRID_W); the rest the swatch biome
const SWATCH_FAR_PRAIRIE_COLS := 18   # left prairie columns on the far-zoom grid (of FAR_GRID_W)
# State "cohesion" (accepted-set whole-set check): the FIVE accepted AI biomes laid out as vertical
# bands left→right — desert · scrub · prairie · woodland · tundra — so the set can be judged as one art
# family (stylization/palette/detail cohesion, per-biome distinctiveness, and the flat↔flat blends at
# every adjacent seam, all `flat`). Rendered at two zooms like State Q: a normal-zoom grid (a few hex
# columns per band) and a far-zoom grid (hexes go small, whole-region read).
const COHESION_BIOME_IDS := [15, 17, 11, 12, 20]  # desert · scrub · prairie · woodland(canopy) · tundra
const COHESION_GRID_W := 20            # 4 hex columns per band (COHESION_GRID_W / 5)
const COHESION_GRID_H := 12
const COHESION_FAR_GRID_W := 70        # 14 columns per band on the far-zoom grid → tiny hexes
const COHESION_FAR_GRID_H := 52
# State R (pan/zoom swim regression): a target hex solidly inside the mixed_woodland band (cols 8–11)
# on a LOWER row (below the bay) so tree crowns are in the crop. The pan and crop context are in units
# of the frame's hex radius so the SAME hex stays framed across fit/pan/zoom.
const SWIM_TARGET_COL := 9
const SWIM_TARGET_ROW := 8
const SWIM_PAN_COLS := 3.0    # pan right by this many hex-radii (viewport is wide → stays on-screen)
const SWIM_PAN_ROWS := -2.0   # pan UP by this many hex-radii → nudges the low target hex toward the
                              # viewport center so the crop stays unclamped (equal-sized fit vs pan crops)
const SWIM_CROP_RADII := 2.4  # crop half-size = this × hex_radius → a couple hexes of context, small
                              # enough to stay within bounds after the pan/zoom on the short viewport
# --- State "pasture" (the graze layer, Phase 2a) -------------------------------------------------
const PASTURE_OVERLAY_KEY := "pasture"     # mirrors MapView.PASTURE_OVERLAY_KEY / the decoder's channel key
const PASTURE_GRID_W := 26
const PASTURE_GRID_H := 18
# The big-game herd parked mid-prairie for the "herd range over pasture" state (Grazing Phase 2b-iii):
# col 9 / row 7 sits inside the prairie block (rows 5–10, cols 6–12), so its radius-1 grazing range
# (7 tiles) lands entirely on the rich reference pasture — the ring-over-graze the state exists to show.
const PASTURE_HERD_ID := "game_deer_09"
const PASTURE_HERD_COL := 9
const PASTURE_HERD_ROW := 7
const PASTURE_HERD_RANGE_RADIUS := 1
# Predators Phase 1a — a selected Grey Wolf Pack (a carnivore) parked mid-prairie with some prey around
# it. Its `prey_sense_radius` (4) is BOTH the "this is a predator" signal and the ring radius, so the map
# must draw the radius-4 predator-orange PREY-SENSE ring (a 61-tile disk) INSTEAD of the small gold graze
# ring. Col 9 / row 7 leaves the radius-4 disc (cols 5–13, rows 3–11) inside the grid (26×18).
const PASTURE_WOLF_ID := "predator_wolf_09"
const PASTURE_WOLF_PREY_SENSE_RADIUS := 4
# MapView is COVER-fit, so a grid whose aspect differs from the window's is CROPPED at the fit zoom —
# and a pasture distribution you can only see two thirds of is exactly the frame this state exists to
# avoid. The pointy-top odd-r extents of this grid are ≈ (W + 0.5)·√3 × (1.5·H + 0.5) hex radii, i.e.
# ≈ 45.9 × 27.5 ≈ 1.67:1, so the window is set to match for this state (it is the last one rendered).
const PASTURE_WINDOW_SIZE := Vector2i(1200, 720)
# The sim's own per-biome graze capacities (core_sim/src/data/fauna_config.json → graze.capacity_by_biome),
# keyed by terrain id. Transcribed, NOT invented — the whole state is worthless if the numbers are made up.
# PrairieSteppe (240) is the reference pasture; MixedWoodland (55) is deliberately poor (a closed canopy
# shades the ground cover out); water/glacier/lava are a stated 0.
const PASTURE_CAPACITY_BY_TERRAIN := {
	0: 0.0,      # deep_ocean
	1: 0.0,      # continental_shelf
	10: 110.0,   # alluvial_plain — the tag solver's fallback biome, so it is everywhere
	11: 240.0,   # prairie_steppe — the reference pasture
	12: 55.0,    # mixed_woodland — poor: the canopy shades out the ground cover
	15: 8.0,     # hot_desert_erg — marginal, but NOT zero (the "full 8/8" case)
	20: 100.0,   # tundra — thin but real
	22: 0.0,     # glacier — no pasture at all
	26: 65.0,    # alpine_mountain
	30: 0.0,     # basaltic_lava_field — no pasture at all
}
# The Water terrain tag (bit 0), the same server truth MapView._pasture_color splits sea from dead ground on.
const PASTURE_WATER_TAG := 1 << 0
const PASTURE_WATER_IDS := [0, 1]   # the water biomes in this fixture (deep_ocean / continental_shelf)
# Phase 2a ships the layer INERT — nothing eats graze yet — so every patch stands at FULL biomass and
# reads Thriving, and this fixture says so rather than staging a fictional overgrazed blob the sim
# cannot yet produce. (The stressed/collapsing tint is exercised on the tile card in ui_preview.)

# --- State "forage" (the human-food layer, the twin of "pasture") --------------------------------
const FORAGE_OVERLAY_KEY := "forage"       # mirrors MapView.FORAGE_OVERLAY_KEY / the decoder's channel key
# The sim's own per-biome HUMAN-food capacities (core_sim/src/data/labor_config.json →
# forage.capacity_by_biome), keyed by the SAME terrain ids the pasture fixture uses — so the two states
# render the identical earthlike shape and the DIVERGENCE reads directly (forest/river rich where prairie
# is poor; the coastal shelf LIGHTS UP as fishing where pasture is dead). Transcribed, NOT invented.
const FORAGE_CAPACITY_BY_TERRAIN := {
	0: 0.0,      # deep_ocean — no human food (barren)
	1: 130.0,    # continental_shelf — FISHING: the coastal larder lights up (pasture reads this 0)
	10: 195.0,   # alluvial_plain — silt + water = the richest cropland (the dominant interior)
	11: 70.0,    # prairie_steppe — grass feeds animals; humans get only seed heads (the INVERSION)
	12: 190.0,   # mixed_woodland — mast, nuts, berries: rich human food (the FLAGSHIP inversion)
	15: 5.0,     # hot_desert_erg — near-barren for humans
	20: 25.0,    # tundra — thin
	22: 0.0,     # glacier — a stated 0
	26: 20.0,    # alpine_mountain — thin (rangeland: better for animals than humans)
	30: 0.0,     # basaltic_lava_field — a stated 0
}
# State "rivers" — Minor/Major rivers on hex EDGES + a NavigableRiver hex chain to the coast.
# The edge chain is generated as the BOUNDARY of a region (all hexes north of a staircase row f(x)):
# a region boundary is contiguous by construction, so the chain never breaks and every step of the
# staircase produces a real CORNER TURN — exactly what the corner joins need to be read against.
const RIVER_LAND_ID := 11        # prairie_steppe (flat) — a legible bank
const RIVER_OCEAN_ID := 0        # deep_ocean (water) — the sea the navigable river drains into
const RIVER_NAVIGABLE_ID := 37   # NavigableRiver — a water TERRAIN, rendered as a BANK with a channel through it
const RIVER_DELTA_ID := 6        # RiverDelta — the sim makes the chain's MOUTH a delta (a LAND tile), so the
                                 # channel must arm toward it or it dead-ends one hex short of the sea
const RIVER_LAKE_ID := 2         # inland_sea — the CONTROL: an actual lake in the same frame. The navigable
                                 # hexes used to render EXACTLY like this (a hex-shaped puddle ringed with
                                 # beach + surf); the two must now read as obviously different things.
const RIVER_OCEAN_COLS := 2      # rightmost columns of open sea
const RIVER_NAV_HEXES := 4       # nominal length of the NavigableRiver chain (where the edge chain hands off)
# The navigable chain WALKS these directions (sim odd-r order) from the last edge-river hex out to the sea,
# so the trunk turns corners instead of running dead straight — the arm/junction geometry is the thing the
# navigable pass has to get right, and a straight run would never exercise it. Cycled if more steps are
# needed than the pattern has.
const RIVER_NAV_STEPS := [0, 1, 0, 5, 0]   # E, SE, E, NE, E
const RIVER_NAV_MAX_STEPS := 16  # guard: SE/NE don't always advance the column on an odd-r grid
const RIVER_DIR_E := 0
const RIVER_DIR_SE := 1          # the side the mouth's delta lobe sits on
# The lake, as fractions of the grid (so it lands sensibly on the far-zoom grid too) + the hexes it spans.
# West of the trunk and a couple of rows SOUTH of the edge river's bank (so no lake hex ever carries river
# edges, which would draw an edge band across the lake and muddy the comparison).
const RIVER_LAKE_COL_FRAC := 0.13
const RIVER_LAKE_ROW_FRAC := 0.58
const RIVER_LAKE_HEXES := [[0, 0], [1, 0], [0, 1]]
# Crop framing for the river close-ups, as fractions of the frame (x, y, w, h) — the harness's own idiom.
# (Hex-anchored pixel crops were tried and abandoned: the viewport rect this harness reports does not match
# the captured framebuffer's geometry, so a hex-derived pixel rect lands somewhere else entirely.)
const RIVER_SEAM_CROP := Rect2(0.22, 0.10, 0.28, 0.50)    # mid edge-chain: the Minor→Major class change + turns
const RIVER_NAV_CROP := Rect2(0.52, 0.36, 0.36, 0.64)     # the trunk: several hexes, so hex-to-hex CONTINUITY shows
const RIVER_MOUTH_CROP := Rect2(0.76, 0.42, 0.20, 0.45)   # the mouth: channel → open sea + the delta lobe
# The HEAD of the trunk, close: the hex where the edge rivers hand over. It flanks three river edges (two
# Major + the Minor tributary) and used to fill with water; the two INFLOW SPURS must now arrive at their
# own class widths, each at a hex VERTEX, and merge into the channel with no notch. Judged ZOOMED IN and
# hex-anchored (State R's idiom), not as a fraction of the fitted frame: at fit, a hex is ~60 px across and
# a Minor spur a couple of px — far too coarse to see whether the join has a notch.
# Kept modest: the crop is a REGION of the framebuffer, so a crop taller than the (short, wide) window gets
# clamped and the head slides off-centre. 3 steps puts the head hex at a few hundred px and still fits.
const RIVER_JOIN_ZOOM_STEPS := 3   # zoom-in steps before the close-up
const RIVER_JOIN_CROP_RADII := 1.6 # crop half-size = this × hex_radius → the head hex plus its joins
const NOTCH_ZOOM_IN := 1.5          # extra zoom for the notch frame so the head-hex channel reads clearly
# The map is COVER-fit and the fit is the zoom FLOOR (MapView.MIN_ZOOM_FACTOR = 1.0 — you cannot zoom out
# past it), so on a window wider than the grid's aspect the lowest rows are simply off-screen. The river,
# its trunk and the lake all live in those lower rows, so the state PANS up (the swim state's idiom) to
# bring them into frame instead. Measured in hex radii; the row pitch is 1.5 radii.
const RIVER_PAN_ROWS := -4.5
const RIVER_CLASS_MINOR := 1     # 2-bit edge classes (must match core_sim RiverClass)
const RIVER_CLASS_MAJOR := 2
const RIVER_CLASS_BITS := 2      # bits per slot in BOTH masks (river_edges by side, river_inflow by corner)
const RIVER_CLASS_MASK := 0b11
const RIVER_CORNERS := 6
# river_channel is the THIRD mask and is shaped differently: ONE bit per odd-r direction (exits(dir) =
# (mask >> dir) & 1), naming the sides a navigable hex's channel flows out through. It is what the shader
# arms the trunk from — see the "web" state below for why the renderer may not infer that from terrain.
const RIVER_CHANNEL_EXIT_BIT := 1
# Corner `i` is the vertex at angle 60*i + 30 with +y DOWN (MapView._hex_points order, and the wire
# contract river_inflow is packed against): 0 lower-right, 1 bottom, 2 lower-left, 3 upper-left, 4 top,
# 5 upper-right. Side `dir` spans corners {dir - 1, dir}.
const RIVER_CORNER_ANGLE_STEP_DEG := 60.0
const RIVER_CORNER_ANGLE_OFFSET_DEG := 30.0
# The MINOR tributary (below) hands over at the trunk head's BOTTOM vertex — the far end of the head's SW
# side, which is the last edge of that chain.
const RIVER_TRIB_TERMINUS_CORNER := 1
# The Minor tributary's 3 edges, walked OUT from the trunk head as (hex-from-head via these steps, side):
# (head, SW), (head's W neighbour, SE), (head's SW neighbour, W). Each consecutive pair shares a corner
# (three hexes meet at every corner), so the chain is contiguous by construction on either row parity.
const RIVER_DIR_SW := 2
const RIVER_DIR_W := 3
# A SECOND navigable head, fed by a MINOR tributary ONLY — the case the head TAPER exists for, and the one
# that read worst without it: a hairline Minor hands over at a vertex and the trunk sprang to a full great
# river a few px later. A short navigable BRANCH joins the main trunk from the NW; its head hex carries one
# Minor inflow corner, so its arm must START hairline and SWELL to the channel's full width by the shared
# edge with the trunk. Its 3 tributary edges are the vertical MIRROR of the main head's Minor tributary
# above (SW↔NW, SE↔NE, W↔W, bottom vertex ↔ top vertex), so the same contiguity argument holds.
const RIVER_DIR_NW := 4
const RIVER_DIR_NE := 5
const RIVER_BRANCH_TERMINUS_CORNER := 4   # top vertex — the mirror of RIVER_TRIB_TERMINUS_CORNER
# A MID-CHAIN tributary junction — the case a real drainage network produces and the old fixtures never
# did (they only ever fed a chain's HEAD). Since the network landed, river_inflow means "a tributary hands
# over at this vertex", which is true of ANY navigable hex; the shader must therefore NOT read a nonzero
# inflow as "this is a chain head" and taper the trunk there, or the full-width channel pinches to the
# tributary's width at that hex's centre and swells back on both sides — an HOURGLASS in mid-channel. This
# hangs the SAME 3-edge Minor tributary as the trunk head's onto a hex in the MIDDLE of the trunk (>= 2
# channel exits), so map_rivers_midchain.png is the frame that gate is judged on: constant width THROUGH the
# junction, and the spur still reaching the vertex.
const RIVER_MAJOR_FROM_FRAC := 0.45  # fraction along the edge chain where Minor becomes Major
# State "rivers web" — THE REGRESSION GUARD for the spider-web bug. The main rivers state builds its
# navigable chain by hand, so it is a PATH by construction and can never cross-link — which is exactly why
# the preview never caught the bug. Here the navigable hexes form a solid 2-D CLUMP (adjacent rows of
# adjacent hexes, the shape a real map produced), and the channel winds through it as a single boustrophedon
# SNAKE: every hex is on the path, but so is every hex ADJACENT to two or three other path hexes it does not
# connect to. The renderer's old rule — arm every navigable/water/delta neighbour — turned that into a mesh
# of triangles. Honouring river_channel, only the snake may draw. Any triangle in map_rivers_web.png is the
# bug, back.
const RIVER_WEB_COLS := 5        # clump width in hexes (the snake's run length per row)
const RIVER_WEB_ROWS := 4        # clump height — enough rows for the snake to double back on itself twice
const RIVER_WEB_ROW_FRAC := 0.30 # the clump's top row, as a fraction of grid height (upper half — see RIVER_PAN_ROWS)
const RIVER_WEB_CROP := Rect2(0.55, 0.10, 0.45, 0.80)  # the clump, filling the frame
# The river's mean row, as a fraction of grid height. Kept in the UPPER half deliberately: the map is
# COVER-fit and the fit is the zoom floor, so on a window wider than the grid's aspect the lower rows are
# unreachable (MapView's pan clamp will not scroll that far) — a river down there simply cannot be looked at.
const RIVER_BASE_ROW_FRAC := 0.25
# The bank row, as offsets (in rows) from the base row, sampled along the river's length.
# It is a mostly-MONOTONE downhill drift with one back-up, NOT an up-down-up staircase: a boundary that
# reverses every step wraps 4+ sides of the same hexagon and manufactures a honeycomb the render is then
# blamed for — real hydrology (a downhill walk on the corner lattice) never circles a hex. It still turns
# a corner at every step and double-steps twice, so the rounded joins are exercised just as hard.
const RIVER_PATTERN := [0, 0, 1, 1, 2, 2, 3, 2, 3, 3]
const RIVER_WANDER_BASE_H := 12      # the grid height RIVER_PATTERN's row offsets are authored for;
                                     # a taller grid scales them up so the far-zoom river still wanders
# odd-r neighbour offsets in the SIM's direction order (core_sim grid_utils HEX_NEIGHBOR_OFFSETS,
# clockwise from E) — the order the river-edge bitmask is indexed by. (dx_even, dx_odd, dy).
const RIVER_DIR_OFFSETS := [
	[1, 1, 0],    # 0 E
	[0, 1, 1],    # 1 SE
	[-1, 0, 1],   # 2 SW
	[-1, -1, 0],  # 3 W
	[-1, 0, -1],  # 4 NW
	[0, 1, -1],   # 5 NE
]

# State "riverine split" — proof of the terrain-aware riverine_delta food glyph (FoodIcons.for_site).
# Two riverine_delta food sites in one frame on DIFFERENT terrains: an open navigable river (37 → 🐟)
# and a dry alluvial-plain floodplain (10 → 🎋), so the fish↔reeds split reads side by side. MapView
# stamps each site's terrain_id, which the map marker (and the HUD Forage row) resolve through for_site.
const RIVERINE_NAV_TERRAIN_ID := 37    # navigable_river → real open water → 🐟
const RIVERINE_LAND_TERRAIN_ID := 10   # alluvial_plain → dry floodplain LAND → 🎋
const RIVERINE_FISH_X := 6             # column of the open-water (fish) site
const RIVERINE_REED_X := 10            # column of the dry-floodplain (reed) site
const RIVERINE_SITE_Y := 6            # shared row so both markers sit at the same height, easy to compare

# --- The ANNOTATION states (crisis / terrain highlight / routes) ---------------------------------
# These three cover the `AnnotationRenderer` family, which had NO fixture at all before. They were
# written AFTER the code they cover, so they encode CURRENT BEHAVIOUR — bugs included. They prove
# "this refactor changed nothing", NOT "this rendering is correct"; do not read a passing byte-diff
# as a correctness result.
#
# State "crisis annotations". The draw is gated on the `crisis` overlay channel being ACTIVE, so the
# fixture publishes that channel (a west→east pressure ramp, so the backdrop isn't a flat wash) and
# selects it after the snapshot lands — `display_snapshot` clears the active overlay every time.
const CRISIS_CHANNEL_KEY := "crisis"   # mirrors the decoder's channel key / MapView's OVERLAY_COLORS entry
const CRISIS_RAW_SCALE := 100.0        # raw = normalized × this, so the legend reads as a 0..100 pressure
# The four annotation SHAPES the draw can produce, one per entry (see `_crisis_annotations`):
# a multi-hop PackedInt32Array path, a multi-hop Array-of-pairs path, a single-tile marker, and a
# single-tile marker with an unknown severity (which falls back to the base CRISIS_COLOR) and no label.
# The PACKED ones are authored as plain int Arrays because a PackedInt32Array constructor is not a
# constant expression in GDScript; `_crisis_annotations` converts them, and that conversion is
# LOAD-BEARING — the draw branches on the exact type, and a plain Array of flat ints would fall into
# the Array-of-pairs branch and render nothing.
const CRISIS_PATH_PACKED := [2, 2, 5, 3, 8, 3, 11, 4]   # flattened col,row pairs
const CRISIS_PATH_PAIRS := [[3, 8], [6, 9], [9, 9]]      # the Array-of-[col,row] form
const CRISIS_POINT_SAFE := [11, 7]   # kept off the right edge: MapView is cover-fit, and the label reads outward
const CRISIS_POINT_UNKNOWN := [5, 6]
const CRISIS_SEVERITY_UNKNOWN := "quiet"   # not in CRISIS_SEVERITY_COLORS → the CRISIS_COLOR fallback

# State "terrain highlight". The Terrain tab's "highlight every tile of this type" tool, run on the
# four-band biome map so the MATCHED band and the three UNMATCHED ones read in the same frame.
const TERRAIN_HIGHLIGHT_TARGET_ID := 11   # prairie_steppe — BIOME_BAND_IDS[1], the second of four bands
const TERRAIN_HIGHLIGHT_OFF := -1         # MapView's "no highlight" sentinel

# State "routes". Order paths, drawn as per-faction polylines. Faction lookup is by the raw `faction`
# value, so the three routes cover `MapView.faction_color`'s ID form, its NUMERIC-STRING form, and an
# unknown faction (the amber default). The legacy NAME form is retired — names are sim-minted per world
# now (`FactionNames`) and a colour is a function of the id alone. Multi-hop with turns, because a straight two-point line would not
# exercise the segment loop.
const ROUTE_PLAYER_FACTION := 0             # int key → the player cyan
const ROUTE_RIVAL_FACTION := "1"            # numeric string key → faction 1's orange
const ROUTE_UNKNOWN_FACTION := "Wayfarers"  # no such people → the caller's fallback, the amber
const ROUTE_PLAYER_PATH := [[1, 2], [3, 3], [5, 3], [7, 4], [9, 4], [11, 5]]
const ROUTE_RIVAL_PATH := [[2, 10], [4, 9], [6, 9], [8, 8], [10, 8]]
const ROUTE_UNKNOWN_PATH := [[1, 5], [3, 6], [2, 8]]   # left of the other two, and inside the cover-fit crop
# A one-waypoint order — the draw bails at `points.size() < 2`. Present because a guard only guards
# the reference frame if the frame exercises it.
const ROUTE_DEGENERATE_PATH := [[5, 11]]

# State "road network". ⛔ **NOT the `routes` state above, and the two must never be merged.** That one
# draws ORDER PATHS — waypoints a player's own movement orders follow, coloured by FACTION. These are
# the roads in the GROUND (arc #532): world objects in the ground that outlive the bands that walk
# them, coloured by RUNG. The obvious name was taken by the other thing first.
#
# ⛔ **A ROAD IS ONE TILE, SO EACH OF THESE IS A RUN OF ROWS AND NOT A PATH.** Every tile carries its
# own rung, its own meter, its own keeper and its own decay, and the row has no path on it — the draw
# stamps a hex apiece. A run is written out here so the frame reads as a road across the map, which is
# what a player sees, while remaining what the wire actually carries: independent tiles.
#
# One run per rung, laid parallel so the four opacity steps and the four widths read against each
# other in one frame — a faint path through to a strong paved road — plus a fifth in SHORTFALL,
# which must read in the DANGER ink whatever rung it holds.
#
# ⛔ **EACH RUN IS CONTIGUOUS, AND THAT IS NOT COSMETIC.** These tiles were once written at a stride of
# two columns, which was harmless while the draw stamped one hex per row and asked nothing about the
# neighbours. The road now draws from a CONNECTION MASK built out of adjacency, so a run with gaps in
# it is not a road at all — it is five lone tiles, each drawing its centre disc and nothing else, and
# the frame would silently stop showing what its name says it shows. Runs sit two rows apart so no two
# of them touch (odd-r neighbours are all ±1 row), which is what keeps five roads from fusing into one.
const ROAD_RUN_COL_START := 2
const ROAD_RUN_COL_END := 12    # exclusive
const ROAD_PATH_ROW := 1
const ROAD_TRAIL_ROW := 3
const ROAD_DIRT_ROW := 5
const ROAD_PAVED_ROW := 7
const ROAD_AT_RISK_ROW := 9
# **A LONE ROAD TILE, AND IT MUST DRAW.** Under the stored-path model this was the degenerate case a
# one-point polyline had to bail on; per tile it is the ORDINARY case — a road forms tile by tile, and
# the first tile of one is a road. It is kept as its own separate run because under the connection-mask
# model it is now a genuinely DISTINCT rendering case — a centre disc with no arms — rather than the
# accident it used to be. Placed clear of every run above, so nothing links to it.
# Placed clear of the runs above (row 11 is two rows from row 9, so no odd-r neighbour is a road) AND
# clear of the minimap's own CanvasLayer in the bottom-right, which is not hidden with the map and sat
# squarely on top of the one tile this case exists to show.
const ROAD_LONE_TILE := [[4, 11]]
# State "herd corridor trail" (issue #215). A migrating herd's Migrate legs bank route traffic, so the
# corridor it walks wears into `route:path` → `route:trail` rows on the ordinary `routes` section and is
# drawn by the ordinary road art — there is no herd-specific trail ink any more. The fixture is that
# corridor mid-wear: the herd walks NORTH→SOUTH down one column, its oldest tiles already worn to an
# idle TRAIL and its newest ones still PATH rows climbing toward it, down to the tile it has just
# stepped onto — ONE pass in, a small fraction of the trail rung.
const HERD_CORRIDOR_HERD_ID := "game_deer_corridor"
# Clear of BAND_X/BAND_Y (8, 6) — the fixture band's tent marker stands on that hex in every state
# built from `_base_snapshot`.
const HERD_CORRIDOR_COL := 5
const HERD_CORRIDOR_ROWS := [3, 4, 5, 6, 7, 8, 9]
const HERD_CORRIDOR_BIOMASS := 600.0
# Per corridor row, north → south: the rung the tile HOLDS and its meter toward the next one. The two
# trail tiles are idle (`ROAD_IDLE_RUNG_METER`, nothing rising); the path tiles are climbing, and the
# last — the herd's own tile — is the LOW-WEAR case: one pass past a fresh path.
const HERD_CORRIDOR_LOW_WEAR := 0.05
const HERD_CORRIDOR_WEAR := [
	[HudRouteVocab.RUNG_KEY_TRAIL, ROAD_IDLE_RUNG_METER],
	[HudRouteVocab.RUNG_KEY_TRAIL, ROAD_IDLE_RUNG_METER],
	[HudRouteVocab.RUNG_KEY_PATH, 0.75],
	[HudRouteVocab.RUNG_KEY_PATH, 0.5],
	[HudRouteVocab.RUNG_KEY_PATH, 0.25],
	[HudRouteVocab.RUNG_KEY_PATH, 0.1],
	[HudRouteVocab.RUNG_KEY_PATH, HERD_CORRIDOR_LOW_WEAR],
]

# The bill a road in shortfall carries. Any figure at or above `SourceForecast.UPKEEP_WORK_MIN` puts
# it in the danger ink; these are the middle rung's own numbers so the frame states a real road.
# **A ROAD THAT HAS REACHED ITS RUNG AND HAS NOTHING RISING ABOVE IT.** Every road frame here stages
# this, because it is the state a road sits in for as long as nobody is raising the next rung — the whole
# free floor, most of the time.
#
# ⛔ **THAT STATE PUBLISHES A *FULL* METER, AND THIS CONST USED TO STAGE `0.0`.** `build_fraction`
# measures the rung AT RISK, which is the HELD rung while nothing is banked (`routes::road_at_risk_rung`),
# so `ROAD_METER_COMPLETE` is what an idle road actually sends and `0.0` is a reading the sim can never
# produce — a road that IS raising has banked work and therefore a meter strictly above zero. Staged at
# the impossible value these frames agreed with the renderer about something the wire never says, which
# is how every idle road came to draw one rung too high with the map frames still looking right.
const ROAD_IDLE_RUNG_METER := HudRouteVocab.ROAD_METER_COMPLETE
const ROAD_DEMAND := 3.4
const ROAD_SHORTFALL := 1.7
const ROAD_KEPT := 0.0
# Whose job every kept road in the frame is. The map draw reads no keeper — a road's ink is its RUNG
# and its at-risk state, never who holds it — so this is here to make the rows the shape the wire
# sends rather than to move a pixel.
const ROAD_KEEPER_BAND := 1
# …and the multiple distance put on the price, at its no-cost reading.
const ROAD_REMOTENESS_AT_HOME := 1.0

# State "max zoom". How far the achieved hex radius may sit from `base_hex_radius × MAX_ZOOM_FACTOR`
# before the state is no longer judging the cap. Both sides are floats computed through the clamp in
# `_update_layout_metrics`, so an exact compare would be a coin flip on the last bit; a fraction of a
# pixel is far tighter than any zoom step (the smallest, MOUSE_ZOOM_STEP, moves the radius by ~0.2 ×
# base) yet immune to float drift.
const MAX_ZOOM_RADIUS_EPSILON := 0.01
## The swipe probe: a zoom with room either side, and a swipe toward "zoom in" that also has a sideways part to pan by.
const SWIPE_PROBE_ZOOM := 3.0
const SWIPE_PROBE_DELTA := Vector2(4.0, -4.0)

# The zoom-rail LADDER guard (`_assert_zoom_ladder`), in RUNGS above MIN_ZOOM_FACTOR so the probes
# follow ZOOM_BUTTON_STEP rather than restating it. The on-rung probe sits clear of both limits, so
# a click in either direction is a real move and not a clamp. The off-grid probe sits MID-WAY
# between two rungs — far enough from both that neither a round-up nor a round-down bug can land on
# the expected answer by luck, which a probe near either neighbour would let happen.
const LADDER_ON_RUNG := 2.0
const LADDER_PROBE_RUNG := 4.0
const LADDER_OFF_RUNG_FRACTION := 0.54
# Clicks in the printed ladder walk: enough to run MIN_ZOOM_FACTOR to the clamp at MAX_ZOOM_FACTOR
# and show the short final step, so the whole rail reads in one line of the log.
const LADDER_WALK_CLICKS := 13

# --- State "overlay choice" -------------------------------------------------------------------------
# The roster's composition, and that a held channel SURVIVES the next snapshot. The fixture publishes
# one channel with real values, one flagged `placeholder`, forage and terrain-tag data.
const PICKER_CHANNEL_LIVE := "sentiment"
const PICKER_CHANNEL_LIVE_LABEL := "Sentiment"
const PICKER_CHANNEL_STUB := "military"
const PICKER_CHANNEL_STUB_LABEL := "Force Readiness"
const PICKER_LIVE_RAW_SCALE := 100.0
# A third channel, painted in steps.
const PICKER_CHANNEL_OWN_RAMP := MapView.FORAGE_OVERLAY_KEY
const PICKER_CHANNEL_OWN_RAMP_LABEL := "Forage"
# Two tag bits with names, so the tag legend has something to count. The masks are per-tile; a tile's
# bit is chosen off its column so the two tags split the map rather than landing on one hex.
const PICKER_TAG_BIT_A := 1
const PICKER_TAG_BIT_B := 2
const PICKER_TAG_LABEL_A := "Riverine"
const PICKER_TAG_LABEL_B := "Upland"
# The roster the fixture must produce: the empty key leads (`PLACEMENT_FIRST`), the wire's own order
# follows, and the client-side tag channel is last (`PLACEMENT_LAST`).
const PICKER_EXPECTED_ORDER := ["", PICKER_CHANNEL_LIVE, PICKER_CHANNEL_STUB,
	PICKER_CHANNEL_OWN_RAMP, "terrain_tags"]
# Biome ids the picker fixture paints the map with, so the bare map's legend has several rows to show.
# Transcribed from the pasture fixture's own table, which is the sim's terrain id space.
#
# **THERE ARE ENOUGH OF THEM TO SCROLL, deliberately.** The legend caps at `LEGEND_MAX_HEIGHT` and the
# reserved scrollbar gutter is only judgeable against a bar that is actually SHOWN — a short key
# renders the same either way, which is how the value column came to be running under the bar in the
# first place.
const PICKER_BIOME_IDS := [0, 1, 6, 8, 9, 10, 11, 12, 14, 15, 17, 20, 22, 24, 26, 30]
# The floor the biome-key assertion holds the legend to. Under the roster, so the claim survives a
# biome that happens not to land on a tile but fails a merge that dropped the table.
const PICKER_BIOME_ROWS_MIN := 12

# --- THE `ready_for_improvement` CHANNEL (docs/plan_knowledge_screen.md §7) ------------------------------
# The AGGREGATE ⌃: every source that could climb a rung right now, painted at once. Its fixture
# extends the ⌃-mark fixture (`_snapshot_work_ready`) rather than replacing it, so the per-source
# badges and the channel are asked about the SAME sources. **The two do not answer identically any
# more, and must not**: a lit hex here is a strict SUBSET of the hexes wearing a ⌃, because this
# channel also asks whether the source has been IMPROVED at all and whether it is the player's.
#
# What the extension adds is the half the badge cannot have: sources NOBODY IS WORKING. The badge is
# drawn on a worked source's own marker, so a map of unworked opportunities is exactly what the
# aggregate is for, and the legend's nearest-unworked line has nothing to name without them.
# **THE STANDING CASE: A FIELD YOU BUILT AND WALKED AWAY FROM.** Tended, ours, sowable and ungated,
# with NOBODY on it — and it lights, because being improved is enough on its own. It was a dark
# control for one round, when condition 1 was "worked" alone; that rule hid exactly this tile.
const READY_UNWORKED_NEAR := Vector2i(9, 5)
const READY_UNWORKED_HERD := Vector2i(4, 3)    # a tamed pen-ceiling herd nobody hunts → offers Corral
const READY_UNWORKED_HERD_ID := "game_aurochs_11"
# **THE HEADLINE CASE, AND IT LIGHTS.** Wild ground band 2 is working, with Cultivation learned: the
# FIRST rung on a source carrying no improvement at all. The rule this replaced demanded an EXISTING
# improvement to upgrade, which can never show a first improvement — reported from play as a faction
# that had just learned Herding, was hunting two tamable herds, and saw an empty map.
const READY_FIRST_RUNG := Vector2i(2, 10)
# Its animal twin, hunted by band 1 — a wild herd with Herding learned, so Tame is on offer now.
const READY_FIRST_RUNG_HERD := Vector2i(10, 4)
const READY_FIRST_RUNG_HERD_ID := "game_sheep_11"
# **THE OWNERSHIP CONTROL: WORKED, IMPROVED, UPGRADEABLE — AND NOT OURS.** Identical to
# `READY_UNWORKED_NEAR` in every ladder respect and worked like the lit sources, so a stated foreign
# owner is the ONLY term separating it from a lit tile.
const READY_FOREIGN := Vector2i(14, 2)
const READY_FOREIGN_FACTION := 1
# **THE LADDER CONTROL** — a WORKED, tended patch whose composition may climb nothing further
# (`can_cultivate` and `can_sow` both false), so no amount of knowledge opens a rung on it. Tended
# rather than wild so the LADDER question is the only thing refusing it.
const READY_BARREN_LADDER := Vector2i(12, 9)
# A half-cultivated patch NOBODY works — dark twice over (unworked, and mid-build), and kept for
# exactly that: it is the shape the fixture carried while the rule was "already improved", and a
# regression that re-lit it would otherwise be silent.
const READY_HALF_BUILT := Vector2i(5, 2)
const READY_HALF_BUILT_PROGRESS := 0.55
# **A TENDED PATCH PART-WAY INTO A FIELD, WITH NOTHING DECLARED — AND IT LIGHTS.** There is no
# "already being built" test: `next_rung_ready` declines only the verb a crew has DECLARED, and a
# meter carrying work that nobody has ordered is a rung the player really can put builders on. It was
# a dark control while the channel carried that fourth test; dropping the test is what lights it.
const READY_MID_FIELD := Vector2i(10, 10)
const READY_MID_FIELD_PROGRESS := 0.6
# The ladder position an UNTOUCHED patch stands at — `forage::RUNG_UNSTARTED`, restated here because
# `_stamp_patch_owner` compares each build meter against it. Anything strictly above it is work
# somebody has sunk into the patch, which is precisely when the sim records an owner.
const READY_LADDER_UNSTARTED := 0.0
# The SECOND player band. It works exactly one source — `READY_FIRST_RUNG`, beside it — so it supplies
# both the anchor for the nearest-moves-with-the-selection claim and the tile that claim names. With
# one band the anchor and its fallback are the same tile and a broken selection read passes.
const READY_SECOND_BAND_ENTITY := 9002
const READY_SECOND_BAND_TILE := Vector2i(2, 9)
# What the fixture's ladder offers, spelled out so a count assertion says WHICH source it expected
# rather than only a number. FOUR patches — `FORAGE_A` (worked + tended → Sow), `READY_FIRST_RUNG`
# (worked + wild → Cultivate), `READY_UNWORKED_NEAR` (improved, nobody on it → Sow) and
# `READY_MID_FIELD` (improved, part-way into a Field nobody declared → Sow) — and THREE herds: the
# worked deer (Corral), the worked wild sheep (Tame) and the abandoned tamed aurochs (Corral).
# Four more sources are staged to stay dark, each for a different reason.
const READY_EXPECTED_PATCHES := 4
const READY_EXPECTED_HERDS := 3
const READY_EXPECTED_READY := 7
# The knowledge row that opens all four rungs — the same one `map_worked_ready` pushes, restated here
# because this state also drives the EMPTY case by clearing it, and the two have to be one edit apart.
const READY_FULL_KNOWLEDGE := {
	"cultivation": 1.0, "seed_selection": 1.0, "herding": 1.0, "penning": 1.0,
}
# The SCALING PROBE's synthetic world (§7: "measure that before assuming it is cheap"). A live
# earthlike is 256×192 and the sim seeds a forage patch on EVERY food-module tile that carries any
# human-edible capacity, with no cap anywhere in the capture — so the honest question is not "is one
# `RungGates` call fast" but "what does a map's worth of them cost". The probe builds a patch on every
# tile of a full-size grid, which is the ceiling rather than the expectation.
const READY_PROBE_GRID_W := 256
const READY_PROBE_GRID_H := 192

var _map: Node2D
# Where _snapshot_rivers put the MINOR-only navigable head (see RIVER_BRANCH_TERMINUS_CORNER). Reported
# back rather than recomputed, because the placement walks the trunk and has to dodge it; (-1, -1) if the
# grid left no room for one (the far-zoom grid is built after the close-ups, so it may overwrite this).
var _river_branch_head := Vector2i(-1, -1)
# Where _snapshot_rivers put the MID-CHAIN tributary junction (see RIVER_MIDCHAIN_MIN_COL_MARGIN). Reported
# back for the same reason as the branch head; (-1, -1) if the grid left no room for one.
var _river_midchain_junction := Vector2i(-1, -1)
# Where _snapshot_rivers_notch put the head hex whose inflow corner and single exit side flank the SAME
# vertex — the geometry that used to draw a NOTCH. Reported back so the crop can centre on it.
var _river_notch_head := Vector2i(-1, -1)
# Where _snapshot_rivers_lake_alongside put the one-hex inland_sea ringed by navigable hexes that merely
# run ALONGSIDE it (no channel exits toward the lake) — the @21,61 case the shore-pass mouth test fixes.
var _river_lake_hex := Vector2i(-1, -1)

# The canvas currently pinned. A state changes it through _set_canvas() and does NOT restore it — every
# state that needs a particular canvas asks for it, and today's frames depend on that sequence. The
# aspect-matched pasture/forage/danger states switch to PASTURE_WINDOW_SIZE and leave it there (the
# river states inherit it); the ANNOTATION states that follow switch back to DEFAULT_CANVAS_SIZE,
# because their fixtures are authored against the GRID_W×GRID_H grid like the earlier states.
var _canvas_size: Vector2i = DEFAULT_CANVAS_SIZE
# How many times `_fail` fired this run — the ONE input to the exit status (see `_finish`).
var _failures := 0

## The hang guard, a child node in `map_preview.tscn` (`tools/preview_watchdog.gd`) — the `ui_preview` /
## `band_panel_preview` treatment. The whole run is one long `await`ing `_ready()` whose last line is
## `_finish()`, so a runtime error aborts it without ever exiting, and a parse error in this script
## leaves the root node scriptless: either way the process idles forever with no FAIL and no status.
## (`blend_probe` did exactly that for 20+ minutes on a parse error, and printed nothing.) The
## watchdog lives OUTSIDE this script, so it runs even then; `_settle` — which every state reaches —
## is the sign of life, and `_finish` disarms it.
const WATCHDOG_NODE := "Watchdog"
const WATCHDOG_PROGRESS_METHOD := "note_progress"
var _watchdog: Node = null

func _ready() -> void:
	HudArmyVocab.apply_learning(ArmyFx.levers())
	# ⛔ **THE RUN OWNS THE POINTER** — a pixel harness must open a REAL window, and a
	# real window receives the human's mouse. See `tools/harness_window.gd`.
	HarnessWindow.seal_from_real_mouse(get_window())
	_watchdog = _resolve_watchdog()
	# FREEZE ANIMATION TIME. What it buys: with the canvas pinned, the only remaining run-to-run
	# difference was animated content, so this is what makes the frame set a STRICT BIT-IDENTITY
	# REFERENCE (56/56 identical across runs) — which is the whole reason the harness exists, since a
	# frame that varies cannot be pixel-diffed to prove a refactor changed nothing. What it costs:
	# every animation renders at a FIXED PHASE rather than being sampled wherever the clock happened
	# to land. It affects 14 frames — the 11 `map_rivers*` (the shader's `TIME * river_flow_speed`
	# channel scroll), `map_trade_highlight` and `map_expeditions` (the `delta`-driven targeting and
	# awaiting-expedition pulses); every other frame is byte-identical with or without it.
	#
	# Nothing is erased by freezing at phase 0, and that was checked against the draw code before it
	# was taken, not assumed: both pulses are the `0.5 + 0.5 * sin(t)` idiom, so t = 0 is the MIDPOINT
	# (0.5) rather than zero amplitude — the awaiting ring draws at 1.46x radius / 0.65 alpha and the
	# quarry glow at 0.60x / 0.675 — and the river's phase is a UV OFFSET whose coverage alpha comes
	# from a purely geometric `smoothstep`, so the channel, banks and taper are unaffected. The
	# targeting frame's eligibility test (which herds are valid quarries) is pure distance and never
	# touched the pulse at all. `_settle` waits on `process_frame`, which still fires at time_scale 0.
	Engine.time_scale = 0.0
	_pin_canvas(get_window())
	DirAccess.make_dir_absolute(OUT_DIR)
	_map = MAP_VIEW.new()
	add_child(_map)
	# STATE THE FOG CONDITION, never inherit it. `MapView._fow_enabled` defaults to `true` (it fails
	# CLOSED, so the live client cannot draw a revealed frame before the first snapshot's
	# `fog_enabled` arrives), and the states below — through `map_band_pending` — used to render on
	# whatever that default happened to be. When it was `false` they came out unfogged by accident;
	# the day it flipped, all five silently rendered as blank fog with their subject gone. Any state
	# that wants fog says so at its own site (the first is `map_sites_fogged`); this seats the
	# baseline for every state before it.
	_map.set_fow_enabled(false)
	# STATE THE INPUT-SPEED CONDITION too, by the same rule and for the same reason. The autoload has
	# already loaded the DEVELOPER'S real `user://client_settings.cfg`, and `MapView.zoom_step` scales
	# ZOOM_BUTTON_STEP by `zoom_speed_multiplier` — so the river close-ups (which reach their zoom
	# through RIVER_JOIN_ZOOM_STEPS × zoom_step) rendered at a DIFFERENT zoom on any machine whose
	# Options slider had been moved, which silently breaks the bit-identity reference this frame set
	# is. Assign the members DIRECTLY, never the setters: a setter would _save over the player's own
	# prefs file, the contamination `band_panel_preview` isolates its config paths to avoid.
	ClientSettings.zoom_speed_multiplier = ClientSettings.ZOOM_SPEED_DEFAULT
	ClientSettings.pan_speed_multiplier = ClientSettings.PAN_SPEED_DEFAULT
	# …and the INTERFACE SCALE, out of the same file and by the same rule. `UiScaler` has already pushed
	# whatever the developer's Options slider holds onto the window's `content_scale_factor`, which
	# shrinks the logical viewport and makes MapView counter-scale itself — so every frame here would
	# re-project on a machine whose slider has been moved. Pin the member and re-emit `changed`, which
	# is what makes `UiScaler` and this harness's MapView both take the pinned value.
	ClientSettings.ui_scale = ClientSettings.UI_SCALE_DEFAULT
	ClientSettings.changed.emit()
	# PIN THE PALETTE, the theme half of the same contamination. `ClientSettings` read the developer's
	# real `user://client_settings.cfg` at boot and `HudPalette.apply()` has ALREADY installed whatever
	# theme it found, so a developer running Kiln would re-tint every frame in this set. Re-applying the
	# default here is safe at any point before UI is built: `HudStyle`/`MapView` and the vocabulary
	# modules are all re-derived by `apply`, and nothing on screen has read a colour yet.
	HudPalette.apply(HudPalette.DEFAULT_THEME)
	# THE ICONS ARE THIS HARNESS'S SUBJECT: slots, plates and rings. The living land draws most of the same
	# things into the ground and takes their icons down, and `living_land_preview` is where that is checked.
	ClientSettings.map_toggles[MapToggles.LIVING_LAND] = false
	# And STATE THE INPUT CONDITION — the third of the same family, the treatment `blend_probe` already
	# carries. This harness renders in a REAL window, so `MapView._unhandled_input` picks up the OS
	# cursor and draws a faint HOVER hex outline into whichever frame happens to be rendering when the
	# pointer is over the window. Measured here: `map_riverine_split` came back with a brightened hex
	# outline on ~1 run in 5 — 319 pixels at a max delta of 37, on a DIFFERENT hex each time (hence a
	# different hash each time), which is far too small to notice by eye and easily large enough to
	# defeat the byte-diff this frame set exists to support. No state here is driven by input, so drop
	# input entirely rather than trying to park the pointer.
	_map.set_process_unhandled_input(false)
	await get_tree().process_frame
	await get_tree().process_frame
	# Warm-up: the FIRST captured state came back all-black — the window is still sizing on the opening
	# frames, so the first viewport read-back has nothing in it. Burn a few settles here so State A is a
	# real frame like every state after it.
	for _i in WARMUP_SETTLES:
		await _settle()

	# State A — a band working two forage tiles + hunting a distant herd. Shows the
	# work-range ring (Chebyshev square), two strong-green worked forage tiles, and the
	# red herd ring + band→herd link (the herd sits OUTSIDE the ring: a far herd is worked by a work party).
	_display_snapshot(_snapshot_work())
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save("map_band_work")
	_assert_work_floor_marks()
	_assert_yield_label_component()

	# State A-overlap — the draw-ORDER guard for the yield labels. Every layer that used to paint OVER
	# them is forced to collide with one here: a herd parked ON a worked forage tile (its glyph lands in
	# a secondary slot right under that tile's label), a pending hunt on the already-hunted deer (dashed
	# hex + dashed band→herd link straight across the herd's label, on top of the confirmed red ring +
	# link), and a pending move whose dashed link crosses the second forage tile's label. The labels are
	# flushed LAST in _draw, so all of it must read UNDER the pills — no glyph or dash on the numbers.
	_display_snapshot(_snapshot_work_overlap())
	_map.selected_unit_id = BAND_ENTITY
	_map.set_labor_pending({
		BAND_ENTITY: {
			"turn": 0,
			"assign": {"hunt:game_deer_07": {"kind": "hunt", "x": 13, "y": 6, "herd_id": "game_deer_07"}},
			"move": {"x": OVERLAP_MOVE_X, "y": OVERLAP_MOVE_Y},
		}
	})
	_map._fit_map_to_view()
	await _settle()
	await _save("map_band_label_overlap")
	_map.set_labor_pending({})  # leave the pending overlay clear for the following states
	# State A-ready — THE ⌃ READY MARK (issue #412). Same band, but now the sources can climb: a
	# TENDED patch on sowable ground offers Sow, a fully TAMED "pen"-ceiling herd offers Corral, and a
	# third source (the wolf pack, ceiling "wild") offers nothing however much we know. The contrast is
	# the point — a chevron on every marker would prove nothing.
	#
	# Faction knowledge is PUSHED, not inherited: `map_preview` has no HUD, so the row that
	# `Hud.faction_knowledge_changed` normally supplies is set here directly. Without it every source
	# reads "not ready", which is the correct degradation but an unreadable frame.
	_display_snapshot(_snapshot_work_ready())
	_map.set_faction_knowledge({
		"cultivation": 1.0, "seed_selection": 1.0, "herding": 1.0, "penning": 1.0,
	})
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save("map_worked_ready")
	var cultivate_key: String = _map.secondary_food_key(WORK_CULTIVATE_X, WORK_CULTIVATE_Y)
	# ONE CREW FIGURE FOR A SITE: this frame's mid-Cultivate patch has 3 workers on its row and
	# `WORKED_READY_BUILDERS` builders on its build, and its `⚒` plate and source-list row read the whole 5.
	var site_badge: Dictionary = _map._band_overlays._badge_entry_for(cultivate_key)
	_assert_map("map_worked_ready — the patch's `⚒` badge counts workers PLUS builders (got %d, want %d)"
			% [int(site_badge.get("crew", -1)), WORK_CULTIVATE_WORKERS + WORKED_READY_BUILDERS],
		int(site_badge.get("crew", -1)) == WORK_CULTIVATE_WORKERS + WORKED_READY_BUILDERS)
	var ready_build_face := _badge_face(cultivate_key)
	_display_snapshot(_snapshot_work_unstaffed())
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save("map_worked_unstaffed")
	# ⛔ **THE PAIR IS THE CLAIM, SO THE PAIR IS ASSERTED — AND THIS WENT DEAD ONCE.** Both PNGs hashed
	# to the same value for as long as `BUILD_UNSTAFFED_SLIDING` was retired without the fixture
	# following, and a frame-pair whose difference nothing asserts becomes true the moment the feature
	# under it breaks. So the two badge FACES are compared off the renderer's one producer: the ready
	# frame's names the verb under way, the unstaffed one wears the stalled `⚠`, and they DIFFER.
	var unstaffed_build_face := _badge_face(cultivate_key)
	var unstaffed_build_glyph := String(
		_map._band_overlays._badge_entry_for(cultivate_key).get("building_glyph", ""))
	_assert_map("map_worked_unstaffed — the A/B really differs: `%s` under way becomes `%s` unstaffed"
			% [ready_build_face, unstaffed_build_face],
		ready_build_face != "" and unstaffed_build_face != ""
		and ready_build_face != unstaffed_build_face)
	_assert_map("map_worked_unstaffed — …and the difference is the STALLED face, on the same verb (`%s`)"
			% unstaffed_build_glyph,
		unstaffed_build_glyph != ""
		and ready_build_face == BandOverlayRenderer.BADGE_BUILDING_FORMAT % unstaffed_build_glyph
		and unstaffed_build_face
			== BandOverlayRenderer.BADGE_UNSTAFFED_FORMAT % unstaffed_build_glyph)
	# State A-wire — **THE SAME PATCHES, AS THE WIRE SHAPES THEM, JOINED AGAINST THE CATALOG THE WAY `Main` JOINS
	# THEM.** Every state above hands MapView a row `RUNG_FX` has already stamped, which is the harness
	# writing its own answer: a reader of a retired key, or a join that never happened, passes them all
	# (the playtest that asked for this saw no build icon and no held-rung icon on a live map). Here each
	# patch carries ONLY what the decoder emits per quote (`rung_key` + its numbers), the catalog arrives
	# as `ladder_rungs`, and `RungQuotes.enrich_sources` is the one thing that turns the two into verbs --
	# so a dead key fails this block rather than rendering as "nothing here".
	var wire := _snapshot_work_ready()
	RUNG_FX.stamp_snapshot(wire)
	var catalog: Array = RUNG_FX.ladder_rungs(false)
	for patch_variant in wire["forage_patches"]:
		var wire_patch: Dictionary = patch_variant
		wire_patch["rung_quotes"] = _wire_shaped_quotes(wire_patch.get("rung_quotes", []))
		for entry_variant in wire_patch.get("composition", []):
			(entry_variant as Dictionary)["rung_quotes"] = _wire_shaped_quotes(
				(entry_variant as Dictionary).get("rung_quotes", []))
	RungQuotes.enrich_sources(wire["forage_patches"], catalog)
	_map.display_snapshot(wire)
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save("map_worked_wire_quotes")
	var wire_building: Dictionary = _map._band_overlays._badge_entry_for(cultivate_key)
	_assert_map("map_worked_wire_quotes — the mid-Cultivate patch wears its BUILD glyph and meter off the joined quotes",
		String(wire_building.get("building_glyph", "")) != ""
		and absf(float(wire_building.get("building_progress", 0.0)) - 0.42) < 0.001)
	var farm_patch: Dictionary = _map.forage_patch_lookup.get(Vector2i(FORAGE_A_X, FORAGE_A_Y), {})
	_assert_map("map_worked_wire_quotes — a tended patch's held rung reads Cultivate off the joined quotes",
		RungQuotes.held_verb(farm_patch, "") == "cultivate"
		and SourceForecast.source_is_improved(farm_patch, ""))
	# …and a FARM: the top plant rung, held. Its quotes are both reached, so the standing verb is `sow`.
	for quote_variant in farm_patch.get("rung_quotes", []):
		(quote_variant as Dictionary)["reached"] = true
		(quote_variant as Dictionary)["progress"] = 1.0
	_assert_map("map_worked_wire_quotes — a Farm's held rung reads Sow, and it is improved",
		RungQuotes.held_verb(farm_patch, "") == "sow" and SourceForecast.source_is_improved(farm_patch, ""))
	_assert_map("map_worked_wire_quotes — wild ground holds nothing (the control)",
		RungQuotes.held_verb(
			_map.forage_patch_lookup.get(Vector2i(WORK_CULTIVATE_X, WORK_CULTIVATE_Y), {}), "") == ""
		and not SourceForecast.source_is_improved(
			_map.forage_patch_lookup.get(Vector2i(WORK_CULTIVATE_X, WORK_CULTIVATE_Y), {}), ""))
	# State A-held -- **THE STEP A SOURCE HOLDS, ON ITS MARKER.** Three frames over the worked-ready fixture, each
	# moving only the held rung of the three worked sources (patch A, patch B, the deer), asserted off the badge
	# entry the renderer queues (`held_glyph` / `held_label`) -- a draw call renders into a canvas and no
	# harness reads a glyph back off one. A is the hex that is never building anything, B is the one with a
	# live build above its held step, and the deer is the herd.
	_display_held(true, false, true, 0.3, false, "")
	await _held_frame("map_held_tended_building_farm")
	_assert_held("patch B, tended and building a Farm: the Tended mark AND the build arc coexist",
		_held_entry(false), "Tended patch", true)
	_assert_held("…patch A, tended and idle, wears the same Tended mark and no arc", _held_entry(true), "Tended patch", false)
	_assert_held("…the tamed deer wears its own mark", _held_herd_entry(), "", false, false)
	await _zoom_on(Vector2i(FORAGE_A_X + 1, FORAGE_A_Y + 1))
	await _save("map_held_tended_building_farm_close")
	_display_held(true, true, false, 0.0, false, "")
	await _held_frame("map_held_farm")
	_assert_held("a Farm wears the Farm mark", _held_entry(true), "Farm", false)
	_display_held(true, true, false, 0.0, true, "")
	await _held_frame("map_held_pen")
	_assert_held("a Pen wears the Pen mark", _held_herd_entry(), "", false, false)
	_display_held(true, true, false, 0.0, true, "ranch")
	await _held_frame("map_held_ranch")
	var ranch_entry := _held_herd_entry()
	_assert_map("map_held_ranch -- a Pen at a size tier wears the TIER's mark, not the Pen's (`%s`)"
			% String(ranch_entry.get(BandOverlayRenderer.HELD_MARK_GLYPH_KEY, "")),
		String(ranch_entry.get(BandOverlayRenderer.HELD_MARK_GLYPH_KEY, ""))
			== String(HudSelectionVocab.HELD_TIER_MARKS["ranch"])
		and String(ranch_entry.get(BandOverlayRenderer.HELD_MARK_LABEL_KEY, "")) != "")
	await _zoom_on(Vector2i(_map._herd_by_id("game_deer_07").get("x", 0), _map._herd_by_id("game_deer_07").get("y", 0)))
	await _save("map_held_ranch_close")
	_assert_map("map_held_ranch -- wild ground wears NO mark (the control): the wolf's marker carries none",
		BandOverlayRenderer.held_step_mark(_map._herd_by_id("game_wolf_03")).is_empty()
		and BandOverlayRenderer.held_step_mark({}).is_empty())
	_assert_map("map_held_ranch -- the mark is DRIVEN by the quotes: a source with its quotes emptied wears none",
		BandOverlayRenderer.held_step_mark({"rung_quotes": []}).is_empty())
	_map.set_faction_knowledge({})  # leave the following states on the honest "knows nothing" default

	# State A-offsite -- **A WORKED PATCH OFF A GATHERING SITE WEARS THE FOOD MARKER** (#979). Seed
	# Selection lets a band farm fertile ground that carries no food module; the patch is a
	# `forage_patches` row plus a `forage` labor row, and used to draw nothing. Here patch A (a worked
	# Farm) and patch B (worked, mid-Cultivate) have their food modules REMOVED; a built, UNWORKED Farm
	# sits on another tile as the control. Fog is OFF so every tile is visible; the band is left
	# UNSELECTED, because the marker must draw without selection.
	_map.set_fow_enabled(false)
	var offsite_snap := _snapshot_work_ready()
	var kept_modules: Array = []
	for module_variant in offsite_snap["food_modules"]:
		var module: Dictionary = module_variant
		if int(module.get("x", -1)) != FORAGE_A_X and int(module.get("x", -1)) != WORK_CULTIVATE_X:
			kept_modules.append(module)
	offsite_snap["food_modules"] = kept_modules
	for patch_variant in offsite_snap["forage_patches"]:
		var offsite_patch: Dictionary = patch_variant
		if int(offsite_patch.get("x", -1)) == FORAGE_A_X:
			offsite_patch["is_cultivated"] = true
			offsite_patch["is_field"] = true
			offsite_patch["current_rung"] = RUNG_FX.patch_rung_key(true, true)
	var unworked_patch := _ready_patch(Vector2i(OFFSITE_UNWORKED_X, OFFSITE_UNWORKED_Y), true, true, true)
	unworked_patch["is_field"] = true
	unworked_patch["current_rung"] = RUNG_FX.patch_rung_key(true, true)
	offsite_snap["forage_patches"].append(unworked_patch)
	_display_snapshot(offsite_snap)
	_map.set_faction_knowledge({"cultivation": 1.0, "seed_selection": 1.0})
	_map.selected_unit_id = -1
	_map.selected_tile = Vector2i(-1, -1)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_offsite_farm_worked")
	var offsite_a_key: String = _map.secondary_food_key(FORAGE_A_X, FORAGE_A_Y)
	var offsite_b_key: String = _map.secondary_food_key(WORK_CULTIVATE_X, WORK_CULTIVATE_Y)
	var offsite_idle_key: String = _map.secondary_food_key(OFFSITE_UNWORKED_X, OFFSITE_UNWORKED_Y)
	var offsite_a_entry: Dictionary = _map._band_overlays._badge_entry_for(offsite_a_key)
	_assert_map("map_offsite_farm_worked -- worked off-site tiles get a marker slot with the band UNSELECTED",
		not _map.food_site_lookup.has(Vector2i(FORAGE_A_X, FORAGE_A_Y))
		and _map.secondary_slot_of(offsite_a_key) >= 0 and _map.secondary_slot_of(offsite_b_key) >= 0)
	_assert_map("map_offsite_farm_worked -- the Farm tile's badge carries its crew (%d) and the Farm held mark"
			% int(offsite_a_entry.get("crew", -1)),
		int(offsite_a_entry.get("crew", -1)) == OFFSITE_FARM_CREW
		and String(offsite_a_entry.get(BandOverlayRenderer.HELD_MARK_GLYPH_KEY, "")) != ""
		and String(offsite_a_entry.get(BandOverlayRenderer.HELD_MARK_LABEL_KEY, "")) == "Farm")
	_assert_map("map_offsite_farm_worked -- an UNWORKED off-site Farm stays unmarked (the control)",
		_map.secondary_slot_of(offsite_idle_key) == -1)

	# State A-people -- **A WORKED HEX IS OUTLINED IN THE PEOPLE'S COLOUR, FOR EVERY PEOPLE**. Our worked
	# Farm and Cultivate hexes (band unselected) wear OUR people's outline whatever the job colour; a hex
	# another people works, a herd another people works, and a hex worked by BOTH (the Farm hex, plus a
	# second row from the same people that must not add a third outline) each wear one outline per people,
	# nested in ascending faction id. Rows are `warn_off.foreign_workings` shaped.
	var people_deer: Dictionary = _map._herd_by_id("game_deer_07")
	var people_deer_tile := Vector2i(int(people_deer.get("x", -1)), int(people_deer.get("y", -1)))
	var people_only_tile := Vector2i(OFFSITE_UNWORKED_X, OFFSITE_UNWORKED_Y)
	var people_both_tile := Vector2i(FORAGE_A_X, FORAGE_A_Y)
	_map.set_foreign_workings([
		{"source": {"kind": 0, "x": people_only_tile.x, "y": people_only_tile.y, "herd_id": ""},
			"x": people_only_tile.x, "y": people_only_tile.y, "faction": PEOPLE_FOREIGN_A, "band": 0},
		{"source": {"kind": 1, "x": 0, "y": 0, "herd_id": "game_deer_07"},
			"x": people_deer_tile.x, "y": people_deer_tile.y, "faction": PEOPLE_FOREIGN_B, "band": 0},
		{"source": {"kind": 0, "x": people_both_tile.x, "y": people_both_tile.y, "herd_id": ""},
			"x": people_both_tile.x, "y": people_both_tile.y, "faction": PEOPLE_FOREIGN_A, "band": 0},
		{"source": {"kind": 1, "x": 0, "y": 0, "herd_id": "game_wolf_03"},
			"x": people_both_tile.x, "y": people_both_tile.y, "faction": PEOPLE_FOREIGN_A, "band": 0},
	])
	await _settle()
	await _save("map_people_outlines")
	var people_image: Image = await _capture()
	var people_on: Dictionary = _map._band_overlays._people_on_tiles
	_assert_map("map_people_outlines -- our worked Farm hex is outlined for OUR people (faction %d)"
			% HudConst.PLAYER_FACTION_ID,
		_people_ids_on(people_on, Vector2i(WORK_CULTIVATE_X, WORK_CULTIVATE_Y))
			== [HudConst.PLAYER_FACTION_ID])
	_assert_map("map_people_outlines -- a hex another people works gets that people's outline alone",
		_people_ids_on(people_on, people_only_tile) == [PEOPLE_FOREIGN_A])
	_assert_map("map_people_outlines -- a herd another people works outlines the herd's tile (beside ours: we hunt it too)",
		_people_ids_on(people_on, people_deer_tile) == [HudConst.PLAYER_FACTION_ID, PEOPLE_FOREIGN_B])
	_assert_map("map_people_outlines -- a hex worked by both shows both, once each, in ascending id",
		_people_ids_on(people_on, people_both_tile) == [HudConst.PLAYER_FACTION_ID, PEOPLE_FOREIGN_A])
	_assert_people_outline_pixel("map_people_outlines -- the foreign hex's edge is drawn in its people's colour",
		people_image, people_only_tile, 0, PEOPLE_FOREIGN_A)
	_assert_people_outline_pixel("map_people_outlines -- the herd tile's edge is drawn in its people's colour",
		people_image, people_deer_tile, 1, PEOPLE_FOREIGN_B)
	_assert_people_outline_pixel("map_people_outlines -- our own worked hex's edge is OUR people's colour, not the job's",
		people_image, Vector2i(WORK_CULTIVATE_X, WORK_CULTIVATE_Y), 0, HudConst.PLAYER_FACTION_ID)
	_assert_people_outline_pixel("map_people_outlines -- the shared hex's outer outline is ours",
		people_image, people_both_tile, 0, HudConst.PLAYER_FACTION_ID)
	_assert_people_outline_pixel("map_people_outlines -- ...and the nested one inside it is theirs",
		people_image, people_both_tile, 1, PEOPLE_FOREIGN_A)
	await _assert_people_borders_join()
	# A delta that omits the warn_off section never reaches the map, so the last rows stand; a world reset clears them.
	_map._band_overlays.reset_world_state()
	_assert_map("map_people_outlines -- the world reset clears the foreign workings",
		_map._band_overlays._foreign_workings.is_empty())
	_display_snapshot(offsite_snap)
	_map.set_faction_knowledge({})  # leave the following states on the honest "knows nothing" default

	# State A-far — the SAME worked band on a large grid so fitted hexes go tiny (radius <
	# ICON_MIN_DETAIL_RADIUS): the per-source yield labels + ⚠ must LOD-SUPPRESS so far zoom stays a
	# clean token/highlight view, not floating-text soup. Regression guard for the yield-label LOD gate.
	_display_snapshot(_snapshot_work_on_grid(YIELD_FAR_GRID_W, YIELD_FAR_GRID_H))
	_map.selected_unit_id = BAND_ENTITY
	_map.selected_tile = Vector2i(-1, -1)
	_map._fit_map_to_view()
	await _settle()
	if _map.last_hex_radius >= LOD_MIN_RADIUS:
		push_warning("map_preview: yield-farzoom fitted radius %.1f >= LOD gate %.1f — this state no longer guards the LOD suppression; grow YIELD_FAR_GRID_*" % [_map.last_hex_radius, LOD_MIN_RADIUS])
	await _save("map_band_yield_farzoom")

	# State B — the same band with scouts staffed: scouting no longer draws a map highlight
	# (its effect is the extended sight visible in the fog; `watched_radius` is the
	# watched-ground edge, not a reveal disc). This state is a regression guard that NO blue
	# scouted disc appears — only the work-range ring + the single worked forage tile.
	_display_snapshot(_snapshot_scout())
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save("map_band_scout")

	# State C — optimistic pending overlay: a just-issued forage assign (new tile) + a pending
	# move destination show in a distinct dashed-amber style, over the confirmed highlights.
	_display_snapshot(_snapshot_work())
	_map.selected_unit_id = BAND_ENTITY
	_map.set_labor_pending({
		BAND_ENTITY: {
			"turn": 0,
			"assign": {"forage:6,7": {"kind": "forage", "x": 6, "y": 7, "herd_id": ""}},
			"move": {"x": 8, "y": 9},
		}
	})
	_map._fit_map_to_view()
	await _settle()
	await _save("map_band_pending")

	# State D — Wondrous Sites: a landmark (⛰) and a settle-site (⛲) glyph marker, plus one
	# placed on the herd tile to exercise the overlap nudge (offset up so both stay legible).
	_map.set_labor_pending({})  # clear State C's pending overlay so this frame reads clean
	_map.set_fow_enabled(false)
	_display_snapshot(_snapshot_sites())
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save("map_sites")

	# State E — persistence under fog: FoW on, every tile only Discovered (remembered) except the
	# band's own hex (Active). A discovered site is permanent knowledge, so all three glyph markers
	# must STILL render on the fogged/remembered tiles (unlike the Active-only herd/food markers).
	_map.set_fow_enabled(true)
	_display_snapshot(_snapshot_sites_fogged())
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save("map_sites_fogged")

	# State F — scouting expeditions (docs/plan_exploration_and_sites.md §2): alongside the
	# resident band (solid faction dot, unchanged) two detached parties render as hollow
	# flag discs — one Outbound, one Awaiting-orders (pulsing amber ring). Verifies the distinct
	# marker + idle indicator without disturbing resident-band rendering.
	_map.set_fow_enabled(false)
	_display_snapshot(_snapshot_expeditions())
	_map.selected_unit_id = -1
	_map._fit_map_to_view()
	await _settle()
	await _save("map_expeditions")

	# State G — multi-band card stack (hex-icon-stack UX): 4 player bands on one hex render as an
	# up-right offset stack (top card + 2 darkened/shrunk back cards) plus a `×4` count badge, the tile
	# carries the white selection outline, and the active (selected) band is the full-brightness top
	# card — no per-token ring.
	_map.set_fow_enabled(false)
	_display_snapshot(_snapshot_stack(4))
	_map.selected_tile = Vector2i(BAND_X, BAND_Y)
	_map.selected_unit_id = STACK_ENTITY_BASE + 1   # not the first band → verifies active reordering
	_map._fit_map_to_view()
	await _settle()
	await _save("map_band_stack")

	# State H — mixed hex: a band (center token) sharing a hex with 1 herd + 1 food site + 3 wonders.
	# Exercises the fixed edge slots (3 visible icons) AND the `+N` overflow chip (2 spill over), on a
	# selected hex (white outline). Priority fill is wonder → food → herd.
	_map.set_fow_enabled(false)
	_display_snapshot(_snapshot_mixed())
	_map.selected_tile = Vector2i(BAND_X, BAND_Y)
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save("map_mixed_hex")

	# State — THE OVERFLOW CHIP CARRIES WHAT IT HIDES (issue #412). Same crowded hex, but now the band
	# WORKS the herd and the food site standing on it, and the three wonders take every visible slot —
	# so both worked sources fall past the cap and have no marker to ring. Without the roll-up the chip
	# would read a bare `+2` over a hex where two sources are staffed and one can climb a rung, which
	# is precisely the "silent cap reads as nothing here" failure this feature exists to fix.
	_display_snapshot(_snapshot_mixed_worked())
	_map.set_faction_knowledge({
		"cultivation": 1.0, "seed_selection": 1.0, "herding": 1.0, "penning": 1.0,
	})
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save("map_overflow_worked")
	_map.set_faction_knowledge({})

	# State "riverine split" — the terrain-aware riverine_delta food glyph. Two riverine_delta food
	# sites on different terrains in one frame: the LEFT marker sits on an open navigable river (🐟),
	# the RIGHT marker on a dry alluvial-plain floodplain (🎋). Proof that FoodIcons.for_site splits
	# fish↔reeds off the terrain MapView stamps onto each site (so the map marker + HUD row can't disagree).
	_map.set_fow_enabled(false)
	_display_snapshot(_snapshot_riverine_split())
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_riverine_split")

	# State "site sprites" — the FOOD-SITE SPRITE ROSTER: every bundled site icon in one frame,
	# including the hunted-site deer and the unknown-module sprig. Judge swapped/clipped art here.
	_map.set_fow_enabled(false)
	_display_snapshot(_snapshot_site_sprites())
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_site_sprites")

	# State I — far-zoom level-of-detail: a large grid makes fitted hexes tiny (radius <
	# ICON_MIN_DETAIL_RADIUS), so secondary edge icons + count/overflow chips are suppressed — only
	# the primary band tokens draw. Regression guard that far zoom stays legible, not a glyph soup.
	_map.set_fow_enabled(false)
	_display_snapshot(_snapshot_far_zoom())
	_map.selected_unit_id = -1
	_map.selected_tile = Vector2i(-1, -1)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_far_zoom")

	# State J — selected hex containing a herd: the white hex outline is the SOLE selection cue;
	# the herd glyph gets NO ring (fixes the redundant/confusing circle and the split-state where a
	# migrating herd's ring diverged from the outline). selected_herd_id targets the herd on the tile.
	_map.set_fow_enabled(false)
	_display_snapshot(_snapshot_herd_on_tile())
	_map.selected_tile = Vector2i(BAND_X, BAND_Y)
	_map.selected_herd_id = HERD_ON_TILE_ID
	_map.selected_unit_id = -1
	_map._fit_map_to_view()
	await _settle()
	await _save("map_herd_selected")

	# State J-starving — a CORRALLED herd whose keeper could not pay this turn's feed. A penned herd
	# cannot graze, so an unfed one is SHRINKING every turn (docs/plan_corral_managed_population.md);
	# the marker flags it with a DANGER ring + a hand-drawn "!" badge. **The fed pen beside it must
	# stay clean** — that A/B is the whole point of the frame (a tint-only treatment passed the "it's
	# red-ish" eye test and failed this one: full-color emoji swallow a modulate).
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	_display_snapshot(_snapshot_pens())
	_map._fit_map_to_view()
	await _settle()
	await _save("map_herd_starving")

	# State J-sprites — the FAUNA SPRITE ROSTER: one herd per bundled-art species, each on its own
	# hex. What this frame is FOR is JUDGING art that exists, at true marker size and side by side —
	# a swapped, clipped or key-fringed sprite, and species that read as one another. It does NOT
	# prove coverage: `FAUNA_SPRITE_ROSTER` (see its doc comment) is hand-written on the CLIENT side,
	# so it can only show species the client already knows about. **The coverage claim belongs to
	# `cargo xtask fauna-icon-guard`**, which checks this side against the sim's `fauna_config.json`.
	_display_snapshot(_snapshot_fauna_sprites())
	_map._fit_map_to_view()
	await _settle()
	await _save("map_fauna_sprites")

	# State K — split-state guard: the selected band (selected_unit_id) stands on a DIFFERENT hex than
	# selected_tile, simulating a band that migrated off the clicked hex on turn-advance. The outline
	# stays on selected_tile; NO active-ring may draw on the band's actual hex (group_tile !=
	# selected_tile). Confirms the ring can never diverge from the outline into a split selection.
	_map.set_fow_enabled(false)
	_display_snapshot(_snapshot_stack(1))       # one band on (BAND_X, BAND_Y)
	_map.selected_unit_id = STACK_ENTITY_BASE       # that band
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(BAND_X - 3, BAND_Y - 2)   # a different, empty hex
	_map._fit_map_to_view()
	await _settle()
	await _save("map_ring_divergence")

	# State L — settlement-stage glyph tokens: four bands (three stages + one empty-stage fallback),
	# side by side with DIFFERENT factions, so the ⛺→🛖→🏘️ progression + distinct faction-colored
	# nameplate banners read at a glance (no selection chrome).
	_map.set_fow_enabled(false)
	_display_snapshot(_snapshot_stages_row())
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_stage_glyphs")

	# State "band names" (fixed-screen-size nameplates) — the high-zoom form of the nameplate. Three
	# separately-factioned bands carrying the pool's shortest and longest names side by side, plus a
	# four-band stack below whose `Thornhollow ×4` must read as ONE nameplate rather than a label with
	# a chip floating beside it. Ownership is the pill's BORDER: the plate stays dark so the name is
	# legible whatever the faction colour is.
	_map.set_fow_enabled(false)
	_display_snapshot(_snapshot_band_names())
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	_map._fit_map_to_view()
	await _settle()
	_assert_map("premise: the name-pill row really is above the pill gate (radius %.1f >= %.1f)"
			% [_map.last_hex_radius, MAP_VIEW.BAND_NAME_PILL_MIN_RADIUS],
		_map.last_hex_radius >= MAP_VIEW.BAND_NAME_PILL_MIN_RADIUS)
	await _save("map_band_names")
	_assert_map("every band in the row places a pill — none of them crowd each other at this zoom",
		_map.band_label_tiles().size() == NAME_PILL_COLS.size() + 1)

	# State "band name overlap" — THE CULL, and the priority inside it. Two adjacent bands both named
	# "Shepherd's Fold": the pills are wider than the hex spacing, so one of the two labels must go
	# entirely (no pill AND no fall back to the scaled bar — the tokens, not the nameplates, are what
	# says a band is there). The survivor is the SELECTED band, which is second in snapshot order, so
	# a renderer with no priority rule keeps the wrong one and fails here.
	_display_snapshot(_snapshot_band_names_crowded())
	_map.selected_unit_id = NAME_PILL_CULL_EAST_ENTITY
	_map.selected_tile = NAME_PILL_CULL_EAST_TILE
	_map._fit_map_to_view()
	await _settle()
	_assert_map("premise: the crowded frame is close enough that two long pills cannot both fit (radius %.1f, hexes %.0fpx apart)"
			% [_map.last_hex_radius, MAP_VIEW.SQRT3 * _map.last_hex_radius],
		_map.last_hex_radius >= MAP_VIEW.BAND_NAME_PILL_MIN_RADIUS)
	await _save("map_band_names_overlap")
	var culled_labels: Array = _map.band_label_tiles()
	_assert_map("three crowded bands, one label: every overlapping pill is dropped outright",
		culled_labels.size() == 1)
	_assert_map("…and the one kept is the SELECTED band's, not the first in snapshot order",
		culled_labels.has(NAME_PILL_CULL_EAST_TILE)
			and not culled_labels.has(NAME_PILL_CULL_WEST_TILE))
	_assert_map("…and the END-CAP band is culled too, so the cull measures the plate's caps and not just its body",
		not culled_labels.has(NAME_PILL_CULL_CAP_TILE))

	# map_band_names_gate — the pill at the smallest zoom it is ever drawn at (a grid fitting JUST
	# above BAND_NAME_PILL_MIN_RADIUS). Anything smaller takes the scaled faction bar instead.
	_display_snapshot(_snapshot_band_name_gate(NAME_PILL_GATE_ABOVE_GRID_W, NAME_PILL_GATE_ABOVE_GRID_H))
	_map.selected_unit_id = -1
	_map.selected_tile = Vector2i(-1, -1)
	_map._fit_map_to_view()
	await _settle()
	_assert_map("premise: the gate frame fits JUST above the pill gate (radius %.1f >= %.1f)"
			% [_map.last_hex_radius, MAP_VIEW.BAND_NAME_PILL_MIN_RADIUS],
		_map.last_hex_radius >= MAP_VIEW.BAND_NAME_PILL_MIN_RADIUS)
	await _save("map_band_names_gate")
	_assert_map("above the gate the band wears the NAME PILL",
		_map.band_label_tiles().size() == 1)

	# map_band_names_below_gate — the other side of the same gate, one notch out rather than far out.
	# **The bar's PRESENCE is what makes the pill's absence worth asserting**: the same token still
	# carries a faction-coloured nameplate here, so this frame distinguishes which FORM was chosen
	# rather than merely observing a zoom where nothing would have been visible.
	var below_gate_tile := Vector2i(NAME_PILL_GATE_BELOW_GRID_W / 2, NAME_PILL_GATE_BELOW_GRID_H / 2)
	_display_snapshot(_snapshot_band_name_gate(NAME_PILL_GATE_BELOW_GRID_W, NAME_PILL_GATE_BELOW_GRID_H))
	_map._fit_map_to_view()
	await _settle()
	_assert_map("premise: the below-gate frame fits JUST below the pill gate (radius %.1f < %.1f)"
			% [_map.last_hex_radius, MAP_VIEW.BAND_NAME_PILL_MIN_RADIUS],
		_map.last_hex_radius < MAP_VIEW.BAND_NAME_PILL_MIN_RADIUS)
	_assert_map("premise: …and still above the marker detail gate, so a nameplate IS drawn (%.1f >= %.1f)"
			% [_map.last_hex_radius, MAP_VIEW.ICON_MIN_DETAIL_RADIUS],
		_map.last_hex_radius >= MAP_VIEW.ICON_MIN_DETAIL_RADIUS)
	await _save("map_band_names_below_gate")
	var below_gate_frame: Image = await _capture()
	_assert_map("one notch below the gate no pill is placed",
		_map.band_label_tiles().is_empty())
	_assert_map("…because the SCALED FACTION BAR is what the nameplate is at that zoom",
		_frame_inks_red_below_hex(below_gate_frame, below_gate_tile, FACTION_BAR_INK_RED_MARGIN))

	# The two herds the Trade highlight below must NOT capture, one near the band and one far.
	_map.set_fow_enabled(false)
	_display_snapshot(_snapshot_two_herds())
	_map.selected_unit_id = -1
	_map._fit_map_to_view()
	var near_herd := Vector2i(BAND_X + HERD_NEAR_OFFSET, BAND_Y)
	var far_herd := Vector2i(BAND_X + HERD_FAR_OFFSET, BAND_Y)

	# State M4 — THE TRADE SHEET'S PASSIVE HIGHLIGHT: the hexes of the bands tied LIVE to the sender,
	# carried on the descriptor as an explicit set and ringed.
	var tied_tile := Vector2i(BAND_X + HERD_FAR_OFFSET, BAND_Y + 2)
	_map.set_targeting({
		"active": true, TargetingController.TARGETING_PASSIVE_KEY: true,
		"command": TargetingController.VERB_PICK_COMMAND_TRADE, "need": "tile",
		"origin_x": BAND_X, "origin_y": BAND_Y, "context_label": "Band 1",
		TargetingController.TARGETING_HIGHLIGHT_TILES_KEY: [tied_tile],
	})
	await _settle()
	await _save("map_trade_highlight")
	_assert_map("the Trade highlight captures a click on the tied band's hex",
		_map.targeting_click_captures(tied_tile.x, tied_tile.y))
	_assert_map("…and on no other hex, the herds included",
		not _map.targeting_click_captures(near_herd.x, near_herd.y)
			and not _map.targeting_click_captures(BAND_X, BAND_Y))
	_map.set_targeting({})

	# State M5 — EXPEDITION MARKER ART: a scouting and a trading party wear their bundled
	# `expeditions/` art centred in the dark disc and ring. The trading party is AWAITING, so its orders pulse draws over the art face.
	_display_snapshot(_snapshot_expedition_art())
	_map.selected_unit_id = -1
	_map._fit_map_to_view()
	await _settle()
	await _save("map_expedition_art")
	_assert_map("a stationed party resolves its OWN marker art, not the glyph and not the scout's",
		ExpeditionSprites.for_mission(HudExpeditionVocab.EXPEDITION_MISSION_STATION) != null
			and ExpeditionSprites.for_mission(HudExpeditionVocab.EXPEDITION_MISSION_STATION)
				!= ExpeditionSprites.for_mission(HudExpeditionVocab.EXPEDITION_MISSION_SCOUT))
	_assert_map("an envoy party resolves its OWN marker art, not the glyph and not the scout's",
		ExpeditionSprites.for_mission(HudExpeditionVocab.EXPEDITION_MISSION_ENVOY) != null
			and ExpeditionSprites.for_mission(HudExpeditionVocab.EXPEDITION_MISSION_ENVOY)
				!= ExpeditionSprites.for_mission(HudExpeditionVocab.EXPEDITION_MISSION_SCOUT))
	_assert_map("scout and trade parties resolve marker art",
		ExpeditionSprites.for_mission(HudExpeditionVocab.EXPEDITION_MISSION_SCOUT) != null
			and ExpeditionSprites.for_mission(HudExpeditionVocab.EXPEDITION_MISSION_TRADE) != null)

	# State N — selected TRAVELLING band destination (non-wrapping map): the band reports
	# `is_traveling` + a `travel_target` a few hexes away → a thin cyan line from its tile to the
	# destination hex + a target reticle on that hex. Only drawn because the band is selected.
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_display_snapshot(_snapshot_travel_band())
	_map.selected_unit_id = BAND_ENTITY
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(BAND_X, BAND_Y)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_travel_band")

	# State N2 — MIGRATION MODE (docs/plan_roaming_bands.md): a band with a hunt row that moves its camp
	# with a migratory herd wears a 👣 badge on its token, and the herd it follows wears a dashed ring and
	# keeps its migration arrow drawn although nothing is hovered or selected on it.
	_map.set_fow_enabled(false)
	_display_snapshot(_snapshot_follow())
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_follow_herd")
	_assert_map("a band with a followed hunt row wears the badge; a band without one does not",
		MapView.unit_follows_herd(_map.units[0]) and not MapView.unit_follows_herd(_map.units[1]))
	_assert_map("only the herd a player band follows is in the followed set",
		_map.followed_herd_ids().keys() == [FOLLOW_HERD_ID])
	_display_snapshot(_snapshot_follow(false))
	_assert_map("…and with the flag off no herd is followed and no badge is worn",
		_map.followed_herd_ids().is_empty() and not MapView.unit_follows_herd(_map.units[0]))

	# State N3 — HERD LORE (#799): the followed herd's next seasonal ground wears a hollow diamond and a
	# dotted tether back to the herd. A second frame has the herd unfollowed and unselected: the diamond
	# stays (the viewer knows the ground), the tether goes.
	_display_snapshot(_snapshot_follow(true, true))
	_map._fit_map_to_view()
	await _settle()
	await _save("map_herd_lore_ground")
	_display_snapshot(_snapshot_follow(false, true))
	_map._fit_map_to_view()
	await _settle()
	await _save("map_herd_lore_ground_unfollowed")
	# THE HOVER CARD NAMES THE HERD whose mark is on the hex, on ground never seen too, where a hex without
	# a mark has no card at all. Pointing at the mark draws the line as pointing at the herd does.
	var ground := Vector2i(BAND_X + FOLLOW_GROUND_DX, BAND_Y + FOLLOW_GROUND_DY)
	var fogged := _snapshot_follow(false, true)
	var sight := PackedFloat32Array()
	sight.resize(GRID_W * GRID_H)
	sight[BAND_Y * GRID_W + BAND_X] = 1.0
	fogged["overlays"]["channels"] = {"visibility": {"raw": sight, "normalized": sight, "label": "Visibility"}}
	_map.set_fow_enabled(true)
	_display_snapshot(fogged)
	_map._hovered_tile = ground
	_map.queue_redraw()
	await _settle()
	await _save("map_herd_lore_ground_hovered")
	var ground_card: Dictionary = _map.hover_info(ground)
	var ground_model: Dictionary = HexCardRows.build(ground_card, null)
	var ground_rows: Array = ground_model[HudHexCardVocab.MODEL_ROWS]
	_assert_map("map_herd_lore_ground_hovered: an unexplored hex under the mark says whose next ground it is",
		ground_model[HudHexCardVocab.MODEL_HEADER] == HudConst.TILE_SIGHT_UNEXPLORED and ground_rows.size() == 1
		and String(ground_rows[0][HudHexCardVocab.ROW_NAME]).contains("Mammoth")
		and ground_rows[0][HudHexCardVocab.ROW_SUB] == HudHexCardVocab.GROUND_SUB)
	_assert_map("...and nothing about the land itself", not ground_card.has("terrain_label")
		and not ground_card.has(HudHexCardVocab.INFO_WORK_ROWS))
	_assert_map("...and an unexplored hex with no mark still has no card", _map.hover_info(ground + Vector2i.RIGHT).is_empty())
	_display_snapshot(_snapshot_follow(false, false))
	await _settle()
	_assert_map("...and a mark that is no longer drawn leaves no row behind", _map._secondary_markers.herds_bound_for(ground).is_empty())
	_map._hovered_tile = Vector2i(-1, -1)

	# State O — WRAP-AWARE seam-crossing destination: a horizontally-wrapping map with the band near
	# the left edge and its target near the RIGHT edge. The short path crosses the seam, so the line
	# must head LEFT (toward the wrapped-nearest copy of the target), not shoot right across the map.
	_map.set_fow_enabled(false)
	_display_snapshot(_snapshot_travel_seam())
	_map.selected_unit_id = BAND_ENTITY
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(TRAVEL_SEAM_BAND_X, BAND_Y)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_travel_seam")

	# A PNG-LESS guard riding the same wrapping fixture — see `_assert_selection_outline_wraps`. It
	# repans the map, so it comes AFTER the frame it borrows the snapshot from; the next state's
	# `_fit_map_to_view` puts the camera back.
	await _assert_selection_outline_wraps()

	# State P — selected TRAVELLING expedition: a detached scout party in transit draws the same
	# destination reticle + line (the draw is unit-agnostic — band OR expedition).
	_map.set_fow_enabled(false)
	_display_snapshot(_snapshot_travel_expedition())
	_map.selected_unit_id = TRAVEL_EXPEDITION_ENTITY
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(5, 9)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_travel_expedition")

	# State Q — MULTI-BIOME terrain + edge-blend (Approach B: per-pixel biome-blend shader). Four vertical
	# bands of the four REAL base textures (the other 33 are noise placeholders): hot_desert_erg /
	# prairie_steppe / mixed_woodland / deep_ocean, left→right. desert+prairie are blend_class "flat"
	# (their seam should blend symmetrically); woodland is "rugged" and ocean is "water" (their seams stay
	# hard). Empty of units/herds/fog so terrain renders unobstructed. Rendered twice: blend OFF (per-hex
	# textures, the reference) then Approach B ON (the whole-map blend shader) — a pure use_edge_blending
	# toggle. The shader path bypasses the CPU cache, so no cache flag juggling is needed.
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.enable_terrain_textures(true)
	# Force the direct (non-cached) per-hex path for the blend-OFF reference frame (deterministic).
	_map._map_cache_enabled = false
	_display_snapshot(_snapshot_biomes())
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	_map._fit_map_to_view()
	# Blend OFF (reference): crisp textured hex silhouettes, one texture per hex, every seam hard.
	TerrainTextureManager.use_edge_blending = false
	_map.queue_redraw()
	await _settle()
	await _save("map_biome_hard")
	# Blend ON (Approach B): the shader blends the desert↔prairie (flat↔flat) seam symmetrically with
	# world-noise dither; woodland/ocean seams stay hard. Terrain must still align with the grid lines.
	TerrainTextureManager.use_edge_blending = true
	_map.queue_redraw()
	await _settle()
	await _save("map_biome_blend")
	# Coast close-up: crop the right-center region so BOTH the grass↔ocean bay coast (col 7↔8, upper)
	# and the woodland↔ocean coast (col 11↔12, lower) land in one frame — beach + foam should read.
	await _save_crop("map_biome_shore_seam", 0.44, 0.06, 0.99, 0.95)
	# Woodland-edge close-up: the forest block (cols 8–11, lower rows) borders prairie (grassy floor,
	# left) and ocean (top + right) — verifies the canopy overhang/thinning treeline (no razor cut) AND
	# the forest coast (beach/foam + canopy overhanging the water).
	await _save_crop("map_biome_woods_edge_seam", 0.30, 0.28, 0.86, 0.99)

	# State Q-far — the SAME four biome bands on a LARGE grid so _fit_map_to_view makes hexes tiny
	# (radius << EDGE_BLEND_MIN_RADIUS, so the flat↔flat blend LOD is OFF). Verifies the DECOUPLED canopy
	# LOD (canopy_min_radius): the woodland band must still read as a distinct darker-green forest mass —
	# clearly NOT the prairie grass to its left — with no shimmer/aliasing (mipmapped crown array).
	_display_snapshot(_snapshot_biomes_far())
	_map._fit_map_to_view()
	await _settle()
	await _save("map_biome_farzoom")

	# State R — pan/zoom SWIM regression (terrain_blend.gdshader must anchor map-space terms to the MAP,
	# not the screen). Locks onto ONE hex inside the woodland band and re-crops it after a pan-only and a
	# pan+zoom, recomputing that hex's screen center each frame. With the bug, the canopy/dither content
	# under the hex slides between frames; fixed, the fit vs pan crops are terrain-identical (same zoom)
	# and the panzoom crop shows the same hex's terrain scaled — proof the terrain tracks the grid.
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.enable_terrain_textures(true)
	TerrainTextureManager.use_edge_blending = true
	_map._map_cache_enabled = false  # shader path bypasses the cache anyway
	_display_snapshot(_snapshot_biomes())
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	# 1) Fitted: full frame + the target-hex crop (the baseline the pan/zoom crops must match).
	_map._fit_map_to_view()
	await _settle()
	await _save("map_swim_fit")
	var center_fit: Vector2 = _map._hex_center(SWIM_TARGET_COL, SWIM_TARGET_ROW, _map.last_hex_radius, _map.last_origin)
	await _save_crop_px("map_swim_hex_fit", center_fit, SWIM_CROP_RADII * _map.last_hex_radius)
	# 2) Pan only (same zoom): recompute the SAME hex's screen center (last_origin changed) → crop. This
	# MUST be terrain/canopy-identical to map_swim_hex_fit — the crispest swim detector.
	_map.pan_offset += Vector2(SWIM_PAN_COLS * _map.last_hex_radius, SWIM_PAN_ROWS * _map.last_hex_radius)
	_map.queue_redraw()
	await _settle()
	var center_pan: Vector2 = _map._hex_center(SWIM_TARGET_COL, SWIM_TARGET_ROW, _map.last_hex_radius, _map.last_origin)
	await _save_crop_px("map_swim_hex_pan", center_pan, SWIM_CROP_RADII * _map.last_hex_radius)
	# 3) Pan AND zoom: one zoom-in step on top of the pan (origin AND radius change) → recompute the same
	# hex's center → crop + full frame. Same hex → same terrain/canopy content, scaled by the zoom.
	_map.zoom_step(1)
	_map.queue_redraw()
	await _settle()
	await _save("map_swim_panzoom")
	var center_pz: Vector2 = _map._hex_center(SWIM_TARGET_COL, SWIM_TARGET_ROW, _map.last_hex_radius, _map.last_origin)
	await _save_crop_px("map_swim_hex_panzoom", center_pz, SWIM_CROP_RADII * _map.last_hex_radius)

	# State S — terrain-repetition repro (fix+terrain-repetition): a large alpine (id 26, detailed rugged
	# texture) field bordering a flat prairie band (id 11). With the continuous world-space base sampling
	# the per-hex identical-copy grid (diagonal seams) is gone — a texture spans several hexes. Fitted
	# frame + a zoomed-in crop of the alpine field to inspect the texture's own tiling period up close.
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.enable_terrain_textures(true)
	TerrainTextureManager.use_edge_blending = true
	_map._map_cache_enabled = false
	_display_snapshot(_snapshot_repetition())
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_repetition_after")
	await _save_crop("map_repetition_after_zoom", 0.42, 0.12, 0.98, 0.88)

	# State "swatch" — reusable single-biome AI-texture check (the biome under SWATCH_BIOME_ID, whatever
	# it's currently set to): a large field of that biome bordering a prairie (id 11) band, blend on.
	# Rendered at TWO zooms like
	# State Q: a normal-zoom frame (judge the biome's own tiling + the flat↔flat blend against prairie)
	# and a far-zoom frame on the large grid (judge whole-region cohesion / read as a distinct biome).
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.enable_terrain_textures(true)
	TerrainTextureManager.use_edge_blending = true
	_map._map_cache_enabled = false
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	_display_snapshot(_snapshot_swatch(GRID_W, GRID_H, SWATCH_PRAIRIE_COLS))
	_map._fit_map_to_view()
	await _settle()
	await _save("map_swatch")
	_display_snapshot(_snapshot_swatch(FAR_GRID_W, FAR_GRID_H, SWATCH_FAR_PRAIRIE_COLS))
	_map._fit_map_to_view()
	await _settle()
	await _save("map_swatch_farzoom")

	# State "cohesion" — the FIVE accepted AI biomes side by side (desert · scrub · prairie · woodland ·
	# tundra), blend on, to judge the SET as a cohesive whole: art-family consistency, per-biome
	# distinctiveness, and the flat↔flat blends at every adjacent seam. Rendered at two zooms like State Q.
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.enable_terrain_textures(true)
	TerrainTextureManager.use_edge_blending = true
	_map._map_cache_enabled = false
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	_display_snapshot(_snapshot_cohesion(COHESION_GRID_W, COHESION_GRID_H))
	_map._fit_map_to_view()
	await _settle()
	await _save("map_cohesion")
	_display_snapshot(_snapshot_cohesion(COHESION_FAR_GRID_W, COHESION_FAR_GRID_H))
	_map._fit_map_to_view()
	await _settle()
	await _save("map_cohesion_farzoom")

	# State "pasture" — THE GRAZE DISTRIBUTION (Grazing Phase 2a). The whole point of the phase is to
	# LOOK at where the pasture is before Phase 2b makes every herd's carrying capacity a function of
	# it. An earthlike-shaped map (ocean, an alluvial-plain interior — the tag solver's fallback, which
	# really does dominate — a prairie steppe, a desert, tundra, glacier and lava) painted by the
	# `pasture` overlay channel, so the three questions are answerable in one frame:
	#   * does prairie/steppe read as the RICHEST pasture?
	#   * is the alluvial plain visibly dominant?
	#   * are glacier / lava / water visibly distinct from merely-POOR ground?
	# It also carries a MIXED WOODLAND block, which a live earthlike map does NOT (the biome palette
	# thins forest out entirely — tracked separately): the forest-is-poor-pasture inversion, the whole
	# reason the two-stock split exists, is otherwise unobservable, so it is staged here deliberately.
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.enable_terrain_textures(false)   # overlay mode paints solid per-hex colors; textures would fight it
	_map._map_cache_enabled = false
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	await _set_canvas(PASTURE_WINDOW_SIZE)   # match the grid's aspect — see PASTURE_WINDOW_SIZE
	await _settle()
	_display_snapshot(_snapshot_pasture())
	# display_snapshot re-ingests the channels and clears the active overlay (the Inspector re-applies
	# the player's selection every snapshot), so the channel is selected AFTER the snapshot lands.
	_map.set_overlay_channel(PASTURE_OVERLAY_KEY)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_pasture")
	# The legend's numbers are the other half of the readout (min/avg/max + how much ground is dead).
	# It used to be PRINTED here, this harness having had no surface to draw it into — the minimap's
	# map view's key is that surface now, so the reading is a FRAME beside the map it explains. `ui_preview`'s
	# `pasture_legend` state moved here with it, and is better off: it had to transcribe
	# `_build_pasture_legend`'s output into a fixture and hope the two stayed in step.
	await _save_overlay_legend("map_pasture_legend")

	# State "pasture herd range" — the herd's grazing RANGE ring OVER the pasture overlay (Grazing Phase
	# 2b-iii). The same earthlike frame with a big-game herd parked mid-prairie (its range-1 disc of 7
	# tiles sits entirely on the rich prairie steppe) and SELECTED: the warm graze-amber ring must read
	# clearly over the straw/green pasture ramp — that ring-over-graze is the whole point (the player sees
	# the exact ground the sim derives the herd's carrying capacity from). A tile one hex EAST of the herd
	# — inside the graze disc, not the anchor — is also selected: the white selection outline must survive
	# on top of the graze rim that the overlay stamps on every tile of the disc (issue #405).
	_display_snapshot(_snapshot_pasture_herd())
	_map.set_overlay_channel(PASTURE_OVERLAY_KEY)
	_map.selected_herd_id = PASTURE_HERD_ID
	_map.selected_tile = Vector2i(PASTURE_HERD_COL + 1, PASTURE_HERD_ROW)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_pasture_herd_range")
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)

	# State "predator prey-sense ring" — a selected Grey Wolf Pack (Predators Phase 1a). A carnivore
	# doesn't graze, so `prey_sense_radius` (4) REPLACES the graze ring: the map must draw the wide
	# radius-4 predator-ORANGE ring (a 61-tile disk), NOT the small gold graze ring. A prey deer sits
	# nearby to prove the two herd kinds coexist (selecting IT would draw the gold graze ring — the
	# replacement is carnivore-only). Read against map_pasture_herd_range.png: bigger disk, orange not gold.
	# A tile two hexes east of the wolf — well inside the radius-4 disk, not the anchor — is selected: the
	# white selection outline must survive on top of the prey-sense rim stamped on every disk tile (#405).
	_display_snapshot(_snapshot_pasture_wolf())
	_map.set_overlay_channel(PASTURE_OVERLAY_KEY)
	_map.selected_herd_id = PASTURE_WOLF_ID
	_map.selected_tile = Vector2i(PASTURE_HERD_COL + 2, PASTURE_HERD_ROW)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_predator_prey_sense")
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)

	# State "pasture pen footprint" — the SAME frame, but the herd is CORRALLED with pen_radius 1 (Grazing
	# 2d-γ). A penned herd draws no roam-range ring; instead its fenced FOOTPRINT (the 7-tile hex disk of
	# radius 1 around the pen anchor) reads in the distinct enclosure-GREEN tint — deliberately NOT the gold
	# of the roam-range above, so a fenced footprint is unmistakably a different thing. Read it against
	# map_pasture_herd_range.png: same herd tile, green disc instead of gold. Same off-anchor tile inside
	# the footprint is selected: the white selection outline must survive on top of the enclosure rim the
	# footprint stamps on every tile of the disc (issue #405).
	_display_snapshot(_snapshot_pasture_pen())
	_map.set_overlay_channel(PASTURE_OVERLAY_KEY)
	_map.selected_herd_id = PASTURE_HERD_ID
	_map.selected_tile = Vector2i(PASTURE_HERD_COL + 1, PASTURE_HERD_ROW)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_pasture_pen_footprint")
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)

	# State "forage" — THE HUMAN-FOOD DISTRIBUTION, the twin of "pasture". Same earthlike shape, the
	# OTHER food web: it must look VISIBLY DIFFERENT from the pasture frame (that divergence is the whole
	# point of the two-table split). Read against map_pasture.png:
	#   * forest + river valleys read RICH here where prairie reads richest on pasture (the inversion);
	#   * the coastal shelf LIGHTS UP as a fishing ground where pasture paints it dead water;
	#   * only deep ocean / glacier / lava are barren, and a barren forage tile can still be good land.
	await _set_canvas(PASTURE_WINDOW_SIZE)   # same aspect as pasture — the two are meant to be compared
	await _settle()
	_display_snapshot(_snapshot_forage())
	_map.set_overlay_channel(FORAGE_OVERLAY_KEY)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_forage")
	await _save_overlay_legend("map_forage_legend")
	# The hatched swatch is opt-in PER ROW (`OverlayLegend.SWATCH_KIND_*`), and solid is the default
	# every row written before it existed still takes. Asked of a channel that predates it, on the run
	# where it is live, so a default that quietly stopped being solid could not pass unnoticed.
	_assert_map("a channel that predates the hatched swatch keeps flat colours on every row",
		_legend_rows_are_all_solid())

	# States "hunt_danger" / "threat" (Predators Phase 0) — the two derived-danger overlays, projected
	# client-side from herd positions. Three herds on the earthlike shape: a fierce MAMMOTH (attack ×
	# ferocity high, attack × aggression 0), an aggressive DIRE WOLF (both high), a HARMLESS deer (both
	# 0). On hunt_danger the mammoth + wolf hexes glow orange and the deer stays grid-colored; on threat
	# ONLY the wolf's hex glows red (the mammoth is deadly to hunt yet no threat — strength ≠ danger).
	# Both ride the generic lerp path + generic scalar legend, printed here since this harness has no HUD.
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.enable_terrain_textures(false)
	_map._map_cache_enabled = false
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	await _set_canvas(PASTURE_WINDOW_SIZE)
	await _settle()
	_display_snapshot(_snapshot_danger())
	_map.set_overlay_channel(HUNT_DANGER_OVERLAY_KEY)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_hunt_danger")
	print("map_preview: hunt_danger legend = ", _map._legend_for_current_view())
	# The threat channel — staged aggressive (a Phase-0 live map would omit it, which is correct).
	_map.set_overlay_channel(THREAT_OVERLAY_KEY)
	await _settle()
	await _save("map_threat")
	print("map_preview: threat legend = ", _map._legend_for_current_view())

	# States "temperature" (issue #614) — THE TEMPERATURE CHANNEL, and the lethal pass laid over it.
	# There was an overlay for elevation, moisture, culture, pasture, forage, tags, hunt danger, threat
	# and crisis, and none for the one field that decides whether a camp site is survivable.
	#
	# The treatment is deliberately TWO readings that do not compete: the FILL carries degrees on a
	# five-stop cold→warm ramp, and lethality is drawn separately — a hatch on every killing hex, a
	# heavy contour along every edge where killing ground meets living ground. A single gradient would
	# have made the player interpolate to find the deadly line, and they would have found it in the
	# wrong place.
	#
	# Nothing new is on the wire: the channel is synthesized from `MapView.tile_temperature`, which the
	# decoder already fills for every tile, and the model behind the hatch arrives in the snapshot's
	# overlays through the REAL `_ingest_overlay_channels` adoption.
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.enable_terrain_textures(false)
	_map._map_cache_enabled = false
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	await _set_canvas(PASTURE_WINDOW_SIZE)
	await _settle()

	# **THE CHANNEL IS OFFERED ONLY WHERE THERE ARE READINGS**, asked of the roster the choice actually
	# builds. The pasture snapshot carries no `temperature` on its tiles, so it is the honest negative
	# — and it is asked FIRST, because a positive alone would pass against a row that is simply always
	# present, which is the failure this predicate exists to prevent.
	_display_snapshot(_snapshot_pasture())
	_assert_map("a world with no tile temperatures does not offer the Temperature channel",
		not _roster_has_key(OverlayChannels.TEMPERATURE_KEY))
	_display_snapshot(_snapshot_temperature(PASTURE_GRID_W, PASTURE_GRID_H))
	_assert_map("a world that carries tile temperatures does offer it",
		_roster_has_key(OverlayChannels.TEMPERATURE_KEY))

	_map.set_overlay_channel(OverlayChannels.TEMPERATURE_KEY)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_temperature")
	await _save_overlay_legend("map_temperature_legend")

	# **THE MAP AND THE LEGEND PAINT THROUGH ONE RAMP** — the `_pasture_ramp_color` rule, which exists
	# because a legend swatch is a claim about the map. Asked by comparing the legend's own Coldest and
	# Warmest swatches against what `_tile_color` hands back for the fixture's coldest and warmest
	# tiles: a second ramp anywhere makes the two disagree, and re-deriving the colour here would only
	# have tested this harness's arithmetic.
	var temperature_extremes := _temperature_extreme_tiles(PASTURE_GRID_W, PASTURE_GRID_H)
	var ramp: Array = _map.current_overlay_legend().get("ramp", [])
	_assert_map("the key's first step is the colour the map paints the coldest hex",
		(ramp[0] as Color).is_equal_approx(
			_map._tile_color(temperature_extremes[0].x, temperature_extremes[0].y)))
	_assert_map("…and its last step is what the map paints the warmest hex",
		(ramp[ramp.size() - 1] as Color).is_equal_approx(
			_map._tile_color(temperature_extremes[1].x, temperature_extremes[1].y)))
	_assert_map("…and both ends state degrees, not a normalized fraction (%s, %s)"
			% [_map.current_overlay_legend()["lo"], _map.current_overlay_legend()["hi"]],
		_map.current_overlay_legend()["lo"] == TEMPERATURE_COLDEST_TEXT
			and _map.current_overlay_legend()["hi"] == TEMPERATURE_WARMEST_TEXT)
	_assert_temperature_legend_follows_model()

	# **THE LETHAL SWATCH LOOKS LIKE THE MARK IT NAMES.** It shipped as a solid crimson block while the
	# map drew that ground hatched, so the legend claimed a fill the map paints nowhere. A PNG can show
	# the swatch but cannot say the lines are struck from the map pass's OWN constants — a transcribed
	# copy renders identically today and drifts the first time either is retuned — so the parity is
	# asserted against `MapView`'s constants directly, exactly as the ramp rows are against `_tile_color`.
	var lethal_row := _legend_row("Deadly")
	_assert_map("the Deadly key asks for a HATCHED swatch, not a solid block",
		StringName(lethal_row.get("swatch_kind", OverlayLegend.SWATCH_KIND_SOLID))
			== OverlayLegend.SWATCH_KIND_HATCHED)
	_assert_map("…hatched in the very colour the map's own hatch pass draws with",
		(lethal_row.get("hatch_color", Color()) as Color).is_equal_approx(
			MAP_VIEW.TEMPERATURE_HATCH_COLOR))
	_assert_map("…at the very angle it draws it at",
		(lethal_row.get("hatch_direction", Vector2.ZERO) as Vector2).is_equal_approx(
			MAP_VIEW.TEMPERATURE_HATCH_DIRECTION))
	_assert_map("…boxed by the contour colour, so the swatch names BOTH marks the map makes",
		(lethal_row.get("edge_color", Color()) as Color).is_equal_approx(
			MAP_VIEW.TEMPERATURE_CONTOUR_COLOR))
	# The opt-in must not have leaked: every OTHER row here is still a flat colour.
	_assert_map("…and every other row on this legend keeps the default solid swatch",
		_legend_rows_are_all_solid("Deadly"))

	# map_temperature_pocket — the cold pocket close up, which is where the contour is legible as a
	# CLOSED boundary rather than a stripe: killing ground ringed by living ground, hatched inside.
	var temperature_pocket := _temperature_pocket_tile(PASTURE_GRID_W, PASTURE_GRID_H)
	var temperature_pocket_center: Vector2 = _map._hex_center(
		temperature_pocket.x, temperature_pocket.y, _map.last_hex_radius, _map.last_origin)
	await _save_crop_px("map_temperature_pocket", temperature_pocket_center,
		TEMPERATURE_PROBE_RADII * _map.last_hex_radius)
	var temperature_close_frame: Image = await _capture()
	_assert_map("close in, killing ground is HATCHED",
		_frame_paints_near_hex(temperature_close_frame, temperature_pocket,
			MAP_VIEW.TEMPERATURE_HATCH_COLOR))
	_assert_map("…and the survival line is drawn around it",
		_frame_paints_near_hex(temperature_close_frame, temperature_pocket,
			MAP_VIEW.TEMPERATURE_CONTOUR_COLOR))

	# map_temperature_farzoom — THE LOD HALF. At map scale the hatch stays, its width and spacing
	# scaled with the hex, beside the contour. A bigger grid rather than a zoom-out, because the fit IS
	# the minimum zoom.
	_display_snapshot(_snapshot_temperature(TEMPERATURE_FAR_GRID_W, TEMPERATURE_FAR_GRID_H))
	_map.set_overlay_channel(OverlayChannels.TEMPERATURE_KEY)
	_map._fit_map_to_view()
	await _settle()
	# The PREMISE, stated rather than assumed: a grid that stopped fitting below the gate would leave
	# the two claims below proving nothing at all (the `LOD_MIN_RADIUS` idiom this harness already uses).
	_assert_map("premise: the far-zoom grid really does fit below the hatch's detail gate (radius %.1f < %.1f)"
			% [_map.last_hex_radius, MAP_VIEW.TEMPERATURE_HATCH_MIN_RADIUS],
		_map.last_hex_radius < MAP_VIEW.TEMPERATURE_HATCH_MIN_RADIUS)
	await _save("map_temperature_farzoom")
	var temperature_far_pocket := _temperature_pocket_tile(
		TEMPERATURE_FAR_GRID_W, TEMPERATURE_FAR_GRID_H)
	var temperature_far_frame: Image = await _capture()
	_assert_map("far out, deadly ground keeps its hatch",
		_frame_paints_near_hex(temperature_far_frame, temperature_far_pocket,
			MAP_VIEW.TEMPERATURE_HATCH_COLOR))
	_assert_map("…beside the contour",
		_frame_paints_near_hex(temperature_far_frame, temperature_far_pocket,
			MAP_VIEW.TEMPERATURE_CONTOUR_COLOR))
	_map.set_overlay_channel("")   # back to plain terrain for the states after this one

	# States "map_sacred_ground" (issue #703) -- THE SACRED SITE CHANNEL. Client-derived from the per-tile
	# `belief_weight` the sim publishes (0 below its adoption line): a tile at 0 is the neutral grid fill, a
	# tile above it a violet wash that strengthens with the weight. Offered only where some tile carries one,
	# asked FIRST on a snapshot with none so a row that is simply always present cannot pass.
	_display_snapshot(_snapshot_temperature(PASTURE_GRID_W, PASTURE_GRID_H))
	_assert_map("a world with no sacred site does not offer the Sacred site channel",
		not _roster_has_key(OverlayChannels.SACRED_GROUND_KEY))
	_display_snapshot(_snapshot_sacred_ground(PASTURE_GRID_W, PASTURE_GRID_H))
	_assert_map("a world that carries sacred site does offer it",
		_roster_has_key(OverlayChannels.SACRED_GROUND_KEY))
	_map.set_overlay_channel(OverlayChannels.SACRED_GROUND_KEY)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_sacred_ground")
	await _save_overlay_legend("map_sacred_ground_legend")
	_assert_map("a tile with no sacred site paints the neutral grid fill",
		_map._tile_color(0, 0).is_equal_approx(MAP_VIEW.GRID_COLOR))
	var faint_tile: Color = _map._tile_color(SACRED_FAINT_TILE.x, SACRED_FAINT_TILE.y)
	var strong_tile: Color = _map._tile_color(SACRED_STRONG_TILE.x, SACRED_STRONG_TILE.y)
	_assert_map("sacred site is tinted, and a stronger weight is a stronger violet",
		not faint_tile.is_equal_approx(MAP_VIEW.GRID_COLOR)
			and absf(strong_tile.r - HudStyle.BELIEF.r) + absf(strong_tile.g - HudStyle.BELIEF.g) + absf(strong_tile.b - HudStyle.BELIEF.b) < absf(faint_tile.r - HudStyle.BELIEF.r) + absf(faint_tile.g - HudStyle.BELIEF.g) + absf(faint_tile.b - HudStyle.BELIEF.b))
	_map.set_overlay_channel("")

	# States "band lethal mark" (issue #614) — the ⚠ a band wears while it STANDS on killing ground.
	# Two bands on the temperature field, one in the cold pocket and one on the temperate middle, so
	# the mark's presence and its absence are in the SAME frame: a renderer that drew it for every
	# band would satisfy any single-band assertion.
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.enable_terrain_textures(false)
	_map._map_cache_enabled = false
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	await _set_canvas(DEFAULT_CANVAS_SIZE)
	await _settle()
	_display_snapshot(_snapshot_band_lethal(GRID_W, GRID_H))
	_map._fit_map_to_view()
	await _settle()
	_assert_map("premise: the close frame really is above the marker detail gate (radius %.1f >= %.1f)"
			% [_map.last_hex_radius, MAP_VIEW.BAND_LETHAL_MARK_MIN_RADIUS],
		_map.last_hex_radius >= MAP_VIEW.BAND_LETHAL_MARK_MIN_RADIUS)
	await _save("map_band_lethal_mark")
	var mark_close_frame: Image = await _capture()
	_assert_map("a band on killing ground wears the ⚠ on its own token",
		_frame_marks_warning_near_hex(mark_close_frame,
			_temperature_pocket_tile(GRID_W, GRID_H), MARK_PROBE_RADII))
	_assert_map("…and the band on survivable ground does NOT",
		not _frame_marks_warning_near_hex(mark_close_frame,
			_safe_mark_tile(GRID_W, GRID_H), MARK_PROBE_RADII))

	# map_band_lethal_mark_gate — **THE SMALLEST SIZE THE MARK IS EVER DRAWN AT.** A grid fitting just
	# ABOVE `ICON_MIN_DETAIL_RADIUS`, so this is the mark at its worst legible case: anything smaller is
	# gated off entirely. Sized by rendering it — the first cut pinned a 9 px floor that vanished into
	# the terrain here, which would have made the gate the only thing keeping an unreadable glyph off
	# the map rather than a deliberate LOD decision.
	_display_snapshot(_snapshot_band_lethal(MARK_GATE_ABOVE_GRID_W, MARK_GATE_ABOVE_GRID_H))
	_map._fit_map_to_view()
	await _settle()
	_assert_map("premise: the gate frame fits JUST above the detail gate (radius %.1f >= %.1f)"
			% [_map.last_hex_radius, MAP_VIEW.BAND_LETHAL_MARK_MIN_RADIUS],
		_map.last_hex_radius >= MAP_VIEW.BAND_LETHAL_MARK_MIN_RADIUS)
	await _save("map_band_lethal_mark_gate")
	var mark_gate_frame: Image = await _capture()
	_assert_map("the mark is still legible at the smallest zoom it is drawn at",
		_frame_marks_warning_near_hex(mark_gate_frame,
			_temperature_pocket_tile(MARK_GATE_ABOVE_GRID_W, MARK_GATE_ABOVE_GRID_H),
			MARK_PROBE_RADII))

	# map_band_lethal_mark_farzoom — the LOD half, one notch BELOW the gate rather than far past it.
	# **An absence is only worth asserting where a presence would have shown**: at a genuinely distant
	# zoom the glyph is invisible whether or not it is drawn, and this assertion passed with the gate
	# deleted until the grid moved up to here.
	_display_snapshot(_snapshot_band_lethal(MARK_GATE_BELOW_GRID_W, MARK_GATE_BELOW_GRID_H))
	_map._fit_map_to_view()
	await _settle()
	_assert_map("premise: the far frame fits JUST below that gate (radius %.1f < %.1f)"
			% [_map.last_hex_radius, MAP_VIEW.BAND_LETHAL_MARK_MIN_RADIUS],
		_map.last_hex_radius < MAP_VIEW.BAND_LETHAL_MARK_MIN_RADIUS)
	await _save("map_band_lethal_mark_farzoom")
	var mark_far_frame: Image = await _capture()
	_assert_map("one notch further out the mark is gone, with the banner and the count pill",
		not _frame_marks_warning_near_hex(mark_far_frame,
			_temperature_pocket_tile(MARK_GATE_BELOW_GRID_W, MARK_GATE_BELOW_GRID_H),
			MARK_PROBE_RADII))


	# State "rivers" — Minor/Major rivers on hex EDGES (terrain_blend.gdshader's river pass, fed by the
	# per-tile 12-bit river_edges mask) plus a NavigableRiver hex chain (terrain 37) that turns corners,
	# is fed by the Major edge river, and drains to the sea through a delta lobe — with a real InlandSea
	# LAKE in the same frame as the control.
	# Read: the edge water must hug the hex EDGE (never the center) and visibly MEANDER (no honeycomb);
	# corner joins rounded with no gap/kink; the two half-bands meet symmetrically across an edge (no seam
	# down the middle); Minor visibly thinner than Major. And the NAVIGABLE hexes must read as a wide water
	# CHANNEL running through a silty BANK — never a hex-shaped puddle: no beach, no foam anywhere on them,
	# the channel CONTINUOUS across adjacent navigable hexes (no seam/pinch/gap at their shared edge), the
	# Major edge river visibly flowing INTO the trunk, and the trunk reaching the sea. The lake, which still
	# gets its beach + foam, must be obviously a different kind of thing.
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.enable_terrain_textures(true)
	TerrainTextureManager.use_edge_blending = true
	_map._map_cache_enabled = false
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	_display_snapshot(_snapshot_rivers(GRID_W, GRID_H))
	_map._fit_map_to_view()
	await _settle()  # last_hex_radius is only refreshed on draw — settle before panning by it
	# Pan up so the trunk + the lake (lower rows, clipped by the cover-fit on a wide window) are in frame.
	_map.pan_offset += Vector2(0.0, RIVER_PAN_ROWS * _map.last_hex_radius)
	await _settle()
	await _save("map_rivers")
	# Seam + corner close-up: the mid-chain region, where the staircase steps (corner turns) and the
	# Minor→Major transition both land — the frame to judge joins and the cross-edge seam on.
	await _save_crop_rect("map_rivers_seam", RIVER_SEAM_CROP)
	# The navigable trunk close-up: the edge-river → trunk join, the corner turns, and the hex-to-hex
	# CONTINUITY of the channel. This is the frame the "a channel through a bank, not a puddle" and "no seam
	# between adjacent navigable hexes" claims are judged on.
	await _save_crop_rect("map_rivers_navigable", RIVER_NAV_CROP)
	# The MOUTH: the channel must reach the sea and the delta lobe — no dead-end, and crucially NO surf line
	# drawn ACROSS the mouth (a river meeting the sea is not a coast; the shore pass skips navigable edges).
	await _save_crop_rect("map_rivers_mouth", RIVER_MOUTH_CROP)
	# The HAND-OVER, zoomed: the trunk HEAD is the hex where the edge rivers hand over. It flanks THREE
	# river edges (two Major + the Minor tributary) — the shape that used to fill the hex with water — and
	# is fed by TWO inflow spurs on different corners. It must read as a channel with two tributaries
	# entering at VERTICES, each at its own class width, merging with no notch. Zoom in and re-center on the
	# head (State R's hex-anchored crop), because a fitted hex is far too few pixels to judge that on.
	var nav_start: int = GRID_W - RIVER_OCEAN_COLS - RIVER_NAV_HEXES
	var head := Vector2i(nav_start - 1, _river_bank_row(nav_start - 1, GRID_W, GRID_H, nav_start))
	for _i in range(RIVER_JOIN_ZOOM_STEPS):
		_map.zoom_step(1)
	await _settle()
	# Re-center: the zoom is about the viewport center, so the head drifts off-frame without this. Recompute
	# its screen center AFTER the pan settles — MapView clamps pan_offset, so the request is not the result.
	_map.pan_offset += get_viewport().get_visible_rect().size * 0.5 \
		- _map._hex_center(head.x, head.y, _map.last_hex_radius, _map.last_origin)
	_map.queue_redraw()
	await _settle()
	var head_center: Vector2 = _map._hex_center(head.x, head.y, _map.last_hex_radius, _map.last_origin)
	await _save_crop_px("map_rivers_join", head_center, RIVER_JOIN_CROP_RADII * _map.last_hex_radius)
	# The MINOR-ONLY head, same zoom: the trunk there is fed by ONE Minor tributary, so the HEAD TAPER must
	# start its arm at the Minor's hairline half-width at the hex centre and swell it to the full channel
	# width by the time it reaches the shared edge with the trunk — where the next (mid-chain, constant
	# full-width) navigable hex takes over. Read for: a visible SWELL across the head hex, no jump-cut at
	# the centre, and above all NO step or notch at that downstream edge. (The Major+Minor head above is the
	# other half of the test: it must start at the MAJOR — the widest inflow — width.)
	if _river_branch_head.x >= 0:
		_map.pan_offset += get_viewport().get_visible_rect().size * 0.5 \
			- _map._hex_center(_river_branch_head.x, _river_branch_head.y, _map.last_hex_radius, _map.last_origin)
		_map.queue_redraw()
		await _settle()
		var branch_center: Vector2 = _map._hex_center(
			_river_branch_head.x, _river_branch_head.y, _map.last_hex_radius, _map.last_origin)
		await _save_crop_px("map_rivers_head_minor", branch_center, RIVER_JOIN_CROP_RADII * _map.last_hex_radius)
	else:
		push_warning("map_preview: no Minor-only navigable head placed — head-taper frame skipped")
	# The MID-CHAIN JUNCTION, same zoom: a Minor tributary hands over at a vertex of a hex in the MIDDLE of
	# the trunk (upstream AND downstream channel exits). Since the drainage network, river_inflow means "a
	# tributary hands over here", not "this is a chain head" — so the shader gates the head taper on the
	# channel-EXIT COUNT instead. Read for: the trunk holding CONSTANT full width straight through the
	# junction (any pinch-and-swell at the hex centre is the HOURGLASS this gate exists to prevent), and the
	# Minor spur still reaching its vertex to meet the tributary — no gap, no dead-end.
	if _river_midchain_junction.x >= 0:
		_map.pan_offset += get_viewport().get_visible_rect().size * 0.5 \
			- _map._hex_center(_river_midchain_junction.x, _river_midchain_junction.y,
				_map.last_hex_radius, _map.last_origin)
		_map.queue_redraw()
		await _settle()
		var mid_center: Vector2 = _map._hex_center(
			_river_midchain_junction.x, _river_midchain_junction.y, _map.last_hex_radius, _map.last_origin)
		await _save_crop_px("map_rivers_midchain", mid_center, RIVER_JOIN_CROP_RADII * _map.last_hex_radius)
	else:
		push_warning("map_preview: no mid-chain tributary junction placed — hourglass frame skipped")
	# The NOTCH case, same zoom: a chain HEAD whose tributary hands over at its BOTTOM vertex (corner 1) and
	# whose single channel exit is the ADJACENT SW side (dir 2) — both flanking the same corner. The old
	# centre-hub routing drew inflow_corner → centre → exit_mid, which doubled back into a visible NOTCH /
	# inverted-V at the corner (the tributary looked like it hooked into the wrong corner). Read for: the
	# tributary flowing SMOOTHLY from its edge ribbon into the channel and straight out the SW exit, with NO
	# notch/V at the bottom, and the slim bank following the new flow line.
	_display_snapshot(_snapshot_rivers_notch(GRID_W, GRID_H))
	_map._fit_map_to_view()
	# Zoom in so the head hex fills the crop — the notch is a small feature at the corner and reads clearly
	# only with plenty of pixels on the channel.
	_map._apply_zoom(NOTCH_ZOOM_IN, get_viewport().get_visible_rect().size * 0.5)
	await _settle()
	if _river_notch_head.x >= 0:
		_map.pan_offset += get_viewport().get_visible_rect().size * 0.5 \
			- _map._hex_center(_river_notch_head.x, _river_notch_head.y, _map.last_hex_radius, _map.last_origin)
		_map.queue_redraw()
		await _settle()
		var notch_center: Vector2 = _map._hex_center(
			_river_notch_head.x, _river_notch_head.y, _map.last_hex_radius, _map.last_origin)
		await _save_crop_px("map_rivers_notch", notch_center, RIVER_JOIN_CROP_RADII * _map.last_hex_radius)
	else:
		push_warning("map_preview: no notch head placed — notch frame skipped")
	# The ALONGSIDE-LAKE case (@21,61), same zoom: a one-hex inland_sea ringed by navigable hexes whose
	# river_channel exits all point along their own chain / out to the eastern sea — NONE into the lake. The
	# old shore pass dropped the coast on ANY navigable↔water adjacency, so it ate the lake's beach/foam ring
	# on those three edges (a hard seam now that the bank renders the valley terrain). The mouth test must now
	# draw the lake its FULL ring INCLUDING the navigable-adjacent edges. Read for: an unbroken beach/foam ring
	# around the whole lake, and the navigable valley getting a normal coast against it.
	_display_snapshot(_snapshot_rivers_lake_alongside(GRID_W, GRID_H))
	_map._fit_map_to_view()
	_map._apply_zoom(NOTCH_ZOOM_IN, get_viewport().get_visible_rect().size * 0.5)
	await _settle()
	if _river_lake_hex.x >= 0:
		_map.pan_offset += get_viewport().get_visible_rect().size * 0.5 \
			- _map._hex_center(_river_lake_hex.x, _river_lake_hex.y, _map.last_hex_radius, _map.last_origin)
		_map.queue_redraw()
		await _settle()
		var lake_center: Vector2 = _map._hex_center(
			_river_lake_hex.x, _river_lake_hex.y, _map.last_hex_radius, _map.last_origin)
		await _save_crop_px("map_rivers_lake_alongside", lake_center, RIVER_JOIN_CROP_RADII * _map.last_hex_radius)
	else:
		push_warning("map_preview: no alongside lake placed — lake frame skipped")
	# Far-zoom LOD: the same field on a large grid so hexes go tiny (radius ≪ EDGE_BLEND_MIN_RADIUS, so
	# the flat↔flat blend is off). The DECOUPLED river LOD (river_min_radius) must keep the river drawn,
	# smooth (mipmapped river array) and not shimmering.
	_display_snapshot(_snapshot_rivers(FAR_GRID_W, FAR_GRID_H))
	_map._fit_map_to_view()
	await _settle()
	await _save("map_rivers_farzoom")

	# State "rivers web" — the REGRESSION GUARD. A solid clump of adjacent navigable hexes with the channel
	# winding through it as ONE snake. Read: exactly one channel, winding; NO cross-links between the
	# snake's neighbouring runs, and above all NO triangular holes. Every navigable hex here is a legitimate
	# chain hex, so nothing is orphaned — the only difference between right and wrong is whether the
	# renderer takes the sim's river_channel or guesses from the terrain. If it ever guesses again, this
	# frame turns into a mesh.
	_display_snapshot(_snapshot_rivers_web(GRID_W, GRID_H))
	_map._fit_map_to_view()
	await _settle()
	_map.pan_offset += Vector2(0.0, RIVER_PAN_ROWS * _map.last_hex_radius)
	await _settle()
	await _save_crop_rect("map_rivers_web", RIVER_WEB_CROP)

	# === THE ANNOTATION STATES ===================================================================
	# Crisis annotations / terrain highlight / routes — the three overlays that had no fixture at all,
	# so no refactor of them could be pixel-checked. They run LAST and each CLEARS its own state
	# afterwards, so a leak here can only ever show up in the annotation frames themselves.
	# They restore the default canvas (the river states above left the pasture aspect pinned) because
	# their fixtures are authored against the GRID_W×GRID_H grid the earlier states use.
	# **They prove UNCHANGED, not CORRECT.**
	#
	# There was a FOURTH, `map_trade_overlay`, and it went with the trade-link substrate itself: the
	# sim publishes no link network, so the overlay it drove drew the empty set on every frame
	# (`docs/plan_contact_and_logistics.md`). Issue #232's route-network overlay is what earns a
	# frame back here.
	await _set_canvas(DEFAULT_CANVAS_SIZE)
	await _settle()

	# State "crisis annotations" — the Crisis overlay's map annotations, which draw ONLY while the
	# `crisis` channel is the active one. All four shapes the draw can produce in one frame: a
	# multi-hop path from the PackedInt32Array form (critical), a multi-hop path from the
	# Array-of-[col,row] form (warn), a single-tile marker (safe — halo disc + core disc instead of a
	# polyline), and a single-tile marker with an unknown severity (the CRISIS_COLOR fallback) and no
	# label. The channel is selected AFTER the snapshot: display_snapshot clears the active overlay.
	_map.set_fow_enabled(false)
	_map.enable_terrain_textures(false)
	_map._map_cache_enabled = false
	_display_snapshot(_snapshot_crisis_annotations())
	_map.set_overlay_channel(CRISIS_CHANNEL_KEY)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_crisis_annotations")
	_map.set_overlay_channel("")   # back to plain terrain for the states after this one

	# State "terrain highlight" — the Terrain tab's "highlight every tile of this type" tool, run on
	# the four-band biome map. The MATCHED band (prairie) wears the magenta fill + outline while the
	# three UNMATCHED bands render untouched, so both paths of the per-tile test are in one frame.
	# The highlight ignores Fog of War by design (it doubles as a worldgen debugging tool).
	_map.set_fow_enabled(false)
	_map.enable_terrain_textures(false)
	_map._map_cache_enabled = false
	_display_snapshot(_snapshot_biomes())
	_map.set_terrain_highlight(TERRAIN_HIGHLIGHT_TARGET_ID)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_terrain_highlight")
	_map.set_terrain_highlight(TERRAIN_HIGHLIGHT_OFF)

	# State "routes" — order paths, drawn as per-faction polylines from the snapshot's `orders`. Three
	# multi-hop routes that turn (a straight two-point line would never exercise the segment loop),
	# colored through `MapView.faction_color`'s ID form, its legacy NAME form, and an unknown faction
	# (the amber default) — plus a one-waypoint order the draw must bail on.
	_map.set_fow_enabled(false)
	_map.enable_terrain_textures(false)
	_map._map_cache_enabled = false
	_display_snapshot(_snapshot_routes())
	_map.selected_unit_id = -1
	_map._fit_map_to_view()
	await _settle()
	await _save("map_routes")

	# State "road network" — THE ROADS IN THE GROUND (arc #532), which is a different thing from the
	# order paths one state up and is drawn by a different pass. Five CONTIGUOUS runs laid parallel: one
	# at each of the four rungs, faintest at the top and strongest at the bottom, and a fifth in
	# SHORTFALL reading in the danger ink whatever rung it stands on. A sixth is a LONE tile and must
	# DRAW — a road forms tile by tile, so the first tile of every road in the game is exactly that, and
	# under the connection-mask model it is the distinct "centre disc, no arms" case. Fog OFF, so the
	# tile's visibility gate is not what is under test here.
	#
	# ⛔ **TEXTURES AND EDGE BLENDING MUST BE ON FOR THIS STATE, AND THE FRAME IS WORTHLESS WITHOUT
	# THEM.** Roads are painted by `terrain_blend.gdshader`'s road pass, and `TerrainRenderer.shader_
	# active()` requires terrain textures AND `use_edge_blending`. This state used to INHERIT
	# `enable_terrain_textures(false)` from the order-path state above it, which was harmless while the
	# roads were an annotation drawn over any renderer — it would now render a map with no roads on it
	# at all, exit 0, and assert nothing. Do not let the inherit come back.
	_map.enable_terrain_textures(true)
	TerrainTextureManager.use_edge_blending = true
	_display_snapshot(_snapshot_road_network())
	_map.selected_unit_id = -1
	_map._fit_map_to_view()
	await _settle()
	await _save("map_road_network")

	# State "herd corridor trail" (issue #215) — a migrating herd's corridor worn into the ground as
	# ordinary road rows, trail-rung at the north end down to a one-pass path under the herd. Read for:
	# the corridor reading as ONE worn line with no amber polyline over it, and what the low-wear tiles
	# at the south end look like against the idle path/trail art.
	_display_snapshot(_snapshot_herd_corridor_trail())
	_map.selected_unit_id = -1
	_map._fit_map_to_view()
	await _settle()
	await _save("map_herd_corridor_trail")

	# …and the PNG-less half: a herd draws NO path of its own, however many snapshots it has walked.
	await _assert_herd_draws_no_trail()

	# State "max zoom" — the ZOOM CAP raised from 4× to 7× in issue #375. Every other state renders at
	# the cover fit (MIN_ZOOM_FACTOR), so nothing here had ever judged the OTHER end of the rail, and
	# the cap is only defensible if terrain, text and markers all still read at it. This state sits at
	# exactly MAX_ZOOM_FACTOR with all three in one frame: textured terrain with edge blending on, the
	# worked band's per-source yield labels, and BOTH marker families (the primary band token + its
	# nameplate, the secondary herd glyph). It then pans the band hex to the centre — at the cap the
	# viewport holds only a handful of hexes, so an unpanned frame is an arbitrary corner of the map
	# with none of the subject in it.
	#
	# It renders on MAX_ZOOM_GRID (the game's smallest offered map) rather than this harness's 16×12
	# grid, and that choice is the whole point of the frame — see the const for why the SMALLEST map is
	# the worst case. In short: `zoom_factor` is a multiple of the COVER FIT, so what 7× means in pixels
	# is decided by the grid, and on 16×12 a single hex comes out wider than the viewport (every label
	# and marker off-frame, nothing judged).
	#
	# Read for: terrain textures coherent rather than a magnified blur or a per-hex tiling grid, the
	# yield pills / nameplate at a sane size AGAINST THE HEXES (they scale with the marker, so the
	# failure mode is a label that swells into the neighbouring hex), and no clipped/missing layer.
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.enable_terrain_textures(true)
	TerrainTextureManager.use_edge_blending = true
	_map._map_cache_enabled = false
	_display_snapshot(_snapshot_work_on_grid(MAX_ZOOM_GRID_W, MAX_ZOOM_GRID_H))
	_map.selected_unit_id = BAND_ENTITY
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	_map._fit_map_to_view()
	await _settle()
	_map.set_zoom_factor(MAP_VIEW.MAX_ZOOM_FACTOR)
	await _settle()
	# Recompute the band's screen centre AFTER the zoom settles — MapView clamps pan_offset, so the
	# request is not the result (the map_rivers_notch idiom).
	var max_zoom_band := _work_grid_center(MAX_ZOOM_GRID_W, MAX_ZOOM_GRID_H)
	_map.pan_offset += get_viewport().get_visible_rect().size * 0.5 \
		- _map._hex_center(max_zoom_band.x, max_zoom_band.y, _map.last_hex_radius, _map.last_origin)
	_map.queue_redraw()
	await _settle()
	var max_zoom_radius: float = _map.base_hex_radius * MAP_VIEW.MAX_ZOOM_FACTOR
	if absf(_map.last_hex_radius - max_zoom_radius) > MAX_ZOOM_RADIUS_EPSILON:
		push_warning("map_preview: max-zoom radius %.2f != base %.2f × MAX_ZOOM_FACTOR %.1f (= %.2f) — this state no longer sits at the zoom cap and stops guarding it" % [_map.last_hex_radius, _map.base_hex_radius, MAP_VIEW.MAX_ZOOM_FACTOR, max_zoom_radius])
	await _save("map_max_zoom")

	_assert_zoom_ladder()
	_assert_swipe()

	await _overlay_choice_state()
	await _ready_for_improvement_state()
	await _production_marks_states()
	await _worked_working_states()
	await _work_overlay_states()
	await _faction_palette_state()
	await _exchange_network_states()
	# APPENDED, so no earlier frame moves.
	await _band_ancestors_states()
	await _remembered_band_states()
	await _station_badge_states()
	await _remembered_band_name_states()
	await _unit_symbol_states()
	await _map_view_states()

	_finish()

## **STATE "faction palette" — EVERY PEOPLE IN ONE FRAME.** The New Game screen offers up to 6
## rivals on a Standard map and 17 on a Huge one, and the colours past the seeded three are generated
## rather than listed (`MapView.faction_color`). A dozen name pills side by side is the only way to
## judge the thing that matters about them: not that the values differ, but that a player can TELL
## them apart. Ownership is carried by the pill's border, so the pills are what this frame is of.
func _faction_palette_state() -> void:
	_map.set_fow_enabled(false)
	_map.enable_terrain_textures(false)
	_map._map_cache_enabled = false
	_display_snapshot(_snapshot_faction_palette())
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	_map._fit_map_to_view()
	await _settle()
	_assert_map("premise: the palette row is above the pill gate (radius %.1f >= %.1f)"
			% [_map.last_hex_radius, MAP_VIEW.BAND_NAME_PILL_MIN_RADIUS],
		_map.last_hex_radius >= MAP_VIEW.BAND_NAME_PILL_MIN_RADIUS)
	_assert_map("every people in the palette frame places a pill — none of them crowd each other",
		_map.band_label_tiles().size() == PALETTE_FACTION_COUNT)
	await _save("map_faction_palette")
	_assert_seeded_faction_colors_are_unchanged()
	_assert_generated_faction_colors_are_distinct()


## **IDS 0, 1 AND 2 ARE FROZEN.** Every game in progress and every committed preview frame is drawn
## in them, so the generated run must start AFTER them and never redefine one.
func _assert_seeded_faction_colors_are_unchanged() -> void:
	var seeded := [
		Color(0.55, 0.85, 1.0, 1.0),
		Color(0.95, 0.62, 0.2, 1.0),
		Color(0.4, 0.9, 0.55, 1.0),
	]
	for index in seeded.size():
		_assert_map("faction %d keeps its own colour (%s)" % [index, str(seeded[index])],
			MAP_VIEW.faction_color(index, MAP_VIEW.BAND_FACTION_FALLBACK_COLOR) == seeded[index])
	# …a numeric string resolves to the same id's colour…
	_assert_map("the numeric string \"1\" resolves to faction 1's colour",
		MAP_VIEW.faction_color("1", MAP_VIEW.BAND_FACTION_FALLBACK_COLOR) == seeded[1])
	# …and a NAME is not an id: the retired name→id table is gone, so a former seeded name is the
	# caller's fallback rather than a people's colour.
	_assert_map("a faction NAME is not an id — \"Obsidian\" answers the fallback",
		MAP_VIEW.faction_color("Obsidian", MAP_VIEW.BAND_FACTION_FALLBACK_COLOR)
			== MAP_VIEW.BAND_FACTION_FALLBACK_COLOR)
	# A people that is not there is still the caller's fallback — the one thing that must NOT be a
	# generated colour.
	_assert_map("an absent faction is still the caller's fallback",
		MAP_VIEW.faction_color("", MAP_VIEW.BAND_FACTION_FALLBACK_COLOR)
			== MAP_VIEW.BAND_FACTION_FALLBACK_COLOR)


## **NO PEOPLE THE SLIDER CAN OFFER SHARES A COLOUR, and the neighbours are far apart.** The whole
## roster is walked, not the dozen the frame shows: the ceiling is 17 rivals on a Huge map, and the
## failure this replaced was every people past the third rendering in ONE fallback tint.
func _assert_generated_faction_colors_are_distinct() -> void:
	var seen: Array[Color] = []
	for index in PALETTE_MAX_FACTION_ID + 1:
		var color: Color = MAP_VIEW.faction_color(index, MAP_VIEW.BAND_FACTION_FALLBACK_COLOR)
		if color == MAP_VIEW.BAND_FACTION_FALLBACK_COLOR:
			_assert_map("faction %d has a colour of its own, not the unknown-faction tint" % index, false)
		if seen.has(color):
			_assert_map("faction %d repeats a colour already in use" % index, false)
		seen.append(color)
	_assert_map("every faction id the New Game screen can offer has its own colour",
		seen.size() == PALETTE_MAX_FACTION_ID + 1)
	# Neighbours are what a player compares, so they are held to a real distance rather than to
	# inequality — a golden-angle rotation puts successive ids most of the wheel apart.
	for index in PALETTE_MAX_FACTION_ID:
		var gap := _hue_gap(seen[index].h, seen[index + 1].h)
		if gap < PALETTE_MIN_NEIGHBOUR_HUE_GAP:
			_assert_map("factions %d and %d are only %.3f of the wheel apart" % [index, index + 1, gap],
				false)


## The distance between two hues the short way round the wheel.
func _hue_gap(a: float, b: float) -> float:
	var raw: float = fposmod(a - b, 1.0)
	return minf(raw, 1.0 - raw)


## Click a CANVAS point through the REAL input path — `Viewport.push_input`, so the GUI pass decides
## which control is on top exactly as it does for a player. Driving the button's own `pressed` signal
## instead would route around the very thing under test: a press that reaches the control is
## the thing under test.
##
## **THE CONVERSION IS NOT OPTIONAL.** `push_input` takes WINDOW coordinates and a control's rect is in
## CANVAS ones; this harness pins a canvas the window does not match, so an unconverted press lands
## somewhere else entirely — measured, it missed the bar on every leg and every claim failed with
## nothing open. `InputProbe` is `ui_preview`'s, shared rather than copied for the reason
## `band_panel_preview` already shares `fixtures_band.gd`: one implementation of a conversion two
## harnesses need.
func _click_canvas(point: Vector2) -> void:
	var window_point := INPUT_PROBE.canvas_to_window(get_viewport(), get_window(), point)
	INPUT_PROBE.press_left(get_viewport(), window_point)
	INPUT_PROBE.release_left(get_viewport(), window_point)
	await _settle()

## How many of the bare map's legend rows carry terrain art, and how many rows there are — as
## `Vector2i(with_art, total)`, so a caller can state BOTH halves and neither claim can go vacuous on
## an empty key.
func _terrain_legend_rows_with_art() -> Vector2i:
	var rows: Array = _map.current_overlay_legend().get("rows", [])
	var with_art := 0
	for entry in rows:
		if typeof(entry) == TYPE_DICTIONARY and entry.get("texture", null) is Texture2D:
			with_art += 1
	return Vector2i(with_art, rows.size())

## Open the map view, whose chosen row carries the painted channel's key, save the frame, shut it.
func _save_overlay_legend(name: String) -> void:
	_map.open_map_view()
	await _settle()
	if not _map.map_view_open():
		_fail("%s — the map view did not open" % name)
		return
	await _save(name)
	_map.close_map_view()
	await _settle()

## State "overlay choice" — the roster, and that a held channel is painted, survives a snapshot and
## does not stomp a channel someone else set.
func _overlay_choice_state() -> void:
	await _set_canvas(DEFAULT_CANVAS_SIZE)
	await _settle()
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.enable_terrain_textures(false)
	_map._map_cache_enabled = false
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	_display_snapshot(_snapshot_overlay_channels())
	_map._fit_map_to_view()
	await _settle()

	var choice: OverlayChoice = _map.overlay_choice()
	if choice == null:
		_fail("overlay choice — the map built none")
		return
	var keys := _roster_keys(choice)
	_assert_map("overlay choice — the roster merges wire + registry in order (%s)" % ", ".join(keys),
		Array(keys) == PICKER_EXPECTED_ORDER)
	var stub_flagged := false
	for descriptor in choice.roster():
		if String(descriptor.get("key", "")) == PICKER_CHANNEL_STUB:
			stub_flagged = bool(descriptor.get("placeholder", false))
	_assert_map("overlay choice — the wire's placeholder flag reaches the '%s' descriptor" % PICKER_CHANNEL_STUB,
		stub_flagged)
	var listed := PackedStringArray()
	for row in OverlayChannels.map_rows(_map):
		listed.append(String(row["key"]))
	_assert_map("map view rows — the land first, no developer, stand-in or Production row (%s)" % ", ".join(listed),
		listed.size() > 0 and listed[0] == OverlayChannels.NO_OVERLAY_KEY
			and not listed.has(PICKER_CHANNEL_LIVE) and not listed.has(PICKER_CHANNEL_STUB)
			and not listed.has(OverlayChannels.PRODUCTION_KEY) and listed.has(PICKER_CHANNEL_OWN_RAMP))
	var developer := PackedStringArray()
	for row in OverlayChannels.developer_rows(_map):
		developer.append(String(row["key"]))
	_assert_map("developer rows — the Inspector's picker holds the developer channels (%s)" % ", ".join(developer),
		developer.has(PICKER_CHANNEL_LIVE) and developer.has(PICKER_CHANNEL_STUB))

	choice.pick(PICKER_CHANNEL_LIVE)
	_assert_map("overlay choice — choosing '%s' paints it (active_overlay_key = '%s')"
		% [PICKER_CHANNEL_LIVE, _map.active_overlay_key], _map.active_overlay_key == PICKER_CHANNEL_LIVE)
	_display_snapshot(_snapshot_overlay_channels())
	await _settle()
	_assert_map("overlay choice — the chosen channel survives the next snapshot (active_overlay_key = '%s')"
		% _map.active_overlay_key,
		_map.active_overlay_key == PICKER_CHANNEL_LIVE and choice.selected_key == PICKER_CHANNEL_LIVE)
	_map.set_overlay_channel(PICKER_CHANNEL_STUB)
	await _settle()
	_assert_map("overlay choice — a channel set by someone else stands, and is adopted (painted '%s', held '%s')"
		% [_map.active_overlay_key, choice.selected_key],
		_map.active_overlay_key == PICKER_CHANNEL_STUB and choice.selected_key == PICKER_CHANNEL_STUB)
	choice.pick(OverlayChannels.NO_OVERLAY_KEY)
	await _settle()
	_assert_map("overlay choice — the bare map's key is the biomes, not empty (%d rows)"
		% _map.current_overlay_legend().get("rows", []).size(),
		_map.current_overlay_legend().get("rows", []).size() >= PICKER_BIOME_ROWS_MIN)
	_map.enable_terrain_textures(true)
	await _settle()
	var textured := _terrain_legend_rows_with_art()
	_assert_map("overlay choice — with textures ON the biome key wears the terrain art (%d of %d rows)"
		% [textured.x, textured.y], textured.x == textured.y and textured.y > 0)
	await _save_overlay_legend("map_overlay_legend_terrain")
	_map.enable_terrain_textures(false)
	await _settle()
	var flat := _terrain_legend_rows_with_art()
	_assert_map("overlay choice — with textures OFF it falls back to the palette colour (%d of %d rows carry art)"
		% [flat.x, flat.y], flat.x == 0 and flat.y > 0)
	await _save_overlay_legend("map_view_the_land")

	_display_snapshot(_base_snapshot(_band([], 2, 0), []))
	await _settle()
	var untagged := _roster_keys(choice)
	_assert_map("overlay choice — a world with no tag data keeps the empty key and is not offered 'terrain_tags' (%d entries)"
		% untagged.size(), Array(untagged) == [OverlayChannels.NO_OVERLAY_KEY])


## Is `color` a colour the map is painting on some hex right now?
func _map_paints_color(color: Color) -> bool:
	for row in GRID_H:
		for col in GRID_W:
			if _map._tile_color(col, row).is_equal_approx(color):
				return true
	return false

## State "ready for improvement" — THE AGGREGATE ⌃ (`docs/plan_knowledge_screen.md` §7), the channel and its
## `facts` legend.
##
## **THE FRAME IS THE CONTRAST, NOT THE GLOW.** A cyan map is a plausible picture of a correct channel
## and of a channel that lights every source it can see; what the frame has to show is that the two
## mid-Cultivate patches, the wild-ceiling wolf, the can-climb-nothing patch, the untouched WILD patch
## and the foreign one stay DARK while `READY_EXPECTED_PATCHES` patches and `READY_EXPECTED_HERDS`
## herds glow. The counts are named rather than restated here because a fixture gains sources over
## time and a number written into prose does not follow them. Everything a picture cannot separate —
## which web each lit hex is on, whether the counts split right, which coordinate the legend named and
## why — is asserted below.
func _ready_for_improvement_state() -> void:
	await _set_canvas(DEFAULT_CANVAS_SIZE)
	await _settle()
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.enable_terrain_textures(false)
	_map._map_cache_enabled = false
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)

	# **KNOWLEDGE IS PUSHED AFTER THE SNAPSHOT, AND THAT IS THE SHIPPED ORDER RATHER THAN A
	# CONVENIENCE.** `Main._apply_snapshot` renders the map first and fans the HUD out after it, so
	# `faction_knowledge_changed` always lands behind `display_snapshot` — a channel derived only at
	# ingest would state the PREVIOUS turn's knowledge for the whole turn a discovery arrives on. This
	# state drives that order deliberately: the snapshot goes in with the knowledge row still EMPTY.
	_map.set_faction_knowledge({})
	_display_snapshot(_snapshot_ready_for_improvement())
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	var choice: OverlayChoice = _map.overlay_choice()
	if choice == null:
		_fail("ready for improvement — the map built no overlay choice")
		return

	# **THE INGEST BUILT NOTHING, WHICH IS THE WHOLE POINT OF THE MEASUREMENT.** A `RungGates` pass per
	# source costs ~7 µs a source — 342 ms for a full-size world's worth (the probe at the end of this
	# state) — and paying it on every turn boundary for a channel nobody has selected is work that
	# should not happen. The claim is asked of the CHANNEL TABLE rather than of a flag: an unbuilt
	# channel is one `overlay_channels` has no raster for, which is the same thing
	# `set_overlay_channel` tests. **Paired with the roster claim below**, because "the map holds no
	# raster for it" is also true of a channel that was never wired at all.
	_assert_map("ready for improvement — the snapshot ingest builds NO raster for it (deferred until something asks)",
		not _map.overlay_channels.has(ReadyForImprovement.CHANNEL_KEY))

	# **THE EMPTY CASE IS A REAL STATE, NOT A DEGENERATE ONE.** A faction that has learned nothing can
	# climb nothing, and the channel still exists to say so — it is offered off the WORLD's sources,
	# never off the count, so it does not appear and disappear as the ladder is learned.
	_assert_map("ready for improvement — a world with sources offers the channel even before any knowledge (roster: %s)"
		% ", ".join(_roster_keys(choice)),
		Array(_roster_keys(choice)).has(ReadyForImprovement.CHANNEL_KEY))
	_assert_map("ready for improvement — …and it states the empty answer rather than a count (%s)"
		% ", ".join(_map.ready_for_improvement_facts()),
		Array(_map.ready_for_improvement_facts()) == [ReadyForImprovement.FACTS_NONE])
	_assert_map("ready for improvement — …with nothing lit on the map (%d tiles)" % _lit_ready_tiles().size(),
		_lit_ready_tiles().is_empty())

	# **AND NOW THE PUSH THAT ARRIVES LATE.** No new snapshot: only the knowledge row moves, exactly as
	# it does on the turn a track completes. If the channel were derived at ingest alone this is where
	# it would stay empty.
	_map.set_faction_knowledge(READY_FULL_KNOWLEDGE)
	await _settle()
	var facts: PackedStringArray = _map.ready_for_improvement_facts()
	_assert_map("ready for improvement — the knowledge push that lands AFTER the snapshot re-derives the channel (%s)"
		% ", ".join(facts),
		facts.size() == 2 and String(facts[0]) != ReadyForImprovement.FACTS_NONE)

	# THE COUNTS, split by web. A single total cannot say whether the two walks both ran: one web
	# answering for both produces a perfectly plausible number.
	var model: Dictionary = _map._ready_for_improvement
	_assert_map("ready for improvement — %d patches and %d herds offer a rung (expected %d / %d)"
		% [int(model.get(ReadyForImprovement.MODEL_PATCHES, -1)), int(model.get(ReadyForImprovement.MODEL_HERDS, -1)),
			READY_EXPECTED_PATCHES, READY_EXPECTED_HERDS],
		int(model.get(ReadyForImprovement.MODEL_PATCHES, -1)) == READY_EXPECTED_PATCHES
			and int(model.get(ReadyForImprovement.MODEL_HERDS, -1)) == READY_EXPECTED_HERDS)

	# **A RUNG UNDER WAY IS NOT AN OFFER**, and it takes TWO patches to say so, because the two halves
	# of "under way" are answered by different things. Asked as TILES rather than as a count, since a
	# count that is right for the wrong reason is exactly what a fixture of this size can produce.
	var lit: Array[Vector2i] = _lit_ready_tiles()
	# The DECLARED half — a worked patch whose assignment names `cultivate`. `next_rung_ready` excludes
	# the declared verb by itself, so this one passes with or without the channel's own in-progress
	# question, and it is here for the other reason: it pins that the aggregate reads the same
	# `improvement` axis the badge does.
	_assert_map("ready for improvement — the WORKED patch whose crew declared Cultivate at (9, 8) stays dark (it also still stands on plant:wild)",
		not lit.has(Vector2i(9, 8)))
	# DARK — wild, half-cultivated, and nobody on it: neither half of the candidate union admits it.
	_assert_map("ready for improvement — the UNWORKED, half-cultivated patch at %s stays dark (wild, and nobody on it)"
		% READY_HALF_BUILT, not lit.has(READY_HALF_BUILT))
	_assert_map("ready for improvement — the worked wild-ceiling wolf pack at (11, 4) stays dark however much we know",
		not lit.has(Vector2i(11, 4)))
	# DARK — the LADDER refuses it: worked, tended, ours, and nothing growing here may climb further.
	_assert_map("ready for improvement — a WORKED patch whose plants may climb no further stays dark (%s)"
		% READY_BARREN_LADDER, not lit.has(READY_BARREN_LADDER))
	# DARK — ladder-identical to the lit `READY_UNWORKED_NEAR` and worked like the lit sources, so a
	# stated foreign owner is the only term between it and a lit tile.
	_assert_map("ready for improvement — a WORKED, upgradeable patch at %s owned by faction %d stays dark"
		% [READY_FOREIGN, READY_FOREIGN_FACTION], not lit.has(READY_FOREIGN))

	# **THE TWO HALVES OF THE CANDIDATE UNION, EACH ASSERTED ALONE.** Every wrong version of this
	# channel passed a fixture built around its own set, so both halves are named positively here: a
	# rule that lost either one fails by name rather than by a count that could move for any reason.
	#
	# WORKED but not improved — the FIRST rung, on both webs. The reported defect: a faction that had
	# just learned Herding, hunting two tamable herds, saw an empty map.
	#
	# **AND THIS LINE IS THE OWNERSHIP TEST'S ONLY GUARD.** `READY_FIRST_RUNG` is wild, worked by band
	# 2, and carries no meter above the floor — so `_stamp_patch_owner` gives it NO owner at all,
	# which is exactly what the wire publishes for untouched ground. That is what makes the difference
	# between `ReadyForImprovement._not_another_faction_s` as a REFUSAL (shipped: no owner is fine) and
	# as a REQUIREMENT (`has_owner` and `owner == player`) visible here: the requirement form refuses
	# every first-rung opportunity on the plant web, and this tile is the first one it darkens. While
	# the fixture hard-coded `has_owner: true` on every row, that rewrite left this state green.
	_assert_map("ready for improvement — WILD ground band 2 works at %s lights: a first improvement is an improvement"
		% READY_FIRST_RUNG, lit.has(READY_FIRST_RUNG))
	_assert_map("ready for improvement — …and so does the WILD herd band 1 hunts at %s, one Herding away from Tame"
		% READY_FIRST_RUNG_HERD, lit.has(READY_FIRST_RUNG_HERD))
	# IMPROVED but not worked — the field you built and walked away from, and its herd twin.
	_assert_map("ready for improvement — the tended patch at %s lights with NOBODY on it: improved is enough"
		% READY_UNWORKED_NEAR, lit.has(READY_UNWORKED_NEAR))
	_assert_map("ready for improvement — …and so does the abandoned tamed herd at %s"
		% READY_UNWORKED_HERD, lit.has(READY_UNWORKED_HERD))
	# AND A MID-BUILD METER NOBODY DECLARED IS AN OFFER, not an exclusion — there is no fourth test.
	_assert_map("ready for improvement — the tended patch part-way into a Field at %s lights; nobody declared that job"
		% READY_MID_FIELD, lit.has(READY_MID_FIELD))
	_assert_map("ready for improvement — every worked ready source IS lit (%s)" % str(lit),
		lit.has(Vector2i(FORAGE_A_X, FORAGE_A_Y)) and lit.has(Vector2i(13, 6)))

	# THE NEAREST LINE, and the anchor it is measured from. `FORAGE_A` is one hex from band 1.
	_assert_map("ready for improvement — %d sources are lit, nearest to the SELECTED band (%s)"
		% [int(model.get(ReadyForImprovement.MODEL_READY, []).size()), ", ".join(facts)],
		int(model.get(ReadyForImprovement.MODEL_READY, []).size()) == READY_EXPECTED_READY
			and String(facts[1]) == ReadyForImprovement.FACTS_NEAREST_FORMAT
				% [FORAGE_A_X, FORAGE_A_Y])

	# **SELECT THE OTHER BAND AND NOTHING ELSE.** No snapshot, no re-derive of the sources — the model
	# is cached and only the legend's own scan re-runs, which is the whole reason `facts` is answered
	# on demand instead of stamped into the model at ingest. "Nearest" is a question about where the
	# player is standing, and a fixture with one band cannot tell a real read of the selection from a
	# hardcoded first-band one.
	_map.selected_unit_id = READY_SECOND_BAND_ENTITY
	var moved: PackedStringArray = _map.ready_for_improvement_facts()
	_assert_map("ready for improvement — selecting the far band moves 'nearest' with it, off the CACHED model (%s)"
		% ", ".join(moved),
		String(moved[1]) == ReadyForImprovement.FACTS_NEAREST_FORMAT
			% [READY_FIRST_RUNG.x, READY_FIRST_RUNG.y])
	_map.selected_unit_id = BAND_ENTITY
	await _settle()

	# The channel is PICKABLE — the `province` property. `set_overlay_channel` silently refuses a key
	# it holds no raster for, so this is asked of the map's own `active_overlay_key` rather than of the
	# choice's held key, which would agree with itself either way.
	choice.pick(ReadyForImprovement.CHANNEL_KEY)
	await _settle()
	_assert_map("ready for improvement — choosing the row paints it (active_overlay_key = '%s')"
		% _map.active_overlay_key,
		_map.active_overlay_key == ReadyForImprovement.CHANNEL_KEY)

	# **IT IS PAINTED IN `HudStyle.HEALTHY`, AND THE MAP LAYS IT ON AS A DIM WASH.** Three different
	# values, so each term is spelled as what it actually is: the channel's DECLARED hue, the hue the
	# legend BUTTON states (undimmed — a swatch states the channel's colour, not one tile's tint), and
	# the wash `_tile_color` really paints on a lit hex, which at `TILE_READY` is
	# `GRID_COLOR.lerp(HEALTHY, TILE_READY)` rather than `HEALTHY` itself. **The expected wash is
	# COMPOSED from those two named constants**, never written as a literal colour: the third term
	# exists to make the painted map the oracle, and a literal would only agree with itself.
	#
	# **THE FOURTH TERM IS WHAT PINS THE DIMNESS, and composing the wash is exactly why it is needed.**
	# `expected_wash` moves WITH `TILE_READY`, so raising the constant back to a full fill leaves the
	# third term agreeing with itself — sabotage-verified, the whole run passes at `TILE_READY = 1.0`.
	# What a full fill actually costs is the wash: the map would paint `HEALTHY` itself and blow the
	# lit hexes out against the grid, which is the defect the dimming was for. So the map is also
	# asked NOT to paint the undimmed hue anywhere, and the constant's VALUE becomes load-bearing
	# rather than self-referential.
	#
	# **THE ROSTER-WIDE FACE GUARD CANNOT MAKE THIS CLAIM, and neither can a restatement of it here.**
	# That guard asks whether a face states a colour the map really paints — and this channel rides the
	# GENERIC `GRID_COLOR.lerp(OVERLAY_COLORS.get(key, FALLBACK), value)` path, so with its
	# `OVERLAY_COLORS` row deleted the map paints the meaningless fallback blue and the button states
	# that same blue, honestly. Sabotage-verified: the row can be removed and the whole run still
	# passes, face guard included. It is out of reach for a second reason as well —
	# `_overlay_choice_state`'s fixture carries no patches and no herds, so this key is not even in
	# that roster. What a dropped row actually costs is the HEALTHY GREEN, so that is what is asserted
	# here by name, reached through the map, through the button, and through `_tile_color` as the
	# oracle, so a table that lies to the button and a button that lies about the table both fail.
	var expected_wash := MapView.GRID_COLOR.lerp(HudStyle.HEALTHY, ReadyForImprovement.TILE_READY)
	_assert_map("ready for improvement — the channel declares HudStyle.HEALTHY for its key, and the map paints a DIM wash of it (%s) rather than the full hue"
		% expected_wash,
		_map.overlay_color_for(ReadyForImprovement.CHANNEL_KEY) == HudStyle.HEALTHY
			and _map_paints_color(expected_wash)
			and not _map_paints_color(HudStyle.HEALTHY))

	await _save("map_ready_for_improvement")
	await _save_overlay_legend("map_ready_for_improvement_legend")

	# **A WORLD WITH NO SOURCES OFFERS NO CHANNEL.** Paired with the roster claim at the top of this
	# state: "does not contain the key" is also true of a roster the merge dropped, so the empty key
	# has to survive alongside it.
	_display_snapshot(_base_snapshot(_band([], 2, 0), []))
	await _settle()
	_assert_map("ready for improvement — a world with no patches and no herds keeps the empty key and is not offered the channel (%s)"
		% ", ".join(_roster_keys(choice)),
		Array(_roster_keys(choice)) == [OverlayChannels.NO_OVERLAY_KEY])
	_map.set_faction_knowledge({})

	_assert_ready_for_improvement_scale()

## The tiles the `ready_for_improvement` raster is lit on, read back off the CHANNEL rather than off the
## model's counts — the raster is what the map actually paints, and a count that agreed with a plane
## it was not built from would be the assertion agreeing with itself.
func _lit_ready_tiles() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var plane: Variant = _map.overlay_channels.get(ReadyForImprovement.CHANNEL_KEY, null)
	if not (plane is PackedFloat32Array):
		return out
	var values: PackedFloat32Array = plane
	for idx in range(values.size()):
		if values[idx] > 0.0:
			out.append(Vector2i(idx % _map.grid_width, idx / _map.grid_width))
	return out

## Does the world's channel roster offer this key?
func _roster_has_key(key: String) -> bool:
	for row in OverlayChannels.roster(_map):
		if String(row.get("key", "")) == key:
			return true
	return false

func _roster_keys(choice: OverlayChoice) -> PackedStringArray:
	var keys := PackedStringArray()
	for descriptor in choice.roster():
		keys.append(String(descriptor.get("key", "")))
	return keys

## **WHAT A MAP'S WORTH OF `RungGates` COSTS** — §7 says to measure it before assuming it is cheap, and
## the answer is what decided that this channel is derived once per SNAPSHOT rather than per frame.
##
## It is a REPORT, not a threshold: a timing assertion on a shared machine fails for reasons that have
## nothing to do with the code under test, and a harness that cries wolf stops being read. What is
## asserted is the thing a number cannot drift on — that the probe really did evaluate a full-size
## world, so the microseconds printed beside it are about that world and not about an empty one.
func _assert_ready_for_improvement_scale() -> void:
	_map.set_faction_knowledge(READY_FULL_KNOWLEDGE)
	_display_snapshot(_snapshot_ready_probe())
	var sources: int = _map.forage_patch_lookup.size() + _map.herds.size()
	var started: int = Time.get_ticks_usec()
	var model: Dictionary = ReadyForImprovement.derive(_map)
	var elapsed: int = Time.get_ticks_usec() - started
	print("map_preview: ready_for_improvement scale — %d sources on a %d×%d world in %d µs (%d ready)"
		% [sources, READY_PROBE_GRID_W, READY_PROBE_GRID_H, elapsed,
			int(model[ReadyForImprovement.MODEL_PATCHES]) + int(model[ReadyForImprovement.MODEL_HERDS])])
	_assert_map("ready for improvement — the scale probe really walked a full-size world (%d sources)" % sources,
		sources >= READY_PROBE_GRID_W * READY_PROBE_GRID_H)
	_map.set_faction_knowledge({})

## The `ready_for_improvement` fixture: `_snapshot_work_ready`'s three worked sources, plus the unworked ones
## the aggregate exists to surface and the two controls that must stay dark.
func _snapshot_ready_for_improvement() -> Dictionary:
	var snap := _snapshot_work_ready()
	var patches: Array = snap["forage_patches"]
	var worked: Array = []
	# --- THE LIT SET -------------------------------------------------------------------------------
	# `FORAGE_A` is already worked by band 1 and already tended, so it carries the UPPER-rung case.
	# **THE FIRST-RUNG CASE IS THIS ONE**, and it is the whole reason condition 1 is "worked" rather
	# than "already improved": wild ground a band has hands on, with Cultivation learned, is an
	# opportunity the player can take THIS turn. Worked by BAND 2, which is also what gives the
	# nearest-moves-with-the-selection claim a tile of its own to name.
	patches.append(_ready_patch(READY_FIRST_RUNG, false, true, false))
	# --- THE DARK CONTROLS, one per condition ------------------------------------------------------
	# LIT, WITH NOBODY ON IT — improved is enough on its own.
	patches.append(_ready_patch(READY_UNWORKED_NEAR, true, true, true))
	# DARK — `READY_UNWORKED_NEAR`'s ladder exactly, WORKED, on another faction's ground.
	patches.append(_ready_patch(READY_FOREIGN, true, true, true, 0.0, READY_FOREIGN_FACTION))
	worked.append(READY_FOREIGN)
	# DARK — worked and tended, but nothing growing here may climb, so no knowledge opens a rung.
	patches.append(_ready_patch(READY_BARREN_LADDER, true, false, false))
	worked.append(READY_BARREN_LADDER)
	# LIT — tended and sowable, with a Field meter nobody declared. See the constant.
	patches.append(_ready_patch(READY_MID_FIELD, true, true, true, 0.0,
		HudConst.PLAYER_FACTION_ID, READY_MID_FIELD_PROGRESS))
	worked.append(READY_MID_FIELD)
	# DARK — wild, half-cultivated, and nobody is on it: neither half of the candidate union admits it.
	patches.append(_ready_patch(READY_HALF_BUILT, false, true, false, READY_HALF_BUILT_PROGRESS))

	var herds: Array = snap["herds"]
	# **THE HERD FIRST-RUNG CASE — the one reported from play.** A wild herd a band is hunting, with
	# Herding learned: Tame is available right now, and the rule this fixture replaced could never have
	# shown it, a wild herd carrying no improvement to upgrade.
	herds.append({
		"id": READY_FIRST_RUNG_HERD_ID, "label": "Wild Sheep (%s)" % READY_FIRST_RUNG_HERD_ID,
		"x": READY_FIRST_RUNG_HERD.x, "y": READY_FIRST_RUNG_HERD.y,
		"biomass": 260.0, "huntable": true,
		"domestication": 0.0, "husbandry_ceiling": "pen",
		"current_rung": RUNG_FX.herd_rung_key(0.0, false),
	})
	# LIT — tamed, penable, and nobody is hunting it: the herd twin of the abandoned field.
	herds.append({
		"id": READY_UNWORKED_HERD_ID, "label": "Aurochs (%s)" % READY_UNWORKED_HERD_ID,
		"x": READY_UNWORKED_HERD.x, "y": READY_UNWORKED_HERD.y,
		"biomass": 420.0, "huntable": true,
		"domestication": 1.0, "husbandry_ceiling": "pen",
		# Tamed and unpenned → `animal:pastoral`, struck off the two meters beside it rather than
		# written out, so this row cannot claim a rung its own state contradicts.
		"current_rung": RUNG_FX.herd_rung_key(1.0, false),
	})

	# **BAND 1 IS PUT ON EVERY WORKED CONTROL, and on the sheep.** A dark control only proves its own
	# condition if every OTHER condition passes, and condition 1 now gates all of them.
	var assignments: Array = snap["populations"][0]["labor_assignments"]
	for tile_variant in worked:
		var tile: Vector2i = tile_variant
		assignments.append({"kind": SourceForecast.LABOR_KIND_FORAGE, "workers": 1,
			"target_x": tile.x, "target_y": tile.y, "improvement": ""})
	assignments.append({"kind": SourceForecast.LABOR_KIND_HUNT, "workers": 1,
		"fauna_id": READY_FIRST_RUNG_HERD_ID,
		"target_x": READY_FIRST_RUNG_HERD.x, "target_y": READY_FIRST_RUNG_HERD.y,
		"improvement": ""})

	# The second band works exactly ONE source — the first-rung patch beside it — so it supplies both
	# an anchor and the tile that anchor is nearest to.
	var second := _band([{"kind": SourceForecast.LABOR_KIND_FORAGE, "workers": 1,
		"target_x": READY_FIRST_RUNG.x, "target_y": READY_FIRST_RUNG.y, "improvement": ""}], 2, 0)
	second["entity"] = READY_SECOND_BAND_ENTITY
	second["current_x"] = READY_SECOND_BAND_TILE.x
	second["current_y"] = READY_SECOND_BAND_TILE.y
	second["id"] = "Band 2"
	snap["populations"].append(second)
	return snap

## One forage patch for the fixture. `tended` fills the cultivated rung so a sowable patch offers Sow
## rather than Cultivate; the two legality flags are SPECIES-global ("can this plant ever climb this
## rung"), which is what `RungGates.any_crop_allows` reads. `progress` puts work on the CULTIVATE
## METER without stamping the rung done — the state `RungGates.rung_in_progress` answers off.
##
## **`current_rung` AND OWNERSHIP ARE BOTH DERIVED HERE, NEVER PASSED IN**, and that is what keeps the
## fixture honest: a caller free to set the standing rung and `is_cultivated` independently could stage
## a patch the wire cannot produce and prove something about it. `owner` is the faction to record IF
## this patch turns out to have one — `_stamp_patch_owner` decides whether it does — and defaults to
## the player because that is what every owned source in this state is; the one foreign patch says so
## explicitly.
## Every snapshot this harness hands the map goes through here so its patches and herds carry their
## `rung_quotes` (the real client stamps them at ingest, in `Main._apply_snapshot`).
func _display_snapshot(snapshot: Dictionary) -> Dictionary:
	RUNG_FX.stamp_snapshot(snapshot)
	return _map.display_snapshot(snapshot)

func _ready_patch(tile: Vector2i, tended: bool, can_cultivate: bool, can_sow: bool,
		progress: float = 0.0, owner: int = HudConst.PLAYER_FACTION_ID,
		field_progress: float = 0.0) -> Dictionary:
	return _stamp_patch_owner({
		"x": tile.x, "y": tile.y,
		"ecology_phase": "thriving",
		"is_cultivated": tended, "is_field": false,
		"current_rung": RUNG_FX.patch_rung_key(tended, false),
		"cultivation_progress": progress,
		# **A PART-FILLED METER IS NOT A BUILT RUNG**, so `is_field` stays false and the standing rung
		# stays whatever the patch has actually finished — the same split the wire makes, and the whole
		# reason a mid-Field patch can clear the improved test and still be refused as under way.
		"field_progress": field_progress,
		"sow_site_refusal": "",
		"composition": [{"species": "wild_wheat", "display_name": "Wild Wheat",
			"share": 1.0, "can_cultivate": can_cultivate, "can_sow": can_sow}],
	}, owner)

## **OWNERSHIP, STRUCK OFF THE ROW'S OWN METERS** — the sim's derivation restated, exactly as
## `fixtures_rung.gd` restates the standing rung, and for the same reason.
##
## `forage::ForagePatch::owner` is `Some` only while the patch stands above `RUNG_UNSTARTED`, and
## `reconcile_owner` clears it the moment the ladder position falls back to nothing: a patch is owned
## because somebody has sunk work into it, and for no other reason. So a patch is the player's iff one
## of its improvement meters is above the floor — a built rung (`is_cultivated` / `is_field`) or a
## part-filled one (`cultivation_progress` / `field_progress`) — and a WILD, untouched patch states
## `has_owner: false` with no `owner` key at all.
##
## ⛔ **A FIXTURE THAT HARD-CODES `has_owner` STAGES A SOURCE THE SERVER CANNOT PUBLISH**, and every
## row here did until the review that found it: untouched wild ground claiming a faction. What that
## cost was the ownership test's only guard. `ReadyForImprovement._not_another_faction_s` is written as
## a REFUSAL on purpose — no owner is fine, our owner is fine, only a stated FOREIGN owner refuses —
## and with every row claiming an owner, rewriting it into a REQUIREMENT (`has_owner` and `owner ==
## player`) left this whole state green, while on a live map it would have darkened every first-rung
## opportunity on the plant web. `READY_FIRST_RUNG` is now unowned, as the wire has it, so that rewrite
## fails by name.
##
## The meters are reached through `SourceForecast`'s own key tables, so a row cannot be judged owned
## off a field the client has stopped publishing.
func _stamp_patch_owner(patch: Dictionary, owner: int) -> Dictionary:
	var owned := _patch_rung_built(patch, SourceForecast.IMPROVEMENT_CULTIVATE) \
		or _patch_rung_built(patch, SourceForecast.IMPROVEMENT_SOW) \
		or _patch_rung_started(patch, SourceForecast.IMPROVEMENT_CULTIVATE) \
		or _patch_rung_started(patch, SourceForecast.IMPROVEMENT_SOW)
	patch[ReadyForImprovement.SOURCE_HAS_OWNER_KEY] = owned
	if owned:
		patch[ReadyForImprovement.SOURCE_OWNER_KEY] = owner
	else:
		# **NO `owner` KEY AT ALL**, not a sentinel: that is what the decoder publishes when `has_owner`
		# is false, and a reader that consults `owner` without checking `has_owner` first must find
		# nothing there. Erased rather than skipped, so a row RE-stamped after a mutation cannot keep
		# an owner its meters no longer justify.
		patch.erase(ReadyForImprovement.SOURCE_OWNER_KEY)
	return patch

## Has this patch FINISHED the rung `improvement` builds — the wire's done-flag for it.
func _patch_rung_built(patch: Dictionary, improvement: String) -> bool:
	return bool(patch.get("is_cultivated" if improvement == SourceForecast.IMPROVEMENT_CULTIVATE \
		else "is_field", false))

## …and has it put any work at all into that rung's meter. Strictly above the floor, because a meter
## resting AT `READY_LADDER_UNSTARTED` is untouched ground, not a part-built rung.
func _patch_rung_started(patch: Dictionary, improvement: String) -> bool:
	return float(patch.get("cultivation_progress" if improvement == SourceForecast.IMPROVEMENT_CULTIVATE \
		else "field_progress", READY_LADDER_UNSTARTED)) > READY_LADDER_UNSTARTED

## The SCALING probe's world: a full-size grid with a patch on every tile and one band, which is the
## ceiling on how many sources the derivation can ever be handed. Deliberately not a plausible map —
## a real earthlike is part ocean — because a ceiling is the number worth knowing.
func _snapshot_ready_probe() -> Dictionary:
	var patches: Array = []
	# TENDED and the player's — a probe measuring the ceiling has to make every source QUALIFY, or the
	# number it prints is the cost of rejecting them early rather than the cost of the full walk.
	# `tended` does both jobs: it puts each patch above its branch's floor AND, being a built rung, it
	# is what gives the patch an owner at all (`_stamp_patch_owner`), which `_ready_patch` records as
	# the player by default.
	for row in range(READY_PROBE_GRID_H):
		for col in range(READY_PROBE_GRID_W):
			patches.append(_ready_patch(Vector2i(col, row), true, true, true))
	var terrain: Array = []
	terrain.resize(READY_PROBE_GRID_W * READY_PROBE_GRID_H)
	terrain.fill(PICKER_BIOME_IDS[0])
	return {
		"grid": {"width": READY_PROBE_GRID_W, "height": READY_PROBE_GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": terrain},
		"populations": [_band([], 2, 0)],
		"forage_patches": patches,
		"herds": [],
	}

# ---- the "Shared sites" places view (#844) -------------------------------------------------------------------------------------
## A flat wrapping world: small enough that the map repeats across the canvas (two wrap images), and a big one for far zoom.
const PLACES_NEAR_W := 24
const PLACES_NEAR_H := 16
const PLACES_FAR_W := 220
const PLACES_FAR_H := 140
## The player is NOT faction 0 here, so an outline that came from a hard-coded colour would be the wrong one.
const PLACES_US := 4
const PLACES_THEM := 1
## The shade's share of darkness the pixel probe must find over an unlit hex (the shader's alpha).
const PLACES_SHADE_ALPHA := 0.68
const PLACES_SHADE_TOLERANCE := 0.06
## Three mutually touching hexes: 18 edges less the three shared pairs.
const PEOPLE_BLOCK_EDGES := 12
## How near, in pixels, two line ends must be to be one border.
const PEOPLE_JOIN_TOLERANCE := 0.5
## How near, per channel, a sampled outline pixel must be to the colour it is asserted to be.
const PLACES_COLOUR_TOLERANCE := 0.12
## One place hex per state, spread over the near map.
const PLACES_STATES_AT := {
	"answer": Vector2i(4, 3), "waiting": Vector2i(9, 3), "refused": Vector2i(14, 3), "paying": Vector2i(19, 3),
	"held_ours": Vector2i(4, 9), "held_theirs": Vector2i(9, 9), "none": Vector2i(19, 9),
}
const PLACES_FAR_RADIUS_CEILING := 10.0
const PLACES_WORKED_AT := Vector2i(12, 6)
const PLACES_UNLIT_AT := Vector2i(7, 6)
const PLACES_SEAM_RIGHT := Vector2i(PLACES_NEAR_W - 1, 6)
const PLACES_SEAM_LEFT := Vector2i(0, 6)
## A lit hex must read at least this many times brighter than the shaded ground beside it.
const PLACES_LIT_BRIGHTER := 1.6
## The scan around the outline vertex, in pixels, for an anti-aliased line a pixel or two wide.
const PLACES_OUTLINE_SCAN := 3


func _places_flat_snapshot(width: int, height: int) -> Dictionary:
	var ids: Array = []
	ids.resize(width * height)
	var tiles: Array = []
	for row in height:
		for col in width:
			ids[row * width + col] = TERRAIN_ID
			tiles.append({"entity": row * width + col, "x": col, "y": row, "terrain": TERRAIN_ID})
	return {"grid": {"width": width, "height": height, "wrap_horizontal": true},
		"overlays": {"terrain": ids, "channels": {}, "channel_order": PackedStringArray([])},
		"tiles": tiles, "populations": [], "herds": []}


func _places_view(picked: Vector2i) -> Dictionary:
	var places: Array = []
	for state in PLACES_STATES_AT:
		var at: Vector2i = PLACES_STATES_AT[state]
		places.append({"x": at.x, "y": at.y, "state": state})
	return {"active": true, "us": PLACES_US, "people": PLACES_THEM, "places": places, "picked": picked,
		"worked": [PLACES_WORKED_AT]}


## The pixel of a hex's centre in the captured image. The map draws in the stretched viewport's units, and the capture
## is in window pixels, so the scale is the capture's width over the viewport's.
func _places_pixel(image: Image, hex: Vector2i) -> Vector2i:
	var centre: Vector2 = _map._hex_center_wrapped(hex.x, hex.y, _map.last_hex_radius, _map.last_origin)
	var scale := float(image.get_width()) / get_viewport_rect().size.x
	return Vector2i(int(centre.x * scale), int(centre.y * scale))


func _places_ok(condition: bool, label: String) -> void:
	_assert_map(label, condition)


func _places_near(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) <= PLACES_COLOUR_TOLERANCE and absf(a.g - b.g) <= PLACES_COLOUR_TOLERANCE \
		and absf(a.b - b.b) <= PLACES_COLOUR_TOLERANCE


const PLACES_BAND_AT := Vector2i(2, 12)


func _places_view_states() -> void:
	_map.set_process_unhandled_input(false)
	_display_snapshot(_places_flat_snapshot(PLACES_NEAR_W, PLACES_NEAR_H))
	_map._fit_map_to_view()
	_map.set_places_view({"active": false})
	await _settle()
	await _save("map_places_off")
	var bare: Image = await _capture()
	var layer: PlacesLayer = _map.places_layer()
	_places_ok(not _map.places_view_active() and not layer.visible, "places: the view is off until the screen shows")
	_map.set_places_view(_places_view(Vector2i(-1, -1)))
	await _settle()
	_places_ok(_map.places_view_active() and layer.visible, "places: the view is on while the screen shows")
	for state in PLACES_STATES_AT:
		var at: Vector2i = PLACES_STATES_AT[state]
		_places_ok(layer.state_at(at) == state and layer.is_lit(at), "places: %s hex wears its state and is unshaded" % state)
	_places_ok(not layer.is_lit(PLACES_BAND_AT) and not layer.is_lit(PLACES_UNLIT_AT),
		"places: a hex with no place on it is shaded, a band's own hex included")
	_places_ok(layer.glows() and layer.is_processing(), "places: the answer hex glows on the layer's own process, not the map's")
	var shade := layer.shade_material()
	_places_ok(is_equal_approx(float(shade.get_shader_parameter("radius")), _map.last_hex_radius)
		and Vector2(shade.get_shader_parameter("origin")) == _map.last_origin,
		"places: the shade follows the map's own layout")
	var shaded: Image = await _capture()
	if bare != null and shaded != null:
		var unlit := _places_pixel(shaded, PLACES_UNLIT_AT)
		var before := bare.get_pixelv(unlit)
		var after := shaded.get_pixelv(unlit)
		var darker := 1.0 - (after.get_luminance() / maxf(before.get_luminance(), 0.0001))
		_places_ok(absf(darker - PLACES_SHADE_ALPHA) <= PLACES_SHADE_TOLERANCE,
			"places: an unlit hex is shaded by %.2f (got %.2f)" % [PLACES_SHADE_ALPHA, darker])
		# Our own worked hex keeps a thin outline in OUR people's colour (the lookup's, for a player that is not faction 0).
		var ours := WarnOffPlaces.people_color(PLACES_US)
		var default_ours := WarnOffPlaces.people_color(HudConst.PLAYER_FACTION_ID)
		_places_ok(not _places_near(ours, default_ours), "places: precondition, the player's colour is not the default faction's")
		var corner: Vector2 = _map._hex_center(PLACES_WORKED_AT.x, PLACES_WORKED_AT.y, _map.last_hex_radius, _map.last_origin) \
			+ Vector2(0.0, -_map.last_hex_radius * PlacesLayer.WORKED_INSET)
		var scale := float(shaded.get_width()) / get_viewport_rect().size.x
		var hit := false
		var bright := false
		for dy in range(-PLACES_OUTLINE_SCAN, PLACES_OUTLINE_SCAN + 1):
			for dx in range(-PLACES_OUTLINE_SCAN, PLACES_OUTLINE_SCAN + 1):
				var sample := shaded.get_pixelv(Vector2i(int(corner.x * scale) + dx, int(corner.y * scale) + dy))
				hit = hit or _places_near(sample, ours.darkened(PLACES_SHADE_ALPHA))
				bright = bright or _places_near(sample, ours)
		_places_ok(hit and not bright and not layer.is_lit(PLACES_WORKED_AT),
			"places: a shaded worked hex's outline is the player's own colour, shaded with it")
		var lit_hex: Vector2i = PLACES_STATES_AT["none"]
		_places_ok(layer.worked_color(lit_hex) == ours, "places: a lit hex keeps the player's colour at full strength")
		_places_ok(PlacesLayer.PICKED_COLOR == Color.WHITE, "places: the picked hex's outline is white")
	await _save("map_places_states")
	# The wrap seam: with the seam in the middle of the screen, the hexes on both sides of it are place hexes and both are lit.
	var seam_places: Array = [{"x": PLACES_SEAM_RIGHT.x, "y": PLACES_SEAM_RIGHT.y, "state": "answer"},
		{"x": PLACES_SEAM_LEFT.x, "y": PLACES_SEAM_LEFT.y, "state": "none"}]
	_map.set_places_view({"active": true, "us": PLACES_US, "people": PLACES_THEM, "places": seam_places,
		"picked": Vector2i(-1, -1), "worked": []})
	_map.focus_on_tile(PLACES_SEAM_LEFT.x, PLACES_SEAM_LEFT.y)
	await _settle()
	var seam: Image = await _capture()
	if seam != null:
		var ground := seam.get_pixelv(_places_pixel(seam, Vector2i(PLACES_SEAM_LEFT.x + 3, 6))).get_luminance()
		for hex in [PLACES_SEAM_LEFT, PLACES_SEAM_RIGHT]:
			var lit := seam.get_pixelv(_places_pixel(seam, hex)).get_luminance()
			_places_ok(lit > ground * PLACES_LIT_BRIGHTER, "places: seam hex %s is lit across the wrap (%.2f over ground %.2f)" % [hex, lit, ground])
	await _save("map_places_wrap")
	_map._fit_map_to_view()
	# The picked hex.
	_map.set_places_view(_places_view(PLACES_STATES_AT["refused"]))
	await _settle()
	await _save("map_places_picked")
	# Other peoples' outlines are not drawn in this view, and they come back with it off.
	_places_ok(_map._band_overlays.outlines_off, "places: other peoples' outlines are off while the view is on")
	_map.set_places_view({"active": false})
	_places_ok(not _map._band_overlays.outlines_off, "places: and back when it is off")
	# Far zoom: hexes a few pixels wide, at a world far bigger than the canvas.
	_display_snapshot(_places_flat_snapshot(PLACES_FAR_W, PLACES_FAR_H))
	_map._fit_map_to_view()
	var far_places: Array = []
	for i in 60:
		far_places.append({"x": (11 + i * 7) % PLACES_FAR_W, "y": 6 + (i * 13) % (PLACES_FAR_H - 12), "state": "none" if i % 5 else "answer"})
	_map.set_places_view({"active": true, "us": PLACES_US, "people": PLACES_THEM, "places": far_places,
		"picked": Vector2i(-1, -1), "worked": []})
	await _settle()
	_places_ok(_map.places_view_active() and _map.last_hex_radius < PLACES_FAR_RADIUS_CEILING,
		"places: far zoom, the hexes are %.1f px and the view still draws" % _map.last_hex_radius)
	await _save("map_places_far")
	_map.set_places_view({"active": false})
	await _settle()

## The ONE failure sink, so `_failures` cannot drift from what was printed. Every caller passes the
## text AFTER the `FAIL` token, which is what the output scanning keys on.
func _fail(message: String) -> void:
	_failures += 1
	push_error("map_preview: FAIL — %s" % message)


## The hang guard from the scene, or `null` if the node has gone. Checked for its method rather than
## assumed: calling a missing method on an untyped `Node` is a runtime error, and one raised here would
## abort `_ready` exactly the way the guard exists to survive.
func _resolve_watchdog() -> Node:
	var node := get_node_or_null(WATCHDOG_NODE)
	if node != null and node.has_method(WATCHDOG_PROGRESS_METHOD):
		return node
	push_warning(("map_preview: no %s node in the scene — the run has NO hang guard. Restore it from "
		+ "tools/map_preview.tscn (see preview_watchdog.gd).") % WATCHDOG_NODE)
	return null


## **THE ONLY WAY OUT OF THIS HARNESS.** Every path that ends the run comes through here, so the
## status is derived from the run's own tally in exactly one place.
func _finish() -> void:
	if _watchdog != null:
		_watchdog.disarm()
	if _failures > 0:
		print("map_preview: RUN FAILED — %d failure(s); see the FAIL lines above" % _failures)
	else:
		print("map_preview: run complete — no failures")
	get_tree().quit(EXIT_FAILED if _failures > 0 else EXIT_OK)

## The zoom rail's LADDER, asserted rather than photographed — it SAVES NO PNG, deliberately, so the
## frame set stays a 62-frame bit-identity reference and this guard cannot re-baseline anything.
## A picture could never carry these claims anyway: every rung renders as a plausible map, so the
## difference between a correct ladder and a drifting one is invisible in a frame.
##
## It exists because the rail shipped SCALED by `ClientSettings.zoom_speed_multiplier`: at the
## slider's max each click was 1.5, so the rail ran 1.0 → 2.5 → 4.0 → 5.5 → 7.0 with no 6.0 or 6.5,
## and a different ladder again from the startup zoom. `zoom_step` now snaps to rungs and ignores the
## slider (the harness pins that slider anyway, so ONLY an assertion can see a regression here).
func _assert_zoom_ladder() -> void:
	var step: float = MAP_VIEW.ZOOM_BUTTON_STEP
	var floor_zoom: float = MAP_VIEW.MIN_ZOOM_FACTOR
	var ceil_zoom: float = MAP_VIEW.MAX_ZOOM_FACTOR

	# ON a rung: one click must move exactly one rung, in both directions. The epsilon inside
	# `zoom_step` is what this catches if it is wrong — too small and float drift makes the click a
	# near-zero no-op, too large and it skips a rung.
	var on_rung: float = floor_zoom + LADDER_ON_RUNG * step
	_map.set_zoom_factor(on_rung)
	_map.zoom_step(1)
	_assert_ladder("on-rung +1 from %.2f" % on_rung, _map.zoom_factor, on_rung + step)
	_map.zoom_step(-1)
	_assert_ladder("on-rung -1 back to %.2f" % on_rung, _map.zoom_factor, on_rung)

	# OFF the ladder — where the wheel and pinch leave it. One click must SNAP to the adjacent rung in
	# the direction of travel, never add a step to the off-grid value. The probe sits mid-way between
	# two rungs so neither a round-up nor a round-down bug can pass by luck.
	var below_rung: float = floor_zoom + LADDER_PROBE_RUNG * step
	var off_grid: float = below_rung + LADDER_OFF_RUNG_FRACTION * step
	_map.set_zoom_factor(off_grid)
	_map.zoom_step(1)
	_assert_ladder("off-grid %.2f +1 snaps up" % off_grid, _map.zoom_factor, below_rung + step)
	_map.set_zoom_factor(off_grid)
	_map.zoom_step(-1)
	_assert_ladder("off-grid %.2f -1 snaps down" % off_grid, _map.zoom_factor, below_rung)

	# Both limits: the delta comes out 0 and `_apply_zoom`'s `is_zero_approx` early-out makes the
	# click a clean no-op (no wrap, no crawl past the clamp, no spurious `zoom_changed`).
	_map.set_zoom_factor(ceil_zoom)
	_map.zoom_step(1)
	_assert_ladder("+1 at MAX_ZOOM_FACTOR is a no-op", _map.zoom_factor, ceil_zoom)
	_map.set_zoom_factor(floor_zoom)
	_map.zoom_step(-1)
	_assert_ladder("-1 at MIN_ZOOM_FACTOR is a no-op", _map.zoom_factor, floor_zoom)

	# The ladder as a player walks it, printed so the rungs can be read at a glance in the run log.
	_map.set_zoom_factor(floor_zoom)
	var walk := PackedStringArray([("%.1f" % _map.zoom_factor)])
	for _i in range(LADDER_WALK_CLICKS):
		_map.zoom_step(1)
		walk.append("%.1f" % _map.zoom_factor)
	print("map_preview: zoom ladder = ", " → ".join(walk))

## **A SWIPE PANS OR ZOOMS BY THE PLAYER'S SETTING, AND OPTION DOES THE OTHER**: all four combinations, driven as real
## gestures. SAVES NO PNG. Assigns the settings MEMBER, since the setter writes the developer's own file.
func _assert_swipe() -> void:
	var zoom_before: float = _map.zoom_factor
	var swipe_before: bool = ClientSettings.swipe_zooms
	# Swipe zooms?, Option held?, and whether that swipe should zoom.
	for row in [[false, false, false], [false, true, true], [true, false, true], [true, true, false]]:
		var label := "swipe %s%s" % ["zooms" if row[0] else "pans", " with Option" if row[1] else ""]
		_map.set_zoom_factor(SWIPE_PROBE_ZOOM)
		ClientSettings.swipe_zooms = row[0]
		var pan: Vector2 = _map.pan_offset
		_swipe(SWIPE_PROBE_DELTA, row[1])
		_assert_map(label + ": zooms", (_map.zoom_factor > SWIPE_PROBE_ZOOM) == row[2])
		_assert_map(label + ": pans", row[2] or not _map.pan_offset.is_equal_approx(pan))
		if row[2]:
			_swipe(-SWIPE_PROBE_DELTA, row[1])
			_assert_map(label + ": swiping back returns", is_equal_approx(_map.zoom_factor, SWIPE_PROBE_ZOOM))
	ClientSettings.swipe_zooms = swipe_before
	_map.set_zoom_factor(zoom_before)

func _swipe(delta: Vector2, option: bool) -> void:
	var swipe := InputEventPanGesture.new()
	swipe.delta = delta
	swipe.alt_pressed = option
	_map._unhandled_input(swipe)

## **THE SELECTION OUTLINE IS STAMPED WHERE THE CLICK LANDED**, on a wrapping map as much as a flat
## one. It SAVES NO PNG (the frame set stays a bit-identity reference) and could not usefully be one
## anyway: the failure is an outline drawn a whole map width away, i.e. a frame with nothing in it —
## indistinguishable by eye from a hex that was never selected, which is exactly how it shipped.
##
## `selected_tile` holds a DATA column (`_point_to_offset` posmods the pick) while the terrain loop
## draws each column at whatever LOGICAL copy the viewport is over, so an unwrapped outline lands on
## the canonical copy off-frame. In game it read as "clicking some hexes doesn't select them" — the
## panel filled in correctly every time, and only the white box was missing, on exactly the tiles the
## seam had pushed into a wrapped copy.
##
## The three assertions are one claim in three parts. The first is the PREMISE — the probe really is
## over a wrapped copy — and without it the rest pass on any map at all, seam or no seam. The other
## two READ PIXELS, deselected against selected, because a geometry assertion could only re-ask
## `_hex_center_wrapped` the question the DRAW asks it, and would stay green if the draw stopped
## calling it. Ink appearing in the clicked hex's own box, and nowhere else in the frame, is the
## thing a player actually reports missing.
func _assert_selection_outline_wraps() -> void:
	_map.selected_tile = Vector2i(-1, -1)
	_map._fit_map_to_view()
	# Pan half a map west: the low columns' wrapped copies move into the middle of the frame, a whole
	# map width from where their canonical copy sits.
	_map.pan_offset.x = -_map.last_map_size.x * SEAM_PAN_MAP_WIDTHS
	_map.queue_redraw()
	await _settle()

	var radius: float = _map.last_hex_radius
	var origin: Vector2 = _map.last_origin
	var viewport := Rect2(Vector2.ZERO, _map._get_adjusted_viewport_size())
	var probe := viewport.size * SEAM_PROBE_FRACTION

	# The round trip a player makes: press a pixel, get a tile — then the tile's outline has to come
	# back to the pixel that was pressed.
	var tile: Vector2i = _map._point_to_offset(probe)
	var canonical: Vector2 = _map._hex_center(tile.x, tile.y, radius, origin)
	_assert_map(
		"seam probe lands on a WRAPPED copy — tile %d,%d draws its canonical copy at x=%.0f, off a %.0f-wide frame"
			% [tile.x, tile.y, canonical.x, viewport.size.x],
		not viewport.has_point(canonical)
	)

	var before: Image = await _capture()
	_map.selected_tile = tile
	_map.queue_redraw()
	await _settle()
	var after: Image = await _capture()
	if before == null or after == null:
		return

	# Logical map units → captured-image pixels. The capture matches the pinned WINDOW while the
	# viewport reports the `expand` projection, so the two spaces differ by a constant factor.
	var to_image: float = float(before.get_width()) / viewport.size.x
	# TWO radii around the click, not one: the press lands anywhere inside the hex, so the outline
	# reaches a full radius past it on the far side. A tighter box splits the ring and the
	# "inks nothing else" half fails on the outline's own far edge.
	var reach: Vector2 = Vector2(radius, radius) * SEAM_BOX_RADII * to_image
	var box := Rect2i(Vector2i(probe * to_image - reach), Vector2i(reach * 2.0))
	var inked_in_box: int = _count_changed_pixels(before, after, box)
	var inked_elsewhere: int = _count_changed_pixels(before, after, Rect2i()) - inked_in_box

	_assert_map(
		"selecting tile %d,%d inks its own hex — %d px changed in the clicked box (min %d)"
			% [tile.x, tile.y, inked_in_box, SEAM_OUTLINE_MIN_PIXELS],
		inked_in_box >= SEAM_OUTLINE_MIN_PIXELS
	)
	_assert_map(
		"and inks nothing else — %d px changed outside the clicked box" % inked_elsewhere,
		inked_elsewhere == 0
	)
	_map.selected_tile = Vector2i(-1, -1)

## A HERD DRAWS NO PATH OF ITS OWN (issue #215). The map used to keep a client-side breadcrumb per
## herd id — every tile a herd had stood on across successive snapshots, drawn as an amber polyline.
## The worn corridor is now road rows from the sim, so the map must draw a herd from the CURRENT
## snapshot alone. PNG-less and pixel-based: walk the herd down the whole corridor one snapshot per
## step, then compare against the same final snapshot shown to a map with no history at all. Any
## pixel that differs is ink the walk left behind.
##
## Paired with a LIVENESS check — the herd's own marker must change pixels against a herd-less frame —
## because a diff of zero also passes when the herd draws nothing at all.
func _assert_herd_draws_no_trail() -> void:
	_map.set_fow_enabled(false)
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	var last_row: int = int(HERD_CORRIDOR_ROWS[HERD_CORRIDOR_ROWS.size() - 1])

	_map.reset_world_state()
	for row in HERD_CORRIDOR_ROWS:
		_display_snapshot(_snapshot_herd_walk(int(row)))
	_map._fit_map_to_view()
	await _settle()
	var walked: Image = await _capture()

	_map.reset_world_state()
	_display_snapshot(_snapshot_herd_walk(last_row))
	_map._fit_map_to_view()
	await _settle()
	var fresh: Image = await _capture()

	var no_herd := _snapshot_herd_walk(last_row)
	no_herd["herds"] = []
	_map.reset_world_state()
	_display_snapshot(no_herd)
	_map._fit_map_to_view()
	await _settle()
	var empty: Image = await _capture()
	if walked == null or fresh == null or empty == null:
		return

	var herd_ink: int = _count_changed_pixels(empty, fresh, Rect2i())
	_assert_map("the corridor herd's marker DRAWS — %d px against a herd-less frame" % herd_ink,
		herd_ink > 0)
	var history_ink: int = _count_changed_pixels(fresh, walked, Rect2i())
	_assert_map(
		"…and a herd that walked %d snapshots draws exactly what a fresh one does — %d px differ"
			% [HERD_CORRIDOR_ROWS.size(), history_ink],
		history_ink == 0
	)

## Pixels differing between two captures of the same frame, within `rect` (an EMPTY rect means the
## whole image). The images are the same scene rendered twice with one thing changed, and this
## harness freezes `Engine.time_scale`, so every differing pixel is that one thing.
func _count_changed_pixels(before: Image, after: Image, rect: Rect2i) -> int:
	var bounds := Rect2i(Vector2i.ZERO, before.get_size())
	var region: Rect2i = bounds if not rect.has_area() else rect.intersection(bounds)
	var changed := 0
	for y in range(region.position.y, region.end.y):
		for x in range(region.position.x, region.end.x):
			if before.get_pixel(x, y) != after.get_pixel(x, y):
				changed += 1
	return changed

## Same shape as `ui_preview`'s `_assert_hud`: PASS prints, FAIL goes through `_fail` — the harness's
## ONE sink, so the run's exit status counts this claim. It used to print its own `FAIL` line and
## `push_warning` beside it, which is the whole defect the sink exists to remove: every assertion in
## this harness reaches the log through here, so the run printed the family's `FAIL` token and then
## exited 0. The `zoom-ladder — ` category mirrors the `PASS zoom-ladder — ` line it fails against, the
## way `ui_preview`'s `hud — ` category does.
func _assert_ladder(label: String, actual: float, expected: float) -> void:
	if is_equal_approx(actual, expected):
		print("map_preview: PASS zoom-ladder — %s (%.2f)" % [label, actual])
	else:
		_fail("zoom-ladder — %s: got %.4f, expected %.4f" % [label, actual, expected])

## The general form of the above, for a claim that is already a bool. Same PASS/FAIL wording and the
## same sink, so one grep reads every assertion in this harness and `$?` agrees with it.
## True when every whitespace-separated token of `text` appears among `haystack`'s tokens. The warn art
## swap leaves a held-open gap where the glyph stood, so a cell is compared by its words, not its spacing.
func _tokens_all_in(text: String, haystack: String) -> bool:
	var have := haystack.split(" ", false)
	for token in text.split(" ", false):
		if not have.has(token):
			return false
	return true

## Two foreign peoples for the people-outline state; ids chosen so ascending order differs from insertion order.
const PEOPLE_FOREIGN_A := 1
const PEOPLE_FOREIGN_B := 2
## How near (RGB distance) the sampled pixel must be to the people's colour. The outline is drawn at
## `WORKED_TILE_OUTLINE_ALPHA` over terrain, so the residual is the terrain's share of the blend.
const PEOPLE_PROBE_TOLERANCE := 0.3

## The faction ids drawn on one hex, ascending (what the renderer noted this frame).
func _people_ids_on(people_on: Dictionary, tile: Vector2i) -> Array:
	if not people_on.has(tile):
		return []
	var ids: Array = ((people_on[tile] as Dictionary)["factions"] as Dictionary).keys()
	ids.sort()
	return ids

## Sample the frame on the `nest`-th outline of `tile` and require it to be near `faction`'s colour from
## the one lookup, `MapView.faction_color`.
## **TOUCHING HEXES OF ONE PEOPLE SHARE ONE OUTER BORDER.** A block of three, a lone hex, and a second people against the block:
## the shared edges draw nothing, every line's end meets another's, and where the two peoples touch each keeps its own line.
func _assert_people_borders_join() -> void:
	var block: Array[Vector2i] = [Vector2i(6, 1), Vector2i(7, 1), Vector2i(7, 2)]
	var lone := Vector2i(1, 1)
	var beside := Vector2i(8, 1)
	var rows: Array = []
	for hex in block + [lone]:
		rows.append({"x": hex.x, "y": hex.y, "faction": PEOPLE_FOREIGN_A, "band": 0, "source": {}})
	rows.append({"x": beside.x, "y": beside.y, "faction": PEOPLE_FOREIGN_B, "band": 0, "source": {}})
	_map.set_foreign_workings(rows)
	await _settle()
	await _save("map_people_borders_join")
	var overlays: BandOverlayRenderer = _map._band_overlays
	var radius: float = _map.last_hex_radius
	var edges := 0
	var ends: Array[Vector2] = []
	for hex in block:
		for run in overlays.people_outline_runs(hex, PEOPLE_FOREIGN_A, radius):
			edges += run.size() - 1
			ends.append(run[0])
			ends.append(run[run.size() - 1])
	var hanging := 0
	for i in ends.size():
		var met := false
		for j in ends.size():
			met = met or (i != j and ends[i].distance_to(ends[j]) <= PEOPLE_JOIN_TOLERANCE)
		hanging += 0 if met else 1
	_assert_map("map_people_borders_join -- three touching hexes draw %d edges (their outer %d of 18)" % [edges, PEOPLE_BLOCK_EDGES],
		edges == PEOPLE_BLOCK_EDGES)
	_assert_map("map_people_borders_join -- the border closes: %d of %d line ends hang" % [hanging, ends.size()],
		not ends.is_empty() and hanging == 0)
	var alone := overlays.people_outline_runs(lone, PEOPLE_FOREIGN_A, radius)
	_assert_map("map_people_borders_join -- a lone hex keeps its whole outline",
		alone.size() == 1 and alone[0].size() == 7 and alone[0][0] == alone[0][6])
	var theirs := overlays.people_outline_runs(beside, PEOPLE_FOREIGN_B, radius)
	_assert_map("map_people_borders_join -- another people's hex against the block joins nothing and keeps its own line",
		theirs.size() == 1 and theirs[0].size() == 7)


func _assert_people_outline_pixel(label: String, image: Image, tile: Vector2i, nest: int, faction: int) -> void:
	if image == null:
		_assert_map(label, false)
		return
	var radius: float = _map.last_hex_radius
	var noted: Dictionary = _map._band_overlays._people_on_tiles.get(tile, {})
	if noted.is_empty():
		_assert_map(label + " (hex not noted)", false)
		return
	var center: Vector2 = noted["center"]
	var points: PackedVector2Array = _map._hex_points(center,
		radius * (1.0 - BandOverlayRenderer.PEOPLE_OUTLINE_INSET - BandOverlayRenderer.PEOPLE_OUTLINE_INSET_STEP * nest))
	# Marker plates dock on some edges, so the claim is that the BEST of the six edge midpoints carries
	# the people's colour.
	var want: Color = MAP_VIEW.faction_color(faction, Color.MAGENTA)
	var dist := INF
	for edge in range(points.size()):
		var probe: Vector2 = (points[edge] + points[(edge + 1) % points.size()]) * 0.5
		# The map draws in its own local space (the interface scale is counter-applied to it), so the probe
		# goes through the map's transform to reach a pixel of the captured viewport.
		probe = _map.get_global_transform_with_canvas() * probe
		probe = get_viewport().get_final_transform() * probe
		var px := Vector2i(int(round(probe.x)), int(round(probe.y)))
		if px.x < 0 or px.y < 0 or px.x >= image.get_width() or px.y >= image.get_height():
			continue
		var sampled: Color = image.get_pixelv(px)
		dist = minf(dist, Vector3(sampled.r - want.r, sampled.g - want.g, sampled.b - want.b).length())
	_assert_map("%s (distance %.2f)" % [label, dist], dist <= PEOPLE_PROBE_TOLERANCE)

func _assert_map(label: String, condition: bool) -> void:
	if condition:
		print("map_preview: PASS — %s" % label)
	else:
		_fail(label)

## **THE WORKED-BAND FRAMES RENDER MORE THAN ONE HARVEST MARK.** A picture cannot carry this: every
## zone mark is a plausible-looking glyph on a yield label, so a renderer that answered ONE mark for
## every floor would render a perfectly reasonable frame and freeze a wrong picture into the
## bit-identity baselines. That is the state these fixtures were actually in — they carried the
## retired `policy` stance strings, which no client code reads, so every row fell through to the
## default floor and every label wore the peak mark.
##
## It asks the RENDERER (`_entry_floor_glyph`), not the fixtures' floors, because the fixtures'
## floors differing is the premise, not the claim — running them back through
## `SourceForecast.floor_zone` here would only restate the fixture. An empty mark is failed
## separately: an unknown zone answers `""`, which is a silently unmarked label rather than a wrong
## one.
func _assert_work_floor_marks() -> void:
	var marks := {}
	var floored := 0
	for entry_variant in _snapshot_work()["populations"][0]["labor_assignments"]:
		var entry: Dictionary = entry_variant
		if not entry.has("floor"):
			continue
		floored += 1
		var glyph: String = _map._band_overlays._entry_floor_glyph(entry)
		marks[glyph] = int(marks.get(glyph, 0)) + 1
	_assert_map("worked-band floor marks — %d assignments carry a floor and render %d DISTINCT marks (%s)"
		% [floored, marks.size(), " ".join(PackedStringArray(marks.keys()))],
		marks.size() >= WORK_FLOOR_MARKS_MIN)
	_assert_map("worked-band floor marks — every floored assignment resolves to a mark (no blank zone)",
		not marks.has(""))

## **THE ONE-SLOT FALL-THROUGH, food → FODDER** (issue #449; a trade branch stood between the two
## until arc #527 retired that account). A map label has room for exactly one rate, so which account
## it states is the whole claim — and a PNG cannot carry it: `+0.00` and
## `+0.40 fodder` are the same badge at map scale, and every fall-through renders a perfectly plausible
## label. So the CHOICE is asked of the renderer directly (`_yield_label_rate_text`), over values rather
## than over a fixture, and each case is paired with the one that must NOT change: a source paying food
## keeps its food figure whatever else it pays, which is what stops "always show fodder" passing.
##
## `_entry_fodder` is asked beside them, because the fall-through is only reachable if the entry's feed
## rate is read at all — and it has NO realized fallback to make, fodder being plant-only.
func _assert_yield_label_component() -> void:
	var overlays: BandOverlayRenderer = _map._band_overlays
	_assert_map("yield label — a fodder-only source states its feed rate, not +0.00",
		overlays._yield_label_rate_text(0.0, YIELD_LABEL_FODDER_RATE) == YIELD_LABEL_FODDER_FACE)
	_assert_map("yield label — food still leads wherever there is food",
		overlays._yield_label_rate_text(YIELD_LABEL_FOOD_RATE, YIELD_LABEL_FODDER_RATE)
			== YIELD_LABEL_FOOD_FACE)
	_assert_map("yield label — an inedible quarry states its material, not +0.00",
		overlays._yield_label_rate_text(0.0, 0.0, YIELD_LABEL_MATERIAL_ROWS)
			== YIELD_LABEL_MATERIAL_FACE)
	_assert_map("yield label — food still leads a source that pays food AND a material",
		overlays._yield_label_rate_text(YIELD_LABEL_FOOD_RATE, 0.0, YIELD_LABEL_MATERIAL_ROWS)
			== YIELD_LABEL_FOOD_FACE)
	_assert_map("yield label — fodder still beats a material, in the wire's own order",
		overlays._yield_label_rate_text(0.0, YIELD_LABEL_FODDER_RATE, YIELD_LABEL_MATERIAL_ROWS)
			== YIELD_LABEL_FODDER_FACE)
	_assert_map("yield label — a source paying nothing still prints its food zero",
		overlays._yield_label_rate_text(0.0, 0.0) == YIELD_LABEL_EMPTY_FACE
			and overlays._yield_label_rate_text(0.0, 0.0, []) == YIELD_LABEL_EMPTY_FACE)
	_assert_map("yield label — the material vector is read off the entry, empty when absent",
		overlays._entry_materials({SourceForecast.ASSIGNMENT_MATERIAL_YIELD_KEY:
			YIELD_LABEL_MATERIAL_ROWS}).size() == YIELD_LABEL_MATERIAL_ROWS.size()
		and overlays._entry_materials({}).is_empty())
	# **THE ZERO NAMES THE ACCOUNT THE SOURCE PAYS INTO** (issue #650). Both halves are asserted: a
	# working that took nothing still says WOOD, and a food row's zero is untouched — the same
	# `SourceForecast.row_zero_account` answer the tile card's deposit rows and the work row's second
	# line are held to, so the map cannot print a food figure on a source that pays a material.
	_assert_map("yield label — a working that took nothing states its material's zero, not a food one",
		overlays._yield_label_rate_text(0.0, 0.0, [], WORKING_MATERIAL_WOOD)
			== WORKING_ZERO_PILL_FACE)
	_assert_map("yield label — a FOOD row's zero is unchanged by the account argument",
		overlays._yield_label_rate_text(0.0, 0.0, [], SourceForecast.YIELD_ACCOUNT_FOOD)
			== YIELD_LABEL_EMPTY_FACE)
	_assert_map("yield label — a source paying into NO account states no rate at all",
		overlays._yield_label_rate_text(0.0, 0.0, [], SourceForecast.YIELD_ACCOUNT_NONE) == "")
	_assert_map("yield label — an extract row's account is its OWN material, off the shared seam",
		SourceForecast.row_zero_account(
			{SourceForecast.ASSIGNMENT_MATERIAL_KEY: WORKING_MATERIAL_WOOD},
			HudConst.LABOR_KIND_EXTRACT) == WORKING_MATERIAL_WOOD)
	_assert_map("yield label — the feed rate is read off the entry with no realized fallback",
		is_equal_approx(overlays._entry_fodder({"fodder_yield": YIELD_LABEL_FODDER_RATE}),
			YIELD_LABEL_FODDER_RATE)
		and is_equal_approx(overlays._entry_fodder({}), 0.0))

func _settle() -> void:
	if _watchdog != null:
		_watchdog.note_progress()   # a sign of life for the hang guard: every state reaches here
	await _ensure_canvas()
	await get_tree().process_frame
	RenderingServer.force_draw()
	await get_tree().process_frame

## Hold the window at the pinned canvas. Deliberately does NOT touch content_scale_size /
## content_scale_factor (blend_probe does, to get a 1:1 canvas): project.godot stretches
## `canvas_items` with an `expand` aspect, so pinning those here would re-project EVERY frame this
## harness renders — a mass pixel change, not a race fix. The race is a window mode/size problem.
func _pin_canvas(win: Window) -> void:
	win.mode = Window.MODE_WINDOWED
	win.size = _canvas_size

## Switch the pinned canvas for the states that need a different aspect (see PASTURE_WINDOW_SIZE) and
## wait for the WM to honour it, so the state renders at the size it asked for rather than whatever
## the previous state left behind.
func _set_canvas(size: Vector2i) -> void:
	_canvas_size = size
	await _ensure_canvas()

## Hold the window at the pinned canvas, and WAIT for the WM to honour it, before anything is measured
## or captured. macOS applies (and RE-applies) a window mode/size change asynchronously,
## many frames in — so the bare `get_window().size = …` + two process_frames this harness used to do in
## _ready is a RACE, and it does not stay won. Measured on a clean run: 33 of 41 saved frames came out
## at the monitor's 3840x1050 rather than the pinned 1000x800, and the four earliest states flipped
## between the two from run to run, which is what made this frame set unusable as a pixel reference.
## Hence: check the WINDOW, re-pin, and give the WM frames to comply.
func _ensure_canvas() -> void:
	for _i in range(CANVAS_PIN_MAX_FRAMES):
		if get_window().size == _canvas_size and get_window().mode == Window.MODE_WINDOWED:
			return
		_pin_canvas(get_window())
		await get_tree().process_frame

## The viewport image, GUARANTEED to be the pinned canvas (or an integer HiDPI multiple of it). The
## WM's deferred maximize can resize the render target between a settle and a capture, and a raw
## get_image() then hands back a monitor-sized frame: the pixel-diff dies on a size mismatch and every
## fractional crop lands somewhere else on the map. Re-pin and re-draw until the geometry is the
## canvas's, then give up loudly rather than silently saving a bad frame.
##
## THE GUARD IS DERIVED FROM WHAT THIS HARNESS ACTUALLY SEES, not copied from blend_probe: with
## content_scale_* deliberately unpinned, the captured image matches the WINDOW size (measured 1:1 on
## every frame of a clean run), while the viewport's logical rect is the content-scale `expand`
## projection of it and matches NEITHER (win 1000x800 -> vprect 1920x1536). So this compares against
## the window-sized canvas; the integer-multiple form keeps it satisfiable on a HiDPI display, where
## it reduces to plain equality at 1x. Testing the viewport rect here could never be satisfied.
func _capture() -> Image:
	for _i in range(CANVAS_PIN_MAX_FRAMES):
		var image := get_viewport().get_texture().get_image()
		if image == null:
			push_warning("map_preview: null image (dummy renderer?) — run without --headless")
			return null
		var w := image.get_width()
		var h := image.get_height()
		if w % _canvas_size.x == 0 and h % _canvas_size.y == 0 and w / _canvas_size.x == h / _canvas_size.y:
			return image
		_pin_canvas(get_window())
		await get_tree().process_frame
		RenderingServer.force_draw()
		await get_tree().process_frame
	_fail("viewport never came back to the pinned %s canvas" % _canvas_size)
	return null

func _save(name: String) -> void:
	var image: Image = await _capture()
	if image == null:
		return
	var err := image.save_png("%s/%s.png" % [OUT_DIR, name])
	if err != OK:
		_fail("failed to save %s (err %d)" % [name, err])
	else:
		print("map_preview: saved ", name, ".png")

## Save a cropped region of the current frame (fractions of the viewport, 0..1) — used for coast close-ups.
func _save_crop(name: String, fx0: float, fy0: float, fx1: float, fy1: float) -> void:
	var image: Image = await _capture()
	if image == null:
		return
	var w := image.get_width()
	var h := image.get_height()
	var rect := Rect2i(int(fx0 * w), int(fy0 * h), int((fx1 - fx0) * w), int((fy1 - fy0) * h))
	var crop := image.get_region(rect)
	var err := crop.save_png("%s/%s.png" % [OUT_DIR, name])
	if err != OK:
		_fail("failed to save %s (err %d)" % [name, err])
	else:
		print("map_preview: saved ", name, ".png")

## Save a crop given as a fraction RECT of the frame (x, y, w, h) — the Rect2 form of _save_crop.
func _save_crop_rect(name: String, frac: Rect2) -> void:
	await _save_crop(name, frac.position.x, frac.position.y, frac.end.x, frac.end.y)

## Save a square crop of `2*half` px centered on `center` (VIEWPORT pixels — e.g. a hex center from
## MapView._hex_center), clamped to the image bounds. Used by State R to lock onto the SAME hex across
## fit/pan/zoom so a swim shows as a shift, and by the rivers state for the trunk-head close-up.
## The captured framebuffer can be LARGER than the viewport's logical rect (HiDPI / window content scale —
## e.g. a 3921-px-wide viewport captured as a 5120-px image), so the incoming viewport-space center and
## half-size are rescaled into IMAGE pixels first; without that the crop lands a hex or two off target.
func _save_crop_px(name: String, center: Vector2, half: float) -> void:
	var image: Image = await _capture()
	if image == null:
		return
	var w := image.get_width()
	var h := image.get_height()
	var px_scale := float(w) / maxf(get_viewport().get_visible_rect().size.x, 1.0)  # viewport px → image px
	var cx := center.x * px_scale
	var cy := center.y * px_scale
	var half_px := half * px_scale
	var x0 := clampi(int(cx - half_px), 0, w - 1)
	var y0 := clampi(int(cy - half_px), 0, h - 1)
	var x1 := clampi(int(cx + half_px), 0, w)
	var y1 := clampi(int(cy + half_px), 0, h)
	var rect := Rect2i(x0, y0, maxi(x1 - x0, 1), maxi(y1 - y0, 1))
	var crop := image.get_region(rect)
	var err := crop.save_png("%s/%s.png" % [OUT_DIR, name])
	if err != OK:
		_fail("failed to save %s (err %d)" % [name, err])
	else:
		print("map_preview: saved ", name, ".png")

## The terrain of the pasture state — an earthlike-SHAPED map, not a band strip: an ocean on the west
## with a shelf, an ALLUVIAL-PLAIN interior (the fallback biome that really does carry most of a live
## map's graze), a prairie steppe, a desert, a woodland block (staged — a live map has no forest), a
## tundra/glacier north edge, an alpine spine and a lava scar. Returns terrain ids per tile, row-major.
func _pasture_terrain() -> Array:
	var ids: Array = []
	ids.resize(PASTURE_GRID_W * PASTURE_GRID_H)
	for row in PASTURE_GRID_H:
		for col in PASTURE_GRID_W:
			var id := 10                                   # alluvial_plain — the default ground
			if col < 3:
				id = 0                                     # deep_ocean
			elif col == 3:
				id = 1                                     # continental_shelf
			elif row < 2:
				id = 22 if col > 8 else 20                 # glacier cap over a tundra fringe
			elif row < 4:
				id = 20                                    # tundra
			elif row >= 5 and row <= 10 and col >= 6 and col <= 12:
				id = 11                                    # prairie_steppe — the reference pasture
			elif row >= 12 and col >= 5 and col <= 11:
				id = 15                                    # hot_desert_erg — marginal (8), NOT dead
			elif row >= 4 and row <= 9 and col >= 16 and col <= 21:
				id = 12                                    # mixed_woodland — the staged forest
			elif col >= 22 and row >= 3 and row <= 13:
				id = 26                                    # alpine_mountain spine
			elif row >= 14 and col >= 16 and col <= 19:
				id = 30                                    # basaltic_lava_field — dead ground
			ids[row * PASTURE_GRID_W + col] = id
	return ids

## The pasture snapshot: terrain + the Water tag mask + per-tile graze (`tiles`) + the `pasture`
## overlay channel. The channel mirrors what the native decoder publishes (raw = capacity, normalized
## = capacity ÷ the map's RICHEST pasture — a max scale, not a min-max stretch, because 0 here is a
## real reading: no pasture at all).
func _snapshot_pasture() -> Dictionary:
	var ids := _pasture_terrain()
	var total := PASTURE_GRID_W * PASTURE_GRID_H
	var tags: Array = []
	tags.resize(total)
	var raw := PackedFloat32Array()
	raw.resize(total)
	var tiles: Array = []
	var max_capacity := 0.0
	for i in total:
		var id := int(ids[i])
		var capacity := float(PASTURE_CAPACITY_BY_TERRAIN.get(id, 0.0))
		max_capacity = maxf(max_capacity, capacity)
		tags[i] = (PASTURE_WATER_TAG if PASTURE_WATER_IDS.has(id) else 0)
		raw[i] = capacity
		tiles.append({
			"entity": i,
			"x": i % PASTURE_GRID_W,
			"y": i / PASTURE_GRID_W,
			"terrain": id,
			# Phase 2a: every patch stands full, hence Thriving. A biome with no pasture reports no
			# capacity and no phase at all — an ABSENT reading, never a zero-but-healthy one.
			"graze_capacity": capacity,
			"graze_biomass": capacity,
			"graze_ecology_phase": ("thriving" if capacity > 0.0 else ""),
		})
	var normalized := PackedFloat32Array()
	normalized.resize(total)
	for i in total:
		normalized[i] = (raw[i] / max_capacity if max_capacity > 0.0 else 0.0)
	return {
		"grid": {"width": PASTURE_GRID_W, "height": PASTURE_GRID_H, "wrap_horizontal": false},
		"overlays": {
			"terrain": ids,
			"terrain_tags": tags,
			"channels": {
				PASTURE_OVERLAY_KEY: {
					"label": "Pasture (Graze Capacity)",
					"description": "Graze capacity by biome.",
					"normalized": normalized,
					"raw": raw,
				},
			},
			"channel_order": PackedStringArray([PASTURE_OVERLAY_KEY]),
		},
		"tiles": tiles,
		"populations": [],
		"herds": [],
	}

## The pasture snapshot with a big-game herd parked mid-prairie and selectable — for the range-ring
## state. Reuses `_snapshot_pasture()` verbatim (so the overlay/legend are identical) and only injects
## the herd into the empty `herds` array; MapView draws its grazing-range ring for the selected herd.
func _snapshot_pasture_herd() -> Dictionary:
	var snapshot := _snapshot_pasture()
	snapshot["herds"] = [{
		"id": PASTURE_HERD_ID,
		"label": "Red Deer (%s)" % PASTURE_HERD_ID,
		"species": "Red Deer",
		"size_class": "big",
		"huntable": true,
		"ecology_phase": "thriving",
		"x": PASTURE_HERD_COL,
		"y": PASTURE_HERD_ROW,
		"biomass": 1480.0,
		"carrying_capacity": 2150.0,
		"graze_range_radius": PASTURE_HERD_RANGE_RADIUS,
	}]
	return snapshot

## The pasture snapshot with a selected Grey Wolf Pack (a CARNIVORE) mid-prairie and some prey herds
## around it — for the prey-sense-ring state (Predators Phase 1a). The wolf carries
## `prey_sense_radius` (4), so MapView draws its radius-4 predator ring INSTEAD of a graze ring; the
## deer alongside it are herbivores (`prey_sense_radius` absent → 0), so if one is selected it still
## draws the small gold graze ring — the replacement is carnivore-only.
func _snapshot_pasture_wolf() -> Dictionary:
	var snapshot := _snapshot_pasture()
	snapshot["herds"] = [
		{
			"id": PASTURE_WOLF_ID,
			"label": "Grey Wolf Pack (%s)" % PASTURE_WOLF_ID,
			"species": "Grey Wolf Pack",
			"size_class": "big",
			"huntable": false,
			"ecology_phase": "thriving",
			"x": PASTURE_HERD_COL,
			"y": PASTURE_HERD_ROW,
			"biomass": 320.0,
			"prey_sense_radius": PASTURE_WOLF_PREY_SENSE_RADIUS,
		},
		{
			"id": PASTURE_HERD_ID,
			"label": "Red Deer (%s)" % PASTURE_HERD_ID,
			"species": "Red Deer",
			"size_class": "big",
			"huntable": true,
			"ecology_phase": "thriving",
			"x": PASTURE_HERD_COL + 3,
			"y": PASTURE_HERD_ROW + 2,
			"biomass": 1480.0,
			"carrying_capacity": 2150.0,
			"graze_range_radius": PASTURE_HERD_RANGE_RADIUS,
		},
	]
	return snapshot

## The pasture snapshot with a CORRALLED herd (pen_radius 1) at the same tile — for the pen-footprint
## state. Same herd position as `_snapshot_pasture_herd()`, but penned: MapView draws the fenced
## footprint disc (enclosure green) instead of the roam-range ring.
func _snapshot_pasture_pen() -> Dictionary:
	var snapshot := _snapshot_pasture()
	# **THE STANDING RUNG IS STAMPED OFF THE ROW'S OWN FLAGS**, never written beside them: the pen flag
	# below is what makes this `animal:pen`, and `RUNG_FX.stamp_herd` is the only thing that says so.
	snapshot["herds"] = [RUNG_FX.stamp_herd({
		"id": PASTURE_HERD_ID,
		"label": "Red Deer (%s)" % PASTURE_HERD_ID,
		"species": "Red Deer",
		"size_class": "big",
		"huntable": true,
		"ecology_phase": "thriving",
		"x": PASTURE_HERD_COL,
		"y": PASTURE_HERD_ROW,
		"biomass": 1480.0,
		"carrying_capacity": 2150.0,
		"graze_range_radius": PASTURE_HERD_RANGE_RADIUS,
		"corralled": true,
		"corral_progress": 1.0,
		"pen_radius": 1,
		"pen_footprint_tiles": 7,
		"pen_pasture_fraction": 1.0,
		"pen_fed_fraction": 1.0,
	})]
	return snapshot

## The forage snapshot: the SAME earthlike terrain as pasture, painted by the `forage` overlay channel
## off the HUMAN-food table. Each tile carries `forage_capacity` (which MapView caches into `tile_forage`
## for the legend) + the pre-normalized channel (raw = capacity, normalized = capacity ÷ the map's
## RICHEST forage — a max scale, mirroring the native decoder). Water is NOT an off-category here:
## continental_shelf carries 130 forage and rides the ramp (fishing), the divergence from pasture.
func _snapshot_forage() -> Dictionary:
	var ids := _pasture_terrain()   # reuse the pasture SHAPE so the two frames compare tile-for-tile
	var total := PASTURE_GRID_W * PASTURE_GRID_H
	var tags: Array = []
	tags.resize(total)
	var raw := PackedFloat32Array()
	raw.resize(total)
	var tiles: Array = []
	var max_capacity := 0.0
	for i in total:
		var id := int(ids[i])
		var capacity := float(FORAGE_CAPACITY_BY_TERRAIN.get(id, 0.0))
		max_capacity = maxf(max_capacity, capacity)
		tags[i] = (PASTURE_WATER_TAG if PASTURE_WATER_IDS.has(id) else 0)
		raw[i] = capacity
		tiles.append({
			"entity": i,
			"x": i % PASTURE_GRID_W,
			"y": i / PASTURE_GRID_W,
			"terrain": id,
			"forage_capacity": capacity,
		})
	var normalized := PackedFloat32Array()
	normalized.resize(total)
	for i in total:
		normalized[i] = (raw[i] / max_capacity if max_capacity > 0.0 else 0.0)
	return {
		"grid": {"width": PASTURE_GRID_W, "height": PASTURE_GRID_H, "wrap_horizontal": false},
		"overlays": {
			"terrain": ids,
			"terrain_tags": tags,
			"channels": {
				FORAGE_OVERLAY_KEY: {
					"label": "Forage (Human Food Capacity)",
					"description": "Human-food capacity by biome.",
					"normalized": normalized,
					"raw": raw,
				},
			},
			"channel_order": PackedStringArray([FORAGE_OVERLAY_KEY]),
		},
		"tiles": tiles,
		"populations": [],
		"herds": [],
	}

# ---- THE TEMPERATURE OVERLAY (issue #614) ------------------------------------------------------
#
# The channel is CLIENT-DERIVED from `MapView.tile_temperature`, so this fixture publishes per-tile
# °C on the tiles and NOTHING else — no `channels` entry, no raster. `MapView` synthesizes the
# channel lazily when `set_overlay_channel` accepts the key, which is the path under test.
#
# The mortality model rides in the snapshot's `overlays` exactly as the sim publishes it
# (`MapSection.temperatureSurvivability` → the native's six `survivability_*` scalars), so these
# states drive the REAL `_ingest_overlay_channels` adoption rather than seeding `TileSurvivability`
# behind the renderer's back.
#
# TWO INDEPENDENT TAILS, transcribed from `demographics_config.json`: unrelated onsets, different
# slopes, different ceilings. There is no ambient and no tolerance — see `TileSurvivability`.
const TEMPERATURE_COLD_ONSET_C := 0.0
const TEMPERATURE_COLD_MORTALITY_SCALE := 0.00175
const TEMPERATURE_COLD_MAX_MORTALITY := 0.1
const TEMPERATURE_HEAT_ONSET_C := 40.0
const TEMPERATURE_HEAT_MORTALITY_SCALE := 0.00176
const TEMPERATURE_HEAT_MAX_MORTALITY := 0.03
## The retuned HEAT ONSET the legend's Lethal row is re-asked against — see
## `_assert_temperature_legend_follows_model`. Deliberately a value nothing else in this harness uses,
## and deliberately the heat side: it moves ONE end of the printed range, so a legend that answered
## from a stale copy of the model would still be showing the cold onset it always did.
const TEMPERATURE_RETUNED_HEAT_ONSET_C := 30.0

## A latitude gradient, cold north to hot south. The ends sit OUTSIDE the 0.0 – 40.0 °C the tuning
## above survives and the middle well inside it, so one frame carries both tails and a wide living
## band between them — which is what makes the contour a LINE across the map rather than an edge at
## the border of the grid.
##
## ⛔ **THE SOUTH END IS HOTTER THAN THE GENERATOR CAN PRODUCE** (worldgen tops out near 31 °C) and
## that is deliberate: the heat onset is 40 °C, calibrated to the ±57 °C range issue #622 opens up
## rather than to today's map. A "corrected" southern temperature inside the reachable range would
## put the whole field below the heat onset and **silently delete the only heat-tail coverage in this
## harness** — the hatch, the contour and the legend would all still look right on the cold half.
##
## ⛔ **THE NORTH END MOVED WITH THE COLD ONSET.** It was -2 °C against a 6 °C onset, which put nine
## rows of the small grid in the cold tail; the onset is 0 °C now, and -2 °C would have left exactly
## ONE lethal row — a contour with almost nothing behind it, still passing every assertion because
## they all probe the POCKET. Widened so the cold band stays a band.
const TEMPERATURE_NORTH_C := -12.0
const TEMPERATURE_SOUTH_C := 50.0
## THE COLD POCKET: an island of killing ground in the middle of the survivable band, so the contour
## closes a RING the eye can read as a boundary instead of a horizontal stripe. Placed and sized in
## fractions of the grid so the same field works at both grid sizes this harness renders it at.
const TEMPERATURE_POCKET_C := -20.0
const TEMPERATURE_POCKET_CENTER_FRACTION := Vector2(0.32, 0.50)
## The pocket's radius is a HEX COUNT and not a fraction of the grid, so the ring is the same object
## at both grid sizes — the near and far frames then differ in ZOOM alone, which is the only variable
## the LOD claim is about, and one probe box fits the ring on either.
const TEMPERATURE_POCKET_RADIUS_HEXES := 3.0
## The map's real extremes, which the legend must print. Written out rather than recomputed from the
## field: an assertion that re-derived them would pass against a legend that had stopped reading raw °C.
const TEMPERATURE_COLDEST_TEXT := "-20°"
const TEMPERATURE_WARMEST_TEXT := "50°"
## …and the Lethal row, at the shipped tuning and at the retuned one.
const TEMPERATURE_LETHAL_TEXT := "outside 0.0 – 40.0 °C"
const TEMPERATURE_RETUNED_LETHAL_TEXT := "outside 0.0 – 30.0 °C"
## The far-zoom grid, sized so the COVER fit lands below `MapView.TEMPERATURE_HATCH_MIN_RADIUS` and
## the hatch really is gated off (the state asserts the premise, so a grid that stopped being big
## enough fails loudly instead of quietly proving nothing — the `LOD_MIN_RADIUS` idiom above).
const TEMPERATURE_FAR_GRID_W := 110
const TEMPERATURE_FAR_GRID_H := 80
## How far around the pocket's centre the pixel probes look, in hex radii. Wide enough to contain the
## whole ring at either grid size, so one box serves the hatch and the contour questions alike.
const TEMPERATURE_PROBE_RADII := 7.0

## Per-tile °C for the fixture field: the latitude gradient, overridden inside the cold pocket.
func _temperature_at(col: int, row: int, width: int, height: int) -> float:
	var center := Vector2(TEMPERATURE_POCKET_CENTER_FRACTION.x * float(width - 1),
		TEMPERATURE_POCKET_CENTER_FRACTION.y * float(height - 1))
	if Vector2(float(col), float(row)).distance_to(center) <= TEMPERATURE_POCKET_RADIUS_HEXES:
		return TEMPERATURE_POCKET_C
	return lerpf(TEMPERATURE_NORTH_C, TEMPERATURE_SOUTH_C,
		float(row) / float(maxi(height - 1, 1)))

## The offset (col, row) of the cold pocket's centre hex — the anchor every pixel probe is taken
## around, and by construction a LETHAL hex.
func _temperature_pocket_tile(width: int, height: int) -> Vector2i:
	return Vector2i(int(round(TEMPERATURE_POCKET_CENTER_FRACTION.x * float(width - 1))),
		int(round(TEMPERATURE_POCKET_CENTER_FRACTION.y * float(height - 1))))

## The temperature snapshot: flat ground, per-tile °C, and the sim's published mortality model in the
## overlays. No `channels` entry on purpose — the channel this harness paints has to be the one
## `MapView` synthesized, or these states would be judging the fixture.
func _snapshot_temperature(width: int, height: int) -> Dictionary:
	var ids: Array = []
	ids.resize(width * height)
	var tiles: Array = []
	for row in height:
		for col in width:
			ids[row * width + col] = TERRAIN_ID
			tiles.append({
				"entity": row * width + col,
				"x": col,
				"y": row,
				"terrain": TERRAIN_ID,
				"temperature": _temperature_at(col, row, width, height),
			})
	return {
		"grid": {"width": width, "height": height, "wrap_horizontal": false},
		"overlays": {
			"terrain": ids,
			"survivability_cold_onset_temp": TEMPERATURE_COLD_ONSET_C,
			"survivability_cold_mortality_scale": TEMPERATURE_COLD_MORTALITY_SCALE,
			"survivability_cold_max_mortality": TEMPERATURE_COLD_MAX_MORTALITY,
			"survivability_heat_onset_temp": TEMPERATURE_HEAT_ONSET_C,
			"survivability_heat_mortality_scale": TEMPERATURE_HEAT_MORTALITY_SCALE,
			"survivability_heat_max_mortality": TEMPERATURE_HEAT_MAX_MORTALITY,
			"channels": {},
			"channel_order": PackedStringArray([]),
		},
		"tiles": tiles,
		"populations": [],
		"herds": [],
	}

## The sacred-ground fixture's two weighted tiles: one faint, one strong (every other tile carries none).
const SACRED_FAINT_TILE := Vector2i(2, 2)
const SACRED_STRONG_TILE := Vector2i(3, 2)
const SACRED_FAINT_WEIGHT := 0.15
const SACRED_STRONG_WEIGHT := 0.9

## A flat world whose tiles carry `belief_weight` on a small cluster: the faint and strong tiles plus a
## ring of middling ones, so the ramp is legible against the neutral fill.
func _snapshot_sacred_ground(width: int, height: int) -> Dictionary:
	var snapshot := _snapshot_temperature(width, height)
	var weights := {SACRED_FAINT_TILE: SACRED_FAINT_WEIGHT, SACRED_STRONG_TILE: SACRED_STRONG_WEIGHT,
		Vector2i(3, 3): 0.5, Vector2i(2, 3): 0.35, Vector2i(4, 2): 0.6}
	for tile in snapshot["tiles"]:
		var cell := Vector2i(int(tile["x"]), int(tile["y"]))
		if weights.has(cell):
			tile["belief"] = 20.0 * float(weights[cell])
			tile["belief_weight"] = float(weights[cell])
	return snapshot

## Does `color` appear anywhere in a box of `TEMPERATURE_PROBE_RADII` hex radii around one hex?
##
## A box rather than the whole frame because the whole frame is millions of `get_pixel` calls in
## GDScript, and because a targeted box makes the ABSENCE claims sharper: the hatch is asked for
## exactly where a lethal hex is being drawn, so "not painted" cannot pass by looking somewhere the
## mark was never going to be. The captured framebuffer can be larger than the logical viewport
## (HiDPI), so viewport coordinates are rescaled into image pixels first — the `_save_crop_px` rule.
##
## `radii` widens or tightens the box; the colour test is EXACT, which is right for the flat-filled
## hatch and contour lines it was written for. **A `draw_string` GLYPH needs a different question
## entirely** — see `_frame_marks_warning_near_hex`.
func _frame_paints_near_hex(image: Image, tile: Vector2i, color: Color,
		radii: float = TEMPERATURE_PROBE_RADII) -> bool:
	if image == null:
		return false
	var center: Vector2 = _map._hex_center(tile.x, tile.y, _map.last_hex_radius, _map.last_origin)
	var px_scale := float(image.get_width()) / maxf(get_viewport().get_visible_rect().size.x, 1.0)
	var half: float = radii * float(_map.last_hex_radius) * px_scale
	var x0 := clampi(int(center.x * px_scale - half), 0, image.get_width() - 1)
	var y0 := clampi(int(center.y * px_scale - half), 0, image.get_height() - 1)
	var x1 := clampi(int(center.x * px_scale + half), 0, image.get_width())
	var y1 := clampi(int(center.y * px_scale + half), 0, image.get_height())
	for py in range(y0, y1):
		for px in range(x0, x1):
			if image.get_pixel(px, py).is_equal_approx(color):
				return true
	return false

## Does a WARNING GLYPH appear near this hex — is there ink around that token that is emphatically
## RED, rather than terrain or a marker?
##
## ⛔ **A COLOUR-DISTANCE PROBE CANNOT ANSWER THIS, AND THE FIRST ONE HERE DID NOT.** `draw_string`
## antialiases, so a small ⚠ never reaches its own ink; measured on the gate frame, the closest pixel
## to `HudStyle.DANGER` inside the marked token's box was **0.192** away and a patch of bare khaki
## terrain was **0.235** — no threshold separates those two, and the loose tolerance that finally
## "passed" was matching the terrain. Worse, the version before it asserted the ABSENCE at a zoom
## where the glyph is invisible either way, so **it passed with the LOD gate deleted**.
##
## The discriminating property is not distance to an ink, it is REDNESS: the glyph's pixels have a red
## channel well clear of their own green and blue, and this map's terrain does not. Measured on the
## same frames — glyph ~100/255, khaki terrain ~18/255 — so the margin below sits clear of both by a
## wide band rather than being tuned to squeak past one of them.
const WARNING_INK_RED_MARGIN := 0.24

func _frame_marks_warning_near_hex(image: Image, tile: Vector2i, radii: float) -> bool:
	return _frame_inks_red_near_hex(image, tile, radii, WARNING_INK_RED_MARGIN)

## The generalised form: is there ink in a box CENTRED on this token whose RED channel runs `margin`
## clear of its own green and blue? This is the ⚠'s question — the mark hangs off the token's
## up-left diagonal, so its box has to contain the token.
func _frame_inks_red_near_hex(image: Image, tile: Vector2i, radii: float, margin: float) -> bool:
	if image == null:
		return false
	var center: Vector2 = _map._hex_center(tile.x, tile.y, _map.last_hex_radius, _map.last_origin)
	var half: float = radii * float(_map.last_hex_radius)
	return _frame_inks_red_in_box(image, center - Vector2(half, half), Vector2(half, half) * 2.0, margin)

## The same question asked of a box BELOW the token, holding the faction bar and no part of the stage
## sprite (`NAME_PILL_BAR_PROBE_*`). **The window is the whole point**: a box around the token is
## answered by the art on it, which is how the previous version of this probe passed with
## `_draw_band_banner` deleted. See `FACTION_BAR_INK_RED_MARGIN`.
func _frame_inks_red_below_hex(image: Image, tile: Vector2i, margin: float) -> bool:
	if image == null:
		return false
	var center: Vector2 = _map._hex_center(tile.x, tile.y, _map.last_hex_radius, _map.last_origin)
	var r := float(_map.last_hex_radius)
	return _frame_inks_red_in_box(image,
		Vector2(center.x - NAME_PILL_BAR_PROBE_HALF_W * r, center.y + NAME_PILL_BAR_PROBE_TOP * r),
		Vector2(NAME_PILL_BAR_PROBE_HALF_W * 2.0 * r,
			(NAME_PILL_BAR_PROBE_BOTTOM - NAME_PILL_BAR_PROBE_TOP) * r),
		margin)

## The scan both windows share. Takes VIEWPORT coordinates and rescales into image pixels — the
## captured framebuffer can be larger or smaller than the logical viewport (HiDPI / content scale),
## the `_save_crop_px` rule.
func _frame_inks_red_in_box(image: Image, origin: Vector2, size: Vector2, margin: float) -> bool:
	var px_scale := float(image.get_width()) / maxf(get_viewport().get_visible_rect().size.x, 1.0)
	var x0 := clampi(int(origin.x * px_scale), 0, image.get_width() - 1)
	var y0 := clampi(int(origin.y * px_scale), 0, image.get_height() - 1)
	var x1 := clampi(int((origin.x + size.x) * px_scale), 0, image.get_width())
	var y1 := clampi(int((origin.y + size.y) * px_scale), 0, image.get_height())
	for py in range(y0, y1):
		for px in range(x0, x1):
			var pixel := image.get_pixel(px, py)
			if pixel.r - maxf(pixel.g, pixel.b) >= margin:
				return true
	return false

## **THE LETHAL ROW IS THE SIM'S RANGE, NOT A TRANSCRIBED ONE.** Asked by RETUNING the model and
## re-reading the legend: a row built from hardcoded degrees answers the same string both times, and
## a row that reads `TileSurvivability` moves with it. The shipped tuning is restored afterwards, the
## states below being rendered against it.
func _assert_temperature_legend_follows_model() -> void:
	_assert_map("the Deadly key names the sim's survivable range",
		String(_legend_row("Deadly").get("tip", "")) == TEMPERATURE_LETHAL_TEXT)
	TileSurvivability.set_model(
		TEMPERATURE_COLD_ONSET_C, TEMPERATURE_COLD_MORTALITY_SCALE, TEMPERATURE_COLD_MAX_MORTALITY,
		TEMPERATURE_RETUNED_HEAT_ONSET_C, TEMPERATURE_HEAT_MORTALITY_SCALE,
		TEMPERATURE_HEAT_MAX_MORTALITY)
	_assert_map("…and follows it when the sim retunes, rather than restating a transcribed range",
		String(_legend_row("Deadly").get("tip", "")) == TEMPERATURE_RETUNED_LETHAL_TEXT)
	TileSurvivability.set_model(
		TEMPERATURE_COLD_ONSET_C, TEMPERATURE_COLD_MORTALITY_SCALE, TEMPERATURE_COLD_MAX_MORTALITY,
		TEMPERATURE_HEAT_ONSET_C, TEMPERATURE_HEAT_MORTALITY_SCALE, TEMPERATURE_HEAT_MAX_MORTALITY)

func _legend_row(label: String) -> Dictionary:
	for row in _map._legend_for_current_view().get("rows", []):
		if String(row.get("label", "")) == label:
			return row
	return {}

## Do NONE of this legend's rows ask for a swatch shape other than the default? The hatched swatch is
## opt-in per ROW, so this is what says the opt-in did not leak: every row written before it existed —
## here and on every other channel — must still be a flat colour.
func _legend_rows_are_all_solid(except_label: String = "") -> bool:
	for row in _map._legend_for_current_view().get("rows", []):
		if String(row.get("label", "")) == except_label:
			continue
		if StringName(row.get("swatch_kind", OverlayLegend.SWATCH_KIND_SOLID)) \
				!= OverlayLegend.SWATCH_KIND_SOLID:
			return false
	return true

## The (col, row) of the fixture's coldest and warmest tiles — the pocket's centre, and any tile on
## the last row. The ramp-parity assertions ask the MAP what it paints these two and compare against
## the legend's own Coldest / Warmest swatches.
func _temperature_extreme_tiles(width: int, height: int) -> Array[Vector2i]:
	return [_temperature_pocket_tile(width, height), Vector2i(width - 1, height - 1)]

# ---- THE LETHAL-GROUND MARK ON A BAND TOKEN (issue #614) ---------------------------------------
#
# A band standing where the sim is killing people wears a ⚠ on its own marker. It is a STATE — true
# while it stands there, gone when it moves — so the frame is simply "band on killing ground".
#
# The fixture is the temperature field above with BANDS dropped onto it: one inside the cold pocket
# and one on the temperate middle. **The pair is the test.** A mark asserted on the lethal band alone
# passes on a renderer that draws it for every band, which is the one way this could be wrong and
# still look right.
const LETHAL_MARK_BAND_ENTITY := 9401
const SAFE_MARK_BAND_ENTITY := 9402
## On the temperate band of the gradient — comfortably inside 0.0 – 40.0 °C.
const SAFE_MARK_BAND_TILE := Vector2i(12, 6)
## How far around a band's token the pixel probe looks, in hex radii. Tight: the ⚠ hangs one token
## radius up-left of the centre, and a wide box would let the OTHER band's mark answer for it.
const MARK_PROBE_RADII := 1.6

## ⛔ **THE TWO LOD GRIDS STRADDLE `BAND_LETHAL_MARK_MIN_RADIUS` BY A HAIR, AND THAT IS THE POINT.**
## The first attempt asserted the absence at radius 12.7 and **passed with the gate deleted** — at that
## size the glyph is drawn, blends entirely into the terrain, and no probe can see it either way. An
## absence claim is only worth making where a PRESENCE would have been visible, so the "gone" grid
## fits just BELOW the gate and the "smallest drawn" grid just above it. Sized by measuring the cover
## fit, not by guessing — and MEASURED rather than computed, the canvas carrying a content scale the
## arithmetic missed. They moved once already when the mark took a gate of its own (28.0, up from the
## banner's 16.0), which is exactly the coupling these premise assertions exist to catch.
const MARK_GATE_ABOVE_GRID_W := 38
const MARK_GATE_ABOVE_GRID_H := 35
const MARK_GATE_BELOW_GRID_W := 41
const MARK_GATE_BELOW_GRID_H := 38

## The temperature field with two bands on it: one in the cold pocket, one on temperate ground.
func _snapshot_band_lethal(width: int, height: int) -> Dictionary:
	var snapshot := _snapshot_temperature(width, height)
	var pocket := _temperature_pocket_tile(width, height)
	snapshot["populations"] = [
		_marker_band(LETHAL_MARK_BAND_ENTITY, pocket),
		_marker_band(SAFE_MARK_BAND_ENTITY, _safe_mark_tile(width, height)),
	]
	return snapshot

## The survivable band's tile, kept inside whatever grid it is asked for so the far-zoom fixture puts
## it somewhere real rather than off the edge. Its ROW is what decides the temperature, so the row is
## scaled and the column just has to be clear of the pocket.
func _safe_mark_tile(width: int, height: int) -> Vector2i:
	return Vector2i(mini(SAFE_MARK_BAND_TILE.x * width / GRID_W, width - 1),
		SAFE_MARK_BAND_TILE.y * height / GRID_H)

func _marker_band(entity: int, tile: Vector2i) -> Dictionary:
	return _with_stage({
		"entity": entity,
		"faction": 0,
		"current_x": tile.x,
		"current_y": tile.y,
		"size": 30,
		"id": "Band %d" % entity,
		"work_range": 2,
		"watched_radius": 0,
		"labor_assignments": [],
	}, STAGE_NOMADIC)

## The DANGER snapshot (Predators Phase 0). Danger is DERIVED per-ENTITY, so the native decoder projects
## TWO channels onto tiles from herd positions: hunt_danger = attack × ferocity, threat = attack ×
## aggression. This hand-built harness snapshot reproduces both projections (a zero-init grid,
## `max(existing, value)` at each herd's tile, normalized against that channel's own map-max). It reuses
## the pasture terrain SHAPE, then drops three herds so BOTH channels light: a fierce MAMMOTH (attack 8,
## ferocity 0.9, aggression 0 → high hunt_danger, zero threat), an aggressive DIRE WOLF (attack 4,
## ferocity 0.7, aggression 0.9 → both channels), and a HARMLESS deer (all zero → colors neither).
const HUNT_DANGER_OVERLAY_KEY := "hunt_danger"  # mirrors MapView.HUNT_DANGER_OVERLAY_KEY / the channel key
const THREAT_OVERLAY_KEY := "threat"            # mirrors MapView.THREAT_OVERLAY_KEY / the channel key
const DANGER_MAMMOTH_COL := 9
const DANGER_MAMMOTH_ROW := 7
const DANGER_WOLF_COL := 16
const DANGER_WOLF_ROW := 9
const DANGER_DEER_COL := 21
const DANGER_DEER_ROW := 12
func _snapshot_danger() -> Dictionary:
	var ids := _pasture_terrain()
	var total := PASTURE_GRID_W * PASTURE_GRID_H
	var herds := [
		{
			"id": "game_mammoth_02", "label": "Woolly Mammoth (game_mammoth_02)",
			"species": "Woolly Mammoth", "size_class": "big", "huntable": true,
			"ecology_phase": "thriving", "x": DANGER_MAMMOTH_COL, "y": DANGER_MAMMOTH_ROW,
			"biomass": 900.0, "attack": 8.0, "ferocity": 0.9, "aggression": 0.0,
		},
		{
			"id": "game_direwolf_05", "label": "Dire Wolf (game_direwolf_05)",
			"species": "Dire Wolf", "size_class": "medium", "huntable": true,
			"ecology_phase": "thriving", "x": DANGER_WOLF_COL, "y": DANGER_WOLF_ROW,
			"biomass": 240.0, "attack": 4.0, "ferocity": 0.7, "aggression": 0.9,
		},
		{
			"id": "game_deer_09", "label": "Red Deer (game_deer_09)",
			"species": "Red Deer", "size_class": "big", "huntable": true,
			"ecology_phase": "thriving", "x": DANGER_DEER_COL, "y": DANGER_DEER_ROW,
			"biomass": 820.0, "attack": 0.0, "ferocity": 0.0, "aggression": 0.0,
		},
	]
	var hunt_raw := PackedFloat32Array()
	hunt_raw.resize(total)
	var threat_raw := PackedFloat32Array()
	threat_raw.resize(total)
	var hunt_max := 0.0
	var threat_max := 0.0
	for herd in herds:
		var attack := float(herd.get("attack", 0.0))
		var hunt := attack * float(herd.get("ferocity", 0.0))
		var threat := attack * float(herd.get("aggression", 0.0))
		var idx := int(herd["y"]) * PASTURE_GRID_W + int(herd["x"])
		if idx < 0 or idx >= total:
			continue
		hunt_raw[idx] = maxf(hunt_raw[idx], hunt)
		threat_raw[idx] = maxf(threat_raw[idx], threat)
		hunt_max = maxf(hunt_max, hunt_raw[idx])
		threat_max = maxf(threat_max, threat_raw[idx])
	var tiles: Array = []
	for i in total:
		tiles.append({
			"entity": i, "x": i % PASTURE_GRID_W, "y": i / PASTURE_GRID_W, "terrain": int(ids[i]),
		})
	var channels := {}
	var channel_order := PackedStringArray()
	if hunt_max > 0.0:
		channels[HUNT_DANGER_OVERLAY_KEY] = {
			"label": "Hunt danger", "description": "How costly the wildlife here is to hunt.",
			"normalized": _danger_normalized(hunt_raw, hunt_max), "raw": hunt_raw,
		}
		channel_order.append(HUNT_DANGER_OVERLAY_KEY)
	if threat_max > 0.0:
		channels[THREAT_OVERLAY_KEY] = {
			"label": "Threat", "description": "How much the wildlife here menaces you unprovoked.",
			"normalized": _danger_normalized(threat_raw, threat_max), "raw": threat_raw,
		}
		channel_order.append(THREAT_OVERLAY_KEY)
	return {
		"grid": {"width": PASTURE_GRID_W, "height": PASTURE_GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": ids, "channels": channels, "channel_order": channel_order},
		"tiles": tiles,
		"populations": [],
		"herds": herds,
	}

func _danger_normalized(raw: PackedFloat32Array, channel_max: float) -> PackedFloat32Array:
	var normalized := PackedFloat32Array()
	normalized.resize(raw.size())
	for i in raw.size():
		normalized[i] = (raw[i] / channel_max if channel_max > 0.0 else 0.0)
	return normalized

func _terrain_array() -> Array:
	var arr: Array = []
	arr.resize(GRID_W * GRID_H)
	arr.fill(TERRAIN_ID)
	return arr

func _base_snapshot(band: Dictionary, herds: Array) -> Dictionary:
	return {
		"grid": {"width": GRID_W, "height": GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": _terrain_array()},
		"populations": [band],
		"herds": herds,
	}

## Merge a stage's presentation tokens into a band dict (in place) and return it.
## EVERY FIXTURE BAND CARRIES A NAME, stamped here because this is the one builder all five band
## fixtures funnel through. The map's nameplate IS the sim's name for the band (`HudFormat.band_name`
## → the marker's `id`), so a fixture without one renders the `Band #-1` id fallback in every frame
## above `BAND_NAME_PILL_MIN_RADIUS`. A caller that has already set `name` keeps it — the name-pill
## states pick specific lengths and must not be overwritten by the cycle.
func _with_stage(band: Dictionary, stage: Dictionary) -> Dictionary:
	band["settlement_stage_id"] = String(stage.get("id", ""))
	band["settlement_stage_label"] = String(stage.get("label", ""))
	band["settlement_stage_icon"] = String(stage.get("icon", ""))
	if not band.has("name"):
		band["name"] = _fixture_band_name(int(band.get("entity", 0)))
	return band

## Names for the fixtures that do not care WHICH name they get, cycled by entity so a band's name is
## the same on every run. Taken from the sim's own pool (`core_sim/src/data/band_names.json`) rather
## than invented, so the frames render label widths the shipped game can actually produce.
const FIXTURE_BAND_NAMES := ["Ashfell", "Thornhollow", "Lowfen", "Deepfen", "Teasel", "Junipergrove"]

func _fixture_band_name(entity: int) -> String:
	return FIXTURE_BAND_NAMES[absi(entity) % FIXTURE_BAND_NAMES.size()]

func _band(assignments: Array, work_range: int, watched_radius: int) -> Dictionary:
	return _with_stage({
		"entity": BAND_ENTITY,
		"faction": 0,
		"current_x": BAND_X,
		"current_y": BAND_Y,
		"size": 30,
		"id": "Band 1",
		"work_range": work_range,
		"watched_radius": watched_radius,
		"labor_assignments": assignments,
	}, STAGE_NOMADIC)

func _deer_herd() -> Dictionary:
	# Well outside the work-range ring (Chebyshev distance 5 from the band).
	return {"id": "game_deer_07", "label": "Red Deer (game_deer_07)", "x": 13, "y": 6, "biomass": 800.0, "huntable": true}

## The INEDIBLE quarry (issue #337, arc #527) — a wolf pack whose hunt pays no food at all. Its label
## used to fall through to a trade rate; that account is retired and a herd's materials carry no
## per-turn figure, so what it prints now is the honest `+0.00` of a hunt that banks no commodity the
## one-slot label can name.
func _pelt_only_wolf_herd() -> Dictionary:
	return {"id": "game_wolf_03", "label": "Grey Wolf (game_wolf_03)", "x": 11, "y": 4,
		"biomass": 240.0, "huntable": true, "prey_sense_radius": 4}

## Two pens side by side: one FED, one STARVING. `corralled` + `pen_fed_fraction` < 1 is the sim's
## starving signal — the herd is losing biomass every turn, and the map must show WHICH pen.
func _snapshot_pens() -> Dictionary:
	var fed := _deer_herd()
	fed["corralled"] = true
	fed["pen_fed_fraction"] = 1.0
	# Every pen here states its standing rung off its own `corralled` flag rather than being told one.
	RUNG_FX.stamp_herd(fed)
	var starving := RUNG_FX.stamp_herd({
		"id": "game_aurochs_03", "label": "Aurochs (game_aurochs_03)",
		"x": 10, "y": 7, "biomass": 310.0, "huntable": true,
		"corralled": true, "pen_fed_fraction": 0.4,
	})
	# A THIRD pen, starving, whose species has BUNDLED SPRITE ART (boar) — the aurochs above is an
	# emoji species, so without this the frame never proves the distress ring/badge still reads over a
	# sprite marker (the sprite is drawn untinted, exactly like the emoji, so the geometry is the whole
	# distress signal on both paths).
	var starving_sprite := RUNG_FX.stamp_herd({
		"id": "game_boar_05", "label": "Wild Boar (game_boar_05)",
		"x": 7, "y": 7, "biomass": 260.0, "huntable": true,
		"corralled": true, "pen_fed_fraction": 0.3,
	})
	return _base_snapshot(_band([], 2, 5), [fed, starving, starving_sprite])

## Every species in `FoodIcons.HERD_SPECIES`, one herd per ALIAS GROUP, laid out on its own hex so
## each `FaunaSprites` marker can be judged at TRUE marker size. This is the roster frame: it is the
## only place the whole bundled-art set is visible at once, so a swapped/clipped/fringed sprite shows
## up here and nowhere else. One entry per group is enough — aliases resolve to the same PNG.
## THE FOUR CERVIDS LEAD THE LIST, ADJACENT, AND THAT ORDERING IS THE POINT OF THE FRAME (issue
## #439). Red Deer / Wild Elk / Wild Reindeer / Desert Gazelle are four distinct roster species that
## all drew `deer.png` until they were given their own art, and the failure that hid it was that no
## frame ever put them side by side — each looked fine alone. Standing them in a row makes "these two
## are the same picture" the first thing the eye catches. Keep them adjacent.
const FAUNA_SPRITE_ROSTER := [
	["game_deer_01", "Red Deer"],
	["game_elk_01", "Wild Elk"],
	["game_reindeer_01", "Wild Reindeer"],
	["game_gazelle_01", "Desert Gazelle"],
	["game_rabbit_01", "Rabbit Warren"],
	["game_snow_hare_01", "Snow Hare Warren"],
	["game_boar_01", "Wild Boar"],
	["game_mammoth_01", "Thunder Mammoth"],
	["game_aurochs_01", "Aurochs"],
	["game_cattle_01", "Cattle"],
	["game_goat_01", "Wild Goat"],
	["game_ibex_01", "Alpine Ibex"],
	["game_horse_01", "Wild Horse"],
	["game_sheep_01", "Sheep"],
	["game_fowl_01", "Jungle Fowl"],
	["game_grouse_01", "Forest Grouse"],
	["game_wolf_01", "Grey Wolf Pack"],
	["game_seal_01", "Grey Seals"],
	["game_catfish_01", "Silt Catfish"],
	["game_steppe_runner_01", "Steppe Runners"],
	["game_marsh_grazer_01", "Marsh Grazers"],
]
## THIS LIST CANNOT PROVE COVERAGE, and adding Steppe Runners and Marsh Grazers is what made that
## concrete (the three added after them — `snow_hare`, `ibex`, `grouse` — are the same story). It is
## hand-written on the CLIENT side, so it enumerates the client's own vocabulary: Steppe Runners and
## Marsh Grazers were absent from `FaunaSprites.SPRITE_PATHS` AND from here, and a frame that only
## shows what the table already knows cannot fail on a species the table has never heard of. Both
## drew an OS emoji on a live map for as long as they have existed (issue #439). **The coverage
## claim belongs to `cargo xtask fauna-icon-guard`**, which checks this side against the sim's
## `fauna_config.json`; what this frame is for is JUDGING art that exists — swapped, clipped or
## fringed sprites, and species that read as one another — which no guard can do.
##
## ORDER IS PART OF THE FRAME. `snow_hare`, `ibex` and `grouse` each sit IMMEDIATELY AFTER the
## sprite they used to share (rabbit, goat, fowl), because "do these two read as one animal?"
## is the only question their art was drawn to answer and it is answered by standing them next
## to each other. Keep a new species beside its nearest look-alike rather than appending it.
## Rows of ELEVEN — one full and one of ten for the current 21 entries. It was one row of eleven
## until the roster outgrew `GRID_W` (16 columns, and a single spaced row of 16 would run off the
## map), and `seal` + `catfish` were simply pushed OFF a frame whose whole job is to put every
## sprite this list names in one picture — so the row count is not cosmetic, it is what let two
## PNGs go unjudged. It then spent a while at EIGHT, which is what put a species under the band
## camp (see `FAUNA_ROSTER_ORIGIN`); eleven is the widest row that still clears the crop.
## MapView is COVER-fit, so the axis that gets cropped is whichever one the grid is longer in
## relative to the window: on this state's `DEFAULT_CANVAS_SIZE` the 16×12 grid is wider than the
## window's aspect, so all twelve ROWS are on screen and it is the outer COLUMNS that are cut
## (roughly cols 2–14 survive). Cols 3–13 therefore sit inside with a column of margin each side,
## and are centred on the 16-wide grid.
const FAUNA_ROSTER_COLUMNS := 11
## Starts on row 4, NOT row 5, and that is the whole reason this constant is not simply centred: the
## band camp stands on (BAND_X, BAND_Y) = (8, 6). Starting on 5 put the roster's second row on 6,
## where the Jungle Fowl landed on that very hex and rendered STACKED under the camp marker instead
## of alone at true marker size. A roster frame that judges sprites cannot let one share a hex with
## the band. **THAT COLLISION CAME BACK ONCE, EXACTLY AS PREDICTED**: at eight columns the roster's
## third row WAS row 6, and the 21st entry (index 20, Marsh Grazers) wrapped to col 8 — the camp hex
## — so it rendered stacked under the band marker again. Nothing failed: this harness asserts no
## marker POSITIONS, so a clean exit says nothing about where a marker landed, and the frame is the
## only witness. Eleven columns is the fix: 21 entries fill rows 4 and 5 and row 6 stays EMPTY.
## Row 6 is reached again at index 22 and its col 8 at INDEX 27, so six more species fit before the
## collision returns — at that point widen again or drop the origin below the camp's row, and do the
## arithmetic here rather than discovering it in a frame.
const FAUNA_ROSTER_ORIGIN := Vector2i(3, 4)
## Hexes between roster entries — one apart, so eight fit across GRID_W without markers colliding.
const FAUNA_ROSTER_SPACING := 1

func _snapshot_fauna_sprites() -> Dictionary:
	var herds: Array = []
	for i in FAUNA_SPRITE_ROSTER.size():
		var entry: Array = FAUNA_SPRITE_ROSTER[i]
		var col := FAUNA_ROSTER_ORIGIN.x + (i % FAUNA_ROSTER_COLUMNS) * FAUNA_ROSTER_SPACING
		var row := FAUNA_ROSTER_ORIGIN.y + (i / FAUNA_ROSTER_COLUMNS) * FAUNA_ROSTER_SPACING
		herds.append({
			"id": entry[0],
			"label": "%s (%s)" % [entry[1], entry[0]],
			"x": col, "y": row, "biomass": 400.0, "huntable": true,
		})
	return _base_snapshot(_band([], 2, 5), herds)

func _snapshot_work() -> Dictionary:
	# Per-source yields annotate the worked tiles/herd on the map. The ⚠ overhunt flag is now the
	# sim-answered `overdraws` bool (it answers the crew's own floor), NOT `actual > sustainable`.
	# The DECOUPLING this proves: the PEAK-floor hunt has `actual 0.46 > sustainable 0.20` (a banked
	# whole animal cashed on this kill turn) yet `overdraws=false` → NO ⚠ (label reads +0.20, clean),
	# while the DRAWDOWN forage genuinely overdraws → `overdraws=true` → ⚠. The two flags are
	# independent of the floor MARK beside them, which is why one frame carries both spreads.
	var assignments := [
		# The FLOOR drives the yield label's trailing zone mark (♻ peak / ⇊ drawdown / ☠ strip /
		# ⬆ learning / ⊘ untouched) — two different ones here so the map read is verifiable in one
		# frame. `_assert_work_floor_marks` pins that they stay different.
		{"kind": "forage", "workers": 5, "target_x": FORAGE_A_X, "target_y": FORAGE_A_Y, "floor": WORK_PEAK_FLOOR, "actual_yield": 0.48, "sustainable_yield": 0.48, "overdraws": false},
		{"kind": "forage", "workers": 3, "target_x": WORK_CULTIVATE_X, "target_y": WORK_CULTIVATE_Y, "floor": WORK_DRAWDOWN_FLOOR, "actual_yield": 0.27, "sustainable_yield": 0.20, "overdraws": true},
		{"kind": "hunt", "workers": 4, "fauna_id": "game_deer_07", "floor": WORK_PEAK_FLOOR, "target_x": 13, "target_y": 6, "actual_yield": 0.46, "sustainable_yield": 0.20, "overdraws": false},
		# THE INEDIBLE QUARRY's label (issue #337, arc #527): a hunted wolf pack pays NO food, so every
		# food field here is honestly 0. It used to fall through to a `⇄+0.22` trade rate; with that
		# account retired and no per-turn material figure on the wire, the label reads `+0.00` — the
		# honest statement that this hunt banks no commodity a one-slot label can name. The deer label
		# beside it is the control: it still reads its food rate.
		{"kind": "hunt", "workers": 2, "fauna_id": "game_wolf_03", "floor": WORK_DRAWDOWN_FLOOR, "target_x": 11, "target_y": 4, "actual_yield": 0.0, "sustainable_yield": 0.0, "overdraws": false},
		# THE SOWN HAY FIELD's label (issue #449), the same argument one account further out: a Field
		# pays FEED and no provisions, so every food field here is honestly 0 and the label falls
		# through to `+0.40 fodder`. It is also the only rendered
		# fodder label in either preview harness — `_assert_yield_label_component` pins WHICH account
		# fills the one slot, and only a frame can say whether the chosen string FITS beside its
		# neighbours (the widest run this plate has ever drawn).
		{"kind": "forage", "workers": 2, "target_x": FODDER_FIELD_X, "target_y": FODDER_FIELD_Y, "floor": WORK_PEAK_FLOOR, "actual_yield": 0.0, "sustainable_yield": 0.0, "realized_yield": 0.0, "fodder_yield": FODDER_FIELD_RATE, "overdraws": false},
		{"kind": "warrior", "workers": 2},
	]
	# work_range 2 (forage green), scout radius 4 (azure) → three DISTINCT nested range borders in one
	# frame: green R2 innermost, azure R4, red hunt R5 outermost (the deer sits on the hunt border).
	var snap := _base_snapshot(_band(assignments, 2, 4), [_deer_herd(), _pelt_only_wolf_herd()])
	# BOTH worked forage tiles carry a FOOD SITE, which picks the marker's FACE: the worked mark is a
	# ring on the SOURCE's own marker (docs/plan_worked_source_marks.md §2.1). Since #979 a worked tile
	# with no site still gets a marker (the generic forage face, `map_offsite_farm_worked`), so the
	# sites here set which icon draws rather than whether the ring can draw at all.
	snap["food_modules"] = [
		{"x": FORAGE_A_X, "y": FORAGE_A_Y, "module": "berry_patch", "kind": "forage"},
		{"x": WORK_CULTIVATE_X, "y": WORK_CULTIVATE_Y, "module": "berry_patch", "kind": "forage"},
		# The hay Field's own site, so it wears a site face rather than the generic forage sprig.
		# `savanna_grassland` rather than the berry patch beside it — grassland is where hay comes
		# from, and it resolves to a DIFFERENT bundled sprite, so the fodder tile is identifiable in
		# the frame as something other than a third berry patch.
		{"x": FODDER_FIELD_X, "y": FODDER_FIELD_Y, "module": "savanna_grassland", "kind": "forage"},
	]
	return snap

## State A-ready fixture: the same worked band, with its sources standing one rung short of the top so
## the ⌃ mark has something to offer. The deer is fully tamed with a "pen" ceiling (→ Corral); the
## first forage tile is a tended patch on willing ground (→ Sow); the wolf pack keeps its "wild"
## ceiling, so it stays unmarked and proves the mark is selective.
## The crew on the mid-Cultivate patch in `_snapshot_work_ready`. Any positive count serves — the
## badge asks whether ANYBODY is on the rung, not how many — and it is named so the unstaffed twin
## below can be spelled as its absence rather than as a second literal zero.
const WORKED_READY_BUILDERS := 2

## Stamp the builders the sim staffed on the mid-Cultivate patch's build (`builders_staffed` /
## `builders_kitted`); a declared build states a non-zero cap whatever the crew.
func _stamp_patch_builders(snap: Dictionary, crew: int) -> void:
	for patch_variant in snap["forage_patches"]:
		var patch: Dictionary = patch_variant
		if int(patch.get("x", -1)) == WORK_CULTIVATE_X and int(patch.get("y", -1)) == WORK_CULTIVATE_Y:
			patch["builders_staffed"] = crew
			patch["builders_kitted"] = crew
			patch["builders_cap"] = WORKED_READY_BUILDERS

## **THE SAME PATCH WITH ITS BUILD CREW TAKEN OFF** — the map half of the declared-but-unstaffed
## readout. The rung is still declared and its meter still holds 42% of the job, and NOTHING is
## happening: a `🌱42%` plate in the building ink says the opposite, and at a meter of zero the same
## plate reads `🌱0%`, which is pixel-identical to a build that started this turn.
func _snapshot_work_unstaffed() -> Dictionary:
	var snap := _snapshot_work_ready()
	# The crew is what is taken off the patch's build: nobody is staffed on it.
	_stamp_patch_builders(snap, 0)
	# ⛔ **AND THE PATCH CARRIES THE WIRE'S OWN ROT VERDICT, because dropping the pool is no longer
	# enough on its own.** `BUILD_UNSTAFFED_SLIDING` — *work banked and nobody on it* — was RETIRED as
	# an inference that is wrong under pooled keeping, so at this fixture's 42% meter
	# `SourceForecast.build_is_stalled` answered `false` for BOTH frames and the two PNGs came out
	# BYTE-IDENTICAL. What is left that honestly says *nobody is holding it and it is going back the
	# way it came* is the sim's own `-3`, which is what this row now publishes. The alternative —
	# progress 0 with no builders, `BUILD_UNSTAFFED_UNSTARTED` — changes the frame's subject from a
	# build that is SLIDING to one never begun, and the pair above is about a build in flight.
	for patch_variant in snap["forage_patches"]:
		var patch: Dictionary = patch_variant
		if int(patch.get("x", -1)) == WORK_CULTIVATE_X \
				and int(patch.get("y", -1)) == WORK_CULTIVATE_Y:
			patch[SourceForecast.FORECAST_BUILD_TURNS_KEY] = SourceForecast.BUILD_TURNS_ROTS
	return snap

func _snapshot_work_ready() -> Dictionary:
	var snap := _snapshot_work()
	snap["forage_patches"] = [{
		"x": FORAGE_A_X, "y": FORAGE_A_Y,
		"ecology_phase": "thriving",
		"is_cultivated": true, "is_field": false,
		# The STANDING rung, struck from this row's own state rather than written out — see
		# `fixtures_rung.gd`. The owner is struck from it too, by the loop below. The
		# `ready_for_improvement` channel reads both (a source has to be improved-or-worked, and not
		# another faction's, before it can be offered a further rung); the ⌃ badge does not.
		"current_rung": RUNG_FX.patch_rung_key(true, false),
		"sow_site_refusal": "",
		"composition": [{"species": "wild_wheat", "display_name": "Wild Wheat",
			"share": 1.0, "can_cultivate": true, "can_sow": true}],
	}, {
		# The SECOND worked tile is mid-Cultivate — the state that used to render nothing at all, so
		# a patch you were actively building looked emptier than the untouched one beside it. Its
		# assignment's improvement is switched to `cultivate` below, which is what makes it "in progress"
		# (a meter alone is a standing rung, not work in flight).
		"x": WORK_CULTIVATE_X, "y": WORK_CULTIVATE_Y,
		"ecology_phase": "thriving",
		"is_cultivated": false, "is_field": false,
		# **STILL `plant:wild` AT 42%**, and that is the wire's own reading: a patch stands on the rung
		# it has finished, not on the one it is climbing away from.
		"current_rung": RUNG_FX.patch_rung_key(false, false),
		"cultivation_progress": 0.42,
		"sow_site_refusal": "too_dry",
		"composition": [{"species": "wild_emmer", "display_name": "Wild Emmer",
			"share": 1.0, "can_cultivate": true, "can_sow": false}],
	}]
	# **OWNERSHIP IS DERIVED, NOT DECLARED** (`_stamp_patch_owner`). Both rows above carry cultivation
	# work — one finished, one at 42% — so both come out the player's, which is what this state's
	# badges want; the point of routing them through the derivation anyway is that a row whose meters
	# are edited can never keep an owner they no longer justify.
	for patch_variant in snap["forage_patches"]:
		_stamp_patch_owner(patch_variant, HudConst.PLAYER_FACTION_ID)
	for entry_variant in snap["populations"][0]["labor_assignments"]:
		var entry: Dictionary = entry_variant
		if String(entry.get("kind", "")) == "forage" \
				and int(entry.get("target_x", -1)) == WORK_CULTIVATE_X:
			# The BUILD BADGE keys on the IMPROVEMENT axis, not the floor (issue #442): the crew holds
			# its floor while it cultivates, and the badge reads the second field.
			entry["improvement"] = "cultivate"
			entry["overdraws"] = false
	# A build is worked by its site's crew (`docs/plan_labor_at_scale.md`), so the sim states the
	# staffed count on the SOURCE row.
	_stamp_patch_builders(snap, WORKED_READY_BUILDERS)
	for herd_variant in snap["herds"]:
		var herd: Dictionary = herd_variant
		if String(herd.get("id", "")) == "game_deer_07":
			herd["domestication"] = 1.0
			herd["husbandry_ceiling"] = "pen"
			# Tamed, unpenned → `animal:pastoral`. Struck off the meters set on the two lines above, so
			# the rung and the state it is derived from move together.
			herd["current_rung"] = RUNG_FX.herd_rung_key(
				float(herd.get("domestication", 0.0)), bool(herd.get("corralled", false)))
		# **AND THE WOLF'S CEILING IS STATED, because the ABSENT one is not the one this frame
		# claims.** `SourceForecast.husbandry_ceiling` normalizes an absent field to `"pen"` — the
		# FULL ladder, so an untagged herd behaves as it did before the field existed — which made the
		# wolf offer `Tame` and wear a ⌃ of its own. The state's whole value is the CONTRAST ("a
		# chevron on every marker would prove nothing"), so the one source that must offer nothing has
		# to say so rather than rely on a default that means the opposite. Stated HERE and not on
		# `_pelt_only_wolf_herd`, so only the two frames that push knowledge move.
		elif String(herd.get("id", "")) == WOLF_HERD_ID:
			herd["husbandry_ceiling"] = "wild"
			# Untamed → `animal:wild`, the branch FLOOR. The wolf is now held dark by two independent
			# terms (its ceiling admits no rung, and nothing has been built on it); it stays because the
			# ceiling is the one a knowledge push could otherwise open.
			herd["current_rung"] = RUNG_FX.herd_rung_key(
				float(herd.get("domestication", 0.0)), bool(herd.get("corralled", false)))
	return snap

## State A-overlap fixture: the worked band, plus a herd standing ON the first worked forage tile so
## its secondary glyph is drawn over that tile's yield label (the reported failure).
func _snapshot_work_overlap() -> Dictionary:
	var snap := _snapshot_work()
	var herds: Array = snap["herds"]
	herds.append({
		"id": OVERLAP_HERD_ID,
		"label": "Wild Boar (%s)" % OVERLAP_HERD_ID,
		"x": FORAGE_A_X, "y": FORAGE_A_Y,
		"biomass": 400.0, "huntable": true,
	})
	return snap

func _snapshot_scout() -> Dictionary:
	var assignments := [
		{"kind": "scout", "workers": 5},
		{"kind": "forage", "workers": 3, "target_x": 7, "target_y": 6},
	]
	return _base_snapshot(_band(assignments, 2, 5), [_deer_herd()])

func _sites_state() -> Array:
	return [{
		"faction": 0,
		"sites": [
			{"x": 6, "y": 5, "site_id": "great_peak", "category": "landmark", "display_name": "Great Peak", "glyph": "⛰"},
			{"x": 10, "y": 7, "site_id": "verdant_basin", "category": "settle_site", "display_name": "Verdant Basin", "glyph": "⛲"},
			# On the deer-herd tile → exercises the overlap nudge (marker offset up).
			{"x": 13, "y": 6, "site_id": "sky_arch", "category": "landmark", "display_name": "Sky Arch", "glyph": "⛰"},
		],
	}]

func _snapshot_sites() -> Dictionary:
	var snap := _base_snapshot(_band([], 2, 5), [_deer_herd()])
	snap["discovered_sites"] = _sites_state()
	return snap

## A detached scouting party (docs/plan_exploration_and_sites.md §2): a cohort tagged Expedition
## flowing through the same populations[] array as a band. `awaiting` drives the pulsing idle ring.
func _expedition(entity: int, x: int, y: int, phase: String) -> Dictionary:
	return {
		"entity": entity,
		"faction": 0,
		"current_x": x,
		"current_y": y,
		"size": 6,
		"id": "Scouts",
		"is_expedition": true,
		"expedition_mission": "scout",
		"expedition_phase": phase,
		"is_traveling": phase != "awaiting",
	}

func _snapshot_expeditions() -> Dictionary:
	var snap := _base_snapshot(_band([], 2, 5), [])
	# Two expeditions alongside the resident band: one outbound, one awaiting (pulsing ring).
	snap["populations"].append(_expedition(9101, 11, 3, "outbound"))
	snap["populations"].append(_expedition(9102, 5, 9, "awaiting"))
	return snap

func _band_at(entity: int, x: int, y: int, stage: Dictionary = STAGE_NOMADIC, faction: int = 0) -> Dictionary:
	return _with_stage({
		"entity": entity,
		"faction": faction,
		"current_x": x,
		"current_y": y,
		"size": 30,
		"id": "Band %d" % entity,
		"work_range": 2,
		"watched_radius": 0,
		"labor_assignments": [],
	}, stage)

## N player bands co-located on (BAND_X, BAND_Y) → exercises the offset card stack + `×N` badge
## folded onto the banner's right end. Fans DIFFERENT stage glyphs (and DIFFERENT factions) across
## the cards so the active (top) card's faction banner shows a distinct color; only the active card
## draws a banner, so the back cards are bare dimmed glyphs behind it.
func _snapshot_stack(n: int) -> Dictionary:
	var bands: Array = []
	for i in range(n):
		var stage: Dictionary = STACK_STAGE_CYCLE[i % STACK_STAGE_CYCLE.size()]
		bands.append(_band_at(STACK_ENTITY_BASE + i, BAND_X, BAND_Y, stage, i % 3))
	return {
		"grid": {"width": GRID_W, "height": GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": _terrain_array()},
		"populations": bands,
		"herds": [],
	}

## Two riverine_delta food sites on different terrains — an open navigable river (🐟) and a dry
## alluvial-plain floodplain (🎋) — so the terrain-aware FoodIcons.for_site split reads side by side.
func _snapshot_riverine_split() -> Dictionary:
	var terrain := _terrain_array()
	terrain[RIVERINE_SITE_Y * GRID_W + RIVERINE_FISH_X] = RIVERINE_NAV_TERRAIN_ID
	terrain[RIVERINE_SITE_Y * GRID_W + RIVERINE_REED_X] = RIVERINE_LAND_TERRAIN_ID
	return {
		"grid": {"width": GRID_W, "height": GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": terrain},
		"populations": [],
		"herds": [],
		"food_modules": [
			{"x": RIVERINE_FISH_X, "y": RIVERINE_SITE_Y, "module": "riverine_delta", "kind": "forage"},
			{"x": RIVERINE_REED_X, "y": RIVERINE_SITE_Y, "module": "riverine_delta", "kind": "forage"},
		],
	}

## The FOOD-SITE SPRITE ROSTER — one site per bundled-art key on its own hex, so the whole art set is
## judged at once for swapped/clipped/fringed sprites (the food twin of `map_fauna_sprites`). One row
## per band of keys because MapView is cover-fit and rows past the fit are cropped away unseen.
## Includes the two NON-module art keys — a hunted site (`kind = game_trail` → the fauna deer) and an
## unknown module (→ the `default` sprig) — since neither is reachable from `FoodIcons.ICONS`.
const SITE_ROSTER_MODULES := [
	"coastal_littoral", "savanna_grassland", "temperate_forest", "boreal_arctic",
	"montane_highland", "wetland_swamp", "semi_arid_scrub", "coastal_upwelling",
	"mixed_woodland",
]
const SITE_ROSTER_Y := 4                  # shared row so every sprite sits at the same height
const SITE_ROSTER_X0 := 2                 # first column of the roster row
const SITE_ROSTER_STEP := 1               # one hex between sites — no tile shares a slot
const SITE_ROSTER_HUNT_MODULE := "savanna_grassland"   # a hunted site; `kind` is what picks the deer
const SITE_ROSTER_UNKNOWN_MODULE := "berry_patch"      # not in ICONS → the `default` sprig

func _snapshot_site_sprites() -> Dictionary:
	var sites: Array = []
	var x := SITE_ROSTER_X0
	for module in SITE_ROSTER_MODULES:
		sites.append({"x": x, "y": SITE_ROSTER_Y, "module": module, "kind": "forage"})
		x += SITE_ROSTER_STEP
	sites.append({"x": x, "y": SITE_ROSTER_Y, "module": SITE_ROSTER_HUNT_MODULE, "kind": "game_trail"})
	x += SITE_ROSTER_STEP
	sites.append({"x": x, "y": SITE_ROSTER_Y, "module": SITE_ROSTER_UNKNOWN_MODULE, "kind": "forage"})
	return {
		"grid": {"width": GRID_W, "height": GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": _terrain_array()},
		"populations": [],
		"herds": [],
		"food_modules": sites,
	}

## One band sharing (BAND_X, BAND_Y) with 1 herd + 1 food site + 3 wonders → 3 edge slots + `+2` chip.
func _snapshot_mixed() -> Dictionary:
	var snap := {
		"grid": {"width": GRID_W, "height": GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": _terrain_array()},
		"populations": [_band_at(BAND_ENTITY, BAND_X, BAND_Y, STAGE_VILLAGE)],
		"herds": [{"id": "game_boar_03", "label": "Wild Boar (game_boar_03)", "x": BAND_X, "y": BAND_Y, "biomass": 400.0, "huntable": true}],
		"food_modules": [{"x": BAND_X, "y": BAND_Y, "module": "berry_patch", "kind": "forage"}],
		"discovered_sites": [{
			"faction": 0,
			"sites": [
				{"x": BAND_X, "y": BAND_Y, "site_id": "peak_a", "category": "landmark", "display_name": "Peak A", "glyph": "⛰"},
				{"x": BAND_X, "y": BAND_Y, "site_id": "spring_b", "category": "settle_site", "display_name": "Spring B", "glyph": "⛲"},
				{"x": BAND_X, "y": BAND_Y, "site_id": "grove_c", "category": "landmark", "display_name": "Grove C", "glyph": "🌋"},
			],
		}],
	}
	return snap

## The crowded hex again, with its herd and its food site both WORKED and both pushed past the visible
## marker cap by the three wonders. The herd is fully tamed on a "pen" ceiling, so one of the two
## hidden sources is also READY — which is what makes the chip's `⌃` mark mean something here.
func _snapshot_mixed_worked() -> Dictionary:
	var snap := _snapshot_mixed()
	var herds: Array = snap["herds"]
	var herd: Dictionary = herds[0]
	herd["domestication"] = 1.0
	herd["husbandry_ceiling"] = "pen"
	# Tamed, unpenned → `animal:pastoral`, struck off the meter above: this is the READY half of the
	# chip's `⌃`, and a row stating no rung at all would read as a herd nothing has been built on.
	RUNG_FX.stamp_herd(herd)
	snap["populations"] = [_band([
		{"kind": "forage", "workers": 3, "target_x": BAND_X, "target_y": BAND_Y, "floor": WORK_PEAK_FLOOR,
			"actual_yield": 0.31, "sustainable_yield": 0.31, "overdraws": false},
		{"kind": "hunt", "workers": 2, "fauna_id": String(herd.get("id", "")), "floor": WORK_PEAK_FLOOR,
			"target_x": BAND_X, "target_y": BAND_Y,
			"actual_yield": 0.22, "sustainable_yield": 0.22, "overdraws": false},
	], 2, 0)]
	snap["forage_patches"] = [{
		"x": BAND_X, "y": BAND_Y,
		"ecology_phase": "thriving", "is_cultivated": false, "is_field": false,
		"current_rung": RUNG_FX.patch_rung_key(false, false),
		"sow_site_refusal": "too_dry",
		"composition": [{"species": "wild_wheat", "display_name": "Wild Wheat",
			"share": 1.0, "can_cultivate": true, "can_sow": true}],
	}]
	return snap

## Four separate bands on adjacent hexes → the ⛺ / 🛖 / 🏘️ glyph tokens side by side for a direct
## progression read, each over its faction-colored nameplate banner. Bands are assigned DIFFERENT
## factions (blue / orange / green / orange) so distinct banner colors read at a glance. The fourth
## band is empty-stage → exercises the neutral non-circular fallback marker (with a banner, no disc).
func _snapshot_stages_row() -> Dictionary:
	return {
		"grid": {"width": GRID_W, "height": GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": _terrain_array()},
		"populations": [
			_band_at(STACK_ENTITY_BASE, BAND_X - 3, BAND_Y, STAGE_NOMADIC, 0),
			_band_at(STACK_ENTITY_BASE + 1, BAND_X - 1, BAND_Y, STAGE_CAMP, 1),
			_band_at(STACK_ENTITY_BASE + 2, BAND_X + 1, BAND_Y, STAGE_VILLAGE, 2),
			_band_at(STACK_ENTITY_BASE + 3, BAND_X + 3, BAND_Y, STAGE_NONE, 1),
		],
		"herds": [],
	}

## ---- THE BAND NAME PILLS (fixed-screen-size nameplates) ----------------------------------------
## Names from the sim's pool (band_names.json), chosen at both ENDS of its 6–15-character range: a
## pill that fits "Lowfen" says nothing about the one that has to hold "Shepherd's Fold", and the
## long one is what the overlap cull is dimensioned against.
const NAME_PILL_SHORT_NAME := "Lowfen"            # 6 chars — the pool's shortest
const NAME_PILL_LONG_NAME := "Shepherd's Fold"    # 15 chars — the pool's longest
const NAME_PILL_MID_NAME := "Ashfell"
const NAME_PILL_STACK_NAME := "Thornhollow"       # the co-located stack, so `name + ×N` reads as one
## The showcase row: three separate bands five columns apart (clear of each other's pills at this
## zoom) plus a four-band stack on the row below.
const NAME_PILL_ROW_Y := 3
const NAME_PILL_COLS := [2, 7, 12]
const NAME_PILL_NAMES := [NAME_PILL_SHORT_NAME, NAME_PILL_LONG_NAME, NAME_PILL_MID_NAME]
const NAME_PILL_STACK_X := 7
const NAME_PILL_STACK_Y := 8
const NAME_PILL_STACK_COUNT := 4                  # > BAND_STACK_MAX_CARDS, so the `×4` folds on
const NAME_PILL_ENTITY_BASE := 9500

## The palette frame's roster: a dozen peoples spread far enough apart that every pill survives the
## label cull, each named for the id it is drawn from so the frame says which colour belongs to whom.
const PALETTE_ROWS := [1, 4, 7, 10]
const PALETTE_COLS := [2, 7, 12]
const PALETTE_FACTION_COUNT := 12          # PALETTE_ROWS.size() * PALETTE_COLS.size()
const PALETTE_ENTITY_BASE := 9700
const PALETTE_NAME_FORMAT := "People %d"
## How far past the shipped roster the palette is asserted. The roomiest offered grid seats 17 rivals
## plus the player (ids 0..17), and a preset with more land than the shipped ones would seat more —
## the ceiling is a hex-packing count over a map's LAND, not a fixed number — so the walk runs well
## past it rather than pinning to a figure that moves with a preset. Asserted over, not rendered:
## thirty pills would not fit in a frame, and the claim is about the palette, not the layout.
const PALETTE_MAX_FACTION_ID := 31
## Successive ids must be at least this far apart on the hue wheel. A golden-angle rotation puts them
## ~0.29 of a turn apart; this is the floor that catches a rotation replaced by something denser.
const PALETTE_MIN_NEIGHBOUR_HUE_GAP := 0.15


func _snapshot_faction_palette() -> Dictionary:
	var bands: Array = []
	var index := 0
	for row in PALETTE_ROWS:
		for col in PALETTE_COLS:
			var band := _band_at(PALETTE_ENTITY_BASE + index, col, row, STAGE_NOMADIC, index)
			band["name"] = PALETTE_NAME_FORMAT % index
			bands.append(band)
			index += 1
	return {
		"grid": {"width": GRID_W, "height": GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": _terrain_array()},
		"populations": bands,
		"herds": [],
	}


func _snapshot_band_names() -> Dictionary:
	var bands: Array = []
	for i in range(NAME_PILL_COLS.size()):
		var band := _band_at(NAME_PILL_ENTITY_BASE + i, NAME_PILL_COLS[i], NAME_PILL_ROW_Y,
			STACK_STAGE_CYCLE[i % STACK_STAGE_CYCLE.size()], i % 3)
		band["name"] = NAME_PILL_NAMES[i]
		bands.append(band)
	for j in range(NAME_PILL_STACK_COUNT):
		var card := _band_at(NAME_PILL_ENTITY_BASE + NAME_PILL_COLS.size() + j,
			NAME_PILL_STACK_X, NAME_PILL_STACK_Y, STAGE_VILLAGE, 2)
		card["name"] = NAME_PILL_STACK_NAME
		bands.append(card)
	return {
		"grid": {"width": GRID_W, "height": GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": _terrain_array()},
		"populations": bands,
		"herds": [],
	}

## ---- THE OVERLAP CULL --------------------------------------------------------------------------
## Two long-named bands on ADJACENT columns of the same row. In odd-r offset that is `SQRT3 × radius`
## apart with identical `y`, and a 15-character pill is wider than that at this zoom — so the two
## rects genuinely intersect and exactly one label can be placed.
##
## **THE SELECTED BAND IS DELIBERATELY SECOND IN SNAPSHOT ORDER.** Placement otherwise runs in
## snapshot order, so without the selected-first priority the WEST band would win and this frame
## would pass on a renderer that has no priority rule at all.
## The cull grid, and **it is sized by MEASUREMENT for two jobs at once**. First, it has to crowd at
## all: the 16x12 grid this harness uses elsewhere fits at radius 83, which puts `SQRT3 x 83 = 144 px`
## between neighbours — wider than the 119 px a 15-character pill inks, so nothing collides there and
## the state would have proved nothing. Second, two columns out has to land in the END-CAP BAND's
## blind window (see it below), which pins the fitted radius near 31.7 rather than anywhere merely
## "close". The premise assertion states the radius and spacing it got.
const NAME_PILL_CULL_GRID_W := 35
const NAME_PILL_CULL_GRID_H := 32
const NAME_PILL_CULL_WEST_ENTITY := 9520
const NAME_PILL_CULL_EAST_ENTITY := 9521
const NAME_PILL_CULL_WEST_TILE := Vector2i(NAME_PILL_CULL_GRID_W / 2 - 1, NAME_PILL_CULL_GRID_H / 2)
const NAME_PILL_CULL_EAST_TILE := Vector2i(NAME_PILL_CULL_GRID_W / 2, NAME_PILL_CULL_GRID_H / 2)

## ⛔ **THE END-CAP BAND — a third band placed where only the plate's ROUND CAPS overlap.** A pill
## plate is a body rect plus a circle of the plate's half-HEIGHT centred on each end, so it reaches
## one cap radius further left and right than the body it is measured from. A cull measuring only the
## body clears every pair whose BODIES miss, which leaves a window two cap radii wide where two
## plates visibly overlap and both labels are drawn anyway.
##
## **THE ADJACENT BAND CANNOT CATCH THAT, AND THE SPACING IS TUNED SO THIS ONE CAN.** Measured on this
## frame at font 11: a "Shepherd's Fold" plate inks **119.4 px** and its body is **98.0 px**, so the
## blind window is the 21.4 px between them. `NAME_PILL_CULL_GRID_*` is sized to put the fitted radius
## at ~31.7 (hex spacing ~54.9 px), which lands two columns out at **109.7 px** — 11.7 px clear of the
## body threshold and 9.7 px inside the inked one, i.e. near the middle of the window rather than at
## either lip. The band one column out (~54.9 px) is culled either way and proves nothing about caps.
##
## **IT SITS ON THE SAME SIDE AS THE ADJACENT BAND, AND THAT IS WHAT KEEPS THE THREE CLAIMS APART.**
## Two columns EAST it would be 164.7 px from the west band — clear of it — so losing the
## selected-first priority rule would leave it legitimately drawable and fail the end-cap assertion
## for a reason that has nothing to do with end caps. Two columns WEST it is one column from the west
## band, so it is culled whichever of the two wins. Sabotaging the cap term then fails only the count
## and this assertion; sabotaging the priority rule fails only the "kept is the selected band" one.
const NAME_PILL_CULL_CAP_ENTITY := 9522
const NAME_PILL_CULL_CAP_COLS := 2
const NAME_PILL_CULL_CAP_TILE := Vector2i(NAME_PILL_CULL_GRID_W / 2 - NAME_PILL_CULL_CAP_COLS,
	NAME_PILL_CULL_GRID_H / 2)

func _snapshot_band_names_crowded() -> Dictionary:
	var west := _band_at(NAME_PILL_CULL_WEST_ENTITY, NAME_PILL_CULL_WEST_TILE.x,
		NAME_PILL_CULL_WEST_TILE.y, STAGE_CAMP, 1)
	west["name"] = NAME_PILL_LONG_NAME
	var east := _band_at(NAME_PILL_CULL_EAST_ENTITY, NAME_PILL_CULL_EAST_TILE.x,
		NAME_PILL_CULL_EAST_TILE.y, STAGE_VILLAGE, 0)
	east["name"] = NAME_PILL_LONG_NAME
	var cap := _band_at(NAME_PILL_CULL_CAP_ENTITY, NAME_PILL_CULL_CAP_TILE.x,
		NAME_PILL_CULL_CAP_TILE.y, STAGE_CAMP, 2)
	cap["name"] = NAME_PILL_LONG_NAME
	var terrain: Array = []
	terrain.resize(NAME_PILL_CULL_GRID_W * NAME_PILL_CULL_GRID_H)
	terrain.fill(TERRAIN_ID)
	return {
		"grid": {"width": NAME_PILL_CULL_GRID_W, "height": NAME_PILL_CULL_GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": terrain},
		# West FIRST — the priority rule is what puts east's label down instead of it.
		"populations": [west, east, cap],
		"herds": [],
	}

## ---- THE LOD GATE, BOTH SIDES ------------------------------------------------------------------
## ⛔ **THE TWO GRIDS STRADDLE `BAND_NAME_PILL_MIN_RADIUS` BY A HAIR**, for the reason spelled out at
## `MARK_GATE_ABOVE_GRID_W`: an absence is only worth asserting where a PRESENCE would have been
## visible. Just below the gate the scaled faction BAR is plainly drawn under the same token, so the
## pill's absence there is a real observation about which form the nameplate took — not a claim about
## a zoom at which nothing would have shown. Sized by MEASURING the cover fit (the premise assertions
## print what they got), not by arithmetic off the window.
const NAME_PILL_GATE_ABOVE_GRID_W := 45
const NAME_PILL_GATE_ABOVE_GRID_H := 41
const NAME_PILL_GATE_BELOW_GRID_W := 47
const NAME_PILL_GATE_BELOW_GRID_H := 43
## The BAR's OWN window, in hex radii from the token centre — deliberately BELOW the glyph rather
## than a box around it. The token box spans ±`BAND_TOKEN_RADIUS_FACTOR` (0.34) of the hex radius and
## the bar hangs from ~0.40 to ~0.57 under the centre, so this window holds the whole bar and none of
## the sprite. Narrow horizontally too: the bar is 2.4 token radii wide, and a wider box would let a
## NEIGHBOUR's nameplate answer for this one.
const NAME_PILL_BAR_PROBE_TOP := 0.36
const NAME_PILL_BAR_PROBE_BOTTOM := 0.85
const NAME_PILL_BAR_PROBE_HALF_W := 0.6
## The gate band's faction — ORANGE, and picked for that: the below-gate frame proves the scaled bar
## is what the nameplate is at that zoom, and orange is what the probe below can see.
const NAME_PILL_GATE_FACTION := 1
## ⛔ **TWO PROBES FOR THIS ONE CLAIM WERE WRONG BEFORE THIS NUMBER WAS TRUSTWORTHY.**
##
## **An exact-colour probe cannot see the bar.** Just under the gate it is ~19×4 viewport px and the
## frame is resampled on its way to the framebuffer, so no pixel reaches the flat faction colour:
## measured, the closest was **0.26** away from it while bare terrain got to **0.40**. No threshold
## separates those. The discriminating property is REDNESS, as it is for the ⚠
## (`WARNING_INK_RED_MARGIN`).
##
## **And the redness probe that replaced it was reading the VILLAGE SPRITE.** Its box was centred on
## the hex, `_snapshot_band_name_gate` built its band with `STAGE_VILLAGE`, and `village.png`'s red
## roofs put **7908 pixels** over the old 0.24 margin with a peak of 0.490 — so the assertion passed
## on the token alone and **survived deleting `_draw_band_banner`**. The "~0.41" that margin was
## calibrated against was the roof, not the bar; the bar's arithmetic ceiling is only 0.33
## (faction 1 is `Color(0.95, 0.62, 0.2)`) and it never gets near that once blended.
##
## Two changes make the claim real, and both were needed. The fixtures took `STAGE_NOMADIC`, whose
## sprite peaks at 0.212 redness with **zero** pixels over 0.24; and the probe moved off the hex
## centre into the bar's own window BELOW the glyph (`NAME_PILL_BAR_PROBE_*`), so no stage art can
## answer for the bar again. **Re-measured in that window on that fixture: the bar peaks at 0.180 and
## the bare terrain under a bannerless token at 0.063.** This margin splits those two down the middle
## rather than sitting a hair off either.
const FACTION_BAR_INK_RED_MARGIN := 0.12

## One named band at the middle of whatever grid it is asked for — the gate frames want a single
## unambiguous subject, not a row the cull could also be acting on.
##
## **`STAGE_NOMADIC`, AND THE STAGE IS PART OF THE TEST.** The below-gate frame asks a redness probe
## whether the faction BAR inked anything, and `village.png`'s red roofs answered for it (see
## `FACTION_BAR_INK_RED_MARGIN`). The tent has zero pixels over any margin this probe could use —
## the same property that makes the pre-existing ⚠ probe sound.
func _snapshot_band_name_gate(width: int, height: int) -> Dictionary:
	var terrain: Array = []
	terrain.resize(width * height)
	terrain.fill(TERRAIN_ID)
	var band := _band_at(NAME_PILL_ENTITY_BASE, width / 2, height / 2, STAGE_NOMADIC, NAME_PILL_GATE_FACTION)
	band["name"] = NAME_PILL_LONG_NAME
	return {
		"grid": {"width": width, "height": height, "wrap_horizontal": false},
		"overlays": {"terrain": terrain},
		"populations": [band],
		"herds": [],
	}

## A single herd alone on the band's hex → selecting that hex must show only the outline, no ring.
func _snapshot_herd_on_tile() -> Dictionary:
	return {
		"grid": {"width": GRID_W, "height": GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": _terrain_array()},
		"populations": [],
		"herds": [{"id": HERD_ON_TILE_ID, "label": "Wild Boar (game_boar_03)", "x": BAND_X, "y": BAND_Y, "biomass": 400.0, "huntable": true}],
	}

## Large grid so fitted hexes are tiny (< ICON_MIN_DETAIL_RADIUS): bands + secondaries present, but
## only the primary tokens should draw (secondary icons + chips suppressed by LOD).
## The worked band (forage tile + hunted deer, both carrying yields) parked mid-grid on a grid of the
## caller's choosing — the two ENDS of the zoom rail want the same subject at opposite scales. The
## LOD state passes YIELD_FAR_GRID (fitted hexes go tiny, so the yield labels must suppress); the
## max-zoom state passes MAX_ZOOM_GRID (the cap makes them large, so the labels must still read).
## The band sits at `_work_grid_center`, its worked forage tile one hex east and the deer two.
func _snapshot_work_on_grid(w: int, h: int) -> Dictionary:
	var terrain: Array = []
	terrain.resize(w * h)
	terrain.fill(TERRAIN_ID)
	var center := _work_grid_center(w, h)
	var cx := center.x
	var cy := center.y
	var assignments := [
		# Two DIFFERENT floors again, for the same reason the flat-grid fixture carries them: the
		# far-zoom end of the rail must SUPPRESS both marks and the max-zoom end must draw both large.
		{"kind": "forage", "workers": 5, "target_x": cx + 1, "target_y": cy, "floor": WORK_DRAWDOWN_FLOOR, "actual_yield": 0.48, "sustainable_yield": 0.48, "overdraws": false},
		{"kind": "hunt", "workers": 4, "fauna_id": "game_deer_07", "floor": WORK_PEAK_FLOOR, "target_x": cx + 2, "target_y": cy, "actual_yield": 0.46, "sustainable_yield": 0.20, "overdraws": false},
	]
	var band := _with_stage({
		"entity": BAND_ENTITY, "faction": 0, "current_x": cx, "current_y": cy, "size": 30,
		"id": "Band 1", "work_range": 2, "watched_radius": 5, "labor_assignments": assignments,
	}, STAGE_NOMADIC)
	return {
		"grid": {"width": w, "height": h, "wrap_horizontal": false},
		"overlays": {"terrain": terrain},
		"populations": [band],
		"herds": [{"id": "game_deer_07", "label": "Red Deer (game_deer_07)", "x": cx + 2, "y": cy, "biomass": 800.0, "huntable": true}],
	}

## Where _snapshot_work_on_grid parks the band. Shared with the max-zoom state, which has to CENTRE
## the view on that hex: at MAX_ZOOM_FACTOR the viewport holds only a handful of hexes, so an
## unpanned frame is an arbitrary corner of the map with none of the subject in it.
func _work_grid_center(w: int, h: int) -> Vector2i:
	return Vector2i(w / 2, h / 2)

func _snapshot_far_zoom() -> Dictionary:
	var terrain: Array = []
	terrain.resize(FAR_GRID_W * FAR_GRID_H)
	terrain.fill(TERRAIN_ID)
	var cx := FAR_GRID_W / 2
	var cy := FAR_GRID_H / 2
	return {
		"grid": {"width": FAR_GRID_W, "height": FAR_GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": terrain},
		"populations": [
			_band_at(BAND_ENTITY, cx, cy),
			_band_at(STACK_ENTITY_BASE, cx + 3, cy + 2),
		],
		"herds": [{"id": "game_deer_09", "label": "Red Deer (game_deer_09)", "x": cx + 1, "y": cy, "biomass": 600.0, "huntable": true}],
		"food_modules": [{"x": cx - 1, "y": cy + 1, "module": "berry_patch", "kind": "forage"}],
	}

## Two huntable, visible herds, one near the band and one far.
func _snapshot_two_herds() -> Dictionary:
	return _base_snapshot(_band([], 2, 5), [
		{"id": "game_deer_79", "label": "Roe Deer (game_deer_79)",
			"x": BAND_X + HERD_NEAR_OFFSET, "y": BAND_Y, "biomass": 500.0, "huntable": true},
		{"id": "game_boar_04", "label": "Wild Boar (game_boar_04)",
			"x": BAND_X + HERD_FAR_OFFSET, "y": BAND_Y, "biomass": 800.0, "huntable": true},
	])

## One party per mission for the marker-art frame: scout, trade and station.
func _snapshot_expedition_art() -> Dictionary:
	var snap := _base_snapshot(_band([], 2, 5), [_deer_herd()])
	snap["populations"].append(_expedition(9211, 11, 3, "outbound"))
	var trade := _expedition(9213, 10, 8, "awaiting")
	trade["expedition_mission"] = HudExpeditionVocab.EXPEDITION_MISSION_TRADE
	snap["populations"].append(trade)
	# A stationed party (issue #774): its own `expeditions/station.png` in the disc.
	var station := _expedition(9214, 8, 2, "stationed")
	station["expedition_mission"] = HudExpeditionVocab.EXPEDITION_MISSION_STATION
	snap["populations"].append(station)
	# An envoy party: its own `expeditions/envoy.png` in the disc, where it wore the scout's art before.
	var envoy := _expedition(9215, 12, 6, "outbound")
	envoy["expedition_mission"] = HudExpeditionVocab.EXPEDITION_MISSION_ENVOY
	snap["populations"].append(envoy)
	return snap

## A selected band in transit: carries `is_traveling` + a `travel_target` a few hexes SE of its
## tile, so the destination reticle + line draw on a non-wrapping map.
func _snapshot_travel_band() -> Dictionary:
	var band := _band([{"kind": "warrior", "workers": 2}], 2, 0)
	band["is_traveling"] = true
	band["travel_target_x"] = 13
	band["travel_target_y"] = 6
	return _base_snapshot(band, [])

## MIGRATION MODE: the player band follows a mammoth herd camped on its own tile (next waypoint a hex
## east); a second player band works a herd that is NOT followed, so the badge and the ring each have a
## control. `followed` turns the first band's flag off for the negative.
const FOLLOW_HERD_ID := "game_mammoth_fm"
const FOLLOW_OTHER_HERD_ID := "game_deer_07"
const FOLLOW_OTHER_BAND_ENTITY := 7102
## Herd Lore (#799): the followed mammoth herd's next seasonal ground, a few hexes off its tile.
const FOLLOW_GROUND_DX := 4
const FOLLOW_GROUND_DY := 2
func _snapshot_follow(followed: bool = true, with_ground: bool = false) -> Dictionary:
	var band := _band([{"kind": "hunt", "workers": 2, "fauna_id": FOLLOW_HERD_ID,
		"target_x": BAND_X, "target_y": BAND_Y, "move_with_herd": followed}], 2, 0)
	var other := _band_at(FOLLOW_OTHER_BAND_ENTITY, BAND_X + 3, BAND_Y + 2)
	other["labor_assignments"] = [{"kind": "hunt", "workers": 2, "fauna_id": FOLLOW_OTHER_HERD_ID,
		"target_x": 13, "target_y": 6, "move_with_herd": false}]
	var herd := {"id": FOLLOW_HERD_ID, "label": "Woolly Mammoth (%s)" % FOLLOW_HERD_ID,
		"x": BAND_X, "y": BAND_Y, "next_x": BAND_X + 1, "next_y": BAND_Y,
		"biomass": 4000.0, "huntable": true, "size_class": "migratory"}
	if with_ground:
		herd["next_ground_x"] = BAND_X + FOLLOW_GROUND_DX
		herd["next_ground_y"] = BAND_Y + FOLLOW_GROUND_DY
	var snap := _base_snapshot(band, [herd, _deer_herd()])
	snap["populations"].append(other)
	return snap

## Seam-crossing destination on a horizontally-wrapping map: band near the LEFT edge, target near the
## RIGHT edge. The short wrapped path runs left across the seam, so the line must head left.
func _snapshot_travel_seam() -> Dictionary:
	var band := _band_at(BAND_ENTITY, TRAVEL_SEAM_BAND_X, BAND_Y)
	band["is_traveling"] = true
	band["travel_target_x"] = TRAVEL_SEAM_TARGET_X
	band["travel_target_y"] = BAND_Y
	return {
		"grid": {"width": GRID_W, "height": GRID_H, "wrap_horizontal": true},
		"overlays": {"terrain": _terrain_array()},
		"populations": [band],
		"herds": [],
	}

## A selected scouting expedition in transit → the same destination reticle + line (unit-agnostic).
func _snapshot_travel_expedition() -> Dictionary:
	var snap := _base_snapshot(_band([], 2, 0), [])
	var party := _expedition(TRAVEL_EXPEDITION_ENTITY, 5, 9, "outbound")
	party["travel_target_x"] = 11
	party["travel_target_y"] = 3
	snap["populations"].append(party)
	return snap

## Four vertical biome bands across the 16×12 grid (see BIOME_BAND_IDS): cols 0–3 desert, 4–7
## prairie, 8–11 woodland, 12–15 ocean — plus an ocean bay carved into the upper cols 8+ so the ocean
## also borders the prairie band (see BIOME_BAY_*). Straight band edges — the point is the coast/seam look.
func _biome_band_terrain() -> Array:
	var arr: Array = []
	arr.resize(GRID_W * GRID_H)
	for y in range(GRID_H):
		for x in range(GRID_W):
			var band: int = mini(x / BIOME_BAND_COLS, BIOME_BAND_IDS.size() - 1)
			var tid: int = BIOME_BAND_IDS[band]
			if y < BIOME_BAY_ROWS and x >= BIOME_BAY_COL_MIN:
				tid = BIOME_OCEAN_ID  # bay → prairie↔ocean (grassy) coast in the upper rows
			arr[y * GRID_W + x] = tid
	return arr

## The same four biome bands as _biome_band_terrain, but on the LARGE far-zoom grid (no bay — the point
## is forest-vs-prairie readability at far zoom, not the coast). Bands split FAR_GRID_W evenly.
func _snapshot_biomes_far() -> Dictionary:
	var band_cols: int = FAR_GRID_W / BIOME_BAND_IDS.size()
	var arr: Array = []
	arr.resize(FAR_GRID_W * FAR_GRID_H)
	for y in range(FAR_GRID_H):
		for x in range(FAR_GRID_W):
			var band: int = mini(x / band_cols, BIOME_BAND_IDS.size() - 1)
			arr[y * FAR_GRID_W + x] = BIOME_BAND_IDS[band]
	return {
		"grid": {"width": FAR_GRID_W, "height": FAR_GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": arr},
		"populations": [],
		"herds": [],
	}

## Terrain-only snapshot for the multi-biome baseline: no bands/herds/sites, fog off.
func _snapshot_biomes() -> Dictionary:
	return {
		"grid": {"width": GRID_W, "height": GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": _biome_band_terrain()},
		"populations": [],
		"herds": [],
	}

## Terrain-only repetition repro: left REPEAT_PRAIRIE_COLS columns prairie (flat), the rest alpine (rugged,
## detailed) — a large alpine field to expose (and, post-fix, confirm the absence of) the per-hex grid.
func _snapshot_repetition() -> Dictionary:
	var arr: Array = []
	arr.resize(GRID_W * GRID_H)
	for y in range(GRID_H):
		for x in range(GRID_W):
			arr[y * GRID_W + x] = REPEAT_PRAIRIE_ID if x < REPEAT_PRAIRIE_COLS else REPEAT_ALPINE_ID
	return {
		"grid": {"width": GRID_W, "height": GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": arr},
		"populations": [],
		"herds": [],
	}

## Terrain-only single-biome swatch: left `prairie_cols` columns prairie (SWATCH_PRAIRIE_ID, flat), the
## rest a large field of SWATCH_BIOME_ID — a reusable one-biome AI-texture check (own tiling + the
## flat↔flat blend + cohesion against the accepted prairie). Sized to the passed grid so the same builder
## serves both the normal and far-zoom frames.
func _snapshot_swatch(grid_w: int, grid_h: int, prairie_cols: int) -> Dictionary:
	var arr: Array = []
	arr.resize(grid_w * grid_h)
	for y in range(grid_h):
		for x in range(grid_w):
			arr[y * grid_w + x] = SWATCH_PRAIRIE_ID if x < prairie_cols else SWATCH_BIOME_ID
	return {
		"grid": {"width": grid_w, "height": grid_h, "wrap_horizontal": false},
		"overlays": {"terrain": arr},
		"populations": [],
		"herds": [],
	}

## Terrain-only cohesion field: the five accepted biomes (COHESION_BIOME_IDS) as equal vertical bands
## across the passed grid, left→right. All `flat`, so every adjacent seam flat↔flat dither-blends. Sized
## to the passed grid so the same builder serves both the normal and far-zoom frames.
func _snapshot_cohesion(grid_w: int, grid_h: int) -> Dictionary:
	var band_cols: int = grid_w / COHESION_BIOME_IDS.size()
	var arr: Array = []
	arr.resize(grid_w * grid_h)
	for y in range(grid_h):
		for x in range(grid_w):
			var band: int = mini(x / band_cols, COHESION_BIOME_IDS.size() - 1)
			arr[y * grid_w + x] = COHESION_BIOME_IDS[band]
	return {
		"grid": {"width": grid_w, "height": grid_h, "wrap_horizontal": false},
		"overlays": {"terrain": arr},
		"populations": [],
		"herds": [],
	}

## The staircase row for column `x`: hexes with y < f(x) are the river's NORTH bank (the region whose
## boundary IS the river). Each step of the staircase is a corner turn in the edge chain.
func _river_bank_row(x: int, gw: int, gh: int, nav_start: int) -> int:
	var idx: int = int(float(x) * RIVER_PATTERN.size() / float(maxi(nav_start, 1)))
	idx = clampi(idx, 0, RIVER_PATTERN.size() - 1)
	var wander: int = maxi(1, gh / RIVER_WANDER_BASE_H)  # scale the staircase to taller (far-zoom) grids
	return clampi(int(gh * RIVER_BASE_ROW_FRAC) + int(RIVER_PATTERN[idx]) * wander, 1, gh - 2)

## Odd-r neighbour of (x, y) in sim direction `dir`; Vector2i(-1, -1) when the step leaves the map.
func _river_neighbor(x: int, y: int, dir: int, gw: int, gh: int) -> Vector2i:
	var off: Array = RIVER_DIR_OFFSETS[dir]
	var nx: int = x + int(off[1] if (y % 2) == 1 else off[0])
	var ny: int = y + int(off[2])
	if nx < 0 or nx >= gw or ny < 0 or ny >= gh:
		return Vector2i(-1, -1)
	return Vector2i(nx, ny)

## How many of `cell`'s six neighbours are already NavigableRiver — i.e. how many trunk ARMS a navigable
## hex placed there would grow (the shader's arm rule, minus the water/delta cases, which the branch's
## inland placement cannot hit).
func _river_navigable_neighbors(terrain: Array, cell: Vector2i, gw: int, gh: int) -> int:
	var n := 0
	for dir in range(RIVER_CORNERS):
		var nb := _river_neighbor(cell.x, cell.y, dir, gw, gh)
		if nb.x >= 0 and int(terrain[nb.y * gw + nb.x]) == RIVER_NAVIGABLE_ID:
			n += 1
	return n

## Stamp river class `cls` on edge (x, y, dir) — on BOTH flanking hexes (the neighbour carries the
## opposite direction, (dir + 3) % 6), exactly as the sim does, so each hex can answer locally.
func _river_set_edge(masks: Dictionary, x: int, y: int, dir: int, nb: Vector2i, cls: int) -> void:
	var here := Vector2i(x, y)
	masks[here] = (int(masks.get(here, 0)) & ~(3 << (2 * dir))) | (cls << (2 * dir))
	var back: int = (dir + 3) % 6
	masks[nb] = (int(masks.get(nb, 0)) & ~(3 << (2 * back))) | (cls << (2 * back))

## Hang the standard 3-edge MINOR tributary off navigable hex `h`, handing over at h's BOTTOM vertex
## (RIVER_TRIB_TERMINUS_CORNER): the edges (h, SW), (h's W neighbour, SE) and (h's SW neighbour, W), each
## consecutive pair sharing a corner, so the chain is contiguous on either row parity. Sets the inflow bit on
## `h` — ORed, because a hex may be fed by more than one tributary (the trunk head is fed by two). Used for
## BOTH the head's Minor tributary and the MID-CHAIN junction: the sim's river_inflow no longer says anything
## about where in the chain a hex sits, so the fixture builds the two cases from one construction.
## Returns false (touching nothing) if the tributary's own hexes are off-map or are not plain land — running
## river edges over the trunk or the sea would be a lie about the geometry the shader is being judged on.
func _river_attach_minor_tributary(masks: Dictionary, inflow: Dictionary, terrain: Array, h: Vector2i,
		gw: int, gh: int) -> bool:
	var h_w := _river_neighbor(h.x, h.y, RIVER_DIR_W, gw, gh)
	var h_sw := _river_neighbor(h.x, h.y, RIVER_DIR_SW, gw, gh)
	if h_w.x < 0 or h_sw.x < 0:
		return false
	if int(terrain[h_w.y * gw + h_w.x]) != RIVER_LAND_ID:
		return false
	if int(terrain[h_sw.y * gw + h_sw.x]) != RIVER_LAND_ID:
		return false
	_river_set_edge(masks, h.x, h.y, RIVER_DIR_SW, h_sw, RIVER_CLASS_MINOR)
	_river_set_edge(masks, h_w.x, h_w.y, RIVER_DIR_SE, h_sw, RIVER_CLASS_MINOR)
	var trib_up := _river_neighbor(h_sw.x, h_sw.y, RIVER_DIR_W, gw, gh)
	if trib_up.x >= 0 and int(terrain[trib_up.y * gw + trib_up.x]) == RIVER_LAND_ID:
		_river_set_edge(masks, h_sw.x, h_sw.y, RIVER_DIR_W, trib_up, RIVER_CLASS_MINOR)
	inflow[h] = int(inflow.get(h, 0)) \
		| (RIVER_CLASS_MINOR << (RIVER_CLASS_BITS * RIVER_TRIB_TERMINUS_CORNER))
	return true

## Set the channel-EXIT bit for odd-r direction `dir` on `hex` — the fixture's stand-in for the sim's
## `river_channel`. OR-ed, never overwritten: a hex mid-chain carries both its upstream and its downstream
## side, and a confluence carries the union of the chains through it.
func _river_set_channel(channel: Dictionary, hex: Vector2i, dir: int) -> void:
	channel[hex] = int(channel.get(hex, 0)) | (RIVER_CHANNEL_EXIT_BIT << dir)

## Link two CONSECUTIVE navigable hexes: both name the side they share (a → b and b → a), exactly as the
## sim does. The chain is a path, so this is the only way an interior hex ever gets an exit.
func _river_link_channel(channel: Dictionary, a: Vector2i, b: Vector2i, gw: int, gh: int) -> void:
	for dir in range(RIVER_CORNERS):
		if _river_neighbor(a.x, a.y, dir, gw, gh) == b:
			_river_set_channel(channel, a, dir)
			_river_set_channel(channel, b, (dir + RIVER_CORNERS / 2) % RIVER_CORNERS)
			return
	push_warning("map_preview: river chain hexes %s and %s are not neighbours — channel link skipped" % [a, b])

## The chain's MOUTH exit: its final hex must ALSO exit toward the water it drains into, or the drawn river
## stops one hex short of the sea. Mirrors the sim (hydrology.rs): the first direction that is not the way
## back upstream and whose neighbour is open water or the river's own delta. Deliberately NOT mirrored back
## — that water carries no channel of its own, so this is the mask's one asymmetric bit.
func _river_mouth_channel(channel: Dictionary, terrain: Array, last: Vector2i, upstream: Vector2i,
		gw: int, gh: int) -> void:
	for dir in range(RIVER_CORNERS):
		var nb := _river_neighbor(last.x, last.y, dir, gw, gh)
		if nb.x < 0 or nb == upstream:
			continue
		var tid: int = int(terrain[nb.y * gw + nb.x])
		if tid == RIVER_DELTA_ID or tid == RIVER_OCEAN_ID or tid == RIVER_LAKE_ID:
			_river_set_channel(channel, last, dir)
			return

## One tile dict per hex carrying ANY of the three river masks — shaped exactly like the native decoder's
## tile_to_dict: river_edges by SIDE (2 bits), river_inflow by CORNER (2 bits), river_channel by SIDE
## (1 bit). A hex may carry any combination (a trunk head carries all three).
func _river_tiles(gw: int, terrain: Array, masks: Dictionary, inflow: Dictionary, channel: Dictionary) -> Array:
	var keys: Dictionary = {}
	for key: Vector2i in masks:
		keys[key] = true
	for key: Vector2i in inflow:
		keys[key] = true
	for key: Vector2i in channel:
		keys[key] = true
	var tiles: Array = []
	for key: Vector2i in keys:
		# underlying_terrain is the VALLEY biome the river cut — the wire field the client swaps in for a
		# navigable hex's base. Ordinary tiles carry their own terrain; a navigable hex (terrain 37) preserves
		# the underlying land (here the surrounding prairie), so its body reads as the valley with only a slim
		# bank skirt on the channel, not a whole hex of gravel.
		var tid: int = int(terrain[key.y * gw + key.x])
		var underlying: int = RIVER_LAND_ID if tid == RIVER_NAVIGABLE_ID else tid
		tiles.append({
			"entity": key.y * gw + key.x,
			"x": key.x,
			"y": key.y,
			"underlying_terrain": underlying,
			"river_edges": int(masks.get(key, 0)),
			"river_inflow": int(inflow.get(key, 0)),
			"river_channel": int(channel.get(key, 0)),
		})
	return tiles

## The CORNER an edge chain running along this hex's sides terminates on, plus that chain's class — the
## fixture's stand-in for the sim's `river_inflow` (which the real snapshot ships per tile). Side `dir`
## spans corners {dir - 1, dir}, so within one hex's carried edges a corner has DEGREE 2 where the chain
## turns and DEGREE 1 at each of its two ends. This river flows west→east, so the downstream end — the
## vertex the water leaves the edge model at and enters the trunk through — is the degree-1 corner
## furthest EAST. Returns Vector2i(corner, class), or (-1, 0) when the hex carries no edge chain.
func _river_inflow_corner(mask: int) -> Vector2i:
	var degree := PackedInt32Array()
	degree.resize(RIVER_CORNERS)
	var corner_class := PackedInt32Array()
	corner_class.resize(RIVER_CORNERS)
	for dir in range(RIVER_CORNERS):
		var cls: int = (mask >> (RIVER_CLASS_BITS * dir)) & RIVER_CLASS_MASK
		if cls == 0:
			continue
		for corner: int in [(dir + RIVER_CORNERS - 1) % RIVER_CORNERS, dir]:
			degree[corner] += 1
			corner_class[corner] = maxi(corner_class[corner], cls)  # the wider class wins (as in the sim)
	var best := -1
	var best_x := -INF
	for corner in range(RIVER_CORNERS):
		if degree[corner] != 1:
			continue
		var cx: float = cos(deg_to_rad(RIVER_CORNER_ANGLE_STEP_DEG * corner + RIVER_CORNER_ANGLE_OFFSET_DEG))
		if cx > best_x:
			best_x = cx
			best = corner
	if best < 0:
		return Vector2i(-1, 0)
	return Vector2i(best, corner_class[best])

## Terrain + per-tile river-edge masks for State "rivers": a Minor→Major edge river wandering west→east
## with corner turns, joining a NavigableRiver hex chain that runs out to the eastern sea.
func _snapshot_rivers(gw: int, gh: int) -> Dictionary:
	var nav_start: int = gw - RIVER_OCEAN_COLS - RIVER_NAV_HEXES  # edge chain stops here; hexes take over
	var major_from: int = int(nav_start * RIVER_MAJOR_FROM_FRAC)
	var terrain: Array = []
	terrain.resize(gw * gh)
	for y in range(gh):
		for x in range(gw):
			terrain[y * gw + x] = RIVER_OCEAN_ID if x >= gw - RIVER_OCEAN_COLS else RIVER_LAND_ID

	# Every edge between the north-bank region (y < f(x)) and its complement, within the edge-chain
	# columns. A region boundary is a contiguous chain by construction — no gaps, corners for free.
	var masks: Dictionary = {}
	for x in range(nav_start):
		for y in range(_river_bank_row(x, gw, gh, nav_start)):  # y < f(x) → in the region
			for dir in range(6):
				var nb := _river_neighbor(x, y, dir, gw, gh)
				if nb.x < 0 or nb.x >= nav_start:
					continue  # off-map, or past where the river stops being an edge
				if nb.y < _river_bank_row(nb.x, gw, gh, nav_start):
					continue  # neighbour is in the region too → interior, not a boundary edge
				_river_set_edge(masks, x, y, dir, nb,
					RIVER_CLASS_MAJOR if x >= major_from else RIVER_CLASS_MINOR)

	# The navigable chain starts at the SOUTH-bank hex the last edge flanks, so the edge river and the hex
	# river join with no gap (exactly how the sim hands off at the navigable discharge threshold). That HEAD
	# hex flanks the incoming Major chain along two of its sides — and an edge river ends at a VERTEX, not
	# mid-edge, so what the trunk needs to know is WHICH CORNER the chain terminates on. That is the sim's
	# river_inflow (nonzero on the head only); here it is reconstructed geometrically. From the head the
	# chain WALKS to the sea, turning corners on the way.
	var mouth_col: int = gw - RIVER_OCEAN_COLS - 1   # last land column; everything beyond is open sea
	var head := Vector2i(nav_start - 1, _river_bank_row(nav_start - 1, gw, gh, nav_start))
	var inflow: Dictionary = {}
	var trunk_inflow := _river_inflow_corner(int(masks.get(head, 0)))
	if trunk_inflow.x >= 0:
		inflow[head] = int(trunk_inflow.y) << (RIVER_CLASS_BITS * int(trunk_inflow.x))

	# A SECOND tributary — MINOR — joining the same head at a DIFFERENT corner (its bottom vertex). Three
	# jobs: it puts a THIRD river edge on the head (the playtest case that used to blob: several river edges
	# on one navigable hex → several fat centre→midpoint arms → a hex full of water); it proves a tributary
	# arrives at ITS OWN width, not the trunk's, since the Major and Minor spurs land side by side; and it
	# proves the inflow mask is read for ALL SIX corners, not just one.
	_river_attach_minor_tributary(masks, inflow, terrain, head, gw, gh)

	var p := head
	terrain[p.y * gw + p.x] = RIVER_NAVIGABLE_ID
	var trunk: Array[Vector2i] = [head]
	var step := 0
	while p.x < mouth_col and step < RIVER_NAV_MAX_STEPS:
		var nb := _river_neighbor(p.x, p.y, int(RIVER_NAV_STEPS[step % RIVER_NAV_STEPS.size()]), gw, gh)
		step += 1
		if nb.x < 0:
			break
		p = nb
		terrain[p.y * gw + p.x] = RIVER_NAVIGABLE_ID
		trunk.append(p)

	# The trunk's CHANNEL EXITS — the sim's river_channel, and the only thing the shader arms an arm from.
	# A chain is a path: each hex names the sides it shares with its upstream and downstream neighbours, and
	# nothing else. (The head names no exit toward its tributary: that water arrives at a VERTEX and is drawn
	# by the inflow SPUR, so an exit there would double-encode it.)
	var channel: Dictionary = {}
	for i in range(trunk.size() - 1):
		_river_link_channel(channel, trunk[i], trunk[i + 1], gw, gh)

	# The MINOR-ONLY head: a one-hex navigable BRANCH hanging off the trunk's NW, fed by a single Minor
	# tributary (the mirror of the main head's, so it is contiguous by the same argument). Its ONE arm runs
	# to the trunk hex it joins, so with the head taper it must start at the Minor's hairline width at its
	# centre and reach the full channel width exactly at that shared edge — the whole point of the taper,
	# and the frame it is judged on (map_rivers_head_minor). Placed at the first trunk hex whose NW
	# neighbour is well clear of the edge chain's columns, so the branch's own masks cannot collide with it.
	_river_branch_head = Vector2i(-1, -1)
	for i in range(1, trunk.size()):
		var b := _river_neighbor(trunk[i].x, trunk[i].y, RIVER_DIR_NW, gw, gh)
		if b.x < nav_start + 1 or b.x > mouth_col:
			continue  # off-map, in the sea, or close enough to the edge chain to share hexes with it
		if terrain[b.y * gw + b.x] == RIVER_NAVIGABLE_ID:
			continue  # the trunk already turned through this hex
		if _river_navigable_neighbors(terrain, b, gw, gh) != 1:
			continue  # must hang off ONE trunk hex: two would give the branch head two arms (a loop), and
			          # the frame is meant to read as one tapering arm handing over at one shared edge
		var b_w := _river_neighbor(b.x, b.y, RIVER_DIR_W, gw, gh)
		var b_nw := _river_neighbor(b.x, b.y, RIVER_DIR_NW, gw, gh)
		if b_w.x < 0 or b_nw.x < 0:
			continue
		terrain[b.y * gw + b.x] = RIVER_NAVIGABLE_ID
		_river_set_edge(masks, b.x, b.y, RIVER_DIR_NW, b_nw, RIVER_CLASS_MINOR)
		_river_set_edge(masks, b_w.x, b_w.y, RIVER_DIR_NE, b_nw, RIVER_CLASS_MINOR)
		var b_up := _river_neighbor(b_nw.x, b_nw.y, RIVER_DIR_W, gw, gh)
		if b_up.x >= 0:
			_river_set_edge(masks, b_nw.x, b_nw.y, RIVER_DIR_W, b_up, RIVER_CLASS_MINOR)
		inflow[b] = RIVER_CLASS_MINOR << (RIVER_CLASS_BITS * RIVER_BRANCH_TERMINUS_CORNER)
		# The branch is a one-hex chain that CONFLUENCES into the trunk: its single exit is the side it
		# shares with trunk[i], and trunk[i] carries the mirrored bit back (a confluence hex holds the union
		# of the chains through it). That one arm is what the head taper is judged on.
		_river_link_channel(channel, b, trunk[i], gw, gh)
		_river_branch_head = b
		break

	# The MID-CHAIN TRIBUTARY JUNCTION — the case the drainage network created and this fixture never had.
	# The same 3-edge Minor tributary as the head's, but hung on a hex in the MIDDLE of the trunk: it has an
	# upstream AND a downstream channel exit, so it is NOT a chain head, yet it now carries a nonzero
	# river_inflow. The shader must gate its head taper on the EXIT COUNT, not on that inflow, or the trunk
	# pinches to the Minor's width at this hex's centre — the hourglass. Read map_rivers_midchain.png for:
	# constant full width straight through the junction, and the Minor spur still reaching its vertex.
	# Placement is not free: the tributary hangs off the junction's W and SW neighbours, and on most steps of
	# RIVER_NAV_STEPS the trunk's own UPSTREAM hex already sits there (an E step arrives from the W; an NE
	# step from the SW), so the tributary would be drawn over the channel. Only a hex the trunk entered from
	# the NW (an SE step) has both slots free — and they must also be clear of the EDGE chain's own masks, or
	# the Minor would fuse into the staircase river instead of reading as its own tributary.
	_river_midchain_junction = Vector2i(-1, -1)
	for i in range(1, trunk.size() - 1):   # never the head (i = 0) nor the mouth (the last hex)
		var m: Vector2i = trunk[i]
		if inflow.has(m):
			continue  # already fed (the trunk head) — this frame is about a hex that is NOT a head
		var m_w := _river_neighbor(m.x, m.y, RIVER_DIR_W, gw, gh)
		var m_sw := _river_neighbor(m.x, m.y, RIVER_DIR_SW, gw, gh)
		if m_w.x < 0 or m_sw.x < 0:
			continue
		if masks.has(m_w) or masks.has(m_sw):
			continue  # would collide with the edge chain's river
		if not _river_attach_minor_tributary(masks, inflow, terrain, m, gw, gh):
			continue  # a trunk hex (or the sea) is sitting where the tributary would run
		_river_midchain_junction = m
		break

	# The MOUTH: the final navigable hex sits against OPEN SEA on its seaward side and a RiverDelta
	# distributary lobe on its SE (the shape the sim actually produces — the chain hands off to a delta LAND
	# tile before the coast). Its exit into that water is the one bit of river_channel that is NOT mirrored
	# back, and without it the river dead-ends a hex short of the sea.
	var delta := _river_neighbor(p.x, p.y, RIVER_DIR_SE, gw, gh)
	if delta.x >= 0 and delta.x <= mouth_col:
		terrain[delta.y * gw + delta.x] = RIVER_DELTA_ID
	var mouth_upstream: Vector2i = trunk[trunk.size() - 2] if trunk.size() > 1 else Vector2i(-1, -1)
	_river_mouth_channel(channel, terrain, p, mouth_upstream, gw, gh)

	# The lake — a real InlandSea, inland, far from the river. It still gets the beach + foam shore pass; a
	# navigable hex no longer does. Side by side in one frame, they must not read as the same thing.
	var lake_col: int = clampi(int(gw * RIVER_LAKE_COL_FRAC), 1, gw - 2)
	var lake_row: int = clampi(int(gh * RIVER_LAKE_ROW_FRAC), 1, gh - 2)
	for cell: Array in RIVER_LAKE_HEXES:
		var lx: int = clampi(lake_col + int(cell[0]), 0, gw - 1)
		var ly: int = clampi(lake_row + int(cell[1]), 0, gh - 1)
		terrain[ly * gw + lx] = RIVER_LAKE_ID

	return {
		"grid": {"width": gw, "height": gh, "wrap_horizontal": false},
		"overlays": {"terrain": terrain},
		"tiles": _river_tiles(gw, terrain, masks, inflow, channel),
		"populations": [],
		"herds": [],
	}

## State "rivers web" — a solid CLUMP of navigable hexes with the channel winding through it as a single
## snake (see RIVER_WEB_* ). The regression guard for the spider-web bug: honour river_channel and only the
## snake draws; infer arms from terrain again and every adjacent pair in the clump cross-links into a mesh.
func _snapshot_rivers_web(gw: int, gh: int) -> Dictionary:
	var terrain: Array = []
	terrain.resize(gw * gh)
	for y in range(gh):
		for x in range(gw):
			terrain[y * gw + x] = RIVER_OCEAN_ID if x >= gw - RIVER_OCEAN_COLS else RIVER_LAND_ID

	# The clump: RIVER_WEB_ROWS × RIVER_WEB_COLS of adjacent navigable hexes, its EAST column against the
	# last land column so the snake's final hex can open straight into the sea.
	var mouth_col: int = gw - RIVER_OCEAN_COLS - 1
	var col0: int = maxi(mouth_col - (RIVER_WEB_COLS - 1), 0)
	var row0: int = clampi(int(gh * RIVER_WEB_ROW_FRAC), 1, maxi(gh - RIVER_WEB_ROWS - 1, 1))
	for dr in range(RIVER_WEB_ROWS):
		for dc in range(RIVER_WEB_COLS):
			terrain[(row0 + dr) * gw + col0 + dc] = RIVER_NAVIGABLE_ID

	# The snake: a boustrophedon walk over the clump — run the row, drop one row in the SAME column, run
	# back. Walked with real odd-r steps (never index arithmetic), so every consecutive pair is genuinely
	# adjacent. Rows are run W, E, W, E so the LAST hex is the clump's SE corner, on the coast.
	# Dropping a row in the same column is SE from an even row and SW from an odd one (odd-r offsets).
	var path: Array[Vector2i] = [Vector2i(col0 + RIVER_WEB_COLS - 1, row0)]
	var cur := path[0]
	for r in range(RIVER_WEB_ROWS):
		var run_dir: int = RIVER_DIR_W if (r % 2) == 0 else RIVER_DIR_E
		for _i in range(RIVER_WEB_COLS - 1):
			cur = _river_neighbor(cur.x, cur.y, run_dir, gw, gh)
			path.append(cur)
		if r == RIVER_WEB_ROWS - 1:
			break
		var down_dir: int = RIVER_DIR_SE if (cur.y % 2) == 0 else RIVER_DIR_SW
		cur = _river_neighbor(cur.x, cur.y, down_dir, gw, gh)
		path.append(cur)

	var channel: Dictionary = {}
	for i in range(path.size() - 1):
		_river_link_channel(channel, path[i], path[i + 1], gw, gh)
	# ... plus the mouth exit, straight east into the open sea (unmirrored, as in the sim).
	_river_mouth_channel(channel, terrain, path[path.size() - 1], path[path.size() - 2], gw, gh)

	return {
		"grid": {"width": gw, "height": gh, "wrap_horizontal": false},
		"overlays": {"terrain": terrain},
		"tiles": _river_tiles(gw, terrain, {}, {}, channel),
		"populations": [],
		"herds": [],
	}

## State "rivers notch" — the render-routing regression guard. A chain HEAD whose tributary hands over at
## its BOTTOM vertex (corner 1) and whose single channel exit is the ADJACENT SW side (dir 2). Both flank
## corner 1, so the retired centre-hub routing (inflow spur centre→corner + exit arm centre→edge-midpoint)
## drew inflow_corner → centre → exit_mid, doubling back into a NOTCH / inverted-V at the corner. The direct
## inflow-corner → exit-midpoint routing must draw ONE smooth tapered channel with no notch.
func _snapshot_rivers_notch(gw: int, gh: int) -> Dictionary:
	var terrain: Array = []
	terrain.resize(gw * gh)
	for y in range(gh):
		for x in range(gw):
			terrain[y * gw + x] = RIVER_OCEAN_ID if x >= gw - RIVER_OCEAN_COLS else RIVER_LAND_ID

	_river_notch_head = Vector2i(-1, -1)
	var head := Vector2i(clampi(int(gw * 0.42), 2, gw - RIVER_OCEAN_COLS - 2),
		clampi(int(gh * 0.42), 2, gh - 3))
	var exit_nb := _river_neighbor(head.x, head.y, RIVER_DIR_SW, gw, gh)  # the head's single exit side
	var se := _river_neighbor(head.x, head.y, RIVER_DIR_SE, gw, gh)       # the tributary ribbon's approach
	if exit_nb.x < 0 or se.x < 0 or exit_nb == se:
		return {  # grid too small for the topology — render riverless rather than a wrong frame
			"grid": {"width": gw, "height": gh, "wrap_horizontal": false},
			"overlays": {"terrain": terrain},
			"tiles": [], "populations": [], "herds": [],
		}

	var masks: Dictionary = {}
	var inflow: Dictionary = {}
	var channel: Dictionary = {}

	terrain[head.y * gw + head.x] = RIVER_NAVIGABLE_ID
	# Tributary EDGE ribbon: rides the head's SE side (dir 1, which flanks corner 1) into the bottom vertex,
	# plus a hop further SE, so a Minor stream visibly arrives at the corner the channel hands over on.
	_river_set_edge(masks, head.x, head.y, RIVER_DIR_SE, se, RIVER_CLASS_MINOR)
	var se2 := _river_neighbor(se.x, se.y, RIVER_DIR_SE, gw, gh)
	if se2.x >= 0 and int(terrain[se2.y * gw + se2.x]) == RIVER_LAND_ID:
		_river_set_edge(masks, se.x, se.y, RIVER_DIR_SE, se2, RIVER_CLASS_MINOR)
	# Hand over at the head's BOTTOM vertex (corner 1) — the corner the SW exit side also flanks.
	inflow[head] = RIVER_CLASS_MINOR << (RIVER_CLASS_BITS * RIVER_TRIB_TERMINUS_CORNER)

	# The trunk leaves through the SW side and runs a short way WEST (away from the tributary) so the head
	# has exactly ONE exit. The crop shows only the head + immediate joins, so the tail need not reach sea.
	var path: Array[Vector2i] = [head, exit_nb]
	terrain[exit_nb.y * gw + exit_nb.x] = RIVER_NAVIGABLE_ID
	var cur := exit_nb
	for _i in range(2):
		var nb := _river_neighbor(cur.x, cur.y, RIVER_DIR_W, gw, gh)
		if nb.x < 0 or int(terrain[nb.y * gw + nb.x]) != RIVER_LAND_ID:
			break
		terrain[nb.y * gw + nb.x] = RIVER_NAVIGABLE_ID
		path.append(nb)
		cur = nb
	for i in range(path.size() - 1):
		_river_link_channel(channel, path[i], path[i + 1], gw, gh)

	_river_notch_head = head
	return {
		"grid": {"width": gw, "height": gh, "wrap_horizontal": false},
		"overlays": {"terrain": terrain},
		"tiles": _river_tiles(gw, terrain, masks, inflow, channel),
		"populations": [],
		"herds": [],
	}

## State "rivers lake alongside" — the @21,61 case for the shore-pass MOUTH test. A one-hex inland_sea
## ringed by three navigable hexes (its NW/NE/E neighbours) that form a chain RUNNING ALONGSIDE the lake and
## draining to the eastern sea — none of their river_channel exits point INTO the lake. The old shore pass
## dropped the coast on any navigable↔water adjacency, eating the lake's ring there; the mouth test must draw
## the full ring because none of these edges is a true mouth.
func _snapshot_rivers_lake_alongside(gw: int, gh: int) -> Dictionary:
	var terrain: Array = []
	terrain.resize(gw * gh)
	for y in range(gh):
		for x in range(gw):
			terrain[y * gw + x] = RIVER_OCEAN_ID if x >= gw - RIVER_OCEAN_COLS else RIVER_LAND_ID

	_river_lake_hex = Vector2i(-1, -1)
	var lake := Vector2i(clampi(int(gw * 0.44), 3, gw - RIVER_OCEAN_COLS - 3),
		clampi(int(gh * 0.5), 2, gh - 3))
	# The three navigable neighbours (consecutive ring positions NW→NE→E, so each pair shares an edge and the
	# three form a contiguous chain), each adjacent to the lake but chained only to EACH OTHER + downstream.
	var ring_dirs := [RIVER_DIR_NW, RIVER_DIR_NE, RIVER_DIR_E]
	var nav_cells: Array[Vector2i] = []
	for d: int in ring_dirs:
		var c := _river_neighbor(lake.x, lake.y, d, gw, gh)
		if c.x < 0 or c.x >= gw - RIVER_OCEAN_COLS:
			return {  # grid too small / too close to the sea for the topology — render riverless
				"grid": {"width": gw, "height": gh, "wrap_horizontal": false},
				"overlays": {"terrain": terrain}, "tiles": [], "populations": [], "herds": [],
			}
		terrain[c.y * gw + c.x] = RIVER_NAVIGABLE_ID
		nav_cells.append(c)
	terrain[lake.y * gw + lake.x] = RIVER_LAKE_ID  # the inland_sea hex, stamped AFTER its ring

	var channel: Dictionary = {}
	# Chain the three navigable neighbours to each other (consecutive ring positions are edge-adjacent).
	for i in range(nav_cells.size() - 1):
		_river_link_channel(channel, nav_cells[i], nav_cells[i + 1], gw, gh)
	# Drain the east end (E of the lake) further EAST to the open sea, so the chain has a real mouth (which
	# STAYS excluded — the frame shows the alongside ring AND the open mouth at once).
	var cur: Vector2i = nav_cells[nav_cells.size() - 1]
	var path: Array[Vector2i] = [cur]
	var mouth_col: int = gw - RIVER_OCEAN_COLS - 1
	var guard := 0
	while cur.x < mouth_col and guard < gw:
		guard += 1
		var nb := _river_neighbor(cur.x, cur.y, RIVER_DIR_E, gw, gh)
		if nb.x < 0 or int(terrain[nb.y * gw + nb.x]) != RIVER_LAND_ID:
			break
		terrain[nb.y * gw + nb.x] = RIVER_NAVIGABLE_ID
		path.append(nb)
		cur = nb
	for i in range(path.size() - 1):
		_river_link_channel(channel, path[i], path[i + 1], gw, gh)
	_river_mouth_channel(channel, terrain, path[path.size() - 1], path[path.size() - 2] if path.size() > 1 else path[0], gw, gh)

	_river_lake_hex = lake
	return {
		"grid": {"width": gw, "height": gh, "wrap_horizontal": false},
		"overlays": {"terrain": terrain},
		"tiles": _river_tiles(gw, terrain, {}, {}, channel),
		"populations": [],
		"herds": [],
	}

func _snapshot_sites_fogged() -> Dictionary:
	var snap := _snapshot_sites()
	# Visibility raster (raw encoding: 0.0 unexplored / 0.5 discovered / 1.0 active). All tiles
	# Discovered except the band's own hex Active, so the site markers sit on remembered tiles.
	var vis := PackedFloat32Array()
	vis.resize(GRID_W * GRID_H)
	vis.fill(0.5)
	vis[BAND_Y * GRID_W + BAND_X] = 1.0
	snap["overlays"] = {
		"terrain": _terrain_array(),
		"channels": {"visibility": {"raw": vis, "normalized": vis, "label": "Visibility"}},
	}
	return snap

# --- The ANNOTATION fixtures (see the CRISIS_* / ROUTE_* consts) ---------------------------------
# Written AFTER the code they cover: they encode CURRENT behaviour, so they prove "unchanged", not
# "correct".

## The four annotation SHAPES the crisis draw can produce, in the order it walks them:
##   1. a multi-hop path in the PackedInt32Array (flattened col,row) form → polyline + head/tail discs
##   2. a multi-hop path in the Array-of-[col,row] form → the same geometry from the other wire shape
##   3. a SINGLE tile → halo disc + core disc, no polyline
##   4. a single tile with a severity that is not in CRISIS_SEVERITY_COLORS (→ the CRISIS_COLOR
##      fallback) and NO label (→ the label block is skipped)
func _crisis_annotations() -> Array:
	return [
		{"severity": "critical", "label": "Famine front", "path": PackedInt32Array(CRISIS_PATH_PACKED)},
		{"severity": "warn", "label": "Unrest march", "path": CRISIS_PATH_PAIRS},
		{"severity": "safe", "label": "Contained", "path": PackedInt32Array(CRISIS_POINT_SAFE)},
		{"severity": CRISIS_SEVERITY_UNKNOWN, "path": PackedInt32Array(CRISIS_POINT_UNKNOWN)},
	]

## The crisis backdrop: flat terrain under a west→east `crisis` pressure ramp (so the channel tint is
## not a flat wash and the annotations are read against a real overlay), plus the annotations
## themselves on the `overlays` payload — the same key the server publishes them under.
func _snapshot_crisis_annotations() -> Dictionary:
	var total := GRID_W * GRID_H
	var normalized := PackedFloat32Array()
	normalized.resize(total)
	var raw := PackedFloat32Array()
	raw.resize(total)
	for i in total:
		var pressure := float(i % GRID_W) / float(GRID_W - 1)
		normalized[i] = pressure
		raw[i] = pressure * CRISIS_RAW_SCALE
	return {
		"grid": {"width": GRID_W, "height": GRID_H, "wrap_horizontal": false},
		"overlays": {
			"terrain": _terrain_array(),
			"channels": {
				CRISIS_CHANNEL_KEY: {
					"label": "Crisis Pressure",
					"description": "Staged crisis pressure, west to east.",
					"normalized": normalized,
					"raw": raw,
				},
			},
			"channel_order": PackedStringArray([CRISIS_CHANNEL_KEY]),
			"crisis_annotations": _crisis_annotations(),
		},
		"populations": [],
		"herds": [],
	}

## The overlay-choice backdrop: flat terrain under a west→east `sentiment` ramp, a SECOND channel
## flagged `placeholder` (so the popover renders the stub marker), a THIRD the renderer paints through
## a ramp of its own, and per-tile terrain-tag masks with
## two named bits (so the client-side `terrain_tags` row is offered at all). One fixture carrying every
## shape the popover can draw.
func _snapshot_overlay_channels() -> Dictionary:
	var total := GRID_W * GRID_H
	var normalized := PackedFloat32Array()
	normalized.resize(total)
	var raw := PackedFloat32Array()
	raw.resize(total)
	var empty := PackedFloat32Array()
	empty.resize(total)
	var tags: Array = []
	tags.resize(total)
	# SEVERAL biomes, not the usual flat fill: the bare map's legend is the BIOME KEY, so a one-biome
	# fixture would render a one-row card and the assertion over it would pass on a merge that had
	# lost every other row.
	var terrain: Array = []
	terrain.resize(total)
	for i in total:
		var col := i % GRID_W
		var pressure := float(col) / float(GRID_W - 1)
		normalized[i] = pressure
		raw[i] = pressure * PICKER_LIVE_RAW_SCALE
		# Split the map between the two tags so the tag legend counts both.
		tags[i] = PICKER_TAG_BIT_A if col < GRID_W / 2 else PICKER_TAG_BIT_B
		terrain[i] = PICKER_BIOME_IDS[(col * GRID_H + i / GRID_W) % PICKER_BIOME_IDS.size()]
	return {
		"grid": {"width": GRID_W, "height": GRID_H, "wrap_horizontal": false},
		"overlays": {
			"terrain": terrain,
			"terrain_tags": tags,
			"terrain_tag_labels": {
				PICKER_TAG_BIT_A: PICKER_TAG_LABEL_A,
				PICKER_TAG_BIT_B: PICKER_TAG_LABEL_B,
			},
			"channels": {
				PICKER_CHANNEL_LIVE: {
					"label": PICKER_CHANNEL_LIVE_LABEL,
					"description": "Morale and agency composite, staged west to east.",
					"normalized": normalized,
					"raw": raw,
				},
				# A channel the sim publishes a SHAPE for and no telemetry behind — the state the
				# `stub data` marker exists to report, and the reason the marker is a descriptor field
				# rather than a hand-written tab per channel.
				PICKER_CHANNEL_STUB: {
					"label": PICKER_CHANNEL_STUB_LABEL,
					"description": "Composite of garrison morale, manpower, and supply margin.",
					"normalized": empty,
					"raw": empty,
					"placeholder": true,
				},
				# A channel the RENDERER paints through a ramp of its own. The same west→east values
				# as the live channel, so its richest column reaches the ramp's top colour and the map
				# really does paint the tint the legend button claims for it.
				PICKER_CHANNEL_OWN_RAMP: {
					"label": PICKER_CHANNEL_OWN_RAMP_LABEL,
					"description": "Human-edible potential — seeds, nuts, tubers, fruit, and fish.",
					"normalized": normalized,
					"raw": raw,
				},
			},
			"channel_order": PackedStringArray([PICKER_CHANNEL_LIVE, PICKER_CHANNEL_STUB,
				PICKER_CHANNEL_OWN_RAMP]),
		},
		"populations": [],
		"herds": [],
	}

## An order in the shape `display_snapshot` reads into `routes`: a faction (looked up in
## `MapView.faction_color`) and a path of [col, row] waypoints.
func _route_order(faction: Variant, path: Array) -> Dictionary:
	return {"faction": faction, "path": path}

## One ROAD row, shaped exactly like the native decoder's `routes` entry — **ONE ROW PER TILE**, whose
## `tile_x`/`tile_y` pair is its identity. There is no id and no path: a road is a per-tile
## improvement, and a run of them is what a player reads as a road.
func _road(tile: Array, rung: String, shortfall: float, build_fraction: float) -> Dictionary:
	return {
		"tile_x": int(tile[0]),
		"tile_y": int(tile[1]),
		# Read the bool before the id — `0` is a real `BandId`.
		"has_keeper": true,
		"keeper_band_id": ROAD_KEEPER_BAND,
		"keeper_remoteness": ROAD_REMOTENESS_AT_HOME,
		"rung": rung,
		# ⛔ **THE METER IS A PARAMETER, AND THE FRAME THAT CAME OUT AS trail / dirt / paved / paved WAS
		# THE RENDERER'S FAULT, NOT THIS FIXTURE'S.** `build_fraction` measures the rung AT RISK, which is
		# the HELD rung whenever nothing is banked (`routes::road_at_risk_rung`), so a full meter is the
		# wire saying *nothing is rising* — the ordinary state of a road nobody is upgrading, and what
		# `ROAD_IDLE_RUNG_METER` stages. The one-run-per-rung frame drew a rung too high because the
		# packer took that full meter for progress; it is collapsed in `TerrainRenderer._pack_road_texel`
		# now. **Staging `0.0` to make the frame look right hid the bug** — the sim cannot emit `0.0`, so
		# the corrected frame agreed with the renderer about a state that does not exist.
		"build_fraction": build_fraction,
		"upkeep_demand": ROAD_DEMAND,
		"upkeep_supplied": ROAD_DEMAND - shortfall,
		"upkeep_shortfall": shortfall,
		"upkeep_workers_needed": 4,
		"has_neglect_grace": true,
		"neglect_grace_remaining": 2,
		"grants_sight": shortfall <= ROAD_KEPT,
		"friction_multiplier": 1.0,
		"holds_link_to_tiles": 0,
	}

## Every tile of one run, at one rung. The rows are independent — that is the model — so the run is
## expanded here rather than carried as an object.
func _road_run(tiles: Array, rung: String, shortfall: float, build_fraction: float) -> Array:
	var rows: Array = []
	for tile in tiles:
		rows.append(_road(tile, rung, shortfall, build_fraction))
	return rows

## One CONTIGUOUS west→east run on `row`, spanning ROAD_RUN_COL_START … ROAD_RUN_COL_END. Contiguity is
## what makes the run a ROAD rather than a line of lone tiles — see the const block.
func _road_row_run(row: int, rung: String, shortfall: float) -> Array:
	var tiles: Array = []
	for col in range(ROAD_RUN_COL_START, ROAD_RUN_COL_END):
		tiles.append([col, row])
	return _road_run(tiles, rung, shortfall, ROAD_IDLE_RUNG_METER)

## The road-network backdrop: a run at each of the four rungs, a fifth in shortfall, and a LONE tile —
## which under the per-tile model must DRAW rather than be skipped.
func _snapshot_road_network() -> Dictionary:
	var snap := _base_snapshot(_band([], 2, 0), [])
	var rows: Array = []
	rows.append_array(_road_row_run(ROAD_PATH_ROW, HudRouteVocab.RUNG_KEY_PATH, ROAD_KEPT))
	rows.append_array(_road_row_run(ROAD_TRAIL_ROW, HudRouteVocab.RUNG_KEY_TRAIL, ROAD_KEPT))
	rows.append_array(_road_row_run(ROAD_DIRT_ROW, HudRouteVocab.RUNG_KEY_DIRT_ROAD, ROAD_KEPT))
	rows.append_array(_road_row_run(ROAD_PAVED_ROW, HudRouteVocab.RUNG_KEY_PAVED_ROAD, ROAD_KEPT))
	rows.append_array(_road_row_run(ROAD_AT_RISK_ROW, HudRouteVocab.RUNG_KEY_DIRT_ROAD, ROAD_SHORTFALL))
	rows.append_array(_road_run(
		ROAD_LONE_TILE, HudRouteVocab.RUNG_KEY_PAVED_ROAD, ROAD_KEPT, ROAD_IDLE_RUNG_METER))
	snap["routes"] = rows
	return snap

## The herd-corridor backdrop: one herd at the south end of a north→south corridor whose tiles carry
## the road rows its Migrate legs wore in — see `HERD_CORRIDOR_WEAR` for each tile's rung and meter.
func _snapshot_herd_corridor_trail() -> Dictionary:
	var snap := _snapshot_herd_walk(int(HERD_CORRIDOR_ROWS[HERD_CORRIDOR_ROWS.size() - 1]))
	var rows: Array = []
	for i in range(HERD_CORRIDOR_ROWS.size()):
		var wear: Array = HERD_CORRIDOR_WEAR[i]
		rows.append(_road(
			[HERD_CORRIDOR_COL, int(HERD_CORRIDOR_ROWS[i])], String(wear[0]), ROAD_KEPT, float(wear[1])))
	snap["routes"] = rows
	return snap

## The resident band and ONE herd on `row` of the corridor column — no roads. The herd id is held
## fixed across calls, so a sequence of these is one herd walking.
func _snapshot_herd_walk(row: int) -> Dictionary:
	return _base_snapshot(_band([], 2, 0), [{
		"id": HERD_CORRIDOR_HERD_ID, "label": "Red Deer (%s)" % HERD_CORRIDOR_HERD_ID,
		"x": HERD_CORRIDOR_COL, "y": row,
		"biomass": HERD_CORRIDOR_BIOMASS, "huntable": true,
	}])

## The routes backdrop: flat terrain, the resident band for scale, and four orders — three multi-hop
## routes covering the int/string/unknown faction-color lookups, and one one-waypoint order the draw
## must bail on.
func _snapshot_routes() -> Dictionary:
	var snap := _base_snapshot(_band([], 2, 0), [])
	snap["orders"] = [
		_route_order(ROUTE_PLAYER_FACTION, ROUTE_PLAYER_PATH),
		_route_order(ROUTE_RIVAL_FACTION, ROUTE_RIVAL_PATH),
		_route_order(ROUTE_UNKNOWN_FACTION, ROUTE_UNKNOWN_PATH),
		_route_order(ROUTE_PLAYER_FACTION, ROUTE_DEGENERATE_PATH),
	]
	return snap

## ---- THE WORKED-WORKING MARKERS (issue #650) ---------------------------------------------------
## A working gets a map marker **only where a crew is on it**. That is Ray's decision and it is the
## whole feature: with the scrub-wood rows gone nearly every land tile still holds stone, so marking
## unworked deposits would bury the map under a mark that says nothing is happening.
##
## The two hexes below sit either side of the band and carry the SAME two deposits; the only thing
## that differs is whether anybody is cutting them. That contrast is the frame — a marker family
## that drew on ground alone would render a perfectly plausible picture, so the claim is asserted
## structurally against the slot system as well as photographed.
const WORKING_WORKED_OFFSET := Vector2i(-1, 0)     # the hex a crew is on
const WORKING_BARE_OFFSET := Vector2i(1, 0)        # the CONTROL: same deposits, nobody on them
const WORKING_MATERIAL_WOOD := "wood"
const WORKING_MATERIAL_STONE := "stone"
## A material id with no bundled art (and no emoji) — the art family's null answer.
const WORKING_MATERIAL_UNKNOWN := "obsidian"
## The two together, where a probe wants "every working in this fixture" as a count rather than as
## two names — one list, so a fixture that grew a third material cannot leave a probe behind.
const WORKING_MATERIALS: Array[String] = [WORKING_MATERIAL_WOOD, WORKING_MATERIAL_STONE]
## How a working's SOURCE-LIST row key begins (`MapView.secondary_working_key`), which is how a probe
## tells an extraction row from a forage or hunt one without re-deriving the key.
const WORKING_ROW_KEY_PREFIX := "working:"
## Crews per material, distinct so the two `⚒N` plates in the pair frame are told apart by their
## numbers as well as by the glyph above them.
const WORKING_CREW := {
	WORKING_MATERIAL_WOOD: 3,
	WORKING_MATERIAL_STONE: 2,
}
# ---- THE WORKED WORKING'S PARITY WITH A WORKED HERD (issue #650) --------------------------------
# A working wears the same ring / hex outline / band link / rate pill a hunted herd wears, in its own
# colour (`BandOverlayRenderer.EXTRACT_WORKED_COLOR`). Ray reported the deposits carrying the badge
# and NOTHING else beside a rabbit carrying all of it, so the claim is a SIDE-BY-SIDE: one frame
# holding a worked working and a hunted herd, each hex reached by its OWN web's mark colour and by
# neither the other's.
#
# The probe is a colour DISTANCE rather than the exact match `_frame_paints_near_hex` makes, because
# every mark in this family is drawn at an alpha (0.95 ring, 0.60 link, 0.35 outline) and therefore
# blends with the terrain under it — an exact test can only pass on a fully opaque mark. The claim is
# made as a CONTRAST in one frame, so no absolute tolerance has to be tuned: the hex a mark is drawn
# on must come at least this many times closer to that mark's colour than the hex it is NOT drawn on.
# Measured on the shipped side-by-side frame at 53× for the extraction mark (0.005 against 0.267) and
# 14× for the hunt mark (0.019 against 0.274); 3.0 is an order of magnitude below both and still far
# above anything terrain variation produces.
const WORKING_MARK_CONTRAST_MIN := 3.0
# How far around a hex centre the mark probe looks, in hex radii. Wider than a hex, because the RING
# docks to the source's edge slot and the LINK leaves the hex entirely — both are the marks under
# test — but not so wide that it reaches the neighbour it is being contrasted against (the two probed
# hexes are `WORKING_BARE_OFFSET - WORKING_WORKED_OFFSET` = 2 columns apart).
const WORKING_MARK_PROBE_RADII := 0.7
# …and the margin the HUE probe (`_max_blue_excess`) works to, for the half-alpha ring an UNSELECTED
# band's working wears — see that function for why a distance probe cannot judge that one. Measured
# on the shipped frame at 0.079 (the ringed hex leans +0.024 blue, bare ground −0.055), so this sits
# at roughly a quarter of the real separation.
const WORKING_MARK_BLUE_MARGIN := 0.02
# The herd the side-by-side frame hunts, parked on the CONTROL hex — the one carrying deposits nobody
# is cutting — so the two webs' marks land on two different hexes and can be told apart by position.
const WORKING_BESIDE_HERD_ID := "game_deer_09"
const WORKING_BESIDE_HERD_CREW := 4
const WORKING_BESIDE_HERD_RATE := 0.05
# What the WORKING's crew banked this turn, and what its pill must therefore read. A working pays a
# MATERIAL and no food, so a bare food format would print `+0.00` here — the defect this arc has now
# fixed on three surfaces (the compose button's second line, the work row's hover, and this pill).
const WORKING_BESIDE_TAKE := 0.30
# ⛔ **AND THE FACE CARRIES NO NOUN, BECAUSE THIS FRAME'S WORKING HAS A MARKER** (issue #650). The
# pill hangs over the 🪵 its own material drew, so the name would be the mark restated in words;
# the marker-less form (`+0.30 wood`, what a far-zoom or overflowed working still gets) is asserted
# beside its own frame in `map_working_pills`.
const WORKING_BESIDE_PILL_FACE := "+0.30"
# …and the same working before its first turn resolves, which is the case a bare food format gets
# WRONG rather than merely incomplete: the wire seeds no material take pre-commit, so the fall-through
# reaches `SourceForecast.row_zero_account` and the ZERO has to name the material.
const WORKING_ZERO_PILL_FACE := "+0.00 wood"
## The grid the far-zoom state renders on — fitted hexes must come out under `LOD_MIN_RADIUS`, which
## is where `compute_slots` returns early and every secondary marker (workings included) vanishes.
const WORKING_FAR_GRID_W := 110
const WORKING_FAR_GRID_H := 80

## A deposit row as the wire ships one, trimmed to the fields the MAP reads plus the ones that make
## it an honest row. The marker path needs only `tile_x` / `tile_y` / `material` — it states no stock
## and no rung — but a fixture staging a row the server could not publish is this harness's own
## documented hazard, so the seam's shape is stated rather than reduced to the join key.
func _working_deposit(tile: Vector2i, material: String) -> Dictionary:
	var renews := material == WORKING_MATERIAL_WOOD
	return {
		"tile_x": tile.x, "tile_y": tile.y, "material": material,
		"branch": "forestry" if renews else "extraction",
		"stock": 600.0 if renews else 3000.0,
		"capacity": 600.0 if renews else 3000.0,
		"reachable": 600.0 if renews else 450.0,
		"regrowth_rate": 0.03 if renews else HudDepositVocab.REGROWTH_NEVER_RENEWS,
		"rung": HudDepositVocab.RUNG_KEY_DEADFALL if renews else HudDepositVocab.RUNG_KEY_GATHERING,
		"ladder_position": HudDepositVocab.LADDER_UNSTARTED,
		"actual_take": HudDepositVocab.TAKE_NONE,
		"sustainable_take": HudDepositVocab.TAKE_NONE,
	}

## One band, two deposit-bearing hexes, and a crew on `worked_materials` of the LEFT one.
## `worked_materials` empty is a legitimate call — it is what "both hexes are bare" looks like — and
## the grid is a parameter so the far-zoom state drives the identical fixture at a tiny hex radius.
func _snapshot_workings(w: int, h: int, worked_materials: Array) -> Dictionary:
	var terrain: Array = []
	terrain.resize(w * h)
	terrain.fill(TERRAIN_ID)
	var center := _work_grid_center(w, h)
	var worked_tile: Vector2i = center + WORKING_WORKED_OFFSET
	var bare_tile: Vector2i = center + WORKING_BARE_OFFSET
	var assignments: Array = []
	for material in worked_materials:
		assignments.append({
			"kind": HudConst.LABOR_KIND_EXTRACT,
			"workers": int(WORKING_CREW[material]),
			"target_x": worked_tile.x, "target_y": worked_tile.y,
			"material": String(material),
		})
	var band := _with_stage({
		"entity": BAND_ENTITY, "faction": 0, "current_x": center.x, "current_y": center.y,
		"size": 30, "id": "Band 1", "work_range": 2, "watched_radius": 0,
		"labor_assignments": assignments,
	}, STAGE_NOMADIC)
	return {
		"grid": {"width": w, "height": h, "wrap_horizontal": false},
		"overlays": {"terrain": terrain},
		"populations": [band],
		"herds": [],
		"deposits": [
			_working_deposit(worked_tile, WORKING_MATERIAL_WOOD),
			_working_deposit(worked_tile, WORKING_MATERIAL_STONE),
			_working_deposit(bare_tile, WORKING_MATERIAL_WOOD),
			_working_deposit(bare_tile, WORKING_MATERIAL_STONE),
		],
	}

## **THE SIDE-BY-SIDE** (issue #650): one band, one worked WOOD working on the left hex and one
## hunted HERD on the right, both crewed by that band, so a frame holds a worked working and a worked
## herd at the same zoom and the two can be read against each other directly. The herd stands on the
## CONTROL hex — the one whose deposits nobody is cutting — which keeps the two webs' marks on two
## different hexes and lets the probe contrast them.
##
## The working's row carries a resolved MATERIAL take and no food, which is what its pill states.
func _snapshot_working_beside_herd() -> Dictionary:
	var snap := _snapshot_workings(GRID_W, GRID_H, [WORKING_MATERIAL_WOOD])
	var center := _work_grid_center(GRID_W, GRID_H)
	var herd_tile: Vector2i = center + WORKING_BARE_OFFSET
	var band: Dictionary = snap["populations"][0]
	var assignments: Array = band["labor_assignments"]
	# The working's own take, so the pill has a material rate to state rather than only a zero.
	(assignments[0] as Dictionary)[SourceForecast.ASSIGNMENT_MATERIAL_YIELD_KEY] = [
		{"material_id": WORKING_MATERIAL_WOOD, "amount": WORKING_BESIDE_TAKE},
	]
	(assignments[0] as Dictionary)["floor"] = WORK_PEAK_FLOOR
	assignments.append({
		"kind": SourceForecast.LABOR_KIND_HUNT, "workers": WORKING_BESIDE_HERD_CREW,
		"fauna_id": WORKING_BESIDE_HERD_ID,
		"target_x": herd_tile.x, "target_y": herd_tile.y,
		"floor": WORK_PEAK_FLOOR, "improvement": "",
		"actual_yield": WORKING_BESIDE_HERD_RATE, "sustainable_yield": WORKING_BESIDE_HERD_RATE,
		"realized_yield": WORKING_BESIDE_HERD_RATE, "overdraws": false,
	})
	snap["herds"] = [RUNG_FX.stamp_herd({
		"id": WORKING_BESIDE_HERD_ID, "label": "Red Deer (%s)" % WORKING_BESIDE_HERD_ID,
		"x": herd_tile.x, "y": herd_tile.y, "biomass": 800.0, "huntable": true,
	})]
	return snap

## How close does the closest pixel around this hex come to `color`? `INF` when the frame is missing.
##
## The distance twin of `_frame_paints_near_hex`, and it exists because every mark in the
## worked-source family is drawn at an ALPHA and therefore blends with the terrain beneath it — the
## exact test that predicate makes can only pass on an opaque mark like the lethal hatch. A raw
## distance is not a claim on its own (the autopsy under `_frame_marks_warning_near_hex` is about
## exactly that), so callers use it as a RATIO between the hex a mark is on and one it is not.
func _closest_mark_distance(image: Image, tile: Vector2i, color: Color,
		radii: float = WORKING_MARK_PROBE_RADII) -> float:
	if image == null:
		return INF
	var center: Vector2 = _map._hex_center(tile.x, tile.y, _map.last_hex_radius, _map.last_origin)
	var px_scale := float(image.get_width()) / maxf(get_viewport().get_visible_rect().size.x, 1.0)
	var half: float = radii * float(_map.last_hex_radius) * px_scale
	var x0 := clampi(int(center.x * px_scale - half), 0, image.get_width() - 1)
	var y0 := clampi(int(center.y * px_scale - half), 0, image.get_height() - 1)
	var x1 := clampi(int(center.x * px_scale + half), 0, image.get_width())
	var y1 := clampi(int(center.y * px_scale + half), 0, image.get_height())
	var best := INF
	var want := Vector3(color.r, color.g, color.b)
	for py in range(y0, y1):
		for px in range(x0, x1):
			var got: Color = image.get_pixel(px, py)
			best = minf(best, Vector3(got.r, got.g, got.b).distance_to(want))
	return best

## How far does the BLUEST pixel around this hex lean blue — `max(b - r)` over the probe box?
##
## **THE DISTANCE PROBE CANNOT ANSWER FOR AN UNSELECTED BAND'S RING, and it is the alpha that does
## it.** That ring is drawn at `WORKED_RING_OTHER_ALPHA` (half), so its pixels are roughly half slate
## and half terrain — measured 0.141 from `EXTRACT_WORKED_COLOR` against 0.267 for bare ground, a
## ratio under 2 that no threshold separates from terrain variation. What survives the blend is the
## HUE: the extraction mark is the only cool thing on this map, and every terrain on it reads warm
## (red at or above blue). This is `_frame_marks_warning_near_hex`'s lesson — when a mark is blended
## or antialiased past its own ink, ask for the property that distinguishes it rather than for the
## colour itself.
func _max_blue_excess(image: Image, tile: Vector2i,
		radii: float = WORKING_MARK_PROBE_RADII) -> float:
	if image == null:
		return -INF
	var center: Vector2 = _map._hex_center(tile.x, tile.y, _map.last_hex_radius, _map.last_origin)
	var px_scale := float(image.get_width()) / maxf(get_viewport().get_visible_rect().size.x, 1.0)
	var half: float = radii * float(_map.last_hex_radius) * px_scale
	var x0 := clampi(int(center.x * px_scale - half), 0, image.get_width() - 1)
	var y0 := clampi(int(center.y * px_scale - half), 0, image.get_height() - 1)
	var x1 := clampi(int(center.x * px_scale + half), 0, image.get_width())
	var y1 := clampi(int(center.y * px_scale + half), 0, image.get_height())
	var best := -INF
	for py in range(y0, y1):
		for px in range(x0, x1):
			var got: Color = image.get_pixel(px, py)
			best = maxf(best, got.b - got.r)
	return best

## The crowded hex from `_snapshot_mixed` — three wonders, a herd and a food site — with a WOOD
## working being cut on it too. Every visible slot is spoken for before the working is reached, so it
## falls past the cap and the only thing that reports it is the `+N` chip's `⚒`.
func _snapshot_workings_overflow() -> Dictionary:
	var snap := _snapshot_mixed()
	var tile := Vector2i(BAND_X, BAND_Y)
	snap["populations"] = [_with_stage({
		"entity": BAND_ENTITY, "faction": 0, "current_x": BAND_X, "current_y": BAND_Y,
		"size": 30, "id": "Band 1", "work_range": 2, "watched_radius": 0,
		"labor_assignments": [{
			"kind": HudConst.LABOR_KIND_EXTRACT,
			"workers": int(WORKING_CREW[WORKING_MATERIAL_WOOD]),
			"target_x": tile.x, "target_y": tile.y, "material": WORKING_MATERIAL_WOOD,
		}],
	}, STAGE_VILLAGE)]
	snap["deposits"] = [_working_deposit(tile, WORKING_MATERIAL_WOOD)]
	return snap

## **THE UNWORKED HEX SHOWS NOTHING, AND THAT IS THE CLAIM RAY'S DECISION TURNS ON** — so it is
## asserted against the slot system rather than left to a picture. `secondary_slot_of` answers
## `0..cap-1` for a marker that drew and `-1` for one that did not exist, so the A and the B of the
## same frame are one comparison: a renderer that marked ground would light the bare hex's keys, and
## a renderer that marked nothing at all would darken the worked hex's.
## This frame's SOURCE ROWS, keyed by the source key each carries, so a probe can name the row it
## means instead of indexing into an order the sort is free to change. `compute_source_rows` returns
## STRINGS a harness can read — the whole reason the rate moved somewhere a probe can see it at all;
## the retired pill was drawn into a canvas and could only ever be photographed.
func _rows_by_key(rows: Array) -> Dictionary:
	var by_key: Dictionary = {}
	for row_variant in rows:
		var row: Dictionary = row_variant
		by_key[String(row.get("key", ""))] = row
	return by_key

func _assert_working_slots(label: String, w: int, h: int, worked: Array, bare: Array) -> void:
	var center := _work_grid_center(w, h)
	var worked_tile: Vector2i = center + WORKING_WORKED_OFFSET
	var bare_tile: Vector2i = center + WORKING_BARE_OFFSET
	for material in worked:
		var key: String = _map.secondary_working_key(worked_tile.x, worked_tile.y, String(material))
		_assert_map("%s — the %s working a crew is on took a marker slot (%d)"
			% [label, material, _map.secondary_slot_of(key)],
			_map.secondary_slot_of(key) >= 0)
	for material in bare:
		var bkey: String = _map.secondary_working_key(bare_tile.x, bare_tile.y, String(material))
		_assert_map("%s — the UNWORKED %s deposit on (%d, %d) has no marker at all"
			% [label, material, bare_tile.x, bare_tile.y],
			_map.secondary_slot_of(bkey) < 0)

# ---- THE PILL ITSELF: the noun comes off, and two crowded pills are LEFT to overlap (#650) -------
# Ray, on a live frame holding a worked rock and a worked log on adjacent hexes: *"remove the wood and
# stone text, it is obvious from the icon what it is."* A working's marker IS its material's mark, so
# the noun said it twice in the one place on the map with no room to say anything twice; the pill
# reads `+0.40 ♻`, which is the shape the forage pill three hexes over always had.
#
# **THE THREE TAKES DIFFER, AND THAT IS WHAT MAKES THE FRAME FALSIFIABLE.** Three pills reading one
# figure would pass a renderer that composed a single label and drew it three times — the tile-keyed
# collapse this arc guards against on every other surface — and with the nouns gone the figure is the
# only thing left to tell two pills apart.
const WORKING_PILL_WOOD_TAKE := 0.30
const WORKING_PILL_STONE_TAKE := 0.40
const WORKING_PILL_FORAGE_TAKE := 0.42
const WORKING_PILL_WOOD_FACE := "+0.30"
const WORKING_PILL_WOOD_NAMED_FACE := "+0.30 wood"
const WORKING_PILL_STONE_ZERO_FACE := "+0.00"
const WORKING_PILL_STONE_ZERO_NAMED_FACE := "+0.00 stone"
const WORKING_PILL_FORAGE_FACE := "+0.42"
const WORKING_PILL_FODDER_FACE := "+0.40 fodder"
# The hex the STONE working sits on: next door to the wood one, which is RAY'S OWN GEOMETRY and not
# the one `map_working_pair_marked` already stages (two workings in two edge slots of ONE hex). Both
# pills anchor at the same height about a hex apart, which is what two plates wide enough to state a
# material merged into one dark shape.
const WORKING_PILL_STONE_OFFSET := Vector2i(-2, 0)
# The crew on the forage patch beside them, and the patch's own tile is the CONTROL hex — the one
# whose deposits nobody cuts — so the plant web's pill sits clear of both workings.
const WORKING_PILL_FORAGE_CREW := 2
# ---- AND THE ZOOM WHERE TWO SOURCES ARE GENUINELY CROWDED ---------------------------------------
# `YIELD_LABEL_MIN_FONT` — the floor that stopped a pill shrinking with the map while the gap between
# two edge slots went on closing — went with the pill itself (issue #650), and so did the overlap it
# produced. What is left at this zoom is the geometry that MADE the pills unworkable and that the
# leader lines now have to survive: two markers on ONE hex, about 34px apart, each needing its own
# row and its own line back to its own slot centre.
#
# This grid fits ABOVE `MapView.ICON_MIN_DETAIL_RADIUS` (or no marker draws at all and the state
# guards nothing — `map_working_farzoom`'s claim, inverted) and far enough below `GRID_W`'s ~83px that
# the two slots sit about 34px apart.
const WORKING_CROWDED_GRID_W := 48
const WORKING_CROWDED_GRID_H := 36

## **RAY'S FRAME**: one band cutting a WOOD working and a STONE working on ADJACENT hexes, and
## foraging a patch on the control hex three columns over — three pills at one zoom, so the two
## workings' can be read against each other AND against the shape the plant web already had.
##
## The stone is the rate-**0** body `_working_deposit` gives every `extraction` row, and the wood
## renews, so the pair is also the ♻ fork's own frame: same floor on both assignments, one mark
## between them.
func _snapshot_working_pills() -> Dictionary:
	var snap := _snapshot_workings(GRID_W, GRID_H, [WORKING_MATERIAL_WOOD])
	var center := _work_grid_center(GRID_W, GRID_H)
	var stone_tile: Vector2i = center + WORKING_PILL_STONE_OFFSET
	var patch_tile: Vector2i = center + WORKING_BARE_OFFSET
	var band: Dictionary = snap["populations"][0]
	var assignments: Array = band["labor_assignments"]
	# The wood crew's own resolved take, so its pill states a rate rather than only an account's zero.
	(assignments[0] as Dictionary)[SourceForecast.ASSIGNMENT_MATERIAL_YIELD_KEY] = [
		{"material_id": WORKING_MATERIAL_WOOD, "amount": WORKING_PILL_WOOD_TAKE},
	]
	(assignments[0] as Dictionary)["floor"] = WORK_PEAK_FLOOR
	assignments.append({
		"kind": HudConst.LABOR_KIND_EXTRACT,
		"workers": int(WORKING_CREW[WORKING_MATERIAL_STONE]),
		"target_x": stone_tile.x, "target_y": stone_tile.y,
		"material": WORKING_MATERIAL_STONE,
		"floor": WORK_PEAK_FLOOR,
		SourceForecast.ASSIGNMENT_MATERIAL_YIELD_KEY: [
			{"material_id": WORKING_MATERIAL_STONE, "amount": WORKING_PILL_STONE_TAKE},
		],
	})
	assignments.append({
		"kind": SourceForecast.LABOR_KIND_FORAGE, "workers": WORKING_PILL_FORAGE_CREW,
		"target_x": patch_tile.x, "target_y": patch_tile.y, "improvement": "",
		"floor": WORK_PEAK_FLOOR, "overdraws": false,
		"actual_yield": WORKING_PILL_FORAGE_TAKE,
		"realized_yield": WORKING_PILL_FORAGE_TAKE,
	})
	# The patch ROW itself, because a fixture staging an assignment against ground the wire carries no
	# source for is this harness's own documented hazard — and it is what the pill's marker docks to.
	snap["forage_patches"] = [{
		"x": patch_tile.x, "y": patch_tile.y,
		"ecology_phase": "thriving",
		"is_cultivated": false, "is_field": false,
		"current_rung": RUNG_FX.patch_rung_key(false, false),
		"sow_site_refusal": "",
		"composition": [{"species": "wild_wheat", "display_name": "Wild Wheat",
			"share": 1.0, "can_cultivate": true, "can_sow": true}],
	}]
	(snap["deposits"] as Array).append(
		_working_deposit(stone_tile, WORKING_MATERIAL_STONE))
	return snap

func _worked_working_states() -> void:
	await _set_canvas(DEFAULT_CANVAS_SIZE)
	await _settle()
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.set_faction_knowledge({})
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)

	# State "worked working" — ONE working being cut (wood, ⚒3) beside a hex carrying the SAME two
	# deposits with nobody on them. Read for: a single 🪵 in an edge slot on the left hex with its
	# `⚒3` plate under it, and the right hex completely bare.
	_display_snapshot(_snapshot_workings(GRID_W, GRID_H, [WORKING_MATERIAL_WOOD]))
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save("map_working_worked")
	_assert_working_slots("map_working_worked", GRID_W, GRID_H,
		[WORKING_MATERIAL_WOOD], [WORKING_MATERIAL_WOOD, WORKING_MATERIAL_STONE])
	# The STONE on the SAME hex is untouched, so it must be as absent as the bare hex's pair — the
	# marker is per `(tile, material)`, not per tile, and a tile-keyed renderer passes every other
	# assertion in this state.
	_assert_map("map_working_worked — the stone on the WORKED hex, which nobody is cutting, has no marker",
		_map.secondary_slot_of(_map.secondary_working_key(
			(_work_grid_center(GRID_W, GRID_H) + WORKING_WORKED_OFFSET).x,
			(_work_grid_center(GRID_W, GRID_H) + WORKING_WORKED_OFFSET).y,
			WORKING_MATERIAL_STONE)) < 0)

	# State "worked pair" — the same hex with BOTH workings crewed. Read for: two DIFFERENT glyphs
	# (🪵 wood and 🪨 stone) in two edge slots of one hex, each with its own plate (`⚒3` / `⚒2`), so a
	# hex cutting timber and quarrying rock cannot read as one working.
	_display_snapshot(_snapshot_workings(GRID_W, GRID_H,
		[WORKING_MATERIAL_WOOD, WORKING_MATERIAL_STONE]))
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save("map_working_pair")
	_assert_working_slots("map_working_pair", GRID_W, GRID_H,
		[WORKING_MATERIAL_WOOD, WORKING_MATERIAL_STONE],
		[WORKING_MATERIAL_WOOD, WORKING_MATERIAL_STONE])
	# The two markers must not land in ONE slot — that is what a renderer keying the tile rather than
	# the pair would do, and both slot assertions above would still pass.
	var pair_center := _work_grid_center(GRID_W, GRID_H) + WORKING_WORKED_OFFSET
	var wood_slot: int = _map.secondary_slot_of(
		_map.secondary_working_key(pair_center.x, pair_center.y, WORKING_MATERIAL_WOOD))
	var stone_slot: int = _map.secondary_slot_of(
		_map.secondary_working_key(pair_center.x, pair_center.y, WORKING_MATERIAL_STONE))
	_assert_map("map_working_pair — the wood and the stone hold DIFFERENT slots (%d vs %d)"
		% [wood_slot, stone_slot], wood_slot != stone_slot)
	# And the glyphs themselves must differ, which is the half a slot index cannot carry: two markers
	# in two corners drawing one emoji is exactly as unreadable as one marker.
	_assert_map("map_working_pair — wood and stone wear DIFFERENT marks (%s vs %s)"
		% [FoodIcons.for_material(WORKING_MATERIAL_WOOD), FoodIcons.for_material(WORKING_MATERIAL_STONE)],
		FoodIcons.for_material(WORKING_MATERIAL_WOOD) != FoodIcons.for_material(WORKING_MATERIAL_STONE)
			and FoodIcons.for_material(WORKING_MATERIAL_WOOD) != "")
	# The marks this frame DRAWS are the bundled art, not those emoji: both materials resolve a texture
	# (two different ones), and a material with no art answers null so its working keeps the emoji path.
	var wood_art := WorkingsSprites.for_material(WORKING_MATERIAL_WOOD)
	var stone_art := WorkingsSprites.for_material(WORKING_MATERIAL_STONE)
	_assert_map("map_working_pair — wood and stone resolve marker art; an unknown material resolves none",
		wood_art != null and stone_art != null and wood_art != stone_art
			and WorkingsSprites.for_material(WORKING_MATERIAL_UNKNOWN) == null)

	# State "working overflow" — the crowded hex, where three wonders take every visible slot before
	# the working is reached. Read for: the `+N` chip carrying `⚒`, which is what stops a capped
	# marker reading as "nothing is happening here".
	_display_snapshot(_snapshot_workings_overflow())
	_map.selected_unit_id = BAND_ENTITY
	_map.selected_tile = Vector2i(BAND_X, BAND_Y)
	_map._fit_map_to_view()
	await _settle()
	await _save("map_working_overflow")
	var crowded := Vector2i(BAND_X, BAND_Y)
	var over_key: String = _map.secondary_working_key(crowded.x, crowded.y, WORKING_MATERIAL_WOOD)
	_assert_map("map_working_overflow — the working is pushed past the visible cap (slot %d) and the chip hides %d"
		% [_map.secondary_slot_of(over_key), _map._secondary_markers.overflow_at(crowded)],
		_map.secondary_slot_of(over_key) < 0 and _map._secondary_markers.overflow_at(crowded) > 0)
	_assert_map("map_working_overflow — the chip reports the hidden working as worked (⚒), not as a bare count",
		bool((_map._band_overlays.hidden_source_state().get(crowded, {}) as Dictionary).get("worked", false)))

	# State "working far zoom" — the SAME crewed pair on a grid large enough that fitted hexes fall
	# under `ICON_MIN_DETAIL_RADIUS`. `compute_slots` returns early there, so every secondary MARKER
	# goes, workings included, and what survives is the tile-level outline — the LOD/overflow fallback
	# the working now shares with the two food webs (issue #650), in its own slate rather than in
	# either of theirs. So the claim here is about the SLOT, not about a clean hex. **The premise is
	# asserted with the measured radius**, because an absence is only worth asserting where a presence
	# would have been visible — and the pair frame above IS that presence.
	_map.selected_tile = Vector2i(-1, -1)
	_display_snapshot(_snapshot_workings(WORKING_FAR_GRID_W, WORKING_FAR_GRID_H,
		[WORKING_MATERIAL_WOOD, WORKING_MATERIAL_STONE]))
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	if _map.last_hex_radius >= LOD_MIN_RADIUS:
		push_warning("map_preview: working-farzoom fitted radius %.1f >= LOD gate %.1f — this state no longer guards the LOD suppression; grow WORKING_FAR_GRID_*" % [_map.last_hex_radius, LOD_MIN_RADIUS])
	await _save("map_working_farzoom")
	_assert_working_slots("map_working_farzoom (radius %.1f < gate %.1f)"
		% [_map.last_hex_radius, LOD_MIN_RADIUS],
		WORKING_FAR_GRID_W, WORKING_FAR_GRID_H,
		[], [WORKING_MATERIAL_WOOD, WORKING_MATERIAL_STONE])
	var far_center := _work_grid_center(WORKING_FAR_GRID_W, WORKING_FAR_GRID_H) + WORKING_WORKED_OFFSET
	for material in [WORKING_MATERIAL_WOOD, WORKING_MATERIAL_STONE]:
		_assert_map("map_working_farzoom — the CREWED %s working is LOD-suppressed at radius %.1f (gate %.1f)"
			% [material, _map.last_hex_radius, LOD_MIN_RADIUS],
			_map.secondary_slot_of(_map.secondary_working_key(
				far_center.x, far_center.y, String(material))) < 0)
	# **AND THE RATE SURVIVES WHERE THE MARKER DOES NOT** (issue #650). The retired on-tile pill
	# carried the same LOD gate the markers do — a map-scale label is unreadable — and the SOURCE LIST
	# does not: it is screen-space, so a fixed-size panel is exactly as readable at this radius as at
	# 80. This is the pairing that makes that claim falsifiable: the slots are gone above, the rows
	# are here, in one frame.
	var far_rows: Array = _map._band_overlays.source_rows()
	_assert_map("map_working_farzoom — the source ROWS are still built at radius %.1f, where every marker is suppressed (%d rows)"
			% [_map.last_hex_radius, far_rows.size()],
		far_rows.size() >= WORKING_MATERIALS.size())
	# **AND AN UNMARKED ROW STATES ITS MATERIAL'S NAME.** The noun is dropped only where the ROW draws
	# the material's mark; here the row draws it (a row's icon is not LOD-gated) — the condition moved
	# from the HEX's marker to the ROW's icon, which is what the pair below pins.
	for far_row_variant in far_rows:
		var far_row: Dictionary = far_row_variant
		if String(far_row.get("key", "")).begins_with(WORKING_ROW_KEY_PREFIX):
			# The icon is the row's FACE — art (`WorkingsSprites`) or its emoji fallback — so the test
			# is `face_renders`, never the glyph alone: a material with art answers an empty glyph.
			_assert_map("map_working_farzoom — a working row still carries its own icon at far zoom, so its rate needs no noun (%s)"
					% ("art" if far_row.get("sprite") != null else String(far_row.get("glyph", ""))),
				SecondaryMarkerRenderer.face_renders(far_row))

	# State "working unselected" (issue #650) — THE PERSISTENT HALF. The same single crewed wood
	# working with NO band selected: the ring and the `⚒3` plate are the marks that belong to the
	# SOURCE and stay whatever is selected, exactly as a hunted herd's ring does. Read for a slate
	# ring around the 🪵 and its plate, and for NO band link and NO rate pill — those are what
	# selection buys, and the frame after this one is where they appear.
	_display_snapshot(_snapshot_workings(GRID_W, GRID_H, [WORKING_MATERIAL_WOOD]))
	_map.selected_unit_id = -1
	_map._fit_map_to_view()
	await _settle()
	await _save("map_working_unselected")
	var unsel_tile := _work_grid_center(GRID_W, GRID_H) + WORKING_WORKED_OFFSET
	var unsel_bare := _work_grid_center(GRID_W, GRID_H) + WORKING_BARE_OFFSET
	var unsel_frame: Image = await _capture()
	# The ring reaches the worked hex with nothing selected — a mark drawn only for the selected band
	# would leave this frame carrying the badge alone, which is the state Ray reported.
	var unsel_worked_blue := _max_blue_excess(unsel_frame, unsel_tile)
	var unsel_bare_blue := _max_blue_excess(unsel_frame, unsel_bare)
	_assert_map("map_working_unselected — the working's own ring is drawn with NO band selected (blue lean %.3f vs %.3f on the bare hex)"
			% [unsel_worked_blue, unsel_bare_blue],
		unsel_worked_blue - unsel_bare_blue >= WORKING_MARK_BLUE_MARGIN)

	# State "working beside herd" (issue #650) — **THE SIDE-BY-SIDE, AND THE CLAIM RAY IS MAKING.**
	# One selected band working a WOOD working on the left hex and hunting a DEER on the right, so the
	# two webs' full mark sets sit in one frame at one zoom: each wears a ring, a hex outline, a link
	# back to the band's token and a rate pill, differing only in the colour the ring already states.
	# A frame alone cannot say the two are alike, so the marks are probed by colour: each hex must be
	# reached by its OWN web's mark and not by the other's.
	_display_snapshot(_snapshot_working_beside_herd())
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save("map_working_beside_herd")
	var beside_center := _work_grid_center(GRID_W, GRID_H)
	var beside_working: Vector2i = beside_center + WORKING_WORKED_OFFSET
	var beside_herd: Vector2i = beside_center + WORKING_BARE_OFFSET
	_assert_map("map_working_beside_herd — premise: both sources hold a marker slot to dock to",
		_map.secondary_slot_of(_map.secondary_working_key(
			beside_working.x, beside_working.y, WORKING_MATERIAL_WOOD)) >= 0
		and _map.secondary_slot_of(_map.secondary_herd_key(WORKING_BESIDE_HERD_ID)) >= 0)
	var beside_frame: Image = await _capture()
	var working_slate := _closest_mark_distance(beside_frame, beside_working,
		HudStyle.WORK_WOOD)
	var herd_slate := _closest_mark_distance(beside_frame, beside_herd,
		HudStyle.WORK_WOOD)
	var herd_red := _closest_mark_distance(beside_frame, beside_herd, HudStyle.WORK_FOOD)
	var working_red := _closest_mark_distance(beside_frame, beside_working,
		HudStyle.WORK_FOOD)
	_assert_map("map_working_beside_herd — the WORKING wears its material's outline (the selected band's work outline replaces the ring) and the herd does not (%.3f vs %.3f)"
			% [working_slate, herd_slate],
		herd_slate >= working_slate * WORKING_MARK_CONTRAST_MIN)
	_assert_map("map_working_beside_herd — the HERD wears the food outline and the working does not (%.3f vs %.3f)"
			% [herd_red, working_red],
		working_red >= herd_red * WORKING_MARK_CONTRAST_MIN)
	# **AND THE PILL STATES THE WORKING'S OWN ACCOUNT**, through the same fall-through the frame's
	# label is composed by — a working pays a material and no food, so a bare food format prints
	# `+0.00` on a source that is producing.
	var beside_row: Dictionary = (_snapshot_working_beside_herd()["populations"][0]
		["labor_assignments"] as Array)[0]
	var overlays: BandOverlayRenderer = _map._band_overlays
	_assert_map("map_working_beside_herd — the working's pill states its MATERIAL rate, not a food one",
		overlays._yield_label_rate_text(overlays._entry_realized_yield(beside_row), 0.0,
			overlays._entry_materials(beside_row),
			SourceForecast.row_zero_account(beside_row, HudConst.LABOR_KIND_EXTRACT), true)
			== WORKING_BESIDE_PILL_FACE)

	# **THE PAIR'S PARTS KEEP THEMSELVES APART.** Two workings on one hex hold two edge slots, so
	# their rings, pills and links anchor to two points — anchoring to the hex centre would stack both
	# sets on one spot and read as one working. Asserted as a separation wider than a ring's own
	# diameter, which is what "do not overlap" means for the widest part either set draws.
	_display_snapshot(_snapshot_workings(GRID_W, GRID_H,
		[WORKING_MATERIAL_WOOD, WORKING_MATERIAL_STONE]))
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save("map_working_pair_marked")
	var pair_tile := _work_grid_center(GRID_W, GRID_H) + WORKING_WORKED_OFFSET
	var pair_hex: Vector2 = _map._hex_center_wrapped(pair_tile.x, pair_tile.y,
		_map.last_hex_radius, _map.last_origin)
	var wood_mark_slot: int = _map.secondary_slot_of(
		_map.secondary_working_key(pair_tile.x, pair_tile.y, WORKING_MATERIAL_WOOD))
	var stone_mark_slot: int = _map.secondary_slot_of(
		_map.secondary_working_key(pair_tile.x, pair_tile.y, WORKING_MATERIAL_STONE))
	_assert_map("map_working_pair_marked — premise: both workings still hold marker slots (%d, %d)"
			% [wood_mark_slot, stone_mark_slot], wood_mark_slot >= 0 and stone_mark_slot >= 0)
	var wood_anchor: Vector2 = _map.secondary_slot_center(pair_hex, wood_mark_slot, _map.last_hex_radius)
	var stone_anchor: Vector2 = _map.secondary_slot_center(pair_hex, stone_mark_slot, _map.last_hex_radius)
	var ring_diameter: float = _map.last_hex_radius * BandOverlayRenderer.WORKED_RING_FACTOR * 2.0
	_assert_map("map_working_pair_marked — the two workings' anchors clear a ring's diameter (%.1f px apart, ring %.1f)"
			% [wood_anchor.distance_to(stone_anchor), ring_diameter],
		wood_anchor.distance_to(stone_anchor) > ring_diameter)

	# State "working pills" (issue #650) — **RAY'S OWN FRAME, AND THE THREE CLAIMS IT CARRIES.** A
	# worked WOOD and a worked STONE on ADJACENT hexes with the band selected, a worked forage PATCH
	# three columns the other side of it. Read for: three pills of ONE shape, each over its own
	# marker, each stating a figure and no noun — and the ♻ on the wood and the forage and NOT on
	# the rate-0 rock between them.
	_display_snapshot(_snapshot_working_pills())
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save("map_working_pills")
	var pill_center := _work_grid_center(GRID_W, GRID_H)
	var pill_wood: Vector2i = pill_center + WORKING_WORKED_OFFSET
	var pill_stone: Vector2i = pill_center + WORKING_PILL_STONE_OFFSET
	var pill_overlays: BandOverlayRenderer = _map._band_overlays
	# **THE PREMISE, AND IT IS THE NOUN-DROP'S OWN CONDITION.** The pill sheds the material's name
	# only where this working's MARKER drew it (`secondary_slot_of >= 0`), so a frame where either
	# marker was LOD-suppressed or overflowed would be showing the named form and proving nothing.
	var pill_wood_slot: int = _map.secondary_slot_of(
		_map.secondary_working_key(pill_wood.x, pill_wood.y, WORKING_MATERIAL_WOOD))
	var pill_stone_slot: int = _map.secondary_slot_of(
		_map.secondary_working_key(pill_stone.x, pill_stone.y, WORKING_MATERIAL_STONE))
	_assert_map("map_working_pills — premise: both workings' markers drew, which is what lets the pill drop the noun (%d, %d)"
			% [pill_wood_slot, pill_stone_slot],
		pill_wood_slot >= 0 and pill_stone_slot >= 0)
	# **THE NOUN, ASKED OF THE RENDERER AS AN A/B** — a PNG cannot carry it (`+0.30` and `+0.30 wood`
	# are the same badge at map scale), and the pair is what stops "always drop the noun" passing:
	# the marker-less form still names the material, which is the form a far-zoom or overflowed
	# working still gets.
	var pill_wood_rows: Array = [
		{"material_id": WORKING_MATERIAL_WOOD, "amount": WORKING_PILL_WOOD_TAKE}]
	_assert_map("map_working_pills — a working whose marker names the material states the figure alone",
		pill_overlays._yield_label_rate_text(0.0, 0.0, pill_wood_rows,
			WORKING_MATERIAL_WOOD, true) == WORKING_PILL_WOOD_FACE)
	_assert_map("map_working_pills — with no marker to name it, the material names itself as before",
		pill_overlays._yield_label_rate_text(0.0, 0.0, pill_wood_rows,
			WORKING_MATERIAL_WOOD, false) == WORKING_PILL_WOOD_NAMED_FACE)
	# **AND THE ACCOUNT'S ZERO DROPS IT ON THE SAME CONDITION.** A pill that shed the noun off the
	# rate and kept it on the zero would name the account only on the turns the working produced
	# nothing, which is the one reading that arm exists to make honest.
	_assert_map("map_working_pills — a marked working that took nothing states a bare zero, its marker carrying the account",
		pill_overlays._yield_label_rate_text(0.0, 0.0, [], WORKING_MATERIAL_STONE, true)
			== WORKING_PILL_STONE_ZERO_FACE)
	_assert_map("map_working_pills — an unmarked working's zero still names its material",
		pill_overlays._yield_label_rate_text(0.0, 0.0, [], WORKING_MATERIAL_STONE, false)
			== WORKING_PILL_STONE_ZERO_NAMED_FACE)
	# **THE TWO FOOD WEBS ARE UNTOUCHED BY THE FLAG**, which is the half Ray fenced off: a patch's
	# food figure never wore a noun, and FODDER's word is not a material's name and must survive a
	# caller that happens to pass the flag.
	_assert_map("map_working_pills — a food rate is the same figure whatever the marker says",
		pill_overlays._yield_label_rate_text(WORKING_PILL_FORAGE_TAKE, 0.0, [],
			SourceForecast.YIELD_ACCOUNT_FOOD, true) == WORKING_PILL_FORAGE_FACE
		and pill_overlays._yield_label_rate_text(WORKING_PILL_FORAGE_TAKE, 0.0, [],
			SourceForecast.YIELD_ACCOUNT_FOOD, false) == WORKING_PILL_FORAGE_FACE)
	_assert_map("map_working_pills — fodder keeps its WORD, which is an account's name and not a material's",
		pill_overlays._yield_label_rate_text(0.0, FODDER_FIELD_RATE, [],
			SourceForecast.YIELD_ACCOUNT_FOOD, true) == WORKING_PILL_FODDER_FACE)
	# **THE ♻ IS THE GROUND'S ANSWER, NOT THE FLOOR'S** (issue #650). Both assignments carry
	# `WORK_PEAK_FLOOR`, so the floor alone says `♻` for both — which is exactly what the map drew
	# on a rate-0 quarry before the fork. The pair is the claim: same floor, one mark.
	var pill_wood_row := pill_overlays._working_row(pill_wood, WORKING_MATERIAL_WOOD)
	var pill_stone_row := pill_overlays._working_row(pill_stone, WORKING_MATERIAL_STONE)
	_assert_map("map_working_pills — premise: the floor alone would mark BOTH workings renewable",
		FoodIcons.for_floor_zone(SourceForecast.floor_zone(WORK_PEAK_FLOOR))
			== FoodIcons.FLOOR_ZONE_ICONS[SourceForecast.FLOOR_ZONE_PEAK])
	_assert_map("map_working_pills — the renewing WOOD wears the floor's own mark",
		HudDepositVocab.floor_mark(pill_wood_row, WORK_PEAK_FLOOR)
			== FoodIcons.for_floor_zone(SourceForecast.floor_zone(WORK_PEAK_FLOOR)))
	_assert_map("map_working_pills — the rate-0 STONE wears NO mark, a quarry having no peak to sit on",
		HudDepositVocab.floor_mark(pill_stone_row, WORK_PEAK_FLOOR)
			== HudDepositVocab.FLOOR_MARK_NONE)
	# State "working pills crowded" (issue #650) — **TWO SOURCES ON ONE HEX, TWO ROWS, TWO LEADER
	# LINES.** The same two workings in the two edge slots of ONE hex, at a zoom where the markers are
	# ~55px apart. This is the crowding the whole rework exists for.
	#
	# ⛔ **THE PILLS THIS FRAME WAS BUILT FOR ARE GONE, AND SO IS THE LIFT BEFORE THEM.** It first
	# asserted a placement pass that raised the second pill clear of the first (Ray, on the frame it
	# shipped on: *"having 1 way up there is worse then letting them overlapp a bit. I would move the
	# pill back down"*), then asserted the accepted overlap that replaced it — two ~90px plates
	# touching over markers ~55px apart, which is the arithmetic that finally moved the rates OFF the
	# map into the work bar. **Neither claim has a subject any more.** What survives is the half
	# both cuts rested on and that the leader lines now rest on: each source keeps its OWN anchor, at
	# its own marker's slot centre, never at the shared hex centre — which is what stops two rows
	# pointing at one point and reading as one working.
	_display_snapshot(_snapshot_workings(WORKING_CROWDED_GRID_W, WORKING_CROWDED_GRID_H,
		[WORKING_MATERIAL_WOOD, WORKING_MATERIAL_STONE]))
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save("map_working_pills_crowded")
	# **THE PREMISE IS THE ZOOM**, and it is stated with the measured radius in it: below the detail
	# gate every marker vanishes and this frame would be showing an empty hex rather than two pills
	# keeping apart. `map_working_farzoom` makes the same claim from the other side.
	_assert_map("map_working_pills_crowded — premise: the fitted radius %.1f is still above the detail gate %.1f, so both markers draw"
			% [_map.last_hex_radius, MAP_VIEW.ICON_MIN_DETAIL_RADIUS],
		_map.last_hex_radius >= MAP_VIEW.ICON_MIN_DETAIL_RADIUS)
	_assert_working_slots("map_working_pills_crowded", WORKING_CROWDED_GRID_W,
		WORKING_CROWDED_GRID_H, [WORKING_MATERIAL_WOOD, WORKING_MATERIAL_STONE],
		[WORKING_MATERIAL_WOOD, WORKING_MATERIAL_STONE])
	var crowded_tile := _work_grid_center(WORKING_CROWDED_GRID_W, WORKING_CROWDED_GRID_H) \
		+ WORKING_WORKED_OFFSET
	# **TWO ROWS, ONE HEX**: both workings produce a row of their own and both name the shared hex, so the
	# work outline splits that hex's perimeter between them rather than drawing one arc.
	var crowded_rows: Dictionary = _rows_by_key(pill_overlays.source_rows())
	var crowded_wood_row: Dictionary = crowded_rows.get(
		_map.secondary_working_key(crowded_tile.x, crowded_tile.y, WORKING_MATERIAL_WOOD), {})
	var crowded_stone_row: Dictionary = crowded_rows.get(
		_map.secondary_working_key(crowded_tile.x, crowded_tile.y, WORKING_MATERIAL_STONE), {})
	_assert_map("map_working_pills_crowded — premise: both workings on the shared hex produce a row of their own",
		not crowded_wood_row.is_empty() and not crowded_stone_row.is_empty())
	_assert_map("map_working_pills_crowded — the two rows name ONE hex and two different kinds of work",
		crowded_wood_row.get("tile") == crowded_stone_row.get("tile")
		and crowded_wood_row.get("ring_kind") != crowded_stone_row.get("ring_kind"))
	# **AND THE ROWS KEEP THEIR OWN RATES.** Two sources crowded onto one hex used to be two plates
	# inking one continuous dark shape; as rows they are two lines with two figures, and each states
	# the account its own material pays into.
	_assert_map("map_working_pills_crowded — each row states its own rate rather than sharing one (%s / %s)"
			% [String(crowded_wood_row.get("rate_text", "")),
				String(crowded_stone_row.get("rate_text", ""))],
		String(crowded_wood_row.get("rate_text", "")) != ""
		and String(crowded_stone_row.get("rate_text", "")) != "")

## ---- THE WORK OVERLAY (docs/plan_work_trails.md) -----------------------------------------------
##
## The selected band's outline arcs, trails, goods, attention marks, token ring and work bar. The bar is a
## Control, and **the states above cannot judge it**: they render at `DEFAULT_CANVAS_SIZE`, where the
## project's `canvas_items` stretch puts every Control on screen at 0.52× (see `SOURCE_LIST_WINDOW_SIZE`).
## These render at 1:1 and ask the claims a picture cannot carry of the row model and the bar's arithmetic.

## The band's own working, on a free hex one column east of the camp: this fixture's only MATERIAL
## account, which is what makes the footer's total more than one number.
const SOURCE_LIST_WOOD_TILE := Vector2i(BAND_X + 1, BAND_Y)
const SOURCE_LIST_WOOD_CREW := 3
## What that crew banked this turn — a magnitude, not a sentinel. It is what the row's rate states.
const SOURCE_LIST_WOOD_TAKE := 0.30

## The extra sources the PAGED fixture adds, one row per tile: enough to carry the band past
## a busy band (ten and more worked sources). The rates DESCEND and are all distinct, so the
## sort's "non-increasing headline" claim has something to order; the three that overdraw are what
## give the attention block more than one row to lift onto page 1.
const PAGED_EXTRA_SOURCES := [
	{"tile": Vector2i(5, 5), "rate": 0.44, "overdraws": true},
	{"tile": Vector2i(6, 4), "rate": 0.38, "overdraws": false},
	{"tile": Vector2i(7, 9), "rate": 0.33, "overdraws": true},
	{"tile": Vector2i(10, 9), "rate": 0.25, "overdraws": false},
	{"tile": Vector2i(12, 8), "rate": 0.18, "overdraws": true},
	{"tile": Vector2i(4, 7), "rate": 0.12, "overdraws": false},
]
const PAGED_EXTRA_CREW := 2
## The busy band's extras: a far party, a stone working on the wood hex, and the camp-side kinds.
const WORK_BUSY_PARTY_WORKERS := 2
const WORK_BUSY_STONE_CREW := 2
const WORK_BUSY_STONE_TAKE := 0.2
const WORK_BUSY_ROADWORK_KIND := "roadwork"
const WORK_BUSY_ROAD_CREW := 2
const WORK_BUSY_SCOUT_CREW := 1
const WORK_BUSY_BENCH_CREW := 3
const WORK_BUSY_IDLE := 4
## The ring and the bar are asked of at least this many sources on the busy band.
const WORK_BUSY_MIN_SOURCES := 10

## ---- THE CREW THAT OUTGREW ITS GROUND ----------------------------------------------------------
##
## ⛔ **THE GROUND IS SHRUNK UNDER A STANDING CREW, NEVER OVER-ASSIGNED.** Every web's compose sheet
## caps its stepper at exactly the ceiling `SourceForecast.crew_is_wasted` measures against, so an
## over-assignment cannot be MADE on a sheet and a fixture staged that way would prove nothing about
## the state a player actually reaches. What is staged instead is Ray's own case: a stand cut back
## under the cutters already on it, which no stepper can gate.
##
## ⛔ **TWO HEXES CARRYING THE IDENTICAL GROUND, DIFFERING ONLY IN CREW.** That is what makes the
## pair a control: one is staffed PAST what the stand can use and the other EXACTLY at it, so the only
## thing the flag can be reading is the crew. Two different stands would leave *the ground is
## different* as a second explanation for the two answers.
const SOURCE_LIST_WORN_TILE := Vector2i(BAND_X, BAND_Y + 1)
const SOURCE_LIST_FIT_TILE := Vector2i(BAND_X + 2, BAND_Y)

## What one cutter moves in a turn on these two (`ForagePatchState.perWorkerBiomass`'s deposit twin).
## The baseline `_working_deposit` states none — a working the client was never sent a rate for —
## which is why every OTHER working in this harness is `CUTTERS_UNCAPPED` and unaffected by this pair.
const SOURCE_LIST_WORN_PER_WORKER := 2.2

## The stand after it was cut back: a `deadfall` wood working whose stock has come down near its
## composed floor, so the room next turn is worth about five BARE cutters. **A REAL WORKING, not a
## sentinel** — the seam still pays, and the row still states a rate.
const SOURCE_LIST_WORN_STOCK := 311.0
const SOURCE_LIST_WORN_TAKE := 0.18

## ⛔ **THE SIM'S GEARED CAP ON THAT GROUND** (`LaborAssignment.usefulCutters`, issue #663) — what the
## band's kit lets three cutters take, BELOW the bare quotient of the room over `perWorkerBiomass`.
## That gap is the whole claim: a row measuring the bare quotient cannot flag the crew below, and one
## measuring the published cap does. Asserted as a premise rather than trusted.
const SOURCE_LIST_WORN_USEFUL := 3

## …and the hands beyond what that ground can use. The fixture's crew is the published cap PLUS this,
## so the overstaffed row is overstaffed BY CONSTRUCTION and still inside the bare quotient.
const SOURCE_LIST_WASTED_HANDS := 2
## How many ACCOUNTS the footer's total has to name before "it is not a sum across accounts" says
## anything at all — on a single-account band that claim passes vacuously.
const MULTI_ACCOUNT_MIN := 2

## Two materials on one source, for the RATE COLUMN'S ELIDE. Ids from `core_sim/src/data/materials.json`
## (the same rule the deposit fixtures follow — a row the server could not publish proves nothing):
## `hide` and `fibre` are both shipped, and a hunt really does pay both off one carcass. The material
## arm states EVERY material by design, so this is the widest a rate cell can honestly get.
const RATE_OVERRUN_MATERIALS := [
	{"material_id": "hide", "amount": 0.22},
	{"material_id": "fibre", "amount": 0.10},
]

## The character a build badge must NOT wear any more (issue #650): the meter is the ring's ARC, and a
## percent on the plate answered the wrong question. Named because an ABSENCE is being asserted.
const BADGE_PERCENT_MARK := "%"

## The mid-Cultivate patch's third twin, and the one this arc had to stage honestly: a rung in flight
## whose meter the WIRE says is going backwards. `build_is_stalled` answers `true` for it through
## `build_pace`, which is the only honest way left to reach a stalled build at a non-zero meter.
const BUILD_ARC_ROT_TILE := Vector2i(BAND_X, BAND_Y + 2)
const BUILD_ARC_ROT_CREW := 2
const BUILD_ARC_ROT_RATE := 0.22
## Its meter, deliberately UNLIKE the 42% one beside it, so the two arcs differ in sweep as well as in
## colour — the frame's whole job is that two builds can be told apart at a glance.
const BUILD_ARC_ROT_PROGRESS := 0.75
## The FINITE estimate stamped on the healthy build of this frame. **Without it the wire's own
## default (`buildTurnsRemaining = -1`, no estimate) reaches the row and the cell renders a SENTINEL
## face** — a reachable state, but it left the ordinary countdown, the very reading that replaced the
## `%` on the marker, absent from every frame and every assertion in the run.
const BUILD_ARC_TURNS := 7
## How many times closer the ROTTING source's hex must come to `HudStyle.DANGER` than the hex of the
## build beside it, which draws the same arc in its own web's green. `_closest_mark_distance`'s ratio
## idiom (see `WORKING_MARK_CONTRAST_MIN`): an absolute tolerance cannot be tuned for a mark drawn at
## an alpha over terrain, but a CONTRAST inside one frame needs none. Measured on the shipped frame at
## **11.4×** (0.024 on the rotting hex against 0.274 on the building one); this sits well under it.
const BUILD_ARC_CONTRAST_MIN := 2.5
## Guards the reported RATIO against a division by zero on a hex that hit the mark's colour exactly.
## It bounds only the number printed in the label; the assertion itself is a multiplication.
const MARK_DISTANCE_FLOOR := 0.0001

## One band working SIX sources across all three webs — the two food webs of `_snapshot_work` plus a
## WOOD working, which is what puts a second ACCOUNT in the footer's total. The forage/hunt half is
## untouched, so these rows carry the same figures `map_band_work` has always rendered.
func _snapshot_work_overlay() -> Dictionary:
	var snap := _snapshot_work()
	var assignments: Array = snap["populations"][0]["labor_assignments"]
	assignments.append({
		"kind": HudConst.LABOR_KIND_EXTRACT,
		"workers": SOURCE_LIST_WOOD_CREW,
		"target_x": SOURCE_LIST_WOOD_TILE.x, "target_y": SOURCE_LIST_WOOD_TILE.y,
		"material": WORKING_MATERIAL_WOOD,
		"floor": WORK_PEAK_FLOOR,
		SourceForecast.ASSIGNMENT_MATERIAL_YIELD_KEY: [
			{"material_id": WORKING_MATERIAL_WOOD, "amount": SOURCE_LIST_WOOD_TAKE},
		],
	})
	# **AND THE WASTED-CREW PAIR** — one stand cut back under the crew standing on it, beside the SAME
	# stand crewed at exactly what it can use. The pair is what tells *this crew is too big* apart from
	# *this row is crewed*, and without the second half the claim would pass on a renderer that flagged
	# every crewed source in the game.
	assignments.append(_worn_working_assignment(SOURCE_LIST_WORN_TILE,
		_worn_cap() + SOURCE_LIST_WASTED_HANDS))
	assignments.append(_worn_working_assignment(SOURCE_LIST_FIT_TILE, _worn_cap()))
	# The working the map draws is the one the SNAPSHOT carries, never one a labor row asserts — the
	# `(tile, material)` join `compute_worked_workings` makes.
	snap["deposits"] = [_working_deposit(SOURCE_LIST_WOOD_TILE, WORKING_MATERIAL_WOOD),
		_worn_working(SOURCE_LIST_WORN_TILE), _worn_working(SOURCE_LIST_FIT_TILE)]
	return snap

## **THE STAND CUT BACK TO A HAIR ABOVE ITS FLOOR** — `_working_deposit`'s wood row with its stock
## drawn down and a per-cutter rate stated, which is what gives it a real ceiling at all. Both hexes
## of the pair get this same ground; only their crews differ.
func _worn_working(tile: Vector2i) -> Dictionary:
	var deposit := _working_deposit(tile, WORKING_MATERIAL_WOOD)
	deposit["per_worker_biomass"] = SOURCE_LIST_WORN_PER_WORKER
	deposit["actual_take"] = SOURCE_LIST_WORN_TAKE
	deposit["stock"] = SOURCE_LIST_WORN_STOCK
	deposit["reachable"] = SOURCE_LIST_WORN_STOCK
	return deposit

## **THE PUBLISHED CEILING FOR THAT GROUND** — what each `extract` row on the pair carries on the
## wire. Both crews below are sized from it, so the overstaffed row is overstaffed BY CONSTRUCTION and
## the fully-staffed one sits exactly on it.
func _worn_cap() -> int:
	return SOURCE_LIST_WORN_USEFUL

## **THE BARE QUOTIENT** the overlay used to measure against — the room above the row's floor over the
## bare `perWorkerBiomass`, rounded up. The premise's oracle, never the flag's.
func _worn_bare_cap() -> int:
	var deposit := _worn_working(SOURCE_LIST_WORN_TILE)
	return ceili(HudDepositVocab.room_next_turn(deposit, WORK_PEAK_FLOOR)
		/ HudDepositVocab.per_worker_biomass_of(deposit))

## One `extract` row on one of that pair, at a stated crew.
func _worn_working_assignment(tile: Vector2i, crew: int) -> Dictionary:
	return {
		"kind": HudConst.LABOR_KIND_EXTRACT,
		"workers": crew,
		"target_x": tile.x, "target_y": tile.y,
		"material": WORKING_MATERIAL_WOOD,
		"floor": WORK_PEAK_FLOOR,
		HudDepositVocab.ASSIGNMENT_USEFUL_CUTTERS_KEY: SOURCE_LIST_WORN_USEFUL,
		SourceForecast.ASSIGNMENT_MATERIAL_YIELD_KEY: [
			{"material_id": WORKING_MATERIAL_WOOD, "amount": SOURCE_LIST_WORN_TAKE},
		],
	}

## …and the same band with `PAGED_EXTRA_SOURCES` bolted on: a busy band, ten and more sources. Each extra
## is a forage patch with its own food SITE, for `map_band_work`'s reason: the site picks the marker's
## face and its row's icon (a worked tile with no site gets the generic forage face, #979).
func _snapshot_work_busy() -> Dictionary:
	var snap := _snapshot_work_overlay()
	var assignments: Array = snap["populations"][0]["labor_assignments"]
	var sites: Array = snap["food_modules"]
	for extra_variant in PAGED_EXTRA_SOURCES:
		var extra: Dictionary = extra_variant
		var tile: Vector2i = extra["tile"]
		assignments.append({
			"kind": SourceForecast.LABOR_KIND_FORAGE, "workers": PAGED_EXTRA_CREW,
			"target_x": tile.x, "target_y": tile.y, "floor": WORK_PEAK_FLOOR,
			"actual_yield": float(extra["rate"]), "sustainable_yield": float(extra["rate"]),
			"realized_yield": float(extra["rate"]), "overdraws": bool(extra["overdraws"]),
		})
		sites.append({"x": tile.x, "y": tile.y, "module": "berry_patch", "kind": "forage"})
	# THE FAR PARTY: the farthest extra is worked by a posted party, not a local crew.
	var farthest: Dictionary = assignments[assignments.size() - 1]
	farthest["party_workers"] = WORK_BUSY_PARTY_WORKERS
	# TWO JOBS ON ONE HEX: a stone working beside the wood one, so the hex's perimeter is split in two.
	assignments.append({
		"kind": HudConst.LABOR_KIND_EXTRACT, "workers": WORK_BUSY_STONE_CREW,
		"target_x": SOURCE_LIST_WOOD_TILE.x, "target_y": SOURCE_LIST_WOOD_TILE.y,
		"material": WORKING_MATERIAL_STONE, "floor": WORK_PEAK_FLOOR,
		SourceForecast.ASSIGNMENT_MATERIAL_YIELD_KEY: [
			{"material_id": WORKING_MATERIAL_STONE, "amount": WORK_BUSY_STONE_TAKE}],
	})
	(snap["deposits"] as Array).append(_working_deposit(SOURCE_LIST_WOOD_TILE, WORKING_MATERIAL_STONE))
	# THE CAMP-SIDE KINDS: roads, scouts, the bench and idle hands, so the ring and the bar carry them all.
	assignments.append({"kind": WORK_BUSY_ROADWORK_KIND, "workers": WORK_BUSY_ROAD_CREW})
	assignments.append({"kind": HudConst.LABOR_KIND_SCOUT, "workers": WORK_BUSY_SCOUT_CREW})
	var busy_band: Dictionary = snap["populations"][0]
	busy_band[HudCraftingVocab.BAND_BENCH_KEY] = {HudCraftingVocab.BENCH_WORKERS_KEY: WORK_BUSY_BENCH_CREW}
	busy_band["idle_workers"] = WORK_BUSY_IDLE
	return snap

## **THE BUILD ARC'S A/B/C, IN ONE FRAME**: the mid-Cultivate patch of `_snapshot_work_ready` (a rung
## in flight, staffed, drawing its meter as an arc in its own web's colour), the wolf pack beside it
## (worked, no rung offered and none under way — the CONTROL), and a third patch whose build the WIRE
## says is rotting, which wears the `⚠` face and a DANGER arc.
##
## **FACTION KNOWLEDGE IS DELIBERATELY NOT PUSHED HERE**, unlike `map_worked_ready`: with it, sources
## that can merely CLIMB wear a ⌃ verb glyph too, and the control's claim is that its badge carries no
## verb glyph AT ALL. Without knowledge the only verb glyphs in the frame are the two builds.
func _snapshot_build_arc() -> Dictionary:
	var snap := _snapshot_work_ready()
	var assignments: Array = snap["populations"][0]["labor_assignments"]
	assignments.append({
		"kind": SourceForecast.LABOR_KIND_FORAGE, "workers": BUILD_ARC_ROT_CREW,
		"target_x": BUILD_ARC_ROT_TILE.x, "target_y": BUILD_ARC_ROT_TILE.y,
		"floor": WORK_PEAK_FLOOR, "improvement": SourceForecast.IMPROVEMENT_CULTIVATE,
		"overdraws": false,
		"actual_yield": BUILD_ARC_ROT_RATE, "sustainable_yield": BUILD_ARC_ROT_RATE,
		"realized_yield": BUILD_ARC_ROT_RATE,
	})
	(snap["food_modules"] as Array).append({
		"x": BUILD_ARC_ROT_TILE.x, "y": BUILD_ARC_ROT_TILE.y,
		"module": "berry_patch", "kind": "forage"})
	var rotting := {
		"x": BUILD_ARC_ROT_TILE.x, "y": BUILD_ARC_ROT_TILE.y,
		"ecology_phase": "thriving",
		"is_cultivated": false, "is_field": false,
		"current_rung": RUNG_FX.patch_rung_key(false, false),
		"cultivation_progress": BUILD_ARC_ROT_PROGRESS,
		"sow_site_refusal": "",
		# **THE WIRE'S OWN ROT VERDICT** — the sentinel, never a literal, and never a client-side
		# inference about the staffing (see `SourceForecast`'s `BUILD_UNSTAFFED_SLIDING` retirement).
		SourceForecast.FORECAST_BUILD_TURNS_KEY: SourceForecast.BUILD_TURNS_ROTS,
		"composition": [{"species": "wild_emmer", "display_name": "Wild Emmer",
			"share": 1.0, "can_cultivate": true, "can_sow": false}],
	}
	_stamp_patch_owner(rotting, HudConst.PLAYER_FACTION_ID)
	(snap["forage_patches"] as Array).append(rotting)
	# **AND THE HEALTHY BUILD GETS A FINITE ESTIMATE, so this frame carries all three faces** — a real
	# countdown, the rot sentinel above, and a worked source building nothing. It is stamped HERE
	# rather than in `_snapshot_work_ready`, which the `map_worked_ready` / `map_worked_unstaffed` A/B
	# is measured against and which must not move.
	for patch_variant in snap["forage_patches"]:
		var patch: Dictionary = patch_variant
		if int(patch.get("x", -1)) == WORK_CULTIVATE_X \
				and int(patch.get("y", -1)) == WORK_CULTIVATE_Y:
			patch[SourceForecast.FORECAST_BUILD_TURNS_KEY] = BUILD_ARC_TURNS
	return snap

## The rung half of a source's badge FACE this frame, off the renderer's ONE producer
## (`BandOverlayRenderer.badge_rung`). `""` where the source is merely worked — which is a real answer
## and is asserted as one, so the badge ENTRY is checked separately wherever an absence is the claim.
## A quote reduced to what the DECODER emits (`dict/subsistence.rs`): the rung key and its per-quote numbers,
## and none of the catalog's verb / order / traits / lesson / gate keys, which `RungQuotes.enrich_sources`
## joins on afterwards. A fixture quote carries them already (`RUNG_FX` stamps), so they are stripped.
const WIRE_QUOTE_KEYS := ["rung_key", "reached", "progress", "work_done", "work_cost", "site_refusal",
	"food_yield", "fodder", "upkeep_demand", "can_climb", "food_payoff", "yield_ratio", "fodder_payoff"]

func _wire_shaped_quotes(quotes_variant: Variant) -> Array:
	var out: Array = []
	if not (quotes_variant is Array):
		return out
	for quote_variant in (quotes_variant as Array):
		if not (quote_variant is Dictionary):
			continue
		var wire_quote := {}
		for key in WIRE_QUOTE_KEYS:
			if (quote_variant as Dictionary).has(key):
				wire_quote[key] = (quote_variant as Dictionary)[key]
		out.append(wire_quote)
	return out

## The worked-ready snapshot with the three worked sources' HELD rungs set, stamped and displayed.
## `a_tended` / `a_farm` set patch A's rung; `b_sow` is B's Farm meter (a live build above its held step);
## `deer_pen` / `deer_tier` set the deer's rung.
func _display_held(a_tended: bool, a_farm: bool, b_building_farm: bool, b_sow: float,
		deer_pen: bool, deer_tier: String) -> bool:
	var snap := _snapshot_work_ready()
	for patch_variant in snap["forage_patches"]:
		var patch: Dictionary = patch_variant
		if int(patch.get("x", -1)) == FORAGE_A_X:
			patch["is_cultivated"] = a_tended or a_farm
			patch["is_field"] = a_farm
		elif int(patch.get("x", -1)) == WORK_CULTIVATE_X:
			patch["is_cultivated"] = b_building_farm
			patch["cultivation_progress"] = 1.0 if b_building_farm else 0.42
			patch["field_progress"] = b_sow
			patch["sow_site_refusal"] = ""
			patch["composition"] = [{"species": "wild_emmer", "display_name": "Wild Emmer",
				"share": 1.0, "can_cultivate": true, "can_sow": true}]
			patch.erase("current_rung")
		patch.erase("current_rung")
	for entry_variant in snap["populations"][0]["labor_assignments"]:
		var entry: Dictionary = entry_variant
		if String(entry.get("kind", "")) == "forage" and int(entry.get("target_x", -1)) == WORK_CULTIVATE_X:
			entry["improvement"] = "sow" if b_building_farm else "cultivate"
	for herd_variant in snap["herds"]:
		var herd: Dictionary = herd_variant
		if String(herd.get("id", "")) == "game_deer_07":
			herd["corralled"] = deer_pen
			herd["size_tier"] = deer_tier
			herd.erase("current_rung")
	_display_snapshot(snap)
	_map.set_faction_knowledge({"cultivation": 1.0, "seed_selection": 1.0, "herding": 1.0, "penning": 1.0})
	return true

func _held_frame(frame_name: String) -> void:
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save(frame_name)

func _held_entry(patch_a: bool) -> Dictionary:
	var key: String = _map.secondary_food_key(FORAGE_A_X, FORAGE_A_Y) if patch_a \
		else _map.secondary_food_key(WORK_CULTIVATE_X, WORK_CULTIVATE_Y)
	return _map._band_overlays._badge_entry_for(key)

func _held_herd_entry() -> Dictionary:
	return _map._band_overlays._badge_entry_for(_map.secondary_herd_key("game_deer_07"))

## A marker's held-step claim: it carries a glyph and (when `label` is stated) that label, and a live build above it
## puts the arc on the same marker. An empty `label` only requires one to be present.
func _assert_held(claim: String, entry: Dictionary, label: String, building: bool, check_label: bool = true) -> void:
	var glyph := String(entry.get(BandOverlayRenderer.HELD_MARK_GLYPH_KEY, ""))
	var held_label := String(entry.get(BandOverlayRenderer.HELD_MARK_LABEL_KEY, ""))
	_assert_map("map_held -- %s (glyph `%s`, label `%s`)" % [claim, glyph, held_label],
		glyph != "" and held_label != ""
		and (not check_label or label == "" or held_label == label)
		and (String(entry.get("building_glyph", "")) != "") == building)

## Zoom to the close rung the player works at and centre `tile`, so a mark's LEGIBILITY can be judged at the
## size it is drawn at in play rather than at the fit-the-map zoom, where every marker is a few pixels.
func _zoom_on(tile: Vector2i) -> void:
	_map.set_zoom_factor(MAP_VIEW.MAX_ZOOM_FACTOR * HELD_CLOSE_ZOOM_SHARE)
	await _settle()
	for _pass in 3:
		var tile_center: Vector2 = _map._hex_center_wrapped(tile.x, tile.y, _map.last_hex_radius, _map.last_origin)
		_map.pan_offset += _map._get_adjusted_viewport_size() * 0.5 - tile_center
		_map._clamp_pan_offset()
		_map.queue_redraw()
		await _settle()

const HELD_CLOSE_ZOOM_SHARE := 0.5

func _badge_face(key: String) -> String:
	var overlays: BandOverlayRenderer = _map._band_overlays
	return String(overlays.badge_rung(overlays._badge_entry_for(key))[
		BandOverlayRenderer.BADGE_RUNG_TEXT])

## The stretch scale this frame is being captured at — window ÷ logical viewport, under the project's
## `canvas_items` stretch. 1.0 means a Control is captured at the size a player sees it; see
## `SOURCE_LIST_WINDOW_SIZE` for why anything else makes a legibility judgment worthless.
func _canvas_stretch_scale() -> float:
	return float(get_window().size.x) / maxf(get_viewport().get_visible_rect().size.x, 1.0)

## The busy band: ten and more worked sources, a hex with two jobs, a far party, every camp-side kind. Asks
## the claims a picture cannot carry, and renders the highlight, the pin and the eye.
func _work_overlay_busy_states() -> void:
	_display_snapshot(_snapshot_work_busy())
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save("map_work_trails_busy")
	var overlays: BandOverlayRenderer = _map._band_overlays
	# A COPY: the renderer clears its own array at the head of every draw.
	var rows: Array = overlays.source_rows().duplicate()
	_assert_map("map_work_trails_busy — a busy band yields a row per source (%d rows)" % rows.size(),
		rows.size() >= WORK_BUSY_MIN_SOURCES)
	var every_row_whole := true
	for row_variant in rows:
		var row: Dictionary = row_variant
		if int(row.get("wanted", 0)) <= 0 or not row.has("hex") or String(row.get("ring_kind", "")) == "":
			every_row_whole = false
	_assert_map("map_work_trails_busy — every row carries a wanted crew, a hex and a kind", every_row_whole)
	var tile_jobs: Dictionary = {}
	var party_rows := 0
	for row_variant in rows:
		var row: Dictionary = row_variant
		tile_jobs[row["tile"]] = int(tile_jobs.get(row["tile"], 0)) + 1
		if bool(row.get("party", false)):
			party_rows += 1
	var shared_hexes := 0
	for tile in tile_jobs:
		if int(tile_jobs[tile]) > 1:
			shared_hexes += 1
	_assert_map("map_work_trails_busy — a hex carries two jobs (%d) and a far party is flagged (%d)"
			% [shared_hexes, party_rows], shared_hexes >= 1 and party_rows >= 1)
	var kinds: Array = overlays.work_kinds()
	var kind_ids: Array[String] = []
	for kind_variant in kinds:
		kind_ids.append(String((kind_variant as Dictionary)["id"]))
	_assert_map("map_work_trails_busy — the ring carries food, both materials and every camp-side kind (%s)"
			% ",".join(PackedStringArray(kind_ids)),
		kind_ids.has("food") and kind_ids.has(WORKING_MATERIAL_WOOD) and kind_ids.has(WORKING_MATERIAL_STONE)
		and kind_ids.has("craft") and kind_ids.has("roads") and kind_ids.has("scout") and kind_ids.has("idle"))
	var worker_sum := 0
	for row_variant in rows:
		worker_sum += int((row_variant as Dictionary)["workers"])
	var source_hands := 0
	for kind_variant in kinds:
		var kind: Dictionary = kind_variant
		if kind["id"] == "food" or kind["id"] == WORKING_MATERIAL_WOOD or kind["id"] == WORKING_MATERIAL_STONE:
			source_hands += int(kind["hands"])
	_assert_map("map_work_trails_busy — the chips' source hands add up to the rows' crews (%d / %d)"
			% [source_hands, worker_sum], source_hands == worker_sum)
	_assert_map("map_work_trails_busy — the selected band's sources wear the outline, not the ring (%d keys)"
			% overlays._selected_source_keys.size(), overlays._selected_source_keys.size() >= WORK_BUSY_MIN_SOURCES)
	# THE PANEL'S GROUPS: the map sends one kind of work each, for the band it has selected.
	var sent: Array = []
	var on_groups := func(data: Dictionary) -> void: sent.append(data)
	_map.work_groups_changed.connect(on_groups)
	var kind_count := kinds.size()
	_map._work_groups_sent = 0
	_map.queue_redraw()
	await _settle()
	_map.work_groups_changed.disconnect(on_groups)
	var sent_count := (sent.back()["kinds"] as Array).size() if not sent.is_empty() else -1
	_assert_map("map_work_trails_busy — the map sends every kind (%d of %d) for the selected band"
			% [sent_count, kind_count], kind_count > 0 and sent_count == kind_count
		and int(sent.back()["band"]) == BAND_ENTITY)
	# THE ANIMATION LAYER ticks only while there is something to animate.
	_assert_map("map_work_trails_busy — the trails layer is processing while a band is selected",
		_map._work_trails.is_processing() and _map._work_trails.visible)
	# HOVER A CHIP: everything of another kind drops to the dim alpha.
	_map.hover_work_kind("food")
	await _settle()
	await _save("map_work_trails_focus")
	_assert_map("map_work_trails_busy — hovering the food chip highlights food",
		_map.work_highlight_kind() == "food")
	_map.hover_work_kind("")
	_map.pin_work_kind(WORKING_MATERIAL_WOOD)
	_assert_map("map_work_trails_busy — a click pins a kind, and the pin outlives the pointer",
		_map.work_highlight_kind() == WORKING_MATERIAL_WOOD)
	_map.pin_work_kind(WORKING_MATERIAL_WOOD)
	_assert_map("map_work_trails_busy — clicking the pinned chip again clears it",
		_map.work_highlight_kind() == "")
	# THE WORK SWITCH, OFF: no outline, trail, dot, mark or ring; kept in a scratch prefs file.
	ClientSettings.config_path_override = EXCHANGE_PREFS_PATH
	ClientSettings.set_map_toggle(MapToggles.WORK_OVERLAY, false)
	await _settle()
	await _save("map_work_trails_off")
	_assert_map("map_work_trails_busy — with Work off the trails layer is off",
		_map.work_overlay_hidden and not _map._work_trails.visible and not _map._work_trails.is_processing())
	ClientSettings.set_map_toggle(MapToggles.WORK_OVERLAY, true)
	await _settle()
	_assert_map("map_work_trails_busy — Work on again brings the overlay back",
		_map._work_trails.visible and _map._work_trails.is_processing())
	ClientSettings.config_path_override = ""
	# A BAND SWITCH forgets the pinned chip; it belonged to the old band.
	_map.pin_work_kind("food")
	_map.selected_unit_id = -1
	_assert_map("map_work_trails_busy — deselecting the band clears the pinned chip",
		_map.work_highlight_kind() == "")
	_map.selected_unit_id = BAND_ENTITY
	await _settle()
	# BUILDERS ARE THE SOURCE'S: two bands on one source with 2 builders read 2 on the card and on the chip.
	var shared_build := {
		WorkOverlayModel.ROW_KEY: "herd:1", WorkOverlayModel.ROW_JOB: SourceForecast.LABOR_KIND_HUNT,
		WorkOverlayModel.ROW_RING_KIND: "food", WorkOverlayModel.ROW_WORKERS: 3, WorkOverlayModel.ROW_WANTED: 4,
		WorkOverlayModel.ROW_BUILD_CREW: 2, WorkOverlayModel.ROW_BUILD_WANTED: 2,
		WorkOverlayModel.ROW_BUILDING: true, WorkOverlayModel.ROW_BAND_SELECTED: true,
	}
	var other_band := shared_build.duplicate()
	other_band[WorkOverlayModel.ROW_WORKERS] = 1
	var crew_row := HexCardRows._row(HudHexCardVocab.ROW_KIND_HERD, null, "", "Hunt")
	HexCardRows._apply_work(crew_row, [shared_build, other_band], {})
	var crew_figure := String(crew_row[HudHexCardVocab.ROW_FIGURE])
	var crew_sub := String(crew_row[HudHexCardVocab.ROW_SUB_FULL])
	_assert_map("map_work_trails_busy — a hunt with a staffed build still shows the hunters (%s)" % crew_figure,
		crew_figure.ends_with(HudComposeVocab.HUNT_CREW_LABEL.to_lower()) and crew_figure.begins_with("4 of 4"))
	_assert_map("map_work_trails_busy — the row names the source's 2 builders once, not 4 (%s)" % crew_sub,
		crew_sub.contains("2 " + HudHexCardVocab.CREW_NOUN_BUILD) and not crew_sub.contains("4 " + HudHexCardVocab.CREW_NOUN_BUILD))
	var chip_kinds := WorkOverlayModel.build_kinds({}, [shared_build, shared_build.duplicate()])
	var chip_hands := -1
	for chip in chip_kinds:
		if chip[WorkOverlayModel.KIND_ID] == HudWorkTrailsVocab.KIND_BUILD:
			chip_hands = int(chip[WorkOverlayModel.KIND_HANDS])
	_assert_map("map_work_trails_busy — the Build chip counts the source's builders once (%d)" % chip_hands,
		chip_hands == 2)
	# THE MARK'S HOVER: an over-cut source's hex card row says so.
	var warned := 0
	for row_variant in rows:
		var row: Dictionary = row_variant
		if int(row["mark"]) == WorkOverlayModel.MARK_WARN:
			for card_row in overlays.work_rows_on_tile(row["tile"], _map.last_hex_radius, _map.last_origin):
				if String(card_row.get(WorkOverlayModel.ROW_MARK_TEXT, "")) != "":
					warned += 1
					break
	var mark_dump: Array[String] = []
	for row_variant in rows:
		mark_dump.append("%d:%s" % [int((row_variant as Dictionary)["mark"]), String((row_variant as Dictionary)["mark_text"])])
	_assert_map("map_work_trails_busy — over-drawn sources say so on their hex (%d; marks %s)" % [warned, "|".join(PackedStringArray(mark_dump))], warned >= 1)
	# THE HEX CARD'S PAYLOAD: built by the map for a worked hex, from the same rows the overlay draws.
	var card_info := {"visibility_state": "active"}
	var card_tile: Vector2i = rows[0]["tile"]
	_map._add_hex_card_payload(card_info, card_tile)
	var card_rows: Array = card_info.get(HudHexCardVocab.INFO_WORK_ROWS, [])
	var card_rect: Rect2 = card_info.get(HudHexCardVocab.INFO_HEX_RECT, Rect2())
	_assert_map("map_work_trails_busy — the hover payload carries the hex's work rows, tagged with the band (%d)" % card_rows.size(),
		not card_rows.is_empty() and card_rows[0].has(WorkOverlayModel.ROW_BAND_NAME)
		and bool(card_rows[0][WorkOverlayModel.ROW_BAND_SELECTED]) and card_rect.size.x > 0.0)
	var remembered := {"visibility_state": "discovered"}
	_map._add_hex_card_payload(remembered, card_tile)
	_assert_map("map_work_trails_busy — a remembered hex carries no work rows",
		not remembered.has(HudHexCardVocab.INFO_WORK_ROWS))
	# DESELECT: no kind is sent and the layer stops ticking.
	var cleared: Array = []
	var on_cleared := func(data: Dictionary) -> void: cleared.append(data)
	_map.work_groups_changed.connect(on_cleared)
	_map.selected_unit_id = -1
	_map.queue_redraw()
	await _settle()
	_map.work_groups_changed.disconnect(on_cleared)
	_assert_map("map_work_trails_busy — with nothing selected no kind is sent and the layer is idle",
		not cleared.is_empty() and (cleared.back()["kinds"] as Array).is_empty()
		and not _map._work_trails.is_processing())
	_map.selected_unit_id = BAND_ENTITY

## ---- TRADE ON THE WORK OVERLAY (docs/plan_work_trails.md "Trade") ---------------------------------
##
## A city of four wards: the selected band pools with three of them (a fourth link names a camp the map does
## not show) and nets MANY goods in mixed directions — food and hide in, stone and bone out. One trade party
## is out with a mixed cargo. **EVERY GOOD, NEVER FOOD ALONE**: the claims below are about stone and bone.
const TRADE_BAND_ID := 9101
const TRADE_WARDS := [
	{"entity": 9102, "tile": Vector2i(BAND_X - 2, BAND_Y - 2)},
	{"entity": 9103, "tile": Vector2i(BAND_X - 3, BAND_Y + 1)},
	{"entity": 9104, "tile": Vector2i(BAND_X + 3, BAND_Y + 3)},
]
const TRADE_HIDDEN_PARTNER_ID := 9199
const TRADE_PARTY_ENTITY := 9201
const TRADE_PARTY_TILE := Vector2i(BAND_X + 2, BAND_Y - 3)
const TRADE_DEST_ENTITY := 9250
const TRADE_DEST_TILE := Vector2i(BAND_X + 5, BAND_Y - 4)
const TRADE_DEST_NAME := "Ashford"
const TRADE_PARTY_SIZE := 3
const TRADE_NETS := [
	{"commodity": "provisions", "direction": 0, "amount": 1.2},
	{"commodity": "hide", "direction": 0, "amount": 0.4},
	{"commodity": "stone", "direction": 1, "amount": 3.0},
	{"commodity": "bone", "direction": 1, "amount": 0.8},
]

func _snapshot_trade(with_party: bool) -> Dictionary:
	var snap := _snapshot_work_overlay()
	var city: Dictionary = snap["populations"][0]
	city["band_id"] = TRADE_BAND_ID
	city["name"] = "Rushford"
	var links: Array = []
	for ward_variant in TRADE_WARDS:
		var ward: Dictionary = ward_variant
		var tile: Vector2i = ward["tile"]
		snap["populations"].append(_with_stage({
			"entity": int(ward["entity"]), "band_id": int(ward["entity"]), "faction": 0,
			"current_x": tile.x, "current_y": tile.y, "size": 12,
			"id": "Ward %d" % (int(ward["entity"]) - 9101), "name": "Ward %d" % (int(ward["entity"]) - 9101),
		}, STAGE_NOMADIC))
		links.append({"band_id": int(ward["entity"]), "distance_tiles": 3, "rung_id": ""})
	links.append({"band_id": TRADE_HIDDEN_PARTNER_ID, "distance_tiles": 4, "rung_id": ""})
	city["pooling_links"] = links
	var crossings: Array = []
	for net_variant in TRADE_NETS:
		var net: Dictionary = net_variant
		crossings.append({"commodity": net["commodity"], "readings": [], "direction": int(net["direction"]),
			"link": 0, "cause": 0, "counterparty_band_id": 0, "counterparty_name": "",
			"counterparty_faction": 0, "party_id": 0, "amount": float(net["amount"])})
	city["transfer_crossings"] = crossings
	if with_party:
		snap["populations"].append(_with_stage({
			"entity": TRADE_DEST_ENTITY, "band_id": TRADE_DEST_ENTITY, "faction": 1,
			"current_x": TRADE_DEST_TILE.x, "current_y": TRADE_DEST_TILE.y, "size": 10,
			"id": TRADE_DEST_NAME, "name": TRADE_DEST_NAME}, STAGE_NOMADIC))
		var party := _expedition(TRADE_PARTY_ENTITY, TRADE_PARTY_TILE.x, TRADE_PARTY_TILE.y, "outbound")
		party["size"] = TRADE_PARTY_SIZE
		party["id"] = "Trade party"
		party["expedition_mission"] = HudExpeditionVocab.EXPEDITION_MISSION_TRADE
		party["home_band_entity"] = BAND_ENTITY
		party["expedition_destination_band"] = TRADE_DEST_ENTITY
		party["expedition_destination_name"] = TRADE_DEST_NAME
		party["expedition_cargo_food"] = 4.0
		party["expedition_cargo_materials"] = [{"material_id": "stone", "amount": 20.0},
			{"material_id": "bone", "amount": 2.0}]
		snap["populations"].append(party)
	return snap

func _trade_kind(kinds: Array) -> Dictionary:
	for kind_variant in kinds:
		if String((kind_variant as Dictionary)["id"]) == "trade":
			return kind_variant
	return {}

func _work_overlay_trade_states() -> void:
	_display_snapshot(_snapshot_trade(true))
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	_map.hover_work_kind("")
	await _settle()
	await _save("map_trade_quiet")
	var overlays: BandOverlayRenderer = _map._band_overlays
	var trade: Dictionary = overlays.trade().duplicate()
	var kind := _trade_kind(overlays.work_kinds())
	var sentence := String(kind.get("tooltip", ""))
	_assert_map("map_trade — the Trade group has the party's hands (%s)" % kind.get("hands", -1),
		not kind.is_empty() and int(kind["hands"]) == TRADE_PARTY_SIZE)
	_assert_map("map_trade — the chip sentence names food, hide, stone and bone and the party's cargo and "
			+ "destination (%s)" % sentence,
		sentence.contains("+1.2 food") and sentence.contains("+0.4 hide") and sentence.contains("−3 stone")
		and sentence.contains("−0.8 bone") and sentence.contains("Local exchange")
		and sentence.contains("party of 3 carrying 20 stone") and sentence.contains("to " + TRADE_DEST_NAME))
	_assert_map("map_trade — the chip's figure is the largest net good, signed (%s)" % kind.get("rate_text", ""),
		String(kind.get("rate_text", "")) == "⇄ −3 stone")
	_assert_map("map_trade — three links to the partners the map shows, none to the camp it does not (%d)"
			% trade["links"].size(), trade["links"].size() == TRADE_WARDS.size())
	var goods: Array = trade["goods"]
	var rich := WorkTradeModel.link_streams(goods)
	var forward_by_id: Dictionary = {}
	for stream in rich:
		forward_by_id[String(stream["id"])] = bool(stream["forward"])
	_assert_map("map_trade — a good netted in flows toward the camp and one netted out flows away (%s)" % forward_by_id,
		forward_by_id.get("food", false) and forward_by_id.get("hide", false)
		and forward_by_id.has("stone") and not forward_by_id["stone"] and not forward_by_id["bone"])
	var colours: Dictionary = {}
	for stream in rich:
		colours[stream["color"]] = true
	_assert_map("map_trade — every good flows in every state, each in its own colour (%d streams, %d colours)"
			% [rich.size(), colours.size()],
		rich.size() == TRADE_NETS.size() and colours.size() == TRADE_NETS.size())
	var party_rows: Array = trade["parties"]
	_assert_map("map_trade — one party in flight, its trail runs camp, party, destination (%d points)"
			% (party_rows[0]["points"].size() if not party_rows.is_empty() else 0),
		party_rows.size() == 1 and party_rows[0]["points"].size() == 3
		and not WorkTradeModel.party_streams(party_rows[0]).is_empty()
		and bool(WorkTradeModel.party_streams(party_rows[0])[0]["forward"]))
	var card := {"visibility_state": "active"}
	_map._add_hex_card_payload(card, Vector2i(BAND_X, BAND_Y))
	var camp_rows: Array = card.get(HudHexCardVocab.INFO_TRADE_ROWS, [])
	_assert_map("map_trade — the camp's hex card carries a Trade row naming stone and bone (%s)" % camp_rows,
		camp_rows.size() == 1 and String(camp_rows[0]["sub"]).contains("−3 stone")
		and String(camp_rows[0]["sub"]).contains("−0.8 bone"))
	var party_card := {"visibility_state": "active"}
	_map._add_hex_card_payload(party_card, TRADE_PARTY_TILE)
	var party_card_rows: Array = party_card.get(HudHexCardVocab.INFO_TRADE_ROWS, [])
	_assert_map("map_trade — the party's hex names its cargo and destination (%s)" % party_card_rows,
		party_card_rows.size() == 1 and String(party_card_rows[0]["sub"]).contains("20 stone")
		and String(party_card_rows[0]["sub"]).contains(TRADE_DEST_NAME))
	# FOCUS (a hover) and the PIN.
	_map.hover_work_kind("trade")
	await _settle()
	await _save("map_trade_focus")
	_assert_map("map_trade — hovering the chip highlights trade", _map.work_highlight_kind() == "trade")
	_map.hover_work_kind("")
	_map.pin_work_kind("trade")
	await _settle()
	await _save("map_trade_pinned")
	_map.pin_work_kind("trade")
	# POOLING ALONE: no party, so no hands and no ring slice — only the party adds one.
	_display_snapshot(_snapshot_trade(false))
	_map.selected_unit_id = BAND_ENTITY
	await _settle()
	await _save("map_trade_pooling_only")
	var pooled_kind := _trade_kind(overlays.work_kinds())
	_assert_map("map_trade — local exchange alone adds no ring slice (%s hands) while the party did (%d)"
			% [pooled_kind.get("hands", -1), int(kind["hands"])],
		not pooled_kind.is_empty() and int(pooled_kind["hands"]) == 0 and int(kind["hands"]) == TRADE_PARTY_SIZE)
	_map.selected_unit_id = BAND_ENTITY

func _work_overlay_states() -> void:
	await _set_canvas(SOURCE_LIST_WINDOW_SIZE)
	await _settle()
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.set_faction_knowledge({})
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	# **THESE FRAMES ARE ONLY WORTH LOOKING AT AT 1:1.** A window the WM refused would silently return
	# them to ~0.52×, which is the whole defect this block's canvas exists to close.
	if absf(_canvas_stretch_scale() - SOURCE_LIST_EXPECTED_SCALE) > SOURCE_LIST_SCALE_EPSILON:
		push_warning("map_preview: source-list states asked for %s and got %s — stretch scale %.3f rather than %.1f; these frames are NOT 1:1 and cannot be judged for legibility"
			% [SOURCE_LIST_WINDOW_SIZE, get_window().size, _canvas_stretch_scale(),
				SOURCE_LIST_EXPECTED_SCALE])

	# State "work trails" — **THE FRAME TO LOOK AT.** One band working six sources across all three webs,
	# selected: the outline arcs on the worked hexes, the trails to camp, the ring on the token and the work
	# bar at the bottom.
	_display_snapshot(_snapshot_work_overlay())
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save("map_work_trails")

	var overlays: BandOverlayRenderer = _map._band_overlays
	var rows: Array = overlays.source_rows()
	# **THE ROW COUNT IS THE BAND'S WORKED-SOURCE COUNT**, counted off the FIXTURE's own assignments
	# rather than restated as a number, so a fixture that grew a source cannot leave this behind. The
	# `warrior` row is not a source and drops out on the same kind test the row pass makes.
	var worked := 0
	for entry_variant in _snapshot_work_overlay()["populations"][0]["labor_assignments"]:
		var entry_kind := String((entry_variant as Dictionary).get("kind", ""))
		if entry_kind == SourceForecast.LABOR_KIND_FORAGE \
				or entry_kind == SourceForecast.LABOR_KIND_HUNT \
				or entry_kind == HudConst.LABOR_KIND_EXTRACT:
			worked += 1
	_assert_map("map_work_trails — one row per worked source (%d rows, %d worked assignments)"
			% [rows.size(), worked],
		rows.size() == worked and worked > 0)

	# **THE SORT HOLDS: ATTENTION FIRST, THEN THE SORT KEY DESCENDING.** The measured sequence goes in
	# the label — a bare `true` here tells the next reader nothing about what it was.
	#
	# The key is the row's FOOD figure (`sort_yield`), which is why the wood working sorts among the
	# zeros while its row states `+0.30 wood`: there is no ordering BETWEEN accounts, and inventing one
	# would be the retired trade axis under a new name. A material-only row therefore sorts on the food
	# it does not pay, which is the honest fallback rather than a bug in the comparison.
	var sequence: Array[String] = []
	var sort_holds := true
	var seen_calm := false
	var previous_yield := INF
	var previous_rank := -1
	for row_variant in rows:
		var row: Dictionary = row_variant
		var rank := int(row.get("attention", BandOverlayRenderer.ATTENTION_NONE))
		var figure := float(row.get("sort_yield", 0.0))
		sequence.append("%d:%.2f" % [rank, figure])
		if rank == BandOverlayRenderer.ATTENTION_NONE:
			seen_calm = true
		elif seen_calm:
			sort_holds = false          # an attention row AFTER a calm one
		if rank == previous_rank and figure > previous_yield \
				and not is_equal_approx(figure, previous_yield):
			sort_holds = false          # the headline figure climbed within a group
		previous_rank = rank
		previous_yield = figure
	_assert_map("map_work_trails — attention rows lead and the sort KEY never climbs within a group (%s)"
			% " ".join(PackedStringArray(sequence)),
		sort_holds)

	# ---- A CREW BIGGER THAN ITS GROUND CAN USE (the third web joins the other two) ---------------
	#
	# ⛔ **THE PREMISE FIRST, because every claim under it is vacuous without one.** The pair is sized
	# from the PUBLISHED ceiling, which must be a real cap — and it must sit BELOW the bare quotient with
	# the overstaffed crew between them, or the flag below passes on an overlay still dividing the room
	# by the bare `perWorkerBiomass`.
	var worn_cap := _worn_cap()
	var worn_bare := _worn_bare_cap()
	_assert_map("map_work_trails — premise: the cut-back stand PRICES a ceiling (max %d cutters)"
			% worn_cap,
		worn_cap != HudDepositVocab.CUTTERS_UNCAPPED and worn_cap > 0)
	_assert_map(("map_work_trails — premise: gear lowers the cap below the bare quotient, and the bare "
			+ "one would NOT flag the crew (%d published < %d cutters <= %d bare)")
			% [worn_cap, worn_cap + SOURCE_LIST_WASTED_HANDS, worn_bare],
		worn_cap + SOURCE_LIST_WASTED_HANDS <= worn_bare)
	var by_key := _rows_by_key(rows)
	var worn_row: Dictionary = by_key.get(_map.secondary_working_key(
		SOURCE_LIST_WORN_TILE.x, SOURCE_LIST_WORN_TILE.y, WORKING_MATERIAL_WOOD), {})
	var fit_row: Dictionary = by_key.get(_map.secondary_working_key(
		SOURCE_LIST_FIT_TILE.x, SOURCE_LIST_FIT_TILE.y, WORKING_MATERIAL_WOOD), {})
	_assert_map("map_work_trails — premise: both halves of the pair produced a row of their own",
		not worn_row.is_empty() and not fit_row.is_empty())
	_assert_map(("map_work_trails — the crew that outgrew its ground is flagged OVERSTAFFED "
			+ "(%d cutters on ground that can use %d → rank %d, `%s`)")
			% [worn_cap + SOURCE_LIST_WASTED_HANDS, worn_cap,
				int(worn_row.get("attention", BandOverlayRenderer.ATTENTION_NONE)),
				String(worn_row.get("attention_text", ""))],
		int(worn_row.get("attention", BandOverlayRenderer.ATTENTION_NONE))
			== BandOverlayRenderer.ATTENTION_OVERSTAFFED
		and String(worn_row.get("attention_text", "")).contains(
			HudDepositVocab.OVERSTAFFED_WORD))
	# ⛔ **AND THE FULLY-STAFFED TWIN CARRIES NOTHING — `workers == useful` IS THE GOOD STATE.** This
	# is the half the predicate's strictness exists for: a `>=` would put a hazard on every correctly
	# crewed source in the game, and the frame would look like a world in permanent trouble.
	_assert_map(("map_work_trails — …while the SAME ground crewed EXACTLY to its ceiling carries no "
			+ "hazard at all (%d cutters on ground that can use %d → rank %d, `%s`)")
			% [worn_cap, worn_cap,
				int(fit_row.get("attention", BandOverlayRenderer.ATTENTION_NONE)),
				String(fit_row.get("attention_text", ""))],
		int(fit_row.get("attention", BandOverlayRenderer.ATTENTION_NONE))
			== BandOverlayRenderer.ATTENTION_NONE
		and String(fit_row.get("attention_text", "")) == "")
	# **THE RANK IS THE FEATURE, so the SEQUENCE is asserted rather than the flag.** Idle hands are a
	# WASTE where the classes above are each a LOSS, so this row must sit UNDER every one of them and
	# OVER every calm row — which is a claim about where it lands in the list, not about its number.
	var over_cut_at := -1
	var overstaffed_at := -1
	var first_calm_at := -1
	for i in range(rows.size()):
		var rank := int((rows[i] as Dictionary).get("attention",
			BandOverlayRenderer.ATTENTION_NONE))
		if rank == BandOverlayRenderer.ATTENTION_OVER_CUT and over_cut_at < 0:
			over_cut_at = i
		elif rank == BandOverlayRenderer.ATTENTION_OVERSTAFFED and overstaffed_at < 0:
			overstaffed_at = i
		elif rank == BandOverlayRenderer.ATTENTION_NONE and first_calm_at < 0:
			first_calm_at = i
	_assert_map(("map_work_trails — …and it sorts BELOW the losses and ABOVE the calm rows "
			+ "(over-cut at %d, overstaffed at %d, first calm at %d)")
			% [over_cut_at, overstaffed_at, first_calm_at],
		over_cut_at >= 0 and overstaffed_at >= 0 and first_calm_at >= 0
		and over_cut_at < overstaffed_at and overstaffed_at < first_calm_at)

	# **THE RATE A ROW STATES IS THE PILL'S OWN STRING**, driven with that row's OWN arguments — which
	# is what pins the rate to one producer now that the on-tile pill is gone. The WOOD row is the one
	# asked, being the only one whose rate goes through the material arm AND the floor-mark fork.
	var wood_key: String = _map.secondary_working_key(SOURCE_LIST_WOOD_TILE.x,
		SOURCE_LIST_WOOD_TILE.y, WORKING_MATERIAL_WOOD)
	var wood_row: Dictionary = _rows_by_key(rows).get(wood_key, {})
	_assert_map("map_work_trails — premise: the wood working produced a row of its own",
		not wood_row.is_empty())
	var wood_entry := {
		SourceForecast.ASSIGNMENT_MATERIAL_KEY: WORKING_MATERIAL_WOOD,
		SourceForecast.ASSIGNMENT_MATERIAL_YIELD_KEY: [
			{"material_id": WORKING_MATERIAL_WOOD, "amount": SOURCE_LIST_WOOD_TAKE},
		],
		"floor": WORK_PEAK_FLOOR,
	}
	var wood_face: String = overlays._yield_label_rate_text(0.0, 0.0,
		overlays._entry_materials(wood_entry),
		SourceForecast.row_zero_account(wood_entry, HudConst.LABOR_KIND_EXTRACT),
		SecondaryMarkerRenderer.face_renders(
			SecondaryMarkerRenderer.face_for_material(WORKING_MATERIAL_WOOD)))
	var wood_mark: String = HudDepositVocab.floor_mark(
		_working_deposit(SOURCE_LIST_WOOD_TILE, WORKING_MATERIAL_WOOD),
		overlays._entry_floor(wood_entry))
	var wood_expected := wood_face if wood_mark == "" else "%s %s" % [wood_face, wood_mark]
	_assert_map("map_work_trails — the row's rate IS `_yield_label_rate_text` driven with its own arguments (`%s`)"
			% String(wood_row.get("rate_text", "")),
		String(wood_row.get("rate_text", "")) == wood_expected)

	await _work_overlay_busy_states()
	await _work_overlay_trade_states()

	# State "build arc" (issue #650) — **THE RING CARRIES THE BUILD NOW.** Three sources in one frame:
	# a rung in flight, a worked source with none, and a build the wire says is rotting.
	_display_snapshot(_snapshot_build_arc())
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	await _save("map_build_arc")
	var arc_rows: Dictionary = _rows_by_key(overlays.source_rows())
	var arc_building: Dictionary = arc_rows.get(_map.secondary_food_key(WORK_CULTIVATE_X, WORK_CULTIVATE_Y), {})
	var arc_rotting: Dictionary = arc_rows.get(_map.secondary_food_key(BUILD_ARC_ROT_TILE.x, BUILD_ARC_ROT_TILE.y), {})
	_assert_map("map_build_arc — the build in flight is its own arc with a progress outline (progress %.2f)"
			% float(arc_building.get("build_progress", -1.0)),
		bool(arc_building.get("building", false)) and float(arc_building.get("build_progress", 0.0)) > 0.0)
	_assert_map("map_build_arc — the rotting build wears the red stalled mark",
		int(arc_rotting.get("mark", 0)) == WorkOverlayModel.MARK_STALLED)

	var building_key: String = _map.secondary_food_key(WORK_CULTIVATE_X, WORK_CULTIVATE_Y)
	var rotting_key: String = _map.secondary_food_key(BUILD_ARC_ROT_TILE.x, BUILD_ARC_ROT_TILE.y)
	var control_key: String = _map.secondary_herd_key(WOLF_HERD_ID)
	var building_face := _badge_face(building_key)
	var rotting_face := _badge_face(rotting_key)
	var control_entry: Dictionary = overlays._badge_entry_for(control_key)
	var building_glyph := String(
		overlays._badge_entry_for(building_key).get("building_glyph", ""))
	var rotting_glyph := String(
		overlays._badge_entry_for(rotting_key).get("building_glyph", ""))
	# **THE PLATE NAMES THE VERB AND STATES NO PERCENT.** ⛔ The absence of the `%` is only worth
	# asserting because the verb glyph IS present in the same face — both halves, or this is the probe
	# that passes with the whole build state deleted.
	_assert_map("map_build_arc — the building source's badge names its VERB and carries no percent (`%s`)"
			% building_face,
		building_glyph != "" and building_face.contains(building_glyph)
		and not building_face.contains(BADGE_PERCENT_MARK)
		and building_face == BandOverlayRenderer.BADGE_BUILDING_FORMAT % building_glyph)
	# …and the CONTROL, in the same frame: a source that is worked and building nothing wears no verb
	# glyph at all. Its badge entry is asserted to EXIST first, or the empty face is an absent plate.
	_assert_map("map_build_arc — premise: the control source queued a badge of its own",
		not control_entry.is_empty())
	_assert_map("map_build_arc — …and that badge carries no verb glyph at all (`%s`)"
			% _badge_face(control_key),
		_badge_face(control_key) == "")
	# **AND THE ROW STATES THE ORDINARY COUNTDOWN** — the reading that REPLACED the `%` on the plate,
	# and the one the whole meter change was made for. ⛔ Asserted as an equality against
	# `DetailFormat.build_countdown_value` driven with the fixture's own numbers, not as "contains a
	# digit": the row and the tile card are held to ONE producer, and a probe that merely looked for a
	# number would pass on a second fork spelling it differently. The `%` absence claim above is about
	# the MARKER; the row is where the figure went, so the two are asserted together or neither is
	# falsifiable.
	var building_row: Dictionary = _rows_by_key(overlays.source_rows()).get(building_key, {})
	# The percent comes off the badge entry's OWN `building_progress` — the same value the renderer
	# spent — so this compares the string rather than re-deriving the meter the string is about.
	var expected_countdown := DetailFormat.build_countdown_value(BUILD_ARC_TURNS,
		WORKED_READY_BUILDERS,
		HudFormat.progress_percent(float(overlays._badge_entry_for(building_key).get(
			"building_progress", 0.0))),
		false)
	_assert_map("map_build_arc — the building ROW carries the finite countdown the plate no longer does (`%s`)"
			% String(building_row.get("build_text", "")),
		not building_row.is_empty()
		and String(building_row.get("build_text", "")) == expected_countdown
		and String(building_row.get("build_text", "")).contains(str(BUILD_ARC_TURNS)))
	# **THE BLOCKED CASE**: a build the WIRE says is rotting wears the ⚠ face, not a confident meter.
	_assert_map("map_build_arc — the rotting build wears the stalled face (`%s`)" % rotting_face,
		rotting_glyph != ""
		and rotting_face == BandOverlayRenderer.BADGE_UNSTAFFED_FORMAT % rotting_glyph
		and not rotting_face.contains(BADGE_PERCENT_MARK))
	# **AND THE ARC ITSELF IS PIXELS.** Every mark in this family is drawn at an alpha and blends with
	# the terrain, so the claim is `_closest_mark_distance`'s RATIO rather than an exact colour: the
	# hex whose arc is DANGER against the hex whose arc is its own web's green, in ONE frame, so
	# nothing absolute has to be tuned.
	var arc_image: Image = await _capture()
	var rot_distance := _closest_mark_distance(arc_image, BUILD_ARC_ROT_TILE, HudStyle.DANGER)
	var build_distance := _closest_mark_distance(arc_image,
		Vector2i(WORK_CULTIVATE_X, WORK_CULTIVATE_Y), HudStyle.DANGER)
	_assert_map("map_build_arc — the stalled arc really is DANGER on the ground: %.3f from it on the rotting hex against %.3f on the building hex (%.1f×, min %.1f×)"
			% [rot_distance, build_distance,
				build_distance / maxf(rot_distance, MARK_DISTANCE_FLOOR), BUILD_ARC_CONTRAST_MIN],
		build_distance > rot_distance * BUILD_ARC_CONTRAST_MIN)

	await _set_canvas(DEFAULT_CANVAS_SIZE)


# ---- THE EXCHANGE NETWORK (issue #624) -----------------------------------------------------------
## `ui_preview`'s band fixtures, for `transfer_crossing` — the one crossing-row shape both harnesses
## stage, so a fixture here cannot drift from the decoder's.
const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const EXCHANGE_BAND_FX := preload("res://tools/ui_preview/fixtures_band.gd")
## Three of the player's camps pooling in one network, plus another people's camp a shipment reaches.
## GIVER pays into the pool, TAKER draws from it, EVEN moves less than the readout can state.
const EXCHANGE_NETWORK_ID := 11
const EXCHANGE_GIVER := {"entity": 9501, "band_id": 501, "x": 4, "y": 6, "name": "Ashfell"}
const EXCHANGE_TAKER := {"entity": 9502, "band_id": 502, "x": 7, "y": 3, "name": "Lowfen"}
const EXCHANGE_EVEN := {"entity": 9503, "band_id": 503, "x": 8, "y": 8, "name": "Teasel"}
const EXCHANGE_FOREIGN := {"entity": 9601, "band_id": 601, "x": 13, "y": 5, "name": "Brackwater"}
const EXCHANGE_FOREIGN_FACTION := 1
## The kept-road rung one link stands on; the rest are open ground.
const EXCHANGE_ROAD_RUNG := "route:trail"
const EXCHANGE_LINK_DISTANCE := 3
## This turn's pooled food: the giver's out, the taker's in, and an amount under `EVEN_FLOOR`.
const EXCHANGE_GIVER_POOLED := 3.0
const EXCHANGE_TAKER_POOLED := 2.2
const EXCHANGE_EVEN_POOLED := 0.02
## The one delivered shipment (giver → the foreign camp) and one CANCELLED in camp (giver → taker,
## the whole cargo returned the same turn), which must net to nothing and draw no arrow.
const EXCHANGE_SHIPPED_PARTY := 7001
const EXCHANGE_SHIPPED_AMOUNT := 12.0
const EXCHANGE_CANCELLED_PARTY := 7002
const EXCHANGE_CANCELLED_AMOUNT := 4.0
## How many of the fixture's links touch the selected (giver) camp — the two that draw brighter.
const EXCHANGE_SELECTED_LINKS := 2
## How many camps the fixture rings — the giver and the taker; the even camp stays bare.
const EXCHANGE_RINGED_CAMPS := 2
## The scratch prefs file the checkbox leg writes through, so a real `set_map_toggle` never lands in
## the developer's own `user://client_settings.cfg`.
const EXCHANGE_PREFS_PATH := "user://map_preview_client_settings.cfg"
## The theme the second exchange frame renders in — the one whose blue `SIGNAL` made the links read
## as rivers (why `HudStyle.TRADE` exists).
const EXCHANGE_LOAM_THEME := "loam"

func _exchange_band(spec: Dictionary, faction: int, links: Array, crossings: Array) -> Dictionary:
	var band := _band_at(int(spec["entity"]), int(spec["x"]), int(spec["y"]), STAGE_CAMP, faction)
	band["name"] = String(spec["name"])
	band["band_id"] = int(spec["band_id"])
	band[HudTradeVocab.NETWORK_ID_KEY] = EXCHANGE_NETWORK_ID \
		if faction == HudConst.PLAYER_FACTION_ID else HudTradeVocab.NO_NETWORK
	band[HudTradeVocab.POOLING_LINKS_KEY] = links
	band[HudTradeVocab.CROSSINGS_KEY] = crossings
	return band

func _exchange_link(spec: Dictionary, rung_id: String) -> Dictionary:
	return {
		HudTradeVocab.LINK_BAND_ID: int(spec["band_id"]),
		HudTradeVocab.LINK_DISTANCE: EXCHANGE_LINK_DISTANCE,
		HudTradeVocab.LINK_RUNG_ID: rung_id,
	}

func _exchange_pooled(direction: int, amount: float) -> Dictionary:
	return EXCHANGE_BAND_FX.transfer_crossing(HudTradeVocab.COMMODITY_FOOD, direction,
		HudTradeVocab.CAUSE_POOLED, amount)

func _exchange_shipment(cause: int, direction: int, amount: float, to: Dictionary, party: int) -> Dictionary:
	return EXCHANGE_BAND_FX.transfer_crossing(HudTradeVocab.COMMODITY_FOOD, direction, cause, amount, [],
		int(to["band_id"]), String(to["name"]), HudConst.PLAYER_FACTION_ID, party)

func _snapshot_exchange_network() -> Dictionary:
	var open := HudTradeVocab.OPEN_GROUND_RUNG
	var giver := _exchange_band(EXCHANGE_GIVER, HudConst.PLAYER_FACTION_ID,
		[_exchange_link(EXCHANGE_TAKER, open), _exchange_link(EXCHANGE_EVEN, EXCHANGE_ROAD_RUNG)],
		[
			_exchange_pooled(HudTradeVocab.DIRECTION_OUT, EXCHANGE_GIVER_POOLED),
			_exchange_shipment(HudTradeVocab.CAUSE_SHIPMENT_OUT, HudTradeVocab.DIRECTION_OUT,
				EXCHANGE_SHIPPED_AMOUNT, EXCHANGE_FOREIGN, EXCHANGE_SHIPPED_PARTY),
			_exchange_shipment(HudTradeVocab.CAUSE_SHIPMENT_OUT, HudTradeVocab.DIRECTION_OUT,
				EXCHANGE_CANCELLED_AMOUNT, EXCHANGE_TAKER, EXCHANGE_CANCELLED_PARTY),
			_exchange_shipment(HudTradeVocab.CAUSE_SHIPMENT_RETURNED, HudTradeVocab.DIRECTION_IN,
				EXCHANGE_CANCELLED_AMOUNT, EXCHANGE_TAKER, EXCHANGE_CANCELLED_PARTY),
		])
	# Both ends of every link list it — the dedupe is what makes each pair ONE line.
	var taker := _exchange_band(EXCHANGE_TAKER, HudConst.PLAYER_FACTION_ID,
		[_exchange_link(EXCHANGE_GIVER, open), _exchange_link(EXCHANGE_EVEN, open)],
		[_exchange_pooled(HudTradeVocab.DIRECTION_IN, EXCHANGE_TAKER_POOLED)])
	var even := _exchange_band(EXCHANGE_EVEN, HudConst.PLAYER_FACTION_ID,
		[_exchange_link(EXCHANGE_GIVER, EXCHANGE_ROAD_RUNG), _exchange_link(EXCHANGE_TAKER, open)],
		[_exchange_pooled(HudTradeVocab.DIRECTION_IN, EXCHANGE_EVEN_POOLED)])
	var foreign := _exchange_band(EXCHANGE_FOREIGN, EXCHANGE_FOREIGN_FACTION, [], [])
	return {
		"grid": {"width": GRID_W, "height": GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": _terrain_array()},
		"populations": [giver, taker, even, foreign],
		"herds": [],
	}

## `[a, b, rung]` for every link mark, sorted — the comparable form of what the layer chose.
func _exchange_link_triples(marks: Dictionary) -> Array:
	var out: Array = []
	for link in marks[ExchangeNetworkRenderer.MARKS_LINKS]:
		out.append([int(link[ExchangeNetworkRenderer.MARK_A]), int(link[ExchangeNetworkRenderer.MARK_B]),
			String(link[ExchangeNetworkRenderer.MARK_RUNG_ID])])
	out.sort()
	return out

func _exchange_marks_empty(marks: Dictionary) -> bool:
	return (marks[ExchangeNetworkRenderer.MARKS_LINKS] as Array).is_empty() \
		and (marks[ExchangeNetworkRenderer.MARKS_ARROWS] as Array).is_empty() \
		and (marks[ExchangeNetworkRenderer.MARKS_RINGS] as Array).is_empty()

## **STATE "exchange network"** — the `trade_network` map layer (issue #624): undirected pooling lines
## weighted by rung, a warm/cool ring on each camp that gave/took food, and a dashed arrow per
## shipment; then the `MAP LAYERS` popover that switches it, and the map with it switched off.
##
## A frame can show lines, rings and an arrow; it cannot show that each pair is drawn ONCE, that the
## cancelled shipment netted away rather than drawing under the delivered one, or that the balanced
## camp is unringed ON PURPOSE rather than missed. Those are asserted off `collect_marks`, which names
## bands rather than pixels.
func _exchange_network_states() -> void:
	# At the project's base canvas, so the popover's type and the `☰` glyph are captured at the size a
	# player sees (`SOURCE_LIST_WINDOW_SIZE` says why the default canvas renders a Control at ~half).
	await _set_canvas(SOURCE_LIST_WINDOW_SIZE)
	# STATE THE TOGGLE CONDITION: the autoload loaded the developer's real prefs, and a player who
	# switched the layer off would otherwise render this whole state blank. Assigned directly, never
	# through the setter, which would save over the player's own file.
	ClientSettings.map_toggles = {MapToggles.LIVING_LAND: false}
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.enable_terrain_textures(false)
	_map._map_cache_enabled = false
	_display_snapshot(_snapshot_exchange_network())
	_map.selected_unit_id = int(EXCHANGE_GIVER["entity"])
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(int(EXCHANGE_GIVER["x"]), int(EXCHANGE_GIVER["y"]))
	_map._fit_map_to_view()
	await _settle()

	var giver_id := int(EXCHANGE_GIVER["band_id"])
	var taker_id := int(EXCHANGE_TAKER["band_id"])
	var even_id := int(EXCHANGE_EVEN["band_id"])
	var foreign_id := int(EXCHANGE_FOREIGN["band_id"])
	var marks: Dictionary = _map._exchange_network.collect_marks()

	var expected_links := [
		[giver_id, taker_id, HudTradeVocab.OPEN_GROUND_RUNG],
		[giver_id, even_id, EXCHANGE_ROAD_RUNG],
		[taker_id, even_id, HudTradeVocab.OPEN_GROUND_RUNG],
	]
	expected_links.sort()
	var links := _exchange_link_triples(marks)
	_assert_map("exchange network — each pooling pair is ONE line, carrying its rung (%s)" % str(links),
		links == expected_links)
	var selected_links := 0
	for link in marks[ExchangeNetworkRenderer.MARKS_LINKS]:
		if bool(link[ExchangeNetworkRenderer.MARK_SELECTED]):
			selected_links += 1
	_assert_map("exchange network — the selected camp's links, and only those, draw brighter (%d)"
		% selected_links, selected_links == EXCHANGE_SELECTED_LINKS)

	var arrows: Array = marks[ExchangeNetworkRenderer.MARKS_ARROWS]
	var arrow_ok := arrows.size() == 1 \
		and int(arrows[0][ExchangeNetworkRenderer.MARK_SENDER]) == giver_id \
		and int(arrows[0][ExchangeNetworkRenderer.MARK_RECEIVER]) == foreign_id \
		and int(arrows[0][ExchangeNetworkRenderer.MARK_PARTY_ID]) == EXCHANGE_SHIPPED_PARTY \
		and bool(arrows[0][ExchangeNetworkRenderer.MARK_SELECTED])
	_assert_map("exchange network — ONE arrow, giver to the foreign camp; the cancelled shipment netted away (%s)"
		% str(arrows), arrow_ok)

	var rings: Dictionary = {}
	for ring in marks[ExchangeNetworkRenderer.MARKS_RINGS]:
		rings[int(ring[ExchangeNetworkRenderer.MARK_BAND])] = bool(ring[ExchangeNetworkRenderer.MARK_GIVER])
	_assert_map("exchange network — the giver rings warm, the taker cool, the even camp not at all (%s)"
		% str(rings),
		rings.size() == EXCHANGE_RINGED_CAMPS and rings.get(giver_id, false) == true
			and rings.get(taker_id, true) == false and not rings.has(even_id))
	await _save("map_exchange_network")
	# …AND IN LOAM, the theme the layer was reported from: drawn in loam's pale-blue `SIGNAL`, the links
	# read as RIVERS. The map draws its marks live off `HudStyle`, so re-applying the palette re-tints
	# this frame's links and rings with no rebuild; the HUD chrome built under the default keeps its
	# colours, which is fine — the map is what this frame is of. Put back before anything else renders.
	HudPalette.apply(EXCHANGE_LOAM_THEME)
	_map.queue_redraw()
	await _settle()
	await _save("map_exchange_network_loam")
	HudPalette.apply(HudPalette.DEFAULT_THEME)
	_map.queue_redraw()
	await _settle()

	# THE MAP'S LAYER SWITCHES, pressed in the map view's panel, into a scratch prefs file.
	ClientSettings.config_path_override = EXCHANGE_PREFS_PATH
	_map.open_map_view()
	await _settle()
	var panel: MapViewPanel = _map._minimap.panel
	var named := PackedStringArray()
	for row in MapToggles.ROWS:
		if panel.find_child("Switch_%s" % row[MapToggles.KEY], true, false) != null:
			named.append(String(row[MapToggles.KEY]))
	_assert_map("map layers — one switch per registry row (%s)" % ", ".join(named),
		named.size() == MapToggles.ROWS.size())
	await _save("map_layers_switches")
	var trade := panel.find_child("Switch_%s" % MapToggles.TRADE_NETWORK, true, false) as Button
	await _click_canvas(trade.get_global_rect().get_center())
	_assert_map("map layers — pressing the switch turns the layer off in the settings",
		not ClientSettings.is_map_toggle_on(MapToggles.TRADE_NETWORK))
	_map.close_map_view()
	await _settle()
	_assert_map("map layers — …and the layer draws nothing",
		_exchange_marks_empty(_map._exchange_network.collect_marks()))
	await _save("map_exchange_network_off")

	ClientSettings.map_toggles = {MapToggles.LIVING_LAND: false}
	ClientSettings.config_path_override = ""
	ClientSettings.changed.emit()
	await _set_canvas(DEFAULT_CANVAS_SIZE)
	await _settle()


## ---- THE BAND'S ANCESTORS (issue #699) -------------------------------------------------------------
## The selected player band's belief anchor (where its dead lie) and the PERIMETER of its reach region,
## drawn by `BandOverlayRenderer._draw_band_ancestors`. The region is a hex disk around the anchor plus
## the tiles beside a ROAD that runs east and then bends south — the sim's reach is road-aware, so the
## real region has exactly this shape, and an outline traced as a circle could not follow the bend.
## The road is also in the snapshot, so the frame shows the outline following it.
const ANCESTORS_ANCHOR := Vector2i(4, 4)
const SACRED_SLOT_HERD_ID := "sacred_slot_herd"
const ANCESTORS_DISK_RADIUS := 2
## One tile either side of the road is within walking reach of it.
const ANCESTORS_ROAD_REACH := 1
const ANCESTORS_ROAD_TILES := [[6, 4], [7, 4], [8, 4], [9, 4], [10, 4], [11, 4], [12, 5], [12, 6], [13, 7]]
## The tile just BELOW the road's bend, outside the region: its edge with the region is perimeter that
## exists only because the road bends south, so ink there is the outline following the bend, not a disk.
const ANCESTORS_BEND_TILE := Vector2i(13, 9)
## The probe box around a hex, in hex radii — wide enough to take a perimeter edge on any side.
const ANCESTORS_PROBE_RADII := 1.2
## The SECOND frame's ground: the same region over four column bands — glacier · prairie · mixed
## woodland · deep ocean — so the outline and the marker are judged over snow, grass, forest and water,
## not only the desert the first frame stands on. The anchor sits on the glacier/prairie seam.
const ANCESTORS_GROUND_IDS := [22, 11, 12, 0]   # glacier · prairie_steppe · mixed_woodland · deep_ocean
const ANCESTORS_GROUND_BAND_COLS := 4            # GRID_W (16) / 4 bands

## THE KIN RELAY's region: every tile within `ANCESTORS_KIN_REACH` of a kin band's standing tile
## (`ANCESTORS_KIN_BANDS`) that is NOT in the direct region — the wire's own shape. The kin sit south of
## the direct region, so the relayed area both borders it (shared edges, drawn strong) and reaches past
## it.
const ANCESTORS_KIN_BANDS := [Vector2i(4, 8), Vector2i(7, 9)]
const ANCESTORS_KIN_REACH := 2
const ANCESTORS_KIN_HOPS := 1
## A hex just outside the relayed region's southern edge, well clear of the direct region — ink there
## is the relayed outline and nothing else.
const ANCESTORS_KIN_PROBE_TILE := Vector2i(5, 11)

func _ancestors_relay_tiles() -> Array[Vector2i]:
	var direct := {}
	for tile in _ancestors_reach_tiles():
		direct[tile] = true
	var tiles: Array[Vector2i] = []
	for row in range(GRID_H):
		for col in range(GRID_W):
			var tile := Vector2i(col, row)
			if direct.has(tile):
				continue
			for kin in ANCESTORS_KIN_BANDS:
				if _map._hex_distance(kin.x, kin.y, col, row) <= ANCESTORS_KIN_REACH:
					tiles.append(tile)
					break
	return tiles

func _ancestors_ground_terrain() -> Array:
	var arr: Array = []
	arr.resize(GRID_W * GRID_H)
	for y in range(GRID_H):
		for x in range(GRID_W):
			arr[y * GRID_W + x] = ANCESTORS_GROUND_IDS[mini(x / ANCESTORS_GROUND_BAND_COLS,
				ANCESTORS_GROUND_IDS.size() - 1)]
	return arr

func _ancestors_reach_tiles() -> Array[Vector2i]:
	var tiles: Array[Vector2i] = []
	for row in range(GRID_H):
		for col in range(GRID_W):
			var inside: bool = _map._hex_distance(ANCESTORS_ANCHOR.x, ANCESTORS_ANCHOR.y, col, row) \
				<= ANCESTORS_DISK_RADIUS
			for road in ANCESTORS_ROAD_TILES:
				if _map._hex_distance(int(road[0]), int(road[1]), col, row) <= ANCESTORS_ROAD_REACH:
					inside = true
			if inside:
				tiles.append(Vector2i(col, row))
	return tiles

func _snapshot_band_ancestors(with_anchor: bool) -> Dictionary:
	var band := _band([], 2, 0)
	band["has_belief_anchor"] = with_anchor
	band["belief_anchor_x"] = ANCESTORS_ANCHOR.x if with_anchor else 0
	band["belief_anchor_y"] = ANCESTORS_ANCHOR.y if with_anchor else 0
	var xs := PackedInt32Array()
	var ys := PackedInt32Array()
	if with_anchor:
		for tile in _ancestors_reach_tiles():
			xs.append(tile.x)
			ys.append(tile.y)
	band["belief_reach_x"] = xs
	band["belief_reach_y"] = ys
	var snap := _base_snapshot(band, [])
	snap["routes"] = _road_run(ANCESTORS_ROAD_TILES, HudRouteVocab.RUNG_KEY_DIRT_ROAD, ROAD_KEPT,
		ROAD_IDLE_RUNG_METER)
	return snap

func _hex_probe_rect(image: Image, tile: Vector2i, radii: float) -> Rect2i:
	var center: Vector2 = _map._hex_center(tile.x, tile.y, _map.last_hex_radius, _map.last_origin)
	var px_scale := float(image.get_width()) / maxf(get_viewport().get_visible_rect().size.x, 1.0)
	var half: float = radii * float(_map.last_hex_radius) * px_scale
	return Rect2i(Vector2i(int(center.x * px_scale - half), int(center.y * px_scale - half)),
		Vector2i(int(half * 2.0), int(half * 2.0)))

## **STATE "remembered bands" — A TIE'S GHOST ON THE MAP.** One live band (own tile, no ghost) beside
## three remembered ones at tie strength 1.0 / 0.4 / 0.0 (parked), plus a FOURTH subject that is live
## (has a band marker) and must draw no ghost, and a SECOND tie to the faded subject with an older
## sighting + weaker strength (the latest sighting places it, the strongest strength fades it).
## Judged by the PNG (`map_remembered_bands.png`: grey, graded, parked still faint) and by
## mean |dL| against the same frame with no ties.
const REMEMBERED_LIVE_BAND_ID := 900
const REMEMBERED_TILES := [Vector2i(5, 3), Vector2i(8, 3), Vector2i(11, 3)]
# Strength runs OPPOSITE to freshness on purpose: the ghost fades by the age of the news, so the
# strongest tie must be the faintest ghost (strength is how well you know them, not how fresh).
const REMEMBERED_STRENGTHS := [0.0, 0.5, 1.0]
const REMEMBERED_NEWS_AGES := [0, 15, 30]   # turns old at REMEMBERED_TURN (fresh / halfway / fully faded)
const REMEMBERED_POSTED_HOST_ID := 930      # the viewer has people STATIONED with this band: it is still drawn, and named
const REMEMBERED_POSTED_HOST_TILE := Vector2i(8, 8)
const REMEMBERED_POSTED_PARTY_TILE := REMEMBERED_POSTED_HOST_TILE   # the party stands WITH its host
const REMEMBERED_OUTBOUND_HOST_ID := 931    # a party is only WALKING there: the ghost stays
const REMEMBERED_OUTBOUND_HOST_TILE := Vector2i(5, 8)
const REMEMBERED_OUTBOUND_PARTY_TILE := Vector2i(4, 8)
const REMEMBERED_STALE_TILE := Vector2i(2, 9)   # an older sighting of the faded subject: must NOT draw
const REMEMBERED_LIVE_TILE := Vector2i(11, 9)
const REMEMBERED_TURN := 40   # the frame's published turn; contact stamps run one behind it
const REMEMBERED_RESOLVED_TURN := REMEMBERED_TURN - HudConnectionsVocab.RESOLVED_TURN_LAG
const REMEMBERED_STALE_TURNS_AGO := 20   # older than the REMEMBERED_NEWS_AGES[1] sighting of the same subject
const REMEMBERED_STALE_STRENGTH := 0.1
const REMEMBERED_LIVE_SUBJECT_ID := 920
const REMEMBERED_FADED_SUBJECT_ID := 911
const REMEMBERED_SUBJECT_ID_BASE := 910
const REMEMBERED_PROBE_RADII := 0.5

func _remembered_ties() -> Array:
	var ties: Array = []
	for i in range(REMEMBERED_TILES.size()):
		ties.append({"observer_band_id": REMEMBERED_LIVE_BAND_ID,
			"subject_band_id": REMEMBERED_SUBJECT_ID_BASE + i,
			"subject_name": "Goosefen" if i == 1 else "People %d" % i,
			"strength": REMEMBERED_STRENGTHS[i],
			"last_seen_x": REMEMBERED_TILES[i].x, "last_seen_y": REMEMBERED_TILES[i].y,
			"last_seen_turn": REMEMBERED_RESOLVED_TURN - REMEMBERED_NEWS_AGES[i]})
	ties.append({"observer_band_id": REMEMBERED_LIVE_BAND_ID + 1,
		"subject_band_id": REMEMBERED_FADED_SUBJECT_ID,
		"subject_name": "Goosefen", "strength": REMEMBERED_STALE_STRENGTH,
		"last_seen_x": REMEMBERED_STALE_TILE.x, "last_seen_y": REMEMBERED_STALE_TILE.y,
		"last_seen_turn": REMEMBERED_RESOLVED_TURN - REMEMBERED_STALE_TURNS_AGO})
	ties.append({"observer_band_id": REMEMBERED_LIVE_BAND_ID,
		"subject_band_id": REMEMBERED_LIVE_SUBJECT_ID,
		"subject_name": "Livefen", "strength": 0.9,
		"last_seen_x": REMEMBERED_LIVE_TILE.x, "last_seen_y": REMEMBERED_LIVE_TILE.y,
		"last_seen_turn": REMEMBERED_RESOLVED_TURN})
	ties.append({"observer_band_id": REMEMBERED_LIVE_BAND_ID,
		"subject_band_id": REMEMBERED_POSTED_HOST_ID,
		"subject_name": "Posthost", "strength": 0.5,
		"last_seen_x": REMEMBERED_POSTED_HOST_TILE.x, "last_seen_y": REMEMBERED_POSTED_HOST_TILE.y,
		"last_seen_turn": REMEMBERED_RESOLVED_TURN})
	ties.append({"observer_band_id": REMEMBERED_LIVE_BAND_ID,
		"subject_band_id": REMEMBERED_OUTBOUND_HOST_ID,
		"subject_name": "Walkhost", "strength": 0.5,
		"last_seen_x": REMEMBERED_OUTBOUND_HOST_TILE.x, "last_seen_y": REMEMBERED_OUTBOUND_HOST_TILE.y,
		"last_seen_turn": REMEMBERED_RESOLVED_TURN})
	return ties

## A station party (issue #774): `host` rides the expedition's destination band, `phase` decides whether
## it has arrived (stationed: the host's ghost still draws, under the party's marker) or is still walking (outbound: it is not).
func _remembered_station_party(entity: int, tile: Vector2i, host: int, phase: String) -> Dictionary:
	var party := _expedition(entity, tile.x, tile.y, phase)
	party["expedition_mission"] = HudExpeditionVocab.EXPEDITION_MISSION_STATION
	party["expedition_destination_band"] = host
	return party

func _remembered_band_states() -> void:
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	var snapshot := _snapshot_stack(1)
	var own: Dictionary = snapshot["populations"][0]
	own["band_id"] = REMEMBERED_LIVE_BAND_ID
	var live := _band_at(STACK_ENTITY_BASE + 40, REMEMBERED_LIVE_TILE.x, REMEMBERED_LIVE_TILE.y,
		STAGE_NOMADIC, 1)
	live["band_id"] = REMEMBERED_LIVE_SUBJECT_ID
	snapshot["populations"].append(live)
	snapshot["populations"].append(_remembered_station_party(STACK_ENTITY_BASE + 41,
		REMEMBERED_POSTED_PARTY_TILE, REMEMBERED_POSTED_HOST_ID, "stationed"))
	snapshot["populations"].append(_remembered_station_party(STACK_ENTITY_BASE + 42,
		REMEMBERED_OUTBOUND_PARTY_TILE, REMEMBERED_OUTBOUND_HOST_ID, "outbound"))
	snapshot["turn"] = REMEMBERED_TURN
	_map.set_connections([])
	_display_snapshot(snapshot)
	_map.set_current_turn(REMEMBERED_TURN)
	_map.selected_unit_id = -1
	_map._fit_map_to_view()
	await _settle()
	var bare: Image = await _capture()
	_map.set_connections(_remembered_ties())
	await _settle()
	var ghosts: Image = await _capture()
	await _save("map_remembered_bands")
	var deltas: Array = []
	for tile in REMEMBERED_TILES:
		deltas.append(_mean_abs_delta(bare, ghosts, _hex_probe_rect(ghosts, tile, REMEMBERED_PROBE_RADII)))
	_assert_map("remembered - news a full fade window old still shows faintly (%.4f)" % deltas[2], deltas[2] > 0.0)
	_assert_map("remembered - opacity grades by news AGE, against strength (%.4f > %.4f > %.4f)" % [deltas[0], deltas[1], deltas[2]],
		deltas[0] > deltas[1] and deltas[1] > deltas[2])
	_assert_map("remembered - a host we are stationed with is still drawn (the party's flag names nobody)",
		_count_changed_pixels(bare, ghosts, _hex_probe_rect(ghosts, REMEMBERED_POSTED_HOST_TILE, REMEMBERED_PROBE_RADII)) > 0)
	_assert_map("remembered - a host a party is only walking to keeps its ghost",
		_mean_abs_delta(bare, ghosts, _hex_probe_rect(ghosts, REMEMBERED_OUTBOUND_HOST_TILE, REMEMBERED_PROBE_RADII)) > 0.0)
	_assert_map("remembered - an older sighting of the same subject draws nothing",
		_count_changed_pixels(bare, ghosts, _hex_probe_rect(ghosts, REMEMBERED_STALE_TILE, REMEMBERED_PROBE_RADII)) == 0)
	_assert_map("remembered - a subject with a live band marker draws no ghost",
		_count_changed_pixels(bare, ghosts, _hex_probe_rect(ghosts, REMEMBERED_LIVE_TILE, REMEMBERED_PROBE_RADII)) == 0)
	var rows: Array = _map.remembered_bands()
	_assert_map("remembered - one row per unseen subject", rows.size() == REMEMBERED_TILES.size() + 2)   # + the stationed host + the outbound host
	var faded: Dictionary = {}
	for row in rows:
		if int(row["subject_band_id"]) == REMEMBERED_FADED_SUBJECT_ID:
			faded = row
	_assert_map("remembered - latest sighting places it and ages it",
		int(faded.get("last_seen_x", -1)) == REMEMBERED_TILES[1].x
			and int(faded.get("news_age", -1)) == REMEMBERED_NEWS_AGES[1])
	var info: Dictionary = _map._tile_info_at(REMEMBERED_TILES[1].x, REMEMBERED_TILES[1].y)
	_assert_map("remembered - the hex tooltip info carries the ghost",
		(info.get("remembered_bands", []) as Array).size() == 1)
	var hover := ConnectionsRoster.remembered_hover_line(faded, HudBandLaborState.new())
	_assert_map("remembered - hover line names the band and when (%s)" % hover,
		hover == "Goosefen — last seen turn %d, may have moved" % (REMEMBERED_RESOLVED_TURN - REMEMBERED_NEWS_AGES[1]))
	# A remembered host with our party stationed on its tile: ghost token + badge, the party drawn as no card
	# of its own (but still in the tile's occupant list); the outbound party's tile wears none.
	_assert_map("remembered - the stationed host's ghost wears the anchor badge",
		_map.station_badge_tiles().has(REMEMBERED_POSTED_HOST_TILE)
			and not _map.station_badge_tiles().has(REMEMBERED_OUTBOUND_PARTY_TILE)
			and not _map.station_badge_tiles().has(REMEMBERED_OUTBOUND_HOST_TILE))
	_assert_map("remembered - the badged party stays selectable (still in the tile's occupants)",
		_map._units_on_tile(REMEMBERED_POSTED_HOST_TILE.x, REMEMBERED_POSTED_HOST_TILE.y).size() == 1)
	_map.set_connections([])

## **STATE "station badge" - A STATIONED DELEGATE IS A BADGE ON ITS HOST'S TOKEN.** Three hexes: a LIVE
## foreign host with our party stationed on it (host token + badge, no party card), a REMEMBERED host with
## our party on its tile (ghost token + pill + badge), and a STALE ghost whose host our party is stationed
## with ELSEWHERE (different tiles: no badge anywhere, the party draws its own disc, the ghost is ordinary).
const STATION_LIVE_HOST_ID := 960
const STATION_LIVE_TILE := Vector2i(7, 5)
const STATION_GHOST_HOST_ID := 961
const STATION_GHOST_TILE := Vector2i(3, 6)
const STATION_STALE_HOST_ID := 962
const STATION_STALE_GHOST_TILE := Vector2i(11, 5)
const STATION_STALE_PARTY_TILE := Vector2i(11, 8)
const STATION_ENTITY_BASE := 7000
const STATION_CROP_HALF := 70.0
const STATION_BADGE_MAX_TOKEN_RADII := 1.2  # the badge centre stays within about one token radius of the token's
const STATION_FOOD_SITE_MODULE := "berry_patch"

## The anchor badge hugs the TOKEN: its centre within ~1 token radius of the token's, and its disc clear of
## every corner secondary slot's marker box (a food site is staged on each host hex).
func _assert_station_badge_on_token(label: String, radius: float) -> void:
	var geometry: Dictionary = _map._band_markers.station_badge_geometry()
	_assert_map("station badge (%s) - both hosts drew a badge" % label,
		geometry.has(STATION_LIVE_TILE) and geometry.has(STATION_GHOST_TILE))
	for tile in [STATION_LIVE_TILE, STATION_GHOST_TILE]:
		if not geometry.has(tile):
			continue
		var entry: Dictionary = geometry[tile]
		var token_r: float = entry["token_radius"]
		var offset: float = (entry["center"] as Vector2).distance_to(entry["token_center"])
		_assert_map("station badge (%s) - the badge centre rides on its token (%.1f px, token radius %.1f)" % [label, offset, token_r],
			offset <= token_r * STATION_BADGE_MAX_TOKEN_RADII)
		var icon_half: float = maxf(MAP_VIEW.SECONDARY_ICON_MIN_SIZE, MAP_VIEW.SECONDARY_ICON_SIZE_FACTOR * radius) * 0.5
		var clear := true
		for slot in range(MAP_VIEW.SECONDARY_SLOT_OFFSETS.size()):
			var slot_center: Vector2 = _map.secondary_slot_center(entry["token_center"], slot, radius)
			var nearest := Vector2(
				clampf((entry["center"] as Vector2).x, slot_center.x - icon_half, slot_center.x + icon_half),
				clampf((entry["center"] as Vector2).y, slot_center.y - icon_half, slot_center.y + icon_half))
			if nearest.distance_to(entry["center"]) < float(entry["radius"]):
				clear = false
		_assert_map("station badge (%s) - the disc clears every secondary slot's marker box on %s" % [label, tile], clear)

func _station_badge_states() -> void:
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	var snapshot := _snapshot_stack(1)
	var host := _band_at(STATION_ENTITY_BASE, STATION_LIVE_TILE.x, STATION_LIVE_TILE.y, STAGE_NOMADIC, 1)
	host["band_id"] = STATION_LIVE_HOST_ID
	snapshot["populations"].append(host)
	snapshot["populations"].append(_remembered_station_party(STATION_ENTITY_BASE + 1,
		STATION_LIVE_TILE, STATION_LIVE_HOST_ID, "stationed"))
	snapshot["populations"].append(_remembered_station_party(STATION_ENTITY_BASE + 2,
		STATION_GHOST_TILE, STATION_GHOST_HOST_ID, "stationed"))
	snapshot["populations"].append(_remembered_station_party(STATION_ENTITY_BASE + 3,
		STATION_STALE_PARTY_TILE, STATION_STALE_HOST_ID, "stationed"))
	snapshot["turn"] = GHOST_NAME_TURN
	var sites: Array = snapshot.get("food_modules", [])
	for site_tile in [STATION_LIVE_TILE, STATION_GHOST_TILE]:
		sites.append({"x": site_tile.x, "y": site_tile.y, "module": STATION_FOOD_SITE_MODULE, "kind": "forage"})
	snapshot["food_modules"] = sites
	_map.set_connections([
		_ghost_tie(STATION_GHOST_HOST_ID, STATION_GHOST_TILE, "Sorrelbank", 1, 1),
		_ghost_tie(STATION_STALE_HOST_ID, STATION_STALE_GHOST_TILE, "Staleford", 3, 2),
	])
	_display_snapshot(snapshot)
	_map.set_current_turn(GHOST_NAME_TURN)
	_map.selected_unit_id = -1
	_map._fit_map_to_view()
	await _settle()
	var tiles: Array = _map.station_badge_tiles()
	_assert_map("station badge - a live host wears the badge on its own tile", tiles.has(STATION_LIVE_TILE))
	_assert_map("station badge - a remembered host wears it on its ghost's tile", tiles.has(STATION_GHOST_TILE))
	_assert_map("station badge - a party on a different tile from its stale ghost badges nothing",
		not tiles.has(STATION_STALE_GHOST_TILE) and not tiles.has(STATION_STALE_PARTY_TILE) and tiles.size() == 2)
	var badges: Dictionary = _map.station_badges()
	_assert_map("station badge - the predicate names the two parties on their host tiles",
		badges.has(STATION_LIVE_TILE) and badges.has(STATION_GHOST_TILE) and badges.size() == 2)
	_assert_map("station badge - a badged party stays in its tile's occupants (selectable)",
		_map._units_on_tile(STATION_LIVE_TILE.x, STATION_LIVE_TILE.y).size() == 2)
	_assert_map("station badge - the stale ghost still names itself",
		_map._band_markers.ghost_label_rects().has(STATION_STALE_HOST_ID))
	var fitted_radius: float = _map.last_hex_radius
	_assert_station_badge_on_token("pill zoom", fitted_radius)
	await _save("map_station_badge")
	for entry in [["live", STATION_LIVE_TILE], ["ghost", STATION_GHOST_TILE], ["stale_party", STATION_STALE_PARTY_TILE]]:
		var center: Vector2 = _map._hex_center(entry[1].x, entry[1].y, _map.last_hex_radius, _map.last_origin)
		await _save_crop_px("map_station_badge_" + String(entry[0]), center, STATION_CROP_HALF)
	# ...and just above ICON_MIN_DETAIL_RADIUS, the smallest zoom the badge draws at.
	var low_terrain: Array = []
	low_terrain.resize(NAME_PILL_GATE_BELOW_GRID_W * NAME_PILL_GATE_BELOW_GRID_H)
	low_terrain.fill(TERRAIN_ID)
	snapshot["grid"] = {"width": NAME_PILL_GATE_BELOW_GRID_W, "height": NAME_PILL_GATE_BELOW_GRID_H, "wrap_horizontal": false}
	snapshot["overlays"] = {"terrain": low_terrain}
	_display_snapshot(snapshot)
	_map._fit_map_to_view()
	await _settle()
	_assert_map("premise: the low-zoom frame sits just above the detail gate (radius %.1f)" % _map.last_hex_radius,
		_map.last_hex_radius >= MAP_VIEW.ICON_MIN_DETAIL_RADIUS
			and _map.last_hex_radius < MAP_VIEW.BAND_NAME_PILL_MIN_RADIUS)
	_assert_station_badge_on_token("low zoom", _map.last_hex_radius)
	await _save("map_station_badge_lowzoom")
	_map.set_connections([])

## **STATE "remembered band names" - A GHOST WEARS A DIMMED NAME PILL.** The crowded 35x32 grid (pill
## zoom). A live band sits at the west tile; ghost A stands on the ADJACENT tile (its long name collides
## with the live pill: skipped); ghost B stands six tiles out (clear: placed, faction-coloured border);
## ghost C stands next to B with OLDER news (ghost-vs-ghost: skipped); ghost D is far east with no
## remembered name (falls back to the Peoples tab's `Band near (x, y)`).
const GHOST_NAME_LIVE_BAND_ID := 950
const GHOST_NAME_A_ID := 951
const GHOST_NAME_B_ID := 952
const GHOST_NAME_C_ID := 953
const GHOST_NAME_D_ID := 954
const GHOST_NAME_SHARED_ID := 955
const GHOST_NAME_POSTED_ID := 956           # a host our stationed party stands WITH, absent from populations
const GHOST_NAME_POSTED_NAME := "Sorrelbank"
const GHOST_NAME_POSTED_TILE := Vector2i(13, 19)
const GHOST_NAME_POSTED_PARTY_ENTITY := 9560
const GHOST_NAME_B_COLS_WEST := 6
const GHOST_NAME_D_COLS_EAST := 7
const GHOST_NAME_B_FACTION := 2
const GHOST_NAME_TURN := 40
const GHOST_NAME_B_AGE := 6      # turns old; the pill takes this age's alpha
const GHOST_NAME_C_AGE := 9      # older than B, so B places first

func _ghost_tie(subject: int, tile: Vector2i, name: String, age: int, faction: Variant) -> Dictionary:
	var tie := {"observer_band_id": GHOST_NAME_LIVE_BAND_ID, "subject_band_id": subject,
		"subject_name": name, "strength": 0.5,
		"last_seen_x": tile.x, "last_seen_y": tile.y,
		"last_seen_turn": GHOST_NAME_TURN - HudConnectionsVocab.RESOLVED_TURN_LAG - age}
	if faction != null:
		tie["subject_faction"] = faction
	return tie

func _remembered_band_name_states() -> void:
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	var snapshot := _snapshot_band_names_crowded()
	var west: Dictionary = snapshot["populations"][0]
	west["band_id"] = GHOST_NAME_LIVE_BAND_ID
	var posted_party := _expedition(GHOST_NAME_POSTED_PARTY_ENTITY, GHOST_NAME_POSTED_TILE.x,
		GHOST_NAME_POSTED_TILE.y, "stationed")
	posted_party["expedition_mission"] = HudExpeditionVocab.EXPEDITION_MISSION_STATION
	posted_party["expedition_destination_band"] = GHOST_NAME_POSTED_ID
	posted_party["band_id"] = GHOST_NAME_POSTED_ID + 1
	snapshot["populations"] = [west, posted_party]
	snapshot["turn"] = GHOST_NAME_TURN
	_map.set_connections([])
	_display_snapshot(snapshot)
	_map.set_current_turn(GHOST_NAME_TURN)
	_map.selected_unit_id = -1
	_map.selected_tile = Vector2i(-1, -1)
	_map._fit_map_to_view()
	var row := NAME_PILL_CULL_WEST_TILE.y
	var tile_a := NAME_PILL_CULL_EAST_TILE
	var tile_b := Vector2i(NAME_PILL_CULL_WEST_TILE.x - GHOST_NAME_B_COLS_WEST, row)
	var tile_c := Vector2i(tile_b.x - 1, row)
	var tile_d := Vector2i(NAME_PILL_CULL_WEST_TILE.x + GHOST_NAME_D_COLS_EAST, row)
	_map.set_connections([
		_ghost_tie(GHOST_NAME_A_ID, tile_a, NAME_PILL_LONG_NAME, 1, 0),
		_ghost_tie(GHOST_NAME_B_ID, tile_b, NAME_PILL_LONG_NAME, GHOST_NAME_B_AGE, GHOST_NAME_B_FACTION),
		_ghost_tie(GHOST_NAME_C_ID, tile_c, NAME_PILL_LONG_NAME, GHOST_NAME_C_AGE, 1),
		_ghost_tie(GHOST_NAME_D_ID, tile_d, "", 2, null),
		_ghost_tie(GHOST_NAME_POSTED_ID, GHOST_NAME_POSTED_TILE, GHOST_NAME_POSTED_NAME, 1, 8),
	])
	await _settle()
	_assert_map("premise: the ghost-name frame is at pill zoom (radius %.1f >= %.1f)"
			% [_map.last_hex_radius, MAP_VIEW.BAND_NAME_PILL_MIN_RADIUS],
		_map.last_hex_radius >= MAP_VIEW.BAND_NAME_PILL_MIN_RADIUS)
	await _save("map_remembered_band_names")
	var rects: Dictionary = _map._band_markers.ghost_label_rects()
	_assert_map("ghost names - a clear ghost's pill rect was placed", rects.has(GHOST_NAME_B_ID))
	_assert_map("ghost names - a ghost whose pill would cover a live band's pill is skipped",
		not rects.has(GHOST_NAME_A_ID) and _map.band_label_tiles().has(NAME_PILL_CULL_WEST_TILE))
	_assert_map("ghost names - of two colliding ghosts the newer sighting keeps its pill",
		rects.has(GHOST_NAME_B_ID) and not rects.has(GHOST_NAME_C_ID))
	_assert_map("ghost names - a host with our party stationed on its hex is NAMED there (its flag is nameless)",
		rects.has(GHOST_NAME_POSTED_ID))
	_assert_map("ghost names - a nameless tie still gets a pill (the Peoples tab's fallback label)",
		rects.has(GHOST_NAME_D_ID))
	var label_d := ""
	for r in _map.remembered_bands():
		if int(r["subject_band_id"]) == GHOST_NAME_D_ID:
			label_d = ConnectionsRoster.subject_label(r, HudBandLaborState.new())
	_assert_map("ghost names - the fallback is never a raw BandId (%s)" % label_d,
		label_d != "" and label_d.find(str(GHOST_NAME_D_ID)) < 0)
	var live_off: Rect2 = _map._band_markers.name_pill_offset(NAME_PILL_CULL_WEST_TILE)
	var live_center: Vector2 = _map._hex_center_wrapped(NAME_PILL_CULL_WEST_TILE.x,
		NAME_PILL_CULL_WEST_TILE.y, _map.last_hex_radius, _map.last_origin)
	var live_rect := Rect2(live_center + live_off.position, live_off.size)
	var hits_live := false
	for rect in rects.values():
		if (rect as Rect2).intersects(live_rect):
			hits_live = true
	_assert_map("ghost names - no ghost pill overlaps a live pill", not hits_live)
	# Dimmed: the ghost plate's brightest pixel (its text) sits below the live plate's.
	var frame: Image = await _capture()
	var px_scale := float(frame.get_width()) / maxf(get_viewport().get_visible_rect().size.x, 1.0)
	var ghost_peak := _peak_luma(frame, rects[GHOST_NAME_B_ID], px_scale)
	var live_peak := _peak_luma(frame, live_rect, px_scale)
	_assert_map("ghost names - the ghost's text is dimmer than a live pill's (%.3f < %.3f)" % [ghost_peak, live_peak],
		ghost_peak < live_peak)
	# A Trade sheet's passive highlight rings the live-tie ghost's hex like a visible band's, and a click on
	# it is captured (fog is exercised by ui_preview's `trade` chapter, which owns the descriptor).
	_map.set_targeting({
		"active": true, TargetingController.TARGETING_PASSIVE_KEY: true,
		"command": TargetingController.VERB_PICK_COMMAND_TRADE, "need": "tile",
		"origin_x": NAME_PILL_CULL_WEST_TILE.x, "origin_y": NAME_PILL_CULL_WEST_TILE.y,
		"context_label": "Band 1",
		TargetingController.TARGETING_HIGHLIGHT_TILES_KEY: [tile_b],
	})
	await _settle()
	await _save("map_remembered_band_ring")
	_assert_map("ghost names - a live-tie ghost's hex is ringed and its click captured under the Trade highlight",
		_map._annotations.highlighted_at(tile_b.x, tile_b.y) and _map.targeting_click_captures(tile_b.x, tile_b.y))
	_map.set_targeting({})
	# THE GHOST SITS WHERE THE PEOPLE LAST KNOWS THE BAND IS: of two bands' ties to one subject, the freshest
	# `last_seen_turn` places it, and on equal turns the lower observer id does.
	var tie_turn := GHOST_NAME_TURN - HudConnectionsVocab.RESOLVED_TURN_LAG - 1
	var older := {"observer_band_id": 2, "subject_band_id": GHOST_NAME_SHARED_ID, "strength": 0.0,
		"last_seen_x": 1, "last_seen_y": 1, "last_seen_turn": tie_turn - 3}
	var tied_high := {"observer_band_id": 9, "subject_band_id": GHOST_NAME_SHARED_ID, "strength": 0.0,
		"last_seen_x": 4, "last_seen_y": 4, "last_seen_turn": tie_turn}
	var tied_low := {"observer_band_id": 5, "subject_band_id": GHOST_NAME_SHARED_ID, "strength": 0.25,
		"last_seen_x": 6, "last_seen_y": 6, "last_seen_turn": tie_turn}
	_map.set_connections([older, tied_high, tied_low])
	var shared_row: Dictionary = {}
	for ghost_row in _map.remembered_bands():
		if int(ghost_row["subject_band_id"]) == GHOST_NAME_SHARED_ID:
			shared_row = ghost_row
	_assert_map("ghost names - across observers the freshest sighting places the ghost, ties to the lower observer id",
		int(shared_row.get("last_seen_x", -1)) == 6 and int(shared_row.get("observer_band_id", -1)) == 5)
	_map.set_connections([])

func _peak_luma(image: Image, rect: Rect2, px_scale: float) -> float:
	var peak := 0.0
	for y in range(maxi(int(rect.position.y * px_scale), 0), mini(int(rect.end.y * px_scale), image.get_height())):
		for x in range(maxi(int(rect.position.x * px_scale), 0), mini(int(rect.end.x * px_scale), image.get_width())):
			peak = maxf(peak, image.get_pixel(x, y).get_luminance())
	return peak

## Mean per-pixel |dL| between two same-size frames inside `rect` - a perceptible-magnitude measure,
## not a changed-pixel count (a count passes on an invisible 1-level wash).
func _mean_abs_delta(before: Image, after: Image, rect: Rect2i) -> float:
	var total := 0.0
	var n := 0
	for y in range(maxi(rect.position.y, 0), mini(rect.end.y, before.get_height())):
		for x in range(maxi(rect.position.x, 0), mini(rect.end.x, before.get_width())):
			total += absf(before.get_pixel(x, y).get_luminance() - after.get_pixel(x, y).get_luminance())
			n += 1
	return total / float(maxi(n, 1))

func _band_ancestors_states() -> void:
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.enable_terrain_textures(true)
	TerrainTextureManager.use_edge_blending = true
	_map._map_cache_enabled = false
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	# The SAME band with no anchor first — the control the anchored frame is diffed against.
	_display_snapshot(_snapshot_band_ancestors(false))
	_map.selected_unit_id = BAND_ENTITY
	_map._fit_map_to_view()
	await _settle()
	var bare: Image = await _capture()
	_display_snapshot(_snapshot_band_ancestors(true))
	_map.selected_unit_id = BAND_ENTITY
	await _settle()
	var anchored: Image = await _capture()
	await _save("map_band_ancestors")
	_assert_map("ancestors — the anchored band marks its belief place at %s" % ANCESTORS_ANCHOR,
		_count_changed_pixels(bare, anchored, _hex_probe_rect(anchored, ANCESTORS_ANCHOR, 0.5)) > 0)
	_assert_map("ancestors — the reach outline follows the road's bend to %s" % ANCESTORS_BEND_TILE,
		_count_changed_pixels(bare, anchored,
			_hex_probe_rect(anchored, ANCESTORS_BEND_TILE, ANCESTORS_PROBE_RADII)) > 0)
	# A band with NO anchor draws nothing of it: deselecting must not change the frame either way.
	_display_snapshot(_snapshot_band_ancestors(false))
	_map.selected_unit_id = BAND_ENTITY
	await _settle()
	_assert_map("ancestors — a band with no anchor draws no mark and no outline",
		_count_changed_pixels(bare, await _capture(), Rect2i()) == 0)
	# The same anchored region over snow, grass, forest and water.
	var over_ground := _snapshot_band_ancestors(true)
	over_ground["overlays"] = {"terrain": _ancestors_ground_terrain()}
	_display_snapshot(over_ground)
	_map.selected_unit_id = BAND_ENTITY
	await _settle()
	await _save("map_band_ancestors_ground")
	# THE KIN RELAY — the anchored band again on the desert, now with a relayed region reaching past
	# the direct one (`belief_relay_reach_x/y`). Diffed against `anchored` above, which is the same
	# frame with no relay.
	var kin := _snapshot_band_ancestors(true)
	var kin_band: Dictionary = (kin["populations"] as Array)[0]
	var kin_xs := PackedInt32Array()
	var kin_ys := PackedInt32Array()
	for tile in _ancestors_relay_tiles():
		kin_xs.append(tile.x)
		kin_ys.append(tile.y)
	kin_band["belief_relay_hops"] = ANCESTORS_KIN_HOPS
	kin_band["belief_relay_reach_x"] = kin_xs
	kin_band["belief_relay_reach_y"] = kin_ys
	_display_snapshot(kin)
	_map.selected_unit_id = BAND_ENTITY
	await _settle()
	var kin_frame: Image = await _capture()
	await _save("map_band_ancestors_kin")
	_assert_map("ancestors — the relayed region draws its own outline out to %s" % ANCESTORS_KIN_PROBE_TILE,
		_count_changed_pixels(anchored, kin_frame,
			_hex_probe_rect(kin_frame, ANCESTORS_KIN_PROBE_TILE, ANCESTORS_PROBE_RADII)) > 0)
	# SACRED SITE IS ALWAYS MARKED: with NOTHING selected the anchored band's tile still wears the mark,
	# and `show_belief_place` shades the holder's published reach (a changed pixel at the road's bend) until
	# the selection changes.
	_display_snapshot(_snapshot_band_ancestors(false))
	_map.selected_unit_id = -1
	await _settle()
	var bare_unselected: Image = await _capture()
	_display_snapshot(_snapshot_band_ancestors(true))
	_map.selected_unit_id = -1
	await _settle()
	var marked_unselected: Image = await _capture()
	await _save("map_band_ancestors_always")
	_assert_map("ancestors — the mark is drawn with nothing selected at %s" % ANCESTORS_ANCHOR,
		_count_changed_pixels(bare_unselected, marked_unselected,
			_hex_probe_rect(marked_unselected, ANCESTORS_ANCHOR, 0.5)) > 0)
	_map.selected_unit_id = BAND_ENTITY
	var pan_before: Vector2 = _map.pan_offset
	_map.show_belief_place(ANCESTORS_ANCHOR.x, ANCESTORS_ANCHOR.y, BAND_ENTITY)
	await _settle()
	_assert_map("ancestors — show ▸ pans the map to the tile", _map.pan_offset != pan_before)
	# Back to the fitted view (the shown region survives a pan) so the probe rects line up with the frames above.
	_map._fit_map_to_view()
	await _settle()
	var shown_frame: Image = await _capture()
	await _save("map_band_ancestors_show")
	_assert_map("ancestors — show ▸ shades the holder's reach out to %s" % ANCESTORS_BEND_TILE,
		_count_changed_pixels(bare_unselected, shown_frame,
			_hex_probe_rect(shown_frame, ANCESTORS_BEND_TILE, ANCESTORS_PROBE_RADII)) > 0)
	_map.selected_unit_id = -1
	_map.queue_redraw()
	await _settle()
	_assert_map("ancestors — the shown region lets go when the selection changes",
		_count_changed_pixels(shown_frame, await _capture(),
			_hex_probe_rect(shown_frame, ANCESTORS_BEND_TILE, ANCESTORS_PROBE_RADII)) > 0)
	# **A BAND STANDING ON ITS OWN SACRED SITE** — the case the urn used to vanish in (it sat at the hex
	# centre, under the band token). Sacred site is the FIRST secondary category, so the urn's key holds
	# slot 0 and a food site and a herd on the same hex follow it into slots 1 and 2.
	var on_ground := _snapshot_band_ancestors(true)
	var on_band: Dictionary = (on_ground["populations"] as Array)[0]
	on_band["current_x"] = ANCESTORS_ANCHOR.x
	on_band["current_y"] = ANCESTORS_ANCHOR.y
	on_ground["food_modules"] = [{"x": ANCESTORS_ANCHOR.x, "y": ANCESTORS_ANCHOR.y,
		"module": "berry_patch", "kind": "forage"}]
	on_ground["herds"] = [{
		"id": SACRED_SLOT_HERD_ID, "label": "Red Deer (%s)" % SACRED_SLOT_HERD_ID, "species": "Red Deer",
		"size_class": "big", "huntable": true, "ecology_phase": "thriving",
		"x": ANCESTORS_ANCHOR.x, "y": ANCESTORS_ANCHOR.y, "biomass": 600.0, "carrying_capacity": 900.0,
		"graze_range_radius": 1,
	}]
	_display_snapshot(on_ground)
	_map.selected_unit_id = -1
	_map._fit_map_to_view()
	await _settle()
	await _save("map_band_on_sacred_ground")
	var urn_slot: int = _map.secondary_slot_of(_map.secondary_belief_key(ANCESTORS_ANCHOR.x, ANCESTORS_ANCHOR.y))
	var food_slot: int = _map.secondary_slot_of(_map.secondary_food_key(ANCESTORS_ANCHOR.x, ANCESTORS_ANCHOR.y))
	var herd_slot: int = _map.secondary_slot_of(_map.secondary_herd_key(SACRED_SLOT_HERD_ID))
	_assert_map("sacred site — a band on its anchor tile: the urn holds slot 0 (got %d)" % urn_slot,
		urn_slot == 0)
	_assert_map("sacred site — a food site on that tile follows into slot 1 (got %d)" % food_slot,
		food_slot == 1)
	_assert_map("sacred site — a herd on that tile follows into slot 2 (got %d)" % herd_slot,
		herd_slot == 2)


## **STATE "unit symbols" -- THE NATO-STYLE SYMBOLS ON THE MAP.** My own placed units (rectangle frames) beside
## another people's (diamonds): a garrisoned home guard (no symbol) in a battle, a stack of two,
## a fan of four (`x4`), an army with a subordinate (headquarters staff), one engaged unit, one cut off from
## supply, a sighted raider with a heading and a last-seen army (dashed, fading). Rendered at the three zoom
## levels, then the legend. Judged by the PNGs (`map_unit_symbols_*.png`, `unit_symbol_legend.png`) and by the
## spec model the renderer built.
const SYMBOL_BAND_ID := 7
const SYMBOL_TURN := 20
const SYMBOL_HOME_TILE := Vector2i(8, 6)
const SYMBOL_STACK_TILE := Vector2i(5, 4)
const SYMBOL_FAN_TILE := Vector2i(11, 3)
const SYMBOL_ENGAGED_TILE := Vector2i(11, 8)
const SYMBOL_STAFF_TILE := Vector2i(3, 8)
const SYMBOL_SUPPLY_TILE := Vector2i(3, 9)
const SYMBOL_RAIDER_TILE := Vector2i(9, 3)
const SYMBOL_LAST_SEEN_TILE := Vector2i(13, 6)
const SYMBOL_LAST_SEEN_AGO := 4
const SYMBOL_FAN_COUNT := 4
## An army still assembling in camp (#969): one of ours, one sighted. Each is drawn as its symbol, with no heading.
const SYMBOL_ASSEMBLING_OWN_TILE := Vector2i(6, 9)
const SYMBOL_ASSEMBLING_OWN_UNIT := 20
const SYMBOL_ASSEMBLING_SIGHTED_TILE := Vector2i(2, 5)
const SYMBOL_ASSEMBLING_SIGHTED_UNIT := 104
const SYMBOL_ASSEMBLING_SIGHTED_FACTION := 1
const SYMBOL_ASSEMBLING_SIZE := 12
## An own scouting party following the raider, and another people's scouts the viewer has sighted.
const SYMBOL_OWN_SCOUT_TILE := Vector2i(6, 2)
const SYMBOL_SEEN_SCOUT_TILE := Vector2i(13, 3)
const SYMBOL_OWN_SCOUT_BAND := 21
const SYMBOL_RAIDER_UNIT := 101
## The server's synthetic key for an enemy recon party in the sighted list: 2^62 + a band id.
const SYMBOL_SEEN_SCOUT_UNIT := (1 << 62) + 3
const SYMBOL_SCOUT_SIZE := 3
const SYMBOL_SEEN_SCOUT_FACTION := 2
## The grids the three zoom levels render on: the harness's own 16x12 (hexes big enough for names), a
## middling one (icons and level marks, no names) and the far-zoom one (frames only).
const SYMBOL_MID_GRID := Vector2i(FAR_GRID_W, FAR_GRID_H)
const SYMBOL_FAR_GRID := Vector2i(110, 80)
const SYMBOL_CROP_HALF := 90.0
const SYMBOL_LEGEND_FRAME := "unit_symbol_legend"

func _symbol_unit(id: int, name: String, kind: String, parent: int, tile: Vector2i, warriors: int,
		level: int, status: String = "home") -> Dictionary:
	return {"id": id, "name": name, "kind": kind, "parent": parent, "x": tile.x, "y": tile.y,
		"warriors": warriors, "level": level, "status": status, "home_band": SYMBOL_BAND_ID, "has_home_band": true,
		"station_band": SYMBOL_BAND_ID, "has_station": true, "walking_to": 0, "walk_turns_left": 0,
		"battle": 0, "in_supply": status != "home", "target_band": 0, "target_unit": 0}

func _symbol_army() -> Array:
	var units: Array = []
	units.append(_symbol_unit(1, "Fen Host", "root", 0, Vector2i.ZERO, 120, 4))
	var home := _symbol_unit(2, "Home squad", "squad", 1, SYMBOL_HOME_TILE, 12, 0)
	home["battle"] = 1
	units.append(home)
	var spears := _symbol_unit(3, "Spear company", "unit", 1, SYMBOL_STACK_TILE, 20, 1, "marching")
	spears["target_band"] = SYMBOL_BAND_ID
	units.append(spears)
	units.append(_symbol_unit(4, "Axe company", "unit", 1, SYMBOL_STACK_TILE, 14, 1, "marching"))
	var wolves := _symbol_unit(6, "Wolf company", "unit", 1, SYMBOL_ENGAGED_TILE, 9, 1, "engaged")
	wolves["battle"] = 2
	units.append(wolves)
	units.append(_symbol_unit(8, "Third Army", "unit", 1, SYMBOL_STAFF_TILE, 30, 3, "marching"))
	var cut_off := _symbol_unit(9, "Far company", "unit", 8, SYMBOL_SUPPLY_TILE, 6, 1, "marching")
	cut_off["target_band"] = SYMBOL_BAND_ID
	cut_off["in_supply"] = false
	units.append(cut_off)
	for i in range(SYMBOL_FAN_COUNT):
		units.append(_symbol_unit(10 + i, "Squad %d" % (i + 1), "unit", 1, SYMBOL_FAN_TILE, 5 + i, 0, "marching"))
	var assembling := _symbol_unit(SYMBOL_ASSEMBLING_OWN_UNIT, "Raising company", "unit", 1,
		SYMBOL_ASSEMBLING_OWN_TILE, SYMBOL_ASSEMBLING_SIZE, 1, HudArmyVocab.STATUS_ASSEMBLING)
	assembling["target_band"] = SYMBOL_BAND_ID
	units.append(assembling)
	return units

func _symbol_sighted() -> Array:
	return [
		{"unit": SYMBOL_ASSEMBLING_SIGHTED_UNIT, "faction": SYMBOL_ASSEMBLING_SIGHTED_FACTION, "unit_name": "Raising host",
			"people_name": "Red Fen", "x": SYMBOL_ASSEMBLING_SIGHTED_TILE.x, "y": SYMBOL_ASSEMBLING_SIGHTED_TILE.y,
			"size_low": SYMBOL_ASSEMBLING_SIZE, "size_high": SYMBOL_ASSEMBLING_SIZE, "first_seen_turn": SYMBOL_TURN, "level": 1, "level_word": "Company",
			"status": HudArmyVocab.STATUS_ASSEMBLING, "prev_x": SYMBOL_ASSEMBLING_SIGHTED_TILE.x,
			"prev_y": SYMBOL_ASSEMBLING_SIGHTED_TILE.y, "in_sight": true, "last_seen_turn": SYMBOL_TURN,
			"kind": UnitSymbolRenderer.SIGHTED_KIND_ARMY},
		{"unit": 101, "faction": 1, "unit_name": "Raiders", "people_name": "Red Fen", "x": SYMBOL_RAIDER_TILE.x,
			"y": SYMBOL_RAIDER_TILE.y, "size_low": 18, "size_high": 18, "first_seen_turn": 14, "level": 1, "level_word": "Company",
			"status": "marching", "prev_x": SYMBOL_RAIDER_TILE.x - 1, "prev_y": SYMBOL_RAIDER_TILE.y,
			"in_sight": true, "last_seen_turn": SYMBOL_TURN, "kind": UnitSymbolRenderer.SIGHTED_KIND_ARMY},
		{"unit": 102, "faction": 2, "unit_name": "Stone Ward", "people_name": "Cairn", "x": SYMBOL_LAST_SEEN_TILE.x,
			"y": SYMBOL_LAST_SEEN_TILE.y, "size_low": 25, "size_high": 25, "first_seen_turn": 8, "level": 2, "level_word": "Host",
			"status": "arrived", "prev_x": SYMBOL_LAST_SEEN_TILE.x, "prev_y": SYMBOL_LAST_SEEN_TILE.y,
			"in_sight": false, "last_seen_turn": SYMBOL_TURN - SYMBOL_LAST_SEEN_AGO,
			"kind": UnitSymbolRenderer.SIGHTED_KIND_ARMY},
		{"unit": SYMBOL_SEEN_SCOUT_UNIT, "faction": SYMBOL_SEEN_SCOUT_FACTION, "unit_name": "Cairn Scouts",
			"people_name": "Cairn", "x": SYMBOL_SEEN_SCOUT_TILE.x, "y": SYMBOL_SEEN_SCOUT_TILE.y,
			"size_low": SYMBOL_SCOUT_SIZE, "size_high": SYMBOL_SCOUT_SIZE, "first_seen_turn": 18, "level": 0, "level_word": "recon",
			"status": "following", "prev_x": SYMBOL_SEEN_SCOUT_TILE.x, "prev_y": SYMBOL_SEEN_SCOUT_TILE.y,
			"in_sight": true, "last_seen_turn": SYMBOL_TURN, "kind": UnitSymbolRenderer.SIGHTED_KIND_SCOUTS},
	]

func _symbol_own_scouts() -> Dictionary:
	var party := _expedition(SYMBOL_OWN_SCOUT_BAND, SYMBOL_OWN_SCOUT_TILE.x, SYMBOL_OWN_SCOUT_TILE.y, "outbound")
	party["band_id"] = SYMBOL_OWN_SCOUT_BAND
	party[UnitSymbolRenderer.PARTY_FOLLOW_KEY] = SYMBOL_RAIDER_UNIT
	return party

func _symbol_spec(specs: Array, id: int, side: String) -> Dictionary:
	for spec in specs:
		if int(spec[UnitSymbolRenderer.SPEC_ID]) == id and String(spec[UnitSymbolRenderer.SPEC_SIDE]) == side:
			return spec
	return {}

func _center_symbols_on(tile: Vector2i) -> void:
	_map._fit_map_to_view()
	_map.pan_offset += get_viewport().get_visible_rect().size * 0.5 \
		- _map._hex_center(tile.x, tile.y, _map.last_hex_radius, _map.last_origin)
	_map.queue_redraw()

## Show the symbols fixture on a grid of `dims` (the units sit in its top-left 16x12 corner), the map fitted.
func _display_symbol_grid(dims: Vector2i) -> void:
	var snapshot := _snapshot_stack(1)
	(snapshot["populations"][0] as Dictionary)["band_id"] = SYMBOL_BAND_ID
	(snapshot["populations"] as Array).append(_symbol_own_scouts())
	snapshot["turn"] = SYMBOL_TURN
	snapshot["grid"] = {"width": dims.x, "height": dims.y, "wrap_horizontal": false}
	var terrain: Array = []
	terrain.resize(dims.x * dims.y)
	terrain.fill(TERRAIN_ID)
	snapshot["overlays"] = {"terrain": terrain}
	_display_snapshot(snapshot)
	_map.set_army_units(_symbol_army())
	_map.set_sighted_armies(_symbol_sighted())
	_map.selected_unit_id = -1
	_center_symbols_on(SYMBOL_HOME_TILE)

func _unit_symbol_states() -> void:
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	_map.set_connections([])
	_map.set_current_turn(SYMBOL_TURN)
	_map.set_battle_rows([{"id": 1, "camp": SYMBOL_BAND_ID, "groups": [{"kind": "army"}, {"kind": "militia"}]}])
	_map.selected_unit_id = -1
	_display_symbol_grid(SYMBOL_FAR_GRID)
	await _settle()
	var far_lod: int = UnitSymbolRenderer.lod_for_radius(_map.last_hex_radius)
	var far_radius: float = _map.last_hex_radius
	await _save("map_unit_symbols_far")
	_display_symbol_grid(SYMBOL_MID_GRID)
	await _settle()
	var mid_lod: int = UnitSymbolRenderer.lod_for_radius(_map.last_hex_radius)
	var mid_radius: float = _map.last_hex_radius
	await _save("map_unit_symbols_mid")
	_display_symbol_grid(Vector2i(GRID_W, GRID_H))
	await _settle()
	var near_lod: int = UnitSymbolRenderer.lod_for_radius(_map.last_hex_radius)
	var near_radius: float = _map.last_hex_radius
	await _save("map_unit_symbols_near")
	for crop in [["home", SYMBOL_HOME_TILE], ["stack", SYMBOL_STACK_TILE], ["raider", SYMBOL_RAIDER_TILE],
			["scouts", SYMBOL_OWN_SCOUT_TILE], ["seen_scouts", SYMBOL_SEEN_SCOUT_TILE],
			["assembling_own", SYMBOL_ASSEMBLING_OWN_TILE], ["assembling_sighted", SYMBOL_ASSEMBLING_SIGHTED_TILE]]:
		await _save_crop_px("map_unit_symbols_%s" % crop[0],
			_map._hex_center(crop[1].x, crop[1].y, _map.last_hex_radius, _map.last_origin), SYMBOL_CROP_HALF)
	_center_symbols_on(SYMBOL_FAN_TILE)
	await _settle()
	await _save("map_unit_symbols_fan")
	_assert_map("unit symbols - zoom ladder reads far < mid < near (radius %.1f / %.1f / %.1f)" % [far_radius, mid_radius, near_radius],
		far_lod < mid_lod and mid_lod < near_lod)
	var specs: Array = _map.unit_symbol_specs()
	var own := 0
	var other := 0
	for spec in specs:
		if String(spec[UnitSymbolRenderer.SPEC_SIDE]) == UnitSymbolRenderer.SIDE_OWN:
			own += 1
		else:
			other += 1
	# Every unit but the army root (no tile) and the garrisoned home guard, plus the own scouting party.
	_assert_map("unit symbols - every placed own unit and sighted army has a spec, the army root and the garrison none (%d own, %d other)" % [own, other],
		own == _symbol_army().size() - 2 + 1 and other == 4)
	var own_scouts := _symbol_spec(specs, -SYMBOL_OWN_SCOUT_BAND, UnitSymbolRenderer.SIDE_OWN)
	_assert_map("unit symbols - an own scouting party is a reconnaissance team (Ø) following the raider",
		String(own_scouts.get(UnitSymbolRenderer.SPEC_KIND, "")) == UnitSymbolRenderer.KIND_SCOUTS
		and String(own_scouts.get(UnitSymbolRenderer.SPEC_FUNCTION, "")) == UnitSymbolIcons.FUNCTION_RECONNAISSANCE
		and int(own_scouts.get(UnitSymbolRenderer.SPEC_LEVEL, 0)) == UnitSymbolRenderer.LEVEL_TEAM
		and String(own_scouts.get(UnitSymbolRenderer.SPEC_NAME, "")) == "Recon"
		and own_scouts.get(UnitSymbolRenderer.SPEC_TARGET_TILE, Vector2i(-1, -1)) == SYMBOL_RAIDER_TILE)
	var seen_scouts := _symbol_spec(specs, SYMBOL_SEEN_SCOUT_UNIT, UnitSymbolRenderer.SIDE_OTHER)
	_assert_map("unit symbols - another people's sighted scouts are a diamond reconnaissance team in their colour",
		String(seen_scouts.get(UnitSymbolRenderer.SPEC_KIND, "")) == UnitSymbolRenderer.KIND_SCOUTS
		and String(seen_scouts.get(UnitSymbolRenderer.SPEC_FUNCTION, "")) == UnitSymbolIcons.FUNCTION_RECONNAISSANCE
		and int(seen_scouts.get(UnitSymbolRenderer.SPEC_LEVEL, 0)) == UnitSymbolRenderer.LEVEL_TEAM
		and String(seen_scouts.get(UnitSymbolRenderer.SPEC_NAME, "")) == "their recon"
		and int(seen_scouts.get(UnitSymbolRenderer.SPEC_FACTION, -1)) == SYMBOL_SEEN_SCOUT_FACTION)
	var home := _symbol_spec(specs, 2, UnitSymbolRenderer.SIDE_OWN)
	_assert_map("unit symbols - a garrisoned home guard draws no symbol, even in a battle",
		home.is_empty())
	_assert_map("unit symbols - a unit with a subordinate carries the headquarters staff",
		bool(_symbol_spec(specs, 8, UnitSymbolRenderer.SIDE_OWN).get(UnitSymbolRenderer.SPEC_COMMAND, false))
		and not bool(_symbol_spec(specs, 4, UnitSymbolRenderer.SIDE_OWN).get(UnitSymbolRenderer.SPEC_COMMAND, true)))
	_assert_map("unit symbols - a marching unit out of supply wears the amber dot",
		bool(_symbol_spec(specs, 9, UnitSymbolRenderer.SIDE_OWN).get(UnitSymbolRenderer.SPEC_OUT_OF_SUPPLY, false)))
	_assert_map("unit symbols - a marching unit heads for its band's tile",
		_symbol_spec(specs, 3, UnitSymbolRenderer.SIDE_OWN).get(UnitSymbolRenderer.SPEC_TARGET_TILE, Vector2i(-1, -1))
			== SYMBOL_HOME_TILE)
	var raider := _symbol_spec(specs, 101, UnitSymbolRenderer.SIDE_OTHER)
	_assert_map("unit symbols - a sighted army in sight is solid and heads the way it was going",
		bool(raider.get(UnitSymbolRenderer.SPEC_IN_SIGHT, false)) and bool(raider.get(UnitSymbolRenderer.SPEC_HEADING, false)))
	var own_raising := _symbol_spec(specs, SYMBOL_ASSEMBLING_OWN_UNIT, UnitSymbolRenderer.SIDE_OWN)
	_assert_map("unit symbols - an own assembling unit is drawn as its symbol and heads nowhere (even with a target band)",
		not own_raising.is_empty()
		and not own_raising.has(UnitSymbolRenderer.SPEC_TARGET_TILE))
	var sighted_raising := _symbol_spec(specs, SYMBOL_ASSEMBLING_SIGHTED_UNIT, UnitSymbolRenderer.SIDE_OTHER)
	_assert_map("unit symbols - a sighted assembling army is drawn as its symbol with no heading arrow",
		not sighted_raising.is_empty() and not bool(sighted_raising.get(UnitSymbolRenderer.SPEC_HEADING, false))
		and not sighted_raising.has(UnitSymbolRenderer.SPEC_TARGET_TILE))
	var ghost := _symbol_spec(specs, 102, UnitSymbolRenderer.SIDE_OTHER)
	_assert_map("unit symbols - a last-seen army is out of sight and %d turns old" % SYMBOL_LAST_SEEN_AGO,
		not bool(ghost.get(UnitSymbolRenderer.SPEC_IN_SIGHT, true))
		and int(ghost.get(UnitSymbolRenderer.SPEC_TURNS_AGO, 0)) == SYMBOL_LAST_SEEN_AGO)
	_assert_map("unit symbols - an unknown function key draws as infantry, never blank",
		UnitSymbolIcons.resolve("no_such_function") == UnitSymbolIcons.DEFAULT_FUNCTION
		and UnitSymbolIcons.resolve("") == UnitSymbolIcons.DEFAULT_FUNCTION)
	_assert_map("unit symbols - the legend table registers a drawer for every key",
		UnitSymbolRenderer.style.function_keys().size() == 26 and UnitSymbolRenderer.style.modifier_keys().size() == 7)
	await _unit_symbol_camp_states()
	await _camp_story_marks_state()
	await _muster_marks_state()
	await _command_range_state()
	await _unit_symbol_shared_hex_state()
	await _unit_symbol_far_stack_state()
	await _unit_symbol_centre_states()
	await _unit_symbol_mixed_hex_states()
	await _city_guard_state()
	await _station_walk_state()
	await _home_guard_badge_states()
	await _unit_symbol_legend_state()
	await _places_view_states()

## **ONE HEX, EVERY OCCUPANT -- A CITY BAND, AN OWN UNIT, A HERD AND A WOOD WORKING.** The unit symbol's fan is an
## occupant of the hex's secondary slot system (it claims a slot ahead of herds, food and workings), so on a crowded
## hex it must sit in a slot of its own and the herd and the working in theirs. A marching party (an `attack`
## expedition) is the army's own march, drawn as the symbol and never as a band token or a recon symbol.
const SHARED_HEX := Vector2i(8, 6)
const SHARED_BAND_ENTITY := 31
const SHARED_UNIT_ID := 5
const SHARED_UNIT_WARRIORS := 6
const SHARED_HERD_ID := "game_deer_shared"
const SHARED_MARCH_TILE := Vector2i(12, 9)
const SHARED_MARCH_ENTITY := 32
const SHARED_MARCH_SIZE := 6

func _snapshot_shared_hex(w: int = GRID_W, h: int = GRID_H) -> Dictionary:
	var snap := _snapshot_workings(w, h, [WORKING_MATERIAL_WOOD])
	var band: Dictionary = snap["populations"][0]
	var worked: Vector2i = _work_grid_center(w, h) + WORKING_WORKED_OFFSET
	band["current_x"] = worked.x
	band["current_y"] = worked.y
	band["id"] = "Rushford"
	(band["labor_assignments"] as Array)[0]["target_x"] = worked.x
	(band["labor_assignments"] as Array)[0]["target_y"] = worked.y
	(band as Dictionary).merge(_with_stage(band, STAGE_VILLAGE), true)
	# The band's sacred site (the urn) is on its own hex too, so the busy hex holds an urn, a herd and a working.
	band["has_belief_anchor"] = true
	band["belief_anchor_x"] = worked.x
	band["belief_anchor_y"] = worked.y
	snap["herds"] = [RUNG_FX.stamp_herd({"id": SHARED_HERD_ID, "label": "Red Deer", "x": worked.x, "y": worked.y,
		"biomass": 800.0, "huntable": true})]
	var march := _expedition(SHARED_MARCH_ENTITY, SHARED_MARCH_TILE.x, SHARED_MARCH_TILE.y, "outbound")
	march["id"] = "2nd Ten"
	march["size"] = SHARED_MARCH_SIZE
	march["expedition_mission"] = HudExpeditionVocab.EXPEDITION_MISSION_ATTACK
	(snap["populations"] as Array).append(march)
	return snap

func _unit_symbol_shared_hex_state() -> void:
	await _set_canvas(DEFAULT_CANVAS_SIZE)
	await _settle()
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.set_faction_knowledge({})
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	var hex: Vector2i = _work_grid_center(GRID_W, GRID_H) + WORKING_WORKED_OFFSET
	_display_snapshot(_snapshot_shared_hex())
	var unit := _symbol_unit(SHARED_UNIT_ID, "2nd Ten", "unit", 0, hex, SHARED_UNIT_WARRIORS, 1, "marching")
	_map.set_army_units([_symbol_unit(1, "Fen Host", "root", 0, Vector2i.ZERO, 120, 4), unit])
	_map.set_sighted_armies([])
	_map.set_battle_rows([])
	_map.selected_unit_id = -1
	_map._fit_map_to_view()
	await _settle()
	await _save("map_unit_symbols_shared_hex")
	_deck_probe_line("shared_hex", hex)
	var urn_slot: int = _map.secondary_slot_of(_map.secondary_belief_key(hex.x, hex.y))
	var herd_slot: int = _map.secondary_slot_of(_map.secondary_herd_key(SHARED_HERD_ID))
	var wood_slot: int = _map.secondary_slot_of(_map.secondary_working_key(hex.x, hex.y, WORKING_MATERIAL_WOOD))
	_assert_map("shared hex - the urn (slot %d), the herd (slot %d) and the working (slot %d) each hold a slot of their own"
		% [urn_slot, herd_slot, wood_slot], urn_slot >= 0 and herd_slot >= 0 and wood_slot >= 0
		and urn_slot != herd_slot and herd_slot != wood_slot and urn_slot != wood_slot)
	_assert_map("shared hex - the urn takes slot 0, the herd slot 1 and the working slot 2: the unit claims none (%d, %d, %d)"
		% [urn_slot, herd_slot, wood_slot], urn_slot == 0 and herd_slot == 1 and wood_slot == 2)
	_assert_no_army_slot("shared hex")
	var shared_deck: Dictionary = _map.unit_deck_info(hex)
	_assert_map("shared hex - the city camp and the unit are ONE deck at the hex centre (%s)" % [shared_deck.get("order", [])],
		int(shared_deck.get("count", 0)) == 2 and _assert_deck_centred(hex)
		and _map.last_hex_radius >= MapView.ICON_MIN_DETAIL_RADIUS)
	var specs: Array = _map.unit_symbol_specs()
	var own := _symbol_spec(specs, SHARED_UNIT_ID, UnitSymbolRenderer.SIDE_OWN)
	_assert_map("shared hex - the unit draws as an army symbol at %d soldiers" % SHARED_UNIT_WARRIORS,
		not own.is_empty() and int(own.get(UnitSymbolRenderer.SPEC_WARRIORS, -1)) == SHARED_UNIT_WARRIORS)
	var recon_specs := 0
	for spec in specs:
		if int(spec.get(UnitSymbolRenderer.SPEC_LEVEL, 0)) == UnitSymbolRenderer.LEVEL_TEAM:
			recon_specs += 1
	_assert_map("shared hex - an attack march party draws no recon (team-mark) symbol (%d)" % recon_specs,
		recon_specs == 0)
	_assert_map("shared hex - an attack march party is not a unit on its hex and draws no band token",
		_map._units_on_tile(SHARED_MARCH_TILE.x, SHARED_MARCH_TILE.y).is_empty()
		and not _map.band_label_tiles().has(SHARED_MARCH_TILE))
	_assert_map("shared hex - the city band keeps its name pill on the same hex (its camp is a card of the deck)",
		_map.band_label_tiles().has(hex))
	_assert_deck_clear_of_secondaries("shared hex", hex, [urn_slot, herd_slot, wood_slot])
	var counted: int = _map.source_badge_rects().size()
	_map.set_overlay_channel("terrain_tags")
	await _settle()
	var under_overlay: int = _map.source_badge_rects().size()
	_map.set_overlay_channel("")
	await _settle()
	_assert_map("worker counts step aside while an overlay is on, and come back (%d, %d, %d)"
		% [counted, under_overlay, _map.source_badge_rects().size()],
		counted > 0 and under_overlay == 0 and _map.source_badge_rects().size() == counted)
	_assert_pip_on_deck("shared hex", hex)
	_assert_pill_inside_hex("shared hex", hex)

## **THE DECK, ITS BADGE AND ITS PLATE TOUCH NO SECONDARY ON THE HEX**: no slot icon and no crew plate (the work tag, `⚒N`). The
## camp's food dot is a pip ON the deck, so it is not in this set (`_assert_pip_on_deck`). Rects are the ones the renderers placed.
func _assert_deck_clear_of_secondaries(label: String, tile: Vector2i, slots: Array) -> void:
	var info: Dictionary = _map.unit_deck_info(tile)
	var radius: float = _map.last_hex_radius
	var centre: Vector2 = _map._hex_center_wrapped(tile.x, tile.y, radius, _map.last_origin)
	var deck_rects: Array = (info.get("card_rects", []) as Array).duplicate()
	deck_rects.append(info.get("badge", Rect2()))
	var plate: Rect2 = info.get("plate", Rect2())
	var icon := float(_map.secondary_icon_size(radius))
	var hits: Array = []
	var others: Array = []
	for slot in slots:
		var at: Vector2 = _map.secondary_slot_center(centre, int(slot), radius)
		others.append(["slot %d icon" % int(slot), Rect2(at - Vector2(icon, icon) * 0.5, Vector2(icon, icon))])
	var tags: Array = _map.source_badge_rects()
	for tag in tags:
		others.append(["work tag", tag])
	for other in others:
		for rect in deck_rects:
			if (rect as Rect2).intersects(other[1]):
				hits.append("deck vs %s" % other[0])
		if plate.size != Vector2.ZERO and plate.intersects(other[1]):
			hits.append("plate vs %s" % other[0])
	var pill: Rect2 = _map._band_markers.name_pill_offset(tile)
	if pill.size != Vector2.ZERO:
		for other in others:
			if Rect2(centre + pill.position, pill.size).intersects(other[1]):
				hits.append("name pill vs %s" % other[0])
	_assert_map("%s - the deck, its badge and its plate touch no slot icon or work tag (%d icons, %d work tags checked; hits %s)"
		% [label, slots.size(), tags.size(), hits], hits.is_empty() and not deck_rects.is_empty())

## The camp's food dot is a pip on the TOP card's top-right corner when its camp is in a deck.
func _assert_pip_on_deck(label: String, tile: Vector2i) -> void:
	var info: Dictionary = _map.unit_deck_info(tile)
	var dot: Dictionary = (_map.camp_food_dots() as Dictionary).get(tile, {})
	var top: Rect2 = (info.get("card_rects", [Rect2()]) as Array)[0]
	var corner := Vector2(top.end.x, top.position.y)
	_assert_map("%s - the camp's food dot is a pip on the top card's top-right corner (dot %s, corner %s)"
		% [label, dot.get("center", "none"), corner],
		not dot.is_empty() and (dot["center"] as Vector2).distance_to(corner) < 0.5)

## A camp with no deck keeps its food dot at the token's old spot: up-right of the hex centre by `BAND_FOOD_DOT_OFFSET_FACTOR` token radii.
func _assert_pip_at_token(label: String, tile: Vector2i) -> void:
	var radius: float = _map.last_hex_radius
	var centre: Vector2 = _map._hex_center_wrapped(tile.x, tile.y, radius, _map.last_origin)
	var token_radius := radius * MapView.BAND_TOKEN_RADIUS_FACTOR
	var want := centre + Vector2(token_radius, -token_radius) * MapView.BAND_FOOD_DOT_OFFSET_FACTOR
	var dot: Dictionary = (_map.camp_food_dots() as Dictionary).get(tile, {})
	_assert_map("%s - a lone camp keeps its food dot where it was (dot %s, want %s)" % [label, dot.get("center", "none"), want],
		not dot.is_empty() and (dot["center"] as Vector2).distance_to(want) < 0.5)

## The camp's name pill (hanging under the deck) stays in the hex: its top corners are inside the outline and its bottom edge is
## above the hex's bottom vertex. Its two LOWER end caps may reach past the slanted lower edges: the pill is a fixed screen size
## (about 1.2 radii wide here) and a hex is only 2*cos(30deg)*(1 - y/r) wide that low; `poke` reports how far they do.
func _assert_pill_inside_hex(label: String, tile: Vector2i) -> void:
	var radius: float = _map.last_hex_radius
	var centre: Vector2 = _map._hex_center_wrapped(tile.x, tile.y, radius, _map.last_origin)
	var pill: Rect2 = _map._band_markers.name_pill_offset(tile)
	var outline: PackedVector2Array = _map._hex_points(centre, radius)
	var top_outside := 0
	for corner in [pill.position, Vector2(pill.end.x, pill.position.y)]:
		if not Geometry2D.is_point_in_polygon(centre + corner, outline):
			top_outside += 1
	var allowed := maxf(radius - pill.end.y, 0.0) * sqrt(3.0)
	var poke := maxf(pill.size.x * 0.5 - allowed, 0.0)
	_assert_map("%s - the name pill stays in the hex: top corners inside, bottom edge above the bottom vertex (pill %s, bottom vertex +%.1f, lower end caps poke %.1f px past the slanted edges)"
		% [label, pill, radius, poke], pill.size != Vector2.ZERO and top_outside == 0 and pill.end.y < radius)

## A lone unit draws its plain symbol and no card: no deck info, a symbol at the deck anchor, its plate above and caption below.
## The most the size plate may float above its symbol's frame: it reads as part of the icon.
const PLATE_GAP_MAX := 2.0
## Where down the plate the dark-fill sample is taken: above the glyphs' tops, clear of the rounded edge.
const PLATE_SAMPLE_TOP_SHARE := 0.2

func _assert_lone_unit(label: String, tile: Vector2i) -> void:
	var radius: float = _map.last_hex_radius
	var centre: Vector2 = _map._hex_center_wrapped(tile.x, tile.y, radius, _map.last_origin)
	var lone: Dictionary = _map.lone_unit_info(tile)
	var anchor := UnitSymbolRenderer.anchor_of(centre, radius)
	_assert_map("%s - a lone unit is its plain symbol: no card rects, no badge, at the deck anchor, a plate above it and a caption (%s)"
		% [label, lone.get("caption", "none")],
		not _map.tile_has_deck(tile) and (_map.unit_deck_info(tile) as Dictionary).is_empty() and not lone.is_empty()
		and (lone["center"] as Vector2).distance_to(anchor) < 0.5 and (lone["plate"] as Rect2).size != Vector2.ZERO
		and String(lone["caption"]) != "")
	# The plate sits right on the symbol's frame (about 1px clear): part of the icon, not a label floating over it.
	var frame_top := (lone["center"] as Vector2).y - UnitSymbolRenderer.style.frame_half_height(float(lone["half"]),
		false)
	var other_top := (lone["center"] as Vector2).y - UnitSymbolRenderer.style.frame_half_height(float(lone["half"]),
		true)
	var plate_gap := minf(absf(frame_top - (lone["plate"] as Rect2).end.y), absf(other_top - (lone["plate"] as Rect2).end.y))
	_assert_map("%s - the size plate sits within %.0f px of the symbol's frame (%.1f px)" % [label, PLATE_GAP_MAX, plate_gap],
		plate_gap <= PLATE_GAP_MAX)


## No secondary slot belongs to an army: no slot key names one, whatever the zoom.
func _assert_no_army_slot(label: String) -> void:
	var keys: Array = (_map._secondary_markers._secondary_slot_lookup as Dictionary).keys()
	var army_keys := keys.filter(func(key): return String(key).begins_with("army"))
	_assert_map("%s - no secondary slot is claimed by an army (%d slot keys, %d army)" % [label, keys.size(), army_keys.size()],
		army_keys.is_empty())

## **EVERYTHING ON A HEX THAT HOLDS A UNIT IS ONE DECK OF CARDS, AT THE HEX CENTRE, AT EVERY ZOOM.** The camp is a card of
## its hex's deck, the selected item is on top, the cards behind show their edges (at most two), a badge counts them, one plate
## above the deck describes the top card, and the camp's name pill hangs under it.
const FAR_STACK_SIGHTED_UNIT := 104
const FAR_STACK_SIGHTED_FACTION := 1
const FAR_STACK_SIGHTED_SIZE := 14

func _far_stack_sighted(hex: Vector2i) -> Array:
	return [{"unit": FAR_STACK_SIGHTED_UNIT, "faction": FAR_STACK_SIGHTED_FACTION, "unit_name": "Raiders",
		"people_name": "Red Fen", "x": hex.x, "y": hex.y, "size_low": FAR_STACK_SIGHTED_SIZE, "size_high": FAR_STACK_SIGHTED_SIZE, "first_seen_turn": SYMBOL_TURN - 1,
		"level": 1, "level_word": "Company", "status": "marching", "prev_x": hex.x - 1, "prev_y": hex.y,
		"in_sight": true, "last_seen_turn": SYMBOL_TURN, "kind": UnitSymbolRenderer.SIGHTED_KIND_ARMY}]

## A deck's cards by short name ("camp", "own24", "other104"), in the order drawn (top first).
func _deck_names(tile: Vector2i) -> Array:
	var names: Array = []
	for key in (_map.unit_deck_info(tile).get("order", []) as Array):
		var parts := String(key).split(":")
		names.append("camp" if parts[0] == UnitSymbolRenderer.DECK_CAMP_KEY else "%s%s" % [parts[0], parts[parts.size() - 1]])
	return names

func _assert_deck_centred(tile: Vector2i) -> bool:
	var info: Dictionary = _map.unit_deck_info(tile)
	var centre: Vector2 = _map._hex_center_wrapped(tile.x, tile.y, _map.last_hex_radius, _map.last_origin)
	var cards: Array = info.get("card_rects", [])
	if cards.is_empty():
		return false
	# The whole deck is centred on the deck anchor (the hex centre dropped by `DECK_DROP_SHARE`): the middle of the top and the
	# farthest card's span is that anchor.
	var top_rect: Rect2 = cards[0]
	var far_rect: Rect2 = cards[cards.size() - 1]
	var mid := Vector2((top_rect.get_center().x + far_rect.get_center().x) * 0.5,
		(top_rect.get_center().y + far_rect.get_center().y) * 0.5)
	var anchor := UnitSymbolRenderer.anchor_of(centre, _map.last_hex_radius)
	return (info["center"] as Vector2).distance_to(anchor) < 0.5 and mid.distance_to(anchor) < 0.5

func _unit_symbol_far_stack_state() -> void:
	await _set_canvas(DEFAULT_CANVAS_SIZE)
	await _settle()
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.set_faction_knowledge({})
	_map.selected_herd_id = ""
	_map.selected_army_key = ""
	_map.selected_tile = Vector2i(-1, -1)
	var hex: Vector2i = _work_grid_center(WORKING_FAR_GRID_W, WORKING_FAR_GRID_H) + WORKING_WORKED_OFFSET
	_display_snapshot(_snapshot_shared_hex(WORKING_FAR_GRID_W, WORKING_FAR_GRID_H))
	var unit := _symbol_unit(SHARED_UNIT_ID, "2nd Ten", "unit", 0, hex, SHARED_UNIT_WARRIORS, 1, "marching")
	_map.set_army_units([_symbol_unit(1, "Fen Host", "root", 0, Vector2i.ZERO, 120, 4), unit])
	_map.set_sighted_armies(_far_stack_sighted(hex))
	_map.set_battle_rows([])
	_map.selected_unit_id = -1
	_map._fit_map_to_view()
	await _settle()
	var radius: float = _map.last_hex_radius
	_assert_map("far deck - premise: the grid fits at r %.1f, under the slot zoom (%.1f)"
		% [radius, MapView.ICON_MIN_DETAIL_RADIUS], radius < MapView.ICON_MIN_DETAIL_RADIUS)
	var info: Dictionary = _map.unit_deck_info(hex)
	_assert_map("far deck - camp, my unit and the sighted army are one deck of 3, centred on the hex (%s)" % [_deck_names(hex)],
		int(info.get("count", 0)) == 3 and _assert_deck_centred(hex))
	_assert_map("far deck - no plate at far zoom, and the badge still counts the cards",
		info.get("plate_kind") == UnitSymbolRenderer.DECK_PLATE_NONE and (info["badge"] as Rect2).size != Vector2.ZERO)
	_assert_map("far deck - the camp's name pill is not drawn at far zoom, as before", not _map.band_label_tiles().has(hex))
	print("deck_probe far %s scale %s" % [info.get("center"), float(DEFAULT_CANVAS_SIZE.x) / get_viewport().get_visible_rect().size.x])
	await _save("map_deck_far")
	_map.selected_army_key = HudArmyVocab.OTHER_ARMY_KEY_PREFIX + str(FAR_STACK_SIGHTED_FACTION)
	_map.selected_tile = hex
	_map.queue_redraw()
	await _settle()
	_assert_map("far deck - with the other people's row lit its card leads (%s)" % [_deck_names(hex)],
		_deck_names(hex)[0] == "other%d" % FAR_STACK_SIGHTED_UNIT)
	_map.selected_army_key = ""
	_map.selected_tile = Vector2i(-1, -1)

## The decks at near zoom. One camp (a city with a home guard) takes a marching Ten, then an enemy, then more own units on
## its hex; a lone enemy is a single card.
const CENTRE_ENEMY_UNIT := 106
const CENTRE_ENEMY_FACTION := 1
const CENTRE_ENEMY_OFFSET := Vector2i(3, 0)
const CENTRE_LONE_OFFSET := Vector2i(-3, 1)
const CENTRE_MARCH_UNIT_ID := 24
const CENTRE_EXTRA_OWN_IDS := [26, 27]
const CENTRE_MARCH_WARRIORS := 6
const CENTRE_GUARD_WARRIORS := 10
const CENTRE_BADGE_MIN := 16.0
const CENTRE_OWN_LONE_OFFSET := Vector2i(0, 3)
const CENTRE_OWN_LONE_ID := 28

func _centre_sighted(unit: int, tile: Vector2i) -> Dictionary:
	return {"unit": unit, "faction": CENTRE_ENEMY_FACTION, "unit_name": "Raiders", "people_name": "Rookhollow",
		"x": tile.x, "y": tile.y, "size_low": FAR_STACK_SIGHTED_SIZE, "size_high": FAR_STACK_SIGHTED_SIZE, "first_seen_turn": SYMBOL_TURN - 1, "level": 1,
		"level_word": "Company", "status": "marching", "prev_x": tile.x - 1, "prev_y": tile.y, "in_sight": true,
		"last_seen_turn": SYMBOL_TURN, "kind": UnitSymbolRenderer.SIGHTED_KIND_ARMY}

func _lone_probe_line(label: String, tile: Vector2i) -> void:
	print("deck_probe %s %s scale %s" % [label, _map.lone_unit_info(tile).get("center"), float(DEFAULT_CANVAS_SIZE.x) / get_viewport().get_visible_rect().size.x])

func _deck_probe_line(label: String, tile: Vector2i) -> void:
	var info: Dictionary = _map.unit_deck_info(tile)
	print("deck_probe %s %s scale %s" % [label, info.get("center"), float(DEFAULT_CANVAS_SIZE.x) / get_viewport().get_visible_rect().size.x])

func _unit_symbol_centre_states() -> void:
	await _set_canvas(DEFAULT_CANVAS_SIZE)
	await _settle()
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.set_faction_knowledge({})
	_map.selected_herd_id = ""
	_map.selected_army_key = ""
	_map.selected_tile = Vector2i(-1, -1)
	var hex: Vector2i = _work_grid_center(GRID_W, GRID_H) + WORKING_WORKED_OFFSET
	var lone: Vector2i = hex + CENTRE_LONE_OFFSET
	var enemy_tile: Vector2i = hex + CENTRE_ENEMY_OFFSET
	var snap := _snapshot_shared_hex()
	(snap["populations"][0] as Dictionary)["band_id"] = SYMBOL_BAND_ID
	_display_snapshot(snap)
	var home := _guard_unit(GUARD_HOME_SQUAD_ID, "squad", 1, hex, CENTRE_GUARD_WARRIORS, GUARD_WANT,
		GUARD_UNIT_LEVEL_TEN, "home", SYMBOL_BAND_ID)
	var march := _guard_unit(CENTRE_MARCH_UNIT_ID, "squad", 1, hex, CENTRE_MARCH_WARRIORS, GUARD_WANT,
		GUARD_UNIT_LEVEL_TEN, "marching", SYMBOL_BAND_ID)
	march["target_unit"] = CENTRE_ENEMY_UNIT
	var enemy_far := _centre_sighted(CENTRE_ENEMY_UNIT, enemy_tile)
	var lone_enemy := _centre_sighted(CENTRE_ENEMY_UNIT + 1, lone)
	_map.set_army_units([_guard_root(), home, march])
	_map.set_sighted_armies([enemy_far, lone_enemy])
	_map.set_battle_rows([])
	_map.selected_unit_id = -1
	_map._fit_map_to_view()
	await _settle()
	var radius: float = _map.last_hex_radius
	_assert_map("deck - premise: near zoom (r %.1f)" % radius, radius >= MapView.BAND_NAME_PILL_MIN_RADIUS)
	_assert_no_army_slot("deck")
	# ---- camp + my marching Ten ----
	var info: Dictionary = _map.unit_deck_info(hex)
	var own_name := "own%d" % CENTRE_MARCH_UNIT_ID
	_assert_map("deck camp+Ten - two cards, centred on the hex, the Ten on top by default (%s)" % [_deck_names(hex)],
		int(info.get("count", 0)) == 2 and _assert_deck_centred(hex) and _deck_names(hex) == [own_name, "camp"])
	_assert_map("deck camp+Ten - one card behind the top, and a badge of at least %.0f px" % CENTRE_BADGE_MIN,
		int(info.get("back_cards", -1)) == 1 and (info["badge"] as Rect2).size.x >= CENTRE_BADGE_MIN)
	_assert_map("deck camp+Ten - the plate describes the top card: the Ten's size mark, above the farthest card's top edge",
		info.get("plate_kind") == UnitSymbolRenderer.DECK_PLATE_MARK
		and (info["plate"] as Rect2).end.y <= (info["card_rects"][info["card_rects"].size() - 1] as Rect2).position.y)
	_assert_map("deck camp+Ten - the camp is in the deck, so it draws no separate home-guard row",
		not (_map.home_guard_badges() as Dictionary).has(hex))
	var march_spec := _symbol_spec(_map.unit_symbol_specs(), CENTRE_MARCH_UNIT_ID, UnitSymbolRenderer.SIDE_OWN)
	_assert_map("deck camp+Ten - the Ten's heading arrow targets the chased army's hex, drawn from the deck's centre",
		march_spec.get(UnitSymbolRenderer.SPEC_TARGET_TILE, Vector2i(-1, -1)) == enemy_tile)
	var pill: Rect2 = _map._band_markers.name_pill_offset(hex)
	var lowest_card: float = 0.0
	for card in info["card_rects"]:
		lowest_card = maxf(lowest_card, (card as Rect2).end.y)
	_assert_map("deck camp+Ten - the camp's name pill is granted and hangs under the deck (pill top %.1f, deck foot %.1f)"
		% [(info["center"] as Vector2).y + pill.position.y, lowest_card],
		pill.size != Vector2.ZERO and (info["center"] as Vector2).y + pill.position.y >= lowest_card - 0.5)
	_center_symbols_on(hex)
	await _settle()
	_deck_probe_line("camp_ten", hex)
	await _save("map_deck_camp_ten")
	# ---- the camp selected: it is on top, the plate is the guard's shield and mark ----
	_map.selected_unit_id = int((_map.units[0] as Dictionary).get("entity", -1))
	_map.queue_redraw()
	await _settle()
	info = _map.unit_deck_info(hex)
	_assert_map("deck camp on top - the selected band's camp leads (%s)" % [_deck_names(hex)], _deck_names(hex) == ["camp", own_name])
	_assert_map("deck camp on top - the plate is the home guard's shield and mark (%s)" % [info.get("plate_kind")],
		info.get("plate_kind") == UnitSymbolRenderer.DECK_PLATE_GUARD and (info["plate"] as Rect2).size != Vector2.ZERO)
	_deck_probe_line("camp_top", hex)
	await _save("map_deck_camp_on_top")
	_map.selected_unit_id = -1
	# ---- camp + Ten + enemy: the rotation ----
	_map.set_sighted_armies([enemy_far, lone_enemy, _centre_sighted(CENTRE_ENEMY_UNIT + 2, hex)])
	_map.queue_redraw()
	await _settle()
	var enemy_name := "other%d" % (CENTRE_ENEMY_UNIT + 2)
	info = _map.unit_deck_info(hex)
	_assert_map("deck camp+Ten+enemy - three cards, default top is the first unit, the rest follow in ring order wrapping (%s)" % [_deck_names(hex)],
		int(info.get("count", 0)) == 3 and _deck_names(hex) == [own_name, enemy_name, "camp"] and int(info.get("back_cards", -1)) == 2)
	_map.selected_tile = hex
	_map.selected_army_key = HudArmyVocab.OTHER_ARMY_KEY_PREFIX + str(CENTRE_ENEMY_FACTION)
	_map.queue_redraw()
	await _settle()
	_assert_map("deck camp+Ten+enemy - the lit people's unit leads, the deck rotates (%s)" % [_deck_names(hex)],
		_deck_names(hex) == [enemy_name, "camp", own_name])
	_map.selected_army_key = HudArmyVocab.OWN_ARMY_KEY
	_map.queue_redraw()
	await _settle()
	_assert_map("deck camp+Ten+enemy - my army row lit: my Ten leads (%s)" % [_deck_names(hex)], _deck_names(hex)[0] == own_name)
	_map.selected_army_key = ""
	_map.selected_tile = Vector2i(-1, -1)
	_map.selected_unit_id = int((_map.units[0] as Dictionary).get("entity", -1))
	_map.queue_redraw()
	await _settle()
	_assert_map("deck camp+Ten+enemy - the band selected: the camp leads (%s)" % [_deck_names(hex)],
		_deck_names(hex) == ["camp", own_name, enemy_name])
	_map.selected_unit_id = -1
	_map.queue_redraw()
	await _settle()
	_deck_probe_line("camp_ten_enemy", hex)
	_assert_deck_clear_of_secondaries("deck camp ten enemy", hex, [])
	_assert_pip_on_deck("deck camp ten enemy", hex)
	_assert_pill_inside_hex("deck camp ten enemy", hex)
	await _save("map_deck_camp_ten_enemy")
	# ---- camp + three own units: at most two back cards ----
	var extra: Array = []
	for id in CENTRE_EXTRA_OWN_IDS:
		extra.append(_guard_unit(id, "squad", 1, hex, CENTRE_MARCH_WARRIORS, GUARD_WANT, GUARD_UNIT_LEVEL_TEN, "marching", SYMBOL_BAND_ID))
	_map.set_army_units([_guard_root(), home, march] + extra)
	_map.set_sighted_armies([enemy_far, lone_enemy])
	_map.queue_redraw()
	await _settle()
	info = _map.unit_deck_info(hex)
	_assert_map("deck camp+3 own - four cards, a badge, and at most two drawn behind the top (%s)" % [_deck_names(hex)],
		int(info.get("count", 0)) == 4 and int(info.get("back_cards", -1)) == UnitSymbolRenderer.DECK_MAX_BACK
		and (info["card_rects"] as Array).size() == 1 + UnitSymbolRenderer.DECK_MAX_BACK and (info["badge"] as Rect2).size != Vector2.ZERO)
	_assert_map("deck camp+3 own - rotation order: my three Tens in id order, then the camp (%s)" % [_deck_names(hex)],
		_deck_names(hex) == [own_name, "own26", "own27", "camp"].slice(0, 4))
	_deck_probe_line("camp_three_own", hex)
	_assert_deck_clear_of_secondaries("deck camp three own", hex, [])
	_assert_pip_on_deck("deck camp three own", hex)
	_assert_pill_inside_hex("deck camp three own", hex)
	await _save("map_deck_camp_three_own")
	# ---- the lone enemy: one card, no badge, no camp ----
	info = _map.unit_deck_info(lone)
	_assert_lone_unit("deck lone enemy", lone)
	_assert_map("deck lone enemy - no camp, so no name pill", not (_map.band_label_tiles() as Array).has(lone))
	_lone_probe_line("lone_enemy", lone)
	await _save("map_deck_lone_enemy")
	# ---- a lone own unit: the plain symbol too ----
	var own_lone: Vector2i = hex + CENTRE_OWN_LONE_OFFSET
	var solo := _guard_unit(CENTRE_OWN_LONE_ID, "squad", 1, own_lone, CENTRE_MARCH_WARRIORS, GUARD_WANT, GUARD_UNIT_LEVEL_TEN,
		"marching", SYMBOL_BAND_ID)
	_map.set_army_units([_guard_root(), home, solo])
	_map.set_sighted_armies([])
	_map.queue_redraw()
	await _settle()
	_assert_lone_unit("deck lone own", own_lone)
	_lone_probe_line("lone_own", own_lone)
	await _save("map_deck_lone_own")
	# ---- two items on one hex (two units, no camp) ARE a deck ----
	var second := _guard_unit(CENTRE_OWN_LONE_ID + 1, "squad", 1, own_lone, CENTRE_MARCH_WARRIORS, GUARD_WANT, GUARD_UNIT_LEVEL_TEN,
		"marching", SYMBOL_BAND_ID)
	_map.set_army_units([_guard_root(), home, solo, second])
	_map.queue_redraw()
	await _settle()
	_assert_map("deck - two units on one hex with no camp are a deck of 2 and no lone symbol (%s)" % [_deck_names(own_lone)],
		_map.tile_has_deck(own_lone) and int((_map.unit_deck_info(own_lone) as Dictionary).get("count", 0)) == 2
		and (_map.lone_unit_info(own_lone) as Dictionary).is_empty())

## **NO HEX EVER SHOWS TWO FREE SYMBOLS** (Ray's report: an own scout party and a sighted enemy overlapping on one hex). Every
## symbol a hex draws for a unit -- own units, sighted armies, own scout parties -- is a card of that hex's deck; one alone is the
## plain symbol. Four hexes: (a) an own scout party + a sighted enemy, (b) sighted units of two factions, (c) two own non-scout
## units, (d) a scout party alone.
const MIXED_SCOUT_BAND := 61
const MIXED_OFFSET_A := Vector2i(-4, 2)
const MIXED_OFFSET_B := Vector2i(-2, 3)
const MIXED_OFFSET_C := Vector2i(0, 3)
const MIXED_OFFSET_D := Vector2i(2, 3)
const MIXED_UNIT_BASE := 70

func _mixed_scout(band: int, tile: Vector2i) -> Dictionary:
	var party := _expedition(band, tile.x, tile.y, "outbound")
	party["band_id"] = band
	return party

func _unit_symbol_mixed_hex_states() -> void:
	await _set_canvas(DEFAULT_CANVAS_SIZE)
	await _settle()
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.set_faction_knowledge({})
	_map.selected_herd_id = ""
	_map.selected_army_key = ""
	_map.selected_tile = Vector2i(-1, -1)
	var base: Vector2i = _work_grid_center(GRID_W, GRID_H) + WORKING_WORKED_OFFSET
	var tile_a: Vector2i = base + MIXED_OFFSET_A
	var tile_b: Vector2i = base + MIXED_OFFSET_B
	var tile_c: Vector2i = base + MIXED_OFFSET_C
	var tile_d: Vector2i = base + MIXED_OFFSET_D
	var snap := _snapshot_shared_hex()
	(snap["populations"][0] as Dictionary)["band_id"] = SYMBOL_BAND_ID
	(snap["populations"] as Array).append(_mixed_scout(MIXED_SCOUT_BAND, tile_a))
	(snap["populations"] as Array).append(_mixed_scout(MIXED_SCOUT_BAND + 1, tile_d))
	_display_snapshot(snap)
	var own: Array = [_guard_root()]
	for i in range(2):
		own.append(_guard_unit(MIXED_UNIT_BASE + i, "squad", 1, tile_c, CENTRE_MARCH_WARRIORS, GUARD_WANT, GUARD_UNIT_LEVEL_TEN,
			"marching", SYMBOL_BAND_ID))
	_map.set_army_units(own)
	var enemy_a := _centre_sighted(CENTRE_ENEMY_UNIT, tile_a)
	var enemy_b1 := _centre_sighted(CENTRE_ENEMY_UNIT + 1, tile_b)
	var enemy_b2 := _centre_sighted(CENTRE_ENEMY_UNIT + 2, tile_b)
	enemy_b2["faction"] = CENTRE_ENEMY_FACTION + 1
	_map.set_sighted_armies([enemy_a, enemy_b1, enemy_b2])
	_map.set_battle_rows([])
	_map.selected_unit_id = -1
	_map._fit_map_to_view()
	await _settle()
	var specs: Array = _map.unit_symbol_specs()
	for entry in [["a (scout + sighted enemy)", tile_a, 2], ["b (two peoples' sighted units)", tile_b, 2], ["c (two own units)", tile_c, 2]]:
		var tile: Vector2i = entry[1]
		var info: Dictionary = _map.unit_deck_info(tile)
		var here := specs.filter(func(spec): return spec[UnitSymbolRenderer.SPEC_TILE] == tile)
		_assert_map("mixed hex %s - %d symbols are ONE deck of %d cards, never free symbols (specs %d, deck %s, lone %s)"
			% [entry[0], here.size(), entry[2], here.size(), _deck_names(tile), not (_map.lone_unit_info(tile) as Dictionary).is_empty()],
			here.size() == entry[2] and _map.tile_has_deck(tile) and int(info.get("count", 0)) == entry[2]
			and (info["badge"] as Rect2).size != Vector2.ZERO and (_map.lone_unit_info(tile) as Dictionary).is_empty())
	_assert_lone_unit("mixed hex d (a scout party alone)", tile_d)
	var order_a: Array = _deck_names(tile_a)
	_assert_map("mixed hex a - the scout party (own) leads the ring ahead of the sighted enemy (%s)" % [order_a],
		order_a.size() == 2 and String(order_a[0]).begins_with("own") and String(order_a[1]).begins_with("other"))
	# The scout party is a stop in the re-click ring (a unit occupant), so selecting it puts its card on top of an own unit's.
	_map.set_army_units(own + [_guard_unit(MIXED_UNIT_BASE + 5, "squad", 1, tile_a, CENTRE_MARCH_WARRIORS, GUARD_WANT,
		GUARD_UNIT_LEVEL_TEN, "marching", SYMBOL_BAND_ID)])
	_map.queue_redraw()
	await _settle()
	var unselected: Array = _deck_names(tile_a)
	_map.selected_unit_id = MIXED_SCOUT_BAND
	_map.queue_redraw()
	await _settle()
	var selected: Array = _deck_names(tile_a)
	_assert_map("mixed hex a - an own unit leads by default (%s); selecting the scout party puts its card on top (%s)" % [unselected, selected],
		String(unselected[0]) == "own%d" % (MIXED_UNIT_BASE + 5) and String(selected[0]) == "own-%d" % MIXED_SCOUT_BAND)
	_map.selected_unit_id = -1
	_map.set_army_units(own)
	_map.queue_redraw()
	await _settle()
	_deck_probe_line("mixed_a", tile_a)
	_deck_probe_line("mixed_b", tile_b)
	_deck_probe_line("mixed_c", tile_c)
	_lone_probe_line("mixed_d", tile_d)
	await _save("map_deck_mixed")

## **A CITY'S GUARD, AS THE WIRE SHAPES IT: a Hundred (no home band) of two Tens, one homed at each ward.** Both camps wear a
## shield at near zoom, a battle at one camp changing neither (the Ten's status stays `home`). A camp with no unit on its hex is
## no deck: it keeps today's token and its home-guard row.
const CITY_GUARD_ID := 60
const CITY_RUSHFORD_BAND_ID := 7
const CITY_MILLSTONE_BAND_ID := 8
const CITY_RUSHFORD_SQUAD := 61
const CITY_MILLSTONE_SQUAD := 62
const CITY_RUSHFORD_SOLDIERS := 10
const CITY_MILLSTONE_SOLDIERS := 6
const CITY_MILLSTONE_OFFSET := Vector2i(3, 2)

func _city_guard_army() -> Array:
	var guard := _guard_unit(CITY_GUARD_ID, "guard", 1, Vector2i.ZERO, CITY_RUSHFORD_SOLDIERS + CITY_MILLSTONE_SOLDIERS,
		CITY_RUSHFORD_SOLDIERS + CITY_MILLSTONE_SOLDIERS, GUARD_UNIT_LEVEL_HUNDRED, "home", 0)
	guard["has_home_band"] = false
	var rushford := _guard_unit(CITY_RUSHFORD_SQUAD, "squad", CITY_GUARD_ID, Vector2i.ZERO, CITY_RUSHFORD_SOLDIERS,
		CITY_RUSHFORD_SOLDIERS, GUARD_UNIT_LEVEL_TEN, "home", CITY_RUSHFORD_BAND_ID)
	var millstone := _guard_unit(CITY_MILLSTONE_SQUAD, "squad", CITY_GUARD_ID, Vector2i.ZERO, CITY_MILLSTONE_SOLDIERS,
		CITY_MILLSTONE_SOLDIERS, GUARD_UNIT_LEVEL_TEN, "home", CITY_MILLSTONE_BAND_ID)
	return [_guard_root(), guard, rushford, millstone]

## **A UNIT WALKING TO A NEW STATION IS A UNIT IN THE FIELD, AND THE SHIELD FOLLOWS THE STATION** (#983). Rushford's Ten is
## sent to stand at Millstone: while it walks it draws as a symbol on the tile it has reached, heading for Millstone's camp,
## and it is on neither camp's shield; once it arrives it is Millstone's shield and Rushford's is gone.
func _station_walk_state() -> void:
	await _set_canvas(DEFAULT_CANVAS_SIZE)
	await _settle()
	_map.set_fow_enabled(false)
	_map.selected_unit_id = -1
	_map.selected_army_key = ""
	_map.selected_tile = Vector2i(-1, -1)
	var rushford_tile: Vector2i = _work_grid_center(GRID_W, GRID_H) + WORKING_WORKED_OFFSET
	var millstone_tile: Vector2i = rushford_tile + CITY_MILLSTONE_OFFSET
	var halfway: Vector2i = rushford_tile + Vector2i(1, 1)
	var snap := _snapshot_shared_hex()
	(snap["populations"][0] as Dictionary)["band_id"] = CITY_RUSHFORD_BAND_ID
	var millstone := _band_at(SHARED_BAND_ENTITY + 7, millstone_tile.x, millstone_tile.y, STAGE_VILLAGE)
	millstone["id"] = "Millstone"
	millstone["band_id"] = CITY_MILLSTONE_BAND_ID
	(snap["populations"] as Array).append(millstone)
	_display_snapshot(snap)
	_map.set_sighted_armies([])
	_map.set_battle_rows([])
	_map._fit_map_to_view()
	var walking := _city_guard_army()
	var walker: Dictionary = walking[2]
	walker["x"] = halfway.x
	walker["y"] = halfway.y
	walker["station_band"] = CITY_RUSHFORD_BAND_ID
	walker["walking_to"] = CITY_MILLSTONE_BAND_ID
	walker["walk_turns_left"] = 2
	(walking[3] as Dictionary)["x"] = millstone_tile.x
	(walking[3] as Dictionary)["y"] = millstone_tile.y
	_map.set_army_units(walking)
	_map.queue_redraw()
	await _settle()
	var spec := _symbol_spec(_map.unit_symbol_specs(), CITY_RUSHFORD_SQUAD, UnitSymbolRenderer.SIDE_OWN)
	_assert_map("station walk - a unit walking to a new station draws as a symbol on the tile it has reached (%s)" % [spec.get(UnitSymbolRenderer.SPEC_TILE, "none")],
		not spec.is_empty() and spec[UnitSymbolRenderer.SPEC_TILE] == halfway)
	_assert_map("station walk - its heading arrow points at the station band's tile",
		spec.get(UnitSymbolRenderer.SPEC_TARGET_TILE, Vector2i(-1, -1)) == millstone_tile)
	_assert_map("station walk - the Ten standing at Millstone is garrisoned: no symbol",
		_symbol_spec(_map.unit_symbol_specs(), CITY_MILLSTONE_SQUAD, UnitSymbolRenderer.SIDE_OWN).is_empty())
	var badges: Dictionary = _map.home_guard_badges()
	_assert_map("station walk - a walking unit is on no camp's shield: Rushford has none, Millstone keeps its own Ten's",
		not badges.has(rushford_tile) and badges.has(millstone_tile))
	await _save("map_station_walk")
	var arrived := _city_guard_army()
	(arrived[2] as Dictionary)["station_band"] = CITY_MILLSTONE_BAND_ID
	(arrived[2] as Dictionary)["x"] = millstone_tile.x
	(arrived[2] as Dictionary)["y"] = millstone_tile.y
	_map.set_army_units(arrived)
	_map.queue_redraw()
	await _settle()
	badges = _map.home_guard_badges()
	_assert_map("station walk - arrived: the shield sits on the station band (Millstone), not the home band (Rushford)",
		badges.has(millstone_tile) and not badges.has(rushford_tile)
		and _symbol_spec(_map.unit_symbol_specs(), CITY_RUSHFORD_SQUAD, UnitSymbolRenderer.SIDE_OWN).is_empty())

func _city_guard_state() -> void:
	await _set_canvas(DEFAULT_CANVAS_SIZE)
	await _settle()
	_map.set_fow_enabled(false)
	_map.selected_unit_id = -1
	_map.selected_army_key = ""
	_map.selected_tile = Vector2i(-1, -1)
	var rushford_tile: Vector2i = _work_grid_center(GRID_W, GRID_H) + WORKING_WORKED_OFFSET
	var millstone_tile: Vector2i = rushford_tile + CITY_MILLSTONE_OFFSET
	var snap := _snapshot_shared_hex()
	(snap["populations"][0] as Dictionary)["band_id"] = CITY_RUSHFORD_BAND_ID
	var millstone := _band_at(SHARED_BAND_ENTITY + 7, millstone_tile.x, millstone_tile.y, STAGE_VILLAGE)
	millstone["id"] = "Millstone"
	millstone["band_id"] = CITY_MILLSTONE_BAND_ID
	(snap["populations"] as Array).append(millstone)
	_display_snapshot(snap)
	_map.set_army_units(_city_guard_army())
	_map.set_sighted_armies([])
	_map.set_battle_rows([])
	_map._fit_map_to_view()
	await _settle()
	var badges: Dictionary = _map.home_guard_badges()
	_assert_map("city guard - Rushford's camp wears its home-guard row (the wire's Squad homed at band %d)" % CITY_RUSHFORD_BAND_ID,
		badges.has(rushford_tile))
	_assert_map("city guard - Millstone's camp wears its home-guard row (the wire's Squad homed at band %d)" % CITY_MILLSTONE_BAND_ID,
		badges.has(millstone_tile))
	_assert_map("deck - a camp with no unit on its hex is no deck: it keeps its token and its row",
		not _map.tile_has_deck(millstone_tile) and not _map.tile_has_deck(rushford_tile))
	_assert_pip_at_token("city guard Rushford", rushford_tile)
	var fight := _city_guard_army()
	(fight[3] as Dictionary)["battle"] = 1
	_map.set_army_units(fight)
	_map.queue_redraw()
	await _settle()
	_assert_map("city guard - a battle at Millstone, its Ten still at home, leaves its row up",
		(_map.home_guard_badges() as Dictionary).has(millstone_tile))
	var emptied := _city_guard_army()
	(emptied[3] as Dictionary)["warriors"] = 0
	(emptied[3] as Dictionary)["readiness"] = 0.0
	(emptied[3] as Dictionary)["strength"] = 0
	_map.set_army_units(emptied)
	_map.queue_redraw()
	await _settle()
	var empty_badge: Dictionary = (_map.home_guard_badges() as Dictionary).get(millstone_tile, {})
	_assert_map("city guard - an emptied Ten at home (0 standing, 6 wanted) still draws a row, Battered (%s)" % [empty_badge.get("readiness", "none")],
		not empty_badge.is_empty() and int(empty_badge["readiness"]) == HudArmyVocab.READINESS_BATTERED)
	var unasked := _city_guard_army()
	(unasked[3] as Dictionary)["warriors"] = 0
	(unasked[3] as Dictionary)["soldiers_want"] = 0
	_map.set_army_units(unasked)
	_map.queue_redraw()
	await _settle()
	_assert_map("city guard - a unit at home wanting 0 and standing 0 draws no row",
		not (_map.home_guard_badges() as Dictionary).has(millstone_tile))
	_map.set_army_units(emptied)
	_map.queue_redraw()
	await _settle()
	_center_symbols_on(millstone_tile)
	await _settle()
	await _save("map_city_guard_rows")

## **THE HOME GUARD IS A SHIELD ON ITS BAND'S TOKEN, AND EVERY SOLDIER MARK STATES SIZE AND READINESS.** A unit at home draws no
## symbol; the band token wears a shield whose mark is the size of the unit holding everything at home and whose fill is those
## units' readiness. A field symbol's bar is warriors over wanted, in the unit's readiness colour; no soldier count is drawn.
const GUARD_HOME_SQUAD_ID := 21
const GUARD_FIELD_SQUAD_ID := 22
const GUARD_WANT := 10
const GUARD_ITEM := "spear"
const GUARD_ITEM_REQUESTED := 5
const GUARD_HUNDRED_ID := 30
const GUARD_TEN_A_ID := 31
const GUARD_TEN_B_ID := 32
const GUARD_UNIT_LEVEL_TEN := 0
const GUARD_UNIT_LEVEL_HUNDRED := 1
const GUARD_UNIT_LEVEL_XX := 3
## The three camps of the readiness frames, their bands and the field units beside them.
const GUARD_BAND_IDS := [7, 8, 9]
const GUARD_CAMP_TILES := [Vector2i(4, 6), Vector2i(8, 6), Vector2i(12, 6)]
const GUARD_FIELD_TILES := [Vector2i(4, 3), Vector2i(8, 3), Vector2i(12, 3)]
const GUARD_ENEMY_TILE := Vector2i(8, 9)
const GUARD_ENEMY_UNIT := 150
const GUARD_STATION_ENTITY := 950
const GUARD_COUNT_PROBE_WARRIORS := [10, 55]

## A unit with a stated want, equipment and supply: the fields `ArmyTree.readiness` reads.
func _guard_unit(id: int, kind: String, parent: int, tile: Vector2i, warriors: int, want: int, level: int,
		status: String, home_band: int, in_supply: Variant = null, has: int = GUARD_ITEM_REQUESTED) -> Dictionary:
	var unit := _symbol_unit(id, "Unit %d" % id, kind, parent, tile, warriors, level, status)
	unit["home_band"] = home_band
	# A unit stands at its home band until stationed elsewhere (#983); one with no home band is a container, standing nowhere.
	unit["station_band"] = home_band
	unit["has_station"] = home_band != 0
	unit["soldiers_want"] = want
	# As the wire sends it: the sim states supply only for a unit on a march, so a unit at home is `in_supply` false.
	unit["in_supply"] = in_supply if in_supply != null else HudArmyVocab.is_away(unit)
	unit["requested"] = [{"item": GUARD_ITEM, "requested": GUARD_ITEM_REQUESTED, "is_default": true, "has": has}]
	# What the sim states (#1003): Strength is the soldiers on the roll here, and Readiness the share of them standing.
	var standing := clampf(float(warriors) / float(want), 0.0, 1.0) if want > 0 else 1.0
	unit["strength"] = warriors
	unit["readiness"] = standing
	unit["readiness_word"] = _readiness_word(standing)
	return unit

func _readiness_word(share: float) -> String:
	return String(HudArmyVocab.READINESS_WORDS[HudArmyVocab.readiness_tier(share)]).to_lower()

func _guard_root() -> Dictionary:
	return _symbol_unit(1, "Fen Host", "root", 0, Vector2i.ZERO, 120, 4)

func _readiness_unit(readiness: float, strength: int) -> Dictionary:
	var unit := _guard_unit(50, "squad", 1, Vector2i.ZERO, strength, strength, 0, "home", 7)
	unit["readiness"] = readiness
	unit["readiness_word"] = _readiness_word(readiness)
	return unit

func _assert_readiness_rule() -> void:
	var fresh := HudArmyVocab.READINESS_FRESH
	var worn := HudArmyVocab.READINESS_WORN
	var battered := HudArmyVocab.READINESS_BATTERED
	_assert_map("readiness - a unit at or above the fresh cut is Fresh", ArmyTree.readiness_tier([_readiness_unit(1.0, 10)]) == fresh
		and ArmyTree.readiness_tier([_readiness_unit(HudArmyVocab.readiness_fresh_at, 10)]) == fresh)
	_assert_map("readiness - between the cuts is Worn", ArmyTree.readiness_tier([_readiness_unit(0.6, 10)]) == worn
		and ArmyTree.readiness_tier([_readiness_unit(HudArmyVocab.readiness_worn_at, 10)]) == worn)
	_assert_map("readiness - under the worn cut is Battered", ArmyTree.readiness_tier([_readiness_unit(0.3, 10)]) == battered)
	_assert_map("readiness - a set weighs by Strength: a big fresh unit outweighs a small battered one",
		ArmyTree.readiness_tier([_readiness_unit(1.0, 90), _readiness_unit(0.0, 10)]) == fresh)
	_assert_map("readiness - and the other way round the battered one carries it",
		ArmyTree.readiness_tier([_readiness_unit(1.0, 10), _readiness_unit(0.0, 90)]) == battered)
	var warned := _readiness_unit(0.6, 10)
	warned["near_breaking"] = true
	warned["in_supply"] = false
	_assert_map("readiness - the warning flags (Near breaking, out of supply) do not move the tier",
		ArmyTree.readiness_tier([warned]) == worn)

## The three camps (ready, short, critical) with a field unit of each beside them and one enemy: the frames the colours are
## judged on. Camp 0 holds one Ten at home, camp 1 a Hundred whose two Tens are home at half and six tenths fit (Worn), camp 2 one Ten far under strength.
func _readiness_army(warriors: int = GUARD_WANT) -> Array:
	var army: Array = [_guard_root()]
	army.append(_guard_unit(GUARD_HOME_SQUAD_ID, "squad", 1, GUARD_CAMP_TILES[0], warriors, GUARD_WANT,
		GUARD_UNIT_LEVEL_TEN, "home", GUARD_BAND_IDS[0]))
	army.append(_guard_unit(GUARD_HUNDRED_ID, "unit", 1, GUARD_CAMP_TILES[1], GUARD_WANT + 6, GUARD_WANT * 2,
		GUARD_UNIT_LEVEL_HUNDRED, "home", GUARD_BAND_IDS[1]))
	army.append(_guard_unit(GUARD_TEN_A_ID, "squad", GUARD_HUNDRED_ID, GUARD_CAMP_TILES[1], GUARD_WANT / 2, GUARD_WANT,
		GUARD_UNIT_LEVEL_TEN, "home", GUARD_BAND_IDS[1]))
	army.append(_guard_unit(GUARD_TEN_B_ID, "squad", GUARD_HUNDRED_ID, GUARD_CAMP_TILES[1], 6, GUARD_WANT,
		GUARD_UNIT_LEVEL_TEN, "home", GUARD_BAND_IDS[1]))
	army.append(_guard_unit(33, "unit", 1, GUARD_CAMP_TILES[2], 3, GUARD_WANT, GUARD_UNIT_LEVEL_XX, "home", GUARD_BAND_IDS[2]))
	for i in range(3):
		var field_warriors: int = [warriors, 7, 3][i]
		army.append(_guard_unit(40 + i, "squad", 1, GUARD_FIELD_TILES[i], field_warriors, GUARD_WANT,
			GUARD_UNIT_LEVEL_TEN, "marching", GUARD_BAND_IDS[i]))
	return army

func _display_readiness_scenario(dims: Vector2i, warriors: int = GUARD_WANT) -> void:
	var snapshot := _snapshot_stack(1)
	var populations: Array = snapshot["populations"]
	populations.clear()
	for i in range(3):
		var band := _band_at(900 + i, GUARD_CAMP_TILES[i].x, GUARD_CAMP_TILES[i].y, STAGE_VILLAGE)
		band["band_id"] = GUARD_BAND_IDS[i]
		populations.append(band)
	populations.append(_remembered_station_party(GUARD_STATION_ENTITY, GUARD_CAMP_TILES[0], GUARD_BAND_IDS[0], "stationed"))
	snapshot["turn"] = SYMBOL_TURN
	snapshot["grid"] = {"width": dims.x, "height": dims.y, "wrap_horizontal": false}
	var terrain: Array = []
	terrain.resize(dims.x * dims.y)
	terrain.fill(TERRAIN_ID)
	snapshot["overlays"] = {"terrain": terrain}
	_display_snapshot(snapshot)
	_map.set_army_units(_readiness_army(warriors))
	_map.set_sighted_armies([{"unit": GUARD_ENEMY_UNIT, "faction": 1, "unit_name": "Raiders", "people_name": "Red Fen",
		"x": GUARD_ENEMY_TILE.x, "y": GUARD_ENEMY_TILE.y, "size_low": 18, "size_high": 18, "first_seen_turn": SYMBOL_TURN - 1, "level": 1,
		"level_word": "Company", "status": "marching", "prev_x": GUARD_ENEMY_TILE.x - 1, "prev_y": GUARD_ENEMY_TILE.y,
		"in_sight": true, "last_seen_turn": SYMBOL_TURN, "kind": UnitSymbolRenderer.SIGHTED_KIND_ARMY}])
	_map.set_battle_rows([])
	_map.selected_unit_id = -1
	_center_symbols_on(GUARD_CAMP_TILES[1])

func _guard_badge(army: Array, dims: Vector2i) -> Dictionary:
	_display_camp_scenario(dims, army, [], false)
	await _settle()
	return (_map.home_guard_badges() as Dictionary).get(SYMBOL_HOME_TILE, {})

func _home_guard_badge_states() -> void:
	await _set_canvas(DEFAULT_CANVAS_SIZE)
	await _settle()
	_map.set_fow_enabled(false)
	_map.selected_unit_id = -1
	_map.selected_army_key = ""
	_map.selected_tile = Vector2i(-1, -1)
	_assert_readiness_rule()
	var near := Vector2i(GRID_W, GRID_H)
	# One squad home / one marching: the shield and the symbol follow status alone.
	var home_army: Array = [_guard_root(), _guard_unit(GUARD_HOME_SQUAD_ID, "squad", 1, SYMBOL_HOME_TILE, 12, GUARD_WANT,
		GUARD_UNIT_LEVEL_TEN, "home", SYMBOL_BAND_ID)]
	var home_badge: Dictionary = await _guard_badge(home_army, near)
	_assert_map("home guard - a band with a home unit wears a shield (got %s)" % [home_badge.get("mark", "none")],
		not home_badge.is_empty() and bool(home_badge.get("has_plate", false)))
	_assert_map("home guard - and the home unit draws no unit symbol", _map.unit_symbol_specs().is_empty())
	var sent: Array = [_guard_root(), _guard_unit(GUARD_FIELD_SQUAD_ID, "squad", 1, SYMBOL_SALLY_TILE, 7, GUARD_WANT,
		GUARD_UNIT_LEVEL_TEN, "marching", SYMBOL_BAND_ID)]
	_assert_map("home guard - a band whose only unit is marching wears no shield", (await _guard_badge(sent, near)).is_empty())
	_assert_map("home guard - the marching unit draws a field symbol",
		not _symbol_spec(_map.unit_symbol_specs(), GUARD_FIELD_SQUAD_ID, UnitSymbolRenderer.SIDE_OWN).is_empty())
	var both: Array = home_army + [sent[1]]
	var split: Dictionary = await _guard_badge(both, near)
	_assert_map("home guard - one squad home, one marching: the shield stays and only the marching squad is a symbol",
		not split.is_empty()
		and not _symbol_spec(_map.unit_symbol_specs(), GUARD_FIELD_SQUAD_ID, UnitSymbolRenderer.SIDE_OWN).is_empty()
		and _symbol_spec(_map.unit_symbol_specs(), GUARD_HOME_SQUAD_ID, UnitSymbolRenderer.SIDE_OWN).is_empty())
	var elsewhere_army: Array = home_army.duplicate(true)
	# THE SHIELD FOLLOWS THE STATION, NOT THE HOME BAND (#983): homed here but stationed at another band, the unit is that
	# band's guard; homed at another band but stationed here, it is this band's.
	(elsewhere_army[1] as Dictionary)["station_band"] = SYMBOL_BAND_ID + 1
	_assert_map("home guard - a unit stationed at another band is not this band's guard, whatever its home",
		(await _guard_badge(elsewhere_army, near)).is_empty())
	var stationed_here: Array = home_army.duplicate(true)
	(stationed_here[1] as Dictionary)["home_band"] = SYMBOL_BAND_ID + 1
	_assert_map("home guard - a unit homed at another band but stationed here is this band's guard",
		not (await _guard_badge(stationed_here, near)).is_empty())
	# The three-colour frames.
	_display_readiness_scenario(near)
	await _settle()
	await _save("map_readiness_near")
	await _assert_unit_mark_plate_and_bar_outline(GUARD_FIELD_TILES[0])
	var badges: Dictionary = _map.home_guard_badges()
	var marks: Array = []
	var readiness: Array = []
	var widths: Array = []
	for i in range(3):
		var badge: Dictionary = badges.get(GUARD_CAMP_TILES[i], {})
		marks.append(badge.get("mark", ""))
		readiness.append(badge.get("readiness", -2))
		widths.append((badge.get("rect", Rect2()) as Rect2).size.x)
	_assert_map("home guard - one Ten home states %s; a Hundred whose two Tens are home %s; one XX unit home %s (got %s)"
		% [ArmyTree.level_mark(GUARD_UNIT_LEVEL_TEN), ArmyTree.level_mark(GUARD_UNIT_LEVEL_HUNDRED),
			ArmyTree.level_mark(GUARD_UNIT_LEVEL_XX), marks],
		marks[0] == ArmyTree.level_mark(GUARD_UNIT_LEVEL_TEN) and marks[1] == ArmyTree.level_mark(GUARD_UNIT_LEVEL_HUNDRED)
		and marks[2] == ArmyTree.level_mark(GUARD_UNIT_LEVEL_XX))
	_assert_map("home guard - the shields fill green, yellow, red by readiness (got %s)" % [readiness],
		readiness == [HudArmyVocab.READINESS_FRESH, HudArmyVocab.READINESS_WORN, HudArmyVocab.READINESS_BATTERED])
	_assert_map("home guard - the fills are the HudStyle colours",
		(badges[GUARD_CAMP_TILES[0]]["fill"] as Color) == HudStyle.HEALTHY
		and (badges[GUARD_CAMP_TILES[1]]["fill"] as Color) == HudStyle.WARN
		and (badges[GUARD_CAMP_TILES[2]]["fill"] as Color) == HudStyle.DANGER)
	_assert_map("home guard - the plate hugs its mark: I < XX < XXXX < XXXXX, and ••• shorter than XXXXX",
		_plate_width("I") < _plate_width("XX") and _plate_width("XX") < _plate_width("XXXX")
		and _plate_width("XXXX") < _plate_width("XXXXX") and _plate_width("•••") < _plate_width("XXXXX"))
	_assert_map("home guard - the three frame plates are not one width (got %s)" % [widths],
		widths[0] != widths[2] and widths[0] > 0.0 and widths[2] > 0.0)
	_assert_home_row_geometry(badges)
	var specs: Array = _map.unit_symbol_specs()
	var field: Array = []
	for i in range(3):
		field.append(_symbol_spec(specs, 40 + i, UnitSymbolRenderer.SIDE_OWN))
	_assert_map("field symbols - readiness is green, yellow, red",
		[int(field[0].get(UnitSymbolRenderer.SPEC_READINESS, -2)), int(field[1].get(UnitSymbolRenderer.SPEC_READINESS, -2)),
			int(field[2].get(UnitSymbolRenderer.SPEC_READINESS, -2))]
		== [HudArmyVocab.READINESS_FRESH, HudArmyVocab.READINESS_WORN, HudArmyVocab.READINESS_BATTERED])
	_assert_map("field symbols - the bar is warriors over wanted (1.0, 0.7, 0.3)",
		is_equal_approx(float(field[0].get(UnitSymbolRenderer.SPEC_STRENGTH, -1.0)), 1.0)
		and is_equal_approx(float(field[1].get(UnitSymbolRenderer.SPEC_STRENGTH, -1.0)), 0.7)
		and is_equal_approx(float(field[2].get(UnitSymbolRenderer.SPEC_STRENGTH, -1.0)), 0.3))
	_assert_map("sighted symbol - a range narrowing %d-%d to %d-%d is no loss: the bar stays full" % [
			NARROWING_LOW, NARROWING_HIGH_FIRST, NARROWING_LOW, NARROWING_LOW],
		_narrowing_bar_stays_full())
	var enemy := _symbol_spec(specs, GUARD_ENEMY_UNIT, UnitSymbolRenderer.SIDE_OTHER)
	var neutral: Color = ArmyTree.readiness_color(int(enemy.get(UnitSymbolRenderer.SPEC_READINESS, UnitSymbolRenderer.NO_READINESS)))
	_assert_map("enemy symbol - the bar states no readiness and is the neutral ink, none of the readiness colours",
		not enemy.is_empty() and int(enemy.get(UnitSymbolRenderer.SPEC_READINESS, UnitSymbolRenderer.NO_READINESS)) == UnitSymbolRenderer.NO_READINESS
		and neutral == HudStyle.INK_DIM
		and not [HudStyle.HEALTHY, HudStyle.WARN, HudStyle.DANGER].has(neutral))
	# No soldier count anywhere: the staffed units at 10 and at 55 soldiers (a want of 10) render the SAME pixels, the bars and
	# marks being clamped by want and not by headcount.
	var counts: Array = []
	for warriors in GUARD_COUNT_PROBE_WARRIORS:
		_display_readiness_scenario(near, int(warriors))
		_map.set_sighted_armies([])
		await _settle()
		var image: Image = await _capture()
		counts.append(image.get_data() if image != null else PackedByteArray())
	_assert_map("no soldier count - symbols and shields render the same at %s soldiers each" % [GUARD_COUNT_PROBE_WARRIORS],
		counts.size() == 2 and counts[0].size() > 0 and counts[0] == counts[1])
	# Far zoom: colour only.
	_display_readiness_scenario(SYMBOL_FAR_GRID)
	await _settle()
	var far_badges: Dictionary = _map.home_guard_badges()
	var far_ok := far_badges.size() == 3
	for tile in far_badges.keys():
		far_ok = far_ok and not bool(far_badges[tile].get("has_plate", true))
	_assert_map("home guard - at far zoom there is no plate and no mark, only the rimless shield", far_ok)
	await _save("map_readiness_far")
	_display_readiness_scenario(SYMBOL_MID_GRID)
	await _settle()
	await _save("map_readiness_mid")


func _plate_width(mark: String) -> float:
	return PlatedMark.plate_rect(Vector2.ZERO, mark, true).size.x

## The row sits ABOVE its token and clears the food dot, the anchor (station) badge and the name pill, asked as rect geometry.
func _assert_home_row_geometry(badges: Dictionary) -> void:
	var station: Dictionary = _map._band_markers.station_badge_geometry()
	for i in range(3):
		var tile: Vector2i = GUARD_CAMP_TILES[i]
		var badge: Dictionary = badges.get(tile, {})
		var rect: Rect2 = badge.get("rect", Rect2())
		var center: Vector2 = badge.get("token_center", Vector2.ZERO)
		var token_r: float = badge.get("token_radius", 0.0)
		var token_top: float = center.y - token_r
		_assert_map("home guard %d - the row sits above its token (bottom %.1f, token top %.1f)" % [i, rect.end.y, token_top],
			rect.size != Vector2.ZERO and rect.end.y <= token_top)
		_assert_map("home guard %d - the row is centred on the token" % i, absf(rect.get_center().x - center.x) < 0.5)
		var dot_center: Vector2 = center + Vector2(token_r, -token_r) * MAP_VIEW.BAND_FOOD_DOT_OFFSET_FACTOR
		var dot_r: float = token_r * MAP_VIEW.BAND_FOOD_DOT_RADIUS_FACTOR
		var dot_box := Rect2(dot_center - Vector2(dot_r, dot_r), Vector2(dot_r, dot_r) * 2.0)
		_assert_map("home guard %d - the row clears the food dot" % i, not rect.intersects(dot_box))
		var pill: Rect2 = _map._band_markers.name_pill_offset(tile)
		if pill.size != Vector2.ZERO:
			_assert_map("home guard %d - the row clears the name pill" % i, not rect.intersects(Rect2(center + pill.position, pill.size)))
		if station.has(tile):
			var entry: Dictionary = station[tile]
			var badge_r: float = entry["radius"]
			var badge_box := Rect2((entry["center"] as Vector2) - Vector2(badge_r, badge_r), Vector2(badge_r, badge_r) * 2.0)
			_assert_map("home guard %d - the row clears the station badge" % i, not rect.intersects(badge_box))
	_assert_map("home guard - a stationed party's badge is on camp 0, so that clearance is asserted",
		station.has(GUARD_CAMP_TILES[0]))

## A unit card's size mark sits on a dark plate above the deck and its strength bar has a thin dark outline, read off the pixels.
func _assert_unit_mark_plate_and_bar_outline(tile: Vector2i) -> void:
	var image: Image = await _capture()
	if image == null:
		return
	var info: Dictionary = _map.lone_unit_info(tile)
	if info.is_empty():
		_fail("unit mark - no lone unit symbol on %s" % tile)
		return
	var px := float(image.get_width()) / maxf(get_viewport().get_visible_rect().size.x, 1.0)
	var plate: Rect2 = info["plate"]
	# The plate hugs its glyphs, so sample its PADDING strip above the text (centre column), not the text itself.
	var sample := Vector2(plate.get_center().x, plate.position.y + plate.size.y * PLATE_SAMPLE_TOP_SHARE)
	var plate_luma := image.get_pixelv(Vector2i(int(sample.x * px), int(sample.y * px))).get_luminance()
	var ground_luma := image.get_pixelv(Vector2i(int((plate.position.x - 6.0) * px), int(sample.y * px))).get_luminance()
	_assert_map("unit mark - the size mark above a unit's symbol sits on a dark plate (%.2f against ground %.2f)" % [plate_luma, ground_luma],
		plate_luma < ground_luma - 0.1 and plate_luma < 0.25)
	var bar: Rect2 = info["bar"]
	var bar_top: float = bar.position.y
	var bar_mid_y: float = bar_top + bar.size.y * 0.5
	var bar_x: float = bar.position.x + 3.0
	var interior := image.get_pixelv(Vector2i(int(bar_x * px), int(bar_mid_y * px))).get_luminance()
	var edge := 1.0
	for dy in range(-1, 2):
		edge = minf(edge, image.get_pixelv(Vector2i(int(bar_x * px), int(bar_top * px) + dy)).get_luminance())
	_assert_map("strength bar - a thin dark outline rings the bar under the symbol (edge %.2f against fill %.2f)" % [edge, interior],
		edge < interior - 0.08)

## **THE GUARD AT HOME, THE SALLY, THE ENEMY AT THE GATES -- ONE SYMBOL EACH, THE CAMP'S TENT UNTOUCHED.** The home guard
## standing in camp draws nothing (the tent says so); out on the next hex it is a symbol; an enemy army standing at the
## gates is its own people's symbol and never also the tent of the band it came from.
const SYMBOL_SALLY_TILE := Vector2i(7, 6)
const SYMBOL_GATES_TILE := Vector2i(9, 6)
const SYMBOL_GATES_UNIT := 103
const SYMBOL_CAMP_BAND_UNIT := 3
const SYMBOL_GATES_FACTION := 1
const SYMBOL_GATES_BAND_ENTITY := 90
const SYMBOL_GATES_SIZE := 14

func _symbol_gates_sighted() -> Array:
	return [{"unit": SYMBOL_GATES_UNIT, "faction": SYMBOL_GATES_FACTION, "unit_name": "1st Ten", "people_name": "Rookhollow",
		"x": SYMBOL_GATES_TILE.x, "y": SYMBOL_GATES_TILE.y, "size_low": SYMBOL_GATES_SIZE, "size_high": SYMBOL_GATES_SIZE, "first_seen_turn": SYMBOL_TURN - 1,
		"level": 1, "level_word": "Company", "status": HudArmyVocab.STATUS_AT_GATES, "prev_x": SYMBOL_GATES_TILE.x + 1,
		"prev_y": SYMBOL_GATES_TILE.y, "in_sight": true, "last_seen_turn": SYMBOL_TURN,
		"kind": UnitSymbolRenderer.SIGHTED_KIND_ARMY}]

## Show one camp-hex scenario on a grid of `dims`. `foreign` puts a real foreign camp on the gates hex (the sim sends no
## band row for an army, so a band row there is always a camp).
func _display_camp_scenario(dims: Vector2i, army: Array, sighted: Array, foreign: bool, terrain_id: int = TERRAIN_ID) -> void:
	var snapshot := _snapshot_stack(1)
	(snapshot["populations"][0] as Dictionary)["band_id"] = SYMBOL_BAND_ID
	if foreign:
		var other := _band_at(SYMBOL_GATES_BAND_ENTITY, SYMBOL_GATES_TILE.x, SYMBOL_GATES_TILE.y, STAGE_NOMADIC, SYMBOL_GATES_FACTION)
		other["id"] = "Rookhollow"
		(snapshot["populations"] as Array).append(other)
	snapshot["turn"] = SYMBOL_TURN
	snapshot["grid"] = {"width": dims.x, "height": dims.y, "wrap_horizontal": false}
	var terrain: Array = []
	terrain.resize(dims.x * dims.y)
	terrain.fill(terrain_id)
	snapshot["overlays"] = {"terrain": terrain}
	_display_snapshot(snapshot)
	_map.set_army_units(army)
	_map.set_sighted_armies(sighted)
	_map.set_battle_rows([])
	_map.selected_unit_id = -1
	_center_symbols_on(SYMBOL_HOME_TILE)

func _symbol_home_army(guard_status: String, guard_tile: Vector2i) -> Array:
	var guard := _symbol_unit(2, "Home squad", "squad", 1, guard_tile, 12, 0, guard_status)
	# The band's own unit stands in camp too (the shape a fresh game opens on); it must draw nothing there.
	var band_unit := _symbol_unit(SYMBOL_CAMP_BAND_UNIT, "Rushford", "guard", 1, SYMBOL_HOME_TILE, 4, 0, "home")
	return [_symbol_unit(1, "Fen Host", "root", 0, Vector2i.ZERO, 120, 4), band_unit, guard]

func _unit_symbol_camp_states() -> void:
	for scenario in [["near", Vector2i(GRID_W, GRID_H)], ["mid", SYMBOL_MID_GRID], ["far", SYMBOL_FAR_GRID]]:
		var dims: Vector2i = scenario[1]
		var tag: String = scenario[0]
		_display_camp_scenario(dims, _symbol_home_army("home", SYMBOL_HOME_TILE), [], false)
		await _settle()
		await _save("map_unit_symbols_camp_%s" % tag)
		if tag == "near":
			_assert_map("unit symbols - the band's unit and the home guard standing in camp draw no symbol, only the tent",
				_map.unit_symbol_specs().is_empty())
		_display_camp_scenario(dims, _symbol_home_army("marching", SYMBOL_SALLY_TILE), [], false)
		await _settle()
		await _save("map_unit_symbols_sally_%s" % tag)
		if tag == "near":
			var sally := _symbol_spec(_map.unit_symbol_specs(), 2, UnitSymbolRenderer.SIDE_OWN)
			_assert_map("unit symbols - a home guard sallied out is a symbol on its own hex",
				not sally.is_empty() and sally.get(UnitSymbolRenderer.SPEC_TILE, Vector2i(-1, -1)) == SYMBOL_SALLY_TILE)
		_display_camp_scenario(dims, _symbol_home_army("home", SYMBOL_HOME_TILE), _symbol_gates_sighted(), false)
		await _settle()
		await _save("map_unit_symbols_gates_%s" % tag)
		if tag == "near":
			var specs: Array = _map.unit_symbol_specs()
			var gates := _symbol_spec(specs, SYMBOL_GATES_UNIT, UnitSymbolRenderer.SIDE_OTHER)
			_assert_map("unit symbols - an enemy army at the gates is one symbol in its people's colour",
				not gates.is_empty() and int(gates.get(UnitSymbolRenderer.SPEC_FACTION, -1)) == SYMBOL_GATES_FACTION
				and specs.size() == 1)
			_assert_map("unit symbols - the sim sends no band row for the army, so no band token is drawn on that hex",
				not (_map.band_label_tiles() as Array).has(SYMBOL_GATES_TILE))
			# A real foreign camp on the same hex keeps its token: the client hides no band by the hex it shares.
			_display_camp_scenario(dims, _symbol_home_army("home", SYMBOL_HOME_TILE), _symbol_gates_sighted(), true)
			await _settle()
			_assert_map("unit symbols - a real foreign camp on a sighted army's hex keeps its band token",
				(_map.band_label_tiles() as Array).has(SYMBOL_GATES_TILE)
				and _symbol_spec(_map.unit_symbol_specs(), SYMBOL_GATES_UNIT, UnitSymbolRenderer.SIDE_OTHER).size() > 0)
	_display_camp_scenario(Vector2i(GRID_W, GRID_H), _symbol_home_army("home", SYMBOL_HOME_TILE), [], false)

## **THE MUSTER POINTS** (`MusterRenderer`): a hex outline just inside the edge in the player's colour, a second inner line on
## the default, the name on the hover card, and nothing at all while hidden (order of battle shut, no unit gathering).
const MUSTER_POINTS := [
	{"id": 1, "name": "Ridge", "x": 8, "y": 6, "is_default": true},
	{"id": 2, "name": "Ford", "x": 10, "y": 6, "is_default": false}]
func _muster_marks_state() -> void:
	_display_camp_scenario(Vector2i(GRID_W, GRID_H), [], [], false)
	_map.set_camp_story({})
	_map.set_muster_marks({"points": MUSTER_POINTS, "visible": false})
	_center_symbols_on(Vector2i(9, 6))
	await _settle()
	_assert_map("muster - hidden while the order of battle is shut and no unit gathers",
		_map.muster_marks().shown_points().is_empty() and _map.muster_marks().names_at(8, 6).is_empty())
	await _save("map_muster_hidden")
	_map.set_muster_marks({"points": MUSTER_POINTS, "visible": true})
	await _settle()
	await _save("map_muster_outline")
	_assert_map("muster - both points are drawn and each names itself on its hex only",
		_map.muster_marks().shown_points().size() == 2 and _map.muster_marks().names_at(8, 6) == ["Ridge"]
		and _map.muster_marks().names_at(10, 6) == ["Ford"] and _map.muster_marks().names_at(9, 6).is_empty())
	_assert_map("muster - the hover payload carries the name",
		(_map._tile_info_at(8, 6) as Dictionary).get("muster_names", []) == ["Ridge"])
	_map.set_muster_marks({})

## **A HEADQUARTERS AND ITS COMMAND RANGE** (#956): the headquarters standing out is a symbol with the command
## modifier, and its range is hex outlines only (solid, dashed, amber on a unit of its own outside full help).
const COMMAND_HQ_TILE := Vector2i(7, 6)
const COMMAND_OUT_TILE := Vector2i(11, 6)
const COMMAND_HQ_UNIT := 2
func _command_range_state() -> void:
	var hq := _symbol_unit(COMMAND_HQ_UNIT, "Fen Company", "company", 1, COMMAND_HQ_TILE, 0, 2, "home")
	hq.merge({"has_headquarters": true, "hq_people": 4, "hq_want": 4, "hq_x": COMMAND_HQ_TILE.x,
		"hq_y": COMMAND_HQ_TILE.y, "hq_goal_kind": "hex", "hq_turns_left": 0}, true)
	_display_camp_scenario(Vector2i(GRID_W, GRID_H), [_symbol_unit(1, "Fen Host", "root", 0, Vector2i.ZERO, 12, 4), hq,
		_symbol_unit(3, "1st Squad", "squad", COMMAND_HQ_UNIT, COMMAND_OUT_TILE, 12, 0, "marching")], [], false)
	_center_symbols_on(Vector2i(8, 6))
	var full: Array = []
	var fading: Array = []
	for y in range(COMMAND_HQ_TILE.y - 3, COMMAND_HQ_TILE.y + 4):
		for x in range(COMMAND_HQ_TILE.x - 3, COMMAND_HQ_TILE.x + 4):
			var from: Vector2i = _map._offset_to_axial(COMMAND_HQ_TILE.x, COMMAND_HQ_TILE.y)
			var to: Vector2i = _map._offset_to_axial(x, y)
			var d := to - from
			var away: int = (absi(d.x) + absi(d.y) + absi(d.x + d.y)) / 2
			if away <= 2:
				full.append(Vector2i(x, y))
			elif away == 3:
				fading.append(Vector2i(x, y))
	_map.set_command_range({"unit": COMMAND_HQ_UNIT, "hex": COMMAND_HQ_TILE, "full": full, "fading": fading,
		"amber": [COMMAND_OUT_TILE], "target": false})
	await _settle()
	await _save("map_command_range")
	_assert_map("command range - the headquarters is a symbol on its own hex",
		not _symbol_spec(_map.unit_symbol_specs(), COMMAND_HQ_UNIT, UnitSymbolRenderer.SIDE_OWN).is_empty())
	_assert_map("command range - the map holds the range it was given",
		(_map.command_range_marks().model().get("full", []) as Array).size() == full.size())
	_map.set_command_range({})

## **THE CAMP-UNDER-ATTACK MARKS** (`CampStoryRenderer`): an amber outline in the hex of the camp an army closes on and an
## arrow from the army, the occupier's flag over an occupied camp, and a battle drawn INTO its hex (swords, a double outline
## and a wash) in the state's ink, at the three zoom levels the map's own radius thresholds give.
const STORY_FIELD_BATTLE_ID := 2
const STORY_PRAIRIE_ID := 11  # prairie_steppe, a real base texture
const STORY_WOODLAND_ID := 12  # mixed_woodland, a real base texture
const STORY_REGION_GRID := Vector2i(420, 280)
const STORY_STATE_TILES := {
	HudCampStoryVocab.BATTLE_STATE_FIGHTING: Vector2i(7, 6), HudCampStoryVocab.BATTLE_STATE_HELD: Vector2i(8, 6),
	HudCampStoryVocab.BATTLE_STATE_FALLEN: Vector2i(9, 6), HudCampStoryVocab.BATTLE_STATE_WATCHING: Vector2i(10, 6)}
func _camp_story_marks_state() -> void:
	var battlefields := [{"id": STORY_FIELD_BATTLE_ID, "tile": SYMBOL_ENGAGED_TILE,
		HudCampStoryVocab.BATTLE_STATE_KEY: HudCampStoryVocab.BATTLE_STATE_FIGHTING}]
	_map.set_camp_story({
		"closing": [{"from": SYMBOL_RAIDER_TILE, "to": SYMBOL_HOME_TILE}],
		"occupied": [SYMBOL_STAFF_TILE],
		"battlefields": battlefields,
	})
	_center_symbols_on(SYMBOL_HOME_TILE)
	await _settle()
	await _save("map_camp_story")
	var story: Dictionary = _map.camp_story_marks().story()
	_assert_map("camp story - the map holds a threatened camp and arrow, a flag and a battlefield mark",
		story["closing"].size() == 1 and story["occupied"].size() == 1 and story["battlefields"].size() == 1)
	_assert_map("camp story - the camp an army closes on is outlined once, though two come",
		_threatened_by([STORY_THREAT_CAMP, STORY_THREAT_CAMP], []) == [STORY_THREAT_CAMP])
	_assert_map("camp story - a hex that holds a battle keeps the battle's mark alone",
		_threatened_by([STORY_THREAT_CAMP], [STORY_THREAT_CAMP]).is_empty())
	_assert_map("camp story - a fighting battle keeps the map redrawing for its pulse",
		_map.camp_story_marks().has_fighting())
	# One battle in each state, side by side, at the three zoom levels.
	var fields: Array = []
	var id := STORY_FIELD_BATTLE_ID
	for state in STORY_STATE_TILES:
		fields.append({"id": id, "tile": STORY_STATE_TILES[state], HudCampStoryVocab.BATTLE_STATE_KEY: state})
		id += 1
	var levels := {}
	for scenario in [["near", Vector2i(GRID_W, GRID_H), CampStoryRenderer.Detail.NEAR],
			["far", SYMBOL_FAR_GRID, CampStoryRenderer.Detail.FAR],
			["region", STORY_REGION_GRID, CampStoryRenderer.Detail.REGION]]:
		var tag: String = scenario[0]
		_display_camp_scenario(scenario[1], [], [], false)
		_map.set_camp_story({"battlefields": fields})
		_center_symbols_on(STORY_STATE_TILES[HudCampStoryVocab.BATTLE_STATE_HELD])
		await _settle()
		var detail := CampStoryRenderer.detail_for(_map.last_hex_radius)
		_assert_map("camp story - the %s zoom (radius %.1f) draws the %s detail level" % [tag, _map.last_hex_radius, tag],
			detail == scenario[2])
		levels[tag] = detail
		await _save("map_camp_story_states_%s" % tag)
	# The same four states on the textured ground real play has (prairie, then woodland), one of them SELECTED: the swords read
	# through their dark edge and the double line sits inside the white selection ring.
	for ground in [["prairie", STORY_PRAIRIE_ID], ["woodland", STORY_WOODLAND_ID]]:
		_display_camp_scenario(Vector2i(GRID_W, GRID_H), [], [], false, int(ground[1]))
		_map.set_camp_story({"battlefields": fields})
		_center_symbols_on(STORY_STATE_TILES[HudCampStoryVocab.BATTLE_STATE_HELD])
		_map.selected_tile = STORY_STATE_TILES[HudCampStoryVocab.BATTLE_STATE_FALLEN]
		await _settle()
		await _save("map_camp_story_%s_selected" % ground[0])
		_map.selected_tile = Vector2i(-1, -1)
	_assert_map("camp story - the three zooms reach three different detail levels", levels.values().size() == 3
		and levels["near"] != levels["far"] and levels["far"] != levels["region"])
	_map.set_camp_story({})
	await _settle()
	_assert_map("camp story - an empty story draws nothing", _map.camp_story_marks().story().is_empty())

const STORY_THREAT_CAMP := Vector2i(4, 4)

## The camps a story outlines, given where its armies are heading and which hexes hold a battle.
func _threatened_by(camps: Array, battles: Array) -> Array:
	var marks := CampStoryRenderer.new(_map)
	marks.set_story({"closing": camps.map(func(tile: Vector2i) -> Dictionary: return {"from": Vector2i.ZERO, "to": tile}),
		"battlefields": battles.map(func(tile: Vector2i) -> Dictionary: return {"tile": tile})})
	return marks.threatened_camps()

func _unit_symbol_legend_state() -> void:
	var legend := UnitSymbolLegend.new()
	legend.set_anchors_preset(Control.PRESET_FULL_RECT)
	var layer := CanvasLayer.new()
	layer.layer = SYMBOL_LEGEND_LAYER
	add_child(layer)
	layer.add_child(legend)
	await _settle()
	await _save(SYMBOL_LEGEND_FRAME)
	layer.queue_free()
	await _settle()
const SYMBOL_LEGEND_LAYER := 100

## An army first sighted as LOW..HIGH and later known to be LOW..LOW lost no one: through `build_specs`' persistent peak the
## bar reads full both frames, and drops only when the low bound does.
const NARROWING_LOW := 20
const NARROWING_HIGH_FIRST := 36
const NARROWING_LOST_LOW := 10
const NARROWING_UNIT := 7001

func _narrowing_bar_stays_full() -> bool:
	var peak: Dictionary = {}
	var strengths: Array = []
	for range_pair in [[NARROWING_LOW, NARROWING_HIGH_FIRST], [NARROWING_LOW, NARROWING_LOW],
			[NARROWING_LOST_LOW, NARROWING_LOST_LOW]]:
		var sight := {"unit": NARROWING_UNIT, "x": 1, "y": 1, "faction": 1, "size_low": range_pair[0],
			"size_high": range_pair[1], "level": 1}
		var specs := UnitSymbolRenderer.build_specs([], [sight], [], {}, peak, SYMBOL_TURN)
		strengths.append(float(specs[0].get(UnitSymbolRenderer.SPEC_STRENGTH, -1.0)))
	return is_equal_approx(strengths[0], 1.0) and is_equal_approx(strengths[1], 1.0) \
		and is_equal_approx(strengths[2], float(NARROWING_LOST_LOW) / float(NARROWING_LOW))


# ---- the Production channel's marks on a real map (#993) ------------------------------------------------

## A bench order in the decoder's shape; `severity` is the sim's own (`""`, `"neutral"`, `"danger"`).
func _production_order(severity: String) -> Dictionary:
	return {"recipe_id": "baskets_reed", "count": 2, "made": 0, "progress": 0.0, "blocked_severity": severity,
		"blocked_reason": "" if severity == "" else "x", "kit_order": 0, "crew_at_tool": 1 if severity == "" else 0,
		"crew_by_hand": 0, "work": 12.0, "rate_per_turn": 4.0 if severity == "" else 0.0}

## One own band with a bench whose orders are `states` (an array of severities); `[]` is an idle bench.
func _production_band(entity: int, x: int, y: int, states: Array) -> Dictionary:
	var band := _band_at(entity, x, y)
	var orders: Array = []
	for severity in states:
		orders.append(_production_order(String(severity)))
	band["bench"] = {"workers": 1, "orders": orders, "kit_orders": []}
	return band

const PRODUCTION_FIRST_ENTITY := 7000
## The state mixes the map walk lays across 28 own bands: working, short of material or tool, short of
## hands, a mix of all three, and idle.
const PRODUCTION_MIXES := [[""], ["danger"], ["neutral"], ["", "danger", "neutral"], [], ["", ""], ["", "danger"]]

func _snapshot_production() -> Dictionary:
	var bands: Array = []
	var index := 0
	for row in range(1, GRID_H - 1, 2):
		for col in range(1, GRID_W - 1, 2):
			if bands.size() >= 28:
				break
			bands.append(_production_band(PRODUCTION_FIRST_ENTITY + index, col, row,
				PRODUCTION_MIXES[index % PRODUCTION_MIXES.size()]))
			index += 1
	# Two more bands on the first band's hex: one hex, one merged outline.
	bands.append(_production_band(PRODUCTION_FIRST_ENTITY + 100, 1, 1, ["danger"]))
	return {
		"grid": {"width": GRID_W, "height": GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": _terrain_array()},
		"populations": bands,
		"herds": [],
	}

func _snapshot_production_far() -> Dictionary:
	var terrain: Array = []
	terrain.resize(FAR_GRID_W * FAR_GRID_H)
	terrain.fill(TERRAIN_ID)
	var bands: Array = []
	for i in range(28):
		var col := 2 + (i % 7) * (FAR_GRID_W - 4) / 7
		var row := 2 + (i / 7) * (FAR_GRID_H - 4) / 4
		bands.append(_production_band(PRODUCTION_FIRST_ENTITY + i, col, row, PRODUCTION_MIXES[i % PRODUCTION_MIXES.size()]))
	return {
		"grid": {"width": FAR_GRID_W, "height": FAR_GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": terrain},
		"populations": bands,
		"herds": [],
	}

func _production_marks_states() -> void:
	await _set_canvas(DEFAULT_CANVAS_SIZE)
	_map.set_fow_enabled(false)
	_map.set_labor_pending({})
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	_display_snapshot(_snapshot_production())
	_map._fit_map_to_view()
	await _settle()
	var choice: OverlayChoice = _map.overlay_choice()
	_assert_map("production channel — the roster offers it once the player has a bench",
		Array(_roster_keys(choice)).has(OverlayChannels.PRODUCTION_KEY))
	choice.pick(OverlayChannels.PRODUCTION_KEY)
	await _settle()
	var legend: Dictionary = _map.current_overlay_legend()
	_assert_map("production channel — active with no raster behind it, the terrain art still showing",
		_map.active_overlay_key == OverlayChannels.PRODUCTION_KEY and _map.terrain_art_showing())
	_assert_map("production channel — its legend states the four order states (%d rows)"
		% (legend.get("rows", []) as Array).size(), (legend.get("rows", []) as Array).size() == 4)
	var camps: Array = _map.production_camps()
	_assert_map("production channel — one outline per own camp hex (%d camps for 29 bands on 28 hexes)" % camps.size(),
		camps.size() == 28)
	await _save("map_production_far")
	# A real far zoom: the same 28 benches on a map the size of the far-zoom state's, so each hex is small.
	_display_snapshot(_snapshot_production_far())
	_map._fit_map_to_view()
	await _settle()
	await _save("map_production_farthest")
	_display_snapshot(_snapshot_production())
	_map._fit_map_to_view()
	await _settle()
	await _save("map_production_small_map")
	# The picked-good pale ring on the working benches and the open bench's gold ring.
	var making: Array = []
	for i in range(0, 28, PRODUCTION_MIXES.size()):
		making.append(PRODUCTION_FIRST_ENTITY + i)
	_map.set_production_focus(making, PRODUCTION_FIRST_ENTITY + 3)
	_map.set_zoom_factor(_map.zoom_factor * 1.8)
	await _settle()
	await _save("map_production_mid")
	_map.set_zoom_factor(MAP_VIEW.MAX_ZOOM_FACTOR)
	_map.focus_on_tile(1, 1)
	await _settle()
	await _save("map_production_close")
	_map.focus_on_tile(7, 1)
	await _settle()
	await _save("map_production_close_open")
	_map.set_production_focus([], -1)
	choice.pick(OverlayChannels.NO_OVERLAY_KEY)
	await _settle()
	_assert_map("production channel — choosing another overlay leaves the terrain art and no marks",
		_map.active_overlay_key == "")

# ---- THE SMALL MAP AND THE MAP VIEW (issue #1239) ------------------------------------------------------
const VIEW_GRID_W := 40
const VIEW_GRID_H := 20
## The known columns run over the seam: these first, then these.
const VIEW_KNOWN_WEST := 36
const VIEW_KNOWN_EAST := 5
const VIEW_KNOWN_ROWS := Vector2i(4, 15)
const VIEW_SPAN := 10
const VIEW_BAND_TILE := Vector2i(38, 8)
const VIEW_OTHER_TILE := Vector2i(2, 9)
const VIEW_HIDDEN_TILE := Vector2i(20, 8)
const VIEW_OTHER_ENTITY := 9100
const VIEW_HIDDEN_ENTITY := 9101
const VIEW_JUMP_TILE := Vector2i(1, 10)
## The west and north ends of the land found while the view is up.
const VIEW_FOUND := Vector2i(30, 2)
const VIEW_WIDE_CANVAS := Vector2i(3840, 1050)
const VIEW_NARROW_CANVAS := Vector2i(1500, 900)
## Canvas px past the land's right edge that a press misses it by.
const VIEW_BESIDE := 250.0
const VIEW_OUTLIER := 333
const VIEW_KEY_ROWS := 12
const VIEW_CROWD := 12
## Builds an empty channel may take: once for the pick and once after its one snapshot.
const VIEW_EMPTY_BUILDS := 2
const VIEW_STEPPED: Array[String] = ["pasture", "forage", "moisture", "elevation"]
## The temperatures of the view's fixture, west to east of the known span: deadly at both ends.
const VIEW_TEMPERATURE := Vector2(-40.0, 40.0)
## The column of the known land that is sea.
const VIEW_SEA_COLUMN := 3
## The Huge world the opening is timed on, and how often.
const VIEW_HUGE := Vector2i(128, 80)
const VIEW_TIMING_REPEATS := 5
const VIEW_FRAME_SAMPLES := 20
const VIEW_OPEN_LIMIT_MSEC := 300.0

func _view_known(col: int, row: int) -> bool:
	return (col >= VIEW_KNOWN_WEST or col <= VIEW_KNOWN_EAST) \
		and row >= VIEW_KNOWN_ROWS.x and row <= VIEW_KNOWN_ROWS.y

## `known` answers which hexes are explored; every channel rises west to east across the known span.
func _snapshot_map_view(width: int, height: int, known: Callable) -> Dictionary:
	var total := width * height
	var vis := PackedFloat32Array()
	vis.resize(total)
	var values := PackedFloat32Array()
	values.resize(total)
	var terrain: Array = []
	terrain.resize(total)
	for i in total:
		var col := i % width
		var row := i / width
		vis[i] = 1.0 if known.call(col, row) else 0.0
		values[i] = float((col + width - VIEW_KNOWN_WEST) % width + 1) / float(width)
		terrain[i] = PICKER_BIOME_IDS[(col / 3 + row / 3) % PICKER_BIOME_IDS.size()]
	var channels := {"visibility": {"label": "Fog of War", "description": "", "normalized": vis, "raw": vis}}
	for key in VIEW_STEPPED:
		channels[key] = {"label": key.capitalize(), "description": "", "normalized": values, "raw": values}
	var band := _band([], 2, 3)
	band["current_x"] = VIEW_BAND_TILE.x
	band["current_y"] = VIEW_BAND_TILE.y
	var others: Array = [band]
	for other: Array in [[VIEW_OTHER_ENTITY, VIEW_OTHER_TILE], [VIEW_HIDDEN_ENTITY, VIEW_HIDDEN_TILE]]:
		var foreign := _band([], 2, 0)
		foreign["entity"] = other[0]
		foreign["faction"] = 1
		foreign["current_x"] = (other[1] as Vector2i).x
		foreign["current_y"] = (other[1] as Vector2i).y
		others.append(foreign)
	var tags := PackedInt32Array()
	tags.resize(total)
	var tiles: Array = []
	for i in total:
		var col := i % width
		tags[i] = MAP_VIEW.PASTURE_WATER_TAG if col == VIEW_SEA_COLUMN else 0
		tiles.append({"entity": i, "x": col, "y": i / width, "terrain": terrain[i],
			"temperature": lerpf(VIEW_TEMPERATURE.x, VIEW_TEMPERATURE.y, values[i] * float(width) / VIEW_SPAN)})
	return {
		"grid": {"width": width, "height": height, "wrap_horizontal": true},
		"overlays": {"terrain": terrain, "channels": channels, "channel_order": PackedStringArray(channels.keys()),
			"terrain_tags": tags,
			"survivability_cold_onset_temp": TEMPERATURE_COLD_ONSET_C,
			"survivability_cold_mortality_scale": TEMPERATURE_COLD_MORTALITY_SCALE,
			"survivability_cold_max_mortality": TEMPERATURE_COLD_MAX_MORTALITY,
			"survivability_heat_onset_temp": TEMPERATURE_HEAT_ONSET_C,
			"survivability_heat_mortality_scale": TEMPERATURE_HEAT_MORTALITY_SCALE,
			"survivability_heat_max_mortality": TEMPERATURE_HEAT_MAX_MORTALITY},
		"tiles": tiles,
		"populations": others,
		"herds": [],
	}

func _view_press(keycode: Key) -> void:
	var press := InputEventKey.new()
	press.keycode = keycode
	press.physical_keycode = keycode
	press.pressed = true
	# Straight to the map: this harness's viewport is not where the game reads the key.
	_map._unhandled_input(press)
	await _settle()

func _view_mark_kinds() -> Dictionary:
	var out := {}
	for mark: Dictionary in _map._minimap.model().marks:
		out[mark["hex"]] = int(mark["kind"])
	return out

## Which column and row stands in the middle of the clear area.
func _view_centre_hex() -> Vector2i:
	var hex: Vector2i = _map._point_to_offset(_map._view_clear().get_center())
	return Vector2i(posmod(hex.x, _map.grid_width), hex.y)

func _map_view_states() -> void:
	await _set_canvas(DEFAULT_CANVAS_SIZE)
	ClientSettings.config_path_override = EXCHANGE_PREFS_PATH
	_map.enable_terrain_textures(true)
	_map.set_overlay_channel("")
	_map.set_fow_enabled(true)
	_display_snapshot(_snapshot_map_view(VIEW_GRID_W, VIEW_GRID_H, _view_known))
	_map.selected_unit_id = -1
	_map.selected_herd_id = ""
	_map.selected_tile = Vector2i(-1, -1)
	_map.set_zoom_factor(3.0)
	_map.focus_on_tile(VIEW_BAND_TILE.x, VIEW_BAND_TILE.y)
	await _settle()
	var model: MapModel = _map._minimap.model()
	var small: SmallMapView = _map._minimap.small
	var known := model.known
	_assert_map("known land over the seam is cut at the widest empty run (cut %d, span %d, rows %d..%d)"
			% [known.cut, known.span, known.row_min, known.row_max],
		known.cut == VIEW_KNOWN_WEST and known.span == VIEW_SPAN and known.row_min == VIEW_KNOWN_ROWS.x
			and known.row_max == VIEW_KNOWN_ROWS.y)
	_assert_map("the small map's view frame is one piece over the seam (%d)" % small.frames().size(),
		small.frames().size() == 1)
	await _save("map_small_seam")

	# Press on the far side of the seam, then drag back: the view goes the short way.
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = small.hex_point(VIEW_JUMP_TILE)
	small._on_map_input(press)
	await _settle()
	_assert_map("a press past the seam centres its hex (%s)" % _view_centre_hex(),
		absi(posmod(_view_centre_hex().x - VIEW_JUMP_TILE.x + VIEW_GRID_W / 2, VIEW_GRID_W) - VIEW_GRID_W / 2) <= 1)
	var before_x: float = _map.pan_offset.x
	var drag := InputEventMouseMotion.new()
	drag.position = small.hex_point(VIEW_BAND_TILE)
	small._on_map_input(drag)
	await _settle()
	var world: float = _map.last_map_size.x
	var moved := absf(fposmod(_map.pan_offset.x - before_x + world * 0.5, world) - world * 0.5)
	var short_way: float = 3.0 * MapView.SQRT3 * _map.last_hex_radius
	_assert_map("…and a drag back over the seam moves the short way (%.0f px of %.0f)" % [moved, short_way],
		moved <= short_way * 1.5)
	press.pressed = false
	small._on_map_input(press)

	# The shapes.
	model.rebuild_marks([])
	var kinds := _view_mark_kinds()
	_assert_map("your ward is a round mark, another people a square, one hidden by fog not listed (%s)" % str(kinds),
		kinds.get(VIEW_BAND_TILE) == MapModel.Mark.WARD and kinds.get(VIEW_OTHER_TILE) == MapModel.Mark.OTHER
			and not kinds.has(VIEW_HIDDEN_TILE))
	model.rebuild_marks([BAND_ENTITY])
	_assert_map("a ward in danger is a diamond", _view_mark_kinds().get(VIEW_BAND_TILE) == MapModel.Mark.DANGER)
	_map.selected_unit_id = BAND_ENTITY
	_assert_map("the ring follows a selected band", model.selected_hex() == VIEW_BAND_TILE)
	_map.selected_unit_id = -1
	_map.selected_tile = VIEW_JUMP_TILE
	_assert_map("…and a selected hex", model.selected_hex() == VIEW_JUMP_TILE)
	_map.queue_redraw()
	await _settle()
	await _save("map_small_marks")

	# The map view, and every way out of it.
	_map.set_zoom_factor(3.0)
	_map.focus_on_tile(VIEW_BAND_TILE.x, VIEW_BAND_TILE.y)
	await _settle()
	var zoom: float = _map.zoom_factor
	var origin: Vector2 = _map.last_origin
	var restored := func() -> bool:
		return is_equal_approx(_map.zoom_factor, zoom) and _map.last_origin.distance_to(origin) < 1.0
	await _view_press(KEY_M)
	_assert_map("M opens the map view", _map.map_view_open())
	var land: Rect2 = _map.map_camera().land_rect()
	_assert_map("the whole known land stands inside the window (%s)" % str(land),
		get_viewport().get_visible_rect().grow(1.0).encloses(_map.local_rect_to_canvas(land)))
	_assert_map("unexplored land is plain brown there", _map.unknown_fill() == HudMapViewVocab.UNKNOWN_COLOR)
	await _save("map_view_seam")
	await _send_escape_to_main()
	_assert_map("Esc, sent to Main, closes it", not _map.map_view_open())
	_map.open_map_view()
	await _settle()
	var wider := func(col: int, row: int) -> bool:
		return _view_known(col, row) or (col >= VIEW_FOUND.x and col < VIEW_KNOWN_WEST and row >= VIEW_FOUND.y
			and row <= VIEW_KNOWN_ROWS.y)
	var span_before: int = _map.map_camera().known.span
	_display_snapshot(_snapshot_map_view(VIEW_GRID_W, VIEW_GRID_H, wider))
	_map.selected_tile = VIEW_OTHER_TILE
	await _settle()
	_assert_map("a snapshot with more land and a selection change leave it open", _map.map_view_open())
	var camera: MapViewCamera = _map.map_camera()
	var drawn: Vector2 = camera.land_rect().position + model.known.unit_center(VIEW_BAND_TILE.x, VIEW_BAND_TILE.y) \
		* _map.last_hex_radius
	_assert_map("land found while it is up is fitted, and a hex is pressed where it is drawn (span %d then %d, %s drawn %s)"
			% [span_before, camera.known.span, camera.centre(VIEW_BAND_TILE), drawn],
		camera.known.span > span_before and camera.centre(VIEW_BAND_TILE).distance_to(drawn) < 1.0)
	_display_snapshot(_snapshot_map_view(VIEW_GRID_W, VIEW_GRID_H, _view_known))
	await _settle()
	await _view_press(KEY_N)
	_assert_map("N still steps the labels there", _map.map_view_open()
		and ClientSettings.is_map_toggle_on(MapToggles.LIVING_NAMES))
	for key in [MapToggles.LIVING_NAMES, MapToggles.LIVING_COUNTS]:
		ClientSettings.set_map_toggle(key, MapToggles.default_for(key))
	await _view_press(KEY_M)
	_assert_map("M closes it, zoom and place restored", not _map.map_view_open() and restored.call())

	_map.open_map_view()
	await _settle()
	var close := _map._minimap.panel.find_child("CloseMap", true, false) as Button
	await _click_canvas(close.get_global_rect().get_center())
	_assert_map("✕ closes it, zoom and place restored", not _map.map_view_open() and restored.call())
	_map.open_map_view()
	_map.close_map_view()
	await _settle()
	_assert_map("Esc's close restores zoom and place", restored.call())
	_map.open_map_view()
	_map.zoom_step(-1)
	_assert_map("zooming out there does nothing", _map.map_view_open())
	_map.zoom_step(1)
	await _settle()
	_assert_map("+ closes it, zoom and place restored", not _map.map_view_open() and restored.call())
	_map.open_map_view()
	await _view_press(KEY_EQUAL)
	_assert_map("the + key closes it", not _map.map_view_open() and restored.call())
	_map.open_map_view()
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	wheel.position = _map.local_to_canvas(_map.map_camera().land_rect().get_center())
	_map._unhandled_input(wheel)
	await _settle()
	_assert_map("a wheel zoom in closes it, zoom and place restored", not _map.map_view_open() and restored.call())

	_map.open_map_view()
	await _settle()
	var pick := InputEventMouseButton.new()
	pick.button_index = MOUSE_BUTTON_LEFT
	pick.pressed = true
	pick.position = _map.local_to_canvas(_map.map_camera().centre(VIEW_JUMP_TILE))
	_map._unhandled_input(pick)
	await _settle()
	_assert_map("picking a hex closes it there, selected (%s, centre %s)" % [_map.selected_tile, _view_centre_hex()],
		not _map.map_view_open() and _map.selected_tile == VIEW_JUMP_TILE
			and is_equal_approx(_map.zoom_factor, zoom) and absi(_view_centre_hex().x - VIEW_JUMP_TILE.x) <= 1)
	_map.open_map_view()
	_map.focus_on_tile(VIEW_BAND_TILE.x, VIEW_BAND_TILE.y)
	_assert_map("a jump from elsewhere closes it", not _map.map_view_open())
	_map.open_map_view()
	_map.focus_and_select_tile(VIEW_BAND_TILE.x, VIEW_BAND_TILE.y)
	_assert_map("…and so does a jump that selects", not _map.map_view_open() and _map.selected_tile == VIEW_BAND_TILE)
	await _settle()
	_map.open_map_view()
	await _view_press(KEY_C)
	_assert_map("C closes it and fits the view", not _map.map_view_open() and is_equal_approx(_map.zoom_factor, 1.0))
	_assert_map("…with the known land on the screen (%s)" % _view_centre_hex(),
		_view_known(_view_centre_hex().x, _view_centre_hex().y))

	# Five steps, equal in paint and key, and nothing painted on land nobody has seen.
	var choice: OverlayChoice = _map.overlay_choice()
	for key in VIEW_STEPPED + [OverlayChannels.TEMPERATURE_KEY]:
		choice.pick(key)
		await _settle()
		var legend: Dictionary = _map.current_overlay_legend()
		var ramp: Array = legend.get("ramp", [])
		var painted := {}
		var leaked := 0
		for row in VIEW_GRID_H:
			for col in VIEW_GRID_W:
				var color: Color = _map._tile_color(col, row)
				if _view_known(col, row):
					painted[color] = true
				elif color != _map.unknown_fill():
					leaked += 1
		var missing := 0
		for color: Color in ramp:
			if not painted.has(color):
				missing += 1
		var strays := 0
		var extras: Array = []
		for entry: Dictionary in legend.get("keys", []):
			extras.append(entry["color"])
		for color: Color in painted:
			if not ramp.has(color) and not extras.has(color):
				strays += 1
		_assert_map("%s — five steps, each on the map and none else (%d steps, %d missing, %d strays)"
				% [key, ramp.size(), missing, strays],
			ramp.size() == OverlaySteps.STEPS and missing == 0 and strays == 0)
		_assert_map("%s — no unexplored hex is painted (%d)" % [key, leaked], leaked == 0)
		_map.open_map_view()
		await _settle()
		await _save("map_view_%s" % key)
		_map.close_map_view()
		await _settle()
		await _save("map_small_%s" % key)
	choice.pick(OverlayChannels.NO_OVERLAY_KEY)

	# Three known hexes, and all of them.
	var three := func(col: int, row: int) -> bool:
		return row == VIEW_BAND_TILE.y and posmod(col - VIEW_BAND_TILE.x, VIEW_GRID_W) < 3
	_display_snapshot(_snapshot_map_view(VIEW_GRID_W, VIEW_GRID_H, three))
	await _settle()
	var radius: float = small.fit()["radius"]
	_assert_map("three known hexes: three counted, and the small map does not blow them up (radius %.1f)" % radius,
		model.known.count == 3 and radius <= SmallMapView.MAX_HEX_RADIUS)
	await _save("map_small_three")
	_map.open_map_view()
	await _settle()
	await _save("map_view_three")
	_map.close_map_view()
	_map.set_fow_enabled(false)
	await _settle()
	_assert_map("with fog off every hex is shown (%d)" % model.known.count,
		model.known.count == VIEW_GRID_W * VIEW_GRID_H)
	await _save("map_small_all")

	await _map_view_review_states()
	await _map_view_timings()
	_map.set_fow_enabled(false)
	ClientSettings.map_toggles = {MapToggles.LIVING_LAND: false}
	ClientSettings.config_path_override = ""
	ClientSettings.changed.emit()

## A press of Esc taken by `Main`'s own handler. The node is given the script after it is in the tree,
## so nothing of a run is started.
func _send_escape_to_main() -> void:
	var main := Node2D.new()
	add_child(main)
	main.set_script(MAIN_SCRIPT)
	main.set("map_view", _map)
	var press := InputEventKey.new()
	press.keycode = KEY_ESCAPE
	press.physical_keycode = KEY_ESCAPE
	press.pressed = true
	main.call("_unhandled_input", press)
	main.queue_free()
	await _settle()

## **WHAT THE REVIEW OF THE MAP VIEW FOUND**, each held by a claim that failed before its fix. New
## members are reached by name, so this also parses against the code it first failed on.
func _map_view_review_states() -> void:
	await _set_canvas(DEFAULT_CANVAS_SIZE)
	_map.set_fow_enabled(true)
	var all := func(_col: int, _row: int) -> bool: return true
	_display_snapshot(_snapshot_map_view(VIEW_GRID_W, VIEW_GRID_H, all))
	await _settle()
	var model: MapModel = _map._minimap.model()
	var choice: OverlayChoice = _map.overlay_choice()
	var camera: MapViewCamera = _map.map_camera()

	# A press and a hover beside the land, on a screen much wider than it.
	await _set_canvas(VIEW_WIDE_CANVAS)
	_map.selected_tile = Vector2i(-1, -1)
	_map.open_map_view()
	await _settle()
	var land: Rect2 = camera.land_rect()
	var beside: Vector2 = _map.local_to_canvas(Vector2(land.end.x + VIEW_BESIDE, land.get_center().y))
	var motion := InputEventMouseMotion.new()
	motion.position = beside
	motion.global_position = beside
	_map._unhandled_input(motion)
	var hovered: Vector2i = _map.hovered_tile()
	await _press_map(beside)
	_assert_map("beside the land a hover names no hex and a press does nothing (hover %s, open %s, selected %s)"
			% [hovered, _map.map_view_open(), _map.selected_tile],
		hovered == Vector2i(-1, -1) and _map.map_view_open() and _map.selected_tile == Vector2i(-1, -1))
	_map.close_map_view()
	await _set_canvas(DEFAULT_CANVAS_SIZE)

	# A resize while the view is up.
	_map.set_zoom_factor(3.0)
	_map.focus_on_tile(VIEW_BAND_TILE.x, VIEW_BAND_TILE.y)
	await _settle()
	var middle := _view_centre_hex()
	_map.open_map_view()
	await _settle()
	await _set_canvas(VIEW_NARROW_CANVAS)
	_map.close_map_view()
	await _settle()
	await _settle()
	await _settle()
	_assert_map("a resize while it is up keeps the player's place under it (%s then %s)" % [middle, _view_centre_hex()],
		(_view_centre_hex() - middle).length() <= 1.0 and is_equal_approx(_map.zoom_factor, 3.0))
	await _set_canvas(DEFAULT_CANVAS_SIZE)

	# A snapshot that changed nothing rebuilds nothing.
	var same := _snapshot_map_view(VIEW_GRID_W, VIEW_GRID_H, _view_known)
	for key: String in ["", "pasture"]:
		choice.pick(key)
		_display_snapshot(same)
		await _settle()
		var mesh: ArrayMesh = model.mesh()
		var count := [0]
		var changed := func() -> void: count[0] += 1
		choice.changed.connect(changed)
		_display_snapshot(same)
		await _settle()
		choice.changed.disconnect(changed)
		_assert_map("the same snapshot again keeps the mesh and says the choice once ('%s', %d)" % [key, count[0]],
			model.mesh() == mesh and count[0] == 1)
	var mesh_before: ArrayMesh = model.mesh()
	_display_snapshot(_snapshot_map_view(VIEW_GRID_W, VIEW_GRID_H, all))
	await _settle()
	_assert_map("…and new land makes a new one", model.mesh() != mesh_before)

	# Steps over readings that do not spread: equal, two, fewer than five, an outlier, and small ones.
	for case: Array in [["equal", func(_i: int) -> float: return 7.0, 1],
			["two", func(i: int) -> float: return 2.0 + float(i % 2), 2],
			["three", func(i: int) -> float: return 2.0 + float(i % 3), 3],
			["outlier", func(i: int) -> float: return 400.0 if i == VIEW_OUTLIER else 1.0 + float(i % 10), 5],
			["mostly one", func(i: int) -> float: return float(i) if i % 9 == 0 else 3.0, 5],
			["small", func(i: int) -> float: return 0.1 + 0.002 * float(i % 40), 5],
			["close", func(i: int) -> float: return 0.61 + 0.001 * float(i % 40), 5],
			["all zero", func(_i: int) -> float: return 0.0, 1]]:
		choice.pick(OverlayChannels.NO_OVERLAY_KEY)
		_display_snapshot(_snapshot_readings("moisture", case[1]))
		choice.pick("moisture")
		await _settle()
		var legend: Dictionary = _map.current_overlay_legend()
		var ramp: Array = legend.get("ramp", [])
		var painted := {}
		for row in VIEW_GRID_H:
			for col in VIEW_GRID_W:
				painted[_map._tile_color(col, row)] = true
		_assert_map("%s readings — %d colours, and the key's are the map's (key %d, map %d)"
				% [case[0], case[2], ramp.size(), painted.size()],
			ramp.size() == case[2] and painted.size() == case[2]
				and ramp.all(func(color: Color) -> bool: return painted.has(color)))
		var figures: Array = legend.get("figures", [])
		_assert_map("%s readings — %s figures (%s)" % [case[0], "one" if case[2] == 1 else "three", figures],
			figures.size() == (1 if case[2] == 1 else 3))
		if case[0] == "equal":
			_assert_map("equal readings wear the middle colour",
				ramp == [(OverlaySteps.DEFINITIONS["moisture"]["colors"] as Array)[2]])
		if case[0] == "close":
			_assert_map("readings close under 1 print apart (%s)" % [figures],
				figures.size() == 3 and figures[0] != figures[1] and figures[1] != figures[2])
		if case[0] == "small":
			_assert_map("a reading under 1 prints with its decimals (%s)" % [figures],
				not figures.is_empty() and String(figures[0]).begins_with("0.1"))

	# A channel with nothing to read is built once, and stays empty.
	choice.pick(OverlayChannels.NO_OVERLAY_KEY)
	_display_snapshot(_snapshot_readings("forage", func(_i: int) -> float: return 0.0))
	var built_before: Variant = _map.overlay_steps().get("builds")
	choice.pick("forage")
	await _settle()
	var steps: Variant = _map.overlay_steps()
	_assert_map("a channel with nothing to read is remembered as built (key '%s', built %s)"
			% [steps.key, null if built_before == null else int(steps.get("builds")) - int(built_before)],
		steps.key == "forage" and built_before != null and int(steps.get("builds")) - int(built_before) <= VIEW_EMPTY_BUILDS)

	# The key: three figures, each colour saying its range, and pages that turn.
	choice.pick(OverlayChannels.NO_OVERLAY_KEY)
	_display_snapshot(_snapshot_map_view(VIEW_GRID_W, VIEW_GRID_H, all))
	choice.pick("pasture")
	_map.open_map_view()
	await _settle()
	var key: Node = _map._minimap.panel.find_child("ChosenKey", true, false)
	_assert_map("the view's key prints its figures", key.find_child("Figures", true, false) != null)
	_assert_map("…and a colour of it says its range (%s)" % [_ramp_tips(key)], _ramp_tips(key) == OverlaySteps.STEPS)
	var small: SmallMapView = _map._minimap.small
	_assert_map("…as one of the small map's does", _ramp_tips(small) == OverlaySteps.STEPS)
	await _save("map_view_key")
	_map.close_map_view()
	var rows: Array = []
	for index in VIEW_KEY_ROWS:
		rows.append({"color": Color.WHITE, "label": "Row %d" % index, "value_text": ""})
	var paged := OverlayKey.new()
	add_child(paged)
	paged.show_legend({"key": "paged", "rows": rows})
	var arrows: Array[Node] = paged.find_children("*", "Button", true, false).filter(
		func(node: Node) -> bool: return (node as Button).text == LookStyle.NEXT_GLYPH)
	_assert_map("a long key can be turned past its first page",
		not arrows.is_empty() and (arrows[0] as Button).visible)
	if not arrows.is_empty():
		(arrows[0] as Button).pressed.emit()
		await _settle()
		var words := paged.find_children("*", "Label", true, false).map(func(node: Node) -> String:
			return (node as Label).text)
		_assert_map("…to the rows after the first (%s)" % [words], words.has("Row %d" % (VIEW_KEY_ROWS - 1)))
	paged.queue_free()

	# Deadly ground on the small map, and the sea in the elevation.
	choice.pick(OverlayChannels.TEMPERATURE_KEY)
	await _settle()
	var deadly := Vector2i(VIEW_KNOWN_WEST, VIEW_BAND_TILE.y)
	var tone: Variant = _map.call("_small_color", deadly.x, deadly.y) if _map.has_method("_small_color") else null
	_assert_map("deadly ground is one dark tone on the small map (%s), and its key says so" % [tone],
		tone != null and tone == (MAP_VIEW as Script).get_script_constant_map().get("DEADLY_TONE")
			and small.find_child("DeadlyKey", true, false) != null
			and small.find_child("DeadlyKey", true, false).get_child_count() > 0)
	await _save("map_small_deadly")
	choice.pick("elevation")
	await _settle()
	var sea: Color = _map._tile_color(VIEW_SEA_COLUMN, VIEW_BAND_TILE.y)
	_assert_map("the sea keeps the water colour in the elevation (%s)" % [sea], sea == MAP_VIEW.PASTURE_WATER_COLOR)
	choice.pick(OverlayChannels.NO_OVERLAY_KEY)

	# Names never lie over names or marks, and danger is drawn last.
	var crowd := _snapshot_map_view(VIEW_GRID_W, VIEW_GRID_H, _view_known)
	var wards: Array = []
	for index in VIEW_CROWD:
		var ward := _band([], 2, 0)
		ward["entity"] = BAND_ENTITY + index
		ward["id"] = "Longname Ward %d" % index
		ward["current_x"] = VIEW_BAND_TILE.x + 1 - index % 4
		ward["current_y"] = VIEW_BAND_TILE.y + index / 4
		wards.append(ward)
	crowd["populations"] = wards
	_display_snapshot(crowd)
	await _settle()
	_map.open_map_view()
	await _settle()
	model.rebuild_marks([BAND_ENTITY + 1, BAND_ENTITY + 5])
	_assert_map("a ward in danger is drawn over the rest", int(model.marks.back()["kind"]) == MapModel.Mark.DANGER)
	_map.queue_redraw()
	await _settle()
	var marks: Node = _map._map_marks
	var boxes: Array = (marks.call("names") as Array).map(func(row: Dictionary) -> Rect2: return row["box"]) \
		if marks.has_method("names") else []
	var overlaps := 0
	for i in boxes.size():
		for j in i:
			if (boxes[i] as Rect2).intersects(boxes[j]):
				overlaps += 1
		for mark: Dictionary in model.marks:
			if (boxes[i] as Rect2).has_point(camera.centre(mark["hex"])):
				overlaps += 1
	var crowded: Array = marks.call("crowded") if marks.has_method("crowded") else []
	_assert_map("names lie over no name and no mark (%d named, %d crowded out, %d overlaps)"
			% [boxes.size(), crowded.size(), overlaps],
		overlaps == 0 and boxes.size() > 0 and boxes.size() + crowded.size() == VIEW_CROWD)
	await _save("map_view_crowd")
	_map.close_map_view()
	_display_snapshot(_snapshot_map_view(VIEW_GRID_W, VIEW_GRID_H, _view_known))
	await _settle()

## The grid fixture with one channel's readings given hex by hex.
func _snapshot_readings(channel: String, reading: Callable) -> Dictionary:
	var snapshot := _snapshot_map_view(VIEW_GRID_W, VIEW_GRID_H, func(_c: int, _r: int) -> bool: return true)
	var values := PackedFloat32Array()
	values.resize(VIEW_GRID_W * VIEW_GRID_H)
	for i in values.size():
		values[i] = reading.call(i)
	snapshot["overlays"]["channels"][channel] = {"label": channel, "description": "", "normalized": values, "raw": values}
	return snapshot

## How many of a key's colour blocks say a range on hover.
func _ramp_tips(root: Node) -> int:
	var out := 0
	for node: Node in root.find_children("*", "ColorRect", true, false):
		if not node.is_queued_for_deletion() and (node as ColorRect).tooltip_text.contains(" to "):
			out += 1
	return out

func _press_map(at: Vector2) -> void:
	for pressed: bool in [true, false]:
		var press := InputEventMouseButton.new()
		press.button_index = MOUSE_BUTTON_LEFT
		press.pressed = pressed
		press.position = at
		_map._unhandled_input(press)
	await _settle()

## How long the view takes to stand on a Huge world, all of it known, and a frame of it. Lowest of
## several with the spread; the limit is asked of the lowest, a slow frame on a shared machine being
## no fault.
func _map_view_timings() -> void:
	var all := func(_col: int, _row: int) -> bool: return true
	_display_snapshot(_snapshot_map_view(VIEW_HUGE.x, VIEW_HUGE.y, all))
	await _settle()
	for case: Array in [["terrain art", ""], ["overlay", "pasture"]]:
		_map.overlay_choice().pick(case[1])
		await _settle()
		var opens: Array[float] = []
		var frames: Array[float] = []
		for repeat in VIEW_TIMING_REPEATS:
			var started := Time.get_ticks_usec()
			_map.open_map_view()
			await RenderingServer.frame_post_draw
			opens.append((Time.get_ticks_usec() - started) / 1000.0)
			await _settle()
			if repeat == 0:
				await _save("map_view_huge_%s" % String(case[0]).replace(" ", "_"))
				for _sample in VIEW_FRAME_SAMPLES:
					var at := Time.get_ticks_usec()
					_map.queue_redraw()
					await RenderingServer.frame_post_draw
					frames.append((Time.get_ticks_usec() - at) / 1000.0)
			_map.close_map_view()
			await _settle()
		opens.sort()
		frames.sort()
		print("map_preview: TIMING %s — opening %.1f ms lowest (to %.1f); a frame %.1f ms lowest (to %.1f)"
			% [case[0], opens[0], opens.back(), frames[0], frames.back()])
		_assert_map("the map view opens on a Huge world in under %.0f ms (%s: %.1f)"
			% [VIEW_OPEN_LIMIT_MSEC, case[0], opens[0]], opens[0] < VIEW_OPEN_LIMIT_MSEC)
	_map.overlay_choice().pick(OverlayChannels.NO_OVERLAY_KEY)
