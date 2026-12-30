class_name TribeRoster
extends RefCounted

## **WHO IS IN A TRIBE, AND WHAT THE SWITCHER WALKS** — all-`static`, stateless (`.claude/rules/client/tribe-panel.md`).
## The tribe's identity is `tribe_id`; a band that carries one is a member, a band that carries none
## is its own subject. Every reader here takes the roster as a PARAMETER.

const SUBJECT_KIND := "kind"
const SUBJECT_BAND := "band"
const SUBJECT_TRIBE := "tribe"
const SUBJECT_BAND_DICT := "band_dict"
const SUBJECT_TRIBE_ID := "tribe_id"
const SUBJECT_NAME := "name"
const SUBJECT_MEMBERS := "members"
const SUBJECT_CITY := "city"
const SUBJECT_CITY_ID := "city_id"

static func tribe_id_of(band: Dictionary) -> int:
	return int(band.get(HudTribeVocab.KEY_TRIBE_ID, HudTribeVocab.NO_TRIBE))

static func is_member(band: Dictionary) -> bool:
	return tribe_id_of(band) != HudTribeVocab.NO_TRIBE and not bool(band.get("is_expedition", false))

static func city_id_of(band: Dictionary) -> int:
	return int(band.get(HudTribeVocab.KEY_CITY_ID, HudTribeVocab.NO_CITY))

## A ward: an own band of a city (`city_id` set). The city collapses its bands to one switcher entry.
static func is_ward(band: Dictionary) -> bool:
	return city_id_of(band) != HudTribeVocab.NO_CITY and not bool(band.get("is_expedition", false))

## The wards of one city, in the sim's order (`city_ward_bands`); a ward the list does not name follows in roster order.
static func wards(bands: Array, city_id: int) -> Array:
	var found: Array = []
	for band_variant in bands:
		if band_variant is Dictionary and is_ward(band_variant) and city_id_of(band_variant) == city_id:
			found.append(band_variant)
	if found.size() < 2:
		return found
	var order: Array = (found[0] as Dictionary).get(HudTribeVocab.KEY_CITY_WARD_BANDS, [])
	var ordered: Array = []
	for band_id_variant in order:
		for band in found:
			if int((band as Dictionary).get("band_id", -1)) == int(band_id_variant) and not ordered.has(band):
				ordered.append(band)
	for band in found:
		if not ordered.has(band):
			ordered.append(band)
	return ordered

## A band as a list names it: a ward reads `Greyfen ward`, any other band its own name.
static func band_label(band: Dictionary) -> String:
	var band_name := HudFormat.band_name(band)
	return HudTribeVocab.WARD_NAME_FORMAT % band_name if is_ward(band) else band_name

## A city as every screen writes it, `Velmar City`, composed from the wire's bare `city_name`.
static func city_title(city_name: String) -> String:
	return "" if city_name == "" else HudTribeVocab.CITY_LABEL_FORMAT % city_name

## A band named by its kind, for the panel title and the leader screens: `Greyfen ward`, `Rushford band`. A name
## that already says `band` (the id fallback) is left alone.
static func qualified_band_name(band: Dictionary) -> String:
	if is_ward(band):
		return band_label(band)
	var band_name := HudFormat.band_name(band)
	if band_name.to_lower().contains(HudTribeVocab.BAND_WORD):
		return band_name
	return HudTribeVocab.BAND_TITLE_FORMAT % band_name

## The wire's `tribe_name` without its ` tribe`: what `tribe_rename` takes.
static func bare_tribe_name(tribe_name: String) -> String:
	return tribe_name.trim_suffix(HudTribeVocab.TRIBE_NAME_SUFFIX)

## The own bands of one tribe that are NOT wards of a city (a city's tribe is shown as the city).
static func tribe_members_outside_city(bands: Array, tribe_id: int) -> Array:
	var out: Array = []
	for band in members(bands, tribe_id):
		if not is_ward(band):
			out.append(band)
	return out

## The own member bands of one tribe, in the order the sim lists them (`tribe_member_bands`, largest
## first); a member the list does not name follows in roster order.
static func members(bands: Array, tribe_id: int) -> Array:
	var found: Array = []
	for band_variant in bands:
		if band_variant is Dictionary and is_member(band_variant) \
				and tribe_id_of(band_variant) == tribe_id:
			found.append(band_variant)
	if found.size() < 2:
		return found
	var order: Array = (found[0] as Dictionary).get(HudTribeVocab.KEY_MEMBER_BANDS, [])
	var ordered: Array = []
	for band_id_variant in order:
		for band in found:
			if int((band as Dictionary).get("band_id", -1)) == int(band_id_variant) \
					and not ordered.has(band):
				ordered.append(band)
	for band in found:
		if not ordered.has(band):
			ordered.append(band)
	return ordered

## One entry per top-level subject, in player-band order: a band in no tribe is its own entry; a tribe
## is one entry at the position of its first member band.
static func subjects(bands: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var seen: Dictionary = {}
	var seen_cities: Dictionary = {}
	for band_variant in bands:
		if not (band_variant is Dictionary):
			continue
		var band: Dictionary = band_variant
		if bool(band.get("is_expedition", false)):
			continue
		if is_ward(band):
			var city_id := city_id_of(band)
			if seen_cities.has(city_id):
				continue
			seen_cities[city_id] = true
			out.append({SUBJECT_KIND: SUBJECT_CITY, SUBJECT_CITY_ID: city_id,
				SUBJECT_TRIBE_ID: tribe_id_of(band),
				SUBJECT_NAME: city_title(String(band.get(HudTribeVocab.KEY_CITY_NAME, ""))),
				SUBJECT_MEMBERS: wards(bands, city_id)})
			continue
		if not is_member(band):
			out.append({SUBJECT_KIND: SUBJECT_BAND, SUBJECT_BAND_DICT: band})
			continue
		var tribe_id := tribe_id_of(band)
		if seen.has(tribe_id):
			continue
		seen[tribe_id] = true
		out.append({SUBJECT_KIND: SUBJECT_TRIBE, SUBJECT_TRIBE_ID: tribe_id,
			SUBJECT_NAME: String(band.get(HudTribeVocab.KEY_TRIBE_NAME, "")),
			SUBJECT_MEMBERS: tribe_members_outside_city(bands, tribe_id)})
	return out

## The unit keys `faction_units` adds to a subject.
const UNIT_ID := "unit_id"

## **THE FACTION PAGE'S TOP LEVEL**: one unit per top-level government - each city, then each tribe not in a city, then each
## band in neither - every group by name. A unit is a subject (`kind`, `name`, `members`) plus `unit_id` (the city id, the tribe
## id, or the band id). A nation (#858) is one more kind above `city`, its members the cities - the walk below it is the same.
static func faction_units(bands: Array) -> Array[Dictionary]:
	var cities: Array[Dictionary] = []
	var tribes: Array[Dictionary] = []
	var lone: Array[Dictionary] = []
	for subject in subjects(bands):
		var unit: Dictionary = subject.duplicate()
		match String(unit[SUBJECT_KIND]):
			SUBJECT_CITY:
				unit[UNIT_ID] = int(unit[SUBJECT_CITY_ID])
				cities.append(unit)
			SUBJECT_TRIBE:
				unit[UNIT_ID] = int(unit[SUBJECT_TRIBE_ID])
				tribes.append(unit)
			_:
				var band: Dictionary = unit[SUBJECT_BAND_DICT]
				unit[UNIT_ID] = int(band.get("band_id", -1))
				unit[SUBJECT_NAME] = HudFormat.band_name(band)
				unit[SUBJECT_MEMBERS] = [band]
				lone.append(unit)
	var by_name := func(a: Dictionary, b: Dictionary) -> bool:
		return String(a[SUBJECT_NAME]).naturalnocasecmp_to(String(b[SUBJECT_NAME])) < 0
	cities.sort_custom(by_name)
	tribes.sort_custom(by_name)
	lone.sort_custom(by_name)
	var out: Array[Dictionary] = []
	out.append_array(cities)
	out.append_array(tribes)
	out.append_array(lone)
	return out

## The tribe a subject stands for: a tribe's own, a city's (its bands ARE its tribe), else none.
static func subject_tribe_id(subject: Dictionary) -> int:
	return int(subject.get(SUBJECT_TRIBE_ID, HudTribeVocab.NO_TRIBE))

static func subject_index_of_band(subject_list: Array, band_entity: int) -> int:
	for i in range(subject_list.size()):
		var subject: Dictionary = subject_list[i]
		match String(subject[SUBJECT_KIND]):
			SUBJECT_BAND:
				if int((subject[SUBJECT_BAND_DICT] as Dictionary).get("entity", -1)) == band_entity:
					return i
			SUBJECT_CITY:
				for ward in subject[SUBJECT_MEMBERS]:
					if int((ward as Dictionary).get("entity", -1)) == band_entity:
						return i
	return -1

## The subject standing for a tribe: the tribe's own entry, or the city whose tribe it is.
static func subject_index_of_tribe(subject_list: Array, tribe_id: int) -> int:
	for i in range(subject_list.size()):
		var subject: Dictionary = subject_list[i]
		if String(subject[SUBJECT_KIND]) != SUBJECT_BAND and subject_tribe_id(subject) == tribe_id \
				and tribe_id != HudTribeVocab.NO_TRIBE:
			return i
	return -1

static func subject_index_of_city(subject_list: Array, city_id: int) -> int:
	for i in range(subject_list.size()):
		var subject: Dictionary = subject_list[i]
		if String(subject[SUBJECT_KIND]) == SUBJECT_CITY and int(subject[SUBJECT_CITY_ID]) == city_id:
			return i
	return -1

## The band a tribe-addressed command names: the first member in the sim's order.
static func address_band(member_list: Array) -> Dictionary:
	return member_list[0] if not member_list.is_empty() and member_list[0] is Dictionary else {}

## `{band_id: name}` for a tribe's members.
static func names_by_band_id(member_list: Array, name_of: Callable) -> Dictionary:
	var names: Dictionary = {}
	for band in member_list:
		names[int((band as Dictionary).get("band_id", -1))] = String(name_of.call(band))
	return names

## The gathering place, `Vector2i(-1, -1)` when the tribe has no shared anchor.
static func gathering_place(member_list: Array) -> Vector2i:
	for band in member_list:
		if bool((band as Dictionary).get(HudTribeVocab.KEY_HAS_ANCHOR, false)):
			return Vector2i(int((band as Dictionary).get(HudTribeVocab.KEY_ANCHOR_X, -1)),
				int((band as Dictionary).get(HudTribeVocab.KEY_ANCHOR_Y, -1)))
	return Vector2i(-1, -1)

## The ceiling the tribe's levy stands at (every member publishes the same one).
static func levy_ceiling(member_list: Array) -> int:
	if member_list.is_empty():
		return HudTribeVocab.LEVY_NOT_IN_TRIBE
	return int((member_list[0] as Dictionary).get(HudTribeVocab.KEY_LEVY_CEILING, 0))

## A tribe's name, read off a member band of `bands` (`tribe_name`); `fallback` when none carries it.
static func tribe_name_of(bands: Array, tribe_id: int, fallback: String) -> String:
	for band in bands:
		if band is Dictionary and tribe_id_of(band) == tribe_id and String((band as Dictionary).get(HudTribeVocab.KEY_TRIBE_NAME, "")) != "":
			return String((band as Dictionary).get(HudTribeVocab.KEY_TRIBE_NAME, ""))
	return fallback

## The tribe's shared works, as published on the first member.
static func works(member_list: Array) -> Array:
	if member_list.is_empty():
		return []
	var raw: Variant = (member_list[0] as Dictionary).get(HudTribeVocab.KEY_WORKS, [])
	return raw if raw is Array else []

## A band's hands split three ways for the tribe page's crew bar: `{home, tribe, idle}` plus the row counts
## `{jobs, tribe_rows}`. **THE TOTAL IS THE BAND'S OWN PEOPLE SPLIT** (`people_split`: working + idle - the same split
## its People bar draws), so builders, the bench and every hand not on a labor row are in it.
##
## `tribe` is the workers on `for_tribe` rows PLUS the builders on those rows' declared builds, plus the builders on
## this band's own road builds at a `route` entry of the tribe's shared works. A site's build crew is published on
## the SOURCE (`builders_staffed`), keyed the way the work board reads it - the patch by tile, the herd by id, the
## working by tile and material, the tile improvement by tile and branch, the band improvement by branch, the road by
## tile - and one source is counted once. A site crew can mix bands, so the builders are capped at this band's own
## (`builders_of`). `home` is the working hands less those; `idle` the split's. Standing roles are not jobs.
static func crew_split(labor: HudBandLaborState, band: Dictionary, works: Array = []) -> Dictionary:
	var split := labor.people_split(band)
	var working := int(split["working"])
	var idle := int(split["idle"])
	var tribe_workers := 0
	var jobs := 0
	var tribe_rows := 0
	var builders_by_source: Dictionary = {}
	for row_variant in HudBandLaborState.labor_assignments_of(band):
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		var kind := String(row.get(HudTribeVocab.ROW_KIND, "")).to_lower()
		if bool(row.get(HudTribeVocab.ROW_FOR_TRIBE, false)):
			tribe_workers += HudBandLaborState.staffed_total(row)
			tribe_rows += 1
			_note_row_builders(labor, band, row, kind, builders_by_source)
			continue
		if kind != HudConst.LABOR_KIND_SCOUT and kind != HudConst.LABOR_KIND_WARRIOR:
			jobs += 1
	var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
	for work_variant in works:
		if not (work_variant is Dictionary) \
				or String((work_variant as Dictionary).get(HudTribeVocab.WORK_BRANCH, "")) != HudTribeVocab.ROAD_BRANCH:
			continue
		var road := _road_at(labor, int((work_variant as Dictionary).get(HudTribeVocab.WORK_X, -1)),
			int((work_variant as Dictionary).get(HudTribeVocab.WORK_Y, -1)))
		if not road.is_empty() and HudRouteVocab.has_keeper(road) \
				and HudRouteVocab.keeper_band_id_of(road) == band_id:
			builders_by_source[_road_key(road)] = SourceForecast.build_crew_staffed(
				road, SourceForecast.BARE_SOURCE_PREFIX)
	var builders := 0
	for key in builders_by_source:
		builders += int(builders_by_source[key])
	builders = mini(builders, labor.builders_of(band))
	var tribe := mini(tribe_workers + builders, working)
	return {"home": working - tribe, "tribe": tribe, "idle": idle, "jobs": jobs, "tribe_rows": tribe_rows}

## Record the builders on the source a `for_tribe` row's declared build is on, once per source.
static func _note_row_builders(labor: HudBandLaborState, band: Dictionary, row: Dictionary, kind: String,
		out: Dictionary) -> void:
	var x := int(row.get("target_x", -1))
	var y := int(row.get("target_y", -1))
	var source: Dictionary = {}
	var key := ""
	match kind:
		SourceForecast.LABOR_KIND_FORAGE:
			source = labor.forage_patch_lookup().get(Vector2i(x, y), {})
			key = "forage:%d,%d" % [x, y]
		SourceForecast.LABOR_KIND_HUNT:
			var herd_id := String(row.get("fauna_id", ""))
			source = labor.find_world_herd(herd_id)
			key = "hunt:%s" % herd_id
		HudConst.LABOR_KIND_EXTRACT:
			var material := String(row.get("material", ""))
			source = labor.find_deposit(x, y, material)
			key = "extract:%d,%d:%s" % [x, y, material]
		HudConst.LABOR_KIND_TILE:
			var branch := String(row.get("branch", ""))
			source = labor.tile_improvement_at(x, y, branch)
			key = "tile:%d,%d:%s" % [x, y, branch]
		HudConst.LABOR_KIND_BAND:
			var band_branch := String(row.get("branch", ""))
			out["band:%s" % band_branch] = HudStorageVocab.band_builders_staffed(band, band_branch)
			return
		HudConst.LABOR_KIND_ROADWORK:
			source = _road_at(labor, x, y)
			key = _road_key(source) if not source.is_empty() else ""
	if key != "" and not source.is_empty():
		out[key] = SourceForecast.build_crew_staffed(source, SourceForecast.BARE_SOURCE_PREFIX)

static func _road_at(labor: HudBandLaborState, x: int, y: int) -> Dictionary:
	for road in labor.roads():
		if road is Dictionary and int((road as Dictionary).get("tile_x", -1)) == x \
				and int((road as Dictionary).get("tile_y", -1)) == y:
			return road
	return {}

static func _road_key(road: Dictionary) -> String:
	return "road:%d,%d" % [int(road.get("tile_x", -1)), int(road.get("tile_y", -1))]
