class_name VitalsIssueCard

## **THE ISSUE CARD** (#1008) -- one bordered box per issue at the top of a vitals row's popover: tone
## icon, title, figure right-aligned in the tone colour, then optionally a split bar with its legend,
## factor gauges, a pip row, chips and action buttons. Titles, figures and short labels only -- no
## sentences. All-static; `on_action(action: StringName)` is called when a button is pressed.

static func build(issue: Dictionary, on_action: Callable) -> Control:
	var tone := String(issue.get(HudVitalsVocab.KEY_TONE, HudVitalsVocab.TONE_INFO))
	var tone_color := VitalsIssues.tone_color(tone)
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", HudStyle.vitals_issue_card_stylebox(tone_color))
	card.set_meta("vitals_issue_tone", tone)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", HudVitalsVocab.CARD_SPACING)
	card.add_child(box)
	box.add_child(_header(issue, tone, tone_color))
	var bar: Array = issue.get(HudVitalsVocab.KEY_BAR, [])
	if not bar.is_empty():
		box.add_child(VitalsIssueGraph.bar(bar))
		box.add_child(_legend(bar))
	for factor in issue.get(HudVitalsVocab.KEY_FACTORS, []):
		box.add_child(_gauge_row(factor, tone_color))
	var pips: Dictionary = issue.get(HudVitalsVocab.KEY_PIPS, {})
	if not pips.is_empty():
		box.add_child(_pip_line(pips, tone_color))
	var chips: Array = issue.get(HudVitalsVocab.KEY_CHIPS, [])
	if not chips.is_empty():
		box.add_child(_chip_row(chips))
	var actions: Array = issue.get(HudVitalsVocab.KEY_ACTIONS, [])
	if not actions.is_empty():
		box.add_child(_action_row(actions, on_action))
	return card

static func _label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label

static func _header(issue: Dictionary, tone: String, tone_color: Color) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudVitalsVocab.CARD_SPACING)
	var icon := SymbolSprites.symbol_rect(VitalsIssues.tone_symbol(tone), HudVitalsVocab.CARD_ICON_PX, tone_color)
	if icon != null:
		row.add_child(icon)
	var title := _label(String(issue.get(HudVitalsVocab.KEY_TITLE, "")), HudVitalsVocab.CARD_TITLE_FONT_SIZE, HudStyle.INK)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(title)
	var figure := _label(String(issue.get(HudVitalsVocab.KEY_FIGURE, "")), HudVitalsVocab.CARD_TITLE_FONT_SIZE, tone_color)
	figure.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(figure)
	return row

## Small colour squares and their labels under the split bar.
static func _legend(bar: Array) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudVitalsVocab.CARD_SPACING)
	for seg in bar:
		var item := HBoxContainer.new()
		item.add_theme_constant_override("separation", HudVitalsVocab.PIP_GAP)
		var swatch := ColorRect.new()
		swatch.color = seg[HudVitalsVocab.KEY_COLOR]
		swatch.custom_minimum_size = Vector2(HudVitalsVocab.LEGEND_SWATCH_PX, HudVitalsVocab.LEGEND_SWATCH_PX)
		swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
		item.add_child(swatch)
		item.add_child(_label(String(seg[HudVitalsVocab.KEY_LABEL]), HudVitalsVocab.CARD_BODY_FONT_SIZE, HudStyle.INK_DIM))
		row.add_child(item)
	return row

static func _gauge_row(factor: Dictionary, tone_color: Color) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudVitalsVocab.CARD_SPACING)
	var name := _label(String(factor[HudVitalsVocab.KEY_LABEL]), HudVitalsVocab.CARD_BODY_FONT_SIZE, HudStyle.INK_DIM)
	name.custom_minimum_size = Vector2(HudVitalsVocab.GAUGE_LABEL_WIDTH, 0.0)
	row.add_child(name)
	row.add_child(VitalsIssueGraph.gauge(float(factor[HudVitalsVocab.KEY_SHARE]), tone_color))
	var value := _label(String(factor[HudVitalsVocab.KEY_VALUE_TEXT]), HudVitalsVocab.CARD_BODY_FONT_SIZE, HudStyle.INK)
	value.custom_minimum_size = Vector2(HudVitalsVocab.GAUGE_VALUE_WIDTH, 0.0)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(value)
	return row

static func _pip_line(pips: Dictionary, tone_color: Color) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudVitalsVocab.CARD_SPACING)
	row.add_child(VitalsIssueGraph.pip_row(pips, tone_color))
	row.add_child(_label(String(pips.get(HudVitalsVocab.KEY_LABEL, "")), HudVitalsVocab.CARD_BODY_FONT_SIZE, HudStyle.INK_DIM))
	return row

## Rounded outline pills with a colour dot.
static func _chip_row(chips: Array) -> Control:
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", HudVitalsVocab.CARD_SPACING)
	row.add_theme_constant_override("v_separation", HudVitalsVocab.CARD_SPACING)
	for chip in chips:
		var color: Color = chip[HudVitalsVocab.KEY_COLOR]
		var pill := PanelContainer.new()
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0, 0, 0, 0)
		sb.set_corner_radius_all(HudVitalsVocab.CHIP_RADIUS)
		sb.set_border_width_all(1)
		sb.border_color = HudStyle.LINE
		sb.content_margin_left = HudStyle.VITALS_CARD_PAD_H
		sb.content_margin_right = HudStyle.VITALS_CARD_PAD_H
		sb.content_margin_top = 2
		sb.content_margin_bottom = 2
		pill.add_theme_stylebox_override("panel", sb)
		var inner := HBoxContainer.new()
		inner.add_theme_constant_override("separation", HudVitalsVocab.CARD_SPACING)
		var dot := ColorRect.new()
		dot.color = color
		dot.custom_minimum_size = Vector2(HudVitalsVocab.CHIP_DOT_PX, HudVitalsVocab.CHIP_DOT_PX)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		inner.add_child(dot)
		inner.add_child(_label(String(chip[HudVitalsVocab.KEY_TEXT]), HudVitalsVocab.CARD_BODY_FONT_SIZE, HudStyle.INK))
		pill.add_child(inner)
		row.add_child(pill)
	return row

static func _action_row(actions: Array, on_action: Callable) -> Control:
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", HudVitalsVocab.CARD_SPACING)
	row.add_theme_constant_override("v_separation", HudVitalsVocab.CARD_SPACING)
	for action in actions:
		var btn := Button.new()
		btn.text = String(action[HudVitalsVocab.KEY_LABEL])
		btn.focus_mode = Control.FOCUS_NONE
		HudStyle.apply_button(btn, "primary" if bool(action.get(HudVitalsVocab.KEY_PRIMARY, false)) else "ghost")
		var id: StringName = action[HudVitalsVocab.KEY_ACTION]
		btn.pressed.connect(func() -> void: on_action.call(id))
		btn.set_meta("vitals_issue_action", id)
		row.add_child(btn)
	return row
