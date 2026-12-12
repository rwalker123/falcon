class_name UnitDetailView
extends VBoxContainer

## **THE RIGHT HALF OF THE ORDER OF BATTLE** -- one unit's Orders, Equipment and Leader tabs and the
## unit management under Orders. Built fresh for a unit by `build`; it holds no state of its own, only
## the model it was handed, and every control emits an INTENT (`command_requested` carrying a
## `HudArmyVocab.VERB_*` payload) that `OrderOfBattleController` stamps with the faction and relays.
## Each control sends ONLY the setting it changed, and the unit reads it back off the next snapshot.

signal command_requested(payload: Dictionary)
## The Home guard's "Militia when attacked" pick, for the unit's band: the band's setting, not a unit order.
signal militia_requested(band_id: int, call: String)
## The "Draft a unit" button toggled its inline form.
signal draft_toggled(open: bool)
## The form's warriors / name changed, so the controller can carry them across a rebuild.
signal draft_edited(warriors: int, draft_name: String)

var _units: Array = []
var _by_id: Dictionary = {}
var _unit: Dictionary = {}
var _item_names: Dictionary = {}
var _march_targets: Array = []
## The armies of other peoples in sight: offered beside the bands to march on, and on the home guard's Orders tab.
var _sighted: Array = []
## `{band_id: {militia_call, militia_toe, militia_short, militia_skill_tier, ...}}` -- the cohorts' militia state.
var _bands: Dictionary = {}

## `model`: `units`, `unit` (the selected one), `tab`, `item_names`, `draft_open`, `draft_warriors`, `draft_name`.
func build(model: Dictionary) -> void:
	_units = model.get("units", [])
	_by_id = ArmyTree.index(_units)
	_unit = model.get("unit", {})
	_item_names = model.get("item_names", {})
	_march_targets = model.get("march_targets", [])
	_sighted = model.get("sighted", [])
	_bands = model.get("bands", {})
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

## The Home guard's band id (`NO_MILITIA_BAND` for any other unit: the militia is the Home guard's, the
## one unit that stays with the camp) and that band's militia state.
const NO_MILITIA_BAND := -1

func _militia_band() -> int:
	if _kind() != HudArmyVocab.KIND_HOME:
		return NO_MILITIA_BAND
	return ArmyTree.band_of(_by_id, _id())

func _militia_state() -> Dictionary:
	return _bands.get(_militia_band(), {})

func _id() -> int:
	return int(_unit.get(HudArmyVocab.UNIT_ID_KEY, HudArmyVocab.NO_UNIT))

func _kind() -> String:
	return String(_unit.get(HudArmyVocab.UNIT_KIND_KEY, ""))

func _away() -> bool:
	return HudArmyVocab.is_away(_unit)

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
	if _away():
		_build_away_block()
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

	if _militia_band() != NO_MILITIA_BAND and not _militia_state().is_empty():
		add_child(_build_militia_row())
	if _kind() == HudArmyVocab.KIND_HOME and not _away():
		add_child(_build_send_out_block())

	if parent_id != HudArmyVocab.NO_UNIT and own and _by_id.has(parent_id):
		var parent_name := String((_by_id[parent_id] as Dictionary).get(HudArmyVocab.UNIT_NAME_KEY, ""))
		var follow := _button(HudArmyVocab.ORDERS_FOLLOW_FORMAT % parent_name, "ghost",
			func() -> void: _orders({HudArmyVocab.PAYLOAD_FOLLOW: true}), HudArmyVocab.ORDERS_FOLLOW_TOOLTIP)
		follow.name = "FollowParent"
		follow.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		add_child(follow)

## "Militia when attacked": None / Half / All, the same setting the Warrior card used to carry.
func _build_militia_row() -> HBoxContainer:
	var band := _militia_band()
	var now := String(_militia_state().get(HudBattleVocab.MILITIA_CALL_KEY, HudBattleVocab.MILITIA_CALL_NONE))
	var tier := String(_militia_state().get(HudBattleVocab.MILITIA_SKILL_TIER_KEY, HudBattleVocab.SKILL_RAW))
	var tip := HudBattleVocab.MILITIA_TOOLTIP + HudBattleVocab.SKILL_MILITIA_TOOLTIP_FORMAT \
		% String(HudBattleVocab.SKILL_LABELS.get(tier, tier.capitalize()))
	var row := _row()
	row.name = "MilitiaRow"
	row.add_child(_key(HudBattleVocab.MILITIA_KEY_TEXT))
	for call in HudBattleVocab.MILITIA_CALLS:
		var picked: String = call
		var button := _button(String(HudBattleVocab.MILITIA_LABELS[picked]),
			"primary" if picked == now else "ghost",
			func() -> void: militia_requested.emit(band, picked), tip)
		button.name = "Militia_" + picked
		row.add_child(button)
	return row

## "Send out at…": the home guard's way at a sighted army (never a band: the home guard defends the camp, it
## does not march on one). Picking an army and pressing `Send out` sends `unit_attack` for the Home unit, which the
## sim drafts into a sally unit.
func _build_send_out_block() -> Control:
	var block := VBoxContainer.new()
	block.name = "SendOutBlock"
	block.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	if _sighted.is_empty():
		block.add_child(_hint(HudArmyVocab.SEND_OUT_NONE))
		return block
	var row := _row()
	row.name = "SendOutRow"
	var picker := OptionButton.new()
	picker.name = "SendOutPicker"
	picker.tooltip_text = HudArmyVocab.SIGHTED_PICKER_TOOLTIP
	picker.add_item(HudArmyVocab.SEND_OUT_PLACEHOLDER)
	picker.set_item_disabled(0, true)
	for army in _sighted:
		picker.add_item(_sighted_option(army))
		picker.set_item_metadata(picker.item_count - 1, int((army as Dictionary).get(HudArmyVocab.SIGHTED_UNIT_KEY, 0)))
	picker.select(0)
	HudStyle.apply_option_button(picker)
	row.add_child(picker)
	var go := _button(HudArmyVocab.SEND_OUT_CONFIRM, "armed", func() -> void:
		if picker.selected <= 0:
			return
		_send(HudArmyVocab.VERB_ATTACK, {HudArmyVocab.PAYLOAD_UNIT: _id(),
			HudArmyVocab.PAYLOAD_ENEMY: int(picker.get_item_metadata(picker.selected))}),
		HudArmyVocab.SEND_OUT_TOOLTIP)
	go.name = "SendOutButton"
	go.disabled = true
	picker.item_selected.connect(func(_index: int) -> void: go.disabled = false)
	row.add_child(go)
	block.add_child(row)
	return block

## "Riverfolk Spears · Riverfolk · 12 warriors".
func _sighted_option(army: Dictionary) -> String:
	var size := int(army.get(HudArmyVocab.SIGHTED_SIZE_KEY, 0))
	if String(army.get(HudArmyVocab.SIGHTED_KIND_KEY, "")) == HudArmyVocab.SIGHTED_KIND_SCOUTS:
		return HudArmyVocab.SIGHTED_OPTION_RECON_FORMAT % [String(army.get(HudArmyVocab.SIGHTED_NAME_KEY, "")),
			String(army.get(HudArmyVocab.SIGHTED_PEOPLE_KEY, "")), size]
	var format := HudArmyVocab.SIGHTED_OPTION_ONE_FORMAT if size == 1 else HudArmyVocab.SIGHTED_OPTION_FORMAT
	var parts: Array = [String(army.get(HudArmyVocab.SIGHTED_NAME_KEY, "")),
		String(army.get(HudArmyVocab.SIGHTED_PEOPLE_KEY, ""))]
	if size != 1:
		parts.append(size)
	return format % parts

# ---- Equipment ---------------------------------------------------------------------------------------

func _item_label(item: String) -> String:
	return String(_item_names.get(item, item.replace("_", " ").capitalize()))

func _build_equipment() -> void:
	var rows: Array = _unit.get(HudArmyVocab.UNIT_REQUESTED_KEY, [])
	var editable := HudArmyVocab.KINDS_REQUESTING.has(_kind()) and not _away()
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
	if _away():
		add_child(_hint(HudArmyVocab.AWAY_REASON))
	else:
		add_child(_hint(HudArmyVocab.EQUIP_EDITABLE_HINT if editable else HudArmyVocab.EQUIP_TOTALS_HINT))
	if _militia_band() != NO_MILITIA_BAND and not _militia_state().is_empty():
		_build_militia_block()

## The Home guard's MILITIA block: the working people the band calls up when its camp is attacked, one
## row per (stance, weapon) of the cohort's `militia_toe`, which the sim musters and the client only renders.
func _build_militia_block() -> void:
	var state := _militia_state()
	var block := VBoxContainer.new()
	block.name = "MilitiaBlock"
	block.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var rule := Panel.new()
	rule.custom_minimum_size = Vector2(0.0, HudBattleVocab.CARD_RULE_THICKNESS)
	rule.add_theme_stylebox_override("panel", HudStyle.hairline_stylebox())
	block.add_child(rule)
	block.add_child(_label(HudArmyVocab.MILITIA_HEADING, HudStyle.INK_FAINT, HudBattleVocab.CARD_SMALL_FONT_SIZE))
	var rows: Array = state.get(HudBattleVocab.MILITIA_TOE_KEY, [])
	if rows.is_empty():
		block.add_child(_hint(HudBattleVocab.TOE_EMPTY))
	else:
		block.add_child(_build_toe_grid(rows))
	var call := String(state.get(HudBattleVocab.MILITIA_CALL_KEY, HudBattleVocab.MILITIA_CALL_NONE))
	var short := int(state.get(HudBattleVocab.MILITIA_SHORT_KEY, 0))
	var note := ""
	if call == HudBattleVocab.MILITIA_CALL_NONE:
		note = HudBattleVocab.TOE_MILITIA_NONE
	elif short > 0:
		note = HudBattleVocab.TOE_MILITIA_SHORT_FORMAT % short
	if note != "":
		var warn := _hint(note)
		warn.name = "MilitiaNote"
		warn.add_theme_color_override("font_color", HudStyle.WARN)
		block.add_child(warn)
	add_child(block)

func _build_toe_grid(rows: Array) -> GridContainer:
	var grid := GridContainer.new()
	grid.name = "MilitiaGrid"
	grid.columns = HudBattleVocab.TOE_HEADERS.size()
	grid.add_theme_constant_override("h_separation", HudBattleVocab.TOE_COLUMN_SEPARATION)
	grid.add_theme_constant_override("v_separation", HudBattleVocab.TOE_ROW_SEPARATION)
	for header in HudBattleVocab.TOE_HEADERS:
		grid.add_child(_label(String(header), HudStyle.INK_FAINT, HudBattleVocab.CARD_SMALL_FONT_SIZE))
	for row_variant in rows:
		var row: Dictionary = row_variant
		var item := String(row.get(HudBattleVocab.TOE_ROW_ITEM_KEY, ""))
		var bare := item == ""
		var stance := String(row.get(HudBattleVocab.TOE_ROW_STANCE_KEY, ""))
		grid.add_child(_label(HudBattleVocab.TOE_BARE_HANDS if bare else _item_label(item),
			HudStyle.WARN if bare else HudStyle.INK, HudBattleVocab.CARD_ROW_FONT_SIZE))
		grid.add_child(_label(String(HudBattleVocab.TOE_STANCE_LABELS.get(stance, stance)),
			HudStyle.INK_DIM, HudBattleVocab.CARD_ROW_FONT_SIZE))
		grid.add_child(_label(str(roundi(float(row.get(HudBattleVocab.TOE_ROW_COUNT_KEY, 0.0)))),
			HudStyle.INK, HudBattleVocab.CARD_ROW_FONT_SIZE))
		for stat_key in [HudBattleVocab.TOE_ROW_ATTACK_KEY, HudBattleVocab.TOE_ROW_DEFENSE_KEY]:
			grid.add_child(_label(String.num(float(row.get(stat_key, 0.0)), HudBattleVocab.TOE_STAT_DECIMALS),
				HudStyle.INK_DIM, HudBattleVocab.CARD_ROW_FONT_SIZE))
	return grid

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
	var leader := String(_unit.get(HudArmyVocab.UNIT_LEADER_KEY, "")).strip_edges()
	if leader == "":
		var none := _label(HudArmyVocab.LEADER_TAB_NONE, HudStyle.INK_DIM, HudBattleVocab.CARD_ROW_FONT_SIZE)
		none.name = "NoLeader"
		var none_row := HBoxContainer.new()
		none_row.name = "LeaderBlock"
		none_row.add_theme_constant_override("separation", HudArmyVocab.COLUMN_SEPARATION)
		var placeholder := InitialsDisc.make("", HudArmyVocab.LEADER_DISC_SIZE)
		placeholder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		none_row.add_child(placeholder)
		none.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		none_row.add_child(none)
		add_child(none_row)
		return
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

	if _away():
		var reason := _hint(HudArmyVocab.AWAY_REASON)
		reason.name = "AwayReason"
		reason.add_theme_color_override("font_color", HudStyle.WARN)
		add_child(reason)
		return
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
		_build_march_form()

## An away unit's status: where it is, the food it carries, whether it is in supply, and Recall.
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
	if HudArmyVocab.can_recall(_unit):
		var recall := _button(HudArmyVocab.RECALL_TEXT, "armed",
			func() -> void: _send(HudArmyVocab.VERB_RECALL, {HudArmyVocab.PAYLOAD_UNIT: _id()}),
			HudArmyVocab.RECALL_TOOLTIP)
		recall.name = "RecallButton"
		recall.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		box.add_child(recall)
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

## "March on…" for a Drafted unit at home: a picker of other peoples' known bands, an optional
## food-turns override (blank: the sim sizes it to the trip) and the March button.
func _build_march_form() -> void:
	add_child(_label(HudArmyVocab.MARCH_HEADING, HudStyle.INK_FAINT, HudBattleVocab.CARD_SMALL_FONT_SIZE))
	if _march_targets.is_empty() and _sighted.is_empty():
		var none := _hint(HudArmyVocab.MARCH_NO_TARGETS)
		none.name = "MarchNoTargets"
		add_child(none)
		return
	var picker_row := _row()
	picker_row.name = "MarchRow"
	var picker := OptionButton.new()
	picker.name = "MarchPicker"
	picker.tooltip_text = HudArmyVocab.MARCH_PICKER_TOOLTIP
	picker.add_item(HudArmyVocab.MARCH_PLACEHOLDER)
	picker.set_item_disabled(0, true)
	for target in _march_targets:
		picker.add_item(String((target as Dictionary).get("label", "")))
		picker.set_item_metadata(picker.item_count - 1,
			{"army": false, "id": int((target as Dictionary).get("band_id", HudConst.NO_BAND_ID))})
	# Sighted armies sit beside the bands: an army choice is a chase (`unit_attack`), a band a march.
	for army in _sighted:
		picker.add_item(_sighted_option(army))
		picker.set_item_metadata(picker.item_count - 1,
			{"army": true, "id": int((army as Dictionary).get(HudArmyVocab.SIGHTED_UNIT_KEY, 0))})
	picker.select(0)
	HudStyle.apply_option_button(picker)
	picker_row.add_child(picker)
	add_child(picker_row)
	var food_row := _row()
	food_row.name = "MarchFoodRow"
	food_row.add_child(_key(HudArmyVocab.MARCH_FOOD_KEY))
	var food := LineEdit.new()
	food.name = "MarchFood"
	food.placeholder_text = HudArmyVocab.MARCH_FOOD_PLACEHOLDER
	food.tooltip_text = HudArmyVocab.MARCH_FOOD_TOOLTIP
	food.custom_minimum_size = Vector2(HudArmyVocab.EQUIP_SPIN_WIDTH, 0.0)
	HudStyle.apply_line_edit(food)
	food_row.add_child(food)
	var go := _button(HudArmyVocab.MARCH_CONFIRM, "primary", func() -> void:
		if picker.selected <= 0:
			return
		var choice: Dictionary = picker.get_item_metadata(picker.selected)
		if bool(choice["army"]):
			_send(HudArmyVocab.VERB_ATTACK, {HudArmyVocab.PAYLOAD_UNIT: _id(),
				HudArmyVocab.PAYLOAD_ENEMY: int(choice["id"])})
			return
		var fields := {HudArmyVocab.PAYLOAD_UNIT: _id(),
			HudArmyVocab.PAYLOAD_TARGET: int(choice["id"])}
		var turns := food.text.strip_edges()
		if turns.is_valid_int() and int(turns) > 0:
			fields[HudArmyVocab.PAYLOAD_FOOD] = int(turns)
		_send(HudArmyVocab.VERB_MARCH, fields), HudArmyVocab.MARCH_CONFIRM_TOOLTIP)
	go.name = "MarchButton"
	go.disabled = true
	picker.item_selected.connect(func(_index: int) -> void: go.disabled = false)
	food_row.add_child(go)
	add_child(food_row)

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
