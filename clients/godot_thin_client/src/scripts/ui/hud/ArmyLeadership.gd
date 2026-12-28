class_name ArmyLeadership
extends RefCounted

## **ARMY LEADERS AND HEADQUARTERS, READ OFF THE ARMY SECTION** (#956, `.claude/rules/client/leaders.md`): all-`static`
## questions over the `army` rows and the `leaders` rows. NOTHING HERE COMPUTES range, reach or a percent: every such
## figure is a wire field or a `command_range` answer. What is derived is only which rows to read.

const V := preload("res://src/scripts/ui/hud/hud_leader_vocab.gd")
const REACH_IN := "in"
const REACH_FADING := "fading"
const REACH_OUT := "out"
## A box's range mark (`range_state`): every leader above gives all their help here, some do, none does.
const RANGE_ALL := "all"
const RANGE_SOME := "some"
const RANGE_NONE := "none"
const GOAL_CAMP := "camp"
const PROBLEM_UNIT := "unit"
const PROBLEM_TYPE := "type"

static func has_hq(unit: Dictionary) -> bool:
	return bool(unit.get("has_headquarters", false))

static func leader_id(unit: Dictionary) -> int:
	return int(unit.get("leader_id", V.NO_LEADER))

## A headquarters with a leader and no people, which gives nobody any help wherever they stand.
static func is_empty_hq(unit: Dictionary) -> bool:
	return has_hq(unit) and leader_id(unit) != V.NO_LEADER and int(unit.get("hq_people", 0)) <= 0

## Where a unit is: its headquarters for a unit that has one, else its own hex.
static func hex_of(unit: Dictionary) -> Vector2i:
	if has_hq(unit):
		return Vector2i(int(unit.get("hq_x", 0)), int(unit.get("hq_y", 0)))
	return Vector2i(int(unit.get("x", 0)), int(unit.get("y", 0)))

static func is_walking(unit: Dictionary) -> bool:
	if has_hq(unit):
		return int(unit.get("hq_turns_left", 0)) > 0
	return ArmyStation.is_walking(unit)

static func is_marching(unit: Dictionary) -> bool:
	return HudArmyVocab.is_away(unit)

static func in_battle(unit: Dictionary) -> bool:
	return int(unit.get(HudArmyVocab.UNIT_BATTLE_KEY, 0)) != 0

## Whether a headquarters stands in one of its camps (it is then part of the camp's symbol).
static func hq_in_camp(unit: Dictionary) -> bool:
	return String(unit.get("hq_goal_kind", GOAL_CAMP)) == GOAL_CAMP and int(unit.get("hq_turns_left", 0)) <= 0

## The leaders marching on the same hex as `unit`, itself excluded.
static func party(units: Array, unit: Dictionary) -> Array:
	var out: Array = []
	var at := hex_of(unit)
	for other in units:
		var entry: Dictionary = other
		if ArmyTree.id_of(entry) != ArmyTree.id_of(unit) and is_marching(entry) and leader_id(entry) != V.NO_LEADER \
				and hex_of(entry) == at:
			out.append(leader_id(entry))
	return out

## The hexes of the people's camps, as a set, from the player's resident bands.
static func camps(bands: Array) -> Dictionary:
	var out := {}
	for band in bands:
		out[SourceForecast.band_tile(band)] = true
	return out

## **AWAY FROM CAMP**, the sim's test (`leaders::check_move`): the unit's hex, a headquarters' own, is no camp of its
## people. Such a unit is taken only by a leader standing with it, and its leader stays with it.
static func is_off_camp(unit: Dictionary, camp_hexes: Dictionary) -> bool:
	return not camp_hexes.has(hex_of(unit))

## The leaders of the other units on `unit`'s hex who could step across: not walking and not in a battle.
static func beside(units: Array, unit: Dictionary) -> Array:
	var out: Array = []
	var at := hex_of(unit)
	for other in units:
		var entry: Dictionary = other
		if ArmyTree.id_of(entry) != ArmyTree.id_of(unit) and leader_id(entry) != V.NO_LEADER and hex_of(entry) == at \
				and not is_walking(entry) and not in_battle(entry):
			out.append(leader_id(entry))
	return out

## Whether nobody may take this post now.
static func is_fixed(units: Array, unit: Dictionary, camp_hexes: Dictionary) -> bool:
	if is_walking(unit) or in_battle(unit):
		return true
	if is_marching(unit):
		return leader_id(unit) != V.NO_LEADER or party(units, unit).is_empty()
	return is_off_camp(unit, camp_hexes) and beside(units, unit).is_empty()

## The soldier units at or under `id`.
static func soldiers_under(units: Array, id: int) -> Array:
	return ArmyTree.squads_under(units, id)

## The `helpers` rows of the leaders above `unit`, its own left out, nearest first.
static func rows_above(unit: Dictionary) -> Array:
	return (unit.get("helpers", []) as Array).filter(func(row):
		return int(row.get("unit", HudArmyVocab.NO_UNIT)) != ArmyTree.id_of(unit))

## How many of the leaders above `unit` give all their help where it stands (`RANGE_*`), `""` with nobody above it.
static func range_state(unit: Dictionary) -> String:
	var above := rows_above(unit)
	if above.is_empty():
		return ""
	var whole := above.filter(func(row): return String(row.get("reach", "")) == REACH_IN).size()
	if whole == above.size():
		return RANGE_ALL
	return RANGE_SOME if whole > 0 else RANGE_NONE

## The reach the headquarters of `hq_id` has to `unit`, a soldier unit or another headquarters; `""` = not above it.
static func reach_to(unit: Dictionary, hq_id: int) -> String:
	for row in rows_above(unit):
		if int(row.get("unit", HudArmyVocab.NO_UNIT)) == hq_id:
			return String(row.get("reach", REACH_OUT))
	return ""

## `{soldier unit id: reach}` of the help the headquarters of `hq_id` gives, off the units' own `helpers` rows.
static func reach_under(units: Array, hq_id: int) -> Dictionary:
	var out := {}
	for squad in soldiers_under(units, hq_id):
		for helper in squad.get("helpers", []):
			if int(helper.get("unit", HudArmyVocab.NO_UNIT)) == hq_id:
				out[ArmyTree.id_of(squad)] = String(helper.get("reach", REACH_OUT))
	return out

## `{in, fading, out}` counts of `reach_under`.
static func split(reach: Dictionary) -> Dictionary:
	var out := {REACH_IN: 0, REACH_FADING: 0, REACH_OUT: 0}
	for id in reach:
		out[reach[id]] = int(out.get(reach[id], 0)) + 1
	return out

## A soldier unit none of the staffed headquarters above it reaches whole. An empty one is a problem of its own.
static func is_out_of_range(unit: Dictionary, by_id: Dictionary) -> bool:
	if not ArmyTree.holds_soldiers(unit) or is_marching(unit):
		return false
	var staffed := rows_above(unit).filter(func(row):
		return not is_empty_hq(by_id.get(int(row.get("unit", HudArmyVocab.NO_UNIT)), {})))
	return not staffed.is_empty() and staffed.all(func(row): return String(row.get("reach", "")) != REACH_IN)

## Whose orders `unit` goes by: `{unit, leader_id}`, the unit they are set on and who leads it. Orders set on the
## people's box have no leader there, so the leader of the guard they reach first passes them on.
static func orders_giver(units: Array, unit: Dictionary) -> Dictionary:
	var by_id := ArmyTree.index(units)
	var source := unit
	if not bool(unit.get(HudArmyVocab.UNIT_OWN_ORDERS_KEY, false)):
		source = by_id.get(int(unit.get(HudArmyVocab.UNIT_ORDERS_FROM_KEY, HudArmyVocab.NO_UNIT)), unit)
	var giver := leader_id(source)
	if ArmyTree.is_root(source):
		for above in ArmyTree.chain_above(by_id, ArmyTree.id_of(unit)) + [unit]:
			if ArmyTree.kind_of(above) == HudArmyVocab.KIND_GUARD:
				giver = leader_id(above)
	return {"unit": source, "leader_id": giver}

static func is_top_headquarters(unit: Dictionary) -> bool:
	return ArmyTree.kind_of(unit) == HudArmyVocab.KIND_GUARD and has_hq(unit)

## Free Military Leaders, most experienced first.
static func free_military(leaders: Array) -> Array:
	return LeaderRules.pool(leaders).filter(func(l): return String(l[V.KEY_SPECIALTY]) == V.SPECIALTY_MILITARY)

static func at_headquarters(units: Array) -> int:
	var total := 0
	for unit in units:
		if has_hq(unit):
			total += int(unit.get("hq_people", 0))
	return total

static func leaders_in_army(units: Array) -> int:
	var total := 0
	for unit in units:
		if leader_id(unit) != V.NO_LEADER:
			total += 1
	return total

## The units with something wrong about their leader, `[{unit, type}]`: a post that lost its leader or a top
## headquarters without one (only while a Military Leader is free), units out of range, headquarters
## exposed, headquarters with nobody at them.
static func problems(units: Array, free_count: int) -> Array:
	var posts: Array = []
	var far: Array = []
	var exposed: Array = []
	var empty: Array = []
	var by_id := ArmyTree.index(units)
	for unit in units:
		var entry: Dictionary = unit
		if ArmyTree.is_root(entry) or ArmyTree.is_war_party(entry):
			continue
		if leader_id(entry) == V.NO_LEADER:
			if bool(entry.get("lost_leader", false)):
				posts.append({PROBLEM_UNIT: entry, PROBLEM_TYPE: V.PROBLEM_LOST})
			elif is_top_headquarters(entry) and not is_marching(entry) and free_count > 0:
				posts.append({PROBLEM_UNIT: entry, PROBLEM_TYPE: V.PROBLEM_NONE})
		elif bool(entry.get("hq_exposed", false)):
			exposed.append({PROBLEM_UNIT: entry, PROBLEM_TYPE: V.PROBLEM_EXPOSED})
		elif is_empty_hq(entry):
			empty.append({PROBLEM_UNIT: entry, PROBLEM_TYPE: V.PROBLEM_EMPTY})
		if is_out_of_range(entry, by_id):
			far.append({PROBLEM_UNIT: entry, PROBLEM_TYPE: V.PROBLEM_RANGE})
	return posts + empty + far + exposed

## The posts under `top` (itself included) with no leader whose unit is in camp, biggest first.
static func empty_posts(units: Array, top: int, camp_hexes: Dictionary) -> Array:
	var under := ArmyTree.descendants(units, top)
	under[top] = true
	var out: Array = units.filter(func(u):
		return under.has(ArmyTree.id_of(u)) and leader_id(u) == V.NO_LEADER and not is_marching(u) \
			and not is_walking(u) and not in_battle(u) and not is_off_camp(u, camp_hexes) \
			and not ArmyTree.is_war_party(u))
	out.sort_custom(func(a, b) -> bool:
		var la := int(a.get(HudArmyVocab.UNIT_LEVEL_KEY, 0))
		var lb := int(b.get(HudArmyVocab.UNIT_LEVEL_KEY, 0))
		return la > lb if la != lb else ArmyTree.id_of(a) < ArmyTree.id_of(b))
	return out

## The names above `id`, nearest first, the people's box left out.
static func path_names(units: Array, id: int) -> Array:
	var out: Array = []
	var chain := ArmyTree.chain_above(ArmyTree.index(units), id)
	chain.reverse()
	for unit in chain:
		if not ArmyTree.is_root(unit):
			out.append(String(unit.get(HudArmyVocab.UNIT_NAME_KEY, "")))
	return out

## The people's word for the smallest unit (the wire's level word of a Squad).
static func soldier_word(units: Array) -> String:
	return ArmyTree.squad_word(units, "")

## The unit's own title: `<name> headquarters` for a unit that has one.
static func title_of(unit: Dictionary) -> String:
	var name := String(unit.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	return V.headquarters_name(name) if has_hq(unit) else name

## A box's second line and marks: `{leader, era, sub, amber, within}`. The line is the problem or the leader's name,
## a soldier unit's percent, and `Out of range` / `marching` / `walking`; `within` is the reach the selected
## headquarters has to this box (`""` = none).
static func box_look(unit: Dictionary, leader: Dictionary, reach: String, problem: String, era: int) -> Dictionary:
	var out_of_range := reach != "" and reach != REACH_IN
	var tail := ""
	if out_of_range:
		tail = V.BOX_OUT_OF_RANGE
	elif is_marching(unit):
		tail = V.BOX_MARCHING
	elif is_walking(unit):
		tail = V.BOX_WALKING
	var head := V.UNIT_NO_LEADER if leader.is_empty() else String(leader.get(V.KEY_NAME, ""))
	if problem == V.PROBLEM_LOST:
		head = V.BOX_LOST
	elif problem == V.PROBLEM_EXPOSED:
		head = V.BOX_EXPOSED
	elif problem == V.PROBLEM_EMPTY:
		head = V.BOX_EMPTY
	var parts := PackedStringArray([head])
	var percent := roundi(float(unit.get("help_percent", 0.0)))
	if ArmyTree.holds_soldiers(unit) and tail == "" and percent > 0:
		parts.append(V.PERCENT_FORMAT % percent)
	if tail != "":
		parts.append(tail)
	if out_of_range and leader.is_empty():
		parts = PackedStringArray([tail])
	return {"leader": leader, "era": era, "sub": V.BOX_SEPARATOR.join(parts),
		"amber": out_of_range or (problem != "" and problem != V.PROBLEM_RANGE), "within": reach}
