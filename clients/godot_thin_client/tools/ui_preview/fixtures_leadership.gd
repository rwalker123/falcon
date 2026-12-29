extends RefCounted

## Army-leader fixtures (#956), shaped as the native decoder writes them: an `army` tree with headquarters, leader
## ids and helper rows, the `leaders` rows, and the `command_range` answers. Pure static data for the `leaders`
## chapter; every range and percent here is fixture wire data, not a rule.

const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const V := preload("res://src/scripts/ui/hud/hud_leader_vocab.gd")

const LEVEL_WORDS := ["Squad", "Platoon", "Company", "Battalion", "Brigade", "Division", "Corps", "Army"]
const CAMP_A := 9101
const CAMP_B := 9102
const CAMP_HEX_A := Vector2i(10, 10)
const CAMP_HEX_B := Vector2i(14, 10)
const FIELD_HEX := Vector2i(18, 8)
const ORDINALS := ["1st", "2nd", "3rd", "4th", "5th", "6th", "7th", "8th"]
const LEADER_NAMES := ["Harn Oakfist", "Tamsin Rook", "Wren Calder", "Ilsa Dorne", "Fenwick Hale", "Maris Thorne",
	"Cass Orrel", "Hob Lindqvist", "Aldous Reeve", "Perrin Moss", "Dessa Quill", "Joss Marrow", "Nell Ashby",
	"Tobin Kerr"]
## The fixture's command range by level, and the percent a helper of each level gives.
const RANGES := [0, 4, 6, 9, 12, 16, 20, 26]
const PERCENTS := [12, 9, 7, 5, 4, 3, 2, 2]
## The units the `command_range` answer says a headquarters' chosen leader would handle.
const ANSWER_UNITS := 5
## The shipped statistics as the `leaders` section sends them, and five made-up ones for the generic layout.
const STATISTICS := [
	{"id": "command", "name": "Command", "description": "Handles more units, and commands further."},
	{"id": "daring", "name": "Daring", "description": "Hits harder when attacking."},
	{"id": "steadiness", "name": "Steadiness", "description": "Holds longer when attacked."}]
const MADE_UP_STATISTICS := [
	{"id": "lore", "name": "Lore", "description": "Made-up one."},
	{"id": "thrift", "name": "Thrift", "description": "Made-up two."},
	{"id": "weather_eye", "name": "Weather eye", "description": "Made-up three."},
	{"id": "song", "name": "Song", "description": "Made-up four."},
	{"id": "husbandry_of_the_long_march", "name": "Marching", "description": "Made-up five."}]

## Give leader `id` a fill per statistic of `defs`, in order, and what they give as a unit's leader.
static func rate(leaders: Array, id: int, fills: Array, units: int, range_hexes: int, defs: Array = STATISTICS) -> void:
	var row: Dictionary = leaders[id - 1]
	row["statistics"] = range(mini(fills.size(), defs.size())).map(func(i):
		return {"id": defs[i]["id"], "fill": fills[i]})
	row["army"] = {"help": 0.0, "attacking": 0.0, "defending": 0.0, "hold": 0.0, "range_hexes": range_hexes,
		"units": units}

static func leader(id: int, name: String, experience: float, post_unit: int, home_unit: int,
		home_name: String) -> Dictionary:
	return {"id": id, "name": name, "specialty": "military", "specialty_word": "Military Leader",
		"experience": experience, "experience_by_kind": [{"specialty": "military", "specialty_word": "Military Leader",
			"points": experience, "help": 0.0, "help_at_home": 0.0}], "stage": "middle_aged", "statistics": [], "army": {},
		"home_kind": V.HOME_UNIT, "home_id": home_unit, "home_name": home_name,
		"post_kind": V.POST_UNIT if post_unit > 0 else V.POST_POOL, "post_id": post_unit, "post_name": "",
		"earned_turn": 1, "since_turn": 1}

static func _unit(id: int, parent: int, kind: String, level: int, name: String, warriors: int) -> Dictionary:
	var row := ArmyFx._unit(id, parent, kind, level, LEVEL_WORDS[level], name, "", warriors, true, id, [])
	row.merge({"leader_id": 0, "lost_leader": false, "shaken": false, "leader_points": 4.0, "leader_price": 10.0,
		"help_percent": 0.0, "helpers": [], "has_headquarters": false, "x": CAMP_HEX_A.x, "y": CAMP_HEX_A.y,
		"home_band": CAMP_A if level == 0 else 0, "station_band": CAMP_A if level == 0 else 0}, true)
	if level > 0:
		row.merge({"has_headquarters": true, "hq_people": 1 + level, "hq_want": 1 + level,
			"hq_x": CAMP_HEX_A.x, "hq_y": CAMP_HEX_A.y, "hq_goal_kind": "camp", "hq_goal_band": CAMP_A,
			"hq_goal_unit": 0, "hq_goal_x": CAMP_HEX_A.x, "hq_goal_y": CAMP_HEX_A.y, "hq_turns_left": 0,
			"command_range": RANGES[level], "command_medium": "Runners", "hq_exposed": false,
			"hq_enemy_distance": 0,
			"hq_enemy_near": false}, true)
	return row

## A people's army: one guard at `level`, each unit holding `shape[n]` units of the size below down to Squads.
## Ids run from 2 (the guard) upward in tree order.
static func tree(level: int, shape: Array) -> Array:
	var units: Array = [ArmyFx._root(0, [])]
	units[0].merge({"leader_id": 0, "has_headquarters": false, "helpers": []}, true)
	_grow(units, ArmyFx.ROOT, level, shape, "Reedwater Guard", "guard")
	var soldiers := 0
	for unit in units:
		if int(unit["level"]) == 0 and unit["kind"] != "root":
			soldiers += int(unit["warriors"])
	units[0]["warriors"] = soldiers
	return units

static func _grow(units: Array, parent: int, level: int, shape: Array, name: String, kind: String) -> int:
	var id := units.size() + 1
	var row := _unit(id, parent, kind, level, name, 8 + id % 5 if level == 0 else 0)
	units.append(row)
	if level == 0:
		return int(row["warriors"])
	var total := 0
	for n in range(int(shape[level - 1])):
		total += _grow(units, id, level - 1, shape, "%s %s" % [ORDINALS[n], LEVEL_WORDS[level - 1]],
			"squad" if level == 1 else "unit")
	row["warriors"] = total
	return total

static func _find(units: Array, id: int) -> Dictionary:
	for unit in units:
		if int(unit["id"]) == id:
			return unit
	return {}

static func ids_at(units: Array, level: int) -> Array:
	var out: Array = []
	for unit in units:
		if unit["kind"] != "root" and int(unit["level"]) == level:
			out.append(int(unit["id"]))
	return out

## Put leader `n` (1-based, also its id) in `unit`'s post, or in the pool with `unit` 0.
static func post(units: Array, leaders: Array, unit_id: int, experience: float, home_unit: int = 0) -> int:
	var id := leaders.size() + 1
	var name: String = LEADER_NAMES[(id - 1) % LEADER_NAMES.size()]
	if id > LEADER_NAMES.size():
		name += " %d" % id
	var home := unit_id if home_unit == 0 else home_unit
	leaders.append(leader(id, name, experience, unit_id, home, String(_find(units, home).get("name", ""))))
	if unit_id > 0:
		var row := _find(units, unit_id)
		row["leader_id"] = id
		row["leader"] = name
	return id

## Give every Squad its helper rows from the led units above it (nearest first) and its percent, and every
## headquarters the leaders above it at percent 0; a unit in `far` is outside the given unit's full help.
static func wire_helpers(units: Array, far: Dictionary = {}) -> void:
	for unit in units:
		if unit["kind"] == "root":
			continue
		var fights := int(unit["level"]) == 0
		var helpers: Array = []
		var total := 0.0
		var cursor: Dictionary = unit if fights else _find(units, int(unit["parent"]))
		while not cursor.is_empty() and cursor["kind"] != "root":
			if int(cursor["leader_id"]) != 0:
				var reach := "in"
				var percent: float = PERCENTS[int(cursor["level"])]
				var states: Dictionary = far.get(int(cursor["id"]), {})
				if states.has(int(unit["id"])):
					reach = String(states[int(unit["id"])])
					percent = percent * 0.5 if reach == "fading" else 0.0
				percent = percent if fights else 0.0
				helpers.append({"unit": int(cursor["id"]), "leader_id": int(cursor["leader_id"]), "percent": percent,
					"reach": reach})
				total += percent
			cursor = _find(units, int(cursor["parent"]))
		unit["helpers"] = helpers
		unit["help_percent"] = total

## Station a unit (and everything under it) at camp B, or march it to the field.
static func move_tree(units: Array, top: int, hex: Vector2i, marching: bool) -> void:
	var row := _find(units, top)
	row["x"] = hex.x
	row["y"] = hex.y
	if marching:
		row["status"] = "marching"
		row["target_name"] = "Cinderford"
		row["food_turns"] = 5
		row["in_supply"] = true
	else:
		row["station_band"] = CAMP_B if int(row["level"]) == 0 else 0
	if bool(row["has_headquarters"]):
		row["hq_x"] = hex.x
		row["hq_y"] = hex.y
		row["hq_goal_kind"] = "hex" if marching else "camp"
		row["hq_goal_band"] = 0 if marching else CAMP_B
	for unit in units:
		if int(unit["parent"]) == top and unit["kind"] != "root":
			move_tree(units, int(unit["id"]), hex, marching)

## The `command_range` answer for a unit of `units` asked from `(x, y)`.
static func answer(units: Array, ask: Dictionary) -> Dictionary:
	var row := _find(units, int(ask["unit"]))
	var reply := {"ok": true, "kind": "command_range", "range": 0, "full": [], "fading": [], "units_in": [],
		"units_fading": [], "units_out": [], "has_enemy": false, "enemy_distance": 0, "help_percent": 0.0, "turns_away": 0,
		"no_way": false}
	if row.is_empty():
		return reply
	var range_hexes := int(row.get("command_range", 0))
	if range_hexes == 0:
		reply["help_percent"] = PERCENTS[0]
		return reply
	reply["range"] = range_hexes
	reply["units_limit"] = ANSWER_UNITS
	var centre := Vector2i(int(ask["x"]), int(ask["y"]))
	reply["turns_away"] = SourceForecast.hex_distance_wrapped(int(row["x"]), int(row["y"]), centre.x, centre.y, 0, false)
	var drawn := mini(range_hexes, 3)
	for y in range(centre.y - drawn * 2, centre.y + drawn * 2 + 1):
		for x in range(centre.x - drawn * 2 - 1, centre.x + drawn * 2 + 2):
			var away := SourceForecast.hex_distance_wrapped(centre.x, centre.y, x, y, 0, false)
			if away <= drawn:
				reply["full"].append(Vector2i(x, y))
			elif away <= drawn * 2:
				reply["fading"].append(Vector2i(x, y))
	for unit in units:
		if unit["kind"] == "root" or int(unit["level"]) != 0 or not _under(units, unit, int(row["id"])):
			continue
		var away := SourceForecast.hex_distance_wrapped(centre.x, centre.y, int(unit["x"]), int(unit["y"]), 0, false)
		var list := "units_in" if away <= drawn else ("units_fading" if away <= drawn * 2 else "units_out")
		reply[list].append(int(unit["id"]))
	return reply

static func _under(units: Array, unit: Dictionary, top: int) -> bool:
	var cursor := unit
	while not cursor.is_empty():
		if int(cursor["id"]) == top:
			return true
		cursor = _find(units, int(cursor["parent"]))
	return false
