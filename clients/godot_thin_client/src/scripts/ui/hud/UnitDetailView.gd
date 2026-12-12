class_name UnitDetailView
extends VBoxContainer

## **THE RIGHT HALF OF THE ORDER OF BATTLE** -- one unit's Orders, Equipment and Leader tabs and the
## unit management under Orders. Built fresh for a unit by `build`; it holds no state of its own, only
## the model it was handed, and every control emits an INTENT (`command_requested` carrying a
## `HudArmyVocab.VERB_*` payload) that `OrderOfBattleController` stamps with the faction and relays.
## Each control sends ONLY the setting it changed, and the unit reads it back off the next snapshot.

signal command_requested(payload: Dictionary)
## The "Draft a unit" button toggled its inline form.
signal draft_toggled(open: bool)
## The form's warriors / name changed, so the controller can carry them across a rebuild.
signal draft_edited(warriors: int, draft_name: String)

var _units: Array = []
var _by_id: Dictionary = {}
var _unit: Dictionary = {}
var _item_names: Dictionary = {}

## `model`: `units`, `unit` (the selected one), `tab`, `item_names`, `draft_open`, `draft_warriors`, `draft_name`.
func build(model: Dictionary) -> void:
	_units = model.get("units", [])
	_by_id = ArmyTree.index(_units)
	_unit = model.get("unit", {})
	_item_names = model.get("item_names", {})
	name = "UnitDetail"
	add_theme_constant_override("separation", HudArmyVocab.SECTION_SEPARATION)
	match String(model.get("tab", HudArmyVocab.TAB_ORDERS)):
		HudArmyVocab.TAB_EQUIPMENT:
			_build_equipment()
		HudArmyVocab.TAB_LEADER:
			_build_leader()
		_:
			_build_orders()
			_build_management(model)

func _id() -> int:
	return int(_unit.get(HudArmyVocab.UNIT_ID_KEY, HudArmyVocab.NO_UNIT))

func _kind() -> String:
	return String(_unit.get(HudArmyVocab.UNIT_KIND_KEY, ""))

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
	var parent_id := int(_unit.get(HudArmyVocab.UNIT_PARENT_KEY, HudArmyVocab.NO_UNIT))
	var own := bool(_unit.get(HudArmyVocab.UNIT_OWN_ORDERS_KEY, false))
	var source_line := HudArmyVocab.ORDERS_OWN_LINE
	if not own:
		var from: Dictionary = _by_id.get(int(_unit.get(HudArmyVocab.UNIT_ORDERS_FROM_KEY, 0)), {})
		source_line = HudArmyVocab.ORDERS_FOLLOWS_FORMAT % String(from.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	var source := _label(source_line, HudStyle.INK_DIM if own else HudStyle.WARN, HudArmyVocab.SMALL_FONT_SIZE)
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
	var front := _row()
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
	var pursue := _row()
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
	var editable := HudArmyVocab.KINDS_REQUESTING.has(_kind())
	if rows.is_empty():
		add_child(_hint(HudArmyVocab.EQUIP_EMPTY))
	else:
		var grid := GridContainer.new()
		grid.name = "EquipmentGrid"
		grid.columns = HudArmyVocab.EQUIP_HEADERS.size()
		grid.add_theme_constant_override("h_separation", HudArmyVocab.EQUIP_COLUMN_SEPARATION)
		grid.add_theme_constant_override("v_separation", HudArmyVocab.EQUIP_ROW_SEPARATION)
		for header in HudArmyVocab.EQUIP_HEADERS:
			grid.add_child(_label(String(header), HudStyle.INK_FAINT, HudBattleVocab.CARD_SMALL_FONT_SIZE))
		for row_variant in rows:
			_add_equipment_row(grid, row_variant, editable)
		add_child(grid)
	add_child(_hint(HudArmyVocab.EQUIP_EDITABLE_HINT if editable else HudArmyVocab.EQUIP_TOTALS_HINT))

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

# ---- Leader ------------------------------------------------------------------------------------------

func _build_leader() -> void:
	var leader := String(_unit.get(HudArmyVocab.UNIT_LEADER_KEY, ""))
	var row := HBoxContainer.new()
	row.name = "LeaderBlock"
	row.add_theme_constant_override("separation", HudArmyVocab.COLUMN_SEPARATION)
	var disc := InitialsDisc.make(leader, HudArmyVocab.LEADER_DISC_SIZE)
	disc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(disc)
	var col := VBoxContainer.new()
	col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	col.add_child(_label(leader, HudStyle.INK, HudArmyVocab.LEADER_NAME_FONT_SIZE))
	col.add_child(_label(HudArmyVocab.LEADER_LEADS_FORMAT % String(_unit.get(HudArmyVocab.UNIT_NAME_KEY, "")),
		HudStyle.INK_DIM, HudBattleVocab.CARD_ROW_FONT_SIZE))
	row.add_child(col)
	add_child(row)

# ---- Unit management ---------------------------------------------------------------------------------

func _build_management(model: Dictionary) -> void:
	var kind := _kind()
	if kind == HudArmyVocab.KIND_ARMY:
		return
	var band := ArmyTree.band_of(_by_id, _id())
	var home := ArmyTree.home_unit(_units, band)
	var home_warriors := int(home.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))
	var rule := Panel.new()
	rule.custom_minimum_size = Vector2(0.0, HudBattleVocab.CARD_RULE_THICKNESS)
	rule.add_theme_stylebox_override("panel", HudStyle.hairline_stylebox())
	add_child(rule)
	add_child(_label(HudArmyVocab.MANAGE_HEADING, HudStyle.INK_FAINT, HudBattleVocab.CARD_SMALL_FONT_SIZE))

	var can_draft := band >= 0 and home_warriors > 0
	var draft_open := bool(model.get("draft_open", false)) and can_draft
	var draft := _button(HudArmyVocab.MANAGE_DRAFT_TEXT, "primary" if draft_open else "ghost",
		func() -> void: draft_toggled.emit(not draft_open),
		HudArmyVocab.MANAGE_DRAFT_TOOLTIP if can_draft else HudArmyVocab.MANAGE_DRAFT_NONE_TOOLTIP)
	draft.name = "DraftButton"
	draft.disabled = not can_draft
	draft.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add_child(draft)
	if draft_open:
		add_child(_build_draft_form(band, home_warriors, model))
	if kind == HudArmyVocab.KIND_DRAFTED:
		_build_drafted_controls(home_warriors)

func _spin(node_name: String, low: int, high: int, value: int) -> SpinBox:
	var spin := SpinBox.new()
	spin.name = node_name
	spin.min_value = low
	spin.max_value = maxi(high, low)
	spin.step = 1
	spin.set_value_no_signal(clampi(value, low, maxi(high, low)))
	spin.custom_minimum_size = Vector2(HudArmyVocab.EQUIP_SPIN_WIDTH, 0.0)
	HudStyle.apply_line_edit(spin.get_line_edit())
	return spin

func _name_field(node_name: String, text: String) -> LineEdit:
	var field := LineEdit.new()
	field.name = node_name
	field.text = text
	field.placeholder_text = HudArmyVocab.MANAGE_NAME_PLACEHOLDER
	field.custom_minimum_size = Vector2(HudArmyVocab.DRAFT_NAME_WIDTH, 0.0)
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	HudStyle.apply_line_edit(field)
	return field

func _build_draft_form(band: int, home_warriors: int, model: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.name = "DraftForm"
	box.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var count_row := _row()
	count_row.add_child(_label(HudArmyVocab.MANAGE_DRAFT_CAP_FORMAT % home_warriors, HudStyle.INK_DIM,
		HudBattleVocab.CARD_ROW_FONT_SIZE))
	var spin := _spin("DraftWarriors", 1, home_warriors, int(model.get("draft_warriors", 1)))
	count_row.add_child(spin)
	box.add_child(count_row)
	var field := _name_field("DraftName", String(model.get("draft_name", "")))
	var edited := func(_unused: Variant = null) -> void:
		draft_edited.emit(int(spin.value), field.text)
	spin.value_changed.connect(edited)
	field.text_changed.connect(edited)
	var name_row := _row()
	name_row.add_child(field)
	var confirm := _button(HudArmyVocab.MANAGE_DRAFT_CONFIRM, "primary", func() -> void:
		var fields := {HudArmyVocab.PAYLOAD_BAND: band, HudArmyVocab.PAYLOAD_WARRIORS: int(spin.value)}
		if field.text.strip_edges() != "":
			fields[HudArmyVocab.PAYLOAD_NAME] = field.text.strip_edges()
		_send(HudArmyVocab.VERB_DRAFT, fields)
		draft_toggled.emit(false))
	confirm.name = "DraftConfirm"
	name_row.add_child(confirm)
	name_row.add_child(_button(HudArmyVocab.MANAGE_CANCEL, "ghost", func() -> void: draft_toggled.emit(false)))
	box.add_child(name_row)
	return box

func _build_drafted_controls(home_warriors: int) -> void:
	var own_warriors := int(_unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))
	var resize_row := _row()
	resize_row.name = "ResizeRow"
	resize_row.add_child(_key(HudArmyVocab.MANAGE_RESIZE_KEY))
	var spin := _spin("ResizeWarriors", 1, own_warriors + home_warriors, own_warriors)
	resize_row.add_child(spin)
	resize_row.add_child(_button(HudArmyVocab.MANAGE_RESIZE_CONFIRM, "ghost", func() -> void:
		_send(HudArmyVocab.VERB_RESIZE, {HudArmyVocab.PAYLOAD_UNIT: _id(),
			HudArmyVocab.PAYLOAD_WARRIORS: int(spin.value)}), HudArmyVocab.MANAGE_RESIZE_TOOLTIP))
	add_child(resize_row)

	var rename_row := _row()
	rename_row.name = "RenameRow"
	rename_row.add_child(_key(HudArmyVocab.MANAGE_RENAME_KEY))
	var field := _name_field("RenameField", String(_unit.get(HudArmyVocab.UNIT_NAME_KEY, "")))
	rename_row.add_child(field)
	rename_row.add_child(_button(HudArmyVocab.MANAGE_RENAME_CONFIRM, "ghost", func() -> void:
		_send(HudArmyVocab.VERB_RENAME, {HudArmyVocab.PAYLOAD_UNIT: _id(),
			HudArmyVocab.PAYLOAD_NAME: field.text.strip_edges()})))
	add_child(rename_row)

	var tail := _row()
	tail.name = "MoveRow"
	var parents := ArmyTree.legal_parents(_units, _unit)
	if not parents.is_empty():
		var picker := OptionButton.new()
		picker.name = "MovePicker"
		picker.tooltip_text = HudArmyVocab.MANAGE_MOVE_TOOLTIP
		picker.add_item(HudArmyVocab.MANAGE_MOVE_PLACEHOLDER)
		picker.set_item_disabled(0, true)
		for candidate in parents:
			picker.add_item(String((candidate as Dictionary).get(HudArmyVocab.UNIT_NAME_KEY, "")))
			picker.set_item_metadata(picker.item_count - 1,
				int((candidate as Dictionary).get(HudArmyVocab.UNIT_ID_KEY, HudArmyVocab.NO_UNIT)))
		picker.select(0)
		HudStyle.apply_option_button(picker)
		picker.item_selected.connect(func(index: int) -> void:
			_send(HudArmyVocab.VERB_MOVE, {HudArmyVocab.PAYLOAD_UNIT: _id(),
				HudArmyVocab.PAYLOAD_PARENT: int(picker.get_item_metadata(index))}))
		tail.add_child(picker)
	var disband := _button(HudArmyVocab.MANAGE_DISBAND_TEXT, "armed", func() -> void:
		_send(HudArmyVocab.VERB_DISBAND, {HudArmyVocab.PAYLOAD_UNIT: _id()}),
		HudArmyVocab.MANAGE_DISBAND_TOOLTIP)
	disband.name = "DisbandButton"
	tail.add_child(disband)
	add_child(tail)
