class_name ProductionBandPicker
extends RefCounted

## **THE BAND PICKER** — a good's Make in a scope of several bands: one tick row per band that has an offer for
## the good, a count stepper, and `Cancel` / `Make`. Make queues the good on every ticked band, each with that
## band's own recipe choice (`ProductionMakePicker.default_choice`).
##
## All-`static`. The caller owns the VIEW state (the ticks, the count, the list's scroll position) so it survives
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

## `on_toggle(entity)`, `on_all_idle()`, `on_count(n)`, `on_scroll(value)`, `on_start()`, `on_cancel()` are the
## caller's. `scroll` is the list's scroll position to restore; `visible_rows` how many rows the list shows
## before it scrolls (the caller fits it to the room).
static func build(good_name: String, entries: Array, ticks: Dictionary, count: int, scroll: int, visible_rows: int,
		on_toggle: Callable, on_all_idle: Callable, on_count: Callable, on_scroll: Callable,
		on_start: Callable, on_cancel: Callable) -> Control:
	var box := PanelContainer.new()
	var style := HudStyle.readout_stylebox()
	style.border_color = HudStyle.SIGNAL_DEEP
	style.set_border_width_all(HudCraftingVocab.PICKER_BORDER_WIDTH)
	style.content_margin_left = HudCraftingVocab.PICKER_PADDING_H
	style.content_margin_right = HudCraftingVocab.PICKER_PADDING_H
	style.content_margin_top = HudCraftingVocab.PICKER_PADDING_V
	style.content_margin_bottom = HudCraftingVocab.PICKER_PADDING_V
	box.add_theme_stylebox_override("panel", style)
	box.set_meta(HudProductionVocab.BAND_PICKER_META, good_name)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudCraftingVocab.PICKER_LINE_SEPARATION)
	box.add_child(column)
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
	column.add_child(_rows(entries, ticks, scroll, visible_rows, on_toggle, on_scroll))
	var ticked := ticks.size()
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	footer.add_child(ProductionMakePicker.stepper(count, on_count))
	var total := ProductionWidgets.label(total_text(count, ticked), HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM)
	total.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	footer.add_child(total)
	var cancel := Button.new()
	cancel.text = HudCraftingVocab.PICKER_CANCEL
	cancel.focus_mode = Control.FOCUS_NONE
	cancel.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
	HudStyle.apply_button(cancel, "ghost")
	cancel.set_meta(HudProductionVocab.BAND_CANCEL_META, true)
	cancel.pressed.connect(on_cancel)
	footer.add_child(cancel)
	var start := Button.new()
	start.text = HudProductionVocab.MAKE_LABEL
	start.focus_mode = Control.FOCUS_NONE
	start.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
	HudStyle.apply_button(start, "primary")
	start.disabled = ticked == 0
	start.set_meta(HudProductionVocab.BAND_START_META, true)
	start.pressed.connect(on_start)
	footer.add_child(start)
	footer.set_meta(HudProductionVocab.BAND_FOOTER_META, true)
	column.add_child(footer)
	return box

## The tick rows: loose in the picker up to `BAND_MIN_VISIBLE_ROWS`, else in an inner scroll that is as tall as
## `visible_rows` rows (or its whole list when that is shorter), so the footer stays in reach however many bands
## there are.
static func _rows(entries: Array, ticks: Dictionary, scroll: int, visible_rows: int, on_toggle: Callable,
		on_scroll: Callable) -> Control:
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 0)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var name_width := _name_width(entries)
	for entry in entries:
		list.add_child(_row(entry, ticks.has(int((entry as Dictionary)["entity"])), name_width, on_toggle))
	if entries.size() <= HudProductionVocab.BAND_MIN_VISIBLE_ROWS:
		return list
	var holder := ScrollContainer.new()
	holder.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	holder.set_meta(HudProductionVocab.BAND_LIST_META, true)
	holder.custom_minimum_size.y = rows_height(entries.size(), visible_rows, list.get_combined_minimum_size().y)
	holder.add_child(list)
	holder.get_v_scroll_bar().value_changed.connect(func(value: float) -> void: on_scroll.call(int(value)))
	holder.set_deferred("scroll_vertical", scroll)
	return holder

## The list's height: its whole natural height when every row is visible, else `visible_rows` rows.
static func rows_height(entry_count: int, visible_rows: int, natural: float) -> float:
	if entry_count <= visible_rows:
		return natural
	return HudProductionVocab.BAND_ROW_HEIGHT * float(visible_rows)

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

## The sim's full reason for a band that cannot; otherwise, where the item has several recipes, the one this band uses.
static func _tooltip(entry: Dictionary) -> String:
	if not bool(entry["can"]):
		return String(entry["state"])
	var offers: Array = entry["offers"]
	if offers.size() < 2:
		return ""
	for offer in offers:
		if String((offer as Dictionary).get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, "")) == String(entry["recipe"]):
			return HudProductionVocab.BAND_RECIPE_TIP_FORMAT % String(
				(offer as Dictionary).get(HudCraftingVocab.OFFER_RECIPE_LABEL_KEY, entry["recipe"]))
	return ""
