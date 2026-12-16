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

## The Squad-like units STANDING at `band_id`'s camp (#983): `station_band` is that band and the unit is not walking to a
## new station. The station, never the home band: a unit stationed at another band defends THAT camp, and one walking
## defends none.
static func squads_of_band(units: Array, band_id: int) -> Array:
	var out: Array = []
	for unit in units:
		var entry: Dictionary = unit
		if holds_soldiers(entry) and stands_at(entry, band_id):
			out.append(entry)
	return out

## Whether `unit` stands at `band_id`'s camp: stationed there and not walking away from it or to another station.
static func stands_at(unit: Dictionary, band_id: int) -> bool:
	return bool(unit.get(HudArmyVocab.UNIT_HAS_STATION_KEY, false)) \
		and int(unit.get(HudArmyVocab.UNIT_WALK_TURNS_KEY, 0)) <= 0 \
		and int(unit.get(HudArmyVocab.UNIT_STATION_BAND_KEY, -1)) == band_id

## The own units at home on `band_id`'s camp: non-root units holding soldiers (leaves of the tree: a unit's `warriors` sums
## the units under it), STATIONED at that band and not walking (`stands_at`; #983 -- a unit stationed elsewhere is on that
## band's shield, a walking one on none), whose status is home
## (`HudArmyVocab.is_garrisoned`) -- the same units `units_on_tile` lists there. A unit sent out leaves the set and one back
## home joins it, from status alone.
static func home_guard_units(units: Array, band_id: int) -> Array:
	var out: Array = []
	for unit_variant in units:
		var unit: Dictionary = unit_variant
		if is_root(unit) or not HudArmyVocab.is_garrisoned(unit):
			continue
		# A guard that was asked for stays a guard when its soldiers are gone (its readiness is then CRITICAL); a unit that
		# stands none and wants none was never one.
		if int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)) <= 0 \
				and int(unit.get(HudArmyVocab.UNIT_SOLDIERS_WANT_KEY, 0)) <= 0:
			continue
		if not stands_at(unit, band_id):
			continue
		# A unit that holds others states their soldiers summed, so only the units at the bottom of the tree count.
		if not children_of(units, id_of(unit)).is_empty():
			continue
		out.append(unit)
	return out

## What a camp's shield states: `{level, readiness}` for the unit that holds everything at home there (the Armies row's
## rule: `common_ancestor` over the home units) and the readiness of those units, or `{}` when none is at home. `level` is
## that unit's size level (a mark from `HudArmyVocab.LEVEL_MARKS`); a common unit the tree does not know falls back to the
## first home unit's level.
static func home_guard(units: Array, band_id: int) -> Dictionary:
	var home := home_guard_units(units, band_id)
	if home.is_empty():
		return {}
	var ids: Array = []
	for unit in home:
		ids.append(id_of(unit))
	var focus: Dictionary = index(units).get(common_ancestor(units, ids), home[0])
	return {"level": int(focus.get(HudArmyVocab.UNIT_LEVEL_KEY, 0)), "readiness": readiness(home)}

## **ONE READINESS RULE** over a set of own units: `HudArmyVocab.READINESS_READY`, `_SHORT` or `_CRITICAL`.
## Staffing is the units' summed `warriors` over their summed `soldiers_want` (a want of 0 asks for nothing, so it is full,
## never a division by zero); equipment is the summed `min(has, requested)` over the summed `requested` across their
## equipment rows (no request is full); supply is the `in_supply` of every unit that is AWAY (`HudArmyVocab.is_away`): the sim
## states supply only for a unit on a march, so a unit at home arrives with `in_supply` false and eats from its band. READY
## needs both ratios at 1 and every away unit in supply; CRITICAL is either ratio under `HudArmyVocab.READINESS_CRITICAL_CUT`
## or any away unit out of supply; anything else is SHORT.
static func readiness(units: Array) -> int:
	var warriors := 0
	var want := 0
	var requested := 0
	var held := 0
	var in_supply := true
	for unit_variant in units:
		var unit: Dictionary = unit_variant
		warriors += int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))
		want += int(unit.get(HudArmyVocab.UNIT_SOLDIERS_WANT_KEY, 0))
		if HudArmyVocab.is_away(unit) and not bool(unit.get(HudArmyVocab.UNIT_IN_SUPPLY_KEY, true)):
			in_supply = false
		for row_variant in unit.get(HudArmyVocab.UNIT_REQUESTED_KEY, []):
			var row: Dictionary = row_variant
			var asked := int(row.get(HudArmyVocab.ITEM_REQUESTED_KEY, 0))
			requested += asked
			held += mini(int(row.get(HudArmyVocab.ITEM_HAS_KEY, 0)), asked)
	var staffing := float(warriors) / float(want) if want > 0 else 1.0
	var equipment := float(held) / float(requested) if requested > 0 else 1.0
	var cut := HudArmyVocab.READINESS_CRITICAL_CUT
	if not in_supply or staffing < cut or equipment < cut:
		return HudArmyVocab.READINESS_CRITICAL
	if staffing >= 1.0 and equipment >= 1.0:
		return HudArmyVocab.READINESS_READY
	return HudArmyVocab.READINESS_SHORT

## A readiness's fill colour (`-1`, no readiness stated, is the neutral ink).
static func readiness_color(level: int) -> Color:
	match level:
		HudArmyVocab.READINESS_READY:
			return HudStyle.HEALTHY
		HudArmyVocab.READINESS_SHORT:
			return HudStyle.WARN
		HudArmyVocab.READINESS_CRITICAL:
			return HudStyle.DANGER
	return HudStyle.INK_DIM

## One own unit's strength-bar length: its warriors over the soldiers it wants, clamped to 0..1 (a want of 0 is full).
static func staffing_share(unit: Dictionary) -> float:
	var want := int(unit.get(HudArmyVocab.UNIT_SOLDIERS_WANT_KEY, 0))
	if want <= 0:
		return 1.0
	return clampf(float(int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))) / float(want), 0.0, 1.0)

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
		HudArmyVocab.STATUS_RETURNING, HudArmyVocab.STATUS_ASSEMBLING].has(status)

## Every unit of `units` that `can_attack`, in the list's order.
static func attack_candidates(units: Array) -> Array:
	var out: Array = []
	for unit in units:
		if can_attack(units, unit):
			out.append(unit)
	return out

## A home guard whose soldiers are all gone but that was asked for (warriors 0, `soldiers_want` above 0): still a unit, so the
## tile panel lists it as its name and a count of 0 (the map gives it a red shield, `home_guard_units`). A unit standing none and
## wanting none was never a guard, and a unit out in the field with none left is not listed.
static func is_emptied_guard(unit: Dictionary) -> bool:
	return HudArmyVocab.is_garrisoned(unit) and int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)) <= 0 \
		and int(unit.get(HudArmyVocab.UNIT_SOLDIERS_WANT_KEY, 0)) > 0

## The units on one hex, for the selection card's roster: my own placed units (never the people's box, which has no
## hex) and the sighted armies of other peoples. Each row is `{side, id, name, warriors, level_word, status,
## unit}` where `unit` is the source dictionary. The same rule the map's symbols draw by.
## The sighted army IN SIGHT NOW standing on `tile`, `{}` for none. A last-seen ghost is never a target (the server
## refuses it, `not_sighted`). The ONE hit test behind every map pick that can take an army: March on... and
## the war party.
static func sighted_in_sight_at(sighted: Array, tile: Vector2i) -> Dictionary:
	for army_variant in sighted:
		var army: Dictionary = army_variant
		if bool(army.get("in_sight", true)) and int(army.get("x", -1)) == tile.x and int(army.get("y", -1)) == tile.y:
			return army
	return {}

static func units_on_tile(units: Array, sighted: Array, x: int, y: int) -> Array:
	var rows: Array = []
	for unit_variant in units:
		var unit: Dictionary = unit_variant
		if is_root(unit):
			continue
		if int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)) <= 0 and not is_emptied_guard(unit):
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
			"warriors": HudArmyVocab.sighted_high(sight), "warriors_low": HudArmyVocab.sighted_low(sight),
			"level_word": String(sight.get("level_word", "")), "status": "", "unit": sight})
	return rows

## An army row's identity: `"own"` for my people, `"other:<faction>"` for another's. There is one row per people on a
## hex, so this is the `id` the map's select-then-cycle (`MapView`'s `army` occupant kind) and `roster_occupant_selected`
## carry.
static func occupant_key(row: Dictionary) -> String:
	if String(row.get("side", "")) == HudArmyVocab.SIDE_OWN:
		return HudArmyVocab.OWN_ARMY_KEY
	return HudArmyVocab.OTHER_ARMY_KEY_PREFIX + str(int(row.get("faction", 0)))

## The lowest unit above (or equal to) every unit of `ids`, walking parent links: the unit one name stands for.
## `NO_UNIT` when `ids` is empty or the tree gives no common unit.
static func common_ancestor(units: Array, ids: Array) -> int:
	var by_id := index(units)
	var common: Array = []
	var first := true
	for id in ids:
		var path: Array = []
		for above in chain_above(by_id, int(id)):
			path.append(id_of(above))
		path.append(int(id))
		if first:
			common = path
			first = false
			continue
		var shared: Array = []
		for k in range(mini(common.size(), path.size())):
			if common[k] != path[k]:
				break
			shared.append(common[k])
		common = shared
	return int(common.back()) if not common.is_empty() else HudArmyVocab.NO_UNIT

## ONE ROW PER PEOPLE on a hex — the tile panel's army rows and the map's re-click stops, so membership is one rule
## (`units_on_tile`, grouped). Mine first, then the other peoples in the order they were sighted.
##
## Mine: `{side, key, id, name, label, warriors, count, status, leader, units}` — `id` is the common ancestor's unit id (what
## the order of battle opens on), `name` reads `<that unit's name>` or, when the ancestor is the people's
## box, `N units`. `status` is the status word every unit shares, else "".
## Another people's: `{side, key, id, faction, name, warriors, count, unit, sighted}` — `unit` is the FIRST sighted
## army's dictionary (the read-only card's subject), `sighted` all of them, `warriors` their summed size.
## `band_labels` (`{band_id: String}`) names the band a walking unit is bound for in my row's `status`.
static func armies_on_tile(units: Array, sighted: Array, x: int, y: int, band_labels: Dictionary = {}) -> Array:
	var rows: Array = []
	var own_rows: Array = []
	var by_faction: Dictionary = {}
	var faction_order: Array = []
	for row in units_on_tile(units, sighted, x, y):
		if String(row["side"]) == HudArmyVocab.SIDE_OWN:
			own_rows.append(row)
			continue
		var faction := int((row["unit"] as Dictionary).get(HudArmyVocab.SIGHTED_FACTION_KEY, 0))
		if not by_faction.has(faction):
			by_faction[faction] = []
			faction_order.append(faction)
		(by_faction[faction] as Array).append(row)
	if not own_rows.is_empty():
		var ids: Array = []
		var soldiers := 0
		var status := String((own_rows[0] as Dictionary)["status"])
		for row in own_rows:
			ids.append(int(row["id"]))
			soldiers += int(row["warriors"])
			if String(row["status"]) != status:
				status = ""
		var walking_lines: Array = []
		for row in own_rows:
			if ArmyStation.is_walking(row["unit"]):
				walking_lines.append(ArmyStation.walking_short(row["unit"], band_labels))
		if not walking_lines.is_empty():
			status = HudArmyVocab.STATION_WALKING_JOIN.join(walking_lines)
		var focus_id := common_ancestor(units, ids)
		var focus: Dictionary = index(units).get(focus_id, {})
		var label := String(focus.get(HudArmyVocab.UNIT_NAME_KEY, ""))
		if focus.is_empty() or is_root(focus):
			label = HudArmyVocab.OWN_ARMY_MANY_UNITS_FORMAT % own_rows.size()
		rows.append({"side": HudArmyVocab.SIDE_OWN, "key": HudArmyVocab.OWN_ARMY_KEY, "id": focus_id,
			"name": label, "label": label, "warriors": soldiers, "count": own_rows.size(),
			"status": status, "leader": String(focus.get(HudArmyVocab.UNIT_LEADER_KEY, "")), "units": own_rows})
	for faction in faction_order:
		var group: Array = by_faction[faction]
		var people := String(((group[0] as Dictionary)["unit"] as Dictionary).get(HudArmyVocab.SIGHTED_PEOPLE_KEY, "")).strip_edges()
		if people == "":
			people = HudArmyVocab.SIGHTED_CARD_PEOPLE_FALLBACK
		var total := 0
		var total_low := 0
		var sights: Array = []
		for row in group:
			total += int(row["warriors"])
			total_low += int(row["warriors_low"])
			sights.append(row["unit"])
		rows.append({"side": HudArmyVocab.SIDE_OTHER, "key": HudArmyVocab.OTHER_ARMY_KEY_PREFIX + str(faction),
			"faction": faction, "id": int((group[0] as Dictionary)["id"]),
			"name": HudArmyVocab.OTHER_ARMY_ROW_FORMAT % people, "warriors": total, "warriors_low": total_low, "count": group.size(),
			"unit": (group[0] as Dictionary)["unit"], "sighted": sights})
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
