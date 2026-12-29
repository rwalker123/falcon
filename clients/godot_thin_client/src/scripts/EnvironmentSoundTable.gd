extends RefCounted

## Which recording belongs to which ground and which animal, and how loud each sits in the mix. No
## `class_name`; `EnvironmentSound` preloads it. See `.claude/rules/client/environment-sound.md`.

const FOLDER := "res://assets/sound/"
const SUFFIX := ".mp3"

const PEOPLE := "fireside"

## The settlement stages (`settlement_stage_config.json`) that sound bigger than a fire: `PEOPLE` is the rest,
## and an army or a party.
const PEOPLE_BY_STAGE := {
	"village": "village",
	"town": "town",
	"city": "city",
}

## What people at work on a hex sound like, by the material they are taking. No row, no sound.
const WORK_BY_MATERIAL := {
	"wood": "cutting_wood",
	"stone": "breaking_stone",
}

## What a bench sounds like, by the craft of the recipe on it (`recipes.json`).
const BENCH_BY_CRAFT := {
	"knapping": "knapping",
	"tanning": "tanning",
	"bone_working": "bone_working",
	"woodworking": "woodworking",
	"weaving": "weaving",
}

## The ground under a biome, by its `terrain_config.json` name.
const LAND_BY_TERRAIN := {
	"deep_ocean": "sea",
	"continental_shelf": "sea",
	"inland_sea": "sea",
	"coral_shelf": "sea",
	"hydrothermal_vent_field": "sea",
	"tidal_flat": "sea",
	"river_delta": "marsh",
	"mangrove_swamp": "marsh",
	"freshwater_marsh": "marsh",
	"navigable_river": "river",
	"floodplain": "grass",
	"alluvial_plain": "grass",
	"prairie_steppe": "grass",
	"peat_heath": "grass",
	"semi_arid_scrub": "grass",
	"oasis_basin": "grass",
	"rolling_hills": "grass",
	"mixed_woodland": "forest",
	"boreal_taiga": "forest",
	"hot_desert_erg": "bare",
	"rocky_reg": "bare",
	"salt_flat": "bare",
	"tundra": "bare",
	"periglacial_steppe": "bare",
	"glacier": "bare",
	"seasonal_snowfield": "bare",
	"high_plateau": "bare",
	"alpine_mountain": "bare",
	"karst_highland": "bare",
	"canyon_badlands": "bare",
	"active_volcano_slope": "bare",
	"basaltic_lava_field": "bare",
	"ash_plain": "bare",
	"fumarole_basin": "bare",
	"impact_crater_field": "bare",
	"karst_cavern_mouth": "bare",
	"sinkhole_field": "bare",
	"aquifer_ceiling": "bare",
}

## Every loop, and its place in the mix (linear). The files are all equally loud. The steady hiss of wind
## and water tires the ear first, so those sit lowest.
const BED_GAIN := {
	"sea": 0.45,
	"river": 0.4,
	"grass": 0.4,
	"bare": 0.45,
	"forest": 0.6,
	"marsh": 0.55,
	PEOPLE: 0.7,
	"village": 0.75,
	"town": 0.8,
	"city": 0.85,
	"cutting_wood": 0.7,
	"breaking_stone": 0.55,
	"knapping": 0.5,
	"tanning": 0.5,
	"bone_working": 0.4,
	"woodworking": 0.5,
	"weaving": 0.45,
}

const TAKES := "takes"
const GAIN := "gain"
const QUIET_MIN := "quiet_min"
const QUIET_MAX := "quiet_max"

## An animal's calls, by its `FoodIcons.species_key_for` keyword: how many takes there are, how loud, and
## the seconds of quiet between two calls. A species with no row has no recording yet and is silent.
const CALLS := {
	"mammoth": {TAKES: 2, GAIN: 0.6, QUIET_MIN: 18.0, QUIET_MAX: 40.0},
	"wolf": {TAKES: 1, GAIN: 0.55, QUIET_MIN: 25.0, QUIET_MAX: 50.0},
	# A bull elk's bugle is a scream: softer and rarer than the rest.
	"elk": {TAKES: 2, GAIN: 0.3, QUIET_MIN: 30.0, QUIET_MAX: 60.0},
	"deer": {TAKES: 4, GAIN: 0.45, QUIET_MIN: 20.0, QUIET_MAX: 45.0},
	"boar": {TAKES: 4, GAIN: 0.5, QUIET_MIN: 14.0, QUIET_MAX: 32.0},
	"seal": {TAKES: 3, GAIN: 0.45, QUIET_MIN: 12.0, QUIET_MAX: 28.0},
	"horse": {TAKES: 3, GAIN: 0.5, QUIET_MIN: 14.0, QUIET_MAX: 32.0},
	"aurochs": {TAKES: 2, GAIN: 0.55, QUIET_MIN: 14.0, QUIET_MAX: 32.0},
	"sheep": {TAKES: 3, GAIN: 0.5, QUIET_MIN: 8.0, QUIET_MAX: 22.0},
	"goat": {TAKES: 3, GAIN: 0.5, QUIET_MIN: 8.0, QUIET_MAX: 22.0},
	"ibex": {TAKES: 3, GAIN: 0.4, QUIET_MIN: 14.0, QUIET_MAX: 32.0},
	"fowl": {TAKES: 2, GAIN: 0.45, QUIET_MIN: 12.0, QUIET_MAX: 28.0},
	"grouse": {TAKES: 4, GAIN: 0.4, QUIET_MIN: 14.0, QUIET_MAX: 32.0},
	"steppe runner": {TAKES: 3, GAIN: 0.45, QUIET_MIN: 14.0, QUIET_MAX: 32.0},
	"marsh grazer": {TAKES: 3, GAIN: 0.45, QUIET_MIN: 14.0, QUIET_MAX: 32.0},
}
## The animals whose files go by another name: species keyword -> file name.
const CALL_FILES := {
	"ibex": "goat",
	"fowl": "geese",
	"steppe runner": "steppe_runner",
	"marsh grazer": "marsh_grazer",
}


## The loop for a biome id, "" for ground with none (unexplored).
static func land_for(terrain_id: int) -> String:
	return String(LAND_BY_TERRAIN.get(TerrainDefinitions.get_names_dict().get(terrain_id, ""), ""))


static func people_for(stage: String) -> String:
	return String(PEOPLE_BY_STAGE.get(stage, PEOPLE))


static func bed_path(bed: String) -> String:
	return FOLDER + bed + SUFFIX


static func call_path(species: String, take: int) -> String:
	return "%s%s_%d%s" % [FOLDER, CALL_FILES.get(species, species), take, SUFFIX]
