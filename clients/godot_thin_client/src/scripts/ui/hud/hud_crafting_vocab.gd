class_name HudCraftingVocab

## The MATERIALS & CRAFTING panel's vocabulary leaf (`docs/plan_crafting_and_materials.md` §7) — the
## wire keys it reads, the words it says, and the geometry the prototype measured. A DECLARATION
## BLOCK, exactly like `HudWorkVocab` and its siblings: a new label or threshold goes HERE rather than
## as a fresh `const` on the panel, which is the rule that keeps a const block from regrowing into a
## merge-conflict surface. Its one function is `apply_palette` — the tints below are `static var`
## because `HudStyle`'s palette is themed, and they are assigned there rather than initialized.
##
## **NOTHING HERE IS A REFUSAL, A GRADE, A SHORTFALL OR A LIFE WORDING.** Every one of those is
## resolved sim-side and rendered VERBATIM (`snapshot.fbs` → CRAFTING & MATERIALS: *a client must
## never re-derive a reason, a shortfall number, a step-down or a life wording*). What this file holds
## is CHROME — column heads, group heads, the empty-cell dash, the crew caption — plus the two
## ownership words the panel says when a band holds NO units of an item, which are keyed off the
## published `group` and not off any string the sim resolved.
##
## DEPENDENCY DIRECTION: a vocab leaf reads nothing (`HudConst` is the model) — `HudStyle` is the one
## exception the family already makes, and it is a leaf too, so the pair stays acyclic.

const HudStyle = preload("res://src/scripts/ui/HudStyle.gd")

# ---- the wire's own keys ------------------------------------------------------------------------
# The band's four crafting fields, decoded onto the cohort dict (`native/src/dict/population.rs`),
# and the four per-world catalogues on the snapshot dict (`native/src/dict/subsistence.rs`).

## `PopulationCohortState.materialBatches` — one row per pile of one material AT ONE RATING. Same
## material, same per-axis band ⇒ one batch; that merge is why a band hunting deer for two hundred
## turns holds one pile of hide rather than two hundred.
const BAND_MATERIAL_BATCHES_KEY := "material_batches"
const BATCH_MATERIAL_ID_KEY := "material_id"
const BATCH_AMOUNT_KEY := "amount"
const BATCH_READINGS_KEY := "readings"
const READING_AXIS_KEY := "axis"
## The EXACT amount-weighted reading. On screen the panel says the BAND; this rides for the tooltip
## and for every downstream reader, because two `good` hides are not interchangeable.
const READING_VALUE_KEY := "value"
const READING_BAND_NAME_KEY := "band_name"

## `PopulationCohortState.bench` (#873) — the bench is a QUEUE OF ORDERS the sim works at once; the
## bench-level keys are only the totals. `workers` is the sim's own crew total (never a number the player
## sets), `lent_to_hunt` the sum of the orders' loans, `set_aside` what the items in flight hold per
## material (`{material_id, amount}` rows). Everything about one order — its crew, priority, progress,
## refusal — is on the order (`BENCH_ORDERS_KEY`). An empty `orders` is an IDLE bench.
const BAND_BENCH_KEY := "bench"
const BENCH_WORKERS_KEY := "workers"
const BENCH_SET_ASIDE_KEY := "set_aside"
## The hands the bench lends to a hunting-by-need muster next turn (the sum of its orders' loans); read
## by the labor state's muster arithmetic.
const BENCH_LENT_TO_HUNT_KEY := "lent_to_hunt"
const DRAWN_INPUT_MATERIAL_ID_KEY := "material_id"
const DRAWN_INPUT_AMOUNT_KEY := "amount"

# ---- AUTO-CRAFT (`bench_auto` / `bench_auto_skip`, issue #779) ------------------------------------
## `bench.auto` — the per-band switch that keeps the bench's queue filled from `Make next`. It fills
## only an EMPTY queue, with the top suggestion for its whole count, as an order tagged `auto`.
const BENCH_AUTO_KEY := "auto"
## `bench.auto_skipped` — item ids the player passed over while an auto order waited, cleared when the
## switch goes off or the item can be drawn again.
const BENCH_AUTO_SKIPPED_KEY := "auto_skipped"
## An order's own `auto` flag — queued by the switch rather than by the player.
const ORDER_AUTO_KEY := "auto"
const BENCH_AUTO_CAPTION := "Auto"
const BENCH_AUTO_TOOLTIP := "Keep the bench working down Make next"
const AUTO_TAG_TEXT := "Auto"
const AUTO_SKIP_LINK := "Skip to the next suggestion"
const AUTO_IDLE_SUB := "Auto: nothing to make."
## `bench.auto_wait_reason` — why auto has queued nothing though the bench has room (the top suggestion's
## refusal, sim-resolved); `""` when nothing waits.
const BENCH_AUTO_WAIT_REASON_KEY := "auto_wait_reason"
const AUTO_WAIT_FORMAT := "Auto: %s."
## Handle for the harness: the dim note under the header when the bench has orders AND auto waits.
const AUTO_WAIT_NOTE_META := "crafting_auto_wait_note"
const AUTO_SKIPPED_FORMAT := "Auto skipped \u2014 back when %s is in"
const AUTO_SKIPPED_FREE := "Auto takes it back when the bench is free"
const AUTO_SKIPPED_MATERIAL_SEPARATOR := ", "
## Handles for the harness: the switch (valued its on/off state), the tag on an order (valued the
## order's index, -1 for the well's title), the Skip link, and a dimmed suggestion's note.
const BENCH_AUTO_SWITCH_META := "crafting_bench_auto_switch"
const AUTO_TAG_META := "crafting_auto_tag"
const AUTO_SKIP_META := "crafting_auto_skip"
const AUTO_SKIPPED_NOTE_META := "crafting_auto_skipped_note"
## The tag index the well's title carries.
const AUTO_TAG_WELL_INDEX := -1
## The pill switch: a track with a knob inset by `AUTO_SWITCH_INSET`, the knob sliding to the far end
## when on. Sizes follow the prototype (30x15 track, 11px knob); the caption is the Made/Crafters one.
const AUTO_SWITCH_TRACK_SIZE := Vector2(30.0, 15.0)
const AUTO_SWITCH_KNOB_SIZE := 11.0
const AUTO_SWITCH_INSET := 1.0
const AUTO_SWITCH_BORDER := 1
## How far toward the ground the amber darkens for the on-track fill and the tag's edge.
const AUTO_AMBER_DARKEN := 0.45
const AUTO_TAG_FONT_SIZE := 9
const AUTO_TAG_CORNER_RADIUS := 3
const AUTO_TAG_PADDING_H := 4
const AUTO_TAG_PADDING_V := 0
## Alpha of a skipped suggestion's name and consequence line.
const AUTO_SKIPPED_DIM_ALPHA := 0.5
const AUTO_TAG_SEPARATION := 6
const AUTO_SKIP_TOP_MARGIN := 4

## **THE QUEUE** (`BenchState.orders`, `docs/plan_crafting_and_materials.md` §7 → "The queue") — every
## order on the bench, HEAD FIRST, `[]` on an idle bench. An order's INDEX in this array is the `order`
## argument the three queue verbs address, so the panel never renumbers it. The worked order's `made` is what
## the retired `BenchState.itemsCompleted` carried; no surface reads that field any more.
const BENCH_ORDERS_KEY := "orders"
const ORDER_RECIPE_ID_KEY := "recipe_id"
## How many items the order asks for — always `>= 1`; the repeat-until-cleared job is retired.
const ORDER_COUNT_KEY := "count"
## How many it has finished. The server refuses a count at or below this (it would finish the order),
## which is what the row's `−` greys against.
const ORDER_MADE_KEY := "made"
## Worker-turns accrued across EVERY item of the order in flight.
const ORDER_PROGRESS_KEY := "progress"
## The order holds at least one item in flight (its inputs set aside). Removing it destroys that pile.
const ORDER_DRAWN_KEY := "drawn"
## The head's index — the one order that cannot be raised.
const ORDER_HEAD_INDEX := 0
## Why an order is not moving (`"Short 3.0 fibre"` / `"No spare hands this turn"`), sim-resolved and
## rendered verbatim, with its severity in the offer vocabulary (`danger` / `neutral`); `""` on an order
## with a crew. A neutral one is the ordinary state one click after Make.
const ORDER_BLOCKED_REASON_KEY := "blocked_reason"
const ORDER_BLOCKED_SEVERITY_KEY := "blocked_severity"
## **A FORECAST, NOT A BLOCK** — the stock on hand will not cover every pass this order still has to
## draw (queue-order claims). Same row shape as `shortfalls`; empty when covered. `blocked_reason` stays
## the only "skipped" field, so a row never carries both lines.
const ORDER_SHORT_TO_FINISH_KEY := "short_to_finish"
## **THE ORDER'S OWN STAFFING AND PRIORITY** (#873), all sim-resolved: the word `high|normal|low`, the
## crew at the bench tool and by hand (before any muster loan), the cap the staffing used and the
## recipe's crafters per item, the items in flight, and the recipe's name, lesson, per-item `work`, the
## `rate_per_turn` the order accrues next turn (the one rate authority — never re-derived), the grade of
## the oldest item in flight, the bench tool item id the recipe wants (`""` = none), what its items set
## aside and its share of the muster.
const ORDER_PRIORITY_KEY := "priority"
const ORDER_CREW_AT_TOOL_KEY := "crew_at_tool"
const ORDER_CREW_BY_HAND_KEY := "crew_by_hand"
const ORDER_CREW_CAP_KEY := "crew_cap"
const ORDER_CREW_PER_ITEM_KEY := "crew_per_item"
const ORDER_ITEMS_IN_FLIGHT_KEY := "items_in_flight"
const ORDER_DISPLAY_NAME_KEY := "display_name"
const ORDER_TEACHES_KEY := "teaches"
const ORDER_WORK_KEY := "work"
const ORDER_RATE_PER_TURN_KEY := "rate_per_turn"
const ORDER_OUTPUT_GRADE_KEY := "output_grade"
const ORDER_BENCH_TOOL_KEY := "bench_tool"
const ORDER_DRAWN_INPUTS_KEY := "drawn_inputs"
const ORDER_LENT_TO_HUNT_KEY := "lent_to_hunt"
## "No order" — the open rank picker's resting value, and an index the queue never has.
const NO_ORDER := -1
## An order with nothing drawn yet still has one item's work as its progress denominator.
const ORDER_MIN_ITEMS_IN_FLIGHT := 1

## **WHAT TO MAKE NEXT** (`PopulationCohortState.craftSuggestions`, §7 → "Suggestions") — ranked
## SIM-SIDE by the workers going without the item, published in that order, and rendered in it. The
## panel never re-sorts or re-scores. `count` is the WHOLE shortfall net of what is already queued, so a
## suggestion the queue covers is simply absent.
const BAND_CRAFT_SUGGESTIONS_KEY := "craft_suggestions"
const SUGGESTION_ITEM_ID_KEY := "item_id"
const SUGGESTION_COUNT_KEY := "count"
const SUGGESTION_WORKERS_WITHOUT_KEY := "workers_without"
## `> 0` only on gear that adds build or keeping work — the shortage then reads in WORK; `0` reads as
## the people going without, the score's own unit.
const SUGGESTION_WORK_PER_TURN_KEY := "work_per_turn"
const SUGGESTION_SOURCES_KEY := "sources"
## **THE WEAR FORECAST (#778)**: the part of `count` that is not short yet but will be, the turns until
## the first unit in use runs out, and the turns the bench needs to make a replacement. An entry with no
## sources and `upcoming_count > 0` is coming-up only; with sources it is short today AND wearing out.
const SUGGESTION_UPCOMING_COUNT_KEY := "upcoming_count"
const SUGGESTION_EXPIRES_IN_TURNS_KEY := "expires_in_turns"
const SUGGESTION_LEAD_TURNS_KEY := "lead_turns"
## The materials the WHOLE suggested count is short of, against the stock the queue leaves — the
## `MaterialShortfall` row shape. Empty when the stock covers it.
const SUGGESTION_SHORTFALLS_KEY := "shortfalls"
## One consumer going without the item: a standing pool, a site crew's keeping, or a take row.
const SOURCE_KIND_KEY := "kind"
const SOURCE_KIND_POOL := "pool"
const SOURCE_KIND_SITE := "site"
const SOURCE_KIND_TAKE := "take"
## A bench tool suggested because it pays for itself: not a worker going without anything. Its
## `material` carries the CRAFT id the tool bounds (`tanning`, `weaving`), not a material id.
const SOURCE_KIND_BENCH := "bench"
## The bench-tool suggestion's two numbers (floats, `0` on every other suggestion): the crew-free bench
## turns the tool saves on the work lined up, and what making it costs in the same turns.
const SUGGESTION_BENCH_TURNS_SAVED_KEY := "bench_turns_saved"
const SUGGESTION_BENCH_BUILD_TURNS_KEY := "bench_build_turns"
## A DECLARED BUILD whose builders are short of the item (`buildToe` on the source row).
const SOURCE_KIND_BUILD := "build"
## `N builders, for <the build's site>` - a suggestion whose only shortage is a declared build.
const SUGGESTION_BUILD_FORMAT := "%s builders, for %s"
## Its singular, for exactly one builder going without (`1 builder, for Tame Wild Boar`).
const SUGGESTION_BUILD_ONE_FORMAT := "1 builder, for %s"
## A pool token (`roadwork`) or a labor-row kind (`hunt`, `forage`, `extract`, `scout`,
## `warrior`) — the `LaborAssignment` spelling.
const SOURCE_JOB_KEY := "job"
const SOURCE_TARGET_X_KEY := "target_x"
const SOURCE_TARGET_Y_KEY := "target_y"
const SOURCE_FAUNA_ID_KEY := "fauna_id"
const SOURCE_MATERIAL_KEY := "material"
const SOURCE_MISSING_UNITS_KEY := "missing_units"
const SOURCE_WORKERS_WITHOUT_KEY := "workers_without"
const SOURCE_WORK_PER_TURN_KEY := "work_per_turn"

## `PopulationCohortState.craftOffers` — ONE ROW PER RECIPE, ALWAYS. `reason` + `severity` are the
## contract rather than `available`: *"Not needed yet"* is a shrug and *"Short 4.9 bone"* is a
## problem, and a client deriving both from a boolean cannot tell them apart.
const BAND_CRAFT_OFFERS_KEY := "craft_offers"
const OFFER_RECIPE_ID_KEY := "recipe_id"
const OFFER_DISPLAY_NAME_KEY := "display_name"
const OFFER_GROUP_KEY := "group"
## The equipment id this recipe makes, `""` for a material recipe — the JOIN key onto the band's
## `equipment_batches`, which is what supplies the row's tier, count and life.
const OFFER_OUTPUT_ITEM_ID_KEY := "output_item_id"
## The material a stock recipe makes (`hurdles`), `""` for equipment. It is the join key a
## `craft_suggestions` entry naming a MATERIAL (`item_id` = the material id) reaches its ledger row by.
const OFFER_OUTPUT_MATERIAL_ID_KEY := "output_material_id"
## `available` = a pass can run NOW; `queueable` = every required craft is learned (the server's own
## enqueue test). **Whether the player MAY QUEUE reads `queueable`** — materials and tools no longer gate
## the queue. `available` stays for readouts only.
const OFFER_AVAILABLE_KEY := "available"
const OFFER_QUEUEABLE_KEY := "queueable"
const OFFER_REASON_KEY := "reason"
const OFFER_SEVERITY_KEY := "severity"
const OFFER_SHORTFALLS_KEY := "shortfalls"
const OFFER_ON_BENCH_KEY := "on_bench"
## The grade the draw would select right now, a `characteristic_bands` name, `""` on a recipe that
## resolves none. The recipe popup and the Make picker show it beside what the recipe `makes`.
const OFFER_OUTPUT_GRADE_KEY := "output_grade"
## **ONE LEDGER ROW PER ITEM, ITS RECIPES BEHIND A LINK.** Several offers share one `output_item_id`
## (a spear pointed with bone, a spear knapped from stone); the ledger groups them into ONE row, and
## these five are what that row's recipe popup and its Make picker read. Every one is RESOLVED
## SIM-SIDE — the client never picks, never spells a stat, never divides a durability.
##
## The recipe's own short name among its siblings — `Bone`, `Flint`, `Withy` — and `""` on a recipe
## that is the only one making its output.
const OFFER_RECIPE_LABEL_KEY := "recipe_label"
## What this recipe would make from the band's store right now, as one resolved headline — `26
## attack`, `8 carry`, `+0.7 build work`. `""` for a bench tool and for a material output.
const OFFER_MAKES_KEY := "makes"
## How long one fresh unit at this recipe's tier lasts, in the item's own wear quantum — `175 blows`.
## `""` on a material output.
const OFFER_LASTS_KEY := "lasts"
## The band's craft offers that make `good` (a store row names kit goods by item id, materials by material id).
## Evaluated on call and reads only the band dict, so the leaf stays cycle-safe.
static func offers_for(band: Dictionary, good: String) -> Array:
	var out: Array = []
	if good == "":
		return out
	for offer_variant in band.get(BAND_CRAFT_OFFERS_KEY, []) as Array:
		var offer: Dictionary = offer_variant
		if String(offer.get(OFFER_OUTPUT_ITEM_ID_KEY, "")) == good \
				or String(offer.get(OFFER_OUTPUT_MATERIAL_ID_KEY, "")) == good:
			out.append(offer)
	return out

## Can the band make `good` itself now? The sim's `available`: one item can be drawn from stock now.
static func can_make(band: Dictionary, good: String) -> bool:
	for offer_variant in offers_for(band, good):
		if bool((offer_variant as Dictionary).get(OFFER_AVAILABLE_KEY, false)):
			return true
	return false

## The sim's reason on the suggested offer for `good`, else the first offer's, else "".
static func make_reason(band: Dictionary, good: String) -> String:
	var offers := offers_for(band, good)
	if offers.is_empty():
		return ""
	for offer_variant in offers:
		if bool((offer_variant as Dictionary).get(OFFER_SUGGESTED_KEY, false)):
			return String((offer_variant as Dictionary).get(OFFER_REASON_KEY, ""))
	return String((offers[0] as Dictionary).get(OFFER_REASON_KEY, ""))

## **EXACTLY ONE offer per row is `true`, and the SIM picks it**: the recipe this band last started
## for the item if it is available now, else the first available, else the last started, else the
## first in book order. The row's Costs cell and its refusal line both come from it,
## and the picker opens on it.
const OFFER_SUGGESTED_KEY := "suggested"
## Units owned at THIS recipe's tier, or `OWNED_AT_TIER_UNATTRIBUTED` when every recipe for the item
## makes the same tier — a reed basket and a withy basket are one item at one tier, and nothing ever
## recorded which recipe made a unit. **`-1` is not "none"**: `0` is a real count.
const OFFER_OWNED_AT_TIER_KEY := "owned_at_tier"
## `sim_schema`'s `OWNED_AT_TIER_UNATTRIBUTED`. When EVERY offer in a row carries it, the recipe popup
## drops its Owned column outright: the row's own Owned cell already states the item total, and
## repeating it on each recipe line would make two identical baskets look like they came from
## different recipes.
const OWNED_AT_TIER_UNATTRIBUTED := -1

## `MaterialShortfall` — the number a refusal names. `required` is already net of the bench tool's
## material efficiency, which is why the cost cell prefers it over the recipe's own input amount.
const SHORTFALL_MATERIAL_ID_KEY := "material_id"
const SHORTFALL_REQUIRED_KEY := "required"
const SHORTFALL_SHORT_KEY := "short"

## `PopulationCohortState.equipmentBatches`. **`count == 0` MEANS THE BAND OWNS NONE** and is the only
## honest ownership test: a batch that runs out of units is removed, so worn-out and never-made both
## read 0 here.
##
## **THE LEDGER READS NO CONDITION WORDING FROM THIS ARRAY.** How worn the gear is has one home — the
## Band panel's WORKFORCE role cards, off `kit_item_conditions` — and this panel answers what a
## rebuild costs, so `life`, `quanta_left` and `quantum_noun` have no key here. The two condition
## numbers below are read as a RANKING and as a threshold, never printed.
##
## **`tier_id` HAS NO KEY HERE EITHER — NO TIER WORD REACHES THE OWNED CELL AT ALL.** The tier a
## recipe makes is named by its `recipe_label` in the row's recipe popup, and which tier the band
## CARRIES is answered by that popup's Owned column, on an item whose recipes make different tiers. A
## cell rendering `tier_id` would say `plain` on almost every row of the early game.
const BAND_EQUIPMENT_BATCHES_KEY := "equipment_batches"
const EQUIPMENT_ITEM_ID_KEY := "item_id"
const EQUIPMENT_GRADE_KEY := "grade"
const EQUIPMENT_COUNT_KEY := "count"
## Condition left on the unit IN HAND, 0–100. Read twice and shown never: it breaks the urgency sort's
## severity ties, and `>= 100` is the "nothing spent yet" test that dims a shrug row.
const EQUIPMENT_REMAINING_KEY := "remaining"
## Which severity band that condition falls in — the urgency sort's primary key.
const EQUIPMENT_LIFE_SEVERITY_KEY := "life_severity"

## The per-world catalogues, on the snapshot dict beside `kits`.
const MATERIAL_ID_KEY := "id"
const MATERIAL_CRAFT_KEY := "craft"
const MATERIAL_AXES_KEY := "axes"
const BAND_LEGEND_NAME_KEY := "name"
## Where a band opens on the 0..1 reading scale — a tool's `craft_quality_ceiling` falls in the last band whose `from` it reaches.
const BAND_LEGEND_FROM_KEY := "from"
## The bare-handed half of a material: whether it can be worked without a tool, the rate it is worked at
## and the quality ceiling it tops out at (`MaterialDefState.hand_working_*`).
const MATERIAL_HAND_WORKABLE_KEY := "hand_workable"
const MATERIAL_HAND_RATE_KEY := "hand_working_rate"
const MATERIAL_HAND_CEILING_KEY := "hand_working_quality_ceiling"
const MATERIAL_TOOL_ITEM_ID_KEY := "tool_item_id"
## The parsed `equipmentConfigJson` shape a bench tool's craft stats ride in: `items[id].tiers[0].effects[]`
## (`{stat, equipped}`); an item may also declare an effect on itself.
const EQUIPMENT_ITEMS_KEY := "items"
const EQUIPMENT_TIERS_KEY := "tiers"
const EQUIPMENT_EFFECTS_KEY := "effects"
const EQUIPMENT_STAT_KEY := "stat"
const EQUIPMENT_EQUIPPED_KEY := "equipped"
const STAT_CRAFT_SPEED := "craft_speed"
const STAT_CRAFT_QUALITY_CEILING := "craft_quality_ceiling"
const STAT_CRAFT_MATERIAL_EFFICIENCY := "craft_material_efficiency"
const RECIPE_ID_KEY := "id"
const RECIPE_DISPLAY_NAME_KEY := "display_name"
## **THE CRAFT THIS RECIPE NEEDS** (`RecipeDefState.craft`) — the join from a craft KNOWLEDGE track to
## the things that craft makes. Decoded all along (`native/src/dict/subsistence.rs`) and unread until
## the knowledge screen: `KnowledgeRoster.craft_is_in_use` walks the book for recipes of one craft and
## asks whether the faction holds or is making any of their outputs, which is the whole of that
## panel's "nothing is using it" verdict for the craft half.
const RECIPE_CRAFT_KEY := "craft"
const RECIPE_GROUP_KEY := "group"
const RECIPE_INPUTS_KEY := "inputs"
const RECIPE_OUTPUTS_KEY := "outputs"
const RECIPE_INPUT_MATERIAL_ID_KEY := "material_id"
const RECIPE_INPUT_AMOUNT_KEY := "amount"
const RECIPE_OUTPUT_MATERIAL_ID_KEY := "material_id"
const RECIPE_OUTPUT_EQUIPMENT_ID_KEY := "equipment_id"
const RECIPE_OUTPUT_AMOUNT_KEY := "amount"
## `RecipeDefState.label` — the recipe's short name among the recipes making the same output, `""` on
## a sole recipe. The same word the offer's `recipe_label` carries.
const RECIPE_LABEL_KEY := "label"
const CRAFT_KNOWLEDGE_FACTION_KEY := "faction"
const CRAFT_KNOWLEDGE_CRAFT_ID_KEY := "craft_id"
## "Bone-working" — the id, hyphenated and capitalized, RESOLVED SIM-SIDE. The client never maps a
## craft id to English itself.
const CRAFT_KNOWLEDGE_DISPLAY_NAME_KEY := "display_name"
const CRAFT_KNOWLEDGE_KNOWN_KEY := "known"
const CRAFT_KNOWLEDGE_PROGRESS_KEY := "progress"
## What `progress` has to reach. It rides so the client draws NO scale of its own — a meter whose
## denominator was guessed would disagree with the sim's own reading of the same track.
const CRAFT_KNOWLEDGE_THRESHOLD_KEY := "completion_threshold"

# ---- the ledger's groups, and the heads they fold under -------------------------------------------
## `CraftOffer.group` — and the ledger's THREE sections, one head each. **The kit group does not split
## by tier**: with ONE ROW PER ITEM a Spears row carries both its bone and its flint recipe, so there
## is no tier to sort it under. All three heads are built by the same head builder so they read as
## one family.
const GROUP_KIT := "kit"
const GROUP_TOOL := "tool"
const GROUP_STOCK := "stock"
## The sections, in the order they render: the kit a party carries, then the bench TOOLS, then the
## recipes that make STOCK rather than kit.
const GROUP_ORDER: Array[String] = [GROUP_KIT, GROUP_TOOL, GROUP_STOCK]
## **A HEAD IS A NAME AND A CARET, AND NOTHING ELSE.** These carried a trailing explanation
## (`Bench tools — each stretches one material`) until the heads became foldable: a caret invites a
## click, and a clause after the name reads as part of what is being folded away. The rationale it
## carried belongs in `.claude/rules/client/crafting-panel.md`, not on screen.
const GROUP_HEADS := {
	GROUP_KIT: "Gear",
	GROUP_TOOL: "Bench tools",
	GROUP_STOCK: "Materials",
}

## **EVERY HEAD FOLDS**, and the caret is what says which way. A folded group keeps its head and
## hides its rows, so the ledger can be narrowed to the one group being worked on without losing the
## way back.
const GROUP_HEAD_CARET_OPEN := "▾"
const GROUP_HEAD_CARET_FOLDED := "▸"
const GROUP_HEAD_FORMAT := "%s %s"
## How a head is found by IDENTITY rather than by its face — the `HudWidgets.POLICY_RUNG_META` idiom.
## The meta carries the head's own name, which is also the key its fold state is held under.
const GROUP_HEAD_META := "crafting_group_head"

# ---- the words ----------------------------------------------------------------------------------
const PANEL_TITLE := "⚒ Materials & Crafting"
const LAUNCH_GLYPH := "⚒"
const LAUNCH_TOOLTIP := "Materials & Crafting"
const CLOSE_GLYPH := "✕"
const CLOSE_TOOLTIP := "Close"
const BAND_FIELD_KEY := "Band:"
const BAND_PICKER_TOOLTIP := "Which band's materials and bench"
const CYCLE_PREV_GLYPH := "◀"
const CYCLE_NEXT_GLYPH := "▶"
const CYCLE_PREV_TOOLTIP := "Previous band"
const CYCLE_NEXT_TOOLTIP := "Next band"
const CYCLE_COUNT_FORMAT := "%d / %d"

const RAIL_HEAD := "On hand"
const BENCH_HEAD := "The bench"
## What the rail says when the band holds no material at all. Not an error — a band that has banked
## nothing yet simply has nothing on hand.
const RAIL_EMPTY := "Nothing banked yet"
## The craft track on a material group's header: the meter, then the craft's own name, then how far
## along it is. `known` is a WORD rather than 100%, because a learned craft is not a fuller meter.
const CRAFT_TRACK_FORMAT := "%s %s · %s"
const CRAFT_TRACK_KNOWN := "known"
const CRAFT_TRACK_PROGRESS_FORMAT := "%d%%"
const CRAFT_TRACK_METER_CELLS := 5
## How a batch's amount reads. Two decimals would be noise on a pile measured in tens.
const BATCH_AMOUNT_FORMAT := "%.1f"
## One characteristic chip: the AXIS, then how that axis rates. **THE BAND RATES THE AXIS, NOT THE
## MATERIAL** — `tough: excellent` says the toughness is excellent and makes no claim about the hide,
## which is what lets ordinary quality words coexist with there being no best hide.
const CHARACTERISTIC_CHIP_FORMAT := "%s: %s"

const BENCH_IDLE_TITLE := "Nothing on the bench"
const BENCH_IDLE_SUB := "Press Make on a row below to queue it."
## An order's progress in the units the sim keeps it in: the recipe's own `work`, accrued against the
## cost of every item in flight. **THE UNIT IS `work`, NOT `worker-turns`** — a worker-turn is not what a
## worker does in a turn (bare-handed `craft_speed` is 0.5). It rides the progress bar's TOOLTIP.
const BENCH_PROGRESS_FORMAT := "%.1f of %.0f work"
## What a turn adds, rendered VERBATIM from `rate_per_turn` — never recomputed from the crew.
const BENCH_RATE_FORMAT := "+%.1f/turn"
## **THE FINISH ESTIMATE, `ceil((work − progress) / rate_per_turn)`** — exact arithmetic over published
## numbers, which is the boundary the sim's forecast rule draws. A bench about to finish still owes a turn
## to do it in, so the estimate floors at one rather than claiming a job is already done.
const ORDER_ESTIMATE_FORMAT := "done in ≈%d turns"
const ORDER_ESTIMATE_ONE := "done in ≈1 turn"
const BENCH_ESTIMATE_MIN_TURNS := 1
const BENCH_SUB_SEPARATOR := " · "
## `Teaching Weaving — every one finished teaches it.` — crafting is the FOURTH TEACHER.
const BENCH_TEACH_FORMAT := "Teaching %s — every one finished teaches it."
## **THE HEADER LINE** — `R of M orders running · C crafters · S spare`.
const BENCH_HEADER_FORMAT := "%d of %d %s running · %d %s · %d spare"
const BENCH_ORDER_NOUN_ONE := "order"
const BENCH_ORDER_NOUN_MANY := "orders"
const BENCH_CRAFTER_NOUN_ONE := "crafter"
const BENCH_CRAFTER_NOUN_MANY := "crafters"
## `Priority: Normal` — the order's own rank link, over the work inspector's three faces.
const ORDER_PRIORITY_FORMAT := "Priority: %s"
## What High does for a WORKABLE bench order: the sim gives it one crafter ahead of the food rows' hold crews.
## Appended to the link's hover (after `HudWorkVocab.WORK_PRIORITY_HINT`) when the order is High.
const ORDER_PRIORITY_HIGH_TIP := "High: takes a crafter ahead of the food rows' hold crews."
## `3.2 set aside` and `2 lent to the hunt`, the sub line's trailing clauses.
const ORDER_SET_ASIDE_FORMAT := "%s set aside"
const ORDER_LENT_FORMAT := "%d lent to the hunt"
## One material and its amount in a tooltip clause (`fibre 3.2`), and the separator between two.
const ASIDE_CLAUSE_FORMAT := "%s %s"
const ASIDE_SEPARATOR := " · "
## The joint between a tooltip's lines.
const ORDER_TOOLTIP_LINE_JOIN := "\n"
## **THE RAIL'S ONE LINE** for what the bench holds out of the piles, its per-material split in the
## tooltip.
const RAIL_SET_ASIDE_FORMAT := "%s set aside for the bench"
## Handles, found by IDENTITY: the header line, a row's name, sub line, refusal, progress bar and crew
## bar (all valued the order index), the priority link (index) and its level, and the rail's line.
const BENCH_HEADER_META := "crafting_bench_header"
const ORDER_NAME_META := "crafting_order_name"
const ORDER_SUB_META := "crafting_order_sub"
const ORDER_PROGRESS_META := "crafting_order_progress"
const ORDER_CREW_BAR_META := "crafting_order_crew_bar"
const ORDER_PRIORITY_META := "crafting_order_priority"
const ORDER_PRIORITY_LINK_META := "crafting_order_priority_link"
const RAIL_SET_ASIDE_META := "crafting_rail_set_aside"

## **FOUR COLUMNS: Item · Owned · Rebuild costs · action.** There is no condition column — the role
## cards on the Band panel state how worn each kit's item is, and this table states what replacing it
## costs. **Neither tier nor recipe is a column**: eleven of the fourteen shipped items have exactly
## one tier and one recipe, so either column would spend its width repeating one word down almost every
## row. An item with several recipes carries an `N recipes` link under its name instead, and the popup
## it opens is where the recipes are told apart. What the columns say is what the band owns and what
## the suggested recipe costs.
const LEDGER_COLUMN_ITEM := "Item"
const LEDGER_COLUMN_OWNED := "Owned"
const LEDGER_COLUMN_COST := "Rebuild costs"
## The action column's head is deliberately blank — a column of buttons names itself.
const LEDGER_COLUMN_ACTION := ""

## **MAKE ADDS AN ORDER OF ONE** (`bench_enqueue … count 1`) to the back of the queue — onto an empty
## bench it is the job at once. It stays live on a row whose recipe is already queued or being worked:
## another press is another order, and the queued row's own `− n +` is how an order is raised instead.
const MAKE_LABEL := "Make"
## The count Make's order carries — ONE item; the queued row's `− n +` is how it asks for more.
const MAKE_ORDER_COUNT := 1
## The empty cell. A recipe with no inputs has no cost to report, and a dash is the honest reading of
## that — never a zero.
const EMPTY_CELL := "—"

# ---- an item's recipes: the link, the popup and the Make picker ----------------------------------
## **THE LINK UNDER AN ITEM WITH MORE THAN ONE RECIPE** — `2 recipes`. A single-recipe row carries
## none, so the link's presence is itself the news that there is a choice to make.
const RECIPES_LINK_FORMAT := "%d recipes"
## How the link is found by IDENTITY — valued the row's key, since every link on the ledger wears the
## same shape of face.
const RECIPES_LINK_META := "crafting_recipes_link"
## **THE POPUP IS READ-ONLY**, a small table anchored under the link: its title names the item and how
## many recipes it has, and its columns compare them. The Owned column is conditional — see
## `OWNED_AT_TIER_UNATTRIBUTED`.
const RECIPES_POPUP_TITLE_FORMAT := "%s · %d recipes"
const RECIPES_COLUMN_RECIPE := "Recipe"
const RECIPES_COLUMN_COST := "Costs"
const RECIPES_COLUMN_MAKES := "Makes"
const RECIPES_COLUMN_LASTS := "Lasts"
const RECIPES_COLUMN_OWNED := "Owned"
## A recipe's Owned cell when the band holds none at that tier. A dash, like the ledger's own empty
## cell, because `0` is a real count and the column is otherwise a column of `×n`.
const RECIPES_OWNED_NONE := "—"
## How the popup's own content is found by IDENTITY — it lives in a `PopupPanel`, a Window, which a
## search of the card's tree does not descend into.
const RECIPES_POPUP_META := "crafting_recipes_popup"
## Every cell of the popup's grid carries its COLUMN head as a meta, so a claim about "the Owned
## column" is asked of that column's cells rather than of whatever text happens to line up.
const RECIPES_POPUP_COLUMN_META := "crafting_recipes_popup_column"

## **THE MAKE PICKER** — opened by Make on a row with more than one recipe, inside the ledger and
## directly under that row. The heading names the item; each line is one recipe as a radio, its cost,
## and either what it makes or why it cannot be made.
const PICKER_HEADING_FORMAT := "Make %s with which recipe?"
## A buildable recipe's summary: the grade chip's word (omitted when the recipe resolves none), what
## it makes, and how long it lasts.
const PICKER_SUMMARY_SEPARATOR := " · "
const PICKER_LASTS_FORMAT := "lasts %s"
## **THE RECIPE IS LOCKED ONCE THE BUILD STARTS**, and the picker says so before it starts it. To
## change the recipe afterwards the player removes the order with its ✕ and queues another.
const PICKER_LOCK_NOTE := "The recipe can't be changed once the build starts."
const PICKER_CANCEL := "Cancel"
const PICKER_START := "Start"
## How the picker and its parts are found by IDENTITY: the panel itself (valued the row key), each
## radio (valued its recipe id), and the two footer buttons.
const PICKER_META := "crafting_make_picker"
const PICKER_OPTION_META := "crafting_make_picker_option"
const PICKER_START_META := "crafting_make_picker_start"
const PICKER_CANCEL_META := "crafting_make_picker_cancel"
## The ledger key of a row made by a MATERIAL recipe. An equipment row is keyed by its item id; a
## material row by the material it makes, so two recipes making one material share a row — the sim's
## own one-row-per-thing-made key. The prefix keeps it out of the item ids' namespace.
const LEDGER_MATERIAL_ROW_KEY_FORMAT := "material:%s"
## The key of a material recipe the recipe book does not hold, so its material cannot be resolved:
## a row of its own, keyed by the recipe.
const LEDGER_STOCK_ROW_KEY_FORMAT := "recipe:%s"
## How a row's Make button is found by IDENTITY, valued the row key — a face search finds every Make
## on the ledger, and the picker's claims are about ONE row's button.
const MAKE_BUTTON_META := "crafting_make_button"

const HEAD_COUNT_CAPTION := "Made"
const ORDER_STATUS_PAUSED := "Paused"
const ORDER_STATUS_QUEUED := "Queued"
## An order the bench is SKIPPING because it cannot draw — its reason sits under its name.
const ORDER_STATUS_WAITING := "Waiting"
const ORDER_STATUS_PAUSED_TOOLTIP := "Raised over while its pile was cut — the pile and its progress wait for it."
## A queued order's name. The worked order's is the sim's `BenchState.displayName` verbatim; any other
## publishes no name, so it is the recipe book's `display_name` with the recipe's `label` — the sim's
## own `RecipeDef::full_name` shape (`Spears (Flint)`), so the two cannot read differently.
const ORDER_NAME_WITH_LABEL_FORMAT := "%s (%s)"
## The stepper's face: made of count, `1/3`. `−` and `+` change the COUNT.
const ORDER_MADE_OF_COUNT_FORMAT := "%d/%d"
const ORDER_COUNT_DECREMENT := "−"
const ORDER_COUNT_INCREMENT := "+"
const ORDER_COUNT_TOOLTIP := "Made / asked for. − and + change how many this order asks for."
## `−` is dead at `made + 1`: the server refuses a count that would finish the order — removing it is
## the ✕.
const ORDER_COUNT_FLOOR_TOOLTIP := "Already at the fewest it can ask for — use ✕ to stop it."
const ORDER_RAISE_GLYPH := "↑"
const ORDER_RAISE_TOOLTIP := "Move this order up one place."
const ORDER_REMOVE_GLYPH := "✕"
const ORDER_REMOVE_TOOLTIP_DRAWN := "Remove this order — its cut pile is lost."
const ORDER_REMOVE_TOOLTIP_UNDRAWN := "Remove this order — nothing has been cut for it yet."
## How the queue's parts are found by IDENTITY, each valued the ORDER INDEX (the worked order's stepper in
## the well carries the decrement/increment pair at index `worked`) — the stepper glyphs are the crew stepper's
## own, and every row's ✕ is the well's and the header's glyph too.
const QUEUE_ROW_META := "crafting_queue_row"
const ORDER_STATUS_META := "crafting_order_status"
const ORDER_REASON_META := "crafting_order_reason"
const ORDER_DECREMENT_META := "crafting_order_decrement"
const ORDER_INCREMENT_META := "crafting_order_increment"
const ORDER_RAISE_META := "crafting_order_raise"
const ORDER_REMOVE_META := "crafting_order_remove"
## The muted forecast line on a running order, valued the ORDER INDEX.
const ORDER_SHORT_TO_FINISH_META := "crafting_order_short_to_finish"
## What it says: one `Short X material` part per published row (the sim's `short`, formatted to
## `SHORTFALL_DECIMALS`, never summed), joined, then the tail ONCE.
const SHORTFALL_PART_FORMAT := "Short %s %s"
const SHORTFALL_PART_SEPARATOR := " · "
const SHORTFALL_DECIMALS := 1
## An order's line is the joined parts alone; a suggestion's adds the whole count it is short for.
const SUGGESTION_SHORTFALL_TAIL_FORMAT := "%s for all %d"

# ---- the suggestions at the top of the main column -----------------------------------------------
## **WHAT TO MAKE NEXT, RANKED BY WHO IS GOING WITHOUT** — the sim's list, in its order. Each row is the
## item and its count, ONE consequence line, and a Queue button that enqueues the WHOLE count. Nothing
## at all renders when the list is empty: no shortage is the ordinary state, and a line saying so would
## be a permanent row spent on good news.
const SUGGESTIONS_HEAD := "Make next"
const SUGGESTION_TITLE_FORMAT := "%s ×%d"

# ---- "for the tribe" marks (#864) ------------------------------------------------------------------
## The sim publishes how many of a suggestion's `count` (and of an order's remaining items) the tribe's
## levy rows are owed; the panel only words it. `0` says nothing.
const SUGGESTION_FOR_TRIBE_COUNT_KEY := "for_tribe_count"
const SUGGESTION_SOURCE_FOR_TRIBE_KEY := "for_tribe"
const ORDER_FOR_TRIBE_KEY := "for_tribe"
const FOR_TRIBE_ALL_MARK := " — for the tribe"
const FOR_TRIBE_PART_MARK_FORMAT := " — %d for the tribe"
const FOR_TRIBE_META := "crafting_for_tribe_mark"
const FOR_TRIBE_MARK_FONT_SIZE := 11
const FOR_TRIBE_MARK_SEPARATION := 0

const FOR_CITY_ALL_MARK := " — for the city"
const FOR_CITY_PART_MARK_FORMAT := " — %d for the city"
const CITY_VIEW_NOTHING_FORMAT := "%s — nothing for the city"
const CITY_VIEW_NOBODY := "No ward is making anything for the city."

## The mark for `n` of `total` items: whole, part, or nothing. `city` words it for a ward of a city.
static func for_tribe_mark(n: int, total: int, city: bool = false) -> String:
	if n <= 0:
		return ""
	if n >= total:
		return FOR_CITY_ALL_MARK if city else FOR_TRIBE_ALL_MARK
	return (FOR_CITY_PART_MARK_FORMAT if city else FOR_TRIBE_PART_MARK_FORMAT) % n

# ---- the tribe view (CraftingTribeView.gd) -----------------------------------------------------------
const BAND_NAME_KEY := "name"
const TRIBE_VIEW_MAKING_FORMAT := "%s ×%d — making"
const TRIBE_VIEW_NEEDED_FORMAT := "%s ×%d — needed"
const TRIBE_VIEW_NOTHING_FORMAT := "%s — nothing for the tribe"
const TRIBE_VIEW_NOBODY := "No band is making anything for the tribe."
const TRIBE_VIEW_SEPARATION := 6
const TRIBE_VIEW_LINE_SEPARATION := 0
const TRIBE_VIEW_NAME_FONT_SIZE := 13
const TRIBE_VIEW_LINE_FONT_SIZE := 12
const TRIBE_VIEW_ITEM_INDENT := 10
## The consequence, in the shortage's own unit: work a turn on gear that adds build or keeping work…
const SUGGESTION_WORK_FORMAT := "+%s work a turn"
## …else the people going without — `3 hunters without`, the job's crew noun where every source shares
## one, else this word.
const SUGGESTION_WITHOUT_FORMAT := "%s %s without"
const SUGGESTION_WORKER_NOUN := "workers"
const SUGGESTION_QUEUE_LABEL := "Queue"
## The subhead over the coming-up-only rows, drawn only when at least one exists.
const SUGGESTIONS_COMING_UP_HEAD := "Coming up"
## A coming-up row's second line: `wear out in ~4 turns` (turns rounded up), singular at one.
const SUGGESTION_WEAR_OUT_FORMAT := "wear out in ~%d turns"
const SUGGESTION_WEAR_OUT_ONE := "wear out in ~1 turn"
## The note a merged entry (short today and wearing out) appends to its consequence line.
const SUGGESTION_WEARING_OUT_NOTE_FORMAT := " · +%d wearing out"
## A coming-up row's hover: the bench's lead time, and why that means starting now.
const SUGGESTION_COMING_UP_TOOLTIP_FORMAT := "The bench needs about %d turns to make a new one, so start now."
const SUGGESTION_COMING_UP_TOOLTIP_ONE := "The bench needs about 1 turn to make a new one, so start now."
## Marks a coming-up-only row, valued the ITEM ID.
const SUGGESTION_COMING_UP_META := "crafting_suggestion_coming_up"
## The tooltip: one line per source — who, where, how many units short, and what it costs.
const SUGGESTION_SOURCE_FORMAT := "%s: %s missing, %s without"
const SUGGESTION_MATERIAL_FORMAT := "%s more %s, for %s"
const SUGGESTION_MATERIAL_TOP_JOB := "the top job"
const SUGGESTION_MATERIAL_SOURCE_FORMAT := "%s: %s short"
const SUGGESTION_SOURCE_WORK_FORMAT := ", +%s work a turn"
const SUGGESTION_SOURCE_AT_TILE_FORMAT := "%s at (%d, %d)"
const SUGGESTION_SOURCE_ON_FAUNA_FORMAT := "%s on %s"
const SUGGESTION_SOURCE_MATERIAL_FORMAT := "%s · %s"
## A site source is a crew's KEEPING claim, which a take row's kit is not — the tooltip says which.
const SUGGESTION_SOURCE_KEEPING_FORMAT := "%s (keeping)"
const SUGGESTION_TOOLTIP_SEPARATOR := "\n"
## A bench tool's reason, on the row and as its hover: turns saved on the material's work against the
## turns the tool takes to make, whole turns, singular at one. `%s` is the bench's CRAFT name, lowercased.
const SUGGESTION_BENCH_CRAFT_FALLBACK := "this craft"
## A pen build's subject: `6 more Hurdles, for the sheep pen`. The herd's species, lowercased; `the pen`
## where the herd cannot be named.
const SUGGESTION_BUILD_PEN_FORMAT := "the %s pen"
const SUGGESTION_BUILD_PEN_UNNAMED := "the pen"
const SUGGESTION_BENCH_FORMAT := "Saves about %d bench turns on %s (takes %d to make)"
const SUGGESTION_BENCH_SAVED_ONE_FORMAT := "Saves about 1 bench turn on %s (takes %d to make)"
const SUGGESTION_BENCH_BUILD_ONE_FORMAT := "Saves about %d bench turns on %s (takes 1 to make)"
## An item with no offer on this band (the catalogues not yet ingested) still names itself.
const SUGGESTION_ITEM_FALLBACK_FORMAT := "%s"
## How a suggestion row and its button are found by IDENTITY, valued the ITEM ID.
const SUGGESTION_META := "crafting_suggestion"
const SUGGESTION_QUEUE_META := "crafting_suggestion_queue"
## The refusal line under a refused suggestion's dead button.
const SUGGESTION_REASON_META := "crafting_suggestion_reason"
## The muted material-shortfall line in a suggestion's words column, valued the ITEM ID.
const SUGGESTION_SHORTFALL_META := "crafting_suggestion_shortfall"

## **WHEN THE BAND OWNS NO UNITS, ONE WORDING FOR EVERY ROW**, keyed off `count` — never off
## `remaining == 0`, since a spent batch is REMOVED and worn-out and never-made both read zero
## condition.
##
## ⛔ **IT ANSWERS THE COLUMN IT SITS UNDER, WHICH IS `Owned`.** This split into two consequence
## wordings — `Bare hands` for a kit, `Not made` for a bench tool — and the kit half was nonsense the
## moment it was visible: *"Owned: Bare hands"* tells a player they own their own hands. It went
## unnoticed for as long as it did only because a spawn stocked a party's worth of every kit, so the
## cell never had to say *none* about a kit at all; removing the default stock put it on eleven rows
## at once. **A consequence wording still has to be an answer to the question in the column head.**
## `Not made` is one — it says the band has none and never built any. `×0` is the same fact and the
## worse sentence, which is why the cell is words rather than a count.
##
## The kit/tool distinction survives as **colour, not wording** (`DANGER` against `INK_FAINT` at the
## call site): a kit the band lacks has people working bare-handed right now, a bench tool it never
## built does not.
##
## **A CRAFTED-MATERIAL ROW ANSWERS IT THE SAME WAY.** The stock rows had a third sentence of their
## own, `None on hand`, for the identical fact under the identical column head: a pile the band holds
## none of. Three wordings for *we have none* read as three different states to anyone scanning the
## column, so the material row says `Not made` alongside the kit and the tool. The distinction between
## the kinds of thing stays where the rest of it already lives — in the INK, not in the words.
const OWNED_NONE := "Not made"
## **ONE LINE PER GRADE**, counts summed across the batches that share one — two `good` batches at
## different wear are one line of `×5`, wear not being this panel's fact. Best grade first.
##
## **WHAT THE BAND HOLDS OF A CRAFTED MATERIAL IS NOT COUNTED WITH THIS** — the pile reads as ONE
## TOTAL in the rail's own `BATCH_AMOUNT_FORMAT` (`9.3`), summed across the material's batches.
## **A stock recipe owns something and the panel knew it all along** — that cell stated the recipe's
## YIELD (`→ 1 hurdles`) under a column head that says *Owned*, while the band's 5.0 hurdles sat in
## `material_batches` being drawn in the rail 250px to its left. The yield moved to the Rebuild-costs
## cell, where an arrow has a left-hand side (see `COST_YIELD_FORMAT`).
##
## **NO RATING CHIPS AND NO PER-BATCH SPLIT THERE** — both are the RAIL's fact, drawn 250px wide and
## always visible, and at shipped axis names (`stoutness` / `span`) a chip pair wraps inside
## `COLUMN_OWNED_WIDTH`, so the duplicate cost the ledger real height. Without the chips the split
## would be two indistinguishable numbers anyway; equipment splits by GRADE because a grade is
## rendered nowhere else.
##
## **THE AMOUNT IS FRACTIONAL AND THE `×` IS DELIBERATELY ABSENT.** Equipment is counted (`×26`
## sleds); a material is measured — 22.8 hide, 5.0 hurdles — and an `×5` there would be a lie the first
## turn a pile is not whole. It is SIZED like the count (`OWNED_COUNT_FONT_SIZE`) all the same: the two
## answer the same question about different kinds of thing.
const OWNED_COUNT_FORMAT := "×%d"
## How the Owned cell is found by IDENTITY. It carries the row's own item id, so a claim about what
## reaches the CELL (a tier word) can be scoped to the cell rather than to the ledger —
## the recipe popup and the Make picker name tiers by design, and a panel-wide text scan cannot tell
## them apart from a cell.
const OWNED_CELL_META := "crafting_owned_cell"

## `CraftOffer.severity` and `EquipmentBatchState.lifeSeverity` — two vocabularies on purpose (an
## offer is an invitation, a condition band is a reading of wear, so `good` means nothing on the
## second). Only the offer's is rendered here; the life one is the urgency sort's key.
const SEVERITY_DANGER := "danger"
const SEVERITY_NEUTRAL := "neutral"
const SEVERITY_GOOD := "good"
const LIFE_SEVERITY_HEALTHY := "healthy"
const LIFE_SEVERITY_WARN := "warn"
const LIFE_SEVERITY_DANGER := "danger"

## The tint each published severity renders in — **ONE table, read by every surface that renders a
## sim-resolved refusal**: the ledger's offer rows and the bench well's blocked line. A second table
## for the bench would be a second opinion about what `danger` looks like, and the bench's severity is
## published in this exact vocabulary precisely so it does not need one.
## **BUILT IN `apply_palette` AT THE END OF THIS BLOCK, NOT HERE** — its values are themed `HudStyle`
## colours, which are `static var`s: a `const` table is a parse error against one, and a static-var
## initializer would freeze at whatever palette was loaded before the theme was installed. Every named
## tint below it is assigned there for the same reason.
static var REASON_COLORS := {}
## What an unrecognised severity renders in — and `neutral`'s own tint, which is the same answer: a
## refusal the sim did not mark as a problem reads QUIET rather than as an alarm. Named so both
## readers of `REASON_COLORS` fall back to one ink instead of each spelling the default itself.
static var REASON_COLOR_QUIET: Color = Color()
## How the urgency sort ranks a row: worn first, untouched last. Read off the PUBLISHED life
## severity, so the order the player sees is the sim's own reading of what is running out.
const LIFE_SEVERITY_RANK := {
	LIFE_SEVERITY_DANGER: 0,
	LIFE_SEVERITY_WARN: 1,
	LIFE_SEVERITY_HEALTHY: 2,
}
const LIFE_SEVERITY_RANK_UNKNOWN := 3

## The rail's chips: the TOP band of the shared rating vocabulary reads as a strength, the BOTTOM as
## a weakness, and everything between stays quiet. Both ends come from the published legend
## (`characteristic_bands`, ascending) rather than from a threshold typed here — the sim owns the cut
## points, and a client with its own would disagree with the word beside them.
static var CHIP_HIGH_COLOR: Color = Color()
static var CHIP_LOW_COLOR: Color = Color()
static var CHIP_NEUTRAL_COLOR: Color = Color()

## **THE OWNED GRADE CHIP'S TINT IS THE BAND'S POSITION IN THE PUBLISHED LEGEND, never a match on its
## name.** `characteristic_bands` rides the wire ascending and the rail above already takes its
## strength/weakness reading off the legend's ENDS; a `{"excellent": HEALTHY}` table here would be a
## client-side copy of a vocabulary the sim owns, and would silently render every chip neutral the day
## a band is renamed or a fifth one is added. Resolved by INDEX: the last rung reads as the best work
## the ladder has, the rung below it as good work, the first as the bottom of the ladder, and anything
## between stays quiet. A grade the legend does not contain renders NO chip at all — a start-stocked
## unit publishes `""`, and a spawn's kit was never on a bench and makes no quality claim.
static var OWNED_GRADE_TOP_COLOR: Color = Color()
static var OWNED_GRADE_HIGH_COLOR: Color = Color()
static var OWNED_GRADE_LOW_COLOR: Color = Color()
static var OWNED_GRADE_MID_COLOR: Color = Color()

## Install the current `HudStyle` palette into this file's tints. Called by `HudPalette.apply()` after
## `HudStyle.apply_palette`; it takes no palette of its own, because none of these is a colour in its
## own right — each is one HUD ink re-stated in the crafting panel's vocabulary.
static func apply_palette() -> void:
	REASON_COLORS = {
		SEVERITY_DANGER: HudStyle.DANGER,
		SEVERITY_GOOD: HudStyle.SIGNAL,
	}
	REASON_COLOR_QUIET = HudStyle.INK_FAINT
	CHIP_HIGH_COLOR = HudStyle.SIGNAL
	CHIP_LOW_COLOR = HudStyle.INK_FAINT
	CHIP_NEUTRAL_COLOR = HudStyle.INK_DIM
	OWNED_GRADE_TOP_COLOR = HudStyle.HEALTHY
	OWNED_GRADE_HIGH_COLOR = HudStyle.SIGNAL
	OWNED_GRADE_LOW_COLOR = HudStyle.INK_FAINT
	OWNED_GRADE_MID_COLOR = HudStyle.INK_DIM

# ---- geometry, measured off the prototype -------------------------------------------------------
## The panel's NOMINAL width. It is a floor, not a cap: the card refits to its content through
## `AutoSizingPanel.fit_width`, so a long recipe name widens the card instead of clipping the table.
const PANEL_WIDTH := 960.0
const PANEL_MIN_HEIGHT := 240.0
## Clearance kept between the card and the viewport edges — the same margin `WorkInspectorDialog` keeps.
const VIEWPORT_MARGIN := 12.0

## The materials rail, fixed. The main column takes whatever is left.
const RAIL_WIDTH := 250.0
const RAIL_PADDING_H := 18
const RAIL_PADDING_V := 20
const MAIN_PADDING_H := 22
const MAIN_PADDING_V := 20
const COLUMN_SEPARATOR_THICKNESS := 1.0

const HEADER_SEPARATION := 18
const HEADER_PADDING_H := 16
const HEADER_PADDING_V := 13
const ICON_BUTTON_SIZE := 26.0
## The band picker's own width. **`build_option_picker` sets `clip_text` and turns
## `fit_to_longest_item` OFF**, so its minimum width is the arrow alone and a picker left to its
## minimum in a non-expanding row renders as a bare caret with the band's name clipped to nothing.
## The prototype's own 150.
const BAND_PICKER_MIN_WIDTH := 150.0

## The ledger's four columns. ITEM expands into the slack; the other three are fixed so the table
## reads as columns rather than as four independently-wrapping stacks.
const COLUMN_ITEM_MIN_WIDTH := 150.0
## The prototype's OWNED column. It is wider than the 104 the retired Tier column took because it
## carries a count and a grade chip on one line, and a `Not made` chip on a row that owns none.
const COLUMN_OWNED_WIDTH := 172.0
const COLUMN_COST_WIDTH := 140.0
## **THE ACTION COLUMN IS SIZED BY THE REFUSAL, NOT BY THE BUTTON.** `Make` is 40-odd pixels wide;
## what sets this number is the published `reason` under it, which is a whole clause — *"Hide +
## tanning frame → excellent"*, *"Short 5.0 fibre · Short 1.0 hide"* — autowrapped to exactly this
## width. At the 132 it shared with the retired condition column those clauses ran to two lines and
## every row in the table paid for it, so retiring that column bought the width back here rather than
## narrowing the card.
const COLUMN_ACTION_WIDTH := 210.0
const COLUMN_SEPARATION := 10

## **A ROOM NARROWER THAN THE TWO-ZONE TABLE STACKS THE RAIL OVER THE LEDGER AND SHRINKS THE LEDGER'S
## COLUMNS**, because a stage surface is never wider than the stage. The columns' nominal widths above are
## multiplied by a scale that is never below `COLUMN_MIN_SCALE`; the Item column never below
## `COMPACT_ITEM_MIN_WIDTH`.
const COLUMN_MIN_SCALE := 0.45
const COMPACT_ITEM_MIN_WIDTH := 90.0
## A subtitle, a cost cell or a note under Make wraps to at most this many lines and ends in an ellipsis
## past them, the whole text riding its tooltip.
const CELL_MAX_LINES := 2

const BAR_CORNER_RADIUS := 2
const BENCH_BAR_HEIGHT := 3.0
## The width an order row's crew bar claims, so every row's progress bar starts at one x.
const ORDER_CREW_BAR_WIDTH := 96.0
## Air above and below one order row.
const ORDER_ROW_PADDING_V := 3
const ROW_SEPARATION := 4
const GROUP_HEAD_TOP_MARGIN := 14
const LEDGER_ROW_PADDING_V := 7
const RAIL_GROUP_PADDING_V := 10
const SECTION_SEPARATION := 22

## The dim a row's INFORMATION wears when its offer is a shrug rather than a problem — *"Not needed
## yet"*, sorted last and DIMMED rather than hidden, because a kit you own and never use is information
## too. **Never worn by a control** — the Make button or the `N recipes` link — which a fade would make
## read as disabled.
const DIMMED_ROW_ALPHA := 0.55

const TITLE_FONT_SIZE := 12
const ZONE_HEAD_FONT_SIZE := 10
const MATERIAL_NAME_FONT_SIZE := 11
const CRAFT_TRACK_FONT_SIZE := 10
const BATCH_AMOUNT_FONT_SIZE := 14
const CHIP_FONT_SIZE := 10
const BENCH_TITLE_FONT_SIZE := 15
const BENCH_SUB_FONT_SIZE := 12
## The refusal reads at the progress line's own size rather than the teach line's: it sits directly
## under the progress line and the two are the same weight of fact, so a smaller one would read as a
## footnote to the job rather than as the reason it is not moving.
const BENCH_BLOCKED_FONT_SIZE := 12
const BENCH_TEACH_FONT_SIZE := 11
const QUEUE_ROW_FONT_SIZE := 12
const ORDER_STATUS_FONT_SIZE := 10
const ORDER_REASON_FONT_SIZE := 11
const ORDER_STATUS_WIDTH := 56.0
const ORDER_COUNT_WIDTH := 40.0
## The worked order's `made/count` face in the well, at the crew count's size — wide enough for `12/20`.
const HEAD_COUNT_FACE_WIDTH := 52.0
const QUEUE_BUTTON_SIZE := 22.0
const QUEUE_ROW_SEPARATION := 6
## The suggestion rows: the item's name over its one consequence line.
const SUGGESTION_NAME_FONT_SIZE := 13
const SUGGESTION_LINE_FONT_SIZE := 11
## The Queue button's column — wide enough for a refusal under it to wrap rather than stretch the card.
const SUGGESTION_ACTION_WIDTH := 150.0
const CREW_COUNT_FONT_SIZE := 18
const CREW_CAPTION_FONT_SIZE := 10
const CREW_BUTTON_SIZE := 24.0
const CREW_BUTTON_FONT_SIZE := 13
const COLUMN_HEAD_FONT_SIZE := 10
const ITEM_NAME_FONT_SIZE := 14
const ITEM_ROLE_FONT_SIZE := 11
const OWNED_CHIP_FONT_SIZE := 10
## The `×3` beside the chip — the count is the number the eye goes to, so it reads a size up from the
## grade chip rather than matching it.
const OWNED_COUNT_FONT_SIZE := 13
const EMPTY_CELL_FONT_SIZE := 11
const COST_FONT_SIZE := 12
const ACTION_FONT_SIZE := 12
const REASON_FONT_SIZE := 11
const GROUP_HEAD_FONT_SIZE := 10
## The `N recipes` link, at the item's second-line size so a multi-recipe row is no taller than a
## single-recipe one with its role line.
const RECIPES_LINK_FONT_SIZE := 11
const RECIPES_POPUP_TITLE_FONT_SIZE := 10
const RECIPES_POPUP_HEAD_FONT_SIZE := 10
const RECIPES_POPUP_CELL_FONT_SIZE := 12
const PICKER_HEADING_FONT_SIZE := 13
const PICKER_OPTION_FONT_SIZE := 12
const PICKER_NOTE_FONT_SIZE := 11

## The popup's inner padding, the gap between its grid's columns and between its rows, and how far
## below the link it hangs.
const RECIPES_POPUP_PADDING := 10
const RECIPES_POPUP_COLUMN_SEPARATION := 14
const RECIPES_POPUP_ROW_SEPARATION := 6
const RECIPES_POPUP_GAP := 4.0
## The picker's inner padding, the vertical gap between its lines, and the width of its recipe-name
## column (the radio's own face) — fixed, so the summaries line up down the picker.
const PICKER_PADDING_H := 14
const PICKER_PADDING_V := 12
const PICKER_LINE_SEPARATION := 6
const PICKER_LABEL_WIDTH := 110.0
## **A RECIPE'S COST CELL IN THE POPUP AND THE PICKER, WIDE ENOUGH NOT TO WRAP.** The ledger's cost
## column is 140 and wraps a three-input recipe onto two lines on purpose (`COLUMN_COST_WIDTH`); in a
## comparison of two recipes a wrapped cost breaks the line-per-recipe reading, and in the popup's grid
## the flow otherwise shrinks to one clause per line. The shipped three-input knapped spear —
## `1 stone · 2 wood · 1 fibre` — fits on one.
const RECIPE_COST_WIDTH := 180.0
## The picker's border width. It wears `SIGNAL_DEEP`, the prototype's "this is a choice being made"
## edge, over the bench well's own readout fill.
const PICKER_BORDER_WIDTH := 1
## The space below the picker before the next row's hairline — the prototype's own 12.
const PICKER_MARGIN_BOTTOM := 12

## The letter-spacing effect the prototype's uppercase eyebrows carry is not expressible in Godot's
## Label, so the heads are simply uppercased — the same treatment `HudWidgets.alloc_section_label`
## already gives every zone head in this HUD.

## The Item cell's second line — what this row IS, every one of them a JOIN of published fields
## rather than an authored table: a tool names the material it bounds (`materials[].tool_item_id`), a
## stock recipe names the CRAFT and the characteristic its input is SPENT worst-first on
## (`inputs[].reads_axis`), and a kit row names the craft that makes it (`RecipeDefState.craft`, whose
## display name is resolved sim-side). A row whose join finds nothing simply shows no second line.
##
## **THE STOCK LINE NAMES NO MATERIAL, and leads with the craft like every other row.** It read
## `Reads hide suppleness` until it was reported as meaningless, and both halves of that were wrong:
## two bare nouns collide with no separator between them, and the *material* is the one fact the row
## already states twice over — the Rebuild-costs cell beside it says `4 wood · 0.5 hide`, and the sim's
## own refusal under the button says `Hide, no tanning frame`. Leading with the craft is also what
## keeps line two a CATEGORY on every row — the stock row was the only one whose line two was a
## sentence.
##
## **⛔ THE AXIS IS A SPEND ORDER HERE, NOT A QUALITY. THIS LINE SAID `%s · quality from %s` AND THE
## CLAIM WAS FALSE ON EVERY ROW IT COULD EVER RENDER ON.** It was justified as "the whole of *there is
## no best hide*: the same pelt makes a good sled (reads toughness) and poor hurdles (reads
## suppleness)" — and *poor hurdles* is the dead claim. **A grade is a property of EQUIPMENT**: it is
## stamped on an equipment batch and read back off it, while a `MaterialBatch` carries its own
## `characteristics` and has nowhere to put one. So `RecipeDef::grade_for` resolves NO grade for a
## recipe whose outputs are all materials, `CraftOffer.outputGrade` publishes `""`, and the refusal
## renders `Hide, no tanning frame` with no dangling arrow. Every set of hurdles the bench ever makes
## carries the recipe's own `stoutness 0.6 / span 0.6`, whatever hide went into it.
##
## **THE AXIS STAYS ON THE LINE BECAUSE IT STILL DOES SOMETHING REAL.** `reads` is OVERLOADED
## sim-side: `systems/crafting.rs::spend_axis` falls through the same field to pick WHICH batches of
## the input are consumed, worst-first on that axis. On a material-only recipe only that half
## survives — the bench eats your least supple hide and leaves the supple one alone — and it is a fact
## the player can learn nowhere else on this panel, so dropping the clause would cost him it. The line
## states the half that is true.
##
## **THIS FORMAT RENDERS ONLY ON A MATERIAL-ONLY RECIPE, AND NEEDS NO GATE OF ITS OWN.** Its one
## caller is `CraftingPanel._role_line`'s `group == GROUP_STOCK` branch, and `stock` is the wire's own
## word for *"this recipe makes a material"* — the sim derives it as `output_equipment_id().is_none()`
## (`snapshot/crafting.rs::group_of`), the same predicate as `outputs_only_materials()` and the same
## one that makes `outputItemId` empty. A second test against `outputGrade == ""` would be BROADER
## than the fact wanted, that field also emptying on a recipe that reads no characteristic at all.
## The served materials of one craft line, joined: `fibre and cordage`, `hide, leather and bone`.
const ROLE_TOOL_LIST_SEPARATOR := ", "
const ROLE_TOOL_LIST_FORMAT := "%s and %s"
const ROLE_TOOL_FORMAT := "Bench tool — %s"
## **WHAT A BENCH TOOL BUYS, against bare hands, for crafts of its material** — the row's second line,
## `Fibre crafts 4× faster · 15% less fibre · up to excellent`. Speed is the tool's `craft_speed` over the
## material's bare-hand rate; the saving is `1 − craft_material_efficiency` as a whole percent (the
## clause drops when it rounds to 0); the quality is the band name the tool's `craft_quality_ceiling`
## falls in, read off the published band legend. `ROLE_TOOL_FORMAT` stays as the line when the equipment
## config has not arrived.
const ROLE_TOOL_SPEED_FORMAT := "%s crafts %s× faster"
const ROLE_TOOL_SAVING_FORMAT := "%d%% less %s"
const ROLE_TOOL_QUALITY_FORMAT := "up to %s"
const ROLE_TOOL_SEPARATOR := " · "
## The same three benefits as one sentence for the hover; `%s` slots are tool, material, speed, the
## optional saving clause, the best band, and the optional bare-hand clause.
const ROLE_TOOL_TOOLTIP_FORMAT := "With a %s, %s work goes %s× as fast as by hand,%s and can reach %s quality%s."
const ROLE_TOOL_TOOLTIP_SAVING_FORMAT := " uses %d%% less %s,"
const ROLE_TOOL_TOOLTIP_HAND_FORMAT := " (bare hands top out at %s)"
## The speed multiple is rounded to this step before printing; whole multiples drop the decimal.
const ROLE_TOOL_SPEED_STEP := 0.1
const ROLE_STOCK_FORMAT := "%s · worst %s spent first"
## The same line on a recipe whose craft the sim has not published — the axis clause alone,
## capitalized, rather than a leading separator with nothing before it.
const ROLE_STOCK_NO_CRAFT_FORMAT := "Worst %s spent first"

## The cost cell's per-material clause: the amount, then the material.
const COST_CLAUSE_FORMAT := "%s %s"
const COST_SEPARATOR := " · "
## **WHAT A PASS YIELDS, ON ITS OWN LINE UNDER WHAT IT COSTS** — `4 wood · 0.5 hide` and then
## `→ 1 hurdles` beneath it. It sits in the cost cell rather than in the Owned cell because
## `inputs → output` is what an arrow means: alone in a cell, with nothing on its left, `→ 1 hurdles`
## named a relation whose other side was missing. The break is DELIBERATE and not a wrap — the cell
## stacks the inputs' flow and this label (see `CraftingPanel._build_cost_cell`), because the shipped
## two-input recipe overruns `COLUMN_COST_WIDTH` and a wrapped flow would strand the arrow at the head
## of line two. Rendered on a recipe whose output is a MATERIAL and on no other — a kit recipe's output
## is the row's own name, and restating it would be the arrow pointing at the title.
const COST_YIELD_FORMAT := "→ %s %s"
## A cost amount reads whole where it is whole — a recipe asking for 12 fibre should not say 12.0.
const COST_AMOUNT_DECIMALS := 1
const COST_WHOLE_EPSILON := 0.05

# ---- A WHOLE KIT AS ONE BENCH ORDER (issue #780) --------------------------------------------------
# `.claude/rules/client/crafting-panel.md` -> "A WHOLE KIT IS ONE BENCH ORDER". Every number here comes
# off the wire (`PopulationCohortState.kitNeeds` / `materialsFree`, `BenchState.kitOrders`,
# `BenchOrder.kitOrder`); this block holds their keys, the words the KITS group, its picker and the
# grouped queue box speak, and the geometry measured off the approved prototype.

## `PopulationCohortState.kitNeeds` — one row per orderable kit, config order: its `jobs` (job
## tokens), the head count `people` on them and one `items` entry per item the kit uses.
const BAND_KIT_NEEDS_KEY := "kit_needs"
const KIT_NEED_KIT_ID_KEY := "kit_id"
const KIT_NEED_DISPLAY_NAME_KEY := "display_name"
const KIT_NEED_JOBS_KEY := "jobs"
const KIT_NEED_PEOPLE_KEY := "people"
const KIT_NEED_ITEMS_KEY := "items"
## One kit item: how many workers one unit serves, the units that serve THIS kit's jobs (`have`) and the
## units the bench already owes (`queued`), and one `recipes` row per recipe that makes it.
const KIT_ITEM_ID_KEY := "item_id"
const KIT_ITEM_WORKERS_PER_UNIT_KEY := "workers_per_unit"
const KIT_ITEM_HAVE_KEY := "have"
const KIT_ITEM_QUEUED_KEY := "queued"
## Whole units of the item FINISHED at the bench and parked until the top of next turn. `queued`
## INCLUDES them (queued = still-to-make + finished), so the still-to-make count is `queued - finished`.
const KIT_ITEM_FINISHED_KEY := "finished"
## Units actually claimed by rows, pools, sites and queued builds on this kit (a float), and the whole
## units missing on those claims before the bench's queue is netted off (an int).
const KIT_ITEM_CLAIMED_KEY := "claimed"
const KIT_ITEM_SHORT_KEY := "short"
## A claim under this is none (float noise in the sim's sums).
const KIT_CLAIMED_MIN := 0.005

## **THE PEOPLE COUNT READS THE WAGE ROWS** — `labor_assignments[]`: its head count (`workers`), the kit it
## runs (`kit_id`) and its table of equipment (`kit_toe` lines `{item_id, required, filled}`).
const BAND_LABOR_ASSIGNMENTS_KEY := "labor_assignments"
const ASSIGNMENT_WORKERS_KEY := "workers"
const ASSIGNMENT_KIT_ID_KEY := "kit_id"
const ASSIGNMENT_KIT_TOE_KEY := "kit_toe"
const TOE_ITEM_ID_KEY := "item_id"
const TOE_REQUIRED_KEY := "required"
const TOE_FILLED_KEY := "filled"
const KIT_ITEM_RECIPES_KEY := "recipes"
## One recipe of a kit item: what a PASS yields and what a pass costs, the bench's material efficiency
## already applied — the terms the picker's shortage arithmetic is exact over.
const KIT_RECIPE_ID_KEY := "recipe_id"
const KIT_RECIPE_OUTPUT_PER_PASS_KEY := "output_per_pass"
const KIT_RECIPE_INPUTS_KEY := "inputs"
## `{material_id, amount}` — an input row and a `materials_free` row alike.
const MATERIAL_AMOUNT_MATERIAL_ID_KEY := "material_id"
const MATERIAL_AMOUNT_AMOUNT_KEY := "amount"
## `PopulationCohortState.materialsFree` — the stock left after every queued order's claims.
const BAND_MATERIALS_FREE_KEY := "materials_free"
## `BenchState.kitOrders` — the live whole-kit orders, oldest first — and `BenchOrder.kitOrder`, the
## one a part belongs to (`NO_KIT_ORDER` for a plain order).
const BENCH_KIT_ORDERS_KEY := "kit_orders"
const KIT_ORDER_ID_KEY := "id"
const KIT_ORDER_KIT_ID_KEY := "kit_id"
const KIT_ORDER_KITS_KEY := "kits"
## Items its FINISHED parts made; a part still on the queue reports its own `made`.
const KIT_ORDER_DONE_KEY := "done"
const ORDER_KIT_ORDER_KEY := "kit_order"
const NO_KIT_ORDER := 0

## The ledger's KITS group — above `Gear`, folded like it, found by the same head meta.
const KITS_HEAD := "Kits"

## **THE JOB NOUNS, ONE TABLE** — plural / singular, keyed by the job token a kit names.
const KIT_JOB_WORDS := {
	"hunt": {"noun": "hunters", "one": "hunter"},
	"forage": {"noun": "harvesters", "one": "harvester"},
	"scout": {"noun": "scouts", "one": "scout"},
	"expedition": {"noun": "rangers", "one": "ranger"},
	"extract": {"noun": "cutters", "one": "cutter"},
	"quarrywork": {"noun": "quarriers", "one": "quarrier"},
	"agriculture": {"noun": "tillers", "one": "tiller"},
	"husbandry": {"noun": "herders", "one": "herder"},
	"builders": {"noun": "builders", "one": "builder"},
	"roadwork": {"noun": "roadbuilders", "one": "roadbuilder"},
}
## A kit that names more than one job counts workers, not any one job's people.
const KIT_MULTI_JOB_WORDS := {"noun": "workers", "one": "worker"}
const KIT_JOB_NOUN_KEY := "noun"
const KIT_JOB_ONE_KEY := "one"

# -- the ledger row
## `<item names joined> — <job noun>`.
const KIT_ROLE_FORMAT := "%s — %s"
const KIT_ROLE_ITEM_SEPARATOR := " · "
const KIT_OWNED_FORMAT := "%d of %d"
const KIT_OWNED_CHIP := "equipped"
const KIT_NONE_EQUIPPED := "None equipped"
const KIT_NOT_USED := "Not used"
## One kit at each item's suggested recipe — said once under the cost.
const KIT_COST_EACH := "each"
## `<g> <noun|one> without <item>`, the first item with a gap nobody has queued.
## The item's OWN name is a label (`Sled 5 short`), never a noun to be counted: display names are
## mixed singular and plural (Sled, Crook, Baskets, Hoes) and no pluraliser is built.
const KIT_REASON_SHORT_FORMAT := "%s %d short"
## `, 3 coming` — the units the bench's queue STILL OWES of a short item (`queued - finished`).
const KIT_REASON_COMING_FORMAT := ", %d coming"
## `, 1 finished, arrives next turn` — units already made and parked until the top of next turn.
const KIT_REASON_FINISHED_FORMAT := ", %d finished, arrives next turn"
const KIT_REASON_SHORT_SEPARATOR := " · "
const KIT_REASON_ALL_FORMAT := "All %d %s equipped"
## Nothing claims any item of the kit: it costs nobody anything yet, so it says so quietly.
const KIT_REASON_NOT_IN_USE := "Not in use"

# -- the picker
const KIT_PICKER_HEADING_FORMAT := "Make how many %ss?"
const KIT_PICKER_COLUMN_ITEM := "Item"
const KIT_PICKER_COLUMN_OWNED := "Owned"
const KIT_PICKER_COLUMN_MAKE := "Make"
const KIT_PICKER_COLUMN_RECIPE := "Recipe"
const KIT_PICKER_SHORT_FORMAT := "Short %s for all %d"
const KIT_PICKER_SHORT_PART_FORMAT := "%s %s"
const KIT_PICKER_SHORT_SEPARATOR := " · "
const KIT_PICKER_QUEUES_FORMAT := "Queues %d items as one kit order"
const KIT_PICKER_QUEUES_ONE_FORMAT := "Queues %d item as one kit order"
const KIT_PICKER_OPEN_LABEL := "Close"
## A shortage under this reads as `0.0` at the display's one decimal, so it is not drawn as one.
const KIT_SHORT_EPSILON := 0.05
const KIT_PICKER_COUNT_DECREMENT := "−"
const KIT_PICKER_COUNT_INCREMENT := "+"
## A kit order is for at least one kit.
const KIT_COUNT_MIN := 1

# -- the grouped queue box
const KIT_ORDER_TITLE_FORMAT := "%s ×%d"
const KIT_ORDER_PROGRESS_FORMAT := "%d of %d made"
const KIT_ORDER_PART_FORMAT := "%s %d/%d"
const KIT_ORDER_PART_SEPARATOR := " · "
const ORDER_STATUS_WORKING := "Working"
const KIT_ORDER_RAISE_TOOLTIP := "Move the whole kit up one place."
const KIT_ORDER_REMOVE_TOOLTIP := "Take the whole kit off the bench — items already made stay in the store"
const KIT_ORDER_FOLD_TOOLTIP := "Show or hide the kit's parts."
## The bench well's title, when the worked order belongs to a kit order.
const BENCH_FOR_KIT_FORMAT := " · for %s"

# -- how a harness reaches them
const KIT_ROW_META := "crafting_kit_row"
const KIT_MAKE_BUTTON_META := "crafting_kit_make"
const KIT_OWNED_META := "crafting_kit_owned"
const KIT_REASON_META := "crafting_kit_reason"
const KIT_COST_META := "crafting_kit_cost"
const KIT_PICKER_META := "crafting_kit_picker"
const KIT_PICKER_FACE_META := "crafting_kit_picker_people"
const KIT_PICKER_MINUS_META := "crafting_kit_picker_minus"
const KIT_PICKER_PLUS_META := "crafting_kit_picker_plus"
## Valued the item id: the MAKE cell and the OWNED cell of one item's row.
const KIT_PICKER_MAKE_META := "crafting_kit_picker_make"
const KIT_PICKER_OWNED_META := "crafting_kit_picker_owned"
const KIT_PICKER_RECIPE_CELL_META := "crafting_kit_picker_recipe_cell"
## Valued the recipe id: one radio.
const KIT_PICKER_RADIO_META := "crafting_kit_picker_radio"
const KIT_PICKER_MESSAGE_META := "crafting_kit_picker_message"
const KIT_PICKER_START_META := "crafting_kit_picker_start"
const KIT_PICKER_CANCEL_META := "crafting_kit_picker_cancel"
## Valued the kit order id.
const KIT_ORDER_BOX_META := "crafting_kit_order_box"
const KIT_ORDER_STATUS_META := "crafting_kit_order_status"
const KIT_ORDER_TITLE_META := "crafting_kit_order_title"
const KIT_ORDER_PROGRESS_META := "crafting_kit_order_progress"
const KIT_ORDER_SUMMARY_META := "crafting_kit_order_summary"
const KIT_ORDER_FOLD_META := "crafting_kit_order_fold"
const KIT_ORDER_RAISE_META := "crafting_kit_order_raise"
const KIT_ORDER_REMOVE_META := "crafting_kit_order_remove"
## Valued the part's ORDER index.
const KIT_ORDER_PART_META := "crafting_kit_order_part"
const KIT_ORDER_PART_STATUS_META := "crafting_kit_order_part_status"
## The well's `· for <Kit>` suffix.
const BENCH_FOR_KIT_META := "crafting_bench_for_kit"

# -- geometry, measured off the prototype
const KIT_PICKER_ITEM_WIDTH := 110.0
const KIT_PICKER_OWNED_WIDTH := 64.0
const KIT_PICKER_MAKE_WIDTH := 56.0
const KIT_PICKER_CELL_FONT_SIZE := 12
const KIT_PICKER_COST_FONT_SIZE := 11
const KIT_PICKER_GRID_H_SEPARATION := 8
const KIT_PICKER_GRID_V_SEPARATION := 8
const KIT_PICKER_RADIO_SEPARATION := 12
const KIT_EACH_FONT_SIZE := 10
const KIT_ORDER_BOX_BORDER_WIDTH := 1
const KIT_ORDER_BOX_CORNER_RADIUS := 6
const KIT_ORDER_BOX_PADDING_H := 4
const KIT_ORDER_BOX_PADDING_V := 3
const KIT_ORDER_BOX_MARGIN_V := 4
const KIT_ORDER_BAR_WIDTH := 120.0
const KIT_ORDER_BAR_HEIGHT := 3.0
const KIT_ORDER_PART_INDENT := 30.0
const KIT_ORDER_PART_STATUS_MARGIN := 6
## An `output_per_pass` of nothing is read as one unit a pass, so the passes arithmetic divides by something.
const KIT_DEFAULT_OUTPUT_PER_PASS := 1.0
