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
const LandReadouts := preload("res://tools/ui_preview/chapters/land_readouts.gd")
const NARROW_CANVAS := Vector2i(1280, 800)
const WIDE_CANVAS := Vector2i(3840, 1050)
const SMALLEST_CANVAS := Vector2i(1024, 768)
## The longest name a band is given.
const LONG_BAND := "Shepherd's Fold"
## A big band's free hands, which `From`'s second line says in three figures.
const MANY_IDLE := 120
const FROM_ARROWS := 2
## An animal drawn as a group, far wider than it is tall.
const WIDE_ANIMAL := "Snow Hare Warren"
## More steps than any hex has subjects.
const STEPS_ROUND := 8
## Rounding in a laid-out rect.
const ROW_SLACK := 1.0
const DoorQ := preload("res://tools/ui_preview/door_query.gd")
const Workings := preload("res://tools/ui_preview/chapters/workings.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const ForageFx := preload("res://tools/ui_preview/fixtures_forage.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const RungFx := preload("res://tools/ui_preview/fixtures_rung.gd")
const TileFx := preload("res://tools/ui_preview/fixtures_tile.gd")
const KnowledgeFx := preload("res://tools/ui_preview/fixtures_knowledge.gd")
const JobReadout := preload("res://tools/ui_preview/job_readouts.gd")
const Job := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

const SECOND_BAND := "Brookfell"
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
	await _wild_ground(_workings._stone_working(0.0), "quarry", "stone", " stone", "stone 1")
	await _wild_ground(_deadfall(), "fell", "wood", " wood", "wood 0.5 0")

	await _being_raised()
	await _wide_pictures()
	# Every lesson known for the presses that follow.
	h._hud.update_intensification([{"faction": 0, "knowledges": {"cultivation": 1.0, "herding": 1.0,
		"seed_selection": 1.0, "penning": 1.0, "worked_land": 1.0, "woodcraft": 1.0, "quarrying": 1.0}}])
	await _crop_not_yet_chosen()
	await _asking_sends_nothing()
	await _build_keeps_what_was_set()
	await _from_name_lists_the_bands()
	await _ordered_is_stopped_by_name()
	await _focus_survives()
	await _road_has_one_press()
	await _rows_never_overlap()
	await _tamed_herd_says_it_starts()
	await _wide_pictures_clear_their_names()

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
	h._assert_hud("what a tamed herd would bring is not on the wild herd's job",
		not JobReadout.has_text(view, "Once a tamed herd"))
	h._assert_hud("…its job, the hex's one thing, leads to `Build`", JobReadout.open_build(view))
	await h._settle()
	h._assert_hud("…where the tamed herd's stop says it (%s)" % str(JobReadout.lines(h._hud._jobs.buildings.view)),
		JobReadout.has_text(h._hud._jobs.buildings.view, "Once a tamed herd"))
	await h._save("build_herd")
	var stops := JobReadout.ladder_stops(view)
	h._assert_hud("the herd's stops are the tamed herd and the pen (%s)" % [_rungs(stops)],
		_rungs(stops) == ["animal:pastoral", "animal:pen"])
	h._assert_hud("a pen is refused on a wild herd, dim with its reason (%s)" % [stops[1]["face"]],
		stops[1]["button"] == null and String(stops[1]["face"]) != "")
	JobReadout.ladder_stop(view, "animal:pen")
	await h._settle()
	await h._save("build_herd_pen")
	JobReadout.ladder_stop(view, "animal:pastoral")
	await h._settle()
	h._assert_hud("…and by the press it says the crew will hunt there too",
		_says_it_starts(h._hud._jobs.buildings.view, Job.DOES_HUNT))
	await h._save("build_herd_starts")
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
	h._assert_hud("the panel says the crew will hunt there too, before the press",
		_says_it_starts(panel, Job.DOES_HUNT))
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
		_lines == ["assign_labor 0 %d hunt %s 0.5 0" % [_crew_band(), SECOND_HERD_ID],
			"build tame 0 %s" % SECOND_HERD_ID])


func _wild_plants() -> void:
	# Ground whose plants will never climb a rung has nothing of theirs to build.
	var barren := BaseFx.unbuilt(BaseFx.food_tile_fixture())
	for entry: Dictionary in barren.get("patch_composition", []):
		entry["can_cultivate"] = false
		entry["can_sow"] = false
		entry.erase("rung_quotes")
	RungFx.stamp_patch(barren, HudComposeVocab.FORAGE_FORECAST_PREFIX)
	await _stand_tile(barren)
	h._assert_hud("plants that never climb are not offered under `Build` (%s)" % _build_hover(),
		not _build_hover().contains("patch") and not _build_hover().contains("farm"))
	var tile := BaseFx.unbuilt(BaseFx.food_tile_fixture())
	await _stand_tile(tile)
	h._assert_hud("`Build`'s hover names the wild things with the stores (%s)" % _build_hover(),
		_build_hover().contains("tended patch"))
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
	h._assert_hud("…and nothing is said of starting work while the press is shut",
		not _says_it_starts(panel, Job.DOES_GATHER))
	h._assert_hud("`Sim picks` is a crop to pick", await JobReadout.pick_crop(view, ""))
	await h._settle()
	h._assert_hud("with a crop, the panel says the crew will gather there too",
		_says_it_starts(panel, Job.DOES_GATHER))
	await h._save("build_plants_starts")
	await _press_go(panel)
	var line := "build cultivate 0 %d %d" % [tile["x"], tile["y"]]
	var at := [_crew_band(), tile["x"], tile["y"]]
	h._assert_hud("the tended patch stop sends the crop, the crew and `%s`, and no more (%s)" % [line, _lines],
		_lines == ["assign_labor 0 %d forage %d %d 0.5 wild_emmer 0" % at,
			"assign_labor 0 %d forage %d %d 0.5 0" % at, line])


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
	var stepped: Array = await _step_keys_of(tile)
	h._assert_hud("stepping `‹ ›` from the herd there never reaches a farm job (%s)" % [stepped],
		not stepped.is_empty() and not stepped.any(func(key: String) -> bool:
			return key.begins_with(Job.PATCH_SUBJECT)))
	await _stand_tile(tile)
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
func _wild_ground(working: Dictionary, verb: String, name: String, goods: String, crew: String) -> void:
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
	var does := Job.DOES_CUT if name == "wood" else Job.DOES_DIG
	h._assert_hud("…and says the crew will %s there too" % does.trim_suffix("s"),
		_says_it_starts(h._hud._jobs.buildings.view, does))
	await h._save("build_%s" % name)
	_lines = []
	await _press_go(h._hud._jobs.buildings.view)
	var line := "build %s 0 %d %d%s" % [verb, tile["x"], tile["y"], goods]
	h._assert_hud("the %s's `Build` sends the crew and `%s`, and no more (%s)" % [name, line, _lines],
		_lines == ["assign_labor 0 %d extract %d %d %s" % [_crew_band(), tile["x"], tile["y"], crew], line])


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


## The narrow small row and, at the widest canvas, the pictures of what the walk above does not show.
func _wide_pictures() -> void:
	h._canvas_size = NARROW_CANVAS
	await h._ensure_canvas()
	var tile := BaseFx.food_tile_fixture()
	tile["patch_is_queued"] = true
	_clear()
	h._hud.update_band_alerts([BandFx.cultivating_forage_band_fixture()])
	h._show_tile(tile)
	await h._settle()
	for thing: ThingsRow.Thing in h._hud._landpanel.view.things_row().things():
		if thing.visible and String(thing.item.get("id", "")) == "forage":
			thing.pressed.emit()
	await h._settle()
	h._assert_hud("at 1280 the small row still says what is being built",
		JobReadout.has_text(h._hud, Job.NEXT_BUILDING))
	await h._save("build_row_narrow")

	h._canvas_size = WIDE_CANVAS
	await h._ensure_canvas()
	var land := LandReadouts.new()
	land.h = h
	var road: Dictionary = land._road_fixture(HudRouteVocab.RUNG_KEY_TRAIL, 1.0, 0.0, 0.0, 0, 6, false,
		land.ROAD_FRICTION_DIRT, 0, -1)
	h._hud.update_route_rungs(land._route_rung_catalog())
	h._hud.update_intensification([{"faction": 0, "knowledges": {
		HudFloraVocab.KNOWLEDGE_TRACK_ROADBUILDING: 1.0, HudFloraVocab.KNOWLEDGE_TRACK_PAVING: 1.0}}])
	_clear()
	h._hud._band_labor.set_roads([road])
	h._show_tile(land._road_tile_fixture(road))
	await h._settle()
	h._hud._jobs.open_buildings(Job.SIDE_BUILD)
	await h._settle()
	await h._save("build_wide_dirt_road")
	h._hud._band_labor.set_roads([])

	# Every lesson known, so the pictures show what can be pressed.
	h._hud.update_intensification([{"faction": 0, "knowledges": {"cultivation": 1.0, "herding": 1.0,
		"seed_selection": 1.0, "penning": 1.0}}])
	var tamed := HerdFx.fully_tamed_herd_fixture()
	await _stand_herd(tamed)
	h._job_herd(tamed)
	await h._settle()
	h._hud._jobs.open_big(Job.S_IMPROVE)
	await h._settle()
	await h._settle()
	h._hud._jobs.view.show_section(Job.S_IMPROVE)
	await h._settle()
	await h._settle()
	var improve: Control = h._hud._jobs.view.section(Job.S_IMPROVE)
	h._assert_hud("a tamed herd's page offers `Improve`",
		improve != null and improve.is_visible_in_tree())
	await h._save("build_wide_tamed_herd")

	# A hex nothing has been ordered on.
	await _stand_tile(BaseFx.unbuilt(BaseFx.food_tile_fixture()))
	h._hud._jobs.open_buildings(Job.SIDE_BUILD)
	await h._settle()
	var panel := JobReadout.panel_of(h._hud._jobs.view)
	for stop: String in ["plant:tended", "plant:farm"]:
		JobReadout.ladder_stop(h._hud._jobs.view, stop)
		await h._settle()
		await h._save("build_wide_stop_%s" % stop.get_slice(":", 1))
	h._assert_hud("every crop is named beside its number", JobReadout.has_text(panel, "Wild grain"))

	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()


# ---- a crop not yet chosen ------------------------------------------------------

func _crop_not_yet_chosen() -> void:
	var tile := _tended()
	await _stand_tile(tile)
	await _open_small_row()
	var press := _row_press()
	h._assert_hud("a stop still asking for a crop keeps a live `Improve` in the small row (%s)" % [
			"none" if press == null else press.text],
		press != null and not press.disabled and press.text == Job.IMPROVE_GO)
	_lines = []
	if press != null:
		press.pressed.emit()
	await h._settle()
	await h._settle()
	h._assert_hud("…it opens the big view on the crops and sends nothing (%s)" % [_lines],
		_lines.is_empty() and h._hud._jobs.view.section(Job.S_CROP) != null)
	var crop := String(tile["patch_composition"][0]["species"])
	var committed := _tended()
	committed["patch_committed_species"] = crop
	committed["patch_committed_display_name"] = String(committed["patch_composition"][0]["display_name"])
	await _stand_tile(committed)
	await _open_small_row()
	var card: Dictionary = _rung_part().get("card", {})
	h._assert_hud("a crop the patch is already committed to stands chosen (%s)" % card.get("crop", "-"),
		String(card.get("crop", "")) == crop)


## A press that only asks sends nothing, whoever `From` names; the crew goes with the press that orders.
func _asking_sends_nothing() -> void:
	var tile := _tended()
	await _stand_tile(tile)
	var view: BigView = h._job_patch(tile)
	await h._settle()
	var improve := JobReadout.improve_button(view, "sow")
	_lines = []
	if improve != null:
		improve.pressed.emit()
	await h._settle()
	await h._settle()
	h._assert_hud("`Improve` on a patch nobody works asks for the crop and sends nothing (%s)" % [_lines],
		improve != null and _lines.is_empty() and view.section(Job.S_CROP) != null)
	await _stand_tile(tile)
	var bands := _two_bands(tile)
	h._hud.update_band_alerts(bands)
	h._show_tile(tile)
	await h._settle()
	view = h._job_patch(tile)
	await h._settle()
	h._hud._jobs.on_action(JobModel.action(Job.OP_BAND, {"entity": bands[1]["entity"]}))
	await h._settle()
	improve = JobReadout.improve_button(view, "sow")
	_lines = []
	if improve != null:
		improve.pressed.emit()
	await h._settle()
	h._assert_hud("…the same with `From` on a band that does not work it (%s)" % [_lines],
		improve != null and _lines.is_empty())


# ---- `Build` keeps what was set -------------------------------------------------

func _build_keeps_what_was_set() -> void:
	var herd := _herd()
	await _stand_herd(herd)
	var bands := _two_bands({})
	h._hud.update_band_alerts(bands)
	h._show_herd(herd)
	await h._settle()
	var view: BigView = h._job_herd(herd)
	await h._settle()
	await _set_on_job(bands[1], 0.8)
	h._hud._jobs.on_action(JobModel.action(Job.OP_PRIORITY, {"level": HudWorkVocab.WORK_PRIORITY_HIGH}))
	await h._settle()
	var set_here := _composed(h._hud._jobs.facts())
	JobReadout.open_build(view)
	await h._settle()
	var carried := _composed(h._hud._jobs.facts())
	h._assert_hud("a herd's `Build` takes the band, take, priority and At most into the panel (%s, %s)"
			% [set_here, carried], carried == set_here and h._hud._jobs.is_hosted())
	await _press_go(h._hud._jobs.buildings.view)
	h._assert_hud("…and the panel sends them (%s)" % [_lines],
		not _lines.is_empty() and _lines[0].begins_with("assign_labor 0 %d hunt %s 0.8 " % [
			int(bands[1]["band_id"]), herd["id"]]))

	var tile := BaseFx.unbuilt(BaseFx.food_tile_fixture())
	await _stand_tile(tile)
	bands = _two_bands({})
	h._hud.update_band_alerts(bands)
	h._show_tile(tile)
	await h._settle()
	view = h._job_patch(tile)
	await h._settle()
	await _set_on_job(bands[1], 0.8)
	set_here = _composed(h._hud._jobs.facts())
	JobReadout.open_build(view)
	await h._settle()
	carried = _composed(h._hud._jobs.facts())
	h._assert_hud("a patch's `Build` keeps them (%s, %s)" % [set_here, carried], carried == set_here)

	var working: Dictionary = _workings._stone_working(0.0)
	await _stand_tile(_workings._workings_tile([working]))
	bands = _two_bands({})
	h._hud.update_band_alerts(bands)
	await h._settle()
	DoorQ.press(h._hud, HudDepositVocab.material_label(working))
	await h._settle()
	h._hud._jobs.open_big()
	await h._settle()
	await _set_on_job(bands[1], 0.8)
	set_here = _composed(h._hud._jobs.facts())
	JobReadout.open_build(h._hud._jobs.view)
	await h._settle()
	carried = _composed(h._hud._jobs.facts())
	h._assert_hud("a deposit's `Build` keeps them (%s, %s)" % [set_here, carried], carried == set_here)


func _set_on_job(band: Dictionary, floor_value: float) -> void:
	for action: Dictionary in [JobModel.action(Job.OP_BAND, {"entity": band["entity"]}),
			JobModel.action(Job.OP_FLOOR, {"value": floor_value, "committed": true}),
			JobModel.action(Job.OP_MAX, {"value": 2, "floor": 0, "upper": 20})]:
		h._hud._jobs.on_action(action)
		await h._settle()


func _composed(facts: Dictionary) -> Array:
	return [int((facts.get("band", {}) as Dictionary).get("entity", -1)), facts.get("floor"), facts.get("max"),
		facts.get("priority"), facts.get("chosen_take")]


# ---- `From`'s name -------------------------------------------------------------

func _from_name_lists_the_bands() -> void:
	var herd := _herd()
	await _stand_herd(herd)
	var bands := _two_bands({})
	h._hud.update_band_alerts(bands)
	h._show_herd(herd)
	await h._settle()
	var view: BigView = h._job_herd(herd)
	await h._settle()
	JobReadout.open_build(view)
	await h._settle()
	var panel: BuildingsView = h._hud._jobs.buildings.view
	await _press_from_name(panel)
	var list := panel.find_child("Who", true, false)
	h._assert_hud("`From`'s name lists the bands in place of the picked thing",
		list != null and JobReadout.has_text(list, SECOND_BAND)
			and panel.find_child("Detail", true, false) == null)
	await h._save("build_from_list")
	await _press_from_name(panel)
	h._assert_hud("…and pressed again goes back", panel.find_child("Who", true, false) == null
		and panel.find_child("Detail", true, false) != null)
	await _press_from_name(panel)
	list = panel.find_child("Who", true, false)
	var other: Button = null if list == null else JobReadout.button(list, SECOND_BAND)
	if other != null:
		other.pressed.emit()
	await h._settle()
	h._assert_hud("…choosing a band takes it and closes the list (%s)"
			% (panel.model().get("from", {}) as Dictionary).get("value", "-"),
		panel.find_child("Who", true, false) == null
			and String((panel.model().get("from", {}) as Dictionary).get("value", "")) == SECOND_BAND)


func _press_from_name(panel: BuildingsView) -> void:
	var from := panel.find_child("From", true, false)
	var name_link := null if from == null else from.find_child("Word", true, false) as Button
	if name_link != null:
		name_link.pressed.emit()
	await h._settle()


# ---- an order is stopped by its own word ----------------------------------------

func _ordered_is_stopped_by_name() -> void:
	var herd := _herd()
	await _stand_herd(herd)
	var view: BigView = h._job_herd(herd)
	JobReadout.open_build(view)
	await h._settle()
	var panel: BuildingsView = h._hud._jobs.buildings.view
	await _press_go(panel)
	var go := panel.find_child("Go", true, false) as Button
	h._assert_hud("after `Build` the press stays in its place, shut, saying it is being built (%s)" % [
			"none" if go == null else [go.text, go.disabled, go.tooltip_text]],
		go != null and go.disabled and go.text == Job.BUILD and go.tooltip_text.begins_with(Job.ORDERED_BUILT))
	_lines = []
	var stop := panel.find_child("StopBuilding", true, false) as Button
	h._assert_hud("…and `Stop building` is a word by the heading", stop != null and stop.text == Job.STOP_BUILDING)
	await h._save("build_ordered")
	if stop != null:
		stop.pressed.emit()
	await h._settle()
	h._assert_hud("…which sends the cancel line (%s)" % [_lines],
		_lines.size() == 1 and _lines[0].begins_with("unqueue "))

	var tile := BaseFx.food_tile_fixture()
	tile["patch_is_queued"] = true
	await _stand_tile(tile)
	h._hud.update_band_alerts([BandFx.cultivating_forage_band_fixture()])
	h._show_tile(tile)
	await h._settle()
	view = h._job_patch(tile)
	await h._settle()
	h._hud._jobs.view.show_section(Job.S_IMPROVE)
	await h._settle()
	var section: Control = view.section(Job.S_IMPROVE)
	var shut: Array = [] if section == null else section.find_children("*", "Button", true, false).filter(
		func(button: Button) -> bool: return (button.is_visible_in_tree() and button.text == Job.IMPROVE_GO
			and button.disabled))
	var word: Button = null if section == null else JobReadout.button(section, Job.STOP_BUILDING)
	h._assert_hud("the big view's Improve says the same: a shut press and `Stop building` (%d)" % shut.size(),
		not shut.is_empty() and word != null and JobReadout.has_text(section, Job.ORDERED_BUILT))
	await h._save("build_ordered_big")
	_lines = []
	if word != null:
		word.pressed.emit()
	await h._settle()
	h._assert_hud("…and it sends the cancel line (%s)" % [_lines],
		_lines.size() == 1 and _lines[0].begins_with("unqueue "))


# ---- focus and the road --------------------------------------------------------

func _focus_survives() -> void:
	await _stand_tile(BaseFx.unbuilt(BaseFx.food_tile_fixture()))
	h._hud._jobs.open_buildings(Job.SIDE_BUILD)
	await h._settle()
	var panel: BuildingsView = h._hud._jobs.buildings.view
	var crops: Array = panel.find_children("Crop_*", "Button", true, false)
	var picked: Button = null if crops.is_empty() else crops[0]
	var held := ""
	if picked != null:
		held = String(picked.name)
		picked.grab_focus()
		picked.pressed.emit()
	await h._settle()
	var now := panel.get_viewport().gui_get_focus_owner()
	h._assert_hud("keyboard focus stays on the same press through a redraw (%s, %s)" % [held,
			"none" if now == null else String(now.name)],
		held != "" and now != null and now != picked and String(now.name) == held)


func _road_has_one_press() -> void:
	var land := LandReadouts.new()
	land.h = h
	h._hud.update_route_rungs(land._route_rung_catalog())
	h._hud.update_intensification([{"faction": 0, "knowledges": {
		HudFloraVocab.KNOWLEDGE_TRACK_ROADBUILDING: 1.0, HudFloraVocab.KNOWLEDGE_TRACK_PAVING: 1.0}}])
	for case: Array in [[HudRouteVocab.RUNG_KEY_TRAIL, [JobParts.BUILD_PART]],
			[HudRouteVocab.RUNG_KEY_DIRT_ROAD, [JobParts.RUNG]]]:
		var road: Dictionary = land._road_fixture(case[0], 1.0, 0.0, 0.0, 0, 6, false, land.ROAD_FRICTION_DIRT,
			0, -1)
		_clear()
		h._hud._band_labor.set_roads([road])
		h._show_tile(land._road_tile_fixture(road))
		await h._settle()
		for thing: ThingsRow.Thing in h._hud._landpanel.view.things_row().things():
			if thing.visible and String(thing.item.get("id", "")).contains("road"):
				thing.pressed.emit()
				break
		await h._settle()
		var presses: Array = h._hud._jobs.model().get("parts", []).map(
			func(part: Dictionary) -> String: return String(part["id"])).filter(
			func(id: String) -> bool: return id in [JobParts.BUILD_PART, JobParts.RUNG, JobParts.GO])
		h._assert_hud("a %s's small row has one press for its order (%s)" % [case[0], presses],
			presses == case[1])
		await h._save("build_row_road_%s" % case[0])
	h._hud._band_labor.set_roads([])


## A tamed herd nobody hunts: its `Improve` starts the hunt too, in the small row and in the big view.
func _tamed_herd_says_it_starts() -> void:
	h._hud.update_intensification([{"faction": 0, "knowledges": {"cultivation": 1.0, "herding": 1.0,
		"seed_selection": 1.0, "penning": 1.0, "worked_land": 1.0, "woodcraft": 1.0, "quarrying": 1.0}}])
	var herd := HerdFx.fully_tamed_herd_fixture()
	await _stand_herd(herd)
	h._hud._drawercompose.orders.open_herd_job(String(herd["id"]))
	await h._settle()
	await h._settle()
	var row: JobRow = h._hud._landpanel.view.job_row()
	h._assert_hud("a tamed herd nobody hunts says by its small row's `Improve` that the crew will hunt too",
		row.part(JobParts.RUNG) != null and _says_it_starts(row, Job.DOES_KEEP_THEM))
	await h._save("build_row_herd_starts")
	h._hud._jobs.open_big(Job.S_IMPROVE)
	await h._settle()
	var view: BigView = h._hud._jobs.view
	view.show_control(view.section(Job.S_IMPROVE))
	await h._settle()
	h._assert_hud("…and by its big view's `Improve`", _says_it_starts(view, Job.DOES_KEEP_THEM))
	await h._save("build_big_herd_starts")


## Under `Here`, a picture wider than it is tall still ends before its name starts.
func _wide_pictures_clear_their_names() -> void:
	var herd := _herd()
	herd["species"] = WIDE_ANIMAL
	herd["label"] = WIDE_ANIMAL
	var tile := HerdFx.compact_herd_tile_fixture()
	tile["herds"] = [herd]
	h._set_world_herds([herd])
	await _stand_tile(tile)
	h._hud._jobs.open_about()
	await h._settle()
	await h._settle()
	var covered := PackedStringArray()
	var pictured := 0
	for node: Node in h._hud._jobs.view.find_children("Line*", "HBoxContainer", true, false):
		var mark := node.get_child(0) as ObjectPicture
		if mark == null or not mark.is_visible_in_tree() or mark.size.y <= 0.0:
			continue
		var named := node.get_child(1) as Control
		if not named.visible:
			named = node.get_child(2) as Control
		pictured += 1
		var wide := ObjectPicture.width_for(mark.key, mark.size.y, mark.size.y * 2.0)
		var drawn_end := mark.get_global_rect().get_center().x + wide * 0.5
		if named.get_global_rect().position.x < drawn_end:
			covered.append(mark.key)
	h._assert_hud("every picture under `Here` ends before its name (%d pictured; covered: %s)" % [pictured,
		covered], pictured > 0 and covered.is_empty())
	await h._save("build_about_here")


# ---- a narrow row --------------------------------------------------------------

## Every job's small row with the longest band name, at the two narrowest windows: no part lies on another.
func _rows_never_overlap() -> void:
	var land := LandReadouts.new()
	land.h = h
	h._hud.update_route_rungs(land._route_rung_catalog())
	# The game's own interface scale, so the row is as narrow as it is in play.
	UiScaler.fit_in_harness = true
	for canvas: Vector2i in [NARROW_CANVAS, SMALLEST_CANVAS]:
		h._canvas_size = canvas
		await h._ensure_canvas()
		for what: String in ["herd", "patch", "single", "stone", "road"]:
			_clear()
			var bands := _two_bands({})
			for band: Dictionary in bands:
				band["name"] = LONG_BAND
				band["idle_workers"] = MANY_IDLE
				band["working_age"] = MANY_IDLE
			h._hud.update_band_alerts(bands)
			match what:
				"herd":
					var herd := _herd()
					await _stand_herd(herd)
					h._hud.update_band_alerts(bands)
					h._show_herd(herd)
					await h._settle()
					h._hud._drawercompose.orders.open_herd_job(String(herd["id"]))
				"patch", "single":
					var tile := BaseFx.unbuilt(BaseFx.food_tile_fixture())
					if what == "single":
						tile["patch_composition"] = [tile["patch_composition"][0]]
					h._show_tile(tile)
					await h._settle()
					await _open_small_row()
				"stone":
					var working: Dictionary = _workings._stone_working(0.0)
					h._show_tile(_workings._workings_tile([working]))
					await h._settle()
					DoorQ.press(h._hud, HudDepositVocab.material_label(working))
				"road":
					var road: Dictionary = land._road_fixture(HudRouteVocab.RUNG_KEY_DIRT_ROAD, 1.0, 0.0, 0.0, 0, 6,
						false, land.ROAD_FRICTION_DIRT, 0, -1)
					h._hud._band_labor.set_roads([road])
					h._show_tile(land._road_tile_fixture(road))
					await h._settle()
					for thing: ThingsRow.Thing in h._hud._landpanel.view.things_row().things():
						if thing.visible and String(thing.item.get("id", "")).contains("road"):
							thing.pressed.emit()
							break
			await h._settle()
			await h._settle()
			var row: JobRow = h._hud._landpanel.view.job_row()
			var shown: Array = row.find_children("Part_*", "", false, false).filter(
				func(part: Node) -> bool: return (part as Control).visible)
			var lapping := PackedStringArray()
			for i in shown.size():
				var first := (shown[i] as Control).get_global_rect()
				if not row.get_global_rect().grow(ROW_SLACK).encloses(first):
					lapping.append("%s leaves the row" % shown[i].name)
				for j in range(i + 1, shown.size()):
					if first.grow(-ROW_SLACK).intersects((shown[j] as Control).get_global_rect().grow(-ROW_SLACK)):
						lapping.append("%s over %s" % [shown[i].name, shown[j].name])
			h._assert_hud("at %d the %s row's parts lie clear of each other (%d drawn; %s)" % [canvas.x, what,
				shown.size(), lapping], shown.size() > 1 and lapping.is_empty())
			if what != "road":
				h._assert_hud("…the %s row still states what comes home, with both of `From`'s arrows" % what,
					row.part(JobParts.YIELD) != null and _arrows_of(row.part(JobParts.FROM)) == FROM_ARROWS)
			await h._save("build_row_%s_%d" % [what, canvas.x])
		h._hud._band_labor.set_roads([])
	UiScaler.fit_in_harness = false
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	UiScaler.apply()
	await h._ensure_canvas()


func _arrows_of(part: Control) -> int:
	return 0 if part == null else part.find_children("*", "Button", true, false).filter(
		func(node: Node) -> bool:
			return (node as Button).visible and (node as Button).text in [LookStyle.PREV_GLYPH,
				LookStyle.NEXT_GLYPH]).size()


## Every subject `‹ ›` visits from a herd standing on `ground`, going once round.
func _step_keys_of(ground: Dictionary) -> Array:
	var herd := _herd()
	herd["x"] = ground["x"]
	herd["y"] = ground["y"]
	var tile := ground.duplicate(true)
	tile["herds"] = [herd]
	var shown := herd.duplicate(true)
	shown["tile_info"] = tile
	_clear()
	h._set_world_herds([herd])
	h._show_herd(shown)
	await h._settle()
	h._hud._drawercompose.orders.open_herd_job(String(herd["id"]))
	await h._settle()
	var seen: Array = []
	for _turn in STEPS_ROUND:
		var key: String = h._hud._jobs.subject_key()
		if key == "" or seen.has(key):
			break
		seen.append(key)
		var step: Dictionary = h._hud._landpanel.view.model().get("heading_step", {})
		if step.is_empty():
			break
		h._hud._jobs.open(String(step["next"]["key"]))
		await h._settle()
	return seen


## `N go, and hunt here too`, or `1 goes, and hunts here too`, shown somewhere under `root`.
func _says_it_starts(root: Node, does: String) -> bool:
	var one := Job.STARTS_TOO_ONE % does
	var many := (Job.STARTS_TOO % [0, Job.DOES_PLURAL.get(does, does.trim_suffix("s"))]).trim_prefix("0")
	return root.find_children("*", "Label", true, false).any(func(node: Node) -> bool:
		var label := node as Label
		return label.is_visible_in_tree() and (label.text == one or (label.text.ends_with(many)
			and label.text.to_int() > 1)))


# ---- reading and pressing ------------------------------------------------------

## The tile's forage job in the small row of the hex panel.
## The hex's `Build` hover, lower-cased; `""` with no `Build`.
func _build_hover() -> String:
	for thing: ThingsRow.Thing in h._hud._landpanel.view.things_row().things():
		if thing.visible and String(thing.item.get("id", "")) == HudLandPanelVocab.BUILD_ID:
			return String(thing.item.get("hover", "")).to_lower()
	return ""


func _open_small_row() -> void:
	for thing: ThingsRow.Thing in h._hud._landpanel.view.things_row().things():
		if thing.visible and String(thing.item.get("id", "")) == "forage":
			thing.pressed.emit()
	await h._settle()


func _rung_part() -> Dictionary:
	for part: Dictionary in h._hud._jobs.model().get("parts", []):
		if String(part["id"]) == JobParts.RUNG:
			return part
	return {}


func _row_press() -> Button:
	var drawn: JobRow.Part = h._hud._landpanel.view.job_row().part(JobParts.RUNG)
	if drawn == null:
		return null
	for button: Button in drawn.find_children("*", "Button", false, false):
		if button.visible:
			return button
	return null


## A tended patch nobody works, its farm the next stop.
func _tended() -> Dictionary:
	var tile := ForageFx.sowable_tile_fixture()
	tile["patch_cultivation_progress"] = 1.0
	tile["patch_is_cultivated"] = true
	tile["patch_field_progress"] = 0.0
	tile["patch_is_field"] = false
	tile["patch_sow_site_refusal"] = ""
	tile["patch_sow_needs_lesson"] = ""
	for entry: Dictionary in tile["patch_composition"]:
		entry["sow_work_cost"] = BaseFx.PLANT_SOW_WORK_COST
		entry.erase("rung_quotes")
	tile["patch_field_work_cost"] = BaseFx.PLANT_SOW_WORK_COST
	tile["patch_field_work_remaining"] = BaseFx.PLANT_SOW_WORK_COST
	return RungFx.stamp_patch(BaseFx.price_plant_build(tile), HudComposeVocab.FORAGE_FORECAST_PREFIX)


## The band that works `worked` (none where it is empty) and a second one.
func _two_bands(worked: Dictionary) -> Array:
	var first := BandFx.band_fixture() if worked.is_empty() else BandFx.cultivating_forage_band_fixture()
	if worked.is_empty():
		first["labor_assignments"] = []
	else:
		for row: Dictionary in first["labor_assignments"]:
			row["target_x"] = worked["x"]
			row["target_y"] = worked["y"]
	var second := first.duplicate(true)
	second["entity"] = int(first["entity"]) + 1
	second["band_id"] = int(first["band_id"]) + 1
	second["name"] = SECOND_BAND
	second["id"] = SECOND_BAND
	second["labor_assignments"] = []
	return [first, second]


func _crew_band() -> int:
	return int(BandFx.band_fixture()["band_id"])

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
		"unqueue_requested": func(p: Dictionary) -> void:
			_lines.append(String(MAIN_SCRIPT.format_unqueue(p).get("line", ""))),
	}
	for signal_name: String in _taps:
		h._hud.connect(signal_name, _taps[signal_name])


func _disconnect_commands() -> void:
	for signal_name: String in _taps:
		h._hud.disconnect(signal_name, _taps[signal_name])
