class_name ProductionPanel
extends AutoSizingPanel

## **ONE OF THE OVERLAY'S TWO SCROLLING PANELS** — the goods rail and the detail panel. A free-floating
## card, so it is an `AutoSizingPanel` (`panel-framework.md` → "the free-floating helper"): the layout
## hands it a rect, it takes that rect's width and fits its height to its content up to that rect's
## height, scrolling past it. **It has no height or scroll logic of its own** — only the call into the
## base class's `fit_to_content`, a frame after the body was rebuilt (a content height measured in the
## frame its body changed reports the PREVIOUS content's wrapping).
##
## **A RE-RENDER MAY NOT COST THE PLAYER HIS PLACE.** The content is mounted once and re-renders itself in
## place, so a player scrolled down the rail is not thrown back to the top once a turn.

## True: the panel is always its rect's full height (the rail). False: it fits its content (the detail).
var fills_room: bool = false

var _card: PanelContainer = null
var _scroll: ScrollContainer = null
var _body: VBoxContainer = null
var _rect: Rect2 = Rect2()
var _fit_pending: bool = false

func _init(panel_name: String = "ProductionPanel", fills: bool = false) -> void:
	name = panel_name
	fills_room = fills

func _ready() -> void:
	super()
	# The panel eats its own clicks and only its own: a press on it must never also select the hex
	# behind it, and a press one pixel outside must still reach the map.
	mouse_filter = Control.MOUSE_FILTER_STOP
	bottom_margin = 0.0
	_card = PanelContainer.new()
	_card.name = "%sCard" % name
	_card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	_card.add_theme_stylebox_override("panel", HudStyle.card_stylebox())
	add_child(_card)
	_scroll = ScrollContainer.new()
	_scroll.name = "%sScroll" % name
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_card.add_child(_scroll)
	# The scroll bar is drawn over the right edge of what it scrolls, so the body keeps a gutter of its own
	# for it: a stepper, a ✕ or a picker frame must never run under the bar.
	var gutter := MarginContainer.new()
	gutter.name = "%sGutter" % name
	gutter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gutter.add_theme_constant_override("margin_right", HudProductionVocab.SCROLL_GUTTER)
	_scroll.add_child(gutter)
	_body = VBoxContainer.new()
	_body.name = "%sBody" % name
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", HudProductionVocab.SECTION_SEPARATION)
	gutter.add_child(_body)

## The body container the owner fills.
func body() -> VBoxContainer:
	return _body

func scroll() -> ScrollContainer:
	return _scroll

## Mount `content` as the body's one child, once. The content re-renders itself in place, so the panel
## never rebuilds it and the scroll offset survives every snapshot.
func mount(content: Control) -> void:
	_body.add_child(content)

## The content changed height: fit again a frame from now.
func refit() -> void:
	_schedule_fit()

## Place the panel in `rect` (in its parent's coordinate space) and re-fit it.
func set_rect(rect: Rect2) -> void:
	_rect = rect
	position = rect.position
	target_width = rect.size.x
	max_width = rect.size.x
	max_height = rect.size.y
	min_height = rect.size.y if fills_room else minf(HudProductionVocab.DETAIL_MIN_HEIGHT, rect.size.y)
	_apply_width(rect.size.x)
	_schedule_fit()

## The tallest this panel can be now, its card's chrome taken off: what its content may use before it scrolls.
func content_ceiling() -> float:
	return minf(max_height, _height_ceiling()) - HudStyle.card_stylebox().get_minimum_size().y

func _schedule_fit() -> void:
	if _fit_pending or not is_inside_tree():
		return
	_fit_pending = true
	await get_tree().process_frame
	_fit_pending = false
	if _body == null or _rect.size.x <= 0.0:
		return
	var chrome := HudStyle.card_stylebox().get_minimum_size()
	fit_to_content(_body.get_combined_minimum_size().y, chrome.y, _scroll)
	position = _rect.position
