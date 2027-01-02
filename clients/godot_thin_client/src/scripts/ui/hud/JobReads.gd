class_name JobReads
extends JobSide

## What every source's reading shares: the acting band, the standing rows, the work party and the
## model keys a yield is read by.

const JobVocab = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")

## One of the open sheet's chart-model crew targets, `SourceForecast.NO_CREW_ANSWER` where the model prices
## none, and `ABSENT` where the sheet drew no chart at all.
const CHART_TARGET_ABSENT := -2

## The shape both webs answer a yield in.
## `{}` is the graceful degrade (an unknown forecast, or a source that pays into no account at all);
## `rows` is `SourceForecast.yield_rows`' answer verbatim, so the render-only-where-the-vector-pays
## rule is obeyed by construction and no zero can be reintroduced by a caller.
const YIELD_MODEL_ROWS := "rows"
const YIELD_MODEL_TEXT := "text"
const YIELD_MODEL_OVERDRAW := "overdraw"

## **THE HONEST-SILENCE LINES THIS MODEL OWES THE PLAYER** — an `Array[String]` of asides rendered
## under the rows, `[]` on the ordinary sheet. A narrowed take earns one when the wire priced no
## per-species rate for something the player ticked, and another when the patch pays a MATERIAL (which
## is basket-averaged and has no per-species twin on the wire, so a narrowed crew's fibre is a number
## this client does not have). They ride the MODEL, so whoever evaluates it at a floor and a crew gets
## the rows and the reason they read that way together.
const YIELD_MODEL_NOTES := "notes"

## The binding limit, `{severity, text}` in the verdict's shape; `{}` falls back to the shared verdict.
## It replaces that verdict on the hunt web, whose projection walk carries no fight.
const YIELD_MODEL_LIMIT := "binding_limit"

## **DOES THIS SOURCE RENEW AT ALL?** — the gate on the yields row's `renewable` note, and the reason
## it is a model key rather than a test at the render: only the model knows, and `_fill_yields_host`
## draws for three webs.
##
## ⛔ **`RENEWABLE` ON A QUARRY IS A LIE, and it is the exact lie the deposit branch's whole readout
## fork exists to prevent** (`.claude/rules/client/extraction-workings.md` → the `regrowth_rate > 0`
## table). Rock's rate is zero, so a finite seam renews nothing and states NEITHER the note nor the
## overdraw flag; what it states instead is the runway.
##
## Absent means `true`: a patch reseeds and a herd breeds, so neither food model states a `false`.
const YIELD_MODEL_RENEWS := "renews"

## Set by `with_home_rate` when the headline (food, or a working's material) is the caravan's steady
## rate home, so the caption can say
## so (`JobVocab.ONCE_RUNNING`) instead of `next turn`. Absent everywhere else.
const YIELD_MODEL_HOME_RATE := "home_rate"

## Set by `with_home_rate` alongside it: the caravan's rot sentence (`HudWorkVocab.rot_line`), or
## `""`. Rendered as an amber verdict-style bullet directly under the PER TURN numbers.
const YIELD_MODEL_ROT := "rot"

## `{on, line}` - a far hunt's Leave-the-kill term (`_with_leave_kill`). Absent wherever
## the box is not offered.
const YIELD_MODEL_LEAVE_KILL := "leave_kill"
const LEAVE_KILL_ON := "on"
const LEAVE_KILL_LINE := "line"

## Marks a work-party view asked WITH `leave_kill`, so a reply without the finish figures is never read
## as one that has them.
const WORK_PARTY_LEAVE_KILL_KEY := "leave_kill"

## The subject and key tail of a question asked with `leave_kill`.
const WORK_PARTY_LEAVE_KILL_SUFFIX := ":leave_kill"

## The work-party subject key's material suffix — `x,y:wood` — so the two workings on one hex are two
## subjects and neither reads the other's reply.
const WORK_PARTY_DEPOSIT_KEY_FORMAT := "%s:%s"
const JOB_VOCAB := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")

var resolve_assign_band_fn: Callable

## The chart model last built. Its two crew targets are not drawn; the harness reads them.
var last_chart_model: Dictionary = {}

## **WHEN THE DRAG LAST PUT THE CURVE QUESTION ON THE SOCKET**, and the key it put — the rate limit's
## two terms (`HudComposeVocab.HUNT_CREW_TAKE_DRAG_ASK_INTERVAL_MSEC`). The key is held beside the
## clock so that a motion landing back on a floor already asked costs nothing AND does not restart the
## interval: the seam would drop that ask as a duplicate, so charging the budget for it would delay
## the next floor that is genuinely new.
var crew_take_drag_asked_at_msec: int = 0
var crew_take_drag_asked_key: String = ""


func chart_crew_target(key: String) -> int:
    if not last_chart_model.has(key):
        return CHART_TARGET_ABSENT
    return int(last_chart_model[key])

## The band an assignment targets — the selected player band, else the faction's single band. Retained
## on HudLayer because move-band, quick-assign and the targeting flows resolve the same band.
## The player faction's `{track: progress}` knowledge row, threaded into every `RungGates` call.
## `_topbar` is the only place the HUD holds it, and `RungGates` is stateless by design — so the
## sheet reads the row here and passes it as a value rather than the gate layer reaching back.
func player_knowledge() -> Dictionary:
    return _topbar.faction_tracks(HudConst.PLAYER_FACTION_ID)

## The band a job opened from the hex's panel starts on.
func job_seed_band() -> Dictionary:
    return resolve_assign_band()

## The band a new job on the picked hex would be composed on.
func assign_band() -> Dictionary:
    return resolve_assign_band()

func resolve_assign_band() -> Dictionary:
    return resolve_assign_band_fn.call()

## **THE SHEET OPENS ON THE BAND ALREADY WORKING THE SOURCE** — one rung AHEAD of
## `resolve_assign_band`'s ladder, and it lives HERE rather than in that resolver because the resolver
## is shared with move-band and targeting, neither of which has a source in hand to ask about.
##
## The acting band where it works the source, else the first of the player's bands that does.
##
## `works_source` is asked of every player band in ROSTER order and must be PENDING-AWARE (the
## `effective_*_workers` readers), so a just-issued assign counts rather than the sheet bouncing to
## another band for the turn before the snapshot confirms it.
##
## **THE EXISTING LADDER WINS A TIE.** Where its answer is itself one of the crews, nothing moves — the
## band the player is reading is the right subject when it works the source. Only when the ladder names
## a band that is NOT working it does the first worker in roster order take it (roster order, so the
## answer is deterministic), and only when nobody works it does the ladder answer alone.
func band_working_source(works_source: Callable) -> Dictionary:
    var resolved := resolve_assign_band()
    var resolved_entity := int(resolved.get("entity", ComposeState.NO_BAND_ENTITY))
    var first_worker := {}
    for band_variant in _band_labor.current_player_bands():
        if not (band_variant is Dictionary):
            continue
        var band: Dictionary = band_variant
        if not bool(works_source.call(band)):
            continue
        var entity := int(band.get("entity", ComposeState.NO_BAND_ENTITY))
        if entity != ComposeState.NO_BAND_ENTITY and entity == resolved_entity:
            return resolved
        if first_worker.is_empty():
            first_worker = band
    return resolved if first_worker.is_empty() else first_worker

## A friendlier label for a herd id. Retained on HudLayer, which also feeds the targeting banner and
## the command feed from it.
func herd_label_for_id(herd_id: String) -> String:
    return _herd_label_for_id_fn.call(herd_id)

## The two SNAPSHOT reads `KitRoster.priced_source` must not make for itself (it is stateless), and
## nothing else. The resolve, the axis and the arithmetic all live there, so the dock's raid sheet
## prices its chart through the identical code rather than a second copy of this.
func kit_priced_source(src: Dictionary, prefix: String, band: Dictionary, job: String,
        kit_id: String, crew: int = KitRoster.KIT_CREW_UNCOMPOSED) -> Dictionary:
    return KitRoster.priced_source(src, prefix, _band_labor.kits(), job,
        _band_labor.default_kit_id(job), kit_id, band, crew)

## **DOES THIS READOUT STATE THE FLOOR WALK AT ALL?** — the one gate on every `after` reading both
## webs compose, and therefore on the row's arrow and on the caption's `now → after` alike.
##
## A composed build suppresses the walk: its own `ONCE TENDED` row is the one transition shown.
##
## **IT IS ASKED AT THE MODEL, and one seam serves both webs.** The caption's `has_after` is derived
## from the rows the model emits, so gating here is what makes it impossible for the arrow and the
## key over it to disagree — which is the failure the caption resolver has already paid for once.
func walks_to_the_floor(reaches: bool, improvement: String) -> bool:
    return reaches and improvement == SourceForecast.IMPROVEMENT_NONE

## The warning is the sim's `overdraws` on the source's standing row, read and never re-derived.
## The row is the faction's, so a source another band works still answers.
func source_overdraws(kind: String, x: int, y: int, herd_id: String) -> bool:
    return bool(standing_assignment(kind, x, y, herd_id).get("overdraws", false))

## **THE CEILING THE STANDING SUMMARY'S OVERSTAFF NOTE QUOTES** — the row's own ceiling where the
## wire published it, the Work board's number, so the drawer's second line and the board row read one
## figure: `worked_row_published_ceiling` over the LIVE source on a food row (the bare patch, or the
## herd from the world list — herds migrate), `published_useful_cutters` on a working.
func _overstaff_note_ceiling(assignment: Dictionary, kind: String) -> int:
    if kind == HudConst.LABOR_KIND_EXTRACT:
        return HudDepositVocab.published_useful_cutters(assignment)
    var src: Dictionary = _band_labor.forage_patch_lookup().get(Vector2i(
        int(assignment.get("target_x", -1)), int(assignment.get("target_y", -1))), {}) \
        if kind == SourceForecast.LABOR_KIND_FORAGE \
        else _band_labor.find_world_herd(String(assignment.get("fauna_id", "")))
    return SourceForecast.worked_row_published_ceiling(kind, assignment, src)

## **THE CREW A NEW SOURCE WOULD BE STAFFED WITH** (#871): `min(the band's assignable workers, the
## forecast's max-useful crew)`. The hands that would reach the floor are the sim's own answer
## (`SourceForecast.max_useful_workers`, which already folds in the *hold it after* crew and, on a
## hunt, the plateau of the crew-take curve - bounded by the hands that can bring the animal down), so
## this only holds that figure to the pool. `assignable` is the source's crew pool - idle plus what the
## band already has on it (`HudBandLaborState.source_crew_pool_forage`).
##
## Only sizes the forecast of a source nobody works yet; a worked source states the sim's own crew.
func forecast_worker_cap(forecast: Dictionary, assignable: int) -> int:
    var useful := SourceForecast.max_useful_workers(forecast)
    if useful == SourceForecast.MAX_USEFUL_UNBOUNDED:
        return assignable
    return mini(useful, assignable)

## **THE DECLARATION `build_verb` SHOULD HONOUR — the overlay's if it has one, else the sheet's own.**
## One expression, so the two webs cannot resolve the precedence differently
## (`docs/plan_standing_upkeep.md` §4.7a ①).
##
## The overlay wins because it is the NEWER statement: it is written the instant the Work board's `⌃`
## is pressed, while the composition is whatever this sheet was last seeded or dialled to. Where the
## overlay carries nothing — every frame on which the player has not just declared — this is exactly
## the composition, which is what it has always been.
func declared_or_composed(pending: String, composed: String) -> String:
    return composed if pending == SourceForecast.IMPROVEMENT_NONE else pending


## **WHAT THE SHEET SHOWS INSTEAD IS ALREADY ON THE CONTROL**: the rung's `<rung>WorkCost` (the pile),
## its `<rung>UpkeepDemand` (the rate it costs to hold, forever) and the chained
## `buildTurnsRemaining` this source would get if declared now — all three published before anything is
## declared. With nobody on the build the sim answers *no estimate*, and the face says so plainly
## rather than rendering nothing.


## **THE OFFER'S PRICE LEFT THE SHEET** (the Work row's `⌃` tooltip states it), so two small composers
## remain here: `_improvement_offer_phrase` (the pointer sentence) and `_improvement_rung_face` (the
## bare rung, which DECLARED puts `◷ Queued` beside).

## **THE RUNG THE READOUT'S DEAL BLOCK QUOTES** — the composed verb while a build is in flight, else
## the rung on OFFER, and `""` when there is no offer or the offer is GATED.
##
## The gated case is the one worth writing down: a gated control spends its whole slot on the unmet
## prerequisite and states no payoff at all, deliberately (a number you cannot act on is noise at the
## moment you are told you cannot act), so quoting the same payoff one register down would put back
## exactly what that branch removes. `RungGates.gate_reasons_for` is the same test the control makes.
func improvement_deal_rung(kind: String, source: Dictionary, prefix: String,
        composed: String) -> String:
    if composed != SourceForecast.IMPROVEMENT_NONE:
        return composed
    var offer := RungGates.next_rung_offered(kind, source, composed, player_knowledge(), prefix)
    if offer.is_empty():
        return ""
    var rung := String(offer["policy"])
    if not RungGates.gate_reasons_for({rung: offer.get("reasons", [])}, rung).is_empty():
        return ""
    return rung

## **WHY A DEAL READS ZERO WHEN THE CREW IS ALL KEEPERS** - `{text}` for the clause appended to the
## deal row, `{}` when it does not apply. `curve` is the crew curve's `per_crew` rows, `row` the one at
## the stepper's `crew`, `take_key` the row's next-rung take (`next_rung_take` on the forage curve,
## `next_rung_animals_likely` on the hunt curve - twins, both publishing `next_rung_keep_hands`). It
## applies when that take has no component AND the rung's keeping bill takes every hand of the crew.
## The second figure is the smallest crew on the curve that gathers, off the same rows.
func next_rung_keeping_note(curve: Array, row: Dictionary, crew: int, take_key: String) -> Dictionary:
    if row.is_empty() or crew <= 0 or not row.has(take_key) \
            or not row.has(SourceForecast.NEXT_RUNG_KEEP_HANDS_KEY):
        return {}
    if SourceForecast.has_component(float(row[take_key])):
        return {}
    if float(row[SourceForecast.NEXT_RUNG_KEEP_HANDS_KEY]) \
            < float(crew) - SourceForecast.CREW_TAKE_REACH_TOLERANCE:
        return {}
    var gathers := 0
    for candidate in curve:
        if candidate is Dictionary and SourceForecast.has_component(float(
                (candidate as Dictionary).get(take_key, 0.0))):
            var workers := int((candidate as Dictionary).get(SourceForecast.CREW_TAKE_WORKERS_KEY, 0))
            if gathers == 0 or workers < gathers:
                gathers = workers
    return {"text": (HudComposeVocab.DEAL_ALL_KEEP_FORMAT % [crew, gathers]) if gathers > 0 \
        else HudComposeVocab.DEAL_ALL_KEEP_NONE_FORMAT % crew}

## The payoff terms for a rung — the payoff VECTOR the built rung pays, each account only when
## non-zero, so a hay meadow reads `1.80 fodder`. "" when the wire quotes no payoff at all, which the
## readout renders as no payoff row rather than "0.00".
##
## Quoted at the FOOD PEAK, because a payoff is a property of the finished rung and not of the floor
## the crew happens to hold while building it. The floor reaches the deal only through the crew's dip.
func improvement_payoff_terms(source: Dictionary, kind: String, prefix: String, rung: String,
        band: Dictionary) -> String:
    return _payoff_terms(SourceForecast.improvement_forecast(source,
        SourceForecast.source_kind_for_labor(kind), prefix, SourceForecast.FLOOR_FOOD_PEAK, rung),
        band)

## An already-resolved deal's payoff VECTOR as products, scaled by the acting band's output
## multiplier — "" for a deal the wire does not quote. Reached through `improvement_payoff_terms`
## (which resolves the deal itself), so one payoff is composed one way whichever rung is being asked
## about; the plant web's crop substitution answers in the same grammar through `crop_payoff_terms`.
func _payoff_terms(deal: Dictionary, band: Dictionary) -> String:
    if deal.is_empty():
        return ""
    var output := float(band.get("output_multiplier", SourceForecast.OUTPUT_FULL))
    # **THE MATERIAL HALF OF THE PAYOFF, and it is the whole payoff on an inedible quarry.** Tame and
    # Corral quoted `0.00 food` or nothing at all for a wolf, because `pastoral_yield` / `corral_yield`
    # are provisions and a wolf's are honestly zero — so the two rungs a player would actually take on
    # such a species advertised no reason to take them. Scaled by the band's output exactly as the two
    # scalars are: it is the same take through the same crew.
    return SourceForecast.picker_products(float(deal["payoff"]) * output,
        float(deal["payoff_fodder"]) * output, SourceForecast.YIELD_ACCOUNT_FOOD,
        SourceForecast.scaled_material_rows(deal.get("payoff_material", []), output))

## **THE MECHANICAL REASON IT ENDED UP HERE** was that `RungLadder.has_track` is FALSE when nothing
## sits above the standing rung, and `animal:pen` is the top of the animal branch — so a corralled
## herd's work row rendered **no `⌃` at all** and there was no affordance to hang it on. Extending a
## pen is precisely what you do *after* the ladder is finished. `selection-card.md` blamed it on being
## *"a one-click standing action, not a compose flow"*, which was true and was the second reason.

## **THE CREW THE SIM WILL STAFF** (#871). On a source the band works it is the snapshot row's own
## `workers`; on a new one it is the client's forecast crew (`cap` - the crew that reaches the floor,
## already bounded by the hands that can bring the animal down and by the pool) held to the player's
## Max (`0` = no Max).
func staffed_crew_of(is_working: bool, standing_crew: int, cap: int, max_workers: int) -> int:
    if is_working:
        return standing_crew
    var crew := cap if cap > 0 else 0
    return mini(crew, max_workers) if max_workers > 0 else crew

## **THE STAFFING PREVIEW, COMPOSED AND ASKED** (`ForecastQuery.KIND_STAFFING_PREVIEW`) - the sim's dry
## run of the real staffing with this not-yet-worked row added at the sheet's Priority, Max, floor and
## kit. `source` is the ask's address (`source_kind` plus its keys); `source_tag` is the subject's tail;
## `extra_key` is whatever else the source adds to the question (a patch's ticked plants). Read exactly,
## like the curves: a different Priority or Max is a different question, not a tick of the same one.
func staffing_preview_view(band: Dictionary, source: Dictionary, source_tag: String, kit_id: String,
        floor: float, priority: String, max_workers: int, extra_key: String = "") -> Dictionary:
    var pending := {"state": ForecastQuery.STATE_PENDING, "answer": {}, "error": ""}
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    if _forecast_query == null or band_id == HudConst.NO_BAND_ID:
        return pending
    var subject := ForecastQuery.subject_of(ForecastQuery.KIND_STAFFING_PREVIEW, band_id, source_tag)
    var key := ForecastQuery.preview_key_of(subject, kit_id, max_workers, floor, priority, band,
        _band_labor.kits(), extra_key)
    var params := source.duplicate()
    params["faction_id"] = int(band.get("faction", HudConst.PLAYER_FACTION_ID))
    params["band_id"] = band_id
    params["kit_id"] = kit_id
    params["floor"] = floor
    params["priority"] = priority
    params["max_workers"] = max_workers
    _forecast_query.ask(ForecastQuery.KIND_STAFFING_PREVIEW, subject, key, params)
    return _forecast_query.view_exact(subject, key)

## **THE CREW A NEW ROW WOULD BE GIVEN**: the preview's `workers` once answered, else the idle-based
## estimate the caller already struck (`fallback`). A worked row never takes this - it reads its own
## `workers`, and its Priority / Max controls re-send live.
func previewed_crew(is_working: bool, view: Dictionary, fallback: int) -> int:
    if not is_working and String(view.get("state", "")) == ForecastQuery.STATE_READY:
        return int((view["answer"] as Dictionary).get("workers", fallback))
    return fallback

## The curve ask's crew term must cover the previewed crew: the band's idle pool alone can be 0 while
## the real staffing hands the row a crew taken from lower-priority rows. Both ask paths (build and
## drag) take THIS number, so they share one key.
func preview_curve_pool(pool: int, is_working: bool, view: Dictionary) -> int:
    return maxi(pool, previewed_crew(is_working, view, 0))

## The crew the FIRST pricing pass assumes, before the forecast has said what it is: the whole pool, held
## to the Max.
func first_pass_crew(pool: int, max_workers: int) -> int:
    return mini(pool, max_workers) if max_workers > 0 else pool

## The hands that would reach (or hold) the floor if gear were no limit, held to the pool and the Max -
## what a hunt's gear-short sentence measures the staffed crew against. `0` where the forecast
## states none.
func wanted_crew(forecast: Dictionary, pool: int, max_workers: int) -> int:
    var reach := maxi(int(forecast.get("reach_crew", 0)), int(forecast.get("hold_crew", 0)))
    var wanted := mini(reach, pool)
    return mini(wanted, max_workers) if max_workers > 0 else wanted

## The floor a live refresh is reading at, and whether its walk REACHES that floor — the two arguments
## every `yields_at` call in the readout is made with. One definition apiece, because the yields row and
## the aside's locked-account line must be composed at the SAME point on the dial: the row shows the
## mark, the line explains it, and a second spelling of either argument is all it would take for one to
## outlive the other.
func live_floor(live: Dictionary) -> float:
    return float(live.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR))

## A source held at its floor counts as reaching it: its take is the holding rate.
##
## A crew that settles SHORT of the floor still answers `false`, which is the gate's own reason for
## existing: promising it a holding rate it never attains is the failure this reading exists to fix.
func live_reaches(live: Dictionary) -> bool:
    if int(live.get("reached_turn", SourceForecast.PROJECTION_REACHED_NONE)) \
            != SourceForecast.PROJECTION_REACHED_NONE:
        return true
    return float(live.get("stock_fraction", 1.0)) \
        <= float(live.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR)) \
            + SourceForecast.STOCK_FRACTION_EPSILON

## **THE BAND'S ROW ON A SOURCE AS A JOB SEEDS FROM IT**, pending included; `{}` fields read as a new
## source's. `ComposeState.follow_row` compares these readings.
func row_reading(band: Dictionary, key: String) -> Dictionary:
    var row: Dictionary = _band_labor.effective_worker_map(band).get(key, {})
    return {
        ComposeState.ROW_MAX: int(row.get("max_workers", 0)),
        ComposeState.ROW_FLOOR: float(row.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR)),
        ComposeState.ROW_KIT: String(row.get(KitRoster.ROW_KIT_ID_KEY, KitRoster.NO_KIT_ID)),
        ComposeState.ROW_PRIORITY: HudWorkVocab.work_priority_of(row.get("priority", "")),
    }

## Wrap-aware hex distance from `band`'s own tile to `(x, y)`, or `-1` where the grid cannot answer.
## The ONE measurement the work-party gate takes, on every sheet, so no two sheets can measure a
## source two ways.
func apron_distance(band: Dictionary, x: int, y: int) -> int:
    var band_tile := SourceForecast.band_tile(band)
    return SourceForecast.hex_distance_wrapped(
        band_tile.x, band_tile.y, x, y, _band_labor.grid_width(), _band_labor.wrap_horizontal())

## **IS `(x, y)` PAST `band`'s APRON?** — the one threshold a caravan has (`band_work_range`, the
## sim's `work_party::party_begins_past`), for EVERY job: a hunt gets no longer apron than a gather.
##
## ⛔ **`-1` IS UNKNOWN, NOT FAR.** A frame that arrived before the grid did must not grow a party
## section on every sheet.
func is_past_apron(band: Dictionary, x: int, y: int) -> bool:
    var distance := apron_distance(band, x, y)
    return distance >= 0 and distance > int(band.get("work_range", 0))

## **THE WORK-PARTY QUESTION, COMPOSED AND ASKED** — the raid view's pattern on the ordinary sheets:
## one place builds both the key it asks under and the key it reads back.
##
## The subject is band + source (the herd id, or the patch's `x,y`); the key adds everything the
## answer depends on — kit, crew, floor, the band's gear and, on a patch, the take selection. It reads
## `view`, not `view_exact`: the only thing that moves this key under a player's hand is a stepper
## tick or a kit press, which is the bargain the stale window was struck for.
##
## A crew of 0 is `invalid_crew` server-side and there is no posting to price, so it is never asked;
## the section then renders nothing, the unassign/no-op commit below it already saying what happens.
##
## **A WORKING IS NAMED BY ITS TILE AND ITS `material`** — one hex can hold wood and stone both — so
## the material rides both the ask and the subject key. `""` on a herd or a patch.
func work_party_view(band: Dictionary, source_kind: String, herd_id: String, x: int, y: int,
        take_species: Array, kit_id: String, workers: int, floor: float,
        material: String = "", leaves_kill: bool = false) -> Dictionary:
    if _forecast_query == null or workers <= 0:
        return {}
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return {}
    var source_key := herd_id if source_kind == ForecastQuery.WORK_PARTY_SOURCE_HUNT \
        else "%d,%d" % [x, y]
    if material != "":
        source_key = WORK_PARTY_DEPOSIT_KEY_FORMAT % [source_key, material]
    # A subject of its own, so the stale window never shows one box state's answer under the other's.
    if leaves_kill:
        source_key += WORK_PARTY_LEAVE_KILL_SUFFIX
    var subject := ForecastQuery.subject_of(ForecastQuery.KIND_WORK_PARTY, band_id, source_key)
    var key := ForecastQuery.key_of(subject, kit_id, workers, floor, band, _band_labor.kits())
    if not take_species.is_empty():
        key += ":" + ",".join(PackedStringArray(take_species))
    var params := {
        "faction_id": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": band_id,
        "source_kind": source_kind,
        "herd_id": herd_id,
        "x": x,
        "y": y,
        "take_species": take_species,
        "material": material,
        "kit_id": kit_id,
        "workers": workers,
        "floor": floor,
    }
    if leaves_kill:
        params["leave_kill"] = true
    _forecast_query.ask(ForecastQuery.KIND_WORK_PARTY, subject, key, params)
    var view: Dictionary = _forecast_query.view(subject, key).duplicate()
    view[WORK_PARTY_LEAVE_KILL_KEY] = leaves_kill
    return view

## **PAST THE APRON THE HEADLINE FOOD FIGURE IS THE RATE ARRIVING HOME** — the query's `rate_home`,
## which is the `netRateHome` the committed row will print the turn after commit. A compose sheet
## promises what the row it becomes will show, and a near row and a far row show one comparable food
## number per source; the take AT the source is not that number on a posting, the party eating some of
## it and some of its hands being on the road.
##
## ⛔ **ONLY THE FOOD ROW MOVES.** Every reading that describes the SOURCE — the chart, the crew
## targets, the verdict, the other accounts — keeps reading the source, and the food row drops its
## `now → after` reading (a steady rate home has no walk to the floor to key) and its waste note. Inside the apron
## `party_view` is `{}` and the model passes through untouched, which is the identity.
##
## **Until the reply lands** (or where it posts no party) the model is returned unchanged: there is no
## home rate to state yet, and a blank headline would read as a source that pays nothing.
##
## **`account` IS THE ROW THE RATE HOME IS IN** — `food` on a herd or a patch, the working's own
## MATERIAL on a deposit, whose reply's `rate_home` is in that material's units. A material row's
## account is its id (`SourceForecast.yield_rows`), so the headline reads `+1.4 wood` under the same
## `once running · per turn` caption and never as food. Nothing else forks: one caravan, one
## substitution, whatever the far job carries home.
##
## A far party's packs carry by-products home too (`carries_by_products`), so the fodder and material
## rows read the reply's home rates. A deposit's account is its material, so it passes `false`.
func with_home_rate(model: Dictionary, party_view: Dictionary,
        account: String = SourceForecast.YIELD_ACCOUNT_FOOD,
        carries_by_products: bool = false,
        kind: String = SourceForecast.LABOR_KIND_FORAGE) -> Dictionary:
    if party_view.is_empty() or model.is_empty() \
            or String(party_view.get("state", "")) != ForecastQuery.STATE_READY:
        return model
    var answer: Dictionary = party_view.get("answer", {})
    if not bool(answer.get("posts_a_party", false)):
        return model
    var rate_home := float(answer.get("rate_home", 0.0))
    var out := model.duplicate()
    var rows: Array = (model.get(YIELD_MODEL_ROWS, []) as Array).duplicate(true)
    var found := false
    for row_variant in rows:
        var row: Dictionary = row_variant
        if String(row.get(SourceForecast.YIELD_ROW_ACCOUNT, "")) == account:
            row[SourceForecast.YIELD_ROW_VALUE] = rate_home
            row.erase(SourceForecast.YIELD_ROW_AFTER)
            found = true
    if not found and SourceForecast.has_component(rate_home):
        rows.push_front({SourceForecast.YIELD_ROW_ACCOUNT: account,
            SourceForecast.YIELD_ROW_VALUE: rate_home})
    if carries_by_products:
        rows = _with_home_by_products(rows, account, answer)
    # A take of about 0 still draws the section: a sheet with no row at all drops its title with it.
    if rows.is_empty():
        rows.append({SourceForecast.YIELD_ROW_ACCOUNT: account,
            SourceForecast.YIELD_ROW_VALUE: 0.0})
    out[YIELD_MODEL_ROWS] = rows
    out[YIELD_MODEL_HOME_RATE] = true
    # **AND WHAT ROTS, RIGHT UNDER THE NUMBER IT IS ALREADY NET OF** (#706) — the amber bullet
    # `_fill_yields_host` mounts. `""` when nothing rots.
    out[YIELD_MODEL_ROT] = HudWorkVocab.rot_line(float(answer.get("spoiled_rate_home", 0.0)),
        rate_home, kind,
        float(answer.get(SourceForecast.ASSIGNMENT_TRANSIT_KEEPS_TURNS_KEY, 0.0)))
    return out

## The by-product rows of a far forage sheet, re-read off the reply's home rates (`with_home_rate`).
## Every row but `account`'s is either the fodder row or a material row keyed by its id; each takes its
## home figure (0 where the reply carries none) and loses its `now → after`, a row left at nothing is
## dropped unless it is muted, and a home rate with no row yet gets one.
static func _with_home_by_products(rows: Array, account: String, answer: Dictionary) -> Array:
    var home := {SourceForecast.YIELD_ACCOUNT_FODDER: float(answer.get("fodder_rate_home", 0.0))}
    for material in SourceForecast.material_payoff_rows(answer.get("materials_rate_home", [])):
        home[String(material[SourceForecast.MATERIAL_PAYOFF_ID_KEY])] = \
            float(material[SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY])
    var out: Array = []
    var seen := {}
    for row_variant in rows:
        var row: Dictionary = row_variant
        var row_account := String(row.get(SourceForecast.YIELD_ROW_ACCOUNT, ""))
        if row_account == account:
            out.append(row)
            continue
        var value := float(home.get(row_account, 0.0))
        seen[row_account] = true
        row[SourceForecast.YIELD_ROW_VALUE] = value
        row.erase(SourceForecast.YIELD_ROW_AFTER)
        if SourceForecast.has_component(value) or bool(row.get(HudWidgets.YIELD_ROW_MUTED, false)):
            out.append(row)
    for home_account in home:
        if not seen.has(home_account) and SourceForecast.has_component(float(home[home_account])):
            out.append({SourceForecast.YIELD_ROW_ACCOUNT: String(home_account),
                SourceForecast.YIELD_ROW_VALUE: float(home[home_account])})
    return out

## The section's ONE line, as text, off a READY reply — split out so the harness drives every branch
## of the copy without a sheet. How far the source is, and when the first load gets home once the
## forecast lands one. A reply with no walk states no line.
static func work_party_section_lines(answer: Dictionary) -> Array[String]:
    var walk_tiles := int(answer.get("walk_tiles", 0))
    if walk_tiles <= 0:
        return []
    var line := HudComposeVocab.WORK_PARTY_AWAY_FORMAT % _counted(walk_tiles,
        HudComposeVocab.WORK_PARTY_TILES_FORMAT, HudComposeVocab.WORK_PARTY_TILES_ONE)
    var first_load := int(answer.get("first_load_turn", 0))
    if first_load > 0:
        line += HudComposeVocab.WORK_PARTY_FIRST_LOAD_CLAUSE_FORMAT % _counted(first_load,
            HudComposeVocab.WORK_PARTY_TURNS_FORMAT, HudComposeVocab.WORK_PARTY_TURNS_ONE)
    return [line]

## `n` in its counted phrase, singular at one.
static func _counted(n: int, plural_format: String, singular: String) -> String:
    return singular if n == HudComposeVocab.WORK_PARTY_COUNT_SINGULAR else plural_format % n

# ---- THE DRAWER'S READ STATE ------------------------------------------------------------------

## **A WHOLE ORDER'S FACTS** for its job, `kind:<band entity>:<kind>`: the band, the order, the rows
## that bring its good in (`sources`, each `{row, yours}`), the leader's own stands of a material
## (`release_rows`) and the herds that eat the hay. `{}` once the band or the order is gone.
func kind_facts(subject_key: String) -> Dictionary:
    var parts := subject_key.trim_prefix(JobVocab.KIND_SUBJECT).split(":")
    if parts.size() < 2:
        return {}
    var band := _band_labor.player_band_by_entity(int(parts[0]))
    var kind := String(parts[1])
    var order := HudOrdersVocab.order_of(band, kind)
    if band.is_empty() or order.is_empty():
        return {}
    var sources: Array = []
    var release_rows := 0
    if HudOrdersVocab.is_turns_kind(kind):
        sources = BandOrdersSheets.order_sources(band, kind)
    else:
        for row in BandOrdersSheets.material_rows(band, kind):
            sources.append({"row": row, "yours": false})
        release_rows = sources.size()
        for row in BandOrdersSheets.own_material_rows(band, kind):
            sources.append({"row": row, "yours": true})
    return {"band": band, "kind": kind, "order": order, "sources": sources, "release_rows": release_rows,
        "pens": _band_eating_herds(band) if kind == HudOrdersVocab.KIND_FODDER else [],
        "item_names": _bandpanel.item_display_names() if _bandpanel != null else {}}

func herd_name(herd_id: String) -> String:
    return herd_label_for_id(herd_id)

## **THE HERDS THE FODDER ORDER FEEDS**: every tamed or penned herd the band's people keep that draws
## fodder. A herd its own range feeds outright draws none and is not listed.
func _band_eating_herds(band: Dictionary) -> Array:
    var herds: Array = []
    for herd_variant in _band_labor.world_herds():
        var herd: Dictionary = herd_variant
        if not bool(herd.get("has_owner", false)) \
                or int(herd.get("owner", -1)) != int(band.get("faction", HudConst.PLAYER_FACTION_ID)):
            continue
        var kept := RungQuotes.is_enclosed(herd) \
                or RungQuotes.domestication_progress(herd) >= HudConst.KNOWLEDGE_COMPLETE
        var eats := float(herd.get("fodder_draw", 0.0)) + float(herd.get("pen_fodder_shortfall", 0.0))
        if kept and eats >= SourceForecast.FODDER_FLOW_MIN:
            herds.append(herd)
    return herds

## **THE CREW TERM OF THE CREW-TAKE KEY, BOUNDED** — `HudComposeVocab.HUNT_CREW_TAKE_MAX_WORKERS`,
## which is `core_sim`'s own `MAX_CREW_TAKE_WORKERS`.
##
## **BOTH ASK PATHS GO THROUGH IT, and they have to go through the SAME one.** The number is half the
## question and half the key (`ForecastQuery.key_of`), so a clamp applied on one path and not the
## other would ask under one key and read back under another — the sheet would then wait forever on an
## answer that had already landed. Clamping here, before either the key or the payload is built, keeps
## the two spellings of the question identical by construction.
##
## The sim REFUSES an over-large ask rather than clamping it (`query_error::INVALID_CREW`), so an
## unclamped client would render `No forecast available (invalid_crew)` where a curve belongs. See the
## const for why nothing in play reaches the bound.
func crew_take_workers(max_workers: int) -> int:
    return mini(max_workers, HudComposeVocab.HUNT_CREW_TAKE_MAX_WORKERS)

## Whether a row holds more hands than its take needs (the overstaff note's own test).
func row_overstaffed(assignment: Dictionary, kind: String) -> bool:
    if kind == SourceForecast.LABOR_KIND_HUNT \
            and (bool(assignment.get("move_with_herd", false)) or _assignment_leaves_kill(assignment)):
        return false
    return SourceForecast.crew_is_wasted(int(assignment.get("workers", 0)),
        _overstaff_note_ceiling(assignment, kind))

## The word beside the standing crew at this source: `taking too much` for a take past the regrowth, else
## `too many` for more hands than the take needs, else `""`. `working` is a deposit's row.
func standing_take_word(kind: String, x: int, y: int, material: String, working: Dictionary = {}) -> String:
    var standing := standing_assignment_extract(x, y, material) if kind == HudConst.LABOR_KIND_EXTRACT \
        else standing_assignment(kind, x, y, "")
    if standing.is_empty():
        return ""
    var over := bool(standing.get("overdraws", false))
    if over and kind == HudConst.LABOR_KIND_EXTRACT:
        over = HudDepositVocab.overdraws(working,
            float(standing.get("floor", HudDepositVocab.ROW_FLOOR_UNSTATED)))
    if over:
        return HudSelectionVocab.WARN_WORD_TAKING_TOO_MUCH
    return HudSelectionVocab.WARN_WORD_TOO_MANY if row_overstaffed(standing, kind) else ""

## A standing summary as a row's facts; the hover carries every line of it.
func door_facts_of(model: Dictionary) -> Dictionary:
    var parts: Array[String] = []
    for key in ["text", "note", "muted_note", "tooltip"]:
        var part := String(model.get(key, "")).strip_edges()
        if part != "":
            parts.append(part)
    return {"warn": bool(model.get("warn", false)), "hover": HudSelectionVocab.DOOR_HOVER_SEPARATOR.join(parts)}

# ---- A ROAD'S JOB -------------------------------------------------------------------------------
#
# One job per road on a hex, showing the whole branch, each rung with its own price and gate. `grade`
# and `pave` take no worker count: they declare, and the hands come from the builders.

func tile_info_at(x: int, y: int) -> Dictionary:
    var tile := _selection.tile_info()
    if int(tile.get("x", -1)) == x and int(tile.get("y", -1)) == y:
        return tile
    return {"x": x, "y": y, "belief": _band_labor.tile_belief_at(x, y)}

## Whom a job can be kept by: each band, and each tribe with its bands beneath it.
func who_rows(selected: Dictionary, selected_tribe: int, x: int, y: int) -> Array:
    var bands: Array = _band_labor.current_player_bands()
    var entries: Array = []
    if TribePicker.has_tribe(bands):
        entries = TribePicker.entries(bands, true)
    else:
        for band: Dictionary in bands:
            entries.append({TribePicker.ENTRY_LABEL: HudFormat.band_name(band),
                TribePicker.ENTRY_KIND: TribePicker.ENTRY_KIND_BAND,
                TribePicker.ENTRY_ENTITY: int(band.get("entity", -1)), TribePicker.ENTRY_INDENT: 0})
    var rows: Array = []
    for entry: Dictionary in entries:
        if String(entry[TribePicker.ENTRY_KIND]) == TribePicker.ENTRY_KIND_TRIBE:
            var tribe_id := int(entry[TribePicker.ENTRY_TRIBE_ID])
            var idle := 0
            for member: Dictionary in TribeRoster.members(bands, tribe_id):
                idle += _band_labor.effective_idle(member)
            rows.append({"name": entry[TribePicker.ENTRY_LABEL], "idle": idle, "distance": -1,
                "chosen": tribe_id == selected_tribe,
                "action": JobModel.action(JOB_VOCAB.OP_TRIBE, {"tribe_id": tribe_id})})
            continue
        rows.append(_who_band_row(int(entry[TribePicker.ENTRY_ENTITY]), int(entry[TribePicker.ENTRY_INDENT]),
            String(entry[TribePicker.ENTRY_LABEL]), selected, selected_tribe, x, y))
    return rows

func _who_band_row(entity: int, indent: int, label: String, selected: Dictionary, selected_tribe: int,
        x: int, y: int) -> Dictionary:
    var band := _band_labor.player_band_by_entity(entity)
    return {"name": JOB_VOCAB.MEMBER_INDENT.repeat(indent) + label,
        "idle": _band_labor.effective_idle(band), "distance": apron_distance(band, x, y),
        "chosen": selected_tribe == HudTribeVocab.NO_TRIBE and entity == int(selected.get("entity", -1)),
        "action": JobModel.action(JOB_VOCAB.OP_BAND, {"entity": entity})}

## `{faction, band_id}` of the band a tribe command is addressed by (the tribe's first member), `{}` for none.
func tribe_ctx_of(members: Array) -> Dictionary:
    var anchor := TribeRoster.address_band(members)
    if anchor.is_empty():
        return {}
    return {"faction": int(anchor.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": int(anchor.get("band_id", HudConst.NO_BAND_ID)),
        "tribe_id": TribeRoster.tribe_id_of(anchor)}

## The player faction's standing `extract` assignment on ONE working — `{}` when nobody works it.
## `standing_assignment`'s twin, and it is a twin rather than a fourth arm of that function because
## the join is on the `(tile, material)` PAIR: a tile-keyed lookup would answer the Wood row for a
## Stone sheet on the same hex.
func standing_assignment_extract(x: int, y: int, material: String) -> Dictionary:
    var bands: Array = _band_labor.player_bands() if not _band_labor.player_bands().is_empty() \
        else [_band_labor.player_band()]
    for band_variant in bands:
        if not (band_variant is Dictionary):
            continue
        var found := _band_labor.extract_assignment_of(band_variant as Dictionary, x, y, material)
        if not found.is_empty():
            return found
    return {}

## The bands that could work a working: `{entity, name, idle, distance}` (distance in tiles).
## How many of the player's bands can work `(x, y)` from camp.
func bands_near(x: int, y: int) -> int:
    return _band_labor.current_player_bands().filter(func(band: Dictionary) -> bool:
        return not is_past_apron(band, x, y)).size()

## The staffing preview's line and hover (`{text, warn, tip}`), `{}` while there is nothing to say.
func staffing_line(facts: Dictionary) -> Dictionary:
    var view: Dictionary = facts["preview_view"]
    var state := String(view.get("state", ""))
    if bool(facts["is_working"]) or state == "" or state == ForecastQuery.STATE_PENDING:
        return {}
    if state == ForecastQuery.STATE_FAILED:
        return {"text": HudComposeVocab.FORECAST_FAILED_FORMAT % String(view.get("error", "")),
            "warn": true, "tip": ""}
    var reply: Dictionary = view.get("answer", {})
    var way_of := _way_from_camp.bind(facts["band"])
    var line := HudComposeVocab.staffing_takes_line(reply, facts["priority"],
        _herd_label_for_id_fn, way_of)
    line["tip"] = HudComposeVocab.staffing_preview_tooltip(reply, _herd_label_for_id_fn, way_of)
    return line

## `, 3 hexes NW` from `band`'s camp, `""` at the camp.
func _way_from_camp(x: int, y: int, band: Dictionary) -> String:
    var camp := SourceForecast.band_tile(band)
    var width := _band_labor.grid_width()
    var wrap := _band_labor.wrap_horizontal()
    var away := SourceForecast.hex_distance_wrapped(camp.x, camp.y, x, y, width, wrap)
    if away <= 0:
        return ""
    return JOB_VOCAB.WAY_FROM_CAMP % [JobModel.distance_words(away),
        SourceForecast.compass_bearing(camp.x, camp.y, x, y, width, wrap)]

## The player faction's standing assignment on a source, across every player band — `{}` when
## nobody works it. Scans `_band_labor.player_bands()` (the full player-faction list) and falls back to the
## single `_band_labor.player_band()` the one-band case (and the HUD-only preview harness) carries.
func standing_assignment(kind: String, x: int, y: int, herd_id: String) -> Dictionary:
    var bands: Array = _band_labor.player_bands() if not _band_labor.player_bands().is_empty() else [_band_labor.player_band()]
    for band_variant in bands:
        if not (band_variant is Dictionary):
            continue
        var band: Dictionary = band_variant
        var found := _band_labor.hunt_assignment_of(band, herd_id) if kind == SourceForecast.LABOR_KIND_HUNT \
            else _band_labor.forage_assignment_of(band, x, y)
        if not found.is_empty():
            return found
    return {}

## Is this wire hunt row leaving its kill? Measured from the band that holds it to where the herd stands.
func _assignment_leaves_kill(assignment: Dictionary) -> bool:
    var herd_id := String(assignment.get("fauna_id", ""))
    var herd := _band_labor.find_world_herd(herd_id)
    var bands: Array = _band_labor.player_bands() if not _band_labor.player_bands().is_empty() \
        else [_band_labor.player_band()]
    for band_variant in bands:
        var band: Dictionary = band_variant
        if _band_labor.hunt_assignment_of(band, herd_id) != assignment:
            continue
        return SourceForecast.leaves_the_kill(bool(assignment.get("leaveKill", false)),
            float(assignment.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR)),
            is_past_apron(band, int(herd.get("x", assignment.get("target_x", -1))),
                int(herd.get("y", assignment.get("target_y", -1)))))
    return false

## The drawer's one-line standing-assignment summary: `♻ 3 harvesters · +2.74 /turn`, with the SAME
## warn/overdraw and overstaff/wasted flags the Band panel's Current-actions rows render, from the
## SAME `SourceForecast.source_yield_readout` call. The rate is never recomputed here.
## The standing-summary's display model: the words the panel's crew column states on its hover.
## `working` is the `deposits` ROW this summary is about, and it is passed by the DEPOSIT caller
## alone (issue #650). The leading mark is a floor ZONE glyph, and a working that does not renew has
## no peak for a floor to sit on and was offered no dial to set one with — so its mark forks on
## `HudDepositVocab.floor_mark`, this arc's one fork, which needs the row the rate lives on. An
## `extract` row arriving without one answers the finite reading (no mark), which is the safe way
## round: the failure it forbids is a quarry claiming ♻.
func standing_summary_model(assignment: Dictionary, kind: String, noun: String,
        working: Dictionary = {}) -> Dictionary:
    # `has_yield` is the ONE key `SourceForecast.source_yield_readout` reads that is not on the wire assignment —
    # it gates the rate on a CONFIRMED source (`_band_labor.effective_worker_map` sets it false for a
    # pending, yield-less optimistic assign). Everything else — actual/sustainable/realized,
    # `overdraws`, `workers_needed`, `wasted_yield` — is read straight off the assignment the sim sent.
    var m := assignment.duplicate()
    m["has_yield"] = assignment.has("actual_yield")
    if kind == SourceForecast.LABOR_KIND_HUNT:
        m[SourceForecast.ROW_LEAVES_KILL_KEY] = _assignment_leaves_kill(assignment)
    var readout := SourceForecast.source_yield_readout(m, kind,
        _overstaff_note_ceiling(assignment, kind), noun.to_lower())
    var floor := float(assignment.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR))
    var mark := HudDepositVocab.floor_mark(working, floor) \
        if kind == HudConst.LABOR_KIND_EXTRACT \
        else FoodIcons.for_floor_zone(SourceForecast.floor_zone(floor))
    var text := HudComposeVocab.STANDING_SUMMARY_FORMAT % [
        mark,
        int(assignment.get("workers", 0)),
        noun,
    ]
    var suffix := String(readout["label_suffix"])
    # HUNTING BY NEED: a need row holds no standing hunters, so its worked line says it hunts when
    # needed (or how many it has sent out) and quotes no yield.
    var is_need_row := kind == SourceForecast.LABOR_KIND_HUNT \
        and bool(assignment.get("move_with_herd", false))
    if is_need_row:
        var out := int(assignment.get("muster_crew", 0))
        text = HudComposeVocab.STANDING_SUMMARY_NEED_OUT_FORMAT % [mark, out, noun] if out > 0 \
            else HudComposeVocab.STANDING_SUMMARY_NEED_WAITING_FORMAT % mark
        suffix = ""
    if suffix != "":
        text += HudComposeVocab.STANDING_SUMMARY_SEPARATOR + suffix
    # MIGRATION MODE: the worked line says so for a band whose row has the flag.
    if bool(assignment.get("move_with_herd", false)):
        text += HudComposeVocab.STANDING_SUMMARY_MOVING_CLAUSE
    # **THE GOOD-SHORTFALL ARM, KEPT IN STEP WITH THE WORK BOARD'S ROW**
    # (`docs/plan_standing_upkeep.md` §2.7). This surface and `BandPanelController`'s inspector render
    # the same `note` / `muted_note` pair, so a third arm added to one and not the other is exactly the
    # drift this repo keeps paying for. `material_short_note` supersedes whatever the readout put in
    # the slot, for the reason it does there: it names a remedy no stepper on this sheet can reach.
    var material_note := HudWorkVocab.material_short_note(
        SourceForecast.material_payoff_rows(assignment.get(
            SourceForecast.ASSIGNMENT_MATERIAL_UPKEEP_DEMAND_KEY, [])),
        SourceForecast.material_payoff_rows(assignment.get(
            SourceForecast.ASSIGNMENT_MATERIAL_UPKEEP_SUPPLIED_KEY, [])))
    # The gear shortfall is not added here: the kit picker states it from the same published pair.
    return {
        "text": text.strip_edges(),
        "tooltip": String(readout["tooltip"]),
        "warn": bool(readout["warn"]),
        "note": material_note if material_note != "" else String(readout["note"]),
        # **THE INK IS MODEL STATE HERE TOO** — DANGER for a missing good, WARN for the staffing note
        # the readout produces. One table (`HudWorkVocab.note_color`) shared with the work board.
        "note_severity": HudWorkVocab.under_kept_note_severity(material_note),
        "muted_note": String(readout["muted_note"]),
    }
