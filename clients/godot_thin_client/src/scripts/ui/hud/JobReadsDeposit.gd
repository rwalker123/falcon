class_name JobReadsDeposit
extends JobSide

## What a wood or stone job reads: its facts, yield, floor hovers and crew-take forecast.

## The tile-card key the working rows travel under, stamped by `MapView.tile_info_at` off
## `deposit_tile_lookup`. Spelled once here because a typo is a silently absent action.
const TILE_DEPOSITS_KEY := "deposits"

## `12,7:stone` — ONE working's compose subject key. **The material is half of it**, for the reason
## every join in this arc carries both halves: a tile-only key would let a hex's Wood sheet and its
## Stone sheet overwrite each other's composition.
const DEPOSIT_SUBJECT_KEY_FORMAT := "%d,%d:%s"

## **A DEPOSIT JOB'S CREW CURVE VIEW** (`ForecastQuery.KIND_DEPOSIT_CREW_TAKE`, issue #663) — the
## seam's answer at the floor the sheet is composing at, whether that is the committed floor (set by
## the build) or a floor a live drag is on (set by `_drag_deposit_crew_take`). Every gear-bearing
## figure on the sheet is read out of it, so a drag's refill and a rebuild read one member.
var _deposit_live_crew_view: Dictionary = {}

var _reads: JobReads = null

func link(reads_side: JobReads) -> void:
    _reads = reads_side


func deposit_row_reading(band: Dictionary, tile: Vector2i, material: String) -> Dictionary:
    return _reads.row_reading(band, _band_labor.pending_key(
        HudConst.LABOR_KIND_EXTRACT, tile.x, tile.y, "", material))

## **THE DEPOSIT CREW CURVE, COMPOSED AND ASKED** (`ForecastQuery.KIND_DEPOSIT_CREW_TAKE`, issue
## #663) — `crew_take_view`'s twin for a working, keyed the same way: the SUBJECT is band + working
## (`x,y:material`, since one hex holds two), the key adds the kit, the floor, the band's gear and the
## POOL rather than the composed crew, so a stepper tick re-reads rows the seam already holds.
##
## **`view_exact`, for the hunt curve's reason** — the kit and the floor are the terms of this key and
## neither is a stepper tick, so the previous kit's or floor's rows must never stand in for this one's.
## A crew of 0 in the pool asks nothing; the sheet then has no curve and states no take.
func _deposit_crew_take_view(band: Dictionary, deposit: Dictionary, kit_id: String, floor: float,
        max_workers: int) -> Dictionary:
    if _forecast_query == null:
        return {"state": ForecastQuery.STATE_PENDING, "answer": {}, "error": ""}
    var ask := _deposit_crew_take_ask(band, deposit, kit_id, floor, max_workers)
    # **A BAND WITH NO HANDS TO SPEND ASKS NOTHING, AND IS NOT WAITING ON ANYTHING.** Nobody can be
    # put on the stepper, and a crew of nobody cuts nothing — a fact, not a forecast — so the view is
    # an answered, EMPTY curve: no row, no take, no gear line. `PENDING` here would read *costing…*
    # forever over a question that is never put.
    if not bool(ask["askable"]):
        return {"state": ForecastQuery.STATE_READY, "answer": {}, "error": ""}
    _forecast_query.ask(ForecastQuery.KIND_DEPOSIT_CREW_TAKE, String(ask["subject"]),
        String(ask["key"]), ask["params"])
    return _forecast_query.view_exact(String(ask["subject"]), String(ask["key"]))

## **THE SAME QUESTION WHILE THE FLOOR IS MOVING** — `_drag_crew_take`'s twin, on the SAME rate limit
## and the same two members (only one compose sheet is ever open, so the two drags cannot interleave).
## Writes `_deposit_live_crew_view`, which the live refill reads.
func _drag_deposit_crew_take(band: Dictionary, deposit: Dictionary, kit_id: String, floor: float,
        max_workers: int) -> void:
    if _forecast_query == null:
        return
    var ask := _deposit_crew_take_ask(band, deposit, kit_id, floor, max_workers)
    if not bool(ask["askable"]):
        _deposit_live_crew_view = {"state": ForecastQuery.STATE_READY, "answer": {}, "error": ""}
        return
    var key := String(ask["key"])
    var now := Time.get_ticks_msec()
    if key != _reads.crew_take_drag_asked_key \
            and now - _reads.crew_take_drag_asked_at_msec \
                >= HudComposeVocab.HUNT_CREW_TAKE_DRAG_ASK_INTERVAL_MSEC:
        _reads.crew_take_drag_asked_key = key
        _reads.crew_take_drag_asked_at_msec = now
        _forecast_query.ask(ForecastQuery.KIND_DEPOSIT_CREW_TAKE, String(ask["subject"]), key,
            ask["params"])
    _deposit_live_crew_view = _forecast_query.view_exact(String(ask["subject"]), key)

## The ONE composition of the deposit curve question — subject, key and payload — so the build path
## and the drag path cannot spell it two ways (a different key on one path would wait forever on an
## answer the other had already received). The crew term goes through `crew_take_workers`, the same
## clamp the hunt curve takes: the sim refuses above it (`invalid_crew`) rather than clamping.
func _deposit_crew_take_ask(band: Dictionary, deposit: Dictionary, kit_id: String, floor: float,
        max_workers: int) -> Dictionary:
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    var workers := _reads.crew_take_workers(max_workers)
    var tile := HudDepositVocab.tile_of(deposit)
    var material := HudDepositVocab.material_of(deposit)
    var subject := ForecastQuery.subject_of(ForecastQuery.KIND_DEPOSIT_CREW_TAKE, band_id,
        deposit_source_key(deposit))
    return {
        "subject": subject,
        "key": ForecastQuery.key_of(subject, kit_id, workers, floor, band, _band_labor.kits()),
        "askable": workers > 0 and band_id != HudConst.NO_BAND_ID and tile.x >= 0
            and material != HudDepositVocab.MATERIAL_NONE,
        "params": {
            "faction_id": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
            "band_id": band_id,
            "x": tile.x,
            "y": tile.y,
            "material": material,
            "kit_id": kit_id,
            "floor": floor,
            "max_workers": workers,
        },
    }

## Does a working's row open its job?
func deposit_door_open(working: Dictionary) -> bool:
    return _deposit_compose_available(working)

## The deposit subject key (`x,y:material`) a door meta carries.
func deposit_subject_key(working: Dictionary) -> String:
    return deposit_source_key(working)

## …and the working's (the Wood / Stone row's crew mark and hover). `{}` where nobody cuts it.
func deposit_standing_facts(working: Dictionary) -> Dictionary:
    var tile := HudDepositVocab.tile_of(working)
    var standing := _reads.standing_assignment_extract(tile.x, tile.y, HudDepositVocab.material_of(working))
    if standing.is_empty():
        return {}
    var crew_label := HudDepositVocab.crew_noun(HudDepositVocab.branch_of(working))
    var facts := _reads.door_facts_of(_reads.standing_summary_model(standing, HudConst.LABOR_KIND_EXTRACT,
        crew_label.to_lower(), working))
    # A deposit's `⚠` is the deposit predicate's: the dig must be able to reach below the peak.
    facts["warn"] = bool(facts["warn"]) and HudDepositVocab.overdraws(working,
        float(standing.get("floor", HudDepositVocab.ROW_FLOOR_UNSTATED)))
    return facts

static func deposit_source_key(deposit: Dictionary) -> String:
    var tile := HudDepositVocab.tile_of(deposit)
    return DEPOSIT_SUBJECT_KEY_FORMAT % [tile.x, tile.y, HudDepositVocab.material_of(deposit)]

## The deposit rows on this hex, as typed dicts. **`[]` MEANS THIS GROUND HOLDS NOTHING** (or the
## faction has never seen it): the section publishes a row for every discovered tile that holds a
## deposit and merges the live working in where a band has opened one, so untouched ground is a row
## like any other — `HudDepositVocab.is_unopened` is what tells the two apart, never the absence.
func tile_workings(tile_info: Dictionary) -> Array[Dictionary]:
    var workings: Array[Dictionary] = []
    for entry in Array(tile_info.get(TILE_DEPOSITS_KEY, [])):
        if entry is Dictionary:
            workings.append(entry as Dictionary)
    return workings

## …filtered to ONE branch, which is what makes the two containers two containers.
func tile_workings_of_branch(tile_info: Dictionary, branch: String) -> Array[Dictionary]:
    var rows: Array[Dictionary] = []
    for working in tile_workings(tile_info):
        if HudDepositVocab.branch_of(working) == branch:
            rows.append(working)
    return rows

## The LIVE row for a working the drawer is showing, re-resolved through the selection's own tile so
## a press acts on this turn's figures — `live_tile_info`'s rule, one subject in.
func _live_deposit(subject_key: String, fallback: Dictionary) -> Dictionary:
    for working in tile_workings(_selection.tile_info()):
        if deposit_source_key(working) == subject_key:
            return working
    return fallback

## Can a sheet be composed on this working at all? — a real row, a branch this client has a crew noun
## for, and a band to spend. **A branch with no noun renders NO action** rather than an unnamed one.
func _deposit_compose_available(deposit: Dictionary) -> bool:
    if deposit.is_empty():
        return false
    if HudDepositVocab.tile_of(deposit).x < 0 or HudDepositVocab.material_of(deposit) == "":
        return false
    return HudDepositVocab.crew_noun(HudDepositVocab.branch_of(deposit)) != ""

## **EVERYTHING ONE WORKING'S JOB SHOWS** — the data the panel and the big view draw, composed off the one
## `ComposeState` (seeding it on a new source or a new band). `{}` where the working cannot be worked.
## `dragging` reads the curve on the drag's rate limit instead of asking it at once.
func deposit_facts(subject_key: String, dragging: bool = false) -> Dictionary:
    var deposit := _live_deposit(subject_key, {})
    if deposit.is_empty() or not _deposit_compose_available(deposit):
        return {}
    var tile := HudDepositVocab.tile_of(deposit)
    var material := HudDepositVocab.material_of(deposit)
    var branch := HudDepositVocab.branch_of(deposit)
    # The band the job DEFAULTS to: whoever already cuts this working, else the shared ladder's
    # answer. `band_working_source`'s own contract, asked through the `(tile, material)` pair.
    var resolved := _reads.band_working_source(func(candidate: Dictionary) -> bool:
        return _band_labor.has_extract_row(candidate, tile.x, tile.y, material))
    var source_changed := _compose.deposit_key() != subject_key
    if source_changed:
        _compose.begin_deposit_source(subject_key,
            int(resolved.get("entity", ComposeState.NO_BAND_ENTITY)))
        # **THE COMPOSED KIT IS DROPPED ON A SOURCE CHANGE** (issue #663) — every read writes the
        # RESOLVED id back, so one working's kit would outrank the next one's own `default_kit_id`.
        _compose.set_deposit_kit_id(KitRoster.NO_KIT_ID)
    var band := _band_labor.player_band_by_entity(_compose.deposit_band())
    if band.is_empty():
        band = resolved
        _compose.set_deposit_band(int(band.get("entity", ComposeState.NO_BAND_ENTITY)))
    # **THE ACTOR BAND CHANGING RE-SEEDS THE CREW, exactly as the SOURCE changing does**: a composition
    # is a statement about ONE band's standing row.
    var band_entity := int(band.get("entity", ComposeState.NO_BAND_ENTITY))
    var fresh := source_changed or _compose.deposit_seeded_band() != band_entity
    var reading := deposit_row_reading(band, tile, material)
    var moved := _compose.follow_row(ComposeState.GROUP_DEPOSIT, reading, band,
        _band_labor.has_extract_row(band, tile.x, tile.y, material), fresh, dragging)
    if fresh:
        # ⛔ **THE FLOOR SEEDS FROM THE ASSIGNMENT, NEVER FROM `DepositState.floor`**: that wire field is
        # the deepest floor ANY band named, and reads `0` (strip it bare) on ground nobody has opened.
        _compose.seed_deposit(reading[ComposeState.ROW_MAX], reading[ComposeState.ROW_FLOOR])
    _compose.adopt_row(ComposeState.GROUP_DEPOSIT, reading, moved)
    var current := _band_labor.effective_extract_workers(band, tile.x, tile.y, material)
    var working_row := _band_labor.extract_assignment_of(band, tile.x, tile.y, material)
    var is_working := _band_labor.has_extract_row(band, tile.x, tile.y, material)
    var crew_pool := _band_labor.source_crew_pool_extract(band, tile.x, tile.y, material)
    # ⛔ **THE PICKER OFFERS THIS WORKING'S `offered_kit_ids` AND `none`, AND NOTHING ELSE** (#663).
    var kits := KitRoster.extract_kits_for_working(_band_labor.kits(), deposit)
    var default_kit := _band_labor.default_kit_id(KitRoster.JOB_EXTRACT)
    var kit_id := KitRoster.resolve_selection(kits, KitRoster.JOB_EXTRACT, default_kit,
        _compose.deposit_kit_id(), deposit)
    _compose.set_deposit_kit_id(kit_id)
    var ladder := HudDepositVocab.deposit_ladder(
        _topbar.deposit_rungs() if _topbar != null else [])
    var next_entry := HudDepositVocab.ladder_next_entry(ladder, deposit)
    # ⛔ **THE DIAL IS OFFERED ONLY WHERE THE GROUND GROWS BACK**, and the floor the COMMAND carries is
    # `FLOOR_UNNAMED` where none was offered (#650), so `handle_assign_labor` sees no floor named.
    var offers_floor := HudDepositVocab.renews(deposit)
    var floor_value := _compose.deposit_floor() if offers_floor \
        else SourceForecast.DEFAULT_HARVEST_FLOOR
    var named_floor := _compose.deposit_floor() if offers_floor else SourceForecast.FLOOR_UNNAMED
    var ask_floor := _compose.deposit_floor() if offers_floor else SourceForecast.FLOOR_MIN
    # A never-renewing dig is worked by exactly its Max in heads, so the Max is raised to the dig floor
    # BEFORE the ask — the sim refuses a dig without a count.
    _compose.clamp_deposit_max(maxi(int(band.get("working_age", 0)), 0))
    if not offers_floor:
        _compose.raise_deposit_max_to(HudDepositVocab.DIG_CREW_MIN)
    var preview_view: Dictionary = {}
    if not is_working:
        preview_view = _reads.staffing_preview_view(band, {
            "source_kind": ForecastQuery.WORK_PARTY_SOURCE_EXTRACT, "x": tile.x, "y": tile.y,
            "material": material}, "extract:" + subject_key, kit_id, ask_floor,
            _compose.deposit_priority(), _compose.deposit_max())
    var curve_pool := _reads.preview_curve_pool(crew_pool, is_working, preview_view)
    if dragging:
        _drag_deposit_crew_take(band, deposit, kit_id, ask_floor, curve_pool)
    else:
        _deposit_live_crew_view = _deposit_crew_take_view(band, deposit, kit_id, ask_floor, curve_pool)
    var curve_view := _deposit_live_crew_view
    var curve_ready := String(curve_view.get("state", ForecastQuery.STATE_PENDING)) \
        == ForecastQuery.STATE_READY
    var curve_reply: Dictionary = curve_view.get("answer", {})
    # ⛔ **THE CAP IS THE SMALLER OF THE BAND'S HANDS AND THE CURVE'S PLATEAU** (#663).
    var cap := crew_pool
    var useful := HudDepositVocab.CUTTERS_UNCAPPED
    if curve_ready:
        useful = HudDepositVocab.curve_useful_cutters(curve_reply)
    var capped_by_seam := useful != HudDepositVocab.CUTTERS_UNCAPPED and useful < cap
    if capped_by_seam:
        cap = maxi(useful, 0)
    var crew_label := HudDepositVocab.crew_noun(branch)
    var staffed_crew := _reads.previewed_crew(is_working, preview_view,
        _reads.staffed_crew_of(is_working, current, cap, _compose.deposit_max()))
    var chart_model := _deposit_chart_model(deposit, ladder, floor_value, staffed_crew) \
        if offers_floor else {}
    _reads.last_chart_model = chart_model
    var party_view := {}
    if _reads.is_past_apron(band, tile.x, tile.y):
        party_view = _reads.work_party_view(band, ForecastQuery.WORK_PARTY_SOURCE_EXTRACT, "",
            tile.x, tile.y, [], kit_id, staffed_crew,
            named_floor if offers_floor else SourceForecast.FLOOR_MIN, material)
    var order := HudOrdersVocab.order_of(band, material)
    var chief_owned := _orders != null and not order.is_empty() and HudOrdersVocab.is_chief_owned(order)
    return {
        "deposit": deposit, "tile": tile, "material": material, "branch": branch,
        "crew_label": crew_label, "subject_key": subject_key, "band": band,
        "is_working": is_working, "working_row": working_row, "crew_pool": crew_pool,
        "kits": kits, "default_kit": default_kit, "kit_id": kit_id, "ladder": ladder,
        "next_entry": next_entry, "offers_floor": offers_floor, "floor": floor_value,
        "preview_view": preview_view, "curve_view": curve_view, "curve_ready": curve_ready,
        "curve_reply": curve_reply, "staffed_crew": staffed_crew,
        "cap_note": HudDepositVocab.CUTTERS_CAP_NOTE_FORMAT % [cap,
            crew_label.to_lower().trim_suffix(HudComposeVocab.STAFFING_PREVIEW_PLURAL_SUFFIX) \
                if cap == HudComposeVocab.STAFFING_PREVIEW_ONE else crew_label.to_lower()] \
            if capped_by_seam else "",
        "chart": chart_model, "party_view": party_view,
        "max": _compose.deposit_max(), "priority": _compose.deposit_priority(),
        "has_orders": _orders != null and not order.is_empty(), "chief_owned": chief_owned,
        "row_is_chiefs": chief_owned and HudOrdersVocab.row_is_chiefs(working_row),
        "has_row": not working_row.is_empty(),
    }

## Each preset's take, for its hover.
func deposit_floor_hovers(facts: Dictionary) -> Dictionary:
    var out := {}
    var takes := _deposit_floor_takes(facts["deposit"])
    for preset in takes:
        out[preset] = String((takes[preset] as Dictionary).get("full", ""))
    return out

## **THE WORKING'S CHART MODEL — the SHARED instrument, composed ONCE per render and once per drag.**
##
## ⛔ **THE FLOOR IT IS COMPOSED AT IS `HudDepositVocab.composed_floor`, and that is the whole of the
## `max` rule.** The rung's own floor and the crew's are the same kind of quantity — an amount left
## standing — so the crew stops at whichever is greater, and the composition happens HERE, once,
## before anything is projected. Everything downstream reads the model's own `floor`
## (`live_floor`), so no second call site can compose the pair differently: added, they would
## double-count on every rung and draw a gathering crew stopping 85% of a seam short.
##
## ⛔ **THE TEACHING LINE IS THE ONE READING TAKEN AT THE PLAYER'S FLOOR RATHER THAN THE COMPOSED
## ONE**, because that is the floor the SIM prices the lesson at (`systems::labor`'s `Extract` arm
## passes the ROW's own floor to `intensification::learn_multiplier`, while the rung's floor reaches
## only the workability predicate through `reachable_before`). A line composed at the max would
## promise a gathering crew ×1.70 for a dial they set to zero.
func _deposit_chart_model(deposit: Dictionary, ladder: Array[Dictionary], floor: float,
        crew: int) -> Dictionary:
    var labels: Dictionary = _topbar.knowledge_labels() if _topbar != null else {}
    var lesson_known := HudDepositVocab.standing_lesson_known(deposit, ladder, _reads.player_knowledge())
    var model := SourceForecast.floor_chart_model(HudDepositVocab.forecast_source(deposit),
        SourceForecast.SOURCE_KIND_DEPOSIT, HudComposeVocab.BARE_FORECAST_PREFIX,
        HudDepositVocab.composed_floor(deposit, floor), crew, lesson_known)
    if not bool(model.get("known", false)):
        return model
    model["teaching_note"] = SourceForecast.teaching_note(
        HudDepositVocab.standing_lesson(deposit, ladder, labels),
        SourceForecast.clamp_floor(floor),
        SourceForecast.crew_is_taking_next_turn(crew,
            HudDepositVocab.room_next_turn(deposit, floor)), lesson_known)
    # ⛔ **EVERY CREW-DRAW READING IS THE CURVE'S** (issue #663) — the walk, both pills and the verdict
    # are recomposed off `_deposit_live_crew_view`, which is the committed floor's answer on a build
    # and the dragged floor's (or PENDING) on a drag. With no curve they are WITHHELD, never drawn at
    # the bare `perWorkerBiomass × crew` this model was composed at.
    return HudDepositVocab.curve_chart_model(model, deposit, crew, _deposit_live_crew_view)

## **PER-PRESET TAKES FOR THE PICKER'S HOVERS** — what the seam offers above each preset's floor, in
## the working's own material. The forage picker's metric shape (`extractive_take_pair`), asked of a
## working: the metric is the ROOM that floor frees, which is takeable once, exactly as it is there.
func _deposit_floor_takes(deposit: Dictionary) -> Dictionary:
    var takes := {}
    var material := HudDepositVocab.material_of(deposit)
    if material == HudDepositVocab.MATERIAL_NONE:
        return takes
    for preset_variant in SourceForecast.FLOOR_PRESETS:
        var preset := String(preset_variant)
        takes[preset] = SourceForecast.extractive_take_pair(0.0, 0.0,
            SourceForecast.YIELD_ACCOUNT_NONE, [{
                SourceForecast.MATERIAL_PAYOFF_ID_KEY: material,
                SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY: HudDepositVocab.room_next_turn(
                    deposit, SourceForecast.floor_for_preset(preset)),
            }])
    return takes

func deposit_bands(tile: Vector2i) -> Array:
    var rows: Array = []
    for band_variant in _band_labor.current_player_bands():
        var band: Dictionary = band_variant
        rows.append({"entity": int(band.get("entity", ComposeState.NO_BAND_ENTITY)),
            "name": HudFormat.band_name(band), "idle": _band_labor.effective_idle(band),
            "distance": _reads.apron_distance(band, tile.x, tile.y)})
    return rows

## The take this crew brings next turn, as `_deposit_yield_model` rows (`model`, at the working) and with
## the caravan's home rate put on the headline (`home`).
func deposit_yield(facts: Dictionary) -> Dictionary:
    var chart: Dictionary = facts["chart"]
    var known := bool(chart.get("known", false))
    var material: String = facts["material"]
    var model := _deposit_yield_model(facts["deposit"],
        _reads.live_floor(chart) if known else SourceForecast.FLOOR_MIN, facts["staffed_crew"],
        _reads.live_reaches(chart) if known else false, facts["curve_view"])
    return {"model": model, "home": _reads.with_home_rate(model, facts["party_view"], material)}

## **WHAT THIS CREW CARRIES HOME NEXT TURN, AND WHAT IT SETTLES AT** — the deposit's answer in the
## shared `YIELD_MODEL_*` shape, so the readout's first register is filled by `_fill_yields_host`
## exactly as both food webs fill it.
##
## **THE HEADLINE IS THE ROOM NEXT TURN, not the room standing now** — the sim regrows a whole stage
## before it takes, so a seam held at its floor pays its regrowth while the standing room is empty.
## `HudDepositVocab.room_next_turn` is that projection's first turn, and on a finite working it is
## `reachable` by arithmetic.
##
## The `after` reading is what the floor makes possible, attached only where the walk reaches it.
func _deposit_yield_model(deposit: Dictionary, floor: float, crew: int,
        reaches: bool, view: Dictionary) -> Dictionary:
    var material := HudDepositVocab.material_of(deposit)
    # Next turn is the crew curve's `take` at this crew and nothing else. No answer, no take: the job says
    # it is waiting or why it was refused.
    var state := String(view.get("state", ForecastQuery.STATE_PENDING))
    if state == ForecastQuery.STATE_PENDING:
        return {JobReads.YIELD_MODEL_ROWS: [], JobReads.YIELD_MODEL_NOTES: [HudDepositVocab.DEPOSIT_TAKE_PENDING]}
    if state == ForecastQuery.STATE_FAILED:
        return {JobReads.YIELD_MODEL_ROWS: [], JobReads.YIELD_MODEL_NOTES: [
            HudDepositVocab.take_failed_text(String(view.get("error", "")))]}
    var reply: Dictionary = view.get("answer", {})
    var take := HudDepositVocab.curve_take_at(reply, crew)
    var after := {}
    if reaches:
        # The steady take: what the ground puts back in one turn AT the floor, which is the curve read
        # at the floor's own stock fraction — the same interpolation the projection walks on — capped
        # by what the crew can lift, which is the curve row's take (see
        # `HudDepositVocab.curve_chart_model` for why a room-capped row is still a safe lift).
        after[material] = minf(take, SourceForecast.regrowth_at(
            HudDepositVocab.regrowth_samples_of(deposit),
            HudDepositVocab.composed_floor(deposit, floor)))
    var rows := SourceForecast.yield_rows(0.0, 0.0, SourceForecast.YIELD_ACCOUNT_NONE, after, [{
        SourceForecast.MATERIAL_PAYOFF_ID_KEY: material,
        SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY: take,
    }])
    return {
        JobReads.YIELD_MODEL_ROWS: rows,
        JobReads.YIELD_MODEL_TEXT: "",
        # ⛔ **THE `renewable` NOTE IS THE `regrowth_rate > 0` FORK, HERE AS EVERYWHERE ELSE IN THIS
        # ARC.** A quarry renews nothing, so it states neither this note nor the overdraw flag beside
        # it — the runway under the dashed rule is what a finite seam warns with instead.
        JobReads.YIELD_MODEL_RENEWS: HudDepositVocab.renews(deposit),
        # ⛔ **THE OVER-CUT FLAG IS `actual > sustainable` AND ON THIS BRANCH THAT IS CORRECT** — a
        # deposit take is a RATE with no whole-body lump in it, and there is no `overdraws` flag on
        # the row to read instead. The take is the ASSIGNMENT's, so a crew committed this turn is
        # judged on what it will cut rather than on the zero the working still publishes.
        # …**AND ONLY WHERE THE DIG CAN REACH BELOW THE STOCK WHERE REGROWTH PEAKS**
        # (`HudDepositVocab.can_reach_below_peak`, at the dial this sheet is composing).
        JobReads.YIELD_MODEL_OVERDRAW: HudDepositVocab.renews(deposit)
            and HudDepositVocab.stated_take(deposit,
                _reads.standing_assignment_extract(HudDepositVocab.tile_of(deposit).x,
                    HudDepositVocab.tile_of(deposit).y, material))
                > HudDepositVocab.sustainable_take_of(deposit)
            and HudDepositVocab.can_reach_below_peak(deposit, floor),
    }
