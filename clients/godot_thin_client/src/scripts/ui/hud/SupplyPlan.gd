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
	for store_variant in store_entries(subject, good):
		if store_cap(subject, store_variant as Dictionary, good, {}) > 0:
			return true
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

## The amounts that cover what `subject` still wants of `good` (its short, else the lift to its goal): the open stores in reach first,
## nearest first, each up to what it holds and what the band's pack has room for (the sim's own order: `supply_fill` draws stores
## before neighbours), then the closest in-reach band giver, each up to its cap: `{giver key: amount}`. `others_planned` is the
## sheet's amounts for the OTHER goods, which share the pack.
static func fill_supply(subject: Dictionary, good: String, others: Array, others_planned: Dictionary = {}) -> Dictionary:
	var need := HudStoresVocab.wanted_of(HudStoresVocab.row_of(subject, good))
	var plan := {}
	var room_basis := others_planned.duplicate(true)
	room_basis.erase(good)
	for store_variant in store_entries(subject, good):
		if need <= 0:
			break
		var store: Dictionary = store_variant
		var take := mini(need, store_cap(subject, store, good, room_basis))
		if take > 0:
			plan[String(store["key"])] = take
			room_basis[good] = plan.duplicate()
			need -= take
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

# ---- Open stores as givers (#1077, piece 2) --------------------------------------------------------------------------
#
# A band's `open_stores` are the stores the sim's `supply_move ... store` accepts for it, nearest first. What a store HOLDS comes from
# its tile improvement row, read through `store_reader`. The RECEIVER carries a fetch, so a store's cap is the smaller of what it
# holds and what the band's `fetch_room` (carry weight) allows at the good's weight, in whole units - the sim's `pack_fit` over
# `fetch_room`. The pack is shared by every store and every good the sheet plans, so a cap reads the room the OTHER plans leave.

## `Callable(subject: Dictionary, ref: Dictionary) -> {improvement: Dictionary, distance: int, kind: String}`, set by
## `SupplyController.set_store_reader`; the HUD answers it from the frame's tile improvements and the grid. Without one nothing is
## listed.
static var store_reader: Callable = Callable()

static func store_key(ref: Dictionary) -> String:
	return HudStoresVocab.STORE_KEY_FORMAT % [int(ref.get("x", -1)), int(ref.get("y", -1)), String(ref.get("branch", ""))]

static func is_store_key(key: Variant) -> bool:
	return key is String and (key as String).begins_with(HudStoresVocab.STORE_KEY_PREFIX)

## What a store holds of `good`, whole units, less the bands' own goods sheltered in it (`HudWorkVocab.held_part`): a goods store's `stored_goods` entry, a food store's `stored_food` for the larder's good.
static func held_of(improvement: Dictionary, good: String) -> int:
	if HudWorkVocab.is_goods_store(improvement):
		var total := 0.0
		for entry in improvement.get("stored_goods", []):
			if entry is Dictionary and String((entry as Dictionary).get("good", "")) == good:
				total += HudWorkVocab.held_part(entry as Dictionary)
		return int(floorf(total))
	if good == HudStoresVocab.GOOD_FOOD:
		return int(floorf(float(improvement.get("stored_food", 0.0))))
	return 0

## The goods a store holds (ids), most held first.
static func held_goods(improvement: Dictionary) -> Array:
	var out: Array = []
	if HudWorkVocab.is_goods_store(improvement):
		for entry in improvement.get("stored_goods", []):
			if entry is Dictionary and HudWorkVocab.held_part(entry as Dictionary) >= 1.0:
				out.append(entry)
		out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return HudWorkVocab.held_part(a) > HudWorkVocab.held_part(b))
		return out.map(func(entry: Dictionary) -> String: return String(entry.get("good", "")))
	if int(floorf(float(improvement.get("stored_food", 0.0)))) >= 1:
		out.append(HudStoresVocab.GOOD_FOOD)
	return out

## What one unit of `good` weighs in the band's pack: food a unit, fodder the band's `carry_fodder_weight`, a material its catalogue
## weight, a kit item the world's item weight (the sim's `unit_load`).
static func unit_weight(subject: Dictionary, good: String) -> float:
	var group := String(HudStoresVocab.row_of(subject, good).get("group", HudStoresVocab.GROUP_MATERIAL))
	if group == HudStoresVocab.GROUP_FOOD:
		if good == HudStoresVocab.GOOD_FODDER:
			return float(subject.get("carry_fodder_weight", 0.0))
		return HudComposeVocab.COMPOSE_CARGO_FOOD_CARRY_WEIGHT
	if group == HudStoresVocab.GROUP_KIT:
		return MaterialCarry.item_weight()
	return MaterialCarry.weight_of(good)

## The store givers of `subject` that hold `good`, nearest first: `[{key, x, y, branch, kind, distance, held}]`.
static func store_entries(subject: Dictionary, good: String) -> Array:
	var out: Array = []
	if not store_reader.is_valid():
		return out
	for ref_variant in subject.get(HudStoresVocab.KEY_OPEN_STORES, []):
		if not (ref_variant is Dictionary):
			continue
		var ref: Dictionary = ref_variant
		var info: Dictionary = store_reader.call(subject, ref)
		var held := held_of(info.get("improvement", {}), good)
		if held <= 0:
			continue
		out.append({"key": store_key(ref), "x": int(ref.get("x", -1)), "y": int(ref.get("y", -1)),
			"branch": String(ref.get("branch", "")), "kind": String(info.get("kind", "")),
			"distance": int(info.get("distance", -1)), "held": held})
	return out

## The pack room left once `amounts` (the sheet's plan, every good) have taken their share of it, in weight.
static func room_left(subject: Dictionary, amounts: Dictionary, skip_good: String = "", skip_key: String = "") -> float:
	var room := float(subject.get(HudStoresVocab.KEY_FETCH_ROOM, 0.0))
	for good in amounts:
		for key in (amounts[good] as Dictionary):
			if not is_store_key(key) or (String(good) == skip_good and String(key) == skip_key):
				continue
			room -= float((amounts[good] as Dictionary)[key]) * unit_weight(subject, String(good))
	return maxf(room, 0.0)

## How many whole units of `good` the band could take from this store: held, and what the room left allows.
static func store_cap(subject: Dictionary, store: Dictionary, good: String, amounts: Dictionary) -> int:
	var weight := unit_weight(subject, good)
	var held := int(store["held"])
	if weight <= 0.0:
		return held
	var room := room_left(subject, amounts, good, String(store["key"]))
	return mini(held, int(floorf(room / weight)))

## The group a good a band has no row for belongs to: the larder's and fodder are food, a catalogue material a material, any other
## an equipment item (kit).
static func group_of_unrowed(good: String) -> String:
	if good == HudStoresVocab.GOOD_FOOD or good == HudStoresVocab.GOOD_FODDER:
		return HudStoresVocab.GROUP_FOOD
	if MaterialCarry.has_material(good):
		return HudStoresVocab.GROUP_MATERIAL
	return HudStoresVocab.GROUP_KIT

## `subject` with an empty reading for every good the store at `key` holds that the band has no row for, so the sheet reads a good the
## band has never held like any other (`unit_weight` finds its group, the head finds a row). The sim accepts such a fetch.
static func with_store_rows(subject: Dictionary, key: String) -> Dictionary:
	if key == "" or not store_reader.is_valid():
		return subject
	var rows: Array = HudStoresVocab.rows_of(subject).duplicate()
	var added := false
	for ref_variant in subject.get(HudStoresVocab.KEY_OPEN_STORES, []):
		if not (ref_variant is Dictionary) or store_key(ref_variant as Dictionary) != key:
			continue
		var info: Dictionary = store_reader.call(subject, ref_variant)
		for good in held_goods(info.get("improvement", {})):
			if HudStoresVocab.row_of(subject, String(good)).is_empty() and not _has_row(rows, String(good)):
				rows.append(HudStoresVocab.empty_row(String(good), group_of_unrowed(String(good))))
				added = true
	if not added:
		return subject
	var out := subject.duplicate()
	out[HudStoresVocab.KEY_ROWS] = rows
	return out

static func _has_row(rows: Array, good: String) -> bool:
	for row in rows:
		if String((row as Dictionary).get("good", "")) == good:
			return true
	return false

## Everything the store at `key` holds in whole units, most held first, as the band's rows: its own where it has one, else an empty
## reading.
static func fetchable_goods(subject: Dictionary, key: String) -> Array:
	var out: Array = []
	if not store_reader.is_valid():
		return out
	var read := with_store_rows(subject, key)
	for ref_variant in subject.get(HudStoresVocab.KEY_OPEN_STORES, []):
		if not (ref_variant is Dictionary) or store_key(ref_variant as Dictionary) != key:
			continue
		var info: Dictionary = store_reader.call(subject, ref_variant)
		for good in held_goods(info.get("improvement", {})):
			var row := HudStoresVocab.row_of(read, String(good))
			if not row.is_empty():
				out.append(row)
	return out

## What "Take all" plans for `good` from the store at `key`: everything it holds that the pack has room for, `{key: amount}`; `{}` when
## nothing fits.
static func take_all(subject: Dictionary, key: String, good: String, others_planned: Dictionary) -> Dictionary:
	var basis := others_planned.duplicate(true)
	basis.erase(good)
	for store_variant in store_entries(subject, good):
		var store: Dictionary = store_variant
		if String(store["key"]) != key:
			continue
		var take := store_cap(subject, store, good, basis)
		return {key: take} if take > 0 else {}
	return {}

## Does this store give the subject anything it can use: the Fetch button's test.
static func can_fetch_from(subject: Dictionary, x: int, y: int, branch: String) -> bool:
	return not fetchable_goods(subject, store_key({"x": x, "y": y, "branch": branch})).is_empty()
