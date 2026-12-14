class_name UnitDetailView
extends VBoxContainer

## **THE ORDERS AND EQUIPMENT TABS OF THE FULL VIEW'S DETAIL COLUMN** -- one unit's tab body, built fresh for a unit by
## `build`. It holds no state of its own, only the model it was handed, and every control emits an INTENT
## (`command_requested` carrying a `HudArmyVocab.VERB_*` payload) that `OrderOfBattleController` stamps with the
## faction and relays. Each control sends ONLY the setting it changed, and the unit reads it back off the next snapshot.
## The header, soldiers row, tabs, rename / move / disband and the leader card are `ArmyDetailColumn`'s.
##
## **Soldiers belong to Squads.** A Squad (or a guard still at Squad size) holds soldiers: its equipment request is
## editable. Every bigger unit is a container and shows the totals below it. March and Recall are NOT here: they sit in
## the full view's top bar.

signal command_requested(payload: Dictionary)

var _units: Array = []
var _by_id: Dictionary = {}
var _unit: Dictionary = {}
var _item_names: Dictionary = {}

## `model`: `units`, `unit` (the selected one), `tab`, `item_names`.
func build(model: Dictionary) -> void:
	_units = model.get("units", [])
	_by_id = ArmyTree.index(_units)
	_unit = model.get("unit", {})
	_item_names = model.get("item_names", {})
	name = "UnitDetail"
	add_theme_constant_override("separation", HudArmyVocab.SECTION_SEPARATION)
	if String(model.get("tab", HudArmyVocab.TAB_ORDERS)) == HudArmyVocab.TAB_EQUIPMENT:
		_build_equipment()
	else:
		_build_orders()

func _id() -> int:
	return int(_unit.get(HudArmyVocab.UNIT_ID_KEY, HudArmyVocab.NO_UNIT))

func _away() -> bool:
	return HudArmyVocab.is_away(_unit)

func _holds_soldiers() -> bool:
	return ArmyTree.holds_soldiers(_unit)

func _label(text: String, ink: Color, font_size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	return label

func _hint(text: String) -> Label:
	var label := _label(text, HudStyle.INK_FAINT, HudArmyVocab.SMALL_FONT_SIZE)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(HudArmyVocab.DETAIL_WIDTH - HudArmyVocab.ROW_KEY_WIDTH, 0.0)
	return label

func _key(text: String) -> Label:
	var key := _label(text, HudStyle.INK_DIM, HudBattleVocab.CARD_ROW_FONT_SIZE)
	key.custom_minimum_size = Vector2(HudArmyVocab.ROW_KEY_WIDTH, 0.0)
	return key

func _row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	return row

## A row of choices that WRAPS under its key when the zone is narrow, so no button is cut off at the edge.
func _flow_row() -> HFlowContainer:
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", HudArmyVocab.ROW_SEPARATION)
	row.add_theme_constant_override("v_separation", HudArmyVocab.ROW_SEPARATION)
	return row

func _button(text: String, variant: String, on_press: Callable, tip: String = "") -> Button:
	var button := Button.new()
	button.text = text
	button.tooltip_text = tip
	button.focus_mode = Control.FOCUS_NONE
	HudStyle.apply_button(button, variant)
	HudWidgets.trim_button_padding(button, HudWorkVocab.WORK_STEPPER_PADDING_V)
	button.pressed.connect(on_press)
	return button

func _send(verb: String, fields: Dictionary) -> void:
	var payload := fields.duplicate()
	payload[HudArmyVocab.VERB_KEY] = verb
	command_requested.emit(payload)

func _orders(fields: Dictionary) -> void:
	var payload := fields.duplicate()
	payload[HudArmyVocab.PAYLOAD_UNIT] = _id()
	_send(HudArmyVocab.VERB_ORDERS, payload)

# ---- Orders ----------------------------------------------------------------------------------------

func _build_orders() -> void:
	if _away():
		_build_away_block()
	var parent_id := int(_unit.get(HudArmyVocab.UNIT_PARENT_KEY, HudArmyVocab.NO_UNIT))
	var own := bool(_unit.get(HudArmyVocab.UNIT_OWN_ORDERS_KEY, false))
	var source_line := HudArmyVocab.ORDERS_OWN_LINE
	if not own:
		var from: Dictionary = _by_id.get(int(_unit.get(HudArmyVocab.UNIT_ORDERS_FROM_KEY, 0)), {})
		source_line = HudArmyVocab.ORDERS_FOLLOWS_FORMAT % String(from.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	# Following a leader is the normal case, not a warning: both read in plain dim ink.
	var source := _label(source_line, HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	source.name = "OrdersSource"
	add_child(source)

	var share := clampf(float(_unit.get(HudArmyVocab.UNIT_DEFENCE_KEY, 0.0)), 0.0, 1.0)
	var stance := _row()
	stance.name = "StanceRow"
	stance.add_child(_key(HudArmyVocab.ORDERS_STANCE_KEY))
	var slider := HSlider.new()
	slider.name = "StanceSlider"
	slider.min_value = 0.0
	slider.max_value = 1.0
	slider.step = 1.0 / HudArmyVocab.DEFENCE_PERCENT_SCALE
	slider.set_value_no_signal(share)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.tooltip_text = HudArmyVocab.ORDERS_STANCE_TOOLTIP
	HudStyle.apply_slider(slider)
	stance.add_child(slider)
	var readout := _label(HudArmyVocab.ORDERS_STANCE_FORMAT % roundi(share * HudArmyVocab.DEFENCE_PERCENT_SCALE),
		HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	readout.custom_minimum_size = Vector2(HudArmyVocab.STANCE_LABEL_WIDTH, 0.0)
	stance.add_child(readout)
	slider.value_changed.connect(func(v: float) -> void:
		readout.text = HudArmyVocab.ORDERS_STANCE_FORMAT % roundi(v * HudArmyVocab.DEFENCE_PERCENT_SCALE))
	# Sent on release, not per drag tick: one command per decision.
	slider.drag_ended.connect(func(changed: bool) -> void:
		if changed:
			_orders({HudArmyVocab.PAYLOAD_DEFENCE: slider.value}))
	add_child(stance)

	var front_now := String(_unit.get(HudArmyVocab.UNIT_FRONT_KEY, HudBattleVocab.FRONT_STRIKE_HARD))
	var front := _flow_row()
	front.name = "FrontRow"
	front.add_child(_key(HudArmyVocab.ORDERS_FRONT_KEY))
	for choice in HudBattleVocab.FRONTS:
		var picked: String = choice
		var button := _button(String(HudBattleVocab.FRONT_LABELS[picked]),
			"primary" if picked == front_now else "ghost",
			func() -> void: _orders({HudArmyVocab.PAYLOAD_FRONT: picked}),
			String(HudBattleVocab.FRONT_TOOLTIPS[picked]))
		button.name = "Front_" + picked
		front.add_child(button)
	add_child(front)

	var pursue_now := bool(_unit.get(HudArmyVocab.UNIT_PURSUE_KEY, false))
	var pursue := _flow_row()
	pursue.name = "PursueRow"
	pursue.add_child(_key(HudArmyVocab.ORDERS_PURSUE_KEY))
	for spec in [[true, HudArmyVocab.ORDERS_PURSUE_ON], [false, HudArmyVocab.ORDERS_PURSUE_OFF]]:
		var on: bool = spec[0]
		var button := _button(String(spec[1]), "primary" if on == pursue_now else "ghost",
			func() -> void: _orders({HudArmyVocab.PAYLOAD_PURSUE: on}), HudBattleVocab.PURSUE_TOOLTIP)
		button.name = "Pursue_" + ("on" if on else "off")
		pursue.add_child(button)
	add_child(pursue)

	if parent_id != HudArmyVocab.NO_UNIT and own and _by_id.has(parent_id):
		var parent_name := String((_by_id[parent_id] as Dictionary).get(HudArmyVocab.UNIT_NAME_KEY, ""))
		var follow := _button(HudArmyVocab.ORDERS_FOLLOW_FORMAT % parent_name, "ghost",
			func() -> void: _orders({HudArmyVocab.PAYLOAD_FOLLOW: true}), HudArmyVocab.ORDERS_FOLLOW_TOOLTIP)
		follow.name = "FollowParent"
		follow.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		add_child(follow)

# ---- Equipment ---------------------------------------------------------------------------------------

func _item_label(item: String) -> String:
	return String(_item_names.get(item, item.replace("_", " ").capitalize()))

func _build_equipment() -> void:
	var rows: Array = _unit.get(HudArmyVocab.UNIT_REQUESTED_KEY, [])
	var editable := _holds_soldiers() and not _away()
	var explain := HudArmyVocab.EQUIP_EDITABLE_HINT if editable else HudArmyVocab.EQUIP_TOTALS_HINT
	if rows.is_empty():
		add_child(_hint(HudArmyVocab.EQUIP_EMPTY))
	else:
		var grid := GridContainer.new()
		grid.name = "EquipmentGrid"
		# The explanation rides the grid's tooltip; the grid takes the mouse so it can show it.
		grid.mouse_filter = Control.MOUSE_FILTER_PASS
		grid.tooltip_text = explain
		grid.columns = HudArmyVocab.EQUIP_HEADERS.size()
		grid.add_theme_constant_override("h_separation", HudArmyVocab.EQUIP_COLUMN_SEPARATION)
		grid.add_theme_constant_override("v_separation", HudArmyVocab.EQUIP_ROW_SEPARATION)
		for header in HudArmyVocab.EQUIP_HEADERS:
			grid.add_child(_label(String(header), HudStyle.INK_FAINT, HudBattleVocab.CARD_SMALL_FONT_SIZE))
		for row_variant in rows:
			_add_equipment_row(grid, row_variant, editable)
		add_child(grid)
	if _away():
		add_child(_hint(HudArmyVocab.AWAY_REASON))

func _add_equipment_row(grid: GridContainer, row: Dictionary, editable: bool) -> void:
	var item := String(row.get(HudArmyVocab.ITEM_NAME_KEY, ""))
	var requested := int(row.get(HudArmyVocab.ITEM_REQUESTED_KEY, 0))
	var has := int(row.get(HudArmyVocab.ITEM_HAS_KEY, 0))
	var short := maxi(requested - has, 0)
	var name_label := _label(_item_label(item), HudStyle.INK, HudBattleVocab.CARD_ROW_FONT_SIZE)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(name_label)
	if editable:
		var cell := HBoxContainer.new()
		cell.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
		var spin := SpinBox.new()
		spin.name = "Request_" + item
		spin.min_value = 0
		spin.max_value = HudArmyVocab.EQUIP_MAX_REQUEST
		spin.step = 1
		spin.set_value_no_signal(requested)
		spin.custom_minimum_size = Vector2(HudArmyVocab.EQUIP_SPIN_WIDTH, 0.0)
		HudStyle.apply_line_edit(spin.get_line_edit())
		spin.value_changed.connect(func(v: float) -> void:
			_send(HudArmyVocab.VERB_REQUEST, {HudArmyVocab.PAYLOAD_UNIT: _id(),
				HudArmyVocab.PAYLOAD_ITEM: item, HudArmyVocab.PAYLOAD_COUNT: int(v)}))
		cell.add_child(spin)
		if not bool(row.get(HudArmyVocab.ITEM_DEFAULT_KEY, true)):
			var reset := _button(HudArmyVocab.EQUIP_RESET_TEXT, "ghost", func() -> void:
				_send(HudArmyVocab.VERB_REQUEST, {HudArmyVocab.PAYLOAD_UNIT: _id(),
					HudArmyVocab.PAYLOAD_ITEM: item}), HudArmyVocab.EQUIP_RESET_TOOLTIP)
			reset.name = "ResetRequest_" + item
			cell.add_child(reset)
		grid.add_child(cell)
	else:
		grid.add_child(_label(str(requested), HudStyle.INK, HudBattleVocab.CARD_ROW_FONT_SIZE))
	grid.add_child(_label(str(has), HudStyle.INK, HudBattleVocab.CARD_ROW_FONT_SIZE))
	grid.add_child(_label(str(short), HudStyle.WARN if short > 0 else HudStyle.INK_DIM,
		HudBattleVocab.CARD_ROW_FONT_SIZE))

## An away unit's status: where it is, the food it carries, whether it is in supply. Recall is on the people's box.
func _build_away_block() -> void:
	var box := VBoxContainer.new()
	box.name = "AwayBlock"
	box.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var status := _label(HudArmyVocab.status_line(_unit), HudStyle.INK, HudBattleVocab.CARD_ROW_FONT_SIZE)
	status.name = "StatusLine"
	box.add_child(status)
	var supplied := bool(_unit.get(HudArmyVocab.UNIT_IN_SUPPLY_KEY, false))
	var supply_row := _row()
	var food := _label(HudArmyVocab.food_text(int(_unit.get(HudArmyVocab.UNIT_FOOD_TURNS_KEY, 0))),
		HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	food.name = "FoodTurns"
	supply_row.add_child(food)
	var supply := _label(HudArmyVocab.SUPPLY_IN_TEXT if supplied else HudArmyVocab.SUPPLY_OUT_TEXT,
		HudStyle.INK_DIM if supplied else HudStyle.WARN, HudArmyVocab.SMALL_FONT_SIZE)
	supply.name = "SupplyMark"
	supply.tooltip_text = HudArmyVocab.SUPPLY_TOOLTIP
	supply.mouse_filter = Control.MOUSE_FILTER_PASS
	supply_row.add_child(supply)
	box.add_child(supply_row)
	var readout := UnitBattleReadout.build(_unit)
	if readout != null:
		box.add_child(readout)
	if HudArmyVocab.awaits_victory(_unit):
		_build_victory_block(box)
	add_child(box)

## A unit holding the field after a win waits on the player: Raid / Raze / Conquer / Withdraw, and the line
## saying what happens if no order comes. Each button sends `unit_victory <f> <unit> <order>`.
func _build_victory_block(parent: VBoxContainer) -> void:
	var block := VBoxContainer.new()
	block.name = "VictoryBlock"
	block.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var row := _row()
	row.name = "VictoryOrders"
	for order in HudArmyVocab.VICTORY_ORDERS:
		var chosen: String = order
		var button := _button(String(HudArmyVocab.VICTORY_LABELS[chosen]),
			"ghost" if chosen == HudArmyVocab.VICTORY_WITHDRAW else "primary",
			func() -> void: _send(HudArmyVocab.VERB_VICTORY,
				{HudArmyVocab.PAYLOAD_UNIT: _id(), HudArmyVocab.PAYLOAD_VICTORY: chosen}),
			String(HudArmyVocab.VICTORY_TOOLTIPS[chosen]))
		button.name = "Victory_" + chosen
		row.add_child(button)
	block.add_child(row)
	var default_line := _hint(HudArmyVocab.VICTORY_DEFAULT_LINE)
	default_line.name = "VictoryDefault"
	block.add_child(default_line)
	parent.add_child(block)
