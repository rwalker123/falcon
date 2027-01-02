extends "res://tools/look_shots.gd"
## The map view's small overlay pictures (`scripts/overlay_thumbs.sh`): the live map view with no fog,
## each overlay in turn, the same patch of land cut out of each.

## Twice the drawn size, so it stays sharp on a scaled-up window.
const PICTURE_SIZE := Vector2i(244, 120)
## The patch cut out, in hexes across; its height follows the picture's shape.
const PATCH_HEXES := 24
## Hexes between one candidate patch and the next.
const SEARCH_STEP := 4
## On a new world nothing is ready to improve and the picture would be one flat colour, so it shows
## the paint on every so-many-th wild patch.
const READY_SHARE := 3
const WINDOW := Vector2i(1920, 1080)


func _run() -> void:
	var deadline := Time.get_ticks_msec() + REVEAL_TIMEOUT_MSEC
	while not bool(_main.get("_world_revealed")):
		if Time.get_ticks_msec() > deadline:
			_fail("the world never arrived from the server")
			return
		_watchdog.call("note_progress")
		await get_tree().process_frame
	_resize(WINDOW)
	await _settle()
	var map: MapView = _main.get("map_view")
	map.set_fow_enabled(false)
	# Nothing of the interface belongs in the picture, the opening cards included.
	for layer in _main.find_children("*", "CanvasLayer", true, false):
		if (layer as CanvasLayer).layer > 0:
			(layer as CanvasLayer).visible = false
	await _settle()
	var centre := _most_varied(map)
	var keys: Array[String] = [OverlayChannels.NO_OVERLAY_KEY]
	for row in OverlayChannels.map_rows(map):
		if String(row["key"]) != OverlayChannels.NO_OVERLAY_KEY:
			keys.append(String(row["key"]))
	for key in keys:
		map.overlay_choice().pick(key)
		if key == ReadyForImprovement.CHANNEL_KEY:
			_light_patches(map)
		map.open_map_view()
		await _settle()
		# The picture is of the land, not of who stands on it.
		(map.get("_map_marks") as CanvasItem).visible = false
		await _settle()
		_cut(map, _shown_at(map, centre), key if key != OverlayChannels.NO_OVERLAY_KEY else MapViewPanel.LAND_THUMB)
		map.close_map_view()
		await _settle()


func _light_patches(map: MapView) -> void:
	var lit: PackedFloat32Array = map.overlay_channels[ReadyForImprovement.CHANNEL_KEY]
	for tile: Vector2i in map.forage_patch_lookup:
		if (tile.x + tile.y) % READY_SHARE == 0:
			lit[tile.y * map.grid_width + tile.x] = ReadyForImprovement.TILE_READY
	map.overlay_channels[ReadyForImprovement.CHANNEL_KEY] = lit
	map._minimap.read()


## The middle of the patch with the most kinds of land in it and the least open water.
func _most_varied(map: MapView) -> Vector2i:
	var half := _half_patch()
	var best := Vector2i(map.grid_width / 2, map.grid_height / 2)
	var best_score := -1
	for row in range(half.y, map.grid_height - half.y, SEARCH_STEP):
		for col in range(half.x, map.grid_width - half.x, SEARCH_STEP):
			var kinds := {}
			var land := 0
			for y in range(row - half.y, row + half.y):
				for x in range(col - half.x, col + half.x):
					kinds[map._terrain_id_at(x, y)] = true
					if (map._tag_mask_at(x, y) & MapView.PASTURE_WATER_TAG) == 0:
						land += 1
			var score := kinds.size() * PATCH_HEXES + land
			if score > best_score:
				best_score = score
				best = Vector2i(col, row)
	return best


## Where the held overlay has something to show: the fixed patch, or, where that is all one colour (a
## few marked hexes on a large map), the patch holding the most of the rarer colours.
func _shown_at(map: MapView, fixed: Vector2i) -> Vector2i:
	if map.active_overlay_key == OverlayChannels.NO_OVERLAY_KEY or _colors_in(map, fixed).size() > 1:
		return fixed
	var half := _half_patch()
	var best := fixed
	var best_rare := 0
	for row in range(half.y, map.grid_height - half.y, SEARCH_STEP):
		for col in range(half.x, map.grid_width - half.x, SEARCH_STEP):
			var counts: Array = _colors_in(map, Vector2i(col, row)).values()
			counts.sort()
			var rare: int = 0 if counts.size() < 2 else counts[0]
			if rare > best_rare:
				best_rare = rare
				best = Vector2i(col, row)
	return best


func _colors_in(map: MapView, centre: Vector2i) -> Dictionary:
	var half := _half_patch()
	var out := {}
	for y in range(centre.y - half.y, centre.y + half.y):
		for x in range(centre.x - half.x, centre.x + half.x):
			var color: Color = map._tile_color(x, y)
			out[color] = int(out.get(color, 0)) + 1
	return out


func _half_patch() -> Vector2i:
	return Vector2i(PATCH_HEXES / 2, int(PATCH_HEXES * PICTURE_SIZE.y / PICTURE_SIZE.x / 2.0))


func _cut(map: MapView, centre: Vector2i, name_of: String) -> void:
	var camera := map.map_camera()
	var middle := map.local_to_canvas(camera.centre(centre))
	var width := PATCH_HEXES * MapView.SQRT3 * map.last_hex_radius
	var patch := Vector2(width, width * PICTURE_SIZE.y / PICTURE_SIZE.x)
	var to_pixels := Vector2(_view.size) / Vector2(_view.size_2d_override)
	var region := Rect2i(Rect2((middle - patch * 0.5) * to_pixels, patch * to_pixels))
	var image := _view.get_texture().get_image().get_region(region)
	image.resize(PICTURE_SIZE.x, PICTURE_SIZE.y, Image.INTERPOLATE_LANCZOS)
	var path := _out.path_join(MapViewPanel.THUMB_PATH.get_file() % name_of)
	if image.save_png(path) != OK:
		_fail("could not write %s" % path)
		return
	print("%s: %s" % [TAG, path])
