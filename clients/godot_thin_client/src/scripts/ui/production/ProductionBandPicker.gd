class_name ProductionBandPicker
extends RefCounted

## **THE BAND PICKER** — a good's Make in a scope of several bands: a count stepper and one tick row per band that has
## an offer for the good. The page's footer Make queues the good on every ticked band, each with that
## band's own recipe choice (`ProductionMakePicker.default_choice`).
##
## All-`static`. The caller owns the VIEW state (the ticks, the count) so it survives
## a snapshot rebuild and hands it back each time; a press calls back, the caller re-renders.

## One entry per band with an offer for the good, in the picker's order: idle bands, bands already making the
## good, bands busy with something else, then bands that cannot make it; scope order within a group. An entry:
## `entity`, `band`, `offers`, `can` (some offer can be queued), `group`, `state` (the words after the name, the
## sim's reason verbatim for a band that cannot) and `recipe` (the recipe the band will use, `""` if it cannot).
static func entries(members: Array, good_id: String, good_key: String, book: ProductionBook) -> Array[Dictionary]:
	var groups: Array = [[], [], [], []]
	for band_variant in members:
		var band: Dictionary = band_variant
		var offers := ProductionMakePicker.offers_for(band, good_id, book)
		if offers.is_empty():
			continue
		var here: Array = []
		var other: Array = []
		for order in ProductionStates.orders_of(band):
			if order is Dictionary:
				(here if ProductionModel.order_makes(order, good_key, book) else other).append(order)
		var can := ProductionMakePicker.any_queueable(offers)
		var group := HudProductionVocab.BAND_GROUP_CANNOT
		if can:
			group = HudProductionVocab.BAND_GROUP_MAKING if not here.is_empty() \
				else (HudProductionVocab.BAND_GROUP_BUSY if not other.is_empty() else HudProductionVocab.BAND_GROUP_IDLE)
		groups[group].append({
			"entity": int(band.get("entity", ProductionScope.NO_ENTITY)),
			"band": band,
			"offers": offers,
			"can": can,
			"group": group,
			"state": ProductionBenchRows.doing_text(here, other, book) if can
				else String(ProductionMakePicker.refusal_of(offers).get(HudCraftingVocab.OFFER_REASON_KEY, "")),
			"recipe": ProductionMakePicker.default_choice(offers),
			"costs": ProductionMakePicker.cost_lines(offers, ProductionMakePicker.default_choice(offers), book,
				ProductionModel.materials_held(band)),
		})
	var out: Array[Dictionary] = []
	for group in groups:
		for entry in group:
			out.append(entry)
	return out

static func any_can(entries: Array) -> bool:
	for entry in entries:
		if bool((entry as Dictionary)["can"]):
			return true
	return false

## The entities ticked when the picker opens: the first idle band that can make it, else the first that can.
static func default_ticks(entries: Array) -> Dictionary:
	for entry in entries:
		if bool((entry as Dictionary)["can"]):
			return {int((entry as Dictionary)["entity"]): true}
	return {}

## Every idle band that can make it, added to `ticks` (other ticks left alone).
static func with_all_idle(entries: Array, ticks: Dictionary) -> Dictionary:
	var out := ticks.duplicate()
	for entry in entries:
		if bool((entry as Dictionary)["can"]) and int((entry as Dictionary)["group"]) == HudProductionVocab.BAND_GROUP_IDLE:
			out[int((entry as Dictionary)["entity"])] = true
	return out

static func idle_count(entries: Array) -> int:
	var count := 0
	for entry in entries:
		if bool((entry as Dictionary)["can"]) and int((entry as Dictionary)["group"]) == HudProductionVocab.BAND_GROUP_IDLE:
			count += 1
	return count

## `ticks` without the bands that left the list or can no longer queue the good.
static func pruned(entries: Array, ticks: Dictionary) -> Dictionary:
	var out := {}
	for entry in entries:
		if bool((entry as Dictionary)["can"]) and ticks.has(int((entry as Dictionary)["entity"])):
			out[int((entry as Dictionary)["entity"])] = true
	return out

## "3 each · 6 in all", or "3 in all" at one tick.
static func total_text(count: int, ticked: int) -> String:
	if ticked <= 1:
		return HudProductionVocab.BAND_TOTAL_ALL_FORMAT % count
	return HudProductionVocab.BAND_TOTAL_EACH_FORMAT % [count, count * ticked]

## `on_toggle(entity)`, `on_all_idle()` and `on_count(n)` are the caller's.
static func build(good_name: String, entries: Array, ticks: Dictionary, count: int, on_toggle: Callable,
		on_all_idle: Callable, on_count: Callable) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudCraftingVocab.PICKER_LINE_SEPARATION)
	column.set_meta(HudProductionVocab.BAND_PICKER_META, good_name)
	var ask := HBoxContainer.new()
	ask.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	ask.add_child(ProductionWidgets.label(HudProductionVocab.MAKE_HOW_MANY, HudCraftingVocab.PICKER_HEADING_FONT_SIZE,
		HudStyle.INK))
	ask.add_child(ProductionMakePicker.stepper(count, on_count))
	var total := ProductionWidgets.label(total_text(count, ticks.size()), HudProductionVocab.SMALL_FONT_SIZE,
		HudStyle.INK_DIM)
	total.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ask.add_child(total)
	column.add_child(ask)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var heading := ProductionWidgets.label(HudProductionVocab.BAND_HEADING_FORMAT % good_name,
		HudCraftingVocab.PICKER_HEADING_FONT_SIZE, HudStyle.INK)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2.ZERO
	head.add_child(heading)
	if idle_count(entries) >= 2:
		var all_idle := Button.new()
		all_idle.text = HudProductionVocab.BAND_ALL_IDLE_LABEL
		all_idle.focus_mode = Control.FOCUS_NONE
		all_idle.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
		HudStyle.apply_button(all_idle, "ghost")
		all_idle.set_meta(HudProductionVocab.BAND_ALL_IDLE_META, true)
		all_idle.pressed.connect(on_all_idle)
		head.add_child(all_idle)
	column.add_child(head)
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 0)
	var name_width := _name_width(entries)
	for entry in entries:
		list.add_child(_row(entry, ticks.has(int((entry as Dictionary)["entity"])), name_width, on_toggle))
	column.add_child(list)
	return column

## The name column: as wide as the longest band name, up to `BAND_NAME_MAX_WIDTH`.
static func _name_width(entries: Array) -> float:
	var font := ThemeDB.fallback_font
	var widest := 0.0
	for entry in entries:
		widest = maxf(widest, font.get_string_size(TribeRoster.band_label((entry as Dictionary)["band"]),
			HORIZONTAL_ALIGNMENT_LEFT, -1, HudProductionVocab.BODY_FONT_SIZE).x)
	return minf(widest, HudProductionVocab.BAND_NAME_MAX_WIDTH)

static func _row(entry: Dictionary, ticked: bool, name_width: float, on_toggle: Callable) -> Control:
	var can := bool(entry["can"])
	var entity := int(entry["entity"])
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	line.custom_minimum_size.y = HudProductionVocab.BAND_ROW_HEIGHT
	var check := CheckBox.new()
	check.focus_mode = Control.FOCUS_NONE
	check.mouse_filter = Control.MOUSE_FILTER_IGNORE
	check.button_pressed = ticked and can
	check.disabled = not can
	HudStyle.apply_checkbox(check)
	check.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(check)
	var ink: Color = HudStyle.INK if can else HudStyle.INK_FAINT
	var name_label := ProductionWidgets.label(TribeRoster.band_label(entry["band"]), HudProductionVocab.BODY_FONT_SIZE, ink)
	var mark := ProductionScope.band_icon(entry["band"], HudProductionVocab.SCOPE_ICON_ROW)
	if mark != null:
		line.add_child(mark)
	name_label.custom_minimum_size = Vector2(name_width, 0.0)
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_child(name_label)
	var state_ink: Color = HudStyle.INK_DIM if can else HudCraftingVocab.REASON_COLORS.get(
		String(ProductionMakePicker.refusal_of(entry["offers"]).get(HudCraftingVocab.OFFER_SEVERITY_KEY, "")),
		HudCraftingVocab.REASON_COLOR_QUIET)
	var state := ProductionWidgets.note(String(entry["state"]), state_ink)
	state.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	state.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_child(state)
	var row: Control = ProductionWidgets.hover_row(line, func() -> void: on_toggle.call(entity)) if can \
		else _quiet_row(line)
	row.set_meta(HudProductionVocab.BAND_ROW_META, entity)
	row.tooltip_text = _tooltip(entry)
	return row

## A band that cannot make it: the same row, nothing to press.
static func _quiet_row(line: Control) -> Control:
	var row := PanelContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	var empty := StyleBoxEmpty.new()
	row.add_theme_stylebox_override("panel", empty)
	row.add_child(line)
	return row

## The sim's full reason for a band that cannot; otherwise the recipe this band uses (where there are several) and
## what it takes against what the band holds.
static func _tooltip(entry: Dictionary) -> String:
	if not bool(entry["can"]):
		return String(entry["state"])
	var offers: Array = entry["offers"]
	var lines: Array = []
	if offers.size() > 1:
		for offer in offers:
			if String((offer as Dictionary).get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, "")) == String(entry["recipe"]):
				lines.append(HudProductionVocab.BAND_RECIPE_TIP_FORMAT % String(
					(offer as Dictionary).get(HudCraftingVocab.OFFER_RECIPE_LABEL_KEY, entry["recipe"])))
	lines.append_array(entry["costs"])
	return "\n".join(PackedStringArray(lines))
