extends Control
class_name ProseOverlay

## The Telling's PROSE CARD skeleton — the look the narrative fork established, shared by every
## surface that stops the game to SAY something: `NarrativeForkPanel` (a question with choices) and
## `OpeningCardPanel` (the world's opening lines, handing off to the outfitting card).
##
## **THESE ARE STAGE SURFACES** (`.claude/rules/client/panel-framework.md` -> "The stage"). The node is a
## zero-size plain `Control` the stage parents into a slot and measures with `room_bounds` (forwarded to the
## card); it places nothing itself, and it draws no full-screen scrim and catches no outside click -- the stage
## shows one surface at a time, so nothing is behind the card to dim or to dismiss through. `_card` (an
## AutoSizingPanel, per the project rule against bespoke height logic) is the card that grows to fit the prose,
## centred in the stage's region. A subclass fills `_body` in `_build_body` and answers its own `✕` in
## `_on_dismiss`; everything about geometry lives here.

const HudStyle := preload("res://src/scripts/ui/HudStyle.gd")

# ---- geometry / typography (named constants; no magic literals) ------------
const CARD_WIDTH := 660.0
const CARD_MIN_HEIGHT := 220.0
const CARD_MAX_HEIGHT := 720.0
# The clearance the card keeps from the stage region's edges — the `bottom_margin` AutoSizingPanel measures
# its available height against (the card is centred, so the same clearance holds at the top).
const CARD_ROOM_MARGIN := 16.0
# Breathing room below the last row, on top of the card stylebox's own margins — a card whose footer
# sits flush on its border reads rushed.
const CARD_EXTRA_PADDING := 12.0
const BODY_SEPARATION := 16
# The narration is prose at paragraph length, so it is set noticeably larger than UI copy and
# given real leading — cramped 14px body text is what makes a story beat read like a tooltip.
const NARRATION_FONT_SIZE := 19
const NARRATION_LINE_SPACING := 7
const NARRATION_MIN_HEIGHT := 76.0
## The node name the nested card carries — a subclass names its own, so a scene-tree dump says which
## of the prose cards is up.
const DEFAULT_CARD_NAME := "ProseCard"

var _card: AutoSizingPanel = null
var _body: VBoxContainer = null
var _scroll: ScrollContainer = null
## The stage's region, which the stage sets and the card fits and centres against.
var room_bounds: Control = null:
	set(value):
		room_bounds = value
		if _card != null:
			_card.room_bounds = value


func _ready() -> void:
	# Zero-size and click-through: the card is the only thing that takes the mouse.
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false

	_card = AutoSizingPanel.new()
	_card.name = _card_name()
	_card.target_width = CARD_WIDTH
	_card.min_height = CARD_MIN_HEIGHT
	_card.max_height = CARD_MAX_HEIGHT
	_card.bottom_margin = CARD_ROOM_MARGIN
	_card.centred_in_room = true
	_card.room_bounds = room_bounds
	add_child(_card)

	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.add_theme_stylebox_override("panel", HudStyle.card_stylebox())
	_card.add_child(panel)

	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(_scroll)

	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", BODY_SEPARATION)
	_scroll.add_child(_body)

# ---- public API ------------------------------------------------------------

func close() -> void:
	visible = false

func is_open() -> bool:
	return visible

# ---- subclass hooks --------------------------------------------------------

## The nested card's node name.
func _card_name() -> String:
	return DEFAULT_CARD_NAME

## Fill `body` top-to-bottom. Called on every `_render`, into an emptied body.
func _build_body(_body_box: VBoxContainer) -> void:
	pass

## The card's own `✕` (or the stage's Back, through the owner's closer).
func _on_dismiss() -> void:
	close()

# ---- rendering -------------------------------------------------------------

## Show the overlay and (re)build the card's content.
func _show_and_render() -> void:
	visible = true
	_render()

func _render() -> void:
	if _body == null:
		return
	for child in _body.get_children():
		child.queue_free()
		_body.remove_child(child)
	_build_body(_body)
	# The card grows to fit its prose (which varies a lot in length), so the fit needs a frame for
	# the wrapped narration label to report its real height.
	call_deferred("_fit_card")

## One paragraph of narration — the hero element: large, generous leading, wrapped, never truncated.
func _build_narration(text: String) -> Label:
	var narration := Label.new()
	narration.text = text
	narration.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	narration.custom_minimum_size = Vector2(0, NARRATION_MIN_HEIGHT)
	narration.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	narration.add_theme_font_size_override("font_size", NARRATION_FONT_SIZE)
	narration.add_theme_constant_override("line_spacing", NARRATION_LINE_SPACING)
	narration.add_theme_color_override("font_color", HudStyle.INK)
	return narration

## Grow the card to its content and centre it in the stage's region. AutoSizingPanel owns the height
## math (and turns the scroll on when the prose outruns the available space).
func _fit_card() -> void:
	if _card == null or _body == null:
		return
	var card_style := HudStyle.card_stylebox()
	# Never wider than the stage: the nominal width yields to a narrower room, and the text wraps to it.
	var room := _card.available_room(CARD_ROOM_MARGIN)
	_card.target_width = minf(CARD_WIDTH, room.size.x)
	_card.max_width = room.size.x
	_card.fit_width(0.0, 0.0)
	var chrome := card_style.content_margin_top + card_style.content_margin_bottom + CARD_EXTRA_PADDING
	_card.fit_to_content(_body.get_combined_minimum_size().y, chrome, _scroll)
	_place()

## The stage calls this when the room changes shape: re-fit, never re-render.
func refit() -> void:
	if visible:
		call_deferred("_fit_card")

func _place() -> void:
	if _card == null:
		return
	var room := _card.available_room(CARD_ROOM_MARGIN)
	_card.position = Vector2(
		room.position.x + maxf((room.size.x - _card.size.x) * 0.5, 0.0),
		room.position.y + maxf((room.size.y - _card.size.y) * 0.5, 0.0))
