class_name SearchGlyph
extends Control

## **THE MAGNIFYING GLASS AT THE RIGHT END OF A SEARCH FIELD** — drawn, not a font glyph (those render as blobs in
## the default font, as `MagnifierButton` found). It shows while the field is empty; once there is text the field's
## own clear button takes the same spot. It never takes the mouse, so a click on it lands in the field.

const BOX_SIZE := 16.0
const LENS_CENTER := Vector2(6.5, 6.5)
const LENS_RADIUS := 4.5
const LENS_SEGMENTS := 32
const LENS_WIDTH := 1.6
const HANDLE_FROM := Vector2(9.9, 9.9)
const HANDLE_TO := Vector2(14.0, 14.0)
const HANDLE_WIDTH := 2.0

var _field: LineEdit = null

## Put the glass on `field`, `HudStyle.BUTTON_PADDING_H` in from its right edge, as its text is from the left.
static func attach(field: LineEdit) -> SearchGlyph:
	var glyph := SearchGlyph.new()
	glyph._field = field
	glyph.name = "SearchGlyph"
	glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	glyph.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	glyph.offset_right = -float(HudStyle.BUTTON_PADDING_H)
	glyph.offset_left = glyph.offset_right - BOX_SIZE
	glyph.offset_top = -BOX_SIZE * 0.5
	glyph.offset_bottom = BOX_SIZE * 0.5
	field.add_child(glyph)
	# The field redraws on every change of its text, by a key or by code (`text_changed` is silent for the second).
	field.draw.connect(glyph.sync)
	glyph.sync()
	return glyph

func sync() -> void:
	visible = _field.text == ""

func _draw() -> void:
	draw_arc(LENS_CENTER, LENS_RADIUS, 0.0, TAU, LENS_SEGMENTS, HudStyle.INK_DIM, LENS_WIDTH, true)
	draw_line(HANDLE_FROM, HANDLE_TO, HudStyle.INK_DIM, HANDLE_WIDTH, true)
