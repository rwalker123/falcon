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
	_check_benches()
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
	for bed in Table.LAND_BY_TERRAIN.values() + [Table.PEOPLE] + Table.PEOPLE_BY_STAGE.values() + Table.WORK_BY_MATERIAL.values() + Table.BENCH_BY_CRAFT.values():
		_expect(Table.BED_GAIN.has(bed), "%s has no level" % bed)
		_expect(ResourceLoader.exists(Table.bed_path(bed)), "%s has no recording" % bed)
	for species in Table.CALLS:
		_expect(FoodIcons.HERD_SPECIES.has(species), "%s is not a species keyword" % species)
		for take in range(1, int(Table.CALLS[species][Table.TAKES]) + 1):
			_expect(ResourceLoader.exists(Table.call_path(species, take)), "%s take %d is missing" % [species, take])


func _check_levels() -> void:
	var land := {"terrain_id": SEA, "zoom": CLOSE_ZOOM, "chosen": true, "people": false, "stage": "", "work": [], "herd_id": "", "species": ""}
	var alone := float(Sound.targets_for(land)["sea"])
	var camped := Sound.targets_for(land.merged({"people": true}, true))
	_expect(float(camped["sea"]) < alone, "the sea does not drop behind a band")
	_expect(float(camped["sea"]) < float(camped[Table.PEOPLE]), "the sea is louder than the band beside it")
	_expect(float(Sound.targets_for(land.merged({"zoom": 1.0}, true))["sea"]) < alone, "zooming out is not quieter")
	var town := Sound.targets_for(land.merged({"people": true, "stage": "town"}, true))
	_expect(town.has("town") and not town.has(Table.PEOPLE), "a town sounds like a camp: %s" % town)
	var worked := Sound.targets_for(land.merged({"work": ["wood"]}, true))
	_expect(float(worked["sea"]) < float(worked["cutting_wood"]), "the ground is louder than the axe on it")
	var passing := Sound.targets_for(land.merged({"work": ["wood"], "chosen": false}, true))
	_expect(float(passing["cutting_wood"]) < float(worked["cutting_wood"]), "work nobody selected is as loud as work selected")
	var one: Array[String] = ["weaving"]
	var two: Array[String] = ["weaving", "tanning"]
	var alone_at_bench := Sound.targets_for({Sound.CRAFTS: one})
	_expect(alone_at_bench.size() == 1, "one craft is not one sound: %s" % alone_at_bench)
	_expect(float(Sound.targets_for({Sound.CRAFTS: two})["weaving"]) < float(alone_at_bench["weaving"]), "a second craft does not soften the first")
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
	map.units[0]["settlement_stage_id"] = "village"
	_expect(map.sound_subject()["stage"] == "village", "a village is not heard as one")
	map.units[0]["tribe_settlement_stage_id"] = "city"
	_expect(map.sound_subject()["stage"] == "city", "a city's band is not heard as the city")
	map.units[0]["is_expedition"] = true
	_expect(map.sound_subject()["stage"] == "", "a party sounds like a settlement")
	map.units[0]["is_expedition"] = false
	_expect(map.sound_subject()["work"].is_empty(), "a hex nobody works is heard being worked")
	map._ingest_deposit_workings([{"tile_x": middle.x, "tile_y": middle.y, "material": "wood"}])
	map.units[0]["labor_assignments"] = [{"kind": "extract", "material": "wood", "workers": 3,
		"target_x": middle.x, "target_y": middle.y}]
	map._band_overlays.compute_worked_workings()
	_expect(map.sound_subject()["work"] == ["wood"], "a crew cutting wood is not heard: %s" % map.sound_subject())
	var away := Vector2i(posmod(middle.x + GRID.x / 2, GRID.x), middle.y)
	map.units[0]["pos"] = [away.x, away.y]
	var gone := map.sound_subject()
	_expect(not bool(gone["chosen"]) and not bool(gone["people"]), "a band out of view is still heard: %s" % gone)
	map.queue_free()


## Only an order being worked is heard, and a craft on two benches is heard once.
func _check_benches() -> void:
	var book := ProductionBook.new()
	book.set_catalogues(null, null, [{"id": "axe", "craft": "knapping"}, {"id": "sled", "craft": "tanning"}], null)
	var working := {"recipe_id": "axe", "blocked_severity": "", "rate_per_turn": 1.0}
	var waiting := {"recipe_id": "sled", "blocked_severity": "neutral", "rate_per_turn": 0.0}
	var bands := [{"bench": {"orders": [working, waiting]}}, {"bench": {"orders": [working]}}]
	var crafts := ProductionModel.crafts_worked(bands, book)
	_expect(crafts == (["knapping"] as Array[String]), "the benches at work are not what is heard: %s" % [crafts])


func _set_sight(map: MapView, value: float) -> void:
	var sight := PackedFloat32Array()
	sight.resize(GRID.x * GRID.y)
	sight.fill(value)
	map.overlay_raw_channels["visibility"] = sight
