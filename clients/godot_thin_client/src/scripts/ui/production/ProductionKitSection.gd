class_name ProductionKitSection
extends RefCounted

## **THE KIT STEP OF THE MAKE LIST** (`ProductionMakeListView`) — `picker` below: `Make how many <Kit>s?` with a
## `− N +` stepper, then one box per item (`ProductionRecipeRows`): its art, what the band
## has, how many this order makes and a row per recipe, and a footer that states the exact arithmetic
## of Make. All-`static`; the Make list owns the VIEW state (`kits`, `picks`).
##
## `callbacks` for `picker`: `count(n)`, `pick(item_id, recipe_id)`, `start(kit_id, kits, recipe_ids)`, `cancel()`.

static func picker(need: Dictionary, band: Dictionary, book: ProductionBook, kits: int, picks: Dictionary,
		callbacks: Dictionary) -> Control:
	var kit_id := String(need.get(HudCraftingVocab.KIT_NEED_KIT_ID_KEY, ""))
	var plan := ProductionKits.plan(need, band, book, kits, picks)
	var box := PanelContainer.new()
	box.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	box.set_meta(HudCraftingVocab.KIT_PICKER_META, kit_id)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudProductionVocab.RECIPE_HEAD_SEPARATION)
	box.add_child(column)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var question := ProductionWidgets.label(HudCraftingVocab.KIT_PICKER_HEADING_FORMAT % ProductionKits.kit_name(need, kit_id),
		HudCraftingVocab.PICKER_HEADING_FONT_SIZE, HudStyle.INK)
	head.add_child(question)
	var minus := ProductionWidgets.glyph_button(HudCraftingVocab.KIT_PICKER_COUNT_DECREMENT, "", Callable())
	minus.disabled = kits <= HudCraftingVocab.KIT_COUNT_MIN
	minus.set_meta(HudCraftingVocab.KIT_PICKER_MINUS_META, kit_id)
	head.add_child(minus)
	var face := ProductionWidgets.label(str(kits), HudCraftingVocab.CREW_COUNT_FONT_SIZE, HudStyle.INK)
	face.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	face.custom_minimum_size = Vector2(HudCraftingVocab.ORDER_COUNT_WIDTH, 0.0)
	face.set_meta(HudCraftingVocab.KIT_PICKER_FACE_META, kits)
	head.add_child(face)
	var plus := ProductionWidgets.glyph_button(HudCraftingVocab.KIT_PICKER_COUNT_INCREMENT, "", Callable())
	plus.set_meta(HudCraftingVocab.KIT_PICKER_PLUS_META, kit_id)
	head.add_child(plus)
	ProductionWidgets.bind_count(minus, plus, "prodkit:%s" % kit_id, kits, HudCraftingVocab.KIT_COUNT_MIN, face,
		func(shown: float) -> String: return str(int(shown)), callbacks["count"])
	column.add_child(head)

	# One box per item: its art, what the band has and how many this order makes, over the recipes it could use.
	var short_materials := {}
	for pair in plan["short"]:
		short_materials[String((pair as Array)[0])] = true
	var free := ProductionKits.materials_free_of(band)
	for entry_variant in plan["items"]:
		var entry: Dictionary = entry_variant
		var item_id := String(entry["item_id"])
		var note := ProductionWidgets.label(HudProductionVocab.COUNT_JOIN.join(PackedStringArray([
			HudProductionVocab.OWNED_FORMAT % int(entry["owned"]), HudProductionVocab.MAKE_COUNT_FORMAT % kits])),
			HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM)
		note.set_meta(HudCraftingVocab.KIT_PICKER_MAKE_META, item_id)
		column.add_child(ProductionRecipeRows.item_box(ProductionWidgets.icon_for(item_id), String(entry["name"]), note,
			_recipe_rows(entry, kits, free, short_materials, callbacks)))

	var message := ProductionWidgets.note("", HudStyle.INK_DIM)
	var short: Array = plan["short"]
	if not short.is_empty():
		var parts: Array[String] = []
		for pair in short:
			parts.append(HudCraftingVocab.KIT_PICKER_SHORT_PART_FORMAT % [
				ProductionWidgets.short_text(float((pair as Array)[1])), String((pair as Array)[0])])
		message.add_theme_color_override("font_color", HudStyle.DANGER)
		message.text = HudCraftingVocab.KIT_PICKER_SHORT_FORMAT % [
			HudCraftingVocab.KIT_PICKER_SHORT_SEPARATOR.join(parts), kits]
	else:
		var queued_items := int(plan["queued_items"])
		message.text = (HudCraftingVocab.KIT_PICKER_QUEUES_ONE_FORMAT if queued_items == 1
			else HudCraftingVocab.KIT_PICKER_QUEUES_FORMAT) % queued_items
	message.set_meta(HudCraftingVocab.KIT_PICKER_MESSAGE_META, kit_id)
	column.add_child(message)
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var cancel := Button.new()
	cancel.text = HudCraftingVocab.PICKER_CANCEL
	cancel.focus_mode = Control.FOCUS_NONE
	cancel.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
	HudStyle.apply_button(cancel, "ghost")
	cancel.set_meta(HudCraftingVocab.KIT_PICKER_CANCEL_META, kit_id)
	cancel.pressed.connect(func() -> void: (callbacks["cancel"] as Callable).call())
	footer.add_child(cancel)
	var start := Button.new()
	start.text = HudProductionVocab.MAKE_LABEL
	start.focus_mode = Control.FOCUS_NONE
	start.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
	HudStyle.apply_button(start, "primary")
	# The ONLY disable: an item with no queueable recipe, which the sim refuses outright. A shortage never.
	start.disabled = not bool(plan["startable"])
	start.set_meta(HudCraftingVocab.KIT_PICKER_START_META, kit_id)
	var recipe_ids: Array = plan["recipe_ids"]
	start.pressed.connect(func() -> void: (callbacks["start"] as Callable).call(kit_id, kits, recipe_ids))
	footer.add_child(start)
	column.add_child(footer)
	return box

## **ONE ITEM'S RECIPES**: the sim's own refusal in its severity's ink when nothing can be queued; the cost of the one
## recipe there is; otherwise one row per queueable recipe, the chosen one lit. Costs are for one item. An input is red
## when this row alone could not cover the order from what is free, or when it is chosen and the whole kit runs short.
static func _recipe_rows(entry: Dictionary, kits: int, free: Dictionary, short_materials: Dictionary,
		callbacks: Dictionary) -> Array:
	var item_id := String(entry["item_id"])
	var choices: Array = entry["choices"]
	if choices.is_empty():
		var reason := String(entry["reason"])
		return [] if reason == "" else [ProductionWidgets.note(reason,
			HudCraftingVocab.REASON_COLORS.get(String(entry["severity"]), HudCraftingVocab.REASON_COLOR_QUIET))]
	var rows: Array = []
	var recipe_costs := choices.map(func(choice: Dictionary) -> Array: return _costs(choice, kits, free,
		short_materials if String(choice["recipe_id"]) == String(entry["chosen"]) else {}))
	var columns := ProductionRecipeRows.columns_of(recipe_costs)
	var group := ButtonGroup.new()
	for index in choices.size():
		var choice: Dictionary = choices[index]
		var recipe_id := String(choice["recipe_id"])
		var chosen := recipe_id == String(entry["chosen"])
		if choices.size() == 1:
			rows.append(ProductionRecipeRows.row(null, "", recipe_costs[index], columns, null))
			continue
		var radio := CheckBox.new()
		radio.text = String(choice["label"])
		radio.button_group = group
		radio.focus_mode = Control.FOCUS_NONE
		radio.add_theme_font_size_override("font_size", HudCraftingVocab.PICKER_OPTION_FONT_SIZE)
		HudStyle.apply_radio(radio)
		# Set BEFORE the handler is connected, so restating the choice on a rebuild is not a pick.
		radio.button_pressed = chosen
		radio.set_meta(HudCraftingVocab.KIT_PICKER_RADIO_META, recipe_id)
		radio.toggled.connect(func(on: bool) -> void:
			if on and not chosen:
				(callbacks["pick"] as Callable).call(item_id, recipe_id))
		rows.append(ProductionRecipeRows.row(radio, "", recipe_costs[index], columns, null))
	return rows

static func _costs(choice: Dictionary, kits: int, free: Dictionary, short_materials: Dictionary) -> Array:
	var passes := ProductionKits.passes_for(kits, float(choice["output_per_pass"]))
	var costs: Array = []
	for pair in choice["inputs"]:
		var material := String((pair as Array)[0])
		var amount := float((pair as Array)[1])
		var lacking := float(passes) * amount - float(free.get(material, 0.0)) > HudCraftingVocab.KIT_SHORT_EPSILON
		costs.append({ProductionRecipeRows.COST_MATERIAL: material, ProductionRecipeRows.COST_AMOUNT: amount,
			ProductionRecipeRows.COST_SHORT: lacking or short_materials.has(material)})
	return costs
