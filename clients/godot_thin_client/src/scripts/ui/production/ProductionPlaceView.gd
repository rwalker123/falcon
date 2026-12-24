class_name ProductionPlaceView
extends VBoxContainer

## **THE DETAIL PANEL'S PLACE VIEW** — one band's bench (today's well, queue and kit orders), then what
## to make next, then its kits. THE BENCH IS ON TOP: it is the thing a player opened a place to read.
## Read-only except navigation (the `◂ good` link back to the good it was opened from).
##
## Every figure is the sim's — an order's rate, crew, cap and block are PUBLISHED, and the order's state
## word comes from `ProductionStates`, never from parsing the reason it carries.

signal back_requested
## The bench verbs, payload-free: the controller names the band. Same arguments the old panel's signals carried.
signal enqueue_requested(recipe_id: String, count: int)
signal order_count_changed(order: int, count: int)
signal order_remove_requested(order: int)
signal order_raise_requested(order: int)
signal priority_requested(order: int, level: String)
signal auto_requested(on: bool)
signal auto_skip_requested
signal kit_remove_requested(kit_order: int)
signal kit_raise_requested(kit_order: int)
signal kit_enqueue_requested(kit_id: String, kits: int, recipe_ids: Array)
## A picker opened or closed: the controller re-renders against the band it already holds.
signal view_changed

## VIEW state carried across the per-snapshot rebuild: which order's rank picker is open (one at a time).
var _priority_order: int = HudProductionVocab.NO_ORDER
## The suggestion whose recipe picker is open (an item id, `""` for none) and the recipe lit in it.
var _picker_item: String = ""
var _picker_choice: String = ""
## The panel has the room for two columns; the controller sets it before a render. Two columns are drawn only when
## the bench has both a bench side and kits (`is_split`).
var two_columns: bool = false
var _split: bool = false
## The herd-id → species label seam, handed in by the controller (a pen build names its species).
var herd_label_for_id: Callable = Callable()
## The kit whose picker is open (`""` for none), how many kits it would make, the recipe the player lit per
## item, and which kit orders have their parts unfolded.
var _kit_open: String = ""
var _kit_count: int = HudCraftingVocab.KIT_COUNT_MIN
var _kit_picks: Dictionary = {}
var _kit_unfolded: Dictionary = {}

func _init() -> void:
	name = "ProductionPlaceView"
	add_theme_constant_override("separation", HudProductionVocab.SECTION_SEPARATION)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL

## A band's place. `back_label` names the good it was opened from (`""` for none); `spare` is the idle
## count the labor UI already shows.
func render(band: Dictionary, spare: int, back_label: String, book: ProductionBook) -> void:
	_clear()
	if back_label != "":
		add_child(ProductionWidgets.back_button(back_label,
			func() -> void: back_requested.emit()))
	add_child(ProductionWidgets.label(TribeRoster.band_label(band), HudProductionVocab.TITLE_FONT_SIZE, HudStyle.INK))
	var left: Array = [_bench(band, spare, book)]
	var suggested := _suggestions(band, book)
	if suggested != null:
		left.append(suggested)
	var right: Array = []
	var kits := _kits(band, book)
	if kits != null:
		right.append(kits)
	_split = two_columns and not right.is_empty()
	if _split:
		# The bench and what to make next on the left, the kits beside them.
		ProductionColumns.add_two_up(self, left, right)
	else:
		for control in left + right:
			add_child(control)

## True when the last render drew the bench and the kits side by side.
func is_split() -> bool:
	return _split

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
	var auto_on := bool(bench.get(HudCraftingVocab.BENCH_AUTO_KEY, false))
	var wait_reason := String(bench.get(HudCraftingVocab.BENCH_AUTO_WAIT_REASON_KEY, ""))
	if orders.is_empty():
		# An idle bench says so, and with Auto on says why Auto queued nothing.
		var words := VBoxContainer.new()
		words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		words.add_theme_constant_override("separation", 0)
		words.add_child(ProductionWidgets.label(HudCraftingVocab.BENCH_IDLE_TITLE,
			HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK))
		var idle_sub := HudCraftingVocab.BENCH_IDLE_SUB
		if auto_on:
			idle_sub = HudCraftingVocab.AUTO_WAIT_FORMAT % wait_reason if wait_reason != "" \
				else HudCraftingVocab.AUTO_IDLE_SUB
		words.add_child(ProductionWidgets.note(idle_sub))
		top.add_child(words)
	else:
		top.add_child(_header_line(orders, bench, spare))
	# The Auto switch rides the header's trailing edge on an idle bench too: a standing statement about it.
	top.add_child(ProductionWidgets.auto_switch(auto_on, func(on: bool) -> void: auto_requested.emit(on)))
	well.add_child(top)
	section.add_child(well)
	if not orders.is_empty() and auto_on and wait_reason != "":
		section.add_child(ProductionWidgets.note(HudCraftingVocab.AUTO_WAIT_FORMAT % wait_reason))
	var aside := _set_aside_line(bench)
	if aside != null:
		section.add_child(aside)
	var boxed: Dictionary = {}
	for index in range(orders.size()):
		if not (orders[index] is Dictionary):
			continue
		var kit_order := int((orders[index] as Dictionary).get(
			HudCraftingVocab.ORDER_KIT_ORDER_KEY, HudCraftingVocab.NO_KIT_ORDER))
		if kit_order == HudCraftingVocab.NO_KIT_ORDER:
			section.add_child(_order_row(index, orders[index], bench, band, book, false))
		elif not boxed.has(kit_order):
			boxed[kit_order] = true
			section.add_child(_kit_order_box(kit_order, orders, bench, band, book))
	return section

## `2.2 set aside for the bench` (Σ amounts), its per-material split on the hover. Absent when nothing is.
func _set_aside_line(bench: Dictionary) -> Control:
	var rows: Array = bench.get(HudCraftingVocab.BENCH_SET_ASIDE_KEY, [])
	var total := _drawn_total(rows)
	if total <= 0.0:
		return null
	var line := ProductionWidgets.label(HudCraftingVocab.RAIL_SET_ASIDE_FORMAT % ProductionWidgets.amount_text(total),
		HudCraftingVocab.CRAFT_TRACK_FONT_SIZE, HudStyle.INK_DIM)
	line.mouse_filter = Control.MOUSE_FILTER_STOP
	line.tooltip_text = _drawn_clauses(rows)
	line.set_meta(HudCraftingVocab.RAIL_SET_ASIDE_META, total)
	return line

## Σ of a `{material_id, amount}` list.
static func _drawn_total(rows: Variant) -> float:
	var total := 0.0
	if rows is Array:
		for row in rows:
			if row is Dictionary:
				total += float((row as Dictionary).get(HudCraftingVocab.DRAWN_INPUT_AMOUNT_KEY, 0.0))
	return total

## `fibre 3.2 · hide 1.0` — a `{material_id, amount}` list in words, for a tooltip.
static func _drawn_clauses(rows: Variant) -> String:
	var clauses: Array[String] = []
	if rows is Array:
		for row in rows:
			if row is Dictionary:
				clauses.append(HudCraftingVocab.ASIDE_CLAUSE_FORMAT % [
					String((row as Dictionary).get(HudCraftingVocab.DRAWN_INPUT_MATERIAL_ID_KEY, "")),
					ProductionWidgets.amount_text(float((row as Dictionary).get(HudCraftingVocab.DRAWN_INPUT_AMOUNT_KEY, 0.0)))])
	return HudCraftingVocab.ASIDE_SEPARATOR.join(clauses)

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
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	line.custom_minimum_size = Vector2.ZERO
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return line

static func _crew_of(order: Dictionary) -> int:
	return int(order.get(HudCraftingVocab.ORDER_CREW_AT_TOOL_KEY, 0)) \
		+ int(order.get(HudCraftingVocab.ORDER_CREW_BY_HAND_KEY, 0))

## One order: its state dot, name, made of count, crew, a progress bar and one sub line.
func _order_row(index: int, order: Dictionary, bench: Dictionary, band: Dictionary, book: ProductionBook,
		part_of_kit: bool) -> Control:
	var count := int(order.get(HudCraftingVocab.ORDER_COUNT_KEY, 0))
	var made := int(order.get(HudCraftingVocab.ORDER_MADE_KEY, 0))
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", HudCraftingVocab.ROW_SEPARATION)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	head.add_child(ProductionWidgets.state_dot(ProductionStates.state_of_order(order)))
	var name_label := ProductionWidgets.label(_order_name(order, book), HudProductionVocab.BODY_FONT_SIZE,
		HudStyle.INK_DIM if part_of_kit else HudStyle.INK)
	name_label.custom_minimum_size = Vector2(HudProductionVocab.NAME_COLUMN_WIDTH, 0.0)
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head.add_child(name_label)
	var mark := HudCraftingVocab.for_tribe_mark(int(order.get(HudCraftingVocab.ORDER_FOR_TRIBE_KEY, 0)),
		maxi(count - made, 0), TribeRoster.is_ward(band))
	if mark != "":
		head.add_child(ProductionWidgets.label(mark, HudCraftingVocab.FOR_TRIBE_MARK_FONT_SIZE, HudStyle.INK_DIM))
	# The chief's own orders wear "Chief"; the bench's auto-craft ones wear "Auto". `by_chief` reads false when absent.
	if bool(order.get(HudCraftingVocab.ORDER_BY_CHIEF_KEY, false)):
		var chief := ProductionWidgets.chip(HudProductionVocab.CHIEF_TAG_TEXT, HudStyle.WARN)
		chief.mouse_filter = Control.MOUSE_FILTER_STOP
		chief.tooltip_text = HudProductionVocab.CHIEF_TAG_TOOLTIP
		chief.set_meta(HudCraftingVocab.ORDER_CHIEF_TAG_META, index)
		head.add_child(chief)
	elif bool(order.get(HudCraftingVocab.ORDER_AUTO_KEY, false)):
		var auto_chip := ProductionWidgets.chip(HudCraftingVocab.AUTO_TAG_TEXT, HudStyle.WARN)
		auto_chip.set_meta(HudCraftingVocab.ORDER_AUTO_TAG_META, index)
		head.add_child(auto_chip)
	head.add_child(_stepper(index, count, made))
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
		meters.add_child(_priority_link(index, order))
		var raise := ProductionWidgets.glyph_button(HudCraftingVocab.ORDER_RAISE_GLYPH,
			HudCraftingVocab.ORDER_RAISE_TOOLTIP, func() -> void: order_raise_requested.emit(index))
		if index == HudCraftingVocab.ORDER_HEAD_INDEX:
			# The head has nowhere to go up to; an invisible dead placeholder keeps the ✕ column aligned.
			raise.disabled = true
			raise.modulate = Color(1.0, 1.0, 1.0, 0.0)
			raise.mouse_filter = Control.MOUSE_FILTER_IGNORE
			raise.tooltip_text = ""
		else:
			raise.set_meta(HudCraftingVocab.ORDER_RAISE_META, index)
		meters.add_child(raise)
		var remove := ProductionWidgets.glyph_button(HudCraftingVocab.ORDER_REMOVE_GLYPH,
			HudCraftingVocab.ORDER_REMOVE_TOOLTIP_DRAWN if bool(order.get(HudCraftingVocab.ORDER_DRAWN_KEY, false))
			else HudCraftingVocab.ORDER_REMOVE_TOOLTIP_UNDRAWN,
			func() -> void: order_remove_requested.emit(index))
		remove.set_meta(HudCraftingVocab.ORDER_REMOVE_META, index)
		meters.add_child(remove)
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
		# Longer than a line goes in the tooltip, with the forecast of what the stock cannot cover.
		var forecast := ProductionSuggestionText.shortfall_text(order.get(HudCraftingVocab.ORDER_SHORT_TO_FINISH_KEY, []))
		line.tooltip_text = sub if forecast == "" else HudCraftingVocab.ORDER_TOOLTIP_LINE_JOIN.join(
			PackedStringArray([sub, forecast]))
		line.mouse_filter = Control.MOUSE_FILTER_STOP
		wrap.add_child(line)
	if not part_of_kit:
		if _skip_applies(index, order, bench):
			# The amber underlined link, as the bench has always drawn it.
			var holder := MarginContainer.new()
			holder.add_theme_constant_override("margin_top", HudCraftingVocab.AUTO_SKIP_TOP_MARGIN)
			var skip := HudWidgets.build_inline_link(HudCraftingVocab.AUTO_SKIP_LINK, HudStyle.WARN,
				func() -> void: auto_skip_requested.emit())
			ProductionWidgets.raise_to_floor(skip)
			skip.set_meta(HudCraftingVocab.AUTO_SKIP_META, true)
			skip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			holder.add_child(skip)
			wrap.add_child(holder)
		if _priority_order == index:
			wrap.add_child(ProductionWidgets.raise_to_floor(HudWidgets.build_work_priority_picker(func(level: String) -> void:
				_priority_order = HudProductionVocab.NO_ORDER
				priority_requested.emit(index, HudWorkVocab.work_priority_of(level)),
				HudWorkVocab.work_priority_of(order.get(HudCraftingVocab.ORDER_PRIORITY_KEY, HudWorkVocab.WORK_PRIORITY_NORMAL)))))
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_top", HudProductionVocab.PLACE_ROW_PADDING_V)
	pad.add_theme_constant_override("margin_bottom", HudProductionVocab.PLACE_ROW_PADDING_V)
	pad.add_child(wrap)
	return pad

## `− made/count +` on one order, addressing it by its published index. `−` is dead at `made + 1`: a count at
## or below `made` would finish the order, and stopping one is the ✕'s job.
func _stepper(index: int, count: int, made: int) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 0)
	var minus := ProductionWidgets.glyph_button(HudCraftingVocab.ORDER_COUNT_DECREMENT, "",
		func() -> void: order_count_changed.emit(index, count - 1))
	minus.disabled = count - 1 <= made
	minus.tooltip_text = HudCraftingVocab.ORDER_COUNT_FLOOR_TOOLTIP if minus.disabled else HudCraftingVocab.ORDER_COUNT_TOOLTIP
	minus.set_meta(HudCraftingVocab.ORDER_DECREMENT_META, index)
	row.add_child(minus)
	var face := ProductionWidgets.label(HudCraftingVocab.ORDER_MADE_OF_COUNT_FORMAT % [made, count],
		HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK)
	face.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	face.custom_minimum_size = Vector2(HudCraftingVocab.ORDER_COUNT_WIDTH, 0.0)
	HudWidgets.set_label_tooltip(face, HudCraftingVocab.ORDER_COUNT_TOOLTIP)
	row.add_child(face)
	var plus := ProductionWidgets.glyph_button(HudCraftingVocab.ORDER_COUNT_INCREMENT,
		HudCraftingVocab.ORDER_COUNT_TOOLTIP, func() -> void: order_count_changed.emit(index, count + 1))
	plus.set_meta(HudCraftingVocab.ORDER_INCREMENT_META, index)
	row.add_child(plus)
	return row

## **SKIP LIVES ON A WAITING AUTO HEAD** only when what stops it is a shortage (`danger`): the server's skip
## check ignores the crew prompt, so a link on `No spare hands` would be refused.
func _skip_applies(index: int, order: Dictionary, bench: Dictionary) -> bool:
	return bool(bench.get(HudCraftingVocab.BENCH_AUTO_KEY, false)) \
		and index == HudCraftingVocab.ORDER_HEAD_INDEX \
		and bool(order.get(HudCraftingVocab.ORDER_AUTO_KEY, false)) \
		and String(order.get(HudCraftingVocab.ORDER_BLOCKED_REASON_KEY, "")) != "" \
		and String(order.get(HudCraftingVocab.ORDER_BLOCKED_SEVERITY_KEY, "")) == HudCraftingVocab.SEVERITY_DANGER

func _priority_link(index: int, order: Dictionary) -> Control:
	var level := HudWorkVocab.work_priority_of(
		order.get(HudCraftingVocab.ORDER_PRIORITY_KEY, HudWorkVocab.WORK_PRIORITY_NORMAL))
	var ink := HudStyle.INK if level == HudWorkVocab.WORK_PRIORITY_NORMAL else HudWorkVocab.work_priority_ink(level)
	var link := HudWidgets.build_inline_link(
		HudCraftingVocab.ORDER_PRIORITY_FORMAT % String(HudWorkVocab.WORK_PRIORITY_FACES[level]), ink,
		func() -> void:
			_priority_order = HudProductionVocab.NO_ORDER if _priority_order == index else index
			view_changed.emit())
	ProductionWidgets.raise_to_floor(link)
	link.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var tip_lines: Array = [HudWorkVocab.WORK_PRIORITY_HINT]
	if level == HudWorkVocab.WORK_PRIORITY_HIGH:
		tip_lines.append(HudCraftingVocab.ORDER_PRIORITY_HIGH_TIP)
	link.tooltip_text = HudFormat.join_tooltip_lines(tip_lines)
	link.set_meta(HudCraftingVocab.ORDER_PRIORITY_LINK_META, index)
	return link

func _order_name(order: Dictionary, book: ProductionBook) -> String:
	return ProductionBenchRows.order_name(order, book)

func _work_total(order: Dictionary) -> float:
	return ProductionBenchRows.work_total(order)

func _crew_bar(order: Dictionary, book: ProductionBook) -> Control:
	var at_tool := int(order.get(HudCraftingVocab.ORDER_CREW_AT_TOOL_KEY, 0))
	var by_hand := int(order.get(HudCraftingVocab.ORDER_CREW_BY_HAND_KEY, 0))
	var room := maxi(int(order.get(HudCraftingVocab.ORDER_CREW_CAP_KEY, 0)) - at_tool - by_hand, 0)
	var tool_id := String(order.get(HudCraftingVocab.ORDER_BENCH_TOOL_KEY, ""))
	var bar := CrewSplitMarks.build(0, at_tool, by_hand, _tool_name(tool_id, book), 0, false, 0, room)
	bar.custom_minimum_size.x = maxf(bar.custom_minimum_size.x, HudCraftingVocab.ORDER_CREW_BAR_WIDTH)
	bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	bar.align_start = true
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

func _progress_tooltip(order: Dictionary, _work_total_unused: float, book: ProductionBook) -> String:
	return ProductionBenchRows.progress_tooltip(order, book)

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

## **ONE KIT ORDER, ONE BOX, drawn where its first part sits** — a status word (WORKING when the sim staffed
## any part, WAITING when every part has a `danger` refusal, else QUEUED), `<Kit> ×N`, a progress bar and
## `made of total` (`done + Σ made` over `done + Σ count`), the parts summed on a sub-line while folded, and
## the WHOLE kit's ↑ (absent at index 0) and ✕. Unfolded, each part has a `− made/count +` addressing it by
## its own order index and no ↑ or ✕: the kit moves and goes as one.
func _kit_order_box(kit_order: int, orders: Array, bench: Dictionary, band: Dictionary,
		book: ProductionBook) -> Control:
	var record := {}
	for record_variant in bench.get(HudCraftingVocab.BENCH_KIT_ORDERS_KEY, []):
		if record_variant is Dictionary and int((record_variant as Dictionary).get(
				HudCraftingVocab.KIT_ORDER_ID_KEY, HudCraftingVocab.NO_KIT_ORDER)) == kit_order:
			record = record_variant
	var kit_id := String(record.get(HudCraftingVocab.KIT_ORDER_KIT_ID_KEY, ""))
	var kit_label := ProductionKits.kit_name(ProductionKits.need_in(band, kit_id), kit_id)
	var made := int(record.get(HudCraftingVocab.KIT_ORDER_DONE_KEY, 0))
	var pending := 0
	var working := false
	var all_waiting := true
	var part_indices: Array[int] = []
	var summary: Array[String] = []
	for index in range(orders.size()):
		if not (orders[index] is Dictionary) or int((orders[index] as Dictionary).get(
				HudCraftingVocab.ORDER_KIT_ORDER_KEY, HudCraftingVocab.NO_KIT_ORDER)) != kit_order:
			continue
		var order: Dictionary = orders[index]
		var count := int(order.get(HudCraftingVocab.ORDER_COUNT_KEY, 0))
		var part_made := int(order.get(HudCraftingVocab.ORDER_MADE_KEY, 0))
		part_indices.append(index)
		made += part_made
		pending += maxi(count - part_made, 0)
		if String(order.get(HudCraftingVocab.ORDER_BLOCKED_SEVERITY_KEY, "")) != HudCraftingVocab.SEVERITY_DANGER:
			all_waiting = false
		if _crew_of(order) > 0:
			working = true
		var recipe := book.recipe(String(order.get(HudCraftingVocab.ORDER_RECIPE_ID_KEY, "")))
		var item_name := String(recipe.get(HudCraftingVocab.RECIPE_DISPLAY_NAME_KEY, ""))
		if item_name == "":
			item_name = String(order.get(HudCraftingVocab.ORDER_RECIPE_ID_KEY, ""))
		summary.append(HudCraftingVocab.KIT_ORDER_PART_FORMAT % [item_name, part_made, count])
	var total := made + pending
	var status_text := HudCraftingVocab.ORDER_STATUS_QUEUED
	var status_ink: Color = HudStyle.INK_DIM
	if working:
		status_text = HudCraftingVocab.ORDER_STATUS_WORKING
		status_ink = HudStyle.HEALTHY
	elif all_waiting and not part_indices.is_empty():
		status_text = HudCraftingVocab.ORDER_STATUS_WAITING
		status_ink = HudStyle.DANGER

	var box := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = HudStyle.PANEL_SOLID
	style.border_color = HudStyle.LINE_SOFT
	style.set_border_width_all(HudCraftingVocab.KIT_ORDER_BOX_BORDER_WIDTH)
	style.set_corner_radius_all(HudCraftingVocab.KIT_ORDER_BOX_CORNER_RADIUS)
	style.content_margin_left = HudCraftingVocab.KIT_ORDER_BOX_PADDING_H
	style.content_margin_right = HudCraftingVocab.KIT_ORDER_BOX_PADDING_H
	style.content_margin_top = HudCraftingVocab.KIT_ORDER_BOX_PADDING_V
	style.content_margin_bottom = HudCraftingVocab.KIT_ORDER_BOX_PADDING_V
	box.add_theme_stylebox_override("panel", style)
	box.set_meta(HudCraftingVocab.KIT_ORDER_BOX_META, kit_order)
	var inner := VBoxContainer.new()
	inner.add_theme_constant_override("separation", 0)
	box.add_child(inner)

	var unfolded := bool(_kit_unfolded.get(kit_order, false))
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var fold := Button.new()
	fold.text = HudCraftingVocab.GROUP_HEAD_CARET_OPEN if unfolded else HudCraftingVocab.GROUP_HEAD_CARET_FOLDED
	fold.flat = true
	fold.focus_mode = Control.FOCUS_NONE
	fold.tooltip_text = HudCraftingVocab.KIT_ORDER_FOLD_TOOLTIP
	for state in ["normal", "hover", "pressed", "focus"]:
		fold.add_theme_stylebox_override(state, HudStyle.empty_stylebox())
	fold.add_theme_font_size_override("font_size", HudCraftingVocab.KIT_ORDER_FOLD_FONT_SIZE)
	fold.custom_minimum_size = Vector2(HudCraftingVocab.KIT_ORDER_FOLD_WIDTH, 0.0)
	fold.add_theme_color_override("font_color", HudStyle.INK_DIM)
	fold.add_theme_color_override("font_hover_color", HudStyle.INK)
	fold.set_meta(HudCraftingVocab.KIT_ORDER_FOLD_META, kit_order)
	var toggle := func() -> void:
		_kit_unfolded[kit_order] = not bool(_kit_unfolded.get(kit_order, false))
		view_changed.emit()
	fold.pressed.connect(toggle)
	head.add_child(fold)
	# The whole row is the target, not just the caret: the labels pass a press through to the head.
	head.mouse_filter = Control.MOUSE_FILTER_STOP
	head.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and (event as InputEventMouseButton).pressed \
				and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			toggle.call())
	var words := VBoxContainer.new()
	words.add_theme_constant_override("separation", 0)
	words.custom_minimum_size.x = HudProductionVocab.WORDS_COLUMN_WIDTH
	var title_line := HBoxContainer.new()
	title_line.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var status := ProductionWidgets.label(status_text.to_upper(), HudCraftingVocab.ORDER_STATUS_FONT_SIZE, status_ink)
	status.set_meta(HudCraftingVocab.KIT_ORDER_STATUS_META, kit_order)
	title_line.add_child(status)
	var title := ProductionWidgets.label(HudCraftingVocab.KIT_ORDER_TITLE_FORMAT % [kit_label,
		int(record.get(HudCraftingVocab.KIT_ORDER_KITS_KEY, 0))], HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK)
	title.set_meta(HudCraftingVocab.KIT_ORDER_TITLE_META, kit_order)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_line.add_child(title)
	var progress := ProductionWidgets.label(HudCraftingVocab.KIT_ORDER_PROGRESS_FORMAT % [made, total],
		HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM)
	progress.set_meta(HudCraftingVocab.KIT_ORDER_PROGRESS_META, kit_order)
	title_line.add_child(progress)
	words.add_child(title_line)
	var bar := ProductionWidgets.bar(float(made) / float(total) if total > 0 else 0.0, HudStyle.HEALTHY,
		HudCraftingVocab.KIT_ORDER_BAR_HEIGHT)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.add_child(bar)
	if not unfolded:
		var sub := ProductionWidgets.note(HudCraftingVocab.KIT_ORDER_PART_SEPARATOR.join(summary), HudStyle.INK_FAINT)
		sub.set_meta(HudCraftingVocab.KIT_ORDER_SUMMARY_META, kit_order)
		words.add_child(sub)
	head.add_child(words)
	var first_index: int = part_indices[0] if not part_indices.is_empty() else 0
	if first_index != HudCraftingVocab.ORDER_HEAD_INDEX:
		var raise := ProductionWidgets.glyph_button(HudCraftingVocab.ORDER_RAISE_GLYPH,
			HudCraftingVocab.KIT_ORDER_RAISE_TOOLTIP, func() -> void: kit_raise_requested.emit(kit_order))
		raise.set_meta(HudCraftingVocab.KIT_ORDER_RAISE_META, kit_order)
		head.add_child(raise)
	var remove := ProductionWidgets.glyph_button(HudCraftingVocab.ORDER_REMOVE_GLYPH,
		HudCraftingVocab.KIT_ORDER_REMOVE_TOOLTIP, func() -> void: kit_remove_requested.emit(kit_order))
	remove.set_meta(HudCraftingVocab.KIT_ORDER_REMOVE_META, kit_order)
	head.add_child(remove)
	inner.add_child(head)
	if unfolded:
		for index in part_indices:
			inner.add_child(_kit_part_row(index, orders[index], book))
	return box

## **ONE PART OF A KIT ORDER** — its name and status word, its reason or forecast beneath, and a
## `− made/count +` that addresses the part by its own order index. No ↑ and no ✕.
func _kit_part_row(index: int, order: Dictionary, book: ProductionBook) -> Control:
	var count := int(order.get(HudCraftingVocab.ORDER_COUNT_KEY, 0))
	var made := int(order.get(HudCraftingVocab.ORDER_MADE_KEY, 0))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	row.set_meta(HudCraftingVocab.KIT_ORDER_PART_META, index)
	var indent := Control.new()
	indent.custom_minimum_size = Vector2(HudCraftingVocab.KIT_ORDER_PART_INDENT, 0.0)
	row.add_child(indent)
	var words := VBoxContainer.new()
	words.custom_minimum_size.x = HudProductionVocab.WORDS_COLUMN_WIDTH - HudCraftingVocab.KIT_ORDER_PART_INDENT
	words.add_theme_constant_override("separation", 0)
	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", HudCraftingVocab.KIT_ORDER_PART_STATUS_MARGIN)
	name_row.add_child(ProductionWidgets.label(_order_name(order, book), HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK_DIM))
	var status_text := HudCraftingVocab.ORDER_STATUS_QUEUED
	var status_ink: Color = HudStyle.INK_DIM
	if _crew_of(order) > 0:
		status_text = HudCraftingVocab.ORDER_STATUS_WORKING
		status_ink = HudStyle.HEALTHY
	elif String(order.get(HudCraftingVocab.ORDER_BLOCKED_SEVERITY_KEY, "")) == HudCraftingVocab.SEVERITY_DANGER:
		status_text = HudCraftingVocab.ORDER_STATUS_WAITING
		status_ink = HudStyle.DANGER
	var status := ProductionWidgets.label(status_text.to_upper(), HudCraftingVocab.ORDER_STATUS_FONT_SIZE, status_ink)
	status.set_meta(HudCraftingVocab.KIT_ORDER_PART_STATUS_META, index)
	name_row.add_child(status)
	words.add_child(name_row)
	var blocked := String(order.get(HudCraftingVocab.ORDER_BLOCKED_REASON_KEY, ""))
	if blocked != "":
		var reason := ProductionWidgets.note(blocked, HudStyle.INK_FAINT)
		reason.set_meta(HudCraftingVocab.ORDER_REASON_META, index)
		words.add_child(reason)
	else:
		var forecast := ProductionSuggestionText.shortfall_text(order.get(HudCraftingVocab.ORDER_SHORT_TO_FINISH_KEY, []))
		if forecast != "":
			var forecast_label := ProductionWidgets.note(forecast, HudStyle.INK_FAINT)
			forecast_label.set_meta(HudCraftingVocab.ORDER_SHORT_TO_FINISH_META, index)
			words.add_child(forecast_label)
	row.add_child(words)
	row.add_child(_stepper(index, count, made))
	return row

static func _first_index_of_kit(orders: Array, kit_order: int) -> int:
	for index in range(orders.size()):
		if orders[index] is Dictionary and int((orders[index] as Dictionary).get(
				HudCraftingVocab.ORDER_KIT_ORDER_KEY, HudCraftingVocab.NO_KIT_ORDER)) == kit_order:
			return index
	return HudCraftingVocab.ORDER_HEAD_INDEX

# ---- suggestions -----------------------------------------------------------------------------------

## What to make next, in the sim's own order (never re-sorted or capped). Absent when nobody is going without.
## Coming-up-only entries sit under a small subhead, drawn only when one exists.
func _suggestions(band: Dictionary, book: ProductionBook) -> Control:
	var suggestions: Array = band.get(HudCraftingVocab.BAND_CRAFT_SUGGESTIONS_KEY, [])
	if suggestions.is_empty():
		return null
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	section.add_child(ProductionWidgets.cap(HudProductionVocab.SECTION_SUGGESTED))
	if _picker_item != "" and not _picker_still_valid(band, suggestions, book):
		_picker_item = ""
	var skipped: Array = (band.get(HudCraftingVocab.BAND_BENCH_KEY, {}) as Dictionary).get(
		HudCraftingVocab.BENCH_AUTO_SKIPPED_KEY, [])
	var coming_up_head_drawn := false
	for suggestion_variant in suggestions:
		if not (suggestion_variant is Dictionary):
			continue
		var suggestion: Dictionary = suggestion_variant
		var item_id := String(suggestion.get(HudCraftingVocab.SUGGESTION_ITEM_ID_KEY, ""))
		if ProductionSuggestionText.is_coming_up_only(suggestion) and not coming_up_head_drawn:
			coming_up_head_drawn = true
			section.add_child(ProductionWidgets.cap(HudCraftingVocab.SUGGESTIONS_COMING_UP_HEAD))
		var offers := ProductionMakePicker.offers_for(band, item_id, book)
		section.add_child(_suggestion_row(suggestion, band, offers, skipped.has(item_id), book))
		if _picker_item == item_id:
			section.add_child(_recipe_picker(ProductionSuggestionText.item_name(item_id, offers), offers,
				int(suggestion.get(HudCraftingVocab.SUGGESTION_COUNT_KEY, 0)), book))
	return section

## **ONE SUGGESTION: two lines and a Queue.** The item and its count (with a `for the tribe` mark), then the
## ONE consequence, in WARN where people work short now and quiet for a bench tool or a coming-up entry; the
## sources ride the row's hover. A shortfall line (the whole count against the stock the queue leaves) sits
## under it, or the faint `Auto skipped` note when Auto passed the item over.
func _suggestion_row(suggestion: Dictionary, band: Dictionary, offers: Array, skipped: bool,
		book: ProductionBook) -> Control:
	var item_id := String(suggestion.get(HudCraftingVocab.SUGGESTION_ITEM_ID_KEY, ""))
	var count := int(suggestion.get(HudCraftingVocab.SUGGESTION_COUNT_KEY, 0))
	var coming_up_only := ProductionSuggestionText.is_coming_up_only(suggestion)
	var material := ProductionSuggestionText.is_material(offers)
	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 0)
	row.tooltip_text = ProductionSuggestionText.coming_up_tooltip(suggestion) if coming_up_only \
		else ProductionSuggestionText.tooltip(suggestion, material, book)
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.set_meta(HudCraftingVocab.SUGGESTION_META, item_id)
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var words := VBoxContainer.new()
	words.add_theme_constant_override("separation", 0)
	words.custom_minimum_size.x = HudProductionVocab.WORDS_COLUMN_WIDTH
	var title_line := HBoxContainer.new()
	title_line.add_theme_constant_override("separation", HudCraftingVocab.FOR_TRIBE_MARK_SEPARATION)
	var title := ProductionWidgets.label(HudCraftingVocab.SUGGESTION_TITLE_FORMAT % [
		ProductionSuggestionText.item_name(item_id, offers), count],
		HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK)
	title_line.add_child(title)
	var tribe_mark := HudCraftingVocab.for_tribe_mark(
		int(suggestion.get(HudCraftingVocab.SUGGESTION_FOR_TRIBE_COUNT_KEY, 0)), count, TribeRoster.is_ward(band))
	if tribe_mark != "":
		title_line.add_child(ProductionWidgets.label(tribe_mark, HudCraftingVocab.FOR_TRIBE_MARK_FONT_SIZE,
			HudStyle.INK_DIM))
	words.add_child(title_line)
	var why: Label
	if coming_up_only:
		# NEUTRAL: nobody is without it yet, so no amber - only when the stock runs out.
		why = ProductionWidgets.note(ProductionSuggestionText.wear_out_text(suggestion), HudStyle.INK_DIM)
	else:
		var text := ProductionSuggestionText.consequence(suggestion, offers, book, herd_label_for_id)
		var upcoming := int(suggestion.get(HudCraftingVocab.SUGGESTION_UPCOMING_COUNT_KEY, 0))
		if upcoming > 0:
			text += HudCraftingVocab.SUGGESTION_WEARING_OUT_NOTE_FORMAT % upcoming
		# AMBER: people are working short right now. A bench tool is an opportunity and nobody is short.
		var bench_tool := not ProductionSuggestionText.bench_source(suggestion).is_empty()
		why = ProductionWidgets.note(text, HudStyle.INK_DIM if bench_tool else HudStyle.WARN)
	words.add_child(why)
	var short_text := ProductionSuggestionText.shortfall_text(
		suggestion.get(HudCraftingVocab.SUGGESTION_SHORTFALLS_KEY, []),
		HudCraftingVocab.SUGGESTION_SHORTFALL_TAIL_FORMAT, count)
	if skipped:
		# The name and consequence dim; the red shortfall gives way to the faint skipped note. Queue stays live.
		title.modulate.a = HudCraftingVocab.AUTO_SKIPPED_DIM_ALPHA
		why.modulate.a = HudCraftingVocab.AUTO_SKIPPED_DIM_ALPHA
		words.add_child(ProductionWidgets.note(ProductionSuggestionText.auto_skipped_note(offers), HudStyle.INK_FAINT))
	elif short_text != "":
		var short_line := ProductionWidgets.note(short_text, HudStyle.INK_FAINT)
		short_line.tooltip_text = short_text
		short_line.mouse_filter = Control.MOUSE_FILTER_STOP
		words.add_child(short_line)
	line.add_child(words)
	var action := VBoxContainer.new()
	action.add_theme_constant_override("separation", 0)
	action.add_child(_queue_button(item_id, count, offers))
	line.add_child(action)
	row.add_child(line)
	# A refused item keeps its row: a dead Queue with the offer's own reason under it, in the faint ink.
	if not ProductionMakePicker.any_queueable(offers) and not offers.is_empty():
		var reason := String(ProductionMakePicker.refusal_of(offers).get(HudCraftingVocab.OFFER_REASON_KEY, ""))
		if reason != "":
			row.add_child(ProductionWidgets.note(reason, HudStyle.INK_FAINT))
	return row

## **QUEUE** — live when any recipe of the item is `queueable`, short of material or not. One recipe queues
## the suggestion's whole count at once; several open the recipe picker under the row.
func _queue_button(item_id: String, count: int, offers: Array) -> Control:
	var button := Button.new()
	button.text = HudCraftingVocab.SUGGESTION_QUEUE_LABEL
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
	HudStyle.apply_button(button, "primary")
	button.set_meta(HudCraftingVocab.SUGGESTION_QUEUE_META, item_id)
	button.disabled = count < 1 or not ProductionMakePicker.any_queueable(offers)
	if button.disabled:
		return button
	if offers.size() == 1:
		var recipe_id := String((offers[0] as Dictionary).get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))
		button.pressed.connect(func() -> void: enqueue_requested.emit(recipe_id, count))
	else:
		button.pressed.connect(func() -> void:
			_picker_item = "" if _picker_item == item_id else item_id
			_picker_choice = ProductionMakePicker.default_choice(offers)
			view_changed.emit())
	return button

func _recipe_picker(item_name: String, offers: Array, count: int, book: ProductionBook) -> Control:
	if not ProductionMakePicker.choice_is_queueable(offers, _picker_choice):
		_picker_choice = ProductionMakePicker.default_choice(offers)
	return ProductionMakePicker.build(item_name, offers, book, _picker_choice, count, false,
		func(recipe_id: String) -> void: _picker_choice = recipe_id,
		Callable(),
		func() -> void:
			var chosen := _picker_choice
			_picker_item = ""
			if chosen != "":
				enqueue_requested.emit(chosen, count)
			view_changed.emit(),
		func() -> void:
			_picker_item = ""
			view_changed.emit())

## The picker's suggestion must still be published and still have several recipes to choose between.
func _picker_still_valid(band: Dictionary, suggestions: Array, book: ProductionBook) -> bool:
	for suggestion in suggestions:
		if suggestion is Dictionary and String((suggestion as Dictionary).get(
				HudCraftingVocab.SUGGESTION_ITEM_ID_KEY, "")) == _picker_item:
			return ProductionMakePicker.offers_for(band, _picker_item, book).size() > 1
	return false

# ---- kits ------------------------------------------------------------------------------------------

## The band's kits, folded to one row each. Absent when the band has none to order.
func _kits(band: Dictionary, book: ProductionBook) -> Control:
	var callbacks := {
		"toggle": func(kit_id: String) -> void:
			_kit_open = "" if _kit_open == kit_id else kit_id
			_kit_count = HudCraftingVocab.KIT_COUNT_MIN
			_kit_picks = {}
			view_changed.emit(),
		"count": func(count: int) -> void:
			_kit_count = maxi(count, HudCraftingVocab.KIT_COUNT_MIN)
			view_changed.emit(),
		"pick": func(item_id: String, recipe_id: String) -> void:
			_kit_picks[item_id] = recipe_id
			view_changed.emit(),
		"start": func(kit_id: String, kits: int, recipe_ids: Array) -> void:
			_reset_kit_picker()
			if not recipe_ids.is_empty():
				kit_enqueue_requested.emit(kit_id, kits, recipe_ids)
			view_changed.emit(),
		"cancel": func() -> void:
			_reset_kit_picker()
			view_changed.emit(),
	}
	if _kit_open != "" and ProductionKits.need_in(band, _kit_open).is_empty():
		_reset_kit_picker()
	return ProductionKitSection.build(band, book, _kit_open, _kit_count, _kit_picks, callbacks)

func _reset_kit_picker() -> void:
	_kit_open = ""
	_kit_count = HudCraftingVocab.KIT_COUNT_MIN
	_kit_picks = {}
