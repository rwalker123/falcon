class_name ProductionBenchListView
extends VBoxContainer

## **THE DETAIL PANEL'S BENCHES LIST** — what the right panel shows when several benches are in scope and
## no good is picked: every bench, one card each (name, crew, orders), so a whole-people scope always has a right panel. Tribe and city scopes use the same list,
## and a bench making something FOR THE TRIBE wears a tag, with the tribe view's own lines under it
## ("x ×n — making" and "— needed", which are the sim's `for_tribe` figures);
## a bench with nothing for the tribe gets no line saying so.


signal place_opened(entity: int)
## An idle card's "Make something": that band's "What to make" page.
signal make_opened(entity: int)
## A tribe's heading was pressed: scope to that tribe, as its entry in the bar's picker does.
signal tribe_opened(tribe_id: int)
## A card's Auto switch: that band's entity and the state asked for.
signal auto_requested(entity: int, on: bool)

func _init() -> void:
	name = "ProductionBenchListView"
	add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL

## `scope` whole: the bands stand under their tribes, as the bar's picker lists them (`TribeRoster.subjects`), then the
## bands in no tribe. A tribe or city scope is one flat list, and its for-the-tribe tags and lines apply. The band count
## and how many are working head the list; the scope's name is the bench section's heading, so it is not printed here.
func render(members: Array, scope: Dictionary, book: ProductionBook) -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	add_child(ProductionWidgets.note(summary_text(members)))
	if ProductionScope.kind_of(scope) != ProductionScope.KIND_WHOLE:
		add_child(_cards(members, ProductionScope.is_tribe(scope), book))
		return
	var lone: Array = []
	for subject in TribeRoster.subjects(members):
		var tribe_id := TribeRoster.subject_tribe_id(subject)
		if String(subject[TribeRoster.SUBJECT_KIND]) == TribeRoster.SUBJECT_BAND:
			lone.append(subject[TribeRoster.SUBJECT_BAND_DICT])
		elif tribe_id == HudTribeVocab.NO_TRIBE:
			# A city with no tribe behind it: its ward stands on its own, as in the picker.
			lone.append_array(subject[TribeRoster.SUBJECT_MEMBERS])
		else:
			add_child(_tribe_group(subject, tribe_id, members, book))
	if not lone.is_empty():
		add_child(_cards(lone, false, book))

## A tribe's heading (its mark, name, and "3 bands · 1 working"), which opens that tribe, over its cards set in a little.
func _tribe_group(subject: Dictionary, tribe_id: int, bands: Array, book: ProductionBook) -> Control:
	var tribe_bands: Array = subject[TribeRoster.SUBJECT_MEMBERS]
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mark := ProductionScope.icon_control(ProductionScope.of_tribe(tribe_id), bands, HudProductionVocab.SCOPE_ICON_ROW)
	if mark != null:
		line.add_child(mark)
	var name_label := ProductionWidgets.label(TribePicker.subject_label(subject), HudProductionVocab.NAME_FONT_SIZE, HudStyle.INK)
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_child(name_label)
	var counts := ProductionWidgets.label(summary_text(tribe_bands), HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM)
	counts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_child(counts)
	var head := ProductionWidgets.hover_row(line, func() -> void: tribe_opened.emit(tribe_id))
	head.tooltip_text = HudProductionVocab.TRIBE_HEAD_TOOLTIP
	head.set_meta(HudProductionVocab.TRIBE_HEAD_META, tribe_id)
	var inset := MarginContainer.new()
	inset.add_theme_constant_override("margin_left", HudProductionVocab.TRIBE_MEMBER_INDENT)
	inset.add_child(_cards(tribe_bands, false, book))
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	column.add_child(head)
	column.add_child(inset)
	var group := MarginContainer.new()
	group.add_theme_constant_override("margin_top", HudProductionVocab.TRIBE_GROUP_SEPARATION)
	group.add_child(column)
	return group

## One column of cards: bands with work first, then the idle ones, each in roster order.
func _cards(bands: Array, tribe_scope: bool, book: ProductionBook) -> Control:
	var busy: Array = []
	var idle: Array = []
	for band in bands:
		(busy if not ProductionStates.orders_of(band).is_empty() else idle).append(band)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	for band_variant in busy + idle:
		var card := _card(band_variant, tribe_scope, book)
		card.set_meta(HudProductionVocab.BENCH_CARD_META, int((band_variant as Dictionary).get("entity", ProductionScope.NO_ENTITY)))
		column.add_child(card)
	return column

## "3 bands · 1 working": bands in scope, and those with at least one order in the working state.
static func summary_text(members: Array) -> String:
	var working := 0
	for band in members:
		if int(ProductionStates.counts_of_band(band)[ProductionStates.WORKING]) > 0:
			working += 1
	var bands := HudProductionVocab.BANDS_COUNT_ONE if members.size() == 1 else HudProductionVocab.BANDS_COUNT_MANY
	return HudProductionVocab.COUNT_JOIN.join(PackedStringArray([
		bands % members.size(), HudProductionVocab.WORKING_COUNT_FORMAT % working]))

func _card(band: Dictionary, tribe_scope: bool, book: ProductionBook) -> Control:
	var orders := ProductionStates.orders_of(band)
	var entity := int(band.get("entity", ProductionScope.NO_ENTITY))
	var tag := ""
	var lines: Array = []
	if tribe_scope:
		var for_tribe := 0
		for order in orders:
			if order is Dictionary:
				for_tribe += int((order as Dictionary).get(HudCraftingVocab.ORDER_FOR_TRIBE_KEY, 0))
		lines = _tribe_lines(band)
		if for_tribe > 0 or not lines.is_empty():
			tag = HudProductionVocab.FOR_TRIBE_TAG_CITY if TribeRoster.is_ward(band) else HudProductionVocab.FOR_TRIBE_TAG
	return ProductionBenchCard.build(band, book, func() -> void: place_opened.emit(entity), tag, lines,
		func() -> void: make_opened.emit(entity), func(on: bool) -> void: auto_requested.emit(entity, on))

## One line per (item, state): `making` from the queued orders, `needed` from the suggestions. Every figure is
## the sim's (`for_tribe` on an order, `for_tribe_count` on a suggestion).
static func _tribe_lines(band: Dictionary) -> Array:
	var lines: Array = []
	var making := {}
	var bench: Dictionary = band.get(HudCraftingVocab.BAND_BENCH_KEY, {})
	for order in bench.get(HudCraftingVocab.BENCH_ORDERS_KEY, []):
		var n := int(order.get(HudCraftingVocab.ORDER_FOR_TRIBE_KEY, 0))
		if n > 0:
			var key := _order_name(order)
			making[key] = int(making.get(key, 0)) + n
	for key in making:
		lines.append(HudCraftingVocab.TRIBE_VIEW_MAKING_FORMAT % [key, making[key]])
	for suggestion in band.get(HudCraftingVocab.BAND_CRAFT_SUGGESTIONS_KEY, []):
		var n := int(suggestion.get(HudCraftingVocab.SUGGESTION_FOR_TRIBE_COUNT_KEY, 0))
		if n > 0:
			var shown := String(suggestion.get(HudCraftingVocab.ORDER_DISPLAY_NAME_KEY, ""))
			if shown == "":
				shown = String(suggestion.get(HudCraftingVocab.SUGGESTION_ITEM_ID_KEY, ""))
			lines.append(HudCraftingVocab.TRIBE_VIEW_NEEDED_FORMAT % [shown, n])
	return lines

static func _order_name(order: Dictionary) -> String:
	var shown := String(order.get(HudCraftingVocab.ORDER_DISPLAY_NAME_KEY, ""))
	return shown if shown != "" else String(order.get(HudCraftingVocab.ORDER_RECIPE_ID_KEY, ""))
