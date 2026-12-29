extends Node

## The gate on the environment sounds: every biome and every recording a table row names exists, and what
## `MapView.sound_subject` reports for a selected band, a selected herd, a herd the fog has taken, a hex
## never seen, and a selection scrolled out of view. Silent: nothing is played.
##
##   godot --headless --path clients/godot_thin_client res://tools/environment_sound_guard.tscn
## Exits 0 on PASS, 1 on FAIL.

const MAP_VIEW := preload("res://src/scripts/MapView.gd")
const Sound := preload("res://src/scripts/EnvironmentSound.gd")
const Table := preload("res://src/scripts/EnvironmentSoundTable.gd")

const GRID := Vector2i(40, 30)
const SEA := 0
const PRAIRIE := 11
const SEEN := 1.0
const REMEMBERED := 0.5
const NEVER_SEEN := 0.0
const HERD_ID := "herd_1"
const HERD_AT := Vector2i(20, 15)
const BAND_AT := Vector2i(21, 15)
const BAND_ENTITY := 77
const CLOSE_ZOOM := 3.0

var _failures := 0


func _ready() -> void:
	_check_recordings()
	_check_levels()
	_check_map()
	print("environment_sound_guard: %s" % ("PASS" if _failures == 0 else "FAIL (%d)" % _failures))
	get_tree().quit(0 if _failures == 0 else 1)


func _expect(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
		printerr("environment_sound_guard: FAIL %s" % what)


func _check_recordings() -> void:
	var names := TerrainDefinitions.get_names_dict()
	_expect(not names.is_empty(), "no biomes to check")
	for id in names:
		_expect(Table.land_for(id) != "", "biome %s has no sound" % names[id])
	for bed in Table.LAND_BY_TERRAIN.values() + [Table.PEOPLE]:
		_expect(Table.BED_GAIN.has(bed), "%s has no level" % bed)
		_expect(ResourceLoader.exists(Table.bed_path(bed)), "%s has no recording" % bed)
	for species in Table.CALLS:
		_expect(FoodIcons.HERD_SPECIES.has(species), "%s is not a species keyword" % species)
		for take in range(1, int(Table.CALLS[species][Table.TAKES]) + 1):
			_expect(ResourceLoader.exists(Table.call_path(species, take)), "%s take %d is missing" % [species, take])


func _check_levels() -> void:
	var land := {"terrain_id": SEA, "zoom": CLOSE_ZOOM, "chosen": true, "people": false, "herd_id": "", "species": ""}
	var alone := float(Sound.targets_for(land)["sea"])
	var camped := Sound.targets_for(land.merged({"people": true}, true))
	_expect(float(camped["sea"]) < alone, "the sea does not drop behind a band")
	_expect(float(camped["sea"]) < float(camped[Table.PEOPLE]), "the sea is louder than the band beside it")
	_expect(float(Sound.targets_for(land.merged({"zoom": 1.0}, true))["sea"]) < alone, "zooming out is not quieter")
	_expect(Sound.targets_for({}).is_empty(), "no subject is not silence")


func _check_map() -> void:
	var map: MapView = MAP_VIEW.new()
	add_child(map)
	map.grid_width = GRID.x
	map.grid_height = GRID.y
	map.terrain_overlay.resize(GRID.x * GRID.y)
	map.terrain_overlay.fill(PRAIRIE)
	map.herds = [{"id": HERD_ID, "label": "Wild Horses", "x": HERD_AT.x, "y": HERD_AT.y}]
	map.units = [{"entity": BAND_ENTITY, "faction": 0, "pos": [BAND_AT.x, BAND_AT.y]}]
	map.set_zoom_factor(CLOSE_ZOOM)
	map._update_layout_metrics()

	_set_sight(map, SEEN)
	var idle := map.sound_subject()
	_expect(not idle.is_empty() and not bool(idle["chosen"]), "nothing selected does not report the middle of the view")

	var middle := map._point_to_offset(map._viewport_center_pivot())
	map.herds[0]["x"] = middle.x
	map.herds[0]["y"] = middle.y
	map.units[0]["pos"] = [middle.x, middle.y]
	map.selected_tile = middle
	map.selected_herd_id = HERD_ID
	var herd := map.sound_subject()
	_expect(bool(herd["chosen"]) and herd["species"] == "horse" and herd["herd_id"] == HERD_ID, "a selected herd is not heard: %s" % herd)
	_set_sight(map, REMEMBERED)
	var hidden := map.sound_subject()
	_expect(hidden["species"] == "" and hidden["herd_id"] == "", "a herd under the fog is heard: %s" % hidden)
	_set_sight(map, NEVER_SEEN)
	_expect(map.sound_subject().is_empty(), "a hex never seen has a sound")

	_set_sight(map, SEEN)
	map.selected_herd_id = ""
	map.selected_unit_id = BAND_ENTITY
	_expect(bool(map.sound_subject()["people"]), "a selected band is not heard")
	var away := Vector2i(posmod(middle.x + GRID.x / 2, GRID.x), middle.y)
	map.units[0]["pos"] = [away.x, away.y]
	var gone := map.sound_subject()
	_expect(not bool(gone["chosen"]) and not bool(gone["people"]), "a band out of view is still heard: %s" % gone)
	map.queue_free()


func _set_sight(map: MapView, value: float) -> void:
	var sight := PackedFloat32Array()
	sight.resize(GRID.x * GRID.y)
	sight.fill(value)
	map.overlay_raw_channels["visibility"] = sight
