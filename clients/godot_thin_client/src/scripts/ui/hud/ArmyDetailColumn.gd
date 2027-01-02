class_name ArmyDetailColumn
extends VBoxContainer

## **THE FULL VIEW'S DETAIL COLUMN** (`docs/plan_battles.md`, "The panel"): the selected unit's header, its Unit /
## Orders / Equipment tabs and the open tab's body (Unit is the groups built here, the others `UnitDetailView`), or -- while March on… / Recall… is open -- the
## "Who marches?" / "Who comes home?" chooser IN PLACE of the unit until Go or Cancel. It sits BESIDE the chart, at a
## fixed width, so nothing done here moves the tree. Built fresh for every model; it holds no state: each control
## emits an intent and `OrderOfBattleController` answers with a new model.
##
## The header is the unit's symbol, the name, `Platoon · <the units above>`, and a `⋯` menu holding Rename (the name turns into a field, Enter saves, Esc cancels), one `Move under
## <unit>` per legal parent and Disband (the armed colour; never on a top-level army).

signal tab_requested(tab: String)
signal command_requested(payload: Dictionary)
signal battle_order_requested(battle_id: int, group_key: String, fields: Dictionary)
## The unit card's "Open battle" link: reopen the battle panel of the camp this unit took.
signal battle_requested(unit_id: int)
signal place_requested(tile: Vector2i)
signal menu_toggled
signal rename_started
signal rename_saved(unit_name: String)
signal rename_cancelled
signal draft_edited(text: String)
## A leader, headquarters or range control (`ArmyLeaderCards.ACT_*`) and the unit or leader it is about (#956).
signal leadership_action(action: String, id: int)
signal chooser_confirmed
signal chooser_cancelled
signal station_requested
signal station_band_picked(band_id: int)

var _units: Array = []
var _unit: Dictionary = {}
var _model: Dictionary = {}

## `model`: `units`, `unit`, `turn`, `tab`, `item_names`, `bands`, `chooser`, `menu_open`, `renaming`, `draft`,
## `leadership` (the `LeaderController`), `distance`, `on_map` (the column is the map's card: the header and the Unit
## groups, no tabs). `head` takes the header and the tabs, so a host can keep them above its scroll; without one they
## stand at the top of this column.
func build(model: Dictionary, head: Control = null) -> void:
	_model = model
	_units = model.get("units", [])
	_unit = model.get("unit", {})
	name = HudArmyVocab.DETAIL_COLUMN_NAME
	add_theme_constant_override("separation", HudArmyVocab.SECTION_SEPARATION)
	var chooser: Dictionary = model.get("chooser", {})
	if String(chooser.get("mode", "")) == HudArmyVocab.CHOOSER_MODE_STATION:
		add_child(ArmyStationChooser.build(_units, chooser, model.get("bands", {}), model.get("station_walks", []),
			func(band_id: int) -> void: station_band_picked.emit(band_id),
			func() -> void: chooser_confirmed.emit(),
			func() -> void: chooser_cancelled.emit()))
		return
	if _unit.is_empty():
		return
	var top := head if head != null else self
	var on_map := bool(model.get("on_map", false))
	var tab := String(model.get("tab", HudArmyVocab.TAB_UNIT))
	top.add_child(_build_header())
	if not on_map:
		top.add_child(_build_tabs(tab))
	# The menu's length follows the legal parents, so it opens in the scrolled part.
	if bool(model.get("menu_open", false)):
		add_child(_build_menu())
	# On every tab: after a send the panel is on Orders, and these are the holding unit's next orders.
	if String(_unit.get(HudArmyVocab.UNIT_STATUS_KEY, "")) == HudArmyVocab.STATUS_HOLDING:
		add_child(_build_holding_block())
	var led: bool = model.get("leadership") != null and not ArmyTree.is_root(_unit) and not ArmyTree.is_war_party(_unit)
	if on_map or tab == HudArmyVocab.TAB_UNIT:
		_build_unit_groups(led)
		return
	var body := UnitDetailView.new()
	body.build({"units": _units, "unit": _unit, "tab": tab, "item_names": model.get("item_names", {}),
		"battle": model.get("battle", {}), "leadership": model.get("leadership"),
		"target_tile": model.get("target_tile", OrderOfBattleController.NO_TILE)})
	body.battle_order_requested.connect(func(id: int, key: String, fields: Dictionary) -> void:
		battle_order_requested.emit(id, key, fields))
	body.command_requested.connect(func(payload: Dictionary) -> void: command_requested.emit(payload))
	body.battle_requested.connect(func(unit_id: int) -> void: battle_requested.emit(unit_id))
	body.place_requested.connect(func(tile: Vector2i) -> void: place_requested.emit(tile))
	add_child(body)

## The Unit tab, and the whole of the map's card. One group per question: who leads, the soldiers, where it is. A unit
## with no leader's post (`led` false: the root, a war party) has no groups to tell apart, so its soldiers and status
## stand untitled.
func _build_unit_groups(led: bool) -> void:
	var model := _model
	var ctx := {"units": _units, "unit": _unit, "bands": model.get("bands", {}), "leadership": model.get("leadership"),
		"distance": model.get("distance", Callable()), "threatened": model.get("threatened", {}),
		"on_map": model.get("on_map", false)}
	var act := func(action: String, id: int) -> void:
		if action == ArmyLeaderCards.ACT_TURN_BACK:
			_turn_back()
		elif action == ArmyLeaderCards.ACT_STATION:
			station_requested.emit()
		else:
			leadership_action.emit(action, id)
	if led:
		add_child(ArmyLeaderCards.leadership_card(ctx, act))
		var soldiers := ArmyLeaderCards.card(HudLeaderVocab.SOLDIERS_CARD_NAME, HudLeaderVocab.CAP_SOLDIERS)
		ArmyLeaderCards.body(soldiers).add_child(_build_soldiers_block(true))
		add_child(soldiers)
		add_child(ArmyLeaderCards.location_card(ctx, act))
	else:
		add_child(_build_soldiers_block(false))
		if ArmyReport.status_text(_units, _unit, model.get("bands", {})) != "":
			add_child(ArmyLeaderCards.status_label(_units, _unit, model.get("bands", {})))

func _turn() -> int:
	return int(_model.get("turn", 0))

func _id() -> int:
	return ArmyTree.id_of(_unit)

func _label(text: String, ink: Color, font_size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	return label

func _button(node_name: String, text: String, variant: String, tip: String = "") -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = text
	button.tooltip_text = tip
	button.focus_mode = Control.FOCUS_NONE
	HudStyle.apply_button(button, variant)
	return button

## `Company · Second Battalion · Reedwater Guard`: the size the wire names and the units above.
func subline() -> String:
	var parts := PackedStringArray([String(_unit.get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, ""))])
	if ArmyLeadership.has_hq(_unit):
		parts.append(HudLeaderVocab.HEADQUARTERS_WORD)
		parts = PackedStringArray([" ".join(parts)])
	for above in ArmyLeadership.path_names(_units, _id()):
		parts.append(String(above))
	return HudLeaderVocab.BOX_SEPARATOR.join(parts)

# ---- the header ------------------------------------------------------------------------------------------------

func _build_header() -> Control:
	var row := HBoxContainer.new()
	row.name = HudArmyVocab.DETAIL_HEADER_NAME
	row.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION + HudArmyVocab.ROW_SEPARATION)
	var symbol := ArmySymbol.make(_unit)
	symbol.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(symbol)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if bool(_model.get("renaming", false)):
		column.add_child(_build_rename_row())
	else:
		var title := _label(String(_unit.get(HudArmyVocab.UNIT_NAME_KEY, "")), HudStyle.INK,
			HudArmyVocab.DETAIL_NAME_FONT_SIZE)
		title.name = HudArmyVocab.DETAIL_NAME_NAME
		title.clip_text = true
		title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		column.add_child(title)
	var sub := _label(subline(), HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	sub.name = HudArmyVocab.DETAIL_SUB_NAME
	sub.clip_text = true
	sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	column.add_child(sub)
	if HudArmyVocab.shows_troops(_unit, _turn()):
		var words := HudCampStoryVocab.troop_status(_unit, _turn())
		if words != "":
			var broken := bool(_unit.get(HudArmyVocab.UNIT_ROUTED_KEY, false))
			var line := _label(words, HudStyle.DANGER if broken else HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
			line.name = HudArmyVocab.DETAIL_BATTLE_LINE_NAME
			HudWidgets.set_label_tooltip(line, HudCampStoryVocab.troop_tip(_unit))
			column.add_child(line)
	var readout := UnitBattleReadout.build(_unit, _turn())
	if readout != null:
		column.add_child(readout)
	row.add_child(column)
	var menu := _button(HudArmyVocab.MENU_BUTTON_NAME, HudArmyVocab.MENU_BUTTON_TEXT, "ghost",
		HudArmyVocab.MENU_BUTTON_TOOLTIP)
	menu.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	menu.pressed.connect(func() -> void: menu_toggled.emit())
	row.add_child(menu)
	return row

## The name turned into a field with Save: Enter saves, Esc cancels.
func _build_rename_row() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var field := LineEdit.new()
	field.name = HudArmyVocab.RENAME_FIELD_NAME
	field.text = String(_model.get("draft", _unit.get(HudArmyVocab.UNIT_NAME_KEY, "")))
	field.placeholder_text = HudArmyVocab.MANAGE_NAME_PLACEHOLDER
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.custom_minimum_size = Vector2(HudArmyVocab.DRAFT_NAME_WIDTH, 0.0)
	HudStyle.apply_line_edit(field)
	field.text_changed.connect(func(text: String) -> void: draft_edited.emit(text))
	field.text_submitted.connect(func(text: String) -> void: rename_saved.emit(text.strip_edges()))
	row.add_child(field)
	var save := _button(HudArmyVocab.RENAME_SAVE_NAME, HudArmyVocab.RENAME_SAVE_TEXT, "primary")
	save.pressed.connect(func() -> void: rename_saved.emit(field.text.strip_edges()))
	row.add_child(save)
	field.call_deferred("grab_focus")
	return row

func _build_menu() -> Control:
	var panel := PanelContainer.new()
	panel.name = HudArmyVocab.MENU_NAME
	var style := HudStyle.popup_panel_stylebox()
	style.set_content_margin_all(HudArmyVocab.MENU_PADDING)
	panel.add_theme_stylebox_override("panel", style)
	var column := VBoxContainer.new()
	panel.add_child(column)
	var rename := _menu_item(HudArmyVocab.MENU_RENAME_NODE, HudArmyVocab.MENU_RENAME_TEXT, "ghost")
	rename.pressed.connect(func() -> void: rename_started.emit())
	column.add_child(rename)
	var movable := [HudArmyVocab.KIND_SQUAD, HudArmyVocab.KIND_UNIT].has(ArmyTree.kind_of(_unit))
	for candidate in ArmyTree.legal_parents(_units, _unit) if movable else []:
		var parent_id := ArmyTree.id_of(candidate)
		var item := _menu_item(HudArmyVocab.MENU_MOVE_NODE_FORMAT % parent_id,
			HudArmyVocab.MENU_MOVE_FORMAT % String((candidate as Dictionary).get(HudArmyVocab.UNIT_NAME_KEY, "")), "ghost")
		item.pressed.connect(func() -> void: command_requested.emit({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_MOVE,
			HudArmyVocab.PAYLOAD_UNIT: _id(), HudArmyVocab.PAYLOAD_PARENT: parent_id}))
		column.add_child(item)
	if ArmyTree.can_disband(_units, _unit):
		var disband := _menu_item(HudArmyVocab.MENU_DISBAND_NODE, HudArmyVocab.MANAGE_DISBAND_TEXT, "armed")
		disband.tooltip_text = HudArmyVocab.MANAGE_DISBAND_TOOLTIP
		disband.pressed.connect(func() -> void: command_requested.emit({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_DISBAND,
			HudArmyVocab.PAYLOAD_UNIT: _id()}))
		column.add_child(disband)
	return panel

func _menu_item(node_name: String, text: String, variant: String) -> Button:
	var item := _button(node_name, text, variant)
	item.alignment = HORIZONTAL_ALIGNMENT_LEFT
	return item

# ---- the soldiers row and the tabs ---------------------------------------------------------------------------------

## Everything about the soldiers: the row, then the fill bar of an empty unit, the replaced line or readiness, the
## levy note while a Squad at home stands short of its want, and the count at headquarters.
func _build_soldiers_block(titled: bool) -> Control:
	var block := VBoxContainer.new()
	block.add_theme_constant_override("separation", 0)
	block.add_child(_build_soldiers_row(titled))
	# The fill bar stands where the readiness gauge does, which is dropped while nobody stands.
	if SoldierFillBar.is_empty_unit(_unit):
		var fill := SoldierFillBar.build(_unit)
		if fill != null:
			block.add_child(fill)
	var replaced := HudCampStoryVocab.replaced(_unit, _turn()) if ArmyTree.holds_soldiers(_unit) else 0
	if replaced > 0:
		var refilled := _label(HudArmyVocab.SOLDIERS_REPLACED_FORMAT % replaced, HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
		refilled.name = HudArmyVocab.SOLDIERS_REPLACED_NAME
		block.add_child(refilled)
	if not SoldierFillBar.is_empty_unit(_unit):
		block.add_child(_build_readiness())
	var standing := int(_unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))
	if ArmyTree.holds_soldiers(_unit) and standing < int(_unit.get(HudArmyVocab.UNIT_SOLDIERS_WANT_KEY, 0)) \
			and not HudArmyVocab.is_away(_unit):
		var note := _label(HudArmyVocab.SOLDIERS_LEVY_NOTE, HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
		note.name = HudArmyVocab.SOLDIERS_LEVY_NOTE_NAME
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		block.add_child(note)
	var at_hq := ArmyLeaderCards.at_headquarters_line(_units, _unit)
	if at_hq != null:
		block.add_child(at_hq)
	return block

## The unit's Readiness: the gauge and word, "N wounded" / "Tired" as reasons, and the two warnings that sit beside them without
## moving the gauge (Hungry: away and out of supply; Near breaking).
func _build_readiness() -> Control:
	var warnings: Array = []
	if ArmyReport.is_out_of_supply(_unit):
		warnings.append({"text": HudArmyVocab.READINESS_CHIP_HUNGRY, "tip": HudArmyVocab.READINESS_CHIP_HUNGRY_TIP})
	if bool(_unit.get(HudArmyVocab.UNIT_NEAR_BREAKING_KEY, false)) and HudArmyVocab.is_fighting(_unit, _turn()):
		warnings.append({"text": HudArmyVocab.READINESS_CHIP_NEAR_BREAKING,
			"tip": HudArmyVocab.near_breaking_tip()})
	var block := ReadinessBlock.build({
		"known": true,
		"readiness": float(_unit.get(HudArmyVocab.UNIT_READINESS_KEY, 1.0)),
		"tier": HudArmyVocab.unit_readiness_tier(_unit),
		"chips": HudArmyVocab.readiness_chips(int(_unit.get(HudArmyVocab.UNIT_WOUNDED_ON_ROW_KEY, 0)),
			float(_unit.get(HudArmyVocab.UNIT_FATIGUE_KEY, 0.0)) > 0.0),
		"warnings": warnings,
		"show_title": false,
	})
	block.name = HudArmyVocab.READINESS_NAME
	block.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return block

## `10 of 28  − +` on a Squad (the count alone above it); the word `soldiers` follows the count only where no card
## title says it.
func _build_soldiers_row(titled: bool) -> Control:
	var row := HBoxContainer.new()
	row.name = HudArmyVocab.SOLDIERS_ROW_NAME
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.tooltip_text = HudArmyVocab.SOLDIERS_FULLTIME_NOTE
	row.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var standing := int(_unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))
	var wanted := int(_unit.get(HudArmyVocab.UNIT_SOLDIERS_WANT_KEY, standing))
	var count_text := str(standing)
	# Only a SHORT unit reads `N of M`. Over its want (the frame after a − press, before the extras go back to work)
	# it reads the count alone: `5 of 4` says nothing the player can act on.
	if ArmyTree.holds_soldiers(_unit) and wanted > standing:
		count_text = HudArmyVocab.SOLDIERS_COUNT_OF_FORMAT % [standing, wanted]
	var count := _label(count_text, HudStyle.INK, HudArmyVocab.SOLDIERS_COUNT_FONT_SIZE)
	count.name = HudArmyVocab.SOLDIERS_COUNT_NAME
	count.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(count)
	if not titled:
		var caption := _label(HudArmyVocab.SOLDIERS_CAPTION, HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
		caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(caption)
	var strength := _label(HudArmyVocab.STRENGTH_BESIDE_FORMAT % HudArmyVocab.grouped(
		int(_unit.get(HudArmyVocab.UNIT_STRENGTH_ON_ROLL_KEY, 0))), HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	strength.name = HudArmyVocab.STRENGTH_NAME
	strength.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	HudWidgets.set_label_tooltip(strength, HudArmyVocab.STRENGTH_TOOLTIP)
	row.add_child(strength)
	if ArmyTree.holds_soldiers(_unit):
		# The stepper sits at the row's right end, so a count or strength that changes width between frames never moves
		# the − / + under the pointer (pressing − repeatedly used to chase a shifting button).
		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(spacer)
		row.add_child(_build_stepper(count, standing))
	return row

## The Squad's want: − sends one home to work, + levies a worker from its home band. One command per press or hold.
## While held, `count` reads the `standing` against the want being set.
func _build_stepper(count: Label, standing: int) -> Control:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var want := int(_unit.get(HudArmyVocab.UNIT_SOLDIERS_WANT_KEY, 0))
	var away := HudArmyVocab.is_away(_unit)
	var band: Dictionary = (_model.get("bands", {}) as Dictionary).get(ArmyTree.band_of(ArmyTree.index(_units), _id()), {})
	var working := int(band.get("working_age", 0))
	var less := _button(HudArmyVocab.SOLDIERS_LESS_NAME, HudArmyVocab.SOLDIERS_LESS_TEXT, "ghost",
		HudArmyVocab.AWAY_REASON if away else HudArmyVocab.SOLDIERS_LESS_TOOLTIP)
	less.disabled = away or want <= 0
	box.add_child(less)
	var more_tip := HudArmyVocab.AWAY_REASON if away else (HudArmyVocab.SOLDIERS_LEVY_FORMAT % [String(band.get("name", "")), working]
		if not band.is_empty() else HudArmyVocab.SOLDIERS_LEVY_NO_BAND)
	var more := _button(HudArmyVocab.SOLDIERS_MORE_NAME, HudArmyVocab.SOLDIERS_MORE_TEXT, "ghost", more_tip)
	more.disabled = away or working <= 0
	box.add_child(more)
	StepControl.bind(less, more, {"key": "soldiers:%s" % _id(), "value": want, "least": 0, "shows": count, "format": func(shown: float) -> String:
			return HudArmyVocab.SOLDIERS_COUNT_OF_FORMAT % [standing, int(shown)],
		"stepped": func(amount: float) -> void: _resize(want + int(amount))})
	return box

func _resize(wanted: int) -> void:
	command_requested.emit({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_RESIZE, HudArmyVocab.PAYLOAD_UNIT: _id(),
		HudArmyVocab.PAYLOAD_WARRIORS: maxi(wanted, 0)})

## **HOLDING A SOURCE** (#844): Raze (only when the sim says `can_raze`; confirms), Take... (when `can_take`; a pick
## among our bands with the sim's `take_band` marked) and Recall. The commands are `unit_source`/`unit_recall`; the
## sim judges every refusal. Unit commands live HERE, in the order of battle, never on the tile card.
func _build_holding_block() -> Control:
	var frame := PanelContainer.new()
	frame.name = HudWarnVocab.SOURCE_BLOCK_NAME
	var style := HudStyle.card_stylebox()
	style.bg_color = HudStyle.GROUND_2
	style.set_content_margin_all(HudArmyVocab.LEADER_CARD_PADDING)
	frame.add_theme_stylebox_override("panel", style)
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", HudArmyVocab.ROW_SEPARATION)
	frame.add_child(row)
	var unit_id := _id()
	if bool(_unit.get("can_raze", false)):
		var raze := _button("Raze", HudWarnVocab.ACTION_RAZE, "ghost", HudWarnVocab.TIP_RAZE)
		raze.pressed.connect(func() -> void:
			var dialog := ConfirmationDialog.new()
			dialog.dialog_text = HudWarnVocab.RAZE_CONFIRM
			dialog.ok_button_text = HudWarnVocab.RAZE_CONFIRM_OK
			dialog.confirmed.connect(func() -> void: command_requested.emit({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_SOURCE,
				HudArmyVocab.PAYLOAD_UNIT: unit_id, HudArmyVocab.PAYLOAD_SOURCE_ORDER: HudWarnVocab.SOURCE_ORDER_RAZE}))
			dialog.canceled.connect(dialog.queue_free)
			dialog.confirmed.connect(dialog.queue_free)
			add_child(dialog)
			dialog.popup_centered())
		HudWidgets.draw_as_picture(raze, HudWarnVocab.MARK_RAZE)
		row.add_child(raze)
	if bool(_unit.get("can_take", false)):
		var take := _button("Take", HudWarnVocab.ACTION_TAKE, "primary", HudWarnVocab.TIP_TAKE)
		var menu := PopupMenu.new()
		var bands: Dictionary = _model.get("bands", {})
		var preselect := int(_unit.get("take_band", -1))
		var ids: Array = []
		for band_id in bands.keys():
			ids.append(int(band_id))
		ids.sort()
		for band_id in ids:
			menu.add_radio_check_item(ArmyStation.band_label(bands, band_id), band_id)
			menu.set_item_checked(menu.get_item_index(band_id), band_id == preselect)
		menu.id_pressed.connect(func(band_id: int) -> void: command_requested.emit({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_SOURCE,
			HudArmyVocab.PAYLOAD_UNIT: unit_id, HudArmyVocab.PAYLOAD_SOURCE_ORDER: HudWarnVocab.SOURCE_ORDER_TAKE,
			HudArmyVocab.PAYLOAD_BAND: band_id}))
		take.add_child(menu)
		if ids.is_empty():
			take.disabled = true
			take.tooltip_text = HudWarnVocab.TAKE_NO_BAND
		take.pressed.connect(func() -> void: menu.popup(Rect2i(Vector2i(take.get_screen_position() + Vector2(0, take.size.y)), Vector2i.ZERO)))
		HudWidgets.draw_as_picture(take, HudWarnVocab.MARK_TAKE)
		row.add_child(take)
	var recall := _button("Recall", HudWarnVocab.ACTION_RECALL, "ghost", HudWarnVocab.TIP_RECALL)
	recall.pressed.connect(func() -> void: command_requested.emit({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_RECALL,
		HudArmyVocab.PAYLOAD_UNIT: unit_id}))
	HudWidgets.draw_as_picture(recall, HudWarnVocab.MARK_RECALL)
	row.add_child(recall)
	return frame

## Every walker under the unit is stationed at the band it set out from, which the sim takes as cancelling its walk.
func _turn_back() -> void:
	for leaf in ArmyStation.walkers(_units, _id()):
		command_requested.emit({HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_STATION,
			HudArmyVocab.PAYLOAD_UNIT: ArmyTree.id_of(leaf), HudArmyVocab.PAYLOAD_BAND: ArmyStation.destination_from(leaf)})

## The `PanelTabs` row: the unit's Unit / Orders / Equipment. A unit short of gear wears a hot `!` on Equipment.
func _build_tabs(current: String) -> Control:
	var row := PanelTabs.row()
	row.name = "UnitTabs"
	var short := false
	for squad in ArmyTree.squads_under(_units, _id()):
		short = short or ArmyReport.is_short(squad)
	for tab in HudArmyVocab.TABS:
		var which: String = tab
		var badge: Dictionary = {}
		if which == HudArmyVocab.TAB_EQUIPMENT and short:
			badge = {"text": HudArmyVocab.EQUIP_TAB_BADGE_TEXT, "hot": true}
		row.add_child(PanelTabs.tab("Tab_" + which, String(HudArmyVocab.TAB_LABELS[which]),
			HudSprites.for_mark(String(HudArmyVocab.TAB_MARKS[which])), which == current,
			tab_requested.emit.bind(which), badge))
	return row
