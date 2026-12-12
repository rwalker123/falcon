extends BattleCard
class_name OrderOfBattlePanel

## **THE ORDER OF BATTLE** (`docs/plan_battles.md`, "The panel"): the viewer's army as a chart on the
## left -- "one up, two down": a breadcrumb of the chain above, the focused unit's box, its children as
## boxes each listing up to `KID_CHILD_ROWS` of their own -- and on the right a header naming the SELECTED
## unit over Orders / Equipment / Leader tabs (`UnitDetailView`). It renders the model it is handed and
## holds no state: a click is an intent signal, and `OrderOfBattleController` answers with a new model.
##
## **SELECTED AND FOCUSED ARE TWO THINGS.** Focus is where the chart is centred; selection is whose
## orders the right side shows. A click selects, a double-click (or a box's `Open` button) re-focuses.

signal select_requested(unit_id: int)
signal focus_requested(unit_id: int)
signal tab_requested(tab: String)
## A portrait was pressed: select that unit and show its Leader tab.
signal leader_requested(unit_id: int)
signal command_requested(payload: Dictionary)
## The Home guard's militia call was picked, for that band.
signal militia_requested(band_id: int, call: String)
signal draft_toggled(open: bool)
signal draft_edited(warriors: int, draft_name: String)

var _model: Dictionary = {}
var _units: Array = []
var _by_id: Dictionary = {}

func _ready() -> void:
	configure("OrderOfBattlePanel", HudArmyVocab.PANEL_TITLE, HudArmyVocab.PANEL_WIDTH,
		HudArmyVocab.PANEL_PLACEMENT_X)

## `model`: `units`, `focus`, `selected`, `tab`, `item_names`, `draft_open`, `draft_warriors`, `draft_name`.
func render(model: Dictionary) -> void:
	_model = model
	_units = model.get("units", [])
	_by_id = ArmyTree.index(_units)
	var body := fresh_body()
	if _units.is_empty():
		body.add_child(_plain_label(HudArmyVocab.NO_ARMY_TEXT, HudStyle.INK_FAINT, HudArmyVocab.SMALL_FONT_SIZE))
		present()
		return
	var columns := HBoxContainer.new()
	columns.name = "OrderOfBattleColumns"
	columns.add_theme_constant_override("separation", HudArmyVocab.COLUMN_SEPARATION)
	columns.add_child(_build_chart(int(model.get("focus", HudArmyVocab.NO_UNIT))))
	columns.add_child(_build_right(int(model.get("selected", HudArmyVocab.NO_UNIT))))
	body.add_child(columns)
	present()

func _plain_label(text: String, ink: Color, font_size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	return label

# ---- the chart ---------------------------------------------------------------------------------------

func _build_chart(focus_id: int) -> Control:
	var column := VBoxContainer.new()
	column.name = "Chart"
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.custom_minimum_size = Vector2(HudArmyVocab.CHART_MIN_WIDTH, 0.0)
	column.add_theme_constant_override("separation", HudArmyVocab.CHART_SEPARATION)
	var focus: Dictionary = _by_id.get(focus_id, {})
	column.add_child(_build_breadcrumb(focus_id, focus))
	var focus_box := _build_box(focus, HudArmyVocab.FOCUS_BOX_WIDTH, true, false)
	focus_box.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	column.add_child(focus_box)
	var kids := ArmyTree.children_of(_units, focus_id)
	if kids.is_empty():
		var leaf := _plain_label(HudArmyVocab.LEAF_TEXT, HudStyle.INK_FAINT, HudArmyVocab.SMALL_FONT_SIZE)
		leaf.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		column.add_child(leaf)
		return column
	var flow := HFlowContainer.new()
	flow.name = "Children"
	flow.alignment = FlowContainer.ALIGNMENT_CENTER
	flow.add_theme_constant_override("h_separation", HudArmyVocab.KID_GAP)
	flow.add_theme_constant_override("v_separation", HudArmyVocab.KID_GAP)
	for kid in kids:
		flow.add_child(_build_box(kid, HudArmyVocab.KID_BOX_WIDTH, false, true))
	column.add_child(flow)
	return column

func _build_breadcrumb(focus_id: int, focus: Dictionary) -> Control:
	var flow := HFlowContainer.new()
	flow.name = "Breadcrumb"
	flow.add_theme_constant_override("h_separation", HudArmyVocab.ROW_SEPARATION)
	flow.add_child(_plain_label(HudArmyVocab.PANEL_TITLE, HudStyle.INK_FAINT, HudArmyVocab.SMALL_FONT_SIZE))
	for ancestor in ArmyTree.chain_above(_by_id, focus_id):
		var above: Dictionary = ancestor
		var above_id := int(above.get(HudArmyVocab.UNIT_ID_KEY, HudArmyVocab.NO_UNIT))
		var chip := Button.new()
		chip.name = "Crumb_%d" % above_id
		chip.text = "%s %s" % [ArmyTree.level_mark(int(above.get(HudArmyVocab.UNIT_LEVEL_KEY, 0))),
			String(above.get(HudArmyVocab.UNIT_NAME_KEY, ""))]
		chip.focus_mode = Control.FOCUS_NONE
		HudStyle.apply_button(chip, "ghost")
		HudWidgets.trim_button_padding(chip, HudWorkVocab.WORK_STEPPER_PADDING_V)
		chip.pressed.connect(func() -> void: focus_requested.emit(above_id))
		flow.add_child(chip)
		flow.add_child(_plain_label(HudArmyVocab.BREADCRUMB_SEPARATOR, HudStyle.INK_FAINT, HudArmyVocab.SMALL_FONT_SIZE))
	flow.add_child(_plain_label(String(focus.get(HudArmyVocab.UNIT_NAME_KEY, "")), HudStyle.INK,
		HudArmyVocab.SMALL_FONT_SIZE))
	return flow

func _box_style(highlight: Color, width: int) -> StyleBoxFlat:
	var style := HudStyle.card_stylebox()
	style.bg_color = HudStyle.GROUND_2
	style.border_color = highlight
	style.set_border_width_all(width)
	style.set_corner_radius_all(HudArmyVocab.BOX_CORNER_RADIUS)
	style.set_content_margin_all(HudArmyVocab.BOX_PADDING)
	return style

## One unit's box. `is_focus` is the chart's centre; a box that is the selected unit is lit. Clicking
## selects; double-clicking re-focuses.
func _build_box(unit: Dictionary, width: float, is_focus: bool, with_kids: bool) -> Control:
	var id := int(unit.get(HudArmyVocab.UNIT_ID_KEY, HudArmyVocab.NO_UNIT))
	var selected := id == int(_model.get("selected", HudArmyVocab.NO_UNIT))
	var box := PanelContainer.new()
	box.name = "Unit_%d" % id
	box.custom_minimum_size = Vector2(width, 0.0)
	var edge := HudStyle.SIGNAL if selected else (HudStyle.SIGNAL_DEEP if is_focus else HudStyle.LINE)
	box.add_theme_stylebox_override("panel",
		_box_style(edge, HudArmyVocab.BOX_BORDER_SELECTED if (selected or is_focus) else HudArmyVocab.BOX_BORDER))
	box.mouse_filter = Control.MOUSE_FILTER_STOP
	box.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			if event.double_click:
				focus_requested.emit(id)
			else:
				select_requested.emit(id))
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", HudArmyVocab.BOX_ROW_SEPARATION)
	box.add_child(column)

	var mark := _plain_label(ArmyTree.level_mark(int(unit.get(HudArmyVocab.UNIT_LEVEL_KEY, 0))),
		HudStyle.WARN, HudArmyVocab.MARK_FONT_SIZE)
	mark.name = "Mark"
	mark.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(mark)

	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var leader := _leader_text(unit)
	var disc := InitialsDisc.make(String(unit.get(HudArmyVocab.UNIT_LEADER_KEY, "")), HudArmyVocab.FOCUS_DISC_SIZE if is_focus else HudArmyVocab.CHIP_DISC_SIZE)
	disc.name = "Portrait"
	disc.pressed.connect(func() -> void: leader_requested.emit(id))
	head.add_child(disc)
	var text := VBoxContainer.new()
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var name_label := _plain_label(String(unit.get(HudArmyVocab.UNIT_NAME_KEY, "")), HudStyle.INK,
		HudArmyVocab.NAME_FONT_SIZE)
	name_label.name = "UnitName"
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text.add_child(name_label)
	var sub := _plain_label("%s · %s" % [String(unit.get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, "")), leader],
		HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	sub.clip_text = true
	sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text.add_child(sub)
	head.add_child(text)
	column.add_child(head)

	var warriors := _plain_label(ArmyTree.warriors_text(int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))),
		HudStyle.INK, HudArmyVocab.SMALL_FONT_SIZE)
	warriors.name = "Warriors"
	warriors.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(warriors)
	var orders := _plain_label(_orders_text(unit), HudStyle.INK_DIM if bool(unit.get(HudArmyVocab.UNIT_OWN_ORDERS_KEY,
		false)) else HudStyle.WARN, HudArmyVocab.SMALL_FONT_SIZE)
	orders.name = "OrdersLine"
	orders.clip_text = true
	orders.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	orders.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(orders)
	if HudArmyVocab.is_away(unit):
		column.add_child(_build_status_tag(unit))
	var troops := TroopStatusBar.build(unit)
	if troops != null:
		column.add_child(troops)
	var readout := UnitBattleReadout.build(unit)
	if readout != null:
		column.add_child(readout)

	if with_kids:
		var grandkids := ArmyTree.children_of(_units, id)
		for index in mini(grandkids.size(), HudArmyVocab.KID_CHILD_ROWS):
			column.add_child(_build_sub_row(grandkids[index]))
		if grandkids.size() > HudArmyVocab.KID_CHILD_ROWS:
			column.add_child(_plain_label(HudArmyVocab.MORE_FORMAT % (grandkids.size() - HudArmyVocab.KID_CHILD_ROWS),
				HudStyle.INK_FAINT, HudArmyVocab.SMALL_FONT_SIZE))
		if not grandkids.is_empty():
			var open := Button.new()
			open.name = "Open"
			open.text = HudArmyVocab.OPEN_TEXT
			open.tooltip_text = HudArmyVocab.OPEN_TOOLTIP
			open.focus_mode = Control.FOCUS_NONE
			HudStyle.apply_button(open, "ghost")
			HudWidgets.trim_button_padding(open, HudWorkVocab.WORK_STEPPER_PADDING_V)
			open.size_flags_horizontal = Control.SIZE_SHRINK_END
			open.pressed.connect(func() -> void: focus_requested.emit(id))
			column.add_child(open)
	return box

## An away unit's tag on its chart box: `Marching · supplied` / `Arrived · out of supply` (amber when out).
func _build_status_tag(unit: Dictionary) -> Label:
	var supplied := bool(unit.get(HudArmyVocab.UNIT_IN_SUPPLY_KEY, false))
	var tag := _plain_label(HudArmyVocab.TAG_FORMAT % [HudArmyVocab.status_tag(unit),
		HudArmyVocab.SUPPLY_TAG_IN if supplied else HudArmyVocab.SUPPLY_TAG_OUT],
		HudStyle.INK_DIM if supplied else HudStyle.WARN, HudArmyVocab.SMALL_FONT_SIZE)
	tag.name = "StatusTag"
	tag.tooltip_text = HudArmyVocab.status_line(unit)
	tag.clip_text = true
	tag.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	tag.mouse_filter = Control.MOUSE_FILTER_PASS
	return tag

func _orders_text(unit: Dictionary) -> String:
	if bool(unit.get(HudArmyVocab.UNIT_OWN_ORDERS_KEY, false)):
		return HudArmyVocab.OWN_ORDERS_TEXT
	var from: Dictionary = _by_id.get(int(unit.get(HudArmyVocab.UNIT_ORDERS_FROM_KEY, 0)), {})
	return HudArmyVocab.FOLLOWS_FORMAT % String(from.get(HudArmyVocab.UNIT_NAME_KEY, ""))

## A child's own child: level mark, name, warriors. Pressing it selects that unit.
func _build_sub_row(unit: Dictionary) -> Control:
	var id := int(unit.get(HudArmyVocab.UNIT_ID_KEY, HudArmyVocab.NO_UNIT))
	var row := Button.new()
	row.name = "Sub_%d" % id
	row.alignment = HORIZONTAL_ALIGNMENT_LEFT
	row.focus_mode = Control.FOCUS_NONE
	row.clip_text = true
	row.text = "%s  %s · %d" % [ArmyTree.level_mark(int(unit.get(HudArmyVocab.UNIT_LEVEL_KEY, 0))),
		String(unit.get(HudArmyVocab.UNIT_NAME_KEY, "")), int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))]
	row.add_theme_font_size_override("font_size", HudArmyVocab.SMALL_FONT_SIZE)
	HudStyle.apply_link_button(row, HudStyle.INK)
	row.pressed.connect(func() -> void: select_requested.emit(id))
	return row

# ---- the right half ------------------------------------------------------------------------------------

func _build_right(selected_id: int) -> Control:
	var column := VBoxContainer.new()
	column.name = "Detail"
	column.custom_minimum_size = Vector2(HudArmyVocab.DETAIL_WIDTH, 0.0)
	column.add_theme_constant_override("separation", HudArmyVocab.SECTION_SEPARATION)
	var unit: Dictionary = _by_id.get(selected_id, {})
	column.add_child(_build_header(unit, selected_id))
	var tab := String(_model.get("tab", HudArmyVocab.TAB_ORDERS))
	column.add_child(_build_tabs(tab))
	var view := UnitDetailView.new()
	view.build({
		"units": _units, "unit": unit, "tab": tab,
		"item_names": _model.get("item_names", {}),
		"bands": _model.get("bands", {}),
		"sighted": _model.get("sighted", []),
		"march_targets": _model.get("march_targets", []),
		"draft_open": _model.get("draft_open", false),
		"draft_warriors": _model.get("draft_warriors", 1),
		"draft_name": _model.get("draft_name", ""),
	})
	view.command_requested.connect(func(payload: Dictionary) -> void: command_requested.emit(payload))
	view.militia_requested.connect(func(band_id: int, call: String) -> void: militia_requested.emit(band_id, call))
	view.draft_toggled.connect(func(open: bool) -> void: draft_toggled.emit(open))
	view.draft_edited.connect(func(warriors: int, draft_name: String) -> void: draft_edited.emit(warriors, draft_name))
	column.add_child(view)
	return column

## The leader's name, or `No leader` for a unit that has none (the wire's empty name).
func _leader_text(unit: Dictionary) -> String:
	var leader := String(unit.get(HudArmyVocab.UNIT_LEADER_KEY, "")).strip_edges()
	return leader if leader != "" else HudArmyVocab.NO_LEADER_TEXT

## The selected unit named in full, so the tabs below are never read as another unit's.
func _build_header(unit: Dictionary, id: int) -> Control:
	var row := HBoxContainer.new()
	row.name = "DetailHeader"
	row.add_theme_constant_override("separation", HudArmyVocab.COLUMN_SEPARATION)
	var leader := _leader_text(unit)
	var disc := InitialsDisc.make(String(unit.get(HudArmyVocab.UNIT_LEADER_KEY, "")), HudArmyVocab.HEADER_DISC_SIZE)
	disc.name = "HeaderPortrait"
	disc.pressed.connect(func() -> void: tab_requested.emit(HudArmyVocab.TAB_LEADER))
	row.add_child(disc)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var title := HBoxContainer.new()
	title.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	title.add_child(_plain_label(ArmyTree.level_mark(int(unit.get(HudArmyVocab.UNIT_LEVEL_KEY, 0))),
		HudStyle.WARN, HudArmyVocab.MARK_FONT_SIZE))
	var name_label := _plain_label(String(unit.get(HudArmyVocab.UNIT_NAME_KEY, "")), HudStyle.INK,
		HudArmyVocab.HEADER_NAME_FONT_SIZE)
	name_label.name = "HeaderName"
	title.add_child(name_label)
	col.add_child(title)
	col.add_child(_plain_label(HudArmyVocab.HEADER_SUBLINE_FORMAT % [
		String(unit.get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, "")), leader,
		ArmyTree.warriors_text(int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)))],
		HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE))
	var header_readout := UnitBattleReadout.build(unit)
	if header_readout != null:
		col.add_child(header_readout)
	row.add_child(col)
	return row

func _build_tabs(current: String) -> Control:
	var row := HBoxContainer.new()
	row.name = "UnitTabs"
	row.add_theme_constant_override("separation", HudArmyVocab.TAB_SEPARATION)
	for tab in HudArmyVocab.TABS:
		var which: String = tab
		var button := Button.new()
		button.name = "Tab_" + which
		button.text = String(HudArmyVocab.TAB_LABELS[which])
		button.focus_mode = Control.FOCUS_NONE
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		HudStyle.apply_button(button, "primary" if which == current else "ghost")
		button.pressed.connect(func() -> void: tab_requested.emit(which))
		row.add_child(button)
	return row
