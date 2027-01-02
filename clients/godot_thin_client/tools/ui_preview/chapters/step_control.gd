extends RefCounted

## **THE ONE `−` AND `+`** (`StepControl`). The control's own behaviour on a bare pair (the step on the press, the
## pace of a held press in simulated time, one send at the end, every way a hold stops), then one added row of
## `STEPS` pressed at each kind of place.

const InputProbe := preload("res://tools/ui_preview/input_probe.gd")
const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const Stores := preload("res://tools/ui_preview/chapters/logistics_stores.gd")

const EXPECTED_CHECKPOINTS := 36

## Seconds held, and the number a press from nothing shows then.
const PACE_POINTS := [[0.39, 1], [0.4, 2], [1.5, 8], [3.0, 31], [4.0, 71]]
const SHIFT_HELD := [0.4, 20]
const ROOM := 1000
const NEAR_END := 5
## The added row a check gives the table, and what it must step.
const EXTRA_STEP := 100
const START := 3
const LAYER := 100
const AT := Vector2(600.0, 300.0)
const FAR := Vector2(20.0, 20.0)
const HOME_BAND := 9301
const OTHER_BAND := 9302
const WORKING := 300
const HEX := Vector2i(33, 9)

var h
var _sent: Array = []
var _layer: CanvasLayer = null
var _row: HBoxContainer = null
var _label: Label = null


func run(harness) -> void:
	h = harness
	_layer = CanvasLayer.new()
	_layer.layer = LAYER
	h.add_child(_layer)
	await _press_and_pace()
	await _stops()
	await _keys_and_pad()
	await _redraws()
	var table: Array = StepControl.steps.duplicate(true)
	StepControl.steps.append({"modifiers": KEY_MASK_CTRL | KEY_MASK_SHIFT, "step": EXTRA_STEP})
	await _every_place()
	await _real_places()
	StepControl.steps = table
	_layer.queue_free()
	await h._settle()


# ---- a bare pair -------------------------------------------------------------------------------------------

func _fresh(count: int = 0, most: int = ROOM, key: String = "probe") -> void:
	if _row != null and is_instance_valid(_row):
		_layer.remove_child(_row)
		_row.queue_free()
	_row = HBoxContainer.new()
	_row.position = AT
	_layer.add_child(_row)
	_label = HudWidgets.add_stepper_controls(_row, key, count, most, func(value: int) -> void: _sent.append(value))
	_sent.clear()
	await h._settle()


func _minus() -> Button:
	return _row.get_child(0) as Button


func _plus() -> Button:
	return _row.get_child(2) as Button


func _point(control: Control) -> Vector2:
	return InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), control.get_global_rect().get_center())


func _mouse(at: Vector2, down: bool, mask: int = 0) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = down
	event.position = at
	event.global_position = at
	event.shift_pressed = mask & KEY_MASK_SHIFT != 0
	event.ctrl_pressed = mask & KEY_MASK_CTRL != 0
	h.get_viewport().push_input(event)


## Press and keep holding; time then passes only through `StepControl.advance`.
func _down(button: Button, mask: int = 0) -> void:
	InputProbe.hover(h.get_viewport(), _point(button))
	_mouse(_point(button), true, mask)
	_still()


func _still() -> void:
	var ticker: Node = h.get_tree().root.get_node_or_null("StepControlTicker")
	if ticker != null:
		ticker.set_process(false)


func _up(button: Button) -> void:
	_mouse(_point(button), false)
	var ticker: Node = h.get_tree().root.get_node_or_null("StepControlTicker")
	if ticker != null:
		ticker.set_process(true)


func _rects() -> Array:
	return [_minus().get_global_rect(), _label.get_global_rect(), _plus().get_global_rect()]


func _press_and_pace() -> void:
	await _fresh()
	h._assert_hud("the hover of − and + ends with the table's own words (%s)" % _plus().tooltip_text,
		_plus().tooltip_text.ends_with("Shift: 10"))
	_down(_plus())
	h._assert_hud("the first step lands on the press, and nothing is sent yet (%s %s)" % [_label.text, _sent],
		_label.text == "1" and _sent.is_empty() and StepControl.holding())
	var held := 0.0
	var rects := _rects()
	for point: Array in PACE_POINTS:
		StepControl.advance(float(point[0]) - held)
		held = float(point[0])
		h._assert_hud("held %.2f s it shows %d (%s)" % [held, point[1], _label.text], _label.text == str(point[1]))
	h._assert_hud("nothing moves while it runs", _rects() == rects)
	_up(_plus())
	await h._settle()
	var last := int(PACE_POINTS.back()[1])
	h._assert_hud("one order for the whole hold, with the last number (%s)" % [_sent], _sent == [last])
	await _fresh()
	_down(_plus(), KEY_MASK_SHIFT)
	StepControl.advance(float(SHIFT_HELD[0]))
	_up(_plus())
	await h._settle()
	h._assert_hud("Shift multiplies each step of a hold (%s)" % [_sent], _sent == [int(SHIFT_HELD[1])])


func _stops() -> void:
	await _fresh(0, NEAR_END)
	_down(_plus())
	StepControl.advance(PACE_POINTS.back()[0])
	h._assert_hud("it stops at the end of the range (%s)" % _label.text, _label.text == str(NEAR_END)
		and _plus().disabled and not _minus().disabled)
	_up(_plus())
	await h._settle()
	h._assert_hud("…and sends the end once (%s)" % [_sent], _sent == [NEAR_END])
	await _fresh(0, NEAR_END)
	_down(_plus(), KEY_MASK_SHIFT)
	_up(_plus())
	await h._settle()
	h._assert_hud("a step past the end goes to the end (%s)" % [_sent], _sent == [NEAR_END])
	await _fresh()
	_down(_plus())
	InputProbe.hover(h.get_viewport(), InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), FAR))
	h._assert_hud("the pointer leaving the button ends the hold (%s)" % [_sent],
		not StepControl.holding() and _sent == [1])
	_mouse(InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), FAR), false)
	await h._settle()
	h._assert_hud("…and the release after it sends nothing more (%s)" % [_sent], _sent == [1])
	await _fresh()
	_down(_plus())
	_plus().disabled = true
	StepControl.advance(PACE_POINTS[1][0])
	h._assert_hud("a button dimmed by its place ends the hold (%s)" % [_sent],
		not StepControl.holding() and _sent == [1])
	_up(_plus())
	await _fresh()
	_down(_plus())
	_row.visible = false
	for frame in StepControl.REDRAW_FRAMES + 1:
		StepControl.advance(PACE_POINTS[1][0])
	h._assert_hud("a hidden control gives the hold up and sends nothing (%s)" % [_sent],
		not StepControl.holding() and _sent.is_empty())
	_mouse(Vector2.ZERO, false)
	await _fresh()
	_down(_plus())
	h.get_tree().root.get_node("StepControlTicker").notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	h._assert_hud("the window losing focus ends the hold (%s)" % [_sent], not StepControl.holding() and _sent == [1])
	_up(_plus())
	await h._settle()


func _keys_and_pad() -> void:
	for keycode: Key in [KEY_ENTER, KEY_SPACE]:
		await _fresh()
		_plus().grab_focus()
		for down: bool in [true, false]:
			var event := InputEventKey.new()
			event.keycode = keycode
			event.physical_keycode = keycode
			event.pressed = down
			event.shift_pressed = true
			h.get_viewport().push_input(event)
			if down:
				_still()
				h._assert_hud("%s with Shift held steps ten and holds (%s)" % [OS.get_keycode_string(keycode), _label.text],
					_label.text == "10" and StepControl.holding() and _sent.is_empty())
		await h._settle()
		h._assert_hud("…and its release sends once (%s)" % [_sent], _sent == [10] and not StepControl.holding())
	await _fresh()
	_plus().grab_focus()
	for down: bool in [true, false]:
		var event := InputEventJoypadButton.new()
		event.button_index = JOY_BUTTON_A
		event.pressed = down
		h.get_viewport().push_input(event)
		if down:
			_still()
			StepControl.advance(PACE_POINTS[1][0])
	await h._settle()
	h._assert_hud("a pad's button held repeats and sends once (%s)" % [_sent], _sent == [int(PACE_POINTS[1][1])])


func _redraws() -> void:
	# A snapshot redraws the place mid-hold with the old number.
	await _fresh(START)
	_down(_plus())
	await _redraw(START, "probe")
	h._assert_hud("a redraw during a hold does not pull the number back (%s)" % _label.text,
		_label.text == str(START + 1) and StepControl.holding())
	StepControl.advance(PACE_POINTS[1][0])
	_up(_plus())
	await h._settle()
	h._assert_hud("…and the hold sends once from the redrawn place (%s)" % [_sent], _sent == [START + 2])
	await _fresh(START)
	_down(_plus())
	await _redraw(START, "another")
	StepControl.advance(PACE_POINTS[1][0])
	for frame in StepControl.REDRAW_FRAMES + 1:
		StepControl.advance(0.0)
	h._assert_hud("a control redrawn for another thing ends the hold and sends nothing (%s)" % [_sent],
		not StepControl.holding() and _sent.is_empty())
	_mouse(Vector2.ZERO, false)
	await h._settle()


func _redraw(count: int, key: String) -> void:
	var sent := _sent.duplicate()
	var old := _row
	old.visible = false
	old.queue_free()
	_row = HBoxContainer.new()
	_row.position = AT
	_layer.add_child(_row)
	_label = HudWidgets.add_stepper_controls(_row, key, count, ROOM, func(value: int) -> void: _sent.append(value))
	_sent = sent
	await h.get_tree().process_frame
	_still()


# ---- one added row, every kind of place ---------------------------------------------------------------------

## Ctrl+Shift press and release on `button`.
func _big_press(button: Button) -> void:
	await h._settle()
	InputProbe.hover(h.get_viewport(), _point(button))
	_mouse(_point(button), true, KEY_MASK_CTRL | KEY_MASK_SHIFT)
	_mouse(_point(button), false)
	await h._settle()


func _says_extra(button: Button) -> bool:
	return button.tooltip_text.contains("Ctrl+Shift: %d" % EXTRA_STEP)


func _stand(control: Control) -> void:
	for child in _layer.get_children():
		_layer.remove_child(child)
		child.queue_free()
	_row = null
	control.position = AT
	_layer.add_child(control)
	_sent.clear()


func _place(name: String, raise: Button, expected: Array) -> void:
	var said := _says_extra(raise)
	await _big_press(raise)
	h._assert_hud("%s steps by the added row and says so (%s)" % [name, _sent], said and _sent == expected)


func _every_place() -> void:
	var count := func(value: Variant) -> void: _sent.append(value)
	var row := HBoxContainer.new()
	_stand(row)
	HudWidgets.add_stepper_controls(row, "place:stepper", START, ROOM, count)
	await _place("a worker stepper", row.get_child(2), [START + EXTRA_STEP])
	row = HBoxContainer.new()
	_stand(row)
	HudWidgets.add_range_stepper(row, "place:range", START, ROOM, count)
	await _place("the scouting range", row.get_child(2), [START + EXTRA_STEP])
	row = HBoxContainer.new()
	_stand(row)
	var minus := Button.new()
	var number := LineEdit.new()
	var plus := Button.new()
	for node: Control in [minus, number, plus]:
		row.add_child(node)
	plus.text = "+"
	HudWidgets.bind_count(minus, plus, "place:typed", number, START, 0, ROOM, count)
	await _place("a count with a typed field", plus, [START + EXTRA_STEP])
	row = HBoxContainer.new()
	_stand(row)
	minus = ProductionWidgets.glyph_button("−", "", Callable())
	plus = ProductionWidgets.glyph_button("+", "", Callable())
	row.add_child(minus)
	row.add_child(plus)
	ProductionWidgets.bind_count(minus, plus, "place:production", START, 0, null, Callable(), count)
	await _place("a production count", plus, [START + EXTRA_STEP])
	var stepper := LookStyle.stepper("")
	_stand(stepper)
	BigFront.bind_floor(stepper, "place", 0.0, count)
	await _place("the leave-standing percent", stepper.raise_button, [1.0])
	var spin := JobRow.new()
	_stand(spin)
	spin.pressed.connect(func(action: Dictionary, _source: Control) -> void: _sent.append(action["direction"]))
	spin.show_parts([{JobParts.PART: JobParts.SPIN, "id": "keep", "label": "Keep", "value": str(START),
		"prev": {"direction": -1}, "next": {"direction": 1}, "tooltip": "",
		"glyphs": [LookStyle.LOWER_GLYPH, LookStyle.RAISE_GLYPH],
		"count": {"key": "place:spin", "value": START, "least": 0, "action": {"direction": 0},
			"format": func(shown: float) -> String: return str(int(shown))}}], ROOM, ["place"])
	await _place("a job row's count", (spin.part("keep") as JobRow.Spin).raise, [EXTRA_STEP])


## The first shown `+` under `root` that a `StepControl` with `prefix` in its key is bound to.
func _bound_plus(root: Node, prefix: String) -> Button:
	for node: Node in root.find_children("*", "Button", true, false):
		var button := node as Button
		if not StepControl.bound(button) or not button.is_visible_in_tree():
			continue
		var binding: StepControl = button.get_meta(StepControl.META)
		if binding.raise == button and binding.key.begins_with(prefix):
			return button
	return null


func _real_places() -> void:
	for child in _layer.get_children():
		_layer.remove_child(child)
		child.queue_free()
	_row = null
	await _army_soldiers()
	await _supply_amount()
	await _form_people()


func _army_soldiers() -> void:
	var column := ArmyDetailColumn.new()
	_layer.add_child(column)
	column.position = AT
	var units := ArmyFx.two_level()
	var squad: Dictionary = units.back()
	var model := {"units": units, "unit": squad, "turn": 1,
		"bands": {ArmyFx.BAND_ID: {"name": "Ashfell", "working_age": WORKING}}}
	column.build(model)
	var orders: Array = []
	var plus := _bound_plus(column, "soldiers:")
	var want := int(squad[HudArmyVocab.UNIT_SOLDIERS_WANT_KEY])
	# A want that grows by a figure and gains its `of` moves nothing beside it.
	await h._settle()
	var count: Label = (plus.get_meta(StepControl.META) as StepControl).shows as Label
	var rects := [count.get_global_rect(), plus.get_global_rect()]
	var short := count.text
	_down(plus)
	StepControl.advance(PACE_POINTS.back()[0])
	await h.get_tree().process_frame
	_still()
	h._assert_hud("a squad's count keeps its slot through a hold (%s to %s)" % [short, count.text],
		count.text.length() > short.length() and [count.get_global_rect(), plus.get_global_rect()] == rects)
	# Dropped, not sent: the press after it is the one counted.
	StepControl._drop()
	_mouse(_point(plus), false)
	column.queue_free()
	column = ArmyDetailColumn.new()
	_layer.add_child(column)
	column.position = AT
	column.build(model)
	plus = _bound_plus(column, "soldiers:")
	column.command_requested.connect(func(order: Dictionary) -> void: orders.append(order))
	if plus != null:
		await _big_press(plus)
	h._assert_hud("a squad's soldiers step by the added row, one command (%s)" % [orders],
		orders.size() == 1 and int(orders[0][HudArmyVocab.PAYLOAD_WARRIORS]) == want + EXTRA_STEP)
	column.queue_free()


func _supply_amount() -> void:
	var stores = Stores.new()
	var home: Dictionary = stores._band([stores._good("hide", "material", 500.0, {"give_routine": 400})], [])
	var other: Dictionary = stores._band([stores._good("hide", "material", 0.0, {"short": 300})], [])
	other["band_id"] = OTHER_BAND
	other["entity"] = OTHER_BAND
	other["name"] = "Oxenford"
	# Only a band within reach is offered a stepper.
	home[HudStoresVocab.KEY_LINKS] = [{"band_id": OTHER_BAND, "distance_tiles": 2}]
	var sheet := SupplySheet.new()
	_layer.add_child(sheet)
	sheet.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	sheet.open(HOME_BAND, SupplyPlan.MODE_SEND, "hide", [home, other])
	await h._settle()
	var plus := _bound_plus(sheet, "supply:")
	if plus != null:
		await _big_press(plus)
	var picked: Dictionary = sheet.amounts().get("hide", {})
	h._assert_hud("the supply sheet's amount steps by the added row (%s)" % [picked],
		int(picked.get(OTHER_BAND, 0)) == EXTRA_STEP)
	sheet.queue_free()


func _form_people() -> void:
	var band: Dictionary = BandFx.forage_range_bands()[0]
	band["entity"] = HOME_BAND
	band["faction"] = 0
	band["current_x"] = HEX.x
	band["current_y"] = HEX.y
	band["pos"] = [HEX.x, HEX.y]
	band["working_age"] = WORKING
	band["labor_assignments"] = []
	var tile := BaseFx.food_tile_fixture()
	tile["units"] = [band]
	h._hud.update_band_alerts([band])
	h._hud.release_selection()
	h._show_tile(tile)
	await h._settle()
	h._hud._bandpanel.dispatch_verb(HudComposeVocab.COMPOSE_MISSION_SCOUT, band)
	await h._settle()
	await h._settle()
	var plus := _bound_plus(h._hud, "form:")
	var before := -1.0
	var most := -1.0
	var key := ""
	if plus != null:
		var binding: StepControl = plus.get_meta(StepControl.META)
		before = binding.value
		most = binding.most
		key = binding.key
		await _big_press(plus)
	var after := _bound_plus(h._hud, key) if key != "" else null
	var value: float = (after.get_meta(StepControl.META) as StepControl).value if after != null else -1.0
	h._assert_hud("the scouting form's people step by the added row, to the end where it is nearer (%s to %s of %s)"
		% [before, value, most], before >= 0.0 and value == minf(before + EXTRA_STEP, most) and value > before + 10.0)
	h._hud.close_verb_form()
	await h._settle()
