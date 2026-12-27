class_name ProductionGoodView
extends VBoxContainer

## **THE DETAIL PANEL'S GOOD VIEW** — one good's page. Three nodes: `header` (back link, the held line and the tabs),
## this node (the open tab's content, which scrolls) and `footer` (the Make button). The menu mounts the header
## above its bench scroll and the footer below it, so neither ever scrolls.
##
## The held line is on every tab: one total, and how long it lasts in its tone. **Make** is the count and the recipe
## rows (one band in scope) or the band picker (several), with Make in the footer. **Stock** is made and used each
## turn, what is held by quality, and what a bench tool is for. **Who's making it** (several bands only)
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
	var tab: String = _forced_tab if _forced_tab in tabs else (chosen_tab if chosen_tab in tabs else String(tabs[0]))
	header.add_child(_tab_row(tabs, tab))
	# An empty last child: the header's own separation, so the open tab's page stands clear of what is above it.
	header.add_child(Control.new())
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

## The tabs this good has: Stock alone for one no recipe makes.
func _tabs_of(good: Dictionary, members: Array, book: ProductionBook) -> Array:
	for band in members:
		if not ProductionMakePicker.offers_for(band, String(good[HudProductionVocab.GOOD_ID]), book).is_empty():
			return [TAB_MAKE, TAB_STOCK, TAB_WHO] if members.size() > 1 else [TAB_MAKE, TAB_STOCK]
	return [TAB_STOCK]

func _tab_row(tabs: Array, shown: String) -> Control:
	var row := ProductionWidgets.tab_row()
	row.custom_minimum_size.x = HudProductionVocab.GOOD_CONTENT_WIDTH
	row.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	for id in tabs:
		row.add_child(ProductionWidgets.tab(String(id), String(HudProductionVocab.GOOD_TAB_NAMES[id]),
			String(HudProductionVocab.GOOD_TAB_MARKS[id]), id == shown, _choose_tab.bind(String(id))))
	if tabs.size() == 1:
		row.add_child(_empty_tab_place())
	return row

## A second tab's room beside a tab standing alone, so it is the size it is on other goods; the row's rule runs on.
func _empty_tab_place() -> Control:
	var place := Control.new()
	place.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	place.mouse_filter = Control.MOUSE_FILTER_IGNORE
	place.draw.connect(func() -> void:
		place.draw_rect(Rect2(0.0, place.size.y - PanelTabs.RULE_THICKNESS, place.size.x, PanelTabs.RULE_THICKNESS),
			HudStyle.LINE))
	return place

func _choose_tab(id: String) -> void:
	if id == _shown_tab:
		return
	chosen_tab = id
	_forced_tab = ""
	tab_changed.emit()
	view_changed.emit()

# ---- stock -----------------------------------------------------------------------------------------

## The Stock tab's titled sections: **Each turn** always, **Quality** where there is something to rate, **Used
## for** on a bench tool. A hairline stands between two sections.
func _stock(good: Dictionary, members: Array, book: ProductionBook) -> void:
	add_child(_each_turn(good, members))
	var quality := _quality(good, members, book)
	if quality != null:
		add_child(ProductionWidgets.section_rule())
		add_child(quality)
	var used_for := _used_for(good, book)
	if used_for != null:
		add_child(ProductionWidgets.section_rule())
		add_child(used_for)

func _section(heading: Label) -> VBoxContainer:
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", HudProductionVocab.SUGGESTION_SEPARATION)
	section.add_child(heading)
	return section

## The one thing about the good nothing else on the page says: what a bench tool buys, the sentence on its hover.
func _used_for(good: Dictionary, book: ProductionBook) -> Control:
	var offer: Dictionary = good[HudProductionVocab.GOOD_OFFER]
	var words := ProductionRoles.used_for(offer, book)
	if words == "":
		return null
	var section := _section(ProductionWidgets.section_heading(HudProductionVocab.SECTION_USED_FOR))
	var line := ProductionWidgets.note(words)
	line.set_meta(HudProductionVocab.USED_FOR_META, true)
	var benefit := ProductionRoles.tool_benefit(offer, book)
	if not benefit.is_empty():
		line.tooltip_text = String(benefit[HudProductionVocab.TOOLTIP])
		line.mouse_filter = Control.MOUSE_FILTER_STOP
	section.add_child(line)
	return section

# ---- quality ---------------------------------------------------------------------------------------

## What is held, by quality: an item's count at each grade, a material's amount in each lot with a column per
## axis. Null when nothing is rated, the held line already saying how much there is.
func _quality(good: Dictionary, members: Array, book: ProductionBook) -> Control:
	var table: Control
	if String(good[HudProductionVocab.GOOD_KIND]) == HudProductionVocab.KIND_ITEM:
		table = _grade_table(good, members, book)
	else:
		table = _lot_table(String(good[HudProductionVocab.GOOD_ID]), members, book)
	if table == null:
		return null
	var heading := ProductionWidgets.section_heading(HudProductionVocab.SECTION_QUALITY)
	heading.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	heading.tooltip_text = ProductionRoles.spent_first(good[HudProductionVocab.GOOD_OFFER], book)
	var section := _section(heading)
	section.add_child(table)
	return section

func _grade_table(good: Dictionary, members: Array, book: ProductionBook) -> Control:
	var lines := ProductionModel.grade_lines(good, members, book)
	var graded := lines.any(func(line: Dictionary) -> bool:
		return ProductionModel.grade_rung(String(line[HudProductionVocab.GRADE]), book) >= 0)
	if not graded:
		return null
	var table := _table([HudProductionVocab.QUALITY_COUNT, HudProductionVocab.QUALITY_GRADE])
	for line in lines:
		table.add_child(_cell(HudCraftingVocab.OWNED_COUNT_FORMAT % int(line[HudProductionVocab.COUNT]), HudStyle.INK))
		var grade := String(line[HudProductionVocab.GRADE])
		if ProductionModel.grade_rung(grade, book) >= 0:
			table.add_child(_cell(grade, ProductionModel.grade_color(grade, book)))
		else:
			table.add_child(_cell(HudProductionVocab.QUALITY_NONE, HudStyle.INK_FAINT))
	return table

func _lot_table(material_id: String, members: Array, book: ProductionBook) -> Control:
	var lots := ProductionModel.lots_of(material_id, members)
	# Each lot's readings by axis; the axes in the order the lots first publish them.
	var axes: Array[String] = []
	var rated: Array[Dictionary] = []
	for lot in lots:
		var by_axis := {}
		for reading_variant in lot.get(HudCraftingVocab.BATCH_READINGS_KEY, []):
			if not (reading_variant is Dictionary):
				continue
			var reading: Dictionary = reading_variant
			var axis := String(reading.get(HudCraftingVocab.READING_AXIS_KEY, ""))
			by_axis[axis] = String(reading.get(HudCraftingVocab.READING_BAND_NAME_KEY, ""))
			if not axis in axes:
				axes.append(axis)
		rated.append(by_axis)
	if axes.is_empty():
		return null
	var heads: Array = [HudProductionVocab.QUALITY_AMOUNT]
	for axis in axes:
		heads.append(axis.left(1).to_upper() + axis.substr(1))
	var table := _table(heads)
	for index in range(lots.size()):
		table.add_child(_cell(
			HudCraftingVocab.BATCH_AMOUNT_FORMAT % float(lots[index].get(HudCraftingVocab.BATCH_AMOUNT_KEY, 0.0)),
			HudStyle.INK))
		for axis in axes:
			var band_name := String(rated[index].get(axis, ""))
			if band_name == "":
				table.add_child(_cell(HudProductionVocab.QUALITY_NONE, HudStyle.INK_FAINT))
			else:
				table.add_child(_cell(band_name, _reading_tint(band_name, book)))
	return table

## A grid with its quiet head row; cells follow in reading order.
func _table(heads: Array) -> GridContainer:
	var table := GridContainer.new()
	table.columns = heads.size()
	table.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	table.add_theme_constant_override("h_separation", HudProductionVocab.QUALITY_COLUMN_GAP)
	table.add_theme_constant_override("v_separation", HudProductionVocab.ROW_SEPARATION)
	table.set_meta(HudProductionVocab.QUALITY_TABLE_META, true)
	for words in heads:
		var head := ProductionWidgets.label(String(words), HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK_FAINT)
		head.set_meta(HudProductionVocab.QUALITY_HEAD_META, words)
		table.add_child(head)
	return table

func _cell(text: String, ink: Color) -> Label:
	var cell := ProductionWidgets.label(text, HudProductionVocab.BODY_FONT_SIZE, ink)
	cell.set_meta(HudProductionVocab.QUALITY_CELL_META, true)
	return cell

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

# ---- each turn -------------------------------------------------------------------------------------

## Made and used as two bars on one scale, each over its own sources. Both rows stand at 0 too.
func _each_turn(good: Dictionary, members: Array) -> Control:
	var flow: Dictionary = ProductionModel.flows(members).get(String(good[HudProductionVocab.GOOD_KEY]), {})
	var made_total := float(flow.get(HudProductionVocab.TOTAL, 0.0))
	var used_total := float(flow.get(HudProductionVocab.USED_TOTAL, 0.0))
	var scale_total := maxf(made_total, used_total)
	var section := _section(ProductionWidgets.section_heading(HudProductionVocab.SECTION_EACH_TURN))
	section.add_child(_flow_side(HudProductionVocab.MADE_LABEL, HudProductionVocab.MADE,
		flow.get(HudProductionVocab.MADE, {}), made_total, scale_total))
	section.add_child(_flow_side(HudProductionVocab.USED_LABEL, HudProductionVocab.USED,
		flow.get(HudProductionVocab.USED, {}), used_total, scale_total))
	return section

## One side: its bar row, and under it where the amount comes from or goes.
func _flow_side(words: String, side: String, by_source: Dictionary, total: float, scale_total: float) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	box.add_child(_flow_row(words, side, by_source, total, scale_total))
	if total > 0.0:
		box.add_child(_source_line(side, by_source))
	return box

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

## `from`, then each source's swatch, name and amount in the bar's order, starting under the bar's left edge.
func _source_line(side: String, by_source: Dictionary) -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var indent := Control.new()
	indent.custom_minimum_size.x = HudProductionVocab.FLOW_LABEL_WIDTH
	line.add_child(indent)
	var sources := HFlowContainer.new()
	sources.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sources.add_theme_constant_override("h_separation", HudProductionVocab.FLOW_SOURCE_GAP)
	sources.set_meta(HudProductionVocab.FLOW_SOURCE_LINE_META, side)
	sources.add_child(ProductionWidgets.label(String(HudProductionVocab.FLOW_SOURCE_LEADS[side]),
		HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK_FAINT))
	for source in HudProductionVocab.FLOW_SOURCES:
		if by_source.has(source):
			sources.add_child(_flow_source(source, float(by_source[source])))
	line.add_child(sources)
	return line

func _flow_source(source: String, amount: float) -> Control:
	var entry := HBoxContainer.new()
	entry.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	entry.set_meta(HudProductionVocab.FLOW_SOURCE_META, source)
	var swatch := ColorRect.new()
	swatch.color = HudProductionVocab.flow_color(source)
	swatch.custom_minimum_size = Vector2(HudProductionVocab.FLOW_SWATCH, HudProductionVocab.FLOW_SWATCH)
	swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	entry.add_child(swatch)
	entry.add_child(ProductionWidgets.label(HudProductionVocab.FLOW_SOURCE_FORMAT % [
		HudProductionVocab.FLOW_SOURCE_NAMES[source], ProductionWidgets.amount_text(amount)],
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
