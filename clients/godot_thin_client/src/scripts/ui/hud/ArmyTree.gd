class_name ArmyTree

## **QUERIES OVER THE ORDER OF BATTLE** -- all-`static`, stateless. The `army` section is a flat list of
## unit dictionaries forming ONE tree: the people's box (`root`) over each government's guard, the guard
## over its units, down to Squads. Every question the panel asks of the tree (who is above, who is below,
## which Squads are in a guard, where may a unit move) is answered here from that list, passed in as a
## parameter. Nothing is cached: the list is tens of units and the panel rebuilds only when it changes.

static func index(units: Array) -> Dictionary:
	var by_id: Dictionary = {}
	for unit in units:
		by_id[int((unit as Dictionary).get(HudArmyVocab.UNIT_ID_KEY, HudArmyVocab.NO_UNIT))] = unit
	return by_id

static func root_id(units: Array) -> int:
	for unit in units:
		if int((unit as Dictionary).get(HudArmyVocab.UNIT_PARENT_KEY, HudArmyVocab.NO_UNIT)) == HudArmyVocab.NO_UNIT:
			return int((unit as Dictionary).get(HudArmyVocab.UNIT_ID_KEY, HudArmyVocab.NO_UNIT))
	return HudArmyVocab.NO_UNIT

static func kind_of(unit: Dictionary) -> String:
	return String(unit.get(HudArmyVocab.UNIT_KIND_KEY, ""))

static func id_of(unit: Dictionary) -> int:
	return int(unit.get(HudArmyVocab.UNIT_ID_KEY, HudArmyVocab.NO_UNIT))

static func is_root(unit: Dictionary) -> bool:
	return kind_of(unit) == HudArmyVocab.KIND_ROOT

## A war party is temporary and lives in the band's Parties tab, so the tree, the overview and the chooser skip it.
static func is_war_party(unit: Dictionary) -> bool:
	return kind_of(unit) == HudArmyVocab.KIND_WAR_PARTY

## Whether the unit itself holds soldiers: a Squad, or a guard still at Squad size (level 0).
static func holds_soldiers(unit: Dictionary) -> bool:
	return HudArmyVocab.KINDS_HOLDING_SOLDIERS.has(kind_of(unit)) \
		and int(unit.get(HudArmyVocab.UNIT_LEVEL_KEY, 0)) == HudArmyVocab.LEVEL_SQUAD

## The units directly under `id`, in list (id) order, war parties left out.
static func children_of(units: Array, id: int) -> Array:
	var out: Array = []
	for unit in units:
		if int((unit as Dictionary).get(HudArmyVocab.UNIT_PARENT_KEY, HudArmyVocab.NO_UNIT)) == id \
				and not is_war_party(unit):
			out.append(unit)
	return out

## The chain above `id`, root first, `id` itself excluded.
static func chain_above(by_id: Dictionary, id: int) -> Array:
	var chain: Array = []
	var guard := by_id.size()
	var cursor := id
	while guard > 0 and by_id.has(cursor):
		var parent := int((by_id[cursor] as Dictionary).get(HudArmyVocab.UNIT_PARENT_KEY, HudArmyVocab.NO_UNIT))
		if parent == HudArmyVocab.NO_UNIT or not by_id.has(parent):
			break
		chain.push_front(by_id[parent])
		cursor = parent
		guard -= 1
	return chain

## Every unit below `id`, as a set of ids (the unit itself excluded).
static func descendants(units: Array, id: int) -> Dictionary:
	var found: Dictionary = {}
	var frontier: Array = [id]
	while not frontier.is_empty():
		var next: Array = []
		for parent_id in frontier:
			for kid in children_of(units, int(parent_id)):
				var kid_id := id_of(kid)
				if not found.has(kid_id):
					found[kid_id] = true
					next.append(kid_id)
		frontier = next
	return found

## The band a Squad lives at: its own home band, else the nearest ancestor's. -1 for none.
static func band_of(by_id: Dictionary, id: int) -> int:
	var guard := by_id.size()
	var cursor := id
	while guard > 0 and by_id.has(cursor):
		var unit: Dictionary = by_id[cursor]
		if bool(unit.get(HudArmyVocab.UNIT_HAS_HOME_BAND_KEY, false)):
			return int(unit.get(HudArmyVocab.UNIT_HOME_BAND_KEY, -1))
		cursor = int(unit.get(HudArmyVocab.UNIT_PARENT_KEY, HudArmyVocab.NO_UNIT))
		guard -= 1
	return -1

## The guard `id` stands in (its own id for a guard itself): the unit directly under the root. `NO_UNIT` for the root.
static func guard_of(by_id: Dictionary, id: int) -> int:
	var guard := by_id.size()
	var cursor := id
	while guard > 0 and by_id.has(cursor):
		var parent := int((by_id[cursor] as Dictionary).get(HudArmyVocab.UNIT_PARENT_KEY, HudArmyVocab.NO_UNIT))
		if parent == HudArmyVocab.NO_UNIT:
			return HudArmyVocab.NO_UNIT
		if kind_of(by_id[cursor]) == HudArmyVocab.KIND_GUARD:
			return cursor
		cursor = parent
		guard -= 1
	return HudArmyVocab.NO_UNIT

## Every Squad-like unit (holds soldiers itself) at or below `id`, in list order. War parties are not Squads.
static func squads_under(units: Array, id: int) -> Array:
	var below := descendants(units, id)
	below[id] = true
	var out: Array = []
	for unit in units:
		if below.has(id_of(unit)) and holds_soldiers(unit):
			out.append(unit)
	return out

## The Squad-like unit at home on `band_id` (the camp's soldiers), or `{}`.
static func squads_of_band(units: Array, band_id: int) -> Array:
	var out: Array = []
	for unit in units:
		var entry: Dictionary = unit
		if holds_soldiers(entry) and bool(entry.get(HudArmyVocab.UNIT_HAS_HOME_BAND_KEY, false)) \
				and int(entry.get(HudArmyVocab.UNIT_HOME_BAND_KEY, -1)) == band_id:
			out.append(entry)
	return out

## **THE GUARD'S OWN SOLDIERS**: the `warriors` of the guard unit a government raised (`tribe` / `city` by its
## `government` word), read off the army section -- never summed from the bands' `levied_soldiers`, which counts
## what the bands gave and not what the guard holds. 0 when that government has no guard yet.
static func guard_soldiers(units: Array, government_id: int, government: String) -> int:
	return int(guard_unit(units, government_id, government).get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))

## **THE GUARD UNIT** a government raised: `{}` only in a sub-turn gap, since the sim keeps one for every tribe and city
## while it exists (it is never disbanded, and an empty one is refilled with an empty Squad).
static func guard_unit(units: Array, government_id: int, government: String) -> Dictionary:
	for unit_variant in units:
		var unit: Dictionary = unit_variant
		if kind_of(unit) == HudArmyVocab.KIND_GUARD and bool(unit.get(HudArmyVocab.UNIT_HAS_TRIBE_KEY, false)) \
				and int(unit.get(HudArmyVocab.UNIT_TRIBE_KEY, -1)) == government_id \
				and String(unit.get("government", "")) == government:
			return unit
	return {}

## The soldiers a guard is asked to hold: the sum of its Squads' `soldiers_want`.
static func guard_want(units: Array, guard: Dictionary) -> int:
	var total := 0
	for squad in squads_under(units, id_of(guard)):
		total += int((squad as Dictionary).get(HudArmyVocab.UNIT_SOLDIERS_WANT_KEY, 0))
	return total

## **WHERE THE GUARD LINK LANDS**: the guard's Squad when it is empty or holds exactly one (so the soldiers stepper is
## right there), else the guard itself.
static func guard_open_target(units: Array, guard: Dictionary) -> int:
	var squads := squads_under(units, id_of(guard))
	if squads.size() == 1 or (int(guard.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)) == 0 and not squads.is_empty()):
		return id_of(squads[0])
	return id_of(guard)

## The soldiers standing at `band_id`'s camp: its Squads that are home.
static func camp_soldiers(units: Array, band_id: int) -> int:
	var total := 0
	for squad in squads_of_band(units, band_id):
		if not HudArmyVocab.is_away(squad):
			total += int(squad.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))
	return total

## The size word one step below `unit`: its first child's word (every unit above a Squad keeps at least one child).
## `""` for a Squad, which has nothing below it.
static func below_word(units: Array, unit: Dictionary) -> String:
	for kid in children_of(units, id_of(unit)):
		return String((kid as Dictionary).get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, ""))
	return ""

## Whether `unit` may be given a new unit under it: anything above Squad size inside a guard.
static func can_make_below(units: Array, unit: Dictionary) -> bool:
	return int(unit.get(HudArmyVocab.UNIT_LEVEL_KEY, 0)) > HudArmyVocab.LEVEL_SQUAD \
		and [HudArmyVocab.KIND_GUARD, HudArmyVocab.KIND_UNIT].has(kind_of(unit)) \
		and below_word(units, unit) != ""

## Whether `unit` can be disbanded from the panel: a Squad or a unit that is not its parent's only child.
static func can_disband(units: Array, unit: Dictionary) -> bool:
	if not [HudArmyVocab.KIND_SQUAD, HudArmyVocab.KIND_UNIT].has(kind_of(unit)):
		return false
	var parent := int(unit.get(HudArmyVocab.UNIT_PARENT_KEY, HudArmyVocab.NO_UNIT))
	return children_of(units, parent).size() > 1

## Where a unit may be moved: a unit (or guard) one size up in the same guard, never its current parent.
static func legal_parents(units: Array, unit: Dictionary) -> Array:
	var by_id := index(units)
	var id := id_of(unit)
	var guard := guard_of(by_id, id)
	var below := descendants(units, id)
	var current := int(unit.get(HudArmyVocab.UNIT_PARENT_KEY, HudArmyVocab.NO_UNIT))
	var wanted_level := int(unit.get(HudArmyVocab.UNIT_LEVEL_KEY, 0)) + 1
	var out: Array = []
	if guard == HudArmyVocab.NO_UNIT:
		return out
	for candidate in units:
		var entry: Dictionary = candidate
		var cid := id_of(entry)
		if cid == id or cid == current or below.has(cid):
			continue
		if not [HudArmyVocab.KIND_GUARD, HudArmyVocab.KIND_UNIT].has(kind_of(entry)):
			continue
		if int(entry.get(HudArmyVocab.UNIT_LEVEL_KEY, 0)) == wanted_level and guard_of(by_id, cid) == guard:
			out.append(entry)
	return out

static func level_mark(level: int) -> String:
	var marks: Array = HudArmyVocab.LEVEL_MARKS
	return String(marks[clampi(level, 0, marks.size() - 1)])

## `10 of 28 soldiers` on a Squad whose want differs from what stands, else `10 soldiers`.
static func soldiers_text(unit: Dictionary) -> String:
	var standing := int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))
	var want := int(unit.get(HudArmyVocab.UNIT_SOLDIERS_WANT_KEY, standing))
	if holds_soldiers(unit) and want != standing:
		return HudArmyVocab.SOLDIERS_OF_FORMAT % [standing, want]
	return warriors_text(standing)

static func warriors_text(count: int) -> String:
	return HudArmyVocab.WARRIORS_ONE if count == 1 else HudArmyVocab.WARRIORS_FORMAT % count

## Two-letter initials from a name: the first letters of its first two words.
static func initials(name: String) -> String:
	var out := ""
	for word in name.split(" ", false):
		out += String(word).substr(0, 1).to_upper()
		if out.length() >= 2:
			break
	return out if out != "" else "?"

## How many of the root's Squads are out marching.
static func marching_squads(units: Array) -> Array:
	var out: Array = []
	for unit in units:
		if holds_soldiers(unit) and HudArmyVocab.is_away(unit):
			out.append(unit)
	return out

## The root's status line: `All at home`, or `1 Squad marching`.
static func root_status(units: Array, squad_word: String) -> String:
	var away := marching_squads(units).size()
	if away == 0:
		return HudArmyVocab.ALL_HOME_TEXT
	return HudArmyVocab.MARCHING_ONE_FORMAT % squad_word if away == 1 \
		else HudArmyVocab.MARCHING_MANY_FORMAT % [away, squad_word]

## The word of the smallest size (a Squad's `level_word`), read off any Squad in the list; `fallback` when none.
static func squad_word(units: Array, fallback: String) -> String:
	for unit in units:
		if holds_soldiers(unit) and not String((unit as Dictionary).get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, "")).is_empty():
			return String((unit as Dictionary).get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, ""))
	return fallback

## Whether `unit` can be sent at a sighted army (`unit_attack`): a Squad with soldiers that is at home or away but not in
## a fight (marching, arrived or returning). A unit fighting or awaiting a victory order is refused by the sim.
static func can_attack(_units: Array, unit: Dictionary) -> bool:
	if int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)) <= 0:
		return false
	if not holds_soldiers(unit) and kind_of(unit) != HudArmyVocab.KIND_WAR_PARTY:
		return false
	if int(unit.get(HudArmyVocab.UNIT_BATTLE_KEY, 0)) != 0:
		return false
	var status := String(unit.get(HudArmyVocab.UNIT_STATUS_KEY, HudArmyVocab.STATUS_HOME))
	return [HudArmyVocab.STATUS_HOME, HudArmyVocab.STATUS_MARCHING, HudArmyVocab.STATUS_ARRIVED,
		HudArmyVocab.STATUS_RETURNING].has(status)

## Every unit of `units` that `can_attack`, in the list's order.
static func attack_candidates(units: Array) -> Array:
	var out: Array = []
	for unit in units:
		if can_attack(units, unit):
			out.append(unit)
	return out

## The units on one hex, for the selection card's roster: my own placed units (never the people's box, which has no
## hex) and the sighted armies of other peoples. Each row is `{side, id, name, warriors, level_word, status,
## unit}` where `unit` is the source dictionary. The same rule the map's symbols draw by.
static func units_on_tile(units: Array, sighted: Array, x: int, y: int) -> Array:
	var rows: Array = []
	for unit_variant in units:
		var unit: Dictionary = unit_variant
		if is_root(unit):
			continue
		if int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)) <= 0:
			continue
		if int(unit.get("x", -1)) != x or int(unit.get("y", -1)) != y:
			continue
		rows.append({"side": HudArmyVocab.SIDE_OWN, "id": int(unit.get(HudArmyVocab.UNIT_ID_KEY, 0)),
			"name": String(unit.get(HudArmyVocab.UNIT_NAME_KEY, "")),
			"warriors": int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)),
			"level_word": String(unit.get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, "")),
			"status": String(unit.get(HudArmyVocab.UNIT_STATUS_KEY, HudArmyVocab.STATUS_HOME)),
			"unit": unit})
	for sight_variant in sighted:
		var sight: Dictionary = sight_variant
		if int(sight.get("x", -1)) != x or int(sight.get("y", -1)) != y:
			continue
		rows.append({"side": HudArmyVocab.SIDE_OTHER, "id": int(sight.get(HudArmyVocab.SIGHTED_UNIT_KEY, 0)),
			"name": String(sight.get(HudArmyVocab.SIGHTED_NAME_KEY, "")),
			"warriors": int(sight.get(HudArmyVocab.SIGHTED_SIZE_KEY, 0)),
			"level_word": String(sight.get("level_word", "")), "status": "", "unit": sight})
	return rows

## The unit the chart is centred on when `id` is chosen: a unit that holds others centres on itself, a Squad on its
## parent (so its box is on screen beside its siblings).
static func focus_target(units: Array, id: int) -> int:
	for unit in units:
		if id_of(unit) == id:
			var parent := int((unit as Dictionary).get(HudArmyVocab.UNIT_PARENT_KEY, HudArmyVocab.NO_UNIT))
			if holds_soldiers(unit) and parent != HudArmyVocab.NO_UNIT:
				return parent
			return id
	return id

## Turns since a sighted army was last in sight (0 while it is).
static func turns_ago(sight: Dictionary, turn: int) -> int:
	if bool(sight.get("in_sight", true)):
		return 0
	return maxi(turn - int(sight.get("last_seen_turn", turn)), 0)

## The compass word for the way from one hex to another ("east", "north-west"), `""` for the same hex.
static func compass_word(from: Vector2i, to: Vector2i) -> String:
	var delta := Vector2(to - from)
	if delta == Vector2.ZERO:
		return ""
	var octant := int(round(fposmod(atan2(delta.y, delta.x), TAU) / (TAU / 8.0))) % 8
	return HudArmyVocab.COMPASS_WORDS[octant]
