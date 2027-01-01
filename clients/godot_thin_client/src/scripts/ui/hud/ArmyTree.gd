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

## A war party is temporary (it also lives in the band's Parties tab), but it IS an army of the people's root: the tree,
## the overview and the chooser list it like any child, so a band in no tribe (no guard) still shows what it has out.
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
		# A guard that was asked for stays a guard when its soldiers are gone (its readiness is then Battered); a unit that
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
## rule: `common_ancestor` over the home units) and the readiness TIER of those units, or `{}` when none is at home. `level` is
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
	return {"level": int(focus.get(HudArmyVocab.UNIT_LEVEL_KEY, 0)), "readiness": readiness_tier(home)}

## **ONE READINESS RULE** over a set of own units (`docs/plan_battles.md`, "Readiness"): the tier (`HudArmyVocab.READINESS_FRESH`,
## `_WORN` or `_BATTERED`) of the units' Readiness as the sim states it, weighted by each unit's Strength so a big unit counts
## for more (a unit that states none counts as 1, so a set of empty guards still answers). The staffing and equipment shortfall
## is not part of it: that is `ArmyReport.is_short`'s amber problem line.
static func readiness_tier(units: Array) -> int:
	var mean := HudArmyVocab.weighted_readiness(units, HudArmyVocab.UNIT_READINESS_KEY, "",
		HudArmyVocab.UNIT_STRENGTH_ON_ROLL_KEY)
	return HudArmyVocab.readiness_tier(float(mean["value"])) if bool(mean["known"]) else HudArmyVocab.READINESS_FRESH

## A readiness tier's fill colour (`-1`, none stated, is the neutral ink).
static func readiness_color(tier: int) -> Color:
	return ReadinessBlock.tier_color(tier) if tier >= 0 else HudStyle.INK_DIM

## One own unit's staffing-bar length: its warriors over the soldiers it wants, clamped to 0..1 (a want of 0 is full).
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

## The name of the band `unit` stands at, for its `At <band>` status: the band it is STATIONED at when it has a station
## (as `ArmyStation` words the chart box), else the band it is based at. `bands` is `{band id: {name}}` (the order of
## battle's slices, named through `HudFormat.band_name`). `""` for a unit with no such band (the army root) or one the roster
## does not hold, which keep the bare `At home`. A walking unit's own wording is the callers' and is left alone.
static func home_name(units: Array, unit: Dictionary, bands: Dictionary) -> String:
	var band_id := band_of(index(units), id_of(unit))
	if bool(unit.get(HudArmyVocab.UNIT_HAS_STATION_KEY, false)):
		band_id = int(unit.get(HudArmyVocab.UNIT_STATION_BAND_KEY, band_id))
	if band_id < 0 or not bands.has(band_id):
		return ""
	return String((bands[band_id] as Dictionary).get("name", ""))

## The root's status line: `All at home`, or `1 Squad marching`.
static func root_status(units: Array, squad_word: String) -> String:
	var away := marching_squads(units).size()
	if away == 0:
		return HudArmyVocab.ALL_HOME_TEXT
	return HudArmyVocab.MARCHING_ONE_FORMAT % squad_word if away == 1 \
		else HudArmyVocab.MARCHING_MANY_FORMAT % [away, HudLeaderVocab.plural(squad_word)]

## The word of the smallest size (a Squad's `level_word`), read off any Squad in the list; `fallback` when none.
static func squad_word(units: Array, fallback: String) -> String:
	for unit in units:
		if holds_soldiers(unit) and not String((unit as Dictionary).get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, "")).is_empty():
			return String((unit as Dictionary).get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, ""))
	return fallback

## Whether `unit` can be sent at a sighted army (`unit_attack`): a Squad with a fit soldier (not every one wounded) that is at home or away but not in
## a fight (marching, arrived or returning). A unit fighting or awaiting a victory order is refused by the sim.
static func can_attack(_units: Array, unit: Dictionary) -> bool:
	if SoldierFillBar.fit_of(unit) <= 0:
		return false
	if not holds_soldiers(unit) and kind_of(unit) != HudArmyVocab.KIND_WAR_PARTY:
		return false
	var status := String(unit.get(HudArmyVocab.UNIT_STATUS_KEY, HudArmyVocab.STATUS_HOME))
	# A unit defending its own camp carries that battle too, and the sim sends it (`is_sender`, `snapshot/army.rs`).
	if int(unit.get(HudArmyVocab.UNIT_BATTLE_KEY, 0)) != 0 and status != HudArmyVocab.STATUS_HOME:
		return false
	return [HudArmyVocab.STATUS_HOME, HudArmyVocab.STATUS_MARCHING, HudArmyVocab.STATUS_ARRIVED,
		HudArmyVocab.STATUS_RETURNING, HudArmyVocab.STATUS_ASSEMBLING, HudArmyVocab.STATUS_MUSTERING].has(status)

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
		# A headquarters counts its own people on its hex, not the soldiers of the units under it.
		var hq := ArmyLeadership.has_hq(unit)
		var warriors := int(unit.get("hq_people" if hq else HudArmyVocab.UNIT_WARRIORS_KEY, 0))
		if warriors <= 0 and not is_emptied_guard(unit):
			continue
		var at := ArmyLeadership.hex_of(unit) if hq else Vector2i(int(unit.get("x", -1)), int(unit.get("y", -1)))
		if at != Vector2i(x, y):
			continue
		rows.append({"side": HudArmyVocab.SIDE_OWN, "id": int(unit.get(HudArmyVocab.UNIT_ID_KEY, 0)),
			"name": String(unit.get(HudArmyVocab.UNIT_NAME_KEY, "")),
			"warriors": warriors,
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


# ---- A force: the sighted units of one people on one hex ------------------------------------------------------------

## A force's name: the leader every unit shares, else `<people> army`.
static func force_title(members: Array) -> String:
	var leader := force_leader(members)
	if not leader.is_empty() and String(leader.get(HudArmyVocab.CHAIN_NAME_KEY, "")) != "":
		return String(leader.get(HudArmyVocab.CHAIN_NAME_KEY, ""))
	return HudArmyVocab.FORCE_TITLE_FORMAT % force_people(members)


## Whose force it is, in words that stand where the people are not named.
static func force_people(members: Array) -> String:
	var people := "" if members.is_empty() \
		else String((members[0] as Dictionary).get(HudArmyVocab.SIGHTED_PEOPLE_KEY, "")).strip_edges()
	return people if people != "" else HudArmyVocab.SIGHTED_CARD_PEOPLE_FALLBACK


## The in-sight army-kind entries of `army`'s people on `army`'s hex (`army` included), in list order. A recon party is not part of
## a force, and an entry out of sight is a memory, not a unit standing there.
static func force_members(sighted: Array, army: Dictionary) -> Array:
	var out: Array = []
	for variant in sighted:
		var entry: Dictionary = variant
		if int(entry.get("x", -1)) != int(army.get("x", -2)) or int(entry.get("y", -1)) != int(army.get("y", -2)):
			continue
		if int(entry.get(HudArmyVocab.SIGHTED_FACTION_KEY, 0)) != int(army.get(HudArmyVocab.SIGHTED_FACTION_KEY, 0)):
			continue
		if not bool(entry.get("in_sight", true)) or String(entry.get(HudArmyVocab.SIGHTED_KIND_KEY, "")) == HudArmyVocab.SIGHTED_KIND_SCOUTS:
			continue
		out.append(entry)
	return out

static func is_force(members: Array) -> bool:
	return members.size() >= HudArmyVocab.FORCE_MIN_UNITS

## The summed Strength range of `members`: `{known, low, high}`, known only when every unit's Strength is.
static func force_strength(members: Array) -> Dictionary:
	var low := 0
	var high := 0
	var known := not members.is_empty()
	for variant in members:
		var entry: Dictionary = variant
		if not bool(entry.get(HudArmyVocab.SIGHTED_HAS_STRENGTH_KEY, false)):
			known = false
			continue
		low += int(entry.get(HudArmyVocab.SIGHTED_STRENGTH_LOW_KEY, 0))
		high += int(entry.get(HudArmyVocab.SIGHTED_STRENGTH_HIGH_KEY, 0))
	return {"known": known, "low": low, "high": high}

## The unit Attack and Send recon act on: the force's largest by `strength_high` among those whose Strength is known, else
## (none has one) the largest by `size_high`. The first of equals wins, so the choice is stable across turns.
static func force_target(members: Array) -> Dictionary:
	var best: Dictionary = {}
	var best_size := -1
	var any_strength := false
	for variant in members:
		if bool((variant as Dictionary).get(HudArmyVocab.SIGHTED_HAS_STRENGTH_KEY, false)):
			any_strength = true
	for variant in members:
		var entry: Dictionary = variant
		var has := bool(entry.get(HudArmyVocab.SIGHTED_HAS_STRENGTH_KEY, false))
		if any_strength and not has:
			continue
		var size := int(entry.get(HudArmyVocab.SIGHTED_STRENGTH_HIGH_KEY, 0)) if any_strength \
			else HudArmyVocab.sighted_high(entry)
		if size > best_size:
			best_size = size
			best = entry
	return best

## A made-out unit's leaders from the top down (its wire `chain` is nearest first).
static func chain_top_down(entry: Dictionary) -> Array:
	var chain: Array = (entry.get(HudArmyVocab.SIGHTED_CHAIN_KEY, []) as Array).duplicate()
	chain.reverse()
	return chain

## The leader every unit of the force shares, lowest first, as its chain entry: `{}` unless every unit is made out and they
## share one. The force's title.
static func force_leader(members: Array) -> Dictionary:
	if members.is_empty():
		return {}
	var shared: Array = []
	for i in range(members.size()):
		var entry: Dictionary = members[i]
		if not bool(entry.get(HudArmyVocab.SIGHTED_MADE_OUT_KEY, false)):
			return {}
		var path := chain_top_down(entry)
		if i == 0:
			shared = path
			continue
		var keep := 0
		while keep < shared.size() and keep < path.size() \
				and int((shared[keep] as Dictionary).get(HudArmyVocab.CHAIN_UNIT_KEY, -1)) \
				== int((path[keep] as Dictionary).get(HudArmyVocab.CHAIN_UNIT_KEY, -2)):
			keep += 1
		shared = shared.slice(0, keep)
	return shared.back() if not shared.is_empty() else {}

## A force's rows, top to bottom: `{kind: "leader", depth, leader}` headers, `{kind: "unit", depth, army}` rows (largest
## first under their nearest leader) and, last, one `{kind: "unknown", armies}` row for every unit not made out. A unit with no
## leader sits at depth 0.
static func force_rows(members: Array) -> Array:
	var made_out: Array = []
	var unknown: Array = []
	for variant in members:
		var entry: Dictionary = variant
		if bool(entry.get(HudArmyVocab.SIGHTED_MADE_OUT_KEY, false)):
			made_out.append(entry)
		else:
			unknown.append(entry)
	var rows: Array = []
	var root := {"children": {}, "order": [], "units": []}
	for entry in made_out:
		var node := root
		for leader_variant in chain_top_down(entry):
			var leader: Dictionary = leader_variant
			var key := int(leader.get(HudArmyVocab.CHAIN_UNIT_KEY, 0))
			if not (node["children"] as Dictionary).has(key):
				(node["children"] as Dictionary)[key] = {"leader": leader, "children": {}, "order": [], "units": []}
				(node["order"] as Array).append(key)
			node = (node["children"] as Dictionary)[key]
		(node["units"] as Array).append(entry)
	_emit_force_rows(root, 0, rows)
	if not unknown.is_empty():
		rows.append({"kind": "unknown", "armies": unknown})
	return rows

static func _emit_force_rows(node: Dictionary, depth: int, rows: Array) -> void:
	var units: Array = (node["units"] as Array).duplicate()
	units.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get(HudArmyVocab.SIGHTED_STRENGTH_HIGH_KEY, 0)) > int(b.get(HudArmyVocab.SIGHTED_STRENGTH_HIGH_KEY, 0)))
	for entry in units:
		rows.append({"kind": "unit", "depth": depth, "army": entry})
	for key in node["order"]:
		var child: Dictionary = (node["children"] as Dictionary)[key]
		rows.append({"kind": "leader", "depth": depth, "leader": child["leader"]})
		_emit_force_rows(child, depth + 1, rows)
