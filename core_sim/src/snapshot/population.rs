use std::collections::BTreeMap;

use sim_schema::state::{BandLoadoutSupplyRowState, BandLoadoutWindowState};

use crate::components::LocalStore;
use crate::leaders::LeaderSpecialty;
use crate::leadership::{bank_readings, BankPlace, BankReading};

use super::*;

/// Between two orders in a row's `handsToBench`.
const HANDS_TO_BENCH_SEPARATOR: &str = ", ";

/// **THE ORDERS THAT TOOK A ROW'S HOLD-CREW HANDS, NAMED** - `"1 to the Spears order, 1 to the
/// Baskets order"`, in bench order; empty when none did. The name is the order's published
/// `displayName`.
fn hands_to_bench_text(
    bench: &crate::components::BandBench,
    target: &LaborTarget,
    published: &sim_schema::BenchState,
) -> String {
    bench
        .hold_losses
        .iter()
        .filter(|loss| loss.target.same_source(target))
        .filter_map(|loss| {
            let order = published.orders.get(loss.order)?;
            Some(format!(
                "{} to the {} order",
                loss.hands, order.display_name
            ))
        })
        .collect::<Vec<_>>()
        .join(HANDS_TO_BENCH_SEPARATOR)
}

/// Serialize one labor assignment for the client readout. The `yields` carry this turn's
/// actual/sustainable food income for the source (per-source breakdown; defaulted to `0` when the
/// telemetry row is absent, e.g. an assignment no `advance_labor_allocation` has resolved yet).
// Every term past the assignment itself is one the ROW cannot resolve for itself — each needs a
// registry, both webs, or the band's whole allocation — so they are handed in rather than derived
// here. A bundle struct would only move that list one line up.
/// The wire's reading of "the player set no Max on this row" (`LaborAssignment.maxWorkers`).
const NO_MAX_WORKERS: u32 = 0;

#[allow(clippy::too_many_arguments)]
pub(crate) fn labor_assignment_to_state(
    assignment: &LaborAssignment,
    yields: &SourceYield,
    // **The RESOLVED job this row's source is being raised on** — see [`resolved_build_job`]. Passed
    // in rather than derived here because the resolution needs both webs' registries, which a row
    // has no business holding.
    build_job: String,
    // **The kit this row is priced at**, resolved by the caller — `LaborAssignment::kit_choice` for
    // every ordinary row, and the band's own builders resolution for the `builders` role.
    resolved_kit: crate::equipment_config::KitChoice,
    // **The crew beyond which more hands add nothing on this row, fight included** — see
    // [`assigned_hunt_useful_crew`], which is where it is answered. Passed in for `build_job`'s
    // reason: resolving it needs the herd registry and two configs a row has no business holding.
    hunt_useful_workers: u32,
    // **THE GOOD-SIDE SHORTFALL'S TWO TERMS**, resolved by the caller off the source itself — the
    // stamped material bill and what the band's store paid toward it. Passed in for `build_job`'s
    // reason: the lookup needs both webs' registries.
    material_upkeep_demand: Vec<sim_runtime::MaterialPayoff>,
    material_upkeep_supplied: Vec<sim_runtime::MaterialPayoff>,
    // **HOW FAR THIS ROW'S GEAR REACHES** — workers on it holding a COMPLETE `resolved_kit`, off
    // the band-wide item budget the caller cut every row from (the mustered pass's while a need crew
    // is going out, the standing one otherwise - the same pass the row's `kitToe` is read from). Passed in for `build_job`'s reason:
    // one row cannot resolve it, because the answer depends on what the rows beside it are holding.
    kit_workers_holding: f32,
) -> LaborAssignmentState {
    let mut state = LaborAssignmentState {
        kind: assignment.target.kind().to_string(),
        workers: assignment.workers,
        actual_yield: yields.actual,
        sustainable_yield: yields.sustainable,
        workers_needed: yields.workers_needed,
        wasted_yield: yields.wasted,
        // **What `actual_yield` is made of** (`docs/plan_pen_standing_yield.md`) — the cull and the
        // milk, published as two terms so the itemized readout does no arithmetic. They sum to
        // `actual_yield` by construction; a plant row and a wild hunt row report the whole of it as
        // meat.
        meat_yield: yields.meat,
        standing_yield: yields.standing,
        overdraws: yields.overdraws,
        realized_yield: yields.realized,
        // What the home band cannot eat of `realized_yield` before it spoils (`0` = all of it).
        eaten_shortfall: 1.0 - yields.eaten_fraction,
        // **This row's own keeping hands** — its share of the site's bill, never the site's total.
        keep_hands: yields.keep_hands,
        // The discrete arrival schedule: index `i` = the food landing `i + 1` turns ahead. Cloned
        // rather than moved so the caller's telemetry row (which the band roll-ups below still read)
        // is untouched.
        arrival_schedule: yields.arrivals.clone(),
        // The feed currency (#449) — the value the band's `FODDER` store was credited, published
        // verbatim so the compact readout can state a hay Field's whole product.
        fodder_yield: yields.fodder,
        // The material account (arc #527) — the amounts `credit_material_yield` actually deposited,
        // published verbatim so a cash Field's and a wolf hunt's rows state their whole product
        // instead of `+0.00`. Cloned rather than moved for `arrival_schedule`'s reason: the caller's
        // telemetry row is still read by the band roll-ups below.
        material_yield: yields
            .materials
            .iter()
            .map(|payoff| sim_runtime::MaterialPayoff {
                material_id: payoff.material.clone(),
                amount: payoff.amount,
            })
            .collect(),
        // **THE GOOD-SIDE SHORTFALL, BOTH TERMS AND NEVER THEIR DIFFERENCE** — so a work-row note
        // can name the missing **good** rather than pointing at a keeping stepper that cannot help.
        // Empty on every rung that eats no material, which is every one on the shipped ladder but
        // `animal:pen`. **Never added to the work figures**: the amounts stay separate so a full
        // store cannot paper over missing hands.
        material_upkeep_demand,
        material_upkeep_supplied,
        // **The band the scalar above sits in the middle of** (§6.4). A seeded row carries the
        // real distribution; a resolved row carries the point it paid.
        actual_yield_low: yields.range.low,
        actual_yield_high: yields.range.high,
        // **WHAT IS BEING RAISED ON THIS SOURCE**, `""` for a row with nothing queued. Written for
        // every kind, because a band-wide role never carries one.
        //
        // **It is DERIVED at capture from the band's declared builds** (`docs/plan_standing_upkeep.md`
        // §2.4), which is the single authority: the row itself stopped carrying a verb when the
        // per-source build crew retired, so there is no second store for this to drift from.
        improvement: build_job,
        // **The kit this crew works under**, RESOLVED — the row's yields are priced at exactly it,
        // so the wire states the kit rather than "the player named none". **Every role now names
        // one**, including the two band-wide ones: this used to publish `""` for Scout/Warrior
        // because neither had a kit axis, and the roster giving them one is what changed.
        //
        // **The builders' resolution is handed in**, because theirs is the one default that is not
        // a property of the row: it is derived from the declared build's web, which a single
        // assignment cannot see.
        kit_id: resolved_kit.id().to_string(),
        // **HOW MANY HANDS THIS QUARRY CAN USE, FIGHT INCLUDED** — `0` on every non-hunt row, which
        // has no quarry to fight. Answered by the sim precisely because the client cannot: the
        // fight arm needs the combat tuning and the quarry's profile, which never cross the wire.
        hunt_useful_workers,
        // **THE PLAYER'S OWN RANK ON THIS ROW**, captured live off the allocation exactly as the
        // other intent fields are — the mark is set at command time and the server re-captures after
        // every command, so it arrives on the command's own recapture with no optimistic overlay.
        // Mapped rather than cast: the wire puts the default at `0` and the shedding order does not.
        priority: match assignment.priority {
            SourcePriority::Normal => SourcePriorityState::Normal,
            SourcePriority::High => SourcePriorityState::High,
            SourcePriority::Low => SourcePriorityState::Low,
        },
        // **WORKERS ON THIS ROW HOLDING A COMPLETE KIT**, over the `workers` already on the row —
        // the first thing a work row has ever been able to say about its own shortfall. `== workers`
        // on a row whose kit carries nothing, which has nothing to be short of.
        kit_workers_holding,
        // **THE WORK PARTY, STRAIGHT OFF THE ROW** (`docs/plan_civilization_steps.md` §One work
        // party). It needs nothing handed in: a party is state on the assignment, which is the
        // whole architectural point — *the workers are still the band's, they are just somewhere
        // else* — so the row that staffed it is the row that reports it.
        //
        // **A local row publishes the struct's own zeros**, which is exactly the *"there is no
        // party"* reading `party_workers == 0` states on the wire.
        party_x: assignment.party.as_ref().map_or(0, |p| p.position.x),
        party_y: assignment.party.as_ref().map_or(0, |p| p.position.y),
        party_workers: assignment.party.as_ref().map_or(0, |p| p.workers),
        // **LIVE, off the party the turn left** — never derived from distance or crew.
        hunters_on_the_road: assignment
            .party
            .as_ref()
            .map_or(0, |p| p.hunters_on_the_road()),
        walk_tiles: assignment.party.as_ref().map_or(0, |p| p.walk_tiles),
        walk_out_remaining: assignment
            .party
            .as_ref()
            .map_or(0, |p| p.walk_out_remaining),
        next_load_home_in: assignment
            .party
            .as_ref()
            .map_or(0, |p| p.next_load_home_in()),
        net_rate_home: assignment.party.as_ref().map_or(0.0, |p| p.net_rate_home),
        spoiled_rate_home: assignment
            .party
            .as_ref()
            .map_or(0.0, |p| p.spoiled_rate_home),
        transit_keeps_turns: assignment
            .party
            .as_ref()
            .map_or(0.0, |p| p.transit_keeps_turns),
        // **A far forage row's fodder and materials, home** (#706) — smoothed off the forecast.
        fodder_rate_home: assignment
            .party
            .as_ref()
            .map_or(0.0, |p| p.fodder_rate_home),
        materials_rate_home: assignment
            .party
            .as_ref()
            .map(|p| {
                p.materials_rate_home
                    .iter()
                    .map(|payoff| sim_runtime::MaterialPayoff {
                        material_id: payoff.material.clone(),
                        amount: payoff.amount,
                    })
                    .collect()
            })
            .unwrap_or_default(),
        // **THE SIM'S STAFFING OF THIS ROW** (#871) - straight off the assignment, which the
        // labor pass (or the command's own restaff) stamped. Zero on a row the passes do not staff.
        max_workers: assignment.max_workers.unwrap_or(NO_MAX_WORKERS),
        hold_crew: assignment.staffing.hold_crew,
        reach_crew: assignment.staffing.reach_crew,
        useful_crew: assignment.staffing.useful_crew,
        keepers_staffed: assignment.staffing.keepers,
        kitted_staffed: assignment.staffing.kitted,
        bare_staffed: assignment.staffing.bare,
        // **THE LOAD WAITING AT THE SOURCE** - only the deposit web's load is in the row's own
        // units (material units); a food web's is biomass and is not published here.
        load_units: if matches!(assignment.target, LaborTarget::Extract { .. }) {
            assignment
                .party
                .as_ref()
                .map_or(0.0, |party| party.load_cargo())
        } else {
            0.0
        },
        pack_units: assignment.party.as_ref().map_or(0.0, |p| p.pack_units),
        load_home_in: assignment.party.as_ref().map_or(0, |p| p.load_home_in),
        scouting_range: assignment.scouting_range,
        scouting_reach: assignment.scouting_reach,
        for_tribe: assignment.for_tribe.is_some(),
        scouting_stretch: assignment.scouting_stretch,
        bare_idle: assignment.staffing.bare_idle,
        ..Default::default()
    };
    match &assignment.target {
        LaborTarget::Forage {
            tile,
            floor,
            species,
            take_species,
        } => {
            state.target_x = tile.x;
            state.target_y = tile.y;
            state.floor = *floor;
            state.species = species.clone().unwrap_or_default();
            // **WHICH PLANTS THIS CREW CARRIES HOME** — the take selection, published so it
            // round-trips (a compose sheet reopened on the row has no other way to show what the
            // crew was sent for) and in the collection's own ascending order, which is the only
            // order it has. **Empty is "take everything"**, the default, never "unknown".
            state.take_species = take_species.keys().map(str::to_string).collect();
        }
        LaborTarget::Hunt {
            fauna_id,
            floor,
            move_with_herd,
            leave_kill,
        } => {
            state.fauna_id = fauna_id.clone();
            state.floor = *floor;
            state.move_with_herd = *move_with_herd;
            state.leave_kill = *leave_kill;
        }
        // **THE TILE AND THE MATERIAL — BOTH HALVES OF THE WORKING'S KEY.** One tile can hold two
        // workings, so the coords alone cannot tell a felling crew from a quarrying crew standing on
        // the same wooded highland; the pair is what joins this row to its `DepositState`.
        LaborTarget::Extract {
            tile,
            material,
            floor,
        } => {
            state.target_x = tile.x;
            state.target_y = tile.y;
            state.material = material.clone();
            // **The same field a forage and a hunt row publish**, because it is the same quantity:
            // where this crew stops, as a fraction of the source's capacity. What a deposit row adds
            // is that the sim composes it with the *rung's* own floor as a maximum, which is why
            // `DepositState::rung_floor_fraction` rides the working's row beside it.
            state.floor = *floor;
        }
        // **A TILE IMPROVEMENT'S CREW ROW** - the tile and the branch are the key that joins it to
        // its `TileImprovementState`. No floor, species or material: it takes nothing.
        LaborTarget::Tile { tile, branch } => {
            state.target_x = tile.x;
            state.target_y = tile.y;
            state.branch = branch.as_str().to_string();
        }
        // **A BAND IMPROVEMENT'S CREW ROW** - the branch is the key that joins it to the band's own
        // `BandImprovementState`; it stands at the camp, so it names no tile.
        LaborTarget::Band { branch, .. } => {
            state.branch = branch.as_str().to_string();
        }
        // The seven band-wide roles carry no source and no floor: their whole content is the head
        // count already on the row.
        LaborTarget::Scout | LaborTarget::Warrior | LaborTarget::Roadwork => {}
    }
    state
}

/// **The gear one hunt row's useful-crew cap is quoted from** — the row's own resolved kit, the
/// band's wear ledger, and the band's whole allocation. Bundled exactly as [`BandKitLevers`] is:
/// three references that only ever travel together, and that must describe one band.
pub(crate) struct HuntCrewGear<'a> {
    /// The kit the row's yields are priced at, already resolved.
    pub(crate) kit: &'a crate::equipment_config::KitChoice,
    /// The band's live wear ledger — the curve re-divides it per crew size, so a band with five
    /// spears is quoted the mix it actually fields at each size.
    pub(crate) wear: &'a BandEquipment,
    /// The band's whole allocation — the rows BESIDE this one are what the quoted crew competes
    /// with for that ledger, so a ceiling quoted off the full stock would offer hands the traps on
    /// the row next door are already holding (`equipment.md` → "ONE BAND, ONE SET OF GEAR").
    pub(crate) allocation: &'a LaborAllocation,
    /// Every row's take-kit claim, index-aligned with `allocation.assignments`
    /// ([`crate::take_claims::row_claims`]).
    pub(crate) claims: &'a [f32],
    /// The band's idle hands, mustered before any donor (a need row's pricing).
    pub(crate) idle: u32,
    /// Whether a source is within the band's work range - the donor predicate.
    pub(crate) is_local: &'a dyn Fn(&LaborTarget) -> bool,
    /// The crafting bench as a donor beside the rows (`None` = no bench, or nobody at it).
    pub(crate) bench: Option<crate::components::MusterBench>,
}

/// **THE CREW BEYOND WHICH MORE HANDS ADD NOTHING ON THIS ROW, *FIGHT INCLUDED*** — the sim's
/// answer to the Work board's `+` gate, published on the row so the board never derives it.
///
/// # It is the crew-take curve's plateau, and it is that number *by construction*
///
/// [`crate::fauna::hunt_useful_crew`] of [`crate::fauna::hunt_crew_take_curve`] — the very call
/// `forecast_query::answer_hunt_crew_take` makes to build the rows the compose sheet plateaus
/// itself. One producer, two transports: the sheet gets the curve because it is asking about a crew
/// it has not committed yet, and the board gets the scalar because it renders many rows a frame and
/// cannot round-trip for each of them.
///
/// **The defect this closes** is that the board's gate priced an already-worked row with no reply in
/// hand, so it divided the room by the *fightless* engagement reach — `body_mass × stayed`, with no
/// attack, no defense and no durability — and quoted a different ceiling from the compose sheet for
/// the same herd. On a fight-bound quarry that reads 2.3× high.
///
/// # The assignment fixes every term, which is why no ask is needed
///
/// The row already names the herd and the floor, the band already holds the kit and the wear, and
/// the reachable crew is the row's own hands plus the band's idle ones — the same pool the compose
/// sheet's stepper is capped at, and the same domain it asks its curve over.
///
/// [`crate::fauna::NO_USEFUL_CREW`] for every non-hunt row (no quarry to fight) and for a herd that
/// has left the registry.
fn assigned_hunt_useful_crew(
    target: &LaborTarget,
    // This source's own crew pool — the hands on the row plus the band's idle ones.
    crew_pool: u32,
    gear: &HuntCrewGear<'_>,
    kit_levers: &BandKitLevers<'_>,
    hunt_crew_levers: &HuntCrewLevers<'_>,
    herds: &crate::fauna::HerdRegistry,
) -> u32 {
    with_hunt_curve(
        target,
        crew_pool,
        gear,
        kit_levers,
        hunt_crew_levers,
        herds,
        |inputs| {
            crate::fauna::hunt_useful_crew(
                &crate::fauna::hunt_crew_take_curve(inputs),
                crate::fauna::viable_marginal_animals(inputs.herd, inputs.fauna, &inputs.tuning),
            )
        },
    )
    .unwrap_or(crate::fauna::NO_USEFUL_CREW)
}

/// **Run `read` over the hunt crew curve's inputs for one hunt row** — the one assembly of
/// [`crate::fauna::HuntCrewCurveInputs`] on the capture side, shared by the row's useful-crew
/// ceiling and the hunting-by-need readout so both price the same party. `None` for a non-hunt row
/// and for a herd that has left the registry.
fn with_hunt_curve<R>(
    target: &LaborTarget,
    crew_pool: u32,
    gear: &HuntCrewGear<'_>,
    kit_levers: &BandKitLevers<'_>,
    hunt_crew_levers: &HuntCrewLevers<'_>,
    herds: &crate::fauna::HerdRegistry,
    read: impl FnOnce(&crate::fauna::HuntCrewCurveInputs<'_>) -> R,
) -> Option<R> {
    let LaborTarget::Hunt {
        fauna_id, floor, ..
    } = target
    else {
        return None;
    };
    let herd = herds.find(fauna_id)?;
    // Resolved after the two gates, so a non-hunt row pays nothing for a vector it never reads.
    let other_rows = gear
        .allocation
        .rows_excluding_source(kit_levers.config, target, gear.claims);
    // **A NEED ROW IS PRICED OVER THE GEAR THE MUSTER BRINGS**, not over the free units alone.
    let need_idx = gear
        .allocation
        .assignments
        .iter()
        .position(|row| row.is_need_row() && row.target.same_source(target));
    let pricing = need_idx.map(|need_idx| crate::hunt_by_need::MusterPricing {
        allocation: gear.allocation,
        target,
        need_idx,
        idle: gear.idle,
        is_local: gear.is_local,
        bench: gear.bench.clone(),
        claims: gear.claims,
    });
    Some(read(&crate::fauna::HuntCrewCurveInputs {
        herd,
        fauna: hunt_crew_levers.fauna,
        equipment: kit_levers.config,
        kit: gear.kit,
        wear: gear.wear,
        other_rows: &other_rows,
        muster: pricing.as_ref(),
        priority: gear.allocation.priority_on(target),
        intrinsic: kit_levers.person_intrinsic,
        // **BASE, not `expedition_tuning`** — this is a band hunting its own range.
        tuning: hunt_crew_levers.combat.tuning(),
        hunt_injury_damage_per_animal: hunt_crew_levers.combat.hunt_injury_damage_per_animal,
        range_sigmas: hunt_crew_levers.combat.forecast_range_sigmas,
        drives_known: hunt_crew_levers.drives_known,
        floor: *floor,
        carry: hunt_crew_levers.carry,
        max_workers: crew_pool,
        camp_kill: (gear.is_local)(target),
        keeping: crate::fauna::herd_crew_keeping_next_turn(
            herd,
            hunt_crew_levers.fauna,
            hunt_crew_levers.ladder,
            None,
        ),
    }))
}

/// **WHAT A NEED ROW PUBLISHES ABOUT NEXT TURN'S HUNT** — [`crate::hunt_by_need::assess_need`] over
/// the same curve inputs the labor pass assembles, priced over the **musterable pool** (idle hands
/// plus every donor row's), with the band's runway as the published `turnsOfFood`.
///
/// `None` when the herd is gone or beyond `band_work_range` of the band: the turn forces
/// `muster_crew` to `0` there and never posts a party for a need row, so the wire states *waiting,
/// never* ([`crate::hunt_by_need::NO_HUNT_NEEDED`]).
// The row cannot resolve any of these for itself: the pool, the runway, the band's position, its
// gear and both levers each come from a different part of the capture.
#[allow(clippy::too_many_arguments)]
fn need_row_assessment(
    target: &LaborTarget,
    pool: u32,
    cohort: &PopulationCohort,
    demographics: &DemographicsConfig,
    held: &crate::spoilage::HeldPreservation,
    is_expedition: bool,
    band_position: Option<bevy::math::UVec2>,
    gear: &HuntCrewGear<'_>,
    kit_levers: &BandKitLevers<'_>,
    hunt_crew_levers: &HuntCrewLevers<'_>,
    sources: &BuildSourceInputs<'_>,
) -> Option<(crate::hunt_by_need::NeedAssessment, f32)> {
    let LaborTarget::Hunt { fauna_id, .. } = target else {
        return None;
    };
    let herd = sources.herds.find(fauna_id)?;
    let in_camp_range =
        band_position.is_some_and(|band| sources.within_work_range(band, herd.current_pos));
    if !in_camp_range {
        return None;
    }
    let clock = crate::hunt_by_need::need_clock(
        cohort,
        Some(gear.allocation),
        demographics,
        held,
        is_expedition,
        herd,
        hunt_crew_levers.fauna,
    );
    with_hunt_curve(
        target,
        pool,
        gear,
        kit_levers,
        hunt_crew_levers,
        sources.herds,
        |inputs| {
            crate::hunt_by_need::assess_need(
                inputs,
                sources.labor.arrivals_horizon_turns,
                clock.runway,
                hunt_crew_levers.fauna.follow.need_margin_turns,
                // A hunt in progress is already a stored plan (`muster_crew > 0`); the capture
                // never re-derives it, so a waiting row is assessed on the runway alone.
                false,
                &clock.meal,
            )
        },
    )
    .map(|assessment| (assessment, clock.runway))
}

/// **THE BAND'S TOOL-SHORTFALL LINES ON THE TURN THE HUNT GOES OUT** - the allocation with the need
/// row's `crew` mustered through [`LaborAllocation::muster_donors`] (kit-carrying donors bring
/// their kit), every row's claim struck again and the budget settled on them. Pools and site crews
/// are unchanged by a muster, so only the take rows' lines differ from the standing pass.
/// **THE HUNT-TURN PASS FOR A BAND, or `None` with no crew planned** - the need row whose stored
/// `LaborAssignment::planned_crew` (the meal-sized crew the labor pass priced at its foot, sending or
/// waiting, so the kit is flagged ahead of the hunt) is a crew, mustered
/// through [`mustered_take_gear`]. The snapshot's `craftSuggestions` and auto-craft both take it
/// through [`crate::craft_suggestions::band_suggestions`], so the two read one list.
#[allow(clippy::too_many_arguments)]
pub(crate) fn hunt_turn_lines(
    allocation: &LaborAllocation,
    levied: &crate::tribe_levy::LeviedBuilds,
    idle: u32,
    is_local: &dyn Fn(&LaborTarget) -> bool,
    bench: Option<crate::components::MusterBench>,
    sources: &crate::take_claims::ClaimSources<'_>,
    wear: &crate::components::BandEquipment,
    equipment: &crate::equipment_config::EquipmentConfig,
    sent: Option<&MusteredTakeGear>,
) -> Option<Vec<crate::craft_suggestions::ToolShortfallLine>> {
    let need_idx = allocation
        .assignments
        .iter()
        .position(|row| row.is_need_row() && row.planned_crew > 0)?;
    let crew = allocation.assignments[need_idx].planned_crew;
    // **ONE COMPUTATION**: the capture already struck the mustered gear for a crew that is going out;
    // when that is this very crew it is reused rather than derived a second time.
    let owned;
    let pass = match sent.filter(|pass| pass.need_idx == need_idx && pass.crew == crew) {
        Some(pass) => pass,
        None => {
            owned = mustered_take_gear(
                allocation, need_idx, crew, idle, is_local, bench, sources, wear, equipment,
            );
            &owned
        }
    };
    let take_rows = pass.gear.iter().enumerate().flat_map(|(row, gear)| {
        gear.toe
            .iter()
            .map(move |line| (row, line.item_id.as_str(), line.required, line.filled))
    });
    Some(crate::craft_suggestions::band_tool_shortfall_lines(
        &pass.allocation,
        levied,
        take_rows,
        equipment,
        // **The militia's line is the standing pass's** (#1077): a mustered hunt crew leaves the
        // camp's weapons where they are, and the passes' larger reading keeps the standing one.
        &Default::default(),
    ))
}

/// **THE GEAR EVERY TAKE ROW HOLDS ON THE TURN A NEED CREW GOES OUT** - the allocation with the need
/// row's `crew` mustered through [`LaborAllocation::muster_donors`], every row's claim struck again
/// and the budget settled on them, exactly the order the turn runs
/// (`apply_muster` ahead of the kit settlement). The ONE computation behind both the hunt-turn
/// craft suggestions ([`hunt_turn_lines`]) and the rows' published `kitToe` while a crew is going
/// out. Pools and site crews are unchanged by a muster, so only the take rows differ from the
/// standing pass.
pub(crate) struct MusteredTakeGear {
    /// The need row this pass mustered.
    pub(crate) need_idx: usize,
    /// The crew it mustered.
    pub(crate) crew: u32,
    /// The standing allocation with the donors' hands cut and the need row crewed. Index-aligned
    /// with the standing allocation.
    pub(crate) allocation: LaborAllocation,
    /// Every row's settled gear on that allocation.
    pub(crate) gear: Vec<crate::craft_suggestions::TakeRowGear>,
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn mustered_take_gear(
    standing: &LaborAllocation,
    need_idx: usize,
    crew: u32,
    idle: u32,
    is_local: &dyn Fn(&LaborTarget) -> bool,
    bench: Option<crate::components::MusterBench>,
    sources: &crate::take_claims::ClaimSources<'_>,
    wear: &crate::components::BandEquipment,
    equipment: &crate::equipment_config::EquipmentConfig,
) -> MusteredTakeGear {
    let standing_claims = crate::take_claims::row_claims(sources, standing, wear);
    let hunt_kit = standing.assignments[need_idx].kit_choice(equipment);
    let plan = crate::hunt_by_need::MusterPricing {
        allocation: standing,
        target: &standing.assignments[need_idx].target,
        need_idx,
        idle,
        is_local,
        bench,
        claims: &standing_claims.claims,
    }
    .plan_at(crew, &hunt_kit, equipment, wear);
    let mut mustered = standing.clone();
    for (row, hands) in &plan.from_rows {
        mustered.assignments[*row].workers -= hands;
    }
    mustered.assignments[need_idx].workers = plan.total();
    // The turn stamps a crewed need row a camp kill (`apply_muster`); the same predicate here.
    mustered.assignments[need_idx].staffing.camp_kill =
        is_local(&mustered.assignments[need_idx].target);
    let mut claims = crate::take_claims::row_claims_with_idle(
        sources,
        &mustered,
        wear,
        idle.saturating_sub(plan.from_idle),
    );
    // **A CREW THE BAND CANNOT ARM STILL CLAIMS THE KIT IT WOULD NEED.** On a quarry bare hands
    // cannot wound, a band holding none of the kit prices its need row's one equipped hand at the
    // bare attack - a claim of nothing, so the row would show no shortfall and no spear would be
    // suggested. The row's claim is then struck as if the kit were in hand (the reference ledger
    // the wanted crew is sized on), so its `kitToe` states what the crew is missing.
    if mustered.assignments[need_idx].workers > 0 && claims.claims[need_idx] <= 0.0 {
        let reference = crate::hunt_by_need::fully_equipped_ledger(
            &hunt_kit,
            equipment,
            mustered.assignments[need_idx].workers,
        );
        let split = crate::take_claims::take_kit_claim(
            sources,
            &reference,
            crate::take_claims::declared_on(&mustered, &mustered.assignments[need_idx].target),
            &mustered.assignments[need_idx].target,
            &hunt_kit,
            mustered.assignments[need_idx].workers,
        );
        claims.claims[need_idx] = split.claim;
        if let Some(ask) = claims.asks.get_mut(need_idx) {
            *ask = split.claim;
        }
        claims.keep_hands[need_idx] = split.keep_hands;
    }
    // The same settled gear the capture and auto-craft read (`take_row_gear`), now for the mustered
    // allocation.
    let gear = crate::craft_suggestions::take_row_gear(equipment, &mustered, &claims, wear);
    MusteredTakeGear {
        need_idx,
        crew,
        allocation: mustered,
        gear,
    }
}

/// A row's kit-toe lines as the wire carries them.
fn kit_toe_states(
    toe: &[crate::craft_suggestions::KitToeLine],
) -> Vec<sim_schema::KitToeLineState> {
    toe.iter()
        .map(|line| sim_schema::KitToeLineState {
            item_id: line.item_id.clone(),
            required: line.required,
            filled: line.filled,
        })
        .collect()
}

/// Summarize a band's labor allocation into the `activity` string — the dominant assignment's kind,
/// or `"idle"`.
///
/// **The `hunt_mode` half is gone with the stances**: it named the take policy of the largest Hunt
/// assignment, and pressure is a per-source **floor** now (`LaborAssignmentState::floor`). One
/// band-wide string cannot summarise a continuous per-source dial, and rounding one to a label would
/// be the misdescription the floor's `""`-not-nearest rule exists to prevent.
fn allocation_summary(allocation: Option<&LaborAllocation>) -> String {
    allocation
        .into_iter()
        .flat_map(|allocation| allocation.assignments.iter())
        .filter(|a| a.workers > 0)
        .max_by_key(|a| a.workers)
        .map(|a| a.target.kind().to_string())
        .unwrap_or_else(|| "idle".to_string())
}

/// `turns_of_food` sentinel for a cohort that is **not food-limited** — no food demand at all (a
/// zero-population cohort), or income that meets or beats the drain so the larder never empties.
/// The client reads it as ∞.
///
/// **Public because it is the sentinel for BOTH runways** — `turns_of_food` and `turns_of_fodder`
/// are one concept in two currencies and share this one reading, so a test (or any consumer) names
/// the constant rather than the literal `999`.
pub const NOT_FOOD_LIMITED_TURNS: f32 = 999.0;

/// **THE BAND'S FOOD RUNWAY, IN TURNS — the value the wire's `turnsOfFood` carries.** One function so
/// the snapshot capture and the labor pass's hunting-by-need decision (`crate::hunt_by_need`) read
/// the same number and cannot disagree about when the larder runs out.
///
/// The steady income is Σ per-source `realized` (the honest long-run average of the lumpy `actual`),
/// the consumption is the forward `demand` of the people, and a resident band's larder is read less
/// what will rot uneaten (see the derivation at the call site in [`population_state`]).
///
/// **The stock is the larder plus the stores the band owns within reach** (#709), the store part
/// rotting ahead at the pit's shelf lives. The hunting need clock ([`kill_turns_of_food`]) does not
/// count them: dry food keeps longer than a kill, so it is already excluded.
pub(crate) fn band_turns_of_food(
    cohort: &PopulationCohort,
    allocation: Option<&LaborAllocation>,
    demographics: &DemographicsConfig,
    held: &crate::spoilage::HeldPreservation,
    stores: &crate::fixed_store::ReachableStores,
    is_expedition: bool,
) -> f32 {
    let terms = food_terms_over(
        cohort,
        allocation,
        demographics,
        held,
        is_expedition,
        &|_| true,
        Some(stores),
    );
    runway_over(allocation, &terms)
}

/// **THE FOOD A KILL OF `kill_class` REPLACES, AS A RUNWAY** — the need clock's turns
/// (`hunt_by_need`): [`band_turns_of_food`]'s arithmetic over only the larder classes that keep no
/// longer than the kill does ([`crate::spoilage::keeps_no_longer_than`]). A longer-keeping class is
/// a reserve the kill does not stand in for, so a band with a dried stock and no meat reads a runway
/// of nearly nothing and hunts at once. The band's own `turnsOfFood` is untouched.
pub(crate) fn kill_turns_of_food(
    cohort: &PopulationCohort,
    allocation: Option<&LaborAllocation>,
    demographics: &DemographicsConfig,
    held: &crate::spoilage::HeldPreservation,
    is_expedition: bool,
    kill_class: &str,
) -> f32 {
    runway_over(
        allocation,
        &kill_food_terms(
            cohort,
            allocation,
            demographics,
            held,
            is_expedition,
            kill_class,
        ),
    )
}

fn runway_over(allocation: Option<&LaborAllocation>, terms: &BandFoodTerms) -> f32 {
    if terms.demand.raw() <= 0 {
        NOT_FOOD_LIMITED_TURNS
    } else {
        larder_runway_turns(
            terms.usable_larder,
            terms.demand.to_f32(),
            terms.steady_income,
            &merged_arrival_schedule(allocation),
            MealOrder::BeforeIncome,
        )
    }
}

/// **THE THREE TERMS A BAND'S FOOD IS READ FROM** — shared by the runway ([`band_turns_of_food`]) and
/// the need clock ([`kill_turns_of_food`]), so the two cannot price the same band's larder
/// differently.
pub(crate) struct BandFoodTerms {
    /// What the people want to eat each turn (`food_demand`, the forward need).
    pub demand: crate::scalar::Scalar,
    /// Σ per-source `realized` — the steady income, the honest average of the lumpy `actual`.
    pub steady_income: f32,
    /// The larder less what will rot uneaten (`spoilage::rot_ahead`); a detached party reads its
    /// pack whole.
    pub usable_larder: f32,
}

/// The food terms over only the larder classes that keep no longer than `kill_class`.
pub(crate) fn kill_food_terms(
    cohort: &PopulationCohort,
    allocation: Option<&LaborAllocation>,
    demographics: &DemographicsConfig,
    held: &crate::spoilage::HeldPreservation,
    is_expedition: bool,
    kill_class: &str,
) -> BandFoodTerms {
    food_terms_over(
        cohort,
        allocation,
        demographics,
        held,
        is_expedition,
        &|class| {
            crate::spoilage::keeps_no_longer_than(&demographics.keeping, held, class, kill_class)
        },
        None,
    )
}

/// **WHAT THE BAND EATS EACH TURN BEYOND ITS OTHER ROWS** - `max(0, demand - Σ eaten)` over every
/// standing row but the one for `source` (`None` leaves none out: a source the band does not work
/// yet). The same demand and steady income `food_terms_over` reads, so the figure a caravan forecast
/// caps an aged pack at ([`crate::work_party::TransitRot::meals_per_turn`]) and the one the wire lets
/// a seat compute (`food_need` less the other rows' `realized_yield x eaten_fraction`) are one number.
pub(crate) fn net_eat_without(
    cohort: &PopulationCohort,
    allocation: &LaborAllocation,
    demographics: &DemographicsConfig,
    source: Option<&crate::components::LaborTarget>,
) -> f32 {
    let demand = food_demand(
        cohort.children,
        cohort.working + cohort.fed_party_workers,
        cohort.elders,
        &demographics.consumption,
    )
    .to_f32();
    let others: f32 = allocation
        .assignments
        .iter()
        .zip(&allocation.last_yields)
        .filter(|(row, _)| !row.is_need_row())
        .filter(|(row, _)| !source.is_some_and(|target| row.target.same_source(target)))
        .map(|(_, yields)| yields.eaten_realized())
        .sum();
    (demand - others).max(0.0)
}

/// **THE ROWS' YIELDS THAT ARE STANDING INCOME** - every row's retained yield but a need row's.
///
/// A need row holds no hands: on a hunt turn the labor pass lends it a one-turn crew and projects
/// its `realized` and arrivals as if that crew worked the herd every turn. Counted as income, a kill
/// that has just landed reads as a steady supply, the need clock sees a long runway and the next
/// hunt waits a turn. The food a kill brought is already in the larder, so leaving the row out
/// costs the band nothing real. This is the one seam the band's runway, the need clock, the meal and
/// `huntMeals` all read their income through (`food_terms_over`, `merged_arrival_schedule`).
fn standing_yields(
    allocation: &LaborAllocation,
) -> impl Iterator<Item = &crate::components::SourceYield> {
    allocation
        .assignments
        .iter()
        .zip(&allocation.last_yields)
        .filter(|(row, _)| !row.is_need_row())
        .map(|(_, yields)| yields)
}

/// **A BAND'S FOOD DEMAND AND STEADY INCOME, for the logistics forecast** (#1075) — the same two
/// terms [`food_terms_over`] reads (the forward need counting the fed party, and Σ standing
/// `eaten_realized`), without the larder side: logistics counts the stock itself.
pub(crate) fn band_food_rates(
    cohort: &PopulationCohort,
    allocation: Option<&LaborAllocation>,
    demographics: &DemographicsConfig,
) -> (f32, f32) {
    let demand = food_demand(
        cohort.children,
        cohort.working + cohort.fed_party_workers,
        cohort.elders,
        &demographics.consumption,
    );
    let income: f32 = allocation
        .map(|a| standing_yields(a).map(|y| y.eaten_realized()).sum())
        .unwrap_or(0.0);
    (demand.to_f32(), income)
}

fn food_terms_over(
    cohort: &PopulationCohort,
    allocation: Option<&LaborAllocation>,
    demographics: &DemographicsConfig,
    held: &crate::spoilage::HeldPreservation,
    is_expedition: bool,
    counts: &dyn Fn(&str) -> bool,
    stores: Option<&crate::fixed_store::ReachableStores>,
) -> BandFoodTerms {
    // **The forward need counts the party the band feeds**, the same mouths its meal does.
    let demand = food_demand(
        cohort.children,
        cohort.working + cohort.fed_party_workers,
        cohort.elders,
        &demographics.consumption,
    );
    let steady_income: f32 = allocation
        .map(|a| standing_yields(a).map(|y| y.eaten_realized()).sum())
        .unwrap_or(0.0);
    let larder = cohort.stores.food().retaining(counts);
    let usable_larder = if is_expedition {
        larder.total()
    } else if let Some(stores) = stores.filter(|stores| !stores.food.is_empty()) {
        // The pit's food is stock too (#709): eaten soonest-to-spoil first beside the larder's,
        // rotting at the pit's lives.
        larder.total() + stores.total()
            - crate::spoilage::rot_ahead_with_stores(
                &larder,
                &stores.food,
                demand.to_f32(),
                &demographics.keeping,
                held,
                &stores.held,
            )
    } else {
        larder.total()
            - crate::spoilage::rot_ahead(&larder, demand.to_f32(), &demographics.keeping, held)
    };
    BandFoodTerms {
        demand,
        steady_income,
        usable_larder: usable_larder.to_f32(),
    }
}

/// The larder runway, in **TURNS until the larder is empty** — the value the wire's `turnsOfFood`
/// carries.
///
/// **One formula, both actors.** `runway = larder / net drain`, `net drain = consumption − income`.
/// An **expedition** has no labor income, so it reduces to `provisions / consumption` — exactly the
/// historical reading, unchanged. A resident band with real income gets the honest number instead of
/// the "we stop gathering and hunting" pessimism the old `larder / demand` assumed.
///
/// **A band's PENS are not in the drain**, and were wrongly subtracted here while a pen drew the
/// larder: a pen eats grass and hay, so no number of animals shortens the people's runway.
///
/// Resolved the way the client's FOOD OUTLOOK chart resolves it, so the two cannot disagree by a
/// turn or two on the same panel:
/// 1. Walk the larder forward over the merged per-source **arrival schedules** (`arrivals[i]` = the
///    food landing `i + 1` turns from now), debiting `consumption` each turn and clamping at zero.
///    The first turn that reaches zero is the answer, counted from now.
/// 2. It never empties within the horizon (or no source was projected at all — an empty schedule
///    is "no data", never a famine): fall back to the smooth `larder / net_drain` on the **steady**
///    `realized` income, capped at the sentinel.
/// 3. `net_drain <= 0` (net-positive, not food-limited): the [`NOT_FOOD_LIMITED_TURNS`] sentinel.
///
/// **`meal` says whether the store is drawn BEFORE the turn's income lands** — see [`MealOrder`].
/// The people's meal is, and that is what makes a band living hand-to-mouth read honestly: income
/// that beats need on average does not feed a meal it arrives after.
pub(crate) fn larder_runway_turns(
    larder: f32,
    consumption: f32,
    steady_income: f32,
    arrivals: &[f32],
    meal: MealOrder,
) -> f32 {
    let drain = consumption;
    let larder = larder.max(0.0);
    if meal == MealOrder::BeforeIncome {
        return meal_first_runway(larder, drain, steady_income, arrivals);
    }
    if !arrivals.is_empty() {
        let mut food = larder;
        for (turn, arrival) in arrivals.iter().enumerate() {
            food = (food + arrival - drain).max(0.0);
            if food <= 0.0 {
                // `turn` is 0-based over "turns from now", so the count is one more.
                return (turn + 1) as f32;
            }
        }
    }
    let net_drain = drain - steady_income;
    if net_drain <= 0.0 {
        return NOT_FOOD_LIMITED_TURNS;
    }
    (larder / net_drain).min(NOT_FOOD_LIMITED_TURNS)
}

/// **The runway when the meal comes before the take** ([`MealOrder::BeforeIncome`]) — in the sim's
/// own order each turn: the meal is checked and eaten, then the turn's take lands.
///
/// **The answer is the meals the store covers before the first it cannot, plus the fraction of that
/// one it can** — `k + available_k / need`, where `available_k` is what the store holds at that
/// meal. So a larder that cannot cover the very next meal reads under one turn, and
/// an expedition with no income reads exactly `provisions / need`, the historical reading.
///
/// Walked over the merged arrival schedule first; if the store survives it (or no source was
/// projected — an empty schedule is *no data*), the same arithmetic in closed form on the steady
/// income from the current larder: with `net = need − income`, the store holds
/// `available_k = larder − k·net` at meal `k`, so the first short meal is
/// `k = ⌊(larder − need) / net⌋ + 1` (or `0` if even the first meal is short). A
/// `net ≤ 0` never runs short: the [`NOT_FOOD_LIMITED_TURNS`] sentinel.
fn meal_first_runway(larder: f32, drain: f32, steady_income: f32, arrivals: &[f32]) -> f32 {
    if drain <= 0.0 {
        return NOT_FOOD_LIMITED_TURNS;
    }
    let mut food = larder;
    for (turn, arrival) in arrivals.iter().enumerate() {
        if food < drain {
            return (turn as f32 + food.max(0.0) / drain).min(NOT_FOOD_LIMITED_TURNS);
        }
        food = food - drain + arrival;
    }
    let net_drain = drain - steady_income;
    if net_drain <= 0.0 {
        return NOT_FOOD_LIMITED_TURNS;
    }
    let first_meal = f64::from(larder);
    let (drain, net_drain) = (f64::from(drain), f64::from(net_drain));
    let short_meal = if first_meal < drain {
        0.0
    } else {
        ((first_meal - drain) / net_drain).floor() + 1.0
    };
    let available = (first_meal - short_meal * net_drain).max(0.0);
    ((short_meal + available / drain) as f32).min(NOT_FOOD_LIMITED_TURNS)
}

/// **Whether a store is eaten from before or with the turn's income** — the one ordering fact
/// [`larder_runway_turns`] needs, because the two stores it serves are drawn at different points.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum MealOrder {
    /// The PEOPLE's larder. `simulate_population` eats `min(need, larder)` in the Population stage
    /// **before** `advance_labor_allocation` credits the turn's take, so a meal is fed only by what
    /// the store held when it began. A band whose larder is below its need at meal time goes hungry
    /// that turn even if its income beats its need on average — the hand-to-mouth band.
    BeforeIncome,
    /// The hay store. A pen's feed is settled inside the labor pass beside the Fields' harvest, so
    /// the turn's income and its draw meet in one step.
    WithIncome,
}

/// The band-wide merged arrival schedule: element-wise sum of every source's `arrivals`, so slot
/// `i` is **all** the food landing `i + 1` turns from now (the client's `_merged_arrival_schedule`).
/// Empty when nothing was projected — Scout/Warrior only, or a source no turn has resolved yet.
fn merged_arrival_schedule(allocation: Option<&LaborAllocation>) -> Vec<f32> {
    let mut merged: Vec<f32> = Vec::new();
    let Some(allocation) = allocation else {
        return merged;
    };
    for yields in standing_yields(allocation) {
        if yields.arrivals.len() > merged.len() {
            merged.resize(yields.arrivals.len(), 0.0);
        }
        for (slot, total) in merged.iter_mut().enumerate().take(yields.arrivals.len()) {
            *total += yields.eaten_arrival(slot);
        }
    }
    merged
}

/// The global expedition levers the snapshot echoes onto **every** cohort (resolved once per
/// capture, not per band) — the linear constants the client's outfit UI multiplies, so it never
/// re-derives the ecology model.
/// See `.claude/rules/core_sim/expeditions.md`.
///
/// **`max_estimated_party` is retired.** It echoed `estimate_party_sizes`' last rung — where the
/// pre-launch estimate tables stopped — and it capped nothing: the sim never read it, and all four
/// client sites that mention it say so in capitals ("IS NOT A RULES CAP AND MUST NOT BE APPLIED
/// HERE"). The tables are gone and the ladder with them, so the echo went too.
pub(crate) struct ExpeditionLevers<'a> {
    /// **The shipment-carry config, carried as a BORROW rather than as a resolved number** — the one
    /// field here that is not a scalar, and deliberately so.
    ///
    /// Shipment carry has **two** rules resolved off it, and the cohort row builder runs both:
    /// [`crate::carry::per_worker_carry`] fills the per-cohort echo the outfit UI
    /// multiplies, and [`crate::carry::carry_capacity`] fills a live trade party's
    /// own `expedition_carry_cap`. Handing down the *config* rather than a pre-multiplied scalar is
    /// what keeps each of those expressed exactly once: a **party-level** term — a wagon that holds
    /// what it holds however many people walk beside it — attaches inside `carry_capacity`, and
    /// a snapshot holding only a per-worker number could not see it. The launch refusal would
    /// enforce the wagon while the published cap went on quoting `workers × per-worker`, and nothing
    /// would fail.
    ///
    /// **The carry is resolved per band row, not once per capture**, for the same reason: an input
    /// that comes to vary by band — a cart kit a band owns — is then a change to the resolver's
    /// arguments and nothing else. The wire contract already absorbs that, because what the field
    /// promises is the resolved number rather than where it was resolved.
    ///
    pub(crate) carry: &'a crate::carry::CarryConfig,
    /// The materials table — the one weight table every mover prices a load through.
    pub(crate) materials: &'a crate::materials_config::MaterialsConfig,
    /// `expedition_config.carry.fodder_carry_weight` — what one unit of **hay** costs in pack space
    /// relative to one unit of food, the third term of the mass expression
    /// `food + this × fodder + Σ (material units × its weight)`.
    ///
    /// Ships because every mover prices goods through one weight table: the launch
    /// refusal is the authority, and a picker that cannot run the sim's expression is a guessing
    /// game the player only loses on submit. Leaving this out under-prices every manifest with a
    /// bale in it.
    pub(crate) carry_fodder_weight: f32,
    pub(crate) hunt_per_worker_provisions: f32,
    /// `labor_config.finish_forecast_horizon_turns` — the scale the finish forecast's "never"
    /// sentinel is relative to. See
    /// [`sim_schema::state::PopulationCohortState::expedition_forecast_horizon_turns`].
    pub(crate) finish_forecast_horizon_turns: u32,
    /// `expedition_config.settle.min_founding_workers` — the working-age floor the **new** band must
    /// clear, echoed per-cohort so the compose sheet can name the number (and word its own refusal)
    /// instead of keeping a second copy of the config. Same idiom as the four above.
    pub(crate) settle_min_founding_workers: u32,
    /// `expedition_config.settle.parent_min_workers` — the twin floor on what the **parent** keeps.
    /// Both floors ship because both are evaluated at the split and reported together.
    pub(crate) settle_parent_min_workers: u32,
    /// [`crate::carry::move_ferry_reach_tiles`] — how far a band moves and keeps everything,
    /// echoed per-cohort on the same idiom as the floors above.
    pub(crate) move_ferry_reach_tiles: u32,
    /// [`crate::expedition_config::ExpeditionConfig::effective_comm_range`] — the messenger reach a
    /// stationed party's report lands instantly inside, echoed per-cohort on the same idiom.
    pub(crate) comm_range_tiles: u32,
}

/// **The TOE levers a cohort's kit readout is resolved against** — the config, plus the *equipped*
/// tiers that live outside `equipment.json` (one home per fact): the bare-handed `person` profile
/// from `creatures.json` and the kitted rates from `labor_config.json`. Bundled so the resolution
/// happens in exactly one place ([`population_state`]) rather than at the capture site.
pub(crate) struct BandKitLevers<'a> {
    pub(crate) config: &'a crate::equipment_config::EquipmentConfig,
    /// The base human's intrinsic combat profile — the *unequipped* attack tier, for a **hunter and
    /// a warrior alike**: `attack` is one stat and `creatures.json`'s `person` row is its one home,
    /// so both roles step up from this same number (`equipment_config::warrior_profile`).
    pub(crate) person_intrinsic: crate::combat::CombatStats,
    /// The viewer's carrier table: the porter's lift is the **no-equipment** HUNT haul, and the pen
    /// collection with it; a held sled lifts at its own row ([`crate::carry::worker_lift`]), so a
    /// pen still shares the haul's one home.
    pub(crate) carry: &'a crate::carry::CarryConfig,
    /// `labor_config.forage.per_worker_biomass_capacity` — the **no-equipment** GATHER baseline.
    pub(crate) baseline_gather_rate: f32,
    /// `labor_config.scout.vantage_range` — the *equipped* vantage sight range (the wayfinding
    /// gear's). Carried as `f32` because the effects axis is continuous; the reveal path rounds.
    pub(crate) equipped_vantage_range: f32,
    /// `labor_config.scout.range_past_local_max` - the most a scouting range may name, echoed
    /// per-cohort for the client's stepper.
    pub(crate) scouting_range_max: u32,
    /// `expedition_config.observe_sight_range` — the *equipped* observation radius a DETACHED PARTY
    /// maps at, which the same wayfinding gear buys. Its own lever beside the vantage's because the
    /// two observers have different **bare** readings; see
    /// [`crate::equipment_config::EquipmentStat::ExpeditionSightRange`].
    pub(crate) equipped_expedition_sight_range: f32,
    /// `combat_config.json` -> `battle` - the levers the Warrior card's muster readout is priced at.
    pub(crate) battle: &'a crate::combat_config::BattleConfig,
    /// The combat tuning a soldier's worth is priced at (`CombatConfig::tuning`) - the Strength the
    /// Warrior card's camp reading is read through.
    pub(crate) tuning: crate::combat::CombatTuning,
}

/// **The two configs an assigned hunt row's useful-crew cap needs beyond the band's own gear** —
/// the take model's roster and the fight's severity dials. Bundled exactly as [`BandKitLevers`] is,
/// and for the same reason: the capture resolves them once and hands one reference down, rather than
/// threading two config borrows through every per-band call.
pub(crate) struct HuntCrewLevers<'a> {
    /// The species roster the engagement, the retreat and the quarry's body all resolve through.
    pub(crate) fauna: &'a FaunaConfig,
    /// The severity dials. **The BASE tuning is what a resident band's row is priced at** — a hunt
    /// on the band's own range is not a raid, and `expedition_tuning` differs by half again in the
    /// fight term.
    pub(crate) combat: &'a crate::combat_config::CombatConfig,
    /// The viewer's carrier table, whose porter lift is the bare carry rate both animal collection
    /// tiers are resolved against. **A CORRALLED row needs it and a stalked one does not** — a pen
    /// fights exactly as the range does since §4.9 item 12b, and the keepers' *haul* is the one term
    /// its curve carries that a stalking row's does not; see `fauna::hunt_crew_take_curve`.
    pub(crate) carry: &'a crate::carry::CarryConfig,
    /// The ladder a kept herd's bill is read off, so a row's curve nets the hands its crew keeps
    /// with first (`docs/plan_site_crews.md` §2.2) — the useful crew then counts its keepers too.
    pub(crate) ladder: &'a crate::intensification::LadderConfig,
    /// **Whether this band's faction knows `drives`** (#799) — the roaming skill that raises a
    /// crew's reach on a large herd. Per band (the struct is built inside the per-band pass), so
    /// every hunt row's curve and claim is struck at the reach the turn's take will have.
    pub(crate) drives_known: bool,
}

/// **A band's progress toward a tribe, as published** — the lever echoes and one row
/// per partner band of its people. Built by [`tribe_progress`] off the checkpointed registry.
pub(crate) struct TribeProgress {
    pub(crate) threshold: f32,
    pub(crate) weights: sim_schema::TribeClosenessState,
    pub(crate) pairs: Vec<sim_schema::TribePairState>,
}

/// **The formed tribe a band belongs to, as published** -- published whether or not the band has a
/// leader of its own.
pub(crate) struct TribeMembership {
    /// The tribe's durable id (`TribeId.0`).
    pub(crate) id: u64,
    pub(crate) name: String,
    /// Every member band's name, largest band first, ties by band id.
    pub(crate) member_names: Vec<String>,
    /// The members' `BandId`s in exactly the order of `member_names`.
    pub(crate) member_bands: Vec<u64>,
    /// What the tribe's leader proposes now (empty `key` = nothing).
    pub(crate) proposal: sim_schema::TribeProposalState,
    /// The tribe's bank of each kind it publishes (`leadership::bank_readings`).
    pub(crate) banks: Vec<BankReading>,
    pub(crate) leader_name: String,
    pub(crate) leader_kind: u8,
    pub(crate) leader_id: u64,
    /// A member band's leader is standing in until one is chosen.
    pub(crate) leader_acting: bool,
    /// Turns before that stand-in is made leader for good (`0` with a settled leader).
    pub(crate) acting_turns_left: u32,
    /// The tribe's own leadership bank and the price of its next leader.
    pub(crate) practice: f32,
    pub(crate) threshold: f32,
    /// How many bands the tribe has: the tribe leader's load.
    pub(crate) member_count: usize,
    /// The tribe's levy ceiling (`sim_schema::TRIBE_LEVY_*`).
    pub(crate) levy_ceiling: u8,
    /// The tribe's scouting range, in tiles past the local range.
    pub(crate) scouting_range: u32,
    /// The tribe's works, with the bands carrying a levy row for each and the heads on those rows.
    pub(crate) works: Vec<sim_schema::state::TribeWorkState>,
    /// The tribe's settlement stage (an index into the stage config), once resolved.
    pub(crate) stage: Option<usize>,
}

/// **The city a band is a ward of, as published** (`crate::city`).
pub(crate) struct CityMembership {
    pub(crate) id: u64,
    pub(crate) name: String,
    pub(crate) ward_bands: Vec<u64>,
    pub(crate) ward_names: Vec<String>,
    pub(crate) mayor_name: String,
    pub(crate) mayor_kind: u8,
    /// The city's settlement stage (an index into the stage config).
    pub(crate) stage: u32,
    pub(crate) failing_turns: u32,
    pub(crate) grace_turns: u32,
    pub(crate) short_of: u8,
    /// This band's `WARD_FOCUS_*`.
    pub(crate) focus: u8,
}

/// **A band's wait to join a city, as published**.
#[derive(Clone)]
pub(crate) struct CityJoinReading {
    pub(crate) turns: u32,
    /// The target city's name.
    pub(crate) target_name: String,
    /// Turns until the band joins on its own.
    pub(crate) turns_left: u32,
    pub(crate) offer: bool,
    pub(crate) target: u64,
}

/// The join clock `band` runs toward a city, with whether the offer is open.
pub(crate) fn city_join_reading(
    registry: &crate::city::CityRegistry,
    band: BandId,
    offer_turns: u32,
    join_after: u32,
) -> Option<CityJoinReading> {
    let clock = registry.join_clock(band)?;
    Some(CityJoinReading {
        turns: clock.turns,
        target_name: registry
            .get(clock.city)
            .map(|city| city.name.clone())
            .unwrap_or_default(),
        turns_left: join_after.saturating_sub(clock.turns),
        offer: clock.turns >= offer_turns,
        target: clock.city.0,
    })
}

/// The city `band` is a ward of, or `None` for a band that is not one. Wards are listed in
/// the city's sim order (`BandId`).
pub(crate) fn city_membership(
    registry: &crate::city::CityRegistry,
    band: BandId,
    names: &BandNameLookup,
    grace_turns: u32,
) -> Option<CityMembership> {
    let city = registry.city_of(band)?;
    let name_of = |ward: &BandId| {
        names
            .get(ward)
            .filter(|name| !name.is_empty())
            .cloned()
            .unwrap_or_else(|| crate::systems::band_label(*ward))
    };
    Some(CityMembership {
        id: city.id.0,
        name: city.name.clone(),
        ward_bands: city.wards.iter().map(|ward| ward.0).collect(),
        ward_names: city.wards.iter().map(name_of).collect(),
        mayor_name: city.mayor.name.clone(),
        mayor_kind: city.mayor.kind.wire_code(),
        stage: city.stage,
        failing_turns: city.failing_turns,
        grace_turns,
        short_of: city.short_of,
        focus: city.focus_of(band).wire_code(),
    })
}

/// **A band's leader reach fields, as published** (`crate::leadership::LeaderReach`): all zero
/// (the default) is nothing to show.
#[derive(Default, Clone, Copy)]
pub(crate) struct ReachReadout {
    pub(crate) leader_reach: f32,
    pub(crate) leader_load: f32,
    pub(crate) tribe_leader_reach: f32,
    pub(crate) tribe_leader_load: f32,
    pub(crate) orders_carried_out: f32,
    /// The band's own leader's factor, whether or not it is in a tribe; 0 with no leader of its own.
    pub(crate) leader_orders_carried_out: f32,
}

/// The reach fields of one own band: its own leader's reach and load when it has a leader, the
/// tribe leader's when it is in a formed tribe, and the factor its orders arrive at. `people` is
/// the band's head-count, the same measure the tribe code ranks bands by.
pub(crate) fn reach_readout(
    config: &crate::leadership_config::LeadershipConfig,
    has_own_leader: bool,
    people: u32,
    tribe_member_count: Option<usize>,
    // The band leader's own Civic help, and the settled tribe leader's.
    civic_help: f64,
    tribe_civic_help: f64,
) -> ReachReadout {
    use crate::leadership::{
        band_leader_reach, tribe_leader_reach, tribe_orders_carried_out_for_member,
    };
    let own = has_own_leader.then(|| band_leader_reach(config, f64::from(people), civic_help));
    let tribe = tribe_member_count.map(|count| tribe_leader_reach(config, count, tribe_civic_help));
    let orders_carried_out = match (&tribe, &own) {
        (Some(tribe), _) => tribe_orders_carried_out_for_member(config, tribe, has_own_leader),
        (None, Some(own)) => own.orders_carried_out(config),
        (None, None) => 0.0,
    };
    ReachReadout {
        leader_reach: own.map_or(0.0, |r| r.reach as f32),
        leader_load: own.map_or(0.0, |r| r.load as f32),
        tribe_leader_reach: tribe.map_or(0.0, |r| r.reach as f32),
        tribe_leader_load: tribe.map_or(0.0, |r| r.load as f32),
        orders_carried_out: orders_carried_out as f32,
        leader_orders_carried_out: own.map_or(0.0, |r| r.orders_carried_out(config) as f32),
    }
}

/// `BandId -> people` over every live band, the order a tribe's members are listed in.
pub(crate) type BandSizeLookup = std::collections::HashMap<BandId, u32>;

/// Every live band that has a leader of its own: points bank only while at least one of a
/// pair is in it, so a pair row states whether its partner is.
pub(crate) type BandLeaderLookup = std::collections::HashSet<BandId>;

/// The kinds whose work help the cohort row carries: Civic shows through the leader's reach, and
/// fighting is the army's own.
const HELPED_WORK: [LeaderSpecialty; 3] = [
    LeaderSpecialty::Religious,
    LeaderSpecialty::Engineer,
    LeaderSpecialty::Education,
];

/// The band's work help as the wire carries it, kinds above `0`.
fn leader_help_states(
    leadership: &crate::leadership::BandLeadership,
) -> Vec<sim_schema::LeaderHelpState> {
    HELPED_WORK
        .into_iter()
        .filter_map(|specialty| {
            let help = leadership.work_help.get(&specialty)?;
            (help.total() > 0.0).then(|| sim_schema::LeaderHelpState {
                specialty: specialty.token().to_string(),
                specialty_word: specialty.title().to_string(),
                help: help.total() as f32,
                from_band_leader: help.from_band_leader as f32,
                from_tribe_leader: help.from_tribe_leader as f32,
            })
        })
        .collect()
}

/// The banks as the wire carries them.
fn leader_bank_states(banks: &[BankReading]) -> Vec<sim_schema::LeaderBankState> {
    banks
        .iter()
        .map(|bank| sim_schema::LeaderBankState {
            specialty: bank.specialty.token().to_string(),
            specialty_word: bank.specialty.title().to_string(),
            practice: bank.practice as f32,
            threshold: bank.threshold as f32,
        })
        .collect()
}

/// The tribe `band` belongs to, or `None` in no tribe. `names` and `sizes` are the live-band
/// lookups; a nameless member reads as the same `Band <id>` label `tribe.rs` uses.
#[allow(clippy::too_many_arguments)] // the registry and every live-band lookup a member row is read from
pub(crate) fn tribe_membership(
    registry: &crate::tribe::TribeRegistry,
    band: BandId,
    names: &BandNameLookup,
    sizes: &BandSizeLookup,
    stages: Option<&crate::settlement::SettlementStages>,
    proposals: Option<&crate::tribe_proposals::TribeProposalBook>,
    config: &crate::leadership_config::LeadershipConfig,
    cities: Option<&crate::city::CityRegistry>,
    capture_turn: u64,
) -> Option<TribeMembership> {
    let tribe = registry.tribe_of(band)?;
    let mut members: Vec<BandId> = tribe.members.iter().copied().collect();
    members.sort_by_key(|member| {
        (
            std::cmp::Reverse(sizes.get(member).copied().unwrap_or(0)),
            *member,
        )
    });
    let member_bands = members.iter().map(|member| member.0).collect();
    Some(TribeMembership {
        id: tribe.id.0,
        name: tribe.name.clone(),
        proposal: proposals
            .and_then(|book| book.current(tribe.id))
            .cloned()
            .unwrap_or_default(),
        member_bands,
        member_names: members
            .into_iter()
            .map(|member| {
                names
                    .get(&member)
                    .filter(|name| !name.is_empty())
                    .cloned()
                    .unwrap_or_else(|| crate::systems::band_label(member))
            })
            .collect(),
        banks: bank_readings(
            config,
            BankPlace::Tribe {
                has_city: cities.is_some_and(|cities| cities.city_of_tribe(tribe.id).is_some()),
            },
            |specialty| (tribe.practice_of(specialty), tribe.earned_of(specialty)),
        ),
        leader_name: tribe.leader.name.clone(),
        leader_id: tribe.leader.id.0,
        leader_acting: tribe.leader.acting,
        acting_turns_left: acting_turns_left(&tribe.leader, config, capture_turn),
        practice: tribe.practice as f32,
        threshold: crate::leadership::leader_threshold(config, tribe.leaders_earned) as f32,
        leader_kind: match tribe.leader.kind {
            crate::tribe::TribeLeaderKind::ParamountChief => {
                sim_schema::TRIBE_LEADER_PARAMOUNT_CHIEF
            }
            crate::tribe::TribeLeaderKind::CouncilOfChiefs => {
                sim_schema::TRIBE_LEADER_COUNCIL_OF_CHIEFS
            }
        },
        member_count: tribe.members.len(),
        levy_ceiling: tribe.levy.wire_code(),
        scouting_range: tribe.scouting_range,
        works: tribe
            .works
            .iter()
            .enumerate()
            .map(|(index, work)| {
                let carriers = tribe.carriers.get(index).map(Vec::as_slice).unwrap_or(&[]);
                sim_schema::state::TribeWorkState {
                    x: work.tile.x,
                    y: work.tile.y,
                    branch: work.branch.as_str().to_string(),
                    target_rung: work
                        .target_rung
                        .map(|rung| rung.wire_key())
                        .unwrap_or_default(),
                    priority: match work.priority {
                        crate::components::SourcePriority::Low => {
                            sim_schema::state::SourcePriorityState::Low
                        }
                        crate::components::SourcePriority::Normal => {
                            sim_schema::state::SourcePriorityState::Normal
                        }
                        crate::components::SourcePriority::High => {
                            sim_schema::state::SourcePriorityState::High
                        }
                    },
                    bands: carriers.iter().map(|c| c.band.0 as u32).collect(),
                    workers: carriers.iter().map(|c| c.workers).sum(),
                }
            })
            .collect(),
        stage: stages.and_then(|stages| stages.of_tribe(tribe.id)),
    })
}

/// How many more turns resolve before an acting leader is made leader for good. A frame is captured
/// after the tick advanced, so the next turn's pass runs at `capture_turn`.
fn acting_turns_left(
    leader: &crate::tribe::TribeLeader,
    config: &crate::leadership_config::LeadershipConfig,
    capture_turn: u64,
) -> u32 {
    if !leader.acting {
        return 0;
    }
    let wait = config.acting_leader_turns;
    let promotes_on = leader.since_turn + u64::from(wait);
    let left = (promotes_on + 1).saturating_sub(capture_turn);
    u32::try_from(left).map_or(wait, |left| left.min(wait))
}

/// Each input times its weight, as the wire's `TribeClosenessState`.
fn tribe_contribution(
    weights: &crate::leadership_config::LeadershipConfig,
    inputs: &crate::tribe::CloseInputs,
) -> sim_schema::TribeClosenessState {
    sim_schema::TribeClosenessState {
        origin: (weights.tribe_weight_origin * inputs.origin) as f32,
        likeness: (weights.tribe_weight_likeness * inputs.likeness) as f32,
        tie: (weights.tribe_weight_tie * inputs.tie) as f32,
        belief: (weights.tribe_weight_belief * inputs.belief) as f32,
        monument: (weights.tribe_weight_monument * inputs.monument) as f32,
        acting: (weights.tribe_weight_acting * inputs.acting) as f32,
        settlement: (weights.tribe_weight_settlement * inputs.settlement) as f32,
    }
}

/// **The tribe fields of one own band's row**, or `None` when the registry has no standing for it
/// (a band no turn has scored yet). `names` is the live-band name lookup; a nameless partner reads
/// as the same `Band <id>` label `tribe.rs` uses.
pub(crate) fn tribe_progress(
    registry: &crate::tribe::TribeRegistry,
    config: &crate::leadership_config::LeadershipConfig,
    band: BandId,
    names: &BandNameLookup,
    leaders: &BandLeaderLookup,
) -> Option<TribeProgress> {
    registry.standing_of(band)?;
    let pairs = registry
        .pairs_of(band)
        .map(|(partner, score)| sim_schema::TribePairState {
            partner_band: partner.0,
            partner_name: names
                .get(&partner)
                .filter(|name| !name.is_empty())
                .cloned()
                .unwrap_or_else(|| crate::systems::band_label(partner)),
            points: registry.points(band, partner) as f32,
            contribution: tribe_contribution(config, score),
            partner_has_leader: leaders.contains(&partner),
        })
        .collect();
    Some(TribeProgress {
        threshold: config.tribe_score_threshold as f32,
        weights: tribe_contribution(
            config,
            &crate::tribe::CloseInputs {
                origin: 1.0,
                likeness: 1.0,
                tie: 1.0,
                belief: 1.0,
                monument: 1.0,
                acting: 1.0,
                settlement: 1.0,
            },
        ),
        pairs,
    })
}

/// `BandId → name` over every live band, the lookup a crossing's counterparty is named from.
pub(crate) type BandNameLookup = std::collections::HashMap<BandId, String>;

pub(crate) struct PopulationStateInputs<'a> {
    /// **The order of battle**, read only to decide the phase word a war party publishes
    /// ([`published_expedition_phase`]). `None` (a fixture) publishes the party's own phase.
    pub(crate) order_of_battle: Option<&'a crate::army::OrderOfBattle>,
    /// **The orders the band's camp musters its home Squads under** (`OrderOfBattle::camp_orders`):
    /// what the Warrior card's stance, front line and pursuit read. `None` (a party, a fixture) reads
    /// the opening levers.
    pub(crate) camp_orders: Option<crate::army::UnitOrders>,
    /// **The soldiers standing in the band's camp and the weapons they carry**
    /// (`battle::garrison`), the army the Warrior card previews. `None` reads the band's own.
    pub(crate) garrison: Option<crate::battle::garrison::Force>,
    /// **The government word of the guard that levies this band** (`""` in no tribe).
    pub(crate) levy_government: String,
    /// **The band's spoilage forecast and the storage it could hold** (`band_spoilage`).
    pub(crate) spoilage: crate::band_spoilage::BandSpoilage,
    /// **The chief's build proposal** (zero or one row, own bands only).
    pub(crate) chief_proposals: Vec<sim_schema::ChiefProposalState>,
    pub(crate) entity: Entity,
    /// The band's durable id, published so a client can address it in a command without sending
    /// back an ECS handle that the next rollback renumbers.
    pub(crate) band_id: Option<&'a BandId>,
    /// The band's **name**, published so a client never has to fabricate one by counting rows.
    /// `None` is a hand-built fixture with no name component; it publishes empty, which the client
    /// renders as its `Band #<id>` fallback. An expedition party carries its *home band's* name.
    pub(crate) band_name: Option<&'a BandName>,
    /// The band's banked practice and its leader, if it has accepted one (`crate::leadership`).
    /// `None` is a hand-built fixture with no component; it publishes as no leader and no practice.
    pub(crate) leadership: Option<&'a crate::leadership::BandLeadership>,
    /// The price of this band's next leader (`leadership::leader_threshold`).
    pub(crate) leadership_threshold: f32,
    /// The band's bank of each kind it publishes (`leadership::bank_readings`); empty with no
    /// component and on a detached row.
    pub(crate) leader_banks: Vec<BankReading>,
    /// The band's progress toward a tribe (`crate::tribe`); `None` for a foreign or detached row and
    /// for a hand-built fixture, which publish the defaults.
    pub(crate) tribe: Option<TribeProgress>,
    /// The formed tribe the band belongs to; `None` in no tribe, for a foreign or detached row and
    /// for a hand-built fixture.
    pub(crate) tribe_membership: Option<TribeMembership>,
    /// The city the band is a ward of; `None` for a band that is not a ward, a foreign or detached
    /// row and a hand-built fixture.
    pub(crate) city: Option<CityMembership>,
    /// The band's join clock toward a city; `None` with no clock.
    pub(crate) city_join: Option<CityJoinReading>,
    /// **The builds this band's tribe levy** (`tribe_levy::band_levied_builds`),
    /// so a levy road build's tools read for the tribe in the craft suggestions.
    pub(crate) levied: crate::tribe_levy::LeviedBuilds,
    /// The band's own settlement stage as `advance_settlements` resolved it (an index into the
    /// stage config); `None` before any turn has resolved it, which publishes the stage its people
    /// alone reach.
    pub(crate) settlement_stage: Option<usize>,
    /// The settlement's progress toward its next stage (empty = nothing to show); a hand-built
    /// fixture publishes the empty reading.
    pub(crate) settlement_progress: sim_schema::state::SettlementProgressState,
    /// The band's leader reach and the factor its orders arrive at (default for a foreign row, a
    /// party and a hand-built fixture).
    pub(crate) reach: ReachReadout,
    pub(crate) cohort: &'a PopulationCohort,
    pub(crate) allocation: Option<&'a LaborAllocation>,
    pub(crate) expedition: Option<&'a Expedition>,
    pub(crate) current_position: Option<UVec2>,
    pub(crate) is_traveling: bool,
    pub(crate) demographics: &'a DemographicsConfig,
    pub(crate) wellbeing: &'a crate::wellbeing_config::WellbeingConfig,
    pub(crate) supply_membership: &'a SupplyNetworkMembership,
    /// **Every live band's name, by id** — what a crossing's counterparty publishes as, resolved
    /// once per capture. A foreign counterparty is on it too: the viewer may have no row for that
    /// band, which is why the name rides the crossing at all.
    pub(crate) band_names: &'a BandNameLookup,
    pub(crate) work_range: u32,
    /// **What the band's people sees of the wild packs near this camp** (Predators Phase 4). Read
    /// for an own resident band only; the default (nothing in sight) everywhere else.
    pub(crate) pack_watch: PackWatch,
    pub(crate) expedition_levers: &'a ExpeditionLevers<'a>,
    /// The band's own pace in open-ground hexes a turn (`movement::group_pace`), which the client
    /// reads for a walk it has no published turn count for.
    pub(crate) move_pace: f32,
    pub(crate) settlement_stage_config: &'a crate::settlement_stage_config::SettlementStageConfig,
    pub(crate) travel_target: Option<UVec2>,
    /// The band's kit ledger (the minimal TOE). `None` = the ledger was never built (a hand-rolled
    /// fixture), which reads as a **start-stocked** band — the state every spawn path inserts.
    /// **Not `Default`**, which is an empty ledger owning nothing; an absent *entry inside* a ledger
    /// is what "not owned" looks like. See [`BandEquipment`].
    pub(crate) equipment: Option<&'a BandEquipment>,
    pub(crate) kit_levers: &'a BandKitLevers<'a>,
    /// The levers behind each hunt row's `hunt_useful_workers` — see [`HuntCrewLevers`].
    pub(crate) hunt_crew_levers: &'a HuntCrewLevers<'a>,
    /// **What is on this band's bench.** `None` = no component at all (a hand-rolled fixture), which
    /// reads as an idle bench — the same fallback `equipment` takes.
    pub(crate) bench: Option<&'a crate::components::BandBench>,
    /// The crafting readout's levers, bundled exactly as [`BandKitLevers`] is: the two configs, the
    /// per-recipe plan resolved once for the whole capture, and this faction's known crafts. See
    /// `snapshot::crafting` for why the recipe-only half is hoisted out of the per-band pass.
    pub(crate) craft_inputs: &'a crate::snapshot::crafting::BandCraftInputs<'a>,
    /// **What each queued source is actually being raised** — the three the `improvement` token is
    /// derived from at capture (`docs/plan_standing_upkeep.md` §2.4: the sim answers, the client does
    /// no arithmetic). A declaration answers only for a meter at **zero**, so the token a row
    /// publishes has to be resolved against the ground, not read off the entry.
    pub(crate) build_sources: &'a BuildSourceInputs<'a>,
    /// **This band's outfitting window**, resolved once for the whole capture by
    /// [`band_loadout_windows`] — `None` for a band with nothing to outfit, which is every band on
    /// every turn after the windows shut.
    pub(crate) loadout_window: Option<BandLoadoutWindowState>,
    /// **What the band's work would use of each item** against an unlimited shelf
    /// ([`crate::staffing::WorkKitHands`]) - the kit need the stores rows quote.
    pub(crate) work_kit_units: BTreeMap<String, u32>,
    /// **The band's belief-anchor reach region** — every tile it could stand on and still count as
    /// near its anchor, resolved at capture by [`crate::supply::WalkReach::region_around`], the same
    /// walk test the culture morale term reads. Empty with no anchor.
    pub(crate) belief_reach: Vec<UVec2>,
    /// **The anchor's saturating weight** (`CultureConfig::anchor_weight` of the belief standing at
    /// the band's anchor), `0` with no anchor. Resolved at capture from the live registry.
    pub(crate) belief_anchor_weight: f32,
    /// **The band's relayed region** — tiles outside the direct region from which it would be tied
    /// in through its other kin, resolved at capture by [`crate::belief_relay`] on the frame's
    /// positions. (The hop count is NOT recounted here: the frame publishes the one the turn's term
    /// was priced from, `PopulationCohort::last_belief_relay_hops`.)
    pub(crate) belief_relay_region: Vec<UVec2>,
    /// **The band's own culture layer** — its resolved values per axis, and the ancestor pull the
    /// last reconcile applied (`CultureManager::applied_band_pull`, stored there rather than
    /// recomputed: the cohort has moved on since). Both empty when absent.
    pub(crate) culture_traits: Vec<f32>,
    pub(crate) culture_ancestor_pull: Vec<f32>,
    /// **This band's strongest contact pull** (`CultureManager::applied_contact_pull`): the band it
    /// drifted toward, the axis moved most and its signed delta. `None` when it took none.
    pub(crate) culture_drift: Option<crate::culture::ContactPull>,
    /// Whether the band may break away over its culture (`CultureManager::break_away_risk`).
    pub(crate) culture_break_away_risk: bool,
    /// **This band's standing toward its people's heart** (`systems::independence`), off the
    /// checkpointed [`crate::systems::HeartLedger`]. `None` for a band no turn has judged (a fresh
    /// world, or a detached party, which is never a member), which publishes as in touch.
    pub(crate) heart: Option<&'a crate::systems::HeartReading>,
    /// **The peoples pulling this band** (#820), already sorted for the wire, off the checkpointed
    /// [`crate::systems::CulturePressureLedger`]. Empty for a detached party and for a world no
    /// turn has judged.
    pub(crate) culture_pressures: Vec<sim_schema::CulturePressureState>,
    /// **This band's orders** (#860) - see [`band_order_rows`]. Empty for a detached party and for a
    /// band with no leader.
    pub(crate) band_orders: Vec<sim_schema::BandOrderState>,
    /// **The improvements this band holds at its camp** (#708), one row per band-kind branch - see
    /// [`band_improvement_rows`]. Empty for a detached party.
    pub(crate) band_improvements: Vec<sim_schema::BandImprovementState>,
    /// **The logistics levers** the stores rows are forecast with.
    pub(crate) logistics: &'a crate::logistics_config::LogisticsConfig,
    /// **This band's open asks** the last pass could not fill (a leader band's; empty otherwise).
    pub(crate) open_asks: Vec<sim_schema::OpenAskState>,
    /// **Kit units others in reach would give this chief band** (`BenchBrief::spares`), netted off
    /// its craft suggestions like queued units. Empty for a band with no leader.
    pub(crate) spares: BTreeMap<String, u32>,
    /// **What the last pass told this band's bench** (`BenchBrief`): the neighbours' requests that it make kit for them (`make_for`) are source lines of its suggestions and the askers of its bench orders.
    pub(crate) requests: crate::logistics::BenchBrief,
    /// **What neighbours' benches are making for this band** (`logistics_pass::making_for`): `(item, maker, units)`.
    pub(crate) making_for: Vec<(String, crate::components::BandId, u32)>,
    /// **What the viewer's queued moves will do to this band** per good, `(coming, leaving)` (`logistics_pass::queued_figures`); empty for a band the viewer does not own.
    pub(crate) queued_goods: BTreeMap<String, (u32, u32)>,
    /// **What the open stores this band may fetch from hold**, per good (#1077); empty for a band the viewer does not own.
    pub(crate) in_stores: BTreeMap<String, f32>,
    /// **The open stores this band may fetch from**, nearest first (#1077): the list a `supply_move`
    /// from a store accepts. Empty for a band the viewer does not own.
    pub(crate) open_stores: Vec<sim_schema::OpenStoreRefState>,
    /// **The load this band can still bring home this turn** after its queued moves, in carry weight.
    pub(crate) fetch_room: f32,
    /// **The stores a long move from the band's tile may cache into**, with the room each has left
    /// (own bands only; empty otherwise) - what the `longMoveStores*` forecast is struck over.
    pub(crate) cache_rooms: Vec<crate::goods_cache::CacheRoom>,
    /// What the weather did to the band's spare goods this turn ([`crate::weathering::GoodsWeather`]).
    pub(crate) weather: BTreeMap<String, crate::weathering::WeatherLine>,
    /// The carry weight the weather wore out of the band's goods this turn (own bands only).
    pub(crate) goods_weathering: f32,
    /// **What this band's stores preserve** (#708) - its drying rack and its people's nearby pit -
    /// resolved once per band at capture by [`crate::spoilage::PreservationScene::held_by`], so the
    /// runway, the rot forecast and the hunt meal all read the shelf lives the turn's rot did.
    pub(crate) held_preservation: crate::spoilage::HeldPreservation,
    /// **The food this band owns in stores within reach** (#709), resolved once per band at capture
    /// by [`crate::fixed_store::reachable_stores`]; empty for a party.
    pub(crate) reachable_stores: crate::fixed_store::ReachableStores,
}

/// The two webs' registries, for resolving a declared build's **live** rung. No ladder: both
/// `patch_build_verb` and `herd_build_verb` derive the rung from the source's own meters, so the
/// config has nothing to say here.
pub(crate) struct BuildSourceInputs<'a> {
    pub(crate) forage: &'a crate::forage::ForageRegistry,
    pub(crate) herds: &'a crate::fauna::HerdRegistry,
    /// **The roads and tile improvements** a declared build's remaining pile is read off
    /// ([`crate::systems::remaining_build_materials`]): a half-laid road owes the rest of its pile.
    pub(crate) roads: &'a crate::routes::RoadRegistry,
    pub(crate) tile_improvements: &'a crate::tile_improvement::TileImprovementRegistry,
    /// **The deposit workings and their table** — what an `extract` row's crew curve
    /// ([`crate::extraction::useful_cutters`]) prices the working off.
    pub(crate) deposits: &'a crate::extraction::DepositRegistry,
    pub(crate) extraction: &'a crate::extraction_config::ExtractionConfig,
    /// **The two tables an `extract` row's carry is read off** — the bare haul rate and the
    /// material's weight ([`crate::extraction::DepositCarry`]).
    pub(crate) labor: &'a crate::labor_config::LaborConfig,
    pub(crate) materials: &'a crate::materials_config::MaterialsConfig,
    /// The ladder, for an `extract` row's crew curve ([`crate::extraction::useful_cutters`]).
    pub(crate) ladder: &'a crate::intensification::LadderConfig,
    /// **The ground under a tile**, for an `extract` row's crew curve — the capture's own tile
    /// lookup, `None` off the map.
    pub(crate) ground_of: &'a (dyn Fn(bevy::math::UVec2) -> Option<crate::components::Tile> + Sync),
    /// **A tile's gathering season** — its food module's `seasonal_weight`, what a forage row's
    /// take-kit claim is planned at ([`crate::take_claims`]).
    pub(crate) season_of: &'a (dyn Fn(bevy::math::UVec2) -> f32 + Sync),
    /// The world seed a tile's realized basket is drawn from.
    pub(crate) map_seed: u64,
    /// The flora table a patch's basket resolves against.
    pub(crate) flora: &'a crate::flora_config::FloraConfig,
    /// The grid's width and whether it wraps horizontally — what a need row's *is the herd within
    /// `band_work_range`* test measures hex distance over (hunting by need).
    pub(crate) grid: (u32, bool),
    /// **What the band's people know of the ground its parties walk**, for the work-range test;
    /// `None` on a fixture with no map, which reads the hex distance.
    pub(crate) walk_ground: Option<&'a crate::travel::Ground>,
}

impl BuildSourceInputs<'_> {
    /// Whether the band's own hands reach `source` ([`crate::work_party::in_apron`]).
    fn within_work_range(&self, band: bevy::math::UVec2, source: bevy::math::UVec2) -> bool {
        let range = self.labor.band_work_range;
        match self.walk_ground {
            Some(ground) => crate::work_party::in_apron(ground, band, source, range),
            None => {
                let (width, wrap) = self.grid;
                crate::grid_utils::hex_distance_wrapped(band, source, width, wrap) <= range
            }
        }
    }
}

/// **THE JOB TOKEN A ROW PUBLISHES** — the rung this band's declared build for `source` is actually
/// raising, or `""` when the band has no entry for it.
///
/// **Resolved, not declared.** `BuildJob::Rung` is the player's declaration and it answers only
/// while the meter it names is at zero; `patch_build_verb` / `herd_build_verb` derive the live rung
/// from the meters otherwise. An entry on ground that has moved on therefore publishes `""` — it is
/// **dead**, which is what the countdown's `-1` beside it says too.
///
/// A ring names no rung (a built pen has no meter for a verb to name), so it publishes the command's
/// own name.
/// **THE MATERIAL BILL AND THE PAYMENT FOR ONE WORK ROW'S SOURCE** — the two terms of the good-side
/// shortfall (`docs/plan_standing_upkeep.md` §2.7), read off the source rather than off the row.
///
/// It is the **stamped** demand on both webs (through each web's `*_material_keeping_basis`), so the
/// published pair satisfies the same `demand − supplied == shortfall` identity the work trio does.
/// A band-wide role names no source and answers `(empty, empty)`, which is *"this row eats no
/// material"* rather than *"zero of something"*.
///
/// **⛔ It reads the STAMP, never a live re-derivation**, exactly as `upkeepDemand` beside it does:
/// the material demand interpolates on a position that moved later in the turn, so a live reading
/// would publish a bill nobody was handed.
fn row_material_keeping(
    target: &LaborTarget,
    sources: &BuildSourceInputs<'_>,
) -> (
    Vec<sim_runtime::MaterialPayoff>,
    Vec<sim_runtime::MaterialPayoff>,
) {
    match target {
        LaborTarget::Forage { tile, .. } => sources
            .forage
            .patch(*tile)
            .map(|patch| {
                (
                    material_payoffs(&patch.upkeep_materials_demanded),
                    material_payoffs(&patch.upkeep_materials_supplied),
                )
            })
            .unwrap_or_default(),
        LaborTarget::Hunt { fauna_id, .. } => sources
            .herds
            .find(fauna_id)
            .map(|herd| {
                (
                    material_payoffs(&herd.upkeep_materials_demanded),
                    material_payoffs(&herd.upkeep_materials_supplied),
                )
            })
            .unwrap_or_default(),
        _ => (Vec::new(), Vec::new()),
    }
}

fn resolved_build_job(
    target: &LaborTarget,
    allocation: &LaborAllocation,
    sources: &BuildSourceInputs<'_>,
) -> String {
    let Some(source) = crate::components::BuildSource::of(target) else {
        return String::new();
    };
    let Some(entry) = allocation.build_declaration(&source) else {
        return String::new();
    };
    match (&entry.declared, &source) {
        (crate::components::BuildJob::ExtendPen, _) => {
            crate::systems::labor::EXTEND_PEN_ACTION.to_string()
        }
        // A commitment is its own job token too, for the ring's reason: the herd's rung is already
        // built, so no meter-derived verb can name it.
        (crate::components::BuildJob::SetHerdOutput(_), _) => {
            crate::systems::labor::SET_HERD_OUTPUT_ACTION.to_string()
        }
        (crate::components::BuildJob::Climb(rung), crate::components::BuildSource::Patch(tile)) => {
            sources
                .forage
                .patch(*tile)
                .and_then(|patch| {
                    crate::forage::patch_build_verb(patch, sources.ladder, Some(*rung))
                })
                .map(|improvement| improvement.as_str().to_string())
                .unwrap_or_default()
        }
        (crate::components::BuildJob::Climb(rung), crate::components::BuildSource::Herd(id)) => {
            sources
                .herds
                .find(id)
                .and_then(|herd| crate::fauna::herd_build_verb(herd, sources.ladder, Some(*rung)))
                .map(|improvement| improvement.as_str().to_string())
                .unwrap_or_default()
        }
        // ⛔ **A ROAD'S VERB IS THE ENTRY'S OWN, with no meter-derived twin behind it.** The two food
        // webs re-derive theirs (`patch_build_verb` / `herd_build_verb`) because a meter already
        // carrying work declares for itself and a stale entry must not override it. A road has no
        // second declaration to reconcile: `grade` / `pave` are the only things that ever raise one,
        // and the entry's own `declared` is that statement.
        (
            crate::components::BuildJob::Climb(rung),
            crate::components::BuildSource::Road(_)
            | crate::components::BuildSource::Tile { .. }
            | crate::components::BuildSource::Band { .. },
        ) => sources
            .ladder
            .rung_by_id(*rung)
            .and_then(|record| record.verb.clone())
            .unwrap_or_default(),
        // **A deposit answers as a road does, and for the road's exact reason.** `fell`, `coppice`
        // and `quarry` are the only things that ever raise a working, so the entry's own `declared`
        // is the whole statement — there is no second, meter-derived declaration on a deposit for a
        // stale entry to override.
        (
            crate::components::BuildJob::Climb(rung),
            crate::components::BuildSource::Deposit { .. },
        ) => sources
            .ladder
            .rung_by_id(*rung)
            .and_then(|record| record.verb.clone())
            .unwrap_or_default(),
    }
}

/// **EMPTY REGISTRIES, for a fixture that asserts on a band's derived readouts** — the two webs'
/// `BuildSourceInputs` when no source is seeded.
///
/// A declared build on a source neither registry carries resolves to `""`, which is the honest answer:
/// the sim cannot say what is being raised on ground it does not have. Fixtures that assert on the
/// **job token** seed real registries instead.
/// A fixture with no map: every tile is off it.
#[cfg(test)]
fn no_ground(_: bevy::math::UVec2) -> Option<crate::components::Tile> {
    None
}

/// No food module, so no gathering season — the fixture twin of [`no_ground`].
#[cfg(test)]
fn no_season(_: bevy::math::UVec2) -> f32 {
    crate::forage::NO_FORAGE_SEASON
}

#[cfg(test)]
pub(crate) fn empty_build_sources() -> &'static BuildSourceInputs<'static> {
    use std::sync::OnceLock;
    static FORAGE: OnceLock<crate::forage::ForageRegistry> = OnceLock::new();
    static HERDS: OnceLock<crate::fauna::HerdRegistry> = OnceLock::new();
    static ROADS: OnceLock<crate::routes::RoadRegistry> = OnceLock::new();
    static TILE_IMPROVEMENTS: OnceLock<crate::tile_improvement::TileImprovementRegistry> =
        OnceLock::new();
    static DEPOSITS: OnceLock<crate::extraction::DepositRegistry> = OnceLock::new();
    static EXTRACTION: OnceLock<std::sync::Arc<crate::extraction_config::ExtractionConfig>> =
        OnceLock::new();
    static LADDER: OnceLock<std::sync::Arc<crate::intensification::LadderConfig>> = OnceLock::new();
    static LABOR: OnceLock<std::sync::Arc<crate::labor_config::LaborConfig>> = OnceLock::new();
    static MATERIALS: OnceLock<std::sync::Arc<crate::materials_config::MaterialsConfig>> =
        OnceLock::new();
    static FLORA: OnceLock<std::sync::Arc<crate::flora_config::FloraConfig>> = OnceLock::new();
    static INPUTS: OnceLock<BuildSourceInputs<'static>> = OnceLock::new();
    INPUTS.get_or_init(|| BuildSourceInputs {
        forage: FORAGE.get_or_init(Default::default),
        herds: HERDS.get_or_init(Default::default),
        roads: ROADS.get_or_init(Default::default),
        tile_improvements: TILE_IMPROVEMENTS.get_or_init(Default::default),
        deposits: DEPOSITS.get_or_init(Default::default),
        extraction: EXTRACTION.get_or_init(crate::extraction_config::ExtractionConfig::builtin),
        labor: LABOR.get_or_init(crate::labor_config::LaborConfig::builtin),
        materials: MATERIALS.get_or_init(crate::materials_config::MaterialsConfig::builtin),
        ladder: LADDER.get_or_init(crate::intensification::LadderConfig::builtin),
        ground_of: &no_ground,
        season_of: &no_season,
        map_seed: crate::HARNESS_MAP_SEED,
        flora: FLORA.get_or_init(crate::flora_config::FloraConfig::builtin),
        grid: (EMPTY_GRID_WIDTH, false),
        walk_ground: None,
    })
}

/// The width of the grid a fixture's [`empty_build_sources`] is measured over: no fixture that uses
/// it places a band and a need row's herd apart.
#[cfg(test)]
const EMPTY_GRID_WIDTH: u32 = 1;

/// **THE SHIPPED ROSTER AND DIALS, for a fixture that asserts on a band's derived readouts** — the
/// [`HuntCrewLevers`] every capture path resolves out of the loaded configs. Built once, exactly as
/// [`empty_build_sources`] is.
#[cfg(test)]
pub(crate) fn builtin_hunt_crew_levers() -> &'static HuntCrewLevers<'static> {
    use std::sync::OnceLock;
    static FAUNA: OnceLock<std::sync::Arc<FaunaConfig>> = OnceLock::new();
    static COMBAT: OnceLock<std::sync::Arc<crate::combat_config::CombatConfig>> = OnceLock::new();
    static LEVERS: OnceLock<HuntCrewLevers<'static>> = OnceLock::new();
    static LADDER: OnceLock<std::sync::Arc<crate::intensification::LadderConfig>> = OnceLock::new();
    LEVERS.get_or_init(|| HuntCrewLevers {
        ladder: LADDER.get_or_init(crate::intensification::LadderConfig::builtin),
        fauna: FAUNA.get_or_init(FaunaConfig::builtin),
        combat: COMBAT.get_or_init(crate::combat_config::CombatConfig::builtin),
        carry: crate::carry::builtin_carry(),
        drives_known: false,
    })
}

/// The settlement stage a band of `size` people resolves to, as the view the client draws its
/// marker from. ONE resolution shared by the owner's row and the redacted foreign row, so the two
/// can never disagree about what stage a band is.
pub(crate) fn settlement_stage_view(
    stage_index: Option<usize>,
    config: &crate::settlement_stage_config::SettlementStageConfig,
) -> SettlementStageViewState {
    stage_index
        .and_then(|index| config.stages.get(index))
        .map(|stage| SettlementStageViewState {
            id: stage.id.clone(),
            label: stage.label.clone(),
            icon: stage.icon.clone(),
        })
        .unwrap_or_default()
}

/// **The settlement's progress toward its next stage, as published**: the next stage's view, then the
/// figures [`crate::settlement::advance_settlements`] read the stage resolution from, with the store
/// rungs named through the ladder. `None` is the empty reading (nothing to show).
pub(crate) fn settlement_progress_view(
    progress: Option<&crate::settlement::StageProgress>,
    config: &crate::settlement_stage_config::SettlementStageConfig,
    ladder: &crate::intensification::LadderConfig,
) -> sim_schema::state::SettlementProgressState {
    let Some(progress) = progress else {
        return Default::default();
    };
    let stage = settlement_stage_view(Some(progress.stage as usize), config);
    let label_of = |rung: Option<crate::ladder_ids::RungId>| {
        rung.and_then(|rung| ladder.rung_by_id(rung))
            .map(|def| def.label.clone())
            .unwrap_or_default()
    };
    sim_schema::state::SettlementProgressState {
        stage_id: stage.id,
        stage_label: stage.label,
        stage_icon: stage.icon,
        people: progress.people,
        people_need: progress.people_need,
        people_linked: progress.people_linked,
        store_need_rung: progress
            .store_need
            .map(|rung| rung.wire_key())
            .unwrap_or_default(),
        store_need_label: label_of(progress.store_need),
        store_have_label: label_of(progress.store_have),
        store_met: progress.store_met,
        store_build_fraction: progress.store_build_fraction,
        food: progress.food,
        food_need: progress.food_need,
        belief: progress.belief,
        belief_need: progress.belief_need,
    }
}

/// ⛔ **A FOREIGN BAND'S ROW, REDACTED TO WHAT AN OBSERVER CAN ACTUALLY SEE.**
///
/// Standing on a ridge watching a stranger's camp tells you **where they are, roughly how many
/// there are, and what they call themselves**. It does not tell you their morale, their larder,
/// their runway, what they know, who is assigned to what, what gear they carry, what is on their
/// bench, what they are building, what stockpile they can reach, or that one of their bands is
/// about to change sides. Every one of those rode the wire for every band before this
/// (`factions.md` → "What a foreign band publishes").
///
/// # The allow-list is the WHOLE construction, not a set of deletions
///
/// Seven fields are named and **everything else comes from `Default`**. That is the load-bearing
/// choice: a field appended to `PopulationCohortState` later is redacted *by construction* rather
/// than by whoever added it remembering to come here. A redaction written as "build the full row,
/// then blank the sensitive parts" fails open on exactly the field nobody thought about, which is
/// the field worth having.
///
/// | Published | Why it is not a leak |
/// |---|---|
/// | `entity` | the **delta's row key** (`diff_new` keys populations by it), not a fact about the band. Omitting it would collide every redacted row onto key `0` and make the append-only delta unable to tell them apart |
/// | `band_id` | the durable handle the client already colours and addresses markers by |
/// | `faction` | whose people they are — the thing you learn *first* by looking at them |
/// | `name` | who they say they are |
/// | `current_x` / `current_y` | where they are standing, which is the only reason this row exists at all |
/// | `settlement_stage` | the marker the client draws. ⛔ **Safe ONLY because the stage is a pure function of `size`** (`SettlementStageInputs` carries nothing else), and `size` is already published in the row above, so it discloses nothing new. It is resolved from `cohort.size` through the same helper the owner's row uses, never copied from a full row. **If the stage ever gains a criterion beyond size (improvements, …) it MUST leave this allow-list** |
/// | `size` | a camp's rough scale is legible from outside, and the client sizes its marker with it. Taken from `cohort.size`, which is exactly the `size` the owner's own row publishes (`whole_age_brackets` sums its triple back to it), so an observer and the owner never disagree about how many people are there |
///
/// **The published triple is left at zero, and that is not a broken invariant.** `population_state`
/// guarantees `size == children_count + working_age + elders_count` for a band you own; a redacted
/// row deliberately publishes the *scale* without the *structure*, which is what looking at a camp
/// from a distance gives you. Anything aggregating the triple (`snapshot_demographics`) therefore
/// reports nothing for a foreign faction, which is the correct answer rather than a gap.
pub(crate) fn redacted_population_state(
    entity: Entity,
    band_id: Option<&BandId>,
    band_name: Option<&BandName>,
    cohort: &PopulationCohort,
    current_position: Option<UVec2>,
    settlement_stage_config: &crate::settlement_stage_config::SettlementStageConfig,
) -> PopulationCohortState {
    PopulationCohortState {
        entity: entity.to_bits(),
        band_id: band_id.map(|id| id.0).unwrap_or_default(),
        name: band_name.map(|name| name.0.clone()).unwrap_or_default(),
        faction: cohort.faction.0,
        current_x: current_position.map(|p| p.x).unwrap_or(0),
        current_y: current_position.map(|p| p.y).unwrap_or(0),
        size: cohort.size,
        // Allow-listed ONLY while the stage is a pure function of `size` (see the table above).
        // What an observer can read from outside: the stage the people alone reach.
        settlement_stage: settlement_stage_view(
            settlement_stage_config.people_only_index(cohort.size),
            settlement_stage_config,
        ),
        ..PopulationCohortState::default()
    }
}

/// **A BAND'S ORDER ROWS** (#860): one per order the allocation holds, chief-owned or the player's.
/// Draw, target, priority and owner come from the allocation; `on_hand` is the band's store total of
/// the kind, read through `on_hand`.
pub(crate) fn band_order_rows(
    allocation: &LaborAllocation,
    on_hand: &dyn Fn(&str) -> f32,
    readings: &crate::food_orders::OrderReadings,
) -> Vec<sim_schema::BandOrderState> {
    allocation
        .orders
        .iter()
        .map(|(kind, order)| {
            let site = allocation.last_keep_site.get(kind).copied();
            // The five figures the leadership morale term judges the order on, read in one place.
            let figures = readings.figures(kind, order, allocation, on_hand);
            let (hold_heads, hold_wanted, refill_heads, listed_refill_wanted) =
                allocation.order_crew(kind);
            // The sources the chief left off for want of hands still count toward the crew the order
            // asks for.
            let refill_wanted = listed_refill_wanted
                + allocation
                    .keep_unlisted_heads
                    .get(kind)
                    .copied()
                    .unwrap_or(0);
            sim_schema::BandOrderState {
                hold_heads,
                hold_wanted,
                refill_heads,
                refill_wanted,
                take: figures.take,
                // Food and fodder read in TURNS (`target`, `on_hand`) over a per-turn draw in units;
                // a material reads in units throughout.
                draw: figures.draw,
                has_consumers: figures.has_consumers,
                target: order.target,
                priority: match order.priority {
                    SourcePriority::High => sim_schema::state::SourcePriorityState::High,
                    SourcePriority::Normal => sim_schema::state::SourcePriorityState::Normal,
                    SourcePriority::Low => sim_schema::state::SourcePriorityState::Low,
                },
                chief_owned: order.owner == crate::components::OrderOwner::Chief,
                on_hand: figures.on_hand,
                has_site: site.is_some(),
                site_x: site.map_or(0, |tile| tile.x),
                site_y: site.map_or(0, |tile| tile.y),
                sustainable: allocation
                    .keep_sustainable
                    .get(kind)
                    .copied()
                    .unwrap_or(0.0),
                kind: kind.clone(),
                limit: String::new(),
                limit_item: String::new(),
                land_gives: 0.0,
                limit_count: 0,
            }
        })
        .collect()
}

/// What holds an order up: nothing (`""`).
pub const LIMIT_NONE: &str = "";
/// Even every hand would not cover the order: the hands it wants exceed the band's staffable pool,
/// or all its candidate sites together give less a turn than it wants.
pub const LIMIT_LAND: &str = "land";
/// Hands are short, the band has idle hands to fill them, and the order's rows lack a kit item.
pub const LIMIT_KIT: &str = "kit";
/// Hands are short and nothing else is in the way.
pub const LIMIT_HANDS: &str = "hands";

/// **STATE WHAT HOLDS EACH ORDER UP** (`BandOrderState::limit`), read off the staffing's own numbers
/// once the band's rows are published.
/// The decision, in order:
///
/// 1. **land**: the hands wanted exceed the staffable pool (`order_pool`), or the sum of every
///    candidate site's per-turn cap (`keep_reach.gives`) is below the order's want. The wanted heads
///    are then capped at the pool and `land_gives` carries what the sites could give;
/// 2. hands short (hold short plus refill short) with the band's idle hands (`idleWorkers`) at least
///    that many and a listed row's `kitToe` short of an item: `kit` - `limit_item` names it and
///    `limit_count` is the units the order's listed rows lack of it, rounded up - else `hands`;
/// 3. otherwise `""`.
pub(crate) fn apply_order_limits(
    orders: &mut [sim_schema::BandOrderState],
    allocation: &LaborAllocation,
    rows: &[sim_schema::LaborAssignmentState],
    idle_workers: u32,
) {
    for order in orders.iter_mut() {
        let listed = || {
            rows.iter()
                .enumerate()
                .filter(|(_, row)| row.order_kind == order.kind)
        };
        let short_item = || {
            listed()
                .flat_map(|(_, row)| row.kit_toe.iter())
                .find(|line| line.required > line.filled)
                .map(|line| line.item_id.clone())
        };
        let lacking = |item: &str| -> u32 {
            let units: f32 = listed()
                .flat_map(|(_, row)| row.kit_toe.iter())
                .filter(|line| line.item_id == item)
                .map(|line| (line.required - line.filled).max(0.0))
                .sum();
            units.ceil() as u32
        };
        let sites_short = allocation.keep_reach.get(&order.kind).is_some_and(|reach| {
            reach.want > 0.0 && reach.gives.is_some_and(|gives| gives < reach.want)
        });
        let beyond_the_pool = order.refill_wanted > allocation.order_pool;
        if sites_short || beyond_the_pool {
            order.limit = LIMIT_LAND.to_string();
            order.refill_wanted = order.refill_wanted.min(allocation.order_pool);
            order.land_gives = allocation
                .keep_reach
                .get(&order.kind)
                .and_then(|reach| reach.gives)
                .unwrap_or(0.0);
            continue;
        }
        let short = order.hold_wanted.saturating_sub(order.hold_heads)
            + order.refill_wanted.saturating_sub(order.refill_heads);
        if short == 0 {
            order.limit = LIMIT_NONE.to_string();
            continue;
        }
        match short_item() {
            Some(item) if idle_workers >= short => {
                order.limit_count = lacking(&item);
                order.limit = LIMIT_KIT.to_string();
                order.limit_item = item;
            }
            _ => order.limit = LIMIT_HANDS.to_string(),
        }
    }
}

/// **The phase word a party publishes as `expedition_phase`.** A war party (`Attack`) is parked at
/// `AwaitingOrders` as a movement lock while it assembles, stands at a gate, waits to fight or
/// fights; the client reads `"awaiting"` as "needs a command", so only the one real decision
/// (`MarchPhase::AwaitingVictory`) publishes it and the rest publish `Outbound`'s word. A unit
/// missing from the order of battle, and every other mission or phase, publishes the party's own.
pub(crate) fn published_expedition_phase(
    exp: &Expedition,
    order_of_battle: Option<&crate::army::OrderOfBattle>,
) -> &'static str {
    let ExpeditionMission::Attack { unit, .. } = &exp.mission else {
        return exp.phase.as_str();
    };
    if exp.phase != crate::ExpeditionPhase::AwaitingOrders {
        return exp.phase.as_str();
    }
    let Some(march) = order_of_battle
        .and_then(|oob| oob.get(*unit))
        .and_then(|u| u.march.as_ref())
    else {
        return exp.phase.as_str();
    };
    if matches!(march.phase, crate::army::MarchPhase::AwaitingVictory { .. }) {
        exp.phase.as_str()
    } else {
        crate::ExpeditionPhase::Outbound.as_str()
    }
}

pub(crate) fn population_state(inputs: PopulationStateInputs<'_>) -> PopulationCohortState {
    let PopulationStateInputs {
        order_of_battle,
        camp_orders,
        garrison,
        levy_government,
        spoilage,
        chief_proposals,
        belief_reach,
        belief_anchor_weight,
        belief_relay_region,
        held_preservation,
        reachable_stores,
        culture_traits,
        culture_ancestor_pull,
        culture_drift,
        culture_break_away_risk,
        entity,
        band_id,
        band_name,
        leadership,
        leadership_threshold,
        leader_banks,
        tribe,
        tribe_membership,
        city,
        city_join,
        levied,
        settlement_stage,
        settlement_progress,
        reach,
        cohort,
        allocation,
        expedition,
        current_position,
        is_traveling,
        demographics,
        wellbeing,
        supply_membership,
        band_names,
        work_range,
        pack_watch,
        expedition_levers,
        move_pace,
        settlement_stage_config,
        travel_target,
        equipment,
        kit_levers,
        hunt_crew_levers,
        bench,
        craft_inputs,
        build_sources,
        loadout_window,
        work_kit_units,
        heart,
        culture_pressures,
        mut band_orders,
        band_improvements,
        logistics,
        open_asks,
        spares,
        requests,
        making_for,
        queued_goods,
        in_stores,
        open_stores,
        fetch_room,
        cache_rooms,
        weather,
        goods_weathering,
    } = inputs;
    let homeward: &[crate::work_party::HomewardWalk] =
        allocation.map_or(&[], |allocation| allocation.homeward.as_slice());
    // **The band's whole set of walks home** — the total; each row below carries its own share
    // through the same summation.
    let homeward_totals = crate::work_party::HomewardTotals::of(homeward);
    // The hands a band's own carry is struck on — its actual working-age value, unfloored, the
    // same count the long move itself prices on.
    let carry_workers = crate::carry::band_carry_workers(cohort);
    let long_move = if expedition.is_none() {
        crate::carry::plan_long_move_shed(
            &cohort.stores,
            equipment,
            carry_workers,
            expedition_levers.carry,
            expedition_levers.materials,
        )
    } else {
        crate::carry::LongMoveShed::default()
    };
    // **What the stores in reach of the band's tile would take of that shed** - the same pure plan
    // the departure applies (`goods_cache::plan_cache`), so the forecast is the outcome.
    let long_move_cache = crate::goods_cache::plan_cache(
        &long_move,
        &cohort.stores,
        &cache_rooms,
        expedition_levers.carry,
        expedition_levers.materials,
        &logistics.weathering,
    );
    // **The minimal TOE, resolved for the wire.** An absent component means the ledger was never
    // built, which reads as **start-stocked** — the same fallback `advance_labor_allocation`,
    // `advance_expeditions` and the party-wear site in `capture.rs` take, and it has to be, or this
    // band would be published owning nothing while the labor pass pays it an equipped rate.
    // `Default` is the *empty* ledger and would say exactly that. Durability and performance stay
    // ORTHOGONAL: the tiers below are read off each kit's equipped/dry *predicate*, never scaled by
    // the remaining condition. **Three kits, three independent readouts** (§4.8): the sled's tier
    // says nothing about the basket's, so they are published as separate fields rather than one
    // "carry" number the client would have to guess the job of.
    let kit = equipment
        .cloned()
        .unwrap_or_else(|| BandEquipment::start_stocked(kit_levers.config));
    // **WHICH kit these tiers are quoted for.** A detached party has one, decided at launch, so its
    // row states the tier it will actually fight and haul at. A **resident band** has one per
    // assignment, and this row is per *cohort* — so it is quoted at the job's **default** kit, the
    // same reading the per-herd estimate tables take. The per-assignment truth rides
    // `LaborAssignmentState::kit_id` and that row's own yields.
    //
    // **The choices diverge for a band and coincide for a party**, which is why only the hunt one is
    // published (see `kit_id` below): a party carries one kit across every job, a band does not.
    //
    // **One choice per JOB, not one per tier.** A resident band's tier is quoted at the default of
    // the job that tier belongs to — the pen is a Hunt row, so it shares `hunt_choice`; the vantage
    // and the warrior's `attack` get the Scout and Warrior defaults, which exist only because the
    // expanded roster gave those two roles a kit axis.
    let job_choice = |job| {
        expedition
            .map(|exp| exp.kit.clone())
            .unwrap_or_else(|| kit_levers.config.default_kit(job))
    };
    let hunt_choice = job_choice(crate::equipment_config::KitJob::Hunt);
    let forage_choice = job_choice(crate::equipment_config::KitJob::Forage);
    let scout_choice = job_choice(crate::equipment_config::KitJob::Scout);
    // **One row per ITEM the config carries, not three named floats.** The list is driven by the
    // *config* rather than by the band's sparse ledger, so an item the band has never held still has
    // a row — it reads `count 0` rather than going missing.
    //
    // **`count` is what stops a client inferring ownership from a condition of zero.** Since the
    // count slice an absent entry is NOT OWNED, so `remaining` is `0` for an item the band has none
    // of — the same `0` a reader used to take for *"dry"*. Which of the two it is now rides beside
    // it, and *worn out* versus *never made* rides on `equipment_batches`.
    // **HOW EACH JOB'S GEAR DIVIDES ITS PEOPLE** (`equipment.md` → "the partly-equipped party"),
    // through the same `coverage` seam the take runs through rather than a second path to the same
    // answer. One per job, because the head count and the quoted kit are both per job.
    //
    // **An in-flight PARTY is all on one kit**, so every job's coverage is over the party's whole
    // head count: its `LaborAllocation` is empty (it works no sources), and reading a `0` off that
    // would publish an outfitted raid as holding nothing.
    let job_workers = |job| match expedition {
        Some(_) => cohort.work_pool(),
        None => allocation.map_or(0, |alloc| alloc.workers_on_job(job)),
    };
    let coverage_for = |job, choice: &crate::equipment_config::KitChoice| {
        kit_levers
            .config
            .coverage(choice, job_workers(job) as f32, &kit)
    };
    let hunt_coverage = coverage_for(crate::equipment_config::KitJob::Hunt, &hunt_choice);
    // **THE KIT EACH WORK ROW IS PRICED AT, AND HOW FAR THAT KIT REACHES — ONE EXPRESSION FOR EVERY
    // ROW**, in `assignments` order. The two halves are resolved together because the defect this
    // shape exists to prevent is them answering about *different* kits: the builders' row was
    // kitted from the declared builds here and then cut a share of a budget that had resolved that same
    // row as `default_kits.builders` (`none`), so the row put **no demand** on the very item it was
    // then issued a share of — a band owning six hoes published twelve workers holding them.
    //
    // ⛔ **A STANDING POOL PUBLISHES THE EMPTY KIT, AND ITS TOOLS RIDE `poolToe`**
    // (`docs/plan_pool_toe.md` §4). `agriculture`, `husbandry`, `roadwork`, `quarrywork` and
    // `builders` each work many sites out of one stock, and the tools follow from each **site's**
    // rung — a Roadwork pool keeping a dirt road and a paved road wants two of them at once, which
    // is one more than a `kitId` can carry. The empty kit is what makes the rest of this expression
    // state that honestly rather than by a special case: it carries no item, so
    // `workers_holding_whole_kit` folds over nothing and answers `workers` — the *nothing to be
    // short of* reading §4 asks for — the row contributes to no item's `kitItemConditions` pair, and
    // `kit_id` publishes `""`. The pool's real gear is the cohort's `pool_toe` below.
    //
    // It is also what the budget already believes: `kitted_rows` filters the five pool rows out
    // ([`crate::components::LaborTarget::is_standing_pool`]), so a pool asking this budget for a
    // share is asking about a denominator it is not in.
    //
    // Resolved here rather than per readout because both of this section's gear readouts fold out of
    // it: the per-row `kitWorkersHolding` below and the per-item pair on `kitItemConditions`. One
    // resolution, so the wire and the take cannot disagree about what the band owns.
    // **EVERY ROW'S PLANNED SPLIT** — its keep hands and the take hands that claim its kit, struck
    // through the one function the turn, the seed and the query strike them with
    // ([`crate::take_claims::row_claims`]), off the sources as the next turn will find them.
    let claim_sources = crate::take_claims::ClaimSources {
        forage: build_sources.forage,
        herds: build_sources.herds,
        deposits: build_sources.deposits,
        ground_of: build_sources.ground_of,
        season_of: build_sources.season_of,
        map_seed: build_sources.map_seed,
        labor: build_sources.labor,
        flora: build_sources.flora,
        fauna: hunt_crew_levers.fauna,
        equipment: kit_levers.config,
        extraction: build_sources.extraction,
        ladder: build_sources.ladder,
        materials: build_sources.materials,
        combat: hunt_crew_levers.combat,
        carry: kit_levers.carry,
        person: kit_levers.person_intrinsic,
        drives_known: hunt_crew_levers.drives_known,
        start: crate::fauna::ProjectionStart::BeforeRegrowth,
    };
    // **The asks follow the band's idle hands** (the published `idleWorkers`): an unstaffed chief row
    // asks for a head's kit only while the staffing left a hand unused for it.
    let idle_hands =
        crate::components::BandWorkforce::resolve(Some(cohort), allocation, bench).idle();
    let row_claims = allocation.map(|alloc| {
        crate::take_claims::row_claims_with_idle(&claim_sources, alloc, &kit, idle_hands)
    });
    let no_claims = crate::take_claims::RowClaims::default();
    let claims = row_claims.as_ref().unwrap_or(&no_claims);
    let row_gear: Vec<(
        crate::equipment_config::KitChoice,
        crate::equipment_config::KitCoverage,
        Vec<sim_schema::KitToeLineState>,
    )> = allocation
        .map(|alloc| {
            // The band-wide per-item unit budget `advance_labor_allocation` arms the source crews
            // from ([`crate::components::LaborAllocation::item_budget`]), settled on the claims —
            // struck by the one function auto-craft's suggestions read too.
            crate::craft_suggestions::take_row_gear(kit_levers.config, alloc, claims, &kit)
                .into_iter()
                .map(|gear| {
                    let toe = kit_toe_states(&gear.toe);
                    (gear.kit, gear.coverage, toe)
                })
                .collect()
        })
        .unwrap_or_default();
    // **THE ROWS AN ITEM IS QUOTED OVER.** A resident band's are its assignments; a detached party
    // is **one kit over its whole head count**, because it works no sources and its allocation is
    // empty — reading a `0` off that would publish an outfitted raid as holding nothing.
    let quoted_rows: Vec<(
        &crate::equipment_config::KitChoice,
        &crate::equipment_config::KitCoverage,
    )> = match expedition {
        Some(_) => vec![(&hunt_choice, &hunt_coverage)],
        None => row_gear.iter().map(|(k, c, _)| (k, c)).collect(),
    };
    /// Neither half of the pair has found a row yet — the fold's start, and the published answer for
    /// an item no row carries.
    const NO_ROW_CARRIES_IT: f32 = 0.0;
    let kit_item_conditions = kit_levers
        .config
        .items()
        .map(|(id, _)| {
            // **EVERY ROW WHOSE KIT CARRIES THE ITEM, summed — not a job's default kit.** Quoting
            // against `default_kits.<job>` lied in both directions on a band running anything else:
            // two staffed `trapping` rows published a `spears` shortfall over the whole hunt job's
            // head count — gear no row was using — while `traps`, the thing the band was short of,
            // read the *"nobody is staffed"* `0 of 0`.
            //
            // **Both halves come out of one fold**, so the pair is one sentence —
            // *"`workers_holding` of `workers_on_quoted_job`"* — and cannot describe two different
            // sets of rows.
            let (workers_holding, workers_on_quoted_job) = quoted_rows
                .iter()
                .filter(|(row_kit, _)| row_kit.uses().any(|used| used == id))
                .fold(
                    (NO_ROW_CARRIES_IT, NO_ROW_CARRIES_IT),
                    |(held, staffed), (_, coverage)| {
                        (
                            held + coverage.workers_holding(id),
                            staffed + coverage.workers(),
                        )
                    },
                );
            sim_schema::state::KitItemConditionState {
                item_id: id.to_string(),
                remaining: kit.remaining(id, kit_levers.config),
                count: kit.count_of(id),
                // An item **no row** carries — a bench tool, a basket on a band with nobody
                // gathering, `spears` on a band with no big-game row — reads `0` on both, and
                // `count` beside it is what tells that from "the band owns none".
                workers_holding,
                // **The denominator, off the same rows.** `0` here means *nobody is staffed on a row
                // carrying it* — a different sentence from staffed rows holding none of the item,
                // and a client must not divide by it.
                workers_on_quoted_job,
            }
        })
        .collect();
    // **The party's runs, published as the sim resolved them.** Best-equipped first, workers summing
    // to the hunt head count. **Never empty**: a band with nobody on the hunt job still publishes one
    // row, at `workers 0` and the tier one hunter *would* be at — which is exactly what
    // `hunter_attack` below states for that band, so the two cannot disagree.
    let hunt_crews: Vec<_> = if hunt_coverage.crews().is_empty() {
        vec![sim_schema::state::BandKitCrewState {
            workers: 0.0,
            hunter_attack: kit_levers
                .config
                .hunter_profile_unbounded(kit_levers.person_intrinsic, &hunt_choice, &kit)
                .attack,
            item_ids: hunt_choice
                .uses()
                .filter(|item| hunt_choice.item_live(item, &kit, kit_levers.config))
                .map(str::to_string)
                .collect(),
        }]
    } else {
        hunt_coverage
            .crews()
            .iter()
            .map(|crew| sim_schema::state::BandKitCrewState {
                workers: crew.workers,
                hunter_attack: kit_levers
                    .config
                    .hunter_profile_unbounded(kit_levers.person_intrinsic, &crew.kit, &kit)
                    .attack,
                item_ids: crew.kit.uses().map(str::to_string).collect(),
            })
            .collect()
    };
    // **READ OFF THE BEST-EQUIPPED CREW, so the schema's promise is true by construction.** The
    // field's meaning is unchanged — it always was the tier the band's best-armed hunters fight at —
    // but deriving it from the crews is what stops the two rows drifting the day either resolution
    // moves. `hunt_crews` is never empty, so the index is safe.
    let hunter_attack = hunt_crews[0].hunter_attack;
    let hunt_carry_per_worker_biomass =
        kit_levers
            .config
            .hunt_per_worker_biomass_capacity(kit_levers.carry, &hunt_choice, &kit);
    let forage_carry_per_worker_biomass = kit_levers.config.forage_per_worker_biomass_capacity(
        kit_levers.baseline_gather_rate,
        &forage_choice,
        &kit,
    );
    let scout_vantage_range = kit_levers.config.scout_vantage_range(
        kit_levers.equipped_vantage_range,
        &scout_choice,
        &kit,
    );
    // **What the army strikes with**: the best attack any weapon on the camp's shelf gives a warrior
    // (`wield` block, per tier), the bare hand's `person` attack when it holds none. The Warrior row
    // has no kit; the muster arms the army from the shelf.
    let warrior_attack = garrison
        .as_ref()
        .map(|force| force.weapons.clone())
        .or_else(|| {
            allocation.map(|alloc| crate::battle::camp_weapons(kit_levers.config, &kit, alloc))
        })
        .unwrap_or_default()
        .iter()
        .filter_map(|weapon| weapon.warrior)
        .map(|profile| profile.attack)
        .fold(kit_levers.person_intrinsic.attack, f32::max);
    let camp_orders =
        camp_orders.unwrap_or_else(|| crate::army::UnitOrders::opening(kit_levers.battle));
    // The headquarters people in the band's levy row: not soldiers.
    let hq = band_id.map_or_else(Default::default, |band| {
        crate::battle::system::HqHeads::of(
            order_of_battle,
            *band,
            allocation.map_or(0, |alloc| {
                alloc.workers_on(&crate::components::LaborTarget::Warrior)
            }),
            current_position,
        )
    });
    // **THE WARRIOR CARD** (`docs/plan_battles.md`): what the camp would field if a pack came now -
    // the very muster a battle opens with. A detached party has no camp to defend.
    let warrior_kit = garrison
        .as_ref()
        .map_or(crate::battle::CampKit::Own(Some(&kit)), |force| {
            crate::battle::CampKit::Garrison(force)
        });
    let warrior_card = match (allocation, expedition) {
        (Some(alloc), None) => Some((
            alloc,
            crate::snapshot::battles::WarriorCard::of(&crate::battle::camp_preview(
                kit_levers.config,
                kit_levers.battle,
                kit_levers.person_intrinsic,
                cohort,
                alloc,
                camp_orders,
                warrior_kit,
                hq,
            )),
        )),
        _ => None,
    };
    // **THE MILITIA'S WEAPON NEED** (#1077): the muster's own draw over the camp's shelf, the one
    // figure the suggestions, the hands and the stores rows read.
    let militia_need = match (allocation, expedition) {
        (Some(alloc), None) => crate::battle::militia_weapon_need(
            kit_levers.config,
            kit_levers.battle,
            cohort,
            alloc,
            &kit,
            hq,
        ),
        _ => Default::default(),
    };
    // **THE LAST CAMP BATTLE** rides the same own-resident-band gate as the card.
    let own_battle = warrior_card.as_ref().and(cohort.last_camp_battle);
    // **THE CAMP'S STRENGTH**: read from the same inputs the card's preview is.
    let camp_strength = allocation
        .filter(|_| expedition.is_none())
        .map_or(0, |alloc| {
            crate::battle::camp_strength_of(
                kit_levers.config,
                kit_levers.battle,
                kit_levers.person_intrinsic,
                &kit_levers.tuning,
                cohort,
                alloc,
                camp_orders,
                warrior_kit,
                hq,
            )
            .round() as u32
        });
    // **THE HOME GUARD'S STRENGTH** - the same function and inputs, the militia left at home.
    let guard_strength = allocation
        .filter(|_| expedition.is_none())
        .map_or(0, |alloc| {
            crate::battle::guard_strength_of(
                kit_levers.config,
                kit_levers.person_intrinsic,
                &kit_levers.tuning,
                alloc,
                warrior_kit,
                hq,
            )
            .round() as u32
        });
    // **WHAT EVERY OFFERED KIT WOULD GRANT THIS BAND, at its live wear** — the picker's real
    // numbers, resolved here so the client never steps a tier down for itself.
    //
    // It cannot do that correctly from the wire even in principle: stepping down needs the axis→item
    // mapping, which is per kit (`big_game` takes `attack` from `spears`, `trapping` from `traps`)
    // and is not recoverable from a kit's `item_ids`. Guessing repriced a band with fresh traps and
    // dry spears to the bare hand under `trapping`. Same shape as the retired estimate tables: a fact
    // the sim knows that the wire did not carry.
    //
    // **Through the same `resolve_kit_tiers` seam `kit_roster_states` uses** — that one over a fresh
    // ledger (the reference), this one over `kit`. One arithmetic, two readings, no third copy.
    let kit_tiers = kit_levers
        .config
        .kits()
        .iter()
        .filter_map(|definition| {
            let choice = kit_levers.config.kit(&definition.id)?;
            let tiers = kit_levers.config.resolve_kit_tiers(
                kit_levers.person_intrinsic,
                kit_levers.carry,
                kit_levers.baseline_gather_rate,
                kit_levers.equipped_vantage_range,
                kit_levers.equipped_expedition_sight_range,
                &choice,
                &kit,
            );
            Some(sim_schema::state::BandKitTiersState {
                kit_id: definition.id.clone(),
                attack: tiers.attack,
                hunt_carry_per_worker_biomass: tiers.hunt_carry_per_worker_biomass,
                forage_carry_per_worker_biomass: tiers.forage_carry_per_worker_biomass,
                attack_min_body_mass: tiers.attack_min_body_mass,
                attack_max_body_mass: tiers.attack_max_body_mass,
                dispersion: tiers.dispersion,
                exposure: tiers.exposure,
                // **The axis the flat field answers only at the JOB DEFAULT.** It rides here per kit
                // as well, because a picker asks about the kit under the cursor and a readout that
                // fell back to the roster's FRESH tier quoted a vantage of 2 tiles against a reveal
                // at 1.
                scout_vantage_range: tiers.scout_vantage_range,
                // **The retired multiplier's slot, held at its neutral** — the stat is an
                // additive per-worker contribution now (`buildWorkPerWorker` beside it), and a
                // number in these units would read as a rate on a field the client renders as one.
                build_rate: sim_schema::RETIRED_BUILD_RATE,
                build_work_per_worker: tiers.build_work_per_worker,
                // **WHICH WEB THAT WORTH IS FOR**, `""` when the kit carries no build tool. The two
                // are one reading: a hoe takes nothing off a `Tame`, so a sheet that priced a build
                // off the worth alone would quote a saving the sim will never pay.
                build_work_branch: tiers
                    .build_work_branch
                    .map(|branch| branch.as_str().to_string())
                    .unwrap_or_default(),
                // **The gear term's other half** — how many of this band's workers this kit could
                // actually equip for a build, out of what the band holds. Resolved **beside**
                // `resolve_kit_tiers` rather than inside it, and deliberately: the tiers describe
                // *what a kit grants a worker* and are quoted over a fresh ledger by
                // `kit_roster_states`, where a unit count is not a fact about the kit at all. This
                // is a fact about **this band's ledger**, so it is answered only here.
                //
                // **WHICH RUNG OF THAT WEB**, `""` when the kit's build tool serves every rung on
                // its branch — which is every kit but the two road tools. It is the third term of
                // one reading: a stone-dressing tool is worth its offset on a `pave` and nothing at
                // all on the `grade` that has to happen first, so a sheet quoting the worth without
                // this promises an uplift on a job the sim pays nothing for.
                build_work_rung: tiers
                    .build_work_rung
                    .map(|rung| rung.wire_key())
                    .unwrap_or_default(),
                // **At the kit's own branch AND rung**, so it caps the worth published beside it; a
                // kit with no build tool has no branch and saturates nobody.
                build_work_saturating_crew: tiers
                    .build_work_branch
                    .map(|branch| {
                        kit_levers.config.build_work_saturating_crew(
                            &choice,
                            &kit,
                            branch,
                            tiers.build_work_rung.map(|rung| rung.wire_key()).as_deref(),
                        )
                    })
                    .unwrap_or(crate::equipment_config::NO_SATURATING_CREW),
                // **The CARRY coverage pair, and it rides here for the build term's own reason.**
                // The tiers say what a kit grants *one equipped worker*, which is a fact about the
                // kit and is why `kit_roster_states` can quote them over a fresh ledger. How many
                // workers the band can equip is a fact about **this band's ledger**, so it is
                // answered only here — and without it a client applies the tier to everybody and
                // prices nine gatherers off a single basket.
                hunt_carry_saturating_crew: kit_levers.config.lift_saturating_crew(
                    kit_levers.carry,
                    &choice,
                    &kit,
                ),
                forage_carry_saturating_crew: kit_levers.config.carry_saturating_crew(
                    crate::equipment_config::EquipmentStat::ForageCarry,
                    &choice,
                    &kit,
                ),
                // **The other half of the closed form** — what the workers the kit cannot equip
                // achieve anyway. Resolved rather than left as *"the client knows the labor
                // baseline"*: the two are equal only while no item declares an unequipped carry.
                hunt_carry_bare_per_worker_biomass: tiers.hunt_carry_bare_per_worker_biomass,
                forage_carry_bare_per_worker_biomass: tiers.forage_carry_bare_per_worker_biomass,
            })
        })
        .collect();
    let (travel_target_x, travel_target_y) = travel_target.map(|t| (t.x, t.y)).unwrap_or((0, 0));
    let activity = allocation_summary(allocation);
    // **The head-count, through the one seam the COMMANDS clamp against**
    // ([`crate::components::BandWorkforce`]). The bench's crew is spent labor that is not a
    // `LaborTarget`, so it is nowhere in `assigned`; publishing `working_age − assigned` counted
    // those hands as free, and every "n idle of m" readout in the game over-reported in the
    // reassuring direction — a compose sheet sized against it could not be staffed.
    let workforce = crate::components::BandWorkforce::resolve(Some(cohort), allocation, bench);
    // **The published age triple, in whole people** — the workers are the pool above (already
    // floored; never re-floored here), the dependents are what the head-count has left over. See
    // [`whole_age_brackets`]: the fractional brackets are a growth accumulator and are not published.
    let age_brackets = whole_age_brackets(
        cohort.size,
        workforce.pool,
        i128::from(cohort.children.raw()),
        i128::from(cohort.elders.raw()),
    );
    let working_age = age_brackets.working;
    let idle_workers = workforce.idle();
    // **The band's runway, resolved ONCE** — the published `turnsOfFood` and the figure a need row's
    // `turnsUntilHunt` counts down from.
    // **A party its home band feeds has no larder to run out of** — its rations are part of that
    // band's meal (`ExpeditionMission::fed_by_home_band`), so its pack reading empty is not a
    // famine. It reports the not-food-limited sentinel; the home band's own runway (and the post
    // ending when the band is short) is where that hunger shows.
    let turns_of_food = if expedition.is_some_and(|exp| exp.mission.fed_by_home_band()) {
        NOT_FOOD_LIMITED_TURNS
    } else {
        band_turns_of_food(
            cohort,
            allocation,
            demographics,
            &held_preservation,
            &reachable_stores,
            expedition.is_some(),
        )
    };
    // **THE MUSTER THE NEXT TURN WILL APPLY**, from the one function the labor pass applies
    // (`LaborAllocation::muster_donors`), so a donor row's `lentToHunt` and the band's
    // `idleMustered` are what the turn takes. A band has at most one need row.
    let donor_is_local = |target: &LaborTarget| {
        current_position
            .zip(crate::systems::party_source_position(
                target,
                build_sources.herds,
            ))
            .is_some_and(|(band, source)| build_sources.within_work_range(band, source))
    };
    let donor_bench = bench.and_then(crate::components::MusterBench::of);
    let muster_plan = allocation.and_then(|a| {
        a.assignments
            .iter()
            .position(|row| row.is_need_row() && row.muster_crew > 0)
            .map(|need_idx| {
                let crew = a.assignments[need_idx].muster_crew;
                let hunt_kit = a.assignments[need_idx].kit_choice(kit_levers.config);
                crate::hunt_by_need::MusterPricing {
                    allocation: a,
                    target: &a.assignments[need_idx].target,
                    need_idx,
                    idle: idle_workers,
                    is_local: &donor_is_local,
                    bench: donor_bench.clone(),
                    claims: &claims.claims,
                }
                .plan_at(crew, &hunt_kit, kit_levers.config, &kit)
            })
    });
    // **THE MUSTERED GEAR OF A CREW THAT IS GOING OUT** - when a need row has `muster_crew > 0` the
    // turn crews it before the kit settles, so every take row's `kitToe` is published from this
    // pass (and the hunt-turn craft lines reuse it). A waiting row keeps the standing reading.
    let sending_pass = allocation.and_then(|a| {
        let need_idx = a
            .assignments
            .iter()
            .position(|row| row.is_need_row() && row.muster_crew > 0)?;
        let pass = mustered_take_gear(
            a,
            need_idx,
            a.assignments[need_idx].muster_crew,
            idle_workers,
            &donor_is_local,
            donor_bench.clone(),
            &claim_sources,
            &kit,
            kit_levers.config,
        );
        // The clone is index-aligned with the standing allocation by construction; verify rather
        // than assume, and fall back to the standing reading if it ever is not.
        let aligned = pass.allocation.assignments.len() == a.assignments.len()
            && pass.gear.len() == a.assignments.len()
            && pass
                .allocation
                .assignments
                .iter()
                .zip(&a.assignments)
                .all(|(mustered, standing)| mustered.target.same_source(&standing.target));
        debug_assert!(aligned, "the mustered clone must match the standing rows");
        aligned.then_some(pass)
    });
    // The need row's planned crew for the hunt-turn craft pass, filled in by the row walk below.
    // Zip each assignment with its retained per-source yield telemetry (same index order). An
    // assignment with no telemetry row yet → default 0 yields rather than a panic.
    const NO_YIELD: SourceYield = SourceYield::ZERO;
    let mut labor_assignments: Vec<sim_schema::LaborAssignmentState> = allocation
        .map(|a| {
            a.assignments
                .iter()
                .enumerate()
                .map(|(i, assignment)| {
                    // **The builders row is the one whose default is not on the row.** Its kit is
                    // derived from the declared build's web, so a card reading this field states
                    // what the pool is holding this turn rather than a stored `none`.
                    // **Resolved ONCE, above** (`row_gear`), in the same match arm as the coverage
                    // beside it — so the kit this row publishes and the reach published beside it
                    // are the same resolution.
                    let resolved_kit = row_gear[i].0.clone();
                    // **The row's own useful-crew ceiling**, over the crew this source can actually
                    // reach: the hands standing on it plus the band's idle ones. That is the pool
                    // `assign_labor` judges an add against and the domain the compose sheet asks its
                    // curve over, so the two surfaces answer the same question.
                    //
                    // **A NEED ROW'S POOL IS THE MUSTERABLE ONE** — it holds no hands of its own and
                    // its crew is made of idle hands plus what its donors lend.
                    let crew_pool = if assignment.is_need_row() {
                        a.musterable_pool(idle_workers, i, &donor_is_local, donor_bench.as_ref())
                    } else {
                        assignment.workers.saturating_add(idle_workers)
                    };
                    let hunt_gear = HuntCrewGear {
                        kit: &resolved_kit,
                        wear: &kit,
                        allocation: a,
                        claims: &claims.claims,
                        idle: idle_workers,
                        is_local: &donor_is_local,
                        bench: donor_bench.clone(),
                    };
                    let hunt_useful_workers = assigned_hunt_useful_crew(
                        &assignment.target,
                        crew_pool,
                        &hunt_gear,
                        kit_levers,
                        hunt_crew_levers,
                        build_sources.herds,
                    );
                    // **HUNTING BY NEED**, resolved here while the gear is in hand.
                    let need_assessment = if assignment.is_need_row() {
                        need_row_assessment(
                            &assignment.target,
                            crew_pool,
                            cohort,
                            demographics,
                            &held_preservation,
                            expedition.is_some(),
                            current_position,
                            &hunt_gear,
                            kit_levers,
                            hunt_crew_levers,
                            build_sources,
                        )
                    } else {
                        None
                    };
                    // **THE GOOD-SIDE SHORTFALL'S TWO TERMS** — read off the source itself, where
                    // the stamped bill and the store's payment live, because a row holds neither.
                    // `resolved_build_job`'s own rule: a resolution needing both registries is the
                    // caller's, not the row's.
                    let (material_demand, material_supplied) =
                        row_material_keeping(&assignment.target, build_sources);
                    let mut row = labor_assignment_to_state(
                        assignment,
                        a.last_yields.get(i).unwrap_or(&NO_YIELD),
                        resolved_build_job(&assignment.target, a, build_sources),
                        resolved_kit,
                        hunt_useful_workers,
                        material_demand,
                        material_supplied,
                        // **HOW FAR THIS ROW'S GEAR REACHES** — off the band-wide budget every row
                        // was cut from, so two rows naming one kit state the share each really got.
                        // While a need crew is going out it is the MUSTERED pass's budget (the one
                        // `kitToe` below reads); a waiting row reads the standing one for both.
                        match &sending_pass {
                            Some(pass) => pass.gear[i].coverage.workers_holding_whole_kit(),
                            None => row_gear[i].1.workers_holding_whole_kit(),
                        },
                    );
                    // **WHICH OF ITS KIT ITEMS ARE SHORT, BY NAME** — read off the same pass as the
                    // coverage above (the mustered one while a crew goes out, the standing one
                    // otherwise), so the line and the reach beside it agree.
                    // **WHICH ORDER LISTS THIS ROW** (#860): the order `order_rows` names for a
                    // forage, hunt or dig row; a player-crewed row under none.
                    if matches!(assignment.target, LaborTarget::Scout) {
                        row.scouts_lent = a.scout_lending.lent();
                        row.scouts_borrowed = a.scout_lending.borrowed_heads;
                    }
                    row.order_kind = a
                        .row_order(&assignment.target)
                        .unwrap_or_default()
                        .to_string();
                    row.chief_owned = !row.order_kind.is_empty();
                    row.kit_toe = match &sending_pass {
                        Some(pass) => kit_toe_states(&pass.gear[i].toe),
                        None => row_gear[i].2.clone(),
                    };
                    // **THIS ROW'S HANDS STILL WALKING HOME** — its share of the band's walks, by
                    // the same summation as the band's total. A walk whose row is gone is in the
                    // band's figures only.
                    let walking_home = crate::work_party::HomewardTotals::for_source(
                        &a.homeward,
                        &assignment.target,
                    );
                    row.homeward_workers = walking_home.workers;
                    row.homeward_all_home_in = walking_home.all_home_in;
                    row.homeward_food = walking_home.food;
                    // **THIS ROW'S HANDS WALKING BACK TO IT** — already in `workers`, so they are in
                    // none of the band's homeward figures; the row's own fields state them.
                    let rejoining = crate::work_party::HomewardTotals::rejoining_for_source(
                        &a.homeward,
                        &assignment.target,
                    );
                    row.rejoining_workers = rejoining.workers;
                    row.rejoining_all_home_in = rejoining.all_home_in;
                    row.rejoining_food = rejoining.food;
                    // **HUNTING BY NEED (#798)** — a need row publishes the crew it sends, the wait
                    // before one goes and the animal's progress; a donor row what it lends. Every
                    // other row keeps the zeros.
                    if assignment.is_need_row() {
                        row.muster_crew = assignment.muster_crew;
                        if let LaborTarget::Hunt { fauna_id, .. } = &assignment.target {
                            row.kill_progress =
                                build_sources.herds.find(fauna_id).map_or(0.0, |herd| {
                                    crate::fauna::hunt_kill_progress(herd, hunt_crew_levers.fauna)
                                });
                        }
                        match need_assessment {
                            Some((assessment, runway)) => {
                                row.turns_to_kill = assessment.turns_to_kill;
                                row.need_runway = runway;
                                // A row with a crew planned is sending, whatever the runway alone
                                // would say (a hunt in progress sends on the animal, not the larder).
                                row.turns_until_hunt = if assignment.muster_crew > 0 {
                                    0
                                } else {
                                    assessment.turns_until_hunt
                                };
                            }
                            None => row.turns_until_hunt = crate::hunt_by_need::NO_HUNT_NEEDED,
                        }
                    } else if let Some(plan) = &muster_plan {
                        row.lent_to_hunt = plan.lent_by(i);
                    }
                    // **HOW MANY CUTTERS THIS WORKING CAN USE, GEAR INCLUDED** (#663) — the crew
                    // whose capacity reaches the room above the row's floor, crew-independent
                    // (`extraction::useful_cutters`). `0` on every non-extract row.
                    if let LaborTarget::Extract { tile, material, .. } = &assignment.target {
                        if let (Some(ground), Some(carry)) = (
                            (build_sources.ground_of)(*tile),
                            crate::extraction::DepositCarry::of(
                                kit_levers.carry,
                                build_sources.materials,
                                material,
                            ),
                        ) {
                            row.useful_cutters = crate::extraction::useful_cutters(
                                kit_levers.config,
                                build_sources.ladder,
                                build_sources.extraction,
                                build_sources.deposits,
                                a,
                                &claims.claims,
                                assignment,
                                &kit,
                                &ground,
                                &carry,
                            );
                        }
                    }
                    row
                })
                .collect()
        })
        .unwrap_or_default();
    // Band-level food flow: income = Σ per-source actual yield; consumption is the food the people
    // ACTUALLY ate this turn (`cohort.last_food_consumption`, the real `stores` debit at the turn's
    // opening brackets), NOT a `food_demand` re-derived here on the post-turn brackets — the same
    // turn's births would inflate that and break the larder ledger identity by exactly the growth.
    // (`demand` above stays post-turn for `turns_of_food`, which is a forward "turns I can last".)
    let food_income = allocation
        .map(|a| a.last_yields.iter().map(|y| y.actual).sum())
        .unwrap_or(0.0);
    // The **steady** income = Σ per-source `realized` (the honest long-run average of the lumpy
    // `actual`). Distinct from `food_income` above precisely on whole-animal sources, where `actual`
    // pulses (0 on wait turns, spikes on kills) while `realized` holds steady, so it is the right
    // income term for the forward-looking runway below — `turns_of_food` must not swing with the
    // pulses. Purely local: it is no longer exported, because the client sums the same quantity from
    // the per-source `realized_yield` of the breakdown rows so its headline cannot disagree with the
    // rows it sits above (see `core_sim/CLAUDE.md`).
    let food_consumption = cohort.last_food_consumption;
    // The honest larder runway — turns until the larder empties, INCOME INCLUDED (the wire calls it
    // `turns_of_food`; see `larder_runway_turns`). Consumption is the forward `demand` above (what
    // the people will want to eat), not `last_food_consumption`: `demand` is always resolvable,
    // where the actual debit is `0` before a band's first turn and short of demand in a famine.
    //
    // ⛔ **A RESIDENT BAND'S LARDER IS READ LESS WHAT WILL ROT UNEATEN** (#706,
    // `crate::spoilage::rot_ahead`) — food rots at the END of its shelf life, so the larder is
    // walked forward through the same meal-then-rot turns the sim runs, at the forward `demand`, and
    // what would expire before the band could eat it is not runway. Income is not counted in that
    // walk; the turns after are walked as before. A detached party's pack does not rot in this
    // slice, so it reads its pack whole.
    // **THE HAY LEDGER, in fodder units** — the pens' unmet feed against the Fields' harvest, both
    // read off the allocation, and `0.0` for a band with no allocation at
    // all. A pen eats grass and hay and never the people's bread, so none of this touches a food
    // term: it is its own ledger beside its own store.
    //
    // **The need is the GAP the footprints leave, summed by the sim.** A client cannot sum it — herd
    // rows are fog-filtered, so a pen out of sight would silently leave a client-side total the band
    // still owes.
    let roadwork_demand = allocation.map(|a| a.last_roadwork_demand).unwrap_or(0.0);
    let roadwork_supplied = allocation.map(|a| a.last_roadwork_supplied).unwrap_or(0.0);
    // **WHAT CROSSED BETWEEN THIS BAND AND ANOTHER THIS TURN, BOTH ACCOUNTS**, split by
    // `TransferLink` — the per-turn ledgers `systems::publish_turn_transfers` copied onto the cohort
    // immediately before this capture. Read here once, because two readings hang off them: the
    // eight published figures and the summed pair a client falls back to. No runway reads them.
    let food_transfers = cohort.last_turn_food_transfers;
    let fodder_transfers = cohort.last_turn_fodder_transfers;
    let fodder_need = allocation.map(|a| a.last_fodder_need).unwrap_or(0.0);
    let fodder_income = allocation.map(|a| a.last_fodder_inflow).unwrap_or(0.0);
    // **The fodder runway, through the LARDER'S OWN function and the larder's own sentinel** — one
    // phrasing for one concept, so a client reads `turns_of_fodder` exactly as it reads
    // `turns_of_food` and never branches two ways on "turns of buffer left".
    //
    // ⛔ **IT COUNTS DOWN THE DRAIN, NOT THE NEED.** `last_fodder_drain` is the hay the pens and
    // tamed herds ask of the store, and the gap between it and the need is what an empty store leaves.
    // Counting such a band's store down against its ungated need published a runway of a few turns
    // for a store that never moved — the field says "turns until `fodderStore` empties", and nothing
    // was emptying it. The **need** is untouched and still carries the alarm.
    //
    // **No arrival schedule.** The food runway walks per-source arrivals because a hunt lands in
    // lumps; hay is a Field's steady harvest into a stock, so the smooth `store ÷ net drain` arm is
    // the whole of it — and an empty schedule is exactly how that function is asked for that arm.
    //
    // **A band with nothing draining reads [`NOT_FOOD_LIMITED_TURNS`]**, which is the same ∞ a
    // well-fed larder publishes: no pens, an income that meets the draw, and a keeper who cannot feed
    // hay out at all are all *not limited* rather than a number of turns — the existing no-drain
    // sentinel, and deliberately not a second one to mean "cannot draw".
    //
    // ⛔ **NO TRANSFER TERM — DELIVERED HAY IS STOCK, NEVER A RATE.** Hay another band sends arrives
    // through the logistics pass (`logistics_pass::advance_logistics`: a chief's asks,
    // the player's moves) as a one-off delivery into `fodderStore`, so the runway sees it once, in
    // the store, exactly as the food runway sees a delivery in the larder. Projecting one delivery
    // forward as a standing per-turn income is the mistake arc #527 refused on the food side; the
    // food runway carries no crossing and neither does this one.
    let turns_of_fodder = larder_runway_turns(
        cohort.stores.get(FODDER).to_f32(),
        allocation.map(|a| a.last_fodder_drain).unwrap_or(0.0),
        fodder_income,
        &[],
        MealOrder::WithIncome,
    );
    // Expedition discriminators + persistence fields (empty/false for a normal band).
    let (
        is_expedition,
        expedition_mission,
        expedition_phase,
        home_band_entity,
        expedition_announced,
        pending_reveal_x,
        pending_reveal_y,
    ) = match expedition {
        Some(exp) => (
            true,
            exp.mission.as_str().to_string(),
            published_expedition_phase(exp, order_of_battle).to_string(),
            exp.home_band.to_bits(),
            exp.announced,
            exp.pending_reveal.iter().map(|p| p.x).collect(),
            exp.pending_reveal.iter().map(|p| p.y).collect(),
        ),
        None => (
            false,
            String::new(),
            String::new(),
            0,
            false,
            Vec::new(),
            Vec::new(),
        ),
    };
    // Resolve the band's settlement stage from the data-driven config (interim input: head-count).
    // Empty config would yield None; fall back to the empty view so the field is always present.
    let settlement_stage = settlement_stage_view(
        settlement_stage.or_else(|| settlement_stage_config.people_only_index(cohort.size)),
        settlement_stage_config,
    );
    let tribe_settlement_stage = settlement_stage_view(
        tribe_membership.as_ref().and_then(|t| t.stage),
        settlement_stage_config,
    );
    let city_stage = settlement_stage_view(
        city.as_ref().map(|c| c.stage as usize),
        settlement_stage_config,
    );
    // **THIS PARTY'S PACK** = `party_workers × the per-worker carry of the pack its MISSION fills`
    // (`0` for a scout and for a normal band). The party's worker count is its working-age head-count.
    //
    // **One carry system for every mission.** A shipment's pack and an army's are all
    // `carry::carry_capacity` — **called, not restated**, because it is the very expression the
    // launch command refuses on, and a term that scales with the PARTY rather than with a worker
    // (a wagon holds what it holds) would live inside it where a per-worker echo could never see it.
    //
    let expedition_carry_cap = match expedition.map(|exp| &exp.mission) {
        Some(ExpeditionMission::Trade { .. }) => {
            crate::carry::carry_capacity(working_age, expedition_levers.carry).to_f32()
        }
        // A scout hauls nothing it was sent for, a stationed party carries no pack at all (its home
        // band feeds it), and a resident band is not a party.
        Some(ExpeditionMission::Scout | ExpeditionMission::Station { .. }) | None => 0.0,
        Some(ExpeditionMission::Attack { .. }) => {
            crate::carry::carry_capacity(working_age, expedition_levers.carry).to_f32()
        }
    };
    // **The shipment a trade party is carrying** — read off `Expedition::cargo`, which is a store of
    // its own and deliberately *not* the party's pack (`cohort.stores`, published as `stores` and
    // `material_batches`): a hungry party must not be able to eat the goods it is hauling, and the
    // two accounts must not be readable as one on the wire either.
    //
    // **The material rows are per material id, never one total** — the arc's contract: a sum of hide
    // and bone is the retired trade axis under a new name. An empty vector is "no row", not zero.
    //
    // **THREE accounts, published apart**: food, hay and the material rows. Bread and hay are two
    // keys on one store that never convert, so they are never one number here either.
    let (
        expedition_destination_band,
        expedition_destination_name,
        expedition_cargo_food,
        expedition_cargo_fodder,
        expedition_cargo_materials,
    ) = match expedition {
        Some(exp) if exp.mission.bound_for_band().is_some() => (
            // **A shipment's destination or a post's host** — the one band this party is bound for,
            // whichever verb sent it (`expeditionMission` says which).
            exp.mission
                .bound_for_band()
                .map(|band| band.0)
                .unwrap_or_default(),
            // **The raw name, not the display fallback.** `destination_display` prints the band's
            // id when there is no name, which is right for the sim's own feed prose and wrong for a
            // wire field: the client already has a label for a band, and an id-shaped string would
            // fight it. Empty means "no name" — see `ExpeditionMission::Trade::destination_name`.
            exp.mission.bound_for_name().to_string(),
            exp.cargo.get(FOOD).to_f32(),
            // **The hay account, published apart from the food one** — two keys on the shipment's
            // store that never convert, and a client that summed them would be reinventing the
            // retired `upkeep_per_biomass`.
            exp.cargo.get(crate::components::FODDER).to_f32(),
            exp.cargo
                .materials()
                .map(|(material, batches)| sim_runtime::MaterialPayoff {
                    material_id: material.to_string(),
                    amount: batches
                        .values()
                        .fold(crate::scalar::scalar_zero(), |total, batch| {
                            total + batch.amount
                        })
                        .to_f32(),
                })
                .collect(),
        ),
        _ => (0, String::new(), 0.0, 0.0, Vec::new()),
    };
    // **The crafting half of the row, resolved together** — the four readouts share this band's
    // store, its ledger and its bench tiers, so resolving them apart would walk the same three
    // structures four times. See `snapshot::crafting`: the refusal is turned into words *here*, not
    // on the client.
    // The bench's share of next turn's muster: the hands its quoted rate must leave out.
    let bench_lent_orders: Vec<u32> = {
        let mut lent = vec![0; bench.map_or(0, |bench| bench.orders.len())];
        for (order, hands) in muster_plan
            .as_ref()
            .map_or(&[][..], |plan| plan.from_bench_orders.as_slice())
        {
            if let Some(slot) = lent.get_mut(*order) {
                *slot = *hands;
            }
        }
        lent
    };
    let crate::snapshot::crafting::BandCraftState {
        material_batches,
        bench: mut bench_state,
        craft_offers,
        equipment_batches,
        bench_material_rate,
        queue_forecast,
    } = crate::snapshot::crafting::band_craft_state(
        &cohort.stores,
        bench,
        &bench_lent_orders,
        &kit,
        craft_inputs,
    );
    // **THE HANDS THE BENCH LENDS TO NEXT TURN'S HUNT** - the bench's share of the one muster plan
    // above (the same `muster_donors` call that fills each donor row's `lentToHunt`).
    for (order, hands) in bench_state.orders.iter_mut().zip(&bench_lent_orders) {
        order.lent_to_hunt = *hands;
    }
    bench_state.lent_to_hunt = bench_lent_orders.iter().sum();
    // **WHICH HIGH BENCH ORDER TOOK A ROW'S HOLD-CREW HANDS** - resolved here, where the order's
    // published name is, onto the row the staffing recorded the loss against.
    if let (Some(bench), Some(a)) = (bench, allocation) {
        for (row, assignment) in labor_assignments.iter_mut().zip(&a.assignments) {
            row.hands_to_bench = hands_to_bench_text(bench, &assignment.target, &bench_state);
        }
    }
    // The materials one item of what Auto waits for would draw (a need, `committed`), filled below.
    let mut auto_wait = std::collections::BTreeMap::new();
    // **WHAT TO MAKE NEXT** (`docs/plan_crafting_and_materials.md` §7 "Suggestions") — scored off the
    // same settled lines the wire publishes: the pools' and site crews' off the allocation, the take
    // rows' off `row_gear`, which is what each row's `kitToe` is copied from. **A detached party
    // publishes none**: it is never resupplied, so nothing crafted now reaches it.
    // **THE SECOND READING OF THE BAND'S TAKE ROWS** - the turn a hunting-by-need crew goes out. One
    // computation, read by Make Next and by the kit ledger alike so their shortfalls cannot differ.
    let hunt_turn_lines = match (expedition, allocation) {
        (None, Some(alloc)) => hunt_turn_lines(
            alloc,
            &levied,
            idle_workers,
            &donor_is_local,
            donor_bench.clone(),
            &claim_sources,
            &kit,
            kit_levers.config,
            sending_pass.as_ref(),
        ),
        _ => None,
    };
    let craft_suggestions = match (expedition, allocation) {
        (None, Some(alloc)) => {
            let take_rows = row_gear
                .iter()
                .enumerate()
                .flat_map(|(row, (_, _, kit_toe))| {
                    kit_toe
                        .iter()
                        .map(move |line| (row, line.item_id.as_str(), line.required, line.filled))
                });
            let asked = crate::craft_suggestions::asked_lines(&requests, |item| {
                kit.live_units(item, craft_inputs.equipment)
            });
            let mut suggestions = crate::craft_suggestions::band_suggestions(
                alloc,
                &levied,
                take_rows,
                hunt_turn_lines.as_deref(),
                bench,
                crate::craft_suggestions::SuggestionConfigs {
                    recipes: craft_inputs.recipes,
                    equipment: craft_inputs.equipment,
                    tiers: &logistics.purpose_tiers,
                    spares: &spares,
                    asked: &asked,
                    militia: &militia_need,
                },
                &kit,
                Some(crate::craft_suggestions::ForecastInputs {
                    offers: &craft_offers,
                    materials: craft_inputs.materials,
                }),
            );
            // **A DECLARED BUILD SHORT OF THE GOODS IT DRAWS** (hurdles for a pen) is something to make
            // next too, ranked with the declared-build shortages.
            crate::craft_suggestions::merge_build_material_suggestions(
                &mut suggestions,
                crate::craft_suggestions::build_material_suggestions_in_world(
                    alloc,
                    &cohort.stores,
                    craft_inputs.recipes,
                    bench,
                    &claim_sources,
                    build_sources.roads,
                    build_sources.tile_improvements,
                ),
                &logistics.purpose_tiers,
            );
            // **A BENCH TOOL THAT PAYS FOR ITSELF** in bench time on the work lined up (queued
            // orders plus the suggestions above) - the one function auto-craft calls too.
            crate::craft_suggestions::bench_tool_suggestions(
                &mut suggestions,
                &crate::craft_suggestions::BenchToolInputs {
                    bench,
                    wear: &kit,
                    recipes: craft_inputs.recipes,
                    equipment: craft_inputs.equipment,
                    materials: craft_inputs.materials,
                    offers: Some(&craft_offers),
                },
            );
            // **WHAT EACH SUGGESTION IS CALLED**, resolved here so a client never shows a raw id: an
            // item's own name, else the material's title.
            for suggestion in &mut suggestions {
                suggestion.display_name = match craft_inputs.equipment.item(&suggestion.item) {
                    Some(_) => craft_inputs
                        .equipment
                        .item_display_name(&suggestion.item)
                        .to_string(),
                    None => crate::crafting::title_from_id(&suggestion.item),
                };
            }
            // **WHY AUTO-CRAFT HAS NOT STARTED THE TOP SUGGESTION** - the pick the fill makes, read
            // here off the same list and offers (`auto_craft::auto_wait_reason`).
            if let Some(bench) = bench {
                let plan = crate::systems::bench_plan(
                    bench,
                    &cohort.stores,
                    craft_inputs.recipes,
                    craft_inputs.materials,
                    craft_inputs.equipment,
                    &kit,
                );
                let waiting = crate::auto_craft::AutoWaitInputs {
                    bench,
                    plan: &plan,
                    suggestions: &suggestions,
                    offers: &craft_offers,
                    store: &cohort.stores,
                    wear: &kit,
                    recipes: craft_inputs.recipes,
                    materials: craft_inputs.materials,
                    equipment: craft_inputs.equipment,
                };
                bench_state.auto_wait_reason = crate::auto_craft::auto_wait_reason(&waiting);
                auto_wait = crate::auto_craft::auto_wait_materials(&waiting);
            }
            // **WHICH OF EACH ORDER'S ITEMS ARE FOR THE TRIBE** - the same lines and the same winning
            // pass Make next ranks by, split band-first then tribe (`bench_orders_for_tribe`).
            if let Some(bench) = bench {
                let tribe_rows = row_gear
                    .iter()
                    .enumerate()
                    .flat_map(|(row, (_, _, kit_toe))| {
                        kit_toe.iter().map(move |line| {
                            (row, line.item_id.as_str(), line.required, line.filled)
                        })
                    });
                let lines = crate::craft_suggestions::band_tool_shortfall_lines(
                    alloc,
                    &levied,
                    tribe_rows,
                    craft_inputs.equipment,
                    &militia_need,
                );
                let passes: Vec<&[crate::craft_suggestions::ToolShortfallLine]> =
                    std::iter::once(lines.as_slice())
                        .chain(hunt_turn_lines.as_deref())
                        .collect();
                let demands =
                    crate::craft_suggestions::tribe_demands(&passes, craft_inputs.equipment);
                let shares = crate::craft_suggestions::bench_orders_for_tribe(
                    bench,
                    craft_inputs.recipes,
                    &demands,
                );
                for (order, share) in bench_state.orders.iter_mut().zip(shares) {
                    order.for_tribe = share;
                }
                // **And for which asking neighbours** (part F), after the band's own and the tribe's.
                let askers = crate::craft_suggestions::bench_orders_for_askers(
                    bench,
                    craft_inputs.recipes,
                    &demands,
                    &requests.make_for,
                );
                for (order, served) in bench_state.orders.iter_mut().zip(askers) {
                    order.for_bands = served
                        .into_iter()
                        .map(|(band, units)| sim_schema::BenchOrderForState {
                            band_id: band.0,
                            units,
                        })
                        .collect();
                }
            }
            let mut states = crate::snapshot::crafting::craft_suggestion_states(suggestions);
            // **What the whole count needs that the stock cannot cover**, off the same forecast the
            // bench's orders publish — a suggestion lands at the queue's end.
            crate::snapshot::crafting::suggestion_shortfalls(
                &mut states,
                &craft_offers,
                &queue_forecast,
                &cohort.stores,
                &kit,
                craft_inputs,
            );
            states
        }
        _ => Vec::new(),
    };
    // **WHOLE-KIT ORDERS** (#780) - what the crafting panel's picker is computed from. The kit needs
    // read the same settled lines the suggestions do (a detached party is not resupplied, so it
    // publishes none); the free materials are the stock after the whole queue's claims.
    let kit_needs = match (expedition, allocation) {
        (None, Some(alloc)) => {
            let take_rows = row_gear
                .iter()
                .enumerate()
                .flat_map(|(row, (_, _, kit_toe))| {
                    kit_toe
                        .iter()
                        .map(move |line| (row, line.item_id.as_str(), line.required, line.filled))
                });
            let lines = crate::craft_suggestions::band_tool_shortfall_lines(
                alloc,
                &levied,
                take_rows,
                craft_inputs.equipment,
                &militia_need,
            );
            crate::snapshot::crafting::kit_need_states(
                crate::craft_suggestions::band_kit_needs(
                    alloc,
                    &lines,
                    hunt_turn_lines.as_deref(),
                    bench,
                    craft_inputs.recipes,
                    craft_inputs.equipment,
                    &kit,
                ),
                &kit,
                craft_inputs,
            )
        }
        _ => Vec::new(),
    };
    // **THE STORES ROWS** (logistics L1): every good the band holds or wants, forecast by the one
    // function the logistics pass fills its asks from. The hands are the take rows' settled kit lines
    // read above, so the row and the ask cannot disagree.
    let store_rows: Vec<sim_schema::StoreRowState> = match (expedition, allocation) {
        (None, Some(alloc)) => {
            let take_rows: Vec<(usize, &str, f32, f32)> = row_gear
                .iter()
                .enumerate()
                .flat_map(|(row, (_, _, kit_toe))| {
                    kit_toe
                        .iter()
                        .map(move |line| (row, line.item_id.as_str(), line.required, line.filled))
                })
                .collect();
            let army = crate::logistics_pass::army_hands(alloc, take_rows.iter().copied());
            let militia_units =
                crate::logistics_pass::militia_hands(craft_inputs.equipment, &militia_need);
            let hands = crate::logistics_pass::kit_hands(
                alloc,
                &levied,
                take_rows.iter().copied(),
                craft_inputs.equipment,
                &work_kit_units,
                &militia_need,
            );
            let needed = crate::logistics_pass::kit_needed_now(
                alloc,
                &levied,
                take_rows.iter().copied(),
                craft_inputs.equipment,
                &hands,
                idle_hands,
                &militia_need,
            );
            let build_piles = crate::craft_suggestions::declared_build_piles(
                alloc,
                build_sources.forage,
                build_sources.herds,
                build_sources.roads,
                build_sources.tile_improvements,
                build_sources.deposits,
                build_sources.ladder,
            );
            let figure_cfgs = crate::logistics_pass::FigureConfigs {
                logistics,
                labor: build_sources.labor,
                demographics,
                equipment: craft_inputs.equipment,
                recipes: craft_inputs.recipes,
                materials: craft_inputs.materials,
            };
            let for_others = requests.made_for_others_by_item();
            let mut rows = crate::logistics_pass::band_goods(
                &crate::logistics_pass::BandFacts {
                    auto_wait: &auto_wait,
                    weather: &weather,
                    build_piles: &build_piles,
                    cohort,
                    allocation: Some(alloc),
                    wear: &kit,
                    has_leader: leadership.is_some_and(|l| l.leader.is_some()),
                    hands: &hands,
                    bench,
                    army_hands: &army,
                    militia_hands: &militia_units,
                    needed: &needed,
                    for_others: &for_others,
                    bench_lent: &bench_lent_orders,
                },
                &figure_cfgs,
            )
            .iter()
            .map(|figures| {
                let mut row = crate::logistics_pass::store_row_state(figures);
                if let Some((_, maker, units)) = making_for
                    .iter()
                    .find(|(item, _, _)| *item == figures.inputs.good)
                {
                    row.making = *units;
                    row.maker_band = maker.0;
                }
                if let Some((coming, leaving)) = queued_goods.get(&figures.inputs.good) {
                    row.coming = *coming;
                    row.leaving = *leaving;
                }
                row.in_stores = in_stores.get(&figures.inputs.good).copied().unwrap_or(0.0);
                row
            })
            .collect::<Vec<_>>();
            // A good the band neither holds nor wants, but units are coming: a row of its own.
            for (good, (coming, _)) in queued_goods.iter().filter(|(_, (coming, _))| *coming > 0) {
                if !rows.iter().any(|row| row.good == *good) {
                    rows.push(crate::logistics_pass::arriving_row_state(
                        good,
                        &figure_cfgs,
                        *coming,
                    ));
                }
            }
            rows
        }
        _ => Vec::new(),
    };
    let materials_free =
        crate::snapshot::crafting::materials_free(&queue_forecast, &cohort.stores, craft_inputs);
    if let Some(allocation) = allocation {
        apply_order_limits(
            &mut band_orders,
            allocation,
            &labor_assignments,
            idle_workers,
        );
    }
    PopulationCohortState {
        entity: entity.to_bits(),
        band_id: band_id.map(|id| id.0).unwrap_or_default(),
        // The sim's own answer for what this band is called — see `BandName`. Empty only when the
        // entity carries no name component at all.
        name: band_name.map(|name| name.0.clone()).unwrap_or_default(),
        // **This band's outfitting window** — appended last. `None` is the ordinary state: a window
        // shuts on the turn advance, so most frames carry none at all.
        loadout_window,
        home: cohort.home.to_bits(),
        current_x: current_position.map(|p| p.x).unwrap_or(0),
        current_y: current_position.map(|p| p.y).unwrap_or(0),
        is_traveling,
        // **The head-count is the sum of the parts published beneath it** — the client sees no other
        // one, so it must not come from a second rounding of its own (`cohort.size` caches
        // `round(children + working + elders)`, which can exceed the whole people that exist).
        size: age_brackets.head_count(),
        // The raw fixed-point brackets stay on the struct — `food_demand`, the fission split and the
        // JSON map export all read masses — but they have no FlatBuffers field: what the wire
        // carries is `children_count` / `working_age` / `elders_count`.
        children: cohort.children.raw(),
        working: cohort.working.raw(),
        elders: cohort.elders.raw(),
        stores: cohort
            .stores
            .iter()
            .map(|(item, qty)| CohortStoreState {
                item: item.to_string(),
                quantity: qty.raw(),
            })
            .collect(),
        age_turns: cohort.age_turns,
        turns_of_food,
        activity,
        labor_assignments,
        idle_workers,
        working_age,
        work_range,
        // **The watched ground's edge** - the same function that keeps wild predators out
        // (`fauna::advance_herds`), so the border the client draws is the edge they stay behind.
        watched_radius: crate::visibility_systems::watched_radius(
            expedition_levers.move_ferry_reach_tiles,
            allocation.map_or(0, LaborAllocation::scouting_reach_tiles),
        ),
        scouting_range_max: kit_levers.scouting_range_max,
        predators_kept_off: cohort.predators_kept_off,
        is_expedition,
        expedition_mission,
        expedition_phase,
        home_band_entity,
        expedition_announced,
        pending_reveal_x,
        pending_reveal_y,
        expedition_carry_cap,
        travel_target_x,
        travel_target_y,
        supply_network_id: supply_membership.network_of(entity),
        morale_delta: cohort.last_morale_delta.raw(),
        morale_cause: cohort.last_morale_cause.as_u8(),
        output_multiplier: crate::systems::output_multiplier(cohort, wellbeing).raw(),
        discontent_fraction: cohort.discontent_fraction.raw(),
        last_emigrated: cohort.last_emigrated,
        last_immigrated: cohort.last_immigrated,
        grievance: cohort.grievance.raw(),
        morale_settling: cohort.last_morale_contributions.settling.raw(),
        morale_terrain: cohort.last_morale_contributions.terrain.raw(),
        morale_climate: cohort.last_morale_contributions.climate.raw(),
        morale_unrest: cohort.last_morale_contributions.unrest.raw(),
        morale_culture: cohort.last_morale_contributions.culture.raw(),
        // **The cohesion term and what it was priced from** — the head-count and ceiling the sim stored,
        // never a recount on the positions this turn's movement changed.
        morale_cohesion: cohort.last_morale_contributions.cohesion.raw(),
        cohesion_headcount: cohort.last_cohesion.headcount,
        cohesion_ceiling: cohort.last_cohesion.ceiling,
        morale_fresh_water: cohort.last_morale_contributions.fresh_water.raw(),
        morale_war: cohort.last_morale_contributions.war.raw(),
        morale_leadership: cohort.last_morale_contributions.leadership.raw(),
        // **The ancestors' place and the ground near it** — `0,0` and empty with no anchor.
        has_belief_anchor: cohort.belief_anchor.is_some(),
        belief_anchor_x: cohort.belief_anchor.map_or(0, |anchor| anchor.x),
        belief_anchor_y: cohort.belief_anchor.map_or(0, |anchor| anchor.y),
        belief_anchor_weight,
        belief_reach_x: belief_reach.iter().map(|tile| tile.x).collect(),
        belief_reach_y: belief_reach.iter().map(|tile| tile.y).collect(),
        // The hop count the turn's culture term was priced from (`simulate_population`), never a
        // recount: a band or its kin that moved after the term was priced would otherwise publish a
        // count that contradicts `morale_culture`.
        belief_relay_hops: cohort.last_belief_relay_hops,
        belief_relay_reach_x: belief_relay_region.iter().map(|tile| tile.x).collect(),
        belief_relay_reach_y: belief_relay_region.iter().map(|tile| tile.y).collect(),
        morale: cohort.morale.raw(),
        generation: cohort.generation,
        faction: cohort.faction.0,
        knowledge_fragments: fragments_to_contract(&cohort.knowledge),
        // Retired single-task fields (kept in the schema for append-only compatibility; the
        // labor allocation replaces them). Always empty now.
        harvest_task: None,
        scout_task: None,
        // Retired proximity readout: it published the faction stockpile to bands near the faction's
        // START position, which is not a rule the game has. The band-to-band radius that does exist
        // is `SupplyNetworkConfig.reach_tiles`, and it equalizes `stores` rather than publishing a
        // second store. The table stays in the schema (append-only) and always serializes absent.
        accessible_stockpile: None,
        settlement_stage,
        food_income,
        food_consumption,
        // Hunt and finish-forecast levers (global config, echoed onto every cohort — the outfit UI
        // reads them off the selected resident band).
        hunt_per_worker_provisions: expedition_levers.hunt_per_worker_provisions,
        expedition_forecast_horizon_turns: expedition_levers.finish_forecast_horizon_turns,
        // **The RESOLVED shipment carry, echoed onto every cohort** — the outfit UI prices a
        // manifest for a party that does not exist yet, so no per-party field can serve that screen.
        // This one is the sim's answer rather than a lever quote: `party_workers × this` is the cap the launch command enforces, and it is the
        // *same* resolver `expedition_carry_cap` above multiplies out for a party already on the
        // map.
        carry_per_worker: crate::carry::per_worker_carry(expedition_levers.carry),
        // The other two thirds of the mass expression, so the cargo picker runs the sim's own rule
        // rather than watching a meter that cannot move.
        expedition_trade_fodder_carry_weight: expedition_levers.carry_fodder_weight,
        band_move_tiles_per_turn: move_pace,
        // The band's hay reserve (Flora Roster F3) — the FODDER key of the same `LocalStore` its
        // provisions ride, surfaced as a scalar so the client can show it beside the food reserve. It
        // also rides the full `stores` list above, but a named scalar spares the client a key lookup.
        fodder_store: cohort.stores.get(FODDER).to_f32(),
        // The three fertility factors this turn's births were actually resolved from — read off the
        // cohort, never re-derived here: they are computed on the turn's *opening* brackets and
        // *pre-meal* larder, so recomputing on the post-turn state would publish numbers that never
        // drove a birth. All-zero on a cohort that has not ticked (the not-projected sentinel).
        fertility_hunger: cohort.last_fertility_factors.hunger.raw(),
        fertility_reserve: cohort.last_fertility_factors.reserve.raw(),
        fertility_trend: cohort.last_fertility_factors.trend.raw(),
        // Predators Phase 4 — the pack-watch pair, own resident bands only (they carry the card).
        packs_in_sight: warrior_card
            .as_ref()
            .map_or(0, |_| pack_watch.packs_in_sight),
        pack_closing: warrior_card.as_ref().is_some_and(|_| pack_watch.closing),
        pack_heading_for_band: warrior_card
            .as_ref()
            .and(pack_watch.heading_for)
            .map_or(0, |band| band.0),
        // **WHAT THE SHELF COVERS, IN THE PANELS A WANT IS STATED IN** - one row per material a rung
        // counts by quality, on the build axis and on the upkeep axis (`LadderConfig::on_hand_for_want`).
        material_store_panels_build: counted_store_panels(
            &cohort.stores,
            craft_inputs.ladder,
            true,
        ),
        material_store_panels_upkeep: counted_store_panels(
            &cohort.stores,
            craft_inputs.ladder,
            false,
        ),
        store_rows,
        open_asks,
        // The minimal TOE — the three kits' remaining condition and the three tiers they resolve to
        // (resolved above, off the band's own wear).
        kit_item_conditions,
        kit_tiers,
        hunter_attack,
        hunt_carry_per_worker_biomass,
        forage_carry_per_worker_biomass,
        // **Which roster kit the HUNT tiers above are quoted at** — the party's own for an
        // expedition (a party has one kit, so it covers every tier on the row), the **hunt** job's
        // default for a resident band.
        //
        // **It deliberately does not answer for the other three tiers.** `forage_choice` /
        // `scout_choice` / `warrior_choice` above are *different* kits for a band, so pairing
        // `forage_carry_per_worker_biomass` with this id would quote a gathering rate against
        // `big_game` (no basket component at all) and pairing `warrior_attack` with it would read a
        // warrior's tier off the hunt kit's spears. A per-tier `*_kit_id` field was considered and
        // rejected: each of those defaults already rides the wire once as
        // `SubsistenceSnapshot::default_{forage,scout,warrior}_kit_id`, and the per-crew truth is the
        // assignment row's own `kit_id`, so a per-cohort copy would be a third home for a fact that
        // has two. The `.fbs` states the narrowed scope for readers.
        kit_id: hunt_choice.id().to_string(),
        // The two band-wide tiers the expanded roster added, each resolved above through its own
        // job's default (see `job_choice`).
        scout_vantage_range,
        warrior_attack,
        // **The two split floors, echoed off config.** The sheet composes its own forecast from
        // them (`sim_schema` → `founding_parent_min_workers` for why the verdict itself does not
        // cross), and `systems::fission::split_refusals` is the one rule set the command runs.
        founding_min_workers: expedition_levers.settle_min_founding_workers,
        founding_parent_min_workers: expedition_levers.settle_parent_min_workers,
        material_batches,
        bench: bench_state,
        craft_offers,
        equipment_batches,
        craft_suggestions,
        kit_needs,
        materials_free,
        // The two derived halves of the published triple; `working_age` above is the third.
        children_count: age_brackets.children,
        elders_count: age_brackets.elders,
        hunt_crews,
        // **The shipment a trade party is carrying** (appended last). Zero/empty for every other
        // mission, including a resident band — a band's own store is not a shipment.
        expedition_destination_band,
        expedition_destination_name,
        expedition_cargo_food,
        expedition_cargo_fodder,
        expedition_cargo_materials,
        // The food ledger's last two terms — read off the allocation, and `0.0` for a band that has none. **These answer "what has
        // crossed since the last published frame"**, the window the ledger identity closes over, and
        // they are cleared right after this capture (`systems::reset_transfer_ledger`).
        transfer_received: allocation
            .map(|a| a.last_food_transfers.received())
            .unwrap_or(0.0),
        transfer_sent: allocation
            .map(|a| a.last_food_transfers.sent())
            .unwrap_or(0.0),
        // **And these answer "what crossed on this turn"** — the same two facts as per-turn state on
        // the cohort, copied there by `systems::publish_turn_transfers` just before the turn's
        // capture. A recapture rebuilds this frame from live components *after* the pair above has
        // been cleared, so it is these that survive one and these a client renders. On a turn frame
        // the two pairs read the same number.
        transfer_received_turn: food_transfers.received(),
        transfer_sent_turn: food_transfers.sent(),
        // **How this band splits a maintenance pool it cannot stretch** — the player's own choice
        // (`docs/plan_standing_upkeep.md` §2.5), published as the token the command takes so the two
        // are one language. A band with no allocation states the default rather than an empty
        // string: *"the sim did not say"* is a frame nobody should have to interpret.
        upkeep_fund_mode: allocation
            .map(|a| a.upkeep_fund_mode)
            .unwrap_or_default()
            .as_str()
            .to_string(),
        // **THE BAND'S HAY LEDGER** — the fodder twins of `food_income` / `food_consumption` /
        // `turns_of_food` above, resolved here for the same reason they are: the client renders, it
        // does not sum. `fodder_need` is the roll-up the labor pass struck across every pen this
        // band keeps, `fodder_income` the raw harvest its Fields paid in, and the runway below is
        // the two against the store.
        fodder_need,
        fodder_income,
        turns_of_fodder,
        // **WHAT MOVED THE GOODS — the same crossing, told by link kind**, for both accounts and on
        // the per-turn basis the pair above is on. `local + route` is exactly `transfer_received` /
        // `transfer_sent`, in each direction, because every writer books through one ledger with no
        // third arm; a client renders these and needs no residual row.
        transfer_local_received_turn: food_transfers.local_received,
        transfer_local_sent_turn: food_transfers.local_sent,
        transfer_route_received_turn: food_transfers.route_received,
        transfer_route_sent_turn: food_transfers.route_sent,
        // The hay account's four, all four live: a shipment takes a `fodder` line, so a party really
        // does carry bales between camps and the `route` arm books a real crossing.
        fodder_transfer_local_received_turn: fodder_transfers.local_received,
        fodder_transfer_local_sent_turn: fodder_transfers.local_sent,
        fodder_transfer_route_received_turn: fodder_transfers.route_received,
        fodder_transfer_route_sent_turn: fodder_transfers.route_sent,
        // **THE STANDING MATERIAL BILL** — the two rates and the stock, on the hay ledger's own
        // rule: the sim sums it and the client renders. See `LaborAllocation::last_material_need`
        // for why a client cannot sum the need itself.
        material_upkeep_need: material_payoffs(
            &allocation
                .map(|a| a.last_material_need.clone())
                .unwrap_or_default(),
        ),
        // **WHAT ARRIVES** — this turn's credited take **plus the bench's own per-turn output**,
        // joined by [`LaborAllocation::material_income`] because `announce_material_shortfall` judges
        // this band against the same figure and the two must not be summed apart. On the shipped
        // roster the pen's `hurdles` have **no producer but a bench**, so a ledger without the bench
        // term would read `0` income forever for the one material a pen actually eats.
        material_upkeep_income: material_payoffs(
            &allocation
                .map(|a| a.material_income(&bench_material_rate))
                .unwrap_or_default(),
        ),
        // **THE STOCK ON THE SHELF**, summed over the band's batches — the total the two rates above
        // are read against. `material_batches` beside it carries the per-rating breakdown.
        material_store: cohort
            .stores
            .materials()
            .map(|(material, batches)| sim_runtime::MaterialPayoff {
                material_id: material.to_string(),
                amount: batches
                    .values()
                    .fold(crate::scalar::scalar_zero(), |total, batch| {
                        total + batch.amount
                    })
                    .to_f32(),
            })
            .collect(),
        // **THE BAND'S ROADWORK BILL** — the summed keeping of the roads under this band's own tile
        // (route arc rule 2), struck by `settle_bands_roadwork` off the same stamped basis the
        // per-road rows publish. **The sim sums it and a client must not**: route rows are
        // fog-filtered, so a road out of sight would silently drop out of a client-side total the
        // band certainly still owes. The shortfall is derived here from the pair, so the identity
        // `demand − supplied == shortfall` holds on this row exactly as it does on `RouteState`.
        roadwork_demand,
        roadwork_supplied,
        roadwork_shortfall: crate::intensification::upkeep_shortfall(
            roadwork_demand,
            roadwork_supplied,
        ),
        // **THE TWO POOLS' TABLES OF EQUIPMENT** (`docs/plan_pool_toe.md` §4, narrowed by
        // `docs/plan_site_crews.md` §4: Roadwork and Builders only) — what each pool's
        // own sites required this turn and what the band's settlement gave them, published **as the
        // turn settled it** off `LaborAllocation::last_pool_toe`.
        //
        // ⛔ **REPORTED, NOT RE-DERIVED.** The requirement follows from the hands the pool's split
        // put on each site at that site's own rung, and the fill from a band-wide settlement across
        // every pool at once — neither of which this capture holds the inputs for. A second
        // derivation here could disagree with the tools the turn's work was actually priced at,
        // which is the pool row's `kitId` defect one field over.
        //
        // **A row exists only where the pool required something**, which the sim decides: a pool
        // whose lines were all filled keeps them, and a reader tells *satisfied* from *not
        // applicable* by the row's presence.
        pool_toe: allocation
            .map(|alloc| {
                alloc
                    .last_pool_toe
                    .iter()
                    .map(|line| sim_schema::state::PoolToeLineState {
                        pool: line.pool.as_str().to_string(),
                        item_id: line.item.clone(),
                        required: line.required,
                        filled: line.filled,
                    })
                    .collect()
            })
            .unwrap_or_default(),
        // **WHAT EACH KEEPING POOL DID NOT USE** (issue #715) — published as the turn struck it off
        // `LaborAllocation::last_pool_crew`, the `pool_toe` twin one field over.
        //
        // ⛔ **REPORTED, NOT RE-DERIVED, and here that is the whole point.** The figure is
        // `systems::labor::pool_rates`' own — the hands the plan left standing *minus* the ones the
        // bare-hand top-up then put on sites still short. This capture holds neither the claim
        // lists nor the settled fills, so anything it worked out for itself would be a second
        // answer, and a client that worked it out would be wrong in exactly the cases the top-up
        // exists for.
        pool_crew: allocation
            .map(|alloc| {
                alloc
                    .last_pool_crew
                    .iter()
                    .map(|line| sim_schema::state::PoolCrewLineState {
                        pool: line.pool.as_str().to_string(),
                        idle_keepers: line.idle_keepers,
                        // ⛔ **THE HEAD COUNT THE TURN STRUCK IT AGAINST, OFF THE SAME LINE** —
                        // never `allocation.workers_on(..)`, which a command may already have
                        // moved. Publishing this capture's head count beside a settled idle figure
                        // would leave a reader projecting a pending edit with a difference of zero
                        // and no way to see the edit at all.
                        keepers: line.keepers,
                    })
                    .collect()
            })
            .unwrap_or_default(),
        // **WHAT CROSSED THIS BAND'S STORE, BY CAUSE** — off the per-turn twin on the cohort, never
        // the accumulator, for the reason the eight ledger arms above are: a recapture runs after
        // the accumulator has reset and must not blank the rows.
        transfer_crossings: cohort
            .last_turn_transfer_crossings
            .iter()
            .map(|crossing| transfer_crossing_state(crossing, craft_inputs.materials, band_names))
            .collect(),
        // **THIS BAND'S OWN SUPPLY LINKS (`pooling_links`, the name kept from the retired pooling) AND ITS
        // NETWORK'S SPAN** — read off the per-turn membership the link pass wrote, which a recapture re-reads unchanged.
        pooling_links: supply_membership
            .pooling_links_of(entity)
            .iter()
            .map(|link| sim_schema::state::PoolingLinkState {
                band_id: link.band.0,
                distance_tiles: link.distance_tiles,
                // `""` where the run has no kept road on some tile — the wire's "no rung" reading.
                rung_id: link.rung.map(|rung| rung.wire_key()).unwrap_or_default(),
            })
            .collect(),
        supply_network_span_tiles: supply_membership.span_tiles_of(entity),
        food_need: cohort.last_food_need,
        // Never negative: eaten is `min(need, larder)`, so this is the part of the meal the larder
        // could not cover.
        food_shortfall: (cohort.last_food_need - cohort.last_food_consumption).max(0.0),
        // The count, not the identities: what a band's lines ARE matters only to the sim's own
        // set operations (contact merge, the split partition); a reader wants how many.
        // A set minted from a `u16` count and only ever partitioned cannot outgrow `u32`.
        founding_lines: cohort.founding_lines.len() as u32,
        // The fourth fertility factor and the breeding population it was resolved for (#688) —
        // read off the cohort as the other three factors are, never re-derived at capture.
        fertility_ceiling: cohort.last_fertility_factors.ceiling.raw(),
        breeding_population: cohort.last_breeding.headcount,
        breeding_ceiling: cohort.last_breeding.ceiling,
        breeding_members: cohort
            .last_breeding
            .members
            .iter()
            .map(|member| BreedingMemberState {
                band_id: member.band,
                lines: member.lines,
                people: member.people,
                fading: member.fading,
            })
            .collect(),
        breeding_peoples: cohort
            .last_breeding
            .peoples
            .iter()
            .map(|people| BreedingPeopleState {
                faction: people.faction,
                lines: people.lines,
                fading: people.fading,
            })
            .collect(),
        // **The idle hands next turn's muster takes** (#798) — the idle share of the need row's crew.
        idle_mustered: muster_plan.as_ref().map_or(0, |plan| plan.from_idle),
        spoil_ahead: spoilage.spoil_ahead,
        storage_saves: spoilage.storage_saves,
        storage_build_min_saved: spoilage.storage_build_min_saved,
        storehouse_build_min_saved: spoilage.storehouse_build_min_saved,
        open_stores,
        fetch_room,
        held_stores: spoilage.held_stores,
        chief_proposals,
        tribe_settlement_stage,
        hunt_meals: crate::hunt_by_need::meals_by_class(
            cohort,
            allocation,
            demographics,
            &held_preservation,
            expedition.is_some(),
        )
        .into_iter()
        .map(|(keeping, food)| sim_schema::KeepingMealState { keeping, food })
        .collect(),
        // **What rotted this turn** (#706) — the ledger identity's `spoiled` term, set by the larder
        // rot and added to by any caravan pack's transit rot.
        food_spoiled: cohort.last_food_spoiled,
        // **The pit is the band's second larder** (#709): the identity's two store terms, and the
        // food in the stores it owns within reach (the part of its runway and reserve that is not
        // in the larder).
        food_into_store: cohort.last_food_into_store,
        food_miscounted: cohort.last_food_miscounted,
        food_from_store: cohort.last_food_from_store,
        food_in_stores_in_reach: reachable_stores.total().to_f32(),
        // **The band's stood-down parties, walking home** (#706) — read off the allocation, since
        // they outlive the rows that posted them.
        homeward_workers: homeward_totals.workers,
        homeward_food: homeward_totals.food,
        homeward_food_spoils: homeward
            .iter()
            .map(|walk| walk.food_that_rots(&demographics.keeping))
            .sum(),
        homeward_next_load_in: homeward
            .iter()
            .filter(|walk| walk.cargo > crate::work_party::NOTHING_CARRIED)
            .map(|walk| walk.turns_left)
            .min()
            .unwrap_or(crate::work_party::NO_LOAD_ON_THE_ROAD),
        homeward_all_home_in: homeward_totals.all_home_in,
        move_ferry_reach_tiles: expedition_levers.move_ferry_reach_tiles,
        comm_range_tiles: expedition_levers.comm_range_tiles,
        // **The band's leader and the practice toward one** (`crate::leadership`). The kind is the
        // wire code; a council publishes its speaker's name like a chief does.
        leader_name: leadership
            .and_then(|l| l.leader.as_ref())
            .map(|leader| leader.name.clone())
            .unwrap_or_default(),
        leader_kind: leadership
            .and_then(|l| l.leader.as_ref())
            .map_or(crate::leadership::LEADER_KIND_NONE, |leader| {
                leader.kind.wire_code()
            }),
        leadership_practice: leadership.map_or(0.0, |l| l.practice() as f32),
        leadership_threshold,
        leadership_from_builds: leadership.map_or(0.0, |l| l.from_builds as f32),
        leadership_from_splits: leadership.map_or(0.0, |l| l.from_splits as f32),
        leadership_from_herd: leadership.map_or(0.0, |l| l.from_herd as f32),
        leadership_from_stages: leadership.map_or(0.0, |l| l.from_stages as f32),
        leadership_from_tribe: leadership.map_or(0.0, |l| l.from_tribe as f32),
        // The treaty terms an envoy party will post on arrival; empty on every other row.
        envoy_terms: match expedition.and_then(|exp| exp.mission.shipment_terms()) {
            Some(crate::components::ShipmentTerms::Envoy {
                errand: crate::warn_dealings::EnvoyErrand::Treaty(proposed),
                ..
            }) => crate::snapshot::treaties::terms_state(proposed),
            _ => Default::default(),
        },
        // **The long-move forecast is the shed the move would run**, from the same function — no
        // client mirror. A detached party keeps its own rules, so it forecasts nothing.
        long_move_leaves_food: (long_move.food.to_f32() - long_move_cache.food()).max(0.0),
        long_move_leaves_items: long_move
            .item_units()
            .saturating_sub(long_move_cache.item_units()),
        long_move_leaves_materials: (long_move.material_units().to_f32()
            - long_move_cache.material_units())
        .max(0.0),
        goods_weathering,
        long_move_stores_food: long_move_cache.food(),
        long_move_stores_items: long_move_cache.item_units(),
        long_move_stores_materials: long_move_cache.material_units(),
        food_left_behind: allocation.map_or(0.0, |allocation| allocation.last_food_left_behind),
        // **THE BAND'S STANDING TOWARD ITS PEOPLE'S HEART** (#284) — read off the checkpointed
        // ledger the independence pass rebuilt, never re-derived here: the heart is a computation
        // over every band of the people, and a second copy of it would be a second answer.
        // A band no turn has judged (a fresh world's opening frame; a detached party, never a member
        // of a heart) publishes NO reading: not cut off, no bond, `NO_HEART_CONTACT`.
        cut_off: heart.is_some_and(|reading| reading.cut_off),
        heart_bond: heart
            .map_or(crate::connections::NO_TIE, |reading| reading.bond)
            .to_f32(),
        heart_last_contact_turn: heart
            .and_then(|reading| reading.last_contact_turn)
            .map_or(sim_schema::state::NO_HEART_CONTACT, |turn| turn as i64),
        independence_grievance_threshold: wellbeing.independence.grievance_threshold,
        culture_pressures,
        band_orders,
        band_improvements,
        tribe_threshold: tribe.as_ref().map_or(0.0, |t| t.threshold),
        tribe_weights: tribe.as_ref().map(|t| t.weights).unwrap_or_default(),
        tribe_pairs: tribe.map(|t| t.pairs).unwrap_or_default(),
        tribe_name: tribe_membership
            .as_ref()
            .map(|t| t.name.clone())
            .unwrap_or_default(),
        tribe_leader_name: tribe_membership
            .as_ref()
            .map(|t| t.leader_name.clone())
            .unwrap_or_default(),
        tribe_leader_kind: tribe_membership
            .as_ref()
            .map_or(sim_schema::TRIBE_LEADER_NONE, |t| t.leader_kind),
        leader_reach: reach.leader_reach,
        leader_load: reach.leader_load,
        tribe_leader_reach: reach.tribe_leader_reach,
        tribe_leader_load: reach.tribe_leader_load,
        orders_carried_out: reach.orders_carried_out,
        leader_orders_carried_out: reach.leader_orders_carried_out,
        tribe_levy_ceiling: tribe_membership
            .as_ref()
            .map_or(sim_schema::TRIBE_LEVY_NOT_IN_A_TRIBE, |t| t.levy_ceiling),
        tribe_scouting_range: tribe_membership.as_ref().map_or(0, |t| t.scouting_range),
        tribe_works: tribe_membership
            .as_ref()
            .map(|t| t.works.clone())
            .unwrap_or_default(),
        tribe_id: tribe_membership.as_ref().map_or(0, |t| t.id),
        leader_id: leadership
            .and_then(|l| l.leader.as_ref())
            .map_or(0, |leader| leader.id.0),
        leaders_earned: leadership.map_or(0, |l| l.ever_earned()),
        tribe_leader_id: tribe_membership.as_ref().map_or(0, |t| t.leader_id),
        tribe_leader_acting: tribe_membership.as_ref().is_some_and(|t| t.leader_acting),
        tribe_leader_acting_turns_left: tribe_membership
            .as_ref()
            .map_or(0, |t| t.acting_turns_left),
        tribe_leadership_practice: tribe_membership.as_ref().map_or(0.0, |t| t.practice),
        tribe_leadership_threshold: tribe_membership.as_ref().map_or(0.0, |t| t.threshold),
        leader_banks: leader_bank_states(&leader_banks),
        leader_help: leadership.map_or_else(Vec::new, leader_help_states),
        tribe_leader_banks: tribe_membership
            .as_ref()
            .map(|t| leader_bank_states(&t.banks))
            .unwrap_or_default(),
        tribe_member_bands: tribe_membership
            .as_ref()
            .map(|t| t.member_bands.clone())
            .unwrap_or_default(),
        tribe_proposal: tribe_membership
            .as_ref()
            .map(|t| t.proposal.clone())
            .unwrap_or_default(),
        tribe_member_names: tribe_membership.map(|t| t.member_names).unwrap_or_default(),
        city_id: city.as_ref().map_or(0, |c| c.id),
        city_name: city.as_ref().map(|c| c.name.clone()).unwrap_or_default(),
        city_ward_bands: city
            .as_ref()
            .map(|c| c.ward_bands.clone())
            .unwrap_or_default(),
        city_ward_names: city
            .as_ref()
            .map(|c| c.ward_names.clone())
            .unwrap_or_default(),
        city_mayor_name: city
            .as_ref()
            .map(|c| c.mayor_name.clone())
            .unwrap_or_default(),
        city_mayor_kind: city
            .as_ref()
            .map_or(sim_schema::CITY_LEADER_NONE, |c| c.mayor_kind),
        city_stage,
        city_failing_turns: city.as_ref().map_or(0, |c| c.failing_turns),
        city_grace_turns: city.as_ref().map_or(0, |c| c.grace_turns),
        city_short_of: city.as_ref().map_or(0, |c| c.short_of),
        city_join_turns: city_join.as_ref().map_or(0, |j| j.turns),
        city_join_target_name: city_join
            .as_ref()
            .map(|j| j.target_name.clone())
            .unwrap_or_default(),
        city_join_turns_left: city_join.as_ref().map_or(0, |j| j.turns_left),
        settlement_progress,
        city_join_offer: city_join.as_ref().is_some_and(|j| j.offer),
        city_join_target: city_join.as_ref().map_or(0, |j| j.target),
        ward_focus: city
            .as_ref()
            .map_or(sim_schema::WARD_FOCUS_NONE, |c| c.focus),
        militia: warrior_card.as_ref().map_or(0, |(alloc, _)| alloc.militia),
        stationed_soldiers: garrison.as_ref().map_or(0, |force| force.warriors as u32),
        levied_soldiers: warrior_card.as_ref().map_or(0, |(alloc, _)| {
            alloc
                .workers_on(&crate::components::LaborTarget::Warrior)
                .saturating_sub(hq.total())
        }),
        levy_government,
        army_toe: warrior_card
            .as_ref()
            .map(|(_, card)| card.army_toe.clone())
            .unwrap_or_default(),
        militia_toe: warrior_card
            .as_ref()
            .map(|(_, card)| card.militia_toe.clone())
            .unwrap_or_default(),
        armed_count: warrior_card
            .as_ref()
            .map_or(0.0, |(_, card)| card.armed_count),
        armed_short: warrior_card
            .as_ref()
            .map_or(0.0, |(_, card)| card.armed_short),
        militia_short: warrior_card
            .as_ref()
            .map_or(0.0, |(_, card)| card.militia_short),
        army_skill: warrior_card
            .as_ref()
            .map_or(0.0, |(alloc, _)| alloc.skill.army),
        army_skill_tier: warrior_card
            .as_ref()
            .map(|(alloc, _)| {
                crate::battle::SkillTier::of(alloc.skill.army, kit_levers.battle).word()
            })
            .unwrap_or_default()
            .to_string(),
        militia_skill: warrior_card
            .as_ref()
            .map_or(0.0, |(alloc, _)| alloc.skill.militia),
        militia_skill_tier: warrior_card
            .as_ref()
            .map(|(alloc, _)| {
                crate::battle::SkillTier::of(alloc.skill.militia, kit_levers.battle).word()
            })
            .unwrap_or_default()
            .to_string(),
        wounded: crate::wounds::whole_people(cohort.wounds.wounded()),
        unfit_to_fight: cohort.wounds.unfit_to_fight,
        unable_to_work: cohort.wounds.unable_to_work,
        expedition_follow_unit: expedition
            .and_then(|exp| exp.scout_pack.follow)
            .map_or(0, |follow| follow.unit.0),
        war_party_max: warrior_card.as_ref().map_or(0, |(alloc, _)| {
            crate::army::march::war_party_limit_of(alloc, cohort).max()
        }),
        camp_strength,
        guard_strength,
        spare_workers: warrior_card.as_ref().map_or(0, |(alloc, _)| {
            crate::army::march::war_party_limit_of(alloc, cohort).spare
        }),
        has_last_battle: own_battle.is_some(),
        last_battle_id: own_battle.map_or(0, |b| wire_u32(b.battle)),
        last_battle_turn: own_battle.map_or(0, |b| wire_u32(b.turn)),
        last_battle_killed: own_battle.map_or(0, |b| b.killed),
        last_battle_wounded: own_battle.map_or(0, |b| b.wounded),
        last_battle_militia_killed: own_battle.map_or(0, |b| b.militia_killed),
        last_battle_militia_wounded: own_battle.map_or(0, |b| b.militia_wounded),
        last_battle_heal_turn: own_battle.map_or(0, |b| wire_u32(b.heal_turn)),
        militia_can_answer: warrior_card
            .as_ref()
            .map_or(0, |(_, card)| card.militia_called as u32),
        culture_traits,
        culture_ancestor_pull,
        culture_drift_source_band: culture_drift.map_or(0, |pull| pull.source),
        culture_drift_axis: culture_drift.map_or(0, |pull| pull.axis as u8),
        culture_drift_delta: culture_drift.map_or(0.0, |pull| pull.delta.to_f32()),
        culture_break_away_risk,
    }
}

/// A tick on the wire's `uint` (saturating: a game does not run 4 billion turns).
fn wire_u32(value: u64) -> u32 {
    u32::try_from(value).unwrap_or(u32::MAX)
}

/// **One crossing as the wire carries it** — the codes off the enums' own `wire_code`, a material's
/// reading in the `MaterialBatchState.readings` shape (declared axis order, exact value and band
/// name), and the counterparty's name resolved off the capture's lookup.
fn transfer_crossing_state(
    crossing: &crate::components::TransferCrossing,
    materials: &crate::materials_config::MaterialsConfig,
    band_names: &BandNameLookup,
) -> sim_schema::state::TransferCrossingState {
    let counterparty = crossing.counterparty;
    sim_schema::state::TransferCrossingState {
        commodity: crossing.commodity.clone(),
        // **In the material's DECLARED axis order** — `material_batches`' rule. Food and fodder carry
        // no reading, and a material the table does not know publishes none rather than a guess.
        readings: materials
            .material(&crossing.commodity)
            .filter(|_| !crossing.readings.is_empty())
            .map(|def| def.characteristics.as_slice())
            .unwrap_or_default()
            .iter()
            .map(|axis| {
                let value = crossing.readings.get(axis).copied().unwrap_or_default();
                sim_schema::state::CharacteristicReadingState {
                    axis: axis.clone(),
                    value,
                    band_name: materials
                        .band_name(materials.band_index(value))
                        .unwrap_or_default()
                        .to_string(),
                }
            })
            .collect(),
        direction: crossing.direction.wire_code(),
        link: crossing.link.wire_code(),
        cause: crossing.cause.wire_code(),
        counterparty_band_id: counterparty.map(|other| other.band.0).unwrap_or_default(),
        counterparty_name: counterparty
            .and_then(|other| band_names.get(&other.band))
            .cloned()
            .unwrap_or_default(),
        counterparty_faction: counterparty
            .map(|other| other.faction.0)
            .unwrap_or_default(),
        party_id: crossing.party.map(|party| party.0).unwrap_or_default(),
        amount: crossing.amount,
        has_store: crossing.store.is_some(),
        store_x: crossing.store.map_or(0, |(x, _)| x),
        store_y: crossing.store.map_or(0, |(_, y)| y),
    }
}

/// **A PER-GOOD LEDGER AS THE WIRE CARRIES IT** — a `BTreeMap` in id order, dropped where it holds
/// nothing, because **empty means "no row" and never "zero of something"** (the `MaterialPayoff`
/// contract every such list on this wire follows).
/// **THE STORE'S COUNTED MATERIALS IN PANELS** - a row for each material the ladder counts by quality
/// on the given side, at what the store covers there ([`crate::intensification::LadderConfig::on_hand_for_want`]).
/// A material nothing counts has no row, and a held-nothing one has none either.
fn counted_store_panels(
    store: &crate::components::LocalStore,
    ladder: &crate::intensification::LadderConfig,
    build: bool,
) -> Vec<sim_runtime::MaterialPayoff> {
    store
        .materials()
        .filter(|(material, _)| {
            if build {
                ladder.build_count_axis_of(material).is_some()
            } else {
                ladder.upkeep_count_axis_of(material).is_some()
            }
        })
        .map(|(material, _)| sim_runtime::MaterialPayoff {
            material_id: material.to_string(),
            amount: ladder.on_hand_for_want(store, material, build),
        })
        .filter(|row| row.amount > 0.0)
        .collect()
}

fn material_payoffs(ledger: &BTreeMap<String, f32>) -> Vec<sim_runtime::MaterialPayoff> {
    ledger
        .iter()
        .filter(|(_, amount)| **amount > 0.0)
        .map(|(material_id, amount)| sim_runtime::MaterialPayoff {
            material_id: material_id.clone(),
            amount: *amount,
        })
        .collect()
}

pub(crate) fn generation_state(profile: &GenerationProfile) -> GenerationState {
    let [knowledge, trust, equity, agency] = profile.bias.to_scaled();
    GenerationState {
        id: profile.id,
        name: profile.name.clone(),
        bias_knowledge: knowledge,
        bias_trust: trust,
        bias_equity: equity,
        bias_agency: agency,
    }
}

/// **A cohort's age brackets as WHOLE PEOPLE** — the only reading of them that crosses the wire.
///
/// The sim keeps the brackets in fixed point because the fraction is a *growth accumulator*: a slow
/// birth rate has to be able to add a tenth of a person a turn without rounding to nothing. That
/// fraction is not a fact about people, and it has exactly one correct resolution into people —
/// this one. Publishing the raw Scalars let a client invent a second: a band of 16.6 working-age
/// people rendered "17" in the PEOPLE bar beside "0 idle of 16" in the WORKFORCE header, the same
/// frame, off the same band.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub(crate) struct WholeAgeBrackets {
    pub(crate) children: u32,
    /// The floored assignable pool — the *same* number `idle of N` counts against, never a
    /// separately rounded twin of it.
    pub(crate) working: u32,
    pub(crate) elders: u32,
}

impl WholeAgeBrackets {
    /// **The head-count the triple sits under, and the published `size`.** A total that is anything
    /// but the sum of its parts is the bug this whole derivation exists to prevent.
    pub(crate) fn head_count(self) -> u32 {
        self.children + self.working + self.elders
    }

    /// Add another cohort's triple in — the faction roll-up is a sum of *band* answers, so the
    /// faction page cannot disagree with the bands it aggregates.
    fn add(&mut self, other: Self) {
        self.children = self.children.saturating_add(other.children);
        self.working = self.working.saturating_add(other.working);
        self.elders = self.elders.saturating_add(other.elders);
    }
}

/// Round-half bias for an integer division: adding half the divisor to the numerator before
/// dividing rounds to nearest instead of truncating.
const ROUND_HALF_DIVISOR: i128 = 2;

/// **Resolve one cohort's fractional brackets into whole people** — the one arithmetic the band
/// panel and the faction roll-up both go through.
///
/// - `working_whole` is the *floored* `available_workers` (`BandWorkforce::pool`), the exact count
///   every command clamps against, so the published workers and the staffable workers are one
///   number. It is clamped to `head_count` belt-and-braces: `floor(working) ≤ round(total)` holds
///   for any brackets, so the clamp is inert today and only stops a future skew going negative.
/// - Dependents are what is left of the head-count, split between children and elders in proportion
///   to their fixed-point masses — round-half on children, elders taking the remainder, so the two
///   sum to the dependents *exactly* rather than each rounding on its own.
/// - **No dependent mass means no dependents.** With `children == elders == 0` and `working == 16.6`
///   the cached `size` is 17 while the workers floor to 16, and the leftover person is a rounding
///   artefact of the accumulator, not a person: putting them in `elders` invented an elder the sim
///   has no record of. The triple therefore reports `working` alone, and
///   [`WholeAgeBrackets::head_count`] makes
///   the published size agree.
pub(crate) fn whole_age_brackets(
    head_count: u32,
    working_whole: u32,
    children_mass: i128,
    elders_mass: i128,
) -> WholeAgeBrackets {
    let working = working_whole.min(head_count);
    let dependents = i128::from(head_count - working);
    let children_mass = children_mass.max(0);
    let elders_mass = elders_mass.max(0);
    let dependent_mass = children_mass + elders_mass;
    if dependent_mass == 0 {
        return WholeAgeBrackets {
            children: 0,
            working,
            elders: 0,
        };
    }
    // i128 keeps the mass × head-count product overflow-free.
    let children =
        (dependents * children_mass + dependent_mass / ROUND_HALF_DIVISOR) / dependent_mass;
    WholeAgeBrackets {
        children: children as u32,
        working,
        elders: (dependents - children) as u32,
    }
}

/// Aggregate the per-cohort age brackets into a per-faction age structure for the HUD readout.
///
/// **It sums the bands' own published whole people** ([`whole_age_brackets`], resolved once per band
/// in [`population_state`]) rather than re-deriving anything from the fixed-point masses. One
/// derivation, so the faction page and the sum of the band panels agree by construction instead of
/// by two roundings happening to land together.
pub(crate) fn snapshot_demographics(
    cohorts: &[PopulationCohortState],
) -> Vec<SchemaPopulationDemographicsState> {
    let mut by_faction: std::collections::BTreeMap<u32, WholeAgeBrackets> =
        std::collections::BTreeMap::new();
    for cohort in cohorts {
        by_faction
            .entry(cohort.faction)
            .or_default()
            .add(WholeAgeBrackets {
                children: cohort.children_count,
                working: cohort.working_age,
                elders: cohort.elders_count,
            });
    }
    by_faction
        .into_iter()
        .map(|(faction, brackets)| SchemaPopulationDemographicsState {
            faction,
            children: brackets.children,
            working: brackets.working,
            elders: brackets.elders,
        })
        .collect()
}

/// The wire rows for `band`'s work-kit wants (its own window's, or a take's parent's), read off the
/// derived `WorkKitWants` store.
fn work_kit_want_states(
    work_wants: Option<&crate::staffing::WorkKitWants>,
    band: BandId,
) -> Vec<sim_schema::state::WorkKitWantState> {
    work_wants
        .map(|wants| wants.of(band))
        .unwrap_or_default()
        .iter()
        .map(|want| sim_schema::state::WorkKitWantState {
            kit: want.kit.clone(),
            count: want.count,
            priority: match want.priority {
                crate::components::SourcePriority::High => {
                    sim_schema::state::SourcePriorityState::High
                }
                crate::components::SourcePriority::Normal => {
                    sim_schema::state::SourcePriorityState::Normal
                }
                crate::components::SourcePriority::Low => {
                    sim_schema::state::SourcePriorityState::Low
                }
            },
        })
        .collect()
}

/// **Every open outfitting window, resolved once for the whole capture**, keyed by band id.
///
/// It is resolved here rather than per band because **a take's cap is a fact about its PARENT's
/// ledger**: a per-band pass would look the same parent up once per splinter, and the cap has to be
/// the parent's holdings *plus this take's standing units* — the bookkeeping the sim owns and a
/// client cannot invert a ledger back to.
///
/// A band with no window, or a closed one, gets no entry: absent is what a closed window reads as.
pub(crate) fn band_loadout_windows<'a>(
    windows: &crate::starting_loadout::StartingLoadout,
    work_wants: Option<&crate::staffing::WorkKitWants>,
    equipment_config: &crate::equipment_config::EquipmentConfig,
    carry: &crate::carry::CarryConfig,
    bands: impl Iterator<
        Item = (
            Entity,
            BandId,
            Option<&'a BandEquipment>,
            &'a PopulationCohort,
        ),
    >,
    // Every detached party, as `(its home band's entity, its cohort)` — counted into the home band's
    // window (`starting_loadout::WindowPeople`).
    parties: impl Iterator<Item = (Entity, &'a PopulationCohort)>,
) -> std::collections::HashMap<u64, BandLoadoutWindowState> {
    let bands: Vec<(Entity, BandId, Option<&BandEquipment>, &PopulationCohort)> = bands.collect();
    let mut people: std::collections::HashMap<Entity, crate::starting_loadout::WindowPeople> =
        bands
            .iter()
            .map(|(entity, _, _, cohort)| {
                (
                    *entity,
                    crate::starting_loadout::WindowPeople::of_band(cohort, carry),
                )
            })
            .collect();
    for (home, party) in parties {
        if let Some(home_people) = people.get_mut(&home) {
            *home_people = home_people.with_party(party, carry);
        }
    }
    let people: std::collections::HashMap<u64, crate::starting_loadout::WindowPeople> = bands
        .iter()
        .filter_map(|(entity, band, _, _)| people.get(entity).map(|people| (band.0, *people)))
        .collect();
    let bands: std::collections::HashMap<u64, (Option<&BandEquipment>, &PopulationCohort)> = bands
        .into_iter()
        .map(|(_, band, equipment, cohort)| (band.0, (equipment, cohort)))
        .collect();
    let held: std::collections::HashMap<u64, (Option<&BandEquipment>, &LocalStore)> = bands
        .iter()
        .map(|(band, (equipment, cohort))| (*band, (*equipment, &cohort.stores)))
        .collect();
    windows
        .iter()
        .filter(|(_, window)| window.open)
        .map(|(band, window)| {
            let kits = window
                .kits
                .iter()
                .map(|row| OpeningKitDefaultState {
                    kit_id: row.kit_id.clone(),
                    count: row.count,
                })
                .collect();
            let materials = window
                .materials
                .iter()
                .map(|row| OpeningMaterialDefaultState {
                    material_id: row.material_id.clone(),
                    units: row.units,
                })
                .collect();
            // The band's people for its window — its detached parties counted back in.
            let window_people = people.get(&band.0);
            // A splinter's food yields to its goods: the most it may take, and what it holds. A
            // fixed larder counts against the carry as it stands, its parties' provisions included.
            let (food_share, food_carried) = match &window.dowry {
                Some(dowry) => (
                    dowry.share_mass(carry).to_f32(),
                    dowry.carried_mass(carry).to_f32(),
                ),
                None => {
                    let larder = window_people.map_or(0.0, |people| people.larder_mass.to_f32());
                    (larder, larder)
                }
            };
            let mut state = BandLoadoutWindowState {
                open: true,
                kits,
                materials,
                // The band's whole carry, goods and food together — the live carry of its people
                // (its detached parties included) when the window struck none.
                //
                // A FIXED-larder GRANT is not a carry: it publishes `goods allowance + food held`,
                // so the goods room every reader takes (`carryCapacity − foodCarried`) is the
                // opening allowance. A splinter publishes its true carry (its goods may use all
                // of it, food yields), matching `OverCarry` exactly.
                goods_allowance: window_people
                    .map_or(0.0, |people| window.goods_allowance(people, carry).to_f32()),
                carry_capacity: window_people.map_or_else(
                    || window.supply.struck_carry().unwrap_or_default().to_f32(),
                    |people| match window.supply {
                        crate::starting_loadout::LoadoutSupply::Grant { .. }
                            if window.food_is_fixed() =>
                        {
                            window.goods_allowance(people, carry).to_f32() + food_carried
                        }
                        _ => window.carry(people, carry).to_f32(),
                    },
                ),
                food_share,
                food_carried,
                food_fixed: window.food_is_fixed(),
                work_kit_wants: work_kit_want_states(work_wants, band),
                ..BandLoadoutWindowState::default()
            };
            match &window.supply {
                crate::starting_loadout::LoadoutSupply::Grant { .. } => {}
                crate::starting_loadout::LoadoutSupply::Parent {
                    parent,
                    items,
                    materials,
                    ..
                } => {
                    state.parent_band_id = parent.0;
                    state.parent_work_kit_wants = work_kit_want_states(work_wants, *parent);
                    let (parent_equipment, parent_store) = held
                        .get(&parent.0)
                        .copied()
                        .unwrap_or((None, EMPTY_PARENT_STORE.get_or_init(LocalStore::new)));
                    // Every item either side names: what the parent still holds, and what this take
                    // has already moved off it — **restricted to items some kit carries**.
                    //
                    // ⛔ **A BENCH TOOL IS NOT TAKEABLE, so it must not be published as a cap.** The
                    // picker is kit-denominated, and `bone_awl` / `loom` / `tanning_frame` are used
                    // by no kit (`EquipmentConfig::item_is_kit_carried`) — shop equipment stays with
                    // the workshop. A row for one would tell a client it could be claimed and there
                    // is no order that claims it.
                    let mut item_ids: std::collections::BTreeSet<&str> =
                        items.keys().map(String::as_str).collect();
                    if let Some(ledger) = parent_equipment {
                        item_ids.extend(ledger.batches().map(|(item, _)| item));
                    }
                    item_ids.retain(|item| equipment_config.item_is_kit_carried(item));
                    state.parent_item_supply = item_ids
                        .into_iter()
                        .map(|item| BandLoadoutSupplyRowState {
                            id: item.to_string(),
                            units: parent_equipment
                                .map(|ledger| ledger.count_of(item))
                                .unwrap_or(0)
                                .saturating_add(items.get(item).copied().unwrap_or(0)),
                        })
                        .filter(|row| row.units > 0)
                        .collect();
                    let mut material_ids: std::collections::BTreeSet<&str> =
                        materials.keys().map(String::as_str).collect();
                    material_ids.extend(parent_store.materials().map(|(id, _)| id));
                    state.parent_material_supply = material_ids
                        .into_iter()
                        .map(|material| {
                            let standing = materials
                                .get(material)
                                .copied()
                                .unwrap_or_else(crate::scalar::scalar_zero);
                            let available = parent_store.material_total(material) + standing;
                            BandLoadoutSupplyRowState {
                                id: material.to_string(),
                                // Floored, because whole units are the currency the command spends
                                // — and floored in **fixed point**, not through `f32`: past 1023
                                // whole units the conversion is no longer exact, so roughly one
                                // count in four would round just under its boundary and publish a
                                // cap one unit below what the server will actually honour.
                                units: available.raw().max(0).div_euclid(Scalar::SCALE) as u32,
                            }
                        })
                        .filter(|row| row.units > 0)
                        .collect();
                }
            }
            (band.0, state)
        })
        .collect()
}

/// The store a take reads when its parent has vanished from the capture's own query — an empty one,
/// so the cap falls back to *"nothing left to give"* rather than to a panic. A `OnceLock` because it
/// is a constant with a non-`const` constructor.
static EMPTY_PARENT_STORE: std::sync::OnceLock<LocalStore> = std::sync::OnceLock::new();

/// **The wild packs a band's people sees near the band's camp** (Predators Phase 4): how many sighted
/// packs stand within `predators.pursuit_radius` of this camp (so a far scout's sighting never lights
/// an unrelated camp), whether one of them has set off for this very camp, and which other camp of
/// theirs the nearest of the rest has set off for.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub(crate) struct PackWatch {
    pub(crate) packs_in_sight: u32,
    pub(crate) closing: bool,
    pub(crate) heading_for: Option<crate::components::BandId>,
}

impl PackWatch {
    /// The pair for the band `band` of `people` standing at `camp`, off the people's sighted packs.
    pub(crate) fn of(
        sighted: Option<&crate::army::pack_sighting::SightedPacks>,
        people: crate::orders::FactionId,
        band: Option<crate::components::BandId>,
        camp: Option<UVec2>,
        pursuit_radius: u32,
        width: u32,
        wrap: bool,
    ) -> Self {
        let (Some(sighted), Some(camp)) = (sighted, camp) else {
            return Self::default();
        };
        let mut watch = Self::default();
        let mut nearest_elsewhere = u32::MAX;
        for (_, pack) in sighted.of_people(people) {
            let distance = crate::grid_utils::hex_distance_wrapped(pack.tile, camp, width, wrap);
            if distance <= pursuit_radius {
                watch.packs_in_sight += 1;
                if pack.closing_band.is_some()
                    && pack.closing_band != band
                    && distance < nearest_elsewhere
                {
                    nearest_elsewhere = distance;
                    watch.heading_for = pack.closing_band;
                }
            }
            if band.is_some() && pack.closing_band == band {
                watch.closing = true;
            }
        }
        watch
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::expedition_config::ExpeditionConfig;

    // Test-only since the restore path that shared them was deleted.
    use crate::components::{
        ExpeditionPhase, FertilityFactors, LocalStore, MoraleCause, MoraleContributions,
        SourcePriority,
    };
    use crate::scalar::{scalar_from_f32, scalar_one, scalar_zero};

    /// Enough larder that the runway is decided by the flows, not by an empty cupboard.
    const TEST_LARDER: f32 = 40.0;
    /// `f32` sums of `Scalar`-quantized values — a few ULPs of slack, no more.
    const EPSILON: f32 = 1e-4;

    /// The TOE levers, resolved off the builtins. The `EquipmentConfig` is parked in a `OnceLock` so
    /// the returned borrow is `'static` — the fixtures pass `&kit_levers()` as a temporary.
    fn kit_levers() -> BandKitLevers<'static> {
        static EQUIPMENT: std::sync::OnceLock<
            std::sync::Arc<crate::equipment_config::EquipmentConfig>,
        > = std::sync::OnceLock::new();
        let config = EQUIPMENT.get_or_init(crate::equipment_config::EquipmentConfig::builtin);
        static COMBAT: std::sync::OnceLock<std::sync::Arc<crate::combat_config::CombatConfig>> =
            std::sync::OnceLock::new();
        let combat = COMBAT.get_or_init(crate::combat_config::CombatConfig::builtin);
        BandKitLevers {
            config,
            battle: &combat.battle,
            person_intrinsic: crate::creatures_config::CreaturesConfig::builtin().person(),
            carry: crate::carry::builtin_carry(),
            baseline_gather_rate: crate::labor_config::LaborConfig::builtin()
                .forage
                .per_worker_biomass_capacity,
            equipped_vantage_range: crate::labor_config::LaborConfig::builtin()
                .scout
                .vantage_range as f32,
            scouting_range_max: crate::labor_config::LaborConfig::builtin()
                .scout
                .range_past_local_max,
            equipped_expedition_sight_range: crate::expedition_config::ExpeditionConfig::builtin()
                .observe_sight_range as f32,
            tuning: combat.tuning(),
        }
    }

    /// The expedition levers, resolved off the builtins. The `ExpeditionConfig` is parked in a
    /// `OnceLock` so the returned borrow is `'static` — the same reason [`kit_levers`] does it, and
    /// the fixtures pass `&levers()` as a temporary the same way.
    fn levers() -> ExpeditionLevers<'static> {
        static EXPEDITION: std::sync::OnceLock<std::sync::Arc<ExpeditionConfig>> =
            std::sync::OnceLock::new();
        static MATERIALS: std::sync::OnceLock<
            std::sync::Arc<crate::materials_config::MaterialsConfig>,
        > = std::sync::OnceLock::new();
        let cfg = EXPEDITION.get_or_init(ExpeditionConfig::builtin);
        ExpeditionLevers {
            carry: &cfg.carry,
            materials: MATERIALS.get_or_init(crate::materials_config::MaterialsConfig::builtin),
            carry_fodder_weight: cfg.carry.fodder_carry_weight,
            hunt_per_worker_provisions: 0.0,
            finish_forecast_horizon_turns: crate::labor_config::LaborConfig::builtin()
                .finish_forecast_horizon_turns,
            settle_min_founding_workers: cfg.settle.min_founding_workers,
            settle_parent_min_workers: cfg.settle.parent_min_workers,
            move_ferry_reach_tiles: crate::carry::move_ferry_reach_tiles(
                &crate::supply_network_config::SupplyNetworkConfig::builtin(),
            ),
            comm_range_tiles: cfg.effective_comm_range(),
        }
    }

    /// A minimal content cohort with `larder` food and a working-age bracket that eats.
    fn cohort(larder: f32) -> PopulationCohort {
        let mut stores = LocalStore::new();
        stores.reset_food("dry", scalar_from_f32(larder));
        PopulationCohort {
            home: Entity::from_raw(1),
            current_tile: Entity::from_raw(1),
            size: 30,
            children: scalar_zero(),
            working: scalar_from_f32(30.0),
            elders: scalar_zero(),
            stores,
            morale: scalar_one(),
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
            discontent_fraction: scalar_zero(),
            grievance: scalar_zero(),
            last_emigrated: 0,
            last_immigrated: 0,
            age_turns: 0,
            generation: 0,
            faction: crate::FactionId(0),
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
        }
    }

    /// Capture one cohort exactly as the snapshot does, and return its `turns_of_food`.
    fn captured_runway(
        cohort: &PopulationCohort,
        allocation: Option<&LaborAllocation>,
        expedition: Option<&Expedition>,
    ) -> f32 {
        captured(cohort, allocation, expedition).turns_of_food
    }

    /// Capture one cohort exactly as the snapshot does, and return the whole published state.
    fn captured(
        cohort: &PopulationCohort,
        allocation: Option<&LaborAllocation>,
        expedition: Option<&Expedition>,
    ) -> PopulationCohortState {
        population_state(PopulationStateInputs {
            order_of_battle: None,
            camp_orders: None,
            garrison: None,
            levy_government: String::new(),
            chief_proposals: Vec::new(),
            spoilage: Default::default(),
            belief_reach: Vec::new(),
            belief_anchor_weight: 0.0,
            belief_relay_region: Vec::new(),
            culture_traits: Vec::new(),
            culture_ancestor_pull: Vec::new(),
            culture_drift: None,
            culture_break_away_risk: false,
            entity: Entity::from_raw(1),
            // These fixtures assert on the derived readouts, not on band identity.
            band_id: None,
            band_name: None,
            leadership: None,
            leadership_threshold: 0.0,
            leader_banks: Vec::new(),
            tribe: None,
            tribe_membership: None,
            city: None,
            city_join: None,
            levied: crate::tribe_levy::LeviedBuilds::default(),
            settlement_stage: None,
            settlement_progress: Default::default(),
            reach: ReachReadout::default(),
            // No world, so no outfitting window either.
            loadout_window: None,
            work_kit_units: BTreeMap::new(),
            heart: None,
            culture_pressures: Vec::new(),
            band_orders: Vec::new(),
            band_improvements: Vec::new(),
            logistics: &crate::logistics_config::LogisticsConfig::default(),
            open_asks: Vec::new(),
            spares: BTreeMap::new(),
            requests: Default::default(),
            making_for: Vec::new(),
            queued_goods: Default::default(),
            in_stores: Default::default(),
            open_stores: Default::default(),
            fetch_room: 0.0,
            cache_rooms: Vec::new(),
            weather: Default::default(),
            goods_weathering: 0.0,
            held_preservation: crate::spoilage::HeldPreservation::none(),
            reachable_stores: crate::fixed_store::ReachableStores::none(),
            cohort,
            allocation,
            expedition,
            current_position: None,
            is_traveling: false,
            demographics: &DemographicsConfig::builtin(),
            wellbeing: &crate::wellbeing_config::WellbeingConfig::builtin(),
            supply_membership: &SupplyNetworkMembership::default(),
            band_names: &BandNameLookup::default(),
            work_range: 0,
            pack_watch: PackWatch::default(),
            expedition_levers: &levers(),
            move_pace: 1.0,
            settlement_stage_config:
                &crate::settlement_stage_config::SettlementStageConfig::builtin(),
            travel_target: None,
            // These fixtures assert on the food ledger, not the TOE.
            equipment: None,
            kit_levers: &kit_levers(),
            hunt_crew_levers: builtin_hunt_crew_levers(),
            // These fixtures assert on the food ledger, not the bench.
            bench: None,
            craft_inputs: crate::snapshot::crafting::builtin_craft_inputs(),
            build_sources: empty_build_sources(),
        })
    }

    /// The one-turn demand the runway divides by — the same helper the capture uses.
    fn demand_of(cohort: &PopulationCohort) -> f32 {
        food_demand(
            cohort.children,
            cohort.working,
            cohort.elders,
            &DemographicsConfig::builtin().consumption,
        )
        .to_f32()
    }

    /// A Hunt-shaped allocation carrying a hand-built arrival schedule + steady realized income, so
    /// the runway can be exercised without standing a herd up.
    fn allocation_with(arrivals: Vec<f32>, realized: f32) -> LaborAllocation {
        LaborAllocation {
            assignments: vec![LaborAssignment {
                party: None,
                muster_crew: 0,
                planned_crew: 0,
                scouting_range: 0,
                scouting_reach: 0,
                for_tribe: None,
                scouting_stretch: 1.0,
                max_workers: Some(4),
                staffing: Default::default(),
                target: LaborTarget::Hunt {
                    fauna_id: "test-herd".to_string(),
                    floor: 0.5,
                    move_with_herd: false,
                    leave_kill: false,
                },
                workers: 4,
                kit: None,
                priority: SourcePriority::default(),
            }],
            last_yields: vec![SourceYield {
                arrivals,
                realized,
                ..SourceYield::ZERO
            }],
            ..Default::default()
        }
    }

    /// The three fertility factors are published **verbatim from the cohort**, not re-derived at
    /// capture: they were resolved on the turn's *opening* brackets and *pre-meal* larder, so any
    /// recomputation here would publish numbers that never drove a birth. The cohort below carries a
    /// larder and brackets that would recompute to a *different* set, which is exactly what makes
    /// this a re-derivation guard rather than a restatement.
    #[test]
    fn the_capture_publishes_the_factors_that_actually_drove_the_births() {
        let mut cohort = cohort(TEST_LARDER);
        let factors = FertilityFactors {
            hunger: scalar_from_f32(0.6),
            reserve: scalar_from_f32(1.5),
            trend: scalar_from_f32(0.25),
            ceiling: scalar_from_f32(0.4),
        };
        cohort.last_fertility_factors = factors;
        let state = captured(&cohort, None, None);
        assert_eq!(state.fertility_hunger, factors.hunger.raw());
        assert_eq!(state.fertility_reserve, factors.reserve.raw());
        assert_eq!(state.fertility_trend, factors.trend.raw());
        assert_eq!(state.fertility_ceiling, factors.ceiling.raw());
    }

    /// **The no-data rule on the wire.** A cohort that has not yet been through a turn has no
    /// reading — and it must publish the all-zero NOT-PROJECTED sentinel rather than a fabricated
    /// one. `reserve == 0` is what makes it unambiguous: a computed `reserve` is
    /// ≥ 1 by construction, while `hunger` and `trend` both legitimately reach 0. The client reads a
    /// zero reserve as "no reading", never as a famine.
    #[test]
    fn a_cohort_that_has_not_ticked_publishes_the_not_projected_sentinel() {
        let state = captured(&cohort(TEST_LARDER), None, None);
        assert_eq!(
            (
                state.fertility_hunger,
                state.fertility_reserve,
                state.fertility_trend,
                state.fertility_ceiling
            ),
            (0, 0, 0, 0),
            "a cohort that has not ticked must publish no reading, not a fabricated one"
        );
    }

    /// **The compatibility guarantee.** An expedition has no labor income and keeps no pens, so the
    /// one shared formula reduces to exactly the historical `provisions / consumption`.
    #[test]
    fn an_expedition_reports_provisions_over_consumption() {
        let cohort = cohort(TEST_LARDER);
        let expedition = Expedition {
            home_band: Entity::from_raw(2),
            mission: ExpeditionMission::Scout,
            phase: ExpeditionPhase::Outbound,
            announced: false,
            pending_reveal: Vec::new(),
            pending_contacts: Default::default(),
            kit: crate::equipment_config::EquipmentConfig::builtin()
                .default_kit(crate::equipment_config::KitJob::Hunt),
            cargo: LocalStore::new(),
            defection_pull: Scalar::zero(),
            station_reports: Vec::new(),
            goodwill_news: Default::default(),
            exchange_return: Default::default(),
            unpaid_return: Default::default(),
            launch_tile: None,
            scout_pack: Default::default(),
            aim: None,
        };
        let runway = captured_runway(&cohort, None, Some(&expedition));
        let historical = TEST_LARDER / demand_of(&cohort);
        assert!(
            (runway - historical).abs() < EPSILON,
            "an expedition's runway must be unchanged: got {runway}, historical {historical}"
        );
    }

    /// **THE RUNWAY READS WHAT THE BAND CAN EAT, NOT THE ROW'S DISPLAY FIGURE**: a row whose aged packs
    /// the band cannot eat before they spoil (`eaten_fraction < 1`) shortens the runway exactly as a
    /// row that lands that much less would (HEAD's capped figure), and the control row with nothing
    /// spoiling reads the runway it always did.
    #[test]
    fn the_runway_reads_the_income_the_band_can_eat() {
        let cohort = cohort(TEST_LARDER);
        let demand = demand_of(&cohort);
        let per_turn = demand * 0.8;
        let eaten_share = 0.5;
        let control = allocation_with(vec![per_turn; 20], per_turn);
        let mut spoiling = allocation_with(vec![per_turn; 20], per_turn);
        for row in &mut spoiling.last_yields {
            row.eaten_fraction = eaten_share;
        }
        let capped = allocation_with(vec![per_turn * eaten_share; 20], per_turn * eaten_share);
        let control_runway = captured_runway(&cohort, Some(&control), None);
        let spoiling_runway = captured_runway(&cohort, Some(&spoiling), None);
        let capped_runway = captured_runway(&cohort, Some(&capped), None);
        assert!(
            spoiling_runway < control_runway,
            "liveness: the spoiled share shortens the runway ({spoiling_runway} vs {control_runway})"
        );
        assert!(
            (spoiling_runway - capped_runway).abs() < EPSILON,
            "the runway equals the capped computation: {spoiling_runway} vs {capped_runway}"
        );
        let published = captured(&cohort, Some(&spoiling), None).labor_assignments;
        assert!(
            published.iter().all(
                |row| (row.eaten_shortfall - (1.0 - eaten_share)).abs() < EPSILON
                    && (row.realized_yield - per_turn).abs() < EPSILON
            ),
            "the row publishes the walk-only figure and the shortfall beside it"
        );
    }

    /// A band with real income lasts LONGER than the old "we stop gathering and hunting" reading,
    /// and the number it reports is the turn the walked larder actually hits zero.
    #[test]
    fn a_band_with_income_outlasts_larder_over_consumption() {
        let cohort = cohort(TEST_LARDER);
        let demand = demand_of(&cohort);
        // Income covering ~half the drain: the larder still empties, but takes ~twice as long.
        let per_turn = demand * 0.5;
        let allocation = allocation_with(vec![per_turn; 20], per_turn);
        let runway = captured_runway(&cohort, Some(&allocation), None);
        let pessimistic = TEST_LARDER / demand;
        assert!(
            runway > pessimistic,
            "income must lengthen the runway: got {runway}, pessimistic {pessimistic}"
        );
        // Walk it by hand in the sim's own order — the meal is eaten BEFORE the turn's take lands.
        let expected = brute_force_meal_first(TEST_LARDER, demand, per_turn);
        assert!(
            (runway - expected).abs() < RUNWAY_TOLERANCE,
            "the reported runway must be the walked one: got {runway}, walked {expected}"
        );
    }

    /// Meals the walk may take before it gives up — far past any runway these fixtures reach.
    const BRUTE_FORCE_MEALS: u32 = 100_000;
    /// How close the closed form must land to the walk (f32 arithmetic over many meals).
    const RUNWAY_TOLERANCE: f32 = 1e-2;

    /// **The runway by brute force**, in the sim's order: the meal is checked and
    /// eaten, the take lands. The answer is the meals covered plus the fraction of the first short
    /// one the store could feed — what [`larder_runway_turns`] claims to compute in closed form.
    fn brute_force_meal_first(larder: f32, need: f32, income: f32) -> f32 {
        let mut food = f64::from(larder);
        for meal in 0..BRUTE_FORCE_MEALS {
            if food < f64::from(need) {
                return (f64::from(meal) + food.max(0.0) / f64::from(need)) as f32;
            }
            food += f64::from(income) - f64::from(need);
        }
        NOT_FOOD_LIMITED_TURNS
    }

    /// **The smooth arm eats first too.** Need 1, income 0.95, larder 5: with the income landing
    /// after each meal the store covers ~81 meals, not the `5 / 0.05 = 100` the with-income
    /// arithmetic says. Checked against the brute-force walk, and the walked arm (a long schedule)
    /// against the same number, so the two arms agree.
    #[test]
    fn the_smooth_arm_counts_meals_eaten_before_the_income_lands() {
        const NEED: f32 = 1.0;
        const INCOME: f32 = 0.95;
        const LARDER: f32 = 5.0;
        const LONG_SCHEDULE: usize = 200;
        let walked = brute_force_meal_first(LARDER, NEED, INCOME);
        let smooth = larder_runway_turns(LARDER, NEED, INCOME, &[], MealOrder::BeforeIncome);
        assert!(
            (smooth - walked).abs() < RUNWAY_TOLERANCE,
            "closed form {smooth} vs walk {walked}"
        );
        let with_income = LARDER / (NEED - INCOME);
        assert!(
            smooth < with_income - 1.0,
            "meal-first is shorter than the with-income arithmetic: {smooth} vs {with_income}"
        );
        let scheduled = larder_runway_turns(
            LARDER,
            NEED,
            INCOME,
            &vec![INCOME; LONG_SCHEDULE],
            MealOrder::BeforeIncome,
        );
        assert!(
            (scheduled - walked).abs() < RUNWAY_TOLERANCE,
            "the walked arm agrees: {scheduled} vs {walked}"
        );
    }

    /// A per-turn food crossing on the cohort's per-turn twin, as `book_crossing` would have merged it.
    fn food_crossing(
        cause: crate::components::TransferCause,
        direction: crate::components::TransferDirection,
        amount: f32,
    ) -> crate::components::TransferCrossing {
        crate::components::TransferCrossing::goods(FOOD, direction, cause, amount)
    }

    /// **A dowry does not move the runway.** It rides the same local arm a delivery does, but it is a
    /// split's one-off, and a runway projects a rate — so a dowry row is not its term (the food runway reads
    /// no crossing at all since L1, #1075: a delivery lands as stock).
    #[test]
    fn a_dowry_turn_does_not_move_the_runway() {
        use crate::components::{TransferCause, TransferDirection};
        let base = cohort(TEST_LARDER);
        let per_turn = demand_of(&base) * 0.25;
        let allocation = allocation_with(Vec::new(), per_turn);
        let alone = captured_runway(&base, Some(&allocation), None);
        for (cause, direction) in [
            (TransferCause::DowryOut, TransferDirection::Out),
            (TransferCause::DowryIn, TransferDirection::In),
        ] {
            let mut band = base.clone();
            band.last_turn_transfer_crossings =
                vec![food_crossing(cause, direction, TEST_LARDER * 0.5)];
            assert_eq!(
                captured_runway(&band, Some(&allocation), None),
                alone,
                "a {cause:?} row must leave the runway where it was"
            );
        }
        assert!(
            alone < NOT_FOOD_LIMITED_TURNS,
            "liveness: the runway is finite"
        );
    }

    /// A net-positive band is **not food-limited**: it reports the sentinel (∞ on the client), never
    /// a huge finite number.
    #[test]
    fn a_net_positive_band_reports_the_not_food_limited_sentinel() {
        let cohort = cohort(TEST_LARDER);
        let demand = demand_of(&cohort);
        let per_turn = demand * 1.5;
        let allocation = allocation_with(vec![per_turn; 20], per_turn);
        let runway = captured_runway(&cohort, Some(&allocation), None);
        assert_eq!(runway, NOT_FOOD_LIMITED_TURNS);
    }

    /// **An empty schedule is "no data", never a famine.** A cohort whose sources were not projected
    /// (Scout/Warrior only, or a band no turn has resolved yet) falls back to the smooth
    /// estimate on its steady income — and a band with no income at all still reports the honest
    /// `larder / consumption`, not `0`.
    #[test]
    fn an_unprojected_cohort_still_reports_a_sane_runway() {
        let cohort = cohort(TEST_LARDER);
        let demand = demand_of(&cohort);
        let scouting = LaborAllocation {
            assignments: vec![LaborAssignment {
                party: None,
                muster_crew: 0,
                planned_crew: 0,
                scouting_range: 0,
                scouting_reach: 0,
                for_tribe: None,
                scouting_stretch: 1.0,
                max_workers: Some(4),
                staffing: Default::default(),
                target: LaborTarget::Scout,
                workers: 4,
                kit: None,
                priority: SourcePriority::default(),
            }],
            last_yields: vec![SourceYield::ZERO],
            ..Default::default()
        };
        let runway = captured_runway(&cohort, Some(&scouting), None);
        assert!(runway > 0.0, "a missing schedule must never read as famine");
        assert!(
            (runway - TEST_LARDER / demand).abs() < EPSILON,
            "with no income the smooth estimate is larder / consumption: got {runway}"
        );
    }

    /// A cohort with no food demand at all keeps the historical zero-demand sentinel.
    #[test]
    fn a_cohort_with_no_demand_is_not_food_limited() {
        let mut empty = cohort(TEST_LARDER);
        empty.working = scalar_zero();
        empty.size = 0;
        assert_eq!(captured_runway(&empty, None, None), NOT_FOOD_LIMITED_TURNS);
    }

    /// **The bug this arc exists to end.** A band of 16.6 working-age people has *sixteen* people
    /// who can be staffed; the cached `size` rounds their fixed-point sum to 17. Published raw, the
    /// client rendered "17" in the PEOPLE bar beside "0 idle of 16" in the WORKFORCE header — the
    /// same band, the same frame. The head count on the wire is now the sum of the whole brackets,
    /// and the 17th person — a rounding artefact of the growth accumulator — never appears.
    #[test]
    fn a_fractional_working_bracket_publishes_only_whole_people() {
        let mut cohort = cohort(TEST_LARDER);
        cohort.working = scalar_from_f32(16.6);
        cohort.sync_size();
        assert_eq!(
            cohort.size, 17,
            "the cached head count still rounds the masses"
        );

        let state = captured(&cohort, None, None);
        assert_eq!(
            state.working_age, 16,
            "the staffable pool is the floored bracket"
        );
        assert_eq!(
            state.size, 16,
            "the published head count is the whole people"
        );
        assert_eq!(
            state.children_count + state.working_age + state.elders_count,
            state.size,
            "the triple must sum to the head count it sits under"
        );
    }

    /// **No dependent mass means no dependents.** The leftover person of the case above is a
    /// remainder of the accumulator, not an elder: banking it in `elders` invented a person the sim
    /// has no record of, who ate nothing, worked nothing and could never die.
    #[test]
    fn a_cohort_with_no_dependent_mass_invents_no_elder() {
        let brackets = whole_age_brackets(17, 16, 0, 0);
        assert_eq!(brackets.children, 0);
        assert_eq!(brackets.working, 16);
        assert_eq!(brackets.elders, 0, "a phantom elder is not a person");
        assert_eq!(brackets.head_count(), 16);
    }

    /// The ordinary case: dependents split ∝ their masses, round-half on children, and the three
    /// sum **exactly** to the band's head count rather than each rounding independently.
    #[test]
    fn the_dependents_split_by_mass_and_sum_to_the_head_count() {
        let mut cohort = cohort(TEST_LARDER);
        cohort.children = scalar_from_f32(8.9);
        cohort.working = scalar_from_f32(16.5);
        cohort.elders = scalar_from_f32(4.6);
        cohort.sync_size();
        assert_eq!(cohort.size, 30);

        let state = captured(&cohort, None, None);
        // Dependents 30 − 16 = 14, split ∝ 8.9 : 4.6 → children round(9.23) = 9, elders the rest.
        assert_eq!(
            (state.children_count, state.working_age, state.elders_count),
            (9, 16, 5)
        );
        assert_eq!(state.size, 30);
    }
}

/// **ONE BAND'S IMPROVEMENTS ON THE WIRE** (#708) - a row per band-kind branch the band holds, in
/// branch order, [`crate::snapshot::routes::tile_improvement_states`]' shape with the tile taken
/// away. Own bands only (the caller passes nothing for a foreign one), so there is no fog or builder
/// gate here: everything described is the viewer's own.
///
/// Every number comes off the stamped bill ([`crate::band_improvement::BandImprovement::keeping_basis`]),
/// so `demand - supplied == shortfall` holds verbatim, and the builder's scratch (`destination`,
/// legs, countdown, blocked reason) publishes only while the band's own queue holds the entry.
pub(crate) fn band_improvement_rows(
    registry: &crate::band_improvement::BandImprovementRegistry,
    band: BandId,
    allocation: Option<&LaborAllocation>,
    viewer: FactionId,
    ladder: &LadderConfig,
) -> Vec<sim_schema::BandImprovementState> {
    registry
        .held_by(band)
        .map(|improvement| {
            let demand = improvement.keeping_basis(ladder);
            let at_risk = ladder.rung(improvement.at_risk_rung());
            let grace = at_risk.upkeep.as_ref().map(|_| {
                crate::intensification::neglect_grace_remaining(
                    improvement.neglect_turns,
                    at_risk.upkeep_grace_turns(),
                )
            });
            let source = BuildSource::Band {
                band,
                branch: improvement.branch,
            };
            let queued = allocation
                .and_then(|allocation| allocation.build_declaration(&source))
                .is_some();
            let crew = allocation.map_or_else(
                crate::snapshot::subsistence::PublishedBuildCrew::default,
                |allocation| {
                    crate::snapshot::subsistence::PublishedBuildCrew::of_allocation(
                        allocation, &source,
                    )
                },
            );
            sim_schema::BandImprovementState {
                branch: improvement.branch.as_str().to_string(),
                current_rung: improvement.held_rung().wire_key(),
                build_destination_rung: if queued {
                    improvement
                        .build_destination
                        .map_or_else(String::new, |rung| rung.wire_key())
                } else {
                    String::new()
                },
                build_legs: if queued {
                    crate::snapshot::subsistence::published_build_legs(&improvement.build_legs)
                } else {
                    Vec::new()
                },
                build_turns_remaining: if queued {
                    crate::snapshot::subsistence::published_build_countdown(
                        improvement.build_turns_remaining,
                        improvement.build_queue_position,
                        queued,
                    )
                } else {
                    sim_schema::NO_BUILD_TURNS_ESTIMATE
                },
                build_blocked_reason: if queued {
                    improvement.build_blocked_reason.key().to_string()
                } else {
                    String::new()
                },
                upkeep_demand: demand,
                upkeep_supplied: improvement.upkeep_supplied,
                upkeep_shortfall: crate::intensification::upkeep_shortfall(
                    demand,
                    improvement.upkeep_supplied,
                ),
                neglect_turns: u32::from(improvement.neglect_turns),
                has_neglect_grace: grace.is_some(),
                neglect_grace_remaining: grace.unwrap_or(NO_GRACE_REMAINING),
                upkeep_workers_needed: improvement.upkeep_workers_needed(ladder),
                upkeep_hands: improvement.upkeep_hands,
                upkeep_tools_short: crate::snapshot::subsistence::viewer_keeping_tools_short(
                    &improvement.upkeep_toe,
                    viewer,
                ),
                upkeep_toe: crate::snapshot::subsistence::upkeep_toe_lines(
                    &improvement.upkeep_toe,
                    viewer,
                ),
                builders_staffed: crew.staffed,
                builders_kitted: crew.kitted,
                builders_cap: crew.cap,
                build_toe: crew.toe,
                is_queued: queued,
                is_repair: allocation.is_some_and(|allocation| allocation.is_repair(&source)),
                build_fraction: improvement.build_fraction(ladder),
            }
        })
        .collect()
}

/// **The grace a row with nothing at risk publishes**, paired with `has_neglect_grace: false` - the
/// field a reader checks first (the tile row's convention).
const NO_GRACE_REMAINING: u32 = 0;

/// **One band's culture-pressure rows for the wire** (#820): every people pulling it, pressure
/// descending, faction ascending as the tie-break. `turnsToNext` is the clock toward the next
/// phase (see [`crate::systems::CulturePressureReading::turns_to_next`]).
pub(crate) fn culture_pressure_rows(
    ledger: &crate::systems::CulturePressureLedger,
    band: BandId,
    joining: &crate::culture_corruption_config::CultureJoiningSettings,
) -> Vec<sim_schema::CulturePressureState> {
    let mut rows: Vec<sim_schema::CulturePressureState> = ledger
        .for_band(band)
        .map(|(people, reading)| sim_schema::CulturePressureState {
            faction: people.0,
            pressure: reading.pressure,
            phase: reading.phase.wire_code(),
            close: reading.close,
            turns_to_next: reading.turns_to_next(joining),
        })
        .collect();
    rows.sort_by(|a, b| {
        b.pressure
            .total_cmp(&a.pressure)
            .then(a.faction.cmp(&b.faction))
    });
    rows
}

#[cfg(test)]
mod culture_pressure_rows_tests {
    use super::*;
    use crate::{
        culture_corruption_config::CultureCorruptionConfigHandle,
        systems::{CulturePressureLedger, CulturePressureReading, JoiningPhase},
    };

    fn reading(pressure: f32, phase: JoiningPhase, asked: u16) -> CulturePressureReading {
        CulturePressureReading {
            owner: FactionId(0),
            pressure,
            phase,
            close: true,
            asked_turns: asked,
            forced_turns: 0,
        }
    }

    #[test]
    fn rows_sort_by_pressure_descending_then_faction_ascending() {
        let band = BandId(7);
        let mut ledger = CulturePressureLedger::default();
        ledger
            .pairs
            .insert((band, FactionId(3)), reading(2.5, JoiningPhase::Asked, 10));
        ledger
            .pairs
            .insert((band, FactionId(1)), reading(1.8, JoiningPhase::Pulled, 4));
        ledger
            .pairs
            .insert((band, FactionId(2)), reading(2.5, JoiningPhase::Asked, 10));
        // Another band's row is never published on this one.
        ledger.pairs.insert(
            (BandId(8), FactionId(1)),
            reading(9.0, JoiningPhase::Forced, 10),
        );
        let config = CultureCorruptionConfigHandle::load_builtin().get();
        let joining = config.culture().joining();

        let rows = culture_pressure_rows(&ledger, band, joining);
        let order: Vec<u32> = rows.iter().map(|row| row.faction).collect();
        assert_eq!(order, vec![2, 3, 1]);
        // Pulled with 4 asked turns held: turns - 4 left on the asked clock.
        assert_eq!(rows[2].turns_to_next, joining.turns() - 4);
        // Asked with no forced clock running: nothing counting down.
        assert_eq!(rows[0].turns_to_next, 0);
        assert_eq!(rows[0].phase, 2);
    }
}

#[cfg(test)]
mod order_limit_tests {
    use super::*;
    use crate::components::KeepReach;

    const KIND: &str = "stone";
    const POOL: u32 = 10;
    fn order(refill_wanted: u32, refill_heads: u32) -> sim_schema::BandOrderState {
        sim_schema::BandOrderState {
            kind: KIND.to_string(),
            refill_wanted,
            refill_heads,
            ..Default::default()
        }
    }

    fn allocation(gives: Option<f32>, want: f32) -> LaborAllocation {
        let mut allocation = LaborAllocation {
            order_pool: POOL,
            ..Default::default()
        };
        allocation
            .keep_reach
            .insert(KIND.to_string(), KeepReach { gives, want });
        allocation
    }

    fn row_short_of(item: &str) -> sim_schema::LaborAssignmentState {
        sim_schema::LaborAssignmentState {
            order_kind: KIND.to_string(),
            kit_toe: vec![sim_schema::KitToeLineState {
                item_id: item.to_string(),
                required: 2.0,
                filled: 0.0,
            }],
            ..Default::default()
        }
    }

    fn limit_of(
        order: sim_schema::BandOrderState,
        allocation: &LaborAllocation,
        rows: &[sim_schema::LaborAssignmentState],
        idle: u32,
    ) -> sim_schema::BandOrderState {
        let mut orders = vec![order];
        apply_order_limits(&mut orders, allocation, rows, idle);
        orders.remove(0)
    }

    #[test]
    fn nothing_short_reads_no_limit() {
        let out = limit_of(order(3, 3), &allocation(Some(9.0), 5.0), &[], 4);
        assert_eq!(out.limit, LIMIT_NONE);
        assert_eq!(out.refill_wanted, 3);
    }

    #[test]
    fn hands_short_with_kit_and_the_hands_to_fill_them_reads_kit_and_names_the_item() {
        let rows = [row_short_of("sled")];
        let out = limit_of(order(5, 2), &allocation(Some(9.0), 5.0), &rows, 3);
        assert_eq!(out.limit, LIMIT_KIT);
        assert_eq!(out.limit_item, "sled");
    }

    #[test]
    fn hands_short_without_idle_hands_to_fill_them_reads_hands_even_when_kit_is_short() {
        let rows = [row_short_of("sled")];
        let out = limit_of(order(5, 2), &allocation(Some(9.0), 5.0), &rows, 2);
        assert_eq!(
            out.limit, LIMIT_HANDS,
            "two idle hands cannot fill three heads"
        );
        assert_eq!(out.limit_item, "");
    }

    #[test]
    fn hands_short_with_kit_in_hand_reads_hands() {
        let out = limit_of(order(5, 2), &allocation(Some(9.0), 5.0), &[], 9);
        assert_eq!(out.limit, LIMIT_HANDS);
    }

    #[test]
    fn a_row_of_another_order_does_not_make_this_orders_kit_short() {
        let mut other = row_short_of("sled");
        other.order_kind = "wood".to_string();
        let out = limit_of(order(5, 2), &allocation(Some(9.0), 5.0), &[other], 9);
        assert_eq!(out.limit, LIMIT_HANDS);
    }

    #[test]
    fn sites_that_give_less_than_the_want_read_land_with_what_they_give() {
        let out = limit_of(order(4, 4), &allocation(Some(1.5), 5.0), &[], 0);
        assert_eq!(out.limit, LIMIT_LAND);
        assert!((out.land_gives - 1.5).abs() < 1e-6);
        assert_eq!(out.refill_wanted, 4);
    }

    #[test]
    fn more_hands_wanted_than_the_band_has_reads_land_and_is_capped_at_the_pool() {
        let out = limit_of(order(48, 2), &allocation(None, 5.0), &[], 0);
        assert_eq!(out.limit, LIMIT_LAND);
        assert_eq!(
            out.refill_wanted, POOL,
            "never a hand count larger than the band"
        );
        assert_eq!(out.land_gives, 0.0, "an unbounded land states no figure");
    }

    #[test]
    fn a_met_order_at_target_is_not_land() {
        let out = limit_of(order(0, 0), &allocation(Some(0.0), 0.0), &[], 3);
        assert_eq!(out.limit, LIMIT_NONE);
    }

    #[test]
    fn hold_short_only_with_idle_hands_and_kit_short_reads_kit() {
        let mut o = order(3, 3);
        o.hold_wanted = 4;
        o.hold_heads = 2;
        let rows = [row_short_of("sled")];
        let out = limit_of(o, &allocation(Some(9.0), 5.0), &rows, 2);
        assert_eq!(out.limit, LIMIT_KIT);
        assert_eq!(out.limit_count, 2);
    }
}
