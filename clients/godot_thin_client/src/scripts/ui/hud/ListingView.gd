class_name ListingView
extends Control

## **A big view that is a list**: All wards and All events. It stands where the big views stand, draws a
## heading with `✕`, turns pages by its pager, the wheel or the page keys, and is redrawn whole from its
## model. An extender draws in `_draw_body` and says how many pages it made.

signal closed
signal paged(page: int)

const KeyboardArbiter := preload("res://src/scripts/KeyboardArbiter.gd")
const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")

var _content: Control = null
var _fit: Dictionary = {}
var _page := 0
var _pages := 1
var _modal_menu_open := false


func _init() -> void:
	theme = LookStyle.theme()
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_force_pass_scroll_events = false
	visible = false


func place(rect: Rect2, fit: Dictionary) -> void:
	var same := rect == get_rect() and fit == _fit and _content != null
	position = rect.position
	size = rect.size
	_fit = fit
	if not same:
		redraw()


func page() -> int:
	return _page


func pages() -> int:
	return _pages


func turn(direction: int) -> void:
	var next := clampi(_page + direction, 0, _pages - 1)
	if next != _page:
		paged.emit(next)


func set_modal_menu_open(open: bool) -> void:
	_modal_menu_open = open


func redraw() -> void:
	if _content != null:
		# A press that caused the redraw is still being delivered to a node in here.
		_content.visible = false
		remove_child(_content)
		_content.queue_free()
		_content = null
	if _fit.is_empty() or size.x <= 0.0:
		return
	_content = Control.new()
	_content.name = "Content"
	_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_content)
	_draw_body(_content)


## The drawn parts, for a caller looking for one.
func content() -> Control:
	return _content


func _draw_body(_into: Control) -> void:
	pass


## The column the view draws in: inside the pads, and clear of the fade at its right.
func body() -> Rect2:
	var pad := float(_fit[ScreenLayout.FIT_PAD])
	var column := float(_fit[ScreenLayout.FIT_COLUMN])
	var width := column * 2.0 + float(_fit[ScreenLayout.FIT_GAP]) if bool(_fit[ScreenLayout.FIT_TWO]) else column
	var top := J.PAD_TOP
	return Rect2(pad, top, width, size.y - top - J.PAD_FOOT)


## The heading, the quiet words beside it and `✕`. Answers where the heading's words end.
func draw_heading(into: Control, title_words: String, quiet_words: String) -> float:
	var area := body()
	var title := LookStyle.heading(title_words)
	title.name = "Heading"
	title.add_theme_font_size_override("font_size", J.HEADING_FONT)
	title.position = area.position
	into.add_child(title)
	var end := area.position.x + title.get_combined_minimum_size().x + J.ROW_GAP * 2
	if quiet_words != "":
		var quiet := LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET, quiet_words)
		quiet.name = "Quiet"
		quiet.position = Vector2(end, area.position.y + J.HEADING_FONT * 0.45)
		into.add_child(quiet)
		end += quiet.get_combined_minimum_size().x + J.ROW_GAP * 2
	var close := LookStyle.close_button(func() -> void: closed.emit())
	close.name = "Close"
	close.focus_mode = Control.FOCUS_NONE
	close.position = Vector2(area.end.x - LookStyle.CLOSE_HIT.x, area.position.y)
	into.add_child(close)
	return end


## `‹ 2 of 5 ›` at `at`, nothing for one page.
func draw_pager(into: Control, at: Vector2) -> void:
	if _pages < 2:
		return
	var previous := LookStyle.link(LookStyle.PREV_GLYPH, turn.bind(-1), LookStyle.SIDE_SIZE)
	var next := LookStyle.link(LookStyle.NEXT_GLYPH, turn.bind(1), LookStyle.SIDE_SIZE)
	previous.name = "PagePrev"
	next.name = "PageNext"
	for button: Button in [previous, next]:
		button.custom_minimum_size = Vector2.ONE * LookStyle.HIT_HEIGHT
		button.focus_mode = Control.FOCUS_NONE
	previous.disabled = _page == 0
	next.disabled = _page == _pages - 1
	var pager := FormParts.pager(previous, _page, _pages, next)
	pager.add_theme_constant_override("separation", J.ROW_GAP * 2)
	pager.position = at
	into.add_child(pager)


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or _pages < 2:
		return
	var direction := KeyboardArbiter.page_direction(event)
	var owner := KeyboardArbiter.owner_for(get_viewport(), _modal_menu_open)
	if direction == 0 or not KeyboardArbiter.allows(owner, KeyboardArbiter.CLASS_PAGE):
		return
	turn(direction)
	get_viewport().set_input_as_handled()


func _gui_input(event: InputEvent) -> void:
	var press := event as InputEventMouseButton
	if press != null and press.pressed and press.button_index in [MOUSE_BUTTON_WHEEL_UP,
			MOUSE_BUTTON_WHEEL_DOWN]:
		turn(1 if press.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1)
		accept_event()
