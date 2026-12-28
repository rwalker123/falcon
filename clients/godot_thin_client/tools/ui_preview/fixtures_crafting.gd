class_name CraftingFixtures
extends RefCounted

## **THE SIM-SHAPED CRAFTING FIXTURES** the production overlay's chapters build on: the prototype's own band
## (a bench with several orders, kits, offers, suggestions, material batches), its recipe book, its materials
## and craft knowledge. Every refusal, grade and craft name is one the SIM would have resolved; the client
## renders them verbatim, so a fixture that composed any of them here would test the harness's spelling.
## Pure data builders: no chapter state, no assertions. `h` is the `ui_preview` harness, set by the caller
## for the few builders that read the HUD.

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

var h

## The band this chapter composes for. Its own entity, so it cannot be confused with the reference
## band the rest of the run uses.
const CRAFTING_BAND_ENTITY := 971

## The ladder each craft's `progress` is measured against — the sim's published
## `completion_threshold`, which is what stops the client inventing a scale of its own.
const CRAFT_THRESHOLD := 100.0

## **THE TWO SHIPPED TIERS.** Every item opens at `plain` — bone, hide and fibre work — and `spears`,
## `clubs` and `hoes` carry a second, `flint` (knapped stone and wood). The ledger no longer heads a
## section with a tier: one row per ITEM carries both of an item's recipes, so the tier a recipe makes
## is named by its `recipeLabel`, in the popup and the picker.
const TIER_PLAIN := "plain"

const TIER_FLINT := "flint"

## **THE RECIPES OF A TWO-RECIPE ITEM, spelled as the sim publishes them.** Spears are pointed with
## bone at the `plain` tier or knapped at `flint`; baskets are woven of reed or withy at ONE tier,
## which is what makes them the substitute case — the popup's Owned column is absent there. The ids
## are the recipe book's own, and the labels are what the popup and the picker must render verbatim.
const SPEARS_BONE_RECIPE := "spears"

const SPEARS_FLINT_RECIPE := "spears_flint"

const SPEARS_BONE_LABEL := "Bone"

const SPEARS_FLINT_LABEL := "Flint"

const BASKETS_REED_RECIPE := "baskets"

const BASKETS_WITHY_RECIPE := "baskets_withy"

const BASKETS_REED_LABEL := "Reed"

const BASKETS_WITHY_LABEL := "Withy"

const CLUBS_BONE_RECIPE := "clubs"

const CLUBS_STONE_RECIPE := "clubs_stone"

const CLUBS_BONE_LABEL := "Bone"

const CLUBS_STONE_LABEL := "Stone"

## What each spear recipe makes and how long a fresh one lasts — resolved sim-side, rendered verbatim.
## The flint spear hits harder and breaks sooner, which is the whole of why it is a choice.
const SPEARS_BONE_MAKES := "20 attack"

const SPEARS_FLINT_MAKES := "26 attack"

const SPEARS_BONE_LASTS := "250 blows"

const SPEARS_FLINT_LASTS := "175 blows"

## The reference band's spears, all at the `plain` tier — six, which is the popup's Owned figure on the
## Bone line and the zero on the Flint one.
const SPEARS_PLAIN_OWNED := 6

## **THE BENCH'S FULL NAME, as the sim publishes it for a job on a two-recipe item.** Rendered VERBATIM;
## the client composes no `item · recipe` of its own.
const BENCH_TWO_RECIPE_NAME := "Baskets (Reed)"

## The band's two-tier stock, batch by batch. Spears sit at two GRADES of `flint` — and the `good`
## pair at different wear, which the cell must sum into one line rather than list twice — while the
## clubs are a single grade at the older `plain` tier, so the cell has a tier word to leak.
const TWO_TIER_SPEARS_GOOD_A := 3

const TWO_TIER_SPEARS_GOOD_B := 2

const TWO_TIER_SPEARS_EXCELLENT := 1

const TWO_TIER_CLUBS_POOR := 4

## **THE CRAFTED PILE THE STOCK ROW REPORTS, AND WHAT ONE PASS OF IT YIELDS.** Named because the
## claims below are arithmetic about these three and a literal typed twice is a claim nobody can
## re-derive. **Both amounts are deliberately un-whole, and so is their sum**: a material is measured,
## not counted, so the Owned cell states `9.3` and an equipment-column `×n` would round it to `×9` —
## the assertion reads the total back through the rail's own `BATCH_AMOUNT_FORMAT`, so a cell that
## counts fails it. **TWO batches for one total** is what makes the summing visible at all: with a
## single batch, a cell printing the first amount it finds passes every claim about the pile.
const STOCK_CORDAGE_STOUT := 6.5

const STOCK_CORDAGE_SLACK := 2.8

## The yield is WHOLE, so the cost cell's `_amount_text` prints `6` rather than `6.0` — the same
## whole-where-it-is-whole rule the input clauses beside it follow.
const STOCK_CORDAGE_YIELD := 6.0

## Where each of the three crafts stands. Weaving is DONE (this band gathers), Tanning is climbing (it
## hunts deer) and Bone-working is stalled at 12% — which is not an error state but a band standing in
## country with no bone game. The land decides what you are good at.
## The crew weaving baskets on the running bench — named because the head-count claims below are
## arithmetic ABOUT it, and a literal repeated in three places is a claim nobody can re-derive.
const BENCH_CREW := 2

## **THE REST OF THE THREE-ORDER BENCH (#873)**: the spears order's one by-hand crafter, its cap, its rate
## through bare hands (0.5), the baskets' two items in flight and the loom their crew stands at, and the
## sim's own neutral refusal for the order it could not staff.
const BENCH_SPEARS_CREW := 1

const SPEARS_CREW_CAP := 2

const SPEARS_RATE := 0.5

const SPEARS_PROGRESS := 1.0

const SPEARS_DRAWN_WOOD := 1.0

const BENCH_ITEMS_IN_FLIGHT := 2

const BENCH_TOOL := "loom"

const SPARE_HANDS_REASON := "No spare hands this turn"

## **THE RUNNING BENCH'S OWN THREE NUMBERS.** Named because every claim about the finish estimate is
## arithmetic ABOUT them: 1.0 of the 6 `work` a pass costs, and a rate of 4.0 a turn — two crafters at
## `progress_per_worker_turn` 2.0 with a tool bounding the bench at `craft_speed` 1.0. (Bare-handed,
## `craft_speed` is 0.5 and the rate equals the head count, so a bare bench could not tell a panel that
## reads the wire from one that guessed off the crew.) **The fixture is chosen so a re-derivation fails
## visibly**: `remaining / rate` is 2 turns while `remaining / crew` is 3, so a panel that guessed the
## rate off the head count renders a different sentence rather than the same one.
const BENCH_WORK := 6.0

const BENCH_PROGRESS := 3.0

const BENCH_RATE := 4.0

## What the bench has already withdrawn for the pass in flight — the amounts the STORE lost, which is
## what a clear destroys and what its tooltip has to name. Deliberately unlike the recipe's own input
## row, since the two differ the moment a bench tool's material efficiency applies.
const BENCH_DRAWN_FIBRE := 2.0

const BENCH_DRAWN_HIDE := 0.2

## **THE RUNNING BENCH'S HEAD ORDER** — two baskets asked for, one made, which is what the head row's
## `1/2` reads. Its `−` is DEAD (a count of one would finish the order); the queue state below stages
## a head with room to come down.
const BENCH_ORDER_COUNT := 4

const BENCH_ORDER_MADE := 1

const WEAVING_PROGRESS := 100.0

const TANNING_PROGRESS := 41.0

const BONE_WORKING_PROGRESS := 12.0

## The queued band's three orders: the head working baskets (1 of 3), a PAUSED flint-spear order that
## was raised over and still holds its cut pile, and a sled order that merely waits.
const QUEUE_HEAD_COUNT := BENCH_ORDER_COUNT

const QUEUE_PAUSED_INDEX := 1

const QUEUE_PAUSED_COUNT := 2

const QUEUE_WAITING_INDEX := 2

const QUEUE_WAITING_COUNT := 1

## The paused order's name, as the recipe book composes it — the sim's own `full_name` shape.
const QUEUE_PAUSED_NAME := "Spears (Flint)"

const QUEUE_WAITING_NAME := "Sled"

## **THE THREE SUGGESTIONS, IN THE SIM'S RANK ORDER** — workers going without, descending:
## clubs (4 warriors, REFUSED — the only recipe is short of bone), spears (3 hunters on TAKE rows,
## two recipes so its Queue opens the picker), sled (2 workers whose shortage costs WORK a turn).
const SUGGEST_CLUBS_COUNT := 4

const SUGGEST_SPEARS_COUNT := 3

const SUGGEST_SLED_COUNT := 2

const SUGGEST_SLED_WORK := 1.6

## The reference band with a three-order queue and three suggestions on it.
func _queued_band() -> Dictionary:
	var band := _crafting_band()
	band["craft_suggestions"] = _craft_suggestions()
	return band

## **THE SIM'S LIST, IN THE SIM'S SHAPE** (`dict/population.rs`), ranked by `workers_without`.
func _craft_suggestions() -> Array:
	return [
		_suggestion("clubs", SUGGEST_CLUBS_COUNT, 4.0, 0.0, [
			_source(HudCraftingVocab.SOURCE_KIND_TAKE, "warrior", -1, -1, "", "", 4.0, 4.0, 0.0)]),
		_suggestion("spears", SUGGEST_SPEARS_COUNT, 3.0, 0.0, [
			_source(HudCraftingVocab.SOURCE_KIND_TAKE, "hunt", 0, 0, "red_deer", "", 2.0, 2.0, 0.0),
			_source(HudCraftingVocab.SOURCE_KIND_TAKE, "hunt", 0, 0, "aurochs", "", 1.0, 1.0, 0.0)]),
		_suggestion("sled", SUGGEST_SLED_COUNT, 2.0, SUGGEST_SLED_WORK, [
			_source(HudCraftingVocab.SOURCE_KIND_POOL, "builders", 0, 0, "", "", 1.5, 1.5, 1.2),
			_source(HudCraftingVocab.SOURCE_KIND_SITE, "extract", 12, 7, "", "wood", 0.5, 0.5, 0.4)]),
	]

func _suggestion(item_id: String, count: int, workers_without: float, work_per_turn: float,
		sources: Array) -> Dictionary:
	return {"item_id": item_id, "count": count, "workers_without": workers_without,
		"work_per_turn": work_per_turn, "sources": sources}

func _source(kind: String, job: String, x: int, y: int, fauna_id: String, material: String,
		missing: float, workers_without: float, work_per_turn: float) -> Dictionary:
	return {"kind": kind, "job": job, "target_x": maxi(x, 0), "target_y": maxi(y, 0),
		"fauna_id": fauna_id, "material": material, "missing_units": missing,
		"workers_without": workers_without, "work_per_turn": work_per_turn}

# ---- states 12-13: TWO TIERS, which is the only shape the readout can be judged on ---------------

## The per-world MATERIAL catalogue. A material is the generic thing and owns its craft, its axes IN
## DECLARED ORDER, and the tool that bounds it at the bench.
func _materials() -> Array:
	return [
		{"id": "fibre", "craft": "weaving", "axes": ["fine", "strong"],
			"hand_workable": true, "tool_item_id": "loom"},
		{"id": "hide", "craft": "tanning", "axes": ["tough", "supple"],
			"hand_workable": true, "tool_item_id": ""},
		{"id": "bone", "craft": "bone_working", "axes": ["dense", "long"],
			"hand_workable": true, "tool_item_id": "bone_awl"},
		# **A CRAFTED MATERIAL IS STILL A MATERIAL** — it heads a rail group and is banked in
		# `material_batches` exactly as a gathered one is, which is the fact the stock row's Owned cell
		# totals. TWO axes on purpose: the rail is where a pile's ratings are drawn, and a one-axis
		# material would let a rail row that dropped an axis pass.
		# The axis NAMES are the shipped `hurdles` ones (`recipes.json`) rather than short invented
		# ones: the wrap question is asked in pixels, and `stout` is narrow enough to answer it
		# wrongly for every real material.
		{"id": "cordage", "craft": "weaving", "axes": ["stoutness", "span"],
			"hand_workable": true, "tool_item_id": ""},
		# **WOOD AND STONE, BECAUSE A FLINT RECIPE IS MADE OF THEM.** The spear's knapped recipe is
		# published AVAILABLE, and a band holding no stone could not make it — so the store holds both,
		# and the offer's availability is one a server could send.
		{"id": "wood", "craft": "shaping", "axes": ["hard", "pliant"],
			"hand_workable": true, "tool_item_id": ""},
		{"id": "stone", "craft": "knapping", "axes": ["hard", "workable"],
			"hand_workable": true, "tool_item_id": ""},
	]

## The shared rating vocabulary, ascending — the panel reads only its two ENDS, to decide which chips
## read as a strength and which as a weakness.
func _characteristic_bands() -> Array:
	return [
		{"name": "poor", "from": 0.0},
		{"name": "fair", "from": 0.30},
		{"name": "good", "from": 0.55},
		{"name": "excellent", "from": 0.80},
	]

## The craft tracks, per faction. The display names are the SIM's spelling — "Bone-working", hyphenated
## and capitalized sim-side — because the client never maps a craft id to English.
func _craft_knowledge() -> Array:
	return [
		{"faction": 0, "craft_id": "weaving", "display_name": "Weaving", "known": true,
			"progress": WEAVING_PROGRESS, "completion_threshold": CRAFT_THRESHOLD},
		{"faction": 0, "craft_id": "tanning", "display_name": "Tanning", "known": false,
			"progress": TANNING_PROGRESS, "completion_threshold": CRAFT_THRESHOLD},
		{"faction": 0, "craft_id": "bone_working", "display_name": "Bone-working", "known": false,
			"progress": BONE_WORKING_PROGRESS, "completion_threshold": CRAFT_THRESHOLD},
	]

## The recipe book. One structure — `inputs → outputs` — whether the output is a kit item, a bench
## tool or a pile of stock.
func _recipes() -> Array:
	return [
		_kit_recipe("wayfinding", "Wayfinding gear", "weaving", [["fibre", 6.0, ""]]),
		# **TWO RECIPES FOR ONE ITEM** carry the item as their output and a `label` apiece — the
		# recipe's own short name among its siblings, `""` on a sole recipe.
		_kit_recipe(BASKETS_REED_RECIPE, "Baskets", "weaving", [["fibre", 20.0, "strong"]],
			"baskets", BASKETS_REED_LABEL),
		_kit_recipe(BASKETS_WITHY_RECIPE, "Baskets", "weaving", [["wood", 3.0, ""], ["fibre", 2.0, ""]],
			"baskets", BASKETS_WITHY_LABEL),
		_kit_recipe(SPEARS_BONE_RECIPE, "Spears", "bone_working",
			[["fibre", 12.0, ""], ["bone", 8.0, "dense"]], "spears", SPEARS_BONE_LABEL),
		_kit_recipe(SPEARS_FLINT_RECIPE, "Spears", "knapping",
			[["stone", 1.0, ""], ["wood", 2.0, ""], ["fibre", 1.0, ""]], "spears", SPEARS_FLINT_LABEL),
		_kit_recipe(CLUBS_STONE_RECIPE, "Clubs", "knapping", [["stone", 1.0, ""], ["wood", 2.0, ""]],
			"clubs", CLUBS_STONE_LABEL),
		# **THE ANIMAL WEB'S KIT ITEM IS THE CROOK** (`recipes.json`) — a long bone hafted with fibre,
		# so it reads bone's LENGTH where the spears above read its density. It stands where `hurdles`
		# used to: hurdles are a crafted MATERIAL now (`docs/plan_standing_upkeep.md` §4.9 item 12) and
		# their recipe declares no `grades`, so a kit-shaped fixture keyed on them staged a row the sim
		# cannot produce — a material output carries no tier, no grade and no durability.
		_kit_recipe("crook", "Crook", "bone_working",
			[["bone", 1.0, "long"], ["fibre", 2.0, ""]]),
		_kit_recipe("sled", "Sled", "tanning", [["hide", 18.0, "tough"], ["fibre", 10.0, ""]]),
		_kit_recipe(CLUBS_BONE_RECIPE, "Clubs", "bone_working", [["bone", 10.0, "dense"]], "clubs",
			CLUBS_BONE_LABEL),
		_kit_recipe("traps", "Traps", "weaving", [["fibre", 14.0, ""], ["hide", 6.0, ""]]),
		_tool_recipe("loom", "Loom", "tanning", [["hide", 14.0, ""]]),
		_tool_recipe("bone_awl", "Bone awl", "weaving", [["fibre", 12.0, ""], ["hide", 6.0, ""]]),
		{
			"id": "cordage", "display_name": "Cordage", "craft": "weaving",
			"group": HudCraftingVocab.GROUP_STOCK, "work": 3.0, "requires_knowledge": [],
			# TWO inputs, because the shipped stock recipe has two (`hurdles` = 4 wood · 0.5 hide) and a
			# one-input fixture cannot show whether the cost cell fits `a · b` PLUS the yield. `fibre`
			# stays first and keeps the `reads_axis` the row's role line reads; `hide` carries none,
			# and is a material the fixture already publishes and the band already banks, so no
			# other row in the chapter moves.
			"inputs": [
				{"material_id": "fibre", "amount": 12.0, "reads_axis": "strong"},
				{"material_id": "hide", "amount": 6.0, "reads_axis": ""},
			],
			"outputs": [{"equipment_id": "", "material_id": "cordage",
				"amount": STOCK_CORDAGE_YIELD}],
		},
	]

## A kit recipe. `item_id` is the equipment it makes — its own id unless it is one of several recipes
## for one item — and `label` its short name among those, `""` on a sole recipe.
func _kit_recipe(id: String, display_name: String, craft: String, inputs: Array,
		item_id: String = "", label: String = "") -> Dictionary:
	return _equipment_recipe(id, display_name, craft, HudCraftingVocab.GROUP_KIT, inputs, item_id,
		label)

func _tool_recipe(id: String, display_name: String, craft: String, inputs: Array) -> Dictionary:
	return _equipment_recipe(id, display_name, craft, HudCraftingVocab.GROUP_TOOL, inputs)

func _equipment_recipe(id: String, display_name: String, craft: String, group: String,
		inputs: Array, item_id: String = "", label: String = "") -> Dictionary:
	var rows: Array = []
	for input in inputs:
		rows.append({
			"material_id": String(input[0]), "amount": float(input[1]),
			"reads_axis": String(input[2]),
		})
	return {
		"id": id, "display_name": display_name, "craft": craft, "group": group,
		"work": 5.0, "requires_knowledge": [], "inputs": rows, "label": label,
		"outputs": [{"equipment_id": item_id if item_id != "" else id, "material_id": "",
			"amount": 1.0}],
	}

## The band the panel is composed for — the prototype's own, carrying every state the ledger has to
## tell apart at once.
func _crafting_band() -> Dictionary:
	var band := BandFx.with_band_id({
		"name": "Pinewold", "id": "Pinewold",
		"entity": CRAFTING_BAND_ENTITY,
		"faction": 0,
		"size": 30,
		"pos": [71, 18],
		"current_x": 71,
		"current_y": 18,
		"working_age": 16,
		"idle_workers": 6,
		"turns_of_food": 22.0,
		"morale": 0.8,
		"labor_assignments": [],
	})
	band["material_batches"] = _material_batches()
	band["bench"] = _bench()
	band["craft_offers"] = _craft_offers()
	band["equipment_batches"] = _equipment_batches()
	return band

## A band that has banked nothing and has nothing on its bench — the first turn of a world.
func _bare_band() -> Dictionary:
	var band := _crafting_band()
	band["material_batches"] = []
	band["bench"] = _idle_bench()
	band["equipment_batches"] = []
	band["craft_offers"] = []
	return band

## What the band holds, per rating. **The band rates the AXIS, not the material**: the second hide is
## excellent at being tough and poor at being supple, which is right for a sled and wrong for cordage.
func _material_batches() -> Array:
	return [
		_batch("fibre", 8.4, [["fine", 0.88, "excellent"], ["strong", 0.40, "fair"]]),
		_batch("fibre", 14.4, [["fine", 0.18, "poor"], ["strong", 0.62, "good"]]),
		_batch("hide", 14.2, [["tough", 0.45, "fair"], ["supple", 0.58, "good"]]),
		_batch("hide", 2.6, [["tough", 0.90, "excellent"], ["supple", 0.15, "poor"]]),
		_batch("bone", 3.1, [["dense", 0.82, "excellent"], ["long", 0.35, "fair"]]),
		# **THE CRAFTED PILE, AT TWO RATINGS.** Two batches rather than one because the rail draws a
		# pile rating by rating, and because the ledger's Owned cell SUMS them — a cell printing the
		# first amount it finds passes every one-batch claim. The amounts are FRACTIONAL and so is the
		# 9.3 they make: an Owned cell reading `×n` renders that as `×9`, which is the defect this
		# shape is chosen to expose.
		_batch("cordage", STOCK_CORDAGE_STOUT, [["stoutness", 0.62, "good"], ["span", 0.20, "poor"]]),
		_batch("cordage", STOCK_CORDAGE_SLACK, [["stoutness", 0.28, "poor"], ["span", 0.71, "good"]]),
		_batch("wood", 11.0, [["hard", 0.40, "fair"], ["pliant", 0.62, "good"]]),
		_batch("stone", 6.0, [["hard", 0.70, "good"], ["workable", 0.40, "fair"]]),
	]

func _batch(material_id: String, amount: float, readings: Array) -> Dictionary:
	var rows: Array = []
	for reading in readings:
		rows.append({"axis": String(reading[0]), "value": float(reading[1]),
			"band_name": String(reading[2])})
	return {"material_id": material_id, "amount": amount, "readings": rows, "variety_name": ""}

## **THE REFERENCE BENCH IS THREE ORDERS AT ONCE** (#873): baskets at HIGH priority with two items in flight
## and the two crafters at the loom, a Normal spears order a single crafter works by hand, and a sled order
## the sim could not staff (`No spare hands this turn`, neutral). Every figure is the SIM's, published per
## order — rate, crew, cap, priority — so nothing here is something the panel could re-derive. The pile
## the baskets set aside rides beside the bench's own `set_aside` sum.
func _bench() -> Dictionary:
	return {
		"workers": BENCH_CREW + BENCH_SPEARS_CREW,
		"orders": [_basket_order(), _spears_order(), _sled_order()],
		"set_aside": _drawn_inputs(), "auto": false, "auto_skipped": [], "lent_to_hunt": 0,
		"kit_orders": [],
	}

## One `BenchState.orders` row, in the decoder's own shape — an UNSTAFFED, normal-priority order unless the
## caller's `extra` says otherwise.
func _order(recipe_id: String, count: int, made: int, progress: float, drawn: bool,
		blocked_reason: String = "", blocked_severity: String = "", extra: Dictionary = {}) -> Dictionary:
	var row := {"recipe_id": recipe_id, "count": count, "made": made, "progress": progress, "drawn": drawn,
		"blocked_reason": blocked_reason, "blocked_reasons": [blocked_reason] if blocked_reason != "" else [],
		"blocked_severity": blocked_severity,
		"short_to_finish": [], "auto": false, "kit_order": 0, "priority": "normal",
		"crew_at_tool": 0, "crew_by_hand": 0, "crew_cap": 0, "crew_per_item": 1,
		"items_in_flight": 1 if drawn else 0, "display_name": "", "teaches": "", "work": BENCH_WORK,
		"rate_per_turn": 0.0, "output_grade": "", "bench_tool": "", "drawn_inputs": [],
		"lent_to_hunt": 0}
	for key in extra:
		row[key] = extra[key]
	return row

## Baskets: HIGH priority, 4 asked for and 1 made, two items in flight (12 work between them, 3.0 banked),
## both crafters at the loom with room for none more. `4.0` a turn is the sim's rate through the tool.
func _basket_order() -> Dictionary:
	return _order(BASKETS_REED_RECIPE, BENCH_ORDER_COUNT, BENCH_ORDER_MADE, BENCH_PROGRESS, true, "", "", {
		"priority": "high", "crew_at_tool": BENCH_CREW, "crew_cap": BENCH_CREW, "crew_per_item": 1,
		"items_in_flight": BENCH_ITEMS_IN_FLIGHT, "display_name": BENCH_TWO_RECIPE_NAME,
		"teaches": "weaving", "rate_per_turn": BENCH_RATE, "output_grade": "good",
		"bench_tool": BENCH_TOOL, "drawn_inputs": _drawn_inputs()})

## Spears: NORMAL, one crafter by hand, one more seat the sim could have filled (cap 2).
func _spears_order() -> Dictionary:
	return _order(SPEARS_FLINT_RECIPE, QUEUE_PAUSED_COUNT, 0, SPEARS_PROGRESS, true, "", "", {
		"crew_by_hand": BENCH_SPEARS_CREW, "crew_cap": SPEARS_CREW_CAP, "crew_per_item": 1,
		"display_name": QUEUE_PAUSED_NAME, "rate_per_turn": SPEARS_RATE, "output_grade": "fair",
		"drawn_inputs": [{"material_id": "wood", "amount": SPEARS_DRAWN_WOOD}]})

## Sled: nobody left to staff it — the sim's neutral prompt, not a fault.
func _sled_order() -> Dictionary:
	return _order(SLED_HIDE_RECIPE, QUEUE_WAITING_COUNT, 0, 0.0, false, SPARE_HANDS_REASON,
		HudCraftingVocab.SEVERITY_NEUTRAL, {"display_name": QUEUE_WAITING_NAME, "crew_cap": 1})

## The pile already set aside, in the recipe's own input order.
func _drawn_inputs() -> Array:
	return [
		{"material_id": "fibre", "amount": BENCH_DRAWN_FIBRE},
		{"material_id": "hide", "amount": BENCH_DRAWN_HIDE},
	]

func _idle_bench() -> Dictionary:
	return {"workers": 0, "orders": [], "set_aside": [], "auto": false, "auto_skipped": [],
		"lent_to_hunt": 0, "kit_orders": []}

## **ONE ROW PER RECIPE, ALWAYS**, each carrying the reason and the severity the SIM resolved. Every
## string here is one the sim's own vocabulary produces (`.claude/rules/core_sim/crafting.md`).
func _craft_offers() -> Array:
	return [
		_offer("wayfinding", "Wayfinding gear", HudCraftingVocab.GROUP_KIT, "wayfinding", true,
			"Scouts see 1 tile, not 2", HudCraftingVocab.SEVERITY_DANGER),
		# **BASKETS ARE THE SUBSTITUTE CASE** — two recipes, ONE tier — so both publish
		# `owned_at_tier` -1 and the popup has no Owned column. The reed recipe is the running job and
		# the suggested one: the sim suggests the recipe last started while it can still be made.
		_offer(BASKETS_REED_RECIPE, "Baskets", HudCraftingVocab.GROUP_KIT, "baskets", true,
			"Reed, no loom → fair", HudCraftingVocab.SEVERITY_NEUTRAL, [], true,
			{"recipe_label": BASKETS_REED_LABEL, "output_grade": "fair", "makes": "6.8 carry",
				"lasts": "2500 gathered"}),
		_offer(BASKETS_WITHY_RECIPE, "Baskets", HudCraftingVocab.GROUP_KIT, "baskets", true,
			"Withy → good", HudCraftingVocab.SEVERITY_NEUTRAL, [], false,
			{"recipe_label": BASKETS_WITHY_LABEL, "output_grade": "good", "makes": "8.0 carry",
				"lasts": "2500 gathered", "suggested": false}),
		# **SPEARS ARE THE TIER-DISTINCT CASE** — bone makes `plain`, knapping makes `flint` — so each
		# recipe states a count of its own. The bone recipe is SHORT and the flint one can be made, so
		# the sim suggests flint.
		_offer(SPEARS_BONE_RECIPE, "Spears", HudCraftingVocab.GROUP_KIT, "spears", false,
			"Short 4.9 bone", HudCraftingVocab.SEVERITY_DANGER,
			[{"material_id": "bone", "required": 8.0, "held": 3.1, "short": 4.9}], false,
			{"recipe_label": SPEARS_BONE_LABEL, "makes": SPEARS_BONE_MAKES,
				"lasts": SPEARS_BONE_LASTS, "suggested": false, "owned_at_tier": SPEARS_PLAIN_OWNED}),
		_offer(SPEARS_FLINT_RECIPE, "Spears", HudCraftingVocab.GROUP_KIT, "spears", true,
			"Flint → good", HudCraftingVocab.SEVERITY_NEUTRAL, [], false,
			{"recipe_label": SPEARS_FLINT_LABEL, "output_grade": "good", "makes": SPEARS_FLINT_MAKES,
				"lasts": SPEARS_FLINT_LASTS, "owned_at_tier": 0}),
		_offer("crook", "Crook", HudCraftingVocab.GROUP_KIT, "crook", true,
			"Long bone → good", HudCraftingVocab.SEVERITY_NEUTRAL),
		_offer("sled", "Sled", HudCraftingVocab.GROUP_KIT, "sled", true,
			"Mammoth hide → excellent", HudCraftingVocab.SEVERITY_NEUTRAL),
		_offer("clubs", "Clubs", HudCraftingVocab.GROUP_KIT, "clubs", false,
			"Short 6.9 bone", HudCraftingVocab.SEVERITY_DANGER,
			[{"material_id": "bone", "required": 10.0, "held": 3.1, "short": 6.9}]),
		_offer("traps", "Traps", HudCraftingVocab.GROUP_KIT, "traps", true,
			"Not needed yet", HudCraftingVocab.SEVERITY_NEUTRAL),
		_offer("loom", "Loom", HudCraftingVocab.GROUP_TOOL, "loom", true,
			"Unlocks excellent fibre work", HudCraftingVocab.SEVERITY_GOOD),
		_offer("bone_awl", "Bone awl", HudCraftingVocab.GROUP_TOOL, "bone_awl", true,
			"Bone costs −25%", HudCraftingVocab.SEVERITY_NEUTRAL),
		# **THE ONE MATERIAL-ONLY ROW, AND ITS REFUSAL CARRIES NO `→ grade` TAIL.** It read
		# `Reed .70 → strong`, which is a payload no sim can resolve: `RecipeDef::grade_for` returns
		# `None` for a recipe whose outputs are all materials, so `outputGrade` is `""` and
		# `invitation` appends nothing. The `baskets` row above stages the SAME left-hand clause WITH
		# its tail (`Reed, no loom → fair`), which is what makes the pair a claim rather than a
		# panel that lost grade words everywhere — the band owns no loom, so both read `no loom`.
		_offer("cordage", "Cordage", HudCraftingVocab.GROUP_STOCK, "", true,
			"Reed, no loom", HudCraftingVocab.SEVERITY_NEUTRAL),
	]

## **ONE OFFER PER RECIPE, IN THE WIRE'S OWN SHAPE.** The defaults are a SOLE recipe's: suggested (the
## only one in its row), no label, nothing it `makes` or `lasts` worth stating, `owned_at_tier` -1.
## `recipe` overrides any of those for a recipe that is one of several — the label, the headline
## stats and the count at its own tier.
func _offer(recipe_id: String, display_name: String, group: String, output_item_id: String,
		available: bool, reason: String, severity: String, shortfalls: Array = [],
		on_bench: bool = false, recipe: Dictionary = {}) -> Dictionary:
	var offer := {
		"recipe_id": recipe_id, "display_name": display_name, "group": group,
		"output_item_id": output_item_id, "available": available, "queueable": true, "reason": reason,
		"severity": severity, "shortfalls": shortfalls, "output_grade": "", "on_bench": on_bench,
		"recipe_label": "", "makes": "", "lasts": "", "suggested": true,
		"owned_at_tier": HudCraftingVocab.OWNED_AT_TIER_UNATTRIBUTED,
	}
	offer.merge(recipe, true)
	return offer

## What the band OWNS, and how much life is in it. **`count == 0` means it owns none**, and `life` is
## what tells a worn-out item from one that was never made.
func _equipment_batches() -> Array:
	return [
		_batch_row("wayfinding", "", "", 0, 0.0, "Worn out", HudCraftingVocab.LIFE_SEVERITY_DANGER),
		_batch_row("baskets", TIER_PLAIN, "good", 4, 8.0, "~1 turn left",
			HudCraftingVocab.LIFE_SEVERITY_DANGER),
		_batch_row("spears", TIER_PLAIN, "good", SPEARS_PLAIN_OWNED, 34.0, "~15 turns left",
			HudCraftingVocab.LIFE_SEVERITY_WARN),
		_batch_row("crook", TIER_PLAIN, "good", 2, 62.0, "~28 turns left",
			HudCraftingVocab.LIFE_SEVERITY_HEALTHY),
		_batch_row("sled", TIER_PLAIN, "fair", 1, 71.0, "~42 turns left",
			HudCraftingVocab.LIFE_SEVERITY_HEALTHY),
		_batch_row("clubs", TIER_PLAIN, "excellent", 5, 96.0, "48 raids left",
			HudCraftingVocab.LIFE_SEVERITY_HEALTHY),
		_batch_row("traps", TIER_PLAIN, "good", 8, 100.0, "Untouched",
			HudCraftingVocab.LIFE_SEVERITY_HEALTHY),
		_batch_row("loom", "", "", 0, 0.0, "Never made", HudCraftingVocab.LIFE_SEVERITY_WARN),
		_batch_row("bone_awl", TIER_PLAIN, "poor", 1, 47.0, "~19 turns left",
			HudCraftingVocab.LIFE_SEVERITY_WARN),
	]

# ---- the SECOND-TIER fixture --------------------------------------------------------------------

## **A BAND THAT CAN KNAP FLINT AND IS STILL CARRYING PLAIN CLUBS.** The one shape in which the
## suggested recipe and the cell disagree — the band holds four plain clubs while the row would make
## flint — and the popup's per-recipe `owned_at_tier` counts are what say so. Everything in it is what
## the sim would have resolved: the tier words its own, the grades the shared `characteristic_bands`
## words. **Both spear recipes can be made here**, which is what lets the picker
## choose the NON-suggested one — the only way Start's claim can be a claim about the choice.
func _two_tier_band() -> Dictionary:
	var band := _crafting_band()
	band["craft_offers"] = _two_tier_offers()
	band["equipment_batches"] = _two_tier_equipment_batches()
	return band

## Spears and clubs carry a bone and a knapped recipe each, the knapped one suggested; traps and the
## loom are single-recipe rows, the loom under `Bench tools`, which is what makes the fold claim a
## statement about ONE group rather than about the table.
func _two_tier_offers() -> Array:
	return [
		_offer(SPEARS_BONE_RECIPE, "Spears", HudCraftingVocab.GROUP_KIT, "spears", true,
			"Bone + bone awl → good", HudCraftingVocab.SEVERITY_NEUTRAL, [], false,
			{"recipe_label": SPEARS_BONE_LABEL, "output_grade": "good", "makes": SPEARS_BONE_MAKES,
				"lasts": SPEARS_BONE_LASTS, "suggested": false, "owned_at_tier": 0}),
		_offer(SPEARS_FLINT_RECIPE, "Spears", HudCraftingVocab.GROUP_KIT, "spears", true,
			"Flint → good", HudCraftingVocab.SEVERITY_NEUTRAL, [], false,
			{"recipe_label": SPEARS_FLINT_LABEL, "output_grade": "good", "makes": SPEARS_FLINT_MAKES,
				"lasts": SPEARS_FLINT_LASTS,
				"owned_at_tier": TWO_TIER_SPEARS_GOOD_A + TWO_TIER_SPEARS_GOOD_B + TWO_TIER_SPEARS_EXCELLENT}),
		_offer(CLUBS_BONE_RECIPE, "Clubs", HudCraftingVocab.GROUP_KIT, "clubs", true,
			"Bone → good", HudCraftingVocab.SEVERITY_NEUTRAL, [], false,
			{"recipe_label": CLUBS_BONE_LABEL, "output_grade": "good", "makes": "6.0 attack",
				"lasts": "50 blows", "suggested": false, "owned_at_tier": TWO_TIER_CLUBS_POOR}),
		_offer(CLUBS_STONE_RECIPE, "Clubs", HudCraftingVocab.GROUP_KIT, "clubs", true,
			"Stone → good", HudCraftingVocab.SEVERITY_NEUTRAL, [], false,
			{"recipe_label": CLUBS_STONE_LABEL, "output_grade": "good", "makes": "9.0 attack",
				"lasts": "35 blows", "owned_at_tier": 0}),
		_offer("traps", "Traps", HudCraftingVocab.GROUP_KIT, "traps", true,
			"Reed → fair", HudCraftingVocab.SEVERITY_NEUTRAL),
		_offer("loom", "Loom", HudCraftingVocab.GROUP_TOOL, "loom", true,
			"Unlocks excellent fibre work", HudCraftingVocab.SEVERITY_GOOD),
	]

## **THE SPEARS ARE THREE FLINT BATCHES AND TWO LINES.** Two of them are `good` at different wear and
## merge into one `×5`; the third is `excellent` and gets its own. The clubs are one batch at the OLDER
## `plain` tier,
## so the band carries two tiers at once. Every owned batch states its `tier_id`, so the negative that no
## tier word reaches a cell is asked over data that could leak one.
func _two_tier_equipment_batches() -> Array:
	return [
		_batch_row("spears", TIER_FLINT, "good", TWO_TIER_SPEARS_GOOD_A, 71.0, "~42 turns left",
			HudCraftingVocab.LIFE_SEVERITY_HEALTHY),
		_batch_row("spears", TIER_FLINT, "good", TWO_TIER_SPEARS_GOOD_B, 34.0, "~15 turns left",
			HudCraftingVocab.LIFE_SEVERITY_WARN),
		_batch_row("spears", TIER_FLINT, "excellent", TWO_TIER_SPEARS_EXCELLENT, 96.0,
			"48 raids left", HudCraftingVocab.LIFE_SEVERITY_HEALTHY),
		_batch_row("clubs", TIER_PLAIN, "poor", TWO_TIER_CLUBS_POOR, 47.0, "~19 turns left",
			HudCraftingVocab.LIFE_SEVERITY_WARN),
		_batch_row("traps", "", "", 0, 0.0, "Never made", HudCraftingVocab.LIFE_SEVERITY_WARN),
		_batch_row("loom", "", "", 0, 0.0, "Never made", HudCraftingVocab.LIFE_SEVERITY_WARN),
	]

func _batch_row(item_id: String, tier_id: String, grade: String, count: int, remaining: float,
		life: String, life_severity: String) -> Dictionary:
	return {
		"item_id": item_id, "tier_id": tier_id, "grade": grade, "count": count,
		"remaining": remaining, "quanta_left": remaining, "quantum_noun": "uses",
		"life": life, "life_severity": life_severity,
	}

# ---- bench tools: what a tool buys, and why one is suggested ------------------------------------

const KIT_STALKING := "big_game"

const KIT_HARVESTING := "gathering"

const KIT_TILLAGE := "tillage"

const KIT_WAYFINDING := "wayfinding"

const KIT_RANGING := "ranging"

const KIT_HUNTERS := 6

const KIT_HARVESTERS := 5

const KIT_TILLERS := 4

const KIT_SCOUTS := 2

const KIT_SPEARS_HAVE := 4

const KIT_SLED_HAVE := 1

const KIT_SLED_QUEUED := 1

const KIT_BASKETS_HAVE := 4

const KIT_BASKETS_QUEUED := 1

const KIT_HOES_HAVE := 5

const SLED_HIDE_RECIPE := "sled"

const SLED_FRAMED_RECIPE := "sled_framed"

const SLED_HIDE_LABEL := "Hide"

const SLED_FRAMED_LABEL := "Framed"

## The kit order on the queue frames: an earlier part already finished and made one item; the spears
## part has made one of two and the sled part none of four.
const KIT_ORDER_ID := 1

const KIT_ORDER_DONE := 1

const KIT_ORDER_KITS := 3
## Whole kits finished on that order: the server publishes the LOWEST made across the parts, and the sled
## part has made none.
const KIT_ORDER_KITS_MADE := 0

const KIT_ORDER_SPEARS_COUNT := 3

const KIT_ORDER_SPEARS_MADE := 1

const KIT_ORDER_SLED_COUNT := 3

const KIT_ORDER_SLED_REASON := "Short 3.0 hide"

## The part indices on the first queue frame (the basket is the worked order, index 0).
const KIT_PART_SPEARS_INDEX := 1

## The shared recipe book plus the framed sled, so a kit item can offer two recipes.
func _kit_recipe_book() -> Array:
	var book := _recipes()
	book.append(_kit_recipe(SLED_FRAMED_RECIPE, "Sled", "tanning",
		[["hide", 1.0, ""], ["wood", 1.5, ""], ["fibre", 2.0, ""]], "sled", SLED_FRAMED_LABEL))
	return book

## The reference band with the whole-kit wire on it: `kit_needs` (the efficiency-applied per-pass inputs,
## which are NOT the recipe book's own numbers) and `materials_free` — what the queue's claims leave.
func _kit_band() -> Dictionary:
	var band := _crafting_band()
	var offers: Array = []
	for offer in band["craft_offers"]:
		if String((offer as Dictionary).get("recipe_id", "")) != SLED_HIDE_RECIPE:
			offers.append(offer)
	offers.append(_offer(SLED_HIDE_RECIPE, "Sled", HudCraftingVocab.GROUP_KIT, "sled", true,
		"Mammoth hide → excellent", HudCraftingVocab.SEVERITY_NEUTRAL, [], false,
		{"recipe_label": SLED_HIDE_LABEL}))
	offers.append(_offer(SLED_FRAMED_RECIPE, "Sled", HudCraftingVocab.GROUP_KIT, "sled", true,
		"Framed → good", HudCraftingVocab.SEVERITY_NEUTRAL, [], false,
		{"recipe_label": SLED_FRAMED_LABEL, "suggested": false}))
	band["craft_offers"] = offers
	band["kit_needs"] = _kit_needs()
	band["materials_free"] = [
		{"material_id": "fibre", "amount": 20.8}, {"material_id": "hide", "amount": 3.8},
		{"material_id": "bone", "amount": 3.1}, {"material_id": "wood", "amount": 14.0},
		{"material_id": "stone", "amount": 6.0}]
	return band

func _kit_needs() -> Array:
	return [
		_need(KIT_STALKING, "Stalking kit", ["hunt"], KIT_HUNTERS, [
			_need_item("spears", 1, KIT_SPEARS_HAVE, 0, KIT_HUNTERS, KIT_HUNTERS - KIT_SPEARS_HAVE, [
				_need_recipe(SPEARS_BONE_RECIPE, 1.0, [["bone", 0.1], ["fibre", 1.0], ["hide", 0.2]]),
				_need_recipe(SPEARS_FLINT_RECIPE, 1.0, [["stone", 0.1], ["wood", 0.5], ["fibre", 1.0]])]),
			_need_item("sled", 1, KIT_SLED_HAVE, KIT_SLED_QUEUED, KIT_HUNTERS, KIT_HUNTERS - KIT_SLED_HAVE, [
				_need_recipe(SLED_HIDE_RECIPE, 1.0, [["hide", 2.0], ["fibre", 2.0]]),
				_need_recipe(SLED_FRAMED_RECIPE, 1.0, [["hide", 1.0], ["wood", 1.5], ["fibre", 2.0]])])]),
		_need(KIT_HARVESTING, "Harvesting kit", ["forage"], KIT_HARVESTERS, [
			_need_item("baskets", 1, KIT_BASKETS_HAVE, KIT_BASKETS_QUEUED, KIT_HARVESTERS, KIT_HARVESTERS - KIT_BASKETS_HAVE, [
				_need_recipe(BASKETS_REED_RECIPE, 1.0, [["fibre", 2.0], ["hide", 0.2]]),
				_need_recipe(BASKETS_WITHY_RECIPE, 1.0, [["wood", 1.0], ["fibre", 2.0]])])]),
		_need(KIT_TILLAGE, "Tillage kit", ["agriculture"], KIT_TILLERS, [
			_need_item("clubs", 1, KIT_HOES_HAVE, 0, KIT_TILLERS, 0, [
				_need_recipe("clubs", 1.0, [["bone", 0.3], ["hide", 0.2]])])]),
		_need(KIT_WAYFINDING, "Wayfinding kit", ["scout"], KIT_SCOUTS, [
			_need_item("wayfinding", 1, 0, 0, 0, 0, [
				_need_recipe("wayfinding", 1.0, [["bone", 0.1], ["hide", 0.2], ["fibre", 1.0]])])]),
		_need(KIT_RANGING, "Ranging kit", ["expedition"], 0, [
			_need_item("spears", 1, KIT_SPEARS_HAVE, 0, 0, 0, [
				_need_recipe(SPEARS_FLINT_RECIPE, 1.0, [["stone", 0.1], ["wood", 0.5], ["fibre", 1.0]])]),
			_need_item("baskets", 1, KIT_BASKETS_HAVE, KIT_BASKETS_QUEUED, 0, 0, [
				_need_recipe(BASKETS_REED_RECIPE, 1.0, [["fibre", 2.0], ["hide", 0.2]])])]),
	]

func _need(kit_id: String, display_name: String, jobs: Array, people: int, items: Array) -> Dictionary:
	return {"kit_id": kit_id, "display_name": display_name, "jobs": jobs, "people": people, "items": items}

## `claimed` / `short` are the sim's: units claimed by rows, pools, sites and queued builds on the kit,
## and the whole units missing on those claims before the bench's queue is netted off.
func _need_item(item_id: String, workers_per_unit: int, have: int, queued: int, claimed: float,
		short: int, recipes: Array, finished: int = 0) -> Dictionary:
	return {"item_id": item_id, "workers_per_unit": workers_per_unit, "have": have, "queued": queued,
		"finished": finished, "claimed": claimed, "short": short, "recipes": recipes}

func _need_recipe(recipe_id: String, output_per_pass: float, inputs: Array) -> Dictionary:
	var rows: Array = []
	for input in inputs:
		rows.append({"material_id": String(input[0]), "amount": float(input[1])})
	return {"recipe_id": recipe_id, "output_per_pass": output_per_pass, "inputs": rows}

## A kit part: an ordinary order tagged with the kit order it belongs to.
func _kit_part(recipe_id: String, count: int, made: int, progress: float, drawn: bool,
		blocked_reason: String = "") -> Dictionary:
	var part := _order(recipe_id, count, made, progress, drawn, blocked_reason,
		HudCraftingVocab.SEVERITY_DANGER if blocked_reason != "" else "")
	part["kit_order"] = KIT_ORDER_ID
	return part

## The queue frames' band. Not worked on the kit (`worked_on_kit` false): the basket is the head and the
## kit's two parts sit behind it with a plain order after them. Worked on the kit: the spears part is the
## head, so it is the order the well describes.
func _kit_queue_band(worked_on_kit: bool) -> Dictionary:
	var band := _kit_band()
	var bench: Dictionary = _bench()
	var basket := _order(BASKETS_REED_RECIPE, BENCH_ORDER_COUNT, BENCH_ORDER_MADE, BENCH_PROGRESS, true)
	var plain_tail := _order("traps", 1, 0, 0.0, false)
	if worked_on_kit:
		var staffed_part := _kit_part(SPEARS_FLINT_RECIPE, KIT_ORDER_SPEARS_COUNT, KIT_ORDER_SPEARS_MADE,
			BENCH_PROGRESS, true)
		staffed_part["crew_by_hand"] = 1
		bench["orders"] = [
			staffed_part,
			_kit_part(SLED_FRAMED_RECIPE, KIT_ORDER_SLED_COUNT, 0, 0.0, false),
			basket]
	else:
		bench["orders"] = [
			basket,
			_kit_part(SPEARS_FLINT_RECIPE, KIT_ORDER_SPEARS_COUNT, KIT_ORDER_SPEARS_MADE, 0.0, false),
			_kit_part(SLED_FRAMED_RECIPE, KIT_ORDER_SLED_COUNT, 0, 0.0, false, KIT_ORDER_SLED_REASON),
			plain_tail]
	bench["kit_orders"] = [{"id": KIT_ORDER_ID, "kit_id": KIT_STALKING, "kits": KIT_ORDER_KITS,
		"done": KIT_ORDER_DONE, "kits_made": KIT_ORDER_KITS_MADE}]
	band["bench"] = bench
	return band

# ---- finders -----------------------------------------------------------------------------------
