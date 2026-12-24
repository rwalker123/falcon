class_name ProductionKitSection
extends RefCounted

## **THE KITS SECTION OF A PLACE, STATUS ONLY** — one row per kit this band USES (people assigned, or some
## equipped): its name, how many of those people are equipped and the sim's reading of what it is short (or
## `All N <noun> equipped`). No buttons: making a kit is the Make list's job (`ProductionMakeListView`), whose
## kit step is `picker` below — `Make how many <Kit>s?` with a `− N +` stepper, then per item what the band
## owns, how many this order makes and the recipe it would use, and a footer that states the exact arithmetic
## of Make. All-`static`; the Make list owns the VIEW state (`kits`, `picks`).
##
## `callbacks` for `picker`: `count(n)`, `pick(item_id, recipe_id)`, `start(kit_id, kits, recipe_ids)`, `cancel()`.

## The kits whose row shows: those with people on them or some equipped.
static func used_needs(band: Dictionary, book: ProductionBook) -> Array:
	var used: Array = []
	for need_variant in ProductionKits.needs_of(band):
		var state := ProductionKits.state_of(need_variant, band, book)
		if int(state["people_total"]) > 0 or int(state["people_equipped"]) > 0:
			used.append(need_variant)
	return used

static func build(band: Dictionary, book: ProductionBook) -> Control:
	var needs := used_needs(band, book)
	if needs.is_empty():
		return null
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	section.add_child(ProductionWidgets.cap(HudProductionVocab.SECTION_KITS))
	for need_variant in needs:
		section.add_child(_row(need_variant, band, book))
	return section

## **A STATUS ROW** — the kit's name, who is equipped and the sim's reading of what it is short.
static func _row(need: Dictionary, band: Dictionary, book: ProductionBook) -> Control:
	var kit_id := String(need.get(HudCraftingVocab.KIT_NEED_KIT_ID_KEY, ""))
	var state := ProductionKits.state_of(need, band, book)
	var words := VBoxContainer.new()
	words.add_theme_constant_override("separation", 0)
	words.set_meta(HudCraftingVocab.KIT_ROW_META, kit_id)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	head.add_child(ProductionWidgets.label(ProductionKits.kit_name(need), HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK))
	var people_total := int(state["people_total"])
	var people_equipped := int(state["people_equipped"])
	var owned := HBoxContainer.new()
	owned.set_meta(HudCraftingVocab.KIT_OWNED_META, kit_id)
	if people_equipped > 0:
		owned.add_child(ProductionWidgets.label(HudCraftingVocab.KIT_OWNED_FORMAT % [people_equipped, people_total],
			HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK))
		owned.add_child(ProductionWidgets.chip(HudCraftingVocab.KIT_OWNED_CHIP, HudCraftingVocab.OWNED_GRADE_MID_COLOR))
	elif bool(state["in_use"]) and people_total > 0:
		owned.add_child(ProductionWidgets.chip(HudCraftingVocab.KIT_NONE_EQUIPPED, HudStyle.DANGER))
	head.add_child(owned)
	words.add_child(head)
	var reason := String(state["reason"])
	if reason != HudCraftingVocab.KIT_REASON_NOT_IN_USE and reason != "":
		var why := ProductionWidgets.note(reason, state["reason_ink"])
		why.set_meta(HudCraftingVocab.KIT_REASON_META, kit_id)
		words.add_child(why)
	return words

static func picker(need: Dictionary, band: Dictionary, book: ProductionBook, kits: int, picks: Dictionary,
		callbacks: Dictionary) -> Control:
	var kit_id := String(need.get(HudCraftingVocab.KIT_NEED_KIT_ID_KEY, ""))
	var plan := ProductionKits.plan(need, band, book, kits, picks)
	var box := PanelContainer.new()
	var style := HudStyle.readout_stylebox()
	style.border_color = HudStyle.SIGNAL_DEEP
	style.set_border_width_all(HudCraftingVocab.PICKER_BORDER_WIDTH)
	style.content_margin_left = HudCraftingVocab.PICKER_PADDING_H
	style.content_margin_right = HudCraftingVocab.PICKER_PADDING_H
	style.content_margin_top = HudCraftingVocab.PICKER_PADDING_V
	style.content_margin_bottom = HudCraftingVocab.PICKER_PADDING_V
	box.add_theme_stylebox_override("panel", style)
	box.set_meta(HudCraftingVocab.KIT_PICKER_META, kit_id)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudCraftingVocab.PICKER_LINE_SEPARATION)
	box.add_child(column)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var question := ProductionWidgets.label(HudCraftingVocab.KIT_PICKER_HEADING_FORMAT % ProductionKits.kit_name(need, kit_id),
		HudCraftingVocab.PICKER_HEADING_FONT_SIZE, HudStyle.INK)
	question.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(question)
	var minus := ProductionWidgets.glyph_button(HudCraftingVocab.KIT_PICKER_COUNT_DECREMENT, "",
		func() -> void: (callbacks["count"] as Callable).call(maxi(kits - 1, HudCraftingVocab.KIT_COUNT_MIN)))
	minus.disabled = kits <= HudCraftingVocab.KIT_COUNT_MIN
	minus.set_meta(HudCraftingVocab.KIT_PICKER_MINUS_META, kit_id)
	head.add_child(minus)
	var face := ProductionWidgets.label(str(kits), HudCraftingVocab.CREW_COUNT_FONT_SIZE, HudStyle.INK)
	face.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	face.custom_minimum_size = Vector2(HudCraftingVocab.ORDER_COUNT_WIDTH, 0.0)
	face.set_meta(HudCraftingVocab.KIT_PICKER_FACE_META, kits)
	head.add_child(face)
	var plus := ProductionWidgets.glyph_button(HudCraftingVocab.KIT_PICKER_COUNT_INCREMENT, "",
		func() -> void: (callbacks["count"] as Callable).call(kits + 1))
	plus.set_meta(HudCraftingVocab.KIT_PICKER_PLUS_META, kit_id)
	head.add_child(plus)
	column.add_child(head)

	# One block per item, stacked for the detail panel's width: its name, what is owned, how many this order
	# makes; then the recipe it would use.
	for entry_variant in plan["items"]:
		var entry: Dictionary = entry_variant
		var item_id := String(entry["item_id"])
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
		var item_label := ProductionWidgets.label(String(entry["name"]), HudCraftingVocab.KIT_PICKER_CELL_FONT_SIZE, HudStyle.INK)
		item_label.custom_minimum_size = Vector2(HudProductionVocab.NAME_COLUMN_WIDTH, 0.0)
		line.add_child(item_label)
		var owned_label := ProductionWidgets.label(HudProductionVocab.OWNED_FORMAT % (HudCraftingVocab.OWNED_COUNT_FORMAT % int(entry["owned"])),
			HudCraftingVocab.KIT_PICKER_CELL_FONT_SIZE, HudStyle.INK_DIM)
		owned_label.set_meta(HudCraftingVocab.KIT_PICKER_OWNED_META, item_id)
		line.add_child(owned_label)
		var make_label := ProductionWidgets.label(HudProductionVocab.MAKE_COUNT_FORMAT % kits,
			HudCraftingVocab.KIT_PICKER_CELL_FONT_SIZE, HudStyle.INK)
		make_label.set_meta(HudCraftingVocab.KIT_PICKER_MAKE_META, item_id)
		line.add_child(make_label)
		column.add_child(line)
		column.add_child(_recipe_cell(entry, callbacks))

	var message := ProductionWidgets.note("", HudStyle.INK_DIM)
	var short: Array = plan["short"]
	if not short.is_empty():
		var parts: Array[String] = []
		for pair in short:
			parts.append(HudCraftingVocab.KIT_PICKER_SHORT_PART_FORMAT % [
				String.num(float((pair as Array)[1]), HudCraftingVocab.SHORTFALL_DECIMALS), String((pair as Array)[0])])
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

## **ONE ITEM'S RECIPE CELL**: the sim's own refusal in its severity's ink when nothing can be queued; the bare
## cost of the one recipe there is; otherwise one radio per queueable recipe with its cost beside it.
static func _recipe_cell(entry: Dictionary, callbacks: Dictionary) -> Control:
	var item_id := String(entry["item_id"])
	var cell := HFlowContainer.new()
	cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cell.add_theme_constant_override("h_separation", HudCraftingVocab.KIT_PICKER_RADIO_SEPARATION)
	cell.set_meta(HudCraftingVocab.KIT_PICKER_RECIPE_CELL_META, item_id)
	var choices: Array = entry["choices"]
	if choices.is_empty():
		var reason := String(entry["reason"])
		if reason != "":
			cell.add_child(ProductionWidgets.label(reason, HudCraftingVocab.KIT_PICKER_COST_FONT_SIZE,
				HudCraftingVocab.REASON_COLORS.get(String(entry["severity"]), HudCraftingVocab.REASON_COLOR_QUIET)))
		return cell
	if choices.size() == 1:
		cell.add_child(_cost_flow((choices[0] as Dictionary)["inputs"]))
		return cell
	var group := ButtonGroup.new()
	for choice_variant in choices:
		var choice: Dictionary = choice_variant
		var recipe_id := String(choice["recipe_id"])
		var option := HBoxContainer.new()
		option.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
		var radio := CheckBox.new()
		radio.text = String(choice["label"])
		radio.button_group = group
		radio.focus_mode = Control.FOCUS_NONE
		radio.add_theme_font_size_override("font_size", HudCraftingVocab.KIT_PICKER_COST_FONT_SIZE)
		HudStyle.apply_radio(radio)
		# Set BEFORE the handler is connected, so restating the choice on a rebuild is not a pick.
		radio.button_pressed = recipe_id == String(entry["chosen"])
		radio.set_meta(HudCraftingVocab.KIT_PICKER_RADIO_META, recipe_id)
		radio.toggled.connect(func(on: bool) -> void:
			if on and recipe_id != String(entry["chosen"]):
				(callbacks["pick"] as Callable).call(item_id, recipe_id))
		option.add_child(radio)
		option.add_child(_cost_flow(choice["inputs"]))
		cell.add_child(option)
	return cell

## `4 hide · 2 fibre` over `[[material, amount], …]`, on one line.
static func _cost_flow(pairs: Array) -> Control:
	var flow := HBoxContainer.new()
	flow.add_theme_constant_override("separation", 0)
	for i in range(pairs.size()):
		var text := HudCraftingVocab.COST_CLAUSE_FORMAT % [
			ProductionWidgets.amount_text(float((pairs[i] as Array)[1])), String((pairs[i] as Array)[0])]
		if i < pairs.size() - 1:
			text += HudCraftingVocab.COST_SEPARATOR
		flow.add_child(ProductionWidgets.label(text, HudCraftingVocab.KIT_PICKER_COST_FONT_SIZE, HudStyle.INK_DIM))
	return flow
