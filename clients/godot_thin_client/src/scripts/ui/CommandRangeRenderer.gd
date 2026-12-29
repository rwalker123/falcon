class_name CommandRangeRenderer
extends RefCounted

## **A HEADQUARTERS' COMMAND RANGE ON THE MAP** (#956, `.claude/rules/client/map-markers.md`): hex outlines only.
## A solid rim bounds full help, a dashed rim where help ends, and an amber outline marks each of its own units
## outside full help; the hex a move is aimed at is filled pale. The hex sets are the `command_range` answer's.

const FILL_COLOR := Color(0.96, 0.92, 0.84, 0.10)
const RIM_COLOR := Color(0.96, 0.92, 0.84, 0.95)
const FAR_RIM_COLOR := Color(0.96, 0.92, 0.84, 0.65)
const AMBER_COLOR := Color(0.88, 0.65, 0.24, 1.0)
const TARGET_FILL := Color(1.0, 1.0, 1.0, 0.25)
const RIM_WIDTH := 3.0
const FAR_RIM_WIDTH := 2.0
const AMBER_WIDTH := 3.0
## A dash and its gap, as a share of one hex edge.
const DASH_SHARE := 0.3
## The amber outline sits just inside the hex edge.
const AMBER_INSET := 0.88

var _map: MapView = null
var _model: Dictionary = {}

func _init(map: MapView) -> void:
	_map = map

func reset() -> void:
	_model = {}

func set_model(model: Dictionary) -> void:
	_model = model

func model() -> Dictionary:
	return _model

func draw_range(radius: float, origin: Vector2) -> void:
	if _model.is_empty():
		return
	var full := {}
	for hex in _model.get("full", []):
		full[Vector2i(hex)] = true
	var reached := full.duplicate()
	for hex in _model.get("fading", []):
		reached[Vector2i(hex)] = true
	for hex in full:
		var points := _map._hex_points(_map._hex_center_wrapped(hex.x, hex.y, radius, origin), radius)
		_map.draw_colored_polygon(points, FILL_COLOR)
	_draw_rim(full, radius, origin, false)
	_draw_rim(reached, radius, origin, true)
	for hex in _model.get("amber", []):
		_map._outline_hex_at(_map._hex_center_wrapped(hex.x, hex.y, radius, origin), radius * AMBER_INSET,
			AMBER_COLOR, AMBER_WIDTH)
	if bool(_model.get("target", false)):
		var at: Vector2i = _model["hex"]
		var center := _map._hex_center_wrapped(at.x, at.y, radius, origin)
		_map.draw_colored_polygon(_map._hex_points(center, radius), TARGET_FILL)
		_map._outline_hex_at(center, radius, Color.WHITE, RIM_WIDTH)

## The edges of the set that face a hex outside it. The map's own top and bottom bound a range too.
func _draw_rim(inside: Dictionary, radius: float, origin: Vector2, dashed: bool) -> void:
	for hex in inside:
		var corners := _map._hex_points(_map._hex_center_wrapped(hex.x, hex.y, radius, origin), radius, true)
		var axial := _map._offset_to_axial(hex.x, hex.y)
		for edge in MapView.TEMPERATURE_EDGE_NEIGHBORS.size():
			var step: Vector2i = MapView.TEMPERATURE_EDGE_NEIGHBORS[edge]
			var neighbor: Vector2i = _map._axial_to_offset(axial.x + step.x, axial.y + step.y)
			if _map._wrap_horizontal and _map.grid_width > 0:
				neighbor.x = posmod(neighbor.x, _map.grid_width)
			if inside.has(neighbor):
				continue
			if dashed:
				_map.draw_dashed_line(corners[edge], corners[edge + 1], FAR_RIM_COLOR, FAR_RIM_WIDTH,
					radius * DASH_SHARE)
			else:
				_map.draw_line(corners[edge], corners[edge + 1], RIM_COLOR, RIM_WIDTH, true)
