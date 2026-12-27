class_name ProductionStates
extends RefCounted

## **WHAT A BENCH ORDER IS DOING, read off the severity, the rate and the shortage forecast the sim publishes.**
## All-`static`, stateless.
##
## `core_sim/src/snapshot/crafting.rs::order_block_reasons` resolves every queued order to one of:
##
## | `blockedSeverity` | `blockedReason` (sim wording, never matched) | state here |
## |---|---|---|
## | `""` | `""`, with a `ratePerTurn` above 0 | `WORKING` |
## | `""` | `""`, with no rate — nobody is putting work in (its crafters lent to a hunt, say) | `QUEUED` |
## | `"neutral"` | *No spare hands this turn* / *Every hand is needed first: …* — workable, crewless | `SHORT_HANDS` |
## | `"danger"` | *Short n material* · *No <tool>* · *<material> cannot be worked* · *Needs <craft>* · *Recipe 'x' is not in the book* | `SHORT_INPUT` |
##
## **THE SEVERITY, THEN THE RATE, SEPARATE THE FOUR**, so the reason text is never read — it is a resolved
## string this client may render and must not parse. What the `danger` row folds together is
## everything that stops an order that is not a hands problem: a missing material, a missing bench
## tool, an unlearned craft and a recipe the book lacks. The last two cannot be queued from the
## client, so in play `danger` is a material or a tool.
##
## **AN ORDER NOBODY IS WORKING SHOWS THE WORST OF WHAT HOLDS IT BACK.** The sim calls an order short only when it cannot
## draw even one more pass; one with stock for its next item but not for the rest arrives as a hands problem (or none) with
## `short_to_finish` rows beside it. Not being worked and short of a material is `SHORT_INPUT` (`state_of_order`).
## `block_of_order` is the severity and the rate alone, for a caller that asks whether the order can go on.

const WORKING := &"working"
const QUEUED := &"queued"
const SHORT_INPUT := &"short_input"
const SHORT_HANDS := &"short_hands"
## A bench with nothing queued. Not an order state: no order is idle, a bench is.
const IDLE := &"idle"

## The four order states in the order an outline is struck and a legend lists them.
const ORDER_STATES: Array[StringName] = [WORKING, QUEUED, SHORT_INPUT, SHORT_HANDS]

## Which state one published order shows as.
static func state_of_order(order: Dictionary) -> StringName:
	var block := block_of_order(order)
	if block != WORKING and is_short_to_finish(order):
		return SHORT_INPUT
	return block

## Whether the stock left for the order runs out before it is finished.
static func is_short_to_finish(order: Dictionary) -> bool:
	var rows: Variant = order.get(HudCraftingVocab.ORDER_SHORT_TO_FINISH_KEY, [])
	return rows is Array and not (rows as Array).is_empty()

## What stops the order now, the forecast left out.
static func block_of_order(order: Dictionary) -> StringName:
	match String(order.get(HudCraftingVocab.ORDER_BLOCKED_SEVERITY_KEY, "")):
		HudCraftingVocab.SEVERITY_DANGER:
			return SHORT_INPUT
		HudCraftingVocab.SEVERITY_NEUTRAL:
			return SHORT_HANDS
	return WORKING if float(order.get(HudCraftingVocab.ORDER_RATE_PER_TURN_KEY, 0.0)) > 0.0 else QUEUED

## The band's bench orders, `[]` for a band with no bench (a party).
static func orders_of(band: Dictionary) -> Array:
	var bench: Variant = band.get(HudCraftingVocab.BAND_BENCH_KEY, {})
	if not (bench is Dictionary):
		return []
	var orders: Variant = (bench as Dictionary).get(HudCraftingVocab.BENCH_ORDERS_KEY, [])
	return orders if orders is Array else []

## `{working, queued, short_input, short_hands}` — how many of the band's orders are in each state.
static func counts_of_band(band: Dictionary) -> Dictionary:
	var counts: Dictionary = {}
	for state in ORDER_STATES:
		counts[state] = 0
	for order in orders_of(band):
		if order is Dictionary:
			var state := state_of_order(order)
			counts[state] = int(counts[state]) + 1
	return counts

## The one state a set of orders reads as when a single word is wanted: an input shortage outranks a
## hands shortage, which outranks working, which outranks queued. `IDLE` for none.
static func worst_of(orders: Array) -> StringName:
	var worst := IDLE
	for order in orders:
		if not (order is Dictionary):
			continue
		var state := state_of_order(order)
		if state == SHORT_INPUT:
			return SHORT_INPUT
		if state == SHORT_HANDS:
			worst = SHORT_HANDS
		elif state == WORKING and (worst == IDLE or worst == QUEUED):
			worst = WORKING
		elif worst == IDLE:
			worst = QUEUED
	return worst

## **THE ONE COLOUR PER STATE** — the map's outline, the legend's swatch and a bench row's dot all read
## it, so the three can never drift into two reds. Good news green, the shortage red, the prompt amber
## the HUD already spends on exactly those meanings; a queued order wears the quiet ink, a bench with nothing
## queued the faint one.
static func color_of(state: StringName) -> Color:
	match state:
		WORKING:
			return HudStyle.HEALTHY
		SHORT_INPUT:
			return HudStyle.DANGER
		SHORT_HANDS:
			return HudStyle.WARN
		QUEUED:
			return HudStyle.INK_DIM
	return HudStyle.INK_FAINT

## The player's word for a state — the legend row and a dot's tooltip.
static func label_of(state: StringName) -> String:
	match state:
		WORKING:
			return HudProductionVocab.STATE_WORKING
		QUEUED:
			return HudProductionVocab.STATE_QUEUED
		SHORT_INPUT:
			return HudProductionVocab.STATE_SHORT_INPUT
		SHORT_HANDS:
			return HudProductionVocab.STATE_SHORT_HANDS
		IDLE:
			return HudProductionVocab.STATE_IDLE
	return HudProductionVocab.STATE_IDLE_FOR_GOOD
