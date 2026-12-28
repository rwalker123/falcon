class_name ProductionBenchGroups
extends VBoxContainer

## **THE BENCH'S LIST, GROUPED BY PRIORITY, AND THE DRAG AND DROP THAT MOVES UNITS BETWEEN THE GROUPS.**
## A "unit" is a single order or a whole kit order. The list is three groups (High, Normal, Low), each a slim
## heading and then its units in queue order; the view hands each unit's block in through `add_unit`. Units and the
## empty group's pill are set in under their heading by `GROUP_INDENT`, and so is the insertion line.
##
## **THE ENGINE'S OWN DRAG** (`Control.set_drag_forwarding`): a unit's row is the drag source, and EVERY
## mouse-stopping control inside the list forwards `can_drop` and `drop` here, so a drop anywhere over the list
## resolves to the nearest slot between units. The drop target is computed from the pointer, not from the control
## it is over: a heading means the top of its group; else the nearest boundary between unit blocks, or an empty
## group's "Drag here" pill, wins. A boundary shows
## the one bright line, which so never lands inside an open kit or an open row's details; a pill lights up instead.
##
## `place` is the 0-based position among the target group's units counted WITHOUT the dragged one.

## A unit was dropped somewhere that changes something: its `unit` dictionary, the level and the place.
signal move_requested(unit: Dictionary, level: String, place: int)
signal drag_started
signal drag_finished

const KeyboardArbiter := preload("res://src/scripts/KeyboardArbiter.gd")

## `{level: {"head": Control, "units": Array[{"block": Control, "unit": Dictionary}], "pill": PanelContainer}}`, the
## pill only in a group with no units.
var _groups: Dictionary = {}
var _line: ColorRect
var _dragging := false
var _data: Dictionary = {}
var _scroller: ScrollContainer
## The drag in flight has already been dropped.
var _dropped: bool = false
## Where the pointer last was over the list, in global coordinates: the engine reports it with each `can_drop` call,
## and the per-frame work (the autoscroll, the line following a scrolling list) reads it back.
var _last_point := Vector2.ZERO

func _init() -> void:
	name = "ProductionBenchGroups"
	add_theme_constant_override("separation", HudProductionVocab.ORDER_LIST_SEPARATION)
	_line = ColorRect.new()
	_line.color = HudStyle.SIGNAL
	_line.top_level = true
	_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_line.visible = false
	_line.z_index = HudProductionVocab.DROP_LINE_Z
	_line.set_meta(HudProductionVocab.DROP_LINE_META, true)
	add_child(_line)
	set_process(false)
	set_process_input(false)

func add_group(level: String, head: Control) -> void:
	_groups[level] = {"head": head, "units": []}
	add_child(head)

func add_unit(level: String, block: Control, row: Control, unit: Dictionary) -> void:
	(_groups[level]["units"] as Array).append({"block": block, "row": row, "unit": unit})
	add_child(_inset(block))

## A group with nothing in it says it can be dragged into.
func add_pill(level: String) -> void:
	var pill := ProductionWidgets.drop_pill()
	_groups[level]["pill"] = pill
	add_child(_inset(pill))

## `content` set in under its group's heading.
func _inset(content: Control) -> Control:
	var pad := MarginContainer.new()
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pad.add_theme_constant_override("margin_left", int(HudProductionVocab.GROUP_INDENT))
	pad.add_child(content)
	return pad

## Once every group and unit is in: hand drop handling to each control that would otherwise swallow it, and
## the drag itself to each unit's row.
func finish() -> void:
	for level in _groups:
		for entry in _groups[level]["units"]:
			(entry["row"] as Control).set_drag_forwarding(_drag_from.bind(entry["row"], entry), _can_drop.bind(entry["row"]),
				_drop.bind(entry["row"]))
	for node in find_children("*", "Control", true, false):
		var control := node as Control
		if control == _line or control.mouse_filter != Control.MOUSE_FILTER_STOP:
			continue
		if _is_row(control):
			continue
		control.set_drag_forwarding(Callable(), _can_drop.bind(control), _drop.bind(control))

func _is_row(control: Control) -> bool:
	for level in _groups:
		for entry in _groups[level]["units"]:
			if entry["row"] == control:
				return true
	return false

func _can_drop_data(at_position: Vector2, data: Variant) -> bool:
	return _can_drop(at_position, data, self)

func _drop_data(at_position: Vector2, data: Variant) -> void:
	_drop(at_position, data, self)

# ---- the drag ----------------------------------------------------------------------------------------

func _drag_from(_at: Vector2, row: Control, entry: Dictionary) -> Variant:
	row.set_meta(ProductionWidgets.PRESS_ARMED_META, false)
	var unit: Dictionary = entry["unit"]
	var preview := HBoxContainer.new()
	preview.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var icon: Variant = unit.get("icon", null)
	if icon is Texture2D:
		var art := TextureRect.new()
		art.texture = icon
		art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		art.custom_minimum_size = Vector2.ONE * HudProductionVocab.ROW_ICON_SIZE
		preview.add_child(art)
	preview.add_child(ProductionWidgets.label(String(unit.get("name", "")), HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK))
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", HudStyle.card_stylebox())
	card.add_child(preview)
	var holder := Control.new()
	holder.add_child(card)
	card.position = HudProductionVocab.DRAG_PREVIEW_OFFSET
	row.set_drag_preview(holder)
	return {HudProductionVocab.DRAG_UNIT_MARK: true, "unit": unit, "block": entry["block"]}

func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_BEGIN:
		var data: Variant = get_viewport().gui_get_drag_data()
		if data is Dictionary and (data as Dictionary).has(HudProductionVocab.DRAG_UNIT_MARK) and _owns(data):
			_data = data
			_dragging = true
			_dropped = false
			(_data["block"] as Control).modulate.a = HudProductionVocab.DRAG_SOURCE_ALPHA
			_scroller = _scroll_parent()
			set_process(true)
			set_process_input(true)
			drag_started.emit()
	elif what == NOTIFICATION_DRAG_END and _dragging:
		_dragging = false
		set_process(false)
		set_process_input(false)
		_show_target({})
		if is_instance_valid(_data.get("block", null)):
			(_data["block"] as Control).modulate.a = 1.0
		_data = {}
		drag_finished.emit()

## **ESC CANCELS THE DRAG AND NOTHING ELSE.** The engine does not cancel a drag on Esc here, and `Main`'s
## `_unhandled_input` would read the same key as "turn off the Production overlay". This runs first (`_input`),
## cancels the drag and marks the key handled, so the overlay stays up.
func _input(event: InputEvent) -> void:
	if _dragging and KeyboardArbiter.is_escape_key(event):
		get_viewport().gui_cancel_drag()
		get_viewport().set_input_as_handled()

func _owns(data: Dictionary) -> bool:
	for level in _groups:
		for entry in _groups[level]["units"]:
			if entry["block"] == data.get("block", null):
				return true
	return false

func _scroll_parent() -> ScrollContainer:
	var node: Node = get_parent()
	while node != null and not (node is ScrollContainer):
		node = node.get_parent()
	return node as ScrollContainer

func _process(delta: float) -> void:
	if not _dragging:
		return
	var hovered := get_viewport().gui_get_hovered_control()
	if hovered == null or not (hovered == self or is_ancestor_of(hovered)):
		_show_target({})
		return
	if _scroller != null:
		var area := _scroller.get_global_rect()
		if _last_point.x >= area.position.x and _last_point.x <= area.end.x:
			var step := int(HudProductionVocab.DRAG_SCROLL_SPEED * delta)
			if _last_point.y < area.position.y + HudProductionVocab.DRAG_SCROLL_EDGE:
				_scroller.scroll_vertical -= step
			elif _last_point.y > area.end.y - HudProductionVocab.DRAG_SCROLL_EDGE:
				_scroller.scroll_vertical += step
	_show_target(_target_at(_last_point))

func _can_drop(at: Vector2, data: Variant, control: Control) -> bool:
	if not (data is Dictionary and (data as Dictionary).has(HudProductionVocab.DRAG_UNIT_MARK) and _owns(data)):
		return false
	_last_point = control.get_global_rect().position + at
	var target := _target_at(_last_point, data)
	_show_target(target)
	return not target.is_empty() and not bool(target["same"])

## One drag sends at most ONE drop: whatever hands the list a second drop (the list itself or one of its rows, both
## forward here) before the drag ends is ignored.
func _drop(at: Vector2, data: Variant, control: Control) -> void:
	if _dropped:
		return
	_dropped = true
	var target := _target_at(control.get_global_rect().position + at, data)
	_show_target({})
	if target.is_empty() or bool(target["same"]):
		return
	move_requested.emit((data as Dictionary)["unit"], String(target["level"]), int(target["place"]))

## Mark where a drop would land: the target group's pill, else the line. `{}` marks nothing.
func _show_target(target: Dictionary) -> void:
	var lands := not target.is_empty() and not bool(target["same"])
	for level in _groups:
		var pill: PanelContainer = _groups[level].get("pill")
		if pill != null:
			ProductionWidgets.light_drop_pill(pill, lands and target["level"] == level)
	_line.visible = lands and not _groups[target["level"]].has("pill")
	if not _line.visible:
		return
	var area := get_global_rect()
	_line.global_position = Vector2(area.position.x + HudProductionVocab.GROUP_INDENT,
		float(target["y"]) - HudProductionVocab.DROP_LINE_HEIGHT * 0.5)
	_line.size = Vector2(area.size.x - HudProductionVocab.GROUP_INDENT, HudProductionVocab.DROP_LINE_HEIGHT)

## The slot the pointer means: `{level, place, y, same}` (`y` = where the line is drawn, global), or `{}` when the
## pointer is outside the list. Candidates are the boundaries between unit blocks, plus every empty group's pill.
func _target_at(point: Vector2, data: Dictionary = {}) -> Dictionary:
	var drag: Dictionary = data if not data.is_empty() else _data
	if drag.is_empty() or not get_global_rect().has_point(point):
		return {}
	var dragged: Variant = drag.get("block", null)
	var best: Dictionary = {}
	var best_gap := INF
	var heading := _heading_at(point.y)
	for level in HudWorkVocab.WORK_PRIORITY_LEVELS:
		var group: Dictionary = _groups.get(level, {})
		if group.is_empty() or (heading != "" and level != heading):
			continue
		var units: Array = group["units"]
		var source_position := -1
		for position in range(units.size()):
			if units[position]["block"] == dragged:
				source_position = position
		# On a heading the drop goes to the top of that group.
		for slot in range(1 if heading != "" else units.size() + 1):
			var y: float
			if units.is_empty():
				y = (group["pill"] as Control).get_global_rect().get_center().y
			elif slot < units.size():
				y = (units[slot]["block"] as Control).get_global_rect().position.y
			else:
				y = (units[slot - 1]["block"] as Control).get_global_rect().end.y
			var gap := absf(y - point.y)
			if gap < best_gap:
				best_gap = gap
				var place := slot - (1 if source_position >= 0 and slot > source_position else 0)
				best = {"level": level, "place": place, "y": y, "same": source_position >= 0 and place == source_position}
	return best

## The level whose heading the pointer's height is on, `""` off every heading.
func _heading_at(y: float) -> String:
	for level in _groups:
		var rect := (_groups[level]["head"] as Control).get_global_rect()
		if y >= rect.position.y and y < rect.end.y:
			return level
	return ""
