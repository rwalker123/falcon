class_name RungLadder
extends RefCounted

## **All-`static`, stateless** shared LADDER-TRACK layer — the one answer to *"what does this source's
## branch hold, where does it stand on it, and how far may the player send it?"*
##
## **WHY IT EXISTS AT ALL.** `RungGates` answers *"may this source climb its NEXT rung"*, which is the
## right question for a MARK. A destination picker asks a different one: the sim stores **one position
## per source** in cumulative work units and a declared build names a **destination rung**, climbing
## every rung between where the source stands and where it was sent
## (`docs/plan_standing_upkeep.md` §2.8). So the surface has to state the WHOLE branch — the rungs
## already paid for, the one the source stands on, the ones it could be taken to, and the ones it
## cannot — and `next_rung_ready` structurally cannot say any of that.
##
## ⛔ **IT RE-DERIVES NEITHER THE WORK NOR THE TURNS.** A leg's owing and its chained date are the
## sim's (`SourceForecast.build_legs`), read where the declared build publishes them. A rung NO build
## covers has no leg, and its owing is the per-rung `workCost − workDone` pair the wire publishes for
## exactly this purpose — the same two numbers `forage::plant_build_legs` subtracts, which the sim's
## own `patch_rung_work_done` calls *"a readout, not a second authority"*. **The TURNS have no such
## pair**: they are chained by the sim, so a rung with no leg states no date at all rather than a
## number this surface has no right to.
##
## **WHY ITS OWN FILE.** It is called by the work board's row (the `⌃` mark's track) and by nothing
## else *yet*, and it would have been a private method there — except that `BandPanelController` is a
## controller and this is arithmetic over a wire dict, which is the split
## `.claude/rules/client/hud-modules.md` draws between a controller and a shared layer. The same
## measurement that produced `SourceForecast`, `RungGates` and `KitRoster`.
##
## **STATELESS IS THE INVARIANT** — no node, no `_hud`, no snapshot cache. The one piece of HUD state
## the gates need, **faction knowledge**, is threaded in as a `knowledge` PARAMETER exactly as
## `RungGates` threads it, and the ROW BUILDER takes its press handler as a `Callable`.
##

# ---- THE FIVE STATES ------------------------------------------------------------------------------
#
# Read them as one enumeration: every rung of a branch is in exactly one, and the track's whole job is
# to make which one obvious at a glance.

## Already paid for. **It contributes NOTHING to the figures**, which is the property the readout most
## has to make obvious: a previous improvement is a RECEIPT, NOT A DISCOUNT — the player is never
## asked to buy work they have already bought, and is never offered it back either.
const STATE_BANKED := "banked"
## The rung the source stands on today — the highest banked one, or the branch's wild floor.
const STATE_STANDING := "standing"
## Above the standing rung and BELOW the destination a declared build names: a leg the climb will lay
## on its way, not a thing the player chose for itself.
const STATE_PATH := "path"
## The destination a declared build names. The climb ends here and the build ends with it.
const STATE_TARGET := "target"
## Reachable on this branch and refused — by knowledge, by this source's own state, or outright by
## what the species or the ground will admit. **A locked rung stays VISIBLE**: a track exists to say
## what the branch holds, and a rung silently missing from it reads as a shorter ladder rather than as
## one this source cannot climb.
const STATE_LOCKED := "locked"
## Above the standing rung, ungated, and not on any chosen path — a destination the player may pick.
const STATE_OPEN := "open"

## The row keys `track` publishes and `build_track` renders. **Named**, because producer and reader are
## different scripts and a typo in a `get` here is a silent empty row.
const ROW_RUNG_KEY := "rung"
const ROW_IMPROVEMENT_KEY := "improvement"
const ROW_NAME_KEY := "name"
## The verb whose bundled art (`HudSprites.for_policy`) stands in for the glyph leading the row's name.
const ROW_VERB_ART_KEY := "verb_art"
const ROW_STATE_KEY := "state"
const ROW_WORK_KEY := "work_remaining"
const ROW_TURNS_KEY := "turns_remaining"
const ROW_REASONS_KEY := "reasons"
const ROW_SELECTABLE_KEY := "selectable"

## ⛔ **THE THREE KEYS THE ROUTE BRANCH ADDS, AND EVERY ONE IS OPTIONAL.** A row that carries none of
## them renders exactly as it always did, which is what keeps the plant and animal tracks untouched by
## a cut made for roads.
##
## `ROW_FACE_KEY` is a FINISHED right-hand face. The other two branches let `_row_face` derive one
## from the state and the figures; a road row states `<figure> · <nearest refusal>`, which is a
## composition only its producer can make — it alone knows which refusal is nearest.
##
## `ROW_TOOLTIP_KEY` is the row's hover, and it is where the payoff, the standing bill, the
## remoteness and EVERY refusal went when the row was cut to one line. **Nothing was deleted; it
## moved here**, which is why the harness asserts hovers and not only visible text.
##
## `ROW_NAME_WIDTH_KEY` overrides the shared name column. See `HudRouteVocab.ROAD_LADDER_NAME_WIDTH`:
## the route faces are wider and its rung names are shorter, so the column moves the pixels across
## rather than widening a card the other two branches share.
const ROW_FACE_KEY := "face"
const ROW_TOOLTIP_KEY := "tooltip"
## A route rung's price, whatever the face says, and a refused one's short refusal.
const ROW_PRICE_KEY := "price"
const ROW_GATE_KEY := "gate"
const ROW_NAME_WIDTH_KEY := "name_width"

## **THE TWO PRICE-ASIDE KEYS, BESIDE `ROW_REASONS_KEY` AND DELIBERATELY NOT INSIDE IT.** That array
## means *why this rung is refused*, and a price is not a refusal — a LOCKED rung carries both, which
## is the whole reason they could not share one key.
##
## `ROW_BUILD_ASIDES_KEY` is what raising the rung EATS — the pile, and beneath it the stall warning
## when the band's shelf cannot cover it. `ROW_HOLD_ASIDES_KEY` is what holding it costs every turn.
## Both are arrays of `{RUNG_ASIDE_TEXT_KEY, RUNG_ASIDE_WARN_KEY}` rather than of bare strings,
## because the stall line is the one aside on this card that is not quiet: it is the reading that
## should stop the player, and an aside array of strings has nowhere to say so.
const ROW_BUILD_ASIDES_KEY := "build_asides"
const ROW_HOLD_ASIDES_KEY := "hold_asides"

const ROW_MAX_BUILDERS_KEY := "max_builders"

## Absent means `false`; only `route_track` writes it, and only on an ordered rung.
const ROW_ROUTE_BUILDING_KEY := "route_building"
## How far the rung being built has got, `0..1`, set beside `ROW_ROUTE_BUILDING_KEY` so the in-flight
## row can fill to it. The row is then a STOP (`build_track`'s `on_stop`), not a pick.
const ROW_PROGRESS_KEY := "progress"
## A LOCKED row's blocker — the craft's name, or the refusal's own short clause — as its `🔒` states
## it.
const ROW_BLOCKER_KEY := "blocker"
## The lock as a whole sentence, for the place beside a shut button.
const ROW_WHY_KEY := "why"
## The ground or the animal will never take this rung: nothing the player does opens it.
const ROW_NEVER_KEY := "never"

## One aside's two fields. `warn` picks the ink at render (`build_aside`), so the producer decides
## severity and the renderer never sniffs the text for it.
const RUNG_ASIDE_TEXT_KEY := "text"
const RUNG_ASIDE_WARN_KEY := "warn"

## A rung whose owing this layer cannot state at all — the wire prices no such job on this source.
## Distinct from `0.0`, which is a real reading meaning *nothing left to pay*.
const WORK_UNKNOWN := -1.0

# ---- THE CROP STEP'S KEYS ------------------------------------------------------------------------
#
# The two SOURCE keys this layer reads for a plant rung's crop, spelled once because they take the
# caller's `prefix` and a bare read on a `patch_`-prefixed `tile_info` silently answers nothing —
# the trap `hud_compose_vocab.gd` → `BARE_FORECAST_PREFIX` carries the long form of.
const CROP_COMPOSITION_KEY := "composition"
const CROP_COMMITTED_SPECIES_KEY := "committed_species"

## The row keys `crop_choices` publishes and `build_crop_step` renders, `track`'s own convention.
const CROP_SPECIES_KEY := "species"
const CROP_LABEL_KEY := "label"
## The plant's crop ROLE; the row's label keeps the role's glyph as its lead and the button swaps it
## for the role's art (`Button.icon`) at render time.
const CROP_ROLE_KEY := "role"
## The `icon_max_width` of a crop row's role art, tracking the row's font.
const CROP_ROW_ICON_PX := HudWorkVocab.RUNG_TRACK_ROW_FONT_SIZE
## What this crop would COST and what it would PAY, as one aside beneath the row. It was
## `CROP_PAYOFF_KEY` while a crop row carried payoffs alone; a key named for the payoffs while
## holding a price is how a reader comes to believe the work figure is one.
const CROP_FACE_KEY := "face"

## **THE PER-CROP SOW PRICE, AND ITS ABSENCE IS A REFUSAL** (`FloraShareInfo.sowWorkCost`, carried
## onto the basket entry by `SourceForecast.flora_basket_entries` with its own presence key). A plant
## the wire prices no Sow for is one that cannot climb to a Field on this ground — the tile-specific
## legality the species-global `can_sow` ceiling flag structurally cannot express — so it is the same
## predicate the sim's own `default_species_for_rung` filters on.

## **THE WIRE'S OWN SPELLING OF *let the sim choose*** — a real instruction rather than an absent one,
## which is why it is a named empty string and not a sentinel. `Main.format_assign_labor` omits the
## species token for it, and the sim then commits to the tile's dominant legal plant.
const CROP_SIM_PICKS := ""

## The key a track gives the branch ROOT, which has no quote of its own (a source stands on it before
## anything is built). Nothing joins on it; it only has to be stable and not collide with a real rung.
const ROOT_RUNG_KEY := "root"

## **THE WHOLE BRANCH, BOTTOM RUNG FIRST — one row per rung, in CLIMB order.**
##
## The order is the wire's own (`SourceForecast.rung_branch_for_kind`) and it is load-bearing twice
## over: the standing rung is the HIGHEST done one, so a branch walked out of order marks the wrong
## rung as banked; and a destination's path is every rung between standing and it, which is a range
## over this list.
##
## `kind` is a LABOR kind (`forage` / `hunt`), `source` the RAW wire source dict, `prefix` the spelling
## its keys are in, `improvement` the assignment's declared verb (the second axis) and `knowledge` the
## faction's `{track: progress}` row.
## `band` is the band the `⌃` was opened from, read for ONE thing — its `material_store`, which is
## what the stall warning weighs a rung's pile against. `{}` (the default) simply drops that aside: a
## caller with no band in hand states the price and not the shortfall, which is the honest half.
static func track(kind: String, source: Dictionary, prefix: String, improvement: String,
        knowledge: Dictionary, band: Dictionary = {}, labels: Dictionary = {}) -> Array[Dictionary]:
    source = RungGates.seen_by_band(source, band)
    var rows: Array[Dictionary] = []
    # **THE BRANCH IS THE SOURCE'S OWN QUOTES** (issue #175): the root (which has no quote) and then one
    # entry per rung above it, in climb order, so a fourth step the config adds is a row here with no edit.
    var branch: Array = [{}]
    branch.append_array(RungQuotes.quotes(source, prefix))
    var standing := _standing_index(branch)
    var destination := _index_of_improvement(branch,
        SourceForecast.build_destination_rung(source, prefix))
    # …and the legs that entry still owes, keyed by rung so a row can ask for its own. The list is
    # EMPTY on an unqueued source, which is why every figure below has a no-leg answer.
    var legs := _legs_by_rung(source, prefix)
    var gates := _gates(kind, source, prefix, knowledge)
    # **THE PILE THE WIRE QUOTES BELONGS TO EXACTLY ONE ROW** — the rung directly above where the
    # source stands, which is the only one `buildMaterialCost` prices (see
    # `SourceForecast.FORECAST_BUILD_MATERIAL_COST_KEY`). Held as an index rather than re-tested per
    # row so a track can never quote one rung's pile against another rung's name.
    var priced_index := standing + 1
    var pile: Array[Dictionary] = SourceForecast.material_payoff_rows(
        (branch[priced_index] as Dictionary).get(RungQuotes.KEY_BUILD_MATERIAL, [])) \
        if priced_index < branch.size() else ([] as Array[Dictionary])
    var store := _material_store(band)
    # **THE PATH IS BLOCKED FROM BELOW.** A climb lays every leg between where the source stands and
    # where it was sent, so a barred rung bars everything above it — and the honest thing to state on
    # the rung above is the refusal that actually happened, further down.
    var blocking_row := {}
    for index in range(branch.size()):
        var quote: Dictionary = branch[index]
        var rung_key := String(quote.get(RungQuotes.KEY_RUNG, ROOT_RUNG_KEY))
        var verb := RungQuotes.verb_of(quote)
        var row := {
            ROW_RUNG_KEY: rung_key,
            ROW_IMPROVEMENT_KEY: verb,
            ROW_NAME_KEY: _rung_name(verb, source, prefix),
            ROW_VERB_ART_KEY: verb,
            ROW_WORK_KEY: WORK_UNKNOWN,
            ROW_TURNS_KEY: SourceForecast.BUILD_TURNS_NO_ESTIMATE,
            ROW_REASONS_KEY: [] as Array[String],
            ROW_BUILD_ASIDES_KEY: [] as Array[Dictionary],
            ROW_HOLD_ASIDES_KEY: [] as Array[Dictionary],
            ROW_SELECTABLE_KEY: false,
        }
        if index < standing:
            row[ROW_STATE_KEY] = STATE_BANKED
            rows.append(row)
            continue
        if index == standing:
            row[ROW_STATE_KEY] = STATE_STANDING
            rows.append(row)
            continue
        # A rung ABOVE the standing one. Its own refusal first, then whatever refused below it.
        var reasons := _rung_refusals(kind, source, prefix, verb, gates)
        # The rung that bars this one from below, by its bare word — `""` when this rung's refusal is
        # its own. The locked face names it (`Tended Patch first`).
        var blocked_below := ""
        if reasons.is_empty() and not blocking_row.is_empty():
            blocked_below = DetailFormat.rung_badge_word(String(blocking_row[ROW_IMPROVEMENT_KEY]),
                source, prefix)
            reasons = [HudFloraVocab.GATE_REASON_PATH_BLOCKED_FORMAT % [
                String(blocking_row[ROW_NAME_KEY]),
                String((blocking_row[ROW_REASONS_KEY] as Array)[0])]]
        row[ROW_WORK_KEY] = _work_remaining(source, prefix, verb, legs, rung_key)
        row[ROW_TURNS_KEY] = _leg_turns(legs, rung_key)
        # **THE PRICE ASIDES GO ON EVERY ROW ABOVE THE STANDING RUNG, LOCKED ONES INCLUDED.** A rung
        # the branch refuses is still a rung the player may plan toward, and a price hidden behind a
        # refusal is a price nobody can plan against — which is exactly the state a player who has
        # never woven a hurdle is in when they look at a pen.
        if index == priced_index:
            row[ROW_BUILD_ASIDES_KEY] = _build_price_asides(pile, store, "", true, _raw_material_store(band))
        row[ROW_HOLD_ASIDES_KEY] = _hold_price_asides(source, prefix, verb)
        if not reasons.is_empty():
            row[ROW_STATE_KEY] = STATE_LOCKED
            row[ROW_REASONS_KEY] = reasons
            # The rung as the unlock sentence names it — the bare word (`Field`), not the row's glyphed
            # name, which reads `a ▦ Field` in a sentence.
            _lock_row(row, _track_lock(kind, source, prefix, verb, reasons, knowledge, labels,
                DetailFormat.rung_badge_word(verb, source, prefix), blocked_below), _track_figure(row))
            if blocking_row.is_empty():
                blocking_row = row
        elif index == destination:
            row[ROW_STATE_KEY] = STATE_TARGET
            row[ROW_SELECTABLE_KEY] = true
        elif destination > index:
            row[ROW_STATE_KEY] = STATE_PATH
            row[ROW_SELECTABLE_KEY] = true
        else:
            row[ROW_STATE_KEY] = STATE_OPEN
            row[ROW_SELECTABLE_KEY] = true
        rows.append(row)
    _mark_building_row(rows, kind, source, prefix, improvement)
    return rows

## **THE RUNG THE CREW IS RAISING RIGHT NOW** carries `ROW_ROUTE_BUILDING_KEY` and its progress, so
## `build_track` can draw it as the stop button. It is the leg in flight (`RungGates.leg_in_progress`), the
## same rung the work strip's chip fills for, so the chip and this row are about one rung. A banked,
## standing or refused row is never marked.
static func _mark_building_row(rows: Array[Dictionary], kind: String, source: Dictionary,
        prefix: String, improvement: String) -> void:
    # **A STOP IS OFFERED ONLY ON A DECLARED BUILD.** A part-built rung nobody ordered (a farm that slipped to 95%) is still a
    # rung to pick: the row sends the build order, and a stop there would withdraw nothing.
    if not SourceForecast.build_is_declared(source, prefix):
        return
    var leg := RungGates.leg_in_progress(source, RungGates.rung_in_progress(kind, source, improvement))
    if leg.is_empty():
        return
    var verb := String(leg.get("policy", ""))
    for row in rows:
        var state := String(row.get(ROW_STATE_KEY, ""))
        if String(row.get(ROW_IMPROVEMENT_KEY, "")) != verb \
                or state == STATE_BANKED or state == STATE_STANDING or state == STATE_LOCKED:
            continue
        row[ROW_ROUTE_BUILDING_KEY] = true
        row[ROW_PROGRESS_KEY] = clampf(float(leg.get("progress", 0.0)), 0.0, 1.0)
        return

## **IS THERE ANY DESTINATION TO OFFER ON THIS SOURCE?** — the one test a caller asks before opening a
## track, so an empty card is never floated. It is deliberately NOT `next_rung_ready`: that answer is
## the highest UNGATED rung and the track is worth opening for a locked one too, which is the whole of
## why a barred rung stays visible.
static func has_track(rows: Array[Dictionary]) -> bool:
    for row in rows:
        var state := String(row.get(ROW_STATE_KEY, ""))
        if state != STATE_BANKED and state != STATE_STANDING:
            return true
    return false

# ---- THE ROUTE BRANCH — a SIBLING of `track`, never a widening of it -------------------------------
#
# ⛔ **EVERY LABEL, PRICE, PAYOFF AND GATE COMES OFF THE CATALOG** (`HudRouteVocab.route_ladder`, the
# wire's `ladderRungs`). Nothing here reads `HudRouteVocab.RUNG_LABELS` and nothing hard-codes the
# four shipped rungs: a rung added to `intensification_ladder.json` appears as a row with no client
# edit at all, which is the whole reason the tile card's action opens a LADDER rather than a button
# per verb.

## A rung nobody declares — the free floor, worn in by traffic. **The seventh state, and the route
## branch is the only web that can produce it**: it is not refused (which is what `STATE_LOCKED`
## says) and it is not pressable, because there is no order to give. A rung in this state still
## states its reason as an aside, so the row says why rather than merely being inert.
const STATE_UNORDERED := "unordered"

## **THE ROUTE BRANCH FOR ONE ROAD, BOTTOM RUNG FIRST — ONE LINE PER RUNG.**
##
## `road` is the raw `routes` row for the tile (the `HudRouteVocab` field readers' own shape),
## `ladder` the ordered catalog, `knowledge` the faction's `{track: progress}` row, `labels` the
## `{knowledge_id: display_name}` lookup off the ladder's knowledge roster, and `band` the acting band
## — `{}` meaning none is picked, which is one of the keeper gates.
##
## `keeper_label` is the name of whichever band ALREADY keeps this tile, resolved by the caller
## through this client's one band-naming rule — passed straight to `RungGates.route_gates`, which
## names it in the *one band keeps a road tile, never two* refusal. This layer resolves no names, the
## tile card's own `Kept by:` row having established that the drawer does it.
##
## ⛔ **THE ROW CARRIES A FINISHED FACE AND A TOOLTIP, AND NO ASIDES AT ALL.** The plant and animal
## branches stack their price, their stall warning and their standing bill BENEATH the row; this one
## printed the same way and came out six lines deep per rung, which is the wordiness this cut removed.
## What a road row states is `<figure> · <nearest refusal>` and everything else is on the hover, so
## `ROW_BUILD_ASIDES_KEY` / `ROW_HOLD_ASIDES_KEY` / `ROW_REASONS_KEY` stay EMPTY and `build_track`'s
## aside loops emit nothing for these rows without needing to know the difference.
##
## ⛔ **THE GEAR IS KEYED BY RUNG, NOT ONE TERM FOR THE CARD.** Both shipped road tools serve the
## route branch and each names ONE rung of it, so a single answer spent on every row would quote the
## paving kit's uplift on the `grade` below it. `{}` — and a rung missing from the map — is the
## ungeared reading.
##
## `queued_tiles` is the FACTION's set of road tiles with a declared road build standing
## (`HudBandLaborState.road_queue_tiles`), joined here through `HudRouteVocab.is_queued` — the ONE
## predicate the tile card's `Road` row already asks, so the two blocks cannot disagree about whether
## one road is being built. `{}` reads as *no road build is declared*, which is what a harness with no
## roster states and what a faction that has ordered no road states.
##
## `builders` is the acting band's own road crew count and `kit_gear_by_rung` what that crew carries,
## which is what makes the turns estimate a fact about the band the picker names rather than about the
## road — a different band with a different crew is a different answer, so both move when the picker
## does.
static func route_track(road: Dictionary, ladder: Array[Dictionary], knowledge: Dictionary,
        labels: Dictionary, band: Dictionary,
        keeper_label: String = "", builders: int = SourceForecast.BUILD_CREW_NONE,
        kit_gear_by_rung: Dictionary = {},
        queued_tiles: Dictionary = {}) -> Array[Dictionary]:
    var rows: Array[Dictionary] = []
    var gates := RungGates.route_gates(road, ladder, knowledge, labels, band, keeper_label)
    var standing_order := HudRouteVocab.ladder_order_of(ladder, HudRouteVocab.rung_of(road))
    # **THE REMOTENESS IS THE KEEPER'S PUBLISHED MULTIPLE, AND IT IS NEVER MULTIPLIED IN.** The sim
    # quoted it when this road's keeper took the tile on; the client states it in the hover, apart
    # from the base price, because folding the two would put the sim's pricing formula here.
    var remote := HudRouteVocab.is_remote(road)
    var meter := HudRouteVocab.build_fraction_of(road)
    # ⛔ **IS THE RUNG ABOVE THE STANDING ONE ACTUALLY BEING BUILT?** — a declaration on the wire, or
    # work already banked against it. It decides which of the approach row's two faces renders, and it
    # is resolved ONCE here rather than per row: only one row can own the meter.
    var climbing := _route_climbing(meter, HudRouteVocab.is_queued(road, queued_tiles))
    # ⛔ **THIS BRANCH READS NO SHELF AT ALL, and that is the point of the `derive_stall` seam.** A
    # road's stall is the SIM'S published pair (`buildMaterialDemand`/`buildMaterialSupplied`),
    # already struck against the store at the sim's own priority; dividing the band's stock by the
    # pile here would be a second authority answering a question that is already answered, and it
    # would answer it on every rung rather than on the one being built.
    # **THE METER BELONGS TO THE FIRST ROW ABOVE THE STANDING RUNG AND TO NO OTHER** — it is the rung
    # being RAISED, which is a DIFFERENT rung from the one the road holds. Tracked as a latch rather
    # than an `order + 1` test, because the catalog's orders need not be contiguous.
    var approach_placed := false
    for entry in ladder:
        var verb := HudRouteVocab.catalog_verb(entry)
        var rung_key := HudRouteVocab.catalog_rung_key(entry)
        var row := {
            ROW_RUNG_KEY: rung_key,
            ROW_IMPROVEMENT_KEY: verb,
            ROW_NAME_KEY: HudRouteVocab.catalog_display_name(entry),
            ROW_WORK_KEY: WORK_UNKNOWN,
            ROW_TURNS_KEY: SourceForecast.BUILD_TURNS_NO_ESTIMATE,
            ROW_REASONS_KEY: [] as Array[String],
            ROW_BUILD_ASIDES_KEY: [] as Array[Dictionary],
            ROW_HOLD_ASIDES_KEY: [] as Array[Dictionary],
            ROW_SELECTABLE_KEY: false,
        }
        var order := HudRouteVocab.catalog_order(entry)
        if order < standing_order:
            row[ROW_STATE_KEY] = STATE_BANKED
            rows.append(row)
            continue
        if order == standing_order:
            row[ROW_STATE_KEY] = STATE_STANDING
            rows.append(row)
            continue
        # THE METER is CLAIMED by the first row above the standing rung whether or not that row
        # shows it, so a later row can never pick it up.
        var is_approach_row := not approach_placed
        approach_placed = true
        # …and only that row can be the one being BUILT. Every row above it is a rung nobody has
        # ordered, whatever this road's meter reads.
        var is_building := is_approach_row and climbing
        var refusals := RungGates.route_gates_for(gates, rung_key)
        # **THE ESTIMATE IS PER ROW, because the pile is** — only the row directly above the standing
        # rung has anything banked against it, and every row above that is priced whole.
        var turns := _route_turns(entry, meter if is_approach_row else NOTHING_BANKED,
            builders, kit_gear_by_rung)
        row[ROW_TURNS_KEY] = turns
        var turns_clause := DetailFormat.build_turns_clause(turns, builders)
        row[ROW_TOOLTIP_KEY] = _route_tooltip(entry, refusals, road, remote, turns_clause)
        if verb == HudRouteVocab.RUNG_CATALOG_NONE:
            # **A RUNG NOBODY ORDERS LEADS WITH ITS METER**, that being the only figure it has; with
            # nothing rising it states the cause alone.
            row[ROW_STATE_KEY] = STATE_UNORDERED
            # ⛔ **THIS ROW SHOWS ITS METER WITHOUT AN ORDER, WHICH THE ORDERED ROWS CANNOT.** A rung
            # nobody declares has no price and no press, so traffic wearing it in is the only figure
            # it has; the ordered row above the standing rung shows its meter too, but only once it
            # is being BUILT — see `route_track`'s own two-faces note.
            var meter_clause := _route_meter_clause(meter) if is_approach_row else ""
            row[ROW_FACE_KEY] = _route_face(meter_clause, HudWorkVocab.RUNG_TRACK_STATE_WORN_IN)
            rows.append(row)
            continue
        # ⛔ **THE ROW'S FIGURE IS ITS PROGRESS WHILE IT IS BEING BUILT, AND ITS PRICE OTHERWISE.**
        #
        # A rung already ordered is not a purchase being weighed, so `300 work` on it answers a
        # question nobody is asking; what the player pressed the ladder to find out is whether the
        # press LANDED, and the percentage is the receipt. **`0%` is the whole point** — a road declared
        # with no hands free banks nothing for a while, and a bare price there is exactly what made a
        # working `grade` indistinguishable from a failed one.
        #
        # The percentage is `HudRouteVocab.road_percent_of` over the same `build_fraction` the tile
        # card's `Road` row reads, so the two blocks cannot state one road two ways.
        #
        row[ROW_WORK_KEY] = HudRouteVocab.catalog_work_cost(entry)
        var price := HudRouteVocab.road_ladder_price_face(entry)
        row[ROW_PRICE_KEY] = price
        var figure := price
        if is_building:
            figure = HudRouteVocab.ROAD_LADDER_METER_FORMAT % HudRouteVocab.road_percent_of(
                HudRouteVocab.queued_progress(road))
            row[ROW_ROUTE_BUILDING_KEY] = true
            row[ROW_PROGRESS_KEY] = clampf(meter, 0.0, 1.0)
        if refusals.is_empty():
            # Buildable, and the second clause is **HOW LONG on the rung being built** and nothing at
            # all on a rung merely offered. The duration is an honest answer about a job the builders
            # are already on; on a rung nobody has ordered it was an answer about a crew that is not
            # coming, so a priced row leads with its pile and its standing bill alone.
            row[ROW_STATE_KEY] = STATE_OPEN
            row[ROW_SELECTABLE_KEY] = true
            row[ROW_FACE_KEY] = figure if not is_building or turns_clause == "" \
                else HudRouteVocab.ROAD_LADDER_FACE_FORMAT % [figure, turns_clause]
            #
            # ⛔ **THE ROW BEING BUILT GETS NO PLACEMENT LINE AT ALL.** Reported from play, on the
            # card itself: *"all the text under Dirt road is meaningless garbage"*. It restated the
            # row — the face one line up already carries the progress AND the turns, so a note
            # explaining what that estimate is measured from qualified a number the player was
            # looking at. The row's own figures are the receipt for the press; there is nothing
            # left for a sentence to add.
            # ⛔ **THE PILE AND ITS STALL COME THROUGH THE SHARED COMPOSER**, the same
            # `_build_price_asides` the plant and animal tracks open with — so the format, the order
            # (pile, then warning) and the WARN ink have ONE spelling on every branch. They lead,
            # because what a rung EATS is part of its price and the placement note beneath is about
            # the press.
            var asides := _build_price_asides(_route_pile(entry), NO_MATERIAL_STORE,
                _route_stall_clause(road, is_building), false)
            if is_building and builders <= SourceForecast.BUILD_CREW_NONE:
                asides.append({
                    RUNG_ASIDE_TEXT_KEY: HudRouteVocab.ROAD_LADDER_NO_BUILDERS_ASIDE,
                    RUNG_ASIDE_WARN_KEY: true,
                })
            row[ROW_BUILD_ASIDES_KEY] = asides
            rows.append(row)
            continue
        # ⛔ **ONE REFUSAL ON THE ROW AND ALL OF THEM IN THE HOVER**, and never the word `locked`
        # beside a reason that already is the state.
        row[ROW_STATE_KEY] = STATE_LOCKED
        var refusal := RungGates.route_row_refusal_record(refusals)
        row[ROW_GATE_KEY] = String(refusal.get(HudRouteVocab.GATE_SHORT_KEY, ""))
        _lock_row(row, _record_lock(refusal, String(row[ROW_NAME_KEY])),
            "" if HudRouteVocab.catalog_upkeep(entry) >= SourceForecast.UPKEEP_WORK_MIN else figure)
        # **A REFUSED RUNG STATES ITS PILE TOO** — `track()`'s own rule one branch over: a rung the
        # ladder refuses today is still a rung the player is planning toward, and a price hidden
        # behind a refusal is a price nobody can plan against. No stall clause here: the draw is a
        # fact about the road being built NOW, and a rung nobody has ordered is drawing nothing.
        row[ROW_BUILD_ASIDES_KEY] = _build_price_asides(_route_pile(entry), NO_MATERIAL_STORE,
            "", false)
        rows.append(row)
    return rows

## **THE ROUTE PILE AS THE SHARED COMPOSER TAKES IT** — one `MaterialPayoff`-shaped row, or `[]` for a
## rung that eats nothing, which is every rung of the branch but `route:paved_road`.
##
## ⛔ **THE AMOUNT AND ITS NOUN ARE ONE READING, AND `catalog_material_pile` IS WHERE THEY ARE PAIRED.**
## A rung eats 20 stone or it eats nothing; there is no third state, and half an answer — an amount
## with no word — is a sentence nobody can render. That half-answer is exactly what the row printed
## for a slice (`+ 20 to raise it`), which is why the pairing lives in one reader rather than at each
## caller.
##
## ⛔⛔ **THE FIGURE IS TAKEN AS PUBLISHED AND NEVER SCALED BY `keeper_remoteness`.** The work beside
## it is a base the tile's multiplier still applies to; the stone is already the whole truth for
## every tile on the map. A remote road draws the same pile, more slowly.
static func _route_pile(entry: Dictionary) -> Array[Dictionary]:
    var pile: Array[Dictionary] = []
    var row := HudRouteVocab.catalog_material_pile(entry)
    if not row.is_empty():
        pile.append(row)
    return pile

## **THE STALL SENTENCE FOR A ROAD, OR `""` WHERE THE SHELF IS KEEPING UP** — handed to
## `_build_price_asides` because the SIM already resolved it: the road's own row publishes this
## turn's draw and what the store paid of it, so nothing is divided here.
##
## ⛔ **ONLY THE ROW BEING BUILT CAN BE SHORT.** `buildMaterialDemand` is *this turn's* draw, so a
## rung nobody has ordered draws nothing and a stall clause on it would be a warning about a build
## that is not happening.
##
## The fraction goes through the SHARED `_stall_fraction_word`, so a road and a pen describe the same
## coverage with the same word.
static func _route_stall_clause(road: Dictionary, is_building: bool) -> String:
    if not is_building or not HudRouteVocab.is_material_short(road):
        return ""
    var word := _stall_fraction_word(HudRouteVocab.material_coverage_of(road))
    if word == HudWorkVocab.RUNG_TRACK_STALL_BARELY:
        return HudRouteVocab.ROAD_LADDER_STALL_BARELY
    return HudRouteVocab.ROAD_LADDER_STALL_FORMAT % word

static func _route_climbing(meter: float, queued: bool) -> bool:
    if queued:
        return true
    if meter >= HudRouteVocab.ROAD_METER_COMPLETE:
        return false
    return meter > HudRouteVocab.ROAD_METER_UNSTARTED

static func route_building_verb(rows: Array[Dictionary]) -> String:
    for row in rows:
        if bool(row.get(ROW_ROUTE_BUILDING_KEY, false)):
            return String(row.get(ROW_IMPROVEMENT_KEY, ""))
    return ""

## One row's face, with the meter clause in front of it where this row owns one. `""` for the meter is
## the ordinary case, and then the face is exactly what was passed in — no stray separator.
static func _route_face(meter_clause: String, face: String) -> String:
    if meter_clause == "":
        return face
    return HudRouteVocab.ROAD_LADDER_FACE_FORMAT % [meter_clause, face]

## **HOW FAR TRAFFIC HAS GOT TOWARD THE ROW THIS SITS ON** — `""` where nothing is rising.
##
## The wire states exactly `1.0` for a rung just finished AND for the top of the ladder, so the upper
## test is a plain comparison rather than a tolerance; the lower one keeps a road that has banked
## nothing from stating a `0%` that reads as a stalled build.
static func _route_meter_clause(meter: float) -> String:
    if meter <= HudRouteVocab.RUNG_CATALOG_NO_WORK_COST \
            or meter >= HudRouteVocab.ROAD_METER_COMPLETE:
        return ""
    return HudRouteVocab.ROAD_LADDER_METER_FORMAT % HudRouteVocab.road_percent_of(meter)

## **THE METER READING FOR A ROW WITH NOTHING BANKED AGAINST IT** — every row but the one directly
## above the standing rung. Named because it is a MEANING (this rung has not been started) rather
## than a sentinel: `build_fraction` belongs to exactly one rung and the rest are priced whole.
const NOTHING_BANKED := 0.0

## ⛔ **IT IS THE CLOSED FORM'S OWN SUPPLY SEAM, NOT A SECOND ESTIMATOR.**
## `SourceForecast.pool_work_supply` is exactly what `build_turns_at` divides by — `crew × bare rate
## + min(crew, saturating crew) × gear` — so a road and a Cultivate are paced by one expression. What
## cannot be reused is `build_turns_at` itself: it reads its cost, its banked work and its RATE off a
## prefixed forecast SOURCE dict, which a road row is not.
##
## ⛔ **IT PRICES AN UNORDERED RUNG, AND IT IS NOT `RouteState.buildTurnsRemaining`** (`roads.md` →
##
## ⛔ **BOTH TERMS COME OFF THE CATALOG ENTRY, AND THE RATE IS READ RATHER THAN ASSUMED.** The cost is
## `workCost`; the bare rate is `buildWorkPerWorkerTurn`, which the sim publishes on every rung
## precisely so no client transcribes `PER_WORKER_OUTPUT` — this one did, for a slice, and a copied
## constant goes stale in silence the day the sim writes worker output as a sum of more terms.
## **A missing or zero rate is `BUILD_TURNS_NO_ESTIMATE` before any division, never a substituted
## `1.0`.** The published rate is at BARE HANDS, so the kit addend is still the client's to add and
## `pool_work_supply` still does it.
##
## **THE PILE IS THE RUNG'S BASE PRICE, AS PUBLISHED**, matching the figure the row states beside it.
## The remoteness multiple is quoted apart from both, exactly as it is on the face — a client that
## folded it in here would hold a copy of the sim's pricing formula.
##
## **THERE IS NO ROT TERM, AND THAT IS NOT AN OMISSION.** `meter_rot_per_turn` is a SOURCE field; a
## road publishes its shortfall and its grace instead, and the rung being raised here is one nobody
## is yet keeping. `BUILD_TURNS_NO_ESTIMATE` — no clause at all — for a rung the catalog prices at
## nothing and for a pool that supplies nothing.
static func _route_turns(entry: Dictionary, banked_fraction: float, builders: int,
        kit_gear_by_rung: Dictionary) -> int:
    var cost := HudRouteVocab.catalog_work_cost(entry)
    if cost <= HudRouteVocab.RUNG_CATALOG_NO_WORK_COST:
        return SourceForecast.BUILD_TURNS_NO_ESTIMATE
    # **NO PUBLISHED RATE, NO ANSWER — and the test is BEFORE the division rather than after it.** A
    # zero rate reaching `pool_work_supply` would answer whatever the KIT alone pays, which on a
    # branch no kit serves is `0` and would look like the same refusal for a different reason.
    var per_worker_turn := HudRouteVocab.catalog_build_work_per_worker_turn(entry)
    if per_worker_turn <= SourceForecast.BUILD_WORK_NONE:
        return SourceForecast.BUILD_TURNS_NO_ESTIMATE
    # ⛔ **THE GEAR TERM IS THIS ROW'S OWN, LOOKED UP BY RUNG.** Both shipped road tools declare the
    # route branch and each names one rung, so a single term spent on every row would quote the
    # paving kit's uplift on the `grade` beneath it — the defect `EquipmentEffect::serves_build`'s
    # rung bound exists to stop. A rung with no entry in the map is ungeared, which is what a branch
    # no tool on this roster serves answers for every row.
    var kit_gear: Dictionary = kit_gear_by_rung.get(
        HudRouteVocab.catalog_rung_key(entry), {})
    var supply := SourceForecast.pool_work_supply(builders, per_worker_turn, kit_gear)
    if supply <= SourceForecast.BUILD_WORK_NONE:
        return SourceForecast.BUILD_TURNS_NO_ESTIMATE
    # ⛔ **`1.0` MEANS *NOTHING IS RISING*, NOT *THIS RUNG IS PAID FOR*.** The wire states exactly that
    # for a rung just finished AND for the top of the ladder, so a reader that netted it off the pile
    # would quote `≈1 turn` for an 800-work paving nobody has started — `_route_meter_clause` draws the
    # same boundary one line up, and for the same reason.
    var banked := banked_fraction
    if banked >= HudRouteVocab.ROAD_METER_COMPLETE:
        banked = NOTHING_BANKED
    var remaining := cost * maxf(HudRouteVocab.ROAD_METER_COMPLETE - banked, NOTHING_BANKED)
    if remaining <= SourceForecast.BUILD_WORK_NONE:
        return SourceForecast.BUILD_FINISHES_IN_ONE_TURN
    return ceili(remaining / supply)

## **EVERYTHING THE ROW STOPPED SAYING, as one hover.** In reading order: what it costs to build AND
## to keep, what it does, what distance adds, then every refusal in the gate layer's own order.
##
## ⛔ **THE PRICE LINE RENDERS ONLY WHERE THE RUNG OWES UPKEEP.** On a rung that is free to hold it
## would restate the face and add nothing, and a line that says nothing is what this cut removed.
static func _route_tooltip(entry: Dictionary, refusals: Array, road: Dictionary,
        remote: bool, turns_clause: String = "") -> String:
    var lines: Array[String] = []
    var upkeep := HudRouteVocab.catalog_upkeep(entry)
    if upkeep >= SourceForecast.UPKEEP_WORK_MIN:
        # ⛔ **THE RATE IS SPELLED HERE EXACTLY AS THE ROW SPELLS IT** — two decimals
        # (`HudRouteVocab.ROAD_LADDER_RATE_DECIMALS`), because the face states this same bill one line
        # away, and a hover reading `0.5` beside a row reading `0.45` is one number told two ways on
        # one card. The PILE keeps the shared formatter: `110` does not care.
        lines.append(HudRouteVocab.ROAD_LADDER_TIP_PRICE_FORMAT % [
            DetailFormat.format_work_units(HudRouteVocab.catalog_work_cost(entry)),
            DetailFormat.format_trimmed(upkeep, HudRouteVocab.ROAD_LADDER_RATE_DECIMALS)])
    # **HOW LONG, AND IT IS ON EVERY ORDERED ROW.** A buildable row states it on the face as well; a
    # REFUSED one has spent its one face clause on the refusal, and this is the surface that keeps the
    # duration available on a rung the player is planning toward rather than pressing today.
    if turns_clause != "":
        lines.append(HudRouteVocab.ROAD_LADDER_TIP_TURNS_FORMAT % turns_clause)
    var payoff := HudRouteVocab.rung_payoff_clause(entry)
    if payoff != "":
        lines.append(payoff)
    if remote:
        lines.append(HudRouteVocab.ROAD_LADDER_TIP_REMOTE_FORMAT % (
            HudRouteVocab.ROAD_REMOTENESS_FORMAT % HudRouteVocab.keeper_remoteness_of(road)))
    lines.append_array(RungGates.route_tooltip_refusals(refusals))
    return HudRouteVocab.ROAD_LADDER_TIP_SEPARATOR.join(lines)

## **THE TRACK AS CONTROLS** — one row per rung (`_build_row`): an enabled button where the rung may be
## picked, a DISABLED button with its `🔒` and blocker where it is locked, and a plain line for the
## banked rungs and the one the source stands on.
##
## **THE SHAPE IS THE STATEMENT**: a button is a rung that could be ordered, and its being disabled is
## the statement that it cannot be yet. ⛔ It was a plain text line for a while, on the reasoning that
## *"a greyed button on a locked rung would offer an act the sim refuses"* — reported from play, the
## locked rung then read as ordinary text and nothing on it said *blocked*. A disabled button offers no
## act: it does not press.
##
## `on_pick` takes the row's improvement VERB — the destination, which is what the command carries.
## **THE RENDERER IS SHARED WITH THE ROUTE BRANCH, AND ONLY THE HEADING IS WIDENED.** `track` was not:
## it takes a labor `kind` and a wire SOURCE dict, and a road has neither, so widening the PRODUCER
## would force every plant and animal call site through a branch it cannot use. A row is a row on any
## branch, though — same name, same face, same asides in the same order — so `route_track` builds the
## same `ROW_*` shape and hands it here rather than growing a second render loop that could drift.
##
## `title` defaults to the plant/animal heading, so every existing call site is untouched.
static func build_track(rows: Array[Dictionary], on_pick: Callable,
        title_text: String = HudWorkVocab.RUNG_TRACK_TITLE,
        max_builders_by_rung: Dictionary = {},
        on_stop: Callable = Callable()) -> VBoxContainer:
    var column := VBoxContainer.new()
    column.add_theme_constant_override("separation", HudWorkVocab.RUNG_TRACK_ROW_SEPARATION)
    column.custom_minimum_size = Vector2(HudWorkVocab.RUNG_TRACK_WIDTH, 0.0)
    var title := Label.new()
    title.text = title_text
    title.add_theme_color_override("font_color", HudStyle.INK_DIM)
    title.add_theme_font_size_override("font_size", HudWorkVocab.RUNG_TRACK_TITLE_FONT_SIZE)
    column.add_child(title)
    for row in rows:
        # **A RUNG'S PRICE IS INSIDE ITS OWN BUTTON** — what it eats to raise, what the shelf will not
        # cover, what it costs to hold — so a pile can never float under the list belonging to no
        # rung in particular. A locked rung's REASONS are its hover (`_lock_row`), the `🔒` the row.
        var state := String(row.get(ROW_STATE_KEY, ""))
        if state != STATE_BANKED and state != STATE_STANDING:
            row[ROW_MAX_BUILDERS_KEY] = int(max_builders_by_rung.get(
                String(row.get(ROW_RUNG_KEY, "")), 0))
        column.add_child(_build_row(row, on_pick, on_stop))
    return column

## The catalog's builder caps as `{rung_key: max_builders}` - the one table a rung card reads
## "up to N builders at once" from. `catalog` is `LadderRungState` dicts (`ladder_rungs()`).
static func max_builders_by_rung(catalog: Array) -> Dictionary:
    var caps: Dictionary = {}
    for entry_variant in catalog:
        if entry_variant is Dictionary:
            var entry: Dictionary = entry_variant
            caps[String(entry.get("rung_key", ""))] = int(entry.get("max_builders", 0))
    return caps

## **THE RING'S OWN SMALL CARD — what another ring eats to raise, what it costs to hold, and where it
## will stall** (`docs/plan_standing_upkeep.md` §4.9 item 12c).
##
## ⛔ **A RING IS NOT A TRACK ROW, AND GIVING IT ONE WOULD BE A LIE ABOUT THE LADDER.** The track is
## ONE POSITION ON A BRANCH — every row is a rung you are standing on, have banked, or may climb to.
## A ring is a **repeatable increment with no position**: it widens the `animal:pen` rung the herd
## already stands on, so it has no place in that list and `has_track` is correctly FALSE on a
## corralled herd (`animal:pen` being the top of the animal branch). That falsity is the mechanical
## reason extending a pen ended up as a button on the tile card in the first place.
##
## **IT REUSES THE TRACK'S OWN ASIDE COMPOSERS, which is the whole point of it living here.** The
## pile, the stall warning and the standing bill are composed by `_build_price_asides` /
## `_hold_price_asides` — the same three sentences in the same order the `⌃` opens on every other
## rung — so the caret means ONE thing on every mark that wears it.
##
## **THE PRICE IS `animal:pen`'s OWN, IN BOTH CURRENCIES**, because that is what a ring is: the same
## rung, again. The work half is `corral_work_cost`; the pile is
## `SourceForecast.corral_build_material_cost` — the pen rung's own, NOT `build_material_cost`, which
## prices the rung DIRECTLY ABOVE the source and is therefore empty on every corralled herd
## (`animal:pen` is the top of the animal branch, and the sim publishes nothing there on purpose).
## The card shipped quoting `build_material_cost` and so stated no pile at all, which made this
## paragraph's claim aspirational for a whole slice; the pen-rung key is what makes it true.
##
## The herd's `pen_extend_cost` is NOT read here — the sim stamps it only once a ring is accruing, so
## it is the in-flight meter's denominator and says nothing about a ring nobody has declared.
##
## `band` rides in for the shelf, exactly as `track` takes it: the stall warning weighs the pile
## against what this band actually holds, which the SOURCE cannot answer for.
static func ring_row(source: Dictionary, prefix: String, band: Dictionary) -> Dictionary:
    var verb := SourceForecast.IMPROVEMENT_CORRAL
    return {
        ROW_IMPROVEMENT_KEY: verb,
        ROW_NAME_KEY: HudWorkVocab.RING_CARD_ROW_NAME,
        ROW_WORK_KEY: SourceForecast.build_work_cost(source, prefix, verb),
        ROW_TURNS_KEY: SourceForecast.BUILD_TURNS_NO_ESTIMATE,
        ROW_BUILD_ASIDES_KEY: _build_price_asides(
            SourceForecast.corral_build_material_cost(source, prefix), _material_store(band),
            "", true, _raw_material_store(band)),
        ROW_HOLD_ASIDES_KEY: _hold_price_asides(source, prefix, verb),
    }

## …and the ring card as CONTROLS — a title, one priced button, and the same asides in the same order
## the track puts them in. Deliberately NOT `build_track`: that walks a branch and states a position,
## and this states neither.
static func build_ring_card(row: Dictionary, on_declare: Callable) -> VBoxContainer:
    var column := VBoxContainer.new()
    column.add_theme_constant_override("separation", HudWorkVocab.RUNG_TRACK_ROW_SEPARATION)
    column.custom_minimum_size = Vector2(HudWorkVocab.RUNG_TRACK_WIDTH, 0.0)
    var title := Label.new()
    title.text = HudWorkVocab.RING_CARD_TITLE
    title.add_theme_color_override("font_color", HudStyle.INK_DIM)
    title.add_theme_font_size_override("font_size", HudWorkVocab.RUNG_TRACK_TITLE_FONT_SIZE)
    column.add_child(title)
    # **THE ROW IS THE TRACK'S OWN ROW BUILDER**, given a selectable row, so the ring's line and a
    # rung's line cannot come out at two type sizes or two paddings on cards a player reads one after
    # the other.
    var line := row.duplicate()
    line[ROW_STATE_KEY] = STATE_OPEN
    line[ROW_SELECTABLE_KEY] = true
    line[ROW_REASONS_KEY] = [] as Array[String]
    column.add_child(_build_row(line, func(_verb: String) -> void: on_declare.call()))
    return column

## **ONE RUNG'S LINE — a FACT or a BUTTON, and the shape is the statement.**
##
## - The rungs BELOW the standing one and the one it STANDS on (and a rung nobody orders) are FACTS: a
##   plain line, its name on the left and its state on the right, with no button chrome — the standing
##   rung in plain INK, never the SIGNAL a press wears, so `where you are` does not read as a link.
## - Every rung that could be ordered is a BUTTON-styled row (`_build_rung_button`): ENABLED where it
##   may be picked — a press sends exactly what the row sent before — and DISABLED where it is locked,
##   its right-hand side the `🔒` and the blocker in WARN and its hover the way to unlock it
##   (`_lock_row`). A locked rung is still a rung the player plans toward, so it is drawn as the button
##   it will become rather than as text that reads like any other line.
##
## ⛔ **THE ROW'S PRICE IS INSIDE THE ROW.** What the rung eats to raise, what the shelf will not cover
## and what it costs to hold render as quiet lines INSIDE the button (`_row_aside`), so a pile can never
## float under the list belonging to no rung in particular.
static func _build_row(row: Dictionary, on_pick: Callable,
        on_stop: Callable = Callable()) -> Control:
    var state := String(row.get(ROW_STATE_KEY, ""))
    var locked := state == STATE_LOCKED
    var selectable := bool(row.get(ROW_SELECTABLE_KEY, false)) and on_pick.is_valid()
    # **THE RUNG BEING RAISED IS A STOP** where the host can stop it: the same button, filling to the
    # build's progress, whose press withdraws the declaration instead of picking a destination.
    if bool(row.get(ROW_ROUTE_BUILDING_KEY, false)) and on_stop.is_valid() and not locked:
        return _build_rung_button(row, on_stop, false, true)
    if selectable or locked:
        return _build_rung_button(row, on_pick, locked)
    var line := HBoxContainer.new()
    _stamp_row(line, row, state)
    var tint := _state_color(state)
    line.add_child(_row_name_label(row, tint))
    var value := Label.new()
    value.text = _row_face(row, state)
    value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
    # The standing rung's STATE word is quiet beside its plain name — a marker, not a figure.
    value.add_theme_color_override("font_color",
        HudStyle.INK_DIM if state == STATE_STANDING else tint)
    value.add_theme_font_size_override("font_size", HudWorkVocab.RUNG_TRACK_ROW_FONT_SIZE)
    value.set_meta(HudWorkVocab.RUNG_TRACK_FACE_META, value.text)
    # ⛔ **IGNORE, so the hover falls through to the LINE that carries the tooltip.** A Label that
    # swallowed the pointer would answer with its own empty tooltip and show nothing.
    value.mouse_filter = Control.MOUSE_FILTER_IGNORE
    line.add_child(value)
    return line

## The row's three handles — the improvement, the state and the rung key (the only handle unique on
## the ROUTE branch, two of whose rungs declare no verb) — and its hover.
static func _stamp_row(node: Control, row: Dictionary, state: String) -> void:
    node.set_meta(HudWorkVocab.RUNG_TRACK_ROW_META, String(row.get(ROW_IMPROVEMENT_KEY, "")))
    node.set_meta(HudWorkVocab.RUNG_TRACK_STATE_META, state)
    node.set_meta(HudWorkVocab.RUNG_TRACK_RUNG_META, String(row.get(ROW_RUNG_KEY, "")))
    node.tooltip_text = String(row.get(ROW_TOOLTIP_KEY, ""))

static func _row_name_label(row: Dictionary, ink: Color) -> Control:
    var name := Label.new()
    name.text = String(row.get(ROW_NAME_KEY, ""))
    var art := HudSprites.for_policy(String(row.get(ROW_VERB_ART_KEY, "")))
    var lead := FoodIcons.for_policy(String(row.get(ROW_VERB_ART_KEY, ""))) + " "
    if art != null and name.text.begins_with(lead):
        # Art OR glyph, never both: the name keeps its words and the mark leads it as a texture.
        name.text = name.text.substr(lead.length())
        return _name_with_art(name, art, row, ink)
    name.clip_text = true
    name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    name.custom_minimum_size = Vector2(float(row.get(ROW_NAME_WIDTH_KEY,
        HudWorkVocab.RUNG_TRACK_NAME_WIDTH)), 0.0)
    name.add_theme_color_override("font_color", ink)
    name.add_theme_font_size_override("font_size", HudWorkVocab.RUNG_TRACK_ROW_FONT_SIZE)
    name.mouse_filter = Control.MOUSE_FILTER_IGNORE
    return name

## A rung's name led by its verb's ART: one `HBoxContainer` of the mark and the words, the pair taking the
## name column's width so the row's value column does not move.
static func _name_with_art(name: Label, art: Texture2D, row: Dictionary, ink: Color) -> Control:
    var box := HBoxContainer.new()
    box.custom_minimum_size = Vector2(float(row.get(ROW_NAME_WIDTH_KEY,
        HudWorkVocab.RUNG_TRACK_NAME_WIDTH)), 0.0)
    box.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var mark := HudWidgets.build_marker_icon(art, "", HudWorkVocab.WORK_ROW_ICON_WIDTH,
        HudWorkVocab.RUNG_TRACK_ROW_FONT_SIZE)
    mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    box.add_child(mark)
    name.clip_text = true
    name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    name.add_theme_color_override("font_color", ink)
    name.add_theme_font_size_override("font_size", HudWorkVocab.RUNG_TRACK_ROW_FONT_SIZE)
    name.mouse_filter = Control.MOUSE_FILTER_IGNORE
    box.add_child(name)
    return box

## **THE RUNG AS A BUTTON.** A `PanelContainer` holds two children over one rect: a ghost `Button` that
## is the hit area and the chrome (FIRST, so it draws beneath), and the content — name, face and the
## price lines — on top with `MOUSE_FILTER_IGNORE`, so every click lands on the button. The container
## sizes to its content, which a `Button` cannot do for children of its own.
static func _build_rung_button(row: Dictionary, on_pick: Callable, locked: bool,
        stop: bool = false) -> PanelContainer:
    var state := String(row.get(ROW_STATE_KEY, ""))
    var cell := PanelContainer.new()
    _stamp_row(cell, row, state)
    cell.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
    var verb := String(row.get(ROW_IMPROVEMENT_KEY, ""))
    if stop:
        # The hover ends in what the press does. A row with no hover of its own states the rung and
        # how far it has got.
        var said := cell.tooltip_text
        if said == "":
            said = "%s %d%%" % [String(row.get(ROW_NAME_KEY, "")),
                HudFormat.progress_percent(float(row.get(ROW_PROGRESS_KEY, 0.0)))]
        cell.tooltip_text = said + HudWorkVocab.WORK_STRIP_STOP_SUFFIX
        cell.set_meta(HudWorkVocab.WORK_STRIP_STOP_META, true)
    var pick := Button.new()
    pick.focus_mode = Control.FOCUS_NONE
    pick.disabled = locked
    pick.tooltip_text = cell.tooltip_text
    pick.set_meta(HudWorkVocab.RUNG_TRACK_BUTTON_META, verb)
    HudStyle.apply_button(pick, "ghost")
    if not locked:
        if stop:
            pick.pressed.connect(func() -> void: on_pick.call())
        else:
            pick.pressed.connect(func() -> void: on_pick.call(verb))
    cell.add_child(pick)
    if stop:
        cell.add_child(WorkStrip.fill_layer(float(row.get(ROW_PROGRESS_KEY, 0.0))))
    var inner := MarginContainer.new()
    inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
    for side in ["margin_left", "margin_right"]:
        inner.add_theme_constant_override(side, HudWorkVocab.RUNG_TRACK_BUTTON_PADDING_H)
    for side in ["margin_top", "margin_bottom"]:
        inner.add_theme_constant_override(side, HudWorkVocab.RUNG_TRACK_BUTTON_PADDING_V)
    cell.add_child(inner)
    var column := VBoxContainer.new()
    column.mouse_filter = Control.MOUSE_FILTER_IGNORE
    column.add_theme_constant_override("separation", 0)
    inner.add_child(column)
    var line := HBoxContainer.new()
    line.mouse_filter = Control.MOUSE_FILTER_IGNORE
    column.add_child(line)
    var tint := _state_color(state)
    line.add_child(_row_name_label(row, HudStyle.INK_DIM if locked else tint))
    var face := Label.new()
    face.text = _row_face(row, state)
    face.clip_text = true
    face.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    face.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    face.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
    face.add_theme_color_override("font_color", HudStyle.WARN if locked else tint)
    face.add_theme_font_size_override("font_size", HudWorkVocab.RUNG_TRACK_ROW_FONT_SIZE)
    face.set_meta(HudWorkVocab.RUNG_TRACK_FACE_META, face.text)
    face.mouse_filter = Control.MOUSE_FILTER_IGNORE
    line.add_child(face)
    # The price, in the sentence's order: what it eats to raise and whether the shelf carries it, then
    # what it costs to hold — the standing bill last because it outlives the build.
    for key in [ROW_BUILD_ASIDES_KEY, ROW_HOLD_ASIDES_KEY]:
        for aside in (row.get(key, []) as Array):
            column.add_child(_row_aside(String((aside as Dictionary).get(RUNG_ASIDE_TEXT_KEY, "")),
                bool((aside as Dictionary).get(RUNG_ASIDE_WARN_KEY, false))))
    var cap := int(row.get(ROW_MAX_BUILDERS_KEY, 0))
    if cap > 0:
        column.add_child(_row_aside(HudWorkVocab.RUNG_MAX_BUILDERS_FORMAT % cap, false))
    return cell

## One price line INSIDE a rung's button — `build_aside`'s register, wrapping to the button's width
## rather than to the card's, and transparent to the pointer so the press lands on the button.
static func _row_aside(text: String, warn: bool) -> Label:
    var label := build_aside(text, warn)
    # ⛔ **A WIDTH, NOT ZERO.** A wrapping Label with no minimum width is measured at zero — one word a
    # line — and the card is fitted to that height before the row has its real width, leaving it tall
    # and mostly empty. The card's width less the button's own inner padding is what the line gets.
    label.custom_minimum_size = Vector2(HudWorkVocab.RUNG_TRACK_WIDTH
        - 2.0 * float(HudWorkVocab.RUNG_TRACK_BUTTON_PADDING_H), 0.0)
    label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    return label

## **A LOCKED ROW'S `🔒` AND HOVER**, from a `{blocker, unlock}` lock (`_record_lock` / `_track_lock`).
## The face becomes the lock and the blocker; the hover leads with how to unlock it, then `figure` (the
## work/upkeep figures where the producer's own hover does not already state them), then whatever hover
## the producer composed.
const LOCK_BLOCKER_KEY := "blocker"
const LOCK_UNLOCK_KEY := "unlock"
const LOCK_WHY_KEY := "why"

static func _lock_row(row: Dictionary, lock: Dictionary, figure: String) -> void:
    var blocker := String(lock.get(LOCK_BLOCKER_KEY, ""))
    if blocker == "":
        blocker = HudWorkVocab.RUNG_TRACK_STATE_LOCKED
    row[ROW_BLOCKER_KEY] = blocker
    row[ROW_WHY_KEY] = String(lock.get(LOCK_WHY_KEY, blocker))
    row[ROW_NEVER_KEY] = bool(lock.get(ROW_NEVER_KEY, false))
    row[ROW_FACE_KEY] = HudWorkVocab.RUNG_LOCKED_FACE_FORMAT % blocker
    var lines: Array[String] = []
    for text in [String(lock.get(LOCK_UNLOCK_KEY, "")), figure,
            String(row.get(ROW_TOOLTIP_KEY, ""))]:
        if text != "":
            lines.append(text)
    row[ROW_TOOLTIP_KEY] = HudWorkVocab.RUNG_LOCKED_TIP_SEPARATOR.join(lines)

## The lock off a ROUTE or DEPOSIT refusal record — the craft's NAME where the record carries one
## (`GATE_NAME_KEY`), with `Learn <craft> to raise this to <rung>.` leading the hover; otherwise the
## record's own short clause, with its sentence as the hover.
static func _record_lock(record: Dictionary, rung_name: String) -> Dictionary:
    var name := String(record.get(HudRouteVocab.GATE_NAME_KEY, ""))
    var long := String(record.get(HudRouteVocab.GATE_LONG_KEY, ""))
    var why := refusal_why(record)
    var never := String(record.get(HudRouteVocab.GATE_KIND_KEY, "")) == HudTileVocab.GATE_KIND_SITE
    if name != "":
        return {LOCK_BLOCKER_KEY: name, LOCK_WHY_KEY: why, LOCK_UNLOCK_KEY: HudWorkVocab.RUNG_LOCKED_TIP_SEPARATOR.join(
            PackedStringArray([HudWorkVocab.RUNG_LOCKED_LEARN_FORMAT % [name,
                HudWorkVocab.tending_rung_phrase(rung_name)], long]))}
    return {LOCK_BLOCKER_KEY: String(record.get(HudRouteVocab.GATE_SHORT_KEY, "")),
        LOCK_WHY_KEY: why, LOCK_UNLOCK_KEY: long, ROW_NEVER_KEY: never}

## A ROUTE, DEPOSIT or TILE refusal record as the sentence beside a shut button.
static func refusal_why(record: Dictionary) -> String:
    var kind := String(record.get(HudRouteVocab.GATE_KIND_KEY, ""))
    if kind == HudTileVocab.GATE_KIND_CRAFT:
        var name := String(record.get(HudRouteVocab.GATE_NAME_KEY, ""))
        return HudWorkVocab.WHY_NOBODY_KNOWS_UNNAMED if name == "" \
            else HudWorkVocab.WHY_NOBODY_KNOWS % name
    if kind == HudTileVocab.GATE_KIND_CREW:
        return HudWorkVocab.WHY_NOBODY_WORKS
    # The first sentence of the hover's: the fact, without what follows from it.
    var long := String(record.get(HudRouteVocab.GATE_LONG_KEY, "")).get_slice(". ", 0).trim_suffix(".")
    return long if long != "" else String(record.get(HudRouteVocab.GATE_SHORT_KEY, ""))

## The lock on a PLANT or ANIMAL rung. **The face is always a SHORT clause** — a gate reason is a
## sentence, and a sentence after the `🔒` elides to `This animal will n…`. In order:
##
## - barred from BELOW → `<rung> first`;
## - an OUTRIGHT bar (the species or the ground will never take this rung) → `can't be tamed` /
##   `can't be penned` per the rung, `not for this animal` on a rung the table does not name, and the
##   plant twin `nothing here grows to it`;
## - the rung's own CRAFT missing → the craft's display name off the ladder's knowledge roster
##   (`labels`, through `RungGates.RUNG_KNOWLEDGE_TRACKS`), with `Learn <craft> to raise this to <a
##   rung>.` leading the hover — `needs a craft` where the roster has not named it;
## - otherwise the rung's SOURCE gate → `tame it first` on an animal, `ground won't take seed` on a
##   plant.
##
## Every reason sentence follows in the hover, so nothing the face shortened is lost.
static func _track_lock(kind: String, source: Dictionary, prefix: String, verb: String,
        reasons: Array[String], knowledge: Dictionary, labels: Dictionary,
        rung_name: String, blocked_below: String = "") -> Dictionary:
    var lines: Array[String] = []
    var hunt := kind == SourceForecast.LABOR_KIND_HUNT
    var blocker := ""
    var why := ""
    var never := false
    var quote := RungQuotes.quote_of_verb(source, prefix, verb)
    if blocked_below != "":
        why = HudWorkVocab.WHY_TAME_FIRST if hunt \
            else HudWorkVocab.WHY_BUILD_FIRST % blocked_below.to_lower()
        blocker = HudFloraVocab.GATE_SHORT_PATH_BLOCKED_FORMAT % blocked_below
    elif _outright_bar(kind, source, prefix, verb) != "":
        never = true
        blocker = String(HudFloraVocab.GATE_SHORT_NEVER_BY_RUNG.get(verb,
            HudFloraVocab.GATE_SHORT_NOT_FOR_THIS_ANIMAL)) if hunt \
            else HudFloraVocab.GATE_SHORT_CROP_CANNOT_CLIMB
        why = HudWorkVocab.WHY_NOTHING_GROWS_TO_IT
        if hunt:
            why = HudWorkVocab.WHY_ANIMAL_NEVER_TAMED if blocker == HudFloraVocab.GATE_SHORT_NEVER_TAMED \
                else HudWorkVocab.WHY_ANIMAL_NEVER_PENNED if blocker == HudFloraVocab.GATE_SHORT_NEVER_PENNED \
                else HudWorkVocab.WHY_ANIMAL_NEVER
    elif RungGates.knowledge_gate_unmet(RungQuotes.quote_of_verb(source, prefix, verb), knowledge):
        var craft := String(labels.get(String(RungQuotes.quote_of_verb(source, prefix, verb).get(
            RungQuotes.KEY_UNLOCK, "")), "")).strip_edges()
        if craft != "":
            blocker = craft
            why = HudWorkVocab.WHY_NOBODY_KNOWS % craft
            lines.append(HudWorkVocab.RUNG_LOCKED_LEARN_FORMAT % [craft,
                HudWorkVocab.tending_rung_phrase(rung_name)])
        else:
            blocker = HudFloraVocab.GATE_SHORT_NEEDS_CRAFT_UNNAMED
            why = HudWorkVocab.WHY_NOBODY_KNOWS_UNNAMED
    else:
        blocker = HudFloraVocab.GATE_SHORT_HERD_UNTAMED if hunt \
            else HudFloraVocab.GATE_SHORT_GROUND_REFUSES
        why = _source_why(source, prefix, quote, hunt)
    lines.append_array(reasons)
    return {LOCK_BLOCKER_KEY: blocker, LOCK_WHY_KEY: why, ROW_NEVER_KEY: never,
        LOCK_UNLOCK_KEY: HudWorkVocab.RUNG_LOCKED_TIP_SEPARATOR.join(lines)}

## Why the source itself refuses a plant or animal rung: a herd another band holds, a lesson the site
## wants, a rung under it not finished, else the ground.
static func _source_why(source: Dictionary, prefix: String, quote: Dictionary, hunt: bool) -> String:
    var refusal := String(quote.get(RungQuotes.KEY_SITE_REFUSAL, "")).strip_edges()
    if refusal == RungQuotes.SITE_REFUSAL_PEN_TAKEN:
        return String(HudFloraVocab.SOW_REFUSAL_REASONS[refusal])
    if refusal == RungQuotes.SITE_REFUSAL_NEEDS_LESSON:
        return HudWorkVocab.WHY_NOBODY_KNOWS % RungQuotes.lesson_to_place(source, prefix).capitalize()
    if hunt:
        return HudWorkVocab.WHY_TAME_FIRST
    var sown := RungQuotes.verb_of(quote) == SourceForecast.IMPROVEMENT_SOW
    if refusal == "" and RungQuotes.requires_held_below(quote):
        var below := RungGates.required_rung_quote(source, prefix, quote)
        if not below.is_empty() and not bool(below.get(RungQuotes.KEY_REACHED, false)):
            return HudWorkVocab.WHY_BUILD_FIRST % RungQuotes.name_of(below).to_lower()
    return HudWorkVocab.WHY_GROUND_UNSOWABLE if sown else HudWorkVocab.WHY_GROUND_UNTENDABLE

## A plant or animal rung's work figure for its locked hover, `""` where the wire prices no job.
static func _track_figure(row: Dictionary) -> String:
    var work := float(row.get(ROW_WORK_KEY, WORK_UNKNOWN))
    if work <= WORK_UNKNOWN:
        return ""
    return HudWorkVocab.RUNG_TRACK_COST_UNDATED_FORMAT % DetailFormat.format_work_units(work)

## An aside beneath a row, in the quiet ink a gate reason takes everywhere else in this client — used
## for a locked rung's REASON, for a crop row's own price-and-payoff FACE, and for the two PRICE
## asides a rung above the standing one carries, which are four different statements in one shape
## rather than one statement with four meanings.
##
## `warn` is the ONE aside on this card that is not quiet — the stall warning, which says the band's
## shelf will not carry the build it is about to order. Defaulted false, so the reason and crop-face
## callers are untouched and the quiet register stays the rule rather than the exception.
## **ONE ASIDE — the small wrapped line beneath a row.** Public because the ROUTE card's abandon row
## states its consequence in exactly this register and must not draw a second small line of its own:
## an aside is an aside on any surface this ladder builds.
static func build_aside(text: String, warn: bool = false) -> Label:
    var label := Label.new()
    label.text = text
    label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    label.custom_minimum_size = Vector2(HudWorkVocab.RUNG_TRACK_WIDTH, 0.0)
    label.add_theme_color_override("font_color", HudStyle.WARN if warn else HudStyle.INK_FAINT)
    label.add_theme_font_size_override("font_size", HudWorkVocab.RUNG_TRACK_REASON_FONT_SIZE)
    label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    return label

# ---- THE PRICE ASIDES — the material half of the ladder (`docs/plan_standing_upkeep.md` §2.7) -----

## **WHAT RAISING THIS RUNG EATS, AND WHETHER THE SHELF WILL CARRY IT** — one aside for the pile, a
## second in WARN ink when the store cannot cover it, and `[]` when the rung swallows no material at
## all (which is every rung on the shipped ladder but `animal:pen`).
##
## ⛔ **AN EMPTY PILE IS "THIS RUNG EATS NOTHING", NOT "NOTHING IS KNOWN"** — the `MaterialPayoff`
## contract this whole wire follows — so it renders NO aside rather than a `0` or a dash. A rung that
## eats nothing must not read as one that eats badly.
## ⛔ **`stall_clause` IS FOR A CALLER WHOSE STALL THE SIM ALREADY RESOLVED, and the route branch is
## the one.** The derived path below divides the band's shelf by the pile per good — which needs the
## good's NAME, on both sides. A road's pile is nameless on the wire, and it does not need the
## derivation at all: `RouteState.buildMaterialDemand`/`buildMaterialSupplied` are this turn's draw
## already struck against the store, so the route caller hands the finished sentence in and the
## format, the ordering and the WARN ink stay here, shared, rather than being spelled a second time.
##
## **THE NOUN IS NO LONGER WHAT KEEPS THEM APART — THE ARITHMETIC IS.** `LadderRungState.buildMaterialId`
## names the road's material now, so the derived sentence *could* be composed; it would just be the
## wrong sum. The derived fraction is a STOCK over a PILE; a road's is the sim's own per-turn
## coverage, struck against every other claim on the store at the sim's priority. Pairing one with
## the other's wording would read as one calculation and be another.
## ⛔ **`derive_stall` NAMES WHICH AUTHORITY OWNS THE WARNING, and `""` alone could not.** An empty
## clause from a caller that derives means *nothing is short*; from a caller that owns the answer it
## means the same thing — but the derived path must not then run and produce a SECOND, different
## verdict. It did exactly that the day `buildMaterialId` landed: the route pile stopped being
## nameless, the worst-good search suddenly found `stone` in a store holding none, and a rung nobody
## had ordered grew `you have 0 stone — it will stall at about barely at all` — a warning about a
## build that is not happening, derived by the wrong authority from a stock the sim never consulted.
static func _build_price_asides(pile: Array[Dictionary],
        store: Dictionary, stall_clause: String = "",
        derive_stall: bool = true, raw_store: Dictionary = {}) -> Array[Dictionary]:
    var asides: Array[Dictionary] = []
    if pile.is_empty():
        return asides
    asides.append({
        RUNG_ASIDE_TEXT_KEY: HudWorkVocab.RUNG_TRACK_BUILD_MATERIAL_FORMAT % _material_terms(pile),
        RUNG_ASIDE_WARN_KEY: false,
    })
    if not derive_stall:
        if stall_clause != "":
            asides.append({
                RUNG_ASIDE_TEXT_KEY: stall_clause,
                RUNG_ASIDE_WARN_KEY: true,
            })
        return asides
    # **THE FRACTION IS THE WORST GOOD'S, AND THE CLAUSE NAMES THAT GOOD.** A build draws every good
    # in its pile at one coverage fraction, so the one the shelf runs out of first is what the whole
    # build stalls at — and a summed "you have 8 things" would be the currency this model refuses.
    var worst := ""
    var worst_share := 1.0
    for row in pile:
        var id := String(row.get(SourceForecast.MATERIAL_PAYOFF_ID_KEY, ""))
        var wanted := float(row.get(SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY, 0.0))
        if wanted < SourceForecast.MATERIAL_FLOW_MIN:
            continue
        var share := float(store.get(id, 0.0)) / wanted
        if share < worst_share:
            worst_share = share
            worst = id
    if worst == "":
        return asides
    var held := DetailFormat.material_held_text(worst,
        float(raw_store.get(worst, store.get(worst, 0.0))),
        float(store.get(worst, 0.0)), HudWorkVocab.RUNG_TRACK_MATERIAL_DECIMALS)
    var word := _stall_fraction_word(worst_share)
    # The barely arm is a whole clause of its own: "stall at about barely at all" is not a sentence.
    var stall := HudWorkVocab.RUNG_TRACK_STALL_BARELY_FORMAT % held \
        if word == HudWorkVocab.RUNG_TRACK_STALL_BARELY \
        else HudWorkVocab.RUNG_TRACK_STALL_FORMAT % [held, word]
    asides.append({
        RUNG_ASIDE_TEXT_KEY: stall,
        RUNG_ASIDE_WARN_KEY: true,
    })
    return asides

## **WHAT HOLDING THIS RUNG COSTS EVERY TURN** — the work rate and, beside it, the goods. One aside on
## every rung above the standing one, materials or not: the row's own face states a one-off price, and
## the second half of what the player is agreeing to has nowhere else to be said.
##
## ⛔ **BOTH TERMS ARE THE OFFERED RUNG'S OWN RATE, and the SOURCE'S current bill is a different
## question.** `build_upkeep_demand` and `build_upkeep_material_demand` both answer per RUNG — what
## THIS rung would cost to hold, at every fullness, on a rung nobody has started. That is the only
## question a player deciding whether to commit can act on, so neither clause may read the stamped
## `upkeep_material_demand` / `upkeep_demand` pair, which says what the source was BILLED this turn
## through the rung it already stands on. **On a source mid-climb the two disagree, and that is
## correct** — do not reconcile them.
##
## Reading the stamp for the goods clause is what this aside used to do, and it silenced the clause on
## the one row in the game that has a good to state: a **pastoral herd looking at the Pen row**, whose
## current rung (`animal:pastoral`) declares no material at all. `animal:pen` is the top of its branch
## so no track ever offers it from a penned herd, which left the material half unreachable in play.
##
## ⛔ **EMPTY MEANS THE RUNG EATS NO MATERIAL, never zero of something** — an empty quote renders NO
## material clause at all and the aside still states its work term.
##
## `[]` where the rung is free to hold in both currencies — a `0 work a turn` bill reads as a defect,
## and a rung that costs nothing should say nothing rather than say nothing twice.
static func _hold_price_asides(source: Dictionary, prefix: String,
        improvement: String) -> Array[Dictionary]:
    var asides: Array[Dictionary] = []
    var terms := _price_terms(
        SourceForecast.build_upkeep_demand(source, prefix, improvement),
        SourceForecast.build_upkeep_material_demand(source, prefix, improvement))
    if terms.is_empty():
        return asides
    asides.append({
        RUNG_ASIDE_TEXT_KEY: HudWorkVocab.RUNG_TRACK_HOLD_FORMAT % HudWorkVocab
            .RUNG_TRACK_PRICE_SEPARATOR.join(terms),
        RUNG_ASIDE_WARN_KEY: false,
    })
    return asides

## **WHAT THIS SOURCE IS BILLED TO STAND, PER TURN, AS TERMS** — `["1 work", "0.05 hurdles"]`, `[]`
## for a source that owes nothing at all. **`[]` IS THE WILD ANSWER AND IT IS THE GATE**: a source on
## no standing rung has no improvement to keep, so the work board inspector draws no Upkeep picker and
## no bill rather than a picker over a job that does not exist.
##
## ⛔ **ONE PRODUCER FOR *DOES THIS SITE OWE UPKEEP* AND FOR *WHAT DOES IT OWE*, deliberately.** The
## gate is `is_empty()` on the very list the line renders, so the picker cannot draw beside a bill that
## says nothing, nor a bill sit under a picker that did not draw. A re-derived rung test (`is_field`,
## `corralled`, a `domestication` threshold) would be a SECOND authority over a question
## `SourceForecast` already answers — and would additionally get the mid-climb case wrong: a source
## raising its FIRST rung stands on `wild` and is already billed, which is exactly what the stamped
## terms say and a rung word cannot.
##
## ⛔ **BOTH CURRENCIES, AND EITHER ONE ALONE IS ENOUGH.** A rung may owe work, goods, or both; a
## keeping kit speeds the work half even where the material half is zero, so the disjunction is what
## decides whether the picker is worth offering. The material half is `[]` on every shipped rung but
## `animal:pen` (`SourceForecast.FORECAST_UPKEEP_MATERIAL_DEMAND_KEY`), which is why reading only the
## work account would still have been right today and wrong on the next rung that eats a good.
##
## ⛔ **THE STAMPED PAIR, NEVER THE PER-RUNG QUOTE.** `_hold_price_asides` above answers *what would
## this rung cost to hold* for a rung nobody has started, and `SourceForecast.upkeep_state`'s own ⛔
## forbids reading one as the other — on a source mid-climb the two disagree by design. This one
## answers *what is this source billed right now*, which is the present-tense question the inspector's
## line asks and the only one a site already standing can be asked.
static func upkeep_price_terms(source: Dictionary, prefix: String) -> Array[String]:
    return _price_terms(
        float(SourceForecast.upkeep_state(source, prefix).get(
            "demand", SourceForecast.NO_UPKEEP_DEMAND)),
        SourceForecast.upkeep_material_demand(source, prefix))

## **THE GOODS HALF OF A SITE'S KEEPING BILL** alone — the work half is stated in whole workers by the
## tending line (`HudWorkVocab.tending_line`), so only the goods remain to be priced as terms.
static func upkeep_material_terms(source: Dictionary, prefix: String) -> Array[String]:
    return _material_term_list(SourceForecast.upkeep_material_demand(source, prefix))

## The work term and the goods terms of ONE bill, in that order — the shape both price readings take,
## so a rate quoted on the track and the same rate quoted on the work board cannot be worded two ways.
##
## ⛔ **A ZERO WORK RATE STATES NO WORK TERM AND AN EMPTY GOODS LIST STATES NO GOODS TERM** — the
## `MaterialPayoff` contract's own rule, one scope up: `0 work a turn` reads as a defect, and a bill
## that costs nothing in a currency should say nothing rather than say nothing twice.
static func _price_terms(work: float, goods: Array[Dictionary]) -> Array[String]:
    var terms: Array[String] = []
    if work >= SourceForecast.UPKEEP_WORK_MIN:
        terms.append(HudWorkVocab.RUNG_TRACK_HOLD_WORK_TERM % DetailFormat.format_work_units(work))
    terms.append_array(_material_term_list(goods))
    return terms

## **NO SHELF TO CONSULT** — what a caller that owns its own stall verdict passes, so the derived
## path has nothing to read even if it were reached. The route branch is the one such caller.
const NO_MATERIAL_STORE := {}

## The band's shelf as `{material_id: amount}` — the ONE place the shelf is turned into a
## lookup (via `DetailFormat.band_material_stock`), so the stall test reads a good's own stock and never a total across goods.
static func _material_store(band: Dictionary) -> Dictionary:
    # Every caller weighs a BUILD pile, so the stock is in the build pile's unit (panels for hurdles).
    return DetailFormat.band_material_stock(band, DetailFormat.StockAxis.BUILD)

## The shelf's RAW counts (`material_store`), the figure the materials list shows - what a stall clause
## states first, with the panel worth beside it where the two differ.
static func _raw_material_store(band: Dictionary) -> Dictionary:
    return DetailFormat.band_material_stock(band, DetailFormat.StockAxis.RAW)

## A per-good list joined for one clause — `6 hurdles · 2 rope`. **Never a sum**: one term per good is
## the whole contract, and a total is the retired trade axis under a new name.
static func _material_terms(rows: Array[Dictionary]) -> String:
    return HudWorkVocab.RUNG_TRACK_PRICE_SEPARATOR.join(_material_term_list(rows))

static func _material_term_list(rows: Array[Dictionary]) -> Array[String]:
    var terms: Array[String] = []
    for row in rows:
        var amount := float(row.get(SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY, 0.0))
        if amount < SourceForecast.MATERIAL_FLOW_MIN:
            continue
        terms.append(_material_term(String(row.get(
            SourceForecast.MATERIAL_PAYOFF_ID_KEY, "")), amount))
    return terms

## ONE good's amount and its name. **A material names itself** — the catalogue ships no display word,
## so the id IS the noun, which is the rule every material readout in this client follows. The amount
## is trimmed rather than fixed, so a whole pile reads `6` and a mending rate reads `0.05`.
##
## ⛔ **EVERY BRANCH REACHES HERE WITH A NAMED GOOD, AND THE NAMELESS ARM IS GONE.** It rendered the
## amount alone for one slice, when the route pile was a bare float — the row read `+ 20 to raise it`
## and *twenty of what?* is why `LadderRungState.buildMaterialId` was appended. A rung that eats
## nothing is now filtered out UPSTREAM (`HudRouteVocab.catalog_material_pile` answers `{}` unless
## both halves are there), so an id reaching this function is always a word.
static func _material_term(material_id: String, amount: float) -> String:
    return HudWorkVocab.RUNG_TRACK_MATERIAL_TERM % [
        DetailFormat.format_trimmed(amount, HudWorkVocab.RUNG_TRACK_MATERIAL_DECIMALS),
        material_id]

## **HOW FAR THE SHELF GETS, IN WORDS** — the NEAREST of `RUNG_TRACK_STALL_STEPS`' own values, so the
## ladder is the words themselves and there is no threshold table beside them to drift. Under the
## lowest named fraction's own nearest-neighbour boundary the answer is `barely at all`: a store
## covering a fortieth of a pile is nearer to nothing than to a tenth.
static func _stall_fraction_word(share: float) -> String:
    var steps: Array = HudWorkVocab.RUNG_TRACK_STALL_STEPS
    var lowest := float((steps[0] as Array)[0])
    if share < lowest * 0.5:
        return HudWorkVocab.RUNG_TRACK_STALL_BARELY
    var best := String((steps[0] as Array)[1])
    var best_gap := absf(share - lowest)
    for step in steps:
        var gap := absf(share - float((step as Array)[0]))
        if gap < best_gap:
            best_gap = gap
            best = String((step as Array)[1])
    return best

# ---- THE CROP STEP — the second page of the same card --------------------------------------------

## **IS THIS RUNG'S DECLARATION INCOMPLETE WITHOUT A CROP?** — the ONE test a caller asks before
## sending a picked rung straight to the command builder.
##
## **PLANT RUNGS ONLY, and the asymmetry is the model rather than an unfinished half.** `tame` and
## `corral` commit no species at all: an animal rung names the herd it is raised on and there is
## nothing left to choose, so making them ask would be a click that answers nothing.
static func rung_commits_a_crop(labor_kind: String) -> bool:
    return labor_kind == SourceForecast.LABOR_KIND_FORAGE

## **THE CROPS THIS RUNG MAY BE COMMITTED TO, EACH BESIDE WHAT IT PAYS — one row per legal plant,
## `Sim picks` LAST.**
##
## ⛔ **THE PAYOFF IS WHY THIS LIST EXISTS.** A list of names and shares relocates the trap rather than
## closing it: the player picks the dominant plant again, because it looks like the obvious answer,
## and a 100%-tobacco tile is exactly the ground where that is the worst choice available. Every row
## therefore states its FOOD at two decimals **including a zero** (`HudFloraVocab
## .FLORA_CROP_FOOD_CLAUSE_FORMAT`, the one clause here exempt from the render-only-when-non-zero
## rule), its fodder when it pays any, and ONE CLAUSE PER MATERIAL — never a summed materials figure,
## which is the retired trade axis under a new name.
##
## ⛔ **AND ON THE SOW RUNG EVERY ROW STATES ITS OWN PRICE.** The work half used to be one figure per
## PATCH — the patch's `field_work_cost`, struck against its commitment or the rung's auto-pick — so
## every crop in this list was quoted the default crop's price while the payoffs beside them moved,
## which defeats a list that exists to weigh work against payoff. The per-crop figure is on the wire
## (`CROP_SOW_WORK_COST_KEY`) and is quoted AS PUBLISHED: **neither number here is derived from the
## other, and neither is derived from `share`** — a committed patch's published share is its
## reweighted one while the price is struck on the tile's own basket, which is what the sim charges
## against.
##
## **A CROP THE WIRE PRICES NO SOW FOR RENDERS NO ROW AT ALL.** Absence is the sim saying this plant
## cannot climb to a Field here, so a row would offer a job that cannot be ordered — and a `0` in its
## place would read as a free Sow. It is also what keeps `Sim picks` honest: the rows left are exactly
## the plants `default_species_for_rung` chooses between, so the first of them IS what it resolves to.
##
## **THE FIGURES ARE THE RUNG'S OWN, read off the composition entry.** `sow_payoff` /
## `cultivate_payoff` and their fodder and material twins are what THIS rung would pay once it stands,
## per plant, on this ground; the per-biomass rates beside them describe the wild stand being gathered
## today and would answer a different question. The two rungs differ in KIND rather than by a factor
## (a sown Field is 100% its crop; a tended patch keeps its volunteers), so one never implies the
## other and the rung is passed in rather than guessed.
##
## `[]` where the rung commits no crop at all, or where the basket carries no plant it may legally
## take — the caller declares outright in both cases, which is what the sim does with an absent token.
static func crop_choices(source: Dictionary, prefix: String,
        improvement: String) -> Array[Dictionary]:
    var rows: Array[Dictionary] = []
    var rung_quote := RungQuotes.quote_of_verb(source, prefix, improvement)
    if rung_quote.is_empty():
        return rows
    # A `sown` rung plants a crop and is PRICED per crop; any other plant rung weeds toward a plant
    # already standing and carries no per-crop work figure.
    # A rung that commits no crop has nothing to choose between.
    if not RungQuotes.requires_crop(rung_quote):
        return rows
    var sown := RungQuotes.places_source(rung_quote)
    for entry in SourceForecast.flora_basket_entries(
            source.get(prefix + CROP_COMPOSITION_KEY, [])):
        var entry_quote := RungQuotes.entry_quote(entry, improvement)
        if not bool(entry_quote.get(RungQuotes.KEY_CAN_CLIMB, false)):
            continue
        # The wire's own refusal, and only a sown rung has a price to be refused: a priceless quote
        # (`work_cost` 0) is the sim saying this plant cannot climb to the rung on this ground, so a
        # row would offer a job that cannot be ordered -- and a `0` would read as a free build.
        if sown and float(entry_quote.get(RungQuotes.KEY_WORK_COST, 0.0)) <= 0.0:
            continue
        rows.append({
            CROP_SPECIES_KEY: String(entry.get("species", "")),
            CROP_LABEL_KEY: _crop_label(entry),
            CROP_ROLE_KEY: String(entry.get("role", "")),
            CROP_FACE_KEY: _crop_face(entry, improvement, sown),
        })
    if rows.is_empty():
        return rows
    # **`Sim picks` IS LAST AND NAMES WHAT IT WOULD LAND ON.** Leading the list is what a hurried
    # player takes, and the whole defect was a default nobody had to look at; stating the plant it
    # resolves to (the first legal entry, the wire's share-DESC order being the sim's own auto-pick)
    # makes it exactly as loud about the consequence as the rows above it.
    rows.append({
        CROP_SPECIES_KEY: CROP_SIM_PICKS,
        CROP_LABEL_KEY: HudWorkVocab.RUNG_CROP_SIM_PICKS_LABEL,
        CROP_FACE_KEY: HudWorkVocab.RUNG_CROP_SIM_PICKS_NOTE_FORMAT % String(
            (rows[0] as Dictionary).get(CROP_LABEL_KEY, "")),
    })
    return rows

## `🌾 Wild Emmer 62%` — the plant written EXACTLY as the tile card and the compose sheet's chips
## write it, composed from those surfaces' own consts rather than a second spelling. One plant reads
## one way in this client, or the card and this list start disagreeing about the same stand.
static func _crop_label(entry: Dictionary) -> String:
    var name := HudFloraVocab.FLORA_SHARE_FORMAT % [
        String(entry.get("display_name", "")), int(entry.get("percent", 0))]
    var role := FoodIcons.for_crop_role(String(entry.get("role", "")))
    return name if role == "" else "%s %s" % [role, name]

## What committing THIS plant on THIS rung would COST, and what it would then pay, per turn, per
## account — `38 work · 0.00 food · 1.12 tobacco`.
##
## **THE COST LEADS**, because it is the figure two rows of one picker most differ by and because a
## price is read before the payoffs it is weighed against. It renders on the Sow rung alone: a
## Cultivate's build cost is unscaled, so the wire prices no per-crop figure for it and a clause here
## would have to invent one.
static func _crop_face(entry: Dictionary, improvement: String, sown: bool) -> String:
    var quote := RungQuotes.entry_quote(entry, improvement)
    var face := ""
    if sown:
        # Quoted, never re-derived. `crop_choices` has already refused every row without a price, so
        # this read can never fall back to a zero that would advertise a free build.
        face += HudFloraVocab.FLORA_CROP_WORK_CLAUSE_FORMAT % DetailFormat.format_work_units(
            float(quote.get(RungQuotes.KEY_WORK_COST, 0.0)))
    # **THE FOOD CLAUSE RENDERS AT ZERO.** See `crop_choices` -- a cash crop's payoff is exactly `0`,
    # and the unstated zero is the whole reason this step exists.
    face += HudFloraVocab.FLORA_CROP_FOOD_CLAUSE_FORMAT % float(
        quote.get(RungQuotes.KEY_FOOD_PAYOFF, 0.0))
    var fodder := float(quote.get(RungQuotes.KEY_FODDER_PAYOFF, 0.0))
    if SourceForecast.has_component(fodder):
        face += HudFloraVocab.FLORA_CROP_HAY_CLAUSE_FORMAT % fodder
    for row_variant in SourceForecast.material_payoff_rows(
            quote.get(RungQuotes.KEY_MATERIAL_PAYOFF, [])):
        var row: Dictionary = row_variant
        var amount := float(row.get(SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY, 0.0))
        if not SourceForecast.has_component(amount):
            continue
        face += HudFloraVocab.FLORA_CROP_MATERIAL_CLAUSE_FORMAT % [
            amount, String(row.get(SourceForecast.MATERIAL_PAYOFF_ID_KEY, ""))]
    # The leading separator belongs between clauses, not before the first one.
    return face.trim_prefix(HudFloraVocab.FLORA_CROP_CLAUSE_LEAD)

## **THE CROP STEP AS CONTROLS** — a pressable row per crop over its price-and-payoff aside, and a
## Back row.
##
## `on_pick` takes the row's SPECIES key, which is what the command carries; `on_back` returns to the
## rung list. Both are `Callable`s, `build_track`'s own treatment — this layer holds no state.
## **`improvement` NAMES THE RUNG BEING COMMITTED, and it picks the title.** A Cultivate weeds toward
## a plant already standing; only a Sow plants one. See `HudWorkVocab.RUNG_CROP_TITLE_TEND`.
static func build_crop_step(rows: Array[Dictionary], on_pick: Callable,
        on_back: Callable, sown: bool) -> VBoxContainer:
    var column := VBoxContainer.new()
    column.set_meta(HudWorkVocab.RUNG_CROP_STEP_META, true)
    column.add_theme_constant_override("separation", HudWorkVocab.RUNG_TRACK_ROW_SEPARATION)
    column.custom_minimum_size = Vector2(HudWorkVocab.RUNG_TRACK_WIDTH, 0.0)
    var title := Label.new()
    title.text = HudWorkVocab.RUNG_CROP_TITLE_GROW if sown else HudWorkVocab.RUNG_CROP_TITLE_TEND
    title.add_theme_color_override("font_color", HudStyle.INK_DIM)
    title.add_theme_font_size_override("font_size", HudWorkVocab.RUNG_TRACK_TITLE_FONT_SIZE)
    column.add_child(title)
    if rows.is_empty():
        column.add_child(build_aside(HudWorkVocab.RUNG_CROP_NONE_NOTE))
    for row in rows:
        column.add_child(_build_crop_row(row, on_pick))
        column.add_child(build_aside(String(row.get(CROP_FACE_KEY, ""))))
    column.add_child(_build_back_row(on_back))
    return column

## One crop's pressable row. Full width — a crop name plus its share is the whole face and there is no
## second column to line up, unlike a rung's name-beside-its-price.
static func _build_crop_row(row: Dictionary, on_pick: Callable) -> Button:
    var pick := Button.new()
    pick.text = String(row.get(CROP_LABEL_KEY, ""))
    var role := String(row.get(CROP_ROLE_KEY, ""))
    var role_glyph := FoodIcons.for_crop_role(role)
    var role_path := CropRoleSprites.path_for(role) if role_glyph != "" else ""
    var role_tex: Texture2D = IconSprites.texture_for(role_path) if role_path != "" else null
    if role_tex != null and pick.text.begins_with(role_glyph + " "):
        # Art OR glyph, never both: the label keeps its words and the role's art leads it.
        pick.text = pick.text.substr(role_glyph.length() + 1)
        pick.icon = role_tex
        pick.expand_icon = true
        pick.add_theme_constant_override("icon_max_width", CROP_ROW_ICON_PX)
    pick.set_meta(HudWorkVocab.RUNG_CROP_ROW_META, String(row.get(CROP_SPECIES_KEY, "")))
    pick.focus_mode = Control.FOCUS_NONE
    pick.alignment = HORIZONTAL_ALIGNMENT_LEFT
    pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    HudStyle.apply_button(pick, "ghost")
    HudWidgets.compact(pick, HudWorkVocab.RUNG_TRACK_ROW_FONT_SIZE, HudWorkVocab.WORK_PAGER_PADDING_V)
    var species := String(row.get(CROP_SPECIES_KEY, ""))
    pick.pressed.connect(func() -> void: on_pick.call(species))
    return pick

static func _build_back_row(on_back: Callable) -> Button:
    var back := Button.new()
    back.text = HudWorkVocab.RUNG_CROP_BACK_LABEL
    back.focus_mode = Control.FOCUS_NONE
    back.alignment = HORIZONTAL_ALIGNMENT_LEFT
    back.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    HudStyle.apply_button(back, "ghost")
    HudWidgets.compact(back, HudWorkVocab.RUNG_TRACK_ROW_FONT_SIZE, HudWorkVocab.WORK_PAGER_PADDING_V)
    back.add_theme_color_override("font_color", HudStyle.INK_DIM)
    back.pressed.connect(func() -> void: on_back.call())
    return back

## **WHAT THE RIGHT-HAND SLOT SAYS.** A rung at or below where the source stands states its STATE and
## no figure at all — that is the receipt-not-discount property, rendered: a banked rung is not a
## discount to be quoted, it is a thing already bought.
static func _row_face(row: Dictionary, state: String) -> String:
    # ⛔ **A FINISHED FACE WINS, and only the route branch supplies one.** That branch's face is
    # `<figure> · <nearest refusal>` — a composition its PRODUCER makes, since it alone knows which of
    # several refusals is nearest — so deriving one here from the state would overwrite it with the
    # single word this cut removed.
    var supplied := String(row.get(ROW_FACE_KEY, ""))
    if supplied != "":
        return supplied
    match state:
        STATE_BANKED: return HudWorkVocab.RUNG_TRACK_STATE_BANKED
        STATE_STANDING: return HudWorkVocab.RUNG_TRACK_STATE_STANDING
        STATE_LOCKED: return HudWorkVocab.RUNG_TRACK_STATE_LOCKED
        # **A ROUTE RUNG NOBODY DECLARES STATES THE CAUSE, NOT A PRICE.** It carries a real
        # `workCost` of zero and a `locked` face would read as a refusal; what is true is that
        # traffic raises it and there is no order to give.
        STATE_UNORDERED: return HudWorkVocab.RUNG_TRACK_STATE_WORN_IN
    var work := float(row.get(ROW_WORK_KEY, WORK_UNKNOWN))
    if work <= WORK_UNKNOWN:
        # The wire prices no such job on this source. The state word is the whole of what is known.
        return _state_word(state)
    var turns := DetailFormat.build_turns_clause(int(row.get(ROW_TURNS_KEY,
        SourceForecast.BUILD_TURNS_NO_ESTIMATE)))
    if turns == "":
        return HudWorkVocab.RUNG_TRACK_COST_UNDATED_FORMAT % DetailFormat.format_work_units(work)
    return HudWorkVocab.RUNG_TRACK_COST_FORMAT % [DetailFormat.format_work_units(work), turns]

## **WHAT A TRACK ROW SAYS IT COSTS**, as the card prints it.
static func row_face(row: Dictionary) -> String:
    return _row_face(row, String(row.get(ROW_STATE_KEY, "")))

## **EVERY STATE `_row_face` CAN REACH HAS AN ARM HERE, and the third one is why.** `open` had none —
## there was no `RUNG_TRACK_STATE_OPEN` to return — so an open rung the wire prices no job on rendered
## a **`Button` with no text that still emitted its `tame`/`corral` declaration on press**, which is
## the worst shape a control can take. Reachable through a herd the snapshot no longer carries: the
## source resolves to `{}`, `husbandry_ceiling` defaults to the pen so no outright bar fires, and
## `build_work_cost` reads nothing.
##
## **The word rather than a refusal to build the row**, because a track exists to state the WHOLE
## branch: dropping a selectable rung reads as a shorter ladder, which is the same failure a hidden
## locked rung would be, and the destination is real whether or not this client can price it. With all
## three arms present the `""` below is unreachable — it is the compile-time else, not a state.
static func _state_word(state: String) -> String:
    match state:
        STATE_PATH: return HudWorkVocab.RUNG_TRACK_STATE_PATH
        STATE_TARGET: return HudWorkVocab.RUNG_TRACK_STATE_TARGET
        STATE_OPEN: return HudWorkVocab.RUNG_TRACK_STATE_OPEN
    return ""

## The row's ink. `SIGNAL` is what this HUD spells a LIVE state in — the rung you stand on and the one
## you are heading for — and `SIGNAL_DEEP` is the one step down a rung under construction already
## wears on the work board, which is exactly what a leg on the way is.
static func _state_color(state: String) -> Color:
    match state:
        STATE_BANKED: return HudStyle.INK_FAINT
        # **THE RUNG YOU STAND ON IS A PLAIN MARKER**, never the SIGNAL a press wears — it read as a
        # link. Its words say where you are; the ink only has to not invite a click.
        STATE_STANDING: return HudStyle.INK
        STATE_PATH: return HudStyle.SIGNAL_DEEP
        STATE_TARGET: return HudStyle.SIGNAL
        STATE_LOCKED: return HudStyle.INK_DIM
        # A rung above you that you cannot press reads in the quiet ink, whether it is refused or
        # merely unorderable — the WORD beside it is what tells those two apart.
        STATE_UNORDERED: return HudStyle.INK_DIM
    return HudStyle.INK

## **WHERE THE SOURCE STANDS — the HIGHEST banked rung, `0` (the wild floor) when none is.** Walked
## top-down for the reason `BandPanelController._work_source_rung` tests the higher rung first: a
## Field is ALSO cultivated, so a bottom-up walk would stop at the rung beneath the one it stands on.
##
## **`improvement_is_done` IS THE TEST, and it compares the source's STANDING rung at-or-above** — a
## Field sown straight from wild ground reports `is_cultivated` false forever, and its Cultivate is
## still bought and paid for.
static func _standing_index(branch: Array) -> int:
    for index in range(branch.size() - 1, 0, -1):
        if bool((branch[index] as Dictionary).get(RungQuotes.KEY_REACHED, false)):
            return index
    return 0

## Which rung of this branch an improvement VERB names -- `-1` for none, which is what
## `IMPROVEMENT_NONE` answers and is why an unqueued source has no path and no target.
static func _index_of_improvement(branch: Array, improvement: String) -> int:
    if improvement == SourceForecast.IMPROVEMENT_NONE:
        return -1
    for index in range(branch.size()):
        if RungQuotes.verb_of(branch[index] as Dictionary) == improvement:
            return index
    return -1

static func _legs_by_rung(source: Dictionary, prefix: String) -> Dictionary:
    var by_rung := {}
    for leg in SourceForecast.build_legs(source, prefix):
        by_rung[String(leg.get(SourceForecast.BUILD_LEG_RUNG_KEY, ""))] = leg
    return by_rung

## `WORK_UNKNOWN` where the wire prices no such job on this source, which every face renders as no
## figure rather than as a free rung.
static func _work_remaining(source: Dictionary, prefix: String, improvement: String,
        legs: Dictionary, rung_key: String) -> float:
    if legs.has(rung_key):
        return float((legs[rung_key] as Dictionary).get(SourceForecast.BUILD_LEG_WORK_KEY, 0.0))
    var cost := SourceForecast.build_work_cost(source, prefix, improvement)
    if cost <= SourceForecast.BUILD_WORK_COST_NONE:
        return WORK_UNKNOWN
    return maxf(cost - SourceForecast.build_work_done(source, prefix, improvement), 0.0)

static func _leg_turns(legs: Dictionary, rung_key: String) -> int:
    if not legs.has(rung_key):
        return SourceForecast.BUILD_TURNS_NO_ESTIMATE
    return int((legs[rung_key] as Dictionary).get(SourceForecast.BUILD_LEG_TURNS_KEY,
        SourceForecast.BUILD_TURNS_NO_ESTIMATE))

## The rung's own NAME — `DetailFormat.rung_badge_word`'s word behind the glyph the work row's rung
## mark already draws, so the track and the board name one rung one way.
static func _rung_name(improvement: String, source: Dictionary = {}, prefix: String = "") -> String:
    if improvement == SourceForecast.IMPROVEMENT_NONE:
        return HudWorkVocab.RUNG_TRACK_WILD_NAME
    return HudWorkVocab.RUNG_TRACK_NAME_FORMAT % [
        FoodIcons.for_policy(improvement), DetailFormat.rung_badge_word(improvement, source, prefix)]

## The KNOWLEDGE and SOURCE gates, through `RungGates` — the ONE definition, so the track, the `⌃`
## mark, the map badge and the compose sheet cannot disagree about what is climbable.
static func _gates(kind: String, source: Dictionary, prefix: String,
        knowledge: Dictionary) -> Dictionary:
    return RungGates.source_gates(source, prefix, knowledge)

## **EVERY REASON THIS RUNG IS REFUSED — `[]` when it is not.** Two kinds, and the ORDER is the point:
## an OUTRIGHT bar comes first, because *no aurochs will ever be penned* supersedes *your people know
## Penning 45%* — quoting the knowledge on a species that can never use it sends the player to earn a
## craft that buys them nothing here.
static func _rung_refusals(kind: String, source: Dictionary, prefix: String, improvement: String,
        gates: Dictionary) -> Array[String]:
    var outright := _outright_bar(kind, source, prefix, improvement)
    if outright != "":
        return [outright] as Array[String]
    return RungGates.gate_reasons_for(gates, improvement)

## **WHAT THE SPECIES OR THE GROUND WILL NEVER ADMIT** — `""` when the rung is admitted at all.
##
## `RungGates.hunt_rungs_admitted` / `any_crop_allows` WITHHOLD such a rung, which is right for a
## MARK: a mark promises the verb is available. A TRACK says what the branch holds, so the same answer
## has to arrive as a visible refusal instead — the three this function returns, which are
## `HudFloraVocab.GATE_REASON_SPECIES_NEVER_TAMED` / `_NEVER_PENNED` on the animal web and
## `GATE_REASON_CROP_CANNOT_CLIMB_FORMAT` on the plant one.
static func _outright_bar(kind: String, source: Dictionary, prefix: String,
        improvement: String) -> String:
    var quote := RungQuotes.quote_of_verb(source, prefix, improvement)
    if quote.is_empty():
        return ""
    if kind == SourceForecast.LABOR_KIND_HUNT:
        # **A RUNG ABOVE THE SPECIES' CEILING IS BARRED OUTRIGHT**, read off the ceiling's own rung id
        # (`RungQuotes.admits`): `wild` bars the whole branch above the floor, which the Corral row
        # states, the Tame row states through the same test, and neither invents a second wording for.
        if RungQuotes.admits(source, prefix, quote):
            return ""
        return String(HudFloraVocab.GATE_REASON_NEVER_BY_RUNG.get(improvement,
            HudFloraVocab.GATE_REASON_SPECIES_NEVER_FALLBACK_FORMAT
                % RungQuotes.name_of(quote).to_lower()))
    if RungGates.any_crop_allows(source, prefix, improvement):
        return ""
    return HudFloraVocab.GATE_REASON_CROP_CANNOT_CLIMB_FORMAT \
        % DetailFormat.rung_badge_word(improvement, source, prefix)

# ---- THE TWO DEPOSIT BRANCHES — a THIRD sibling of `track`, never a widening of it ----------------
#
# ⛔ **EVERY LABEL, PRICE, PAYOFF AND GATE COMES OFF THE CATALOG** (`HudDepositVocab`'s `catalog_*`
# readers over `SubsistenceSection.ladderRungs`). Nothing here hard-codes the five shipped rungs: a
# rung added to `intensification_ladder.json` appears as a row with no client edit at all.

## **THE DEPOSIT BRANCH FOR ONE WORKING, BOTTOM RUNG FIRST — ONE LINE PER RUNG.**
##
## `deposit` is the raw `deposits` row, `ladder` the WHOLE catalog (both branches — this filters to
## the working's own, because `order` is per branch), `knowledge` the faction's `{track: progress}`
## row and `labels` the `{knowledge_id: display_name}` lookup off the ladder's knowledge roster.
##
static func deposit_track(deposit: Dictionary, ladder: Array[Dictionary], knowledge: Dictionary,
        labels: Dictionary, cutters: int,
        builders: int = SourceForecast.BUILD_CREW_NONE,
        band: Dictionary = {}) -> Array[Dictionary]:
    var rows: Array[Dictionary] = []
    var branch := HudDepositVocab.branch_of(deposit)
    var catalog := HudDepositVocab.branch_ladder(ladder, branch)
    var gates := RungGates.deposit_gates(deposit, ladder, knowledge, labels, cutters)
    var standing_order := HudDepositVocab.ladder_order_of(catalog,
        HudDepositVocab.rung_of(deposit))
    var floor_entry := HudDepositVocab.branch_floor_entry(ladder, branch)
    var store := _material_store(band)
    var meter := HudDepositVocab.build_fraction_of(deposit)
    # ⛔ **IS THE RUNG ABOVE THE STANDING ONE ACTUALLY BEING RAISED?** — a declaration on the wire, or
    # work already banked against it. Resolved ONCE, because only one row can own the meter, and the
    # declaration is tested FIRST for the route branch's reason: `build_fraction` measures against the rung
    # AT RISK, which on a working with nothing banked above it falls back to the rung HELD — so a
    # `quarry` ordered this turn publishes an honest `1.0` for a completed gathering rung.
    var climbing := HudDepositVocab.is_queued(deposit) \
        or (meter > HudDepositVocab.METER_UNSTARTED and meter < HudDepositVocab.METER_COMPLETE)
    # **THE METER BELONGS TO THE FIRST ROW ABOVE THE STANDING RUNG AND TO NO OTHER.** Tracked as a
    # latch rather than an `order + 1` test, because a catalog's orders need not be contiguous.
    var approach_placed := false
    for entry in catalog:
        var rung_key := HudDepositVocab.catalog_rung_key(entry)
        var row := {
            ROW_RUNG_KEY: rung_key,
            ROW_IMPROVEMENT_KEY: HudDepositVocab.catalog_verb(entry),
            ROW_NAME_KEY: HudDepositVocab.catalog_display_name(entry),
            ROW_NAME_WIDTH_KEY: HudDepositVocab.DEPOSIT_LADDER_NAME_WIDTH,
            ROW_WORK_KEY: WORK_UNKNOWN,
            ROW_TURNS_KEY: SourceForecast.BUILD_TURNS_NO_ESTIMATE,
            ROW_REASONS_KEY: [] as Array[String],
            ROW_BUILD_ASIDES_KEY: [] as Array[Dictionary],
            ROW_HOLD_ASIDES_KEY: [] as Array[Dictionary],
            ROW_SELECTABLE_KEY: false,
        }
        var order := HudDepositVocab.catalog_order(entry)
        if order < standing_order:
            row[ROW_STATE_KEY] = STATE_BANKED
            rows.append(row)
            continue
        if order == standing_order:
            # ⛔ **THE FREE FLOOR RENDERS AS A FACT, AND THIS IS THE ARM IT ARRIVES ON.** A working
            # standing on `forestry:deadfall` reads `where you are` in the live ink — a `Label`, no
            # price, no `0 work`, no disabled control — because that is what the shape says: a rung
            # you hold is not a choice on offer.
            row[ROW_STATE_KEY] = STATE_STANDING
            rows.append(row)
            continue
        var is_approach_row := not approach_placed
        approach_placed = true
        var is_building := is_approach_row and climbing
        var refusals := RungGates.deposit_gates_for(gates, rung_key)
        row[ROW_TOOLTIP_KEY] = _deposit_tooltip(entry, refusals, floor_entry)
        if HudDepositVocab.catalog_verb(entry) == HudDepositVocab.RUNG_CATALOG_NONE:
            # ⛔ **A RUNG NOBODY DECLARES IS NOT REFUSED — the ground already offers it.** `locked`
            # would be a lie in the one direction that matters, so the row takes the seventh state
            # and SUPPLIES its own word: `RUNG_TRACK_STATE_WORN_IN` is the route branch's traffic
            # metaphor and describes nothing that happens to a deposit.
            row[ROW_STATE_KEY] = STATE_UNORDERED
            row[ROW_FACE_KEY] = HudWorkVocab.RUNG_TRACK_STATE_GROUND_GIVES
            rows.append(row)
            continue
        row[ROW_WORK_KEY] = HudDepositVocab.catalog_work_cost(entry)
        var figure := HudDepositVocab.deposit_ladder_price_face(entry)
        if is_building:
            # ⛔ **A ROW ALREADY ORDERED IS NOT A PURCHASE BEING WEIGHED**, so `250 work` on it
            # answers a question nobody is asking; what the player opened the track to find out is
            # whether the press LANDED. `build_value` is the shared five-sentinel countdown a patch,
            # a herd and a road all render through, so `0%` on a job with no hands yet reads as
            # the receipt it is rather than as a failed command.
            var progress := HudDepositVocab.build_value(deposit, builders)
            if progress != "":
                figure = progress
            row[ROW_ROUTE_BUILDING_KEY] = true
        if refusals.is_empty():
            row[ROW_STATE_KEY] = STATE_OPEN
            row[ROW_SELECTABLE_KEY] = true
            row[ROW_FACE_KEY] = figure
            # **THE PILE COMES THROUGH THE SHARED COMPOSER**, with the band's own shelf behind it —
            # the plant and animal branches' path, not the route branch's: a deposit publishes no
            # per-turn material draw of its own, so the stall verdict is DERIVED here from the shelf
            # against the pile exactly as a pen's hurdles are.
            var asides := _build_price_asides(_deposit_pile(entry), store, "", true, _raw_material_store(band))
            if is_building:
                if builders <= SourceForecast.BUILD_CREW_NONE:
                    asides.append({
                        RUNG_ASIDE_TEXT_KEY: HudRouteVocab.ROAD_LADDER_NO_BUILDERS_ASIDE,
                        RUNG_ASIDE_WARN_KEY: true,
                    })
            row[ROW_BUILD_ASIDES_KEY] = asides
            rows.append(row)
            continue
        # ⛔ **ONE REFUSAL ON THE ROW AND ALL OF THEM IN THE HOVER**, and never the word `locked`
        # beside a reason that already is the state.
        row[ROW_STATE_KEY] = STATE_LOCKED
        _lock_row(row, _record_lock(RungGates.deposit_row_refusal_record(refusals),
            String(row[ROW_NAME_KEY])),
            "" if HudDepositVocab.catalog_upkeep(entry) >= SourceForecast.UPKEEP_WORK_MIN else figure)
        # **A REFUSED RUNG STATES ITS PILE TOO** — a rung the track refuses today is still one the
        # player is planning toward, and a price hidden behind a refusal is a price nobody can plan
        # against. **No stall clause**: the shelf is weighed against a build that is not happening.
        row[ROW_BUILD_ASIDES_KEY] = _build_price_asides(_deposit_pile(entry),
            NO_MATERIAL_STORE, "", false)
        rows.append(row)
    return rows

## **THE DEPOSIT PILE AS THE SHARED COMPOSER TAKES IT** — one `MaterialPayoff`-shaped row, or `[]` for
## a rung that eats nothing, which is every rung of either branch but `extraction:quarry`. The
## amount and its noun are paired inside `catalog_material_pile` so no caller can read half of one.
static func _deposit_pile(entry: Dictionary) -> Array[Dictionary]:
    var pile: Array[Dictionary] = []
    var row := HudDepositVocab.catalog_material_pile(entry)
    if not row.is_empty():
        pile.append(row)
    return pile

## **EVERYTHING THE ROW STOPPED SAYING, AS ONE HOVER.** In reading order: what it costs to raise AND
## to keep, what it buys, then every refusal in the gate layer's own order.
##
## ⛔ **THE PRICE LINE RENDERS ONLY WHERE THE RUNG OWES UPKEEP** — on a free rung it would restate the
## face and add nothing. **NO TURNS LINE AT ALL**, on any row: see `deposit_track`.
static func _deposit_tooltip(entry: Dictionary, refusals: Array,
        floor_entry: Dictionary) -> String:
    var lines: Array[String] = []
    var upkeep := HudDepositVocab.catalog_upkeep(entry)
    if upkeep >= SourceForecast.UPKEEP_WORK_MIN:
        # **THE RATE IS SPELLED HERE EXACTLY AS THE ROW SPELLS IT** — two decimals, because the face
        # states this same bill one line away and a hover reading `1.5` beside a row reading `1.50`
        # is one number told two ways on one card.
        lines.append(HudDepositVocab.DEPOSIT_LADDER_TIP_PRICE_FORMAT % [
            DetailFormat.format_work_units(HudDepositVocab.catalog_work_cost(entry)),
            DetailFormat.format_trimmed(upkeep, HudDepositVocab.DEPOSIT_LADDER_RATE_DECIMALS)])
    var payoff := HudDepositVocab.deposit_payoff_clause(entry, floor_entry)
    if payoff != "":
        lines.append(payoff)
    lines.append_array(RungGates.deposit_tooltip_refusals(refusals))
    return HudDepositVocab.DEPOSIT_LADDER_TIP_SEPARATOR.join(lines)

## The deposit twin of `route_building_verb`, and it is that function verbatim: `ROW_ROUTE_BUILDING_KEY`
## is a property of the ROW rather than of the branch that wrote it, so a caller that needs to tell a
## press on the row being raised from a press on one merely offered reads one answer either way.
static func deposit_building_verb(rows: Array[Dictionary]) -> String:
    return route_building_verb(rows)

# ---- THE TILE-SOURCED BRANCHES -- a FOURTH sibling of `track`, `deposit_track`'s twin ---------------
#
# ⛔ **NOTHING HERE NAMES A BRANCH.** Every label, price, pile and gate comes off the catalog rows of the
# branch (`HudTileVocab.tile_ladder`) and the tile (`tile_info.belief`, the band's crew), so a tile branch
# added to `intensification_ladder.json` appears with no client edit.

## **ONE TILE BRANCH ON ONE HEX, BOTTOM RUNG FIRST -- ONE LINE PER RUNG.**
##
## `site` is the `HudTileVocab.site_of` normalisation of the `tile_improvements` row (the root rung where
## nothing is placed yet), `ladder` the WHOLE catalog, `crew` the count of player bands HOLDING a tile row on it
## (`tile_rows_held`, NOT the staffed count), `tile_info` the land card's dict (the belief the site gate reads) and `band` the acting band, whose store
## the stone pile is weighed against.
##
## ⛔ **THE PILE IS AN AMBER ASIDE, NEVER A REFUSAL.** The sim draws it from the store as the meter climbs
## and a dry store stalls the build, so the aside states the stall and the press stays live.
static func tile_track(site: Dictionary, ladder: Array[Dictionary], knowledge: Dictionary,
        labels: Dictionary, crew: int, tile_info: Dictionary,
        builders: int = SourceForecast.BUILD_CREW_NONE,
        band: Dictionary = {}) -> Array[Dictionary]:
    var rows: Array[Dictionary] = []
    var branch := HudDepositVocab.branch_of(site)
    var catalog := HudDepositVocab.branch_ladder(ladder, branch)
    var gates := RungGates.tile_gates(site, ladder, knowledge, labels, crew, tile_info)
    var standing_order := HudDepositVocab.ladder_order_of(catalog, HudDepositVocab.rung_of(site))
    var floor_entry := HudDepositVocab.branch_floor_entry(ladder, branch)
    var store := _material_store(band)
    var climbing := HudDepositVocab.is_queued(site)
    var approach_placed := false
    for entry in catalog:
        var rung_key := HudDepositVocab.catalog_rung_key(entry)
        var row := {
            ROW_RUNG_KEY: rung_key,
            ROW_IMPROVEMENT_KEY: HudDepositVocab.catalog_verb(entry),
            ROW_NAME_KEY: HudDepositVocab.catalog_display_name(entry),
            ROW_NAME_WIDTH_KEY: HudTileVocab.TILE_LADDER_NAME_WIDTH,
            ROW_WORK_KEY: WORK_UNKNOWN,
            ROW_TURNS_KEY: SourceForecast.BUILD_TURNS_NO_ESTIMATE,
            ROW_REASONS_KEY: [] as Array[String],
            ROW_BUILD_ASIDES_KEY: [] as Array[Dictionary],
            ROW_HOLD_ASIDES_KEY: [] as Array[Dictionary],
            ROW_SELECTABLE_KEY: false,
        }
        var order := HudDepositVocab.catalog_order(entry)
        if order < standing_order:
            row[ROW_STATE_KEY] = STATE_BANKED
            rows.append(row)
            continue
        if order == standing_order:
            row[ROW_STATE_KEY] = STATE_STANDING
            rows.append(row)
            continue
        var is_approach_row := not approach_placed
        approach_placed = true
        var is_building := is_approach_row and climbing
        var refusals := RungGates.tile_gates_for(gates, rung_key)
        row[ROW_TOOLTIP_KEY] = _tile_tooltip(entry, refusals, floor_entry)
        if HudDepositVocab.catalog_verb(entry) == HudDepositVocab.RUNG_CATALOG_NONE:
            row[ROW_STATE_KEY] = STATE_UNORDERED
            row[ROW_FACE_KEY] = HudWorkVocab.RUNG_TRACK_STATE_GROUND_GIVES
            rows.append(row)
            continue
        row[ROW_WORK_KEY] = HudDepositVocab.catalog_work_cost(entry)
        var figure := HudDepositVocab.deposit_ladder_price_face(entry)
        if is_building:
            var progress := HudDepositVocab.build_value(site, builders)
            if progress != "":
                figure = progress
            row[ROW_ROUTE_BUILDING_KEY] = true
        if refusals.is_empty():
            row[ROW_STATE_KEY] = STATE_OPEN
            row[ROW_SELECTABLE_KEY] = true
            row[ROW_FACE_KEY] = figure
            var asides := _build_price_asides(_deposit_pile(entry), store, "", true, _raw_material_store(band))
            if is_building and builders <= SourceForecast.BUILD_CREW_NONE:
                asides.append({
                    RUNG_ASIDE_TEXT_KEY: HudRouteVocab.ROAD_LADDER_NO_BUILDERS_ASIDE,
                    RUNG_ASIDE_WARN_KEY: true,
                })
            row[ROW_BUILD_ASIDES_KEY] = asides
            rows.append(row)
            continue
        row[ROW_STATE_KEY] = STATE_LOCKED
        _lock_row(row, _record_lock(RungGates.tile_row_refusal_record(refusals),
            String(row[ROW_NAME_KEY])),
            "" if HudDepositVocab.catalog_upkeep(entry) >= SourceForecast.UPKEEP_WORK_MIN else figure)
        # A refused rung states its pile too (a price hidden behind a refusal is one nobody can plan
        # against), with no stall clause: the shelf is weighed against a build that is not happening.
        row[ROW_BUILD_ASIDES_KEY] = _build_price_asides(_deposit_pile(entry),
            NO_MATERIAL_STORE, "", false)
        rows.append(row)
    return rows

## Everything the row stopped saying, as one hover: the price to raise and keep, what it buys, then every
## refusal in the gate layer's order. `deposit_payoff_clause` is the deposit branches' payoff (a recovery
## fraction and a regrowth multiplier); a tile rung buys neither, so it answers `""` and adds no line.
static func _tile_tooltip(entry: Dictionary, refusals: Array, floor_entry: Dictionary) -> String:
    var lines: Array[String] = []
    var upkeep := HudDepositVocab.catalog_upkeep(entry)
    if upkeep >= SourceForecast.UPKEEP_WORK_MIN:
        lines.append(HudDepositVocab.DEPOSIT_LADDER_TIP_PRICE_FORMAT % [
            DetailFormat.format_work_units(HudDepositVocab.catalog_work_cost(entry)),
            DetailFormat.format_trimmed(upkeep, HudDepositVocab.DEPOSIT_LADDER_RATE_DECIMALS)])
    var payoff := HudDepositVocab.deposit_payoff_clause(entry, floor_entry)
    if payoff != "":
        lines.append(payoff)
    lines.append_array(RungGates.deposit_tooltip_refusals(refusals))
    return HudTileVocab.TILE_LADDER_TIP_SEPARATOR.join(lines)

## The rung being raised, for a caller that follows it instead of re-declaring it.
static func tile_building_verb(rows: Array[Dictionary]) -> String:
    return route_building_verb(rows)
