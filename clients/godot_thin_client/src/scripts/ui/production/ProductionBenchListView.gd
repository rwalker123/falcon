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

## More bands than one column holds, and the room for two; the controller sets it before a render.
var two_columns: bool = false

func _init() -> void:
	name = "ProductionBenchListView"
	add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL

## `tribe_scope`: the scope is a tribe or city, so for-the-tribe tags and lines apply. `scope_name` heads the
## list, with the band count and how many are working beneath it.
func render(members: Array, tribe_scope: bool, book: ProductionBook, scope_name: String) -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	add_child(ProductionWidgets.label(scope_name, HudProductionVocab.TITLE_FONT_SIZE, HudStyle.INK))
	add_child(ProductionWidgets.note(summary_text(members)))
	# Bands with work first, then the idle ones, each group in roster order.
	var busy: Array = []
	var idle: Array = []
	for band in members:
		(busy if not ProductionStates.orders_of(band).is_empty() else idle).append(band)
	# Cards flow in columns with the panel's width: two across when it is wide, one at nominal.
	var grid := GridContainer.new()
	grid.columns = 2 if two_columns else 1
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", HudProductionVocab.COLUMN_SEPARATION)
	grid.add_theme_constant_override("v_separation", HudProductionVocab.ROW_SEPARATION)
	for band_variant in busy + idle:
		var card := _card(band_variant, tribe_scope, book)
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		grid.add_child(card)
	add_child(grid)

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
		func() -> void: make_opened.emit(entity))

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
