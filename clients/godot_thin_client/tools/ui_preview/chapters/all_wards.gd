extends RefCounted

## ALL WARDS / ALL BANDS (#1237): the listing over the list, driven through the real HUD. Twelve wards, thirty
## bands over three tribes and one lone band; each line's leading thing against its own page's; every sort; the
## commands compared whole; the held order; the names that go to a page.

const EXPECTED_CHECKPOINTS := 51

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const Reads := preload("res://src/scripts/ui/hud/WardsReads.gd")
const Model := preload("res://src/scripts/ui/hud/WardsModel.gd")
const ListModel := preload("res://src/scripts/ui/hud/WorkListModel.gd")
const Trouble := preload("res://src/scripts/ui/hud/WorkTrouble.gd")
const V := preload("res://src/scripts/ui/hud/hud_wards_vocab.gd")

const CITY_ID := 3
const CITY_NAME := "Sovrak"
const CITY_TRIBE := 7
const TRIBE_NAMES := ["Reedwater", "Ashfell", "Brackmoor"]
const FIRST_TRIBE := 20
const WARD_COUNT := 12
const TRIBE_BANDS := 30
const LOW_MORALE := 4
const WARD_NAMES := ["Duskmere", "Foxhollow", "Millstone", "Rushford", "Thornhollow", "Grayford",
	"Shepherd's Fold", "Coppermere", "Brookfell", "Buckmoor", "Ironbrook", "Stagmoor"]
const STAGES := ["camp", "village", "town"]
## A building the band could raise: without one, free hands are no trouble.
const OFFERED := {"rung": "camp_stores:drying_rack", "lesson_known": true, "tile_kept": false, "declared": false}
const LONE_NAME := "Saltmarch"
const LONE_ENTITY := 2999
const QUESTION_ID := &"all_wards_question"
const SIZES := [Vector2i(1280, 800), Vector2i(1920, 1080), Vector2i(3840, 1050)]
const BANNED := ["worker", "crew", "tile", "source", "/turn"]

var h
var _lines: Array[String] = []
var _lit: Array[Vector2i] = []


func run(harness) -> void:
	h = harness
	# Nothing an earlier chapter left picked or open stands in these pictures.
	h._hud.reset_world_state()
	h._hud.release_selection()
	var left_over: Array = h.find_children("*", "BandCityPanel", true, false).filter(
		func(node: CanvasLayer) -> bool: return node.visible)
	for node: CanvasLayer in left_over:
		node.visible = false
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	h._hud.set_band_city_panel(panel)
	panel.set_active_tab(BandCityPanel.ZONE_BAND)
	var roster := _city()
	h._hud.update_band_alerts(roster)
	var record := func(p: Dictionary) -> void:
		_lines.append(String(MAIN_SCRIPT.format_tribe_command(p).get("line", "")))
	var unassign := func(band: Dictionary, scope: String) -> void:
		_lines.append(String(MAIN_SCRIPT.format_cancel_order(band, scope).get("line", "")))
	var lit := func(tile: Vector2i) -> void: _lit.append(tile)
	h._hud.tribe_command_requested.connect(record)
	h._hud.cancel_order_requested.connect(unassign)
	h._hud.ward_lit.connect(lit)
	h._hud._bandpanel.render_city(CITY_ID)
	await h._settle()
	await _check_city(panel, roster)
	await _check_sorts(roster)
	await _check_commands(roster)
	await _check_held_order(roster)
	await _check_over_question()
	await _check_names(panel, roster)
	await _check_tribes(panel)
	await _check_faction(panel)
	await _draw_sizes(panel)
	h._hud.close_listing()
	h._hud.tribe_command_requested.disconnect(record)
	h._hud.cancel_order_requested.disconnect(unassign)
	h._hud.ward_lit.disconnect(lit)
	h._hud._bandpanel._city_page_id = HudTribeVocab.NO_CITY
	h._hud.set_band_city_panel(null)
	panel.queue_free()
	await h._settle()
	for node: CanvasLayer in left_over:
		node.visible = true
	await h._settle()


func _check(label: String, ok: bool) -> void:
	h._assert_hud("all wards: " + label, ok)


func _view() -> WardsView:
	return h._hud._wards.view


func _model() -> WardsModel:
	return _view().model


func _entries(items: Array = []) -> Array:
	return (_model().items if items.is_empty() else items).filter(
		func(item: Model.Item) -> bool: return item is Model.Line)


func _names() -> Array:
	return _entries().map(func(line: Model.Line) -> String: return line.entry.name)


func _heads() -> Array:
	return _model().items.filter(func(item: Model.Item) -> bool: return item is Model.Head).map(
		func(head: Model.Head) -> String: return "%s, %s" % [head.title, head.count])


func _press(node: Node, name: String) -> bool:
	var found := node.find_child(name, true, false) as Button
	if found == null or found.disabled:
		return false
	found.pressed.emit()
	return true


func _open_from_head(panel: BandCityPanel) -> void:
	panel._header._name_link.pressed.emit()


# ---- the rosters ---------------------------------------------------------------

func _band(name: String, entity: int, extra: Dictionary) -> Dictionary:
	var band := BandFx.band_fixture()
	var x := 10 + entity % 20
	var y := 10 + entity % 15
	band.merge({"name": name, "id": name, "entity": entity, "band_id": entity, "current_x": x, "current_y": y,
		"pos": [x, y], "size": 200 + entity % 90, "working_age": 120 + entity % 40, "idle_workers": 0,
		"turns_of_food": 60.0 + entity % 30, "food_income": 14.0, "food_consumption": 12.0, "morale": 0.8,
		"output_multiplier": 1.0, "settlement_stage_id": STAGES[entity % STAGES.size()],
		"labor_assignments": [
			{"kind": "forage", "workers": 20 + entity % 30, "target_x": x, "target_y": y,
				"actual_yield": 3.0, "realized_yield": 3.0, "sustainable_yield": 3.0},
			{"kind": "extract", "workers": 4 + entity % 5, "target_x": x + 1, "target_y": y, "material": "wood",
				"material_yield": [{"material_id": "wood", "amount": 1.0}]},
		]}, true)
	band.merge(extra, true)
	return band


func _ward(index: int, extra: Dictionary = {}) -> Dictionary:
	var ids: Array = range(1, WARD_COUNT + 1).map(func(at: int) -> int: return 1000 + at)
	var base := {"tribe_id": CITY_TRIBE, "tribe_name": CITY_NAME + " tribe", "city_id": CITY_ID,
		"city_name": CITY_NAME, "city_ward_bands": ids, "ward_focus": 0}
	if index < LOW_MORALE:
		base.merge({"morale": 0.07 + 0.03 * index, "morale_delta": -0.05 if index % 2 == 0 else 0.05}, true)
	else:
		# Most of the rest stand idle.
		base.merge({"idle_workers": 110 + index, "working_age": 120 + index, "storage_saves": [OFFERED], "labor_assignments": [
			{"kind": "forage", "workers": index % 4, "target_x": 5, "target_y": 5}]}, true)
	base.merge(extra, true)
	return _band(WARD_NAMES[index], 1001 + index, base)


func _city() -> Array:
	var out: Array = []
	for index in WARD_COUNT:
		out.append(_ward(index))
	return out


func _tribes() -> Array:
	var out: Array = []
	for index in TRIBE_BANDS:
		var tribe := index % TRIBE_NAMES.size()
		var ids: Array = []
		for other in TRIBE_BANDS:
			if other % TRIBE_NAMES.size() == tribe:
				ids.append(2000 + other)
		var extra := {"tribe_id": FIRST_TRIBE + tribe, "tribe_name": TRIBE_NAMES[tribe] + " tribe",
			"tribe_member_bands": ids, "city_id": 0}
		match index % 5:
			1:
				extra.merge({"turns_of_food": 4.0, "food_income": 1.0}, true)
			2:
				extra.merge({"output_multiplier": 0.5}, true)
			3:
				extra.merge({"idle_workers": 100, "storage_saves": [OFFERED]}, true)
		out.append(_band("Band %02d" % (index + 1), 2000 + index, extra))
	return out


# ---- the city ------------------------------------------------------------------

func _check_city(panel: BandCityPanel, roster: Array) -> void:
	_open_from_head(panel)
	await h._settle()
	_check("the name at the list's head opens it, over the list",
		h._hud._wards.is_open() and _view().is_visible_in_tree() and not panel._root.visible)
	var people := 0
	for band: Dictionary in roster:
		people += int(band["size"])
	_check("a city's is `All wards`, with the city and its people beside it (%s, %s)" % [_model().title,
		_model().quiet], _model().title == V.TITLE_WARDS
			and _model().quiet == "%s City, %s people" % [CITY_NAME, HudArmyVocab.grouped(people)])
	_check("every ward has a line (%d)" % _entries().size(), _entries().size() == WARD_COUNT)
	_check("grouped by what needs most (%s)" % str(_heads()),
		_heads() == ["Low morale, 4 wards", "Hands free, 8 wards"])
	var first: Model.Line = _entries()[0]
	_check("the worst leads its group, in red (%s %s %s)" % [first.entry.name, first.big, first.words],
		first.entry.name == "Duskmere" and first.big == "7%" and first.words == "morale, falling" and first.danger)
	var idle: Model.Line = _entries()[LOW_MORALE]
	_check("a ward with hands free says how many of how many (%s %s)" % [idle.big, idle.words],
		idle.words == "of %d hands free" % idle.entry.working_age and idle.big == str(idle.entry.idle)
			and not idle.danger)
	# Each line against what the ward's own page leads with.
	var disagree: Array[String] = []
	var context: WorkListReads.Context = h._hud._worklist.context()
	for line: Model.Line in _entries():
		var one: Array = [line.entry.dict]
		var read: Array[WorkListReads.Band] = WorkListReads.read_bands(context, one)
		var page := ListModel.build(read, ListModel.Options.new()).heading
		if page.rule != line.entry.trouble.rule or page.red != line.danger:
			disagree.append(line.entry.name)
	_check("every line leads with what its own page leads with (%s)" % str(disagree), disagree.is_empty())
	var ordered := _ward(0, {"labor_assignments": _ordered_work(), "leader_kind": 1, "leader_name": "Orrin", "band_orders": [
		{"kind": HudOrdersVocab.KIND_FOOD, "target": 20, "priority": "high", "chief_owned": true, "on_hand": 30.0}]})
	var short := _ward(1, {"morale": 0.8, "idle_workers": 0, "labor_assignments": [
		{"kind": "forage", "workers": 20, "target_x": 5, "target_y": 5, "useful_crew": 52, "max_workers": 52,
			"actual_yield": 3.0, "realized_yield": 3.0, "sustainable_yield": 3.0}]})
	for case: Array in [["an order", ordered], ["a place short of hands", short]]:
		_page_and_line(context, String(case[0]), case[1])
	_check("the food column is the food's picture and the figure as the list says it, with no bar",
		_view().content().find_child("FoodBar", true, false) == null and _entries().all(_food_drawn))
	_check("no foot until a line is picked", _model().foot == null
		and _view().content().find_child("Unassign", true, false) == null)
	var cells: Array = (_entries()[0] as Model.Line).entry.cells
	_check("its work stands as kinds with hands, most first (%s)" % str(cells.map(
		func(cell: Reads.Cell) -> String: return "%s %d" % [cell.kind_id, cell.hands])),
		cells.size() == 2 and cells[0].hands > cells[1].hands)
	var words := _words(_view())
	var said := BANNED.filter(func(word: String) -> bool: return words.to_lower().contains(word))
	_check("none of the banned words (%s)" % str(said), said.is_empty())
	_check("nothing under the smallest size (%d)" % _least_font(_view()), _least_font(_view()) >= LookStyle.MIN_FONT_SIZE)
	_check("no scroll container", _view().find_children("*", "ScrollContainer", true, false).is_empty())
	var line_node := _view().content().find_child("Line_%d" % first.entry.entity, true, false) as Button
	_point(line_node.get_global_rect().get_center())
	_check("pointing at a line lights its hex (%s)" % str(_lit.back()), _lit.back() == first.entry.at)
	_point(Vector2.ONE)
	_check("…and leaving puts it out", _lit.back() == V.LIT_NONE)
	await h._save("all_wards")


## The mouse moved there, as a player moves it.
func _point(at: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	h.get_viewport().push_input(motion, true)


## A leader's food order over two kinds, and a quarry of the player's own.
func _ordered_work() -> Array:
	var base := {"actual_yield": 3.0, "realized_yield": 3.0, "sustainable_yield": 3.0, "chief_owned": true,
		"order_kind": HudOrdersVocab.KIND_FOOD}
	var forage := {"kind": "forage", "workers": 24, "target_x": 5, "target_y": 5}
	var second := {"kind": "forage", "workers": 18, "target_x": 6, "target_y": 5}
	forage.merge(base)
	second.merge(base)
	return [forage, second, {"kind": "extract", "workers": 5, "target_x": 7, "target_y": 5, "material": "stone"}]


## All wards' line for `band` against the page the band has of its own: the same words and figures.
func _page_and_line(context: WorkListReads.Context, what: String, band: Dictionary) -> void:
	var entry := Reads.read_entry(context, band)
	var one: Array = [band]
	var options := ListModel.Options.new()
	options.item_names = context.item_names
	options.rungs = context.rungs
	var page := ListModel.build(WorkListReads.read_bands(context, one), options)
	var line := Model._line(entry, V.SORT_NEEDS)
	var rows: Array = page.items.filter(func(item: ListModel.Item) -> bool:
		return item is ListModel.Row and (item as ListModel.Row).hands > 0).map(
		func(row: ListModel.Row) -> String: return "%s %s" % [row.name, row.figure])
	var cells: Array = entry.cells.map(func(cell: Reads.Cell) -> String: return "%s %d" % [cell.name, cell.hands])
	rows.sort()
	cells.sort()
	_check("%s: its work is its page's rows (%s, %s)" % [what, str(cells), str(rows)], cells == rows)
	if what.contains("order"):
		_check("…the order's two kinds standing as one `Food` (%s)" % str(cells), cells.has("Food 42"))
	else:
		_check("%s: led in its page's words (%s, %s)" % [what, line.words, page.heading.rule],
			page.heading.rule == Trouble.Rule.PLACES_SHORT
				and line.words == "%s: %s" % [page.heading.name, page.heading.status]
				and Model.group_of(entry) == V.GROUP_SHORT)


## The line's food column: the figure `WorkListModel` writes beside a picture of food.
func _food_drawn(line: Model.Line) -> bool:
	var node := _view().content().find_child("Line_%d" % line.entry.entity, true, false)
	if node == null or line.food != ListModel.turns_text(line.entry.read.food.turns):
		return false
	var box := node.find_child("Food", true, false)
	if box == null:
		return false
	var pictures := box.get_children().filter(func(child: Node) -> bool: return child is ObjectPicture)
	return pictures.size() == 1 and (box.find_child("FoodFigure", false, false) as Label).text == line.food


## What the line leads with under `sort`, as its figure and words.
func _leads(line: Model.Line, sort: String) -> bool:
	var entry := line.entry
	var said := "%s %s" % [line.big, line.words]
	match sort:
		V.SORT_HANDS:
			return said == "%d of %d hands free" % [entry.idle, entry.working_age]
		V.SORT_MORALE:
			return line.big == "%d%%" % roundi(entry.read.morale * 100.0) and line.words.begins_with("morale")
		V.SORT_FOOD:
			return line.big == ListModel.turns_text(entry.read.food.turns) and line.words.begins_with("of food") \
				and line.food == ""
		V.SORT_WORKING:
			return said == "%s working" % HudArmyVocab.grouped(entry.working_age - entry.idle)
		V.SORT_PEOPLE:
			return said == "%s people" % HudArmyVocab.grouped(entry.people)
	return false


func _words(root: Node) -> String:
	var parts := PackedStringArray()
	for node: Node in [root] + root.find_children("*", "", true, false):
		if node is Label:
			parts.append((node as Label).text)
		elif node is Button:
			parts.append((node as Button).text)
	return " | ".join(parts)


func _least_font(root: Node) -> int:
	var least := 999
	for node: Node in root.find_children("*", "", true, false):
		if (node is Label and (node as Label).text != "") or (node is Button and (node as Button).text != ""):
			least = mini(least, (node as Control).get_theme_font_size("font_size"))
	return least


# ---- the sorts -----------------------------------------------------------------

func _check_sorts(roster: Array) -> void:
	var expect := {
		V.SORT_HANDS: func(entry: Reads.Entry) -> float: return -float(entry.idle),
		V.SORT_MORALE: func(entry: Reads.Entry) -> float: return entry.read.morale,
		V.SORT_FOOD: func(entry: Reads.Entry) -> float: return entry.read.food.turns,
		V.SORT_WORKING: func(entry: Reads.Entry) -> float: return -float(entry.working_age - entry.idle),
		V.SORT_PEOPLE: func(entry: Reads.Entry) -> float: return -float(entry.people),
	}
	var arrow: Button = (_view().content().find_child("Sort", true, false).get_child(1) as LookStyle.LookPick).next_button
	var at := arrow.global_position
	for sort: String in V.SORTS.slice(1):
		(_view().content().find_child("Sort", true, false).get_child(1) as LookStyle.LookPick).next_button.pressed.emit()
		await h._settle()
		var keys: Array = _entries().map(func(line: Model.Line) -> float: return expect[sort].call(line.entry))
		var sorted := keys.duplicate()
		sorted.sort()
		_check("`Sort ‹ %s ›` orders by it, with no group heads (%s)" % [V.SORT_WORDS[sort], str(keys.slice(0, 4))],
			_model().sort == sort and keys == sorted and _heads().is_empty() and keys.size() == WARD_COUNT)
		var other: Array = _entries().filter(func(line: Model.Line) -> bool: return not _leads(line, sort)).map(
			func(line: Model.Line) -> String: return "%s: %s %s" % [line.entry.name, line.big, line.words])
		_check("…and every line leads with that figure (%s)" % str(other.slice(0, 3)), other.is_empty())
	var pick := _view().content().find_child("Sort", true, false).get_child(1) as LookStyle.LookPick
	_check("the arrow does not move as the word changes (%s, %s)" % [at, pick.next_button.global_position],
		pick.next_button.global_position.is_equal_approx(at))
	h._hud.close_listing()
	h._hud._wards.open()
	await h._settle()
	_check("the sort is saved (%s)" % _model().sort, _model().sort == V.SORTS.back())
	pick = _view().content().find_child("Sort", true, false).get_child(1)
	pick.next_button.pressed.emit()
	await h._settle()
	_check("…and steps round to `Needs most`", _model().sort == V.SORT_NEEDS and _heads().size() == 2)


# ---- the foot's commands -------------------------------------------------------

func _check_commands(roster: Array) -> void:
	_lines.clear()
	var ward: Model.Line = _entries()[0]
	(_view().content().find_child("Line_%d" % ward.entry.entity, true, false) as Button).pressed.emit()
	await h._settle()
	_check("pressing a line picks it and brings its foot", _model().foot != null
		and _model().foot.entity == ward.entry.entity and _model().foot.show_focus
		and _view().content().find_child("Wash", true, false) != null)
	var focus := _view().content().find_child("Focus", true, false).get_child(1) as LookStyle.LookPick
	var where := focus.next_button.global_position
	focus.next_button.pressed.emit()
	await h._settle()
	await _rest()
	focus = _view().content().find_child("Focus", true, false).get_child(1)
	_check("`Focus ‹ › ` steps and sends when rested on: `city_focus 0 %d food` (%s, %s)" % [ward.entry.entity,
		str(_lines), focus.name_button.text],
		_lines == ["city_focus 0 %d food" % ward.entry.entity] and focus.name_button.text == "Food"
			and focus.next_button.global_position.is_equal_approx(where))
	_lines.clear()
	focus.prev_button.pressed.emit()
	await _rest()
	focus = _view().content().find_child("Focus", true, false).get_child(1)
	focus.prev_button.pressed.emit()
	await _rest()
	_check("…and back past None to Belief (%s)" % str(_lines),
		_lines == ["city_focus 0 %d none" % ward.entry.entity, "city_focus 0 %d belief" % ward.entry.entity])
	var busy := roster.duplicate(true)
	busy[0]["ward_focus"] = 3
	busy[0]["idle_workers"] = 0
	for _answer in 3:
		busy = busy.duplicate(true)
		h._hud.update_band_alerts(busy)
		h._hud._bandpanel.render_city(CITY_ID)
		await h._settle()
	var warn := _view().content().find_child("FocusNobody", true, false) as Label
	_check("a ward teaching with nobody free says so (%s)" % (warn.text if warn != null else "none"),
		warn != null and warn.text == "nobody free to teach"
			and warn.tooltip_text == HudTribeVocab.WARD_FOCUS_NOBODY_TIPS[3])
	await h._save("all_wards_picked")
	_lines.clear()
	_press(_view().content(), "Unassign")
	await h._settle()
	var dialogs: Array = h._hud._bandpanel._host.find_children("*", "ConfirmationDialog", true, false)
	_check("`Unassign all work` asks first and sends nothing (%d, %s)" % [dialogs.size(), str(_lines)],
		dialogs.size() == 1 and _lines.is_empty())
	# The ward's quarry row stays: only its gathering is counted.
	var rows: Array = (ward.entry.dict["labor_assignments"] as Array).filter(
		func(row: Dictionary) -> bool: return String(row["kind"]) == "forage")
	var asked: String = (dialogs[0] as ConfirmationDialog).dialog_text if not dialogs.is_empty() else ""
	_check("…naming the ward, its hands and its places (%s)" % asked, rows.size() == 1
		and asked.begins_with("Take %d hands of %s off 1 place of gathering and hunting?" % [
			int(rows[0]["workers"]), ward.entry.name]))
	if not dialogs.is_empty():
		(dialogs[0] as ConfirmationDialog).confirmed.emit()
	await h._settle()
	_check("…then drops that ward's work alone (%s)" % str(_lines),
		_lines == ["cancel_order 0 %d work" % ward.entry.entity])
	h._hud.update_band_alerts(roster)
	await h._settle()
	# Stepped and the turn ended at once: the order goes first, not after the rest.
	_lines.clear()
	var needs: NeedsController = h._hud._needs
	var on_turn := func() -> void: _lines.append("turn")
	needs.advance_requested.connect(on_turn)
	var stepped := _view().content().find_child("Focus", true, false).get_child(1)
	stepped.prev_button.pressed.emit()
	needs.turn._advance()
	await h._settle()
	_check("a focus stepped just before the turn ends is sent before it (%s)" % str(_lines),
		_lines.size() == 2 and _lines[0].begins_with("city_focus ") and _lines[1] == "turn")
	needs.advance_requested.disconnect(on_turn)
	needs.turn.reset()
	await h._settle()


## Past the rest a focus is sent after (`V.FOCUS_REST_SECONDS`), on the wall clock: the harness's own is still.
func _rest() -> void:
	await h.get_tree().create_timer(V.FOCUS_REST_SECONDS * 1.6, true, false, true).timeout
	await h._settle()


# ---- the held order ------------------------------------------------------------

func _check_held_order(roster: Array) -> void:
	h._hud.close_listing()
	h._hud._wards.open()
	await h._settle()
	var before := _names()
	var changed := roster.duplicate(true)
	# The worst ward is righted: it stays where it stood.
	changed[0]["morale"] = 0.9
	h._hud.update_band_alerts(changed)
	h._hud._bandpanel.render_city(CITY_ID)
	await h._settle()
	await h._settle()
	_check("a new snapshot within the turn moves no line (%s)" % str(_names().slice(0, 3)),
		_names() == before and (_entries()[0] as Model.Line).big != "7%")
	h._hud.update_overlay(h._hud.turn_orb.turn_number() + 1, {})
	h._hud.update_band_alerts(changed.duplicate(true))
	h._hud._bandpanel.render_city(CITY_ID)
	await h._settle()
	await h._settle()
	_check("…and a new turn sorts them afresh, drawn into the open view (%s)" % str(_names().slice(0, 3)),
		_names() != before and h._hud._wards.is_open() and _view().is_visible_in_tree())
	h._hud.close_listing()
	h._hud._wards.open()
	await h._settle()
	_check("…as does opening it again", _names() != before)
	h._hud.update_band_alerts(roster)
	await h._settle()


## A question standing on the stage is left waiting, so what was pressed for is seen.
func _check_over_question() -> void:
	h._hud.close_listing()
	var stage: StageController = h._hud.stage()
	var question := Control.new()
	h._hud.add_child(question)
	stage.ask(QUESTION_ID, question, "A question", func() -> void: question.visible = true,
		func() -> void: question.visible = false)
	await h._settle()
	h._hud._wards.open()
	await h._settle()
	_check("opening it over a question leaves the question waiting and the listing in sight",
		_view().is_visible_in_tree() and stage.is_waiting(QUESTION_ID))
	stage.withdraw(QUESTION_ID)
	question.queue_free()
	await h._settle()


# ---- the names -----------------------------------------------------------------

func _check_names(panel: BandCityPanel, roster: Array) -> void:
	h._hud._wards.open()
	await h._settle()
	var field_opened := _press(_view().content(), "Rename")
	await h._settle()
	var field := _view().content().find_child("RenameField", true, false) as LineEdit
	_lines.clear()
	if field != null:
		field.text_submitted.emit("Varn")
	_check("`Rename` takes the city's new name (%s)" % str(_lines),
		field_opened and _lines == ["tribe_rename 0 %d Varn" % int(roster[0]["band_id"])])
	await h._settle()
	var line: Model.Line = _entries()[1]
	var node := _view().content().find_child("Line_%d" % line.entry.entity, true, false)
	_press(node, "Name")
	await h._settle()
	_check("a ward's name goes to its page and shuts the listing (%s)" % panel._header._name_link.text,
		not h._hud._wards.is_open() and panel._root.visible
			and panel._header._name_link.text.begins_with(line.entry.name))
	panel._header._name_link.pressed.emit()
	await h._settle()
	_check("a ward's own head name opens its city's wards", h._hud._wards.is_open()
		and _model().title == V.TITLE_WARDS)
	_press(_view().content(), "Close")
	_check("`✕` shuts it and gives the list back", not h._hud._wards.is_open() and panel._root.visible)
	h._hud._wards.open()
	await h._settle()
	var escape := MAIN_SCRIPT.escape_claimant(false, false, false, false, false, false, false, false,
		false, false, false, false, false, h._hud.is_listing_open())
	_check("Esc is its own step (%s)" % escape, escape == MAIN_SCRIPT.ESC_LISTING)
	h._hud.close_listing()
	await h._settle()


# ---- tribes and the faction ------------------------------------------------------

func _check_tribes(panel: BandCityPanel) -> void:
	var roster := _tribes()
	roster.append(_band(LONE_NAME, LONE_ENTITY, {"tribe_id": 0, "tribe_name": "", "city_id": 0}))
	h._hud.update_band_alerts(roster)
	h._hud._bandpanel.render_tribe(FIRST_TRIBE)
	await h._settle()
	_open_from_head(panel)
	await h._settle()
	_check("a tribe's is `All bands` with its own ten (%s, %d)" % [_model().title, _entries().size()],
		_model().title == V.TITLE_BANDS and _entries().size() == TRIBE_BANDS / TRIBE_NAMES.size()
			and _model().quiet.begins_with("Reedwater tribe, "))
	var line: Model.Line = _entries()[0]
	(_view().content().find_child("Line_%d" % line.entry.entity, true, false) as Button).pressed.emit()
	await h._settle()
	_check("a tribe's band has no focus, only `Unassign all work`", _model().foot != null
		and not _model().foot.show_focus and _view().content().find_child("Focus", true, false) == null
		and _view().content().find_child("Unassign", true, false) != null)
	await h._save("all_bands_tribe")
	h._hud.close_listing()
	await h._settle()


func _check_faction(panel: BandCityPanel) -> void:
	h._hud._bandpanel.render_faction()
	await h._settle()
	_open_from_head(panel)
	await h._settle()
	_check("the faction's lists all thirty and the lone band (%d)" % _entries().size(),
		_entries().size() == TRIBE_BANDS + 1 and _model().title == V.TITLE_BANDS)
	_check("each tribe heads its own, the lone band last (%s)" % str(_heads()),
		_heads() == ["Ashfell tribe, 10 bands", "Brackmoor tribe, 10 bands", "Reedwater tribe, 10 bands",
			"%s, 1 band" % V.LONE_BANDS])
	var renames: Array = _model().items.filter(func(item: Model.Item) -> bool:
		return item is Model.Head and (item as Model.Head).rename != "")
	_check("each tribe's head carries `Rename` (%d)" % renames.size(), renames.size() == TRIBE_NAMES.size())
	_check("more than one page turns by its pager (%d pages)" % _view().pages(), _view().pages() > 1)
	var first_page := _words(_view().content())
	_press(_view().content(), "PageNext")
	await h._settle()
	_check("…and shows the rest", _view().page() == 1 and _words(_view().content()) != first_page)
	await h._save("all_bands_faction")
	h._hud.close_listing()
	await h._settle()


# ---- the three sizes -------------------------------------------------------------

func _draw_sizes(panel: BandCityPanel) -> void:
	h._hud.update_band_alerts(_city())
	h._hud._bandpanel.render_city(CITY_ID)
	await h._settle()
	var canvas: Vector2i = h._canvas_size
	for size: Vector2i in SIZES:
		h._canvas_size = size
		await h._ensure_canvas()
		await h._settle()
		h._hud._wards.open()
		await h._settle()
		(_view().content().find_child("Line_*", true, false) as Button).pressed.emit()
		await h._settle()
		var room := _view().get_global_rect()
		var outside: Array[String] = []
		for node: Node in _view().content().find_children("*", "Button", true, false):
			if not room.grow(1.0).encloses((node as Control).get_global_rect()):
				outside.append(String(node.name))
		_check("at %dx%d every press stands inside the view (%s)" % [size.x, size.y, str(outside)],
			outside.is_empty())
		await h._save("all_wards_%dx%d" % [size.x, size.y])
		h._hud.close_listing()
		await h._settle()
	h._canvas_size = canvas
	await h._ensure_canvas()
