class_name ProductionKits
extends RefCounted

## **THE KIT ARITHMETIC** — what a kit is claimed for, what is equipped, what one kit costs to rebuild and the
## picker's whole answer for N kits. All-`static` and pure over the band and the recipe book, so the rendered
## row and picker agree with what Start sends. Every figure is the sim's; the only arithmetic is the exact
## kind the picker states (`passes = ceil(kits / output_per_pass)`, `need[m] = Σ passes × amount` against
## `materials_free`).

static func needs_of(band: Dictionary) -> Array:
	var needs: Array = []
	for need_variant in band.get(HudCraftingVocab.BAND_KIT_NEEDS_KEY, []):
		if need_variant is Dictionary:
			needs.append(need_variant)
	return needs

static func need_in(band: Dictionary, kit_id: String) -> Dictionary:
	for need in needs_of(band):
		if String((need as Dictionary).get(HudCraftingVocab.KIT_NEED_KIT_ID_KEY, "")) == kit_id:
			return need
	return {}

## The kit's own words: the sim's `display_name`, or the id of a kit the catalogue never named.
static func kit_name(need: Dictionary, fallback_id: String = "") -> String:
	var named := String(need.get(HudCraftingVocab.KIT_NEED_DISPLAY_NAME_KEY, ""))
	if named != "":
		return named
	return String(need.get(HudCraftingVocab.KIT_NEED_KIT_ID_KEY, fallback_id))

static func job_words(need: Dictionary) -> Dictionary:
	var jobs: Array = need.get(HudCraftingVocab.KIT_NEED_JOBS_KEY, [])
	if jobs.size() != 1:
		return HudCraftingVocab.KIT_MULTI_JOB_WORDS
	var job := String(jobs[0])
	var words: Dictionary = HudCraftingVocab.KIT_JOB_WORDS.get(job, HudCraftingVocab.KIT_MULTI_JOB_WORDS)
	var reused := ProductionSuggestionText.job_crew_noun(job)
	if reused == "":
		return words
	var merged := words.duplicate()
	merged[HudCraftingVocab.KIT_JOB_NOUN_KEY] = reused.to_lower()
	return merged

## How many people one unit of the item serves; never below one.
static func workers_per_unit(item: Dictionary) -> int:
	return maxi(int(item.get(HudCraftingVocab.KIT_ITEM_WORKERS_PER_UNIT_KEY, 1)), 1)

## **WHAT A KIT ITEM IS CLAIMED FOR, IN PEOPLE, AND HOW MANY OF THOSE ARE EQUIPPED.** `need` / `equipped` are
## the CLAIM against what is held (`ceil(claimed) × workers_per_unit`) and drive the shortage logic — a row
## held at 0 workers still asks one head, so the claim is right to count it. `people` / `people_equipped` are
## the HEADS on the kit's work for the `N of M` cell and the `All N …` line: a take row counts its `workers`
## and the heads its `kit_toe` line holds. A claim no take row accounts for (pools, builds, upkeep) keeps the
## claim reading. `{}` for an item nothing claims.
static func item_claim(item: Dictionary, band: Dictionary, kit_id: String) -> Dictionary:
	var claimed := float(item.get(HudCraftingVocab.KIT_ITEM_CLAIMED_KEY, 0.0))
	if claimed < HudCraftingVocab.KIT_CLAIMED_MIN:
		return {}
	var per_unit := workers_per_unit(item)
	var need := ceili(claimed - HudCraftingVocab.KIT_CLAIMED_MIN) * per_unit
	var held := int(item.get(HudCraftingVocab.KIT_ITEM_HAVE_KEY, 0)) * per_unit
	var item_id := String(item.get(HudCraftingVocab.KIT_ITEM_ID_KEY, ""))
	var row_heads := 0
	var row_held := 0
	var row_units := 0.0
	for row_variant in band.get(HudCraftingVocab.BAND_LABOR_ASSIGNMENTS_KEY, []):
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		var row_kit := String(row.get(HudCraftingVocab.ASSIGNMENT_KIT_ID_KEY, ""))
		if row_kit != "" and row_kit != kit_id:
			continue
		for line_variant in row.get(HudCraftingVocab.ASSIGNMENT_KIT_TOE_KEY, []):
			if not (line_variant is Dictionary):
				continue
			var line: Dictionary = line_variant
			if String(line.get(HudCraftingVocab.TOE_ITEM_ID_KEY, "")) != item_id:
				continue
			row_units += float(line.get(HudCraftingVocab.TOE_REQUIRED_KEY, 0.0))
			var crew := maxi(int(row.get(HudCraftingVocab.ASSIGNMENT_WORKERS_KEY, 0)), 0)
			var filled_heads := ceili(float(line.get(HudCraftingVocab.TOE_FILLED_KEY, 0.0)) * per_unit
				- HudCraftingVocab.KIT_CLAIMED_MIN)
			row_heads += crew
			row_held += mini(crew, filled_heads)
	var other_units := maxf(claimed - row_units, 0.0)
	var other_need := 0
	if other_units >= HudCraftingVocab.KIT_CLAIMED_MIN:
		other_need = ceili(other_units - HudCraftingVocab.KIT_CLAIMED_MIN) * per_unit
	var other_held := mini(maxi(held - row_held, 0), other_need)
	return {"need": need, "equipped": mini(held, need),
		"people": row_heads + other_need, "people_equipped": row_held + other_held}

## `materials_free` as `{material_id: amount}` — what the queue's claims leave over.
static func materials_free_of(band: Dictionary) -> Dictionary:
	var free := {}
	for entry_variant in band.get(HudCraftingVocab.BAND_MATERIALS_FREE_KEY, []):
		if entry_variant is Dictionary:
			var entry: Dictionary = entry_variant
			free[String(entry.get(HudCraftingVocab.MATERIAL_AMOUNT_MATERIAL_ID_KEY, ""))] = float(
				entry.get(HudCraftingVocab.MATERIAL_AMOUNT_AMOUNT_KEY, 0.0))
	return free

## A recipe's inputs as `[[material_id, amount], …]`, one pair per material in first-seen order.
static func input_pairs(inputs: Variant) -> Array:
	var pairs: Array = []
	var slot := {}
	if not (inputs is Array):
		return pairs
	for input_variant in inputs:
		if not (input_variant is Dictionary):
			continue
		var input: Dictionary = input_variant
		var material := String(input.get(HudCraftingVocab.MATERIAL_AMOUNT_MATERIAL_ID_KEY, ""))
		var amount := float(input.get(HudCraftingVocab.MATERIAL_AMOUNT_AMOUNT_KEY, 0.0))
		if slot.has(material):
			(pairs[int(slot[material])] as Array)[1] = float((pairs[int(slot[material])] as Array)[1]) + amount
		else:
			slot[material] = pairs.size()
			pairs.append([material, amount])
	return pairs

## How many times a recipe runs to make `count` of its item.
static func passes_for(count: int, output_per_pass: float) -> int:
	var yielded := output_per_pass if output_per_pass > 0.0 else float(HudCraftingVocab.KIT_DEFAULT_OUTPUT_PER_PASS)
	return ceili(float(count) / yielded)

## An item's offers and the suggested one, as the picker and the row read them.
static func offers_of(band: Dictionary, item_id: String, book: ProductionBook) -> Array:
	return ProductionMakePicker.offers_for(band, item_id, book)

## The recipes of a kit item the player may QUEUE — `queueable` on the item's `craftOffers`, the server's own
## enqueue test — as `[{recipe_id, label, output_per_pass, inputs}]`, kit-need order.
static func item_choices(item: Dictionary, offers: Array) -> Array:
	var offers_by_recipe := {}
	for offer_variant in offers:
		offers_by_recipe[String((offer_variant as Dictionary).get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))] = offer_variant
	var choices: Array = []
	for recipe_variant in item.get(HudCraftingVocab.KIT_ITEM_RECIPES_KEY, []):
		if not (recipe_variant is Dictionary):
			continue
		var recipe: Dictionary = recipe_variant
		var recipe_id := String(recipe.get(HudCraftingVocab.KIT_RECIPE_ID_KEY, ""))
		var offer: Dictionary = offers_by_recipe.get(recipe_id, {})
		if offer.is_empty() or not bool(offer.get(HudCraftingVocab.OFFER_QUEUEABLE_KEY, false)):
			continue
		choices.append({
			"recipe_id": recipe_id,
			"label": String(offer.get(HudCraftingVocab.OFFER_RECIPE_LABEL_KEY, "")),
			"output_per_pass": float(recipe.get(HudCraftingVocab.KIT_RECIPE_OUTPUT_PER_PASS_KEY, 0.0)),
			"inputs": input_pairs(recipe.get(HudCraftingVocab.KIT_RECIPE_INPUTS_KEY, [])),
		})
	return choices

## **THE RECIPE AN ITEM IS MADE WITH**: the player's pick while it is still queueable, else the offer the sim
## marked `suggested`, else the first queueable one.
static func chosen_recipe(picked: String, choices: Array, offers: Array) -> String:
	var suggested := String(ProductionMakePicker.refusal_of(offers).get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))
	for wanted in [picked, suggested]:
		if wanted == "":
			continue
		for choice in choices:
			if String((choice as Dictionary)["recipe_id"]) == wanted:
				return wanted
	return String((choices[0] as Dictionary)["recipe_id"]) if not choices.is_empty() else ""

## **THE PICKER'S WHOLE ANSWER FOR ONE KIT AT ONE COUNT OF KITS** — a kit order is a COUNT OF KITS, so every
## item is made `kits` times over and nothing about what the band holds or has queued nets it down.
## **NEED NEVER CAPS THE ORDER OR DISABLES START**: the one thing that does is an item with no queueable
## recipe, which the sim refuses. `picks` is `{item_id: recipe_id}` the player lit.
static func plan(need: Dictionary, band: Dictionary, book: ProductionBook, kits: int, picks: Dictionary) -> Dictionary:
	var free := materials_free_of(band)
	var items: Array = []
	var recipe_ids: Array = []
	var startable := true
	var needed := {}
	var material_order: Array = []
	for item_variant in need.get(HudCraftingVocab.KIT_NEED_ITEMS_KEY, []):
		if not (item_variant is Dictionary):
			continue
		var item: Dictionary = item_variant
		var item_id := String(item.get(HudCraftingVocab.KIT_ITEM_ID_KEY, ""))
		var offers := offers_of(band, item_id, book)
		var choices := item_choices(item, offers)
		var chosen := ""
		var reason := ""
		var severity := ""
		if choices.is_empty():
			startable = false
			var offer := ProductionMakePicker.refusal_of(offers)
			reason = String(offer.get(HudCraftingVocab.OFFER_REASON_KEY, ""))
			severity = String(offer.get(HudCraftingVocab.OFFER_SEVERITY_KEY, ""))
		else:
			chosen = chosen_recipe(String(picks.get(item_id, "")), choices, offers)
			recipe_ids.append(chosen)
			for choice in choices:
				if String((choice as Dictionary)["recipe_id"]) != chosen:
					continue
				var passes := passes_for(kits, float((choice as Dictionary)["output_per_pass"]))
				for pair in (choice as Dictionary)["inputs"]:
					var material := String((pair as Array)[0])
					if not needed.has(material):
						needed[material] = 0.0
						material_order.append(material)
					needed[material] = float(needed[material]) + float(passes) * float((pair as Array)[1])
		var owned := 0
		for batch_variant in band.get(HudCraftingVocab.BAND_EQUIPMENT_BATCHES_KEY, []):
			if batch_variant is Dictionary and String((batch_variant as Dictionary).get(
					HudCraftingVocab.EQUIPMENT_ITEM_ID_KEY, "")) == item_id:
				owned += int((batch_variant as Dictionary).get(HudCraftingVocab.EQUIPMENT_COUNT_KEY, 0))
		items.append({"item_id": item_id, "name": ProductionSuggestionText.item_name(item_id, offers),
			"owned": owned, "choices": choices, "chosen": chosen, "reason": reason, "severity": severity})
	var short: Array = []
	for material in material_order:
		var shortage := float(needed[material]) - float(free.get(material, 0.0))
		if shortage > HudCraftingVocab.KIT_SHORT_EPSILON:
			short.append([String(material), shortage])
	return {"items": items, "recipe_ids": recipe_ids, "short": short, "kits": kits,
		"queued_items": items.size() * kits, "startable": startable}

## **ONE KIT'S REBUILD COST** — each item at the recipe the sim suggests for it, the per-pass inputs summed by
## material. An item with no recipe row contributes nothing.
static func rebuild_pairs(need: Dictionary, band: Dictionary, book: ProductionBook) -> Array:
	var combined: Array = []
	for item_variant in need.get(HudCraftingVocab.KIT_NEED_ITEMS_KEY, []):
		var item: Dictionary = item_variant
		var recipes: Array = item.get(HudCraftingVocab.KIT_ITEM_RECIPES_KEY, [])
		if recipes.is_empty():
			continue
		var offers := offers_of(band, String(item.get(HudCraftingVocab.KIT_ITEM_ID_KEY, "")), book)
		var suggested := String(ProductionMakePicker.refusal_of(offers).get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))
		var recipe: Dictionary = recipes[0]
		for candidate in recipes:
			if String((candidate as Dictionary).get(HudCraftingVocab.KIT_RECIPE_ID_KEY, "")) == suggested:
				recipe = candidate
				break
		combined.append_array(recipe.get(HudCraftingVocab.KIT_RECIPE_INPUTS_KEY, []))
	return input_pairs(combined)

## **A KIT ROW READS CLAIMS, NOT THE HEADCOUNT** — `{in_use, reason, reason_ink, people_total,
## people_equipped}`. Three states, only the second a problem: nothing claims any item (`Not in use`, never
## red); something claimed and short (`<Item> N short`, with `, Q coming` and `, F finished, arrives next
## turn`; DANGER while any short item is not covered by its queue, INK_DIM once every one is); claimed and
## covered (`All N <noun> equipped`). The Owned figure reads the weakest claimed item.
static func state_of(need: Dictionary, band: Dictionary, book: ProductionBook) -> Dictionary:
	var kit_id := String(need.get(HudCraftingVocab.KIT_NEED_KIT_ID_KEY, ""))
	var words := job_words(need)
	var noun := String(words[HudCraftingVocab.KIT_JOB_NOUN_KEY])
	var in_use := false
	var need_total := 0
	var people_total := 0
	var people_equipped := 0
	var worst_deficit := -1
	var short_parts: Array[String] = []
	var any_uncovered := false
	for item_variant in need.get(HudCraftingVocab.KIT_NEED_ITEMS_KEY, []):
		var item: Dictionary = item_variant
		var item_id := String(item.get(HudCraftingVocab.KIT_ITEM_ID_KEY, ""))
		var item_name := ProductionSuggestionText.item_name(item_id, offers_of(band, item_id, book))
		var claim := item_claim(item, band, kit_id)
		if claim.is_empty():
			continue
		in_use = true
		var claim_need := int(claim["need"])
		var deficit := claim_need - int(claim["equipped"])
		if deficit > worst_deficit or (deficit == worst_deficit and claim_need > need_total):
			worst_deficit = deficit
			need_total = claim_need
			people_total = int(claim["people"])
			people_equipped = int(claim["people_equipped"])
		var short := int(item.get(HudCraftingVocab.KIT_ITEM_SHORT_KEY, 0))
		if short > 0:
			var queued := int(item.get(HudCraftingVocab.KIT_ITEM_QUEUED_KEY, 0))
			var part := HudCraftingVocab.KIT_REASON_SHORT_FORMAT % [item_name, short]
			var finished := clampi(int(item.get(HudCraftingVocab.KIT_ITEM_FINISHED_KEY, 0)), 0, queued)
			var still_to_make := queued - finished
			if still_to_make > 0:
				part += HudCraftingVocab.KIT_REASON_COMING_FORMAT % still_to_make
			if finished > 0:
				part += HudCraftingVocab.KIT_REASON_FINISHED_FORMAT % finished
			short_parts.append(part)
			# A finished unit covers the gap too, so the ink rule reads the TOTAL `queued`.
			if queued < short:
				any_uncovered = true
	var reason := ""
	var reason_ink: Color = HudStyle.INK_FAINT
	if not in_use:
		reason = HudCraftingVocab.KIT_REASON_NOT_IN_USE
	elif not short_parts.is_empty():
		reason = HudCraftingVocab.KIT_REASON_SHORT_SEPARATOR.join(short_parts)
		reason_ink = HudStyle.DANGER if any_uncovered else HudStyle.INK_DIM
	elif people_total <= 0:
		# Claimed, covered, and nobody on it (a row held at 0 asks a head it never sends).
		reason = HudCraftingVocab.KIT_REASON_NOT_IN_USE
	else:
		var all_noun := String(words[HudCraftingVocab.KIT_JOB_ONE_KEY]) if people_total == 1 else noun
		reason = HudCraftingVocab.KIT_REASON_ALL_FORMAT % [people_total, all_noun]
	return {"in_use": in_use, "reason": reason, "reason_ink": reason_ink,
		"people_total": people_total, "people_equipped": people_equipped}
