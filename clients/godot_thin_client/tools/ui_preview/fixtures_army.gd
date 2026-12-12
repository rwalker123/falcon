extends RefCounted

## Order-of-battle fixtures, shaped as the native decoder writes them (`dict/battles.rs`,
## `army_to_array`). Pure static data: the `order_of_battle` chapter feeds them to the real HUD.

const BAND_ID := 7
const ROOT := 1
const BAND_UNIT := 2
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

static func _item(item: String, requested: int, has: int, is_default: bool) -> Dictionary:
	return {"item": item, "requested": requested, "is_default": is_default, "has": has}

static func _unit(id: int, parent: int, kind: String, level: int, word: String, unit_name: String,
		leader: String, warriors: int, own_orders: bool, orders_from: int, requested: Array) -> Dictionary:
	return {
		"id": id, "parent": parent, "kind": kind, "level": level, "level_word": word, "name": unit_name,
		"leader": leader, "band": BAND_ID if kind != "army" else 0, "has_band": kind != "army" and kind != "drafted",
		"warriors": warriors, "own_orders": own_orders, "orders_from": orders_from,
		"defence_share": 0.6, "front_order": "strike_hard", "pursue": false, "requested": requested,
		"status": "home", "target_band": 0, "target_name": "", "food_turns": 0, "in_supply": false,
		"battle": 0, "morale": 1.0, "fatigue": 0.0, "routed": false,
	}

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

## The "March on…" picker's source (`HudBandLaborState.known_foreign_bands` shape).
static func march_targets() -> Array:
	return [{"band_id": 31, "label": "Cinderford"}, {"band_id": 44, "label": "Band near (12, 9)"}]

## One band with a drafted unit at home, one marching, one arrived out of supply, one returning.
static func marching() -> Array:
	return [
		_unit(ROOT, 0, "army", 2, "Company", "Company of the Reed", "Sorrel Vane", 38, true, ROOT, [_item(SPEARS, 30, 20, true)]),
		_unit(BAND_UNIT, ROOT, "band", 1, "Platoon", "Ashfell Platoon", "Brisk Ammon", 38, true, BAND_UNIT,
			[_item(SPEARS, 30, 20, true)]),
		_unit(HOME, BAND_UNIT, "home", 0, "Squad", "Home guard", "Tamsin Rook", 10, false, BAND_UNIT, [_item(SPEARS, 8, 8, true)]),
		_unit(4, BAND_UNIT, "drafted", 0, "Squad", "1st Squad", "Odo Fenn", 7, true, 4, [_item(SPEARS, 6, 6, true)]),
		away(_unit(5, BAND_UNIT, "drafted", 0, "Squad", "2nd Squad", "Wren Calder", 8, true, 5, [_item(SPEARS, 8, 8, true)]),
			"marching", 31, "Cinderford", 6),
		away(_unit(6, BAND_UNIT, "drafted", 0, "Squad", "3rd Squad", "Ilsa Dorne", 7, true, 6, [_item(SPEARS, 6, 3, true)]),
			"arrived", 44, "", 0),
		away(_unit(7, BAND_UNIT, "drafted", 0, "Squad", "4th Squad", "Fenwick Hale", 6, true, 7, [_item(SPEARS, 5, 5, true)]),
			"returning", 31, "Cinderford", 2),
	]

## The smallest army: the root, one band, its home guard and one drafted unit.
static func two_level() -> Array:
	return [
		_unit(ROOT, 0, "army", 2, "Company", "Company of the Reed", "Sorrel Vane", 18, true, ROOT, [_item(SPEARS, 14, 10, true)]),
		_unit(BAND_UNIT, ROOT, "band", 1, "Platoon", "Ashfell Platoon", "Brisk Ammon", 18, true, BAND_UNIT,
			[_item(SPEARS, 14, 10, true)]),
		_unit(HOME, BAND_UNIT, "home", 0, "Squad", "Home guard", "Tamsin Rook", 12, false, BAND_UNIT,
			[_item(SPEARS, 9, 8, true)]),
		_unit(4, BAND_UNIT, "drafted", 0, "Squad", "1st Squad", "Odo Fenn", 6, true, 4,
			[_item(SPEARS, 5, 2, false), _item(CLUBS, 1, 0, true)]),
	]

## A deep tree: six levels, with a platoon holding more squads than a box lists.
static func deep() -> Array:
	var units: Array = [
		_unit(ROOT, 0, "army", 5, "Army", "Army of the Reed", "Sorrel Vane", 160, true, ROOT, [_item(SPEARS, 120, 90, true)]),
		_unit(BAND_UNIT, ROOT, "band", 4, "Division", "Ashfell Division", "Brisk Ammon", 160, true, BAND_UNIT,
			[_item(SPEARS, 120, 90, true)]),
		_unit(HOME, BAND_UNIT, "home", 0, "Squad", "Home guard", "Tamsin Rook", 40, false, BAND_UNIT,
			[_item(SPEARS, 30, 30, true)]),
		_unit(REGIMENT, BAND_UNIT, "drafted", 3, "Regiment", "1st Regiment", "Wren Calder", 120, true, REGIMENT,
			[_item(SPEARS, 90, 60, false), _item(CLUBS, 6, 2, true)]),
		_unit(COMPANY_A, REGIMENT, "drafted", 2, "Company", "1st Company", "Ilsa Dorne", 80, false, BAND_UNIT,
			[_item(SPEARS, 60, 44, true)]),
		_unit(COMPANY_B, REGIMENT, "drafted", 2, "Company", "2nd Company", "Fenwick Hale", 30, true, COMPANY_B,
			[_item(SPEARS, 20, 16, true)]),
		_unit(PLATOON_A, COMPANY_A, "drafted", 1, "Platoon", "1st Platoon", "Maris Thorne", 60, false, BAND_UNIT,
			[_item(SPEARS, 45, 32, true)]),
		_unit(PLATOON_B, COMPANY_A, "drafted", 1, "Platoon", "2nd Platoon", "Cass Orrel", 20, false, BAND_UNIT,
			[_item(SPEARS, 15, 12, true)]),
		_unit(9, COMPANY_B, "drafted", 1, "Platoon", "3rd Platoon", "Hob Lindqvist", 30, false, BAND_UNIT,
			[_item(SPEARS, 20, 16, true)]),
	]
	for n in SQUADS:
		units.append(_unit(SQUAD_FIRST + n, PLATOON_A, "drafted", 0, "Squad", ["1st","2nd","3rd","4th","5th","6th"][n] + " Squad",
			["Aldous Reeve", "Perrin Moss", "Dessa Quill", "Joss Marrow", "Nell Ashby", "Tobin Kerr"][n], 10, false,
			BAND_UNIT, [_item(SPEARS, 8, 6, true)]))
	return units

## `units` with the named units made leaderless: the wire's empty leader name (units start without one;
## only a band's top unit is led by its chief).
static func leaderless(units: Array, ids: Array) -> Array:
	var out: Array = []
	for unit in units:
		var copy: Dictionary = (unit as Dictionary).duplicate()
		if ids.has(int(copy["id"])):
			copy["leader"] = ""
		out.append(copy)
	return out
