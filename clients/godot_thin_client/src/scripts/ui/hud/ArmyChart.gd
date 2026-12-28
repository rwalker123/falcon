class_name ArmyChart
extends Control

## **THE ORDER OF BATTLE'S ORG CHART** (`docs/plan_battles.md`, "The panel"): the whole tree as boxes joined by
## connector lines, on a canvas the player pans (drag anywhere) and zooms (the wheel, anchored at the cursor; a bar
## bottom-right with -, the percent, +, Fit and Selected). It renders the model it is handed and holds no game state:
## a click is an intent signal (`unit_pressed`, `fold_toggled`, `ghost_pressed`) and `OrderOfBattleView` answers with a
## new model. **PAN AND ZOOM LIVE HERE AND SURVIVE A NEW MODEL** -- a re-render after a click must never move the tree
## under the player's hand -- and the chart opens at Fit.
##
## **THE CHART HIT-TESTS ITSELF.** The boxes, fold toggles and ghost slot ignore the mouse, and a press-release that
## did not travel `DRAG_THRESHOLD` is resolved against the node rects here. That is what lets a drag that STARTS on a
## box pan the chart instead of being eaten by it, and it keeps every pointer rule in one place.

signal unit_pressed(unit_id: int)
signal fold_toggled(unit_id: int)
signal ghost_pressed(parent_id: int)
## SEND MODES: a click on a box that can be ticked (`ArmySendPick`); the view relays it, the controller also focuses the unit.
signal send_toggled(unit_id: int)

## How far (px) a press may travel and still be a click.
const DRAG_THRESHOLD := 4.0

var _canvas: Control = null
var _lines: ChartLines = null
var _zoom_label: Label = null
var _empty_label: Label = null
var _model: Dictionary = {}
var _layout: Dictionary = {}
var _zoom: float = 1.0
var _pan: Vector2 = Vector2.ZERO
var _press_at: Vector2 = Vector2.ZERO
var _pressed: bool = false
var _dragged: bool = false
var _pending_fit: bool = false
var _pending_centre: int = HudArmyVocab.NO_UNIT
## `{unit id: Rect2}` of the boxes, `{unit id: Rect2}` of the fold toggles, and the ghost's `{rect, parent, enabled, tip}`.
var _box_rects: Dictionary = {}
var _fold_rects: Dictionary = {}
var _ghost_hit: Dictionary = {}

func _ready() -> void:
	name = HudArmyVocab.CHART_NAME
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	var ground := ColorRect.new()
	ground.color = HudStyle.GROUND
	ground.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ground.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(ground)
	_canvas = Control.new()
	_canvas.name = HudArmyVocab.CHART_CANVAS_NAME
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_canvas)
	_lines = ChartLines.new()
	_lines.name = "ChartLines"
	_lines.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.add_child(_lines)
	_empty_label = Label.new()
	_empty_label.name = "ChartEmpty"
	_empty_label.text = HudArmyVocab.NO_ARMY_TEXT
	_empty_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_empty_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_empty_label.add_theme_font_size_override("font_size", HudArmyVocab.SMALL_FONT_SIZE)
	_empty_label.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	_empty_label.visible = false
	add_child(_empty_label)
	_build_hint()
	_build_zoom_bar()

func _build_hint() -> void:
	var hint := Label.new()
	hint.name = "ChartHint"
	hint.text = HudArmyVocab.CHART_HINT_TEXT
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint.add_theme_font_size_override("font_size", HudArmyVocab.CHART_HINT_FONT_SIZE)
	hint.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	hint.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	hint.offset_left = HudArmyVocab.CHART_CORNER_INSET
	hint.offset_bottom = -HudArmyVocab.CHART_CORNER_INSET
	hint.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(hint)

func _build_zoom_bar() -> void:
	var bar := PanelContainer.new()
	bar.name = HudArmyVocab.ZOOM_BAR_NAME
	bar.mouse_filter = Control.MOUSE_FILTER_STOP
	var style := HudStyle.card_stylebox()
	style.bg_color = HudStyle.PANEL_SOLID
	style.set_content_margin_all(HudArmyVocab.ZOOM_BAR_PADDING)
	bar.add_theme_stylebox_override("panel", style)
	bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	bar.offset_right = -HudArmyVocab.CHART_CORNER_INSET
	bar.offset_bottom = -HudArmyVocab.CHART_CORNER_INSET
	bar.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudArmyVocab.ZOOM_BAR_SEPARATION)
	bar.add_child(row)
	row.add_child(_zoom_button("ZoomOut", HudArmyVocab.ZOOM_OUT_TEXT, HudArmyVocab.ZOOM_OUT_TOOLTIP,
		func() -> void: zoom_by(1.0 / HudArmyVocab.CHART_ZOOM_STEP)))
	_zoom_label = Label.new()
	_zoom_label.name = "ZoomPercent"
	_zoom_label.custom_minimum_size = Vector2(HudArmyVocab.ZOOM_PERCENT_WIDTH, 0.0)
	_zoom_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_zoom_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_zoom_label.add_theme_font_size_override("font_size", HudArmyVocab.SMALL_FONT_SIZE)
	_zoom_label.add_theme_color_override("font_color", HudStyle.INK_DIM)
	row.add_child(_zoom_label)
	row.add_child(_zoom_button("ZoomIn", HudArmyVocab.ZOOM_IN_TEXT, HudArmyVocab.ZOOM_IN_TOOLTIP,
		func() -> void: zoom_by(HudArmyVocab.CHART_ZOOM_STEP)))
	row.add_child(_zoom_button("ZoomFit", HudArmyVocab.ZOOM_FIT_TEXT, HudArmyVocab.ZOOM_FIT_TOOLTIP, fit))
	row.add_child(_zoom_button("ZoomSelected", HudArmyVocab.ZOOM_SELECTED_TEXT, HudArmyVocab.ZOOM_SELECTED_TOOLTIP,
		func() -> void: centre_on(int(_model.get("selected", HudArmyVocab.NO_UNIT)))))
	add_child(bar)

func _zoom_button(node_name: String, text: String, tip: String, on_press: Callable) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = text
	button.tooltip_text = tip
	button.focus_mode = Control.FOCUS_NONE
	HudStyle.apply_button(button, "ghost")
	HudWidgets.trim_button_padding(button, HudWorkVocab.WORK_STEPPER_PADDING_V)
	button.pressed.connect(on_press)
	return button

# ---- the model -------------------------------------------------------------------------------------------------

## `model`: `units`, `folds`, `selected`, `learning`. Rebuilds the boxes; pan and zoom stay where they are.
func set_model(model: Dictionary) -> void:
	_model = model
	var units: Array = model.get("units", [])
	var selected := int(model.get("selected", HudArmyVocab.NO_UNIT))
	var by_id := ArmyTree.index(units)
	var ghost := ArmyReport.ghost_for(units, by_id.get(selected, {}), model.get("learning", {}))
	_layout = ArmyLayout.compute(units, model.get("folds", {}), selected, ghost, int(model.get("turn", 0)))
	_empty_label.visible = (_layout["nodes"] as Array).is_empty()
	_rebuild(units, selected)
	_apply_view()
	_flush_pending()

## What a box says about its leader (`ArmyBox.build`'s `led`), `{}` with no leadership or for the people and a war
## party. A selected headquarters with a leader marks the units under it that it reaches, or does not.
func _leadership_look(units: Array, unit: Dictionary, selected: int) -> Dictionary:
	var leadership: LeaderController = _model.get("leadership")
	if leadership == null or ArmyTree.is_root(unit) or ArmyTree.is_war_party(unit):
		return {}
	var reach := ""
	var head: Dictionary = ArmyTree.index(units).get(selected, {})
	if ArmyLeadership.has_hq(head) and ArmyLeadership.leader_id(head) != HudLeaderVocab.NO_LEADER \
			and not ArmyLeadership.is_empty_hq(head):
		reach = ArmyLeadership.reach_to(unit, selected)
	var problem := ""
	for entry in _model.get("problems", []):
		if ArmyTree.id_of(entry[ArmyLeadership.PROBLEM_UNIT]) == ArmyTree.id_of(unit) \
				and String(entry[ArmyLeadership.PROBLEM_TYPE]) != "":
			problem = String(entry[ArmyLeadership.PROBLEM_TYPE])
			break
	var leader: Dictionary = leadership.leader_row(ArmyLeadership.leader_id(unit))
	return ArmyLeadership.box_look(unit, leader, reach, problem,
		LeaderPortrait.ERA_EARLY if leader.is_empty() else leadership.face_era(leader))

## One line per leader above `unit`, what its range mark is read from: who, how far, and how far their full help goes.
func _range_lines(by_id: Dictionary, unit: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var leadership: LeaderController = _model.get("leadership")
	var distance: Callable = _model.get("distance", Callable())
	if leadership == null:
		return out
	for row in ArmyLeadership.rows_above(unit):
		var over: Dictionary = by_id.get(int(row.get("unit", HudArmyVocab.NO_UNIT)), {})
		if over.is_empty():
			continue
		var leader_name := String(leadership.leader_row(int(row.get("leader_id", 0))).get(HudLeaderVocab.KEY_NAME, ""))
		var away := HudLeaderVocab.away(ArmyLeadership.hex_of(over), ArmyLeadership.hex_of(unit), distance)
		if ArmyLeadership.is_empty_hq(over):
			out.append(HudLeaderVocab.HELPER_TITLE_FORMAT % [leader_name, away] + HudLeaderVocab.HELPER_EMPTY)
			continue
		out.append(HudLeaderVocab.RANGE_LINE_FORMAT % [leader_name, away,
			HudLeaderVocab.hexes(int(over.get("command_range", 0)))])
	return out

## The send context of the model (`ArmySendPick.context_of`), `{}` outside attack and help mode.
func _send_ctx() -> Dictionary:
	return ArmySendPick.context_of(_model)

## What a box wears in a send mode: `{}` outside one, else `{tick, dim, color}` (`ArmyBox.build`).
func _send_look(units: Array, id: int, ctx: Dictionary) -> Dictionary:
	if ctx.is_empty():
		return {}
	var leaves := ArmySendPick.pickable_leaves(units, id, ctx)
	var attack := String(ctx["mode"]) == HudArmyVocab.MODE_ATTACK
	return {"tick": ArmySendPick.state_of(ctx["picks"], leaves) if not leaves.is_empty() else "",
		"dim": ArmySendPick.is_dim(units, id, ctx), "color": HudStyle.DANGER if attack else HudStyle.SIGNAL}

func _rebuild(units: Array, selected: int) -> void:
	for child in _canvas.get_children():
		if child != _lines:
			_canvas.remove_child(child)
			child.queue_free()
	_box_rects.clear()
	_fold_rects.clear()
	_ghost_hit = {}
	var by_id := ArmyTree.index(units)
	var ctx := _send_ctx()
	var box_size := Vector2(HudArmyVocab.BOX_WIDTH, float(_layout["box_height"]))
	for node_variant in _layout["nodes"]:
		var node: Dictionary = node_variant
		var rect: Rect2 = node["rect"]
		if bool(node["ghost"]):
			var spec: Dictionary = node["spec"]
			var ghost := ArmyGhost.make(spec, box_size)
			ghost.position = rect.position
			_canvas.add_child(ghost)
			_ghost_hit = {"rect": rect, "parent": int(node["parent"]), "enabled": bool(spec.get("enabled", false)),
				"tip": String(spec.get("tip", ""))}
			continue
		var id := int(node["id"])
		var unit: Dictionary = by_id[id]
		var box := ArmyBox.build(unit, box_size, id == selected, ArmyReport.is_marching(units, id),
			ArmyReport.has_problem_under(units, id), int(_model.get("turn", 0)),
			ArmyStation.mark_of(units, id, _model.get("bands", {})), _badge(units, id, ctx),
			_send_look(units, id, ctx), _leadership_look(units, unit, selected),
			ArmyLeadership.range_state(unit))
		box.position = rect.position
		_canvas.add_child(box)
		_box_rects[id] = rect
		if bool(node["has_kids"]):
			var fold := _fold_toggle(id, int(node["hidden"]), rect)
			_canvas.add_child(fold)
			_fold_rects[id] = Rect2(fold.position, fold.size)
	_lines.setup(_layout["lines"], Vector2(float(_layout["width"]), float(_layout["height"])))
	_canvas.size = Vector2(float(_layout["width"]), float(_layout["height"]))

## A box's arrival badge: the send mode's, else (a March chooser with a muster point chosen) the turns to that point.
func _badge(units: Array, id: int, ctx: Dictionary) -> Dictionary:
	if not ctx.is_empty():
		return ArmySendPick.badge_of(units, id, ctx)
	return ArmySendPick.chooser_badge(units, id, _model.get("chooser", {}))

## The little toggle centred on a box's bottom edge: `▾` open, `▸ N` folded (N = units hidden).
func _fold_toggle(id: int, hidden: int, rect: Rect2) -> PanelContainer:
	var toggle := PanelContainer.new()
	toggle.name = HudArmyVocab.CHART_FOLD_NAME % id
	toggle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := HudStyle.chip_stylebox(HudStyle.LINE)
	style.bg_color = HudStyle.PANEL_SOLID
	style.content_margin_left = HudArmyVocab.FOLD_PADDING_H
	style.content_margin_right = HudArmyVocab.FOLD_PADDING_H
	style.content_margin_top = 0.0
	style.content_margin_bottom = 0.0
	style.set_corner_radius_all(int(HudArmyVocab.FOLD_HEIGHT * 0.5))
	toggle.add_theme_stylebox_override("panel", style)
	var label := Label.new()
	label.name = "FoldText"
	label.text = HudArmyVocab.FOLD_CLOSED_FORMAT % hidden if hidden > 0 else HudArmyVocab.FOLD_OPEN_TEXT
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", HudArmyVocab.FOLD_FONT_SIZE)
	label.add_theme_color_override("font_color", HudStyle.INK_DIM)
	toggle.add_child(label)
	var width := maxf(HudArmyVocab.FOLD_MIN_WIDTH, toggle.get_combined_minimum_size().x)
	toggle.custom_minimum_size = Vector2(width, HudArmyVocab.FOLD_HEIGHT)
	toggle.size = Vector2(width, HudArmyVocab.FOLD_HEIGHT)
	toggle.position = Vector2(rect.get_center().x - width * 0.5,
		rect.end.y + HudArmyVocab.FOLD_OVERHANG - HudArmyVocab.FOLD_HEIGHT)
	return toggle

# ---- pan and zoom ----------------------------------------------------------------------------------------------

func zoom() -> float:
	return _zoom

func pan() -> Vector2:
	return _pan

func _apply_view() -> void:
	_canvas.scale = Vector2(_zoom, _zoom)
	_canvas.position = _pan
	if _zoom_label != null:
		_zoom_label.text = HudArmyVocab.ZOOM_PERCENT_FORMAT % roundi(_zoom * 100.0)

## Zoom by `factor`, holding the point `anchor` (chart-local) still.
func zoom_at(factor: float, anchor: Vector2) -> void:
	var next := clampf(_zoom * factor, HudArmyVocab.CHART_ZOOM_MIN, HudArmyVocab.CHART_ZOOM_MAX)
	_pan = anchor - (anchor - _pan) * (next / _zoom)
	_zoom = next
	_apply_view()

func zoom_by(factor: float) -> void:
	zoom_at(factor, size * 0.5)

## Fit the whole visible tree, never above 100%.
func fit() -> void:
	if size.x <= 0.0 or size.y <= 0.0 or _layout.is_empty():
		_pending_fit = true
		return
	_pending_fit = false
	var margin := HudArmyVocab.CHART_FIT_MARGIN
	var width := float(_layout["width"])
	var height := float(_layout["height"])
	_zoom = clampf(minf(minf((size.x - margin * 2.0) / width, (size.y - margin * 2.0) / height),
		HudArmyVocab.CHART_FIT_MAX_ZOOM), HudArmyVocab.CHART_ZOOM_MIN, HudArmyVocab.CHART_ZOOM_MAX)
	_pan = Vector2((size.x - width * _zoom) * 0.5, maxf(margin, (size.y - height * _zoom) * 0.5))
	_apply_view()

## Centre the chart on a unit's box (kept where it is when the unit is not drawn).
func centre_on(unit_id: int) -> void:
	if not _box_rects.has(unit_id):
		return
	if size.x <= 0.0 or size.y <= 0.0:
		_pending_centre = unit_id
		return
	_pending_centre = HudArmyVocab.NO_UNIT
	var rect: Rect2 = _box_rects[unit_id]
	_pan = size * 0.5 - rect.get_center() * _zoom
	_apply_view()

func request_fit() -> void:
	_pending_fit = true
	_flush_pending()

func request_centre(unit_id: int) -> void:
	_pending_centre = unit_id
	_flush_pending()

func _flush_pending() -> void:
	if _layout.is_empty() or size.x <= 0.0 or size.y <= 0.0:
		return
	if _pending_fit:
		fit()
	if _pending_centre != HudArmyVocab.NO_UNIT:
		centre_on(_pending_centre)

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_flush_pending()

## The box's rect in CHART-local pixels now (the harness reads it to see a box is on screen).
func box_screen_rect(unit_id: int) -> Rect2:
	if not _box_rects.has(unit_id):
		return Rect2()
	var rect: Rect2 = _box_rects[unit_id]
	return Rect2(rect.position * _zoom + _pan, rect.size * _zoom)

func has_box(unit_id: int) -> bool:
	return _box_rects.has(unit_id)

func box_ids() -> Array:
	return _box_rects.keys()

func ghost_slot() -> Dictionary:
	return _ghost_hit

# ---- the pointer -----------------------------------------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_WHEEL_UP and button.pressed:
			zoom_at(HudArmyVocab.CHART_ZOOM_STEP, button.position)
			accept_event()
		elif button.button_index == MOUSE_BUTTON_WHEEL_DOWN and button.pressed:
			zoom_at(1.0 / HudArmyVocab.CHART_ZOOM_STEP, button.position)
			accept_event()
		elif button.button_index == MOUSE_BUTTON_LEFT:
			if button.pressed:
				_pressed = true
				_dragged = false
				_press_at = button.position
			else:
				if _pressed and not _dragged:
					_click(button.position)
				_pressed = false
				_dragged = false
				mouse_default_cursor_shape = Control.CURSOR_ARROW
			accept_event()
	elif event is InputEventMouseMotion and _pressed:
		var motion := event as InputEventMouseMotion
		if not _dragged and motion.position.distance_to(_press_at) > DRAG_THRESHOLD:
			_dragged = true
			mouse_default_cursor_shape = Control.CURSOR_DRAG
		if _dragged:
			_pan += motion.relative
			_apply_view()
		accept_event()
	elif event is InputEventPanGesture:
		var swipe := event as InputEventPanGesture
		if ClientSettings.swipe_zooms_now(swipe):
			zoom_at(pow(HudArmyVocab.CHART_ZOOM_STEP, -swipe.delta.y * HudArmyVocab.CHART_SWIPE_ZOOM_SHARE), swipe.position)
		else:
			_pan -= swipe.delta * HudArmyVocab.CHART_PAN_GESTURE_SCALE
			_apply_view()
		accept_event()
	elif event is InputEventMagnifyGesture:
		var magnify := event as InputEventMagnifyGesture
		zoom_at(magnify.factor, magnify.position)
		accept_event()

## What is under a chart-local point: `{kind: "fold"|"ghost"|"unit", id}`, or `{}`.
func hit_test(at: Vector2) -> Dictionary:
	var local := (at - _pan) / _zoom
	for id in _fold_rects:
		if (_fold_rects[id] as Rect2).has_point(local):
			return {"kind": "fold", "id": int(id)}
	if not _ghost_hit.is_empty() and (_ghost_hit["rect"] as Rect2).has_point(local):
		return {"kind": "ghost", "id": int(_ghost_hit["parent"])}
	for id in _box_rects:
		if (_box_rects[id] as Rect2).has_point(local):
			return {"kind": "unit", "id": int(id)}
	return {}

func _click(at: Vector2) -> void:
	var hit := hit_test(at)
	if hit.is_empty():
		return
	match String(hit["kind"]):
		"fold":
			fold_toggled.emit(int(hit["id"]))
		"ghost":
			if bool(_ghost_hit.get("enabled", false)):
				ghost_pressed.emit(int(hit["id"]))
		_:
			var units: Array = _model.get("units", [])
			if not ArmySendPick.pickable_leaves(units, int(hit["id"]), _send_ctx()).is_empty():
				send_toggled.emit(int(hit["id"]))
			else:
				unit_pressed.emit(int(hit["id"]))

func _get_tooltip(at_position: Vector2) -> String:
	var hit := hit_test(at_position)
	if hit.is_empty():
		return ""
	match String(hit["kind"]):
		"fold":
			return HudArmyVocab.FOLD_TOOLTIP
		"ghost":
			return String(_ghost_hit.get("tip", ""))
		_:
			var by_id := ArmyTree.index(_model.get("units", []))
			var tip := ArmyBox.tooltip(by_id.get(int(hit["id"]), {}), int(_model.get("turn", 0)))
			var ctx := _send_ctx()
			var units: Array = _model.get("units", [])
			var place := String(ArmyStation.mark_of(units, int(hit["id"]), _model.get("bands", {})).get("tip", ""))
			if place != "":
				tip += "\n" + place
			for line in _range_lines(by_id, by_id.get(int(hit["id"]), {})):
				tip += "\n" + line
			var badge := _badge(units, int(hit["id"]), ctx)
			if bool(badge.get("show", false)):
				tip += "\n" + String(badge["tip"])
			var why := ArmySendPick.refusal_of(units, int(hit["id"]), ctx)
			return tip + "\n" + why if why != "" else tip

## The connector lines, drawn under the boxes.
class ChartLines extends Control:
	var _segments := PackedVector2Array()

	func setup(segments: PackedVector2Array, canvas_size: Vector2) -> void:
		_segments = segments
		size = canvas_size
		queue_redraw()

	func _draw() -> void:
		for index in range(0, _segments.size() - 1, 2):
			draw_line(_segments[index], _segments[index + 1], HudStyle.LINE, HudArmyVocab.CHART_LINE_WIDTH)
