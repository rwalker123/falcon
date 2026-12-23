class_name ProductionPlaceView
extends VBoxContainer

## **THE DETAIL PANEL'S PLACE VIEW** — one band's bench (today's well, queue and kit orders), then what
## to make next, then its kits. THE BENCH IS ON TOP: it is the thing a player opened a place to read.
## Read-only except navigation (the `◂ good` link back to the good it was opened from).
##
## Every figure is the sim's — an order's rate, crew, cap and block are PUBLISHED, and the order's state
## word comes from `ProductionStates`, never from parsing the reason it carries.

signal back_requested

func _init() -> void:
	name = "ProductionPlaceView"
	add_theme_constant_override("separation", HudProductionVocab.SECTION_SEPARATION)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL

## A band's place. `back_label` names the good it was opened from (`""` for none); `spare` is the idle
## count the labor UI already shows.
func render(band: Dictionary, spare: int, back_label: String, book: ProductionBook) -> void:
	_clear()
	if back_label != "":
		add_child(ProductionWidgets.link(HudProductionVocab.BACK_FORMAT % back_label,
			func() -> void: back_requested.emit()))
	add_child(ProductionWidgets.label(TribeRoster.band_label(band), HudProductionVocab.TITLE_FONT_SIZE, HudStyle.INK))
	add_child(_bench(band, spare, book))
	var suggested := _suggestions(band, book)
	if suggested != null:
		add_child(suggested)
	var kits := _kits(band, book)
	if kits != null:
		add_child(kits)

func _clear() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()

# ---- the bench -------------------------------------------------------------------------------------

func _bench(band: Dictionary, spare: int, book: ProductionBook) -> Control:
	var bench: Dictionary = band.get(HudCraftingVocab.BAND_BENCH_KEY, {})
	var orders: Array = ProductionStates.orders_of(band)
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	section.add_child(ProductionWidgets.cap(HudCraftingVocab.BENCH_HEAD))
	var well := PanelContainer.new()
	well.add_theme_stylebox_override("panel", HudStyle.readout_stylebox())
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	top.add_child(_header_line(orders, bench, spare))
	var auto_on := bool(bench.get(HudCraftingVocab.BENCH_AUTO_KEY, false))
	top.add_child(ProductionWidgets.chip(HudProductionVocab.AUTO_ON if auto_on else HudProductionVocab.AUTO_OFF,
		HudStyle.SIGNAL if auto_on else HudStyle.INK_FAINT))
	well.add_child(top)
	section.add_child(well)
	var wait_reason := String(bench.get(HudCraftingVocab.BENCH_AUTO_WAIT_REASON_KEY, ""))
	if auto_on and wait_reason != "":
		section.add_child(ProductionWidgets.note(HudCraftingVocab.AUTO_WAIT_FORMAT % wait_reason))
	var boxed: Dictionary = {}
	for index in range(orders.size()):
		if not (orders[index] is Dictionary):
			continue
		var kit_order := int((orders[index] as Dictionary).get(
			HudCraftingVocab.ORDER_KIT_ORDER_KEY, HudCraftingVocab.NO_KIT_ORDER))
		if kit_order == HudCraftingVocab.NO_KIT_ORDER:
			section.add_child(_order_row(orders[index], band, book, false))
		elif not boxed.has(kit_order):
			boxed[kit_order] = true
			section.add_child(_kit_order_box(kit_order, orders, bench, band, book))
	return section

## `R of M orders running · C crafters · S spare` — all four are the sim's, none derived here.
func _header_line(orders: Array, bench: Dictionary, spare: int) -> Control:
	var running := 0
	for order in orders:
		if order is Dictionary and _crew_of(order) > 0:
			running += 1
	var crafters := int(bench.get(HudCraftingVocab.BENCH_WORKERS_KEY, 0))
	var line := ProductionWidgets.label(HudCraftingVocab.BENCH_HEADER_FORMAT % [
		running, orders.size(),
		HudCraftingVocab.BENCH_ORDER_NOUN_ONE if orders.size() == 1 else HudCraftingVocab.BENCH_ORDER_NOUN_MANY,
		crafters,
		HudCraftingVocab.BENCH_CRAFTER_NOUN_ONE if crafters == 1 else HudCraftingVocab.BENCH_CRAFTER_NOUN_MANY,
		spare], HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	line.custom_minimum_size = Vector2.ZERO
	return line

static func _crew_of(order: Dictionary) -> int:
	return int(order.get(HudCraftingVocab.ORDER_CREW_AT_TOOL_KEY, 0)) \
		+ int(order.get(HudCraftingVocab.ORDER_CREW_BY_HAND_KEY, 0))

## One order: its state dot, name, made of count, crew, a progress bar and one sub line.
func _order_row(order: Dictionary, band: Dictionary, book: ProductionBook, part_of_kit: bool) -> Control:
	var count := int(order.get(HudCraftingVocab.ORDER_COUNT_KEY, 0))
	var made := int(order.get(HudCraftingVocab.ORDER_MADE_KEY, 0))
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", HudCraftingVocab.ROW_SEPARATION)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	head.add_child(ProductionWidgets.state_dot(ProductionStates.state_of_order(order)))
	var name_label := ProductionWidgets.label(_order_name(order, book), HudProductionVocab.BODY_FONT_SIZE,
		HudStyle.INK_DIM if part_of_kit else HudStyle.INK)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head.add_child(name_label)
	var mark := HudCraftingVocab.for_tribe_mark(int(order.get(HudCraftingVocab.ORDER_FOR_TRIBE_KEY, 0)),
		maxi(count - made, 0), TribeRoster.is_ward(band))
	if mark != "":
		head.add_child(ProductionWidgets.label(mark, HudCraftingVocab.FOR_TRIBE_MARK_FONT_SIZE, HudStyle.INK_DIM))
	if bool(order.get(HudCraftingVocab.ORDER_AUTO_KEY, false)):
		head.add_child(ProductionWidgets.chip(HudCraftingVocab.AUTO_TAG_TEXT, HudStyle.WARN))
	head.add_child(ProductionWidgets.label(HudCraftingVocab.ORDER_MADE_OF_COUNT_FORMAT % [made, count],
		HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK))
	wrap.add_child(head)
	if not part_of_kit:
		var meters := HBoxContainer.new()
		meters.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
		meters.add_child(_crew_bar(order, book))
		var work_total := _work_total(order)
		var fraction := clampf(float(order.get(HudCraftingVocab.ORDER_PROGRESS_KEY, 0.0)) / work_total, 0.0, 1.0) \
			if work_total > 0.0 else 0.0
		var bar := ProductionWidgets.bar(fraction, HudStyle.SIGNAL, HudProductionVocab.BAR_HEIGHT)
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		bar.mouse_filter = Control.MOUSE_FILTER_STOP
		bar.tooltip_text = _progress_tooltip(order, work_total, book)
		meters.add_child(bar)
		wrap.add_child(meters)
	var sub := _sub_text(order)
	if sub != "":
		var blocked := String(order.get(HudCraftingVocab.ORDER_BLOCKED_REASON_KEY, "")) != ""
		var ink: Color = HudStyle.INK_DIM
		if blocked:
			ink = HudCraftingVocab.REASON_COLORS.get(
				String(order.get(HudCraftingVocab.ORDER_BLOCKED_SEVERITY_KEY, "")),
				HudCraftingVocab.REASON_COLOR_QUIET)
		var line := ProductionWidgets.label(sub, HudProductionVocab.SMALL_FONT_SIZE, ink)
		line.clip_text = true
		line.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		line.custom_minimum_size = Vector2.ZERO
		line.tooltip_text = sub
		line.mouse_filter = Control.MOUSE_FILTER_STOP
		wrap.add_child(line)
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_top", HudProductionVocab.PLACE_ROW_PADDING_V)
	pad.add_theme_constant_override("margin_bottom", HudProductionVocab.PLACE_ROW_PADDING_V)
	pad.add_child(wrap)
	return pad

func _order_name(order: Dictionary, book: ProductionBook) -> String:
	return ProductionBenchRows.order_name(order, book)

func _work_total(order: Dictionary) -> float:
	var in_flight := maxi(int(order.get(HudCraftingVocab.ORDER_ITEMS_IN_FLIGHT_KEY, 0)),
		HudCraftingVocab.ORDER_MIN_ITEMS_IN_FLIGHT)
	return float(order.get(HudCraftingVocab.ORDER_WORK_KEY, 0.0)) * float(in_flight)

func _crew_bar(order: Dictionary, book: ProductionBook) -> Control:
	var at_tool := int(order.get(HudCraftingVocab.ORDER_CREW_AT_TOOL_KEY, 0))
	var by_hand := int(order.get(HudCraftingVocab.ORDER_CREW_BY_HAND_KEY, 0))
	var room := maxi(int(order.get(HudCraftingVocab.ORDER_CREW_CAP_KEY, 0)) - at_tool - by_hand, 0)
	var tool_id := String(order.get(HudCraftingVocab.ORDER_BENCH_TOOL_KEY, ""))
	var bar := CrewSplitMarks.build(0, at_tool, by_hand, _tool_name(tool_id, book), 0, false, 0, room)
	bar.custom_minimum_size.x = maxf(bar.custom_minimum_size.x, HudCraftingVocab.ORDER_CREW_BAR_WIDTH)
	bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return bar

## The bench tool's on-screen name — the display name of the recipe that makes it, lower-cased.
func _tool_name(tool_id: String, book: ProductionBook) -> String:
	if tool_id == "":
		return ""
	for recipe_variant in book.recipes:
		if not (recipe_variant is Dictionary):
			continue
		for output_variant in (recipe_variant as Dictionary).get(HudCraftingVocab.RECIPE_OUTPUTS_KEY, []):
			if output_variant is Dictionary and String((output_variant as Dictionary).get(
					HudCraftingVocab.RECIPE_OUTPUT_EQUIPMENT_ID_KEY, "")) == tool_id:
				var recipe_name := String((recipe_variant as Dictionary).get(HudCraftingVocab.RECIPE_DISPLAY_NAME_KEY, ""))
				if recipe_name != "":
					return recipe_name.to_lower()
	return tool_id

func _progress_tooltip(order: Dictionary, work_total: float, book: ProductionBook) -> String:
	var parts: Array[String] = [HudCraftingVocab.BENCH_PROGRESS_FORMAT % [
		float(order.get(HudCraftingVocab.ORDER_PROGRESS_KEY, 0.0)), work_total]]
	var rate := float(order.get(HudCraftingVocab.ORDER_RATE_PER_TURN_KEY, 0.0))
	if rate > 0.0:
		parts.append(HudCraftingVocab.BENCH_RATE_FORMAT % rate)
	var teaches := String(order.get(HudCraftingVocab.ORDER_TEACHES_KEY, ""))
	if teaches != "":
		parts.append(HudCraftingVocab.BENCH_TEACH_FORMAT % book.craft_name(teaches))
	return HudCraftingVocab.BENCH_SUB_SEPARATOR.join(parts)

## **ONE SUB LINE** — the sim's refusal VERBATIM when the order is blocked, else `<grade> · done in ≈T
## turns · <n> set aside`; a loan to the hunt rides either as a trailing clause. A blocked order quotes no
## estimate: "done in 3 turns" beside "Short 0.6 fibre" would promise progress that is not happening.
func _sub_text(order: Dictionary) -> String:
	var parts: Array[String] = []
	var blocked := String(order.get(HudCraftingVocab.ORDER_BLOCKED_REASON_KEY, ""))
	if blocked != "":
		parts.append(blocked)
	else:
		var grade := String(order.get(HudCraftingVocab.ORDER_OUTPUT_GRADE_KEY, ""))
		if grade != "":
			parts.append(grade)
		var rate := float(order.get(HudCraftingVocab.ORDER_RATE_PER_TURN_KEY, 0.0))
		if rate > 0.0:
			var remaining := _work_total(order) - float(order.get(HudCraftingVocab.ORDER_PROGRESS_KEY, 0.0))
			var turns := maxi(int(ceilf(remaining / rate)), HudCraftingVocab.BENCH_ESTIMATE_MIN_TURNS)
			parts.append(HudCraftingVocab.ORDER_ESTIMATE_ONE if turns == HudCraftingVocab.BENCH_ESTIMATE_MIN_TURNS
				else HudCraftingVocab.ORDER_ESTIMATE_FORMAT % turns)
		var aside := 0.0
		for row in order.get(HudCraftingVocab.ORDER_DRAWN_INPUTS_KEY, []):
			if row is Dictionary:
				aside += float((row as Dictionary).get(HudCraftingVocab.DRAWN_INPUT_AMOUNT_KEY, 0.0))
		if aside > 0.0:
			parts.append(HudCraftingVocab.ORDER_SET_ASIDE_FORMAT % ProductionWidgets.amount_text(aside))
	var lent := int(order.get(HudCraftingVocab.ORDER_LENT_TO_HUNT_KEY, 0))
	if lent > 0:
		parts.append(HudCraftingVocab.ORDER_LENT_FORMAT % lent)
	return HudCraftingVocab.BENCH_SUB_SEPARATOR.join(parts)

## **ONE KIT ORDER, ONE BOX** — the kit's name, how many are made, and its parts beneath.
func _kit_order_box(kit_order: int, orders: Array, bench: Dictionary, band: Dictionary,
		book: ProductionBook) -> Control:
	var record := {}
	for record_variant in bench.get(HudCraftingVocab.BENCH_KIT_ORDERS_KEY, []):
		if record_variant is Dictionary and int((record_variant as Dictionary).get(
				HudCraftingVocab.KIT_ORDER_ID_KEY, HudCraftingVocab.NO_KIT_ORDER)) == kit_order:
			record = record_variant
	var kit_id := String(record.get(HudCraftingVocab.KIT_ORDER_KIT_ID_KEY, ""))
	var kit_name := kit_id
	for need in band.get(HudCraftingVocab.BAND_KIT_NEEDS_KEY, []):
		if need is Dictionary and String((need as Dictionary).get(HudCraftingVocab.KIT_NEED_KIT_ID_KEY, "")) == kit_id:
			kit_name = String((need as Dictionary).get(HudCraftingVocab.KIT_NEED_DISPLAY_NAME_KEY, kit_id))
	var kits := int(record.get(HudCraftingVocab.KIT_ORDER_KITS_KEY, 0))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", HudCraftingVocab.ROW_SEPARATION)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var title := ProductionWidgets.label(HudCraftingVocab.KIT_ORDER_TITLE_FORMAT % [kit_name, kits],
		HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	head.add_child(ProductionWidgets.label(HudCraftingVocab.KIT_ORDER_PROGRESS_FORMAT % [
		int(record.get(HudCraftingVocab.KIT_ORDER_DONE_KEY, 0)), kits],
		HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM))
	box.add_child(head)
	var parts := MarginContainer.new()
	parts.add_theme_constant_override("margin_left", HudCraftingVocab.KIT_ORDER_PART_INDENT)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 0)
	for order in orders:
		if order is Dictionary and int((order as Dictionary).get(
				HudCraftingVocab.ORDER_KIT_ORDER_KEY, HudCraftingVocab.NO_KIT_ORDER)) == kit_order:
			column.add_child(_order_row(order, band, book, true))
	parts.add_child(column)
	box.add_child(parts)
	return box

# ---- suggestions -----------------------------------------------------------------------------------

## What to make next, in the sim's own order. Absent when nobody is going without.
func _suggestions(band: Dictionary, book: ProductionBook) -> Control:
	var suggestions: Array = band.get(HudCraftingVocab.BAND_CRAFT_SUGGESTIONS_KEY, [])
	if suggestions.is_empty():
		return null
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	section.add_child(ProductionWidgets.cap(HudProductionVocab.SECTION_SUGGESTED))
	var names := {}
	for good in ProductionModel.goods([band], book):
		names[String(good[HudProductionVocab.GOOD_ID])] = String(good[HudProductionVocab.GOOD_NAME])
	for suggestion_variant in suggestions:
		if not (suggestion_variant is Dictionary):
			continue
		var suggestion: Dictionary = suggestion_variant
		var item_id := String(suggestion.get(HudCraftingVocab.SUGGESTION_ITEM_ID_KEY, ""))
		var count := int(suggestion.get(HudCraftingVocab.SUGGESTION_COUNT_KEY, 0))
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 0)
		row.add_child(ProductionWidgets.label(HudCraftingVocab.SUGGESTION_TITLE_FORMAT % [
			String(names.get(item_id, item_id.capitalize())), count],
			HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK))
		var why := _consequence(suggestion)
		if why != "":
			row.add_child(ProductionWidgets.note(why, HudStyle.INK_FAINT))
		section.add_child(row)
	return section

## The ONE consequence a suggestion costs: the work it would add a turn, else who goes without.
func _consequence(suggestion: Dictionary) -> String:
	var work := float(suggestion.get(HudCraftingVocab.SUGGESTION_WORK_PER_TURN_KEY, 0.0))
	if work > 0.0:
		return HudCraftingVocab.SUGGESTION_WORK_FORMAT % ProductionWidgets.amount_text(work)
	var without := float(suggestion.get(HudCraftingVocab.SUGGESTION_WORKERS_WITHOUT_KEY, 0.0))
	if without > 0.0:
		return HudCraftingVocab.SUGGESTION_WITHOUT_FORMAT % [ProductionWidgets.amount_text(without),
			HudProductionVocab.WITHOUT_NOUN]
	return ""

# ---- kits ------------------------------------------------------------------------------------------

## The band's kits and what each is short. Absent when the band has none to order.
func _kits(band: Dictionary, book: ProductionBook) -> Control:
	var needs: Array = band.get(HudCraftingVocab.BAND_KIT_NEEDS_KEY, [])
	if needs.is_empty():
		return null
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	section.add_child(ProductionWidgets.cap(HudProductionVocab.SECTION_KITS))
	for need_variant in needs:
		if not (need_variant is Dictionary):
			continue
		var need: Dictionary = need_variant
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 0)
		row.add_child(ProductionWidgets.label(String(need.get(HudCraftingVocab.KIT_NEED_DISPLAY_NAME_KEY,
			String(need.get(HudCraftingVocab.KIT_NEED_KIT_ID_KEY, "")))),
			HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK))
		var short_parts: Array[String] = []
		for item_variant in need.get(HudCraftingVocab.KIT_NEED_ITEMS_KEY, []):
			var item: Dictionary = item_variant
			var short := int(item.get(HudCraftingVocab.KIT_ITEM_SHORT_KEY, 0))
			if short > 0:
				var item_id := String(item.get(HudCraftingVocab.KIT_ITEM_ID_KEY, ""))
				short_parts.append(HudCraftingVocab.KIT_REASON_SHORT_FORMAT % [item_id.capitalize(), short])
		if not short_parts.is_empty():
			row.add_child(ProductionWidgets.note(
				HudCraftingVocab.KIT_REASON_SHORT_SEPARATOR.join(short_parts), HudStyle.DANGER))
		section.add_child(row)
	return section
