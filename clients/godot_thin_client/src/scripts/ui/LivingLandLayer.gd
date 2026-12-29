class_name LivingLandLayer
extends Node2D

## **THE LIVING LAND** — plants, trees, rock, animals, people and camps drawn into the map itself. This
## node feeds the native `LivingLandEngine` what the client knows and puts its instances on screen; what
## is drawn where is decided in `native/src/living_land/` and explained in
## `.claude/rules/client/living-land.md`.
##
## It sits behind `MapView`'s own marks and in front of the terrain quad, as three layers: ground
## patches, the roads that cross them, and everything that stands up.
##
## `MapView._draw` calls `sync` so a pan or zoom never lags; between those, `_process` moves what moves.

const SPRITE_SHADER := preload("res://assets/living_land/living_land_sprite.gdshader")
const GROUND_SHADER := preload("res://assets/living_land/living_land_ground.gdshader")
const ATLAS := preload("res://assets/living_land/atlas.webp")
const GROUND := preload("res://assets/living_land/ground.webp")
const RoadsQuad := preload("res://src/scripts/TerrainBlendQuad.gd")

## `anchor_of`'s answer for a thing this layer does not draw.
const NO_ANCHOR := Vector2(INF, INF)
## Far bigger than any map, so an instance buffer is never measured to decide whether it is on screen.
const EVERYWHERE := 1.0e6
const UNIT_SQUARE := 1.0
const NO_FACTION := -1
const NO_BAND := -1
const FOREIGN_STRIDE := 3
const KIND_PLANTS := "plants"
const KIND_HERD := "herd"
const KIND_WOOD := "wood"
const KIND_SACRED := "sacred"
const KIND_MONUMENT := "monument"
const KIND_WONDER := "wonder"
const KIND_STORE := "store"

var _view: MapView = null
var _engine: LivingLandEngine = null
var _ground: MultiMeshInstance2D = null
var _figures: MultiMeshInstance2D = null
var _roads: Node2D = null
var _roads_material: ShaderMaterial = null
var _clock := 0.0
var _delta := 0.0
var _stale := true
var _grid := Vector2i.ZERO
## The layout the last frame was worked out for, so `sync` skips a frame that is already right.
var _shown_at: Array = []
var _covers_ground := false
var _marks: Array = []
var _store_places: Array = []     # every store on the ground, for the icons: {tile, store, branch, going}
var _anchors: Dictionary = {}      # secondary marker key -> Vector2 from the hex centre, in hex radii
var _camps: Dictionary = {}        # tile -> entities of the bands whose camps are drawn there, the front one first
var _front_band := NO_BAND         # the selection `_camps` was worked out for
var _foreign: PackedInt32Array = PackedInt32Array()
var _party_rows_last: Array = []   # what the engine was last handed as travelling parties
var _parties: Dictionary = {}      # entity -> true for each party the engine draws as people

func setup(view: MapView) -> void:
	_view = view
	name = "LivingLandLayer"
	show_behind_parent = true
	visible = false
	_engine = LivingLandEngine.new()
	_engine.set_player(HudConst.PLAYER_FACTION_ID)
	var l := _engine.layout()
	_ground = _instances(GROUND_SHADER, {"patches": GROUND,
		"patch_grid": Vector2(l["patch_cols"], l["patch_rows"])})
	_roads = RoadsQuad.new()
	_roads.visible = false
	add_child(_roads)
	_figures = _instances(SPRITE_SHADER, {"atlas": ATLAS,
		"atlas_size": Vector2(l["width"], l["height"]),
		"still_grid": Vector2(l["cell"], l["cols"]),
		"walk_grid": Vector3(l["walk_cell"], l["walk_cols"], l["walk_top"]),
		"wonder_grid": Vector3(l["wonder_cell"], l["wonder_cols"], l["wonder_top"])})

func _instances(shader: Shader, uniforms: Dictionary) -> MultiMeshInstance2D:
	var square := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector2Array([Vector2.ZERO, Vector2(UNIT_SQUARE, 0.0),
		Vector2(UNIT_SQUARE, UNIT_SQUARE), Vector2(0.0, UNIT_SQUARE)])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	square.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var many := MultiMesh.new()
	many.transform_format = MultiMesh.TRANSFORM_2D
	many.use_colors = true
	many.use_custom_data = true
	many.mesh = square
	many.custom_aabb = AABB(Vector3.ONE * -EVERYWHERE, Vector3.ONE * EVERYWHERE * 2.0)
	var material := ShaderMaterial.new()
	material.shader = shader
	for uniform in uniforms:
		material.set_shader_parameter(uniform, uniforms[uniform])
	var node := MultiMeshInstance2D.new()
	node.multimesh = many
	node.material = material
	add_child(node)
	return node

# ---- what the map hands over ---------------------------------------------------------------------

func take_patches(rows: Array) -> void:
	_engine.set_patches(rows)
	_stale = true

func take_deposits(rows: Array) -> void:
	_engine.set_deposits(rows)
	_stale = true

func take_improvements(rows: Array) -> void:
	_engine.set_improvements(rows)
	_store_places = _engine.stores()
	_stale = true

## Leave this world: the next picture opens as it stands, and nothing walks in from the last one.
func reset_world_state() -> void:
	_engine.forget()
	take_patches([])
	take_deposits([])
	take_improvements([])

## Something the picture is made from has changed.
func refresh() -> void:
	_stale = true

# ---- what the marker renderers ask ---------------------------------------------------------------

## Is the living land on screen? It is part of the terrain art, so a colour channel or plain terrain
## brings the icons back.
func active() -> bool:
	return visible

## Where this layer draws the thing a secondary marker stands for, from its hex centre in hex radii, or
## `NO_ANCHOR` when the marker is still needed.
## Every store on the ground (`{tile, store, branch, going}`), from the same facts the land is drawn from, for the map's icons.
func store_places() -> Array:
	return _store_places

func anchor_of(key: String) -> Vector2:
	return _anchors.get(key, NO_ANCHOR) if visible else NO_ANCHOR

## Is this band's camp drawn as a place on the map? Too far out for its name, a few huts are lost in the
## ground and the token is still how you find it.
func draws_camp(tile: Vector2i, entity: int) -> bool:
	return visible and _view.last_hex_radius >= MapView.BAND_NAME_PILL_MIN_RADIUS \
		and (_camps.get(tile, []) as Array).has(entity)

## `{entity, at}` for each camp drawn on a hex that bands share, the one in front first: `at` is its fire,
## from the hex centre in hex radii. Empty for a camp that has its hex to itself, or while tokens stand in.
func shared_camps(tile: Vector2i) -> Array:
	var here: Array = _camps.get(tile, [])
	if here.size() < 2 or not draws_camp(tile, int(here[0])):
		return []
	var places := _engine.camp_places(here.size())
	return range(here.size()).map(func(i: int) -> Dictionary: return {"entity": here[i], "at": places[i]})

## Is this travelling party drawn as people on the map? The icon disc is skipped when this says yes, so a
## party is never drawn twice and never lost: the same radius gates both, and the engine decides which parties
## it can stand (dry ground, three to a hex; the layer drops fogged ones first).
func draws_party(_tile: Vector2i, entity: int) -> bool:
	return visible and _view.last_hex_radius >= MapView.BAND_NAME_PILL_MIN_RADIUS \
		and _parties.has(entity)

## Where a party drawn as people stands, from its hex centre in hex radii: in front of the camp when there is
## one. The awaiting-orders pulse rings this spot.
func party_stand_offset(tile: Vector2i) -> Vector2:
	return Vector2(0.0, _engine.party_front_of_camp()) if _camps.has(tile) else Vector2.ZERO

## `{kind, tile, key, at, minor, seen, herd | species | site_id}` for everything drawn that has a name.
func marks() -> Array:
	return _marks if visible else []

## Column, row and faction of each hex another people works, three at a time.
func foreign_land() -> PackedInt32Array:
	return _foreign if visible else PackedInt32Array()

# ---- drawing -------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	if not visible or _moves_off():
		return
	_clock += delta
	_delta = delta
	_view.settle_layout()
	_frame(_view.last_hex_radius, _view.last_origin, _view._get_adjusted_viewport_size())

## Called by `MapView._draw` with the layout it is about to draw at, before any marker is placed.
func sync(radius: float, origin: Vector2, viewport_size: Vector2, art_showing: bool) -> void:
	visible = art_showing and ClientSettings.is_map_toggle_on(MapToggles.LIVING_LAND)
	if not visible:
		return
	if _stale or _front_changed():
		_rebuild()
	_take_parties()
	if _shown_at != [radius, origin, viewport_size, _moves_off()]:
		_delta = 0.0
		_frame(radius, origin, viewport_size)
	_lay_roads(viewport_size)

func _moves_off() -> bool:
	return not ClientSettings.is_map_toggle_on(MapToggles.LIVING_MOTION)

func _frame(radius: float, origin: Vector2, viewport_size: Vector2) -> void:
	if _stale:
		_rebuild()
	_shown_at = [radius, origin, viewport_size, _moves_off()]
	_engine.frame(Rect2(-origin / radius, viewport_size / radius), radius, _clock, _delta, _moves_off())
	var counts := _engine.counts()
	_fill(_ground, _engine.ground_buffer(), counts.x, radius, origin)
	_fill(_figures, _engine.figure_buffer(), counts.y, radius, origin)
	(_figures.material as ShaderMaterial).set_shader_parameter("clock", _clock)

func _fill(node: MultiMeshInstance2D, buffer: PackedFloat32Array, count: int, radius: float,
		origin: Vector2) -> void:
	node.position = origin
	node.scale = Vector2(radius, radius)
	var many := node.multimesh
	var room := buffer.size() / LivingLandEngine.INSTANCE_FLOATS
	if many.instance_count != room:
		many.instance_count = room
	many.visible_instance_count = count
	many.buffer = buffer

func _lay_roads(viewport_size: Vector2) -> void:
	_roads.visible = _covers_ground and not _view.road_tile_lookup.is_empty()
	if not _roads.visible:
		return
	_view.push_terrain_uniforms(_roads_material)
	_roads.set_rect_size(viewport_size)

# ---- the picture ---------------------------------------------------------------------------------

func _rebuild() -> void:
	_stale = false
	_shown_at = []
	var grid := Vector2i(_view.grid_width, _view.grid_height)
	if grid != _grid:
		_engine.forget()
		_grid = grid
	_engine.set_grid(grid.x, grid.y, _view._wrap_horizontal, _view.terrain_ids())
	_engine.set_sight(_view._visibility_array() if _view._fow_enabled else PackedFloat32Array(),
		MapView.FOW_EXPLORED_THRESHOLD, MapView.FOW_VISIBLE_THRESHOLD)
	_engine.set_mist(_view.mist_tint())
	var sites: Array[Vector2i] = []
	sites.assign(_view.food_site_lookup.keys())
	_engine.set_sites(sites)
	var sacred: Array[Vector2i] = []
	sacred.assign(_view.sacred_places().keys())
	_engine.set_sacred(sacred)
	_engine.set_wonders(_view.discovered_sites)
	_engine.set_herds(_herd_rows())
	_engine.set_people(_camp_rows(), _work_rows())
	_engine.rebuild(_clock)
	_marks = _engine.marks()
	_foreign = _engine.foreign_land()
	_index_anchors()
	_cover_roads()

func _herd_rows() -> Array:
	var rows := []
	for herd in _view.herds:
		rows.append({"id": String(herd.get("id", "")),
			"species_key": FoodIcons.species_key_for(String(herd.get("label", herd.get("id", "")))),
			"x": int(herd.get("x", -1)), "y": int(herd.get("y", -1)),
			"biomass": herd.get("biomass", 0.0), "body_mass": herd.get("body_mass", 0.0),
			"current_rung": String(herd.get("current_rung", "")),
			"has_owner": bool(herd.get("has_owner", false)),
			"owner": int(herd.get("owner", NO_FACTION)),
			"pen_radius": int(herd.get("pen_radius", 0))})
	return rows

## Every band in sight with a camp, by the hex it stands on, the one in front first: the selected band,
## else snapshot order.
func _bands_by_tile() -> Dictionary:
	var by_tile := {}
	for unit in _view.units:
		if bool(unit.get("is_expedition", false)) or _view._unit_hidden_by_fog(unit):
			continue
		var pos := Array(unit.get("pos", []))
		if pos.size() != 2:
			continue
		var tile := Vector2i(int(pos[0]), int(pos[1]))
		if not _view._is_tile_visible(tile.x, tile.y):
			continue
		if not by_tile.has(tile):
			by_tile[tile] = []
		if int(unit.get("entity", -1)) == _view.selected_unit_id:
			(by_tile[tile] as Array).push_front(unit)
		else:
			(by_tile[tile] as Array).append(unit)
	return by_tile

## Every expedition party the icon would draw as a disc, by entity so the same three win a crowded hex. Armies
## and recon parties are symbols and a stationed party on its host is a badge: none of those are walkers. On a hex
## drawn as a deck a party still walks, because the deck shows one camp at most and would lose it.
func _party_rows() -> Array:
	var badged := {}
	var badge_sources: Dictionary = _view.station_badges()
	for tile in badge_sources:
		for entity in badge_sources[tile]:
			badged[int(entity)] = true
	var rows := []
	for unit in _view.units:
		if not bool(unit.get("is_expedition", false)):
			continue
		if UnitSymbolRenderer.is_scout_party(unit) or HudExpeditionVocab.is_army_march_party(unit):
			continue
		var entity := int(unit.get("entity", -1))
		if badged.has(entity) or _view._unit_hidden_by_fog(unit):
			continue
		var pos := Array(unit.get("pos", []))
		if pos.size() != 2:
			continue
		var tile := Vector2i(int(pos[0]), int(pos[1]))
		var row := {"id": entity, "x": tile.x, "y": tile.y,
			"workers": int(unit.get("size", 1)),
			"color": MapView.faction_color(unit.get("faction", ""), MapView.BAND_FACTION_FALLBACK_COLOR),
			"camp": _camps.has(tile)}
		if bool(unit.get("is_traveling", false)):
			row["tx"] = int(unit.get("travel_target_x", tile.x))
			row["ty"] = int(unit.get("travel_target_y", tile.y))
		rows.append(row)
	rows.sort_custom(func(a, b): return int(a["id"]) < int(b["id"]))
	return rows

## Hand the engine the parties when they have changed; what it takes is `_parties`.
func _take_parties() -> void:
	var rows := _party_rows()
	if rows == _party_rows_last and not _stale:
		return
	_party_rows_last = rows
	_parties.clear()
	for entity in _engine.set_parties(rows, _clock):
		_parties[int(entity)] = true
	_shown_at = []

## The camps the land draws, which also fills `_camps`.
func _camp_rows() -> Array:
	var rows := []
	_camps.clear()
	_front_band = _view.selected_unit_id
	var by_tile := _bands_by_tile()
	for tile in by_tile:
		var drawn: Array = (by_tile[tile] as Array).slice(0, LivingLandEngine.MOST_CAMPS)
		_camps[tile] = drawn.map(func(unit: Dictionary) -> int: return int(unit.get("entity", -1)))
		for unit in drawn:
			rows.append({"x": tile.x, "y": tile.y,
				"stage": String(HudFormat.settlement_stage_view(unit)["id"]),
				"improvements": Array(unit.get(HudStorageVocab.BAND_IMPROVEMENTS_KEY, []))})
	return rows

## Has the selection moved to or from a hex that bands share? The selected one's camp stands in front.
func _front_changed() -> bool:
	if _front_band == _view.selected_unit_id:
		return false
	for tile in _camps:
		var here: Array = _camps[tile]
		if here.size() > 1 and (here.has(_front_band) or here.has(_view.selected_unit_id) \
				or here.size() == LivingLandEngine.MOST_CAMPS):
			return true
	_front_band = _view.selected_unit_id
	return false

func _work_rows() -> Array:
	var rows := []
	for unit in _view.units:
		if not HudConst.is_player_unit(unit) or bool(unit.get("is_expedition", false)):
			continue
		var pos := Array(unit.get("pos", []))
		if pos.size() != 2:
			continue
		for entry in Array(unit.get("labor_assignments", [])):
			if int(entry.get("workers", 0)) <= 0:
				continue
			var herd := _view._herd_by_id(String(entry.get("fauna_id", "")))
			rows.append({"kind": String(entry.get("kind", "")).to_lower(),
				"material": String(entry.get("material", "")),
				"species": String(entry.get("species", "")),
				"fauna_id": String(entry.get("fauna_id", "")),
				"workers": int(entry["workers"]),
				"target_x": int(herd.get("x", entry.get("target_x", -1))),
				"target_y": int(herd.get("y", entry.get("target_y", -1))),
				"camp_x": int(pos[0]), "camp_y": int(pos[1])})
	return rows

func _index_anchors() -> void:
	_anchors.clear()
	for mark in _marks:
		var tile: Vector2i = mark["tile"]
		var key := ""
		match String(mark["kind"]):
			KIND_PLANTS:
				key = _view.secondary_food_key(tile.x, tile.y)
			KIND_SACRED, KIND_MONUMENT:
				key = _view.secondary_belief_key(tile.x, tile.y)
			KIND_WONDER:
				key = _view.secondary_wonder_key(tile.x, tile.y, String(mark["site_id"]))
			KIND_STORE:
				key = _view.secondary_store_key(tile.x, tile.y, String(mark["branch"]))
			KIND_HERD:
				key = _view.secondary_herd_key(String(mark["herd"]))
			var material:
				key = _view.secondary_working_key(tile.x, tile.y, material)
		mark["key"] = key
		_anchors[key] = mark["at"]

func _cover_roads() -> void:
	var covered := _engine.covered()
	_covers_ground = covered.count(0) < covered.size()
	if not _covers_ground:
		return
	if _roads_material == null:
		_roads_material = _view.roads_only_material()
		_roads.material = _roads_material
	var image := Image.create_from_data(_grid.x, _grid.y, false, Image.FORMAT_R8, covered)
	_roads_material.set_shader_parameter("covered_map", ImageTexture.create_from_image(image))
