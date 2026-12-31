class_name HudPaintingVocab
extends RefCounted

## **Which painting a selection wears.** Data: one row per file, and one per terrain id
## (`assets/terrain/terrain_config.json`). Every `for_*` answers `{PATH: String, FOCUS_Y: float}`, or
## `{}` when there is no painting that would not be the wrong ground, or its file is not there; the
## panel then shows the glass alone. `focus_y` is the fraction of the picture's height that stands in
## the middle of the panel's painting strip.

const PATH := "path"
const FOCUS_Y := "focus_y"
## How light the picture is drawn, `1.0` as it is.
const SHADE := "shade"

## The jobs that bring people into a picture. Pass the ones worked on the hex; an unworked hex gets an
## empty ground.
const JOB_FARM := &"farm"
const JOB_QUARRY := &"quarry"

const PAINTING_PATH_FORMAT := "res://assets/paintings/%s.webp"
## Textures held at once; a painting is loaded when first asked for.
const CACHE_SIZE := 4

const SEA := "sea"
const LAKESIDE := "lakeside"
const MARSH := "marsh"
const FOREST := "forest"
const TAIGA := "taiga"
const DESERT := "desert"
const MOUNTAIN := "mountain"
const VOLCANIC := "volcanic"
const FLOODPLAIN := "floodplain"
const STEPPE := "steppe"
const SNOW := "snow"
const HILLS := "hills"
const EMMER := "emmer"
const RIVER_GARDEN := "land0"
const GARDEN := "land1"
const AUROCHS := "aurochs"
const BOAR := "boar"
const PEN := "pen"
const CITY := "city"
const CAMP := "camp"
const VILLAGE := "village"
const TUNDRA := "tundra"
const SHEEP_PEN := "sheep_pen"
const GUARD := "guard"
const RIVAL := "rival"
const GRANARY := "granary"

## Focus y per file.
const FOCUS := {
	SEA: 0.55, LAKESIDE: 0.55, MARSH: 0.55, FOREST: 0.55, TAIGA: 0.55, DESERT: 0.55,
	MOUNTAIN: 0.55, VOLCANIC: 0.55, FLOODPLAIN: 0.55, STEPPE: 0.52, SNOW: 0.55, HILLS: 0.50,
	EMMER: 0.55, RIVER_GARDEN: 0.55, GARDEN: 0.55, AUROCHS: 0.59, BOAR: 0.59, PEN: 0.58,
	CITY: 0.56, GUARD: 0.59, RIVAL: 0.58, GRANARY: 0.55, CAMP: 0.47, VILLAGE: 0.47, TUNDRA: 0.50,
	SHEEP_PEN: 0.51,
}
## Paintings too bright to stand under the words as they are.
const SHADES := {SNOW: 0.75}
## A settlement stage id to its picture; a stage not named here, or unknown, is a camp.
const STAGES := {"camp": CAMP, "village": VILLAGE, "town": CITY, "ward": CITY, "city": CITY}

const GROUND := "ground"
## terrain id -> the empty ground, and the picture of it being worked for each job that has one.
const TERRAIN := {
	0: {GROUND: SEA},  # deep_ocean
	1: {GROUND: SEA},  # continental_shelf
	2: {GROUND: LAKESIDE},  # inland_sea
	3: {GROUND: SEA},  # coral_shelf
	4: {GROUND: SEA},  # hydrothermal_vent_field
	5: {GROUND: SEA},  # tidal_flat
	6: {GROUND: FLOODPLAIN, JOB_FARM: RIVER_GARDEN},  # river_delta
	7: {GROUND: MARSH},  # mangrove_swamp
	8: {GROUND: MARSH},  # freshwater_marsh
	9: {GROUND: FLOODPLAIN, JOB_FARM: RIVER_GARDEN},  # floodplain
	10: {GROUND: FLOODPLAIN, JOB_FARM: EMMER},  # alluvial_plain
	11: {GROUND: STEPPE, JOB_FARM: GARDEN},  # prairie_steppe
	12: {GROUND: FOREST, JOB_FARM: GARDEN},  # mixed_woodland
	13: {GROUND: TAIGA},  # boreal_taiga
	14: {GROUND: MARSH},  # peat_heath
	15: {GROUND: DESERT},  # hot_desert_erg
	16: {GROUND: DESERT},  # rocky_reg
	17: {GROUND: STEPPE},  # semi_arid_scrub
	18: {GROUND: DESERT},  # salt_flat
	19: {GROUND: DESERT},  # oasis_basin
	20: {GROUND: TUNDRA},  # tundra
	21: {GROUND: TUNDRA},  # periglacial_steppe
	22: {GROUND: SNOW},  # glacier
	23: {GROUND: SNOW},  # seasonal_snowfield
	24: {GROUND: STEPPE, JOB_QUARRY: HILLS, JOB_FARM: GARDEN},  # rolling_hills
	25: {GROUND: STEPPE, JOB_QUARRY: HILLS},  # high_plateau
	26: {GROUND: MOUNTAIN},  # alpine_mountain
	27: {GROUND: MOUNTAIN, JOB_QUARRY: HILLS},  # karst_highland
	28: {GROUND: DESERT},  # canyon_badlands
	29: {GROUND: VOLCANIC},  # active_volcano_slope
	30: {GROUND: VOLCANIC},  # basaltic_lava_field
	31: {GROUND: VOLCANIC},  # ash_plain
	32: {GROUND: VOLCANIC},  # fumarole_basin
	33: {GROUND: DESERT},  # impact_crater_field
	34: {GROUND: MOUNTAIN},  # karst_cavern_mouth
	35: {GROUND: STEPPE},  # sinkhole_field
	36: {GROUND: STEPPE},  # aquifer_ceiling
	37: {GROUND: LAKESIDE},  # navigable_river
}
## When a hex has several worked jobs, the first of these with a picture shows.
const JOB_ORDER: Array[StringName] = [JOB_FARM, JOB_QUARRY]

## Species keys (`FoodIcons.species_key_for`) with a picture, wild and penned.
const HERDS := {"aurochs": AUROCHS, "boar": BOAR}
const PENS := {"aurochs": PEN, "sheep": SHEEP_PEN, "goat": SHEEP_PEN, "ibex": SHEEP_PEN}

static var _cache: Dictionary = {}


static func for_land(terrain_id: int, jobs: Array = []) -> Dictionary:
	var row: Dictionary = TERRAIN.get(terrain_id, {})
	if row.is_empty():
		return {}
	for job in JOB_ORDER:
		if jobs.has(job) and row.has(job):
			var worked := _painting(String(row[job]))
			if not worked.is_empty():
				return worked
	return _painting(String(row[GROUND]))


## `species` is the herd's label.
static func for_herd(species: String, penned: bool) -> Dictionary:
	var table: Dictionary = PENS if penned else HERDS
	return _painting(String(table.get(FoodIcons.species_key_for(species), "")))


## A band or ward, the player's or another people's, by the settlement stage it is seen at.
static func for_band(stage_id: String) -> Dictionary:
	return _painting(String(STAGES.get(stage_id, CAMP)))


## A party travels over any ground and has no picture of its own.
static func for_party() -> Dictionary:
	return {}


static func for_army(own: bool) -> Dictionary:
	return _painting(GUARD if own else RIVAL)


static func for_store() -> Dictionary:
	return _painting(GRANARY)


## The painting's texture, loaded on demand and kept while it is among the last `CACHE_SIZE` asked for.
static func texture(path: String) -> Texture2D:
	var held: Texture2D = _cache.get(path)
	if held != null:
		_cache.erase(path)
	else:
		held = load(path) as Texture2D
	_cache[path] = held
	while _cache.size() > CACHE_SIZE:
		_cache.erase(_cache.keys()[0])
	return held


static func _painting(file: String) -> Dictionary:
	if file == "":
		return {}
	var path := PAINTING_PATH_FORMAT % file
	if not ResourceLoader.exists(path):
		return {}
	return {PATH: path, FOCUS_Y: float(FOCUS[file]), SHADE: float(SHADES.get(file, 1.0))}
