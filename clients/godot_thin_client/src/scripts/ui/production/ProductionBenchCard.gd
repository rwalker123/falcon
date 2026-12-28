class_name ProductionBenchCard
extends RefCounted

## **ONE BENCH CARD, the benches list's unit** — the band's name, its crew, and each order it is running or
## holding (state dot, name, the same progress bar the place view draws), up to `CARD_MAX_ORDERS` and then
## "+N more". An idle band's card says so and carries a Make button into that band's "What to make" page. The whole card
## opens the place, as the bare row did; the for-the-tribe tag and its lines ride under the orders.
##
## All-`static`; every figure is handed in.

static func build(band: Dictionary, book: ProductionBook, on_open: Callable, tag: String, lines: Array,
		on_make: Callable) -> Control:
	var orders := ProductionStates.orders_of(band)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	column.add_child(_head(band))
	if orders.is_empty():
		column.add_child(_idle_line(on_make))
	else:
		var shown := mini(orders.size(), HudProductionVocab.CARD_MAX_ORDERS)
		for index in shown:
			column.add_child(_order_line(orders[index] as Dictionary, book))
		if orders.size() > shown:
			column.add_child(_ignore(ProductionWidgets.note(HudProductionVocab.CARD_MORE_FORMAT % (orders.size() - shown))))
	if tag != "":
		var chip := ProductionWidgets.chip(tag, HudStyle.TRADE)
		chip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		column.add_child(chip)
	for text in lines:
		column.add_child(_ignore(ProductionWidgets.note(String(text))))
	var card := PanelContainer.new()
	card.mouse_filter = Control.MOUSE_FILTER_PASS
	var box := StyleBoxFlat.new()
	box.bg_color = Color(HudStyle.GROUND, HudProductionVocab.CARD_FILL_ALPHA)
	box.border_color = Color(HudStyle.LINE_SOFT, HudProductionVocab.CARD_BORDER_ALPHA)
	box.set_border_width_all(HudProductionVocab.TILE_BORDER_WIDTH)
	box.set_corner_radius_all(HudProductionVocab.TILE_CORNER_RADIUS)
	box.set_content_margin_all(HudProductionVocab.CARD_PADDING)
	card.add_theme_stylebox_override("panel", box)
	card.add_child(column)
	return ProductionWidgets.hover_row(card, on_open)

static func _head(band: Dictionary) -> Control:
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", HudProductionVocab.SECTION_SEPARATION)
	var name_label := ProductionWidgets.label(TribeRoster.band_label(band), HudProductionVocab.NAME_FONT_SIZE, HudStyle.INK)
	var mark := ProductionScope.band_icon(band, HudProductionVocab.SCOPE_ICON_ROW)
	if mark != null:
		head.add_child(mark)
	head.add_child(_ignore(name_label))
	var crew := int(((band.get(HudCraftingVocab.BAND_BENCH_KEY, {}) as Dictionary)).get(HudCraftingVocab.BENCH_WORKERS_KEY, 0))
	head.add_child(ProductionWidgets.crafters_mark(crew, HudProductionVocab.COUNT_MARK_SMALL_SIZE,
		HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM))
	return head

static func _order_line(order: Dictionary, book: ProductionBook) -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	# The dot keeps its own hover; its press still reaches the card.
	var dot := ProductionWidgets.state_dot(ProductionStates.state_of_order(order), ProductionOrderRow.dot_tip(order))
	dot.mouse_filter = Control.MOUSE_FILTER_PASS
	line.add_child(dot)
	var name_label := ProductionWidgets.label(ProductionBenchRows.order_name(order, book),
		HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK)
	name_label.clip_text = true
	name_label.custom_minimum_size = Vector2(HudProductionVocab.NAME_COLUMN_WIDTH, 0.0)
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	line.add_child(_ignore(name_label))
	var bar := ProductionWidgets.bar(ProductionBenchRows.progress_fraction(order), HudStyle.SIGNAL, HudProductionVocab.BAR_HEIGHT)
	bar.custom_minimum_size.x = HudProductionVocab.CARD_BAR_WIDTH
	bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.tooltip_text = ProductionBenchRows.progress_tooltip(order, book)
	bar.mouse_filter = Control.MOUSE_FILTER_PASS
	line.add_child(bar)
	return line

static func _idle_line(on_open: Callable) -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var idle := ProductionWidgets.label(HudProductionVocab.STATE_IDLE, HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK_DIM)
	line.add_child(_ignore(idle))
	var button := Button.new()
	button.text = HudProductionVocab.CARD_MAKE_SOMETHING
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
	HudStyle.apply_button(button, "primary")
	button.set_meta(HudProductionVocab.CARD_MAKE_META, true)
	button.pressed.connect(on_open)
	line.add_child(button)
	return line

static func _ignore(control: Control) -> Control:
	control.mouse_filter = Control.MOUSE_FILTER_PASS if control.tooltip_text != "" else Control.MOUSE_FILTER_IGNORE
	return control
