class_name JobReadsHunt
extends JobSide

## What a herd's job reads: its facts, yield, floor hovers and crew-take forecast.

## The relative slop on a whole-animal count, mirroring `ANIMAL_COUNT_EPSILON` in `core_sim/src/fauna.rs`
## (used by `animals_the_pack_seats`, applied DOWNWARD because that rounding is upward: a collection of
## exactly three bodies seats three, not four on a last-mantissa-bit overshoot).
const ANIMAL_COUNT_EPSILON := 1e-6

## The fewest animals a pack ever seats — `ONE_WHOLE_ANIMAL` in `core_sim/src/fauna.rs`: a party that
## cannot carry one still kills one.
const ONE_WHOLE_ANIMAL := 1.0

# ---- WHAT `hunt_delivered` ANSWERS BESIDE THE DELIVERED BIOMASS ----------------------
## **THE REPLY HAS NOT LANDED**, told apart from an unavailable take so the caller can state nothing
## instead of degrading to a smoothed rate composed without the fight. See that function's guard.
## The parts of `_hunt_binding_limit`'s sentence, for a surface that words it itself.
const LIMIT_KIND := "limit_kind"
const LIMIT_ANIMALS := "limit_animals"
const LIMIT_QUARRY := "limit_quarry"
const LIMIT_NOUN := "limit_noun"
const LIMIT_SPREAD := "limit_spread"
const LIMIT_BY_CREW := "crew"
const LIMIT_BY_GROWTH := "growth"
const LIMIT_BY_ROOM := "room"
const CREW_TAKE_UNANSWERED := "crew_take_unanswered"

## The quantised take and its band, in ANIMALS per turn — the sim's row through the caller's own two
## arms. `CREW_TAKE_BROUGHT_DOWN` is the sim's arm alone, unclamped, for the binding-limit comparison.
const CREW_TAKE_ANIMALS := "animals"
const CREW_TAKE_ANIMALS_LOW := "animals_low"
const CREW_TAKE_ANIMALS_HIGH := "animals_high"
const CREW_TAKE_BROUGHT_DOWN := "brought_down"

## The crew each sheet prices its source at: the first-pass guess while the forecast is being struck, the
## staffed crew once it has been. A member rather than a parameter because the priced source is reached
## from many readouts, and every one of them must price at the same crew.
var _hunt_priced_crew: int = KitRoster.KIT_CREW_UNCOMPOSED

## **THE CURVE THE HUNT SHEET'S LIVE READINGS COMPOSE AGAINST** (`ForecastQuery.KIND_HUNT_CREW_TAKE`).
## It is the committed floor's rows from the moment the sheet is built, and the DRAGGED floor's rows
## from the moment one is answered — which is the whole of the fix: the take line follows the floor
## being dragged rather than the floor the sheet opened at. Empty while an ask is in flight, which is
## what makes `hunt_yield_model` state no take at all rather than a number for a floor already left.
var _hunt_live_crew_take: Array = []

## …and the seam's own verdict on that same key, so the sheet can say WHICH of waiting and refused it
## is in. Read by the live take-pending host; never derived from `_hunt_live_crew_take` being empty,
## since a failure and a round trip still in flight are different sentences.
var _hunt_live_crew_view: Dictionary = {}

var _reads: JobReads = null

func link(reads_side: JobReads) -> void:
    _reads = reads_side


## The per-turn take `workers` from `band` get off `herd` under `policy` — the sim's LOCAL/band hunt
## take before the output multiplier, `min(workers × per-worker, band_ceiling)`, in PROVISIONS.
## Returns `{available, rate}` (`available` false when the levers/ceiling are absent).
##
## The per-worker rate is the herd's own `per_worker_yield`: the cohort's is species-blind and quotes
## food off an inedible quarry.
##
## The take is priced without any build verb: a build has its own crew.
## `holding` asks for the steady state: the ceiling is one turn's regrowth at this floor.
func _hunt_take_rate(herd: Dictionary, floor: float, workers: int,
        holding: bool = false, camp: bool = false) -> Dictionary:
    var rates := SourceForecast.herd_axis_rates(herd, floor)
    var per_worker_rate := float(rates["per_worker"])
    # Next turn's room, not the standing one: the sim regrows before it harvests.
    var ceiling := float(rates["hold_ceiling" if holding else "next_ceiling"])
    if workers <= 0 or per_worker_rate <= 0.0 or ceiling < 0.0:
        return {"available": false}
    # A camp row has no carry cap (see `hunt_delivered`): the herd's room is the only bound the
    # smoothed rate has, so the crew's throughput does not enter it.
    var crew_bound := ceiling if camp else minf(float(workers) * per_worker_rate, ceiling)
    return {
        "available": true,
        "rate": maxf(crew_bound, 0.0),
    }

## **IS THIS HUNT A POSTED ONE?** — the herd lies past the band's apron (`is_past_apron`, the one
## threshold a caravan has), so a party is posted and the pack's kill-stop applies. Everything inside
## the work range is a CAMP kill. Asked of distance, not the reply's `walk_tiles`; an unknown distance
## reads as camp, like `is_past_apron`'s own `-1`.
func hunt_is_posted(band: Dictionary, herd: Dictionary) -> bool:
    return _reads.is_past_apron(band, int(herd.get("x", -1)), int(herd.get("y", -1)))

## The averaging WINDOW (turns) for the whole-animal disclaimer — a STABLE, worker-independent property
## derived from the SELECTED floor's raw ceiling (NOT the crew's current delivered rate, which
## moves as workers change and made the old line blink out). Keyed on the FLOOR because a deeper
## floor frees more standing stock and so delivers lumpy whole animals over a different span. `g` =
## animals/turn that floor's ceiling buys: slow/big game (`g < 1`) lands one animal every ~`1/g` turns; fast game (`g >= 1`) delivers
## the "extra" fractional animal every ~`1/frac` turns. Returns 0 when `food_per_animal` / the ceiling is
## unknown (caller then skips the line). NEVER scaled by `output_multiplier` — it's a pure herd property.
func _hunt_avg_window_turns(herd: Dictionary, floor: float, improvement: String) -> int:
    # On the component the species pays: an inedible quarry's `food_per_animal` is honestly 0, so a
    # food-only derivation returns 0 and the disclaimer silently disappears from a wolf's picker even
    # though its delivery is every bit as lumpy. The animal COUNT is identical on either component.
    #
    # **THE VERB TRAVELS FOR THE AXIS, NOT FOR THE SPAN.** The two terms below — the ceiling and the
    # one-animal quantum — are undipped by construction (the dip rides the crew term alone), so the
    # window this returns is unchanged by a build, which is correct: it is a property of the FLOOR and
    # the species, deliberately not of the crew. What the verb buys is that the axis is chosen from the
    # same dipped vector the take's is, so the span can never end up quoting the rhythm of a product the
    # take beside it is not measured in.
    var rates := SourceForecast.herd_axis_rates(herd, floor)
    var fpa := float(rates["per_animal"])
    var ceiling := float(rates["ceiling"])
    if fpa <= 0.0 or ceiling <= 0.0:
        return 0
    var g: float = ceiling / fpa
    var x: int
    if g < 1.0:
        x = int(ceil(1.0 / g))
    else:
        var frac: float = g - floor(g)
        x = 1 if frac < 0.01 else int(ceil(1.0 / frac))
    return clampi(x, 1, HudComposeVocab.HUNT_WINDOW_MAX_TURNS)

## The HONEST carry-aware delivery model for a local hunt: what a crew of `workers` from `band` actually
## lands off `herd` under `policy` per turn. A
## hunt takes WHOLE animals via a kill-credit bank, so the take is ONE quantised expression — the sim's
## `killed = min(the stock above the floor, animals the pack seats, animals brought down)`,
## in bodies per turn — and delivery is `killed × body`: every animal killed lands WHOLE (the sim's
## `AnimalTake::killed_biomass()`), so carry sizes how many animals die, never what each one delivers. Returns
## `{available, delivered_biomass, body_mass}` or
## `{available=false}` when a term is absent (caller degrades to the smoothed per-turn line). NEVER
## re-derives the ecology model — `body_mass`, the curve and the room are sim exports.
##
## Stated in biomass, which an inedible quarry has and a food figure does not. The caller crosses this
## one carried biomass into every account (`SourceForecast.rescaled_from_biomass`).
##
## **`holding` ASKS THE SAME QUESTION OF THE STEADY STATE** — the take once the herd sits at its floor
## and only regrowth is on offer. It swaps ONLY the ceiling (the room becomes one turn's regrowth) and
## leaves the crew, the dip and the quantisation exactly where they are, so the burst and the steady
## rate are the same computation asked twice. A separate steady-state formula would be free to drop
## the whole-animal quantum and print a smooth number beside a bodies-per-turn one.
##
## **`herd` ARRIVES ALREADY KIT-PRICED** — `hunt_yield_model` is its only caller and prices at its own
## top. Pricing again here would apply the ratio twice (`KitRoster.repriced_source` is not idempotent),
## and reaching for a raw dict instead would quote the equipped reference to a bare-handed crew.
func hunt_delivered(band: Dictionary, herd: Dictionary, floor: float, workers: int,
        improvement: String, per_crew: Array, holding: bool = false,
        leaves_kill: bool = false) -> Dictionary:
    # **WHAT THE CREW BRINGS DOWN IS THE SIM'S ANSWER, LOOKED UP** — one row per crew size off
    # `ForecastQuery.KIND_HUNT_CREW_TAKE`, with the engagement, the retreat and the FIGHT already
    # resolved. It is the WHOLE crew's animals per turn: **never multiplied by `workers`.**
    #
    # **NO ROW MEANS NO NUMBER, and that is why this refusal is spelled apart from the one below.** A
    # reply that has not landed is not a herd the wire describes too thinly — the degrade path under
    # it composes a SMOOTH crew-throughput rate with no fight and no engagement at all, which is a
    # bigger overstatement than the one this channel exists to remove. `hunt_yield_model` states
    # nothing rather than reaching for it.
    var crew_row := SourceForecast.hunt_crew_take_row(per_crew, workers)
    if crew_row.is_empty():
        return {"available": false, CREW_TAKE_UNANSWERED: true}
    # IN BIOMASS, through `herd_axis_rates` — the single place the quantised take's terms are resolved,
    # reading the HERD's own body, carry and room rather than any cohort-level echo of them (the
    # species-blind `hunt_per_worker_provisions` is what would re-introduce phantom food here).
    #
    # **THE DIP MULTIPLIES THE COLLECTION, AND THE QUANTISATION HAPPENS AFTER IT** — the sim's own
    # order (`hunt_take` composes `workers × per_worker`, THEN
    # `fauna::quantise_animal_take`). It arrives here on `per_worker`, so `collection` below carries it
    # and the quantisation runs against the dipped throughput. That is not a scaling of the answer:
    # below one body of carry the crew still kills one animal (the `max(1.0)` on the haul arm), so
    # a build moves the SHAPE of the take, not merely its size. Dipping the ceiling, or
    # the delivered figure after quantisation, produces a number that is wrong in a way that still
    # looks plausible.
    var rates := SourceForecast.herd_axis_rates(herd, floor)
    var body := float(rates["body_mass"])
    var carry := float(rates["carry"])
    var output := float(band.get("output_multiplier", SourceForecast.OUTPUT_FULL))
    # Next turn's room, not the standing one: the sim regrows before it harvests.
    var room := float(rates["hold_room" if holding else "next_room"])
    if body <= 0.0 or carry <= 0.0 or room < 0.0 or workers <= 0:
        return {"available": false}
    room *= output
    var collection := float(workers) * carry * output   # crew's raw BIOMASS throughput /turn
    # THE KILL IS ONE EXPRESSION — the sim's own `fauna::quantise_animal_take`,
    # `killed = affordable.min(carryable.max(1.0)).min(brought_down)`, in bodies. The three
    # bounds are the stock above the floor, what the crew can HAUL, and what it brings down
    # (`docs/plan_hunt_through_combat.md` §2). The engagement arm was the one this sheet had never
    # had: one hunter's 40 biomass of carry read **307 Wild Fowl a turn** against a take of ten — the
    # sheet promising 30× what the sim pays, for the whole life of the wire field's absence.
    #
    # The carry arm rounds up (`fauna::animals_the_pack_seats`). The floor of one belongs to that arm
    # alone: a party that cannot carry a whole animal still kills one, while one that brings down part of
    # an animal has brought down only that part.
    #
    # **THE BOUND IS APPLIED TO THE ANIMAL COUNT, NOT TO `collection`**, and the two are the same
    # arithmetic taken in different orders: `floor(min(carry, engaged × body) / body)` is
    # `min(floor(carry / body), engaged)` — but the first divides a product of `body` BY `body` and can
    # land a whole engagement one animal short on a rounding, while the second is exact.
    #
    # `animals_engaged` answers UNBOUNDED for a pen and for a species with no engagement stage, and
    # `animals_stayed` passes an unbounded reach straight through — so the `min` is a no-op and every
    # managed-herd and plant-web frame reads exactly what the carry quotient alone gave it.
    #
    # The sim's whole engagement, retreat and fight answer: the client cannot compose the fight.
    #
    # **CARRY SIZES THE KILL COUNT, NOT THE DELIVERY** — a body lands WHOLE (in the larder, or ferried
    # home by porters), so the crew's `collection` only bounds how many animals are brought down
    # (`haulable`); each one delivers its full body. Below one body per turn `killed` is a CADENCE (a
    # body every `1/killed` turns).
    #
    # **A CAMP KILL HAS NO CARRY ARM AT ALL** — a herd inside the band's work range lands whole in the
    # larder with no party posted, so only the fight (`brought_down`) and the room bound its kill
    # count and the sled changes nothing. Only a POSTED kill (past the apron) keeps the pack's
    # kill-stop. `workers_needed` is deliberately a different question: it plans the carriers.
    var haulable := INF
    # A party leaving its kill never stops at a full pack.
    if hunt_is_posted(band, herd) and not leaves_kill:
        haulable = maxf(ceilf(collection / body * (1.0 - ANIMAL_COUNT_EPSILON)), ONE_WHOLE_ANIMAL)
    var brought_down := SourceForecast.crew_row_likely(crew_row)
    # BODIES PER TURN — the herd's own offer, the crew's haul, and what the party puts on the ground,
    # whichever is least. Fractional below one: a body every `1/killed` turns.
    #
    # **THE FIRST TWO ARMS ARE BOUND ONCE**, because the BAND below is the same take asked at two more
    # quantiles: only the sim's arm differs between the three readings, so a second spelling of the
    # room-and-haul pair is all it would take for the band to stop bracketing the figure it brackets.
    var room_and_haul := minf(room / body, haulable)
    var killed := minf(room_and_haul, brought_down)
    var delivered := killed * body
    return {"available": true, "delivered_biomass": delivered, "body_mass": body,
        # **THE TAKE AND ITS BAND, IN ANIMALS** — the readout's own line. The two client-side arms are
        # the caller's and are not stochastic, so they apply to every quantile unchanged; the spread
        # that survives them is the sim's.
        CREW_TAKE_ANIMALS: killed,
        CREW_TAKE_ANIMALS_LOW: minf(room_and_haul,
            SourceForecast.crew_row_quantile(crew_row, SourceForecast.CREW_TAKE_LOW_KEY)),
        CREW_TAKE_ANIMALS_HIGH: minf(room_and_haul,
            SourceForecast.crew_row_quantile(crew_row, SourceForecast.CREW_TAKE_HIGH_KEY)),
        # …and the sim's arm UNCLAMPED, which is what the binding-limit line compares the other two
        # against. Clamped, it could never be the smallest and the line could never name the crew.
        CREW_TAKE_BROUGHT_DOWN: brought_down}

## **HOW SURE THE TAKE IS AND HOW OFTEN IT LANDS, AS THE TAIL OF THE SENTENCE THAT QUOTES IT** —
## ` (0.21 – 0.48)` only where the band is genuinely a band, then `, about one every 2.9 turns` only
## where a body takes more than a turn to drop. `""` on a certain take of a whole animal or more,
## which leaves `HudComposeVocab.HUNT_LIMIT_CREW_FORMAT` a bare figure and a full stop.
##
## The spread and the wait, as a tail on the one sentence that states the take.
##
## A fraction of an animal is ordinary here, so the wait in turns is stated.
##
## A degenerate band prints no range.
func _hunt_take_spread(dw: Dictionary) -> String:
    var likely := float(dw[CREW_TAKE_ANIMALS])
    var low := float(dw[CREW_TAKE_ANIMALS_LOW])
    var high := float(dw[CREW_TAKE_ANIMALS_HIGH])
    var tail := ""
    if not SourceForecast.hunt_take_band_is_degenerate(low, likely, high):
        tail = HudComposeVocab.HUNT_TAKE_BAND_FORMAT % [
            DetailFormat.animal_rate_face(low), DetailFormat.animal_rate_face(high)]
    # **AND THE CADENCE COMES LAST, after the band**, so the sentence reads figure → spread → wait:
    # the number, how sure it is, and what it feels like. It rides the LIKELY take, which is the
    # figure the sentence itself quotes. See `HudComposeVocab.HUNT_TAKE_CADENCE_FORMAT`.
    return tail + _hunt_take_cadence(likely)

## The crew NOUN this sheet calls these hands, lower-cased for a sentence — the same fork the stepper's
## row label makes (`SourceForecast.is_managed_hunt_source`), so the remedy line and the control it
## points at cannot call one crew two things.
func _hunt_crew_noun(herd: Dictionary, improvement: String) -> String:
    return (HudComposeVocab.HERD_CREW_LABEL \
        if SourceForecast.is_managed_hunt_source(herd, improvement) \
        else HudComposeVocab.HUNT_CREW_LABEL).to_lower()

## **WHICH OF THE THREE LIMITS ON THIS TAKE IS THE SMALLEST, AND WHAT TO DO ABOUT IT** — the herd's
## own regrowth, the room standing above the floor, and what the crew brings down. `{severity, text}`
## in the shared verdict's shape; `{}` when the herd publishes too little to compare them, which
## leaves the shared verdict standing.
##
## **THE THREE ARE COMPARED IN ONE UNIT — ANIMALS PER TURN — and every one of them is a term this
## panel already reads.** The regrowth is the growth curve sampled AT the floor
## (`HerdTelemetryState.regrowthSamples`); the room is the same forward room the take's first arm is
## quantised against; the crew's arm is the sim's own reply, UNCLAMPED, since the clamped figure is by
## construction never larger than the other two and could never be named.
##
## **THE BELOW-FLOOR STATE TAKES THE SLOT RATHER THAN ADDING A LINE.** A herd under
## `floor × carryingCapacity` has no room above the floor at all, so the room arm would win and say
## *"only ≈0 stand above your floor"* — true, and the wrong sentence: the player set that floor, and
## what they need to know is that the take is now the surplus alone.
func _hunt_binding_limit(herd: Dictionary, band: Dictionary, floor: float, dw: Dictionary,
        crew_noun: String) -> Dictionary:
    var prefix := HudComposeVocab.BARE_FORECAST_PREFIX
    var body := float(dw["body_mass"])
    var capacity := float(herd.get(prefix + SourceForecast.FORECAST_CAPACITY_KEY, 0.0))
    var biomass := float(herd.get(prefix + SourceForecast.FORECAST_BIOMASS_KEY, 0.0))
    if body <= 0.0 or capacity <= 0.0:
        return {}
    var quarry := SourceForecast.herd_display_name(herd)
    # **AT EVERYTHING THE CREW IS THE ONLY LIMIT** - nothing is left standing for a regrowth rate or a
    # floor to bound, so neither of those lines is offered.
    var strips := SourceForecast.is_strip_floor(floor)
    if biomass < SourceForecast.clamp_floor(floor) * capacity:
        return {"severity": SourceForecast.VERDICT_OK,
            "text": HudComposeVocab.HUNT_LIMIT_BELOW_FLOOR}
    # The band's productivity rides the herd-side arms exactly as it rides the take itself
    # (`hunt_delivered` scales the room by it), or the comparison would weigh a full-rate
    # regrowth against a discounted crew.
    var output := float(band.get("output_multiplier", SourceForecast.OUTPUT_FULL))
    var rates := SourceForecast.herd_axis_rates(herd, floor)
    var room_animals := maxf(float(rates["next_room"]), 0.0) * output / body
    var crew_animals := float(dw[CREW_TAKE_BROUGHT_DOWN])
    # **THE REGROWTH ARM IS DROPPED WHERE THERE IS NO CURVE TO SAMPLE**, rather than read as zero: a
    # herd the wire published no `regrowthSamples` for would otherwise bind at nothing and this line
    # would tell every such player their herd breeds back none.
    var samples := SourceForecast.regrowth_samples(herd, prefix)
    var sustainable := INF
    if SourceForecast.has_growth_curve(samples):
        sustainable = maxf(SourceForecast.regrowth_at(samples,
            SourceForecast.clamp_floor(floor)), 0.0) * output / body
    if strips or crew_animals <= minf(room_animals, sustainable):
        # **THE COMPARISON ABOVE IS THE UNCLAMPED ARM; THE FIGURE QUOTED IS THE CLAMPED TAKE.** They
        # are one number in this branch save for the haul — the crew binding is exactly the room not
        # binding — and the take is what the band brackets, what the cadence divides and what the
        # accounts below are conversions of. Quoting the unclamped kill instead would put a figure in
        # the sentence that its own parenthetical band could contradict, on a party that kills more
        # than it can carry home — the state the waste note beside it already explains.
        var take := float(dw[CREW_TAKE_ANIMALS])
        return {"severity": SourceForecast.VERDICT_SLOW,
            LIMIT_KIND: LIMIT_BY_CREW, LIMIT_ANIMALS: take, LIMIT_QUARRY: quarry,
            LIMIT_NOUN: crew_noun, LIMIT_SPREAD: _hunt_take_spread(dw),
            "text": HudComposeVocab.HUNT_LIMIT_CREW_FORMAT % [
                crew_noun, DetailFormat.animal_rate_face(take), quarry, _hunt_take_spread(dw)]}
    if sustainable <= room_animals:
        return {"severity": SourceForecast.VERDICT_OK,
            LIMIT_KIND: LIMIT_BY_GROWTH, LIMIT_ANIMALS: sustainable, LIMIT_QUARRY: quarry,
            "text": HudComposeVocab.HUNT_LIMIT_SUSTAINABLE_FORMAT % [
                DetailFormat.animal_rate_face(sustainable), quarry]}
    return {"severity": SourceForecast.VERDICT_OK,
        LIMIT_KIND: LIMIT_BY_ROOM, LIMIT_ANIMALS: room_animals, LIMIT_QUARRY: quarry,
        "text": HudComposeVocab.HUNT_LIMIT_ROOM_FORMAT % [
            DetailFormat.animal_rate_face(room_animals), quarry]}

## **HOW OFTEN A BODY ACTUALLY DROPS**, for a take under one animal a turn — `1 ÷ rate`, the cadence
## the wound ledger integrates the fractional take into. `""` at or above one a turn and for a rate of
## none, which is what keeps the clause off every ordinary line (see
## `HudComposeVocab.HUNT_TAKE_CADENCE_FORMAT`).
func _hunt_take_cadence(rate: float) -> String:
    if rate <= 0.0 or rate >= HudComposeVocab.HUNT_TAKE_CADENCE_THRESHOLD:
        return ""
    return HudComposeVocab.HUNT_TAKE_CADENCE_FORMAT % DetailFormat.format_trimmed(1.0 / rate,
        HudComposeVocab.HUNT_CADENCE_DECIMALS)

## Each FLOOR PRESET's button metric on a LOCAL hunt, keyed preset -> a `{compact, full}` pair (compact
## for the button face's second line, full for the tooltip). The plant twin is `_forage_floor_takes`;
## both wear the same shape, only the source of the ceiling differs.
##
## The metric is the herd's worker-independent CEILING at that preset's floor — `max(0, B - f*K) x the
## species' per-biomass vector`, composed by `SourceForecast.forecast_inputs`. Composed, not looked up:
## the wire carries no per-stance ceiling rows, and four rows could not answer a continuous dial
## anyway.
##
## **THE HUNT SIDE ALSO FILLS THE PAIR'S OPTIONAL `note`** — the averaging-window disclaimer
## (`HudComposeVocab.HUNT_AVG_WINDOW_FORMAT`), which the picker appends under the preset's tooltip
## metric line. It is a caveat on THIS floor's rate (a hunt lands whole animals, so a per-turn figure
## is a long-run average), so it rides the preset's own take pair rather than a body line: keyed per
## preset, since the span differs with the floor, and omitted when the window is unknown. The forage
## twin fills no note — a patch's take is smooth, and there is nothing to average.
##
## **THE PRESET METRICS THEMSELVES ARE UNDIPPED, AND THAT IS THE RULE RATHER THAN AN OVERSIGHT** — a
## ceiling is what the herd offers above the floor whether the crew is hunting it or building on it
## (§3.1). `improvement` is threaded in for the WINDOW alone, which resolves its terms through
## `herd_axis_rates` and must divide by the same quantum the sheet's take does.
##
## Empty when the wire does not describe this herd (older snapshot / non-huntable).
func _hunt_floor_takes(herd: Dictionary, band: Dictionary, improvement: String) -> Dictionary:
    var takes := {}
    var zero_account := SourceForecast.zero_account_of(herd, HudComposeVocab.BARE_FORECAST_PREFIX)
    for preset_variant in SourceForecast.FLOOR_PRESETS:
        var preset := String(preset_variant)
        var floor_value := SourceForecast.floor_for_preset(preset)
        var forecast := hunt_forecast(herd, band, floor_value)
        if not bool(forecast["known"]):
            continue
        # Each preset's cap, per account, materials included, and only where non-zero.
        var pair := SourceForecast.extractive_take_pair(
            float(forecast["ceiling"]), 0.0, zero_account,
            forecast["material_ceiling"])
        var window_turns := _hunt_avg_window_turns(herd, floor_value, improvement)
        if window_turns > 0:
            pair["note"] = HudComposeVocab.HUNT_AVG_WINDOW_FORMAT % window_turns
        takes[preset] = pair
    return takes

## The hunt web's yield model — the animal twin of `forage_yield_model`, in the same shape.
##
## One row per account the take pays, through `SourceForecast.rescaled_accounts` and `yield_rows`.
##
## **`improvement` IS THE CREW'S OWN DIP, and the two forecasts here take it DIFFERENTLY** — the plant
## twin's rule, on the animal web. The TAKE carries it (the sim pays a building crew
## `workers × per_worker`, and it is the crew's collection that is then quantised into whole
## animals); the SUSTAIN reference below must not.
## **THE SOURCE AS THE CHOSEN KIT PRICES IT** — the one seam the compose sheet's numbers move
## through when the player switches kits, and the reason neither yield model below knows a kit
## exists.
##
## `carry_key` names which of the kit's two carry tiers this source is measured in; everything else
## is arithmetic `KitRoster.repriced_source` does on the wire's own terms. A source that publishes no
## retreat (a patch, a pen) is unaffected by the second half of that substitution, so the same call
## serves both webs.
##
## **The tiers are the BAND's, not the kit's fresh ones** — `KitRoster.effective_tiers` steps a tier
## down when the band has worn that item out, so a dry-basketed band is quoted bare-handed even while
## the picker shows what a fresh gathering kit would grant.
## **THE HERD, PRICED AT THE CHOSEN KIT — and the only door onto this sheet's hunt arithmetic.**
##
## Every reading of this herd takes the priced one: all of them are functions of the crew's carry.
##
## Price once per producer: `KitRoster.repriced_source` is not idempotent.
func hunt_priced_herd(herd: Dictionary, band: Dictionary) -> Dictionary:
    # A carry tier is per equipped worker, so the gear is priced against the composed party.
    return _reads.kit_priced_source(herd, HudComposeVocab.BARE_FORECAST_PREFIX, band, KitRoster.JOB_HUNT,
        _compose.hunt_kit_id(), _hunt_priced_crew)

## The hunt forecast, priced — and the ONLY way this sheet builds one. Pairing the repricing with the
## construction is what makes "some call sites were missed" unrepresentable rather than a thing to
## remember.
## **`per_crew` IS THE SIM'S TAKE CURVE, AND IT IS ONLY EVER PASSED AT THE COMMITTED FLOOR.** The
## reply is keyed on the floor it was asked at (`crew_take_view`), so the per-PRESET forecasts
## `_hunt_floor_takes` builds deliberately pass none — quoting one floor's curve against another
## floor's room is the kind of borrowed answer this whole channel exists to stop. Their readings are
## worker-independent ceilings, which the curve does not enter anyway.
func hunt_forecast(herd: Dictionary, band: Dictionary, floor: float,
        per_crew: Array = []) -> Dictionary:
    return SourceForecast.forecast_inputs(hunt_priced_herd(herd, band),
        SourceForecast.SOURCE_KIND_HERD, HudComposeVocab.BARE_FORECAST_PREFIX, floor, per_crew)

## `per_crew` is the sim's answer to *"what does a crew of N bring down off this herd per turn"* —
## `ForecastQuery.KIND_HUNT_CREW_TAKE`'s reply, one row per crew size, threaded in as a PARAMETER
## rather than looked up here because this producer is PURE and is called three times per refresh
## (a take's emptiness, its readings and its notes) plus once more for the holding
## rate. A lookup at each of those would be four asks for one answer, and the seam's idempotence would
## hide the fact that the sheet was composing four questions.
func hunt_yield_model(band: Dictionary, herd_raw: Dictionary, floor: float, workers: int,
        improvement: String, reaches: bool = false, per_crew: Array = []) -> Dictionary:
    # **PRICED AT THE KIT THE CREW WILL BE SENT WITH, ONCE, BEFORE A SINGLE TERM IS READ** — so the
    # sustainability bar, the take, the waste and the degrade path are all one kit's story. Every read
    # below is off `herd`; the raw dict is not in scope again, which is the point of shadowing it here
    # rather than pricing at each `herd_axis_rates` call (this model makes three).
    var herd := hunt_priced_herd(herd_raw, band)
    # **WHAT THIS CREW BRINGS HOME IN MATERIALS COMES OFF THE DELIVERED BIOMASS, NOT OFF A SECOND
    # CREW-THROUGHPUT LINE**, and it is composed at each of the three branches below rather than once
    # here. The sim banks food at `hunt_yield.apply(take.carried, …)` and materials at
    # `credit_material_yield(…, take.carried, …)` — the identical local — so the two accounts of one
    # readout must read one quantity or they can provably disagree with the payout. They did: a
    # `min(workers × per_worker_material, ceiling)` line skips the engagement→retreat arm and the
    # whole-animal quantiser the food row applies, so a pastoral Wild Boar herd quoted five herders
    # five times the bone and hide that one herder brings home while its FOOD row (correctly) sat
    # still, both crews reaching the same single animal.
    #
    # Food, fodder and materials all come out of the one delivered biomass.
    var output := float(band.get("output_multiplier", SourceForecast.OUTPUT_FULL))
    # **THE ⚠ IS THE SIM'S ANSWER, READ OFF THE STANDING ROW** — intent AND ability, and the client
    # neither re-derives it nor gates it (`snapshot.fbs` → `LaborAssignment.overdraws`). See
    # `source_overdraws`.
    var overdraws := _reads.source_overdraws(SourceForecast.LABOR_KIND_HUNT, -1, -1,
        String(herd_raw.get("id", "")))
    var dw := hunt_delivered(band, herd, floor, workers, improvement, per_crew, false,
        hunt_leaves_kill(band, int(herd_raw.get("x", -1)), int(herd_raw.get("y", -1)), floor,
            _herd_is_migratory(herd_raw) and _compose.hunt_move_with_herd()))
    # **THE ANSWER HAS NOT LANDED — SO THIS SHEET STATES NO TAKE AT ALL.** Falling through to the
    # degrade branch below would answer with `_hunt_take_rate`, a smoothed `min(crew × per_worker,
    # ceiling)` carrying neither the engagement, the retreat nor the fight — a bigger overstatement
    # than the 2.3× this channel exists to remove, and one wearing an ordinary readout's face. The
    # sheet says it is waiting instead (`HudComposeVocab.HUNT_TAKE_PENDING`, mounted by the builder).
    if bool(dw.get(CREW_TAKE_UNANSWERED, false)):
        return {}
    if not bool(dw.get("available", false)):
        # The per-animal quantum or a lever is unknown: a smoothed per-turn line, crediting the same accounts
        # as the quantised path.
        var take := _hunt_take_rate(herd, floor, workers, false, not hunt_is_posted(band, herd))
        if not bool(take.get("available", false)):
            # **NO TAKE THIS CLIENT CAN QUANTISE AND NO FOOD RATE EITHER — but a material one may still
            # stand.** A `{}` model renders no readout at all, which is the `+0.00` this arm exists to
            # close.
            var materials := _hunt_material_rows(herd, band, floor, workers)
            if SourceForecast.signed_material_components(materials) == "":
                return {}
            return {
                JobReads.YIELD_MODEL_ROWS: SourceForecast.yield_rows(
                    0.0, 0.0, SourceForecast.YIELD_ACCOUNT_NONE, {}, materials),
                JobReads.YIELD_MODEL_TEXT: HudComposeVocab.LOCAL_HUNT_YIELD_FORMAT % (
                    SourceForecast.yield_components(
                        0.0, 0.0, SourceForecast.YIELD_ACCOUNT_NONE, materials)),
                # The ⚠ is the wire's, on this branch as on every other: the sim answers it for the
                # crew that is standing here, whatever account the take is measured in, and a client
                # that suppressed it because IT could not judge the drawdown would be gating a field
                # the contract says not to gate.
                JobReads.YIELD_MODEL_OVERDRAW: overdraws,
            }
        var actual := float(take["rate"]) * output
        # **ONE CROSSING, EVERY ACCOUNT** — food, fodder AND materials out of this one smoothed take,
        # so the degrade path cannot state a material rate its own food rate does not imply.
        var smooth := SourceForecast.rescaled_accounts(herd, HudComposeVocab.BARE_FORECAST_PREFIX,
            actual)
        var materials: Array = smooth[SourceForecast.RESCALED_MATERIALS_KEY]
        var account := SourceForecast.YIELD_ACCOUNT_FOOD
        var smooth_after := {}
        if _reads.walks_to_the_floor(reaches, improvement):
            var smooth_hold := _hunt_take_rate(herd, floor, workers, true,
                not hunt_is_posted(band, herd))
            if bool(smooth_hold.get("available", false)):
                smooth_after = SourceForecast.rescaled_accounts(herd,
                    HudComposeVocab.BARE_FORECAST_PREFIX, float(smooth_hold["rate"]) * output)
                # Scalars only — see the quantised branch's `after` for why a material states none.
                smooth_after.erase(SourceForecast.RESCALED_MATERIALS_KEY)
        return {
            JobReads.YIELD_MODEL_ROWS: SourceForecast.yield_rows(
                float(smooth[SourceForecast.YIELD_ACCOUNT_FOOD]),
                float(smooth[SourceForecast.YIELD_ACCOUNT_FODDER]),
                account, smooth_after, materials),
            # The SENTENCE states the same vector the rows do — `yield_components` is the joiner the
            # plant twin already uses, and it obeys the same render-only-when-non-zero rule, so this
            # line cannot quote one account beside a row set carrying two.
            JobReads.YIELD_MODEL_TEXT: HudComposeVocab.LOCAL_HUNT_YIELD_FORMAT % (
                SourceForecast.yield_components(
                    float(smooth[SourceForecast.YIELD_ACCOUNT_FOOD]),
                    float(smooth[SourceForecast.YIELD_ACCOUNT_FODDER]), account, materials)),
            JobReads.YIELD_MODEL_OVERDRAW: overdraws,
        }
    # The crew's honest carry-aware delivered take. `delivered` is already carry-quantized, so this
    # credits no throughput the crew can't haul home — and it is a take in an ACCOUNT, which is what
    # the readout row states. The animal RATE derived beside it is the SENTENCE's (`YIELD_MODEL_TEXT`,
    # the one-line preview), where the whole-animal rhythm is the whole point of the line.
    #
    # **IT IS A BIOMASS, and the animal rate divides it by a BODY.** The quantiser counts bodies and
    # hauls biomass; converting either into food first is a step only an edible species can take, and
    # it is the step that left a wolf with no take at all.
    var body := float(dw["body_mass"])
    var delivered := float(dw["delivered_biomass"])
    var animal_rate := delivered / body if body > 0.0 else 0.0
    var rate_text := DetailFormat.animal_rate_face(animal_rate)
    var quarry := SourceForecast.herd_display_name(herd)
    # Overdraw = the delivered take exceeds the herd's food-peak ceiling.
    # **THE COUNT IS TAKEN IN BODIES, HAULED IN BIOMASS AND VALUED IN EVERY ACCOUNT** — the sim's own
    # order (`forecast_production_and_take`: quantise, then `YieldPair::rescaled_to`, both off one
    # `take.carried`). `yield_rows` is the one place the "render only where the vector pays" rule
    # lives, so an inedible quarry — whose provisions rate is a structural 0 — crosses to a zero food
    # component that renders NO row, and the zero account below keeps that answer for an all-zero take.
    var take := SourceForecast.rescaled_from_biomass(herd, HudComposeVocab.BARE_FORECAST_PREFIX,
        delivered)
    # **AND THE MATERIALS ARE ROWS OF THAT SAME CROSSING** — one already-quantised `delivered`, so the
    # bone and hide a herder brings home step with the animal count exactly as the meat does, and a
    # crew the engagement bound pins cannot quote materials the sheet's own food row denies. Composing
    # them from `min(workers × per_worker_material, ceiling)` beside this is what quoted a Wild Boar's
    # five herders 5× the hide of one.
    var materials: Array = take[SourceForecast.RESCALED_MATERIALS_KEY]
    # THE ZERO ACCOUNT IS THE ACCOUNT THE TAKE WAS MEASURED IN — the same choice the degrade branch
    # above makes, so one model's two paths can never state an empty take in two different accounts.
    var account := SourceForecast.YIELD_ACCOUNT_FOOD
    # The steady state rides each account's `after`; `yield_rows` drops one equal to its take.
    #
    # `now → after` is stated for food and fodder alone.
    var after := {}
    if _reads.walks_to_the_floor(reaches, improvement):
        var held := hunt_delivered(band, herd, floor, workers, improvement, per_crew,
            true)
        if bool(held.get("available", false)):
            after = SourceForecast.rescaled_from_biomass(herd,
                HudComposeVocab.BARE_FORECAST_PREFIX, float(held["delivered_biomass"]))
            after.erase(SourceForecast.RESCALED_MATERIALS_KEY)
    return {
        JobReads.YIELD_MODEL_ROWS: SourceForecast.yield_rows(
            float(take[SourceForecast.YIELD_ACCOUNT_FOOD]),
            float(take[SourceForecast.YIELD_ACCOUNT_FODDER]),
            account, after, materials),
        JobReads.YIELD_MODEL_TEXT: HudComposeVocab.HUNT_DELIVERED_FORMAT % [rate_text, quarry],
        # **THESE ROWS ARE QUOTED AT ONE POINT OF A BAND**, so their caption says which point — the
        # band itself rides the sentence below them (`_hunt_take_spread`).
        # …and the sentence under them, which names the SMALLEST of the three limits rather than
        # re-walking a projection the fight is missing from — and, where that limit is the crew,
        # states this sheet's ONLY reading of the take in animals, its band and its cadence.
        JobReads.YIELD_MODEL_LIMIT: _hunt_binding_limit(herd, band, floor, dw,
            _hunt_crew_noun(herd, improvement)),
        JobReads.YIELD_MODEL_OVERDRAW: overdraws,
    }

## **THE INEDIBLE QUARRY'S MATERIAL TAKE, AND NOTHING ELSE'S** —
## `min(workers × per_worker_material, material_ceiling)` per material, then the band's output
## multiplier (arc #527 follow-up).
##
## The crew-throughput line, for a quarry with no delivered figure to cross from. It carries none of
## the food row's other bounds, so it over-quotes where reach binds.
##
## `herd` arrives ALREADY KIT-PRICED (`hunt_yield_model` prices at its own top and is the only
## caller), so this reaches `SourceForecast.forecast_inputs` directly rather than through
## `hunt_forecast`, which would price a second time. That is this file's "price once per producer"
## rule, and the reason the parameter is named for what it already is.
##
## **NEVER read the assignment's `material_yield` here.** That is the RESOLVED take and is empty
## pre-commit by design; a compose sheet asks what a crew WOULD bring home, which is a question only
## the rates can answer.
func _hunt_material_rows(herd: Dictionary, band: Dictionary, floor: float, workers: int) -> Array:
    if workers <= 0:
        return []
    var forecast := SourceForecast.forecast_inputs(herd, SourceForecast.SOURCE_KIND_HERD,
        HudComposeVocab.BARE_FORECAST_PREFIX, floor)
    if not bool(forecast["known"]):
        return []
    # The FORWARD room, like the food row beside it: the two accounts of one readout must describe one
    # turn, and this sheet's headline is what the crew banks next turn.
    return SourceForecast.scaled_material_rows(
        SourceForecast.expected_materials(float(workers), forecast,
            SourceForecast.MATERIAL_CEILING_NEXT_TURN_KEY),
        float(band.get("output_multiplier", SourceForecast.OUTPUT_FULL)))

## **THE HUNT DEAL OFF THE CREW CURVE** — the row's `next_rung_animals_likely` at `crew`, valued in
## the herd's own accounts through the one biomass crossing the readout's take uses
## (`rescaled_from_biomass` over the body quantum), so the deal and the take above it are one
## register. `""` while the curve is pending or refused, or where it has no row for this crew.
func _hunt_curve_payoff_terms(herd: Dictionary, view: Dictionary, crew: int) -> String:
    if String(view.get("state", "")) != ForecastQuery.STATE_READY:
        return ""
    var row := SourceForecast.hunt_crew_take_row((view.get("answer", {}) as Dictionary).get(
        "per_crew", []), crew)
    if row.is_empty() or not row.has(SourceForecast.HUNT_CREW_NEXT_RUNG_ANIMALS_KEY):
        return ""
    var prefix := HudComposeVocab.BARE_FORECAST_PREFIX
    var accounts := SourceForecast.rescaled_from_biomass(herd, prefix,
        float(row[SourceForecast.HUNT_CREW_NEXT_RUNG_ANIMALS_KEY])
            * SourceForecast.body_quantum(herd, prefix))
    return SourceForecast.picker_products(float(accounts[SourceForecast.YIELD_ACCOUNT_FOOD]),
        float(accounts[SourceForecast.YIELD_ACCOUNT_FODDER]), SourceForecast.YIELD_ACCOUNT_FOOD,
        accounts[SourceForecast.RESCALED_MATERIALS_KEY])

## **IS THIS SHEET'S LEAVE-THE-KILL BOX OFFERED?** - Everything, a herd this row would post a party to,
## and no move-camp box ticked. The one predicate the box, the order and the readout ask.
func _leave_kill_offered(band: Dictionary, herd_x: int, herd_y: int, floor: float,
        needs_hunt: bool) -> bool:
    return not needs_hunt and SourceForecast.is_strip_floor(floor) \
        and _reads.is_past_apron(band, herd_x, herd_y)

## …and is it in effect: offered AND ticked.
func hunt_leaves_kill(band: Dictionary, herd_x: int, herd_y: int, floor: float,
        needs_hunt: bool) -> bool:
    return _leave_kill_offered(band, herd_x, herd_y, floor, needs_hunt) and _compose.hunt_leave_kill()

## The readout model's leave-the-kill term (`YIELD_MODEL_LEAVE_KILL`): whether it is chosen, and the one
## line a chosen one states. `{}` for a model whose box is not offered, which passes through untouched. A model that is
## still `{}` (no take priced yet) gains the term, so the section and its box are drawn anyway.
func _with_leave_kill(model: Dictionary, party_view: Dictionary, band: Dictionary, herd: Dictionary,
        floor: float) -> Dictionary:
    var herd_x := int(herd.get("x", -1))
    var herd_y := int(herd.get("y", -1))
    if not _leave_kill_offered(band, herd_x, herd_y, floor, false):
        return model
    var state := String(party_view.get("state", ""))
    var answer: Dictionary = party_view.get("answer", {})
    # The sim's answer outranks the client's geometry, as on the work-party section.
    if state == ForecastQuery.STATE_READY and not bool(answer.get("posts_a_party", false)):
        return model
    var on := _compose.hunt_leave_kill()
    var line := ""
    var horizon := SourceForecast.forecast_horizon_turns(band)
    if on:
        if party_view.is_empty():
            # No crew to ask about: a herd with nobody on it is not finished.
            line = HudComposeVocab.LEAVE_KILL_HORIZON_FORMAT % horizon
        elif state == ForecastQuery.STATE_FAILED:
            line = HudComposeVocab.FORECAST_FAILED_FORMAT % String(party_view.get("error", ""))
        elif state == ForecastQuery.STATE_READY and bool(party_view.get(JobReads.WORK_PARTY_LEAVE_KILL_KEY, false)):
            line = HudComposeVocab.leave_kill_line(answer, horizon)
        else:
            line = HudComposeVocab.WORK_PARTY_PENDING
    var out := model.duplicate()
    out[JobReads.YIELD_MODEL_LEAVE_KILL] = {JobReads.LEAVE_KILL_ON: on, JobReads.LEAVE_KILL_LINE: line}
    return out

## The hunt's reading: the shared one, what the herd is building, and the two flags.
func hunt_row_reading(band: Dictionary, herd: Dictionary) -> Dictionary:
    var herd_id := String(herd.get("id", ""))
    var key := _band_labor.pending_key(SourceForecast.LABOR_KIND_HUNT, -1, -1, herd_id)
    var row: Dictionary = _band_labor.effective_worker_map(band).get(key, {})
    var reading := _reads.row_reading(band, key)
    reading[ComposeState.ROW_IMPROVEMENT] = SourceForecast.build_verb(herd,
        HudComposeVocab.BARE_FORECAST_PREFIX, SourceForecast.SOURCE_KIND_HERD,
        _band_labor.row_improvement(row, _band_labor.find_world_herd(herd_id)))
    reading[ComposeState.ROW_MOVE] = bool(row.get("move_with_herd", false))
    reading[ComposeState.ROW_LEAVE] = bool(row.get("leave_kill", false))
    return reading

## **EVERYTHING A HERD'S HUNT READS**, composed once off the one `ComposeState` (seeding it on a new
## source or a new band): the herd's job draws from this answer. `dragging` reads the crew
## curve on the drag's rate limit instead of asking it at once.
func _hunt_reading(herd: Dictionary, dragging: bool) -> Dictionary:
    var herd_id := String(herd.get("id", ""))
    # The band the sheet DEFAULTS to: whoever already hunts this herd, else the shared ladder's answer.
    var resolved := _reads.band_working_source(func(candidate: Dictionary) -> bool:
        return _band_labor.has_hunt_row(candidate, herd_id))
    # When the selected herd changes, default the actor band to the resolved band (and re-seed
    # the compose count/floor from its staffing); otherwise preserve the picked band + count
    # across per-snapshot re-renders of the same herd.
    var source_changed := _compose.hunt_key() != herd_id
    if source_changed:
        _compose.begin_hunt_source(herd_id, int(resolved.get("entity", ComposeState.NO_BAND_ENTITY)))
        # **AND THE KIT, because the default is a fact about the ANIMAL now** — every render writes
        # the resolved id back onto the compose state, so a choice resolved on the last herd would
        # otherwise read as the player's own choice here and hide this herd's own default.
        _compose.reset_hunt_kit()
    # The actor is the band-picker selection; fall back to the resolved band if it has vanished.
    var band := _band_labor.player_band_by_entity(_compose.hunt_band())
    if band.is_empty():
        band = resolved
        _compose.set_hunt_band(int(band.get("entity", ComposeState.NO_BAND_ENTITY)))
    # **A COMPOSITION IS SEEDED FOR ONE BAND, so the ACTOR changing re-seeds it exactly as the SOURCE
    # changing does.** The picker's callback writes the band and rebuilds, so at this point the composed
    # band IS the picked one — and the crew, the floor and the build it carries are still the previous
    # band's row. Evaluated AFTER `band` resolves, or it would compare against the band being left.
    var band_entity := int(band.get("entity", ComposeState.NO_BAND_ENTITY))
    var fresh := source_changed or _compose.hunt_seeded_band() != band_entity
    # **AND A ROW THAT MOVES UNDER AN OPEN JOB IS ADOPTED** (`ComposeState.follow_row`). The reading is
    # the band's row, pending included, so a toggle pressed on the Work tab is what the job shows.
    var reading := hunt_row_reading(band, herd)
    var moved := _compose.follow_row(ComposeState.GROUP_HUNT, reading, band,
        _band_labor.has_hunt_row(band, herd_id), fresh, dragging)
    if fresh:
        # **THE MAX SEEDS FROM THE BAND'S ROW** (#871): the crew is the sim's, so the one number this
        # sheet composes is the player's Max (`0` = no Max), and a new source opens on no Max.
        _compose.seed_hunt(reading[ComposeState.ROW_MAX], reading[ComposeState.ROW_FLOOR],
            reading[ComposeState.ROW_IMPROVEMENT], reading[ComposeState.ROW_MOVE],
            reading[ComposeState.ROW_LEAVE])
    _compose.adopt_row(ComposeState.GROUP_HUNT, reading, moved)
    # The band's confirmed row on this herd - `{}` for a source it does not work yet. A WORKING source
    # states the crew the sim staffed; a new one states the client's forecast of it.
    var working_row := _band_labor.hunt_assignment_of(band, herd_id)
    var is_working := _band_labor.has_hunt_row(band, herd_id)
    # The effective (pending-aware) standing crew on this herd.
    var current := _band_labor.effective_hunt_workers(band, herd_id)
    # ⛔ **EVERY HERD IS AN ORDINARY HUNT, WHATEVER THE DISTANCE** (`docs/plan_civilization_steps.md`
    # §One work party). The sim posts a party past the apron on its own, so the sheet composes one
    # `assign_labor` for every herd and only ADDS what distance costs.
    #
    # The one threshold a caravan has is the PICKED band's `band_work_range`, measured wrap-aware from
    # that band's own tile — the band picker above drives every part of it.
    var herd_x := int(herd.get("x", -1))
    var herd_y := int(herd.get("y", -1))
    var past_apron := _reads.is_past_apron(band, herd_x, herd_y)
    # **THE HANDS THIS SHEET MAY SPEND** — idle plus the crew this band already has on this herd
    # (`HudBandLaborState.source_crew_pool_hunt`), which is the ceiling `assign_labor` is judged
    # against. Without the standing term a fully-allocated band capped at `0` and the player could
    # take a crew to nothing and never put it back.
    #
    # The build is a band-level role, so this is the take's ceiling alone.
    var assignable := _band_labor.source_crew_pool_hunt(band, herd_id)
    # The crew the FIRST pass prices the herd at (the carry tier is per equipped worker): the standing
    # crew where the band works it, else the most the Max and the pool allow. The staffed crew, once
    # struck from that pass's forecast, replaces it for every later reading.
    _hunt_priced_crew = current if is_working else _reads.first_pass_crew(assignable, _compose.hunt_max())
    # **THE KIT, RESOLVED HERE AND MOUNTED UNDER THE CREW ROW.** It is part of the question the sim is
    # asked, so every reading below is priced for it — the resolve leads and the ROW lands beside the
    # crew it describes.
    var kits := _band_labor.kits()
    var default_kit := _band_labor.default_kit_id(KitRoster.JOB_HUNT)
    # **THE HERD IS PASSED, so a kit this quarry cannot be worked with is never resolved onto.** A
    # trapping selection made against a warren must not survive into a Red Deer's sheet as the kit the
    # picker opens on — the offer test is asked at the FRESH tier, so the answer moves with the quarry
    # and never with the band's wear.
    var kit_id := KitRoster.resolve_selection(kits, KitRoster.JOB_HUNT, default_kit,
        _compose.hunt_kit_id(), herd, HudComposeVocab.BARE_FORECAST_PREFIX)
    _compose.set_hunt_kit_id(kit_id)
    # **THE MAX IS CLAMPED TO THE BAND'S WORKING-AGE PEOPLE** (#871) - before the preview, which asks at it.
    _compose.clamp_hunt_max(maxi(int(band.get("working_age", 0)), 0))
    var needs_hunt := _herd_is_migratory(herd) and _compose.hunt_move_with_herd()
    # **A SOURCE THE BAND DOES NOT WORK YET IS PRICED OFF THE SIM'S DRY RUN, not the idle pool**: the
    # command restaffs the whole band by Priority, taking hands from lower rows. A follow hunt musters
    # the whole band by its own rule, which the preview does not model - it asks nothing there.
    var preview_view: Dictionary = {}
    var leaves_kill := hunt_leaves_kill(band, herd_x, herd_y, _compose.hunt_floor(), needs_hunt)
    if not is_working and not needs_hunt:
        var preview_source := {"source_kind": ForecastQuery.WORK_PARTY_SOURCE_HUNT, "herd_id": herd_id}
        if leaves_kill:
            preview_source["leave_kill"] = true
        preview_view = _reads.staffing_preview_view(band, preview_source,
            "hunt:" + herd_id, kit_id, _compose.hunt_floor(), _compose.hunt_priority(),
            _compose.hunt_max(), JobReads.WORK_PARTY_LEAVE_KILL_SUFFIX if leaves_kill else "")
    # The curve is asked wide enough to cover the previewed crew, on the build AND the drag path.
    var curve_pool := _reads.preview_curve_pool(assignable, is_working, preview_view)
    # **THE SHEET'S OWN QUESTION — what each crew size actually BRINGS DOWN.** The sheet
    # lets the player move the stepper before committing, so the take has to be re-answered as they
    # move it, and the fight is not the client's to compute: composed here from the engagement and the
    # retreat alone it read 1.92 food against a Wild Aurochs' 0.84 at four hunters, with every yield
    # beside it over by the same 2.3×.
    #
    # **ONE ASK COVERS THE WHOLE STEPPER**, which is why the reply is a CURVE: it is keyed on the
    # band's pool rather than on the composed crew, so a `+` press reads a row out of an answer the
    # seam already holds instead of putting a fresh question on the socket.
    #
    # **THE FLOOR IS THE OTHER HALF OF THAT KEY, AND IT IS NOT COVERED BY ONE ASK.** The curve is
    # floor-dependent — every row is bounded by the room standing above the escapement floor — so this
    # ask answers for the COMMITTED floor and no other. A drag therefore re-asks as it moves
    # (`_drag_crew_take`, rate-limited); what is composed here is the job's opening state and the
    # state it returns to on release.
    var crew_take_view: Dictionary
    if dragging:
        _drag_crew_take(band, herd_id, kit_id, _compose.hunt_floor(), curve_pool)
        crew_take_view = _hunt_live_crew_view
    else:
        crew_take_view = crew_take_view(band, herd_id, kit_id, _compose.hunt_floor(), curve_pool)
    var crew_take: Array = (crew_take_view["answer"] as Dictionary).get("per_crew", [])
    # **THE LIVE PAIR STARTS WHERE THE REBUILD LEFT IT.** A rebuild ends whatever drag preceded it, so
    # the committed floor's answer is the live answer until a drag replaces it; every live host reads
    # these two rather than the locals above, which is what lets one refill serve both the build and
    # the drag.
    _hunt_live_crew_take = crew_take
    _hunt_live_crew_view = crew_take_view
    var composed_improvement := SourceForecast.build_verb(herd, HudComposeVocab.BARE_FORECAST_PREFIX,
            SourceForecast.SOURCE_KIND_HERD,
            _reads.declared_or_composed(_band_labor.pending_improvement_for(
                band, SourceForecast.LABOR_KIND_HUNT, herd_x, herd_y, herd_id),
                _compose.hunt_improvement()))
    if composed_improvement != _compose.hunt_improvement():
        _compose.set_hunt_improvement(composed_improvement)
    # **THE CURVE RIDES THE FORECAST, so the stepper's cap is a search of the same rows the take line
    # reads.** `max_useful_workers` was `take_workers` — reach the peak drop, carry it home — with no
    # fight in it, which is what printed `13 of 37 useful` on a herd whose 14th hunter was still
    # buying take.
    var forecast := hunt_forecast(herd, band, _compose.hunt_floor(), crew_take)
    # **THE REPLY'S ARMED COUNT RIDES ALONG SO THE GEAR-SHORT LINE CAN NAME THE SHORTAGE.** It changes no
    # cap - the curve has already resolved that. Absent (pending, failed) it reads as the unarmed pair.
    var crew_take_answer: Dictionary = crew_take_view["answer"]
    var cap := _reads.forecast_worker_cap(forecast, assignable)
    # **THE MAX IS CLAMPED TO THE BAND'S WORKING-AGE PEOPLE** (#871) - a Max past the band is meaningless.
    _compose.clamp_hunt_max(maxi(int(band.get("working_age", 0)), 0))
    # **THE CREW THE SIM WILL STAFF** (#871). Working: the snapshot row's own `workers`. New: the
    # client's forecast - the crew that reaches the floor (`cap`, which the sim's crew-take curve has
    # already bounded by the hands that can bring the animal down), held to the Max.
    var staffed_crew := _reads.previewed_crew(is_working, preview_view, _reads.staffed_crew_of(
        is_working and not needs_hunt, current, cap, _compose.hunt_max()))
    _hunt_priced_crew = staffed_crew
    # A managed herd's local crew are HERDERS/keepers (workersNeeded scales with the herd), not a hunt
    # party — so a pen needing several keepers doesn't read as a hunt-party bug (fix #6).
    var crew_label := HudComposeVocab.HERD_CREW_LABEL \
        if SourceForecast.is_managed_hunt_source(herd, composed_improvement) \
        else HudComposeVocab.HUNT_CREW_LABEL
    return {
        "herd": herd, "herd_id": herd_id, "band": band, "working_row": working_row,
        "is_working": is_working, "x": herd_x, "y": herd_y,
        "past_apron": past_apron, "assignable": assignable, "kits": kits,
        "default_kit": default_kit, "kit_id": kit_id, "needs_hunt": needs_hunt,
        "preview_view": preview_view, "leaves_kill": leaves_kill,
        "crew_take_view": crew_take_view, "crew_take": crew_take,
        "improvement": composed_improvement, "forecast": forecast, "cap": cap,
        "staffed_crew": staffed_crew, "crew_label": crew_label,
    }

## **GEAR SHORT, AND BARE HANDS CANNOT WOUND IT** (#871): the curve's plateau IS the armed count,
## so hands that would reach the floor but hold no weapon stay home. Only a NEW source says it - a
## working one states the crew the sim already struck. `""` otherwise.
func _hunt_gear_short_line(reading: Dictionary) -> String:
    if bool(reading["is_working"]):
        return ""
    var herd: Dictionary = reading["herd"]
    var band: Dictionary = reading["band"]
    var answer: Dictionary = (reading["crew_take_view"] as Dictionary)["answer"]
    var armed := int(answer.get(SourceForecast.CREW_TAKE_ARMED_KEY, SourceForecast.CREW_TAKE_NO_ARMED_CREW))
    var weapon := String(answer.get(SourceForecast.CREW_TAKE_WEAPON_KEY, ""))
    var staffed_crew: int = reading["staffed_crew"]
    # The gear-free reach is the CLOSED-FORM forecast's (no crew-take curve): the curve is priced with
    # the band's gear, so its plateau cannot say how many more hands the herd could use.
    var wanted := _reads.wanted_crew(hunt_forecast(herd, band, _compose.hunt_floor()), reading["assignable"],
        _compose.hunt_max())
    if not (SourceForecast.quarry_is_fought(herd, HudComposeVocab.BARE_FORECAST_PREFIX)
            and armed > SourceForecast.CREW_TAKE_NO_ARMED_CREW
            and weapon != "" and staffed_crew > 0 and staffed_crew == armed and wanted > staffed_crew):
        return ""
    return HudComposeVocab.HUNT_GEAR_SHORT_FORMAT % [staffed_crew, weapon,
        String(herd.get("species", HudComposeVocab.HUNT_GEAR_SHORT_FALLBACK_NOUN)), wanted - staffed_crew]

## **THE HANDS A NEED HUNT SENDS**: the MEAL-sized muster (`SourceForecast.hunt_need_crew`) for this
## herd's keeping class, capped at the useful crew and falling back to it when the band publishes no
## meal. NOT the idle-clamped cap: the muster draws on the band's other work too.
func _hunt_need_count(reading: Dictionary) -> int:
    var herd: Dictionary = reading["herd"]
    var band: Dictionary = reading["band"]
    var useful := SourceForecast.hunt_need_crew(Array(band.get("hunt_meals", [])),
        String(herd.get("keeping", "")), float(herd.get("food_per_animal", 0.0)), reading["crew_take"],
        SourceForecast.max_useful_workers(reading["forecast"]))
    return int(reading["cap"]) if useful == SourceForecast.MAX_USEFUL_UNBOUNDED else useful

## The fight's gate at the selected kit's attack against this animal (`SourceForecast.hunt_gate_model_at`).
## The remedy is chosen on the KIT, the refusal on the band's resolved attack.
func _hunt_gate(herd: Dictionary, band: Dictionary, kits: Array, kit_id: String) -> Dictionary:
    var selected_kit := KitRoster.kit_by_id(kits, kit_id)
    return SourceForecast.hunt_gate_model_at(KitRoster.effective_attack_against(
        kits, selected_kit, band,
        float(herd.get(KitRoster.QUARRY_BODY_MASS_KEY, 0.0))), herd,
        _reads.herd_label_for_id(String(herd.get("id", ""))), KitRoster.kit_arms_the_party(kits, selected_kit))

## **THE DEAL, AT THIS CREW**: the rung the readout quotes, its payoff off the crew curve, and the
## all-keepers note. Each empty where there is nothing to state.
func _hunt_deal(herd: Dictionary, improvement: String, staffed_crew: int, needs_hunt: bool) -> Dictionary:
    var rung := "" if needs_hunt else _reads.improvement_deal_rung(
        SourceForecast.LABOR_KIND_HUNT, herd, HudComposeVocab.BARE_FORECAST_PREFIX, improvement)
    # The deal is the crew curve's, at this crew: pending, refused, or no row for the crew → none.
    var payoff := "" if rung == "" else _hunt_curve_payoff_terms(herd, _hunt_live_crew_view,
        staffed_crew)
    var keeping := {}
    if payoff != "":
        var curve: Array = (_hunt_live_crew_view.get("answer", {}) as Dictionary).get("per_crew", [])
        keeping = _reads.next_rung_keeping_note(curve,
            SourceForecast.hunt_crew_take_row(curve, staffed_crew), staffed_crew,
            SourceForecast.HUNT_CREW_NEXT_RUNG_ANIMALS_KEY)
    return {"rung": rung, "payoff": payoff, "keeping": keeping}

## Whether the herd migrates — the only kind that accepts the `follow` token (the server refuses it on a
## herd that stays where it is). Read off the wire's `size_class` word.
func _herd_is_migratory(herd: Dictionary) -> bool:
    return String(herd.get("size_class", "")) == HudComposeVocab.SIZE_CLASS_MIGRATORY

## The land panel's `Hunt` / `Herders`: the herd's live dict, else the selected one.
func herd_compose_available(herd: Dictionary) -> bool:
    return _herd_compose_available(herd)

func herd_is_managed(herd: Dictionary) -> bool:
    return _herd_crew_noun(herd) == HudComposeVocab.HERD_CREW_LABEL

## Can this HERD offer a hunt/herding compose? Huntable, with a player band to staff it.
func _herd_compose_available(herd: Dictionary) -> bool:
    return bool(herd.get("huntable", false)) and not _reads.resolve_assign_band().is_empty()

## The LIVE herd dict for `herd_id`, or `fallback` when the selection has moved on.
##
## A closure must NEVER capture a herd dict: re-resolving through the selection model at CALL time is what
## makes the open path and the per-snapshot job path read the SAME dict. The id guard keeps a harness that
## stages a herd without touching the selection on its own dict.
func live_herd(herd_id: String, fallback: Dictionary) -> Dictionary:
    var live := _selection.herd()
    if live.is_empty() or String(live.get("id", "")) != herd_id:
        return fallback
    return live

## The crew noun the sheet's stepper uses for this herd — herders on a MANAGED (corralled/pastoral)
## herd, hunters on a wild one. Read by the drawer button too, so the two always agree.
##
## **It reads the IMPROVEMENT axis, never the stance** (issue #442). `is_managed_hunt_source`'s second
## argument is the composed improvement — its `== corral` clause is what makes a herd the player is
## penning read as managed before the pen exists — and handing it `hunt_policy()` made that clause
## permanently false (no stance is ever spelled `corral`), so the drawer button said "Assign hunters"
## while the sheet's own stepper beside it said "Herders".
func _herd_crew_noun(herd: Dictionary) -> String:
    return HudComposeVocab.HERD_CREW_LABEL \
        if SourceForecast.is_managed_hunt_source(herd, _herd_improvement_axis(herd)) \
        else HudComposeVocab.HUNT_CREW_LABEL

## The IMPROVEMENT axis **for this herd** — the composed value only while the compose state is keyed
## to it, else the band's own standing build on it.
##
## `_hunt_improvement` is ONE slot shared by every herd, and neither `begin_hunt_source` nor
## `reset_hunt_source` clears it, so it survives a source change. Reading it blind names the crew after
## whichever herd was composed LAST: tick Corral on a pen-ready herd, select a wild one, and its header
## read `ASSIGN HERDERS` over the stepper the SAME render labelled `Hunters` — the header/stepper
## disagreement `_herd_crew_noun` was written to remove, with the sides swapped. The stale read is not
## confined to the sheet either: the panel's column is named from the same call.
##
## Guarding on the KEY rather than clearing the slot is what keeps a same-source re-open honest: a box
## the player just ticked is still on this herd's compose, so it must survive. On a source change this
## answers with what the re-seed writes (`improvement_for_hunt` on the resolved band).
func _herd_improvement_axis(herd: Dictionary) -> String:
    var herd_id := String(herd.get("id", ""))
    if _compose.hunt_key() == herd_id:
        return _compose.hunt_improvement()
    return _band_labor.improvement_for_hunt(_reads.resolve_assign_band(), herd_id)

## **THE CREW-TAKE QUESTION, COMPOSED AND ASKED** — one
## place so the ask and the read cannot describe two different herds.
##
## **`max_workers` IS THE KEY'S CREW TERM, NOT THE COMPOSED CREW.** The reply is one row per crew from
## 1 to that cap, so the whole stepper is answered by one round trip and stepping it asks nothing
## new — see `ForecastQuery.key_of`. It is the band's own pool (`source_crew_pool_hunt`), which is
## also the ceiling the stepper is clamped to, so no reachable crew is off the end of the curve.
##
## **A CREW OF 0 IS STILL ASKED**, unlike the raid: the sheet is composing a curve rather than one
## party, the stepper is about to be filled from it, and a pool of zero is what answers nothing.
##
## **AND IT READS `view_exact`, FOR THE SAME REASON THE DRAG DOES.** The stale window is a bargain
## struck for a control whose motion is one tick of a stepper; the two terms of THIS key are the kit
## and the FLOOR, and neither is a tick — a different floor is a different room, a different kit a
## different fight. Read through `view`, the `ask` three lines above stamps `asked_key` with the very
## key being read back, so the seam answers `STATE_READY` carrying the PREVIOUS floor's curve: the
## release of a drag onto a floor the 120 ms rate limit never asked composed the take, the band, the
## cadence, the yields and the binding-limit sentence out of the floor the player had already left,
## with `take_state_host` hidden and nothing on the sheet saying so. Worse, `arm_hunt_autofill` then
## filled the stepper from that plateau and the real reply's `clamp_hunt_max` can only LOWER it, so
## a floor dragged down left a permanently under-staffed party.
##
## An answer stands only for the key it was asked at; anything else is `STATE_PENDING`. The key carries
## the pool, not the composed crew. The herd's state is part of the question.
func _hunt_curve_herd_terms(herd_id: String) -> String:
    var herd := live_herd(herd_id, _band_labor.find_world_herd(herd_id))
    return ":%s:%f:%f:follow=%s" % [
        String(herd.get(SourceForecast.FORECAST_CURRENT_RUNG_KEY, "")),
        RungQuotes.domestication_progress(herd), float(herd.get("biomass", 0.0)),
        str(_hunt_curve_follows(herd_id))]

## **HUNTING BY NEED ASKS A DIFFERENT QUESTION** (#798): ticked on a migratory herd, the curve is priced
## over the gear the band's whole muster brings (donors lend their kits) rather than the idle crew's,
## so the ask carries `follow = true` and the key carries it too — a non-follow curve must never answer
## the follow sheet (nor the reverse). Same predicate as the sheet's `needs_hunt`.
func _hunt_curve_follows(herd_id: String) -> bool:
    var herd := live_herd(herd_id, _band_labor.find_world_herd(herd_id))
    return _herd_is_migratory(herd) and _compose.hunt_move_with_herd()

## The ask's `max_workers` ceiling: the band's whole working-age workforce when following (the server
## clamps it to the musterable pool), else the caller's own pool. Run through `crew_take_workers`.
func _hunt_curve_cap(band: Dictionary, herd_id: String, pool: int) -> int:
    if _hunt_curve_follows(herd_id):
        return _reads.crew_take_workers(maxi(int(band.get("working_age", 0)), 0))
    return _reads.crew_take_workers(pool)

## The hunt crew-take ask payload, one spelling for the build and drag paths. `follow` is present only
## when true, so an unticked ask is byte-identical to the pre-#798 one.
func _hunt_crew_take_params(band: Dictionary, band_id: int, herd_id: String, kit_id: String,
        floor: float, workers: int) -> Dictionary:
    var params := {
        "faction_id": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
        "band_id": band_id,
        "herd_id": herd_id,
        "kit_id": kit_id,
        "floor": floor,
        "max_workers": workers,
    }
    if _hunt_curve_follows(herd_id):
        params["follow"] = true
    return params

func crew_take_view(band: Dictionary, herd_id: String, kit_id: String, floor: float,
        max_workers: int) -> Dictionary:
    if _forecast_query == null:
        return {"state": ForecastQuery.STATE_PENDING, "answer": {}, "error": ""}
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    var workers := _hunt_curve_cap(band, herd_id, max_workers)
    # **NO HANDS TO PRICE ASKS NOTHING AND IS NOT WAITING ON ANYTHING** - an answered, EMPTY curve (the
    # deposit job's rule): `PENDING` here read the "Costing..." line forever over a question never put.
    if workers <= 0:
        return {"state": ForecastQuery.STATE_READY, "answer": {}, "error": ""}
    var subject := ForecastQuery.subject_of(ForecastQuery.KIND_HUNT_CREW_TAKE, band_id, herd_id)
    var key := ForecastQuery.key_of(subject, kit_id, workers, floor, band,
        _band_labor.kits()) + _hunt_curve_herd_terms(herd_id)
    if workers > 0 and band_id != HudConst.NO_BAND_ID and herd_id != "":
        _forecast_query.ask(ForecastQuery.KIND_HUNT_CREW_TAKE, subject, key,
            _hunt_crew_take_params(band, band_id, herd_id, kit_id, floor, workers))
    return _forecast_query.view_exact(subject, key)

## **THE SAME QUESTION, PUT WHILE THE FLOOR IS STILL MOVING** — and the reason it has to be put at all
## is that the curve is FLOOR-DEPENDENT: every row is bounded by the room standing above the
## escapement floor, so rows asked at the floor the drag started from describe a herd the player has
## already dialled past. `ForecastQuery.key_of` carries the floor, so a new floor is a new key and
## therefore a new question; what was missing was anyone asking it before the release.
##
## **THE CLIENT MAY NOT PATCH THE GAP ITSELF, and that is why the sheet waits instead.** The room
## clamps the ENGAGEMENT, before the retreat and before the fight (`fauna::resolve_hunt_engagement`),
## so a floor-shifted row cannot be recovered from a row in hand by scaling it — recomposing it means
## re-fighting the fight, which is the whole thing this channel exists to stop the client doing.
##
## **RATE-LIMITED, NOT DEBOUNCED** — see `HudComposeVocab.HUNT_CREW_TAKE_DRAG_ASK_INTERVAL_MSEC` for
## why the leading edge is the right one to keep and why the trailing edge needs no timer. The clock
## is charged only when a question actually goes out: a motion landing back on a floor already asked
## is one the seam would drop as a duplicate, and spending the budget on it would delay the next floor
## that is genuinely new.
##
## Writes the live pair the drag's hosts read; it never returns anything, because the refill that
## follows it reads those members and not a value threaded through the closure.
func _drag_crew_take(band: Dictionary, herd_id: String, kit_id: String, floor: float,
        max_workers: int) -> void:
    if _forecast_query == null:
        return
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    # **THE SAME CLAMP THE BUILD PATH APPLIES, and it must be the same one** — see
    # `crew_take_workers`: the crew term is half the key, so two paths clamping differently would ask
    # under one key and read back under another.
    var workers := _hunt_curve_cap(band, herd_id, max_workers)
    if workers <= 0:
        _hunt_live_crew_view = {"state": ForecastQuery.STATE_READY, "answer": {}, "error": ""}
        _hunt_live_crew_take = []
        return
    var subject := ForecastQuery.subject_of(ForecastQuery.KIND_HUNT_CREW_TAKE, band_id, herd_id)
    var key := ForecastQuery.key_of(subject, kit_id, workers, floor, band,
        _band_labor.kits()) + _hunt_curve_herd_terms(herd_id)
    var now := Time.get_ticks_msec()
    if key != _reads.crew_take_drag_asked_key \
            and now - _reads.crew_take_drag_asked_at_msec \
                >= HudComposeVocab.HUNT_CREW_TAKE_DRAG_ASK_INTERVAL_MSEC \
            and workers > 0 and band_id != HudConst.NO_BAND_ID and herd_id != "":
        _reads.crew_take_drag_asked_key = key
        _reads.crew_take_drag_asked_at_msec = now
        _forecast_query.ask(ForecastQuery.KIND_HUNT_CREW_TAKE, subject, key,
            _hunt_crew_take_params(band, band_id, herd_id, kit_id, floor, workers))
    # **READ EXACTLY, whether or not this motion asked.** A suppressed motion is still a floor the
    # sheet has no answer for, and the answer it does hold is the previous floor's — so the take line
    # says it is waiting rather than quoting a take for a floor the player has left. See
    # `ForecastQuery.view_exact`.
    _hunt_live_crew_view = _forecast_query.view_exact(subject, key)
    _hunt_live_crew_take = (_hunt_live_crew_view["answer"] as Dictionary).get("per_crew", [])

## …and a herd's: what the hover says of the hunt or herding on it. `{}` where no band holds a row.
func herd_standing_facts(herd_id: String) -> Dictionary:
    var standing := _reads.standing_assignment(SourceForecast.LABOR_KIND_HUNT, -1, -1, herd_id)
    if standing.is_empty():
        return {}
    var noun := HudComposeVocab.HERD_CREW_LABEL \
        if herd_is_managed(_band_labor.find_world_herd(herd_id)) else HudComposeVocab.HUNT_CREW_LABEL
    return _reads.door_facts_of(_reads.standing_summary_model(standing, SourceForecast.LABOR_KIND_HUNT, noun.to_lower()))

## **EVERYTHING ONE HERD'S JOB SHOWS**: `_hunt_reading` with the chart, the far party, the
## band's order and the herd's work row beside it. `{}` where the herd cannot be hunted or herded.
func herd_facts(herd_id: String, dragging: bool = false) -> Dictionary:
    var herd := live_herd(herd_id, _band_labor.find_world_herd(herd_id))
    if herd.is_empty() or not _herd_compose_available(herd):
        return {}
    var facts := _hunt_reading(herd, dragging)
    var band: Dictionary = facts["band"]
    var x: int = facts["x"]
    var y: int = facts["y"]
    var floor_value := _compose.hunt_floor()
    var staffed_crew: int = facts["staffed_crew"]
    var chart := SourceForecast.floor_chart_model(hunt_priced_herd(herd, band),
        SourceForecast.SOURCE_KIND_HERD, HudComposeVocab.BARE_FORECAST_PREFIX, floor_value,
        staffed_crew, SourceForecast.rung_lesson_known(SourceForecast.SOURCE_KIND_HERD, herd,
            HudComposeVocab.BARE_FORECAST_PREFIX, _reads.player_knowledge()),
        _hunt_live_crew_take, SourceForecast.WHOLE_CREW_TAKES, _reads.player_knowledge())
    _reads.last_chart_model = chart
    var party_view := {}
    if bool(facts["past_apron"]) and not bool(facts["needs_hunt"]):
        party_view = _reads.work_party_view(band, ForecastQuery.WORK_PARTY_SOURCE_HUNT, herd_id, x, y, [],
            facts["kit_id"], staffed_crew, floor_value, "", facts["leaves_kill"])
    var order_info: Dictionary = {}
    if _orders != null and not band.is_empty():
        order_info = _orders.order_for_source(band, SourceForecast.LABOR_KIND_HUNT, x, y, herd_id)
    var chief_owned := bool(order_info.get("chief_owned", false))
    facts.merge({
        "subject_key": herd_id, "floor": floor_value, "chart": chart, "party_view": party_view,
        "order_info": order_info, "row_is_chiefs": chief_owned, "chief_owned": chief_owned,
        "max": _compose.hunt_max(), "priority": _compose.hunt_priority(),
        "move_camp": bool(facts["needs_hunt"]), "migratory": _herd_is_migratory(herd),
        "managed": herd_is_managed(herd), "enclosed": RungQuotes.is_enclosed(herd),
        "tile": Vector2i(x, y), "has_row": not (facts["working_row"] as Dictionary).is_empty(),
    })
    facts["gear_short"] = "" if bool(facts["needs_hunt"]) else _hunt_gear_short_line(facts)
    facts["useful"] = _hunt_need_count(facts) if bool(facts["needs_hunt"]) else 0
    facts["gate"] = {}
    if SourceForecast.is_fought(float(herd.get(HudComposeVocab.BARE_FORECAST_PREFIX
            + SourceForecast.FORECAST_ENGAGE_RATE_KEY, SourceForecast.NO_ENGAGEMENT_STAGE)),
            RungQuotes.is_enclosed(herd)):
        var gate := _hunt_gate(herd, band, facts["kits"], facts["kit_id"])
        if bool(gate["blocked"]):
            facts["gate"] = gate
    facts["deal"] = _hunt_deal(herd, facts["improvement"], staffed_crew, facts["needs_hunt"])
    return facts

## Each preset's take, for its hover.
func herd_floor_hovers(facts: Dictionary) -> Dictionary:
    var out := {}
    var takes := _hunt_floor_takes(facts["herd"], facts["band"], facts["improvement"])
    for preset in takes:
        var pair: Dictionary = takes[preset]
        out[preset] = HudFormat.join_tooltip_lines([String(pair.get("full", "")),
            String(pair.get("note", ""))])
    return out

## The take this crew brings next turn as `hunt_yield_model` rows (`model`, at the herd), and with the
## caravan's home rate and the leave-the-kill term on it (`home`).
func herd_yield(facts: Dictionary) -> Dictionary:
    var chart: Dictionary = facts["chart"]
    var known := bool(chart.get("known", false))
    var floor_value: float = _reads.live_floor(chart) if known else float(facts["floor"])
    var model := hunt_yield_model(facts["band"], facts["herd"], floor_value, facts["staffed_crew"],
        facts["improvement"], _reads.live_reaches(chart) if known else false, _hunt_live_crew_take)
    var home := _with_leave_kill(_reads.with_home_rate(model, facts["party_view"],
        SourceForecast.YIELD_ACCOUNT_FOOD, true, SourceForecast.LABOR_KIND_HUNT), facts["party_view"],
        facts["band"], facts["herd"], floor_value)
    return {"model": model, "home": home}
