extends RefCounted

## THE HUNT JOB: a herd's job in the bottom panel and its big view, state by state, with the command strings
## each press sends compared with the command line the server takes.
##
## One chapter of the `ui_preview` state walk, appended last so no existing frame moves.

## The checkpoints this chapter owes the walk, as a floor (`ui_preview.gd`, `CHAPTER_EXPECTED_CHECKPOINTS`).
const EXPECTED_CHECKPOINTS := 118
## The widths a row is narrowed through until it leaves a part out.
const WIDEST_ROW := 1200
const NARROWEST_ROW := 300
const ROW_STEP := 20

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const CrewFx := preload("res://tools/ui_preview/fixtures_crew.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const ForecastFx := preload("res://tools/ui_preview/fixtures_forecast.gd")
const Q := preload("res://tools/ui_preview/node_query.gd")
const Job := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const Job_readouts := preload("res://tools/ui_preview/job_readouts.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

## The command lines these presses send, as the server's parser reads them.
const LINE_STOP := "stop_labor 0 4931 game_deer_07"
const LINE_FLOOR_EVERYTHING_KEPT := "assign_labor 0 4931 hunt game_deer_07 1.0 0"
const LINE_START_LEARN := "assign_labor 0 4931 hunt game_deer_07 0.8 1"
const LINE_START_LEARN_PRIORITY := "work_priority 0 4931 game_deer_07 low"
const LINE_START_LEAVE_KILL := "assign_labor 0 4931 hunt game_deer_07 0.0 0 leave_kill"
const LINE_START_FOLLOW := "assign_labor 0 4931 hunt game_deer_07 0.5 0 follow"
const LINE_START_OTHER_BAND := "assign_labor 0 4932 hunt game_deer_07 0.5 0"
const LINE_KIT_NONE := "assign_labor 0 4931 hunt game_deer_07 0.5 0 kit none"
const LINE_MAX_ONE := "assign_labor 0 4931 hunt game_deer_07 0.5 1"
const LINE_PRIORITY_HIGH := "work_priority 0 4931 game_deer_07 high"
const LINE_RELEASE := "band_order 0 4931 food release game_deer_07"
const LINE_CLAIM := "band_order 0 4931 food claim game_deer_07"
const LINE_EXTEND_PEN := "extend_pen 0 66 10"

var h

const BAND_ENTITY := 931
const BAND_TILE := Vector2i(66, 10)
const FAR_BAND_TILE := Vector2i(66, 22)
## The words' width of the row in the 1280 window, and a name as long as a band's gets.
const SMALL_ROW := 796.0
## Narrower still: with no room for the take, the name would be the next thing cut.
const NARROWER_ROW := 720.0
const LONG_BAND_NAME := "Shepherd's Fold"
const APRON := 2
const IDLE := 9
const NOTHING_HOME_HERD := "game_deer_31"
const CREW := 3
const FLOOR_HELD := 0.5
const WALK := 12
const FIRST_LOAD := 6
const KEEPING := "fresh"

## Every command line a press sent, in order.
var _lines: Array[String] = []


func run(harness) -> void:
	h = harness
	# Builders an earlier chapter dialled would stand on every herd here.
	CrewFx.staffed = CrewFx.UNSET
	ForecastFx.install(h._hud)
	h._hud.update_intensification([{"faction": HudConst.PLAYER_FACTION_ID,
		"knowledges": {"herding": 1.0, "penning": 1.0}}])
	_wire()
	await _worked_wild()
	await _new_near()
	await _new_far()
	await _brings_nothing_home()
	await _cannot_hurt()
	await _migratory()
	await _leader_run()
	await _managed()
	await _follows_and_steps()
	await _band_picker()
	await _nobody_free()
	await _command_strings()
	await _numbers()
	_job_words()
	await _follows_the_row()
	_unwire()
	h._hud._jobs.close()


func _wire() -> void:
	h._hud.assign_labor_requested.connect(_on_assign)
	h._hud.stop_labor_requested.connect(_on_stop)
	h._hud.work_priority_requested.connect(_on_priority)
	h._hud.band_order_requested.connect(_on_order)
	h._hud.improvement_requested.connect(_on_improve)
	h._hud.extend_pen_requested.connect(_on_extend)


func _unwire() -> void:
	h._hud.assign_labor_requested.disconnect(_on_assign)
	h._hud.stop_labor_requested.disconnect(_on_stop)
	h._hud.work_priority_requested.disconnect(_on_priority)
	h._hud.band_order_requested.disconnect(_on_order)
	h._hud.improvement_requested.disconnect(_on_improve)
	h._hud.extend_pen_requested.disconnect(_on_extend)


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


func _on_extend(p: Dictionary) -> void:
	_lines.append(String(MAIN_SCRIPT.format_extend_pen(p).get("line", "")))


# ---- fixtures -----------------------------------------------------------------

func _band(tile: Vector2i, herd_id: String, worked: bool, extra: Dictionary = {}) -> Dictionary:
	var row := {"kind": "hunt", "workers": CREW, "workers_needed": CREW, "floor": FLOOR_HELD,
		"fauna_id": herd_id, "target_x": BAND_TILE.x, "target_y": BAND_TILE.y, "actual_yield": 0.9,
		"sustainable_yield": 0.9, "arrival_schedule": [0.0, 0.0, 7.2, 0.0, 0.0, 7.2, 0.0]}
	row.merge(extra.get("row", {}), true)
	var band := {
		"name": "Ashfell", "id": "Ashfell", "entity": BAND_ENTITY, "faction": 0, "size": 80,
		"current_x": tile.x, "current_y": tile.y, "pos": [tile.x, tile.y], "working_age": 12,
		"idle_workers": IDLE, "work_range": APRON, "max_expedition_party_size": 8,
		"hunt_per_worker_provisions": 0.8, "band_move_tiles_per_turn": 1,
		"expedition_forecast_horizon_turns": BandFx.FORECAST_HORIZON_TURNS,
		"hunt_meals": [{"keeping": KEEPING, "food": 3.0}],
		"activity": "hunt" if worked else "forage", "labor_assignments": [row] if worked else [],
	}
	band.merge(extra.get("band", {}), true)
	return BandFx.with_band_id(band)


func _herd(extra: Dictionary = {}) -> Dictionary:
	var herd := HerdFx.herd_fixture()
	herd["x"] = BAND_TILE.x
	herd["y"] = BAND_TILE.y
	herd["keeping"] = KEEPING
	herd["tile_info"] = HerdFx.compact_herd_tile_fixture()
	herd[ForecastFx.WORK_PARTY_FORECAST_KEY] = {
		"posts_a_party": true, "rate_home": 0.3, "walk_tiles": WALK, "walk_turns": WALK,
		"hunters_on_the_road": 2, "first_load_turn": FIRST_LOAD}
	herd[ForecastFx.LEAVE_KILL_FORECAST_KEY] = {
		"posts_a_party": true, "rate_home": 0.0, "walk_tiles": WALK, "walk_turns": WALK,
		"hunters_on_the_road": 0, "first_load_turn": 0, "finish_turns": 4, "finish_outcome": ""}
	herd.merge(extra, true)
	return herd


## Stand `band` and `herd` up and pick the herd, with nothing composed and no job open.
func _stand(band: Dictionary, herd: Dictionary) -> void:
	h._hud._jobs.close()
	h._hud._band_labor._pending_labor = {}
	h._hud._band_labor._player_bands = [band]
	h._hud._band_labor._player_band = band
	h._hud._compose.reset_hunt_source()
	h._hud._compose.set_hunt_band(-1)
	h._set_world_herds([herd])
	h._show_herd(herd)
	await h._settle()
	_lines = []


func _open(herd: Dictionary) -> void:
	h._hud._drawercompose.open_herd_job(String(herd["id"]))
	await h._settle()


# ---- reading the job ------------------------------------------------------------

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
	h._assert_hud("the job offers `%s` (%s)" % [word, ", ".join(PackedStringArray(_verbs()))], false)


## The big view's pages after its first, each as a frame.
func _later_pages(frame: String) -> void:
	for page in range(1, h._hud._jobs.view.pages()):
		h._hud._jobs.view.turn(1)
		await h._settle()
		await h._save("%s_%d" % [frame, page + 1])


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


# ---- states ---------------------------------------------------------------------

func _worked_wild() -> void:
	var herd := _herd()
	var id := String(herd["id"])
	var band := _band(BAND_TILE, id, true)
	# The figure is everyone on the site, so no earlier chapter's builders may ride on this row.
	var prior_builders: int = CrewFx.staffed
	CrewFx.staffed = 0
	await _stand(band, herd)
	await _open(herd)
	h._assert_hud("a herd opens its job, not a sheet", h._hud._jobs.is_open())
	h._assert_hud("…headed with the herd's name (%s)" % _model().get("title", ""),
		String(_model().get("title", "")) == "Red Deer")
	h._assert_hud("…saying whose and who sends them (%s)" % _quiet(),
		_quiet().begins_with("Ashfell") and _quiet().contains(Job.YOU_SEND))
	h._assert_hud("…offering Stop (%s)" % str(_verbs()), _verbs() == [Job.STOP])
	h._assert_hud("…Hands the row's crew with the food it brings (%s, %s)" % [_col("hands").get("figure", ""),
		_col("hands").get("side", "")], String(_col("hands")["figure"]) == str(CREW)
		and String(_col("hands")["side"]).ends_with("food"))
	CrewFx.staffed = prior_builders
	h._assert_hud("…with an at-most stepper", not (_col("hands")["stepper"] as Dictionary).is_empty())
	h._assert_hud("…Leave standing at the row's floor, with the three settings (%s)" % _col("stand")["figure"],
		String(_col("stand")["figure"]) == "50%" and (_col("stand")["choices"] as Array).size() == 3)
	h._assert_hud("…a kit and a priority", not (_col("kit")["pick"] as Dictionary).is_empty()
		and (_col("priority")["choices"] as Array).size() == 3)
	h._assert_hud("…and Improve naming the next rung with Build (%s)" % _col("improve").get("figure", ""),
		not (_col("improve").get("links", []) as Array).is_empty())
	h._assert_hud("…the big view draws the chart", not _section(Job.S_CHART).is_empty())
	var turns := _section(Job.S_TURNS)
	h._assert_hud("…and the turns meat arrives, off the row's schedule",
		(turns.get("values", []) as Array).size() == 7 and is_equal_approx(float(turns["values"][2]), 7.2)
		and float(turns["values"][0]) == 0.0)
	h._assert_hud("…with every good under it (%s)" % turns.get("words", ""), String(turns.get("words", "")) != "")
	h._assert_hud("…the floor's hint in words (%s)" % _notes(),
		_notes().contains("breeds back"))
	h._assert_hud("…the painting and the ladder", not _section(Job.S_PAINTING).is_empty()
		and (_section(Job.S_IMPROVE).get("rows", []) as Array).size() > 1)
	await h._save("job_hunt_worked")
	h._hud._jobs.open_big()
	await h._settle()
	await h._save("job_hunt_worked_big")
	await _later_pages("job_hunt_worked_big")
	h._hud._jobs.close_big()

	# Each press on a hunted herd sends at once.
	_lines = []
	await _floor_to(SourceForecast.FLOOR_MAX)
	var floor_line := _sent()
	h._assert_hud("a floor setting sends at once (%s)" % floor_line,
		floor_line.begins_with("assign_labor ") and floor_line.contains(" hunt "))
	_lines = []
	await _max_step(1)
	h._assert_hud("Max sends at once (%s)" % _sent(), _sent().begins_with("assign_labor "))
	_lines = []
	await _press((_col("priority")["choices"] as Array)[2]["meta"])
	h._assert_hud("priority sends its own line (%s)" % _sent(), _sent().begins_with("labor_priority ")
		or _sent().begins_with("work_priority "))
	_lines = []
	var kit_pick: Dictionary = _col("kit")["pick"]
	await _press(kit_pick["next"])
	h._assert_hud("the kit sends at once, naming it (%s)" % _sent(), _sent().contains(" kit "))
	_lines = []
	await _verb(Job.STOP)
	var stop_line := _sent()
	h._assert_hud("Stop sends stop_labor (%s)" % stop_line, stop_line.begins_with("stop_labor "))

	h._assert_hud("Stop is the line the server takes (%s)" % stop_line, stop_line == LINE_STOP)
	h._assert_hud("the floor line is the server's own (%s)" % floor_line,
		floor_line == LINE_FLOOR_EVERYTHING_KEPT)


## A hunt that brings nothing home, its hands all coming off other work: `Start` stays live, the row keeps
## its 0, no first load is promised and `From` says what the hands leave.
func _brings_nothing_home() -> void:
	# A herd of its own: the forecast answers asked here are not the next state's.
	var herd := _herd({"id": NOTHING_HOME_HERD})
	(herd[ForecastFx.WORK_PARTY_FORECAST_KEY] as Dictionary)["rate_home"] = 0.0
	var band := _band(FAR_BAND_TILE, String(herd["id"]), false, {"band": {"idle_workers": 0}})
	var kept: Dictionary = ForecastFx.staffing_preview_canned
	ForecastFx.staffing_preview_canned = {"workers": CREW, "idle_before": 0, "idle_after": 0, "losses": [
		{"kind": "scout", "before": 5, "after": 2}]}
	await _stand(band, herd)
	await _open(herd)
	var row: JobRow = h._hud._landpanel.view.job_row()
	var home: Dictionary = {}
	for part: Dictionary in _model().get("parts", []):
		if String(part["id"]) == JobParts.YIELD:
			home = part
	h._assert_hud("a hunt that brings nothing home says 0 and holds it in the row (%s)" % [home],
		String(home.get("figure", "")) == "0" and bool(home.get(JobParts.HELD, false))
		and row.part(JobParts.YIELD) != null)
	h._assert_hud("…its `Start` stays live (%s)" % str(_verbs()), _verbs() == [Job.START])
	var under := Job_readouts.from_of(_model(), "under")
	h._assert_hud("…`From` says whose hands it takes, not `0 free` (%s)" % under,
		under.contains("takes 3 from ") and not under.contains("0 free"))
	h._assert_hud("…how far stands ahead of it, so it is not read as where that work is (%s)" % under,
		under.find("hexes away") >= 0 and under.find("hexes away") < under.find("takes 3"))
	var said := _quiet() + _notes()
	for line: Dictionary in _section(Job.S_PARTY).get("lines", []):
		said += String(line["text"])
	h._assert_hud("…and no first load is promised (%s)" % said, not said.contains("first load"))
	await h._save("job_hunt_nothing_home")
	_late_nothing_is_said()
	await _narrow_row()
	ForecastFx.staffing_preview_canned = kept


## The 0 that answers after the row was laid out, while the row had left the unanswered part out, is shown.
func _late_nothing_is_said() -> void:
	var held: Array = (_model().get("parts", []) as Array).duplicate(true)
	var waiting: Array = held.map(func(part: Dictionary) -> Dictionary:
		return JobParts._awaited(HudObjectVocab.FOOD_ACCOUNT) if String(part["id"]) == JobParts.YIELD else part)
	var row := JobRow.new()
	h.add_child(row)
	var width := WIDEST_ROW
	while width > NARROWEST_ROW:
		row.show_parts(waiting, width, [NOTHING_HOME_HERD])
		if row.part(JobParts.YIELD) == null:
			break
		width -= ROW_STEP
	var left_out := row.part(JobParts.YIELD) == null
	row.show_parts(held, width, [NOTHING_HOME_HERD])
	h._assert_hud("…even where the answer comes after a narrow row left it out (%s px, left out %s)" % [width, left_out],
		left_out and row.part(JobParts.YIELD) != null)
	# The next selection on the same row, answered as late.
	row.show_parts(waiting, width, ["another"])
	row.show_parts(held, width, ["another"])
	h._assert_hud("…and on the next thing picked too", row.part(JobParts.YIELD) != null)
	row.queue_free()


## At the small window's row: the band's name stays whole, and the take's figure is there with the people
## pictured or not, as the running job has it.
func _narrow_row() -> void:
	var parts: Array = (_model().get("parts", []) as Array).duplicate(true)
	for part: Dictionary in parts:
		if String(part["id"]) == JobParts.FROM:
			part["value"] = LONG_BAND_NAME
			part["widest"] = [LONG_BAND_NAME, "Ashfell"]
			part["under"] = "120 free, 9 hexes away"
		if String(part["id"]) == JobParts.YIELD:
			part.erase(JobParts.HELD)
			part["figure"] = "0.13"
	var row: JobRow = null
	for width: float in [NARROWER_ROW, SMALL_ROW]:
		if row != null:
			row.queue_free()
		row = JobRow.new()
		h.add_child(row)
		row.show_parts(parts.duplicate(true), width, ["narrow %d" % int(width)])
		await h._settle()
		var from := row.part(JobParts.FROM)
		var words: Array[String] = []
		if from != null:
			for child: Node in from.get_children():
				if child is Label and (child as Label).visible:
					words.append((child as Label).text)
		h._assert_hud("a row %d wide says the band's name whole %s" % [int(width), words], words.has(LONG_BAND_NAME))
	h._assert_hud("…and keeps the take, giving up pictures first (%s)" % [row.shown_parts()],
		row.part(JobParts.YIELD) != null)
	row.queue_free()


func _new_near() -> void:
	var herd := _herd()
	var band := _band(BAND_TILE, String(herd["id"]), false)
	ForecastFx.staffing_preview_canned = {"workers": CREW, "idle_before": 1, "idle_after": 0, "losses": [
		{"kind": "scout", "before": 4, "after": 2}]}
	await _stand(band, herd)
	await _open(herd)
	h._assert_hud("a new hunt offers Start (%s)" % str(_verbs()), _verbs() == [Job.START])
	h._assert_hud("…with a forecast of the hands and their food (%s %s)" % [_col("hands").get("figure", ""),
		_col("hands").get("side", "")], int(String(_col("hands")["figure"])) > 0)
	h._assert_hud("…no Next turns bars without arrivals, the goods in words",
		(_section(Job.S_TURNS).get("values", []) as Array).is_empty()
		and String(_section(Job.S_TURNS).get("words", "")) != "")
	h._assert_hud("…and who would leave which work on Hands' hover (%s)" % _col("hands")["tooltip"],
		String(_col("hands")["tooltip"]).contains("4") and _notes().contains("Takes 2 hands from "))
	await h._save("job_hunt_new")
	h._hud._jobs.open_big()
	await h._settle()
	await h._save("job_hunt_new_big")
	await _later_pages("job_hunt_new_big")
	h._hud._jobs.close_big()
	await _floor_to(SourceForecast.floor_for_preset("learn"))
	await _max_step(1)
	await _press((_col("priority")["choices"] as Array)[0]["meta"])
	h._assert_hud("nothing is sent before Start (%s)" % _sent(), _lines.is_empty())
	ForecastFx.staffing_preview_canned = {}
	await _verb(Job.START)
	var started := _sent()
	h._assert_hud("Start sends the assignment, then the priority (%s)" % started,
		_lines.size() == 2 and _lines[0].begins_with("assign_labor ") and _lines[1].contains("low"))
	h._assert_hud("Start is the server's own pair of lines (%s)" % started,
		started == " | ".join(PackedStringArray([LINE_START_LEARN, LINE_START_LEARN_PRIORITY])))


func _new_far() -> void:
	var herd := _herd()
	var band := _band(FAR_BAND_TILE, String(herd["id"]), false)
	await _stand(band, herd)
	await _open(herd)
	var under := Job_readouts.from_of(_model(), "under")
	h._assert_hud("a far herd's From gives the distance, said once (%s; %s)" % [under, _quiet()],
		under.contains("hexes away") and not _quiet().contains("hexes away"))
	var party := _section(Job.S_PARTY)
	var said := ""
	for line: Dictionary in party.get("lines", []):
		said += String(line["text"])
	h._assert_hud("The party gives the walk and the first load home, in hexes (%s)" % said,
		said.contains("%d hexes away" % WALK) and said.contains("first load home in %d turns" % FIRST_LOAD))
	h._assert_hud("…with no Leave it above the Everything floor", (party.get("choices", []) as Array).is_empty())
	await _floor_to(SourceForecast.FLOOR_MIN)
	party = _section(Job.S_PARTY)
	var choices: Array = party.get("choices", [])
	h._assert_hud("Everything offers Carry it home and Leave it", choices.size() == 2
		and String(choices[1]["word"]) == Job.LEAVE_IT)
	await _press(choices[1]["meta"])
	h._assert_hud("Leave it shows in the quiet words (%s)" % _quiet(), _quiet().contains(Job.LEAVING))
	h._assert_hud("…and sends nothing before Start", _lines.is_empty())
	await h._save("job_hunt_far_leave")
	h._hud._jobs.open_big()
	await h._settle()
	await h._save("job_hunt_far_leave_big")
	await _later_pages("job_hunt_far_leave_big")
	h._hud._jobs.close_big()
	await _verb(Job.START)
	var started := _sent()
	h._assert_hud("Start carries the leave-the-kill token (%s)" % started, started.contains("leave"))
	h._assert_hud("…the server's own line (%s)" % started, started == LINE_START_LEAVE_KILL)


func _cannot_hurt() -> void:
	var herd := _herd({"defense": 40.0, "durability": 8.0, "engage_rate": 0.5})
	var band := _band(BAND_TILE, String(herd["id"]), false)
	await _stand(band, herd)
	await _open(herd)
	h._assert_hud("a hunt that cannot hurt it says so in the Kit column (%s)" % _col("kit").get("side", ""),
		String(_col("kit").get("side", "")) == Job.CANNOT_HURT)
	h._assert_hud("…in red, on the figure's line, so no note pushes the kit picker off the foot",
		_col("kit").get("side_tone") == LookStyle.Tone.DANGER and String(_col("kit").get("note", "")) == ""
		and not (_col("kit").get("pick", {}) as Dictionary).is_empty())
	h._assert_hud("…the whole sentence on hover and in the big view",
		String(_col("kit")["tooltip"]) != "" and String(_section(Job.S_KIT).get("short", "")) != "")
	await h._save("job_hunt_cannot_hurt")


func _migratory() -> void:
	var herd := _herd({"size_class": "migratory"})
	var id := String(herd["id"])
	var band := _band(BAND_TILE, id, false)
	await _stand(band, herd)
	await _open(herd)
	var camp := func() -> Dictionary:
		for entry: Dictionary in _model().get("quiet", []):
			if String(entry["text"]) == Job.MOVE_CAMP:
				return entry
		return {}
	h._assert_hud("a migratory herd's heading carries Move camp, off",
		not (camp.call() as Dictionary).is_empty() and not bool(camp.call()["chosen"]))
	await _press(camp.call()["action"])
	h._assert_hud("…pressed, it is on and sends nothing for a new hunt",
		bool(camp.call()["chosen"]) and _lines.is_empty())
	h._assert_hud("a need hunt has no stepper and says when it hunts (%s)" % _col("hands").get("side", ""),
		(_col("hands")["stepper"] as Dictionary).is_empty()
		and String(_col("hands")["side"]) == Job.WHEN_NEEDED)
	h._assert_hud("…the muster in the big view (%s)" % _section(Job.S_CREW).get("words", ""),
		String(_section(Job.S_CREW).get("words", "")).begins_with("Sends "))
	h._assert_hud("…and no Priority column", _col("priority").is_empty())
	await h._save("job_hunt_need")
	await _verb(Job.START)
	var started := _sent()
	h._assert_hud("Start on a need hunt carries `follow` (%s)" % started, started.ends_with(" follow"))
	h._assert_hud("…the server's own line (%s)" % started, started == LINE_START_FOLLOW)

	var followed := _band(BAND_TILE, id, true, {"row": {"move_with_herd": true, "workers": 0,
		"muster_crew": 2}})
	await _stand(followed, herd)
	await _open(herd)
	h._assert_hud("a worked need hunt with a muster out says `out` (%s %s)" % [_col("hands").get("figure", ""),
		_col("hands").get("side", "")], String(_col("hands")["side"]) == Job.OUT
		and String(_col("hands")["figure"]) == "2")
	var said := _quiet_words()
	var primary := String(_work_row(followed, herd).get("need_primary", ""))
	h._assert_hud("…and says its hunt by need as its old row did (%s)" % [said],
		primary != "" and said.has(primary))
	await _press(camp.call()["action"])
	h._assert_hud("unticking it on a hunted herd sends the assignment without `follow` (%s)" % _sent(),
		_sent().begins_with("assign_labor ") and not _sent().contains("follow"))


func _leader_run() -> void:
	var herd := _herd()
	var id := String(herd["id"])
	var band := _band(BAND_TILE, id, true, {
		"row": {"chief_owned": true, "order_kind": "food"},
		"band": {"leader_kind": 1, "leader_name": "Rowan", "band_orders": [{"kind": "food", "target": 10,
			"priority": "normal", "chief_owned": true, "draw": 1.0, "on_hand": 2.0}]}})
	await _stand(band, herd)
	await _open(herd)
	h._assert_hud("a herd the leader runs says who sends them (%s)" % _quiet(), _quiet().contains("Rowan sends them"))
	h._assert_hud("…offers no verb of its own, and `Run by` names the leader (%s / %s)" % [str(_verbs()), _runs()],
		_verbs().is_empty() and _runs() == "Rowan")
	h._assert_hud("…with no control of its own", (_col("hands")["stepper"] as Dictionary).is_empty()
		and not _col("stand").has("choices") or (_col("stand").get("choices", []) as Array).is_empty())
	h._assert_hud("…and Build still on the ladder", not (_col("improve").get("links", []) as Array).is_empty())
	await h._save("job_hunt_leader")
	await _run_by()
	var released := _sent()
	h._assert_hud("`Run by` releases the herd (%s)" % released,
		released.begins_with("band_order ") and released.contains("release") and released.contains(id))

	herd = _herd({"id": "game_deer_08"})
	id = String(herd["id"])
	var mine := _band(BAND_TILE, id, true, {"band": {"leader_kind": 1, "leader_name": "Rowan",
		"band_orders": [{"kind": "food", "target": 10, "priority": "normal", "chief_owned": true, "draw": 1.0,
			"on_hand": 2.0}]}})
	await _stand(mine, herd)
	await _open(herd)
	h._assert_hud("a herd I hunt under a leader offers Stop, run by me (%s / %s)" % [str(_verbs()), _runs()],
		_verbs() == [Job.STOP] and _runs() == Job.RUN_BY_YOU)
	await _run_by()
	h._assert_hud("…which gives it to the leader (%s)" % _sent(),
		_sent().begins_with("band_order ") and _sent().contains("claim") and _sent().contains(id))


func _managed() -> void:
	var tamed := HerdFx.fully_tamed_herd_fixture()
	tamed.merge({"x": BAND_TILE.x, "y": BAND_TILE.y, "keeping": KEEPING}, true)
	var band := _band(BAND_TILE, String(tamed["id"]), true)
	await _stand(band, tamed)
	await _open(tamed)
	h._assert_hud("a tamed herd's first column is Herders (%s)" % _col("hands").get("name", ""),
		String(_col("hands")["name"]) == Job.HERDERS)
	await h._save("job_hunt_tamed")

	var pen := HerdFx.domesticated_herd_fixture()
	pen.merge({"x": BAND_TILE.x, "y": BAND_TILE.y, "keeping": KEEPING}, true)
	var pen_band := _band(BAND_TILE, String(pen["id"]), true)
	await _stand(pen_band, pen)
	await _open(pen)
	h._assert_hud("a pen has a Feed column (%s)" % _col("pen").get("name", ""),
		String(_col("pen").get("name", "")) == Job.FEED and String(_col("pen").get("figure", "")) != "")
	h._assert_hud("…says the herd is drifting (%s)" % _col("hands").get("tail", ""),
		String(_col("hands").get("tail", "")) != "")
	h._assert_hud("…with the drift turns in the big view (%s)" % _notes(), _notes().contains("2 turns"))
	var ring := {}
	for row: Dictionary in _section(Job.S_IMPROVE).get("rows", []):
		if String(row.get("op", "")) == Job.OP_EXTEND:
			ring = row
	h._assert_hud("…and offers the next ring", not ring.is_empty())
	await h._save("job_hunt_pen")
	h._hud._jobs.open_big()
	await h._settle()
	await h._save("job_hunt_pen_big")
	await _later_pages("job_hunt_pen_big")
	var words := "\n".join(PackedStringArray(Job_readouts.lines(h._hud._jobs.view)))
	# One band here, so no `Which band` section: the verb it is headed with.
	h._assert_hud("a pen is kept, not hunted, by its band",
		JobParts.herd_verb(h._hud._jobs._gathered) == Job.DOES_KEEP_THEM)
	h._assert_hud("…offers a `Larger pen`, says its hexes and its danger in words (%s)" % words,
		words.contains(Job.EXTEND_PEN) and not words.contains("Extend the pen") and not words.contains("radius")
		and not words.contains("the head") and not words.contains("Threat "))
	var card: Dictionary = _section(Job.S_IMPROVE).get("card", {})
	var species := String(pen.get("species", pen.get("label", "")))
	h._assert_hud("…a larger pen pictured by the penned animal (%s)" % card.get("art", ""),
		String(card.get("art", "")) == HudObjectVocab.animal(species)
		and HudObjectVocab.animal(species) != HudObjectVocab.rung("animal", "pen"))
	h._hud._jobs.close_big()
	if not ring.is_empty():
		_lines = []
		await _press(JobModel.row_action(ring))
		h._assert_hud("Extend the pen sends extend_pen (%s)" % _sent(), _sent().begins_with("extend_pen "))


# ---- the job against the herd, the hex and the bands -------------------------------

func _follows_and_steps() -> void:
	var herd := _herd()
	var id := String(herd["id"])
	var band := _band(BAND_TILE, id, false)
	await _stand(band, herd)
	await _open(herd)
	var moved := _herd({"x": BAND_TILE.x + 1, "tile_info": HerdFx.compact_herd_tile_fixture()})
	moved["tile_info"]["x"] = BAND_TILE.x + 1
	h._set_world_herds([moved])
	h._hud.reapply_selection("herd", moved)
	await h._settle()
	h._assert_hud("the job follows its herd to another hex", h._hud._jobs.is_open()
		and h._hud._jobs.subject_key() == Job.HERD_SUBJECT + id
		and Vector2i(h._hud._jobs.facts()["tile"]) == Vector2i(BAND_TILE.x + 1, BAND_TILE.y))
	h._set_world_herds([])
	h._hud.reapply_selection("tile", moved["tile_info"])
	await h._settle()
	h._assert_hud("…and closes when the herd is gone", not h._hud._jobs.is_open())

	var working := {"tile_x": BAND_TILE.x, "tile_y": BAND_TILE.y, "material": "wood",
		"branch": HudDepositVocab.BRANCH_FORESTRY, "stock": 300.0, "capacity": 600.0, "reachable": 200.0,
		"regrowth_rate": 0.03, "rung": HudDepositVocab.RUNG_KEY_FELLING, "per_worker_biomass": 1.0}
	var here := _herd()
	var tile: Dictionary = (here["tile_info"] as Dictionary).duplicate(true)
	tile["x"] = BAND_TILE.x
	tile["y"] = BAND_TILE.y
	tile["visibility_state"] = "active"
	tile["deposits"] = [working]
	here["tile_info"] = tile
	await _stand(band, here)
	await _open(here)
	var herd_subject: String = h._hud._jobs.subject_key()
	var step := await _step_of("next")
	h._assert_hud("a herd over a working has `‹ ›`", not step.is_empty())
	if step.is_empty():
		return
	await _press(step)
	h._assert_hud("…`›` opens the working (%s)" % h._hud._jobs.subject_key(),
		h._hud._jobs.subject_key() != herd_subject and h._hud._jobs.subject_key().ends_with(":wood"))
	await _press(await _step_of("prev"))
	h._assert_hud("…and `‹` comes back to the herd (%s)" % h._hud._jobs.subject_key(),
		h._hud._jobs.subject_key() == herd_subject)


func _step_of(side: String) -> Dictionary:
	await h._settle()
	return (h._hud._landpanel.view._model.get("heading_step", {}) as Dictionary).get(side, {})


## The chosen band has nobody free: the herd still opens as its job, Start dim with why, and another
## band with idle hands can be picked and sends the same command.
func _nobody_free() -> void:
	var herd := _herd()
	var none := _band(BAND_TILE, String(herd["id"]), false, {"band": {"idle_workers": 0}})
	var other := _band(Vector2i(BAND_TILE.x, BAND_TILE.y + 1), String(herd["id"]), false,
		{"band": {"name": "Brookfell", "id": "Brookfell", "entity": BAND_ENTITY + 1}})
	other = BandFx.with_band_id(other)
	await _stand(none, herd)
	h._hud._band_labor._player_bands = [none, other]
	await _open(herd)
	var start := _verb_entry(Job.START)
	h._assert_hud("with nobody free the herd opens its job, Start dim and saying why (%s)" % str(start),
		h._hud._jobs.is_open() and not bool(start.get("enabled", true))
		and String(start.get("reason", "")) == Job.NOBODY_FREE)
	var rows: Array = _section(Job.S_WHO).get("rows", [])
	if rows.size() < 2:
		h._assert_hud("…and another band can be picked (%d)" % rows.size(), false)
		return
	await _press(rows[1]["action"])
	h._assert_hud("…the other band's Start is live (%s)" % str(_verb_entry(Job.START)),
		bool(_verb_entry(Job.START).get("enabled", true)))
	_lines = []
	await _verb(Job.START)
	h._assert_hud("…and sends the assignment for that band (%s)" % _sent(), _sent() == LINE_START_OTHER_BAND)
	await _nobody_free_leader()


## Nobody idle, and a leader to hand the herd to: the claim takes no hands, so the button is live.
func _nobody_free_leader() -> void:
	var herd := _herd({"id": "game_deer_09"})
	var led := _band(BAND_TILE, String(herd["id"]), false, {"band": {"idle_workers": 0, "leader_kind": 1,
		"leader_name": "Rowan", "band_orders": [{"kind": "food", "target": 10, "priority": "normal",
			"chief_owned": true, "draw": 1.0, "on_hand": 2.0}]}})
	await _stand(led, herd)
	await _open(herd)
	await _run_by()
	var start := _verb_entry(Job.START)
	h._assert_hud("handing it to the leader leaves Start live with nobody free (%s)" % str(start),
		_runs() == "Rowan" and bool(start.get("enabled", true)) and String(start.get("reason", "")) == "")
	_lines = []
	await _verb(Job.START)
	h._assert_hud("…and Start sends the claim (%s)" % _sent(),
		_sent() == "band_order 0 4931 food claim game_deer_09")


func _verb_entry(word: String) -> Dictionary:
	for entry: Dictionary in _model().get("verbs", []):
		if String(entry["word"]) == word:
			return entry
	return {}


func _band_picker() -> void:
	var herd := _herd()
	var near := _band(BAND_TILE, String(herd["id"]), false)
	var other := _band(Vector2i(BAND_TILE.x, BAND_TILE.y + 1), String(herd["id"]), false,
		{"band": {"name": "Brookfell", "id": "Brookfell", "entity": BAND_ENTITY + 1}})
	other = BandFx.with_band_id(other)
	await _stand(near, herd)
	h._hud._band_labor._player_bands = [near, other]
	await _open(herd)
	var rows: Array = _section(Job.S_WHO).get("rows", [])
	h._assert_hud("Who lists both bands (%d)" % rows.size(), rows.size() == 2)
	if rows.size() < 2:
		return
	await _press(rows[1]["action"])
	var from := Job_readouts.from_of(_model(), "value")
	h._assert_hud("…picking the other makes it the job's band (%s)" % from, from == "Brookfell")
	_lines = []
	await _verb(Job.START)
	var started := _sent()
	h._assert_hud("…and Start sends the assignment for that band (%s)" % started,
		started == LINE_START_OTHER_BAND)


# ---- the command strings, press for press -----------------------------------------

func _job_press(band: Dictionary, herd: Dictionary, act: Callable) -> String:
	await _stand(band, herd)
	await _open(herd)
	_lines = []
	await act.call()
	return _sent()


func _same(what: String, job_line: String, server_line: String) -> void:
	h._assert_hud("%s is the line the server takes (%s / %s)" % [what, job_line, server_line],
		job_line == server_line)


func _command_strings() -> void:
	var herd := _herd()
	var id := String(herd["id"])
	var band := _band(BAND_TILE, id, true)

	var job_kit := await _job_press(band, herd, func() -> void:
		# The panel's `›` stepped to the next kit; the big view lists that kit by name.
		var step: Dictionary = _col("kit")["pick"]["next"]
		var ids: Array = step["ids"]
		var wanted: Variant = ids[posmod(int(step["index"]) + int(step["direction"]), ids.size())]
		for row: Dictionary in _section(Job.S_KIT).get("rows", []):
			if (row["action"] as Dictionary).values().has(wanted):
				await _big(row["action"]))
	_same("the kit", job_kit, LINE_KIT_NONE)

	var job_max := await _job_press(band, herd, func() -> void: await _max_step(1))
	_same("Max", job_max, LINE_MAX_ONE)

	var job_priority := await _job_press(band, herd, func() -> void:
		await _big((_col("priority")["choices"] as Array)[2]["meta"]))
	_same("priority", job_priority, LINE_PRIORITY_HIGH)

	var orders := [{"kind": "food", "target": 10, "priority": "normal", "chief_owned": true, "draw": 1.0,
		"on_hand": 2.0}]
	var led := _band(BAND_TILE, id, true, {"row": {"chief_owned": true, "order_kind": "food"},
		"band": {"leader_kind": 1, "leader_name": "Rowan", "band_orders": orders}})
	var job_release := await _job_press(led, herd, func() -> void: await _run_by())
	_same("release", job_release, LINE_RELEASE)

	var mine := _band(BAND_TILE, id, true, {"band": {"leader_kind": 1, "leader_name": "Rowan",
		"band_orders": orders}})
	var job_claim := await _job_press(mine, herd, func() -> void:
		await _run_by())
	_same("claim", job_claim, LINE_CLAIM)

	var pen := HerdFx.domesticated_herd_fixture()
	pen.merge({"x": BAND_TILE.x, "y": BAND_TILE.y, "keeping": KEEPING}, true)
	var pen_band := _band(BAND_TILE, String(pen["id"]), true)
	var job_extend := await _job_press(pen_band, pen, func() -> void:
		for row: Dictionary in _section(Job.S_IMPROVE).get("rows", []):
			if String(row.get("op", "")) == Job.OP_EXTEND:
				await _big(JobModel.row_action(row)))
	await _stand(pen_band, pen)
	_lines = []
	_same("Extend the pen", job_extend, LINE_EXTEND_PEN)


func _first_button(root: Node) -> Button:
	if root is Button:
		return root as Button
	for child in root.get_children():
		var found := _first_button(child)
		if found != null:
			return found
	return null


# ---- the numbers, by equality ------------------------------------------------------

## Every item of every hunt kit, `count` owned and none held elsewhere, `short` items held by others.
func _stock(count: int, short: Dictionary = {}) -> Array:
	var seen := {}
	var out: Array = []
	for kit: Dictionary in h._hud._band_labor.kits():
		for item in KitRoster.kit_item_ids(kit):
			if seen.has(item):
				continue
			seen[item] = true
			out.append({DetailFormat.KIT_ITEM_ID_KEY: item, DetailFormat.KIT_ITEM_COUNT_KEY: count,
				DetailFormat.KIT_ITEM_WORKERS_HOLDING_KEY: float(short.get(item, 0))})
	return out


## The chosen kit's bar counts in the big view, `[held, …]`.
func _bar_counts() -> Array:
	var out: Array = []
	for row: Dictionary in _section(Job.S_KIT).get("rows", []):
		if bool(row["chosen"]):
			for item: Dictionary in row["items"]:
				out.append(int(item["held"]))
	return out


## Page one of a short-handed hunt: the kit says the shortage, quietly, and nothing else on the page does.
func _gear_said_once() -> void:
	h._hud._jobs.open_big()
	await h._settle()
	await h._settle()
	var view: BigView = h._hud._jobs.view
	var said: Array = []
	for node: Node in view.find_children("*", "Label", true, false) + view.find_children("*", "Button", true, false):
		var text := String(node.get("text"))
		if (node as Control).is_visible_in_tree() and not node.is_queued_for_deletion() \
				and view._is_shown(node as Control):
			said.append(text)
	# A Button where it leads to the bench.
	var kit_line := view.find_child("Short", true, false) as Control
	var line := String(kit_line.get("text")) if kit_line != null else ""
	said = said.filter(func(text: String) -> bool: return text.to_lower().contains("short") or text == line)
	h._assert_hud("a gear shortage is said once on page one, by the kit (%s, %s)" % [
			line, said],
		kit_line != null and kit_line.is_visible_in_tree() and line != ""
		and said == [line])
	h._assert_hud("…in quiet ink", kit_line != null
		and kit_line.get_theme_color("font_color") == LookStyle.QUIET)
	h._assert_hud("…and one kind of hands is not counted twice under the figure",
		view.find_child("Split", true, false) == null)
	await h._save("job_hunt_gear_once")
	h._hud._jobs.close_big()
	await h._settle()


func _numbers() -> void:
	var herd := _herd()
	var id := String(herd["id"])

	# A worked row's own lines: three hands, one of them armed with a spear.
	var toe := [{HudBandLaborState.POOL_TOE_ITEM_KEY: "spears", HudBandLaborState.POOL_TOE_REQUIRED_KEY: 3.0,
		HudBandLaborState.POOL_TOE_FILLED_KEY: 1.0}]
	var band := _band(BAND_TILE, id, true, {"row": {"kit_id": "big_game", "kit_workers_holding": 1.0,
		"kit_toe": toe}, "band": {"kit_item_conditions": _stock(16)}})
	await _stand(band, herd)
	await _open(herd)
	var counts := _bar_counts()
	h._assert_hud("the kit bars count this job's hands: the figure is the scarcest (%s, %s)"
		% [_col("kit").get("figure", ""), str(counts)],
		String(_col("kit").get("figure", "")) == "1" and not counts.is_empty() and int(counts.min()) == 1)
	await _gear_said_once()

	# …and a new hunt's off the free store: two of the three spears are with other work.
	band = _band(BAND_TILE, id, false, {"band": {"kit_item_conditions": _stock(3, {"spears": 2})}})
	await _stand(band, herd)
	await _open(herd)
	counts = _bar_counts()
	h._assert_hud("…the free store for a new hunt (%s, %s)" % [_col("kit").get("figure", ""), str(counts)],
		String(_col("kit").get("figure", "")) == str(counts.min()) and int(counts.min()) == 1)
	h._assert_hud("the stepper names the kit without `kit` (%s)" % _col("kit")["pick"]["label"],
		String(_col("kit")["pick"]["label"]) == "Stalking")
	h._hud._jobs.open_big()
	await h._settle()
	var kit_part: Control = h._hud._jobs.view.section(Job.S_KIT)
	var hovers := "\n".join(PackedStringArray(Job_readouts.tooltips(h._hud._jobs.view)))
	var chosen: Dictionary = (_section(Job.S_KIT)["rows"] as Array).filter(
		func(row: Dictionary) -> bool: return bool(row["chosen"]))[0]
	h._assert_hud("the big view names the chosen kit, with what it arms on hover (%s)" % chosen["name"],
		kit_part != null and Job_readouts.lines(kit_part).has(String(chosen["name"]))
		and hovers.contains(String((chosen["items"] as Array)[0]["text"])))
	h._hud._jobs.close_big()

	# Distance: the straight line, not the walk.
	var far_herd := _herd()
	far_herd[ForecastFx.WORK_PARTY_FORECAST_KEY]["walk_tiles"] = WALK - 2
	var far_band := _band(FAR_BAND_TILE, id, false)
	await _stand(far_band, far_herd)
	await _open(far_herd)
	var said := ""
	for line: Dictionary in _section(Job.S_PARTY).get("lines", []):
		said += String(line["text"])
	var away := JobModel.distance_of(h._hud._jobs._gathered, h._hud._jobs.facts()["band"])
	h._assert_hud("The party's distance is From's (%s; %d)" % [said, away],
		said.begins_with(JobModel.distance_words(away))
		and Job_readouts.from_of(_model(), "under").contains(JobModel.distance_words(away)))

	# A herd already worked states its row's own rates, the Work tab's.
	band = _band(BAND_TILE, id, true, {"row": {"realized_yield": 7.74, "actual_yield": 7.74,
		"actual_yield_low": 0.0, "actual_yield_high": 7.2,
		"material_yield": [{"material_id": "hide", "amount": 0.03}, {"material_id": "bone", "amount": 0.001}]}})
	await _stand(band, herd)
	await _open(herd)
	h._assert_hud("a worked herd's figure is the row's rate (%s)" % _col("hands").get("side", ""),
		String(_col("hands")["side"]) == "+7.74 food")
	var words := String(_section(Job.S_TURNS).get("words", ""))
	h._assert_hud("…every good in Next turns, a turn (%s)" % words,
		words == "+7.74 food, +0.03 hide, under 0.01 bone a turn")
	h._assert_hud("…and no likely range beside it (%s)" % _notes(), not _notes().contains("likely"))

	var pen := HerdFx.domesticated_herd_fixture()
	pen.merge({"x": BAND_TILE.x, "y": BAND_TILE.y, "keeping": KEEPING, "herders_needed": 1,
		"herders_needed_if_managed": 1}, true)
	band = _band(BAND_TILE, String(pen["id"]), true, {"row": {"workers": 1}})
	await _stand(band, pen)
	await _open(pen)
	var lines: Array = _section(Job.S_NOTES).get("lines", [])
	var drifting: Array = lines.filter(func(line: Dictionary) -> bool:
		return String(line["text"]).to_lower().contains("drift"))
	h._assert_hud("losing animals is said once, in danger colour (%s)" % _notes(), drifting.size() == 1
		and String(drifting[0]["text"]) == "Animals drift off in 2 turns."
		and drifting[0]["tone"] == LookStyle.Tone.DANGER)
	h._assert_hud("keeping them is a sentence", _notes().contains("Keeping them takes 1 hand."))
	var short_pen := pen.duplicate(true)
	short_pen["herders_needed"] = 3
	await _stand(band, short_pen)
	await _open(short_pen)
	h._assert_hud("…and herders are asked for only where there are too few (%s)" % _notes(),
		_notes().contains("Animals drift off in 2 turns: add herders."))
	await _stand(band, pen)
	await _open(pen)
	h._assert_hud("…no rung is lost, no row is named and the hover's repeats are gone (%s)" % _notes(),
		not _notes().contains("is lost") and not _notes().contains("this row")
		and not _notes().contains("Penned herd") and not _notes().contains("It eats from"))
	h._hud._jobs.open_big()
	await h._settle()
	var stood: bool = h._hud._jobs.is_big_open()
	h._hud._targeting.begin_move_band()
	await h._settle()
	h._assert_hud("a map pick puts the big view away and keeps the job",
		stood and h._hud.is_targeting_active() and not h._hud._jobs.is_big_open() and h._hud._jobs.is_open())
	h._hud.cancel_active_targeting()
	h._hud._jobs.open_big()
	await h._settle()
	h._assert_hud("…and a managed herd states no limit off the forecast",
		not _notes().contains("stand above your floor"))
	var whole := str(_model())
	h._assert_hud("the job writes `a turn` and `about`", not whole.contains("/turn") and not whole.contains("≈"))


## `[name top, first item top, name height]` of the chosen kit's line in the big view, `[]` without one.
## The words the job composes, at the rates the pictures do not reach.
func _job_words() -> void:
	var limit := func(animals: float, kind: String) -> String:
		return JobModelHunt._limit_words({DrawerComposeController.LIMIT_KIND: kind,
			DrawerComposeController.LIMIT_ANIMALS: animals, DrawerComposeController.LIMIT_QUARRY: "Snow Hare",
			DrawerComposeController.LIMIT_NOUN: "hunters", DrawerComposeController.LIMIT_SPREAD: "",
			"text": "x"})
	h._assert_hud("a rate that prints as nothing says how long one takes",
		limit.call(0.005, DrawerComposeController.LIMIT_BY_CREW)
		== "These hunters bring down about one Snow Hare every 200 turns.")
	h._assert_hud("…or nothing at all", limit.call(0.0, DrawerComposeController.LIMIT_BY_CREW) == ""
		and limit.call(0.0, DrawerComposeController.LIMIT_BY_ROOM) == "")
	h._assert_hud("…and a printable one is `about … a turn`",
		limit.call(0.75, DrawerComposeController.LIMIT_BY_CREW)
		== "These hunters bring down about 0.75 Snow Hare a turn.")
	var row := {"has_yield": true, "rate": 0.0, "material_rows": [{"material_id": "hide", "amount": 0.03}]}
	var gathered := {"facts": {"is_working": true, "needs_hunt": false, "past_apron": false,
		"leaves_kill": false}, "strip": {WorkStrip.M_ROW: row}, "take": {"home": {}}}
	h._assert_hud("a good that brings nothing is not listed (%s)" % JobModelHunt.goods_text(gathered),
		JobModelHunt.goods_text(gathered) == "+0.03 hide")
	row["material_rows"] = []
	h._assert_hud("…all zero is `nothing yet`", JobModelHunt.goods_text(gathered) == Job.NOTHING_YET)
	gathered["facts"]["past_apron"] = true
	h._assert_hud("…or `none reaches home` for a far one", JobModelHunt.take_text(gathered) == Job.NONE_HOME)


# ---- the open job follows the band's row ----------------------------------------

## The Work tab's row model for the hunted herd.
func _work_row(band: Dictionary, herd: Dictionary) -> Dictionary:
	return h._hud._bandpanel.source_strip_row(band, SourceForecast.LABOR_KIND_HUNT, BAND_TILE.x, BAND_TILE.y,
		String(herd["id"]), "", herd)["row"]


## The job's own Move camp line, pressed against what the row says now.
func _press_work_camp(band: Dictionary, herd: Dictionary) -> void:
	await _press(JobModel.action(Job.OP_MOVE_CAMP, {"on": not bool(_work_row(band, herd).get("move_with_herd", false))}))


## A snapshot restating the band.
func _answer(band: Dictionary) -> void:
	h._hud.update_band_alerts([band])
	await h._settle()


func _quiet_words() -> Array:
	return (h._hud._jobs.model().get("quiet", []) as Array).map(
		func(q: Dictionary) -> String: return String(q["text"]))


func _chosen_priority() -> String:
	for choice: Dictionary in _col("priority").get("choices", []):
		if bool(choice["chosen"]):
			return String(choice["word"])
	return ""


func _follows_the_row() -> void:
	var herd := _herd({"id": "game_deer_21", "size_class": "migratory"})
	var id := String(herd["id"])
	var band := _band(BAND_TILE, id, true)
	await _stand(band, herd)
	await _open(herd)
	await _press_work_camp(band, herd)
	_lines = []
	await _floor_to(SourceForecast.FLOOR_MIN)
	h._assert_hud("Move camp pressed stays on under a job press (%s)" % _sent(),
		_sent() == "assign_labor 0 4931 hunt %s 0.0 0 follow" % id)
	await _press_work_camp(band, herd)
	_lines = []
	await _max_step(1)
	h._assert_hud("…and taken off there, the job's Max goes without it (%s)" % _sent(),
		_sent() == "assign_labor 0 4931 hunt %s 0.0 1" % id)

	await _stand(band, herd)
	await _open(herd)
	var ranked := _band(BAND_TILE, id, true, {"row": {"priority": "high"}})
	await _answer(ranked)
	h._assert_hud("…and the open job shows it (%s)" % _chosen_priority(),
		_chosen_priority() == String(HudWorkVocab.WORK_PRIORITY_FACES[HudWorkVocab.WORK_PRIORITY_HIGH]))
	_lines = []
	await _press((_col("priority")["choices"] as Array)[0]["meta"])
	h._assert_hud("a priority pressed in the job sends (%s)" % _sent(),
		_sent() == "work_priority 0 4931 %s low" % id)
	h._assert_hud("…and shows while the server has not answered (%s)" % _chosen_priority(),
		_chosen_priority() == String(HudWorkVocab.WORK_PRIORITY_FACES[HudWorkVocab.WORK_PRIORITY_LOW]))
	await _answer(_band(BAND_TILE, id, true, {"row": {"priority": "high"}}))
	h._assert_hud("…and a snapshot without it shows the row's again (%s)" % _chosen_priority(),
		_chosen_priority() == String(HudWorkVocab.WORK_PRIORITY_FACES[HudWorkVocab.WORK_PRIORITY_HIGH]))
	h._hud._jobs.close()
