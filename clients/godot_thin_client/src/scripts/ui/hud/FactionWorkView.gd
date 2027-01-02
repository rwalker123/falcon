class_name FactionWorkView
extends RefCounted

## **THE FACTION PAGE'S WORK-ZONE LEAD BLOCKS** (`.claude/rules/client/band-city-panel.md`): the HANDS block, then the NEEDS YOU
## and BUILDING NOW sections. All `static`, all handed what they draw: the controller reads the models (`HudBandLaborState`,
## `AttentionController`, the work board's own strips) and this layer only lays them out, so it re-derives nothing.


## A collapsible section's head: the fold (the Work sections' own `TribePage.build_fold_button`), the title, a count on the right.
static func section_head(title: String, count: int, collapsed: bool, on_fold: Callable, ink: Color,
		meta: StringName) -> HBoxContainer:
	var head := HudWidgets.zone_head(title, str(count), null, ink)
	var fold := TribePage.build_fold_button(not collapsed,
		HudFactionWorkVocab.SECTION_CLOSED_TIP if collapsed else HudFactionWorkVocab.SECTION_OPEN_TIP, on_fold)
	head.add_child(fold)
	head.move_child(fold, 0)
	(head.get_child(1) as Label).add_theme_color_override("font_color", ink)
	head.set_meta(meta, collapsed)
	if not collapsed:
		FlowColumns.keep_with_next(head)
	return head

## **NEEDS YOU**: `rows` is `[{severity, label, band_name, plain_name, entity, tail, jumpable}]`, one per attention entry. `[]` when none.
static func build_needs_blocks(rows: Array, collapsed: bool, on_fold: Callable, on_pick: Callable) -> Array[Control]:
	var out: Array[Control] = []
	if rows.is_empty():
		return out
	out.append(section_head(HudFactionWorkVocab.NEEDS_HEAD, rows.size(), collapsed, on_fold, HudStyle.WARN,
		HudFactionWorkVocab.NEEDS_META))
	if collapsed:
		return out
	for i in range(rows.size()):
		var data: Dictionary = rows[i]
		# An entry no band can be resolved for (a land alert on a patch nobody works) has nowhere to jump to: plain text.
		var jumpable := bool(data["jumpable"])
		var row := _clickable_row(HudFactionWorkVocab.NEEDS_ROW_META, i,
			HudFactionWorkVocab.NEEDS_ROW_TIP_FORMAT % String(data["band_name"]), func() -> void: on_pick.call(data)) \
			if jumpable else _plain_row(HudFactionWorkVocab.NEEDS_ROW_META, i)
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", HudFactionWorkVocab.ROW_SEPARATION)
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		line.add_child(_text(String(data["label"]),
			HudFactionWorkVocab.ROW_FONT_SIZE, FactionRollup.severity_color(String(data["severity"])), true))
		var names_band: bool = String(data["label"]).contains(String(data["band_name"])) \
			or String(data["label"]).contains(String(data["plain_name"]))
		if jumpable:
			line.add_child(_text(HudFactionWorkVocab.BAND_JUMP_BARE if names_band
				else HudFactionWorkVocab.BAND_JUMP_FORMAT % String(data["band_name"]),
				HudFactionWorkVocab.ROW_FONT_SIZE, HudStyle.READY, false))
		row.add_child(line)
		out.append(row)
	return out


static func _text(text: String, size: int, ink: Color, expand: bool) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", ink)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if expand:
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.clip_text = true
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return label

## One whole-row click target in the work rows' own surface (`HudStyle.work_row_stylebox`).
static func _plain_row(meta: StringName, index: int) -> PanelContainer:
	var row := PanelContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_stylebox_override("panel", HudStyle.work_row_stylebox(false))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.set_meta(meta, index)
	return row

static func _clickable_row(meta: StringName, index: int, tip: String, on_press: Callable) -> PanelContainer:
	var row := PanelContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_stylebox_override("panel", HudStyle.work_row_stylebox(false))
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	row.tooltip_text = tip
	row.set_meta(meta, index)
	row.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			on_press.call())
	return row
