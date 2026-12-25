class_name ProductionMenu
extends AutoSizingPanel

## **THE ONE PRODUCTION MENU** — the bar (scope, totals, close), a **Goods on hand** section and a **bench**
## section, one card at the room's left edge. A free-floating card, so it is an `AutoSizingPanel`
## (`panel-framework.md` → "the free-floating helper"), but its height is the SUM of two scrolling bodies, which the
## base class's single-scroll fit cannot express, so `_fit` divides the room between them itself and sets the card's
## height once.
##
## **THE SECTIONS.** Each is a heading line (a caret, the name, an optional mark) that opens and closes its body; the
## whole heading is the target. The headings and the bar are always visible and the bodies scroll separately. Goods
## takes its natural height, at most `GOODS_BODY_MAX_SHARE` of what the bodies have between them, and the bench gets
## the rest. The card is only as tall as its content, at most the room.
##
## **SHORT ROOMS OPEN ONE AT A TIME.** When the bodies' room cannot give each `BENCH_BODY_MIN_ROWS` bench rows,
## opening one section closes the other, and the bench is the one open at first.
##
## **OPEN OR CLOSED IS REMEMBERED FOR THE SESSION** — static, so it survives the menu closing and a change of village.

## Both sections start open; these are the player's last choices (`reset_memory` for a harness).
static var goods_open: bool = true
static var bench_open: bool = true

static func reset_memory() -> void:
	goods_open = true
	bench_open = true

var _card: PanelContainer = null
var _column: VBoxContainer = null
var _bar_slot: Control = null
var _goods_head: Control = null
var _bench_head: Control = null
var _goods_scroll: ScrollContainer = null
var _bench_scroll: ScrollContainer = null
var _goods_body: VBoxContainer = null
var _bench_body: VBoxContainer = null
var _rect: Rect2 = Rect2()
var _fit_pending: bool = false
var _single: bool = false
## What the bench body may use when it is shown alone or beside goods: handed to views that size to it.
var _bench_room: float = 0.0
var _bench_heading_icon: Callable = Callable()
var _bench_heading_text: String = ""

func _init(panel_name: String = "ProductionMenu") -> void:
	name = panel_name

func _ready() -> void:
	super()
	# The menu eats its own clicks and only its own: a press on it must never also select the hex behind it.
	mouse_filter = Control.MOUSE_FILTER_STOP
	bottom_margin = 0.0
	_card = PanelContainer.new()
	_card.name = "%sCard" % name
	_card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	_card.add_theme_stylebox_override("panel", HudStyle.card_stylebox())
	add_child(_card)
	_column = VBoxContainer.new()
	_column.name = "%sColumn" % name
	_column.add_theme_constant_override("separation", HudProductionVocab.MENU_SEPARATION)
	_card.add_child(_column)
	_bar_slot = Control.new()
	_bar_slot.name = "ProductionBar"
	_bar_slot.mouse_filter = Control.MOUSE_FILTER_PASS
	_column.add_child(_bar_slot)
	_goods_head = _head_shell(HudProductionVocab.SECTION_GOODS)
	_column.add_child(_goods_head)
	_goods_scroll = _scroll("ProductionGoodsScroll")
	_goods_body = _body_in(_goods_scroll, "ProductionGoodsBody")
	_column.add_child(_goods_scroll)
	_bench_head = _head_shell(HudProductionVocab.SECTION_BENCH)
	_column.add_child(_bench_head)
	_bench_scroll = _scroll("ProductionBenchScroll")
	_bench_body = _body_in(_bench_scroll, "ProductionBenchBody")
	_column.add_child(_bench_scroll)
	_fill_head(_goods_head, HudProductionVocab.SECTION_GOODS, Callable(), HudProductionVocab.GOODS_HEAD_TEXT)

func _scroll(scroll_name: String) -> ScrollContainer:
	var scroll := ScrollContainer.new()
	scroll.name = scroll_name
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.set_meta(HudProductionVocab.SECTION_BODY_META, scroll_name)
	return scroll

## The scroll bar is drawn over the right edge of what it scrolls, so each body keeps a gutter of its own for it.
func _body_in(scroll: ScrollContainer, body_name: String) -> VBoxContainer:
	var gutter := MarginContainer.new()
	gutter.name = "%sGutter" % body_name
	gutter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gutter.add_theme_constant_override("margin_right", HudProductionVocab.SCROLL_GUTTER)
	scroll.add_child(gutter)
	var body := VBoxContainer.new()
	body.name = body_name
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", HudProductionVocab.SECTION_SEPARATION)
	gutter.add_child(body)
	return body

func _head_shell(section: String) -> Control:
	var shell := MarginContainer.new()
	shell.custom_minimum_size = Vector2(0.0, HudProductionVocab.SECTION_HEAD_HEIGHT)
	shell.set_meta(HudProductionVocab.SECTION_HEAD_META, section)
	return shell

## The bar, goods and bench contents, mounted once: each re-renders itself in place, so a re-render never costs the
## player their scroll place.
func mount_bar(content: Control) -> void:
	_bar_slot.add_child(content)
	content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func mount_goods(content: Control) -> void:
	_goods_body.add_child(content)

func mount_bench(content: Control) -> void:
	_bench_body.add_child(content)

func bench_body() -> VBoxContainer:
	return _bench_body

func bench_scroll() -> ScrollContainer:
	return _bench_scroll

func goods_scroll() -> ScrollContainer:
	return _goods_scroll

## The scroll the bench view (and its drag-and-drop edge scrolling) lives in.
func scroll() -> ScrollContainer:
	return _bench_scroll

func head_of(section: String) -> Control:
	return _goods_head if section == HudProductionVocab.SECTION_GOODS else _bench_head

func bar_slot() -> Control:
	return _bar_slot

func is_open(section: String) -> bool:
	return _effective_goods() if section == HudProductionVocab.SECTION_GOODS else _effective_bench()

func single_mode() -> bool:
	return _single

## What the bench body may use before it scrolls, for a view that sizes to it.
func content_ceiling() -> float:
	if _bench_room > 0.0:
		return _bench_room
	return maxf(max_height - HudStyle.card_stylebox().get_minimum_size().y, 0.0) * HudProductionVocab.GOODS_BODY_MAX_SHARE

## The bench section's heading: a factory for the page's mark (invalid for none, so a refresh can draw it again) and
## its name. Rebuilt in place.
func set_bench_heading(icon_factory: Callable, text: String) -> void:
	if _bench_head == null:
		return
	_bench_heading_text = text
	_bench_heading_icon = icon_factory
	_fill_head(_bench_head, HudProductionVocab.SECTION_BENCH, icon_factory, text)

func _fill_head(shell: Control, section: String, icon_factory: Callable, text: String) -> void:
	for child in shell.get_children():
		shell.remove_child(child)
		child.queue_free()
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	var caret := ProductionWidgets.label(
		HudProductionVocab.ROW_CARET_OPEN if is_open(section) else HudProductionVocab.ROW_CARET_CLOSED,
		HudProductionVocab.SECTION_CARET_FONT_SIZE, HudStyle.INK)
	caret.custom_minimum_size = Vector2(HudProductionVocab.SECTION_CARET_WIDTH, 0.0)
	caret.mouse_filter = Control.MOUSE_FILTER_PASS
	caret.set_meta(HudProductionVocab.SECTION_CARET_META, section)
	row.add_child(caret)
	var icon: Control = icon_factory.call() if icon_factory.is_valid() else null
	if icon != null:
		icon.mouse_filter = Control.MOUSE_FILTER_PASS
		row.add_child(icon)
	var words := ProductionWidgets.label(text, HudProductionVocab.TITLE_FONT_SIZE, HudStyle.INK)
	words.clip_text = true
	words.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	words.custom_minimum_size = Vector2.ZERO
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.mouse_filter = Control.MOUSE_FILTER_PASS
	words.set_meta(HudProductionVocab.SECTION_TITLE_META, section)
	row.add_child(words)
	var shown := ProductionWidgets.hover_row(row, func() -> void: _toggle(section))
	shown.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	shell.add_child(shown)

# ---- open and closed ----------------------------------------------------------------------------------

func _effective_goods() -> bool:
	return goods_open and not (_single and bench_open)

func _effective_bench() -> bool:
	return bench_open

func _toggle(section: String) -> void:
	var opening := not is_open(section)
	if section == HudProductionVocab.SECTION_GOODS:
		goods_open = opening
		if opening and _single:
			bench_open = false
	else:
		bench_open = opening
		if opening and _single:
			goods_open = false
	_refresh_heads()
	refit()

## Open the bench (a good was picked, a page was asked for): closing goods when the room can hold only one.
func open_bench() -> void:
	if bench_open and _effective_bench():
		return
	bench_open = true
	if _single:
		goods_open = false
	_refresh_heads()
	refit()

func _refresh_heads() -> void:
	_fill_head(_goods_head, HudProductionVocab.SECTION_GOODS, Callable(), HudProductionVocab.GOODS_HEAD_TEXT)
	if _bench_heading_text != "":
		_fill_head(_bench_head, HudProductionVocab.SECTION_BENCH, _bench_heading_icon, _bench_heading_text)

# ---- placement and fit ----------------------------------------------------------------------------------

## The content changed height: fit again a frame from now.
func refit() -> void:
	_schedule_fit()

## Place the menu in `rect` (in its parent's coordinate space) and re-fit it.
func set_rect(rect: Rect2) -> void:
	_rect = rect
	position = rect.position
	target_width = rect.size.x
	max_width = rect.size.x
	max_height = rect.size.y
	min_height = 0.0
	_apply_width(rect.size.x)
	_schedule_fit()

func _schedule_fit() -> void:
	if _fit_pending or not is_inside_tree():
		return
	_fit_pending = true
	await get_tree().process_frame
	_fit_pending = false
	if _column == null or _rect.size.x <= 0.0:
		return
	_fit()

func _fit() -> void:
	var chrome := HudStyle.card_stylebox().get_minimum_size()
	var separation := float(HudProductionVocab.MENU_SEPARATION)
	var bar_h := maxf(_bar_slot.get_combined_minimum_size().y, _bar_slot_content_height())
	_bar_slot.custom_minimum_size.y = bar_h
	var heads_h := _goods_head.get_combined_minimum_size().y + _bench_head.get_combined_minimum_size().y
	# Five children in the column, so four gaps, whichever bodies show.
	var fixed := chrome.y + bar_h + heads_h + separation * 4.0
	var room_h := minf(_rect.size.y, _height_ceiling())
	var between := maxf(room_h - fixed, 0.0)
	var min_body := float(HudProductionVocab.BENCH_BODY_MIN_ROWS) * (
		HudProductionVocab.ORDER_ROW_HEIGHT + float(HudProductionVocab.ORDER_LIST_SEPARATION))
	var was_single := _single
	_single = between < 2.0 * min_body
	if _single != was_single:
		_refresh_heads()
	var goods_natural := _goods_body.get_combined_minimum_size().y
	var bench_natural := _bench_body.get_combined_minimum_size().y
	var show_goods := _effective_goods()
	var show_bench := _effective_bench()
	var goods_h := 0.0
	var bench_h := 0.0
	if show_goods and show_bench:
		goods_h = minf(goods_natural, between * HudProductionVocab.GOODS_BODY_MAX_SHARE)
		bench_h = minf(bench_natural, between - goods_h)
		_bench_room = between - goods_h
	elif show_goods:
		goods_h = minf(goods_natural, between)
	elif show_bench:
		bench_h = minf(bench_natural, between)
		_bench_room = between
	_size_body(_goods_scroll, show_goods, goods_h, goods_natural)
	_size_body(_bench_scroll, show_bench, bench_h, bench_natural)
	# A closed body leaves its heading's gap out too.
	var gaps := 4.0 - (0.0 if show_goods else 1.0) - (0.0 if show_bench else 1.0)
	var total := chrome.y + bar_h + heads_h + goods_h + bench_h + separation * gaps
	_apply_height(minf(total, room_h))
	position = _rect.position

func _size_body(scroll: ScrollContainer, shown: bool, height: float, natural: float) -> void:
	scroll.visible = shown
	scroll.custom_minimum_size.y = height
	scroll.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	if natural > height + 0.5:
		scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	else:
		scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.scroll_vertical = 0

func _bar_slot_content_height() -> float:
	var height := 0.0
	for child in _bar_slot.get_children():
		height = maxf(height, (child as Control).get_combined_minimum_size().y)
	return height
