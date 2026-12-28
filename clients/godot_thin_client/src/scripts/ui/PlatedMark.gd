class_name PlatedMark
extends RefCounted

## **THE ONE PLATED SIZE MARK** every soldier mark on the MAP is drawn with (the order of battle's `ArmySymbol`s draw theirs
## bare, `UnitSymbolRenderer.SPEC_PLATED`): a camp's home-guard row (a readiness-filled shield then the guard's size mark) and the
## size mark above a unit symbol (the mark alone). Both renderers call `draw_above`, so the two cannot drift apart.
##
## **IT READS AS PART OF THE ICON, NOT A LABEL FLOATING OVER IT**: a translucent dark fill (`FILL`, so terrain shows
## through), NO border, padding just big enough for the glyphs (`PAD_X` / `PAD_V`), rounded ends, and white text at full
## opacity. The band NAME pill keeps its own faction-coloured border and padding (`MapView`); this plate no longer borrows
## them. Its width hugs its contents: a `•••` plate is short and an `XXXXX` plate longer. The shield is a small fixed size,
## filled with the readiness colour and drawn without a rim.

## The plate's translucent dark fill (alpha `FILL.a` is what lets terrain through), and its padding round the glyphs.
const FILL := Color(0.05, 0.06, 0.08, 0.5)
const PAD_X := 2.0
const PAD_V := 1.0

## The shield's half-width and half-height in pixels, the gap between it and the mark, and its outline in half-extents about
## its centre (a flat top, straight sides and a point at the foot).
const SHIELD_HALF_WIDTH := 4.0
const SHIELD_HALF_HEIGHT := 5.0
const SHIELD_MARK_GAP := 3.0
const SHIELD_OUTLINE := [Vector2(-1.0, -1.0), Vector2(1.0, -1.0), Vector2(1.0, 0.15), Vector2(0.0, 1.15), Vector2(-1.0, 0.15)]
## Where the text baseline sits below the plate's centre, as a share of the measured text height (the name pill's own value).
const BASELINE_FACTOR := 0.32

## The plate's INKED rect (end caps and border included) with its bottom-centre at `anchor_bottom`. `shield` null means no
## shield. `Rect2()` when there is no font or no text.
static func plate_rect(anchor_bottom: Vector2, text: String, has_shield: bool) -> Rect2:
	var font: Font = ThemeDB.fallback_font
	if font == null or text == "":
		return Rect2()
	var text_size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, MapView.MARKER_BADGE_FONT_SIZE)
	var content_width := text_size.x + ((SHIELD_HALF_WIDTH * 2.0 + SHIELD_MARK_GAP) if has_shield else 0.0)
	var half_w := content_width * 0.5 + PAD_X
	var half_h := text_size.y * 0.5 + PAD_V
	return Rect2(anchor_bottom.x - half_w, anchor_bottom.y - half_h * 2.0, half_w * 2.0, half_h * 2.0)

## Draw the plate with its bottom-centre at `anchor_bottom`: the shield first (when `shield` is a Color) then `text`.
## Returns the inked rect.
static func draw_above(canvas: CanvasItem, anchor_bottom: Vector2, text: String, shield: Variant = null) -> Rect2:
	var rect := plate_rect(anchor_bottom, text, shield is Color)
	var font: Font = ThemeDB.fallback_font
	if rect.size == Vector2.ZERO or font == null:
		return rect
	var text_size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, MapView.MARKER_BADGE_FONT_SIZE)
	var center := rect.get_center()
	var body := StyleBoxFlat.new()
	body.bg_color = FILL
	body.set_corner_radius_all(ceili(rect.size.y * 0.5))
	body.anti_aliasing = true
	canvas.draw_style_box(body, rect)
	var content_width := text_size.x + ((SHIELD_HALF_WIDTH * 2.0 + SHIELD_MARK_GAP) if shield is Color else 0.0)
	var cursor := center.x - content_width * 0.5
	if shield is Color:
		draw_shield(canvas, Vector2(cursor + SHIELD_HALF_WIDTH, center.y), shield as Color)
		cursor += SHIELD_HALF_WIDTH * 2.0 + SHIELD_MARK_GAP
	canvas.draw_string(font, Vector2(cursor, center.y + text_size.y * BASELINE_FACTOR), text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, MapView.MARKER_BADGE_FONT_SIZE, MapView.MARKER_BADGE_FG)
	return rect

## The rimless readiness shield on its own (a camp's guard at far zoom, where a plate would be a smudge).
static func draw_shield(canvas: CanvasItem, center: Vector2, color: Color) -> Rect2:
	var points := PackedVector2Array()
	for corner in SHIELD_OUTLINE:
		points.append(center + Vector2((corner as Vector2).x * SHIELD_HALF_WIDTH, (corner as Vector2).y * SHIELD_HALF_HEIGHT))
	canvas.draw_colored_polygon(points, color)
	return Rect2(center - Vector2(SHIELD_HALF_WIDTH, SHIELD_HALF_HEIGHT), Vector2(SHIELD_HALF_WIDTH, SHIELD_HALF_HEIGHT) * 2.0)

## The one box every pill is drawn with; its colours and radius are set per call.
static var _pill_box: StyleBoxFlat = null

## A rounded pill filling `rect`, with an optional border inside its edge (`MapView._draw_pill_plate` calls this).
## ONE shape: the fill is see-through, so parts laid over each other would show as darker bars where they overlap, and a
## border drawn as a plate underneath would tint the whole fill.
static func fill_pill(canvas: CanvasItem, rect: Rect2, color: Color, border: Color, border_width: float) -> void:
	if _pill_box == null:
		_pill_box = StyleBoxFlat.new()
		_pill_box.anti_aliasing = true
	_pill_box.bg_color = color
	_pill_box.border_color = border
	_pill_box.set_border_width_all(ceili(border_width))
	_pill_box.set_corner_radius_all(ceili(rect.size.y * 0.5))
	canvas.draw_style_box(_pill_box, rect)
