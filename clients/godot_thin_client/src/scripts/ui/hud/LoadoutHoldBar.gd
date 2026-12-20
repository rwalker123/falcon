extends Control
class_name LoadoutHoldBar

## **THE TAKE BAR** — the home band's holding of one kit (or one material) on the outfitting card of a
## band split off a parent, drawn as a thin track: the LIGHT part is what the splinter takes, the DARK
## part is what the home band keeps.
##
## It draws numbers it is handed: the controller owns every ceiling and hands over `taken`, `total` and
## `max_take` (the furthest a `+` could go). Its tooltip is the controller's sentence, set by the caller.
##
## **IT DRAGS LIKE A SLIDER** when `max_take` is not `NOT_DRAGGABLE`: a left press sets the take to
## `round(x / width * total)`, clamped to `[0, max(max_take, the count the drag began at)]` (the
## controller's own `_clamp_press` rule), and motion keeps setting it. Motion only REDRAWS and says
## `take_previewed`; the RELEASE says `take_committed` once, and only if the value moved off where the
## drag began. A plain click is a press and a release at one point. Wheel events are left alone so the
## card still scrolls. A re-render that rebuilds the bar mid-drag just ends the drag.

## The value the bar is previewing while dragged (`take_previewed`).
signal take_previewed(value: int)
## The value a drag or click ended on, only when it differs from the count it began at.
signal take_committed(value: int)


## Sentinel `max_take`: the bar is not draggable.
const NOT_DRAGGABLE := -1

var _taken: float = 0.0
var _total: float = 0.0
var _taken_color: Color = Color()
var _keeps_color: Color = Color()
var _max_take: int = NOT_DRAGGABLE
var _dragging := false
var _drag_start: int = 0

func configure(taken: float, total: float, taken_color: Color,
		keeps_color: Color, max_take: int = NOT_DRAGGABLE) -> void:
	_taken = taken
	_total = total
	_taken_color = taken_color
	_keeps_color = keeps_color
	_max_take = max_take
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if draggable() \
		else Control.CURSOR_ARROW
	custom_minimum_size = Vector2(0.0, HudLoadoutVocab.HOLD_HANDLE_HEIGHT)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	# PASS, not IGNORE: a tooltip needs the control to see the pointer, and a wheel turn must still
	# reach the scroll region behind it.
	mouse_filter = Control.MOUSE_FILTER_PASS
	queue_redraw()

## The taken share of the track, clamped to [0, 1].
func taken_fraction() -> float:
	return clampf(_taken / _total, 0.0, 1.0) if _total > 0.0 else 0.0

func draggable() -> bool:
	return _max_take != NOT_DRAGGABLE and _total > 0.0

## The whole kits / units a pointer at local `x` stands for, clamped to what a `+` could reach (or
## where the drag began, if that is already further).
func value_at(x: float) -> int:
	if size.x <= 0.0:
		return _drag_start
	var raw := roundi(x / size.x * _total)
	return clampi(raw, 0, maxi(_max_take, _drag_start))

## Where the drag handle is drawn, in local space; an empty Rect2 when the bar is not draggable. It
## sits centred on the end of the taken fill, clamped so the knob stays wholly inside the control.
func handle_rect() -> Rect2:
	if not draggable():
		return Rect2()
	var width := HudLoadoutVocab.HOLD_HANDLE_WIDTH
	var height := HudLoadoutVocab.HOLD_HANDLE_HEIGHT
	var x := clampf(size.x * taken_fraction() - width * 0.5, 0.0, maxf(size.x - width, 0.0))
	return Rect2(x, (size.y - height) * 0.5, width, height)

func has_handle() -> bool:
	return draggable()

func _gui_input(event: InputEvent) -> void:
	if not draggable():
		return
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index != MOUSE_BUTTON_LEFT:
			return
		accept_event()
		if button.pressed:
			_dragging = true
			_drag_start = roundi(_taken)
			_preview(value_at(button.position.x))
		elif _dragging:
			_dragging = false
			var value := value_at(button.position.x)
			if value != _drag_start:
				_preview(value)
				take_committed.emit(value)
			else:
				_preview(_drag_start)
	elif event is InputEventMouseMotion and _dragging:
		accept_event()
		_preview(value_at((event as InputEventMouseMotion).position.x))

func _preview(value: int) -> void:
	_taken = float(value)
	queue_redraw()
	take_previewed.emit(value)

func _draw() -> void:
	var track_height := HudLoadoutVocab.HOLD_BAR_HEIGHT
	var top := (size.y - track_height) * 0.5
	var track := Rect2(0.0, top, size.x, track_height)
	draw_style_box(_box(_keeps_color, true, true), track)
	var taken_width := size.x * taken_fraction()
	if taken_width > 0.0:
		var keeps_nothing := taken_fraction() >= 1.0
		draw_style_box(_box(_taken_color, true, keeps_nothing),
			Rect2(0.0, top, taken_width, track_height))
	if has_handle():
		var knob := StyleBoxFlat.new()
		knob.bg_color = _taken_color
		knob.border_color = HudStyle.PANEL_SOLID
		knob.set_border_width_all(HudLoadoutVocab.HOLD_HANDLE_OUTLINE)
		knob.set_corner_radius_all(HudLoadoutVocab.HOLD_HANDLE_RADIUS)
		draw_style_box(knob, handle_rect())

func _box(color: Color, round_left: bool, round_right: bool) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = color
	if round_left:
		box.corner_radius_top_left = HudLoadoutVocab.HOLD_BAR_RADIUS
		box.corner_radius_bottom_left = HudLoadoutVocab.HOLD_BAR_RADIUS
	if round_right:
		box.corner_radius_top_right = HudLoadoutVocab.HOLD_BAR_RADIUS
		box.corner_radius_bottom_right = HudLoadoutVocab.HOLD_BAR_RADIUS
	return box
