class_name JobReadsForage
extends JobSide

## What a plant patch's job reads: its facts, yield, floor hovers and crew-take forecast.

const PATCH_SUBJECT := JobReads.JobVocab.PATCH_SUBJECT

## ---- THE SELECTIVE GATHER — which plants this crew carries home ---------------------------------
##
## A `Forage` assignment names the species it carries; naming none takes the whole basket, exactly as
## before. Two keys travel together because they answer one question in two halves — *is this crew
## narrowed*, and *can the wire price that narrowing*.
const TAKE_SELECTION_NARROWED := "narrowed"
const TAKE_SELECTION_QUOTED := "quoted"

## The composed rates themselves (`SourceForecast.selection_rates`' answer), carried on the state so
## the source is narrowed from the SAME composition the quoted/unquoted verdict was taken from.
const TAKE_SELECTION_RATES := "rates"

var _forage_priced_crew: int = KitRoster.KIT_CREW_UNCOMPOSED

## **THE PATCH SHEET'S CREW CURVE VIEW** (`ForecastQuery.KIND_FORAGE_CREW_TAKE`) — asked on a KEPT patch
## only, at the floor the sheet composes at (the build) or a floor a live drag is on. A kept patch's
## take, its cap and its keeping hands are read out of it; an UNKEPT patch leaves it empty and keeps the
## closed form, there being no keeping to take out of the crew.
var _forage_live_crew_view: Dictionary = {}

var _reads: JobReads = null

func link(reads_side: JobReads) -> void:
    _reads = reads_side


## The plant twin. A patch publishes no retreat, so only the carry half of the substitution bites.
func forage_priced_patch(tile_info: Dictionary, band: Dictionary) -> Dictionary:
    return _reads.kit_priced_source(tile_info, HudComposeVocab.FORAGE_FORECAST_PREFIX, band,
        KitRoster.JOB_FORAGE, _compose.forage_kit_id(), _forage_priced_crew)

## …and the plant one.
func forage_forecast(tile_info: Dictionary, band: Dictionary, floor: float) -> Dictionary:
    return SourceForecast.forecast_inputs(forage_priced_patch(tile_info, band),
        SourceForecast.SOURCE_KIND_FORAGE, HudComposeVocab.FORAGE_FORECAST_PREFIX, floor)

## **`tile_info` IS THE SOURCE THIS TAKE IS COMPOSED FROM, AND FOR A NARROWED CREW THE CALLER HAS
## ALREADY NARROWED IT** (`SourceForecast.narrowed_source`). That is the whole shape of the selective
## gather on this sheet: the stand, the rates and the crew throughput are substituted ONCE, upstream,
## so the take, the `now → after` walk, the worker cap, the crew targets and the chart all answer for
## the selection through the identical arithmetic — and ticking a chip moves the forecast exactly as
## stepping the crew does, which is the asymmetry this feature exists to remove.
##
## `take` is `{narrowed, quoted, materials}` — see `selective_take_state`. It reaches this model for
## the two things the narrowed SOURCE cannot say for itself: that an unquotable narrowing must print
## no number at all, and which asides are owed.
func forage_yield_model(band: Dictionary, tile_info: Dictionary, floor: float,
        workers: int, improvement: String = SourceForecast.IMPROVEMENT_NONE,
        reaches: bool = false, take: Dictionary = {}) -> Dictionary:
    var narrowed := bool(take.get(TAKE_SELECTION_NARROWED, false))
    var notes := _take_notes(take)
    if narrowed and not bool(take.get(TAKE_SELECTION_QUOTED, false)):
        # The wire priced no per-species rate for something the player ticked, so there is no number
        # this client has the right to print — and the whole basket's take under a narrowed heading is
        # the quote-vs-payout defect wearing a heading.
        return _wordless_take_model(notes)
    # The warning is the sim's answer, read off the standing row (`source_overdraws`).
    var overdraws := _reads.source_overdraws(SourceForecast.LABOR_KIND_FORAGE,
        int(tile_info.get("x", -1)), int(tile_info.get("y", -1)), "")
    var forecast := forage_forecast(tile_info, band, floor)
    if not bool(forecast["known"]):
        return _wordless_take_model(notes)
    var output := float(band.get("output_multiplier", SourceForecast.OUTPUT_FULL))
    # ⛔ **A KEPT PATCH'S TAKE IS THE SIM'S** (`ForecastQuery.KIND_FORAGE_CREW_TAKE`). The keeping comes
    # out of the crew first and only the sim knows how many hands that is at each crew, so the take
    # is the curve's row and the other accounts are priced on the hands the row says gather. While the
    # reply is in flight the sheet states no take at all — there is no fallback arithmetic here.
    if _forage_is_kept(tile_info):
        return _kept_forage_yield_model(band, tile_info, floor, workers, improvement, reaches, notes,
            forecast, overdraws, output)
    # The headline is what lands next turn; the presets and the worker cap keep the standing room.
    var actual := SourceForecast.expected_next_turn_yield(forecast, workers, band)
    # Fodder names no whole-animal quantum anywhere — no animal pays it — which is why these calls
    # leave the engagement arm's key defaulted and the arm drops out.
    var actual_fodder := SourceForecast.expected_yield_account(
        forecast, workers, band, "per_worker_fodder", "next_ceiling_fodder")
    # **WHAT THE CREW BANKS IN MATERIALS, AT THIS FLOOR** — `min(workers × per_worker, ceiling(floor))`
    # per material, the SAME clamp the food and fodder accounts take and the same one a hunt
    # already applies. **This is the argument the plant web never got**: a tile 32% cotton and 26%
    # tobacco composed a sheet reading `0.24 → 0.18 FOOD · — FODDER` and never mentioned the fibre and
    # tobacco the gather actually banks, because this model passed FOUR arguments to `yield_rows`
    # where its hunt twin passed five.
    #
    # `expected_materials` reads the forecast's own two vectors, both of which the patch publishes
    # under the same prefixed keys the herd does — which is why one composition serves both webs and
    # this is a call rather than a second derivation.
    # …and the MATERIALS through the SAME forward room, so every account on the row describes one
    # turn: a forward food figure beside a standing material one is two turns stated on one line.
    var materials := SourceForecast.scaled_material_rows(
        SourceForecast.expected_materials(float(workers), forecast,
            SourceForecast.MATERIAL_CEILING_NEXT_TURN_KEY), output)
    var zero_account := String(forecast["zero_account"])
    # THE STEADY-STATE TAKE, one `min` against a different ceiling — the SAME `expected_yield_account`,
    # reached by key, so the burst and the hold rate cannot be computed two ways. Composed only when
    # this sheet states the floor walk at all: a crew that settles short never enters the holding state
    # (promising it a rate it never attains is the failure this whole reading exists to fix), and a
    # sheet composing a BUILD suppresses the walk outright — see `walks_to_the_floor`.
    var after := {}
    if _reads.walks_to_the_floor(reaches, improvement):
        after = {
            SourceForecast.YIELD_ACCOUNT_FOOD: SourceForecast.expected_yield_account(
                forecast, workers, band, "per_worker", "hold_ceiling",
                SourceForecast.FORECAST_FOOD_PER_ANIMAL_KEY),
            SourceForecast.YIELD_ACCOUNT_FODDER: SourceForecast.expected_yield_account(
                forecast, workers, band, "per_worker_fodder", "hold_ceiling_fodder"),
        }
    return _forage_model_rows(tile_info, actual, actual_fodder, zero_account, after, materials,
        overdraws, notes)

## **THE FORAGE READOUT'S SHARED TAIL** — the rows, the wild-fodder lock and the model — for the closed
## form and the kept patch's curve alike, so the lock and the joined sentence cannot differ by path.
func _forage_model_rows(tile_info: Dictionary, actual: float, actual_fodder: float,
        zero_account: String, after: Dictionary, materials: Array[Dictionary], overdraws: bool,
        notes: Array[String]) -> Dictionary:
    var rows := SourceForecast.yield_rows(actual, actual_fodder, zero_account, after, materials)
    if rows.is_empty():
        # The patch pays into no account: no line rather than a printed zero.
        return _wordless_take_model(notes)
    return {
        JobReads.YIELD_MODEL_ROWS: rows,
        # The joined sentence has no room for the reason, so it must not promise the account at all.
        JobReads.YIELD_MODEL_TEXT: SourceForecast.yield_components(
            actual, actual_fodder, zero_account, materials),
        JobReads.YIELD_MODEL_OVERDRAW: overdraws,
        JobReads.YIELD_MODEL_NOTES: notes,
    }

## Resolve the composed selection against the tile's basket — ONCE per render, above every reading.
##
## A narrowing is priced from the wire's per-species rates (`SourceForecast.selection_rates`); the
## patch's own rates are the basket average.
##
## Materials compose the same way, per material id.
func selective_take_state(basket: Array[Dictionary],
        selection: PackedStringArray) -> Dictionary:
    if selection.is_empty():
        return {TAKE_SELECTION_NARROWED: false, TAKE_SELECTION_QUOTED: false,
            TAKE_SELECTION_RATES: {}}
    var rates := SourceForecast.selection_rates(basket, selection)
    return {
        TAKE_SELECTION_NARROWED: true,
        TAKE_SELECTION_QUOTED: bool(rates.get(SourceForecast.SELECTION_KNOWN, false)),
        TAKE_SELECTION_RATES: rates,
    }

## **THE PATCH AS THE TICKED PLANTS ALONE** — the ONE substitution the whole narrowed sheet is built
## on. Everything downstream (the forecast, the worker cap, the floor presets, the chart's two crew
## targets, the readout and its `now → after` walk) reads this dict through the code it already read
## the whole patch through, which is what makes a chip tick and a stepper tick move the same numbers
## the same way.
##
## **THE RAW PATCH SURVIVES FOR EVERYTHING THAT IS NOT A TAKE** — the basket itself, the commit crop,
## the improvement control and its deal row — because those are facts about the ground rather than
## about what this crew carries home.
func forage_take_source(tile_info: Dictionary, take: Dictionary) -> Dictionary:
    return SourceForecast.narrowed_source(tile_info, HudComposeVocab.FORAGE_FORECAST_PREFIX,
        take.get(TAKE_SELECTION_RATES, {}) as Dictionary)

## The asides a narrowed take owes — `[]` for the whole basket AND for a fully priced narrowing, which
## is what keeps every other sheet on this controller unchanged.
##
## **ONE OF THE TWO UNQUOTABLE STATES SAYS NOTHING, AND THAT IS THE INTENT.** `selection_rates`
## returns its unquotable dict for two — the wire priced no per-species rate for a plant that IS in
## the basket, and the ticked plants are not in this tile's basket at all. Only the first is a fact
## the player can neither see nor fix, so only it gets a sentence; the second is a state the sim now
## prunes on commit, and where the game knows what happened it should behave correctly rather than
## narrate it. An empty `notes` there renders `_wordless_take_model`'s `{}`, i.e. nothing at all.
##
## ⛔ **THE TWO-STATE DISTINCTION IS STILL WHAT THIS BRANCH READS**, and dropping it would put the
## surviving sentence back on the state it is false about — a crew told the SERVER had not priced
## plants that had simply stopped growing there. `selective_take_state` carries the same dict the
## quoted/unquoted verdict was taken from, so the sentence and the verdict cannot disagree about
## which state this is.
func _take_notes(take: Dictionary) -> Array[String]:
    var notes: Array[String] = []
    if not bool(take.get(TAKE_SELECTION_NARROWED, false)):
        return notes
    if not bool(take.get(TAKE_SELECTION_QUOTED, false)):
        var rates: Dictionary = take.get(TAKE_SELECTION_RATES, {}) as Dictionary
        var reason := String(rates.get(SourceForecast.SELECTION_REASON,
            SourceForecast.SELECTION_REASON_ABSENT))
        if reason == SourceForecast.SELECTION_REASON_UNPRICED:
            notes.append(HudFloraVocab.TAKE_UNQUOTED_NOTE)
    return notes

## **THE CREW A CURVE SAYS REACHES THE FLOOR** - `min(pool, useful)`. While the curve is in flight
## (`NO_CREW_ANSWER`) only the pool bounds it.
func _curve_worker_cap(useful: int, assignable: int) -> int:
    if useful == SourceForecast.NO_CREW_ANSWER:
        return assignable
    return mini(useful, assignable)

## **A KEPT PATCH'S CREW COUNTS NAME THE WHOLE CREW THE STEPPER SETS** — both pills. Each pill's take target
## (`crew_to_clear` / `crew_to_hold`, in gathering hands) converted through the patch curve's own
## `keep_hands` (`SourceForecast.forage_curve_crew_for`), the conversion the cap goes through too, so
## the pills, the cap note and the stepper are one count. While the curve is in flight neither pill
## names a crew. An unkept patch passes through: its take hands ARE its crew.
func _kept_crew_targets(model: Dictionary, kept: bool) -> Dictionary:
    if not kept or not bool(model.get("known", false)):
        return model
    var out := model.duplicate()
    var ready := String(_forage_live_crew_view.get("state", "")) == ForecastQuery.STATE_READY
    var per_crew: Array = (_forage_live_crew_view.get("answer", {}) as Dictionary).get("per_crew", [])
    for key in ["crew_to_clear", "crew_to_hold"]:
        out[key] = SourceForecast.forage_curve_crew_for(per_crew,
            int(model.get(key, SourceForecast.NO_CREW_ANSWER))) \
            if ready else SourceForecast.NO_CREW_ANSWER
    return out

## **THE HANDS OF `workers` THAT GATHER ON A KEPT PATCH** — `workers - keep_hands` off the curve's row,
## which `floor_chart_model` walks the stock with. `WHOLE_CREW_TAKES` on an unkept patch, and while the
## curve is in flight (the chart then walks the whole crew until the answer lands).
func _kept_take_crew(kept: bool, workers: int) -> float:
    if not kept or String(_forage_live_crew_view.get("state", "")) != ForecastQuery.STATE_READY:
        return SourceForecast.WHOLE_CREW_TAKES
    var row := SourceForecast.forage_crew_row((_forage_live_crew_view.get("answer", {})
        as Dictionary).get("per_crew", []), workers)
    if row.is_empty():
        return SourceForecast.WHOLE_CREW_TAKES
    return maxf(float(workers) - float(row.get(SourceForecast.FORAGE_CREW_KEEP_HANDS_KEY, 0.0)), 0.0)

## **THE DEAL OFF THE CREW CURVE** — the row at `crew`, whose `next_rung_*` fields are the whole
## `ONCE SOWN` / `ONCE TENDED` line. `{}` while the curve is pending or refused, and where it has no
## row for this crew, so the deal row is not drawn rather than drawn with a crew-blind number.
func _curve_next_rung_row(view: Dictionary, crew: int) -> Dictionary:
    if String(view.get("state", "")) != ForecastQuery.STATE_READY:
        return {}
    var row := SourceForecast.forage_crew_row((view.get("answer", {}) as Dictionary).get(
        "per_crew", []), crew)
    if row.is_empty() or not row.has(SourceForecast.FORAGE_CREW_NEXT_RUNG_TAKE_KEY):
        return {}
    return row

## Does this patch owe keeping? The gate on reading its take off the crew curve.
func _forage_is_kept(tile_info: Dictionary) -> bool:
    return SourceForecast.has_upkeep(SourceForecast.upkeep_state(tile_info,
        HudComposeVocab.FORAGE_FORECAST_PREFIX))

## **A KEPT PATCH'S READOUT, OFF THE CREW CURVE.** Food is the row's `take`; fodder, materials and the
## hold rate are priced on the gatherers the row names (`workers - keep_hands`), so every account on
## the line describes the same hands. Pending or refused, the readout states the seam's sentence.
func _kept_forage_yield_model(band: Dictionary, tile_info: Dictionary, floor: float, workers: int,
        improvement: String, reaches: bool, notes: Array[String], forecast: Dictionary,
        overdraws: bool, output: float) -> Dictionary:
    var state := String(_forage_live_crew_view.get("state", ForecastQuery.STATE_PENDING))
    if state != ForecastQuery.STATE_READY:
        var waiting: Array[String] = notes.duplicate()
        waiting.append(HudComposeVocab.HUNT_TAKE_PENDING if state == ForecastQuery.STATE_PENDING \
            else HudComposeVocab.FORECAST_FAILED_FORMAT % String(_forage_live_crew_view.get("error", "")))
        return _wordless_take_model(waiting)
    var per_crew: Array = (_forage_live_crew_view.get("answer", {}) as Dictionary).get("per_crew", [])
    var row := SourceForecast.forage_crew_row(per_crew, workers)
    var actual := float(row.get(SourceForecast.FORAGE_CREW_TAKE_KEY, 0.0))
    var gatherers := maxf(float(workers) - float(row.get(SourceForecast.FORAGE_CREW_KEEP_HANDS_KEY,
        0.0)), 0.0)
    var fodder := minf(gatherers * float(forecast.get("per_worker_fodder", 0.0)),
        float(forecast.get("next_ceiling_fodder", 0.0))) * output
    var materials := SourceForecast.scaled_material_rows(SourceForecast.expected_materials(
        gatherers, forecast, SourceForecast.MATERIAL_CEILING_NEXT_TURN_KEY), output)
    var after := {}
    if _reads.walks_to_the_floor(reaches, improvement):
        after = {
            SourceForecast.YIELD_ACCOUNT_FOOD: minf(gatherers * float(forecast.get("per_worker", 0.0)),
                float(forecast.get("hold_ceiling", 0.0))) * output,
            SourceForecast.YIELD_ACCOUNT_FODDER: minf(gatherers * float(forecast.get(
                "per_worker_fodder", 0.0)), float(forecast.get("hold_ceiling_fodder", 0.0))) * output,
        }
    return _forage_model_rows(tile_info, actual, fodder, String(forecast["zero_account"]), after,
        materials, overdraws, notes)

## **THE PATCH CREW CURVE, COMPOSED AND ASKED** — the deposit curve's twin: the SUBJECT is band + tile,
## the key adds the kit, the floor, the take selection, the band's gear and the POOL, so a stepper tick
## re-reads rows the seam already holds. Read exactly, for the deposit curve's reason.
func _forage_crew_take_ask(band: Dictionary, tile_info: Dictionary, take_species: Array,
        kit_id: String, floor: float, max_workers: int, crop: String) -> Dictionary:
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    var workers := _reads.crew_take_workers(max_workers)
    var x := int(tile_info.get("x", -1))
    var y := int(tile_info.get("y", -1))
    var subject := ForecastQuery.subject_of(ForecastQuery.KIND_FORAGE_CREW_TAKE, band_id,
        "%d,%d" % [x, y])
    var key := ForecastQuery.key_of(subject, kit_id, workers, floor, band, _band_labor.kits())
    if not take_species.is_empty():
        key += ":" + ",".join(PackedStringArray(take_species))
    # **THE PICKED CROP IS A TERM OF THE QUESTION** — the rows' `next_rung_*` are priced on it, so a
    # different pick is a different answer and must be asked again.
    key += ":crop=" + crop
    # **THE STAND AND ITS BILL ARE TERMS OF THE QUESTION** — every row is bounded by next turn's room
    # above the floor and starts by taking the keeping out of the crew, so a turn that moves the
    # patch's biomass or its keeping is a new question rather than the previous turn's answer.
    key += ":%f:%f:%f" % [
        float(tile_info.get(HudComposeVocab.FORAGE_FORECAST_PREFIX + "biomass", 0.0)),
        float(tile_info.get(HudComposeVocab.FORAGE_FORECAST_PREFIX + "upkeep_demand", 0.0)),
        SourceForecast.upkeep_hands(tile_info, HudComposeVocab.FORAGE_FORECAST_PREFIX)]
    return {
        "subject": subject, "key": key,
        "askable": workers > 0 and band_id != HudConst.NO_BAND_ID and x >= 0 and y >= 0,
        "params": {
            "faction_id": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
            "band_id": band_id, "x": x, "y": y,
            "take_species": take_species, "kit_id": kit_id, "floor": floor,
            "max_workers": workers, "crop": crop,
        },
    }

func _forage_crew_take_view(band: Dictionary, tile_info: Dictionary, take_species: Array,
        kit_id: String, floor: float, max_workers: int, crop: String) -> Dictionary:
    if _forecast_query == null:
        return {"state": ForecastQuery.STATE_PENDING, "answer": {}, "error": ""}
    var ask := _forage_crew_take_ask(band, tile_info, take_species, kit_id, floor, max_workers,
        crop)
    if not bool(ask["askable"]):
        return {"state": ForecastQuery.STATE_READY, "answer": {}, "error": ""}
    _forecast_query.ask(ForecastQuery.KIND_FORAGE_CREW_TAKE, String(ask["subject"]),
        String(ask["key"]), ask["params"])
    return _forecast_query.view_exact(String(ask["subject"]), String(ask["key"]))

## The same question while the floor is moving — `_drag_deposit_crew_take`'s twin, on the same rate
## limit and members.
func _drag_forage_crew_take(band: Dictionary, tile_info: Dictionary, take_species: Array,
        kit_id: String, floor: float, max_workers: int, crop: String) -> void:
    if _forecast_query == null:
        return
    var ask := _forage_crew_take_ask(band, tile_info, take_species, kit_id, floor, max_workers,
        crop)
    if not bool(ask["askable"]):
        _forage_live_crew_view = {"state": ForecastQuery.STATE_READY, "answer": {}, "error": ""}
        return
    var key := String(ask["key"])
    var now := Time.get_ticks_msec()
    if key != _reads.crew_take_drag_asked_key \
            and now - _reads.crew_take_drag_asked_at_msec \
                >= HudComposeVocab.HUNT_CREW_TAKE_DRAG_ASK_INTERVAL_MSEC:
        _reads.crew_take_drag_asked_key = key
        _reads.crew_take_drag_asked_at_msec = now
        _forecast_query.ask(ForecastQuery.KIND_FORAGE_CREW_TAKE, String(ask["subject"]), key,
            ask["params"])
    _forage_live_crew_view = _forecast_query.view_exact(String(ask["subject"]), key)

## A model with NO numbers in it — the shape every "there is nothing this sheet may state" path
## returns. `{}` when there is not even an aside to print, which is the whole-basket sheet's own
## unknown-source answer and leaves it byte-identical.
func _wordless_take_model(notes: Array[String]) -> Dictionary:
    if notes.is_empty():
        return {}
    return {
        JobReads.YIELD_MODEL_ROWS: ([] as Array[Dictionary]),
        JobReads.YIELD_MODEL_TEXT: "",
        JobReads.YIELD_MODEL_OVERDRAW: false,
        JobReads.YIELD_MODEL_NOTES: notes,
    }

## The take selection as the CHIPS render it, which is what the model toggles against — a `String`
## key per named plant, in the basket's own order.
func take_basket_keys(basket: Array[Dictionary]) -> PackedStringArray:
    var keys := PackedStringArray()
    for entry in basket:
        var species := String(entry.get("species", ""))
        if species != "":
            keys.append(species)
    return keys

## The patch's reading: the shared one, what it is building, its crop and the plants carried home.
func forage_row_reading(band: Dictionary, tile_info: Dictionary) -> Dictionary:
    var x := int(tile_info.get("x", -1))
    var y := int(tile_info.get("y", -1))
    var key := _band_labor.pending_key(SourceForecast.LABOR_KIND_FORAGE, x, y, "")
    var row: Dictionary = _band_labor.effective_worker_map(band).get(key, {})
    var reading := _reads.row_reading(band, key)
    reading[ComposeState.ROW_IMPROVEMENT] = SourceForecast.build_verb(tile_info,
        HudComposeVocab.FORAGE_FORECAST_PREFIX, SourceForecast.SOURCE_KIND_FORAGE,
        _band_labor.row_improvement(row, _band_labor.forage_patch_lookup().get(Vector2i(x, y), {})))
    reading[ComposeState.ROW_SPECIES] = _band_labor.species_for_forage(band, x, y)
    reading[ComposeState.ROW_TAKE] = _band_labor.take_species_for_forage(band, x, y)
    return reading

## Each FLOOR PRESET's per-turn take on this forage patch — the ceiling at that floor, composed by the
## shared `SourceForecast.forecast_inputs` (per turn at output 1.0, exactly as the hunt twin), for the
## FORAGE picker's preset readout. The plant twin of `_hunt_floor_takes`, so both pickers wear the
## same button metric. A patch the wire does not describe is skipped.
##
## Each account comes off the patch's own per-biomass vector and renders only when non-zero; where the
## take is empty the surviving zero is the account the patch pays.
##
## A locked fodder account is quoted in no preset tooltip: the sheet states the lock once.
##
## **The lock is resolved through `_wild_fodder_lock`, the same call the yields row is muted by.** Two
## predicates over one gate is how these two surfaces started disagreeing in the first place.
##
## **Scoped to the FORAGE presets, and to the WILD take.** The hunt picker has no fodder account to
## drop; and neither the crop picker's rows nor the improvement control's payoff faces (`Hay Grass 30%
## · 1.80 hay`, `→ … fodder`) are touched by the lock — they quote what COMMITTING to the crop would
## pay, and a committed patch's hay is credited unconditionally, committing being the bid.
func _forage_floor_takes(tile_info: Dictionary, band: Dictionary) -> Dictionary:
    var takes := {}
    var zero_account := SourceForecast.zero_account_of(
        tile_info, HudComposeVocab.FORAGE_FORECAST_PREFIX)
    for preset_variant in SourceForecast.FLOOR_PRESETS:
        var preset := String(preset_variant)
        var forecast := forage_forecast(tile_info, band, SourceForecast.floor_for_preset(preset))
        if not bool(forecast["known"]):
            continue
        # **THE MATERIAL CEILING COMPOSES AT THIS PRESET'S OWN FLOOR**, by the same
        # `max(0, B − floor·K) × rate` rule the two scalars take — which is the whole reason
        # `material_per_biomass` is a per-biomass RATE rather than a pre-composed ceiling.
        takes[preset] = SourceForecast.extractive_take_pair(
            float(forecast["ceiling"]),
            float(forecast["ceiling_fodder"]), zero_account,
            forecast["material_ceiling"])
    return takes

## The tile "Assign foragers" controls (compose a count, then Assign). Shown only for a
## tile with a food module while a player band exists to staff it — and only on a hex the player can
## actually SEE (a workable patch is live state, redacted from a remembered tile like its occupants;
## MapView already strips `food_module*` there, and this holds the line if anything ever feeds a
## non-redacted dict).
## May this basket entry be committed under `policy`? Species-GLOBAL legality ONLY (`can_cultivate` /
## `can_sow` = "can this plant ever climb this rung"). `share` answers the other question — whether a
## legal crop is a WISE one here — and it must never disable anything.
func _flora_entry_allows(entry: Dictionary, policy: String) -> bool:
    return RungQuotes.entry_can_climb(entry, policy)

## The FODDER (hay) this entry would pay per turn under `policy` — >0 marks a crop whose vector feeds
## animals. `FLORA_CROP_RATIO_NONE` (0) where the vector pays no fodder or the plant cannot climb this
## rung.
##
## **PER RUNG** (#419). It read `sow_fodder_payoff`
## unconditionally — a *Field* payoff — so the Cultivate row stated what a sown field would pay, on a
## rung that pays a drawn-down MSY skim off a merely-weeded basket. The sim ships both rungs' figures.
func flora_entry_fodder_payoff(entry: Dictionary, policy: String) -> float:
    return float(RungQuotes.entry_quote(entry, policy).get(RungQuotes.KEY_FODDER_PAYOFF,
        SourceForecast.FLORA_CROP_RATIO_NONE))

## What this crop pays per turn under `policy`, as `[{material_id, amount}]`, never a total.
##
## **PER RUNG, exactly like the fodder payoff above** — and here the two rungs differ in KIND rather
## than by a factor. A sown Field is 100% its crop (#433), so a grain Field quotes NOTHING; a tended
## patch is a weeded basket whose volunteers are still standing, so a tended grain honestly quotes the
## fibre its neighbours pay. Neither rung's answer may be inferred from the other's.
##
## **EMPTY IS "THIS PLANT PAYS NO MATERIAL", WHICH IS A REAL ANSWER** — the caller renders no clause,
## never a `0.00`, which would read as a cash crop that pays badly.
func flora_entry_material_payoff(entry: Dictionary, policy: String) -> Array:
    return SourceForecast.material_payoff_rows(
        RungQuotes.entry_quote(entry, policy).get(RungQuotes.KEY_MATERIAL_PAYOFF, []))

## Provisions/turn this rung pays once complete, committed to THIS species — the sim's own number, in
## the same units and output-multiplier convention as the forecast `payoff` it replaces. 0 (never
## substituted) on a rung the species cannot climb.
func flora_entry_payoff(entry: Dictionary, policy: String) -> float:
    return float(RungQuotes.entry_quote(entry, policy).get(RungQuotes.KEY_FOOD_PAYOFF, 0.0))

## The "then <X>" terms for a plant rung, with the patch's species-BLIND payoff replaced by the
## SELECTED crop's own. Without this the deal's payoff term quotes one number no matter which crop is
## picked, so the picker appears to change nothing above it — the player commits to Reeds and is shown
## Wild Emmer's payoff. A SUBSTITUTION, not a calculation: the client does no arithmetic on the sim's
## figures. Falls back to the patch quote when nothing is being committed (no selection, or an
## already-committed patch, for which the patch quote IS the right answer — the sim takes
## `tendedYield`/`fieldYield` against the patch's own species).
##
## **A ZERO PAYOFF IS SUBSTITUTED, NOT SKIPPED** (#419). An earlier version bailed out on
## `payoff <= 0.0` and left the *previous* crop's number standing — so picking a crop that pays no food
## on this rung left the line asserting food it will never deliver. The case is real: a **sown Field**
## is 100% its crop, so a cash crop's `sow_payoff` is exactly `0`. Zero is the honest answer there and
## the line must say so; quoting a different crop is the one thing it must never do. Every account is
## substituted TOGETHER, so the face can never mix one crop's food with another's fodder.
##
## `curve_row`, where given, is the crew curve's row at the sheet's crew, and its `next_rung_take` /
## `next_rung_fodder` / `next_rung_materials` REPLACE every account (the sim's own figures at this
## crew, output already applied). The crop quote then only names a refused fodder account.
func crop_payoff_terms(tile_info: Dictionary, entries: Array[Dictionary], species: String,
        band: Dictionary, rung: String, curve_row: Dictionary = {}) -> String:
    var output := float(band.get("output_multiplier", SourceForecast.OUTPUT_FULL))
    var deal := SourceForecast.improvement_forecast(tile_info, SourceForecast.SOURCE_KIND_FORAGE,
        HudComposeVocab.FORAGE_FORECAST_PREFIX, SourceForecast.FLOOR_FOOD_PEAK, rung)
    if deal.is_empty():
        return ""
    var payoff := float(deal["payoff"])
    var fodder := float(deal["payoff_fodder"])
    # **THE MATERIALS ARE THE CROP'S ALONE — the patch quote has no species-blind twin for them**, so
    # an uncommitted picker with no selection resolved states none. That is the honest answer rather
    # than a gap: the sim quotes a material payoff PER PLANT and there is no basket-wide figure to
    # fall back to, where `payoff` / `payoff_fodder` genuinely have one.
    var materials: Array = []
    if species != "":
        for entry in entries:
            if String(entry["species"]) != species:
                continue
            payoff = flora_entry_payoff(entry, rung)
            fodder = flora_entry_fodder_payoff(entry, rung)
            materials = flora_entry_material_payoff(entry, rung)
            break
    # The food zero stays beside a material clause: a sown cotton field pays no food.
    var food := payoff * output
    fodder *= output
    if not curve_row.is_empty():
        food = float(curve_row[SourceForecast.FORAGE_CREW_NEXT_RUNG_TAKE_KEY])
        fodder = float(curve_row.get(SourceForecast.FORAGE_CREW_NEXT_RUNG_FODDER_KEY, 0.0))
        materials = curve_row.get(SourceForecast.FORAGE_CREW_NEXT_RUNG_MATERIALS_KEY, [])
        output = SourceForecast.OUTPUT_FULL
    var terms := SourceForecast.picker_products(food, fodder,
        SourceForecast.YIELD_ACCOUNT_FOOD, [])
    for row_variant in materials:
        var row: Dictionary = row_variant
        var amount := float(row[SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY]) * output
        if not SourceForecast.has_component(amount):
            continue
        terms += HudFloraVocab.FLORA_CROP_MATERIAL_CLAUSE_FORMAT % [
            amount, String(row[SourceForecast.MATERIAL_PAYOFF_ID_KEY])]
    return terms

## The crop this compose will SEND: the player's pick while it is still legal on this tile+rung, else
## the HIGHEST-SHARE legal entry — which is the sim's own `default_species_for_rung`, so picking
## nothing and accepting the default behave identically. Returns "" (send nothing, still valid) for a
## non-committing rung, an already-committed patch, or a basket with no legal plant.
func resolve_crop_selection(entries: Array[Dictionary], policy: String, committed: bool, picked: String) -> String:
    if committed or policy == SourceForecast.IMPROVEMENT_NONE:
        return ""
    var default_species := ""
    for entry in entries:
        if not _flora_entry_allows(entry, policy):
            continue
        var species := String(entry["species"])
        if species == picked:
            return picked
        if default_species == "":
            # Wire order is share-DESC, so the FIRST legal entry is the highest-share legal one.
            default_species = species
    return default_species

## **THE CROP IS STILL COMMITTED BY THIS SHEET'S OWN `assign_labor`**, as its `species` token, exactly
## as before — that is why moving the CONTROL stranded nothing. `resolve_crop_selection` still runs
## every render, so a composition can never name a plant this tile and rung cannot take, and the
## readout's `ONCE TENDED` terms still follow the selected crop through `crop_payoff_terms`.

## **WHAT BOTH THE GATHER SHEET AND THE PATCH'S JOB READ**: seeds the composition, asks the sim its
## questions and answers the crew, the forecast and the crop. `dragging` re-asks the floor-bound curve.
func forage_reading(tile_info: Dictionary, dragging: bool) -> Dictionary:
    var x := int(tile_info.get("x", -1))
    var y := int(tile_info.get("y", -1))
    # The band the sheet DEFAULTS to: whoever already forages this patch, else the shared ladder's answer.
    var resolved := _reads.band_working_source(func(candidate: Dictionary) -> bool:
        return _band_labor.has_forage_row(candidate, x, y))
    # ONE key for this patch: the compose source key and the sheet's subject key are the same string
    # by definition, and the rebuild closures below re-resolve the LIVE tile through it (`live_tile_info`).
    var subject_key := forage_source_key(tile_info)
    # When the selected tile changes, default the actor band to the resolved band (and re-seed
    # the count from its staffing); otherwise preserve the picked band + count across the
    # per-snapshot re-renders of the same tile.
    var source_changed := _compose.forage_key() != subject_key
    if source_changed:
        _compose.begin_forage_source(subject_key, int(resolved.get("entity", ComposeState.NO_BAND_ENTITY)))
    var band := _band_labor.player_band_by_entity(_compose.forage_band())
    if band.is_empty():
        band = resolved
        _compose.set_forage_band(int(band.get("entity", ComposeState.NO_BAND_ENTITY)))
    # **THE ACTOR BAND CHANGING RE-SEEDS THE COMPOSITION, exactly as the SOURCE changing does** — see
    # the twin of `_hunt_reading`'s step. Evaluated AFTER `band` resolves, so it compares against the band just
    # picked rather than the one being left.
    var band_entity := int(band.get("entity", ComposeState.NO_BAND_ENTITY))
    var fresh := source_changed or _compose.forage_seeded_band() != band_entity
    var reading := forage_row_reading(band, tile_info)
    var moved := _compose.follow_row(ComposeState.GROUP_FORAGE, reading, band,
        _band_labor.has_forage_row(band, x, y), fresh, dragging)
    if fresh:
        # **THE CROP AND THE TAKE SELECTION SEED FROM THE BAND'S ROW** (`docs/plan_standing_upkeep.md`
        # §2.2). The assignment carries the player's own `species`: the SELECTION rather than the
        # ground's commitment, there before any crew has worked the patch. And re-issuing
        # `assign_labor` without a `take:` token CLEARS the selection sim-side, so a sheet that opened
        # empty over a narrowed crew would silently widen it.
        _compose.seed_forage(reading[ComposeState.ROW_MAX], reading[ComposeState.ROW_FLOOR],
            reading[ComposeState.ROW_IMPROVEMENT], reading[ComposeState.ROW_SPECIES],
            reading[ComposeState.ROW_TAKE])
    _compose.adopt_row(ComposeState.GROUP_FORAGE, reading, moved)
    # **THE TAKE SELECTION, resolved ONCE for the whole sheet** — the chips render it, the take side of
    # the sheet is composed against it and the commit sends it. Resolved here, above every reading, for
    # the reason the cap is: a readout composed against one selection beside chips drawn from another
    # is the sheet arguing with itself.
    var take_selection := _compose.forage_take_species()
    # The effective (pending-aware) standing crew, which the commit's unassign/no-op test reads below.
    var current := _band_labor.effective_forage_workers(band, x, y)
    var working_row := _band_labor.forage_assignment_of(band, x, y)
    var is_working := _band_labor.has_forage_row(band, x, y)
    # The hands this sheet may spend: idle plus this band's crew on the patch.
    var crew_pool := _band_labor.source_crew_pool_forage(band, x, y)
    # The crew the FIRST pass prices the patch at - see the twin of `_hunt_reading`'s step.
    _forage_priced_crew = current if is_working else _reads.first_pass_crew(crew_pool, _compose.forage_max())
    # THE BASKET IS RESOLVED BEFORE THE RUNG FACES, because the two committing rungs' faces quote the
    # crop they would commit to (issue #419) — a face computed off a species-blind patch reads the same
    # number whichever crop is lit, which is the "nothing above the list moves" half of that issue.
    var basket := SourceForecast.flora_basket_entries(tile_info.get("patch_composition", []))
    # **THE SELECTION IS PRICED HERE, AND WHAT COMES OUT IS A PATCH.** `take_tile` is `tile_info` with
    # the ticked plants' stand, conversion rates and crew throughput substituted in — so everything
    # below that answers about the TAKE reads it and nothing below has to know a narrowing happened:
    # the worker cap, the floor presets, the chart's two crew targets and the readout's `now → after`
    # walk all move when a chip is ticked, exactly as they move when the stepper is.
    #
    # **THE RAW `tile_info` SURVIVES FOR EVERYTHING THAT IS NOT A TAKE** — the basket above, the commit
    # crop, the improvement control and its deal row — because those are facts about the ground rather
    # than about what this crew carries home. Reading the wrong one of the two is the failure this
    # comment exists to prevent, so they are named apart.
    var take_state := selective_take_state(basket, take_selection)
    var take_tile := forage_take_source(tile_info, take_state)
    # The SPECIES KEY, not the display name: the picker marks the committed row by matching the wire
    # key its entries carry, exactly as the tile card's basket does — one identity, two panels.
    var committed_species := String(tile_info.get("patch_committed_species", "")).strip_edges()
    var is_committed := committed_species != "" \
        and String(tile_info.get("patch_committed_display_name", "")).strip_edges() != ""
    # The composed improvement. The crop belongs to it, so the crop is resolved against the rung the
    # control will render: `SourceForecast.build_verb`, which drops a rung the patch already has and adopts
    # one the meters say is in flight. A declaration from the Work board this frame outranks it.
    var composed_improvement := SourceForecast.build_verb(tile_info,
        HudComposeVocab.FORAGE_FORECAST_PREFIX, SourceForecast.SOURCE_KIND_FORAGE,
        _reads.declared_or_composed(_band_labor.pending_improvement_for(
            band, SourceForecast.LABOR_KIND_FORAGE, x, y, ""),
            _compose.forage_improvement()))
    if composed_improvement != _compose.forage_improvement():
        _compose.set_forage_improvement(composed_improvement)
    # THE CREW NOUN, resolved ONCE for the whole sheet — `Foragers` on wild ground, `Tenders` on a
    # Tended Patch or a Field. Every surface below reads THIS local (section label, verdict/idle
    # sentences, commit button, dead-button hint), and the header two rows up reads the same
    # `HudFormat.plant_crew_label`, so the eyebrow and the stepper cannot name two different crews on
    # one sheet. Note it takes `tile_info`, NOT `composed_improvement`: a build in flight keeps the
    # wild noun (see that function).
    var crew_label := HudFormat.plant_crew_label(tile_info, HudComposeVocab.FORAGE_FORECAST_PREFIX)
    # **OFF THE GATHERING SITES THE CROP IS THE COMMIT**: the server takes a forage crew there only with a
    # crop named, so the chips are single-pick against the placing rung and the button carries it.
    var offsite_verb := "" if is_committed else DetailFormat.offsite_crop_verb(tile_info)
    var crop_rung := composed_improvement if composed_improvement != SourceForecast.IMPROVEMENT_NONE \
        else offsite_verb if offsite_verb != "" else String(RungGates.next_rung_offered(SourceForecast.LABOR_KIND_FORAGE, tile_info,
            composed_improvement, _reads.player_knowledge(),
            HudComposeVocab.FORAGE_FORECAST_PREFIX).get("policy", ""))
    _compose.resolve_forage_species(func(current: String) -> String:
        return resolve_crop_selection(basket, crop_rung, is_committed, current))
    # **WHETHER THE CROP IS THE PLAYER'S OR THE GAME'S IS THE MODEL'S TO REMEMBER, not a comparison
    # made here.** The resolver writes its answer back, so from the second render on the pick and the
    # fall-back are the same string and a before-and-after comparison reads every settled crop as a
    # chosen one. The single-pick chip row needs the distinction: silence on a Cultivate is the game
    # choosing the crop without saying so, and the consequence line has to name the plant it settled on.
    var crop_is_default := not _compose.forage_species_chosen()
    # Per-preset per-turn takes on the buttons, so the forage picker wears the SAME metric the
    # local-hunt picker does. The two build verbs do not ride this picker at all — they wear their
    # payoff on the improvement control below (issue #442).
    # **THE CAP IS RESOLVED BEFORE THE CHART, and the order is load-bearing** — the chart, the two
    # crew targets and the verdict are all read against a CREW, and reading them against a count the
    # stepper below is about to clamp away made the panel state a verdict for a crew it then refused
    # to show (a full patch reading "already at the floor" beside a stepper the same pass had just
    # zeroed). The hunt has always resolved its cap here; this is the forage twin of that order.
    # Pre-commit forecast: the patch's per-worker yield + the SELECTED stance's ceiling — DIPPED by
    # whatever this crew is building — cap the stepper at max-useful workers, so the player CAN'T
    # over-assign while composing. Both the stepper and the stance picker re-render these controls, so
    # the cap and the preview below recompute on every change (a Deplete/Eradicate ceiling is higher
    # than Sustain's, so switching stance moves the cap; a rung going up moves it too).
    var forecast := forage_forecast(take_tile, band, _compose.forage_floor())
    # A kept patch asks the sim for its curve and caps on the plateau. A patch the band does not work yet
    # is priced off the sim's dry run.
    _compose.clamp_forage_max(maxi(int(band.get("working_age", 0)), 0))
    var preview_kit := KitRoster.resolve_selection(_band_labor.kits(), KitRoster.JOB_FORAGE,
        _band_labor.default_kit_id(KitRoster.JOB_FORAGE), _compose.forage_kit_id())
    var preview_view: Dictionary = {}
    if not is_working:
        preview_view = _reads.staffing_preview_view(band, {
            "source_kind": ForecastQuery.WORK_PARTY_SOURCE_FORAGE, "x": x, "y": y,
            "take_species": Array(_compose.forage_take_species())},
            "forage:%d,%d" % [x, y], preview_kit, _compose.forage_floor(),
            _compose.forage_priority(), _compose.forage_max(),
            ":" + ",".join(PackedStringArray(_compose.forage_take_species())))
    var curve_pool := _reads.preview_curve_pool(crew_pool, is_working, preview_view)
    var kept := _forage_is_kept(take_tile)
    # **THE CROP THE CURVE PRICES ITS `next_rung_*` ON** — the sheet's picked (or settled) crop on
    # uncommitted ground; committed ground names none, the sim ignoring it there.
    var ask_crop := "" if is_committed else _compose.forage_species()
    var cap := 0
    if kept:
        var ask_kit := KitRoster.resolve_selection(_band_labor.kits(), KitRoster.JOB_FORAGE,
            _band_labor.default_kit_id(KitRoster.JOB_FORAGE), _compose.forage_kit_id())
        if dragging:
            _drag_forage_crew_take(band, take_tile, Array(_compose.forage_take_species()), ask_kit,
                _compose.forage_floor(), curve_pool, ask_crop)
        else:
            _forage_live_crew_view = _forage_crew_take_view(band, take_tile,
                Array(_compose.forage_take_species()), ask_kit, _compose.forage_floor(), curve_pool,
                ask_crop)
        # **THE CAP IS THE CREW WHOSE GATHERERS REACH THE TAKE'S USEFUL HANDS** — the take's own
        # count, plus the keeping hands the sim says that crew spends first. While the reply is in
        # flight, or no row gets there, only the pool caps the stepper.
        var useful := SourceForecast.NO_CREW_ANSWER
        if String(_forage_live_crew_view.get("state", "")) == ForecastQuery.STATE_READY:
            useful = SourceForecast.forage_curve_useful((_forage_live_crew_view.get("answer", {})
                as Dictionary).get("per_crew", []), SourceForecast.max_useful_workers(forecast))
        cap = _curve_worker_cap(useful, crew_pool)
    else:
        _forage_live_crew_view = {}
        cap = _reads.forecast_worker_cap(forecast, crew_pool)
    # **THE MAX IS CLAMPED TO THE BAND'S WORKING-AGE PEOPLE** (#871), and the crew is the sim's: the
    # snapshot row's `workers` on a patch the band works, else the forecast's reach crew held to the Max.
    _compose.clamp_forage_max(maxi(int(band.get("working_age", 0)), 0))
    var staffed_crew := _reads.previewed_crew(is_working, preview_view,
        _reads.staffed_crew_of(is_working, current, cap, _compose.forage_max()))
    _forage_priced_crew = staffed_crew
    var forage_kits := _band_labor.kits()
    var forage_default_kit := _band_labor.default_kit_id(KitRoster.JOB_FORAGE)
    var forage_kit_id := KitRoster.resolve_selection(forage_kits, KitRoster.JOB_FORAGE,
        forage_default_kit, _compose.forage_kit_id())
    _compose.set_forage_kit_id(forage_kit_id)
    var party_view := {}
    if _reads.is_past_apron(band, x, y):
        party_view = _reads.work_party_view(band, ForecastQuery.WORK_PARTY_SOURCE_FORAGE, "", x, y,
            take_selection, forage_kit_id, staffed_crew, _compose.forage_floor())
    return {
        "tile_info": tile_info, "x": x, "y": y, "band": band, "source_key": subject_key,
        "working_row": working_row, "is_working": is_working, "crew_pool": crew_pool,
        "take_selection": take_selection, "basket": basket, "take_state": take_state,
        "take_tile": take_tile, "committed_species": committed_species, "is_committed": is_committed,
        "improvement": composed_improvement, "crew_label": crew_label, "offsite_verb": offsite_verb,
        "crop_rung": crop_rung, "crop_is_default": crop_is_default, "preview_view": preview_view,
        "kept": kept, "curve_pool": curve_pool, "ask_crop": ask_crop, "cap": cap,
        "staffed_crew": staffed_crew, "kits": forage_kits, "default_kit": forage_default_kit,
        "kit_id": forage_kit_id, "past_apron": _reads.is_past_apron(band, x, y), "party_view": party_view,
    }

## The floor chart at `floor`, priced on the ticked plants and the crew.
func _forage_chart(reading: Dictionary, take_tile: Dictionary, floor: float) -> Dictionary:
    var band: Dictionary = reading["band"]
    var kept: bool = reading["kept"]
    var staffed_crew: int = reading["staffed_crew"]
    var tile_info: Dictionary = reading["tile_info"]
    return _kept_crew_targets(SourceForecast.floor_chart_model(
        forage_priced_patch(take_tile, band),
        SourceForecast.SOURCE_KIND_FORAGE, HudComposeVocab.FORAGE_FORECAST_PREFIX,
        floor, staffed_crew, SourceForecast.rung_lesson_known(SourceForecast.SOURCE_KIND_FORAGE,
            tile_info, HudComposeVocab.FORAGE_FORECAST_PREFIX, _reads.player_knowledge()),
        [], _kept_take_crew(kept, staffed_crew), _reads.player_knowledge()), kept)

## **THE DEAL, AT THIS CREW**: the rung quoted, what it pays and what keeping it costs. Each empty
## where there is nothing to state.
func _forage_deal(reading: Dictionary) -> Dictionary:
    var tile_info: Dictionary = reading["tile_info"]
    var band: Dictionary = reading["band"]
    var composed_improvement: String = reading["improvement"]
    var basket: Array[Dictionary] = reading["basket"]
    var take_tile: Dictionary = reading["take_tile"]
    var kept: bool = reading["kept"]
    var is_committed: bool = reading["is_committed"]
    var staffed_crew: int = reading["staffed_crew"]
    var curve_pool: int = reading["curve_pool"]
    var ask_crop: String = reading["ask_crop"]
    var forage_kit_id: String = reading["kit_id"]
    # **THE PAYOFF FOLLOWS THE SELECTED CROP, AND IT IS RESOLVED EXACTLY ONCE** (issue #419). The
    # readout's payoff row and the crop picker one control up must read ONE seam or they quote
    # different crops — which is the whole defect that issue named, in its second home. `deal_rung` is
    # the rung the picker is rendered for wherever there is one to render (composed verb, else the
    # ungated offer), so the terms and the list can only ever be about the same rung.
    var deal_rung := _reads.improvement_deal_rung(
        SourceForecast.LABOR_KIND_FORAGE, tile_info, HudComposeVocab.FORAGE_FORECAST_PREFIX,
        composed_improvement)
    # ⛔ **ON A KEPT OR RAISING PATCH THE WHOLE DEAL LINE IS THE CREW CURVE'S, AT THE SHEET'S CREW.**
    # `field_yield` / `tended_yield` are crew-blind — what the finished rung pays a crew big enough to
    # take all of it — so a four-hand crew on Rushford's Harvest read `ONCE SOWN 12.48` where the same
    # four hands, keeping netted, take 0.85. The curve row's `next_rung_take` / `next_rung_fodder` /
    # `next_rung_materials` are that crew's figures, priced on the crop the ask names (the picked one
    # on uncommitted ground), so the line follows the pick. While the curve is in flight the row
    # states no figure. A crew of zero has no curve row, so it states no deal. A wild patch merely
    # OFFERED a rung, with nothing kept and nothing being raised, keeps the crop quote.
    var curve_deal := kept or is_committed \
        or composed_improvement != SourceForecast.IMPROVEMENT_NONE
    var deal_payoff := ""
    var deal_keeping := {}
    if deal_rung != "" and curve_deal:
        var deal_view := _forage_live_crew_view
        if not kept:
            deal_view = _forage_crew_take_view(band, take_tile,
                Array(_compose.forage_take_species()), forage_kit_id, _compose.forage_floor(),
                curve_pool, ask_crop)
        var curve_row := _curve_next_rung_row(deal_view, staffed_crew)
        if not curve_row.is_empty():
            deal_payoff = crop_payoff_terms(tile_info, basket, _compose.forage_species(), band,
                deal_rung, curve_row)
            deal_keeping = _reads.next_rung_keeping_note((deal_view.get("answer", {}) as Dictionary).get(
                "per_crew", []), curve_row, staffed_crew,
                SourceForecast.FORAGE_CREW_NEXT_RUNG_TAKE_KEY)
    elif deal_rung != "":
        deal_payoff = crop_payoff_terms(tile_info, basket, _compose.forage_species(), band,
            deal_rung)
    return {"rung": deal_rung, "payoff": deal_payoff, "keeping": deal_keeping}


## Can this LAND offer a forage compose at all? The gate the drawer's button and the sheet share, so
## the button can never open an empty sheet. (A workable patch is live state — redacted on a
## remembered hex like its occupants — and there must be a player band to staff it.)
func forage_compose_available(tile_info: Dictionary) -> bool:
    return DetailFormat.tile_is_workable(tile_info) \
        and not _reads.resolve_assign_band().is_empty() \
        and not _selectioncard.tile_contents_unseen(tile_info)

## The stable key identifying a composed source, so a per-snapshot refresh can tell "the same
## source, restated" from "a different source" (§15: a snapshot must NOT close the sheet).
func forage_source_key(tile_info: Dictionary) -> String:
    return "%d,%d" % [int(tile_info.get("x", -1)), int(tile_info.get("y", -1))]

## The forage twin of `live_herd` — same stale-capture rule, keyed on the tile's compose subject key.
func live_tile_info(subject_key: String, fallback: Dictionary) -> Dictionary:
    var live := _selection.tile_info()
    if live.is_empty() or forage_source_key(live) != subject_key:
        return fallback
    return live

## Does the Foraging row open a job?
func forage_door_open(tile_info: Dictionary) -> bool:
    return forage_compose_available(tile_info)

## The forage subject key a door meta carries.
func forage_subject_key(tile_info: Dictionary) -> String:
    return forage_source_key(tile_info)

## The standing take's facts: `{warn: bool, hover: String}`. `{}` where nobody works the patch.
func forage_standing_facts(tile_info: Dictionary) -> Dictionary:
    var x := int(tile_info.get("x", -1))
    var y := int(tile_info.get("y", -1))
    var standing := _reads.standing_assignment(SourceForecast.LABOR_KIND_FORAGE, x, y, "")
    if standing.is_empty():
        return {}
    var crew_label := HudFormat.plant_crew_label(tile_info, HudComposeVocab.FORAGE_FORECAST_PREFIX)
    return _reads.door_facts_of(_reads.standing_summary_model(standing, SourceForecast.LABOR_KIND_FORAGE,
        crew_label.to_lower()))

## **THE PATCH'S JOB** - `forage_reading` with what the job adds, `{}` once the ground cannot be shown.
## `subject_key` is `patch:<x>,<y>`.
func patch_facts(subject_key: String, dragging: bool = false) -> Dictionary:
    var tile_info := _selection.tile_info()
    if tile_info.is_empty() or PATCH_SUBJECT + forage_source_key(tile_info) != subject_key \
            or not forage_compose_available(tile_info):
        return {}
    var facts := forage_reading(tile_info, dragging)
    var band: Dictionary = facts["band"]
    var floor_value := _compose.forage_floor()
    var chart := _forage_chart(facts, facts["take_tile"], floor_value)
    _reads.last_chart_model = chart
    var x: int = facts["x"]
    var y: int = facts["y"]
    var order_info: Dictionary = {}
    if _orders != null and not band.is_empty():
        order_info = _orders.order_for_source(band, SourceForecast.LABOR_KIND_FORAGE, x, y, "")
    var chief_owned := bool(order_info.get("chief_owned", false))
    facts.merge({
        "subject_key": subject_key, "floor": floor_value, "chart": chart, "order_info": order_info,
        "row_is_chiefs": chief_owned, "chief_owned": chief_owned, "max": _compose.forage_max(),
        "priority": _compose.forage_priority(), "species": _compose.forage_species(),
        "chosen_take": _compose.forage_take_species(),
        "has_row": not (facts["working_row"] as Dictionary).is_empty(),
    })
    facts["deal"] = _forage_deal(facts)
    return facts

## Each preset's take, for its hover.
func patch_floor_hovers(facts: Dictionary) -> Dictionary:
    var out := {}
    var takes := _forage_floor_takes(facts["take_tile"], facts["band"])
    for preset in takes:
        var pair: Dictionary = takes[preset]
        out[preset] = HudFormat.join_tooltip_lines([String(pair.get("full", "")),
            String(pair.get("note", ""))])
    return out

## The take this crew brings next turn as `forage_yield_model` rows (`model`, at the patch), and with
## the caravan's home rate on it (`home`).
func patch_yield(facts: Dictionary) -> Dictionary:
    var chart: Dictionary = facts["chart"]
    var known := bool(chart.get("known", false))
    var floor_value: float = _reads.live_floor(chart) if known else float(facts["floor"])
    var model := forage_yield_model(facts["band"], facts["take_tile"], floor_value,
        facts["staffed_crew"], facts["improvement"], _reads.live_reaches(chart) if known else false,
        facts["take_state"])
    return {"model": model, "home": _reads.with_home_rate(model, facts["party_view"],
        SourceForecast.YIELD_ACCOUNT_FOOD, true)}

## The job subject of a tile's patch.
func patch_subject(tile_info: Dictionary) -> String:
    return PATCH_SUBJECT + forage_source_key(tile_info)
