extends RefCounted

## THE GATHER JOB: a patch's job in the bottom panel and its big view, state by state, with each press's
## command string checked.
##
## One chapter of the `ui_preview` state walk, appended last so no existing frame moves.

## The checkpoints this chapter owes the walk, as a floor (`ui_preview.gd`, `CHAPTER_EXPECTED_CHECKPOINTS`).
const EXPECTED_CHECKPOINTS := 102

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const CrewFx := preload("res://tools/ui_preview/fixtures_crew.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const TileFx := preload("res://tools/ui_preview/fixtures_tile.gd")
const RungFx := preload("res://tools/ui_preview/fixtures_rung.gd")
const ForageFx := preload("res://tools/ui_preview/fixtures_forage.gd")
const ForecastFx := preload("res://tools/ui_preview/fixtures_forecast.gd")
const Job := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const Job_readouts := preload("res://tools/ui_preview/job_readouts.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

var h

const BAND_ENTITY := 941
const OTHER_ENTITY := 942
const HEX := Vector2i(66, 10)
const FAR_HEX := Vector2i(66, 22)
const APRON := 2
const IDLE := 9
const CREW := 3
const FLOOR_HELD := 0.5
const PLANT_FOOD_RATE := 0.012
const SOW_WORK := 20.0
const OFFSITE_X := 68
const OFFSITE_Y := 12

var _lines: Array[String] = []


func run(harness) -> void:
	h = harness
	ForecastFx.install(h._hud)
	_knowledge()
	_wire()
	await _wild_worked()
	await _wild_new()
	await _tended_and_farm()
	await _building()
	await _off_site_states()
	await _led_and_bands()
	await _far()
	await _drag()
	await _steps()
	await _refresh()
	await _command_strings()
	await _follows_the_row()
	_unwire()
	h._hud._jobs.close()


func _knowledge() -> void:
	h._hud.update_intensification([{"faction": HudConst.PLAYER_FACTION_ID, "knowledges": {
		"cultivation": 1.0, "seed_selection": 1.0, "herding": 1.0, "penning": 1.0, "worked_land": 1.0,
		"selective_breeding": 0.0}}])


# ---- wiring -------------------------------------------------------------------

func _signals() -> Array:
	return [[h._hud.assign_labor_requested, _on_assign], [h._hud.stop_labor_requested, _on_stop],
		[h._hud.work_priority_requested, _on_priority], [h._hud.band_order_requested, _on_order],
		[h._hud.improvement_requested, _on_improve], [h._hud.unqueue_requested, _on_unqueue]]


func _wire() -> void:
	for pair: Array in _signals():
		(pair[0] as Signal).connect(pair[1])


func _unwire() -> void:
	for pair: Array in _signals():
		(pair[0] as Signal).disconnect(pair[1])


func _on_assign(p: Dictionary) -> void:
	_lines.append(String(MAIN_SCRIPT.format_assign_labor(p).get("line", "")))


func _on_stop(p: Dictionary) -> void:
	_lines.append(String(MAIN_SCRIPT.format_stop_labor(p).get("line", "")))


func _on_priority(p: Dictionary) -> void:
	_lines.append(String(MAIN_SCRIPT.format_work_priority(p).get("line", "")))


func _on_order(p: Dictionary) -> void:
	_lines.append(String(MAIN_SCRIPT.format_band_order(p).get("line", "")))


func _on_improve(p: Dictionary) -> void:
	_lines.append(String(MAIN_SCRIPT.format_improvement(p).get("line", "")))


func _on_unqueue(p: Dictionary) -> void:
	_lines.append(String(MAIN_SCRIPT.format_unqueue(p).get("line", "")))


# ---- fixtures -----------------------------------------------------------------

func _wild() -> Dictionary:
	var tile := BaseFx.food_tile_fixture()
	tile["patch_cultivation_progress"] = 0.0
	var basket: Array = (tile["patch_composition"] as Array).duplicate(true)
	for entry: Dictionary in basket:
		entry["provisions_per_biomass"] = PLANT_FOOD_RATE
	tile["patch_composition"] = basket
	return RungFx.stamp_patch(BaseFx.price_plant_build(tile), HudComposeVocab.FORAGE_FORECAST_PREFIX)


func _committed_farm() -> Dictionary:
	var tile := ForageFx.field_tile_fixture()
	tile["x"] = HEX.x
	tile["y"] = HEX.y
	tile["patch_committed_species"] = "wild_emmer"
	tile["patch_committed_display_name"] = "Wild Emmer"
	return tile


func _off_site(legal: bool = true) -> Dictionary:
	var tile := TileFx.three_role_tile_fixture()
	tile["x"] = OFFSITE_X
	tile["y"] = OFFSITE_Y
	tile["food_module"] = ""
	tile["food_module_label"] = ""
	tile.erase("food_kind")
	tile["patch_sow_site_refusal"] = ""
	tile["patch_sow_needs_lesson"] = ""
	# The sim refuses a tended patch off the gathering sites.
	tile["patch_cultivate_site_refusal"] = "not_gathering_site"
	var basket: Array = (tile["patch_composition"] as Array).duplicate(true)
	for entry: Dictionary in basket:
		entry["can_sow"] = legal
		# A crop with no work to it cannot be sown.
		entry["sow_work_cost"] = SOW_WORK
	tile["patch_composition"] = basket
	return RungFx.stamp_patch(tile, HudComposeVocab.FORAGE_FORECAST_PREFIX)


func _band(tile: Vector2i, at: Dictionary, worked: bool, extra: Dictionary = {}) -> Dictionary:
	var row := {"kind": "forage", "workers": CREW, "workers_needed": CREW, "floor": FLOOR_HELD,
		"target_x": int(at["x"]), "target_y": int(at["y"]), "actual_yield": 0.9, "sustainable_yield": 0.9,
		"realized_yield": 0.9}
	row.merge(extra.get("row", {}), true)
	var band := {
		"name": "Ashfell", "id": "Ashfell", "entity": BAND_ENTITY, "faction": 0, "size": 80,
		"current_x": tile.x, "current_y": tile.y, "pos": [tile.x, tile.y], "working_age": 12,
		"idle_workers": IDLE, "work_range": APRON, "max_expedition_party_size": 8,
		"hunt_per_worker_provisions": 0.8, "band_move_tiles_per_turn": 1,
		"expedition_forecast_horizon_turns": BandFx.FORECAST_HORIZON_TURNS,
		"activity": "forage", "labor_assignments": [row] if worked else [],
	}
	band.merge(extra.get("band", {}), true)
	return BandFx.with_band_id(band)


func _near(at: Dictionary) -> Vector2i:
	return Vector2i(int(at["x"]), int(at["y"]))


## Stand `bands` and the tile up with nothing composed and no job open.
func _stand(band: Dictionary, tile: Dictionary, others: Array = []) -> void:
	h._hud._jobs.close()
	h._hud._band_labor._pending_labor = {}
	h._hud._band_labor._player_bands = [band] + others
	h._hud._band_labor._player_band = band
	h._hud._compose.reset_forage_source()
	h._hud._compose.set_forage_band(-1)
	h._set_world_herds([])
	ForageFx.floorify(tile, HudComposeVocab.FORAGE_FORECAST_PREFIX)
	ForecastFx.note_forage_tile(tile)
	h._show_tile(tile)
	await h._settle()
	_lines = []


func _open(tile: Dictionary) -> void:
	h._hud._drawercompose.orders.open_patch_job(tile)
	await h._settle()


# ---- reading the job ----------------------------------------------------------

func _model() -> Dictionary:
	return h._hud._jobs.model()


func _col(id: String) -> Dictionary:
	for column: Dictionary in _model().get("columns", []):
		if String(column["id"]) == id:
			return column
	return {}


func _section(kind: String) -> Dictionary:
	for section: Dictionary in _model().get("sections", []):
		if String(section[Job.KIND]) == kind:
			return section
	return {}


func _words(key: String, word_key: String) -> Array:
	var out: Array = []
	for entry: Dictionary in _model().get(key, []):
		out.append(String(entry[word_key]))
	return out


func _verbs() -> Array:
	return _words("verbs", "word")


func _quiet() -> String:
	return ", ".join(PackedStringArray(_words("quiet", "text")))


func _notes() -> String:
	var out := PackedStringArray()
	for line: Dictionary in _section(Job.S_NOTES).get("lines", []):
		out.append(String(line["text"]))
	return "\n".join(out)


func _row(kind: String, species: String) -> Dictionary:
	for row: Dictionary in _section(kind).get("rows", []):
		if String(row["species"]) == species:
			return row
	return {}


## `action` pressed on the big view's own control, which is where the small panel's controls went.
func _big(action: Dictionary) -> void:
	var opened: bool = not h._hud._jobs.is_big_open()
	if opened:
		h._hud._jobs.open_big()
		await h._settle()
	h._assert_hud("the big view has the control for %s" % [action],
		Job_readouts.press_action(h._hud._jobs.view, action))
	await h._settle()
	if opened:
		h._hud._jobs.close_big()
		await h._settle()


func _press(action: Dictionary) -> void:
	h._hud._jobs.on_action(action)
	await h._settle()


func _verb(word: String) -> void:
	if Job_readouts.press(h._hud._landpanel.view, word):
		await h._settle()
		return
	h._assert_hud("the job offers `%s` (%s)" % [word, str(_verbs())], false)



## `Run by`, pressed where it stands in the big view.
func _run_by() -> void:
	h._hud._jobs.open_big()
	await h._settle()
	h._assert_hud("the big view offers `Run by`", Job_readouts.press_run_by(h._hud._jobs.view))
	await h._settle()
	h._hud._jobs.close_big()
	await h._settle()


## Who `Run by` names on the panel, `""` where it offers none.
func _runs() -> String:
	for part: Dictionary in h._hud._jobs.model().get("parts", []):
		if String(part["id"]) == Job.RUN_BY_ID:
			return String(part["value"])
	return ""


func _floor_to(value: float) -> void:
	await _big(JobModel.action(Job.OP_FLOOR, {"value": value, "committed": true}))


func _max_step(direction: int) -> void:
	var action: Dictionary = (_col("hands").get("stepper", {}).get("action", {}) as Dictionary).duplicate()
	action["direction"] = direction
	await _big(action)


func _sent() -> String:
	return " | ".join(PackedStringArray(_lines))


func _take_species() -> Array:
	var out: Array = []
	for row: Dictionary in _section(Job.S_CARRY).get("rows", []):
		out.append(String(row["species"]))
	return out


func _shot(name: String) -> void:
	await h._save(name)
	h._hud._jobs.open_big()
	await h._settle()
	await h._save(name + "_big")
	for page in range(1, h._hud._jobs.view.pages()):
		h._hud._jobs.view.turn(1)
		await h._settle()
		await h._save("%s_big_%d" % [name, page + 1])
	h._hud._jobs.close_big()


# ---- states -------------------------------------------------------------------

func _wild_worked() -> void:
	var tile := _wild()
	# The figure is everyone on the site, so no earlier chapter's builders may ride on this row.
	var prior_builders: int = CrewFx.staffed
	CrewFx.staffed = 0
	await _stand(_band(_near(tile), tile, true), tile)
	await _open(tile)
	h._assert_hud("a patch opens its job, not a sheet", h._hud._jobs.is_open())
	var land := ""
	for column: Dictionary in h._hud._landpanel.view.model().get("columns", []):
		land += String(column.get("name", ""))
	h._assert_hud("…headed with the name the land panel gives the ground (%s)" % _model().get("title", ""),
		String(_model()["title"]) == String(h._hud._jobs._gathered["name"]) and String(_model()["title"]) != "")
	h._assert_hud("…saying the hex, whose and who sends them (%s)" % _quiet(),
		_quiet().contains("Prairie steppe, Ashfell") and _quiet().contains(Job.YOU_SEND))
	h._assert_hud("…offering Stop (%s)" % str(_verbs()), _verbs() == [Job.STOP])
	h._assert_hud("…Hands the row's crew with the row's own food (%s, %s)" % [_col("hands").get("figure", ""),
		_col("hands").get("side", "")], String(_col("hands")["figure"]) == str(CREW)
		and String(_col("hands")["side"]) == "+0.90 food")
	CrewFx.staffed = prior_builders
	h._assert_hud("…Leave standing at the row's floor with the three settings",
		String(_col("stand")["figure"]) == "50%" and (_col("stand")["choices"] as Array).size() == 3)
	h._assert_hud("…a kit, a priority and Improve", not (_col("kit")["pick"] as Dictionary).is_empty()
		and (_col("priority")["choices"] as Array).size() == 3 and not _col("improve").is_empty())
	h._assert_hud("…no Crop column on wild ground with nothing being built", _col("crop").is_empty())
	h._assert_hud("…every plant carried home says nothing about it (%s)" % _quiet(),
		not _quiet().contains("only") and not _quiet().contains("plants"))
	h._assert_hud("…the big view: chart, crew, carry home, ladder", not _section(Job.S_CHART).is_empty()
		and not _section(Job.S_CARRY).is_empty() and not _section(Job.S_IMPROVE).is_empty())
	var rows: Array = _section(Job.S_CARRY)["rows"]
	h._assert_hud("…a line a plant, all on (%d)" % rows.size(), rows.size() == 3
		and rows.all(func(row: Dictionary) -> bool: return bool(row["chosen"])))
	var total := 0.0
	for row: Dictionary in rows:
		var words := String(row["gives"])
		if words.contains(" food"):
			total += words.get_slice(" food", 0).trim_prefix("+").to_float()
	h._assert_hud("…whose food adds up to the figure (%.2f)" % total, absf(total - 0.9) <= 0.02)
	h._assert_hud("the job writes `a turn` and `about`", not str(_model()).contains("/turn")
		and not str(_model()).contains("≈"))
	await _shot("job_gather_wild")

	_lines = []
	var species := _take_species()
	await _press(_row(Job.S_CARRY, species[1])["action"])
	await _press(_row(Job.S_CARRY, species[2])["action"])
	var only := "only " + String(_row(Job.S_CARRY, species[0])["name"]).to_lower()
	h._assert_hud("one plant left reads `%s` (%s)" % [only, _quiet()], _quiet().contains(only))
	h._assert_hud("…each press on a worked patch sends (%s)" % _sent(), _lines.size() == 2
		and _lines[1].contains(" take:%s" % species[0]))
	h._assert_hud("…the last plant on cannot be pressed, and says why",
		not bool(_row(Job.S_CARRY, species[0])["enabled"])
		and String(_row(Job.S_CARRY, species[0])["reason"]) == Job.LAST_PLANT)
	h._assert_hud("…an off plant reads `off`", String(_row(Job.S_CARRY, species[1])["gives"]) == Job.PLANT_OFF
		or String(_row(Job.S_CARRY, species[1])["gives"]) == Job.PLANT_NOTHING)
	await _shot("job_gather_wild_one")
	await _press(_row(Job.S_CARRY, species[1])["action"])
	h._assert_hud("two of three reads so (%s)" % _quiet(), _quiet().contains("2 of 3 plants"))
	await _hands_stepper()


func _wild_new() -> void:
	var tile := _wild()
	ForecastFx.staffing_preview_canned = {"workers": CREW, "idle_before": 1, "idle_after": 0, "losses": [
		{"kind": "scout", "before": 4, "after": 2}]}
	await _stand(_band(_near(tile), tile, false), tile)
	await _open(tile)
	h._assert_hud("an unworked patch offers Start (%s)" % str(_verbs()), _verbs() == [Job.START])
	h._assert_hud("…with a forecast of the hands (%s)" % _col("hands").get("figure", ""),
		int(String(_col("hands")["figure"])) == CREW)
	h._assert_hud("…and where they come from on Hands' hover", String(_col("hands")["tooltip"]).contains("4"))
	await _shot("job_gather_new")
	await _floor_to(SourceForecast.floor_for_preset("learn"))
	await _max_step(1)
	await _press((_col("priority")["choices"] as Array)[0]["meta"])
	await _press(_row(Job.S_CARRY, _take_species()[0])["action"])
	h._assert_hud("nothing is sent before Start (%s)" % _sent(), _lines.is_empty())
	await _verb(Job.START)
	h._assert_hud("Start sends the assignment and its priority (%s)" % _sent(), _lines.size() == 2
		and _lines[0].begins_with("assign_labor 0 %d forage 66 10" % (BAND_ENTITY + BandFx.FIXTURE_BAND_ID_OFFSET))
		and _lines[1].begins_with("work_priority "))
	ForecastFx.staffing_preview_canned = {}


func _tended_and_farm() -> void:
	var tended := TileFx.tended_tile_fixture()
	await _stand(_band(_near(tended), tended, true), tended)
	await _open(tended)
	h._assert_hud("a tended patch is headed as one (%s)" % _model().get("title", ""),
		String(_model()["title"]).to_lower().contains("tended"))
	await _shot("job_gather_tended")

	var farm := _committed_farm()
	await _stand(_band(_near(farm), farm, true), farm)
	await _open(farm)
	h._assert_hud("a farm's crop is a plain fact (%s)" % str(_col("crop")),
		String(_col("crop").get("side", "")) == "Wild Emmer" and (_col("crop")["pick"] as Dictionary).is_empty())
	h._assert_hud("…with no Carry home and no crop list", _section(Job.S_CARRY).is_empty()
		and _section(Job.S_CROP).is_empty())
	h._assert_hud("…and the heading is the crop's farm (%s)" % _model()["title"],
		String(_model()["title"]) == "Wild emmer farm")
	await _shot("job_gather_farm")


func _building() -> void:
	var tile := BaseFx.food_tile_fixture()
	await _stand(_band(_near(tile), tile, true, {"row": {"improvement": "cultivate"}}), tile)
	await _open(tile)
	h._assert_hud("a build running shows Crop as a choice (%s)" % str(_col("crop").get("pick", {})),
		not (_col("crop").get("pick", {}) as Dictionary).is_empty())
	var rows: Array = _section(Job.S_CROP).get("rows", [])
	h._assert_hud("…a line a crop, the chosen one marked (%d)" % rows.size(), rows.size() == 3
		and rows.filter(func(row: Dictionary) -> bool: return bool(row["chosen"])).size() == 1)
	h._assert_hud("…one that cannot be tended says so", rows.any(func(row: Dictionary) -> bool:
		return String(row["gives"]) == Job.CANNOT_TEND and not bool(row["enabled"])))
	h._assert_hud("…one that can says what it gives against gathering it wild", rows.any(func(row: Dictionary) -> bool:
		return String(row["gives"]).ends_with("2.4 times as much as gathering it wild")))
	var cancel: Array = _col("improve").get("links", [])
	h._assert_hud("…and Improve offers Cancel", not cancel.is_empty() and String(cancel[0]["text"]) == Job.CANCEL)
	await _shot("job_gather_building")
	_lines = []
	await _press(cancel[0]["action"])
	h._assert_hud("Cancel sends unqueue (%s)" % _sent(), _sent().begins_with("unqueue "))


func _off_site_states_check(legal: bool) -> void:
	var tile := _off_site(legal)
	await _stand(_band(_near(tile), tile, false), tile)
	await _open(tile)
	var start: Dictionary = (_model().get("verbs", [{}]) as Array)[0]
	h._assert_hud("off the sites the job is a `New farm` (%s)" % _model().get("title", ""),
		String(_model()["title"]) == "New farm")
	h._assert_hud("…its hands are set once it starts, with no count (%s)" % str(_col("hands")),
		String(_col("hands").get("figure", "")) == "" and String(_col("hands").get("side", "")) == Job.HANDS_LATER)
	var said: Array = (_section(Job.S_NOTES).get("lines", []) as Array).filter(func(line: Dictionary) -> bool:
		return String(line["text"]).contains("Nobody would come"))
	h._assert_hud("…and it never says no one would come", said.is_empty())
	h._assert_hud("…with its crop the first column, over what it gives (%s %s)" % [str(legal), str(_col("crop"))],
		String((_model()["columns"] as Array)[0].get("id", "")) == "crop"
			and (not legal or String(_col("crop").get("side", "")).contains("food")))
	if legal:
		h._assert_hud("…a crop is chosen and Start is live", bool(start.get("enabled", true))
			and not (_col("crop").get("pick", {}) as Dictionary).is_empty())
		h._assert_hud("…and its big view opens on Crop, with no wild stand drawn",
			String((_model()["sections"] as Array)[0].get(Job.KIND, "")) == Job.S_CROP
				and not bool((_section(Job.S_CHART).get("model", {}) as Dictionary).get("known", true)))
		h._assert_hud("…with no Carry home and no Build of its own", _section(Job.S_CARRY).is_empty()
			and (_col("improve").get("links", []) as Array).is_empty())
	else:
		h._assert_hud("…with no crop to name Start is dim and says why (%s)" % str(start),
			not bool(start.get("enabled", true))
			and String(start.get("reason", "")) == "No crop chosen yet. Ground like this is worked only to raise a farm.")


func _off_site_states() -> void:
	await _off_site_states_check(true)
	await _shot("job_gather_offsite")
	var picks: Array = _section(Job.S_CROP)["rows"].filter(func(row: Dictionary) -> bool:
		return bool(row["enabled"]) and not bool(row["chosen"]))
	var species := String(picks[0]["species"]) if not picks.is_empty() else ""
	if species != "":
		await _press(picks[0]["action"])
		h._assert_hud("picking a crop on a new farm sends nothing", _lines.is_empty())
	await _verb(Job.START)
	h._assert_hud("…and Start names it (%s)" % _sent(), _sent().contains(" forage ")
		and (species == "" or _sent().contains(species)))
	await _off_site_states_check(false)
	await _shot("job_gather_offsite_none")
	await _off_site_leader()


## Ground with no crop to name, handed to a leader: the claim names none, so the button is live.
func _off_site_leader() -> void:
	var tile := _off_site(false)
	var band := _band(_near(tile), tile, false, {"band": {"leader_kind": 1, "leader_name": "Rowan",
		"band_orders": [{"kind": "food", "target": 10, "priority": "normal", "chief_owned": true, "draw": 1.0,
			"on_hand": 2.0}]}})
	await _stand(band, tile)
	await _open(tile)
	await _run_by()
	var start: Dictionary = (_model().get("verbs", [{}]) as Array)[0]
	h._assert_hud("handing ground with no crop to the leader leaves Start live (%s)" % str(start),
		_runs() == "Rowan" and bool(start.get("enabled", true)) and String(start.get("reason", "")) == "")
	_lines = []
	await _verb(Job.START)
	h._assert_hud("…and Start sends the claim (%s)" % _sent(), _sent().begins_with("band_order ")
		and _sent().contains(" claim "))


## A job opened to send hands carries the count stepper in its small panel, where the player sets it.
func _hands_stepper() -> void:
	var jobs: JobController = h._hud._jobs
	h._assert_hud("the small panel has no `At most` of its own", _most_part().is_empty())
	jobs.show_hands()
	await h._settle()
	var most := _most_part()
	var drawn: Node = h._hud._landpanel.view.find_child("Part_%s" % JobParts.MOST, true, false)
	await h._save("job_gather_send_hands")
	h._assert_hud("…opened to send hands it has `At most` with its stepper in sight (%s)" % most.get("value", "none"),
		String(most.get("label", "")) == Job.FRONT_AT_MOST and drawn != null and (drawn as Control).is_visible_in_tree())
	_lines.clear()
	if not (most.get("next", {}) as Dictionary).is_empty():
		jobs.on_action(most["next"])
	await h._settle()
	h._assert_hud("…and a step of it orders that many hands (%s)" % str(_lines),
		_lines.size() == 1 and _lines[0].begins_with("assign_labor "))
	jobs._hands_asked = false
	jobs.redraw()
	await h._settle()


func _most_part() -> Dictionary:
	for part: Dictionary in _model().get("parts", []):
		if String(part["id"]) == JobParts.MOST:
			return part
	return {}


func _led_and_bands() -> void:
	var tile := _wild()
	var orders := [{"kind": "food", "target": 10, "priority": "normal", "chief_owned": true, "draw": 1.0,
		"on_hand": 2.0}]
	var led := _band(_near(tile), tile, true, {"row": {"chief_owned": true, "order_kind": "food"},
		"band": {"leader_kind": 1, "leader_name": "Rowan", "band_orders": orders}})
	await _stand(led, tile)
	await _open(tile)
	h._assert_hud("run by a leader the columns are facts (%s)" % str(_verbs()),
		_verbs().is_empty() and _runs() == "Rowan" and (_col("hands")["stepper"] as Dictionary).is_empty()
		and (_col("stand")["choices"] as Array).is_empty() and (_col("priority")["choices"] as Array).is_empty())
	h._hud._jobs.show_hands()
	await h._settle()
	h._assert_hud("…and a leader's job has no `At most` to send hands with", _most_part().is_empty())
	h._hud._jobs._hands_asked = false
	h._hud._jobs.redraw()
	await h._settle()
	await _shot("job_gather_led")

	var other := _band(Vector2i(66, 13), tile, false, {"band": {"entity": OTHER_ENTITY, "name": "Bram",
		"id": "Bram"}})
	await _stand(_band(_near(tile), tile, true), tile, [other])
	await _open(tile)
	var who := _section(Job.S_WHO)
	h._assert_hud("several bands are listed under Who", (who.get("rows", []) as Array).size() == 2)
	for row: Dictionary in who.get("rows", []):
		if not bool(row["chosen"]):
			await _press(row["action"])
	var from := Job_readouts.from_of(_model(), "value")
	h._assert_hud("…and picking one moves the job to it (%s)" % from, from == "Bram" and _verbs() == [Job.START])


func _far() -> void:
	var tile := _wild()
	tile[ForecastFx.WORK_PARTY_FORECAST_PATCH_KEY] = {"posts_a_party": true, "rate_home": 0.3, "walk_tiles": 12,
		"walk_turns": 12, "hunters_on_the_road": 2, "first_load_turn": 6}
	await _stand(_band(FAR_HEX, tile, false), tile)
	await _open(tile)
	var under := Job_readouts.from_of(_model(), "under")
	h._assert_hud("past the band's reach From says how far (%s)" % under, under.contains("hexes"))
	h._assert_hud("…the party has its own section", not _section(Job.S_PARTY).is_empty())
	h._assert_hud("…the rate is headed Once running (%s)" % _section(Job.S_TURNS).get("title", ""),
		String(_section(Job.S_TURNS).get("title", "")) == Job.ONCE_RUNNING)
	await _shot("job_gather_far")


func _drag() -> void:
	var tile := _wild()
	await _stand(_band(_near(tile), tile, true), tile)
	await _open(tile)
	_lines = []
	await _press(JobModel.action(Job.OP_FLOOR, {"value": 0.7, "committed": false}))
	h._assert_hud("a held dial sends nothing and states the forecast (%s)" % _col("stand")["figure"],
		_lines.is_empty() and String(_col("stand")["figure"]) == "70%")
	await _press(JobModel.action(Job.OP_FLOOR, {"value": 0.7, "committed": true}))
	h._assert_hud("letting go sends once (%s)" % _sent(), _lines.size() == 1
		and _lines[0].contains(" forage 66 10 0.7"))


func _steps() -> void:
	var tile := _wild()
	var deposits := [{"x": HEX.x, "y": HEX.y, "material": "wood", "capacity": 40.0, "biomass": 30.0,
		"current_rung": "forestry:gather"}]
	tile["deposits"] = deposits
	var herd := HerdFx.herd_fixture()
	herd.merge({"x": HEX.x, "y": HEX.y, "tile_info": HerdFx.compact_herd_tile_fixture()}, true)
	await _stand(_band(_near(tile), tile, true), tile)
	h._hud.update_deposits(deposits)
	h._set_world_herds([herd])
	ForageFx.floorify(herd)
	h._hud._selection.set_roster([], [herd])
	await _open(tile)
	var title := String(_model()["title"])
	var keys: Array = h._hud._jobs._step_keys(h._hud._landpanel._land_facts(h._hud._selection.tile_info()))
	h._assert_hud("‹ › holds the plants, then the herd, then the working (%s)" % str(keys),
		keys.size() >= 2 and String(keys[0]) == "patch:66,10" and String(keys[1]).begins_with("herd:"))
	for key: String in keys.slice(1):
		await _press(JobModel.action(Job.OP_STEP, {"key": key}))
		h._assert_hud("…stepping to %s opens it" % key, h._hud._jobs.subject_key() == key
			and h._hud._jobs.is_open())
	await _press(JobModel.action(Job.OP_STEP, {"key": "patch:66,10"}))
	h._assert_hud("…and back to the plants (%s)" % _model().get("title", ""),
		h._hud._jobs.is_open() and String(_model()["title"]) == title)


func _refresh() -> void:
	var tile := _wild()
	await _stand(_band(_near(tile), tile, false), tile)
	await _open(tile)
	await _floor_to(SourceForecast.floor_for_preset("learn"))
	h._show_tile(tile)
	await h._settle()
	h._assert_hud("a snapshot refresh keeps the job and what was set up (%s)" % _col("stand").get("figure", ""),
		h._hud._jobs.is_open() and String(_col("stand")["figure"]) == "80%")
	var gone := tile.duplicate(true)
	gone["food_module"] = ""
	gone["patch_sow_site_refusal"] = "too_dry"
	h._show_tile(RungFx.stamp_patch(gone, HudComposeVocab.FORAGE_FORECAST_PREFIX))
	await h._settle()
	h._assert_hud("the ground gone closes it", not h._hud._jobs.is_open())


# ---- the command strings, press for press ---------------------------------------

## The line(s) each press sends: the strings the gather sheet sent for the same press.
const SENT_START := "assign_labor 0 4941 forage 66 10 0.5 wild_emmer 0"
const SENT_STOP := "stop_labor 0 4941 66 10"
const SENT_FLOOR := "assign_labor 0 4941 forage 66 10 0.8 wild_emmer 0"
const SENT_MAX := "assign_labor 0 4941 forage 66 10 0.5 wild_emmer 1"
const SENT_PRIORITY := "work_priority 0 4941 66 10 high"
const SENT_KIT := "assign_labor 0 4941 forage 66 10 0.5 wild_emmer 0 kit none"
const SENT_PLANT_OFF := "assign_labor 0 4941 forage 66 10 0.5 wild_emmer 0 take:oak_mast,wild_tubers"
const SENT_CROP := "assign_labor 0 4941 forage 66 10 0.5 wild_tubers 0"
const SENT_RELEASE := "band_order 0 4941 food release 66 10"
const SENT_CLAIM := "band_order 0 4941 food claim 66 10"


func _job_line(band: Dictionary, tile: Dictionary, act: Callable) -> String:
	await _stand(band, tile)
	await _open(tile)
	_lines = []
	await act.call()
	await h._settle()
	return _sent()


func _same(what: String, job_line: String, line: String) -> void:
	h._assert_hud("%s sends `%s` (%s)" % [what, line, job_line], job_line == line)


func _metas(root: Node, meta: StringName, value: Variant) -> Node:
	if root.has_meta(meta) and not root.is_queued_for_deletion() and (value == null or root.get_meta(meta) == value):
		return root
	for child in root.get_children():
		var found := _metas(child, meta, value)
		if found != null:
			return found
	return null


func _command_strings() -> void:
	var tile := _wild()
	var fresh := _band(_near(tile), tile, false)
	var worked := _band(_near(tile), tile, true)

	_same("Start", await _job_line(fresh, tile, func() -> void: await _verb(Job.START)), SENT_START)
	_same("Stop", await _job_line(worked, tile, func() -> void: await _verb(Job.STOP)), SENT_STOP)
	_same("the floor", await _job_line(worked, tile, func() -> void:
			await _floor_to(SourceForecast.floor_for_preset("learn"))), SENT_FLOOR)
	_same("Max", await _job_line(worked, tile, func() -> void: await _max_step(1)), SENT_MAX)
	_same("priority", await _job_line(worked, tile, func() -> void:
			await _big((_col("priority")["choices"] as Array)[2]["meta"])), SENT_PRIORITY)
	var picked := [""]
	_same("the kit", await _job_line(worked, tile, func() -> void:
			var rows: Array = _section(Job.S_KIT).get("rows", [])
			for row: Dictionary in rows:
				if not bool(row["chosen"]) and picked[0] == "":
					picked[0] = String(row["name"])
					await _big(row["action"])), SENT_KIT)
	var basket: Array = tile["patch_composition"]
	var plant := String(basket[0]["species"])
	_same("a plant off", await _job_line(worked, tile, func() -> void:
			await _big(_row(Job.S_CARRY, plant)["action"])), SENT_PLANT_OFF)

	var building := BaseFx.food_tile_fixture()
	var builder := _band(_near(building), building, true, {"row": {"improvement": "cultivate"}})
	var crop := [""]
	_same("the crop", await _job_line(builder, building, func() -> void:
			for row: Dictionary in _section(Job.S_CROP).get("rows", []):
				if bool(row["enabled"]) and not bool(row["chosen"]) and crop[0] == "":
					crop[0] = String(row["species"])
					await _big(row["action"])), SENT_CROP)

	# Declaring a rung: the job's Build and crop line against the rung card's crop step.
	var declare_job := await _job_line(worked, tile, func() -> void:
		# `Next` on the panel where the row holds it, else the job's own name: both open the big view.
		var next: JobRow.Part = h._hud._landpanel.view.job_row().part(JobParts.NEXT)
		if next != null:
			next.keys()[0].pressed.emit()
		else:
			h._assert_hud("the job's name opens the big view", Job_readouts.press(h._hud._landpanel.view,
				String(h._hud._jobs.model()["title"])))
		await h._settle()
		var view: BigView = h._hud._jobs.view
		h._assert_hud("the job leads to the ladder's Build", Job_readouts.open_build(view))
		await h._settle()
		var panel := Job_readouts.panel_of(view)
		var go := panel.find_child("Go", true, false) as Button
		var crops: Array = panel.model().get("crops", [])
		h._assert_hud("Build asks which crop first, nothing sent (%s)" % _sent(), _lines.is_empty()
			and go != null and go.disabled and go.tooltip_text == Job.NO_CROP_YET and not crops.is_empty())
		crop[0] = String(crops[0]["species"])
		h._assert_hud("the panel has the crop to click", await Job_readouts.pick_crop(view, crop[0]))
		await h._settle()
		var build := Job_readouts.improve_button(view, "cultivate")
		h._assert_hud("the panel's Build goes live once a crop is picked", build != null and not build.disabled)
		if build != null:
			build.pressed.emit()
		await h._settle())
	await _stand(worked, tile)
	await _open(tile)
	var row: Dictionary = h._hud._jobs._gathered["strip"][WorkStrip.M_ROW]
	h._hud._jobs.close()
	_lines = []
	h._hud._rungcard.declare_crop(worked, row, "cultivate", crop[0])
	await h._settle()
	h._assert_hud("declaring a crop's rung is the rung card's line (%s / %s)" % [declare_job, _sent()],
		declare_job == _sent() and declare_job != "")

	var orders := [{"kind": "food", "target": 10, "priority": "normal", "chief_owned": true, "draw": 1.0,
		"on_hand": 2.0}]
	var led := _band(_near(tile), tile, true, {"row": {"chief_owned": true, "order_kind": "food"},
		"band": {"leader_kind": 1, "leader_name": "Rowan", "band_orders": orders}})
	_same("release", await _job_line(led, tile, func() -> void: await _run_by()),
		SENT_RELEASE)
	var mine := _band(_near(tile), tile, true, {"band": {"leader_kind": 1, "leader_name": "Rowan",
		"band_orders": orders}})
	_same("claim", await _job_line(mine, tile, func() -> void: await _run_by()),
		SENT_CLAIM)


# ---- the open job follows the band's row ----------------------------------------

## The transport's half of a send that did not go: the optimistic write is taken back at once.
func _fail(payload: Dictionary) -> void:
	h._hud.drop_pending_assign(payload)


## Press with the transport down.
func _failed(act: Callable) -> void:
	h._hud.assign_labor_requested.connect(_fail)
	await act.call()
	h._hud.assign_labor_requested.disconnect(_fail)
	await h._settle()


## A snapshot restating the band.
func _answer(band: Dictionary) -> void:
	h._hud.update_band_alerts([band])
	await h._settle()


func _led(tile: Dictionary, row: Dictionary = {}) -> Dictionary:
	var orders := [{"kind": "food", "target": 10, "priority": "normal", "chief_owned": true, "draw": 1.0,
		"on_hand": 2.0}]
	var led_row := {"chief_owned": true, "order_kind": "food"}
	led_row.merge(row, true)
	return _band(_near(tile), tile, true, {"row": led_row,
		"band": {"leader_kind": 1, "leader_name": "Rowan", "band_orders": orders}})


func _follows_the_row() -> void:
	var tile := _wild()
	var band := _band(_near(tile), tile, true)
	await _stand(band, tile)
	await _open(tile)
	# A crop that is not the default, declared off the patch's strip row.
	var row: Dictionary = h._hud._bandpanel.source_strip_row(band, SourceForecast.LABOR_KIND_FORAGE,
		HEX.x, HEX.y, "", "", tile)["row"]
	h._hud._rungcard.declare_crop(band, row, "cultivate", "wild_tubers")
	await h._settle()
	_lines = []
	await _max_step(1)
	h._assert_hud("a crop declared off the row stays under the job's Max (%s)" % _sent(),
		_sent() == "assign_labor 0 4941 forage 66 10 0.5 wild_tubers 1")

	await _stand(band, tile)
	await _open(tile)
	await _failed(func() -> void: await _max_step(1))
	h._assert_hud("a send that fails leaves the row's Max (%s)" % _col("hands").get("stepper", {}).get("value"),
		int(_col("hands")["stepper"]["value"]) == 0)
	_lines = []
	await _floor_to(SourceForecast.floor_for_preset("learn"))
	h._assert_hud("…and the next press sends the row's, not the failed one (%s)" % _sent(), _sent() == SENT_FLOOR)

	await _stand(band, tile)
	await _open(tile)
	var plant := String((tile["patch_composition"] as Array)[0]["species"])
	await _failed(func() -> void: await _press(_row(Job.S_CARRY, plant)["action"]))
	h._assert_hud("a failed plant press leaves the plant on",
		bool(_row(Job.S_CARRY, plant)["chosen"]))
	_lines = []
	await _max_step(1)
	h._assert_hud("…and the next press carries it all home (%s)" % _sent(), _sent() == SENT_MAX)

	# What was set up before Start is the player's, send or no send.
	await _stand(_band(_near(tile), tile, false), tile)
	await _open(tile)
	await _floor_to(SourceForecast.floor_for_preset("learn"))
	await _failed(func() -> void: await _verb(Job.START))
	_lines = []
	await _verb(Job.START)
	h._assert_hud("a Start that failed keeps what was set up (%s)" % _sent(), _sent() == SENT_FLOOR)

	# Plants narrowed in the job ride a Max set from the Work tab.
	await _stand(band, tile)
	await _open(tile)
	await _press(_row(Job.S_CARRY, plant)["action"])
	_lines = []
	h._hud._bandpanel.set_source_max(band, SourceForecast.LABOR_KIND_FORAGE, HEX.x, HEX.y, "", "", 2)
	await h._settle()
	h._assert_hud("a plant taken off in the job stays off under the Work tab's Max (%s)" % _sent(),
		_sent() == "assign_labor 0 4941 forage 66 10 0.5 wild_emmer 2 take:oak_mast,wild_tubers")

	# The leader changes its own row on a turn; the job is open throughout.
	await _stand(_led(tile), tile)
	await _open(tile)
	await _answer(_led(tile, {"floor": SourceForecast.floor_for_preset("learn")}))
	h._assert_hud("a leader's changed row shows in the open job (%s)" % _col("stand").get("figure", ""),
		String(_col("stand")["figure"]) == "80%")
	await _answer(_band(_near(tile), tile, true, {"row": {"floor": SourceForecast.floor_for_preset("learn")}}))
	_lines = []
	await _max_step(1)
	h._assert_hud("…and taken back, a press sends that row (%s)" % _sent(),
		_sent() == "assign_labor 0 4941 forage 66 10 0.8 wild_emmer 1")
	h._hud._jobs.close()
