class_name ProductionOrderRow
extends RefCounted

## **THE ROWS of a band's bench** — an order, a kit order, a part of a kit and a kit in use are all drawn by `line`,
## one closed line in fixed columns that align down the whole list (a Make-next suggestion is `suggestion_line`):
##
##   caret | state dot | icon | name (+ chips) | bar | `made of total` | up | remove
##
## A column a row has nothing for keeps its slot, so no column ever shifts; the name takes the spare width. All-`static`; the callers hand in a
## `spec` Dictionary and the width `level` (`level_for`): narrow panels drop the bar first, then the icon, never the
## name, the count or the buttons.
##
## `spec` keys (all optional): `key` (the row's identity, for a harness), `caret` (`CARET_*`), `dot` (a
## `ProductionStates` state), `icon` (Texture2D), `name`, `name_ink`, `indent`, `chips` (Array of Control),
## `name_tip`, `bar` (0..1, absent = no bar), `bar_ink`, `bar_tip`, `count`, `dot_tip`,
## `inset` (how far the whole row is set in under its group heading, given up by the name column),
## `grip` (true = the far-left drag grip is drawn), `up` / `remove` (a ready Button, absent = an empty slot), `action` (one Control standing in for both button
## slots), `dim` (alpha).

const CARET_NONE := 0
const CARET_CLOSED := 1
const CARET_OPEN := 2

## What a status line is: the sim's refusal, the shortage forecast, or the state in words.
const LINE_REASON := &"reason"
const LINE_FORECAST := &"forecast"
const LINE_STATE := &"state"

## The widest set of columns whose fixed parts and least status fit `width`; the narrowest when none does.
static func level_for(width: float) -> int:
	for level in [HudProductionVocab.ROW_LEVEL_FULL, HudProductionVocab.ROW_LEVEL_NO_BAR]:
		if width >= min_width(level):
			return level
	return HudProductionVocab.ROW_LEVEL_COMPACT

static func name_width(level: int) -> float:
	match level:
		HudProductionVocab.ROW_LEVEL_FULL:
			return HudProductionVocab.ROW_NAME_FULL
		HudProductionVocab.ROW_LEVEL_NO_BAR:
			return HudProductionVocab.ROW_NAME_NO_BAR
	return HudProductionVocab.ROW_NAME_COMPACT

## The name column in a row `row_width` wide: its level's least, and everything the fixed columns leave.
static func name_room(level: int, row_width: float) -> float:
	return name_width(level) + maxf(row_width - min_width(level), 0.0)

static func has_bar(level: int) -> bool:
	return level == HudProductionVocab.ROW_LEVEL_FULL

static func has_icon(level: int) -> bool:
	return level != HudProductionVocab.ROW_LEVEL_COMPACT

static func separation(level: int) -> int:
	return HudProductionVocab.ROW_SEPARATION_COMPACT if level == HudProductionVocab.ROW_LEVEL_COMPACT \
		else HudProductionVocab.ROW_SEPARATION

## The width of the ↑ slot and of the ✕ slot.
static func button_slot(level: int) -> float:
	return HudProductionVocab.ROW_BUTTON_SLOT_COMPACT if level == HudProductionVocab.ROW_LEVEL_COMPACT \
		else HudProductionVocab.ROW_BUTTON_SLOT

## The content width a level needs.
static func min_width(level: int) -> float:
	var widths: Array[float] = [HudProductionVocab.ROW_GRIP_WIDTH, HudProductionVocab.ROW_CARET_WIDTH, HudProductionVocab.STATE_DOT_TARGET,
		name_width(level), count_width(),
		button_slot(level), button_slot(level)]
	if has_icon(level):
		widths.append(HudProductionVocab.ROW_ICON_SIZE)
	if has_bar(level):
		widths.append(HudProductionVocab.ROW_BAR_WIDTH)
	var total := 0.0
	for width in widths:
		total += width
	return total + float(widths.size() - 1) * float(separation(level))

## The size a control asks for once it is in the tree: theme fonts and styles resolve there, and off the tree they
## measure smaller. The probe is freed.
static func _measured_in_tree(probe: Control) -> Vector2:
	var root := (Engine.get_main_loop() as SceneTree).root
	root.add_child(probe)
	var asked := probe.get_combined_minimum_size()
	root.remove_child(probe)
	probe.free()
	return asked

## The words between a count's buttons: wide enough for the widest figures, measured once from the font they are drawn
## in, so no count ever moves a button.
static var _count_words_width: float = -1.0

static func count_words_width() -> float:
	if _count_words_width < 0.0:
		_count_words_width = ceilf(_measured_in_tree(ProductionWidgets.label(HudProductionVocab.ROW_COUNT_WIDEST,
			HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK)).x)
	return _count_words_width

## The count column: both buttons, the gaps beside them and the words between.
static func count_width() -> float:
	return 2.0 * step_button_width() + 2.0 * float(HudProductionVocab.ROW_STEPPER_SEPARATION) + count_words_width()

## A stepper button for a row's count column.
static func step_button(glyph: String, tooltip: String) -> Button:
	var button := ProductionWidgets.glyph_button(glyph, tooltip, Callable())
	button.custom_minimum_size = Vector2.ONE * HudProductionVocab.ROW_STEPPER_BUTTON
	return button

static var _step_button_width: float = -1.0

## How wide a stepper button really draws: its glyph and style can ask for more than `ROW_STEPPER_BUTTON`.
static func step_button_width() -> float:
	if _step_button_width < 0.0:
		var probe := step_button(HudCraftingVocab.ORDER_COUNT_INCREMENT, "")
		_step_button_width = _measured_in_tree(probe).x
	return _step_button_width

## The width the buttons' two slots (and an `action`) take together.
static func action_width(level: int) -> float:
	return button_slot(level) * 2.0 + float(separation(level))

## The closed row. `on_press` (invalid = a row that does not open) is called when the row, not one of its buttons,
## is pressed. A spec with `part` true is a part of a kit: the WHOLE row shifts right by `ROW_PART_INDENT`, taken
## out of the name column, with a guide line down the left.
static func line(spec: Dictionary, level: int, on_press: Callable, row_width: float = 0.0) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", separation(level))
	row.custom_minimum_size.y = HudProductionVocab.ORDER_ROW_HEIGHT
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	var part := bool(spec.get("part", false))
	var grip := ProductionGrip.new() if bool(spec.get("grip", false)) else null
	row.add_child(_slot(HudProductionVocab.CELL_GRIP, HudProductionVocab.ROW_GRIP_WIDTH, grip))
	if part:
		row.add_child(_guide(separation(level)))
	row.add_child(_caret(int(spec.get("caret", CARET_NONE))))
	row.add_child(_dot(spec.get("dot", &""), String(spec.get("dot_tip", ""))))
	if has_icon(level):
		row.add_child(_icon(spec.get("icon", null)))
	var plan := _plan(spec, level, part, row_width)
	row.add_child(_name(spec, level, part, plan))
	if has_bar(level):
		row.add_child(_bar(spec))
	row.add_child(_count(spec))
	if spec.has("action"):
		var slot := _slot(HudProductionVocab.CELL_UP, action_width(level), spec["action"])
		row.add_child(slot)
	else:
		row.add_child(_slot(HudProductionVocab.CELL_UP, button_slot(level), spec.get("up", null)))
		row.add_child(_slot(HudProductionVocab.CELL_REMOVE, button_slot(level), spec.get("remove", null)))
	var dim := float(spec.get("dim", 1.0))
	if dim < 1.0:
		row.modulate.a = dim
	var shown: Control = row
	if bool(plan["stack_marks"]):
		var stacked := VBoxContainer.new()
		stacked.add_theme_constant_override("separation", 0)
		stacked.mouse_filter = Control.MOUSE_FILTER_PASS
		stacked.add_child(row)
		stacked.add_child(_second_line(spec, level, part))
		shown = stacked
	if on_press.is_valid():
		shown = ProductionWidgets.hover_row(shown, on_press)
		shown.tooltip_text = String(spec.get("row_tip", ""))
		if grip != null:
			shown.mouse_entered.connect(func() -> void: grip.set_lit(true))
			shown.mouse_exited.connect(func() -> void: grip.set_lit(false))
	shown.set_meta(HudProductionVocab.ROW_KEY_META, String(spec.get("key", "")))
	return shown

## **A MAKE-NEXT ROW**: the icon at the left edge, then the name (and chips) with the reason ALWAYS on its own line
## under it, and `action` at the right edge. `spec` keys as `line`: `key`, `icon`, `name`, `chips`, `status`,
## `status_ink`, `status_tip`, `action`, `dim`.
static func suggestion_line(spec: Dictionary, level: int) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", separation(level))
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	var icon := _icon(spec.get("icon", null))
	icon.custom_minimum_size.y = HudProductionVocab.ROW_ICON_SIZE
	icon.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(icon)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 0)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	column.mouse_filter = Control.MOUSE_FILTER_PASS
	var name_cell := MarginContainer.new()
	name_cell.mouse_filter = Control.MOUSE_FILTER_PASS
	name_cell.set_meta(HudProductionVocab.ROW_CELL_META, HudProductionVocab.CELL_NAME)
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", separation(level))
	flow.add_theme_constant_override("v_separation", 0)
	flow.mouse_filter = Control.MOUSE_FILTER_PASS
	var words := ProductionWidgets.label(String(spec.get("name", "")), HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK)
	words.custom_minimum_size.y = HudProductionVocab.ROW_ICON_SIZE
	words.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	words.mouse_filter = Control.MOUSE_FILTER_PASS
	flow.add_child(words)
	for chip in spec.get("chips", []):
		(chip as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER
		flow.add_child(chip)
	name_cell.add_child(flow)
	column.add_child(name_cell)
	var reason := ProductionWidgets.note(String(spec.get("status", "")), spec.get("status_ink", HudStyle.INK_DIM))
	reason.mouse_filter = Control.MOUSE_FILTER_PASS
	reason.tooltip_text = String(spec.get("status_tip", spec.get("status", "")))
	reason.set_meta(HudProductionVocab.ROW_CELL_META, HudProductionVocab.CELL_STATUS)
	column.add_child(reason)
	row.add_child(column)
	var action: Control = spec["action"]
	action.set_meta(HudProductionVocab.ROW_CELL_META, HudProductionVocab.CELL_UP)
	row.add_child(action)
	var dim := float(spec.get("dim", 1.0))
	if dim < 1.0:
		row.modulate.a = dim
	row.set_meta(HudProductionVocab.ROW_KEY_META, String(spec.get("key", "")))
	return row

## The leading cell of a part's row: the indent, with the guide line down its middle so neighbouring parts and
## their kit read as one joined run.
static func _guide(gap: int) -> Control:
	var cell := Control.new()
	# The row's gap after it makes up the rest of the indent.
	cell.custom_minimum_size = Vector2(HudProductionVocab.ROW_PART_INDENT - float(gap), 0.0)
	cell.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	cell.size_flags_vertical = Control.SIZE_FILL
	cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.set_meta(HudProductionVocab.ROW_CELL_META, HudProductionVocab.CELL_GUIDE)
	var guide := ColorRect.new()
	guide.color = HudStyle.LINE
	guide.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	guide.offset_left = HudProductionVocab.ROW_CARET_WIDTH * 0.5
	guide.offset_right = guide.offset_left + HudProductionVocab.ROW_GUIDE_WIDTH
	guide.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.add_child(guide)
	return cell

## **THE BLOCK AN OPEN ROW SITS IN**, and everything it reveals: a lighter wash and a coloured left edge, with a
## little space above and below. A closed row goes through the same box with the wash and edge clear and no
## space, so every row's content keeps one x.
static func block(content: Control, open: bool) -> Control:
	var panel := PanelContainer.new()
	var box := StyleBoxFlat.new()
	box.bg_color = Color(HudStyle.SIGNAL, HudProductionVocab.OPEN_BLOCK_FILL_ALPHA) if open else Color(0.0, 0.0, 0.0, 0.0)
	box.border_color = HudStyle.SIGNAL if open else Color(0.0, 0.0, 0.0, 0.0)
	box.border_width_left = HudProductionVocab.OPEN_BLOCK_EDGE_WIDTH
	# The edge is drawn in the group's indent, clear of the grip, so it takes no layout room and every column keeps its x.
	box.content_margin_left = 0.0
	box.expand_margin_left = HudProductionVocab.OPEN_BLOCK_REACH
	box.content_margin_top = float(HudProductionVocab.OPEN_BLOCK_PAD_V) if open else 0.0
	box.content_margin_bottom = float(HudProductionVocab.OPEN_BLOCK_PAD_V) if open else 0.0
	panel.add_theme_stylebox_override("panel", box)
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	panel.add_child(content)
	if open:
		panel.set_meta(HudProductionVocab.OPEN_BLOCK_META, true)
	return panel

## A fixed-width cell. The content sits centred in it and never moves the columns after it.
static func _slot(cell: String, width: float, content: Variant) -> Control:
	var slot := CenterContainer.new()
	slot.custom_minimum_size = Vector2(width, 0.0)
	slot.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	slot.size_flags_vertical = Control.SIZE_FILL
	slot.mouse_filter = Control.MOUSE_FILTER_PASS
	slot.set_meta(HudProductionVocab.ROW_CELL_META, cell)
	if content is Control:
		slot.add_child(content)
	return slot

static func _caret(state: int) -> Control:
	var mark: Control = null
	if state != CARET_NONE:
		mark = ProductionWidgets.label(
			HudProductionVocab.ROW_CARET_OPEN if state == CARET_OPEN else HudProductionVocab.ROW_CARET_CLOSED,
			HudProductionVocab.ROW_CARET_FONT_SIZE, HudStyle.INK if state == CARET_OPEN else HudStyle.INK_DIM)
		mark.mouse_filter = Control.MOUSE_FILTER_PASS
		mark.tooltip_text = HudProductionVocab.ROW_CARET_TOOLTIP
	return _slot(HudProductionVocab.CELL_CARET, HudProductionVocab.ROW_CARET_WIDTH, mark)

static func _dot(state: Variant, tip: String) -> Control:
	var dot: Control = null
	if state is StringName and state != &"":
		dot = ProductionWidgets.state_dot(state, tip)
		dot.mouse_filter = Control.MOUSE_FILTER_PASS
	return _slot(HudProductionVocab.CELL_DOT, HudProductionVocab.STATE_DOT_TARGET, dot)

static func _icon(texture: Variant) -> Control:
	var art: Control = null
	if texture is Texture2D:
		var rect := TextureRect.new()
		rect.texture = texture
		rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		rect.custom_minimum_size = Vector2.ONE * HudProductionVocab.ROW_ICON_SIZE
		rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		art = rect
	return _slot(HudProductionVocab.CELL_ICON, HudProductionVocab.ROW_ICON_SIZE, art)

## The name and its chips, clipped to the column that takes what the fixed ones leave.
static func _name(spec: Dictionary, level: int, part: bool, plan: Dictionary) -> Control:
	var cell := Control.new()
	# The row's inset and a part's indent are taken out of the name column, so every column after it stays where it is.
	var width := name_width(level) - float(spec.get("inset", 0.0)) - (HudProductionVocab.ROW_PART_INDENT if part else 0.0)
	cell.custom_minimum_size = Vector2(width, 0.0)
	cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cell.size_flags_vertical = Control.SIZE_FILL
	cell.clip_contents = true
	cell.mouse_filter = Control.MOUSE_FILTER_PASS
	cell.tooltip_text = String(spec.get("name_tip", ""))
	cell.set_meta(HudProductionVocab.ROW_CELL_META, HudProductionVocab.CELL_NAME)
	var inner := HBoxContainer.new()
	inner.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	inner.add_theme_constant_override("separation", separation(level))
	inner.mouse_filter = Control.MOUSE_FILTER_PASS
	var words := ProductionWidgets.label(String(spec.get("name", "")), HudProductionVocab.BODY_FONT_SIZE,
		spec.get("name_ink", HudStyle.INK))
	words.clip_text = true
	words.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	words.custom_minimum_size = Vector2.ZERO
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	words.mouse_filter = Control.MOUSE_FILTER_PASS
	words.tooltip_text = String(spec.get("name_tip", ""))
	if words.tooltip_text == "" and bool(plan["name_trimmed"]):
		words.tooltip_text = words.text
	if bool(spec.get("open", false)):
		# The open row's name reads heavier.
		var heavy := FontVariation.new()
		heavy.base_font = words.get_theme_font("font")
		heavy.variation_embolden = HudProductionVocab.ROW_OPEN_EMBOLDEN
		words.add_theme_font_override("font", heavy)
	inner.add_child(words)
	if not bool(plan["stack_marks"]):
		for chip in spec.get("chips", []):
			(chip as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER
			inner.add_child(chip)
	cell.add_child(inner)
	return cell

static func _bar(spec: Dictionary) -> Control:
	var content: Control = null
	if spec.has("bar"):
		var bar := ProductionWidgets.bar(float(spec["bar"]), spec.get("bar_ink", HudStyle.SIGNAL), HudProductionVocab.BAR_HEIGHT)
		bar.custom_minimum_size.x = HudProductionVocab.ROW_BAR_WIDTH
		bar.mouse_filter = Control.MOUSE_FILTER_PASS
		bar.tooltip_text = String(spec.get("bar_tip", ""))
		content = bar
	return _slot(HudProductionVocab.CELL_BAR, HudProductionVocab.ROW_BAR_WIDTH, content)

## The count: `- 0 of 13 +` when the spec carries a stepper (`minus`, `plus` buttons and the `step` they count:
## `{key, count, least, format, stepped}`), else the plain `0 of 3`.
static func _count(spec: Dictionary) -> Control:
	var text := String(spec.get("count", ""))
	var content: Control = null
	if text != "":
		var words := ProductionWidgets.label(text, HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK)
		words.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		words.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if spec.has("count_tip"):
			words.mouse_filter = Control.MOUSE_FILTER_PASS
			words.tooltip_text = String(spec["count_tip"])
		if spec.has("plus"):
			var line := HBoxContainer.new()
			line.add_theme_constant_override("separation", HudProductionVocab.ROW_STEPPER_SEPARATION)
			line.mouse_filter = Control.MOUSE_FILTER_PASS
			line.add_child(spec["minus"])
			# One width for every figure, so the buttons stand where they stood as the digits grow.
			words.custom_minimum_size.x = count_words_width()
			words.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			line.add_child(words)
			line.add_child(spec["plus"])
			# A line drawn only to be measured or looked at counts nothing.
			if spec.has("step"):
				var step: Dictionary = spec["step"]
				ProductionWidgets.bind_count(spec["minus"], spec["plus"], String(step["key"]), int(step["count"]),
					int(step["least"]), words, step["format"], step["stepped"])
			content = line
		else:
			content = words
	var slot := _slot(HudProductionVocab.CELL_COUNT, count_width(), content)
	return slot

# ---- the second line ---------------------------------------------------------------------------------------------

## The width a control asks for once it is in the tree, the control kept (unlike `_measured_in_tree`).
static func _asked_width(node: Control) -> float:
	var root := (Engine.get_main_loop() as SceneTree).root
	root.add_child(node)
	var asked := node.get_combined_minimum_size().x
	root.remove_child(node)
	return asked

static func _words_width(text: String, font_size: int) -> float:
	var probe := ProductionWidgets.label(text, font_size, HudStyle.INK)
	var asked := _measured_in_tree(probe).x
	return asked

## **WHERE THE MARKS GO**, decided by measured text. An item's name is never trimmed or pushed out by its marks:
## when the name and every chip fit the name column they stay on its line; when they do not, ALL the chips go on a
## second line under the name. `{stack_marks, name_trimmed}`.
static func _plan(spec: Dictionary, level: int, part: bool, row_width: float) -> Dictionary:
	var width := name_room(level, row_width) - float(spec.get("inset", 0.0)) \
		- (HudProductionVocab.ROW_PART_INDENT if part else 0.0)
	var name_text := String(spec.get("name", ""))
	var name_w := _words_width(name_text, HudProductionVocab.BODY_FONT_SIZE)
	var chips: Array = spec.get("chips", [])
	var stack_marks := false
	if not chips.is_empty():
		var used := name_w
		for chip in chips:
			used += _asked_width(chip as Control) + float(separation(level))
		stack_marks = used > width
	return {"stack_marks": stack_marks, "name_trimmed": stack_marks or name_w > width}

## The cells ahead of the name, as one width: the second line starts at the name's left edge.
static func _lead_width(level: int, part: bool) -> float:
	var widths: Array[float] = [HudProductionVocab.ROW_GRIP_WIDTH]
	if part:
		widths.append(HudProductionVocab.ROW_PART_INDENT - float(separation(level)))
	widths.append(HudProductionVocab.ROW_CARET_WIDTH)
	widths.append(HudProductionVocab.STATE_DOT_TARGET)
	if has_icon(level):
		widths.append(HudProductionVocab.ROW_ICON_SIZE)
	var total := 0.0
	for width in widths:
		total += width
	return total + float(widths.size()) * float(separation(level))

## The chips, under the name, from its left edge to the row's buttons. A flow, so a line too long for the room wraps
## instead of running over the buttons.
static func _second_line(spec: Dictionary, level: int, part: bool) -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 0)
	line.mouse_filter = Control.MOUSE_FILTER_PASS
	line.set_meta(HudProductionVocab.ROW_CELL_META, HudProductionVocab.CELL_MARKS)
	line.add_child(_gap(_lead_width(level, part)))
	var flow := HFlowContainer.new()
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flow.add_theme_constant_override("h_separation", separation(level))
	flow.add_theme_constant_override("v_separation", 0)
	flow.mouse_filter = Control.MOUSE_FILTER_PASS
	for chip in spec.get("chips", []):
		if chip is Label and (chip as Label).text.begins_with(HudCraftingVocab.MARK_LEADER):
			(chip as Label).text = (chip as Label).text.substr(HudCraftingVocab.MARK_LEADER.length())
		(chip as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER
		flow.add_child(chip)
	line.add_child(flow)
	line.add_child(_gap(action_width(level) + float(separation(level))))
	return line

static func _gap(width: float) -> Control:
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(width, 0.0)
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return gap

# ---- what an order's state dot says -----------------------------------------------------------------------------

## What holds the order back, ONE REASON AN ENTRY, `[{text, severity, forecast}]`, worst first: the sim's reasons verbatim
## (`blocked_reasons`) and each material its stock is short of. A shortage is a danger, and leads a lesser refusal, when
## nobody is working the order (`ProductionStates.state_of_order`); while it is worked it is a quiet note. A shortage the
## sim's reasons already name is left out.
static func reasons_of(order: Dictionary) -> Array[Dictionary]:
	var refused: Array[Dictionary] = []
	var severity := String(order.get(HudCraftingVocab.ORDER_BLOCKED_SEVERITY_KEY, ""))
	var blocked: Array = order.get(HudCraftingVocab.ORDER_BLOCKED_REASONS_KEY, [])
	for reason in blocked:
		refused.append({"text": String(reason), "severity": severity, "forecast": false})
	var stops := ProductionStates.state_of_order(order) == ProductionStates.SHORT_INPUT
	var short: Array[Dictionary] = []
	for material in order.get(HudCraftingVocab.ORDER_SHORT_TO_FINISH_KEY, []):
		var text := ProductionSuggestionText.shortfall_text([material])
		if not blocked.has(text):
			short.append({"text": text, "severity": HudCraftingVocab.SEVERITY_DANGER if stops else "", "forecast": true})
	return short + refused if stops and severity != HudCraftingVocab.SEVERITY_DANGER else refused + short

## The reasons that stop the order now, all as bad as the worst; none for a shortage on an order being worked.
static func stops_of(order: Dictionary) -> Array[Dictionary]:
	var reasons := reasons_of(order)
	if reasons.is_empty() or String(reasons[0]["severity"]) == "":
		return []
	return reasons.filter(func(reason: Dictionary) -> bool: return reason["severity"] == reasons[0]["severity"])

## The state in words where nothing refuses the order: working with the turns left, else queued.
static func state_words(order: Dictionary) -> String:
	if ProductionStates.block_of_order(order) == ProductionStates.WORKING:
		return working_words(turns_left(order))
	return HudProductionVocab.STATE_TIP_QUEUED

## `Working. About 3 turns left.`, or `Working.` with no estimate.
static func working_words(turns: int) -> String:
	if turns <= 0:
		return HudProductionVocab.STATE_TIP_WORKING
	return HudProductionVocab.STATE_TIP_WORKING_ONE if turns == HudCraftingVocab.BENCH_ESTIMATE_MIN_TURNS \
		else HudProductionVocab.STATE_TIP_WORKING_FORMAT % turns

## **WHAT AN ORDER'S STATE SAYS, ONE ENTRY A LINE** — `[{text, state, kind}]`: what holds it back, worst first; the
## state in words leads where the sim refuses nothing, unless a shortage is the worse news. `state` is the dot the
## line wears (a shortage on a worked order is amber: its closed row stays green). The dot's hover and the opened
## row are both drawn from this list.
static func status_lines(order: Dictionary) -> Array[Dictionary]:
	var lines: Array[Dictionary] = []
	for reason in reasons_of(order):
		var state := ProductionStates.SHORT_INPUT if String(reason["severity"]) == HudCraftingVocab.SEVERITY_DANGER \
			else ProductionStates.SHORT_HANDS
		lines.append(status_line(String(reason["text"]), state, LINE_FORECAST if bool(reason["forecast"]) else LINE_REASON))
	if (order.get(HudCraftingVocab.ORDER_BLOCKED_REASONS_KEY, []) as Array).is_empty():
		var words := status_line(state_words(order), ProductionStates.block_of_order(order), LINE_STATE)
		if ProductionStates.state_of_order(order) == ProductionStates.SHORT_INPUT:
			lines.append(words)
		else:
			lines.insert(0, words)
	return lines

static func status_line(text: String, state: StringName, kind: StringName) -> Dictionary:
	return {"text": text, "state": state, "kind": kind}

## The lines as one hover.
static func joined(lines: Array) -> String:
	var texts := PackedStringArray()
	for line in lines:
		texts.append(String((line as Dictionary)["text"]))
	return HudCraftingVocab.ORDER_TOOLTIP_LINE_JOIN.join(texts)

static func dot_tip(order: Dictionary) -> String:
	return joined(status_lines(order))

## Turns left at the published rate; 0 when the order has no rate.
static func turns_left(order: Dictionary) -> int:
	var rate := float(order.get(HudCraftingVocab.ORDER_RATE_PER_TURN_KEY, 0.0))
	if rate <= 0.0:
		return 0
	var remaining := ProductionBenchRows.work_total(order) - float(order.get(HudCraftingVocab.ORDER_PROGRESS_KEY, 0.0))
	return maxi(int(ceilf(remaining / rate)), HudCraftingVocab.BENCH_ESTIMATE_MIN_TURNS)
