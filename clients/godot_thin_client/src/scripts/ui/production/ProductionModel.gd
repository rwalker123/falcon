class_name ProductionModel
extends RefCounted

## **EVERY NUMBER THE PRODUCTION OVERLAY SHOWS, derived in ONE place.** All-`static`, stateless: each
## reader takes the scope's member bands and the `ProductionBook` as parameters, so the rail, the good
## view and the place view cannot sum the same thing two ways and no widget does arithmetic.
##
## **PER-TURN FIGURES COME ONLY FROM THE BANDS' `store_rows`**: what made and used each good, by source
## (the bench's share included), its stock, net and run-out. Nothing is worked out from bench orders.
##
## **A GOOD IS KEYED THE WAY THE LEDGER KEYS A ROW**: an equipment item by its id, a material by
## `material:<id>` (`HudCraftingVocab.LEDGER_MATERIAL_ROW_KEY_FORMAT`). That is also how a recipe's
## outputs are keyed (`ProductionBook.outputs_of`), which is what lets an order join to the tile it feeds.

# ---- goods ---------------------------------------------------------------------------------------

## **THE GOODS THE SCOPE HAS A TILE FOR** — every ledger row (a recipe's output, held or not) and every
## material with a pile or something making or using it (so one that has run out stays on the list). Each is `{key, id, kind, name, group, offers,
## offer}`; `offer` is the SUGGESTED recipe's offer, `{}` for a raw material no recipe makes.
static func goods(members: Array, book: ProductionBook) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var by_key: Dictionary = {}
	for band in members:
		for offer_variant in (band as Dictionary).get(HudCraftingVocab.BAND_CRAFT_OFFERS_KEY, []):
			if not (offer_variant is Dictionary):
				continue
			var offer: Dictionary = offer_variant
			var key := row_key_of(offer, book)
			if not by_key.has(key):
				var good := _blank_good(key)
				good[HudProductionVocab.GOOD_GROUP] = String(offer.get(HudCraftingVocab.OFFER_GROUP_KEY, ""))
				good[HudProductionVocab.GOOD_OFFER] = offer
				by_key[key] = good
				out.append(good)
			var held: Dictionary = by_key[key]
			var offers: Array = held[HudProductionVocab.GOOD_OFFERS]
			if not _has_recipe(offers, String(offer.get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))):
				offers.append(offer)
			if bool(offer.get(HudCraftingVocab.OFFER_SUGGESTED_KEY, false)):
				held[HudProductionVocab.GOOD_OFFER] = offer
	var flow_table := flows(members)
	for material_variant in book.materials:
		if not (material_variant is Dictionary):
			continue
		var material_id := String((material_variant as Dictionary).get(HudCraftingVocab.MATERIAL_ID_KEY, ""))
		var key := HudCraftingVocab.LEDGER_MATERIAL_ROW_KEY_FORMAT % material_id
		if by_key.has(key) or (material_held(members, material_id) <= 0.0 and not flow_table.has(key)):
			continue
		var raw := _blank_good(key)
		raw[HudProductionVocab.GOOD_GROUP] = HudCraftingVocab.GROUP_STOCK
		by_key[key] = raw
		out.append(raw)
	for good in out:
		good[HudProductionVocab.GOOD_NAME] = _name_of(good)
	return out

static func _blank_good(key: String) -> Dictionary:
	var is_material := key.begins_with(HudProductionVocab.MATERIAL_KEY_PREFIX)
	return {
		HudProductionVocab.GOOD_KEY: key,
		HudProductionVocab.GOOD_ID: key.trim_prefix(HudProductionVocab.MATERIAL_KEY_PREFIX),
		HudProductionVocab.GOOD_KIND: HudProductionVocab.KIND_MATERIAL if is_material else HudProductionVocab.KIND_ITEM,
		HudProductionVocab.GOOD_NAME: "",
		HudProductionVocab.GOOD_GROUP: "",
		HudProductionVocab.GOOD_OFFERS: [],
		HudProductionVocab.GOOD_OFFER: {},
	}

static func _has_recipe(offers: Array, recipe_id: String) -> bool:
	for offer in offers:
		if String((offer as Dictionary).get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, "")) == recipe_id:
			return true
	return false

## The sim's own item name on the good's offers, else the id — a raw material has no offer, so it names
## itself by its id.
static func _name_of(good: Dictionary) -> String:
	var offer: Dictionary = good[HudProductionVocab.GOOD_OFFER]
	var published := String(offer.get(HudCraftingVocab.OFFER_DISPLAY_NAME_KEY, ""))
	if published != "":
		return published
	return String(good[HudProductionVocab.GOOD_ID]).capitalize()

## The row an offer belongs to: its item, or — for a recipe that makes a material — that material,
## resolved through the recipe book because the offer carries no material id.
static func row_key_of(offer: Dictionary, book: ProductionBook) -> String:
	var item_id := String(offer.get(HudCraftingVocab.OFFER_OUTPUT_ITEM_ID_KEY, ""))
	if item_id != "":
		return item_id
	var recipe_id := String(offer.get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))
	var material_id := String(offer.get(HudCraftingVocab.OFFER_OUTPUT_MATERIAL_ID_KEY, ""))
	if material_id == "":
		for output in book.outputs_of(recipe_id):
			if String(output[HudProductionVocab.KEY]).begins_with(HudProductionVocab.MATERIAL_KEY_PREFIX):
				return String(output[HudProductionVocab.KEY])
	if material_id != "":
		return HudCraftingVocab.LEDGER_MATERIAL_ROW_KEY_FORMAT % material_id
	return HudCraftingVocab.LEDGER_STOCK_ROW_KEY_FORMAT % recipe_id

## **THE RAIL'S GROUPS, in the ledger's own order** (`HudCraftingVocab.GROUP_ORDER`, headed with
## `GROUP_HEADS`): `[{group, head, goods}]`, each good carrying the scope's `held`, its `per_turn` made,
## its `turns` left and the `stock` those run on. A group with no tile is absent. The goods rail reorders
## these with `soonest_first`.
static func rail_groups(members: Array, book: ProductionBook) -> Array[Dictionary]:
	var flow_table := flows(members)
	var by_group: Dictionary = {}
	for good in goods(members, book):
		good[HudProductionVocab.GOOD_HELD] = held_of(good, members)
		good[HudProductionVocab.GOOD_PER_TURN] = float(
			(flow_table.get(good[HudProductionVocab.GOOD_KEY], {}) as Dictionary).get(HudProductionVocab.TOTAL, 0.0))
		good[HudProductionVocab.GOOD_TURNS] = turns_left(good[HudProductionVocab.GOOD_KEY], members)
		good[HudProductionVocab.GOOD_STOCK] = row_stock(good[HudProductionVocab.GOOD_KEY], members)
		var group := String(good[HudProductionVocab.GOOD_GROUP])
		if not by_group.has(group):
			by_group[group] = []
		(by_group[group] as Array).append(good)
	var out: Array[Dictionary] = []
	for group in HudCraftingVocab.GROUP_ORDER:
		var rows: Array = by_group.get(group, [])
		if rows.is_empty():
			continue
		rows = _by_urgency(rows, members)
		out.append({HudProductionVocab.GROUP: group,
			HudProductionVocab.HEAD: String(HudCraftingVocab.GROUP_HEADS[group]),
			HudProductionVocab.GOODS: rows})
	return out

## **WORN FIRST, UNTOUCHED LAST** — the order the ledger always opened on, because the player's question is
## "what am I about to lose?". The key is the PUBLISHED life severity, then the condition left, so a spent
## good leads its severity band; condition decides the ORDER while nothing prints it. Ranked on the item's
## first batch in wire order (the wear axis), the most urgent across the scope; a good with no equipment
## behind it sorts after everything with condition to report. Ties keep their wire order.
static func _by_urgency(rows: Array, members: Array) -> Array:
	var keyed: Array = []
	for index in range(rows.size()):
		keyed.append({"row": rows[index], "key": urgency_key(rows[index], members), "index": index})
	keyed.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["index"]) < int(b["index"]) if is_equal_approx(float(a["key"]), float(b["key"])) \
			else float(a["key"]) < float(b["key"]))
	var sorted: Array = []
	for entry in keyed:
		sorted.append(entry["row"])
	return sorted

## **THE GOODS RAIL'S ORDER**: `rail_groups` with each group's falling goods first, soonest first, the rest
## as they came. The groups passed in are left as they are.
static func soonest_first(groups: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for group_variant in groups:
		var group: Dictionary = (group_variant as Dictionary).duplicate()
		group[HudProductionVocab.GOODS] = _by_turns(group[HudProductionVocab.GOODS])
		out.append(group)
	return out

static func _by_turns(rows: Array) -> Array:
	var falling: Array = []
	var steady: Array = []
	for index in range(rows.size()):
		var turns := float((rows[index] as Dictionary)[HudProductionVocab.GOOD_TURNS])
		if turns < 0.0:
			steady.append(rows[index])
		else:
			falling.append({"row": rows[index], "turns": turns, "index": index})
	falling.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["index"]) < int(b["index"]) if is_equal_approx(float(a["turns"]), float(b["turns"])) \
			else float(a["turns"]) < float(b["turns"]))
	var sorted: Array = []
	for entry in falling:
		sorted.append(entry["row"])
	sorted.append_array(steady)
	return sorted

static func urgency_key(good: Dictionary, members: Array) -> float:
	var unknown := float(HudCraftingVocab.LIFE_SEVERITY_RANK_UNKNOWN) * HudConst.PROGRESS_PERCENT_SCALE
	if String(good[HudProductionVocab.GOOD_KIND]) != HudProductionVocab.KIND_ITEM:
		return unknown
	var best := unknown
	for band in members:
		for batch_variant in (band as Dictionary).get(HudCraftingVocab.BAND_EQUIPMENT_BATCHES_KEY, []):
			if not (batch_variant is Dictionary) or String((batch_variant as Dictionary).get(
					HudCraftingVocab.EQUIPMENT_ITEM_ID_KEY, "")) != String(good[HudProductionVocab.GOOD_ID]):
				continue
			var batch: Dictionary = batch_variant
			var rank: int = HudCraftingVocab.LIFE_SEVERITY_RANK.get(
				String(batch.get(HudCraftingVocab.EQUIPMENT_LIFE_SEVERITY_KEY, "")),
				HudCraftingVocab.LIFE_SEVERITY_RANK_UNKNOWN)
			best = minf(best, float(rank) * HudConst.PROGRESS_PERCENT_SCALE
				+ clampf(float(batch.get(HudCraftingVocab.EQUIPMENT_REMAINING_KEY, 0.0)), 0.0, HudConst.PROGRESS_PERCENT_SCALE))
			break
	return best

## One good by key out of a set of groups, `{}` when it is gone.
static func good_in(groups: Array, key: String) -> Dictionary:
	for group in groups:
		for good in (group as Dictionary)[HudProductionVocab.GOODS]:
			if String((good as Dictionary)[HudProductionVocab.GOOD_KEY]) == key:
				return good
	return {}

# ---- held ----------------------------------------------------------------------------------------

## How many of the good the scope holds: units of an item, or the sum of a material's piles.
static func held_of(good: Dictionary, members: Array) -> float:
	if String(good[HudProductionVocab.GOOD_KIND]) == HudProductionVocab.KIND_MATERIAL:
		return material_held(members, String(good[HudProductionVocab.GOOD_ID]))
	var total := 0
	for band in members:
		for batch_variant in (band as Dictionary).get(HudCraftingVocab.BAND_EQUIPMENT_BATCHES_KEY, []):
			if batch_variant is Dictionary and String((batch_variant as Dictionary).get(
					HudCraftingVocab.EQUIPMENT_ITEM_ID_KEY, "")) == String(good[HudProductionVocab.GOOD_ID]):
				total += int((batch_variant as Dictionary).get(HudCraftingVocab.EQUIPMENT_COUNT_KEY, 0))
	return float(total)

static func material_held(members: Array, material_id: String) -> float:
	var total := 0.0
	for band in members:
		for batch_variant in (band as Dictionary).get(HudCraftingVocab.BAND_MATERIAL_BATCHES_KEY, []):
			if batch_variant is Dictionary and String((batch_variant as Dictionary).get(
					HudCraftingVocab.BATCH_MATERIAL_ID_KEY, "")) == material_id:
				total += float((batch_variant as Dictionary).get(HudCraftingVocab.BATCH_AMOUNT_KEY, 0.0))
	return total

## An item's held count, one line per grade, best first — `[{grade, count}]`. Counts are summed across
## batches sharing a grade (wear is not this view's fact) and a grade outside the published legend
## sorts last.
static func grade_lines(good: Dictionary, members: Array, book: ProductionBook) -> Array[Dictionary]:
	var counts: Dictionary = {}
	for band in members:
		for batch_variant in (band as Dictionary).get(HudCraftingVocab.BAND_EQUIPMENT_BATCHES_KEY, []):
			if not (batch_variant is Dictionary):
				continue
			var batch: Dictionary = batch_variant
			if String(batch.get(HudCraftingVocab.EQUIPMENT_ITEM_ID_KEY, "")) != String(good[HudProductionVocab.GOOD_ID]):
				continue
			var count := int(batch.get(HudCraftingVocab.EQUIPMENT_COUNT_KEY, 0))
			if count <= 0:
				continue
			var grade := String(batch.get(HudCraftingVocab.EQUIPMENT_GRADE_KEY, ""))
			counts[grade] = int(counts.get(grade, 0)) + count
	var grades: Array = counts.keys()
	grades.sort_custom(func(a: String, b: String) -> bool: return grade_rung(a, book) > grade_rung(b, book))
	var lines: Array[Dictionary] = []
	for grade in grades:
		lines.append({HudProductionVocab.GRADE: String(grade), HudProductionVocab.COUNT: int(counts[grade])})
	return lines

## Where a grade sits in the published legend, ascending; `-1` for a name the legend does not carry.
static func grade_rung(grade: String, book: ProductionBook) -> int:
	if grade == "":
		return -1
	for i in range(book.legend.size()):
		if book.legend[i] is Dictionary and String((book.legend[i] as Dictionary).get(
				HudCraftingVocab.BAND_LEGEND_NAME_KEY, "")) == grade:
			return i
	return -1

## A grade chip's tint is the rung's POSITION in the legend, never a match on its name.
static func grade_color(grade: String, book: ProductionBook) -> Color:
	var rung := grade_rung(grade, book)
	var top := book.legend.size() - 1
	if rung == top:
		return HudCraftingVocab.OWNED_GRADE_TOP_COLOR
	if rung == top - 1:
		return HudCraftingVocab.OWNED_GRADE_HIGH_COLOR
	if rung == 0:
		return HudCraftingVocab.OWNED_GRADE_LOW_COLOR
	return HudCraftingVocab.OWNED_GRADE_MID_COLOR

## A material's lots in the scope, `[{amount, readings}]` in wire order. **One band lists each of its batches**;
## **several bands merge into one lot per reading** (the same axes at the same bands), amounts summed — a
## people holding twenty identical lots is one line of the total, not twenty.
static func lots_of(material_id: String, members: Array) -> Array[Dictionary]:
	var lots: Array[Dictionary] = []
	var merged := {}
	for band in members:
		for batch_variant in (band as Dictionary).get(HudCraftingVocab.BAND_MATERIAL_BATCHES_KEY, []):
			if not (batch_variant is Dictionary) or String((batch_variant as Dictionary).get(
					HudCraftingVocab.BATCH_MATERIAL_ID_KEY, "")) != material_id:
				continue
			if members.size() == 1:
				lots.append(batch_variant)
				continue
			var signature := _reading_signature(batch_variant)
			if merged.has(signature):
				var lot: Dictionary = lots[int(merged[signature])]
				lot[HudCraftingVocab.BATCH_AMOUNT_KEY] = float(lot.get(HudCraftingVocab.BATCH_AMOUNT_KEY, 0.0)) \
					+ float((batch_variant as Dictionary).get(HudCraftingVocab.BATCH_AMOUNT_KEY, 0.0))
			else:
				merged[signature] = lots.size()
				# A copy: summing into the wire's own batch would change the band's published figure.
				lots.append((batch_variant as Dictionary).duplicate())
	return lots

## The identity of a lot across bands: its readings as `axis:band` clauses in axis order.
static func _reading_signature(batch: Dictionary) -> String:
	var clauses: Array[String] = []
	for reading_variant in batch.get(HudCraftingVocab.BATCH_READINGS_KEY, []):
		if reading_variant is Dictionary:
			clauses.append(HudCraftingVocab.CHARACTERISTIC_CHIP_FORMAT % [
				String((reading_variant as Dictionary).get(HudCraftingVocab.READING_AXIS_KEY, "")),
				String((reading_variant as Dictionary).get(HudCraftingVocab.READING_BAND_NAME_KEY, ""))])
	clauses.sort()
	return "|".join(clauses)

# ---- made and used per turn ----------------------------------------------------------------------

## The good key a store row belongs to: a material's is the ledger's `material:<id>`, anything else its id.
static func key_of_row(row: Dictionary) -> String:
	var good := String(row["good"])
	if String(row["group"]) == HudStoresVocab.GROUP_MATERIAL:
		return HudCraftingVocab.LEDGER_MATERIAL_ROW_KEY_FORMAT % good
	return good

## The store rows the scope's bands hold for one good, one per band that has one.
static func rows_of(good_key: String, members: Array) -> Array:
	var out: Array = []
	for band in members:
		for row in (band as Dictionary).get(HudStoresVocab.KEY_ROWS, []):
			if key_of_row(row) == good_key:
				out.append(row)
	return out

## **WHAT THE SCOPE MAKES AND USES EACH TURN, by good**: `{good_key: {total, used_total, made: {source:
## amount}, used: {source: amount}, places: {entity: amount made}}}`. A good nothing makes or uses is absent.
static func flows(members: Array) -> Dictionary:
	var table: Dictionary = {}
	for band_variant in members:
		var band: Dictionary = band_variant
		var entity := int(band.get("entity", ProductionScope.NO_ENTITY))
		for row_variant in band.get(HudStoresVocab.KEY_ROWS, []):
			var row: Dictionary = row_variant
			var key := key_of_row(row)
			for flow in row["made"]:
				var entry := _flow_entry(table, key)
				var amount := float(flow["amount"])
				_add_source(entry[HudProductionVocab.MADE], String(flow["source"]), amount)
				entry[HudProductionVocab.TOTAL] = float(entry[HudProductionVocab.TOTAL]) + amount
				var places: Dictionary = entry[HudProductionVocab.PLACES]
				places[entity] = float(places.get(entity, 0.0)) + amount
			for flow in row["used"]:
				var entry := _flow_entry(table, key)
				var amount := float(flow["amount"])
				_add_source(entry[HudProductionVocab.USED], String(flow["source"]), amount)
				entry[HudProductionVocab.USED_TOTAL] = float(entry[HudProductionVocab.USED_TOTAL]) + amount
	return table

static func _flow_entry(table: Dictionary, key: String) -> Dictionary:
	if not table.has(key):
		table[key] = {HudProductionVocab.TOTAL: 0.0, HudProductionVocab.USED_TOTAL: 0.0,
			HudProductionVocab.MADE: {}, HudProductionVocab.USED: {}, HudProductionVocab.PLACES: {}}
	return table[key]

static func _add_source(by_source: Dictionary, source: String, amount: float) -> void:
	by_source[source] = float(by_source.get(source, 0.0)) + amount

# ---- how long it lasts ---------------------------------------------------------------------------

## The stock the scope's store rows hold of a good.
static func row_stock(good_key: String, members: Array) -> float:
	var total := 0.0
	for row in rows_of(good_key, members):
		total += float(row["stock"])
	return total

## **TURNS LEFT**, or `HudStoresVocab.NO_RUNOUT` while the good is not falling. One band reads its row's
## published `runout`; several read total stock over their total net fall.
static func turns_left(good_key: String, members: Array) -> float:
	var rows := rows_of(good_key, members)
	if rows.is_empty():
		return HudStoresVocab.NO_RUNOUT
	if members.size() == 1:
		return float(rows[0]["runout"])
	var net := 0.0
	for row in rows:
		net += float(row["net"])
	if net >= 0.0:
		return HudStoresVocab.NO_RUNOUT
	return row_stock(good_key, members) / -net

## How urgent a falling good is, against the published `stock_warning` cuts. The cuts are compared with the
## whole number of turns the player is shown, so one figure always has one tone.
static func tone_of(turns: float, warning: Dictionary) -> StringName:
	if turns < 0.0:
		return HudProductionVocab.TONE_QUIET
	var shown := whole_turns(turns)
	if shown <= float(warning[HudProductionVocab.WARNING_DANGER_KEY]):
		return HudProductionVocab.TONE_DANGER
	if shown <= float(warning[HudProductionVocab.WARNING_WARN_KEY]):
		return HudProductionVocab.TONE_WARN
	return HudProductionVocab.TONE_QUIET

## Turns left as a whole number, rounded down.
static func whole_turns(turns: float) -> int:
	return int(floorf(turns + HudProductionVocab.TURNS_EPSILON))

## The words for a falling good's turns left.
static func turns_text(turns: float, stock: float) -> String:
	var whole := whole_turns(turns)
	if whole < 1:
		return HudProductionVocab.LASTS_OUT if stock <= HudProductionVocab.STOCK_EPSILON \
			else HudProductionVocab.LASTS_THIS_TURN
	if whole > HudProductionVocab.LASTS_CAP_TURNS:
		return HudProductionVocab.LASTS_CAPPED_FORMAT % HudProductionVocab.LASTS_CAP_TURNS
	if whole == 1:
		return HudProductionVocab.LASTS_ONE
	return HudProductionVocab.LASTS_MANY_FORMAT % whole

## The goods of these rail groups at danger tone, soonest first.
static func running_out(groups: Array, warning: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for group in groups:
		for good in (group as Dictionary)[HudProductionVocab.GOODS]:
			var turns := float((good as Dictionary)[HudProductionVocab.GOOD_TURNS])
			if turns >= 0.0 and tone_of(turns, warning) == HudProductionVocab.TONE_DANGER:
				out.append(good)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a[HudProductionVocab.GOOD_TURNS]) < float(b[HudProductionVocab.GOOD_TURNS]))
	return out

# ---- places --------------------------------------------------------------------------------------

## **THE PLACES IN SCOPE, THOSE MAKING THE GOOD FIRST** — `[{entity, name, state, amount}]`. `state`
## is the worst of the band's orders making it (`ProductionStates`), `&""` for a band whose only source
## is its own gathering; `amount` is what its store row says it makes a turn.
static func benches_for(good_key: String, members: Array, book: ProductionBook) -> Array[Dictionary]:
	var places: Dictionary = (flows(members).get(good_key, {}) as Dictionary).get(HudProductionVocab.PLACES, {})
	var making: Array[Dictionary] = []
	var rest: Array[Dictionary] = []
	for band_variant in members:
		var band: Dictionary = band_variant
		var entity := int(band.get("entity", ProductionScope.NO_ENTITY))
		var orders: Array = []
		for order in ProductionStates.orders_of(band):
			if order is Dictionary and order_makes(order, good_key, book):
				orders.append(order)
		var row := {
			HudProductionVocab.ENTITY: entity,
			HudProductionVocab.NAME: TribeRoster.band_label(band),
			HudProductionVocab.STATE: ProductionStates.worst_of(orders) if not orders.is_empty() else &"",
			HudProductionVocab.AMOUNT: float(places.get(entity, 0.0)),
		}
		if not orders.is_empty() or float(places.get(entity, 0.0)) > 0.0:
			making.append(row)
		else:
			rest.append(row)
	making.append_array(rest)
	return making

static func order_makes(order: Dictionary, good_key: String, book: ProductionBook) -> bool:
	for output in book.outputs_of(String(order.get(HudCraftingVocab.ORDER_RECIPE_ID_KEY, ""))):
		if String(output[HudProductionVocab.KEY]) == good_key:
			return true
	return false

## The entities of the bands whose bench is making the good — what the map rings pale.
static func making_entities(good_key: String, bands: Array, book: ProductionBook) -> Array[int]:
	var out: Array[int] = []
	for band in bands:
		for order in ProductionStates.orders_of(band):
			if order is Dictionary and order_makes(order, good_key, book):
				out.append(int((band as Dictionary).get("entity", ProductionScope.NO_ENTITY)))
				break
	return out

# ---- made from -----------------------------------------------------------------------------------

## **WHAT THE GOOD IS MADE FROM** — the suggested recipe's inputs, `[{key, name, held, needed}]`, each
## `held` across the scope against `needed` for one pass. `[]` for a raw material.
static func inputs_of(good: Dictionary, members: Array, book: ProductionBook) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var offer: Dictionary = good[HudProductionVocab.GOOD_OFFER]
	var recipe := book.recipe(String(offer.get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, "")))
	for input_variant in recipe.get(HudCraftingVocab.RECIPE_INPUTS_KEY, []):
		if not (input_variant is Dictionary):
			continue
		var material_id := String((input_variant as Dictionary).get(HudCraftingVocab.RECIPE_INPUT_MATERIAL_ID_KEY, ""))
		out.append({
			HudProductionVocab.KEY: HudCraftingVocab.LEDGER_MATERIAL_ROW_KEY_FORMAT % material_id,
			HudProductionVocab.NAME: material_id.capitalize(),
			HudProductionVocab.HELD: material_held(members, material_id),
			HudProductionVocab.NEEDED: float((input_variant as Dictionary).get(HudCraftingVocab.RECIPE_INPUT_AMOUNT_KEY, 0.0)),
		})
	return out

# ---- crew ----------------------------------------------------------------------------------------

## How many crafters work the scope's benches — the sim's own per-bench crew total.
static func crafters_of(members: Array) -> int:
	var total := 0
	for band in members:
		total += int(((band as Dictionary).get(HudCraftingVocab.BAND_BENCH_KEY, {}) as Dictionary).get(
			HudCraftingVocab.BENCH_WORKERS_KEY, 0))
	return total

## How many benches the scope has — one per band that has a bench at all.
static func benches_in(members: Array) -> int:
	var total := 0
	for band in members:
		if (band as Dictionary).get(HudCraftingVocab.BAND_BENCH_KEY, null) is Dictionary:
			total += 1
	return total
