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
## What `_held` keeps them under.
const KEPT_CLOSE := "close"
const KEPT_SPLIT := "split"
const KEPT_HEIGHT := "height"
## On a list's box: the block's kind.
const LIST_META := &"form_list"

## `Callable(key, amount, ceiling) -> LineEdit`.
var field_maker := Callable()

var _model: Dictionary = {}
var _room := Vector2.ZERO
## The measures drawn with (`F.ROOMY` or `F.CLOSE_FIT`).
var _m: Dictionary = F.ROOMY
## Where even the close fit is too tall the form is two pages: its settings, then its lists.
var _form_split := false
var _form_page := 0
var _drawn_height := 0.0
## This opening's measures, height and rows a list shows: a press changes none of them.
var _held := HeldSlots.new()
var _held_room := Vector2.ZERO
## Each list's page and how many it has, by the block's kind, in drawing order. Two lists page apart, each
## under itself; one list pages from the foot.
var _page_of: Dictionary = {}
var _pages_of: Dictionary = {}
var _mission := ""
var _body: Control = null
var _modal_menu_open := false
## The buttons changed for the length of one click: `[button, focus_mode, disabled]`.
var _held_for_click: Array = []


func _init() -> void:
	name = "BandForm"
	theme = LookStyle.theme()
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false


## Draw `model` in `room` px (the most it may take). `tallest` are the form's other choices as models, each
## measured on opening so the form opens as tall as the tallest of them.
func show_model(model: Dictionary, room: Vector2, tallest: Array = []) -> void:
	var fresh := String(model["mission"]) != _mission or not visible
	_mission = String(model["mission"])
	_model = model
	_room = room
	if fresh:
		_page_of.clear()
		_form_page = 0
	var held := "" if fresh else _focused_id()
	if fresh or room != _held_room:
		_held = HeldSlots.new()
		_held_room = room
		for other: Dictionary in tallest:
			_model = other
			_rebuild()
		_model = model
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


## The page keys' list: the one holding the focus, else the first. `""` where the form has no list.
func turning_list() -> String:
	var node: Node = get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	while node != null and node != self:
		var held := String(node.get_meta(LIST_META, ""))
		if held != "" and _pages_of.has(held):
			return held
		node = node.get_parent()
	return "" if _pages_of.is_empty() else String(_pages_of.keys()[0])


func pages(list: String = "") -> int:
	return int(_pages_of.get(list if list != "" else turning_list(), 1))


func page(list: String = "") -> int:
	return int(_page_of.get(list if list != "" else turning_list(), 0))


func _clear() -> void:
	if _body != null:
		remove_child(_body)
		_body.queue_free()
		_body = null


## The pause menu is up (`Main`'s overlay, pushed in): the page keys belong to it.
func set_modal_menu_open(open: bool) -> void:
	_modal_menu_open = open


func _input(event: InputEvent) -> void:
	FocusShown.note(event)
	if not is_visible_in_tree():
		return
	var click := event as InputEventMouseButton
	if click != null and click.button_index == MOUSE_BUTTON_LEFT:
		if click.pressed:
			_hold_for_click()
		else:
			_release_click.call_deferred()
		return
	var field := _typed_field()
	var step := 0 if field == null else KeyboardArbiter.field_exit_step(event)
	if step == 0:
		return
	var next := field.find_next_valid_focus() if step > 0 else field.find_prev_valid_focus()
	var id := String(next.get_meta(FOCUS_META, "")) if next != null and is_ancestor_of(next) else ""
	get_viewport().set_input_as_handled()
	# Leaving commits, which redraws the form; the focus then goes to the same control on the new drawing.
	field.release_focus()
	_focus_on.call_deferred([id])


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	var direction := KeyboardArbiter.page_direction(event)
	var owner := KeyboardArbiter.owner_for(get_viewport(), _modal_menu_open)
	if direction == 0 or not KeyboardArbiter.allows(owner, KeyboardArbiter.CLASS_PAGE):
		return
	var list := turning_list()
	if pages(list) >= 2:
		_turn(list, direction)
	elif _form_split:
		_turn_form(direction)
	else:
		return
	get_viewport().set_input_as_handled()


func _turn_form(direction: int) -> void:
	var field := _typed_field()
	if field != null:
		field.release_focus()
	var next := clampi(_form_page + direction, 0, 1)
	if next == _form_page:
		return
	_form_page = next
	var held := _focused_id()
	_rebuild()
	_take_focus.call_deferred(held, false)


## The page keys turn the form itself where no list on it has pages of its own.
func form_pages() -> int:
	return 2 if _form_split else 1


func _typed_field() -> LineEdit:
	var owner := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	return owner as LineEdit if owner != null and is_ancestor_of(owner) else null


## **A CLICK ACTS THE FIRST TIME.** A button that took the focus would end a typed amount mid-click, and
## the redraw would free the button before its release. So none takes it from the mouse; and while an
## amount is being typed, the controls it may open (the goods' and the go button) take the press.
func _hold_for_click() -> void:
	_release_click()
	var typing := _typed_field() != null
	for node: Node in find_children("*", "BaseButton", true, false):
		var button := node as BaseButton
		if button.has_focus():
			continue
		_held_for_click.append([button, button.focus_mode, button.disabled])
		button.focus_mode = Control.FOCUS_NONE
		if typing and (button.name == &"Go" or button.has_meta(HudWidgets.CARGO_CONTROL_META)):
			button.disabled = false


func _release_click() -> void:
	for held: Array in _held_for_click:
		if is_instance_valid(held[0]):
			(held[0] as BaseButton).focus_mode = held[1]
			(held[0] as BaseButton).disabled = held[2]
	_held_for_click.clear()


## A press: what is typed is taken first, then the press acts on the form as it now stands.
func _act(op: String, arg: Variant) -> void:
	_commit_typed()
	if op == "go" and not bool((_model.get("go", {}) as Dictionary).get("enabled", false)):
		return
	acted.emit(op, arg)


## Take the typed amount; the field keeps the keyboard.
func _commit_typed() -> void:
	var field := _typed_field()
	if field != null:
		field.text_submitted.emit(field.text)


## Focus the first of `ids` that is drawn and may be pressed.
func _focus_on(ids: Array) -> void:
	if not is_visible_in_tree():
		return
	for id: String in ids:
		for node: Node in find_children("*", "Control", true, false):
			var control := node as Control
			if control.is_queued_for_deletion() or String(control.get_meta(FOCUS_META, "")) != id \
					or (control is BaseButton and (control as BaseButton).disabled):
				continue
			FocusShown.grab(control)
			return


func _turn(list: String, direction: int) -> void:
	# Left before the page is dropped, which commits it once: a field freed with the focus would commit
	# inside the redraw.
	var field := _typed_field()
	if field != null:
		field.release_focus()
	var next := clampi(page(list) + direction, 0, pages(list) - 1)
	if next == page(list):
		return
	_page_of[list] = next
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
		if control.focus_mode != Control.FOCUS_ALL or not control.is_visible_in_tree() \
				or control.is_queued_for_deletion():
			continue
		if held != "" and String(control.get_meta(FOCUS_META, "")) == held:
			FocusShown.grab(control)
			return
		if first == null:
			first = control
		if setting == null and control.has_meta(FOCUS_META) and not (control as Button != null
				and (control as Button).disabled):
			setting = control
	if (fresh or held != "") and (setting != null or first != null):
		FocusShown.grab(setting if setting != null else first)


static func _mark(control: Control, id: String) -> void:
	control.set_meta(FOCUS_META, id)


# ---- layout ----------------------------------------------------------------------

func _rebuild() -> void:
	_m = F.CLOSE_FIT if _held.has(KEPT_CLOSE) else F.ROOMY
	_form_split = _held.has(KEPT_SPLIT)
	var tall := _draw_form()
	if tall > _room.y and not _held.has(KEPT_CLOSE):
		_m = _held.keep(KEPT_CLOSE, F.CLOSE_FIT)
		tall = _draw_form()
	if tall > _room.y and _has_lists() and not _form_split:
		_form_split = _held.keep(KEPT_SPLIT, true)
		tall = _draw_form()
	height_wanted.emit(_held.most(KEPT_HEIGHT, minf(tall, _room.y)))


func _has_lists() -> bool:
	return (_model["blocks"] as Array).any(func(block: Dictionary) -> bool: return block.has("rows"))


## Draw the form, or its page, with the measures in hand. Answers the height it takes.
func _draw_form() -> float:
	_clear()
	_body = Control.new()
	_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_body)
	var narrow := _room.x < F.WIDE_WIDTH * 0.75
	var pad := F.PAD_SMALL_SIDE if narrow else F.PAD_SIDE
	var width := _room.x - pad * 2.0
	var at := _heading(pad, width)
	var gap: float = _m["gap"]
	var top: Array = []
	var columns: Array = [[], []]
	for block: Dictionary in _model["blocks"]:
		if _form_split and block.has("rows") != (_form_page == 1):
			continue
		if int(block["side"]) < 0:
			if not _form_split or _form_page == 0:
				top.append(block)
		else:
			columns[int(block["side"])].append(block)
	_seat_kit(columns[0])
	if not top.is_empty():
		var row := HFlowContainer.new()
		row.add_theme_constant_override("h_separation", int(F.COLUMN_GAP))
		row.add_theme_constant_override("v_separation", int(gap))
		for block: Dictionary in top:
			row.add_child(_block(block, width))
		_body.add_child(row)
		row.position = Vector2(pad, at)
		row.size = Vector2(width, 0.0)
		# A flow takes its height once it has its width.
		row.notification(Container.NOTIFICATION_SORT_CHILDREN)
		at += row.get_combined_minimum_size().y + gap
	var two: bool = not (columns[1] as Array).is_empty() and not (columns[0] as Array).is_empty() and not narrow
	var column_width := (width - F.COLUMN_GAP) * 0.5 if two else width
	var drawn: Array = columns if two else [(columns[0] as Array) + (columns[1] as Array)]
	var foot: float = (_m["go"] as Vector2).y + float(_m["pad_foot"]) + gap
	var lists := 0
	for blocks: Array in drawn:
		for block: Dictionary in blocks:
			lists += 1 if block.has("rows") else 0
	# On a split form the foot's pager turns the form, so each list pages under itself.
	var apart := lists > 1 or _form_split
	var list_rows := int(_held.least("rows%d" % _form_page,
		_rows_that_fit(drawn, _room.y - at - foot, column_width, apart)))
	_pages_of.clear()
	for blocks: Array in drawn:
		for block: Dictionary in blocks:
			if not block.has("rows"):
				continue
			var kind := String(block["kind"])
			var count := maxi(ceili(float((block["rows"] as Array).size()) / float(list_rows)), 1)
			_pages_of[kind] = count
			_page_of[kind] = clampi(int(_page_of.get(kind, 0)), 0, count - 1)
	var bottom := at
	for index in drawn.size():
		var column := VBoxContainer.new()
		column.add_theme_constant_override("separation", int(gap))
		for block: Dictionary in drawn[index]:
			column.add_child(_listed(block, list_rows, column_width, apart))
		_body.add_child(column)
		column.position = Vector2(pad + index * (column_width + F.COLUMN_GAP), at)
		column.size = Vector2(column_width, column.get_combined_minimum_size().y)
		bottom = maxf(bottom, at + column.size.y)
	# The foot stands where this opening's height puts it, however short this choice is.
	var least: float = _held.at(KEPT_HEIGHT) - (_m["go"] as Vector2).y - float(_m["pad_foot"])
	_drawn_height = _foot(pad, width, maxf(bottom + gap, least))
	return _drawn_height


## How many list rows the tallest column leaves room for, with a pager under each list where there are two.
func _rows_that_fit(drawn: Array, space: float, width: float, paged_apart: bool) -> int:
	var fit := F.MOST_ROWS
	for blocks: Array in drawn:
		var fixed := 0.0
		var pagers := 0.0
		var lists := 0
		var longest := 0
		for block: Dictionary in blocks:
			var bare := block.duplicate()
			if bare.has("rows"):
				longest = maxi(longest, (bare["rows"] as Array).size())
				bare["rows"] = []
				bare["empty"] = ""
				lists += 1
				pagers += F.PAGER_HEIGHT if paged_apart else 0.0
			var node := _block(bare, width)
			fixed += node.get_combined_minimum_size().y + float(_m["gap"])
			node.free()
		if lists == 0:
			continue
		var room := floori((space - fixed) / (float(_m["row"]) * lists))
		# A list that fits whole draws no pager, so it needs no room for one.
		if longest > room and pagers > 0.0:
			room = floori((space - fixed - pagers) / (float(_m["row"]) * lists))
		fit = mini(fit, room)
	return maxi(fit, F.LIST_MIN_ROWS)


## A block with its list cut to the page it stands on, and its own pager under it where it pages apart.
func _listed(block: Dictionary, per_page: int, width: float, paged_apart: bool) -> Control:
	if not block.has("rows"):
		return _block(block, width)
	var kind := String(block["kind"])
	var at := int(_page_of.get(kind, 0))
	var cut := block.duplicate()
	cut["rows"] = (block["rows"] as Array).slice(at * per_page, (at + 1) * per_page)
	var node := _block(cut, width)
	node.set_meta(LIST_META, kind)
	if paged_apart and int(_pages_of[kind]) > 1:
		node.add_child(_pager(kind, kind + "_"))
	return node


func _pager(list: String, prefix: String) -> HBoxContainer:
	var at := page(list)
	var count := pages(list)
	var pager := FormParts.pager(_glyph(LookStyle.PREV_GLYPH, prefix + "page_previous", at > 0, "",
		func() -> void: _turn(list, -1)), at, count,
		_glyph(LookStyle.NEXT_GLYPH, prefix + "page_next", at < count - 1, "", func() -> void: _turn(list, 1)))
	var words := pager.get_child(1) as Label
	words.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	words.custom_minimum_size.x = _wide(F.PAGE_OF % [F.WIDEST_COUNT, F.WIDEST_COUNT], LookStyle.SIDE_SIZE)
	return pager


func _form_pager() -> HBoxContainer:
	var pager := FormParts.pager(_glyph(LookStyle.PREV_GLYPH, "form_page_previous", _form_page > 0, "",
		func() -> void: _turn_form(-1)), _form_page, 2,
		_glyph(LookStyle.NEXT_GLYPH, "form_page_next", _form_page < 1, "", func() -> void: _turn_form(1)))
	pager.name = "FormPager"
	return pager


func _heading(pad: float, width: float) -> float:
	var title := LookStyle.heading(String(_model["title"]))
	title.add_theme_font_size_override("font_size", int(_m["heading_font"]))
	_body.add_child(title)
	var top: float = _m["pad_top"]
	title.position = Vector2(pad, top)
	title.size = title.get_minimum_size()
	var quiet := LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET, String(_model["quiet"]))
	_body.add_child(quiet)
	quiet.size = quiet.get_minimum_size()
	quiet.position = Vector2(pad + title.size.x + F.BLOCK_GAP, top + title.size.y - quiet.size.y - F.QUIET_LIFT)
	var close := LookStyle.close_button(func() -> void: closed.emit())
	_mark(close, "close")
	close.remove_meta(FOCUS_META)
	close.name = "Close"
	_body.add_child(close)
	close.position = Vector2(pad + width - LookStyle.CLOSE_HIT.x, top)
	return top + float(_m["heading_row"])


## The pager at the foot's left, the button and its reason at its right. Answers the view's height.
func _foot(pad: float, width: float, top: float) -> float:
	var go: Dictionary = _model["go"]
	var button := Button.new()
	button.name = "Go"
	button.text = String(go["label"])
	button.disabled = not bool(go["enabled"])
	button.tooltip_text = String(go["tooltip"]) if bool(go["enabled"]) \
		else String(go.get("reasons", go["reason"]))
	FormParts.dress_go(button, int(_m["go_font"]))
	_mark(button, "go")
	var meta: StringName = go["meta"]
	if meta != &"":
		button.set_meta(meta, true)
	button.pressed.connect(func() -> void: _act("go", null))
	_body.add_child(button)
	var go_size: Vector2 = _m["go"]
	button.size = go_size
	button.position = Vector2(pad + width - go_size.x, top)
	if not bool(go["enabled"]) and String(go["reason"]) != "":
		var room := minf(width - go_size.x - F.BLOCK_GAP * 2.0 - F.NAME_WIDTH, F.PACK_WIDTH)
		var why := FormParts.reason(String(go["reason"]), bool(go.get("danger", false)), Vector2(room, go_size.y))
		why.set_meta(BandPanelController.TRADE_SEND_REASON_META, true)
		_body.add_child(why)
		why.position = Vector2(button.position.x - F.BLOCK_GAP - room, top)
		why.size = Vector2(room, go_size.y)
	var pager: HBoxContainer = null
	if _form_split:
		pager = _form_pager()
	elif _pages_of.size() == 1 and int(_pages_of.values()[0]) > 1:
		pager = _pager(String(_pages_of.keys()[0]), "")
	if pager != null:
		_body.add_child(pager)
		pager.position = Vector2(pad, top + (go_size.y - F.PAGER_HEIGHT) * 0.5)
	return top + go_size.y + float(_m["pad_foot"])


func _glyph(mark: String, id: String, enabled: bool, reason: String, on_press: Callable) -> Button:
	var button := FormParts.glyph(mark, id, enabled, reason)
	_mark(button, id)
	if on_press.is_valid():
		button.pressed.connect(on_press)
	return button


## Bind a good's or the party's `−` and `+` to `op`, whose count `what` stands at `value`. `arg` makes the press's
## argument from the signed amount.
func _bind_step(less: Button, add: Button, what: String, value: float, op: String, arg: Callable,
		spec: Dictionary) -> void:
	StepControl.bind(less, add, spec.merged({"key": "form:%s:%s:%s" % [_model["mission"], op, what], "value": value,
		"before": _commit_typed, "stepped": func(amount: float) -> void: acted.emit(op, arg.call(amount))}))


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


## `− count +`.
func _stepper(block: Dictionary) -> HBoxContainer:
	var count := int(block["count"])
	var row := FormParts.line(F.BLOCK_GAP * 0.5)
	var less := _glyph(LookStyle.LOWER_GLYPH, "fewer", count > int(block["min"]), "", Callable())
	row.add_child(less)
	var value := LookStyle.figure(str(count))
	value.add_theme_font_size_override("font_size", F.COUNT_FONT)
	value.custom_minimum_size.x = F.VALUE_WIDTH
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(value)
	var full := count >= int(block["max"])
	var add := _glyph(LookStyle.RAISE_GLYPH, "more", not full,
		String(block.get("max_reason", "")) if full else "", Callable())
	row.add_child(add)
	_bind_step(less, add, "", count, "workers", func(amount: float) -> int: return int(amount),
		{"least": block["min"], "most": block["max"], "unit": HudConst.WORKER_STEP, "shows": value,
			"format": func(shown: float) -> String: return str(int(shown))})
	row.set_meta(HudWidgets.PARTY_STEPPER_COUNT_META, count)
	return row


func _party(block: Dictionary) -> Control:
	var tooltip := String(block["tooltip"])
	var split := String(_model["mission"]) == HudComposeVocab.COMPOSE_MISSION_SPLIT
	var box: BoxContainer = FormParts.stack(F.BLOCK_GAP * 0.5) if split else FormParts.line(F.BLOCK_GAP)
	var picture := FormParts.picture(String(block["art"]), float(block["art_tall"]) * float(_m["art"]))
	picture.tooltip_text = tooltip
	picture.mouse_filter = Control.MOUSE_FILTER_PASS
	box.add_child(picture)
	var side := FormParts.stack(2.0)
	side.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	# The words stand centred under the count, whatever else shares the column.
	var counted := FormParts.stack(2.0)
	counted.size_flags_horizontal = Control.SIZE_SHRINK_CENTER if split else Control.SIZE_SHRINK_BEGIN
	var stepper := _stepper(block)
	var words := FormParts.words(String(block["words"]))
	stepper.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	words.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	if split:
		stepper.custom_minimum_size.y = F.SPLIT_COUNT_ROW
	counted.add_child(stepper)
	counted.add_child(words)
	side.add_child(counted)
	side.tooltip_text = tooltip
	side.mouse_filter = Control.MOUSE_FILTER_PASS
	if block.has("with"):
		side.add_theme_constant_override("separation", int(F.BLOCK_GAP))
		side.add_child(_kit(block["with"]))
	box.add_child(side)
	return box


func _stays(block: Dictionary) -> Control:
	var box := FormParts.stack(F.BLOCK_GAP * 0.5)
	box.add_child(FormParts.picture(String(block["art"]), F.SPLIT_ART_HEIGHT * float(_m["art"])))
	var count := LookStyle.figure(str(int(block["count"])))
	count.add_theme_font_size_override("font_size", F.BIG_COUNT_FONT)
	count.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	count.custom_minimum_size.y = F.SPLIT_COUNT_ROW
	count.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	box.add_child(count)
	var words := FormParts.words(String(block["words"]))
	words.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(words)
	box.tooltip_text = String(block["tooltip"])
	box.mouse_filter = Control.MOUSE_FILTER_PASS
	return box


func _spinner(id: String, word: String, tooltip: String, can_step: bool, on_step: Callable) -> HBoxContainer:
	return FormParts.spinner(_glyph(LookStyle.PREV_GLYPH, id + "_previous", can_step, "",
		func() -> void: on_step.call(-1)), word, tooltip,
		_glyph(LookStyle.NEXT_GLYPH, id + "_next", can_step, "", func() -> void: on_step.call(1)))


func _kit(block: Dictionary) -> Control:
	var box := FormParts.line(F.BLOCK_GAP)
	# The picture, the name and the lines each keep the room of their widest, so no press moves an arrow.
	var tall := F.KIT_ART_HEIGHT * float(_m["art"])
	var art := FormParts.picture(String(block["art"]), tall)
	for other: String in block.get("arts", []):
		if other != "":
			art.custom_minimum_size.x = maxf(art.custom_minimum_size.x, ObjectPicture.width_for(other, tall, F.ART_MOST))
	box.add_child(art)
	var side := FormParts.stack(2.0)
	side.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var spinner := _spinner("kit", String(block["name"]), String(block["tooltip"]), int(block["count"]) > 1,
		func(direction: int) -> void: _act("kit", direction))
	spinner.set_meta(KitRoster.KIT_PICKER_META, true)
	var name_label := spinner.get_node("Word") as Label
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for word: String in block.get("names", []):
		name_label.custom_minimum_size.x = maxf(name_label.custom_minimum_size.x,
			_wide(word, LookStyle.NAME_SIZE))
	side.add_child(spinner)
	for word: String in block.get("widest", []):
		side.custom_minimum_size.x = maxf(side.custom_minimum_size.x, _wide(word, LookStyle.SIDE_SIZE))
	for key: String in ["line", "short"]:
		var line := FormParts.words(String(block[key]),
			LookStyle.Tone.INK if key == "short" else LookStyle.Tone.QUIET)
		line.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		if key == "short" and String(block[key]) != "":
			line.set_meta(KitRoster.KIT_HINT_META, true)
		side.add_child(line)
	box.add_child(side)
	return box


static func _wide(word: String, size_px: int) -> float:
	return ceilf(LookStyle.text_font().get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size_px).x)


## A spinner over the choices that may be taken; the others' reasons are on its hover.
func _pick(block: Dictionary) -> Control:
	var box := FormParts.stack(2.0)
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.add_child(FormParts.words(String(block["title"])))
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
			_act(op, (open[posmod(index + direction, open.size())] as Dictionary)["id"]))
	spinner.set_meta(HudDealingsVocab.CHOICE_META, block["chosen"])
	# Room for the longest choice, so the arrows stay under the mouse.
	var word := spinner.get_node("Word") as Label
	word.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for option: Dictionary in block["options"]:
		word.custom_minimum_size.x = maxf(word.custom_minimum_size.x,
			_wide(String(option["word"]), LookStyle.NAME_SIZE))
	box.add_child(spinner)
	return box


func _to(block: Dictionary) -> Control:
	var row := FormParts.line(F.BLOCK_GAP)
	row.add_child(FormParts.picture(String(block["art"]), F.PLACE_ART_HEIGHT * float(_m["art"])))
	var side := FormParts.stack(2.0)
	side.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	side.add_child(FormParts.words(F.TO))
	var line := FormParts.line(F.BLOCK_GAP * 0.5)
	var who := LookStyle.link(String(block["name"]), func() -> void: _act("choose", null),
		LookStyle.NAME_SIZE)
	who.tooltip_text = String(block["tooltip"])
	_mark(who, "to")
	line.add_child(who)
	# The name is the press that chooses, and chooses again.
	who.set_meta(BandPanelController.TRADE_DESTINATION_UNSET_META if bool(block["unset"])
		else HudWidgets.READ_ONLY_FIELD_META, true)
	side.add_child(line)
	if String(block["line"]) != "":
		side.add_child(FormParts.words(String(block["line"])))
	row.add_child(side)
	return row


func _goods(block: Dictionary, width: float) -> Control:
	var box := FormParts.stack(0.0)
	if String(block["title"]) != "":
		box.add_child(LookStyle.heading(String(block["title"])))
	var pack: Dictionary = block["pack"]
	var bar := LookStyle.bar(float(pack["mass"]), maxf(float(pack["cap"]), float(pack["mass"])),
		LookStyle.BAR_NO_MARK, LookStyle.Tone.DANGER if bool(pack["over"]) else LookStyle.Tone.INK)
	bar.custom_minimum_size = Vector2(minf(F.PACK_WIDTH, width), LookStyle.BAR_HEIGHT)
	bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	bar.set_meta(BandPanelController.TRADE_PACK_BAR_META, bool(pack["full"]))
	box.add_child(bar)
	var carried := FormParts.words(String(pack["words"]), LookStyle.Tone.DANGER if bool(pack["over"])
		else LookStyle.Tone.QUIET)
	carried.set_meta(BandPanelController.TRADE_MASS_METER_META, true)
	box.add_child(carried)
	for row: Dictionary in block["rows"]:
		box.add_child(_good_row(row))
	if String(block.get("empty", "")) != "":
		box.add_child(FormParts.words(String(block["empty"])))
	return box


func _row_name(row: Dictionary, indent: float) -> Control:
	var head := FormParts.line(F.BLOCK_GAP * 0.5)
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
	var words: Control = _grades_link(row) if bool(row.get("graded", false)) \
		else FormParts.words(String(row["name"]), LookStyle.Tone.INK)
	words.set("clip_text", true)
	words.set("text_overrun_behavior", TextServer.OVERRUN_TRIM_ELLIPSIS)
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(words)
	return head


## A good held in grades: its name, underlined, opens and shuts them.
func _grades_link(row: Dictionary) -> Button:
	var key := String(row["key"])
	var link := LookStyle.link(String(row["name"]), func() -> void: _act("grades", key), LookStyle.SIDE_SIZE)
	link.alignment = HORIZONTAL_ALIGNMENT_LEFT
	link.tooltip_text = HudComposeVocab.TRADE_GRADES_HIDE_TOOLTIP if bool(row["open"]) \
		else HudComposeVocab.TRADE_GRADES_SHOW_TOOLTIP
	_mark(link, key + "/grades")
	link.set_meta(HudWidgets.CARGO_GRADES_TOGGLE_META, key)
	return link


func _good_row(row: Dictionary) -> Control:
	var line := FormParts.line(F.BLOCK_GAP * 0.5)
	line.custom_minimum_size.y = float(_m["row"])
	line.tooltip_text = String(row["tooltip"])
	line.mouse_filter = Control.MOUSE_FILTER_PASS
	var key := String(row["key"])
	line.set_meta(HudWidgets.CARGO_ROW_KEY_META, key)
	var grade := bool(row["grade"])
	if not grade:
		line.set_meta(HudWidgets.CARGO_GOOD_ROW_META, true)
	line.add_child(_row_name(row, F.GRADE_INDENT if grade else 0.0))
	var held := FormParts.words("" if grade else String(row["held_words"]))
	held.custom_minimum_size.x = F.HELD_WIDTH
	held.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(held)
	var less := _glyph(LookStyle.LOWER_GLYPH, key + "/minus", String(row["minus_reason"]) == "",
		String(row["minus_reason"]), Callable())
	less.set_meta(HudWidgets.CARGO_CONTROL_META, HudWidgets.CARGO_CONTROL_MINUS)
	line.add_child(less)
	var field: LineEdit = field_maker.call(key, float(row["amount"]), float(row["ceiling"]))
	_dress_field(field, float(row["amount"]))
	_mark(field, key + "/field")
	# Esc gives the focus back to the row, not to nothing.
	field.gui_input.connect(func(event: InputEvent) -> void:
		if KeyboardArbiter.is_escape_key(event):
			_focus_on.call_deferred([key + "/plus", key + "/minus", key + "/all"]))
	line.add_child(field)
	var add := _glyph(LookStyle.RAISE_GLYPH, key + "/plus", String(row["plus_reason"]) == "",
		String(row["plus_reason"]), Callable())
	add.set_meta(HudWidgets.CARGO_CONTROL_META, HudWidgets.CARGO_CONTROL_PLUS)
	line.add_child(add)
	_bind_step(less, add, key, float(row["amount"]), "cargo",
		func(amount: float) -> Array: return [key, amount],
		{"least": 0.0, "most": row["ceiling"], "unit": HudComposeVocab.COMPOSE_CARGO_STEP, "shows": field,
			"format": BandFormGoods.amount_text})
	if not grade:
		var all := LookStyle.link(F.ALL, func() -> void: _act("all", key))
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
	var box := FormParts.stack(0.0)
	box.add_child(LookStyle.heading(String(block["title"])))
	for row: Dictionary in block["rows"]:
		var line := FormParts.line(F.BLOCK_GAP * 0.5)
		line.custom_minimum_size.y = float(_m["row"])
		var key := String(row["key"])
		line.set_meta(HudDealingsVocab.LEG_ROW_META, key)
		line.add_child(_row_name(row, 0.0))
		var less := _glyph(LookStyle.LOWER_GLYPH, key + "/ask_minus", String(row["minus_reason"]) == "",
			String(row["minus_reason"]), Callable())
		less.set_meta(HudDealingsVocab.LEG_STEP_META, key)
		line.add_child(less)
		var value := LookStyle.figure(BandFormGoods.amount_text(float(row["amount"])))
		value.add_theme_font_size_override("font_size", LookStyle.NAME_SIZE)
		value.custom_minimum_size.x = F.VALUE_WIDTH
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		value.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		line.add_child(value)
		var more := _glyph(LookStyle.RAISE_GLYPH, key + "/ask_plus", true, "", Callable())
		more.set_meta(HudDealingsVocab.LEG_STEP_META, key)
		line.add_child(more)
		_bind_step(less, more, key, float(row["amount"]), "ask",
			func(amount: float) -> Array: return [key, roundi(amount / HudDealingsVocab.LEG_STEP)],
			{"least": 0.0, "unit": HudDealingsVocab.LEG_STEP, "shows": value, "format": BandFormGoods.amount_text})
		box.add_child(line)
	return box
