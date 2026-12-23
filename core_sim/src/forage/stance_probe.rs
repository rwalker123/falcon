//! **The harvest-floor property tests, plus the measurement harness they grew out of.**
//!
//! It drives a source turn by turn through the **shipped** functions in the shipped stage order
//! (Logistics regrowth → Population take → Population build accrual), never by re-deriving a formula,
//! and asserts the two properties the retired four-stance axis violated
//! (`docs/plan_harvest_floor.md` §9):
//!
//! - **turn one is monotone in the floor** — a deeper floor never takes less *now*;
//! - **the 600-turn total is monotone the other way** — a deeper floor yields less *over time*, for
//!   every floor at or below `K/2` (`§2`: the sustained take `r·fK·(1−f)` peaks at `f = 0.5`).
//!
//! Together those are the trade the arc exists to make real, in both directions. **Every
//! monotonicity assertion is paired with a liveness one** — a diff-based property improves when the
//! feature breaks, so ordering alone would pass on a take path that returned zero everywhere.
//!
//! The floors are swept as the numbers they are — a labor assignment carries a floor
//! ([`crate::components::LaborTarget`]), so these tests drive the take path's own argument rather
//! than a stance that stands for one. [`DESCENDING_FLOORS`] is the ladder they walk, and it reaches
//! **above** the food peak as well as below it, which the four-stance axis could not express.
//!
//! It lives as a submodule of `forage` because the plant half needs `regrow_patch`, which is private
//! to that module; the animal half needs nothing private and is here only to keep one probe in one
//! file. The four **report** functions below are still `#[ignore]`d measurement harnesses — run them
//! with:
//!
//! ```text
//! cargo test -p core_sim --lib stance_probe -- --ignored --nocapture
//! ```

use super::*;
use crate::components::VerbId;
use crate::fauna::{
    herd_capacity, herd_ecology, regrow_biomass, EcologyPhase as FaunaEcologyPhase, Herd,
};
use crate::fauna_config::{FaunaConfig, SizeClass};
use crate::flora_config::FloraConfig;
use crate::intensification::{LadderConfig, RungDef, RUNG_COST_UNSCALED};
use crate::labor_config::LaborConfig;
use crate::ladder_ids::shipped;
use crate::systems::hunt_take;
use sim_runtime::TerrainType;

// ---- Probe constants (harness parameters, not gameplay levers) --------------------------------

/// **Every build in this probe is staffed to the same stated crew**, so the figures it reports are
/// comparable rung to rung rather than being an arbitrary staffing level's.
fn full_crew(rung: &RungDef, source_measure: f32) -> u32 {
    // The rung declares no crew any more (`docs/plan_standing_upkeep.md` §2.2) — the player states
    // a build's staffing — so the probe states its own: **the rung's own keeper count, plus one**.
    //
    // It is held at that number rather than dropped to a lone worker only so the figures in this
    // file stay comparable with the ones recorded against it. **The rate is no longer a tax on
    // building** (§4.6a): a build crew supplies nothing toward it, so a lone worker would bank its
    // whole `PER_WORKER_OUTPUT` on every managed rung.
    //
    // **THE PROBE CARRIES NO GEAR** (`NO_BUILD_GEAR` at every accrual site below), so every figure
    // in this file is a BARE crew's — it measures the ladder's own pacing, not a kit's.
    rung.upkeep_crew_needed(source_measure)
        .saturating_add(SOLE_WORKER)
}

/// The one hand a probe puts above the rung's keeper count, so its figures read directly in work
/// units per turn of progress and any other number would imply the probe had chosen a staffing
/// level.
const SOLE_WORKER: u32 = 1;

/// **THE REFERENCE SOURCE THIS PROBE QUOTES ITS UPKEEP FIGURES AT** — one load of whatever the rung's
/// own web measures. Every rung's `upkeep.work_per_turn` is declared per load
/// (`scaled_by: source_load` on all four managed rungs), and the two webs' identity constants read
/// back the same number by construction: [`ONE_TENDER_LOAD`] is a tile of exactly
/// `cultivation.capacity_per_tender`, [`crate::fauna::ONE_KEEPER_LOAD`] a herd of exactly
/// `animals_per_herder`.
///
/// **The probe's plant runs sit on the reference tile anyway** — [`REFERENCE_BIOME`]'s own `K` *is*
/// `capacity_per_tender` — so the plant figures are the reference tile's whichever way they are
/// reached; the runs that hold a live patch resolve the load through [`patch_tender_loads`] instead,
/// so a retuned dial moves them.
const PROBE_REFERENCE_LOAD: f32 = ONE_TENDER_LOAD;

/// **What one builder banks on `verb` per turn**, in work units — the term the probe's headers
/// report where they used to report `yield_fraction_while_building`. A build is staffed in its own
/// right now (`docs/plan_standing_upkeep.md` §2.2), so what a build costs the *take* is simply the
/// hands that are not on it, and there is no factor left to print.
fn builder_work_per_turn(ladder: &LadderConfig, verb: VerbId) -> f32 {
    let rung = ladder
        .rung_for_verb(verb)
        .expect("the probe names a shipped verb");
    rung.build_accrual(
        Some(verb),
        true,
        full_crew(rung, PROBE_REFERENCE_LOAD),
        crate::intensification::NO_BUILD_GEAR,
    )
}

/// Turns each run is driven for. Long enough for every stance on both webs to reach its fixed point
/// (or its floor) with room to spare — the slowest mover is a mammoth at `r = 0.04`.
const PROBE_TURNS: u32 = 600;

/// The first simulated turn — the one a "how much do I get NOW" reading is taken on. A named
/// constant because the loops below are 1-indexed and `1` on its own reads as a magic offset.
const FIRST_TURN: u32 = 1;

/// The trailing window a run's "settled at" figure is read over: the mean of the last `N` turns, so
/// a stance that *chatters* around a boundary (plant Surplus at the Allee line) reports its centre
/// rather than whichever side of it turn 600 happened to land on.
const SETTLE_WINDOW: u32 = 60;

/// Crew sizes chosen so the **ceiling** binds and labour never does, which is the question asked.
const FULLY_STAFFED_FORAGERS: u32 = 10_000;
const FULLY_STAFFED_HUNTERS: u32 = 100_000;

/// A resident band's Hunt take has no carry limit — it banks the whole take (`hunt_take`'s own
/// contract).
/// The probe measures the FLOOR, so it holds the retreat draw fixed — and [`probe_fauna`] holds the
/// wariness that draw reads at `0` besides, so the seed is inert as well as fixed.
const PROBE_RETREAT_SEED: crate::fauna::HuntDraw = crate::fauna::HuntDraw::Seeded(0);

/// **The shipped roster with the retreat stage held at its identity** (`FaunaConfig::without_retreat`).
///
/// This probe asserts *monotonicity in the floor* — a deeper floor takes more now and less over 600
/// turns — and a monotonicity assertion cannot be read off a stochastic take: slice 7's authored
/// `wariness` would put a binomial between the floor and the number the probe compares, so a run
/// that broke the ordering and a run that merely drew badly would be indistinguishable. The floor is
/// what is under test here, so the retreat is neutralised exactly the way `engage_rate` and
/// `defense` already are in `hunt_yield_vector::steady_quarry`.
fn probe_fauna() -> std::sync::Arc<FaunaConfig> {
    std::sync::Arc::new(FaunaConfig::builtin().without_retreat())
}

const NO_CARRY_LIMIT: f32 = f32::INFINITY;

/// Neutral band productivity and a full growing season, so the numbers are the source's own.
const UNIT_OUTPUT_MULTIPLIER: f32 = 1.0;
const FULL_SEASONAL_WEIGHT: f32 = 1.0;

/// **The reference basket** the plant figures are quoted on (the one `.claude/rules/core_sim/`
/// already quotes): `AlluvialPlain`, tile `(0, 0)`, the shipped `sweep_tiles` fixture seed.
const REFERENCE_BIOME: TerrainType = TerrainType::AlluvialPlain;
const REFERENCE_MAP_SEED: u64 = 0xF10A_5EED_C011_0010;

/// The faction that owns every build in this probe.
const PROBE_FACTION: FactionId = FactionId(0);

/// A herd's `K` for the probe: the species' own upper biomass band, the value `spawn_initial_herds`
/// seeds a full group at.
fn species_capacity(def: &crate::fauna_config::SpeciesDef) -> f32 {
    def.biomass[1]
}

// ---- Plant web --------------------------------------------------------------------------------

struct PlantOutcome {
    settled_fraction: f32,
    final_fraction: f32,
    phase: EcologyPhase,
    take_biomass: f32,
    provisions: f32,
    turns_to_floor: Option<u32>,
    turns_to_leave_thriving: Option<u32>,
    /// Biomass taken on turn **one**, from a full (`B = K`) stand — the "how much now" half of the
    /// trade the floor makes.
    first_turn_take: f32,
    /// Biomass taken over the whole `PROBE_TURNS` run — the "how much over time" half.
    total_take: f32,
}

/// Drive one forage patch forward under one `(stance, improvement)` pair, fully staffed, **without**
/// ever accruing or completing a build — so the equilibrium reported is the one the ceiling holds
/// the patch at for as long as that pair is in force.
fn run_patch(floor: f32, improvement: Option<VerbId>) -> PlantOutcome {
    run_patch_with_crew(floor, improvement, FULLY_STAFFED_FORAGERS)
}

/// [`run_patch`] at a chosen crew size, so the properties can be swept over the labor-bound regime
/// as well as the ceiling-bound one.
fn run_patch_with_crew(floor: f32, _improvement: Option<VerbId>, foragers: u32) -> PlantOutcome {
    let labor = LaborConfig::builtin();
    let forage = &labor.forage;
    let flora = FloraConfig::builtin();
    let composition =
        flora.realized_composition(REFERENCE_BIOME, UVec2::new(0, 0), REFERENCE_MAP_SEED);
    let cap = forage.capacity_for(REFERENCE_BIOME);

    let mut patch = ForagePatch::new(
        UVec2::new(0, 0),
        cap,
        shipped::root_standing(shipped::plant()),
    );
    patch.refresh_ecology_phase(&patch_ecology(&patch, forage));

    let mut tail_fraction = 0.0;
    let mut tail_take = 0.0;
    let mut tail_provisions = 0.0;
    let mut turns_to_floor = None;
    let mut turns_to_leave_thriving = None;
    let mut first_turn_take = 0.0;
    let mut total_take = 0.0;

    for turn in 1..=PROBE_TURNS {
        // Logistics.
        regrow_patch(&mut patch, forage);
        if turns_to_leave_thriving.is_none() && patch.ecology_phase != EcologyPhase::Thriving {
            turns_to_leave_thriving = Some(turn);
        }
        let before = patch.biomass;
        // Population.
        let provisions = forage_take(
            &mut patch,
            &composition,
            foragers as f32,
            floor,
            &TakeSelection::EVERYTHING,
            forage,
            &flora,
            UNIT_OUTPUT_MULTIPLIER,
            forage.per_worker_biomass_capacity,
            FULL_SEASONAL_WEIGHT,
        )
        .to_f32();
        let take = before - patch.biomass;
        if turn == FIRST_TURN {
            first_turn_take = take;
        }
        total_take += take;

        if turns_to_floor.is_none() && patch.biomass <= forage.reseed_floor_fraction * cap {
            turns_to_floor = Some(turn);
        }
        if turn > PROBE_TURNS - SETTLE_WINDOW {
            tail_fraction += patch.biomass / cap;
            tail_take += take;
            tail_provisions += provisions;
        }
    }

    let window = SETTLE_WINDOW as f32;
    PlantOutcome {
        settled_fraction: tail_fraction / window,
        final_fraction: patch.biomass / cap,
        phase: patch.ecology_phase,
        take_biomass: tail_take / window,
        provisions: tail_provisions / window,
        turns_to_floor,
        turns_to_leave_thriving,
        first_turn_take,
        total_take,
    }
}

struct PlantBuildOutcome {
    turns_to_complete: Option<u32>,
    provisions_over_build: f32,
    progress_at_horizon: f32,
    fraction_at_completion: f32,
}

/// Drive a patch under `(stance, verb)` and accrue that rung's meter exactly as
/// `advance_labor_allocation` does — after the take. **The two plant rungs gate differently and that
/// is the point of parameterising this:** rung 2 (`Cultivate`) requires the patch to be `Thriving`
/// and to carry a committed crop; rung 3 (`Sow`) requires only the site rule + Seed Selection, so its
/// `eligible` is unconditional here.
fn run_plant_build(floor: f32, verb: VerbId) -> PlantBuildOutcome {
    let labor = LaborConfig::builtin();
    let forage = &labor.forage;
    let flora = FloraConfig::builtin();
    let ladder = LadderConfig::builtin();
    let composition =
        flora.realized_composition(REFERENCE_BIOME, UVec2::new(0, 0), REFERENCE_MAP_SEED);
    let cap = forage.capacity_for(REFERENCE_BIOME);
    let rung = ladder.rung(if verb == shipped::sow() {
        shipped::plant_farm()
    } else {
        shipped::plant_tended()
    });
    let improvement = Some(verb);

    let mut patch = ForagePatch::new(
        UVec2::new(0, 0),
        cap,
        shipped::root_standing(shipped::plant()),
    );
    patch.refresh_ecology_phase(&patch_ecology(&patch, forage));
    // The crew commits the patch to the best crop its own basket offers at this rung — the same
    // choice `resolve_committed_species` makes when the player names none.
    patch.species = composition
        .iter()
        .find(|share| {
            flora
                .species
                .get(&share.species)
                .is_some_and(|_| flora.can_reach(&share.species, &ladder, shipped::plant_tended()))
        })
        .map(|share| share.species.clone());

    let mut provisions_over_build = 0.0;
    let mut turns_to_complete = None;
    let mut fraction_at_completion = 0.0;

    for turn in 1..=PROBE_TURNS {
        regrow_patch(&mut patch, forage);
        let biomass_before = patch.biomass;
        // The escapement room, PRE-take — the work predicate the labor arm's Cultivate gate reads
        // (`systems::labor::crew_is_working_the_source`).
        let standing_above_floor =
            escapement_ceiling(floor, biomass_before, patch.carrying_capacity);
        let provisions = forage_take(
            &mut patch,
            &composition,
            FULLY_STAFFED_FORAGERS as f32,
            floor,
            &TakeSelection::EVERYTHING,
            forage,
            &flora,
            UNIT_OUTPUT_MULTIPLIER,
            forage.per_worker_biomass_capacity,
            FULL_SEASONAL_WEIGHT,
        )
        .to_f32();
        if turns_to_complete.is_none() {
            provisions_over_build += provisions;
            let eligible = if verb == shipped::cultivate() {
                // The Cultivate arm's gate, minus the knowledge check this probe grants. The health
                // gate is gone (`docs/plan_harvest_floor.md` §3.2); the escapement room replaced it.
                standing_above_floor > 0.0 && patch.species.is_some()
            } else {
                // `accrue_field`'s gate is the site rule + Seed Selection and NOTHING else — no
                // health check and no work predicate, deliberately: sown ground draws nothing.
                true
            };
            let accrual = rung.build_accrual(
                improvement,
                eligible,
                // **This run holds a real tile, so it prices the crew off that tile's own load**
                // rather than off the reference — it happens to be the reference tile, and saying so
                // through the measure is what keeps it true if `REFERENCE_BIOME` ever moves.
                full_crew(rung, patch_tender_loads(cap, forage)),
                crate::intensification::NO_BUILD_GEAR,
            );
            if accrual > 0.0 {
                // The completion bool is the labor arm's feed-line trigger; this probe reads the
                // meter itself just below, so it is deliberately discarded here.
                // One accrual seam, whichever rung the probe is climbing: the position decides
                // which rung the work lands on, so the probe no longer names it.
                let _completed_this_turn = patch.accrue_rung(PROBE_FACTION, accrual, &ladder);
                let done = if verb == shipped::cultivate() {
                    patch.is_cultivated()
                } else {
                    patch.is_field()
                };
                if done {
                    turns_to_complete = Some(turn);
                    fraction_at_completion = patch.biomass / cap;
                }
            }
        }
    }

    PlantBuildOutcome {
        turns_to_complete,
        provisions_over_build,
        progress_at_horizon: crate::forage::patch_rung_work_done(
            &patch,
            shipped::plant_tended(),
            &ladder,
        ),
        fraction_at_completion,
    }
}

// ---- Animal web -------------------------------------------------------------------------------

struct HerdOutcome {
    settled_fraction: f32,
    final_fraction: f32,
    phase: FaunaEcologyPhase,
    take_biomass: f32,
    provisions: f32,
    turns_to_extinction_floor: Option<u32>,
    turns_to_leave_thriving: Option<u32>,
    /// Biomass killed on turn **one** — the "how much now" half of the trade the floor makes.
    first_turn_take: f32,
    /// Biomass killed over the whole `PROBE_TURNS` run — the "how much over time" half.
    total_take: f32,
}

/// The biomass a probed herd starts at, as a fraction of `K`. `FULL_HERD` is the honest "healthy
/// source" start; `HALF_K_HERD` is the operating point a Sustain-hunted herd lives at and the state
/// `fauna_husbandry.rs`'s own fixtures prime to, so both are measured.
const FULL_HERD: f32 = 1.0;
const HALF_K_HERD: f32 = 0.5;

/// **⛔ THE REGRESSION FOR THE WHOLE FLOOR PROBLEM** — a tame begun **exactly on** the escapement
/// floor completes at every crew size, and never spends a turn with nothing to take.
///
/// # What it is guarding
///
/// The floor is a fraction of `K`, and taming **raises `K`** (`pastoral_density`). So `floor · K`
/// climbs while the stock does not, and a herd standing exactly on its floor when the tame starts is
/// pushed **below** it by its own improvement. Because the build's eligibility read that same
/// escapement room, the gate then refused the very job that had moved it — and the tame stalled
/// **forever, at every crew size**, with *more herders making it worse*: the room hit zero on turn 6
/// at one, turn 3 at four and turn 2 at eight.
///
/// `fauna::take_room`'s growth share is what fixed it, and this is the assertion form of the harness
/// that found it ([`probe_the_tame_floor_squeeze`], which prints the whole curve).
///
/// # The two facts, and both are needed
///
/// **Completion alone is not enough** — a tame that finished while the herd sat at zero room for
/// most of it would be the food failure with the build failure papered over. **Zero-room turns alone
/// are not enough either** — a herd that never reached the floor would trivially have none. The pair
/// is the claim.
#[test]
fn a_tame_begun_on_the_floor_completes_at_every_crew_size() {
    let fauna = probe_fauna();
    let ladder = LadderConfig::builtin();
    let pastoral = ladder.rung(shipped::animal_pastoral());

    for crew in FLOOR_SQUEEZE_CREWS {
        let mut herd = probe_herd(&fauna, FLOOR_SQUEEZE_SPECIES, ON_THE_FLOOR);
        herd.taming_cost_multiplier = fauna.taming_cost_multiplier_for(&herd.species);
        let range_capacity = herd.carrying_capacity;
        let mut turns_at_zero = 0usize;
        let mut finished_on = None;

        for turn in 1..=FLOOR_SQUEEZE_HORIZON {
            // The band is keeping the herd — see `probe_the_tame_floor_squeeze` for why a fixture
            // that omits this measures `regrow_biomass`'s abandonment gate instead of the floor.
            herd.upkeep_supplied = crate::fauna::herd_upkeep_demand(&herd, &fauna, &ladder);
            herd.carrying_capacity =
                range_capacity * crate::fauna::herd_density_gain(&herd.standing(), &herd, &fauna);
            regrow_biomass(&mut herd, &fauna);
            let room = crate::fauna::herd_take_room(&herd, ON_THE_FLOOR, &fauna);
            if room <= 0.0 {
                turns_at_zero += 1;
            }
            let accrual = pastoral.build_accrual(
                Some(shipped::tame()),
                room > 0.0,
                crew,
                crate::intensification::NO_BUILD_GEAR,
            );
            if accrual > 0.0
                && herd.accrue_domestication(
                    PROBE_FACTION,
                    accrual,
                    herd.taming_cost_multiplier,
                    &ladder,
                )
            {
                finished_on = Some(turn);
                break;
            }
        }

        assert!(
            finished_on.is_some(),
            "{crew} herder(s): a tame begun on the floor must COMPLETE — it stalled forever at \
             every crew size before the growth share backstopped the take"
        );
        assert_eq!(
            turns_at_zero, 0,
            "{crew} herder(s): …and must never spend a turn with nothing to take, or the herd is \
             being taken below its own floor's promise"
        );
    }
}

/// The species the floor measurement is quoted on — the one §4.14's playtest used.
const FLOOR_SQUEEZE_SPECIES: &str = "aurochs";
/// The herd starts **exactly on** its escapement floor, which is the case the whole problem is about.
const ON_THE_FLOOR: f32 = crate::fauna::MSY_BIOMASS_FRACTION;
/// The crews compared. The middle one is the playtest's; the outer two are what showed the
/// incentive was **perverse** — more hands used to reach zero room sooner.
const FLOOR_SQUEEZE_CREWS: [u32; 3] = [1, 4, 8];
/// Long enough for the slowest of those crews to finish a 100-unit tame with room to spare, short
/// enough that the assertion form stays cheap beside the 600-turn printing harness.
const FLOOR_SQUEEZE_HORIZON: u32 = 200;

/// **⛔ WHAT A TAME LEAVES A HERD STANDING ON, TURN BY TURN** — the measurement
/// `docs/plan_standing_upkeep.md` §4.14 wants for the escapement-floor decision, and the reason it
/// is a probe rather than an assertion: the number is the *output*, and a bound on it would be a
/// guess dressed as an invariant.
///
/// # The question
///
/// The escapement floor is `floor × K`, and `K` is the **density-boosted** ceiling — so a rung that
/// raises `K` raises the floor with it while the herd does not follow. A herd that starts exactly on
/// its floor can therefore end up **below** it for most of a build and take nothing, and the more
/// herders are on the build the sooner the floor climbs. That is the perverse incentive the arc has
/// to answer: **more hands → faster build → faster-climbing floor → longer taking nothing.**
///
/// Interpolating the rung's gains — which this file's arc did — **spreads** that climb over the
/// build rather than jumping it at completion. It does not remove it, and this probe is what shows
/// by how much.
///
/// # What it reports
///
/// Room above the floor, in **animals**, every turn of a full aurochs tame (`pastoral_density` 2.0,
/// wild `r` 0.09 → pastoral 0.18, `work_cost × taming_cost_multiplier` = 100 work units), at 1, 4 and
/// 8 herders — plus the count of turns spent at **zero** room, which is the figure the incentive
/// lives in.
///
/// Run with `cargo test -p core_sim --lib probe_the_tame_floor_squeeze -- --ignored --nocapture`.
#[test]
#[ignore = "measurement harness — run with --ignored --nocapture"]
fn probe_the_tame_floor_squeeze() {
    let fauna = probe_fauna();
    let ladder = LadderConfig::builtin();
    let pastoral = ladder.rung(shipped::animal_pastoral());

    println!(
        "\n=== A TAME FROM EXACTLY ON THE FLOOR — room above it, in animals, per turn ===\n\
         (aurochs, floor {ON_THE_FLOOR}·K, tame cost {} work units)",
        pastoral
            .build_cost(fauna.taming_cost_multiplier_for("Wild Aurochs"))
            .unwrap_or(0.0)
    );

    for crew in FLOOR_SQUEEZE_CREWS {
        let mut herd = probe_herd(&fauna, FLOOR_SQUEEZE_SPECIES, ON_THE_FLOOR);
        herd.taming_cost_multiplier = fauna.taming_cost_multiplier_for(&herd.species);
        let body = herd.body_mass.max(1.0);
        // **THE RANGE'S OWN K, before any rung touches it.** The density gain multiplies this at the
        // one `K` write (`ecological_carrying_capacity`, in the grazing pass), which this probe does
        // not run — so it is replayed below, every turn. **Without it the floor never climbs and the
        // whole measurement is vacuous**: `herd_capacity` reads the stored field, so a probe that
        // forgot this would report a flat, comfortable room and answer the opposite question.
        let range_capacity = herd.carrying_capacity;
        let mut room_per_turn: Vec<f32> = Vec::new();
        let mut turns_at_zero = 0usize;
        let mut turns_to_finish = None;

        for turn in 1..=PROBE_TURNS {
            // **⛔ THE BAND IS KEEPING THIS HERD, and without this line the probe measures a
            // different failure.** `regrow_biomass`'s `abandoned_pastoral` gate zeroes the growth of
            // an **owned** herd whose keeping was wholly unmet last turn — and
            // `accrue_domestication` records the owner on the *first* work banked. So an unkept tame
            // freezes its herd's biomass from turn two, which starves the growth-share backstop of
            // the very growth it shares out. That is a real trap, but it is *"you did not staff
            // husbandry"* rather than the floor — a separate trap with its own diagnosis, and one
            // this probe must hold constant to measure the floor at all.
            herd.upkeep_supplied = crate::fauna::herd_upkeep_demand(&herd, &fauna, &ladder);
            // **The rung's density gain, re-applied from the range's own K** — idempotent, exactly
            // as the sim's one write is, and it is what makes the floor climb as the herd tames.
            herd.carrying_capacity =
                range_capacity * crate::fauna::herd_density_gain(&herd.standing(), &herd, &fauna);
            regrow_biomass(&mut herd, &fauna);
            // **The room the take reads**, pre-quantisation and pre-crew — the herd's own offer.
            // **What the take will actually pay, and what the build's gate reads** — the escapement
            // room OR the share of this turn's growth the floor leaves takeable
            // (`fauna::take_room`). Reading the raw room here would measure the seam the fix
            // replaced.
            let room = crate::fauna::herd_take_room(&herd, ON_THE_FLOOR, &fauna);
            let animals = room / body;
            if turns_to_finish.is_none() {
                room_per_turn.push(animals);
                if animals <= 0.0 {
                    turns_at_zero += 1;
                }
                let accrual = pastoral.build_accrual(
                    Some(shipped::tame()),
                    room > 0.0,
                    crew,
                    crate::intensification::NO_BUILD_GEAR,
                );
                if accrual > 0.0
                    && herd.accrue_domestication(
                        PROBE_FACTION,
                        accrual,
                        herd.taming_cost_multiplier,
                        &ladder,
                    )
                {
                    turns_to_finish = Some(turn);
                }
            } else {
                break;
            }
        }

        let curve: Vec<String> = room_per_turn.iter().map(|a| format!("{a:.2}")).collect();
        println!(
            "\n  {crew} herder(s): finished in {} turn(s); {turns_at_zero} of {} turns at ZERO room",
            turns_to_finish
                .map(|t| t.to_string())
                .unwrap_or_else(|| format!("never (>{PROBE_TURNS})")),
            room_per_turn.len()
        );
        println!("    room/turn (animals): {}", curve.join(" "));
    }
}

fn probe_herd(fauna: &FaunaConfig, species_key: &str, start_fraction: f32) -> Herd {
    let def = fauna
        .species
        .get(species_key)
        .expect("probe names a shipped species");
    let cap = species_capacity(def);
    let mut herd = Herd::new(
        format!("probe_{species_key}"),
        def.display_name.clone(),
        SizeClass::Small,
        vec![UVec2::new(1, 1)],
        cap * start_fraction,
        cap,
        def.fodder_per_biomass,
        def.regrowth_rate.unwrap_or(fauna.ecology.regrowth_rate),
        def.body_mass,
        shipped::root_standing(shipped::animal()),
    );
    herd.husbandry_ceiling = def.husbandry_ceiling;
    herd.refresh_ecology_phase(fauna);
    herd
}

fn run_herd(
    species_key: &str,
    floor: f32,
    improvement: Option<VerbId>,
    start_fraction: f32,
) -> HerdOutcome {
    run_herd_with_crew(
        species_key,
        floor,
        improvement,
        start_fraction,
        FULLY_STAFFED_HUNTERS,
    )
}

/// [`run_herd`] at a chosen crew size, so the properties can be swept over the labor-bound regime as
/// well as the ceiling-bound one.
fn run_herd_with_crew(
    species_key: &str,
    floor: f32,
    _improvement: Option<VerbId>,
    start_fraction: f32,
    hunters: u32,
) -> HerdOutcome {
    let fauna = probe_fauna();
    let mut herd = probe_herd(&fauna, species_key, start_fraction);
    let cap = herd_capacity(&herd, &fauna);
    let hunt_yield = fauna.hunt_yield_for(&herd.species);
    let extinction_floor = herd_ecology(&herd, &fauna).extinction_floor * cap;

    let mut tail_fraction = 0.0;
    let mut tail_take = 0.0;
    let mut tail_provisions = 0.0;
    let mut turns_to_extinction_floor = None;
    let mut turns_to_leave_thriving = None;
    let mut first_turn_take = 0.0;
    let mut total_take = 0.0;

    for turn in 1..=PROBE_TURNS {
        // Logistics.
        regrow_biomass(&mut herd, &fauna);
        if turns_to_leave_thriving.is_none() && herd.ecology_phase != FaunaEcologyPhase::Thriving {
            turns_to_leave_thriving = Some(turn);
        }
        // Population.
        let take = hunt_take(
            &mut herd,
            hunters as f32,
            floor,
            crate::carry::per_worker_carry(
                &crate::expedition_config::ExpeditionConfig::builtin().carry,
            ),
            // The probe measures what the FLOOR does to a herd, so it hunts with the shipped kit —
            // the tier an ordinary band is on. A dry-speared party is a different probe.
            &crate::fauna::HuntingParty::builtin_equipped(),
            &fauna,
            NO_CARRY_LIMIT,
            // The probe reads the floor's effect, not the roll's luck: every turn resolves at the
            // expectation, so a sub-threshold party banks damage and kills on a later turn.
            crate::fauna::HuntDraw::EXPECTED,
        )
        .take;
        let provisions = hunt_yield
            .apply(take.carried, UNIT_OUTPUT_MULTIPLIER)
            .provisions;
        if turn == FIRST_TURN {
            first_turn_take = take.killed_biomass();
        }
        total_take += take.killed_biomass();

        if turns_to_extinction_floor.is_none() && herd.biomass <= extinction_floor {
            turns_to_extinction_floor = Some(turn);
        }
        if turn > PROBE_TURNS - SETTLE_WINDOW {
            tail_fraction += herd.biomass / cap;
            tail_take += take.killed_biomass();
            tail_provisions += provisions;
        }
    }

    let window = SETTLE_WINDOW as f32;
    HerdOutcome {
        settled_fraction: tail_fraction / window,
        final_fraction: herd.biomass / cap,
        phase: herd.ecology_phase,
        take_biomass: tail_take / window,
        provisions: tail_provisions / window,
        turns_to_extinction_floor,
        turns_to_leave_thriving,
        first_turn_take,
        total_take,
    }
}

struct HerdBuildOutcome {
    turns_to_complete: Option<u32>,
    provisions_over_build: f32,
    progress_at_horizon: f32,
    fraction_at_completion: f32,
}

/// Drive an already-**tamed** herd under `(stance, Corral)` and accrue the rung-3 meter exactly as
/// `advance_labor_allocation` does. `accrue_corral`'s gate is Penning + the species ceiling +
/// ownership — **no health check**, so this measures whether a stance can stop a pen being built.
fn run_corral(species_key: &str, floor: f32, start_fraction: f32) -> HerdBuildOutcome {
    let fauna = probe_fauna();
    let ladder = LadderConfig::builtin();
    let pen = ladder.rung(shipped::animal_pen());
    let improvement = Some(shipped::corral());
    let mut herd = probe_herd(&fauna, species_key, start_fraction);
    herd.tame_outright(PROBE_FACTION, &ladder);
    let cap = herd_capacity(&herd, &fauna);
    let hunt_yield = fauna.hunt_yield_for(&herd.species);

    let mut provisions_over_build = 0.0;
    let mut turns_to_complete = None;
    let mut fraction_at_completion = 0.0;

    for turn in 1..=PROBE_TURNS {
        regrow_biomass(&mut herd, &fauna);
        let take = hunt_take(
            &mut herd,
            FULLY_STAFFED_HUNTERS as f32,
            floor,
            crate::carry::per_worker_carry(
                &crate::expedition_config::ExpeditionConfig::builtin().carry,
            ),
            &crate::fauna::HuntingParty::builtin_equipped(),
            &fauna,
            NO_CARRY_LIMIT,
            PROBE_RETREAT_SEED,
        )
        .take;
        if turns_to_complete.is_none() {
            provisions_over_build += hunt_yield
                .apply(take.carried, UNIT_OUTPUT_MULTIPLIER)
                .provisions;
            let eligible = herd.can_pen(shipped::ladder())
                && herd.is_domesticated()
                && herd.owner == Some(PROBE_FACTION);
            let pen_load = crate::fauna::herd_keeper_load(&herd, &fauna);
            let accrual = pen.build_accrual(
                improvement,
                eligible,
                full_crew(pen, pen_load),
                crate::intensification::NO_BUILD_GEAR,
            );
            if accrual > 0.0 {
                let tile = herd.position();
                if herd.accrue_corral(PROBE_FACTION, accrual, &ladder, tile) {
                    turns_to_complete = Some(turn);
                    fraction_at_completion = herd.biomass / cap;
                }
            }
        }
    }

    HerdBuildOutcome {
        turns_to_complete,
        provisions_over_build,
        progress_at_horizon: herd.rung_work_done(shipped::animal_pen(), &ladder),
        fraction_at_completion,
    }
}

/// Drive a herd under `(stance, Tame)` and accrue the rung-2 meter exactly as
/// `advance_labor_allocation` does — after the take, gated on the herd being `Thriving` and its
/// species' husbandry ceiling allowing domestication, against the species' own taming COST.
fn run_tame(species_key: &str, floor: f32, start_fraction: f32) -> HerdBuildOutcome {
    let fauna = probe_fauna();
    let ladder = LadderConfig::builtin();
    let pastoral = ladder.rung(shipped::animal_pastoral());
    let improvement = Some(shipped::tame());
    let mut herd = probe_herd(&fauna, species_key, start_fraction);
    let cap = herd_capacity(&herd, &fauna);
    let hunt_yield = fauna.hunt_yield_for(&herd.species);
    let tame_multiplier = fauna.taming_cost_multiplier_for(&herd.species);

    let mut provisions_over_build = 0.0;
    let mut turns_to_complete = None;
    let mut fraction_at_completion = 0.0;

    for turn in 1..=PROBE_TURNS {
        regrow_biomass(&mut herd, &fauna);
        // The escapement room, PRE-take and PRE-quantisation — the work predicate the labor arm's
        // Tame gate reads (`systems::labor::crew_is_working_the_source`).
        let standing_above_floor = escapement_ceiling(floor, herd.biomass, cap);
        let take = hunt_take(
            &mut herd,
            FULLY_STAFFED_HUNTERS as f32,
            floor,
            crate::carry::per_worker_carry(
                &crate::expedition_config::ExpeditionConfig::builtin().carry,
            ),
            &crate::fauna::HuntingParty::builtin_equipped(),
            &fauna,
            NO_CARRY_LIMIT,
            PROBE_RETREAT_SEED,
        )
        .take;
        if turns_to_complete.is_none() {
            provisions_over_build += hunt_yield
                .apply(take.carried, UNIT_OUTPUT_MULTIPLIER)
                .provisions;
            herd.tamed_this_turn = true;
            // The Tame arm's gate, minus the knowledge check this probe grants. The health gate is
            // gone (`docs/plan_harvest_floor.md` §3.2); what replaced it is the **escapement room**,
            // read pre-take and pre-quantisation, never "an animal died".
            let eligible = herd.can_domesticate(shipped::ladder()) && standing_above_floor > 0.0;
            let tame_load = crate::fauna::herd_keeper_load(&herd, &fauna);
            let accrual = pastoral.build_accrual(
                improvement,
                eligible,
                full_crew(pastoral, tame_load),
                crate::intensification::NO_BUILD_GEAR,
            );
            if accrual > 0.0 {
                herd.accrue_domestication(PROBE_FACTION, accrual, tame_multiplier, &ladder);
                if herd.is_domesticated() {
                    turns_to_complete = Some(turn);
                    fraction_at_completion = herd.biomass / cap;
                }
            }
        }
    }

    HerdBuildOutcome {
        turns_to_complete,
        provisions_over_build,
        progress_at_horizon: herd.rung_work_done(shipped::animal_pastoral(), &ladder),
        fraction_at_completion,
    }
}

// ---- Reports ----------------------------------------------------------------------------------

/// The floors the **ignored report harnesses** print a row for — the four the retired stance axis
/// named, so the measured tables stay comparable with the ones in the rule files. The property tests
/// above sweep [`DESCENDING_FLOORS`] instead, which reaches above the food peak as well.
const REPORT_FLOORS: [f32; 4] = [0.5, 0.3, 0.15, 0.0];

// ---- The properties ---------------------------------------------------------------------------

/// **The floor ladder, deepening** — swept as the numbers they are, now that a labor assignment
/// carries a floor rather than a stance. `1.0` and `0.8` are included because they are reachable and
/// were not before: a dial can be dragged *above* the food peak, into deliberate under-harvest.
const DESCENDING_FLOORS: [f32; 6] = [1.0, 0.8, 0.5, 0.3, 0.15, 0.0];

/// *"Take everything"* — the floor-`0` end of the dial, named because `0.0` as a bare argument reads
/// as an absent value rather than as the deliberate instruction it is.
const STRIP_IT_BARE: f32 = 0.0;

/// Crew sizes the turn-one property is swept over: **one** worker (labor-bound on any real source),
/// a small band, and a crew so large the ceiling is the only thing that can bind. The property must
/// hold in every regime — a take that were monotone only when the ceiling binds would be monotone in
/// the *crew*, not in the floor.
const PROBE_CREW_SIZES: [u32; 3] = [1, 8, FULLY_STAFFED_HUNTERS];

/// Nothing may be taken from a source and reported as zero: the paired **liveness** bound every
/// monotonicity assertion below carries, so an ordering cannot pass by everything collapsing to `0`.
const SOME_TAKE: f32 = 0.0;

/// **A floor of `1.0` leaves the whole stock standing** — `B − 1.0·K` is `0` at capacity, so the
/// crew takes nothing. Deliberate under-harvest is a legal instruction the dial can give and the
/// retired stance axis could not express, so it is swept beside the rest and asserted as the zero it
/// honestly is rather than being excused from the liveness bound.
const TAKE_NOTHING_FLOOR: f32 = 1.0;

#[test]
fn a_deeper_floor_never_takes_less_on_turn_one_on_either_web() {
    for &crew in &PROBE_CREW_SIZES {
        // --- The plant web. A full stand, so every floor below `K` has room above it.
        let plant: Vec<f32> = DESCENDING_FLOORS
            .iter()
            .map(|&floor| {
                run_patch_with_crew(floor, None, crew.min(FULLY_STAFFED_FORAGERS)).first_turn_take
            })
            .collect();
        for (deeper, shallower) in plant.iter().skip(1).zip(plant.iter()) {
            assert!(
                *deeper >= *shallower - PROBE_TAKE_EPSILON,
                "plant, {crew} foragers: a deeper floor must never take LESS on turn one: {plant:?}"
            );
        }
        assert_live_below_capacity(&plant, &format!("plant, {crew} foragers"));

        // --- The animal web, over the whole probe roster (fast breeders to megafauna): the
        // whole-animal quantiser is where a monotone ceiling could still produce a non-monotone take.
        for key in PROBE_SPECIES {
            let animal: Vec<f32> = DESCENDING_FLOORS
                .iter()
                .map(|&floor| run_herd_with_crew(key, floor, None, FULL_HERD, crew).first_turn_take)
                .collect();
            for (deeper, shallower) in animal.iter().skip(1).zip(animal.iter()) {
                assert!(
                    *deeper >= *shallower - PROBE_TAKE_EPSILON,
                    "{key}, {crew} hunters: a deeper floor must never take LESS on turn one: \
                     {animal:?}"
                );
            }
            // **The liveness pair asks whether the party could bring one down IN ONE TURN** — the
            // premise the fight added (`docs/plan_hunt_through_combat.md` §4.2). Below that
            // threshold **turn one** is honestly zero at every floor, and that is a statement about
            // the fight, not about the floor: asserting liveness there would be asserting that a
            // lone hunter can drop a mammoth on the spot. So the two regimes are asserted as the two
            // different things they are.
            //
            // **It is a claim about turn one and nothing more.** Damage carries between turns now,
            // so the same party *does* kill on a later turn — that is
            // `hunt_fight::a_sub_threshold_party_kills_after_enough_turns`, and it is why the zeros
            // below are read off `first_turn_take` rather than the 600-turn total beside it.
            if crew >= hunters_to_bring_one_down(key) {
                assert_live_at_depth(&animal, &format!("{key}, {crew} hunters"));
            } else {
                assert!(
                    animal.iter().all(|take| *take == 0.0),
                    "{key}, {crew} hunters: a party that cannot bring one down in a turn takes \
                     nothing on turn one at ANY floor — no floor is deep enough to substitute for a \
                     weapon: {animal:?}"
                );
                // **And the horizon is the other half.** Left long enough the SAME party grinds the
                // animal down, so a zero here must be a statement about one turn and not about the
                // party. Without this the block above would pass identically on a stateless
                // resolver — the model the accumulator replaced.
                let over_time = run_herd_with_crew(key, STRIP_IT_BARE, None, FULL_HERD, crew);
                assert!(
                    over_time.total_take > 0.0,
                    "{key}, {crew} hunters: a sub-threshold party must still kill EVENTUALLY — \
                     damage carries between turns, so the turn-one zeros above are about the turn, \
                     not about the party"
                );
            }
        }
    }
}

/// **The smallest party that can bring one animal of this species down in a single turn** —
/// `ceil(durability / (landing_chance × blow_damage))` at the shipped kitted tier
/// (`docs/plan_hunt_through_combat.md` §4.2), derived from config rather than tabulated so a retune
/// of any of the three inputs moves it.
///
/// **Damage carries between turns** (§4.2), so a party below this threshold takes nothing **on turn
/// one** at every floor and then, given enough turns, a whole animal. That list of turn-one zeros
/// orders perfectly, which is exactly why the sweep above must not read it as a floor property — and
/// why the sweep pairs it with the horizon assertion that the same party does eventually eat.
///
/// A party that cannot beat the quarry's `defense` at all can never bring one down, at any headcount
/// — §0.2's founding case — so this answers [`u32::MAX`] there rather than a large finite crew.
/// The probe hunter carries no scatter beyond the quarry's own wariness.
const PROBE_DISPERSION: f32 = 1.0;

fn hunters_to_bring_one_down(species_key: &str) -> u32 {
    let fauna = probe_fauna();
    let party = crate::fauna::HuntingParty::builtin_equipped();
    let quarry = fauna
        .species
        .get(species_key)
        .expect("probe names a shipped species");
    let hunter = party.best_equipped_hunter();
    let fight = fauna.quarry_fight_for(&quarry.display_name);
    if !crate::fauna::crew_worth_planning(&hunter, PROBE_DISPERSION, &fight, &party.tuning) {
        return u32::MAX;
    }
    let per_hunter = crate::combat::expected_damage_per_blow(
        &hunter,
        crate::combat::NEUTRAL_LANDING,
        &quarry.combat,
        &crate::combat::CombatTuning::default(),
    );
    (quarry.combat.durability / per_hunter).ceil() as u32
}

/// **The liveness bound that pairs with every turn-one monotonicity assertion** — a full source has
/// room above every floor *below* `K`, so each of those must take something; the `1.0` end must take
/// exactly nothing, because that is what "leave it all standing" means.
///
/// Stated as one helper because an ordering assertion is satisfied by a list of zeros, and the
/// interesting failure — a take path that quietly returns `0` everywhere — orders perfectly.
fn assert_live_below_capacity(takes: &[f32], label: &str) {
    for (floor, take) in DESCENDING_FLOORS.iter().zip(takes.iter()) {
        if *floor >= TAKE_NOTHING_FLOOR {
            assert_eq!(
                *take, 0.0,
                "{label}, floor {floor}: leaving the whole stock standing takes nothing: {takes:?}"
            );
        } else {
            assert!(
                *take > SOME_TAKE,
                "{label}, floor {floor}: a full source has room above every floor below `K`, so it \
                 must take something on turn one: {takes:?}"
            );
        }
    }
}

/// **The animal web's liveness bound: the whole-body quantum and the crowd cap decide how shallow a
/// floor still pays on turn one.** A close-combat crowd is capped at `close_combat_max × size_factor`
/// attackers per body, so against a heavy body no headcount finishes one in a turn: a mammoth's room
/// above a shallow floor is a few bodies, each taking less than a body of expected damage, and
/// the turn honestly pays no whole body there (the damage banks and lands on a later turn). So the
/// claim is the part that holds at every size: leaving the stock standing takes exactly nothing, the
/// deepest floor (nothing left standing) takes something, and the takes never fall as the floor
/// deepens (asserted by the caller).
fn assert_live_at_depth(takes: &[f32], label: &str) {
    for (floor, take) in DESCENDING_FLOORS.iter().zip(takes.iter()) {
        if *floor >= TAKE_NOTHING_FLOOR {
            assert_eq!(
                *take, 0.0,
                "{label}, floor {floor}: leaving the whole stock standing takes nothing: {takes:?}"
            );
        }
    }
    let deepest = takes.last().copied().unwrap_or(0.0);
    assert!(
        deepest > SOME_TAKE,
        "{label}: stripping the stock bare must take something on turn one: {takes:?}"
    );
}

/// **The other half of the trade, and the PIVOT AT `K/2`** (`docs/plan_harvest_floor.md` §2).
///
/// The sustained take at floor `f` is the regrowth there, `r·fK·(1−f)`, which **peaks at `f = 0.5`**.
/// So the 600-turn total is not monotone across the dial's whole range — it is monotone on each side
/// of the food peak, and the peak is the answer:
///
/// - **below `K/2`** a deeper floor yields LESS over time (the trade against taking more *now*, which
///   the turn-one test pins);
/// - **above `K/2`** a shallower floor also yields less — deliberate under-harvest, which the retired
///   four-stance axis could not express at all and the dial can.
///
/// Asserting the peak rather than a one-sided ordering is what makes this test see the model instead
/// of the four values the old axis happened to name, all of which sat at or below `0.5`.
///
/// Read at the fully-staffed crew: the question is what the FLOOR costs over time, so labour must not
/// be the binding term.
#[test]
fn the_six_hundred_turn_total_peaks_at_the_food_peak_on_either_web() {
    let plant: Vec<f32> = DESCENDING_FLOORS
        .iter()
        .map(|&floor| run_patch(floor, None).total_take)
        .collect();
    assert_peaks_at_the_food_peak(&plant, "plant");
    for (floor, total) in DESCENDING_FLOORS.iter().zip(plant.iter()) {
        if *floor >= TAKE_NOTHING_FLOOR {
            continue;
        }
        assert!(
            *total > SOME_TAKE,
            "plant, floor {floor}: a patch reseeds, so every floor below `K` keeps paying \
             something over {PROBE_TURNS} turns: {plant:?}"
        );
    }

    for key in PROBE_SPECIES {
        let animal: Vec<f32> = DESCENDING_FLOORS
            .iter()
            .map(|&floor| run_herd(key, floor, None, FULL_HERD).total_take)
            .collect();
        assert_peaks_at_the_food_peak(&animal, key);
        for (floor, total) in DESCENDING_FLOORS.iter().zip(animal.iter()) {
            if *floor >= TAKE_NOTHING_FLOOR {
                continue;
            }
            assert!(
                *total > SOME_TAKE,
                "{key}, floor {floor}: every floor below `K` delivers SOMETHING over \
                 {PROBE_TURNS} turns — the deepest one at least strips the source once: {animal:?}"
            );
        }
    }
}

/// The 600-turn totals rise to the food peak and fall away from it on both sides, and the peak is a
/// **strict** maximum — a tie would mean the pivot the whole model turns on is not actually there.
///
/// `DESCENDING_FLOORS` runs shallow → deep, so the peak's index splits it into a rising tail and a
/// falling one when read in that order.
fn assert_peaks_at_the_food_peak(totals: &[f32], label: &str) {
    let peak = DESCENDING_FLOORS
        .iter()
        .position(|floor| *floor == crate::fauna::MSY_BIOMASS_FRACTION)
        .expect("the swept ladder must contain the food peak, or this asserts nothing");
    for window in totals[..=peak].windows(2) {
        assert!(
            window[1] >= window[0] - PROBE_TAKE_EPSILON,
            "{label}: above the food peak, a LOWER floor must not yield less over {PROBE_TURNS} \
             turns — under-harvest is the trade on that side: {totals:?}"
        );
    }
    for window in totals[peak..].windows(2) {
        assert!(
            window[1] <= window[0] + PROBE_TAKE_EPSILON,
            "{label}: below the food peak, a deeper floor must not out-yield a shallower one over \
             {PROBE_TURNS} turns: {totals:?}"
        );
    }
    let best = totals.iter().cloned().fold(f32::NEG_INFINITY, f32::max);
    assert!(
        (totals[peak] - best).abs() < PROBE_TAKE_EPSILON,
        "{label}: the 600-turn total must be MAXIMISED at the food peak `K/2`: {totals:?}"
    );
    assert!(
        totals[peak] > totals[totals.len() - 1] + PROBE_TAKE_EPSILON
            && totals[peak] > totals[0] + PROBE_TAKE_EPSILON,
        "{label}: the peak must be strict on both sides, or the trade is not real: {totals:?}"
    );
}

/// **Same constant, opposite outcome, both pinned** (`docs/plan_harvest_floor.md` §1.1). `floor = 0`
/// means *harvest maximally*, and the two food webs answer it differently **by config that already
/// exists**: a stripped patch is lifted by `reseed_floor_fraction` every turn and comes back; a herd
/// falls under `extinction_floor` and is gone.
///
/// This is the pair that makes "take everything" a web-specific decision rather than one verb with
/// one meaning — and it is asserted here rather than assumed, because both halves ride the same
/// `0.02` and a reader would reasonably expect them to behave the same.
#[test]
fn floor_zero_strips_a_patch_that_recovers_and_a_herd_that_does_not() {
    let labor = LaborConfig::builtin();
    let forage = &labor.forage;
    let cap = forage.capacity_for(REFERENCE_BIOME);

    // --- The plant web: stripped bare, and still alive there.
    let stripped = run_patch(STRIP_IT_BARE, None);
    assert!(
        stripped.turns_to_floor.is_some(),
        "a floor-0 gather must actually strip the stand — otherwise the recovery below is vacuous"
    );
    assert!(
        stripped.take_biomass > SOME_TAKE,
        "…and it keeps paying at the floor rather than dying there — the reseed lift refills it \
         every Logistics turn, which is the whole reason `floor = 0` is survivable on the plant \
         web: {} biomass/turn over the trailing window",
        stripped.take_biomass
    );

    // Left alone, the same stand climbs back out — no despawn, no permanent dead ground.
    let mut recovering = ForagePatch::new(
        UVec2::new(0, 0),
        cap,
        shipped::root_standing(shipped::plant()),
    );
    recovering.biomass = cap * forage.reseed_floor_fraction;
    recovering.refresh_ecology_phase(&patch_ecology(&recovering, forage));
    for _ in 0..PROBE_TURNS {
        regrow_patch(&mut recovering, forage);
    }
    assert_eq!(
        recovering.ecology_phase,
        EcologyPhase::Thriving,
        "a patch driven to floor 0 recovers once the gathering stops: {} of K",
        recovering.biomass / cap
    );

    // --- The animal web: the same 0.02, and the herd crosses it. `advance_herds` despawns there
    // (pinned live in `core_sim/tests/fauna_deplete.rs`); this pins that the take path takes it
    // under.
    let fauna = probe_fauna();
    for key in PROBE_SPECIES {
        let wiped = run_herd(key, STRIP_IT_BARE, None, FULL_HERD);
        assert!(
            wiped.turns_to_extinction_floor.is_some(),
            "{key}: a floor-0 hunt takes the herd under `extinction_floor` ({}), where it disperses",
            fauna.ecology.extinction_floor
        );
        assert!(
            wiped.total_take > SOME_TAKE,
            "{key}: …and it is a HARVEST that does it, not an accounting hole: {}",
            wiped.total_take
        );
    }
}

/// Float slack for a take comparison — a chain of a few multiplications through the conversion rates,
/// on biomass values in the thousands. Ties are legitimate (two floors both labor-bound take the same
/// amount), so the comparisons are non-strict and this only covers the rounding.
const PROBE_TAKE_EPSILON: f32 = 1e-3;

/// The species the animal report covers: a fast breeder, two mid ones, and two slow ones — chosen so
/// both `husbandry_ceiling: wild` (never tameable) and both tameable ceilings are represented.
const PROBE_SPECIES: [&str; 5] = ["rabbit", "deer", "boar", "steppe_runner", "mammoth"];

/// The stance ladder printed as what it now is — four escapement floors, in fractions of `K`.
fn floor_ladder() -> String {
    REPORT_FLOORS
        .iter()
        .map(|floor| format!("{floor:.2}K"))
        .collect::<Vec<_>>()
        .join("  ")
}

fn opt(turn: Option<u32>) -> String {
    turn.map_or_else(|| "-".to_string(), |t| t.to_string())
}

#[test]
#[ignore = "measurement harness — run with --ignored --nocapture"]
fn probe_plant_stances() {
    let labor = LaborConfig::builtin();
    let flora = FloraConfig::builtin();
    let ladder = LadderConfig::builtin();
    let cap = labor.forage.capacity_for(REFERENCE_BIOME);
    let composition =
        flora.realized_composition(REFERENCE_BIOME, UVec2::new(0, 0), REFERENCE_MAP_SEED);
    println!("\n=== PLANT WEB — forage patch, {REFERENCE_BIOME:?}, K = {cap} ===");
    print!("basket:");
    for share in &composition {
        print!(" {} {:.3}", share.species, share.share);
    }
    println!(
        "\nr {}  collapse<{}K  stressed<{}K  reseed floor {}K  floors {}  cultivate work/builder {}",
        labor.forage.ecology.regrowth_rate,
        labor.forage.ecology.collapse_fraction,
        labor.forage.ecology.stressed_fraction,
        labor.forage.reseed_floor_fraction,
        floor_ladder(),
        builder_work_per_turn(&ladder, shipped::cultivate()),
    );

    println!("\n-- Part 1: no build running ({PROBE_TURNS} turns, starting at K) --");
    println!(
        "{:<10} {:>9} {:>9} {:>11} {:>10} {:>10} {:>8} {:>9}",
        "stance", "settles", "final", "phase", "take/turn", "food/turn", "->!thriv", "->floor"
    );
    for stance in REPORT_FLOORS {
        let out = run_patch(stance, None);
        println!(
            "{:<10} {:>8.3}K {:>8.3}K {:>11} {:>10.3} {:>10.3} {:>8} {:>9}",
            format!("{stance:.2}K"),
            out.settled_fraction,
            out.final_fraction,
            format!("{:?}", out.phase),
            out.take_biomass,
            out.provisions,
            opt(out.turns_to_leave_thriving),
            opt(out.turns_to_floor),
        );
    }

    println!("\n-- Part 2: Cultivate in flight --");
    println!(
        "{:<10} {:>9} {:>11} {:>10} {:>10} {:>8} {:>11} {:>11} {:>9}",
        "stance",
        "settles",
        "phase",
        "take/turn",
        "food/turn",
        "->!thriv",
        "buildturns",
        "food/build",
        "B at done"
    );
    for stance in REPORT_FLOORS {
        let held = run_patch(stance, Some(shipped::cultivate()));
        let built = run_plant_build(stance, shipped::cultivate());
        println!(
            "{:<10} {:>8.3}K {:>11} {:>10.3} {:>10.3} {:>8} {:>11} {:>11.2} {:>8.3}K",
            format!("{stance:.2}K"),
            held.settled_fraction,
            format!("{:?}", held.phase),
            held.take_biomass,
            held.provisions,
            opt(held.turns_to_leave_thriving),
            built.turns_to_complete.map_or_else(
                || format!("never({:.2})", built.progress_at_horizon),
                |t| t.to_string()
            ),
            built.provisions_over_build,
            built.fraction_at_completion,
        );
    }
}

#[test]
#[ignore = "measurement harness — run with --ignored --nocapture"]
fn probe_animal_stances() {
    let fauna = probe_fauna();
    let ladder = LadderConfig::builtin();
    println!("\n=== ANIMAL WEB — wild herds ({PROBE_TURNS} turns) ===");
    println!(
        "collapse<{}K  stressed<{}K  extinction floor {}K  floors {}  tame work/builder {}",
        fauna.ecology.collapse_fraction,
        fauna.ecology.stressed_fraction,
        fauna.ecology.extinction_floor,
        floor_ladder(),
        builder_work_per_turn(&ladder, shipped::tame()),
    );

    for key in PROBE_SPECIES {
        let def = &fauna.species[key];
        let cap = species_capacity(def);
        println!(
            "\n-- {} (r {}, K {}, body {}, ceiling {:?}) --",
            def.display_name,
            def.regrowth_rate.unwrap_or(fauna.ecology.regrowth_rate),
            cap,
            def.body_mass,
            def.husbandry_ceiling,
        );
        println!(
            "{:<10} {:>9} {:>9} {:>11} {:>10} {:>10} {:>8} {:>9}",
            "stance", "settles", "final", "phase", "take/turn", "food/turn", "->!thriv", "->floor"
        );
        for stance in REPORT_FLOORS {
            let out = run_herd(key, stance, None, FULL_HERD);
            println!(
                "{:<10} {:>8.3}K {:>8.3}K {:>11} {:>10.3} {:>10.3} {:>8} {:>9}",
                format!("{stance:.2}K"),
                out.settled_fraction,
                out.final_fraction,
                format!("{:?}", out.phase),
                out.take_biomass,
                out.provisions,
                opt(out.turns_to_leave_thriving),
                opt(out.turns_to_extinction_floor),
            );
        }
        if def.husbandry_ceiling == Some(shipped::animal_wild()) {
            println!("  (Tame: n/a — husbandry_ceiling is `wild`, the species never tames)");
            continue;
        }
        for (label, start) in [("from K", FULL_HERD), ("from K/2", HALF_K_HERD)] {
            println!(
                "  Tame in flight, {label} (taming cost x{}):",
                fauna.taming_cost_multiplier_for(&def.display_name)
            );
            println!(
                "  {:<10} {:>9} {:>11} {:>10} {:>10} {:>8} {:>11} {:>11} {:>9}",
                "stance",
                "settles",
                "phase",
                "take/turn",
                "food/turn",
                "->!thriv",
                "buildturns",
                "food/build",
                "B at done"
            );
            for stance in REPORT_FLOORS {
                let held = run_herd(key, stance, Some(shipped::tame()), start);
                let built = run_tame(key, stance, start);
                println!(
                    "  {:<10} {:>8.3}K {:>11} {:>10.3} {:>10.3} {:>8} {:>11} {:>11.2} {:>8.3}K",
                    format!("{stance:.2}K"),
                    held.settled_fraction,
                    format!("{:?}", held.phase),
                    held.take_biomass,
                    held.provisions,
                    opt(held.turns_to_leave_thriving),
                    built.turns_to_complete.map_or_else(
                        || format!("never({:.2})", built.progress_at_horizon),
                        |t| t.to_string()
                    ),
                    built.provisions_over_build,
                    built.fraction_at_completion,
                );
            }
        }
    }
}

/// **Part 3 — the build/teaching axis, read off the two seams rather than off the docs.**
/// `RungDef::knowledge_earned` is the one earn seam and `RungDef::build_accrual` the one build seam,
/// so this prints exactly what a caller gets for every (rung × stance × improvement × health) cell.
#[test]
#[ignore = "measurement harness — run with --ignored --nocapture"]
fn probe_build_and_teach_axis() {
    let ladder = LadderConfig::builtin();
    let rungs = [
        ("plant:wild", shipped::plant_wild(), None),
        (
            "plant:tended",
            shipped::plant_tended(),
            Some(shipped::cultivate()),
        ),
        ("plant:farm", shipped::plant_farm(), Some(shipped::sow())),
        ("animal:wild", shipped::animal_wild(), None),
        (
            "animal:pastoral",
            shipped::animal_pastoral(),
            Some(shipped::tame()),
        ),
        ("animal:pen", shipped::animal_pen(), Some(shipped::corral())),
    ];

    println!("\n=== Part 3 — what each rung TEACHES, per floor (RungDef::knowledge_accrual) ===");
    println!("(`eligible` is the caller's 'is anything standing above the floor' gate; the AMOUNT is the floor's, normalised so the food peak is x1.0)");
    println!(
        "{:<16} {:<10} {:>24} {:>18}",
        "rung", "floor", "eligible=true", "eligible=false"
    );
    for (label, key, _) in rungs {
        let rung = ladder.rung(key);
        for floor in REPORT_FLOORS {
            println!(
                "{:<16} {:<10} {:>24} {:>18}",
                label,
                format!("{floor:.2}K"),
                rung.knowledge_accrual(floor, true, &ladder.knowledge)
                    .map_or("-".to_string(), |(id, amount)| format!(
                        "{id} @ {amount:.4}"
                    )),
                rung.knowledge_accrual(floor, false, &ladder.knowledge)
                    .map_or("-".to_string(), |(id, amount)| format!(
                        "{id} @ {amount:.4}"
                    )),
            );
        }
    }

    println!(
        "\n=== Part 3 — WORK UNITS each rung builds per turn, per floor (RungDef::build_accrual) ==="
    );
    println!(
        "(the floor no longer paces the build — it paces the LESSON alone. `cost` is the whole job; \
         the accrual columns are one turn of the rung's reference crew. `upkeep` is what holding the \
         rung costs per turn, and it is also what a fully unmaintained one bleeds: shortfall IS the \
         decay.)"
    );
    println!(
        "{:<16} {:>10} {:<10} {:>10} {:>16} {:>16} {:>10}",
        "rung", "verb", "floor", "cost", "accrual eligible", "accrual !eligible", "upkeep"
    );
    for (label, key, verb) in rungs {
        let rung = ladder.rung(key);
        for floor in REPORT_FLOORS {
            println!(
                "{:<16} {:>10} {:<10} {:>10.2} {:>16.4} {:>16.4} {:>10.4}",
                label,
                verb.map_or("-", |v| v.as_str()),
                format!("{floor:.2}K"),
                rung.build_cost(RUNG_COST_UNSCALED).unwrap_or(0.0),
                rung.build_accrual(
                    verb,
                    true,
                    full_crew(rung, PROBE_REFERENCE_LOAD),
                    crate::intensification::NO_BUILD_GEAR,
                ),
                rung.build_accrual(
                    verb,
                    false,
                    full_crew(rung, PROBE_REFERENCE_LOAD),
                    crate::intensification::NO_BUILD_GEAR,
                ),
                rung.upkeep_demand(PROBE_REFERENCE_LOAD),
            );
        }
    }
}

#[test]
#[ignore = "measurement harness — run with --ignored --nocapture"]
fn probe_rung_three_builds() {
    println!("\n=== Rung 3 — the builds with NO health gate (Sow / Corral) ===");
    println!(
        "plant:farm, {REFERENCE_BIOME:?}, K = {}",
        LaborConfig::builtin().forage.capacity_for(REFERENCE_BIOME)
    );
    println!(
        "{:<10} {:>12} {:>12} {:>9}",
        "stance", "buildturns", "food/build", "B at done"
    );
    for stance in REPORT_FLOORS {
        let built = run_plant_build(stance, shipped::sow());
        println!(
            "{:<10} {:>12} {:>12.2} {:>8.3}K",
            format!("{stance:.2}K"),
            built.turns_to_complete.map_or_else(
                || format!("never({:.2})", built.progress_at_horizon),
                |t| t.to_string()
            ),
            built.provisions_over_build,
            built.fraction_at_completion,
        );
    }

    let fauna = probe_fauna();
    for key in ["rabbit", "boar"] {
        let def = &fauna.species[key];
        println!(
            "\nanimal:pen on an already-tamed {} (r {} x pastoral_gain, K {})",
            def.display_name,
            def.regrowth_rate.unwrap_or(fauna.ecology.regrowth_rate),
            species_capacity(def)
        );
        println!(
            "{:<10} {:>12} {:>12} {:>9}",
            "stance", "buildturns", "food/build", "B at done"
        );
        for stance in REPORT_FLOORS {
            let built = run_corral(key, stance, FULL_HERD);
            println!(
                "{:<10} {:>12} {:>12.2} {:>8.3}K",
                format!("{stance:.2}K"),
                built.turns_to_complete.map_or_else(
                    || format!("never({:.2})", built.progress_at_horizon),
                    |t| t.to_string()
                ),
                built.provisions_over_build,
                built.fraction_at_completion,
            );
        }
    }
}
