extends RefCounted

## MATERIALS & CRAFTING — the material rail, the bench and the kit ledger
## (`docs/plan_crafting_and_materials.md` §7).
##
## One chapter of the `ui_preview` state walk, run in the order `ui_preview.gd`'s `CHAPTERS`
## lists it. **The order is load-bearing** — states render into one long-lived `HudLayer`, so a
## chapter moved is a set of frames changed. See `.claude/rules/client/test-harnesses.md`.
##
## **THE FIXTURE IS THE PROTOTYPE'S OWN BAND**, and every string it carries is one the SIM would have
## resolved: the refusals, the life wordings, the grades and the craft names. That is the whole
## discipline this panel is built on — the client renders them verbatim — so a fixture that composed
## any of them here would be testing the harness's spelling rather than the panel's.
##
## It ends by CLOSING the panel and handing the reference band back, so a chapter appended after it
## starts where every other one does.

## The checkpoints this chapter owes the walk — assertions made plus frames saved, as a FLOOR.
## See `ui_preview.gd`'s `CHAPTER_EXPECTED_CHECKPOINTS` for what it catches and why it lives here.
const EXPECTED_CHECKPOINTS := 295

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")

## `Main`'s reservation rules, borrowed rather than restated — see `_push_band_dock`. `Main` itself is
## never instanced here; only its `static` predicate is asked.
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

## The `ui_preview` harness node: the HUD under test, plus `_settle` / `_save` / `_assert_hud`.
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

## The ledger's three section heads, as the panel names them and keys their fold state.
const HEAD_KIT := "Gear"
const HEAD_TOOLS := "Bench tools"
const HEAD_MATERIALS := "Materials"

## Two stock recipes making ONE material, for the one-row-per-thing-made pair. The sim requires a
## label on sibling recipes, so both carry one.
const HURDLES_NAME := "Hurdles"
const HURDLES_MATERIAL := "hurdles"
const HURDLES_WOOD_RECIPE := "hurdles_wood"
const HURDLES_WOOD_LABEL := "Wood"
const HURDLES_WITHY_RECIPE := "hurdles_withy"
const HURDLES_WITHY_LABEL := "Withy"
## **THE TIER WORDS THAT MAY NOT REACH AN OWNED CELL AT ALL.** The popup and the picker name tiers by
## design, so this claim is scoped to the CELLS; the fixtures publish a `tier_id` on every batch they
## own, which is what stops the negative being vacuous.
const TIER_WORDS: Array[String] = [TIER_PLAIN, TIER_FLINT]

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
## The second Traps recipe the shrug-with-a-link state adds — offer-only, never suggested, so the row
## still describes the reference `traps` recipe and only its item cell changes shape.
const TRAPS_SINEW_RECIPE := "traps_sinew"
const TRAPS_SINEW_LABEL := "Sinew"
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
## …and what a client composing the recipe label onto the bench title itself would print instead.
const BENCH_COMPOSED_NAME := "Baskets · Reed"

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
const AUTO_WAIT_REASON := "Spears: Short 0.4 bone"
const EVERY_HAND_REASON := "Every hand is needed first: 4 holding rows, 2 scouting"
const SPARE_HANDS_REASON := "No spare hands this turn"

## The workforce of the bench-bound band: all but one worker is at the bench, which is the only shape
## in which "idle" and "how many could be at the bench" produce a visibly different stepper.
const BENCH_BOUND_WORKING_AGE := 3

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

## **THE PROGRESS LINE, SPELLED OUT RATHER THAN RECOMPOSED** through the vocab formats the panel
## builds it with — an expectation borrowed from the code under test can only agree with itself. It
## is the running fixture's own reading: 1.0 of the 6 work a pass costs, what a turn adds and the
## turns that implies, and the grade the pile in flight fixed. What the order has already delivered
## is NOT on it — that is the head queue row's `made/count`, the one home that fact has.
const BENCH_PROGRESS_LINE := "1.0 of 6 work · +4.0/turn · done in 2 turns · this pile → good"

## **THE SAME BENCH WITH THE ESTIMATE WITHHELD**, which is what a stopped bench reads: the progress
## and the grade, and nothing about turns. Spelled out for the same reason as the line
## above, and it is what makes "shows neither" a claim about the WHOLE line rather than about two
## needles that could each be missing for their own reason.
const BENCH_STOPPED_PROGRESS_LINE := "1.0 of 6 work · this pile → good"

## The tooltip the ✕ carries on a DRAWN bench — the withdrawal, named material by material.
const BENCH_CLEAR_TOOLTIP := "Take this order off the bench — 2 fibre · 0.2 hide already cut are lost"

## **THE CHEAPEST GENUINE REFUSAL THERE IS**, and the sim's own wording for it
## (`core_sim/src/snapshot/crafting.rs`): the crew walked off. It is also the reason that SURVIVES the
## rule that nothing short stops a pile already drawn, so a fixture built on it stages a bench the sim
## would really publish stopped.
const BLOCKED_BENCH_CREW := 0
const BLOCKED_BENCH_REASON := "No one at the bench"
## A bench with nobody on it accrues nothing, so the sim publishes a rate of ZERO beside that reason —
## the "there is nothing to compute" half of the estimate's gate.
const BLOCKED_BENCH_RATE := 0.0
## **AND THE SIM CALLS IT A PROMPT RATHER THAN A FAULT**, which is the severity a crewless bench really
## resolves to: the player staffs the bench, so this is the ordinary state one click after **Make** and
## not an error the player has to undo.
const BLOCKED_BENCH_SEVERITY := HudCraftingVocab.SEVERITY_NEUTRAL

## **THE OTHER STOPPED BENCH, AND IT IS STOPPED FOR A COMPLETELY DIFFERENT REASON.** A bench short of
## material publishes its REAL, non-zero rate: the crew is standing there and the tool is fine, it
## simply has not drawn. That is what makes the pair discriminating — a panel gating the estimate on
## the rate alone would quote *"done in 5 turns"* beside *"Short 0.6 fibre"*, promising progress that
## is not happening. Its pile is undrawn too, which is the other tooltip this chapter has to see.
const SHORT_BENCH_REASON := "Short 0.6 fibre"
const SHORT_BENCH_CREW := 2
const SHORT_BENCH_RATE := 2.0
const SHORT_BENCH_PROGRESS := 1.0
const SHORT_BENCH_PROGRESS_LINE := "1.0 of 6 work"
## **AND THE SIM CALLS THIS ONE A FAULT.** The band cannot cover the next draw and nothing but the
## player finding more fibre will move it, so it keeps the alarm the crewless bench gives up — which is
## the whole reason the severity rides beside the reason rather than being read off the wording.
const SHORT_BENCH_SEVERITY := HudCraftingVocab.SEVERITY_DANGER

## **THE WIRE'S ANSWER, DELIBERATELY DISAGREEING WITH THE WORDING** — a shortfall sentence published at
## `neutral`. No sim resolves this; it exists so the tint can be shown to come from the published field
## rather than from a client re-reading the string. A panel that inferred severity from the words would
## render it in the alarm ink, and this is the only fixture that can tell those two implementations
## apart.
const MISMATCHED_BENCH_REASON := "Short 2.5 hide"
const MISMATCHED_BENCH_SEVERITY := HudCraftingVocab.SEVERITY_NEUTRAL

## **THE TWO CASES THE ROUND NUMBERS ABOVE CANNOT SHOW**, asserted with no frame of their own: a
## remainder that does not divide (`4.5 / 1.3` is 3.46, and only a CEILING answers 4 — a floor or a
## round both say 3) and a bench inside one turn of done, which reads *"done next turn"* rather than
## the *"done in 1 turns"* the plural format would have produced.
const CEIL_BENCH_PROGRESS := 1.5
const CEIL_BENCH_RATE := 1.3
const CEIL_BENCH_PROGRESS_LINE := "1.5 of 6 work · +1.3/turn · done in 4 turns · this pile → good"
const NEXT_TURN_BENCH_PROGRESS := 5.6
const NEXT_TURN_BENCH_PROGRESS_LINE := "5.6 of 6 work · +4.0/turn · done next turn · this pile → good"

## The theme entry a Label's ink is read back out of. `get_theme_color` answers the override where one
## is set, which is how this HUD colours every label.
const FONT_COLOR_THEME_ITEM := "font_color"

const WEAVING_PROGRESS := 100.0
const TANNING_PROGRESS := 41.0
const BONE_WORKING_PROGRESS := 12.0

## **THE CONDITION WORDINGS THE WIRE STILL CARRIES AND THIS PANEL MUST NOT RENDER.** Every one of them
## is a `life` string the fixture below publishes, plus the head of the column that used to show them:
## how worn the gear is has ONE home, the Band panel's WORKFORCE role cards, and this table answers
## what a rebuild costs. The fixture keeps publishing them deliberately — a negative assertion over
## data that is not there proves nothing.
const RETIRED_CONDITION_WORDINGS: Array[String] = [
	"Life left", "Worn out", "Never made", "Untouched", "48 raids left", "~15 turns left",
	"~19 turns left", "~28 turns left", "~42 turns left", "~1 turn left",
]

## The two reservers the height-bound state stands up — a left COLUMN the width of the HUD's own left
## dock (the Inspector's edge) and a bottom STRIP the depth of a docked Band/City panel. Both axes at
## once, because a card bounded on one and not the other looks fixed from the wrong screenshot.
const RESERVER_LEFT := &"crafting_preview_left"
const RESERVER_BOTTOM := &"crafting_preview_bottom"
const RESERVED_LEFT_WIDTH := 360.0
const RESERVED_BOTTOM_HEIGHT := 360.0

## What the card measured at with nothing docked, captured in state 1. The reserved state's claim is
## that the card got SHORTER — without it, a bound that never bit would pass every rect test below.
var _unreserved_card_height: float = 0.0

# ---- state 5: the event bar the card was drawn THROUGH ------------------------------------------

## The notification bar is its own `CanvasLayer`, injected for this state and freed again — the
## `event_dock` chapter's idiom, and for the same reason: nothing else in the run may inherit it.
const EVENT_DOCK_SCENE := preload("res://src/ui/EventDockPanel.tscn")

## The bar's id in the HUD's OVERLAY registry. `Main` owns the real push and is never instanced here,
## so the chapter connects `occupancy_changed` straight to `Hud.set_overlay_inset` — the same hand
## wiring it already does for the reserved-edge fan-out. Kept equal to `Main.EVENT_DOCK_OVERLAY` so
## the harness and the client cannot be releasing different keys.
const EVENT_DOCK_OVERLAY := &"event_dock"

## The bar's own preferences, DECLARED rather than inherited: the dock persists its edge, row count,
## detail floor and channels, and the `event_dock` chapter walks all four before this one runs. A
## state that took whatever it left would render a different bar — and a different bar DEPTH — from
## one run's chapter order to the next.
const EVENT_BAR_ROWS := 2

## **THE CARD'S TOP EDGE BEFORE THE BAR APPEARED.** The vacuity guard for the whole state: unless the
## card was sitting where the bar is about to draw, "the card clears the bar" is a claim about two
## things that were never going to touch.
var _barless_card_top: float = 0.0

## Stand the card up in a room a docked panel has already shortened — the live configuration, since
## the launch button for this panel is on the Band/City dock — and then bring a TOP-docked event bar
## in over it.
##
## **THE BAR IS NOT A RESERVER AND MUST NOT BECOME ONE** (`event-dock.md`): it overlays live map by
## design, so nothing about the HUD's own layout may move for it. What it publishes is how deep it is
## DRAWN, and only the free-floating room shrinks by that. The reported defect is the other half of
## the same fact — the card is placed by arithmetic rather than by a container, so it is the one
## surface that is not simply drawn underneath, and the panel's title was rendered through the bar.
func _event_bar_state() -> void:
	# A short room, so the ledger fills it and the card's top edge IS the room's top edge. In a tall
	# window the card is centred with hundreds of pixels of slack above it and no bar can reach it —
	# which is why the collision was reported from play and not from this harness.
	h._hud.set_reserved_inset(RESERVER_BOTTOM, SIDE_BOTTOM, RESERVED_BOTTOM_HEIGHT)

	var bar: EventDockPanel = EVENT_DOCK_SCENE.instantiate()
	h.add_child(bar)
	await h.get_tree().process_frame
	bar.occupancy_changed.connect(
		func(edge: int, extent: float) -> void:
			h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, edge, extent))
	# Hidden first, so the card is fitted against a room the bar is not in yet and the move it makes
	# when the bar arrives is measurable.
	bar.set_suppressed(true)
	bar.set_dock(SIDE_TOP)
	bar.set_recent_count(EVENT_BAR_ROWS)
	bar.set_detail_level(HudEventVocab.DEFAULT_DETAIL_LEVEL)
	for channel in HudEventVocab.CHANNEL_ORDER:
		bar.set_channel_enabled(String(channel), true)
	bar.set_perpendicular_insets(h._hud.left_column_width(), h._hud.right_column_width())
	bar.ingest_events(_event_bar_fixture())
	# Seed the overlay by hand as well as connecting: a dock that was ALREADY hidden published nothing
	# above, and a state whose premise depends on a signal that may not have fired is not a state.
	h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, bar.get_dock(), bar.occupied_extent())

	h._hud.update_band_alerts([_crafting_band()])
	h._hud.open_crafting_panel(_crafting_band())
	await h._settle()
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	_barless_card_top = panel.get_global_rect().position.y if panel != null else 0.0

	# **THE RE-FIT, not a re-open.** The bar is toggleable (`R`) and empty before anything is
	# selected, so it arrives and leaves under an already-open card; a room that only bit at opening
	# time would leave this frame exactly as broken as the reported one.
	bar.set_suppressed(false)
	await h._settle()
	_assert_card_clears_the_event_bar(bar)
	await h._save("crafting_panel_event_bar")
	# The panel title's `⚒` is the symbols family's `craft` art, and so is the dock's launcher.
	h._assert_hud("craft symbol — the panel title wears the `craft` art",
		preload("res://tools/ui_preview/node_query.gd").has_symbol_art(panel, SymbolSprites.KEY_CRAFT))

	h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, bar.get_dock(), 0.0)
	h._hud.set_reserved_inset(RESERVER_BOTTOM, SIDE_BOTTOM, 0.0)
	bar.queue_free()

## The rows the reported frame carried: a discovery whose detail renders as `Settle site · (58, 34)`,
## plus enough beside it to FILL the bar at the default detail floor. Filling it is the point — the
## bar's depth is content-independent by construction, so an empty strip would prove the geometry
## while showing none of the frame the player complained about. Three rows for two slots because one
## of them is Routine and the default floor drops it; that is the bar behaving normally.
func _event_bar_fixture() -> Array:
	return [
		{"tick": 0, "kind": "site_discovered", "faction": 0, "label": "Verdant Basin",
			"detail": "category=settle_site at (58,34)", "seq": 9701},
		{"tick": 0, "kind": "came_of_age", "faction": 0, "label": "A child came of age in Band 1",
			"detail": "count=1", "seq": 9702},
		{"tick": 0, "kind": "tame", "faction": 0, "label": "The aurochs herd has grown tame",
			"detail": "", "seq": 9703},
	]

# ---- states 6-8: the room a real DOCKED PANEL leaves ---------------------------------------------

## The band panel's key in BOTH of the HUD's registries — `Main.BAND_PANEL_RESERVER`, restated as a
## const so the harness and the client cannot end up pushing and releasing different keys.
const BAND_PANEL_RESERVER := &"band_panel"

## The event dock's key in the OVERLAY registry, kept equal to `Main.EVENT_DOCK_OVERLAY` for the same
## reason. It is the second surface the co-edge state stands up.
const CO_EDGE_BAR_ROWS := 2

## Two rects computed from the same offsets can differ by a float ULP, so every edge comparison below
## carries the tolerance `event_dock`'s own co-edge block uses.
const DOCK_RECT_EPSILON := 0.5

## **A CARD SHRUNK TO NOTHING CLEARS EVERY PANEL THERE IS**, so the clearance claim is never made
## alone: beside it sits "and it is USING the room", i.e. the card's height is the room's to within
## this. `fit_to_content` clamps to exactly the room when the content overflows, so the tolerance is
## a float one and not a budget.
const ROOM_FILL_EPSILON := 0.5

## How far down the ledger the re-render state scrolls before it ticks the turn. Any offset a short
## room genuinely admits would do — what the claim needs is that it is not the TOP of the table, since
## the top is exactly where a lost offset lands.
const SCROLL_PROBE_OFFSET := 120

## What one turn moves on the ticked band: a pass of work on the bench, and the fibre that pass ate
## off the batch the rail lists first. Both are ordinary readings the panel prints, so the ledger
## re-renders with different numbers in it and the same rows.
const TICKED_BENCH_WORK := 1.0
const TICKED_FIBRE_SPENT := 2.0

## Fan the panel's reservation onto the HUD exactly as `Main._apply_reservation` does — BOTH
## registries, because on an edge the HUD does not yield, the strip is not a reservation at all: it is
## a surface that covers pixels without taking space, the event bar's case reached from the other
## side, and `FloatingRoom` is the only rect that must know.
##
## **BOTH HALVES ARE CALLED, NEITHER IS RESTATED**, which is what makes the states below a test of the
## client rather than of this file: `band_dock_overlays_hud` is the verdict and `push_hud_strip` is
## what the verdict means to the HUD, and both are `static` and node-free for exactly this. A harness
## spelling either one out is how one ends up green while testing a rule the client no longer has.
func _push_band_dock(panel: BandCityPanel, edge: int, size: float) -> void:
	MAIN_SCRIPT.push_hud_strip(h._hud, BAND_PANEL_RESERVER, edge, size,
		MAIN_SCRIPT.band_dock_overlays_hud(edge, size, h._hud, panel))

## The card's own room: the STAGE's region (`FloatingRoom` ∩ the centre room, below the strip) with this panel's clearance applied, i.e. the rect
## `CraftingPanel._room()` answers. Restated from the HUD's node rather than read off the panel, so
## the claims below are made against the room the HUD published and not against the panel's opinion
## of it.
func _card_room() -> Rect2:
	return h._hud.stage().region().get_global_rect().grow(-HudCraftingVocab.VIEWPORT_MARGIN)

## **THE DOCK STATES' BAND: AN IDLE BENCH.** These states stage whether the LEDGER fits a room of a given
## height (the collapsed dock's must fit, the open ones must outgrow it), so the bench above it is held
## to the one thing whose height is not a fixture choice: no orders. The reference band's three order
## rows are ~100px a frame and would make the collapsed room's ledger overflow, so its precondition
## would be about the bench fixture rather than the fit.
func _dock_band() -> Dictionary:
	var band := _crafting_band()
	var bench: Dictionary = band["bench"]
	bench["orders"] = []
	bench["workers"] = 0
	bench["set_aside"] = []
	return band

## **THE THREE DOCK CONFIGURATIONS.** Every one of them is a room that changed shape while the card
## was already open, which is the seam the reserved registry never reached: `set_overlay_inset` re-fit
## an open card and `set_reserved_inset` did not, so a card open while a panel docked, moved or
## collapsed stayed fitted to a room that no longer existed. Reported in play as the ledger sliced
## mid-row through `Wayfinding gear` by a horizontally-docked Band/City panel.
##
## The panel is a REAL `BandCityPanel`, never a literal depth: the reservation, the collapse and the
## HUD's yield verdict are all its own answers, and a literal would prove nothing about two rects
## actually clearing each other.
func _band_dock_states() -> void:
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	panel.reservation_changed.connect(func(edge: int, size: float) -> void:
		_push_band_dock(panel, edge, size))
	# The HUD's bottom chrome parks into the card's own rail on a BOTTOM dock, and `Main` wires that
	# as a SECOND listener on the same signal. It is load-bearing here rather than cosmetic:
	# `band_dock_overlays_hud` asks whether the chrome has left the strip before it lets the HUD keep
	# it, so a harness that never reflowed would be testing the yielding branch instead.
	h._hud.set_band_city_panel(panel)
	panel.reservation_changed.connect(Callable(h._hud, "reflow_dock_row"))
	panel.set_active_tab(BandCityPanel.ZONE_BAND)
	h._hud.update_band_alerts([_dock_band()])
	panel.set_dock(SIDE_BOTTOM)
	_push_band_dock(panel, panel.get_dock(), panel.current_reservation_size())
	h._hud.reflow_dock_row(panel.get_dock(), panel.current_reservation_size())
	await h._settle()

	# **STATE 6 — THE PANEL DOCKED HORIZONTALLY, which the reservation registry cannot see.** The card
	# is opened AFTER the dock so this frame is the placement rather than the re-fit; states 7 and 8
	# move the room under it.
	h._hud.open_crafting_panel(_dock_band())
	await h._settle()
	_assert_card_fits_the_band_dock(panel, "BOTTOM", true, true)
	await h._save("crafting_panel_band_dock_bottom")

	# **STATE 7 — THE BAR AND THE PANEL ON ONE EDGE.** `FloatingRoom`'s per-edge total is a MAXIMUM
	# where a reservation is a SUM, on the reasoning that both terms are absolute depths from the same
	# screen edge. On a shared edge that reasoning rests on something specific: the bar publishes
	# `_edge_offset + cross`, and `_edge_offset` is the sum of every reserver on its edge — the band
	# panel included, since it keeps its `_reservations` entry whether or not the HUD yields. So the
	# deeper term CONTAINS the shallower and the max loses nothing. Asserted as arithmetic AND as two
	# rects, because the arithmetic is the claim and the rects are what the player sees.
	var bar: EventDockPanel = EVENT_DOCK_SCENE.instantiate()
	h.add_child(bar)
	await h.get_tree().process_frame
	bar.occupancy_changed.connect(
		func(edge: int, extent: float) -> void:
			h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, edge, extent))
	bar.set_dock(SIDE_BOTTOM)
	bar.set_recent_count(CO_EDGE_BAR_ROWS)
	bar.set_detail_level(HudEventVocab.DEFAULT_DETAIL_LEVEL)
	for channel in HudEventVocab.CHANNEL_ORDER:
		bar.set_channel_enabled(String(channel), true)
	bar.set_perpendicular_insets(h._hud.left_column_width(), h._hud.right_column_width())
	bar.ingest_events(_event_bar_fixture())
	# The bar is the innermost thing on its edge by construction, so it is displaced past everything
	# reserving that edge — `Main._update_event_dock_edge_offset`'s sum, with no priority test.
	bar.set_edge_offset(panel.current_reservation_size())
	h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, bar.get_dock(), bar.occupied_extent())
	await h._settle()
	_assert_card_clears_both_surfaces(panel, bar)
	await h._save("crafting_panel_co_edge_bottom")
	h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, bar.get_dock(), 0.0)
	bar.queue_free()
	await h.get_tree().process_frame

	# **STATE 8 — COLLAPSED WHILE THE CARD IS OPEN.** A railed panel reserves 46 instead of ~360, so
	# the room GROWS under an open card — the direction a re-fit that only ever shrank would pass, and
	# the one a card left at its previous size fails by leaving a band of room unused.
	var open_card_height: float = _crafting_card_rect().size.y
	panel.set_collapsed(true)
	await h._settle()
	# A collapsed panel cannot pay for the HUD's exemption, so this configuration comes back through
	# the RESERVED registry — which is what makes it the state that exercises the other half of the
	# fix. The room grows a long way, but the stage's strip keeps its own rows off the top of it, so the
	# whole ledger only just outgrows what is left: hence `true` for the overflow, and the fill claim bites.
	_assert_card_fits_the_band_dock(panel, "collapsed BOTTOM", false, true)
	h._assert_hud("crafting — collapsing the panel under an open card GIVES the card the room (%.0f → %.0f)"
			% [open_card_height, _crafting_card_rect().size.y],
		_crafting_card_rect().size.y > open_card_height)
	await h._save("crafting_panel_band_dock_collapsed")

	# **THE RESERVED HALF, ISOLATED — PNG-less.** Every move above changes BOTH registries at once, so
	# a re-fit driven by `set_overlay_inset` alone satisfies all of them and the `set_reserved_inset`
	# half could be reverted with nothing going red. This one touches no overlay at all: a second
	# reserver arriving on the bottom edge under the open card, which is the Inspector's or the
	# Workbench's ordinary behaviour, and the card must shorten for it.
	var railed_card_height: float = _crafting_card_rect().size.y
	h._hud.set_reserved_inset(RESERVER_BOTTOM, SIDE_BOTTOM, RESERVED_BOTTOM_HEIGHT)
	await h._settle()
	var reserved_card := _crafting_card_rect()
	h._assert_hud("crafting — a RESERVATION alone re-fits the open card (%.0f → %.0f for a %.0f strip)"
			% [railed_card_height, reserved_card.size.y, RESERVED_BOTTOM_HEIGHT],
		reserved_card.size.y < railed_card_height)
	h._assert_hud("crafting — …and it lands inside the room that reservation left (card bottom %.0f vs room bottom %.0f)"
			% [reserved_card.end.y, _card_room().end.y],
		reserved_card.end.y <= _card_room().end.y + DOCK_RECT_EPSILON)
	h._hud.set_reserved_inset(RESERVER_BOTTOM, SIDE_BOTTOM, 0.0)
	await h._settle()

	# Hand the HUD back: the chrome home, both registries released, the panel gone.
	h._hud.close_crafting_panel()
	panel.set_collapsed(false)
	panel.reservation_changed.disconnect(Callable(h._hud, "reflow_dock_row"))
	h._hud.reflow_dock_row(SIDE_BOTTOM, 0.0)
	h._hud.set_band_city_panel(null)
	h._hud.set_reserved_inset(BAND_PANEL_RESERVER, SIDE_BOTTOM, 0.0)
	h._hud.set_overlay_inset(BAND_PANEL_RESERVER, SIDE_BOTTOM, 0.0)
	panel.queue_free()
	await h.get_tree().process_frame
	await h._settle()

## The card's rect, or a zero one when the panel is not up — which fails every claim below honestly
## rather than passing on a card that never rendered.
func _crafting_card_rect() -> Rect2:
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	return panel.get_global_rect() if panel != null else Rect2()

## **THE PAIR: it clears the panel AND it leaves no room unused.** Either half alone is satisfied by a
## card that is wrong in the other direction — a card grown through the strip clears nothing, and a
## card shrunk to nothing clears everything — so the fit is only established by both.
##
## **The second half is phrased against the SCROLL, not as "the card equals the room".** A card whose
## ledger already fits is SHORTER than its room for a perfectly good reason; what must never happen is
## room left over while rows are still hidden. `expect_overflow` is which of those two the caller is
## staging, asserted rather than assumed, so neither reading can go vacuous: with it `true` the fill
## claim bites, with it `false` the state is claiming the opposite and says so.
##
## `expect_overlay` is the same discipline one layer down. On a horizontal dock the HUD does NOT yield
## the strip, so nothing in `_reservations` bounds this card and only the OVERLAY registry can; a
## COLLAPSED one cannot pay for that exemption, falls back to insetting, and is therefore the
## configuration that exercises the reserved half of the same seam.
func _assert_card_fits_the_band_dock(panel: BandCityPanel, edge_name: String, expect_overlay: bool,
		expect_overflow: bool) -> void:
	var card := _crafting_card_rect()
	if card.size == Vector2.ZERO:
		h._assert_hud("crafting — the %s-dock panel is open" % edge_name, false)
		return
	var strip: Rect2 = panel._root.get_global_rect()
	var room := _card_room()
	var overflowing := _scroll_is_live(h._hud.crafting_panel().panel())
	h._assert_hud("crafting — precondition: the %s band dock %s the HUD" % [edge_name,
			"overlays" if expect_overlay else "insets"],
		MAIN_SCRIPT.band_dock_overlays_hud(panel.get_dock(), panel.current_reservation_size(),
			h._hud, panel) == expect_overlay)
	h._assert_hud("crafting — precondition: the %s-dock ledger %s its room" % [edge_name,
			"outgrows" if expect_overflow else "fits inside"],
		overflowing == expect_overflow)
	h._assert_hud("crafting — the card clears the %s band dock (card bottom %.0f vs strip top %.0f)"
			% [edge_name, card.end.y, strip.position.y],
		card.end.y <= strip.position.y + DOCK_RECT_EPSILON)
	h._assert_hud("crafting — …and leaves no room unused while rows are hidden (card %.0f of a %.0f room, scrolling %s)"
			% [card.size.y, room.size.y, overflowing],
		card.size.y >= room.size.y - ROOM_FILL_EPSILON or not overflowing)

## **BOTH SURFACES ON ONE EDGE.** The arithmetic claim first — the bar's published extent contains the
## panel's reserved depth, which is the whole reason `FloatingRoom` may take a MAXIMUM over the two
## rather than a sum — then the two rects the player would see it in.
func _assert_card_clears_both_surfaces(panel: BandCityPanel, bar: EventDockPanel) -> void:
	var card := _crafting_card_rect()
	if card.size == Vector2.ZERO or bar._root == null:
		h._assert_hud("crafting — the co-edge panel is open over a live bar", false)
		return
	var strip: Rect2 = panel._root.get_global_rect()
	var band: Rect2 = bar._root.get_global_rect()
	var reserved: float = panel.current_reservation_size()
	h._assert_hud("crafting — precondition: the bar and the panel share the BOTTOM edge and the bar is displaced past it (offset %.0f of %.0f reserved)"
			% [bar._edge_offset, reserved],
		bar.get_dock() == panel.get_dock() and bar._edge_offset >= reserved - DOCK_RECT_EPSILON)
	# THE MAX'S PREMISE, stated as the inequality it rests on: the deeper of the two terms contains
	# the shallower, so taking the maximum loses neither. Were the bar to publish its own height
	# alone, this fails and the card is drawn through whichever surface the max dropped.
	h._assert_hud("crafting — the bar's published extent contains the panel's strip (%.0f >= %.0f)"
			% [bar.occupied_extent(), reserved],
		bar.occupied_extent() >= reserved - DOCK_RECT_EPSILON)
	h._assert_hud("crafting — …so the room's bottom is the deeper of the two, not their sum (%.0f)"
			% h._hud._overlay_bottom,
		is_equal_approx(h._hud._overlay_bottom, bar.occupied_extent()))
	h._assert_hud("crafting — the card clears the co-edge BAR (card bottom %.0f vs bar top %.0f)"
			% [card.end.y, band.position.y],
		card.end.y <= band.position.y + DOCK_RECT_EPSILON)
	h._assert_hud("crafting — …and the panel behind it (card bottom %.0f vs strip top %.0f)"
			% [card.end.y, strip.position.y],
		card.end.y <= strip.position.y + DOCK_RECT_EPSILON)
	# …and the pair the clearance claims need: a card shrunk to nothing clears both surfaces, so the
	# room the two of them left must actually be full — which is only the right claim while rows are
	# still hidden, hence the overflow precondition beside it.
	h._assert_hud("crafting — precondition: the co-edge ledger outgrows the room the pair left",
		_scroll_is_live(h._hud.crafting_panel().panel()))
	h._assert_hud("crafting — …while still USING the room the pair left (card %.0f of a %.0f room)"
			% [card.size.y, _card_room().size.y],
		card.size.y >= _card_room().size.y - ROOM_FILL_EPSILON)

## **THE TURN TICK MAY NOT MOVE THE CARD, AND MAY NOT COST THE PLAYER HIS PLACE IN THE LEDGER** — the
## two halves of the reported *"the Materials & Crafting card shakes when I press Next Turn"*. It is
## PNG-less: both halves are about what happens BETWEEN two frames that look identical.
##
## The turn is ticked through `refresh_snapshot()`, the real per-snapshot seam `Hud` calls, over the
## same fixture — so anything that moves here moved for no reason at all.
##
## **THE RECT IS ASKED TWICE AND THE FIRST ASK IS THE ONE THAT CATCHES THE SHAKE.** `render` mounts its
## content and then AWAITS a whole frame before it can measure it (the content's height being a
## function of the card's width), so whatever it does to the card before that await is DRAWN. Asked
## only once the dust has settled, a card that snapped back to its nominal width, jumped to the top of
## the room and then put itself back reads as perfectly still — which is why the first reading is taken
## the instant `refresh_snapshot` returns, i.e. at `render`'s own await.
## **THE TWO HALVES NEED OPPOSITE FIXTURES, and staging them on one card is how the rect claim goes
## vacuous.** A ledger only scrolls when it did not fit, and a card that did not fit is fitted to the
## whole room — so it is ALREADY at the room's top edge and a park there moves it nowhere. The jump is
## only visible on a card SHORTER than its room, and that is a card whose table fits and has no scroll
## offset to lose. So: the rect on the bare band in an undocked room, the offset on the prototype's
## band in a room a reservation has shortened.
func _rerender_state() -> void:
	h._hud.update_band_alerts([_bare_band()])
	h._hud.open_crafting_panel(_bare_band())
	await h._settle()
	await _assert_the_re_render_moves_nothing()

	# The same short room the height bound stages: the offset half needs a ledger that genuinely
	# overflows, since a card whose table fits has no place in it for the player to lose.
	h._hud.set_reserved_inset(RESERVER_LEFT, SIDE_LEFT, RESERVED_LEFT_WIDTH)
	h._hud.set_reserved_inset(RESERVER_BOTTOM, SIDE_BOTTOM, RESERVED_BOTTOM_HEIGHT)
	h._hud.update_band_alerts([_crafting_band()])
	h._hud.open_crafting_panel(_crafting_band())
	await h._settle()
	# The room this reservation leaves is narrower than the table's nominal width, so the panel lays itself out
	# again once it sees the room settle (stacked rail, scaled columns): one more frame before the scroll offset
	# can be staged.
	await h._settle()
	await _assert_the_re_render_keeps_the_players_place()

	h._hud.close_crafting_panel()
	h._hud.set_reserved_inset(RESERVER_LEFT, SIDE_LEFT, 0.0)
	h._hud.set_reserved_inset(RESERVER_BOTTOM, SIDE_BOTTOM, 0.0)
	await h._settle()

## **THE RECT IS ASKED TWICE AND THE FIRST ASK IS THE ONE THAT CATCHES THE SHAKE**, with the room the
## card is leaving unused as the vacuity guard: a card already filling its room cannot be seen to jump
## to the top of it, and a card whose width never grew past the nominal cannot be seen to snap back to
## it.
func _assert_the_re_render_moves_nothing() -> void:
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting — the re-render panel is open", false)
		return
	var before := panel.get_global_rect()
	var room := _card_room()
	h._assert_hud("crafting — precondition: the card leaves room above it to jump to (card top %.0f vs room top %.0f)"
			% [before.position.y, room.position.y],
		before.position.y > room.position.y + DOCK_RECT_EPSILON)
	h._assert_hud("crafting — precondition: the card is wider than its nominal, so a snap back to it would show (%.0f vs %.0f)"
			% [before.size.x, HudCraftingVocab.PANEL_WIDTH],
		before.size.x > HudCraftingVocab.PANEL_WIDTH + DOCK_RECT_EPSILON)

	h._hud.crafting_panel().refresh_snapshot()
	# NOT settled: this is the card as the very next frame DRAWS it, mid-`render` at the await its
	# measurement needs, which is the only place the jump ever existed.
	var during := panel.get_global_rect()
	h._assert_hud("crafting — the re-render draws no frame at a different rect (was %s, drew %s)"
			% [before, during],
		during.is_equal_approx(before))
	await h._settle()
	h._assert_hud("crafting — …and it settles back at the same rect (was %s, settled %s)"
			% [before, panel.get_global_rect()],
		panel.get_global_rect().is_equal_approx(before))

## **A REBUILD MAY NOT COST THE PLAYER HIS PLACE.** The ledger is torn down and rebuilt on every
## snapshot, so a player scrolled down to the bench tools is thrown back to the top once a turn unless
## the offset is carried across it.
func _assert_the_re_render_keeps_the_players_place() -> void:
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	var scroll := _ledger_scroll(panel) if panel != null else null
	if panel == null or scroll == null:
		h._assert_hud("crafting — the re-render panel is open on a scrolling ledger", false)
		return
	# **THE TWO VACUITY GUARDS.** "The offset survived" passes trivially on a ledger that cannot scroll
	# and on one left at the top, so the state has to prove it staged neither.
	h._assert_hud("crafting — precondition: the re-render ledger outgrows its room",
		_scroll_is_live(panel))
	scroll.scroll_vertical = SCROLL_PROBE_OFFSET
	await h._settle()
	var scrolled := scroll.scroll_vertical
	h._assert_hud("crafting — precondition: the player is scrolled off the top of the ledger (%d)"
			% scrolled,
		scrolled > 0)

	var before := panel.get_global_rect()
	# A REAL tick: the same band with its bench a pass on and the fibre it spent gone. An identical
	# payload would leave the ledger nothing to rebuild differently, which is not what Next Turn does.
	h._hud.update_band_alerts([_ticked_crafting_band()])
	h._hud.crafting_panel().refresh_snapshot()
	await h._settle()
	h._assert_hud("crafting — the player's place in the ledger survives the turn tick (%d of %d)"
			% [scroll.scroll_vertical, scrolled],
		scroll.scroll_vertical == scrolled)
	# …and the card it scrolled inside is still where it was, which is the rect claim in the OTHER of
	# the two fit cases — a card fitted to the whole room rather than to its own content.
	h._assert_hud("crafting — …and the filled card is still where it was (was %s, settled %s)"
			% [before, panel.get_global_rect()],
		panel.get_global_rect().is_equal_approx(before))

func run(harness) -> void:
	h = harness
	await _crafting_states()

func _crafting_states() -> void:
	# The panel resolves its subject out of `player_bands()`, so the band goes through the same
	# per-snapshot ingest every other surface reads.
	h._hud.update_band_alerts([_crafting_band()])
	h._hud.update_crafting_catalogues(_materials(), _characteristic_bands(), _recipes(),
		_craft_knowledge())

	# State 1 — the whole panel: the rail's three material groups with their craft tracks, a bench
	# weaving baskets with 2 crafters on it, and the ledger's three groups sorted worn-first.
	h._hud.open_crafting_panel(_crafting_band())
	await h._settle()
	_assert_panel_renders()
	_assert_a_stock_row_reads_its_pile_and_its_yield()
	_assert_a_material_row_states_a_spend_order_not_a_grade()
	await h._save("crafting_panel")

	# **THE EMPTY-STORE HALF OF THAT PILE CLAIM — PNG-less, and between two saves on purpose.** It
	# re-opens the same band with its store emptied, which is a payload no picture needs.
	await _assert_a_material_the_band_lacks_says_so()

	# State 2 — the IDLE bench, which is a different statement from a blocked one, on a band that has
	# banked no materials at all. It is the first turn of a world, and the panel must say so rather
	# than render an empty grid.
	h._hud.update_band_alerts([_bare_band()])
	h._hud.open_crafting_panel(_bare_band())
	await h._settle()
	_assert_idle_bench()
	await h._save("crafting_bench_idle")

	# State 4 — **THE HEIGHT BOUND.** A docked panel does not overlap the game, it RESERVES a strip of
	# one screen edge and every other surface lives in what is left; this card is free-floating and was
	# measuring itself against the whole window, so it grew straight through both the strip and
	# whatever overlays the edge it had just claimed. `Main` owns the reservation fan-out and is never
	# instanced here, so the reservations are pushed into `Hud.set_reserved_inset` by hand — the
	# `event_dock` chapter's idiom — and released again before the chapter hands the HUD back.
	h._hud.set_reserved_inset(RESERVER_LEFT, SIDE_LEFT, RESERVED_LEFT_WIDTH)
	h._hud.set_reserved_inset(RESERVER_BOTTOM, SIDE_BOTTOM, RESERVED_BOTTOM_HEIGHT)
	h._hud.update_band_alerts([_crafting_band()])
	h._hud.open_crafting_panel(_crafting_band())
	await h._settle()
	_assert_card_fits_the_reserved_room()
	await h._save("crafting_panel_reserved_edges")
	h._hud.set_reserved_inset(RESERVER_LEFT, SIDE_LEFT, 0.0)
	h._hud.set_reserved_inset(RESERVER_BOTTOM, SIDE_BOTTOM, 0.0)

	await _event_bar_state()
	await _band_dock_states()
	await _rerender_state()
	await _two_tier_states()
	await _map_gesture_state()
	await _recipe_states()
	await _shrug_with_a_link_state()
	await _queue_and_suggestion_states()
	await _coming_up_state()
	await _material_shortage_state()
	await _auto_craft_states()
	await _kit_order_states()
	await _storage_states()
	await _for_tribe_states()

	# Hand everything back: the panel closed, the roster restored to the reference band.
	h._hud.close_crafting_panel()
	h._hud._band_labor._player_bands = []
	h._hud._band_labor._player_band = BandFx.band_fixture()
	await h._settle()

# ---- the QUEUE and the SUGGESTIONS (issue #776, §7 "The queue" / "Suggestions") -----------------

## The queued band's three orders: the head working baskets (1 of 3), a PAUSED flint-spear order that
## was raised over and still holds its cut pile, and a sled order that merely waits.
const QUEUE_HEAD_COUNT := BENCH_ORDER_COUNT
const QUEUE_HEAD_MADE := BENCH_ORDER_MADE
const QUEUE_PAUSED_INDEX := 1
const QUEUE_PAUSED_COUNT := 2
const QUEUE_PAUSED_PROGRESS := 2.0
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
## The rendered titles and consequence lines, SPELLED OUT rather than recomposed through the formats.
const SUGGEST_CLUBS_TITLE := "Clubs ×4"
const SUGGEST_CLUBS_LINE := "4 workers without"
const SUGGEST_SPEARS_TITLE := "Spears ×3"
const SUGGEST_SPEARS_LINE := "3 hunters without"
const SUGGEST_SLED_TITLE := "Sled ×2"
const SUGGEST_SLED_LINE := "+1.6 work a turn"
## **COMING UP (#778)**: a merged entry (spears: short today AND one wearing out) keeps its amber
## shortage line with a `+1 wearing out` note; a coming-up-only entry (clubs) sits beneath the "Coming
## up" subhead in the neutral ink, saying when it runs out (turns rounded UP) and hovering the lead time.
const COMING_UP_CLUBS_COUNT := 2
const COMING_UP_CLUBS_EXPIRES := 3.2
const COMING_UP_SPEARS_EXPIRES := 2.0
const COMING_UP_LEAD_TURNS := 4
const COMING_UP_SPEARS_UPCOMING := 1

func _coming_up_state() -> void:
	var band := _crafting_band()
	var merged := _suggestion("spears", SUGGEST_SPEARS_COUNT, 3.0, 0.0, [
		_source(HudCraftingVocab.SOURCE_KIND_TAKE, "hunt", 0, 0, "red_deer", "", 2.0, 2.0, 0.0)])
	merged["upcoming_count"] = COMING_UP_SPEARS_UPCOMING
	merged["expires_in_turns"] = COMING_UP_SPEARS_EXPIRES
	merged["lead_turns"] = COMING_UP_LEAD_TURNS
	var only := _suggestion("clubs", COMING_UP_CLUBS_COUNT, 0.0, 0.0, [])
	only["upcoming_count"] = COMING_UP_CLUBS_COUNT
	only["expires_in_turns"] = COMING_UP_CLUBS_EXPIRES
	only["lead_turns"] = COMING_UP_LEAD_TURNS
	band["craft_suggestions"] = [merged, only]
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting/coming-up — the panel is open", false)
		return
	var rows := _suggestion_rows(panel)
	h._assert_hud("crafting/coming-up — two rows, merged first (%d)" % rows.size(), rows.size() == 2)
	if rows.size() == 2:
		var merged_texts := _label_texts(rows[0])
		var only_texts := _label_texts(rows[1])
		h._assert_hud("crafting/coming-up — the merged row keeps its shortage and notes the wear (%s)" % [merged_texts],
			merged_texts.any(func(t: String) -> bool: return t.ends_with("· +1 wearing out")))
		h._assert_hud("crafting/coming-up — the coming-up row says when, rounded up (%s)" % [only_texts],
			only_texts.has("wear out in ~4 turns"))
		h._assert_hud("crafting/coming-up — the coming-up row hovers the lead time (%s)" % [rows[1].tooltip_text],
			rows[1].tooltip_text.contains("about %d turns" % COMING_UP_LEAD_TURNS))
	await h._save("crafting_coming_up")

# ---- "for the tribe" marks and the tribe view (#864) ---------------------------------------------
## Clubs: the WHOLE count is the tribe's; spears: a part; the head order: its remaining items.
const TRIBE_SPEARS_PART := 1
const TRIBE_SECOND_BAND_NAME := "Hollowmere"
const TRIBE_SECOND_BAND_NEEDED := 2
const TRIBE_VIEW_PADDING := 24
const TRIBE_VIEW_MIN_WIDTH := 360.0
## Open ground clear of the docks, so the frame is judged on its own.
const TRIBE_VIEW_POSITION := Vector2(500.0, 200.0)

func _for_tribe_states() -> void:
	var band := _queued_band()
	var suggestions: Array = band["craft_suggestions"]
	(suggestions[0] as Dictionary)["for_tribe_count"] = SUGGEST_CLUBS_COUNT
	(suggestions[1] as Dictionary)["for_tribe_count"] = TRIBE_SPEARS_PART
	var orders: Array = (band["bench"] as Dictionary)["orders"]
	(orders[0] as Dictionary)["for_tribe"] = QUEUE_HEAD_COUNT - QUEUE_HEAD_MADE
	(orders[1] as Dictionary)["for_tribe"] = 1
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting/tribe — the panel is open", false)
		return
	var texts: Array = _label_texts(panel)
	h._assert_hud("crafting/tribe — a whole-count suggestion says 'for the tribe' (%s)" % [texts],
		texts.has(" — for the tribe"))
	h._assert_hud("crafting/tribe — a part says 'n for the tribe'", texts.has(" — 1 for the tribe"))
	await h._save("crafting_for_tribe")
	h._hud.close_crafting_panel()
	await h._settle()

	var other := _crafting_band()
	other["name"] = TRIBE_SECOND_BAND_NAME
	var needed := _suggestion("crook", TRIBE_SECOND_BAND_NEEDED, 1.0, 0.0, [])
	needed["for_tribe_count"] = TRIBE_SECOND_BAND_NEEDED
	needed["display_name"] = "Crooks"
	other["craft_suggestions"] = [needed]
	var members: Array[Dictionary] = [band, other]
	var view: Control = load("res://src/scripts/ui/CraftingTribeView.gd").build(members)
	var frame := PanelContainer.new()
	frame.custom_minimum_size = Vector2(TRIBE_VIEW_MIN_WIDTH, 0.0)
	var pad := MarginContainer.new()
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		pad.add_theme_constant_override(side, TRIBE_VIEW_PADDING)
	pad.add_child(view)
	frame.add_child(pad)
	h._hud.add_child(frame)
	frame.position = TRIBE_VIEW_POSITION
	await h._settle()
	var view_texts: Array = _label_texts(view)
	h._assert_hud("crafting/tribe-view — a queued order reads 'making' (%s)" % [view_texts],
		view_texts.any(func(t: String) -> bool: return t.ends_with("— making")))
	h._assert_hud("crafting/tribe-view — an unqueued need reads 'needed'",
		view_texts.has("Crooks ×%d — needed" % TRIBE_SECOND_BAND_NEEDED))
	await h._save("crafting_tribe_view")
	var nothing_band := _crafting_band()
	nothing_band["bench"] = _idle_bench()
	var none_members: Array[Dictionary] = [nothing_band]
	var none_view: Control = load("res://src/scripts/ui/CraftingTribeView.gd").build(none_members)
	h._assert_hud("crafting/tribe-view — nobody making anything says so",
		_label_texts(none_view).has("No band is making anything for the tribe."))
	none_view.free()
	frame.queue_free()
	await h._settle()

## The spears suggestion's hover, one line per source.
const SUGGEST_SPEARS_TOOLTIP := "Hunters on Red Deer: 2 missing, 2 without\nHunters on Aurochs: 1 missing, 1 without"

## **THE QUEUE AND THE SUGGESTIONS, ON ONE BAND.** One frame stages every queue state the spec names —
## the head being worked (the WELL, with its own `made/count` stepper), a PAUSED order (drawn, not the
## head), one that merely waits — and every
## suggestion shape: a refused one (its offer's own words, a dead Queue), a take-row one in the job's
## crew noun, and one whose shortage costs WORK. The claims a picture cannot carry are asserted beside
## it, and then each control is PRESSED through the real relay and the line it sends is checked.
func _queue_and_suggestion_states() -> void:
	var band := _queued_band()
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting/queue — the queued panel is open", false)
		return
	_assert_the_queue_reads(panel)
	_assert_the_suggestions_read(panel)
	await h._save("crafting_queue_suggestions")

	# --- THE COMMANDS. Each asserted as the LINE the socket would see, off the real relay.
	var faction := HudConst.PLAYER_FACTION_ID
	var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
	var lines := await _lines_from(_queue_control(panel, HudCraftingVocab.ORDER_INCREMENT_META,
		HudCraftingVocab.ORDER_HEAD_INDEX))
	h._assert_hud("crafting/queue — the head's + asks for one more (%s)" % [lines],
		lines == ["bench_order_count %d %d order 0 count %d" % [faction, band_id, QUEUE_HEAD_COUNT + 1]])
	lines = await _lines_from(_queue_control(panel, HudCraftingVocab.ORDER_RAISE_META,
		QUEUE_WAITING_INDEX))
	h._assert_hud("crafting/queue — a waiting order's ↑ raises it by its own index (%s)" % [lines],
		lines == ["bench_raise %d %d order %d" % [faction, band_id, QUEUE_WAITING_INDEX]])
	lines = await _lines_from(_queue_control(panel, HudCraftingVocab.ORDER_REMOVE_META,
		QUEUE_PAUSED_INDEX))
	h._assert_hud("crafting/queue — the paused order's ✕ removes it by its own index (%s)" % [lines],
		lines == ["bench_remove %d %d order %d" % [faction, band_id, QUEUE_PAUSED_INDEX]])
	lines = await _lines_from(_suggestion_queue_button(panel, "sled"))
	h._assert_hud("crafting/suggest — a single-recipe suggestion's Queue enqueues its WHOLE count (%s)"
			% [lines],
		lines == ["bench_enqueue %d %d recipe sled count %d" % [faction, band_id, SUGGEST_SLED_COUNT]])
	# The two-recipe suggestion: Queue opens the SAME picker Make opens, under the suggestion, and
	# Start queues the chosen recipe at the suggestion's count — not Make's one.
	lines = await _lines_from(_suggestion_queue_button(panel, "spears"))
	var picker := _picker(panel)
	h._assert_hud("crafting/suggest — a two-recipe suggestion's Queue opens the picker and sends nothing (%s)"
			% [lines],
		lines.is_empty() and picker != null
			and String(picker.get_meta(HudCraftingVocab.PICKER_META)) == "spears")
	h._assert_hud("crafting/suggest — …drawn under the SUGGESTION, before the bench, not under the ledger row",
		picker != null and _is_above_the_bench(panel, picker))
	await h._save("crafting_suggestion_picker")
	lines = await _lines_from(_picker_control(panel, HudCraftingVocab.PICKER_START_META))
	h._assert_hud("crafting/suggest — Start queues the chosen recipe at the suggestion's count (%s)"
			% [lines],
		lines == ["bench_enqueue %d %d recipe %s count %d" % [faction, band_id, SPEARS_FLINT_RECIPE,
			SUGGEST_SPEARS_COUNT]])
	lines = await _lines_from(_make_button(panel, "crook"))
	h._assert_hud("crafting/queue — Make queues an order of ONE (%s)" % [lines],
		lines == ["bench_enqueue %d %d recipe crook count %d" % [faction, band_id,
			HudCraftingVocab.MAKE_ORDER_COUNT]])
	h._hud.close_crafting_panel()
	await h._settle()

# ---- the SHORT HEAD: the bench works the first order it can (issue #776 follow-up) ---------------

## The head is short of fibre, so the bench skips it and works order 1, the flint spears.
const SHORT_HEAD_WORKED := 1
const SHORT_HEAD_REASON := "Short 3.0 fibre"
const SHORT_HEAD_COUNT := 2
const SHORT_HEAD_WORKED_COUNT := 3
const SHORT_HEAD_WORKED_MADE := 1

# ---- the MATERIAL SHORTAGE forecast (issue #777) -------------------------------------------------

const FORECAST_ONE_SHORT := 6.0
const FORECAST_TWO_SHORT_A := 3.0
const FORECAST_TWO_SHORT_B := 1.5
const FORECAST_SUGGEST_SHORT := 12.0
const FORECAST_SUGGEST_ITEM := "clubs"
## The stock a shortfall row says is on hand; `required` is stock plus the shortfall.
const FORECAST_HELD := 1.0

func _shortfall_row(material_id: String, short: float) -> Dictionary:
	return {"material_id": material_id, "required": short + FORECAST_HELD, "held": FORECAST_HELD,
		"short": short}

## **A FORECAST IS NOT A BLOCK.** The paused spears read one material, the waiting sled two; the Clubs
## suggestion carries its whole-count shortfall. The sim's `short` is rendered verbatim to one decimal,
## muted (`INK_FAINT`), and never on an order that also carries a blocked reason.
func _material_shortage_state() -> void:
	var band := _queued_band()
	var bench: Dictionary = band["bench"]
	var orders: Array = bench["orders"]
	(orders[QUEUE_PAUSED_INDEX] as Dictionary)["short_to_finish"] = [
		_shortfall_row("wood", FORECAST_ONE_SHORT)]
	(orders[QUEUE_WAITING_INDEX] as Dictionary)["short_to_finish"] = [
		_shortfall_row("wood", FORECAST_TWO_SHORT_A), _shortfall_row("fibre", FORECAST_TWO_SHORT_B)]
	var suggestions: Array = band["craft_suggestions"]
	for suggestion_variant in suggestions:
		var suggestion: Dictionary = suggestion_variant
		if String(suggestion["item_id"]) == FORECAST_SUGGEST_ITEM:
			suggestion["shortfalls"] = [_shortfall_row("wood", FORECAST_SUGGEST_SHORT)]
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting/forecast — the panel is open", false)
		return
	# **THE ROW'S COPY STAYS TWO LINES, so the forecast rides the sub line's tooltip** under the line itself.
	var one := _by_meta(panel, HudCraftingVocab.ORDER_SUB_META, QUEUE_PAUSED_INDEX)
	h._assert_hud("crafting/forecast — one material reads the sentence on the sub line's hover (%s)"
			% [(one as Label).tooltip_text if one is Label else "none"],
		one is Label and (one as Label).tooltip_text.ends_with("\nShort 6.0 wood")
			and (one as Label).text == "fair · done in ≈10 turns · 1 set aside")
	var two := _by_meta(panel, HudCraftingVocab.ORDER_SUB_META, QUEUE_WAITING_INDEX)
	h._assert_hud("crafting/forecast — two materials join with a middle dot, under the refusal (%s)"
			% [(two as Label).tooltip_text if two is Label else "none"],
		two is Label and (two as Label).tooltip_text == SPARE_HANDS_REASON + "\nShort 3.0 wood · Short 1.5 fibre")
	var sug := _forecast_label(panel, HudCraftingVocab.SUGGESTION_SHORTFALL_META, FORECAST_SUGGEST_ITEM)
	h._assert_hud("crafting/forecast — the suggestion says it for the whole count (%s)" % [sug.text if sug != null else "none"],
		sug != null and sug.text == "Short 12.0 wood for all %d" % SUGGEST_CLUBS_COUNT
			and sug.get_theme_color(FONT_COLOR_THEME_ITEM) == HudStyle.INK_FAINT)
	h._assert_hud("crafting/forecast — a covered suggestion carries no line",
		_forecast_label(panel, HudCraftingVocab.SUGGESTION_SHORTFALL_META, "spears") == null)
	await h._save("crafting_material_forecast")

	h._hud.close_crafting_panel()
	await h._settle()

const WORKED_FORECAST_SHORT := 10.0

# ---- AUTO-CRAFT (issue #779) ----------------------------------------------------------------------

const AUTO_HEAD_RECIPE := "clubs"
const AUTO_HEAD_NAME := "Clubs"
const AUTO_HEAD_COUNT := SUGGEST_CLUBS_COUNT
const AUTO_SKIPPED_ITEM := "clubs"
const AUTO_SHORT_BONE := 4.9
const BENCH_LENT_HANDS := 2
const ORDER_HEAD := 0
const AUTO_SKIPPED_LINE := "Auto skipped — back when bone is in"
const AUTO_FREE_LINE := "Auto takes it back when the bench is free"

## An auto head waiting short of bone: its order is blocked (a shortage, `danger`), nothing is workable.
func _auto_waiting_band() -> Dictionary:
	var band := _crafting_band()
	var bench: Dictionary = _idle_bench()
	bench["auto"] = true
	bench["auto_skipped"] = []
	bench["orders"] = [_order(AUTO_HEAD_RECIPE, AUTO_HEAD_COUNT, 0, 0.0, false,
		"Short %.1f bone" % AUTO_SHORT_BONE, HudCraftingVocab.SEVERITY_DANGER,
		{"auto": true, "display_name": AUTO_HEAD_NAME})]
	band["bench"] = bench
	band["craft_suggestions"] = _suggestions_without(["clubs"])
	return band

## The sim nets queued work out of Make next, so an item on the bench is not listed.
func _suggestions_without(item_ids: Array) -> Array:
	return _craft_suggestions().filter(func(s: Dictionary) -> bool: return not item_ids.has(String(s["item_id"])))

## An auto order being worked, with the clubs suggestion skipped.
func _auto_working_band() -> Dictionary:
	var band := _crafting_band()
	var bench: Dictionary = _bench()
	bench["auto"] = true
	bench["auto_skipped"] = [AUTO_SKIPPED_ITEM]
	(bench["orders"] as Array)[0]["auto"] = true
	band["bench"] = bench
	band["craft_suggestions"] = _suggestions_without(["spears"])
	return band

func _auto_idle_band() -> Dictionary:
	var band := _bare_band()
	var bench: Dictionary = band["bench"]
	bench["auto"] = true
	bench["auto_skipped"] = []
	band["bench"] = bench
	return band

func _auto_meta_node(node: Node, meta: String) -> Node:
	if node.has_meta(meta):
		return node
	for child in node.get_children():
		var found := _auto_meta_node(child, meta)
		if found != null:
			return found
	return null

func _auto_tag_nodes(node: Node, into: Array) -> void:
	if node.has_meta(HudCraftingVocab.AUTO_TAG_META):
		into.append(node)
	for child in node.get_children():
		_auto_tag_nodes(child, into)

func _auto_show(band: Dictionary) -> CraftingPanel:
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	return h._hud.crafting_panel().panel()

func _auto_craft_states() -> void:
	var band_id := int(_crafting_band().get("band_id", HudConst.NO_BAND_ID))
	var faction := HudConst.PLAYER_FACTION_ID

	# (a) an auto head waiting short of bone: the tag on its row, the Skip link under the red line.
	var panel: CraftingPanel = await _auto_show(_auto_waiting_band())
	if panel == null:
		h._assert_hud("crafting/auto — the panel opens", false)
		return
	var tags: Array = []
	_auto_tag_nodes(panel, tags)
	h._assert_hud("crafting/auto — the waiting auto head wears ONE AUTO tag, on its row (%s)"
			% [tags.map(func(t): return t.get_meta(HudCraftingVocab.AUTO_TAG_META))],
		tags.size() == 1 and int(tags[0].get_meta(HudCraftingVocab.AUTO_TAG_META))
			== HudCraftingVocab.ORDER_HEAD_INDEX)
	var skip := _auto_meta_node(panel, HudCraftingVocab.AUTO_SKIP_META)
	var blocked := _by_meta(panel, HudCraftingVocab.ORDER_REASON_META, ORDER_HEAD) as Label
	h._assert_hud("crafting/auto — the Skip link sits under the red blocked line",
		skip != null and blocked != null and skip is Button
			and (skip as Button).text == HudCraftingVocab.AUTO_SKIP_LINK
			and (skip as Control).get_global_rect().position.y >= blocked.get_global_rect().end.y)
	var switch := _auto_meta_node(panel, HudCraftingVocab.BENCH_AUTO_SWITCH_META)
	h._assert_hud("crafting/auto — the switch reads ON",
		switch != null and bool(switch.get_meta(HudCraftingVocab.BENCH_AUTO_SWITCH_META)))
	await h._save("crafting_auto_waiting")

	# The two commands, as the socket would see them.
	var sent: Array = []
	var on_auto := func(p: Dictionary) -> void:
		sent.append(String(MAIN_SCRIPT.format_bench_auto(p).get("line", "")))
	var on_skip := func(p: Dictionary) -> void:
		sent.append(String(MAIN_SCRIPT.format_bench_auto_skip(p).get("line", "")))
	h._hud.bench_auto_requested.connect(on_auto)
	h._hud.bench_auto_skip_requested.connect(on_skip)
	await _press_control(switch as Control)
	panel = h._hud.crafting_panel().panel()
	await _press_control(_auto_meta_node(panel, HudCraftingVocab.AUTO_SKIP_META) as Control)
	h._hud.bench_auto_requested.disconnect(on_auto)
	h._hud.bench_auto_skip_requested.disconnect(on_skip)
	h._assert_hud("crafting/auto — a REAL press on the switch sends `bench_auto … off`, Skip sends `bench_auto_skip` (%s)" % [sent],
		sent == ["bench_auto %d %d off" % [faction, band_id], "bench_auto_skip %d %d" % [faction, band_id]])
	h._hud.close_crafting_panel()
	await h._settle()

	# An auto head that is NOT waiting shows no Skip; a player-queued waiting head shows none either.
	# The crew-only prompt: an auto head the sim could not staff ("No spare hands", `neutral`) is not
	# waiting in the server's eyes, so no Skip even though the row carries a reason.
	var crewless := _auto_waiting_band()
	var crewless_head: Dictionary = ((crewless["bench"] as Dictionary)["orders"] as Array)[0]
	crewless_head["blocked_reason"] = SPARE_HANDS_REASON
	crewless_head["blocked_severity"] = HudCraftingVocab.SEVERITY_NEUTRAL
	panel = await _auto_show(crewless)
	h._assert_hud("crafting/auto — an auto head with no spare hands shows no Skip",
		panel != null and _by_meta(panel, HudCraftingVocab.ORDER_REASON_META, ORDER_HEAD) != null
			and _auto_meta_node(panel, HudCraftingVocab.AUTO_SKIP_META) == null)
	var player_wait := _auto_waiting_band()
	((player_wait["bench"] as Dictionary)["orders"] as Array)[0]["auto"] = false
	panel = await _auto_show(player_wait)
	h._assert_hud("crafting/auto — a waiting head the PLAYER queued gets no Skip and no tag",
		panel != null and _auto_meta_node(panel, HudCraftingVocab.AUTO_SKIP_META) == null
			and _auto_meta_node(panel, HudCraftingVocab.AUTO_TAG_META) == null)
	var switch_off_band := _auto_waiting_band()
	(switch_off_band["bench"] as Dictionary)["auto"] = false
	panel = await _auto_show(switch_off_band)
	h._assert_hud("crafting/auto — Auto off hides the Skip link even on an auto-tagged head, and the switch reads OFF",
		panel != null and _auto_meta_node(panel, HudCraftingVocab.AUTO_SKIP_META) == null
			and not bool(_auto_meta_node(panel, HudCraftingVocab.BENCH_AUTO_SWITCH_META)
				.get_meta(HudCraftingVocab.BENCH_AUTO_SWITCH_META)))
	h._hud.close_crafting_panel()
	await h._settle()

	# (b) an auto order being worked, a skipped suggestion dimmed beneath.
	panel = await _auto_show(_auto_working_band())
	var skipped_note := _auto_meta_node(panel, HudCraftingVocab.AUTO_SKIPPED_NOTE_META)
	h._assert_hud("crafting/auto — the skipped clubs row says it was skipped, naming bone (%s)"
			% [(skipped_note as Label).text if skipped_note != null else "none"],
		skipped_note is Label and (skipped_note as Label).text == AUTO_SKIPPED_LINE
			and (skipped_note as Label).get_theme_color(FONT_COLOR_THEME_ITEM) == HudStyle.INK_FAINT)
	h._assert_hud("crafting/auto — …in place of its red shortfall line",
		_forecast_label(panel, HudCraftingVocab.SUGGESTION_SHORTFALL_META, AUTO_SKIPPED_ITEM) == null)
	var queue_button := _suggestion_queue_button(panel, AUTO_SKIPPED_ITEM)
	h._assert_hud("crafting/auto — …and its Queue stays live",
		queue_button != null and not queue_button.disabled)
	tags.clear()
	_auto_tag_nodes(panel, tags)
	h._assert_hud("crafting/auto — the worked auto order's AUTO tag rides its row",
		tags.size() == 1 and int(tags[0].get_meta(HudCraftingVocab.AUTO_TAG_META))
			== HudCraftingVocab.ORDER_HEAD_INDEX)
	h._assert_hud("crafting/auto — a worked bench shows no Skip link",
		_auto_meta_node(panel, HudCraftingVocab.AUTO_SKIP_META) == null)
	await h._save("crafting_auto_working")

	# A skipped item nothing is short of any more reads the free-bench line; a queued auto order
	# behind the worked one wears the tag on its ROW.
	var free_band := _auto_working_band()
	for offer_variant in free_band["craft_offers"]:
		var offer: Dictionary = offer_variant
		if String(offer.get("output_item_id", "")) == AUTO_SKIPPED_ITEM:
			offer["shortfalls"] = []
	var queued := _order("sled", QUEUE_WAITING_COUNT, 0, 0.0, false, "", "", {"auto": true})
	((free_band["bench"] as Dictionary)["orders"] as Array).append(queued)
	panel = await _auto_show(free_band)
	skipped_note = _auto_meta_node(panel, HudCraftingVocab.AUTO_SKIPPED_NOTE_META)
	h._assert_hud("crafting/auto — a skipped item with nothing short reads the free-bench line",
		skipped_note is Label and (skipped_note as Label).text == AUTO_FREE_LINE)
	tags.clear()
	_auto_tag_nodes(panel, tags)
	var row_tag := _queue_rows(panel)
	h._assert_hud("crafting/auto — a second auto order on a later ROW wears the tag too (%d tags)" % tags.size(),
		tags.size() == 2 and row_tag.size() == 4 and _auto_meta_node(row_tag[3], HudCraftingVocab.AUTO_TAG_META) != null)
	h._hud.close_crafting_panel()
	await h._settle()

	# (c) an idle bench with Auto on.
	panel = await _auto_show(_auto_idle_band())
	h._assert_hud("crafting/auto — an idle bench with Auto on reads `%s`" % HudCraftingVocab.AUTO_IDLE_SUB,
		panel != null and _label_with_text(panel, HudCraftingVocab.AUTO_IDLE_SUB) != null
			and _label_with_text(panel, HudCraftingVocab.BENCH_IDLE_SUB) == null)
	await h._save("crafting_auto_idle")
	h._hud.close_crafting_panel()
	await h._settle()

	# (c2) an idle bench, Auto on, the top suggestion cannot be queued: the sim's reason is the sub line.
	var waiting_idle := _auto_idle_band()
	(waiting_idle["bench"] as Dictionary)["auto_wait_reason"] = AUTO_WAIT_REASON
	panel = await _auto_show(waiting_idle)
	var wait_line := HudCraftingVocab.AUTO_WAIT_FORMAT % AUTO_WAIT_REASON
	h._assert_hud("crafting/auto — an idle bench with Auto waiting reads `%s`" % wait_line,
		panel != null and _label_with_text(panel, wait_line) != null
			and _label_with_text(panel, HudCraftingVocab.AUTO_IDLE_SUB) == null)
	await h._save("crafting_auto_wait_idle")
	h._hud.close_crafting_panel()
	await h._settle()

	# (c3) the same empty reason falls back to `nothing to make`.
	var empty_idle := _auto_idle_band()
	(empty_idle["bench"] as Dictionary)["auto_wait_reason"] = ""
	panel = await _auto_show(empty_idle)
	h._assert_hud("crafting/auto — an idle bench with Auto and no reason reads `%s`" % HudCraftingVocab.AUTO_IDLE_SUB,
		panel != null and _label_with_text(panel, HudCraftingVocab.AUTO_IDLE_SUB) != null)
	h._hud.close_crafting_panel()
	await h._settle()

	# (c4) a bench WITH orders and a waiting auto: the dim note under the header; none without a reason.
	var noted := _auto_working_band()
	(noted["bench"] as Dictionary)["auto_wait_reason"] = AUTO_WAIT_REASON
	panel = await _auto_show(noted)
	var wait_note := _auto_meta_node(panel, HudCraftingVocab.AUTO_WAIT_NOTE_META)
	h._assert_hud("crafting/auto — a bench with orders and a waiting auto carries the note `%s`" % wait_line,
		wait_note is Label and (wait_note as Label).text == wait_line)
	await h._save("crafting_auto_wait_note")
	h._hud.close_crafting_panel()
	await h._settle()
	panel = await _auto_show(_auto_working_band())
	h._assert_hud("crafting/auto — no reason, no note",
		_auto_meta_node(panel, HudCraftingVocab.AUTO_WAIT_NOTE_META) == null)
	h._hud.close_crafting_panel()
	await h._settle()

	# (c5) an order the sim could not crew prints the long neutral refusal in full on its row.
	var no_crew := _auto_waiting_band()
	var no_crew_head: Dictionary = ((no_crew["bench"] as Dictionary)["orders"] as Array)[0]
	no_crew_head["blocked_reason"] = EVERY_HAND_REASON
	no_crew_head["blocked_severity"] = HudCraftingVocab.SEVERITY_NEUTRAL
	panel = await _auto_show(no_crew)
	var sub_node := _by_meta(panel, HudCraftingVocab.ORDER_SUB_META, ORDER_HEAD)
	h._assert_hud("crafting/bench — an order with no crew reads `%s` (tooltip carries it whole)" % EVERY_HAND_REASON,
		sub_node is Label and (sub_node as Label).text.begins_with(EVERY_HAND_REASON)
			and (sub_node as Label).tooltip_text.begins_with(EVERY_HAND_REASON))
	await h._save("crafting_every_hand")
	h._hud.close_crafting_panel()
	await h._settle()

	# (d) an order lending hands to a hunting-by-need muster (`BenchOrderState.lentToHunt`): `n lent to the
	# hunt` closes its sub line. And the same bench lending nothing draws no such clause.
	var lending := _auto_working_band()
	((lending["bench"] as Dictionary)["orders"] as Array)[0]["lent_to_hunt"] = BENCH_LENT_HANDS
	(lending["bench"] as Dictionary)["lent_to_hunt"] = BENCH_LENT_HANDS
	panel = await _auto_show(lending)
	h._assert_hud("crafting/bench — an order lending %d hands ends its sub line `· %d lent to the hunt` (%s)"
			% [BENCH_LENT_HANDS, BENCH_LENT_HANDS, _sub_text(panel, 0) if panel != null else "no panel"],
		panel != null and _sub_text(panel, 0).ends_with(" · %d lent to the hunt" % BENCH_LENT_HANDS)
			and not _sub_text(panel, 1).contains("lent"))
	await h._save("crafting_bench_lent_to_hunt")
	h._hud.close_crafting_panel()
	await h._settle()
	panel = await _auto_show(_auto_working_band())
	h._assert_hud("crafting/bench — a bench lending nothing draws no lent clause",
		panel != null and not _sub_text(panel, 0).contains("lent"))
	await _build_queue_suggestion_states()

const BQ_POSITION := 1
const BQ_LINE := "2 builders, for (12, 7)"
const BQ_ONE_LINE := "1 builder, for (12, 7)"
## What the sim really publishes: a builder's gear always adds build work, so the queued-build
## suggestion carries a positive `work_per_turn` - the wording must win over `+X work a turn` anyway.
const BQ_WORK_PER_TURN := 0.5

func _bq_source(_position: int, builders: float = 2.0) -> Dictionary:
	return {"kind": HudCraftingVocab.SOURCE_KIND_BUILD, "job": "hunt", "target_x": 12,
		"target_y": 7, "fauna_id": "", "material": "", "missing_units": 2.0,
		"workers_without": builders, "work_per_turn": BQ_WORK_PER_TURN}

## A take-row suggestion first, then a Crook whose only shortage is a queued build, then a Sled that
## is short for a take AND a queued build (the mixed case keeps today's wording).
func _build_queue_band() -> Dictionary:
	var band := _crafting_band()
	band["craft_suggestions"] = [
		_suggestion("spears", SUGGEST_SPEARS_COUNT, 3.0, 0.0, [
			_source(HudCraftingVocab.SOURCE_KIND_TAKE, "hunt", 0, 0, "red_deer", "", 3.0, 3.0, 0.0)]),
		_suggestion("sled", SUGGEST_SLED_COUNT, 3.0, 0.0, [
			_source(HudCraftingVocab.SOURCE_KIND_TAKE, "hunt", 0, 0, "red_deer", "", 1.0, 1.0, 0.0),
			_bq_source(BQ_POSITION)]),
		_suggestion("crook", 2, 2.0, BQ_WORK_PER_TURN, [_bq_source(BQ_POSITION)]),
		_suggestion("hoes", 1, 1.0, BQ_WORK_PER_TURN, [_bq_source(BQ_POSITION, 1.0)]),
	]
	return band

func _consequence_of(panel: Node, item_id: String) -> String:
	var row := _auto_meta_value_node(panel, HudCraftingVocab.SUGGESTION_META, item_id)
	if row == null:
		return ""
	var texts := _label_texts(row)
	return String(texts[1]) if texts.size() > 1 else ""

func _auto_meta_value_node(node: Node, meta: String, value: Variant) -> Node:
	if node.has_meta(meta) and node.get_meta(meta) == value:
		return node
	for child in node.get_children():
		var found := _auto_meta_value_node(child, meta, value)
		if found != null:
			return found
	return null

func _build_queue_suggestion_states() -> void:
	var panel: CraftingPanel = await _auto_show(_build_queue_band())
	if panel == null:
		h._assert_hud("crafting/build-queue — the panel opens", false)
		return
	var line := _consequence_of(panel, "crook")
	h._assert_hud("crafting/build-queue — a queued-build-only suggestion names the build (%s)" % line,
		line == BQ_LINE)
	var mixed := _consequence_of(panel, "sled")
	h._assert_hud("crafting/build-queue — a mixed suggestion keeps the take wording (%s)" % mixed,
		mixed == "3 hunters without")
	var one := _consequence_of(panel, "hoes")
	h._assert_hud("crafting/build-queue — one builder reads singular (%s)" % one, one == BQ_ONE_LINE)
	await h._save("crafting_build_queue_suggestion")
	h._hud.close_crafting_panel()
	await h._settle()
	h._hud.close_crafting_panel()
	await h._settle()

func _forecast_label(node: Node, meta: String, value: Variant) -> Label:
	if node is Label and node.has_meta(meta) and node.get_meta(meta) == value:
		return node as Label
	for child in node.get_children():
		var found := _forecast_label(child, meta, value)
		if found != null:
			return found
	return null

func _reason_label(node: Node) -> Label:
	if node is Label and node.has_meta(HudCraftingVocab.ORDER_REASON_META):
		return node as Label
	for child in node.get_children():
		var found := _reason_label(child)
		if found != null:
			return found
	return null

## Every queue claim no picture can carry: one row per order at its published index (the first included —
## there is no separate well for it any more), each row's `made/count`, the `−` dead exactly at `made + 1`,
## no ↑ on the head, and the ✕ tooltips saying whether a set-aside pile is lost.
func _assert_the_queue_reads(panel: CraftingPanel) -> void:
	var rows := _queue_rows(panel)
	var indices: Array = []
	for row in rows:
		indices.append(int(row.get_meta(HudCraftingVocab.QUEUE_ROW_META)))
	h._assert_hud("crafting/queue — one row per order, each at its published index (%s)" % [indices],
		indices == [0, QUEUE_PAUSED_INDEX, QUEUE_WAITING_INDEX])
	if rows.size() != 3:
		return
	h._assert_hud("crafting/queue — each row reads made/count",
		_label_texts(rows[0]).has("%d/%d" % [QUEUE_HEAD_MADE, QUEUE_HEAD_COUNT])
			and _label_texts(rows[1]).has("%d/%d" % [0, QUEUE_PAUSED_COUNT])
			and _label_texts(rows[2]).has("%d/%d" % [0, QUEUE_WAITING_COUNT]))
	# `−` is live while the count can come down without finishing the order, and dead at `made + 1`.
	var head_minus := _queue_control(panel, HudCraftingVocab.ORDER_DECREMENT_META, 0)
	var waiting_minus := _queue_control(panel, HudCraftingVocab.ORDER_DECREMENT_META, QUEUE_WAITING_INDEX)
	h._assert_hud("crafting/queue — − is live above made + 1 and dead at it",
		head_minus != null and not head_minus.disabled
			and waiting_minus != null and waiting_minus.disabled)
	h._assert_hud("crafting/queue — the head has no ↑ and every other order has one",
		_queue_control(panel, HudCraftingVocab.ORDER_RAISE_META, 0) == null
			and _queue_control(panel, HudCraftingVocab.ORDER_RAISE_META, QUEUE_PAUSED_INDEX) != null
			and _queue_control(panel, HudCraftingVocab.ORDER_RAISE_META, QUEUE_WAITING_INDEX) != null)
	var head_remove := _queue_control(panel, HudCraftingVocab.ORDER_REMOVE_META, 0)
	var paused_remove := _queue_control(panel, HudCraftingVocab.ORDER_REMOVE_META, QUEUE_PAUSED_INDEX)
	var waiting_remove := _queue_control(panel, HudCraftingVocab.ORDER_REMOVE_META, QUEUE_WAITING_INDEX)
	h._assert_hud("crafting/queue — each ✕ says whether a set-aside pile is lost",
		head_remove != null and head_remove.tooltip_text == HudCraftingVocab.ORDER_REMOVE_TOOLTIP_DRAWN
			and paused_remove != null and paused_remove.tooltip_text == HudCraftingVocab.ORDER_REMOVE_TOOLTIP_DRAWN
			and waiting_remove != null
			and waiting_remove.tooltip_text == HudCraftingVocab.ORDER_REMOVE_TOOLTIP_UNDRAWN)

## The suggestion claims: published order, each row's two lines, the refused one's reason and dead
## button, the live ones' live buttons, and the sources on the hover.
func _assert_the_suggestions_read(panel: CraftingPanel) -> void:
	var rows := _suggestion_rows(panel)
	var order: Array = []
	for row in rows:
		order.append(String(row.get_meta(HudCraftingVocab.SUGGESTION_META)))
	h._assert_hud("crafting/suggest — one row per suggestion, in the sim's published order (%s)" % [order],
		order == ["clubs", "spears", "sled"])
	if rows.size() != 3:
		return
	var texts := [_label_texts(rows[0]), _label_texts(rows[1]), _label_texts(rows[2])]
	h._assert_hud("crafting/suggest — name ×count over ONE consequence line (%s)" % [texts],
		texts[0].has(SUGGEST_CLUBS_TITLE) and texts[0].has(SUGGEST_CLUBS_LINE)
			and texts[1].has(SUGGEST_SPEARS_TITLE) and texts[1].has(SUGGEST_SPEARS_LINE)
			and texts[2].has(SUGGEST_SLED_TITLE) and texts[2].has(SUGGEST_SLED_LINE))
	var clubs := _suggestion_queue_button(panel, "clubs")
	h._assert_hud("crafting/suggest — a KNOWN item short of material has a LIVE Queue and no refusal under it",
		clubs != null and not clubs.disabled and not texts[0].has("Short 6.9 bone"))
	var spears := _suggestion_queue_button(panel, "spears")
	var sled := _suggestion_queue_button(panel, "sled")
	h._assert_hud("crafting/suggest — a makeable item's Queue is live",
		spears != null and not spears.disabled and sled != null and not sled.disabled)
	h._assert_hud("crafting/suggest — the sources ride the row's hover, one line each (%s)"
			% [rows[1].tooltip_text],
		rows[1].tooltip_text == SUGGEST_SPEARS_TOOLTIP)
	h._assert_hud("crafting/suggest — the list opens the main column, above the bench",
		_is_above_the_bench(panel, rows[0]))

## Press `control` for real and return the command LINES `Main` would build from what the HUD emitted
## across every bench verb — so a press that sent the wrong verb, or two, is visible in one array.
func _lines_from(control: Control) -> Array:
	var lines: Array = []
	var on_enqueue := func(p: Dictionary) -> void:
		lines.append(String(MAIN_SCRIPT.format_bench_enqueue(p).get("line", "")))
	var on_count := func(p: Dictionary) -> void:
		lines.append(String(MAIN_SCRIPT.format_bench_order_count(p).get("line", "")))
	var on_remove := func(p: Dictionary) -> void:
		lines.append(String(MAIN_SCRIPT.format_bench_remove(p).get("line", "")))
	var on_raise := func(p: Dictionary) -> void:
		lines.append(String(MAIN_SCRIPT.format_bench_raise(p).get("line", "")))
	var on_rank := func(p: Dictionary) -> void:
		lines.append(String(MAIN_SCRIPT.format_bench_priority(p).get("line", "")))
	h._hud.bench_enqueue_requested.connect(on_enqueue)
	h._hud.bench_order_count_requested.connect(on_count)
	h._hud.bench_remove_requested.connect(on_remove)
	h._hud.bench_raise_requested.connect(on_raise)
	h._hud.bench_priority_requested.connect(on_rank)
	await _press_control(control)
	h._hud.bench_enqueue_requested.disconnect(on_enqueue)
	h._hud.bench_order_count_requested.disconnect(on_count)
	h._hud.bench_remove_requested.disconnect(on_remove)
	h._hud.bench_raise_requested.disconnect(on_raise)
	h._hud.bench_priority_requested.disconnect(on_rank)
	return lines

## Whether `node` sits ABOVE the bench well on screen — the suggestions open the main column.
func _is_above_the_bench(panel: CraftingPanel, node: Control) -> bool:
	var header := _by_meta(panel, HudCraftingVocab.BENCH_HEADER_META, true)
	return header is Control and node.get_global_rect().position.y < (header as Control).get_global_rect().position.y

func _queue_rows(node: Node) -> Array:
	var found: Array = []
	if node is Control and node.has_meta(HudCraftingVocab.QUEUE_ROW_META):
		found.append(node)
	for child in node.get_children():
		found.append_array(_queue_rows(child))
	return found

func _suggestion_rows(node: Node) -> Array:
	var found: Array = []
	if node is Control and node.has_meta(HudCraftingVocab.SUGGESTION_META):
		found.append(node)
	for child in node.get_children():
		found.append_array(_suggestion_rows(child))
	return found

## One queue control by its meta and the ORDER INDEX it is valued with; `null` when not drawn.
func _queue_control(node: Node, meta: String, index: int) -> Button:
	if node is Button and node.has_meta(meta) and int(node.get_meta(meta)) == index:
		return node as Button
	for child in node.get_children():
		var found := _queue_control(child, meta, index)
		if found != null:
			return found
	return null

func _suggestion_queue_button(node: Node, item_id: String) -> Button:
	if node is Button and String(node.get_meta(HudCraftingVocab.SUGGESTION_QUEUE_META, "")) == item_id:
		return node as Button
	for child in node.get_children():
		var found := _suggestion_queue_button(child, item_id)
		if found != null:
			return found
	return null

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

## **THE SUGGESTED RECIPE IS WHAT A ROW WOULD BE MADE AT; THE CELL IS WHAT THE BAND HAS.** A band that
## can knap flint but still carries plain clubs is the shape in which the two disagree — the Clubs row
## suggests its `Stone` recipe (flint) over four plain clubs. The cell renders count and grade and no
## tier word; which tier the band holds is the recipe popup's `ownedAtTier` column to say.
func _two_tier_states() -> void:
	h._hud.update_band_alerts([_two_tier_band()])
	h._hud.open_crafting_panel(_two_tier_band())
	await h._settle()
	_assert_owned_cell_reads_what_the_band_has()
	_assert_no_tier_word_reaches_a_cell(_two_tier_equipment_batches(), "two-tier")
	await h._save("crafting_panel_two_tiers")

	await _assert_folding_a_head_hides_only_its_own_rows()

	h._hud.close_crafting_panel()
	await h._settle()

## **A MATERIAL ROW REPORTS THE BAND'S TOTAL OF IT, AND THE YIELD SITS WITH THE COST.** Four claims,
## three of them halves of a pair, because every one-sided version passes on a panel that lost the
## join entirely:
##
## - **The pile as ONE total, summed across the batches** — asserted as the cell's whole contents, so
##   a cell that kept the rail's per-batch lines or its rating chips fails here rather than passing on
##   the presence of a number. Paired with the row the band banks NONE of, which is what says the cell
##   joined on the material rather than printing amounts unconditionally.
## - **It is an AMOUNT, not a count** — nothing in the cell begins with `×`. A cell reaching for the
##   equipment column's format renders 9.3 as `×9`, which is the specific defect a material measured
##   rather than counted invites, and it is named separately so the failure says which mistake it was.
## - **The yield is in the COST cell and NOT in the Owned cell** — asserted as both, since a panel that
##   never moved it satisfies the first and one that simply dropped it satisfies the second.
func _assert_a_stock_row_reads_its_pile_and_its_yield() -> void:
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting — the stock-row panel is open", false)
		return
	var cordage := _owned_cell_texts(panel, "Cordage")
	var held := HudCraftingVocab.BATCH_AMOUNT_FORMAT % (STOCK_CORDAGE_STOUT + STOCK_CORDAGE_SLACK)
	h._assert_hud("crafting — a material row reports the band's whole pile of it, %s + %s = %s (%s)"
			% [HudCraftingVocab.BATCH_AMOUNT_FORMAT % STOCK_CORDAGE_STOUT,
				HudCraftingVocab.BATCH_AMOUNT_FORMAT % STOCK_CORDAGE_SLACK, held, cordage],
		cordage == [held])
	# …and it is an AMOUNT: the equipment column's `×n` would render this pile as `×9`.
	h._assert_hud("crafting — …as an amount and not a count, so nothing in the cell counts (%s)"
			% [cordage],
		_count_starting_with(cordage, HudCraftingVocab.OWNED_COUNT_FORMAT.substr(0, 1)) == 0)
	# **THE YIELD MOVED TO THE COST CELL, AND LEFT THE OWNED ONE.** Both halves: a panel that never
	# moved it passes the first, and one that dropped it on the floor passes the second.
	var yielded := HudCraftingVocab.COST_YIELD_FORMAT % [
		str(int(STOCK_CORDAGE_YIELD)), "cordage"]
	var row := _ledger_row(panel, "Cordage")
	h._assert_hud("crafting — a pass's yield closes the rebuild-costs cell (%s)" % [yielded],
		row != null and _label_texts(row).has(yielded))
	h._assert_hud("crafting — …and no arrow is left in the Owned cell (%s)" % [cordage],
		_count_starting_with(cordage, "→") == 0)

# ---- the material-only row's two sentences -------------------------------------------------------

## The row names the claim below is made on. The stock row is the ONE material-only recipe in the
## fixture book; `Baskets` is the equipment row that shares its bench material and its missing tool,
## which is what makes the pair an A/B on the grade rather than on the wording; `Loom` is a bench tool,
## the third `group` and the one whose second line the stock format must not have disturbed.
const STOCK_ROW_NAME := "Cordage"
const KIT_ROW_NAME := "Baskets"
const TOOL_ROW_NAME := "Loom"

## **EVERY EXPECTED SENTENCE IS SPELLED OUT, never recomposed through `HudCraftingVocab`.** A claim
## built from the format under test can only agree with itself — the harness rule
## `_assert_horizon_floor_is_the_whole_trip` records — and here it would be worse than usual: the
## retired wording is the whole point of the negative, so composing it from the LIVE const would make
## it un-nameable the moment the const changes, which is exactly the change being guarded.
const STOCK_ROLE_LINE := "Weaving · worst strong spent first"
## ⛔ **THE DEAD CLAIM, KEPT AS A LITERAL SO IT CAN BE DENIED BY NAME.** The row read
## `Weaving · quality from strong` (shipped: `Tanning · quality from suppleness`) and no quality of a
## material-only recipe's output comes from its input's axis — `MaterialBatch` has no grade field and
## `RecipeDef::grade_for` resolves none, so every set of hurdles carries the recipe's own
## `stoutness 0.6 / span 0.6` whatever hide went in. The axis survives on the line because `reads`
## ALSO picks which batches are spent, worst-first (`systems/crafting.rs::spend_axis`).
const RETIRED_STOCK_ROLE_LINE := "Weaving · quality from strong"
## The word the retired sentence turned on, denied over the whole row rather than over that one
## string: a rewording that kept the quality claim in other words is the same lie.
const RETIRED_QUALITY_WORD := "quality"
## The two refusals, which are the sim's half of the same A/B and arrive on the wire resolved. They
## share every word up to the tail, so the tail is the only thing the pair can be reading.
const STOCK_REASON := "Reed, no loom"
const KIT_REASON := "Reed, no loom → fair"
## The bench tool's own second line, untouched by any of this — `materials[].tool_item_id` names the
## loom as fibre's tool, so the row states the material it stretches.
const TOOL_ROLE_LINE := "Bench tool — fibre"
const TOOL_ROLE_LINE_LINE := "Bench tool — fibre and cordage"

## **A MATERIAL-ONLY ROW STATES A SPEND ORDER; THE EQUIPMENT ROW BESIDE IT STILL STATES A GRADE.**
## Reported from play against the shipped `hurdles` row, which said `Hide, no tanning frame → poor`
## under a second line reading `Tanning · quality from suppleness` — and neither the arrow nor the
## quality was ever true of it. A grade is a property of EQUIPMENT: it is stamped on an equipment
## batch and read back off it, while a `MaterialBatch` carries its own `characteristics` and has
## nowhere to put one, so `RecipeDef::grade_for` resolves nothing here and `outputGrade` publishes
## `""`.
##
## **EVERY CLAIM IS AN EQUALITY, and that is not fussiness** — the whole defect was a sentence that
## was individually plausible, so `contains` would have passed on it. The one exception is the
## `quality` negative, which is deliberately looser than the retired string it backs up: a rewording
## that kept the claim in other words is the same lie.
##
## **AND EVERY CLAIM IS HALF OF A PAIR**, because a one-sided one passes on a panel that lost the
## thing entirely:
##
## - The stock row's second line reads the spend-order sentence **and** the retired quality one is
##   nowhere in the panel. The first alone passes on a panel printing both; the second alone on a
##   panel that dropped line two from every stock row.
## - The stock row's refusal has no `→ grade` tail **and** the KIT row's — same bench material, same
##   missing loom, so the two differ in the tail and in nothing else — still has one. Without the
##   second, the fix is indistinguishable from a build that stripped grade words everywhere.
## - The TOOL row still names the material it bounds, which is the third `group` and says the stock
##   branch's edit did not reach the ones beside it.
func _assert_a_material_row_states_a_spend_order_not_a_grade() -> void:
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting — the spend-order panel is open", false)
		return
	var stock_row := _ledger_row(panel, STOCK_ROW_NAME)
	var kit_row := _ledger_row(panel, KIT_ROW_NAME)
	var tool_row := _ledger_row(panel, TOOL_ROW_NAME)
	if stock_row == null or kit_row == null or tool_row == null:
		h._assert_hud("crafting — the ledger carries a stock, a kit and a tool row", false)
		return
	var stock_texts := _label_texts(stock_row)
	h._assert_hud("crafting — a material row's second line states the SPEND ORDER (%s) — got %s"
			% [STOCK_ROLE_LINE, stock_texts],
		stock_texts.has(STOCK_ROLE_LINE))
	h._assert_hud("crafting — …and the retired quality claim (%s) is nowhere in the panel"
			% [RETIRED_STOCK_ROLE_LINE],
		not _label_texts(panel).has(RETIRED_STOCK_ROLE_LINE))
	h._assert_hud("crafting — …and the word `%s` appears nowhere on that row (%s)"
			% [RETIRED_QUALITY_WORD, stock_texts],
		_count_containing_ci(stock_texts, RETIRED_QUALITY_WORD) == 0)
	h._assert_hud("crafting — a material row's refusal carries no grade tail (%s) — got %s"
			% [STOCK_REASON, stock_texts],
		stock_texts.has(STOCK_REASON))
	# **THE VACUITY GUARD.** Same material, same absent loom, one word of difference — so a build that
	# stripped grade language everywhere fails HERE while every claim above stays green.
	var kit_texts := _label_texts(kit_row)
	h._assert_hud("crafting — …while an EQUIPMENT row's refusal still names the grade (%s) — got %s"
			% [KIT_REASON, kit_texts],
		kit_texts.has(KIT_REASON))
	var tool_texts := _label_texts(tool_row)
	h._assert_hud("crafting — …and a bench tool still names the material it bounds (%s) — got %s"
			% [TOOL_ROLE_LINE, tool_texts],
		tool_texts.has(TOOL_ROLE_LINE))

## How many of `texts` contain `needle`, case-insensitively — a COUNT rather than a bool so a failure
## says how many lines leaked the word rather than only that one did.
func _count_containing_ci(texts: Array, needle: String) -> int:
	var found := 0
	var wanted := needle.to_lower()
	for text in texts:
		if String(text).to_lower().contains(wanted):
			found += 1
	return found

## **THE OTHER HALF OF THE PILE CLAIM, PNG-LESS: a material the band banks NONE of says so.** Without
## it every claim in `_assert_a_stock_row_reads_its_pile_and_its_yield` is satisfied by a cell that
## prints amounts for whatever row it is handed, and with a second stock RECIPE it would be satisfied
## by a fixture — so the pairing is made by emptying the STORE under the same recipe instead. It earns
## no frame twice over: the picture is one chip, and a second stock row in the ledger would put the
## `crafting_panel_band_dock_collapsed` state (which stages the ledger FITTING its room) one row over
## the line it exists to sit under.
func _assert_a_material_the_band_lacks_says_so() -> void:
	var emptied := _crafting_band()
	emptied["material_batches"] = []
	h._hud.update_band_alerts([emptied])
	h._hud.open_crafting_panel(emptied)
	await h._settle()
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting — the emptied-store panel is open", false)
		return
	var cordage := _owned_cell_texts(panel, "Cordage")
	h._assert_hud("crafting — a material the band holds none of says so in the ledger's one "
			+ "none-wording, rather than 0.0 (%s)" % [cordage],
		cordage == [HudCraftingVocab.OWNED_NONE])
	# …and the row still states what a pass would YIELD, which is the fact the cost cell now owns: an
	# empty store is a reason to make the thing, so the arrow must survive having nothing to report.
	var row := _ledger_row(panel, "Cordage")
	h._assert_hud("crafting — …while the cost cell still names the yield on an empty store",
		row != null and _label_texts(row).has(
			HudCraftingVocab.COST_YIELD_FORMAT % [str(int(STOCK_CORDAGE_YIELD)), "cordage"]))

## **THE GRADE LINES AS A PAIR, AND NOTHING ELSE IN THE CELL.** "Two lines" is satisfied by a cell that
## lists every batch, so the single-grade row is asserted beside it. Which tier the band holds is the
## recipe popup's per-tier Owned column (`_popup_states`), never the cell's.
func _assert_owned_cell_reads_what_the_band_has() -> void:
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting — the two-tier panel is open", false)
		return
	# Two grades ⇒ two lines, best first, with the two `good` batches summed into one — wear is what
	# separates them and wear is not this panel's fact.
	var spears := _owned_cell_texts(panel, "Spears")
	h._assert_hud("crafting — an item owned at two grades renders a line each (%s)" % [spears],
		spears.has(HudCraftingVocab.OWNED_COUNT_FORMAT % TWO_TIER_SPEARS_EXCELLENT)
			and spears.has("excellent")
			and spears.has(HudCraftingVocab.OWNED_COUNT_FORMAT
				% (TWO_TIER_SPEARS_GOOD_A + TWO_TIER_SPEARS_GOOD_B))
			and spears.has("good"))
	# …and the single-grade row renders exactly ONE, which is what says the cell groups by grade rather
	# than listing every batch it was handed.
	var clubs := _owned_cell_texts(panel, "Clubs")
	h._assert_hud("crafting — …while a single-grade item renders exactly one (%s)" % [clubs],
		_count_matching(clubs, HudCraftingVocab.OWNED_COUNT_FORMAT % TWO_TIER_CLUBS_POOR) == 1
			and _count_starting_with(clubs, "×") == 1)
	# **THE CELL IS COUNT AND GRADE, AND NOTHING ELSE.** Asked as "everything that is not a count or a
	# legend word", so a line composed client-side — a tier word, a sentence — fails it.
	h._assert_hud("crafting — an Owned cell carries nothing beside its grades (%s)"
			% [_non_grade_texts(spears)],
		_non_grade_texts(spears).is_empty())

## **NO TIER WORD REACHES AN OWNED CELL AT ALL.** Scoped to the Owned CELLS rather than to the ledger,
## because the popup and the picker name a recipe's tier by design and a panel-wide scan cannot tell
## those apart from a cell. Non-vacuous by construction, and the precondition says so: every batch the
## band owns publishes a `tier_id`, so a tier word sits one field away from every cell asserted about.
## Asked of whichever band is open, `batches` being that band's own. Its positive half is the recipe
## popup's per-tier Owned column (`_popup_states`).
func _assert_no_tier_word_reaches_a_cell(batches: Array, which: String) -> void:
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting — the tier-word panel is open (%s)" % which, false)
		return
	var cells := _all_owned_cell_texts(panel)
	h._assert_hud("crafting — precondition: the %s fixture publishes tier ids" % which,
		_batches_carrying_a_tier(batches) > 0 and not cells.is_empty())
	var leaked_words: Array = []
	for text_variant in cells:
		var text := String(text_variant)
		for word in TIER_WORDS:
			if text.to_lower().contains(word):
				leaked_words.append(text)
	h._assert_hud("crafting — no Owned cell carries any tier word (%s: %s)" % [which, leaked_words],
		leaked_words.is_empty())

## **FOLDING A HEAD HIDES ITS OWN ROWS AND NOTHING ELSE, AND THE HEAD STAYS.** Both halves, and the
## reverse toggle: a panel that hid the whole table satisfies the first alone, and one that never
## restored the rows satisfies the pair on the way down.
func _assert_folding_a_head_hides_only_its_own_rows() -> void:
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	var head := _group_head(panel, HEAD_KIT) if panel != null else null
	if panel == null or head == null:
		h._assert_hud("crafting — the two-tier panel offers a %s head" % HEAD_KIT, false)
		return
	h._assert_hud("crafting — precondition: both groups render their rows open",
		_label_texts(panel).has("Clubs") and _label_texts(panel).has("Loom"))

	head.pressed.emit()
	await h._settle()
	var folded := _label_texts(panel)
	h._assert_hud("crafting — folding a head hides ITS rows (%s under %s)" % ["Clubs", HEAD_KIT],
		not folded.has("Clubs") and not folded.has("Spears") and not folded.has("Traps"))
	h._assert_hud("crafting — …while another group's rows stay visible (%s under %s)"
			% ["Loom", HEAD_TOOLS],
		folded.has("Loom"))
	h._assert_hud("crafting — …and the folded head itself remains, dimmed and carrying its caret",
		folded.has(_head_face(HEAD_KIT, true)))
	await h._save("crafting_panel_group_folded")

	var reopen := _group_head(panel, HEAD_KIT)
	if reopen == null:
		h._assert_hud("crafting — the folded head is still pressable", false)
		return
	reopen.pressed.emit()
	await h._settle()
	var reopened := _label_texts(panel)
	h._assert_hud("crafting — unfolding it brings its rows back",
		reopened.has("Clubs") and reopened.has("Spears") and reopened.has("Traps"))

# ---- state 14: THE BENCH THAT IS STOPPED ---------------------------------------------------------

# ---- state 15: THE BENCH THAT IS STOPPED FOR THE OTHER REASON ------------------------------------

# ---- assertions ---------------------------------------------------------------------------------

## **THE CLAIMS NO PICTURE CAN CARRY.** A ledger sorted the wrong way, a refusal re-derived into
## "cannot craft", or a tier chip that moved with the life bar all render as perfectly plausible
## frames; what separates them is the ORDER of the rows and the exact strings in them.
func _assert_panel_renders() -> void:
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	h._assert_hud("crafting — the panel is open", panel != null and panel.is_open())
	if panel == null:
		return
	var texts := _label_texts(panel)
	# The refusal is rendered VERBATIM, with its number. "Short 6.9 bone", never "cannot craft".
	h._assert_hud("crafting — a refusal names its number",
		texts.has("Short 6.9 bone") and not texts.has("cannot craft"))
	# …and the shrug reads differently from the shortage, which is the whole reason the reason is
	# published rather than derived from `available`.
	h._assert_hud("crafting — the shrug is its own string", texts.has("Not needed yet"))
	# **OWNERSHIP IS STATED AND CONDITION IS NOT — and the two claims are a PAIR.** The condition
	# readout has one home (the Band panel's role cards), so no `life` wording may reach this table;
	# but a table that had also stopped saying whether the band OWNS the thing would satisfy that
	# negative on its own, and the Owned cell is what has to carry the ownership reading alone.
	#
	# **ONE CONSEQUENCE WORDING, FOR EVERY GROUP.** This asserted a PAIR — `Bare hands` on a kit and
	# `Not made` on a tool — and the kit half was nonsense under a column head reading `Owned`: it told
	# the player they owned their own hands. The assertion could not catch it, because it only ever
	# checked that both strings were drawn somewhere. The wording is now single, and the kit/tool
	# distinction lives in the chip's ink instead, which this text-only sweep cannot see.
	h._assert_hud("crafting — owning none reads Not made, on a kit and a tool alike",
		texts.has(HudCraftingVocab.OWNED_NONE))
	h._assert_hud("crafting — no condition wording reaches the ledger",
		_missing_from(texts, RETIRED_CONDITION_WORDINGS) == RETIRED_CONDITION_WORDINGS.size())
	# The ledger is FOUR columns — Item · Owned · Rebuild costs · action — and the action head is blank
	# by design, so the three named ones are what the claim can name.
	h._assert_hud("crafting — the ledger heads its four columns",
		texts.has(HudCraftingVocab.LEDGER_COLUMN_ITEM.to_upper())
			and texts.has(HudCraftingVocab.LEDGER_COLUMN_OWNED.to_upper())
			and texts.has(HudCraftingVocab.LEDGER_COLUMN_COST.to_upper()))
	# **THE THREE SECTIONS ARE THE THREE GROUPS** — `Gear`, `Bench tools`, `Materials`, all carrying the
	# open caret.
	h._assert_hud("crafting — the three group heads read as one foldable family",
		texts.has(_head_face(HEAD_KIT, false)) and texts.has(_head_face(HEAD_TOOLS, false))
			and texts.has(_head_face(HEAD_MATERIALS, false)))
	# **THE RUNNING ROW'S MAKE STAYS LIVE** — the bench holds a queue, so another press is another
	# order. It was spent (*On the bench*) while the bench held one job; a Make still dead here would be
	# that rule surviving the queue.
	var running_make := _make_button(panel, "baskets")
	h._assert_hud("crafting — the running row's Make stays live, another press being another order",
		running_make != null and not running_make.disabled
			and running_make.text == HudCraftingVocab.MAKE_LABEL)
	# Sorted by urgency: the worn-out kit leads its group and the untouched one trails it.
	var worn := _index_of(texts, "Wayfinding gear")
	var untouched := _index_of(texts, "Traps")
	h._assert_hud("crafting — worn first, untouched last",
		worn >= 0 and untouched > worn)
	# The rail carries a craft track per material group, at the sim's own spelling of the craft.
	h._assert_hud("crafting — the rail carries its craft tracks",
		_has_prefix(texts, "▰▰▰▰▰ Weaving") and _has_prefix(texts, "▰▰▱▱▱ Tanning"))
	# **THE SHRUG IS DIMMED AND NOTHING ELSE IS** — asserted as a PAIR, because a panel that dimmed
	# every neutral row would satisfy the first half alone and take a sled at 42 turns left down with
	# it. That over-dimming is exactly what shipped in the first cut of this panel.
	var untouched_alpha := _row_alpha(panel, "Traps")
	var used_alpha := _row_alpha(panel, "Sled")
	h._assert_hud("crafting — the untouched row is dimmed and the used one is not",
		untouched_alpha >= 0.0 and untouched_alpha < 1.0 and is_equal_approx(used_alpha, 1.0))
	# **…AND THE SHRUG DIMS THE ROW'S INFORMATION, NEVER ITS CONTROL.** A LIVE Make on the untouched
	# row must render at full strength — a faded button reads as a disabled one, which is how a
	# player read an untouched Hoes row as unmakeable. Asserted as a PAIR on the SAME row: the button's
	# alpha is the modulate product up the whole tree, so a dim on the row or any ancestor fails it,
	# and the reason beside it still dims, so a fix that simply dropped the shrug passes neither half.
	var shrug_button := _row_make_button(panel, "Traps")
	var shrug_reason := _label_with_text(panel, "Not needed yet")
	h._assert_hud("crafting — the shrug row's Make is live and full-strength while its reason dims"
			+ " (button %.2f, reason %.2f)" % [_effective_alpha(shrug_button),
				_effective_alpha(shrug_reason)],
		shrug_button != null and not shrug_button.disabled
			and is_equal_approx(_effective_alpha(shrug_button), 1.0)
			and shrug_reason != null and _effective_alpha(shrug_reason) < 1.0)
	_assert_no_control_on_the_row_is_dimmed(panel, "Traps", 1)
	_assert_the_bench_reads(panel)
	# The reading state 4 measures its own against: nothing is docked here, so this is the tallest the
	# card ever wants to be.
	_unreserved_card_height = panel.size.y

## **THE THREE-ORDER BENCH, CLAIM BY CLAIM** (#873). Every expectation is spelled out from this chapter's
## own constants rather than composed through the panel's formats, an expectation borrowed from the code
## under test agreeing only with itself.
##
## **Why this fixture discriminates:** the baskets' two items in flight make the progress denominator 12
## (not 6) and the estimate `ceil((12 − 3) / 4)` = 3 turns, where a panel dividing by ONE item's work
## would say 2; the spears order is bare-handed at 0.5 a turn, so a panel multiplying its crew by
## anything of its own would not read 10 turns; and the sled's refusal is `neutral`, so a panel tinting
## every refusal the alarm ink would be caught.
func _assert_the_bench_reads(panel: CraftingPanel) -> void:
	var band: Dictionary = _crafting_band()
	var spare: int = h._hud._band_labor.people_idle(band)
	h._assert_hud("crafting/bench — the header says 2 of 3 orders run, the sim's 3 crafters and the band's %d spare"
			% spare,
		_by_meta(panel, HudCraftingVocab.BENCH_HEADER_META, true) is Label
			and (_by_meta(panel, HudCraftingVocab.BENCH_HEADER_META, true) as Label).text
				== "2 of 3 orders running · 3 crafters · %d spare" % spare)
	h._assert_hud("crafting/bench — the bench-wide Crafters stepper is gone",
		not _label_texts(panel).has("CRAFTERS"))
	# The three rows are named by what the sim published and carry their own Priority link.
	var names: Array = []
	for index in 3:
		var name_label := _by_meta(panel, HudCraftingVocab.ORDER_NAME_META, index)
		names.append((name_label as Label).text if name_label is Label else "")
	h._assert_hud("crafting/bench — each order is a row under its published name (%s)" % str(names),
		names == [BENCH_TWO_RECIPE_NAME, QUEUE_PAUSED_NAME, QUEUE_WAITING_NAME])
	var priorities: Array = []
	for index in 3:
		var link := _by_meta(panel, HudCraftingVocab.ORDER_PRIORITY_LINK_META, index)
		priorities.append((link as Button).text if link is Button else "")
	h._assert_hud("crafting/bench — every row carries its own Priority link (%s)" % str(priorities),
		priorities == ["Priority: High", "Priority: Normal", "Priority: Normal"])
	var high_link := _by_meta(panel, HudCraftingVocab.ORDER_PRIORITY_LINK_META, 0)
	var normal_link := _by_meta(panel, HudCraftingVocab.ORDER_PRIORITY_LINK_META, 1)
	h._assert_hud("crafting/bench — a High order's Priority hover says what High does, beside the general hint",
		high_link is Button and (high_link as Button).tooltip_text.contains(HudCraftingVocab.ORDER_PRIORITY_HIGH_TIP)
			and (high_link as Button).tooltip_text.contains(HudWorkVocab.WORK_PRIORITY_HINT))
	h._assert_hud("crafting/bench — a Normal order's Priority hover does not claim the High effect",
		normal_link is Button and not (normal_link as Button).tooltip_text.contains(HudCraftingVocab.ORDER_PRIORITY_HIGH_TIP))
	# The sub line: the grade, the finish estimate over the order's whole work, what it set aside.
	h._assert_hud("crafting/bench — the baskets' sub line is `good · done in ≈3 turns · 2.2 set aside`",
		_sub_text(panel, 0) == "good · done in ≈3 turns · 2.2 set aside")
	h._assert_hud("crafting/bench — the by-hand spears' is `fair · done in ≈10 turns · 1 set aside`",
		_sub_text(panel, 1) == "fair · done in ≈10 turns · 1 set aside")
	var sled_sub := _by_meta(panel, HudCraftingVocab.ORDER_SUB_META, 2)
	h._assert_hud("crafting/bench — the sled says it has no spare hands, in the quiet ink, not the alarm",
		sled_sub is Label and (sled_sub as Label).text == SPARE_HANDS_REASON
			and (sled_sub as Label).get_theme_color("font_color") == HudCraftingVocab.REASON_COLOR_QUIET
			and (sled_sub as Label).get_theme_color("font_color") != HudStyle.DANGER)
	# The crew bar is the work strip's own: at the tool, by hand, and the room left under the cap.
	h._assert_hud("crafting/bench — the baskets' crew is 2 at the loom, no room left",
		_crew_marks(panel, 0) == {"keepers": 0, "builders": 0, "kitted": BENCH_CREW, "bare": 0, "room": 0})
	h._assert_hud("crafting/bench — the spears' crew is 1 by hand with 1 seat of room",
		_crew_marks(panel, 1) == {"keepers": 0, "builders": 0, "kitted": 0, "bare": 1, "room": 1})
	h._assert_hud("crafting/bench — the unstaffed sled is all room",
		_crew_marks(panel, 2) == {"keepers": 0, "builders": 0, "kitted": 0, "bare": 0, "room": 1})
	var baskets_bar := _by_meta(panel, HudCraftingVocab.ORDER_CREW_BAR_META, 0)
	h._assert_hud("crafting/bench — the crew bar's hover is the work strip's sentence (%s)"
			% [(baskets_bar as Control).tooltip_text if baskets_bar is Control else "no bar"],
		baskets_bar is Control and (baskets_bar as Control).tooltip_text == "2 with loom")
	# The progress bar's face carries no figures; its tooltip carries them over the order's WHOLE work.
	var progress_bar := _by_meta(panel, HudCraftingVocab.ORDER_PROGRESS_META, 0)
	h._assert_hud("crafting/bench — the progress tooltip holds the work, rate and lesson (%s)"
			% [(progress_bar as Control).tooltip_text if progress_bar is Control else "no bar"],
		progress_bar is Control and (progress_bar as Control).tooltip_text.begins_with(
			"3.0 of 12 work · +4.0/turn · Teaching Weaving"))
	# One line in the rail for what is set aside, its split in the tooltip.
	var aside := _by_meta(panel, HudCraftingVocab.RAIL_SET_ASIDE_META, null)
	h._assert_hud("crafting/bench — the rail says `2.2 set aside for the bench`, split by material on hover",
		aside is Label and (aside as Label).text == "2.2 set aside for the bench"
			and (aside as Label).tooltip_text == "fibre 2 · hide 0.2")
	# …and nothing else the retired model drew survives: no per-order ✕-by-well, no Made caption.
	h._assert_hud("crafting/bench — the single-worked-order well's `MADE` caption is gone",
		not _label_texts(panel).has("MADE"))

func _sub_text(panel: Node, index: int) -> String:
	var node := _by_meta(panel, HudCraftingVocab.ORDER_SUB_META, index)
	return (node as Label).text if node is Label else ""

## The work-strip crew bar's `{keepers, builders, kitted, bare, room}` on order `index`'s row.
func _crew_marks(panel: Node, index: int) -> Dictionary:
	var bar := _by_meta(panel, HudCraftingVocab.ORDER_CREW_BAR_META, index)
	if bar == null:
		return {}
	return bar.get_meta(HudWorkVocab.CREW_SPLIT_META)


## **THE CARD IS BOUNDED BY THE ROOM, NOT BY THE WINDOW.** `LayoutRoot` is the node the reserved-edge
## registry insets, so it IS the room the map and the rest of the HUD are drawn in; a card that fits
## inside it cannot be drawn over a docked panel. Asserted on the RECT rather than on the height
## alone, because the placement and the fit are two different pieces of arithmetic and either can
## strand the card outside a room the other sized it for.
##
## **The "it got shorter" claim is the vacuity guard.** Every rect test here passes trivially on a
## fixture whose ledger already fitted, so the fixture has to be one the bound actually bites: the
## same band as state 1, against a room 360px shorter.
func _assert_card_fits_the_reserved_room() -> void:
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting — the reserved-room panel is open", false)
		return
	var room: Rect2 = h._hud.layout_root.get_global_rect()
	var card: Rect2 = panel.get_global_rect()
	h._assert_hud("crafting — the card is shorter once an edge is reserved",
		_unreserved_card_height > 0.0 and card.size.y < _unreserved_card_height)
	h._assert_hud("crafting — the card's top clears the reserved room's top",
		card.position.y >= room.position.y)
	h._assert_hud("crafting — the card's bottom clears the reserved room's bottom",
		card.end.y <= room.end.y)
	h._assert_hud("crafting — the card sits inside the reserved room horizontally",
		card.position.x >= room.position.x and card.end.x <= room.end.x)
	# The scroll is what pays for the shorter card: the ledger did not fit, so it scrolls INTERNALLY
	# rather than the card growing past the room. Without this the bound could be "fits" by dropping
	# rows.
	h._assert_hud("crafting — the ledger scrolls inside the bounded card",
		_scroll_is_live(panel))

## **THE REPORTED COLLISION, JUDGED AS TWO RECTS.** The bar is a `CanvasLayer` above the HUD's, so a
## card drawn into its band is not merely adjacent to it — the card's header is UNDER it, which is
## exactly what a screenshot shows and what no reading of the card's own size can. Asked of the
## global rects for that reason.
##
## **Three claims, and the first two are what stop the third being decorative.** A card centred in a
## tall room clears a top bar for free, so the state proves the collision was live (`_barless_card_top`
## sat inside the bar's band) and that the two share a horizontal band at all, before claiming the
## card now clears it. Remove the room's overlay inset and the third fails while the first two stay
## green — which is the shape a vacuity guard has to have.
func _assert_card_clears_the_event_bar(bar: EventDockPanel) -> void:
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null or bar._root == null:
		h._assert_hud("crafting — the event-bar panel is open over a live bar", false)
		return
	var card: Rect2 = panel.get_global_rect()
	var strip: Rect2 = bar._root.get_global_rect()
	h._assert_hud("crafting — the bar draws where the card WAS (card top %.0f vs bar %.0f..%.0f)"
			% [_barless_card_top, strip.position.y, strip.end.y],
		_barless_card_top > 0.0 and _barless_card_top < strip.end.y)
	h._assert_hud("crafting — the card and the bar share a horizontal band (card %.0f..%.0f vs bar %.0f..%.0f)"
			% [card.position.x, card.end.x, strip.position.x, strip.end.x],
		card.position.x < strip.end.x and strip.position.x < card.end.x)
	h._assert_hud("crafting — the card's top clears the event bar's bottom (card top %.0f vs bar bottom %.0f)"
			% [card.position.y, strip.end.y],
		card.position.y >= strip.end.y)

## Whether the panel's own `ScrollContainer` is scrolling — `fit_to_content` turns it on exactly when
## the content did not fit the room it was given.
func _scroll_is_live(node: Node) -> bool:
	var scroll := _ledger_scroll(node)
	return scroll != null and scroll.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED

## The panel's one `ScrollContainer`, found by walking rather than read off the panel's member, so the
## two questions asked of it — is it scrolling, and where is the player in it — resolve to the same
## node by the same route.
func _ledger_scroll(node: Node) -> ScrollContainer:
	if node is ScrollContainer:
		return node as ScrollContainer
	for child in node.get_children():
		var found := _ledger_scroll(child)
		if found != null:
			return found
	return null

## How many of `needles` are absent from `texts`. A COUNT rather than a bool so a failure says how
## many wordings leaked rather than only that one did.
func _missing_from(texts: Array, needles: Array[String]) -> int:
	var missing := 0
	for needle in needles:
		if not texts.has(needle):
			missing += 1
	return missing

func _assert_idle_bench() -> void:
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting — the idle panel is open", false)
		return
	var texts := _label_texts(panel)
	h._assert_hud("crafting — an idle bench says so",
		texts.has(HudCraftingVocab.BENCH_IDLE_TITLE))
	h._assert_hud("crafting — an empty rail says so",
		texts.has(HudCraftingVocab.RAIL_EMPTY))
	h._assert_hud("crafting — an idle bench draws no order row and no header line",
		_by_meta(panel, HudCraftingVocab.QUEUE_ROW_META, null) == null
			and _by_meta(panel, HudCraftingVocab.BENCH_HEADER_META, null) == null)
	h._assert_hud("crafting — an idle bench has nothing set aside",
		_by_meta(panel, HudCraftingVocab.RAIL_SET_ASIDE_META, null) == null)

## The Label carrying an exact face, so a claim can be made about its INK as well as its presence.
func _label_with_text(node: Node, face: String) -> Label:
	if node is Label and (node as Label).text == face:
		return node as Label
	for child in node.get_children():
		var found := _label_with_text(child, face)
		if found != null:
			return found
	return null

func _tooltips_contain(node: Node, needle: String) -> bool:
	if node is Control and (node as Control).tooltip_text.contains(needle):
		return true
	for child in node.get_children():
		if _tooltips_contain(child, needle):
			return true
	return false

func _label_texts(node: Node) -> Array:
	var texts: Array = []
	if node is Label:
		texts.append((node as Label).text)
	if node is Button:
		texts.append((node as Button).text)
	for child in node.get_children():
		texts.append_array(_label_texts(child))
	return texts

func _index_of(texts: Array, needle: String) -> int:
	return texts.find(needle)

## **EVERY CONTROL ON A SHRUG ROW RENDERS AT FULL STRENGTH WHILE ITS NAME DIMS** — the general form of
## the Make claim, asked of every `BaseButton` descendant (Make, and the `N recipes` link on a
## multi-recipe row) so a new control on the row is covered the day it lands. `min_controls` is the
## vacuity guard: a row with fewer controls than the fixture stages proves nothing about them.
func _assert_no_control_on_the_row_is_dimmed(panel: Node, item_name: String, min_controls: int) -> void:
	var row := _ledger_row(panel, item_name)
	var controls: Array = [] if row == null else _row_controls(row)
	var faded: Array = []
	for control: BaseButton in controls:
		if not is_equal_approx(_effective_alpha(control), 1.0):
			faded.append("%s %.2f" % [control.get_class(), _effective_alpha(control)])
	var name_alpha := _row_alpha(panel, item_name)
	h._assert_hud("crafting — no control on the %s shrug row is dimmed while its name is (%d controls,"
			% [item_name, controls.size()] + " faded %s, name %.2f)" % [faded, name_alpha],
		controls.size() >= min_controls and faded.is_empty()
			and name_alpha >= 0.0 and name_alpha < 1.0)

func _row_controls(node: Node) -> Array:
	var found: Array = []
	if node is BaseButton:
		found.append(node)
	for child in node.get_children():
		found.append_array(_row_controls(child))
	return found

## The RENDERED alpha of the item name on the ledger row naming `item_name` — the modulate product up
## the tree, since the shrug dims the row's information cells rather than the row itself, and a claim
## reading only the row's own `modulate` would see `1.0` on a correctly dimmed row. `-1.0` when no
## such row is found, which fails the dimmed half honestly.
##
## **IT LOOKS FOR THE INNERMOST MATCHING `HBoxContainer`, and that is not fussiness.** The zones row
## is an `HBoxContainer` too and every ledger row is a descendant of it, so a walk that took the first
## match from the top answered the ZONES row's alpha — a flat `1.0` — for every item in the table, and
## the dimming claim failed against a frame that was rendering it correctly.
func _row_alpha(node: Node, item_name: String) -> float:
	var row := _ledger_row(node, item_name)
	if row == null:
		return -1.0
	return _effective_alpha(_label_with_text(row, item_name))

## The alpha `node` actually renders at: its own `modulate`/`self_modulate` times every ancestor
## `CanvasItem`'s `modulate`. `-1.0` for a missing node, which fails either direction of a claim.
func _effective_alpha(node: Node) -> float:
	if node == null:
		return -1.0
	var alpha := 1.0
	if node is CanvasItem:
		alpha *= (node as CanvasItem).self_modulate.a
	var walk := node
	while walk != null:
		if walk is CanvasItem:
			alpha *= (walk as CanvasItem).modulate.a
		walk = walk.get_parent()
	return alpha

## The Make button on the ledger row naming `item_name`, found by IDENTITY inside that row.
func _row_make_button(panel: Node, item_name: String) -> Button:
	var row := _ledger_row(panel, item_name)
	return null if row == null else _any_make_button(row)

func _any_make_button(node: Node) -> Button:
	if node is Button and node.has_meta(HudCraftingVocab.MAKE_BUTTON_META):
		return node as Button
	for child in node.get_children():
		var found := _any_make_button(child)
		if found != null:
			return found
	return null

## A head's rendered face — the caret the fold state picks, then the name, uppercased exactly as the
## panel builds it. Composed through the panel's own vocabulary rather than typed out, so the claim
## cannot pass on a head that renders a different caret from the one the panel means.
func _head_face(head_name: String, folded: bool) -> String:
	return (HudCraftingVocab.GROUP_HEAD_FORMAT % [
		HudCraftingVocab.GROUP_HEAD_CARET_FOLDED if folded else HudCraftingVocab.GROUP_HEAD_CARET_OPEN,
		head_name]).to_upper()

## A group head, by IDENTITY — its `GROUP_HEAD_META`, never its face. A face carries the caret, which
## is exactly the thing the fold assertions are about.
func _group_head(node: Node, head_name: String) -> Button:
	if node is Button and (node as Button).get_meta(HudCraftingVocab.GROUP_HEAD_META, "") == head_name:
		return node as Button
	for child in node.get_children():
		var found := _group_head(child, head_name)
		if found != null:
			return found
	return null

## The ledger row naming `item_name` — the INNERMOST matching `HBoxContainer`, the same walk
## `_row_alpha` needs and for the same reason: the zones row is an `HBoxContainer` too, and so is every
## grade line inside an Owned cell, so a match taken from the top answers about the wrong node.
func _ledger_row(node: Node, item_name: String) -> Node:
	for child in node.get_children():
		var found := _ledger_row(child, item_name)
		if found != null:
			return found
	if node is HBoxContainer and _label_texts(node).has(item_name):
		return node
	return null

## Every text inside ONE row's Owned cell, reached through the cell's own meta. An empty array when
## the row or its cell was not found, which fails a positive claim honestly.
func _owned_cell_texts(panel: Node, item_name: String) -> Array:
	var row := _ledger_row(panel, item_name)
	if row == null:
		return []
	var cell := _owned_cell(row)
	return _label_texts(cell) if cell != null else []

func _owned_cell(node: Node) -> Node:
	if node.has_meta(HudCraftingVocab.OWNED_CELL_META):
		return node
	for child in node.get_children():
		var found := _owned_cell(child)
		if found != null:
			return found
	return null

## Every text in EVERY Owned cell the panel rendered — the scope the tier-word negative is asked over.
func _all_owned_cell_texts(node: Node) -> Array:
	var texts: Array = []
	if node.has_meta(HudCraftingVocab.OWNED_CELL_META):
		return _label_texts(node)
	for child in node.get_children():
		texts.append_array(_all_owned_cell_texts(child))
	return texts

## What an Owned cell says BESIDE its grade lines — everything that is neither a `×n` count nor one of
## the published legend's band words, which on every row is empty. Derived rather than listed, so a cell growing a line nobody
## asked for shows up here instead of slipping past a `has()`.
func _non_grade_texts(cell_texts: Array) -> Array:
	var bands: Array = []
	for band in _characteristic_bands():
		bands.append(String((band as Dictionary).get("name", "")))
	var rest: Array = []
	for text_variant in cell_texts:
		var text := String(text_variant)
		if text.begins_with("×") or bands.has(text):
			continue
		rest.append(text)
	return rest

func _count_matching(texts: Array, needle: String) -> int:
	var found := 0
	for text in texts:
		if String(text) == needle:
			found += 1
	return found

func _count_starting_with(texts: Array, prefix: String) -> int:
	var found := 0
	for text in texts:
		if String(text).begins_with(prefix):
			found += 1
	return found

func _batches_carrying_a_tier(batches: Array) -> int:
	var carrying := 0
	for batch in batches:
		if String((batch as Dictionary).get("tier_id", "")) != "":
			carrying += 1
	return carrying

func _has_prefix(texts: Array, prefix: String) -> bool:
	for text in texts:
		if String(text).begins_with(prefix):
			return true
	return false

# ---- fixtures -----------------------------------------------------------------------------------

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

## **THE SAME BAND ONE TURN LATER** — the bench a pass further along and the fibre it spent gone from
## the rail. The re-render state ticks with this rather than with the identical fixture, because a
## turn tick is what the player pressed and an unchanged payload is a re-render that had nothing to
## rebuild differently.
func _ticked_crafting_band() -> Dictionary:
	var band := _crafting_band()
	var bench: Dictionary = band["bench"]
	var head: Dictionary = (bench["orders"] as Array)[0]
	head["progress"] = float(head["progress"]) + TICKED_BENCH_WORK
	band["bench"] = bench
	var batches: Array = band["material_batches"]
	var spent: Dictionary = batches[0]
	spent["amount"] = maxf(float(spent["amount"]) - TICKED_FIBRE_SPENT, 0.0)
	batches[0] = spent
	band["material_batches"] = batches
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
		"blocked_reason": blocked_reason, "blocked_severity": blocked_severity,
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

## Shipped bench-tool numbers (`equipment.json`), in the parsed `equipmentConfigJson` shape. The hand
## rate and ceiling are `materials.json`'s `hand_working` (0.5 / 0.60 on every organic).
const TOOL_HAND_RATE := 0.5
const TOOL_HAND_CEILING := 0.60
const TANNING_FRAME_ID := "tanning_frame"
const BENCH_TOOL_TURNS_SAVED := 36.0
const BENCH_TOOL_BUILD_TURNS := 24.0
const TOOL_LINE_LOOM := "Weaving crafts 4× faster · 15% less fibre and cordage · up to excellent"
const TOOL_LINE_FRAME := "Tanning crafts 4× faster · 20% less hide · up to excellent"
const TOOL_LINE_AWL := "Bone-working crafts 3.2× faster · 30% less bone · up to excellent"
const TOOL_TIP_LOOM := "With a loom, weaving work goes 4× as fast as by hand, uses 15% less fibre and cordage, and can reach excellent quality (bare hands top out at good)."
const TOOL_LINE_CARPENTER := "Woodworking crafts 4× faster · 15% less wood and timber · up to excellent"
const BENCH_REASON := "Saves about 36 bench turns on tanning (takes 24 to make)"

func _tool_item(speed: float, ceiling: float, efficiency: float) -> Dictionary:
	return {"tiers": [{"id": "plain", "effects": [
		{"stat": "craft_speed", "equipped": speed},
		{"stat": "craft_quality_ceiling", "equipped": ceiling},
		{"stat": "craft_material_efficiency", "equipped": efficiency}]}]}

func _bench_tool_equipment_config() -> String:
	return JSON.stringify({"items": {
		"loom": _tool_item(2.0, 0.95, 0.85),
		TANNING_FRAME_ID: _tool_item(2.0, 0.90, 0.80),
		"bone_awl": _tool_item(1.6, 0.85, 0.70),
		"carpenters_bench": _tool_item(2.0, 0.95, 0.85),
	}})

## The reference materials with the bare-hand half published and the tanning frame bounding hide.
func _bench_tool_materials() -> Array:
	var materials := _materials()
	for material in materials:
		var m: Dictionary = material
		if ["fibre", "hide", "bone", "cordage", "wood", "timber"].has(String(m["id"])):
			m["hand_working_rate"] = TOOL_HAND_RATE
			m["hand_working_quality_ceiling"] = TOOL_HAND_CEILING
		if String(m["id"]) == "hide":
			m["tool_item_id"] = TANNING_FRAME_ID
		# A tool bounds a CRAFT LINE: the loom serves fibre AND cordage, the carpenter's bench wood AND timber.
		if String(m["id"]) == "cordage":
			m["tool_item_id"] = "loom"
		if String(m["id"]) == "wood":
			m["craft"] = "woodworking"
			m["tool_item_id"] = "carpenters_bench"
	materials.append({"id": "timber", "craft": "woodworking", "axes": ["hard", "pliant"],
		"hand_workable": true, "tool_item_id": "carpenters_bench", "hand_working_rate": TOOL_HAND_RATE,
		"hand_working_quality_ceiling": TOOL_HAND_CEILING})
	return materials

func _bench_tool_band() -> Dictionary:
	var band := _crafting_band()
	var offers: Array = band["craft_offers"]
	offers.append(_offer(TANNING_FRAME_ID, "Tanning frame", HudCraftingVocab.GROUP_TOOL, TANNING_FRAME_ID,
		true, "Unlocks excellent hide work", HudCraftingVocab.SEVERITY_GOOD))
	offers.append(_offer("carpenters_bench", "Carpenter's bench", HudCraftingVocab.GROUP_TOOL,
		"carpenters_bench", true, "Unlocks good band woodworking", HudCraftingVocab.SEVERITY_GOOD))
	var batches: Array = band["equipment_batches"]
	batches.append(_batch_row(TANNING_FRAME_ID, "", "", 0, 0.0, "Never made",
		HudCraftingVocab.LIFE_SEVERITY_WARN))
	var suggestion := _suggestion(TANNING_FRAME_ID, 1, 0.0, 0.0, [
		_source(HudCraftingVocab.SOURCE_KIND_BENCH, "", 0, 0, "", "tanning", 0.0, 0.0, 0.0)])
	suggestion["bench_turns_saved"] = BENCH_TOOL_TURNS_SAVED
	suggestion["bench_build_turns"] = BENCH_TOOL_BUILD_TURNS
	band["craft_suggestions"] = [suggestion]
	return band

## **A TOOL ROW STATES WHAT THE TOOL BUYS; A BENCH-TOOL SUGGESTION STATES WHY IT PAYS.** Both are
## equalities over the whole line - `contains` would pass on a half-sentence - and each is half of a
## pair: the benefit line is gone again once the equipment config is, and the suggestion's reason never
## reads as a worker going without.
func _bench_tool_state() -> void:
	var recipes := _recipes()
	recipes.append(_tool_recipe(TANNING_FRAME_ID, "Tanning frame", "tanning",
		[["fibre", 3.0, ""], ["wood", 2.0, ""]]))
	recipes.append(_tool_recipe("carpenters_bench", "Carpenter's bench", "woodworking",
		[["wood", 6.0, ""]]))
	var knowledge := _craft_knowledge()
	knowledge.append({"faction": 0, "craft_id": "woodworking", "display_name": "Woodworking",
		"known": false, "progress": TANNING_PROGRESS, "completion_threshold": CRAFT_THRESHOLD})
	h._hud.update_crafting_catalogues(_bench_tool_materials(), _characteristic_bands(), recipes, knowledge)
	h._hud.update_equipment_config(_bench_tool_equipment_config())
	var band := _bench_tool_band()
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting/bench tool - the panel opens", false)
		return
	var texts: Array = _label_texts(panel)
	h._assert_hud("crafting/bench tool - the loom row states its three benefits",
		texts.has(TOOL_LINE_LOOM))
	h._assert_hud("crafting/bench tool - the tanning frame row states its three benefits",
		texts.has(TOOL_LINE_FRAME))
	h._assert_hud("crafting/bench tool - the carpenter's bench names the craft and both its materials",
		texts.has(TOOL_LINE_CARPENTER))
	h._assert_hud("crafting/bench tool - the awl row reads 3.2x and 30%", texts.has(TOOL_LINE_AWL))
	h._assert_hud("crafting/bench tool - the hover compares to bare hands",
		_tooltips_contain(panel, TOOL_TIP_LOOM))
	h._assert_hud("crafting/bench tool - the suggestion reason is the turns saved, never `without`",
		texts.has(BENCH_REASON) and not " | ".join(texts).contains("without"))
	await h._save("crafting_bench_tool")

	# The control: with no equipment config the rows fall back to naming the material they bound.
	h._hud.update_equipment_config(JSON.stringify({}))
	h._hud.crafting_panel().render()
	await h._settle()
	panel = h._hud.crafting_panel().panel()
	h._assert_hud("crafting/bench tool - without the config the loom row only names its material",
		panel != null and _label_texts(panel).has(TOOL_ROLE_LINE_LINE)
			and not _label_texts(panel).has(TOOL_LINE_LOOM))

	h._hud.update_crafting_catalogues(_materials(), _characteristic_bands(), _recipes(), _craft_knowledge())
	h._hud.update_band_alerts([_crafting_band()])
	h._hud.close_crafting_panel()
	await h._settle()

# ---- the last state: A SCROLL OVER THE CARD MUST NOT ALSO DRIVE THE MAP -------------------------

## **THE GUI PASS STOPS A PRESS FOR US AND STOPS A SCROLL FOR NOBODY.** Reported from play: scrolling
## the Materials & Crafting ledger scrolled the panel *and* panned the map underneath. The panel is not
## the bug — its root and its card are both `MOUSE_FILTER_STOP` — and neither is anything crafting-
## specific: **every floating or docked surface in this client has it**, because the three POINTER
## navigation inputs are routed differently from a press.
##
## Measured in Godot 4.7 by pushing each event over a `STOP` card through `Viewport.push_input`:
##
## | event | over a STOP card |
## |---|---|
## | left press | consumed by the GUI pass |
## | `InputEventPanGesture` (a macOS two-finger scroll) | **survives** to `_unhandled_input` |
## | `InputEventMagnifyGesture` (a pinch) | **survives** |
## | wheel button | **survives** — Godot deliberately propagates a wheel past a `STOP`, so an OUTER
##   scroll container can still take it, and only a `ScrollContainer` that really MOVED accepts one |
##
## So the map declines them itself (`MapView._pointer_claimed_by_ui`), and this is the state that
## proves it. **It is judged by EFFECT, never off a `mouse_filter`** — the `band_panel_preview` idiom —
## because a filter read back says only what a node was configured as.
func _map_gesture_state() -> void:
	# The SHORT room, so the ledger genuinely overflows: "the card still scrolls" is unfalsifiable on a
	# table that fits, and that half is where this state's whole value sits.
	h._hud.set_reserved_inset(RESERVER_LEFT, SIDE_LEFT, RESERVED_LEFT_WIDTH)
	h._hud.set_reserved_inset(RESERVER_BOTTOM, SIDE_BOTTOM, RESERVED_BOTTOM_HEIGHT)
	h._hud.update_band_alerts([_crafting_band()])
	h._hud.open_crafting_panel(_crafting_band())
	await h._settle()
	await _assert_a_scroll_over_the_card_leaves_the_map_alone()
	h._hud.set_reserved_inset(RESERVER_LEFT, SIDE_LEFT, 0.0)
	h._hud.set_reserved_inset(RESERVER_BOTTOM, SIDE_BOTTOM, 0.0)
	await h._settle()

## **EVERY CLAIM IS A PAIRING ON THE SAME FRAME**, because a one-sided one passes on a map that has
## stopped answering gestures altogether: over the card the map must hold still, over open map the same
## event must still move it. The scroll offset carries the other half of the over-the-card claim — the
## event was taken by the RIGHT surface rather than dropped on the floor.
##
## The map is a REAL `MapView` (`visible = false`, data only — the `band_panel_preview` idiom), stood
## up for this state and freed again: nothing else in the run may inherit it, and its minimap is its
## own `CanvasLayer`, which `visible = false` would not hide. It is never handed a HUD reference, so
## that minimap is never built at all.
func _assert_a_scroll_over_the_card_leaves_the_map_alone() -> void:
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	var scroll := _ledger_scroll(panel) if panel != null else null
	if panel == null or scroll == null:
		h._assert_hud("crafting — the gesture probe opens on a scrolling ledger", false)
		return
	h._assert_hud("crafting — precondition: the probed ledger outgrows its room, so it has somewhere to scroll",
		_scroll_is_live(panel))

	var card := panel.get_global_rect()
	# Found BEFORE the map exists, and by a LEFT press rather than by asking the hover: a press is the
	# one pointer input the GUI pass really does stop, so "a press here reached `_unhandled_input`" is
	# an independent reading of "this pixel is open map" — independent, in particular, of the very
	# hover the fix under assertion is built on.
	var open_map := await _find_open_map_point(card)
	if open_map == NO_OPEN_MAP_POINT:
		h._assert_hud("crafting — precondition: the frame offers a pixel of open map to probe", false)
		return
	# The card's own top-left chrome — inside the card, OUTSIDE the ledger's scroll. That distinction
	# is the whole reason this point exists: a live `ScrollContainer` accepts a scroll itself, so a
	# probe aimed at the ledger measures GODOT's routing and says nothing about the map's guard. Over
	# the chrome nothing but the card claims the pixel, which is exactly the reported surface.
	var chrome := card.position + Vector2(CARD_CHROME_PROBE_INSET, CARD_CHROME_PROBE_INSET)
	print("ui_preview: crafting — gesture probe: card chrome %s, ledger %s, open map %s"
		% [chrome, card.get_center(), open_map])

	var view: Node2D = MAP_VIEW_SCRIPT.new()
	view.visible = false
	h.add_child(view)
	# `_unhandled_input` early-outs on an empty grid, so the map has to believe it has one. Nothing
	# below reads a tile — every claim is about `pan_offset` / `zoom_factor` — so a bare grid is the
	# whole world this probe needs.
	view.grid_width = GESTURE_PROBE_GRID.x
	view.grid_height = GESTURE_PROBE_GRID.y
	await h.get_tree().process_frame

	await _assert_gesture_pair(view, scroll, "a two-finger scroll", true, chrome, card.get_center(),
		open_map,
		func(point: Vector2) -> void:
			InputProbe.pan_gesture(h.get_viewport(), point, GESTURE_PROBE_PAN_DELTA))
	# A PINCH IS NOT A SCROLL REQUEST, so the ledger is asserted to be UNMOVED by it rather than
	# excused from the claim. That is the same reading as the two beside it — the event went where it
	# belonged — and it is what stops the flag reading as a licence to skip an inconvenient half.
	await _assert_gesture_pair(view, scroll, "a pinch", false, chrome, card.get_center(), open_map,
		func(point: Vector2) -> void:
			InputProbe.magnify_gesture(h.get_viewport(), point, GESTURE_PROBE_MAGNIFY_FACTOR))
	await _assert_gesture_pair(view, scroll, "a wheel notch", true, chrome, card.get_center(), open_map,
		func(point: Vector2) -> void:
			InputProbe.wheel(h.get_viewport(), point, MOUSE_BUTTON_WHEEL_DOWN))

	view.queue_free()
	await h.get_tree().process_frame

## One event kind, at the FOUR points that between them tell the map's guard from Godot's own routing.
##
## **THE LEDGER PROBES ARE THE WEAK ONES AND THEY ARE HERE FOR THE SCROLL READING, NOT FOR THE MAP'S.**
## A `ScrollContainer` with room left accepts a scroll and a wheel itself, so over a scrolling ledger
## the map holds still whatever `MapView` does — measured: with the guard removed, only the PINCH
## (which no scroll container takes) failed at that point. So the map claim is carried by the card's
## own chrome and by a ledger PARKED AT ITS FLOOR, where the container has nothing left to accept.
##
## `moved` reads pan OR zoom together because `_apply_zoom` pivots on the cursor and therefore moves
## `pan_offset` too — asking about one axis alone would call a zoom "still", or a pan "moved",
## depending only on which the event happened to drive.
func _assert_gesture_pair(view: Node2D, scroll: ScrollContainer, what: String, scrolls_the_ledger: bool,
		over_chrome: Vector2, over_ledger: Vector2, over_map: Vector2, deliver: Callable) -> void:
	# 1. THE CARD'S OWN CHROME — nothing under the pointer but the card, so this is the map's guard
	#    and nothing else, for every one of the three event kinds.
	var moved_over_chrome := await _map_moves(view, over_chrome, deliver)
	h._assert_hud("crafting — %s over the card's chrome leaves the map where it was" % what,
		not moved_over_chrome)

	# 2. THE LEDGER AT ITS TOP — where the event goes when the card has somewhere to put it. Parked
	#    first because a ledger already at its own floor cannot move, and would read as one that
	#    dropped the event: measured, a single pan gesture takes this table all the way down.
	scroll.scroll_vertical = 0
	await h.get_tree().process_frame
	var scrolled_before: int = scroll.scroll_vertical
	var moved_over_ledger := await _map_moves(view, over_ledger, deliver)
	h._assert_hud("crafting — …%s over the ledger leaves it where it was too" % what, not moved_over_ledger)
	var scrolled: bool = scroll.scroll_vertical != scrolled_before
	if scrolls_the_ledger:
		h._assert_hud("crafting — …and the ledger took it (%d → %d)" % [scrolled_before, scroll.scroll_vertical],
			scrolled)
	else:
		h._assert_hud("crafting — …and the ledger rightly ignored it (%d → %d)"
				% [scrolled_before, scroll.scroll_vertical],
			not scrolled)

	# 3. THE LEDGER SCROLLED TO ITS FLOOR — the reported case. A container with nothing left to give
	#    stops accepting a pan gesture, which is exactly when a player at the bottom of the ledger
	#    keeps scrolling and the map lurches out from under the card.
	scroll.scroll_vertical = LEDGER_FLOOR_PARK
	await h.get_tree().process_frame
	h._assert_hud("crafting — precondition: the ledger really parks at a floor below its top (%d)"
			% scroll.scroll_vertical,
		scroll.scroll_vertical > 0)
	var moved_at_the_floor := await _map_moves(view, over_ledger, deliver)
	h._assert_hud("crafting — …and %s with the ledger already at its floor still leaves the map alone" % what,
		not moved_at_the_floor)

	# 4. OPEN MAP — without which every claim above is satisfied by a map that answers nothing at all.
	var moved_over_map := await _map_moves(view, over_map, deliver)
	h._assert_hud("crafting — …while %s over open map still drives the map" % what, moved_over_map)

## Hover the point (a gesture is routed to the HOVERED control, so the hover is part of the event
## rather than setup around it), deliver, and answer whether the map's own pan or zoom moved.
func _map_moves(view: Node2D, point: Vector2, deliver: Callable) -> bool:
	var window_point := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), point)
	InputProbe.hover(h.get_viewport(), window_point)
	await h.get_tree().process_frame
	var pan_before: Vector2 = view.pan_offset
	var zoom_before: float = view.zoom_factor
	deliver.call(window_point)
	await h.get_tree().process_frame
	return view.pan_offset != pan_before or view.zoom_factor != zoom_before

## The first lattice point outside the card at which a LEFT press survives the GUI pass — i.e. a pixel
## the live client would have picked a hex on. SEARCHED rather than hard-coded: this frame carries a
## left dock, a bottom bar and a centred card, and a literal point becomes a silent lie the day any of
## them moves. `NO_OPEN_MAP_POINT` when the frame offers none, which fails the state loudly instead of
## leaving the pairing half-made.
func _find_open_map_point(card: Rect2) -> Vector2:
	var canvas: Vector2 = h.get_viewport().get_visible_rect().size
	var park := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(),
		canvas * OPEN_MAP_PARK_FRACTION)
	var y := OPEN_MAP_PROBE_STEP
	while y < canvas.y:
		var x := OPEN_MAP_PROBE_STEP
		while x < canvas.x:
			var point := Vector2(x, y)
			if not card.has_point(point):
				var window_point := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), point)
				h._unhandled_press_seen = false
				InputProbe.left_click(h.get_viewport(), window_point, park)
				await h.get_tree().process_frame
				if h._unhandled_press_seen:
					return point
			x += OPEN_MAP_PROBE_STEP
		y += OPEN_MAP_PROBE_STEP
	return NO_OPEN_MAP_POINT

# ---- the bench's RANK (`docs/plan_standing_upkeep.md` §4.9 item 9b) -----------------------------

## **REAL POINTER INPUT THROUGH THE REAL DISPATCH** — hover, press, release, at the control's own rect
## centre, the `selective_gather` chapter's idiom. The press rebuilds the bench well and frees the
## control, so no caller may touch it afterwards; `_settle` is what lets the freed generation leave the
## tree before anything is counted.
func _press_control(control: Control) -> void:
	# A control that did not render is a FAILED claim, not a script error: a null here would abort the
	# chapter and surface only as the checkpoint guard's short count.
	if control == null:
		h._assert_hud("crafting — the control to press was rendered", false)
		return
	var viewport: Viewport = h.get_viewport()
	var point := InputProbe.canvas_to_window(viewport, h.get_window(),
		control.get_global_rect().get_center())
	InputProbe.hover(viewport, point)
	await h.get_tree().process_frame
	InputProbe.press_left(viewport, point)
	await h.get_tree().process_frame
	InputProbe.release_left(viewport, point)
	await h._settle()

## The `StyleBox` slot a `Button` draws at rest. Read back rather than eyeballed: the lit rung is what
## says which rank the bench is AT, and a frame cannot carry that claim.
const NORMAL_STYLEBOX_THEME_ITEM := "normal"

## The real map, instanced for the one state that needs an input TARGET rather than a picture.
const MAP_VIEW_SCRIPT := preload("res://src/scripts/MapView.gd")

## The shared pointer-input layer — every event below goes through the engine's real dispatch.
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")

## A grid for the stand-in map to believe in. `MapView._unhandled_input` returns immediately on a zero
## grid and nothing here reads a tile, so the two numbers only have to be non-zero; a small square
## keeps the pan clamp's arithmetic legible if this ever has to be debugged.
const GESTURE_PROBE_GRID := Vector2i(20, 20)

## One downward two-finger scroll, in the units `InputEventPanGesture.delta` carries. Large enough that
## a `ScrollContainer` moves by a whole pixel and the map's own clamp cannot absorb it.
const GESTURE_PROBE_PAN_DELTA := Vector2(0.0, 40.0)

## One pinch-out. `MapView` scales `(factor - 1.0)`, so anything but exactly 1.0 is a real zoom.
const GESTURE_PROBE_MAGNIFY_FACTOR := 1.25

## How far inside the card's top-left corner the chrome probe sits, in canvas px. Small enough to land
## in the `PanelContainer`'s own border + content margin, which is the band of the card that belongs to
## no child at all.
const CARD_CHROME_PROBE_INSET := 4.0

## Where the ledger is parked for the scroll-exhausted probe. `ScrollContainer` clamps to its own
## maximum, so any value past it means "as far down as this table goes" without the harness having to
## restate a height the panel decides.
const LEDGER_FLOOR_PARK := 1000000

## The lattice `_find_open_map_point` walks, in canvas px. Coarse enough that the search is a handful
## of probes rather than thousands, fine enough to find the gaps between this frame's HUD furniture.
const OPEN_MAP_PROBE_STEP := 60.0

## Where the probe's pointer is parked between clicks — the middle of the canvas, which in this state
## is under the card, so the cancelled release lands on a surface with nothing to fire.
const OPEN_MAP_PARK_FRACTION := 0.5

## "The frame offered no open map." A real answer is a point inside the canvas, so the sentinel sits
## outside every canvas this harness renders at.
const NO_OPEN_MAP_POINT := Vector2(-1.0, -1.0)

# ---- the last states: ONE ROW PER ITEM, ITS RECIPES BEHIND A LINK --------------------------------

## The Make picker's heading on the Spears row, spelled out rather than composed through
## `PICKER_HEADING_FORMAT` — an expectation built from the format under test only agrees with itself.
const SPEARS_PICKER_HEADING := "Make Spears with which recipe?"
## The bench title for a job on a two-recipe item: the sim's full name VERBATIM, then the craft.
const BENCH_TWO_RECIPE_TITLE := "Baskets (Reed) · Weaving"
## …and for a job on a single-recipe item, where the sim's name is the item's alone.
const BENCH_ONE_RECIPE_TITLE := "Crook · Bone-working"
## The first clause of each spear recipe's cost, as the cost cell renders it — the suggested flint
## recipe opens on stone, the bone one on fibre, so the Costs cell names which recipe it describes.
const SPEARS_FLINT_COST_LEAD := "1 stone · "
const SPEARS_BONE_COST_LEAD := "12 fibre · "

## **THE LAST STATES, APPENDED so no frame before them moves.** One short row per ITEM, an `N recipes`
## link on an item with a choice, a read-only popup comparing its recipes, and a picker under the row
## when Make has a choice to offer. Two frames — the popup open on Spears and the picker open on
## Spears — beside `crafting_panel`, which is the ledger at rest.
##
## **EVERY CLAIM IS A PAIR**, the chapter's discipline: a one-sided assertion passes on a panel that
## lost the feature. And every press is REAL POINTER INPUT through `_press_control`, the chapter's own
## idiom, because an emitted signal passes on a control that is covered or zero-size.
func _recipe_states() -> void:
	# Closed first, so the card opens as a fresh reading: the rank picker the state above left open is
	# VIEW state the card carries until it is dismissed, and it would sit over these frames.
	h._hud.close_crafting_panel()
	await h._settle()
	var band := _crafting_band()
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting — the recipes panel is open", false)
		return
	_assert_the_link_marks_a_choice(panel)
	_assert_the_row_describes_its_suggested_recipe(panel)
	# Six plain spears under a row that would make flint: which tier the band holds is the popup's
	# per-tier Owned column below, and no Owned cell may say it.
	_assert_no_tier_word_reaches_a_cell(band["equipment_batches"], "reference")
	_assert_the_bench_names_the_recipe_verbatim(panel)
	await _popup_states(panel)
	await _make_states(panel)
	await _start_sends_the_chosen_recipe()
	await _make_is_live_when_any_recipe_is()
	await _assert_one_row_per_material_made()
	await _material_suggestion_state()
	await _bench_tool_state()
	await _made_materials_state()
	await _pen_build_suggestion_state()
	h._hud.close_crafting_panel()
	await h._settle()

## **THE LINK IS THE NEWS THAT THERE IS A CHOICE.** On the two-recipe Spears row it reads `2 recipes`;
## on the single-recipe Crook row there is none — and that row keeps the role line the link replaces,
## which is what says the single-recipe row was left exactly as it was.
func _assert_the_link_marks_a_choice(panel: CraftingPanel) -> void:
	var spears_link := _recipes_link(_ledger_row(panel, "Spears"))
	h._assert_hud("crafting/recipes — a two-recipe row carries a `2 recipes` link (%s)"
			% [spears_link.text if spears_link != null else "no link"],
		spears_link != null and spears_link.text == "2 recipes")
	var crook_row := _ledger_row(panel, "Crook")
	h._assert_hud("crafting/recipes — …and a single-recipe row carries none, keeping its role line",
		crook_row != null and _recipes_link(crook_row) == null
			and _label_texts(crook_row).has("Bone-working"))

## **THE ROW DESCRIBES ITS SUGGESTED RECIPE.** Spears' bone recipe is short of bone and its flint one can
## be made, so the sim suggested flint — the Costs cell opens on stone, the refusal under Make is the
## flint recipe's, and the bone recipe's `Short 4.9 bone` is nowhere on the row. A row that described
## its FIRST offer instead would open on fibre and carry the shortage.
func _assert_the_row_describes_its_suggested_recipe(panel: CraftingPanel) -> void:
	var row := _ledger_row(panel, "Spears")
	var texts := _label_texts(row) if row != null else []
	h._assert_hud("crafting/recipes — the Spears row's Costs cell is the SUGGESTED flint recipe's (%s)"
			% [texts],
		texts.has(SPEARS_FLINT_COST_LEAD) and not texts.has(SPEARS_BONE_COST_LEAD))
	h._assert_hud("crafting/recipes — …and so is its refusal line, with the bone recipe's nowhere",
		texts.has("Flint → good") and not texts.has("Short 4.9 bone"))

## **THE BENCH NAMES THE RECIPE BY RENDERING THE SIM'S NAME, NOT BY COMPOSING ONE.** The running job is
## the reed basket, published as `Baskets (Reed)`; the title is that name and the craft, and the
## client-composed `Baskets · Reed` the prototype sketched is nowhere.
func _assert_the_bench_names_the_recipe_verbatim(panel: CraftingPanel) -> void:
	var texts := _label_texts(panel)
	h._assert_hud("crafting/recipes — a two-recipe order's row is the sim's name verbatim (%s)"
			% BENCH_TWO_RECIPE_NAME,
		texts.has(BENCH_TWO_RECIPE_NAME))
	h._assert_hud("crafting/recipes — …and the client composes no `%s` of its own" % BENCH_COMPOSED_NAME,
		_count_containing_ci(texts, BENCH_COMPOSED_NAME) == 0)

## **THE POPUP: one line per recipe, its labels verbatim, and an Owned column only where a count per
## recipe exists.** Spears' recipes make two tiers, so each carries its own count — `×6` on bone and
## `—` on flint; baskets' make one tier, so their popup has NO Owned column rather than a column of
## dashes. Then its three ways out: a second click of its own link, `Esc`, and a click outside it.
func _popup_states(panel: CraftingPanel) -> void:
	await _press_control(_recipes_link(_ledger_row(panel, "Spears")))
	var popup := panel.recipes_popup()
	h._assert_hud("crafting/recipes — pressing the link opens the popup",
		popup != null and popup.visible)
	if popup == null:
		return
	h._assert_hud("crafting/recipes — the popup lists one line per recipe, labels verbatim (%s)"
			% [_popup_column(popup, HudCraftingVocab.RECIPES_COLUMN_RECIPE)],
		_popup_column(popup, HudCraftingVocab.RECIPES_COLUMN_RECIPE)
			== [SPEARS_BONE_LABEL, SPEARS_FLINT_LABEL])
	h._assert_hud("crafting/recipes — a tier-distinct item's popup carries an Owned column (%s)"
			% [_popup_column(popup, HudCraftingVocab.RECIPES_COLUMN_OWNED)],
		_popup_column(popup, HudCraftingVocab.RECIPES_COLUMN_OWNED)
			== [HudCraftingVocab.OWNED_COUNT_FORMAT % SPEARS_PLAIN_OWNED, HudCraftingVocab.RECIPES_OWNED_NONE])
	h._assert_hud("crafting/recipes — …and each recipe's Makes and Lasts, verbatim",
		_label_texts(popup).has(SPEARS_FLINT_MAKES) and _label_texts(popup).has(SPEARS_BONE_LASTS))
	await h._save("crafting_recipes_popup")

	await _press_control(_recipes_link(_ledger_row(panel, "Spears")))
	h._assert_hud("crafting/recipes — a second click of its link closes the popup",
		not popup.visible)

	await _press_control(_recipes_link(_ledger_row(panel, "Baskets")))
	h._assert_hud("crafting/recipes — the substitute item's popup lists its recipes (%s)"
			% [_popup_column(popup, HudCraftingVocab.RECIPES_COLUMN_RECIPE)],
		popup.visible and _popup_column(popup, HudCraftingVocab.RECIPES_COLUMN_RECIPE)
			== [BASKETS_REED_LABEL, BASKETS_WITHY_LABEL])
	h._assert_hud("crafting/recipes — …and carries NO Owned column, where every count is unattributed",
		not _popup_has_column(popup, HudCraftingVocab.RECIPES_COLUMN_OWNED))
	await _press_escape()
	h._assert_hud("crafting/recipes — Esc closes the popup", not popup.visible)

	await _press_control(_recipes_link(_ledger_row(panel, "Spears")))
	h._assert_hud("crafting/recipes — precondition: the popup is open again", popup.visible)
	await _press_card_chrome(panel)
	h._assert_hud("crafting/recipes — a click outside the popup closes it", not popup.visible)

## **MAKE ON ONE RECIPE STARTS IT; MAKE ON SEVERAL OPENS THE PICKER.** Each half is a pair — the single
## recipe is SENT and opens no picker, the two-recipe row opens the picker and sends NOTHING — because
## a Make that always picked, or never did, satisfies either half alone. In the picker the short bone
## recipe's radio is disabled and the flint one live, preselected because it is the suggestion.
func _make_states(panel: CraftingPanel) -> void:
	var sent: Array = []
	var on_bench := func(payload: Dictionary) -> void: sent.append(String(payload.get("recipe_id", "")))
	h._hud.bench_enqueue_requested.connect(on_bench)
	await _press_control(_make_button(panel, "crook"))
	h._assert_hud("crafting/recipes — Make on a single-recipe row sends that recipe (%s)" % [sent],
		sent == ["crook"])
	h._assert_hud("crafting/recipes — …and opens no picker", _picker(panel) == null)

	sent.clear()
	await _press_control(_make_button(panel, "spears"))
	var picker := _picker(panel)
	h._assert_hud("crafting/recipes — Make on a two-recipe row opens the picker under it",
		picker != null and String(picker.get_meta(HudCraftingVocab.PICKER_META)) == "spears")
	h._assert_hud("crafting/recipes — …and sends nothing (%s)" % [sent], sent.is_empty())
	h._assert_hud("crafting/recipes — the picker asks which recipe, naming the item",
		picker != null and _label_texts(picker).has(SPEARS_PICKER_HEADING))
	var bone := _picker_option(panel, SPEARS_BONE_RECIPE)
	var flint := _picker_option(panel, SPEARS_FLINT_RECIPE)
	h._assert_hud("crafting/recipes — a known recipe short of material has a LIVE radio (queueable, not available)",
		bone != null and not bone.disabled)
	h._assert_hud("crafting/recipes — …and the suggested one is live and chosen",
		flint != null and not flint.disabled and flint.button_pressed)
	h._assert_hud("crafting/recipes — …the short recipe states no refusal line",
		picker != null and not _label_texts(picker).has("Short 4.9 bone"))
	await h._save("crafting_make_picker")

	await _press_control(_make_button(panel, "spears"))
	h._assert_hud("crafting/recipes — pressing Make again closes the picker", _picker(panel) == null)
	h._hud.bench_enqueue_requested.disconnect(on_bench)

## **START SENDS THE CHOSEN RECIPE, AND NOT THE OTHER.** Staged where BOTH spear recipes can be made and
## the sim suggests flint, so choosing bone is a choice against the default — the only shape in which
## "sends the chosen one" and "sends the suggested one" answer differently. Cancel is the other way out,
## and sends nothing.
func _start_sends_the_chosen_recipe() -> void:
	var band := _two_tier_band()
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting/recipes — the choice panel is open", false)
		return
	var sent: Array = []
	var on_bench := func(payload: Dictionary) -> void: sent.append(String(payload.get("recipe_id", "")))
	h._hud.bench_enqueue_requested.connect(on_bench)
	await _press_control(_make_button(panel, "spears"))
	var flint := _picker_option(panel, SPEARS_FLINT_RECIPE)
	h._assert_hud("crafting/recipes — precondition: the picker opens on the suggested flint recipe",
		flint != null and flint.button_pressed)
	await _press_control(_picker_option(panel, SPEARS_BONE_RECIPE))
	await _press_control(_picker_control(panel, HudCraftingVocab.PICKER_START_META))
	h._assert_hud("crafting/recipes — Start sends the CHOSEN recipe and not the suggested one (%s)"
			% [sent],
		sent == [SPEARS_BONE_RECIPE])
	h._assert_hud("crafting/recipes — …and closes the picker", _picker(panel) == null)

	sent.clear()
	await _press_control(_make_button(panel, "spears"))
	await _press_control(_picker_control(panel, HudCraftingVocab.PICKER_CANCEL_META))
	h._assert_hud("crafting/recipes — Cancel closes the picker and sends nothing (%s)" % [sent],
		_picker(panel) == null and sent.is_empty())
	h._hud.bench_enqueue_requested.disconnect(on_bench)

## **MAKE IS LIVE WHEN ANY RECIPE IS QUEUEABLE**, and the Costs cell still describes the suggestion. The
## fixture suggests the bone recipe (short of material) while the flint one can run — a shape the shipped
## sim's own rule does not produce, staged because the client's rule is "any", not "the suggested one".
## The clubs row, whose only recipe is short but KNOWN, keeps a live Make; with its craft unlearned
## (`queueable=false`) the button goes dead and the reason shows.
func _make_is_live_when_any_recipe_is() -> void:
	var band := _crafting_band()
	var offers: Array = band["craft_offers"]
	for offer in offers:
		var candidate: Dictionary = offer
		if String(candidate.get("output_item_id", "")) == "spears":
			candidate["suggested"] = String(candidate.get("recipe_id", "")) == SPEARS_BONE_RECIPE
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting/recipes — the any-recipe panel is open", false)
		return
	var make := _make_button(panel, "spears")
	h._assert_hud("crafting/recipes — Make is LIVE when only the non-suggested recipe can be made",
		make != null and not make.disabled)
	var texts := _label_texts(_ledger_row(panel, "Spears"))
	h._assert_hud("crafting/recipes — …while the Costs cell still describes the suggested one (%s)"
			% [texts],
		texts.has(SPEARS_BONE_COST_LEAD))
	var clubs := _make_button(panel, "clubs")
	h._assert_hud("crafting/recipes — …and a row whose only recipe is short but KNOWN has Make LIVE",
		clubs != null and not clubs.disabled)
	# An UNLEARNED craft is the one thing that gates the queue now: Make dead, the sim's reason under it.
	var unlearned := _crafting_band()
	for offer in unlearned["craft_offers"]:
		var candidate_offer: Dictionary = offer
		if String(candidate_offer.get("recipe_id", "")) == "clubs":
			candidate_offer["queueable"] = false
	h._hud.update_band_alerts([unlearned])
	h._hud.crafting_panel().refresh_snapshot()
	await h._settle()
	panel = h._hud.crafting_panel().panel()
	clubs = _make_button(panel, "clubs") if panel != null else null
	h._assert_hud("crafting/recipes — an UNLEARNED recipe keeps Make disabled, with its reason under it",
		clubs != null and clubs.disabled
			and _label_texts(_ledger_row(panel, "Clubs")).has("Short 6.9 bone"))

## **ONE ROW PER THING MADE, AND A MATERIAL IS A THING.** The sim keys a row by what it makes — the
## equipment, or else the first material — and marks one `suggested` offer per such row, so two stock
## recipes twisting one material are ONE row under a `2 recipes` link, exactly like Spears. A client
## keying a stock row by its recipe draws two Hurdles rows, one of them describing an offer the sim did
## not suggest. Paired with the reference band's single-recipe Cordage row, which must stay one row with
## NO link — without it the first claim passes on a panel that links every stock row. PNG-less, and the
## recipe book is handed back afterwards, so no frame after it moves.
func _assert_one_row_per_material_made() -> void:
	var recipes := _recipes()
	recipes.append(_stock_recipe(HURDLES_WOOD_RECIPE, HURDLES_WOOD_LABEL, [["wood", 4.0, ""],
		["hide", 0.5, ""]]))
	recipes.append(_stock_recipe(HURDLES_WITHY_RECIPE, HURDLES_WITHY_LABEL, [["fibre", 6.0, ""],
		["hide", 0.5, ""]]))
	h._hud.update_crafting_catalogues(_materials(), _characteristic_bands(), recipes,
		_craft_knowledge())
	var band := _crafting_band()
	var offers: Array = band["craft_offers"]
	offers.append(_offer(HURDLES_WOOD_RECIPE, HURDLES_NAME, HudCraftingVocab.GROUP_STOCK, "", true,
		"Wood", HudCraftingVocab.SEVERITY_NEUTRAL, [], false, {"recipe_label": HURDLES_WOOD_LABEL}))
	offers.append(_offer(HURDLES_WITHY_RECIPE, HURDLES_NAME, HudCraftingVocab.GROUP_STOCK, "", true,
		"Withy", HudCraftingVocab.SEVERITY_NEUTRAL, [], false,
		{"recipe_label": HURDLES_WITHY_LABEL, "suggested": false}))
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting/recipes — the material-rows panel is open", false)
	else:
		var hurdles_rows := _rows_named(panel, HURDLES_NAME)
		var link := _recipes_link(hurdles_rows[0]) if hurdles_rows.size() == 1 else null
		h._assert_hud("crafting/recipes — two stock recipes making one material are ONE row with a "
				+ "`2 recipes` link (%d rows, %s)" % [hurdles_rows.size(),
					link.text if link != null else "no link"],
			hurdles_rows.size() == 1 and link != null and link.text == "2 recipes")
		var cordage_rows := _rows_named(panel, "Cordage")
		h._assert_hud("crafting/recipes — …while the single-recipe Cordage row is one row with no link "
				+ "(%d rows)" % cordage_rows.size(),
			cordage_rows.size() == 1 and _recipes_link(cordage_rows[0]) == null)
	h._hud.update_crafting_catalogues(_materials(), _characteristic_bands(), _recipes(),
		_craft_knowledge())
	h._hud.update_band_alerts([_crafting_band()])

## **A MAKE-NEXT ENTRY THAT NAMES A MATERIAL** — a queued Pen short of hurdles. The suggestion's `item_id` is
## the bare material id while its ledger row is keyed `material:hurdles`, so the join found nothing: Queue was
## dead, the name was the raw id and the reason read `0 builders without`. Joined now (through the offer's
## published `output_material_id`), the row is named by the material's title, states GOODS (`2.1 more
## Hurdles, for the top job`), and its Queue sends the recipe the Materials row sends.
const HURDLES_MISSING := 2.1
const HURDLES_COUNT := 6

func _material_suggestion_state() -> void:
	var recipes := _recipes()
	recipes.append(_stock_recipe(HURDLES_WOOD_RECIPE, HURDLES_WOOD_LABEL, [["wood", 4.0, ""],
		["hide", 0.5, ""]]))
	h._hud.update_crafting_catalogues(_materials(), _characteristic_bands(), recipes, _craft_knowledge())
	var band := _crafting_band()
	var offers: Array = band["craft_offers"]
	offers.append(_offer(HURDLES_WOOD_RECIPE, HURDLES_NAME, HudCraftingVocab.GROUP_STOCK, "", true,
		"Hide, no tanning frame", HudCraftingVocab.SEVERITY_NEUTRAL, [], false,
		{"output_material_id": HURDLES_MATERIAL}))
	band["craft_suggestions"] = [_suggestion(HURDLES_MATERIAL, HURDLES_COUNT, 0.0, 0.0, [
		_source(HudCraftingVocab.SOURCE_KIND_POOL, "builders", 0, 0, "", "", HURDLES_MISSING, 0.0, 0.0)])]
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting/material suggestion — the panel opens", false)
		return
	var button := _suggestion_queue_button(panel, HURDLES_MATERIAL)
	h._assert_hud("crafting/material suggestion — a material's Queue is LIVE",
		button != null and not button.disabled)
	var row := _auto_meta_value_node(panel, HudCraftingVocab.SUGGESTION_META, HURDLES_MATERIAL)
	var texts: Array = [] if row == null else _label_texts(row)
	var said := " | ".join(texts)
	h._assert_hud("crafting/material suggestion — named by its title, not the raw id (%s)" % said,
		said.begins_with("Hurdles ×%d" % HURDLES_COUNT))
	h._assert_hud("crafting/material suggestion — the reason states goods, never `builders without` (%s)" % said,
		said.contains("2.1 more Hurdles, for the top job") and not said.contains("without"))
	var sent: Array = []
	if button != null:
		panel.enqueue_requested.connect(func(recipe_id: String, count: int) -> void:
			sent.append([recipe_id, count]))
		button.pressed.emit()
	h._assert_hud("crafting/material suggestion — Queue sends the material's recipe and the whole count (%s)"
			% str(sent),
		sent == [[HURDLES_WOOD_RECIPE, HURDLES_COUNT]])
	await h._save("crafting_material_suggestion")
	h._hud.update_crafting_catalogues(_materials(), _characteristic_bands(), _recipes(), _craft_knowledge())
	h._hud.update_band_alerts([_crafting_band()])

## A material recipe: its output is `material_id`, which is what the ledger keys its row by.
func _stock_recipe(id: String, label: String, inputs: Array, material_id: String = HURDLES_MATERIAL,
		display_name: String = HURDLES_NAME) -> Dictionary:
	var rows: Array = []
	for input in inputs:
		rows.append({"material_id": String(input[0]), "amount": float(input[1]),
			"reads_axis": String(input[2])})
	return {
		"id": id, "display_name": display_name, "craft": "shaping",
		"group": HudCraftingVocab.GROUP_STOCK, "work": 3.0, "requires_knowledge": [],
		"inputs": rows, "label": label,
		"outputs": [{"equipment_id": "", "material_id": material_id, "amount": 1.0}],
	}

## **THE PRODUCTION LADDER'S P1 MATERIALS** (`docs/plan_production_ladder.md` §3) - leather, cordage and
## timber are made materials, and `hurdles` now has two recipes labelled `Hide` and `Wattle`. All four
## are stock rows drawn by the one stock path, and the carpenter's bench is a bench tool among the rest.
func _made_materials_state() -> void:
	var recipes := _recipes()
	recipes.append(_stock_recipe("leather", "", [["hide", 2.0, ""]], "leather", "Leather"))
	recipes.append(_stock_recipe("timber", "", [["wood", 3.0, ""]], "timber", "Timber"))
	recipes.append(_stock_recipe(HURDLES_WOOD_RECIPE, "Hide", [["wood", 4.0, ""], ["hide", 0.5, ""]]))
	recipes.append(_stock_recipe("hurdles_wattle", "Wattle", [["wood", 4.0, ""], ["fibre", 2.0, ""]]))
	recipes.append(_tool_recipe("carpenters_bench", "Carpenter's bench", "woodworking",
		[["wood", 6.0, ""]]))
	var knowledge := _craft_knowledge()
	knowledge.append({"faction": 0, "craft_id": "woodworking", "display_name": "Woodworking",
		"known": false, "progress": TANNING_PROGRESS, "completion_threshold": CRAFT_THRESHOLD})
	h._hud.update_crafting_catalogues(_materials(), _characteristic_bands(), recipes, knowledge)
	var band := _crafting_band()
	var offers: Array = band["craft_offers"]
	offers.append(_offer("leather", "Leather", HudCraftingVocab.GROUP_STOCK, "", true, "Hide",
		HudCraftingVocab.SEVERITY_NEUTRAL, [], false, {"output_material_id": "leather"}))
	offers.append(_offer("timber", "Timber", HudCraftingVocab.GROUP_STOCK, "", true, "Wood",
		HudCraftingVocab.SEVERITY_NEUTRAL, [], false, {"output_material_id": "timber"}))
	offers.append(_offer(HURDLES_WOOD_RECIPE, HURDLES_NAME, HudCraftingVocab.GROUP_STOCK, "", true,
		"Hide", HudCraftingVocab.SEVERITY_NEUTRAL, [], false, {"recipe_label": "Hide"}))
	offers.append(_offer("hurdles_wattle", HURDLES_NAME, HudCraftingVocab.GROUP_STOCK, "", true,
		"Wattle", HudCraftingVocab.SEVERITY_NEUTRAL, [], false,
		{"recipe_label": "Wattle", "suggested": false}))
	offers.append(_offer("carpenters_bench", "Carpenter's bench", HudCraftingVocab.GROUP_TOOL,
		"carpenters_bench", true, "Unlocks good band woodworking", HudCraftingVocab.SEVERITY_GOOD))
	var suggestion := _suggestion("carpenters_bench", 1, 0.0, 0.0, [
		_source(HudCraftingVocab.SOURCE_KIND_BENCH, "", 0, 0, "", "bone_working", 0.0, 0.0, 0.0)])
	suggestion["bench_turns_saved"] = BENCH_TOOL_TURNS_SAVED
	suggestion["bench_build_turns"] = BENCH_TOOL_BUILD_TURNS
	band["craft_suggestions"] = [suggestion]
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting/made materials - the panel opens", false)
		return
	var texts: Array = _label_texts(panel)
	for name in ["Leather", "Timber", "Hurdles", "Carpenter's bench"]:
		h._assert_hud("crafting/made materials - a `%s` row is drawn" % name, texts.has(name))
	h._assert_hud("crafting/made materials - the bench reason names the craft, never the raw id",
		texts.has("Saves about 36 bench turns on bone-working (takes 24 to make)")
			and not " | ".join(texts).contains("bone_working"))
	await h._save("crafting_made_materials")
	h._hud.update_crafting_catalogues(_materials(), _characteristic_bands(), _recipes(), _craft_knowledge())
	h._hud.update_band_alerts([_crafting_band()])

## **A PEN'S BUILD SUGGESTION IS NAMED BY ITS HERD, NEVER BY (0, 0).** The sim publishes a herd build
## source with a `fauna_id` and no tile, so the subject reads `the sheep pen`; a herd the client cannot
## name reads `the pen`.
const PEN_HERD_ID := "herd_11"
const PEN_MISSING := 6.0
const PEN_LINE := "6 more Hurdles, for the sheep pen"
const PEN_LINE_UNNAMED := "6 more Hurdles, for the pen"

func _pen_build_suggestion_state() -> void:
	var recipes := _recipes()
	recipes.append(_stock_recipe(HURDLES_WOOD_RECIPE, HURDLES_WOOD_LABEL, [["wood", 4.0, ""],
		["hide", 0.5, ""]]))
	h._hud.update_crafting_catalogues(_materials(), _characteristic_bands(), recipes, _craft_knowledge())
	var band := _crafting_band()
	var offers: Array = band["craft_offers"]
	offers.append(_offer(HURDLES_WOOD_RECIPE, HURDLES_NAME, HudCraftingVocab.GROUP_STOCK, "", true,
		"Hide", HudCraftingVocab.SEVERITY_NEUTRAL, [], false, {"output_material_id": HURDLES_MATERIAL}))
	var herd_source := _source(HudCraftingVocab.SOURCE_KIND_BUILD, "hunt", 0, 0, PEN_HERD_ID, "",
		PEN_MISSING, 0.0, 0.0)
	band["craft_suggestions"] = [_suggestion(HURDLES_MATERIAL, HURDLES_COUNT, 0.0, 0.0, [herd_source])]
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	var controller = h._hud.crafting_panel()
	var panel: CraftingPanel = controller.panel()
	if panel == null:
		h._assert_hud("crafting/pen build - the panel opens", false)
		return
	panel.herd_label_for_id = func(id: String) -> String: return "Sheep" if id == PEN_HERD_ID else id
	controller.render()
	await h._settle()
	var row := _auto_meta_value_node(controller.panel(), HudCraftingVocab.SUGGESTION_META, HURDLES_MATERIAL)
	var said := " | ".join(_label_texts(row)) if row != null else ""
	h._assert_hud("crafting/pen build - a herd build is named by its species, never (0, 0) (%s)" % said,
		said.contains(PEN_LINE) and not said.contains("(0, 0)"))
	await h._save("crafting_pen_build_suggestion")
	controller.panel().herd_label_for_id = func(id: String) -> String: return id
	controller.render()
	await h._settle()
	row = _auto_meta_value_node(controller.panel(), HudCraftingVocab.SUGGESTION_META, HURDLES_MATERIAL)
	said = " | ".join(_label_texts(row)) if row != null else ""
	h._assert_hud("crafting/pen build - an unnameable herd reads `the pen` (%s)" % said,
		said.contains(PEN_LINE_UNNAMED))
	h._hud.update_crafting_catalogues(_materials(), _characteristic_bands(), _recipes(), _craft_knowledge())
	h._hud.update_band_alerts([_crafting_band()])

## Every ledger row whose Item cell carries `item_name` — the rows, not the first match, since the
## claim is how MANY there are. A row is an `HBoxContainer` whose own direct children include the
## Item cell, so a match is kept only where no descendant row already matched.
func _rows_named(node: Node, item_name: String) -> Array:
	var found: Array = []
	for child in node.get_children():
		found.append_array(_rows_named(child, item_name))
	if found.is_empty() and node is HBoxContainer and _label_texts(node).has(item_name):
		found.append(node)
	return found

## The `N recipes` link under ONE row, found by the meta the panel stamps — `null` on a row without one.
func _recipes_link(node: Node) -> LinkButton:
	if node == null:
		return null
	if node is LinkButton and node.has_meta(HudCraftingVocab.RECIPES_LINK_META):
		return node as LinkButton
	for child in node.get_children():
		var found := _recipes_link(child)
		if found != null:
			return found
	return null

## A row's Make button, by the row key the panel stamps on it.
func _make_button(node: Node, key: String) -> Button:
	if node is Button and String(node.get_meta(HudCraftingVocab.MAKE_BUTTON_META, "")) == key:
		return node as Button
	for child in node.get_children():
		var found := _make_button(child, key)
		if found != null:
			return found
	return null

## The open Make picker — `null` when none is open, which is half of several claims.
func _picker(node: Node) -> Control:
	if node is Control and node.has_meta(HudCraftingVocab.PICKER_META):
		return node as Control
	for child in node.get_children():
		var found := _picker(child)
		if found != null:
			return found
	return null

## One recipe's radio in the open picker, by the recipe id it would send.
func _picker_option(node: Node, recipe_id: String) -> CheckBox:
	if node is CheckBox and String(node.get_meta(HudCraftingVocab.PICKER_OPTION_META, "")) == recipe_id:
		return node as CheckBox
	for child in node.get_children():
		var found := _picker_option(child, recipe_id)
		if found != null:
			return found
	return null

## One of the picker's footer buttons, by its meta.
func _picker_control(node: Node, meta: String) -> Button:
	if node is Button and node.has_meta(meta):
		return node as Button
	for child in node.get_children():
		var found := _picker_control(child, meta)
		if found != null:
			return found
	return null

## The texts of ONE popup column's cells, in order — the column's own head excluded. Each cell carries
## its column head as a meta, so a column is read by what it IS rather than by where its text lines up.
func _popup_column(popup: Node, head: String) -> Array:
	var texts: Array = []
	_collect_popup_column(popup, head, texts)
	return texts

func _collect_popup_column(node: Node, head: String, into: Array) -> void:
	if String(node.get_meta(HudCraftingVocab.RECIPES_POPUP_COLUMN_META, "")) == head:
		var cell_text := " ".join(_label_texts(node))
		if cell_text != head.to_upper():
			into.append(cell_text)
		return
	for child in node.get_children():
		_collect_popup_column(child, head, into)

func _popup_has_column(popup: Node, head: String) -> bool:
	if String(popup.get_meta(HudCraftingVocab.RECIPES_POPUP_COLUMN_META, "")) == head:
		return true
	for child in popup.get_children():
		if _popup_has_column(child, head):
			return true
	return false

## `Esc`, as a real key event through the real dispatch — the popup is a Window, and a Window closes
## itself on the cancel action; this is what says the panel's view state follows it.
func _press_escape() -> void:
	var viewport: Viewport = h.get_viewport()
	var down := InputEventKey.new()
	down.keycode = KEY_ESCAPE
	down.physical_keycode = KEY_ESCAPE
	down.pressed = true
	viewport.push_input(down)
	await h.get_tree().process_frame
	var up := down.duplicate() as InputEventKey
	up.pressed = false
	viewport.push_input(up)
	await h._settle()

## A press on the card's own chrome, just inside its top-left corner — outside the popup, and on a
## surface with nothing to fire.
func _press_card_chrome(panel: CraftingPanel) -> void:
	var viewport: Viewport = h.get_viewport()
	var point := InputProbe.canvas_to_window(viewport, h.get_window(),
		panel.card().get_global_rect().position + Vector2(CARD_CHROME_PROBE_INSET, CARD_CHROME_PROBE_INSET))
	InputProbe.hover(viewport, point)
	await h.get_tree().process_frame
	InputProbe.press_left(viewport, point)
	await h.get_tree().process_frame
	InputProbe.release_left(viewport, point)
	await h._settle()

# ---- the shrug with a link: a control IN the item cell ------------------------------------------

## **A SHRUG ROW WHOSE ITEM CELL HOLDS A CONTROL.** Traps gain a second recipe, so their item cell
## carries the `N recipes` link in place of the role line — a live control inside the very cell the
## shrug dims. The first cut of the fix faded that whole cell, link included; this frame is where a
## player would see it, and the claim is that the link and Make stay full-strength beside a dimmed name.
func _shrug_with_a_link_state() -> void:
	var band := _crafting_band()
	var offers: Array = band["craft_offers"]
	offers.append(_offer(TRAPS_SINEW_RECIPE, "Traps", HudCraftingVocab.GROUP_KIT, "traps", true,
		"Sinew → good", HudCraftingVocab.SEVERITY_NEUTRAL, [], false,
		{"recipe_label": TRAPS_SINEW_LABEL, "output_grade": "good", "suggested": false}))
	band["craft_offers"] = offers
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting — the shrug-with-a-link panel is open", false)
		return
	# Precondition: the row really is a multi-recipe row, else the link half is vacuous.
	h._assert_hud("crafting — the multi-recipe shrug row carries its recipes link",
		_recipes_link(_ledger_row(panel, "Traps")) != null)
	_assert_no_control_on_the_row_is_dimmed(panel, "Traps", 2)
	await h._save("crafting_panel_shrug_recipes")
	h._hud.close_crafting_panel()
	await h._settle()

# ---- A WHOLE KIT AS ONE BENCH ORDER (issue #780) -------------------------------------------------
# `.claude/rules/client/crafting-panel.md` -> "A WHOLE KIT IS ONE BENCH ORDER". Five frames: the ledger
# with its KITS group, the picker with a shortage, the same picker after the sled's recipe is switched
# (no shortage), a queue with a COLLAPSED kit box and then an UNFOLDED one, and the well titled
# `· for Stalking kit`. Every expected string below is spelled out, never composed through the
# vocabulary under test, and every control is pressed through real pointer input.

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
const KIT_ORDER_SPEARS_COUNT := 3
const KIT_ORDER_SPEARS_MADE := 1
const KIT_ORDER_SLED_COUNT := 3
const KIT_ORDER_SLED_REASON := "Short 3.0 hide"
## The part indices on the first queue frame (the basket is the worked order, index 0).
const KIT_PART_SPEARS_INDEX := 1
const KIT_PART_SLED_INDEX := 2
const KIT_PLAIN_TAIL_INDEX := 3

func _kit_order_states() -> void:
	# The kit frames need a SECOND sled recipe (the picker's whole point), which the shared recipe book
	# does not carry, so the catalogue is pushed here and handed back at the end.
	h._hud.update_crafting_catalogues(_materials(), _characteristic_bands(), _kit_recipe_book(),
		_craft_knowledge())
	var band := _kit_band()
	var faction := HudConst.PLAYER_FACTION_ID
	var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting/kits — the kit band's panel opens", false)
		return

	# --- (1) THE LEDGER'S KITS GROUP
	_assert_the_kits_group_reads(panel)
	await h._save("crafting_kits_ledger")

	# --- (1b) A KIT THE SIM SETTLED SHORT IS NOT `All N workers equipped`
	await _settled_short_kit_state(band)
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	panel = h._hud.crafting_panel().panel()

	# --- (2) THE PICKER at its default of ONE kit — nothing short, Start live
	await _press_control(_by_meta(panel, HudCraftingVocab.KIT_MAKE_BUTTON_META, KIT_STALKING) as Control)
	_assert_the_picker_opens_on_one_kit(panel)
	# …stepped to three kits, where the hide sled runs the band's hide short: the footer says so and
	# Start stays LIVE — a shortage never caps or blocks the order.
	await _press_control(_by_meta(panel, HudCraftingVocab.KIT_PICKER_PLUS_META, KIT_STALKING) as Control)
	await _press_control(_by_meta(panel, HudCraftingVocab.KIT_PICKER_PLUS_META, KIT_STALKING) as Control)
	_assert_the_picker_states_a_shortage(panel)
	await h._save("crafting_kit_picker_short")

	# --- (3) …and the same picker after switching the sled to the framed recipe
	await _press_control(_radio_for(panel, SLED_FRAMED_RECIPE))
	_assert_the_picker_clears_when_the_recipe_changes(panel)
	await h._save("crafting_kit_picker_switched")

	# Start sends ONE command: the count of kits and one recipe per item.
	var lines := await _kit_lines_from(
		_by_meta(panel, HudCraftingVocab.KIT_PICKER_START_META, KIT_STALKING) as Control)
	h._assert_hud("crafting/kits — Start sends ONE kit order: 3 kits, one recipe per item (%s)" % [lines],
		lines == ["bench_enqueue_kit %d %d kit big_game kits 3 recipe spears_flint recipe sled_framed"
			% [faction, band_id]])
	h._assert_hud("crafting/kits — …and closes the picker",
		_by_meta(panel, HudCraftingVocab.KIT_PICKER_META, KIT_STALKING) == null)

	# The count never goes below one.
	await _press_control(_by_meta(panel, HudCraftingVocab.KIT_MAKE_BUTTON_META, KIT_STALKING) as Control)
	h._assert_hud("crafting/kits — a reopened picker is back at ONE kit, its − dead (%s)" % [_face_count(panel)],
		_face_count(panel) == "1"
			and (_by_meta(panel, HudCraftingVocab.KIT_PICKER_MINUS_META, KIT_STALKING) as Button).disabled)

	# THE CASE RAY HIT: every tiller already has a hoe, and the order is still allowed — Start live.
	await _press_control(_by_meta(panel, HudCraftingVocab.KIT_MAKE_BUTTON_META, KIT_TILLAGE) as Control)
	h._assert_hud("crafting/kits — opening another kit's picker closes the first",
		_by_meta(panel, HudCraftingVocab.KIT_PICKER_META, KIT_STALKING) == null
			and _by_meta(panel, HudCraftingVocab.KIT_PICKER_META, KIT_TILLAGE) != null)
	h._assert_hud("crafting/kits — a kit every tiller already has still queues: Start LIVE, footer says what it queues (%s)"
			% [_text_of(_by_meta(panel, HudCraftingVocab.KIT_PICKER_MESSAGE_META, KIT_TILLAGE))],
		_text_of(_by_meta(panel, HudCraftingVocab.KIT_PICKER_MESSAGE_META, KIT_TILLAGE))
				== "Queues 1 item as one kit order"
			and not (_by_meta(panel, HudCraftingVocab.KIT_PICKER_START_META, KIT_TILLAGE) as Button).disabled)
	h._assert_hud("crafting/kits — …its OWNED reads the units the band holds, dim (%s)"
			% [_text_of(_by_meta(panel, HudCraftingVocab.KIT_PICKER_OWNED_META, "clubs"))],
		_text_of(_by_meta(panel, HudCraftingVocab.KIT_PICKER_OWNED_META, "clubs")) == "×5")
	h._assert_hud("crafting/kits — …and the open kit's Make reads Close",
		(_by_meta(panel, HudCraftingVocab.KIT_MAKE_BUTTON_META, KIT_TILLAGE) as Button).text == "Close")
	await h._save("crafting_kit_picker_all_equipped")
	await _press_control(_by_meta(panel, HudCraftingVocab.KIT_PICKER_CANCEL_META, KIT_TILLAGE) as Control)
	h._assert_hud("crafting/kits — Cancel closes it",
		_by_meta(panel, HudCraftingVocab.KIT_PICKER_META, KIT_TILLAGE) == null)

	# The ONE disable: an item the sim has no queueable recipe for.
	var blocked_band := _kit_band()
	var offers: Array = []
	for offer in blocked_band["craft_offers"]:
		if String((offer as Dictionary).get("recipe_id", "")) == "wayfinding":
			(offer as Dictionary)["queueable"] = false
		offers.append(offer)
	blocked_band["craft_offers"] = offers
	h._hud.update_band_alerts([blocked_band])
	h._hud.open_crafting_panel(blocked_band)
	await h._settle()
	await _press_control(_by_meta(panel, HudCraftingVocab.KIT_MAKE_BUTTON_META, KIT_WAYFINDING) as Control)
	h._assert_hud("crafting/kits — an item with nothing queueable shows its refusal in the recipe cell and DISABLES Start (%s)"
			% [_text_of(_by_meta(panel, HudCraftingVocab.KIT_PICKER_RECIPE_CELL_META, "wayfinding"))],
		_by_meta(panel, HudCraftingVocab.KIT_PICKER_RECIPE_CELL_META, "wayfinding") != null
			and _has_text(_by_meta(panel, HudCraftingVocab.KIT_PICKER_RECIPE_CELL_META, "wayfinding"),
				"Scouts see 1 tile, not 2")
			and (_by_meta(panel, HudCraftingVocab.KIT_PICKER_START_META, KIT_WAYFINDING) as Button).disabled)
	await _press_control(_by_meta(panel, HudCraftingVocab.KIT_PICKER_CANCEL_META, KIT_WAYFINDING) as Control)

	# --- (4) THE QUEUE: a kit order is ONE box
	band = _kit_queue_band(false)
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	panel = h._hud.crafting_panel().panel()
	_assert_the_kit_box_is_collapsed(panel)
	await h._save("crafting_kit_order_collapsed")

	lines = await _kit_lines_from(_by_meta(panel, HudCraftingVocab.KIT_ORDER_RAISE_META, KIT_ORDER_ID) as Control)
	h._assert_hud("crafting/kits — the box's ↑ raises the WHOLE kit (%s)" % [lines],
		lines == ["bench_raise_kit %d %d kit_order %d" % [faction, band_id, KIT_ORDER_ID]])

	await _press_control(_by_meta(panel, HudCraftingVocab.KIT_ORDER_FOLD_META, KIT_ORDER_ID) as Control)
	_assert_the_kit_box_is_unfolded(panel)
	await h._save("crafting_kit_order_unfolded")

	lines = await _kit_lines_from(_queue_control(panel, HudCraftingVocab.ORDER_INCREMENT_META,
		KIT_PART_SLED_INDEX))
	h._assert_hud("crafting/kits — a part's + addresses the PART by its own order index (%s)" % [lines],
		lines == ["bench_order_count %d %d order %d count %d" % [faction, band_id, KIT_PART_SLED_INDEX,
			KIT_ORDER_SLED_COUNT + 1]])
	lines = await _kit_lines_from(_by_meta(panel, HudCraftingVocab.KIT_ORDER_REMOVE_META, KIT_ORDER_ID) as Control)
	h._assert_hud("crafting/kits — the box's ✕ takes the WHOLE kit off (%s)" % [lines],
		lines == ["bench_remove_kit %d %d kit_order %d" % [faction, band_id, KIT_ORDER_ID]])

	# --- (5) a part the sim has STAFFED makes its box WORKING
	band = _kit_queue_band(true)
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	panel = h._hud.crafting_panel().panel()
	_assert_the_kit_box_is_working(panel)
	await h._save("crafting_bench_for_kit")

	# Hand everything back: the recipe book, the panel and the reference band.
	h._hud.update_crafting_catalogues(_materials(), _characteristic_bands(), _recipes(), _craft_knowledge())
	h._hud.close_crafting_panel()
	await h._settle()

func _assert_the_kits_group_reads(panel: CraftingPanel) -> void:
	var kits_head := _group_head(panel, "Kits")
	var gear_head := _group_head(panel, HEAD_KIT)
	h._assert_hud("crafting/kits — the ledger carries a KITS head above GEAR",
		kits_head != null and gear_head != null
			and kits_head.get_global_rect().position.y < gear_head.get_global_rect().position.y)
	var ids: Array = []
	_collect_meta_values(panel, HudCraftingVocab.KIT_ROW_META, ids)
	h._assert_hud("crafting/kits — one row per kit, in config order (%s)" % [ids],
		ids == [KIT_STALKING, KIT_HARVESTING, KIT_TILLAGE, KIT_WAYFINDING, KIT_RANGING])

	# Stalking: spears 4 of 6 and a sled 1 of 6 -> the kit is equipped for 1, and spears are the gap
	# nobody has queued.
	h._assert_hud("crafting/kits — Stalking's role line names its items and its job noun",
		_has_text(panel, "Spears · Sled — hunters"))
	h._assert_hud("crafting/kits — …it is equipped for 1 of 6 (%s)" % [_owned_of(panel, KIT_STALKING)],
		_owned_of(panel, KIT_STALKING) == "1 of 6 equipped")
	h._assert_hud("crafting/kits — …one kit costs each item's suggested recipe, summed (%s)"
			% [_cost_of(panel, KIT_STALKING)],
		_cost_of(panel, KIT_STALKING) == "0.1 stone · 0.5 wood · 3 fibre · 2 hide each")
	var stalking_why := _by_meta(panel, HudCraftingVocab.KIT_REASON_META, KIT_STALKING) as Label
	h._assert_hud("crafting/kits — …and its reason names the units short, red while one is not coming (%s)"
			% [_text_of(stalking_why)],
		_text_of(stalking_why) == "Spears 2 short · Sled 5 short, 1 coming"
			and stalking_why.get_theme_color("font_color") == HudStyle.DANGER)
	# Harvesting: every gap is queued -> a dim line.
	var harvesting_why := _by_meta(panel, HudCraftingVocab.KIT_REASON_META, KIT_HARVESTING) as Label
	h._assert_hud("crafting/kits — a gap that is all queued reads dim, not danger (%s)"
			% [_text_of(harvesting_why)],
		_text_of(harvesting_why) == "Baskets 1 short, 1 coming"
			and harvesting_why.get_theme_color("font_color") == HudStyle.INK_DIM
			and _owned_of(panel, KIT_HARVESTING) == "4 of 5 equipped")
	# Tillage: everyone has a hoe -> a faint reason, and NO row is ever dimmed.
	var tillage_why := _by_meta(panel, HudCraftingVocab.KIT_REASON_META, KIT_TILLAGE) as Label
	h._assert_hud("crafting/kits — a covered kit reads faint (%s)" % [_text_of(tillage_why)],
		_text_of(tillage_why) == "All 4 tillers equipped"
			and tillage_why.get_theme_color("font_color") == HudStyle.INK_FAINT)
	h._assert_hud("crafting/kits — …and no kit row is dimmed, the covered or the unused one included (%s / %s)"
			% [_effective_alpha(_label_with_text(panel, "Tillage kit")),
				_effective_alpha(_label_with_text(panel, "Ranging kit"))],
		is_equal_approx(_effective_alpha(_label_with_text(panel, "Tillage kit")), 1.0)
			and is_equal_approx(_effective_alpha(_label_with_text(panel, "Ranging kit")), 1.0))
	# Wayfinding: nobody has the gear -> the pill, and NO `Not in use` note repeating it under Make.
	h._assert_hud("crafting/kits — a kit nothing claims says Not used once: the pill, no note under Make (%s)"
			% [_owned_of(panel, KIT_WAYFINDING)],
		_owned_of(panel, KIT_WAYFINDING) == "Not used"
			and _by_meta(panel, HudCraftingVocab.KIT_REASON_META, KIT_WAYFINDING) == null)
	# Ranging: nobody on the job -> the same single statement.
	h._assert_hud("crafting/kits — …and so is one nobody's job uses (%s)" % [_owned_of(panel, KIT_RANGING)],
		_owned_of(panel, KIT_RANGING) == "Not used"
			and _by_meta(panel, HudCraftingVocab.KIT_REASON_META, KIT_RANGING) == null)

func _assert_the_picker_opens_on_one_kit(panel: CraftingPanel) -> void:
	var picker := _by_meta(panel, HudCraftingVocab.KIT_PICKER_META, KIT_STALKING)
	h._assert_hud("crafting/kits — Make opens the picker under the Stalking row", picker != null)
	h._assert_hud("crafting/kits — the question counts kits, with no hint beside it",
		_has_text(picker, "Make how many Stalking kits?") and _face_count(panel) == "1")
	h._assert_hud("crafting/kits — columns are ITEM · OWNED · MAKE · RECIPE and nothing about equipped or queued",
		_has_text(picker, "OWNED") and _has_text(picker, "MAKE") and not _has_text(picker, "EQUIPPED")
			and not _has_text(picker, "QUEUED"))
	h._assert_hud("crafting/kits — OWNED reads the units the band holds (×6 spears, ×1 sled), MAKE is the count (%s/%s)"
			% [_text_of(_by_meta(panel, HudCraftingVocab.KIT_PICKER_OWNED_META, "spears")),
				_text_of(_by_meta(panel, HudCraftingVocab.KIT_PICKER_OWNED_META, "sled"))],
		_text_of(_by_meta(panel, HudCraftingVocab.KIT_PICKER_OWNED_META, "spears")) == "×6"
			and _text_of(_by_meta(panel, HudCraftingVocab.KIT_PICKER_OWNED_META, "sled")) == "×1"
			and _text_of(_by_meta(panel, HudCraftingVocab.KIT_PICKER_MAKE_META, "spears")) == "1"
			and _text_of(_by_meta(panel, HudCraftingVocab.KIT_PICKER_MAKE_META, "sled")) == "1")
	h._assert_hud("crafting/kits — one kit queues two items, dim (%s)"
			% [_text_of(_by_meta(panel, HudCraftingVocab.KIT_PICKER_MESSAGE_META, KIT_STALKING))],
		_text_of(_by_meta(panel, HudCraftingVocab.KIT_PICKER_MESSAGE_META, KIT_STALKING))
			== "Queues 2 items as one kit order")

func _assert_the_picker_states_a_shortage(panel: CraftingPanel) -> void:
	var picker := _by_meta(panel, HudCraftingVocab.KIT_PICKER_META, KIT_STALKING)
	h._assert_hud("crafting/kits — two + presses make it 3 kits (%s)" % [_face_count(panel)],
		_face_count(panel) == "3" and _text_of(_by_meta(panel, HudCraftingVocab.KIT_PICKER_MAKE_META, "sled")) == "3")
	var recipes: Array = []
	_collect_meta_values(picker, HudCraftingVocab.KIT_PICKER_RADIO_META, recipes)
	h._assert_hud("crafting/kits — a radio per queueable recipe, each item's suggested one lit (%s)" % [recipes],
		recipes == [SPEARS_BONE_RECIPE, SPEARS_FLINT_RECIPE, SLED_HIDE_RECIPE, SLED_FRAMED_RECIPE]
			and (_radio_for(panel, SPEARS_FLINT_RECIPE)).button_pressed
			and not (_radio_for(panel, SPEARS_BONE_RECIPE)).button_pressed
			and (_radio_for(panel, SLED_HIDE_RECIPE)).button_pressed)
	var message := _by_meta(panel, HudCraftingVocab.KIT_PICKER_MESSAGE_META, KIT_STALKING) as Label
	h._assert_hud("crafting/kits — the footer says what the picked recipes cannot cover (%s)" % [_text_of(message)],
		_text_of(message) == "Short 2.2 hide for all 3"
			and message.get_theme_color("font_color") == HudStyle.DANGER)
	h._assert_hud("crafting/kits — …and Start stays LIVE: a shortage never blocks an order",
		not (_by_meta(panel, HudCraftingVocab.KIT_PICKER_START_META, KIT_STALKING) as Button).disabled)

func _assert_the_picker_clears_when_the_recipe_changes(panel: CraftingPanel) -> void:
	var message := _by_meta(panel, HudCraftingVocab.KIT_PICKER_MESSAGE_META, KIT_STALKING) as Label
	h._assert_hud("crafting/kits — the framed sled is the lit radio now, the hide sled is not",
		(_radio_for(panel, SLED_FRAMED_RECIPE)).button_pressed
			and not (_radio_for(panel, SLED_HIDE_RECIPE)).button_pressed)
	h._assert_hud("crafting/kits — the shortage is gone and the footer says what Start queues (%s)"
			% [_text_of(message)],
		_text_of(message) == "Queues 6 items as one kit order"
			and message.get_theme_color("font_color") == HudStyle.INK_DIM)

func _assert_the_kit_box_is_collapsed(panel: CraftingPanel) -> void:
	var box := _by_meta(panel, HudCraftingVocab.KIT_ORDER_BOX_META, KIT_ORDER_ID)
	h._assert_hud("crafting/kits — the kit order is ONE box", box != null)
	var boxes: Array = []
	_collect_meta_values(panel, HudCraftingVocab.KIT_ORDER_BOX_META, boxes)
	h._assert_hud("crafting/kits — …and exactly one (%s)" % [boxes], boxes.size() == 1)
	h._assert_hud("crafting/kits — its title and its progress (%s / %s)"
			% [_text_of(_by_meta(panel, HudCraftingVocab.KIT_ORDER_TITLE_META, KIT_ORDER_ID)),
				_text_of(_by_meta(panel, HudCraftingVocab.KIT_ORDER_PROGRESS_META, KIT_ORDER_ID))],
		_text_of(_by_meta(panel, HudCraftingVocab.KIT_ORDER_TITLE_META, KIT_ORDER_ID)) == "Stalking kit ×3"
			and _text_of(_by_meta(panel, HudCraftingVocab.KIT_ORDER_PROGRESS_META, KIT_ORDER_ID)) == "2 of 7 made")
	h._assert_hud("crafting/kits — collapsed, it sums its parts on a sub-line (%s)"
			% [_text_of(_by_meta(panel, HudCraftingVocab.KIT_ORDER_SUMMARY_META, KIT_ORDER_ID))],
		_text_of(_by_meta(panel, HudCraftingVocab.KIT_ORDER_SUMMARY_META, KIT_ORDER_ID)) == "Spears 1/3 · Sled 0/3")
	h._assert_hud("crafting/kits — …and shows no part rows",
		_by_meta(panel, HudCraftingVocab.KIT_ORDER_PART_META, null) == null)
	h._assert_hud("crafting/kits — QUEUED, since no part is staffed and not every part waits (%s)"
			% [_text_of(_by_meta(panel, HudCraftingVocab.KIT_ORDER_STATUS_META, KIT_ORDER_ID))],
		_text_of(_by_meta(panel, HudCraftingVocab.KIT_ORDER_STATUS_META, KIT_ORDER_ID)) == "QUEUED")
	h._assert_hud("crafting/kits — the box carries the whole kit's ↑ and ✕ with the tooltip that says what stays",
		_by_meta(panel, HudCraftingVocab.KIT_ORDER_RAISE_META, KIT_ORDER_ID) != null
			and (_by_meta(panel, HudCraftingVocab.KIT_ORDER_REMOVE_META, KIT_ORDER_ID) as Button).tooltip_text
				== "Take the whole kit off the bench — items already made stay in the store")
	h._assert_hud("crafting/kits — the plain order behind the box keeps its own ✕",
		_queue_control(panel, HudCraftingVocab.ORDER_REMOVE_META, KIT_PLAIN_TAIL_INDEX) != null)

func _assert_the_kit_box_is_unfolded(panel: CraftingPanel) -> void:
	var parts: Array = []
	_collect_meta_values(panel, HudCraftingVocab.KIT_ORDER_PART_META, parts)
	h._assert_hud("crafting/kits — unfolded, a row per part at its own order index (%s)" % [parts],
		parts == [KIT_PART_SPEARS_INDEX, KIT_PART_SLED_INDEX])
	h._assert_hud("crafting/kits — …and the sub-line is gone",
		_by_meta(panel, HudCraftingVocab.KIT_ORDER_SUMMARY_META, KIT_ORDER_ID) == null)
	h._assert_hud("crafting/kits — each part has its own − made/count +",
		_queue_control(panel, HudCraftingVocab.ORDER_INCREMENT_META, KIT_PART_SPEARS_INDEX) != null
			and _queue_control(panel, HudCraftingVocab.ORDER_DECREMENT_META, KIT_PART_SLED_INDEX) != null)
	h._assert_hud("crafting/kits — …and NO ↑ or ✕ of its own: the kit moves and goes as one",
		_queue_control(panel, HudCraftingVocab.ORDER_RAISE_META, KIT_PART_SPEARS_INDEX) == null
			and _queue_control(panel, HudCraftingVocab.ORDER_REMOVE_META, KIT_PART_SPEARS_INDEX) == null
			and _queue_control(panel, HudCraftingVocab.ORDER_RAISE_META, KIT_PART_SLED_INDEX) == null
			and _queue_control(panel, HudCraftingVocab.ORDER_REMOVE_META, KIT_PART_SLED_INDEX) == null)
	h._assert_hud("crafting/kits — a part the bench is skipping reads WAITING with the sim's reason (%s / %s)"
			% [_text_of(_by_meta(panel, HudCraftingVocab.KIT_ORDER_PART_STATUS_META, KIT_PART_SLED_INDEX)),
				_text_of(_by_meta(panel, HudCraftingVocab.ORDER_REASON_META, KIT_PART_SLED_INDEX))],
		_text_of(_by_meta(panel, HudCraftingVocab.KIT_ORDER_PART_STATUS_META, KIT_PART_SLED_INDEX)) == "WAITING"
			and _text_of(_by_meta(panel, HudCraftingVocab.ORDER_REASON_META, KIT_PART_SLED_INDEX))
				== KIT_ORDER_SLED_REASON
			and _text_of(_by_meta(panel, HudCraftingVocab.KIT_ORDER_PART_STATUS_META, KIT_PART_SPEARS_INDEX)) == "QUEUED")

func _assert_the_kit_box_is_working(panel: CraftingPanel) -> void:
	h._assert_hud("crafting/kits — …the box is WORKING once a part is staffed, and its ↑ is gone at the head (%s)"
			% [_text_of(_by_meta(panel, HudCraftingVocab.KIT_ORDER_STATUS_META, KIT_ORDER_ID))],
		_text_of(_by_meta(panel, HudCraftingVocab.KIT_ORDER_STATUS_META, KIT_ORDER_ID)) == "WORKING"
			and _by_meta(panel, HudCraftingVocab.KIT_ORDER_RAISE_META, KIT_ORDER_ID) == null)

# ---- fixtures ----------------------------------------------------------------------------------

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

## **THE HURDLING KIT, 8 CROOKS HELD, THE BUILDERS SETTLED AT 5 OF 6.** Reported from play: the ledger said
## `6 of 6 equipped` / `All 6 workers equipped` while the queue head said the builders were short of crooks.
## Both were reading the wire — the ledger the band's held count, the head the settlement — and the
## settlement is the authority: keeping is served before building, so the herd's keepers took three of the
## eight first. The ledger now caps a served pool's short line (`pool_toe`) onto the held count.
const HURDLING_KIT := "hurdling"
const HURDLING_CROOKS_HELD := 8
const HURDLING_BUILDERS := 6
const HURDLING_CROOKS_CLAIMED := 9

func _settled_short_kit_state(base_band: Dictionary) -> void:
	var band := base_band.duplicate(true)
	var needs: Array = band["kit_needs"]
	needs.append(_need(HURDLING_KIT, "Hurdling kit", ["builders", "husbandry"], HURDLING_BUILDERS, [
		_need_item("crook", 1, HURDLING_CROOKS_HELD, 0, HURDLING_CROOKS_CLAIMED, 1, [
			_need_recipe("crook", 1.0, [["bone", 1.0], ["fibre", 2.0]])])]))
	band["kit_needs"] = needs
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting/kits — the hurdling band's panel opens", false)
		return
	var owned := _owned_of(panel, HURDLING_KIT)
	h._assert_hud("crafting/kits — a kit the claims outrun reads \"8 of 9\", the claim not the headcount (%s)" % [owned],
		owned.begins_with("%d of %d" % [HURDLING_CROOKS_HELD, HURDLING_CROOKS_CLAIMED]))
	var texts := _label_texts(panel)
	var said := " | ".join(texts)
	h._assert_hud("crafting/kits — …and the row says one crook is short (%s)" % [said],
		said.contains("Crook 1 short") and not said.contains("All 9 workers equipped"))
	await h._save("crafting_kit_settled_short")
	await _finished_kit_state(base_band)

## **A FINISHED UNIT IS NOT "COMING"** (playtest: `Spears 1 short, 1 coming` over an EMPTY queue). `queued`
## includes units finished at the bench and parked until next turn; `finished` splits them out.
const FINISHED_KIT := "hunting_finished"
const COMING_KIT := "hunting_coming"

func _finished_kit_state(base_band: Dictionary) -> void:
	var band := base_band.duplicate(true)
	var needs: Array = band["kit_needs"]
	var spears_recipe := _need_recipe(SPEARS_FLINT_RECIPE, 1.0, [["stone", 0.1], ["wood", 0.5], ["fibre", 1.0]])
	needs.append(_need(FINISHED_KIT, "Finished kit", ["hunt"], 1, [
		_need_item("spears", 1, 0, 1, 1, 1, [spears_recipe], 1)]))
	needs.append(_need(COMING_KIT, "Coming kit", ["hunt"], 1, [
		_need_item("spears", 1, 0, 1, 1, 1, [spears_recipe], 0)]))
	band["kit_needs"] = needs
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting/kits — the finished-kit band's panel opens", false)
		return
	var finished_why := _text_of(_by_meta(panel, HudCraftingVocab.KIT_REASON_META, FINISHED_KIT))
	h._assert_hud("crafting/kits — a finished spear reads `finished, arrives next turn`, never `coming` (%s)"
			% [finished_why],
		finished_why == "Spears 1 short, 1 finished, arrives next turn" and not finished_why.contains("coming"))
	var coming_why := _text_of(_by_meta(panel, HudCraftingVocab.KIT_REASON_META, COMING_KIT))
	h._assert_hud("crafting/kits — a spear the queue still owes keeps `, 1 coming` (%s)" % [coming_why],
		coming_why == "Spears 1 short, 1 coming")
	h._assert_hud("crafting/kits — a finished unit covers the gap, so the reason reads dim, not danger",
		(_by_meta(panel, HudCraftingVocab.KIT_REASON_META, FINISHED_KIT) as Label).get_theme_color(
			"font_color") == HudStyle.INK_DIM)
	await h._save("crafting_kit_finished")
	await _held_at_zero_kit_state(base_band)

## **A ROW HELD AT 0 WORKERS IS NOT A HARVESTER** (Goosefen: `2 of 2 equipped` / `All 2 harvesters equipped` with one
## forager). The held row still asks one head, so the kit's `claimed` is 2.0 against 5 baskets held; the people
## count reads the rows' own `workers` and the `kit_toe` line, so it says 1 of 1 and the singular noun.
const ZERO_ROW_BASKETS := 5

func _held_at_zero_kit_state(base_band: Dictionary) -> void:
	var band := base_band.duplicate(true)
	var basket_recipe := _need_recipe(BASKETS_REED_RECIPE, 1.0, [["fibre", 2.0], ["hide", 0.2]])
	band["kit_needs"] = [
		_need(KIT_HARVESTING, "Harvesting kit", ["forage"], 1, [
			_need_item("baskets", 1, ZERO_ROW_BASKETS, 0, 2.0, 0, [basket_recipe])])]
	band["labor_assignments"] = [
		{"kind": "forage", "workers": 1, "kit_id": KIT_HARVESTING, "kitted_staffed": 1,
			"kit_toe": [{"item_id": "baskets", "required": 1.0, "filled": 1.0}]},
		{"kind": "forage", "workers": 0, "kit_id": KIT_HARVESTING, "kitted_staffed": 0,
			"kit_toe": [{"item_id": "baskets", "required": 1.0, "filled": 1.0}]}]
	h._hud.update_band_alerts([band])
	h._hud.open_crafting_panel(band)
	await h._settle()
	var panel: CraftingPanel = h._hud.crafting_panel().panel()
	if panel == null:
		h._assert_hud("crafting/kits — the held-at-0 band's panel opens", false)
		return
	var owned := _owned_of(panel, KIT_HARVESTING)
	var why := _text_of(_by_meta(panel, HudCraftingVocab.KIT_REASON_META, KIT_HARVESTING))
	h._assert_hud("crafting/kits — a row held at 0 is not a harvester: `1 of 1 equipped`, `All 1 harvester equipped` (%s / %s)"
			% [owned, why],
		owned == "1 of 1 equipped" and why == "All 1 harvester equipped")
	await h._save("crafting_kit_held_at_zero")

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
		"done": KIT_ORDER_DONE}]
	band["bench"] = bench
	return band

# ---- finders -----------------------------------------------------------------------------------

## The first node carrying `meta` — valued `value` when one is given (compared as text, so an int meta and
## its text face both match), any value when `null`.
func _by_meta(node: Node, meta: String, value: Variant) -> Node:
	if node == null:
		return null
	if node.has_meta(meta) and (value == null or str(node.get_meta(meta)) == str(value)):
		return node
	for child in node.get_children():
		var found := _by_meta(child, meta, value)
		if found != null:
			return found
	return null

## Every value `meta` is carried with under `node`, in tree order.
func _collect_meta_values(node: Node, meta: String, into: Array) -> void:
	if node.has_meta(meta):
		into.append(node.get_meta(meta))
	for child in node.get_children():
		_collect_meta_values(child, meta, into)

## The count of kits the open picker's stepper face carries on its meta, `""` when no picker is open.
func _face_count(panel: Node) -> String:
	var face := _by_meta(panel, HudCraftingVocab.KIT_PICKER_FACE_META, null)
	return "" if face == null else str(face.get_meta(HudCraftingVocab.KIT_PICKER_FACE_META))

## A Label's (or Button's) text, `""` for a missing node.
func _text_of(node: Node) -> String:
	if node is Label:
		return (node as Label).text
	if node is Button:
		return (node as Button).text
	return ""

func _has_text(node: Node, text: String) -> bool:
	return node != null and _label_texts(node).has(text)

## The kit row's owned cell, read as the player reads it: the labels joined by a space.
func _owned_of(panel: Node, kit_id: String) -> String:
	var cell := _by_meta(panel, HudCraftingVocab.KIT_OWNED_META, kit_id)
	return "" if cell == null else " ".join(_label_texts(cell))

## The kit row's cost cell: the clauses run together, then the `each` line.
func _cost_of(panel: Node, kit_id: String) -> String:
	var cell := _by_meta(panel, HudCraftingVocab.KIT_COST_META, kit_id)
	if cell == null:
		return ""
	var texts := _label_texts(cell)
	var each: String = texts.pop_back()
	return "".join(texts) + " " + each

func _radio_for(panel: Node, recipe_id: String) -> CheckBox:
	return _by_meta(panel, HudCraftingVocab.KIT_PICKER_RADIO_META, recipe_id) as CheckBox

## Press `control` and answer the command LINES the kit and bench verbs would send, off the real relay.
func _kit_lines_from(control: Control) -> Array:
	var lines: Array = []
	var on_enqueue := func(p: Dictionary) -> void:
		lines.append(String(MAIN_SCRIPT.format_bench_enqueue_kit(p).get("line", "")))
	var on_remove := func(p: Dictionary) -> void:
		lines.append(String(MAIN_SCRIPT.format_bench_remove_kit(p).get("line", "")))
	var on_raise := func(p: Dictionary) -> void:
		lines.append(String(MAIN_SCRIPT.format_bench_raise_kit(p).get("line", "")))
	var on_count := func(p: Dictionary) -> void:
		lines.append(String(MAIN_SCRIPT.format_bench_order_count(p).get("line", "")))
	h._hud.bench_enqueue_kit_requested.connect(on_enqueue)
	h._hud.bench_remove_kit_requested.connect(on_remove)
	h._hud.bench_raise_kit_requested.connect(on_raise)
	h._hud.bench_order_count_requested.connect(on_count)
	await _press_control(control)
	h._hud.bench_enqueue_kit_requested.disconnect(on_enqueue)
	h._hud.bench_remove_kit_requested.disconnect(on_remove)
	h._hud.bench_raise_kit_requested.disconnect(on_raise)
	h._hud.bench_order_count_requested.disconnect(on_count)
	return lines

# ---- every hand on a sim-staffed row ---------------------------------------------------------------

const STAFFED_HANDS_WORKING_AGE := 18
const STAFFED_HANDS_CREWS: Array[int] = [10, 8]
const STAFFED_HANDS_FAUNA: Array[String] = ["fx_herd_a", "fx_herd_b"]

# ---- THE BAND PANEL'S SPOILAGE LINE (HudStorageVocab) --------------------------------

const STORAGE_SPOIL_FLESH := 0.5
const STORAGE_SPOIL_FRESH_PLANT := 0.2
const STORAGE_RACK_RUNG := "camp_stores:drying_rack"
const STORAGE_PIT_RUNG := "food_stores:storage_pit"
const STORAGE_RACK_SAVED := 0.4
const STORAGE_PIT_SAVED := 0.3
const STORAGE_WOOD_NEEDED := 8.0
const STORAGE_WOOD_SHORT_ON_HAND := 5.0

func _ladder_fixture() -> Array:
	return [
		{"rung_key": "drying_rack", "branch": "camp_stores", "order": 2, "display_name": "Drying rack"},
		{"rung_key": "storage_pit", "branch": "food_stores", "order": 1, "display_name": "Storage pit"},
	]

## The reference band carrying `spoil_ahead` and two `storage_saves` rows: a rack whose lesson is known with a
## wood gap, and a pit already declared.
func _storage_band(wood_on_hand: float, pit_declared: bool = true) -> Dictionary:
	var band := _crafting_band()
	band["spoil_ahead"] = [
		{"keeping": "flesh", "food": STORAGE_SPOIL_FLESH},
		{"keeping": "fresh_plant", "food": STORAGE_SPOIL_FRESH_PLANT},
	]
	band["storage_saves"] = [
		{"rung": STORAGE_RACK_RUNG, "keeping": "flesh", "food_saved": STORAGE_RACK_SAVED,
			"lesson_known": true, "declared": false, "material_id": "wood",
			"material_needed": STORAGE_WOOD_NEEDED, "material_on_hand": wood_on_hand, "tile_kept": false},
		{"rung": STORAGE_PIT_RUNG, "keeping": "dry", "food_saved": STORAGE_PIT_SAVED,
			"lesson_known": true, "declared": pit_declared, "material_id": "wood",
			"material_needed": STORAGE_WOOD_NEEDED, "material_on_hand": wood_on_hand, "tile_kept": true},
	]
	return band

## The surplus spoilage form: the band brings in more than it eats, so the warning says why and what to do.
const SURPLUS_INCOME := 26.8
const SURPLUS_NEED := 14.7
const LUMPY_INCOME := 9.0
const SURPLUS_LEADER := "Zeke"

func _surplus_band(base: Dictionary, income: float, chief_owns_food: bool, leader_kind: int = HudFormat.LEADER_KIND_CHIEF) -> Dictionary:
	var band := base.duplicate(true)
	band["name"] = "Ashfell"
	# The STEADY income the Food line's net is made of: the realized yield of the band's hunt row.
	band["labor_assignments"] = [{"kind": "hunt", "realized_yield": income}]
	band["food_need"] = SURPLUS_NEED
	band["leader_kind"] = leader_kind
	band["leader_name"] = SURPLUS_LEADER
	band["band_orders"] = [{"kind": "food", "chief_owned": chief_owns_food, "has_consumers": false}]
	return band

func _spoil_text(band: Dictionary) -> String:
	h._hud.update_band_alerts([band])
	h._hud.show_unit_selection(band)
	await h._settle()
	return String(h._hud.occupant_detail.get_parsed_text())

const STORAGE_Q := preload("res://tools/ui_preview/node_query.gd")

## The Spoiling issue (#1008) the Food row's mark and card carry for `band`, `{}` when none.
func _spoil_issue(band: Dictionary) -> Dictionary:
	for issue in VitalsIssues.food_issues(band, _ladder_fixture(), {}):
		if String(issue["title"]) == HudVitalsVocab.TITLE_SPOILING:
			return issue
	return {}

func _action_labels(issue: Dictionary) -> Array:
	return (issue.get("actions", []) as Array).map(func(a): return String(a["label"]))

func _chip_texts(issue: Dictionary) -> Array:
	return (issue.get("chips", []) as Array).map(func(c): return String(c["text"]))

## Open the Food popover on `band` (the drawer's own disclosure run), returning the cards' plain text.
func _open_food_cards(band: Dictionary) -> String:
	var key := DetailFormat.breakdown_key(HudDisclosureVocab.BREAKDOWN_KIND_FOOD, band)
	var meta := HudDisclosureVocab.BREAKDOWN_TOGGLE_META_PREFIX + key
	var run_label := STORAGE_Q.find_url_label(h._hud, meta)
	h._assert_hud("the Food label's run is followed by a SIBLING url run (the mark) with the same toggle meta",
		run_label != null and run_label.text.contains("[/url] [url=%s]" % meta)
		and run_label.text.contains(SymbolSprites.SPRITE_PATHS[SymbolSprites.KEY_INFO]) == (
			VitalsIssues.worst_tone(VitalsIssues.food_issues(band, _ladder_fixture(), {})) == HudVitalsVocab.TONE_INFO))
	var clicked := STORAGE_Q.click_disclosure(h._hud, key)
	h._assert_hud("the Food row offers its popover (%s)" % key, clicked)
	await h._settle()
	return STORAGE_Q.cards_text(h._hud)

func _close_food_popover(band: Dictionary) -> void:
	STORAGE_Q.click_disclosure(h._hud, DetailFormat.breakdown_key(HudDisclosureVocab.BREAKDOWN_KIND_FOOD, band))

## The sentences are gone from the vitals (#1008) and the row is ONE line: no spoil text under Food.
func _assert_no_spoil_sentence(label: String, text: String) -> void:
	h._assert_hud("%s: no spoilage sentence is printed under the Food row" % label,
		not text.contains("spoils uneaten") and not text.contains("will spoil") and not text.contains("grows more than it eats")
			and not text.contains("Move people") and not text.contains("Lower "))

func _spoil_surplus_states(base: Dictionary) -> void:
	var open_store := _storage_band(STORAGE_WOOD_SHORT_ON_HAND, false)
	var chief_band := _surplus_band(open_store, SURPLUS_INCOME, true)
	var chief_text := await _spoil_text(chief_band)
	_assert_no_spoil_sentence("surplus chief", chief_text)
	var chief_issue := _spoil_issue(chief_band)
	h._assert_hud("surplus (income above need) spoilage is INFO, the net beside it positive",
		chief_issue.get("tone", "") == HudVitalsVocab.TONE_INFO and DetailFormat.band_net_food(chief_band) > 0.0)
	h._assert_hud("surplus + chief-owned food + an open store: the rack's saving is the primary action, then `Lower food target ›`",
		_action_labels(chief_issue) == ["Drying rack · saves 0.4 ›", HudVitalsVocab.ACTION_LOWER_FOOD_TARGET]
		and chief_issue["actions"][0]["primary"] == true
		and String(chief_issue["actions"][0]["action"]) == String(HudVitalsVocab.ACTION_WORK_TAB_GROUNDWORK))
	h._assert_hud("...and a chip per keeping class (meat, greens)",
		_chip_texts(chief_issue) == ["meat 0.5", "greens 0.2"])
	var chief_cards := await _open_food_cards(chief_band)
	await h._save("storage_spoil_surplus_chief")
	h._assert_hud("...the open Food popover shows the Spoiling card with its legend and the buttons",
		chief_cards.contains("Spoiling") and chief_cards.contains("0.7 a turn") and chief_cards.contains("Rots")
		and chief_cards.contains("Lower food target ›") and chief_cards.contains("Drying rack · saves 0.4 ›"))
	h._assert_hud("...rendered as an INFO card", STORAGE_Q.popover_cards(h._hud).size() >= 1
		and String(STORAGE_Q.popover_cards(h._hud)[0].get_meta("vitals_issue_tone")) == HudVitalsVocab.TONE_INFO)
	_close_food_popover(chief_band)
	var bare_band := _surplus_band(base, SURPLUS_INCOME, true)
	var bare_text := await _spoil_text(bare_band)
	var bare_issue := _spoil_issue(bare_band)
	await h._save("storage_spoil_surplus_chief_nostore")
	h._assert_hud("surplus + chief-owned food, store already being built: the `being built` chip, no saves action",
		_chip_texts(bare_issue).any(func(c): return String(c).ends_with("being built"))
		and _action_labels(bare_issue) == [HudVitalsVocab.ACTION_LOWER_FOOD_TARGET])
	_assert_no_spoil_sentence("chief, no store", bare_text)
	var council_text := await _spoil_text(_surplus_band(base, SURPLUS_INCOME, true, HudFormat.LEADER_KIND_ELDER_COUNCIL))
	await h._save("storage_spoil_surplus_council")
	_assert_no_spoil_sentence("elders' council", council_text)
	var player_band := _surplus_band(open_store, SURPLUS_INCOME, false)
	var player_text := await _spoil_text(player_band)
	var player_issue := _spoil_issue(player_band)
	await h._save("storage_spoil_surplus_player")
	h._assert_hud("surplus + player-owned food + an open store: `Fewer on food ›`, never `Lower food target ›`",
		_action_labels(player_issue) == ["Drying rack · saves 0.4 ›", HudVitalsVocab.ACTION_FEWER_ON_FOOD])
	_assert_no_spoil_sentence("player", player_text)
	var lumpy_band := _surplus_band(base, LUMPY_INCOME, true)
	var lumpy_text := await _spoil_text(lumpy_band)
	var lumpy_issue := _spoil_issue(lumpy_band)
	await h._save("storage_spoil_lumpy")
	h._assert_hud("income not above need: spoilage is WARN, beside a non-positive net, with no food-order action",
		DetailFormat.band_net_food(lumpy_band) <= 0.0 and lumpy_issue.get("tone", "") == HudVitalsVocab.TONE_WARN
		and not _action_labels(lumpy_issue).has(HudVitalsVocab.ACTION_LOWER_FOOD_TARGET)
		and not _action_labels(lumpy_issue).has(HudVitalsVocab.ACTION_FEWER_ON_FOOD))
	_assert_no_spoil_sentence("lumpy", lumpy_text)
	# A lesson not yet learned reads the `needs Storage` chip.
	var unlearned := _surplus_band(open_store, LUMPY_INCOME, true)
	for row in unlearned["storage_saves"]:
		row["lesson_known"] = false
	h._assert_hud("an unlearned store reads the `needs Storage` chip and offers no saves action",
		_chip_texts(_spoil_issue(unlearned)).has(HudVitalsVocab.CHIP_NEEDS_STORAGE)
		and not _action_labels(_spoil_issue(unlearned)).any(func(a): return String(a).contains("saves")))
	# Starving AND spoiling: two cards, the danger one first.
	var both := _surplus_band(open_store, SURPLUS_INCOME, true)
	both["food_shortfall"] = STORAGE_STARVING_SHORTFALL
	both["food_consumption"] = SURPLUS_NEED - STORAGE_STARVING_SHORTFALL
	var both_text := await _spoil_text(both)
	var both_cards := await _open_food_cards(both)
	await h._save("storage_spoil_starving")
	var both_tones: Array = STORAGE_Q.popover_cards(h._hud).map(func(c): return String(c.get_meta("vitals_issue_tone")))
	h._assert_hud("starving + spoiling: a danger `Went hungry` card first, then the info `Spoiling` card (got %s)" % str(both_tones),
		both_tones == [HudVitalsVocab.TONE_DANGER, HudVitalsVocab.TONE_INFO]
		and both_cards.contains(HudVitalsVocab.TITLE_WENT_HUNGRY) and both_cards.contains(HudVitalsVocab.ACTION_MORE_HANDS))
	_assert_no_spoil_sentence("starving + spoiling", both_text)
	h._assert_hud("...and the old starving sentence is gone", not both_text.contains("people are starving"))
	_close_food_popover(both)

const STORAGE_STARVING_SHORTFALL := 2.0

func _storage_states() -> void:
	h._hud.update_ladder_rungs(_ladder_fixture())
	var band := _storage_band(STORAGE_WOOD_SHORT_ON_HAND)
	# The band panel's food side, on the short-wood band.
	h._hud.close_crafting_panel()
	h._hud.update_band_alerts([band])
	h._hud.show_unit_selection(band)
	await h._settle()
	await h._save("storage_spoil_band")
	await _spoil_surplus_states(band)
	h._hud._band_labor._player_bands = []
	h._hud._band_labor._player_band = BandFx.band_fixture()
	await h._settle()
