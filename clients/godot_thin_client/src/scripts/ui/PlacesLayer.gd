class_name PlacesLayer
extends Node2D

## **THE PLACES VIEW** (issue #844): while the "Where they work" screen is showing, the whole map is shaded except the hexes
## that screen is about, so a player sees WHERE a people works without reading a coordinate.
##
## ⛔ **IT IS A CHILD OF `MapView` WITH ITS OWN CANVAS ITEMS, AND THAT IS THE POINT.** `MapView._draw` redraws every marker on
## the map and must never run every frame; the answer hexes glow, which does. So the shade and the marks are children, and
## only the marks' `_process` runs, and only while an `answer` place is on show. `MapView._draw` calls `sync()` as its last
## act, so a pan or a zoom refreshes the geometry, and the layer draws above every marker.
##
## **The shade is ONE quad** with `places_shade.gdshader`: it finds each fragment's hex with MapView's own odd-r arithmetic and
## reads a one-texel-per-hex mask, so there is no draw call per hex, no seam, and the wrap images are the same hexes read
## again. The marks (a fill and an edge per place hex, the thin outline on our worked hexes, the picked hex's white outline)
## are a few hundred polygons at most.
##
## It derives nothing: the view dictionary is `WarnPlacesController.view_now`'s answer.

const SQRT3 := 1.7320508
const SHADER := preload("res://assets/overlay/places_shade.gdshader")

# ---- the look ------------------------------------------------------------------------------------------------------
const SHADE_ALPHA := 0.68
const PICKED_COLOR := Color(1.0, 1.0, 1.0, 1.0)
## Hex shapes are drawn this share of the radius, so neighbours do not meet edge to edge.
const FILL_INSET := 0.97
const WORKED_INSET := 0.9
const PICKED_INSET := 0.94
const EDGE_WIDTH := 1.6
const THICK_EDGE_WIDTH := 3.0
const WORKED_WIDTH := 1.4
const PICKED_WIDTH := 3.6
## How far past the view the wrap images are drawn, in hex radii.
const VIEW_MARGIN_RADII := 2.0
## The glow of an `answer` hex: an outer ring whose alpha breathes.
const GLOW_RING_INSET := 1.1
const GLOW_WIDTH := 4.0
const GLOW_ALPHA_LOW := 0.25
const GLOW_ALPHA_HIGH := 0.75
const GLOW_RATE := 3.0
const LIT_TEXEL := 255
const UNLIT_TEXEL := 0

var _map = null
var _view: Dictionary = {"active": false}
var _shade: ColorRect = null
var _marks: Node2D = null
var _mask_image: Image = null
var _mask_texture: ImageTexture = null
var _mask_size := Vector2i.ZERO
## `{Vector2i hex: state}`, the highest-ranked state where several places share a hex.
var _state_at: Dictionary = {}
var _lit: Dictionary = {}
var _glows := false


func setup(map) -> void:
	_map = map
	name = "PlacesLayer"
	visible = false
	_shade = ColorRect.new()
	_shade.name = "PlacesShade"
	_shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shade.color = Color.WHITE
	var material := ShaderMaterial.new()
	material.shader = SHADER
	material.set_shader_parameter("shade_color", Color(0.0, 0.0, 0.0, SHADE_ALPHA))
	_shade.material = material
	add_child(_shade)
	_marks = PlacesMarks.new()
	_marks.name = "PlacesMarks"
	_marks.layer = self
	add_child(_marks)
	set_process(false)


func is_active() -> bool:
	return bool(_view.get("active", false))


func view() -> Dictionary:
	return _view


## The hex's state in this view, `""` when it is not a place hex.
func state_at(hex: Vector2i) -> String:
	return String(_state_at.get(hex, ""))


## Is the hex left unshaded?
func is_lit(hex: Vector2i) -> bool:
	return _lit.has(hex)


func shade_material() -> ShaderMaterial:
	return _shade.material as ShaderMaterial


## The outline of a hex we work: our people's colour, shaded as much as the hex under it is, so a dimmed hex has a dimmed edge.
func worked_color(hex: Vector2i) -> Color:
	var ours := WarnOffPlaces.people_color(int(_view.get("us", HudConst.PLAYER_FACTION_ID)))
	return ours if is_lit(hex) else ours.darkened(SHADE_ALPHA)


## The lines of our border that `hex` draws: its edges toward hexes we do not work. Lit or shaded, our touching hexes join.
func worked_runs(hex: Vector2i, centre: Vector2) -> Array[PackedVector2Array]:
	var worked: Array = _view.get("worked", [])
	var wrap_width: int = _map.grid_width if _map._wrap_horizontal else 0
	return HexRegionBorder.runs(centre, _map.last_hex_radius, 1.0 - WORKED_INSET, func(edge: int) -> float:
		return 1.0 - WORKED_INSET if worked.has(HexRegionBorder.neighbour(hex, edge, wrap_width)) else HexRegionBorder.NOT_IN_GROUP)


func glows() -> bool:
	return _glows


func set_view(view: Dictionary) -> void:
	_view = view
	visible = is_active()
	_state_at = {}
	_lit = {}
	_glows = false
	if is_active():
		for place in view.get("places", []):
			var hex := Vector2i(int(place["x"]), int(place["y"]))
			var state := String(place["state"])
			var held := String(_state_at.get(hex, ""))
			if held == "" or _rank(state) < _rank(held):
				_state_at[hex] = state
			_lit[hex] = true
			_glows = _glows or state == WarnOffPlaces.STATE_ANSWER
		for hex in view.get("lit", []):
			_lit[hex] = true
		_mask_size = Vector2i.ZERO
	set_process(_glows)
	sync()


func _rank(state: String) -> int:
	return WarnOffPlaces.LEGEND_ORDER.find(state)


## Called as the map's `_draw` ends: take the map's layout and ask the marks to follow it.
func sync() -> void:
	if not is_active() or _map == null or _map.grid_width <= 0 or _map.grid_height <= 0:
		return
	var size: Vector2 = _map._get_adjusted_viewport_size()
	_shade.position = Vector2.ZERO
	_shade.size = size
	_ensure_mask()
	var material := shade_material()
	material.set_shader_parameter("origin", _map.last_origin)
	material.set_shader_parameter("radius", _map.last_hex_radius)
	material.set_shader_parameter("grid_size", Vector2i(_map.grid_width, _map.grid_height))
	material.set_shader_parameter("wrap_horizontal", _map._wrap_horizontal)
	_marks.queue_redraw()


func _process(_delta: float) -> void:
	_marks.queue_redraw()


func _ensure_mask() -> void:
	var size := Vector2i(_map.grid_width, _map.grid_height)
	if size == _mask_size:
		return
	_mask_size = size
	_mask_image = Image.create(size.x, size.y, false, Image.FORMAT_R8)
	_mask_image.fill(Color8(UNLIT_TEXEL, 0, 0))
	for hex in _lit:
		var at: Vector2i = hex
		if at.x >= 0 and at.x < size.x and at.y >= 0 and at.y < size.y:
			_mask_image.set_pixel(at.x, at.y, Color8(LIT_TEXEL, 0, 0))
	_mask_texture = ImageTexture.create_from_image(_mask_image)
	shade_material().set_shader_parameter("lit_mask", _mask_texture)


## The centres of one hex in every wrap image the view shows.
func centres_of(hex: Vector2i) -> Array:
	var radius: float = _map.last_hex_radius
	var base: Vector2 = _map._hex_center(hex.x, hex.y, radius, _map.last_origin)
	if not _map._wrap_horizontal:
		return [base]
	var span := float(_map.grid_width) * SQRT3 * radius
	var size: Vector2 = _map._get_adjusted_viewport_size()
	var margin := VIEW_MARGIN_RADII * radius
	var first := int(floor((-margin - base.x) / span))
	var last := int(ceil((size.x + margin - base.x) / span))
	var found: Array = []
	for k in range(first, last + 1):
		var at := base + Vector2(float(k) * span, 0.0)
		if at.x >= -margin and at.x <= size.x + margin:
			found.append(at)
	return found


class PlacesMarks:
	extends Node2D

	var layer: PlacesLayer = null

	func _draw() -> void:
		if layer == null or not layer.is_active() or layer._map == null:
			return
		var map = layer._map
		var radius: float = map.last_hex_radius
		var view := layer.view()
		var us := int(view.get("us", HudConst.PLAYER_FACTION_ID))
		var them := int(view.get("people", HudConst.NO_FACTION_ID))
		var pulse := 0.5 + 0.5 * sin(float(Time.get_ticks_msec()) * 0.001 * PlacesLayer.GLOW_RATE)
		for hex in layer._state_at:
			var state := String(layer._state_at[hex])
			var look := WarnOffPlaces.look_of(state)
			var fill := WarnOffPlaces.fill_color(state, us, them)
			var edge := WarnOffPlaces.edge_color(state, us, them)
			var kind := String(look["edge"])
			var width := PlacesLayer.THICK_EDGE_WIDTH if kind == WarnOffPlaces.EDGE_THICK else PlacesLayer.EDGE_WIDTH
			for centre in layer.centres_of(hex):
				var corners := WarnHexMark.hex_corners(centre, radius * PlacesLayer.FILL_INSET)
				if fill.a > 0.0:
					draw_colored_polygon(corners, fill)
				WarnHexMark.edge_polyline(self, corners, edge, width, kind)
				if bool(look.get("glow", false)):
					var ring := Color(fill.r, fill.g, fill.b, lerpf(PlacesLayer.GLOW_ALPHA_LOW, PlacesLayer.GLOW_ALPHA_HIGH, pulse))
					draw_polyline(WarnHexMark.hex_corners(centre, radius * PlacesLayer.GLOW_RING_INSET)
						+ PackedVector2Array([WarnHexMark.hex_corners(centre, radius * PlacesLayer.GLOW_RING_INSET)[0]]),
						ring, PlacesLayer.GLOW_WIDTH)
		for hex in view.get("worked", []):
			for centre in layer.centres_of(hex):
				for run in layer.worked_runs(hex, centre):
					draw_polyline(run, layer.worked_color(hex), PlacesLayer.WORKED_WIDTH, true)
		var picked: Vector2i = view.get("picked", WarnOffPlaces.NO_HEX)
		if picked != WarnOffPlaces.NO_HEX:
			for centre in layer.centres_of(picked):
				WarnHexMark.edge_polyline(self, WarnHexMark.hex_corners(centre, radius * PlacesLayer.PICKED_INSET),
					PlacesLayer.PICKED_COLOR, PlacesLayer.PICKED_WIDTH, WarnOffPlaces.EDGE_FILL)
