class_name ArmyStationChooser
extends RefCounted

## **STATION… -- "WHERE DOES <UNIT> STAND?"** (issue #983): the band chooser that takes the detail column's place, the way
## "Who marches?" does. A title, a sub line, one radio row per member band of the unit's guard's tribe (wards for a city),
## an amber line for each band the move would leave with only its militia, then the go button and Cancel. All-`static`;
## the model comes in as parameters and every act leaves as a Callable. The rows come from `ArmyStation.chooser_rows`.

static func _label(text: String, ink: Color, font_size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label

## `model`: `{unit, band}` (`band` the pick, `HudArmyVocab.NO_STATION_PICK` before one). `bands` and `walks` are the
## controller's slices and `army.station_walks`. Callables: `on_pick(band_id)`, `on_go`, `on_cancel`.
static func build(units: Array, model: Dictionary, bands: Dictionary, walks: Array, on_pick: Callable, on_go: Callable,
		on_cancel: Callable) -> VBoxContainer:
	var unit_id := int(model.get("unit", HudArmyVocab.NO_UNIT))
	var pick := int(model.get("band", HudArmyVocab.NO_STATION_PICK))
	var unit: Dictionary = ArmyTree.index(units).get(unit_id, {})
	var unit_name := String(unit.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	var column := VBoxContainer.new()
	column.name = "Chooser"
	column.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	column.add_child(_label(HudArmyVocab.STATION_TITLE_FORMAT % unit_name, HudStyle.INK, HudArmyVocab.HEADER_NAME_FONT_SIZE))
	var sub := _label(HudArmyVocab.STATION_SUB, HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(sub)
	var list := VBoxContainer.new()
	list.name = "StationBands"
	list.add_theme_constant_override("separation", 0)
	var frame := PanelContainer.new()
	var frame_style := HudStyle.card_stylebox()
	frame_style.bg_color = HudStyle.GROUND_2
	frame_style.set_content_margin_all(0.0)
	frame.add_theme_stylebox_override("panel", frame_style)
	frame.add_child(list)
	column.add_child(frame)
	var picked_label := ""
	for row_variant in ArmyStation.chooser_rows(units, unit_id, bands, walks):
		var row: Dictionary = row_variant
		var band_id := int(row["band"])
		# A snapshot may take the way away under a standing pick: the pick then stops counting.
		if band_id == pick and bool(row["no_way"]):
			pick = HudArmyVocab.NO_STATION_PICK
		if band_id == pick:
			picked_label = String(row["label"])
		list.add_child(_build_row(row, band_id == pick, on_pick))
	for line in ArmyStation.bare_lines(units, unit_id, bands, pick):
		var warn := _label(String(line), HudStyle.WARN, HudArmyVocab.SMALL_FONT_SIZE)
		warn.name = "StationBare"
		warn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		column.add_child(warn)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var go := Button.new()
	go.name = HudArmyVocab.STATION_GO_NAME
	go.focus_mode = Control.FOCUS_NONE
	go.disabled = picked_label == ""
	go.text = HudArmyVocab.STATION_GO_NONE if picked_label == "" else HudArmyVocab.STATION_GO_FORMAT % [unit_name, picked_label]
	HudStyle.apply_button(go, "primary")
	go.pressed.connect(on_go)
	buttons.add_child(go)
	var cancel := Button.new()
	cancel.name = "ChooserCancel"
	cancel.text = HudArmyVocab.CHOOSER_CANCEL
	cancel.focus_mode = Control.FOCUS_NONE
	HudStyle.apply_button(cancel, "ghost")
	cancel.pressed.connect(on_cancel)
	buttons.add_child(cancel)
	column.add_child(buttons)
	return column

## One band row: radio, name over `held`, and the walk on the right. A band every leaf already stands at, or one
## with no way through to it, is greyed and cannot be pressed.
static func _build_row(row: Dictionary, picked: bool, on_pick: Callable) -> Control:
	var band_id := int(row["band"])
	# A band the unit already stands at, or has no way to, cannot be taken.
	var already := bool(row["already"])
	var no_way := bool(row["no_way"])
	var off := already or no_way
	# A panel that takes its height from its text, with a flat button laid over the whole row to take the press.
	var holder := PanelContainer.new()
	holder.name = "StationRowBox_%d" % band_id
	var fill := StyleBoxFlat.new()
	fill.bg_color = HudStyle.LINE if picked else Color(0.0, 0.0, 0.0, 0.0)
	fill.border_color = HudStyle.LINE_SOFT
	fill.border_width_top = HudArmyVocab.BOX_BORDER_NORMAL
	holder.add_theme_stylebox_override("panel", fill)
	var button := Button.new()
	button.name = HudArmyVocab.STATION_ROW_NODE_FORMAT % band_id
	button.flat = true
	button.focus_mode = Control.FOCUS_NONE
	button.disabled = off
	if no_way:
		button.tooltip_text = HudArmyVocab.NO_WAY_TEXT
	for state in ["normal", "hover", "pressed", "disabled", "focus"]:
		button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	holder.add_child(button)
	var inner := HBoxContainer.new()
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION + HudArmyVocab.ROW_SEPARATION)
	var margin := MarginContainer.new()
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", HudArmyVocab.STATION_ROW_PADDING_H)
	margin.add_theme_constant_override("margin_right", HudArmyVocab.STATION_ROW_PADDING_H)
	margin.add_theme_constant_override("margin_top", HudArmyVocab.STATION_ROW_PADDING_V)
	margin.add_theme_constant_override("margin_bottom", HudArmyVocab.STATION_ROW_PADDING_V)
	var ink := HudStyle.INK_FAINT if off else HudStyle.INK
	var sub_ink := HudStyle.INK_FAINT if off else HudStyle.INK_DIM
	var radio := _label("" if off else (HudArmyVocab.STATION_RADIO_ON if picked else HudArmyVocab.STATION_RADIO_OFF),
		ink, HudArmyVocab.SMALL_FONT_SIZE)
	radio.custom_minimum_size = Vector2(HudArmyVocab.STATION_RADIO_WIDTH, 0.0)
	radio.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	inner.add_child(radio)
	var text := VBoxContainer.new()
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.add_theme_constant_override("separation", 0)
	var name_label := _label(String(row["label"]), ink, HudArmyVocab.STATION_ROW_FONT_SIZE)
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	text.add_child(name_label)
	text.add_child(_label(String(row["held"]), sub_ink, HudArmyVocab.SMALL_FONT_SIZE))
	inner.add_child(text)
	var walk := _label(String(row["walk"]), sub_ink, HudArmyVocab.SMALL_FONT_SIZE)
	walk.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	inner.add_child(walk)
	margin.add_child(inner)
	holder.add_child(margin)
	if not off:
		button.pressed.connect(func() -> void: on_pick.call(band_id))
	return holder
