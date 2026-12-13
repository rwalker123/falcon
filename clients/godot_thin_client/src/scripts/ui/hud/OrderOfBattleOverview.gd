class_name OrderOfBattleOverview
extends Control

## **THE ORDER OF BATTLE'S OVERVIEW** (`docs/plan_battles.md`, "Governments raise soldiers"): the whole tree as small
## labelled boxes joined like an org chart -- the people's box on top, its armies under it, every unit under them -- so
## a player sees all of it at once. The open box is outlined and a marching Squad is filled blue. Pressing a box emits
## `unit_pressed`; the panel answers by switching to Detail at that unit. Hovering a box names it, its size and its soldiers.
## It draws the model it is handed and holds no state beyond it.

signal unit_pressed(unit_id: int)

var _lines: Array = []
# The box width, the root's width and the gap between siblings for THIS layout; scaled down to fit `avail_w`.
var _box_w := HudArmyVocab.OVERVIEW_BOX_WIDTH
var _root_w := HudArmyVocab.OVERVIEW_ROOT_WIDTH
var _gap := HudArmyVocab.OVERVIEW_H_GAP
var _font := HudArmyVocab.OVERVIEW_FONT_SIZE

## Lays out `units` (the flat `army` list) and builds a box per unit. `selected` is the open unit, `avail_w` the width
## the zone gives the chart. **The whole tree always fits that width**: the org chart is scaled down (boxes, gaps and
## type) while its boxes stay at least `OVERVIEW_MIN_BOX_WIDTH` wide; a tree too broad for that is drawn as an
## indented outline instead (one box per row, children indented under their parent), which only grows downward.
func build(units: Array, selected: int, avail_w: float = HudArmyVocab.OVERVIEW_FIT_WIDTH) -> void:
	name = "OrderOfBattleOverview"
	for child in get_children():
		child.queue_free()
	_lines = []
	var root_id := ArmyTree.root_id(units)
	if root_id == HudArmyVocab.NO_UNIT:
		return
	var by_id := ArmyTree.index(units)
	var natural := _chart(units, by_id, root_id, selected, 1.0, false)
	if natural <= avail_w:
		_chart(units, by_id, root_id, selected, 1.0, true)
	else:
		var scale := avail_w / natural
		if HudArmyVocab.OVERVIEW_BOX_WIDTH * scale >= HudArmyVocab.OVERVIEW_MIN_BOX_WIDTH \
				and _chart(units, by_id, root_id, selected, scale, false) <= avail_w:
			_chart(units, by_id, root_id, selected, scale, true)
		else:
			_outline(units, by_id, root_id, selected, avail_w)
	queue_redraw()

## The org chart at `scale`; returns its width and, when `emit`, builds the boxes and lines.
func _chart(units: Array, by_id: Dictionary, root_id: int, selected: int, scale: float, emit: bool) -> float:
	_box_w = HudArmyVocab.OVERVIEW_BOX_WIDTH * scale
	_gap = HudArmyVocab.OVERVIEW_H_GAP * scale
	_root_w = maxf(HudArmyVocab.OVERVIEW_ROOT_WIDTH * scale, _box_w)
	_font = maxi(HudArmyVocab.OVERVIEW_FONT_MIN, roundi(HudArmyVocab.OVERVIEW_FONT_SIZE * scale))
	var positions: Dictionary = {}
	var cursor := [0]
	var depth_max := [0]
	_place(units, by_id, root_id, 0, positions, cursor, depth_max)
	var min_x := INF
	var max_x := 0.0
	for id in positions:
		var half := (_root_w if int(id) == root_id else _box_w) * 0.5
		min_x = minf(min_x, float(positions[id]["cx"]) - half)
		max_x = maxf(max_x, float(positions[id]["cx"]) + half)
	if not emit:
		return max_x - min_x
	_lines = []
	var shift := -min_x
	for id in positions:
		var unit: Dictionary = by_id[id]
		var width := _root_w if int(id) == root_id else _box_w
		var cx: float = float(positions[id]["cx"]) + shift
		var top: float = float(positions[id]["y"])
		add_child(_box(unit, Rect2(cx - width * 0.5, top, width, HudArmyVocab.OVERVIEW_BOX_HEIGHT), int(id) == selected))
		var kids := _kids(units, unit)
		if kids.is_empty():
			continue
		var bottom := top + HudArmyVocab.OVERVIEW_BOX_HEIGHT
		var mid := bottom + HudArmyVocab.OVERVIEW_V_GAP * 0.5
		_lines.append([Vector2(cx, bottom), Vector2(cx, mid)])
		var first_x: float = float(positions[ArmyTree.id_of(kids[0])]["cx"]) + shift
		var last_x: float = float(positions[ArmyTree.id_of(kids[kids.size() - 1])]["cx"]) + shift
		if kids.size() > 1:
			_lines.append([Vector2(first_x, mid), Vector2(last_x, mid)])
		for kid in kids:
			var kx: float = float(positions[ArmyTree.id_of(kid)]["cx"]) + shift
			_lines.append([Vector2(kx, mid), Vector2(kx, mid + HudArmyVocab.OVERVIEW_V_GAP * 0.5)])
	custom_minimum_size = Vector2(max_x - min_x,
		float(depth_max[0] + 1) * (HudArmyVocab.OVERVIEW_BOX_HEIGHT + HudArmyVocab.OVERVIEW_V_GAP) - HudArmyVocab.OVERVIEW_V_GAP)
	return max_x - min_x

## The fallback for a tree too broad to scale: an indented outline, one box per row, so the chart is exactly
## `avail_w` wide and grows only downward.
func _outline(units: Array, by_id: Dictionary, root_id: int, selected: int, avail_w: float) -> void:
	_font = HudArmyVocab.OVERVIEW_FONT_SIZE
	var row := [0]
	var row_h := HudArmyVocab.OVERVIEW_BOX_HEIGHT + HudArmyVocab.OVERVIEW_OUTLINE_ROW_GAP
	_outline_node(units, by_id, root_id, selected, avail_w, 0, row, -1.0, row_h)
	custom_minimum_size = Vector2(avail_w, float(row[0]) * row_h - HudArmyVocab.OVERVIEW_OUTLINE_ROW_GAP)

func _outline_node(units: Array, by_id: Dictionary, id: int, selected: int, avail_w: float, depth: int,
		row: Array, parent_rail_x: float, row_h: float) -> void:
	var x := float(depth) * HudArmyVocab.OVERVIEW_OUTLINE_INDENT
	var y := float(row[0]) * row_h
	row[0] += 1
	var unit: Dictionary = by_id[id]
	add_child(_box(unit, Rect2(x, y, avail_w - x, HudArmyVocab.OVERVIEW_BOX_HEIGHT), id == selected, true))
	var mid_y := y + HudArmyVocab.OVERVIEW_BOX_HEIGHT * 0.5
	if parent_rail_x >= 0.0:
		_lines.append([Vector2(parent_rail_x, mid_y), Vector2(x, mid_y)])
	var rail_x := x + HudArmyVocab.OVERVIEW_OUTLINE_INDENT * 0.5
	var last_child_y := y
	for kid in _kids(units, unit):
		last_child_y = float(row[0]) * row_h + HudArmyVocab.OVERVIEW_BOX_HEIGHT * 0.5
		_outline_node(units, by_id, ArmyTree.id_of(kid), selected, avail_w, depth + 1, row, rail_x, row_h)
	if last_child_y > y:
		_lines.append([Vector2(rail_x, y + HudArmyVocab.OVERVIEW_BOX_HEIGHT), Vector2(rail_x, last_child_y)])

## The tree's children of `unit` for the chart: war parties are not drawn.
func _kids(units: Array, unit: Dictionary) -> Array:
	return ArmyTree.children_of(units, ArmyTree.id_of(unit))

func _place(units: Array, by_id: Dictionary, id: int, depth: int, positions: Dictionary, cursor: Array,
		depth_max: Array) -> void:
	depth_max[0] = maxi(depth_max[0], depth)
	var kids := _kids(units, by_id[id])
	for kid in kids:
		_place(units, by_id, ArmyTree.id_of(kid), depth + 1, positions, cursor, depth_max)
	var slot := _box_w + _gap
	var cx: float
	if kids.is_empty():
		cx = float(cursor[0]) * slot + _box_w * 0.5
		cursor[0] += 1
	else:
		cx = (float(positions[ArmyTree.id_of(kids[0])]["cx"]) + float(positions[ArmyTree.id_of(kids[kids.size() - 1])]["cx"])) * 0.5
	positions[id] = {"cx": cx, "y": float(depth) * (HudArmyVocab.OVERVIEW_BOX_HEIGHT + HudArmyVocab.OVERVIEW_V_GAP)}

## The label a box carries: the people's name, `Guard · Co` on an army, and the size's short form below it.
static func label_of(unit: Dictionary) -> String:
	if ArmyTree.is_root(unit):
		return String(unit.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	var short := ArmyTree.abbreviation(String(unit.get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, "")))
	if int(unit.get(HudArmyVocab.UNIT_PARENT_KEY, 0)) != HudArmyVocab.NO_UNIT and ArmyTree.kind_of(unit) == HudArmyVocab.KIND_GUARD:
		return HudArmyVocab.OVERVIEW_GUARD_FORMAT % short
	return short

## An outline row has the room for the unit's own name beside its size.
static func _outline_label(unit: Dictionary) -> String:
	if ArmyTree.is_root(unit):
		return String(unit.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	return HudArmyVocab.OVERVIEW_OUTLINE_FORMAT % [label_of(unit), String(unit.get(HudArmyVocab.UNIT_NAME_KEY, ""))]

static func tip_of(unit: Dictionary) -> String:
	if ArmyTree.is_root(unit):
		return HudArmyVocab.OVERVIEW_ROOT_TIP_FORMAT % String(unit.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	return HudArmyVocab.OVERVIEW_TIP_FORMAT % [String(unit.get(HudArmyVocab.UNIT_NAME_KEY, "")),
		String(unit.get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, "")),
		ArmyTree.warriors_text(int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)))]

func _box(unit: Dictionary, rect: Rect2, is_open: bool, outline: bool = false) -> Button:
	var id := ArmyTree.id_of(unit)
	var marching := ArmyTree.holds_soldiers(unit) and HudArmyVocab.is_away(unit)
	var button := Button.new()
	button.name = "OverviewBox_%d" % id
	button.text = label_of(unit) if not outline else _outline_label(unit)
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT if outline else HORIZONTAL_ALIGNMENT_CENTER
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	button.tooltip_text = tip_of(unit)
	button.position = rect.position
	button.size = rect.size
	button.custom_minimum_size = rect.size
	button.focus_mode = Control.FOCUS_NONE
	button.clip_text = true
	button.add_theme_font_size_override("font_size", _font)
	var style := HudStyle.card_stylebox()
	style.bg_color = HudArmyVocab.OVERVIEW_MARCHING_FILL if marching else (HudStyle.SIGNAL_WASH if is_open else HudStyle.GROUND_2)
	style.border_color = HudStyle.SIGNAL if is_open else HudStyle.LINE
	style.set_border_width_all(HudArmyVocab.BOX_BORDER_SELECTED if is_open else HudArmyVocab.BOX_BORDER)
	style.set_corner_radius_all(HudArmyVocab.BOX_CORNER_RADIUS)
	style.set_content_margin_all(0)
	if outline:
		style.content_margin_left = HudArmyVocab.OVERVIEW_OUTLINE_PAD
	for state in ["normal", "hover", "pressed", "focus"]:
		button.add_theme_stylebox_override(state, style)
	var ink: Color = HudArmyVocab.OVERVIEW_MARCHING_INK if marching else HudStyle.INK
	for key in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		button.add_theme_color_override(key, ink)
	button.pressed.connect(func() -> void: unit_pressed.emit(id))
	return button

func _draw() -> void:
	for line in _lines:
		draw_line(line[0], line[1], HudStyle.LINE, HudArmyVocab.OVERVIEW_LINE_WIDTH)
