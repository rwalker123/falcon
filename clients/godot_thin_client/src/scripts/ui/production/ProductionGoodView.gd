class_name ProductionGoodView
extends VBoxContainer

## **THE DETAIL PANEL'S GOOD VIEW** — what the scope holds of one good, what it makes of it each turn and
## where, what it is made from, and which places could make it. Read-only except navigation: an input
## tile picks that good, a place row opens that place. An empty section is absent.
##
## Held is today's material-rail content (a material's lots with their trait chips and its craft track)
## or an item's count by grade; made per turn is a split bar by place with the words on each segment's
## hover; made from is the suggested recipe's inputs, each held against needed; benches list the places
## in scope, those making the good first, each with its state and rate.

signal good_picked(key: String)
signal place_opened(entity: int)
## Make on a band's bench: the band's entity, the recipe chosen and how many. The controller names the band.
signal make_requested(entity: int, recipe_id: String, count: int)
## A picker opened or closed: the controller re-renders against what it already holds.
signal view_changed
## The back link was pressed (the controller knows where it goes).
signal back_requested

## VIEW state carried across the per-snapshot rebuild: the good the picker was opened for, the bench whose
## picker is open (several-band scope; one at a time), the recipe lit in it and the half-set count.
var _make_good: String = ""
var _make_entity: int = ProductionScope.NO_ENTITY
var _make_choice: String = ""
var _make_count: int = HudCraftingVocab.MAKE_ORDER_COUNT

## The panel is wide enough for two columns (`DETAIL_TWO_COLUMN_WIDTH`); the controller sets it before a render.
var two_columns: bool = false

func _init() -> void:
	name = "ProductionGoodView"
	add_theme_constant_override("separation", HudProductionVocab.SECTION_SEPARATION)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL

func render(good: Dictionary, members: Array, book: ProductionBook, back_label: String = "") -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	if String(good[HudProductionVocab.GOOD_KEY]) != _make_good:
		_make_good = String(good[HudProductionVocab.GOOD_KEY])
		_make_entity = ProductionScope.NO_ENTITY
		_make_choice = ""
		_make_count = HudCraftingVocab.MAKE_ORDER_COUNT
	if back_label != "":
		add_child(ProductionWidgets.link(HudProductionVocab.BACK_FORMAT % back_label,
			func() -> void: back_requested.emit()))
	add_child(_title(good, book))
	var held := _held_section(good, members, book)
	var make: Control = null
	if members.size() == 1:
		make = _make_single(good, members[0], book)
	var made := _made_section(good, members, book)
	var from := _from_section(good, members, book)
	var benches := _benches_section(good, members, book)
	if two_columns:
		# Left: what the scope holds and what it is made from. Right: Make, where it is made, who could.
		var left := _present([held, from])
		var right := _present([make, made, benches])
		if not left.is_empty() and not right.is_empty():
			ProductionColumns.add_two_up(self, left, right)
			return
	# One stack, in the order the sections read down a narrow panel.
	for section in _present([held, make, made, from, benches]):
		add_child(section)

static func _present(sections: Array) -> Array:
	var out: Array = []
	for section in sections:
		if section != null:
			out.append(section)
	return out

func _title(good: Dictionary, book: ProductionBook) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 2)
	column.add_child(ProductionWidgets.label(String(good[HudProductionVocab.GOOD_NAME]),
		HudProductionVocab.TITLE_FONT_SIZE, HudStyle.INK))
	var offer: Dictionary = good[HudProductionVocab.GOOD_OFFER]
	if not offer.is_empty():
		var role := ProductionRoles.role_line(offer, book)
		if role != "":
			var role_label := ProductionWidgets.label(role, HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK_FAINT)
			role_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			role_label.custom_minimum_size = Vector2.ZERO
			var benefit := ProductionRoles.tool_benefit(offer, book)
			if not benefit.is_empty():
				role_label.tooltip_text = String(benefit[HudProductionVocab.TOOLTIP])
				role_label.mouse_filter = Control.MOUSE_FILTER_STOP
			column.add_child(role_label)
	return column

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
	for row in rows:
		section.add_child(row)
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

# ---- made per turn ---------------------------------------------------------------------------------

func _made_section(good: Dictionary, members: Array, book: ProductionBook) -> Control:
	var places := ProductionModel.made_by_place(String(good[HudProductionVocab.GOOD_KEY]), members, book)
	if places.is_empty():
		return null
	var total := 0.0
	for place in places:
		total += float(place[HudProductionVocab.AMOUNT])
	# Shades of ONE hue, largest first: the top places by name, everything else folded into "others".
	var shown: Array[Dictionary] = []
	var others := 0.0
	for i in range(places.size()):
		if i < HudProductionVocab.SPLIT_TOP_PLACES:
			shown.append(places[i])
		else:
			others += float(places[i][HudProductionVocab.AMOUNT])
	if others > 0.0:
		shown.append({HudProductionVocab.NAME: HudProductionVocab.OTHERS_LABEL, HudProductionVocab.AMOUNT: others})
	var parts: Array = []
	var key_row := HFlowContainer.new()
	key_row.add_theme_constant_override("h_separation", HudProductionVocab.SECTION_SEPARATION)
	for i in range(shown.size()):
		var place: Dictionary = shown[i]
		var shade := HudStyle.SIGNAL.lerp(HudStyle.GROUND, minf(float(i) * HudProductionVocab.SPLIT_SHADE_STEP, 1.0))
		var rate_words: String = HudProductionVocab.PER_TURN_LONG_FORMAT % ProductionWidgets.amount_text(float(place[HudProductionVocab.AMOUNT]))
		parts.append({
			HudProductionVocab.AMOUNT: float(place[HudProductionVocab.AMOUNT]),
			HudProductionVocab.COLOR: shade,
			HudProductionVocab.TOOLTIP: "%s  %s" % [String(place[HudProductionVocab.NAME]), rate_words],
		})
		key_row.add_child(ProductionWidgets.key_entry(shade, "%s %s" % [String(place[HudProductionVocab.NAME]),
			ProductionWidgets.amount_text(float(place[HudProductionVocab.AMOUNT]))]))
	var section := _section(HudProductionVocab.SECTION_MADE)
	section.add_child(ProductionWidgets.label(
		HudProductionVocab.PER_TURN_LONG_FORMAT % ProductionWidgets.amount_text(total),
		HudProductionVocab.NAME_FONT_SIZE, HudStyle.HEALTHY))
	section.add_child(ProductionWidgets.split_bar(parts))
	section.add_child(key_row)
	return section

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
	if rows.is_empty():
		return null
	var by_entity := {}
	for band in members:
		by_entity[int((band as Dictionary).get("entity", ProductionScope.NO_ENTITY))] = band
	var section := _section(HudProductionVocab.SECTION_BENCHES)
	for row_variant in rows:
		var row: Dictionary = row_variant
		var entity := int(row[HudProductionVocab.ENTITY])
		var rate := float(row[HudProductionVocab.AMOUNT])
		var bench_row := ProductionBenchRows.row(by_entity[entity],
			StringName(row[HudProductionVocab.STATE]),
			HudProductionVocab.PER_TURN_LONG_FORMAT % ProductionWidgets.amount_text(rate) if rate > 0.0 else "",
			func() -> void: place_opened.emit(entity))
		if members.size() == 1:
			section.add_child(bench_row)
			continue
		# Several bands: each bench carries Make, which opens the one picker inline for THAT band.
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
		bench_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(bench_row)
		var offers := ProductionMakePicker.offers_for(by_entity[entity], String(good[HudProductionVocab.GOOD_ID]), book)
		var makeable := ProductionMakePicker.any_queueable(offers)
		if makeable:
			line.add_child(_make_button(offers, entity))
		section.add_child(line)
		# The sim's reason takes the row's full width under it: beside the row it would share what the name,
		# the bar and the rate leave, which is a letter or two.
		if not makeable and not offers.is_empty():
			section.add_child(_refusal_label(offers))
		if _make_entity == entity:
			section.add_child(_picker(good, by_entity[entity], entity, book, true))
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
		section.add_child(_picker(good, band, entity, book, false))
	else:
		section.add_child(_refusal_label(offers))
	return section

## Make on a bench row, opening the one picker inline for that band.
func _make_button(offers: Array, entity: int) -> Button:
	var button := Button.new()
	button.text = HudProductionVocab.MAKE_LABEL
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
	HudStyle.apply_button(button, "primary")
	button.set_meta(HudCraftingVocab.MAKE_BUTTON_META, entity)
	button.pressed.connect(func() -> void:
		_make_entity = ProductionScope.NO_ENTITY if _make_entity == entity else entity
		_make_choice = ProductionMakePicker.default_choice(offers)
		_make_count = HudCraftingVocab.MAKE_ORDER_COUNT
		view_changed.emit())
	return button

func _refusal_label(offers: Array) -> Label:
	var offer := ProductionMakePicker.refusal_of(offers)
	var ink: Color = HudCraftingVocab.REASON_COLORS.get(String(offer.get(HudCraftingVocab.OFFER_SEVERITY_KEY, "")),
		HudCraftingVocab.REASON_COLOR_QUIET)
	var label := ProductionWidgets.label(String(offer.get(HudCraftingVocab.OFFER_REASON_KEY, "")),
		HudProductionVocab.SMALL_FONT_SIZE, ink)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2.ZERO
	return label

func _picker(good: Dictionary, band: Dictionary, entity: int, book: ProductionBook, closable: bool) -> Control:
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
			if closable:
				_make_entity = ProductionScope.NO_ENTITY
			_make_count = HudCraftingVocab.MAKE_ORDER_COUNT
			if chosen != "":
				make_requested.emit(entity, chosen, count)
			view_changed.emit(),
		(func() -> void:
			_make_entity = ProductionScope.NO_ENTITY
			view_changed.emit()) if closable else Callable(),
		HudProductionVocab.MAKE_LABEL)

func _section(title: String) -> VBoxContainer:
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	section.add_child(ProductionWidgets.cap(title))
	return section
