class_name ProductionMakePicker
extends RefCounted

## **THE MAKE PICKER** — one item's box (`ProductionRecipeRows`: its art and name over one row per recipe, each
## with what it costs and what it makes / lasts / grades), under a count stepper where the caller wants one, and over
## `Cancel` / `Start`. The recipe cannot be changed once the build starts, which is why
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

## **THE PICKER WITHOUT ITS BUTTONS**: the count (when `stepped`) over the item's box of recipe rows. `item_name`
## heads it; `choice` is the lit radio; `icon` and `have` (the held figure, "" = the caller already shows it) head
## the box. `held` (`ProductionModel.materials_held`) puts each row's costs against what is held on its hover.
static func body(item_name: String, offers: Array, book: ProductionBook, choice: String, count: int,
		stepped: bool, on_choose: Callable, on_count: Callable, icon: Texture2D = null, have: String = "",
		held: Dictionary = {}) -> Control:
	var box := PanelContainer.new()
	box.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	box.set_meta(HudCraftingVocab.PICKER_META, item_name)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudProductionVocab.RECIPE_HEAD_SEPARATION)
	box.add_child(column)
	var several := offers.size() > 1
	if stepped:
		var ask := HBoxContainer.new()
		ask.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
		ask.add_child(ProductionWidgets.label(HudProductionVocab.MAKE_HOW_MANY, HudCraftingVocab.PICKER_HEADING_FONT_SIZE, HudStyle.INK))
		ask.add_child(stepper(count, on_count))
		column.add_child(ask)
	# The owned-at-tier figure sits beside each recipe only when some offer attributes its units: the sim
	# publishes -1 on every offer of an item whose recipes all make the same tier.
	var attributed := false
	for offer_variant in offers:
		if int((offer_variant as Dictionary).get(HudCraftingVocab.OFFER_OWNED_AT_TIER_KEY,
				HudCraftingVocab.OWNED_AT_TIER_UNATTRIBUTED)) != HudCraftingVocab.OWNED_AT_TIER_UNATTRIBUTED:
			attributed = true
	var group := ButtonGroup.new()
	var rows: Array = []
	var columns := ProductionRecipeRows.columns_of(offers.map(func(offer: Dictionary) -> Array: return _costs(offer, book)))
	for offer_variant in offers:
		var made := _option(offer_variant, group, book, columns, choice, on_choose, several, attributed)
		if not held.is_empty():
			_say_costs(made, offer_variant, book, held)
		rows.append(made)
	var facts := PackedStringArray([HudProductionVocab.MAKE_COUNT_FORMAT % count])
	if have != "":
		facts.insert(0, HudProductionVocab.OWNED_FORMAT % have)
	column.add_child(ProductionRecipeRows.item_box(icon, item_name,
		ProductionWidgets.label(HudProductionVocab.COUNT_JOIN.join(facts), HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM), rows))
	return box

## `body` over `Cancel` / `Start`, with the note that the recipe holds where there are several.
## `on_choose(recipe_id)`, `on_count(new_count)`, `on_start()` and `on_cancel()` are the caller's.
static func build(item_name: String, offers: Array, book: ProductionBook, choice: String, count: int,
		stepped: bool, on_choose: Callable, on_count: Callable, on_start: Callable, on_cancel: Callable,
		start_label: String = HudCraftingVocab.PICKER_START, icon: Texture2D = null, have: String = "") -> Control:
	var box := body(item_name, offers, book, choice, count, stepped, on_choose, on_count, icon, have)
	var column := box.get_child(0) as VBoxContainer
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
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
	if offers.size() > 1:
		column.add_child(ProductionWidgets.note(HudCraftingVocab.PICKER_LOCK_NOTE, HudStyle.INK_FAINT))
	return box

## One line per input, `Wood: 60 held, 4 needed`, for `recipe_id` among `offers`.
static func cost_lines(offers: Array, recipe_id: String, book: ProductionBook, held: Dictionary) -> Array:
	var lines: Array = []
	for offer in offers:
		if String((offer as Dictionary).get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, "")) != recipe_id:
			continue
		for cost in _costs(offer, book):
			var material := String((cost as Dictionary)[ProductionRecipeRows.COST_MATERIAL])
			lines.append(HudProductionVocab.COST_HELD_FORMAT % [material.capitalize(),
				ProductionWidgets.amount_text(float(held.get(material, 0.0))),
				ProductionWidgets.amount_text(float((cost as Dictionary)[ProductionRecipeRows.COST_AMOUNT]))])
	return lines

static func _say_costs(row: Control, offer: Dictionary, book: ProductionBook, held: Dictionary) -> void:
	var tip := "\n".join(PackedStringArray(cost_lines([offer],
		String(offer.get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, "")), book, held)))
	row.tooltip_text = tip
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	for radio in row.find_children("*", "CheckBox", true, false):
		(radio as Control).tooltip_text = tip

## `− 3 +`: the count stepper both pickers' footers share. Never below one.
static func stepper(count: int, on_count: Callable) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var minus := ProductionWidgets.glyph_button(HudCraftingVocab.ORDER_COUNT_DECREMENT, "", Callable())
	minus.disabled = count <= HudCraftingVocab.MAKE_ORDER_COUNT
	row.add_child(minus)
	var face := ProductionWidgets.label(str(count), HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK)
	face.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	face.custom_minimum_size = Vector2(HudCraftingVocab.ORDER_COUNT_WIDTH, 0.0)
	row.add_child(face)
	var plus := ProductionWidgets.glyph_button(HudCraftingVocab.ORDER_COUNT_INCREMENT, "", Callable())
	row.add_child(plus)
	ProductionWidgets.bind_count(minus, plus, "prodmake", count, HudCraftingVocab.MAKE_ORDER_COUNT, face,
		func(shown: float) -> String: return str(int(shown)), on_count)
	return row

static func _option(offer: Dictionary, group: ButtonGroup, book: ProductionBook, columns: Dictionary, choice: String,
		on_choose: Callable, choosable: bool, attributed: bool) -> Control:
	var recipe_id := String(offer.get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))
	var queueable := bool(offer.get(HudCraftingVocab.OFFER_QUEUEABLE_KEY, false))
	var label := String(offer.get(HudCraftingVocab.OFFER_RECIPE_LABEL_KEY, recipe_id))
	var costs := _costs(offer, book)
	var detail := _detail(offer, queueable, attributed)
	if not choosable:
		# One recipe has nothing to choose between: its label is a plain line, never a lone radio.
		return ProductionRecipeRows.row(null, label, costs, columns, detail)
	var radio := CheckBox.new()
	radio.text = label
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
	return ProductionRecipeRows.row(radio, "", costs, columns, detail)

## What the recipe makes, or the sim's reason it cannot be queued, and the units owned at its tier; null for none.
static func _detail(offer: Dictionary, queueable: bool, attributed: bool) -> Control:
	var summary_text := _summary(offer) if queueable else String(offer.get(HudCraftingVocab.OFFER_REASON_KEY, ""))
	var ink: Color = HudStyle.INK_FAINT if queueable else HudCraftingVocab.REASON_COLORS.get(
		String(offer.get(HudCraftingVocab.OFFER_SEVERITY_KEY, "")), HudCraftingVocab.REASON_COLOR_QUIET)
	if attributed:
		var owned := int(offer.get(HudCraftingVocab.OFFER_OWNED_AT_TIER_KEY, HudCraftingVocab.OWNED_AT_TIER_UNATTRIBUTED))
		var owned_text := str(maxi(owned, 0))
		summary_text = HudCraftingVocab.PICKER_SUMMARY_SEPARATOR.join(PackedStringArray(
			[summary_text, HudProductionVocab.OWNED_FORMAT % owned_text])) if summary_text != "" \
			else HudProductionVocab.OWNED_FORMAT % owned_text
	return ProductionWidgets.note(summary_text, ink) if summary_text != "" else null

## The recipe's inputs as `ProductionRecipeRows` costs: a short material marked, at the shortfall's `required` where one
## is published.
static func _costs(offer: Dictionary, book: ProductionBook) -> Array:
	var recipe := book.recipe(String(offer.get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, "")))
	var shortfalls := {}
	for row in offer.get(HudCraftingVocab.OFFER_SHORTFALLS_KEY, []):
		if row is Dictionary:
			shortfalls[String((row as Dictionary).get(HudCraftingVocab.SHORTFALL_MATERIAL_ID_KEY, ""))] = row
	var costs: Array = []
	for input in recipe.get(HudCraftingVocab.RECIPE_INPUTS_KEY, []):
		if not (input is Dictionary):
			continue
		var material_id := String((input as Dictionary).get(HudCraftingVocab.RECIPE_INPUT_MATERIAL_ID_KEY, ""))
		var amount := float((input as Dictionary).get(HudCraftingVocab.RECIPE_INPUT_AMOUNT_KEY, 0.0))
		var short: bool = shortfalls.has(material_id)
		if short:
			amount = float((shortfalls[material_id] as Dictionary).get(HudCraftingVocab.SHORTFALL_REQUIRED_KEY, amount))
		costs.append({ProductionRecipeRows.COST_MATERIAL: material_id, ProductionRecipeRows.COST_AMOUNT: amount,
			ProductionRecipeRows.COST_SHORT: short})
	return costs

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
