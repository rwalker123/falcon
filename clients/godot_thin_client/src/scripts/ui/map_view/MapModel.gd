class_name MapModel
extends RefCounted

## **What both small pictures of the world read**: the known land, one mesh of it in hex radii, and
## the marks on it. The small map and the map view draw this; neither derives its own.

enum Mark { WARD, DANGER, OTHER }

const CORNERS := 6

var known: KnownLand = KnownLand.new()
## `{kind, hex, name}` a people's band.
var marks: Array[Dictionary] = []
var _view: MapView = null
var _mesh: ArrayMesh = null


func _init(view: MapView) -> void:
	_view = view


## Read the known land again and drop the mesh.
func rebuild_land() -> void:
	known = KnownLand.of(_view._visibility_array(), _view.grid_width, _view.grid_height,
		_view._wrap_horizontal, _view.is_fow_enabled())
	_mesh = null


## The colours changed: the mesh is made again when next drawn.
func drop_mesh() -> void:
	_mesh = null


## The known hexes, coloured as `MapView._small_color` has them now; one unit is a hex radius.
func mesh() -> ArrayMesh:
	if _mesh != null or known.is_empty():
		return _mesh
	var vertices := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var offsets: Array[Vector2] = []
	for corner in CORNERS:
		var angle := deg_to_rad(60.0 * float(corner) - 30.0)
		offsets.append(Vector2(cos(angle), sin(angle)))
	for row in range(known.row_min, known.row_max + 1):
		for across in known.span:
			var col := posmod(known.cut + across, known.width)
			if _view.is_fow_enabled() and _view._visibility_value_at(col, row) <= 0.0:
				continue
			var centre := known.unit_center(col, row)
			var color := _view._small_color(col, row)
			var base := vertices.size()
			for offset in offsets:
				vertices.append(centre + offset)
				colors.append(color)
			for corner in range(1, CORNERS - 1):
				indices.append_array(PackedInt32Array([base, base + corner, base + corner + 1]))
	if vertices.is_empty():
		return null
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	_mesh = ArrayMesh.new()
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return _mesh


## `endangered` is the entities of the player's bands at a real danger line (`WorkTrouble`).
## A people hidden by fog is never listed; one only remembered is. The marks stand in the order they
## are drawn: other peoples, your wards, then those in danger on top.
func rebuild_marks(endangered: Array) -> void:
	marks.clear()
	var wards: Array[Dictionary] = []
	var in_danger: Array[Dictionary] = []
	for unit: Dictionary in _view.units:
		var pos: Array = Array(unit.get("pos", []))
		if pos.size() != 2 or bool(unit.get("is_expedition", false)):
			continue
		var hex := Vector2i(int(pos[0]), int(pos[1]))
		if not HudConst.is_player_unit(unit):
			if not _view._unit_hidden_by_fog(unit):
				marks.append({"kind": Mark.OTHER, "hex": hex, "name": ""})
		elif endangered.has(int(unit.get("entity", -1))):
			in_danger.append({"kind": Mark.DANGER, "hex": hex, "name": HudFormat.band_name(unit)})
		else:
			wards.append({"kind": Mark.WARD, "hex": hex, "name": HudFormat.band_name(unit)})
	for row: Dictionary in _view.remembered_bands():
		marks.append({"kind": Mark.OTHER, "name": "",
			"hex": Vector2i(int(row.get("last_seen_x", -1)), int(row.get("last_seen_y", -1)))})
	marks.append_array(wards)
	marks.append_array(in_danger)


## The hex of what is selected: the picked band or party, else the herd, else the hex.
func selected_hex() -> Vector2i:
	if _view.selected_unit_id >= 0:
		for unit: Dictionary in _view.units:
			if int(unit.get("entity", -1)) == _view.selected_unit_id:
				var pos: Array = Array(unit.get("pos", []))
				if pos.size() == 2:
					return Vector2i(int(pos[0]), int(pos[1]))
	if _view.selected_herd_id != "":
		for herd: Dictionary in _view.herds:
			if String(herd.get("id", "")) == _view.selected_herd_id:
				return Vector2i(int(herd.get("x", -1)), int(herd.get("y", -1)))
	return _view.selected_tile
