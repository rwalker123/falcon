class_name InitialsDisc
extends Control

## **A LEADER'S PORTRAIT CHIP** for the order of battle: a disc holding the leader's initials, its colour
## a pure function of the name (a hash to a hue), so the same leader reads the same wherever they appear.
## The client draws no per-leader art (`LeaderPortrait` is the faction's silhouette), so this is the
## portrait until art keyed by name exists. Pressing it emits `pressed`.

signal pressed

## Hash-to-hue: the hue wheel is cut into this many steps so neighbouring names stay distinguishable.
const HUE_STEPS := 360
const DISC_SATURATION := 0.45
const DISC_VALUE := 0.55
const RIM_WIDTH := 1.0
const DISC_POINTS := 40
const FONT_RATIO := 0.4

var _leader: String = ""
var _initials: String = "?"

static func make(leader_name: String, side: float) -> InitialsDisc:
	var disc := InitialsDisc.new()
	disc._leader = leader_name
	disc._initials = ArmyTree.initials(leader_name)
	disc.custom_minimum_size = Vector2(side, side)
	disc.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	disc.mouse_filter = Control.MOUSE_FILTER_STOP
	disc.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	disc.tooltip_text = leader_name
	return disc

static func colour_for(leader_name: String) -> Color:
	var hue := float(absi(leader_name.hash()) % HUE_STEPS) / float(HUE_STEPS)
	return Color.from_hsv(hue, DISC_SATURATION, DISC_VALUE)

func initials_text() -> String:
	return _initials

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		pressed.emit()

func _draw() -> void:
	var side := minf(size.x, size.y)
	var centre := Vector2(size.x, size.y) * 0.5
	var radius := side * 0.5 - RIM_WIDTH
	draw_circle(centre, radius, colour_for(_leader))
	draw_arc(centre, radius, 0.0, TAU, DISC_POINTS, HudStyle.INK_DIM, RIM_WIDTH, true)
	var font := ThemeDB.fallback_font
	var font_size := maxi(int(side * FONT_RATIO), 1)
	var text_size := font.get_string_size(_initials, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size)
	var baseline := centre.y + (font.get_ascent(font_size) - font.get_descent(font_size)) * 0.5
	draw_string(font, Vector2(centre.x - text_size.x * 0.5, baseline), _initials,
		HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, HudStyle.INK)
