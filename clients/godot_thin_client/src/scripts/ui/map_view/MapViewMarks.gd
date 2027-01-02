class_name MapViewMarks
extends Node2D

## **What the map view writes over the land**: ward names, a broken red outline on one in danger,
## squares for other peoples and a ring on what is selected. A child of `MapView` with its own canvas
## items; `MapView._draw` calls `sync()` last.

const NAME_SIZE := 20
const NAME_SHADOW := Color(0.0, 0.0, 0.0, 0.85)
const NAME_SHADOW_PX := 6
const NAME_GAP := 4.0
const OUTLINE_INSET := 1.0
const OUTLINE_WIDTH := 2.5
const DASHES_PER_EDGE := 3
const DASH_SHARE := 0.62
const LEAST_MARK := 5.0
const MARK_SHARE := 0.55
const RING_SHARE := 1.15
const RING_WIDTH := 2.0
const RING_SEGMENTS := 40

var _view: MapView = null
var _model: MapModel = null
## `{words, hex, box}` each name drawn, and `{words, hex}` each one that found no room.
var _names: Array[Dictionary] = []
var _crowded: Array[Dictionary] = []


func setup(view: MapView, model: MapModel) -> void:
	_view = view
	_model = model
	name = "MapViewMarks"
	visible = false


func sync() -> void:
	visible = _view.map_view_open()
	if visible:
		queue_redraw()


func names() -> Array[Dictionary]:
	return _names


## The names with no room, which show while their hex is pointed at.
func crowded() -> Array[Dictionary]:
	return _crowded


func _draw() -> void:
	var camera := _view.map_camera()
	var radius := _view.last_hex_radius
	var reach := maxf(radius * MARK_SHARE, LEAST_MARK)
	var font := LookStyle.strong_font()
	var taken: Array[Rect2] = []
	for mark: Dictionary in _model.marks:
		var hex: Vector2i = mark["hex"]
		if not camera.known.holds(hex.x, hex.y):
			continue
		var at := camera.centre(hex)
		var half := Vector2(reach, reach) * 0.5
		match int(mark["kind"]):
			MapModel.Mark.OTHER:
				draw_rect(Rect2(at - half - Vector2.ONE, half * 2.0 + Vector2.ONE * 2.0), MapMarkShapes.EDGE)
				draw_rect(Rect2(at - half, half * 2.0), LookStyle.QUIET)
			MapModel.Mark.DANGER:
				_broken_hex(at, maxf(radius - OUTLINE_INSET, reach))
				draw_colored_polygon(MapMarkShapes.diamond(at, reach * 0.8), LookStyle.DANGER)
				half = Vector2.ONE * maxf(radius - OUTLINE_INSET, reach)
			_:
				draw_circle(at, reach * 0.5 + 1.0, MapMarkShapes.EDGE)
				draw_circle(at, reach * 0.5, LookStyle.INK)
		taken.append(Rect2(at - half, half * 2.0))
	var selected := _model.selected_hex()
	if camera.known.holds(selected.x, selected.y):
		MapMarkShapes.ring(self, camera.centre(selected), maxf(radius * RING_SHARE, reach), RING_WIDTH, RING_SEGMENTS)
	_place_names(taken, maxf(radius, reach), font)
	for name_row: Dictionary in _names:
		_write(font, name_row["box"], name_row["words"])
	_write_pointed(font, maxf(radius, reach))


## Greedy: the last marks drawn are named first (danger, your wards, then other peoples), each under
## its mark or over it, and no name over a mark or another name.
func _place_names(taken: Array[Rect2], clear_of: float, font: Font) -> void:
	_names.clear()
	_crowded.clear()
	var camera := _view.map_camera()
	for index in range(_model.marks.size() - 1, -1, -1):
		var mark: Dictionary = _model.marks[index]
		var words := String(mark["name"])
		var hex: Vector2i = mark["hex"]
		if words == "" or not camera.known.holds(hex.x, hex.y):
			continue
		var placed := false
		for below: bool in [true, false]:
			var box := _name_box(font, words, camera.centre(hex), clear_of, below)
			if not taken.any(func(other: Rect2) -> bool: return other.intersects(box)):
				taken.append(box)
				_names.append({"words": words, "hex": hex, "box": box})
				placed = true
				break
		if not placed:
			_crowded.append({"words": words, "hex": hex})


func _name_box(font: Font, words: String, at: Vector2, clear_of: float, below: bool) -> Rect2:
	var wide := font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1.0, NAME_SIZE).x
	var tall := font.get_height(NAME_SIZE)
	var top := at.y + clear_of + NAME_GAP if below else at.y - clear_of - NAME_GAP - tall
	return Rect2(at.x - wide * 0.5, top, wide, tall)


func _write(font: Font, box: Rect2, words: String) -> void:
	var at := box.position + Vector2(0.0, font.get_ascent(NAME_SIZE))
	draw_string_outline(font, at, words, HORIZONTAL_ALIGNMENT_LEFT, -1.0, NAME_SIZE, NAME_SHADOW_PX, NAME_SHADOW)
	draw_string(font, at, words, HORIZONTAL_ALIGNMENT_LEFT, -1.0, NAME_SIZE, LookStyle.INK)


## The crowded-out names of the hex pointed at, stacked under it on top of everything.
func _write_pointed(font: Font, clear_of: float) -> void:
	var pointed := _view.hovered_tile()
	var under := 0
	for row: Dictionary in _crowded:
		if row["hex"] != pointed:
			continue
		var box := _name_box(font, row["words"], _view.map_camera().centre(pointed), clear_of, true)
		box.position.y += box.size.y * under
		draw_rect(box.grow(NAME_GAP), LookStyle.BROWN)
		_write(font, box, row["words"])
		under += 1


func _broken_hex(at: Vector2, radius: float) -> void:
	var corners := PackedVector2Array()
	for corner in MapModel.CORNERS + 1:
		var angle := deg_to_rad(60.0 * float(corner) - 30.0)
		corners.append(at + Vector2(cos(angle), sin(angle)) * radius)
	for edge in MapModel.CORNERS:
		for dash in DASHES_PER_EDGE:
			var from := float(dash) / DASHES_PER_EDGE
			draw_line(corners[edge].lerp(corners[edge + 1], from),
				corners[edge].lerp(corners[edge + 1], from + DASH_SHARE / DASHES_PER_EDGE),
				LookStyle.DANGER, OUTLINE_WIDTH, true)
