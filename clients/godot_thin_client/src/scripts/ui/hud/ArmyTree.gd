class_name ArmyTree

## **QUERIES OVER THE ORDER OF BATTLE** -- all-`static`, stateless. The `army` section is a flat list of
## unit dictionaries; every question the panel asks of the tree (who is above, who is below, who may a
## unit move under, which band it belongs to) is answered here from that list, passed in as a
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

## The units directly under `id`, in list (id) order.
static func children_of(units: Array, id: int) -> Array:
	var out: Array = []
	for unit in units:
		if int((unit as Dictionary).get(HudArmyVocab.UNIT_PARENT_KEY, HudArmyVocab.NO_UNIT)) == id:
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
				var kid_id := int((kid as Dictionary).get(HudArmyVocab.UNIT_ID_KEY, HudArmyVocab.NO_UNIT))
				if not found.has(kid_id):
					found[kid_id] = true
					next.append(kid_id)
		frontier = next
	return found

## The band a unit belongs to: its own when it names one, else the nearest ancestor's. -1 for none.
static func band_of(by_id: Dictionary, id: int) -> int:
	var guard := by_id.size()
	var cursor := id
	while guard > 0 and by_id.has(cursor):
		var unit: Dictionary = by_id[cursor]
		if bool(unit.get(HudArmyVocab.UNIT_HAS_BAND_KEY, false)):
			return int(unit.get(HudArmyVocab.UNIT_BAND_KEY, -1))
		cursor = int(unit.get(HudArmyVocab.UNIT_PARENT_KEY, HudArmyVocab.NO_UNIT))
		guard -= 1
	return -1

## The Band unit that holds `band_id`, or `{}`.
static func band_unit(units: Array, band_id: int) -> Dictionary:
	for unit in units:
		var entry: Dictionary = unit
		if String(entry.get(HudArmyVocab.UNIT_KIND_KEY, "")) == HudArmyVocab.KIND_BAND \
				and int(entry.get(HudArmyVocab.UNIT_BAND_KEY, -1)) == band_id:
			return entry
	return {}

## The Home guard of `band_id`, or `{}`.
static func home_unit(units: Array, band_id: int) -> Dictionary:
	for unit in units:
		var entry: Dictionary = unit
		if String(entry.get(HudArmyVocab.UNIT_KIND_KEY, "")) == HudArmyVocab.KIND_HOME \
				and int(entry.get(HudArmyVocab.UNIT_BAND_KEY, -1)) == band_id:
			return entry
	return {}

## Where a Drafted unit may be moved: its band's Band unit and the band's other Drafted units, never
## itself, its own descendants, or the unit it already sits under.
static func legal_parents(units: Array, unit: Dictionary) -> Array:
	var by_id := index(units)
	var id := int(unit.get(HudArmyVocab.UNIT_ID_KEY, HudArmyVocab.NO_UNIT))
	var band := band_of(by_id, id)
	var below := descendants(units, id)
	var current := int(unit.get(HudArmyVocab.UNIT_PARENT_KEY, HudArmyVocab.NO_UNIT))
	var out: Array = []
	for candidate in units:
		var entry: Dictionary = candidate
		var cid := int(entry.get(HudArmyVocab.UNIT_ID_KEY, HudArmyVocab.NO_UNIT))
		if cid == id or cid == current or below.has(cid):
			continue
		var kind := String(entry.get(HudArmyVocab.UNIT_KIND_KEY, ""))
		if kind != HudArmyVocab.KIND_BAND and kind != HudArmyVocab.KIND_DRAFTED:
			continue
		if band_of(by_id, cid) == band:
			out.append(entry)
	return out

static func level_mark(level: int) -> String:
	var marks: Array = HudArmyVocab.LEVEL_MARKS
	return String(marks[clampi(level, 0, marks.size() - 1)])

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

## Whether `unit` can be sent at a sighted army (`unit_attack`): a Drafted unit that holds nobody below it
## and is at home or away but not in a fight (marching, arrived or returning), or the Home guard with
## warriors at home. A unit fighting or awaiting a victory order is refused by the sim.
static func can_attack(units: Array, unit: Dictionary) -> bool:
	if int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)) <= 0:
		return false
	var status := String(unit.get(HudArmyVocab.UNIT_STATUS_KEY, HudArmyVocab.STATUS_HOME))
	match String(unit.get(HudArmyVocab.UNIT_KIND_KEY, "")):
		HudArmyVocab.KIND_HOME:
			return status == HudArmyVocab.STATUS_HOME
		HudArmyVocab.KIND_DRAFTED:
			if int(unit.get(HudArmyVocab.UNIT_BATTLE_KEY, 0)) != 0:
				return false
			if not children_of(units, int(unit.get(HudArmyVocab.UNIT_ID_KEY, 0))).is_empty():
				return false
			return [HudArmyVocab.STATUS_HOME, HudArmyVocab.STATUS_MARCHING, HudArmyVocab.STATUS_ARRIVED,
				HudArmyVocab.STATUS_RETURNING].has(status)
	return false

## Every unit of `units` that `can_attack`, in the list's order.
static func attack_candidates(units: Array) -> Array:
	var out: Array = []
	for unit in units:
		if can_attack(units, unit):
			out.append(unit)
	return out

## The units on one hex, for the selection card's roster: my own placed units (never the army root, which has no
## hex) and the sighted armies of other peoples. Each row is `{side, id, name, warriors, level_word, status,
## unit}` where `unit` is the source dictionary. The same rule the map's symbols draw by.
static func units_on_tile(units: Array, sighted: Array, x: int, y: int) -> Array:
	var rows: Array = []
	for unit_variant in units:
		var unit: Dictionary = unit_variant
		if String(unit.get(HudArmyVocab.UNIT_KIND_KEY, "")) == HudArmyVocab.KIND_ARMY:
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

## The unit whose Orders open when a row of `units_on_tile` is chosen: the unit itself, focused under its parent.
static func focus_target(units: Array, id: int) -> int:
	for unit in units:
		if int((unit as Dictionary).get(HudArmyVocab.UNIT_ID_KEY, 0)) == id:
			var parent := int((unit as Dictionary).get(HudArmyVocab.UNIT_PARENT_KEY, HudArmyVocab.NO_UNIT))
			return parent if parent != HudArmyVocab.NO_UNIT else id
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
