class_name ArmyFigures
extends RefCounted

## **THE THREE FIGURES** the Military tab and the full view's top bar both open with (`docs/plan_battles.md`, "The panel"):
## the total soldiers; how many Squads are marching (READY blue once any is); and what the people has learned of unit
## size, as its word, with `3 battles to Thousand` under it (nothing "to next" at the top of the ladder) and the
## cap sentence on hover. All-`static`: both surfaces call one builder so they cannot disagree about a count.

## `with_walking` adds the full view's fourth figure, the units walking to a new station (#983), amber while any does.
## `on_learned`, when valid, makes the learned figure a link (the Military tab opens the knowledge screen).
const NO_LEADERSHIP := -1

## `free_military` other than `NO_LEADERSHIP` adds the headquarters and leader figures (the full view, #956).
static func build(units: Array, learning: Dictionary, with_walking: bool = false,
		on_learned: Callable = Callable(), free_military: int = NO_LEADERSHIP) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = HudArmyVocab.FIGURES_NAME
	# With the leader figures the bar holds two more: they stand closer and their captions take two lines.
	var full := free_military != NO_LEADERSHIP
	row.add_theme_constant_override("separation",
		HudArmyVocab.FIGURE_SEPARATION_FULL if full else HudArmyVocab.FIGURE_SEPARATION)
	row.add_child(_figure(HudArmyVocab.FIGURE_SOLDIERS, str(ArmyReport.total_soldiers(units)),
		HudArmyVocab.FIGURE_SOLDIERS_CAPTION, HudStyle.INK, ""))
	if free_military != NO_LEADERSHIP:
		row.add_child(_figure("at_hq", str(ArmyLeadership.at_headquarters(units)), HudLeaderVocab.FIGURE_AT_HQ,
			HudStyle.INK, ""))
	var marching := ArmyReport.marching_count(units)
	if not (full and marching == 0):
		row.add_child(_figure(HudArmyVocab.FIGURE_MARCHING, str(marching), HudArmyVocab.FIGURE_MARCHING_CAPTION,
			HudStyle.READY if marching > 0 else HudStyle.INK, ""))
	var walking := ArmyStation.walking_count(units, ArmyTree.root_id(units))
	if with_walking and not (full and walking == 0):
		row.add_child(_figure(HudArmyVocab.FIGURE_WALKING, str(walking), HudArmyVocab.FIGURE_WALKING_CAPTION,
			HudStyle.WARN if walking > 0 else HudStyle.INK, ""))
	if free_military != NO_LEADERSHIP:
		row.add_child(_figure("leaders", str(ArmyLeadership.leaders_in_army(units)), HudLeaderVocab.FIGURE_LEADERS,
			HudStyle.INK, ""))
		row.add_child(_figure("free_leaders", str(free_military),
			HudLeaderVocab.FIGURE_FREE_ONE if free_military == 1 else HudLeaderVocab.FIGURE_FREE, HudStyle.INK, ""))
	var learned := _figure(HudArmyVocab.FIGURE_LEARNED, String(learning.get("learned_word", "")),
		ArmyReport.learned_caption(learning), HudStyle.INK,
		ArmyReport.learned_tooltip(units, learning, on_learned.is_valid()))
	if on_learned.is_valid():
		learned.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		learned.gui_input.connect(func(event: InputEvent) -> void:
			if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT \
					and event.pressed:
				on_learned.call())
	row.add_child(_with_symbol(learned, int(learning.get(HudArmyVocab.FIGURE_LEARNED_LEVEL_KEY, 0))))
	if full:
		for caption in row.find_children(HudArmyVocab.FIGURE_CAPTION_NODE_FORMAT % "*", "Label", true, false):
			var label := caption as Label
			label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			label.custom_minimum_size.x = HudArmyVocab.FIGURE_CAPTION_WIDTH
	return row

## The learned figure with its size's NATO symbol to the left: decoration only (ignores the mouse), the hover on the
## wrapper carrying the figure's own tooltip, so the symbol and the figure say the same thing.
static func _with_symbol(figure: Control, level: int) -> Control:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", HudArmyVocab.FIGURE_SYMBOL_GAP)
	box.mouse_filter = Control.MOUSE_FILTER_PASS
	box.tooltip_text = figure.tooltip_text
	var symbol := ArmySymbol.make_for_level(level)
	symbol.name = HudArmyVocab.FIGURE_SYMBOL_NAME
	symbol.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.add_child(symbol)
	box.add_child(figure)
	return box

static func _figure(key: String, value: String, caption: String, ink: Color, tip: String) -> Control:
	var column := VBoxContainer.new()
	column.name = HudArmyVocab.FIGURE_NODE_FORMAT % key
	column.add_theme_constant_override("separation", 0)
	var number := Label.new()
	number.name = HudArmyVocab.FIGURE_VALUE_NODE_FORMAT % key
	number.text = value
	number.add_theme_font_size_override("font_size", HudArmyVocab.FIGURE_VALUE_FONT_SIZE)
	number.add_theme_color_override("font_color", ink)
	column.add_child(number)
	var label := Label.new()
	label.name = HudArmyVocab.FIGURE_CAPTION_NODE_FORMAT % key
	label.text = caption
	label.add_theme_font_size_override("font_size", HudArmyVocab.SMALL_FONT_SIZE)
	label.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	column.add_child(label)
	if tip != "":
		column.mouse_filter = Control.MOUSE_FILTER_PASS
		column.tooltip_text = tip
	return column
