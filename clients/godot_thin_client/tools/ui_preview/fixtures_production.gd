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
