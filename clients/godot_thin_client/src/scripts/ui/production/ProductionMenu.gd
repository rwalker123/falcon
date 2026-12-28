class_name ProductionMenu
extends AutoSizingPanel

## **THE ONE PRODUCTION MENU** — the bar (scope, totals, close) across the top, and under it TWO COLUMNS: **Goods on
## hand** on the left and the **bench** on the right, one card centred in the room (`ProductionLayout`). A free-floating card, so it is
## an `AutoSizingPanel` (`panel-framework.md` → "the free-floating helper"), but its height is the taller of two
## scrolling columns, which the base class's single-scroll fit cannot express, so `_fit` sizes the columns itself and
## sets the card's height once.
##
## **THE COLUMNS.** Each is a heading line over its own scrolling body, and each body gets the full height between the
## bar and the card's foot. The goods column has a fixed width (`ProductionLayout.goods_width`), a hairline divides it
## from the bench, and the bench takes the rest of the menu: when the room narrows it is the bench that shrinks. The
## card is as tall as the taller column's natural height, at most the room; goods' natural height is that of its
## TALLEST tab (`ProductionRail`), so switching tabs never resizes the card.
##
## **GOODS CAN FOLD.** Its heading's caret folds the column to a slim strip holding just the caret, and the menu is
## that much narrower (the bench keeps its width). The bench heading has no caret: the bench is always open.
##
## **THE FOLD IS REMEMBERED FOR THE SESSION** — static, so it survives the menu closing and a change of village.
##
## **A TIGHT ROOM SHOWS ONE COLUMN** (`ProductionLayout.one_column`): the bench beside the folded goods strip, and
## the caret swaps in the goods column at the menu's full width, in the bench's place. That swap is its own flag and
## never writes the remembered fold.

## The player turned the fold: the width of the menu changed, so the controller lays out and renders again.
signal fold_toggled

## Goods starts open; this is the player's last choice (`reset_memory` for a harness).
static var goods_open: bool = true

static func reset_memory() -> void:
	goods_open = true
	ProductionRail.reset_memory()
	ProductionMakeListView.reset_memory()
	ProductionGoodView.reset_memory()

var _card: PanelContainer = null
var _column: VBoxContainer = null
var _bar_slot: Control = null
var _split: HBoxContainer = null
var _goods_col: VBoxContainer = null
var _bench_col: VBoxContainer = null
var _goods_head: Control = null
var _bench_head: Control = null
var _tabs_slot: MarginContainer = null
var _goods_scroll: ScrollContainer = null
var _bench_scroll: ScrollContainer = null
## What stands above and below the bench scroll and never scrolls; hidden while it holds nothing visible.
var _header_slot: MarginContainer = null
var _footer_slot: MarginContainer = null
var _goods_body: VBoxContainer = null
var _bench_body: VBoxContainer = null
var _rect: Rect2 = Rect2()
var _fit_pending: bool = false
## Whether the goods column is drawn open, as of the last `sync_goods`.
var _shown: bool = true
## The room holds one column at a time, and whether the goods column is the one it holds.
var _one_column: bool = false
var _goods_page: bool = false
var _rule: ColorRect = null
var _bench_heading_icon: Callable = Callable()
var _bench_heading_text: String = ""

func _init(panel_name: String = "ProductionMenu") -> void:
	name = panel_name

func _ready() -> void:
	super()
	# The menu eats its own clicks and only its own: a press on it must never also select the hex behind it.
	mouse_filter = Control.MOUSE_FILTER_STOP
	bottom_margin = 0.0
	_shown = goods_open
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
	_split = HBoxContainer.new()
	_split.name = "ProductionColumns"
	_split.add_theme_constant_override("separation", HudProductionVocab.GOODS_RULE_GAP)
	_column.add_child(_split)

	_goods_col = _column_box("ProductionGoodsColumn")
	_goods_col.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_split.add_child(_goods_col)
	_goods_head = _head_shell(HudProductionVocab.SECTION_GOODS)
	_goods_col.add_child(_goods_head)
	_tabs_slot = MarginContainer.new()
	_tabs_slot.name = "ProductionGoodsTabsSlot"
	_goods_col.add_child(_tabs_slot)
	_goods_scroll = _scroll("ProductionGoodsScroll")
	_goods_body = _body_in(_goods_scroll, "ProductionGoodsBody")
	_goods_col.add_child(_goods_scroll)

	_rule = ColorRect.new()
	_rule.name = "ProductionColumnRule"
	_rule.color = Color(HudStyle.LINE, HudProductionVocab.GOODS_RULE_ALPHA)
	_rule.custom_minimum_size.x = HudProductionVocab.GOODS_RULE_WIDTH
	_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_split.add_child(_rule)

	_bench_col = _column_box("ProductionBenchColumn")
	_bench_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_split.add_child(_bench_col)
	_bench_head = _head_shell(HudProductionVocab.SECTION_BENCH)
	_bench_col.add_child(_bench_head)
	_header_slot = _fixed_slot("ProductionBenchHeaderSlot")
	_bench_col.add_child(_header_slot)
	_bench_scroll = _scroll("ProductionBenchScroll")
	_bench_body = _body_in(_bench_scroll, "ProductionBenchBody")
	_bench_col.add_child(_bench_scroll)
	_footer_slot = _fixed_slot("ProductionBenchFooterSlot")
	_bench_col.add_child(_footer_slot)
	_fill_goods_head()
	_apply_goods_shown()

func _column_box(box_name: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = box_name
	box.add_theme_constant_override("separation", HudProductionVocab.MENU_SEPARATION)
	box.size_flags_vertical = Control.SIZE_FILL
	return box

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

## A part of the bench column that stands still, kept off the scroll bar's gutter so it lines up with the body.
func _fixed_slot(slot_name: String) -> MarginContainer:
	var slot := MarginContainer.new()
	slot.name = slot_name
	slot.add_theme_constant_override("margin_right", HudProductionVocab.SCROLL_GUTTER)
	slot.visible = false
	return slot

func mount_bench_header(content: Control) -> void:
	_header_slot.add_child(content)

func mount_bench_footer(content: Control) -> void:
	_footer_slot.add_child(content)

## A slot shows with what it holds; returns the height it takes of the column, its gap included.
func _slot_height(slot: MarginContainer) -> float:
	slot.visible = slot.get_children().any(func(child: Control) -> bool: return child.visible)
	return slot.get_combined_minimum_size().y + float(HudProductionVocab.MENU_SEPARATION) if slot.visible else 0.0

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

## The goods tabs stand between the heading and the scrolling tiles, so they stay put while the tiles scroll.
func mount_goods_tabs(content: Control) -> void:
	_tabs_slot.add_child(content)

func mount_bench(content: Control) -> void:
	_bench_body.add_child(content)

func bench_body() -> VBoxContainer:
	return _bench_body

func bench_scroll() -> ScrollContainer:
	return _bench_scroll

func goods_scroll() -> ScrollContainer:
	return _goods_scroll

func goods_column() -> Control:
	return _goods_col

func bench_column() -> Control:
	return _bench_col

func tabs_slot() -> Control:
	return _tabs_slot

## The scroll the bench view (and its drag-and-drop edge scrolling) lives in.
func scroll() -> ScrollContainer:
	return _bench_scroll

func head_of(section: String) -> Control:
	return _goods_head if section == HudProductionVocab.SECTION_GOODS else _bench_head

func bar_slot() -> Control:
	return _bar_slot

## Whether the goods column is drawn open.
func goods_shown() -> bool:
	return _shown

## The bench column's heading: a factory for the page's mark (invalid for none, so a refresh can draw it again) and
## its name. Rebuilt in place.
func set_bench_heading(icon_factory: Callable, text: String) -> void:
	if _bench_head == null:
		return
	_bench_heading_text = text
	_bench_heading_icon = icon_factory
	_fill_bench_head()

func _clear(shell: Control) -> void:
	for child in shell.get_children():
		shell.remove_child(child)
		child.queue_free()

## A heading's row: its parts centred on the line, so the two headings' words stand level.
func _head_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.alignment = BoxContainer.ALIGNMENT_BEGIN
	return row

func _title(text: String, section: String) -> Label:
	var words := ProductionWidgets.label(text, HudProductionVocab.TITLE_FONT_SIZE, HudStyle.INK)
	words.clip_text = true
	words.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	words.custom_minimum_size = Vector2.ZERO
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.size_flags_vertical = Control.SIZE_FILL
	words.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	words.mouse_filter = Control.MOUSE_FILTER_PASS
	words.set_meta(HudProductionVocab.SECTION_TITLE_META, section)
	return words

func _fill_bench_head() -> void:
	_clear(_bench_head)
	var row := _head_row()
	var icon: Control = _bench_heading_icon.call() if _bench_heading_icon.is_valid() else null
	if icon != null:
		icon.mouse_filter = Control.MOUSE_FILTER_PASS
		icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(icon)
	row.add_child(_title(_bench_heading_text, HudProductionVocab.SECTION_BENCH))
	_bench_head.add_child(row)

## The goods heading: the caret and the name, or just the caret (the name on its hover) when folded. The whole of it
## is the press target.
func _fill_goods_head() -> void:
	_clear(_goods_head)
	var row := _head_row()
	var caret := ProductionWidgets.label(
		HudProductionVocab.ROW_CARET_OPEN if _shown else HudProductionVocab.ROW_CARET_CLOSED,
		HudProductionVocab.SECTION_CARET_FONT_SIZE, HudStyle.INK)
	caret.custom_minimum_size = Vector2(HudProductionVocab.SECTION_CARET_WIDTH, 0.0)
	caret.size_flags_vertical = Control.SIZE_FILL
	caret.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	caret.mouse_filter = Control.MOUSE_FILTER_PASS
	caret.set_meta(HudProductionVocab.SECTION_CARET_META, HudProductionVocab.SECTION_GOODS)
	row.add_child(caret)
	if _shown:
		row.add_child(_title(HudProductionVocab.GOODS_HEAD_TEXT, HudProductionVocab.SECTION_GOODS))
	var shown := ProductionWidgets.hover_row(row, toggle_goods)
	shown.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if not _shown:
		shown.tooltip_text = HudProductionVocab.GOODS_HEAD_TEXT
	_goods_head.add_child(shown)

# ---- fold ---------------------------------------------------------------------------------------------

## The player pressed the goods heading.
func toggle_goods() -> void:
	if _one_column:
		_goods_page = not _goods_page
	else:
		goods_open = not goods_open
	sync_goods()
	fold_toggled.emit()

func set_one_column(one: bool) -> void:
	_one_column = one
	if not one:
		_goods_page = false

func one_column() -> bool:
	return _one_column

## The tight room's goods view is up: the goods column stands in the bench's place.
func goods_page_open() -> bool:
	return _one_column and _goods_page

## Back to the bench from the goods view; the next `sync_goods` draws it.
func close_goods_page() -> void:
	_goods_page = false

## Whether the goods column stands open BESIDE the bench, which is what the bench's width is counted against.
func goods_beside_bench_open() -> bool:
	return goods_open and not _one_column

## Draw goods as the fold, or the tight room's view, says (a harness can reset the memory under a live menu).
func sync_goods() -> void:
	var shown := _goods_page if _one_column else goods_open
	if shown == _shown and goods_page_open() != _bench_col.visible:
		return
	_shown = shown
	_fill_goods_head()
	_apply_goods_shown()
	_schedule_fit()

func _apply_goods_shown() -> void:
	var page := goods_page_open()
	_bench_col.visible = not page
	_rule.visible = not page
	_goods_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL if page else Control.SIZE_SHRINK_BEGIN
	_goods_col.custom_minimum_size.x = 0.0 if page else ProductionLayout.goods_width(_shown)
	_tabs_slot.visible = _shown
	_goods_scroll.visible = _shown

## Scroll the bench to what `target_of` names once layout has settled, as `reveal_goods` does the goods.
func reveal_bench(target_of: Callable) -> void:
	for _frame in range(HudProductionVocab.REVEAL_FRAMES):
		await get_tree().process_frame
	var target: Control = target_of.call()
	if target != null and target.is_inside_tree():
		_bench_scroll.ensure_control_visible(target)

## Scroll the goods column to `target` once the fit and the layout it asks for have happened.
func reveal_goods(target: Control) -> void:
	for _frame in range(HudProductionVocab.REVEAL_FRAMES):
		await get_tree().process_frame
	if is_instance_valid(target) and target.is_inside_tree():
		_goods_scroll.ensure_control_visible(target)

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
	# The content's height alone: the slot's own minimum is this value from the last fit, and would never shrink.
	var bar_h := _bar_slot_content_height()
	_bar_slot.custom_minimum_size.y = bar_h
	var room_h := minf(_rect.size.y, _height_ceiling())
	# The bar and the columns are two children of the card's column, so one gap between them.
	var body_room := maxf(room_h - chrome.y - bar_h - separation, 0.0)
	# Both headings stand at one height (the taller one's), so their words sit level.
	_goods_head.custom_minimum_size.y = HudProductionVocab.SECTION_HEAD_HEIGHT
	_bench_head.custom_minimum_size.y = HudProductionVocab.SECTION_HEAD_HEIGHT
	var head_h := maxf(_goods_head.get_combined_minimum_size().y, _bench_head.get_combined_minimum_size().y)
	_goods_head.custom_minimum_size.y = head_h
	_bench_head.custom_minimum_size.y = head_h
	var goods_fixed := head_h
	var goods_natural := 0.0
	if _shown:
		# Head, tabs and scroll: two gaps.
		goods_fixed += _tabs_slot.get_combined_minimum_size().y + separation * 2.0
		goods_natural = _goods_body.get_combined_minimum_size().y
	var bench_fixed := 0.0
	var bench_natural := 0.0
	if _bench_col.visible:
		bench_fixed = head_h + separation + _slot_height(_header_slot) + _slot_height(_footer_slot)
		bench_natural = _bench_body.get_combined_minimum_size().y
	var column_h := minf(maxf(goods_fixed + goods_natural, bench_fixed + bench_natural), body_room)
	_split.custom_minimum_size.y = column_h
	_size_body(_goods_scroll, _shown, column_h - goods_fixed, goods_natural)
	_size_body(_bench_scroll, true, column_h - bench_fixed, bench_natural)
	_apply_height(chrome.y + bar_h + separation + column_h)
	position = _rect.position

func _size_body(scroll: ScrollContainer, shown: bool, height: float, natural: float) -> void:
	scroll.visible = shown
	scroll.custom_minimum_size.y = maxf(height, 0.0)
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
