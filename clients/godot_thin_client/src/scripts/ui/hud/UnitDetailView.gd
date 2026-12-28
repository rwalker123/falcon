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

const SUPPLY_ROW_NAME := "SupplyRow"

signal command_requested(payload: Dictionary)
## A press in the "In this battle" block: the battle id, the unit's `unit_<id>` group key and `{order}`, `{pursue}` or
## `{front}`. `OrderOfBattleController` relays it; the battle controller builds the same payload the battle panel did.
signal battle_order_requested(battle_id: int, group_key: String, fields: Dictionary)
## "Open battle": the unit took a camp and waits on its victory order, which is chosen on that battle's panel.
signal battle_requested(unit_id: int)
## The unit's order line was pressed: show where it is going on the map.
signal place_requested(tile: Vector2i)

var _units: Array = []
var _by_id: Dictionary = {}
var _unit: Dictionary = {}
var _item_names: Dictionary = {}
## `{id, group}` of this unit's live battle group, or `{}`.
var _battle: Dictionary = {}
## Where the unit's order points, `OrderOfBattleController.NO_TILE` when the player does not know.
var _target_tile := OrderOfBattleController.NO_TILE
var _leadership: LeaderController = null

## `model`: `units`, `unit` (the selected one), `tab`, `item_names`, `battle`, `target_tile`, `leadership`.
func build(model: Dictionary) -> void:
	_units = model.get("units", [])
	_by_id = ArmyTree.index(_units)
	_unit = model.get("unit", {})
	_item_names = model.get("item_names", {})
	_battle = model.get("battle", {})
	_target_tile = model.get("target_tile", OrderOfBattleController.NO_TILE)
	_leadership = model.get("leadership")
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

static func _label(text: String, ink: Color, font_size: int) -> Label:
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
	# Every unit the order of battle lists is the player's own (the `army` section), so no faction test is needed.
	if HudArmyVocab.in_battle(_unit) and not _battle.is_empty():
		add_child(_build_battle_block())
	var parent_id := int(_unit.get(HudArmyVocab.UNIT_PARENT_KEY, HudArmyVocab.NO_UNIT))
	var own := bool(_unit.get(HudArmyVocab.UNIT_OWN_ORDERS_KEY, false))
	var source_row := _build_orders_source()
	if parent_id != HudArmyVocab.NO_UNIT and own and _by_id.has(parent_id):
		var parent_name := String((_by_id[parent_id] as Dictionary).get(HudArmyVocab.UNIT_NAME_KEY, ""))
		var follow := _button(HudArmyVocab.ORDERS_FOLLOW_FORMAT % parent_name, "ghost",
			func() -> void: _orders({HudArmyVocab.PAYLOAD_FOLLOW: true}), HudArmyVocab.ORDERS_FOLLOW_TOOLTIP)
		follow.name = "FollowParent"
		follow.add_theme_font_size_override("font_size", HudArmyVocab.SMALL_FONT_SIZE)
		HudWidgets.trim_button_padding(follow, HudArmyVocab.FOLLOW_BUTTON_PADDING_V)
		follow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		source_row.add_child(follow)
	add_child(source_row)

	add_child(_build_stance())

	# While the unit has a live battle group, the standing switches read the GROUP and a press also keeps the group in step
	# (the group copies the unit's orders only when it joins the fight): both commands, as the panel's buttons sent.
	var live := _live_group()
	var front_now := String(_unit.get(HudArmyVocab.UNIT_FRONT_KEY, HudBattleVocab.FRONT_STRIKE_HARD))
	if not live.is_empty():
		front_now = String(live.get(HudBattleVocab.GROUP_FRONT_KEY, front_now))
	var front_specs: Array = []
	for choice in HudBattleVocab.FRONTS:
		var picked: String = choice
		front_specs.append({"name": "Front_" + picked, "text": String(HudBattleVocab.FRONT_LABELS[picked]), "mark": picked,
			"lit": picked == front_now, "tip": String(HudBattleVocab.FRONT_TOOLTIPS[picked]),
			"press": func() -> void:
				_orders({HudArmyVocab.PAYLOAD_FRONT: picked})
				_keep_group_in_step({BattleController.FIELD_FRONT: picked})})
	add_child(_switch_block("FrontRow", HudArmyVocab.ORDERS_FRONT_KEY, front_specs))

	var pursue_now := bool(_unit.get(HudArmyVocab.UNIT_PURSUE_KEY, false))
	if not live.is_empty():
		pursue_now = bool(live.get(HudBattleVocab.GROUP_PURSUE_KEY, pursue_now))
	var pursue_specs: Array = []
	for spec in [[true, HudArmyVocab.ORDERS_PURSUE_ON, HudArmyVocab.MARK_PURSUE],
			[false, HudArmyVocab.ORDERS_PURSUE_OFF, HudArmyVocab.MARK_LET_GO]]:
		var on: bool = spec[0]
		pursue_specs.append({"name": "Pursue_" + ("on" if on else "off"), "text": String(spec[1]), "mark": String(spec[2]),
			"lit": on == pursue_now, "tip": HudBattleVocab.PURSUE_TOOLTIP,
			"press": func() -> void:
				_orders({HudArmyVocab.PAYLOAD_PURSUE: on})
				_keep_group_in_step({BattleController.FIELD_PURSUE: on})})
	add_child(_switch_block("PursueRow", HudArmyVocab.ORDERS_PURSUE_KEY, pursue_specs))

## Whose orders these are: the leader's face and name, or with no leader the symbol and name of the unit they are set on.
func _build_orders_source() -> HBoxContainer:
	var given := ArmyLeadership.orders_giver(_units, _unit)
	var from: Dictionary = given["unit"]
	var from_name := String(from.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	var leader: Dictionary = _leadership.leader_row(int(given["leader_id"])) if _leadership != null else {}
	var row := _row()
	row.name = "OrdersSourceRow"
	row.tooltip_text = HudArmyVocab.ORDERS_SET_ON_FORMAT % from_name
	if leader.is_empty():
		var symbol := ArmySymbol.make(from)
		symbol.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(symbol)
	else:
		var portrait := ArmyLeaderCards.face(_leadership, leader, HudArmyVocab.ORDERS_FACE_SIZE)
		portrait.name = "OrdersFace"
		row.add_child(portrait)
	var giver := from_name if leader.is_empty() else String(leader[HudLeaderVocab.KEY_NAME])
	var line := _label(HudArmyVocab.ORDERS_OF_FORMAT % giver, HudStyle.INK, HudBattleVocab.CARD_ROW_FONT_SIZE)
	line.name = "OrdersSource"
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.clip_text = true
	line.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(line)
	return row

## The unit's live battle group, `{}` when it is in no fight (or is not shown one).
func _live_group() -> Dictionary:
	if HudArmyVocab.in_battle(_unit) and not _battle.is_empty():
		return _battle["group"]
	return {}

## A standing front / pursue press while engaged also goes to the live group, unless it has broken or has nobody standing
## (then only the standing order is sent).
func _keep_group_in_step(fields: Dictionary) -> void:
	var group := _live_group()
	if group.is_empty() or _group_spent(group):
		return
	battle_order_requested.emit(int(_battle["id"]), HudBattleVocab.group_key(group), fields)

func _group_spent(group: Dictionary) -> bool:
	return bool(group.get(HudBattleVocab.GROUP_BROKEN_KEY, false)) \
		or float(group.get(HudBattleVocab.GROUP_STANDING_KEY, 0.0)) <= 0.0

## **IN THIS BATTLE**: the one control the battle panel's row carried that the standing orders do not -- Hold / Regroup / Retreat --
## on the group's live state, disabled once it has broken or has nobody standing. Each press
## goes out as `battle_order_requested`, a different command from the standing orders below (`unit_orders`).
func _build_battle_block() -> Control:
	var group: Dictionary = _battle["group"]
	var battle_id := int(_battle["id"])
	var group_key := HudBattleVocab.group_key(group)
	var spent := _group_spent(group)
	var block := VBoxContainer.new()
	block.name = HudBattleVocab.BATTLE_ORDERS_NAME
	block.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	block.add_child(_label(HudBattleVocab.BATTLE_ORDERS_SECTION, HudStyle.INK, HudBattleVocab.CARD_ROW_FONT_SIZE))
	var current_order := String(group.get(HudBattleVocab.GROUP_ORDER_KEY, HudBattleVocab.ORDER_HOLD))
	var order_specs: Array = []
	for order in HudBattleVocab.ORDERS_BY_GROUP[HudBattleVocab.GROUP_UNIT]:
		var picked: String = order
		order_specs.append({"name": "Order_" + picked, "text": String(HudBattleVocab.ORDER_LABELS[picked]),
			"mark": String(HudBattleVocab.BATTLE_ORDER_MARKS[picked]), "lit": picked == current_order,
			"tip": String(HudBattleVocab.ORDER_TOOLTIPS_UNIT[picked]), "disabled": spent,
			"press": func() -> void: battle_order_requested.emit(battle_id, group_key, {BattleController.FIELD_ORDER: picked})})
	block.add_child(_switch_block("BattleOrderRow", HudBattleVocab.BATTLE_ORDERS_KEY, order_specs))
	return block

## `Stance`, whose fighting orders these are (`source_line`: following a leader is the normal case, so it reads in plain dim ink) and
## the readout on one line; under it the slider at full width with `defend` at its left end and
## `strike_hard` at its right, drawn as a SPLIT BAR: the defence share left of the handle in the defence colour, the rest
## in the attack colour. The slider is still the defence share 0..1, sent on release.
func _build_stance() -> Control:
	var share := clampf(float(_unit.get(HudArmyVocab.UNIT_DEFENCE_KEY, 0.0)), 0.0, 1.0)
	var block := VBoxContainer.new()
	block.name = "StanceRow"
	block.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var head := _row()
	var key := _label(HudArmyVocab.ORDERS_STANCE_KEY, HudStyle.INK_DIM, HudBattleVocab.CARD_ROW_FONT_SIZE)
	key.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(key)
	var readout := _label(HudArmyVocab.ORDERS_STANCE_FORMAT % roundi(share * HudArmyVocab.DEFENCE_PERCENT_SCALE),
		HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	head.add_child(readout)
	block.add_child(head)
	var bar := _row()
	bar.add_theme_constant_override("separation", HudArmyVocab.STANCE_BAR_SEPARATION)
	bar.add_child(_mark(HudArmyVocab.MARK_DEFEND, HudStyle.INFO, HudArmyVocab.STANCE_MARK_SIZE))
	var slider := HSlider.new()
	slider.name = "StanceSlider"
	slider.min_value = 0.0
	slider.max_value = 1.0
	slider.step = 1.0 / HudArmyVocab.DEFENCE_PERCENT_SCALE
	slider.set_value_no_signal(share)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.tooltip_text = HudArmyVocab.ORDERS_STANCE_TOOLTIP
	HudStyle.apply_split_slider(slider, HudStyle.INFO, HudStyle.DANGER)
	bar.add_child(slider)
	bar.add_child(_mark(HudArmyVocab.MARK_STRIKE_HARD, HudStyle.DANGER, HudArmyVocab.STANCE_MARK_SIZE))
	block.add_child(bar)
	slider.value_changed.connect(func(v: float) -> void:
		readout.text = HudArmyVocab.ORDERS_STANCE_FORMAT % roundi(v * HudArmyVocab.DEFENCE_PERCENT_SCALE))
	# Sent on release, not per drag tick: one command per decision.
	slider.drag_ended.connect(func(changed: bool) -> void:
		if changed:
			_orders({HudArmyVocab.PAYLOAD_DEFENCE: slider.value}))
	return block

func _mark(mark_id: String, tint: Color, px: int) -> TextureRect:
	var rect := TextureRect.new()
	rect.texture = HudSprites.for_mark(mark_id)
	rect.custom_minimum_size = Vector2(px, px)
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.modulate = tint
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return rect

## The key on its own line, then a TWO-PART SWITCH under it: equal halves in a rounded 1px LINE frame, the lit half the
## `primary` button, the other flat and transparent in dim ink. An HBox of equal-width halves cannot wrap, which is why it
## replaces the flow row: "Wear them down" always fits half the column.
func _switch_block(node_name: String, key_text: String, specs: Array) -> Control:
	var block := VBoxContainer.new()
	block.name = node_name
	block.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	block.add_child(_label(key_text, HudStyle.INK_DIM, HudBattleVocab.CARD_ROW_FONT_SIZE))
	var frame := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	style.border_color = HudStyle.LINE
	style.set_border_width_all(HudArmyVocab.SWITCH_BORDER)
	style.set_corner_radius_all(HudArmyVocab.SWITCH_CORNER_RADIUS)
	frame.add_theme_stylebox_override("panel", style)
	var halves := HBoxContainer.new()
	halves.add_theme_constant_override("separation", 0)
	frame.add_child(halves)
	for spec in specs:
		var half := _button(String(spec["text"]), "primary" if bool(spec["lit"]) else "ghost", spec["press"], String(spec["tip"]))
		half.name = String(spec["name"])
		half.disabled = bool(spec.get("disabled", false))
		half.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if not bool(spec["lit"]):
			for state in ["normal", "hover", "pressed", "disabled", "focus"]:
				var box := (half.get_theme_stylebox(state) as StyleBoxFlat).duplicate() as StyleBoxFlat
				box.border_width_left = 0
				box.border_width_right = 0
				box.border_width_top = 0
				box.border_width_bottom = 0
				if state != "hover" and state != "pressed":
					box.bg_color = Color(0.0, 0.0, 0.0, 0.0)
				half.add_theme_stylebox_override(state, box)
			half.add_theme_color_override("font_color", HudStyle.INK_DIM)
		HudStyle.fill_icon_label(half, HudSprites.for_mark(String(spec["mark"])), String(spec["text"]),
			HudStyle.button_font_color("primary") if bool(spec["lit"]) else HudStyle.INK_DIM,
			HudArmyVocab.MARK_SIZE, HudArmyVocab.TAB_ICON_GAP)
		halves.add_child(half)
	block.add_child(frame)
	return block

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
	name_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var name_cell := _row()
	name_cell.name = "Item_" + item
	name_cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# The same good -> art lookup the Production screen reads; a good with no art keeps its name alone.
	var art := ProductionWidgets.icon_for(item)
	if art != null:
		name_cell.add_child(HudWidgets.build_marker_icon(art, "", HudArmyVocab.EQUIP_ICON_SIZE, HudBattleVocab.CARD_ROW_FONT_SIZE))
	name_cell.add_child(name_label)
	grid.add_child(name_cell)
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

## The food an away unit carries, and whether it is in supply (the Unit tab's Location card).
static func supply_row(unit: Dictionary) -> Control:
	var supplied := bool(unit.get(HudArmyVocab.UNIT_IN_SUPPLY_KEY, false))
	var row := HBoxContainer.new()
	row.name = SUPPLY_ROW_NAME
	row.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var food := _label(HudArmyVocab.food_text(int(unit.get(HudArmyVocab.UNIT_FOOD_TURNS_KEY, 0))),
		HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	food.name = "FoodTurns"
	row.add_child(food)
	var supply := _label(HudArmyVocab.SUPPLY_IN_TEXT if supplied else HudArmyVocab.SUPPLY_OUT_TEXT,
		HudStyle.INK_DIM if supplied else HudStyle.WARN, HudArmyVocab.SMALL_FONT_SIZE)
	supply.name = "SupplyMark"
	supply.tooltip_text = HudArmyVocab.SUPPLY_TOOLTIP
	supply.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(supply)
	return row

## **THE UNIT'S ORDER HEADS THE TAB, SAID ONCE**: where it is going (`HudArmyVocab.status_line`), a link to the place when
## the player knows it, and one dim line of what it waits on and its food (amber once it is out of supply). Recall is on the
## people's box.
func _build_away_block() -> void:
	var box := VBoxContainer.new()
	box.name = "AwayBlock"
	box.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	box.add_child(_order_line())
	var supplied := bool(_unit.get(HudArmyVocab.UNIT_IN_SUPPLY_KEY, false))
	var wait := HudArmyVocab.order_wait(_unit)
	var food := HudArmyVocab.food_text(int(_unit.get(HudArmyVocab.UNIT_FOOD_TURNS_KEY, 0))) if supplied \
		else HudArmyVocab.SUPPLY_OUT_TEXT
	var fact := _label(HudArmyVocab.TAG_FORMAT % [wait, food] if wait != "" else food,
		HudStyle.INK_DIM if supplied else HudStyle.WARN, HudArmyVocab.SMALL_FONT_SIZE)
	fact.name = "OrderFacts"
	HudWidgets.set_label_tooltip(fact, HudArmyVocab.SUPPLY_TOOLTIP)
	box.add_child(fact)
	if HudArmyVocab.awaits_victory(_unit):
		_build_victory_block(box)
	add_child(box)

func _order_line() -> Control:
	var words := HudArmyVocab.status_line(_unit)
	if _target_tile == OrderOfBattleController.NO_TILE:
		var line := _label(words, HudStyle.INK, HudBattleVocab.CARD_ROW_FONT_SIZE)
		line.name = "StatusLine"
		return line
	var link := Button.new()
	link.name = "StatusLine"
	link.text = HudArmyVocab.ORDER_LINK_FORMAT % words
	link.alignment = HORIZONTAL_ALIGNMENT_LEFT
	link.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	link.tooltip_text = HudArmyVocab.ORDER_SHOW_TIP
	link.focus_mode = Control.FOCUS_NONE
	link.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	link.add_theme_font_size_override("font_size", HudBattleVocab.CARD_ROW_FONT_SIZE)
	HudStyle.apply_link_button(link)
	var tile := _target_tile
	link.pressed.connect(func() -> void: place_requested.emit(tile))
	return link

## A unit holding the field after a win waits on the player, and the choice (Raid / Raze / Conquer / Withdraw) is made on the
## battle result panel: the card says it waits and links there.
func _build_victory_block(parent: VBoxContainer) -> void:
	var block := _row()
	block.name = "VictoryBlock"
	var waiting := _label(HudArmyVocab.VICTORY_WAITING_TEXT, HudStyle.WARN, HudBattleVocab.CARD_ROW_FONT_SIZE)
	waiting.name = "VictoryWaiting"
	block.add_child(waiting)
	var link := _button(HudArmyVocab.VICTORY_OPEN_BATTLE_TEXT, "ghost",
		func() -> void: battle_requested.emit(_id()), HudArmyVocab.VICTORY_OPEN_BATTLE_TOOLTIP)
	link.name = "VictoryOpenBattle"
	block.add_child(link)
	parent.add_child(block)
