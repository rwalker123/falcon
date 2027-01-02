extends RefCounted

## **All events and All wards: the rules a review found broken.** Deaths keep cause and who, a world change
## shuts both, a press elsewhere ends a rename, a pick closes them, and the rest, one check each.

const EXPECTED_CHECKPOINTS := 52

const EventBar := preload("res://tools/ui_preview/event_bar.gd")
const Events := preload("res://tools/ui_preview/chapters/all_events.gd")
const Wards := preload("res://tools/ui_preview/chapters/all_wards.gd")
const Model := preload("res://src/scripts/ui/hud/EventLogModel.gd")
const WardsModelScript := preload("res://src/scripts/ui/hud/WardsModel.gd")
const V := preload("res://src/scripts/ui/hud/hud_wards_vocab.gd")
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")
const NeedProbe := preload("res://tools/ui_preview/needs_probe.gd")

const WARD_BASE := 5
const GONE_BAND := 44
const FOCUS_REST_WAIT := 0.8
const OPEN_LIMIT_MSEC := 100.0
const LINES_LIMIT_MSEC := 30.0
const PERF_TURNS := 20
const PERF_ROWS := 200
## How far apart the presses of a sweep stand, in px.
const SWEEP_STEP := 12.0

var h
var _events
var _wards
var _bar: EventDockPanel
var _lit: Array[Vector2i] = []
var _lines: Array[String] = []


func run(harness) -> void:
	h = harness
	_events = Events.new()
	_events.h = h
	_wards = Wards.new()
	_wards.h = h
	h._hud.reset_world_state()
	h._hud.update_band_alerts(_events._roster())
	_bar = await EventBar.mount(h)
	h._hud.set_event_dock(_bar)
	var labels := {}
	for index in Events.WARDS:
		labels[str(WARD_BASE + index)] = Events.WARD_NAMES[index]
	_bar.set_band_labels(labels)
	await _deaths()
	await _gone_and_charts()
	await _places_and_species()
	await _read_and_follow()
	await _cost()
	await _discovery()
	await _wards_rules()
	await _no_press_reaches_map()
	EventBar.release(h, _bar)
	await h._settle()


## No press on the orb, `Needs you`, a need's panel, All events or All wards reaches the map under it.
func _no_press_reaches_map() -> void:
	h._hud.close_views()
	h._hud.update_band_alerts(_events._roster())
	await h._settle()
	var needs = NeedProbe.controller(h._hud)
	var orb: TurnOrb = h._hud.turn_orb
	var disc := orb.find_child("Orb", true, false) as Control
	h._unhandled_press_seen = false
	_press_right(h.get_viewport().get_visible_rect().get_center(), true)
	_check("the sweep does see a press on bare map", h._unhandled_press_seen)
	_press_right(Vector2(-10.0, -10.0), false)
	var leaks := _leaks(disc, func(at: Vector2) -> bool:
		return at.distance_to(disc.size * 0.5) <= disc.size.x * 0.5)
	_check("no press on the orb's disc, ring and all, reaches the map (%s)" % str(leaks), leaks.is_empty())
	for part: String in ["NeedLine", "NeedPager"]:
		var control := orb.find_child(part, true, false) as Control
		var found := _leaks(control) if control.is_visible_in_tree() else [Vector2.ZERO]
		_check("…nor on its %s (%s)" % [part, str(found)], found.is_empty())
	var open: Array = needs.Model.open(needs.needs())
	needs._key = open[0].key
	needs._index = 0
	needs._draw_orb()
	needs.show_panel()
	await h._settle()
	await h._settle()
	_check_surface("a need's panel", needs.panel)
	needs.close_panel()
	for surface: Array in [["Needs you", func() -> void: needs.open_view(), func() -> Control: return needs.view],
			["All events", func() -> void: h._hud._eventlog.open(), func() -> Control: return _view()],
			["All wards", func() -> void: h._hud._wards.open(), func() -> Control: return h._hud._wards.view]]:
		(surface[1] as Callable).call()
		await h._settle()
		await h._settle()
		_check_surface(surface[0], (surface[2] as Callable).call())
		h._hud.close_views()
		await h._settle()


func _check_surface(named: String, surface: Control) -> void:
	var shown := surface != null and surface.is_visible_in_tree() and surface.get_global_rect().has_area()
	var leaks := _leaks(surface) if shown else [Vector2.ZERO]
	_check("no press on %s reaches the map (%d, %s)" % [named, leaks.size(), str(leaks.slice(0, 4))],
		leaks.is_empty())


## Where on `surface` a press goes through to the map, in its own px.
func _leaks(surface: Control, inside := Callable()) -> Array:
	var out: Array = []
	# A press on `✕` or a link would close or redraw what is being swept.
	var to_screen := surface.get_global_transform_with_canvas()
	var y := 1.0
	while y < surface.size.y:
		var x := 1.0
		while x < surface.size.x:
			var at := Vector2(x, y)
			if not inside.is_valid() or inside.call(at):
				h._unhandled_press_seen = false
				_press_right(to_screen * at, true)
				if h._unhandled_press_seen:
					out.append(at)
				_press_right(Vector2(-10.0, -10.0), false)
			x += SWEEP_STEP
		y += SWEEP_STEP
	return out


## The right button is routed as the left one is, and no button or line acts on it.
func _press_right(at: Vector2, down: bool) -> void:
	var window_point := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), at)
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_RIGHT
	event.pressed = down
	event.position = window_point
	event.global_position = window_point
	h.get_viewport().push_input(event)


## Row 21: a finished discovery is told in All events, and its link opens Knowledge on what is new.
func _discovery() -> void:
	_bar.reset()
	h._hud._push_knowledge_attention([{HudKnowledgeVocab.NODE_NEW: true,
		HudKnowledgeVocab.NODE_STATE: HudKnowledgeVocab.NODE_STATE_KNOWN, HudKnowledgeVocab.NODE_LABEL: "Pottery"}])
	h._hud._eventlog.open()
	await h._settle()
	var told: Array = _all_lines().filter(func(line) -> bool: return line.text.contains("Pottery learned"))
	if told.size() == 1:
		_view().picked.emit(told[0].key)
		await h._settle()
	var link := _view().content().find_child("KnowledgeLink", true, false) as Button
	_check("a finished discovery is a line in All events with its `Knowledge` link (%d)" % told.size(),
		told.size() == 1 and link != null)
	if link != null:
		link.pressed.emit()
		await h._settle()
	_check("…which opens Knowledge and closes All events",
		h._hud._knowledge.is_open() and not h._hud._eventlog.is_open())
	h._hud._knowledge.close()
	h._hud._push_knowledge_attention([])
	_bar.reset()
	await h._settle()


func _check(label: String, ok: bool) -> void:
	h._assert_hud("view rules: " + label, ok)


# ---- all events -------------------------------------------------------------------

func _row(tick: int, kind: String, label: String, detail: String) -> Dictionary:
	return _events._row(tick, kind, label, detail)


func _view() -> EventLogView:
	return h._hud._eventlog.view


func _open() -> void:
	h._hud._eventlog.open()
	await h._settle()


func _fresh(rows: Array) -> void:
	h._hud.close_listing()
	_bar.reset()
	_bar.ingest_events(rows)
	await _open()


func _all_lines() -> Array:
	var out: Array = []
	for turn: Model.Turn in _view().model.turns:
		out.append_array(turn.lines)
	return out


func _line(part: String) -> Model.Line:
	for line: Model.Line in _all_lines():
		if line.text.contains(part):
			return line
	return null


func _pick(part: String) -> bool:
	var line := _line(part)
	if line == null:
		return false
	_view().picked.emit(line.key)
	await h._settle()
	return true


func _detail() -> Control:
	return _view().content().find_child("Detail", true, false)


func _words(root: Node) -> String:
	var parts := PackedStringArray()
	for node: Node in [root] + root.find_children("*", "", true, false):
		if node is Label:
			parts.append((node as Label).text)
		elif node is Button:
			parts.append((node as Button).text)
	return " | ".join(parts)


func _deaths() -> void:
	await _fresh([
		_row(10, "died", "3 elders died of hunger in Band 5", "band=5 count=3 bracket=elder cause=hunger"),
		_row(10, "died", "2 children died of hunger in Band 6", "band=6 count=2 bracket=child cause=hunger"),
		_row(10, "died", "3 workers died of cold in Band 7", "band=7 count=3 bracket=working cause=cold"),
		_row(11, "died", "2 children died of hunger in Band 5", "band=5 count=2 bracket=child cause=hunger"),
		_row(11, "died", "3 children died of hunger in Band 6", "band=6 count=3 bracket=child cause=hunger")])
	var said := ""
	for line: Model.Line in _all_lines():
		if line.tick == 10:
			_view().picked.emit(line.key)
			await h._settle()
			said += _words(_detail())
	_check("a summed death keeps cause and who, per ward (%s)" % said, said.contains("2 children of hunger")
		and said.contains("3 of cold") and said.contains("3 elders of hunger"))
	var shared := _all_lines().filter(func(line: Model.Line) -> bool: return line.tick == 11)
	_check("the line names the cause all share (%s)" % str(shared.map(func(l): return l.text)),
		shared.size() == 1 and shared[0].text == "5 died of hunger")


func _gone_and_charts() -> void:
	await _fresh([
		_row(11, "migrated", "3 left Band %d" % GONE_BAND, "band=%d count=3 direction=out" % GONE_BAND),
		_row(11, "migrated", "9 joined Band %d" % GONE_BAND, "band=%d count=9 direction=in" % GONE_BAND)])
	var said := _words(_view().content())
	_check("a band gone from the roster keeps the dock's name, never `1 bands` (%s)" % said,
		said.contains("3 left Band %d" % GONE_BAND) and not said.contains("1 bands"))
	var rows := [
		_row(9, "born", "2 children were born in Band 5", "band=5 count=2"),
		_row(10, "died", "3 workers died of cold in Band 5", "band=5 count=3 bracket=working cause=cold"),
		_row(10, "died", "4 elders died of old age in Band 6", "band=6 count=4 bracket=elder cause=age"),
		_row(10, "born", "2 children were born in Band 5", "band=5 count=2")]
	await _fresh(rows)
	for line: Model.Line in _all_lines():
		if line.tick == 10 and line.text.contains("4 died"):
			_view().picked.emit(line.key)
	await h._settle()
	var died: Array = []
	var born: Array = []
	for chart in _view().model.detail.charts:
		for bar in chart.bars:
			if bar.turn == 10:
				(died if chart.what == "died" else born).append(bar.count)
	_check("the chosen turn's bar shows the line's own figure (died %s, born %s)" % [died, born],
		died == [4] and born == [2])
	var more := _view().content().find_child("More_died", true, false) as Control
	_check("…and the other rows' part stands on it with its figure on hover (%s)"
		% (more.tooltip_text if more != null else "none"), more != null and more.tooltip_text == "+3 more")


func _places_and_species() -> void:
	await _fresh([_row(12, "site_discovered", "Good river bend", "category=settle_site at (64,36)")])
	_check("a found place has `Show on the map`", _view().content().find_child("ShowOnMap", true, false) != null)
	await _fresh([
		_row(12, "predator_sighted", "Grey wolves sighted at (6, 1)", "species=Grey Wolf x=6 y=1"),
		_row(12, "predator_sighted", "Grey wolves sighted at (9, 4)", "species=Grey Wolf x=9 y=4")])
	var holder := _detail()
	var links := holder.find_children("ShowOnMap*", "Button", true, false)
	var at_foot := links.filter(func(b: Node) -> bool: return b.get_parent() == holder)
	_check("a folded line has the link on each part and none at the foot (%d, %d)" % [links.size(), at_foot.size()],
		links.size() == 2 and at_foot.is_empty())
	await _fresh([_row(12, "battle_started", "Grey Wolf attacks Band 5",
		"band=5 battle=3 army=0 militia=4 pack=6 species=Grey Wolf")])
	var painting: Dictionary = _view().model.detail.painting
	_check("an animal's attack wears the animal (%s)" % painting,
		painting == HudPaintingVocab.for_herd("Grey Wolf", false) and not painting.is_empty())
	_bar.set_detail_level(HudEventVocab.RUNG_ROUTINE)
	await _fresh([
		_row(12, "sow", "A field at (1, 4) is slipping", "status=slipping rung=forage:field x=1 y=4 band=5"),
		_row(12, "sow", "A field at (2, 4) is slipping", "status=slipping rung=forage:field x=2 y=4 band=5")])
	await _pick("fields slipping")
	var quiet := _detail().find_children("Said", "Label", true, false).map(
		func(label: Label) -> String: return label.text)
	_check("the same thing is not said twice under a heading (%s)" % str(quiet),
		quiet.all(func(text: String) -> bool: return not text.to_lower().contains("slipping")))
	_bar.set_detail_level(HudEventVocab.DEFAULT_DETAIL_LEVEL)


func _read_and_follow() -> void:
	await _fresh(_events._history())
	_bar.ingest_events([_row(Events.NOW + 1, "died", "3 workers died of cold in Band 5",
		"band=5 count=3 bracket=working cause=cold")])
	await h._settle()
	_check("what is shown while All events is open counts as read", not _bar.has_unread_alert())
	await _fresh(_events._history())
	_view().turn(1)
	await h._settle()
	var key := ""
	for node: Node in _view().content().find_children("*", "Button", true, false):
		if node.has_meta(EventLogView.LINE_META):
			key = node.get_meta(EventLogView.LINE_META)
	_view().picked.emit(key)
	await h._settle()
	var many: Array = []
	for index in 14:
		many.append(_row(Events.NOW + 1, "army_closing", "New thing %d" % index, ""))
	_bar.ingest_events(many)
	await h._settle()
	_check("the page follows the chosen line when a turn arrives (page %d)" % _view().page(),
		_view().model.selected.key == key and _view().content().find_child("Wash", true, false) != null)


func _cost() -> void:
	h._hud.close_listing()
	var big: Array = []
	for turn in range(1, PERF_TURNS + 1):
		for index in PERF_ROWS:
			var band := 2000 + index % 30
			match index % 3:
				0: big.append(_row(turn, "born", "2 children were born in Band %d" % band, "band=%d count=2" % band))
				1: big.append(_row(turn, "migrated", "2 left Band %d" % band, "band=%d count=2 direction=out" % band))
				2: big.append(_row(turn, "army_sighted", "A thing %d" % index, "unit=%d x=1 y=2" % index))
	_bar.reset()
	_bar.ingest_events(big)
	var started := Time.get_ticks_usec()
	_bar._render()
	var drawn := (Time.get_ticks_usec() - started) / 1000.0
	_check("the map's lines redraw from the newest turns (%.1f ms)" % drawn, drawn < LINES_LIMIT_MSEC)
	started = Time.get_ticks_usec()
	h._hud._eventlog.open()
	var opened := (Time.get_ticks_usec() - started) / 1000.0
	_check("opening All events on %d events is quick (%.1f ms)" % [big.size(), opened], opened < OPEN_LIMIT_MSEC)
	await h._settle()
	h._hud.close_listing()
	_bar.reset()


# ---- all wards --------------------------------------------------------------------

func _wards_view() -> WardsView:
	return h._hud._wards.view


func _lead(entity: int) -> String:
	var line := _wards_view().content().find_child("Line_%d" % entity, true, false)
	return _words(line)


func _item(entity: int) -> WardsModelScript.Line:
	for item in _wards_view().model.items:
		if item is WardsModelScript.Line and item.entry.entity == entity:
			return item
	return null


func _entries() -> Array:
	return _wards_view().model.items.filter(func(item) -> bool: return item is WardsModelScript.Line)


func _mouse(at: Vector2, pressed: Variant = null) -> void:
	var event: InputEventMouse
	if pressed == null:
		event = InputEventMouseMotion.new()
	else:
		var button := InputEventMouseButton.new()
		button.button_index = MOUSE_BUTTON_LEFT
		button.pressed = pressed
		event = button
	event.position = at
	event.global_position = at
	h.get_viewport().push_input(event, true)


func _click(control: Control) -> void:
	var at := control.get_global_rect().get_center()
	_mouse(at)
	_mouse(at, true)
	await h.get_tree().process_frame
	_mouse(at, false)
	await h._settle()


## Sorts until `wanted` is on, by the view's own signal.
func _sort(wanted: String) -> void:
	while h._hud._wards.sort() != wanted:
		_wards_view().sorted.emit(1)
	await h._settle()


func _wards_rules() -> void:
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	# A list an earlier chapter left standing would take the presses meant for this one.
	var left_over: Array = h.find_children("*", "BandCityPanel", true, false).filter(
		func(node: CanvasLayer) -> bool: return node.visible)
	for node: CanvasLayer in left_over:
		node.visible = false
	h.add_child(panel)
	await h.get_tree().process_frame
	h._hud.set_band_city_panel(panel)
	panel.set_active_tab(BandCityPanel.ZONE_BAND)
	var city: Array = _wards._city()
	# One ward on Crafts, one teaching with no hands free.
	city[0][HudTribeVocab.KEY_WARD_FOCUS] = 2
	city[1][HudTribeVocab.KEY_WARD_FOCUS] = 3
	city[1]["idle_workers"] = 0
	var record := func(payload: Dictionary) -> void:
		_lines.append(String(h.MAIN_SCRIPT.format_tribe_command(payload).get("line", "")))
	var lit := func(tile: Vector2i) -> void: _lit.append(tile)
	h._hud.tribe_command_requested.connect(record)
	h._hud.ward_lit.connect(lit)
	h._hud.update_band_alerts(city)
	h._hud._bandpanel.render_city(Wards.CITY_ID)
	await h._settle()
	h._hud._wards.open()
	await h._settle()
	await _sort(V.SORT_NEEDS)
	await _rename()
	await _hover()
	await _words_on_lines()
	await _sorted_figures()
	await _focus()
	await _regroup(city)
	await _picks(panel, city)
	h._hud.tribe_command_requested.disconnect(record)
	h._hud.ward_lit.disconnect(lit)
	h._hud._bandpanel._city_page_id = HudTribeVocab.NO_CITY
	h._hud.set_band_city_panel(null)
	panel.queue_free()
	for node: CanvasLayer in left_over:
		node.visible = true
	await h._settle()


func _rename() -> void:
	var content := _wards_view().content()
	(content.find_child("Rename", true, false) as Button).pressed.emit()
	await h._settle()
	var field := _wards_view().content().find_child("RenameField", true, false) as RenameField
	field.text = "Typed"
	h._hud._wards.refresh()
	await h._settle()
	field = _wards_view().content().find_child("RenameField", true, false) as RenameField
	_check("a redraw spares the field and what is typed (%s)" % (field.text if field else "gone"),
		field != null and field.text == "Typed")
	_lines.clear()
	var next := _wards_view().content().find_child("Sort", true, false).find_children(
		"*", "HBoxContainer", true, false)[0] as LookStyle.LookPick
	await _click(next.next_button)
	_check("a press elsewhere does what it says and ends the rename, sending nothing (%s, %s)"
		% [h._hud._wards.sort(), _lines],
		h._hud._wards.sort() != V.SORT_NEEDS and _lines.is_empty()
			and _wards_view().content().find_child("RenameField", true, false) == null)
	await _sort(V.SORT_NEEDS)


func _hover() -> void:
	var entry: WardsReads.Entry = (_entries()[0] as WardsModelScript.Line).entry
	var line := _wards_view().content().find_child("Line_%d" % entry.entity, true, false) as Button
	var name_link := line.find_child("Name", true, false) as Button
	_mouse(line.get_global_rect().position + Vector2(10, 32))
	_mouse(name_link.get_global_rect().get_center())
	await h.get_tree().process_frame
	_check("the name lights its ward too (%s)" % str(_lit.slice(-2)), not _lit.is_empty() and _lit.back() == entry.at)
	_lit.clear()
	h._hud._wards.refresh()
	await h._settle()
	_check("a redraw under a still mouse keeps it lit (%s)" % str(_lit), _lit.is_empty() or _lit.back() == entry.at)
	_mouse(Vector2(2, 2))
	await h.get_tree().process_frame
	_check("…and leaving puts it out", not _lit.is_empty() and _lit.back() == V.LIT_NONE)


func _words_on_lines() -> void:
	var crafted: Array = _entries().filter(
		func(item) -> bool: return item.entry.focus != HudTribeVocab.WARD_FOCUS_NONE)
	var said := crafted.map(func(item) -> String: return _lead(item.entry.entity))
	var labels: Array = HudTribeVocab.WARD_FOCUSES.map(func(spec: Dictionary) -> String: return spec["label"])
	_check("each ward with a focus says it on its line (%d)" % crafted.size(), not crafted.is_empty()
		and crafted.all(func(item) -> bool:
			var word := String(labels[HudTribeVocab.WARD_FOCUSES.map(
				func(spec: Dictionary) -> int: return int(spec["focus"])).find(item.entry.focus)])
			return _lead(item.entry.entity).contains(word)))
	var idle_none: Array = crafted.filter(func(item) -> bool:
		return HudTribeVocab.WARD_FOCUS_NOBODY_TIPS.has(item.entry.focus) and item.entry.spare <= 0)
	_check("…with `nobody free` beside it where so (%d)" % idle_none.size(), not idle_none.is_empty()
		and idle_none.all(func(item) -> bool: return _lead(item.entry.entity).contains("nobody free")))
	await h._save("view_rules_focus_words")


func _sorted_figures() -> void:
	for sort: String in [V.SORT_PEOPLE, V.SORT_WORKING, V.SORT_MORALE]:
		await _sort(sort)
		var first: WardsModelScript.Line = _entries()[0]
		var figure := HudArmyVocab.grouped(first.entry.people)
		if sort == V.SORT_WORKING:
			figure = HudArmyVocab.grouped(first.entry.working_age - first.entry.idle)
		elif sort == V.SORT_MORALE:
			figure = "%d%%" % roundi(first.entry.read.morale * 100.0)
		_check("sorted by %s the leading column says it (%s %s)" % [sort, first.big, first.words],
			first.big == figure)
	await _sort(V.SORT_NEEDS)


func _focus_pick() -> LookStyle.LookPick:
	return _wards_view().content().find_child("Focus", true, false).find_children(
		"*", "HBoxContainer", true, false)[0]


func _focus() -> void:
	var ids: Array = _entries().map(func(item) -> int: return item.entry.entity)
	_wards_view().picked.emit(ids[0])
	await h._settle()
	_lines.clear()
	var before := _focus_pick().name_button.text
	for _step in 2:
		_focus_pick().next_button.pressed.emit()
		await h._settle()
	_check("stepping shows at once and sends nothing yet (%s to %s, %s)" % [before,
		_focus_pick().name_button.text, _lines], _lines.is_empty() and _focus_pick().name_button.text != before)
	await h.get_tree().create_timer(FOCUS_REST_WAIT, true, false, true).timeout
	_check("…and sends once when the player rests (%s)" % str(_lines), _lines.size() == 1)
	# Two wards, each left before the rest: one command apiece.
	var roster: Array = h._hud._band_labor.player_bands()
	var first := _item(ids[1]).entry
	var second := _item(ids[2]).entry
	_lines.clear()
	var wanted: Array[String] = []
	for pair: Array in [[first, 4], [second, 1]]:
		_wards_view().picked.emit(pair[0].entity)
		await h._settle()
		var target := 0
		for index in HudTribeVocab.WARD_FOCUSES.size():
			if int(HudTribeVocab.WARD_FOCUSES[index]["focus"]) == pair[1]:
				target = index
		var at := 0
		for index in HudTribeVocab.WARD_FOCUSES.size():
			if int(HudTribeVocab.WARD_FOCUSES[index]["focus"]) == pair[0].focus:
				at = index
		var steps := posmod(target - at, HudTribeVocab.WARD_FOCUSES.size())
		for _step in steps:
			_focus_pick().next_button.pressed.emit()
			await h._settle()
		if steps > 0:
			wanted.append("city_focus 0 %d %s" % [int(pair[0].dict["band_id"]),
				HudTribeVocab.WARD_FOCUSES[target]["token"]])
	_wards_view().picked.emit(ids[0])
	await h._settle()
	_check("two wards stepped send exactly their two commands (%s of %s, %d bands)" % [_lines, wanted,
		roster.size()], wanted.size() == 2 and _lines == wanted)


func _grouped_truly() -> Array[String]:
	var wrong: Array[String] = []
	var head := ""
	for item in _wards_view().model.items:
		if item is WardsModelScript.Head:
			head = item.title
		elif head != V.GROUP_TITLES[WardsModelScript.group_of(item.entry)]:
			wrong.append("%s under %s" % [item.entry.name, head])
	return wrong


func _regroup(city: Array) -> void:
	var turn: int = h._hud.turn_orb.turn_number()
	var picked: int = (_entries()[0] as WardsModelScript.Line).entry.entity
	_wards_view().picked.emit(picked)
	await h._settle()
	var changed := city.duplicate(true)
	for ward: Dictionary in changed:
		if int(ward["entity"]) == picked:
			ward["morale"] = 0.9
			ward["turns_of_food"] = 40.0
	h._hud.update_band_alerts(changed)
	await h._settle()
	_check("within a turn the order holds", (_entries()[0] as WardsModelScript.Line).entry.entity == picked)
	h._hud.update_overlay(turn + 1, {})
	h._hud.update_band_alerts(changed.duplicate(true))
	await h._settle()
	await h._settle()
	_check("a new turn groups afresh, the picked line still picked (%s)" % str(_grouped_truly()),
		_grouped_truly().is_empty() and h._hud._wards._selected == picked and _item(picked).selected)


func _picks(panel: BandCityPanel, city: Array) -> void:
	var ward := int(city[3]["entity"])
	h._hud._bandpanel.jump_to_band_entity(ward)
	await h._settle()
	_check("a jump to a band closes All wards", not h._hud.is_listing_open() and panel._root.visible)
	for press: Array in [["line", h._hud.turn_orb.line_pressed], ["arrows", h._hud.turn_orb.step_pressed]]:
		h._hud._wards.open()
		await h._settle()
		(press[1] as Signal).emit()
		await h._settle()
		_check("a press of the orb's %s closes it" % press[0], not h._hud._wards.is_open())
		h._hud.close_listing()
	h._hud._eventlog.open()
	await h._settle()
	h._hud.show_band_work_tab(int(city[3]["band_id"]))
	await h._settle()
	_check("a band picked from elsewhere closes All events", not h._hud._eventlog.is_open())
	_check("…and the `Work` link's press lands on that band's Work page",
		panel._active_tab == BandCityPanel.ZONE_WORK
		and int(h._hud._band_labor.panel_band().get("entity", -1)) == int(city[3]["entity"]))
	# The map view parks a big view, a big view asked for closes the map view, and Esc takes one at a time.
	# The map itself is not stood up here: the layout's two halves of its wiring are.
	var layout = h._hud._layout
	var close_map := func() -> void: layout.set_map_view_open(false)
	layout.map_view_close_wanted.connect(close_map)
	for opener: Array in [["All wards", func() -> void: h._hud._wards.open()],
			["All events", func() -> void: h._hud._eventlog.open()],
			["Needs you", func() -> void: h._hud._needs.open_view()]]:
		(opener[1] as Callable).call()
		await h._settle()
		h._hud._layout.set_map_view_open(true)
		await h._settle()
		_check("the map view parks %s, which comes back when it goes" % opener[0],
			h._hud.is_listing_open() and not h._hud._layout.listing_open())
		h._hud._layout.set_map_view_open(false)
		await h._settle()
		_check("…%s is back" % opener[0], h._hud.is_listing_open() and h._hud._layout.listing_open())
		h._hud._layout.set_map_view_open(true)
		await h._settle()
		(opener[1] as Callable).call()
		await h._settle()
		_check("…and %s closes the map view" % opener[0], not h._hud._layout.map_view_open())
		h._hud.close_views()
		await h._settle()
	layout.map_view_close_wanted.disconnect(close_map)
	var script = preload("res://src/scripts/Main.gd")
	_check("Esc takes the map view before a listing, one at a time",
		script.escape_claimant(false, false, false, false, false, false, false, false, false, false, false, false,
			true, true) == script.ESC_MAP_VIEW)
	h._hud._wards.open()
	await h._settle()
	h._hud._wards.view.picked.emit(ward)
	h._hud._eventlog._ward = WARD_BASE
	h._hud.reset_world_state()
	await h._settle()
	_check("a world change shuts All wards and forgets its state (%d)" % h._hud._wards._selected,
		not h._hud.is_listing_open() and h._hud._wards._selected < 0 and h._hud._eventlog._ward == 0)
