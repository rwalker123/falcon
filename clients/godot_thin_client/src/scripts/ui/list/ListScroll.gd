class_name ListScroll
extends ScrollContainer

## **A page of the list that is taller than its room**: turned by the wheel or by dragging it, with no
## bar, and a fade at each cut edge that has more behind it.

## The drag, in canvas px, past which a press is a drag and no longer a press on what is under it.
const DRAG_THRESHOLD := 8.0
const FADE_HEIGHT := 48.0
## How close to an end counts as standing at it.
const END_SLACK := 0.5

var _press := Vector2.ZERO
var _press_offset := 0
var _pressed := false
var _dragging := false
var _fades: Fades = null


func _init() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_fades = Fades.new()
	_fades.scroll = self


func _ready() -> void:
	# An internal child: the page's own content stays the container's one child.
	add_child(_fades, false, Node.INTERNAL_MODE_BACK)
	var bar := get_v_scroll_bar()
	bar.changed.connect(_fades.queue_redraw)
	bar.value_changed.connect(func(_value: float) -> void: _fades.queue_redraw())
	sort_children.connect(_place_fades)


func _place_fades() -> void:
	fit_child_in_rect(_fades, Rect2(Vector2.ZERO, size))
	_fades.queue_redraw()


func more_above() -> bool:
	return get_v_scroll_bar().value > END_SLACK


func more_below() -> bool:
	var bar := get_v_scroll_bar()
	return bar.value + bar.page < bar.max_value - END_SLACK


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	var button := event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_LEFT:
		if button.pressed:
			_pressed = get_global_rect().has_point(button.position) and (more_above() or more_below())
			_press = button.position
			_press_offset = scroll_vertical
		else:
			if _dragging:
				propagate_notification(Control.NOTIFICATION_SCROLL_END)
			_pressed = false
			_dragging = false
		return
	var motion := event as InputEventMouseMotion
	if motion == null or not _pressed:
		return
	var moved := motion.position.y - _press.y
	if not _dragging and absf(moved) > DRAG_THRESHOLD:
		_dragging = true
		# What was pressed lets go of the press: a drag over a link does not follow it.
		propagate_notification(Control.NOTIFICATION_SCROLL_BEGIN)
	if _dragging:
		scroll_vertical = _press_offset - int(moved)


## The two fades, over the page.
class Fades:
	extends Control

	var scroll: ListScroll = null

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var tall := minf(FADE_HEIGHT, size.y)
		var solid := Color(LookStyle.BROWN, 1.0)
		var clear := Color(LookStyle.BROWN, 0.0)
		if scroll.more_below():
			_band(size.y - tall, size.y, clear, solid)
		if scroll.more_above():
			_band(0.0, tall, solid, clear)

	func _band(top: float, foot: float, top_ink: Color, foot_ink: Color) -> void:
		draw_polygon(PackedVector2Array([Vector2(0.0, top), Vector2(size.x, top), Vector2(size.x, foot),
			Vector2(0.0, foot)]), PackedColorArray([top_ink, top_ink, foot_ink, foot_ink]))
