class_name WarnHexMark
extends Control

## **A SMALL HEX DRAWN WITH A PLACE-STATE LOOK** (issue #844): the Peoples row's marks and the tile card's
## name mark. The same `WarnOffPlaces.LOOKS` table the map's places view reads, so a swatch and the hex it explains cannot differ.
## `edge_polyline` is shared with the map pass: one dashed spelling for both.

## The mark's box, and how far its corners sit inside it.
const MARK_SIZE := Vector2(16.0, 18.0)
## The one size every mark wears on a card (Shared sites, the ask card, the answers), big enough to read beside 14 px text.
const CARD_MARK_SIZE := Vector2(20.0, 23.0)
const EDGE_WIDTH := 1.4
const THICK_EDGE_WIDTH := 2.4
const INSET := 1.5
## A pointy-topped hex's corner angles start 30 degrees off the x axis.
const FIRST_CORNER_DEGREES := 30.0
const CORNER_STEP_DEGREES := 60.0
const CORNER_COUNT := 6
## Dash and gap lengths, in line widths.
const DASH_LENGTHS := 3.0
const DASH_GAPS := 2.0

var _fill := Color(0.0, 0.0, 0.0, 0.0)
var _edge := Color.WHITE
var _edge_kind := WarnOffPlaces.EDGE_PEOPLE
var _state := ""
var _fill_kind := WarnOffPlaces.FILL_NONE


## A mark in `state`'s look for the people `them` (the player is `us`).
static func for_state(state: String, us: int, them: int, box: Vector2 = MARK_SIZE) -> WarnHexMark:
	var mark := WarnHexMark.new()
	mark._state = state
	mark._fill_kind = String(WarnOffPlaces.look_of(state)["fill"])
	mark._fill = WarnOffPlaces.fill_color(state, us, them)
	mark._edge = WarnOffPlaces.edge_color(state, us, them)
	mark._edge_kind = String(WarnOffPlaces.look_of(state)["edge"])
	mark.custom_minimum_size = box
	mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return mark


## A bare outline in a people's colour.
static func outline_of(people: int, box: Vector2 = MARK_SIZE) -> WarnHexMark:
	var mark := WarnHexMark.new()
	mark._edge = WarnOffPlaces.people_color(people)
	mark.custom_minimum_size = box
	mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return mark


## The place state this mark stands for, `""` on a bare people's outline.
func state() -> String:
	return _state


func fill_kind() -> String:
	return _fill_kind


func edge_kind() -> String:
	return _edge_kind


func edge_color() -> Color:
	return _edge


func fill_color() -> Color:
	return _fill


func _draw() -> void:
	var centre := size * 0.5
	var radius := minf(size.x * 0.5 / cos(deg_to_rad(FIRST_CORNER_DEGREES)), size.y * 0.5) - INSET
	var points := hex_corners(centre, radius)
	if _fill.a > 0.0:
		draw_colored_polygon(points, _fill)
	var width := THICK_EDGE_WIDTH if _edge_kind == WarnOffPlaces.EDGE_THICK else EDGE_WIDTH
	edge_polyline(self, points, _edge, width, _edge_kind)


static func hex_corners(centre: Vector2, radius: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	for i in CORNER_COUNT:
		var angle := deg_to_rad(CORNER_STEP_DEGREES * float(i) + FIRST_CORNER_DEGREES)
		points.append(centre + Vector2(cos(angle), sin(angle)) * radius)
	return points


## Draw the closed outline `points` on `item`: solid, or dashed by walking its length.
static func edge_polyline(item: CanvasItem, points: PackedVector2Array, color: Color, width: float, kind: String) -> void:
	var closed := points.duplicate()
	closed.append(points[0])
	if kind != WarnOffPlaces.EDGE_DASHED:
		item.draw_polyline(closed, color, width)
		return
	var dash := width * DASH_LENGTHS
	var gap := width * DASH_GAPS
	var segments := PackedVector2Array()
	var pen := 0.0
	var drawing := true
	for i in range(closed.size() - 1):
		var from := closed[i]
		var to := closed[i + 1]
		var length := from.distance_to(to)
		var direction := (to - from) / length
		var at := 0.0
		while at < length:
			var run := minf((dash if drawing else gap) - pen, length - at)
			if drawing:
				segments.append(from + direction * at)
				segments.append(from + direction * (at + run))
			at += run
			pen += run
			if pen >= (dash if drawing else gap) - 0.001:
				drawing = not drawing
				pen = 0.0
	if not segments.is_empty():
		item.draw_multiline(segments, color, width)
