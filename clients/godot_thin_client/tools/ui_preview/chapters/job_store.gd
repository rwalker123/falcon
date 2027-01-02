extends RefCounted

## A STORE'S, A RACK'S AND A MONUMENT'S JOB (`tile:<x>,<y>:<branch>`): what stands there, looked after,
## unkept, falling in or being built, the goods and their goals, and the first build on bare ground.
## Every press's command string is literal.
##
## One chapter of the `ui_preview` state walk, appended last so no existing frame moves. The fixtures
## are `logistics_fetch`'s.

## The checkpoints this chapter owes the walk, as a floor (`ui_preview.gd`, `CHAPTER_EXPECTED_CHECKPOINTS`).
const EXPECTED_CHECKPOINTS := 108

const Fx := preload("res://tools/ui_preview/chapters/logistics_fetch.gd")
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")
const JobReadout := preload("res://tools/ui_preview/job_readouts.gd")
const Job := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const BAND_PANEL_RESERVER := &"band_panel"
## The smallest window the job is held to, and the widest.
const SMALL_CANVAS := Vector2i(1280, 800)
const WIDE_CANVAS := Vector2i(3840, 1050)

var h
var _fx
var _lines: Array[String] = []


func run(harness) -> void:
	h = harness
	_fx = Fx.new()
	_fx.h = harness
	for child in h.get_children():
		if child is BandCityPanel:
			child.queue_free()
	await h.get_tree().process_frame
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	panel.reservation_changed.connect(func(edge: int, size: float) -> void:
		MAIN_SCRIPT.push_hud_strip(h._hud, BAND_PANEL_RESERVER, edge, size,
			MAIN_SCRIPT.band_dock_overlays_hud(edge, size, h._hud, panel)))
	h._hud.set_band_city_panel(panel)
	# A dock change is what reports the strip to the HUD, whatever edge an earlier chapter left saved.
	panel.set_dock(SIDE_LEFT)
	panel.set_dock(SIDE_BOTTOM)
	await h._settle()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()
	# An orb popover left up would take the first press.
	h._hud.turn_orb._close_popover()
	_set_catalog(false)
	var weights: Array = [{"id": "hide", "carry_weight": Fx.HIDE_WEIGHT}]
	for good in _fx._twenty_goods():
		if good != "hide":
			weights.append({"id": good, "carry_weight": 1.0})
	for good in Fx.EXTRA_MATERIALS:
		weights.append({"id": good, "carry_weight": 1.0})
	MaterialCarry.set_catalogue(weights)
	MaterialCarry.set_item_weight(Fx.ITEM_WEIGHT)
	h._hud.alert_focus_requested.connect(_on_focus)
	_connect_commands()

	await _looked_after()
	await _unkept_and_owners()
	await _falling_and_nobodys()
	await _building()
	await _monument_and_foreign()
	await _goals()
	await _full_list()
	await _first_builds()
	await _doors_and_ways_back()
	await _sizes()

	h._hud.alert_focus_requested.disconnect(_on_focus)
	_disconnect_commands()
	h._hud._jobs.close()
	h._hud.release_selection()
	h._hud.update_tile_improvements([])
	_set_catalog(false)
	await h._settle()


func _set_catalog(monument: bool) -> void:
	var rungs: Array = _fx._rungs()
	var branches: Array = [
		{"branch": Fx.FOOD_BRANCH, "area": "food", "source_kind": "tile", "label": "Food stores"},
		{"branch": Fx.GOODS_BRANCH, "area": "food", "source_kind": "tile", "label": "Goods stores"},
	]
	if monument:
		rungs.append(_fx._rung("belief:gathering_ground", Fx.BELIEF_BRANCH, 1, "Gathering ground", "", ""))
		var raised: Dictionary = _fx._rung("belief:monument", Fx.BELIEF_BRANCH, 2, "Monument", "raise",
			"belief:gathering_ground")
		raised["min_belief"] = Fx.SACRED_BELIEF
		rungs.append(raised)
		branches.append({"branch": Fx.BELIEF_BRANCH, "area": "belief", "source_kind": "tile", "label": "Sacred site"})
	h._hud.update_ladder_rungs(rungs)
	h._hud.update_ladder_branches(branches)


# ---- commands -----------------------------------------------------------------

var _taps: Dictionary = {}

func _connect_commands() -> void:
	_taps = {
		"tribe_command_requested": func(p: Dictionary) -> void:
			_lines.append(String(MAIN_SCRIPT.format_tribe_command(p).get("line", ""))),
		"stop_labor_requested": func(p: Dictionary) -> void:
			_lines.append(String(MAIN_SCRIPT.format_stop_labor(p).get("line", ""))),
		"assign_labor_requested": func(p: Dictionary) -> void:
			_lines.append(String(MAIN_SCRIPT.format_assign_labor(p).get("line", ""))),
		"improvement_requested": func(p: Dictionary) -> void:
			_lines.append(String(MAIN_SCRIPT.format_improvement(p, h._hud.ladder_rungs()).get("line", ""))),
		"supply_command_requested": func(p: Dictionary) -> void:
			_lines.append(String(MAIN_SCRIPT.format_supply_command(p).get("line", ""))),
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


# ---- standing up a hex and its job --------------------------------------------

## The map's part: a focused hex is shown.
func _on_focus(x: int, y: int) -> void:
	h._show_tile(_tile(x, y))


func _tile(x: int, y: int) -> Dictionary:
	return {"x": x, "y": y, "terrain_label": "Alluvial Plain", "tags_text": "none", "visibility_state": "active",
		"habitability": 0.5, "temperature": 12.0, "relative_height": 6, "belief": Fx.SACRED_BELIEF + 1.0}


## `bands` and the `rows` of improvements published, the hex picked, nothing open.
func _stand(bands: Array, rows: Array, x: int = Fx.HOUSE_X, y: int = Fx.HOUSE_Y) -> void:
	h._hud._jobs.close()
	h._hud.release_selection()
	h._hud._supply.close_supply_sheet()
	# A crew a press sent is held as pending until the sim answers; each state starts from the published rows.
	h._hud._band_labor._pending_labor.clear()
	_publish(bands, rows)
	h._hud._bandpanel.render_band(bands[0])
	h._show_tile(_tile(x, y))
	await h._settle()
	_lines = []


func _publish(bands: Array, rows: Array, turn: int = 1) -> void:
	_fx._stage(bands, rows)
	h._hud._supply.refresh(bands, turn)


func _open(branch: String = Fx.GOODS_BRANCH) -> void:
	h._hud._drawercompose.open_tile_job(h._hud._selection.tile_info(), branch)
	await h._settle()


## The job with its big view up.
func _open_big(branch: String = Fx.GOODS_BRANCH) -> void:
	await _open(branch)
	h._hud._jobs.open_big()
	await h._settle()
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


func _cols() -> Array:
	return (_model().get("columns", []) as Array).map(func(c: Dictionary) -> String: return String(c["id"]))


func _verbs() -> Array:
	return (_model().get("verbs", []) as Array).map(func(v: Dictionary) -> String: return String(v["word"]))


func _verb(word: String) -> Dictionary:
	for verb: Dictionary in _model().get("verbs", []):
		if String(verb["word"]) == word:
			return verb
	return {}


func _quiet() -> Array:
	return (_model().get("quiet", []) as Array).map(func(q: Dictionary) -> String: return String(q["text"]))


func _section(kind: String) -> Dictionary:
	for section: Dictionary in _model().get("sections", []):
		if String(section[Job.KIND]) == kind:
			return section
	return {}


func _goods() -> Array:
	return (_section(Job.S_GOODS).get("rows", []) as Array).map(func(r: Dictionary) -> String: return String(r["good"]))


func _good_row(good: String) -> Dictionary:
	for row: Dictionary in _section(Job.S_GOODS).get("rows", []):
		if String(row["good"]) == good:
			return row
	return {}


func _buttons(root: Node, word: String, out: Array = []) -> Array:
	if root is Button and (root as Button).text == word and (root as Button).is_visible_in_tree():
		out.append(root)
	for child in root.get_children():
		_buttons(child, word, out)
	return out


## The heading's button for `word`, as drawn.
func _heading(word: String) -> Button:
	var found := _buttons(h._hud._landpanel.view, word)
	return found[0] if not found.is_empty() else null


## Only what the view shows: it pools its sections and hides the ones this job has none of.
func _metas(meta: String) -> Array:
	return _fx._find_all_meta(_jobs().view, meta).filter(
		func(node: Node) -> bool: return (node as CanvasItem).is_visible_in_tree())


func _meta_of(meta: String, good: String) -> Control:
	for node in _metas(meta):
		if String((node as Node).get_meta(meta)) == good:
			return node as Control
	return null


func _scroll_of(node: Control) -> ScrollContainer:
	var parent: Node = node.get_parent()
	while parent != null and not (parent is ScrollContainer):
		parent = parent.get_parent()
	return parent as ScrollContainer


func _click(control: Control, shift: bool = false) -> void:
	var at := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), control.get_global_rect().get_center())
	InputProbe.hover(h.get_viewport(), at)
	InputProbe.press_left(h.get_viewport(), at, shift)
	await h.get_tree().process_frame
	InputProbe.release_left(h.get_viewport(), at, shift)
	await h._settle()


## A real press on a goods row's control, scrolled into sight first.
func _press_goods(meta: String, good: String, shift: bool = false) -> void:
	var control := _meta_of(meta, good)
	if control == null:
		h._assert_hud("goods: %s has a `%s` press" % [good, meta], false)
		return
	_jobs().view.show_control(control)
	await h._settle()
	await _click(_meta_of(meta, good), shift)


## A real press on a heading verb.
func _press_heading(word: String) -> void:
	var button := _heading(word)
	h._assert_hud("the heading draws `%s`" % word, button != null)
	if button != null:
		await _click(button)


## Every visible label of the big view under the smallest size.
func _small_labels() -> Array:
	return _jobs().view.find_children("*", "Label", true, false).filter(func(label: Node) -> bool:
		return (label as Label).is_visible_in_tree() and (label as Label).get_theme_font_size("font_size") < LookStyle.MIN_FONT_SIZE)


# ---- fixtures -----------------------------------------------------------------

func _work(workers: int = 1) -> Dictionary:
	return {"x": Fx.HOUSE_X, "y": Fx.HOUSE_Y, "branch": Fx.GOODS_BRANCH, "target_rung": "", "priority": "normal",
		"bands": [Fx.ASHFELL], "workers": workers}


func _tribe_band(works: bool = true, led: bool = true) -> Dictionary:
	var band: Dictionary = _fx._ashfell(_fx._refs(), true, led)
	band["tribe_works"] = [_work()] if works else []
	return band


func _own_crew(band: Dictionary) -> Dictionary:
	band["labor_assignments"] = [{"kind": "tile", "branch": Fx.GOODS_BRANCH, "target_x": Fx.HOUSE_X,
		"target_y": Fx.HOUSE_Y, "workers": 2, "for_tribe": false, "max_workers": 0}]
	return band


func _raising(builders: int = 2) -> Dictionary:
	# The countdown the sim publishes for a build with hands on it; with none it has no estimate.
	return _fx._house({"builders_staffed": builders, "build_turns_remaining": 3 if builders > 0 else -1, "store_capacity": 0.0, "stored_weight": 0.0, "stored_goods": [], "current_rung": "goods_stores:unstored",
		"is_queued": true, "build_destination_rung": "goods_stores:storehouse", "build_fraction": 0.4,
		"turns_until_lost": -1, "builders_cap": Fx.BUILD_CREW_CAP, "upkeep_workers_needed": 0,
		"has_owner_tribe": true, "owner_tribe": Fx.TRIBE_ID, "open_to_people": false})


# ---- looked after -------------------------------------------------------------

func _looked_after() -> void:
	var band := _tribe_band()
	var store: Dictionary = _fx._full_store()
	store["turns_until_lost"] = -1
	store["turns_if_unkept"] = Fx.TURNS_IF_UNKEPT
	store["sheltered_weight"] = Fx.SHELTERED_WEIGHT
	(store["stored_goods"] as Array).append({"good": Fx.BENCH_TOOL, "group": "kit", "amount": 1.0})
	for entry in store["stored_goods"]:
		if entry["good"] == "hide":
			entry["sheltered"] = 6.0
		elif entry["good"] == "spears":
			entry["sheltered"] = 10.0
	(store["stored_goods"] as Array).append({"good": "ember", "group": "material", "amount": 4.0, "sheltered": 4.0})
	(store["stored_goods"] as Array).append({"good": "salt", "group": "material", "amount": 5.0, "sheltered": 5.0})
	h._hud._supply.set_bench_tools([{"id": "flax", "tool_item_id": Fx.BENCH_TOOL}, {"id": "stone", "tool_item_id": ""}])
	await _stand([band, _fx._neighbour()], [store])
	await _open()
	await h._save("job_store")
	h._assert_hud("a tribe's store opens as a job named for what it is (%s)" % _model().get("title", ""),
		String(_model().get("title", "")) == "Storehouse" and _jobs().subject_key() == "tile:%d,%d:%s" % [Fx.HOUSE_X, Fx.HOUSE_Y, Fx.GOODS_BRANCH])
	h._assert_hud("…the quiet words: the ground, who keeps it, who may use it (%s)" % str(_quiet()),
		_quiet() == ["Alluvial plain", "%s looks after it" % Fx.TRIBE_NAME, "open to the tribe's bands in reach"])
	h._assert_hud("…Fetch then Stop (%s)" % str(_verbs()), _verbs() == ["Fetch", "Stop"])
	h._assert_hud("…Stop says what is lost",
		String(_verb("Stop")["tooltip"]) == "Nobody will work here. It falls in after about 33 turns, and what's inside is lost.")
	h._assert_hud("…Holds `190 of 200` with its bar (%s)" % str(_col("holds")),
		String(_col("holds").get("figure", "")) == "190" and String(_col("holds").get("side", "")) == "of 200"
		and not (_col("holds").get("bar", {}) as Dictionary).is_empty())
	h._assert_hud("…Hands `1 of %d it needs` (%s)" % [Fx.UPKEEP_WORKERS, str(_col("hands"))],
		String(_col("hands").get("figure", "")) == "1" and String(_col("hands").get("side", "")) == "of %d it needs" % Fx.UPKEEP_WORKERS)
	h._assert_hud("…and no Who column: nothing to pick (%s)" % str(_cols()), not _cols().has("who"))
	_jobs().open_big()
	await h._settle()
	await h._settle()
	await h._save("job_store_big")
	var kept := _metas(HudStoresVocab.STORE_PAGE_SHELTERED_META)
	h._assert_hud("the big view says it also keeps the bands' own goods, its hover listing them (%s)" % str(kept.size()),
		kept.size() == 1 and (kept[0] as Label).text == "Also keeping your bands' own goods: 56"
		and (kept[0] as Label).tooltip_text.begins_with("Spears 10, Hide 6"))
	h._assert_hud("a mixed good's count leaves out the bands' own part (hide %s, spears %s)"
			% [_good_row("hide").get("count", ""), _good_row("spears").get("count", "")],
		String(_good_row("hide").get("count", "")) == "24 held" and String(_good_row("spears").get("count", "")) == "19 held")
	h._assert_hud("an only-sheltered good has its row at `0 held`",
		String(_good_row("salt").get("count", "")) == "0 held" and String(_good_row("ember").get("count", "")) == "0 held")
	var improvement: Dictionary = _jobs().facts().get("improvement", {})
	h._assert_hud("what Fetch can take reads the same (%s)" % str(SupplyPlan.held_goods(improvement)),
		SupplyPlan.held_of(improvement, "hide") == 24 and SupplyPlan.held_of(improvement, "spears") == 19
		and SupplyPlan.held_of(improvement, "salt") == 0 and not SupplyPlan.held_goods(improvement).has("salt"))
	h._assert_hud("…and so does the card's hover list of goods",
		HudWorkVocab.stored_goods_lines(improvement).has("Hide 24") and not HudWorkVocab.stored_goods_lines(improvement).any(
			func(line: String) -> bool: return line.begins_with("Salt") or line.begins_with("Ember")))
	h._assert_hud("a bench tool lying in the store is a row with no stepper",
		not _good_row(Fx.BENCH_TOOL).is_empty() and String(_good_row(Fx.BENCH_TOOL).get("control", "x")) == ""
		and _meta_of("store_goal_more", Fx.BENCH_TOOL) == null)
	h._assert_hud("nothing in the big view is under 18 px", _small_labels().is_empty())
	_jobs().close_big()
	await h._settle()
	_lines = []
	await _press_heading("Stop")
	_lines_are(["tribe_work 0 %d stop %s %d %d" % [Fx.ASHFELL, Fx.GOODS_BRANCH, Fx.HOUSE_X, Fx.HOUSE_Y]],
		"Stop on a tribe's store sends the tribe stop line")
	h._assert_hud("…and the job stays open", _jobs().is_open())
	# Fetch opens the Supply sheet over the job; closing it returns to the job.
	await _stand([band, _fx._neighbour()], [store])
	await _open()
	await _press_heading("Fetch")
	h._assert_hud("Fetch opens the Supply sheet on the store", h._hud.is_supply_sheet_open() and _jobs().is_open())
	h._hud.close_supply_sheet()
	await h._settle()
	h._assert_hud("…and closing it returns to the job", _jobs().is_open() and not h._hud.is_supply_sheet_open())


# ---- unkept, and whose it is --------------------------------------------------

func _unkept_and_owners() -> void:
	var store: Dictionary = _fx._full_store()
	store["turns_until_lost"] = -1
	await _stand([_tribe_band(false), _fx._neighbour()], [store])
	await _open()
	await h._save("job_store_unkept")
	h._assert_hud("nobody on a tribe's store: `Send workers`, no Stop, no pick (%s / %s)" % [str(_verbs()), str(_cols())],
		_verbs() == ["Fetch", "Send workers"] and not _cols().has("who")
		and String(_verb("Send workers")["tooltip"]) == HudStoresVocab.STORE_PAGE_SEND_WORKERS_TIP
		and _quiet()[1] == "%s's, nobody looks after it" % Fx.TRIBE_NAME)
	await _press_heading("Send workers")
	_lines_are(["tribe_work 0 %d %s %d %d" % [Fx.ASHFELL, Fx.GOODS_BRANCH, Fx.HOUSE_X, Fx.HOUSE_Y]],
		"Send workers on a tribe's store sends the `tribe_work` line")
	# A band's own store: held only (no goals).
	var own: Dictionary = _fx._house({"has_store_owner": true, "store_owner_band": Fx.ASHFELL, "store_in_reach": true,
		"turns_until_lost": -1})
	await _stand([_own_crew(_fx._ashfell(_fx._refs())), _fx._neighbour()], [own])
	await _open_big()
	h._assert_hud("a band's own store: the band keeps it, its goods listed with no goals (%s)" % str(_quiet()),
		_quiet()[1] == "Ashfell looks after it" and not _goods().is_empty() and _metas("store_goal_more").is_empty()
		and _metas("store_goal_any").is_empty() and _metas("store_goal_value").all(
			func(n: Node) -> bool: return String(n.get_meta("store_goal_value")) == ""))
	h._assert_hud("…no sheltered line where nothing is sheltered, and Stop with no figure drops the number",
		_metas(HudStoresVocab.STORE_PAGE_SHELTERED_META).is_empty()
		and String(_verb("Stop")["tooltip"]) == "Nobody will work here. It falls in, and what's inside is lost.")
	_jobs().close_big()
	await h._settle()
	await _press_heading("Stop")
	_lines_are(["stop_labor 0 %d %s %d %d" % [Fx.ASHFELL, Fx.GOODS_BRANCH, Fx.HOUSE_X, Fx.HOUSE_Y]],
		"Stop on a band's own store sends `stop_labor`")
	await _stand([_fx._ashfell(_fx._refs()), _fx._neighbour()], [own])
	await _open()
	await _press_heading("Send workers")
	_lines_are(["assign_labor 0 %d tile %s %d %d 0" % [Fx.ASHFELL, Fx.GOODS_BRANCH, Fx.HOUSE_X, Fx.HOUSE_Y]],
		"Send workers on a band's own store sends the no-limit crew line")
	# The owner, not the panel's band.
	var theirs: Dictionary = _fx._house({"has_store_owner": true, "store_owner_band": Fx.THORNHOLLOW,
		"store_in_reach": true, "turns_until_lost": -1})
	await _stand([_fx._ashfell(_fx._refs()), _fx._neighbour()], [theirs])
	await _open()
	await _press_heading("Send workers")
	_lines_are(["assign_labor 0 %d tile %s %d %d 0" % [Fx.THORNHOLLOW, Fx.GOODS_BRANCH, Fx.HOUSE_X, Fx.HOUSE_Y]],
		"Send workers on the neighbour's store addresses the owner band")


# ---- falling in, and nobody's -------------------------------------------------

func _falling_and_nobodys() -> void:
	var falling: Dictionary = _fx._house({"turns_until_lost": 12})
	await _stand([_fx._ashfell(_fx._refs()), _fx._neighbour()], [falling])
	await _open()
	await h._save("job_store_falling")
	var state: Array = (_model().get("quiet", []) as Array).filter(
		func(q: Dictionary) -> bool: return String(q["text"]) == "falls in, 12 turns left")
	h._assert_hud("a store falling in says so among the quiet words, in red (%s)" % str(_quiet()),
		state.size() == 1 and state[0].get("tone") == LookStyle.Tone.DANGER)
	h._assert_hud("a nobody's store: `Take over`, `Nobody's`, and a pick of who (%s / %s)" % [str(_verbs()), str(_cols())],
		_verbs().has("Take over") and not _verbs().has("Send workers") and _quiet()[1] == "Nobody's" and _cols().has("who")
		and String(_verb("Take over")["tooltip"]) == HudStoresVocab.STORE_PAGE_TAKE_OVER_TIP)
	_jobs().open_big()
	await h._settle()
	h._assert_hud("…the big view says why it falls and lists who can take it",
		JobReadout.has_text(_jobs().view, HudWorkVocab.STORE_FALLS_IN_HOVER)
		and not (_section(Job.S_WHO).get("rows", []) as Array).is_empty())
	_jobs().close_big()
	await h._settle()
	await _press_heading("Take over")
	_lines_are(["assign_labor 0 %d tile %s %d %d 0" % [Fx.ASHFELL, Fx.GOODS_BRANCH, Fx.HOUSE_X, Fx.HOUSE_Y]],
		"Take over sends the line for the picked band")
	# The other band, then the tribe, picked from `Who`.
	await _stand([_fx._ashfell(_fx._refs()), _fx._neighbour()], [falling])
	await _open()
	_pick_who("Thornhollow")
	await h._settle()
	_lines = []
	await _press_heading("Take over")
	_lines_are(["assign_labor 0 %d tile %s %d %d 0" % [Fx.THORNHOLLOW, Fx.GOODS_BRANCH, Fx.HOUSE_X, Fx.HOUSE_Y]],
		"…for the band picked on Who")
	await _stand([_tribe_band(false), _fx._neighbour()], [falling])
	await _open()
	_pick_who(Fx.TRIBE_NAME)
	await h._settle()
	_lines = []
	await _press_heading("Take over")
	_lines_are(["tribe_work 0 %d %s %d %d" % [Fx.ASHFELL, Fx.GOODS_BRANCH, Fx.HOUSE_X, Fx.HOUSE_Y]],
		"…and for the picked tribe")
	# People on a nobody's store: Stop alone.
	await _stand([_own_crew(_fx._ashfell(_fx._refs())), _fx._neighbour()], [falling])
	await _open()
	h._assert_hud("a nobody's store with people on it shows Stop and no pick (%s / %s)" % [str(_verbs()), str(_cols())],
		_verbs().has("Stop") and not _verbs().has("Take over") and not _cols().has("who"))


## The `Who` row whose name contains `name`, pressed.
func _pick_who(name: String) -> void:
	for row: Dictionary in _jobs().facts().get("who", []):
		if String(row["name"]).strip_edges().begins_with(name):
			_jobs().on_action(row["action"])
			return
	h._assert_hud("Who lists %s (%s)" % [name, str(_jobs().facts().get("who", []))], false)


# ---- being built --------------------------------------------------------------

func _building() -> void:
	var band := _tribe_band()
	band["tribe_works"] = [_work(2)]
	await _stand([band, _fx._neighbour()], [_raising()])
	await _open()
	await h._save("job_store_building")
	h._assert_hud("a store being built says so and lists no goods (%s / %s)" % [str(_quiet()), str(_cols())],
		_quiet().has("building, 40%") and not _cols().has("holds") and _section(Job.S_GOODS).is_empty())
	await _stand([band, _fx._neighbour()], [_raising(0)])
	await _open()
	h._assert_hud("a build nobody is on reads stalled in the heading, as Improve does (%s)" % str(_quiet()),
		_quiet().has("stalled 40%") and str(_col("improve")).contains("Stalled 40%")
			and not str(_col("improve")).contains(HudSelectionVocab.RUNG_HAZARD_GLYPH))
	await _stand([band, _fx._neighbour()], [_raising()])
	await _open()
	h._assert_hud("…Hands reads the build's crew (%s)" % str(_col("hands")),
		String(_col("hands").get("figure", "")) == "2" and String(_col("hands").get("side", "")) == "building"
		and String(_col("hands").get("note", "")) == "of %d it needs" % Fx.BUILD_CREW_CAP)
	_jobs().open_big()
	await h._settle()
	await h._settle()
	var cancel := JobReadout.button(_jobs().view.section(Job.S_IMPROVE), Job.STOP_BUILDING)
	h._assert_hud("…and Improve offers Stop building", cancel != null)
	_jobs().close_big()
	await h._settle()
	await h._settle()
	var panel_rect: Rect2 = h._hud._landpanel.view.get_global_rect()
	var next: JobRow.Part = h._hud._landpanel.view.job_row().part(JobParts.NEXT)
	h._assert_hud("…and the panel draws what is being built, saying so, above its foot (%s in %s)"
			% [next.get_global_rect() if next else null, panel_rect],
		next != null and String(next.data["label"]).begins_with(Job.NEXT_BUILDING)
			and panel_rect.grow(1.0).encloses(next.get_global_rect()))
	_jobs().open_big()
	await h._settle()
	await h._settle()
	var press := JobReadout.button(_jobs().view.section(Job.S_IMPROVE), Job.STOP_BUILDING)
	if press != null:
		press.pressed.emit()
	await h._settle()
	_jobs().close_big()
	await h._settle()
	_lines_are(["tribe_work 0 %d stop %s %d %d" % [Fx.ASHFELL, Fx.GOODS_BRANCH, Fx.HOUSE_X, Fx.HOUSE_Y]],
		"Cancel on a tribe's build sends the tribe stop line")


# ---- a monument, and another people's store -----------------------------------

func _monument_and_foreign() -> void:
	var foreign: Dictionary = _fx._house({"store_capacity": 0.0, "stored_weight": 0.0, "stored_goods": [],
		"turns_until_lost": -1, "open_to_people": false, "own_people": false})
	await _stand([_fx._ashfell(_fx._refs()), _fx._neighbour()], [foreign])
	await _open()
	h._assert_hud("another people's store is not read as standing: only a first build is offered (%s)" % str(_model().get("title", "")),
		String(_model().get("title", "")) == "New storehouse" and _section(Job.S_GOODS).is_empty())
	_set_catalog(true)
	h._hud._drawercompose._page_who_band = ComposeState.NO_BAND_ENTITY
	var monument := {"tile_x": Fx.HOUSE_X, "tile_y": Fx.HOUSE_Y, "branch": Fx.BELIEF_BRANCH, "current_rung": "belief:monument",
		"is_queued": false, "store_capacity": 0.0, "has_owner_tribe": false, "owner_tribe": 0, "open_to_people": false,
		"turns_until_lost": -1, "own_people": true}
	await _stand([_fx._ashfell(_fx._refs()), _fx._neighbour()], [monument])
	await _open_big(Fx.BELIEF_BRANCH)
	await h._save("job_store_monument")
	h._assert_hud("a standing monument's job has no goods and no Fetch, and takes workers (%s / %s)" % [str(_verbs()), str(_cols())],
		String(_model().get("title", "")) == "Monument" and _section(Job.S_GOODS).is_empty() and not _cols().has("holds")
		and _verbs() == ["Send workers"])
	h._assert_hud("…its picture is its ground", _section(Job.S_PAINTING).get("painting") != HudPaintingVocab.for_store())
	_jobs().close_big()
	await h._settle()
	_lines = []
	await _press_heading("Send workers")
	_lines_are(["assign_labor 0 %d tile %s %d %d 0" % [Fx.ASHFELL, Fx.BELIEF_BRANCH, Fx.HOUSE_X, Fx.HOUSE_Y]],
		"Send workers on a monument sends the no-limit crew line")
	_set_catalog(false)


# ---- the goods and their goals ------------------------------------------------

func _goals() -> void:
	var band: Dictionary = _fx._ashfell(_fx._refs(), true, true)
	await _stand([band, _fx._neighbour()], [_fx._full_store()])
	await _open_big()
	var rows := _goods()
	h._assert_hud("every good has its row, the 20 held first and the goal-only one next (%d)" % rows.size(),
		rows.size() >= 30 and rows.slice(0, 20).all(func(g: String) -> bool: return _fx._twenty_goods().has(g)) and rows[20] == "ember")
	h._assert_hud("an unset goal reads Any, a goal of 0 reads None, a goal reads its number",
		_good_row("spears")["face"] == "Any" and _good_row("wood")["face"] == "None" and _good_row("hide")["face"] == "20"
		and _good_row("ember")["face"] == "5")
	h._assert_hud("the hint says what the number does", String(_section(Job.S_GOODS)["hint"]) == HudStoresVocab.STORE_SHEET_HINT)
	_lines = []
	await _press_goods("store_goal_more", "wood", true)
	_lines_are(["store_goal 0 %d %d %s wood %d" % [Fx.HOUSE_X, Fx.HOUSE_Y, Fx.GOODS_BRANCH, StepControl.step_for(KEY_MASK_SHIFT)]],
		"a Shift-click steps by the big step")
	await _press_goods("store_goal_more", "wood")
	_lines_are(["store_goal 0 %d %d %s wood %d" % [Fx.HOUSE_X, Fx.HOUSE_Y, Fx.GOODS_BRANCH, StepControl.step_for(KEY_MASK_SHIFT) + 1]],
		"the next plain click steps by one")
	await _press_goods("store_goal_more", "spears")
	_lines_are(["store_goal 0 %d %d %s spears 30" % [Fx.HOUSE_X, Fx.HOUSE_Y, Fx.GOODS_BRANCH]],
		"+ from Any lands one step above what is held")
	await _press_goods("store_goal_less", "hide")
	_lines_are(["store_goal 0 %d %d %s hide 19" % [Fx.HOUSE_X, Fx.HOUSE_Y, Fx.GOODS_BRANCH]], "- on a goal of 20 sends 19")
	h._assert_hud("…and the face follows at once", _good_row("hide")["face"] == "19")
	await _press_goods("store_goal_any", "hide")
	_lines_are(["store_goal 0 %d %d %s hide clear" % [Fx.HOUSE_X, Fx.HOUSE_Y, Fx.GOODS_BRANCH]], "Any is the way back")
	h._assert_hud("…and the dock echoes it in words",
		String(MAIN_SCRIPT.format_supply_command({"verb": "store_goal", "faction": 0, "x": Fx.HOUSE_X, "y": Fx.HOUSE_Y,
			"branch": Fx.GOODS_BRANCH, "good": "hide", "clear": true, HudStoresVocab.KEY_BAND_NAME: "Storehouse",
			HudStoresVocab.KEY_GOOD_NAME: "hides"})["message"]) == "Storehouse takes any hides again")
	await _press_goods("store_goal_less", "fibre")
	_lines_are(["store_goal 0 %d %d %s fibre 0" % [Fx.HOUSE_X, Fx.HOUSE_Y, Fx.GOODS_BRANCH]],
		"- from Any on a held good sends None in one press")
	await _press_goods("store_goal_less", "ember")
	for _i in range(6):
		var less := _meta_of("store_goal_less", "ember") as Button
		if less != null and not less.disabled:
			await _press_goods("store_goal_less", "ember")
	h._assert_hud("a goal stepped down to 0 reads None and the - stops there (%s)" % str(_lines.back()),
		not _lines.is_empty() and _lines.back() == "store_goal 0 %d %d %s ember 0" % [Fx.HOUSE_X, Fx.HOUSE_Y, Fx.GOODS_BRANCH]
		and (_meta_of("store_goal_less", "ember") as Button).disabled and _good_row("ember")["face"] == "None")
	await h._save("job_store_goals_pressed")
	# No leader: rows and no steppers, and the line says why, in red.
	await _stand([_fx._ashfell(_fx._refs(), true, false), _fx._neighbour()], [_fx._full_store()])
	await _open_big()
	await h._save("job_store_no_leader")
	var hints := _metas("store_goal_hint").filter(func(n: Node) -> bool: return (n as Label).is_visible_in_tree())
	h._assert_hud("a tribe with no leader gets every good but no steppers, and says why in red",
		_goods().size() >= 21 and _metas("store_goal_more").is_empty() and _metas("store_goal_less").is_empty()
		and _metas("store_goal_any").is_empty() and hints.size() == 1
		and (hints[0] as Label).text == "Goals need a leader, and the tribe has none yet."
		and (hints[0] as Label).get_theme_color("font_color") == LookStyle.DANGER)
	# A store that is not the tribe's has no goals.
	await _stand([band, _fx._neighbour()], [_fx._house()])
	await _open_big()
	h._assert_hud("a store nobody owns lists what it holds and has no goals to set",
		_metas("store_goal_more").is_empty() and String(_section(Job.S_GOODS)["hint"]) == "" and not _goods().is_empty())


func _full_list() -> void:
	var tribe := {"has_owner_tribe": true, "owner_tribe": Fx.TRIBE_ID, "turns_until_lost": -1}
	var store: Dictionary = _fx._house(tribe.merged({"store_goals": [{"good": "salt", "value": 4}, {"good": "pitch", "value": 2}]}))
	var band: Dictionary = _fx._ashfell(_fx._refs(), true, true)
	await _stand([band, _fx._neighbour()], [store])
	await _open_big()
	var goods := _goods()
	var unique := {}
	for good in goods:
		unique[good] = true
	h._assert_hud("every good appears once, none of them fodder or a bench tool (%d rows)" % goods.size(),
		goods.size() == unique.size() and goods.size() >= 30 and not goods.has("fodder") and not goods.has(Fx.BENCH_TOOL))
	h._assert_hud("the order is held, then a goal with none held, then the rest (%s)" % str(goods.slice(0, 6)),
		goods.slice(0, 4) == ["hide", "spears", "pitch", "salt"])
	var rest: Array = goods.slice(4)
	var names: Array = rest.map(func(g: String) -> String: return String(_good_row(g)["name"]))
	var sorted := names.duplicate()
	sorted.sort()
	h._assert_hud("…the third group in name order", names == sorted)
	var dimmed := _metas(HudStoresVocab.STORE_SHEET_DIM_META).map(func(n: Node) -> String: return String(n.get_meta("store_goal_row")))
	h._assert_hud("only the third group is dimmed (%d)" % dimmed.size(),
		not dimmed.has("hide") and not dimmed.has("pitch") and not dimmed.has("salt") and dimmed.size() == goods.size() - 4)
	var target := String(rest[rest.size() / 2])
	var less := _meta_of("store_goal_less", target)
	_jobs().view.show_control(less)
	await h._settle()
	var kept := _scroll_of(less).scroll_vertical
	_lines = []
	await _click(_meta_of("store_goal_less", target))
	_lines_are(["store_goal 0 %d %d %s %s 0" % [Fx.HOUSE_X, Fx.HOUSE_Y, Fx.GOODS_BRANCH, target]], "- from Any on an unheld good sends None")
	h._assert_hud("…the row stays where it was, undimmed, the scroll held (%d / %d)" % [kept, _scroll_of(_meta_of("store_goal_less", target)).scroll_vertical],
		_goods() == goods and not bool(_good_row(target)["dim"]) and kept > 0
		and _scroll_of(_meta_of("store_goal_more", target)).scroll_vertical == kept)
	await _click(_meta_of("store_goal_more", target))
	h._assert_hud("…and + on the same row steps it up, order and scroll held",
		_goods() == goods and _lines.size() == 1 and _scroll_of(_meta_of("store_goal_more", target)).scroll_vertical == kept)
	var with_goal: Dictionary = _fx._house(tribe.merged({"store_goals": [{"good": "salt", "value": 4},
		{"good": "pitch", "value": 2}, {"good": target, "value": 1}]}))
	_publish([band, _fx._neighbour()], [with_goal], 2)
	_jobs().open_big()
	h._hud._drawercompose.note_job_data()
	await h._settle()
	await h._settle()
	h._assert_hud("a snapshot does not re-sort the open list", _goods() == goods and _good_row(target)["face"] == "1")
	await _stand([band, _fx._neighbour()], [with_goal])
	await _open_big()
	h._assert_hud("a limit set on an unheld good survives reopening, in the second group (%s)" % str(_goods().slice(0, 6)),
		_goods().slice(0, 2) == ["hide", "spears"] and _goods().slice(2, 5).has(target))
	await _stand([band, _fx._neighbour()], [_fx._pit(tribe.merged({"stored_food": 0.0}))], Fx.PIT_X, Fx.PIT_Y)
	await _open(Fx.FOOD_BRANCH)
	h._assert_hud("an empty food store has the one row, Food (%s)" % str(_goods()), _goods() == ["provisions"])
	h._assert_hud("…and its Holds column counts food (%s)" % str(_col("holds")),
		String(_col("holds").get("side", "")) == "of 200 food")


# ---- nothing stands yet -------------------------------------------------------

func _first_builds() -> void:
	var tribe: Dictionary = _fx._ashfell([], true, true)
	h._hud._drawercompose._compose.reset_tile_source()
	await _stand([tribe, _fx._neighbour()], [])
	# The tribe page's way in pins the tribe.
	h._hud._drawercompose.open_tribe_tile_job(Fx.TRIBE_ID, Fx.HOUSE_X, Fx.HOUSE_Y, Fx.GOODS_BRANCH)
	await h._settle()
	await h._save("new_store")
	h._assert_hud("a bare hex opens `New storehouse` with `Build` (%s / %s)" % [_model().get("title", ""), str(_verbs())],
		String(_model().get("title", "")) == "New storehouse" and _verbs() == ["Build"]
		and bool(_verb("Build").get("enabled", true)))
	h._assert_hud("…Needs and who keeps it (%s)" % str(_cols()), _cols() == ["needs", "keeper"]
		and String(_col("needs").get("figure", "")) != "" and String(_col("keeper").get("figure", "")) == Fx.TRIBE_NAME)
	_jobs().open_big()
	await h._settle()
	await h._settle()
	await h._save("new_store_big")
	h._assert_hud("…the big view: its picture, the ladder by rung and Who",
		not _section(Job.S_PAINTING).is_empty() and not (_section(Job.S_IMPROVE).get("rows", []) as Array).is_empty()
		and not (_section(Job.S_WHO).get("rows", []) as Array).is_empty())
	h._assert_hud("nothing in it is under 18 px", _small_labels().is_empty())
	_jobs().close_big()
	await h._settle()
	_lines = []
	await _press_heading("Build")
	_lines_are(["tribe_work 0 %d %s %d %d %s:storehouse" % [Fx.ASHFELL, Fx.GOODS_BRANCH, Fx.HOUSE_X, Fx.HOUSE_Y, Fx.GOODS_BRANCH]],
		"with the tribe picked, Build sends `tribe_work` naming the first rung")
	h._assert_hud("…and the job says building, with no second Build (%s / %s)" % [str(_quiet()), str(_verbs())],
		_verbs().is_empty() and _quiet().size() == 2 and String(_quiet()[1]).begins_with("building"))
	# A band: the no-limit crew line, then the explicit build.
	h._hud._drawercompose._compose.reset_tile_source()
	await _stand([_fx._ashfell([]), _fx._neighbour()], [])
	await _open()
	var priced := String(_col("needs").get("figure", ""))
	h._assert_hud("a band with no row there reads the price, not a lock (%s)" % priced, priced.ends_with(" work"))
	var upkeep := String(_col("needs").get("side", ""))
	h._assert_hud("…with what keeping it takes beside it (%s)" % upkeep,
		upkeep.begins_with("then ") and upkeep.ends_with(" a turn"))
	h._assert_hud("…and ground with nothing on it shows its own picture, not a store's",
		_jobs()._gathered["painting"] != HudPaintingVocab.for_store())
	await _press_heading("Build")
	_lines_are(["assign_labor 0 %d tile %s %d %d 0" % [Fx.ASHFELL, Fx.GOODS_BRANCH, Fx.HOUSE_X, Fx.HOUSE_Y],
		"build stow 0 %d %d" % [Fx.HOUSE_X, Fx.HOUSE_Y]], "with a band picked, Build sends the crew line and then `build`")
	h._assert_hud("…and shows building (%s)" % str(_quiet()), _verbs().is_empty() and String(_quiet().back()).begins_with("building"))
	# A snapshot with the store going up turns it into the standing job.
	_publish([_own_crew(_fx._ashfell([])), _fx._neighbour()], [_raising()], 2)
	h._hud._drawercompose.note_job_data()
	await h._settle()
	await h._settle()
	h._assert_hud("…and the next snapshot shows what is being built (%s)" % str(_model().get("title", "")),
		String(_model().get("title", "")) == "Storehouse" and _quiet().has("building, 40%"))
	# The ladder's own `Build` on bare ground is the same press.
	h._hud._drawercompose._compose.reset_tile_source()
	await _stand([_fx._ashfell([]), _fx._neighbour()], [])
	await _open_big()
	# One rung and nothing else to build: the foot's `Build` is its press.
	var rung := JobReadout.button(_jobs().view, Job.BUILD)
	h._assert_hud("the big view offers Build (%s)" % str(_section(Job.S_IMPROVE).get("rows", [])), rung != null)
	if rung != null:
		await _click(rung)
	_lines_are(["assign_labor 0 %d tile %s %d %d 0" % [Fx.ASHFELL, Fx.GOODS_BRANCH, Fx.HOUSE_X, Fx.HOUSE_Y],
		"build stow 0 %d %d" % [Fx.HOUSE_X, Fx.HOUSE_Y]], "…and it sends what the heading's Build sends")
	# Another band picked on Who.
	h._hud._drawercompose._compose.reset_tile_source()
	await _stand([_fx._ashfell([]), _fx._neighbour()], [])
	await _open()
	_pick_who("Thornhollow")
	await h._settle()
	h._assert_hud("Who picks the band it is kept by (%s)" % str(_col("keeper")), String(_col("keeper").get("figure", "")) == "Thornhollow")
	_lines = []
	await _press_heading("Build")
	_lines_are(["assign_labor 0 %d tile %s %d %d 0" % [Fx.THORNHOLLOW, Fx.GOODS_BRANCH, Fx.HOUSE_X, Fx.HOUSE_Y],
		"build stow 0 %d %d" % [Fx.HOUSE_X, Fx.HOUSE_Y]], "…and Build sends for it")
	# Nobody old enough: dim, with the reason.
	h._hud._drawercompose._compose.reset_tile_source()
	var young: Dictionary = _fx._ashfell([])
	young["working_age"] = 0
	young["idle_workers"] = 0
	await _stand([young], [])
	await _open()
	await h._save("new_store_nobody")
	h._assert_hud("with nobody old enough Build is dim and says why (%s)" % str(_verb("Build")),
		not _verb("Build").is_empty() and not bool(_verb("Build").get("enabled", true))
		and String(_verb("Build").get("reason", "")) == "Nobody is old enough to work.")
	var dim := _heading("Build")
	h._assert_hud("…as drawn", dim != null and dim.disabled)
	if dim != null:
		dim.pressed.emit()
	_lines_are([], "…and sends nothing")


# ---- the doors and the ways back ----------------------------------------------

func _doors_and_ways_back() -> void:
	h._hud._drawercompose._compose.reset_tile_source()
	var band: Dictionary = _fx._ashfell(_fx._refs())
	await _stand([band, _fx._neighbour()], [])
	h._hud.tile_detail.meta_clicked.emit(HudDisclosureVocab.door_meta(HudDisclosureVocab.DOOR_KIND_TILE, Fx.FOOD_BRANCH))
	await h._settle()
	h._assert_hud("the card's `Build` link opens that branch's job (%s)" % _jobs().subject_key(),
		_jobs().subject_key() == "tile:%d,%d:%s" % [Fx.HOUSE_X, Fx.HOUSE_Y, Fx.FOOD_BRANCH])
	# A Work-tab row, and an event, ask by hex and branch: the job picks the hex.
	await _stand([band, _fx._neighbour()], [_fx._house()], Fx.CAMP_X, Fx.CAMP_Y)
	h._hud._bandpanel.source_sheet_requested.emit(HudConst.LABOR_KIND_TILE, Fx.HOUSE_X, Fx.HOUSE_Y, "", Fx.GOODS_BRANCH)
	await h._settle()
	await h._settle()
	var picked: Dictionary = h._hud._selection.tile_info()
	h._assert_hud("asked for from elsewhere, the job opens and picks its hex (%s, hex %s)" % [_jobs().subject_key(), str(picked.get("x"))],
		_jobs().is_open() and String(_model().get("title", "")) == "Storehouse" and int(picked.get("x", -1)) == Fx.HOUSE_X)
	# Esc: the big view, then the job, then the hex.
	_jobs().open_big()
	await h._settle()
	h._assert_hud("Esc is claimed by the big view first", h._hud.is_job_big_open())
	h._hud.close_job_big()
	await h._settle()
	h._assert_hud("…then by the job", h._hud.is_job_open() and not h._hud.is_job_big_open())
	h._hud.close_job()
	await h._settle()
	h._assert_hud("…then the hex is all that is left", not h._hud.is_job_open() and h._hud.is_land_panel_open())
	# The ground's name goes back to the hex.
	await _open()
	_jobs().on_action((_model()["quiet"] as Array)[0]["action"])
	await h._settle()
	h._assert_hud("the ground's name goes back to the hex", not _jobs().is_open() and h._hud.is_land_panel_open())
	# Another pick closes it.
	await _open()
	h._show_tile(_tile(Fx.CAMP_X, Fx.CAMP_Y))
	await h._settle()
	h._assert_hud("picking another hex closes the job", not _jobs().is_open())
	# The job leaves with its store.
	await _stand([band, _fx._neighbour()], [_fx._house()])
	await _open()
	_publish([band, _fx._neighbour()], [], 3)
	h._hud._drawercompose.note_job_data()
	await h._settle()
	await h._settle()
	h._assert_hud("a store that is gone no longer reads as standing (%s)" % str(_model().get("title", "")),
		not _jobs().is_open() or String(_model().get("title", "")) == "New storehouse")


# ---- the window sizes ---------------------------------------------------------

func _long_store() -> Dictionary:
	var goods: Array = _fx._twenty_goods() + Fx.EXTRA_MATERIALS + Fx.GEAR_GOODS
	var held: Array = []
	for good in goods:
		held.append({"good": good, "group": "material", "amount": 5.0})
	return _fx._house({"stored_goods": held, "stored_weight": 150.0, "has_owner_tribe": true, "owner_tribe": Fx.TRIBE_ID,
		"turns_until_lost": -1, "store_goals": []})


func _sizes() -> void:
	for size in [SMALL_CANVAS, WIDE_CANVAS]:
		h._canvas_size = size
		await _stand([_tribe_band(), _fx._neighbour()], [_long_store()])
		await _open_big()
		var tag := "%dx%d" % [size.x, size.y]
		var rows := _metas("store_goal_row")
		var last := rows[rows.size() - 1] as Control
		var scroll := _scroll_of(last)
		h._assert_hud("%s: a long list is read in pages, with no scroll bar (%d)" % [tag, _jobs().view.pages()],
			_jobs().view.pages() > 1 and not scroll.get_v_scroll_bar().is_visible_in_tree())
		_jobs().view.show_control(last)
		await h._settle()
		h._assert_hud("%s: and its last good can be reached" % tag, scroll.get_global_rect().grow(1.0).encloses(last.get_global_rect()))
		h._assert_hud("%s: the big view lies inside the window" % tag,
			Rect2(Vector2.ZERO, h.get_viewport().get_visible_rect().size).grow(1.0).encloses(_jobs().view.get_global_rect()))
		await h._save("job_store_long_%s" % tag)
		_jobs().close_big()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()
