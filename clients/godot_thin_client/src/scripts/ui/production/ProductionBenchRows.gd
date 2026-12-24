class_name ProductionBenchRows
extends RefCounted

## **ONE BENCH ROW, shared by the good view's Benches section and the benches list** — the bench's name as a link, a mini bar splitting
## its orders by state, and one right-hand phrase (what it makes of this good, or what it is making now).
## A row lights on hover because it is a link; pressing it opens that place.
##
## All-`static`. Every figure is handed in; nothing here reads a model.

## `state` is the dot's (an order state, or anything else for the hollow ring); `phrase` the right-hand
## words; `tag` an optional chip under the name (`for the tribe`); `lines` optional dim sub-lines.
static func row(band: Dictionary, state: StringName, phrase: String, on_open: Callable,
		tag: String = "", lines: Array = []) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 0)
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	line.alignment = BoxContainer.ALIGNMENT_CENTER
	# The split bar and the dot say the same thing, so the dot leads only a bench with no bar: a hollow ring
	# for one with nothing queued.
	var bar := mini_bar(band)
	if bar == null:
		line.add_child(ProductionWidgets.state_dot(state))
	var name_label := ProductionWidgets.label(TribeRoster.band_label(band),
		HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK if ProductionStates.ORDER_STATES.has(state) else HudStyle.INK_DIM)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.clip_text = true
	name_label.custom_minimum_size = Vector2.ZERO
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_child(name_label)
	if bar != null:
		line.add_child(bar)
	if phrase != "":
		var words := ProductionWidgets.label(phrase, HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM)
		words.mouse_filter = Control.MOUSE_FILTER_IGNORE
		words.clip_text = true
		words.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		words.custom_minimum_size = Vector2.ZERO
		words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(words)
	column.add_child(line)
	if tag != "":
		var chip := ProductionWidgets.chip(tag, HudStyle.TRADE)
		chip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		column.add_child(chip)
	for text in lines:
		var sub := ProductionWidgets.note(String(text))
		sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.add_child(sub)
	return ProductionWidgets.hover_row(column, on_open)

## The band's orders split by state — `null` for a bench with nothing queued.
static func mini_bar(band: Dictionary) -> Control:
	var counts := ProductionStates.counts_of_band(band)
	var parts: Array = []
	for state in ProductionStates.ORDER_STATES:
		var count := int(counts[state])
		if count > 0:
			parts.append({HudProductionVocab.AMOUNT: float(count),
				HudProductionVocab.COLOR: ProductionStates.color_of(state),
				HudProductionVocab.TOOLTIP: "%s  %d" % [ProductionStates.label_of(state), count]})
	if parts.is_empty():
		return null
	var bar := ProductionWidgets.split_bar(parts)
	bar.custom_minimum_size.x = HudProductionVocab.MINI_BAR_WIDTH
	bar.size_flags_horizontal = Control.SIZE_SHRINK_END
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return bar

## The order's own published name, else the recipe book's `display_name` (with its label), else the id.
static func order_name(order: Dictionary, book: ProductionBook) -> String:
	var published := String(order.get(HudCraftingVocab.ORDER_DISPLAY_NAME_KEY, ""))
	if published != "":
		return published
	var recipe_id := String(order.get(HudCraftingVocab.ORDER_RECIPE_ID_KEY, ""))
	var recipe := book.recipe(recipe_id)
	var recipe_name := String(recipe.get(HudCraftingVocab.RECIPE_DISPLAY_NAME_KEY, ""))
	if recipe_name == "":
		return recipe_id
	var label := String(recipe.get(HudCraftingVocab.RECIPE_LABEL_KEY, ""))
	return recipe_name if label == "" else HudCraftingVocab.ORDER_NAME_WITH_LABEL_FORMAT % [recipe_name, label]

## What the bench is making now: the names of the orders it has a crew on, else of its first order.
static func making_now(band: Dictionary, book: ProductionBook) -> String:
	var working: Array[String] = []
	var first := ""
	for order in ProductionStates.orders_of(band):
		if not (order is Dictionary):
			continue
		var order_label := order_name(order, book)
		if first == "":
			first = order_label
		if ProductionStates.state_of_order(order) == ProductionStates.WORKING:
			working.append(order_label)
	if not working.is_empty():
		return ", ".join(working)
	return first

## The work an order needs in all: its per-item work times the items in flight.
static func work_total(order: Dictionary) -> float:
	var in_flight := maxi(int(order.get(HudCraftingVocab.ORDER_ITEMS_IN_FLIGHT_KEY, 0)),
		HudCraftingVocab.ORDER_MIN_ITEMS_IN_FLIGHT)
	return float(order.get(HudCraftingVocab.ORDER_WORK_KEY, 0.0)) * float(in_flight)

## How far through its work an order is, 0..1.
static func progress_fraction(order: Dictionary) -> float:
	var total := work_total(order)
	return clampf(float(order.get(HudCraftingVocab.ORDER_PROGRESS_KEY, 0.0)) / total, 0.0, 1.0) if total > 0.0 else 0.0

## The progress bar's hover: work done of total, the rate, and the craft it teaches.
static func progress_tooltip(order: Dictionary, book: ProductionBook) -> String:
	var parts: Array[String] = [HudCraftingVocab.BENCH_PROGRESS_FORMAT % [
		float(order.get(HudCraftingVocab.ORDER_PROGRESS_KEY, 0.0)), work_total(order)]]
	var rate := float(order.get(HudCraftingVocab.ORDER_RATE_PER_TURN_KEY, 0.0))
	if rate > 0.0:
		parts.append(HudCraftingVocab.BENCH_RATE_FORMAT % rate)
	var teaches := String(order.get(HudCraftingVocab.ORDER_TEACHES_KEY, ""))
	if teaches != "":
		parts.append(HudCraftingVocab.BENCH_TEACH_FORMAT % book.craft_name(teaches))
	return HudCraftingVocab.BENCH_SUB_SEPARATOR.join(parts)
