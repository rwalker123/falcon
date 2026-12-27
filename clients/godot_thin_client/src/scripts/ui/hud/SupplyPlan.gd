class_name SupplyPlan

## **THE SUPPLY SHEET'S ARITHMETIC** (Logistics L1, #1075): who in reach can give what, the client's fill plan, and the totals
## the Move button states. All-`static` and pure: handed the subject band, the other own bands and the sheet's amounts, it
## reads only `store_rows` / `pooling_links` (`HudStoresVocab`). The SERVER is the authority -- it clamps every `supply_move` to
## what the giver can give and the porters can carry -- so this is the preview of that rule, not a second copy of it.

const MODE_SUPPLY := "supply"
const MODE_SEND := "send"

## One candidate on the sheet's right: `{band, id, name, leader, distance, in_reach, stock, cap, spare, short, urgency}`.
## Supply mode: a band that could GIVE `good` to `subject`; send mode: a band that could TAKE it from `subject`.
static func candidates(subject: Dictionary, good: String, others: Array, mode: String) -> Array:
	var out: Array = []
	var subject_row := HudStoresVocab.row_of(subject, good)
	var urgency := int(subject_row.get("urgency", HudStoresVocab.URGENCY_ROUTINE))
	for other_variant in others:
		var other: Dictionary = other_variant
		var id := int(other.get("band_id", -1))
		if id == int(subject.get("band_id", -2)):
			continue
		var row := HudStoresVocab.row_of(other, good)
		var distance := HudStoresVocab.distance_to(subject, id)
		var entry := {
			"band": other, "id": id, "name": HudFormat.band_name(other), "leader": HudOrdersVocab.has_leader(other),
			"distance": distance, "in_reach": distance >= 0, "urgency": urgency,
			"stock": HudStoresVocab.free_stock(row), "short": HudStoresVocab.still_short(row),
		}
		if mode == MODE_SUPPLY:
			var give := HudStoresVocab.give_at(row, urgency)
			entry["spare"] = give
			# A leader band gives only what it would give an asker; a leaderless band can give anything it holds.
			entry["cap"] = give if bool(entry["leader"]) else int(entry["stock"])
		else:
			var give_out := HudStoresVocab.give_at(subject_row, HudStoresVocab.URGENCY_ROUTINE)
			entry["spare"] = give_out
			entry["cap"] = mini(give_out, int(entry["short"])) if int(entry["short"]) > 0 else 0
		out.append(entry)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if bool(a["in_reach"]) != bool(b["in_reach"]):
			return bool(a["in_reach"])
		if int(a["cap"]) != int(b["cap"]):
			return int(a["cap"]) > int(b["cap"])
		return int(a["distance"]) < int(b["distance"]))
	return out

## Can a band in reach give `good` to `subject`? The sheet's own test: some supply-mode candidate in reach with a cap above zero.
static func has_giver(subject: Dictionary, good: String, others: Array) -> bool:
	for entry_variant in candidates(subject, good, others, MODE_SUPPLY):
		var entry: Dictionary = entry_variant
		if bool(entry["in_reach"]) and int(entry["cap"]) > 0:
			return true
	return false

## Closest first (then the larger cap), the order a fill takes from.
static func closest_first(entries: Array) -> Array:
	var copy := entries.duplicate()
	copy.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["distance"]) != int(b["distance"]):
			return int(a["distance"]) < int(b["distance"])
		return int(a["cap"]) > int(b["cap"]))
	return copy

## The amounts that cover what `subject` still wants of `good` (its short, else the lift to its goal), closest in-reach giver first, each up to its cap: `{band_id: amount}`.
static func fill_supply(subject: Dictionary, good: String, others: Array) -> Dictionary:
	var need := HudStoresVocab.wanted_of(HudStoresVocab.row_of(subject, good))
	var plan := {}
	for entry_variant in closest_first(candidates(subject, good, others, MODE_SUPPLY)):
		var entry: Dictionary = entry_variant
		if need <= 0:
			break
		if not bool(entry["in_reach"]):
			continue
		var take := mini(need, int(entry["cap"]))
		if take > 0:
			plan[int(entry["id"])] = take
			need -= take
	return plan

## Send mode's fill: what `subject` can spare of `good`, spread over the takers in reach that are short of it, closest first.
static func fill_send(subject: Dictionary, good: String, others: Array) -> Dictionary:
	var left := HudStoresVocab.give_at(HudStoresVocab.row_of(subject, good), HudStoresVocab.URGENCY_ROUTINE)
	var plan := {}
	for entry_variant in closest_first(candidates(subject, good, others, MODE_SEND)):
		var entry: Dictionary = entry_variant
		if left <= 0:
			break
		if not bool(entry["in_reach"]):
			continue
		var give := mini(left, int(entry["cap"]))
		if give > 0:
			plan[int(entry["id"])] = give
			left -= give
	return plan

## The sheet's own good list: supply mode = the subject's short goods; send mode = its goods with something to spare.
static func left_goods(subject: Dictionary, mode: String) -> Array:
	if mode == MODE_SUPPLY:
		return HudStoresVocab.short_rows(subject)
	var out: Array = []
	for row in HudStoresVocab.rows_of(subject):
		if HudStoresVocab.give_at(row as Dictionary, HudStoresVocab.URGENCY_ROUTINE) > 0:
			out.append(row)
	return out

## The left list as the SUPPLY sheet draws it: the short goods, then `picked` when it is a good that is not short (below its goal,
## filling or at goal), so the good the player opened stays listed. `left_goods` stays the short goods alone: Fill every need reads it.
static func listed_goods(subject: Dictionary, mode: String, picked: String) -> Array:
	var out := left_goods(subject, mode)
	if mode != MODE_SUPPLY or picked == "":
		return out
	var row := HudStoresVocab.row_of(subject, picked)
	if not row.is_empty() and not HudStoresVocab.is_short(row):
		out.append(row)
	return out

static func planned_total(amounts: Dictionary, good: String) -> int:
	var total := 0
	for amount in (amounts.get(good, {}) as Dictionary).values():
		total += int(amount)
	return total

## `{total, ask}`: units planned, and how many of them come from LEADER bands (the player asks those). Supply mode only
## has leader givers; send mode's givers are the subject (leaderless by construction), so ask is 0.
static func totals(subject: Dictionary, others: Array, amounts: Dictionary, mode: String) -> Dictionary:
	var total := 0
	var ask := 0
	var by_id := {}
	for other in others:
		by_id[int((other as Dictionary).get("band_id", -1))] = other
	for good in amounts:
		for id in (amounts[good] as Dictionary):
			var amount := int((amounts[good] as Dictionary)[id])
			total += amount
			if mode == MODE_SUPPLY and by_id.has(id) and HudOrdersVocab.has_leader(by_id[id] as Dictionary):
				ask += amount
	return {"total": total, "ask": ask}

## Is `good` covered by what is planned (supply mode)?
static func is_covered(subject: Dictionary, good: String, amounts: Dictionary) -> bool:
	var short := HudStoresVocab.wanted_of(HudStoresVocab.row_of(subject, good))
	return short > 0 and planned_total(amounts, good) >= short
