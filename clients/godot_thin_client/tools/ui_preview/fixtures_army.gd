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
const SPEARS := "spear"
const CLUBS := "club"
const KIND_SQUAD := "squad"
const KIND_UNIT := "unit"
const KIND_GUARD := "guard"

static func _item(item: String, requested: int, has: int, is_default: bool) -> Dictionary:
	return {"item": item, "requested": requested, "is_default": is_default, "has": has}

static func _unit(id: int, parent: int, kind: String, level: int, word: String, unit_name: String,
		leader: String, warriors: int, own_orders: bool, orders_from: int, requested: Array) -> Dictionary:
	var is_squad := kind == KIND_SQUAD
	return {
		"id": id, "parent": parent, "kind": kind, "level": level, "level_word": word, "name": unit_name,
		"leader": leader, "home_band": BAND_ID if is_squad else 0, "has_home_band": is_squad,
		"soldiers_want": warriors if is_squad else 0, "tribe": TRIBE_ID if kind == KIND_GUARD else 0,
		"has_tribe": kind == KIND_GUARD, "government": "tribe" if kind == KIND_GUARD else "",
		"warriors": warriors, "own_orders": own_orders, "orders_from": orders_from,
		"defence_share": 0.6, "front_order": "strike_hard", "pursue": false, "requested": requested,
		"status": "home", "target_band": 0, "target_name": "", "target_unit": 0, "x": 0, "y": 0,
		"food_turns": 0, "in_supply": false,
		"battle": 0, "morale": 1.0, "fatigue": 0.0, "routed": false,
		"fallen_last_battle": 0, "last_battle_turn": 0, "has_battle": false, "break_point": 0.5, "wounded": 0,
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

## The learned-size reading the chooser's root pane shows.
static func learning() -> Dictionary:
	return {"learned_level": 1, "learned_word": "Platoon", "next_word": "Company", "battles_fought": 1, "battles_to_next": 2}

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
