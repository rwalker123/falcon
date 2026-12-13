extends VBoxContainer
class_name OrderOfBattlePanel

## **THE ORDER OF BATTLE** (`docs/plan_battles.md`, "The panel"), the content of the FACTION PAGE's army zone
## (`BandCityPanel.ZONE_ARMY`): the viewer's army as a chart -- "one up, two down": a breadcrumb of the chain
## above, the focused unit's box, its children as boxes each listing up to `KID_CHILD_ROWS` of their own --
## and under it a header naming the SELECTED unit over Orders / Equipment / Leader tabs (`UnitDetailView`).
## The zone is ONE column (a flank in the wide shell, the whole strip in the narrow one), so the chart and the
## detail STACK. It renders the model it is handed and holds no state: a click is an intent signal, and
## `OrderOfBattleController` answers with a new model.
##
## **SELECTED AND FOCUSED ARE TWO THINGS.** Focus is where the chart is centred; selection is whose
## orders the right side shows. A click selects, a double-click (or a box's `Open` button) re-focuses.

## (The panel is a zone, not a floating card: there is no close button and no `closed` signal.)
signal select_requested(unit_id: int)
signal focus_requested(unit_id: int)
signal tab_requested(tab: String)
## A portrait was pressed: select that unit and show its Leader tab.
signal leader_requested(unit_id: int)
signal command_requested(payload: Dictionary)
## Overview / Detail toggle.
signal view_requested(view: String)
## The people's box's two buttons, and the chooser they open.
signal march_requested
signal recall_requested
signal chooser_toggled(ids: Array, on: bool)
signal chooser_pick_requested
signal chooser_food_edited(text: String)
signal chooser_confirmed
signal chooser_cancelled

var _model: Dictionary = {}
var _units: Array = []
var _by_id: Dictionary = {}

func _ready() -> void:
	name = HudArmyVocab.ZONE_CONTENT_NAME
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", HudArmyVocab.SECTION_SEPARATION)

## True while the panel is in the tree (the faction page owns it; freeing the zone frees it).
func is_open() -> bool:
	return is_inside_tree() and not is_queued_for_deletion()

func fresh_body() -> VBoxContainer:
	HudWidgets.clear_children(self)
	return self

## `model`: `units`, `focus`, `selected`, `tab`, `view`, `item_names`, `bands`, `learning`, `chooser` (`{}` when shut),
## `sighted`.
func render(model: Dictionary) -> void:
	_model = model
	_units = model.get("units", [])
	_by_id = ArmyTree.index(_units)
	var body := fresh_body()
	body.add_child(_plain_label(HudArmyVocab.PANEL_TITLE, HudStyle.INK_FAINT, HudArmyVocab.SMALL_FONT_SIZE))
	if _units.is_empty():
		var empty := _plain_label(HudArmyVocab.NO_ARMY_TEXT, HudStyle.INK_FAINT, HudArmyVocab.SMALL_FONT_SIZE)
		empty.name = "NoArmy"
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.add_child(empty)
		return
	body.add_child(_build_view_toggle(String(model.get("view", HudArmyVocab.VIEW_DETAIL))))
	if String(model.get("view", HudArmyVocab.VIEW_DETAIL)) == HudArmyVocab.VIEW_OVERVIEW:
		body.add_child(_build_overview(int(model.get("selected", HudArmyVocab.NO_UNIT))))
		return
	# The selected unit's pane comes FIRST and the chart (the way to pick another unit) under it: in a short zone the
	# pane is what the player is acting on, and an open chooser REPLACES the chart so it is never below the fold.
	body.add_child(_build_right(int(model.get("selected", HudArmyVocab.NO_UNIT))))
	if Dictionary(model.get("chooser", {})).is_empty():
		body.add_child(_build_chart(int(model.get("focus", HudArmyVocab.NO_UNIT))))

## `Overview | Detail`, the lit one primary.
func _build_view_toggle(current: String) -> Control:
	var row := HBoxContainer.new()
	row.name = "ViewToggle"
	row.add_theme_constant_override("separation", HudArmyVocab.VIEW_ROW_SEPARATION)
	for view in HudArmyVocab.VIEWS:
		var which: String = view
		var button := Button.new()
		button.name = "View_" + which
		button.text = String(HudArmyVocab.VIEW_LABELS[which])
		button.focus_mode = Control.FOCUS_NONE
		HudStyle.apply_button(button, "primary" if which == current else "ghost")
		button.pressed.connect(func() -> void: view_requested.emit(which))
		row.add_child(button)
	return row

## The whole tree as small boxes. The zone scrolls as a whole, so the chart does not nest a scroll of its own.
func _build_overview(selected_id: int) -> Control:
	var chart := OrderOfBattleOverview.new()
	chart.name = "OverviewChart"
	chart.build(_units, selected_id)
	chart.unit_pressed.connect(func(id: int) -> void: select_requested.emit(id))
	return chart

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
	var chain := ArmyTree.chain_above(_by_id, focus_id)
	if chain.is_empty():
		return flow
	for ancestor in chain:
		var above: Dictionary = ancestor
		var above_id := int(above.get(HudArmyVocab.UNIT_ID_KEY, HudArmyVocab.NO_UNIT))
		var chip := Button.new()
		chip.name = "Crumb_%d" % above_id
		chip.text = String(above.get(HudArmyVocab.UNIT_NAME_KEY, ""))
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
			select_requested.emit(id))
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", HudArmyVocab.BOX_ROW_SEPARATION)
	box.add_child(column)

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
	var sub := _plain_label(_subline(unit, leader), HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	sub.name = "UnitSub"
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
	if ArmyTree.is_root(unit):
		var all_home := _plain_label(ArmyTree.root_status(_units, ArmyTree.squad_word(_units, "Squad")),
			HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
		all_home.name = "RootStatus"
		all_home.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.add_child(all_home)
	elif ArmyTree.holds_soldiers(unit):
		if HudArmyVocab.is_away(unit):
			column.add_child(_build_status_tag(unit))
		else:
			var home := _plain_label(HudArmyVocab.AT_HOME_TEXT, HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
			home.name = "AtHome"
			home.mouse_filter = Control.MOUSE_FILTER_IGNORE
			column.add_child(home)
	var troops := TroopStatusBar.build(unit)
	if troops != null:
		column.add_child(troops)
	var readout := UnitBattleReadout.build(unit)
	if readout != null:
		column.add_child(readout)

	if with_kids:
		var grandkids := ArmyTree.children_of(_units, id) if not ArmyTree.holds_soldiers(unit) else []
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

## A box's second line: `Guard · Company · No leader` on an army, `Platoon · No leader` below it, `` on the people's box.
func _subline(unit: Dictionary, leader: String) -> String:
	if ArmyTree.is_root(unit):
		return ""
	var size_leader := HudArmyVocab.SUBLINE_FORMAT % [String(unit.get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, "")), leader]
	if ArmyTree.kind_of(unit) == HudArmyVocab.KIND_GUARD:
		return HudArmyVocab.SUBLINE_FORMAT % [HudArmyVocab.KIND_WORD_GUARD, size_leader]
	return size_leader

## A child's own child: level mark, name, warriors. Pressing it selects that unit.
func _build_sub_row(unit: Dictionary) -> Control:
	var id := int(unit.get(HudArmyVocab.UNIT_ID_KEY, HudArmyVocab.NO_UNIT))
	var row := Button.new()
	row.name = "Sub_%d" % id
	row.alignment = HORIZONTAL_ALIGNMENT_LEFT
	row.focus_mode = Control.FOCUS_NONE
	row.clip_text = true
	row.text = "%s · %d" % [String(unit.get(HudArmyVocab.UNIT_NAME_KEY, "")), int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))]
	row.add_theme_font_size_override("font_size", HudArmyVocab.SMALL_FONT_SIZE)
	HudStyle.apply_link_button(row, HudStyle.INK)
	row.pressed.connect(func() -> void: select_requested.emit(id))
	return row

# ---- the right half ------------------------------------------------------------------------------------

func _build_right(selected_id: int) -> Control:
	var column := VBoxContainer.new()
	column.name = "Detail"
	column.add_theme_constant_override("separation", HudArmyVocab.SECTION_SEPARATION)
	var chooser: Dictionary = _model.get("chooser", {})
	if not chooser.is_empty():
		var chooser_model := chooser.duplicate()
		column.add_child(OrderOfBattleRoot.build_chooser(_units, chooser_model,
			func(ids: Array, on: bool) -> void: chooser_toggled.emit(ids, on),
			func() -> void: chooser_pick_requested.emit(),
			func(text: String) -> void: chooser_food_edited.emit(text),
			func() -> void: chooser_confirmed.emit(),
			func() -> void: chooser_cancelled.emit()))
		return column
	var unit: Dictionary = _by_id.get(selected_id, {})
	if ArmyTree.is_root(unit):
		column.add_child(OrderOfBattleRoot.build_pane(_units, unit,
			func() -> void: march_requested.emit(), func() -> void: recall_requested.emit(),
			_model.get("learning", {})))
		return column
	column.add_child(_build_header(unit, selected_id))
	var tab := String(_model.get("tab", HudArmyVocab.TAB_ORDERS))
	column.add_child(_build_tabs(tab))
	var view := UnitDetailView.new()
	view.build({
		"units": _units, "unit": unit, "tab": tab,
		"item_names": _model.get("item_names", {}),
		"bands": _model.get("bands", {}),
		"learning": _model.get("learning", {}),
	})
	view.command_requested.connect(func(payload: Dictionary) -> void: command_requested.emit(payload))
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
	var name_label := _plain_label(String(unit.get(HudArmyVocab.UNIT_NAME_KEY, "")), HudStyle.INK,
		HudArmyVocab.HEADER_NAME_FONT_SIZE)
	name_label.name = "HeaderName"
	title.add_child(name_label)
	col.add_child(title)
	var header_sub := _plain_label(HudArmyVocab.HEADER_SUBLINE_FORMAT % [_subline(unit, leader), "",
		ArmyTree.warriors_text(int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)))], HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	header_sub.name = "HeaderSub"
	header_sub.text = "%s · %s" % [_subline(unit, leader),
		ArmyTree.warriors_text(int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)))]
	col.add_child(header_sub)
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
