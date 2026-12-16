class_name FactionWorkView
extends RefCounted

## **THE FACTION PAGE'S WORK-ZONE LEAD BLOCKS** (`.claude/rules/client/band-city-panel.md`): the HANDS block, then the NEEDS YOU
## and BUILDING NOW sections. All `static`, all handed what they draw: the controller reads the models (`HudBandLaborState`,
## `AttentionController`, the work board's own strips) and this layer only lays them out, so it re-derives nothing.

## `hands` is `{rows, building, idle}` summed over the bands; `food_net` the sum of each band's `band_net_food`.
## Returns the head, the bar, its key and the food line, each one block of the zone's column.
static func build_hands_blocks(hands: Dictionary, food_net: float, sources: int) -> Array[Control]:
	var rows := int(hands["rows"])
	var building := int(hands["building"])
	var idle := int(hands["idle"])
	var total := rows + building + idle
	var head := HudWidgets.zone_head(HudFactionWorkVocab.HANDS_HEAD, str(total))
	FlowColumns.keep_with_next(head)
	var tip := HudFactionWorkVocab.HANDS_BAR_TIP_FORMAT % [total, rows, building, idle]
	var segments: Array = []
	for part in [[rows, HudStyle.HEALTHY], [building, HudStyle.READY], [idle, HudStyle.WARN]]:
		if int(part[0]) > 0:
			segments.append({"count": int(part[0]), "color": part[1], "tooltip": tip})
	if segments.is_empty():
		segments.append({"count": 1, "color": HudStyle.LINE, "tooltip": tip})
	var bar := HudWidgets.build_composition_bar(segments)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.set_meta(HudFactionWorkVocab.HANDS_BAR_META, hands)
	FlowColumns.keep_with_next(bar)
	var key := HFlowContainer.new()
	key.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	key.add_theme_constant_override("h_separation", HudFactionWorkVocab.KEY_SEPARATION)
	key.set_meta(HudFactionWorkVocab.HANDS_KEY_META, true)
	key.add_child(_key_chip(HudStyle.HEALTHY, HudFactionWorkVocab.HANDS_KEY_ROWS_FORMAT % rows, HudStyle.INK_DIM))
	key.add_child(_key_chip(HudStyle.READY, HudFactionWorkVocab.HANDS_KEY_BUILDING_FORMAT % building, HudStyle.INK_DIM))
	key.add_child(_key_chip(HudStyle.WARN, HudFactionWorkVocab.HANDS_KEY_IDLE_FORMAT % idle,
		HudStyle.WARN if idle > 0 else HudStyle.INK_DIM))
	FlowColumns.keep_with_next(key)
	var food := Label.new()
	food.text = HudFactionWorkVocab.FOOD_LINE_FORMAT % [SourceForecast.format_signed(food_net),
		HudFactionWorkVocab.SOURCES_ONE if sources == 1 else HudFactionWorkVocab.SOURCES_FORMAT % sources]
	food.add_theme_font_size_override("font_size", HudFactionWorkVocab.LINE_FONT_SIZE)
	food.add_theme_color_override("font_color", HudStyle.DANGER if food_net < 0.0 else HudStyle.INK_DIM)
	food.set_meta(HudFactionWorkVocab.FOOD_LINE_META, food_net)
	var out: Array[Control] = [head, bar, key, food]
	return out

static func _key_chip(swatch_color: Color, text: String, ink: Color) -> HBoxContainer:
	var chip := HBoxContainer.new()
	chip.add_theme_constant_override("separation", HudFactionWorkVocab.KEY_SWATCH_SEPARATION)
	var swatch := ColorRect.new()
	swatch.color = swatch_color
	swatch.custom_minimum_size = HudWidgets.COMPOSITION_SWATCH_SIZE
	swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(swatch)
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", HudFactionWorkVocab.LINE_FONT_SIZE)
	label.add_theme_color_override("font_color", ink)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(label)
	return chip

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
		var glyph := Label.new()
		glyph.text = SymbolSprites.WARN_GLYPH
		glyph.add_theme_font_size_override("font_size", HudFactionWorkVocab.NEEDS_GLYPH_FONT_SIZE)
		glyph.add_theme_color_override("font_color", FactionRollup.severity_color(String(data["severity"])))
		glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
		line.add_child(glyph)
		line.add_child(_text(String(data["label"]), HudFactionWorkVocab.ROW_FONT_SIZE, HudStyle.INK, true))
		var names_band: bool = String(data["label"]).contains(String(data["band_name"])) \
			or String(data["label"]).contains(String(data["plain_name"]))
		if jumpable:
			line.add_child(_text(HudFactionWorkVocab.BAND_JUMP_BARE if names_band
				else HudFactionWorkVocab.BAND_JUMP_FORMAT % String(data["band_name"]),
				HudFactionWorkVocab.ROW_FONT_SIZE, HudStyle.READY, false))
		row.add_child(line)
		out.append(row)
	return out

## **BUILDING NOW**: `rows` is `[{band_name, entity, tail, verb, subject, progress, builders, turns, texture, glyph}]`, already sorted (`turns` 0 where the source row carries no estimate).
static func build_building_blocks(rows: Array, collapsed: bool, on_fold: Callable, on_pick: Callable) -> Array[Control]:
	var out: Array[Control] = []
	if rows.is_empty():
		return out
	out.append(section_head(HudFactionWorkVocab.BUILDING_HEAD, rows.size(), collapsed, on_fold, HudStyle.INK_DIM,
		HudFactionWorkVocab.BUILDING_META))
	if collapsed:
		return out
	for i in range(rows.size()):
		var data: Dictionary = rows[i]
		var builders := int(data["builders"])
		var percent := int(round(float(data["progress"]) * 100.0))
		var row := _clickable_row(HudFactionWorkVocab.BUILDING_ROW_META, i,
			HudFactionWorkVocab.BUILD_ROW_TIP_FORMAT % [data["verb"], data["subject"], percent, data["band_name"]],
			func() -> void: on_pick.call(data))
		var body := HBoxContainer.new()
		body.add_theme_constant_override("separation", HudFactionWorkVocab.ROW_SEPARATION)
		body.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var icon := HudWidgets.build_marker_icon(data["texture"] as Texture2D, String(data["glyph"]),
			HudFactionWorkVocab.BUILD_ICON_BOX, HudFactionWorkVocab.ROW_FONT_SIZE)
		icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		body.add_child(icon)
		var column := VBoxContainer.new()
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		column.add_theme_constant_override("separation", HudFactionWorkVocab.BLOCK_SEPARATION)
		column.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var title := HBoxContainer.new()
		title.add_theme_constant_override("separation", HudFactionWorkVocab.ROW_SEPARATION)
		title.mouse_filter = Control.MOUSE_FILTER_IGNORE
		title.add_child(_text(String(data["verb"]), HudFactionWorkVocab.ROW_FONT_SIZE, HudStyle.INK, false))
		title.add_child(_text(String(data["subject"]), HudFactionWorkVocab.ROW_FONT_SIZE, HudStyle.INK_DIM, true))
		column.add_child(title)
		column.add_child(TribePage._settlement_bar(float(data["progress"]), false))
		var foot := HBoxContainer.new()
		foot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		foot.add_child(_text(String(data["band_name"]), HudFactionWorkVocab.ROW_SUB_FONT_SIZE, HudStyle.READY, true))
		var turns := int(data["turns"])
		var crew_text := HudFactionWorkVocab.BUILD_NO_HANDS
		if builders > 0:
			crew_text = HudFactionWorkVocab.BUILD_CREW_FORMAT % builders
			if turns > 0:
				crew_text = (HudFactionWorkVocab.BUILD_CREW_TURNS_ONE_FORMAT % builders if turns == 1
					else HudFactionWorkVocab.BUILD_CREW_TURNS_FORMAT % [builders, turns])
		foot.add_child(_text(crew_text, HudFactionWorkVocab.ROW_SUB_FONT_SIZE,
			HudStyle.INK_DIM if builders > 0 else HudStyle.WARN, false))
		column.add_child(foot)
		body.add_child(column)
		row.add_child(body)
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
