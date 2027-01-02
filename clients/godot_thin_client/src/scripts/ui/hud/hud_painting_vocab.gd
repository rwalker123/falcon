class_name HudPaintingVocab
extends RefCounted

## **Which painting a selection wears.** Data: one row per terrain id (`assets/terrain/terrain_config.json`)
## and per fauna species. Every `for_*` answers `{PATH: String, FOCUS_Y: float}`, or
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
const TRADE_PARTY := "trade_party"
const SCOUTING_PARTY := "scouting_party"

## One ground each: the file is the terrain's own `name`.
const CONTINENTAL_SHELF := "continental_shelf"
const CORAL_SHELF := "coral_shelf"
const HYDROTHERMAL_VENT_FIELD := "hydrothermal_vent_field"
const TIDAL_FLAT := "tidal_flat"
const RIVER_DELTA := "river_delta"
const MANGROVE_SWAMP := "mangrove_swamp"
const ALLUVIAL_PLAIN := "alluvial_plain"
const PEAT_HEATH := "peat_heath"
const ROCKY_REG := "rocky_reg"
const SEMI_ARID_SCRUB := "semi_arid_scrub"
const SALT_FLAT := "salt_flat"
const OASIS_BASIN := "oasis_basin"
const PERIGLACIAL_STEPPE := "periglacial_steppe"
const SEASONAL_SNOWFIELD := "seasonal_snowfield"
const ROLLING_HILLS := "rolling_hills"
const HIGH_PLATEAU := "high_plateau"
const KARST_HIGHLAND := "karst_highland"
const CANYON_BADLANDS := "canyon_badlands"
const BASALTIC_LAVA_FIELD := "basaltic_lava_field"
const ASH_PLAIN := "ash_plain"
const FUMAROLE_BASIN := "fumarole_basin"
const IMPACT_CRATER_FIELD := "impact_crater_field"
const KARST_CAVERN_MOUTH := "karst_cavern_mouth"
const SINKHOLE_FIELD := "sinkhole_field"
const AQUIFER_CEILING := "aquifer_ceiling"
const NAVIGABLE_RIVER := "navigable_river"
const EMMER_FIELD := "emmer_field"
## One per wild species.
const SHEEP := "sheep"
const DEER := "deer"
const HORSE := "horse"
const MAMMOTH := "mammoth"
const REINDEER := "reindeer"
const ELK := "elk"
const STEPPE_RUNNER := "steppe_runner"
const MARSH_GRAZER := "marsh_grazer"
const FOWL := "fowl"
const RABBIT := "rabbit"
const GOAT := "goat"
const IBEX := "ibex"
const SEAL := "seal"
const GAZELLE := "gazelle"
const GROUSE := "grouse"
const CATFISH := "catfish"
const HARE := "hare"
const WOLF := "wolf"

## Party mission -> its painting. An envoy is drawn as scouts are.
const PARTIES := {"trade": TRADE_PARTY, "scout": SCOUTING_PARTY, "envoy": SCOUTING_PARTY}

## Focus y of a file not listed in `FOCUS`.
const FOCUS_DEFAULT := 0.55
## Focus y per file where the default does not serve; an animal's stands it whole in the strip.
const FOCUS := {
	CAMP: 0.47, VILLAGE: 0.47, MOUNTAIN: 0.48,
	HILLS: 0.50, CONTINENTAL_SHELF: 0.50, KARST_CAVERN_MOUTH: 0.50, SHEEP_PEN: 0.51,
	STEPPE: 0.52, TAIGA: 0.52, TRADE_PARTY: 0.52, SCOUTING_PARTY: 0.47, ASH_PLAIN: 0.52, CITY: 0.56,
	PEN: 0.58, RIVAL: 0.58, SNOW: 0.58, DESERT: 0.58, TIDAL_FLAT: 0.58, SALT_FLAT: 0.58,
	HIGH_PLATEAU: 0.58, IMPACT_CRATER_FIELD: 0.58, AUROCHS: 0.59, BOAR: 0.59, GUARD: 0.59,
	SHEEP: 0.60, HORSE: 0.60, GAZELLE: 0.60, IBEX: 0.60, HYDROTHERMAL_VENT_FIELD: 0.60,
	RIVER_DELTA: 0.60, FLOODPLAIN: 0.60, ROCKY_REG: 0.60, OASIS_BASIN: 0.60, TUNDRA: 0.60,
	CANYON_BADLANDS: 0.60, FUMAROLE_BASIN: 0.60, AQUIFER_CEILING: 0.60, NAVIGABLE_RIVER: 0.60,
	MAMMOTH: 0.62, MARSH: 0.62, PEAT_HEATH: 0.62, SEMI_ARID_SCRUB: 0.62, PERIGLACIAL_STEPPE: 0.62,
	SEASONAL_SNOWFIELD: 0.62, KARST_HIGHLAND: 0.62, BASALTIC_LAVA_FIELD: 0.62, EMMER_FIELD: 0.62,
	REINDEER: 0.64, SINKHOLE_FIELD: 0.64,
	DEER: 0.66, MARSH_GRAZER: 0.66, SEAL: 0.66,
	STEPPE_RUNNER: 0.68, CATFISH: 0.68, HARE: 0.68, GOAT: 0.68, CORAL_SHELF: 0.68, MANGROVE_SWAMP: 0.68,
	ELK: 0.70, WOLF: 0.70, RABBIT: 0.72,
	# Grouse sit at the very foot of their picture.
	GROUSE: 0.87,
}
## Paintings too bright to stand under the words as they are.
const SHADES := {SNOW: 0.75, SALT_FLAT: 0.7, SEASONAL_SNOWFIELD: 0.85, FUMAROLE_BASIN: 0.85}
## A settlement stage id to its picture; a stage not named here, or unknown, is a camp.
const STAGES := {"camp": CAMP, "village": VILLAGE, "town": CITY, "ward": CITY, "city": CITY}

const GROUND := "ground"
## terrain id -> the empty ground, and the picture of it being worked for each job that has one.
const TERRAIN := {
	0: {GROUND: SEA},  # deep_ocean
	1: {GROUND: CONTINENTAL_SHELF},  # continental_shelf
	2: {GROUND: LAKESIDE},  # inland_sea
	3: {GROUND: CORAL_SHELF},  # coral_shelf
	4: {GROUND: HYDROTHERMAL_VENT_FIELD},  # hydrothermal_vent_field
	5: {GROUND: TIDAL_FLAT},  # tidal_flat
	6: {GROUND: RIVER_DELTA, JOB_FARM: RIVER_GARDEN},  # river_delta
	7: {GROUND: MANGROVE_SWAMP},  # mangrove_swamp
	8: {GROUND: MARSH},  # freshwater_marsh
	9: {GROUND: FLOODPLAIN, JOB_FARM: RIVER_GARDEN},  # floodplain
	10: {GROUND: ALLUVIAL_PLAIN, JOB_FARM: EMMER_FIELD},  # alluvial_plain
	11: {GROUND: STEPPE, JOB_FARM: GARDEN},  # prairie_steppe
	12: {GROUND: FOREST, JOB_FARM: GARDEN},  # mixed_woodland
	13: {GROUND: TAIGA},  # boreal_taiga
	14: {GROUND: PEAT_HEATH},  # peat_heath
	15: {GROUND: DESERT},  # hot_desert_erg
	16: {GROUND: ROCKY_REG},  # rocky_reg
	17: {GROUND: SEMI_ARID_SCRUB},  # semi_arid_scrub
	18: {GROUND: SALT_FLAT},  # salt_flat
	19: {GROUND: OASIS_BASIN},  # oasis_basin
	20: {GROUND: TUNDRA},  # tundra
	21: {GROUND: PERIGLACIAL_STEPPE},  # periglacial_steppe
	22: {GROUND: SNOW},  # glacier
	23: {GROUND: SEASONAL_SNOWFIELD},  # seasonal_snowfield
	24: {GROUND: ROLLING_HILLS, JOB_QUARRY: HILLS, JOB_FARM: GARDEN},  # rolling_hills
	25: {GROUND: HIGH_PLATEAU, JOB_QUARRY: HILLS},  # high_plateau
	26: {GROUND: MOUNTAIN},  # alpine_mountain
	27: {GROUND: KARST_HIGHLAND, JOB_QUARRY: HILLS},  # karst_highland
	28: {GROUND: CANYON_BADLANDS},  # canyon_badlands
	29: {GROUND: VOLCANIC},  # active_volcano_slope
	30: {GROUND: BASALTIC_LAVA_FIELD},  # basaltic_lava_field
	31: {GROUND: ASH_PLAIN},  # ash_plain
	32: {GROUND: FUMAROLE_BASIN},  # fumarole_basin
	33: {GROUND: IMPACT_CRATER_FIELD},  # impact_crater_field
	34: {GROUND: KARST_CAVERN_MOUTH},  # karst_cavern_mouth
	35: {GROUND: SINKHOLE_FIELD},  # sinkhole_field
	36: {GROUND: AQUIFER_CEILING},  # aquifer_ceiling
	37: {GROUND: NAVIGABLE_RIVER},  # navigable_river
}
## When a hex has several worked jobs, the first of these with a picture shows.
const JOB_ORDER: Array[StringName] = [JOB_FARM, JOB_QUARRY]

## Species keys (`FoodIcons.species_key_for`) with a picture, wild and penned. A penned species with no pen
## picture wears its wild one.
const HERDS := {
	"sheep": SHEEP, "deer": DEER, "horse": HORSE, "mammoth": MAMMOTH, "reindeer": REINDEER, "elk": ELK,
	"steppe runner": STEPPE_RUNNER, "marsh grazer": MARSH_GRAZER, "fowl": FOWL, "rabbit": RABBIT,
	"goat": GOAT, "ibex": IBEX, "seal": SEAL, "gazelle": GAZELLE, "grouse": GROUSE, "catfish": CATFISH,
	"hare": HARE, "wolf": WOLF, "aurochs": AUROCHS, "boar": BOAR,
}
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
	var key := FoodIcons.species_key_for(species)
	var pen := _painting(String(PENS.get(key, ""))) if penned else {}
	return pen if not pen.is_empty() else _painting(String(HERDS.get(key, "")))


## A band or ward, the player's or another people's, by the settlement stage it is seen at.
static func for_band(stage_id: String) -> Dictionary:
	return _painting(String(STAGES.get(stage_id, CAMP)))


## A party by its mission; `{}` where it has none of its own, and the ground's stands.
static func for_party(mission: String) -> Dictionary:
	return _painting(String(PARTIES.get(mission, "")))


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
	return {PATH: path, FOCUS_Y: float(FOCUS.get(file, FOCUS_DEFAULT)), SHADE: float(SHADES.get(file, 1.0))}
