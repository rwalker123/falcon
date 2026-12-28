extends RefCounted

## The band drawer and the expedition panels.
##
## One chapter of the `ui_preview` state walk, run in the order `ui_preview.gd`'s `CHAPTERS`
## lists it. **The order is load-bearing** — states render into one long-lived `HudLayer`, so a
## chapter moved is a set of frames changed. See `.claude/rules/client/test-harnesses.md`.

## The checkpoints this chapter owes the walk — assertions made plus frames saved, as a FLOOR.
## See `ui_preview.gd`'s `CHAPTER_EXPECTED_CHECKPOINTS` for what it catches and why it lives here.
const EXPECTED_CHECKPOINTS := 186

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const ForageFx := preload("res://tools/ui_preview/fixtures_forage.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const WorldFx := preload("res://tools/ui_preview/fixtures_world.gd")
const Q := preload("res://tools/ui_preview/node_query.gd")
const Readout := preload("res://tools/ui_preview/readouts.gd")
## `Main`'s own reservation publisher, for the one state here that docks the Band/City panel — the
## `tile_panel` / `trade` convention, so a later re-dock cannot leave this harness fanning out by a
## rule the client stopped using.
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const BAND_PANEL_RESERVER := &"band_panel"

## The `ui_preview` harness node: the HUD under test, plus `_settle` / `_save` / `_assert_hud`.
var h

# The pen-keeping band's entity id — its own, so its Food disclosure key (`food:<entity>`) doesn't
# collide with the reference band's.
const PEN_KEEPER_BAND_ENTITY := 906

# ---- THE RIVAL PEOPLE ----------------------------------------------------------------------------
# Worldgen places every registered faction now, so a foreign band is a thing a live frame carries.
# `FactionRegistry` ids are POSITIONAL, so the first faction that is not the viewer's is id 1 —
# derived off `HudConst.PLAYER_FACTION_ID` rather than typed, the `chapters/turn_orb.gd` idiom.
const FOREIGN_FACTION_ID := HudConst.PLAYER_FACTION_ID + 1

# The rival band's own handles, deliberately DIFFERENT numbers: `entity` is the delta's row key and
# `band_id` the durable handle a command would name, and a fixture that made them equal could not
# tell a surface reading the wrong one apart from one reading the right one.
const FOREIGN_BAND_ENTITY := 977

const FOREIGN_BAND_ID := FOREIGN_BAND_ENTITY + BandFx.FIXTURE_BAND_ID_OFFSET

# The Position row's KEY, which is what `Readout.detail_excerpt` seeks — `detail_bbcode` splits a
# `Key: value` line into two colour spans, so the rendered source never carries the row contiguously
# and only the key is a stable needle.
const FOREIGN_POSITION_DETAIL_KEY := "Position"

# …and the coordinates that row must carry, spelled out rather than composed from the fixture's `pos`
# through the producer's own format: an expectation re-derived through the code under test can only
# agree with itself.
const FOREIGN_POSITION_VALUE := "(71, 18)"

## What `_pen_keeper_band_fixture`'s ledger must come out at, written down rather than recomputed:
## income 5.88 (forage 0.48 + the pen's 5.40) − the people's 1.15, and NOTHING for the animals. The
## fixture paid a third term of 1.74 until the pen's food bill was retired, so the number that would
## catch a regression is +2.99, and that is precisely why this is stated as an answer.
const PEN_KEEPER_EXPECTED_NET := 4.73

## Gathered · Hunted · Consumed. A FOURTH row on this band would be the animal-feed row coming back.
const PEN_KEEPER_BREAKDOWN_ROWS := 3

## Float slack for the ledger identity — the terms are wire floats summed once, so this is a
## comparison tolerance and not a rounding rule.
const LEDGER_EPSILON := 0.005

# The expedition drawer's `Move` face — the CONTROL that must survive when the founding button is
# withheld, so an absence claim cannot be satisfied by a panel that built nothing at all. Spelled
# here rather than shared with `tile_panel.gd`'s copy: a chapter owns the fixtures only it uses.
const EXPEDITION_MOVE_BUTTON_TEXT := "Move"

# The reference band (`BandFx.band_fixture()`, entity 904) disclosure keys — the `[url]` meta its Food /
# Morale rows carry, i.e. what `DetailFormat.breakdown_key` builds for it.
const BAND_DISCLOSURE_FOOD := "food:904"

const BAND_DISCLOSURE_MORALE := "morale:904"

const BAND_DISCLOSURE_GROWTH := "growth:904"

# The collapsed-growth band is `_concerning_food_band_fixture`'s entity (905), not 904.
const BAND_DISCLOSURE_GROWTH_COLLAPSED := "growth:905"

# ---- THE IN-FLIGHT DENIAL RAID (`docs/plan_denial_raid.md` §3) -----------------------------------
# The party size the frame renders, and the row of `HerdFx`'s denial table it therefore reads. Named
# so the expected sentence is composed from the SAME index the fixture is, rather than from a literal
# that would drift the first time the table is re-tuned.
const DENIAL_PARTY_SIZE := 5

## The species the shared world-herd list names, i.e. what the verdict must be phrased about.
const DENIAL_TARGET_QUARRY := "Red Deer"

## How long the sim's raid projection runs (`expeditionForecastHorizonTurns`) and a walk out to the
## quarry, for the driven `horizon`-verdict claims. They are deliberately DIFFERENT numbers, so a
## sentence that shifted by the wrong term — or by none — is a different string.
const DENIAL_HORIZON_TURNS := BandFx.FORECAST_HORIZON_TURNS
const DENIAL_HORIZON_OUTBOUND_TURNS := 7

## The two row KEYS a denial party must NOT render, each because the mission has no such thing: an
## ORDERS row — a floor it never chose — and a delivery it is not making.
const DENIAL_ABSENT_ORDERS_KEY := "Orders"

const DENIAL_ABSENT_DELIVERY_KEY := "Next delivery"

## …and the one it MUST, near-empty: the little the raid banks on the way home.
const DENIAL_CARRIED_DETAIL_KEY := "Carried"

## Find a Button by its face anywhere under `root` — the harness presses the REAL control the player
## presses, so an assertion covers the wiring and not just the handler it would have called.
## Drive a Food/Morale disclosure the way a CLICK does: emit `meta_clicked` on the live drawer label
## with the very `[url]` meta its own text carries, so the bound handler + anchor run exactly as they
## do in the game. Toggling: a second call on the same key dismisses the popover.
## The node named `node_name` under `root`, or null.
func _find_named(root: Node, node_name: StringName) -> Node:
	return root.find_child(String(node_name), true, false)

## Every node under (and including) `root` carrying `meta`.
## Does any Label / RichTextLabel under `root` carry `needle` in its text?
func _scroll_text_has(root: Node, needle: String) -> bool:
	if root is Label and (root as Label).text.contains(needle):
		return true
	if root is RichTextLabel and (root as RichTextLabel).get_parsed_text().contains(needle):
		return true
	for child in root.get_children():
		if _scroll_text_has(child, needle):
			return true
	return false

func _find_all_meta(root: Node, meta: StringName) -> Array:
	var found: Array = []
	if root.has_meta(meta):
		found.append(root)
	for child in root.get_children():
		found.append_array(_find_all_meta(child, meta))
	return found

func _click_disclosure(key: String) -> void:
	var meta := HudDisclosureVocab.BREAKDOWN_TOGGLE_META_PREFIX + key
	var label = _find_meta_label(h._hud, meta)
	if label == null:
		# **A CLICK THAT NEVER HAPPENED IS A FAILED PRECONDITION, NOT AN ADVISORY.** The states this
		# drives assert what the popover holds and what the drawer no longer does, and the second half
		# passes on a drawer that rendered no disclosure at all — so warning here left the block
		# claiming its result vacuously, with the frame quietly showing the un-clicked state.
		h._fail("no detail label offering '%s' — the disclosure was never rendered, so nothing was clicked" % meta)
		return
	label.meta_clicked.emit(meta)

func _find_meta_label(node: Node, meta: String) -> RichTextLabel:
	if node is RichTextLabel and (node as RichTextLabel).text.contains("[url=%s]" % meta):
		return node
	for child in node.get_children():
		var found := _find_meta_label(child, meta)
		if found != null:
			return found
	return null

## A NON-player band (faction 1) — **THE REDACTED ROW, AND IT IS AN ALLOW-LIST**
## (`.claude/rules/core_sim/factions.md` → "What a foreign band publishes"). A foreign band standing
## where the viewer can see publishes exactly six fields — `entity`, `band_id`, `faction`, `name`,
## `current_x`/`current_y`, `size` — and every other field of `PopulationCohortState` at its type
## DEFAULT. `id` and `pos` ride beside them because they are `MapView._rebuild_unit_markers`' own two
## stamps (the resolved tile, and `HudFormat.band_name`'s answer), which every HUD surface reads.
##
## ⛔ **IT CARRIES NO `settlement_stage_*` AND NO `activity`, and that is the fixture's whole point.**
## It stated a `⛺` and a `Nomadic band` tooltip until the wire was redacted, which staged a row no
## server can send — and a stage a rival's camp cannot publish is exactly the field Rule 1 is about:
## the client must render it as UNKNOWN rather than draw a settlement we have not surveyed. Adding a
## field back here re-stages that unreachable row; the sim's allow-list is the list.
func _foreign_band_fixture() -> Dictionary:
	return {
		"id": "Ashen Kin",
		"name": "Ashen Kin",
		"band_id": FOREIGN_BAND_ID,
		"size": 96,
		"entity": FOREIGN_BAND_ENTITY,
		"faction": FOREIGN_FACTION_ID,
		"pos": [71, 18],
		"current_x": 71,
		"current_y": 18,
		"tile_info": {
			"x": 71, "y": 18,
			"terrain_label": "Prairie Steppe",
			"visibility_state": "active",
		},
	}

## A band that KEEPS A CORRAL, and **the frame that proves keeping one costs the LARDER NOTHING.**
## Its one keeper works the penned Red Deer herd, so the sim pays the pen's managed yield (5.40) into
## the band's income — and there is no answering debit anywhere on the ledger, because the herd eats
## its fenced footprint's grass and the hay in the FODDER store, never the people's food. The ledger
## is therefore the same two terms an ordinary band's is: net = 5.88 − 1.15 = +4.73, with the pen a
## pure credit. It carried a third `pen_feed_upkeep` term of 1.74 until that field was retired.
func _pen_keeper_band_fixture() -> Dictionary:
	var band := BandFx.band_fixture()
	band["entity"] = PEN_KEEPER_BAND_ENTITY
	band["name"] = "Oakenshade"
	band["id"] = band["name"]
	band["turns_of_food"] = 22.0
	band["food_income"] = 5.88          # forage 0.48 + the pen's gross 5.40
	band["food_consumption"] = 1.15     # the PEOPLE's meals — the ONLY standing debit
	band["food_need"] = 1.15
	band["fodder_store"] = 12.4         # the band's HAY larder (Flora roster F3) — what feeds the pen
	band["labor_assignments"] = [
		{"kind": "forage", "workers": 5, "target_x": 71, "target_y": 18, "floor": 0.5, "actual_yield": 0.48, "sustainable_yield": 0.48, "workers_needed": 1},
		# A managed source: one keeper, take == sustainable (escapement); Corral is managed, so the
		# sim-answered `overdraws` is false → no ⚠ and no overstaff note.
		{"kind": "hunt", "workers": 1, "fauna_id": "game_deer_07", "floor": 0.5, "improvement": "corral", "target_x": 70, "target_y": 17, "actual_yield": 5.40, "sustainable_yield": 5.40, "workers_needed": 1, "overdraws": false},
		{"kind": "scout", "workers": 2},
	]
	return band

## The SAME pen, STARVING: its pasture and its hay together covered only 40% of what it demanded, so
## the herd is shrinking and its yield with it (gross down to 0.84). **The band's LARDER shows none of
## that as a debit** — the shortfall is borne by the animals, not by the people — so the only trace on
## this ledger is the income falling out from under it: net = 1.32 − 1.15 = +0.17, a band whose pen is
## dying while its own books still balance. That asymmetry is exactly why the alarm lives on the herd
## drawer (`herd_corral_starving`) and not here.
func _starving_pen_band_fixture() -> Dictionary:
	var band := _pen_keeper_band_fixture()
	band["turns_of_food"] = 3.0
	band["food_income"] = 1.32          # forage 0.48 + the shrunken pen's 0.84
	band["labor_assignments"] = [
		{"kind": "forage", "workers": 5, "target_x": 71, "target_y": 18, "floor": 0.5, "actual_yield": 0.48, "sustainable_yield": 0.48, "workers_needed": 1, "overdraws": false},
		# The drawer's standing summary comes from the SAME `SourceForecast.source_yield_readout` the
		# Band panel's rows use, so the two surfaces cannot state different products for one
		# assignment. (It carried a second, trade-goods clause until arc #527 retired that account.)
		{"kind": "hunt", "workers": 1, "fauna_id": "game_deer_07", "floor": 0.5, "improvement": "corral", "target_x": 70, "target_y": 17, "actual_yield": 0.84, "sustainable_yield": 0.84, "workers_needed": 1, "overdraws": false},
		{"kind": "scout", "workers": 2},
	]
	return band

## A CONCERNING food state: net-negative flow (income 0.30 < consumption 0.95 → net −0.65) and a
## low larder runway (4 days). Both trip `DetailFormat.food_is_concerning`, so the category breakdown auto-shows
## under a red net figure without any click.
## The band the growth model exists for: its income has collapsed and it is now eating short off a
## nearly-empty larder. All three factors are off neutral at once, which is what makes this the frame
## that proves the breakdown MULTIPLIES out to its headline (0.60 × 1.05 × 0.25 = 0.16 → "16% of
## normal", below `fertility.critical` → a RED row under a WARN caret).
##
## It is derived from the concerning-food band rather than being that band: a band four turns from
## empty is still eating FULL today, so a `hunger` below 1.0 there would be an incoherent fixture.
func _collapsed_growth_band_fixture() -> Dictionary:
	var band := _concerning_food_band_fixture()
	band["turns_of_food"] = 1.0
	band["stores"] = {"provisions": 0.6}
	band["fertility_hunger"] = 0.60    # ate 60% of what it wanted
	band["fertility_reserve"] = 1.05   # almost nothing banked
	band["fertility_trend"] = 0.25     # income gone — the shipped deficit floor
	return band

## A band whose fertility has NOT been projected — a rehydrated cohort, before the next tick. The
## sim publishes the all-zero not-projected sentinel (a computed `reserve` is ≥ 1 by construction, so
## a zero reserve cannot be a real reading), and the drawer must answer with NO Growth row rather
## than a fabricated 0%.
func _unprojected_growth_band_fixture() -> Dictionary:
	var fixture := BandFx.band_fixture()
	fixture["fertility_hunger"] = 0.0
	fixture["fertility_reserve"] = 0.0
	fixture["fertility_trend"] = 0.0
	return fixture

func _concerning_food_band_fixture() -> Dictionary:
	var band := BandFx.band_fixture()
	band["entity"] = 905
	band["name"] = "Nettlebrook"
	band["id"] = band["name"]
	band["turns_of_food"] = 4.0
	band["food_income"] = 0.30
	band["food_consumption"] = 0.95
	band["food_need"] = 0.95
	band["labor_assignments"] = [
		{"kind": "forage", "workers": 3, "target_x": 71, "target_y": 18, "actual_yield": 0.15, "sustainable_yield": 0.15, "overdraws": false},
		{"kind": "hunt", "workers": 2, "fauna_id": "game_deer_07", "floor": 0.5, "target_x": 70, "target_y": 17, "actual_yield": 0.15, "sustainable_yield": 0.20, "overdraws": false},
		{"kind": "scout", "workers": 2},
	]
	return band

## A launched DENIAL raid: a detached party following a migratory herd — a target herd + carried food
## (its own kills). The drawer renders the raid readout (target herd + carried food + phase + collapse
## verdict) + Recall/Move.
##
## **IT CARRIES A `band_id` AND ITS OWN `kit_id`, and both are what make its `Collapse:` row reachable.**
## A detached party is a band, so the collapse forecast is a QUERY asked about IT — and a party holding
## `HudConst.NO_BAND_ID` is one the asker correctly refuses to compose a question about, which renders
## the row's placeholder forever. The kit is the one it was outfitted with at launch, which is what the
## sim prices its whole life from.
func _denial_expedition_fixture() -> Dictionary:
	return BandFx.with_band_id({
		"id": "Raiders 1",
		"size": DENIAL_PARTY_SIZE,
		"entity": 7104,
		"faction": 0,
		"kit_id": BandFx.KIT_DEFAULT_HUNT,
		"pos": [67, 16],
		"turns_of_food": 3.0,
		# A rounding error against what it killed — the mission's own cost, stated rather than hidden.
		"stores": {"provisions": 2.0},
		"is_expedition": true,
		"expedition_mission": "deny",
		"expedition_phase": "hunting",
		"expedition_target_herd": "game_deer_07",
		"expedition_carry_cap": 16.0,
		"tile_info": {
			"x": 67, "y": 16,
			"terrain_label": "Prairie Steppe",
			"tags_text": "Fertile",
			"visibility_state": "active",
			"food_module": "",
			"food_module_label": "None",
		},
	})

## A well-fed band whose morale has collapsed on a harsh tile: food is not limited
## (∞) but morale 0.22 sits below the critical threshold, so the Morale row reads red.
func _low_morale_band_fixture() -> Dictionary:
	var fixture := BandFx.band_fixture()
	fixture["name"] = "Harrowmoor"
	fixture["id"] = fixture["name"]
	fixture["entity"] = 905
	fixture["turns_of_food"] = 999.0
	fixture["stores"] = {"provisions": 260.0}
	fixture["morale"] = 0.22
	# Falling morale driven by the harsh cavern terrain: the drawer shows
	# "Morale: 22% ▼ — harsh terrain (Karst Cavern Mouth)".
	fixture["morale_delta"] = -0.010
	fixture["morale_cause"] = 1  # Terrain
	# Civilization Wellbeing (docs/plan_civ_wellbeing.md): discontent drags Output to 56%
	# (< critical → red), and the four signed Layer-1 contributions (sum = morale_delta)
	# drive the itemized breakdown. People are relocating (last_emigrated > 0).
	fixture["output_multiplier"] = 0.56
	fixture["discontent_fraction"] = 0.44
	fixture["last_emigrated"] = 6
	fixture["morale_settling"] = 0.010   # +1.0%  settling (positive base growth)
	fixture["morale_terrain"] = -0.012   # −1.2%  harsh terrain
	fixture["morale_climate"] = -0.008   # −0.8%  harsh climate
	fixture["morale_unrest"] = 0.0       # below epsilon → row omitted
	# Its GROWTH, by contrast, is fine — fed, well-stocked, income covering the drain (1.0 × 1.50 ×
	# 1.0 = 150% of normal, so only the reserve row lists). That contrast is the point of having it
	# here: births are morale-INDEPENDENT in this model, so a miserable band on harsh ground must not
	# read as a band that has stopped breeding.
	fixture["fertility_hunger"] = 1.0
	fixture["fertility_reserve"] = 1.50
	fixture["fertility_trend"] = 1.0
	fixture["tile_info"] = {
		"x": 44, "y": 61,
		"terrain_label": "Karst Cavern Mouth",
		"tags_text": "Subsurface, Harsh",
		"visibility_state": "active",
		# Cavern habitability (~0.0825) lands in the Harsh band → amber Tile-card row.
		"habitability": 0.0825,
		# High-latitude cold ~-2° → "Polar" climate band (neutral Tile-card chip) — and, since #614,
		# the ⚠ and the DANGER tint ON that same chip: -2 °C is 2 ° past the 0 °C cold onset, 0.35 %/turn. That is NOT
		# incidental to this frame. The band is here BECAUSE the ground is punishing it (morale 22%,
		# `morale_climate` -0.8% "harsh climate"), so the temperature is load-bearing and the pill is
		# the missing half of the same story — the drawer says climate is dragging morale down, and
		# the chip strip now says the same climate is also killing people outright.
		"temperature": -2.0,
		"food_module": "",
		"food_module_label": "None",
	}
	return fixture

## Prior-snapshot band sizes so the "losing population" alert has a baseline to
## compare against (Band Ash drops 90 → 78 in the live fixture below).
func _band_alert_baseline() -> Array:
	return [
		{"faction": 0, "entity": 101, "size": 60, "turns_of_food": 12.0, "activity": "harvest", "current_x": 71, "current_y": 18},
		{"faction": 0, "entity": 102, "size": 90, "turns_of_food": 999.0, "activity": "hunt", "current_x": 40, "current_y": 22},
		{"faction": 0, "entity": 103, "size": 45, "turns_of_food": 999.0, "activity": "harvest", "current_x": 12, "current_y": 9},
	]

func _band_alert_fixture() -> Array:
	return [
		# Starving: 3 turns of food (< critical) → red alert.
		{"faction": 0, "entity": 101, "size": 60, "turns_of_food": 3.0, "activity": "harvest", "current_x": 71, "current_y": 18,
			"harvest": {"band_label": "Band Fen"}},
		# Losing population to relocation: size 90 → 78, well-fed (∞) but discontented and
		# 12 people emigrated last turn → amber alert "losing population — people leaving".
		{"faction": 0, "entity": 102, "size": 78, "turns_of_food": 999.0, "morale": 0.30, "morale_cause": 1, "last_emigrated": 12, "activity": "hunt", "current_x": 40, "current_y": 22,
			"harvest": {"band_label": "Band Ash"}},
		# Idle labor: quiet low-priority alert.
		{"faction": 0, "entity": 103, "size": 45, "turns_of_food": 999.0, "activity": "idle", "current_x": 12, "current_y": 9},
	]

const BOOKS_FIXTURE_KEPT := 5
const BOOKS_FIXTURE_ROOM := 3
const BOOKS_FIXTURE_GRANARIES := 2
const BOOKS_FIXTURE_ROUTES := 3
const BOOKS_FIXTURE_SHARE := 0.1
const BOOKS_FIXTURE_MISCOUNTED := 4.0

## Predators Phase 4 — a band UNDER an active raid, with the loss rows lit:
##   • `pack_closing` true + `packs_in_sight` 2 (the sim's per-cohort answers) → the Warrior card's crimson
##     "⚠ A pack is heading for camp — N on guard" alert. `_pack_sighted_band_fixture` is the same band with
##     `pack_closing` false → the amber "⚠ 2 packs in sight — N on guard".
##   • `food_spoiled` 0.45 (`PopulationCohortState.foodSpoiled`, food that rotted THIS turn, #706) → the
##     "Spoiled −0.45" row in the food ledger.
##   • `food_left_behind` 0.80 (`PopulationCohortState.foodLeftBehind`, food a long move dropped, #732)
##     → the "Left behind −0.80" row, lit beside Spoiled.
## Reuses entity 904, so `BAND_DISCLOSURE_FOOD` opens its ledger popover.
const PACKS_IN_SIGHT_FIXTURE := 2
const NEIGHBOUR_ENTITY := 9071

func _raided_band_fixture() -> Dictionary:
	var band := BandFx.band_fixture()
	band["packs_in_sight"] = PACKS_IN_SIGHT_FIXTURE
	band["pack_closing"] = true
	band["food_spoiled"] = 0.45
	band["food_left_behind"] = 0.80
	return band

func _pack_sighted_band_fixture() -> Dictionary:
	var band := _raided_band_fixture()
	band["pack_closing"] = false
	return band

func run(harness) -> void:
	h = harness

	# State 0-fresh-profile — THE SHIPPED DEFAULT DOCK LAYOUT, rendered on the path a real player
	# travels and nothing else: prefs section erased above, HUD freshly instantiated, and the first
	# real terrain legend arriving from MapView exactly as `Main._on_overlay_legend_changed` pushes
	# it. NOTHING may call `toggle_victory` before this point — that is the whole value of the state.
	# The right dock must be EMPTY of its reference card. This state is FIRST on purpose, so no later
	# state can leak into it. (The Terrain Types legend it also used to guard is retired — the map's
	# legend is the minimap picker's own popover now, and a popover has no dock-visibility default to
	# protect.)
	h._hud.update_victory_state(WorldFx.victory_state_fixture())
	await h._settle()
	await h._save("dock_fresh_profile_default")
	h._assert_hud("fresh profile: Victory panel is hidden",
		not h._hud.victory_panel.visible)

	# State 1 — a single band selected (GOOD state): the Occupants roster + the labor allocation panel.
	# Food + Morale are healthy, so BOTH summary rows read collapsed with a ▸ disclosure caret
	# (`Food ▸ …` / `Morale 82% ▸`) — click-to-expand, nothing auto-shown.
	h._hud.show_unit_selection(BandFx.band_fixture())
	await h._settle()
	await h._save("band")

	# State 1-foreign — a NON-player band selected. The drawer is the same `unit_summary_lines` host,
	# but almost none of it applies: food/fodder/upkeep/morale/growth and every breakdown are
	# player-only (someone else's band is not ours to read), there is no allocation panel, and the
	# identity rows (name, size) now live in the roster row above. So the check this state exists for:
	# does the drawer collapse to an empty card once `Unit`/`Size` are gone? It keeps **Position and
	# nothing else** — which is now the honest answer rather than a presentation choice, the wire
	# having stopped sending a rival's larder at all.
	h._hud.show_unit_selection(_foreign_band_fixture())
	await h._settle()
	await h._save("band_foreign")

	# State 1-forage-policy — the forage allocation row carries a policy tag like Hunt does. This band
	# forages on Deplete policy, which the sim gathers past the patch's regrowth: the sim-answered
	# `overdraws` flag is true, so the row reads `Forage (71, 18) [deplete] +0.62 /turn ⚠` (amber
	# over-forage flag). The default `band` state above shows the [sustain] tag with overdraws=false.
	var forage_policy_band := BandFx.band_fixture()
	forage_policy_band["labor_assignments"] = [
		{"kind": "forage", "workers": 6, "target_x": 71, "target_y": 18, "floor": 0.15, "actual_yield": 0.62, "sustainable_yield": 0.40, "overdraws": true},
		{"kind": "scout", "workers": 2},
	]
	h._hud.show_unit_selection(forage_policy_band)
	await h._settle()
	await h._save("forage_policy")

	# State 1-tribe-stage (#176) -- a band in a formed tribe wears the TRIBE's stage, not its own: the
	# band's own stage is a camp, the tribe's is a village, and the header + roster mark read
	# `Village · 3 bands`.
	var tribe_stage_band := BandFx.band_fixture()
	tribe_stage_band["tribe_settlement_stage_id"] = "village"
	tribe_stage_band["tribe_settlement_stage_icon"] = "🏘️"
	tribe_stage_band["tribe_settlement_stage_label"] = "Village"
	tribe_stage_band["tribe_name"] = "Sandreach tribe"
	tribe_stage_band["tribe_member_names"] = ["Ashfoot", "Fenmere", "Cairnholt"]
	h._hud.show_unit_selection(tribe_stage_band)
	await h._settle()
	await h._save("band_tribe_stage")
	var tribe_view := HudFormat.settlement_stage_view(tribe_stage_band)
	h._assert_hud("tribe band wears the tribe's stage with its member count (got '%s')" % tribe_view["label"],
		tribe_view["id"] == "village" and tribe_view["label"] == "Village · 3 bands")
	var lone_band := {"settlement_stage_id": "camp", "settlement_stage_label": "Camp",
		"tribe_settlement_stage_id": "", "tribe_member_names": []}
	var lone_view := HudFormat.settlement_stage_view(lone_band)
	h._assert_hud("a band in no tribe wears its own stage (got '%s')" % lone_view["label"],
		lone_view["id"] == "camp" and lone_view["label"] == "Camp")

	# State 1-food-a — GOOD food, breakdown OPEN. The breakdown renders in a POPOVER, never inline
	# (growing the row in place is what clipped the Band panel's fixed-height band zone), so the frame
	# shows the indented `Gathered · Hunted · Consumed` rows in a small card under the row. Driven through
	# the REAL path — `meta_clicked` on the live drawer label, the exact signal a click emits.
	h._hud.show_unit_selection(BandFx.band_fixture())
	await h._settle()
	_click_disclosure(BAND_DISCLOSURE_FOOD)
	await h._settle()
	await h._save("band_food_expanded")
	_click_disclosure(BAND_DISCLOSURE_FOOD)

	# State 1-morale-a — GOOD morale, breakdown OPEN (same disclosure, same popover): the morale
	# contribution rows.
	h._hud.show_unit_selection(BandFx.band_fixture())
	await h._settle()
	_click_disclosure(BAND_DISCLOSURE_MORALE)
	await h._settle()
	await h._save("band_morale_expanded")
	_click_disclosure(BAND_DISCLOSURE_MORALE)

	# State 1-growth-a — GOOD growth, breakdown OPEN. The band out-breeds its base rate (188% of
	# normal), so the row reads neutral ink and its disclosure names what is HELPING: `▲ ×1.50 storage
	# reserve` / `▲ ×1.25 storage growing`. `hunger` is neutral (the band ate) so its row is omitted
	# rather than listed as a no-op — and the multipliers read down to the headline: 1.50 × 1.25.
	h._hud.show_unit_selection(BandFx.band_fixture())
	await h._settle()
	_click_disclosure(BAND_DISCLOSURE_GROWTH)
	await h._settle()
	await h._save("band_growth_expanded")
	_click_disclosure(BAND_DISCLOSURE_GROWTH)

	# State 1-growth-b — COLLAPSED growth on the concerning band (23% of normal → red row, WARN
	# caret), breakdown OPEN. All three factors are off neutral, so this is the frame that proves the
	# rows multiply out to the headline: 0.60 × 1.50 × 0.25 = 0.23. It is the whole point of the
	# export — the player already had the larder and the Food line, not the attribution.
	h._hud.show_unit_selection(_collapsed_growth_band_fixture())
	await h._settle()
	_click_disclosure(BAND_DISCLOSURE_GROWTH_COLLAPSED)
	await h._settle()
	await h._save("band_growth_collapsed")
	_click_disclosure(BAND_DISCLOSURE_GROWTH_COLLAPSED)

	# State 1-growth-c — a REHYDRATED band: the sim publishes no fertility reading (the factors are
	# derived, not persisted), so there is NO Growth row and no caret at all. The regression this
	# guards is the tempting one — defaulting the factors to 0 and rendering "Growth: 0% of normal",
	# i.e. reading missing data as a total collapse of births.
	h._hud.show_unit_selection(_unprojected_growth_band_fixture())
	await h._settle()
	await h._save("band_growth_unprojected")

	# State 1-food-b — CONCERNING food (net negative + low runway): the Food line net reads red and
	# its caret wears WARN rather than SIGNAL — the breakdown no longer opens itself (a popover that
	# popped on a snapshot would be worse than the clipping it replaced), so the invitation to read it
	# has to be visible on the row.
	h._hud.show_unit_selection(_concerning_food_band_fixture())
	await h._settle()
	await h._save("band_food_concerning")

	# State 1-food-c — a band KEEPING A PEN (docs/plan_corral_managed_population.md), and the frame
	# that shows a pen costing the ledger NOTHING. The corral grosses 5.40 into income and the people
	# eat 1.15; there is no `🐄 Pen feed (animals)` row, because human food is not animal feed and the
	# pen draws on its own pasture and the hay store instead. Net = 5.88 − 1.15 = +4.73. Breakdown
	# popover open, so the ABSENCE of that row is visible rather than merely asserted.
	h._hud.show_unit_selection(_pen_keeper_band_fixture())
	await h._settle()
	_click_disclosure("food:%d" % PEN_KEEPER_BAND_ENTITY)
	await h._settle()
	await h._save("band_pen_keeper")
	# **THE LEDGER RECONCILES, AND IT NOW HAS THREE TERMS RATHER THAN FOUR.** A row that quietly
	# reappears — or a headline that stops equalling the rows beneath it — is invisible in a PNG, and
	# this is the fixture with a pen on it, so it is the one where a resurrected `🐄 Pen feed (animals)`
	# row would show. Both halves are claimed: the ARITHMETIC identity
	# `net == income − consumption − food_spoiled − food_miscounted − food_left_behind`, evaluated against the fixture's own numbers rather
	# than against a re-run of the code under test, and the ABSENCE of any animal-feed row from the
	# breakdown the popover above just drew.
	var pen_band := _pen_keeper_band_fixture()
	h._assert_hud("a pen-keeping band's food headline is income − eaten, with no third term",
		absf(DetailFormat.band_net_food(pen_band) - PEN_KEEPER_EXPECTED_NET) < LEDGER_EPSILON)
	var pen_breakdown: Array[String] = h._hud._disclosures.food_breakdown_lines(pen_band)
	var pen_feed_row_found := false
	for line in pen_breakdown:
		if String(line).contains(DetailFormat.CORRAL_GLYPH):
			pen_feed_row_found = true
	h._assert_hud("…and its breakdown itemizes NO animal-feed row — the pen bills the larder nothing",
		not pen_feed_row_found and pen_breakdown.size() == PEN_KEEPER_BREAKDOWN_ROWS)
	_click_disclosure("food:%d" % PEN_KEEPER_BAND_ENTITY)

	# State 1-food-d — the same pen, STARVING: the pen's pasture and hay covered only 40% of its demand,
	# so the herd wastes away and the band's INCOME falls with it — 5.88 down to 1.32. That collapsing
	# income is the ONLY trace the food ledger carries; the alarm itself lives on the herd drawer (see
	# `herd_corral_starving`), which is the readout that can say the animals are the ones going short.
	h._hud.show_unit_selection(_starving_pen_band_fixture())
	await h._settle()
	_click_disclosure("food:%d" % PEN_KEEPER_BAND_ENTITY)
	await h._settle()
	await h._save("band_pen_starving")
	_click_disclosure("food:%d" % PEN_KEEPER_BAND_ENTITY)

	# State 1b — an all-idle band: no assignments, every worker idle. The allocation panel
	# shows just the Scout + Warrior rows (both at 0) under the Working/Idle header.
	var idle_band := BandFx.band_fixture()
	idle_band["activity"] = "idle"
	idle_band["idle_workers"] = 16
	idle_band["labor_assignments"] = []
	h._hud.show_unit_selection(idle_band)
	await h._settle()
	await h._save("band_idle")

	# State 1p — optimistic pending feedback: a fresh forage assignment (6 workers to a new
	# tile) is in flight before the snapshot confirms. The panel shows an amber "· pending"
	# Forage row and the Idle count reflects it immediately (16 − [5+4+2+2+6=19] clamps to 0).
	# (Seeds the HUD-local pending map directly to mimic a just-issued assign_labor.)
	h._hud._band_labor._pending_labor = {
		904: {
			"turn": 0,
			"assign": {"forage:64,20": {"kind": "forage", "workers": 6, "x": 64, "y": 20, "herd_id": "", "floor": 0.5}},
		}
	}
	h._hud.show_unit_selection(BandFx.band_fixture())
	await h._settle()
	await h._save("band_pending")
	h._hud._band_labor._pending_labor = {}

	# State 1e — a scouting expedition selected in its awaiting-orders phase: the drawer shows the
	# dedicated expedition readout (Mission / Phase "Awaiting orders" / Party / Provisions) and the
	# Recall + Move panel with the amber awaiting callout, instead of the labor-allocation UI.
	h._hud.show_unit_selection(BandFx.expedition_fixture())
	await h._settle()
	await h._save("expedition_panel")

	# State 1f — the same expedition after Recall, now in its returning phase: the panel's button
	# reads "Returning" (disabled) instead of a grayed-out "Recall", and the awaiting callout is
	# gone. The drawer Phase row reads "Returning".
	var returning_expedition := BandFx.expedition_fixture()
	returning_expedition["expedition_phase"] = "returning"
	h._hud.show_unit_selection(returning_expedition)
	await h._settle()
	await h._save("expedition_returning")
	# The returning panel is still a PANEL, not an empty host: Move stays beside the disabled
	# "Returning" button, so a phase branch that silently built nothing is caught here.
	h._assert_hud("a returning party still gets its Move action",
		Q.find_button_by_text(h._hud.allocation_panel, EXPEDITION_MOVE_BUTTON_TEXT) != null)

	# State 1g — outfit party cap: a resident band with 16 idle workers but a server party cap of 8.
	# The "Send scouting expedition" Party stepper maxes at min(idle 16, cap 8) = 8 — dialed to 8, the
	# + is disabled, confirming the stepper clamps to the CAP, not to idle.
	var cap_band := BandFx.band_fixture()
	cap_band["idle_workers"] = 16
	cap_band["max_expedition_party_size"] = 8
	cap_band["labor_assignments"] = []   # all 16 working-age workers read idle
	h._hud._bandpanel._send_expedition_count = 8
	h._hud.show_unit_selection(cap_band)
	await h._settle()
	await h._save("expedition_outfit_cap")
	h._hud._bandpanel._send_expedition_count = 1   # reset so later states render a fresh party stepper

	# State 1j4 — **AN IN-FLIGHT DENIAL RAID** (`docs/plan_denial_raid.md` §3). Its drawer is judged on
	# what it does NOT say as much as on what it does: a denial party publishes no delivery ETA and has
	# no floor and no fill target, so no `Orders:` row and no `Next delivery` line may render, and the
	# collapse verdict is what it states instead.
	var deny_party := _denial_expedition_fixture()
	h._hud.show_unit_selection(deny_party)
	await h._settle()
	await h._save("expedition_denial_panel")
	var deny_text: String = h._hud.occupant_detail.text
	h._assert_hud("a denial party names its MISSION",
		deny_text.contains(HudExpeditionVocab.EXPEDITION_MISSION_LABELS[
			HudExpeditionVocab.EXPEDITION_MISSION_DENY]))
	# **THE VERDICT, COMPOSED FROM THE FIXTURE'S OWN ROW** — the party of `DENIAL_PARTY_SIZE` reads the
	# table's row for that size, so the expected sentence is stated from the harness's side and the two
	# arrive at one string from opposite ends.
	var party_low: int = HerdFx.DENIAL_COLLAPSE_LOW[DENIAL_PARTY_SIZE - 1]
	var party_high: int = HerdFx.DENIAL_COLLAPSE_HIGH[DENIAL_PARTY_SIZE - 1]
	var deny_verdict: String = SourceForecast.DENIAL_VERDICTS[
		SourceForecast.DENIAL_OUTCOME_PAST_RECOVERY]["line"] % DENIAL_TARGET_QUARRY
	# **AN IN-FLIGHT VERDICT QUOTES THE AT-THE-HERD SPAN, AND SAYS SO.** The launch sheet adds the
	# outbound walk and reads "…from launch"; this party has already left and its remaining walk is not
	# on the wire, so the drawer quotes the sim's own raiding turns UNSHIFTED under a clause that names
	# them. Neither surface leaves the span to be inferred — that was the defect.
	var party_turns: int = HerdFx.DENIAL_COLLAPSE_TURNS[DENIAL_PARTY_SIZE - 1]
	deny_verdict += SourceForecast.DENIAL_TURNS_LEAD_FORMAT % [
		SourceForecast.DENIAL_TURNS_ONE_FORMAT % party_turns,
		SourceForecast.DENIAL_SPAN_OF_RAIDING]
	deny_verdict += SourceForecast.DENIAL_SPREAD_RANGE_FORMAT % [party_low, party_high]
	h._assert_hud("…and states the COLLAPSE VERDICT over its RAIDING turns, expectation first — \"%s\""
			% deny_verdict,
		deny_text.contains(deny_verdict))
	# …and the launch-clock wording is nowhere on it: a party already out must not be told its collapse
	# band starts when it leaves. Asserted as the pairing negative to the claim above, since a clause
	# builder that emitted neither span would satisfy that one alone only by accident.
	h._assert_hud("…and never the FROM-LAUNCH span, which is the launch sheet's",
		not deny_text.contains(SourceForecast.DENIAL_SPAN_FROM_LAUNCH))
	# **NO ORDERS ROW AND NO DELIVERY ETA, and that is the mission's specification.** It HAS no such
	# order; rendering the row would put a lever on screen the command grammar cannot express.
	h._assert_hud("…and renders NO orders row (no floor) and NO delivery ETA",
		not deny_text.contains(DENIAL_ABSENT_ORDERS_KEY)
			and not deny_text.contains(DENIAL_ABSENT_DELIVERY_KEY))
	# It still states what it hauled home, which reads near-empty — the mission's own cost, and the
	# row a suppression would have hidden.
	h._assert_hud("…while still stating the little it carries",
		deny_text.contains(DENIAL_CARRIED_DETAIL_KEY))

	# **THE PNG-LESS HALF: the verdict's structure, driven directly.** None of these three can be seen
	# in a frame — each is about a sentence the fixtures above never produce — and each fails on a
	# DIFFERENT mutation.
	#
	# (a) A `repelled` outcome carrying a full turn band still quotes NO number. The party never gets
	# there, so a turn count would be a promise the sim did not make.
	var repelled := {
		"available": true, "outcome": SourceForecast.DENIAL_OUTCOME_REPELLED,
		"turns": 4, "low": 3, "high": 5, "animals": 0, "food": 0.0, "wasted": 0.0,
	}
	h._assert_hud("a repelled verdict names the PARTY's problem and quotes no turn count",
		SourceForecast.denial_verdict_text(repelled, DENIAL_TARGET_QUARRY)
			== SourceForecast.DENIAL_VERDICTS[
				SourceForecast.DENIAL_OUTCOME_REPELLED]["line"] % DENIAL_TARGET_QUARRY)
	# (b) **A BLANK TURN COUNT NEVER RENDERS WITHOUT ITS OUTCOME.** A `past_recovery` row the
	# projection bounded on neither end still names the outcome and simply appends no clause — the
	# whole reason the outcome LEADS the sentence and the number is a clause on it.
	var unbounded := {
		"available": true, "outcome": SourceForecast.DENIAL_OUTCOME_PAST_RECOVERY,
		"turns": 0, "low": 0, "high": 0, "animals": 0, "food": 0.0, "wasted": 0.0,
	}
	h._assert_hud("a collapse the forecast cannot bound still names its outcome, with no bare number",
		SourceForecast.denial_verdict_text(unbounded, DENIAL_TARGET_QUARRY)
			== SourceForecast.DENIAL_VERDICTS[
				SourceForecast.DENIAL_OUTCOME_PAST_RECOVERY]["line"] % DENIAL_TARGET_QUARRY)
	# (c) The two degenerate bands the range must collapse: low == high reads as ONE number, and a
	# positive low beside a `0` high reads "on a good run" rather than promising the good draw.
	h._assert_hud("a degenerate band reads one number, and an unbounded expectation falls to the good run",
		SourceForecast.denial_turns_phrase({"low": 4, "high": 4, "turns": 4})
				== SourceForecast.DENIAL_TURNS_ONE_FORMAT % 4
			and SourceForecast.denial_turns_phrase({"low": 3, "high": 0, "turns": 0})
				== SourceForecast.DENIAL_TURNS_ONE_FORMAT % 3)
	# (d) **THE HORIZON VERDICT SAYS HOW LONG THE FORECAST IS, IN ITS OWN SPAN.** "Still standing when
	# the forecast runs out" names a clock the player cannot see — the same hedge the hunt sheet's
	# "away many turns" was — so where the cohort carries the lever the sentence quotes it. Two
	# spans, one lever, asserted by EQUALITY against sentences spelled out HERE: the in-flight drawer
	# has no band and so states the RAIDING turns unshifted, while a launch sheet adds the outbound
	# walk and says "from launch". The pair is the claim — a builder that ignored `travel` satisfies
	# the first alone, and one that always shifted satisfies the second alone.
	var horizon_in_flight := {
		"available": true, "outcome": SourceForecast.DENIAL_OUTCOME_HORIZON,
		"turns": 0, "low": 0, "high": 0, "animals": 0, "food": 0.0, "wasted": 0.0,
		SourceForecast.DENIAL_TRAVEL_KEY: SourceForecast.DENIAL_TRAVEL_UNKNOWN,
		SourceForecast.DENIAL_HORIZON_TURNS_KEY: DENIAL_HORIZON_TURNS,
	}
	var horizon_from_launch := horizon_in_flight.duplicate()
	horizon_from_launch[SourceForecast.DENIAL_TRAVEL_KEY] = DENIAL_HORIZON_OUTBOUND_TURNS
	h._assert_hud("a horizon verdict states the forecast's LENGTH, in the span it is quoting",
		SourceForecast.denial_verdict_text(horizon_in_flight, DENIAL_TARGET_QUARRY)
				== "%s is still standing after %d turns of raiding" % [
					DENIAL_TARGET_QUARRY, DENIAL_HORIZON_TURNS]
			and SourceForecast.denial_verdict_text(horizon_from_launch, DENIAL_TARGET_QUARRY)
				== "%s is still standing after about %d turns from launch" % [
					DENIAL_TARGET_QUARRY, DENIAL_HORIZON_TURNS + DENIAL_HORIZON_OUTBOUND_TURNS])
	# …and with no lever on the wire it keeps the hedge rather than quoting a zero — the one reading
	# worse than "when the forecast runs out".
	var horizon_no_lever := horizon_in_flight.duplicate()
	horizon_no_lever[SourceForecast.DENIAL_HORIZON_TURNS_KEY] = SourceForecast.FORECAST_HORIZON_UNKNOWN
	h._assert_hud("…and falls back to the hedge where the cohort carries no horizon at all",
		SourceForecast.denial_verdict_text(horizon_no_lever, DENIAL_TARGET_QUARRY)
			== String(SourceForecast.DENIAL_VERDICTS[
				SourceForecast.DENIAL_OUTCOME_HORIZON]["line"]) % DENIAL_TARGET_QUARRY)

	# State 1k — an idle band's drawer (the no-dock fallback) scrolled to its FOOT, where the parties
	# zone ends in the band's verb row (issue #529) rather than the parties footer it replaced. The row
	# sits below the left dock's fold, so scroll to see it.
	var launch_band := BandFx.band_fixture()
	launch_band["idle_workers"] = 12
	launch_band["labor_assignments"] = []
	var left_scroll: ScrollContainer = h._hud.left_stack.get_parent() as ScrollContainer
	h._hud.show_unit_selection(launch_band)
	await h._settle()
	left_scroll.scroll_vertical = int(left_scroll.get_v_scroll_bar().max_value)
	await h._settle()
	await h._save("expedition_launch_verbs")
	left_scroll.scroll_vertical = 0

	# State 1a — a well-fed but demoralized band: healthy food (∞) yet morale 0.22
	# (< critical), so the drawer's Morale line reads a red 22%. Discontent drags
	# Output to 56% (red) and the itemized morale breakdown + recovery guidance show.
	h._hud.show_unit_selection(_low_morale_band_fixture())
	await h._settle()
	await h._save("band_low_morale")

	# State 1b — band alerts: seed previous sizes, then a snapshot that raises all
	# three alert kinds (starving red / losing-population amber / idle quiet).
	h._hud.update_band_alerts(_band_alert_baseline())
	h._hud.update_band_alerts(_band_alert_fixture())
	await h._settle()
	await h._save("band_alerts")

	# State 1c — Wondrous Sites: the top-bar `◈ Discoveries` readout. The `site_discovered` event is
	# pushed alongside it because a real snapshot carries both; the HUD's own consumer of that array
	# is the Telling now (the event dock is `Main`'s panel — see the `event_dock_*` block).
	h._hud.ingest_command_events([
		{"tick": 42, "kind": "site_discovered", "label": "Discovered Verdant Basin", "detail": "A settle-site revealed at (20, 14)."},
	])
	h._hud.clear_selection()
	await h._settle()
	await h._save("discoveries")

	# (State 1d — `predator_feed` — is RETIRED with the left-dock command feed it rendered. The
	# threat/casualty alert styling it judged moved into `HudEventVocab.KIND_STYLE` and is judged on
	# `event_dock_bottom` / `event_dock_pinned_alert` at the end of this run.)

	# State 1e — Predators Phase 4 band readout: the Warrior-card "⚠ A pack is heading for camp — N on
	# guard" crimson alert beside the Spoiled / Left behind ledger rows (the sim's `pack_closing`); the
	# food breakdown popover is opened to show the ledger rows.
	var raided_band := _raided_band_fixture()
	h._hud._band_labor._player_band = raided_band
	h._hud.show_unit_selection(raided_band)
	await h._settle()
	_click_disclosure(BAND_DISCLOSURE_FOOD)
	await h._settle()
	await h._save("predator_band_raided")
	_click_disclosure(BAND_DISCLOSURE_FOOD)
	# State 1e-sighted — the same band with a pack in sight that has NOT set off: the amber line.
	var sighted_band := _pack_sighted_band_fixture()
	h._hud._band_labor._player_band = sighted_band
	h._hud.show_unit_selection(sighted_band)
	await h._settle()
	await h._save("predator_band_sighted")
	# State 1e-elsewhere — the pack in sight has set off for another of our camps: the card names it.
	var neighbour := BandFx.band_fixture()
	neighbour["entity"] = NEIGHBOUR_ENTITY
	neighbour["name"] = "Nettlefen"
	neighbour["id"] = "Nettlefen"
	neighbour = BandFx.with_band_id(neighbour)
	var passed_band := _pack_sighted_band_fixture()
	passed_band["pack_heading_for_band"] = neighbour["band_id"]
	var bands_before: Array = h._hud._band_labor._player_bands
	h._hud._band_labor._player_bands = [passed_band, neighbour]
	h._hud._band_labor._player_band = passed_band
	h._hud.show_unit_selection(passed_band)
	await h._settle()
	await h._save("predator_band_passed_by")
	var panel = h._hud._bandpanel
	h._assert_hud("two packs, one bound for another camp: the militia card names that camp",
		panel._band_pack_alert_text(passed_band, 2) == HudWorkVocab.WARRIOR_PACKS_ELSEWHERE_FORMAT % [2, "Nettlefen", 2])
	passed_band["packs_in_sight"] = 1
	h._assert_hud("…and so does a card with that one pack in sight",
		panel._band_pack_alert_text(passed_band, 2) == HudWorkVocab.WARRIOR_PACK_ELSEWHERE_FORMAT % ["Nettlefen", 2])
	passed_band["pack_closing"] = true
	h._assert_hud("…but a pack bound for THIS camp speaks first",
		panel._band_pack_alert_text(passed_band, 2) == HudWorkVocab.WARRIOR_PACK_CLOSING_FORMAT % 2)
	h._hud._band_labor._player_bands = bands_before
	h._hud._band_labor._player_band = raided_band
	h._hud.show_unit_selection(raided_band)
	await h._settle()
	# The breakdown carries a Spoiled row, and the net drops by the rot — the same band minus its
	# spoilage reads exactly that much higher.
	var raided_breakdown: Array[String] = h._hud._disclosures.food_breakdown_lines(raided_band)
	var spoiled_row_found := false
	for line in raided_breakdown:
		if String(line).contains(DetailFormat.FOOD_LABEL_SPOILED):
			spoiled_row_found = true
	var unspoiled_band := raided_band.duplicate()
	unspoiled_band["food_spoiled"] = 0.0
	h._assert_hud("a band whose food rotted itemizes a Spoiled row, and its net carries the loss",
		spoiled_row_found and absf(DetailFormat.band_net_food(unspoiled_band)
			- DetailFormat.band_net_food(raided_band)
			- DetailFormat.band_food_spoiled(raided_band)) < LEDGER_EPSILON)
	# …and the LEFT-BEHIND term (#732) the same way: its own row, and the net carries exactly it.
	var left_behind_row_found := false
	for line in raided_breakdown:
		if String(line).contains(DetailFormat.FOOD_LABEL_LEFT_BEHIND):
			left_behind_row_found = true
	var kept_band := raided_band.duplicate()
	kept_band["food_left_behind"] = 0.0
	h._assert_hud("a band that left food behind on a long move itemizes it, and its net carries the loss",
		left_behind_row_found and absf(DetailFormat.band_net_food(kept_band)
			- DetailFormat.band_net_food(raided_band)
			- DetailFormat.band_food_left_behind(raided_band)) < LEDGER_EPSILON)
	# State 1e-books — the books (#712): five kept against room for three (2 granaries + 3 routes), a
	# 10% share lost, 4.0 food miscounted this turn. The `Losing count` card opens the Food popover and the
	# `Lost to miscount` row sits in the ledger popover beside Spoiled.
	var books_band := raided_band.duplicate()
	books_band["food_miscounted"] = BOOKS_FIXTURE_MISCOUNTED
	h._hud._band_labor._player_band = books_band
	h._hud.update_sedentarization([{"faction": 0, "score": 40.0, "stage": "soft",
		"books_kept": BOOKS_FIXTURE_KEPT, "books_room": BOOKS_FIXTURE_ROOM,
		"books_granaries": BOOKS_FIXTURE_GRANARIES, "books_routes": BOOKS_FIXTURE_ROUTES,
		"books_miscount_share": BOOKS_FIXTURE_SHARE}])
	h._hud.show_unit_selection(books_band)
	await h._settle()
	_click_disclosure(BAND_DISCLOSURE_FOOD)
	await h._settle()
	await h._save("books_miscount")
	# #1008: the books are a `Losing count` card (warn, pips, `Learn Writing ›`) plus a plain `Books` breakdown row
	# at the bottom of the ledger -- never a sentence under the Food row.
	var books_cards := _cards_text()
	h._assert_hud("books over room: the Food popover opens on a `Losing count` card with its pips and Learn Writing",
		books_cards.contains(HudVitalsVocab.TITLE_LOSING_COUNT) and books_cards.contains("%d%% goes missing" % roundi(BOOKS_FIXTURE_SHARE * 100.0))
		and books_cards.contains("%d kept · room for %d" % [BOOKS_FIXTURE_KEPT, BOOKS_FIXTURE_ROOM])
		and books_cards.contains(HudVitalsVocab.ACTION_LEARN_WRITING)
		and _has_graph_mode(_popover_cards().back(), VitalsIssueGraph.Mode.PIPS))
	h._assert_hud("...and the ledger ends on the plain Books row (`%s`)" % HudBooksVocab.BOOKS_HOVER_KEY,
		_popover_text().strip_edges().ends_with("%d kept · room for %d" % [BOOKS_FIXTURE_KEPT, BOOKS_FIXTURE_ROOM]))
	h._assert_hud("...and no `Books:` sentence sits under the Food row",
		not String(h._hud.occupant_detail.get_parsed_text()).contains("kept, room for"))
	_click_disclosure(BAND_DISCLOSURE_FOOD)
	var miscount_row_found := false
	for line in h._hud._disclosures.food_breakdown_lines(books_band):
		if String(line).contains(DetailFormat.FOOD_LABEL_MISCOUNTED):
			miscount_row_found = true
	var counted_band := books_band.duplicate()
	counted_band["food_miscounted"] = 0.0
	h._assert_hud("a band that lost food to miscount itemizes it, and its net carries the loss",
		miscount_row_found and absf(DetailFormat.band_net_food(counted_band)
			- DetailFormat.band_net_food(books_band)
			- DetailFormat.band_food_miscounted(books_band)) < LEDGER_EPSILON)
	h._hud.update_sedentarization([])
	h._hud._band_labor._player_band = raided_band
	h._set_world_herds(HerdFx.world_herds_fixture())   # restore the shared world-herd list

	# **HAND THE REFERENCE BAND BACK, exactly as the retired FILL-TARGET block did on its way out.**
	# Four raid frames stood here until issue #491 removed the lever they showed, and their tail put
	# `_player_band` / `_player_bands` back where the rest of this chapter's walk expects them. Every
	# state that follows renders into the SAME long-lived `HudLayer`, and `update_band_alerts` keeps a
	# losing-population diff against the last roster pushed — so deleting the block without its restore
	# moves frames in later chapters for a reason that has nothing to do with the lever. Measured: it
	# moved the three `band_kit_*` frames, which come back byte-identical with this restore in place.
	h._hud._compose.reset_hunt_source()
	h._hud._band_labor._player_bands = []
	h._hud._band_labor._player_band = BandFx.band_fixture()
	await h._settle()

	# ---- THE THREE KITS (`docs/plan_hunt_through_combat.md` §4.8) --------------------------------
	await _kit_states()

	# ---- THE BAND'S HAY LEDGER --------------------------------------------------------------------
	await _hay_ledger_states()

	# ---- THE BAND'S STANDING MATERIAL BILL (`docs/plan_standing_upkeep.md` §2.7) ------------------
	# **APPENDED, never inserted.** States render into one long-lived `HudLayer`, so a block moved is a
	# set of frames changed — and this one deliberately follows the two ledgers it is the third of.
	await _standing_bill_states()

	# ---- THE SCOUT LAUNCH SHEET'S KIT PICKER ------------------------------------------------------
	# **APPENDED, never inserted**, for the reason the block above states: states render into one
	# long-lived `HudLayer`, so a block moved is a set of frames changed.
	await _expedition_kit_states()

	# ---- WHAT THE BAND CARRIES (#732) --------------------------------------------------------------
	# **APPENDED**, for the reason the blocks above state.

	# ---- THE BAND'S STANDING TOWARD ITS PEOPLE'S HEART (#284) -------------------------------------
	# **APPENDED**, for the reason the blocks above state.
	await _heart_states()

	# ---- THE CULTURE MORALE TERM (#699) ------------------------------------------------------------
	# **APPENDED**, for the reason the blocks above state.
	await _ancestors_states()

	# ---- THE BELIEFS ROW (#701) ---------------------------------------------------------------
	# **APPENDED**, for the reason the blocks above state.
	await _belief_culture_states()

	# ---- THE COHESION MORALE TERM (#700) -----------------------------------------------------------
	# **APPENDED**, for the reason the blocks above state.
	await _cohesion_states()
	await _morale_wording_states()

	# band_alerts (above) left _player_band as an alert-fixture band (no work_range, far from the food
	# tile); seed a NEAR band so the forage controls resolve an in-range actor.
	h._hud._band_labor._player_band = BandFx.forage_range_bands()[0]
	h._hud._band_labor._player_bands = []
	h._hud._compose.reset_forage_source()
	h._hud._compose.set_forage_band(-1)


# ---- THE THREE KITS (`docs/plan_hunt_through_combat.md` §4.8) ------------------------------------
#
# ⛔ **THE BAND'S `Gear` ROW AND ITS FIVE FRAMES ARE RETIRED** (`docs/plan_standing_upkeep.md` §4.9
# item 12) — `band_kit`, `band_kit_expanded`, `band_kit_bare`, `band_kit_short`,
# `band_kit_forage_short`, `BAND_DISCLOSURE_KIT` and the three ROW claims they carried (the row states
# all three kits; a spent kit reads as a WORD in danger ink; the row states the spears' shortfall on
# their own face). The row is gone from the band page, so a frame of it would render a surface that no
# longer exists.
#
# **THE POPOVER CLAIMS SURVIVE, AND THEY ARE THE ONES WORTH KEEPING.** Every cross-check the three-kit
# split exists for is about `DisclosureController.kit_breakdown_lines` — the sled quoting the HUNT's
# carry and the baskets the FORAGE web's, a dry kit's cliff sentence, a SHORT kit's coverage clause,
# an unstaffed job's silent `0 of 0` — and that producer is untouched: the Production overlay's kit ledger
# and the compose sheet's role hint both still read it. So this block is DRIVEN and PNG-less now,
# asserting on the producer directly, which is what `compose_rungs.gd`'s own gear claims already do.
#
# **NOTHING HERE MAY BE SCALED BY THE REMAINING CONDITION.** Durability and performance are
# orthogonal — a kit at 3 performs exactly as one at 97 and then stops — so the assertions below pin
# the TIER against its shipped constant rather than against anything derived from the condition, and
# a readout that drew a gradient would fail them at every condition but full.
func _kit_states() -> void:
	# State kit-a — ONE KIT DRY, the other two intact.
	var worn := BandFx.with_baskets_dry(BandFx.band_fixture())
	h._hud._band_labor._player_band = worn
	h._hud.show_unit_selection(worn)
	await h._settle()

	# State kit-b — the SAME band, breakdown read. **This frame carries the cross-check the whole
	# three-kit split exists for**: the sled's line must quote the HUNT's carry and the basket's line
	# the FORAGE web's, and neither may quote the other's. Baskets boosting the hunt is precisely the
	# defect slice 5 corrected in the sim, and rendering one tier on the other's row would carry it
	# straight back into the UI where no sim test can see it.
	var kit_popover := _kit_breakdown_text(worn)
	var sled_line := _kit_breakdown_line(kit_popover, DetailFormat.KIT_LABEL_SLED)
	var basket_line := _kit_breakdown_line(kit_popover, DetailFormat.KIT_LABEL_BASKETS)
	var hunt_carry := String.num(BandFx.KIT_HUNT_CARRY_EQUIPPED, DetailFormat.KIT_CARRY_DECIMALS)
	var forage_carry := String.num(BandFx.KIT_FORAGE_CARRY_BARE, DetailFormat.KIT_CARRY_DECIMALS)
	h._assert_hud("the SLED's line quotes the HUNT's carry (%s) and never the forage web's (%s)"
		% [hunt_carry, forage_carry],
		sled_line.contains(hunt_carry) and not sled_line.contains(forage_carry))
	h._assert_hud("the BASKETS' line quotes the FORAGE web's carry (%s) and never the hunt's (%s)"
		% [forage_carry, hunt_carry],
		basket_line.contains(forage_carry) and not basket_line.contains(hunt_carry))
	h._assert_hud("the SPEARS' line quotes the attack tier they set (%s)"
		% String.num(BandFx.KIT_ATTACK_EQUIPPED, DetailFormat.KIT_CONDITION_DECIMALS),
		_kit_breakdown_line(kit_popover, DetailFormat.KIT_LABEL_SPEARS).contains(
			DetailFormat.KIT_ROLE_ATTACK_FORMAT % String.num(BandFx.KIT_ATTACK_EQUIPPED,
				DetailFormat.KIT_CONDITION_DECIMALS)))
	# **THE CLIFF SENTENCE IS WHAT STOPS THE CONDITIONS READING AS A PERFORMANCE GRADIENT.** Without
	# it a player paces their hunting against `87` and `54` as if they were rates.
	h._assert_hud("…and the popover says the condition is a clock, not a rate",
		kit_popover.contains(DetailFormat.KIT_BREAKDOWN_CLIFF_NOTE))
	h._assert_hud("…and only the spent kit is called out as bare hands",
		basket_line.contains(DetailFormat.KIT_BARE_HANDS_SUFFIX)
			and not sled_line.contains(DetailFormat.KIT_BARE_HANDS_SUFFIX))

	# State kit-c — EVERY kit run dry. Bare hands is a state worth showing plainly: there is no
	# replenishment path, so all three roles have stepped down and stay there.
	var bare := BandFx.with_bare_hands(BandFx.band_fixture())
	h._hud._band_labor._player_band = bare
	h._hud.show_unit_selection(bare)
	await h._settle()
	var bare_popover := _kit_breakdown_text(bare)
	h._assert_hud("a band with nothing left states bare hands on all three roles",
		_kit_breakdown_line(bare_popover, DetailFormat.KIT_LABEL_SPEARS).contains(
				DetailFormat.KIT_BARE_HANDS_SUFFIX)
			and _kit_breakdown_line(bare_popover, DetailFormat.KIT_LABEL_SLED).contains(
				DetailFormat.KIT_BARE_HANDS_SUFFIX)
			and _kit_breakdown_line(bare_popover, DetailFormat.KIT_LABEL_BASKETS).contains(
				DetailFormat.KIT_BARE_HANDS_SUFFIX))
	h._assert_hud("…and the two carries STILL do not swap: the sled reads %s, the baskets %s"
		% [String.num(BandFx.KIT_HUNT_CARRY_BARE, DetailFormat.KIT_CARRY_DECIMALS),
			String.num(BandFx.KIT_FORAGE_CARRY_BARE, DetailFormat.KIT_CARRY_DECIMALS)],
		_kit_breakdown_line(bare_popover, DetailFormat.KIT_LABEL_SLED).contains(
				String.num(BandFx.KIT_HUNT_CARRY_BARE, DetailFormat.KIT_CARRY_DECIMALS))
			and _kit_breakdown_line(bare_popover, DetailFormat.KIT_LABEL_BASKETS).contains(
				String.num(BandFx.KIT_FORAGE_CARRY_BARE, DetailFormat.KIT_CARRY_DECIMALS)))

	# **THE NEGATIVE HALF, and without it every claim above is satisfied by a producer that emits
	# unconditionally.** A band that states no kit at all — every fixture predating the TOE, and the
	# state a rehydrated cohort is in — must yield NO breakdown, because a defaulted `Spears 0` would
	# report equipment destroyed that was never there. **This is what the retired `Gear` row's own
	# absence claim became**: the row is gone, so the assertion moved to the producer the crafting
	# panel and the compose sheet still read.
	h._hud._band_labor._player_band = BandFx.band_fixture()
	h._hud.show_unit_selection(BandFx.band_fixture())
	await h._settle()
	h._assert_hud("a band that states no kit yields no breakdown — never a defaulted zero",
		_kit_breakdown_text(BandFx.band_fixture()) == "")

	# State kit-d — **TEN SPEARS AMONG SEVENTEEN HUNTERS** (issue #520). Every item is live and at the
	# same wear as the equipped band far above, so a readout that only ever asks how much LIFE is left
	# renders this band and a fully-armed one identically — which is exactly what shipped. What
	# separates them is how far each item REACHES.
	var short := BandFx.with_short_spears(BandFx.band_fixture())
	h._hud._band_labor._player_band = short
	h._hud.show_unit_selection(short)
	await h._settle()
	# ⛔ **THE ROW HALF OF THIS PAIR IS RETIRED WITH THE `Gear` ROW** — it asserted
	# `KIT_COVERAGE_ROW_FORMAT` against the rendered vitals block, and that surface no longer exists.
	# The popover half below is the whole claim now.
	#
	# **AND THE SLED, WHICH GOES ROUND, STATES NOTHING.** Both items are held by the hunt crews and
	# only one is short, so a coverage clause rendered unconditionally — or one keyed on the band
	# rather than on the item — fails here and nowhere else.
	var short_popover := _kit_breakdown_text(short)
	var short_spears_line := _kit_breakdown_line(short_popover, DetailFormat.KIT_LABEL_SPEARS)
	var short_sled_line := _kit_breakdown_line(short_popover, DetailFormat.KIT_LABEL_SLED)
	var coverage_clause := DetailFormat.KIT_COVERAGE_BREAKDOWN_FORMAT % [
		int(BandFx.KIT_SHORT_SPEARS_ARMED), int(BandFx.KIT_HUNT_HEADCOUNT)]
	h._assert_hud("…and the popover says how few of them carry one:%s" % coverage_clause,
		short_spears_line.contains(coverage_clause)
			and not short_sled_line.contains(coverage_clause))
	# **A SHORT ITEM IS NOT A SPENT ONE.** The spears work perfectly for whoever holds them, so the row
	# must not borrow the cliff's wording — that word means the role has stepped down for good.
	h._assert_hud("…and a SHORT kit is never called bare hands — it works for whoever holds it",
		not short_spears_line.contains(DetailFormat.KIT_BARE_HANDS_SUFFIX))
	# **THE UNSTAFFED JOB SAYS NOTHING, and it is asserted on the SAME frame as a live shortfall** —
	# the two zeros are one glance apart and only a frame carrying both can show the readout telling
	# them apart. This band keeps no pen, so its handling gear reaches nobody because nobody needed
	# it; a reader that divided by that head count, or read the numerator alone, would light up a
	# perfectly sound item at `0 of 0`.
	var keeper_line := _kit_breakdown_line(short_popover, DetailFormat.KIT_LABEL_CROOK)
	h._assert_hud("a job NOBODY is staffed on states no shortfall — 0 of 0 is not a warning",
		not keeper_line.contains(DetailFormat.KIT_COVERAGE_SHORT_NEEDLE)
			and keeper_line.contains(String.num(BandFx.KIT_CONDITION_CROOK,
				DetailFormat.KIT_CONDITION_DECIMALS)))
	h._assert_hud("…and it keeps the SOUND glyph, where the short spears wear the warning one",
		keeper_line.contains(DetailFormat.MORALE_CONTRIB_POSITIVE_GLYPH)
			and short_spears_line.contains(DetailFormat.MORALE_CONTRIB_NEGATIVE_GLYPH))
	# ⛔ **OWNERSHIP IS `count`, NEVER A NON-ZERO CONDITION** (`snapshot.fbs`: *`remaining == 0` means
	# owns none, never "owns one that is dry" — a batch with no units left is removed*). Driven rather
	# than staged, because the sim cannot currently SEND the shape that separates the two readings —
	# it never publishes a live condition beside a zero count — so no fixture can carry the claim and
	# a rendered row would be evidence of nothing.
	#
	# **The pair is the claim.** The first row is the contradiction the wire forbids and a client must
	# still not resolve in favour of the condition; the second is an ordinary owned item, without which
	# "reads as unowned" passes on a reader that answers `false` to everything.
	var unowned_band := {DetailFormat.KIT_ITEM_CONDITIONS_KEY: [
		{DetailFormat.KIT_ITEM_ID_KEY: BandFx.KIT_ITEM_CLUBS,
			KitRoster.ITEM_CONDITION_REMAINING_KEY: BandFx.KIT_CONDITION_CLUBS,
			DetailFormat.KIT_ITEM_COUNT_KEY: 0},
		{DetailFormat.KIT_ITEM_ID_KEY: BandFx.KIT_ITEM_SPEARS,
			KitRoster.ITEM_CONDITION_REMAINING_KEY: BandFx.KIT_CONDITION_SPEARS,
			DetailFormat.KIT_ITEM_COUNT_KEY: 3},
	]}
	h._assert_hud("a live condition beside a ZERO count reads as UNOWNED, not as equipped",
		not DetailFormat.kit_is_equipped(unowned_band, BandFx.KIT_ITEM_CLUBS))
	h._assert_hud("…while an item the band really holds still reads as equipped",
		DetailFormat.kit_is_equipped(unowned_band, BandFx.KIT_ITEM_SPEARS))

	# State kit-e — **TWO BASKETS AMONG FOUR GATHERERS** (issue #520, the four-job denominator). The
	# hunt is perfectly equipped here and every item is at full condition, so until each row carried
	# its OWN job's head count this band was unreadable: `Σ huntCrews.workers` is the hunt's number and
	# says nothing whatever about a basket.
	var forage_short := BandFx.with_short_baskets(BandFx.band_fixture())
	h._hud._band_labor._player_band = forage_short
	h._hud.show_unit_selection(forage_short)
	await h._settle()
	# ⛔ **THE ROW HALF IS RETIRED WITH THE `Gear` ROW** — it asserted `KIT_COVERAGE_ROW_FORMAT` on the
	# rendered vitals block. The DENOMINATOR claim it made survives whole in the popover form two
	# assertions down (`KIT_COVERAGE_BREAKDOWN_FORMAT` over `KIT_FORAGE_HEADCOUNT`), which is the same
	# number asked of the same producer.
	#
	# **AND THE HUNT IS NOT DRAGGED IN WITH IT.** A client that kept the hunt's head count as every
	# job's denominator states this band's spears as `17 of 17` — silent — and its baskets as `2 of 17`,
	# so asserting the basket fraction alone would pass on the wrong denominator too. The spears
	# saying NOTHING is what pins that the two rows were divided by different numbers.
	var forage_popover := _kit_breakdown_text(forage_short)
	h._assert_hud("…and the perfectly-equipped SPEARS say nothing on the same band",
		not _kit_breakdown_line(forage_popover, DetailFormat.KIT_LABEL_SPEARS).contains(
			DetailFormat.KIT_COVERAGE_SHORT_NEEDLE))
	h._assert_hud("…and the popover states it in the four-job wording, never 'hunters'",
		_kit_breakdown_line(forage_popover, DetailFormat.KIT_LABEL_BASKETS).contains(
			DetailFormat.KIT_COVERAGE_BREAKDOWN_FORMAT % [
				int(BandFx.KIT_SHORT_BASKETS_HOLDING), int(BandFx.KIT_FORAGE_HEADCOUNT)]))
	h._hud._band_labor._player_band = BandFx.band_fixture()

## **THE FACTION `Kit` ROW AND ITS SHORT-BAND COUNT ARE RETIRED** (`docs/plan_standing_upkeep.md`
## §4.9 item 12) with `_assert_faction_kit_counts_the_short_band`. The row was an alert and a
## drill-down over durabilities that never aggregated; the Production overlay's kit ledger states the
## items in full, and what replaced the `⚠ 1 band` → *which band* path is the event dock's
## `material_shortfall` Alert, which names the band and carries a jump to it.


# ---- THE BAND'S STANDING MATERIAL BILL (`docs/plan_standing_upkeep.md` §2.7) ---------------------
#
# **WORK WAS NEVER THE WHOLE PRICE, and the drawer said nothing about the other half.** A pen frays
# its fence every turn it stands; a road washes out. This is the row that says so, and it is the
# Fodder row beat for beat — one summary naming the good in the worst state, with the three terms
# that explain it behind a caret.
#
# **IT TOOK THE `Gear` ROW'S HEIGHT**, which is why the block above it lost five frames and this one
# gains two: net zero rows in every tier, and the tier keeps a fact rather than trading one away.

## The good the shipped ladder eats (`animal:pen`'s `upkeep.materials`), and this band's three terms
## written as the ANSWERS the row has to come out at: a 0.03-a-turn gap against a shelf of 2 is 66
## turns of runway. **Comfortably clear of the warn line, deliberately** — the alarm is the faction
## page's and the event dock's, and this frame is the row in its ordinary state.
const BILL_MATERIAL := "hurdles"
const BILL_NEED := 0.05
const BILL_INCOME := 0.02
const BILL_STORE := 2.0
## Hurdles held as standard panels - fewer than the raw count of poor hurdles, and different per axis.
const PANELS_BUILD := 1.2
const PANELS_UPKEEP := 1.5
const PANELS_PILE := 4.0
const PANELS_STONE := 7.0
## …and the SHIPPED DEFAULT'S own income, which is none at all. Material income is empty on every
## band the sim produces today, so `0.0` is not an edge of this readout — it is its ordinary state,
## and `BILL_INCOME` above is the one that cannot happen yet. On the strict `> 0` boundary the row it
## drew was `▼ -0  Arriving` in WARN amber: a debit sign, a debit glyph and a warning ink, all three
## over the number zero. Kept as its own const rather than folded into the block above because the
## block above is the row in its ordinary MID-CLIMB state and both readings are worth a frame.
const BILL_INCOME_NONE := 0.0
## Its disclosure key — `DetailFormat.breakdown_key(kind, band)`'s shape over the bill band's own
## entity, so the caret cannot collide with the reference band's Food / Morale / Growth popovers.
const BAND_DISCLOSURE_UPKEEP := "upkeep:908"

## ---- THE BAND'S STANDING TOWARD ITS PEOPLE'S HEART (#284) -----------------------------------------
## How long ago the draining band last touched its heart, and the bond its strongest tie still holds.
const HEART_DRAINING_AGO := 3
const HEART_DRAINING_BOND := 0.45
## How long ago the cut-off band was last seen, and its grievance against a threshold of 1.0 (the
## shipped `independence.grievance_threshold`).
const HEART_CUT_OFF_AGO := 12
const HEART_CUT_OFF_GRIEVANCE := 0.42
const HEART_GRIEVANCE_THRESHOLD := 1.0
## The turn the block stages its readings at, so every "last seen" turn is one a server can send (the
## walk's own turn is 0 here, and `turn − ago` would be negative). Handed back on the way out.
const HEART_FIXTURE_TURN := 40
## The four lines the PEOPLE block draws for these fixtures, spelled out rather than composed through
## `HudWorkVocab` — an expectation built from the vocabulary under test can only agree with itself.
const HEART_DRAINING_LINE := "Bond ▰▰▰▰▱▱▱▱ · last seen 3 turns ago"
const HEART_OUT_OF_TOUCH_LINE := "Out of touch · last seen 12 turns ago"
const HEART_DRIFTING_LINE := "Drifting away — grievance 0.42 / 1.00"

## One band carrying a heart reading, stamped on the reference band.
func _heart_band_fixture(cut_off: bool, bond: float, ago: int, grievance: float) -> Dictionary:
	var band := BandFx.band_fixture()
	band["cut_off"] = cut_off
	band["heart_bond"] = bond
	band["heart_last_contact_turn"] = HudConnectionsVocab.resolved_turn(h._hud._band_labor.current_turn()) - ago
	band["grievance"] = grievance
	band["independence_grievance_threshold"] = HEART_GRIEVANCE_THRESHOLD
	return band

## Show `band` in the drawer and answer the drawer's allocation host for the label walk.
func _show_heart_band(band: Dictionary) -> Control:
	h._hud._band_labor._player_band = band
	h._hud.show_unit_selection(band)
	await h._settle()
	return h._hud.allocation_panel

## The heart rows under the PEOPLE block, as a set of states:
##   (a) a band in the heart whose tie is draining — the Bond meter and "last seen";
##   (b) a cut-off band with grievance — amber "Out of touch" and "Drifting away";
##   (c) a lone heart (bond 1.0) and a band with no reading (-1) — NO row, the paired negatives,
##       without which "the row is drawn" passes on a block that draws it for every band.
func _heart_states() -> void:
	var prev_turn: int = h._hud._band_labor.current_turn()
	h._hud._band_labor.set_turn(HEART_FIXTURE_TURN)
	var draining := _heart_band_fixture(false, HEART_DRAINING_BOND, HEART_DRAINING_AGO, 0.0)
	var host: Control = await _show_heart_band(draining)
	await h._save("band_heart_draining")
	var bond_line := Q.label_containing(host, "Bond ")
	h._assert_hud("a draining heart band draws a Bond meter (got \"%s\")" % bond_line,
		bond_line != "")
	h._assert_hud("…reading \"%s\" (got \"%s\")" % [HEART_DRAINING_LINE, bond_line],
		bond_line == HEART_DRAINING_LINE)
	h._assert_hud("…and no out-of-touch line",
		not Q.has_label_containing(host, "Out of touch"))

	var cut := _heart_band_fixture(true, 0.0, HEART_CUT_OFF_AGO, HEART_CUT_OFF_GRIEVANCE)
	host = await _show_heart_band(cut)
	await h._save("band_heart_cut_off")
	h._assert_hud("a cut-off band reads \"%s\" (got \"%s\")"
			% [HEART_OUT_OF_TOUCH_LINE, Q.label_containing(host, "Out of touch")],
		Q.label_containing(host, "Out of touch") == HEART_OUT_OF_TOUCH_LINE)
	h._assert_hud("…and \"%s\" (got \"%s\")"
			% [HEART_DRIFTING_LINE, Q.label_containing(host, "Drifting away")],
		Q.label_containing(host, "Drifting away") == HEART_DRIFTING_LINE)
	h._assert_hud("…and no Bond meter in its place", not Q.has_label_containing(host, "Bond "))
	var drifting := _find_label_with_text(host, HEART_DRIFTING_LINE)
	h._assert_hud("…the drifting line is amber",
		drifting != null and drifting.get_theme_color("font_color") == HudStyle.WARN)

	var lone := _heart_band_fixture(false, 1.0, 0, 0.0)
	host = await _show_heart_band(lone)
	h._assert_hud("a LONE heart band draws no heart row",
		not Q.has_label_containing(host, "Bond ") and not Q.has_label_containing(host, "Out of touch"))
	var unjudged := BandFx.band_fixture()
	unjudged["heart_last_contact_turn"] = -1
	host = await _show_heart_band(unjudged)
	h._assert_hud("an unjudged band / party (false / 0 / -1) draws no heart row",
		not Q.has_label_containing(host, "Bond ") and not Q.has_label_containing(host, "Out of touch"))
	# A FOREIGN (redacted) row is the schema defaults — contact 0, not -1 — so a gate keyed on the
	# contact sentinel would draw it a zero Bond; the gate keys on the bond.
	var redacted := BandFx.band_fixture()
	redacted["cut_off"] = false
	redacted["heart_bond"] = 0.0
	redacted["heart_last_contact_turn"] = 0
	host = await _show_heart_band(redacted)
	h._assert_hud("a foreign REDACTED row (false / 0 / 0) draws no heart row",
		not Q.has_label_containing(host, "Bond ") and not Q.has_label_containing(host, "Out of touch"))
	# The never-seen cut-off band: "never seen" rather than a turn count.
	var never := _heart_band_fixture(true, 0.0, 0, 0.0)
	never["heart_last_contact_turn"] = -1
	host = await _show_heart_band(never)
	h._assert_hud("a cut-off band never tied to its heart reads \"never seen\", and no drifting line at 0 grievance",
		Q.label_containing(host, "Out of touch") == "Out of touch · never seen"
			and not Q.has_label_containing(host, "Drifting away"))
	# The two event kinds the arc added take their rungs: a break-away is an Alert (on both sides —
	# the vocabulary can rung only by kind), losing touch is Notable.
	h._assert_hud("`band_broke_away` is an Alert",
		HudEventVocab.RUNG_BY_KIND.get("band_broke_away", "") == HudEventVocab.RUNG_ALERT)
	h._assert_hud("`lost_touch` is Notable",
		HudEventVocab.RUNG_BY_KIND.get("lost_touch", "") == HudEventVocab.RUNG_NOTABLE)
	h._assert_hud("`culture_pull` is Notable",
		HudEventVocab.RUNG_BY_KIND.get("culture_pull", "") == HudEventVocab.RUNG_NOTABLE)
	h._hud._band_labor.set_turn(prev_turn)

func _find_label_with_text(node: Node, text: String) -> Label:
	if node is Label and (node as Label).text == text:
		return node as Label
	for child in node.get_children():
		var found := _find_label_with_text(child, text)
		if found != null:
			return found
	return null

## ---- THE CULTURE MORALE TERM (#699) — `morale_culture`, the signed pull of the strongest belief place
## (where the band's dead lie) the band remembers: positive within walking reach of it, negative beyond
## it. A PAIR, because either half alone passes on a row that only ever draws one label. Each band has
## its own entity so its Morale caret cannot collide with the reference band's.
const ANCESTORS_NEAR_BAND_ENTITY := 910
const ANCESTORS_FAR_BAND_ENTITY := 911
const ANCESTORS_NEAR_CONTRIB := 0.006
const ANCESTORS_FAR_CONTRIB := -0.009
const BAND_DISCLOSURE_MORALE_ANCESTORS_NEAR := "morale:910"
const BAND_DISCLOSURE_MORALE_ANCESTORS_FAR := "morale:911"
## THE KIN RELAY pair — the same two bands tied in through kin, on their own entities.
const ANCESTORS_KIN_NEAR_BAND_ENTITY := 912
const ANCESTORS_KIN_FAR_BAND_ENTITY := 913
const BAND_DISCLOSURE_MORALE_ANCESTORS_KIN_NEAR := "morale:912"
const BAND_DISCLOSURE_MORALE_ANCESTORS_KIN_FAR := "morale:913"
const ANCESTORS_KIN_NEAR_HOPS := 1
const ANCESTORS_KIN_FAR_HOPS := 3
const ANCESTORS_KIN_PLURAL_HOPS := 2
const ANCESTORS_KIN_LONGEST_HOPS := 254
const ANCESTORS_KIN_UNREACHED := 255
const ANCESTORS_KIN_NEAR_ROW := "+0.6%  close to its sacred site through kin"
const ANCESTORS_KIN_FAR_ROW := "−0.9%  far from its sacred site, partly through kin"
## The row text, spelled as LITERALS — a needle composed through the format under test can only agree
## with itself.
const ANCESTORS_NEAR_ROW := "+0.6%  close to its sacred site"
const ANCESTORS_FAR_ROW := "−0.9%  far from its sacred site"
## The far band's belief anchor — the row names it in the `Position` row's coordinate form.
const ANCESTORS_ANCHOR_X := 12
const ANCESTORS_ANCHOR_Y := 7
const ANCESTORS_FAR_HEADLINE_CAUSE := "— far from its sacred site"

func _ancestors_states() -> void:
	# NEAR: the healthy reference band, standing within reach of its dead.
	var near := BandFx.band_fixture()
	near["entity"] = ANCESTORS_NEAR_BAND_ENTITY
	near["morale_culture"] = ANCESTORS_NEAR_CONTRIB
	near["morale_delta"] = float(near.get("morale_delta", 0.0)) + ANCESTORS_NEAR_CONTRIB
	h._hud.show_unit_selection(near)
	await h._settle()
	_click_disclosure(BAND_DISCLOSURE_MORALE_ANCESTORS_NEAR)
	await h._settle()
	await h._save("band_morale_ancestors_near")
	var near_popover := _popover_text()
	h._assert_hud("a band within reach of its belief place itemizes `%s`" % ANCESTORS_NEAR_ROW,
		_kit_breakdown_line(near_popover, "close to its sacred site").contains(ANCESTORS_NEAR_ROW)
			and _kit_breakdown_line(near_popover, "close to its sacred site").contains(
				DetailFormat.MORALE_CONTRIB_POSITIVE_GLYPH))
	_click_disclosure(BAND_DISCLOSURE_MORALE_ANCESTORS_NEAR)

	# FAR: the demoralized band, beyond reach of its dead, with culture the dominant falling cause — so
	# the headline names it, not just the breakdown.
	var far := _low_morale_band_fixture()
	far["entity"] = ANCESTORS_FAR_BAND_ENTITY
	far["morale_culture"] = ANCESTORS_FAR_CONTRIB
	far["morale_delta"] = float(far["morale_delta"]) + ANCESTORS_FAR_CONTRIB
	far["morale_cause"] = DetailFormat.MORALE_CAUSE_CULTURE
	far["has_belief_anchor"] = true
	far["belief_anchor_x"] = ANCESTORS_ANCHOR_X
	far["belief_anchor_y"] = ANCESTORS_ANCHOR_Y
	h._hud.show_unit_selection(far)
	await h._settle()
	var far_vitals := String(h._hud.occupant_detail.get_parsed_text())
	h._assert_hud("the morale headline no longer names the cause `%s` (#1008: the card does, with Move)" % ANCESTORS_FAR_HEADLINE_CAUSE,
		not far_vitals.contains(ANCESTORS_FAR_HEADLINE_CAUSE))
	_click_disclosure(BAND_DISCLOSURE_MORALE_ANCESTORS_FAR)
	await h._settle()
	await h._save("band_morale_ancestors_far")
	h._assert_hud("...the card is titled `Far from its sacred site` and offers Move",
		_cards_text().contains("Far from its sacred site") and _cards_text().contains(HudVitalsVocab.ACTION_MOVE_LABEL))
	var far_popover := _popover_text()
	h._assert_hud("a band beyond reach of its belief place itemizes `%s`" % ANCESTORS_FAR_ROW,
		_kit_breakdown_line(far_popover, "far from its sacred site").contains(ANCESTORS_FAR_ROW)
			and _kit_breakdown_line(far_popover, "far from its sacred site").contains(
				DetailFormat.MORALE_CONTRIB_NEGATIVE_GLYPH))
	h._assert_hud("…and never under the word `culture`, which the cohesion row owns",
		not _kit_breakdown_line(far_popover, "far from its sacred site").contains("culture"))
	_click_disclosure(BAND_DISCLOSURE_MORALE_ANCESTORS_FAR)

	# THE KIN RELAY — APPENDED. The same two bands tied to their belief place through kin.
	var kin_near := near.duplicate(true)
	kin_near["entity"] = ANCESTORS_KIN_NEAR_BAND_ENTITY
	kin_near["has_belief_anchor"] = true
	kin_near["belief_anchor_x"] = ANCESTORS_ANCHOR_X
	kin_near["belief_anchor_y"] = ANCESTORS_ANCHOR_Y
	kin_near["belief_relay_hops"] = ANCESTORS_KIN_NEAR_HOPS
	h._hud.show_unit_selection(kin_near)
	await h._settle()
	_click_disclosure(BAND_DISCLOSURE_MORALE_ANCESTORS_KIN_NEAR)
	await h._settle()
	await h._save("band_morale_ancestors_kin_near")
	h._assert_hud("a band near its dead through kin says so — `%s`" % ANCESTORS_KIN_NEAR_ROW,
		_kit_breakdown_line(_popover_text(), "close to its sacred site").contains(ANCESTORS_KIN_NEAR_ROW))
	_click_disclosure(BAND_DISCLOSURE_MORALE_ANCESTORS_KIN_NEAR)

	var kin_far := far.duplicate(true)
	kin_far["entity"] = ANCESTORS_KIN_FAR_BAND_ENTITY
	kin_far["belief_relay_hops"] = ANCESTORS_KIN_FAR_HOPS
	h._hud.show_unit_selection(kin_far)
	await h._settle()
	_click_disclosure(BAND_DISCLOSURE_MORALE_ANCESTORS_KIN_FAR)
	await h._settle()
	await h._save("band_morale_ancestors_kin_far")
	var kin_far_line := _kit_breakdown_line(_popover_text(), "far from its sacred site")
	h._assert_hud("a relayed band whose blended term is negative reads `%s`, and no hop count"
			% ANCESTORS_KIN_FAR_ROW,
		kin_far_line.contains(ANCESTORS_KIN_FAR_ROW) and not kin_far_line.contains("hop"))
	_click_disclosure(BAND_DISCLOSURE_MORALE_ANCESTORS_KIN_FAR)

	# …and the kin relay at any hop count reads the same, with no count; 255 (unreached) keeps the plain wording.
	var hop_rows := {}
	for hops in [ANCESTORS_KIN_PLURAL_HOPS, ANCESTORS_KIN_LONGEST_HOPS, ANCESTORS_KIN_UNREACHED]:
		var probe := kin_near.duplicate(true)
		probe["belief_relay_hops"] = hops
		hop_rows[hops] = "\n".join(h._hud._banddetail._morale_breakdown_lines(probe, ""))
	h._assert_hud("2 and 254 hops read `close to its sacred site through kin` with no count, and 255 (unreached) the plain `close to its sacred site`",
		String(hop_rows[ANCESTORS_KIN_PLURAL_HOPS]).contains("close to its sacred site through kin")
		and String(hop_rows[ANCESTORS_KIN_LONGEST_HOPS]).contains("close to its sacred site through kin")
		and not String(hop_rows[ANCESTORS_KIN_PLURAL_HOPS]).contains("hop")
		and String(hop_rows[ANCESTORS_KIN_UNREACHED]).contains("close to its sacred site")
		and not String(hop_rows[ANCESTORS_KIN_UNREACHED]).contains("kin"))

## ---- THE BELIEFS ROW (#701) — `Beliefs | devout · traditional`, beneath Morale. A TRIO,
## because each claim alone passes on a row that always draws one shape: a band tied to its dead
## (the ancestors mark and the pull sentence), the same culture UNTIED (no mark, the standing
## invitation), and a RIVAL band (no row at all). Each band has its own entity.
const BELIEFS_TIED_BAND_ENTITY := 914
const BELIEFS_UNTIED_BAND_ENTITY := 915
const BELIEFS_FLIPPED_BAND_ENTITY := 916
const BELIEFS_AXIS_COUNT := 15
const BELIEFS_AXIS_TRADITIONALIST_REVISIONIST := 3
const BELIEFS_AXIS_SECULAR_DEVOUT := 13
const BELIEFS_TIED_DEVOUT := 0.42
const BELIEFS_TIED_TRADITIONAL := -0.31
const BELIEFS_PULL_DEVOUT := 0.30
const BELIEFS_PULL_TRADITIONAL := -0.30
## The flipped band: secular and revisionist, pulled the other way, so the words-follow-the-sign
## claim has both halves of both axes.
const BELIEFS_FLIPPED_DEVOUT := -0.18
const BELIEFS_FLIPPED_TRADITIONAL := 0.27
## The row text, spelled as LITERALS — a needle composed through the format under test can only
## agree with itself.
## (The parsed text runs a table row's key and value cells together, so the key abuts the value.)
const BELIEFS_TIED_ROW := "Beliefs ▸devout · traditional"
const BELIEFS_FLIPPED_ROW := "Beliefs ▸secular · revisionist"
const BELIEFS_TIED_TOOLTIP := "Devout 0.4, traditional 0.3. Its sacred site draws it toward devout, traditional ways."
const BELIEFS_FLIPPED_TOOLTIP := "Secular 0.2, revisionist 0.3. Its sacred site draws it toward secular, revisionist ways."
const BELIEFS_UNTIED_TOOLTIP := "Devout 0.4, traditional 0.3. No sacred site draws it yet."
const BELIEFS_ROW_KEY := "Beliefs"
## The baseline band's table rows (Food, Fodder, Morale, Growth, Position): one row's height is the
## baseline content height over this, and a wrapped Beliefs value would add two rows' worth.
const BELIEFS_BASELINE_ROWS := 5
## A one-line row adds ~1 row of height; a wrapped one ~2. Anything under this many rows is one line.
const BELIEFS_ONE_LINE_ROWS_CEILING := 1.5

func _culture_vector(devout: float, traditional: float) -> Array:
	var values: Array = []
	values.resize(BELIEFS_AXIS_COUNT)
	values.fill(0.0)
	values[BELIEFS_AXIS_SECULAR_DEVOUT] = devout
	values[BELIEFS_AXIS_TRADITIONALIST_REVISIONIST] = traditional
	return values

## The parsed text with every run of whitespace (table cells, wraps) collapsed to one space.
func _flat(text: String) -> String:
	var words: PackedStringArray = []
	for word in text.split(" ", false):
		for piece in word.split("\n", false):
			for part in piece.split("\t", false):
				words.append(part)
	return " ".join(words)

## `get_line_count` is useless here (a table is ONE line to a `RichTextLabel`, with or without the row),
## so one line is measured as the row's HEIGHT: what Beliefs added over the baseline, in baseline rows.
func _beliefs_row_is_one_line(height_without_row: int) -> bool:
	var row_height := float(height_without_row) / BELIEFS_BASELINE_ROWS
	var added := float(h._hud.occupant_detail.get_content_height() - height_without_row)
	return added > 0.0 and added < row_height * BELIEFS_ONE_LINE_ROWS_CEILING

func _beliefs_row_count(vitals: String) -> int:
	var count := 0
	for line in vitals.split("\n"):
		if line.strip_edges().begins_with(BELIEFS_ROW_KEY):
			count += 1
	return count

## Hover the Beliefs row the way the engine does: the label emits its hover-started meta, and the
## drawer answers with that row's sentence alone.
func _hover_beliefs() -> void:
	h._hud.occupant_detail.meta_hover_started.emit(
		HudDisclosureVocab.ROW_HOVER_META_PREFIX + HudDisclosureVocab.DETAIL_ROW_BELIEFS)

## ---- THE COHESION MORALE TERM (#700) -- `morale_cohesion`, never positive: the band's opening
## head-count (`cohesion_headcount`) exceeds its cohesion ceiling (`cohesion_ceiling`).
const COHESION_BAND_ENTITY := 920
const COHESION_CONTRIB := -0.012
const COHESION_HEADCOUNT := 182
const COHESION_CEILING := 150
const BAND_DISCLOSURE_MORALE_COHESION := "morale:920"
## Spelled as LITERALS, like the ancestors rows.
const COHESION_ROW := "−1.2%  too many to hold together (182 in the band, holds 150)"
const COHESION_HEADLINE_CAUSE := "— too many to hold together"
## Panel copy is two lines max: the popover may wrap at most this many rendered lines over its logical ones.
const COHESION_MAX_EXTRA_WRAPPED_LINES := 1

func _cohesion_states() -> void:
	var over := _low_morale_band_fixture()
	over["entity"] = COHESION_BAND_ENTITY
	over["morale_cohesion"] = COHESION_CONTRIB
	over["morale_delta"] = float(over["morale_delta"]) + COHESION_CONTRIB
	over["morale_cause"] = DetailFormat.MORALE_CAUSE_COHESION
	over["cohesion_headcount"] = COHESION_HEADCOUNT
	over["cohesion_ceiling"] = COHESION_CEILING
	h._hud.show_unit_selection(over)
	await h._settle()
	var vitals := String(h._hud.occupant_detail.get_parsed_text())
	h._assert_hud("the morale headline no longer names the cause `%s` (#1008: the card does)" % COHESION_HEADLINE_CAUSE,
		not vitals.contains(COHESION_HEADLINE_CAUSE))
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	await h._settle()
	h._assert_hud("...the card's title is the cause with a Split action",
		_cards_text().contains("Too many to hold together") and _cards_text().contains(HudVitalsVocab.ACTION_SPLIT_LABEL))
	await h._save("band_morale_cohesion")
	var row := _kit_breakdown_line(_popover_text(), "too many to hold together")
	h._assert_hud("an over-ceiling band itemizes `%s`" % COHESION_ROW,
		row.contains(COHESION_ROW) and row.contains(DetailFormat.MORALE_CONTRIB_NEGATIVE_GLYPH))
	var with_extra := _popover_extra_wrapped_lines()
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	# The SAME band with the term zeroed: whatever the popover wraps beyond this is the cohesion row's.
	var without := over.duplicate(true)
	without["morale_cohesion"] = 0.0
	h._hud.show_unit_selection(without)
	await h._settle()
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	await h._settle()
	var row_extra := with_extra - _popover_extra_wrapped_lines()
	h._assert_hud("…and the row stays within two lines (%d extra wrapped)" % row_extra,
		row_extra <= COHESION_MAX_EXTRA_WRAPPED_LINES)
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	# A band with no cohesion term draws no row.
	var calm := BandFx.band_fixture()
	calm["entity"] = COHESION_BAND_ENTITY
	calm["morale_cohesion"] = 0.0
	calm["morale_culture"] = ANCESTORS_NEAR_CONTRIB
	h._hud.show_unit_selection(calm)
	await h._settle()
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	await h._settle()
	h._assert_hud("a band with zero cohesion term draws no cohesion row",
		_kit_breakdown_line(_popover_text(), "too many to hold together") == "")
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	await _fresh_water_states()

## ---- THE FRESH WATER MORALE TERM -- `morale_fresh_water`, never negative and never a cause.
const FRESH_WATER_CONTRIB := 0.005
const FRESH_WATER_LABEL := "fresh water"
const FRESH_WATER_VALUE_TEXT := "+0.5%"

func _fresh_water_states() -> void:
	var wet := BandFx.band_fixture()
	wet["entity"] = COHESION_BAND_ENTITY
	wet["morale_cohesion"] = 0.0
	wet["morale_fresh_water"] = FRESH_WATER_CONTRIB
	h._hud.show_unit_selection(wet)
	await h._settle()
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	await h._settle()
	var expected := "%s%s %s  %s" % [DetailFormat.MORALE_BREAKDOWN_INDENT,
		DetailFormat.MORALE_CONTRIB_POSITIVE_GLYPH, FRESH_WATER_VALUE_TEXT, FRESH_WATER_LABEL]
	h._assert_hud("a band beside fresh water itemizes `%s`" % expected.strip_edges(),
		_kit_breakdown_line(_popover_text(), FRESH_WATER_LABEL) == expected)
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	var dry := wet.duplicate(true)
	dry["morale_fresh_water"] = 0.0
	h._hud.show_unit_selection(dry)
	await h._settle()
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	await h._settle()
	h._assert_hud("a band with zero fresh water term draws no fresh water row",
		_kit_breakdown_line(_popover_text(), FRESH_WATER_LABEL) == "")
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	await _leadership_states()

## ---- THE LEADERSHIP MORALE TERM (#710) -- `morale_leadership`, signed: a leader whose orders are met
## earns trust, one whose orders fall short (or whose people go hungry) loses it. Zero for a leaderless band.
const LEADERSHIP_GAIN := 0.008
const LEADERSHIP_LOSS := -0.012
const LEADERSHIP_LEADER_NAME := "Orrin"
const LEADER_KIND_CHIEF := 1
const LEADER_KIND_COUNCIL := 2

func _leadership_states() -> void:
	var led := _low_morale_band_fixture()
	led["entity"] = COHESION_BAND_ENTITY
	led["morale_cohesion"] = 0.0
	led["morale_leadership"] = LEADERSHIP_LOSS
	led["morale_cause"] = DetailFormat.MORALE_CAUSE_LEADERSHIP
	led["leader_name"] = LEADERSHIP_LEADER_NAME
	led["leader_kind"] = LEADER_KIND_CHIEF
	h._hud.show_unit_selection(led)
	await h._settle()
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	await h._settle()
	await h._save("band_morale_leadership")
	var text := _popover_text()
	h._assert_hud("a failing chief is named on the leadership row",
		_kit_breakdown_line(text, "Orrin's orders are falling short").contains(
			DetailFormat.MORALE_CONTRIB_NEGATIVE_GLYPH))
	h._assert_hud("the recovery line says to meet the band's orders",
		text.contains(DetailFormat.RECOVERY_GUIDANCE_ORDERS))
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	var met := led.duplicate(true)
	met["morale_leadership"] = LEADERSHIP_GAIN
	met["leader_kind"] = LEADER_KIND_COUNCIL
	h._hud.show_unit_selection(met)
	await h._settle()
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	await h._settle()
	h._assert_hud("a council's met orders read `the elders' orders are being met`",
		_kit_breakdown_line(_popover_text(), "the elders' orders are being met").contains(
			DetailFormat.MORALE_CONTRIB_POSITIVE_GLYPH))
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	var leaderless := led.duplicate(true)
	leaderless["morale_leadership"] = 0.0
	h._hud.show_unit_selection(leaderless)
	await h._settle()
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	await h._settle()
	h._assert_hud("a band with zero leadership term draws no leadership row",
		_kit_breakdown_line(_popover_text(), "orders are") == "")
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)

## ---- THE MORALE WORDING FOLLOWS THE BAND'S TILE RATING (`TileHabitability`), and the recovery line
## follows the dominant cause. The sim drains a little morale on almost every terrain, so "harsh" is
## claimed only where the tile card's Habitability rating says Harsh/Hostile.
const WORDING_HARSH_CELL := Vector2i(44, 61)
const WORDING_HARSH_DRAIN := 0.0825
const WORDING_HOSPITABLE_CELL := Vector2i(30, 30)
const WORDING_HOSPITABLE_DRAIN := 0.01
const WORDING_FAIR_CELL := Vector2i(31, 30)
const WORDING_FAIR_DRAIN := 0.03
const WORDING_UNKNOWN_CELL := Vector2i(32, 30)
const WORDING_HARSH_WORD := "harsh"
const WORDING_HOSPITABLE_WORD := "Hospitable"
const WORDING_RECOVER_BARE := "Recover: Scout · Hunt"

## A morale-concerning band standing on `cell`, its drawer terrain named `label`, dying of `cause`.
func _wording_band(cell: Vector2i, label: String, cause: int) -> Dictionary:
	var band := _low_morale_band_fixture()
	band["entity"] = COHESION_BAND_ENTITY
	band["current_x"] = cell.x
	band["current_y"] = cell.y
	band["morale_cause"] = cause
	band["tile_info"]["terrain_label"] = label
	# The card's own Habitability chip reads the same drain the band's wording does.
	var drains := {WORDING_HARSH_CELL: WORDING_HARSH_DRAIN, WORDING_HOSPITABLE_CELL: WORDING_HOSPITABLE_DRAIN,
		WORDING_FAIR_CELL: WORDING_FAIR_DRAIN}
	if drains.has(cell):
		band["tile_info"]["habitability"] = drains[cell]
	else:
		band["tile_info"].erase("habitability")
	return band

## Select `band`, then return [headline vitals text, opened morale popover text, its issue cards' text].
func _wording_read(band: Dictionary) -> Array[String]:
	h._hud.show_unit_selection(band)
	await h._settle()
	var vitals := String(h._hud.occupant_detail.get_parsed_text())
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	await h._settle()
	var popover := _popover_text()
	var cards := _cards_text()
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	return [vitals, popover, cards]

func _morale_wording_states() -> void:
	h._hud.update_tile_habitability({
		WORDING_HARSH_CELL: WORDING_HARSH_DRAIN, WORDING_HOSPITABLE_CELL: WORDING_HOSPITABLE_DRAIN,
		WORDING_FAIR_CELL: WORDING_FAIR_DRAIN})
	# HARSH ground keeps the word, and its recovery line sends the band somewhere better.
	var harsh: Array[String] = await _wording_read(
		_wording_band(WORDING_HARSH_CELL, "Karst Cavern Mouth", DetailFormat.MORALE_CAUSE_TERRAIN))
	h._assert_hud("a band on Harsh ground says no cause in the headline (#1008): the card says `Harsh terrain` with the tile chip and Move",
		not harsh[0].contains("harsh terrain") and harsh[2].contains("Harsh terrain")
		and harsh[2].contains("Karst Cavern Mouth") and harsh[2].contains(HudVitalsVocab.ACTION_MOVE_LABEL))
	h._assert_hud("…and in the breakdown row, with `harsh climate`",
		harsh[1].contains("harsh terrain (Karst Cavern Mouth)") and harsh[1].contains("harsh climate"))
	h._assert_hud("…and its recovery line still says move to Hospitable ground",
		harsh[1].contains(DetailFormat.RECOVERY_GUIDANCE_PREFIX + DetailFormat.RECOVERY_GUIDANCE_MOVE))
	# The open Morale card with its Move action, as a frame (#1008).
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	await h._settle()
	await h._save("band_morale_card_move")
	h._assert_hud("the harsh-ground Morale popover opens on a WARN or DANGER card with a Move button",
		_popover_cards().size() == 1 and _cards_text().contains(HudVitalsVocab.ACTION_MOVE_LABEL))
	_click_disclosure(BAND_DISCLOSURE_MORALE_COHESION)
	# HOSPITABLE ground: plain words, no move clause.
	var hospitable: Array[String] = await _wording_read(
		_wording_band(WORDING_HOSPITABLE_CELL, "Alluvial Plain", DetailFormat.MORALE_CAUSE_TERRAIN))
	await h._save("band_morale_hospitable")
	h._assert_hud("a band on Hospitable ground: no cause in the headline; the card reads `Terrain` + chip and offers no Move",
		not hospitable[0].contains("Alluvial") and hospitable[2].contains("Terrain")
		and hospitable[2].contains("Alluvial Plain") and not hospitable[2].contains(HudVitalsVocab.ACTION_MOVE_LABEL))
	h._assert_hud("…and never `harsh` in the headline",
		not hospitable[0].contains(WORDING_HARSH_WORD))
	h._assert_hud("…its breakdown rows read `terrain (Alluvial Plain)` and `climate`",
		hospitable[1].contains("terrain (Alluvial Plain)") and hospitable[1].contains("climate"))
	h._assert_hud("…and never `harsh` in the breakdown",
		not hospitable[1].contains(WORDING_HARSH_WORD))
	h._assert_hud("…its recovery line drops the move clause (`%s`)" % WORDING_RECOVER_BARE,
		hospitable[1].contains(WORDING_RECOVER_BARE) and not hospitable[1].contains(WORDING_HOSPITABLE_WORD))
	# FAIR ground: plain words, but the move clause stays (only Hospitable ground is already the answer).
	var fair: Array[String] = await _wording_read(
		_wording_band(WORDING_FAIR_CELL, "Prairie Steppe", DetailFormat.MORALE_CAUSE_TERRAIN))
	h._assert_hud("a band on Fair ground: the card reads plain `Terrain` + chip, not harsh, and still offers Move",
		not fair[0].contains("Prairie") and fair[2].contains("Terrain") and fair[2].contains("Prairie Steppe")
		and not fair[2].contains("Harsh") and fair[2].contains(HudVitalsVocab.ACTION_MOVE_LABEL))
	h._assert_hud("…and is still told to move to Hospitable ground",
		fair[1].contains(DetailFormat.RECOVERY_GUIDANCE_MOVE))
	# NO RATING published: never claim harsh without evidence.
	var unknown: Array[String] = await _wording_read(
		_wording_band(WORDING_UNKNOWN_CELL, "Prairie Steppe", DetailFormat.MORALE_CAUSE_TERRAIN))
	h._assert_hud("a band on a tile with no habitability reads plain, never `harsh`",
		unknown[2].contains("Prairie Steppe") and not unknown[0].contains(WORDING_HARSH_WORD)
		and not unknown[1].contains(WORDING_HARSH_WORD) and not unknown[2].contains("Harsh"))
	# COHESION cause on Hospitable ground: split, never "move to Hospitable ground".
	var crowded := _wording_band(WORDING_HOSPITABLE_CELL, "Alluvial Plain", DetailFormat.MORALE_CAUSE_COHESION)
	crowded["morale_cohesion"] = COHESION_CONTRIB
	crowded["cohesion_headcount"] = COHESION_HEADCOUNT
	crowded["cohesion_ceiling"] = COHESION_CEILING
	var split: Array[String] = await _wording_read(crowded)
	h._assert_hud("a crowded band's card offers Split, never Move",
		split[2].contains(HudVitalsVocab.ACTION_SPLIT_LABEL) and not split[2].contains(HudVitalsVocab.ACTION_MOVE_LABEL))
	h._assert_hud("a crowded band's recovery line says `split the band`",
		split[1].contains(DetailFormat.RECOVERY_GUIDANCE_PREFIX + DetailFormat.RECOVERY_GUIDANCE_SPLIT))
	h._assert_hud("…and does not send it to Hospitable ground",
		not split[1].contains(WORDING_HOSPITABLE_WORD))
	h._assert_hud("…and names no palliative beside the fix (Scout and Hunt shed no people)",
		not split[1].contains(DetailFormat.RECOVERY_GUIDANCE_TAIL))
	# CULTURE and UNREST name their own lever / none.
	var culture: Array[String] = await _wording_read(
		_wording_band(WORDING_HARSH_CELL, "Karst Cavern Mouth", DetailFormat.MORALE_CAUSE_CULTURE))
	h._assert_hud("a band far from its ancestors is told to return to them",
		culture[1].contains(DetailFormat.RECOVERY_GUIDANCE_ANCESTORS))
	var unrest: Array[String] = await _wording_read(
		_wording_band(WORDING_HARSH_CELL, "Karst Cavern Mouth", DetailFormat.MORALE_CAUSE_UNREST))
	h._assert_hud("an unrest band is told only the generic levers",
		unrest[1].contains(WORDING_RECOVER_BARE) and not unrest[1].contains(WORDING_HOSPITABLE_WORD))
	h._hud.update_tile_habitability({})

## Rendered lines the breakdown popover wraps beyond its logical ones.
func _popover_extra_wrapped_lines() -> int:
	var label := h._hud._disclosures._breakdown_popover_label as RichTextLabel
	return label.get_line_count() - _popover_text().split("\n").size()

func _belief_culture_states() -> void:
	# The drawer's content height WITHOUT the row: Beliefs is an ordinary table row, so its height over this
	# baseline says whether it wrapped.
	var base := BandFx.band_fixture()
	base["entity"] = BELIEFS_UNTIED_BAND_ENTITY
	h._hud.show_unit_selection(base)
	await h._settle()
	var height_without_row: int = h._hud.occupant_detail.get_content_height()

	# TIED: a pull on both axes, the ancestors mark, the pull sentence on the hover.
	var tied := BandFx.band_fixture()
	tied["entity"] = BELIEFS_TIED_BAND_ENTITY
	tied["culture_traits"] = _culture_vector(BELIEFS_TIED_DEVOUT, BELIEFS_TIED_TRADITIONAL)
	tied["culture_ancestor_pull"] = _culture_vector(BELIEFS_PULL_DEVOUT, BELIEFS_PULL_TRADITIONAL)
	h._hud.show_unit_selection(tied)
	await h._settle()
	await h._save("band_beliefs_tied")
	# The ancestors mark is `urn` art at render time; read it back as the glyph it stands for.
	var tied_vitals := _flat(Readout.plain_glyph_text(h._hud.occupant_detail))
	h._assert_hud("a tied band reads `%s` carrying the ancestors mark" % BELIEFS_TIED_ROW,
		tied_vitals.contains(BELIEFS_TIED_ROW)
		and tied_vitals.contains(BandOverlayRenderer.ANCESTORS_GLYPH))
	_hover_beliefs()
	h._assert_hud("…and its hover states the pull: `%s`" % BELIEFS_TIED_TOOLTIP,
		String(h._hud.occupant_detail.tooltip_text).contains(BELIEFS_TIED_TOOLTIP))
	h._assert_hud("…the row sits directly beneath Morale",
		tied_vitals.find("Morale") >= 0
		and tied_vitals.find("Morale") < tied_vitals.find(BELIEFS_ROW_KEY))
	h._assert_hud("…and fits ONE line in the drawer column",
		_beliefs_row_is_one_line(height_without_row))

	# UNTIED: the same culture, no pull — no mark, and the hover invites the player toward its dead.
	var untied := BandFx.band_fixture()
	untied["entity"] = BELIEFS_UNTIED_BAND_ENTITY
	untied["culture_traits"] = _culture_vector(BELIEFS_TIED_DEVOUT, BELIEFS_TIED_TRADITIONAL)
	h._hud.show_unit_selection(untied)
	await h._settle()
	await h._save("band_beliefs_untied")
	var untied_vitals := _flat(String(h._hud.occupant_detail.get_parsed_text()))
	h._assert_hud("an untied band reads the same row WITHOUT the ancestors mark",
		untied_vitals.contains(BELIEFS_TIED_ROW)
		and not untied_vitals.contains(BandOverlayRenderer.ANCESTORS_GLYPH))
	_hover_beliefs()
	h._assert_hud("…and its hover invites: `%s`" % BELIEFS_UNTIED_TOOLTIP,
		String(h._hud.occupant_detail.tooltip_text).contains(BELIEFS_UNTIED_TOOLTIP))

	# FLIPPED: the words follow the sign on BOTH axes.
	var flipped := BandFx.band_fixture()
	flipped["entity"] = BELIEFS_FLIPPED_BAND_ENTITY
	flipped["culture_traits"] = _culture_vector(BELIEFS_FLIPPED_DEVOUT, BELIEFS_FLIPPED_TRADITIONAL)
	flipped["culture_ancestor_pull"] = _culture_vector(-BELIEFS_PULL_DEVOUT, -BELIEFS_PULL_TRADITIONAL)
	h._hud.show_unit_selection(flipped)
	await h._settle()
	var flipped_vitals := _flat(String(h._hud.occupant_detail.get_parsed_text()))
	h._assert_hud("a secular, revisionist band reads `%s`" % BELIEFS_FLIPPED_ROW,
		flipped_vitals.contains(BELIEFS_FLIPPED_ROW))
	_hover_beliefs()
	h._assert_hud("…and its pull sentence follows the sign too: `%s`" % BELIEFS_FLIPPED_TOOLTIP,
		String(h._hud.occupant_detail.tooltip_text).contains(BELIEFS_FLIPPED_TOOLTIP))

	# NO LAYER: a band publishing an empty `culture_traits` draws no row (never a row of zeros).
	var bare := BandFx.band_fixture()
	bare["entity"] = BELIEFS_UNTIED_BAND_ENTITY
	bare["culture_traits"] = []
	h._hud.show_unit_selection(bare)
	await h._settle()
	h._assert_hud("a band with no culture layer draws NO Beliefs row",
		_beliefs_row_count(String(h._hud.occupant_detail.get_parsed_text())) == 0)

	# RIVAL: Beliefs is our own bands' business, the Morale rule — even if the row carried values.
	var rival := _foreign_band_fixture()
	rival["culture_traits"] = _culture_vector(BELIEFS_TIED_DEVOUT, BELIEFS_TIED_TRADITIONAL)
	h._hud.show_unit_selection(rival)
	await h._settle()
	h._assert_hud("a rival band draws NO Beliefs row",
		_beliefs_row_count(String(h._hud.occupant_detail.get_parsed_text())) == 0)
	await _beliefs_place_states()
	await _break_away_states()
	await _culture_drift_states()
	await _culture_pressure_states()
	h._hud.show_unit_selection(BandFx.band_fixture())
	await h._settle()

## THE BELIEFS PULL-DOWN (Beliefs ▸): the band's sacred site with its strength bar, how it holds the band, and the
## stronger places of the player's other bands (bar, hexes + compass, join wording, a clickable `show ▸`). Needles are LITERALS, not the format under test.
const PLACE_HERE_ID := 61
## The disclosure key the Beliefs row registers: `beliefs:<entity>` (entity = 970 + band id in `_place_band`).
const PLACE_DISCLOSURE := "beliefs:1031"
const PLACE_FEN_ID := 62
const PLACE_NIGHT_ID := 63
const PLACE_LOW_ID := 64
const PLACE_HERE_TILE := Vector2i(38, 38)
const PLACE_FEN_TILE := Vector2i(40, 37)
const PLACE_LOW_TILE := Vector2i(10, 10)
const PLACE_HERE_DEAD := 14.4
const PLACE_FEN_DEAD := 40.0
const PLACE_LOW_DEAD := 5.0
const PLACE_RELAY_UNREACHED := 255
const PLACE_HERE_WEIGHT := 0.55
const PLACE_FEN_WEIGHT := 0.9
const PLACE_LOW_WEIGHT := 0.1
const PLACE_NEEDLE_OWN := "Honours its sacred site hallowed [show ▸]"
const PLACE_NEEDLE_NEAR := "Keeps the band devout and traditional, and lifts morale while it stays close."
const PLACE_NEEDLE_KIN := "Close to it through kin camped between — keeps the band devout and traditional."
const PLACE_NEEDLE_UNREACHED := "Far from its sacred site — morale is slipping."
const PLACE_NEEDLE_STRONGER := "Fenwatch tribe's sacred site holy 3 hexes E [show ▸]"
const PLACE_NEEDLE_JOIN_TRIBE := "Camp beside it to join the Fenwatch tribe."
const PLACE_NEEDLE_JOIN_WITH := "Camp beside it to form a tribe with Fenwatch and 1 other band."
const PLACE_NEEDLE_NONE := "No sacred site yet — it forms where the band buries its people."
const PLACE_NEEDLE_LOW := "Lowmarsh"
const PLACE_BANNED_WORDS: Array[String] = ["dead", "walking reach", "near", "+0.", "ancestors", "urn", "anchor", "hops"]
const PLACE_TOOLTIP := "Sacred site grows stronger as a band buries its people there,\nholds gatherings there or raises a monument on it."
const PLACE_MORE_PLACES := 5
const PLACE_MORE_NEEDLE := "+2 more places"

func _place_band(band_id: int, band_name: String, tile: Vector2i, tribe_name: String, weight: float = PLACE_FEN_WEIGHT) -> Dictionary:
	var band := BandFx.band_fixture()
	band.merge({"name": band_name, "band_id": band_id, "entity": 970 + band_id, "has_belief_anchor": true,
		"belief_anchor_x": tile.x, "belief_anchor_y": tile.y, "tribe_name": tribe_name,
		"belief_relay_hops": 0, "current_x": tile.x, "current_y": tile.y, "pos": [tile.x, tile.y],
		"belief_anchor_weight": weight}, true)
	return band

func _beliefs_place_states() -> void:
	var here := _place_band(PLACE_HERE_ID, "Fernhollow", PLACE_HERE_TILE, "", PLACE_HERE_WEIGHT)
	here["culture_traits"] = _culture_vector(BELIEFS_TIED_DEVOUT, BELIEFS_TIED_TRADITIONAL)
	here["culture_ancestor_pull"] = _culture_vector(BELIEFS_PULL_DEVOUT, BELIEFS_PULL_TRADITIONAL)
	var fen := _place_band(PLACE_FEN_ID, "Fenwatch", PLACE_FEN_TILE, "Fenwatch tribe")
	var night := _place_band(PLACE_NIGHT_ID, "Nightbrook", PLACE_FEN_TILE, "Fenwatch tribe")
	var low := _place_band(PLACE_LOW_ID, "Lowmarsh", PLACE_LOW_TILE, "", PLACE_LOW_WEIGHT)
	h._hud.update_tile_beliefs({PLACE_HERE_TILE: PLACE_HERE_DEAD, PLACE_FEN_TILE: PLACE_FEN_DEAD,
		PLACE_LOW_TILE: PLACE_LOW_DEAD})
	var roster: Array = [here, fen, night, low]

	# (a) direct, one stronger place held by a formed tribe; the weaker place stays unmentioned.
	h._hud.update_band_alerts(roster)
	h._hud.show_unit_selection(here)
	await h._settle()
	_click_disclosure(PLACE_DISCLOSURE)
	await h._settle()
	await h._save("band_beliefs_place_direct")
	var direct := _flat(_popover_text())
	h._assert_hud("Beliefs ▸ direct: own bar + show link, the direct line, the formed tribe's stronger place with bar, hexes, join wording (%s)" % direct,
		_popover_markup().contains(MeterBarArt.PATH_PREFIX) and not _popover_markup().contains("▰")
		and direct.contains(PLACE_NEEDLE_OWN) and direct.contains(PLACE_NEEDLE_NEAR)
		and direct.contains(PLACE_NEEDLE_STRONGER) and direct.contains(PLACE_NEEDLE_JOIN_TRIBE)
		and not direct.contains(PLACE_NEEDLE_LOW)
		and direct.find(PLACE_NEEDLE_OWN) < direct.find(PLACE_NEEDLE_NEAR)
		and direct.find(PLACE_NEEDLE_NEAR) < direct.find(PLACE_NEEDLE_STRONGER)
		and direct.find(PLACE_NEEDLE_STRONGER) < direct.find(PLACE_NEEDLE_JOIN_TRIBE))
	var banned_hit := ""
	for word in PLACE_BANNED_WORDS:
		if direct.to_lower().contains(word):
			banned_hit = word
	h._assert_hud("Beliefs ▸ never says a raw count or a code word (hit: `%s`)" % banned_hit, banned_hit == "")
	var popover_label := h._hud._disclosures._breakdown_popover_label as RichTextLabel
	h._assert_hud("Beliefs ▸ popover hover explains what grows sacred site", popover_label.tooltip_text == PLACE_TOOLTIP)
	# `[show ▸]` is clickable: it reaches the relay with the tile and the HOLDER band's entity.
	var shown: Array = []
	h._hud._disclosures.set_belief_show(func(x: int, y: int, holder: int) -> void: shown.append([x, y, holder]))
	for show_meta in _show_metas(_popover_markup()):
		popover_label.meta_clicked.emit(show_meta)
	h._assert_hud("show ▸ names the band's own tile and the stronger place's lowest-id holder (%s)" % str(shown),
		shown == [[PLACE_HERE_TILE.x, PLACE_HERE_TILE.y, 970 + PLACE_HERE_ID],
			[PLACE_FEN_TILE.x, PLACE_FEN_TILE.y, 970 + PLACE_FEN_ID]])
	_click_disclosure(PLACE_DISCLOSURE)

	# The same stronger place with its holders NOT in one formed tribe names the lowest-id band.
	var untribed: Array = [here, _place_band(PLACE_FEN_ID, "Fenwatch", PLACE_FEN_TILE, ""),
		_place_band(PLACE_NIGHT_ID, "Nightbrook", PLACE_FEN_TILE, "Fenwatch tribe")]
	h._hud.update_band_alerts(untribed)
	h._hud.show_unit_selection(here)
	await h._settle()
	var untribed_lines: Array[String] = h._hud._banddetail._stronger_place_lines(here, true, 14)
	h._assert_hud("a place whose holders are not one formed tribe is named for its lowest-id band",
		untribed_lines.size() == 2 and untribed_lines[0].contains("Fenwatch and 1 other band's sacred site")
		and untribed_lines[1].contains(PLACE_NEEDLE_JOIN_WITH))

	# More than three stronger places: three lines, then `+N more places`.
	var crowd: Array = [here]
	for index in range(PLACE_MORE_PLACES):
		var crowd_tile := Vector2i(50 + index, 50)
		crowd.append(_place_band(80 + index, "Crowd%d" % index, crowd_tile, ""))
	var crowd_beliefs := {PLACE_HERE_TILE: PLACE_HERE_DEAD}
	for index in range(PLACE_MORE_PLACES):
		crowd_beliefs[Vector2i(50 + index, 50)] = PLACE_FEN_DEAD + index
	h._hud.update_tile_beliefs(crowd_beliefs)
	h._hud.update_band_alerts(crowd)
	var crowd_lines: Array[String] = h._hud._banddetail._stronger_place_lines(here, true, 14)
	h._assert_hud("five stronger places: three lines then `+2 more places`, strongest first",
		crowd_lines.size() == 7 and crowd_lines[6].contains(PLACE_MORE_NEEDLE)
		and crowd_lines[0].contains("Crowd4's sacred site"))
	h._hud.update_tile_beliefs({PLACE_HERE_TILE: PLACE_HERE_DEAD, PLACE_FEN_TILE: PLACE_FEN_DEAD,
		PLACE_LOW_TILE: PLACE_LOW_DEAD})
	h._hud.update_band_alerts(roster)

	# (b) out of reach: the amber line.
	var unreached := here.duplicate(true)
	unreached["belief_relay_hops"] = PLACE_RELAY_UNREACHED
	h._hud.show_unit_selection(unreached)
	await h._settle()
	_click_disclosure(PLACE_DISCLOSURE)
	await h._settle()
	await h._save("band_beliefs_place_unreached")
	h._assert_hud("Beliefs ▸ unreached reads `%s`, in the warning ink" % PLACE_NEEDLE_UNREACHED,
		_flat(_popover_text()).contains(PLACE_NEEDLE_UNREACHED)
		and _popover_markup().contains("[color=#%s]%s" % [HudStyle.WARN_HEX, PLACE_NEEDLE_UNREACHED]))
	_click_disclosure(PLACE_DISCLOSURE)

	# (b2) tied in through kin: the middle line.
	var via_kin := here.duplicate(true)
	via_kin["belief_relay_hops"] = 2
	h._hud.show_unit_selection(via_kin)
	await h._settle()
	_click_disclosure(PLACE_DISCLOSURE)
	await h._settle()
	h._assert_hud("Beliefs ▸ through kin reads `%s`" % PLACE_NEEDLE_KIN, _flat(_popover_text()).contains(PLACE_NEEDLE_KIN))
	_click_disclosure(PLACE_DISCLOSURE)

	# (c) no sacred site: the invitation, no own line.
	var bare_place := here.duplicate(true)
	bare_place["has_belief_anchor"] = false
	h._hud.update_band_alerts([bare_place, fen, night])
	h._hud.show_unit_selection(bare_place)
	await h._settle()
	_click_disclosure(PLACE_DISCLOSURE)
	await h._settle()
	await h._save("band_beliefs_place_none")
	var none_text := _flat(_popover_text())
	h._assert_hud("Beliefs ▸ with no place: the invitation, the stronger place, no pull line (%s)" % none_text,
		none_text.contains(PLACE_NEEDLE_NONE) and none_text.contains("Fenwatch tribe's sacred site")
		and not none_text.contains("Honours"))
	_click_disclosure(PLACE_DISCLOSURE)
	h._hud.update_tile_beliefs({})
	h._hud.update_band_alerts([BandFx.band_fixture()])
	h._hud.clear_selection()
	await h._settle()

## THE CONTACT-DRIFT MARK (issue #702): a violet arrow at the end of the Beliefs value while a FOREIGN
## band pulls this band's culture, and one hover sentence naming the band, its people and the pole.
const DRIFT_BAND_ENTITY := 917
const DRIFT_SOURCE_BAND_ID := 7102
const DRIFT_SOURCE_NAME := "Red Hill"
const DRIFT_SOURCE_FACTION := 1
const DRIFT_PEOPLE_NAME := "Ashfolk"
const DRIFT_UNKNOWN_SOURCE_BAND_ID := 7103
const DRIFT_AXIS_OPEN_CLOSED := 1
const DRIFT_AXIS_LABEL := "Open \u2194 Closed"
const DRIFT_DELTA := -0.02
const DRIFT_DELTA_ROUNDS_TO_ZERO := 0.004
const DRIFT_SENTENCE := "Drifting toward the Red Hill band (Ashfolk) \u2014 Open +0.02/turn."
const DRIFT_SENTENCE_CLOSED := "Closed +0.02/turn."
const DRIFT_SENTENCE_UNKNOWN := "Drifting toward another band \u2014 Open +0.02/turn."
const DRIFT_SENTENCE_NEEDLE := "Drifting toward"

func _drift_band_fixture(source_band: int, delta: float) -> Dictionary:
	var band := BandFx.band_fixture()
	band["entity"] = DRIFT_BAND_ENTITY
	band["culture_traits"] = _culture_vector(BELIEFS_TIED_DEVOUT, BELIEFS_TIED_TRADITIONAL)
	band["culture_ancestor_pull"] = _culture_vector(BELIEFS_PULL_DEVOUT, BELIEFS_PULL_TRADITIONAL)
	band["culture_drift_source_band"] = source_band
	band["culture_drift_axis"] = DRIFT_AXIS_OPEN_CLOSED
	band["culture_drift_axis_label"] = DRIFT_AXIS_LABEL
	band["culture_drift_delta"] = delta
	return band

## Show the drifting band and return `{glyph, hover}`: whether the Beliefs value carries the arrow, and
## the sentence the Beliefs hover answers with (read the way the engine does, via the hover signal).
func _drift_probe(source_band: int, delta: float, save_as: String = "") -> Dictionary:
	h._hud.show_unit_selection(_drift_band_fixture(source_band, delta))
	await h._settle()
	if save_as != "":
		await h._save(save_as)
	var label: RichTextLabel = h._hud.occupant_detail
	var meta := HudDisclosureVocab.ROW_HOVER_META_PREFIX + HudDisclosureVocab.DETAIL_ROW_BELIEFS
	label.meta_hover_started.emit(meta)
	var hover := String(label.tooltip_text)
	label.meta_hover_ended.emit(meta)
	return {"glyph": String(label.text).contains(HudDisclosureVocab.BELIEFS_DRIFT_GLYPH), "hover": hover}

func _culture_drift_states() -> void:
	var source := BandFx.band_fixture()
	source["entity"] = DRIFT_BAND_ENTITY + 1
	source["band_id"] = DRIFT_SOURCE_BAND_ID
	source["name"] = DRIFT_SOURCE_NAME
	source["faction"] = DRIFT_SOURCE_FACTION
	h._hud._band_labor.set_foreign_bands([source])
	FactionNames.update([{"faction": DRIFT_SOURCE_FACTION, "name": DRIFT_PEOPLE_NAME}])
	var pulled := await _drift_probe(DRIFT_SOURCE_BAND_ID, DRIFT_DELTA, "band_culture_drift")
	h._assert_hud("a foreign pull puts the arrow on the Beliefs value, and the hover names band, people and pole",
		bool(pulled["glyph"]) and String(pulled["hover"]).contains(DRIFT_SENTENCE))
	h._assert_hud("…the arrow is in the belief violet, after the urn",
		String(h._hud.occupant_detail.text).contains("[color=#%s]%s[/color]" % [
			HudStyle.BELIEF.to_html(false), HudDisclosureVocab.BELIEFS_DRIFT_GLYPH]))
	h._assert_hud("…and no drift LINE is drawn any more",
		not _flat(String(h._hud.occupant_detail.get_parsed_text())).contains(DRIFT_SENTENCE_NEEDLE))
	var flipped := await _drift_probe(DRIFT_SOURCE_BAND_ID, -DRIFT_DELTA)
	h._assert_hud("…a positive delta names the axis's other pole: `%s`" % DRIFT_SENTENCE_CLOSED,
		String(flipped["hover"]).contains(DRIFT_SENTENCE_CLOSED))
	var unnamed := await _drift_probe(DRIFT_UNKNOWN_SOURCE_BAND_ID, DRIFT_DELTA)
	h._assert_hud("an unresolvable source reads `%s`, no raw id" % DRIFT_SENTENCE_UNKNOWN,
		bool(unnamed["glyph"]) and String(unnamed["hover"]).contains(DRIFT_SENTENCE_UNKNOWN)
			and not String(unnamed["hover"]).contains(str(DRIFT_UNKNOWN_SOURCE_BAND_ID)))
	FactionNames.reset()
	var no_people := await _drift_probe(DRIFT_SOURCE_BAND_ID, DRIFT_DELTA)
	h._assert_hud("a band whose people cannot be named drops the parenthetical, never a `Faction N`",
		String(no_people["hover"]).contains("Drifting toward the Red Hill band \u2014 Open +0.02/turn.")
			and not String(no_people["hover"]).contains("("))
	var zero := await _drift_probe(DRIFT_SOURCE_BAND_ID, DRIFT_DELTA_ROUNDS_TO_ZERO)
	h._assert_hud("a pull that rounds to +0.00 shows NO arrow and NO sentence",
		not bool(zero["glyph"]) and not String(zero["hover"]).contains(DRIFT_SENTENCE_NEEDLE))
	var none := await _drift_probe(HudConst.NO_BAND_ID, 0.0)
	h._assert_hud("source 0 shows neither",
		not bool(none["glyph"]) and not String(none["hover"]).contains(DRIFT_SENTENCE_NEEDLE))
	h._hud._band_labor.set_foreign_bands([])

## CULTURE PRESSURE (#820): the lines under the Beliefs row. One band, three rows - phase 1 not close,
## phase 2 with a clock, phase 3 - plus a fourth and fifth to prove the 3-line cap and `+2 more`.
const PRESSURE_BAND_ENTITY := 940
const PRESSURE_PEOPLES := [
	{"faction": 11, "name": "Ashfolk"}, {"faction": 12, "name": "Reedwalkers"},
	{"faction": 13, "name": "Tidecallers"}, {"faction": 14, "name": "Stonekin"},
	{"faction": 15, "name": "Dunemen"},
]
const PRESSURE_ROWS := [
	{"faction": 11, "pressure": 1.8, "phase": 1, "close": false, "turns_to_next": 0},
	{"faction": 12, "pressure": 2.4, "phase": 2, "close": true, "turns_to_next": 6},
	{"faction": 13, "pressure": 3.1, "phase": 3, "close": true, "turns_to_next": 0},
	{"faction": 14, "pressure": 1.2, "phase": 1, "close": true, "turns_to_next": 9},
	{"faction": 15, "pressure": 1.1, "phase": 1, "close": true, "turns_to_next": 0},
]
const PRESSURE_BELIEFS_KEY := "beliefs:%d"
## The three shown cards' tones, strongest-first as the sim sorts: far (info), asked (warn), forced (danger).
const PRESSURE_CARD_TONES := ["info", "warn", "danger"]

func _culture_pressure_states() -> void:
	FactionNames.update(PRESSURE_PEOPLES)
	var calm := BandFx.band_fixture()
	calm["entity"] = PRESSURE_BAND_ENTITY
	calm["culture_traits"] = _culture_vector(BELIEFS_TIED_DEVOUT, BELIEFS_TIED_TRADITIONAL)
	var band := calm.duplicate(true)
	band["culture_pressures"] = PRESSURE_ROWS.duplicate(true)
	h._hud.show_unit_selection(band)
	await h._settle()
	# #1008: the pressure is NO line under the Beliefs row; the row wears its worst-tone mark (a pulsing
	# danger one, count 5: 3 cards + 2 hidden) and the popover opens on one card per pulling people.
	var plain := _flat(String(h._hud.occupant_detail.get_parsed_text()))
	h._assert_hud("culture pressure: no pressure sentence is printed under the Beliefs row",
		not plain.contains("Pulled by") and not plain.contains("Wants to join") and not plain.contains("forced to join"))
	h._assert_hud("...the Beliefs row wears the worst tone's (danger) mark with its count",
		String(h._hud.occupant_detail.text).contains("[color=#%s]%d[/color]" % [HudStyle.DANGER_HEX, PRESSURE_ROWS.size()]))
	_click_disclosure(PRESSURE_BELIEFS_KEY % PRESSURE_BAND_ENTITY)
	await h._settle()
	await h._save("band_culture_pressure")
	h._assert_hud("culture pressure: the cards-only popover stays at least CARD_WIDTH wide",
		h._hud._disclosures._breakdown_popover.size.x >= int(HudVitalsVocab.CARD_WIDTH))
	var cards := _popover_cards()
	var tones: Array = cards.map(func(c): return String(c.get_meta("vitals_issue_tone")))
	h._assert_hud("culture pressure: three cards, tones info / warn / danger (got %s)" % str(tones),
		tones == PRESSURE_CARD_TONES)
	var text := _flat(_cards_text())
	h._assert_hud("phase 1 not close: `Pulled by Ashfolk`, x1.8, the `too different to join` chip",
		text.contains("Pulled by Ashfolk") and text.contains("×1.8") and text.contains(HudVitalsVocab.CHIP_TOO_DIFFERENT))
	h._assert_hud("phase 2 names the people, the factor and the forced-join clock",
		text.contains("Wants to join Reedwalkers") and text.contains("×2.4") and text.contains("forced in 6 turns"))
	h._assert_hud("phase 3 says it will be forced, with its factor",
		text.contains("Will be forced to join Tidecallers") and text.contains("×3.1"))
	h._assert_hud("a fourth and fifth row collapse to a `+2 more` chip, not drawn",
		text.contains("+2 more") and not text.contains("Stonekin") and not text.contains("Dunemen"))
	var pip_card: Control = cards[1]
	h._assert_hud("the asked card carries its clock as pips",
		_has_graph_mode(pip_card, VitalsIssueGraph.Mode.PIPS))
	_click_disclosure(PRESSURE_BELIEFS_KEY % PRESSURE_BAND_ENTITY)
	var none := BandFx.band_fixture()
	none["entity"] = PRESSURE_BAND_ENTITY
	none["culture_traits"] = _culture_vector(BELIEFS_TIED_DEVOUT, BELIEFS_TIED_TRADITIONAL)
	none["culture_pressures"] = [{"faction": 11, "pressure": 0.4, "phase": 0, "close": false, "turns_to_next": 0}]
	h._hud.show_unit_selection(none)
	await h._settle()
	h._assert_hud("a phase-0 row draws no issue",
		VitalsIssues.beliefs_issues(none).is_empty()
		and not _flat(String(h._hud.occupant_detail.get_parsed_text())).contains("Pulled by"))
	FactionNames.reset()

func _has_graph_mode(node: Node, mode: int) -> bool:
	if node is VitalsIssueGraph and (node as VitalsIssueGraph).mode == mode:
		return true
	for child in node.get_children():
		if _has_graph_mode(child, mode):
			return true
	return false

## THE BREAK-AWAY WARNING (#702): `Beliefs  devout · traditional · may break away`, the clause in the
## warning ink and the Beliefs hover one sentence longer. A flag false draws none.
const BREAK_AWAY_BAND_ENTITY := 918
const BREAK_AWAY_CLAUSE_ROW := "devout · traditional · may break away"

func _break_away_states() -> void:
	var risky := BandFx.band_fixture()
	risky["entity"] = BREAK_AWAY_BAND_ENTITY
	risky["culture_traits"] = _culture_vector(BELIEFS_TIED_DEVOUT, BELIEFS_TIED_TRADITIONAL)
	risky["culture_break_away_risk"] = true
	h._hud.show_unit_selection(risky)
	await h._settle()
	await h._save("band_beliefs_break_away")
	var risky_vitals := _flat(String(h._hud.occupant_detail.get_parsed_text()))
	h._assert_hud("a band flagged at risk reads `Beliefs … %s`" % BREAK_AWAY_CLAUSE_ROW,
		risky_vitals.contains(HudDisclosureVocab.DETAIL_ROW_BELIEFS)
		and risky_vitals.contains(BREAK_AWAY_CLAUSE_ROW))
	h._assert_hud("…the clause is in the WARNING ink",
		String(h._hud.occupant_detail.text).contains("[color=#%s]%s[/color]" % [
			HudStyle.WARN_HEX, HudDisclosureVocab.BELIEFS_BREAK_AWAY_CLAUSE]))
	var hover_meta := HudDisclosureVocab.ROW_HOVER_META_PREFIX + HudDisclosureVocab.DETAIL_ROW_BELIEFS
	h._hud.occupant_detail.meta_hover_started.emit(hover_meta)
	h._assert_hud("…and the Beliefs hover gains the break-away sentence",
		String(h._hud.occupant_detail.tooltip_text).contains(HudDisclosureVocab.BELIEFS_BREAK_AWAY_TOOLTIP))
	h._hud.occupant_detail.meta_hover_ended.emit(hover_meta)
	var calm := BandFx.band_fixture()
	calm["entity"] = BREAK_AWAY_BAND_ENTITY
	calm["culture_traits"] = _culture_vector(BELIEFS_TIED_DEVOUT, BELIEFS_TIED_TRADITIONAL)
	h._hud.show_unit_selection(calm)
	await h._settle()
	h._assert_hud("a band NOT flagged draws no `may break away` clause and its hover has no such sentence",
		not _flat(String(h._hud.occupant_detail.get_parsed_text())).contains(
			HudDisclosureVocab.BELIEFS_BREAK_AWAY_CLAUSE)
		and not String(h._hud.occupant_detail.text).contains(HudDisclosureVocab.BELIEFS_BREAK_AWAY_CLAUSE))
	h._hud.occupant_detail.meta_hover_started.emit(hover_meta)
	h._assert_hud("…the calm band's hover states the values only",
		not String(h._hud.occupant_detail.tooltip_text).contains(HudDisclosureVocab.BELIEFS_BREAK_AWAY_TOOLTIP)
		and String(h._hud.occupant_detail.tooltip_text).contains(BELIEFS_UNTIED_TOOLTIP))
	h._hud.occupant_detail.meta_hover_ended.emit(hover_meta)
	h._assert_hud("…and nothing is hovered at rest",
		String(h._hud.occupant_detail.tooltip_text) == "")

## A band that HOLDS something which eats a good. Its own entity, for the disclosure key's sake.
func _standing_bill_band_fixture() -> Dictionary:
	var band := BandFx.band_fixture()
	band["entity"] = 908
	band["name"] = "Marrowdeep"
	band["id"] = band["name"]
	band["material_upkeep_need"] = [{"material_id": BILL_MATERIAL, "amount": BILL_NEED}]
	band["material_upkeep_income"] = [{"material_id": BILL_MATERIAL, "amount": BILL_INCOME}]
	band["material_store"] = [{"material_id": BILL_MATERIAL, "amount": BILL_STORE}]
	return band

func _standing_bill_states() -> void:
	var owing := _standing_bill_band_fixture()
	h._hud._band_labor._player_band = owing
	h._hud.show_unit_selection(owing)
	await h._settle()
	await h._save("band_standing_bill")
	var vitals := String(h._hud.occupant_detail.get_parsed_text())
	# **THE ROW NAMES ONE GOOD AND ITS SHELF.** The needle carries the STOCK as well as the label, so
	# it cannot be satisfied by a row that drew the key over a defaulted reading — and it names a GOOD
	# rather than a total, which is what keeps this from being the retired `Trade:` scalar rebuilt out
	# of its own replacement.
	var want := "%s %s" % [DetailFormat.format_trimmed(BILL_STORE, DetailFormat.MATERIAL_BILL_DECIMALS), BILL_MATERIAL]
	h._assert_hud("the band's Upkeep row states the good and its shelf — \"%s\"" % want,
		vitals.contains(HudDisclosureVocab.DETAIL_ROW_UPKEEP) and vitals.contains(want))
	# **AND THE RUNWAY BESIDE IT**, which is the whole second term: a shelf with no runway says how
	# much you have and never how long it lasts. 2 / (0.05 − 0.02) = 66 turns, written out here rather
	# than asked of the code under test.
	h._assert_hud("…and the runway the shelf buys against the gap (%s)"
			% DetailFormat.food_turns_text(BILL_STORE / (BILL_NEED - BILL_INCOME)),
		vitals.contains(DetailFormat.food_turns_text(BILL_STORE / (BILL_NEED - BILL_INCOME))))

	# …and the drill-down, driven through the REAL `meta_clicked` the row's own text carries.
	_click_disclosure(BAND_DISCLOSURE_UPKEEP)
	await h._settle()
	await h._save("band_standing_bill_expanded")
	var popover := _popover_text()
	h._assert_hud("the Upkeep caret opens a card headed by the good (%s)"
		% DetailFormat.material_bill_heading(BILL_MATERIAL),
		popover.contains(DetailFormat.material_bill_heading(BILL_MATERIAL)))
	# **THREE TERMS, AND THE SUMMARY STATED ONE OF THEM.** A breakdown that merely restated the row
	# would leave the question it exists for — *is this arriving as fast as it goes* — unanswered.
	for term in [
		[DetailFormat.MATERIAL_LABEL_WANTED, BILL_NEED],
		[DetailFormat.MATERIAL_LABEL_ARRIVING, BILL_INCOME],
		[DetailFormat.MATERIAL_LABEL_STORE, BILL_STORE],
	]:
		var label := String(term[0])
		var amount := DetailFormat.format_trimmed(float(term[1]), DetailFormat.MATERIAL_BILL_DECIMALS)
		h._assert_hud("…its %s term reads %s" % [label, amount],
			_kit_breakdown_line(popover, label).contains(amount))
	_click_disclosure(BAND_DISCLOSURE_UPKEEP)

	# **…AND THE SAME BAND WITH NOTHING ARRIVING**, which is what every band on the shipped sim looks
	# like: no bench finishes hurdles yet, so the Arriving term is exactly `0`. A zero income is not a
	# debit — `SourceForecast._rate_sign`'s rule, and the same one the food and fodder rows beside this
	# one have always used. The WHOLE row is compared rather than a `contains`: sign, glyph and label are
	# three separate decisions and a needle that checked one of them would pass while the other two
	# stayed wrong. Composed from the format constants and the fixture number, never by asking
	# `material_bill_row` what it thinks it prints.
	#
	# ⛔ **PNG-LESS AND UN-DRIVEN, WHICH IS NOT THE DEFAULT AND IS MEASURED.** Staged as a fourth
	# SELECTION with its own disclosure clicks, this state left `compose_band_switch_forage` — eight
	# chapters downstream — pressing its `Band:` picker into a popup that had been freed under the
	# probe, five failures deep, reproducibly. The claims here are about a PRODUCER and a FORMATTER, so
	# nothing about them needs a selection at all; asking the two directly makes the state cost the walk
	# no HUD state and no frames.
	# **A PEN'S STOCK IS WEIGHED IN PANELS** - poor hurdles hold fewer standard panels than their raw
	# count, so the build shelf and the upkeep bill read the band's `material_store_panels_*` rows and a
	# good with no such row stays raw. PNG-less: the claims are about one producer.
	var paneled := _standing_bill_band_fixture()
	paneled["material_store_panels_build"] = [{"material_id": BILL_MATERIAL, "amount": PANELS_BUILD}]
	paneled["material_store_panels_upkeep"] = [{"material_id": BILL_MATERIAL, "amount": PANELS_UPKEEP}]
	paneled["material_store"] = [{"material_id": BILL_MATERIAL, "amount": BILL_STORE},
		{"material_id": "stone", "amount": PANELS_STONE}]
	var build_stock := DetailFormat.band_material_stock(paneled, DetailFormat.StockAxis.BUILD)
	var upkeep_stock := DetailFormat.band_material_stock(paneled, DetailFormat.StockAxis.UPKEEP)
	h._assert_hud("pen stock: a build pile reads hurdles in build panels, a bill in upkeep panels, stone raw",
		is_equal_approx(float(build_stock[BILL_MATERIAL]), PANELS_BUILD)
		and is_equal_approx(float(upkeep_stock[BILL_MATERIAL]), PANELS_UPKEEP)
		and is_equal_approx(float(build_stock["stone"]), PANELS_STONE))
	var paneled_bill := DetailFormat.band_material_bill(paneled)
	h._assert_hud("pen stock: the bill's shelf is the upkeep-panel figure, not the raw count",
		paneled_bill.size() == 1 and is_equal_approx(
			float(paneled_bill[0][DetailFormat.MATERIAL_BILL_STORE_KEY]), PANELS_UPKEEP))
	var stall_asides := RungLadder._build_price_asides(
		[{"material_id": BILL_MATERIAL, "amount": PANELS_PILE}] as Array[Dictionary], build_stock, "", true,
		DetailFormat.band_material_stock(paneled, DetailFormat.StockAxis.RAW))
	h._assert_hud("pen stock: the stall clause reads raw then worth (%s)" % str(stall_asides),
		str(stall_asides).contains("you have 2 hurdles (worth 1.2)"))
	var shorts := DetailFormat.build_material_shortfalls(
		[{"material_id": BILL_MATERIAL, "amount": PANELS_PILE}] as Array[Dictionary], build_stock, 0.0)
	h._assert_hud("pen stock: a pile is short by panels held, not raw units (%s)" % str(shorts),
		shorts.size() == 1 and is_equal_approx(float(shorts[0][DetailFormat.MATERIAL_SHORT_HELD_KEY]),
			PANELS_BUILD))

	var dry := _standing_bill_band_fixture()
	dry["material_upkeep_income"] = [{"material_id": BILL_MATERIAL, "amount": BILL_INCOME_NONE}]
	var dry_want := "%s%s %s%s  %s" % [DetailFormat.MORALE_BREAKDOWN_INDENT,
		DetailFormat.MORALE_CONTRIB_POSITIVE_GLYPH,
		SourceForecast.RATE_SIGN_POSITIVE,
		DetailFormat.format_trimmed(BILL_INCOME_NONE, DetailFormat.MATERIAL_BILL_DECIMALS),
		DetailFormat.MATERIAL_LABEL_ARRIVING]
	var dry_lines: Array[String] = h._hud._disclosures.material_upkeep_breakdown_lines(dry)
	var dry_row := _kit_breakdown_line("\n".join(dry_lines), DetailFormat.MATERIAL_LABEL_ARRIVING)
	h._assert_hud("nothing arriving reads \"%s\" — a credit of zero, never a debit of it"
			% dry_want.strip_edges(), dry_row == dry_want)
	# **AND THE INK FOLLOWS THE GLYPH**, which is the third of the three and the one a parsed string
	# cannot see: `detail_bbcode` picks the tint off the ▲/▼, so the claim is made on the MARKUP that
	# renderer produces. Amber here would be the HUD warning a player about an account that is simply
	# not moving.
	h._assert_hud("…and it is tinted HEALTHY, not the WARN amber a debit takes",
		DetailFormat.detail_bbcode(dry_lines).contains(
			"[color=#%s]%s[/color]" % [HudStyle.HEALTHY_HEX, dry_want]))

	# **BOTH COUNTS, WHERE THE FIGURE IS IN PANELS**: raw first, the panel worth beside it, only when they
	# read differently. The plain-count band above is the other half of the pair.
	var worth_band := _standing_bill_band_fixture()
	worth_band["material_store_panels_upkeep"] = [{"material_id": BILL_MATERIAL, "amount": PANELS_UPKEEP}]
	h._hud._band_labor._player_band = worth_band
	h._hud.show_unit_selection(worth_band)
	await h._settle()
	var worth_parsed := String(h._hud.occupant_detail.get_parsed_text())
	h._assert_hud("pen stock: the Upkeep ROW keeps the plain raw count (too narrow for `worth`)",
		worth_parsed.contains("2 hurdles") and not worth_parsed.contains("worth"))
	await h._save("band_standing_bill_worth")
	_click_disclosure(BAND_DISCLOSURE_UPKEEP)
	await h._settle()
	await h._save("band_standing_bill_worth_expanded")
	h._assert_hud("pen stock: the popover's shelf line reads raw then worth",
		_popover_text().contains("2 (worth 1.5)"))
	_click_disclosure(BAND_DISCLOSURE_UPKEEP)

	# **THE NEGATIVE HALF — a band that owes no good draws NO row and registers NO caret.** Without it
	# both frames above pass on a producer that emits unconditionally. It is the one place this readout
	# parts company with Fodder, which keeps a dormant dash: a standing bill is a CONSEQUENCE of what
	# you have built, so there is no *"you could have this"* story a dormant form would tell.
	h._hud._band_labor._player_band = BandFx.band_fixture()
	h._hud.show_unit_selection(BandFx.band_fixture())
	await h._settle()
	h._assert_hud("a band that owes no good draws no Upkeep row at all",
		Readout.detail_excerpt(h._hud.occupant_detail.text, HudDisclosureVocab.DETAIL_ROW_UPKEEP)
			== Readout.DETAIL_EXCERPT_ABSENT)
	h._assert_hud("…and registers no caret for it either",
		not h._hud._disclosures.state().has(HudDisclosureVocab.DETAIL_ROW_UPKEEP))


## GUARD: **the Fodder summary fits the drawer column on ONE line** — the wrap this reshape exists to
## remove. It is invisible in a PNG (two lines of a rendered vitals block look exactly like two rows)
## and invisible to a `contains`, so it is MEASURED: the row's natural, unwrapped run in the label's
## own font at its own size, plus the table gutter, against the width the label was actually given.
##
## The run is cut out of the parsed text by the row that FOLLOWS it rather than by a newline, because
## `[table]` rows carry none — see `HAY_ROW_FOLLOWERS`. The label is found by the very `[url]` meta
## the Fodder row carries, so the measurement cannot be taken on some other surface's label.
func _assert_fodder_row_fits() -> void:
	var meta := HudDisclosureVocab.BREAKDOWN_TOGGLE_META_PREFIX + HAY_DISCLOSURE_FODDER
	var drawer := _find_meta_label(h._hud, meta)
	if drawer == null:
		h._fail("the Fodder wrap guard found no drawer label offering '%s'" % meta)
		return
	var text := drawer.get_parsed_text()
	var start := text.find(HAY_ROW_NEEDLE)
	if start < 0:
		h._fail("the Fodder wrap guard found no Fodder row in the drawer (got: %s)" % text)
		return
	var stop := text.length()
	for follower_variant in HAY_ROW_FOLLOWERS:
		var at := text.find(String(follower_variant), start + HAY_ROW_NEEDLE.length())
		if at > start:
			stop = mini(stop, at)
	var run := text.substr(start, stop - start)
	var font := drawer.get_theme_font(DRAWER_FONT_THEME_KEY)
	var font_size := drawer.get_theme_font_size(DRAWER_FONT_SIZE_THEME_KEY)
	var gutter := float(drawer.get_theme_constant(DRAWER_TABLE_SEPARATION_THEME_KEY))
	var needed: float = font.get_string_size(run, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x + gutter
	var available := drawer.size.x
	h._assert_hud("the Fodder summary fits the drawer on one line — \"%s\" measures %.0fpx of a %.0fpx column"
		% [run, needed, available], needed <= available)

## The open breakdown popover's text — the RENDERED disclosure, not the producer's return, so the
## assertions above cover the click, the payload stash and the popover's own restate.
## The `show ▸` metas in the popover's raw markup, in order.
func _show_metas(markup: String) -> Array[String]:
	var metas: Array[String] = []
	var marker := "[url=" + HudDisclosureVocab.BELIEFS_SHOW_META_PREFIX
	var from := markup.find(marker)
	while from >= 0:
		var start := from + "[url=".length()
		metas.append(markup.substr(start, markup.find("]", start) - start))
		from = markup.find(marker, start)
	return metas

## The issue cards (#1008) the open popover carries, in order.
func _popover_cards() -> Array:
	var box = h._hud._disclosures._breakdown_cards_box
	if box == null:
		return []
	return box.get_children().filter(func(c): return c.has_meta("vitals_issue_tone"))

## Every Label / Button text under `node`, one per line -- a card's title, figure, legend, chips, actions.
func _texts_under(node: Node) -> String:
	var out := ""
	if node is Label:
		out += (node as Label).text + "\n"
	elif node is Button:
		out += (node as Button).text + "\n"
	for child in node.get_children():
		out += _texts_under(child)
	return out

## The open popover's cards as plain text.
func _cards_text() -> String:
	var out := ""
	for card in _popover_cards():
		out += _texts_under(card)
	return out

func _popover_text() -> String:
	var label = h._hud._disclosures._breakdown_popover_label
	return "" if label == null else (label as RichTextLabel).get_parsed_text()

## The same popover as RAW BBCODE. `detail_bbcode` decides a breakdown row's ink from the sign glyph
## it carries, and `get_parsed_text` above has already thrown the `[color=…]` runs away — so a claim
## about the TINT can only be made here.
func _popover_markup() -> String:
	var label = h._hud._disclosures._breakdown_popover_label
	return "" if label == null else (label as RichTextLabel).text

## The band's kit breakdown as one string — the PRODUCER's return, read directly. The `Gear` row that
## used to open this as a popover is retired (`docs/plan_standing_upkeep.md` §4.9 item 12), so there
## is no click to cover any more; what survives is the composition, which the Production overlay's ledger
## and the compose sheet's role hint both read. `compose_rungs.gd` asks it the same way.
func _kit_breakdown_text(band: Dictionary) -> String:
	return "\n".join(h._hud._disclosures.kit_breakdown_lines(band))

## ONE kit's breakdown line out of the popover, by the kit's NAME. Split per line rather than matched
## across the whole popover, because the three lines carry the same shape and a whole-popover
## `contains` could be satisfied by the WRONG kit's row — which is the exact substitution these
## assertions exist to catch.
func _kit_breakdown_line(popover: String, label: String) -> String:
	for line in popover.split("\n"):
		if String(line).contains(label):
			return String(line)
	return ""


# ---- THE BAND'S HAY LEDGER ----------------------------------------------------------------------
# **A BARE STOCK COULD NOT ANSWER THE ONE QUESTION A KEEPER HAS.** The Fodder row read `Fodder: 100.0`
# and nothing else, so a band whose pens were quietly outgrowing their fenced footprints looked
# identical to one with hay to spare — right up until animals started dying. These states are the row
# after it grew the Food line's other three beats: the need, the harvest that answers it, and the
# runway between them.
#
# The three bands are ONE BLOCK deliberately, and the assertions below are made over all four
# line-sets AT ONCE (the covered band, the short band, the empty-store band, and a forager band that
# must sprout no row at all). A covered band checked in a frame of its own — three chapters away from
# the band that is short — is exactly the gap this arc has already lost defects into: every claim here
# is a CONTRAST, and a contrast asserted one half at a time is not asserted.

## The pen-keeping band's hay ledger, three ways. Its own entity, so the Food disclosure key cannot
## collide with the reference band's.
const HAY_BAND_ENTITY := 907

## THE SHORT BAND — the slow trap, made a number. Its pens owe 6.0 hay a turn and its Fields grow 5.0,
## so the store is draining at 1.0/turn and the need clause wears the band zone's WARN amber. The
## stock is comfortable and that is the POINT: 100 hay and 100 turns of it looks like plenty, and the
## only thing on the row that says otherwise is the pair of rates.
const HAY_NEED_SHORT := 6.0

const HAY_INCOME_SHORT := 5.0

const HAY_STORE_SHORT := 100.0

## 100 / (6.0 - 5.0) — stated as the sim's own answer, not recomputed here. The client never divides
## for this: `turnsOfFodder` comes off `larder_runway_turns`, the very function that answers
## `turnsOfFood`.
const HAY_TURNS_SHORT := 100.0

## THE COVERED BAND — the same pens on better Fields: 4.0 owed, 6.0 grown. Nothing is draining, so the
## sim publishes the NO-DRAIN SENTINEL and the row reads the infinity glyph through the identical
## renderer the Food line's `(∞)` uses. **This is the frame that proves 999 never leaks through as a
## number.**
const HAY_NEED_COVERED := 4.0

const HAY_INCOME_COVERED := 6.0

## THE EMPTY-STORE BAND — **the case the old gate hid, and the reason the gate changed.** Pens owing
## 6.0 a turn, no Fields at all, and an EMPTY hay store: `fodder_store == 0`, so a store-only gate
## rendered no Fodder row on the one band in the game that most needed one. It is the loudest state
## the row has — amber need, no growing clause, and a runway of zero.
const HAY_STORE_EMPTY := 0.0

const HAY_TURNS_EMPTY := 0.0

## The row's key, matched bare — the needle for "did the Fodder row render at all", which is the whole
## of the gate claim.
const HAY_ROW_NEEDLE := "Fodder"

## The SUMMARY as it reads once the BBCode is stripped, written as an ANSWER rather than recomposed
## from `BAND_FODDER_ROW_FORMAT` — an assertion that rebuilds the format from its own parts passes
## whatever that format says, a doubled runway and a swapped pair included. Two terms and only two:
## the stock and the runway, exactly the Food row's shape.
const HAY_SHORT_SUMMARY_NEEDLE := "Fodder: 100.0  (100 turns)"

## …and the same row on the COVERED band, whose larder is not draining: the shared infinity glyph
## where the turn count sits, through the very renderer the Food line's `(∞)` goes through.
const HAY_COVERED_SUMMARY_NEEDLE := "Fodder: 100.0  (∞)"

## **THE RETIRED INLINE RATES.** They rode the row itself — `· need 6.0/turn · growing 5.0/turn` —
## and wrapped it to two lines in the narrow drawer column. Matched on the WORDS rather than the
## numbers, so a re-tuned fixture cannot make the absence claim pass for the wrong reason.
const HAY_RETIRED_NEED_WORD := "need "

const HAY_RETIRED_INCOME_WORD := "growing"

## The two breakdown rows the pull-down carries instead, as `fodder_breakdown_lines` produces them:
## `fodder_income` in and `fodder_need` out, at the fodder account's ONE decimal. Written as answers
## for the same reason the summary is — and asserted BOTH in the popover and, negatively, against
## every produced line, since "in the disclosure" and "not on the row" are two different claims and
## an inline append satisfies only the first.
const HAY_BREAKDOWN_GROWN_NEEDLE := "▲ +5.0  Grown"

const HAY_BREAKDOWN_PENS_NEEDLE := "▼ -6.0  Pens"

## The Fodder disclosure's `[url]` meta for the hay band — what a click emits, and the needle proving
## the row registered a caret at all rather than merely rendering.
const HAY_DISCLOSURE_FODDER := "fodder:%d" % HAY_BAND_ENTITY

## The raw sentinel, which must appear on NO band's row in any spelling. `999` is infinity and
## `DetailFormat.food_turns_text` is the one place in the client that knows it.
const HAY_SENTINEL_NEEDLE := "999"

## The `RichTextLabel` theme keys the WRAP guard measures in — the label's OWN font, size and the
## gutter its `[table=2]` spends between key and value cells, never a hardcoded face: a measurement
## taken in a font the label does not draw in is not a measurement of anything.
const DRAWER_FONT_THEME_KEY := "normal_font"

const DRAWER_FONT_SIZE_THEME_KEY := "normal_font_size"

const DRAWER_TABLE_SEPARATION_THEME_KEY := "table_h_separation"

## The rows that can FOLLOW Fodder in the drawer, whichever comes first — the cut that bounds its run
## in the parsed text. `[table]` rows carry no line break into `get_parsed_text()`, so the whole vitals
## block comes back as one string and a run bounded by the wrong row measures two rows as one.
const HAY_ROW_FOLLOWERS := [HudDisclosureVocab.DETAIL_ROW_UPKEEP,
	HudDisclosureVocab.DETAIL_ROW_MORALE]

func _hay_band_fixture(store: float, need: float, income: float, turns: float) -> Dictionary:
	var band := _pen_keeper_band_fixture()
	band["entity"] = HAY_BAND_ENTITY
	band["name"] = "Harrowmoor"
	band["id"] = band["name"]
	band["fodder_store"] = store
	band["fodder_need"] = need
	band["fodder_income"] = income
	band["turns_of_fodder"] = turns
	return band

func _hay_short_band_fixture() -> Dictionary:
	return _hay_band_fixture(HAY_STORE_SHORT, HAY_NEED_SHORT, HAY_INCOME_SHORT, HAY_TURNS_SHORT)

func _hay_covered_band_fixture() -> Dictionary:
	return _hay_band_fixture(HAY_STORE_SHORT, HAY_NEED_COVERED, HAY_INCOME_COVERED,
		BandFoodStatus.UNLIMITED_TURNS)

func _hay_empty_store_band_fixture() -> Dictionary:
	return _hay_band_fixture(HAY_STORE_EMPTY, HAY_NEED_SHORT, 0.0, HAY_TURNS_EMPTY)

func _hay_ledger_states() -> void:
	# State hay-a — THE SHORT BAND. `Fodder: 100.0  (100 turns)` — the Food row's shape exactly, a
	# stock and a runway, with the two flows behind the caret. A hundred turns of fodder is a
	# comfortable-looking stock and this band is draining: what says so is the runway falling under the
	# shared thresholds, the same thing that says it on the Food line.
	h._hud.show_unit_selection(_hay_short_band_fixture())
	await h._settle()
	await h._save("band_hay_short")
	# **THE WRAP, MEASURED** — this is the state the long row wrapped in, so it is the state that has
	# to prove the new one does not.
	_assert_fodder_row_fits()

	# State hay-b — THE COVERED BAND, the same pens with Fields that out-grow them. The runway reads
	# the infinity glyph — the sim's 999 sentinel, rendered by the very function that renders the Food
	# line's, which is the whole reason there is no second constant and no second branch anywhere in
	# the client for "turns of buffer left".
	h._hud.show_unit_selection(_hay_covered_band_fixture())
	await h._settle()
	await h._save("band_hay_covered")

	# State hay-c — THE EMPTY STORE, **the band the old gate could not show.** Pens owing 6.0 a turn,
	# no fodder Fields, nothing stockpiled. `fodder_store == 0` made a store-only gate false, so the
	# row that would have said *you owe 6.0 a turn and grow none of it* never rendered — on the one
	# band in the game that had to see it. The widened gate is `has fodder OR owes a bill`, and this is
	# the second half of it.
	h._hud.show_unit_selection(_hay_empty_store_band_fixture())
	await h._settle()
	await h._save("band_hay_empty_store")

	# **FOUR LINE-SETS, ONE BLOCK.** Each claim below is a CONTRAST — draining against covered,
	# rendered against absent, in the pull-down against on the row — and a contrast checked one half at
	# a time is not checked at all: the runway alone passes on a row that always reads a number, the
	# gate alone passes on a row that renders for every band in the game. So all four bands are
	# produced here and compared against each other, and the disclosure's rows are judged in this same
	# block rather than in the open-popover frame alone — an inline append renders a perfectly
	# plausible popover beside a row that also carries the rows.
	var short_lines := _band_lines(_hay_short_band_fixture())
	var covered_lines := _band_lines(_hay_covered_band_fixture())
	var empty_lines := _band_lines(_hay_empty_store_band_fixture())
	var forager_lines := _band_lines(BandFx.band_fixture())
	h._assert_hud("the Fodder row is the Food row's two terms — stock and runway (%s)"
		% HAY_SHORT_SUMMARY_NEEDLE,
		_lines_any_contain(short_lines, HAY_SHORT_SUMMARY_NEEDLE))
	h._assert_hud("…and the covered band's runway is the shared %s, in the same two-term shape"
		% DetailFormat.FOOD_UNLIMITED_GLYPH,
		_lines_any_contain(covered_lines, HAY_COVERED_SUMMARY_NEEDLE))
	# **THE ROW STATES NO RATES AT ALL NOW.** The inline `need` / `growing` pair is what wrapped this
	# row to two lines in the drawer; claimed on every one of the four line-sets, because a rate
	# restored on one state and not another is exactly the shape a single frame misses.
	h._assert_hud("…no band states a rate on the row itself — the inline need/growing pair is gone",
		not _lines_any_contain(short_lines, HAY_RETIRED_NEED_WORD)
		and not _lines_any_contain(short_lines, HAY_RETIRED_INCOME_WORD)
		and not _lines_any_contain(covered_lines, HAY_RETIRED_NEED_WORD)
		and not _lines_any_contain(empty_lines, HAY_RETIRED_NEED_WORD))
	# **THE FLOWS ARE IN THE PULL-DOWN, AND ONLY THERE.** Registered, never appended — inline growth in
	# a fixed-height zone is what clipped the Band panel once already, which is why the negative half
	# of this claim is made over the produced LINES.
	var short_breakdown: Array[String] = h._hud._disclosures.fodder_breakdown_lines(
		_hay_short_band_fixture())
	h._assert_hud("the two flows are the disclosure's rows: %s / %s"
		% [HAY_BREAKDOWN_GROWN_NEEDLE, HAY_BREAKDOWN_PENS_NEEDLE],
		_lines_any_contain(short_breakdown, HAY_BREAKDOWN_GROWN_NEEDLE)
		and _lines_any_contain(short_breakdown, HAY_BREAKDOWN_PENS_NEEDLE))
	h._assert_hud("…and NONE of them is appended to the row's own lines",
		not _lines_any_contain(short_lines, HAY_BREAKDOWN_GROWN_NEEDLE)
		and not _lines_any_contain(short_lines, HAY_BREAKDOWN_PENS_NEEDLE))
	# **THE INVITATION IS CLAIMED ON THE RENDERED SURFACE, NOT ON THE LINES.** A producer emits plain
	# `Key: value` strings; the clickable `[url]` run is `detail_bbcode`'s, drawn from the disclosure
	# state this row registered — so the only honest place to ask whether the caret exists is the live
	# drawer, which is showing the empty-store band this block last selected (all three hay fixtures
	# share one entity, so they share one key).
	h._assert_hud("…which the row invites through the same caret meta Food uses (%s)"
		% HAY_DISCLOSURE_FODDER,
		_find_meta_label(h._hud,
			HudDisclosureVocab.BREAKDOWN_TOGGLE_META_PREFIX + HAY_DISCLOSURE_FODDER) != null)
	# **THE GATE, BOTH WAYS AT ONCE.** A band with pens, a bill and an EMPTY store must render the
	# row — that is the case the store-only gate hid — while a forager band with no animals must still
	# render none. Restoring the old gate fails the first half; deleting the gate fails the second.
	h._assert_hud("a band owing fodder with an EMPTY store still renders its Fodder row",
		_lines_any_contain(empty_lines, HAY_ROW_NEEDLE))
	# **AND THE FORAGER BAND STILL RENDERS ONE — DORMANT.** This half was the gate's other face until
	# the row went unconditional: it asserted that a band with no animals sprouted NO Fodder row, and
	# an invisible account is one a player never learns exists. The row is there now, and the claims
	# about what it looks like are the dormant block further down.
	h._assert_hud("…and a forager band with no animals renders the row DORMANT rather than not at all",
		_lines_any_contain(forager_lines, HAY_ROW_NEEDLE))
	# **AND THE SENTINEL NEVER REACHES THE GLASS.** The covered band's runway is 999 on the wire and
	# the infinity glyph on the row; a client that printed the number would look entirely plausible in
	# a PNG.
	h._assert_hud("the no-drain sentinel renders as %s, never as the raw 999"
		% DetailFormat.FOOD_UNLIMITED_GLYPH,
		_lines_any_contain(covered_lines, DetailFormat.FOOD_UNLIMITED_GLYPH)
		and not _lines_any_contain(covered_lines, HAY_SENTINEL_NEEDLE)
		and not _lines_any_contain(short_lines, HAY_SENTINEL_NEEDLE))

	# **THE BAND AND ITS PEN IN ONE FRAME.** The two readouts are the same hay bill at two scales — the
	# band's `fodder_need` is the SIM's sum of the GAPS its pens' footprints leave, and a pen row
	# states what is left of its own gap after the hay it drew — and they render on different
	# surfaces, so a frame carrying only one of them cannot show them disagreeing. **They are not the
	# same number and must not be read as a total and its parts**: the gap is not on the wire per pen,
	# so nothing here sums the pen rows into the band's. Here the Band/City
	# dock states the band's ledger while the tile drawer states the starving pen's own share of it:
	# the pen's `Fed:` row reads `⚠ 47% — 40% pasture · 7% fodder · needs 11.3 more/turn`, the band's
	# `Fodder:` row the ledger that shortfall is drawn against. **One word across both** — the pen row
	# says `fodder`, as the band's store row always has.
	var hay_panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(hay_panel)
	await h.get_tree().process_frame
	hay_panel.reservation_changed.connect(func(edge: int, size: float) -> void:
		MAIN_SCRIPT.push_hud_strip(h._hud, BAND_PANEL_RESERVER, edge, size,
			MAIN_SCRIPT.band_dock_overlays_hud(edge, size, h._hud, hay_panel)))
	# Docked RIGHT, where the Fodder row is standalone.
	hay_panel.set_dock(SIDE_RIGHT)
	hay_panel.set_active_tab(BandCityPanel.ZONE_BAND)
	h._hud.set_band_city_panel(hay_panel)
	# The band goes in through the REAL selection path, so the dock renders it exactly as a click
	# would; the herd is then lit in the tile drawer, which swaps the drawer's subject and leaves the
	# dock's band where it is. That is the whole trick of the frame — two subjects, two surfaces.
	h._hud.update_band_alerts([_hay_short_band_fixture()])
	h._hud.show_unit_selection(_hay_short_band_fixture())
	await h._settle()
	h._show_herd(HerdFx.starving_pen_herd_fixture())
	await h._settle()
	await h._save("band_hay_and_pen")
	# Release the dock and hand the reference band back, the restore idiom this chapter already uses
	# for its raid block: every state after this renders into the SAME long-lived `HudLayer`, and a
	# stranded reserved edge moves frames in later chapters for a reason unrelated to hay.
	h._hud.set_band_city_panel(null)
	hay_panel.queue_free()
	h._hud._band_labor._player_bands = []
	h._hud._band_labor._player_band = BandFx.band_fixture()
	h._hud.clear_selection()
	await h._settle()

	# State leader-header -- **WHO LEADS THE BAND, and how far it is from having one** (#859): a
	# partial bar with mixed sources (Chief 7 / 10), an empty bar, a chief and an elders' council, each
	# through the real selection path into a docked panel. The bar's label and its cells' points are
	# read off the panel's own controls; the bar must be hidden once a leader exists.
	var leader_panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(leader_panel)
	await h.get_tree().process_frame
	leader_panel.reservation_changed.connect(func(edge: int, size: float) -> void:
		MAIN_SCRIPT.push_hud_strip(h._hud, BAND_PANEL_RESERVER, edge, size,
			MAIN_SCRIPT.band_dock_overlays_hud(edge, size, h._hud, leader_panel)))
	leader_panel.set_dock(SIDE_RIGHT)
	leader_panel.set_active_tab(BandCityPanel.ZONE_BAND)
	h._hud.set_band_city_panel(leader_panel)
	# Per case: frame name, band fields, the header line's tail, the bar's label ("" = bar hidden), and
	# the points of each drawn cell (builds / splits / herd / stages / tribe, then the remainder).
	_assert_leader_face_selection(h)
	var leader_cases := [
		["leader_partial", {"leader_name": "", "leader_kind": 0, "leadership_practice": 7.0,
			"leadership_threshold": 10.0, "leadership_from_builds": 3.0,
			"leadership_from_splits": 3.0, "leadership_from_herd": 1.0,
			"leadership_from_stages": 0.0}, "", "7 / 10", [3.0, 3.0, 1.0, 3.0]],
		["leader_tribe", {"leader_name": "", "leader_kind": 0, "leadership_practice": 8.0,
			"leadership_threshold": 10.0, "leadership_from_builds": 0.0,
			"leadership_from_splits": 3.0, "leadership_from_herd": 0.0,
			"leadership_from_stages": 0.0, "leadership_from_tribe": 5.0}, "", "8 / 10", [3.0, 5.0, 2.0]],
		["leader_empty", {"leader_name": "", "leader_kind": 0, "leadership_practice": 0.0,
			"leadership_threshold": 10.0, "leadership_from_builds": 0.0,
			"leadership_from_splits": 0.0, "leadership_from_herd": 0.0,
			"leadership_from_stages": 0.0}, "", "0 / 10", [10.0]],
		["leader_chief", {"leader_name": "Orrin", "leader_kind": 1, "leadership_practice": 10.0,
			"leadership_threshold": 10.0, "leadership_from_builds": 6.0,
			"leadership_from_splits": 3.0, "leadership_from_herd": 1.0,
			"leadership_from_stages": 0.0}, "Chief Orrin", "", []],
		["leader_council", {"leader_name": "Orrin", "leader_kind": 2, "leadership_practice": 10.0,
			"leadership_threshold": 10.0, "leadership_from_builds": 0.0,
			"leadership_from_splits": 0.0, "leadership_from_herd": 0.0,
			"leadership_from_stages": 10.0}, "Elders' council — Orrin speaks", "", []],
	]
	for leader_case in leader_cases:
		var leader_band := BandFx.band_fixture()
		leader_band.merge(leader_case[1], true)
		h._hud.update_band_alerts([leader_band])
		h._hud.show_unit_selection(leader_band)
		await h._settle()
		await h._save(String(leader_case[0]))
		# The chief / leader row is one more row of the Band tab's VITALS table (`Chief:` bar + `7 / 10`
		# before a leader, `Leader:` + the name after), so it is read off the vitals label's own text.
		var vitals_nodes := _find_all_meta(leader_panel, HudWorkVocab.BAND_VITALS_LABEL_META)
		var vitals: RichTextLabel = vitals_nodes[0] if not vitals_nodes.is_empty() else null
		var vitals_plain := vitals.get_parsed_text() if vitals != null else ""
		var work_zone: Node = leader_panel.block_host(BandCityPanel.ZONE_WORK, null)
		var want_leader := String(leader_case[2])
		# The leader is its OWN BLOCK at the head of the Band tab's zone (#859), not a vitals row.
		var block_nodes := _find_all_meta(leader_panel, HudWorkVocab.BAND_LEADER_BLOCK_META)
		var block: Node = block_nodes[0] if not block_nodes.is_empty() else null
		var text_label: RichTextLabel = null
		var portrait: LeaderPortrait = null
		if block != null:
			text_label = block.find_child(HudWorkVocab.BAND_LEADER_TEXT_NAME, true, false) as RichTextLabel
			for child in block.get_children():
				if child is LeaderPortrait:
					portrait = child
		var block_raw := text_label.text if text_label != null else ""
		var block_plain := text_label.get_parsed_text() if text_label != null else ""
		h._assert_hud("%s: the leader block exists on the Band tab, once" % leader_case[0], block_nodes.size() == 1)
		h._assert_hud("%s: the leader block is the FIRST block of the zone" % leader_case[0],
			block != null and block.get_parent().get_child(0) == block
			and vitals != null and block.get_parent() == vitals.get_parent()
			and block.get_index() < vitals.get_index())
		h._assert_hud("%s: the vitals table holds no leader or chief row" % leader_case[0],
			not vitals_plain.contains("Leader") and not vitals_plain.contains("Chief")
			and not vitals.text.contains(HudFormat.CHIEF_BAR_FILLED_GLYPH))
		h._assert_hud("%s: leader block %s" % [leader_case[0], "reads '%s'" % want_leader if want_leader != "" else "shows the progress bar"],
			block_plain.contains(want_leader) if want_leader != ""
			else block_plain.contains(HudFormat.CHIEF_ROW_LABEL))
		h._assert_hud("%s: portrait is %s%s" % [leader_case[0], "empty" if want_leader == "" else "filled",
			" with the council badge" if String(leader_case[0]) == "leader_council" else ""],
			portrait != null and portrait.is_empty_slot() == (want_leader == "")
			and portrait.is_council() == (String(leader_case[0]) == "leader_council")
			and portrait.size.x >= LeaderPortrait.PORTRAIT_SIZE - 0.5)
		h._assert_hud("%s: the sub line carries no leader clause (%s)" % [leader_case[0], leader_panel._position_label.text],
			not leader_panel._position_label.text.to_lower().contains("led by"))
		var want_label := String(leader_case[3])
		var filled := 0
		for pts in (leader_case[4] as Array).slice(0, maxi((leader_case[4] as Array).size() - 1, 0)):
			filled += int(pts)
		var empty_cells := int((leader_case[4] as Array).back()) if not (leader_case[4] as Array).is_empty() else 0
		h._assert_hud("%s: Chief bar %s" % [leader_case[0], "reads '%s' with %d filled / %d empty cells" % [want_label, filled, empty_cells] if want_label != "" else "is absent"],
			(not block_raw.contains(HudFormat.CHIEF_BAR_FILLED_GLYPH) and not block_raw.contains(HudFormat.CHIEF_BAR_EMPTY_GLYPH)) if want_label == ""
			else (block_plain.contains(want_label)
				and block_raw.count(HudFormat.CHIEF_BAR_FILLED_GLYPH) == filled
				and block_raw.count(HudFormat.CHIEF_BAR_EMPTY_GLYPH) == empty_cells
				and block != null and (block as Control).tooltip_text.contains("Splits: ")))
		h._assert_hud("%s: the Work tab's sections hold no chief or leader row" % leader_case[0],
			work_zone == null or (not _scroll_text_has(work_zone, "Leader:") and not _scroll_text_has(work_zone, "Chief:")))
		# A wide line in the zone must not widen the docked card past the strip the dock reserves.
		var card_min := leader_panel._panel.get_combined_minimum_size().x
		var reserved := leader_panel.current_reservation_size()
		h._assert_hud("%s: the card's minimum width (%.0fpx) fits the docked strip (%.0fpx)"
			% [leader_case[0], card_min, reserved], card_min <= reserved)
	# State reach_* -- **A LEADER'S REACH** (#870): the line under the leader phrase (dim within reach,
	# amber over it, one tooltip), and the tribe leader's reach on the formed-tribe line and its hover.
	var reach_tribe := {"tribe_name": "Sandreach tribe", "tribe_member_names": ["Sandreach", "Harehollow", "Woodfen", "Ridgeway", "Dunmere"],
		"tribe_leader_name": "Wynne", "tribe_leader_kind": 1}
	var reach_cases := [
		["reach_within", {"leader_name": "Orrin", "leader_kind": 1, "leader_reach": 150.0, "leader_load": 32.0,
			"orders_carried_out": 1.0}, "Runs all 32 people well",
			"A chief runs about 150 people well. Past that, orders still go out, but less of each one is carried out."],
		["reach_over", {"leader_name": "Orrin", "leader_kind": 2, "leader_reach": 150.0, "leader_load": 170.0,
			"leader_orders_carried_out": 0.94}, "Runs 150 of 170 people well",
			"The council runs about 150 people well. Past that, orders still go out, but less of each one is carried out — 94% now."],
		["reach_tribe_over", reach_tribe.merged({"leader_name": "Orrin", "leader_kind": 1, "leader_reach": 150.0,
			"leader_load": 90.0, "tribe_leader_reach": 4.0, "tribe_leader_load": 5.0, "orders_carried_out": 0.9}),
			"Runs all 90 people well", "Wynne runs 4 of 5 bands well — orders past that are carried out worse"],
		["reach_chiefless_member", reach_tribe.merged({"leader_name": "", "leader_kind": 0, "leader_reach": 0.0,
			"leader_load": 0.0, "tribe_leader_reach": 4.0, "tribe_leader_load": 3.0, "orders_carried_out": 0.5}),
			"", "has no chief of its own: 50% of each order is carried out here."],
		["reach_tribe_member_over", reach_tribe.merged({"leader_name": "Orrin", "leader_kind": 1, "leader_reach": 150.0,
			"leader_load": 170.0, "leader_orders_carried_out": 0.88, "orders_carried_out": 0.7,
			"tribe_leader_reach": 4.0, "tribe_leader_load": 3.0}),
			"Runs 150 of 170 people well",
			"A chief runs about 150 people well. Past that, orders still go out, but less of each one is carried out — 88% now."],
	]
	for reach_case in reach_cases:
		var reach_band := BandFx.band_fixture()
		reach_band.merge(reach_case[1], true)
		h._hud.update_band_alerts([reach_band])
		h._hud.show_unit_selection(reach_band)
		await h._settle()
		await h._save(String(reach_case[0]))
		var reach_leader_blocks := _find_all_meta(leader_panel, HudWorkVocab.BAND_LEADER_BLOCK_META)
		var reach_text: RichTextLabel = null
		if not reach_leader_blocks.is_empty():
			reach_text = reach_leader_blocks[0].find_child(HudWorkVocab.BAND_LEADER_TEXT_NAME, true, false) as RichTextLabel
		var reach_plain := reach_text.get_parsed_text() if reach_text != null else ""
		var reach_tip := reach_text.tooltip_text if reach_text != null else ""
		var reach_tribe_blocks := _find_all_meta(leader_panel, HudWorkVocab.BAND_TRIBE_BLOCK_META)
		var reach_tribe_line: RichTextLabel = null
		if not reach_tribe_blocks.is_empty():
			reach_tribe_line = reach_tribe_blocks[0].find_child(HudWorkVocab.BAND_TRIBE_LINE_NAME, true, false) as RichTextLabel
		match String(reach_case[0]):
			"reach_within", "reach_over":
				h._assert_hud("%s: reach line '%s' and its hover" % [reach_case[0], reach_case[2]],
					reach_plain.contains(String(reach_case[2])) and reach_tip == String(reach_case[3]))
				h._assert_hud("%s: the line is %s" % [reach_case[0], "amber" if reach_case[0] == "reach_over" else "dim"],
					reach_text.text.contains(("[color=#%s]" % HudStyle.WARN.to_html(false)) if reach_case[0] == "reach_over"
						else ("[color=#%s]%s" % [HudStyle.INK_DIM.to_html(false), reach_case[2]])))
			"reach_tribe_member_over":
				h._assert_hud("reach_tribe_member_over: the band line reads its OWN 88%%, not the tribe's 70%% (%s)" % reach_tip,
					reach_plain.contains(String(reach_case[2])) and reach_tip == String(reach_case[3])
					and not reach_tip.contains("70%"))
			"reach_tribe_over":
				h._assert_hud("reach_tribe_over: band reach line + one-line tribe line stretched (%s)" % reach_tribe_line.get_parsed_text(),
					reach_plain.contains(String(reach_case[2])) and reach_tribe_line.get_line_count() == 1
					and reach_tribe_line.get_parsed_text().ends_with(" · stretched")
					and reach_tribe_line.tooltip_text.contains(String(reach_case[3])))
			_:
				h._assert_hud("reach_chiefless_member: no reach line, the chiefless-orders hover (%s)" % reach_tribe_line.tooltip_text.replace("\n", " | "),
					reach_tribe_line.tooltip_text.contains("runs all 3 bands well")
					and reach_tribe_line.tooltip_text.contains(String(reach_case[3])))
	# State tribe-* -- **THE ONE-LINE TRIBE READOUT** (#861): directly under the leader block. A formed
	# tribe shows its name and band count on every member, chiefless or not; a leader's band not yet in
	# one shows `Tribe <bar> · <phrase>`, or one dim line with no partner; a chiefless band in no tribe
	# shows nothing.
	var tribe_weights := {"origin": 3.0, "likeness": 3.0, "tie": 2.0, "belief": 1.0,
		"monument": 2.0, "acting": 1.0, "settlement": 2.0}
	var tribe_base := {"leader_name": "Orrin", "leader_kind": 1, "leadership_practice": 10.0,
		"leadership_threshold": 10.0, "leadership_from_builds": 10.0, "leadership_from_splits": 0.0,
		"leadership_from_herd": 0.0, "leadership_from_stages": 0.0, "tribe_threshold": TRIBE_THRESHOLD,
		"tribe_weights": tribe_weights}
	var tribe_chiefless_case := {"leader_name": "", "leader_kind": 0, "leadership_practice": 7.0,
		"leadership_threshold": 10.0, "leadership_from_builds": 7.0, "leadership_from_splits": 0.0,
		"leadership_from_herd": 0.0, "leadership_from_stages": 0.0, "tribe_threshold": 0.0,
		"tribe_pairs": []}
	var tribe_pairs_case := tribe_base.duplicate(true)
	tribe_pairs_case.merge({"tribe_pairs": [
		{"partner_band": 7, "partner_name": "Ridgeway", "points": 40.0,
			"contribution": {"origin": 0.0, "likeness": 2.2, "tie": 1.0, "belief": 0.0,
			"monument": 0.0, "acting": 0.0}},
		{"partner_band": 8, "partner_name": "Snowreach", "points": 70.0,
			"contribution": {"origin": 3.0, "likeness": 3.0, "tie": 2.0, "belief": 0.5,
			"monument": 0.0, "acting": 0.0}},
		{"partner_band": 9, "partner_name": "Dunmere", "points": 10.0,
			"contribution": {}},
	]}, true)
	var tribe_formed := {"tribe_name": "Sandreach tribe", "tribe_member_names": ["Sandreach", "Harehollow", "Woodfen"],
		"tribe_leader_name": "Wynne", "tribe_leader_kind": 1}
	var tribe_formed_chiefless_case := tribe_chiefless_case.duplicate(true)
	tribe_formed_chiefless_case.merge(tribe_formed, true)
	var tribe_formed_led_case := tribe_base.duplicate(true)
	tribe_formed_led_case.merge(tribe_formed, true)
	var tribe_alone_case := tribe_base.duplicate(true)
	tribe_alone_case.merge({"tribe_pairs": []}, true)
	for tribe_case in [["tribe_chiefless", tribe_chiefless_case], ["tribe_pairs", tribe_pairs_case],
			["tribe_no_partner", tribe_alone_case], ["tribe_formed_chiefless", tribe_formed_chiefless_case],
			["tribe_formed_led", tribe_formed_led_case]]:
		var tribe_band := BandFx.band_fixture()
		tribe_band.merge(tribe_case[1], true)
		h._hud.update_band_alerts([tribe_band])
		h._hud.show_unit_selection(tribe_band)
		await h._settle()
		await h._save(String(tribe_case[0]))
		var tribe_blocks := _find_all_meta(leader_panel, HudWorkVocab.BAND_TRIBE_BLOCK_META)
		var tribe_block: Node = tribe_blocks[0] if not tribe_blocks.is_empty() else null
		if String(tribe_case[0]) == "tribe_chiefless":
			h._assert_hud("tribe_chiefless: a band with no leader shows no Tribe block", tribe_blocks.is_empty())
			continue
		var leader_blocks := _find_all_meta(leader_panel, HudWorkVocab.BAND_LEADER_BLOCK_META)
		h._assert_hud("%s: one Tribe block, directly after the leader block" % tribe_case[0],
			tribe_blocks.size() == 1 and leader_blocks.size() == 1
			and tribe_block.get_parent() == leader_blocks[0].get_parent()
			and tribe_block.get_index() == leader_blocks[0].get_index() + 1)
		var tribe_line: RichTextLabel = tribe_block.find_child(HudWorkVocab.BAND_TRIBE_LINE_NAME, true, false) as RichTextLabel
		var tribe_text := tribe_line.get_parsed_text() if tribe_line != null else ""
		h._assert_hud("%s: ONE line (%s)" % [tribe_case[0], tribe_text],
			tribe_line != null and tribe_line.get_line_count() == 1
			and tribe_line.get_content_width() <= leader_panel.current_reservation_size())
		h._assert_hud("%s: the card's minimum width fits the docked strip" % tribe_case[0],
			leader_panel._panel.get_combined_minimum_size().x <= leader_panel.current_reservation_size())
		if String(tribe_case[0]).begins_with("tribe_formed"):
			h._assert_hud("%s: the formed-tribe line and its hover (%s)" % [tribe_case[0], tribe_line.tooltip_text.replace("\n", " | ")],
				tribe_text == "Tribe: Sandreach tribe · 3 bands"
				and tribe_line.tooltip_text == "Sandreach, Harehollow, Woodfen\nLed by paramount chief Wynne")
		elif String(tribe_case[0]) == "tribe_pairs":
			h._assert_hud("tribe_pairs: no partner name, a phrase, and no score (%s)" % tribe_text,
				tribe_text.begins_with("Tribe ") and tribe_text.ends_with(" · 4 turns")
				and not tribe_text.contains("/") and not tribe_text.contains("Snowreach")
				and not tribe_text.contains("Ridgeway"))
			h._assert_hud("tribe_pairs: the tooltip is the rule, what is missing, and every partner (%s)" % tribe_line.tooltip_text.replace("\n", " | "),
				tribe_line.tooltip_text == "\n".join([HudFormat.TRIBE_TOOLTIP_RULE,
				"Keep in touch and share the sacred site 4 more turns",
				"Raise a monument at the sacred site",
				"A stronger sacred site", "", "With: Snowreach, Ridgeway, Dunmere"]))
		else:
			h._assert_hud("tribe_no_partner: one dim line and the reason on hover (%s)" % tribe_text,
				tribe_text == HudFormat.TRIBE_NO_PLACE_LINE
				and tribe_line.tooltip_text == HudFormat.TRIBE_TOOLTIP_RULE + "\n" + HudFormat.TRIBE_NO_PLACE_TOOLTIP)
	# A chiefless band's pull (#870): the Tribe row shows on every band with a threshold.
	var joiner_base := tribe_chiefless_case.duplicate(true)
	joiner_base.merge({"tribe_threshold": TRIBE_THRESHOLD, "tribe_weights": tribe_weights}, true)
	# 70 of 100 banked at 3 + 3 + 2 + 0.5 = 8.5 a turn: ceil(30 / 8.5) = 4 turns.
	var joiner_pair := {"partner_band": 7, "partner_name": "Ridgeway", "points": 70.0,
		"contribution": {"origin": 3.0, "likeness": 3.0, "tie": 2.0, "belief": 0.5,
		"monument": 0.0, "acting": 0.0}}
	var joiner_led := joiner_base.duplicate(true)
	joiner_led["tribe_pairs"] = [joiner_pair.merged({"partner_has_leader": true})]
	var joiner_unled := joiner_base.duplicate(true)
	joiner_unled["tribe_pairs"] = [joiner_pair.merged({"partner_has_leader": false})]
	var joiner_alone := joiner_base.duplicate(true)
	joiner_alone["tribe_pairs"] = []
	joiner_alone["has_belief_anchor"] = true
	for joiner_case in [["tribe_joiner_partner_led", joiner_led, " · 4 turns", "Keep in touch and share the sacred site 4 more turns"],
			["tribe_joiner_needs_chief", joiner_unled, " · needs a chief", HudFormat.TRIBE_TOOLTIP_NEEDS_CHIEF],
			["tribe_joiner_no_partner", joiner_alone, "", HudFormat.TRIBE_TOOLTIP_RULE]]:
		var joiner_band := BandFx.band_fixture()
		joiner_band.merge(joiner_case[1], true)
		h._hud.update_band_alerts([joiner_band])
		h._hud.show_unit_selection(joiner_band)
		await h._settle()
		await h._save(String(joiner_case[0]))
		var joiner_blocks := _find_all_meta(leader_panel, HudWorkVocab.BAND_TRIBE_BLOCK_META)
		var joiner_line: RichTextLabel = null
		if not joiner_blocks.is_empty():
			joiner_line = joiner_blocks[0].find_child(HudWorkVocab.BAND_TRIBE_LINE_NAME, true, false) as RichTextLabel
		var joiner_text := joiner_line.get_parsed_text() if joiner_line != null else ""
		var joiner_suffix := String(joiner_case[2])
		h._assert_hud("%s: one line (%s) with the right phrase and hover" % [joiner_case[0], joiner_text],
			joiner_line != null and joiner_line.get_line_count() == 1
			and (joiner_text == HudFormat.TRIBE_ALONE_LINE if joiner_suffix == "" else joiner_text.ends_with(joiner_suffix))
			and joiner_line.tooltip_text.contains(String(joiner_case[3])))
		if String(joiner_case[0]) == "tribe_joiner_needs_chief":
			h._assert_hud("tribe_joiner_needs_chief: no turn count in the hover",
				not joiner_line.tooltip_text.contains("more turn"))
	# The no-partner REASONS (#870), read off the player's own bands: (a) no sacred site of its own, (b) a
	# other own band holds a different place (the live Fernhollow / Fenwatch case), (c) a band shares the
	# place but the two do not hold a live tie both ways (out of touch; one-way and two-band variants), (d) no
	# other band at all.
	var reason_here := joiner_base.duplicate(true)
	reason_here.merge({"name": "Fernhollow", "band_id": 61, "entity": 961,
		"has_belief_anchor": true, "belief_anchor_x": 38, "belief_anchor_y": 38, "tribe_pairs": []}, true)
	var reason_fen := BandFx.band_fixture()
	reason_fen.merge({"name": "Fenwatch", "band_id": 62, "entity": 962, "size": 90,
		"has_belief_anchor": true, "belief_anchor_x": 40, "belief_anchor_y": 37, "tribe_name": "Fenwatch tribe"}, true)
	var reason_night := BandFx.band_fixture()
	reason_night.merge({"name": "Nightbrook", "band_id": 63, "entity": 963, "size": 120,
		"has_belief_anchor": true, "belief_anchor_x": 40, "belief_anchor_y": 37}, true)
	var reason_far := BandFx.band_fixture()
	reason_far.merge({"name": "Farwatch", "band_id": 66, "entity": 966, "size": 80,
		"has_belief_anchor": true, "belief_anchor_x": 38, "belief_anchor_y": 38}, true)
	var reason_far_two := reason_far.duplicate(true)
	reason_far_two.merge({"name": "Farmere", "band_id": 67, "entity": 967}, true)
	var tie_out := {"observer_band_id": 61, "subject_band_id": 66, "strength": 0.6}
	var tie_back := {"observer_band_id": 66, "subject_band_id": 61, "strength": 0.0}
	var reason_blank := reason_night.duplicate(true)
	reason_blank.merge({"name": "Blankmere", "band_id": 64, "entity": 964, "has_belief_anchor": false}, true)
	var reason_blank_two := reason_blank.duplicate(true)
	reason_blank_two.merge({"name": "Blankfen", "band_id": 65, "entity": 965}, true)
	var reason_no_place := reason_here.duplicate(true)
	reason_no_place["has_belief_anchor"] = false
	for reason_case in [
			["tribe_reason_no_place", reason_no_place, [reason_fen], HudFormat.TRIBE_NO_PLACE_LINE, HudFormat.TRIBE_NO_PLACE_TOOLTIP],
			["tribe_reason_different_place", reason_here, [reason_fen, reason_night],
				HudFormat.TRIBE_DIFFERENT_PLACE_LINE,
				"" + HudFormat.TRIBE_TOOLTIP_RULE + "\nFernhollow honours different sacred site from your other bands — see Beliefs."],
			["tribe_reason_partner_no_place", reason_here, [reason_blank],
				"Tribe: Blankmere has no sacred site yet",
				HudFormat.TRIBE_TOOLTIP_RULE + "\n" + HudFormat.TRIBE_NO_PLACE_TOOLTIP],
			["tribe_reason_partners_no_place", reason_here, [reason_blank, reason_blank_two],
				"Tribe: 2 bands have no sacred site yet",
				HudFormat.TRIBE_TOOLTIP_RULE + "\n" + HudFormat.TRIBE_NO_PLACE_TOOLTIP + "\nWithout sacred site: Blankmere, Blankfen"],
			["tribe_reason_different_beats_none", reason_here, [reason_blank, reason_fen],
				HudFormat.TRIBE_DIFFERENT_PLACE_LINE, HudFormat.TRIBE_TOOLTIP_RULE],
			["tribe_reason_out_of_touch", reason_here, [reason_far], "Tribe: out of touch with Farwatch",
				HudFormat.TRIBE_OUT_OF_TOUCH_TOOLTIP, []],
			# One direction live is still out of touch: the tie must run both ways.
			["tribe_reason_out_of_touch_one_way", reason_here, [reason_far], "Tribe: out of touch with Farwatch",
				HudFormat.TRIBE_OUT_OF_TOUCH_TOOLTIP, [tie_out, tie_back]],
			# THE SPAN CASE: kin on this band's urn who are out of touch outrank a third band on another
			# urn (and one with no urn at all) -- the people spans two places, and out of touch still shows.
			["tribe_reason_out_of_touch_beats_different", reason_here, [reason_far, reason_fen, reason_blank],
				"Tribe: out of touch with Farwatch", HudFormat.TRIBE_OUT_OF_TOUCH_TOOLTIP, []],
			["tribe_reason_out_of_touch_two", reason_here, [reason_far, reason_far_two], "Tribe: out of touch with 2 bands",
				HudFormat.TRIBE_OUT_OF_TOUCH_TOOLTIP + "
Out of touch with: Farwatch, Farmere", []],
			["tribe_reason_alone", reason_here, [], HudFormat.TRIBE_ALONE_LINE, HudFormat.TRIBE_TOOLTIP_RULE]]:
		var reason_band := BandFx.band_fixture()
		reason_band.merge(reason_case[1], true)
		h._hud.update_connections(reason_case[5] if reason_case.size() > 5 else [])
		var reason_roster: Array = [reason_band]
		reason_roster.append_array(reason_case[2])
		h._hud.update_band_alerts(reason_roster)
		h._hud.show_unit_selection(reason_band)
		await h._settle()
		await h._save(String(reason_case[0]))
		var reason_blocks := _find_all_meta(leader_panel, HudWorkVocab.BAND_TRIBE_BLOCK_META)
		var reason_line: RichTextLabel = null
		if not reason_blocks.is_empty():
			reason_line = reason_blocks[0].find_child(HudWorkVocab.BAND_TRIBE_LINE_NAME, true, false) as RichTextLabel
		var reason_text := reason_line.get_parsed_text() if reason_line != null else ""
		h._assert_hud("%s: one line (%s), its reason on the hover (%s)" % [reason_case[0], reason_text,
			reason_line.tooltip_text.replace("\n", " | ") if reason_line != null else ""],
			reason_line != null and reason_line.get_line_count() == 1 and reason_text == String(reason_case[3])
			and reason_line.tooltip_text.contains(String(reason_case[4]))
			and (String(reason_case[0]) != "tribe_reason_different_place"
				or (reason_line.tooltip_text == String(reason_case[4])
					and reason_line.tooltip_text.split("\n").size() == 2
					and not reason_line.tooltip_text.contains("(")))
			and reason_line.get_content_width() <= leader_panel.current_reservation_size())
	h._hud.update_connections([])
	# Each suffix, off the pure statics.
	var suffix_entry := tribe_base.duplicate(true)
	var suffix_base := {"partner_name": "Snowreach", "points": 70.0, "contribution": {"origin": 3.0,
		"likeness": 3.0, "tie": 2.0, "belief": 0.5, "monument": 0.0, "acting": 0.0}}
	var suffix_forming := suffix_base.duplicate(true)
	suffix_forming["points"] = TRIBE_THRESHOLD
	var suffix_one_turn := suffix_base.duplicate(true)
	suffix_one_turn["points"] = 92.0
	# A pair earning nothing names what is missing: the monument first, then belief, then the tie.
	var suffix_monument := {"partner_name": "Snowreach", "points": 50.0, "contribution": {}}
	var belief_only_weights := {"origin": 0.0, "likeness": 0.0, "tie": 0.0, "belief": 1.0,
		"monument": 0.0, "acting": 0.0}
	var tie_only_weights := {"origin": 0.0, "likeness": 0.0, "tie": 2.0, "belief": 0.0,
		"monument": 0.0, "acting": 0.0}
	var belief_entry := tribe_base.duplicate(true)
	belief_entry["tribe_weights"] = belief_only_weights
	var tie_entry := tribe_base.duplicate(true)
	tie_entry["tribe_weights"] = tie_only_weights
	var suffix_belief := {"partner_name": "Snowreach", "points": 50.0, "contribution": {}}
	var suffix_tie := {"partner_name": "Snowreach", "points": 50.0, "contribution": {}}
	h._assert_hud("tribe suffixes: forming / 4 turns / 1 turn / monument / belief / tie",
		HudFormat.tribe_suffix(suffix_entry, suffix_forming) == "forming"
		and HudFormat.tribe_suffix(suffix_entry, suffix_base) == "4 turns"
		and HudFormat.tribe_suffix(suffix_entry, suffix_one_turn) == "1 turn"
		and HudFormat.tribe_suffix(suffix_entry, suffix_monument) == "needs a monument"
		and HudFormat.tribe_suffix(belief_entry, suffix_belief) == "needs more belief"
		and HudFormat.tribe_suffix(tie_entry, suffix_tie) == "needs a stronger tie")
	var council_view := HudFormat.band_tribe_progress({"tribe_name": "Sandreach tribe",
		"tribe_member_names": ["Sandreach", "Harehollow"], "tribe_leader_name": "Wynne", "tribe_leader_kind": 2})
	h._assert_hud("a council-led tribe reads `Led by a council of chiefs — Wynne speaks`, with a member count of 2",
		council_view["tooltip"] == "Sandreach, Harehollow\nLed by a council of chiefs — Wynne speaks"
		and council_view["line"].contains("2 bands"))
	h._assert_hud("tribe tooltip: close says Forms next turn, a tie names the partner",
		HudFormat.tribe_missing_lines(suffix_entry, suffix_forming) == ["Forms next turn"]
		and HudFormat.tribe_missing_lines(tie_entry, suffix_tie).has("A stronger tie with Snowreach"))
	h._assert_hud("a foreign or chiefless band (no threshold) has no Tribe readout",
		HudFormat.band_tribe_progress({}).is_empty())
	var tip: String = HudFormat.band_chief_progress(leader_cases[0][1]).get("tooltip", "")
	h._assert_hud("the bar's tooltip names every source with its points",
		tip.contains("Cultivate, Farm, Tame or Corral: 3") and tip.contains("Splits: 3")
		and tip.contains("Following a herd: 1") and tip.contains("Settlement stages: 0"))
	h._assert_hud("a band with no threshold (foreign) shows no bar and no leader text",
		HudFormat.band_chief_progress({}).is_empty() and HudFormat.band_leader_phrase({}) == "")
	h._hud.set_band_city_panel(null)
	leader_panel.queue_free()
	h._hud._band_labor._player_bands = []
	h._hud._band_labor._player_band = BandFx.band_fixture()
	h._hud.clear_selection()
	await h._settle()

	# State hay-d — **THE PULL-DOWN OPEN**, appended after the dock is released so nothing before it
	# moves. The two flows the row stopped carrying render in the shared POPOVER, in a card under the
	# clicked row: `▲ +5.0 Grown` / `▼ -6.0 Pens`, the Food breakdown's arrows and indent at the
	# fodder account's own one decimal. Driven through the REAL path — `meta_clicked` on the live
	# drawer label with the very meta its own text carries — so the frame covers the registration, the
	# caret and the click wiring rather than a hand-built popover.
	h._hud.show_unit_selection(_hay_short_band_fixture())
	await h._settle()
	_click_disclosure(HAY_DISCLOSURE_FODDER)
	await h._settle()
	await h._save("band_hay_breakdown")
	# **AND THE POPOVER IS ASKED WHAT IT HOLDS.** The block above proved the rows exist and are not on
	# the row; this proves the click actually put THEM on screen — a disclosure registered with an
	# empty payload renders a card with nothing in it and looks fine in a thumbnail.
	var fodder_popover := _popover_text()
	h._assert_hud("the opened Fodder pull-down holds both flows (%s)" % fodder_popover.replace("\n", " · "),
		fodder_popover.contains(HAY_BREAKDOWN_GROWN_NEEDLE)
		and fodder_popover.contains(HAY_BREAKDOWN_PENS_NEEDLE))
	# Close it again: the popover is a long-lived Window on the shared HUD, and a stranded one sits
	# over every frame after this for a reason unrelated to fodder.
	_click_disclosure(HAY_DISCLOSURE_FODDER)
	h._hud.clear_selection()
	await h._settle()

	await _fodder_dormant_states()
	await _fodder_no_herds_state()

# ---- THE DORMANT FODDER ROW — the state the old gate rendered as nothing at all ------------------

## **THE WORDS A FODDER SENTENCE CANNOT AVOID.** The dormant row registers NO hover. When a hover
## answered for the whole block the two sentences it used to register popped out from under a cursor
## resting on Growth, Morale or Food; hovers are per-row now (`DetailFormat.hover_wrap` /
## `wire_row_hovers`), but a dim dash for an account that does not exist still needs no sentence. Asked as WORDS rather than against the retired
## consts, because a re-worded sentence is the same defect back.
const RETIRED_FODDER_HOVER_WORDS := ["fodder", "hay"]

## The dormant row as it lands in the produced lines, VALUE AND TINT TOGETHER. This is the one needle
## in the block deliberately recomposed rather than written as a flat answer: the claim IS the dim
## treatment, so the hex has to be the one `HudStyle` actually publishes — a literal would keep
## passing after the palette moved, which is the failure this frame family exists to catch. The
## em-dash comes off the producer's own const for the `STOCK_UNKNOWN_GLYPH` reason: one value, so the
## glyph searched for and the glyph drawn cannot drift.
const FODDER_DORMANT_ROW_NEEDLE := HudDisclosureVocab.DETAIL_ROW_FODDER + ": [color=#%s]%s[/color]"

## The live row's own value, as the CONTRAST — a band with a fodder economy must still read its two
## terms in this same frame. Without it every dormant claim below passes on a build that dimmed every
## Fodder row in the game.
const FODDER_LIVE_ROW_NEEDLE := HAY_SHORT_SUMMARY_NEEDLE

## What a dormant row must NEVER read: the live format on an empty larder. `0.0` in full ink beside a
## healthy `(∞)` is a band that has fodder and is fine — the exact opposite of what this state means,
## and the reading a bare gate deletion would have shipped.
const FODDER_DORMANT_ZERO_NEEDLE := HudDisclosureVocab.DETAIL_ROW_FODDER + ": 0.0"

## The band with no animals — the one the old gate rendered nothing for. It is `BandFx.band_fixture`
## unchanged, which carries no fodder key of any kind: the dormant state is what a band looks like
## when the sim has never had a fodder figure to send about it, not a fixture staged to be empty.
func _forager_band_fixture() -> Dictionary:
	return BandFx.band_fixture()

## The player faction's knowledge row at its untouched zeros, pushed the way the snapshot pushes it.
## `_ingest_intensification` replaces the faction's whole row, so this is also what the restore at the
## end of the dormant block relies on.
func _push_knowledge_zero() -> void:
	h._hud.update_intensification([{"faction": HudConst.PLAYER_FACTION_ID, "knowledges": {}}])

## Is `text` free of EVERY word in `words`, case-insensitively? The negative the dormant fodder row's
## no-hover claim is made with.
func _mentions_none_of(text: String, words: Array) -> bool:
	var haystack := text.to_lower()
	for word in words:
		if haystack.contains(String(word).to_lower()):
			return false
	return true

## The Band/City dock's vitals label — the first `RichTextLabel` under the panel, which its band zone
## is. Re-found after every render rather than held: that label is rebuilt per render, so a handle
## taken before one points at a freed node.
func _panel_vitals_label(node: Node) -> RichTextLabel:
	if node is RichTextLabel:
		return node as RichTextLabel
	for child in node.get_children():
		var found := _panel_vitals_label(child)
		if found != null:
			return found
	return null

## **STATE hay-e — A LIVE LARDER AND A DORMANT ONE, IN ONE FRAME.**
##
## The Fodder row was GATED on `has fodder OR owes a bill`, so a band with no pens rendered nothing
## here — the account was invisible on precisely the bands whose player has never met it. It is
## unconditional now and the gate picks the FORM: the two terms where there is a larder, a dim
## em-dash where there is not.
##
## **THE TWO STATES SHARE ONE RENDER, and that is the whole point of the frame.** The dim treatment
## is a claim about a DIFFERENCE — this row is quieter than that one — and a difference photographed
## one half at a time is not photographed. So the DOCK holds the hay band's live row while the
## DRAWER holds a forager band's dormant one: the `band_hay_and_pen` trick with a band on the far
## side of it instead of a herd. `show_unit_selection` renders both hosts, then `render_band` puts a
## different subject back into the dock alone.
##
func _fodder_dormant_states() -> void:
	_push_knowledge_zero()
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	panel.reservation_changed.connect(func(edge: int, size: float) -> void:
		MAIN_SCRIPT.push_hud_strip(h._hud, BAND_PANEL_RESERVER, edge, size,
			MAIN_SCRIPT.band_dock_overlays_hud(edge, size, h._hud, panel)))
	# Docked RIGHT, where the Fodder row is standalone.
	panel.set_dock(SIDE_RIGHT)
	panel.set_active_tab(BandCityPanel.ZONE_BAND)
	# **THE SELECTION COMES FIRST, AND THE PANEL IS INJECTED AFTER IT — the order IS the trick.** A
	# selected player band is the DOCK's subject when a dock exists, and the Occupants drawer then
	# renders a one-line pointer at it (`SubjectDrawerController`), so a docked HUD has exactly ONE
	# band-detail surface and cannot show two bands at once. Selecting while no panel is injected
	# takes the drawer's own fallback path — the path every hay state above renders on — and nothing
	# in `set_band_city_panel` or `render_band` re-renders the drawer behind it. So the forager band
	# stays on the drawer, dormant, while the dock is handed the hay band's live row.
	h._hud.show_unit_selection(_forager_band_fixture())
	await h._settle()
	h._hud.set_band_city_panel(panel)
	h._hud._bandpanel.render_band(_hay_short_band_fixture())
	await h._settle()
	await h._save("band_fodder_dormant")
	# **THE FRAME'S OWN PRECONDITION, ASSERTED.** If the drawer had flipped to the band-panel pointer
	# the PNG would look perfectly tidy and would carry ONE fodder row instead of two — the contrast
	# silently gone, which is the failure this whole frame family exists to prevent.
	h._assert_hud("the frame really holds BOTH surfaces — the drawer still renders the forager band",
		h._hud.occupant_detail.text.contains(HudDisclosureVocab.DETAIL_ROW_FODDER))

	var forager_lines := _band_lines(_forager_band_fixture())
	# **THE CARET STATE IS READ HERE, BETWEEN THE TWO PRODUCTIONS.** `unit_summary_lines` clears the
	# controller's rows on entry, so this dictionary describes the LAST band produced and nothing
	# else — read it after the hay band and the dormant claim becomes a claim about the hay band.
	var dormant_registered: bool = h._hud._disclosures.state().has(
		HudDisclosureVocab.DETAIL_ROW_FODDER)
	var hay_lines := _band_lines(_hay_short_band_fixture())
	var live_registered: bool = h._hud._disclosures.state().has(
		HudDisclosureVocab.DETAIL_ROW_FODDER)
	var dormant_needle := FODDER_DORMANT_ROW_NEEDLE % [
		HudStyle.INK_DIM_HEX, DetailFormat.FODDER_DORMANT_VALUE]
	# **THE DIM DASH, AND THE LIVE PAIR BESIDE IT.** Dropping the dim treatment fails the first;
	# dimming every Fodder row in the game fails the second.
	h._assert_hud("a band with no fodder economy renders the row DIM, as %s" % dormant_needle,
		_lines_any_contain(forager_lines, dormant_needle))
	h._assert_hud("…while a band that HAS one still reads its two terms in full (%s)"
		% FODDER_LIVE_ROW_NEEDLE,
		_lines_any_contain(hay_lines, FODDER_LIVE_ROW_NEEDLE))
	# **AND IT IS A DASH RATHER THAN A ZERO.** `Fodder: 0.0  (∞)` is what the live format renders on
	# an empty larder, and in full ink beside a healthy infinity it reads as *this band has fodder and
	# is fine* — the reading a bare gate deletion ships, and the one no frame would catch.
	h._assert_hud("…and never the live format's %s, which would read as a measurement"
		% FODDER_DORMANT_ZERO_NEEDLE,
		not _lines_any_contain(forager_lines, FODDER_DORMANT_ZERO_NEEDLE))
	# **NO CARET ON THE DORMANT ROW.** There is nothing behind it — `fodder_breakdown_lines` produces
	# no rows for a band with neither flow — so it must offer no click at all. Claimed on the RENDERED
	# surface as well as on the lines, since the clickable run is `detail_bbcode`'s and not the
	# producer's: the drawer is showing the forager band this state selected.
	# **NO CARET, ASKED OF THE REGISTRATION — because the produced LINES cannot answer it.** A
	# producer emits plain `Key: value` strings and `detail_bbcode` is what draws the clickable run,
	# so a `[url=` search over these lines is vacuous: it passes on a row that registered a full
	# disclosure. (Measured — a dormant branch wrongly registering one left that search green.) What
	# decides the caret is the controller's own per-render state, and the LIVE band's registration
	# beside it is what stops "no caret" passing on a build that registers nothing at all.
	h._assert_hud("…and registers no disclosure, having nothing to put behind one",
		not dormant_registered)
	h._assert_hud("…while the band with a larder registers its two flows as usual",
		live_registered)
	h._assert_hud("…which the rendered drawer agrees with (no Fodder disclosure meta on it)",
		_find_meta_label(h._hud, HudDisclosureVocab.BREAKDOWN_TOGGLE_META_PREFIX
			+ DetailFormat.breakdown_key(HudDisclosureVocab.BREAKDOWN_KIND_FODDER,
				_forager_band_fixture())) == null)

	# **AND THE DIM DASH IS THE WHOLE STATE — NO HOVER, ON EITHER HOST.** The row registered two
	# sentences here, a lock and a calm *no fodder yet*, and a row's hover on this surface
	# is the BLOCK's: one `RichTextLabel`, one `tooltip_text`. So a paragraph about hay reached a
	# cursor resting on Growth, Morale or Food — rows a fodder lock bears on not at all. Claimed on
	# BOTH hosts, which attach the block hover separately, and on the DORMANT band in each: the frame
	# above deliberately has a LIVE band in the dock, so the dock is re-rendered onto the dormant one
	# before it is asked.
	h._assert_hud("the dormant row registers no hover — no hay sentence reaches the drawer's block",
		_mentions_none_of(h._hud.occupant_detail.tooltip_text, RETIRED_FODDER_HOVER_WORDS))
	var live_vitals := _panel_vitals_label(panel)
	h._assert_hud("…while the dock, showing a LIVE band, offers no hover at all",
		live_vitals != null and live_vitals.tooltip_text == "")
	h._hud._bandpanel.render_band(_forager_band_fixture())
	await h._settle()
	var dormant_vitals := _panel_vitals_label(panel)
	h._assert_hud("…and the dock's block stays clear of it with the DORMANT band as its subject",
		dormant_vitals != null
			and _mentions_none_of(dormant_vitals.tooltip_text, RETIRED_FODDER_HOVER_WORDS))

	# Release the dock and put the faction's knowledge back to the untouched zeros every chapter after
	# this one inherits — a stranded reserved edge moves later frames, and a stranded knowledge row
	# would silently unlock gates in chapters that stage their own.
	h._hud.set_band_city_panel(null)
	panel.queue_free()
	_push_knowledge_zero()
	h._hud._band_labor._player_bands = []
	h._hud._band_labor._player_band = BandFx.band_fixture()
	h._hud.clear_selection()
	await h._settle()

## **A STORE NO HERD DRAWS ON READS `no herds eat it`, NOT `∞`.** A band holding fodder with no tamed or
## penned herd eating it has an unlimited runway over a bill of nothing; the row says so in words. The
## covered band beside it (a bill the Fields out-grow) keeps its figure. Asked of the produced lines
## AND rendered, as a PAIR.
func _fodder_no_herds_state() -> void:
	var idle_store := _hay_band_fixture(HAY_STORE_SHORT, 0.0, 0.0, BandFoodStatus.UNLIMITED_TURNS)
	h._hud.show_unit_selection(idle_store)
	await h._settle()
	await h._save("band_fodder_no_herds")
	var idle_lines := _band_lines(idle_store)
	h._assert_hud("a fodder store no herd eats reads `no herds eat it`",
		_lines_any_contain(idle_lines, BandDetailLines.BAND_FODDER_NO_HERDS_TEXT))
	h._assert_hud("…and never the meaningless `(∞)` beside it",
		not _lines_any_contain(idle_lines, "(" + DetailFormat.FOOD_UNLIMITED_GLYPH + ")"))
	h._assert_hud("…while a covered band whose herds DO eat keeps its own figure",
		not _lines_any_contain(_band_lines(_hay_covered_band_fixture()),
			BandDetailLines.BAND_FODDER_NO_HERDS_TEXT))
	h._hud.clear_selection()
	await h._settle()

## The band vitals rows as the producer emits them — BBCode intact, so a claim can be made about the
## TINT as well as the words. `terrain_label` is the morale row's payload and is irrelevant here.
func _band_lines(band: Dictionary) -> Array[String]:
	return h._hud._banddetail.unit_summary_lines(band, "")

## Does any line contain this needle? The chapter's own copy of the idiom `herd_graze_pen` uses — a
## one-line predicate is not worth sharing across chapters.
func _lines_any_contain(lines: Array[String], needle: String) -> bool:
	for line in lines:
		if String(line).contains(needle):
			return true
	return false

# ---- THE SCOUT LAUNCH SHEET'S KIT PICKER (`.claude/rules/core_sim/expeditions.md`) ---------------
#
# A detached scouting party used to ignore equipment: the launch stamped the HUNT job's default on it
# and the player never saw the choice. It resolves the `expedition` job now — the ranging kit, which
# arms BOTH of the ways a provisioned party feeds itself out of contact with its band — so the sheet
# has a second input and this block is what proves it reaches the glass.
#
# **THE THREE FRAMES ARE THE THREE THINGS THE LINE HAS TO BE ABLE TO SAY**: fully outfitted, short of
# outfits, and bare-handed. A single frame would pass on a builder that printed one clause and never
# reached the others.

## The band the sheet is composed on — the reference band with every hand idle, so the party stepper
## has a ceiling to move under and the compose footer opens at all.
const EXPEDITION_KIT_IDLE_WORKERS := 12

## A party the band's SCARCEST ranging item covers completely, and one it does not. **The kit is FOUR
## items now** — spears + sled + baskets + wayfinding — and the scarcest moved with the fourth: the
## fixture band holds 2 sets of wayfinding gear (`BandFx.KIT_SCOUT_HEADCOUNT`) against 4 baskets, so a
## complete ranging outfit is what the wayfinding gear can cover. A party of 2 is fully outfitted and
## a party of 9 leaves seven people short — the shortfall clause's own arithmetic, stated here from
## the harness's side rather than read back off the line.
const EXPEDITION_KIT_COVERED_PARTY := 2
const EXPEDITION_KIT_SHORT_PARTY := 9

## What the shortfall sentence must read at the short party — composed from the vocabulary's own
## format, so a copy edit moves the claim with the line rather than breaking it. It is the SCARCEST
## item's count and not the baskets': `shortfall_line` takes the `min` over the kit's whole item list,
## which is what makes a complete outfit the unit it counts in.
const EXPEDITION_KIT_SHORTFALL_COVERED := 2

## The destination the command claim sends the party to; any land tile does, the assertion being about
## the TAIL and not the target.
## The sim's `tribe_threshold`: points a pair banks to become a tribe.
const TRIBE_THRESHOLD := 100.0
const EXPEDITION_KIT_TARGET_X := 40
const EXPEDITION_KIT_TARGET_Y := 22

func _expedition_kit_states() -> void:
	# ⛔ **THE BAND HAS TO STATE ITS GEAR LEDGER, or the shortfall clause is silent for the WRONG
	# reason.** `shortfall_line` withholds itself entirely where a band has stated no `count` for an
	# item — it will not accuse a band of a shortage the wire never described — and the bare reference
	# fixture states none, so the short state would have photographed a covered party.
	var launch_band := BandFx.with_equipped_kit(BandFx.band_fixture())
	launch_band["idle_workers"] = EXPEDITION_KIT_IDLE_WORKERS
	launch_band["labor_assignments"] = []
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	panel.reservation_changed.connect(func(edge: int, size: float) -> void:
		MAIN_SCRIPT.push_hud_strip(h._hud, BAND_PANEL_RESERVER, edge, size,
			MAIN_SCRIPT.band_dock_overlays_hud(edge, size, h._hud, panel)))
	panel.set_dock(SIDE_RIGHT)
	panel.set_active_tab(BandCityPanel.ZONE_PARTIES)
	h._hud.update_band_alerts([launch_band])
	h._hud.show_unit_selection(launch_band)
	await h._settle()
	h._hud.set_band_city_panel(panel)
	# ⛔ **THE DOCK IS HANDED THE BAND EXPLICITLY, because injecting the panel does not re-render the
	# selection into it** — it comes up on whatever `panel_band()` the walk left behind, which is the
	# reference band with 13 of its 16 hands already assigned. Every claim below is about a party
	# stepper's ceiling and about how far this band's baskets reach into it, so a sheet composed on the
	# wrong band measures the wrong thing while looking entirely ordinary.
	h._hud._bandpanel.render_band(launch_band)
	await h._settle()
	# The sheet is opened the way a player opens it (issue #529): the band selected, then the Scout
	# verb, and the sheet mounts in the band's own drawer.
	await _open_scout_sheet(launch_band)
	h._hud._bandpanel._send_expedition_count = EXPEDITION_KIT_COVERED_PARTY
	h._hud._bandpanel.rerender()
	await h._settle()

	# State exp-kit-a — **THE SHEET AS IT OPENS**: party stepper, then the Kit row on the ranging kit
	# (its `(default)` mark), then the gear line stating BOTH feeding paths AND how far the party
	# sees, then the hint and the send. A party of 2 is inside the band's wayfinding sets, so no
	# shortfall run renders.
	await h._save("expedition_kit_ranging")
	var sheet: Control = _scout_sheet()
	h._assert_hud("the scout sheet mounts in the band's own drawer",
		sheet != null and String(sheet.get_meta(HudWidgets.VERB_FORM_META, ""))
			== HudComposeVocab.COMPOSE_MISSION_SCOUT)
	h._assert_hud("the scout launch sheet mounts a kit picker at all",
		Q.find_meta_node(sheet, KitRoster.KIT_PICKER_META) != null)
	# **THE PICKER OFFERS EVERY `expedition` KIT AND WITHHOLDS NONE.** A scouting party does not know
	# what it will meet, so the per-quarry greying the hunt sheets do must not fire here — and the
	# roster carries exactly two entries for this job, the ranging kit and the null one.
	var entries := _picker_entries(sheet)
	h._assert_hud("…listing both `expedition` kits (%d entries)" % entries.size(),
		entries.size() == 2)
	var withheld := 0
	for row_variant in entries:
		if bool((row_variant as Dictionary)["disabled"]):
			withheld += 1
	h._assert_hud("…and greying NONE of them — a scout's kit is a bet, not a solved answer",
		withheld == 0)
	# **THE GEAR LINE STATES BOTH WEBS.** This is the claim the whole arc turns on: one kit arms the
	# hunting AND the gathering, so a line quoting only the hunt axis would hide half the choice.
	var hint := _kit_hint_text(sheet)
	h._assert_hud("the gear line states the HUNT path — \"%s\"" % hint,
		hint.contains(HudComposeVocab.KIT_EXPEDITION_HUNT_ARMED)
		and hint.contains(HudComposeVocab.KIT_EXPEDITION_HAUL_EQUIPPED))
	h._assert_hud("…and the GATHER path in the same line, which is the half a hunt-only line hides",
		hint.contains(HudComposeVocab.KIT_EXPEDITION_GATHER_EQUIPPED))
	# **AND THE SIGHT CLAUSE, THE ONE THAT CARRIES A NUMBER.** `wayfinding` is the kit's fourth item
	# and what it buys is reach, so this clause must read the EQUIPPED radius here and the bare one on
	# the null kit below. The PAIR is the claim: a clause reading the same at both ends teaches the
	# player the fourth item does nothing, which is exactly what a launch sheet must not do.
	h._assert_hud("…and how far the party sees, at the kitted radius — \"%s\"" % hint,
		hint.contains(_expedition_sight_clause(BandFx.KIT_EXPEDITION_SIGHT_EQUIPPED)))
	h._assert_hud("…and no shortfall run, this party being inside the band's outfits",
		not hint.contains(HudComposeVocab.KIT_SHORTFALL_FORMAT % [
			EXPEDITION_KIT_SHORTFALL_COVERED, EXPEDITION_KIT_COVERED_PARTY, ""]))

	# State exp-kit-b — **THE SHORT PARTY**: the same kit, nine people, four complete outfits. The
	# gear line is unchanged (what a kit arms is a fact about the kit) and the shortfall run is
	# appended in danger ink beside it — the role cards' two-run treatment, one job over.
	h._hud._bandpanel._send_expedition_count = EXPEDITION_KIT_SHORT_PARTY
	h._hud._bandpanel.rerender()
	await h._settle()
	await h._save("expedition_kit_short")
	var short_hint := _kit_hint_text(_scout_sheet())
	var expected_shortfall := HudComposeVocab.KIT_SHORTFALL_FORMAT % [
		EXPEDITION_KIT_SHORTFALL_COVERED, EXPEDITION_KIT_SHORT_PARTY,
		BandFx.KIT_RANGING_DISPLAY_NAME + HudComposeVocab.KIT_SHORTFALL_PLURAL_SUFFIX]
	h._assert_hud("a party past the band's outfits reads \"%s\"" % expected_shortfall,
		short_hint.contains(expected_shortfall))
	h._assert_hud("…while still stating both feeding paths above it",
		short_hint.contains(HudComposeVocab.KIT_EXPEDITION_HUNT_ARMED)
		and short_hint.contains(HudComposeVocab.KIT_EXPEDITION_GATHER_EQUIPPED))

	# State exp-kit-c — **THE NULL KIT PICKED**: a party sent out bare-handed. Every clause flips to
	# its unequipped twin, on BOTH webs — the reading that makes the trade legible — and the shortfall
	# is silent, a kit that carries nothing leaving nobody short.
	h._hud._bandpanel._role_kit_ids[h._hud._bandpanel._role_kit_key(launch_band,
		KitRoster.JOB_EXPEDITION)] = BandFx.KIT_ID_NONE
	h._hud._bandpanel.rerender()
	await h._settle()
	await h._save("expedition_kit_none")
	var bare_hint := _kit_hint_text(_scout_sheet())
	h._assert_hud("the null kit reads bare-handed on BOTH paths — \"%s\"" % bare_hint,
		bare_hint.contains(HudComposeVocab.KIT_EXPEDITION_HUNT_BARE)
		and bare_hint.contains(HudComposeVocab.KIT_EXPEDITION_HAUL_BARE)
		and bare_hint.contains(HudComposeVocab.KIT_EXPEDITION_GATHER_BARE))
	# **AND THE SIGHT NUMBER MOVES** — the bare radius, and NOT the kitted one. A bare party still sees
	# what a band standing still sees, so this is a step DOWN from 9 rather than a loss of sight, and
	# the negative half is what fails a builder that prints one radius whatever is picked.
	h._assert_hud("…and the sight clause steps down to the party's bare radius — \"%s\"" % bare_hint,
		bare_hint.contains(_expedition_sight_clause(BandFx.KIT_EXPEDITION_SIGHT_BARE))
		and not bare_hint.contains(
			_expedition_sight_clause(BandFx.KIT_EXPEDITION_SIGHT_EQUIPPED)))

	# **AND THE PICK REACHES THE COMMAND — PNG-LESS, because a tail is not a picture.** The send is
	# driven through the REAL path (the sheet's send arming the pick, then the click on the tile), so
	# this covers the whole carry rather than a hand-built dictionary. The
	# PAIR is the claim: the null pick emits the tail, and the DEFAULT pick emits none — a builder
	# that always appended satisfies the first alone, and one that never did satisfies the second.
	var bare_line := _expedition_command_line()
	h._assert_hud("a non-default kit rides the command — \"%s\"" % bare_line,
		bare_line.ends_with(" kit %s" % BandFx.KIT_ID_NONE))
	h._hud._bandpanel._role_kit_ids[h._hud._bandpanel._role_kit_key(launch_band,
		KitRoster.JOB_EXPEDITION)] = BandFx.KIT_DEFAULT_EXPEDITION
	await _open_scout_sheet(launch_band)
	var default_line := _expedition_command_line()
	h._assert_hud("…and the job default omits it, so the sim resolves its own — \"%s\"" % default_line,
		not default_line.contains(" kit "))

	# Release the dock and hand the reference band back — a stranded reserved edge moves every frame
	# in the chapters after this one, and the compose sheet is shared HUD state.
	h._hud._bandpanel.close_verb_form()
	h._hud.set_band_city_panel(null)
	panel.queue_free()
	h._hud._band_labor._player_bands = []
	h._hud._band_labor._player_band = BandFx.band_fixture()
	h._hud.clear_selection()
	await h._settle()

	await _render_foreign_beside_own_state()

## State 1-foreign-beside-own — **THE TWO TIERS IN ONE FRAME**, which is the only way to judge either.
## A rival band standing on the same visible hex as one of the player's own: the roster draws both
## rows and the drawer is opened on the RIVAL, so what the frame carries is the CONTRAST — the owned
## row's vitality dot, stage mark and activity mark beside the redacted row's neutral dot, empty mark
## column and silence, over a drawer that states a Position and nothing else.
##
## ⛔ **A ONE-BAND FRAME CANNOT MAKE THIS CLAIM.** `band_foreign` above renders a lone rival and is
## green whether the client draws a rival honestly or has simply stopped drawing bands at all; the
## owned row beside it is what says the surfaces still work. That is why the two states are a PAIR and
## why this one is appended rather than replacing it.
##
## It runs LAST, after the chapter has released the Band/City dock, so the drawer takes its own
## fallback path — with a panel injected a selected PLAYER band becomes the panel's subject, and this
## frame is about what the ROSTER says, which is the same either way.
func _render_foreign_beside_own_state() -> void:
	var own := BandFx.band_fixture()
	var rival := _foreign_band_fixture()
	# The hex both stand on. The roster is assembled from `tile_info.units`
	# (`SelectionCardController._assemble_roster`), so this dict IS the frame's subject list — and the
	# state flag has to read VISIBLE, or the fog rule correctly drops the rival before it is drawn.
	#
	# ⛔ **THE ROSTER ROWS CARRY NO `tile_info` OF THEIR OWN, AND THAT IS NOT TIDINESS.**
	# `Hud.show_unit_selection` takes a `duplicate(true)` of the selected cohort, so a unit holding a
	# tile that holds that same unit is a CYCLE — Godot answers `Max recursion reached`, aborts the
	# copy and renders the previous selection, which looks exactly like the state failing to change.
	# It cost a run. `MapView` has the same shape and never builds one: `tile_info` is stamped onto
	# the payload it hands out, never onto the rows inside it.
	var tile: Dictionary = (rival["tile_info"] as Dictionary).duplicate(true)
	tile["units"] = [_roster_row(own), _roster_row(rival)]
	tile["unit_count"] = 2
	rival["tile_info"] = tile
	h._hud.show_unit_selection(rival)
	await h._settle()
	await h._save("band_foreign_beside_own")

	# The roster really carries BOTH — the precondition every claim below rests on, since a drawer
	# saying nothing about a rival is also what a roster that dropped the rival produces.
	h._assert_hud("a rival band is listed beside one of ours on the shared hex (%d bands)"
		% h._hud._selection.roster_units().size(),
		h._hud._selection.roster_units().size() == 2)

	# **THE DRAWER STATES WHERE THEY ARE AND NOTHING ELSE.** Position is the one row a redacted cohort
	# can honestly fill; Food and Morale are asserted ABSENT because their producers now read fields a
	# rival's row leaves at DEFAULT, and a zeroed `Food 0 (∞)` in healthy green is the client claiming
	# to have counted a larder it cannot see.
	var drawer: String = h._hud.occupant_detail.text
	var position_row := Readout.detail_excerpt(drawer, FOREIGN_POSITION_DETAIL_KEY)
	h._assert_hud("the rival's drawer states its Position — \"%s\"" % position_row,
		position_row.contains(FOREIGN_POSITION_VALUE))
	h._assert_hud("…and no Food row, the wire carrying no larder for it",
		Readout.detail_excerpt(drawer, HudDisclosureVocab.DETAIL_ROW_FOOD)
			== Readout.DETAIL_EXCERPT_ABSENT)
	h._assert_hud("…and no Morale row either",
		Readout.detail_excerpt(drawer, HudDisclosureVocab.DETAIL_ROW_MORALE)
			== Readout.DETAIL_EXCERPT_ABSENT)

	# …and nothing of OURS is offered on it. The verb row is the drawer's band orders, and the allocation
	# host is what carries it — a card that merely rendered no ROWS would satisfy every claim above
	# while still handing the player a button that names somebody else's people.
	#
	# ⛔ **THE CLAIM IS THE HOST'S VISIBILITY, NOT THE BUTTON'S ABSENCE FROM THE TREE.**
	# `_render_occupant_drawer` hides the host for a foreign band rather than emptying it, so the
	# PREVIOUS state's verb row is still parented under it and a tree walk finds
	# one on every frame in the chapter. Asking the node whether it is drawn is the honest question,
	# and the paired positive below is what stops it passing on a host that never shows at all.
	h._assert_hud("no band orders are offered on a band that is not ours",
		not h._hud.allocation_panel.visible)

	# The PAIRED POSITIVE, on the very same roster: selecting OUR band on that hex brings the whole
	# vitals block AND its orders back. Without it every absence above passes on a drawer that has
	# stopped producing rows at all — the one failure that would look exactly like this fix working.
	h._hud.show_unit_selection(_own_band_on_shared_tile(own, tile))
	await h._settle()
	var own_drawer: String = h._hud.occupant_detail.text
	h._assert_hud("our own band on that hex still reads its Food and Morale rows",
		Readout.detail_excerpt(own_drawer, HudDisclosureVocab.DETAIL_ROW_FOOD)
			!= Readout.DETAIL_EXCERPT_ABSENT
		and Readout.detail_excerpt(own_drawer, HudDisclosureVocab.DETAIL_ROW_MORALE)
			!= Readout.DETAIL_EXCERPT_ABSENT)
	h._assert_hud("…and its own verb row is offered, so the host really does show for OUR bands",
		h._hud.allocation_panel.visible
		and Q.find_meta_node(h._hud.allocation_panel, HudWidgets.VERB_BUTTON_META) != null)

	h._hud.clear_selection()
	await h._settle()

## One entry of the shared hex's `units` list: the cohort as the wire publishes it, with the harness's
## own `tile_info` stripped. See the cycle callout in `_render_foreign_beside_own_state`.
func _roster_row(band: Dictionary) -> Dictionary:
	var row := band.duplicate(true)
	row.erase("tile_info")
	return row

## The player's own band re-selected on that same hex — its cohort with the SHARED tile hung off it,
## which is what makes the second render a claim about the same roster rather than about a fresh one.
func _own_band_on_shared_tile(band: Dictionary, tile: Dictionary) -> Dictionary:
	var subject := band.duplicate(true)
	subject["tile_info"] = tile
	return subject

## The gear line's SIGHT clause at a given radius, composed from the vocabulary's own format and its
## own rounding — so a copy edit or a decimals change moves the expectation with the line instead of
## breaking it, the idiom the shortfall expectation above already uses.
func _expedition_sight_clause(tiles: float) -> String:
	return HudComposeVocab.KIT_EXPEDITION_SIGHT_FORMAT % String.num(
		tiles, HudComposeVocab.KIT_EXPEDITION_SIGHT_DECIMALS)

## Every entry the mounted kit picker is showing, as `{text, disabled}` in roster order — read off the
## LIVE `OptionButton` the sheet mounted, never off `KitRoster.build_kit_row` called a second time: an
## expectation re-derived through the builder under test asserts nothing about what was rendered.
## (`compose_rungs.gd` carries the same reader for the hunt sheets; a chapter owns the query it uses.)
func _picker_entries(surface: Node) -> Array:
	var picker := Q.find_meta_node(surface, KitRoster.KIT_PICKER_META) as OptionButton
	var rows: Array = []
	if picker == null:
		return rows
	for index in picker.item_count:
		rows.append({
			"text": picker.get_item_text(index),
			"disabled": picker.is_item_disabled(index),
		})
	return rows

## The kit row's HINT as plain text — the line under the picker, read off whichever node the row
## mounted. **It is a `RichTextLabel` on this job** (the gear clause is quiet and only the shortfall
## run is tinted), so `get_parsed_text` is what strips the bbcode; `""` when no hint rendered at all.
func _kit_hint_text(surface: Node) -> String:
	var node := Q.find_meta_node(surface, KitRoster.KIT_HINT_META)
	if node is RichTextLabel:
		return (node as RichTextLabel).get_parsed_text()
	if node is Label:
		return (node as Label).text
	return ""

## Open the Scout verb's sheet for `band` the way a player does: the band selected on its own hex (the
## map's `unit_selected` hop, which this harness has no map to make), then the verb — the sheet mounts
## in that band's drawer.
func _open_scout_sheet(band: Dictionary) -> void:
	var selected := band.duplicate(true)
	var tile := SourceForecast.band_tile(band)
	selected["tile_info"] = {"x": tile.x, "y": tile.y, "visibility_state": "active"}
	h._hud.show_unit_selection(selected)
	h._hud._bandpanel.dispatch_verb(HudComposeVocab.COMPOSE_MISSION_SCOUT, band)
	await h._settle()

## Press the scout sheet's send — which arms the tile pick — then click the target, and return the
## command line `Main` built for it: the whole emit path, driven the way a player drives it. `""` if any
## leg of it went missing, which fails the claim rather than passing it quietly.

## The Scout sheet as mounted in the band's drawer, or `null`.
func _scout_sheet() -> Control:
	return Q.find_meta_node(h._hud.allocation_panel, HudWidgets.VERB_FORM_META) as Control

func _expedition_command_line() -> String:
	var confirm := Q.find_meta_node(_scout_sheet(),
		HudWidgets.SEND_EXPEDITION_CONFIRM_META) as Button
	if confirm == null:
		return ""
	# ⛔ **THE WITNESS IS A CONTAINER, NEVER A LOCAL.** A GDScript lambda captures a local by VALUE, so
	# a closure assigning to a `String` here reports that nothing was ever emitted — the harness trap
	# cost a run before.
	var caught: Array[String] = []
	var record := func(payload: Dictionary) -> void:
		caught.append(String(MAIN_SCRIPT.format_send_expedition(payload).get("line", "")))
	h._hud.send_expedition_requested.connect(record)
	confirm.pressed.emit()
	h._hud.notify_targeting_click({"x": EXPEDITION_KIT_TARGET_X, "y": EXPEDITION_KIT_TARGET_Y,
		"visibility_state": "active"})
	h._hud.send_expedition_requested.disconnect(record)
	return caught[0] if not caught.is_empty() else ""


## The leader face PICKER, as pure-function claims: the fallbacks would still draw art after a broken hash,
## a lost `+1` (`leader_00`) or an inverted ward test, so no rendered frame can catch them.
## Orrin hashes (FNV-1a 32-bit mod 8, +1) to slot 6 and Tamsin to slot 2.
func _assert_leader_face_selection(h) -> void:
	const NAME_A := "Orrin"
	const SLOT_A := 6
	const NAME_B := "Tamsin"
	const SLOT_B := 2
	const WARD_CITY_ID := 7
	const EARLY_FORMAT := "res://assets/portraits/leader_%02d.png"
	const CITY_FORMAT := "res://assets/portraits/city_leader_%02d.png"
	const NATION_FORMAT := "res://assets/portraits/nation_leader_%02d.png"
	h._assert_hud("face pick: Orrin -> early slot 6",
		LeaderPortrait.portrait_path(NAME_A) == EARLY_FORMAT % SLOT_A)
	h._assert_hud("face pick: Tamsin -> early slot 2 (the hash varies by name)",
		LeaderPortrait.portrait_path(NAME_B) == EARLY_FORMAT % SLOT_B)
	h._assert_hud("face pick: the same slot in the city set",
		LeaderPortrait.portrait_path(NAME_A, LeaderPortrait.ERA_CITY) == CITY_FORMAT % SLOT_A)
	h._assert_hud("face pick: the same slot in the nation set",
		LeaderPortrait.portrait_path(NAME_A, LeaderPortrait.ERA_NATION) == NATION_FORMAT % SLOT_A)
	h._assert_hud("face pick: a blank or whitespace name has no face",
		LeaderPortrait.portrait_path("") == "" and LeaderPortrait.portrait_path("  ") == "")
	h._assert_hud("face pick: a ward band takes the city set",
		LeaderPortrait.era_for_band({HudTribeVocab.KEY_CITY_ID: WARD_CITY_ID}) == LeaderPortrait.ERA_CITY)
	h._assert_hud("face pick: a band with no city_id takes the early set",
		LeaderPortrait.era_for_band({}) == LeaderPortrait.ERA_EARLY)
	h._assert_hud("face pick: a band with NO_CITY takes the early set",
		LeaderPortrait.era_for_band({HudTribeVocab.KEY_CITY_ID: HudTribeVocab.NO_CITY}) == LeaderPortrait.ERA_EARLY)
	var missing: Array[String] = []
	for format in LeaderPortrait.PORTRAIT_PATH_FORMATS.values():
		for slot in range(1, LeaderPortrait.PORTRAIT_COUNT + 1):
			if not ResourceLoader.exists(String(format) % slot):
				missing.append(String(format) % slot)
	h._assert_hud("face pick: every face of all three sets is on disk (missing: %s)" % ", ".join(missing),
		missing.is_empty())
