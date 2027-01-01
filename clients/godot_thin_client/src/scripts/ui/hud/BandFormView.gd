class_name BandFormView
extends Control

## **The big view of a party form** (Scout, Trade, Split): draws a form model's blocks, pages its goods
## lists where they are longer than the room, and reports each press as `acted(op, arg)`. It reads no
## game state; `field_maker` supplies the typed cargo field.

signal acted(op: String, arg: Variant)
signal closed
## The height the view now needs, in px.
signal height_wanted(height: float)

const KeyboardArbiter := preload("res://src/scripts/KeyboardArbiter.gd")
const F = preload("res://src/scripts/ui/hud/hud_form_vocab.gd")
const FOCUS_META := &"form_focus"

## `Callable(key, amount, ceiling) -> LineEdit`.
var field_maker := Callable()

var _model: Dictionary = {}
var _room := Vector2.ZERO
var _page := 0
var _pages := 1
var _mission := ""
var _body: Control = null


func _init() -> void:
	name = "BandForm"
	theme = LookStyle.theme()
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false


## Draw `model` in `room` px (the most it may take).
func show_model(model: Dictionary, room: Vector2) -> void:
	var fresh := String(model["mission"]) != _mission or not visible
	_mission = String(model["mission"])
	_model = model
	_room = room
	if fresh:
		_page = 0
	var held := "" if fresh else _focused_id()
	_rebuild()
	visible = true
	_take_focus.call_deferred(held, fresh)


func shut() -> void:
	visible = false
	_mission = ""
	_clear()


## The mission of the form drawn, "" when shut.
func mission() -> String:
	return _mission


## The form model drawn.
func model() -> Dictionary:
	return _model if visible else {}


func pages() -> int:
	return _pages


func page() -> int:
	return _page


func _clear() -> void:
	if _body != null:
		remove_child(_body)
		_body.queue_free()
		_body = null


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or _pages < 2:
		return
	var direction := KeyboardArbiter.page_direction(event)
	if direction == 0:
		return
	_turn(direction)
	get_viewport().set_input_as_handled()


func _turn(direction: int) -> void:
	var next := clampi(_page + direction, 0, _pages - 1)
	if next == _page:
		return
	_page = next
	var held := _focused_id()
	_rebuild()
	_take_focus.call_deferred(held, false)


# ---- focus -----------------------------------------------------------------------

func _focused_id() -> String:
	var owner := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if owner == null or not is_ancestor_of(owner):
		return ""
	return String(owner.get_meta(FOCUS_META, ""))


func _take_focus(held: String, fresh: bool) -> void:
	if not is_visible_in_tree():
		return
	var owner := get_viewport().gui_get_focus_owner()
	# A typed field takes its own focus back.
	if owner is LineEdit and is_ancestor_of(owner):
		return
	var first: Control = null
	var setting: Control = null
	for node: Node in find_children("*", "Control", true, false):
		var control := node as Control
		if control.focus_mode != Control.FOCUS_ALL or not control.is_visible_in_tree():
			continue
		if held != "" and String(control.get_meta(FOCUS_META, "")) == held:
			control.grab_focus()
			return
		if first == null:
			first = control
		if setting == null and control.has_meta(FOCUS_META) and not (control as Button != null
				and (control as Button).disabled):
			setting = control
	if (fresh or held != "") and (setting != null or first != null):
		(setting if setting != null else first).grab_focus()


static func _mark(control: Control, id: String) -> void:
	control.set_meta(FOCUS_META, id)


# ---- layout ----------------------------------------------------------------------

func _rebuild() -> void:
	_clear()
	_body = Control.new()
	_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_body)
	var narrow := _room.x < F.WIDE_WIDTH * 0.75
	var pad := F.PAD_SMALL_SIDE if narrow else F.PAD_SIDE
	var width := _room.x - pad * 2.0
	var at := _heading(pad, width)
	var top: Array = []
	var columns: Array = [[], []]
	for block: Dictionary in _model["blocks"]:
		if int(block["side"]) < 0:
			top.append(block)
		else:
			columns[int(block["side"])].append(block)
	_seat_kit(columns[0])
	if not top.is_empty():
		var row := HFlowContainer.new()
		row.add_theme_constant_override("h_separation", int(F.COLUMN_GAP))
		row.add_theme_constant_override("v_separation", int(F.BLOCK_GAP))
		for block: Dictionary in top:
			row.add_child(_block(block, width))
		_body.add_child(row)
		row.position = Vector2(pad, at)
		row.size = Vector2(width, 0.0)
		# A flow takes its height once it has its width.
		row.notification(Container.NOTIFICATION_SORT_CHILDREN)
		at += row.get_combined_minimum_size().y + F.BLOCK_GAP
	var two: bool = not (columns[1] as Array).is_empty() and not narrow
	var column_width := (width - F.COLUMN_GAP) * 0.5 if two else width
	var drawn: Array = columns if two else [(columns[0] as Array) + (columns[1] as Array)]
	var foot := F.GO_SIZE.y + F.PAD_FOOT + F.BLOCK_GAP
	var list_rows := _rows_that_fit(drawn, _room.y - at - foot, column_width)
	var longest := 0
	for blocks: Array in drawn:
		for block: Dictionary in blocks:
			longest = maxi(longest, (block.get("rows", []) as Array).size())
	_pages = maxi(ceili(float(longest) / float(list_rows)), 1)
	_page = clampi(_page, 0, _pages - 1)
	var bottom := at
	for index in drawn.size():
		var column := VBoxContainer.new()
		column.add_theme_constant_override("separation", int(F.BLOCK_GAP))
		for block: Dictionary in drawn[index]:
			column.add_child(_block(_paged(block, list_rows), column_width))
		_body.add_child(column)
		column.position = Vector2(pad + index * (column_width + F.COLUMN_GAP), at)
		column.size = Vector2(column_width, column.get_combined_minimum_size().y)
		bottom = maxf(bottom, at + column.size.y)
	var height := _foot(pad, width, bottom + F.BLOCK_GAP)
	height_wanted.emit(minf(height, _room.y))


## How many list rows the tallest column leaves room for.
func _rows_that_fit(drawn: Array, space: float, width: float) -> int:
	var fit := F.MOST_ROWS
	for blocks: Array in drawn:
		var fixed := 0.0
		var lists := 0
		for block: Dictionary in blocks:
			var bare := block.duplicate()
			if bare.has("rows"):
				bare["rows"] = []
				bare["empty"] = ""
				lists += 1
			var node := _block(bare, width)
			fixed += node.get_combined_minimum_size().y + F.BLOCK_GAP
			node.free()
		if lists > 0:
			fit = mini(fit, floori((space - fixed) / (F.ROW_HEIGHT * lists)))
	return maxi(fit, F.LIST_MIN_ROWS)


func _paged(block: Dictionary, per_page: int) -> Dictionary:
	if not block.has("rows"):
		return block
	var out := block.duplicate()
	out["rows"] = (block["rows"] as Array).slice(_page * per_page, (_page + 1) * per_page)
	return out


func _heading(pad: float, width: float) -> float:
	var title := LookStyle.heading(String(_model["title"]))
	title.add_theme_font_size_override("font_size", F.HEADING_FONT)
	_body.add_child(title)
	title.position = Vector2(pad, F.PAD_TOP)
	title.size = title.get_minimum_size()
	var quiet := LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET, String(_model["quiet"]))
	_body.add_child(quiet)
	quiet.size = quiet.get_minimum_size()
	quiet.position = Vector2(pad + title.size.x + F.BLOCK_GAP, F.PAD_TOP + title.size.y - quiet.size.y - F.QUIET_LIFT)
	var close := LookStyle.close_button(func() -> void: closed.emit())
	_mark(close, "close")
	close.remove_meta(FOCUS_META)
	close.name = "Close"
	_body.add_child(close)
	close.position = Vector2(pad + width - LookStyle.CLOSE_HIT.x, F.PAD_TOP)
	return F.PAD_TOP + F.HEADING_ROW


## The pager at the foot's left, the button and its reason at its right. Answers the view's height.
func _foot(pad: float, width: float, top: float) -> float:
	var go: Dictionary = _model["go"]
	var button := Button.new()
	button.name = "Go"
	button.text = String(go["label"])
	button.disabled = not bool(go["enabled"])
	button.tooltip_text = String(go["tooltip"]) if bool(go["enabled"]) else String(go["reason"])
	button.add_theme_font_override("font", LookStyle.heading_font())
	button.add_theme_font_size_override("font_size", F.GO_FONT)
	for colour in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color",
			"font_hover_pressed_color", "font_disabled_color"]:
		button.add_theme_color_override(colour, F.GO_INK)
	for state in ["normal", "hover", "pressed", "disabled", "hover_pressed"]:
		var box := StyleBoxFlat.new()
		box.bg_color = Color(F.GO_FILL, 0.45) if state == "disabled" else F.GO_FILL
		button.add_theme_stylebox_override(state, box)
	var ring := StyleBoxFlat.new()
	ring.draw_center = false
	ring.border_color = LookStyle.INK
	ring.set_border_width_all(LookStyle.FOCUS_BORDER)
	ring.set_expand_margin_all(LookStyle.FOCUS_OUTSET)
	button.add_theme_stylebox_override("focus", ring)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_mark(button, "go")
	var meta: StringName = go["meta"]
	if meta != &"":
		button.set_meta(meta, true)
	button.pressed.connect(func() -> void: acted.emit("go", null))
	_body.add_child(button)
	button.size = F.GO_SIZE
	button.position = Vector2(pad + width - F.GO_SIZE.x, top)
	if not bool(go["enabled"]) and String(go["reason"]) != "":
		var why := LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.DANGER, String(go["reason"]))
		why.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		why.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		why.set_meta(BandPanelController.TRADE_SEND_REASON_META, true)
		_body.add_child(why)
		var room := minf(width - F.GO_SIZE.x - F.BLOCK_GAP * 2.0 - F.NAME_WIDTH, F.PACK_WIDTH)
		why.position = Vector2(button.position.x - F.BLOCK_GAP - room, top)
		why.custom_minimum_size.x = room
		why.size = Vector2(room, F.GO_SIZE.y)
		why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		why.size = Vector2(room, F.GO_SIZE.y)
	if _pages > 1:
		var pager := HBoxContainer.new()
		pager.name = "Pager"
		pager.add_child(_glyph(LookStyle.PREV_GLYPH, "page_previous", _page > 0, "",
			func() -> void: _turn(-1)))
		pager.add_child(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET,
			HudFormVocab.PAGE_OF % [_page + 1, _pages]))
		pager.add_child(_glyph(LookStyle.NEXT_GLYPH, "page_next", _page < _pages - 1, "",
			func() -> void: _turn(1)))
		_body.add_child(pager)
		pager.position = Vector2(pad, top + (F.GO_SIZE.y - F.PAGER_HEIGHT) * 0.5)
	return top + F.GO_SIZE.y + F.PAD_FOOT


func _glyph(glyph: String, id: String, enabled: bool, reason: String, on_press: Callable) -> Button:
	var button := Button.new()
	button.text = glyph
	LookStyle._dress_button(button, LookStyle.text_font(), LookStyle.STEPPER_GLYPH_SIZE)
	button.custom_minimum_size = LookStyle.STEPPER_HIT
	button.disabled = not enabled
	button.tooltip_text = reason
	_mark(button, id)
	button.name = id.validate_node_name()
	button.pressed.connect(on_press)
	# A click takes no keyboard: a typed field stays held, and the press is not lost to its commit's redraw.
	button.mouse_entered.connect(func() -> void:
		if not button.has_focus():
			button.focus_mode = Control.FOCUS_NONE)
	button.mouse_exited.connect(func() -> void: button.focus_mode = Control.FOCUS_ALL)
	return button


# ---- blocks ----------------------------------------------------------------------

## The kit stands beside the person it arms, under their number.
static func _seat_kit(column: Array) -> void:
	var party := -1
	var kit := -1
	for index in column.size():
		match String(column[index]["kind"]):
			"party":
				party = index
			"kit":
				kit = index
	if party < 0 or kit < 0:
		return
	var seated: Dictionary = (column[party] as Dictionary).duplicate()
	seated["with"] = column[kit]
	column[party] = seated
	column.remove_at(kit)


func _block(block: Dictionary, width: float) -> Control:
	match String(block["kind"]):
		"party":
			return _party(block)
		"stays":
			return _stays(block)
		"kit":
			return _kit(block)
		"pick":
			return _pick(block)
		"to":
			return _to(block)
		"ask":
			return _ask(block)
	return _goods(block, width)


static func _stack(gap: float) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", int(gap))
	return box


static func _line(gap: float) -> HBoxContainer:
	var box := HBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", int(gap))
	return box


static func _picture(art: String, tall: float) -> ObjectPicture:
	var picture := ObjectPicture.new()
	var wide := ObjectPicture.width_for(art, tall, F.ART_MOST) if art != "" else 0.0
	picture.custom_minimum_size = Vector2(wide, tall)
	picture.size = picture.custom_minimum_size
	picture.show_art(art, picture.size)
	picture.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	picture.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	return picture


static func _words(words: String, tone: LookStyle.Tone = LookStyle.Tone.QUIET,
		size_px: int = LookStyle.SIDE_SIZE) -> Label:
	var label := LookStyle.text(size_px, tone, words)
	label.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return label


## `− count +`.
func _stepper(block: Dictionary) -> HBoxContainer:
	var count := int(block["count"])
	var row := _line(F.BLOCK_GAP * 0.5)
	row.add_child(Control.new())
	row.add_child(_glyph(LookStyle.LOWER_GLYPH, "fewer", count > int(block["min"]), "",
		func() -> void: acted.emit("workers", -HudConst.WORKER_STEP)))
	var value := LookStyle.figure(str(count))
	value.add_theme_font_size_override("font_size", F.COUNT_FONT)
	value.custom_minimum_size.x = F.VALUE_WIDTH
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(value)
	var full := count >= int(block["max"])
	row.add_child(_glyph(LookStyle.RAISE_GLYPH, "more", not full,
		String(block.get("max_reason", "")) if full else "",
		func() -> void: acted.emit("workers", HudConst.WORKER_STEP)))
	row.set_meta(HudWidgets.PARTY_STEPPER_COUNT_META, count)
	return row


func _party(block: Dictionary) -> Control:
	var tooltip := String(block["tooltip"])
	var split := String(_model["mission"]) == HudComposeVocab.COMPOSE_MISSION_SPLIT
	var box: BoxContainer = _stack(F.BLOCK_GAP * 0.5) if split else _line(F.BLOCK_GAP)
	var picture := _picture(String(block["art"]), float(block["art_tall"]))
	picture.tooltip_text = tooltip
	picture.mouse_filter = Control.MOUSE_FILTER_PASS
	box.add_child(picture)
	var side := _stack(2.0)
	side.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var stepper := _stepper(block)
	var words := _words(String(block["words"]))
	if split:
		stepper.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		words.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	side.add_child(stepper)
	side.add_child(words)
	side.tooltip_text = tooltip
	side.mouse_filter = Control.MOUSE_FILTER_PASS
	if block.has("with"):
		side.add_theme_constant_override("separation", int(F.BLOCK_GAP))
		side.add_child(_kit(block["with"]))
	box.add_child(side)
	return box


func _stays(block: Dictionary) -> Control:
	var box := _stack(F.BLOCK_GAP * 0.5)
	box.add_child(_picture(String(block["art"]), F.SPLIT_ART_HEIGHT))
	var count := LookStyle.figure(str(int(block["count"])))
	count.add_theme_font_size_override("font_size", F.BIG_COUNT_FONT)
	count.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(count)
	var words := _words(String(block["words"]))
	words.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(words)
	box.tooltip_text = String(block["tooltip"])
	box.mouse_filter = Control.MOUSE_FILTER_PASS
	return box


func _spinner(id: String, word: String, tooltip: String, can_step: bool, on_step: Callable) -> HBoxContainer:
	var row := _line(LookStyle.PICK_GAP)
	row.add_child(_glyph(LookStyle.PREV_GLYPH, id + "_previous", can_step, "", func() -> void: on_step.call(-1)))
	var label := _words(word, LookStyle.Tone.INK, LookStyle.NAME_SIZE)
	label.tooltip_text = tooltip
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	label.name = "Word"
	row.add_child(label)
	row.add_child(_glyph(LookStyle.NEXT_GLYPH, id + "_next", can_step, "", func() -> void: on_step.call(1)))
	for arrow: Control in [row.get_child(0), row.get_child(2)]:
		arrow.custom_minimum_size.x = F.SPIN_ARROW_WIDTH
	row.get_child(0).name = id + "_previous"
	row.get_child(2).name = id + "_next"
	return row


func _kit(block: Dictionary) -> Control:
	var box := _line(F.BLOCK_GAP)
	box.add_child(_picture(String(block["art"]), F.KIT_ART_HEIGHT))
	var side := _stack(2.0)
	side.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var spinner := _spinner("kit", String(block["name"]), String(block["tooltip"]), int(block["count"]) > 1,
		func(direction: int) -> void: acted.emit("kit", direction))
	spinner.set_meta(KitRoster.KIT_PICKER_META, true)
	side.add_child(spinner)
	if String(block["line"]) != "":
		side.add_child(_words(String(block["line"])))
	if String(block["short"]) != "":
		var short := _words(String(block["short"]), LookStyle.Tone.DANGER)
		short.set_meta(KitRoster.KIT_HINT_META, true)
		side.add_child(short)
	box.add_child(side)
	return box


## A spinner over the choices that may be taken; the others' reasons are on its hover.
func _pick(block: Dictionary) -> Control:
	var box := _stack(2.0)
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.add_child(_words(String(block["title"])))
	var open: Array = []
	var chosen: Dictionary = {}
	var reasons := PackedStringArray()
	for option: Dictionary in block["options"]:
		if String(option["reason"]) == "":
			open.append(option)
		else:
			reasons.append("%s: %s" % [option["word"], option["reason"]])
		if option["id"] == block["chosen"]:
			chosen = option
	var tooltip := String(chosen.get("tooltip", ""))
	for reason: String in reasons:
		tooltip += "\n" + reason
	var op := String(block["id"])
	# A choice that may not be taken any more can still be stepped off.
	var spinner := _spinner(op, String(chosen.get("word", "")), tooltip,
		open.size() > 1 or not open.has(chosen),
		func(direction: int) -> void:
			var index := open.find(chosen)
			acted.emit(op, (open[posmod(index + direction, open.size())] as Dictionary)["id"]))
	spinner.set_meta(HudDealingsVocab.CHOICE_META, block["chosen"])
	box.add_child(spinner)
	return box


func _to(block: Dictionary) -> Control:
	var row := _line(F.BLOCK_GAP)
	row.add_child(_picture(String(block["art"]), F.PLACE_ART_HEIGHT))
	var side := _stack(2.0)
	side.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	side.add_child(_words(F.TO))
	var line := _line(F.BLOCK_GAP * 0.5)
	var who := LookStyle.link(String(block["name"]), func() -> void: acted.emit("choose", null),
		LookStyle.NAME_SIZE)
	who.tooltip_text = String(block["tooltip"])
	_mark(who, "to")
	line.add_child(who)
	if bool(block["unset"]):
		who.set_meta(BandPanelController.TRADE_DESTINATION_UNSET_META, true)
	else:
		who.set_meta(HudWidgets.READ_ONLY_FIELD_META, true)
		var clear := _glyph(LookStyle.CLOSE_GLYPH, "clear", true,
			HudComposeVocab.COMPOSE_DESTINATION_CLEAR_TOOLTIP, func() -> void: acted.emit("clear", null))
		clear.set_meta(HudWidgets.FIELD_CLEAR_META, true)
		line.add_child(clear)
	side.add_child(line)
	if String(block["line"]) != "":
		side.add_child(_words(String(block["line"])))
	row.add_child(side)
	return row


func _goods(block: Dictionary, width: float) -> Control:
	var box := _stack(0.0)
	if String(block["title"]) != "":
		box.add_child(LookStyle.heading(String(block["title"])))
	var pack: Dictionary = block["pack"]
	var bar := LookStyle.bar(float(pack["mass"]), maxf(float(pack["cap"]), float(pack["mass"])),
		LookStyle.BAR_NO_MARK, LookStyle.Tone.DANGER if bool(pack["over"]) else LookStyle.Tone.INK)
	bar.custom_minimum_size = Vector2(minf(F.PACK_WIDTH, width), LookStyle.BAR_HEIGHT)
	bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	bar.set_meta(BandPanelController.TRADE_PACK_BAR_META, bool(pack["full"]))
	box.add_child(bar)
	var carried := _words(String(pack["words"]), LookStyle.Tone.DANGER if bool(pack["over"])
		else LookStyle.Tone.QUIET)
	carried.set_meta(BandPanelController.TRADE_MASS_METER_META, true)
	box.add_child(carried)
	for row: Dictionary in block["rows"]:
		box.add_child(_good_row(row))
	if String(block.get("empty", "")) != "":
		box.add_child(_words(String(block["empty"])))
	return box


func _row_name(row: Dictionary, indent: float) -> Control:
	var head := _line(F.BLOCK_GAP * 0.5)
	head.custom_minimum_size.x = F.ROW_ART_WIDTH + F.NAME_WIDTH + F.BLOCK_GAP * 0.5
	if indent > 0.0:
		var gap := Control.new()
		gap.custom_minimum_size.x = indent
		head.add_child(gap)
	else:
		var art := ObjectPicture.new()
		art.custom_minimum_size = Vector2(F.ROW_ART_WIDTH, F.ROW_ART)
		art.size = art.custom_minimum_size
		art.show_art(String(row["art"]), art.size)
		art.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(art)
	var words := _words(String(row["name"]), LookStyle.Tone.INK)
	words.clip_text = true
	words.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(words)
	return head


func _good_row(row: Dictionary) -> Control:
	var line := _line(F.BLOCK_GAP * 0.5)
	line.custom_minimum_size.y = F.ROW_HEIGHT
	line.tooltip_text = String(row["tooltip"])
	line.mouse_filter = Control.MOUSE_FILTER_PASS
	var key := String(row["key"])
	line.set_meta(HudWidgets.CARGO_ROW_KEY_META, key)
	var grade := bool(row["grade"])
	if not grade:
		line.set_meta(HudWidgets.CARGO_GOOD_ROW_META, true)
	line.add_child(_row_name(row, F.GRADE_INDENT if grade else 0.0))
	if bool(row["graded"]):
		var toggle := _glyph(F.OPEN_GLYPH if bool(row["open"]) else F.SHUT_GLYPH, key + "/grades", true,
			HudComposeVocab.TRADE_GRADES_HIDE_TOOLTIP if bool(row["open"])
			else HudComposeVocab.TRADE_GRADES_SHOW_TOOLTIP, func() -> void: acted.emit("grades", key))
		toggle.set_meta(HudWidgets.CARGO_GRADES_TOGGLE_META, key)
		line.add_child(toggle)
	else:
		var spacer := Control.new()
		spacer.custom_minimum_size.x = LookStyle.STEPPER_HIT.x
		line.add_child(spacer)
	var held := _words("" if grade else String(row["held_words"]))
	held.custom_minimum_size.x = F.HELD_WIDTH
	held.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(held)
	var less := _glyph(LookStyle.LOWER_GLYPH, key + "/minus", String(row["minus_reason"]) == "",
		String(row["minus_reason"]),
		func() -> void: acted.emit("cargo", [key, -HudComposeVocab.COMPOSE_CARGO_STEP]))
	less.set_meta(HudWidgets.CARGO_CONTROL_META, HudWidgets.CARGO_CONTROL_MINUS)
	line.add_child(less)
	var field: LineEdit = field_maker.call(key, float(row["amount"]), float(row["ceiling"]))
	_dress_field(field, float(row["amount"]))
	_mark(field, key + "/field")
	line.add_child(field)
	var add := _glyph(LookStyle.RAISE_GLYPH, key + "/plus", String(row["plus_reason"]) == "",
		String(row["plus_reason"]),
		func() -> void: acted.emit("cargo", [key, HudComposeVocab.COMPOSE_CARGO_STEP]))
	add.set_meta(HudWidgets.CARGO_CONTROL_META, HudWidgets.CARGO_CONTROL_PLUS)
	line.add_child(add)
	if not grade:
		var all := LookStyle.link(F.ALL, func() -> void: acted.emit("all", key))
		LookStyle.set_link_enabled(all, String(row["all_reason"]) == "", String(row["all_reason"]))
		if not all.disabled:
			all.tooltip_text = HudComposeVocab.TRADE_CARGO_ALL_HINT
		_mark(all, key + "/all")
		all.set_meta(HudWidgets.CARGO_CONTROL_META, HudWidgets.CARGO_CONTROL_MAX)
		line.add_child(all)
	return line


func _dress_field(field: LineEdit, amount: float) -> void:
	field.custom_minimum_size = Vector2(F.VALUE_WIDTH, LookStyle.HIT_HEIGHT)
	field.alignment = HORIZONTAL_ALIGNMENT_CENTER
	field.add_theme_font_override("font", LookStyle.strong_font())
	field.add_theme_font_size_override("font_size", LookStyle.NAME_SIZE)
	field.add_theme_color_override("font_color", LookStyle.INK if amount > 0.0 else LookStyle.QUIET)
	for state in ["normal", "read_only"]:
		field.add_theme_stylebox_override(state, StyleBoxEmpty.new())


func _ask(block: Dictionary) -> Control:
	var box := _stack(0.0)
	box.add_child(LookStyle.heading(String(block["title"])))
	for row: Dictionary in block["rows"]:
		var line := _line(F.BLOCK_GAP * 0.5)
		line.custom_minimum_size.y = F.ROW_HEIGHT
		var key := String(row["key"])
		line.set_meta(HudDealingsVocab.LEG_ROW_META, key)
		line.add_child(_row_name(row, 0.0))
		var less := _glyph(LookStyle.LOWER_GLYPH, key + "/ask_minus", String(row["minus_reason"]) == "",
			String(row["minus_reason"]), func() -> void: acted.emit("ask", [key, -1]))
		less.set_meta(HudDealingsVocab.LEG_STEP_META, key)
		line.add_child(less)
		var value := LookStyle.figure(HudDealingsVocab.LEG_AMOUNT_FORMAT % float(row["amount"]))
		value.add_theme_font_size_override("font_size", LookStyle.NAME_SIZE)
		value.custom_minimum_size.x = F.VALUE_WIDTH
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		value.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		line.add_child(value)
		var more := _glyph(LookStyle.RAISE_GLYPH, key + "/ask_plus", true, "",
			func() -> void: acted.emit("ask", [key, 1]))
		more.set_meta(HudDealingsVocab.LEG_STEP_META, key)
		line.add_child(more)
		box.add_child(line)
	return box
