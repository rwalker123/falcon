class_name ArmyStation
extends RefCounted

## **WHERE A GUARD'S UNITS STAND** (issue #983, `docs/prototypes/guard_stations/`) -- all-`static`, stateless queries over the
## `army` section's station keys (`station_band` valid when `has_station`; `walking_to` / `walk_turns_left`, which a
## container leaves 0) and the `army.station_walks` table. A container's answer folds its soldier-holding units (its
## LEAVES, `ArmyTree.squads_under`). `bands` is the controller's slice model, `{band_id: {label, militia, tribe_id,
## is_ward}}`. Band id 0 is a real band, so "walking" is read off `walk_turns_left`, never off a band value.

## The leaves under `id` (the unit itself when it holds soldiers) that have a station.
static func leaves(units: Array, id: int) -> Array:
	var out: Array = []
	for leaf in ArmyTree.squads_under(units, id):
		if bool((leaf as Dictionary).get(HudArmyVocab.UNIT_HAS_STATION_KEY, false)):
			out.append(leaf)
	return out

static func is_walking(leaf: Dictionary) -> bool:
	return int(leaf.get(HudArmyVocab.UNIT_WALK_TURNS_KEY, 0)) > 0

## The band a leaf stands at, or is walking to.
static func destination(leaf: Dictionary) -> int:
	if is_walking(leaf):
		return int(leaf.get(HudArmyVocab.UNIT_WALKING_TO_KEY, 0))
	return int(leaf.get(HudArmyVocab.UNIT_STATION_BAND_KEY, 0))

## Whether the Station… command is offered on `unit`: inside a guard, never the root or a war party, and a unit that holds
## soldiers or has soldier-holding units under it.
static func offers_station(units: Array, unit: Dictionary) -> bool:
	if unit.is_empty() or ArmyTree.is_root(unit) or ArmyTree.is_war_party(unit):
		return false
	if ArmyTree.guard_of(ArmyTree.index(units), ArmyTree.id_of(unit)) == HudArmyVocab.NO_UNIT:
		return false
	return not leaves(units, ArmyTree.id_of(unit)).is_empty()

static func band_label(bands: Dictionary, band_id: int) -> String:
	var band: Dictionary = bands.get(band_id, {})
	return String(band.get("label", "")) if band.has("label") else HudArmyVocab.TARGET_FALLBACK_FORMAT % band_id

## `{text, walking, dests}`: where the unit under `id` stands. One leaf walking reads `→ <band>` (amber, `walking`); every
## leaf at one band reads `at <band>`; leaves at several read `<n> bands`. `text` is "" with nothing stationed.
static func where_of(units: Array, id: int, bands: Dictionary) -> Dictionary:
	var under := leaves(units, id)
	if under.is_empty():
		return {"text": "", "walking": false, "dests": []}
	var dests: Array = []
	for leaf in under:
		var dest := destination(leaf)
		if not dests.has(dest):
			dests.append(dest)
	if under.size() == 1 and is_walking(under[0]):
		return {"text": HudArmyVocab.WHERE_WALKING_FORMAT % band_label(bands, dests[0]), "walking": true, "dests": dests}
	if dests.size() == 1:
		return {"text": HudArmyVocab.WHERE_AT_FORMAT % band_label(bands, dests[0]), "walking": false, "dests": dests}
	return {"text": HudArmyVocab.WHERE_BANDS_FORMAT % dests.size(), "walking": false, "dests": dests}

## The bands the leaves under `id` end at (a walking leaf counts at its destination), in leaf order.
static func destinations(units: Array, id: int) -> Array:
	var dests: Array = []
	for leaf in leaves(units, id):
		var dest := destination(leaf)
		if not dests.has(dest):
			dests.append(dest)
	return dests

## `{kind, tip}`, the one small mark after a box's name (issue #987 follow-up). `KIND_WALKING` only on a unit that ITSELF walks
## (a soldier-holding leaf with `walk_turns_left > 0`, `Walking to <band> · <turns>`), never on a container above it. Else
## `KIND_STATION` when a leaf under it (itself, for a Squad) is stationed, not walking, at a band other than its OWN home
## camp (`home_band`, the camp that raised it; only Squads carry one, a leaf without `has_home_band` never counts). A
## container shows it when ANY leaf under it is stationed away that way. The tip names the AWAY bands: `Stationed at <band>`
## for one, `Stationed at <n> bands` for several. No place name is drawn on the box; the tip carries it.
const KIND_NONE := ""
const KIND_STATION := "station"
const KIND_WALKING := "walking"

static func mark_of(units: Array, id: int, bands: Dictionary) -> Dictionary:
	var none := {"kind": KIND_NONE, "tip": ""}
	var by_id := ArmyTree.index(units)
	var unit: Dictionary = by_id.get(id, {})
	if unit.is_empty():
		return none
	if bool(unit.get(HudArmyVocab.UNIT_HAS_STATION_KEY, false)) and is_walking(unit):
		return {"kind": KIND_WALKING, "tip": HudArmyVocab.STATION_WALKING_SHORT_FORMAT % [
			band_label(bands, destination(unit)), turns_text(int(unit.get(HudArmyVocab.UNIT_WALK_TURNS_KEY, 0)))]}
	var away: Array = []
	for leaf in leaves(units, id):
		if is_walking(leaf) or not bool(leaf.get(HudArmyVocab.UNIT_HAS_HOME_BAND_KEY, false)):
			continue
		var at := int(leaf.get(HudArmyVocab.UNIT_STATION_BAND_KEY, 0))
		if at != int(leaf.get(HudArmyVocab.UNIT_HOME_BAND_KEY, -1)) and not away.has(at):
			away.append(at)
	if away.is_empty():
		return none
	var tip := HudArmyVocab.MARK_STATIONED_AT_FORMAT % band_label(bands, int(away[0])) if away.size() == 1 \
		else HudArmyVocab.MARK_STATIONED_BANDS_FORMAT % away.size()
	return {"kind": KIND_STATION, "tip": tip}

## The detail row's value: the single band, or `<n> bands`.
static func detail_where(units: Array, id: int, bands: Dictionary) -> String:
	var where := where_of(units, id, bands)
	var dests: Array = where["dests"]
	if dests.is_empty():
		return ""
	if dests.size() == 1:
		var under := leaves(units, id)
		return band_label(bands, int(dests[0])) if not (under.size() == 1 and is_walking(under[0])) \
			else band_label(bands, destination_from(under[0]))
	return HudArmyVocab.WHERE_BANDS_FORMAT % dests.size()

## The band a walking leaf set out from (where it stands until it arrives).
static func destination_from(leaf: Dictionary) -> int:
	return int(leaf.get(HudArmyVocab.UNIT_STATION_BAND_KEY, 0))

static func turns_text(turns: int) -> String:
	return HudArmyVocab.TURN_ONE if turns == 1 else HudArmyVocab.TURN_MANY_FORMAT % turns

static func units_text(count: int) -> String:
	return HudArmyVocab.STATION_UNIT_ONE if count == 1 else HudArmyVocab.STATION_UNIT_MANY_FORMAT % count

## The amber line under the Stationed at row while anything under the unit walks, else "".
## `threatened` (`{band_id: true}`, `threatened_camps`) turns it into an answer to that camp's call.
static func walking_line(units: Array, id: int, bands: Dictionary, threatened: Dictionary = {}) -> String:
	var under := leaves(units, id)
	var walking := walkers(units, id)
	if walking.is_empty():
		return ""
	var dest := destination(walking[0])
	var answers := threatened.has(dest) and walking.all(func(leaf: Dictionary) -> bool: return destination(leaf) == dest)
	if under.size() == 1:
		return (HudArmyVocab.STATION_ANSWER_ONE_FORMAT if answers else HudArmyVocab.STATION_WALKING_SHORT_FORMAT) % [
			band_label(bands, dest), turns_text(int((walking[0] as Dictionary).get(HudArmyVocab.UNIT_WALK_TURNS_KEY, 0)))]
	if answers:
		return HudArmyVocab.STATION_ANSWER_MANY_FORMAT % [units_text(walking.size()), band_label(bands, dest)]
	return HudArmyVocab.STATION_WALK_MANY_FORMAT % units_text(walking.size())

## The leaves under `id` that walk to a new station.
static func walkers(units: Array, id: int) -> Array:
	return leaves(units, id).filter(func(leaf: Dictionary) -> bool: return is_walking(leaf))

## The viewer's camps with a sighted army heading for them or at their gates, `{band_id: true}`.
static func threatened_camps(sighted: Array, bands: Array) -> Dictionary:
	var out: Dictionary = {}
	for army in sighted:
		if HudCampStoryVocab.is_closing(army):
			out[int((army as Dictionary).get(HudCampStoryVocab.SIGHTED_TOWARD_BAND_KEY, 0))] = true
	for army in HudCampStoryVocab.gates_armies(sighted):
		var camp := HudCampStoryVocab.camp_near(army, bands)
		if not camp.is_empty():
			out[int(camp.get("band_id", 0))] = true
	return out

## `Walking to Millstone · 2 turns` for one walking leaf, the band named from `labels` (`{band_id: String}`), else `Band <id>`.
static func walking_short(leaf: Dictionary, labels: Dictionary) -> String:
	var dest := destination(leaf)
	return HudArmyVocab.STATION_WALKING_SHORT_FORMAT % [String(labels.get(dest, HudArmyVocab.TARGET_FALLBACK_FORMAT % dest)),
		turns_text(int(leaf.get(HudArmyVocab.UNIT_WALK_TURNS_KEY, 0)))]

## How many of the guard's leaves are walking to a new station, for the tribe page and the view's top bar.
static func walking_count(units: Array, id: int) -> int:
	var count := 0
	for leaf in leaves(units, id):
		if is_walking(leaf):
			count += 1
	return count

# ---- the walk table ----------------------------------------------------------------------------------------

## `-1` when the server sent no row: there is no way through.
static func walk_turns(walks: Array, from_band: int, to_band: int) -> int:
	if from_band == to_band:
		return 0
	for row_variant in walks:
		var row: Dictionary = row_variant
		if int(row.get(HudArmyVocab.WALK_FROM_KEY, -1)) == from_band and int(row.get(HudArmyVocab.WALK_TO_KEY, -1)) == to_band:
			return int(row.get(HudArmyVocab.WALK_TURNS_KEY, 0))
	return -1

# ---- the chooser ---------------------------------------------------------------------------------------------

## The member bands of the unit's guard's tribe, in the roster's order (`bands` keeps it): wards for a city guard.
static func member_bands(units: Array, unit_id: int, bands: Dictionary) -> Array:
	var by_id := ArmyTree.index(units)
	var guard: Dictionary = by_id.get(ArmyTree.guard_of(by_id, unit_id), {})
	var city := String(guard.get(HudArmyVocab.UNIT_GOVERNMENT_KEY, "")) == HudArmyVocab.GUARD_GOVERNMENT_CITY
	var out: Array = []
	for band_id in bands:
		var band: Dictionary = bands[band_id]
		if int(band.get("tribe_id", -1)) == int(guard.get(HudArmyVocab.UNIT_TRIBE_KEY, -2)) \
				and bool(band.get("is_ward", false)) == city:
			out.append(int(band_id))
	return out

## Soldiers standing at `band_id` now, leaving out the units in `moving` (a set of unit ids): the leaves that stand there
## and are not walking.
static func soldiers_standing(units: Array, band_id: int, moving: Dictionary) -> int:
	var total := 0
	for unit_variant in units:
		var unit: Dictionary = unit_variant
		if not ArmyTree.holds_soldiers(unit) or not bool(unit.get(HudArmyVocab.UNIT_HAS_STATION_KEY, false)) \
				or is_walking(unit) or moving.has(ArmyTree.id_of(unit)):
			continue
		if int(unit.get(HudArmyVocab.UNIT_STATION_BAND_KEY, -1)) == band_id:
			total += int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))
	return total

## **HELP MODE'S TIMING.** The turns one leaf needs to stand at `band_id`: `-1` when it already stands there (it needs none),
## the turns left for a leaf already walking there, else the walk from where it stands (or set out from).
static func leaf_turns(leaf: Dictionary, band_id: int, walks: Array) -> int:
	if is_walking(leaf) and destination(leaf) == band_id:
		return int(leaf.get(HudArmyVocab.UNIT_WALK_TURNS_KEY, 0))
	if destination(leaf) == band_id:
		return -1
	var origin := destination_from(leaf) if is_walking(leaf) else destination(leaf)
	return walk_turns(walks, origin, band_id)

## Whether a unit can be sent to the camp at all: a guard unit whose tribe holds the band.
static func can_reach(units: Array, unit: Dictionary, band_id: int, bands: Dictionary) -> bool:
	return offers_station(units, unit) and member_bands(units, ArmyTree.id_of(unit), bands).has(band_id)

## Whether there is a way for `leaf` to `band_id`: it stands or is walking there already, or the walk table has a row.
static func has_way(leaf: Dictionary, band_id: int, walks: Array) -> bool:
	return destination(leaf) == band_id or leaf_turns(leaf, band_id, walks) >= 0

## **THE ARRIVALS OF A SELECTION** (a LIST of unit ids, so a multi-select just passes more): `{go, turns, min, max, before,
## answered, no_way}`. A leaf with no way through adds no turns, sets `no_way` and does not count towards `go`.
## `turns` lists the leaves that still have to walk (a leaf already standing needs none and is EXCLUDED, so a range never
## reads `0–3`); `min` / `max` are over them; `before` is true when every one of them is strictly under `army_turns` (the army's
## turns to the camp; 0 at the gates, so never); `go` is true when any listed unit can go; `answered` when every leaf of every
## listed unit stands at or walks to the camp.
static func help_arrivals(units: Array, unit_ids: Array, band_id: int, bands: Dictionary, walks: Array, army_turns: int) -> Dictionary:
	var by_id := ArmyTree.index(units)
	var out := {"go": false, "turns": [], "min": 0, "max": 0, "before": false, "answered": false, "no_way": false}
	var all_there := true
	var any_leaf := false
	for id in unit_ids:
		var unit: Dictionary = by_id.get(int(id), {})
		if unit.is_empty() or not can_reach(units, unit, band_id, bands):
			continue
		for leaf_variant in leaves(units, int(id)):
			var leaf: Dictionary = leaf_variant
			any_leaf = true
			if destination(leaf) != band_id:
				all_there = false
			if not has_way(leaf, band_id, walks):
				out["no_way"] = true
				continue
			out["go"] = true
			var needs := leaf_turns(leaf, band_id, walks)
			if needs >= 0:
				(out["turns"] as Array).append(needs)
	var turns: Array = out["turns"]
	if not turns.is_empty():
		out["min"] = turns.min()
		out["max"] = turns.max()
		out["before"] = int(out["max"]) < army_turns
	out["answered"] = bool(out["go"]) and any_leaf and all_there
	return out

## The range line's text for `help_arrivals`: `3 turns` when every leaf needs the same, `2–5 turns` otherwise; "" with none.
static func range_text(arrivals: Dictionary) -> String:
	if (arrivals["turns"] as Array).is_empty():
		return ""
	if int(arrivals["min"]) == int(arrivals["max"]):
		return turns_text(int(arrivals["min"]))
	return HudArmyVocab.HELP_RANGE_FORMAT % [int(arrivals["min"]), int(arrivals["max"])]

## One chart box's badge in help mode: `{show, text, before, tip}`. A parent shows its SLOWEST leaf. No badge when the unit
## cannot go; a ✓ when every leaf already stands there (a walker still en route shows its turns left).
static func help_badge(units: Array, unit_id: int, band_id: int, bands: Dictionary, walks: Array, army_turns: int) -> Dictionary:
	var camp := band_label(bands, band_id) if bands.has(band_id) else HudArmyVocab.HELP_CAMP_FALLBACK
	var out := {"show": false, "text": "", "before": false, "tip": ""}
	var arrivals := help_arrivals(units, [unit_id], band_id, bands, walks, army_turns)
	if not bool(arrivals["go"]):
		return out
	out["show"] = true
	if (arrivals["turns"] as Array).is_empty():
		out["text"] = HudArmyVocab.HELP_BADGE_STANDS_TEXT
		out["before"] = true
		out["tip"] = HudArmyVocab.HELP_STANDS_FORMAT % camp
		return out
	out["text"] = str(int(arrivals["max"]))
	out["before"] = bool(arrivals["before"])
	out["tip"] = (HudArmyVocab.HELP_ARRIVES_BEFORE_FORMAT if out["before"] else HudArmyVocab.HELP_ARRIVES_AFTER_FORMAT) \
		% [camp, turns_text(int(arrivals["max"]))]
	return out

## Whether any of the player's soldier-holding units is walking to `band_id` (read off the unit rows, never remembered).
static func walking_to_band(units: Array, band_id: int) -> bool:
	for unit_variant in units:
		var unit: Dictionary = unit_variant
		if ArmyTree.holds_soldiers(unit) and bool(unit.get(HudArmyVocab.UNIT_HAS_STATION_KEY, false)) and is_walking(unit) \
				and destination(unit) == band_id:
			return true
	return false

## One row per member band: `{band, label, held, walk, already}`. `held` reads `<n> soldiers · <m> militia` (the soldiers
## dropped at 0), `walk` the longest walk over the unit's leaves (a walking leaf timed from the band it set out from; that band's row reads "turns back" since picking it cancels), `already` is true when every leaf stands (or is walking)
## there, which the chooser greys.
static func chooser_rows(units: Array, unit_id: int, bands: Dictionary, walks: Array) -> Array:
	var moving_leaves := leaves(units, unit_id)
	var moving: Dictionary = {}
	for leaf in moving_leaves:
		moving[ArmyTree.id_of(leaf)] = true
	var rows: Array = []
	for band_id in member_bands(units, unit_id, bands):
		var militia := int((bands[band_id] as Dictionary).get("militia", 0))
		var held := HudArmyVocab.STATION_MILITIA_FORMAT % militia
		var soldiers := soldiers_standing(units, band_id, moving)
		if soldiers > 0:
			held = HudArmyVocab.STATION_HELD_FORMAT % [ArmyTree.warriors_text(soldiers), held]
		var already := not moving_leaves.is_empty()
		var longest := 0
		var cancels := false
		var no_way := false
		for leaf in moving_leaves:
			if destination(leaf) != band_id:
				already = false
			# A walking leaf is timed from the band it set out from, and picking that band cancels the walk at once.
			var origin := destination_from(leaf) if is_walking(leaf) else destination(leaf)
			cancels = cancels or (is_walking(leaf) and origin == band_id)
			longest = maxi(longest, walk_turns(walks, origin, band_id))
			no_way = no_way or (destination(leaf) != band_id and walk_turns(walks, origin, band_id) < 0)
		var walk := HudArmyVocab.STATION_WALK_NONE
		if cancels and longest == 0:
			walk = HudArmyVocab.STATION_WALK_BACK
		elif longest == 1:
			walk = HudArmyVocab.STATION_WALK_ONE
		elif longest > 1:
			walk = HudArmyVocab.STATION_WALK_FORMAT % longest
		if no_way:
			walk = HudArmyVocab.NO_WAY_TEXT
		rows.append({"band": band_id, "label": band_label(bands, band_id), "held": held,
			"walk": HudArmyVocab.STATION_HERE if already else walk, "already": already, "no_way": no_way})
	return rows

## The amber lines for the pick: each band the move would leave with no soldiers but its militia.
static func bare_lines(units: Array, unit_id: int, bands: Dictionary, pick: int) -> Array:
	var out: Array = []
	if pick == HudArmyVocab.NO_STATION_PICK:
		return out
	var moving: Dictionary = {}
	var left: Array = []
	for leaf in leaves(units, unit_id):
		moving[ArmyTree.id_of(leaf)] = true
		if not is_walking(leaf):
			var here := int(leaf.get(HudArmyVocab.UNIT_STATION_BAND_KEY, 0))
			if here != pick and not left.has(here):
				left.append(here)
	for band_id in left:
		if soldiers_standing(units, band_id, moving) == 0:
			out.append(HudArmyVocab.STATION_BARE_FORMAT % [band_label(bands, band_id),
				int((bands.get(band_id, {}) as Dictionary).get("militia", 0))])
	return out
