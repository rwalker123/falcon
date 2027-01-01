class_name HudObjectVocab
extends RefCounted

## **Which picture a thing wears** in the bottom panel: `assets/objects/<family>_<id>.webp`, transparent.
## Data and a small cache like `HudPaintingVocab`. A key with no file wears its family's stand-in, and
## `known_keys` is every key the game can ask for, so a harness can list what is still missing.

const OBJECT_PATH_FORMAT := "res://assets/objects/%s.webp"
## Textures held at once; one is loaded when first asked for.
const CACHE_SIZE := 24

const FAMILY_PLANT := "plant"
const FAMILY_ANIMAL := "animal"
const FAMILY_DEPOSIT := "deposit"
const FAMILY_RUNG := "rung"
const FAMILY_PLACE := "place"
const FAMILY_PERSON := "person"
const FAMILY_GOODS := "goods"

## Family -> the key worn where a key of it has no file. A key outside these families stands on `STAND_IN`.
const STAND_INS := {
	FAMILY_PLANT: "plant_wild_emmer", FAMILY_ANIMAL: "animal_aurochs", FAMILY_DEPOSIT: "deposit_stone",
	FAMILY_RUNG: "rung_plant_tended", FAMILY_PLACE: "place_town", FAMILY_PERSON: "person_gather",
	FAMILY_GOODS: "goods_food", PARTY: PERSON_SCOUT,
}
const STAND_IN := "place_town"

const ARMY_OWN := "army_own"
const ARMY_RIVAL := "army_rival"
const PARTY := "party"
const BATTLE := "battle"
const SACRED := "rung_belief_gathering_ground"

const PERSON_SCOUT := "person_scout"
const PERSON_GATHER := "person_gather"
const PERSON_GATHER_2 := "person_gather_2"
const PERSON_GATHER_3 := "person_gather_3"
const PERSON_HUNT := "person_hunt"
const PERSON_HERD := "person_herd"
const PERSON_WOOD := "person_wood"
const PERSON_STONE := "person_stone"
const PERSON_BUILD := "person_build"
const PERSON_ROAD := "person_road"
const PERSON_HUNT_2 := "person_hunt_2"
const PERSON_HUNT_3 := "person_hunt_3"
const PERSON_HERD_2 := "person_herd_2"
const PERSON_HERD_3 := "person_herd_3"
const PERSON_WOOD_2 := "person_wood_2"
const PERSON_WOOD_3 := "person_wood_3"
const PERSON_STONE_2 := "person_stone_2"
const PERSON_STONE_3 := "person_stone_3"
const PERSON_ROAD_2 := "person_road_2"
const PERSON_CRAFT := "person_craft"
const PERSON_GUARD := "person_guard"
const PERSON_IDLE := "person_idle"
const PARTY_TRADE := "party_trade"
const PARTY_FOUND := "party_found"
const PLACE_CAMP := "place_camp"
const PLACE_TOWN := "place_town"
## The person doing a kind of work (`WorkOverlayModel.KIND_ID`); any other kind is a gatherer.
const KIND_PERSONS := {"wood": PERSON_WOOD, "stone": PERSON_STONE, "craft": PERSON_CRAFT,
	"build": PERSON_BUILD, "roads": PERSON_ROAD, "scout": PERSON_SCOUT, "trade": PARTY_TRADE,
	"idle": PERSON_IDLE}
## Each work's people, first to third: a crew never shows the same person twice.
const GATHER_CREW: Array[String] = [PERSON_GATHER, PERSON_GATHER_2, PERSON_GATHER_3]
const HUNT_CREW: Array[String] = [PERSON_HUNT, PERSON_HUNT_2, PERSON_HUNT_3]
const HERD_CREW: Array[String] = [PERSON_HERD, PERSON_HERD_2, PERSON_HERD_3]
const WOOD_CREW: Array[String] = [PERSON_WOOD, PERSON_WOOD_2, PERSON_WOOD_3]
const STONE_CREW: Array[String] = [PERSON_STONE, PERSON_STONE_2, PERSON_STONE_3]
const ROAD_CREW: Array[String] = [PERSON_ROAD, PERSON_ROAD_2]
## Who keeps a store: no one cutting.
const STORE_CREW: Array[String] = [PERSON_GATHER_3, PERSON_GATHER_2]
## A kneeling or crouching person stands lower, so that all look the same size.
const PERSON_HEIGHTS := {PERSON_STONE_2: 0.76, PERSON_HUNT_3: 0.90}
const CREW_MOST := 3
const PERSONS: Array[String] = [PERSON_GATHER, PERSON_GATHER_2, PERSON_GATHER_3, PERSON_HUNT, PERSON_HERD,
	PERSON_WOOD, PERSON_STONE, PERSON_BUILD, PERSON_ROAD, PERSON_SCOUT, PERSON_HUNT_2, PERSON_HUNT_3,
	PERSON_HERD_2, PERSON_HERD_3, PERSON_WOOD_2, PERSON_WOOD_3, PERSON_STONE_2, PERSON_STONE_3,
	PERSON_ROAD_2, PERSON_CRAFT, PERSON_GUARD, PERSON_IDLE]

const GOODS_FOOD := "goods_food"
const GOODS_MEAT := "goods_meat"
const FOOD_ACCOUNT := "food"

## `core_sim`'s rosters, which the harness check reads beside this table.
const FLORA_IDS: Array[String] = ["shellfish_beds", "reed_and_root", "wild_emmer", "seed_grasses", "hazel",
	"oak_mast", "berry_scrub", "pine_nut", "wild_tubers", "date_palm", "desert_gourd", "arctic_greens",
	"river_fish", "hay_grass", "cotton", "flax", "tobacco", "tea", "kelp", "sea_kale", "wild_rice", "cattail",
	"chestnut", "wild_orchard", "sunflower", "wild_pulses", "mesquite", "wild_fig", "cloudberry", "rock_tripe",
	"alpine_herbs", "cave_fungi", "grapevine"]
## `FoodIcons.species_key_for`'s keyword -> the fauna species id it names.
const FAUNA_BY_KEYWORD := {
	"mammoth": "mammoth", "steppe runner": "steppe_runner", "marsh grazer": "marsh_grazer", "deer": "deer",
	"boar": "boar", "rabbit": "rabbit", "fowl": "fowl", "aurochs": "aurochs", "goat": "crag_goat",
	"sheep": "wild_sheep", "reindeer": "reindeer", "horse": "wild_horse", "seal": "seal", "elk": "wild_elk",
	"ibex": "alpine_ibex", "gazelle": "gazelle", "grouse": "forest_grouse", "catfish": "river_fish",
	"hare": "snow_hare", "wolf": "wolf",
}
const DEPOSIT_MATERIALS: Array[String] = ["stone", "wood"]
## Ladder branch -> the rungs a thing can be drawn as.
const RUNG_IDS := {
	"plant": ["tended", "farm"], "animal": ["pastoral", "pen"],
	"route": ["path", "trail", "dirt_road", "paved_road"], "forestry": ["felling", "coppice"],
	"extraction": ["quarry"], "camp_stores": ["drying_rack"], "food_stores": ["storage_pit", "granary"],
	"goods_stores": ["storehouse"], "belief": ["gathering_ground", "monument"],
}
const STAGE_IDS: Array[String] = ["nomadic", "camp", "village", "town", "city"]
const GOODS_IDS: Array[String] = ["food", "meat", "fodder", "bone", "cordage", "fibre", "grape", "hide",
	"hurdles", "leather", "stone", "tea", "timber", "tobacco", "wood"]

static var _cache: Dictionary = {}


## The share of the row's people height that `key` stands at.
static func height_factor(key: String) -> float:
	return float(PERSON_HEIGHTS.get(key, 1.0))


static func key_of(family: String, id: String) -> String:
	return "%s_%s" % [family, id]


static func plant(species_id: String) -> String:
	return key_of(FAMILY_PLANT, species_id) if species_id != "" else String(STAND_INS[FAMILY_PLANT])


## `species` is the herd's label.
static func animal(species: String) -> String:
	var id := String(FAUNA_BY_KEYWORD.get(FoodIcons.species_key_for(species), ""))
	return key_of(FAMILY_ANIMAL, id) if id != "" else String(STAND_INS[FAMILY_ANIMAL])


static func deposit(material: String) -> String:
	return key_of(FAMILY_DEPOSIT, material)


## The rung a ladder's verb raises, as `[branch, rung id]`.
const VERB_RUNGS := {
	"cultivate": ["plant", "tended"], "sow": ["plant", "farm"], "tame": ["animal", "pastoral"],
	"corral": ["animal", "pen"], "grade": ["route", "dirt_road"], "pave": ["route", "paved_road"],
	"fell": ["forestry", "felling"], "coppice": ["forestry", "coppice"], "quarry": ["extraction", "quarry"],
	"rack": ["camp_stores", "drying_rack"], "dig": ["food_stores", "storage_pit"],
	"store": ["food_stores", "granary"], "stow": ["goods_stores", "storehouse"], "raise": ["belief", "monument"],
}


static func rung_of_verb(verb: String) -> String:
	var found: Array = VERB_RUNGS.get(verb, [])
	return rung(found[0], found[1]) if not found.is_empty() else ""


static func rung(branch: String, rung_id: String) -> String:
	return "%s_%s_%s" % [FAMILY_RUNG, branch, rung_id]


static func place(stage_id: String) -> String:
	return key_of(FAMILY_PLACE, stage_id) if stage_id != "" else STAND_IN


static func goods(account: String) -> String:
	return key_of(FAMILY_GOODS, account) if account != "" else GOODS_FOOD


static func stand_in(key: String) -> String:
	return String(STAND_INS.get(key.get_slice("_", 0), STAND_IN))


static func has_file(key: String) -> bool:
	return ResourceLoader.exists(OBJECT_PATH_FORMAT % key)


## The key whose file is drawn for `key`: its own, else its stand-in's.
static func resolve(key: String) -> String:
	if has_file(key):
		return key
	var other := stand_in(key)
	return other if has_file(other) else ""


## Every key the game can ask for.
static func known_keys() -> Array[String]:
	var out: Array[String] = []
	for id in FLORA_IDS:
		out.append(plant(id))
	for keyword: String in FAUNA_BY_KEYWORD:
		out.append(key_of(FAMILY_ANIMAL, String(FAUNA_BY_KEYWORD[keyword])))
	for material in DEPOSIT_MATERIALS:
		out.append(deposit(material))
	for branch: String in RUNG_IDS:
		for rung_id: String in RUNG_IDS[branch]:
			out.append(rung(branch, rung_id))
	for stage in STAGE_IDS:
		out.append(place(stage))
	out.append_array([ARMY_OWN, ARMY_RIVAL, BATTLE, PARTY_TRADE, PARTY_FOUND])
	out.append_array(PERSONS)
	for good in GOODS_IDS:
		out.append(goods(good))
	return out


## The picture for `key`, its family's stand-in where it has none, loaded on demand and kept while it is
## among the last `CACHE_SIZE` asked for. `null` only with no stand-in file at all.
static func texture(key: String) -> Texture2D:
	var path_key := resolve(key)
	if path_key == "":
		return null
	var held: Texture2D = _cache.get(path_key)
	if held != null:
		_cache.erase(path_key)
	else:
		held = load(OBJECT_PATH_FORMAT % path_key) as Texture2D
	_cache[path_key] = held
	while _cache.size() > CACHE_SIZE:
		_cache.erase(_cache.keys()[0])
	return held
