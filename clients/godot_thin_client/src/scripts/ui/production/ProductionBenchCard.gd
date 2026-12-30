class_name ProductionBenchCard
extends RefCounted

## **ONE BENCH CARD, the benches list's unit** — the band's name, its crew, and each order it is running or
## holding (state dot, name, the same progress bar the place view draws), up to `CARD_MAX_ORDERS` and then
## "+N more". An idle band's card says so and carries a Make button into that band's "What to make" page. The whole card
## opens the place, as the bare row did; the for-the-tribe tag and its lines ride under the orders.
##
## All-`static`; every figure is handed in.

static func build(band: Dictionary, book: ProductionBook, on_open: Callable, tag: String, lines: Array,
		on_make: Callable, on_auto: Callable = Callable()) -> Control:
	var orders := ProductionStates.orders_of(band)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	column.add_child(_head(band, on_auto))
	if orders.is_empty():
		column.add_child(_idle_line(on_make, ProductionBenchRows.idle_auto_sub(_bench_of(band))))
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

## The widest a band's name and an Auto reason are given before they shorten with an ellipsis.
const NAME_MAX_WIDTH := 260.0
const REASON_MAX_WIDTH := 300.0

## A label that is as wide as its text up to `max_width`, then clips. (`clip_text` alone gives a label no minimum width at all, so in a
## row it is drawn with none.)
static func _fit_width(label: Label, max_width: float) -> void:
	var font := label.get_theme_font("font")
	var size := label.get_theme_font_size("font_size")
	var wanted := font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.custom_minimum_size.x = ceilf(minf(wanted, max_width))

static func _bench_of(band: Dictionary) -> Dictionary:
	return band.get(HudCraftingVocab.BAND_BENCH_KEY, {})

## The name line: mark, name, crew, and, beside them, the SAME Auto switch the band's own page has (`ProductionWidgets.auto_switch`),
## which sends for THIS band and does not open the page.
static func _head(band: Dictionary, on_auto: Callable) -> Control:
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", HudProductionVocab.SECTION_SEPARATION)
	var name_label := ProductionWidgets.label(TribeRoster.band_label(band), HudProductionVocab.NAME_FONT_SIZE, HudStyle.INK)
	var mark := ProductionScope.band_icon(band, HudProductionVocab.SCOPE_ICON_ROW)
	if mark != null:
		head.add_child(mark)
	# The name shows in full while there is room and shortens only past `NAME_MAX_WIDTH`, so the crew and the switch keep their place.
	_fit_width(name_label, NAME_MAX_WIDTH)
	head.add_child(_ignore(name_label))
	var crew := int(_bench_of(band).get(HudCraftingVocab.BENCH_WORKERS_KEY, 0))
	head.add_child(ProductionWidgets.crafters_mark(crew, HudProductionVocab.COUNT_MARK_SMALL_SIZE,
		HudProductionVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM))
	if on_auto.is_valid():
		# Beside the crew, not pushed to the card's far edge: on a wide window that edge is a void away from the name it belongs to.
		var switch := ProductionWidgets.auto_switch(bool(_bench_of(band).get(HudCraftingVocab.BENCH_AUTO_KEY, false)), on_auto)
		head.add_child(switch)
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

## `auto_sub` is why Auto made nothing, said in place of the bare "Idle" while Auto is on.
static func _idle_line(on_open: Callable, auto_sub: String) -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	var idle := ProductionWidgets.label(auto_sub if auto_sub != "" else HudProductionVocab.STATE_IDLE,
		HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK_DIM)
	_fit_width(idle, REASON_MAX_WIDTH)
	idle.tooltip_text = auto_sub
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
