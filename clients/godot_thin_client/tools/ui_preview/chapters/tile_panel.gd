extends RefCounted

## The one-card selection layout, its roster and the compose sheet.
##
## One chapter of the `ui_preview` state walk, run in the order `ui_preview.gd`'s `CHAPTERS`
## lists it. **The order is load-bearing** — states render into one long-lived `HudLayer`, so a
## chapter moved is a set of frames changed. See `.claude/rules/client/test-harnesses.md`.

## The checkpoints this chapter owes the walk — assertions made plus frames saved, as a FLOOR.
## See `ui_preview.gd`'s `CHAPTER_EXPECTED_CHECKPOINTS` for what it catches and why it lives here.
const EXPECTED_CHECKPOINTS := 154

const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const BattleFx := preload("res://tools/ui_preview/fixtures_battle.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const CrewFx := preload("res://tools/ui_preview/fixtures_crew.gd")
const ForageFx := preload("res://tools/ui_preview/fixtures_forage.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
## `Main`, for its HUD-yield RULE alone (`band_dock_overlays_hud`, `static` so no node is needed) — the
## harness never instances it. See the fan-out below.
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const Q := preload("res://tools/ui_preview/node_query.gd")
const DoorQ := preload("res://tools/ui_preview/door_query.gd")
const Readout := preload("res://tools/ui_preview/readouts.gd")
const TileFx := preload("res://tools/ui_preview/fixtures_tile.gd")
const WorldFx := preload("res://tools/ui_preview/fixtures_world.gd")
## The test tree's one transcription of the sim's rung derivation: a fixture states its standing
## rung off its own flags through this, and re-stamps after any mutation of them.
const RungFx := preload("res://tools/ui_preview/fixtures_rung.gd")

## The `ui_preview` harness node: the HUD under test, plus `_settle` / `_save` / `_assert_hud`.
var h

# ---- the long-move warning (#732) ----------------------------------------------------------------
## The band's ferry reach, and the two hovered columns either side of it on the band's own row (the
## band stands at column 71): 72 is one step, inside the reach; 79 is eight, past it.
const LONG_MOVE_REACH := 2
const LONG_MOVE_NEAR_X := 72
const LONG_MOVE_FAR_X := 79
## The sim's forecast of a long move — what it would leave behind right now. Fractional food and
## materials, so the banner's whole-number rounding is exercised (40.4 → 40, 11.6 → 12).
const LONG_MOVE_LEAVES_FOOD := 40.4
const LONG_MOVE_LEAVES_ITEMS := 6
const LONG_MOVE_LEAVES_MATERIALS := 11.6
## The banner's warning, spelled out as a LITERAL rather than composed through
## `HudComposeVocab.MOVE_LEAVES_FORMAT` — an expectation built from the format under test can only
## agree with itself.
const LONG_MOVE_WARNING := "Left behind: 40 food, 6 gear, 12 materials"

## A band holding more than it can carry, with the sim's long-move forecast on it.
func _long_move_band_fixture() -> Dictionary:
	var band := BandFx.band_fixture()
	band["move_ferry_reach_tiles"] = LONG_MOVE_REACH
	band["long_move_leaves_food"] = LONG_MOVE_LEAVES_FOOD
	band["long_move_leaves_items"] = LONG_MOVE_LEAVES_ITEMS
	band["long_move_leaves_materials"] = LONG_MOVE_LEAVES_MATERIALS
	return band

# The SECOND player band on the crowded hex (`_crowded_bands_fixture()[1]`, "Band Ash"). The Move
# assertion selects it deliberately: the faction default is the FIRST band, so a Move wired to
# anything but the list selection answers 301 instead.
const TILE_PANEL_MOVE_BAND_ENTITY := 302
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")

# **THE BAND VERBS THE DRAWER'S ROW MUST CARRY, IN ORDER** (issue #529) — spelled out here rather than
# read off `HudComposeVocab.BAND_VERBS`, because the claim is that the row offers exactly these four
# and quoting the list under test would only assert that it equals itself.
const EXPECTED_VERB_IDS: Array[StringName] = [
	HudComposeVocab.VERB_MOVE, HudComposeVocab.VERB_SCOUT,
	HudComposeVocab.VERB_TRADE, HudComposeVocab.VERB_SPLIT,
]

# The crowded hex the sticky-land-selection state clicks, and a grid just large enough to contain it
# (the crowded fixtures all sit at 58, 24). Prairie steppe, matching that fixture's biome.
const STICKY_TILE := Vector2i(58, 24)

const STICKY_GRID_W := 64

const STICKY_GRID_H := 32

const STICKY_TERRAIN_ID := 11

# The deselect-keeps-the-tile state's two hexes, on the same grid: a hex carrying the lone herd, and
# an EMPTY land hex a few columns away (far enough that no marker or occupant can bleed into it, so a
# click there resolves as bare land).
const DESELECT_HERD_TILE := Vector2i(30, 16)

const DESELECT_LAND_TILE := Vector2i(34, 16)

# The lone herd on `DESELECT_HERD_TILE`. Named because the land-toggle assertions re-use that same
# one-occupant fixture and have to name the herd the cycle keeps coming back to.
const DESELECT_HERD_ID := "game_deer_405"

# The occupant-cycle state's hex, on the same grid and clear of the other two fixtures' hexes. ONE
# band and TWO herds share it, which is the smallest stack that can prove BOTH halves of issue #429:
# a herd under a band is reachable at all (a band-only prefix used to end the cycle), and a
# multi-herd hex is not stuck on `herds[0]`. The expected cycle order is bands-then-herds, so:
# the band, herd A, herd B, and back to the band.
const CYCLE_TILE := Vector2i(12, 8)

const CYCLE_BAND_ENTITY := 401

const CYCLE_HERD_FIRST_ID := "game_aurochs_429a"

const CYCLE_HERD_SECOND_ID := "game_boar_429b"

# The nearest-band readout's two hexes, on the same grid and clear of every other fixture's hex: the
# band's own hex, and a bare probe hex `NEAREST_BAND_PROBE_DISTANCE` away under the Manhattan metric
# `_nearest_unit_sample` measures with (`|dx| + |dy|` — 3 columns, 0 rows).
const NEAREST_BAND_TILE := Vector2i(6, 26)

# The army-cycle state (#984): the occupant-cycle hex gains an OWN placed unit and a SIGHTED army (so the hex
# lists band, units and a herd), and a second hex holds ONLY a sighted army.
const ARMY_CYCLE_OWN_UNIT := 4
# A second own unit under the SAME parent as the first (the row names that parent), and a third on another branch
# (guard 20 under the people's box) that pushes the common ancestor up to the root.
const ARMY_CYCLE_OWN_SIBLING := 5
const ARMY_CYCLE_OTHER_GUARD := 20
const ARMY_CYCLE_OTHER_BRANCH_UNIT := 21
const ARMY_CYCLE_SIGHTED_UNIT := 811
# A second sighted unit of the SAME people: it joins the one row, its size summed.
const ARMY_CYCLE_SIGHTED_SECOND := 813
const ARMY_CYCLE_SIGHTED_FACTION := 2
const ARMY_CYCLE_SIGHTED_SIZE := 12
const ARMY_CYCLE_SIGHTED_SECOND_SIZE := 5
# The march party's population row: an army's detached party, which must be nobody's band.
const ARMY_CYCLE_MARCH_PARTY_ENTITY := 402
const ARMY_CYCLE_MARCH_PARTY_SIZE := 10
const ARMY_ONLY_TILE := Vector2i(20, 8)
const ARMY_ONLY_SIGHTED_UNIT := 812
const ARMY_CYCLE_TURN := 40
# The generic guard's table: every SELECTABLE subject-row descriptor kind -> the occupant kind the map's
# re-click ring must reach for it. A descriptor kind missing here FAILS the guard by name, so a new row kind
# cannot be added to the panel and skipped by the ring unnoticed.
const ROW_KIND_TO_OCCUPANT := {"land": "land", "band": "unit", "army": "army", "battle": "battle", "herd": "herd"}
# Descriptor kinds that are not selectable (nothing to click through to).
const NON_SELECTABLE_ROW_KINDS := ["header", "hint"]


const NEAREST_BAND_PROBE_TILE := Vector2i(9, 26)

const NEAREST_BAND_PROBE_DISTANCE := 3

# The sim's name for that band and its ECS handle. They must be a NAME and an INTEGER, because the
# assertion is that the tile card reads the first and never the second.
const NEAREST_BAND_NAME := "Kestrelwatch"

const NEAREST_BAND_ENTITY := 634


# The flash-guard band's NAME, the handle every roster-row helper below finds its row by (a name, not
# a child index — the roster interleaves the land row and a group header ahead of the bands).
const FLASH_GUARD_BAND_NAME := "Band Steady"

# The flash-guard band is 30 people, which is `settlement_stage_config.json`'s FIRST rung — so its row
# leads with the bundled tent the map token draws for the same stage.
const FLASH_GUARD_BAND_STAGE_ID := "nomadic"

# A stage NO bundled art can answer — `settlement_stage_config.json` is user-editable, so a game may
# define rungs past the three the client ships, and those render the server's emoji instead. The pair
# is deliberately not one of `StageSprites.SPRITE_PATHS`' keys: the claim is that the miss takes the
# emoji path, so a spelling that ever gained art would quietly stop testing it.
const MODDED_STAGE_ID := "hillfort"

const MODDED_STAGE_ICON := "🏯"

const OCCUPANTS_HUNT_LOCAL_WORKERS := 4

# ⛔ **RETIRED WITH THE SHORTCUT THEY STAGED**: `QUICK_HUNT_HERD_ID` and `QUICK_HUNT_IDLE_WORKERS`,
# *"the quick-hunt axis guard's herd, and idle workers for the shortcut to have something to send."*
# The map's double-click quick-hunt is gone; see the retirement note where states 5 / 5a stood.

## A synthetic PRESSED mouse-button event, for driving a Control's real `gui_input` handler. The
## harness has no OS input, so this is how a click/wheel gesture is put through the shipped code path
## rather than calling the handler's effect directly.
## A synthetic catcher event. **It takes BOTH halves of a click now** — the compose sheet dismisses on
## a press AND a release that both land outside the card, so a press-only driver can no longer state
## either the positive or the negatives (`ComposeSheet._on_catcher_input`). The position is in the
## catcher's own space, which is what that handler measures the card's rect in.
func _mouse_button_event(button_index: int, pressed: bool = true,
		at: Vector2 = Vector2.ZERO) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.button_index = button_index
	event.pressed = pressed
	event.position = at
	return event

## How many Buttons under `root` wear this face — the "is the same order offered twice?" test.
## The verb-row ids under `root`, in tree order — read off `HudWidgets.VERB_BUTTON_META`, never off a
## face (a verb's face is art or a glyph).
func _verb_ids(root: Node) -> Array[StringName]:
	var ids: Array[StringName] = []
	if root == null:
		return ids
	if root is Button and (root as Button).has_meta(HudWidgets.VERB_BUTTON_META):
		ids.append(StringName((root as Button).get_meta(HudWidgets.VERB_BUTTON_META)))
	for child in root.get_children():
		ids.append_array(_verb_ids(child))
	return ids

## The verb-row button for `verb_id` under `root`, or `null`.
func _verb_button(root: Node, verb_id: StringName) -> Button:
	if root == null:
		return null
	if root is Button and StringName((root as Button).get_meta(
			HudWidgets.VERB_BUTTON_META, &"")) == verb_id:
		return root as Button
	for child in root.get_children():
		var found := _verb_button(child, verb_id)
		if found != null:
			return found
	return null

## **THE STAND IS SILENT WHERE THE VERB IS UNAVAILABLE** (issue #464), asserted over the REAL line
## producer rather than a picture: a `Foraging` row that never rendered and one that rendered off the
## bottom of a scrolled drawer look identical in a PNG, and the claim being made is about which rows
## exist.
##
## **The control half is what makes the rest mean anything.** The two fixtures differ in exactly one
## key (`food_module`), so asserting only the silence would pass just as happily against a producer
## that had stopped emitting food-web rows at all — which is the regression this is most likely to be
## asked to catch. Sabotage-verified: dropping the gate fails the first two, and gating on
## `patch_carrying_capacity` instead of the site fails the fourth.
func _assert_ungathered_stand_is_silent() -> void:
	var ungathered = h._hud._drawer._tile_terrain_lines(ForageFx.floorify(
		_ungathered_tile_fixture(), HudComposeVocab.FORAGE_FORECAST_PREFIX))
	h._assert_hud("ground nobody gathers states NO Foraging row",
		Readout.detail_row_index(ungathered, HudFloraVocab.FORAGING_KEY) < 0)
	h._assert_hud("…and no basket, since a share is only a share OF a stand you can work",
		ForageFx.flora_basket_rows(ungathered).is_empty())
	# The animal web is untouched, and this is the half that keeps the card from going blank on ground
	# that genuinely feeds herds. Fodder needs no forage action.
	h._assert_hud("…while Grazing still states its stock, because animals eat here regardless",
		Readout.detail_row_index(ungathered, HudFloraVocab.GRAZING_KEY) >= 0)
	# THE CONTROL: the same tile, one key different.
	var gathered = h._hud._drawer._tile_terrain_lines(ForageFx.floorify(
		TileFx.three_role_tile_fixture(), HudComposeVocab.FORAGE_FORECAST_PREFIX))
	h._assert_hud("…and the SAME tile as a gathering site states Foraging and its whole basket",
		Readout.detail_row_index(gathered, HudFloraVocab.FORAGING_KEY) >= 0
			and ForageFx.flora_basket_rows(gathered).size() == 3)

## The CLASS of the land row's leading mark. It is the one thing that can say whether the in-place
## patch path SWAPPED the mark's node or merely wrote to the old one — the two renderings are both
## perfectly plausible rows, so no frame can hold this claim.
func _land_row_icon_class() -> String:
	var icon := _land_row_icon_node()
	return "" if icon == null else icon.get_class()

## The land row's leading mark NODE itself — the shared finder behind the class helper above and the
## no-symbol claims, which have to ask the node for its text and its width rather than its type.
func _land_row_icon_node() -> Control:
	if h._hud.subject_list == null or h._hud.subject_list.get_child_count() == 0:
		return null
	# The LAND is always the roster's first row (docs/plan_tile_panel_layout.md).
	var row := h._hud.subject_list.get_child(0) as Button
	if row == null or not row.has_meta("row_icon"):
		return null
	return row.get_meta("row_icon") as Control

## Where the land row's NAME starts, in screen space. Paired with `_band_row_name_x` it is the whole
## of the mark-column claim: a mark slot that collapsed when its glyph went empty would pull this one
## name a box to the left of every other row's, and a lone row is a perfectly plausible-looking frame.
func _land_row_name_x() -> float:
	if h._hud.subject_list == null or h._hud.subject_list.get_child_count() == 0:
		return -1.0
	var row := h._hud.subject_list.get_child(0) as Button
	if row == null or not row.has_meta("name_label"):
		return -1.0
	return (row.get_meta("name_label") as Label).global_position.x

## Where a BAND row's name starts, in screen space — the column the land row's must agree with.
func _band_row_name_x(band_name: String = FLASH_GUARD_BAND_NAME) -> float:
	var label := _band_row_child(band_name, "name_label") as Label
	return -1.0 if label == null else label.global_position.x

## The CLASS of the land row's TRAILING activity mark (issue #249) — the `glyph_label` slot, which is
## a `TextureRect` while the hex is a gathering site (the drawn forage mark) and a zero-width empty
## `Label` when it is not. Same job as `_land_row_icon_class` one slot over, and the same reason no
## frame can hold it: both renderings are an ordinary row.
func _land_row_mark_class() -> String:
	if h._hud.subject_list == null or h._hud.subject_list.get_child_count() == 0:
		return ""
	# The LAND is always the roster's first row (docs/plan_tile_panel_layout.md).
	var row := h._hud.subject_list.get_child(0) as Button
	if row == null or not row.has_meta("glyph_label"):
		return ""
	var mark := row.get_meta("glyph_label") as Control
	return "" if mark == null else mark.get_class()

## The CLASS of a BAND row's trailing activity mark. Reached by the row's own NAME rather than by a
## child index — the roster interleaves the land row and a group header ahead of the bands, and an
## index is the kind of finder that quietly points at the wrong row after a layout change
## (`test-harnesses.md` → "An assertion asks a CONTROL, not the subtree").
func _band_row_mark_class(band_name: String = FLASH_GUARD_BAND_NAME) -> String:
	var mark := _band_row_child(band_name, "glyph_label")
	return "" if mark == null else mark.get_class()

## One stashed child of the band row called `band_name`, by its meta slot — the shared finder behind
## both mark helpers, so the two slots are asked the same question in the same way and neither can
## drift onto a child index.
func _band_row_child(band_name: String, slot: String) -> Control:
	if h._hud.subject_list == null:
		return null
	for child in h._hud.subject_list.get_children():
		var row := child as Button
		if row == null or not row.has_meta("name_label") or not row.has_meta(slot):
			continue
		var name_label := row.get_meta("name_label") as Label
		if name_label == null or not name_label.text.begins_with(band_name):
			continue
		return row.get_meta(slot) as Control
	return null

## The CLASS of a BAND row's LEADING mark — `_band_row_mark_class`'s question one slot the other way,
## on the `row_icon` meta. It is the one thing that can say whether the settlement stage is rendering
## as bundled ART or as the server's emoji, which is exactly the pair the patch path has to swap
## between and which no frame can tell apart.
func _band_row_icon_class(band_name: String = FLASH_GUARD_BAND_NAME) -> String:
	var icon := _band_row_child(band_name, "row_icon")
	return "" if icon == null else icon.get_class()

## The TEXTURE a band row's leading mark is drawing, `null` when the mark is a glyph. Asked so the
## claim can be that the row leads with THE STAGE'S OWN ART rather than merely with some sprite —
## a `TextureRect` carrying the wrong art is still a `TextureRect`.
func _band_row_icon_texture(band_name: String = FLASH_GUARD_BAND_NAME) -> Texture2D:
	var icon := _band_row_child(band_name, "row_icon") as TextureRect
	return null if icon == null else icon.texture

## The GLYPH a band row's leading mark is drawing, `""` when the mark is art.
func _band_row_icon_text(band_name: String = FLASH_GUARD_BAND_NAME) -> String:
	var icon := _band_row_child(band_name, "row_icon") as Label
	return "" if icon == null else icon.text

## A BAND row's leading GLYPH mark and its NAME, as the colours those two labels actually RENDER in:
## `get_theme_color` answers the override when one is set and Godot's stock `Label` default when none
## is, so this reads what is on screen rather than whether anybody remembered to set something. An
## "an override is set" assertion would pass on the broken version — the bug IS the missing override —
## which is why the claim is phrased as the two rendered colours agreeing.
##
## It asks the BAND row because that is where a glyph mark still lives: the land row's neutral `◈`
## is gone (a module-less row wears no symbol), while a band on a settlement stage past the bundled
## three renders the server's emoji and owes the ink rule exactly as the `◈` did.
## `[]` when the mark is not a glyph at all — a band on a bundled stage draws a `TextureRect`, which
## is deliberately untinted and has no ink to compare.
func _band_row_glyph_ink_pair(band_name: String = FLASH_GUARD_BAND_NAME) -> Array:
	var icon := _band_row_child(band_name, "row_icon") as Label
	var name_label := _band_row_child(band_name, "name_label") as Label
	if icon == null or name_label == null:
		return []
	return [icon.get_theme_color("font_color"), name_label.get_theme_color("font_color")]

## The instance ids of a container's direct children, so an assertion can prove a restate REUSED the
## same nodes (in-place patch) rather than freeing + recreating them (teardown).
func _child_instance_ids(node: Node) -> Array:
	var ids: Array = []
	if node != null:
		for child in node.get_children():
			ids.append(child.get_instance_id())
	return ids

## The face text of the chip at `index` in the pinned chip strip (each chip is a PanelContainer whose
## first child is its Label).
## The bottom panel's `Scout` link, which is the one a player hovers.
func _panel_scout() -> Button:
	var word := String(HudComposeVocab.verb_for_id(HudComposeVocab.VERB_SCOUT)[HudComposeVocab.VERB_KEY_TOOLTIP])
	for child in (h._hud.find_child("Verbs", true, false) as Control).get_children():
		if child is Button and (child as Button).text == word:
			return child as Button
	return null

func _chip_text(strip: Node, index: int) -> String:
	if strip == null or index < 0 or index >= strip.get_child_count():
		return ""
	var chip := strip.get_child(index)
	if chip.get_child_count() == 0:
		return ""
	return String(chip.get_meta(SelectionCardController.CHIP_TEXT_META, ""))

## The forage drawer's standing-summary text (the first child of `%ForageAssignControls` is the
## summary HFlowContainer; its first child is the main status Label).
## The standing forage summary's own text. ⛔ **IT IS THE `Assign … ▸` BUTTON'S SECOND LINE NOW**, not
## a sibling row above it, so the read goes through the stacked cell rather than through the host's
## child 0 — which is that cell.
func _forage_summary_text() -> String:
	return DoorQ.summary_line(h._hud, HudFloraVocab.FORAGING_KEY)

func _standing_forage_band_fixture() -> Dictionary:
	var band: Dictionary = BandFx.forage_range_bands()[0]
	band["labor_assignments"] = [{
		"kind": "forage", "workers": 4, "target_x": 66, "target_y": 10, "floor": 0.15,
		"actual_yield": 2.74, "sustainable_yield": 0.96, "realized_yield": 2.74,
		"workers_needed": 2, "overdraws": true,
	}]
	return band

## THE FLASH GUARD's tile (docs/plan_hud_decomposition.md §2a): an active, foraged prairie hex with
## the full chip set (sight · habitability · climate · tags · site) and a standing forage patch, so a
## restate with a different `habitability` (Hospitable → Harsh) and `patch_biomass` proves the chips +
## land row + drawer patch in place instead of tearing down. Same coords across restates — the same
## HEX, only its numbers move.
func _no_flash_tile_fixture(habitability: float, biomass: float) -> Dictionary:
	return {
		"x": 66, "y": 10,
		"terrain_label": "Prairie Steppe",
		"tags_text": "Fertile",
		"visibility_state": "active",
		"habitability": habitability,
		"temperature": 18.0,
		"food_module": "savanna_grassland",
		"food_module_label": "Savanna Grassland",
		"site_name": "Verdant Basin",
		"patch_ecology_phase": "thriving",
		"patch_biomass": biomass,
		"patch_carrying_capacity": 120.0,
		"patch_per_worker_yield": 0.32,
		"patch_ceiling_sustain": 0.96,
		"patch_ceiling_surplus": 1.92,
		"patch_ceiling_deplete": 2.88,
		"patch_ceiling_eradicate": 4.80,
	}

## THE FLASH GUARD's band: a player band foraging the no-flash hex with `workers` on it at `yield_val`
## food/turn, so the drawer renders a standing summary (`♻ N foragers · +X /turn`) and the land row a
## staffing meta — the bare COUNT, with the forage mark its own sibling node since #249 — both of
## which must UPDATE in place (not rebuild) when the numbers change.
## Sustain + `overdraws:false` and no `workers_needed` keep the summary's SHAPE stable across restates
## (no warn/overstaff labels appear/disappear), so only values move.
func _no_flash_band_fixture(workers: int, yield_val: float) -> Dictionary:
	return {
		"id": "Band Steady",
		"size": 30,
		"entity": 909,
		"faction": 0,
		"pos": [66, 10],
		"current_x": 66, "current_y": 10,
		"activity": "forage",
		"working_age": 16,
		"idle_workers": maxi(0, 16 - workers),
		"work_range": 3,
		# The stage KEY as well as its emoji: the key is what resolves the bundled art the row (and the
		# map token) leads with, and the emoji is only the fallback for a stage that has none.
		"settlement_stage_id": FLASH_GUARD_BAND_STAGE_ID,
		"settlement_stage_icon": "⛺",
		"settlement_stage_label": "Nomadic band",
		"output_multiplier": 1.0,
		"labor_assignments": [
			{"kind": "forage", "workers": workers, "target_x": 66, "target_y": 10,
				"floor": 0.5, "actual_yield": yield_val, "sustainable_yield": yield_val, "overdraws": false},
		],
	}

## **THE #464 TILE — a full stand on ground nobody gathers.** Rich alluvial plain, a 205-capacity
## patch at Thriving, a three-plant basket led by a staple, pasture beside it — and **no gathering
## site**, so the sim's plant rungs 1–3 all refuse it and no crew can ever be put on it.
##
## It is the `TileFx.three_role_tile_fixture` with its SITE keys cleared together — `food_module` plus the
## two that merely describe that same site (`food_module_label`, `food_kind`), which is one change and
## not three — on its own coordinates, so the saved frame is identifiable and the two fixtures stay
## distinguishable. (`x`/`y` are not inert: `_tile_terrain_lines` resolves the meters' `building_rung`
## through `_band_labor.forage_effort_at`. Neither coordinate carries an assignment in this harness,
## so both resolve to none.) **Every patch, graze and composition key is identical**, and THAT is what
## makes the pair a controlled comparison: everything the food-web rows are built out of is still
## present and still the same, so a `Foraging` row that disappears here disappeared because of the
## site test and not because the fixture went thin. **This is the state the card used to argue with itself in** —
## `Foraging 205 / 205 · Thriving` over a Wild Tubers basket, with `No forage` in the land row two
## rows above and no way to work any of it.
func _ungathered_tile_fixture() -> Dictionary:
	var tile := TileFx.three_role_tile_fixture()
	tile["x"] = 66
	tile["y"] = 9
	tile["food_module"] = ""
	tile["food_module_label"] = ""
	tile.erase("food_kind")
	# What the server says of ground off the gathering sites: not workable, and no lesson would open it.
	tile["patch_sow_site_refusal"] = "not_gathering_site"
	return RungFx.stamp_patch(tile, HudComposeVocab.FORAGE_FORECAST_PREFIX)

## Ground that offers NOTHING to gather: no food module, no patch. The land row's meta must read
## "No forage" (not a blank), and the drawer must carry terrain rows with no compose block.
func _barren_tile_fixture() -> Dictionary:
	return {
		"x": 71, "y": 4,
		"terrain_label": "Rocky Regolith",
		"tags_text": "none",
		"visibility_state": "active",
		"habitability": 0.07,
		"temperature": 2.0,
		"food_module": "",
		"food_module_label": "",
		"relative_height": 62,
	}

## THE CROWDED HEX — 3 bands + 2 herds, i.e. six subject rows once the land is counted. The state
## the height cap is judged on: every row visible, the drawer capped, the dock not scrolling.
func _crowded_tile_fixture() -> Dictionary:
	var tile := BaseFx.food_tile_fixture()
	tile["x"] = 58
	tile["y"] = 24
	tile["units"] = _crowded_bands_fixture()
	tile["herds"] = _crowded_herds_fixture()
	return tile

## Three player bands on the crowded hex, spanning the food tiers (green / amber / red dots) and
## carrying real labor so the auto-selected band's drawer renders a full allocation block — which is
## what makes the cap do any work at all.
##
## Each carries the SETTLEMENT STAGE its size earns on `settlement_stage_config.json`'s ladder (120 →
## village, 86 and 54 → seasonal camp), because the row's leading mark IS that stage: a fixture that
## invented a rung its size cannot reach would render a mark no snapshot could produce.
func _crowded_bands_fixture() -> Array:
	return [
		{"id": "Band Fen", "entity": 301, "faction": 0, "size": 120, "pos": [58, 24],
			"settlement_stage_id": "village", "settlement_stage_icon": "🏘️",
			"settlement_stage_label": "Village",
			"current_x": 58, "current_y": 24, "working_age": 62, "idle_workers": 9,
			"work_range": 2, "turns_of_food": 15.0, "morale": 0.72,
			"activity": "forage", "stores": {"provisions": 180.0},
			"food_income": 3.2, "food_consumption": 2.4, "food_need": 2.4,
			"labor_assignments": [
				{"kind": "forage", "workers": 5, "target_x": 58, "target_y": 24, "floor": 0.5,
					"actual_yield": 0.96, "sustainable_yield": 0.96, "realized_yield": 0.96,
					"workers_needed": 5, "overdraws": false},
			]},
		{"id": "Band Ash", "entity": 302, "faction": 0, "size": 86, "pos": [58, 24],
			"settlement_stage_id": "camp", "settlement_stage_icon": "🛖",
			"settlement_stage_label": "Seasonal camp",
			"current_x": 58, "current_y": 24, "working_age": 44, "idle_workers": 4,
			"work_range": 2, "turns_of_food": 7.0, "morale": 0.51,
			"activity": "scout", "stores": {"provisions": 40.0}, "labor_assignments": []},
		{"id": "Band Bryn", "entity": 303, "faction": 0, "size": 54, "pos": [58, 24],
			"settlement_stage_id": "camp", "settlement_stage_icon": "🛖",
			"settlement_stage_label": "Seasonal camp",
			"current_x": 58, "current_y": 24, "working_age": 27, "idle_workers": 0,
			"work_range": 2, "turns_of_food": 2.0, "morale": 0.30,
			"activity": "idle", "stores": {"provisions": 8.0}, "labor_assignments": []},
	]

# ---- A DISABLED CONTROL SAYS WHY (selection-card.md) ------------------------------------------------

## The verbs a band with NO free hands cannot do — the two expeditions, staffed out of the idle.
## Move needs only a band and Split divides the working-age, so both stay live on the same band.
const NO_IDLE_GREYED_VERBS: Array[StringName] = [
	HudComposeVocab.VERB_SCOUT, HudComposeVocab.VERB_TRADE]
const NO_IDLE_LIVE_VERBS: Array[StringName] = [HudComposeVocab.VERB_MOVE, HudComposeVocab.VERB_SPLIT]
## How long past the engine's own tooltip delay the hover waits before looking for the popup.
const TOOLTIP_SETTLE_SEC := 0.4
const TOOLTIP_DELAY_SETTING := "gui/timers/tooltip_delay_sec"

## **EVERY GREYED VERB SAYS WHY, AND THE HOVER ACTUALLY SHOWS IT.** The band the drawer is on is made
## fully staffed — every working-age hand on a work row — which greys exactly the two expedition
## verbs. Each must lead its hover with the no-free-workers clause naming what the hand would be for;
## the two still-live verbs must keep their plain name. Then the Scout face is HOVERED through the real
## input pass and the engine's own tooltip popup is read back, because a `tooltip_text` the engine
## never shows on a disabled `Button` would satisfy every string claim above. The panel's action bar
## reads the same gate, so its faces are held to the same sentence.
func _assert_greyed_verbs_say_why(panel: BandCityPanel, roster: Array) -> void:
	var band: Dictionary = roster[1]
	var hands := int(band.get("working_age", 0))
	band["idle_workers"] = 0
	# **HANDS ON A SIM-STAFFED ROW ARE STILL ORDERABLE**: the sim re-staffs from what a party leaves, so
	# a band whose every hand is on a forage row can still send both expeditions.
	band["labor_assignments"] = [{"kind": "forage", "workers": hands, "target_x": 58,
		"target_y": 24, "floor": 0.5}]
	h._hud._selectioncard.select_roster_occupant("unit", TILE_PANEL_MOVE_BAND_ENTITY)
	h._hud._bandpanel.render_band(band)
	await h._settle()
	for verb_id in NO_IDLE_GREYED_VERBS:
		var staffed_verb := HudComposeVocab.verb_for_id(verb_id)
		var staffed_button := _verb_button(h._hud.allocation_panel, verb_id)
		h._assert_hud("a band whose hands are all on staffed rows keeps its %s verb enabled — \"%s\""
				% [verb_id, staffed_button.tooltip_text if staffed_button != null else "<none>"],
			staffed_button != null and not staffed_button.disabled
				and staffed_button.tooltip_text == String(staffed_verb[HudComposeVocab.VERB_KEY_TOOLTIP]))
	band["labor_assignments"] = [{"kind": HudConst.LABOR_KIND_WARRIOR, "workers": hands}]
	h._hud._selectioncard.select_roster_occupant("unit", TILE_PANEL_MOVE_BAND_ENTITY)
	# The panel shows the SAME band, so its action bar is asked the same gate as the drawer row.
	h._hud._bandpanel.render_band(band)
	await h._settle()
	for verb_id in NO_IDLE_GREYED_VERBS:
		var verb := HudComposeVocab.verb_for_id(verb_id)
		var want := HudWidgets.disabled_tooltip(PackedStringArray([
				HudComposeVocab.VERB_BLOCKED_NO_IDLE_FORMAT
					% String(verb[HudComposeVocab.VERB_KEY_ACTION])]),
			String(verb[HudComposeVocab.VERB_KEY_TOOLTIP]))
		var button := _verb_button(h._hud.allocation_panel, verb_id)
		h._assert_hud("a band with every hand on a player-set row has its %s verb greyed and its hover leads with why — \"%s\""
				% [verb_id, button.tooltip_text if button != null else "<none>"],
			button != null and button.disabled and button.tooltip_text == want)
		var bar_button: Variant = panel._action_buttons.get(verb_id)
		h._assert_hud("…and the Band panel's %s face says the same — \"%s\"" % [verb_id,
				(bar_button as Button).tooltip_text if bar_button is Button else "<none>"],
			bar_button is Button and (bar_button as Button).disabled
				and (bar_button as Button).tooltip_text == want)
	for verb_id in NO_IDLE_LIVE_VERBS:
		var verb := HudComposeVocab.verb_for_id(verb_id)
		var button := _verb_button(h._hud.allocation_panel, verb_id)
		h._assert_hud("…while the live %s verb keeps its plain name — \"%s\""
				% [verb_id, button.tooltip_text if button != null else "<none>"],
			button != null and not button.disabled
				and button.tooltip_text == String(verb[HudComposeVocab.VERB_KEY_TOOLTIP]))
	# The panel reads the selected unit, which a snapshot reapplies with the band's new rows.
	h._hud.reapply_selection("unit", band)
	await h._settle()
	var scout := _panel_scout()
	var shown := ""
	if scout != null:
		# ⛔ **THE CLOCK RUNS FOR THE HOVER, AND ONLY FOR IT.** The harness freezes `Engine.time_scale`,
		# and the viewport's tooltip delay is a scaled scene-tree timer, so at 0 no tooltip ever shows
		# and this claim would fail on the harness rather than on the client.
		var frozen := Engine.time_scale
		Engine.time_scale = 1.0
		var point := scout.get_global_rect().get_center()
		InputProbe.hover(h.get_viewport(), InputProbe.canvas_to_window(h.get_viewport(),
			h.get_window(), point))
		await h.get_tree().create_timer(
			float(ProjectSettings.get_setting(TOOLTIP_DELAY_SETTING)) + TOOLTIP_SETTLE_SEC,
			true, false, true).timeout
		shown = _visible_tooltip_text(h.get_viewport())
		await h._save("tile_panel_verb_disabled_tooltip")
		Engine.time_scale = frozen
	h._assert_hud("…and hovering the greyed Scout SHOWS that reason — the popup reads \"%s\"" % shown,
		shown.begins_with(HudComposeVocab.VERB_BLOCKED_NO_IDLE_FORMAT % String(
			HudComposeVocab.verb_for_id(HudComposeVocab.VERB_SCOUT)[HudComposeVocab.VERB_KEY_ACTION])))
	# Park the pointer off every control so no tooltip follows the states below.
	InputProbe.hover(h.get_viewport(), Vector2.ZERO)
	await h._settle()

## The text of the engine's visible tooltip popup under `root`, `""` when none is up. Internal
## children are walked too: the viewport parents its tooltip panel as one.
func _visible_tooltip_text(root: Node) -> String:
	for child in root.get_children(true):
		if child is Window and (child as Window).visible:
			var label := _first_label(child)
			if label != "":
				return label
		var found := _visible_tooltip_text(child)
		if found != "":
			return found
	return ""

func _first_label(root: Node) -> String:
	for child in root.get_children(true):
		if child is Label and (child as Label).text != "":
			return (child as Label).text
		var found := _first_label(child)
		if found != "":
			return found
	return ""

## Two herds sharing the crowded hex — a stressed bison (amber dot) and a thriving boar (green), so
## the Wildlife group is genuinely plural and the ecology dots differ down the list.
func _crowded_herds_fixture() -> Array:
	return [
		HerdFx.occupied_herd_only(),
		RungFx.stamp_herd({
			"id": "game_boar_04",
			"label": "Wild Boar (game_boar_04)",
			"species": "Wild Boar",
			"size_class": "medium",
			"huntable": true,
			"ecology_phase": "thriving",
			"domestication": 0.0,
			"biomass": 1010.0,
			"carrying_capacity": 1433.0,
			"graze_range_radius": 1,
			"x": 58, "y": 24,
		}),
	]

## The MapView snapshot behind `tile_panel_land_sticky` — the crowded hex's OWN bands and herds on a
## grid just big enough to hold it, so MapView's `_tile_info_at` / `_units_on_tile` see exactly what
## the HUD fixture describes. Nothing is redacted because the caller turns FoW OFF explicitly — a
## fresh MapView now defaults to fog ON, and this fixture carries no visibility raster, so every
## occupant would be gated out and the assertion would pass on an empty hex.
func _sticky_map_snapshot() -> Dictionary:
	var terrain: Array = []
	terrain.resize(STICKY_GRID_W * STICKY_GRID_H)
	terrain.fill(STICKY_TERRAIN_ID)
	return {
		"grid": {"width": STICKY_GRID_W, "height": STICKY_GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": terrain},
		"populations": _crowded_bands_fixture(),
		"herds": _crowded_herds_fixture(),
	}

## The MapView snapshot behind `tile_panel_deselect_keeps_tile` — ONE herd and no bands, so the first
## click resolves as a herd rather than a band (a band would exercise `selected_unit_id`, the other
## half of the same clear branch, but not the herd case the issue was reported on) and `DESELECT_LAND_TILE`
## is genuinely bare. Same grid as the sticky fixture; fog is turned off by the caller.
func _deselect_map_snapshot() -> Dictionary:
	var terrain: Array = []
	terrain.resize(STICKY_GRID_W * STICKY_GRID_H)
	terrain.fill(STICKY_TERRAIN_ID)
	return {
		"grid": {"width": STICKY_GRID_W, "height": STICKY_GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": terrain},
		"populations": [],
		"herds": [RungFx.stamp_herd({
			"id": DESELECT_HERD_ID,
			"label": "Red Deer (%s)" % DESELECT_HERD_ID,
			"species": "Red Deer",
			"size_class": "big",
			"huntable": true,
			"ecology_phase": "thriving",
			"domestication": 0.0,
			"biomass": 1480.0,
			"carrying_capacity": 2150.0,
			"graze_range_radius": 1,
			"x": DESELECT_HERD_TILE.x, "y": DESELECT_HERD_TILE.y,
		})],
	}

## The MapView snapshot behind `tile_panel_occupant_cycle` — ONE band and TWO herds on a single hex,
## the smallest stack that exercises both kinds and a plural one of the second kind. Same grid as the
## sticky fixture; fog is turned off by the caller. The herds carry neither `herders_needed` half, so
## the field-pair guard skips them (they are wild, and nothing here opens a compose sheet on them).
func _cycle_map_snapshot() -> Dictionary:
	var terrain: Array = []
	terrain.resize(STICKY_GRID_W * STICKY_GRID_H)
	terrain.fill(STICKY_TERRAIN_ID)
	return {
		"grid": {"width": STICKY_GRID_W, "height": STICKY_GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": terrain},
		"populations": [
			{"id": "Band Wold", "entity": CYCLE_BAND_ENTITY, "faction": 0, "size": 94,
				"pos": [CYCLE_TILE.x, CYCLE_TILE.y],
				"current_x": CYCLE_TILE.x, "current_y": CYCLE_TILE.y,
				"working_age": 48, "idle_workers": 6, "work_range": 2,
				"turns_of_food": 11.0, "morale": 0.64, "activity": "idle",
				"stores": {"provisions": 120.0}, "labor_assignments": []},
		],
		"herds": [
			RungFx.stamp_herd({
				"id": CYCLE_HERD_FIRST_ID,
				"label": "Aurochs (%s)" % CYCLE_HERD_FIRST_ID,
				"species": "Aurochs",
				"size_class": "big",
				"huntable": true,
				"ecology_phase": "thriving",
				"domestication": 0.0,
				"biomass": 1620.0,
				"carrying_capacity": 2400.0,
				"graze_range_radius": 1,
				"x": CYCLE_TILE.x, "y": CYCLE_TILE.y,
			}),
			RungFx.stamp_herd({
				"id": CYCLE_HERD_SECOND_ID,
				"label": "Wild Boar (%s)" % CYCLE_HERD_SECOND_ID,
				"species": "Wild Boar",
				"size_class": "medium",
				"huntable": true,
				"ecology_phase": "stressed",
				"domestication": 0.0,
				"biomass": 780.0,
				"carrying_capacity": 1360.0,
				"graze_range_radius": 1,
				"x": CYCLE_TILE.x, "y": CYCLE_TILE.y,
			}),
		],
	}

## The MapView snapshot behind the nearest-band readout assertion — ONE band, alone on the grid, so
## `_nearest_unit_sample` has exactly one candidate and the probe hex's answer is unambiguous. It
## carries `name` (the SIM's field) and NO `id`, because that is the shape the wire really has: the
## marker's `id` is DERIVED from `name` by `HudFormat.band_name`, and a hand-stamped `id` here would
## let the assertion pass on a fixture doing the derivation's job. Same grid as the sticky fixture;
## fog is turned off by the caller.
func _nearest_band_map_snapshot() -> Dictionary:
	var terrain: Array = []
	terrain.resize(STICKY_GRID_W * STICKY_GRID_H)
	terrain.fill(STICKY_TERRAIN_ID)
	return {
		"grid": {"width": STICKY_GRID_W, "height": STICKY_GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": terrain},
		"populations": [
			{"name": NEAREST_BAND_NAME, "entity": NEAREST_BAND_ENTITY, "faction": 0, "size": 88,
				"pos": [NEAREST_BAND_TILE.x, NEAREST_BAND_TILE.y],
				"current_x": NEAREST_BAND_TILE.x, "current_y": NEAREST_BAND_TILE.y,
				"working_age": 45, "idle_workers": 5, "work_range": 2,
				"turns_of_food": 9.0, "morale": 0.58, "activity": "idle",
				"stores": {"provisions": 96.0}, "labor_assignments": []},
		],
		"herds": [],
	}

## The occupied hex's herd carrying its tile_info, so show_herd_selection renders
## the full roster with the wildlife row selected.
func _occupied_herd_fixture() -> Dictionary:
	var herd := HerdFx.occupied_herd_only()
	herd["tile_info"] = TileFx.occupied_tile_fixture()
	return herd

# ---- THE TEMPERATURE-MORTALITY CHIP (issue #614) ----------------------------------------------
#
# The sim kills a fraction of EVERY age bracket, every turn, food or no food, on any tile outside the
# survivable band `[SURVIVABILITY_COLD_ONSET_TEMP, SURVIVABILITY_HEAT_ONSET_TEMP]` — and NOTHING on
# the card said so. The climate band is a different set of thresholds decided by a different config,
# so the two readings of one temperature can disagree about how alarming it is.
#
# **TWO INDEPENDENT TAILS.** The onsets are unrelated (0 °C and 40 °C), the slopes differ and the
# ceilings differ (10 % against 3 %), so a fixture cannot be mirrored from one side to the other —
# every temperature below is priced by its OWN tail.
#
# The model is a per-run constant the live client adopts from the snapshot's overlays
# (`MapSection.temperatureSurvivability`) through MapView, exactly as it adopts the climate cut
# points. This harness has no MapView, so `ui_preview.gd`'s prologue seeds it with the shipped
# tuning — globally, before the first frame of the walk, so no frame anywhere renders lethal ground
# without saying so. These states are where the chip itself is put on trial.

## **LETHAL POLAR GROUND.** The cold onset is 0 °C, which is also the Polar/Boreal climate boundary,
## so this is a Polar tile 10 ° into the tail — 1.75 % of the people on it, every turn, on a full
## larder.
##
## ⛔ **IT WAS 3.7 °C, AND THAT STATE CAN NO LONGER EXIST.** The fixture was built to demonstrate a
## LETHAL TEMPERATE TILE — `Temperate · 3.7 °C` rating `Fair` at full morale while killing — which is
## the exact composite issue #614 was reported for. The onset then moved 6 °C -> 0 °C ("6 °C is not
## cold"), and with it the whole overlap: Boreal and Temperate ground is entirely survivable now and
## only Polar ground kills. So the state demonstrates lethal POLAR ground instead. The chip's job is
## unchanged — a climate band and a death rate are still two readings of one number — but the band it
## lands on is no longer a surprising one, and nothing here should be re-aimed at 3.7 °C to "get the
## old frame back".
const LETHAL_COLD_TEMPERATURE := -10.0
## The HEAT tail, which exists for the same reason and was equally unsaid.
##
## ⛔ **HOTTER THAN THE GENERATOR CAN PRODUCE, AND THAT IS DELIBERATE.** Worldgen tops out near
## 31 °C; the heat onset is 40 °C, calibrated to the ±57 °C range issue #622 opens up rather than to
## today's map. **Do not "correct" this to a reachable temperature** — it would fall below the onset,
## the chip would go quiet, and this harness would lose its only heat-tail coverage without a single
## assertion turning red. (It was 33.5 °C under the retired symmetric model, where the heat onset was
## forced to mirror the cold one about an 18 °C ambient and landed on a warm summer day.)
const LETHAL_HEAT_TEMPERATURE := 50.0
## Far enough out that the model's CAP is what the rate rests on. The hover no longer SAYS so (that
## clause was cut), but the cap must still be what the number comes out of: 80 ° past the onset at
## 0.00175/° is 14.0 %, and 10.0 % is the cold ceiling holding.
##
## ⛔ **PAST EVEN #622's RANGE (-57 °C), AND IT HAS TO BE.** The cold cap only begins to bind at
## -57.14 °C, where it clips the rate by hundredths of a percent — invisible at one decimal, so a
## fixture at the edge of the future range could not tell a capped rate from an uncapped one. This
## value is chosen so the two answers differ by 4 points.
const CAPPED_COLD_TEMPERATURE := -80.0
## **THE TILE THAT SHIPPED BROKEN**, re-aimed at the onset that replaced the one it was written for.
## A hair inside the cold tail: 0.5 ° past the onset, so the rate is a real 0.09 % and the model is
## right — but rounded to one decimal it printed `-0.0 %`, and the old hover's second sentence
## collapsed into `X °C is 0.0 °C past the X °C survival line`. Every other state here sits
## comfortably past the onset, which is exactly why none of them caught it.
##
## **DERIVED FROM THE PUBLISHED ONSET, NOT TYPED AS A DEGREE VALUE.** It was `5.98` against a 6 °C
## onset and would have been stranded 6 ° inside the SURVIVABLE band by the retune, silently turning
## the state into a second survivable-tile frame. The offset is what this state is about; where the
## onset sits is the sim's business.
const NEAR_LINE_EPSILON := 0.5
## Comfortably inside the range, where the chip keeps its neutral ink and carries no warning at all.
const SURVIVABLE_TEMPERATURE := 19.0

## What each state's chips must READ, written out rather than recomputed here: an assertion that
## re-derived the rate from the constants above would pass against a client that had stopped
## deriving it. `1.8 %` cold is `(0 - -10) x 0.00175`; `1.8 %` heat is `(50 - 40) x 0.00176`, and the
## capped one is the cold tail's own 0.1 ceiling.
##
## **THE TWO 1.8 %s ARE A COINCIDENCE OF THIS TUNING, NOT A SYMMETRY** — the slopes are near-equal
## and these two fixtures happen to sit ten degrees past their own onsets. The assertions still tell
## the tails apart on the trailing word, and swapping the two parameter TRIPLES reddens both (the
## cold arm would then read the heat ceiling). Do not "simplify" them to one constant.
const LETHAL_COLD_TOOLTIP := "⚠ Severe cold: +1.8% deaths/turn"
const LETHAL_HEAT_TOOLTIP := "⚠ Severe heat: +1.8% deaths/turn"
const CAPPED_COLD_TOOLTIP := "⚠ Severe cold: +10.0% deaths/turn"
## …and the near-boundary tile, whose rate is real but below what one decimal can show. It states the
## BOUND rather than a rounded zero.
const NEAR_LINE_COLD_TOOLTIP := "⚠ Severe cold: +<0.1% deaths/turn"

## The two spellings the near-boundary hover must never contain again — a rounded-away rate, and the
## minus sign that made it read as `−0.0 %`, i.e. as nothing happening at all.
const TOOLTIP_ROUNDED_ZERO := "0.0%"
const TOOLTIP_MINUS_SIGN := "−"
## …and the two clauses cut from the hover for saying everything except that people die. Asserted
## ABSENT on an ordinary lethal tile so neither can creep back in a later edit.
const TOOLTIP_RETIRED_LINE_CLAUSE := "survival line"
const TOOLTIP_RETIRED_FOOD_CLAUSE := "regardless of food"

## …and the Climate chip, which since #614 carries the NUMBER the band name hides — and, on killing
## ground, the ⚠ and the DANGER tint too. **One pill, not two:** the band name and the death rate are
## two readings of the same temperature, so the warning is a prefix on this face rather than a chip
## beside it (there were four pills on the strip; a player does not read four).
const LETHAL_COLD_CLIMATE_CHIP := "⚠ Polar · -10.0 °C"
const LETHAL_HEAT_CLIMATE_CHIP := "⚠ Tropical · 50.0 °C"
const NEAR_LINE_COLD_CLIMATE_CHIP := "⚠ Polar · -0.5 °C"
const CAPPED_COLD_CLIMATE_CHIP := "⚠ Polar · -80.0 °C"
## …and the same hex inside the range: no ⚠, no tint, no extra pill — just the reading.
const SURVIVABLE_CLIMATE_CHIP := "Tropical · 19.0 °C"
## **THE ONE PATH WHERE THE MERGE COULD REINTRODUCE THE ORIGINAL DEFECT.** The chip used to need the
## sim's band CUT POINTS to render at all; now that it carries the only lethal warning, "no cut
## points" would take that warning off the card entirely. On lethal ground with the mortality model
## published and the bands absent it must still render — degrees alone, still warned.
const BANDLESS_LETHAL_CLIMATE_CHIP := "⚠ -10.0 °C"

## **THE BRANCH POINTS**, for the PNG-less guard on the three-way split. A hair either side of each
## onset, plus a reading between them: the middle of an arm proves the arm, and only the boundary
## proves the BRANCH.
##
## The two boundary probes are taken RELATIVE to the published onsets rather than typed as degrees —
## this claim is about which branch fires, not about where the onsets are, so a retune of the config
## must move the probes with it instead of quietly sliding them into the wrong arm.
## `BRANCH_ONSET_DISTANCE` is the equal offset the two tails are priced at to show their slopes
## differ; any distance does, so it is a round one.
const BRANCH_EPSILON := 0.1
const BRANCH_BETWEEN_ONSETS := 20.0
const BRANCH_ONSET_DISTANCE := 10.0

## The chip SET, and it is the SAME LIST in both states: the lethal warning is a tint and a prefix on
## the climate chip, not a slot of its own. That identity is the merge's whole claim — a `survivability`
## key appearing here again means the fourth pill came back — and a PNG can carry neither it nor the
## fact that the survivable strip is missing nothing.
const LETHAL_CHIP_SLOTS := ["sight", "habitability", "climate", "tags"]
const SURVIVABLE_CHIP_SLOTS := ["sight", "habitability", "climate", "tags"]

## A hair inside the cold tail, taken RELATIVE to the published onset — see `NEAR_LINE_EPSILON` for
## why this is not a typed degree value.
func _near_line_cold_temperature() -> float:
	return TileSurvivability.survivable_min() - NEAR_LINE_EPSILON

## The `TileFx.three_role_tile_fixture` at a given temperature and nothing else changed — so the ONLY
## thing moving between the survivability frames is the reading the model is asked about.
func _survivability_tile_fixture(temperature: float) -> Dictionary:
	var tile := TileFx.three_role_tile_fixture()
	tile["temperature"] = temperature
	return tile

## The INK of the chip at `index` — the `font_color` override its label is actually wearing, not the
## descriptor's request. Asked of the node because the merge's whole risk is a chip whose tint was
## PATCHED in place rather than rebuilt: a descriptor that said DANGER and a label still painted
## INK_DIM is exactly the failure, and only the node can tell them apart.
func _chip_ink(strip: Node, index: int) -> Color:
	if strip == null or index < 0 or index >= strip.get_child_count():
		return Color()
	var chip := strip.get_child(index)
	if chip.get_child_count() == 0:
		return Color()
	var label := chip.get_child(0) as Label
	return label.get_theme_color("font_color") if label != null else Color()

## The hover text of the chip at `index` in the pinned chip strip (the tooltip lives on the chip's
## PanelContainer, which is also what carries the mouse filter that lets it be shown at all).
func _chip_tooltip(strip: Node, index: int) -> String:
	if strip == null or index < 0 or index >= strip.get_child_count():
		return ""
	var chip := strip.get_child(index) as Control
	return chip.tooltip_text if chip != null else ""


## The own placed unit and the sighted armies of the army-cycle states.
func _army_cycle_units(with_other_branch: bool = false) -> Array:
	var rows: Array = ArmyFx.marching()
	var template: Dictionary = {}
	var guard_template: Dictionary = {}
	for unit in rows:
		var id := int(unit["id"])
		if id == ARMY_CYCLE_OWN_UNIT or id == ARMY_CYCLE_OWN_SIBLING:
			unit["x"] = CYCLE_TILE.x
			unit["y"] = CYCLE_TILE.y
		if id == ARMY_CYCLE_OWN_UNIT:
			template = unit
		if id == ArmyFx.BAND_UNIT:
			guard_template = unit
	if with_other_branch:
		var guard: Dictionary = guard_template.duplicate(true)
		guard["id"] = ARMY_CYCLE_OTHER_GUARD
		guard["parent"] = ArmyFx.ROOT
		guard["name"] = "Hill Guard"
		rows.append(guard)
		var squad: Dictionary = template.duplicate(true)
		squad["id"] = ARMY_CYCLE_OTHER_BRANCH_UNIT
		squad["parent"] = ARMY_CYCLE_OTHER_GUARD
		squad["name"] = "Hill Squad"
		rows.append(squad)
	return rows

func _army_cycle_sighted() -> Array:
	return [
		{"unit": ARMY_CYCLE_SIGHTED_UNIT, "faction": ARMY_CYCLE_SIGHTED_FACTION, "unit_name": "Riverfolk Spears",
			"people_name": "Riverfolk", "x": CYCLE_TILE.x, "y": CYCLE_TILE.y, "size_low": ARMY_CYCLE_SIGHTED_SIZE, "size_high": ARMY_CYCLE_SIGHTED_SIZE,
			"first_seen_turn": ARMY_CYCLE_TURN - 3, "level": 0, "level_word": "Squad", "status": "marching",
			"prev_x": CYCLE_TILE.x - 1, "prev_y": CYCLE_TILE.y, "in_sight": true, "last_seen_turn": ARMY_CYCLE_TURN},
		{"unit": ARMY_CYCLE_SIGHTED_SECOND, "faction": ARMY_CYCLE_SIGHTED_FACTION, "unit_name": "Riverfolk Archers", "people_name": "Riverfolk",
			"x": CYCLE_TILE.x, "y": CYCLE_TILE.y, "size_low": ARMY_CYCLE_SIGHTED_SECOND_SIZE, "size_high": ARMY_CYCLE_SIGHTED_SECOND_SIZE, "first_seen_turn": ARMY_CYCLE_TURN - 3, "level": 1,
			"level_word": "Platoon", "status": "marching", "prev_x": CYCLE_TILE.x - 1, "prev_y": CYCLE_TILE.y,
			"in_sight": true, "last_seen_turn": ARMY_CYCLE_TURN},
		{"unit": ARMY_ONLY_SIGHTED_UNIT, "faction": ARMY_CYCLE_SIGHTED_FACTION, "unit_name": "Reed Scouts", "people_name": "Riverfolk",
			"x": ARMY_ONLY_TILE.x, "y": ARMY_ONLY_TILE.y, "size_low": 4, "size_high": 4, "first_seen_turn": ARMY_CYCLE_TURN - 9, "level": 0,
			"level_word": "Squad", "status": "arrived", "prev_x": ARMY_ONLY_TILE.x, "prev_y": ARMY_ONLY_TILE.y,
			"in_sight": true, "last_seen_turn": ARMY_CYCLE_TURN},
	]

## The identity string of the map's current selection, in the ring's own vocabulary ("kind:id"), "land:" for the land.
func _army_cycle_selected_identity(m: Node2D) -> String:
	if m.selected_unit_id >= 0:
		return "%s:%d" % [m.OCCUPANT_KIND_UNIT, m.selected_unit_id]
	if m.selected_army_key != "":
		return "%s:%s" % [m.OCCUPANT_KIND_ARMY, m.selected_army_key]
	if m.selected_battle_id != m.NO_BATTLE_ID:
		return "%s:%d" % [m.OCCUPANT_KIND_BATTLE, m.selected_battle_id]
	if m.selected_herd_id != "":
		return "%s:%s" % [m.OCCUPANT_KIND_HERD, m.selected_herd_id]
	return "%s:" % m.OCCUPANT_KIND_LAND

## The identity string of one subject-row descriptor, in the same vocabulary; "" for an unmapped kind.
func _army_cycle_row_identity(descriptor: Dictionary) -> String:
	var kind := String(descriptor["kind"])
	match kind:
		"land":
			return "land:"
		"band":
			return "unit:%d" % int((descriptor["data"] as Dictionary).get("entity", -1))
		"army":
			return "army:%s" % ArmyTree.occupant_key(descriptor["data"])
		"battle":
			return "battle:%d" % int((descriptor["data"] as Dictionary).get("id", 0))
		"herd":
			return "herd:%s" % String((descriptor["data"] as Dictionary).get("id", ""))
	return ""

## True when the HUD's subject is MY army row and the panel lights that row.
func _own_army_lit(harness) -> bool:
	var sel = harness._hud._selection
	if sel._selected_subject != HudSelectionState.SUBJECT_ARMY or String(sel.army().get("side", "")) != HudArmyVocab.SIDE_OWN:
		return false
	for d in harness._hud._selectioncard._subject_row_descriptors():
		if String(d["kind"]) == "army" and String(d["data"]["side"]) == HudArmyVocab.SIDE_OWN:
			return bool(d["lit"])
	return false

func _army_cycle_snapshot() -> Dictionary:
	var snap := _cycle_map_snapshot()
	# ONE herd: the smallest hex that has a band, an own unit, a sighted army and a herd.
	snap["herds"] = [(snap["herds"] as Array)[0]]
	# An army's march party on the same hex: a population row carrying the attack mission. It is the ARMY, so it
	# must be neither listed under Bands nor a stop of the ring.
	var party: Dictionary = ((snap["populations"] as Array)[0] as Dictionary).duplicate(true)
	party["entity"] = ARMY_CYCLE_MARCH_PARTY_ENTITY
	party["id"] = "1st Ten"
	party["size"] = ARMY_CYCLE_MARCH_PARTY_SIZE
	party["is_expedition"] = true
	party["expedition_mission"] = HudExpeditionVocab.EXPEDITION_MISSION_ATTACK
	party["expedition_phase"] = "outbound"
	(snap["populations"] as Array).append(party)
	return snap

## The battle stops of the ring, read off the walk that just ran (`seen` is the identity of every stop in order): the stops are
## in the ring, each opens its own panel without replaying, and the tile card lists them in the same order.
func _assert_battle_stops(m: Node2D, seen: Array) -> void:
	var battles: BattleController = h._hud.battles()
	var ids := [BattleFx.ONLOOKER_BATTLE_ID, BattleFx.ONLOOKER_SECOND_BATTLE_ID]
	h._assert_hud("battle stops: two battles on one hex are two stops of the ring (%s)" % str(seen),
		seen.has("battle:%d" % ids[0]) and seen.has("battle:%d" % ids[1]))
	var rows: Array = []
	for descriptor in h._hud._selectioncard._subject_row_descriptors():
		if String(descriptor["kind"]) == "battle":
			rows.append(int((descriptor["data"] as Dictionary)["id"]))
	h._assert_hud("battle stops: the tile card lists a Battle this turn row for each, in the ring's order (%s)" % str(rows),
		rows == ids)
	# Selecting the first battle's stop opens ITS panel, verdict showing: no replay.
	m.select_occupant(m.OCCUPANT_KIND_UNIT, CYCLE_BAND_ENTITY)
	var stops := 0
	while _army_cycle_selected_identity(m) != "battle:%d" % ids[0] and stops < seen.size():
		m.handle_hex_click(CYCLE_TILE.x, CYCLE_TILE.y, MOUSE_BUTTON_LEFT)
		stops += 1
	await h._settle()
	var surface := HudStageVocab.battle_surface(ids[0])
	var panel := battles.panel_for(ids[0])
	h._assert_hud("battle stops: selecting the battle stop opens its panel without replaying",
		panel != null and h._hud.stage().is_showing(surface) and panel.is_replay_done()
		and h._hud._selection.subject() == HudSelectionState.SUBJECT_BATTLE)
	var controls: Array = []
	for node in panel.find_children("*", "Button", true, false):
		var name := String(node.name)
		if name.begins_with("Order_") or name.begins_with("Pursue_") or name.begins_with("Front_"):
			controls.append(name)
	var cost := panel.find_child("VerdictCost", true, false) as Label
	h._assert_hud("battle stops: an onlooker's panel has no controls and names both peoples (%s | %s)"
		% [panel._title_label.text, cost.text],
		controls.is_empty() and panel._title_label.text == HudCampStoryVocab.ONLOOKER_TITLE_FORMAT % [
			BattleFx.ONLOOKER_CAMP_PEOPLE, BattleFx.ONLOOKER_ATTACKER_PEOPLE]
		and cost.text.contains("%s: 2 dead, 1 wounded" % BattleFx.ONLOOKER_CAMP_PEOPLE)
		and cost.text.contains("%s: 3 dead, 1 wounded" % BattleFx.ONLOOKER_ATTACKER_PEOPLE))
	var lit_row: Node = _battle_row_button(ids[0])
	h._assert_hud("battle stops: the lit battle's tile-card row is its stop", lit_row != null and bool(
		h._hud._selection.has_battle()) and int(h._hud._selection.battle()["id"]) == ids[0])
	# The own-army stop opened the order of battle earlier in the walk: put it away so the frame shows the card.
	h._hud.order_of_battle().close()
	await h._settle()
	await h._save("tile_panel_battle_row")
	battles.close_battle_panel(ids[0])
	await h._settle()
	# The row's own link opens the panel too.
	var link := _battle_row_button(ids[1])
	link.pressed.emit()
	await h._settle()
	h._assert_hud("battle stops: the row's Open link opens that battle's panel",
		h._hud.stage().is_showing(HudStageVocab.battle_surface(ids[1])))
	battles.close_battle_panel(ids[1])
	await h._settle()
	# Leave the walk where it ended (the LAND stop) so the checks below start where they always did.
	var guard := 0
	while _army_cycle_selected_identity(m) != "land:" and guard < seen.size():
		m.handle_hex_click(CYCLE_TILE.x, CYCLE_TILE.y, MOUSE_BUTTON_LEFT)
		guard += 1
	await h._settle()

## The tile card's "Battle this turn" button of battle `id` (a row freed by a rebuild is skipped).
func _battle_row_button(id: int) -> Button:
	for child in h._hud._selectioncard._subject_list.get_children():
		if not child.is_queued_for_deletion() and child.has_meta(HudSelectionVocab.BATTLE_ROW_ID_META) \
				and int(child.get_meta(HudSelectionVocab.BATTLE_ROW_ID_META)) == id:
			return child as Button
	return null

func _run_army_cycle() -> void:
	h._hud.update_army(_army_cycle_units())
	h._hud.update_sighted_armies(_army_cycle_sighted())
	var m: Node2D = h.MAP_VIEW_SCRIPT.new()
	m.visible = false   # data only — a visible map renders behind the HUD in every later frame
	h.add_child(m)
	m.set_fow_enabled(false)   # stated explicitly: `_fow_enabled` fails closed to true
	m.display_snapshot(_army_cycle_snapshot())
	m.set_army_units(_army_cycle_units())
	m.set_sighted_armies(_army_cycle_sighted())
	# Main's wiring, verbatim, incl. `army_selected` and the roster relay.
	m.tile_selected.connect(h._hud.show_tile_selection)
	m.unit_selected.connect(h._hud.show_unit_selection)
	m.herd_selected.connect(h._hud.show_herd_selection)
	m.army_selected.connect(h._hud.show_army_selection)
	m.land_selected.connect(h._hud.show_land_selection)
	m.battle_selected.connect(h._hud.show_battle_selection)
	h._hud.roster_occupant_selected.connect(m.select_occupant)
	# TWO battles of other peoples on the hex (an onlooker's: held and marked, never put to the player): each is its own stop.
	FactionNames.update([{"faction": BattleFx.ONLOOKER_CAMP_FACTION, "name": BattleFx.ONLOOKER_CAMP_PEOPLE},
		{"faction": BattleFx.ONLOOKER_ATTACKER_FACTION, "name": BattleFx.ONLOOKER_ATTACKER_PEOPLE}])
	h._hud.update_battles([
		BattleFx.onlooker_field_battle(CYCLE_TILE.x, CYCLE_TILE.y, BattleFx.ONLOOKER_BATTLE_ID),
		BattleFx.onlooker_field_battle(CYCLE_TILE.x, CYCLE_TILE.y, BattleFx.ONLOOKER_SECOND_BATTLE_ID)])
	m.set_camp_story(h._hud.camp_story().map_story())
	var first_battle := "battle:%d" % BattleFx.ONLOOKER_BATTLE_ID
	var second_battle := "battle:%d" % BattleFx.ONLOOKER_SECOND_BATTLE_ID
	var own_key := HudArmyVocab.OWN_ARMY_KEY
	var other_key := HudArmyVocab.OTHER_ARMY_KEY_PREFIX + str(ARMY_CYCLE_SIGHTED_FACTION)
	var expected: Array = ["unit:%d" % CYCLE_BAND_ENTITY, "army:" + own_key, "army:" + other_key,
		first_battle, second_battle, "herd:%s" % CYCLE_HERD_FIRST_ID, "land:"]
	var ring: Array = m._selection_cycle_on_tile(CYCLE_TILE.x, CYCLE_TILE.y)
	# The march party is nobody's band: not in the map's band list for the hex, not a ring stop.
	var party_listed := false
	for unit in m._units_on_tile(CYCLE_TILE.x, CYCLE_TILE.y):
		party_listed = party_listed or int(unit.get("entity", -1)) == ARMY_CYCLE_MARCH_PARTY_ENTITY
	for entry in ring:
		party_listed = party_listed or (String(entry["kind"]) == "unit" \
			and int((entry["data"] as Dictionary).get("entity", -1)) == ARMY_CYCLE_MARCH_PARTY_ENTITY)
	var populated: Array = m._tile_info_at(CYCLE_TILE.x, CYCLE_TILE.y).get("units", [])
	h._assert_hud("army cycle: an army's march party is NOT a band (not in the band list, not in the ring); the band is (%d bands)" % populated.size(),
		not party_listed and populated.size() == 1)
	var seen: Array = []
	for i in range(ring.size()):
		m.handle_hex_click(CYCLE_TILE.x, CYCLE_TILE.y, MOUSE_BUTTON_LEFT)
		await h._settle()
		seen.append(_army_cycle_selected_identity(m))
		if i == 2:
			# The panel at the sighted army stop: one band, one own army row, one row for the other people.
			var army_rows: Array = h._hud._selectioncard.armies_here()
			var own_army: Dictionary = army_rows[0]
			var other_army: Dictionary = army_rows[1]
			var sibling_sum := 0
			for unit in _army_cycle_units():
				if int(unit["id"]) == ARMY_CYCLE_OWN_UNIT or int(unit["id"]) == ARMY_CYCLE_OWN_SIBLING:
					sibling_sum += int(unit["warriors"])
			h._assert_hud("army cycle: two own units under one parent make ONE row named after that parent, soldiers summed (got %s, %d)" % [own_army["name"], own_army["warriors"]],
				army_rows.size() == 2 and own_army["count"] == 2 \
				and own_army["name"] == "Reed Guard" and own_army["warriors"] == sibling_sum)
			h._assert_hud("army cycle: two sighted units of one people make ONE row with the summed size (got %s, %d)" % [other_army["name"], other_army["warriors"]],
				other_army["count"] == 2 and other_army["name"] == HudArmyVocab.OTHER_ARMY_ROW_FORMAT % "Riverfolk" \
				and other_army["warriors"] == ARMY_CYCLE_SIGHTED_SIZE + ARMY_CYCLE_SIGHTED_SECOND_SIZE)
			var tip := HudArmyVocab.army_row_tooltip(own_army, ARMY_CYCLE_TURN)
			h._assert_hud("army cycle: the own row's tooltip states its unit count and soldiers (got '%s')" % tip,
				tip.contains(HudArmyVocab.ARMY_TOOLTIP_UNITS_FORMAT % 2) and tip.contains(HudArmyVocab.ARMY_TOOLTIP_SOLDIERS_FORMAT % sibling_sum))
			var header_at := -1
			var first_army_at := -1
			var descriptors: Array = h._hud._selectioncard._subject_row_descriptors()
			for k in range(descriptors.size()):
				var d: Dictionary = descriptors[k]
				if String(d["kind"]) == "header" and String(d["title"]) == HudArmyVocab.ARMIES_HEADER:
					header_at = k
				if String(d["kind"]) == "army" and first_army_at < 0:
					first_army_at = k
			h._assert_hud("army cycle: an Armies header counts the army rows (peoples) and the army rows follow it",
				header_at >= 0 and int(descriptors[header_at]["count"]) == army_rows.size() and first_army_at == header_at + 1)
			await _assert_long_army_name_keeps_count(h, own_army)
			await h._save("tile_panel_army_rows")
			_clear_long_army_row(h)
			await _assert_emptied_guard_row(h, own_army)
			# The sighted army stop: the HUD lights it, and it survives the next snapshot's replay.
			h._assert_hud("army cycle: the sighted army stop lights SUBJECT_ARMY with that army in the HUD",
				h._hud._selection._selected_subject == HudSelectionState.SUBJECT_ARMY \
				and int(h._hud._selection.army().get(HudArmyVocab.SIGHTED_UNIT_KEY, 0)) == ARMY_CYCLE_SIGHTED_UNIT)
			var payload: Dictionary = m.refresh_selection_payload()
			h._hud.reapply_selection(String(payload.get("kind", "none")), payload.get("data", {}))
			await h._settle()
			h._assert_hud("army cycle: the sighted army survives a refresh_selection_payload -> reapply_selection round trip",
				h._hud._selection._selected_subject == HudSelectionState.SUBJECT_ARMY \
				and m.selected_army_key == other_key)
	h._assert_hud("army cycle: ring order is band, own army, other people's army, battle, battle, herd, land (got %s)" % str(seen),
		seen == expected)
	await _assert_battle_stops(m, seen)
	m.handle_hex_click(CYCLE_TILE.x, CYCLE_TILE.y, MOUSE_BUTTON_LEFT)
	h._assert_hud("army cycle: the click after the land WRAPS to the band",
		_army_cycle_selected_identity(m) == expected[0])
	# THE GENERIC GUARD: every selectable row the panel lists is a stop the ring visits.
	var visited: Dictionary = {}
	for i in range(ring.size()):
		m.handle_hex_click(CYCLE_TILE.x, CYCLE_TILE.y, MOUSE_BUTTON_LEFT)
		visited[_army_cycle_selected_identity(m)] = true
	var unmapped: Array = []
	var unreached: Array = []
	for descriptor in h._hud._selectioncard._subject_row_descriptors():
		var kind := String(descriptor["kind"])
		if NON_SELECTABLE_ROW_KINDS.has(kind):
			continue
		if not ROW_KIND_TO_OCCUPANT.has(kind):
			unmapped.append(kind)
			continue
		var identity := _army_cycle_row_identity(descriptor)
		if not visited.has(identity):
			unreached.append(identity)
	h._assert_hud("army cycle: every selectable panel row kind is mapped to an occupant kind (UNMAPPED: %s)" % str(unmapped),
		unmapped.is_empty())
	h._assert_hud("army cycle: re-clicking visits every row the panel lists (UNREACHED: %s)" % str(unreached),
		unreached.is_empty() and visited.size() == ring.size())
	# The map's own-army stop lights the OWN ARMY ROW (SUBJECT_ARMY, side own), and stays lit across a snapshot.
	m.handle_hex_click(CYCLE_TILE.x, CYCLE_TILE.y, MOUSE_BUTTON_LEFT)   # from the band to the own army
	await h._settle()
	var own_payload: Dictionary = m.refresh_selection_payload()
	h._hud.reapply_selection(String(own_payload.get("kind", "none")), own_payload.get("data", {}))
	await h._settle()
	h._assert_hud("army cycle: the map's own-army stop lights SUBJECT_ARMY (side own) with its row lit, across a snapshot round trip",
		_army_cycle_selected_identity(m) == expected[1] and _own_army_lit(h))
	# A panel UNITS-row click re-anchors the ring: pick the own unit's row, re-click, land on the next member.
	var own_row: Dictionary = {}
	for row in h._hud._selectioncard.armies_here():
		if ArmyTree.occupant_key(row) == own_key:
			own_row = row
	h._hud._selectioncard._on_army_row_pressed(own_row)
	h._assert_hud("army cycle: a UNITS row click re-anchors the map on that army",
		m.selected_army_key == own_key)
	var row_payload: Dictionary = m.refresh_selection_payload()
	h._hud.reapply_selection(String(row_payload.get("kind", "none")), row_payload.get("data", {}))
	await h._settle()
	h._assert_hud("army cycle: the own army row click lights SUBJECT_ARMY (side own), its row lit, across a snapshot round trip",
		_own_army_lit(h))
	m.handle_hex_click(CYCLE_TILE.x, CYCLE_TILE.y, MOUSE_BUTTON_LEFT)
	h._assert_hud("army cycle: re-clicking after the own-unit row lands on the NEXT ring member",
		_army_cycle_selected_identity(m) == expected[2])
	# An army-only hex cycles army <-> land.
	m.handle_hex_click(ARMY_ONLY_TILE.x, ARMY_ONLY_TILE.y, MOUSE_BUTTON_LEFT)
	await h._settle()
	var first := _army_cycle_selected_identity(m)
	m.handle_hex_click(ARMY_ONLY_TILE.x, ARMY_ONLY_TILE.y, MOUSE_BUTTON_LEFT)
	await h._settle()
	var second := _army_cycle_selected_identity(m)
	m.handle_hex_click(ARMY_ONLY_TILE.x, ARMY_ONLY_TILE.y, MOUSE_BUTTON_LEFT)
	h._assert_hud("army cycle: a hex holding only a sighted army cycles army <-> land",
		first == "army:" + other_key and second == "land:" \
		and _army_cycle_selected_identity(m) == first)
	# A third own unit from ANOTHER branch pulls the common ancestor up to the people's box: "N units".
	h._hud.update_army(_army_cycle_units(true))
	m.set_army_units(_army_cycle_units(true))
	var wide_rows: Array = m._armies_on_tile(CYCLE_TILE.x, CYCLE_TILE.y)
	h._assert_hud("army cycle: a unit from another branch makes the row fall back to the root, read '3 units' (got %s)" % str(wide_rows[0]["name"]),
		wide_rows[0]["name"] == HudArmyVocab.OWN_ARMY_MANY_UNITS_FORMAT % 3 \
		and wide_rows[0]["id"] == ArmyFx.ROOT)
	h._hud.order_of_battle().close()
	m.tile_selected.disconnect(h._hud.show_tile_selection)
	m.unit_selected.disconnect(h._hud.show_unit_selection)
	m.herd_selected.disconnect(h._hud.show_herd_selection)
	m.army_selected.disconnect(h._hud.show_army_selection)
	m.land_selected.disconnect(h._hud.show_land_selection)
	m.battle_selected.disconnect(h._hud.show_battle_selection)
	h._hud.roster_occupant_selected.disconnect(m.select_occupant)
	m.queue_free()
	h._hud.battles().reset_world_state()
	FactionNames.reset()
	h._hud.update_army([])
	h._hud.update_sighted_armies([])
	await h.get_tree().process_frame

const Spine := preload("res://tools/ui_preview/compose_vocab.gd")
const BuildSheetFx := preload("res://tools/ui_preview/fixtures_build_sheet.gd")

## A compose sheet squeezed short of its content scrolls inside its card (`ComposeSheet`).
func _assert_sheet_scrolls_when_clamped(state: String) -> void:
	var sheet: ComposeSheet = h._hud._drawercompose._compose_sheet
	if sheet == null or not sheet.visible or sheet._panel == null:
		h._assert_hud("%s has an open compose sheet to squeeze" % state, false)
		return
	var roomy: float = sheet._card.size.y
	var room: float = sheet._panel.get_combined_minimum_size().y
	var restore: float = sheet._card.bottom_margin
	sheet._card.bottom_margin = maxf(
		sheet.size.y - sheet._card.global_position.y - room, restore)
	sheet.refit()
	await h._settle(false)
	var clamped: float = sheet._card.size.y
	var demanded: float = sheet._panel.get_combined_minimum_size().y
	var scrolling := sheet._scroll.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
	h._assert_hud("%s squeezed to %.0f: the card really is clamped short of its roomy height (%.0f, was %.0f)"
		% [state, room, clamped, roomy], clamped < roomy)
	h._assert_hud("%s squeezed to %.0f: a sheet that no longer fits turns its internal scroll ON"
		% [state, room], scrolling)
	h._assert_hud("%s squeezed to %.0f: …and the card still holds the panel it draws (%.0f demanded, %.0f card)"
		% [state, room, demanded, clamped], clamped >= demanded - Spine.COMPOSE_FIT_SLACK)
	sheet._card.bottom_margin = restore
	sheet.refit()
	await h._settle(false)

func run(harness) -> void:
	h = harness

	# State 3d — a populated hex: the Tile card + the Occupants roster split. Three
	# player bands (turns_of_food 15 / 7 / 2 → green / amber / red vitality dots, with
	# harvest / scout / idle activity glyphs) under Bands (3), and one stressed herd
	# (amber ecology dot) under Wildlife (1). Auto-selects the first band, so the
	# drawer shows its Rations and the Scout verb.
	h._show_tile(TileFx.occupied_tile_fixture())
	await h._settle()
	await h._save("occupants_band")
	await _assert_band_counts_never_clip(h)

	# State 3e — the same hex with the wildlife row selected: the drawer swaps to the
	# herd's Species / Biomass and the Hunt / Follow + policy verbs.
	h._show_herd(_occupied_herd_fixture())
	await h._settle()
	await h._save("occupants_herd")

	# State 3e-staffed — the SAME hex, with the bison actually being hunted: a standing hunt (4
	# workers assigned by Band Fen). The wildlife row's meta reads `4`, under the row's drawn hunt
	# mark — right-aligned exactly like the land row's own count. The drawer leads with
	# `Size: Big game`, the class that used to ride the row.
	var hunted_bands: Array = WorldFx.occupied_units_fixture()
	hunted_bands[0]["labor_assignments"] = [
		{"kind": "hunt", "workers": OCCUPANTS_HUNT_LOCAL_WORKERS, "fauna_id": "game_bison_02",
			"floor": 0.5, "target_x": 58, "target_y": 24},
	]
	h._hud._band_labor._player_bands = hunted_bands
	h._hud._band_labor._player_band = hunted_bands[0]
	h._show_herd(_occupied_herd_fixture())
	await h._settle()
	await h._save("occupants_herd_staffed")
	h._hud._band_labor._player_bands = []
	h._hud._band_labor._player_band = BandFx.band_fixture()

	# ---- ONE CARD, ONE LIST, ONE DRAWER (docs/plan_tile_panel_layout.md) ------------------------
	# The hex is now a single card: a pinned chip strip, one selectable list with the LAND as its
	# first row, and one height-capped drawer that whichever row is lit fills. These six states are
	# the layout's own frames — every other tile/herd/forage state above exercises the same builders
	# through it, which is why their framing changed with this arc.
	h._hud._band_labor._player_band = BandFx.forage_range_bands()[0]
	h._hud._band_labor._player_bands = []
	h._hud._compose.reset_forage_source()
	h._hud._compose.set_forage_band(-1)
	h._hud._compose.set_forage_max(3)

	# tile_panel_land — the LAND row lit: chips pinned above (In sight · Hospitable · Temperate ·
	# Fertile · Verdant Basin), the land row leading the list with the tile's forage glyph + biome
	# name, and the terrain rows + "Assign foragers" compose block in the drawer beneath.
	h._show_tile(BaseFx.food_tile_fixture())
	await h._settle()
	await h._save("tile_panel_land")

	# tile_panel_no_forage — the same layout on ground that offers nothing: the land row's meta
	# reads "No forage" and the drawer carries terrain rows with NO compose block.
	h._show_tile(_barren_tile_fixture())
	await h._settle()
	await h._save("tile_panel_no_forage")
	# **A MODULE-LESS LAND ROW WEARS NO SYMBOL — AND KEEPS ITS SLOT.** There was a neutral `◈` here; it
	# was never a site, it was the ABSENCE of one, drawn beside a meta that already reads `No forage`,
	# so the row stated "nothing here" twice and one of the two was a mark the player could not read.
	# What must NOT leave with it is the mark's WIDTH: an empty glyph still builds a `Label` at
	# `ROSTER_ROW_ICON_BOX`, so the biome name keeps its column instead of sliding a box left on ground
	# that offers nothing. A frame cannot hold either half — a row with no mark and a row whose name
	# starts one box further left are both perfectly ordinary-looking rows.
	var bare_land_mark := _land_row_icon_node()
	h._assert_hud("a module-less land row leads with NO symbol, not a neutral one",
		bare_land_mark is Label and (bare_land_mark as Label).text == "")
	h._assert_hud("…and the empty mark still HOLDS the column, at the mark box's own width",
		bare_land_mark != null \
			and bare_land_mark.size.x >= HudSelectionVocab.ROSTER_ROW_ICON_BOX)

	# tile_panel_ungathered — issue #464: a RICH stand on ground nobody gathers. Distinct from
	# `tile_panel_no_forage` in the only way that matters: there the ground truly carries nothing,
	# here it carries a full patch and a named basket the player can never touch. The card must state
	# `Grazing` and NOT `Foraging` — the plant stand is a verb that is unavailable, the pasture is a
	# fact about ground that feeds herds with no action at all.
	h._show_tile(_ungathered_tile_fixture())
	await h._settle()
	await h._save("tile_panel_ungathered")
	_assert_ungathered_stand_is_silent()

	# tile_panel_herd — a herd row lit: the land row is STILL in the list above it (the land never
	# leaves), and the hunt compose block fills the one drawer.
	h._hud._band_labor._player_band = BandFx.hunt_preview_local_band()
	h._hud._compose.reset_hunt_source()
	h._hud._compose.set_hunt_band(-1)
	h._show_herd(_occupied_herd_fixture())
	await h._settle()
	await h._save("tile_panel_herd")

	# tile_panel_crowded — THE state this arc exists for: 3 bands + 2 herds. Every row must be
	# visible, the drawer must CAP (scrolling internally on the selected band's allocation block),
	# and the whole card must fit the dock without the dock itself scrolling.
	# The player faction really IS these three bands here, and the first of them forages this very
	# hex — so the land row must report the hex's STAFFING (the count `5`, beside the row's forage
	# mark), not restate the module name the
	# drawer and the sheet header already carry (§20). Leaving `_player_bands` empty made the row
	# fall back to the module label and ellipsise it, which is the defect, not the fixture's intent.
	h._hud._band_labor._player_bands = _crowded_bands_fixture()
	h._show_tile(_crowded_tile_fixture())
	await h._settle()
	await h._save("tile_panel_crowded")
	# NO Band/City panel is injected here, so this is the legacy fallback path — it renders
	# `%AllocationPanel` with the band's zones stacked flat, and the band's verb row under them. The
	# row must be there exactly ONCE, with the four verbs in order: none offered strands the band, and
	# two would offer every order twice.
	h._assert_hud("the no-panel fallback shows ONE verb row — the four verbs, in order (%s)"
			% str(_verb_ids(h._hud.allocation_panel)),
		_verb_ids(h._hud.allocation_panel) == EXPECTED_VERB_IDS)

	# tile_panel_no_flash — THE FLASH-MECHANISM GUARD (docs/plan_hud_decomposition.md §2a). The
	# tile-inspector "flash" on every turn-advance was `_render_selection_panel` UNCONDITIONALLY
	# tearing down + recreating the card's chips / roster rows / drawer actions even on a same-tile
	# restate where only numbers moved. That teardown is a transient the static PNG harness cannot
	# capture, so this proves the MECHANISM instead: a same-tile restate with CHANGED NUMBERS, fed
	# through the REAL per-snapshot `reapply_selection("tile", …)` path, must PATCH the existing nodes
	# in place — SAME instances, values updated — never free + rebuild them; while a genuine identity
	# change (a band entering the hex) still DOES rebuild, so the diff cannot mask a real update.
	# Proven to FAIL against the pre-fix teardown code.
	h._hud.clear_selection()
	h._hud._band_labor._player_bands = []
	h._hud._band_labor._player_band = _no_flash_band_fixture(3, 0.90)
	h._hud._compose.reset_forage_source()
	h._hud._compose.set_forage_band(-1)
	h._show_tile(_no_flash_tile_fixture(0.01, 84.0))
	await h._settle()
	var flash_chip_ids = _child_instance_ids(h._hud.tile_chips)
	var flash_row_ids = _child_instance_ids(h._hud.subject_list)
	var flash_door_meta: String = DoorQ.meta_for(h._hud, HudFloraVocab.FORAGING_KEY)
	var flash_chip_before = _chip_text(h._hud.tile_chips, 1)          # the habitability chip
	var flash_summary_before := _forage_summary_text()
	# (the summary read above hovers the door; its deferred hover-clear lands a frame later and must not count)
	await h._settle()
	var flash_drawer = h._hud._drawer
	var flash_writes_before: int = flash_drawer.land_markup_writes()
	var flash_scroll_height_before: float = flash_drawer._subject_scroll.custom_minimum_size.y
	var flash_inline_before: bool = flash_drawer._marks_inline
	# A SECOND snapshot of the SAME tile with different numbers (habitability rating, patch biomass,
	# forage worker count + rate), replayed the way Main replays MapView's payload every turn.
	h._hud._band_labor._player_band = _no_flash_band_fixture(5, 1.40)
	h._hud.reapply_selection("tile", _no_flash_tile_fixture(0.06, 61.0))
	await h._settle()
	await h._save("tile_panel_no_flash")
	# The vanish-and-redraw on End Turn was the land markup written TWICE per restate (the three-column table, then
	# the inline re-render a frame later, a different height the drawer then re-fitted). One write at most, the shape
	# unchanged, and the drawer's height untouched.
	h._assert_hud("same-tile restate writes the land markup at most once (%d writes)"
			% (flash_drawer.land_markup_writes() - flash_writes_before),
		flash_drawer.land_markup_writes() - flash_writes_before <= 1)
	h._assert_hud("…keeps the mark shape it had (inline %s -> %s)" % [str(flash_inline_before), str(flash_drawer._marks_inline)],
		flash_drawer._marks_inline == flash_inline_before)
	h._assert_hud("…and never changes the drawer's height (%s -> %s)" % [str(flash_scroll_height_before),
			str(flash_drawer._subject_scroll.custom_minimum_size.y)],
		is_equal_approx(flash_drawer._subject_scroll.custom_minimum_size.y, flash_scroll_height_before))
	h._assert_hud("same-tile restate REUSES the chip nodes (no teardown)",
		_child_instance_ids(h._hud.tile_chips) == flash_chip_ids and not flash_chip_ids.is_empty())
	h._assert_hud("same-tile restate REUSES the roster-row nodes (no teardown)",
		_child_instance_ids(h._hud.subject_list) == flash_row_ids and not flash_row_ids.is_empty())
	h._assert_hud("same-tile restate keeps the Foraging door on the same source",
		flash_door_meta != "" and DoorQ.meta_for(h._hud, HudFloraVocab.FORAGING_KEY) == flash_door_meta)
	h._assert_hud("…and the reused chip's value updated to the new number (Hospitable → Harsh)",
		_chip_text(h._hud.tile_chips, 1) != flash_chip_before and _chip_text(h._hud.tile_chips, 1) != "")
	h._assert_hud("…and the reused drawer summary updated to the new worker count/rate",
		_forage_summary_text() != flash_summary_before and _forage_summary_text() != "")
	# The identity-change half: a band ENTERING the hex must rebuild the roster, so a masked-update
	# bug in the diff cannot survive here.
	var flash_tile_with_band := _no_flash_tile_fixture(0.06, 61.0)
	flash_tile_with_band["units"] = [_no_flash_band_fixture(5, 1.40)]
	h._hud.reapply_selection("tile", flash_tile_with_band)
	await h._settle()
	h._assert_hud("a band entering the hex REBUILDS the roster (membership changed)",
		_child_instance_ids(h._hud.subject_list) != flash_row_ids)
	# THE PATCH PATH'S ART⇄EMOJI FLIP (issue #439). A roster row's leading mark is a `TextureRect`
	# when its subject has bundled art and a glyph `Label` when it does not, and a row can cross that
	# line between restates — this land row does it by losing its food module, the way a tile does
	# when the module it offered stops being known. Writing `.text` to a `TextureRect` is a SILENT
	# no-op, so a patch that did not SWAP THE NODE would leave the site's grain sprite standing
	# beside a freshly-patched name. **No frame can hold this** — both renderings are an ordinary
	# row, and the stale one is stale only against a tile that is not in the same picture.
	var icon_flip_tile := _no_flash_tile_fixture(0.06, 61.0)
	icon_flip_tile["units"] = [_no_flash_band_fixture(5, 1.40)]
	h._hud.reapply_selection("tile", icon_flip_tile)
	await h._settle()
	var land_icon_before := _land_row_icon_class()
	# The SAME flip, one slot over (issue #249): the row's TRAILING activity mark is the drawn forage
	# sprite while the hex is a gathering site and an empty Label when it is not, and it is patched by
	# the same node-swapping rule. Captured here so both claims ride the one restate below.
	var land_mark_before := _land_row_mark_class()
	var icon_flip_row_ids := _child_instance_ids(h._hud.subject_list)
	# The SAME membership, one key different — so the roster patches rather than rebuilding, which
	# is the only path on which a stale mark can survive at all.
	var icon_flip_bare := _no_flash_tile_fixture(0.06, 61.0)
	icon_flip_bare["units"] = [_no_flash_band_fixture(5, 1.40)]
	icon_flip_bare.erase("food_module")
	h._hud.reapply_selection("tile", icon_flip_bare)
	await h._settle()
	h._assert_hud("precondition: the module-less restate PATCHED the roster rows, not rebuilt them",
		_child_instance_ids(h._hud.subject_list) == icon_flip_row_ids and not icon_flip_row_ids.is_empty())
	h._assert_hud("a land row carrying a food module leads with the site's bundled ART",
		land_icon_before == "TextureRect")
	h._assert_hud("…and losing the module SWAPS that node for the empty Label, never just its texture",
		_land_row_icon_class() == "Label")
	# The mark COLUMN, claimed where both kinds of row are on screen at once: the land row's mark is now
	# an empty Label and the band's is a stage sprite, and the two names must still start in the same
	# place. This is the assertion that would catch an empty mark collapsing to zero width.
	h._assert_hud("…and a marked band row and the module-less land row start their names in ONE column",
		is_equal_approx(_land_row_name_x(), _band_row_name_x()) and _land_row_name_x() > 0.0)
	h._assert_hud("a gathering hex's TRAILING staffing mark is the drawn forage art, not an emoji",
		land_mark_before == "TextureRect")
	# **THE TWO SLOTS ANSWER DIFFERENT QUESTIONS, and this one restate proves it.** The LEADING mark
	# is the SITE (gone with the module, asserted above); the TRAILING one is the STAFFING, and five
	# people are still gathering here, so it must NOT have moved. A trailing mark that followed the
	# module would be `row_icon` wearing a second name — the exact folding `_store_row_refs` says the
	# two slots must never do.
	h._assert_hud("…and it does NOT follow the module away: the crew is still on this hex",
		_land_row_mark_class() == "TextureRect")
	# **AND THE SWAP ITSELF IS CLAIMED ON THE BAND ROW, because that is where a live game crosses the
	# line.** A band whose crew goes IDLE flips its mark from `TextureRect` to glyph `Label` between
	# two restates — and writing `.text` to the old TextureRect is a SILENT no-op that would leave a
	# foraging sprig beside a band with nobody working. Same membership (one entity, one id), so the
	# roster patches rather than rebuilding, which is the only path the stale mark can survive on.
	#
	# ⛔ **`idle` IS THE ANCHOR BECAUSE IT CAN NEVER GAIN ART.** It is `·`, a tinted symbolic glyph,
	# which #249's rule leaves as text permanently — so this flip stays reachable for good. It was
	# written against `warrior` first and that assertion FAILED the moment `warrior.png` shipped,
	# which is the assertion working: an art-pending activity is a moving anchor, and every other
	# activity in the table is now drawn.
	h._assert_hud("precondition: a foraging band's activity mark is the drawn forage art",
		_band_row_mark_class() == "TextureRect")
	# It keeps the module ERASED, so the only key moving is the band's activity — and so the
	# module-less land row the ink claims below are made against is still the one on screen.
	var mark_flip_idle := _no_flash_tile_fixture(0.06, 61.0)
	var idle_band := _no_flash_band_fixture(5, 1.40)
	idle_band["activity"] = HudSelectionVocab.BAND_ACTIVITY_IDLE
	mark_flip_idle["units"] = [idle_band]
	mark_flip_idle.erase("food_module")
	h._hud.reapply_selection("tile", mark_flip_idle)
	await h._settle()
	h._assert_hud("precondition: the went-idle restate PATCHED the roster rows, not rebuilt them",
		_child_instance_ids(h._hud.subject_list) == icon_flip_row_ids and not icon_flip_row_ids.is_empty())
	h._assert_hud("…and a band whose activity has no art SWAPS that node for the glyph Label",
		_band_row_mark_class() == "Label")
	# **THE BAND ROW'S LEADING MARK IS ITS SETTLEMENT STAGE, and it owes the same swap.** The stage is
	# resolved sprite-first from `settlement_stage_id`, the order the map token draws in
	# (`BandMarkerRenderer._draw_band_token`), so a band on a bundled rung leads with the SAME art its
	# token does. The texture is compared, not just the node class: a `TextureRect` carrying some other
	# sprite is still a `TextureRect`, and the row led with no mark at all before this claim existed.
	h._assert_hud("a band row leads with its settlement stage's own ART, never a bare name",
		_band_row_icon_class() == "TextureRect"
			and _band_row_icon_texture() == StageSprites.for_stage(FLASH_GUARD_BAND_STAGE_ID))
	# A stage the client ships NO art for — `settlement_stage_config.json` is user-editable, so a game
	# can define rungs past the bundled three and those must keep rendering the server's emoji. Same
	# entity and same tile, so the roster PATCHES: a mark that only wrote `.text` to the standing
	# `TextureRect` would leave the tent beside a band that is no longer nomadic, silently.
	var stage_flip_tile := _no_flash_tile_fixture(0.06, 61.0)
	var modded_stage_band := _no_flash_band_fixture(5, 1.40)
	modded_stage_band["settlement_stage_id"] = MODDED_STAGE_ID
	modded_stage_band["settlement_stage_icon"] = MODDED_STAGE_ICON
	modded_stage_band["activity"] = HudSelectionVocab.BAND_ACTIVITY_IDLE
	stage_flip_tile["units"] = [modded_stage_band]
	stage_flip_tile.erase("food_module")
	h._hud.reapply_selection("tile", stage_flip_tile)
	await h._settle()
	h._assert_hud("precondition: the modded-stage restate PATCHED the roster rows, not rebuilt them",
		_child_instance_ids(h._hud.subject_list) == icon_flip_row_ids and not icon_flip_row_ids.is_empty())
	h._assert_hud("…a stage with no bundled art SWAPS that node for the server's own emoji",
		_band_row_icon_class() == "Label" and _band_row_icon_text() == MODDED_STAGE_ICON)
	# **THAT EMOJI WEARS THE ROW'S OWN INK — the UNLIT half.** A bare `Label` inherits nothing (this
	# client applies no `Theme`), so a glyph nobody colours renders at Godot's stock near-white:
	# brighter than the name beside it, and no longer tracking the row. The land row is the lit subject
	# here, so this band row is the dim one. (The claim used to ride the land row's `◈`; that mark is
	# gone — a module-less row wears no symbol — and the rule outlived it, because every emoji fallback
	# owes it. The band's config-defined stage is where one still renders.)
	var unlit_stage_ink := _band_row_glyph_ink_pair()
	h._assert_hud("an UNLIT band row's stage emoji dims with its name (INK_DIM), never stock white",
		unlit_stage_ink.size() == 2 and unlit_stage_ink[0] == unlit_stage_ink[1] \
			and unlit_stage_ink[1] == LookStyle.QUIET)
	# THE LIT half, and the half that can only be made on the PATCH path: lighting the band brightens
	# the row WITHOUT rebuilding it, so a glyph coloured only where it is BUILT would keep the ink it
	# was born with while the name beside it brightens. The precondition is what makes that a real
	# claim — the same nodes must survive the selection change, or a rebuild would launder the bug.
	var lit_stage_row_ids := _child_instance_ids(h._hud.subject_list)
	# The band is addressed through the fixture that placed it, never a repeated literal id.
	var icon_flip_band: Dictionary = icon_flip_bare["units"][0]
	h._hud._selectioncard.select_roster_occupant("unit", int(icon_flip_band.get("entity", -1)))
	await h._settle()
	h._assert_hud("precondition: lighting the band PATCHED the roster rows rather than rebuilding them",
		_child_instance_ids(h._hud.subject_list) == lit_stage_row_ids and not lit_stage_row_ids.is_empty())
	var lit_stage_ink := _band_row_glyph_ink_pair()
	h._assert_hud("…and the LIT one brightens with it (INK), through the patch path, not the build",
		lit_stage_ink.size() == 2 and lit_stage_ink[0] == lit_stage_ink[1] \
			and lit_stage_ink[1] == LookStyle.INK)
	await h._save("tile_panel_stage_glyph_lit")
	# …and back to ART, because the swap has to work in BOTH directions and only one of them is the
	# branch `_set_row_icon` takes first. `mark_flip_idle` is the same band on the bundled rung.
	h._hud.reapply_selection("tile", mark_flip_idle)
	await h._settle()
	h._assert_hud("…and a stage that has art again swaps back to the sprite, not a stale glyph",
		_band_row_icon_class() == "TextureRect"
			and _band_row_icon_texture() == StageSprites.for_stage(FLASH_GUARD_BAND_STAGE_ID))
	h._hud.clear_selection()
	h._hud._band_labor._player_band = {}

	# ---- PART 2: THE COMPOSE SHEET (docs/plan_tile_panel_layout.md §10-§17) ----------------------
	# The two ~270px compose blocks left the drawer for a floating sheet. The states above are now the
	# READ state (a standing summary + `Assign … ▸`, and the drawer is visibly shorter for it); these
	# are the WRITE state.

	# tile_panel_compose_build — the tile's build sheet open over the LAND, floating beside the
	# selection card. The MAP MUST STILL BE VISIBLE behind it, so unlike NarrativeForkPanel this sheet
	# draws NO scrim.
	h._hud._band_labor._player_band = BandFx.forage_range_bands()[0]
	h._hud._band_labor._player_bands = []
	h._show_tile(BaseFx.food_tile_fixture())
	var ladder_before := BuildSheetFx.stage(h)
	BuildSheetFx.open(h)
	await h._settle()
	h._assert_hud("the build sheet opens", h._hud.is_compose_sheet_open())
	await h._save("tile_panel_compose_build")
	await _assert_sheet_scrolls_when_clamped("the build sheet")

	# tile_panel_compose_herd — the herd's job for a band beyond its apron, with its party section.
	BuildSheetFx.restore(h, ladder_before)
	h._hud._band_labor._player_bands = [BandFx.hunt_distance_bands()[1]]   # only the FAR band
	h._hud._band_labor._player_band = h._hud._band_labor._player_bands[0]
	h._hud._compose.reset_hunt_source()
	h._hud._compose.set_hunt_band(-1)
	h._show_herd(HerdFx.hunt_distance_herd())
	h._job_herd(HerdFx.hunt_distance_herd())
	await h._settle()
	await h._save("tile_panel_compose_herd")

	# tile_panel_compose_gated — a LOCKED rung on the job's ladder: 🐄 Corral with no press, and why.
	h._hud.update_intensification([{"faction": 0, "knowledges": {"cultivation": 1.0, "herding": 1.0, "seed_selection": 0.0, "penning": 0.35}}])
	h._hud._jobs.close()
	h._hud._band_labor._player_bands = []
	h._hud._band_labor._player_band = BandFx.band_fixture()
	h._hud._compose.reset_hunt_source()
	h._hud._compose.set_hunt_band(-1)
	h._show_herd(HerdFx.corral_locked_herd_fixture())
	h._job_herd(HerdFx.corral_locked_herd_fixture())
	await h._settle()
	await h._save("tile_panel_compose_gated")

	# ---- BEHAVIOURAL ASSERTIONS (§17) -----------------------------------------------------------
	# A SNAPSHOT MUST NOT CLOSE THE HERD'S JOB, and one that swaps the herd must.
	h._assert_hud("precondition: the herd's job is open before the snapshot", h._hud.is_job_open())
	h._hud.reapply_selection("herd", HerdFx.corral_locked_herd_fixture())
	await h._settle()
	h._assert_hud("a snapshot re-render leaves the herd's job OPEN", h._hud.is_job_open())
	h._hud.reapply_selection("herd", HerdFx.raid_boar_herd())   # a DIFFERENT herd id
	await h._settle()
	h._assert_hud("a snapshot that swaps the herd closes its job", not h._hud.is_job_open())
	h._hud._band_labor._player_band = BandFx.forage_range_bands()[0]
	h._hud._jobs.close()
	h._show_tile(BaseFx.food_tile_fixture())
	ladder_before = BuildSheetFx.stage(h)
	BuildSheetFx.open(h)
	await h._settle()

	# (2) A SNAPSHOT MUST NOT CLOSE THE SHEET. `reapply_selection` runs every turn; closing on it
	# would make the sheet unusable under autoplay. Driven through the real per-snapshot path — the
	# same `reapply_selection("herd", …)` Main replays from MapView's payload — with the sheet open.
	h._assert_hud("precondition: the build sheet is open before the snapshot",
		h._hud.is_compose_sheet_open())
	h._hud.reapply_selection("tile", BaseFx.food_tile_fixture())
	await h._settle()
	h._assert_hud("a snapshot re-render leaves the compose sheet OPEN",
		h._hud.is_compose_sheet_open())
	# …and the SAME refresh DOES close it when the subject it is composing is gone. This half is what
	# proves the half above is not vacuous: the refresh really ran and chose to keep the sheet.
	h._hud.update_ladder_rungs([])
	h._hud.reapply_selection("tile", BaseFx.food_tile_fixture())
	await h._settle()
	h._assert_hud("a snapshot that drops the rung closes its sheet",
		not h._hud.is_compose_sheet_open())
	# Re-open for the targeting assertion below.
	BuildSheetFx.restore(h, ladder_before)
	ladder_before = BuildSheetFx.stage(h)
	BuildSheetFx.open(h)
	await h._settle()

	# (3) STARTING A TARGETING FLOW CLOSES THE SHEET — a floating sheet over the map while the player
	# is being asked to click a hex is a trap. Driven through the real Move-band entry point.
	h._hud._targeting.begin_move_band()
	await h._settle()
	h._assert_hud("starting move-band targeting closes the compose sheet",
		not h._hud.is_compose_sheet_open())

	# (1) ESC PRECEDENCE. The chain lives in `Main.escape_claimant`, driven here with the REAL HUD's
	# own `is_compose_sheet_open()` / `is_targeting_active()` rather than hardcoded booleans. It is
	# asserted with BOTH TRUE AT ONCE — targeting is still armed above and the player then opens the
	# sheet on top of it (the drawer stays clickable during targeting, so this is a state the client
	# really reaches). Both-true is the only configuration that can tell the ORDER apart: with the
	# sheet open alone, any ordering answers "compose_sheet".
	h._show_tile(BaseFx.food_tile_fixture())
	BuildSheetFx.open(h)
	h._hud._targeting.begin_move_band()
	BuildSheetFx.open(h)
	await h._settle()
	h._assert_hud("precondition: a sheet and targeting are BOTH active",
		h._hud.is_compose_sheet_open() and h._hud.is_targeting_active())
	h._assert_hud("ESC claims the sheet AHEAD of targeting (and never the pause menu)",
		h.MAIN_SCRIPT.escape_claimant(false, h._hud.is_compose_sheet_open(),
			h._hud.is_targeting_active(), h._hud.is_work_inspector_open(),
			h._hud.is_knowledge_detail_open())
			== h.MAIN_SCRIPT.ESC_COMPOSE_SHEET)
	h._hud.close_compose_sheet()
	await h._settle()
	h._assert_hud("…and with the sheet closed, ESC falls back through to targeting-cancel",
		h.MAIN_SCRIPT.escape_claimant(false, h._hud.is_compose_sheet_open(),
			h._hud.is_targeting_active(), h._hud.is_work_inspector_open(),
			h._hud.is_knowledge_detail_open())
			== h.MAIN_SCRIPT.ESC_TARGETING)
	h._hud.cancel_active_targeting()
	await h._settle()

	# (4) A WHEEL TICK OVER THE CATCHER MUST NOT DISMISS THE SHEET. The catcher is MOUSE_FILTER_STOP
	# across the whole viewport, so an idle scroll anywhere over the map lands on it — and this sheet
	# has NO SCRIM precisely because the player is still reading that map while composing. Dismissing
	# on a wheel tick would throw the composition away mid-read. Driven through the REAL handler by
	# emitting the catcher's own `gui_input`, and paired with the left-click half, which is what proves
	# the wheel half is not vacuous (i.e. that click-outside dismissal still works at all).
	h._show_tile(BaseFx.food_tile_fixture())
	BuildSheetFx.open(h)
	await h._settle()
	h._assert_hud("precondition: the sheet is open before the wheel tick",
		h._hud.is_compose_sheet_open())
	for wheel_button in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		h._hud._drawercompose._compose_sheet.gui_input.emit(_mouse_button_event(wheel_button))
	await h._settle()
	h._assert_hud("a wheel tick on the catcher leaves the compose sheet OPEN",
		h._hud.is_compose_sheet_open())
	# (5) A DISMISS NEEDS BOTH HALVES OF THE CLICK OUTSIDE THE CARD. It dismissed on the PRESS alone,
	# and the card's geometry settles asynchronously for at least two frames after a render — with two
	# boundary flips in `_place_card` that move it by hundreds of pixels — so a player pressing a
	# control could have the card move out from under the pointer between the frame they saw and the
	# frame they clicked, and their press threw the composition away. The four claims are a SET: the
	# positive alone passes on the old press-only handler, and any one negative alone passes on a
	# catcher that stopped dismissing at all.
	var sheet: ComposeSheet = h._hud._drawercompose._compose_sheet
	var on_the_card: Vector2 = sheet._card.position + sheet._card.size * 0.5
	var off_the_card := Vector2.ZERO
	sheet.gui_input.emit(_mouse_button_event(MOUSE_BUTTON_LEFT, true, off_the_card))
	await h._settle()
	h._assert_hud("a PRESS alone leaves the compose sheet OPEN — the card may still be moving under it",
		h._hud.is_compose_sheet_open())
	sheet.gui_input.emit(_mouse_button_event(MOUSE_BUTTON_LEFT, false, on_the_card))
	await h._settle()
	h._assert_hud("…and a press outside DRAGGED onto the card leaves it OPEN",
		h._hud.is_compose_sheet_open())
	# The release above cleared the latch, which is exactly the state a press that landed ON the card
	# leaves the catcher in — Godot routes the release to whichever control took the press.
	sheet.gui_input.emit(_mouse_button_event(MOUSE_BUTTON_LEFT, false, off_the_card))
	await h._settle()
	h._assert_hud("…and a release with no press of its own leaves it OPEN",
		h._hud.is_compose_sheet_open())
	sheet.gui_input.emit(_mouse_button_event(MOUSE_BUTTON_LEFT, true, off_the_card))
	sheet.gui_input.emit(_mouse_button_event(MOUSE_BUTTON_LEFT, false, off_the_card))
	await h._settle()
	h._assert_hud("a press AND release outside the card still CLOSES the compose sheet",
		not h._hud.is_compose_sheet_open())
	BuildSheetFx.restore(h, ladder_before)

	# tile_panel_standing — §14's own frame: the drawer's CLOSED read state on a source the player
	# already works. The summary reuses `SourceForecast.source_yield_readout` verbatim, so it wears the same three
	# parts a Band-panel Current-actions row does — the policy glyph + crew + rate, the ⚠ overdraw
	# flag (ecological) and the "· only N of M working" overstaff note (labor). This fixture crosses
	# the two deliberately: a Deplete patch that DOES overdraw, staffed 4 where only 2 are needed.
	h._hud._band_labor._player_bands = []
	h._hud._band_labor._player_band = _standing_forage_band_fixture()
	h._hud._compose.reset_forage_source()
	h._hud._compose.set_forage_band(-1)
	# The crew figure is workers PLUS the site's builders (`HudWorkVocab.site_crew`); this frame states the
	# standing crew alone, so no earlier chapter's dialled builders may ride on the patch.
	var prior_builders: int = CrewFx.staffed
	BandFx.without_builders(_standing_forage_band_fixture())
	h._show_tile(BaseFx.food_tile_fixture())
	await h._settle()
	await h._save("tile_panel_standing")
	CrewFx.staffed = prior_builders
	# The standing summary's facts now live on the Foraging ROW: the crew (and the over-take's `⚠`) as a
	# clause, every line of the summary on the row's hover -- crew count, rate, the overstaff note.
	var standing_text := String(h._hud.tile_detail.text)
	var standing_hover: String = DoorQ.hover_text(h._hud, HudFloraVocab.FORAGING_KEY)
	h._assert_hud("the Foraging row says the hex's crew in words, `taking too much`, and no warning mark for the over-take (%s)"
			% DoorQ.mark_cell_text(h._hud, HudFloraVocab.FORAGING_KEY),
		DoorQ.mark_text(h._hud, HudFloraVocab.FORAGING_KEY) == "4"
			and DoorQ.mark_cell_text(h._hud, HudFloraVocab.FORAGING_KEY).ends_with(HudSelectionVocab.WARN_WORD_TAKING_TOO_MUCH)
			and DoorQ.mark_state(h._hud, HudFloraVocab.FORAGING_KEY).get("crewed", false) == true
			and not DoorQ.row_markup(h._hud, HudFloraVocab.FORAGING_KEY).contains(SymbolSprites.WARN_GLYPH))
	DoorQ.assert_marks(h, "tile_panel_standing", [HudFloraVocab.FORAGING_KEY])
	h._assert_hud("…its hover opens with the summary: crew and rate (%s)" % standing_hover,
		standing_hover.split("\n")[0].contains("4 ") and standing_hover.split("\n")[0].contains("+2.74"))
	h._assert_hud("…and carries the overstaff note (only 2 of 4 bring anything home) and the overdraw tooltip (%s)" % standing_hover.replace("\n", " | "),
		standing_hover.contains("only 2 of 4 bring anything home") and standing_hover.split("\n").size() >= 3)

	# tile_panel_land_sticky — THE BEHAVIOURAL ASSERTION for the sticky land selection, driven
	# through the REAL client path, because the bug does not live where a hand-picked
	# `reapply_selection("tile", …)` would put it. MapView holds its OWN occupant selection, and
	# `refresh_selection_payload` answers `kind: "unit"` for as long as `selected_unit_id >= 0` — so on
	# an OCCUPIED hex the tile branch is never even reached. Hence: instance the real MapView, wire the
	# two signals Main wires, click the hex, click the LAND row, then ASK MAPVIEW what the next
	# snapshot's payload is and feed whatever it says into `reapply_selection`. Hardcoding "tile" here
	# would assert a path the bug cannot reach.
	var sticky_map: Node2D = h.MAP_VIEW_SCRIPT.new()
	# Data only — a visible map would render behind the HUD in this and every later frame.
	sticky_map.visible = false
	h.add_child(sticky_map)
	# FoW OFF, stated explicitly — this assertion DIES SILENTLY without it. `_fow_enabled` defaults
	# to `true` (it fails closed for the live client), which fog-gates every band and herd out of
	# `_tile_info_at` / `_units_on_tile` at source: the crowded hex reads "Unexplored / Unknown" and
	# both asserts below pass VACUOUSLY, with no occupant left to fail to stick to. The guard must
	# see the occupants it was written to guard.
	sticky_map.set_fow_enabled(false)
	sticky_map.display_snapshot(_sticky_map_snapshot())
	# Main's wiring, verbatim (Main._on_map_tile_selected / _on_map_unit_selected /
	# _on_hud_roster_occupant_selected).
	sticky_map.tile_selected.connect(h._hud.show_tile_selection)
	sticky_map.unit_selected.connect(h._hud.show_unit_selection)
	h._hud.roster_occupant_selected.connect(sticky_map.select_occupant)
	sticky_map.handle_hex_click(STICKY_TILE.x, STICKY_TILE.y, MOUSE_BUTTON_LEFT)  # lands on a band
	h._hud._selectioncard._on_land_row_selected()                                   # the player picks LAND
	# The next snapshot: Main asks MapView what is selected and replays it into the HUD.
	var sticky_payload: Dictionary = sticky_map.refresh_selection_payload()
	h._hud.reapply_selection(String(sticky_payload.get("kind", "none")), sticky_payload.get("data", {}))
	await h._settle()
	h._assert_hud("land row clears MapView's occupant selection (payload is not \"unit\")",
		String(sticky_payload.get("kind", "")) != "unit")
	h._assert_hud("land selection survives the next snapshot on a crowded hex",
		h._hud._selection._selected_subject == "land" and h._hud._selection._selected_unit.is_empty() and h._hud._selection._selected_herd.is_empty())
	await h._save("tile_panel_land_sticky")
	sticky_map.tile_selected.disconnect(h._hud.show_tile_selection)
	sticky_map.unit_selected.disconnect(h._hud.show_unit_selection)
	h._hud.roster_occupant_selected.disconnect(sticky_map.select_occupant)
	sticky_map.queue_free()
	await h.get_tree().process_frame

	# tile_panel_deselect_keeps_tile — THE BEHAVIOURAL ASSERTION for issue #405: clicking an EMPTY hex
	# while a herd is selected must leave that hex SELECTED, not selectionless. A PNG cannot carry this
	# claim — "no selection outline" and "an outline drawn under an overlay" look identical — so it is
	# asserted on state, through the real click path, the `tile_panel_land_sticky` idiom above: a real
	# MapView, Main's signal wiring, real `handle_hex_click` calls. `_handle_entity_selection`'s clear
	# branch only arms once an occupant is selected, so the first click (the herd) is what makes the
	# second click able to fail; asserting on the empty click alone would pass vacuously.
	var deselect_map: Node2D = h.MAP_VIEW_SCRIPT.new()
	deselect_map.visible = false   # data only — a visible map renders behind the HUD in every later frame
	h.add_child(deselect_map)
	# FoW OFF, stated explicitly (the harness rule): `_fow_enabled` fails closed to `true`, and a
	# fog-gated herd would never be selected by the first click, leaving nothing to deselect.
	deselect_map.set_fow_enabled(false)
	deselect_map.display_snapshot(_deselect_map_snapshot())
	# Main's wiring for this path, verbatim (Main._on_map_tile_selected / _on_map_herd_selected /
	# _on_map_selection_cleared).
	deselect_map.tile_selected.connect(h._hud.show_tile_selection)
	deselect_map.herd_selected.connect(h._hud.show_herd_selection)
	deselect_map.selection_cleared.connect(h._hud.clear_selection)
	deselect_map.handle_hex_click(DESELECT_HERD_TILE.x, DESELECT_HERD_TILE.y, MOUSE_BUTTON_LEFT)
	h._assert_hud("clicking a herd selects the herd AND its tile",
		deselect_map.selected_herd_id != "" and deselect_map.selected_tile == DESELECT_HERD_TILE)
	deselect_map.handle_hex_click(DESELECT_LAND_TILE.x, DESELECT_LAND_TILE.y, MOUSE_BUTTON_LEFT)
	var deselect_payload: Dictionary = deselect_map.refresh_selection_payload()
	await h._settle()
	h._assert_hud("deselecting a herd on an empty hex KEEPS that hex selected (#405)",
		deselect_map.selected_tile == DESELECT_LAND_TILE)
	h._assert_hud("deselecting a herd clears the OCCUPANT selection",
		deselect_map.selected_herd_id == "" and deselect_map.selected_unit_id == -1)
	h._assert_hud("the deselected hex falls back to its land card",
		String(deselect_payload.get("kind", "")) == "tile")
	await h._save("tile_panel_deselect_keeps_tile")
	deselect_map.tile_selected.disconnect(h._hud.show_tile_selection)
	deselect_map.herd_selected.disconnect(h._hud.show_herd_selection)
	deselect_map.selection_cleared.disconnect(h._hud.clear_selection)
	deselect_map.queue_free()
	await h.get_tree().process_frame

	# tile_panel_occupant_cycle — THE BEHAVIOURAL ASSERTION for issue #429: re-clicking a hex cycles
	# through ALL of its occupants, not just its bands. `_handle_entity_selection` used to take
	# `herds_here[0]` and only when the hex held no units at all, so a multi-herd hex always opened on
	# the same herd and a herd sharing a hex with ANY band was unreachable from the map at any number of
	# clicks. A PNG cannot carry that claim — the frames differ only in which name the card is showing —
	# so it is asserted on state through the real click path, the `tile_panel_land_sticky` idiom: a real
	# MapView, Main's signal wiring, real `handle_hex_click` calls.
	var cycle_map: Node2D = h.MAP_VIEW_SCRIPT.new()
	cycle_map.visible = false   # data only — a visible map renders behind the HUD in every later frame
	h.add_child(cycle_map)
	# FoW OFF, stated explicitly (the harness rule): `_fow_enabled` fails closed to `true` and
	# `_herds_on_tile` gates on `_is_tile_visible`, so a fogged hex presents a ZERO-occupant stack and
	# every assertion below would pass vacuously on a cycle with nothing in it.
	cycle_map.set_fow_enabled(false)
	cycle_map.display_snapshot(_cycle_map_snapshot())
	# Main's wiring, verbatim — INCLUDING the roster relay, because the HUD's fresh-hex auto-pick
	# re-enters `select_occupant` through it mid-click (tile_selected → show_tile_selection → render →
	# the auto-pick → roster_occupant_selected → here), rewriting `cycle_index` to the FIRST occupant.
	# Without this connection the harness would not exercise the re-entrancy the cycle has to survive.
	cycle_map.tile_selected.connect(h._hud.show_tile_selection)
	cycle_map.unit_selected.connect(h._hud.show_unit_selection)
	cycle_map.herd_selected.connect(h._hud.show_herd_selection)
	# The FOURTH map→HUD selection signal, and the one the land stop lives or dies on: without it the
	# land click reaches the HUD as nothing at all, the auto-pick sees two empty occupant dicts on a
	# hex it has no recorded choice for, and the first band is selected straight back.
	cycle_map.land_selected.connect(h._hud.show_land_selection)
	h._hud.roster_occupant_selected.connect(cycle_map.select_occupant)
	cycle_map.handle_hex_click(CYCLE_TILE.x, CYCLE_TILE.y, MOUSE_BUTTON_LEFT)
	h._assert_hud("click 1 of the occupant cycle lands on the band (bands still win the first click)",
		cycle_map.selected_unit_id == CYCLE_BAND_ENTITY and cycle_map.selected_herd_id == "")
	cycle_map.handle_hex_click(CYCLE_TILE.x, CYCLE_TILE.y, MOUSE_BUTTON_LEFT)
	h._assert_hud("click 2 advances PAST the band to the first herd (#429: unreachable before)",
		cycle_map.selected_herd_id == CYCLE_HERD_FIRST_ID and cycle_map.selected_unit_id == -1)
	cycle_map.handle_hex_click(CYCLE_TILE.x, CYCLE_TILE.y, MOUSE_BUTTON_LEFT)
	h._assert_hud("click 3 advances to the SECOND herd (a multi-herd hex is not stuck on herds[0])",
		cycle_map.selected_herd_id == CYCLE_HERD_SECOND_ID)
	# The cycled herd has to survive the next snapshot, which is where the HUD's sticky-choice guard
	# could undo it: Main asks MapView what is selected and replays whatever it answers.
	var cycle_payload: Dictionary = cycle_map.refresh_selection_payload()
	h._hud.reapply_selection(String(cycle_payload.get("kind", "none")), cycle_payload.get("data", {}))
	await h._settle()
	h._assert_hud("the cycled herd survives the next snapshot (the HUD auto-pick does not steal it back)",
		String(h._hud._selection._selected_herd.get("id", "")) == CYCLE_HERD_SECOND_ID)
	# Click 4 reaches the LAND — the cycle is everything the tile PANEL lists, not just the occupants,
	# and the land is its LAST stop so the first click on a fresh hex still opens on the top occupant.
	cycle_map.handle_hex_click(CYCLE_TILE.x, CYCLE_TILE.y, MOUSE_BUTTON_LEFT)
	await h._settle()
	h._assert_hud("click 4 advances past the last herd to the LAND (the cycle lists what the panel lists)",
		cycle_map.selected_unit_id == -1 and cycle_map.selected_herd_id == "" \
			and h._hud._selection._selected_subject == HudSelectionState.SUBJECT_LAND)
	# THE STICKY HALF. `_resolve_auto_selected_subject` auto-picks the first band whenever BOTH
	# occupant dicts are empty — which IS the land state — so a map-driven land pick that did not
	# record the choice tile would be undone by the very next snapshot, silently and invisibly. This
	# is the inverse of the herd case above, where a non-empty occupant dict suppresses the auto-pick
	# on its own. Same idiom: ask MapView what the next frame carries and replay whatever it answers.
	var cycle_land_payload: Dictionary = cycle_map.refresh_selection_payload()
	h._hud.reapply_selection(String(cycle_land_payload.get("kind", "none")), cycle_land_payload.get("data", {}))
	await h._settle()
	h._assert_hud("the cycled LAND survives the next snapshot (the HUD auto-pick does not steal the band back)",
		h._hud._selection._selected_subject == HudSelectionState.SUBJECT_LAND \
			and h._hud._selection._selected_unit.is_empty() and h._hud._selection._selected_herd.is_empty())
	await h._save("tile_panel_occupant_cycle")
	cycle_map.handle_hex_click(CYCLE_TILE.x, CYCLE_TILE.y, MOUSE_BUTTON_LEFT)
	h._assert_hud("click 5 WRAPS past the land to the top of the stack",
		cycle_map.selected_unit_id == CYCLE_BAND_ENTITY and cycle_map.selected_herd_id == "")
	# A PANEL roster-row click re-anchors the cycle: the next map click continues from THAT row, which
	# is what deriving the advance from the selected occupant's IDENTITY (rather than from the stored
	# index) buys. Picking the first herd from the list must make the next map click give the second.
	h._hud._selectioncard._on_roster_row_selected("herd", CYCLE_HERD_FIRST_ID)
	cycle_map.handle_hex_click(CYCLE_TILE.x, CYCLE_TILE.y, MOUSE_BUTTON_LEFT)
	h._assert_hud("a map re-click continues from the herd picked in the PANEL, not the stored index",
		cycle_map.selected_herd_id == CYCLE_HERD_SECOND_ID)
	cycle_map.tile_selected.disconnect(h._hud.show_tile_selection)
	cycle_map.unit_selected.disconnect(h._hud.show_unit_selection)
	cycle_map.herd_selected.disconnect(h._hud.show_herd_selection)
	cycle_map.land_selected.disconnect(h._hud.show_land_selection)
	h._hud.roster_occupant_selected.disconnect(cycle_map.select_occupant)
	cycle_map.queue_free()
	await h.get_tree().process_frame

	await _run_army_cycle()

	# The SMALLEST cycle with a land stop, and the one the change was asked for on: a hex with exactly
	# ONE animal and no band, where re-clicking has to TOGGLE herd ↔ land. It re-uses the deselect
	# fixture (one herd, no bands) because that is already that shape. No PNG — the frames it would
	# produce are the herd card and the land card, both already captured elsewhere; what is unproven
	# is the two-member cycle, which only state can carry. The roster relay is wired for the same
	# reason it is above: with no band on the hex the auto-pick reaches for the first HERD, so a land
	# stop that failed to record its choice tile would be pulled straight back to the animal.
	var toggle_map: Node2D = h.MAP_VIEW_SCRIPT.new()
	toggle_map.visible = false   # data only — a visible map renders behind the HUD in every later frame
	h.add_child(toggle_map)
	# FoW OFF, stated explicitly (the harness rule): `_fow_enabled` fails closed to `true`, and a
	# fog-gated herd leaves a ZERO-occupant hex whose cycle has no land stop to reach.
	toggle_map.set_fow_enabled(false)
	toggle_map.display_snapshot(_deselect_map_snapshot())
	toggle_map.tile_selected.connect(h._hud.show_tile_selection)
	toggle_map.herd_selected.connect(h._hud.show_herd_selection)
	toggle_map.land_selected.connect(h._hud.show_land_selection)
	h._hud.roster_occupant_selected.connect(toggle_map.select_occupant)
	toggle_map.handle_hex_click(DESELECT_HERD_TILE.x, DESELECT_HERD_TILE.y, MOUSE_BUTTON_LEFT)
	h._assert_hud("a lone herd still wins the FIRST click on its hex (land is the cycle's LAST stop)",
		toggle_map.selected_herd_id == DESELECT_HERD_ID)
	toggle_map.handle_hex_click(DESELECT_HERD_TILE.x, DESELECT_HERD_TILE.y, MOUSE_BUTTON_LEFT)
	await h._settle()
	h._assert_hud("re-clicking a ONE-animal hex toggles to the land",
		toggle_map.selected_herd_id == "" and toggle_map.selected_unit_id == -1 \
			and h._hud._selection._selected_subject == HudSelectionState.SUBJECT_LAND)
	toggle_map.handle_hex_click(DESELECT_HERD_TILE.x, DESELECT_HERD_TILE.y, MOUSE_BUTTON_LEFT)
	h._assert_hud("a third click toggles back to the animal (a two-member cycle wraps)",
		toggle_map.selected_herd_id == DESELECT_HERD_ID)
	toggle_map.tile_selected.disconnect(h._hud.show_tile_selection)
	toggle_map.herd_selected.disconnect(h._hud.show_herd_selection)
	toggle_map.land_selected.disconnect(h._hud.show_land_selection)
	h._hud.roster_occupant_selected.disconnect(toggle_map.select_occupant)
	toggle_map.queue_free()
	await h.get_tree().process_frame

	# tile_panel_unseen — a REMEMBERED hex. Chips + the land row render (geography is remembered
	# knowledge), the herd this fixture deliberately carries does NOT, and the drawer states that
	# the contents are unknown. An empty list would be a claim of emptiness we cannot back up.
	h._hud.clear_selection()
	h._show_tile(TileFx.sight_tile_fixture(TileFx.VIS_DISCOVERED))
	await h._settle()
	await h._save("tile_panel_unseen")

	# tile_panel_band — a PLAYER band lit while the dockable Band/City panel exists: its detail
	# renders there, so the drawer would otherwise be a blank gap. It must point at where the
	# detail went instead. (The panel is injected only for this frame and released after, so the
	# reserved edge does not follow the states below.)
	var tile_panel_band_panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(tile_panel_band_panel)
	# Fan the panel's reservation onto the HUD as Main does, and dock it RIGHT — docked left it
	# reserves the very edge the selection card lives on and covers the frame under test.
	# **The yield rule is CALLED, not assumed away.** A vertical dock always yields, so this is
	# behaviour-neutral at `SIDE_RIGHT`; it is routed through `Main`'s rule anyway so that re-docking
	# this panel horizontally some day cannot leave the harness fanning out by a rule the client
	# stopped using.
	# Both registries, through `Main`'s own publisher — the reserved strip and its complement, the
	# pixels an unyielded strip still covers (`Main.push_hud_strip`). Behaviour-neutral at `SIDE_RIGHT`
	# for the same reason the verdict is, and routed the same way so neither can go stale here.
	tile_panel_band_panel.reservation_changed.connect(func(edge: int, size: float):
		MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", edge, size,
			MAIN_SCRIPT.band_dock_overlays_hud(edge, size, h._hud, tile_panel_band_panel)))
	tile_panel_band_panel.set_dock(SIDE_RIGHT)
	# The panel's narrow shell shows ONE zone, and its prefs are a fresh profile (see the isolation
	# block in `_ready`), so it opens on `DEFAULT_TAB` = work. This frame is about where the band
	# DETAIL went, so ask for the band zone — the same rule `band_panel_preview` carries. It used to
	# come up on `band` only because a previous run had written that tab into the PLAYER's prefs file.
	tile_panel_band_panel.set_active_tab(BandCityPanel.ZONE_BAND)
	h._hud.set_band_city_panel(tile_panel_band_panel)
	# THREE player bands on this hex, and the faction default is the FIRST one — so "the band the
	# list has selected" and "the faction's default band" are DIFFERENT answers, which is the only
	# configuration in which the Move assertion below can fail (§18).
	var tile_panel_band_roster: Array = _crowded_bands_fixture()
	h._hud._band_labor._player_bands = tile_panel_band_roster
	h._hud._band_labor._player_band = tile_panel_band_roster[0]
	var tile_panel_band_subject: Dictionary = tile_panel_band_roster[0]
	tile_panel_band_subject["tile_info"] = _crowded_tile_fixture()
	h._hud.show_unit_selection(tile_panel_band_subject)
	# The player then picks the SECOND band, through the real subject-list selection path.
	h._hud._selectioncard.select_roster_occupant("unit", TILE_PANEL_MOVE_BAND_ENTITY)
	await h._settle()
	await h._save("tile_panel_band")

	# THE VERB ROW (§18, issue #529): the docked drawer offers the SAME four verbs the Band panel's
	# action bar does, in the same order.
	h._assert_hud("the player-band drawer's verb row carries the four verbs, in order (%s)"
			% str(_verb_ids(h._hud.allocation_panel)),
		_verb_ids(h._hud.allocation_panel) == EXPECTED_VERB_IDS)
	# THE MOVE ASSERTION. Driven through the row's REAL button — calling `_targeting.begin_move_band`
	# directly would assert the resolver, not the wiring — and the pending move must name the band
	# SELECTED IN THE LIST (302), never the faction default (`_player_band`, 301), which is what a naive
	# wiring resolves to on a crowded hex.
	var tile_panel_move_btn: Button = _verb_button(h._hud.allocation_panel, HudComposeVocab.VERB_MOVE)
	h._assert_hud("the player-band drawer offers Move", tile_panel_move_btn != null)
	if tile_panel_move_btn != null:
		tile_panel_move_btn.emit_signal("pressed")
	await h._settle()
	h._assert_hud("Move enters move-band targeting", h._hud.is_targeting_active())
	h._assert_hud("…targeting the band SELECTED IN THE LIST, not the faction default",
		int(h._hud._targeting._pending_move_band.get("entity", -1)) == TILE_PANEL_MOVE_BAND_ENTITY)
	h._hud.cancel_active_targeting()
	await h._settle()
	await _assert_greyed_verbs_say_why(tile_panel_band_panel, tile_panel_band_roster)
	h._hud.set_band_city_panel(null)
	h._hud.set_reserved_inset(&"band_panel", SIDE_RIGHT, 0.0)
	tile_panel_band_panel.queue_free()
	await h.get_tree().process_frame

	# (`tile_panel_feed_shown` is RETIRED with the command feed. It existed to prove the left dock's
	# TWO growing cards could share one height budget; there is one growing card there now.)

	# Restore the single-band compose context the states below assume.
	h._hud._band_labor._player_bands = []
	h._hud._band_labor._player_band = BandFx.band_fixture()
	h._hud._compose.reset_hunt_source()
	h._hud._compose.set_hunt_band(-1)
	h._hud._compose.set_hunt_floor(SourceForecast.FLOOR_FOOD_PEAK)
	h._hud._compose.reset_forage_source()
	h._hud._compose.set_forage_band(-1)

	# State 4 — targeting active: pressing "Move" on the band allocation panel enters
	# tile-targeting, raising the top-centre banner ("MOVE … click a destination tile").
	h._hud.show_unit_selection(BandFx.band_fixture())
	h._hud._targeting.begin_move_band()
	await h._settle()
	await h._save("targeting_banner")
	h._hud.cancel_active_targeting()

	# State 4-long-move (#732) — an armed Move over a hex PAST the band's ferry reach, on a band the
	# sim says would leave things behind: the banner states the sim's own forecast in amber. Judged as
	# a PAIR with a hex INSIDE the reach on the same band, where the banner must be the base prompt —
	# a banner that always warned passes the first half alone.
	var heavy_band := _long_move_band_fixture()
	h._hud.show_unit_selection(heavy_band)
	h._hud._targeting.begin_move_band(heavy_band)
	h._hud.notify_hex_hovered({"x": LONG_MOVE_NEAR_X, "y": int((heavy_band["pos"] as Array)[1])})
	await h._settle()
	h._assert_hud("a Move hovered INSIDE the ferry reach keeps the base prompt (%s)"
			% h._hud._targeting.banner_text(),
		not h._hud._targeting.banner_text().contains(LONG_MOVE_WARNING))
	h._hud.notify_hex_hovered({"x": LONG_MOVE_FAR_X, "y": int((heavy_band["pos"] as Array)[1])})
	await h._settle()
	h._assert_hud("a Move hovered PAST the ferry reach states what it leaves behind (%s)"
			% h._hud._targeting.banner_text(),
		h._hud._targeting.banner_text().contains(LONG_MOVE_WARNING))
	await h._save("targeting_banner_long_move")
	h._hud.notify_hex_hovered({})
	h._hud.cancel_active_targeting()

	# The old states 4a–4c — the pre-launch raid forecast hanging off the TARGETING BANNER — are
	# gone with the mechanism. They existed because the herd was only known at the targeting step; the
	# band-panel launch flow now picks the quarry FIRST, inside the compose sheet, so the forecast
	# lives in the form with the real party size and policy (band_panel_preview `band_panel_compose_hunt`).

	# ⛔ **RETIRED — STATES 5 AND 5a, THE MAP'S DOUBLE-CLICK QUICK-HUNT.** `quick_hunt_note` rendered
	# the shortcut's no-op note (*"with idle workers it assigns them to hunt; with none it posts a
	# command-feed note instead of silently no-opping"*), and its PNG-less companion pinned the axis
	# claim: **"the shortcut must not blank the improvement axis" (issue #442)** — *"`assign_labor`
	# deliberately does not carry the second axis, so between the double-click and the next snapshot the
	# OPTIMISTIC PENDING overlay is the only thing holding it — and an emit that lets it default to
	# `IMPROVEMENT_NONE` flashes a running pen off the work board for the whole turn."*
	#
	# The shortcut is gone: it fired on the gesture a player uses to INSPECT a herd and committed the
	# band's entire idle pool with no confirmation and no useful-crew cap. **The axis rule it pinned is
	# not gone and is not left untested** — it is a property of `Hud._emit_assign_labor`, whose kit and
	# improvement both ride `record_pending_assign`, and the herd compose sheet carries its own
	# `composed_improvement` through the same seam (`chapters/hunt.gd`'s compose states drive it).
	# `HudBandLaborState.improvement_for_hunt` keeps live callers there, which is why it survives the
	# shortcut that first needed it.
	#
	# `EXPECTED_CHECKPOINTS` came down by three with them — one frame and two assertions.

	# ---- LETHAL GROUND (issue #614) ------------------------------------------------------------
	# The model is live from the prologue (see the block above the fixtures); these are the states
	# that judge the chip it drives.
	h._hud.clear_selection()

	# tile_panel_lethal_cold — THE DEFECT'S FRAME, on ONE pill now: `Fair` beside
	# `⚠ Temperate · 3.7 °C` in DANGER, the band and the warning being two readings of one number.
	h._show_tile(_survivability_tile_fixture(LETHAL_COLD_TEMPERATURE))
	await h._settle()
	await h._save("tile_panel_lethal_cold")
	# **THE MERGE'S OWN CLAIM: THREE PILLS, NOT FOUR.** The strip diffs the SET of slots, so a
	# `survivability` key reappearing here is the fourth pill coming back, and no PNG can say the list
	# is what it is rather than merely looking similar.
	h._assert_hud("a lethally COLD hex warns on the CLIMATE chip — no fourth pill beside it",
		h._hud._selectioncard._tile_chip_slots == LETHAL_CHIP_SLOTS)
	h._assert_hud("…the face carries the ⚠ ahead of the band and the reading it is struck from",
		_chip_text(h._hud.tile_chips, LETHAL_CHIP_SLOTS.find("climate")) == LETHAL_COLD_CLIMATE_CHIP)
	h._assert_hud("…and the card draws no warning mark beside it, neither art nor glyph",
		not Q.has_symbol_art(h._hud.tile_chips.get_child(LETHAL_CHIP_SLOTS.find("climate")), SymbolSprites.KEY_WARN)
			and not Q.has_label_containing(h._hud.tile_chips.get_child(LETHAL_CHIP_SLOTS.find("climate")),
				SymbolSprites.WARN_GLYPH))
	h._assert_hud("…and it wears DANGER, the palette this chip once refused on principle",
		_chip_ink(h._hud.tile_chips, LETHAL_CHIP_SLOTS.find("climate")) == LookStyle.DANGER)
	h._assert_hud("…its hover names what happens to the people, and the rate it happens at",
		_chip_tooltip(h._hud.tile_chips, LETHAL_CHIP_SLOTS.find("climate")) == LETHAL_COLD_TOOLTIP)
	# **THE TWO CUT CLAUSES, ASSERTED ABSENT.** The old hover restated the degrees the face already
	# carries in order to derive a distance from the line, and added "regardless of food" on top — and
	# between them they buried the one thing the hover exists to say. Neither may creep back in a later
	# edit, and only a negative can say so.
	var lethal_cold_hover := _chip_tooltip(h._hud.tile_chips, LETHAL_CHIP_SLOTS.find("climate"))
	h._assert_hud("…and it no longer restates the degrees to derive a distance past the line",
		not lethal_cold_hover.contains(TOOLTIP_RETIRED_LINE_CLAUSE) \
			and not lethal_cold_hover.contains(TOOLTIP_RETIRED_FOOD_CLAUSE))

	# tile_panel_lethal_heat — the symmetric tail. Same tile, same model, the other side of ambient.
	h._show_tile(_survivability_tile_fixture(LETHAL_HEAT_TEMPERATURE))
	await h._settle()
	await h._save("tile_panel_lethal_heat")
	h._assert_hud("a lethally HOT hex warns on the same one chip, its own band on the face",
		h._hud._selectioncard._tile_chip_slots == LETHAL_CHIP_SLOTS \
			and _chip_text(h._hud.tile_chips, LETHAL_CHIP_SLOTS.find("climate"))
				== LETHAL_HEAT_CLIMATE_CHIP)
	h._assert_hud("…and its hover blames the HEAT, not the cold",
		_chip_tooltip(h._hud.tile_chips, LETHAL_CHIP_SLOTS.find("climate")) == LETHAL_HEAT_TOOLTIP)

	# tile_panel_lethal_near_line — **THE STATE THAT WOULD HAVE CAUGHT THE SHIPPED BUG.** A hex 0.02 °
	# inside the cold tail: the rate is a real 0.09 %, and printed at one decimal with a leading minus
	# it read `−0.0 %` — nothing happening, on ground the sim kills on. Every other state here sits
	# comfortably past the line, which is exactly why none of them caught it. The `<0.1%` bound has to
	# survive the move onto the climate chip, which is what this now also holds.
	h._show_tile(_survivability_tile_fixture(_near_line_cold_temperature()))
	await h._settle()
	await h._save("tile_panel_lethal_near_line")
	var near_line_hover := _chip_tooltip(h._hud.tile_chips, LETHAL_CHIP_SLOTS.find("climate"))
	h._assert_hud("a rate too small to print states the BOUND, not a rounded zero",
		near_line_hover == NEAR_LINE_COLD_TOOLTIP)
	h._assert_hud("…so the hover carries neither a `0.0%` nor a minus sign",
		not near_line_hover.contains(TOOLTIP_ROUNDED_ZERO) \
			and not near_line_hover.contains(TOOLTIP_MINUS_SIGN))
	h._assert_hud("…on a face reading the reported `⚠ Temperate · 6.0 °C`",
		_chip_text(h._hud.tile_chips, LETHAL_CHIP_SLOTS.find("climate")) == NEAR_LINE_COLD_CLIMATE_CHIP)

	# No frame: a capped hex renders a chip shaped exactly like the cold one, so only the hover can
	# testify. The hover no longer NAMES the cap — that clause was cut — but the number still has to
	# come out of it: 80 ° past the onset at 0.00175/° is 14.0 %, and 10.0 % is the cold ceiling holding.
	h._show_tile(_survivability_tile_fixture(CAPPED_COLD_TEMPERATURE))
	await h._settle()
	h._assert_hud("ground far past the line reports the model's CAPPED rate, not the raw deviation",
		_chip_tooltip(h._hud.tile_chips, LETHAL_CHIP_SLOTS.find("climate")) == CAPPED_COLD_TOOLTIP)
	h._assert_hud("…on a face that still names the band the sim's cut points put it in",
		_chip_text(h._hud.tile_chips, LETHAL_CHIP_SLOTS.find("climate")) == CAPPED_COLD_CLIMATE_CHIP)

	# tile_panel_survivable — THE ABSENCE, which no PNG can prove: the same hex inside the range keeps
	# the SAME chip set (the warning was never a slot) with the ⚠, the DANGER and the hover all gone.
	h._show_tile(_survivability_tile_fixture(SURVIVABLE_TEMPERATURE))
	await h._settle()
	await h._save("tile_panel_survivable")
	h._assert_hud("a hex INSIDE the survivable range raises no pill at all",
		h._hud._selectioncard._tile_chip_slots == SURVIVABLE_CHIP_SLOTS)
	h._assert_hud("…and the climate chip is still there carrying its temperature (the strip rendered)",
		_chip_text(h._hud.tile_chips, SURVIVABLE_CHIP_SLOTS.find("climate")) == SURVIVABLE_CLIMATE_CHIP)
	h._assert_hud("…in the NEUTRAL ink it wears whenever the ground is survivable",
		_chip_ink(h._hud.tile_chips, SURVIVABLE_CHIP_SLOTS.find("climate")) == LookStyle.QUIET)
	h._assert_hud("…and with no mortality hover on it, there being no mortality",
		_chip_tooltip(h._hud.tile_chips, SURVIVABLE_CHIP_SLOTS.find("climate")) == "")

	# **THE PATCH-IN-PLACE PATH, BOTH DIRECTIONS.** The chip SET is identical either side of the
	# survival line now, so a tile crossing it under a live snapshot takes the in-place update branch —
	# the strip only rebuilds when the slot LIST moves, and it no longer does. That makes a stale
	# stylebox or a stale tooltip a real hazard rather than a theoretical one: the node that was red
	# and hoverable a moment ago is the very node that must now be neutral and inert. Driven through
	# the REAL per-snapshot `reapply_selection` path, and the node identity is asserted so the check
	# cannot pass by way of a rebuild that hid the bug.
	var flip_chip_ids = _child_instance_ids(h._hud.tile_chips)
	h._hud.reapply_selection("tile", _survivability_tile_fixture(LETHAL_COLD_TEMPERATURE))
	await h._settle()
	h._assert_hud("survivable → lethal PATCHES the chip nodes (the slot list did not move)",
		_child_instance_ids(h._hud.tile_chips) == flip_chip_ids and not flip_chip_ids.is_empty())
	h._assert_hud("…and the patched chip took the ⚠, the DANGER ink and the hover",
		_chip_text(h._hud.tile_chips, LETHAL_CHIP_SLOTS.find("climate")) == LETHAL_COLD_CLIMATE_CHIP \
			and _chip_ink(h._hud.tile_chips, LETHAL_CHIP_SLOTS.find("climate")) == LookStyle.DANGER \
			and _chip_tooltip(h._hud.tile_chips, LETHAL_CHIP_SLOTS.find("climate"))
				== LETHAL_COLD_TOOLTIP)
	h._hud.reapply_selection("tile", _survivability_tile_fixture(SURVIVABLE_TEMPERATURE))
	await h._settle()
	h._assert_hud("lethal → survivable patches the SAME nodes back",
		_child_instance_ids(h._hud.tile_chips) == flip_chip_ids)
	h._assert_hud("…and the red and the hover BOTH come off, never a stale warning on safe ground",
		_chip_text(h._hud.tile_chips, SURVIVABLE_CHIP_SLOTS.find("climate")) == SURVIVABLE_CLIMATE_CHIP \
			and _chip_ink(h._hud.tile_chips, SURVIVABLE_CHIP_SLOTS.find("climate")) == LookStyle.QUIET \
			and _chip_tooltip(h._hud.tile_chips, SURVIVABLE_CHIP_SLOTS.find("climate")) == "")

	# **THE THREE-WAY BRANCH ITSELF, PNG-LESS.** The model stopped being one symmetric formula and
	# became two independent tails with their own onsets, and a chip can only ever exercise ONE branch
	# per frame — so a single-tail bug (a heat arm wired to the cold onset, a cold arm that never
	# fires, a survivable band that is not an interval) would leave every frame above looking correct.
	# Asked of `TileSurvivability` directly, at four temperatures chosen to pin the branch POINTS
	# rather than the middle of each arm: a hair either side of each onset.
	h._assert_hud("a hair BELOW the cold onset is lethal, and lethal COLD",
		TileSurvivability.is_lethal((TileSurvivability.survivable_min() - BRANCH_EPSILON)) \
			and TileSurvivability.is_cold((TileSurvivability.survivable_min() - BRANCH_EPSILON)))
	h._assert_hud("…the cold onset ITSELF is free — the survivable band includes its ends",
		not TileSurvivability.is_lethal(TileSurvivability.survivable_min()) \
			and not TileSurvivability.is_lethal(TileSurvivability.survivable_max()))
	h._assert_hud("…a tile BETWEEN the two onsets is not lethal at all",
		not TileSurvivability.is_lethal(BRANCH_BETWEEN_ONSETS))
	h._assert_hud("…a hair ABOVE the heat onset is lethal, and NOT cold",
		TileSurvivability.is_lethal((TileSurvivability.survivable_max() + BRANCH_EPSILON)) \
			and not TileSurvivability.is_cold((TileSurvivability.survivable_max() + BRANCH_EPSILON)))
	# **AND THE TWO TAILS ARE PRICED BY DIFFERENT SLOPES**, which is the half that catches a branch
	# taken correctly and then charged from the wrong tail's parameters. Equal distances past the two
	# onsets must NOT produce equal rates — under the retired symmetric model they always did.
	h._assert_hud("…and equal distances past the two onsets cost DIFFERENT rates (the slopes differ)",
		not is_equal_approx(
			TileSurvivability.death_rate(TileSurvivability.survivable_min() - BRANCH_ONSET_DISTANCE),
			TileSurvivability.death_rate(TileSurvivability.survivable_max() + BRANCH_ONSET_DISTANCE)))

	# tile_panel_lethal_bandless — **THE PATH THE MERGE COULD HAVE REINTRODUCED THE ORIGINAL DEFECT
	# DOWN.** The climate chip used to render only where the sim had published its band CUT POINTS;
	# that was a cosmetic gap while the warning was a pill of its own, and it becomes a SILENT one the
	# moment the warning lives on this chip. A sim that publishes the mortality model without the cut
	# points must therefore still get a warned chip — degrees alone, no band name. Nothing else about
	# the tile changes, so the frame is the cold state with its band label removed.
	TileClimate._bands_published = false
	h._show_tile(_survivability_tile_fixture(LETHAL_COLD_TEMPERATURE))
	await h._settle()
	await h._save("tile_panel_lethal_bandless")
	h._assert_hud("with NO published cut points, lethal ground still gets its chip",
		h._hud._selectioncard._tile_chip_slots == LETHAL_CHIP_SLOTS)
	h._assert_hud("…reading the degrees alone, warned, with no band name to give",
		_chip_text(h._hud.tile_chips, LETHAL_CHIP_SLOTS.find("climate")) == BANDLESS_LETHAL_CLIMATE_CHIP)
	h._assert_hud("…and carrying the same mortality hover it would have with the bands",
		_chip_tooltip(h._hud.tile_chips, LETHAL_CHIP_SLOTS.find("climate")) == LETHAL_COLD_TOOLTIP)
	# …while SURVIVABLE ground with no cut points still has nothing to say, so the chip stays away —
	# the half that keeps the fallback from becoming "always render something".
	h._show_tile(_survivability_tile_fixture(SURVIVABLE_TEMPERATURE))
	await h._settle()
	h._assert_hud("…but survivable ground with no cut points still renders NO climate chip",
		not h._hud._selectioncard._tile_chip_slots.has("climate"))
	# Restore the prologue's cut points: they are a per-run constant every later frame in the walk
	# renders its climate chip from.
	TileClimate.set_cut_points(h.CLIMATE_POLAR_MAX_TEMP, h.CLIMATE_BOREAL_MAX_TEMP,
		h.CLIMATE_TEMPERATE_MAX_TEMP)

	# **THE NEAREST-BAND READOUT, ASKED OF `_tile_info_at` DIRECTLY — PNG-LESS, because the value is a
	# NAME and a picture of a plausible-looking string proves nothing about which key it came from.**
	# `nearest_unit_label` is the only user-facing STRING the tile card composes out of a band, and it
	# degraded silently to the raw ECS entity (`Nearest band 1030792151041 is 3 tiles away`) the once
	# the two keys were read the wrong way round. It is the last block in the chapter and renders
	# nothing, so no frame before or after it moves.
	var nearest_map: Node2D = h.MAP_VIEW_SCRIPT.new()
	nearest_map.visible = false   # data only — a visible map renders behind the HUD in every later frame
	h.add_child(nearest_map)
	# FoW OFF, stated explicitly (the harness rule): `_fow_enabled` fails closed to `true`, and
	# `_nearest_unit_sample` skips every fog-hidden band at source — the probe hex would then have no
	# nearest band at all and every claim below would pass vacuously on an empty summary.
	nearest_map.set_fow_enabled(false)
	nearest_map.display_snapshot(_nearest_band_map_snapshot())
	var nearest_info: Dictionary = nearest_map._tile_info_at(
		NEAREST_BAND_PROBE_TILE.x, NEAREST_BAND_PROBE_TILE.y)
	# **`str()`, NOT `String()`** — the label is the value under test, and `String(…)` is a CONSTRUCTOR
	# that accepts only the string types, so it raises on the very int the regression puts there and
	# ABORTS the chapter instead of reporting a failure. `str()` converts anything, so the claim fails
	# by NAMING what it found.
	var nearest_label := str(nearest_info.get("nearest_unit_label", ""))
	# The precondition: the probe really did find that band. Without it the two claims below both pass
	# on the `""` an empty summary leaves behind.
	h._assert_hud("the probe hex has a nearest band, at the distance the fixture placed it",
		int(nearest_info.get("nearest_unit_distance", -1)) == NEAREST_BAND_PROBE_DISTANCE)
	h._assert_hud("…and the tile card reads that band's NAME, the one the sim published (got \"%s\")"
		% nearest_label, nearest_label == NEAREST_BAND_NAME)
	# THE NEGATIVE, and it is the whole point: the summary's `id` is the marker's `entity`, so a label
	# read from it renders the raw ECS bits as a band name. `nearest_unit_id` is asserted to BE that
	# entity in the same breath — the two keys are each other's control, and a claim about one alone
	# passes on a card that has stopped distinguishing them.
	h._assert_hud("…never the raw entity, which is what `nearest_unit_id` is for (got \"%s\")"
		% nearest_label,
		nearest_label != str(NEAREST_BAND_ENTITY) \
			and int(nearest_info.get("nearest_unit_id", -1)) == NEAREST_BAND_ENTITY)
	nearest_map.queue_free()
	await h.get_tree().process_frame


## A unit name far longer than the row: the name ends in an ellipsis, the soldier count stays whole inside the row's rect, and
## the hover reads the full name. The row sits in the live subject list, at the panel's own width.
const LONG_ARMY_NAME := "The Third Reed Brigade of the Great Riverfolk Confederacy Standing Guard"
const LONG_ARMY_SOLDIERS := 123
const LONG_ARMY_ROW_META := "long_army_row"

func _assert_long_army_name_keeps_count(h, own_army: Dictionary) -> void:
	# The card gives way to a stage screen, so the rows are measured with none showing.
	h._hud.stage().reset()
	# A hidden card is never laid out, and a job opened by an earlier state shuts it.
	h._open_detail_card()
	await h._settle()
	var list: VBoxContainer = h._hud._selectioncard._subject_list
	var row_data := own_army.duplicate()
	row_data["name"] = LONG_ARMY_NAME
	row_data["warriors"] = LONG_ARMY_SOLDIERS
	var button: Button = h._hud._selectioncard._build_army_row(row_data, false)
	button.set_meta(LONG_ARMY_ROW_META, true)
	list.add_child(button)
	await h._settle()
	var count_label: Label = null
	var name_label: Label = null
	for child in (button.get_child(0) as Control).get_children():
		if child is Label and (child as Label).text == LONG_ARMY_NAME:
			name_label = child
		elif child is Label and (child as Label).text == str(LONG_ARMY_SOLDIERS):
			count_label = child
	var rect := button.get_global_rect()
	h._assert_hud("army row: a long unit name leaves the soldier count visible and whole inside the row (count %s, row %s)"
		% [count_label.get_global_rect() if count_label != null else "none", rect],
		count_label != null and count_label.is_visible_in_tree() and count_label.text == str(LONG_ARMY_SOLDIERS)
		and rect.encloses(count_label.get_global_rect())
		and count_label.get_global_rect().size.x >= count_label.get_minimum_size().x - 0.5)
	h._assert_hud("army row: the long name is the part that is cut (ellipsis on the name, the full name on the hover)",
		name_label != null and name_label.text_overrun_behavior == TextServer.OVERRUN_TRIM_ELLIPSIS_FORCE
		and name_label.get_global_rect().end.x <= count_label.get_global_rect().position.x + 0.5
		and button.tooltip_text.begins_with(LONG_ARMY_NAME))

## An EMPTIED home guard (warriors 0, soldiers_want above 0) is still a unit: the tile panel lists it as its name and a count of 0,
## beside a manned unit's row, and its count stays visible. A unit with warriors 0 AND want 0 was never a guard and is not listed.
const EMPTIED_TILE := Vector2i(9, 9)
const MANNED_TILE := Vector2i(10, 9)
const EMPTIED_WANT := 10
const EMPTIED_ROW_META := "emptied_army_row"

func _assert_emptied_guard_row(h, own_army: Dictionary) -> void:
	var units: Array = ArmyFx.marching()
	var emptied: Dictionary = {}
	var manned: Dictionary = {}
	for unit in units:
		if int(unit["id"]) == ArmyFx.HOME:
			emptied = unit
		elif int(unit["id"]) == 4:
			manned = unit
	emptied["x"] = EMPTIED_TILE.x
	emptied["y"] = EMPTIED_TILE.y
	emptied["warriors"] = 0
	emptied["soldiers_want"] = EMPTIED_WANT
	manned["x"] = MANNED_TILE.x
	manned["y"] = MANNED_TILE.y
	var rows: Array = ArmyTree.armies_on_tile(units, [], EMPTIED_TILE.x, EMPTIED_TILE.y)
	var manned_rows: Array = ArmyTree.armies_on_tile(units, [], MANNED_TILE.x, MANNED_TILE.y)
	h._assert_hud("emptied guard: its hex lists ONE own army row, named for the unit, with 0 soldiers (%s)" % [rows.map(func(r): return "%s %d" % [r["name"], r["warriors"]])],
		rows.size() == 1 and String(rows[0]["name"]) == String(emptied["name"]) and int(rows[0]["warriors"]) == 0)
	h._assert_hud("emptied guard: the manned unit beside it still lists with its soldiers",
		manned_rows.size() == 1 and int(manned_rows[0]["warriors"]) == int(manned["warriors"]))
	emptied["soldiers_want"] = 0
	h._assert_hud("emptied guard: a unit with 0 soldiers AND 0 wanted is not listed",
		ArmyTree.armies_on_tile(units, [], EMPTIED_TILE.x, EMPTIED_TILE.y).is_empty())
	emptied["soldiers_want"] = EMPTIED_WANT
	# The card gives way to a stage screen, so the rows are measured with none showing.
	h._hud.stage().reset()
	await h._settle()
	var list: VBoxContainer = h._hud._selectioncard._subject_list
	var buttons: Array = []
	for row_data in [rows[0], manned_rows[0]]:
		var button: Button = h._hud._selectioncard._build_army_row(row_data.duplicate(true), false)
		button.set_meta(EMPTIED_ROW_META, true)
		list.add_child(button)
		buttons.append(button)
	await h._settle()
	var emptied_button: Button = buttons[0]
	var count_label: Label = null
	var name_label: Label = null
	for child in (emptied_button.get_child(0) as Control).get_children():
		if child is Label and (child as Label).text == String(emptied["name"]):
			name_label = child
		elif child is Label and (child as Label).text == "0":
			count_label = child
	h._assert_hud("emptied guard: its row reads the unit's name and a count of 0, the count visible inside the row",
		name_label != null and count_label != null and count_label.is_visible_in_tree()
		and emptied_button.get_global_rect().encloses(count_label.get_global_rect()))
	await h._save("tile_panel_army_row_emptied")
	for button in buttons:
		button.queue_free()
	await h.get_tree().process_frame

func _clear_long_army_row(h) -> void:
	for child in (h._hud._selectioncard._subject_list as VBoxContainer).get_children():
		if child.has_meta(LONG_ARMY_ROW_META):
			child.queue_free()


## A band's HEAD COUNT is a number and is never clipped: at a row too narrow for the name, the NAME
## is trimmed (hover = full name) while "11" keeps its whole width, and the counts stay flush right at
## one x. The LAND row, whose meta is the expendable half, still ellipsises its meta (negative control).
const COUNT_ROWS_HOST_META := "count_rows_host"
const COUNT_ROWS_NARROW_WIDTH := 190.0
const COUNT_ROWS_LONG_BAND := "Shepherd's Fold"
const COUNT_ROWS_PEOPLE := "Feyrun"
const COUNT_ROWS_BANDS := [[COUNT_ROWS_LONG_BAND, 801, 11], ["Reed Camp", 802, 10], ["Ash", 803, 8]]
const COUNT_ROWS_LAND_META_LABEL := "Savanna Grassland with a very long module label"
const COUNT_ROW_X_TOLERANCE := 0.5

func _assert_band_counts_never_clip(h) -> void:
	var card = h._hud._selectioncard
	var prior_name := FactionNames.name_of(0)
	FactionNames.update([{"faction": 0, "name": COUNT_ROWS_PEOPLE}])
	var host := VBoxContainer.new()
	host.set_meta(COUNT_ROWS_HOST_META, true)
	host.custom_minimum_size.x = COUNT_ROWS_NARROW_WIDTH
	host.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var buttons: Array = []
	for entry in COUNT_ROWS_BANDS:
		var unit := {"id": entry[0], "entity": entry[1], "faction": 0, "size": entry[2],
			"turns_of_food": 10.0, "activity": "idle"}
		var button: Button = card._build_band_row(unit)
		host.add_child(button)
		buttons.append(button)
	var tile := TileFx.occupied_tile_fixture()
	tile["food_module_label"] = COUNT_ROWS_LAND_META_LABEL
	var land_button: Button = card._build_land_row(tile)
	host.add_child(land_button)
	(card._subject_list as VBoxContainer).add_child(host)
	await h._settle()
	var counts_ok := true
	var xs: Array = []
	for i in range(buttons.size()):
		var meta := (buttons[i] as Button).get_meta("meta_label") as Label
		var font := meta.get_theme_font("font")
		var font_size := meta.get_theme_font_size("font_size")
		var need := font.get_string_size(meta.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		counts_ok = counts_ok and meta.text == str(COUNT_ROWS_BANDS[i][2]) and meta.size.x >= need - COUNT_ROW_X_TOLERANCE \
			and not meta.clip_text and (buttons[i] as Button).get_global_rect().encloses(meta.get_global_rect())
		xs.append(meta.get_global_rect().end.x)
	h._assert_hud("band rows: every head count (11 / 10 / 8) is whole -- not clipped -- inside its row (right edges %s)" % [xs], counts_ok)
	h._assert_hud("band rows: the counts are right-aligned to one x (%s)" % [xs],
		absf(xs[0] - xs[1]) <= COUNT_ROW_X_TOLERANCE and absf(xs[1] - xs[2]) <= COUNT_ROW_X_TOLERANCE)
	var long_row := buttons[0] as Button
	h._assert_hud("band rows: the long NAME carries the full `Band, People` name on the hover (%s)" % long_row.tooltip_text,
		long_row.tooltip_text.begins_with(HudFormat.band_with_people(COUNT_ROWS_BANDS[0][0], 0)))
	h._assert_hud("band rows: EVERY trimmed name's shaped text ends in an ellipsis (build path)", _all_trimmed_names_end_in_ellipsis(buttons))
	# Patch path: 9 -> 11 must keep the guarantee (the min width follows the text).
	var short_meta := (buttons[2] as Button).get_meta("meta_label") as Label
	var patched := {"id": COUNT_ROWS_BANDS[2][0], "entity": COUNT_ROWS_BANDS[2][1], "faction": 0, "size": 11,
		"turns_of_food": 10.0, "activity": "idle"}
	card._update_band_row(buttons[2], patched)
	await h._settle()
	h._assert_hud("band rows: the in-place patch of 8 -> 11 widens the count label to fit (%s)" % short_meta.size.x,
		short_meta.text == "11" and short_meta.size.x >= short_meta.get_minimum_size().x - COUNT_ROW_X_TOLERANCE
		and short_meta.get_minimum_size().x > 0.0)
	h._assert_hud("band rows: EVERY trimmed name's shaped text ends in an ellipsis (after the in-place patch)", _all_trimmed_names_end_in_ellipsis(buttons))
	var land_meta := land_button.get_meta("meta_label") as Label
	h._assert_hud("land row: its meta is still the elastic half (ellipsis, clipped) -- the count change did not flip it",
		land_meta.clip_text and land_meta.text_overrun_behavior == TextServer.OVERRUN_TRIM_ELLIPSIS_FORCE
		and land_meta.size_flags_horizontal == Control.SIZE_EXPAND_FILL)
	await h._save("tile_panel_band_counts_narrow")
	host.queue_free()
	await h.get_tree().process_frame
	if prior_name == "":
		FactionNames.reset()
	else:
		FactionNames.update([{"faction": 0, "name": prior_name}])

## True when every name that does not fit its label is SHAPED with ellipsis glyphs, by the label's own
## font, width and overrun mode. (Godot's plain `OVERRUN_TRIM_ELLIPSIS` silently drops the ellipsis at some
## narrow widths -- `Shephe` with no "..." -- which is why the roster uses the `_FORCE` mode.) At least one
## row must be trimmed, or the claim would pass vacuously.
func _all_trimmed_names_end_in_ellipsis(buttons: Array) -> bool:
	var trimmed := 0
	for button in buttons:
		var label := (button as Button).get_meta("name_label") as Label
		var line := TextLine.new()
		line.add_string(label.text, label.get_theme_font("font"), label.get_theme_font_size("font_size"))
		var natural := line.get_line_width()
		if natural <= label.size.x:
			continue
		trimmed += 1
		line.width = label.size.x
		line.text_overrun_behavior = label.text_overrun_behavior
		var server := TextServerManager.get_primary_interface()
		line.get_line_width()  # shapes lazily: force the fit to the width before the glyph count is read
		if server.shaped_text_get_ellipsis_glyph_count(line.get_rid()) <= 0:
			return false
	return trimmed > 0
