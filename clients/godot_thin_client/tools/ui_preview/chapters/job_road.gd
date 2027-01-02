extends RefCounted

## A ROAD'S JOB (`road:<x>,<y>:<index>`): a road still to come, one to raise, one being built, one kept,
## one short of its keeping, and who it is for. Every press's command string is literal.
##
## One chapter of the `ui_preview` state walk, appended last so no existing frame moves. The road rows
## and the rung catalog are `land_readouts`'s.

## The checkpoints this chapter owes the walk, as a floor (`ui_preview.gd`, `CHAPTER_EXPECTED_CHECKPOINTS`).
const EXPECTED_CHECKPOINTS := 42

const Probe := preload("res://tools/ui_preview/needs_probe.gd")
const LandReadouts := preload("res://tools/ui_preview/chapters/land_readouts.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const CrewFx := preload("res://tools/ui_preview/fixtures_crew.gd")
const DoorQ := preload("res://tools/ui_preview/door_query.gd")
const JobReadout := preload("res://tools/ui_preview/job_readouts.gd")
const Job := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

const NEAR_ID := 11
const FAR_ID := 12
const NEAR_ENTITY := 811
const FAR_ENTITY := 812
const NEAR_NAME := "Pinewold"
const FAR_NAME := "Greyfen"
const FAR_HEXES := 6
const BUILDERS := 2
## Small and wide windows the job is held to.
const SMALL_CANVAS := Vector2i(1280, 800)

var h
var _land
var _lines: Array[String] = []
var _taps: Dictionary = {}


func run(harness) -> void:
	h = harness
	_land = LandReadouts.new()
	_land.h = harness
	for child in h.get_children():
		if child is BandCityPanel:
			child.queue_free()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()
	Probe.close(h._hud)
	var held_builders := CrewFx.staffed
	h._hud.update_route_rungs(_land._route_rung_catalog())
	h._hud.update_intensification([{"faction": 0, "knowledges": {
		HudFloraVocab.KNOWLEDGE_TRACK_ROADBUILDING: 1.0, HudFloraVocab.KNOWLEDGE_TRACK_PAVING: 1.0}}])
	h._hud.update_band_alerts(_bands())
	h._hud._band_labor.set_roads([])
	CrewFx.staffed = CrewFx.UNSET
	_connect_commands()

	await _new_road()
	await _raise_it()
	await _being_built()
	await _stop_building()
	await _kept()
	await _short()
	await _who_keeps()
	await _ways_in_and_out()
	await _sizes()

	_disconnect_commands()
	h._hud._jobs.close()
	h._hud.release_selection()
	CrewFx.staffed = held_builders
	h._hud.update_band_alerts([])
	await h._settle()


# ---- the states ----------------------------------------------------------------

func _new_road() -> void:
	await _open(_road(HudRouteVocab.RUNG_KEY_PATH, 0.3))
	h._assert_hud("ground with no road built is `New road` (%s)" % _model().get("title", ""),
		_model()["title"] == "New road")
	h._assert_hud("…kept by nobody (%s)" % str(_quiet()), _quiet().has("nobody keeps it"))
	h._assert_hud("…with its next rung and who would keep it (%s)" % str(_cols()), _cols() == ["improve", "keeper"])
	h._assert_hud("…the next rung wears in, with nothing to order (%s)" % _col("improve").get("side", ""),
		_col("improve")["figure"] == "Trail" and _col("improve")["side"] == "30%, wearing in"
			and _link("improve") == null)
	h._assert_hud("…and nothing to put down (%s)" % str(_verbs()), _verbs().is_empty())
	await h._save("job_road_new")


func _raise_it() -> void:
	await _open(_road(HudRouteVocab.RUNG_KEY_TRAIL, 1.0))
	h._assert_hud("a trail is headed `Trail`", _model()["title"] == "Trail")
	h._assert_hud("…the dirt road stands as the next rung with its work and `Build` (%s · %s)" % [
			_col("improve").get("figure", ""), _col("improve").get("side", "")],
		_col("improve")["figure"] == "Dirt road" and _col("improve")["side"] == "300 work"
			and _link("improve") != null)
	h._assert_hud("…the cost of keeping it is on the hover",
		String(_col("improve")["tooltip"]).contains("300 work, then 0.45 a turn"))
	h._assert_hud("…kept by the nearest band (%s)" % _col("keeper").get("figure", ""),
		_col("keeper")["figure"] == NEAR_NAME and _col("keeper")["name"] == Job.WHO)
	await h._save("job_road_trail")
	await _build_from_the_row()
	_lines_are(["build grade 0 11 9 36"], "`Build` sends `build grade 0 11 9 36`")
	var shut := h._hud._jobs.buildings.view.find_child("Go", true, false) as Button
	h._assert_hud("the panel stays, its press shut as the road is being built",
		h._hud._jobs.is_open() and shut != null and shut.disabled and shut.tooltip_text == Job.ORDERED_BUILT)
	h._hud._jobs.on_action(JobModel.action(Job.OP_BUILD, {"verb": SourceForecast.IMPROVEMENT_GRADE}))
	_lines_are([], "a rung already building sends nothing")
	(h._hud._jobs.buildings.view.find_child("Close", true, false) as Button).pressed.emit()
	await h._settle()


func _being_built() -> void:
	var road := _road(HudRouteVocab.RUNG_KEY_TRAIL, 0.3)
	road[SourceForecast.FORECAST_BUILDERS_CAP_KEY] = BUILDERS + BUILDERS
	await _open(road, BUILDERS)
	h._assert_hud("a road being built counts its builders (%s %s)" % [_col("hands").get("figure", ""),
			_col("hands").get("side", "")],
		_col("hands")["figure"] == "2" and _col("hands")["side"] == "building")
	h._assert_hud("…its rung reads how far it has got and how long is left, with no `Build` (%s)"
			% _col("improve").get("side", ""),
		String(_col("improve")["side"]).begins_with("30%, about ") and _link("improve") == null)
	await h._save("job_road_building")
	await _open(road, 0)
	h._assert_hud("with nobody free to build, the hands say so in red (%s)" % _col("hands").get("note", ""),
		_col("hands")["note"] == "nobody is building" and _col("hands")["note_tone"] == LookStyle.Tone.DANGER)
	await h._save("job_road_nobody_building")


func _kept() -> void:
	await _open(_road(HudRouteVocab.RUNG_KEY_DIRT_ROAD, 1.0, NEAR_ID))
	h._assert_hud("a road of ours says who keeps it (%s)" % str(_quiet()), _quiet().has("Pinewold keeps it"))
	h._assert_hud("…and heads the keeper's column `Kept by`", _col("keeper")["name"] == Job.KEPT_BY)
	h._assert_hud("…counts the hands its keeping wants",
		_col("hands")["figure"] == "4" and _col("hands")["side"] == "to keep it")
	h._assert_hud("…and offers `Stop keeping it` (%s)" % str(_verbs()), _verbs() == ["Stop keeping it"])
	await h._save("job_road_kept")
	await _press_verb("Stop keeping it")
	_lines_are(["abandon 0 route 9 36"], "`Stop keeping it` sends `abandon 0 route 9 36`")
	h._assert_hud("…once: the verb goes until the next turn", _verbs().is_empty())
	await _open(_road(HudRouteVocab.RUNG_KEY_PAVED_ROAD, 1.0, NEAR_ID))
	h._assert_hud("the top rung offers nothing further (%s)" % _col("improve").get("side", ""),
		_col("improve")["side"] == Job.NO_NEXT)


func _short() -> void:
	var road := _road(HudRouteVocab.RUNG_KEY_DIRT_ROAD, 1.0, NEAR_ID, 1.7, 3)
	await _open(road)
	h._assert_hud("a road short of keeping says `washing out` once, in red (%s)" % str(_quiet()),
		_quiet().has("washing out"))
	h._assert_hud("…and its condition says when it reverts and what is short (%s · %s · %s)" % [
			_col("condition").get("figure", ""), _col("condition").get("side", ""),
			_col("condition").get("note", "")],
		_col("condition")["figure"] == "Reverts" and _col("condition")["side"] == "in 3 turns"
			and _col("condition")["note"] == "short 2 hands")
	await h._save("job_road_short")
	await _big()
	await h._save("job_road_short_big")
	var stone := _road(HudRouteVocab.RUNG_KEY_PAVED_ROAD, 1.0, NEAR_ID, 0.0, 1)
	stone["upkeep_material_demand"] = 0.25
	stone["upkeep_material_supplied"] = 0.05
	await _open(stone)
	h._assert_hud("a road out of stone names the good (%s)" % _col("condition").get("note", ""),
		_col("condition").get("side", "") == "next turn"
			and String(_col("condition").get("note", "")) == "short 0.2 stone")


func _who_keeps() -> void:
	# The far band keeps it: the job opens on the keeper, not the nearest.
	await _open(_road(HudRouteVocab.RUNG_KEY_DIRT_ROAD, 1.0, FAR_ID))
	h._assert_hud("a road another of our bands keeps opens on that band (%s)" % _col("keeper").get("figure", ""),
		_col("keeper")["figure"] == FAR_NAME)
	await _big()
	var who: Control = h._hud._jobs.view.section(Job.S_WHO)
	h._assert_hud("…and `Who` lists both with their free hands and distance",
		who != null and JobReadout.has_text(who, NEAR_NAME) and JobReadout.has_text(who, "free")
			and JobReadout.has_text(who, "6 hexes"))
	await h._save("job_road_big_who")
	await _press_build()
	_lines_are(["build pave 0 12 9 36"], "its keeper paves with `build pave 0 12 9 36`")
	await _open(_road(HudRouteVocab.RUNG_KEY_DIRT_ROAD, 1.0, FAR_ID))
	h._hud._jobs.on_action(JobModel.action(Job.OP_BAND, {"entity": NEAR_ENTITY}))
	await h._settle()
	h._assert_hud("picking a band that does not keep it heads the column `Who` (%s %s)" % [
			_col("keeper").get("name", ""), _col("keeper").get("figure", "")],
		_col("keeper")["name"] == "Who" and _col("keeper")["figure"] == NEAR_NAME)
	h._assert_hud("…and refuses the rung in the keeper's name (%s)" % _col("improve").get("note", ""),
		_col("improve")["note"] == "Greyfen keeps it" and _link("improve") == null)
	await h._save("job_road_other_keeper")
	# No band of ours at all: nobody to keep it, and no column for it.
	var held: Array = h._hud._band_labor.player_bands().duplicate(true)
	await _open(_road(HudRouteVocab.RUNG_KEY_TRAIL, 1.0))
	h._hud.update_band_alerts([])
	h._hud._band_labor.set_panel_band({})
	h._hud._jobs._panel.refresh()
	await h._settle()
	h._assert_hud("with no band the job asks for one and names no keeper (%s)" % str(_cols()),
		not _cols().has("keeper") and _col("improve")["note"] == "Pick a band first")
	h._hud.update_band_alerts(held)


func _ways_in_and_out() -> void:
	await _open(_road(HudRouteVocab.RUNG_KEY_TRAIL, 1.0))
	h._assert_hud("the road's name on the card opened the job (%s)" % h._hud._jobs.subject_key(),
		h._hud._jobs.subject_key() == "road:9,36:0")
	h._hud._jobs.on_action(JobModel.action(Job.OP_BACK))
	await h._settle()
	h._assert_hud("the ground's name goes back to the hex", not h._hud._jobs.is_open())
	var name: Button = null
	for thing: ThingsRow.Thing in h._hud._jobs._panel.view.things_row().things():
		if String(thing.item["id"]) == "road:0" and thing.openable:
			name = thing
	h._assert_hud("the hex's road is a thing that opens", name != null)
	if name != null:
		name.pressed.emit()
	await h._settle()
	await h._settle()
	h._assert_hud("…that opens the same job", h._hud._jobs.subject_key() == "road:9,36:0")


func _sizes() -> void:
	h._canvas_size = SMALL_CANVAS
	await h._ensure_canvas()
	var road := _road(HudRouteVocab.RUNG_KEY_DIRT_ROAD, 1.0, NEAR_ID, 1.7, 3)
	await _open(road)
	await h._save("job_road_small")
	await _big()
	await h._save("job_road_small_big")
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()


# ---- standing up a road and its job -------------------------------------------

func _bands() -> Array:
	var out: Array = []
	for spec in [[NEAR_ID, NEAR_ENTITY, NEAR_NAME, 1], [FAR_ID, FAR_ENTITY, FAR_NAME, FAR_HEXES]]:
		var band := BandFx.band_fixture()
		band["band_id"] = spec[0]
		band["entity"] = spec[1]
		band["name"] = spec[2]
		band["id"] = spec[2]
		band["pos"] = [_land.ROAD_TILE.x + int(spec[3]), _land.ROAD_TILE.y]
		band["current_x"] = _land.ROAD_TILE.x + int(spec[3])
		band["current_y"] = _land.ROAD_TILE.y
		out.append(band)
	return out


## A road row of `rung`, its bill the rung's own.
func _road(rung: String, meter: float, keeper: int = -1, shortfall: float = 0.0, grace: int = 6) -> Dictionary:
	var demand := 0.0
	var wants := 0
	if rung == HudRouteVocab.RUNG_KEY_DIRT_ROAD:
		demand = _land.ROAD_DEMAND_DIRT
		wants = _land.ROAD_WANTS_DIRT
	elif rung == HudRouteVocab.RUNG_KEY_PAVED_ROAD:
		demand = _land.ROAD_DEMAND_PAVED
		wants = _land.ROAD_WANTS_PAVED
	return _land._road_fixture(rung, meter, demand, shortfall, wants, grace, demand > 0.0,
		_land.ROAD_FRICTION_DIRT, _land.ROAD_LINK_DIRT if demand > 0.0 else 0, keeper)


## The hex with `road` on it picked and its job opened from the card's road row.
func _open(road: Dictionary, builders: int = -1) -> void:
	h._hud._jobs.close()
	h._hud.release_selection()
	var tile: Dictionary = _land._road_tile_fixture(road)
	if builders >= 0:
		road[SourceForecast.FORECAST_BUILDERS_STAFFED_KEY] = builders
	h._hud._band_labor.set_roads([road])
	h._show_tile(tile)
	await h._settle()
	_lines = []
	DoorQ.press(h._hud, HudRouteVocab.ROAD_ROW)
	await h._settle()
	await h._settle()


func _big() -> void:
	h._hud._jobs.open_big()
	await h._settle()
	await h._settle()


## `Stop building` takes the road out of the queue.
func _stop_building() -> void:
	var road := _road(HudRouteVocab.RUNG_KEY_TRAIL, 0.3, NEAR_ID)
	road[SourceForecast.FORECAST_BUILDERS_CAP_KEY] = BUILDERS + BUILDERS
	await _open(road, BUILDERS)
	await _press_verb(Job.STOP_BUILDING)
	h._assert_hud("`Stop building` sends the road's unqueue (%s)" % str(_lines),
		_lines.size() == 1 and _lines[0].begins_with("unqueue 0 ") and _lines[0].contains(" route "))
	_lines = []


# ---- reading and pressing -----------------------------------------------------

func _model() -> Dictionary:
	return h._hud._jobs.model()


func _col(id: String) -> Dictionary:
	for column: Dictionary in _model().get("columns", []):
		if String(column["id"]) == id:
			return column
	return {}


func _cols() -> Array:
	return (_model().get("columns", []) as Array).map(func(c: Dictionary) -> String: return String(c["id"]))


func _quiet() -> Array:
	return (_model().get("quiet", []) as Array).map(func(q: Dictionary) -> String: return String(q["text"]))


func _verbs() -> Array:
	return (_model().get("verbs", []) as Array).map(func(v: Dictionary) -> String: return String(v["word"]))


func _link(id: String) -> Variant:
	var links: Array = _col(id).get("links", [])
	return null if links.is_empty() else links[0]


## A trail's order has one door in the row: `Build`, then the panel's own `Build`.
func _build_from_the_row() -> void:
	var part: JobRow.Part = h._hud._landpanel.view.job_row().part(JobParts.BUILD_PART)
	var presses: Array = [] if part == null else part.find_children("*", "Button", true, false)
	h._assert_hud("the trail's row draws `Build`", not presses.is_empty())
	if presses.is_empty():
		return
	(presses[0] as Button).pressed.emit()
	await h._settle()
	var go := h._hud._jobs.buildings.view.find_child("Go", true, false) as Button
	h._assert_hud("…and the panel it opens has a live press", go != null and not go.disabled)
	if go != null and not go.disabled:
		go.pressed.emit()
	await h._settle()


## Press the drawn link of a panel column.
func _press_link(id: String) -> void:
	var link: Variant = _link(id)
	var button := null if link == null else JobReadout.button(h._hud._jobs._panel.view, String(link["text"]))
	h._assert_hud("the `%s` column draws its press" % id, button != null)
	if button != null:
		button.pressed.emit()
	await h._settle()


func _press_verb(word: String) -> void:
	var button := JobReadout.button(h._hud._jobs._panel.view, word)
	h._assert_hud("the heading draws `%s`" % word, button != null)
	if button != null:
		button.pressed.emit()
	await h._settle()


## The road's next rung: the big view's `Improve` on a road built, the panel's `Build` on a trail.
func _press_build() -> void:
	var button := JobReadout.improve_button(h._hud._jobs.view, "pave")
	if button == null:
		button = JobReadout.improve_button(h._hud._jobs.view, "grade")
	h._assert_hud("the road's next rung has its press", button != null)
	if button != null:
		button.pressed.emit()
	await h._settle()


# ---- commands -------------------------------------------------------------------

func _connect_commands() -> void:
	_taps = {
		"improvement_requested": func(p: Dictionary) -> void:
			_lines.append(String(MAIN_SCRIPT.format_improvement(p, []).get("line", ""))),
		"abandon_requested": func(p: Dictionary) -> void:
			_lines.append(String(MAIN_SCRIPT.format_abandon(p).get("line", ""))),
		"tribe_command_requested": func(p: Dictionary) -> void:
			_lines.append(String(MAIN_SCRIPT.format_tribe_command(p).get("line", ""))),
		"unqueue_requested": func(p: Dictionary) -> void:
			_lines.append(String(MAIN_SCRIPT.format_unqueue(p).get("line", ""))),
	}
	for name: String in _taps:
		h._hud.connect(name, _taps[name])


func _disconnect_commands() -> void:
	for name: String in _taps:
		h._hud.disconnect(name, _taps[name])


func _lines_are(expected: Array, label: String) -> void:
	h._assert_hud("%s (got %s)" % [label, str(_lines)], _lines == Array(expected, TYPE_STRING, "", null))
	_lines = []
