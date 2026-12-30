class_name ProductionBenchRows
extends RefCounted

## **THE BENCH ROW HELPERS** — the good page's bench row and the order arithmetic the cards share.
##
## All-`static`. Every figure is handed in; nothing here reads a model.

## **ONE BENCH ROW ON A GOOD'S PAGE — every cell is about THAT good.** Columns, aligned down the section:
## state dot | band name | what the bench is doing | progress bar | rate. Only bands with an order for the good
## get a row: the dot is the worst state among THEM, the words "Making N" (items still to make), the bar the
## same progress the band cards draw (summed over those orders) and the per-turn rate. The sim's own refusal
## rides under the row. Pressing the row opens that place.
##
## `here` are the band's orders for the good, published dictionaries.
static func good_row(band: Dictionary, here: Array, rate: float, book: ProductionBook,
		on_open: Callable) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 0)
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	line.alignment = BoxContainer.ALIGNMENT_BEGIN
	var dot := ProductionWidgets.state_dot(ProductionStates.worst_of(here))
	var dot_slot := _slot(HudProductionVocab.STATE_DOT_TARGET)
	dot_slot.add_child(dot)
	dot_slot.set_meta(HudProductionVocab.GOOD_CELL_META, HudProductionVocab.CELL_DOT)
	line.add_child(dot_slot)
	var name_label := _cell(TribeRoster.band_label(band), HudProductionVocab.BODY_FONT_SIZE,
		HudStyle.INK)
	name_label.custom_minimum_size = Vector2(HudProductionVocab.ROW_NAME_WIDTH, 0.0)
	name_label.set_meta(HudProductionVocab.GOOD_CELL_META, HudProductionVocab.CELL_NAME)
	line.add_child(name_label)
	var doing := _cell(doing_text(here, [], book), HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM)
	doing.custom_minimum_size = Vector2(HudProductionVocab.ROW_DOING_WIDTH, 0.0)
	doing.set_meta(HudProductionVocab.GOOD_CELL_META, HudProductionVocab.CELL_DOING)
	line.add_child(doing)
	var bar_slot := _slot(HudProductionVocab.MINI_BAR_WIDTH)
	var bar := ProductionWidgets.bar(_progress_of(here), HudStyle.SIGNAL, HudProductionVocab.BAR_HEIGHT)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.mouse_filter = Control.MOUSE_FILTER_PASS
	bar.tooltip_text = progress_tooltip(here[0], book)
	bar_slot.add_child(bar)
	bar_slot.set_meta(HudProductionVocab.GOOD_CELL_META, HudProductionVocab.CELL_BAR)
	line.add_child(bar_slot)
	var rate_label := _cell(HudProductionVocab.PER_TURN_LONG_FORMAT % ProductionWidgets.amount_text(rate) \
		if rate > 0.0 else "", HudProductionVocab.SMALL_FONT_SIZE, HudStyle.HEALTHY)
	rate_label.custom_minimum_size = Vector2(HudProductionVocab.ROW_RATE_WIDTH, 0.0)
	rate_label.set_meta(HudProductionVocab.GOOD_CELL_META, HudProductionVocab.CELL_RATE)
	line.add_child(rate_label)
	column.add_child(line)
	for order in here:
		var stops := ProductionOrderRow.stops_of(order)
		for stop in stops:
			var words := ProductionWidgets.label(String(stop["text"]), HudProductionVocab.SMALL_FONT_SIZE,
				HudCraftingVocab.REASON_COLORS.get(String(stop["severity"]), HudCraftingVocab.REASON_COLOR_QUIET))
			words.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			words.custom_minimum_size = Vector2.ZERO
			words.mouse_filter = Control.MOUSE_FILTER_IGNORE
			column.add_child(words)
		if not stops.is_empty():
			break
	var row := ProductionWidgets.hover_row(column, on_open)
	row.set_meta(HudProductionVocab.GOOD_ROW_META, int(band.get("entity", ProductionScope.NO_ENTITY)))
	return row

static func _slot(width: float) -> HBoxContainer:
	var slot := HBoxContainer.new()
	slot.custom_minimum_size = Vector2(width, 0.0)
	slot.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	slot.alignment = BoxContainer.ALIGNMENT_BEGIN
	slot.mouse_filter = Control.MOUSE_FILTER_PASS
	return slot

static func _cell(text: String, size: int, ink: Color) -> Label:
	var cell := ProductionWidgets.label(text, size, ink)
	cell.clip_text = true
	cell.custom_minimum_size = Vector2.ZERO
	cell.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return cell

## "Making 6" (items still to make), "Busy with Sled +1 more", or "Idle". `here` are a band's orders for the
## good, `other` its remaining orders.
static func doing_text(here: Array, other: Array, book: ProductionBook) -> String:
	if not here.is_empty():
		var left := 0
		for order in here:
			left += maxi(int((order as Dictionary).get(HudCraftingVocab.ORDER_COUNT_KEY, 0))
				- int((order as Dictionary).get(HudCraftingVocab.ORDER_MADE_KEY, 0)), 0)
		return HudProductionVocab.ROW_MAKING_FORMAT % left
	if other.is_empty():
		return HudProductionVocab.STATE_IDLE
	var text := HudProductionVocab.ROW_BUSY_FORMAT % order_name(other[0], book)
	if other.size() > 1:
		text += HudProductionVocab.ROW_MORE_FORMAT % (other.size() - 1)
	return text

## The orders' progress as one fraction: work done over work needed, summed.
static func _progress_of(orders: Array) -> float:
	var done := 0.0
	var total := 0.0
	for order in orders:
		total += work_total(order)
		done += float((order as Dictionary).get(HudCraftingVocab.ORDER_PROGRESS_KEY, 0.0))
	return clampf(done / total, 0.0, 1.0) if total > 0.0 else 0.0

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

## What an idle bench says under its title, or in place of "Idle" on a list card: with Auto on, why Auto queued nothing.
static func idle_auto_sub(bench: Dictionary) -> String:
	if not bool(bench.get(HudCraftingVocab.BENCH_AUTO_KEY, false)):
		return ""
	var wait_reason := String(bench.get(HudCraftingVocab.BENCH_AUTO_WAIT_REASON_KEY, ""))
	return HudCraftingVocab.AUTO_WAIT_FORMAT % wait_reason if wait_reason != "" else HudCraftingVocab.AUTO_IDLE_SUB
