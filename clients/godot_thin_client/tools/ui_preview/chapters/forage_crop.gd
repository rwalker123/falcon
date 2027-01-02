extends RefCounted

## Cultivate, the crop picker and sowing.
##
## One chapter of the `ui_preview` state walk, run in the order `ui_preview.gd`'s `CHAPTERS`
## lists it. **The order is load-bearing** — states render into one long-lived `HudLayer`, so a
## chapter moved is a set of frames changed. See `.claude/rules/client/test-harnesses.md`.

## The checkpoints this chapter owes the walk — assertions made plus frames saved, as a FLOOR.
## See `ui_preview.gd`'s `CHAPTER_EXPECTED_CHECKPOINTS` for what it catches and why it lives here.
const EXPECTED_CHECKPOINTS := 64

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const ForageFx := preload("res://tools/ui_preview/fixtures_forage.gd")
const Q := preload("res://tools/ui_preview/node_query.gd")
const Job := preload("res://tools/ui_preview/job_readouts.gd")
const JobVocab := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const LandVocab := preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")
const TileFx := preload("res://tools/ui_preview/fixtures_tile.gd")
const ForecastFx := preload("res://tools/ui_preview/fixtures_forecast.gd")

## The `ui_preview` harness node: the HUD under test, plus `_settle` / `_save` / `_assert_hud`.
var h

## Does any Label under `root` contain this text? The gate-reason assertions' instrument: a reason that
## has been COLLAPSED into a tooltip is no longer any label's text, so this tells a spelled-out
## prerequisite from a one-line "locked (N requirements unmet)" summary.
## The text of the first Label under `root` containing `needle` — "" when there is none. Lets a frame
## assert on a value that must CHANGE (a rung's payoff face) rather than merely be present.
## `forage_sow_locked`'s two gate inputs, named for the same reason: the frame asserts the rendered
## SOURCE reason against `SOW_REFUSAL_REASONS[…]` and the ABSENCE of the knowledge reason at this
## exact percent, so the fixture and the expected strings are one value each rather than two that can
## drift apart. The refusal key is `BaseFx.food_tile_fixture`'s own (`TileFx.tended_tile_fixture` inherits it).
const SOW_LOCKED_SEED_SELECTION := 0.12

## The RETIRED patch-ecology refusal, by its stem — `forage_cultivate_stressed` asserts it appears
## nowhere. A LITERAL because the vocabulary const that spelled it is deleted, and because a needle
## built out of the code under test can only ever agree with it; the stem alone, so a reworded return
## of the same rule is caught too.
const RETIRED_PHASE_GATE_NEEDLE := "ease workers off and let it regrow"

## What the VISIBLE cards stacked below `card` reserve in its dock — the harness's read-only echo of
## `DockScrollFit._height_reserved_below`, so a sizing failure can be attributed to a term rather than
## guessed at. Read-only on purpose: it must not become a second implementation the real one drifts
## from, which is why it is only ever printed, never asserted on.
func _dock_height_reserved_below(card: Control) -> float:
	var stack := card.get_parent() as VBoxContainer
	if stack == null:
		return 0.0
	var separation := float(stack.get_theme_constant("separation"))
	var reserved := 0.0
	var below := false
	for child in stack.get_children():
		if child == card:
			below = true
			continue
		var sibling := child as Control
		if not below or sibling == null or not sibling.visible:
			continue
		reserved += sibling.get_combined_minimum_size().y + separation
	return reserved

## THE SIZING CASE FOR A COMMITTED PATCH — `realized_species_max` is 4, so a 4-plant basket is the
## WORST CASE both surfaces must fit, not an outlier, and the 3-plant reference tile is one row short
## of reaching either cap. Taken from the playtest hex that broke them: Wild Emmer 47 / Flax Fields 21
## / Hay Grass 21 / Wild Grapevine 11, committed to the emmer with the build barely started, worked by
## a band (so the sheet also carries its `Now 1` line — the row that was clipped off the top).
## The mixed accounts are deliberate: a provisions crop, two cash crops and a fodder crop put every
## row shape in one frame at the length where the height is tightest — including the **two-material**
## one, since a tended patch here keeps both cash volunteers standing and honestly quotes the fibre
## AND the grape they pay (arc #527). That is the shape a summed "materials/turn" figure would erase,
## so it needs a frame.
func _four_species_committed_tile_fixture() -> Dictionary:
	var tile := BaseFx.food_tile_fixture()
	tile["patch_committed_species"] = "wild_emmer"
	tile["patch_committed_display_name"] = "Wild Emmer"
	tile["patch_cultivation_progress"] = 0.04
	BaseFx.price_plant_build(tile)
	tile["patch_composition"] = [
		{"species": "wild_emmer", "role": "staple", "display_name": "Wild Emmer", "share": 0.47,
			"can_cultivate": true, "can_sow": true,
			"cultivate_yield_ratio": 2.40, "sow_yield_ratio": 4.20,
			"cultivate_payoff": 1.39, "sow_payoff": 2.40},
		# `flax` / `grapevine` are the roster IDS; "Flax Fields" / "Wild Grapevine" are the roster's
		# own display names for them, so these two rows agree with `flora_config.json` on both axes.
		# The keys read as display-names-snake_cased before issue #339 — the shape that made them
		# wrong, and the same defect class as the fauna table's in #439.
		{"species": "flax", "role": "cash", "display_name": "Flax Fields", "share": 0.21,
			"can_cultivate": true, "can_sow": true,
			"cultivate_yield_ratio": 0.0, "sow_yield_ratio": 0.0,
			"cultivate_payoff": 0.0, "sow_payoff": 0.0,
			# A sown Field is 100% flax and pays fibre alone; a TENDED patch keeps the grapevine
			# volunteers, so it quotes two materials — the row shape this fixture exists to carry.
			"cultivate_material_payoff": [
				{"material_id": "fibre", "amount": 1.42}, {"material_id": "grape", "amount": 0.31}],
			"sow_material_payoff": [{"material_id": "fibre", "amount": 3.51}]},
		{"species": "hay_grass", "role": "fodder", "display_name": "Hay Grass", "share": 0.21,
			"can_cultivate": true, "can_sow": true,
			"cultivate_yield_ratio": 0.0, "sow_yield_ratio": 0.0,
			"cultivate_payoff": 0.0, "sow_payoff": 0.0, "sow_fodder_payoff": 15.6},
		{"species": "grapevine", "role": "cash", "display_name": "Wild Grapevine", "share": 0.11,
			"can_cultivate": true, "can_sow": true,
			"cultivate_yield_ratio": 0.0, "sow_yield_ratio": 0.0,
			"cultivate_payoff": 0.0, "sow_payoff": 0.0,
			"cultivate_material_payoff": [
				{"material_id": "grape", "amount": 0.74}, {"material_id": "fibre", "amount": 0.46}],
			"sow_material_payoff": [{"material_id": "grape", "amount": 3.75}]},
	]
	return tile

## The LONGEST basket the sim can produce — a navigable hex blends the valley's basket with the
## channel's fishery, so five named plants can share one tile (RollingHills carries four). The crop
## picker must fit and stay legible at that length, which is why the sizing case gets its own fixture
## rather than being judged on the 3-entry reference tile.
func _long_basket_tile_fixture() -> Dictionary:
	var tile := BaseFx.food_tile_fixture()
	tile["patch_composition"] = [
		{"species": "wild_emmer", "role": "staple", "display_name": "Wild Emmer", "share": 0.34,
			"can_cultivate": true, "can_sow": true,
			"cultivate_yield_ratio": 2.70, "sow_yield_ratio": 4.20,
			"cultivate_payoff": 1.35, "sow_payoff": 2.10,
			"cultivate_material_payoff": [], "sow_material_payoff": []},
		{"species": "hazel", "role": "staple", "display_name": "Hazel", "share": 0.24,
			"can_cultivate": true, "can_sow": false,
			"cultivate_yield_ratio": 1.34, "sow_yield_ratio": 0.0,
			"cultivate_payoff": 0.67, "sow_payoff": 0.0,
			"cultivate_material_payoff": [], "sow_material_payoff": []},
		{"species": "river_fish", "role": "staple", "display_name": "River Fish", "share": 0.18,
			"can_cultivate": false, "can_sow": false,
			"cultivate_yield_ratio": 0.0, "sow_yield_ratio": 0.0,
			"cultivate_payoff": 0.0, "sow_payoff": 0.0},
		# Roster ID, fixture's own LABEL — the pairing this harness keeps on purpose (issue #339).
		{"species": "wild_tubers", "role": "staple", "display_name": "Ground Nut", "share": 0.14,
			"can_cultivate": true, "can_sow": false,
			"cultivate_yield_ratio": 0.90, "sow_yield_ratio": 0.0,
			"cultivate_payoff": 0.45, "sow_payoff": 0.0,
			"cultivate_material_payoff": [], "sow_material_payoff": []},
		{"species": "oak_mast", "role": "staple", "display_name": "Oak Mast", "share": 0.10,
			"can_cultivate": false, "can_sow": false,
			"cultivate_yield_ratio": 0.0, "sow_yield_ratio": 0.0,
			"cultivate_payoff": 0.0, "sow_payoff": 0.0},
	]
	return tile

## THE ALL-MARGINAL TILE — RollingHills' real numbers: every crop it can grow yields LESS than simply
## gathering the tile wild (Hazel 0.67, Wild Emmer 0.60, Wild Tubers 0.49, Berry Scrub 0.35). Nothing
## is illegal and nothing is disabled — the whole list is warn-inked and every row is still pressable,
## because "this land is not worth farming" is a verdict the player must be able to read AND overrule.
## SYNTHETIC — NOT A REAL TILE. Eight named plants, longer than any basket the sim can produce today
## (the longest real one is the 5-plant navigable-hex blend). Its ONLY job is to keep the crop picker's
## internal scroll RENDERED: the visible-row cap is set so every SHIPPED basket fits without scrolling,
## which would otherwise leave that path unexercised by any frame until F5 lengthens the roster and
## someone discovers it rotted. Do not treat these species or shares as a balance reference.
func _overlong_basket_tile_fixture() -> Dictionary:
	var tile := BaseFx.food_tile_fixture()
	tile["terrain_label"] = "Rolling Hills"
	tile["patch_composition"] = [
		{"species": "wild_emmer", "role": "staple", "display_name": "Wild Emmer", "share": 0.22,
			"can_cultivate": true, "can_sow": true,
			"cultivate_yield_ratio": 2.70, "sow_yield_ratio": 4.20,
			"cultivate_payoff": 1.35, "sow_payoff": 2.10},
		{"species": "hazel", "role": "staple", "display_name": "Hazel", "share": 0.17,
			"can_cultivate": true, "can_sow": false,
			"cultivate_yield_ratio": 2.20, "sow_yield_ratio": 0.0,
			"cultivate_payoff": 1.10, "sow_payoff": 0.0},
		{"species": "wild_tubers", "role": "staple", "display_name": "Wild Tubers", "share": 0.14,
			"can_cultivate": true, "can_sow": false,
			"cultivate_yield_ratio": 1.70, "sow_yield_ratio": 0.0,
			"cultivate_payoff": 0.85, "sow_payoff": 0.0},
		{"species": "river_fish", "role": "staple", "display_name": "River Fish", "share": 0.13,
			"can_cultivate": false, "can_sow": false,
			"cultivate_yield_ratio": 0.0, "sow_yield_ratio": 0.0,
			"cultivate_payoff": 0.0, "sow_payoff": 0.0},
		# **`wild_pulses`, NOT `wild_tubers` — this basket already HOLDS `wild_tubers` two rows up.**
		# The other "Ground Nut" rows took the tuber id; here that would put the same species key on
		# two rows of one basket, which renders two names under one icon the moment flora art exists.
		# `wild_pulses` is a real roster id, hosts RollingHills (this fixture's terrain, which
		# `wild_tubers` does not), and a groundnut is a legume anyway. The fixture is declared
		# SYNTHETIC above, so its species are not a balance reference either way.
		{"species": "wild_pulses", "role": "staple", "display_name": "Ground Nut", "share": 0.11,
			"can_cultivate": true, "can_sow": false,
			"cultivate_yield_ratio": 1.44, "sow_yield_ratio": 0.0,
			"cultivate_payoff": 0.72, "sow_payoff": 0.0},
		{"species": "berry_scrub", "role": "staple", "display_name": "Berry Scrub", "share": 0.09,
			"can_cultivate": true, "can_sow": false,
			"cultivate_yield_ratio": 0.90, "sow_yield_ratio": 0.0,
			"cultivate_payoff": 0.45, "sow_payoff": 0.0},
		{"species": "oak_mast", "role": "staple", "display_name": "Oak Mast", "share": 0.08,
			"can_cultivate": false, "can_sow": false,
			"cultivate_yield_ratio": 0.0, "sow_yield_ratio": 0.0,
			"cultivate_payoff": 0.0, "sow_payoff": 0.0},
		{"species": "marsh_reed", "role": "fodder", "display_name": "Marsh Reed", "share": 0.06,
			"can_cultivate": true, "can_sow": false,
			"cultivate_yield_ratio": 0.70, "sow_yield_ratio": 0.0,
			"cultivate_payoff": 0.35, "sow_payoff": 0.0},
	]
	return tile

func _marginal_basket_tile_fixture() -> Dictionary:
	var tile := BaseFx.food_tile_fixture()
	tile["terrain_label"] = "Rolling Hills"
	tile["patch_composition"] = [
		{"species": "hazel", "role": "staple", "display_name": "Hazel", "share": 0.34,
			"can_cultivate": true, "can_sow": false,
			"cultivate_yield_ratio": 0.94, "sow_yield_ratio": 0.0,
			"cultivate_payoff": 0.47, "sow_payoff": 0.0},
		{"species": "wild_emmer", "role": "staple", "display_name": "Wild Emmer", "share": 0.28,
			"can_cultivate": true, "can_sow": true,
			"cultivate_yield_ratio": 0.84, "sow_yield_ratio": 1.26,
			"cultivate_payoff": 0.42, "sow_payoff": 0.63},
		{"species": "wild_tubers", "role": "staple", "display_name": "Wild Tubers", "share": 0.22,
			"can_cultivate": true, "can_sow": false,
			"cultivate_yield_ratio": 0.68, "sow_yield_ratio": 0.0,
			"cultivate_payoff": 0.34, "sow_payoff": 0.0},
		{"species": "berry_scrub", "role": "staple", "display_name": "Berry Scrub", "share": 0.16,
			"can_cultivate": true, "can_sow": false,
			"cultivate_yield_ratio": 0.49, "sow_yield_ratio": 0.0,
			"cultivate_payoff": 0.25, "sow_payoff": 0.0},
	]
	return tile

## The same long basket on ground that will actually take seed — `Sow` is gated on the site, so the
## crop picker's rung-3 frame needs the sowable tile, not the reference one (a refused Sow falls back
## to Sustain and the picker would not render at all).
func _sowable_long_basket_tile_fixture() -> Dictionary:
	var tile := ForageFx.sowable_tile_fixture()
	tile["patch_composition"] = _long_basket_tile_fixture()["patch_composition"]
	# The wire prices every sowable plant; an unpriced one reads as unsowable.
	for entry: Dictionary in tile["patch_composition"]:
		if bool(entry.get("can_sow", false)):
			entry["sow_work_cost"] = BaseFx.PLANT_SOW_WORK_COST
	return tile

## The OTHER refusal. `BaseFx.food_tile_fixture` is "too_dry" (rich prairie away from water); this is thin
## upland ground — watered, but too poor to take a crop without fertilizing. The two messages must
## differ, name different faults, and each point at the rung that lifts it.
func _sow_too_poor_tile_fixture() -> Dictionary:
	var tile := BaseFx.food_tile_fixture()
	# In range of the reference band, like `ForageFx.sowable_tile_fixture` — the refusal must be the ONLY
	# reason Sow is unavailable in this frame.
	tile["x"] = 65
	tile["y"] = 11
	tile["terrain_label"] = "Montane Highland"
	tile["tags_text"] = "Thin Soil, Fresh Water"
	tile["food_module"] = "montane_highland"
	tile["food_module_label"] = "Montane Highland"
	tile["site_name"] = ""
	tile["patch_sow_site_refusal"] = "too_poor"
	return tile

## **THE DEAL ROW SAYS WHY IT READS ZERO** (PNG-less, an authored curve): a crew whose finished-rung
## keeping bill takes every hand gets `all N keep it; M needed to gather`, with the crew that first
## gathers as M; a crew that gathers gets no clause. Fails without the clause (empty note) and without
## the keep-hands comparison (crew 3 would carry one).
const ALL_KEEP_CREW := 2
const ALL_KEEP_GATHER_CREW := 3
const ALL_KEEP_GATHER_TAKE := 0.9
func _assert_all_keepers_deal_note() -> void:
	var take_key := SourceForecast.FORAGE_CREW_NEXT_RUNG_TAKE_KEY
	var curve: Array = [
		{"workers": ALL_KEEP_CREW, take_key: 0.0, SourceForecast.NEXT_RUNG_KEEP_HANDS_KEY: float(ALL_KEEP_CREW)},
		{"workers": ALL_KEEP_GATHER_CREW, take_key: ALL_KEEP_GATHER_TAKE,
			SourceForecast.NEXT_RUNG_KEEP_HANDS_KEY: float(ALL_KEEP_CREW)},
	]
	var compose: Object = h._hud._drawercompose
	var held: Dictionary = compose.reads.next_rung_keeping_note(curve, curve[0], ALL_KEEP_CREW, take_key)
	var want := HudComposeVocab.DEAL_ALL_KEEP_FORMAT % [ALL_KEEP_CREW, ALL_KEEP_GATHER_CREW]
	h._assert_hud("deal note: crew %d with next_rung_take 0 and keep %d reads `%s` (got %s)"
		% [ALL_KEEP_CREW, ALL_KEEP_CREW, want, str(held)], String(held.get("text", "")) == want)
	h._assert_hud("deal note: that text is `all 2 keep it; 3 needed to gather`",
		String(held.get("text", "")).contains("all 2 keep it; 3 needed to gather"))
	h._assert_hud("deal note: crew %d, which gathers, carries no clause" % ALL_KEEP_GATHER_CREW,
		compose.reads.next_rung_keeping_note(curve, curve[1], ALL_KEEP_GATHER_CREW, take_key).is_empty())
	var none_curve: Array = [curve[0]]
	h._assert_hud("deal note: a curve where nobody gathers states only `all N keep it`",
		String(compose.reads.next_rung_keeping_note(none_curve, curve[0], ALL_KEEP_CREW, take_key).get(
			"text", "")) == HudComposeVocab.DEAL_ALL_KEEP_NONE_FORMAT % ALL_KEEP_CREW)
	var block := HudWidgets.build_improvement_deal("once tended", "0.00 food", want, "tip")
	var note: Node = Q.find_meta_node(block, HudWidgets.IMPROVEMENT_DEAL_NOTE_META)
	h._assert_hud("deal note: the widget renders the clause in the WARN ink with its hover",
		note is Label and (note as Label).text == want and (note as Label).tooltip_text == "tip"
		and (note as Label).get_theme_color("font_color") == HudStyle.WARN)
	block.free()

## The catalog join: every quote of a source and of its basket takes its rung's whole row, a later catalog
## writes over what an earlier one stamped, and a rung the catalog does not carry is left as it came.
func _assert_rung_stamp() -> void:
	var held := "plant:tended"
	var unknown := "plant:unheard_of"
	var quote := func(rung: String) -> Dictionary: return {RungQuotes.KEY_RUNG: rung, RungQuotes.KEY_PROGRESS: 0.5}
	var patch := {RungQuotes.QUOTES_KEY: [quote.call(held), quote.call(unknown)],
		"composition": [{RungQuotes.QUOTES_KEY: [quote.call(held)]}]}
	var row := {RungQuotes.KEY_RUNG: held, RungQuotes.KEY_VERB: "cultivate", RungQuotes.KEY_ORDER: 2,
		RungQuotes.KEY_BRANCH: "plant", RungQuotes.KEY_TRAITS: ["managed"], RungQuotes.KEY_UNLOCK: "cultivation",
		RungQuotes.KEY_REQUIRES_RUNG: "plant:wild", RungQuotes.KEY_EARNS: "seed", RungQuotes.KEY_SITE_RELAXATIONS: [1],
		RungQuotes.KEY_SIZE_TIERS: [2], RungQuotes.KEY_KNOWLEDGE_GAINS: [3], RungQuotes.KEY_REQUIRES_HELD_BELOW: true,
		RungQuotes.KEY_REQUIRES_OWNERSHIP: true, RungQuotes.KEY_REQUIRES_CROP: true, RungQuotes.KEY_PLACES_SOURCE: true,
		RungQuotes.KEY_LABEL: "Tended", RungQuotes.KEY_LABEL_FALLBACK: "Patch"}
	RungQuotes.enrich_sources([patch], [row])
	var want := row.merged({RungQuotes.KEY_PROGRESS: 0.5})
	var own: Dictionary = patch[RungQuotes.QUOTES_KEY][0]
	var basket: Dictionary = patch["composition"][0][RungQuotes.QUOTES_KEY][0]
	h._assert_hud("a quote takes its rung's whole catalog row, the patch's and its basket's (%s)" % own,
		own == want and basket == want)
	h._assert_hud("…and a rung the catalog lacks is left as it came",
		patch[RungQuotes.QUOTES_KEY][1] == quote.call(unknown))
	RungQuotes.enrich_sources([patch], [{RungQuotes.KEY_RUNG: held}])
	h._assert_hud("…and a later catalog writes over it, defaults and all (%s)" % own,
		own.get(RungQuotes.KEY_VERB) == "" and own.get(RungQuotes.KEY_ORDER) == RungQuotes.ORDER_UNPLACED
		and own.get(RungQuotes.KEY_TRAITS) == [] and own.get(RungQuotes.KEY_PLACES_SOURCE) == false
		and own.get(RungQuotes.KEY_PROGRESS) == 0.5)

func run(harness) -> void:
	h = harness
	_assert_all_keepers_deal_note()
	_assert_rung_stamp()

	# A rung blocked only on knowledge: no Build, no crop choice, and the lesson is still named.
	var locked_tile := BaseFx.unbuilt(BaseFx.food_tile_fixture())
	h._hud._compose.reset_forage_source()
	h._hud._compose.set_forage_max(1)
	h._show_tile(locked_tile)
	h._job_patch(locked_tile)
	await h._settle()
	await h._save("forage_cultivate_locked")
	h._assert_hud("a rung blocked ONLY on knowledge offers NO Build in the job",
		_presses() == [] and Job.improve_row(_view(), _rung_name(locked_tile, "cultivate")) != "")
	h._assert_hud("…and no crop CHOICE anywhere, this job composing a plain gather",
		_view().section(JobVocab.S_CROP) == null)
	h._assert_hud("…while the job still names the lesson being earned, so the rung is not silent",
		Job.note_containing(_view(), "cultivation") != "")

	h._hud.update_intensification([{"faction": 0, "knowledges": {"cultivation": 1.0, "herding": 1.0}}])

	# Cultivation known.
	h._show_tile(BaseFx.food_tile_fixture())
	h._hud._compose.set_forage_improvement("cultivate")
	h._job_patch(BaseFx.food_tile_fixture())
	await h._settle()
	await h._save("forage_cultivate")

	# The crop list on the longest basket the sim produces.
	h._show_tile(_long_basket_tile_fixture())
	h._hud._compose.set_forage_improvement("cultivate")
	h._hud._compose.set_forage_species("")
	h._job_patch(_long_basket_tile_fixture())
	await h._settle()
	await h._save("forage_crop_picker")
	h._assert_hud("only ONE improvement is offered, so no second rung's prerequisites crowd the job",
		_presses() == ["cultivate"])

	# The payoff follows the picked crop, and the curve is asked with it.
	var query: ForecastQuery = h._hud.forecast_query()
	var asked_crops: Array[String] = []
	query.set_sender(func(request_id: int, ask: Dictionary) -> bool:
		if String(ask.get("kind", "")) == ForecastQuery.KIND_FORAGE_CREW_TAKE:
			asked_crops.append(String(ask.get("crop", "")))
		query.deliver.call_deferred([ForecastFx.answer(h._hud, request_id, ask)])
		return true)
	# A curve an earlier frame already holds would be answered from the seam without an ask.
	query.reset()
	h._hud._compose.set_forage_max(1)
	h._hud._compose.set_forage_species("wild_emmer")
	h._job_patch(_long_basket_tile_fixture())
	await h._settle()
	await h._save("forage_crop_then_emmer")
	var then_emmer := Job.improve_foot(_view())
	var emmer_row := Job.improve_row(_view(), _rung_name(_long_basket_tile_fixture(), "cultivate"))

	h._hud._compose.set_forage_species("wild_tubers")
	h._job_patch(_long_basket_tile_fixture())
	await h._settle()
	await h._save("forage_crop_then_groundnut")
	var then_groundnut := Job.improve_foot(_view())
	ForecastFx.install(h._hud)
	h._assert_hud("the forage curve was asked with the picked crop (%s)" % str(asked_crops),
		asked_crops.has("wild_emmer"))
	h._assert_hud("…and asked again with the new crop once the pick changed",
		not asked_crops.is_empty() and asked_crops[asked_crops.size() - 1] == "wild_tubers")
	print("ui_preview: deal-foot  emmer=%s  ground_nut=%s" % [then_emmer, then_groundnut])
	var payoff_key := String(HudComposeVocab.IMPROVEMENT_PAYOFF_ROW_LABELS[
		SourceForecast.IMPROVEMENT_CULTIVATE]).to_upper()
	h._assert_hud("the job's payoff line tracks the SELECTED crop",
		then_emmer.to_upper().contains(payoff_key) and then_groundnut.to_upper().contains(payoff_key)
			and then_emmer != then_groundnut)
	var groundnut_row := Job.improve_row(_view(), _rung_name(_long_basket_tile_fixture(), "cultivate"))
	h._assert_hud("…and neither crop's payoff is restated on the rung's row",
		emmer_row != "" and not emmer_row.contains(ForageFx.IMPROVEMENT_PAYOFF_NEEDLE)
			and groundnut_row != "" and not groundnut_row.contains(ForageFx.IMPROVEMENT_PAYOFF_NEEDLE))
	h._hud._compose.set_forage_species("")

	# Every crop below 1.0x.
	h._show_tile(_marginal_basket_tile_fixture())
	h._hud._compose.set_forage_improvement("cultivate")
	h._hud._compose.set_forage_species("")
	h._job_patch(_marginal_basket_tile_fixture())
	await h._settle()
	await h._save("forage_crop_marginal")

	# A basket longer than any the sim produces.
	h._show_tile(_overlong_basket_tile_fixture())
	h._hud._compose.set_forage_improvement("cultivate")
	h._hud._compose.set_forage_species("")
	h._job_patch(_overlong_basket_tile_fixture())
	await h._settle()
	await h._save("forage_crop_picker_overlong")

	# No Max on a patch this band does not work: `Start` is live.
	h._hud._band_labor._player_band = BandFx.forage_range_bands()[0]
	h._hud._compose.reset_forage_source()
	h._show_tile(BaseFx.food_tile_fixture())
	# The first open settles the source key, so the rung and count are set after it.
	h._job_patch(BaseFx.food_tile_fixture())
	h._hud._compose.set_forage_improvement("cultivate")
	h._hud._compose.set_forage_max(0)
	h._job_patch(BaseFx.food_tile_fixture())
	await h._settle()
	await h._save("forage_unstaffed")
	var start_btn := Job.button(_view(), JobVocab.START)
	h._assert_hud("a tile this band does not work, with no Max, offers `Start` live (the sim staffs it)",
		start_btn != null and not start_btn.disabled and Job.button(_view(), JobVocab.STOP) == null)
	h._assert_hud("…its Max stepper reads \"%s\"" % JobVocab.ANY_MAX,
		Job.max_face(_view()) == JobVocab.ANY_MAX)
	var cultivate_row := Job.improve_row(_view(), _rung_name(BaseFx.food_tile_fixture(), "cultivate"))
	h._assert_hud("no payoff is restated on the rung's row",
		cultivate_row != "" and not cultivate_row.contains(ForageFx.IMPROVEMENT_PAYOFF_NEEDLE))
	h._hud._compose.set_forage_max(1)
	h._job_patch(BaseFx.food_tile_fixture())
	await h._settle()
	h._assert_hud("…while one forager on the same job reads the payoff line again",
		Job.improve_foot(_view()).to_upper().contains(payoff_key))

	# No Max on a patch this band DOES work: `Stop` is offered.
	h._hud._band_labor._player_band = BandFx.cultivating_forage_band_fixture()
	h._hud._compose.reset_forage_source()
	h._show_tile(BaseFx.food_tile_fixture())
	h._job_patch(BaseFx.food_tile_fixture())
	h._hud._compose.set_forage_improvement("cultivate")
	h._hud._compose.set_forage_max(0)
	h._job_patch(BaseFx.food_tile_fixture())
	await h._settle()
	await h._save("forage_unassign")
	var stop_btn := Job.button(_view(), JobVocab.STOP)
	h._assert_hud("a tile this band works offers `%s`, live" % JobVocab.STOP,
		stop_btn != null and not stop_btn.disabled)
	h._assert_hud("…and keeps its rung press",
		Job.improve_button(_view(), "cultivate") != null)

	# A worked job sends a change at once.
	var sent: Array = []
	var sink := func(payload: Dictionary) -> void: sent.append(payload)
	h._hud.assign_labor_requested.connect(sink)
	var stepper := Job.max_stepper(_view())
	if stepper != null and not stepper.raise_button.disabled:
		stepper.raise_button.pressed.emit()
		await h._settle()
	h._hud.assign_labor_requested.disconnect(sink)
	h._assert_hud("a Max change on a worked job sends the assignment at once (%d sent)" % sent.size(),
		sent.size() == 1)
	await h._save("forage_worked_done_applied")
	# The live edit above left an optimistic row behind; drop it so the frames that follow open on the
	# band as staged.
	h._hud._band_labor.pending_labor().clear()

	h._hud._band_labor._player_band = BandFx.forage_range_bands()[0]
	h._hud._compose.reset_forage_source()
	h._hud._compose.set_forage_max(1)

	# A committed patch with a 4-plant basket: the tile card's drawer must fit it.
	h._hud._band_labor._player_band = BandFx.cultivating_forage_band_fixture()
	# The same tile uncommitted, and as the old render showed it, for the printed heights.
	var uncommitted_twin := _four_species_committed_tile_fixture()
	uncommitted_twin.erase("patch_committed_species")
	uncommitted_twin.erase("patch_committed_display_name")
	h._show_tile(uncommitted_twin)
	await h._settle()
	print("ui_preview: uncommitted drawer body=%.1f" % h._hud.subject_body.get_combined_minimum_size().y)
	var old_render_twin := _four_species_committed_tile_fixture()
	old_render_twin.erase("patch_composition")
	h._show_tile(old_render_twin)
	await h._settle()
	print("ui_preview: pre-change (crop row, no basket) drawer body=%.1f"
		% h._hud.subject_body.get_combined_minimum_size().y)
	h._hud._jobs.close()
	h._show_tile(_four_species_committed_tile_fixture())
	await h._settle()
	var drawer_scroll: ScrollContainer = h._hud.subject_scroll
	var drawer_overflow: float = drawer_scroll.get_v_scroll_bar().max_value - drawer_scroll.size.y
	# The three terms `DockScrollFit.fit_height` caps against, printed so a failure says which ran out.
	var drawer_top_in_dock: float = drawer_scroll.global_position.y - h._hud.left_dock_scroll.global_position.y
	var drawer_reserved_below = _dock_height_reserved_below(h._hud.tile_panel)
	print("ui_preview: committed drawer cap=%.1f body=%.1f overflow=%.1f dock=%.1f top=%.1f reserved=%.1f available=%.1f" % [
		drawer_scroll.custom_minimum_size.y, h._hud.subject_body.get_combined_minimum_size().y,
		drawer_overflow, h._hud.left_dock_scroll.size.y, drawer_top_in_dock, drawer_reserved_below,
		h._hud.left_dock_scroll.size.y - drawer_top_in_dock - drawer_reserved_below])
	h._assert_hud("a 4-species committed block does not make the tile card's drawer scroll, with dock room to spare",
		drawer_overflow <= 1.0)
	h._job_patch(_four_species_committed_tile_fixture())
	h._hud._compose.set_forage_improvement("cultivate")
	h._job_patch(_four_species_committed_tile_fixture())
	await h._settle()
	await h._save("forage_crop_committed")
	h._hud._band_labor._player_band = BandFx.forage_range_bands()[0]
	h._hud._compose.reset_forage_source()
	h._hud._compose.set_forage_max(1)

	h._hud._compose.set_forage_improvement("cultivate")
	h._show_tile(BaseFx.food_tile_fixture())
	h._job_patch(BaseFx.food_tile_fixture())
	await h._settle()

	# Cultivate is offered on a patch that is not Thriving. The reset stops the previous frame's rung
	# carrying over: the tile shares its coordinates.
	h._hud._compose.reset_forage_source()
	h._show_tile(TileFx.stressed_tile_fixture())
	h._job_patch(TileFx.stressed_tile_fixture())
	await h._settle()
	await h._save("forage_cultivate_stressed")
	h._assert_hud("the patch really is not Thriving, so the retired gate would have fired",
		String(TileFx.stressed_tile_fixture()["patch_ecology_phase"])
			!= HudFloraVocab.ECOLOGY_PHASE_THRIVING)
	var stressed_press := Job.improve_button(_view(), "cultivate")
	h._assert_hud("…yet Cultivate is OFFERED, not refused",
		stressed_press != null and not stressed_press.disabled and stressed_press.text == JobVocab.BUILD)
	h._assert_hud("…and no ecology refusal is stated anywhere in the job",
		not Job.has_text(_view(), RETIRED_PHASE_GATE_NEEDLE)
			and Job.tooltip_containing(_view(), RETIRED_PHASE_GATE_NEEDLE) == "")
	h._assert_hud("…and NO crop CHOICE in the job, this one composing a plain gather",
		_view().section(JobVocab.S_CROP) == null)

	# Sow on a tended patch, Seed Selection barely learned and the ground too dry.
	h._hud.update_intensification([{"faction": 0, "knowledges": {"cultivation": 1.0, "herding": 1.0, "seed_selection": SOW_LOCKED_SEED_SELECTION, "penning": 0.0}}])
	h._hud._compose.set_forage_floor(SourceForecast.FLOOR_FOOD_PEAK)
	h._hud._compose.set_forage_improvement("")
	h._hud._compose.reset_forage_source()
	h._show_tile(TileFx.tended_tile_fixture())
	h._job_patch(TileFx.tended_tile_fixture())
	await h._settle()
	await h._save("forage_sow_locked")
	h._assert_hud("a SOURCE-gated rung offers no Build", _presses() == [])
	h._assert_hud("…the ladder starting above the rung already built",
		Job.improve_row(_view(), _rung_name(TileFx.tended_tile_fixture(), "cultivate")) == "")

	h._hud.update_intensification([{"faction": 0, "knowledges": {"cultivation": 1.0, "herding": 1.0, "seed_selection": 1.0, "penning": 0.0}}])

	# Knowledge known, ground refused: too dry, then too poor.
	h._show_tile(BaseFx.food_tile_fixture())
	h._job_patch(BaseFx.food_tile_fixture())
	await h._settle()
	await h._save("forage_sow_too_dry")
	h._show_tile(_sow_too_poor_tile_fixture())
	h._job_patch(_sow_too_poor_tile_fixture())
	await h._settle()
	await h._save("forage_sow_too_poor")

	# Qualifying ground: Sow composed.
	h._show_tile(ForageFx.sowable_tile_fixture())
	h._job_patch(ForageFx.sowable_tile_fixture())
	h._hud._compose.set_forage_improvement("sow")
	h._job_patch(ForageFx.sowable_tile_fixture())
	await h._settle()
	await h._save("forage_sow")
	var sow_foot := Job.improve_foot(_view())
	var sow_key := String(HudComposeVocab.IMPROVEMENT_PAYOFF_ROW_LABELS[
		SourceForecast.IMPROVEMENT_SOW]).to_upper()
	h._assert_hud("a composed Sow states its payoff under the ONCE SOWN key (%s)" % sow_foot,
		sow_foot.to_upper().contains(sow_key))
	var sow_row := Job.improve_row(_view(), _rung_name(ForageFx.sowable_tile_fixture(), "sow"))
	h._assert_hud("…and the rung's own row carries none of it",
		sow_row != "" and not sow_row.contains(ForageFx.IMPROVEMENT_PAYOFF_NEEDLE))
	# The take while building is far below the payoff once sown.
	var sow_payoff := sow_foot.get_slice(": ", 1).get_slice(" ", 0)
	var sow_now := Job.take_amount(_view(), JobModel.account_word(SourceForecast.YIELD_ACCOUNT_FOOD))
	print("ui_preview: sow deal  while-building=%s (%s)  once-sown=%s" % [
		sow_now, Job.take_words(_view()), sow_payoff])
	h._assert_hud("…far above the dipped take the same job is quoting while it builds",
		sow_now != "" and sow_payoff != "" and float(sow_now) < float(sow_payoff))

	# The long basket one rung up: `can_sow` is its own flag.
	h._show_tile(_sowable_long_basket_tile_fixture())
	h._job_patch(_sowable_long_basket_tile_fixture())
	h._hud._compose.set_forage_improvement("sow")
	h._hud._compose.set_forage_species("")
	h._job_patch(_sowable_long_basket_tile_fixture())
	await h._settle()
	await h._save("forage_crop_picker_sow")
	var listed := 0
	var right := true
	var rows := Job.plant_rows(_view(), JobVocab.S_CROP)
	for entry: Dictionary in _sowable_long_basket_tile_fixture()["patch_composition"]:
		if String(entry.get("species", "")) == "":
			continue
		listed += 1
		var row := Job.plant_row(_view(), JobVocab.S_CROP, String(entry["display_name"]))
		right = right and not row.is_empty() and bool(row["enabled"]) == bool(entry.get("can_sow", false))
	h._assert_hud("under Sow the crop list names every plant and only those that can be sown press",
		listed > 0 and rows.size() == listed and right)

	h._show_tile(ForageFx.fodder_basket_tile_fixture())
	h._hud._compose.set_forage_improvement("sow")
	h._hud._compose.set_forage_species("")
	h._job_patch(ForageFx.fodder_basket_tile_fixture())
	await h._settle()
	await h._save("forage_crop_picker_fodder")

	h._show_tile(ForageFx.cash_basket_tile_fixture())
	h._job_patch(ForageFx.cash_basket_tile_fixture())   # settle the source key first (it changed)
	h._hud._compose.set_forage_improvement("sow")
	h._hud._compose.set_forage_species("")
	h._job_patch(ForageFx.cash_basket_tile_fixture())
	await h._settle()
	await h._save("forage_crop_picker_cash")

	# A plain gather on a cash-crop tile states each material it banks.
	h._show_tile(ForageFx.cash_crop_gather_tile_fixture())
	h._job_patch(ForageFx.cash_crop_gather_tile_fixture())   # settle the source key first
	h._hud._compose.set_forage_improvement("")
	h._hud._compose.set_forage_species("")
	h._job_patch(ForageFx.cash_crop_gather_tile_fixture())
	await h._settle()
	await h._save("forage_cash_crop_gather")
	var cash_yields := Job.take_words(_view())
	var cash_crew := Job.hands(_view())
	var fibre := float(cash_crew) * ForageFx.CASH_PATCH_FIBRE_PER_WORKER
	var tobacco := float(cash_crew) * ForageFx.CASH_PATCH_TOBACCO_PER_WORKER
	var fibre_said := Job.take_amount(_view(), JobModel.account_word(ForageFx.CASH_PATCH_FIBRE_ID))
	var tobacco_said := Job.take_amount(_view(), JobModel.account_word(ForageFx.CASH_PATCH_TOBACCO_ID))
	h._assert_hud("the cash-crop gather composes a crew at all", cash_crew > 0)
	h._assert_hud("the job quotes the fibre its gather banks (got \"%s\")" % cash_yields,
		fibre_said == SourceForecast.format_magnitude(fibre))
	h._assert_hud("…and the tobacco beside it, as its OWN figure",
		tobacco_said == SourceForecast.format_magnitude(tobacco))
	h._assert_hud("…as two SEPARATE figures, never one summed",
		fibre_said != "" and tobacco_said != "")
	h._assert_hud("…while the FOOD figure still reads, so the materials did not replace it",
		Job.take_amount(_view(), JobModel.account_word(SourceForecast.YIELD_ACCOUNT_FOOD)) != "")

	h._show_tile(ForageFx.cash_variant_basket_tile_fixture())
	h._job_patch(ForageFx.cash_variant_basket_tile_fixture())   # settle the source key first (it changed)
	h._hud._compose.set_forage_improvement("sow")
	h._hud._compose.set_forage_species("")
	h._job_patch(ForageFx.cash_variant_basket_tile_fixture())
	await h._settle()
	await h._save("forage_crop_picker_cash_variant")

	# The same cash basket one rung down.
	h._show_tile(ForageFx.cash_basket_tile_fixture())
	h._job_patch(ForageFx.cash_basket_tile_fixture())   # settle the source key first (it changed)
	h._hud._compose.set_forage_improvement("cultivate")
	h._hud._compose.set_forage_species("")
	h._job_patch(ForageFx.cash_basket_tile_fixture())
	await h._settle()
	await h._save("forage_crop_picker_cash_cultivate")

	# The details card's two build meters, then the finished rungs.
	h._show_tile(ForageFx.sowing_tile_fixture())
	await h._settle()
	await h._save("forage_field_building")

	h._show_tile(ForageFx.field_tile_fixture())
	await h._settle()
	await h._save("forage_field")

	h._show_tile(TileFx.tended_tile_fixture())
	h._hud._compose.set_forage_improvement("cultivate")
	h._job_patch(TileFx.tended_tile_fixture())
	await h._settle()
	await h._save("forage_cultivate_done")


func _view() -> BigView:
	return h._hud._jobs.view


## The rungs the job's ladder offers a press on.
func _presses() -> Array:
	return ["cultivate", "sow"].filter(func(verb: String) -> bool:
		return Job.improve_button(_view(), verb) != null)


func _rung_name(tile: Dictionary, verb: String) -> String:
	return JobModel.rung_name(verb, tile, HudComposeVocab.FORAGE_FORECAST_PREFIX)
