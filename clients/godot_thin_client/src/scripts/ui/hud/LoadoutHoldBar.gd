extends Control
class_name LoadoutHoldBar

## **THE TAKE BAR** — the home band's holding of one kit (or one material) on the outfitting card of a
## band split off a parent, drawn as a thin track: the LIGHT part is what the splinter takes, the DARK
## part is what the home band keeps, and an optional NOTCH standing out of the track marks how many the
## home band would itself put to work (`parent_work_kit_wants`).
##
## It draws numbers it is handed and decides nothing: the controller owns every ceiling and hands over
## `taken` and `total`. The notch is informational, never a warning — it is drawn in a cool ink, not
## amber. Its tooltip is the controller's sentence, set by the caller.


## Sentinel: no notch.
const NO_NOTCH := -1.0

var _taken: float = 0.0
var _total: float = 0.0
var _notch_at: float = NO_NOTCH
var _taken_color: Color = Color()
var _keeps_color: Color = Color()
var _notch_color: Color = Color()

## `notch_at` is the want's position as a fraction of the track (`NO_NOTCH` for none).
func configure(taken: float, total: float, notch_at: float, taken_color: Color,
		keeps_color: Color, notch_color: Color) -> void:
	_taken = taken
	_total = total
	_notch_at = notch_at
	_taken_color = taken_color
	_keeps_color = keeps_color
	_notch_color = notch_color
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
