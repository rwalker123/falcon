use super::*;
use crate::belief::{BeliefRegistry, NO_BELIEF};
use crate::belief_config::BeliefConfigHandle;
use crate::components::{CohesionReading, FertilityFactors};
use crate::culture::{CultureOwner, CultureTraitAxis, CULTURE_TRAIT_SPAN};
use crate::demographics_config::{
    DemographicsBirths, DemographicsTemperatureTail, DemographicsTrend,
};

/// A cohort's age brackets + food larder at the start of a demographic turn.
#[derive(Debug, Clone, Copy)]
struct DemographicState {
    children: Scalar,
    working: Scalar,
    elders: Scalar,
    food_store: Scalar,
    /// **Working-age people this band is feeding who are not in its brackets** — the stationed
    /// parties it sent out (`ExpeditionMission::Station`). They eat at the working-age ration out of
    /// this band's larder as part of its ordinary meal, so they join the meal's demand and nothing
    /// else: they bear no children, age no further and die of nothing here. Zero for a band with
    /// no such party.
    party_working: Scalar,
    /// **Food in the stores this band owns within reach** (#709), counted into the fertility
    /// `reserve` factor only: the meal already drew what it needs from them
    /// (`fixed_store::draw_from_stores`), so they feed the cushion and nothing else.
    reachable_store_food: Scalar,
}

/// One turn's food demand for the given age brackets: per-capita draw × weighted mouths
/// (dependents eat less than a working adult). Shared by consumption and the campaign-start
/// larder seeding so they can never drift apart.
pub(crate) fn food_demand(
    children: Scalar,
    working: Scalar,
    elders: Scalar,
    consumption: &DemographicsConsumption,
) -> Scalar {
    let weighted_mouths = children * scalar_from_f32(consumption.child_factor)
        + working * scalar_from_f32(consumption.working_factor)
        + elders * scalar_from_f32(consumption.elder_factor);
    scalar_from_f32(consumption.per_capita_draw) * weighted_mouths
}

/// The starvation half of a bracket's per-turn death fraction: it scales with the food
/// `deficit_fraction` and the bracket's vulnerability but is **never allowed to exceed the deficit
/// itself** — a 10% food shortfall impacts at most 10% of the bracket.
fn starvation_fraction(
    deficit_fraction: Scalar,
    starvation_rate: Scalar,
    vulnerability: f32,
) -> Scalar {
    min(
        deficit_fraction * starvation_rate * scalar_from_f32(vulnerability),
        deficit_fraction,
    )
}

/// The temperature tail a tile falls outside into: its config block, how far past that tail's onset
/// the tile sits, and the [`DeathCause`] a death from it is reported as.
struct ActiveTemperatureTail<'a> {
    tail: &'a DemographicsTemperatureTail,
    /// Degrees past this tail's onset — always positive, whichever side it is.
    excess: Scalar,
    /// ⛔ **The one place the side of the survivable band is decided.** Both tails produce a bare
    /// fraction and nothing downstream can tell them apart, so the cause travels *with* the tail
    /// rather than being re-derived from the temperature by whoever needs it.
    cause: DeathCause,
}

/// Which temperature tail a tile falls in, and how many degrees past that tail's onset it sits.
/// `None` inside the survivable band, which is the common case and costs nothing.
///
/// The two onsets are wholly independent rather than a symmetric tolerance around an ambient: with a
/// tolerance the heat onset was forced to mirror the cold one about 18 °, which put heat death at a
/// warm summer day. On today's maps the heat arm is unreachable (worldgen tops out near 31 °,
/// `heat.onset_temp` is 40 °) — dormant by design, not dead code: both tails are calibrated to the
/// range issue #622 opens up (±57 °), not to the one the generator produces today.
fn active_temperature_tail(
    temperature: Scalar,
    demo: &DemographicsConfig,
) -> Option<ActiveTemperatureTail<'_>> {
    let cold_onset = scalar_from_f32(demo.cold.onset_temp);
    let heat_onset = scalar_from_f32(demo.heat.onset_temp);
    if temperature < cold_onset {
        Some(ActiveTemperatureTail {
            tail: &demo.cold,
            excess: cold_onset - temperature,
            cause: DeathCause::Cold,
        })
    } else if temperature > heat_onset {
        Some(ActiveTemperatureTail {
            tail: &demo.heat,
            excess: temperature - heat_onset,
            cause: DeathCause::Heat,
        })
    } else {
        None
    }
}

/// The temperature half of a bracket's per-turn death fraction: the degrees past the active tail's
/// onset, priced per degree by that tail and weighted by the bracket's own vulnerability. A separate,
/// non-food mortality — it kills on a full larder.
///
/// ⛔ **The cap bounds the TILE's base rate and is applied BEFORE the bracket multiplier** — see
/// [`DemographicsTemperatureTail::max_mortality`]. Clamping after the multiplier makes the brackets
/// converge on one number in the coldest part of the range, which is exactly where the age ordering
/// is supposed to bite. Capping the base rate keeps elders above children above workers at every
/// temperature, with no special-casing anywhere.
fn temperature_fraction(
    active: Option<&ActiveTemperatureTail<'_>>,
    vulnerability: fn(&DemographicsTemperatureTail) -> f32,
) -> Scalar {
    let Some(active) = active else {
        return scalar_zero();
    };
    let base = min(
        active.excess * scalar_from_f32(active.tail.mortality_scale),
        scalar_from_f32(active.tail.max_mortality),
    );
    base * scalar_from_f32(vulnerability(active.tail))
}

/// Combined per-turn death fraction for one age bracket: the **larger** of its starvation and cold
/// terms, never their sum. You can only die once — adding them counted the same person twice — and
/// the maximum is also what makes [`dominant_death_cause`]'s attribution honest, since the losing
/// term now contributes exactly nothing to the deaths it is not credited with.
///
/// **No `min(.., 1.0)` guard, deliberately**: `starvation_fraction` is bounded by
/// `deficit_fraction`, itself a share of demand and so ≤ 1, and [`temperature_fraction`] by its
/// tail's `max_mortality × <bracket>_vulnerability`, asserted ≤ 1 in `demographics_config`. The
/// maximum of two numbers ≤ 1 is ≤ 1, so a clamp here would be a branch that can never fire. It
/// could under the old sum.
fn death_fraction(starvation: Scalar, cold: Scalar) -> Scalar {
    max(starvation, cold)
}

/// Which term did most of this bracket's killing. The terms are compared as **per-capita
/// fractions**, which is the only form in which they are commensurable — each is the share of the
/// bracket that term removes this turn. Ties go to [`DeathCause::Hunger`] — a band starving *and*
/// freezing is a food problem the player can act on.
///
/// `temperature_cause` is the active tail's own cause — [`DeathCause::Cold`] below the cold onset,
/// [`DeathCause::Heat`] above the heat one — and is `None` exactly when `temperature` is zero,
/// inside the survivable band. It is threaded in rather than re-derived so that which side of the
/// band a tile sits on is decided once, in [`active_temperature_tail`].
///
/// `age` is the flat `elder_mortality_rate`, and is `0` for every bracket but the elders: children
/// and workers have no old-age term at all. It is passed rather than looked up so this stays the
/// one place a cause is decided.
///
/// Resolved on the turn the deaths happen, because nothing afterwards can answer it: the post-turn
/// brackets carry no record of which term emptied them.
fn dominant_death_cause(
    starvation: Scalar,
    temperature: Scalar,
    temperature_cause: Option<DeathCause>,
    age: Scalar,
) -> DeathCause {
    let mut cause = DeathCause::Hunger;
    let mut worst = starvation;
    if let Some(temperature_cause) = temperature_cause {
        if temperature > worst {
            cause = temperature_cause;
            worst = temperature;
        }
    }
    if age > worst {
        cause = DeathCause::Age;
    }
    cause
}

/// A band's per-turn food **flow**, as of last turn's resolution — the input to the `trend`
/// fertility factor. Read off `LaborAllocation`, which resolves *after* `simulate_population`, so
/// the values are one turn stale by construction. That is correct: fertility should respond to the
/// trend a band has been living, not to a single turn's haul.
#[derive(Debug, Clone, Copy)]
pub(crate) struct FoodFlow {
    /// Σ per-source [`SourceYield::realized`] — the **steady**, forward-projected food/turn, not the
    /// lumpy `actual`. A big-game hunt pays zero for six turns then spikes; fertility must not
    /// sawtooth with whole-animal timing.
    pub steady_income: Scalar,
    // **RETIRED: `pen_feed_upkeep`** — what the band's pens ate, subtracted here so `net_flow` was the
    // negation of the `turnsOfFood` runway's net drain. A pen eats grass and hay now, so it takes
    // nothing off the larder and cannot depress the flow the *people's* fertility reads. Both
    // readouts lost the same term, so the two still cannot disagree.
}

/// One turn of [`advance_demographics`]: the resolved bracket/larder state **plus the fertility
/// factors that produced its births**. The factors are returned rather than recomputed at capture
/// deliberately — they are resolved from the turn's *opening* brackets and *pre-meal* larder, so a
/// re-derivation on the post-turn state would report numbers that never drove a birth.
struct DemographicOutcome {
    pub state: DemographicState,
    /// **What the people had to eat this turn** — the `food_demand` this call computed on the
    /// opening brackets, published as `PopulationCohort::last_food_need`. Returned rather than
    /// re-derived by the caller, so need and the meal it was measured against are one number.
    pub need: Scalar,
    pub fertility: FertilityFactors,
    pub flows: DemographicFlows,
}

/// The per-turn **flows** the bracket update is made of, returned instead of discarded.
///
/// `advance_demographics` applies births, maturation and the death terms and hands back only the
/// resulting brackets, so a band that lost two elders to cold and gained a child looks exactly like
/// a band that did neither — the demographic events the player reads are precisely these numbers.
/// Each is a `Scalar` because a band of thirty earns fractions of a person per turn; the whole
/// people are extracted by [`DemographicFlowAccumulator`], not here.
///
/// **Every term that removes a person from a bracket is here.** A death the model resolves but does
/// not route through this struct is a person the game never mentions losing — which is exactly what
/// `elder_mortality` was until it joined `elder_deaths`. `demographic_events`' ledger guard is what
/// makes that class of omission fail rather than ship: it closes over births, deaths, migration and
/// the carries, so an unrouted term shows up as residue no per-case assertion would catch.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
struct DemographicFlows {
    pub births: Scalar,
    pub maturations: Scalar,
    /// Working→elder transitions. The one flow here that **moves** a person rather than adding or
    /// removing one, so it is outside the ledger's head-count identity — but it is carried and
    /// reported like the rest, because a band whose workforce quietly drains into the elder bracket
    /// is the same silent transition `maturations` already fixed at the young end.
    pub agings: Scalar,
    pub child_deaths: Scalar,
    pub working_deaths: Scalar,
    /// Starvation + cold **plus** the flat old-age term (`elder_mortality_rate`). One number,
    /// because they are one thing to the player: elders the band lost this turn. Which of them did
    /// the most killing is `elder_death_cause`'s job, not a second flow's.
    pub elder_deaths: Scalar,
    /// The dominant cause behind each bracket's deaths **this turn**, meaningful only where the
    /// matching flow is positive.
    pub child_death_cause: DeathCause,
    pub working_death_cause: DeathCause,
    pub elder_death_cause: DeathCause,
}

impl DemographicFlows {
    /// Every death this turn across the three brackets — the fractional head-count the band lost.
    fn total_deaths(&self) -> Scalar {
        self.child_deaths + self.working_deaths + self.elder_deaths
    }
}

/// The **flow** fertility factor. `None` flow means *not projected* — a band with no
/// `LaborAllocation` at all, or one whose `last_yields` no turn has written yet — and must read as
/// **no data → neutral**, never as zero income. Reading absent telemetry as a famine would suppress
/// births on a band that simply has not been resolved yet; this is the same trap already documented
/// for the arrivals schedule in `larder_runway_turns`.
fn trend_factor(flow: Option<FoodFlow>, demand: Scalar, cfg: &DemographicsTrend) -> Scalar {
    let Some(flow) = flow else {
        return scalar_one();
    };
    if demand <= scalar_zero() {
        return scalar_one();
    }
    let net_ratio = (flow.steady_income - demand) / demand;
    // A saturation of 0 would divide by zero; treat it as "any excursion is already full scale".
    let ramp = |excursion: Scalar, saturation: f32| {
        let saturation = scalar_from_f32(saturation);
        if saturation > scalar_zero() {
            min(excursion / saturation, scalar_one())
        } else {
            scalar_one()
        }
    };
    if net_ratio >= scalar_zero() {
        scalar_one() + scalar_from_f32(cfg.surplus_gain) * ramp(net_ratio, cfg.surplus_saturation)
    } else {
        // `net_ratio` is bounded below by `-1` only while income cannot go negative, which is not a
        // guarantee this expression makes for callers. What caps the penalty is `ramp`'s own
        // `min(.., 1)`, never a floor on income: do not remove that clamp. The `max(.., 0)` below is
        // belt-and-braces against a config with `deficit_penalty > 1`.
        max(
            scalar_one()
                - scalar_from_f32(cfg.deficit_penalty) * ramp(-net_ratio, cfg.deficit_saturation),
            scalar_zero(),
        )
    }
}

/// Resolve the three food fertility factors for a cohort's food position. Pure and shared by the
/// birth path and its tests so the model has exactly one definition. The fourth factor, `ceiling`,
/// is not a fact about food: it is read here as `1` — the would-be reading, before the breeding
/// population's room is known — and [`advance_demographics`] sets it from the pre-pass.
fn fertility_factors(
    demand: Scalar,
    consumed: Scalar,
    larder_after_meal: Scalar,
    flow: Option<FoodFlow>,
    births: &DemographicsBirths,
) -> FertilityFactors {
    let has_demand = demand > scalar_zero();
    let hunger = if has_demand {
        consumed / demand
    } else {
        scalar_one()
    };
    let reserve_turns = if has_demand {
        larder_after_meal / demand
    } else {
        scalar_zero()
    };
    let saturation = scalar_from_f32(births.reserve.saturation_turns);
    let reserve_ramp = if saturation > scalar_zero() {
        min(reserve_turns / saturation, scalar_one())
    } else {
        scalar_one()
    };
    FertilityFactors {
        hunger,
        reserve: scalar_one() + scalar_from_f32(births.reserve.bonus) * reserve_ramp,
        trend: trend_factor(flow, demand, &births.trend),
        ceiling: scalar_one(),
    }
}

/// **The meal and the would-be births for one cohort's opening state** — everything
/// [`advance_demographics`] resolves before the ceiling, returned by one pure function so the
/// ceiling pre-pass in [`simulate_population`] and the real resolve read the same numbers and can
/// never diverge.
#[derive(Debug, Clone, Copy)]
struct MealAndBirths {
    /// One turn's `food_demand` on the opening brackets.
    demand: Scalar,
    /// `min(demand, larder)` — what the people ate.
    consumed: Scalar,
    /// The larder after the meal.
    remaining_food: Scalar,
    /// The three food factors, with `ceiling` at `1`.
    factors: FertilityFactors,
    /// `working × birth_rate × hunger × reserve × trend` — the births this turn before the breeding
    /// ceiling.
    would_be_births: Scalar,
}

/// The share of the meal's `demand` the band went without (`0` when it needs nothing). The one
/// definition of the starvation deficit, read by the deaths in [`advance_demographics`] and by the
/// leadership morale term, which prices the same hunger the people die of.
fn deficit_fraction_of(demand: Scalar, consumed: Scalar) -> Scalar {
    if demand > scalar_zero() {
        (demand - consumed) / demand // consumed <= demand, so >= 0
    } else {
        scalar_zero()
    }
}

/// The starvation deficit of a cohort's opening state: the larder against the meal's demand. Exactly
/// what [`advance_demographics`] will resolve for the same state.
fn meal_deficit_fraction(state: &DemographicState, demo: &DemographicsConfig) -> Scalar {
    let demand = food_demand(
        state.children,
        state.working + state.party_working,
        state.elders,
        &demo.consumption,
    );
    deficit_fraction_of(demand, min(demand, state.food_store))
}

/// Resolve [`MealAndBirths`] for a cohort's opening state. See [`advance_demographics`] for the
/// model; this is its first and third steps without the deaths.
fn meal_and_births(
    state: &DemographicState,
    flow: Option<FoodFlow>,
    demo: &DemographicsConfig,
) -> MealAndBirths {
    let demand = food_demand(
        state.children,
        state.working + state.party_working,
        state.elders,
        &demo.consumption,
    );
    let consumed = min(demand, state.food_store);
    let remaining_food = state.food_store - consumed;
    let births_cfg = &demo.births;
    // The cushion counts the stores in reach beside the larder (#709).
    let factors = fertility_factors(
        demand,
        consumed,
        remaining_food + state.reachable_store_food,
        flow,
        births_cfg,
    );
    let fertility = scalar_from_f32(births_cfg.birth_rate) * factors.food_multiplier();
    MealAndBirths {
        demand,
        consumed,
        remaining_food,
        factors,
        would_be_births: state.working * fertility,
    }
}

/// **The breeding ceiling's fertility factor** (issue #688) — the share of a breeding population's
/// would-be births its headroom has room for: `1` when every birth fits (or nobody would be born),
/// `headroom / Σ would-be births` when they do not, `0` at or above the ceiling. Every band in the
/// population takes the same factor, so the room is shared in proportion to who would have borne
/// the children.
///
/// Fixed-point division and multiplication both truncate toward zero, so `Σ (births_i × factor)`
/// never exceeds `headroom`: the ceiling holds exactly, with no epsilon.
pub(crate) fn ceiling_factor(headroom: Scalar, would_be_births: Scalar) -> Scalar {
    if would_be_births <= headroom || would_be_births <= scalar_zero() {
        return scalar_one();
    }
    max(headroom, scalar_zero()) / would_be_births
}

/// **A breeding population's factor, threshold included** — `1` when its people breeds freely
/// (`ceiling` is `None`: the people is in `lineage::FreeBreedingPeoples`), else
/// [`ceiling_factor`] of the headroom `max(0, ceiling − opening)` against the would-be births.
pub(crate) fn breeding_factor(
    ceiling: Option<u32>,
    opening: Scalar,
    would_be_births: Scalar,
) -> Scalar {
    let Some(people) = ceiling else {
        return scalar_one();
    };
    let headroom = max(scalar_from_u32(people) - opening, scalar_zero());
    ceiling_factor(headroom, would_be_births)
}

/// **Which breeding population a band belongs to this turn** — the lowest `BandId` of its
/// tie-joined group (`lineage::tie_joined_groups`), or the band alone when it has no `BandId`.
/// Ordered so the pre-pass can key a `BTreeMap` on it: the sim is seeded and its walks are in a
/// stated order.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum BreedingGroup {
    Tied(BandId),
    Alone(Entity),
}

/// One breeding population's pre-pass totals: the union of its members' OWN founding lines, their
/// opening head-count and the births they would have this turn with no ceiling. The lines are a
/// SET, so a line two members share (a split that could not partition its last one) counts once.
///
/// **It belongs to one people.** A tie-joined group is one people by construction, so a line's
/// holders are counted per `faction`. Other peoples' in-touch bands add their own lines on top
/// (`foreign`), counted whole.
#[derive(Debug)]
struct BreedingTally {
    faction: FactionId,
    /// The group's bands in `BandId` order: `(entity, band id or 0, own line count)`.
    members: Vec<(Entity, u64, u32)>,
    lines: BTreeSet<crate::lineage::LineId>,
    /// Every OTHER people's in-touch bands' own lines, by that people.
    foreign: BTreeMap<FactionId, BTreeSet<crate::lineage::LineId>>,
    opening: Scalar,
    would_be_births: Scalar,
}

/// One breeding population's resolved ceiling: the people it can hold (`None` once its people
/// breeds freely), and the factor every member's births are multiplied by this turn. `members` and
/// `peoples` are the rows the wire publishes beside it.
#[derive(Debug, Clone)]
struct BreedingCeiling {
    people: Option<u32>,
    factor: Scalar,
    members: Vec<crate::lineage::BreedingMember>,
    peoples: Vec<crate::lineage::BreedingPeople>,
}

/// Read a band's food flow off last turn's labor telemetry, distinguishing **no data** from a
/// genuine zero. An empty `LaborAllocation::last_yields` is ambiguous, and the two readings are
/// opposite:
///
/// - **no `LaborAllocation`**, or **assignments staffed but `last_yields` empty** (telemetry no
///   `advance_labor_allocation` has written yet) → `None`, *not projected*. The trend factor stays
///   neutral; reading this as zero income would suppress births on a band that has not resolved yet.
/// - **`assignments` empty** → `Some` with zero income. An idle band really does produce nothing,
///   and that emptiness is a fact about the band, not missing telemetry.
fn band_food_flow(labor: Option<&LaborAllocation>) -> Option<FoodFlow> {
    let labor = labor?;
    if labor.last_yields.is_empty() && !labor.assignments.is_empty() {
        return None;
    }
    // A need row (a follow-the-herd hunt) holds no standing workers and sends a crew only when
    // meat runs low, so its `realized` is 0 on every waiting turn. Growth's trend reads it at the
    // herd's long-run `sustainable` rate instead; every other row contributes `realized`.
    let income: f32 = labor
        .assignments
        .iter()
        .zip(&labor.last_yields)
        .map(|(row, y)| {
            if row.is_need_row() {
                y.sustainable
            } else {
                y.eaten_realized()
            }
        })
        .sum();
    Some(FoodFlow {
        steady_income: scalar_from_f32(income),
    })
}

/// **THE WORKING-AGE HANDS A BAND WILL HAVE WHEN NEXT TURN'S DEMOGRAPHICS HAVE RUN**: the sim's own
/// [`advance_demographics`] run once over the band's brackets and larder as they stand (no food-flow reading: the neutral
/// trend, and the ceiling factor at `1`, which only ever withholds births, never working hands), at the temperature of
/// the tile it lives on and under the world's population cap. Deaths (starvation and temperature), people coming of age
/// from the children and people ageing into the elders are all in it, because they are all `advance_demographics`' own
/// flows; the labor pass of that turn deals the hands this returns. Read by the chief's offer gate
/// ([`crate::staffing::builds_held_in_full`]).
pub fn expected_working_next_turn(
    cohort: &crate::components::PopulationCohort,
    temperature: Scalar,
    population_cap: u32,
    demo: &DemographicsConfig,
) -> u32 {
    let state = DemographicState {
        children: cohort.children,
        working: cohort.working,
        elders: cohort.elders,
        food_store: cohort.stores.get(FOOD),
        party_working: cohort.fed_party_workers,
        reachable_store_food: scalar_zero(),
    };
    let outcome = advance_demographics(
        state,
        None,
        temperature,
        scalar_from_u32(population_cap),
        scalar_one(),
        demo,
    );
    crate::components::available_workers(outcome.state.working)
}

/// One turn of the demographic model for a single cohort (pure — no ECS): draw per-capita food
/// from the local larder, then resolve scarcity/cold deaths, births, maturation, aging, and
/// elder mortality. All bracket flows use the *opening* bracket values and are applied together,
/// so a newborn does not mature the same turn. The total is clamped to the global cap.
///
/// `ceiling` is the breeding ceiling's fertility factor for the band's breeding population this
/// turn ([`ceiling_factor`], resolved by [`simulate_population`]'s pre-pass); `1` leaves births
/// exactly what the food model alone gives.
fn advance_demographics(
    state: DemographicState,
    flow: Option<FoodFlow>,
    temperature: Scalar,
    max_cap: Scalar,
    ceiling: Scalar,
    demo: &DemographicsConfig,
) -> DemographicOutcome {
    let meal = meal_and_births(&state, flow, demo);
    let DemographicState {
        children: children0,
        working: working0,
        elders: elders0,
        food_store: _,
        party_working: _,
        reachable_store_food: _,
    } = state;

    // 1. Food consumption from the band's own larder (dependents eat less than a worker).
    let MealAndBirths {
        demand,
        consumed,
        remaining_food,
        ..
    } = meal;
    let deficit_fraction = deficit_fraction_of(demand, consumed);

    // 2. Deaths: starvation (scales with the food deficit, dependents more vulnerable, but never
    // more than the deficit itself) against temperature (degrees past whichever tail's onset the
    // tile sits outside). Both terms are per-bracket — temperature weights the brackets on its own
    // ordering, elders worst — and a bracket dies of the larger of the two, never their sum.
    let scarcity = &demo.scarcity;
    let starvation_rate = scalar_from_f32(scarcity.starvation_mortality);
    // Resolved once for the whole cohort — the tile is one temperature — then read per bracket
    // through that bracket's own vulnerability, which is where the two tails' weights come in.
    let tail = active_temperature_tail(temperature, demo);
    // Which of `Cold` / `Heat` a temperature death on this tile is, resolved once with the tail
    // itself. `None` inside the survivable band, where the temperature term is zero anyway.
    let temperature_cause = tail.as_ref().map(|active| active.cause);
    // The two independent death terms for one bracket, as per-capita fractions of it. Returned as a
    // pair because both are needed twice over: to size the deaths, and to name their cause.
    let death_terms =
        |starvation_vulnerability: f32,
         cold_vulnerability: fn(&DemographicsTemperatureTail) -> f32| {
            (
                starvation_fraction(deficit_fraction, starvation_rate, starvation_vulnerability),
                temperature_fraction(tail.as_ref(), cold_vulnerability),
            )
        };
    let (child_starvation, child_cold) = death_terms(scarcity.child_vulnerability, |tail| {
        tail.child_vulnerability
    });
    let (working_starvation, working_cold) = death_terms(scarcity.working_vulnerability, |tail| {
        tail.working_vulnerability
    });
    let (elder_starvation, elder_cold) = death_terms(scarcity.elder_vulnerability, |tail| {
        tail.elder_vulnerability
    });
    let child_deaths = children0 * death_fraction(child_starvation, child_cold);
    let working_deaths = working0 * death_fraction(working_starvation, working_cold);
    let elder_deaths = elders0 * death_fraction(elder_starvation, elder_cold);

    // 3. Births → children, from the working (reproductive) bracket. Fertility is a product of three
    // named factors — `hunger` (did we eat), `reserve` (is there a cushion), `trend` (is the cushion
    // growing or shrinking) — so a band bleeding out no longer breeds at full speed right up to the
    // cliff. See `docs/plan_population_growth_model.md` and `fertility_factors`.
    // Births are morale-INDEPENDENT (wellbeing model, `docs/plan_civ_wellbeing.md`): contentment
    // doesn't change procreation — low morale relocates people or drags output, it never suppresses
    // births or causes faction population loss.
    //
    // The fourth factor, `ceiling`, is the breeding population's room under its inbreeding ceiling
    // (issue #688): it scales the would-be births `meal_and_births` priced — the SAME number the
    // pre-pass summed, so the room it shared out is exactly what is born — and it is parked on the
    // factors so a stopped birth is attributed to the ceiling as a hungry one is to `hunger`. The
    // ceiling only ever withholds births; it never removes anyone.
    let factors = FertilityFactors {
        ceiling,
        ..meal.factors
    };
    let births = meal.would_be_births * ceiling;

    // 4. Aging flows. `maturation` and `aging` are the two ends of a working life and both ride out
    // in the flows; `elder_mortality` is a **death**, not a transition — it is the flat rate at
    // which elders simply grow too old, and it is reported alongside the elders' starvation/cold
    // term in `flows.elder_deaths`. In a fed band in fair weather it is the only mortality there
    // is, so leaving it out of the flows made a healthy band shrink in total silence.
    let maturation = children0 * scalar_from_f32(demo.maturation_rate);
    let aging = working0 * scalar_from_f32(demo.aging_rate);
    let elder_mortality_rate = scalar_from_f32(demo.elder_mortality_rate);
    let elder_mortality = elders0 * elder_mortality_rate;

    // Apply all flows simultaneously, flooring each bracket at zero.
    let mut children = max(
        children0 + births - maturation - child_deaths,
        scalar_zero(),
    );
    let mut working = max(
        working0 + maturation - aging - working_deaths,
        scalar_zero(),
    );
    let mut elders = max(
        elders0 + aging - elder_mortality - elder_deaths,
        scalar_zero(),
    );

    // Aggregate safety clamp to the global population cap.
    let total = children + working + elders;
    if total > max_cap && total > scalar_zero() {
        let scale = max_cap / total;
        children *= scale;
        working *= scale;
        elders *= scale;
    }

    DemographicOutcome {
        need: demand,
        state: DemographicState {
            children,
            working,
            elders,
            food_store: remaining_food,
            party_working: state.party_working,
            reachable_store_food: state.reachable_store_food,
        },
        fertility: factors,
        // Reported **pre-clamp**: the population cap is an aggregate safety net that never fires
        // under shipped tuning, and the flows are what the turn's model actually resolved.
        flows: DemographicFlows {
            births,
            maturations: maturation,
            agings: aging,
            child_deaths,
            working_deaths,
            // Old age is one of the ways an elder dies, so it rides in the same flow rather than a
            // parallel one the accumulator would have to learn about.
            elder_deaths: elder_deaths + elder_mortality,
            child_death_cause: dominant_death_cause(
                child_starvation,
                child_cold,
                temperature_cause,
                scalar_zero(),
            ),
            working_death_cause: dominant_death_cause(
                working_starvation,
                working_cold,
                temperature_cause,
                scalar_zero(),
            ),
            elder_death_cause: dominant_death_cause(
                elder_starvation,
                elder_cold,
                temperature_cause,
                elder_mortality_rate,
            ),
        },
    }
}

/// Config levers for [`tile_morale_pressure`] — the place-based (negative) morale terms. Pulled
/// from `SimulationConfig` (temperature) and the population block of `turn_pipeline_config.json`
/// (terrain scales) so the sim and the snapshot's `habitability` read from one source.
pub struct MoralePressureConfig {
    pub ambient_temperature: Scalar,
    pub temperature_morale_penalty: Scalar,
    /// Dead-band (°) around `ambient_temperature` within which climate bleeds **no** morale — only
    /// the deviation beyond it is penalized, so temperate mid-latitudes hold morale.
    pub temperature_morale_tolerance: Scalar,
    pub attrition_penalty_scale: Scalar,
    /// Terrain attrition rate up to which the ground drains **no** morale — only the rate beyond
    /// it is priced (the terrain twin of `temperature_morale_tolerance`).
    pub attrition_morale_tolerance: Scalar,
    pub hardness_penalty_scale: Scalar,
}

/// The tile-intrinsic, per-turn morale *drain* broken into its two place-based drivers (each ≥ 0;
/// bigger = worse). This is the "how harsh is it to live on this tile" signal — it excludes base
/// growth and crisis/sentiment (unrest), which are not properties of the place.
pub struct TileMoralePressure {
    /// Terrain attrition + logistics-hardness drain.
    pub terrain: Scalar,
    /// Temperature-difference (comfort) drain.
    pub cold: Scalar,
}

impl TileMoralePressure {
    /// Total tile-intrinsic morale drain (`terrain + cold`, ≥ 0). This is the snapshot's
    /// `habitability` value.
    pub fn total(&self) -> Scalar {
        self.terrain + self.cold
    }
}

/// Compute the tile-intrinsic per-turn morale drain for a tile's terrain + temperature. Shared by
/// `simulate_population` (for the actual morale update + dominant-cause attribution) and the
/// snapshot's `habitability` export so the two never drift.
pub fn tile_morale_pressure(
    terrain: &TerrainDefinition,
    temperature: Scalar,
    cfg: &MoralePressureConfig,
) -> TileMoralePressure {
    let attrition_excess = (scalar_from_f32(terrain.attrition_rate)
        - cfg.attrition_morale_tolerance)
        .max(scalar_zero());
    let terrain_attrition_penalty = attrition_excess * cfg.attrition_penalty_scale;
    let hardness_excess = (terrain.logistics_penalty - 1.0).max(0.0);
    let terrain_hardness_penalty = scalar_from_f32(hardness_excess) * cfg.hardness_penalty_scale;
    let temp_diff = (temperature - cfg.ambient_temperature).abs();
    let temp_excess = (temp_diff - cfg.temperature_morale_tolerance).max(scalar_zero());
    TileMoralePressure {
        terrain: terrain_attrition_penalty + terrain_hardness_penalty,
        cold: temp_excess * cfg.temperature_morale_penalty,
    }
}

/// Layer 2 (wellbeing) — map a band's morale to its discontented share. `0` at/above
/// `content_morale`, rising linearly to `1` at/below `floor_morale`. See
/// `docs/plan_civ_wellbeing.md`.
pub fn discontent_fraction(
    morale: Scalar,
    cfg: &crate::wellbeing_config::DiscontentConfig,
) -> Scalar {
    let content = scalar_from_f32(cfg.content_morale);
    let floor = scalar_from_f32(cfg.floor_morale);
    let span = content - floor;
    if span <= scalar_zero() {
        return scalar_zero();
    }
    ((content - morale) / span).clamp(scalar_zero(), scalar_one())
}

/// Layer 3a (wellbeing) — the discontent entry of the productivity modifier stack:
/// `max(floor_mult, 1 − discontent_fraction × discontent_weight)`. A fully-discontented band still
/// produces `floor_mult` of its base output (morale drags labor, never zeroes it).
pub fn discontent_output_modifier(discontent_fraction: Scalar, cfg: &ProductivityConfig) -> Scalar {
    (scalar_one() - discontent_fraction * scalar_from_f32(cfg.discontent_weight))
        .max(scalar_from_f32(cfg.floor_mult))
}

/// Layer 3a (wellbeing) — the band's output multiplier: the **product** of every active
/// productivity modifier (`output = base × Π(modifiers)`). Phase 1 has one entry (discontent);
/// future education / technology / government modifiers multiply in here with a one-line addition,
/// so every yield site (forage/hunt/follow/husbandry) stays a single `output_multiplier` call.
pub fn output_multiplier(cohort: &PopulationCohort, cfg: &WellbeingConfig) -> Scalar {
    let mut m = scalar_one();
    m *= discontent_output_modifier(cohort.discontent_fraction, &cfg.productivity);
    // future: education, technology, government modifiers multiply in here.
    m
}

/// Layer 3b (wellbeing) — migration's morale-scaled move fraction (decoupled from
/// `discontent_fraction`, which is productivity-only): `max_rate × clamp((morale_threshold − morale)
/// / morale_threshold, 0, 1)`. `0` at morale ≥ `morale_threshold` (0.25), ramping to `max_rate`
/// (0.15) at rock-bottom morale. The band sheds `total × move_fraction` people this turn.
pub fn migration_move_fraction(
    morale: Scalar,
    cfg: &crate::wellbeing_config::MigrationConfig,
) -> Scalar {
    let threshold = scalar_from_f32(cfg.morale_threshold);
    if threshold <= scalar_zero() {
        return scalar_zero();
    }
    let ramp = ((threshold - morale) / threshold).clamp(scalar_zero(), scalar_one());
    scalar_from_f32(cfg.max_rate) * ramp
}

/// How a band is named in a world event's label.
///
/// **The durable id, not the band's name** — even though the snapshot now carries a real
/// [`crate::components::BandName`] (issue #615). Every event repeats the id as a `band=` detail
/// token, and the client substitutes what IT calls that band over this rendering; that join is what
/// keeps a row's name current, and it needs a spelling it can find. A label baked from the name
/// would freeze the name the band had when the event fired.
pub fn band_label(band: BandId) -> String {
    format!("Band {}", band.0)
}

/// How the OTHER faction is named in a world event's label.
///
/// **The durable id, not the faction's name** — even though the sim mints one
/// ([`crate::faction_names::FactionNames`], published as `CampaignSection.factionNames`), for
/// [`band_label`]'s reason exactly: every event repeats the id as a `from=`/`to=` detail token, and
/// the client substitutes its own name for this rendering by joining on that token. A label baked
/// from the name would be a second copy of it that the join could not find.
pub(crate) fn faction_label(faction: FactionId) -> String {
    format!("Faction {}", faction.0)
}

/// Tell **both** peoples that a band changed hands: one entry filed under the faction that lost it,
/// one under the faction that gained it.
///
/// Two entries rather than one because the feed is per-faction on the wire —
/// `snapshot::campaign::command_events_to_state` keeps only `entry.faction == viewer` — so a single
/// row would reach exactly one of the two players the handover happened to. Which side a row
/// describes rides `side=lost|gained`, and both carry the same `band=`/`from=`/`to=` tokens so the
/// two halves of one handover can be matched up.
pub(crate) fn push_band_changed_hands_events(
    event_log: &mut CommandEventLog,
    tick: u64,
    band: BandId,
    from: FactionId,
    to: FactionId,
) {
    let name = band_label(band);
    let detail = |side: &str| {
        Some(format!(
            "band={} from={} to={} side={}",
            band.0, from.0, to.0, side
        ))
    };
    event_log.push(CommandEventEntry::new(
        tick,
        CommandEventKind::BandChangedHands,
        from,
        format!("{name} left us for {}", faction_label(to)),
        detail("lost"),
    ));
    event_log.push(CommandEventEntry::new(
        tick,
        CommandEventKind::BandChangedHands,
        to,
        format!("{name} joined us from {}", faction_label(from)),
        detail("gained"),
    ));
}

/// The three age brackets as they appear in a `died` event: the `bracket=` token, the singular noun
/// with its article, and the plural noun.
#[derive(Debug, Clone, Copy)]
struct DeathBracket {
    token: &'static str,
    singular: &'static str,
    plural: &'static str,
}

const CHILD_BRACKET: DeathBracket = DeathBracket {
    token: "child",
    singular: "A child",
    plural: "children",
};
const WORKING_BRACKET: DeathBracket = DeathBracket {
    token: "working",
    singular: "A worker",
    plural: "workers",
};
const ELDER_BRACKET: DeathBracket = DeathBracket {
    token: "elder",
    singular: "An elder",
    plural: "elders",
};

/// Accrue one turn's demographic flows and push a feed event for each that crossed a whole person.
///
/// Every event names a **count** rather than firing once per person: three elders lost to one cold
/// snap are one line, not three. Deaths pool onto a single carry, so the **count is exact** across
/// brackets while `bracket=`/`cause=` name the dominant contributor to that crossing — an
/// attribution, not a claim that every one of them was an elder.
fn push_demographic_events(
    event_log: &mut CommandEventLog,
    tick: u64,
    faction: FactionId,
    band: BandId,
    accumulator: &mut DemographicFlowAccumulator,
    flows: &DemographicFlows,
) {
    let name = band_label(band);

    let born = DemographicFlowAccumulator::accrue(&mut accumulator.births, flows.births);
    if born > 0 {
        let label = if born == 1 {
            format!("A child was born in {name}")
        } else {
            format!("{born} children were born in {name}")
        };
        event_log.push(CommandEventEntry::new(
            tick,
            CommandEventKind::Born,
            faction,
            label,
            Some(format!("band={} count={}", band.0, born)),
        ));
    }

    let matured =
        DemographicFlowAccumulator::accrue(&mut accumulator.maturations, flows.maturations);
    if matured > 0 {
        let label = if matured == 1 {
            format!("A child came of age in {name}")
        } else {
            format!("{matured} children came of age in {name}")
        };
        event_log.push(CommandEventEntry::new(
            tick,
            CommandEventKind::CameOfAge,
            faction,
            label,
            Some(format!("band={} count={}", band.0, matured)),
        ));
    }

    // The other end of a working life. No head-count moves — the person is still in the band — but
    // a pair of hands left the workforce, so it accrues and reports exactly like `maturations`.
    let aged = DemographicFlowAccumulator::accrue(&mut accumulator.agings, flows.agings);
    if aged > 0 {
        let label = if aged == 1 {
            format!("A worker joined the elders in {name}")
        } else {
            format!("{aged} workers joined the elders in {name}")
        };
        event_log.push(CommandEventEntry::new(
            tick,
            CommandEventKind::Aged,
            faction,
            label,
            Some(format!("band={} count={}", band.0, aged)),
        ));
    }

    // Deaths accrue on ONE carry across all three brackets, so every whole person the band loses is
    // announced exactly once however the loss was spread — see `DemographicFlowAccumulator::deaths`
    // for why three carries strand a remainder the moment a bracket's flow stops.
    //
    // The per-bracket contribution and cause are stamped whenever this turn killed anyone in that
    // bracket, and read at the crossing to LABEL the event. A turn with no deaths in a bracket
    // leaves both alone, so a crossing names the term that actually did the killing rather than
    // whatever the last (quiet) turn happened to compute.
    let brackets = [
        (
            CHILD_BRACKET,
            flows.child_deaths,
            flows.child_death_cause,
            &mut accumulator.child_death_contribution,
            &mut accumulator.child_death_cause,
        ),
        (
            WORKING_BRACKET,
            flows.working_deaths,
            flows.working_death_cause,
            &mut accumulator.working_death_contribution,
            &mut accumulator.working_death_cause,
        ),
        (
            ELDER_BRACKET,
            flows.elder_deaths,
            flows.elder_death_cause,
            &mut accumulator.elder_death_contribution,
            &mut accumulator.elder_death_cause,
        ),
    ];
    let mut turn_deaths = scalar_zero();
    // The dominant contributor since the last crossing: `(bracket, cause)`, first-max so ties
    // resolve in the declared child ≥ working ≥ elder order.
    let mut dominant: Option<(DeathBracket, DeathCause)> = None;
    let mut dominant_contribution = scalar_zero();
    for (bracket, flow, turn_cause, contribution, stored_cause) in brackets {
        if flow > scalar_zero() {
            *stored_cause = turn_cause;
            *contribution += flow;
        }
        turn_deaths += flow;
        if *contribution > dominant_contribution {
            dominant_contribution = *contribution;
            dominant = Some((bracket, *stored_cause));
        }
    }

    let died = DemographicFlowAccumulator::accrue(&mut accumulator.deaths, turn_deaths);
    if died == 0 {
        return;
    }
    // A crossing needs a positive flow this turn (the carry is always < 1 afterwards), and a
    // positive flow always stamps a contribution — so there is always a dominant bracket to name.
    let Some((bracket, cause)) = dominant else {
        return;
    };
    accumulator.child_death_contribution = scalar_zero();
    accumulator.working_death_contribution = scalar_zero();
    accumulator.elder_death_contribution = scalar_zero();

    let label = if died == 1 {
        format!(
            "{} died of {} in {name}",
            bracket.singular,
            cause.label_phrase()
        )
    } else {
        format!(
            "{died} {} died of {} in {name}",
            bracket.plural,
            cause.label_phrase()
        )
    };
    event_log.push(CommandEventEntry::new(
        tick,
        CommandEventKind::Died,
        faction,
        label,
        Some(format!(
            "band={} count={} bracket={} cause={}",
            band.0,
            died,
            bracket.token,
            cause.as_str()
        )),
    ));
}

/// The migration half of the demographic feed: the tally's counts are already whole people, so this
/// needs no accumulator — a band either lost people this turn or it did not.
///
/// Lives beside its siblings above but is called from `advance_population_migration`, which is
/// where those counts are resolved; reporting them from `simulate_population` would announce the
/// *previous* turn's moves under the current tick.
///
/// **A move to another people names that people** (`docs/plan_band_fission.md` §Defection). The
/// source's line reads *"N left Band X to join Faction F"* with `to=<faction>`, and each other
/// people's arrivals are their own line, *"N from Faction F joined Band Y"* with `from=<faction>` —
/// each filed under the faction whose band it describes, since the feed is per-faction on the wire.
/// A move among one people's own bands reads exactly as it always did.
pub(crate) fn push_migration_events(
    event_log: &mut CommandEventLog,
    tick: u64,
    faction: FactionId,
    band: BandId,
    tally: &crate::systems::labor::MigrationTally,
) {
    let name = band_label(band);
    let emigrated = tally.emigrated;
    if emigrated > 0 {
        let (label, detail) = match tally.joined_people {
            None => (
                format!("{emigrated} left {name}"),
                format!("band={} count={} direction=out", band.0, emigrated),
            ),
            Some(people) => (
                format!("{emigrated} left {name} to join {}", faction_label(people)),
                format!(
                    "band={} count={} direction=out to={}",
                    band.0, emigrated, people.0
                ),
            ),
        };
        event_log.push(CommandEventEntry::new(
            tick,
            CommandEventKind::Migrated,
            faction,
            label,
            Some(detail),
        ));
    }
    let immigrated = tally.immigrated_own;
    if immigrated > 0 {
        event_log.push(CommandEventEntry::new(
            tick,
            CommandEventKind::Migrated,
            faction,
            format!("{immigrated} joined {name}"),
            Some(format!("band={} count={} direction=in", band.0, immigrated)),
        ));
    }
    for (people, count) in &tally.immigrated_foreign {
        event_log.push(CommandEventEntry::new(
            tick,
            CommandEventKind::Migrated,
            faction,
            format!("{count} from {} joined {name}", faction_label(*people)),
            Some(format!(
                "band={} count={} direction=in from={}",
                band.0, count, people.0
            )),
        ));
    }
}

/// The bands [`simulate_population`] resolves, and everything it needs off each one.
///
/// `With<ResidentBand>`: demographics run on real bands only — a detached expedition manages its own
/// larder/consumption in `advance_expeditions` and never grows/starves/migrates.
/// `Option<&LaborAllocation>` carries last turn's food-flow telemetry into the `trend` fertility
/// factor (see `band_food_flow` for why it is an `Option` all the way down).
/// `Option<&BandId>` / `Option<&mut DemographicFlowAccumulator>`: worldgen gives every real band
/// both, but a hand-built test world may spawn a bare cohort. A band missing either still runs the
/// full demographic model — it simply reports no whole-person events, because there is nothing
/// durable to name them after and nowhere to carry their fractions.
type DemographicBands<'w, 's> = Query<
    'w,
    's,
    (
        Entity,
        &'static mut PopulationCohort,
        Option<&'static LaborAllocation>,
        Option<&'static BandId>,
        Option<&'static mut DemographicFlowAccumulator>,
    ),
    With<ResidentBand>,
>;

/// Each resolved band's breeding population, and each population's ceiling this turn.
struct BreedingCeilings {
    group_of: BTreeMap<Entity, BreedingGroup>,
    ceilings: BTreeMap<BreedingGroup, BreedingCeiling>,
    /// The entities of each population's `members` rows, parallel to them — the publish step fills
    /// in their post-turn head-counts.
    member_entities: BTreeMap<BreedingGroup, Vec<Entity>>,
}

impl BreedingCeilings {
    /// The ceiling factor for one band's births — `1` for a band the pre-pass never saw, which no
    /// resolved band is.
    fn factor_for(&self, entity: Entity) -> Scalar {
        self.group_of
            .get(&entity)
            .and_then(|group| self.ceilings.get(group))
            .map_or(scalar_one(), |ceiling| ceiling.factor)
    }
}

/// **The ceiling pre-pass** (issues #688, #691): group the resident bands into breeding
/// populations, and resolve each population's ceiling and the factor its births are scaled by.
///
/// **A population is a people's tie-joined group** (`lineage::tie_joined_groups`, the grouping
/// independence reads for its heart), read off the ledger as the last Visibility pass left it. A
/// band with no `BandId` is its own population.
///
/// **Its lines are its members' OWN lines plus the own lines of every band of a DIFFERENT people
/// holding a live tie with any member** — in touch, not copied: when the tie bleeds out the lines
/// leave the union. A foreign line counts whole; a line several separate populations of one people
/// hold in their own sets splits its `K` (`lineage::shared_breeding_ceiling`).
///
/// **The lift is a head-count, latched per people.** A people is added to `FreeBreedingPeoples`
/// in this pre-pass, before any factor, and never leaves it. It latches when a population's opening
/// head-count is `free_breeding_at`, or when that population's shared ceiling is at least
/// `free_breeding_at` and its opening head-count plus its uncapped would-be births reaches it. The
/// latching turn's births are uncapped, so the head-count can pass `free_breeding_at` on it. A
/// latched people's every population has factor `1`. An unlatched population's ceiling is
/// `min(shared, free_breeding_at)`; the headroom is `max(0, ceiling − opening head-count)` and the
/// factor is [`ceiling_factor`] of the headroom against the members' summed would-be births —
/// priced by [`meal_and_births`], the same function [`advance_demographics`] prices them with. A
/// band whose home tile does not resolve skips the demographic model this turn, so it would bear
/// nobody; its people still count toward the head-count.
#[allow(clippy::too_many_arguments)] // the pre-pass reads each per-band input the meal does
fn resolve_breeding_ceilings(
    cohorts: &DemographicBands,
    tiles: &Query<&Tile>,
    ledger: &ConnectionLedger,
    contact_stamp: Option<u64>,
    demo: &DemographicsConfig,
    free: &mut crate::lineage::FreeBreedingPeoples,
    party_working: &BTreeMap<Entity, Scalar>,
    store_food: &BTreeMap<Entity, Scalar>,
) -> BreedingCeilings {
    use crate::lineage::{BreedingMember, BreedingPeople, LineId};

    // Every resident band, in (BandId, entity) order: a band with no id sorts first, by entity.
    let mut rows: Vec<_> = cohorts.iter().collect();
    rows.sort_by_key(|(entity, _, _, band, _)| (band.copied(), *entity));

    let keyed: Vec<(BandId, FactionId)> = rows
        .iter()
        .filter_map(|(_, cohort, _, band, _)| band.map(|band| (*band, cohort.faction)))
        .collect();
    // `keyed` skips the id-less rows, so map each keyed index back to its row.
    let keyed_rows: Vec<usize> = rows
        .iter()
        .enumerate()
        .filter_map(|(index, (_, _, _, band, _))| band.map(|_| index))
        .collect();

    let mut group_of = BTreeMap::new();
    let mut tallies: BTreeMap<BreedingGroup, BreedingTally> = BTreeMap::new();
    let mut group_of_band: BTreeMap<BandId, BreedingGroup> = BTreeMap::new();
    let mut row_of_band: BTreeMap<BandId, usize> = BTreeMap::new();

    let mut add_member = |tallies: &mut BTreeMap<BreedingGroup, BreedingTally>,
                          group: BreedingGroup,
                          row_index: usize| {
        let (entity, cohort, labor, band, _) = &rows[row_index];
        group_of.insert(*entity, group);
        let tally = tallies.entry(group).or_insert_with(|| BreedingTally {
            faction: cohort.faction,
            members: Vec::new(),
            lines: BTreeSet::new(),
            foreign: BTreeMap::new(),
            opening: Scalar::default(),
            would_be_births: Scalar::default(),
        });
        tally.members.push((
            *entity,
            band.map_or(0, |band| band.0),
            u32::try_from(cohort.founding_lines.len()).unwrap_or(u32::MAX),
        ));
        tally.lines.extend(cohort.founding_lines.iter().copied());
        tally.opening += cohort.total();
        if tiles.get(cohort.home).is_ok() {
            let state = DemographicState {
                children: cohort.children,
                working: cohort.working,
                elders: cohort.elders,
                food_store: cohort.stores.get(FOOD),
                party_working: party_working.get(entity).copied().unwrap_or_default(),
                reachable_store_food: store_food.get(entity).copied().unwrap_or_default(),
            };
            tally.would_be_births +=
                meal_and_births(&state, band_food_flow(*labor), demo).would_be_births;
        }
    };

    for joined in crate::lineage::tie_joined_groups(&keyed, ledger) {
        let lowest = keyed[joined.members[0]].0;
        let group = BreedingGroup::Tied(lowest);
        for &member in &joined.members {
            let row_index = keyed_rows[member];
            let band = keyed[member].0;
            group_of_band.insert(band, group);
            row_of_band.insert(band, row_index);
            add_member(&mut tallies, group, row_index);
        }
    }
    for (row_index, (entity, _, _, band, _)) in rows.iter().enumerate() {
        if band.is_none() {
            add_member(&mut tallies, BreedingGroup::Alone(*entity), row_index);
        }
    }

    // ---- In touch with another people: its own lines count while the tie is live ----
    // (group, foreign people) -> whether any such tie carried contact in the last Visibility pass.
    let mut touched: BTreeMap<(BreedingGroup, FactionId), bool> = BTreeMap::new();
    for (key, connection) in ledger.iter() {
        if connection.strength <= crate::connections::NO_TIE {
            continue;
        }
        let (Some(&row_a), Some(&row_b)) = (
            row_of_band.get(&key.observer),
            row_of_band.get(&key.subject),
        ) else {
            continue;
        };
        let (cohort_a, cohort_b) = (rows[row_a].1, rows[row_b].1);
        if cohort_a.faction == cohort_b.faction {
            continue;
        }
        let contact = contact_stamp == Some(connection.last_contact_turn);
        for (mine, theirs_cohort) in [(key.observer, cohort_b), (key.subject, cohort_a)] {
            let group = group_of_band[&mine];
            if let Some(tally) = tallies.get_mut(&group) {
                tally
                    .foreign
                    .entry(theirs_cohort.faction)
                    .or_default()
                    .extend(theirs_cohort.founding_lines.iter().copied());
            }
            *touched.entry((group, theirs_cohort.faction)).or_default() |= contact;
        }
    }

    // How many distinct breeding populations OF THE SAME PEOPLE hold each line in their members'
    // OWN sets: a line two separate populations of one people both hold (a one-line split copies
    // it) splits its K between them. A line borrowed from another people is that people's to
    // count: it carries its whole K in the borrower's sum.
    let lineage = &demo.lineage;
    let mut holders: BTreeMap<(FactionId, LineId), u32> = BTreeMap::new();
    for tally in tallies.values() {
        for line in &tally.lines {
            *holders.entry((tally.faction, *line)).or_default() += 1;
        }
    }

    // Each population's shared ceiling and the other peoples that add to it.
    let mut resolved: BTreeMap<BreedingGroup, (u32, Vec<BreedingPeople>)> = BTreeMap::new();
    for (group, tally) in &tallies {
        // Foreign-only lines, credited to the lowest faction id that brings them.
        let mut claimed: BTreeSet<LineId> = tally.lines.clone();
        let mut peoples = Vec::new();
        let mut borrowed_lines = 0_usize;
        for (faction, lines) in &tally.foreign {
            let fresh = lines.iter().filter(|line| claimed.insert(**line)).count();
            borrowed_lines += fresh;
            peoples.push(BreedingPeople {
                faction: faction.0,
                lines: u32::try_from(fresh).unwrap_or(u32::MAX),
                fading: !touched.get(&(*group, *faction)).copied().unwrap_or(false),
            });
        }
        let shared = crate::lineage::shared_breeding_ceiling(
            tally
                .lines
                .iter()
                .map(|line| holders[&(tally.faction, *line)])
                .chain(std::iter::repeat_n(1, borrowed_lines)),
            lineage.people_per_line,
        );
        resolved.insert(*group, (shared, peoples));
    }

    // ---- The latch, in the pre-pass and before any factor, so the latching turn's births are
    // uncapped too. A population latches its people when its opening head-count is already
    // `free_breeding_at`, or when its own ceiling lets it reach that size (`shared` is at least
    // `free_breeding_at`, so the effective ceiling is the free size) and its uncapped births carry
    // it there. A population whose ceiling is below the free size bears nobody past that ceiling,
    // so its would-be births never count ----
    let free_at = lineage.free_breeding_at.get();
    for (group, tally) in &tallies {
        let shared = resolved[group].0;
        if tally.opening.to_u32() >= free_at
            || (shared >= free_at && (tally.opening + tally.would_be_births).to_u32() >= free_at)
        {
            free.latch(tally.faction);
        }
    }

    let mut ceilings = BTreeMap::new();
    let mut member_entities = BTreeMap::new();
    for (group, tally) in tallies {
        let (shared, peoples) = resolved.remove(&group).expect("every group was resolved");
        let people = (!free.contains(tally.faction))
            .then(|| crate::lineage::effective_breeding_ceiling(shared, lineage.free_breeding_at));
        let factor = breeding_factor(people, tally.opening, tally.would_be_births);

        let sole = tally.members.len() == 1;
        let members = tally
            .members
            .iter()
            .map(|(_, band, lines)| BreedingMember {
                band: *band,
                lines: *lines,
                people: 0,
                fading: !sole
                    && !tally.members.iter().any(|(_, other, _)| {
                        other != band
                            && ledger
                                .edges_between(BandId(*band), BandId(*other))
                                .into_iter()
                                .flatten()
                                .any(|edge| contact_stamp == Some(edge.last_contact_turn))
                    }),
            })
            .collect();
        member_entities.insert(
            group,
            tally.members.iter().map(|(entity, _, _)| *entity).collect(),
        );
        ceilings.insert(
            group,
            BreedingCeiling {
                people,
                factor,
                members,
                peoples,
            },
        );
    }
    BreedingCeilings {
        group_of,
        ceilings,
        member_entities,
    }
}

/// Park each band's breeding population — its post-turn head-count, its ceiling and the rows that
/// explain them — on the cohort for the snapshot (`PopulationCohort::last_breeding`). Run after the
/// turn's demographics, so the head-count is the one the same frame's band sizes describe.
fn publish_breeding_readings(cohorts: &mut DemographicBands, breeding: &BreedingCeilings) {
    let mut headcounts: BTreeMap<BreedingGroup, Scalar> = BTreeMap::new();
    let mut whole_people: BTreeMap<Entity, u32> = BTreeMap::new();
    for (entity, cohort, _, _, _) in cohorts.iter() {
        if let Some(group) = breeding.group_of.get(&entity) {
            *headcounts.entry(*group).or_insert_with(scalar_zero) += cohort.total();
            whole_people.insert(entity, cohort.total().to_u32());
        }
    }
    for (entity, mut cohort, _, _, _) in cohorts.iter_mut() {
        let Some(group) = breeding.group_of.get(&entity) else {
            continue;
        };
        let Some(ceiling) = breeding.ceilings.get(group) else {
            continue;
        };
        let mut members = ceiling.members.clone();
        if let Some(entities) = breeding.member_entities.get(group) {
            for (member, member_entity) in members.iter_mut().zip(entities) {
                member.people = whole_people.get(member_entity).copied().unwrap_or(0);
            }
        }
        let faction = cohort.faction;
        cohort.last_breeding = crate::lineage::BreedingReading {
            faction: Some(faction),
            headcount: headcounts.get(group).copied().unwrap_or_default().to_u32(),
            ceiling: ceiling
                .people
                .unwrap_or(crate::lineage::NO_INBREEDING_CEILING),
            capped: ceiling.factor < scalar_one(),
            members,
            peoples: ceiling.peoples.clone(),
        };
    }
}

/// **How far a band's people walk** — what the culture morale term needs to build
/// [`crate::supply::WalkReach`], the road-aware reach test migration also reads, bundled into one
/// `SystemParam` (the [`MigrationGates`] idiom).
#[derive(SystemParam)]
pub struct WalkReachInputs<'w> {
    pub roads: Res<'w, crate::routes::RoadRegistry>,
    pub supply: Res<'w, crate::supply_network_config::SupplyNetworkConfigHandle>,
    pub ladder: Res<'w, LadderConfigHandle>,
    pub tile_registry: Res<'w, TileRegistry>,
    /// Whose feet are on a road — the treaties in force and the foreign-road share.
    pub rights: crate::routes::RoadRights<'w>,
}

impl WalkReachInputs<'_> {
    /// The walk test at `base_reach` (`migration.base_reach`) on this world's grid.
    pub(crate) fn walk_reach(&self, base_reach: f32, wrap: bool) -> crate::supply::WalkReach {
        crate::supply::WalkReach::for_people(
            base_reach,
            &self.supply.get(),
            &self.ladder.get(),
            self.rights.foreign(&self.ladder.get()),
            self.tile_registry.width,
            self.tile_registry.height,
            wrap,
        )
    }
}

/// **The band's anchor moves to a stronger place it can walk to** (`belief.md` → "The culture
/// morale term"). Every belief tile within walking reach of where the band STANDS is a candidate;
/// the strongest — the first in the registry's row-major order among equals — replaces the anchor
/// only when it holds strictly more belief than the anchor holds now (no anchor holds
/// [`NO_BELIEF`]). Ties keep the anchor the band already has.
///
/// **A place qualifies only once it holds `min_anchor_belief`** (`culture.min_anchor_belief`, one
/// whole death's worth at the shipped `1.0`). Belief accrues FRACTIONAL deaths every turn, so without
/// the gate every band would adopt the tile it stands on after its first turn of old-age mortality.
/// Accrual is untouched — the gate decides only adoption.
pub fn refresh_belief_anchor(
    anchor: Option<UVec2>,
    standing: UVec2,
    belief: &BeliefRegistry,
    walk: &crate::supply::WalkReach,
    roads: &crate::routes::RoadRegistry,
    walker: crate::routes::Walker<'_>,
    min_anchor_belief: f32,
) -> Option<UVec2> {
    let held = anchor.map_or(NO_BELIEF, |tile| belief.get(tile));
    let mut strongest: Option<(UVec2, f32)> = None;
    for (tile, value) in belief.iter() {
        if value < min_anchor_belief || strongest.is_some_and(|(_, best)| value <= best) {
            continue;
        }
        if walk.within(roads, walker, standing, tile) {
            strongest = Some((tile, value));
        }
    }
    match strongest {
        Some((tile, value)) if value > held => Some(tile),
        _ => anchor,
    }
}

/// **Near / far from the ancestors** — the culture morale contribution for a band with `anchor`,
/// tied to it at relay strength `strength` (`crate::belief_relay`: `1` standing within walking reach
/// itself, `relay_per_hop ^ hops` through kin, `0` unreached):
/// `s × (r × near_bonus − (1 − r) × away_drag)`, where `s = b / (b + belief_half_saturation)` and `b`
/// is the anchor's belief. At `r = 1` that is `+near_bonus × s` and at `r = 0` `−away_drag × s`
/// exactly; `0` with no anchor.
pub fn culture_morale_contribution(
    anchor: Option<UVec2>,
    strength: f32,
    belief: &BeliefRegistry,
    culture: &crate::wellbeing_config::CultureConfig,
) -> Scalar {
    /// The full-strength tie a direct band holds; `1 − r` is what is left to be away.
    const FULL_STRENGTH: f32 = 1.0;
    let Some(anchor) = anchor else {
        return scalar_zero();
    };
    let weight = culture.anchor_weight(belief.get(anchor));
    let near = strength * culture.near_bonus;
    let away = (FULL_STRENGTH - strength) * culture.away_drag;
    scalar_from_f32(weight * (near - away))
}

/// **The culture pre-pass.** Refresh every band's anchor (adoption is DIRECT only — a band never
/// takes a place through kin), then run the one relay search ([`crate::belief_relay`]) over every
/// resident band, then price each band's culture term from its own anchor and relay strength. All
/// of it before any of this turn's deaths are credited, so no band's term depends on query order.
/// A band whose standing tile does not resolve keeps its anchor, relays nothing and reads `0`.
fn resolve_culture_terms(
    cohorts: &mut DemographicBands,
    tiles: &Query<&Tile>,
    belief: &BeliefRegistry,
    walk: &crate::supply::WalkReach,
    roads: &crate::routes::RoadRegistry,
    treaties: &crate::treaties::Treaties,
    culture: &crate::wellbeing_config::CultureConfig,
) -> BTreeMap<Entity, CultureReading> {
    let mut relay_input: Vec<((u64, u64), Entity, crate::belief_relay::RelayBand)> = Vec::new();
    for (entity, mut cohort, _, band_id, _) in cohorts.iter_mut() {
        let Ok(standing) = tiles.get(cohort.current_tile).map(|tile| tile.position) else {
            continue;
        };
        cohort.belief_anchor = refresh_belief_anchor(
            cohort.belief_anchor,
            standing,
            belief,
            walk,
            roads,
            crate::routes::Walker::new(cohort.faction, treaties),
            culture.min_anchor_belief,
        );
        relay_input.push((
            crate::belief_relay::relay_order_key(band_id.copied(), entity),
            entity,
            crate::belief_relay::RelayBand {
                faction: cohort.faction,
                standing,
                anchor: cohort.belief_anchor,
            },
        ));
    }
    relay_input.sort_by_key(|(key, _, _)| *key);
    let bands: Vec<crate::belief_relay::RelayBand> =
        relay_input.iter().map(|(_, _, band)| *band).collect();
    let relay = crate::belief_relay::resolve_belief_relay(&bands, walk, roads, treaties);
    relay_input
        .iter()
        .enumerate()
        .map(|(index, (_, entity, band))| {
            let strength = relay.strength(index, culture);
            (
                *entity,
                CultureReading {
                    term: culture_morale_contribution(band.anchor, strength, belief, culture),
                    relay_hops: crate::belief_relay::wire_hops(band.anchor, relay.hops(index)),
                },
            )
        })
        .collect()
}

/// One band's cohesion term and the head-count and ceiling it was priced from.
#[derive(Debug, Clone, Copy)]
struct CohesionTerm {
    term: Scalar,
    cohesion: CohesionReading,
}

/// **The cohesion pre-pass.** Price every resident band on its OWN size: the band's fixed-point
/// head-count at the turn's OPENING (before any death or birth), rounded once, against a ceiling
/// taken off the belief on the tile it stands on (`current_tile`, never `home`). Another band on
/// the same tile changes nothing — Dunbar's number is how many people one group can keep track of,
/// not how many a tile holds (tile capacity is a separate lever). Read before anything mutates a
/// bracket or writes belief, so no band's term depends on query order. A band whose standing tile
/// does not resolve reads nothing.
fn resolve_cohesion_terms(
    cohorts: &DemographicBands,
    tiles: &Query<&Tile>,
    belief: &BeliefRegistry,
    cohesion: &crate::wellbeing_config::CohesionConfig,
) -> BTreeMap<Entity, CohesionTerm> {
    cohorts
        .iter()
        .filter_map(|(entity, cohort, _, _, _)| {
            let standing = tiles
                .get(cohort.current_tile)
                .map(|tile| tile.position)
                .ok()?;
            let headcount = cohort.total().to_u32();
            let ceiling = cohesion.ceiling(belief.get(standing));
            let reading = CohesionTerm {
                term: scalar_from_f32(cohesion.term(headcount as f32, ceiling)),
                cohesion: CohesionReading {
                    headcount,
                    ceiling: ceiling.round() as u32,
                },
            };
            Some((entity, reading))
        })
        .collect()
}

/// **Fresh water underfoot**, resolved in the pre-pass beside culture and cohesion: each resident
/// band that stands (`current_tile`, never `home`) on fresh-watered ground earns `bonus`. The rule is
/// `forage::tile_is_fresh_watered`, the one every site gate reads. A band whose tile cannot be
/// resolved, or that is not fresh-watered, has no entry (reads `0`).
fn resolve_fresh_water_terms(
    cohorts: &DemographicBands,
    tiles: &Query<&Tile>,
    registry: &TileRegistry,
    wrap_horizontal: bool,
    bonus: Scalar,
) -> BTreeMap<Entity, Scalar> {
    cohorts
        .iter()
        .filter_map(|(entity, cohort, _, _, _)| {
            let standing = tiles.get(cohort.current_tile).ok()?;
            let watered = crate::forage::tile_is_fresh_watered(
                standing,
                registry.width,
                registry.height,
                wrap_horizontal,
                |coord| {
                    registry
                        .index(coord.x, coord.y)
                        .and_then(|neighbour| tiles.get(neighbour).ok())
                        .map(|neighbour| neighbour.terrain_tags)
                },
            );
            watered.then_some((entity, bonus))
        })
        .collect()
}

/// One band's culture term and the relay hop count it was priced from.
#[derive(Debug, Clone, Copy)]
struct CultureReading {
    term: Scalar,
    /// `crate::belief_relay::wire_hops` of the search that priced `term`.
    relay_hops: u8,
}

/// **The working-age people each band is feeding out in the field, by home band** — every party
/// whose mission the home band feeds ([`ExpeditionMission::fed_by_home_band`]), from launch until it
/// folds back. A band with no such party has no entry.
pub(crate) fn stationed_party_workers(
    parties: &Query<(&PopulationCohort, &Expedition), Without<ResidentBand>>,
) -> BTreeMap<Entity, Scalar> {
    let mut fed: BTreeMap<Entity, Scalar> = BTreeMap::new();
    for (cohort, expedition) in parties.iter() {
        if expedition.mission.fed_by_home_band() {
            *fed.entry(expedition.home_band).or_default() += cohort.working;
        }
    }
    fed
}

/// `simulate_population`'s last parameter: the detached parties it feeds and the ladder it reads
/// the kept-food age off.
type PartiesAndLadder<'w, 's> = (
    Query<'w, 's, (&'static PopulationCohort, &'static Expedition), Without<ResidentBand>>,
    Option<Res<'w, LadderConfigHandle>>,
    crate::fixed_store::StoreContext<'w>,
    // The leadership morale term's inputs: who has a leader, and each band's culture (patience).
    Query<'w, 's, &'static crate::leadership::BandLeadership>,
    Res<'w, crate::culture::CultureManager>,
    // The builds a chief proposed and the player approved that completed: an order met, once.
    Option<Res<'w, crate::chief_proposals::ChiefProposalBook>>,
);

/// The larder time no lot reaches: a world with no ladder counts no food as kept.
const NO_KEPT_FOOD_STORED: u32 = u32::MAX;

#[allow(clippy::too_many_arguments)] // Bevy system parameters require explicit resource access
pub fn simulate_population(
    config: Res<SimulationConfig>,
    impacts: Res<InfluencerImpacts>,
    effects: Res<CultureEffectsCache>,
    pipeline_config: Res<TurnPipelineConfigHandle>,
    demographics: Res<DemographicsConfigHandle>,
    wellbeing_config: Res<WellbeingConfigHandle>,
    tiles: Query<&Tile>,
    mut cohorts: DemographicBands,
    mut event_log: ResMut<CommandEventLog>,
    tick: Res<SimulationTick>,
    // **Belief on a place** — the turn's deaths are credited to the tile each band STANDS on
    // (`crate::belief`).
    mut belief: ResMut<BeliefRegistry>,
    belief_config: Res<BeliefConfigHandle>,
    // **The breeding population** (issues #688, #691) — each people's tie-joined bands, read off the
    // connection ledger as the last Visibility pass left it; and the peoples whose breeding the
    // head-count has freed for good.
    connections: Res<ConnectionLedger>,
    mut free_breeding: ResMut<crate::lineage::FreeBreedingPeoples>,
    // **Near / far from the ancestors** — the culture term reads the same road-aware walk test
    // migration does (`supply::WalkReach`).
    walk_inputs: WalkReachInputs,
    // **The parties each band feeds** — a stationed party carries no larder, so its rations are
    // charged to its home band's meal (`DemographicState::party_working`).
    // **What counts as kept food** (#708) - the ladder's `storage_kept_age_turns`; a world with no
    // ladder teaches nothing from kept food. Bundled with the parties query, since a Bevy system
    // takes at most sixteen parameters.
    (parties, ladder, store_context, leaderships, culture_manager, proposal_book): PartiesAndLadder,
) {
    let party_working = stationed_party_workers(&parties);
    // **The food each band can reach in the stores it owns** (#709), for the fertility reserve.
    // The band's own preservation, resolved once per band, is what the meal reads each lot's time
    // left through (a drying rack lengthens the larder's lives).
    let (store_food, held_by_band): (
        BTreeMap<Entity, Scalar>,
        BTreeMap<Entity, crate::spoilage::HeldPreservation>,
    ) = store_context
        .with_scene(&demographics.get().keeping, |scene| {
            let mut stores = BTreeMap::new();
            let mut held = BTreeMap::new();
            for (entity, cohort, _, band_id, _) in cohorts.iter() {
                held.insert(entity, scene.held_by(band_id.copied()));
                let Some(at) = tiles
                    .get(cohort.current_tile)
                    .ok()
                    .map(|tile| tile.position)
                else {
                    continue;
                };
                let reachable = crate::fixed_store::reachable_stores(
                    scene,
                    band_id.copied(),
                    cohort.faction,
                    Some(at),
                );
                stores.insert(entity, reachable.total());
            }
            (stores, held)
        })
        .unwrap_or_default();
    let kept_from_stored = ladder.map_or(NO_KEPT_FOOD_STORED, |ladder| {
        crate::spoilage::kept_from_stored(&ladder.get().knowledge)
    });
    let population_cfg = pipeline_config.config().population();
    let belief_cfg = belief_config.get();
    let demo = demographics.get();
    // The Visibility pass that just stamped the ledger ran under the previous tick (`advance_tick`
    // runs in the Snapshot stage), so "contact in that pass" is `last_contact_turn == tick − 1`.
    let contact_stamp = tick.0.checked_sub(1);
    let breeding = resolve_breeding_ceilings(
        &cohorts,
        &tiles,
        &connections,
        contact_stamp,
        &demo,
        &mut free_breeding,
        &party_working,
        &store_food,
    );
    let wellbeing = wellbeing_config.get();
    let max_cap_scalar = scalar_from_u32(config.population_cap);
    let morale_pressure_cfg = MoralePressureConfig {
        ambient_temperature: config.ambient_temperature,
        temperature_morale_penalty: config.temperature_morale_penalty,
        temperature_morale_tolerance: config.temperature_morale_tolerance,
        attrition_penalty_scale: population_cfg.attrition_penalty_scale(),
        attrition_morale_tolerance: population_cfg.attrition_morale_tolerance(),
        hardness_penalty_scale: population_cfg.hardness_penalty_scale(),
    };
    let walk = walk_inputs.walk_reach(
        wellbeing.migration.base_reach,
        config.map_topology.wrap_horizontal,
    );
    let culture_terms = resolve_culture_terms(
        &mut cohorts,
        &tiles,
        &belief,
        &walk,
        &walk_inputs.roads,
        walk_inputs.rights.treaties(),
        &wellbeing.culture,
    );
    let cohesion_terms = resolve_cohesion_terms(&cohorts, &tiles, &belief, &wellbeing.cohesion);
    let fresh_water_terms = resolve_fresh_water_terms(
        &cohorts,
        &tiles,
        &walk_inputs.tile_registry,
        config.map_topology.wrap_horizontal,
        population_cfg.fresh_water_morale_bonus(),
    );
    for (entity, mut cohort, labor, band_id, mut accumulator) in cohorts.iter_mut() {
        // Age the band every turn, before any early-out, so a band whose home tile briefly can't be
        // resolved still reports how long it has been simulated.
        cohort.age_turns = cohort.age_turns.saturating_add(1);
        let Ok(tile) = tiles.get(cohort.home) else {
            cohort.morale = scalar_zero();
            continue;
        };
        let terrain_profile = terrain_definition(tile.terrain);
        let temperature = tile.temperature;
        // Place-based (negative) morale terms, from the one shared source (also the snapshot's
        // `habitability`), so sim and snapshot never drift.
        let pressure =
            tile_morale_pressure(&terrain_profile, tile.temperature, &morale_pressure_cfg);
        // **Near / far from the ancestors**, resolved by the pre-pass: where the band STANDS —
        // `current_tile`, never `home`, for the reason the deaths source gives — and how its own
        // people tie it to its anchor. A band the pre-pass could not place reads `0` and a hop count
        // of `0`.
        let (culture, relay_hops) = culture_terms.get(&entity).map_or(
            (scalar_zero(), crate::belief_relay::DIRECT_HOPS as u8),
            |reading| (reading.term, reading.relay_hops),
        );
        // **A band too big to hold together**, resolved by the pre-pass: the band's own opening
        // head-count against its cohesion ceiling. A band the pre-pass could not place reads `0`.
        let cohesion = cohesion_terms
            .get(&entity)
            .copied()
            .unwrap_or(CohesionTerm {
                term: scalar_zero(),
                cohesion: CohesionReading::default(),
            });
        // The band's opening state for this turn's demographics, struck before morale because the
        // leadership term prices the SAME meal deficit the people die of (`meal_deficit_fraction`
        // is `advance_demographics`' own `deficit_fraction`).
        let food_before = cohort.stores.get(FOOD);
        let demographic_state = DemographicState {
            children: cohort.children,
            working: cohort.working,
            elders: cohort.elders,
            food_store: food_before,
            party_working: party_working.get(&entity).copied().unwrap_or_default(),
            reachable_store_food: store_food.get(&entity).copied().unwrap_or_default(),
        };
        // **The band judges its leader by what he delivers** (`leadership::judge_leader`): only a band
        // with a leader has the term. Its order readings are the band-orders wire's own, one turn old
        // (the labor pass resolves after this one - the same lag the fertility food flow reads), and
        // its hunger is this turn's real meal deficit.
        let leadership = leaderships
            .get(entity)
            .ok()
            .filter(|leadership| leadership.leader.is_some())
            .map(|_| {
                let axis = band_id.and_then(|band| {
                    culture_manager.band_layer_by_owner(CultureOwner::from_band(*band))
                });
                crate::leadership::judge_leader(
                    &wellbeing.leadership,
                    labor,
                    &cohort,
                    axis.map(|layer| {
                        layer.traits.values()[CultureTraitAxis::HierarchicalEgalitarian.index()]
                            .to_f32()
                            / CULTURE_TRAIT_SPAN
                    }),
                    meal_deficit_fraction(&demographic_state, &demo).to_f32(),
                    band_id.map_or(0, |band| {
                        proposal_book
                            .as_deref()
                            .map_or(0, |book| book.met_builds_ready(*band))
                    }),
                    store_food
                        .get(&entity)
                        .copied()
                        .unwrap_or_default()
                        .to_f32(),
                )
            })
            .unwrap_or_default();
        // Layer 1 (wellbeing): the morale delta is the signed sum of named contributors, so a
        // future factor is a new `MoraleFactor` variant + one field here — not a rewrite. The
        // contribution set doubles as the client's per-band morale breakdown. `unrest` = crisis
        // impacts + cultural sentiment (signed; may be positive); `culture` = near (+) / far (−)
        // from the band's ancestors.
        let contributions = MoraleContributions {
            settling: config.population_growth_rate,
            terrain: -pressure.terrain,
            climate: -pressure.cold,
            unrest: impacts.morale_delta + effects.morale_bias,
            culture,
            cohesion: cohesion.term,
            leadership: leadership.term,
            war: -cohort.pending_war_shock,
            fresh_water: fresh_water_terms
                .get(&entity)
                .copied()
                .unwrap_or_else(scalar_zero),
        };
        let morale_delta = contributions.total();
        // Attribute the dominant *negative* driver when morale fell (else `None`). Starvation is
        // intentionally excluded — it is surfaced through the days-of-food path, not morale.
        cohort.last_morale_delta = morale_delta;
        cohort.last_morale_cause = if morale_delta < scalar_zero() {
            contributions.dominant_negative_cause()
        } else {
            MoraleCause::None
        };
        cohort.last_morale_contributions = contributions;
        // The hop count `culture` was priced from — what the frame publishes, so it cannot be a
        // recount on positions this turn's movement changes later.
        cohort.last_belief_relay_hops = relay_hops;
        // The group and ceiling `cohesion` was priced from, published as priced.
        cohort.last_cohesion = cohesion.cohesion;
        cohort.pending_war_shock = scalar_zero();
        // What the leader was judged on, for the drift system and the Telling.
        cohort.last_leadership = leadership.reading;
        cohort.morale = (cohort.morale + morale_delta).clamp(scalar_zero(), scalar_one());

        // Layer 2 (wellbeing): map morale → the discontented share of the band. `0` at/above
        // `content_morale`, rising to `1` at/below `floor_morale`. Drives the productivity
        // modifier stack (this turn's payouts) and discontent-driven migration (below).
        cohort.discontent_fraction = discontent_fraction(cohort.morale, &wellbeing.discontent);

        // Demographic model: consume the band's local food, then resolve deaths, births,
        // maturation, and aging (see `advance_demographics`).
        let outcome = advance_demographics(
            demographic_state,
            band_food_flow(labor),
            temperature,
            max_cap_scalar,
            breeding.factor_for(entity),
            &demo,
        );
        cohort.children = outcome.state.children;
        cohort.working = outcome.state.working;
        cohort.elders = outcome.state.elders;
        // **The meal eats whatever is closest to rotting first** (#709): the lot with the least
        // time left under the band's own shelf lives, the class order (fastest rotting first) and
        // then the older lot breaking ties (`spoilage::plan_meal`). Food a pit lent the larder this
        // turn (`fixed_store::draw_from_stores`) is in the larder and eaten by the same order.
        // `advance_demographics` says how much; the store says which.
        let no_preservation = crate::spoilage::HeldPreservation::none();
        let (_, kept) = crate::spoilage::eat_least_time_left(
            &mut cohort.stores,
            food_before - outcome.state.food_store,
            &demo.keeping,
            held_by_band.get(&entity).unwrap_or(&no_preservation),
            kept_from_stored,
        );
        // **The kept share of the meal teaches storage** (#708), paid by `spoilage::rot_band_larders`
        // beside rot's half so storage practice is computed in exactly one place.
        cohort.last_food_kept = kept.to_f32();
        // The three factors behind this turn's births, parked for the snapshot exactly as
        // `last_morale_contributions` is: the player sees the inputs (larder, Food /turn) and the
        // effect (population), and this is the attribution between them.
        cohort.last_fertility_factors = outcome.fertility;
        // The food the people ACTUALLY ate this turn = the larder drop across `advance_demographics`
        // (consumption is its only `food_store` debit). This is the ledger's consumption term — it
        // reconciles the larder exactly, unlike a `food_demand` re-derived at capture on the *post*
        // turn brackets (which the same turn's births would inflate). See `last_food_consumption`.
        cohort.last_food_consumption = (food_before - outcome.state.food_store).to_f32();
        // **And what they NEEDED** — the same turn's `food_demand`, off the same call. Eaten is the
        // ledger term; need is what hunger is measured against. The two differ exactly when the
        // larder was short at meal time, which is the starving turn a band living hand-to-mouth has
        // every turn its take lands after the meal: `need − eaten` is published as the band's
        // shortfall, and the runway counts down need, never eaten.
        cohort.last_food_need = outcome.need.to_f32();
        cohort.fed_party_workers = party_working.get(&entity).copied().unwrap_or_default();
        cohort.sync_size();

        // **The cemetery** (`docs/plan_civilization_steps.md` §"The first pulls are not
        // productive"): every death while the band stands on a place adds to that place's belief.
        // The tile it STANDS on — `current_tile`, not `home` — because the dead are buried where
        // the band is. The FRACTIONAL total, not the whole-person events `push_demographic_events`
        // announces: belief is a continuous stock, so fractions accrue exactly, and a band with no
        // durable id or carry still buries its dead.
        if let Ok(standing) = tiles.get(cohort.current_tile) {
            belief.credit_deaths(
                standing.position,
                outcome.flows.total_deaths().to_f32(),
                &belief_cfg,
            );
        }

        // The flows the model just resolved become the player's world events, once each has
        // accumulated a whole person. A band with neither a durable id nor a carry cannot report
        // them — see the query's doc.
        if let (Some(band_id), Some(accumulator)) = (band_id, accumulator.as_mut()) {
            push_demographic_events(
                &mut event_log,
                tick.0,
                cohort.faction,
                *band_id,
                accumulator,
                &outcome.flows,
            );
        }
    }
    publish_breeding_readings(&mut cohorts, &breeding);
}

#[cfg(test)]
mod tile_morale_pressure_tests {
    use super::*;
    use crate::scalar::scalar_from_f32;
    use sim_runtime::TerrainType;

    /// Config matching the shipped defaults (`turn_pipeline_config.json` population block +
    /// `simulation_config.json` temperature levers) so the assertions track real tuning.
    fn shipped_cfg(ambient: f32) -> MoralePressureConfig {
        MoralePressureConfig {
            ambient_temperature: scalar_from_f32(ambient),
            temperature_morale_penalty: scalar_from_f32(0.004),
            temperature_morale_tolerance: scalar_from_f32(9.0),
            attrition_penalty_scale: scalar_from_f32(0.2),
            attrition_morale_tolerance: scalar_from_f32(0.05),
            hardness_penalty_scale: scalar_from_f32(0.05),
        }
    }

    #[test]
    fn karst_cavern_mouth_is_harsh() {
        let terrain = terrain_definition(TerrainType::KarstCavernMouth);
        let ambient = 0.5;
        // Temperature matches ambient → cold term is zero, so the total is the terrain drain.
        let pressure =
            tile_morale_pressure(&terrain, scalar_from_f32(ambient), &shipped_cfg(ambient));
        assert_eq!(pressure.cold, scalar_zero());
        // (attrition 0.30 - allowance 0.05) * 0.2 + (1.45 - 1.0) * 0.05 = 0.0725.
        let expected = scalar_from_f32(0.0725);
        assert!(
            (pressure.total() - expected).abs() < scalar_from_f32(0.0005),
            "cavern habitability {:?} should be ~0.0725",
            pressure.total().to_f32()
        );
    }

    #[test]
    fn temperature_tolerance_dead_band_yields_no_cold_drain() {
        let terrain = terrain_definition(TerrainType::AlluvialPlain);
        let ambient = 18.0;
        // Deviation within the 9° tolerance (|Δ| = 8°) → zero climate morale drain.
        let temperate = scalar_from_f32(ambient + 8.0);
        let pressure = tile_morale_pressure(&terrain, temperate, &shipped_cfg(ambient));
        assert_eq!(pressure.cold, scalar_zero());
    }

    #[test]
    fn temperature_beyond_tolerance_drains_linearly() {
        let terrain = terrain_definition(TerrainType::AlluvialPlain);
        let ambient = 18.0;
        // Pole-like tile at −5°: |Δ| = 23°, excess beyond tolerance = 23 − 9 = 14°.
        let polar = scalar_from_f32(-5.0);
        let pressure = tile_morale_pressure(&terrain, polar, &shipped_cfg(ambient));
        // 14 * 0.004 = 0.056.
        let expected = scalar_from_f32(0.056);
        assert!(
            (pressure.cold - expected).abs() < scalar_from_f32(0.0005),
            "cold drain {:?} should be ~0.056",
            pressure.cold.to_f32()
        );
    }
}

#[cfg(test)]
mod demographics_tests {
    use super::{
        active_temperature_tail, advance_demographics, death_fraction, dominant_death_cause,
        starvation_fraction, temperature_fraction, DemographicState, FoodFlow,
    };
    use crate::components::DeathCause;
    use crate::demographics_config::DemographicsConfig;
    use crate::scalar::{scalar_from_f32, scalar_from_u32, scalar_one, scalar_zero};

    /// A tile temperature (°) comfortably inside the survivable band, so no case below pays a
    /// temperature term it did not ask for.
    const MILD_TEMP: f32 = 18.0;
    const NO_CAP: u32 = 1_000_000_000;

    /// The extremes the two tails are **calibrated to** — each reaches `max_mortality` at its own.
    /// Deliberately beyond what the generator makes today (issue #622 widens the range to match):
    /// calibrating to today's narrower span would have to be redone the moment it widens, and would
    /// make every tile past today's floor kill at one identical rate once such tiles exist.
    const CALIBRATION_COLD_EXTREME_C: f32 = -57.0;
    const CALIBRATION_HEAT_EXTREME_C: f32 = 57.0;

    /// What `climate_temperature` can actually produce **today**: `latitude_base` runs
    /// `climate.polar_temp` (−5.0) to `equator_temp` (30.0), `elevation_lapse` removes up to
    /// `elevation_lapse_span` (12.0), and the element jitter spans −1.5 (Ferrite) to +1.0 (Lumina),
    /// both scaled by `element_jitter_scale` 0.25.
    const TODAYS_COLDEST_TILE_C: f32 = -18.5;
    const TODAYS_WARMEST_TILE_C: f32 = 31.0;

    /// The tile from the original bug report (#614), which read *Temperate* on the tile card while
    /// killing. Under the 0 ° onset it is **survivable**, which is the fix.
    const BUG_REPORT_TILE_C: f32 = 3.73;

    /// The tile from the playtest that forced the graded ramp: a band of 23 was losing 2.7 people a
    /// turn on it when the ramp saturated five degrees past the onset.
    const PLAYTEST_TILE_C: f32 = -1.9;

    /// How far past an onset the cold/heat attribution case places its two tiles. The **same**
    /// distance on both sides, read off each tail's own onset, so the only difference between the
    /// two cases is which side of the survivable band the tile is on. Far enough that the tail kills
    /// a measurable share, well short of either ceiling.
    const TAIL_EXCESS_DEGREES: f32 = 12.0;

    /// A larder far past one turn's demand for a [`COHORT`]-sized band (~13.6 food), so the food
    /// deficit is zero and the temperature term is the only thing killing.
    const FED_LARDER_FOOD: f32 = 1_000.0;

    /// The shipped temperature model's per-turn kill fraction for one bracket on a tile at
    /// `temperature`, read through the same seam the sim uses.
    fn temperature_death_at(temperature: f32, vulnerability: fn(&TailCfg) -> f32) -> f32 {
        let cfg = DemographicsConfig::default();
        temperature_fraction(
            active_temperature_tail(scalar_from_f32(temperature), &cfg).as_ref(),
            vulnerability,
        )
        .to_f32()
    }

    type TailCfg = crate::demographics_config::DemographicsTemperatureTail;

    /// The working-age bracket's rate — the model's 1.0× reference, so it *is* the base rate.
    fn base_rate_at(temperature: f32) -> f32 {
        temperature_death_at(temperature, |tail| tail.working_vulnerability)
    }

    fn state(children: f32, working: f32, elders: f32, food: f32) -> DemographicState {
        DemographicState {
            children: scalar_from_f32(children),
            working: scalar_from_f32(working),
            elders: scalar_from_f32(elders),
            food_store: scalar_from_f32(food),
            party_working: scalar_zero(),
            reachable_store_food: scalar_zero(),
        }
    }

    fn total(s: &DemographicState) -> f32 {
        (s.children + s.working + s.elders).to_f32()
    }

    /// Size of the sample cohorts below, in people. A round hundred so a bracket reads directly
    /// as a percentage.
    const COHORT: f32 = 100.0;

    /// A [`COHORT`]-person cohort in the shipped **opening shape** — `initial_distribution` from
    /// `demographics_config.json`, the same split `worldgen` seeds a band with. That split is the
    /// settled equilibrium of the shipped maturation / aging / elder-mortality rates, so a cohort
    /// built this way is not spending its first turns re-balancing brackets. Pinning a split here
    /// instead would measure the *seed*: an elder-heavy start sheds elders faster than workers age
    /// in, and a "does a fed band grow" case would read that transient as a shrinking band.
    fn shipped_cohort(food: f32) -> DemographicState {
        let dist = &DemographicsConfig::default().initial_distribution;
        state(
            COHORT * dist.children,
            COHORT * dist.working,
            COHORT * dist.elders,
            food,
        )
    }

    /// One turn with **no flow telemetry** — the neutral-trend path an unprojected cohort takes.
    fn run(s: DemographicState, temp: f32) -> DemographicState {
        run_with_flow(s, temp, None)
    }

    fn run_with_flow(s: DemographicState, temp: f32, flow: Option<FoodFlow>) -> DemographicState {
        advance_demographics(
            s,
            flow,
            scalar_from_f32(temp),
            scalar_from_u32(NO_CAP),
            scalar_one(),
            &DemographicsConfig::default(),
        )
        .state
    }

    /// A **childless** adult cohort of a band's rough scale (W 16.5 / E 4.5) — a fixed shape, not
    /// the shipped `initial_distribution`, so a demographic re-tune cannot silently move the
    /// fertility numbers every case below is expressed in multiples of. With no
    /// children there is no maturation out and no child deaths, so `children` after one turn **is**
    /// exactly that turn's births — the cleanest way to read fertility, which is what every
    /// factor test below is actually measuring.
    fn breeders(larder_turns: f32) -> DemographicState {
        state(0.0, 16.5, 4.5, larder_turns * BREEDER_DEMAND)
    }

    /// One turn's food demand for [`breeders`], derived from the same shared `food_demand` helper
    /// the sim uses rather than re-implemented here — `DemographicsConfig::default()` now parses
    /// the shipped `demographics_config.json` (issue #350), so deriving it from the config in hand
    /// tracks a re-tune of `per_capita_draw` automatically and only the pinned literal below has to
    /// move.
    fn breeder_demand() -> f32 {
        let cfg = DemographicsConfig::default();
        let s = state(0.0, 16.5, 4.5, 0.0);
        super::food_demand(s.children, s.working, s.elders, &cfg.consumption).to_f32()
    }

    /// = `0.16 × (16.5 + 4.5×0.8)` = `0.16 × 20.1`, pinned by `breeder_demand_matches` below.
    const BREEDER_DEMAND: f32 = 3.216;

    /// Births in one turn at the given steady income (no pens), off a childless cohort.
    fn births_at_income(larder_turns: f32, income_turns: f32) -> f32 {
        run_with_flow(
            breeders(larder_turns),
            MILD_TEMP,
            Some(FoodFlow {
                steady_income: scalar_from_f32(income_turns * BREEDER_DEMAND),
            }),
        )
        .children
        .to_f32()
    }

    /// Guards the `BREEDER_DEMAND` literal the larder/income helpers are expressed in multiples of.
    #[test]
    fn breeder_demand_matches() {
        assert!(
            (breeder_demand() - BREEDER_DEMAND).abs() < 1e-4,
            "BREEDER_DEMAND is stale: {}",
            breeder_demand()
        );
    }

    /// A well-fed, temperate cohort grows and eats from its larder.
    #[test]
    fn fed_cohort_grows_and_consumes_food() {
        let start = shipped_cohort(1_000.0);
        let out = run(start, MILD_TEMP);
        assert!(
            total(&out) > COHORT,
            "a fed cohort should grow: {}",
            total(&out)
        );
        assert!(
            out.food_store.to_f32() < 1_000.0,
            "food should be consumed from the larder"
        );
        // Births land in the children bracket.
        assert!(
            out.children.to_f32() > start.children.to_f32(),
            "births should raise children"
        );
    }

    /// With an empty larder the cohort starves — deaths across brackets, no births, larder stays 0.
    #[test]
    fn empty_larder_starves_the_cohort() {
        let start = shipped_cohort(0.0);
        let out = run(start, MILD_TEMP);
        assert!(
            total(&out) < 0.8 * COHORT,
            "starvation should sharply cut population: {}",
            total(&out)
        );
        assert!(out.food_store.to_f32().abs() < 1e-4, "larder stays empty");
        // Dependents (1.5× vulnerability) fall harder than working-age (1.0×).
        let child_survival = out.children.to_f32() / start.children.to_f32();
        let working_survival = out.working.to_f32() / start.working.to_f32();
        assert!(
            child_survival < working_survival,
            "children should die faster than workers: {child_survival} vs {working_survival}"
        );
    }

    /// Extreme cold kills across brackets even when the larder is full.
    #[test]
    fn cold_kills_even_when_fed() {
        let warm = run(shipped_cohort(1_000.0), MILD_TEMP);
        let cold = run(shipped_cohort(1_000.0), TODAYS_COLDEST_TILE_C);
        assert!(
            total(&cold) < total(&warm),
            "cold should reduce population vs temperate: {} vs {}",
            total(&cold),
            total(&warm)
        );
    }

    /// Births are morale-INDEPENDENT (wellbeing model): `advance_demographics` no longer takes
    /// morale, so a fed cohort still grows regardless of contentment — morale acts only through
    /// productivity + migration, never on births. This is the same fed grow case as
    /// `fed_cohort_grows_and_consumes_food`; it exists to lock the decoupling in place.
    #[test]
    fn births_are_morale_independent() {
        let start = shipped_cohort(1_000.0);
        let out = run(start, MILD_TEMP);
        assert!(
            out.children.to_f32() > start.children.to_f32(),
            "a fed cohort must still bear children with morale removed from the formula: {}",
            out.children.to_f32()
        );
    }

    /// The aggregate cap scales an over-large population back down.
    #[test]
    fn population_cap_clamps_total() {
        let start = state(100.0, 100.0, 100.0, 10_000.0);
        let out = advance_demographics(
            start,
            None,
            scalar_from_f32(MILD_TEMP),
            scalar_from_u32(50),
            scalar_one(),
            &DemographicsConfig::default(),
        )
        .state;
        assert!(
            (total(&out) - 50.0).abs() < 1.0,
            "total should clamp to the cap of 50: {}",
            total(&out)
        );
    }

    /// Starvation deaths scale with the deficit × vulnerability but never exceed the deficit that
    /// caused them — a 10 % food shortfall impacts at most 10 % of a bracket.
    #[test]
    fn starvation_never_exceeds_the_deficit_that_caused_it() {
        // Full deficit, rate 0.2, vuln 1.5 → 0.30, comfortably under the deficit of 1.0.
        let f = starvation_fraction(scalar_one(), scalar_from_f32(0.2), 1.5);
        assert!((f.to_f32() - 0.30).abs() < 1e-4);
        // A 10% deficit with a steep rate×vuln (0.8×1.5=1.2) is still capped at the 10% deficit.
        let bounded = starvation_fraction(scalar_from_f32(0.1), scalar_from_f32(0.8), 1.5);
        assert!(
            (bounded.to_f32() - 0.1).abs() < 1e-4,
            "a 10% deficit must impact at most 10%: {}",
            bounded.to_f32()
        );
    }

    /// ⛔ **HUNGER AND COLD COMBINE WITH `max`, NOT `+`.** A person can only die once, and the sum
    /// counted the starving-and-freezing ones twice over. Both arms are chosen so the two forms
    /// **disagree** — 0.30 against 0.05 sums to 0.35 but maxes to 0.30 — because a case where they
    /// happen to agree would pass under either model and prove nothing.
    #[test]
    fn hunger_and_cold_take_the_larger_term_never_their_sum() {
        let hunger_wins = death_fraction(scalar_from_f32(0.30), scalar_from_f32(0.05)).to_f32();
        assert!(
            (hunger_wins - 0.30).abs() < 1e-4,
            "starvation dominating should kill 0.30, not the 0.35 sum: {hunger_wins}"
        );
        let cold_wins = death_fraction(scalar_from_f32(0.02), scalar_from_f32(0.08)).to_f32();
        assert!(
            (cold_wins - 0.08).abs() < 1e-4,
            "cold dominating should kill 0.08, not the 0.10 sum: {cold_wins}"
        );
    }

    /// **The retired `min(.., 1.0)` clamp cannot fire under `max`** — each term is individually a
    /// fraction ≤ 1 (starvation by its deficit, cold by `max_mortality`), so their maximum is too.
    /// This is the worst case the shipped tuning can build: a total food deficit against cold at its
    /// own ceiling.
    #[test]
    fn the_worst_case_death_fraction_stays_a_fraction() {
        let cfg = DemographicsConfig::default();
        let starvation = starvation_fraction(
            scalar_one(),
            scalar_from_f32(cfg.scarcity.starvation_mortality),
            cfg.scarcity.child_vulnerability,
        );
        let cold = scalar_from_f32(cfg.cold.max_mortality);
        let worst = death_fraction(starvation, cold).to_f32();
        assert!(
            worst <= 1.0,
            "the combined fraction must stay a fraction without a clamp: {worst}"
        );
    }

    /// ⛔ **THE COLD RAMP IS GRADED, NOT BINARY.** At the old tuning the ceiling arrived five
    /// degrees past the then-6.0 ° onset, so essentially every cold tile killed at the maximum and a
    /// band of 23 on the −1.9 ° playtest tile lost 2.7 people a turn. The rate now climbs one thin
    /// slice per degree all the way to the calibration extreme, so distinct cold ground kills
    /// distinctly across every temperature a band can stand on.
    #[test]
    fn the_cold_ramp_grades_across_every_temperature_a_band_can_stand_on() {
        let cfg = DemographicsConfig::default();
        assert_eq!(
            base_rate_at(cfg.cold.onset_temp),
            0.0,
            "the onset temperature itself is free"
        );
        // Tile → the base rate the shipped calibration prices it at.
        for (temperature, expected) in [
            (PLAYTEST_TILE_C, 0.003325),
            (-10.0, 0.0175),
            (TODAYS_COLDEST_TILE_C, 0.032375),
            (-40.0, 0.07),
            (CALIBRATION_COLD_EXTREME_C, 0.09975),
        ] {
            let rate = base_rate_at(temperature);
            assert!(
                (rate - expected).abs() < 1e-5,
                "a {temperature} ° tile should cost a worker {expected}/turn, got {rate}"
            );
        }
        // Strictly increasing, degree by degree, over the whole span the calibration covers — the
        // property the old binary ramp failed, and one no single sample can express.
        let mut temperature = cfg.cold.onset_temp;
        while temperature > CALIBRATION_COLD_EXTREME_C {
            let warmer = base_rate_at(temperature);
            let colder = base_rate_at(temperature - 1.0);
            assert!(
                colder > warmer,
                "the ramp flattened between {temperature} ° and {} °: {warmer} vs {colder}",
                temperature - 1.0
            );
            temperature -= 1.0;
        }
    }

    /// ⛔ **THE CALIBRATION IS DELIBERATELY AHEAD OF THE MAP.** Each tail reaches `max_mortality` at
    /// its own target extreme (±57 °), which the generator does not yet produce — issue #622 widens
    /// the range to match. Anchoring instead to today's −18.5 ° floor would have to be redone the
    /// moment the range moved, and would flatten every colder tile onto one identical rate the day
    /// such tiles existed. So the ceiling is **out of reach at both ends today**, and that is the
    /// intended state rather than a miss.
    #[test]
    fn both_tails_reach_the_ceiling_at_their_calibration_extreme_and_not_on_todays_map() {
        let cfg = DemographicsConfig::default();
        for (extreme, tail, name) in [
            (CALIBRATION_COLD_EXTREME_C, &cfg.cold, "cold"),
            (CALIBRATION_HEAT_EXTREME_C, &cfg.heat, "heat"),
        ] {
            let rate = base_rate_at(extreme);
            assert!(
                (rate - tail.max_mortality).abs() < 1e-3,
                "the {name} tail should reach its {} ceiling at {extreme} °, got {rate}",
                tail.max_mortality
            );
        }
        // Judged against the tail each tile actually falls in — the caps differ, so a single
        // comparison would be the wrong question for one of them.
        for (tile, tail, name) in [
            (TODAYS_COLDEST_TILE_C, &cfg.cold, "coldest"),
            (TODAYS_WARMEST_TILE_C, &cfg.heat, "warmest"),
        ] {
            let rate = base_rate_at(tile);
            assert!(
                rate < tail.max_mortality,
                "today's {name} generable tile ({tile} °) must sit under its tail's ceiling,                  got {rate}"
            );
        }
    }

    /// ⛔ **THE TWO TAILS DIFFER IN ALL THREE PARAMETERS — THRESHOLD, SLOPE AND CEILING.** That is
    /// the whole reason the config split into two blocks: a symmetric tolerance around an ambient can
    /// express none of it, and it forced heat death to start at 30 °, a warm summer day.
    ///
    /// The ceilings are the load-bearing asymmetry: extreme heat is survivable with shade and water,
    /// where −57 ° demands shelter, fire and clothing, so the deadliest heat costs a band about a
    /// third of what the deadliest cold does. A future "restore symmetry" tidy-up fails here.
    #[test]
    fn the_heat_tail_has_its_own_onset_slope_and_ceiling() {
        let cfg = DemographicsConfig::default();
        assert!(
            cfg.heat.onset_temp > TODAYS_WARMEST_TILE_C,
            "the heat onset is deliberately ahead of the map (issue #622): {} vs {}",
            cfg.heat.onset_temp,
            TODAYS_WARMEST_TILE_C
        );
        assert_eq!(
            base_rate_at(TODAYS_WARMEST_TILE_C),
            0.0,
            "the hottest generable tile must be free — the tail is dormant by design"
        );
        assert!(
            cfg.heat.mortality_scale != cfg.cold.mortality_scale
                && cfg.heat.onset_temp != cfg.cold.onset_temp,
            "the tails must not share a slope or an onset"
        );
        assert!(
            cfg.heat.max_mortality < cfg.cold.max_mortality,
            "the deadliest heat must cost less than the deadliest cold: {} vs {}",
            cfg.heat.max_mortality,
            cfg.cold.max_mortality
        );
        // Hypothetical ground no map reaches today, priced by the heat tail rather than the cold one.
        for (temperature, expected) in [(45.0, 0.0088), (50.0, 0.0176), (55.0, 0.0264)] {
            let rate = base_rate_at(temperature);
            assert!(
                (rate - expected).abs() < 1e-5,
                "a {temperature} ° tile should cost a worker {expected}/turn, got {rate}"
            );
        }
    }

    /// ⛔ **THE COLD TAKES THE OLD FIRST.** One temperature, three fractions, in the model's order:
    /// elders worst, then children, workers least. Deliberately *not* `scarcity`'s ordering, which
    /// weights children and elders alike — starvation and cold do not hurt the same people equally,
    /// which is why cold carries its own vulnerability block.
    #[test]
    fn the_same_cold_takes_elders_hardest_and_workers_least() {
        let elders = temperature_death_at(TODAYS_COLDEST_TILE_C, |t| t.elder_vulnerability);
        let children = temperature_death_at(TODAYS_COLDEST_TILE_C, |t| t.child_vulnerability);
        let workers = temperature_death_at(TODAYS_COLDEST_TILE_C, |t| t.working_vulnerability);
        assert!(
            elders > children && children > workers,
            "cold must order the brackets elder > child > worker: {elders} / {children} / {workers}"
        );
    }

    /// ⛔ **`max_mortality` CAPS THE TILE'S BASE RATE, NOT THE BRACKET.** The multiplier is applied
    /// after the clamp, so each bracket's real ceiling is `max_mortality × vulnerability` — 10 % for
    /// workers, 12.5 % for children, 15 % for elders.
    ///
    /// The other ordering was tried and rejected, and this case is what would catch a silent revert
    /// to it. Clamping after the multiplier saturates elders at −38.1 ° and children at −45.7 °, so
    /// from −45.7 ° down every bracket lands on exactly the same number and the age ordering vanishes
    /// in the coldest ground on the map — the one place it is supposed to bite hardest.
    #[test]
    fn the_ceiling_caps_the_tiles_base_rate_and_the_brackets_stay_ordered_past_it() {
        let cold = &DemographicsConfig::default().cold;
        // The tile at which the BASE rate first reaches the cap; everything colder is on the flat.
        let base_saturation = cold.onset_temp - cold.max_mortality / cold.mortality_scale;
        let far_past = base_saturation - 20.0;

        assert!(
            (base_rate_at(far_past) - cold.max_mortality).abs() < 1e-4,
            "the base rate must sit on the cap well past saturation: {}",
            base_rate_at(far_past)
        );
        for (vulnerability, name) in [
            (cold.working_vulnerability, "working"),
            (cold.child_vulnerability, "child"),
            (cold.elder_vulnerability, "elder"),
        ] {
            let expected = cold.max_mortality * vulnerability;
            let rate = match name {
                "working" => temperature_death_at(far_past, |t| t.working_vulnerability),
                "child" => temperature_death_at(far_past, |t| t.child_vulnerability),
                _ => temperature_death_at(far_past, |t| t.elder_vulnerability),
            };
            assert!(
                (rate - expected).abs() < 1e-4,
                "the {name} bracket's own ceiling is cap × vulnerability = {expected}, got {rate}"
            );
        }
        // The point of capping the base rate: the ordering survives the flat.
        let elders = temperature_death_at(far_past, |t| t.elder_vulnerability);
        let children = temperature_death_at(far_past, |t| t.child_vulnerability);
        let workers = temperature_death_at(far_past, |t| t.working_vulnerability);
        assert!(
            elders > children && children > workers,
            "past the ceiling the brackets must STILL be ordered — a clamp after the multiplier \
             would have flattened them: {elders} / {children} / {workers}"
        );
    }

    /// **The vulnerabilities reach the shipped turn**, not just the helper: one fed cohort on cold
    /// ground loses a larger *share* of its children than of its workers. The elders' flow carries
    /// the flat old-age term as well, so it is netted out before the comparison rather than left to
    /// flatter the result.
    #[test]
    fn a_cold_turn_costs_the_brackets_unequally() {
        let cfg = DemographicsConfig::default();
        let start = shipped_cohort(1_000.0);
        let flows = advance_demographics(
            start,
            None,
            scalar_from_f32(TODAYS_COLDEST_TILE_C),
            scalar_from_u32(NO_CAP),
            scalar_one(),
            &cfg,
        )
        .flows;

        let child_share = flows.child_deaths.to_f32() / start.children.to_f32();
        let working_share = flows.working_deaths.to_f32() / start.working.to_f32();
        let elder_share =
            flows.elder_deaths.to_f32() / start.elders.to_f32() - cfg.elder_mortality_rate;
        assert!(
            elder_share > child_share && child_share > working_share,
            "a cold turn should cost elder > child > worker shares: \
             {elder_share} / {child_share} / {working_share}"
        );
    }

    /// ⛔ **THE CAUSE IS RESOLVED PER BRACKET, because the two terms now weight the brackets
    /// differently.** One band, one turn, one tile, one larder — and the workers die of cold while
    /// the children die of hunger. That is only reachable because children are 1.5× as vulnerable to
    /// starvation but only 1.25× to cold, so a single band-wide verdict would have to be wrong for
    /// somebody.
    #[test]
    fn hunger_and_cold_can_name_different_causes_in_the_same_band() {
        let cfg = DemographicsConfig::default();
        // A deficit chosen to sit between the two brackets' crossover points: on today's coldest
        // tile the worker term is 3.24 % and the child term 4.05 %, so against `starvation_mortality`
        // 0.2 the workers tip to cold below a 16.2 % deficit while the children tip to hunger above a
        // 13.5 % one. Anywhere in that window one band reports two different causes.
        const DEFICIT_FRACTION: f32 = 0.15;
        let opening = shipped_cohort(0.0);
        let demand = super::food_demand(
            opening.children,
            opening.working,
            opening.elders,
            &cfg.consumption,
        );
        let start = DemographicState {
            food_store: demand * scalar_from_f32(1.0 - DEFICIT_FRACTION),
            ..opening
        };
        let flows = advance_demographics(
            start,
            None,
            scalar_from_f32(TODAYS_COLDEST_TILE_C),
            scalar_from_u32(NO_CAP),
            scalar_one(),
            &cfg,
        )
        .flows;

        assert_eq!(
            flows.working_death_cause,
            DeathCause::Cold,
            "the workers' cold term beats their starvation term at this deficit"
        );
        assert_eq!(
            flows.child_death_cause,
            DeathCause::Hunger,
            "the children are hungrier than they are cold at the same deficit"
        );
    }

    /// ⛔ **THE TWO TAILS ARE TWO DIFFERENT DEATHS.** Freezing and baking share one arithmetic term,
    /// so a fraction alone cannot say which happened — before `DeathCause::Heat` existed, a band
    /// dying on 45 ° ground reported `cause=cold` and the feed read "died of heat" as "died of cold".
    ///
    /// The two cases differ in **nothing but which side of the survivable band the tile sits on**:
    /// same cohort, same full larder, the same [`TAIL_EXCESS_DEGREES`] past each onset. Any
    /// re-derivation of the side that gets the comparison backwards fails here and nowhere else.
    #[test]
    fn the_same_distance_past_each_onset_names_cold_one_way_and_heat_the_other() {
        let cfg = DemographicsConfig::default();
        let start = shipped_cohort(FED_LARDER_FOOD);
        let flows_at = |temperature: f32| {
            advance_demographics(
                start,
                None,
                scalar_from_f32(temperature),
                scalar_from_u32(NO_CAP),
                scalar_one(),
                &cfg,
            )
            .flows
        };

        let freezing = flows_at(cfg.cold.onset_temp - TAIL_EXCESS_DEGREES);
        let baking = flows_at(cfg.heat.onset_temp + TAIL_EXCESS_DEGREES);
        for (flows, expected, ground) in [
            (&freezing, DeathCause::Cold, "below the cold onset"),
            (&baking, DeathCause::Heat, "above the heat onset"),
        ] {
            assert_eq!(
                flows.working_death_cause,
                expected,
                "a fed worker dying {ground} died of {}",
                expected.as_str()
            );
            assert_eq!(
                flows.child_death_cause,
                expected,
                "a fed child dying {ground} died of {}",
                expected.as_str()
            );
            // The elders' flat `elder_mortality_rate` outweighs either tail at this distance, and
            // says so — the tail identity must not have displaced the old-age term.
            assert_eq!(
                flows.elder_death_cause,
                DeathCause::Age,
                "old age still outweighs the temperature term {ground}"
            );
        }
        // Both tails actually killed somebody — a pair of zero-death turns would agree on any cause.
        assert!(
            freezing.working_deaths > scalar_zero() && baking.working_deaths > scalar_zero(),
            "neither case is a live test if nobody died: {} / {}",
            freezing.working_deaths.to_f32(),
            baking.working_deaths.to_f32()
        );
    }

    /// **Ties go to `Hunger`, on both tails.** A band starving *and* freezing is a food problem the
    /// player can act on, and the tail's identity is the row's business only when the tail strictly
    /// wins. Old age is the same: it takes the row only when it beats both.
    #[test]
    fn a_tie_between_hunger_and_either_tail_still_reports_hunger() {
        let both = scalar_from_f32(0.05);
        let hair = scalar_from_f32(0.01);
        for cause in [DeathCause::Cold, DeathCause::Heat] {
            assert_eq!(
                dominant_death_cause(both, both, Some(cause), scalar_zero()),
                DeathCause::Hunger,
                "a tie against the {} tail belongs to hunger",
                cause.as_str()
            );
            assert_eq!(
                dominant_death_cause(both, both, Some(cause), both),
                DeathCause::Hunger,
                "a three-way tie including old age still belongs to hunger"
            );
            // …but a tail that strictly wins is named as itself, not as its sibling.
            assert_eq!(
                dominant_death_cause(both, both + hair, Some(cause), scalar_zero()),
                cause,
                "the winning tail names the death"
            );
        }
    }

    /// ⛔ **THE SURVIVABLE BAND IS SURVIVABLE END TO END.** Between the two onsets the temperature
    /// term is exactly zero — not small, zero — so a fed band on temperate ground buries nobody but
    /// its elders. Issue #614 was opened because the 6 ° cold onset cut three degrees off the bottom
    /// of the *Temperate* climate band, so a tile the card labelled temperate was killing; the
    /// [`BUG_REPORT_TILE_C`] tile from that report is no longer lethal, and that is the fix.
    #[test]
    fn nothing_between_the_two_onsets_costs_a_single_temperature_death() {
        let cfg = DemographicsConfig::default();
        for temperature in [
            cfg.cold.onset_temp,
            BUG_REPORT_TILE_C,
            MILD_TEMP,
            TODAYS_WARMEST_TILE_C,
            cfg.heat.onset_temp,
        ] {
            assert_eq!(
                base_rate_at(temperature),
                0.0,
                "a {temperature} ° tile is inside the survivable band and must be free"
            );
        }
        // And it reaches the shipped turn: a fed cohort on the bug report's tile loses nobody from
        // the two brackets without an old-age term.
        let flows = advance_demographics(
            shipped_cohort(FED_LARDER_FOOD),
            None,
            scalar_from_f32(BUG_REPORT_TILE_C),
            scalar_from_u32(NO_CAP),
            scalar_one(),
            &cfg,
        )
        .flows;
        assert_eq!(
            flows.child_deaths,
            scalar_zero(),
            "no child dies of a temperate turn on a full larder"
        );
        assert_eq!(
            flows.working_deaths,
            scalar_zero(),
            "no worker dies of a temperate turn on a full larder"
        );
    }

    // ---- Fertility factors: stock, flow, and the gate (#286) ----

    /// **The bug in #286.** A band with a fat larder but *zero income* used to breed at the full
    /// maximum rate — `surplus_ratio` saturated at a two-turn buffer, so eighteen of its twenty
    /// turns of runway were spent at peak fertility, accelerating into the cliff it was causing.
    /// The `trend` factor now damps it to a quarter (`net_ratio = −1` → `1 − 0.75 = 0.25`).
    #[test]
    fn a_fat_larder_with_collapsed_income_no_longer_breeds_at_full_speed() {
        // Same fat larder in both, so `reserve` is identical (saturated at 1.5) and only `trend`
        // differs: 0.25 against 1.0.
        let bleeding = births_at_income(20.0, 0.0);
        let steady = births_at_income(20.0, 1.0);
        assert!(
            (bleeding / steady - 0.25).abs() < 1e-3,
            "collapsed income should breed at ~25% of break-even: {bleeding} vs {steady}"
        );
    }

    /// Damp, **not** stop: a band in total food collapse still bears children while its larder
    /// lasts. Starvation mortality is the real consequence of a deficit — `trend.deficit_penalty`
    /// is the lever that would make flow stop growth outright (set it to 1.0).
    #[test]
    fn negative_flow_damps_growth_without_stopping_it() {
        let born = births_at_income(20.0, 0.0);
        assert!(
            born > 0.0,
            "a band still eating from its larder must bear children: {born}"
        );
    }

    /// Turning `deficit_penalty` up to 1.0 **does** stop growth outright — the damp-vs-stop call is
    /// a config change, not a code change.
    #[test]
    fn deficit_penalty_of_one_stops_growth_outright() {
        let mut cfg = DemographicsConfig::default();
        cfg.births.trend.deficit_penalty = 1.0;
        let out = advance_demographics(
            breeders(20.0),
            Some(FoodFlow {
                steady_income: scalar_zero(),
            }),
            scalar_from_f32(MILD_TEMP),
            scalar_from_u32(NO_CAP),
            scalar_one(),
            &cfg,
        )
        .state;
        assert!(
            out.children.to_f32().abs() < 1e-6,
            "deficit_penalty=1.0 should zero births on a collapsed income: {}",
            out.children.to_f32()
        );
    }

    /// The `hunger` gate is the only factor that reaches zero, and it outranks everything: an empty
    /// larder bears nobody even with income generous enough to peg `trend` at its 1.25 ceiling.
    #[test]
    fn an_empty_larder_bears_nobody_however_the_modifiers_read() {
        let born = births_at_income(0.0, 3.0);
        assert!(
            born.abs() < 1e-6,
            "no food eaten → no births regardless of the modifiers: {born}"
        );
    }

    /// **The attribution must be honest.** The three factors are exported so the client can explain
    /// slow growth, which is only worth anything if they *are* the explanation: their product times
    /// `birth_rate` times the working bracket must reproduce the births the same call actually made.
    /// A drifting breakdown that adds up to the wrong answer is worse than no breakdown, so this
    /// pins the returned set against the observed outcome rather than against a re-derivation.
    ///
    /// Run on a **collapsed-income** band — the case the whole model exists for, and the one where
    /// all three factors are simultaneously off their neutral values.
    #[test]
    fn the_returned_factors_multiply_out_to_the_births_they_explain() {
        let cfg = DemographicsConfig::default();
        let start = breeders(20.0);
        let outcome = advance_demographics(
            start,
            Some(FoodFlow {
                steady_income: scalar_zero(),
            }),
            scalar_from_f32(MILD_TEMP),
            scalar_from_u32(NO_CAP),
            scalar_one(),
            &cfg,
        );
        // `breeders` is childless, so this turn's `children` IS the births (no maturation out, and a
        // fed band takes no child deaths).
        let births = outcome.state.children.to_f32();
        let explained = (start.working
            * scalar_from_f32(cfg.births.birth_rate)
            * outcome.fertility.multiplier())
        .to_f32();
        assert!(
            (births - explained).abs() < 1e-6,
            "the exported factors must explain the births they came with: {births} vs {explained}"
        );
        // ...and it is a real three-factor product, not a coincidence of neutral values.
        assert!(
            outcome.fertility.trend < scalar_one() && outcome.fertility.reserve > scalar_one(),
            "a collapsed-income band with a fat larder should read trend < 1 < reserve: {:?}",
            outcome.fertility
        );
    }

    /// The mirror bug: a band whose income exactly covers consumption is *fine*, and used to be
    /// read as poor purely for not hoarding. It now scores a `trend` of 1.0 and out-breeds an
    /// identically-provisioned band whose income has collapsed.
    #[test]
    fn a_self_sufficient_thin_larder_out_breeds_a_draining_one() {
        let fed = births_at_income(1.5, 1.0);
        let draining = births_at_income(1.5, 0.0);
        assert!(
            fed > draining,
            "break-even income should out-breed collapsed income at the same larder: {fed} vs {draining}"
        );
    }

    /// `trend` is two-sided: real surplus *raises* fertility above break-even, so provisioning well
    /// is rewarded rather than merely not-punished. Income at 1.5× demand is `net_ratio = 0.5`,
    /// exactly the shipped `surplus_saturation` → the full 1.25 bonus.
    #[test]
    fn surplus_income_breeds_faster_than_break_even() {
        let surplus = births_at_income(20.0, 1.5);
        let break_even = births_at_income(20.0, 1.0);
        assert!(
            (surplus / break_even - 1.25).abs() < 1e-3,
            "net-positive food should raise fertility by the surplus gain: {surplus} vs {break_even}"
        );
    }

    /// **No data is not a famine.** A cohort no turn has resolved has empty yield telemetry; reading
    /// that as zero income would suppress its births. `None` must score a neutral `trend` —
    /// *exactly* break-even, not merely "better than starving".
    #[test]
    fn missing_flow_telemetry_reads_neutral_not_starving() {
        let no_data = run(breeders(20.0), MILD_TEMP).children.to_f32();
        let zero_income = births_at_income(20.0, 0.0);
        let break_even = births_at_income(20.0, 1.0);
        assert!(
            no_data > zero_income,
            "unprojected flow must not be read as a deficit: {no_data} vs {zero_income}"
        );
        assert!(
            (no_data - break_even).abs() < 1e-6,
            "neutral trend should equal a break-even trend: {no_data} vs {break_even}"
        );
    }

    /// **KEEPING PENS DOES NOT MAKE A BAND HUNGRY.** A pen eats grass and hay, never the larder, so
    /// however many animals a band keeps its people's flow reads off its own income alone — a band at
    /// break-even income is at break-even, not in deficit.
    ///
    /// The retired `FoodFlow::pen_feed_upkeep` subtracted the pens' bread bill here, which is the
    /// fertility half of the same modelling error: your animals' appetite suppressed your births.
    #[test]
    fn a_bands_flow_reads_off_its_own_income_and_nothing_its_pens_ate() {
        let at_break_even = run_with_flow(
            breeders(20.0),
            MILD_TEMP,
            Some(FoodFlow {
                steady_income: scalar_from_f32(BREEDER_DEMAND),
            }),
        )
        .children
        .to_f32();
        let without = births_at_income(20.0, 1.0);
        assert!(
            (at_break_even - without).abs() < 1e-6,
            "a break-even band is at break-even whatever it keeps: {at_break_even} vs {without}"
        );
    }

    /// The `reserve` saturation bar is a config lever, and `saturation_turns = 1.0` reproduces the
    /// retired hardcoded behaviour exactly — a two-turn buffer reading as maximum surplus.
    #[test]
    fn reserve_saturation_turns_reproduces_the_old_curve_at_one() {
        let mut cfg = DemographicsConfig::default();
        cfg.births.reserve.saturation_turns = 1.0;
        // Larder = 2 turns of demand: one eaten, one left → `reserve_turns == 1` → saturated.
        let old_curve = advance_demographics(
            breeders(2.0),
            None,
            scalar_from_f32(MILD_TEMP),
            scalar_from_u32(NO_CAP),
            scalar_one(),
            &cfg,
        )
        .state
        .children
        .to_f32();
        let fat = run(breeders(20.0), MILD_TEMP).children.to_f32();
        assert!(
            (old_curve - fat).abs() < 1e-6,
            "at saturation_turns=1 a two-turn buffer should match a full larder: {old_curve} vs {fat}"
        );
        // ...and the shipped 10-turn bar is what makes those two differ.
        let thin_now = run(breeders(2.0), MILD_TEMP).children.to_f32();
        assert!(
            thin_now < fat,
            "at the shipped bar a two-turn buffer must NOT read as a full larder: {thin_now} vs {fat}"
        );
    }

    /// A childless cohort matures no one, but working-age still ages into elders.
    #[test]
    fn aging_moves_workers_into_elders() {
        let start = state(0.0, 100.0, 0.0, 10_000.0);
        let out = run(start, MILD_TEMP);
        assert!(out.elders.to_f32() > 0.0, "workers should age into elders");
    }

    /// Turns of burn-in before growth is read. Elders are a pure sink, so a band approaches its
    /// stable elder *share* at a rate set by `elder_mortality_rate` itself; reading growth before
    /// that transient has decayed would measure the transient rather than the model's rate.
    const BURN_IN_TURNS: u32 = 300;

    /// Growth-per-turn agreement bar. The two runs carry different absolute populations, so their
    /// per-turn flows quantize differently against `Scalar`'s six decimal places; this is that
    /// noise floor with room to spare, and is orders of magnitude below any real rate difference.
    const GROWTH_AGREEMENT: f32 = 1e-4;

    /// The elder shares must separate by at least this factor. The model puts them ~2.6× apart at
    /// the two rates below, so the bar leaves headroom while still refusing a run where the two
    /// shares have quietly converged.
    const MIN_SHARE_RATIO: f32 = 2.0;

    /// An elder share below this reads as "nobody is ageing" rather than "elders are short-lived".
    const LIVE_ELDER_SHARE: f32 = 0.01;

    /// Runs a permanently-fed band forward to its settled shape and returns
    /// `(growth per turn, elder share)`.
    ///
    /// The larder is topped up to **exactly** that turn's demand, so every run reads `hunger = 1`
    /// (eaten in full) and `reserve = 1` (nothing banked) and fertility is the bare `birth_rate`.
    /// A fixed fat larder instead would let the two runs' differing food *demands* move their
    /// reserve factor and hence their births — which would confound the very coupling this case
    /// exists to deny.
    fn settled_growth_and_elder_share(elder_mortality_rate: f32) -> (f32, f32) {
        let cfg = DemographicsConfig {
            elder_mortality_rate,
            ..DemographicsConfig::default()
        };
        let mut s = shipped_cohort(0.0);
        let mut before = total(&s);
        for _ in 0..=BURN_IN_TURNS {
            before = total(&s);
            s.food_store = super::food_demand(s.children, s.working, s.elders, &cfg.consumption);
            s = advance_demographics(
                s,
                None,
                scalar_from_f32(MILD_TEMP),
                scalar_from_u32(NO_CAP),
                scalar_one(),
                &cfg,
            )
            .state;
        }
        (total(&s) / before, s.elders.to_f32() / total(&s))
    }

    /// **`elder_mortality_rate` sets how large the elder bracket is, not how fast the band grows.**
    /// Elders neither work nor bear children and nothing leaves the bracket except death, so
    /// births (`working × fertility`) and the child/working flows never read the elder count: the
    /// rate does not appear in the growth rate at all. That is what makes shortening old age a
    /// composition change rather than a growth re-tune in disguise.
    ///
    /// Asserted as a **pairing** — the growth rates must agree *while* the elder shares stay far
    /// apart and both stay real. A sim that had stopped ageing anyone into the elder bracket would
    /// satisfy "growth agrees" trivially, and that is the failure the pairing is here to catch.
    #[test]
    fn elder_mortality_moves_the_elder_share_and_not_the_growth_rate() {
        // The shipped rate against a much longer old age — a >3× spread in how fast elders die.
        let (short_growth, short_share) = settled_growth_and_elder_share(0.20);
        let (long_growth, long_share) = settled_growth_and_elder_share(0.06);

        assert!(
            (short_growth - long_growth).abs() < GROWTH_AGREEMENT,
            "elder mortality must not move growth: {short_growth} vs {long_growth} per turn"
        );
        assert!(
            long_share > MIN_SHARE_RATIO * short_share,
            "a longer old age must leave a materially larger elder share: {long_share} vs {short_share}"
        );
        assert!(
            short_share > LIVE_ELDER_SHARE,
            "both runs must still be ageing people into the elder bracket: {short_share}"
        );
    }
}

#[cfg(test)]
mod breeding_ceiling_tests {
    use super::*;

    /// A breeding population's would-be births this turn, in people.
    const WOULD_BE_BIRTHS: f32 = 4.0;
    /// Room under the ceiling for half of them.
    const HALF_THE_ROOM: f32 = 2.0;
    /// A temperate tile, inside both temperature onsets.
    const MILD_TEMP: f32 = 18.0;
    /// A population cap no fixture here reaches.
    const NO_CAP: u32 = 1_000_000;
    const FREE_BREEDING_AT: u32 = 500;

    fn people(value: f32) -> Scalar {
        scalar_from_f32(value)
    }

    #[test]
    fn no_headroom_stops_every_birth() {
        assert_eq!(
            ceiling_factor(scalar_zero(), people(WOULD_BE_BIRTHS)),
            scalar_zero()
        );
    }

    /// Nobody would be born, so there is nothing to withhold — and no division by zero.
    #[test]
    fn no_would_be_births_reads_neutral() {
        assert_eq!(ceiling_factor(scalar_zero(), scalar_zero()), scalar_one());
        assert_eq!(
            ceiling_factor(people(HALF_THE_ROOM), scalar_zero()),
            scalar_one()
        );
    }

    #[test]
    fn room_for_every_birth_reads_neutral() {
        assert_eq!(
            ceiling_factor(people(WOULD_BE_BIRTHS), people(WOULD_BE_BIRTHS)),
            scalar_one()
        );
        assert_eq!(
            ceiling_factor(people(WOULD_BE_BIRTHS * 2.0), people(WOULD_BE_BIRTHS)),
            scalar_one()
        );
    }

    /// **The free-breeding threshold's edge.** An unlatched population's ceiling never exceeds
    /// `free_breeding_at` however many lines it holds (births run to it and no further); a latched
    /// people has no ceiling (`None`), and its factor is `1` at any head-count.
    #[test]
    fn the_effective_ceiling_stops_at_the_free_breeding_size() {
        let free_at = std::num::NonZeroU32::new(FREE_BREEDING_AT).unwrap();
        let under = crate::lineage::effective_breeding_ceiling(FREE_BREEDING_AT - 1, free_at);
        let over = crate::lineage::effective_breeding_ceiling(FREE_BREEDING_AT * 3, free_at);
        assert_eq!(under, FREE_BREEDING_AT - 1);
        assert_eq!(
            over, FREE_BREEDING_AT,
            "a union x K above 500 lets births run to 500"
        );

        let crowded = scalar_from_u32(FREE_BREEDING_AT * 2);
        assert_eq!(
            breeding_factor(Some(over), crowded, people(WOULD_BE_BIRTHS)),
            scalar_zero(),
            "unlatched, a population above its effective ceiling still bears nobody"
        );
        assert_eq!(
            breeding_factor(None, crowded, people(WOULD_BE_BIRTHS)),
            scalar_one(),
            "latched, no head-count withholds a birth"
        );
    }

    #[test]
    fn partial_headroom_shares_out_exactly_the_room() {
        let factor = ceiling_factor(people(HALF_THE_ROOM), people(WOULD_BE_BIRTHS));
        assert_eq!(factor, people(HALF_THE_ROOM / WOULD_BE_BIRTHS));
        assert!(people(WOULD_BE_BIRTHS) * factor <= people(HALF_THE_ROOM));
    }

    /// Truncating fixed point never lets the shared-out births overshoot the room, whatever the
    /// split: three bands' births scaled by one factor sum to at most the headroom.
    #[test]
    fn the_shared_room_is_never_overshot() {
        let births = [people(1.234_567), people(0.765_432), people(2.111_111)];
        let total = births.iter().fold(scalar_zero(), |sum, birth| sum + *birth);
        let headroom = people(1.0);
        let factor = ceiling_factor(headroom, total);
        let born = births
            .iter()
            .fold(scalar_zero(), |sum, birth| sum + *birth * factor);
        assert!(born <= headroom, "{born:?} born into {headroom:?} of room");
    }

    /// **The ceiling is a fertility factor and attributes the births it stopped.** A capped turn
    /// publishes `ceiling` on the factors, the factors still multiply out to the births made, and
    /// nothing but the newborns differs from the same turn uncapped — the ceiling never kills.
    #[test]
    fn a_capped_turn_withholds_only_births_and_says_so() {
        let cfg = DemographicsConfig::default();
        let start = DemographicState {
            children: people(10.0),
            working: people(20.0),
            elders: people(5.0),
            food_store: people(1_000.0),
            party_working: scalar_zero(),
            reachable_store_food: scalar_zero(),
        };
        let run = |ceiling: Scalar| {
            advance_demographics(
                start,
                None,
                scalar_from_f32(MILD_TEMP),
                scalar_from_u32(NO_CAP),
                ceiling,
                &cfg,
            )
        };
        let open = run(scalar_one());
        let capped = run(scalar_zero());
        assert_eq!(capped.fertility.ceiling, scalar_zero());
        assert_eq!(capped.flows.births, scalar_zero());
        assert!(
            open.flows.births > scalar_zero(),
            "liveness: a fed band breeds"
        );
        assert_eq!(capped.state.working, open.state.working);
        assert_eq!(capped.state.elders, open.state.elders);
        assert_eq!(capped.flows.total_deaths(), open.flows.total_deaths());
        assert_eq!(
            open.state.children - capped.state.children,
            open.flows.births,
            "the only people a capped turn lacks are the ones it did not bear"
        );
        assert_eq!(
            open.fertility.multiplier(),
            open.fertility.food_multiplier(),
            "an open ceiling reads 1 in the product"
        );
    }
}

/// `band_food_flow`'s no-data-vs-genuine-zero disambiguation (#286). An empty `last_yields` alone
/// cannot tell an unresolved cohort from an idle one — and the two must read oppositely.
#[cfg(test)]
mod food_flow_tests {
    use super::band_food_flow;
    use crate::components::{
        LaborAllocation, LaborAssignment, LaborTarget, SourcePriority, SourceYield, TakeSelection,
    };

    use bevy::math::UVec2;

    fn forage_assignment() -> LaborAssignment {
        LaborAssignment {
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: Some(4),
            staffing: Default::default(),
            target: LaborTarget::Forage {
                tile: UVec2::new(0, 0),
                floor: 0.5,
                species: None,
                take_species: TakeSelection::EVERYTHING,
            },
            workers: 4,
            kit: None,
            priority: SourcePriority::default(),
        }
    }

    /// A band with no labor component at all has no flow reading.
    #[test]
    fn no_labor_allocation_is_no_data() {
        assert!(band_food_flow(None).is_none());
    }

    /// **A cohort with intent but no reading**: staffed assignments, and no turn has written their
    /// telemetry yet. This must read as *not projected* rather than as zero income.
    #[test]
    fn staffed_assignments_without_telemetry_are_no_data() {
        let labor = LaborAllocation {
            militia: 0,
            assignments: vec![forage_assignment()],
            last_yields: Vec::new(),
            last_food_left_behind: 0.0,
            last_roadwork_demand: 0.0,
            last_roadwork_supplied: 0.0,
            last_keeping_issued: Default::default(),
            goals: Default::default(),
            last_pool_toe: Vec::new(),
            last_build_toe: Vec::new(),
            last_pool_crew: Vec::new(),
            last_fodder_need: 0.0,
            last_fodder_inflow: 0.0,
            last_fodder_drain: 0.0,
            last_pen_fodder_need: 0.0,
            last_material_need: Default::default(),
            last_road_material_bill: Default::default(),
            last_build_material_draw: Default::default(),
            orders: Default::default(),
            order_rows: Default::default(),
            adopt_pending: Default::default(),
            handed_rows: Default::default(),
            keep_shares: Default::default(),
            keep_sustainable: Default::default(),
            keep_unlisted_heads: Default::default(),
            food_short: Default::default(),
            keep_build_sites: Default::default(),
            keep_reach: Default::default(),
            order_pool: Default::default(),
            food_focus_turns: Default::default(),
            unannounced_takeover: Default::default(),
            last_keep_site: Default::default(),
            last_material_income: Default::default(),
            material_shortfall_warned: Vec::new(),
            bench_short_warned: Vec::new(),
            last_food_transfers: Default::default(),
            last_fodder_transfers: Default::default(),
            last_transfer_crossings: Vec::new(),
            upkeep_fund_mode: crate::intensification::UpkeepFundMode::default(),
            builds: Vec::new(),
            repairs: Vec::new(),
            repairs_stopped: Vec::new(),
            build_crews: Vec::new(),
            homeward: Vec::new(),
            scout_lending: Default::default(),
            skill: Default::default(),
            militia_in_battle: 0,
        };
        assert!(
            band_food_flow(Some(&labor)).is_none(),
            "unwritten telemetry must not be read as zero income"
        );
    }

    /// **A genuinely idle band**: no assignments means it really does produce nothing, so the same
    /// empty `last_yields` is a fact rather than missing data.
    #[test]
    fn an_idle_band_reports_a_real_zero_income() {
        let labor = LaborAllocation::default();
        let flow = band_food_flow(Some(&labor)).expect("an idle band has a real zero flow");
        assert_eq!(flow.steady_income.to_f32(), 0.0);
    }

    /// The steady income sums per-source `realized` — the forward-projected smooth value — and
    /// never the lumpy `actual`, so fertility can't sawtooth with whole-animal hunt timing.
    #[test]
    fn steady_income_sums_realized_not_actual() {
        let labor = LaborAllocation {
            militia: 0,
            assignments: vec![forage_assignment(), forage_assignment()],
            last_yields: vec![
                SourceYield {
                    actual: 12.0,
                    realized: 2.0,
                    ..SourceYield::ZERO
                },
                SourceYield {
                    actual: 0.0,
                    realized: 3.0,
                    ..SourceYield::ZERO
                },
            ],
            last_food_left_behind: 0.0,
            last_roadwork_demand: 0.0,
            last_roadwork_supplied: 0.0,
            last_keeping_issued: Default::default(),
            goals: Default::default(),
            last_pool_toe: Vec::new(),
            last_build_toe: Vec::new(),
            last_pool_crew: Vec::new(),
            last_fodder_need: 0.0,
            last_fodder_inflow: 0.0,
            last_fodder_drain: 0.0,
            last_pen_fodder_need: 0.0,
            last_material_need: Default::default(),
            last_road_material_bill: Default::default(),
            last_build_material_draw: Default::default(),
            orders: Default::default(),
            order_rows: Default::default(),
            adopt_pending: Default::default(),
            handed_rows: Default::default(),
            keep_shares: Default::default(),
            keep_sustainable: Default::default(),
            keep_unlisted_heads: Default::default(),
            food_short: Default::default(),
            keep_build_sites: Default::default(),
            keep_reach: Default::default(),
            order_pool: Default::default(),
            food_focus_turns: Default::default(),
            unannounced_takeover: Default::default(),
            last_keep_site: Default::default(),
            last_material_income: Default::default(),
            material_shortfall_warned: Vec::new(),
            bench_short_warned: Vec::new(),
            last_food_transfers: Default::default(),
            last_fodder_transfers: Default::default(),
            last_transfer_crossings: Vec::new(),
            upkeep_fund_mode: crate::intensification::UpkeepFundMode::default(),
            builds: Vec::new(),
            repairs: Vec::new(),
            repairs_stopped: Vec::new(),
            build_crews: Vec::new(),
            homeward: Vec::new(),
            scout_lending: Default::default(),
            skill: Default::default(),
            militia_in_battle: 0,
        };
        let flow = band_food_flow(Some(&labor)).expect("projected telemetry is real data");
        assert!(
            (flow.steady_income.to_f32() - 5.0).abs() < 1e-4,
            "should sum realized (2+3), not actual (12+0): {}",
            flow.steady_income.to_f32()
        );
    }

    /// A need row (follow-the-herd hunt) contributes its `sustainable`, not its lumpy `realized`
    /// (0 on a waiting turn); an ordinary row still contributes `realized`.
    #[test]
    fn need_row_contributes_sustainable_to_steady_income() {
        let need = LaborAssignment {
            target: LaborTarget::Hunt {
                fauna_id: "herd".to_string(),
                floor: 0.5,
                move_with_herd: true,
                leave_kill: false,
            },
            workers: 0,
            max_workers: None,
            ..forage_assignment()
        };
        assert!(need.is_need_row());
        let mut labor = LaborAllocation {
            assignments: vec![need, forage_assignment()],
            ..Default::default()
        };
        labor.last_yields = vec![
            SourceYield {
                realized: 0.0,
                sustainable: 2.88,
                ..SourceYield::ZERO
            },
            SourceYield {
                realized: 3.0,
                sustainable: 9.0,
                ..SourceYield::ZERO
            },
        ];
        let flow = band_food_flow(Some(&labor)).expect("telemetry present");
        assert!(
            (flow.steady_income.to_f32() - 5.88).abs() < 1e-4,
            "need row at sustainable (2.88) + ordinary row at realized (3): {}",
            flow.steady_income.to_f32()
        );
    }
}

#[cfg(test)]
mod death_event_tests {
    //! The pooled death carry: one carry across three brackets, labelled by the dominant
    //! contributor. These drive `push_demographic_events` directly, because the property at stake
    //! is about *how the carries combine* and a full turn would hide it behind the model's own
    //! rates.
    use super::push_demographic_events;
    use crate::components::{DeathCause, DemographicFlowAccumulator};
    use crate::orders::FactionId;
    use crate::resources::CommandEventLog;
    use crate::scalar::{scalar_from_f32, scalar_zero};
    use crate::systems::population::DemographicFlows;
    use crate::BandId;

    const TICK: u64 = 7;
    const FACTION: FactionId = FactionId(1);
    const BAND: BandId = BandId(3);

    fn deaths(child: f32, working: f32, elder: f32) -> DemographicFlows {
        DemographicFlows {
            births: scalar_zero(),
            maturations: scalar_zero(),
            agings: scalar_zero(),
            child_deaths: scalar_from_f32(child),
            working_deaths: scalar_from_f32(working),
            elder_deaths: scalar_from_f32(elder),
            child_death_cause: DeathCause::Cold,
            working_death_cause: DeathCause::Cold,
            elder_death_cause: DeathCause::Age,
        }
    }

    fn push(
        log: &mut CommandEventLog,
        carry: &mut DemographicFlowAccumulator,
        flows: &DemographicFlows,
    ) {
        push_demographic_events(log, TICK, FACTION, BAND, carry, flows);
    }

    fn died_details(log: &CommandEventLog) -> Vec<String> {
        log.iter()
            .filter(|entry| entry.kind == crate::resources::CommandEventKind::Died)
            .filter_map(|entry| entry.detail.clone())
            .collect()
    }

    /// **A loss spread across all three brackets is announced when the BAND loses a person**, not
    /// when one bracket alone does. 0.4 + 0.4 + 0.3 is 1.1 people gone; three separate carries each
    /// sit below 1 and say nothing.
    #[test]
    fn a_loss_spread_across_brackets_still_reports_a_whole_person() {
        let mut log = CommandEventLog::default();
        let mut carry = DemographicFlowAccumulator::default();

        push(&mut log, &mut carry, &deaths(0.4, 0.4, 0.3));

        let details = died_details(&log);
        assert_eq!(
            details.len(),
            1,
            "1.1 people lost is one event: {details:?}"
        );
        assert!(
            details[0].contains("count=1"),
            "the count is the whole people the band lost: {details:?}"
        );
        assert!(
            carry.deaths.to_f32() > 0.09 && carry.deaths.to_f32() < 0.11,
            "and the 0.1 remainder rides on: {}",
            carry.deaths.to_f32()
        );
    }

    /// **A remainder is never stranded by a flow that stops.** The cold snap kills 0.6 of a person
    /// and ends; months later hunger takes 0.5 more. Pooled, that is a person and it is reported.
    /// With a carry per bracket the cold 0.6 would sit unreported forever, because nothing further
    /// ever accrues to that bracket to push it over.
    #[test]
    fn a_remainder_left_by_a_stopped_flow_is_paid_off_by_a_later_one() {
        let mut log = CommandEventLog::default();
        let mut carry = DemographicFlowAccumulator::default();

        push(&mut log, &mut carry, &deaths(0.0, 0.0, 0.6));
        assert!(
            died_details(&log).is_empty(),
            "0.6 of a person is still nobody"
        );

        // The cold term is gone for good; a different bracket starves much later.
        push(&mut log, &mut carry, &deaths(0.5, 0.0, 0.0));

        let details = died_details(&log);
        assert_eq!(
            details.len(),
            1,
            "the stranded 0.6 is paid off by the later 0.5: {details:?}"
        );
        assert!(details[0].contains("count=1"), "{details:?}");
    }

    /// **The dominant contributor since the last crossing names the row.** The count is exact
    /// across brackets; `bracket=`/`cause=` are an attribution, and they name the bracket that
    /// actually did most of the dying — with the cause recorded on the turn it happened.
    #[test]
    fn the_largest_contributor_names_the_row_and_supplies_the_cause() {
        let mut log = CommandEventLog::default();
        let mut carry = DemographicFlowAccumulator::default();

        push(&mut log, &mut carry, &deaths(0.1, 0.2, 0.8));

        let details = died_details(&log);
        assert_eq!(details.len(), 1);
        assert!(
            details[0].contains("bracket=elder") && details[0].contains("cause=age"),
            "the elders contributed most and their recorded cause was old age: {details:?}"
        );
    }

    /// **Contributions reset at the crossing**, so the next event describes the deaths *it* is
    /// announcing rather than every death since the band was founded.
    #[test]
    fn the_contributions_reset_when_a_crossing_reports() {
        let mut log = CommandEventLog::default();
        let mut carry = DemographicFlowAccumulator::default();

        // Elders dominate the first crossing.
        push(&mut log, &mut carry, &deaths(0.0, 0.0, 1.0));
        // Then a starving winter takes children, in less total than the elders ever lost.
        push(&mut log, &mut carry, &deaths(0.6, 0.0, 0.0));
        push(&mut log, &mut carry, &deaths(0.6, 0.0, 0.0));

        let details = died_details(&log);
        assert_eq!(details.len(), 2, "{details:?}");
        assert!(
            details[1].contains("bracket=child"),
            "the second event is about the children it announced, not the elders of the first: \
             {details:?}"
        );
    }
}

#[cfg(test)]
mod aging_event_tests {
    //! The working→elder carry. Driven through `push_demographic_events` directly, because the
    //! property at stake is *when a fractional flow becomes an announcement* — a full turn would
    //! bury it behind the model's own rates.
    use super::push_demographic_events;
    use crate::components::{DeathCause, DemographicFlowAccumulator};
    use crate::orders::FactionId;
    use crate::resources::{CommandEventKind, CommandEventLog};
    use crate::scalar::{scalar_from_f32, scalar_zero};
    use crate::systems::population::DemographicFlows;
    use crate::BandId;

    const TICK: u64 = 11;
    const FACTION: FactionId = FactionId(1);
    const BAND: BandId = BandId(4);

    fn aging(flow: f32) -> DemographicFlows {
        DemographicFlows {
            births: scalar_zero(),
            maturations: scalar_zero(),
            agings: scalar_from_f32(flow),
            child_deaths: scalar_zero(),
            working_deaths: scalar_zero(),
            elder_deaths: scalar_zero(),
            child_death_cause: DeathCause::default(),
            working_death_cause: DeathCause::default(),
            elder_death_cause: DeathCause::default(),
        }
    }

    fn aged_events(log: &CommandEventLog) -> Vec<(String, String)> {
        log.iter()
            .filter(|entry| entry.kind == CommandEventKind::Aged)
            .map(|entry| {
                (
                    entry.label.clone(),
                    entry.detail.clone().unwrap_or_default(),
                )
            })
            .collect()
    }

    /// **A fraction of a worker is nobody.** The shipped `aging_rate` moves a fraction of a person
    /// per turn out of the working bracket; rounding that per turn would announce an elder the band
    /// never gained.
    #[test]
    fn a_fraction_of_a_worker_announces_nothing() {
        let mut log = CommandEventLog::default();
        let mut carry = DemographicFlowAccumulator::default();

        push_demographic_events(&mut log, TICK, FACTION, BAND, &mut carry, &aging(0.3));
        push_demographic_events(&mut log, TICK, FACTION, BAND, &mut carry, &aging(0.3));

        assert!(
            aged_events(&log).is_empty(),
            "0.6 of a worker is still nobody: {:?}",
            aged_events(&log)
        );
    }

    /// **The crossing reports whole people and the remainder rides on**, which is what makes a
    /// small band's transitions *late* rather than absent.
    #[test]
    fn the_crossing_reports_whole_workers_and_keeps_the_remainder() {
        let mut log = CommandEventLog::default();
        let mut carry = DemographicFlowAccumulator::default();

        // 0.6 + 0.6 crosses one person with 0.2 owed.
        push_demographic_events(&mut log, TICK, FACTION, BAND, &mut carry, &aging(0.6));
        push_demographic_events(&mut log, TICK, FACTION, BAND, &mut carry, &aging(0.6));

        let events = aged_events(&log);
        assert_eq!(events.len(), 1, "one crossing, one event: {events:?}");
        assert_eq!(
            events[0].0,
            format!("A worker joined the elders in Band {}", BAND.0)
        );
        assert_eq!(events[0].1, format!("band={} count=1", BAND.0));
        assert!(
            (carry.agings.to_f32() - 0.2).abs() < 1e-5,
            "1.2 reported one worker and kept 0.2: {}",
            carry.agings.to_f32()
        );
    }

    /// **One event names a COUNT.** Two workers crossing on one turn is one line, in the plural.
    #[test]
    fn several_workers_in_one_turn_are_one_pluralized_line() {
        let mut log = CommandEventLog::default();
        let mut carry = DemographicFlowAccumulator::default();

        push_demographic_events(&mut log, TICK, FACTION, BAND, &mut carry, &aging(2.5));

        let events = aged_events(&log);
        assert_eq!(events.len(), 1, "{events:?}");
        assert_eq!(
            events[0].0,
            format!("2 workers joined the elders in Band {}", BAND.0)
        );
        assert_eq!(events[0].1, format!("band={} count=2", BAND.0));
    }
}

#[cfg(test)]
mod wellbeing_tests {
    use super::{
        advance_population_migration, discontent_fraction, discontent_output_modifier,
        migration_move_fraction, output_multiplier,
    };
    use crate::components::{
        MoraleCause, MoraleContributions, PopulationCohort, ResidentBand, Tile,
    };
    use crate::orders::FactionId;
    use crate::resources::{CommandEventLog, SimulationConfig, SimulationTick, TileRegistry};
    use crate::scalar::{scalar_from_f32, scalar_one, scalar_zero};
    use crate::wellbeing_config::{WellbeingConfig, WellbeingConfigHandle};
    use crate::LocalStore;
    use bevy::prelude::{Entity, World};
    use bevy_ecs::system::RunSystemOnce;

    fn cfg() -> WellbeingConfig {
        WellbeingConfig::default()
    }

    /// Layer 2 discontent curve: 0 at/above `content_morale` (0.6), 1 at/below `floor_morale`
    /// (0.1), linear between. Locks the worked numbers reported for morale 0.9/0.6/0.38/0.25/0.1.
    #[test]
    fn discontent_fraction_curve() {
        let d = &cfg().discontent;
        let f = |m: f32| discontent_fraction(scalar_from_f32(m), d).to_f32();
        assert!((f(0.9) - 0.0).abs() < 1e-4, "content above 0.6");
        assert!((f(0.6) - 0.0).abs() < 1e-4, "content at the threshold");
        assert!(
            (f(0.38) - 0.44).abs() < 1e-3,
            "partial discontent: {}",
            f(0.38)
        );
        assert!(
            (f(0.25) - 0.70).abs() < 1e-3,
            "partial discontent: {}",
            f(0.25)
        );
        assert!(
            (f(0.1) - 1.0).abs() < 1e-4,
            "fully discontented at the floor"
        );
    }

    /// Layer 3a output stack: 100% at zero discontent, floored at `floor_mult` (0.5) once
    /// discontent × weight would push output below the floor.
    #[test]
    fn output_modifier_stack_bounds() {
        let p = &cfg().productivity;
        assert!((discontent_output_modifier(scalar_zero(), p).to_f32() - 1.0).abs() < 1e-4);
        // 44% discontent, weight 1.0 → 56% output.
        assert!(
            (discontent_output_modifier(scalar_from_f32(0.44), p).to_f32() - 0.56).abs() < 1e-3
        );
        // 70% discontent would give 30% but is floored to 50%.
        assert!((discontent_output_modifier(scalar_from_f32(0.70), p).to_f32() - 0.5).abs() < 1e-4);
        assert!((discontent_output_modifier(scalar_one(), p).to_f32() - 0.5).abs() < 1e-4);
    }

    /// Layer 3b migration onset (decoupled from discontent): `max_rate × clamp((0.25 − morale)/0.25,
    /// 0, 1)`. 0 at/above the 0.25 threshold, 7.5% at 0.125, 15% at rock-bottom. A morale-0.38 band
    /// (discontented for productivity, but above the migration onset) sheds nobody.
    #[test]
    fn migration_move_fraction_curve() {
        let m = &cfg().migration;
        let f = |v: f32| migration_move_fraction(scalar_from_f32(v), m).to_f32();
        assert!(
            (f(0.38) - 0.0).abs() < 1e-6,
            "above onset → stays: {}",
            f(0.38)
        );
        assert!((f(0.25) - 0.0).abs() < 1e-6, "exactly at onset → 0");
        assert!(
            (f(0.24) - 0.006).abs() < 1e-4,
            "just below onset: {}",
            f(0.24)
        );
        assert!((f(0.125) - 0.075).abs() < 1e-4, "half-ramp: {}", f(0.125));
        assert!((f(0.05) - 0.12).abs() < 1e-4, "steep: {}", f(0.05));
        assert!(
            (f(0.0) - 0.15).abs() < 1e-6,
            "cap at rock-bottom: {}",
            f(0.0)
        );
    }

    fn band(home: Entity, faction: u32, morale: f32, working: f32) -> PopulationCohort {
        let m = scalar_from_f32(morale);
        let mut cohort = PopulationCohort {
            home,
            current_tile: home,
            size: 0,
            children: scalar_zero(),
            working: scalar_from_f32(working),
            elders: scalar_zero(),
            stores: LocalStore::new(),
            morale: m,
            last_food_consumption: 0.0,
            last_food_need: 0.0,
            fed_party_workers: Default::default(),
            last_food_spoiled: 0.0,
            last_food_into_store: 0.0,
            last_food_miscounted: 0.0,
            last_food_from_store: 0.0,
            last_food_kept: 0.0,
            last_turn_food_transfers: Default::default(),
            last_turn_fodder_transfers: Default::default(),
            last_turn_transfer_crossings: Vec::new(),
            last_morale_delta: scalar_zero(),
            last_morale_cause: MoraleCause::None,
            last_morale_contributions: MoraleContributions::default(),
            last_fertility_factors: Default::default(),
            last_breeding: Default::default(),
            discontent_fraction: discontent_fraction(m, &cfg().discontent),
            grievance: scalar_zero(),
            last_emigrated: 0,
            last_immigrated: 0,
            age_turns: 10,
            generation: 0,
            faction: FactionId(faction),
            knowledge: Vec::new(),
            founding_lines: crate::lineage::FoundingLines::founded(
                crate::components::BandId(0),
                crate::lineage::MIN_BAND_LINES,
            ),
            belief_anchor: None,
            last_belief_relay_hops: 0,
            predators_kept_off: 0,
            last_cohesion: Default::default(),
            pending_war_shock: Default::default(),
            last_camp_battle: None,
            wounds: Default::default(),
            last_leadership: Default::default(),
        };
        cohort.sync_size();
        cohort
    }

    fn world_with_tiles(positions: &[(u32, u32)], width: u32) -> (World, Vec<Entity>) {
        let mut world = World::default();
        let mut config = SimulationConfig::builtin();
        config.map_topology.wrap_horizontal = false;
        world.insert_resource(config);
        world.insert_resource(WellbeingConfigHandle::default());
        // Migration now narrates itself into the feed, so it needs the tick + the log.
        world.insert_resource(SimulationTick::default());
        world.insert_resource(CommandEventLog::default());
        // The cross-people half's gates and sinks — inert here, where every band is one people.
        world.insert_resource(crate::connections::ConnectionLedger::default());
        world.insert_resource(crate::resources::FactionHospitality::default());
        world.insert_resource(crate::expedition_config::ExpeditionConfigHandle::default());
        world.insert_resource(crate::resources::DiscoveryProgressLedger::default());
        world.insert_resource(crate::resources::TradeTelemetry::default());
        world.init_resource::<bevy::ecs::event::Events<crate::systems::TradeDiffusionEvent>>();
        world.insert_resource(crate::routes::RoadRegistry::default());
        world.insert_resource(crate::tile_improvement::TileImprovementRegistry::default());
        world.insert_resource(crate::resources::BandNameAllocator::default());
        world.insert_resource(crate::band_names::BandNameCatalogHandle::default());
        world.insert_resource(crate::forage::ForageRegistry::default());
        world.insert_resource(crate::fauna::HerdRegistry::default());
        world.insert_resource(crate::intensification::LadderConfigHandle::default());
        world.insert_resource(crate::supply_network_config::SupplyNetworkConfigHandle::default());
        world.insert_resource(crate::travel::TravelGrounds::default());
        world.insert_resource(crate::movement_config::MovementConfigHandle::default());
        let tiles: Vec<Entity> = positions
            .iter()
            .map(|&(x, y)| {
                let tile = Tile {
                    position: bevy::math::UVec2::new(x, y),
                    ..Default::default()
                };
                world.spawn(tile).id()
            })
            .collect();
        world.insert_resource(TileRegistry {
            tiles: tiles.clone(),
            width,
            height: 1,
        });
        (world, tiles)
    }

    /// Migration relocates the morale-scaled would-move head-count from a below-threshold band to
    /// the best reachable eligible same-faction band, and the faction total is conserved (morale
    /// never kills). At morale 0.1 the move fraction is `0.15 × (0.25−0.1)/0.25 = 0.09` → ~81 of 900.
    #[test]
    fn migration_relocates_and_conserves() {
        let (mut world, tiles) = world_with_tiles(&[(0, 0), (2, 0)], 8);
        let src = world
            .spawn((band(tiles[0], 0, 0.1, 900.0), ResidentBand))
            .id();
        let dst = world
            .spawn((band(tiles[1], 0, 0.70, 900.0), ResidentBand))
            .id();
        let before: f32 = {
            let a = world.get::<PopulationCohort>(src).unwrap();
            let b = world.get::<PopulationCohort>(dst).unwrap();
            a.total().to_f32() + b.total().to_f32()
        };
        world.run_system_once(advance_population_migration);
        let a = world.get::<PopulationCohort>(src).unwrap();
        let b = world.get::<PopulationCohort>(dst).unwrap();
        assert!(a.last_emigrated > 0, "source should shed emigrants");
        assert!(
            (a.last_emigrated as f32 - 81.0).abs() <= 1.0,
            "≈9% of 900 leave: {}",
            a.last_emigrated
        );
        assert_eq!(
            b.last_immigrated, a.last_emigrated,
            "everyone who left arrives — nobody vanishes"
        );
        assert!(
            a.working.to_f32() < 900.0 && b.working.to_f32() > 900.0,
            "source shrinks, destination grows"
        );
        let after = a.total().to_f32() + b.total().to_f32();
        assert!(
            (after - before).abs() < 1.0,
            "faction population conserved: {before} -> {after}"
        );
    }

    /// A band that is discontented (for productivity) but ABOVE the migration onset stays entirely
    /// put — morale 0.38 → discontent 0.44 (output 56%) yet move fraction 0.
    #[test]
    fn above_migration_threshold_stays() {
        let (mut world, tiles) = world_with_tiles(&[(0, 0), (2, 0)], 8);
        let src = world
            .spawn((band(tiles[0], 0, 0.38, 900.0), ResidentBand))
            .id();
        let _dst = world
            .spawn((band(tiles[1], 0, 0.70, 900.0), ResidentBand))
            .id();
        world.run_system_once(advance_population_migration);
        let a = world.get::<PopulationCohort>(src).unwrap();
        assert_eq!(a.last_emigrated, 0, "above the 0.25 onset → nobody leaves");
        assert!(
            (a.working.to_f32() - 900.0).abs() < 1e-3,
            "population stays put"
        );
    }

    /// Below-threshold band with no eligible/reachable destination → people STAY (no move) and
    /// grievance rises via the trapped multiplier.
    #[test]
    fn no_destination_stays_and_grievance_rises() {
        // Source below the migration onset; the only other band is not attractive (< 0.5).
        let (mut world, tiles) = world_with_tiles(&[(0, 0), (2, 0)], 8);
        let a = world
            .spawn((band(tiles[0], 0, 0.15, 900.0), ResidentBand))
            .id();
        let _b = world
            .spawn((band(tiles[1], 0, 0.30, 900.0), ResidentBand))
            .id();
        let working_before = world.get::<PopulationCohort>(a).unwrap().working.to_f32();
        world.run_system_once(advance_population_migration);
        let cohort = world.get::<PopulationCohort>(a).unwrap();
        assert_eq!(cohort.last_emigrated, 0, "nowhere to go → nobody leaves");
        assert!(
            (cohort.working.to_f32() - working_before).abs() < 1e-3,
            "population stays put"
        );
        // Trapped accrual = grievance_gain × discontent(0.15) × trapped_multiplier.
        let disc = &cfg().discontent;
        let f = discontent_fraction(scalar_from_f32(0.15), disc);
        let expected =
            scalar_from_f32(disc.grievance_gain) * f * scalar_from_f32(disc.trapped_multiplier);
        assert!(
            (cohort.grievance - expected).to_f32().abs() < 1e-4,
            "trapped grievance accrues at the boosted rate: {} vs {}",
            cohort.grievance.to_f32(),
            expected.to_f32()
        );
    }

    /// A discontented band with a reachable happier band accrues grievance at the un-trapped rate,
    /// strictly less than the trapped band above — the two rates differ by the trapped multiplier.
    #[test]
    fn grievance_trapped_bonus() {
        let disc = &cfg().discontent;
        let f = discontent_fraction(scalar_from_f32(0.25), disc).to_f32();
        let untrapped = disc.grievance_gain * f;
        let trapped = disc.grievance_gain * f * disc.trapped_multiplier;
        assert!(trapped > untrapped, "trapped grievance accrues faster");
    }

    /// Grievance decays while the band is content (discontent_fraction == 0).
    #[test]
    fn grievance_decays_when_content() {
        let (mut world, tiles) = world_with_tiles(&[(0, 0)], 8);
        let e = {
            let mut c = band(tiles[0], 0, 0.9, 900.0);
            c.grievance = scalar_from_f32(0.5);
            world.spawn((c, ResidentBand)).id()
        };
        world.run_system_once(advance_population_migration);
        let cohort = world.get::<PopulationCohort>(e).unwrap();
        assert!(
            cohort.grievance < scalar_from_f32(0.5),
            "content bands bleed off grievance"
        );
    }

    /// The output multiplier reads a cohort's discontent through the stack (integration of §4).
    #[test]
    fn output_multiplier_reads_discontent() {
        let content = band(Entity::from_raw(0), 0, 0.9, 100.0);
        let miserable = band(Entity::from_raw(1), 0, 0.1, 100.0);
        let wb = cfg();
        assert!(
            (output_multiplier(&content, &wb) - scalar_one())
                .to_f32()
                .abs()
                < 1e-4
        );
        assert!(output_multiplier(&miserable, &wb) < scalar_one());
    }
}
