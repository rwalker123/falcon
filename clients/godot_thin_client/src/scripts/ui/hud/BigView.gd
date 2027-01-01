class_name BigView
extends Control

## **One job made large**: a heading line (the name, quiet words, the verbs, `✕`) over sections in two
## columns, one where the room is under two. It is as tall as what it holds; what is taller than the room
## is read a page of whole rows at a time, with no scroll bar. It draws `JobModel`'s `sections` and reports
## presses; it decides nothing. Nodes are patched in place, so a snapshot under the pointer does not
## rebuild what is being pressed or dragged.

signal action_requested(action: Dictionary, source: Control)
signal closed
## The height what it holds asks for; the layout gives it no more than the room.
signal height_wanted(height: float)

const KeyboardArbiter := preload("res://src/scripts/KeyboardArbiter.gd")
const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")
const ACTION_META := &"job_action"
## A section's kind, on its root; a harness finds sections by it.
const SECTION_META := &"job_section"
const CHART_META := &"job_chart"

## `ScreenLayout.big_fit` of where it stands.
var _fit: Dictionary = {}
var _model: Dictionary = {}
var _heading: Label = null
var _quiet: HBoxContainer = null
var _verbs: HBoxContainer = null
var _close: Button = null
var _scroll: ScrollContainer = null
var _grid: HBoxContainer = null
var _columns: Array[VBoxContainer] = []
var _pager: HBoxContainer = null
var _previous: Button = null
var _next: Button = null
var _page_words: Label = null
## The most height it may take (`ScreenLayout`'s big room).
var _room_height := 0.0
## Where each page starts, in the grid's px, and the page shown.
var _starts: Array[float] = [0.0]
var _page := 0
var _repage_queued := false
## Section kind to its root, kept across snapshots.
var _sections: Dictionary = {}


func _init() -> void:
	name = "BigView"
	theme = LookStyle.theme()
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_force_pass_scroll_events = false
	_heading = LookStyle.heading()
	_heading.add_theme_font_size_override("font_size", J.HEADING_FONT)
	_heading.name = "Heading"
	add_child(_heading)
	_quiet = _row("Quiet", J.ROW_GAP * 2)
	add_child(_quiet)
	_verbs = _row("Verbs", V.VERB_GAP)
	add_child(_verbs)
	_close = LookStyle.close_button(func() -> void: closed.emit())
	_close.name = "Close"
	_close.focus_mode = Control.FOCUS_NONE
	add_child(_close)
	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_scroll.gui_input.connect(_on_wheel)
	add_child(_scroll)
	_build_pager()
	_grid = HBoxContainer.new()
	_grid.add_theme_constant_override("separation", int(J.COLUMN_GAP))
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.minimum_size_changed.connect(_queue_repage)
	_scroll.add_child(_grid)
	for index in 2:
		var column := _stack(J.SECTION_GAP)
		column.name = "Column%d" % index
		column.custom_minimum_size.x = J.COLUMN_WIDTH
		_grid.add_child(column)
		_columns.append(column)


static func _row(node_name: String, gap: int) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = node_name
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", gap)
	return row


static func _stack(gap: float) -> VBoxContainer:
	var stack := VBoxContainer.new()
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.add_theme_constant_override("separation", int(gap))
	return stack


func _enter_tree() -> void:
	get_viewport().gui_focus_changed.connect(_on_focus_changed)


## Stand in `rect` (screen px), laid out by `fit` (`ScreenLayout.big_fit`), with `room_height` the most it
## may ask for.
func place(rect: Rect2, fit: Dictionary, room_height: float) -> void:
	_fit = fit
	_room_height = room_height
	position = rect.position
	size = rect.size
	_layout()


func show_job(model: Dictionary) -> void:
	_model = model
	_layout()


func model() -> Dictionary:
	return _model


## The root of the section of `kind`, `null` when the job has none.
func section(kind: String) -> Control:
	var found: Control = _sections.get(kind)
	return found if found != null and found.visible else null


## Scroll `kind` into view, after the layout has settled.
func show_section(kind: String) -> void:
	if kind == "":
		return
	await get_tree().process_frame
	await get_tree().process_frame
	var found := section(kind)
	if found != null:
		show_control(found)


func to_top() -> void:
	_page = 0
	_show_page()


func page() -> int:
	return _page


func pages() -> int:
	return _starts.size()


func _build_pager() -> void:
	_pager = _row("Pager", J.ROW_GAP * 2)
	_pager.alignment = BoxContainer.ALIGNMENT_CENTER
	_pager.visible = false
	_previous = _page_button(LookStyle.PREV_GLYPH, "page_previous", -1)
	_page_words = LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET)
	_pager.add_child(_page_words)
	_next = _page_button(LookStyle.NEXT_GLYPH, "page_next", 1)
	_pager.move_child(_page_words, _previous.get_index() + 1)
	add_child(_pager)


func _page_button(glyph: String, node_name: String, direction: int) -> Button:
	var button := LookStyle.link(glyph, turn.bind(direction), LookStyle.SIDE_SIZE)
	button.name = node_name
	button.custom_minimum_size = Vector2.ONE * LookStyle.HIT_HEIGHT
	_pager.add_child(button)
	return button


## Turn `direction` pages.
func turn(direction: int) -> void:
	_page = clampi(_page + direction, 0, _starts.size() - 1)
	_show_page()


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or _starts.size() < 2:
		return
	var direction := KeyboardArbiter.page_direction(event)
	if direction == 0:
		return
	turn(direction)
	get_viewport().set_input_as_handled()


## The wheel turns pages, so a row is never left half shown.
func _on_wheel(event: InputEvent) -> void:
	var press := event as InputEventMouseButton
	if press == null or press.button_index not in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		return
	if press.pressed:
		turn(1 if press.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1)
	_scroll.accept_event()


func _on_focus_changed(control: Control) -> void:
	if _grid.is_ancestor_of(control):
		show_control(control)


## Turn to the page holding `control`'s top.
func show_control(control: Control) -> void:
	var top := control.global_position.y - _grid.global_position.y
	var held := 0
	for index in _starts.size():
		if _starts[index] <= top + J.PAGE_SLACK:
			held = index
	_page = held
	_show_page()


func _queue_repage() -> void:
	if _repage_queued or not is_inside_tree():
		return
	_repage_queued = true
	# The wrapped words and the columns settle a frame after they are filled.
	await get_tree().process_frame
	_repage_queued = false
	_repage()


## Cut what is held into pages of whole rows and ask for the height it needs.
func _repage() -> void:
	if _model.is_empty() or _fit.is_empty():
		return
	var top := _scroll.position.y
	var content := _grid.get_combined_minimum_size().y
	var room := _room_height - top - J.PAD_FOOT
	_starts = [0.0]
	if content > room + J.PAGE_SLACK:
		room -= J.PAGER_HEIGHT
		var rows: Array[Vector2] = []
		for column in _columns:
			if column.visible:
				_collect_rows(column, rows, room)
		var start := 0.0
		while start + room < content - J.PAGE_SLACK:
			start = _break_after(start, room, rows)
			_starts.append(start)
	_page = mini(_page, _starts.size() - 1)
	_show_page()
	var paged := _starts.size() > 1
	height_wanted.emit(_room_height if paged else ceilf(top + content + J.PAD_FOOT))


## The rows under `stack` as `(top, bottom)` in the grid's px: everything that is not itself a stack or a
## wrapper of one, and anything else taller than `room` is read through to its own parts.
func _collect_rows(stack: Control, rows: Array[Vector2], room: float) -> void:
	for child in stack.get_children():
		var control := child as Control
		if control == null or not control.visible:
			continue
		var wraps := control is VBoxContainer or control is MarginContainer or control is PanelContainer
		if wraps or (control.size.y > room and control.get_child_count() > 0):
			_collect_rows(control, rows, room)
		else:
			var top := control.global_position.y - _grid.global_position.y
			rows.append(Vector2(top, top + control.size.y))


## The lowest cut at most `room` below `start` that runs through no row. A row taller than the room is cut.
static func _break_after(start: float, room: float, rows: Array[Vector2]) -> float:
	var cut := start + room
	var moved := true
	while moved:
		moved = false
		for row in rows:
			if row.x > start and row.x < cut and row.y > cut:
				cut = row.x
				moved = true
	return cut


func _show_page() -> void:
	var paged := _starts.size() > 1
	var top := _scroll.position.y
	var content := _grid.get_combined_minimum_size().y
	var start: float = _starts[_page]
	var end: float = _starts[_page + 1] if _page + 1 < _starts.size() else content
	_scroll.size.y = maxf(end - start, 0.0) if paged else content
	_scroll.scroll_vertical = roundi(start)
	# And again once the container has taken the new height: the bar clamps to the old one until then.
	_scroll.set_deferred("scroll_vertical", roundi(start))
	_pager.visible = paged
	if not paged:
		return
	_page_words.text = HudFormVocab.PAGE_OF % [_page + 1, _starts.size()]
	_previous.disabled = _page == 0
	_next.disabled = _page == _starts.size() - 1
	_pager.position = Vector2(_scroll.position.x, _room_height - J.PAD_FOOT - J.PAGER_HEIGHT)
	_pager.size = Vector2(_scroll.size.x - J.SCROLL_GUTTER, J.PAGER_HEIGHT)


func _layout() -> void:
	if _model.is_empty() or _fit.is_empty() or size.x <= 0.0:
		return
	var pad := float(_fit[ScreenLayout.FIT_PAD])
	var gap := float(_fit[ScreenLayout.FIT_GAP])
	var two: bool = _fit[ScreenLayout.FIT_TWO]
	var column := float(_fit[ScreenLayout.FIT_COLUMN])
	var width := column * 2.0 + gap if two else column
	(_columns[0].get_parent() as Control).add_theme_constant_override("separation", roundi(gap))
	var under := _set_heading(pad, width)
	_scroll.position = Vector2(pad, J.PAD_TOP + J.HEADING_ROW + under)
	_scroll.size.x = width + J.SCROLL_GUTTER
	_set_sections(two, width, gap)
	_queue_repage()


## Answers the height the quiet words take under the heading, 0 where they fit beside it.
func _set_heading(pad: float, width: float) -> float:
	_heading.text = String(_model.get("title", ""))
	_heading.position = Vector2(pad, J.PAD_TOP)
	var right := pad + width
	# Measured off the font: the label's own minimum lags a change of wrapping by a frame.
	var font := _heading.get_theme_font("font")
	var font_size := _heading.get_theme_font_size("font_size")
	var one := font.get_string_size(_heading.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size)
	# A name that would run under the close mark wraps, and all below it moves down.
	var title_room := right - LookStyle.CLOSE_HIT.x - V.CLOSE_GAP - pad
	var wrapped := one.x > title_room
	var extra := 0.0
	_heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if wrapped else TextServer.AUTOWRAP_OFF
	# Or the size set below is held to the minimum of the last wrapping.
	_heading.update_minimum_size()
	if wrapped:
		var tall := font.get_multiline_string_size(_heading.text, HORIZONTAL_ALIGNMENT_LEFT, title_room,
			font_size).y
		_heading.size = Vector2(title_room, tall)
		extra = tall - one.y
	else:
		_heading.size = Vector2(ceilf(one.x), one.y)
	_close.position = Vector2(right - LookStyle.CLOSE_HIT.x, J.PAD_TOP)
	_patch_links(_verbs, _model.get("verbs", []), LookStyle.VERB_SIZE, "word")
	var verbs_width := _verbs.get_combined_minimum_size().x
	_verbs.position = Vector2(_close.position.x - V.CLOSE_GAP - verbs_width, J.PAD_TOP)
	_verbs.size = Vector2(verbs_width, LookStyle.HIT_HEIGHT)
	_patch_links(_quiet, _model.get("quiet", []), LookStyle.SIDE_SIZE, "text")
	var from := _heading.position.x + _heading.size.x + V.HEADING_GAP
	# A long name leaves no room for the verbs, which then stand on the line under.
	var crowded := from > _verbs.position.x
	var under := extra
	var second_row := J.PAD_TOP + J.HEADING_ROW + extra
	if crowded:
		_verbs.position = Vector2(right - verbs_width, second_row)
		from = pad
		under += LookStyle.HIT_HEIGHT
	var room := maxf(_verbs.position.x - from - V.HEADING_GAP, 0.0)
	var wraps := _quiet.get_combined_minimum_size().x > room
	var row_top := J.PAD_TOP + J.HEADING_ROW + under
	if wraps:
		_quiet.position = Vector2(pad, row_top)
		under += LookStyle.HIT_HEIGHT
	else:
		_quiet.position = Vector2(from, second_row if crowded else J.PAD_TOP + J.HEADING_FONT * 0.3)
	_quiet.size = Vector2(width if wraps else room, LookStyle.HIT_HEIGHT)
	return under


## A row of words, each a link where it carries an action.
func _patch_links(row: Container, entries: Array, size_px: int, word_key: String) -> void:
	_trim(row, entries.size())
	for index in entries.size():
		if index >= row.get_child_count():
			row.add_child(_link(size_px))
		var entry: Dictionary = entries[index]
		var button := row.get_child(index) as LookStyle.LookLink
		var action: Dictionary = entry.get("action", {})
		button.text = String(entry[word_key])
		button.set_meta(ACTION_META, action)
		button.disabled = action.is_empty()
		button.plain = action.is_empty()
		# A press the job cannot make yet is dim and says why.
		var refused := not bool(entry.get("enabled", true))
		if refused:
			LookStyle.set_link_enabled(button, false, String(entry.get("reason", "")))
		button.mouse_default_cursor_shape = Control.CURSOR_ARROW if action.is_empty() \
			else Control.CURSOR_POINTING_HAND
		# A switch (`chosen`) is underlined gold when on.
		button.marked = bool(entry.get("chosen", false))
		button.plain = (button.plain and not button.marked) or (entry.has("chosen") and not button.marked)
		button.tooltip_text = String(entry.get("tooltip", ""))
		var ink := LookStyle.INK if button.marked or word_key != "text" else LookStyle.QUIET
		if entry.get("tone", LookStyle.Tone.QUIET) == LookStyle.Tone.DANGER:
			ink = LookStyle.DANGER
		ink = entry.get("color", ink)
		for colour in ["font_color", "font_hover_color", "font_disabled_color", "font_pressed_color"]:
			if refused:
				button.remove_theme_color_override(colour)
			else:
				button.add_theme_color_override(colour, ink)
		button.queue_redraw()


func _link(size_px: int) -> Button:
	var button := LookStyle.link("", Callable(), size_px)
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(func() -> void: _press(button))
	return button


func _press(button: Control) -> void:
	var action: Dictionary = button.get_meta(ACTION_META, {})
	if not action.is_empty():
		action_requested.emit(action, button)


static func _trim(box: Container, count: int) -> void:
	while box.get_child_count() > count:
		var extra := box.get_child(box.get_child_count() - 1)
		box.remove_child(extra)
		extra.queue_free()


# ---- sections -------------------------------------------------------------------

func _set_sections(two: bool, width: float, gap: float) -> void:
	_columns[1].visible = two
	var column_width := minf((width - gap) * 0.5, J.COLUMN_WIDTH) if two else width
	for column in _columns:
		column.custom_minimum_size.x = column_width
	var seen := {}
	var order := [0, 0]
	for data: Dictionary in _model.get("sections", []):
		var kind := String(data.get(J.ID, data[J.KIND]))
		var root: Control = _sections.get(kind)
		if root == null:
			root = _make_section(kind)
			_sections[kind] = root
		var side := int(data[J.SIDE]) if two else 0
		var home := _columns[side]
		if root.get_parent() != home:
			if root.get_parent() != null:
				root.get_parent().remove_child(root)
			home.add_child(root)
		home.move_child(root, mini(order[side], home.get_child_count() - 1))
		order[side] += 1
		root.visible = true
		_fill(root, data, column_width)
		seen[kind] = true
	for kind: String in _sections:
		if not seen.has(kind):
			(_sections[kind] as Control).visible = false


func _make_section(kind: String) -> Control:
	var root := _stack(J.ROW_GAP)
	root.set_meta(SECTION_META, kind)
	root.name = kind.capitalize().replace(" ", "")
	return root


## The child of `root` named `key`, made by `maker` the first time.
static func _part(root: Node, key: String, maker: Callable) -> Control:
	var found := root.get_node_or_null(NodePath(key))
	if found == null:
		found = maker.call()
		found.name = key
		root.add_child(found)
	return found as Control


func _title(root: Node, words: String, right: String = "") -> void:
	var row := _part(root, "Title", func() -> Control:
		var made := _row("Title", J.ROW_GAP)
		var title := LookStyle.heading()
		title.add_theme_font_size_override("font_size", J.TITLE_FONT)
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		made.add_child(title)
		var aside := LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET)
		aside.size_flags_vertical = Control.SIZE_SHRINK_END
		made.add_child(aside)
		return made)
	(row.get_child(0) as Label).text = words
	(row.get_child(1) as Label).text = right


func _wrapped(label: Label) -> Label:
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = 1.0
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


func _fill(root: Control, data: Dictionary, width: float) -> void:
	match String(data[J.KIND]):
		J.S_CHART:
			_fill_chart(root, data, width)
		J.S_LEFT:
			_fill_left(root, data, width)
		J.S_TURNS:
			_fill_turns(root, data, width)
		J.S_NOTES:
			_fill_notes(root, data)
		J.S_CREW:
			_fill_crew(root, data)
			_fill_run_by(root, data)
		J.S_PAINTING:
			_fill_painting(root, data, width)
		J.S_IMPROVE:
			_fill_improve(root, data)
		J.S_KIT:
			_fill_kit(root, data)
		J.S_PARTY:
			_title(root, String(data["title"]))
			_fill_notes(root, data)
			_fill_party_choices(root, data)
		J.S_WHO:
			_fill_who(root, data)
		J.S_CARRY, J.S_CROP:
			_fill_plants(root, data)
		J.S_PLACES:
			_fill_places(root, data)
		J.S_KEEP:
			_fill_keep(root, data, width)
		J.S_ORDER_PRIORITY:
			_fill_order_priority(root, data)
		J.S_EATS:
			_fill_eats(root, data, width)
		J.S_GOODS:
			_fill_goods(root, data, width)
		J.S_COLUMN:
			_fill_column(root, data, width)
		J.S_FACTS:
			_fill_facts(root, data)
		J.S_RUN_BY:
			_fill_run_by(root, data)


func _fill_chart(root: Control, data: Dictionary, width: float) -> void:
	var standing := J.LEAVES_STANDING % (J.LEAVE_PERCENT % SourceForecast.floor_percent(float(data["value"])))
	var note := String(data["note"])
	_title(root, String(data["title"]), standing if note == "" else J.CLAUSE_JOIN.join(
		PackedStringArray([standing, note])))
	var chart := _part(root, "Chart", func() -> Control:
		var made := JobFloorChart.new()
		made.set_meta(CHART_META, true)
		made.floor_changed.connect(func(value: float, committed: bool) -> void:
			var action := JobModel.action(J.OP_FLOOR, {"value": value, "committed": committed})
			action_requested.emit(action, made))
		return made) as JobFloorChart
	chart.custom_minimum_size = Vector2(minf(J.CHART_SIZE.x, width), J.CHART_SIZE.y)
	chart.mouse_filter = Control.MOUSE_FILTER_STOP if bool(data["enabled"]) else Control.MOUSE_FILTER_IGNORE
	chart.focus_mode = Control.FOCUS_ALL if bool(data["enabled"]) else Control.FOCUS_NONE
	chart.set_model((data["model"] as Dictionary).duplicate())
	# A pen has no curve to draw; its settings still stand.
	chart.visible = bool((data["model"] as Dictionary).get("known", true))
	var row := _part(root, "Choices", func() -> Control:
		var made := _row("Choices", J.ROW_GAP * 2)
		var choices := LookStyle.choices()
		choices.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		choices.picked.connect(func(meta: Variant) -> void: action_requested.emit(meta, choices))
		made.add_child(choices)
		var stepper := LookStyle.stepper()
		stepper.lowered.connect(func() -> void: _step_floor(stepper, -1))
		stepper.raised.connect(func() -> void: _step_floor(stepper, 1))
		made.add_child(stepper)
		return made)
	(row.get_child(0) as LookStyle.LookChoices).set_words(data["choices"])
	var stepper := row.get_child(1) as LookStyle.LookStepper
	var value := float(data["value"])
	stepper.visible = bool(data["stepper"])
	stepper.set_meta(ACTION_META, value)
	stepper.set_value(J.LEAVE_PERCENT % SourceForecast.floor_percent(value))
	stepper.set_bounds(value > SourceForecast.FLOOR_MIN, value < SourceForecast.FLOOR_MAX)


func _step_floor(stepper: LookStyle.LookStepper, direction: int) -> void:
	var value := SourceForecast.clamp_floor(float(stepper.get_meta(ACTION_META, 0.0))
		+ direction * SourceForecast.FLOOR_STEP)
	action_requested.emit(JobModel.action(J.OP_FLOOR, {"value": value, "committed": true}), stepper)


## `Run by ‹ The elders ›`, where the job can change hands.
func _fill_run_by(root: Control, data: Dictionary) -> void:
	var run_by: Dictionary = data.get(J.RUN_BY_ID, {})
	var row := _part(root, "RunBy", func() -> Control:
		var made := _row("RunBy", J.ROW_GAP * 2)
		made.add_child(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET, J.RUN_BY))
		var pick := LookStyle.stepper()
		pick.lower_button.text = LookStyle.PREV_GLYPH
		pick.raise_button.text = LookStyle.NEXT_GLYPH
		pick.lowered.connect(func() -> void: _step_run_by(pick, "prev"))
		pick.raised.connect(func() -> void: _step_run_by(pick, "next"))
		made.add_child(pick)
		return made)
	row.visible = not run_by.is_empty()
	if run_by.is_empty():
		return
	var stepper := row.get_child(1) as LookStyle.LookStepper
	stepper.set_meta(ACTION_META, run_by)
	stepper.set_value(String(run_by["value"]))
	stepper.set_bounds(not (run_by["prev"] as Dictionary).is_empty(), not (run_by["next"] as Dictionary).is_empty())
	stepper.tooltip_text = String(run_by["tooltip"])


func _step_run_by(stepper: LookStyle.LookStepper, side: String) -> void:
	var action: Dictionary = (stepper.get_meta(ACTION_META, {}) as Dictionary).get(side, {})
	if not action.is_empty():
		action_requested.emit(action, stepper)


func _fill_party_choices(root: Control, data: Dictionary) -> void:
	var choices := _part(root, "Choices", func() -> Control:
		var made := LookStyle.choices()
		made.picked.connect(func(meta: Variant) -> void: action_requested.emit(meta, made))
		return made) as LookStyle.LookChoices
	var words: Array = data.get("choices", [])
	choices.set_words(words)
	choices.visible = not words.is_empty()


func _fill_left(root: Control, data: Dictionary, width: float) -> void:
	_title(root, String(data["title"]), "")
	var figure := _part(root, "Figure", func() -> Control:
		var made := _row("Figure", J.ROW_GAP)
		made.add_child(LookStyle.figure())
		made.add_child(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET))
		return made)
	(figure.get_child(0) as Label).text = String(data["value"])
	(figure.get_child(1) as Label).text = String(data["of"])
	var bar := _part(root, "Bar", func() -> Control: return LeftBar.new()) as LeftBar
	bar.custom_minimum_size = Vector2(minf(J.CHART_SIZE.x, width), J.LEFT_BAR_HEIGHT)
	bar.set_values(float(data["stock"]), float(data["reachable"]), float(data["capacity"]))
	var note := _part(root, "Note", func() -> Control: return LookStyle.text(LookStyle.NOTE_SIZE,
		LookStyle.Tone.QUIET)) as Label
	note.text = String(data["note"])


func _fill_turns(root: Control, data: Dictionary, width: float) -> void:
	_title(root, String(data["title"]), String(data["sum"]))
	var goods := _part(root, "Goods", func() -> Control: return _wrapped(LookStyle.text(LookStyle.SIDE_SIZE))) as Label
	goods.text = String(data.get("words", ""))
	goods.visible = goods.text != ""
	var bars := _part(root, "Bars", func() -> Control: return TurnBars.new()) as TurnBars
	bars.visible = not (data["values"] as Array).is_empty()
	bars.custom_minimum_size = Vector2(minf(J.CHART_SIZE.x, width), J.BARS_HEIGHT + J.BAR_LABEL_ROW * 2.0)
	bars.set_values(data["values"])


func _fill_notes(root: Control, data: Dictionary) -> void:
	var lines: Array = data["lines"]
	var box := _part(root, "Lines", func() -> Control: return _stack(J.ROW_GAP)) as VBoxContainer
	_trim(box, lines.size())
	for index in lines.size():
		if index >= box.get_child_count():
			var made := _stack(0)
			made.add_child(_wrapped(LookStyle.text(LookStyle.NOTE_SIZE)))
			var link := _link(LookStyle.LINK_SIZE)
			link.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			made.add_child(link)
			box.add_child(made)
		var line: Dictionary = lines[index]
		var label := box.get_child(index).get_child(0) as Label
		label.text = String(line["text"])
		label.add_theme_color_override("font_color", LookStyle.color_of(line["tone"]))
		label.tooltip_text = String(line.get("tooltip", ""))
		label.mouse_filter = Control.MOUSE_FILTER_PASS if label.tooltip_text != "" else Control.MOUSE_FILTER_IGNORE
		var button := box.get_child(index).get_child(1) as Button
		var link_data: Dictionary = line.get("link", {})
		button.visible = not link_data.is_empty()
		button.text = String(link_data.get("word", ""))
		button.set_meta(ACTION_META, link_data.get("action", {}))


func _fill_crew(root: Control, data: Dictionary) -> void:
	var row := _part(root, "Crew", func() -> Control:
		# `Priority` goes under `Hands` in a narrow column.
		var made := HFlowContainer.new()
		made.name = "Crew"
		made.mouse_filter = Control.MOUSE_FILTER_IGNORE
		made.add_theme_constant_override("h_separation", int(J.COLUMN_GAP))
		made.add_theme_constant_override("v_separation", int(J.SECTION_GAP))
		var hands := _stack(J.ROW_GAP)
		var title := LookStyle.heading()
		title.add_theme_font_size_override("font_size", J.TITLE_FONT)
		title.text = J.HANDS
		hands.add_child(title)
		var figure := _row("Figure", J.ROW_GAP)
		figure.add_child(LookStyle.figure())
		figure.add_child(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET))
		var most := LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET, J.AT_MOST)
		figure.add_child(most)
		var stepper := LookStyle.stepper()
		stepper.lowered.connect(func() -> void: _step_max(stepper, -1))
		stepper.raised.connect(func() -> void: _step_max(stepper, 1))
		figure.add_child(stepper)
		hands.add_child(figure)
		hands.add_child(LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET))
		made.add_child(hands)
		var priority := _stack(J.ROW_GAP)
		var heading := LookStyle.heading()
		heading.add_theme_font_size_override("font_size", J.TITLE_FONT)
		heading.text = J.PRIORITY
		priority.add_child(heading)
		var choices := LookStyle.choices()
		choices.picked.connect(func(meta: Variant) -> void: action_requested.emit(meta, choices))
		priority.add_child(choices)
		priority.add_child(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET))
		made.add_child(priority)
		return made)
	var hands := row.get_child(0)
	(hands.get_child(0) as Label).text = String(data.get("title", J.HANDS))
	var figure := hands.get_child(1)
	(figure.get_child(0) as Label).text = String(data["figure"])
	(figure.get_child(1) as Label).text = String(data["take"])
	var stepper_data: Dictionary = data["stepper"]
	var stepper := figure.get_child(3) as LookStyle.LookStepper
	(figure.get_child(2) as Label).visible = not stepper_data.is_empty()
	stepper.visible = not stepper_data.is_empty()
	if not stepper_data.is_empty():
		var value := int(stepper_data["value"])
		stepper.set_meta(ACTION_META, stepper_data["action"])
		stepper.set_value(str(value) if value > 0 else V.NO_MAX)
		stepper.set_bounds(bool(stepper_data["can_lower"]), bool(stepper_data["can_raise"]),
			V.LOWER_WHY, V.RAISE_WHY)
	(hands.get_child(2) as Label).text = String(data["words"])
	var priority := row.get_child(1)
	var choices := priority.get_child(1) as LookStyle.LookChoices
	choices.set_words(data["priority"])
	choices.visible = not (data["priority"] as Array).is_empty()
	var word := priority.get_child(2) as Label
	word.text = String(data["priority_word"])
	word.visible = not choices.visible


func _step_max(stepper: LookStyle.LookStepper, direction: int) -> void:
	var action: Dictionary = (stepper.get_meta(ACTION_META, {}) as Dictionary).duplicate()
	if action.is_empty():
		return
	action["direction"] = direction
	action_requested.emit(action, stepper)


func _fill_painting(root: Control, data: Dictionary, width: float) -> void:
	var picture := _part(root, "Picture", func() -> Control:
		var made := TextureRect.new()
		made.mouse_filter = Control.MOUSE_FILTER_IGNORE
		made.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		made.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		return made) as TextureRect
	var painting: Dictionary = data["painting"]
	var path := String(painting.get(HudPaintingVocab.PATH, ""))
	root.visible = path != ""
	picture.custom_minimum_size = Vector2(width, J.PAINTING_HEIGHT)
	picture.texture = HudPaintingVocab.texture(path) if path != "" else null


func _fill_improve(root: Control, data: Dictionary) -> void:
	_title(root, String(data["title"]))
	var rows: Array = data["rows"]
	var box := _part(root, "Rows", func() -> Control: return _stack(J.ROW_GAP)) as VBoxContainer
	_trim(box, rows.size())
	for index in rows.size():
		if index >= box.get_child_count():
			var line := _row("Line", J.ROW_GAP * 2)
			# The gap keeps a row of several lines off the next one.
			line.custom_minimum_size.y = J.IMPROVE_ROW - J.ROW_GAP
			line.add_child(Dot.new())
			for cell_width in [J.IMPROVE_NAME_WIDTH, J.IMPROVE_PAYS_WIDTH]:
				line.add_child(_improve_cell(cell_width))
			# The cost, and under it what else the rung asks.
			var cost := _stack(0)
			cost.name = "Cost"
			cost.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			cost.alignment = BoxContainer.ALIGNMENT_CENTER
			cost.add_child(_wrapped(_improve_cell(0.0)))
			line.add_child(cost)
			line.add_child(_link(LookStyle.LINK_SIZE))
			box.add_child(line)
		var row: Dictionary = rows[index]
		var line := box.get_child(index)
		(line.get_child(0) as Dot).set_current(bool(row["current"]))
		_mark_meta(line, HudWorkVocab.RUNG_TRACK_RUNG_META, row.get("rung", ""), row.has("rung"))
		_mark_meta(line, HudWorkVocab.RUNG_TRACK_STATE_META, row.get("state", ""), row.has("state"))
		var tip := String(row["tooltip"])
		var cost := line.get_child(3) as VBoxContainer
		var asides: Array = row["asides"]
		_trim(cost, asides.size() + 1)
		var cells := [line.get_child(1), line.get_child(2), cost.get_child(0)]
		var words := [String(row["name"]), String(row["pays"]), String(row["cost"])]
		# A ladder that states no pay gives its cost the room.
		(line.get_child(2) as Control).visible = rows.any(func(entry: Dictionary) -> bool:
			return String(entry["pays"]) != "")
		for i in cells.size():
			var cell := cells[i] as Label
			cell.text = words[i]
			cell.tooltip_text = tip
		for i in asides.size():
			if i + 1 >= cost.get_child_count():
				cost.add_child(_wrapped(LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET)))
			var aside := cost.get_child(i + 1) as Label
			aside.text = String(asides[i]["text"])
			aside.add_theme_color_override("font_color",
				LookStyle.DANGER if bool(asides[i]["warn"]) else LookStyle.QUIET)
		var button := line.get_child(4) as Button
		button.visible = String(row["word"]) != ""
		button.text = String(row["word"])
		button.tooltip_text = tip
		button.set_meta(ACTION_META, JobModel.row_action(row) if button.visible else {})
	var foot := _part(root, "Foot", func() -> Control: return _wrapped(LookStyle.text(
		LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET))) as Label
	foot.text = String(data.get("foot", ""))
	foot.visible = foot.text != ""


static func _improve_cell(width: float) -> Label:
	var cell := LookStyle.text(LookStyle.SIDE_SIZE)
	cell.custom_minimum_size.x = width
	cell.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	cell.mouse_filter = Control.MOUSE_FILTER_PASS
	return cell


func _fill_kit(root: Control, data: Dictionary) -> void:
	_title(root, String(data["title"]))
	var rows: Array = data["rows"]
	var box := _part(root, "Rows", func() -> Control: return _stack(J.KIT_GAP)) as VBoxContainer
	_trim(box, rows.size())
	for index in rows.size():
		if index >= box.get_child_count():
			var made := _row("Line", J.ROW_GAP * 2)
			made.custom_minimum_size.y = J.KIT_ROW
			var choices := LookStyle.choices()
			choices.custom_minimum_size.x = J.KIT_NAME_WIDTH
			# The underline sits under the name, at the top beside the first item.
			choices.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			choices.picked.connect(func(meta: Variant) -> void: action_requested.emit(meta, choices))
			made.add_child(choices)
			# Items wrap under one another where the column is narrow.
			var flow := HFlowContainer.new()
			flow.name = "Items"
			flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			flow.mouse_filter = Control.MOUSE_FILTER_PASS
			flow.add_theme_constant_override("h_separation", J.ROW_GAP * 2)
			flow.add_theme_constant_override("v_separation", J.ROW_GAP)
			made.add_child(flow)
			box.add_child(made)
		var row: Dictionary = rows[index]
		var line := box.get_child(index)
		(line.get_child(0) as LookStyle.LookChoices).set_words([{"word": row["name"], "chosen": row["chosen"],
			"enabled": row["enabled"], "meta": row["action"], "tooltip": row["tooltip"],
			# A kit that cannot work this herd says why where it cannot be picked.
			"reason": row["tooltip"]}])
		var items: Array = row["items"]
		var holder := line.get_child(1) as HFlowContainer
		_trim(holder, items.size())
		for i in items.size():
			if i >= holder.get_child_count():
				var item := _stack(2)
				item.custom_minimum_size.x = J.ITEM_WIDTH
				var item_words := LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET)
				# As tall as the kit's name beside it, so the two read on one line.
				item_words.custom_minimum_size.y = LookStyle.HIT_HEIGHT
				item_words.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				item.add_child(item_words)
				item.add_child(LookStyle.bar(0.0, 1.0))
				holder.add_child(item)
			var short: bool = int(items[i]["held"]) < int(items[i]["crew"])
			var words := holder.get_child(i).get_child(0) as Label
			words.text = String(items[i]["text"])
			words.add_theme_color_override("font_color", LookStyle.DANGER if short else LookStyle.QUIET)
			(holder.get_child(i).get_child(1) as LookStyle.LookBar).set_values(float(items[i]["held"]),
				float(items[i]["crew"]), LookStyle.BAR_NO_MARK,
				LookStyle.Tone.DANGER if short else LookStyle.Tone.INK)
	var short_line := _part(root, "Short", func() -> Control: return _wrapped(LookStyle.text(
		LookStyle.NOTE_SIZE, LookStyle.Tone.DANGER))) as Label
	short_line.text = String(data["short"])
	short_line.visible = short_line.text != ""


func _fill_who(root: Control, data: Dictionary) -> void:
	_title(root, String(data["title"]))
	var rows: Array = data["rows"]
	var box := _part(root, "Rows", func() -> Control: return _stack(0)) as VBoxContainer
	_trim(box, rows.size())
	for index in rows.size():
		if index >= box.get_child_count():
			var made := _row("Line", J.ROW_GAP * 2)
			var choices := LookStyle.choices()
			choices.custom_minimum_size.x = J.KIT_NAME_WIDTH
			choices.picked.connect(func(meta: Variant) -> void: action_requested.emit(meta, choices))
			made.add_child(choices)
			for i in 2:
				var cell := LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET)
				cell.custom_minimum_size.x = J.WHO_CELL_WIDTH
				cell.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				made.add_child(cell)
			box.add_child(made)
		var row: Dictionary = rows[index]
		var line := box.get_child(index)
		(line.get_child(0) as LookStyle.LookChoices).set_words([{"word": row["name"], "chosen": row["chosen"],
			"meta": row["action"]}])
		(line.get_child(1) as Label).text = String(row["idle"])
		(line.get_child(2) as Label).text = String(row["distance"])
	var fold: Dictionary = data.get("fold", {})
	var button := _part(root, "Fold", func() -> Control:
		var made := _link(LookStyle.LINK_SIZE)
		made.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		return made) as Button
	button.visible = not fold.is_empty()
	button.text = String(fold.get("word", ""))
	button.set_meta(ACTION_META, fold.get("action", {}))


## A line a plant: its name (on, or the chosen crop, underlined), its share, what it gives and its price.
func _fill_plants(root: Control, data: Dictionary) -> void:
	_title(root, String(data["title"]))
	var rows: Array = data["rows"]
	var box := _part(root, "Rows", func() -> Control: return _stack(J.ROW_GAP)) as VBoxContainer
	_trim(box, rows.size())
	for index in rows.size():
		if index >= box.get_child_count():
			# The plant's name with what it gives under it, then its share and price.
			var made := _row("Line", J.ROW_GAP * 2)
			var what := _stack(0)
			what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var choices := LookStyle.choices()
			choices.picked.connect(func(meta: Variant) -> void: action_requested.emit(meta, choices))
			what.add_child(choices)
			what.add_child(_wrapped(_improve_cell(0.0)))
			made.add_child(what)
			for width in [J.CROP_SHARE_WIDTH, 0.0]:
				var cell := _improve_cell(width)
				cell.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
				made.add_child(cell)
			box.add_child(made)
		var row: Dictionary = rows[index]
		var line := box.get_child(index)
		var what := line.get_child(0)
		(what.get_child(0) as LookStyle.LookChoices).set_words([{"word": row["name"], "chosen": row["chosen"],
			"enabled": row["enabled"], "meta": row["action"], "reason": row["reason"]}])
		var gives := what.get_child(1) as Label
		gives.text = String(row["gives"])
		gives.add_theme_color_override("font_color", LookStyle.QUIET if bool(row["quiet"]) else LookStyle.INK)
		# The share and price stand on the name's own line.
		for cell: Label in [line.get_child(1), line.get_child(2)]:
			cell.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			cell.custom_minimum_size.y = (what.get_child(0) as Control).get_combined_minimum_size().y
		(line.get_child(1) as Label).text = String(row["share"])
		var price := line.get_child(2) as Label
		price.text = String(row["price"])
		price.custom_minimum_size.x = J.CROP_PRICE_WIDTH if rows.any(func(entry: Dictionary) -> bool:
			return String(entry["price"]) != "") else 0.0
	var note := _part(root, "Note", func() -> Control: return _wrapped(LookStyle.text(
		LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET))) as Label
	note.text = String(data["note"])
	note.visible = note.text != ""


## A row a place: its name (a link to that place's job), what it is, its hands, what is left standing
## and what it brings.
func _fill_places(root: Control, data: Dictionary) -> void:
	_title(root, String(data["title"]), String(data["sum"]))
	var sum := root.get_node("Title").get_child(1) as Label
	sum.tooltip_text = String(data["sum_tip"])
	sum.mouse_filter = Control.MOUSE_FILTER_PASS if sum.tooltip_text != "" else Control.MOUSE_FILTER_IGNORE
	var rows: Array = data["rows"]
	var heads := _part(root, "Heads", func() -> Control: return _place_line(true)) as HBoxContainer
	heads.visible = not rows.is_empty()
	for index in 3:
		(heads.get_child(index + 2) as Label).text = String(data["heads"][index])
	var box := _part(root, "Rows", func() -> Control: return _stack(0)) as VBoxContainer
	_trim(box, rows.size())
	for index in rows.size():
		if index >= box.get_child_count():
			box.add_child(_place_line(false))
		var row: Dictionary = rows[index]
		var line := box.get_child(index)
		var link := line.get_child(0).get_child(0) as LookStyle.LookLink
		var action: Dictionary = row["action"]
		link.text = String(row["name"])
		link.tooltip_text = link.text
		link.disabled = action.is_empty()
		link.plain = action.is_empty()
		link.set_meta(ACTION_META, action)
		var font := link.get_theme_font("font")
		link.custom_minimum_size.x = 1.0
		link.size_flags_stretch_ratio = ceilf(font.get_string_size(link.text, HORIZONTAL_ALIGNMENT_LEFT,
			-1.0, link.get_theme_font_size("font_size")).x)
		var yours := line.get_child(0).get_child(1) as Label
		yours.text = String(row["aside"])
		yours.visible = yours.text != ""
		var words := [String(row["rung"]), String(row["hands"]), String(row["left"]), String(row["take"])]
		for i in words.size():
			(line.get_child(i + 1) as Label).text = words[i]
	var none := _part(root, "None", func() -> Control:
		return LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET)) as Label
	none.text = String(data.get("none", ""))
	none.visible = rows.is_empty()
	var fold: Dictionary = data["fold"]
	var more := _part(root, "Fold", func() -> Control:
		var made := _link(LookStyle.SIDE_SIZE)
		made.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		return made) as Button
	more.visible = not fold.is_empty()
	more.text = String(fold.get("word", ""))
	more.set_meta(ACTION_META, fold.get("action", {}))


func _place_line(head: bool) -> HBoxContainer:
	var line := _row("Line", J.ROW_GAP)
	var name_cell := _row("Name", J.ROW_GAP)
	name_cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if head:
		line.add_child(name_cell)
	else:
		line.custom_minimum_size.y = J.IMPROVE_ROW
		var link := _link(LookStyle.SIDE_SIZE) as LookStyle.LookLink
		link.alignment = HORIZONTAL_ALIGNMENT_LEFT
		link.clip_text = true
		link.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		link.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_cell.add_child(link)
		var yours := LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET)
		yours.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		name_cell.add_child(yours)
		line.add_child(name_cell)
	for width: float in [J.KIND_RUNG_WIDTH, J.KIND_HANDS_CELL, J.KIND_LEFT_CELL, J.KIND_TAKE_CELL]:
		var cell := LookStyle.text(LookStyle.NOTE_SIZE if head else LookStyle.SIDE_SIZE,
			LookStyle.Tone.QUIET if head else LookStyle.Tone.INK)
		cell.custom_minimum_size.x = width
		cell.clip_text = true
		cell.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		if line.get_child_count() > 1:
			cell.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		line.add_child(cell)
	return line


## The goal: its bar, `− 5,000 +` and what is held.
func _fill_keep(root: Control, data: Dictionary, width: float) -> void:
	_title(root, String(data["title"]), String(data["has"]))
	var bar := _part(root, "Bar", func() -> Control: return LookStyle.bar(0.0, 1.0)) as LookStyle.LookBar
	var shown: Dictionary = data["bar"]
	bar.custom_minimum_size = Vector2(minf(J.CHART_SIZE.x, width), LookStyle.BAR_MARK_SIZE.y)
	bar.mark_ink = LookStyle.GOLD
	bar.set_values(float(shown["value"]), float(shown["max"]), float(shown["mark"]), shown["tone"])
	var stepper := _part(root, "Stepper", func() -> Control:
		var made := LookStyle.stepper()
		made.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		made.lower_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		made.lowered.connect(func() -> void: _step_goal(made, -1))
		made.raised.connect(func() -> void: _step_goal(made, 1))
		return made) as LookStyle.LookStepper
	var press: Dictionary = data["stepper"]
	stepper.set_value(String(data["figure"]))
	stepper.lower_button.visible = not press.is_empty()
	stepper.raise_button.visible = not press.is_empty()
	stepper.set_meta(ACTION_META, press.get("action", {}))
	if not press.is_empty():
		stepper.set_bounds(bool(press["can_lower"]), bool(press["can_raise"]))


var _shift_held := false

func _input(event: InputEvent) -> void:
	if event is InputEventWithModifiers:
		_shift_held = (event as InputEventWithModifiers).shift_pressed


func _step_goal(stepper: LookStyle.LookStepper, direction: int) -> void:
	var action: Dictionary = (stepper.get_meta(ACTION_META) as Dictionary).duplicate()
	if action.is_empty():
		return
	action["direction"] = direction
	action[J.COARSE] = _shift_held
	action_requested.emit(action, stepper)


func _fill_order_priority(root: Control, data: Dictionary) -> void:
	_title(root, String(data["title"]))
	var choices := _part(root, "Choices", func() -> Control:
		var made := LookStyle.choices()
		made.picked.connect(func(meta: Variant) -> void: action_requested.emit(meta, made))
		return made) as LookStyle.LookChoices
	choices.set_words(data["choices"])


## What the order's take goes to: a sentence, or a line a penned herd with how much pasture feeds it.
func _fill_eats(root: Control, data: Dictionary, width: float) -> void:
	_title(root, String(data["title"]))
	var words := _part(root, "Words", func() -> Control: return _wrapped(LookStyle.text(LookStyle.SIDE_SIZE))) as Label
	words.text = String(data["words"])
	words.visible = words.text != ""
	var pens: Array = data["pens"]
	var box := _part(root, "Pens", func() -> Control: return _stack(J.ROW_GAP * 2)) as VBoxContainer
	_trim(box, pens.size())
	for index in pens.size():
		if index >= box.get_child_count():
			var made := _stack(J.ROW_GAP)
			var head := _row("Head", J.ROW_GAP)
			var name_label := LookStyle.text(LookStyle.SIDE_SIZE)
			name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			name_label.clip_text = true
			head.add_child(name_label)
			head.add_child(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET))
			made.add_child(head)
			var bar := LookStyle.bar(0.0, 1.0)
			bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			made.add_child(bar)
			box.add_child(made)
		var pen: Dictionary = pens[index]
		var line := box.get_child(index)
		(line.get_child(0).get_child(0) as Label).text = String(pen["name"])
		(line.get_child(0).get_child(1) as Label).text = String(pen["hay"])
		var bar := line.get_child(1) as LookStyle.LookBar
		bar.custom_minimum_size.x = minf(J.CHART_SIZE.x, width)
		bar.set_values(float(pen["pasture"]), 1.0, LookStyle.BAR_NO_MARK, LookStyle.Tone.INK)
		bar.tooltip_text = String(pen["tooltip"])
		bar.mouse_filter = Control.MOUSE_FILTER_PASS
	var key := _part(root, "Key", func() -> Control: return _wrapped(LookStyle.text(
		LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET))) as Label
	key.text = String(data["key"])
	key.visible = key.text != ""


## A row a good: its mark and name, how much the store holds, the bar with the goal's mark on it, and
## the goal with its `− +` and clear.
func _fill_goods(root: Control, data: Dictionary, width: float) -> void:
	_title(root, String(data["title"]))
	var hint := _part(root, "Hint", func() -> Control: return _wrapped(LookStyle.text(LookStyle.NOTE_SIZE))) as Label
	hint.text = String(data["hint"])
	hint.visible = hint.text != ""
	hint.set_meta("store_goal_hint", data["hint_led"])
	hint.add_theme_color_override("font_color", LookStyle.QUIET if bool(data["hint_led"]) else LookStyle.DANGER)
	var kept := _part(root, "Sheltered", func() -> Control:
		return _wrapped(LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET))) as Label
	kept.text = String(data["sheltered"])
	kept.visible = kept.text != ""
	kept.tooltip_text = String(data["sheltered_tip"])
	kept.mouse_filter = Control.MOUSE_FILTER_PASS
	if kept.visible:
		kept.set_meta(HudStoresVocab.STORE_PAGE_SHELTERED_META, kept.text)
	elif kept.has_meta(HudStoresVocab.STORE_PAGE_SHELTERED_META):
		kept.remove_meta(HudStoresVocab.STORE_PAGE_SHELTERED_META)
	var rows: Array = data["rows"]
	var box := _part(root, "Rows", func() -> Control: return _stack(0)) as VBoxContainer
	_trim(box, rows.size())
	for index in rows.size():
		if index >= box.get_child_count():
			box.add_child(_goods_line())
		_set_goods_line(box.get_child(index), rows[index], width)


func _goods_line() -> HBoxContainer:
	var line := _row("Good", J.ROW_GAP)
	line.custom_minimum_size.y = J.GOODS_ROW
	var mark := Control.new()
	mark.custom_minimum_size = Vector2(J.GOODS_ICON, J.GOODS_ICON)
	mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(mark)
	var name_label := _improve_cell(J.GOODS_NAME_WIDTH)
	name_label.clip_text = true
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(name_label)
	var bar := LookStyle.bar(0.0, 1.0)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.mark_ink = LookStyle.GOLD
	line.add_child(bar)
	var count := _improve_cell(J.GOODS_COUNT_WIDTH)
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	line.add_child(count)
	var stepper := LookStyle.stepper()
	stepper.value_label.custom_minimum_size.x = J.GOODS_GOAL_WIDTH
	stepper.lowered.connect(func() -> void: _press_goal(stepper.lower_button, -1))
	stepper.raised.connect(func() -> void: _press_goal(stepper.raise_button, 1))
	line.add_child(stepper)
	var clear := _link(LookStyle.LINK_SIZE)
	clear.text = HudStoresVocab.GOAL_ANY
	clear.tooltip_text = HudStoresVocab.STORE_SHEET_ANY_TIP
	clear.custom_minimum_size.x = J.GOODS_CLEAR_WIDTH
	line.add_child(clear)
	return line


func _set_goods_line(line: HBoxContainer, row: Dictionary, width: float) -> void:
	var good := String(row["good"])
	line.set_meta("store_goal_row", good)
	var mark := line.get_child(0) as Control
	if String(mark.get_meta("good", "")) != good:
		mark.set_meta("good", good)
		for old in mark.get_children():
			mark.remove_child(old)
			old.queue_free()
		var art := HudWidgets.good_mark(ProductionWidgets.icon_for(good), J.GOODS_ICON)
		art.set_anchors_preset(Control.PRESET_FULL_RECT)
		mark.add_child(art)
	var name_label := line.get_child(1) as Label
	name_label.text = String(row["name"])
	name_label.tooltip_text = String(row["name"])
	# A narrow column gives up the bar's and the name's room before the goal's.
	var narrow := width < J.COLUMN_WIDTH
	name_label.custom_minimum_size.x = 0.0 if narrow else J.GOODS_NAME_WIDTH
	var bar := line.get_child(2) as LookStyle.LookBar
	bar.custom_minimum_size = Vector2(J.GOODS_BAR_WIDTH * (0.5 if narrow else 1.0), LookStyle.BAR_MARK_SIZE.y)
	bar.set_values(float(row["held"]), float(row["max"]),
		float(row["goal"]) if int(row["goal"]) >= 0 and String(row["face"]) != "" else LookStyle.BAR_NO_MARK,
		LookStyle.Tone.INK)
	(line.get_child(3) as Label).text = String(row["count"])
	var stepper := line.get_child(4) as LookStyle.LookStepper
	var control := String(row["control"])
	var steps := control == J.GOAL_STEPPER
	stepper.visible = control != ""
	stepper.lower_button.visible = steps
	stepper.raise_button.visible = steps
	stepper.set_value(String(row["face"]))
	stepper.value_label.set_meta("store_goal_value", String(row["face"]))
	_mark_meta(stepper.lower_button, "store_goal_less", good, steps)
	_mark_meta(stepper.raise_button, "store_goal_more", good, steps)
	if steps:
		stepper.set_bounds(int(row["goal"]) != 0, true)
		for button: Button in [stepper.lower_button, stepper.raise_button]:
			button.set_meta(ACTION_META, JobModel.action(J.OP_STORE_GOAL,
				{"good": good, "goal": row["goal"], "held": row["held"]}))
	var clear := line.get_child(5) as Button
	# Its room is kept, so the rows' steppers stand in one column.
	clear.modulate.a = 1.0 if bool(row["clear"]) else 0.0
	clear.disabled = not bool(row["clear"])
	clear.mouse_filter = Control.MOUSE_FILTER_STOP if bool(row["clear"]) else Control.MOUSE_FILTER_IGNORE
	clear.visible = control == J.GOAL_STEPPER
	_mark_meta(clear, "store_goal_any", good, bool(row["clear"]))
	clear.set_meta(ACTION_META, JobModel.action(J.OP_STORE_GOAL, {"good": good, "clear": true}))
	_mark_meta(line, HudStoresVocab.STORE_SHEET_DIM_META, true, bool(row["dim"]))
	# The mark, name and count of a good the store has none of are dimmed; never the presses.
	for part: CanvasItem in [mark, name_label, line.get_child(3)]:
		part.modulate.a = J.GOODS_DIM_ALPHA if bool(row["dim"]) else 1.0


static func _mark_meta(node: Node, meta: StringName, value: Variant, on: bool) -> void:
	if on:
		node.set_meta(meta, value)
	elif node.has_meta(meta):
		node.remove_meta(meta)


func _press_goal(button: Button, direction: int) -> void:
	var action: Dictionary = (button.get_meta(ACTION_META) as Dictionary).duplicate()
	action["direction"] = direction
	action[J.COARSE] = _shift_held
	action_requested.emit(action, button)


## One panel column written out: its name (a link where the column opens something), the figure and what
## stands beside it, the bar, the note, every line of its hover, and its links.
func _fill_column(root: Control, data: Dictionary, width: float) -> void:
	var head := _part(root, "Head", func() -> Control:
		var made := _link(J.TITLE_FONT) as LookStyle.LookLink
		made.add_theme_font_override("font", LookStyle.heading_font())
		made.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		made.alignment = HORIZONTAL_ALIGNMENT_LEFT
		return made) as LookStyle.LookLink
	var action: Dictionary = data["action"]
	head.text = String(data["title"])
	head.set_meta(ACTION_META, action)
	head.disabled = action.is_empty()
	head.plain = action.is_empty()
	head.mouse_default_cursor_shape = Control.CURSOR_ARROW if action.is_empty() else Control.CURSOR_POINTING_HAND
	head.add_theme_color_override("font_disabled_color", LookStyle.INK)
	var figure := _part(root, "Figure", func() -> Control:
		var made := HFlowContainer.new()
		made.mouse_filter = Control.MOUSE_FILTER_IGNORE
		made.add_theme_constant_override("h_separation", J.ROW_GAP)
		made.add_child(LookStyle.figure())
		made.add_child(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET))
		return made)
	var number := figure.get_child(0) as Label
	number.text = String(data["figure"])
	number.visible = number.text != ""
	number.add_theme_color_override("font_color", LookStyle.color_of(data["figure_tone"]))
	var side := figure.get_child(1) as Label
	side.text = String(data["words"])
	side.add_theme_color_override("font_color", LookStyle.DANGER if data["side_tone"] == LookStyle.Tone.DANGER
		else LookStyle.QUIET)
	side.size_flags_vertical = Control.SIZE_SHRINK_END
	figure.visible = number.text != "" or side.text != ""
	var bar := _part(root, "Bar", func() -> Control:
		var made := LookStyle.bar(0.0, 1.0)
		made.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		return made) as LookStyle.LookBar
	var shown: Dictionary = data["bar"]
	bar.visible = not shown.is_empty()
	if not shown.is_empty():
		bar.custom_minimum_size = Vector2(minf(J.CHART_SIZE.x, width), LookStyle.BAR_MARK_SIZE.y)
		bar.set_values(float(shown["value"]), float(shown["max"]), float(shown["mark"]), shown["tone"])
	var note := _part(root, "Note", func() -> Control: return _wrapped(LookStyle.text(LookStyle.SIDE_SIZE))) as Label
	note.text = String(data["note"])
	note.visible = note.text != ""
	note.add_theme_color_override("font_color", LookStyle.color_of(data["note_tone"]))
	var lines: Array = data["lines"]
	var box := _part(root, "Lines", func() -> Control: return _stack(0)) as VBoxContainer
	_trim(box, lines.size())
	for index in lines.size():
		if index >= box.get_child_count():
			box.add_child(_wrapped(LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET)))
		(box.get_child(index) as Label).text = String(lines[index])
	var links := _part(root, "Links", func() -> Control:
		var made := HFlowContainer.new()
		made.mouse_filter = Control.MOUSE_FILTER_IGNORE
		made.add_theme_constant_override("h_separation", V.VERB_GAP)
		return made) as HFlowContainer
	_patch_links(links, data["links"], LookStyle.LINK_SIZE, "word")


## `name  value` rows; a row that opens something has its name as the link.
func _fill_facts(root: Control, data: Dictionary) -> void:
	_title(root, String(data["title"]))
	var rows: Array = data["rows"]
	var box := _part(root, "Rows", func() -> Control: return _stack(J.ROW_GAP)) as VBoxContainer
	_trim(box, rows.size())
	for index in rows.size():
		if index >= box.get_child_count():
			var made := _row("Line", J.ROW_GAP * 2)
			var link := _link(LookStyle.SIDE_SIZE) as LookStyle.LookLink
			link.custom_minimum_size.x = J.KIT_NAME_WIDTH
			link.alignment = HORIZONTAL_ALIGNMENT_LEFT
			link.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			made.add_child(link)
			var name_label := _wrapped(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET))
			name_label.size_flags_horizontal = Control.SIZE_FILL
			name_label.custom_minimum_size.x = J.KIT_NAME_WIDTH
			name_label.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			made.add_child(name_label)
			var value := _wrapped(LookStyle.text(LookStyle.SIDE_SIZE))
			value.mouse_filter = Control.MOUSE_FILTER_PASS
			made.add_child(value)
			box.add_child(made)
		var row: Dictionary = rows[index]
		var line := box.get_child(index)
		var action: Dictionary = row["action"]
		var link := line.get_child(0) as Button
		link.visible = not action.is_empty()
		link.text = String(row["name"])
		link.set_meta(ACTION_META, action)
		var name_label := line.get_child(1) as Label
		name_label.visible = action.is_empty() and String(row["name"]) != ""
		name_label.text = String(row["name"])
		var value := line.get_child(2) as Label
		value.text = String(row["value"])
		value.tooltip_text = String(row["tooltip"])
		value.add_theme_color_override("font_color", LookStyle.color_of(row["tone"]))


## The next turns' takes as bars, the first and the changes labelled.
class TurnBars:
	extends Control

	var _values: Array = []

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_values(values: Array) -> void:
		_values = values.duplicate()
		queue_redraw()

	func values() -> Array:
		return _values

	func _draw() -> void:
		var count := _values.size()
		if count == 0:
			return
		var top := 0.0
		for value: float in _values:
			top = maxf(top, value)
		var font := LookStyle.strong_font()
		var pitch := (size.x + J.BAR_GAP) / float(maxi(count, 1))
		var foot := size.y - J.BAR_LABEL_ROW
		var height := foot - J.BAR_LABEL_ROW
		var last_labelled := ""
		var last_x := -INF
		for i in count:
			var value: float = _values[i]
			var tall := height * value / top if top > 0.0 else 0.0
			var x := pitch * i
			draw_rect(Rect2(x, foot - tall, maxf(pitch - J.BAR_GAP, 1.0), tall), LookStyle.STRAW)
			var text := DetailFormat.format_trimmed(value, 1)
			var wide := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, LookStyle.NOTE_SIZE).x
			if (i == 0 or i == count - 1 or text != last_labelled) and x >= last_x + J.BAR_GAP * 2.0:
				var at := clampf(x, 0.0, maxf(size.x - wide, 0.0))
				draw_string(font, Vector2(at, foot - tall - 4.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
					LookStyle.NOTE_SIZE, LookStyle.INK)
				last_x = at + wide
				last_labelled = text
			if i == 0 or (i + 1) % 5 == 0:
				var axis := J.NEXT_AXIS if i == 0 else str(i + 1)
				var axis_wide := font.get_string_size(axis, HORIZONTAL_ALIGNMENT_LEFT, -1.0, LookStyle.NOTE_SIZE).x
				draw_string(LookStyle.text_font(), Vector2(clampf(x, 0.0, size.x - axis_wide), size.y - 4.0), axis,
					HORIZONTAL_ALIGNMENT_LEFT, -1.0, LookStyle.NOTE_SIZE, LookStyle.QUIET)


## Stone left: the part in reach solid, the rest dim, of the whole the ground first held.
class LeftBar:
	extends Control

	var _stock := 0.0
	var _reach := 0.0
	var _capacity := 0.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_values(stock: float, reachable: float, capacity: float) -> void:
		_stock = stock
		_reach = reachable
		_capacity = capacity
		queue_redraw()

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), LookStyle.TRACK)
		if _capacity <= 0.0:
			return
		draw_rect(Rect2(0.0, 0.0, size.x * clampf(_stock / _capacity, 0.0, 1.0), size.y),
			Color(LookStyle.STRAW, 0.45))
		draw_rect(Rect2(0.0, 0.0, size.x * clampf(_reach / _capacity, 0.0, 1.0), size.y), LookStyle.STRAW)


## A step's mark: filled gold where the working stands on it, a ring elsewhere.
class Dot:
	extends Control

	var _current := false

	func _init() -> void:
		custom_minimum_size = Vector2(J.DOT * 2.0, J.DOT * 2.0)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_current(current: bool) -> void:
		_current = current
		queue_redraw()

	func _draw() -> void:
		var at := size * 0.5
		if _current:
			draw_circle(at, J.DOT, LookStyle.GOLD)
		else:
			draw_arc(at, J.DOT - 1.0, 0.0, TAU, 24, LookStyle.QUIET, 2.0, true)
