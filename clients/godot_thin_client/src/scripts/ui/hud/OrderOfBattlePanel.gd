extends VBoxContainer
class_name OrderOfBattlePanel

## **THE ARMY TAB** (`docs/plan_battles.md`, "The panel"), the content of the FACTION PAGE's army zone
## (`BandCityPanel.ZONE_ARMY`): a REPORT with no controls but the way into the full view. Three figures (soldiers,
## Squads marching, what is learned and the battles to the next size); one row per top-level army -- never one per
## Squad, so it grows with tribes and cities, not with units; one amber line per army with a problem, rolled up; and
## the button that opens the order of battle full screen. Every row and line opens the full view on what it names.
## It renders the model it is handed and holds no state: a click is the one intent, `open_requested`.

## Open the full view: `unit_id` selects (and centres) that army; `problems_of` steps that army's problems.
signal open_requested(unit_id: int, problems_of: int)

## The learned figure was pressed: show the knowledge screen's Unit sizes.
signal knowledge_requested

var _units: Array = []

func _ready() -> void:
	name = HudArmyVocab.ZONE_CONTENT_NAME
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", HudArmyVocab.SUMMARY_SECTION_SEPARATION)

## True while the panel is in the tree (the faction page owns it; freeing the zone frees it).
func is_open() -> bool:
	return is_inside_tree() and not is_queued_for_deletion()

## `model`: `units`, `learning`, `item_names`.
func render(model: Dictionary) -> void:
	_units = model.get("units", [])
	HudWidgets.clear_children(self)
	add_child(_plain_label(HudArmyVocab.PANEL_TITLE, HudStyle.INK_FAINT, HudArmyVocab.SMALL_FONT_SIZE))
	if ArmyReport.armies(_units).is_empty():
		var empty := _plain_label(HudArmyVocab.NO_ARMY_TEXT, HudStyle.INK_FAINT, HudArmyVocab.SMALL_FONT_SIZE)
		empty.name = "NoArmy"
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		add_child(empty)
		return
	add_child(ArmyFigures.build(_units, model.get("learning", {}),
		func() -> void: knowledge_requested.emit()))
	add_child(_build_rows())
	var lines := ArmyReport.problem_lines(_units, model.get("item_names", {}))
	if not lines.is_empty():
		add_child(_build_problem_lines(lines))
	add_child(_build_open_button())

func _plain_label(text: String, ink: Color, font_size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	return label

## One row per top-level army: its symbol, name, soldiers and status. Pressing it opens the view on that army.
func _build_rows() -> Control:
	var column := VBoxContainer.new()
	column.name = HudArmyVocab.ARMY_ROWS_NAME
	column.add_theme_constant_override("separation", 0)
	for army_variant in ArmyReport.armies(_units):
		var army: Dictionary = army_variant
		var id := ArmyTree.id_of(army)
		var row := Button.new()
		row.name = HudArmyVocab.ARMY_ROW_NODE_FORMAT % id
		row.focus_mode = Control.FOCUS_NONE
		row.tooltip_text = HudArmyVocab.ARMY_ROW_TOOLTIP_FORMAT % String(army.get(HudArmyVocab.UNIT_NAME_KEY, ""))
		row.custom_minimum_size = Vector2(0.0, HudArmyVocab.SYMBOL_SIZE.y + HudArmyVocab.ARMY_ROW_PADDING * 2.0)
		HudStyle.apply_link_button(row, HudStyle.INK)
		row.pressed.connect(func() -> void: open_requested.emit(id, HudArmyVocab.NO_UNIT))
		var content := HBoxContainer.new()
		content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		content.offset_left = HudArmyVocab.ARMY_ROW_PADDING
		content.offset_right = -HudArmyVocab.ARMY_ROW_PADDING
		content.mouse_filter = Control.MOUSE_FILTER_IGNORE
		content.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION + HudArmyVocab.ROW_SEPARATION)
		content.add_child(ArmySymbol.make(army))
		var name_label := _plain_label(String(army.get(HudArmyVocab.UNIT_NAME_KEY, "")), HudStyle.INK,
			HudArmyVocab.NAME_FONT_SIZE)
		name_label.name = "ArmyName"
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		name_label.clip_text = true
		name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		content.add_child(name_label)
		var soldiers := _plain_label(ArmyTree.warriors_text(int(army.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))), HudStyle.INK_DIM,
			HudArmyVocab.SMALL_FONT_SIZE)
		soldiers.name = "ArmySoldiers"
		soldiers.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		soldiers.mouse_filter = Control.MOUSE_FILTER_IGNORE
		content.add_child(soldiers)
		var strength := _plain_label(HudArmyVocab.STRENGTH_BESIDE_FORMAT % HudArmyVocab.grouped(
			int(army.get(HudArmyVocab.UNIT_STRENGTH_ON_ROLL_KEY, 0))), HudStyle.INK_DIM, HudArmyVocab.SMALL_FONT_SIZE)
		strength.name = "ArmyStrength"
		strength.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		strength.mouse_filter = Control.MOUSE_FILTER_IGNORE
		content.add_child(strength)
		var away := ArmyReport.is_marching(_units, id)
		var status := _plain_label(ArmyReport.status_text(_units, army), HudStyle.READY if away else HudStyle.INK_FAINT,
			HudArmyVocab.SMALL_FONT_SIZE)
		status.name = "ArmyStatus"
		status.custom_minimum_size = Vector2(HudArmyVocab.ARMY_ROW_STATUS_WIDTH, 0.0)
		status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		status.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		status.clip_text = true
		status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		status.mouse_filter = Control.MOUSE_FILTER_IGNORE
		content.add_child(status)
		row.add_child(content)
		column.add_child(row)
	return column

## One amber line per army with a problem, rolled up; each is a link that opens the view stepping that army's problems.
func _build_problem_lines(lines: Array) -> Control:
	var column := VBoxContainer.new()
	column.name = HudArmyVocab.PROBLEM_LINES_NAME
	column.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	for line_variant in lines:
		var line: Dictionary = line_variant
		var army_id := int(line["army"])
		var link := RichTextLabel.new()
		link.name = HudArmyVocab.PROBLEM_LINE_NODE_FORMAT % army_id
		link.bbcode_enabled = true
		link.fit_content = true
		link.scroll_active = false
		link.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		link.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		link.tooltip_text = String(line["tooltip"])
		link.add_theme_font_size_override("normal_font_size", HudArmyVocab.SMALL_FONT_SIZE)
		link.add_theme_color_override("default_color", HudStyle.WARN)
		link.text = "[url=%d]%s[/url]" % [army_id, HudArmyVocab.PROBLEM_LINK_FORMAT % String(line["text"])]
		link.meta_clicked.connect(func(_meta: Variant) -> void: open_requested.emit(HudArmyVocab.NO_UNIT, army_id))
		column.add_child(link)
	return column

func _build_open_button() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var button := Button.new()
	button.name = HudArmyVocab.OPEN_VIEW_NAME
	button.text = HudArmyVocab.OPEN_VIEW_TEXT
	button.tooltip_text = HudArmyVocab.OPEN_VIEW_TOOLTIP
	button.focus_mode = Control.FOCUS_NONE
	HudStyle.apply_button(button, "primary")
	button.pressed.connect(func() -> void: open_requested.emit(HudArmyVocab.NO_UNIT, HudArmyVocab.NO_UNIT))
	row.add_child(button)
	var hint := _plain_label(HudArmyVocab.OPEN_VIEW_HINT, HudStyle.INK_FAINT, HudArmyVocab.SMALL_FONT_SIZE)
	hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(hint)
	return row
