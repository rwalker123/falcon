class_name ProductionGoodView
extends VBoxContainer

## **THE DETAIL PANEL'S GOOD VIEW** — one good's page. Three nodes: `header` (back link, the held line and the tabs),
## this node (the open tab's content, which scrolls) and `footer` (the Make button). The menu mounts the header
## above its bench scroll and the footer below it, so neither ever scrolls.
##
## The held line is on every tab: one total, and how long it lasts in its tone. **Make** is the count and the recipe
## rows (one band in scope) or the band picker (several), with Make in the footer. **Stock** is made against used with
## the rate, the lots or grade counts, the craft track and the role line. **Who's making it** (several bands only)
## lists the benches with an order for the good. A good no recipe makes has no tabs: the stock stands alone.

signal place_opened(entity: int)
## Make on a band's bench: the band's entity, the recipe chosen and how many. The controller names the band.
signal make_requested(entity: int, recipe_id: String, count: int)
## The one band in scope was sent its order: the controller goes to its bench page.
signal made_on_band(entity: int)
## A count or a tick changed: the controller re-renders against what it already holds.
signal view_changed
## Another tab is showing (the controller puts the scroll back to the top).
signal tab_changed
## The back link was pressed (the controller knows where it goes).
signal back_requested

const TAB_MAKE := "make"
const TAB_STOCK := "stock"
const TAB_WHO := "who"

## The tab the player last chose, for the session (`reset_memory` for a harness); `""` is none yet. A good without
## that tab shows its first one and the choice is kept.
static var chosen_tab: String = ""

static func reset_memory() -> void:
	chosen_tab = ""

var header := VBoxContainer.new()
var footer := VBoxContainer.new()
## VIEW state carried across the per-snapshot rebuild: the good it is for, the recipe lit and the count for one band;
## the ticks and count for several; and the tab shown without being chosen (after a Make for several bands). The good
## or the scope changing resets all of it.
var _make_good: String = ""
var _scope_key: String = ""
var _make_choice: String = ""
var _make_count: int = HudCraftingVocab.MAKE_ORDER_COUNT
var _bands_primed: bool = false
var _bands_ticks: Dictionary = {}
var _bands_count: int = HudCraftingVocab.MAKE_ORDER_COUNT
var _forced_tab: String = ""
var _shown_tab: String = ""
## What the last render held, so a press evaluates against the newest snapshot.
var _members: Array = []
var _book: ProductionBook = null
var _good_id: String = ""
var _good_key: String = ""

func _init() -> void:
	name = "ProductionGoodView"
	header.name = "ProductionGoodHeader"
	footer.name = "ProductionGoodFooter"
	for box in [self, header, footer]:
		(box as VBoxContainer).add_theme_constant_override("separation", HudProductionVocab.SECTION_SEPARATION)
		(box as VBoxContainer).size_flags_horizontal = Control.SIZE_EXPAND_FILL

## Show or hide the page's three parts together.
func set_shown(shown: bool) -> void:
	visible = shown
	header.visible = shown
	footer.visible = shown and footer.get_child_count() > 0

func render(good: Dictionary, members: Array, book: ProductionBook, back_label: String = "", scope_key: String = "",
		back_mark: Dictionary = {}) -> void:
	_clear()
	if String(good[HudProductionVocab.GOOD_KEY]) != _make_good or scope_key != _scope_key:
		reset_make()
		_make_good = String(good[HudProductionVocab.GOOD_KEY])
		_scope_key = scope_key
		tab_changed.emit()
	_members = members
	_book = book
	_good_id = String(good[HudProductionVocab.GOOD_ID])
	_good_key = String(good[HudProductionVocab.GOOD_KEY])
	if back_label != "":
		header.add_child(ProductionWidgets.back_button(back_label,
			func() -> void: back_requested.emit(), back_mark))
	header.add_child(_held_line(good, members, book))
	var tabs := _tabs_of(good, members, book)
	var tab := TAB_STOCK
	if not tabs.is_empty():
		tab = _forced_tab if _forced_tab in tabs else (chosen_tab if chosen_tab in tabs else String(tabs[0]))
		header.add_child(_tab_row(tabs, tab))
	_shown_tab = tab
	match tab:
		TAB_MAKE:
			if members.size() == 1:
				_make_single(good, members[0], book)
			else:
				_make_several(good, members, book)
		TAB_STOCK:
			_stock(good, members, book)
		TAB_WHO:
			_benches(good, members, book)
	footer.visible = footer.get_child_count() > 0

func shown_tab() -> String:
	return _shown_tab

func _clear() -> void:
	for box in [self, header, footer]:
		for child in (box as Node).get_children():
			(box as Node).remove_child(child)
			child.queue_free()

## Leaving the good view (another page, no good picked) forgets the count, the recipe and the ticks.
func reset_make() -> void:
	_make_good = ""
	_make_choice = ""
	_make_count = HudCraftingVocab.MAKE_ORDER_COUNT
	_bands_primed = false
	_bands_ticks = {}
	_bands_count = HudCraftingVocab.MAKE_ORDER_COUNT
	_forced_tab = ""

# ---- the held line and the tabs --------------------------------------------------------------------

## `Held 6 · Lasts 2 turns`: one total whatever its grades or lots, and the turns left in their tone.
func _held_line(good: Dictionary, members: Array, book: ProductionBook) -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudProductionVocab.SECTION_SEPARATION)
	line.set_meta(HudProductionVocab.HELD_LINE_META, true)
	var caption := ProductionWidgets.cap(HudProductionVocab.SECTION_HELD)
	caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(caption)
	var held := ProductionModel.held_of(good, members)
	if held <= 0.0:
		# **ZERO IS SHOWN PLAINLY, IN ONE WORDING.** What the group keys is the chip's ink: a kit the people
		# lack has hands working bare this turn, a tool or a pile never made is only faint.
		var none_ink: Color = HudStyle.DANGER if String(good[HudProductionVocab.GOOD_GROUP]) == HudCraftingVocab.GROUP_KIT \
			else HudStyle.INK_FAINT
		var none := ProductionWidgets.chip(HudCraftingVocab.OWNED_NONE, none_ink)
		none.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		line.add_child(none)
	else:
		var item := String(good[HudProductionVocab.GOOD_KIND]) == HudProductionVocab.KIND_ITEM
		line.add_child(ProductionWidgets.label(
			HudCraftingVocab.OWNED_COUNT_FORMAT % int(held) if item else HudCraftingVocab.BATCH_AMOUNT_FORMAT % held,
			HudProductionVocab.NAME_FONT_SIZE, HudStyle.INK))
	var turns := float(good[HudProductionVocab.GOOD_TURNS])
	var flow: Dictionary = ProductionModel.flows(members).get(String(good[HudProductionVocab.GOOD_KEY]), {})
	if turns >= 0.0 and not flow.is_empty():
		var lasts := ProductionWidgets.label(
			ProductionModel.turns_text(turns, float(good[HudProductionVocab.GOOD_STOCK])),
			HudProductionVocab.NAME_FONT_SIZE,
			HudProductionVocab.tone_color(ProductionModel.tone_of(turns, book.stock_warning)))
		lasts.set_meta(HudProductionVocab.LASTS_META, true)
		line.add_child(lasts)
	return line

## The tabs this good has, `[]` for one no recipe makes.
func _tabs_of(good: Dictionary, members: Array, book: ProductionBook) -> Array:
	for band in members:
		if not ProductionMakePicker.offers_for(band, String(good[HudProductionVocab.GOOD_ID]), book).is_empty():
			return [TAB_MAKE, TAB_STOCK, TAB_WHO] if members.size() > 1 else [TAB_MAKE, TAB_STOCK]
	return []

func _tab_row(tabs: Array, shown: String) -> Control:
	var row := ProductionWidgets.tab_row()
	row.custom_minimum_size.x = HudProductionVocab.GOOD_CONTENT_WIDTH
	row.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	for id in tabs:
		row.add_child(ProductionWidgets.tab(String(id), String(HudProductionVocab.GOOD_TAB_NAMES[id]),
			String(HudProductionVocab.GOOD_TAB_MARKS[id]), id == shown, _choose_tab.bind(String(id))))
	return row

func _choose_tab(id: String) -> void:
	if id == _shown_tab:
		return
	chosen_tab = id
	_forced_tab = ""
	tab_changed.emit()
	view_changed.emit()

# ---- stock -----------------------------------------------------------------------------------------

func _stock(good: Dictionary, members: Array, book: ProductionBook) -> void:
	var flow := _flow_section(good, members, book)
	if flow != null:
		add_child(flow)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	if String(good[HudProductionVocab.GOOD_KIND]) == HudProductionVocab.KIND_ITEM:
		for line in ProductionModel.grade_lines(good, members, book):
			rows.add_child(_grade_line(line, book))
	else:
		for lot in ProductionModel.lots_of(String(good[HudProductionVocab.GOOD_ID]), members):
			rows.add_child(_lot_row(lot, book))
		var material := book.material(String(good[HudProductionVocab.GOOD_ID]))
		var track := _craft_track(String(material.get(HudCraftingVocab.MATERIAL_CRAFT_KEY, "")), book)
		if track != null:
			rows.add_child(track)
	if rows.get_child_count() > 0:
		add_child(rows)
	else:
		rows.free()
	var role := _role_line(good, book)
	if role != null:
		add_child(role)

## What the good is for, and a bench tool's benefit on its hover.
func _role_line(good: Dictionary, book: ProductionBook) -> Control:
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
	amount.custom_minimum_size = Vector2(HudProductionVocab.LOT_AMOUNT_WIDTH, 0.0)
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

# ---- made against used -----------------------------------------------------------------------------

## What makes and uses the good as two bars on one scale, the rate made and a key to the colours. Absent when
## nothing makes or uses it.
func _flow_section(good: Dictionary, members: Array, book: ProductionBook) -> Control:
	var flow: Dictionary = ProductionModel.flows(members).get(String(good[HudProductionVocab.GOOD_KEY]), {})
	if flow.is_empty():
		return null
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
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

# ---- who's making it -------------------------------------------------------------------------------

func _benches(good: Dictionary, members: Array, book: ProductionBook) -> void:
	var rows := ProductionModel.benches_for(String(good[HudProductionVocab.GOOD_KEY]), members, book)
	var by_entity := {}
	for band in members:
		by_entity[int((band as Dictionary).get("entity", ProductionScope.NO_ENTITY))] = band
	var good_key := String(good[HudProductionVocab.GOOD_KEY])
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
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
		section.add_child(ProductionBenchRows.good_row(band, here, float(row[HudProductionVocab.AMOUNT]), book,
			func() -> void: place_opened.emit(entity)))
	if section.get_child_count() == 0:
		section.add_child(ProductionWidgets.note(HudProductionVocab.NOBODY_MAKING))
	add_child(section)

# ---- making ----------------------------------------------------------------------------------------

## One band in scope: the count and the recipe rows, Make in the footer. The sim's own reason stands in their
## place when the band cannot make the good.
func _make_single(good: Dictionary, band: Dictionary, book: ProductionBook) -> void:
	var offers := ProductionMakePicker.offers_for(band, String(good[HudProductionVocab.GOOD_ID]), book)
	if offers.is_empty():
		return
	if not ProductionMakePicker.any_queueable(offers):
		add_child(_refusal_label(offers))
		return
	if not ProductionMakePicker.choice_is_queueable(offers, _make_choice):
		_make_choice = ProductionMakePicker.default_choice(offers)
	var entity := int(band.get("entity", ProductionScope.NO_ENTITY))
	var item_name := String(good[HudProductionVocab.GOOD_NAME])
	add_child(ProductionMakePicker.body(item_name, offers, book, _make_choice, _make_count, true,
		func(recipe_id: String) -> void: _make_choice = recipe_id,
		func(count: int) -> void:
			_make_count = count
			view_changed.emit(),
		ProductionWidgets.icon_for(String(good[HudProductionVocab.GOOD_ID])), "",
		ProductionModel.materials_held(band)))
	var make := _footer_button(offers.size() > 1)
	make.set_meta(HudCraftingVocab.PICKER_START_META, item_name)
	make.pressed.connect(func() -> void:
		var chosen := _make_choice
		var count := _make_count
		if chosen == "":
			return
		_make_count = HudCraftingVocab.MAKE_ORDER_COUNT
		make_requested.emit(entity, chosen, count)
		made_on_band.emit(entity))

## Several bands: the band picker itself, Make in the footer; the sim's reason when none of them can.
func _make_several(good: Dictionary, members: Array, book: ProductionBook) -> void:
	var entries := ProductionBandPicker.entries(members, _good_id, _good_key, book)
	if entries.is_empty():
		return
	if not ProductionBandPicker.any_can(entries):
		_bands_primed = false
		add_child(_refusal_label((entries[0] as Dictionary)["offers"]))
		return
	if not _bands_primed:
		_bands_primed = true
		_bands_ticks = ProductionBandPicker.default_ticks(entries)
	# A snapshot never re-ticks what the player unticked: only bands that left or can no longer queue are dropped.
	_bands_ticks = ProductionBandPicker.pruned(entries, _bands_ticks)
	add_child(ProductionBandPicker.build(String(good[HudProductionVocab.GOOD_NAME]), entries, _bands_ticks,
		_bands_count,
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
			view_changed.emit()))
	var several := entries.any(func(entry: Dictionary) -> bool: return (entry["offers"] as Array).size() > 1)
	var make := _footer_button(several)
	make.disabled = _bands_ticks.is_empty()
	make.set_meta(HudProductionVocab.BAND_START_META, true)
	make.pressed.connect(_start_band_make)

## The one large Make, in the footer. Where there are recipes to choose between, its hover says the choice holds.
func _footer_button(several_recipes: bool) -> Button:
	var button := Button.new()
	button.text = HudProductionVocab.MAKE_LABEL
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size.y = HudProductionVocab.FOOTER_MAKE_HEIGHT
	button.add_theme_font_size_override("font_size", HudProductionVocab.NAME_FONT_SIZE)
	HudStyle.apply_button(button, "primary")
	if several_recipes:
		button.tooltip_text = HudCraftingVocab.PICKER_LOCK_NOTE
	button.set_meta(HudProductionVocab.FOOTER_MAKE_META, true)
	footer.add_child(button)
	return button

## Make on every ticked band, in scope order, each with ITS recipe choice as the offers stand now; a band that
## can no longer queue it is skipped. `count` is items, as an order's count is. The page then shows who is making
## it, without that becoming the player's chosen tab.
func _start_band_make() -> void:
	var count := _bands_count
	var ticked := _bands_ticks.duplicate()
	var entries := ProductionBandPicker.entries(_members, _good_id, _good_key, _book)
	_bands_primed = false
	_bands_count = HudCraftingVocab.MAKE_ORDER_COUNT
	for entry in entries:
		var entity := int((entry as Dictionary)["entity"])
		if ticked.has(entity) and bool((entry as Dictionary)["can"]) and String((entry as Dictionary)["recipe"]) != "":
			make_requested.emit(entity, String((entry as Dictionary)["recipe"]), count)
	_forced_tab = TAB_WHO
	tab_changed.emit()
	view_changed.emit()

func _refusal_label(offers: Array) -> Label:
	var offer := ProductionMakePicker.refusal_of(offers)
	var ink: Color = HudCraftingVocab.REASON_COLORS.get(String(offer.get(HudCraftingVocab.OFFER_SEVERITY_KEY, "")),
		HudCraftingVocab.REASON_COLOR_QUIET)
	var label := ProductionWidgets.label(String(offer.get(HudCraftingVocab.OFFER_REASON_KEY, "")),
		HudProductionVocab.BODY_FONT_SIZE, ink)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2.ZERO
	return label
