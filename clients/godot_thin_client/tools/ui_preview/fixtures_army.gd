extends RefCounted

## Order-of-battle fixtures, shaped as the native decoder writes them (`dict/battles.rs`, `army_to_array`):
## one tree, the people's box (`root`) above a tribe's guard (`guard`), its units (`unit`) and the Squads that hold
## the soldiers (`squad`; a guard still at Squad size is itself a `squad`-holding unit of kind `guard`).
## Pure static data: the `order_of_battle` chapter feeds them to the real HUD.

const BAND_ID := 7
const TRIBE_ID := 3
const ROOT := 1
## The tribe's guard (a Platoon here, so it has Squads under it).
const BAND_UNIT := 2
## A Squad at home on `BAND_ID`.
const HOME := 3
const REGIMENT := 4
const COMPANY_A := 5
const COMPANY_B := 6
const PLATOON_A := 7
const PLATOON_B := 8
const SQUAD_FIRST := 10
const SQUADS := 6
## A fixture soldier is worth this much Strength (a spear-armed soldier against a bare-handed person).
const STRENGTH_PER_SOLDIER := 3
const SPEARS := "spears"
const CLUBS := "club"
const KIND_SQUAD := "squad"
const KIND_UNIT := "unit"
const KIND_GUARD := "guard"

static func _item(item: String, requested: int, has: int, is_default: bool) -> Dictionary:
	return {"item": item, "requested": requested, "is_default": is_default, "has": has}

static func _unit(id: int, parent: int, kind: String, level: int, word: String, unit_name: String,
		leader: String, warriors: int, own_orders: bool, orders_from: int, requested: Array) -> Dictionary:
	var is_squad := kind == KIND_SQUAD
	# A unit that holds soldiers itself stands at its home band until told otherwise; a container leaves the keys 0.
	var stands := is_squad or (kind == KIND_GUARD and level == 0)
	return {
		"station_band": BAND_ID if stands else 0, "has_station": stands, "walking_to": 0, "walk_turns_left": 0,
		"id": id, "parent": parent, "kind": kind, "level": level, "level_word": word, "name": unit_name,
		"leader": leader, "home_band": BAND_ID if is_squad else 0, "has_home_band": is_squad,
		"soldiers_want": warriors if is_squad else 0, "tribe": TRIBE_ID if kind == KIND_GUARD else 0,
		"has_tribe": kind == KIND_GUARD, "government": "tribe" if kind == KIND_GUARD else "",
		"warriors": warriors, "own_orders": own_orders, "orders_from": orders_from,
		"defence_share": 0.6, "front_order": "strike_hard", "pursue": false, "requested": requested,
		"status": "home", "target_band": 0, "target_name": "", "target_unit": 0, "x": 0, "y": 0,
		"food_turns": 0, "in_supply": false,
		"battle": 0, "morale": 1.0, "fatigue": 0.0, "routed": false,
		"fallen_last_battle": 0, "strength_last_battle": 0, "last_battle_turn": 0, "has_battle": false, "break_point": 0.5, "wounded": 0,
		# Strength (soldiers on the roll, weapon-weighted) and Readiness, as `army_to_array` writes them (#1003).
		"strength": warriors * STRENGTH_PER_SOLDIER, "readiness": 1.0, "readiness_word": "fresh", "near_breaking": false,
	}

static func _root(warriors: int, requested: Array) -> Dictionary:
	return _unit(ROOT, 0, "root", 0, "", "The Reed people", "", warriors, true, ROOT, requested)

## `unit` marked away: `status`, the target and the food it carries.
static func away(unit: Dictionary, status: String, target_band: int, target_name: String, food_turns: int) -> Dictionary:
	var out := unit.duplicate()
	out["status"] = status
	out["target_band"] = target_band
	out["target_name"] = target_name
	out["food_turns"] = food_turns
	out["in_supply"] = food_turns > 0
	return out

## `unit` with its Readiness stated: the share, its word, the wounded on its row, its tiredness and whether it is near breaking.
static func readied(unit: Dictionary, readiness: float, word: String, wounded: int, fatigue: float, near_breaking: bool) -> Dictionary:
	var out := unit.duplicate()
	out["readiness"] = readiness
	out["readiness_word"] = word
	out["wounded"] = wounded
	out["fatigue"] = fatigue
	out["near_breaking"] = near_breaking
	return out

## `unit` in a battle: the battle id, its group's morale, mean fatigue and whether the group broke
## (the keys `army_to_array` writes; a unit out of battle carries `battle` 0, morale 1, fatigue 0).
static func in_battle(unit: Dictionary, battle: int, morale: float, fatigue: float, routed: bool) -> Dictionary:
	var out := unit.duplicate()
	out["battle"] = battle
	out["morale"] = morale
	out["fatigue"] = fatigue
	out["routed"] = routed
	return out

## The known foreign bands a march's map click resolves against (`HudBandLaborState.known_foreign_bands` shape).
const CINDERFORD_TILE := Vector2i(14, 6)
const EMPTY_TILE := Vector2i(2, 2)
static func march_targets() -> Array:
	return [{"band_id": 31, "label": "Cinderford", "tile": CINDERFORD_TILE},
		{"band_id": 44, "label": "Band near (12, 9)", "tile": Vector2i(12, 9)}]

## The sim levers `army_learning` publishes (opening values of `war.intel_weapons_tiles` / `intel_wounded_tiles` /
## `readiness_fresh_at` / `readiness_worn_at`).
const INTEL_WEAPONS_TILES := 2
const INTEL_WOUNDED_TILES := 1
const READINESS_FRESH_AT := 0.8
const READINESS_WORN_AT := 0.5
const NEAR_BREAKING_MORALE := 0.5

static func levers() -> Dictionary:
	return {"intel_weapons_tiles": INTEL_WEAPONS_TILES, "intel_wounded_tiles": INTEL_WOUNDED_TILES,
		"readiness_fresh_at": READINESS_FRESH_AT, "readiness_worn_at": READINESS_WORN_AT,
		"near_breaking_morale": NEAR_BREAKING_MORALE}

## The learned-size reading the chooser's root pane shows.
static func learning() -> Dictionary:
	var reading := {"learned_level": 1, "learned_word": "Platoon", "next_word": "Company", "battles_fought": 1, "battles_to_next": 2,
		"guard_cap_tribe": 1, "guard_cap_city": 2,
		"ladder": LADDER}
	reading.merge(levers())
	return reading

## One guard whose Squads are: at home, marching, arrived out of supply, returning.
static func marching() -> Array:
	return [
		_root(38, [_item(SPEARS, 30, 20, true)]),
		_unit(BAND_UNIT, ROOT, KIND_GUARD, 1, "Platoon", "Reed Guard", "Brisk Ammon", 38, true, BAND_UNIT,
			[_item(SPEARS, 30, 20, true)]),
		_unit(HOME, BAND_UNIT, KIND_SQUAD, 0, "Squad", "Ashfell Squad", "Tamsin Rook", 10, false, BAND_UNIT, [_item(SPEARS, 8, 8, true)]),
		_unit(4, BAND_UNIT, KIND_SQUAD, 0, "Squad", "1st Squad", "Odo Fenn", 7, true, 4, [_item(SPEARS, 6, 6, true)]),
		away(_unit(5, BAND_UNIT, KIND_SQUAD, 0, "Squad", "2nd Squad", "Wren Calder", 8, true, 5, [_item(SPEARS, 8, 8, true)]),
			"marching", 31, "Cinderford", 6),
		away(_unit(6, BAND_UNIT, KIND_SQUAD, 0, "Squad", "3rd Squad", "Ilsa Dorne", 7, true, 6, [_item(SPEARS, 6, 3, true)]),
			"arrived", 44, "", 0),
		away(_unit(7, BAND_UNIT, KIND_SQUAD, 0, "Squad", "4th Squad", "Fenwick Hale", 6, true, 7, [_item(SPEARS, 5, 5, true)]),
			"returning", 31, "Cinderford", 2),
	]

## The smallest tree: the people's box, one guard at Platoon size and its two Squads.
static func two_level() -> Array:
	return [
		_root(18, [_item(SPEARS, 14, 10, true)]),
		_unit(BAND_UNIT, ROOT, KIND_GUARD, 1, "Platoon", "Reed Guard", "Brisk Ammon", 18, true, BAND_UNIT,
			[_item(SPEARS, 14, 10, true)]),
		_unit(HOME, BAND_UNIT, KIND_SQUAD, 0, "Squad", "Ashfell Squad", "Tamsin Rook", 12, false, BAND_UNIT,
			[_item(SPEARS, 9, 8, true)]),
		_unit(4, BAND_UNIT, KIND_SQUAD, 0, "Squad", "1st Squad", "Odo Fenn", 6, true, 4,
			[_item(SPEARS, 5, 2, false), _item(CLUBS, 1, 0, true)]),
	]

## A broad, shallow tree: the guard holds six Squads side by side, too wide for the zone at full size but not so
## wide that scaled boxes fall under the minimum, so the Overview SCALES rather than outlines.
static func wide() -> Array:
	var units := two_level()
	for n in range(4):
		units.append(_unit(20 + n, BAND_UNIT, KIND_SQUAD, 0, "Squad", "Extra Squad %d" % (n + 1), "Hob Wyck", 6, false,
			BAND_UNIT, [_item(SPEARS, 5, 4, true)]))
	return units

## A deep tree: a Division guard over a Regiment, two Companies and Platoons, one Platoon holding more Squads than a
## box lists.
static func deep() -> Array:
	var units: Array = [
		_root(160, [_item(SPEARS, 120, 90, true)]),
		_unit(BAND_UNIT, ROOT, KIND_GUARD, 4, "Division", "Reed Guard", "Brisk Ammon", 160, true, BAND_UNIT,
			[_item(SPEARS, 120, 90, true)]),
		_unit(HOME, BAND_UNIT, KIND_SQUAD, 0, "Squad", "Ashfell Squad", "Tamsin Rook", 40, false, BAND_UNIT,
			[_item(SPEARS, 30, 30, true)]),
		_unit(REGIMENT, BAND_UNIT, KIND_UNIT, 3, "Regiment", "1st Regiment", "Wren Calder", 120, true, REGIMENT,
			[_item(SPEARS, 90, 60, false), _item(CLUBS, 6, 2, true)]),
		_unit(COMPANY_A, REGIMENT, KIND_UNIT, 2, "Company", "1st Company", "Ilsa Dorne", 80, false, BAND_UNIT,
			[_item(SPEARS, 60, 44, true)]),
		_unit(COMPANY_B, REGIMENT, KIND_UNIT, 2, "Company", "2nd Company", "Fenwick Hale", 30, true, COMPANY_B,
			[_item(SPEARS, 20, 16, true)]),
		_unit(PLATOON_A, COMPANY_A, KIND_UNIT, 1, "Platoon", "1st Platoon", "Maris Thorne", 60, false, BAND_UNIT,
			[_item(SPEARS, 45, 32, true)]),
		_unit(PLATOON_B, COMPANY_A, KIND_UNIT, 1, "Platoon", "2nd Platoon", "Cass Orrel", 20, false, BAND_UNIT,
			[_item(SPEARS, 15, 12, true)]),
		_unit(9, COMPANY_B, KIND_UNIT, 1, "Platoon", "3rd Platoon", "Hob Lindqvist", 30, false, BAND_UNIT,
			[_item(SPEARS, 20, 16, true)]),
	]
	for n in SQUADS:
		units.append(_unit(SQUAD_FIRST + n, PLATOON_A, KIND_SQUAD, 0, "Squad", ["1st","2nd","3rd","4th","5th","6th"][n] + " Squad",
			["Aldous Reeve", "Perrin Moss", "Dessa Quill", "Joss Marrow", "Nell Ashby", "Tobin Kerr"][n], 10, false,
			BAND_UNIT, [_item(SPEARS, 8, 6, true)]))
	return units

## `units` with the named units made leaderless: the wire's empty leader name (units start without one).
static func leaderless(units: Array, ids: Array) -> Array:
	var out: Array = []
	for unit in units:
		var copy: Dictionary = (unit as Dictionary).duplicate()
		if ids.has(int(copy["id"])):
			copy["leader"] = ""
		out.append(copy)
	return out

## A tribe that has learned only the smallest size: its guard IS one Squad of ten (a guard at Squad size holds
## soldiers itself), so its `+ New` slot is greyed until the Platoon is learned.
static func tribe_ten() -> Array:
	return [
		_root(10, [_item(SPEARS, 10, 10, true)]),
		_unit(BAND_UNIT, ROOT, KIND_GUARD, 0, "Squad", "Reed Guard", "Brisk Ammon", 10, true, BAND_UNIT,
			[_item(SPEARS, 10, 10, true)]),
	]

static func tribe_ten_learning() -> Dictionary:
	var reading := {"learned_level": 0, "learned_word": "Squad", "next_word": "Platoon", "battles_fought": 1, "battles_to_next": 2,
		"guard_cap_tribe": 1, "guard_cap_city": 2,
		"ladder": LADDER}
	reading.merge(levers())
	return reading

## The viewer's ladder as the wire carries it: every size word, index = level.
const LADDER := ["Ten", "Hundred", "Thousand", "Ten-thousand"]

const CITY_GUARD := 2
const CITY_SECOND := 3
const CITY_SQUAD_FIRST := 10

## A city's order of battle: a Hundred-size City Guard of three Squads (one marching, one short of spears) and a
## second army that is a lone Squad.
static func city_hundreds() -> Array:
	var units: Array = [
		_root(46, [_item(SPEARS, 40, 30, true)]),
		_unit(CITY_GUARD, ROOT, KIND_GUARD, 2, "Hundred", "City Guard", "Marshal Orla", 36, true, CITY_GUARD,
			[_item(SPEARS, 30, 22, true)]),
		_unit(CITY_SECOND, ROOT, KIND_GUARD, 0, "Squad", "Gate Watch", "Odo Fenn", 10, true, CITY_SECOND,
			[_item(SPEARS, 8, 8, true)]),
		_unit(CITY_SQUAD_FIRST, CITY_GUARD, KIND_SQUAD, 0, "Squad", "1st Squad", "Aldous Reeve", 12, false, CITY_GUARD,
			[_item(SPEARS, 10, 10, true)]),
		away(_unit(CITY_SQUAD_FIRST + 1, CITY_GUARD, KIND_SQUAD, 0, "Squad", "2nd Squad", "Perrin Moss", 12, false,
			CITY_GUARD, [_item(SPEARS, 10, 10, true)]), "marching", 31, "Cinderford", 6),
		_unit(CITY_SQUAD_FIRST + 2, CITY_GUARD, KIND_SQUAD, 0, "Squad", "3rd Squad", "Dessa Quill", 12, false, CITY_GUARD,
			[_item(SPEARS, 10, 2, true)]),
	]
	for unit in units:
		if unit["kind"] == KIND_GUARD:
			unit["government"] = "city"
	return units

static func city_learning() -> Dictionary:
	var reading := {"learned_level": 2, "learned_word": "Hundred", "next_word": "Thousand", "battles_fought": 4, "battles_to_next": 3,
		"guard_cap_tribe": 1, "guard_cap_city": 3,
		"ladder": LADDER}
	reading.merge(levers())
	return reading

const NATION_ARMIES := 5
const NATION_PLATOON_SQUADS := [3, 2, 2]
const NATION_ARMY_NAMES := ["Reed", "Ash", "Stone", "River", "Fen"]
const NATION_ORDINALS := ["st", "nd", "rd"]
## Every Nth Squad is short of spears / marching / arrived out of supply.
const NATION_SHORT_EVERY := 6
const NATION_MARCHING_EVERY := 5
const NATION_ARRIVED_EVERY := 11

## A nation-like tree: five armies, each a Company over three Platoons holding seven Squads (35 in all), some
## marching, some short of spears.
static func nation_large() -> Array:
	var units: Array = [_root(350, [_item(SPEARS, 300, 250, true)])]
	var next_id := 2
	var squad_n := 0
	for a in NATION_ARMIES:
		var army_id := next_id
		next_id += 1
		units.append(_unit(army_id, ROOT, KIND_GUARD, 2, "Company", "%s Army" % NATION_ARMY_NAMES[a],
			"General %d" % a, 70, true, army_id, [_item(SPEARS, 60, 50, true)]))
		for p in NATION_PLATOON_SQUADS.size():
			var platoon_id := next_id
			next_id += 1
			units.append(_unit(platoon_id, army_id, KIND_UNIT, 1, "Platoon", "%d%s Platoon" % [p + 1, NATION_ORDINALS[p]],
				"Capt. %d" % platoon_id, 10 * NATION_PLATOON_SQUADS[p], false, army_id, [_item(SPEARS, 20, 18, true)]))
			for s in NATION_PLATOON_SQUADS[p]:
				squad_n += 1
				var has := 3 if squad_n % NATION_SHORT_EVERY == 0 else 8
				var squad := _unit(next_id, platoon_id, KIND_SQUAD, 0, "Squad", "Squad %d" % squad_n,
					"Soldier %d" % squad_n, 10, false, army_id, [_item(SPEARS, 8, has, true)])
				if squad_n % NATION_MARCHING_EVERY == 0:
					squad = away(squad, "marching", 31, "Cinderford", 5)
				elif squad_n % NATION_ARRIVED_EVERY == 0:
					squad = away(squad, "arrived", 44, "", 0)
				units.append(squad)
				next_id += 1
	return units

static func nation_learning() -> Dictionary:
	var reading := {"learned_level": 3, "learned_word": "Regiment", "next_word": "Division", "battles_fought": 9, "battles_to_next": 5,
		"guard_cap_tribe": 2, "guard_cap_city": 3,
		"ladder": LADDER}
	reading.merge(levers())
	return reading

const GUARD_NAME := "Reedwater Guard"
const GUARD_SQUAD := 3
const GUARD_WANT := 8

## A tribe's guard at 0 soldiers that wants `GUARD_WANT`: a Platoon-size guard over its one empty Squad (the sim refills
## an empty guard with an empty Squad). The guard belongs to `tribe_id` so the tribe page finds it.
static func guard_empty(tribe_id: int) -> Array:
	var guard := _unit(BAND_UNIT, ROOT, KIND_GUARD, 1, "Platoon", GUARD_NAME, "", 0, true, BAND_UNIT, [])
	guard["tribe"] = tribe_id
	var squad := _unit(GUARD_SQUAD, BAND_UNIT, KIND_SQUAD, 0, "Squad", "1st Squad", "", 0, false, BAND_UNIT, [])
	squad["soldiers_want"] = GUARD_WANT
	return [_root(0, []), guard, squad]

## A FRESH guard: still at Squad size, 0 soldiers and wanting none yet.
static func guard_fresh(tribe_id: int) -> Array:
	var guard := _unit(BAND_UNIT, ROOT, KIND_GUARD, 0, "Squad", GUARD_NAME, "", 0, true, BAND_UNIT, [])
	guard["tribe"] = tribe_id
	return [_root(0, []), guard]
