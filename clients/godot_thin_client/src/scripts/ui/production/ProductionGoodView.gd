class_name ProductionGoodView
extends VBoxContainer

## **THE DETAIL PANEL'S GOOD VIEW** — what the scope holds of one good, what it makes of it each turn and
## where, what it is made from, and which places could make it. Read-only except navigation: an input
## tile picks that good, a place row opens that place. An empty section is absent.
##
## Held is today's material-rail content (a material's lots with their trait chips and its craft track)
## or an item's count by grade, with the good's rate per turn beside it; made from is the suggested recipe's
## inputs, each held against needed; "Who's making it" lists only the places with an order for THIS good (absent
## when none). Make: one band in scope shows the recipe picker under Held; several bands show one Make button
## there, which opens the band picker (`ProductionBandPicker`) inline.

signal good_picked(key: String)
signal place_opened(entity: int)
## Make on a band's bench: the band's entity, the recipe chosen and how many. The controller names the band.
signal make_requested(entity: int, recipe_id: String, count: int)
## A picker opened or closed: the controller re-renders against what it already holds.
signal view_changed
## The back link was pressed (the controller knows where it goes).
signal back_requested
## The picker's list was resized: the panel holding this view fits its height again.
signal fit_requested

## VIEW state carried across the per-snapshot rebuild: the good the picker was opened for, the recipe lit in the
## one-band picker and its half-set count; for the band picker whether it is open, the ticked bands, its count
## and its list's scroll position. The good or the scope changing resets all of it.
var _make_good: String = ""
var _scope_key: String = ""
var _make_choice: String = ""
var _make_count: int = HudCraftingVocab.MAKE_ORDER_COUNT
var _bands_open: bool = false
var _bands_ticks: Dictionary = {}
var _bands_count: int = HudCraftingVocab.MAKE_ORDER_COUNT
var _bands_scroll: int = 0
## How many rows the picker's list shows, fitted to the room after layout; and whether the picker was just
## opened, so the panel scrolls to its footer once (never again: the player's own scroll is not fought).
var _bands_rows: int = HudProductionVocab.BAND_VISIBLE_ROWS
var _reveal_footer: bool = false
## What the panel's content may use of height, asked after layout (set by the controller).
var room_height: Callable = Callable()
## What the last render held, so a press evaluates against the newest snapshot.
var _members: Array = []
var _book: ProductionBook = null
var _good_id: String = ""
var _good_key: String = ""

func _init() -> void:
	name = "ProductionGoodView"
	add_theme_constant_override("separation", HudProductionVocab.SECTION_SEPARATION)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL

func render(good: Dictionary, members: Array, book: ProductionBook, back_label: String = "", scope_key: String = "",
		back_mark: Dictionary = {}) -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	if String(good[HudProductionVocab.GOOD_KEY]) != _make_good or scope_key != _scope_key:
		_make_good = String(good[HudProductionVocab.GOOD_KEY])
		_scope_key = scope_key
		_make_choice = ""
		_make_count = HudCraftingVocab.MAKE_ORDER_COUNT
		_close_band_picker()
	_members = members
	_book = book
	_good_id = String(good[HudProductionVocab.GOOD_ID])
	_good_key = String(good[HudProductionVocab.GOOD_KEY])
	if back_label != "":
		add_child(ProductionWidgets.back_button(back_label,
			func() -> void: back_requested.emit(), back_mark))
	var role_line := _title(good, book)
	if role_line != null:
		add_child(role_line)
	var held := _held_section(good, members, book)
	var lasting := _flow_section(good, members, book)
	var make: Control = null
	if members.size() == 1:
		make = _make_single(good, members[0], book)
	else:
		make = _make_several(good, members, book)
	var from := _from_section(good, members, book)
	var benches := _benches_section(good, members, book)
	# ONE column, in the order the sections read down the panel.
	for section in _present([held, lasting, make, from, benches]):
		add_child(section)
	if _bands_open:
		_fit_picker.call_deferred()

static func _present(sections: Array) -> Array:
	var out: Array = []
	for section in sections:
		if section != null:
			out.append(section)
	return out

## The good's name is the bench section's heading, so only its role line (what it is for) is printed here.
func _title(good: Dictionary, book: ProductionBook) -> Control:
	var offer: Dictionary = good[HudProductionVocab.GOOD_OFFER]
	if offer.is_empty():
		return null
	var role := ProductionRoles.role_line(offer, book)
	if role == "":
		return null
	var role_label := ProductionWidgets.label(role, HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK_FAINT)
	role_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	role_label.custom_minimum_size = Vector2.ZERO
	var benefit := ProductionRoles.tool_benefit(offer, book)
	if not benefit.is_empty():
		role_label.tooltip_text = String(benefit[HudProductionVocab.TOOLTIP])
		role_label.mouse_filter = Control.MOUSE_FILTER_STOP
	return role_label

# ---- held ------------------------------------------------------------------------------------------

func _held_section(good: Dictionary, members: Array, book: ProductionBook) -> Control:
	var rows: Array[Control] = []
	if String(good[HudProductionVocab.GOOD_KIND]) == HudProductionVocab.KIND_ITEM:
		for line in ProductionModel.grade_lines(good, members, book):
			rows.append(_grade_line(line, book))
	else:
		var material := book.material(String(good[HudProductionVocab.GOOD_ID]))
		var track := _craft_track(String(material.get(HudCraftingVocab.MATERIAL_CRAFT_KEY, "")), book)
		var lots := ProductionModel.lots_of(String(good[HudProductionVocab.GOOD_ID]), members)
		if lots.size() > 1:
			# A material is measured, not counted: ONE total across its lots, at the rail's own decimal, no `×`.
			var total := 0.0
			for lot in lots:
				total += float(lot.get(HudCraftingVocab.BATCH_AMOUNT_KEY, 0.0))
			rows.append(ProductionWidgets.label(HudCraftingVocab.BATCH_AMOUNT_FORMAT % total,
				HudProductionVocab.NAME_FONT_SIZE, HudStyle.INK))
		for lot in lots:
			rows.append(_lot_row(lot, book))
		if track != null:
			rows.append(track)
	if rows.is_empty() or (rows.size() == 1 and String(good[HudProductionVocab.GOOD_KIND]) != HudProductionVocab.KIND_ITEM
			and ProductionModel.lots_of(String(good[HudProductionVocab.GOOD_ID]), members).is_empty()):
		# **ZERO IS SHOWN PLAINLY, IN ONE WORDING.** What the group keys is the chip's ink: a kit the people
		# lack has hands working bare this turn, a tool or a pile never made is only faint.
		var none_ink: Color = HudStyle.DANGER if String(good[HudProductionVocab.GOOD_GROUP]) == HudCraftingVocab.GROUP_KIT \
			else HudStyle.INK_FAINT
		var none := ProductionWidgets.chip(HudCraftingVocab.OWNED_NONE, none_ink)
		none.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		rows.insert(0, none)
	var section := _section(HudProductionVocab.SECTION_HELD)
	# The good's total per turn stands beside what is held, in the healthy ink; nothing at zero.
	var total := float((ProductionModel.flows(members).get(String(good[HudProductionVocab.GOOD_KEY]), {}) as Dictionary)
		.get(HudProductionVocab.TOTAL, 0.0))
	for index in range(rows.size()):
		if index == 0 and total > 0.0:
			var first := HBoxContainer.new()
			first.add_theme_constant_override("separation", HudProductionVocab.SECTION_SEPARATION)
			first.add_child(rows[0])
			var rate := ProductionWidgets.label(HudProductionVocab.PER_TURN_LONG_FORMAT % ProductionWidgets.amount_text(total),
				HudProductionVocab.NAME_FONT_SIZE, HudStyle.HEALTHY)
			rate.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			rate.set_meta(HudProductionVocab.HELD_RATE_META, true)
			first.add_child(rate)
			section.add_child(first)
		else:
			section.add_child(rows[index])
	return section

func _grade_line(line: Dictionary, book: ProductionBook) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	row.add_child(ProductionWidgets.label(HudCraftingVocab.OWNED_COUNT_FORMAT % int(line[HudProductionVocab.COUNT]),
		HudProductionVocab.NAME_FONT_SIZE, HudStyle.INK))
	var grade := String(line[HudProductionVocab.GRADE])
	if ProductionModel.grade_rung(grade, book) >= 0:
		row.add_child(ProductionWidgets.chip(grade, ProductionModel.grade_color(grade, book)))
	return row

func _lot_row(lot: Dictionary, book: ProductionBook) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var amount := ProductionWidgets.label(
		HudCraftingVocab.BATCH_AMOUNT_FORMAT % float(lot.get(HudCraftingVocab.BATCH_AMOUNT_KEY, 0.0)),
		HudProductionVocab.NAME_FONT_SIZE, HudStyle.INK)
	amount.custom_minimum_size = Vector2(HudProductionVocab.INPUT_TILE_WIDTH * 0.5, 0.0)
	row.add_child(amount)
	var chips := HFlowContainer.new()
	chips.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for reading_variant in lot.get(HudCraftingVocab.BATCH_READINGS_KEY, []):
		if not (reading_variant is Dictionary):
			continue
		var reading: Dictionary = reading_variant
		var band_name := String(reading.get(HudCraftingVocab.READING_BAND_NAME_KEY, ""))
		chips.add_child(ProductionWidgets.chip(HudCraftingVocab.CHARACTERISTIC_CHIP_FORMAT % [
			String(reading.get(HudCraftingVocab.READING_AXIS_KEY, "")), band_name],
			_reading_tint(band_name, book)))
	row.add_child(chips)
	return row

## The top rung of the published legend reads as a strength, the bottom as a weakness, the middle quiet.
func _reading_tint(band_name: String, book: ProductionBook) -> Color:
	if book.legend.is_empty() or band_name == "":
		return HudCraftingVocab.CHIP_NEUTRAL_COLOR
	var first := String((book.legend[0] as Dictionary).get(HudCraftingVocab.BAND_LEGEND_NAME_KEY, ""))
	var last := String((book.legend[book.legend.size() - 1] as Dictionary).get(HudCraftingVocab.BAND_LEGEND_NAME_KEY, ""))
	if band_name == last:
		return HudCraftingVocab.CHIP_HIGH_COLOR
	if band_name == first:
		return HudCraftingVocab.CHIP_LOW_COLOR
	return HudCraftingVocab.CHIP_NEUTRAL_COLOR

## The craft's meter and how far along it is — `▰▰▱▱▱ Tanning · 41%`, or `· known`.
func _craft_track(craft_id: String, book: ProductionBook) -> Control:
	var track := book.craft_track(craft_id) if craft_id != "" else {}
	if track.is_empty():
		return null
	var threshold := float(track.get(HudCraftingVocab.CRAFT_KNOWLEDGE_THRESHOLD_KEY, 0.0))
	var progress := float(track.get(HudCraftingVocab.CRAFT_KNOWLEDGE_PROGRESS_KEY, 0.0))
	var known := bool(track.get(HudCraftingVocab.CRAFT_KNOWLEDGE_KNOWN_KEY, false))
	var fraction := clampf(progress / threshold, 0.0, 1.0) if threshold > 0.0 else 0.0
	if known:
		fraction = 1.0
	return ProductionWidgets.label(HudCraftingVocab.CRAFT_TRACK_FORMAT % [
		HudFormat.meter_bar(fraction * HudConst.PROGRESS_PERCENT_SCALE, HudCraftingVocab.CRAFT_TRACK_METER_CELLS),
		String(track.get(HudCraftingVocab.CRAFT_KNOWLEDGE_DISPLAY_NAME_KEY, "")),
		HudCraftingVocab.CRAFT_TRACK_KNOWN if known
			else HudCraftingVocab.CRAFT_TRACK_PROGRESS_FORMAT % HudFormat.progress_percent(fraction),
	], HudProductionVocab.SMALL_FONT_SIZE, HudStyle.SIGNAL if known else HudStyle.INK_FAINT)

# ---- how long it lasts, and made against used -------------------------------------------------------

## The turns left while the stock falls, then what makes and uses the good as two bars on one scale with a
## key to their colours. Absent when nothing makes or uses it.
func _flow_section(good: Dictionary, members: Array, book: ProductionBook) -> Control:
	var flow: Dictionary = ProductionModel.flows(members).get(String(good[HudProductionVocab.GOOD_KEY]), {})
	if flow.is_empty():
		return null
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var turns := float(good[HudProductionVocab.GOOD_TURNS])
	if turns >= 0.0:
		var lasts := ProductionWidgets.label(
			ProductionModel.turns_text(turns, float(good[HudProductionVocab.GOOD_STOCK])),
			HudProductionVocab.TITLE_FONT_SIZE,
			HudProductionVocab.tone_color(ProductionModel.tone_of(turns, book.stock_warning)))
		lasts.set_meta(HudProductionVocab.LASTS_META, true)
		section.add_child(lasts)
	var made: Dictionary = flow[HudProductionVocab.MADE]
	var used: Dictionary = flow[HudProductionVocab.USED]
	var made_total := float(flow[HudProductionVocab.TOTAL])
	var used_total := float(flow[HudProductionVocab.USED_TOTAL])
	var scale_total := maxf(made_total, used_total)
	section.add_child(_flow_row(HudProductionVocab.MADE_LABEL, HudProductionVocab.MADE, made, made_total, scale_total))
	section.add_child(_flow_row(HudProductionVocab.USED_LABEL, HudProductionVocab.USED, used, used_total, scale_total))
	var key := HFlowContainer.new()
	key.add_theme_constant_override("h_separation", HudProductionVocab.FLOW_KEY_GAP)
	for source in HudProductionVocab.FLOW_SOURCES:
		if made.has(source) or used.has(source):
			key.add_child(_flow_key(source))
	section.add_child(key)
	return section

func _flow_row(words: String, side: String, by_source: Dictionary, total: float, scale_total: float) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var caption := ProductionWidgets.label(words, HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK_FAINT)
	caption.custom_minimum_size.x = HudProductionVocab.FLOW_LABEL_WIDTH
	row.add_child(caption)
	if total > 0.0:
		var bar := ProductionFlowBar.new(by_source, scale_total)
		bar.set_meta(HudProductionVocab.FLOW_BAR_META, side)
		row.add_child(bar)
	else:
		var empty := Control.new()
		empty.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(empty)
	var figure := ProductionWidgets.label(
		ProductionWidgets.amount_text(total) if total > 0.0 else HudProductionVocab.HELD_ZERO,
		HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK)
	figure.custom_minimum_size.x = HudProductionVocab.FLOW_TOTAL_WIDTH
	figure.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	figure.set_meta(HudProductionVocab.FLOW_TOTAL_META, side)
	row.add_child(figure)
	return row

func _flow_key(source: String) -> Control:
	var entry := HBoxContainer.new()
	entry.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	entry.set_meta(HudProductionVocab.FLOW_KEY_META, source)
	var swatch := ColorRect.new()
	swatch.color = HudProductionVocab.flow_color(source)
	swatch.custom_minimum_size = Vector2(HudProductionVocab.FLOW_KEY_SWATCH, HudProductionVocab.FLOW_KEY_SWATCH)
	swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	entry.add_child(swatch)
	entry.add_child(ProductionWidgets.label(String(HudProductionVocab.FLOW_SOURCE_NAMES[source]),
		HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM))
	return entry

# ---- made from -------------------------------------------------------------------------------------

func _from_section(good: Dictionary, members: Array, book: ProductionBook) -> Control:
	var inputs := ProductionModel.inputs_of(good, members, book)
	if inputs.is_empty():
		return null
	var section := _section(HudProductionVocab.SECTION_FROM)
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", HudProductionVocab.TILE_SEPARATION)
	flow.add_theme_constant_override("v_separation", HudProductionVocab.TILE_SEPARATION)
	var per_pass := _output_amount(good, book)
	for input in inputs:
		var key := String(input[HudProductionVocab.KEY])
		var held := float(input[HudProductionVocab.HELD])
		# What ONE item needs: the recipe's per-pass amount over what a pass makes. Red only when the
		# scope cannot make even one.
		var each := float(input[HudProductionVocab.NEEDED]) / per_pass
		var tile := ProductionWidgets.tile(
			String(input[HudProductionVocab.NAME]),
			ProductionWidgets.amount_text(held),
			"", false, String(input[HudProductionVocab.NAME]),
			func() -> void: good_picked.emit(key),
			HudStyle.DANGER if held < each else HudStyle.INK,
			ProductionWidgets.icon_for(key.trim_prefix(HudProductionVocab.MATERIAL_KEY_PREFIX)),
			HudProductionVocab.EACH_FORMAT % ProductionWidgets.amount_text(each))
		# A tile keeps its rail width: the flow must not stretch a lone input across the whole panel.
		tile.custom_minimum_size.x = HudProductionVocab.INPUT_TILE_WIDTH
		tile.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		flow.add_child(tile)
	section.add_child(flow)
	return section

## How many items one pass of the suggested recipe makes of this good (at least 1).
func _output_amount(good: Dictionary, book: ProductionBook) -> float:
	var offer: Dictionary = good[HudProductionVocab.GOOD_OFFER]
	for output in book.outputs_of(String(offer.get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))):
		if String(output[HudProductionVocab.KEY]) == String(good[HudProductionVocab.GOOD_KEY]):
			return maxf(float(output[HudProductionVocab.AMOUNT]), 1.0)
	return 1.0

# ---- benches ---------------------------------------------------------------------------------------

func _benches_section(good: Dictionary, members: Array, book: ProductionBook) -> Control:
	var rows := ProductionModel.benches_for(String(good[HudProductionVocab.GOOD_KEY]), members, book)
	var by_entity := {}
	for band in members:
		by_entity[int((band as Dictionary).get("entity", ProductionScope.NO_ENTITY))] = band
	var good_key := String(good[HudProductionVocab.GOOD_KEY])
	var section: VBoxContainer = null
	for row_variant in rows:
		var row: Dictionary = row_variant
		var entity := int(row[HudProductionVocab.ENTITY])
		var band: Dictionary = by_entity[entity]
		var here: Array = []
		for order in ProductionStates.orders_of(band):
			if order is Dictionary and ProductionModel.order_makes(order, good_key, book):
				here.append(order)
		if here.is_empty():
			continue
		if section == null:
			section = _section(HudProductionVocab.SECTION_BENCHES)
		section.add_child(ProductionBenchRows.good_row(band, here, float(row[HudProductionVocab.AMOUNT]), book,
			func() -> void: place_opened.emit(entity)))
	return section

# ---- making ------------------------------------------------------------------------------------------

## One band in scope: the picker stands directly under Held, always open. The sim's own reason stands in
## its place when the band cannot make the good; a good no recipe makes has no section.
func _make_single(good: Dictionary, band: Dictionary, book: ProductionBook) -> Control:
	var offers := ProductionMakePicker.offers_for(band, String(good[HudProductionVocab.GOOD_ID]), book)
	if offers.is_empty():
		return null
	var section := _section(HudProductionVocab.SECTION_MAKE)
	var entity := int(band.get("entity", ProductionScope.NO_ENTITY))
	if ProductionMakePicker.any_queueable(offers):
		section.add_child(_picker(good, band, entity, book))
	else:
		section.add_child(_refusal_label(offers))
	return section

## Several bands: ONE Make under Held for the whole scope. Absent when no band has an offer for the good; the
## sim's reason in its place when none can queue it; else a button that opens the band picker inline.
func _make_several(good: Dictionary, members: Array, book: ProductionBook) -> Control:
	var entries := ProductionBandPicker.entries(members, String(good[HudProductionVocab.GOOD_ID]),
		String(good[HudProductionVocab.GOOD_KEY]), book)
	if entries.is_empty():
		return null
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	if not ProductionBandPicker.any_can(entries):
		_close_band_picker()
		section.add_child(_refusal_label((entries[0] as Dictionary)["offers"]))
		return section
	if not _bands_open:
		section.add_child(_make_button())
		return section
	# A snapshot never re-ticks what the player unticked: only bands that left or can no longer queue are dropped.
	_bands_ticks = ProductionBandPicker.pruned(entries, _bands_ticks)
	section.add_child(ProductionBandPicker.build(String(good[HudProductionVocab.GOOD_NAME]), entries, _bands_ticks,
		_bands_count, _bands_scroll, _bands_rows,
		func(entity: int) -> void:
			if _bands_ticks.has(entity):
				_bands_ticks.erase(entity)
			else:
				_bands_ticks[entity] = true
			view_changed.emit(),
		func() -> void:
			_bands_ticks = ProductionBandPicker.with_all_idle(entries, _bands_ticks)
			view_changed.emit(),
		func(count: int) -> void:
			_bands_count = count
			view_changed.emit(),
		func(value: int) -> void: _bands_scroll = value,
		_start_band_make,
		func() -> void:
			_close_band_picker()
			view_changed.emit()))
	return section

func _make_button() -> Button:
	var button := Button.new()
	button.text = HudProductionVocab.MAKE_LABEL
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	button.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
	HudStyle.apply_button(button, "primary")
	button.set_meta(HudProductionVocab.BAND_MAKE_META, true)
	button.pressed.connect(func() -> void:
		var entries := ProductionBandPicker.entries(_members, _good_id, _good_key, _book)
		_bands_open = true
		_bands_ticks = ProductionBandPicker.default_ticks(entries)
		_bands_count = HudCraftingVocab.MAKE_ORDER_COUNT
		_bands_scroll = 0
		_bands_rows = HudProductionVocab.BAND_VISIBLE_ROWS
		_reveal_footer = true
		view_changed.emit())
	return button

## **FIT THE PICKER'S LIST TO THE ROOM** once layout has settled: as many rows as leave the whole footer inside
## the panel, between `BAND_MIN_VISIBLE_ROWS` and `BAND_VISIBLE_ROWS`. When even the least does not fit, the
## panel scrolls to the footer, once, as the picker opens.
func _fit_picker() -> void:
	if not _bands_open or not is_inside_tree() or not room_height.is_valid():
		return
	await get_tree().process_frame
	if not _bands_open or not is_inside_tree():
		return
	var holder: ScrollContainer = null
	var footer: Control = null
	for node in find_children("*", "Control", true, false):
		if node.has_meta(HudProductionVocab.BAND_LIST_META):
			holder = node as ScrollContainer
		elif node.has_meta(HudProductionVocab.BAND_FOOTER_META):
			footer = node as Control
	if footer == null:
		return
	if holder != null:
		var picker_pad := float(HudCraftingVocab.PICKER_PADDING_V + HudCraftingVocab.PICKER_BORDER_WIDTH)
		var footer_bottom := footer.global_position.y + footer.size.y - global_position.y + picker_pad
		var fixed := footer_bottom - holder.size.y
		var rows := clampi(int(floor((float(room_height.call()) - fixed) / HudProductionVocab.BAND_ROW_HEIGHT)),
			HudProductionVocab.BAND_MIN_VISIBLE_ROWS, HudProductionVocab.BAND_VISIBLE_ROWS)
		if rows != _bands_rows:
			_bands_rows = rows
			var list := holder.get_child(0) as Control
			var entry_count := list.get_child_count()
			holder.custom_minimum_size.y = ProductionBandPicker.rows_height(entry_count, rows, list.get_combined_minimum_size().y)
			fit_requested.emit()
			await get_tree().process_frame
			await get_tree().process_frame
	if _reveal_footer and is_inside_tree():
		_reveal_footer = false
		var scroller: Node = footer.get_parent()
		while scroller != null and not (scroller is ScrollContainer):
			scroller = scroller.get_parent()
		if scroller != null:
			(scroller as ScrollContainer).ensure_control_visible(footer)

## Leaving the good view (another page, no good picked) forgets an open picker, its ticks and its count.
func reset_make() -> void:
	_close_band_picker()
	_make_good = ""

func _close_band_picker() -> void:
	_bands_open = false
	_bands_ticks = {}
	_bands_count = HudCraftingVocab.MAKE_ORDER_COUNT
	_bands_scroll = 0

## Make on every ticked band, in scope order, each with ITS recipe choice as the offers stand now; a band that
## can no longer queue it is skipped. `count` is items, as an order's count is.
func _start_band_make() -> void:
	var count := _bands_count
	var ticked := _bands_ticks.duplicate()
	var entries := ProductionBandPicker.entries(_members, _good_id, _good_key, _book)
	_close_band_picker()
	for entry in entries:
		var entity := int((entry as Dictionary)["entity"])
		if ticked.has(entity) and bool((entry as Dictionary)["can"]) and String((entry as Dictionary)["recipe"]) != "":
			make_requested.emit(entity, String((entry as Dictionary)["recipe"]), count)
	view_changed.emit()

func _refusal_label(offers: Array) -> Label:
	var offer := ProductionMakePicker.refusal_of(offers)
	var ink: Color = HudCraftingVocab.REASON_COLORS.get(String(offer.get(HudCraftingVocab.OFFER_SEVERITY_KEY, "")),
		HudCraftingVocab.REASON_COLOR_QUIET)
	var label := ProductionWidgets.label(String(offer.get(HudCraftingVocab.OFFER_REASON_KEY, "")),
		HudProductionVocab.SMALL_FONT_SIZE, ink)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2.ZERO
	return label

func _picker(good: Dictionary, band: Dictionary, entity: int, book: ProductionBook) -> Control:
	var offers := ProductionMakePicker.offers_for(band, String(good[HudProductionVocab.GOOD_ID]), book)
	if not ProductionMakePicker.choice_is_queueable(offers, _make_choice):
		_make_choice = ProductionMakePicker.default_choice(offers)
	return ProductionMakePicker.build(String(good[HudProductionVocab.GOOD_NAME]), offers, book, _make_choice,
		_make_count, true,
		func(recipe_id: String) -> void: _make_choice = recipe_id,
		func(count: int) -> void:
			_make_count = count
			view_changed.emit(),
		func() -> void:
			var chosen := _make_choice
			var count := _make_count
			_make_count = HudCraftingVocab.MAKE_ORDER_COUNT
			if chosen != "":
				make_requested.emit(entity, chosen, count)
			view_changed.emit(),
		Callable(),
		HudProductionVocab.MAKE_LABEL,
		ProductionWidgets.icon_for(String(good[HudProductionVocab.GOOD_ID])))

func _section(title: String) -> VBoxContainer:
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	section.add_child(ProductionWidgets.cap(title))
	return section
