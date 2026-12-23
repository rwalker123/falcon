class_name ProductionBenchListView
extends VBoxContainer

## **THE DETAIL PANEL'S BENCHES LIST** — what the right panel shows when several benches are in scope and
## no good is picked: every bench, one row each (state dot, name, split bar of its orders, what it is
## making now), so a whole-people scope always has a right panel. Tribe and city scopes use the same list,
## and a bench making something FOR THE TRIBE wears a tag, with the tribe view's own lines under it
## ("x ×n — making" and "— needed", which are the sim's `for_tribe` figures);
## a bench with nothing for the tribe gets no line saying so.


signal place_opened(entity: int)

func _init() -> void:
	name = "ProductionBenchListView"
	add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL

## `tribe_scope`: the scope is a tribe or city, so for-the-tribe tags and lines apply.
func render(members: Array, tribe_scope: bool, book: ProductionBook) -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	add_child(ProductionWidgets.cap(HudProductionVocab.SECTION_BENCHES))
	# Benches with work first, then the idle ones, each group in roster order.
	var busy: Array = []
	var idle: Array = []
	for band in members:
		(busy if not ProductionStates.orders_of(band).is_empty() else idle).append(band)
	for band_variant in busy + idle:
		add_child(_row(band_variant, tribe_scope, book))

func _row(band: Dictionary, tribe_scope: bool, book: ProductionBook) -> Control:
	var orders := ProductionStates.orders_of(band)
	var state := ProductionStates.worst_of(orders)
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
	return ProductionBenchRows.row(band, state, ProductionBenchRows.making_now(band, book),
		func() -> void: place_opened.emit(entity), tag, lines)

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
