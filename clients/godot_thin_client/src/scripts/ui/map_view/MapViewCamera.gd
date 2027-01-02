class_name MapViewCamera
extends RefCounted

## **The map view's own camera**: the same map zoomed out to all the known land, fitted in the room
## beside the list's place. One copy of the world, cut where `KnownLand` cuts it, and no clamps. The
## player's zoom and pan are never written, so closing gives back the view they had.

## A press on a hex of the view.
signal hex_picked(hex: Vector2i)
signal close_asked

## A small known land is not blown up past this hex radius.
const MAX_HEX_RADIUS := 48.0

var known: KnownLand = KnownLand.new()
## The room to fit into, in canvas units; without one it is the whole viewport.
var area: Callable = Callable()
var _view: MapView = null
var _open := false
var _saved_origin := Vector2.ZERO
var _saved_slack: Array[Vector2] = []
var _saved_viewport := Vector2.ZERO
## The point at the middle of what the player saw, in hex radii from the map's origin: the place kept
## through a resize.
var _saved_anchor := Vector2.ZERO
func _init(view: MapView) -> void:
	_view = view


func is_open() -> bool:
	return _open


## The known land was read again. An empty reading keeps the last, as the view has to show something.
func take_land(land: KnownLand) -> void:
	if not land.is_empty():
		known = land


func open(land: KnownLand) -> void:
	known = land
	if _open or land.is_empty():
		return
	_view.settle_layout()
	_saved_origin = _view.last_origin
	_saved_slack = [_view._pan_slack_low, _view._pan_slack_high]
	_saved_viewport = _view._get_adjusted_viewport_size()
	_saved_anchor = (_view._view_clear().get_center() - _view.last_origin) / _view.last_hex_radius
	_open = true


func close() -> void:
	_open = false


## Put the player's view back. Called once the HUD stands again as it did, which the origin is measured from.
func restore() -> void:
	_view._update_layout_metrics()
	var viewport := _view._get_adjusted_viewport_size()
	if viewport == _saved_viewport:
		_view.pan_offset = _saved_origin - _view.last_base_origin
		_view._pan_slack_low = _saved_slack[0]
		_view._pan_slack_high = _saved_slack[1]
	else:
		# The map's own window-resize hold, which waits for the layout to stop moving.
		_view._resize_anchor = _saved_anchor
		_view._resize_pick_seen = false
		_view._resize_frames = MapView.GLIDE_SETTLE_FRAMES
	_view.settle_layout()


## Seat the map's radius and origin so the known box stands in the middle of the room.
func apply_metrics() -> void:
	var room := _view._clear_local(area.call() if area.is_valid() else Rect2())
	var unit := known.unit_size()
	var radius := minf(MAX_HEX_RADIUS, minf(room.size.x / unit.x, room.size.y / unit.y))
	_view.last_hex_radius = maxf(radius, 1.0)
	var top_left := room.get_center() - unit * _view.last_hex_radius * 0.5
	var first := _view._hex_center(known.cut, known.row_min, _view.last_hex_radius, Vector2.ZERO)
	var origin := top_left + known.unit_center(known.cut, known.row_min) * _view.last_hex_radius - first
	_view.last_base_origin = origin
	_view.last_origin = origin
	_view.last_map_size = unit * _view.last_hex_radius


## The logical columns drawn: `[first, past the last]`, and the rows.
func columns() -> Vector2i:
	return Vector2i(known.cut, known.cut + known.span)


func rows() -> Vector2i:
	return Vector2i(known.row_min, known.row_max + 1)


## The logical column `col` is drawn at.
func logical(col: int) -> int:
	return known.cut + known.shifted(col)


func centre(hex: Vector2i) -> Vector2:
	return _view._hex_center(logical(hex.x), hex.y, _view.last_hex_radius, _view.last_origin)


## `hex`, the one under `point`, if the view draws it there: one copy of the known land and nothing round it.
func drawn_hex(point: Vector2, hex: Vector2i) -> Vector2i:
	if known.holds(hex.x, hex.y) and point.distance_to(centre(hex)) <= _view.last_hex_radius:
		return hex
	return Vector2i(-1, -1)


## The box of the known land as drawn, in the map's px.
func land_rect() -> Rect2:
	var unit := known.unit_size() * _view.last_hex_radius
	var at := centre(Vector2i(known.cut, known.row_min)) \
		- known.unit_center(known.cut, known.row_min) * _view.last_hex_radius
	return Rect2(at, unit)


## The pointer's inputs while the view is up (the keys are `MapView`'s). Nothing pans; zooming in ends it.
func handle_input(event: InputEvent) -> bool:
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if not button.pressed:
			return true
		if button.button_index == MOUSE_BUTTON_WHEEL_UP:
			close_asked.emit()
		elif button.button_index == MOUSE_BUTTON_LEFT:
			var hex := _view._point_to_offset(_view.canvas_to_local(button.position))
			if hex.x >= 0:
				hex_picked.emit(hex)
		return true
	if event is InputEventMagnifyGesture:
		if (event as InputEventMagnifyGesture).factor > 1.0:
			close_asked.emit()
		return true
	if event is InputEventPanGesture:
		return true
	return false
