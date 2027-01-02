extends RefCounted

## A WHOLE KIND OF WORK'S JOB (`kind:<band>:<kind>`): each kind led and run by the player, each press's
## command string, the pick rules, a place's job and the way back.
##
## One chapter of the `ui_preview` state walk, appended last so no existing frame moves.

## The checkpoints this chapter owes the walk, as a floor (`ui_preview.gd`, `CHAPTER_EXPECTED_CHECKPOINTS`).
const EXPECTED_CHECKPOINTS := 165

const WorkingsCh := preload("res://tools/ui_preview/chapters/workings.gd")
const OrdersCh := preload("res://tools/ui_preview/chapters/band_orders.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const JobReadout := preload("res://tools/ui_preview/job_readouts.gd")
const Job := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const JobReadouts := preload("res://tools/ui_preview/job_readouts.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

const KINDS := ["food", "fodder", "stone", "wood"]
const GROUNDS := {Vector2i(21, 14): "Karst Highland", Vector2i(70, 17): "Mixed Woodland"}
const MANY_PLACES := 14

var h
var _workings
var _orders
var _lines: Array[String] = []


func run(harness) -> void:
	h = harness
	_workings = WorkingsCh.new()
	_orders = OrdersCh.new()
	_orders.h = harness
	_orders._workings = _workings
	h._hud.update_deposit_rungs(_workings._deposit_catalog())
	h._hud.update_ladder_knowledge(_workings._deposit_knowledge_roster())
	h._hud._bandorders.set_terrain_label_lookup(func(x: int, y: int) -> String:
		return String(GROUNDS.get(Vector2i(x, y), "Alluvial Plain")))
	h._hud.band_order_requested.connect(_on_order)
	h._hud.supply_command_requested.connect(_on_supply)
	h._hud.alert_focus_requested.connect(_on_focus)
	await _each_kind()
	await _goals()
	await _picks()
	await _places_link()
	await _no_and_many_places()
	await _shown_at_once()
	await _wire_shapes()
	await _another_bands_order()
	await _dig_taken_back()
	h._hud.band_order_requested.disconnect(_on_order)
	h._hud.supply_command_requested.disconnect(_on_supply)
	h._hud.alert_focus_requested.disconnect(_on_focus)
	h._hud._bandorders.set_terrain_label_lookup(Callable())
	h._hud._jobs.close()
	h._hud.release_selection()
	await h._settle()


func _on_order(p: Dictionary) -> void:
	_lines.append(String(MAIN_SCRIPT.format_band_order(p).get("line", "")))


func _on_supply(p: Dictionary) -> void:
	_lines.append(String(MAIN_SCRIPT.format_supply_command(p).get("line", "")))


## The map's part: a focused hex is shown.
func _on_focus(x: int, y: int) -> void:
	h._show_tile(_tile(x, y))


func _tile(x: int, y: int) -> Dictionary:
	var workings: Array = []
	if Vector2i(x, y) == Vector2i(_workings.WORKING_TILE_X, _workings.WORKING_TILE_Y):
		workings = [_workings._wood_working(_workings.WOOD_OVER_CUT)]
	var tile: Dictionary = _workings._workings_tile(workings)
	tile["x"] = x
	tile["y"] = y
	tile["terrain_label"] = String(GROUNDS.get(Vector2i(x, y), "Alluvial Plain"))
	return tile


# ---- fixtures -----------------------------------------------------------------

func _store_row(good: String, group: String, stock: float, value: int, use: float) -> Dictionary:
	var turns := good == HudStoresVocab.GOOD_FOOD or good == "fodder"
	return {"good": good, "group": group, "stock": stock, "goal_value": value,
		"goal": float(value) * use if turns else float(value), "use": use, "status": "kept_up", "short": 0,
		"coming": 0, "leaving": 0, "hands": 0.0, "forecast": stock}


## `band_orders`' band with its Stores rows.
func _band(led: bool = true, goals: bool = true) -> Dictionary:
	var band: Dictionary = _orders.chief_band(led, led, led)
	if goals:
		band["store_rows"] = [
			_store_row(HudStoresVocab.GOOD_FOOD, "food", 48.0, 20, 4.0),
			_store_row("fodder", "food", 6.0, 10, 2.0),
			_store_row("stone", "material", 12.0, 30, 1.0),
			_store_row("wood", "material", 8.0, 30, 1.5),
		]
	return band


## Stand `band` up with nothing open and nothing picked.
func _stand(band: Dictionary) -> void:
	h._hud._jobs.close()
	h._hud.release_selection()
	h._set_world_herds(_orders._pens() + [HerdFx.herd_fixture()])
	h._hud.update_band_alerts([band])
	await h._settle()
	_lines = []


func _open(band: Dictionary, kind: String) -> void:
	h._hud._bandorders.open_sheet(band, kind)
	await h._settle()


# ---- reading ------------------------------------------------------------------

func _jobs() -> JobController:
	return h._hud._jobs


func _model() -> Dictionary:
	return _jobs().model()


func _col(id: String) -> Dictionary:
	for column: Dictionary in _model().get("columns", []):
		if String(column["id"]) == id:
			return column
	return {}


func _verbs() -> Array:
	return (_model().get("verbs", []) as Array).map(func(v: Dictionary) -> String: return String(v["word"]))


func _verb_tip(word: String) -> String:
	for verb: Dictionary in _model().get("verbs", []):
		if String(verb["word"]) == word:
			return String(verb.get("tooltip", ""))
	return ""


func _press_verb(word: String) -> void:
	h._assert_hud("the panel draws `%s`" % word, JobReadouts.press(_jobs()._panel.view, word))


## `Run by`, pressed where it stands in the big view.
func _press_run_by() -> void:
	_jobs().open_big()
	await h._settle()
	h._assert_hud("the big view offers `Run by`", JobReadouts.press_run_by(_jobs().view))
	await h._settle()
	_jobs().close_big()
	await h._settle()


## `action` pressed on the big view's own control, which is where the small panel's controls went.
func _big(action: Dictionary) -> void:
	var opened: bool = not h._hud._jobs.is_big_open()
	if opened:
		h._hud._jobs.open_big()
		await h._settle()
	h._assert_hud("the big view has the control for %s" % [action],
		JobReadouts.press_action(h._hud._jobs.view, action))
	await h._settle()
	if opened:
		h._hud._jobs.close_big()
		await h._settle()


## `level` stepped to on the big view's spinner. A spinner cannot send the level it stands at, so the order
## is first stood at another one.
func _press_priority(band: Dictionary, kind: String, level: String) -> void:
	var order := HudOrdersVocab.order_of(band, kind)
	var was: Variant = order.get("priority", HudOrdersVocab.PRIORITY_NORMAL)
	if String(was) == level:
		order["priority"] = HudWorkVocab.WORK_PRIORITY_LOW if level != HudWorkVocab.WORK_PRIORITY_LOW \
			else HudWorkVocab.WORK_PRIORITY_HIGH
		await _stand(band)
		await _open(band, kind)
	await _big(JobModel.action(Job.OP_PRIORITY, {"level": level}))
	if String(was) == level:
		var sent := _lines.duplicate()
		order["priority"] = was
		await _stand(band)
		await _open(band, kind)
		_lines = sent


## The panel's own `−` or `+` beside `Keep`; the row is laid again first, as the last press moved the goal.
func _nudge(direction: int, live: bool = true) -> void:
	await h._settle()
	var part := _jobs()._panel.view.job_row().part("keep") as JobRow.Spin
	var arrow: Button = null if part == null else (part.lower if direction < 0 else part.raise)
	h._assert_hud("the panel draws a %s `%s` beside Keep" % ["live" if live else "dead",
			"−" if direction < 0 else "+"], arrow != null and arrow.disabled != live)
	if arrow != null and not arrow.disabled:
		arrow.pressed.emit()


func _lines_are(expected: Array, label: String) -> void:
	h._assert_hud("%s (got %s)" % [label, str(_lines)], _lines == Array(expected, TYPE_STRING, "", null))
	_lines = []


func _note_lines() -> Array:
	for section: Dictionary in _model().get("sections", []):
		if String(section[Job.KIND]) == Job.S_NOTES:
			return section["lines"]
	return []


# ---- each kind, led and run by the player -------------------------------------

func _each_kind() -> void:
	for led: bool in [true, false]:
		var band := _band(led)
		# Fodder's order follows food's ownership in the fixture.
		var bid := int(band["band_id"])
		for kind: String in KINDS:
			await _stand(band)
			await _open(band, kind)
			var who := "led" if led else "yours"
			await h._save("job_kind_%s_%s" % [kind, who])
			var name := HudOrdersVocab.order_name(kind)
			h._assert_hud("%s %s opens as a job titled `%s`" % [who, kind, name], String(_model().get("title", "")) == name)
			h._assert_hud("%s %s: its four columns" % [who, kind],
				["hands", "keep", "priority", "places"].all(func(id: String) -> bool: return not _col(id).is_empty()))
			var quiet: Array = _model().get("quiet", [])
			h._assert_hud("%s %s: the quiet words say who sends them (%s)" % [who, kind, quiet],
				String(quiet[1]["text"]) == ("Orrin sends them" if led else "you send them"))
			var released: bool = kind in ["stone", "wood"]
			_jobs().open_big()
			await h._settle()
			var runs := JobReadouts.run_by_value(_jobs().view)
			var control := JobReadouts.run_by(_jobs().view)
			_jobs().close_big()
			await h._settle()
			h._assert_hud("%s %s: no verb beside the heading, and `Run by` says who (%s / %s)" % [who, kind, _verbs(), runs],
				_verbs().is_empty() and runs == ("Orrin" if led else Job.RUN_BY_YOU))
			h._assert_hud("%s %s: `Run by` steps only where the order can change hands" % [who, kind],
				control != null and control.raise_button.disabled == (led and not released))
			if control != null and control.raise_button.disabled:
				h._assert_hud("%s %s: a `Run by` that does not step says why on its arrows (%s)" % [who, kind,
						control.raise_button.tooltip_text],
					control.raise_button.tooltip_text == Job.RUN_BY_PLACES
						and control.lower_button.tooltip_text == Job.RUN_BY_PLACES)
			_lines = []
			for level: Array in [["Low", "low"], ["Normal", "normal"], ["High", "high"]]:
				await _press_priority(band, kind, level[1])
				var target := int(HudOrdersVocab.order_of(band, kind)["target"])
				_lines_are(["band_order 0 %d %s set %d %s" % [bid, kind, target, level[1]]],
					"%s %s: %s sends the order's set" % [who, kind, level[0]])
			if led and released:
				await _press_run_by()
				_lines_are(["band_order 0 %d %s release" % [bid, kind]], "%s: the whole kind is released" % kind)
			if not led:
				await _press_run_by()
				_lines_are(["band_order 0 %d %s claim" % [bid, kind]], "%s: handed to him" % kind)
			_jobs().open_big()
			await h._settle()
			await h._save("job_kind_%s_%s_big" % [kind, who])
			for section: String in [Job.S_PLACES, Job.S_KEEP, Job.S_CREW]:
				h._assert_hud("%s %s: the big view has %s" % [who, kind, section], _jobs().view.section(section) != null)
			h._assert_hud("%s %s: priority is a spinner on page one" % [who, kind],
				_jobs().view.section(Job.S_CREW).find_child(Job.PRIORITY, true, false) != null)
			h._assert_hud("%s %s: the notes are there when there is something to say" % [who, kind],
				(_jobs().view.section(Job.S_NOTES) != null) == not _note_lines().is_empty())
			h._assert_hud("%s %s: what eats it is shown for food and fodder only" % [who, kind],
				(_jobs().view.section(Job.S_EATS) != null) == (kind in ["food", "fodder"]))
			var small := 0
			for label: Node in _jobs().view.find_children("*", "Label", true, false):
				if (label as Label).is_visible_in_tree() \
						and (label as Label).get_theme_font_size("font_size") < LookStyle.MIN_FONT_SIZE:
					small += 1
			h._assert_hud("%s %s: nothing under 18px" % [who, kind], small == 0)


# ---- the goal -----------------------------------------------------------------

func _goals() -> void:
	var band := _band()
	var bid := int(band["band_id"])
	await _stand(band)
	await _open(band, "wood")
	var keep := _col("keep")
	h._assert_hud("the goal is the Stores row's (%s, %s)" % [keep.get("figure"), keep.get("side")],
		keep.get("figure") == "30" and keep.get("side") == "has 8")
	await _nudge(1)
	_lines_are(["band_goal 0 %d wood 31" % bid], "+ sends the Stores tab's goal change")
	await h._settle()
	h._assert_hud("…and holds the new figure until a snapshot", _col("keep").get("figure") == "31")
	await _nudge(1)
	_lines_are(["band_goal 0 %d wood 32" % bid], "…a second + steps from the held one")
	h._hud.update_band_alerts([_band()])
	h._hud._drawercompose.orders.note_job_data()
	await h._settle()
	h._assert_hud("a snapshot drops the held figure", _col("keep").get("figure") == "30")
	_lines = []
	await _nudge(-1)
	_lines_are(["band_goal 0 %d wood 29" % bid], "− sends one less")
	await h._settle()
	var coarse: Dictionary = (_col("keep")["nudge"]["action"] as Dictionary).duplicate()
	# The signed amount a Shift press reports.
	coarse["direction"] = StepControl.step_for(KEY_MASK_SHIFT)
	_jobs().on_action(coarse)
	_lines_are(["band_goal 0 %d wood %d" % [bid, 29 + StepControl.step_for(KEY_MASK_SHIFT)]], "Shift steps by more")
	await _stand(band)
	await _open(band, "food")
	h._assert_hud("food's goal is in turns (%s)" % [_col("keep").get("figure")],
		_col("keep").get("figure") == "20 turns")
	await _nudge(1)
	_lines_are(["band_goal 0 %d %s 21" % [bid, HudStoresVocab.GOOD_FOOD]], "food's goal is sent for its own good")

	# The handle's floor, and a goal that is not set.
	var one := _band()
	one["store_rows"][3] = _store_row("wood", "material", 8.0, 1, 1.5)
	await _stand(one)
	await _open(one, "wood")
	h._assert_hud("a goal of 1 cannot go lower", not bool(_col("keep")["nudge"]["can_lower"]))
	await _nudge(-1, false)
	_lines_are([], "…and − sends nothing")
	var unset := _band()
	unset["band_orders"][3]["target"] = 0
	unset["store_rows"][3] = _store_row("wood", "material", 8.0, 0, 1.5)
	await _stand(unset)
	await _open(unset, "wood")
	h._assert_hud("a goal that is not set says so (%s)" % [_col("keep").get("figure")],
		_col("keep").get("figure") == "not set")
	await _nudge(1)
	_lines_are(["band_goal 0 %d wood 1" % bid], "…and + sets the first one")
	var none := _band(true, false)
	await _stand(none)
	await _open(none, "wood")
	h._assert_hud("with no Stores row there is no `− +`", not _col("keep").has("nudge"))
	var chiefless := _band()
	chiefless["leader_kind"] = 0
	chiefless["leader_name"] = ""
	await _stand(chiefless)
	await _open(chiefless, "wood")
	h._assert_hud("a band with no leader has no orders, so no job", not _jobs().is_open())


# ---- the pick -----------------------------------------------------------------

func _picks() -> void:
	var band := _band()
	await _stand(band)
	await _open(band, "wood")
	var tile: Dictionary = h._hud._selection.tile_info()
	h._assert_hud("with nothing picked the camp is picked first (%s, %s)" % [tile.get("x"), tile.get("y")],
		_jobs().is_open() and int(tile.get("x", -1)) == _workings.WORKING_TILE_X
		and int(tile.get("y", -1)) == _workings.WORKING_TILE_Y)
	h._hud.update_band_alerts([_band()])
	h._hud._drawercompose.orders.note_job_data()
	h._show_tile(_tile(_workings.WORKING_TILE_X, _workings.WORKING_TILE_Y))
	await h._settle()
	h._assert_hud("a map refresh leaves the job open", _jobs().is_open() and _model().get("title") == "Wood")
	h._show_tile(_tile(30, 30))
	await h._settle()
	h._assert_hud("a different pick closes it", not _jobs().is_open())
	await _open(band, "wood")
	tile = h._hud._selection.tile_info()
	h._assert_hud("opening keeps what is picked", _jobs().is_open() and int(tile.get("x", -1)) == 30)
	h._assert_hud("the job has no heading arrows", not (h._hud._landpanel._facts as Dictionary).has("heading_step"))
	_jobs().open_big()
	await h._settle()
	h._hud.close_job_big()
	h._assert_hud("closing the big view leaves the job", _jobs().is_open() and not _jobs().is_big_open())
	var gone := _band()
	gone["band_orders"] = []
	h._hud.update_band_alerts([gone])
	h._hud._drawercompose.orders.note_job_data()
	await h._settle()
	h._assert_hud("an order that is gone closes the job", not _jobs().is_open())
	await _open(gone, "wood")
	h._assert_hud("…and does not open", not _jobs().is_open())


# ---- a place ------------------------------------------------------------------

func _places_link() -> void:
	var band := _band()
	await _stand(band)
	await _open(band, "wood")
	_jobs().open_big()
	await h._settle()
	var rows: Array = JobModelKind.place_rows(_jobs()._gathered)
	h._assert_hud("a place is named for its ground (%s)" % [rows.map(func(r: Dictionary) -> String: return r["name"])],
		rows.size() == 2 and rows[0]["name"] == "Karst Highland" and rows[1]["name"] == "Mixed Woodland")
	var links: Array = _jobs().view.section(Job.S_PLACES).find_child("Rows", true, false).find_children(
		"*", "Button", true, false)
	h._assert_hud("…with how far it is beside it (%s)" % [rows.map(func(r: Dictionary) -> String: return r["aside"])],
		rows.all(func(r: Dictionary) -> bool: return String(r["aside"]) != ""))
	h._assert_hud("…and is a link", links.size() == 2)
	if links.is_empty():
		return
	(links[0] as Button).pressed.emit()
	await h._settle()
	await h._save("job_kind_place")
	h._assert_hud("the link picks the hex and opens that place's job (%s)" % _jobs().subject_key(),
		_jobs().subject_key().ends_with(":wood") and not _jobs().subject_key().begins_with(Job.KIND_SUBJECT))
	var order_word: Dictionary = {}
	for quiet: Dictionary in _model().get("quiet", []):
		if String((quiet.get("action", {}) as Dictionary).get(Job.OP, "")) == Job.OP_ORDER:
			order_word = quiet
	h._assert_hud("…which says who sends them (%s)" % [order_word.get("text")], not order_word.is_empty())
	if order_word.is_empty():
		return
	_jobs().on_action(order_word["action"])
	await h._settle()
	h._assert_hud("those words come back to the kind (%s)" % _jobs().subject_key(),
		_jobs().is_open() and _jobs().subject_key() == "%s%d:wood" % [Job.KIND_SUBJECT, int(band["entity"])])


func _no_and_many_places() -> void:
	var empty := _band()
	empty["labor_assignments"] = []
	await _stand(empty)
	await _open(empty, "wood")
	h._assert_hud("no places: 0, and still a `See all`", _col("places").get("figure") == "0"
		and not (_col("places").get("links", []) as Array).is_empty())
	_jobs().open_big()
	await h._settle()
	await h._save("job_kind_no_places")
	h._assert_hud("…the big view says how the order holds",
		JobReadout.has_text(_jobs().view, "toward 30."))
	var many := _band()
	for i in range(MANY_PLACES - 2):
		(many["labor_assignments"] as Array).append(_orders._row("extract", 30 + i, 20, 2, "wood", true,
			{"material": "wood", "material_yield": [{"material_id": "wood", "amount": 0.3}]}))
	await _stand(many)
	await _open(many, "wood")
	_jobs().open_big()
	await h._settle()
	await h._save("job_kind_many_places")
	h._assert_hud("fourteen places, a row each", _col("places").get("figure") == str(MANY_PLACES)
		and _jobs().view.section(Job.S_PLACES).find_child("Rows", true, false).get_child_count() == MANY_PLACES)
	await _idle_places_fold()


## Places nobody works stand after the worked ones, nearest first, and fold behind one link.
func _idle_places_fold() -> void:
	var many := _band()
	for i in range(MANY_PLACES - 2):
		(many["labor_assignments"] as Array).append(_orders._row("extract", 30 + i, 20, 0, "wood", true,
			{"material": "wood"}))
	await _stand(many)
	await _open(many, "wood")
	_jobs().open_big()
	await h._settle()
	await h._save("job_kind_idle_places")
	var section: Control = _jobs().view.section(Job.S_PLACES)
	var box: Node = section.find_child("Rows", true, false)
	var fold := section.find_child("Fold", true, false) as Button
	var drawn := box.get_child_count()
	h._assert_hud("the panel says how many places are worked (%s)" % _col("places").get("side"),
		_col("places").get("side") == Job.PLACES_WORKED % 2)
	h._assert_hud("idle places fold past %d rows (%d drawn, `%s`)" % [Job.PLACES_SHOWN, drawn, fold.text],
		drawn == Job.PLACES_SHOWN and fold.visible
		and fold.text == Job.PLACES_MORE % (MANY_PLACES - Job.PLACES_SHOWN))
	var hands: Array = JobModelKind.place_rows(_jobs()._gathered).map(
		func(row: Dictionary) -> int: return int(row["hands"]))
	var falling := hands.duplicate()
	falling.sort()
	falling.reverse()
	h._assert_hud("the worked places come first (%s)" % [hands], hands == falling and hands[0] > 0)
	fold.pressed.emit()
	await h._settle()
	h._assert_hud("the link shows them all, and folds them again (`%s`)" % fold.text,
		box.get_child_count() == MANY_PLACES and fold.text == Job.PLACES_FEWER)
	fold.pressed.emit()
	await h._settle()
	h._assert_hud("…folded again", box.get_child_count() == Job.PLACES_SHOWN)
	var foot := ScreenLayout.TEXT_HEIGHT - (HudLandPanelVocab.COLUMN_TOP - HudLandPanelVocab.CONTENT_TEXT_TOP)
	for column: Control in h._hud._landpanel.view._columns:
		if column.visible:
			h._assert_hud("a job's column ends above the panel's foot (%.0f of %.0f)"
				% [column.get_combined_minimum_size().y, foot], column.get_combined_minimum_size().y <= foot)


# ---- shown before the answer --------------------------------------------------

## An answer from the server with the job left open.
func _answer(band: Dictionary) -> void:
	h._hud.update_band_alerts([band])
	await h._settle()


func _run_by() -> String:
	return JobReadouts.run_by_value(_jobs().view)


func _priority_word() -> String:
	return String((_model()["front"] as Dictionary)["priority_word"])


func _shown_at_once() -> void:
	var led := _band(true)
	await _stand(led)
	await _open(led, "wood")
	_jobs().open_big()
	await h._settle()
	var leader := _run_by()
	h._assert_hud("`Run by` can be stepped", JobReadouts.press_run_by(_jobs().view))
	await h._settle()
	h._assert_hud("`Run by` shows the press before any answer (%s, was %s)" % [_run_by(), leader],
		leader != Job.RUN_BY_YOU and _run_by() == Job.RUN_BY_YOU)
	h._assert_hud("…and steps back before it too", JobReadouts.press_run_by(_jobs().view))
	await h._settle()
	h._assert_hud("…to the leader (%s)" % _run_by(), _run_by() == leader)
	h._assert_hud("…having sent both (%s)" % [_lines], _lines.size() == 2 and String(_lines[0]).contains("wood release")
		and String(_lines[1]).contains("wood claim"))
	await _answer(_band(false))
	h._assert_hud("the first press's answer does not show over the second (%s)" % _run_by(), _run_by() == leader)
	await _answer(_band(true))
	h._assert_hud("…and the second's agrees (%s)" % _run_by(), _run_by() == leader)
	JobReadouts.press_run_by(_jobs().view)
	await h._settle()
	await _answer(_band(true))
	h._assert_hud("a refused press goes back (%s)" % _run_by(), _run_by() == leader)
	var was := _priority_word()
	var level := "high" if was != "High" else "low"
	h._assert_hud("the order's priority can be stepped (%s)" % was,
		JobReadouts.press_action(_jobs().view, JobModel.action(Job.OP_PRIORITY, {"level": level})))
	await h._settle()
	h._assert_hud("…and shows the press before any answer (%s)" % _priority_word(), _priority_word().to_lower() == level)
	await _answer(_band(true))
	h._assert_hud("…and goes back where it is refused (%s)" % _priority_word(), _priority_word() == was)
	_jobs().close_big()
	await h._settle()
	_lines = []


# ---- rows as the wire sends them ----------------------------------------------

func _wire_shapes() -> void:
	var band := _band()
	for row: Dictionary in band["labor_assignments"]:
		row.erase("herd_id")
	await _stand(band)
	await _open(band, "food")
	var herds: Array = JobModelKind.place_rows(_jobs()._gathered).map(func(r: Dictionary) -> String: return r["name"])
	h._assert_hud("a herd named by `fauna_id` alone still has its name (%s)" % [herds],
		not herds.is_empty() and herds.all(func(n: String) -> bool: return n != ""))
	var idle := _band()
	for row: Dictionary in idle["labor_assignments"]:
		row.erase("material_yield")
		row["actual_yield"] = 0.0
	idle["band_orders"][3]["take"] = 0.0
	await _stand(idle)
	await _open(idle, "wood")
	var said: Array = JobModelKind.place_rows(_jobs()._gathered).map(func(r: Dictionary) -> String: return r["take"])
	h._assert_hud("a take of 0 is left out, on the places (%s) and in the total (%s)"
		% [said, JobModelKind.take_words(_jobs()._gathered["facts"])],
		said.all(func(t: String) -> bool: return t == "") and JobModelKind.take_words(_jobs()._gathered["facts"]) == "")
	var slow := _band()
	slow["band_orders"][3].merge({"limit": "land", "land_gives": 0.7, "refill_wanted": 4, "refill_heads": 2, "on_hand": 8.0}, true)
	await _stand(slow)
	await _open(slow, "wood")
	var note := String(_col("hands").get("note", ""))
	var labels: Array = h.get_tree().root.find_children("*", "Label", true, false).filter(
		func(l: Label) -> bool: return l.is_visible_in_tree() and l.text == note) if note != "" else []
	h._assert_hud("a long state line is drawn whole (`%s`)" % note, labels.size() == 1 and note.begins_with("Refilling slowly")
		and (labels[0] as Label).get_visible_line_count() == (labels[0] as Label).get_line_count())


# ---- another band's order, and a dig the leader runs ----------------------------

func _on_command(p: Dictionary, formatter: Callable) -> void:
	_lines.append(String(formatter.call(p).get("line", "")))


func _another_bands_order() -> void:
	var first := _band()
	var second := _band()
	second.merge({"entity": int(first["entity"]) + 1, "band_id": int(first["band_id"]) + 1, "name": "Bram",
		"id": "Bram", "current_x": int(first["current_x"]) + 9}, true)
	await _stand(first)
	h._hud.update_band_alerts([first, second])
	await h._settle()
	# What the Band panel is showing.
	h._hud._band_labor.set_panel_band(first)
	await _open(second, "food")
	var places: Array = _jobs()._gathered.get("places", [])
	var said: Array = []
	var wanted: Array = []
	for place: Dictionary in places:
		var row: Dictionary = place["row"]
		var herd: Dictionary = place["herd"]
		var camp := SourceForecast.band_tile(second)
		var at := Vector2i(int(herd.get("x", row.get("target_x", -1))), int(herd.get("y", row.get("target_y", -1))))
		said.append(int(place["away"]))
		wanted.append(-1 if at.x < 0 else SourceForecast.hex_distance_wrapped(camp.x, camp.y, at.x, at.y,
			h._hud._band_labor.grid_width(), h._hud._band_labor.wrap_horizontal()))
	h._assert_hud("the panel shows the first band", int(h._hud._band_labor.panel_band()["entity"]) == int(first["entity"]))
	h._assert_hud("another band's order measures its places from that band's camp (%s, wanted %s)" % [said, wanted],
		not said.is_empty() and said == wanted)
	h._hud._band_labor.set_panel_band({})


func _dig(led: bool, row: Dictionary = {}) -> Dictionary:
	var dig := {"kind": "extract", "workers": 5, "workers_needed": 5, "max_workers": 0, "material": "stone",
		"target_x": _workings.WORKING_TILE_X, "target_y": _workings.WORKING_TILE_Y, "floor": 0.0,
		"actual_yield": 0.0, "sustainable_yield": 0.0}
	if led:
		dig.merge({"chief_owned": true, "order_kind": "stone"}, true)
	dig.merge(row, true)
	var band := _band()
	band["current_x"] = _workings.WORKING_TILE_X
	band["current_y"] = _workings.WORKING_TILE_Y
	band["labor_assignments"] = [dig]
	return band


func _open_dig(band: Dictionary, working: Dictionary) -> void:
	await _stand(band)
	h._hud.update_deposits([working])
	h._show_tile(_workings._workings_tile([working]))
	await h._settle()
	h._hud._jobs.open(h._hud._drawercompose.deposit.deposit_subject_key(working))
	await h._settle()
	_lines = []


func _improve_link() -> Dictionary:
	var links: Array = _col("improve").get("links", [])
	return {} if links.is_empty() else links[0]


func _dig_taken_back() -> void:
	var assign := _on_command.bind(MAIN_SCRIPT.format_assign_labor)
	var improve := _on_command.bind(MAIN_SCRIPT.format_improvement)
	var unqueue := _on_command.bind(MAIN_SCRIPT.format_unqueue)
	h._hud.assign_labor_requested.connect(assign)
	h._hud.improvement_requested.connect(improve)
	h._hud.unqueue_requested.connect(unqueue)
	var working: Dictionary = _workings._stone_working(_workings.STONE_TAKE)
	var at := "%d %d" % [_workings.WORKING_TILE_X, _workings.WORKING_TILE_Y]
	# The crafts a working's rungs ask for, put back after.
	var known: Dictionary = h._hud._topbar.faction_tracks(HudConst.PLAYER_FACTION_ID)
	h._hud.update_intensification([{"faction": HudConst.PLAYER_FACTION_ID,
		"knowledges": _workings._knowledge(_workings.KNOWLEDGE_LEARNED)}])

	await _open_dig(_dig(true), working)
	var build := _improve_link()
	h._assert_hud("a working the leader runs offers Build (%s)" % build.get("text", ""),
		String(build.get("text", "")) == Job.BUILD)
	if not build.is_empty():
		_jobs().on_action(build["action"])
		await h._settle()
	var job_line := " | ".join(PackedStringArray(_lines))
	await _open_dig(_dig(true), working)
	h._hud._rungcard.declare_deposit(_dig(true), working, String(build.get("action", {}).get("verb", "")))
	var card_line := " | ".join(PackedStringArray(_lines))
	h._assert_hud("…with the rung card's line (%s / %s)" % [job_line, card_line],
		job_line != "" and job_line == card_line)
	await _open_dig(_dig(true, {"improvement": "quarry"}), _workings._queued_stone_working())
	var cancel := _improve_link()
	h._assert_hud("a working the leader is building offers Cancel (%s)" % cancel.get("text", ""),
		String(cancel.get("text", "")) == Job.CANCEL)
	if not cancel.is_empty():
		_jobs().on_action(cancel["action"])
		await h._settle()
	var cancelled := " | ".join(PackedStringArray(_lines))
	h._assert_hud("…which sends unqueue (%s)" % cancelled, cancelled == "unqueue 0 %s stone" % at)

	await _open_dig(_dig(true), working)
	_jobs().on_action(JobModel.action(Job.OP_RELEASE))
	await h._settle()
	# The server writes the crew the leader had as the row's Max.
	h._hud.update_band_alerts([_dig(false, {"max_workers": 5})])
	await h._settle()
	_lines = []
	_jobs().on_action(JobModel.action(Job.OP_KIT, {"id": BandFx.KIT_ID_NONE}))
	await h._settle()
	var kit_line := " | ".join(PackedStringArray(_lines))
	h._assert_hud("a dig of 5 taken back keeps 5 under a kit press (%s)" % kit_line,
		kit_line == "assign_labor 0 %d extract %s stone 5 kit none" % [int(_dig(false)["band_id"]), at])

	h._hud.assign_labor_requested.disconnect(assign)
	h._hud.improvement_requested.disconnect(improve)
	h._hud.unqueue_requested.disconnect(unqueue)
	h._hud.update_deposits([])
	h._hud.update_intensification([{"faction": HudConst.PLAYER_FACTION_ID, "knowledges": known}])
