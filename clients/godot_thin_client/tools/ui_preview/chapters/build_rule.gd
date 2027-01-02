extends RefCounted

## **WHAT NEEDS UPKEEP IS BUILT FROM THE BUILD PANEL; WHAT IS BUILT IS IMPROVED ON ITS OWN PAGE.** A wild
## source's job has no ladder and its `Build` opens the panel on it; every stop of a spinner sends its
## rung's own verb; a refused stop stands dim.
##
## One chapter of the `ui_preview` state walk, appended last so no existing frame moves. The deposit
## rows and their catalog are `workings`'s.

## The checkpoints this chapter owes the walk, as a floor (`ui_preview.gd`, `CHAPTER_EXPECTED_CHECKPOINTS`).
const EXPECTED_CHECKPOINTS := 46

const CrewFx := preload("res://tools/ui_preview/fixtures_crew.gd")
const DoorQ := preload("res://tools/ui_preview/door_query.gd")
const Workings := preload("res://tools/ui_preview/chapters/workings.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const RungFx := preload("res://tools/ui_preview/fixtures_rung.gd")
const TileFx := preload("res://tools/ui_preview/fixtures_tile.gd")
const KnowledgeFx := preload("res://tools/ui_preview/fixtures_knowledge.gd")
const JobReadout := preload("res://tools/ui_preview/job_readouts.gd")
const Job := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

const SECOND_HERD_ID := "game_aurochs_09"
const SECOND_HERD := "Aurochs"
## Ground that is no gathering site, where only a farm can stand.
const OFF_SITE := Vector2i(66, 9)
const CROPS_THERE := 3

var h
var _workings
var _lines: Array[String] = []
var _taps: Dictionary = {}


func run(harness) -> void:
	h = harness
	_workings = Workings.new()
	_workings.h = harness
	h._hud.update_ladder_rungs(RungFx.ladder_rungs(false))
	h._hud.update_ladder_knowledge(KnowledgeFx.ladder_roster())
	h._hud.update_deposit_rungs(_workings._deposit_catalog())
	h._hud.update_intensification([{"faction": 0, "knowledges": {"cultivation": 1.0, "herding": 1.0,
		"seed_selection": 1.0, "penning": 0.0, "worked_land": 1.0, "woodcraft": 1.0, "quarrying": 1.0}}])
	_connect_commands()

	await _wild_herd()
	await _two_herds()
	await _wild_plants()
	await _farm_only()
	await _wild_ground(_workings._stone_working(0.0), "quarry", "stone", " stone")
	await _wild_ground(_deadfall(), "fell", "wood", " wood")

	await _being_raised()

	_disconnect_commands()
	h._hud._jobs.close()
	h._hud.release_selection()
	await h._settle()


# ---- the states ----------------------------------------------------------------

func _wild_herd() -> void:
	var herd := _herd()
	await _stand_herd(herd)
	var view: BigView = h._job_herd(herd)
	await h._settle()
	_assert_wild(view, "a wild herd")
	h._assert_hud("…its job, the hex's one thing, leads to `Build`", JobReadout.open_build(view))
	await h._settle()
	await h._save("build_herd")
	var stops := JobReadout.ladder_stops(view)
	h._assert_hud("the herd's stops are the tamed herd and the pen (%s)" % [_rungs(stops)],
		_rungs(stops) == ["animal:pastoral", "animal:pen"])
	h._assert_hud("a pen is refused on a wild herd, dim with its reason (%s)" % [stops[1]["face"]],
		stops[1]["button"] == null and String(stops[1]["face"]) != "")
	JobReadout.ladder_stop(view, "animal:pen")
	await h._settle()
	await h._save("build_herd_pen")
	await _press_stop(view, "animal:pastoral")
	var line := "build tame 0 %s" % herd["id"]
	h._assert_hud("Tame sends the crew out first, then `%s` (%s)" % [line, _lines],
		_lines.size() == 2 and _lines[0].begins_with("assign_labor ") and _lines[1] == line)


func _two_herds() -> void:
	var first := _herd()
	var second := _herd()
	second["id"] = SECOND_HERD_ID
	second["species"] = SECOND_HERD
	second["label"] = "%s (%s)" % [SECOND_HERD, SECOND_HERD_ID]
	var tile := HerdFx.compact_herd_tile_fixture()
	tile["herds"] = [first, second]
	h._set_world_herds([first, second])
	await _stand_tile(tile)
	h._hud._jobs.open_buildings(Job.SIDE_BUILD)
	await h._settle()
	var panel: BuildingsView = h._hud._jobs.buildings.view
	var names: Array = panel.model().get("cells", []).map(func(cell: Dictionary) -> String:
		return String(cell["name"]))
	var wanted := [Job.NAMED_BUILD % ["Tamed herd", first["species"]],
		Job.NAMED_BUILD % ["Tamed herd", SECOND_HERD]]
	h._assert_hud("two wild herds are two builds, each named with its animal (%s)" % [names], names == wanted)
	await h._save("build_two_herds")
	var cells: Array = panel.find_children("*", "Button", true, false).filter(
		func(button: Button) -> bool: return button.has_meta(BuildingsView.CELL_META))
	cells.back().pressed.emit()
	await h._settle()
	_lines = []
	var go := panel.find_child("Go", true, false) as Button
	if go != null:
		go.pressed.emit()
	await h._settle()
	h._assert_hud("the second herd's `Build` names the second herd (%s)" % [_lines],
		_lines.has("build tame 0 %s" % SECOND_HERD_ID))


func _wild_plants() -> void:
	var tile := BaseFx.unbuilt(BaseFx.food_tile_fixture())
	await _stand_tile(tile)
	var view: BigView = h._job_patch(tile)
	await h._settle()
	_assert_wild(view, "a wild patch")
	h._assert_hud("…and its job leads to `Build`", JobReadout.open_build(view))
	await h._settle()
	var panel: BuildingsView = h._hud._jobs.buildings.view
	var stops := JobReadout.ladder_stops(view)
	h._assert_hud("the plants' stops are the tended patch and the farm (%s)" % [_rungs(stops)],
		_rungs(stops) == ["plant:tended", "plant:farm"])
	h._assert_hud("a farm is refused on a wild patch, dim with its reason (%s)" % [stops[1]["face"]],
		stops[1]["button"] == null and String(stops[1]["face"]) != "")
	JobReadout.ladder_stop(view, "plant:farm")
	await h._settle()
	h._assert_hud("…and that stop says nothing of what a tended patch would bring",
		not JobReadout.has_text(panel, "Once a tended patch"))
	await h._save("build_plants_farm_refused")
	JobReadout.ladder_stop(view, "plant:tended")
	var go := panel.find_child("Go", true, false) as Button
	h._assert_hud("nothing is sent and `Build` is shut until a crop is picked",
		_lines.is_empty() and go != null and go.disabled and go.tooltip_text == Job.NO_CROP_YET)
	await h._settle()
	await h._save("build_plants")
	h._assert_hud("`Sim picks` is a crop to pick", await JobReadout.pick_crop(view, ""))
	await h._settle()
	await _press_go(panel)
	var line := "build cultivate 0 %d %d" % [tile["x"], tile["y"]]
	h._assert_hud("the tended patch stop sends `%s` (%s)" % [line, _lines], _lines.has(line))


func _farm_only() -> void:
	var tile := TileFx.three_role_tile_fixture()
	tile["x"] = OFF_SITE.x
	tile["y"] = OFF_SITE.y
	tile["food_module"] = ""
	tile["food_module_label"] = ""
	tile.erase("food_kind")
	tile["patch_sow_site_refusal"] = ""
	tile["patch_sow_needs_lesson"] = ""
	# Each plant's own price to sow here, as the wire ships it.
	for entry: Dictionary in tile["patch_composition"]:
		entry["sow_work_cost"] = BaseFx.PLANT_SOW_WORK_COST
		entry.erase("rung_quotes")
	tile["patch_field_work_cost"] = BaseFx.PLANT_SOW_WORK_COST
	tile["patch_field_work_remaining"] = BaseFx.PLANT_SOW_WORK_COST
	RungFx.stamp_patch(tile, HudComposeVocab.FORAGE_FORECAST_PREFIX)
	await _stand_tile(tile)
	var row: Array = h._hud._landpanel.view.things_row().things().filter(func(thing: ThingsRow.Thing) -> bool:
		return thing.visible)
	var ids: Array = row.map(func(thing: ThingsRow.Thing) -> String: return String(thing.item.get("id", "")))
	h._assert_hud("ground that can only be farmed shows no plant, and `Build` (%s)" % [ids],
		not ids.has("forage") and ids.has(HudLandPanelVocab.BUILD_ID))
	await h._save("build_farm_only_hex")
	h._hud._jobs.open_about()
	await h._settle()
	h._assert_hud("…and the hex's big view says nobody forages it and it can be farmed",
		JobReadout.has_text(h._hud._jobs.view, Job.FARM_ONLY))
	await h._save("build_farm_only_about")
	h._hud._jobs.close()
	await h._settle()
	h._hud._jobs.open_buildings(Job.SIDE_BUILD)
	await h._settle()
	var panel: BuildingsView = h._hud._jobs.buildings.view
	var model := panel.model()
	var crops: Array = (model.get("crops", []) as Array).filter(func(crop: Dictionary) -> bool:
		return String(crop["species"]) != "")
	var go := panel.find_child("Go", true, false) as Button
	h._assert_hud("the farm is the build there, its %d crops on the panel (%s)" % [CROPS_THERE,
			String((model.get("rung", {}) as Dictionary).get("value", ""))],
		String((model.get("rung", {}) as Dictionary).get("value", "")) == "Farm" and crops.size() == CROPS_THERE)
	h._assert_hud("…shut until a crop is picked", go != null and go.disabled and go.tooltip_text == Job.NO_CROP_YET)
	await h._save("build_farm_only")
	var species := String(crops[0]["species"]) if not crops.is_empty() else ""
	var view: BigView = h._hud._jobs.view
	h._assert_hud("a crop is there to click", await JobReadout.pick_crop(view, species))
	await h._settle()
	await _press_go(panel)
	h._assert_hud("the farm goes up as the crew's own order, naming its crop (%s)" % [_lines],
		_lines.size() == 1 and _lines[0].begins_with("assign_labor ") and _lines[0].contains(" %s " % species))


## A deposit nobody has built on: no ladder in its job, and its one build on the panel.
func _wild_ground(working: Dictionary, verb: String, name: String, goods: String) -> void:
	var tile: Dictionary = _workings._workings_tile([working])
	await _stand_tile(tile)
	h._assert_hud("the working's row opens its job",
		DoorQ.press(h._hud, HudDepositVocab.material_label(working)))
	await h._settle()
	var view: BigView = h._hud._jobs.view
	h._hud._jobs.open_big()
	await h._settle()
	_assert_wild(view, "loose %s" % name)
	h._assert_hud("…and its job leads to `Build`", JobReadout.open_build(view))
	await h._settle()
	await h._save("build_%s" % name)
	_lines = []
	await _press_go(h._hud._jobs.buildings.view)
	var line := "build %s 0 %d %d%s" % [verb, tile["x"], tile["y"], goods]
	h._assert_hud("the %s's `Build` sends `%s` (%s)" % [name, line, _lines], _lines.has(line))


## Woods nobody has felled: what lies on the ground is picked up, and felling is the build.
func _deadfall() -> Dictionary:
	var working: Dictionary = _workings._wood_working(0.0)
	working["rung"] = HudDepositVocab.RUNG_KEY_DEADFALL
	working["build_fraction"] = 1.0
	working["ladder_position"] = 0.0
	for key: String in ["upkeep_demand", "upkeep_supplied", "upkeep_shortfall"]:
		working[key] = 0.0
	working["upkeep_workers_needed"] = 0
	working["has_neglect_grace"] = false
	return working


## What is being raised stands on the hex's first page under its own name, and clicking opens its page.
func _being_raised() -> void:
	var tile := BaseFx.food_tile_fixture()
	# The wire's mark of a build ordered here.
	tile["patch_is_queued"] = true
	_clear()
	h._hud.update_band_alerts([BandFx.cultivating_forage_band_fixture()])
	h._show_tile(tile)
	await h._settle()
	var things: Array = h._hud._landpanel.view.things_row().things().filter(
		func(thing: ThingsRow.Thing) -> bool: return thing.visible \
			and String(thing.item.get("id", "")) == "forage")
	var named := "" if things.is_empty() else String((things[0] as ThingsRow.Thing).item.get("name", ""))
	h._assert_hud("a tended patch being raised stands on the hex under that name (%s)" % named,
		named == "Tended patch")
	await h._save("build_being_raised")
	if not things.is_empty():
		(things[0] as ThingsRow.Thing).pressed.emit()
	await h._settle()
	h._assert_hud("…and clicking it opens its page (%s)" % h._hud._jobs.subject_key(),
		h._hud._jobs.subject_key().begins_with(Job.PATCH_SUBJECT))
	var working: Dictionary = _workings._stone_working(0.0)
	working["is_queued"] = true
	working["build_fraction"] = 0.5
	await _stand_tile(_workings._workings_tile([working]))
	var names: Array = h._hud._landpanel.view.things_row().things().filter(
		func(thing: ThingsRow.Thing) -> bool: return thing.visible).map(
		func(thing: ThingsRow.Thing) -> String: return String(thing.item.get("name", "")))
	h._assert_hud("a quarry being raised stands on the hex under that name (%s)" % [names], names.has("Quarry"))
	await h._save("build_quarry_raising")


# ---- reading and pressing ------------------------------------------------------

## A wild source's job draws no ladder and presses no build of its own.
func _assert_wild(view: BigView, what: String) -> void:
	var parts: Array = view.model().get("parts", [])
	var ids: Array = parts.map(func(part: Dictionary) -> String: return String(part["id"]))
	h._assert_hud("%s has no ladder in its job (%s)" % [what, ids],
		view.section(Job.S_IMPROVE) == null and ids.has(JobParts.BUILD_PART) and not ids.has(JobParts.RUNG))


func _press_stop(view: BigView, rung: String) -> void:
	var stop := JobReadout.ladder_stop(view, rung)
	_lines = []
	var button: Button = stop.get("button", null)
	h._assert_hud("the `%s` stop has a live press" % rung, button != null)
	if button != null:
		button.pressed.emit()
	await h._settle()


func _press_go(panel: BuildingsView) -> void:
	var go := panel.find_child("Go", true, false) as Button
	_lines = []
	h._assert_hud("the panel's press is live", go != null and not go.disabled)
	if go != null and not go.disabled:
		go.pressed.emit()
	await h._settle()


func _rungs(stops: Array[Dictionary]) -> Array:
	return stops.map(func(stop: Dictionary) -> String: return String(stop["rung"]))


func _herd() -> Dictionary:
	var herd := HerdFx.herd_fixture()
	herd["domestication"] = 0.0
	HerdFx.price_animal_build(herd)
	return RungFx.stamp_herd(herd)


func _stand_herd(herd: Dictionary) -> void:
	_clear()
	var tile := HerdFx.compact_herd_tile_fixture()
	tile["herds"] = [herd]
	var shown := herd.duplicate(true)
	shown["tile_info"] = tile
	# The world's own copy of the herd is read over the card's, so both are this one.
	h._set_world_herds([herd])
	h._show_herd(shown)
	await h._settle()


func _stand_tile(tile: Dictionary) -> void:
	_clear()
	h._show_tile(tile)
	await h._settle()


func _clear() -> void:
	# No builders an earlier chapter staffed on its own sources.
	CrewFx.staffed = CrewFx.UNSET
	h._hud._jobs.close()
	h._hud.release_selection()
	h._hud._band_labor._pending_labor.clear()
	h._hud._compose.reset_forage_source()
	h._hud._compose.reset_hunt_source()
	var band := BandFx.band_fixture()
	band["labor_assignments"] = []
	h._hud.update_band_alerts([band])
	_lines = []


func _connect_commands() -> void:
	_taps = {
		"improvement_requested": func(p: Dictionary) -> void:
			_lines.append(String(MAIN_SCRIPT.format_improvement(p, []).get("line", ""))),
		"assign_labor_requested": func(p: Dictionary) -> void:
			_lines.append(String(MAIN_SCRIPT.format_assign_labor(p).get("line", ""))),
	}
	for signal_name: String in _taps:
		h._hud.connect(signal_name, _taps[signal_name])


func _disconnect_commands() -> void:
	for signal_name: String in _taps:
		h._hud.disconnect(signal_name, _taps[signal_name])
