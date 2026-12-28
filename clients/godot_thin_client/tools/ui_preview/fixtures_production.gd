class_name FixturesProduction
extends RefCounted

## **REALISTIC BENCH STATES FOR THE PRODUCTION OVERLAY.** Shaped as the sim publishes them: a WORKING order
## carries a crew (`crew_at_tool` / `crew_by_hand`) and no refusal; an order the sim could not staff carries
## the neutral `No spare hands this turn`; one it could not draw material for carries a `danger` shortage.
## The bench's `workers` is the sum of the crews, so the header's `R of M running` agrees with the rows.
## Built on `CraftingFixtures`'s reference fixtures; `fx` is that instance.

const CLUBS_BONE_SHORT := "Short 1.2 bone"
const WITHY_BASKETS_RECIPE := "baskets_withy_extra"
const COARSE_BASKETS_RECIPE := "baskets_coarse"
const FINE_BASKETS_RECIPE := "baskets_fine"
const CLUBS_WOOD_RECIPE := "clubs_wood"
const BASKETS_ITEM := "baskets"
const EXTRA_RECIPE_WORK := 5.0

## Seven orders, the kit order's two parts among them: three crewed and working, one kit part short of
## hide (danger), and three the sim could not staff (neutral). `kit_orders` carries the stalking kit.
static func busy_band(fx) -> Dictionary:
	var band: Dictionary = fx._kit_band()
	band["craft_suggestions"] = fx._craft_suggestions()
	var bench: Dictionary = fx._bench()
	var basket: Dictionary = fx._basket_order()
	var spears_part: Dictionary = fx._kit_part(CraftingFixtures.SPEARS_FLINT_RECIPE, CraftingFixtures.KIT_ORDER_SPEARS_COUNT,
		CraftingFixtures.KIT_ORDER_SPEARS_MADE, CraftingFixtures.BENCH_PROGRESS, true)
	spears_part["crew_by_hand"] = CraftingFixtures.BENCH_SPEARS_CREW
	spears_part["crew_cap"] = CraftingFixtures.SPEARS_CREW_CAP
	spears_part["rate_per_turn"] = CraftingFixtures.SPEARS_RATE
	var sled_part: Dictionary = fx._kit_part(CraftingFixtures.SLED_FRAMED_RECIPE, CraftingFixtures.KIT_ORDER_SLED_COUNT, 0, 0.0,
		false, "Short 3.0 hide")
	sled_part["crew_cap"] = 1
	var traps: Dictionary = fx._order("traps", 1, 0, 0.0, false, CraftingFixtures.SPARE_HANDS_REASON,
		HudCraftingVocab.SEVERITY_NEUTRAL, {"crew_cap": 1})
	var clubs: Dictionary = fx._order("clubs", 2, 0, 0.0, false, CLUBS_BONE_SHORT,
		HudCraftingVocab.SEVERITY_DANGER, {"crew_cap": 1, "priority": "low"})
	var sled: Dictionary = fx._sled_order()
	var hands: Dictionary = fx._order(CraftingFixtures.BASKETS_REED_RECIPE, 3, 0, 0.0, false,
		CraftingFixtures.SPARE_HANDS_REASON, HudCraftingVocab.SEVERITY_NEUTRAL, {"crew_cap": 2})
	bench["orders"] = [basket, spears_part, sled_part, traps, clubs, sled, hands]
	bench["workers"] = CraftingFixtures.BENCH_CREW + CraftingFixtures.BENCH_SPEARS_CREW
	bench["kit_orders"] = [{"id": CraftingFixtures.KIT_ORDER_ID, "kit_id": CraftingFixtures.KIT_STALKING,
		"kits": CraftingFixtures.KIT_ORDER_KITS, "done": CraftingFixtures.KIT_ORDER_DONE,
		"kits_made": CraftingFixtures.KIT_ORDER_KITS_MADE}]
	band["bench"] = bench
	return band

## The recipe book with two more basket recipes, each with real material costs, so a Make picker has three
## recipes to compare.
static func three_basket_book(fx) -> Array:
	var book: Array = fx._kit_recipe_book()
	book.append(fx._tool_recipe(COARSE_BASKETS_RECIPE, "Baskets", "weaving", [["fibre", 14.0, ""], ["wood", 1.0, ""]]))
	book.append(fx._tool_recipe(FINE_BASKETS_RECIPE, "Baskets", "weaving", [["fibre", 26.0, ""], ["hide", 1.0, ""]]))
	for recipe in book:
		var id := String((recipe as Dictionary).get("id", ""))
		if id == COARSE_BASKETS_RECIPE or id == FINE_BASKETS_RECIPE:
			(recipe as Dictionary)["outputs"] = [{"equipment_id": BASKETS_ITEM, "material_id": "", "amount": 1.0}]
	return book

## The band's offers for baskets, plus the coarse and fine recipes (same item, labelled, with a grade line).
static func with_three_basket_recipes(fx, band: Dictionary) -> void:
	var offers: Array = band["craft_offers"]
	var labels := {COARSE_BASKETS_RECIPE: "Coarse", FINE_BASKETS_RECIPE: "Fine"}
	var grades := {COARSE_BASKETS_RECIPE: "fair", FINE_BASKETS_RECIPE: "excellent"}
	for recipe_id in labels:
		offers.append(fx._offer(recipe_id, "Baskets", HudCraftingVocab.GROUP_TOOL, BASKETS_ITEM, true, "",
			HudCraftingVocab.SEVERITY_NEUTRAL, [], false, {"recipe_label": labels[recipe_id],
			"makes": grades[recipe_id], "lasts": "2500 gathered", "suggested": false}))
	band["craft_offers"] = offers

# ---- store rows ----------------------------------------------------------------------------------

## What each good is made and used by APART from the bench, a turn: `good -> [made by work, {source: used}]`.
const STANDING_MATERIALS := {
	"wood": [0.5, {"upkeep": 1.0, "roads": 0.6, "builds": 1.4}],
	"stone": [0.0, {"builds": 4.0}],
	"hide": [0.5, {"upkeep": 0.4}],
	"fibre": [6.0, {"upkeep": 0.2}],
}
const STANDING_KIT := {
	"baskets": [0.0, {"work": 1.5}],
	"spears": [0.0, {"work": 0.25, "fighting": 1.0}],
	"clubs": [0.0, {"fighting": 0.25}],
	"sled": [0.0, {"work": 0.05}],
}
## `levers` as `logistics_config.json` ships them.
const STOCK_WARNING := {"danger_turns": 2.0, "warn_turns": 6.0, "ring_turns": 12.0}

## One `store_rows` row, its `use`, `net` and `runout` following from `made` and `used` (`[[source, amount]]`).
static func store_row(good: String, group: String, stock: float, made: Array, used: Array) -> Dictionary:
	var made_rows: Array = []
	var used_rows: Array = []
	var made_total := 0.0
	var used_total := 0.0
	for flow in made:
		made_rows.append({"source": String(flow[0]), "amount": float(flow[1])})
		made_total += float(flow[1])
	for flow in used:
		used_rows.append({"source": String(flow[0]), "amount": float(flow[1])})
		used_total += float(flow[1])
	var net := made_total - used_total
	return {"good": good, "group": group, "stock": stock, "use": used_total, "use_per_turn": used_total, "net": net,
		"forecast": stock + net, "runout": stock / -net if net < 0.0 else HudStoresVocab.NO_RUNOUT,
		"made": made_rows, "used": used_rows, "goal": 0.0, "goal_turns": false, "goal_value": 0, "hands": 0.0,
		"short": 0, "status": HudStoresVocab.STATUS_KEPT_UP, "urgency": HudStoresVocab.URGENCY_ROUTINE,
		"give_hungry": 0, "give_slipping": 0, "give_routine": 0, "people_without": 0.0, "committed": 0.0,
		"making": 0, "maker_band": 0}

## The band's store rows: what its staffed bench orders make and draw a turn (`rate_per_turn / work` passes of the
## recipe in `book`), over the standing figures above, against the stock its batches hold.
static func store_rows(band: Dictionary, book: Array) -> Array:
	var made := {}
	var used := {}
	var materials := {}
	var bench: Variant = band.get("bench", null)
	for order in ((bench as Dictionary).get("orders", []) if bench is Dictionary else []):
		var work := float(order.get("work", 0.0))
		var passes: float = float(order.get("rate_per_turn", 0.0)) / work if work > 0.0 else 0.0
		if passes <= 0.0:
			continue
		for recipe in book:
			if String(recipe.get("id", "")) != String(order.get("recipe_id", "")):
				continue
			for output in recipe.get("outputs", []):
				var material := String(output.get("material_id", ""))
				var good := material if material != "" else String(output.get("equipment_id", ""))
				if material != "":
					materials[good] = true
				_add(made, good, "bench", passes * float(output.get("amount", 0.0)))
			for input in recipe.get("inputs", []):
				var material := String(input.get("material_id", ""))
				materials[material] = true
				_add(used, material, "bench", passes * float(input.get("amount", 0.0)))
	for material in STANDING_MATERIALS:
		materials[material] = true
		if float(STANDING_MATERIALS[material][0]) > 0.0:
			_add(made, material, "work", float(STANDING_MATERIALS[material][0]))
		for source in STANDING_MATERIALS[material][1]:
			_add(used, material, source, float(STANDING_MATERIALS[material][1][source]))
	for item in STANDING_KIT:
		for source in STANDING_KIT[item][1]:
			_add(used, item, source, float(STANDING_KIT[item][1][source]))
	var goods := {}
	for table in [made, used]:
		for good in table:
			goods[good] = true
	var rows: Array = []
	for good in goods:
		var is_material: bool = materials.has(good)
		var stock := 0.0
		for batch in band.get("material_batches" if is_material else "equipment_batches", []):
			if String(batch.get("material_id" if is_material else "item_id", "")) == good:
				stock += float(batch.get("amount" if is_material else "count", 0.0))
		rows.append(store_row(good, HudStoresVocab.GROUP_MATERIAL if is_material else HudStoresVocab.GROUP_KIT, stock,
			_pairs(made.get(good, {})), _pairs(used.get(good, {}))))
	return rows

static func _add(table: Dictionary, good: String, source: String, amount: float) -> void:
	if not table.has(good):
		table[good] = {}
	table[good][source] = float(table[good].get(source, 0.0)) + amount

static func _pairs(by_source: Dictionary) -> Array:
	var out: Array = []
	for source in by_source:
		out.append([source, by_source[source]])
	return out
