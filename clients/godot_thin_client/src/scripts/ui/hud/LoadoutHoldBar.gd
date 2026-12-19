extends Control
class_name LoadoutHoldBar

## **THE TAKE BAR** — the home band's holding of one kit (or one material) on the outfitting card of a
## band split off a parent, drawn as a thin track: the LIGHT part is what the splinter takes, the DARK
## part is what the home band keeps, and an optional NOTCH standing out of the track marks how many the
## home band would itself put to work (`parent_work_kit_wants`).
##
## It draws numbers it is handed: the controller owns every ceiling and hands over `taken`, `total` and
## `max_take` (the furthest a `+` could go). The notch is informational, never a warning — it is drawn in
## a cool ink, not amber. Its tooltip is the controller's sentence, set by the caller.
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


## Sentinel: no notch.
const NO_NOTCH := -1.0
## Sentinel `max_take`: the bar is not draggable.
const NOT_DRAGGABLE := -1

var _taken: float = 0.0
var _total: float = 0.0
var _notch_at: float = NO_NOTCH
var _taken_color: Color = Color()
var _keeps_color: Color = Color()
var _notch_color: Color = Color()
var _max_take: int = NOT_DRAGGABLE
var _dragging := false
var _drag_start: int = 0

## `notch_at` is the want's position as a fraction of the track (`NO_NOTCH` for none).
func configure(taken: float, total: float, notch_at: float, taken_color: Color,
		keeps_color: Color, notch_color: Color, max_take: int = NOT_DRAGGABLE) -> void:
	_taken = taken
	_total = total
	_notch_at = notch_at
	_taken_color = taken_color
	_keeps_color = keeps_color
	_notch_color = notch_color
	_max_take = max_take
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if draggable() \
		else Control.CURSOR_ARROW
	custom_minimum_size = Vector2(0.0, HudLoadoutVocab.HOLD_NOTCH_HEIGHT)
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
	if _notch_at >= 0.0:
		var x := clampf(size.x * _notch_at, 0.0, size.x - HudLoadoutVocab.HOLD_NOTCH_WIDTH)
		draw_rect(Rect2(x, (size.y - HudLoadoutVocab.HOLD_NOTCH_HEIGHT) * 0.5,
			HudLoadoutVocab.HOLD_NOTCH_WIDTH, HudLoadoutVocab.HOLD_NOTCH_HEIGHT), _notch_color)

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
