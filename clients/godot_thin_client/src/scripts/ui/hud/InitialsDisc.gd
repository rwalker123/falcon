class_name InitialsDisc
extends Control

## **A LEADER'S PORTRAIT CHIP** for the order of battle: a disc holding the leader's initials, its colour
## a pure function of the name (a hash to a hue), so the same leader reads the same wherever they appear.
## **A PAINTED WAR-LEADER PORTRAIT replaces the disc** when the texture loads: one of
## `HudArmyVocab.PORTRAIT_COUNT` faces picked by `portrait_index` -- an FNV-1a hash of the name's UTF-8 bytes
## mod the count, so the same name wears the same face every run (Godot's `String.hash()` is not a
## documented-stable contract, so it is not used for this). The disc is the fallback when the name is empty
## or the texture does not load. Pressing it emits `pressed`.

signal pressed

## Hash-to-hue: the hue wheel is cut into this many steps so neighbouring names stay distinguishable.
const HUE_STEPS := 360
const DISC_SATURATION := 0.45
const DISC_VALUE := 0.55
const RIM_WIDTH := 1.0
const DISC_POINTS := 40
const FONT_RATIO := 0.4
const PORTRAIT_FRAME_WIDTH := 1.0
## A dashed ring is this many dashes (each as long as its gap), each cut into this many arc points.
const DASH_COUNT := 10
const DASH_ARC_POINTS := 6

## A leaderless disc is a DASHED ring (the order-of-battle box and header) rather than a plain filled disc.
var _dashed_when_empty: bool = false
var _leader: String = ""
var _initials: String = "?"
var _portrait: Texture2D = null

static func make(leader_name: String, side: float, dashed_when_empty: bool = false) -> InitialsDisc:
	var disc := InitialsDisc.new()
	disc._dashed_when_empty = dashed_when_empty
	disc._leader = leader_name
	disc._initials = ArmyTree.initials(leader_name)
	disc._portrait = portrait_for(leader_name)
	disc.custom_minimum_size = Vector2(side, side)
	disc.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	disc.mouse_filter = Control.MOUSE_FILTER_STOP
	disc.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	disc.tooltip_text = leader_name if leader_name.strip_edges() != "" else HudArmyVocab.NO_LEADER_TEXT
	return disc

## The war-leader face slot: the civil portrait's one name-to-face hash (`LeaderPortrait.name_slot`) over
## this set's `PORTRAIT_COUNT`. Pure and stable across runs.
static func portrait_index(leader_name: String) -> int:
	return LeaderPortrait.name_slot(leader_name, HudArmyVocab.PORTRAIT_COUNT)

static func portrait_path(leader_name: String) -> String:
	return HudArmyVocab.PORTRAIT_PATH_FORMAT % (portrait_index(leader_name) + 1)

## The leader's portrait texture, or null (no name, or the file does not load).
static func portrait_for(leader_name: String) -> Texture2D:
	if leader_name.strip_edges() == "":
		return null
	var path := portrait_path(leader_name)
	if not ResourceLoader.exists(path):
		return null
	return load(path) as Texture2D

func has_portrait() -> bool:
	return _portrait != null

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
	if _portrait != null:
		var box := Rect2(centre - Vector2(side, side) * 0.5, Vector2(side, side))
		draw_texture_rect(_portrait, box, false)
		draw_rect(box.grow(-PORTRAIT_FRAME_WIDTH * 0.5), HudStyle.LINE, false, PORTRAIT_FRAME_WIDTH)
		return
	var radius := side * 0.5 - RIM_WIDTH
	if _leader.strip_edges() == "":
		# No leader: an empty disc, not the initials of an empty name.
		if _dashed_when_empty:
			var step := TAU / float(DASH_COUNT * 2)
			for dash in range(DASH_COUNT):
				draw_arc(centre, radius, step * float(dash * 2), step * float(dash * 2 + 1), DASH_ARC_POINTS,
					HudStyle.INK_FAINT, RIM_WIDTH, true)
			return
		draw_circle(centre, radius, HudStyle.LINE_SOFT)
		draw_arc(centre, radius, 0.0, TAU, DISC_POINTS, HudStyle.INK_FAINT, RIM_WIDTH, true)
		return
	draw_circle(centre, radius, colour_for(_leader))
	draw_arc(centre, radius, 0.0, TAU, DISC_POINTS, HudStyle.INK_DIM, RIM_WIDTH, true)
	var font := ThemeDB.fallback_font
	var font_size := maxi(int(side * FONT_RATIO), 1)
	var text_size := font.get_string_size(_initials, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size)
	var baseline := centre.y + (font.get_ascent(font_size) - font.get_descent(font_size)) * 0.5
	draw_string(font, Vector2(centre.x - text_size.x * 0.5, baseline), _initials,
		HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, HudStyle.INK)
