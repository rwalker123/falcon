class_name ProductionMakePicker
extends RefCounted

## **THE MAKE PICKER** — today's recipe choice, drawn at the detail panel's width: one radio line per recipe
## (its label, what it costs, and what it makes / lasts / grades) under a heading, a count stepper where the
## caller wants one, and `Cancel` / `Start`. The recipe cannot be changed once the build starts, which is why
## the choice is made here and not afterwards.
##
## All-`static`. The caller owns the VIEW state (`choice`, `count`) so it survives a snapshot rebuild and
## hands it back each time; a press calls back, the caller re-renders.

## Every offer that makes one thing, in the order the sim published them. `item_id` is an item's id or a bare
## material id (a Make-next entry can name a material); a material's offers are joined through the recipe
## book, because an offer carries no material id of its own (`ProductionModel.row_key_of`).
static func offers_for(band: Dictionary, item_id: String, book: ProductionBook) -> Array:
	var found: Array = []
	var material_key := HudCraftingVocab.LEDGER_MATERIAL_ROW_KEY_FORMAT % item_id
	for offer_variant in band.get(HudCraftingVocab.BAND_CRAFT_OFFERS_KEY, []):
		if not (offer_variant is Dictionary):
			continue
		var key := ProductionModel.row_key_of(offer_variant, book)
		if key == item_id or key == material_key:
			found.append(offer_variant)
	return found

## The suggested offer's own words on why nothing can be queued, else the first offer's — the sim's, verbatim.
static func refusal_of(offers: Array) -> Dictionary:
	var first: Dictionary = {}
	for offer in offers:
		if first.is_empty():
			first = offer
		if bool((offer as Dictionary).get(HudCraftingVocab.OFFER_SUGGESTED_KEY, false)):
			return offer
	return first

static func any_queueable(offers: Array) -> bool:
	for offer in offers:
		if bool((offer as Dictionary).get(HudCraftingVocab.OFFER_QUEUEABLE_KEY, false)):
			return true
	return false

## The recipe to preselect: the suggested offer if it can be queued, else the first that can, else `""`.
static func default_choice(offers: Array) -> String:
	for offer in offers:
		if bool((offer as Dictionary).get(HudCraftingVocab.OFFER_SUGGESTED_KEY, false)) \
				and bool((offer as Dictionary).get(HudCraftingVocab.OFFER_QUEUEABLE_KEY, false)):
			return String((offer as Dictionary).get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))
	for offer in offers:
		if bool((offer as Dictionary).get(HudCraftingVocab.OFFER_QUEUEABLE_KEY, false)):
			return String((offer as Dictionary).get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))
	return ""

static func choice_is_queueable(offers: Array, recipe_id: String) -> bool:
	for offer in offers:
		if String((offer as Dictionary).get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, "")) == recipe_id:
			return bool((offer as Dictionary).get(HudCraftingVocab.OFFER_QUEUEABLE_KEY, false))
	return false

## `item_name` heads it; `choice` is the lit radio; `count` shows in the stepper when `stepped`.
## `on_choose(recipe_id)`, `on_count(new_count)`, `on_start()` and `on_cancel()` are the caller's.
static func build(item_name: String, offers: Array, book: ProductionBook, choice: String, count: int,
		stepped: bool, on_choose: Callable, on_count: Callable, on_start: Callable, on_cancel: Callable,
		start_label: String = HudCraftingVocab.PICKER_START) -> Control:
	var box := PanelContainer.new()
	var style := HudStyle.readout_stylebox()
	style.border_color = HudStyle.SIGNAL_DEEP
	style.set_border_width_all(HudCraftingVocab.PICKER_BORDER_WIDTH)
	style.content_margin_left = HudCraftingVocab.PICKER_PADDING_H
	style.content_margin_right = HudCraftingVocab.PICKER_PADDING_H
	style.content_margin_top = HudCraftingVocab.PICKER_PADDING_V
	style.content_margin_bottom = HudCraftingVocab.PICKER_PADDING_V
	box.add_theme_stylebox_override("panel", style)
	box.set_meta(HudCraftingVocab.PICKER_META, item_name)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudCraftingVocab.PICKER_LINE_SEPARATION)
	box.add_child(column)
	var several := offers.size() > 1
	if several:
		column.add_child(ProductionWidgets.label(HudCraftingVocab.PICKER_HEADING_FORMAT % item_name,
			HudCraftingVocab.PICKER_HEADING_FONT_SIZE, HudStyle.INK))
	# The owned-at-tier figure sits beside each recipe only when some offer attributes its units: the sim
	# publishes -1 on every offer of an item whose recipes all make the same tier.
	var attributed := false
	for offer_variant in offers:
		if int((offer_variant as Dictionary).get(HudCraftingVocab.OFFER_OWNED_AT_TIER_KEY,
				HudCraftingVocab.OWNED_AT_TIER_UNATTRIBUTED)) != HudCraftingVocab.OWNED_AT_TIER_UNATTRIBUTED:
			attributed = true
	var group := ButtonGroup.new()
	for offer_variant in offers:
		column.add_child(_option(offer_variant, group, book, choice, on_choose, several, attributed))
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	if stepped:
		footer.add_child(stepper(count, on_count))
	if on_cancel.is_valid():
		var cancel := Button.new()
		cancel.text = HudCraftingVocab.PICKER_CANCEL
		cancel.focus_mode = Control.FOCUS_NONE
		cancel.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
		HudStyle.apply_button(cancel, "ghost")
		cancel.set_meta(HudCraftingVocab.PICKER_CANCEL_META, item_name)
		cancel.pressed.connect(on_cancel)
		footer.add_child(cancel)
	var start := Button.new()
	start.text = start_label
	start.focus_mode = Control.FOCUS_NONE
	start.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
	HudStyle.apply_button(start, "primary")
	start.disabled = choice == ""
	start.set_meta(HudCraftingVocab.PICKER_START_META, item_name)
	start.pressed.connect(on_start)
	footer.add_child(start)
	column.add_child(footer)
	if several:
		column.add_child(ProductionWidgets.note(HudCraftingVocab.PICKER_LOCK_NOTE, HudStyle.INK_FAINT))
	return box

## `− 3 +`: the count stepper both pickers' footers share. Never below one.
static func stepper(count: int, on_count: Callable) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	row.add_child(ProductionWidgets.glyph_button(HudCraftingVocab.ORDER_COUNT_DECREMENT, "",
		func() -> void: on_count.call(maxi(count - 1, 1))))
	var face := ProductionWidgets.label(str(count), HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK)
	face.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	face.custom_minimum_size = Vector2(HudCraftingVocab.ORDER_COUNT_WIDTH, 0.0)
	row.add_child(face)
	row.add_child(ProductionWidgets.glyph_button(HudCraftingVocab.ORDER_COUNT_INCREMENT, "",
		func() -> void: on_count.call(count + 1)))
	return row

static func _option(offer: Dictionary, group: ButtonGroup, book: ProductionBook, choice: String,
		on_choose: Callable, choosable: bool, attributed: bool) -> Control:
	var recipe_id := String(offer.get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))
	var queueable := bool(offer.get(HudCraftingVocab.OFFER_QUEUEABLE_KEY, false))
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", 0)
	var radio := CheckBox.new()
	radio.text = String(offer.get(HudCraftingVocab.OFFER_RECIPE_LABEL_KEY, recipe_id))
	if not choosable:
		# One recipe has nothing to choose between: its label is a plain line, never a lone radio.
		var only := ProductionWidgets.label(radio.text, HudCraftingVocab.PICKER_OPTION_FONT_SIZE, HudStyle.INK)
		if radio.text != "":
			wrap.add_child(only)
		radio.free()
		return _finish_option(wrap, offer, book, queueable, attributed)
	radio.button_group = group
	radio.focus_mode = Control.FOCUS_NONE
	radio.add_theme_font_size_override("font_size", HudCraftingVocab.PICKER_OPTION_FONT_SIZE)
	HudStyle.apply_radio(radio)
	# Set BEFORE the handler is connected, so restating the choice on a rebuild is not a pick.
	radio.button_pressed = recipe_id == choice
	radio.disabled = not queueable
	radio.set_meta(HudCraftingVocab.PICKER_OPTION_META, recipe_id)
	radio.toggled.connect(func(on: bool) -> void:
		if on:
			on_choose.call(recipe_id))
	wrap.add_child(radio)
	return _finish_option(wrap, offer, book, queueable, attributed)

static func _finish_option(wrap: VBoxContainer, offer: Dictionary, book: ProductionBook, queueable: bool,
		attributed: bool) -> Control:
	var cost := _cost_flow(offer, book)
	if cost != null:
		wrap.add_child(cost)
	var summary_text := _summary(offer) if queueable else String(offer.get(HudCraftingVocab.OFFER_REASON_KEY, ""))
	var ink: Color = HudStyle.INK_FAINT if queueable else HudCraftingVocab.REASON_COLORS.get(
		String(offer.get(HudCraftingVocab.OFFER_SEVERITY_KEY, "")), HudCraftingVocab.REASON_COLOR_QUIET)
	if attributed:
		var owned := int(offer.get(HudCraftingVocab.OFFER_OWNED_AT_TIER_KEY, HudCraftingVocab.OWNED_AT_TIER_UNATTRIBUTED))
		var owned_text := HudCraftingVocab.OWNED_COUNT_FORMAT % owned if owned > 0 else HudCraftingVocab.RECIPES_OWNED_NONE
		summary_text = HudCraftingVocab.PICKER_SUMMARY_SEPARATOR.join(PackedStringArray(
			[summary_text, HudProductionVocab.OWNED_FORMAT % owned_text])) if summary_text != "" \
			else HudProductionVocab.OWNED_FORMAT % owned_text
	if summary_text != "":
		wrap.add_child(ProductionWidgets.note(summary_text, ink))
	return wrap

## `4 wood · 0.5 hide` — a short material in danger ink, at the shortfall's `required` where one is published.
static func _cost_flow(offer: Dictionary, book: ProductionBook) -> Control:
	var recipe := book.recipe(String(offer.get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, "")))
	var inputs: Array = recipe.get(HudCraftingVocab.RECIPE_INPUTS_KEY, [])
	if inputs.is_empty():
		return null
	var shortfalls := {}
	for row in offer.get(HudCraftingVocab.OFFER_SHORTFALLS_KEY, []):
		if row is Dictionary:
			shortfalls[String((row as Dictionary).get(HudCraftingVocab.SHORTFALL_MATERIAL_ID_KEY, ""))] = row
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 0)
	flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for index in range(inputs.size()):
		if not (inputs[index] is Dictionary):
			continue
		var input: Dictionary = inputs[index]
		var material_id := String(input.get(HudCraftingVocab.RECIPE_INPUT_MATERIAL_ID_KEY, ""))
		var amount := float(input.get(HudCraftingVocab.RECIPE_INPUT_AMOUNT_KEY, 0.0))
		var short: bool = shortfalls.has(material_id)
		if short:
			amount = float((shortfalls[material_id] as Dictionary).get(HudCraftingVocab.SHORTFALL_REQUIRED_KEY, amount))
		var text := HudCraftingVocab.COST_CLAUSE_FORMAT % [ProductionWidgets.amount_text(amount), material_id]
		if index < inputs.size() - 1:
			text += HudCraftingVocab.COST_SEPARATOR
		flow.add_child(ProductionWidgets.label(text, HudProductionVocab.SMALL_FONT_SIZE,
			HudStyle.DANGER if short else HudStyle.INK_DIM))
	return flow

## `<grade> · <makes> · lasts <lasts>`, each clause present only when the sim published it.
static func _summary(offer: Dictionary) -> String:
	var parts: Array[String] = []
	var grade := String(offer.get(HudCraftingVocab.OFFER_OUTPUT_GRADE_KEY, ""))
	if grade != "":
		parts.append(grade)
	var makes := String(offer.get(HudCraftingVocab.OFFER_MAKES_KEY, ""))
	if makes != "":
		parts.append(makes)
	var lasts := String(offer.get(HudCraftingVocab.OFFER_LASTS_KEY, ""))
	if lasts != "":
		parts.append(HudCraftingVocab.PICKER_LASTS_FORMAT % lasts)
	return HudCraftingVocab.PICKER_SUMMARY_SEPARATOR.join(parts)
