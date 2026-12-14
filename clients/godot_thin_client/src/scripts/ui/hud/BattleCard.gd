extends AutoSizingPanel
class_name BattleCard

## **THE SHARED CHROME OF THE BATTLES CARDS** (`BattlePanel`, `OrderOfBattlePanel`): a free-floating card
## with a title row and a close button over ONE scrolling body, fitted to its content against the
## HUD's floating room. Both are the free-floating case of `.claude/rules/client/panel-framework.md`
## (`AutoSizingPanel`, measured against the room, never a dock card), so this base owns the whole
## fit and a subclass only fills `body()` and says where on the room's top edge it sits.
##
## A subclass calls `configure` from its own `_ready` (after `super()`), then `render(payload)` fills
## the body and calls `fit()`. Nothing here knows what a battle is.

## The ✕ was pressed (or `dismiss` was called by the controller's own close path).
signal closed

var _card: PanelContainer = null
var _column: VBoxContainer = null
var _header: HBoxContainer = null
var _title_label: Label = null
var _scroll: ScrollContainer = null
var _body: VBoxContainer = null
var _fit_pending: bool = false
## Where along the room's free width the card sits: 0 hugs the left edge, 1 the right.
var _placement_x: float = 0.0
## A sibling card this one sits BELOW instead of over (the order of battle under an open battle panel):
## the two share one room and must never cover each other.
var stack_below: Control = null
## `Hud.floating_room`: the HUD's rect pulled off every reserved dock AND every overlay (the event bar).
## `room_bounds` is the gap between the two docks and knows nothing of an overlay, so the card's room is
## the INTERSECTION of the two: between the docks, and below the event bar.
var overlay_room: Control = null
## A STAGE surface sits centred in the stage's region, vertically as well as across; a card stacked under a sibling
## (the order of battle) keeps its top-aligned placement.
## The width the card is built at; `refit` lowers `target_width` under it when the stage is narrower.
var _nominal_width := 0.0
var centre_vertically: bool = false

func _bounds_rect() -> Rect2:
	var between_docks := super._bounds_rect()
	if overlay_room != null and is_instance_valid(overlay_room):
		return between_docks.intersection(overlay_room.get_global_rect())
	return between_docks

## The shared card chrome with an OPAQUE ground: these cards float over the map, and the translucent
## `PANEL` fill lets whatever is under them show through the text.
static func _opaque_stylebox() -> StyleBoxFlat:
	var sb := HudStyle.card_stylebox()
	sb.bg_color = HudStyle.PANEL_SOLID
	return sb

func configure(node_name: String, title_text: String, width: float, placement_x: float) -> void:
	name = node_name
	mouse_filter = Control.MOUSE_FILTER_STOP
	_nominal_width = width
	target_width = width
	min_height = HudBattleVocab.CARD_MIN_HEIGHT
	bottom_margin = HudBattleVocab.CARD_MARGIN
	centred_in_room = true
	_placement_x = placement_x
	visible = false

	_card = PanelContainer.new()
	_card.name = node_name + "Card"
	_card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	_card.add_theme_stylebox_override("panel", _opaque_stylebox())
	add_child(_card)

	_column = VBoxContainer.new()
	_column.add_theme_constant_override("separation", 0)
	_card.add_child(_column)

	_header = HBoxContainer.new()
	_header.name = node_name + "Header"
	_header.add_theme_constant_override("separation", HudBattleVocab.CARD_HEADER_SEPARATION)
	_column.add_child(_header)

	_title_label = Label.new()
	_title_label.text = title_text
	_title_label.add_theme_font_size_override("font_size", HudBattleVocab.CARD_TITLE_FONT_SIZE)
	_title_label.add_theme_color_override("font_color", HudStyle.INK)
	_header.add_child(_title_label)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_header.add_child(spacer)

	var close := Button.new()
	close.name = "Close"
	close.text = HudBattleVocab.CLOSE_GLYPH
	close.tooltip_text = HudBattleVocab.CLOSE_TOOLTIP
	close.focus_mode = Control.FOCUS_NONE
	HudStyle.apply_button(close, "ghost")
	close.pressed.connect(func() -> void: closed.emit())
	_header.add_child(close)

	var rule := Panel.new()
	rule.custom_minimum_size = Vector2(0.0, HudBattleVocab.CARD_RULE_THICKNESS)
	rule.add_theme_stylebox_override("panel", HudStyle.hairline_stylebox())
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.add_child(rule)

	_scroll = ScrollContainer.new()
	_scroll.name = node_name + "Scroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_column.add_child(_scroll)

	var pad := MarginContainer.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		pad.add_theme_constant_override(side, HudBattleVocab.CARD_BODY_PADDING)
	_scroll.add_child(pad)

	_body = VBoxContainer.new()
	_body.name = node_name + "Body"
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", HudBattleVocab.CARD_SECTION_SEPARATION)
	pad.add_child(_body)

## The container a subclass fills, emptied for a rebuild.
func fresh_body() -> VBoxContainer:
	HudWidgets.clear_children(_body)
	return _body

func set_title(text: String) -> void:
	if _title_label != null:
		_title_label.text = text

func is_open() -> bool:
	return visible

## The `PanelContainer` that draws the card: a real Container, so its combined minimum is the honest
## measure of whether the card is holding its content.
func card() -> PanelContainer:
	return _card

func dismiss() -> void:
	visible = false
	if _scroll != null:
		_scroll.scroll_vertical = 0

## Show and fit. VISIBLE BEFORE THE FIT: a container early-returns its layout on a hidden subtree, so a
## card kept hidden until measured would measure the unwrapped lower bound forever.
func present() -> void:
	visible = true
	if not has_fitted_width():
		fit_width(0.0, 0.0)
	refit()

## Re-fit to content and re-place; coalesced across one frame because the content's height is a
## function of the card's width and a same-frame measurement reports the previous content's wrapping.
func refit() -> void:
	if not visible or _fit_pending or _body == null:
		return
	_fit_pending = true
	await get_tree().process_frame
	_fit_pending = false
	if not visible or _body == null:
		return
	var room := available_room(HudBattleVocab.CARD_MARGIN)
	var chrome := HudStyle.card_stylebox().get_minimum_size()
	var pad_extra := Vector2(HudBattleVocab.CARD_BODY_PADDING * 2.0, HudBattleVocab.CARD_BODY_PADDING * 2.0)
	# Never wider than the stage: the nominal width yields to a narrower room.
	target_width = minf(_nominal_width, room.size.x)
	max_width = room.size.x
	fit_width(_body.get_combined_minimum_size().x + pad_extra.x,
		chrome.x + _scroll.get_v_scroll_bar().get_combined_minimum_size().x)
	# The top first: a card stacked under a sibling has only the room BELOW it, and its body scrolls
	# inside that rather than running off the window.
	var top := room.position.y
	if stack_below != null and is_instance_valid(stack_below) and stack_below.visible:
		top = maxf(top, stack_below.position.y + stack_below.size.y + HudBattleVocab.CARD_MARGIN)
	max_height = maxf(room.end.y - top, 0.0)
	var header_height := _header.get_combined_minimum_size().y + HudBattleVocab.CARD_RULE_THICKNESS
	fit_to_content(_body.get_combined_minimum_size().y + pad_extra.y + header_height, chrome.y, _scroll)
	var y := top
	if centre_vertically:
		y = top + maxf(room.end.y - top - size.y, 0.0) * 0.5
	position = Vector2(
		room.position.x + maxf(room.size.x - size.x, 0.0) * _placement_x,
		y)
