//! **The forecast query channel's answering half** — the sim side of the one client message that is
//! *answered* rather than *applied*.
//!
//! # Why a query at all, when the snapshot already ships estimate tables
//!
//! It shipped the wrong ones. The retired per-herd estimate tables sampled **floors × party
//! sizes**, per herd, every frame — and they could only do that by fixing everything else:
//!
//! - **One kit for every band**: the hunt job's *default*. A player who picked the trapping kit is
//!   reading rows priced for spears, and the error is total rather than marginal — a mass-bounded
//!   weapon against a quarry outside its window grants no attack at all.
//! - **A FRESH component set** ([`BandEquipment::default`] is zero wear). A band whose spears have
//!   run dry hunts at the intrinsic `attack 1` — effective attack **zero** against a Red Deer's
//!   `defense 1.0` — while the table quotes it a working party (`expeditions.md`).
//! - **Marks on a dial**, not the player's numbers: the client resolves its composed floor and party
//!   to the nearest sampled rung and quotes *that* row.
//!
//! A query fixes none of those, because it does not have to: it is asked for one exact
//! (band, kit, party, floor) and answered from the **live** world, this band's own wear included.
//! That is why [`answer_forecast_query`] resolves the party through
//! [`crate::equipment_config::EquipmentConfig::hunter_profile_against`] — against *this* quarry's
//! body mass — rather than through the tables' quarry-blind `hunter_profile_unbounded`.
//!
//! **And it fights at the EXPEDITION's lethality.** The tables priced a detached raid at
//! resident-hunt lethality, which under-states its casualties and therefore over-states its take;
//! this resolves the party through
//! [`crate::combat_config::CombatConfig::expedition_tuning`], the one constructor
//! `advance_expeditions` now also resolves the live raid through. See [`query_hunting_party`].
//!
//! # Nothing here mutates the world
//!
//! Every entry point is a read. `&mut World` appears only because Bevy's `World::query` caches its
//! own state behind `&mut self`; no game state is touched, which is precisely why the dispatcher
//! keeps a query out of the replay log.
//!
//! # Fails closed, with a token
//!
//! An unknown herd, an unknown band, an unknown or wrong-job kit, an out-of-range floor and an empty
//! party are all [`QueryReply::Error`]s carrying a [`sim_runtime::commands::query_error`] token.
//! **A kit is never quietly swapped for the job default** — the same rule the launch commands
//! follow, and for the same reason: a party silently re-armed answers a different question than the
//! one asked.

use bevy::prelude::World;
use sim_runtime::commands::{
    query_error, DenialRaidForecastQuery, DenialRaidForecastReply, DenialRow, DepositCrewTakeQuery,
    DepositCrewTakeReply, DepositCrewTakeRow, HuntCrewTakeQuery, HuntCrewTakeReply,
    HuntCrewTakeRow, QueryPayload, QueryReply, WorkPartyForecastQuery, WorkPartyForecastReply,
    WorkPartySource,
};

use crate::combat_config::CombatConfigHandle;
use crate::components::{floor_is_valid, BandEquipment, BandId};
use crate::creatures_config::CreaturesConfigHandle;
use crate::equipment_config::{EquipmentConfig, EquipmentConfigHandle, KitJob};
use crate::expedition_config::{ExpeditionConfig, ExpeditionConfigHandle};
use crate::fauna::{Herd, HerdRegistry, HuntingParty};
use crate::fauna_config::{FaunaConfig, FaunaConfigHandle};
use crate::labor_config::LaborConfigHandle;
use crate::orders::FactionId;
use crate::systems::denial_forecast;
use crate::PopulationCohort;

/// **The whole query surface**: resolve what the ask names, or refuse with a token.
///
/// `&mut World` is a Bevy artefact, not an intent — see the module docs.
pub fn answer_forecast_query(world: &mut World, query: &QueryPayload) -> QueryReply {
    match query {
        QueryPayload::DenialRaidForecast(ask) => answer_denial_raid_forecast(world, ask),
        QueryPayload::HuntCrewTake(ask) => answer_hunt_crew_take(world, ask),
        QueryPayload::WorkPartyForecast(ask) => answer_work_party_forecast(
            world,
            ask,
            RungAsked::AsItStands,
            &mut TakeAccounts::default(),
        ),
        QueryPayload::DepositCrewTake(ask) => answer_deposit_crew_take(world, ask),
        QueryPayload::ForageCrewTake(ask) => answer_forage_crew_take(world, ask),
        QueryPayload::StaffingPreview(ask) => {
            crate::staffing_preview::answer_staffing_preview(world, ask)
        }
        QueryPayload::CommandRange(ask) => {
            crate::command_range_query::answer_command_range(world, ask)
        }
        // **Answered by the server, from disk.** The slot list is a question about the filesystem,
        // not about a world — it has no `World` to resolve against and must be answerable while the
        // server is idle, which is exactly when a player opens the load menu. Reaching here means
        // the dispatch routed it wrong, so it says so rather than inventing an empty list.
        QueryPayload::ListSaves => QueryReply::Error(query_error::WRONG_ANSWERER.to_string()),
        // **Answered by the server, from the live config**, ahead of the world gate: it is a
        // question about a grid the player is still configuring, so like the slot list it must be
        // answerable while the server is idle. Reaching here is a routing mistake, and says so.
        QueryPayload::FactionCapacity(_) => {
            QueryReply::Error(query_error::WRONG_ANSWERER.to_string())
        }
        // **Answered by the server**, ahead of the world gate, off its own `world_active` and
        // `world_epoch` locals - facts about the server, not about a world.
        QueryPayload::WorldStatus => QueryReply::Error(query_error::WRONG_ANSWERER.to_string()),
    }
}

/// Everything a raid answer is computed from, resolved once out of the live world — herd, band
/// wear, kit, party — through one function, so it cannot drift into a second reading of "which band
/// is asking".
struct ResolvedAsk {
    herd: Herd,
    party: HuntingParty,
    /// The chosen kit's per-hunter haul (sled) tier at this band's live wear.
    per_worker_haul: f32,
}

/// Resolve a query's (band, herd, kit, party) against the live world, or answer with the token that
/// says which one failed.
///
/// **The band's LIVE [`BandEquipment`] is what prices it.** A band is entitled to be told what *its*
/// gear can do, and the query is the first thing on this wire that can say — the per-herd tables
/// have one row for every band by construction.
fn resolve_ask(
    world: &mut World,
    faction_id: u32,
    band_id: u64,
    herd_id: &str,
    kit_id: &str,
    party_workers: u32,
) -> Result<ResolvedAsk, QueryReply> {
    // **A party of nobody has no raid to project.** The launch verbs refuse it too; a forecast for
    // zero hunters is not a cheap answer, it is a meaningless one.
    if party_workers == 0 {
        return Err(query_failure(query_error::INVALID_PARTY));
    }
    let AskedQuarry {
        herd, wear, kit, ..
    } = resolve_quarry_and_kit(world, faction_id, band_id, herd_id, kit_id)?;
    // **The party is quoted on the kit the launch would ISSUE it** — `take_party_issue`'s counts,
    // previewed off the band's live ledger — so the sheet and the raid that leaves describe the same
    // people. A band short of spears is told the raid's real (bare or partial) yield.
    let (party, per_worker_haul) = issued_raid_party(
        world,
        &wear,
        &kit,
        party_workers,
        herd.body_mass,
        FactionId(faction_id),
    );
    Ok(ResolvedAsk {
        herd,
        party,
        per_worker_haul,
    })
}

/// **What every query names before a party can be built** — the quarry, the asking band's live wear
/// ledger, the kit it is carrying, and the band's *other* work rows.
struct AskedQuarry {
    herd: Herd,
    wear: BandEquipment,
    kit: crate::equipment_config::KitChoice,
    /// **The rows the asked-about party competes with**, with any row already standing on this herd
    /// dropped — the denominator a prospective crew's share of the band's gear is struck against
    /// ([`crate::components::LaborAllocation::rows_excluding_source`]). Empty for a band with no
    /// allocation, which is the whole-ledger reading a detached party has always had.
    other_rows: Vec<crate::equipment_config::KittedRow>,
    /// **The rank the band's row on this herd claims its take gear at**, or the default where the
    /// band works no row there ([`crate::components::LaborAllocation::priority_on`]) — what every
    /// crew asked about on this herd is settled at, a party included.
    priority: crate::components::SourcePriority,
}

/// `LaborTarget::same_source` keys a Hunt row on its `fauna_id` alone, so the floor a query names
/// this herd's row with is never read — only the quarry identifies the row a prospective crew would
/// be joining. Spelled rather than passed through because two of the three asks carry no floor.
const SOURCE_IS_KEYED_BY_QUARRY_ALONE: f32 = 0.0;

/// Resolve an [`AskedQuarry`] against the live world, or answer with the token that says which part
/// of the ask failed.
///
/// Shared by the two party-priced verbs and by the crew-take curve, so *"which band is asking"* and
/// *"is that a hunt kit"* cannot come to be answered two ways. It deliberately stops short of
/// building the party: the curve resolves one **per crew size** (coverage depends on how many people
/// the kit has to stretch over, and on how many of them the rows beside it have already claimed) and
/// at the **base** tuning rather than the expedition's.
fn resolve_quarry_and_kit(
    world: &mut World,
    faction_id: u32,
    band_id: u64,
    herd_id: &str,
    kit_id: &str,
) -> Result<AskedQuarry, QueryReply> {
    // The herd, cloned: the projections run on a private copy of the quarry anyway, and holding a
    // borrow of the registry across the resource reads below would fight the borrow checker for
    // nothing.
    let Some(herd) = world
        .get_resource::<HerdRegistry>()
        .and_then(|registry| registry.find(herd_id).cloned())
    else {
        return Err(query_failure(query_error::UNKNOWN_HERD));
    };

    let Some((wear, allocation)) = band_gear(world, FactionId(faction_id), band_id) else {
        return Err(query_failure(query_error::UNKNOWN_BAND));
    };

    let equipment = world.resource::<EquipmentConfigHandle>().get();
    // **Named, and never defaulted.** `resolve_kit_for_job(None, ..)` is the "player named no kit"
    // path and answers the job default — which is exactly the silent substitution a query must not
    // make, so the id is always passed through as `Some`.
    let kit = match equipment.resolve_kit_for_job(Some(kit_id), KitJob::Hunt) {
        Ok(kit) => kit,
        Err(crate::equipment_config::KitSelectionError::Unknown { .. }) => {
            return Err(query_failure(query_error::UNKNOWN_KIT))
        }
        Err(crate::equipment_config::KitSelectionError::WrongJob { .. }) => {
            return Err(query_failure(query_error::KIT_WRONG_JOB))
        }
    };
    // **The competing claims on that ledger**, with this herd's own row excluded — see
    // [`AskedQuarry::other_rows`].
    let herd_row = crate::components::LaborTarget::Hunt {
        fauna_id: herd_id.to_string(),
        floor: SOURCE_IS_KEYED_BY_QUARRY_ALONE,
        move_with_herd: false,
    };
    // **Every row's claim, struck the way the turn strikes it** ([`crate::take_claims`]).
    let other_rows =
        crate::take_claims::with_world_sources(world, FactionId(faction_id), |sources| {
            allocation
                .as_ref()
                .map(|allocation| {
                    allocation.rows_excluding_source(
                        &equipment,
                        &herd_row,
                        &crate::take_claims::row_claims(sources, allocation, &wear).claims,
                    )
                })
                .unwrap_or_default()
        });
    let priority = allocation
        .as_ref()
        .map_or_else(crate::components::SourcePriority::default, |allocation| {
            allocation.priority_on(&herd_row)
        });
    Ok(AskedQuarry {
        herd,
        wear,
        kit,
        other_rows,
        priority,
    })
}

/// The asking band's live wear ledger **and its work rows** — `None` if no band of `faction` carries
/// `band_id`.
///
/// **A band with no [`BandEquipment`] component reads as ZERO WEAR, not as "no such band."** That is
/// the component's own convention (`Default` is an empty ledger, which is what makes a band start
/// kitted for free), so a band that has simply never worn anything must answer like a fresh one
/// rather than fall through to a refusal. The allocation is returned as an `Option` for the same
/// reason one step on: a band with none is a band with no competing rows, not an unknown band.
///
/// **One walk of the roster answers both**, so *"which band is asking"* cannot be decided twice.
fn band_gear(
    world: &mut World,
    faction: FactionId,
    band_id: u64,
) -> Option<(BandEquipment, Option<crate::components::LaborAllocation>)> {
    let wanted = BandId(band_id);
    let mut query = world.query::<(bevy::prelude::Entity, &BandId, &PopulationCohort)>();
    let entity = query
        .iter(world)
        .find(|(_, id, cohort)| **id == wanted && cohort.faction == faction)
        .map(|(entity, _, _)| entity)?;
    Some((
        world
            .get::<BandEquipment>(entity)
            .cloned()
            .unwrap_or_default(),
        world
            .get::<crate::components::LaborAllocation>(entity)
            .cloned(),
    ))
}

/// **What a `follow` ask prices a need crew over** - the asking band's allocation, every row's
/// standing claim, its idle hands and where it stands. Owned, so the pricing can borrow it beside
/// the world's resources.
struct MusterScene {
    allocation: crate::components::LaborAllocation,
    claims: Vec<f32>,
    idle: u32,
    band_pos: Option<bevy::math::UVec2>,
    /// The crafting bench as a donor beside the rows.
    bench: Option<crate::components::MusterBench>,
}

/// The tile the band `band_id` of `faction` stands on, or `None` for an unknown band.
fn band_tile_of(world: &mut World, faction: FactionId, band_id: u64) -> Option<bevy::math::UVec2> {
    let wanted = BandId(band_id);
    let mut query = world.query::<(&BandId, &PopulationCohort)>();
    let tile = query
        .iter(world)
        .find(|(id, cohort)| **id == wanted && cohort.faction == faction)
        .map(|(_, cohort)| cohort.current_tile)?;
    world
        .get::<crate::components::Tile>(tile)
        .map(|tile| tile.position)
}

/// The scene for `band_id`, or `None` for a band with no allocation (nothing to lend).
fn muster_scene(world: &mut World, faction: FactionId, band_id: u64) -> Option<MusterScene> {
    let wanted = BandId(band_id);
    let mut query = world.query::<(bevy::prelude::Entity, &BandId, &PopulationCohort)>();
    let entity = query
        .iter(world)
        .find(|(_, id, cohort)| **id == wanted && cohort.faction == faction)
        .map(|(entity, _, _)| entity)?;
    let cohort = world.get::<PopulationCohort>(entity)?.clone();
    let allocation = world
        .get::<crate::components::LaborAllocation>(entity)?
        .clone();
    let wear = world
        .get::<BandEquipment>(entity)
        .cloned()
        .unwrap_or_default();
    let idle = crate::components::BandWorkforce::resolve(
        Some(&cohort),
        Some(&allocation),
        world.get::<crate::components::BandBench>(entity),
    )
    .idle();
    let band_pos = world
        .get::<crate::components::Tile>(cohort.current_tile)
        .map(|tile| tile.position);
    let claims = crate::take_claims::with_world_sources(world, faction, |sources| {
        crate::take_claims::row_claims(sources, &allocation, &wear).claims
    });
    let bench = world
        .get::<crate::components::BandBench>(entity)
        .and_then(crate::components::MusterBench::of);
    Some(MusterScene {
        allocation,
        claims,
        idle,
        band_pos,
        bench,
    })
}

/// **The party the answer is quoted for** — the same four `equipment.*` seams
/// `snapshot::kit_roster_states` resolves a kit's published tiers through, but over the asking
/// band's **live** wear and against **this** quarry.
///
/// Three deliberate differences from the roster's fresh-kit statement, and they are the query's whole
/// point:
///
/// - `wear` is the band's own, so a worn-out kit is priced at the tier it actually delivers.
/// - the attack resolves through `hunter_profile_against` rather than `hunter_profile_unbounded`,
///   because a mass-bounded weapon is only a weapon against animals it can hold. The roster is
///   quarry-blind because it has no quarry; a query always has one, so quoting the kit's best case
///   here would promise a trapping party a Red Deer it cannot touch.
/// - **the tuning is the EXPEDITION's**, not the base.
///
/// # The `expedition_danger_multiplier` belongs here, and the tables were wrong to omit it
///
/// A hunting party takes casualties like a resident band but **bloodier** — far from home and
/// unsupported, so the same beast costs it more. `advance_expeditions` scales `lethality` by
/// `combat.expedition_danger_multiplier` when it resolves a live raid, and both the launch line and
/// the in-flight ETA scale it too, explicitly so the ETA and the turn agree.
///
/// The retired per-herd estimate tables did **not**: they priced a detached raid at
/// *resident-hunt* lethality. That under-states casualties, and therefore over-states the take, on
/// every raid quoted. It is not a second defensible reading — [`denial_forecast`] is only ever
/// consumed for a detached party, so there is no caller for which the base tuning is correct.
///
/// Applied here **the same way `advance_expeditions` applies it** (scale `lethality` on the config's
/// own `tuning()`), so a retune moves the forecast and the turn together. The pairing is held by a
/// test rather than by this comment.
fn query_hunting_party(
    world: &World,
    equipment: &EquipmentConfig,
    coverage: &crate::equipment_config::KitCoverage,
    wear: &BandEquipment,
    quarry_body_mass: f32,
    drives_known: bool,
) -> HuntingParty {
    let combat = world.resource::<CombatConfigHandle>().get();
    let intrinsic = world.resource::<CreaturesConfigHandle>().get().person();
    crate::fauna::PartyResolution {
        equipment,
        coverage,
        wear,
        intrinsic,
        tuning: combat.expedition_tuning(),
        hunt_injury_damage_per_animal: combat.hunt_injury_damage_per_animal,
        drives_known,
    }
    .party_against(crate::equipment_config::Quarry::Mass(quarry_body_mass))
}

/// The haul half of [`query_hunting_party`] — the kit's *sled* tier at the band's live wear. Both
/// halves have to move together: a bare-handed fight beside a kitted haul would promise a party that
/// kills nothing and drags it home fast.
fn query_per_worker_haul(
    equipment: &EquipmentConfig,
    coverage: &crate::equipment_config::KitCoverage,
    wear: &BandEquipment,
    carry: &crate::carry::CarryConfig,
) -> f32 {
    // **Weighted across the crews** — a party short of sleds hauls at the mean of what its people
    // are actually dragging, not at the tier the best-equipped of them has.
    coverage.weighted_rate(|kit| equipment.hunt_per_worker_biomass_capacity(carry, kit, wear))
}

/// **A raiding party as it would leave this band** — the fight it puts up and the haul it drags,
/// resolved on the kit the launch issues it ([`BandEquipment::party_issue`] off `band_ledger`, the
/// home band's live gear) and through the same coverage, party resolution and haul rate
/// `advance_expeditions` reads a live party through. The ONE seam every pre-launch quote of a raid
/// goes through — the launch line and the compose sheet's query alike — so a quote cannot promise
/// gear the launch will not hand over.
pub fn issued_raid_party(
    world: &World,
    band_ledger: &BandEquipment,
    kit: &crate::equipment_config::KitChoice,
    party_workers: u32,
    quarry_body_mass: f32,
    faction: FactionId,
) -> (HuntingParty, f32) {
    let equipment = world.resource::<EquipmentConfigHandle>().get();
    let issued = band_ledger.party_issue(&equipment, kit, party_workers);
    let coverage = equipment.coverage(kit, party_workers as f32, &issued);
    (
        query_hunting_party(
            world,
            &equipment,
            &coverage,
            &issued,
            quarry_body_mass,
            // The raid's people are the home band's: they drive if their faction has learned to.
            crate::roaming_skills::world_faction_knows(
                world,
                faction,
                crate::roaming_skills::DRIVES_DISCOVERY_ID,
            ),
        ),
        query_per_worker_haul(
            &equipment,
            &coverage,
            &issued,
            &crate::carry::faction_carry(world, faction),
        ),
    )
}

/// Answer a denial-raid forecast: the exact party the query names, plus the party the sheet opens on.
///
/// **Two evaluations, because they answer two questions.** `at_composed` is the single-point
/// projection at the party the player has dialled; `party_needed` is a property of the *herd*
/// against this kit — the smallest quoted party whose own row succeeds — and it can only be read
/// off the quoted axis, which is what [`seeded_denial_party_for`] walks. Recomputing it from the
/// closed form instead would reintroduce exactly the bug that seam exists to prevent: the closed
/// form is linear in the party and therefore blind to the whole-animal quantiser, to the fight, and
/// to the engagement floor.
fn answer_denial_raid_forecast(world: &mut World, ask: &DenialRaidForecastQuery) -> QueryReply {
    let resolved = match resolve_ask(
        world,
        ask.faction_id,
        ask.band_id,
        &ask.herd_id,
        &ask.kit_id,
        ask.party_workers,
    ) {
        Ok(resolved) => resolved,
        Err(failure) => return failure,
    };

    let fauna = world.resource::<FaunaConfigHandle>().get();
    let expedition = world.resource::<ExpeditionConfigHandle>().get();
    // The reported band's width — a readout lever, so widening it cannot move an animal.
    let range_sigmas = world
        .resource::<CombatConfigHandle>()
        .get()
        .forecast_range_sigmas;

    let carry = crate::carry::faction_carry(world, FactionId(ask.faction_id));
    let forecast = denial_forecast(
        ask.party_workers,
        &resolved.herd,
        &fauna,
        resolved.per_worker_haul,
        &expedition,
        &carry,
        &resolved.party,
        range_sigmas,
    );
    let party_needed = seeded_denial_party_for(
        &resolved.herd,
        &fauna,
        &expedition,
        &carry,
        &resolved.party,
        resolved.per_worker_haul,
        range_sigmas,
        ask.max_party_workers,
    );

    QueryReply::DenialRaidForecast(DenialRaidForecastReply {
        at_composed: DenialRow {
            party_workers: ask.party_workers,
            turns_to_collapse: forecast.turns_to_collapse.unwrap_or(NEVER_PAST_RECOVERY),
            turns_to_collapse_low: forecast
                .turns_to_collapse_low
                .unwrap_or(NEVER_PAST_RECOVERY),
            turns_to_collapse_high: forecast
                .turns_to_collapse_high
                .unwrap_or(NEVER_PAST_RECOVERY),
            outcome: forecast.outcome.as_str().to_string(),
            animals_killed: forecast.animals_killed,
            delivered_food: forecast.delivered_food,
            wasted_food: forecast.wasted_food,
            // What the raid lands, per material — the whole payload on an inedible quarry.
            delivered_material: forecast
                .delivered_material
                .iter()
                .map(|payoff| sim_runtime::commands::MaterialPayoff {
                    material_id: payoff.material.clone(),
                    amount: payoff.amount,
                })
                .collect(),
        },
        party_needed,
    })
}

/// **THE HUNT TAKE CURVE** — one row per crew size, answering *"if I put N herders on this herd,
/// how many animals a turn do they bring down?"* for every N the panel's stepper can reach.
///
/// # The rows are a RATE — animals per turn, not bodies next turn
///
/// [`crate::fauna::HuntFight::expected_brought_down`], never `brought_down`. The distinction is the
/// whole-animal quantiser, and publishing the quantised side of it is a defect rather than a
/// rounding preference: a Wild Aurochs (`defense 6`, `durability 150`, `engage_rate 0.17`) is
/// engaged one animal at a time by every crew from 1 to 11, so `stayed` is `0.8` and the blow is
/// capped at `120` damage against a `150`-durability body — `floor(damage / durability)` is **`0`
/// for every one of them**, and the panel printed *"≈0 animals/turn"* for a crew genuinely taking
/// `0.75`. It is a plateau, not a near-miss: no equipment level moves it, because the cap is the
/// body in front of the party rather than the party's damage.
///
/// **The sim already knew.** [`crate::fauna::project_realized_hunt`] resolves the fight *inside* its
/// forward loop and carries the wound ledger between turns for exactly this reason — *"a
/// sub-threshold party brings down nothing for several turns and then a whole animal, and a
/// projection that froze the first turn's answer would quote zero forever"*. A curve is one frozen
/// turn by construction, so it must publish the rate the ledger integrates rather than the turn's
/// floored count.
///
/// # How it relates to `SourceYield::realized`, and why they are not the same number
///
/// Both are per-turn expectations of the same take and they agree closely, but they are **not**
/// interchangeable and neither is derivable from the other:
///
/// - **This curve** is the *instantaneous* rate at the herd's **current** stock —
///   `min(w × expected_damage_per_blow × lethality / durability, stayed)`, where `stayed` already carries
///   the retreat and the escapement room. One turn, evaluated at three quantiles, for every crew.
/// - **[`crate::fauna::project_realized_hunt`]** is a *forward average over a changing stock*: it
///   walks `hunt.forecast_horizon_turns` turns of regrow → take, so the herd it is quoting is not
///   the herd it started from, and it additionally caps each turn by the crew's carry throughput.
///   It also sums the **quantised** kills, so up to one unfinished body sits on the ledger when the
///   horizon ends and is never counted.
///
/// So `realized` runs **at or below** the curve on a stock the take is drawing down, and trails it
/// by up to `1 / horizon` animals a turn from the unfinished body alone. `the_curve_and_realized_
/// agree_on_a_stable_stock` pins that relationship on a fixture where the drawdown is negligible;
/// it is a documented, tested gap rather than a coincidence, and the two must never be published as
/// one figure.
///
/// # Why a curve and not a per-hunter rate
///
/// Because the take is **not linear in crew size**, and measuring the shipped roster is what
/// established that rather than an argument about it. The take is
/// `min(w × fight_rate, max(floor(w × engage_rate), 1) × stay_fraction)`: the fight half is exactly
/// linear in the crew, the engagement half is a **staircase** that is flat across whole runs of crew
/// sizes and steps at integer boundaries, and which of the two binds changes *within* the stepper's
/// own range. On the shipped Wild Boar (`engage_rate 0.33`) crews of 1 through 6 all bring down
/// `0.75` animals/turn — a per-hunter reading spanning 6× across six adjacent stepper positions. On
/// Wild Aurochs the binding term flips from the fight to the engagement between crews 8 and 11 and
/// back at 12, so even sampling the endpoints would miss a 28% error sitting between them.
///
/// A scalar cannot carry that, and the **band** cannot be carried by one either: both stochastic
/// stages are binomials, so the spread is `O(√w)` and *shrinks* per hunter as the crew grows. A harmless
/// quarry or a pen collapses to a point and no test would notice the difference — which is exactly
/// why it must not be published in a shape that is only correct for one kind of quarry.
///
/// # The reply also says WHY the rows stop rising
///
/// A plateau is either the **herd** out of room or the **band** out of weapons, and the rows cannot
/// tell them apart — on a band short of spears the curve rises once per armed hunter and then goes
/// flat. So the reply carries [`crate::fauna::hunt_armed_crew`] beside them, plus the id of the item
/// in the resolved kit that supplies the attack, which the client may not infer for itself: a kit
/// roster says what a kit *carries*, never what each item is *for*.
///
/// # It is the RESIDENT band's answer, at the base tuning
///
/// [`answer_denial_raid_forecast`] prices a **detached** party at
/// [`crate::combat_config::CombatConfig::expedition_tuning`] (1.5× lethality as shipped), because a
/// raid far from home is bloodier. A band hunting its own range is not on a raid, so the party here
/// resolves at the base tuning — the same one `advance_labor_allocation`'s Hunt arm fights at. The
/// two differ by half again in the fight term; borrowing the raid sheet's rows for this panel would
/// have been wrong by that much.
///
/// # The party is re-resolved per crew size, and that is a term rather than an accident
///
/// [`crate::equipment_config::EquipmentConfig::coverage`] divides the kit the band actually holds
/// across the people sent, so a band with five spears fields a different *mix* at four hunters than
/// at twelve — a third source of curvature, and it lands in the curve for free because each row
/// builds its own party.
fn answer_hunt_crew_take(world: &mut World, ask: &HuntCrewTakeQuery) -> QueryReply {
    if !floor_is_valid(ask.floor) {
        return query_failure(query_error::INVALID_FLOOR);
    }
    // **AND THE LOOP BOUND IS VALIDATED LIKE THE FLOOR IS** — `max_workers` is fed straight into
    // `hunt_crew_take_curve`'s `1..=max_workers`, whose body resolves a kit coverage and three
    // engagements per crew and materialises one reply row each. Every other field on this ask is
    // checked (`floor_is_valid`, `resolve_quarry_and_kit`); this one was not, so a client bug
    // sending `u32::MAX` wedged the command thread and allocated tens of gigabytes answering a
    // question about a band that cannot exist.
    if ask.max_workers > MAX_CREW_TAKE_WORKERS {
        return query_failure(query_error::INVALID_CREW);
    }
    let AskedQuarry {
        herd,
        wear,
        kit,
        other_rows,
        priority,
    } = match resolve_quarry_and_kit(
        world,
        ask.faction_id,
        ask.band_id,
        &ask.herd_id,
        &ask.kit_id,
    ) {
        Ok(resolved) => resolved,
        Err(failure) => return failure,
    };
    let band_tile = band_tile_of(world, FactionId(ask.faction_id), ask.band_id);
    // **A `follow` ASK PRICES THE CREW A NEED ROW WOULD MUSTER** - over the gear the musterable pool
    // would carry (`hunt_by_need::MusterPricing`), the pricing the turn, the capture and the craft
    // pass use, so the sheet's "Sends N" is what the row then sends.
    let scene = if ask.follow {
        muster_scene(world, FactionId(ask.faction_id), ask.band_id)
    } else {
        None
    };
    // Only a `follow` ask reads the donors' geometry; an ordinary ask needs none of it, and a
    // hand-built world without a map has none to give.
    let labor = world.resource::<LaborConfigHandle>().get();
    let grid = (
        world
            .get_resource::<crate::resources::TileRegistry>()
            .map_or(0, |tiles| tiles.width),
        world
            .get_resource::<crate::SimulationConfig>()
            .is_some_and(|config| config.map_topology.wrap_horizontal),
    );
    let Some(herds) = world.get_resource::<HerdRegistry>() else {
        return query_failure(query_error::UNKNOWN_HERD);
    };
    let is_local = |target: &crate::components::LaborTarget| {
        crate::hunt_by_need::source_is_local(
            target,
            herds,
            scene.as_ref().and_then(|scene| scene.band_pos),
            &labor,
            grid,
        )
    };
    let herd_row = crate::components::LaborTarget::Hunt {
        fauna_id: ask.herd_id.clone(),
        floor: SOURCE_IS_KEYED_BY_QUARRY_ALONE,
        move_with_herd: true,
    };
    let pricing = scene
        .as_ref()
        .map(|scene| crate::hunt_by_need::MusterPricing {
            allocation: &scene.allocation,
            target: &herd_row,
            need_idx: scene
                .allocation
                .assignments
                .iter()
                .position(|row| row.target.same_source(&herd_row))
                .unwrap_or(crate::hunt_by_need::NO_NEED_ROW),
            idle: scene.idle,
            is_local: &is_local,
            bench: scene.bench.clone(),
            claims: &scene.claims,
        });
    // **A `follow` ASK'S CAP IS A CEILING, NOT THE POOL**: locality is geometric, so the client
    // cannot count the musterable hands; the server clamps to them.
    let max_workers = pricing.as_ref().map_or(ask.max_workers, |pricing| {
        ask.max_workers.min(pricing.allocation.musterable_pool(
            pricing.idle,
            pricing.need_idx,
            pricing.is_local,
            pricing.bench.as_ref(),
        ))
    });
    let equipment = world.resource::<EquipmentConfigHandle>().get();
    let carry = crate::carry::faction_carry(world, FactionId(ask.faction_id));
    // **A HYPOTHETICAL KIT**: the band is priced as if it held `max_workers` fresh units of every
    // item the kit carries and no other row competed for them - the question an outfitting window
    // asks before any kit is held. The live wear and the competing rows are replaced, not blended.
    let (wear, other_rows) = if ask.assume_kit_held {
        (held_ledger(&equipment, &kit, ask.max_workers), Vec::new())
    } else {
        (wear, other_rows)
    };
    let fauna = world.resource::<FaunaConfigHandle>().get();
    let combat = world.resource::<CombatConfigHandle>().get();
    let intrinsic = world.resource::<CreaturesConfigHandle>().get().person();
    // **THE ONE PRODUCER** ([`crate::fauna::hunt_crew_take_curve`]) — the same call the capture makes
    // to publish an assigned row's `hunt_useful_workers`, so the rows this reply ships and the cap
    // the Work board reads cannot be two different arithmetics. This half is only the transport.
    let inputs = crate::fauna::HuntCrewCurveInputs {
        herd: &herd,
        fauna: &fauna,
        equipment: &equipment,
        kit: &kit,
        wear: &wear,
        // **The rows this crew competes with for that ledger**, so every row of the curve is armed
        // from its own share of it — the share moves with the crew size, which is why the rows
        // travel rather than a budget (`fauna::HuntCrewCurveInputs::other_rows`).
        other_rows: &other_rows,
        muster: pricing.as_ref(),
        // **Settled at the row's own rank** — the band's items go High, then Normal, then Low.
        priority,
        intrinsic,
        // **BASE, not `expedition_tuning`** — see this function's doc.
        tuning: combat.tuning(),
        hunt_injury_damage_per_animal: combat.hunt_injury_damage_per_animal,
        // The reported band's width — the same readout lever every other quantile pair on this
        // channel is drawn at (`combat_config.forecast_range_sigmas`).
        range_sigmas: combat.forecast_range_sigmas,
        floor: ask.floor,
        // A **corralled** quarry is collected rather than stalked, and its curve's crew term is the
        // keepers' own throughput off this baseline. A stalked one never reads it.
        carry: &carry,
        max_workers,
        camp_kill: crate::hunt_by_need::camp_kill_hunt(&herd_row, herds, band_tile, &labor, grid),
        drives_known: crate::roaming_skills::world_faction_knows(
            world,
            FactionId(ask.faction_id),
            crate::roaming_skills::DRIVES_DISCOVERY_ID,
        ),
        // **Each row is what its crew collects after keeping** (`docs/plan_site_crews.md` §2.2) —
        // the deposit curve's rule ([`crate::extraction::deposit_crew_quote`]).
        keeping: crate::fauna::herd_crew_keeping_next_turn(
            &herd,
            &fauna,
            &world
                .resource::<crate::intensification::LadderConfigHandle>()
                .get(),
            None,
        ),
    };
    let curve = crate::fauna::hunt_crew_take_curve(&inputs);
    // **AND ONCE THE RUNG IS FINISHED** — the same crews on the herd as it will stand when the rung
    // in flight (or the next one up) is done, its keeping re-struck at that rung and netted exactly
    // as today's is: the compose sheet's *once tamed / once corralled* figure. `None` where the herd
    // has no rung left to climb, or its species cannot climb it.
    let ladder = world
        .resource::<crate::intensification::LadderConfigHandle>()
        .get();
    let pen_site = herd
        .pen_site
        .or_else(|| crate::fauna::pen_site_in_world(world, &herd, band_tile?));
    let raised = herd_once_raised(&herd, &ladder, FactionId(ask.faction_id), pen_site);
    let raised_keeping = raised.as_ref().and_then(|raised| {
        crate::fauna::herd_crew_keeping_next_turn(raised, &fauna, &ladder, None)
    });
    let raised_curve = raised.as_ref().map(|raised| {
        crate::fauna::hunt_crew_take_curve(&crate::fauna::HuntCrewCurveInputs {
            herd: raised,
            keeping: raised_keeping,
            ..inputs
        })
    });
    // **WHY THE CURVE STOPS WHERE IT DOES** — the rows say *that* another hand buys nothing, never
    // *why*, and on a band short of spears the plateau is the count of armed hunters rather than
    // anything about the herd. Both halves of that sentence are read off the inputs already in
    // hand: the count from the same coverage the curve's last row was built from
    // ([`crate::fauna::hunt_armed_crew`]), and the weapon's name from the resolved kit — which the
    // client may not infer, because a kit roster says what a kit carries and never what each item
    // is for.
    let armed_crew = crate::fauna::hunt_armed_crew(&inputs);
    let weapon_item_id = equipment
        .attack_item_id(&kit, &wear)
        .unwrap_or_default()
        .to_string();
    let mut per_crew: Vec<HuntCrewTakeRow> = curve
        .into_iter()
        .enumerate()
        .map(|(index, row)| {
            let (next_rung_animals_likely, next_rung_keep_hands) = match &raised_curve {
                Some(raised_curve) => (
                    raised_curve
                        .get(index)
                        .map_or(NOTHING_TAKEN_ONCE_RAISED, |raised_row| raised_row.likely),
                    crate::fauna::crew_keep_hands(raised_keeping, &equipment, &wear, row.workers),
                ),
                None => (NOTHING_TAKEN_ONCE_RAISED, crate::fauna::NO_HANDS),
            };
            HuntCrewTakeRow {
                workers: row.workers,
                animals_low: row.low,
                animals_likely: row.likely,
                animals_high: row.high,
                // **The hands this crew keeps the herd with** — the split each row's take is
                // struck on (`HuntCrewCurveInputs::keeping`).
                keep_hands: crate::fauna::crew_keep_hands(
                    inputs.keeping,
                    &equipment,
                    &wear,
                    row.workers,
                ),
                next_rung_animals_likely,
                next_rung_keep_hands,
                // Filled below, once the world's borrows are released.
                home_animals_likely: row.likely,
                home_eaten_animals_likely: row.likely,
                home_first_load_turn: NO_LOAD_WITHIN_THE_HORIZON,
            }
        })
        .collect();
    // **WHAT EACH CREW LANDS AT HOME** - the work-party caravan's rate through the same
    // `work_party_forecast` the compose sheet's `rate_home`, the seed and the turn answer through,
    // asked once per crew size. Inside the apron nothing walks and the home rate IS the take at
    // the source; past it the row is the rate that lands after the walk out, the porters and the
    // rot. A `follow` ask prices a camp kill, which is local by construction.
    if !ask.follow {
        let food_per_animal = crate::fauna::herd_food_per_animal(&herd, &fauna);
        let held_units = ask.assume_kit_held.then_some(ask.max_workers);
        for row in &mut per_crew {
            let party_ask = WorkPartyForecastQuery {
                faction_id: ask.faction_id,
                band_id: ask.band_id,
                source: WorkPartySource::Hunt {
                    herd_id: ask.herd_id.clone(),
                },
                kit_id: ask.kit_id.clone(),
                workers: row.workers,
                floor: ask.floor,
            };
            if let QueryReply::WorkPartyForecast(landed) = work_party_forecast(
                world,
                &party_ask,
                RungAsked::AsItStands,
                &mut TakeAccounts::default(),
                held_units,
            ) {
                if landed.posts_a_party && food_per_animal > 0.0 {
                    row.home_animals_likely = landed.rate_home / food_per_animal;
                    row.home_eaten_animals_likely = row.home_animals_likely * landed.eaten_fraction;
                    row.home_first_load_turn = landed.first_load_turn;
                }
            }
        }
    }
    QueryReply::HuntCrewTake(HuntCrewTakeReply {
        per_crew,
        armed_crew,
        weapon_item_id,
    })
}

/// ⛔ **THE DEPOSIT COMPOSE SHEET'S QUESTION, ANSWERED BY THE TAKE'S OWN FUNCTIONS** (#663) — one row
/// per crew size with this turn's geared, reach-capped cut at the held rung, the workers holding
/// that rung's tool, and the cut once the working is raised one rung.
///
/// **Each row is [`crate::extraction::deposit_crew_quote`]**: the crew is a prospective row,
/// competing with the band's other rows for each tool and losing what the pools were issued — the
/// ration the turn arms from — and the take runs through `deposit_take`
/// at the working **as the next turn will find it** (renewed on a clone, the seed's rule). So
/// committing crew `n` with this kit and resolving pays row `n`'s `take`.
///
/// **An unopened working is derived**, never refused: full stock at the tile's capacity on its
/// branch's free floor (`DepositSource::opening`, the capture's own rule), because the commonest
/// sheet is a crew about to be put on fresh ground. Ground holding none of the material is
/// `unknown_deposit`.
///
/// **Past the band's work range the take is quoted AT THE SOURCE, exactly as inside it.** A far
/// working posts a work party (`crate::work_party`) and its crew cuts the working as any crew does —
/// the turn prices that cut at the hands present, through the same `deposit_take` — so a row here is
/// the cut a crew of that size makes standing at the deposit. What reaches home, delayed by the walk,
/// is the work-party query's answer (`WorkPartySource::Extract`), not this one's. `in_range` is a
/// plain fact on the reply (true inside the apron) and zeroes nothing — the hunt crew-take curve's
/// rule, which has no range gate at all.
/// **THE PATCH'S TAKE AT EVERY CREW SIZE, AFTER KEEPING** — one row per crew `1..=max_workers`, each
/// the work-party forecast's own `take_next_turn` and `keep_hands` at that crew
/// ([`answer_work_party_forecast`]), so the curve and the single-crew answer are one arithmetic: the
/// crew keeps the patch first and gathers with the rest, at its share of the band's baskets and its
/// row's Priority (`docs/plan_site_crews.md` §2.1).
fn answer_forage_crew_take(
    world: &mut World,
    ask: &sim_runtime::ForageCrewTakeQuery,
) -> QueryReply {
    if ask.max_workers > MAX_CREW_TAKE_WORKERS {
        return query_failure(query_error::INVALID_CREW);
    }
    let mut per_crew = Vec::with_capacity(ask.max_workers as usize);
    for workers in 1..=ask.max_workers {
        let one = WorkPartyForecastQuery {
            faction_id: ask.faction_id,
            band_id: ask.band_id,
            source: WorkPartySource::Forage {
                x: ask.x,
                y: ask.y,
                take_species: ask.take_species.clone(),
            },
            kit_id: ask.kit_id.clone(),
            workers,
            floor: ask.floor,
        };
        let (take, keep_hands) = match answer_work_party_forecast(
            world,
            &one,
            RungAsked::AsItStands,
            &mut TakeAccounts::default(),
        ) {
            QueryReply::WorkPartyForecast(answer) => (answer.take_next_turn, answer.keep_hands),
            refusal => return refusal,
        };
        // **AND ONCE THE RUNG IS FINISHED** — the same crew's take and keeping on the finished
        // rung, its bill netted exactly as today's is, priced for the crop the ground would be
        // committed to: the compose sheet's *once sown* figure, every account of it.
        let mut next_rung = TakeAccounts::default();
        let (next_rung_take, next_rung_keep_hands) = match answer_work_party_forecast(
            world,
            &one,
            RungAsked::NextRung { crop: &ask.crop },
            &mut next_rung,
        ) {
            QueryReply::WorkPartyForecast(answer) => (answer.take_next_turn, answer.keep_hands),
            refusal => return refusal,
        };
        per_crew.push(sim_runtime::ForageCrewTakeRow {
            workers,
            take,
            keep_hands,
            next_rung_take,
            next_rung_keep_hands,
            next_rung_fodder: next_rung.fodder,
            next_rung_materials: next_rung.materials,
        });
    }
    QueryReply::ForageCrewTake(sim_runtime::ForageCrewTakeReply { per_crew })
}

fn answer_deposit_crew_take(world: &mut World, ask: &DepositCrewTakeQuery) -> QueryReply {
    if !floor_is_valid(ask.floor) {
        return query_failure(query_error::INVALID_FLOOR);
    }
    if ask.max_workers > MAX_CREW_TAKE_WORKERS {
        return query_failure(query_error::INVALID_CREW);
    }
    let wanted = BandId(ask.band_id);
    let faction = FactionId(ask.faction_id);
    let Some(band) = world
        .query::<(bevy::prelude::Entity, &BandId, &PopulationCohort)>()
        .iter(world)
        .find(|(_, id, cohort)| **id == wanted && cohort.faction == faction)
        .map(|(entity, _, _)| entity)
    else {
        return query_failure(query_error::UNKNOWN_BAND);
    };
    let current_tile = world
        .get::<PopulationCohort>(band)
        .expect("the band was found by its cohort")
        .current_tile;
    let Some(band_pos) = world
        .get::<crate::components::Tile>(current_tile)
        .map(|tile| tile.position)
    else {
        return query_failure(query_error::UNKNOWN_BAND);
    };
    let wear = world
        .get::<BandEquipment>(band)
        .cloned()
        .unwrap_or_default();
    let allocation = world
        .get::<crate::components::LaborAllocation>(band)
        .cloned()
        .unwrap_or_default();
    let equipment = world.resource::<EquipmentConfigHandle>().get();
    let kit = match equipment.resolve_kit_for_job(Some(&ask.kit_id), KitJob::Extraction) {
        Ok(kit) => kit,
        Err(crate::equipment_config::KitSelectionError::Unknown { .. }) => {
            return query_failure(query_error::UNKNOWN_KIT)
        }
        Err(crate::equipment_config::KitSelectionError::WrongJob { .. }) => {
            return query_failure(query_error::KIT_WRONG_JOB)
        }
    };
    let tile = bevy::math::UVec2::new(ask.x, ask.y);
    let registry = world.resource::<crate::resources::TileRegistry>();
    let Some(ground) = registry
        .index(ask.x, ask.y)
        .and_then(|entity| world.get::<crate::components::Tile>(entity))
        .cloned()
    else {
        return query_failure(query_error::UNKNOWN_DEPOSIT);
    };
    let grid_width = registry.width;
    let extraction = world
        .resource::<crate::extraction_config::ExtractionConfigHandle>()
        .get();
    let ladder = world
        .resource::<crate::intensification::LadderConfigHandle>()
        .get();
    let capacity = crate::extraction::tile_deposit_capacity(&extraction, &ask.material, &ground);
    let Some(branch) = crate::extraction::deposit_branch(&extraction, &ask.material)
        .filter(|_| capacity > crate::extraction_config::NO_DEPOSIT)
    else {
        return query_failure(query_error::UNKNOWN_DEPOSIT);
    };
    let deposits = world.resource::<crate::extraction::DepositRegistry>();
    // **THE WORKING AS THE NEXT TURN WILL FIND IT** — the live one or the derived opening, renewed on
    // a clone: the turn regrows in Logistics before it cuts.
    let mut working = deposits
        .source(tile, &ask.material)
        .cloned()
        .unwrap_or_else(|| {
            crate::extraction::DepositSource::opening(
                tile,
                &ask.material,
                capacity,
                crate::intensification::RungStanding::unstarted_on(&ladder, branch),
            )
        });
    crate::extraction::renew_deposit(&mut working, &ground, &extraction, &ladder);
    let held_rung = working.rung();
    let wrap = world
        .resource::<crate::SimulationConfig>()
        .map_topology
        .wrap_horizontal;
    let labor = world.resource::<LaborConfigHandle>().get();
    // **What the crew can carry off, per unit of haul** — the hunt's carry over the material's
    // weight, a cap on every row's cut ([`crate::extraction::CrewLift`]).
    let Some(carry) = crate::extraction::DepositCarry::of(
        &crate::carry::faction_carry(world, FactionId(ask.faction_id)),
        &world
            .resource::<crate::materials_config::MaterialsConfigHandle>()
            .get(),
        &ask.material,
    ) else {
        return query_failure(query_error::UNKNOWN_DEPOSIT);
    };
    let work_range = labor.band_work_range;
    let in_range =
        crate::grid_utils::hex_distance_wrapped(band_pos, tile, grid_width, wrap) <= work_range;
    let target = crate::components::LaborTarget::Extract {
        tile,
        material: ask.material.clone(),
        floor: ask.floor,
    };
    // **Every committed row's claim, struck the way the turn strikes it** ([`crate::take_claims`]).
    let claims = crate::take_claims::with_world_sources(world, faction, |sources| {
        crate::take_claims::row_claims(sources, &allocation, &wear).claims
    });
    let per_crew = (1..=ask.max_workers)
        .map(|workers| {
            let quote = crate::extraction::deposit_crew_quote(
                &equipment,
                &ladder,
                &extraction,
                &allocation,
                &claims,
                &target,
                &kit,
                workers,
                &wear,
                &working,
                &ground,
                &carry,
            );
            DepositCrewTakeRow {
                workers,
                take: quote.take,
                armed_workers: quote.armed_workers,
                next_rung_take: quote.next_rung_take,
                keep_hands: quote.keep_hands,
            }
        })
        .collect();
    QueryReply::DepositCrewTake(DepositCrewTakeReply {
        per_crew,
        held_rung: held_rung.wire_key(),
        next_rung: ladder
            .above_id(held_rung)
            .map(|rung| rung.wire_key())
            .unwrap_or_default(),
        in_range,
    })
}

/// **THE LARGEST CREW A TAKE CURVE MAY BE ASKED ABOUT.** The reply is one row per crew over
/// `1..=max_workers`, so both the work and the allocation are linear in the ask — and the domain the
/// number *means* is a band's own crew pool, which is its working population. A thousand hunters on
/// one herd is already an order of magnitude past anything the demographics produce, so the bound
/// refuses nonsense without ever refusing play.
///
/// **A refusal, not a clamp** — the rule `floor_is_valid` follows at the same boundary: silently
/// answering a smaller crew than was asked about would hand a client a curve whose last row is not
/// the plateau it thinks it is.
const MAX_CREW_TAKE_WORKERS: u32 = 1_000;

/// ⛔ **THE WORK ROW'S QUESTION, ANSWERED BY THE TURN'S OWN CARAVAN** — `netRateHome`, the walk, the
/// hunters on the road and the first landing, for one exact (band, source, kit, crew, floor).
///
/// **Every term is resolved through the seam the turn resolves it through**, which is the whole of
/// why the compose sheet and the assigned row it becomes quote one number: the walk off
/// [`crate::work_party::resolve_walk`], the pricing off [`crate::work_party::CaravanPricing`] beside
/// the band's other rows, the party off the band's **standing** posting on this source when it has
/// one (so asking about a live posting answers from where that posting actually is), and the
/// stepping off [`crate::work_party::forecast_caravan`] through the web's own projection.
///
/// **Inside the band's work range nothing is posted**, and the answer is the ordinary local row's
/// steady rate with every walk field at zero — the local identity, asked for.
///
/// **Every web, one question**: a herd, a patch or a deposit. A deposit's `rate_home` is in its
/// material's own units, and its pack is the haul carry over the material's weight
/// ([`crate::work_party::material_pack`]); ground holding none of the material is refused
/// `unknown_deposit`.
///
/// It fights at the **base** tuning, like the crew-take curve and unlike the raid sheet: a party is
/// the band's own people hunting their range, not a detached expedition.
/// **What a source with no rung left to climb takes once "raised"** — nothing, stated rather than
/// guessed (the forage twin answers the same `0` through an empty work-party reply).
const NOTHING_TAKEN_ONCE_RAISED: f32 = 0.0;

/// **THE HERD ONCE THE RUNG IT IS CLIMBING IS FINISHED** — the animal twin of [`patch_once_raised`]:
/// the rung in flight, or the next one up where nothing is in flight, finished on a clone. A pen is
/// seated through [`crate::fauna::Herd::corral_at`] (which refuses a species that cannot be penned);
/// the pastoral rung is seated at its top and the herd owned by the asking faction, taming being
/// what claims a herd. The bill is cleared so the keeping re-strikes at the finished rung. `None` at
/// the top of the branch or where the species' husbandry ceiling forbids the rung.
fn herd_once_raised(
    herd: &crate::fauna::Herd,
    ladder: &crate::intensification::LadderConfig,
    faction: FactionId,
    pen_site: Option<bevy::math::UVec2>,
) -> Option<crate::fauna::Herd> {
    use crate::intensification::RungTrait;
    let standing = herd.standing();
    let rung = standing
        .raising
        .or_else(|| ladder.above_id(standing.held))?;
    let mut raised = herd.clone();
    raised.upkeep_demanded = None;
    raised.owner.get_or_insert(faction);
    // **What the rung IS decides how it is seated** (its traits, never its name): an `enclosed`
    // rung is a pen, laid through `corral_at`; a `domesticated` one is seated at its top when the
    // species' ceiling allows taming.
    let traits = ladder.rung(rung).trait_set();
    if traits.has(RungTrait::Enclosed) {
        // The pen goes where the chooser puts it (the site stamped at queue time, else the one the
        // asking band's range would pick), never where the herd stands.
        let tile = pen_site.unwrap_or(raised.current_pos);
        raised.corral_at(tile, ladder).then_some(raised)
    } else if traits.has(RungTrait::Domesticated) && raised.can_domesticate(ladder) {
        let (base, width) = raised.rung_span(rung, ladder);
        raised.set_ladder_position(base + width, ladder);
        Some(raised)
    } else {
        None
    }
}

/// **WHICH RUNG A FORAGE ASK IS PRICED ON** — the patch as it stands, or as it will stand once the
/// rung in flight (or, with none, the next rung up) is finished: the compose sheet's *once sown /
/// once tended* figure ([`sim_runtime::ForageCrewTakeRow::next_rung_take`]).
///
/// `NextRung` names the crop an **uncommitted** patch would be committed to (`""` = the one the sim
/// would settle on, [`crate::forage::default_species_for_rung`]); a committed patch ignores it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum RungAsked<'a> {
    AsItStands,
    NextRung { crop: &'a str },
}

/// **WHAT THE ASKED CREW'S NEXT-TURN TAKE PAYS BESIDES FOOD** — the fodder and the per-material
/// vector of the same take, filled by [`answer_work_party_forecast`] on a forage ask and read by the
/// crew curve's next-rung half. Fodder is the **credited** figure: `0` where the sim would refuse
/// it, exactly as the labor arm's credit does.
#[derive(Debug, Clone, Default, PartialEq)]
struct TakeAccounts {
    fodder: f32,
    materials: Vec<sim_runtime::commands::MaterialPayoff>,
}

/// **THE PATCH ONCE THE RUNG IT IS CLIMBING IS FINISHED** — the rung in flight, or the next one up
/// where nothing is in flight, seated at that rung's top on a clone, at the capacity the rung buys
/// ([`crate::forage::patch_carrying_capacity`]) and with its keeping bill re-struck at that rung
/// (the stamp cleared, so the bill is the finished rung's, not today's interpolated one). The stand
/// itself is unchanged: finishing a rung does not grow a crop. `None` at the top of the branch.
fn patch_once_raised(
    patch: &crate::forage::ForagePatch,
    ladder: &crate::intensification::LadderConfig,
    forage: &crate::labor_config::ForageLaborConfig,
    tile_capacity: Option<f32>,
) -> Option<crate::forage::ForagePatch> {
    let standing = patch.standing();
    let rung = standing
        .raising
        .or_else(|| ladder.above_id(standing.held))?;
    let (base, width) = crate::forage::patch_rung_span(patch, rung, ladder);
    let mut raised = patch.clone();
    raised.set_ladder_position(base + width, ladder);
    raised.upkeep_demanded = None;
    raised.carrying_capacity = crate::forage::patch_carrying_capacity(
        crate::forage::patch_land_capacity(patch, tile_capacity),
        &raised,
        forage,
    );
    Some(raised)
}

fn answer_work_party_forecast(
    world: &mut World,
    ask: &WorkPartyForecastQuery,
    rung_asked: RungAsked<'_>,
    accounts: &mut TakeAccounts,
) -> QueryReply {
    work_party_forecast(
        world,
        ask,
        rung_asked,
        accounts,
        ASKED_OF_THE_BAND_AS_IT_STANDS,
    )
}

/// **`max_workers` fresh units of every item of `kit`, and nothing else** - the ledger a band that
/// held the kit would show ([`HuntCrewTakeQuery::assume_kit_held`]).
fn held_ledger(
    equipment: &crate::equipment_config::EquipmentConfig,
    kit: &crate::equipment_config::KitChoice,
    units: u32,
) -> BandEquipment {
    let mut held = BandEquipment::default();
    for item_id in kit.uses() {
        if let Some(item) = equipment.item(item_id) {
            held.stock(item_id, units, &item.default_tier().id, None);
        }
    }
    held
}

/// `assumed_units`: `None` prices the band as it stands (its live wear and its rows); `Some(n)`
/// prices it as if it held `n` fresh units of the asked kit and worked no other row - the
/// outfitting window's question, and the hunt crew curve's `assume_kit_held`.
const ASKED_OF_THE_BAND_AS_IT_STANDS: Option<u32> = None;

/// One turn of nothing landing: a row whose first pack does not land inside the horizon.
const NO_LOAD_WITHIN_THE_HORIZON: u32 = 0;

fn work_party_forecast(
    world: &mut World,
    ask: &WorkPartyForecastQuery,
    rung_asked: RungAsked<'_>,
    accounts: &mut TakeAccounts,
    assumed_units: Option<u32>,
) -> QueryReply {
    if !floor_is_valid(ask.floor) {
        return query_failure(query_error::INVALID_FLOOR);
    }
    if ask.workers > MAX_CREW_TAKE_WORKERS {
        return query_failure(query_error::INVALID_CREW);
    }
    let wanted = BandId(ask.band_id);
    let faction = FactionId(ask.faction_id);
    // **The reach this band's people hunt at** (#799) — read once, so every party the forecast
    // resolves fights the engagement the turn's take will.
    let drives_known = crate::roaming_skills::world_faction_knows(
        world,
        faction,
        crate::roaming_skills::DRIVES_DISCOVERY_ID,
    );
    let Some(band) = world
        .query::<(bevy::prelude::Entity, &BandId, &PopulationCohort)>()
        .iter(world)
        .find(|(_, id, cohort)| **id == wanted && cohort.faction == faction)
        .map(|(entity, _, _)| entity)
    else {
        return query_failure(query_error::UNKNOWN_BAND);
    };
    let cohort = world
        .get::<PopulationCohort>(band)
        .expect("the band was found by its cohort")
        .clone();
    let Some(band_pos) = world
        .get::<crate::components::Tile>(cohort.current_tile)
        .map(|tile| tile.position)
    else {
        return query_failure(query_error::UNKNOWN_BAND);
    };
    let wear = world
        .get::<BandEquipment>(band)
        .cloned()
        .unwrap_or_default();
    let allocation = world
        .get::<crate::components::LaborAllocation>(band)
        .cloned()
        .unwrap_or_default();

    let labor = world.resource::<LaborConfigHandle>().get();
    let equipment = world.resource::<EquipmentConfigHandle>().get();
    let fauna = world.resource::<FaunaConfigHandle>().get();
    let flora = world
        .resource::<crate::flora_config::FloraConfigHandle>()
        .get();
    let combat = world.resource::<CombatConfigHandle>().get();
    let intrinsic = world.resource::<CreaturesConfigHandle>().get().person();
    // **How food keeps** (#706) — the caravan's rate home is struck net of transit rot.
    let demographics = world
        .get_resource::<crate::demographics_config::DemographicsConfigHandle>()
        .map_or_else(
            crate::demographics_config::DemographicsConfig::builtin,
            |handle| handle.get(),
        );
    let supply = world
        .resource::<crate::supply_network_config::SupplyNetworkConfigHandle>()
        .get();
    let ladder = world
        .resource::<crate::intensification::LadderConfigHandle>()
        .get();
    let output_multiplier = crate::systems::output_multiplier(
        &cohort,
        &world
            .resource::<crate::wellbeing_config::WellbeingConfigHandle>()
            .get(),
    )
    .to_f32();
    let sim_config = world.resource::<crate::SimulationConfig>();
    let map_seed = sim_config.map_seed;
    let wrap = sim_config.map_topology.wrap_horizontal;
    let tile_registry = world.resource::<crate::resources::TileRegistry>();
    let geometry = (tile_registry.width, tile_registry.height, wrap);
    let horizon = labor.yield_average_horizon_turns;

    // **The source and the job its kit must serve.** A herd id the registry does not carry, a tile
    // with no patch on it, or ground holding none of the asked material, is refused by name.
    enum Asked {
        Hunt(Box<Herd>),
        Forage {
            patch: crate::forage::ForagePatch,
            tile: bevy::math::UVec2,
            take: crate::components::TakeSelection,
        },
        Extract {
            working: crate::extraction::DepositSource,
            ground: crate::components::Tile,
            weight: f32,
        },
    }
    let extraction = world
        .resource::<crate::extraction_config::ExtractionConfigHandle>()
        .get();
    let (asked, target, job) = match &ask.source {
        WorkPartySource::Hunt { herd_id } => {
            let Some(herd) = world.resource::<HerdRegistry>().find(herd_id).cloned() else {
                return query_failure(query_error::UNKNOWN_HERD);
            };
            (
                Asked::Hunt(Box::new(herd)),
                crate::components::LaborTarget::Hunt {
                    fauna_id: herd_id.clone(),
                    floor: ask.floor,
                    move_with_herd: false,
                },
                KitJob::Hunt,
            )
        }
        WorkPartySource::Forage { x, y, take_species } => {
            let tile = bevy::math::UVec2::new(*x, *y);
            let Some(patch) = world
                .resource::<crate::forage::ForageRegistry>()
                .patch(tile)
                .cloned()
            else {
                return query_failure(query_error::UNKNOWN_PATCH);
            };
            // **The patch once its rung is finished**, where the ask wants that figure. A patch at
            // the top of its branch has no rung to finish and answers nothing taken.
            let patch = match rung_asked {
                RungAsked::AsItStands => patch,
                RungAsked::NextRung { crop } => {
                    let ground = world
                        .resource::<crate::resources::TileRegistry>()
                        .index(tile.x, tile.y)
                        .and_then(|entity| world.get::<crate::components::Tile>(entity))
                        .cloned();
                    let tile_capacity = ground
                        .as_ref()
                        .map(|ground| crate::forage::tile_forage_capacity(&labor.forage, ground));
                    let mut patch = patch;
                    // **THE CROP THE GROUND WOULD BE COMMITTED TO** — a commitment reweights the
                    // basket, so an uncommitted patch is priced on the plant the sheet picked when
                    // it grows here, else the one the sim would settle on for that rung. A
                    // committed patch keeps its own.
                    if patch.species.is_none() {
                        let composition = ground
                            .as_ref()
                            .map(|ground| {
                                crate::forage::tile_flora_composition(
                                    &flora,
                                    &labor.forage,
                                    ground,
                                    map_seed,
                                )
                                .into_owned()
                            })
                            .unwrap_or_default();
                        let standing = patch.standing();
                        patch.species = if composition.iter().any(|entry| entry.species == crop) {
                            Some(crop.to_string())
                        } else {
                            standing
                                .raising
                                .or_else(|| ladder.above_id(standing.held))
                                .and_then(|rung| {
                                    crate::forage::default_species_for_rung(
                                        &composition,
                                        &flora,
                                        &ladder,
                                        rung,
                                    )
                                })
                        };
                    }
                    match patch_once_raised(&patch, &ladder, &labor.forage, tile_capacity) {
                        Some(raised) => raised,
                        None => {
                            return QueryReply::WorkPartyForecast(WorkPartyForecastReply::default())
                        }
                    }
                }
            };
            let take = crate::components::TakeSelection::from_keys(take_species);
            (
                Asked::Forage {
                    patch,
                    tile,
                    take: take.clone(),
                },
                crate::components::LaborTarget::Forage {
                    tile,
                    floor: ask.floor,
                    species: None,
                    take_species: take,
                },
                KitJob::Forage,
            )
        }
        WorkPartySource::Extract { x, y, material } => {
            let tile = bevy::math::UVec2::new(*x, *y);
            // **The working a forecast starts from** — the live one, else one derived at the
            // ground's capacity: the construction the assign-time seed reads too.
            let asked = world
                .resource::<crate::resources::TileRegistry>()
                .index(tile.x, tile.y)
                .and_then(|entity| world.get::<crate::components::Tile>(entity))
                .and_then(|ground| {
                    let working = crate::extraction::projected_working(
                        world.resource::<crate::extraction::DepositRegistry>(),
                        tile,
                        material,
                        ground,
                        &extraction,
                        &ladder,
                    )?;
                    let weight = world
                        .resource::<crate::materials_config::MaterialsConfigHandle>()
                        .get()
                        .material(material)?
                        .weight;
                    Some(Asked::Extract {
                        working,
                        ground: ground.clone(),
                        weight,
                    })
                });
            let Some(asked) = asked else {
                return query_failure(query_error::UNKNOWN_DEPOSIT);
            };
            (
                asked,
                crate::components::LaborTarget::Extract {
                    tile,
                    material: material.clone(),
                    floor: ask.floor,
                },
                KitJob::Extraction,
            )
        }
    };
    // **Named, and never defaulted** — the rule every query on this channel follows.
    let kit = match equipment.resolve_kit_for_job(Some(&ask.kit_id), job) {
        Ok(kit) => kit,
        Err(crate::equipment_config::KitSelectionError::Unknown { .. }) => {
            return query_failure(query_error::UNKNOWN_KIT)
        }
        Err(crate::equipment_config::KitSelectionError::WrongJob { .. }) => {
            return query_failure(query_error::KIT_WRONG_JOB)
        }
    };
    // **A band priced as if it held the kit**: the fresh units and no other row competing for them.
    let (wear, allocation) = match assumed_units {
        Some(units) => (
            held_ledger(&equipment, &kit, units),
            crate::components::LaborAllocation::default(),
        ),
        None => (wear, allocation),
    };
    // **The asked crew's planned split and every committed row's claim**, struck the way the turn
    // strikes them ([`crate::take_claims`]).
    let (split, claims) = crate::take_claims::with_world_sources(world, faction, |sources| {
        (
            crate::take_claims::take_kit_claim(
                sources,
                &wear,
                crate::take_claims::declared_on(&allocation, &target),
                &target,
                &kit,
                ask.workers,
            ),
            crate::take_claims::row_claims(sources, &allocation, &wear).claims,
        )
    });
    let pricing = crate::work_party::CaravanPricing::resolve(
        &equipment,
        &kit,
        split.take_hands(ask.workers),
        split.claim,
        allocation.priority_on(&target),
        &wear,
        &allocation.rows_excluding_source(&equipment, &target, &claims),
        &labor,
        &crate::carry::faction_carry(world, FactionId(ask.faction_id)),
    );
    let source_pos = match &asked {
        Asked::Hunt(herd) => herd.position(),
        Asked::Forage { tile, .. } => *tile,
        Asked::Extract { working, .. } => working.tile,
    };
    // **What one worker's tools add to this working's cut**, at the rung it holds — the pricing's
    // own crew-weighted rate, the term the turn's forecast steps with.
    let deposit_gear_per_worker = |working: &crate::extraction::DepositSource| {
        let rung = working.standing().held;
        pricing.deposit_gear_per_worker(&equipment, &wear, rung.branch, &rung.wire_key())
    };
    let walk = crate::work_party::resolve_walk(
        band_pos,
        source_pos,
        &labor,
        &supply,
        world.resource::<crate::routes::RoadRegistry>(),
        &crate::routes::road_access_in_world(world, faction, &ladder),
        crate::routes::max_route_reach_tiles(&ladder),
        geometry,
    );
    // The gather's season and basket, off the tile — the same two readings the labor arm takes.
    let forage_ground = |tile: bevy::math::UVec2| {
        let entity = world
            .resource::<crate::resources::TileRegistry>()
            .index(tile.x, tile.y);
        let seasonal = entity
            .and_then(|entity| world.get::<crate::FoodModuleTag>(entity))
            .map_or(crate::forage::NO_FORAGE_SEASON, |module| {
                module.seasonal_weight.max(0.0)
            });
        // Gathering is site-bound (`forage::gather_season`), as the labor arm reads it.
        let seasonal = crate::forage::gather_season(
            seasonal,
            world
                .resource::<crate::forage::ForageRegistry>()
                .patch(tile),
            entity
                .and_then(|entity| world.get::<crate::components::Tile>(entity))
                .is_some_and(|ground| {
                    crate::forage::wild_ground_refuses_gathering(
                        &ladder,
                        &labor.forage,
                        ground,
                        world.resource::<crate::FoodSiteRegistry>().is_site(tile),
                    )
                }),
        );
        let composition = entity
            .and_then(|entity| world.get::<crate::components::Tile>(entity))
            .map(|ground| {
                crate::forage::tile_flora_composition(&flora, &labor.forage, ground, map_seed)
                    .into_owned()
            })
            .unwrap_or_default();
        (seasonal, composition)
    };

    // **WHAT THE ASKED CREW SPENDS KEEPING THE SITE** (`docs/plan_site_crews.md` §2.1) — the split
    // the seed and the turn take. Inside the apron the local rate is struck on the hands it leaves;
    // past it the caravan nets it off the hands present every turn
    // ([`crate::work_party::take_hands_present`]), so a kept site quotes what its crew collects
    // after keeping, near or far.
    //
    // **The band's declared climb on this source** answers for a meter at zero, as it does for the
    // turn and the seed: a crew raising `tame` on an unstarted herd keeps it from the first turn.
    let declared = crate::components::BuildSource::of(&target)
        .and_then(|source| allocation.build_declaration(&source))
        .and_then(|entry| match entry.declared {
            crate::components::BuildJob::Climb(rung) => Some(rung),
            // Neither "work on a rung already held" kind raises a rung.
            crate::components::BuildJob::ExtendPen
            | crate::components::BuildJob::SetHerdOutput(_) => None,
        });
    let keeping = match &asked {
        Asked::Hunt(herd) => {
            crate::fauna::herd_crew_keeping_next_turn(herd, &fauna, &ladder, declared)
        }
        Asked::Forage { patch, tile, .. } => crate::forage::patch_crew_keeping(
            patch,
            &ladder,
            &labor.forage,
            world
                .resource::<crate::resources::TileRegistry>()
                .index(tile.x, tile.y)
                .and_then(|entity| world.get::<crate::components::Tile>(entity))
                .map(|ground| crate::forage::tile_forage_capacity(&labor.forage, ground)),
            declared,
        ),
        Asked::Extract { .. } => None,
    };
    let keep_hands = match &asked {
        Asked::Extract {
            working, ground, ..
        } => crate::extraction::crew_keep_hands(
            &equipment,
            &wear,
            working,
            ground,
            &extraction,
            &ladder,
            ask.workers,
        ),
        _ => crate::fauna::crew_keep_hands(keeping, &equipment, &wear, ask.workers),
    };
    // **THE CREW'S TAKE AT THE SOURCE, AFTER KEEPING, OVER `turns`** — the local row's own
    // projection, struck on the hands the keeping leaves (`docs/plan_site_crews.md` §2.1). The steady
    // rate inside the apron, and the next turn's take on every source.
    let take_hands = ask.workers as f32 - keep_hands;
    // **A camp kill hauls nothing** — no walk means the herd stands within `band_work_range`, so the
    // pack bounds nothing (`fauna::kill_carry_rate`); a posted kill keeps the sled's carry.
    let camp_kill = walk.is_none();
    let take_at_the_source = |turns: u32| -> f32 {
        match &asked {
            Asked::Hunt(herd) => {
                let hunters = pricing.hunters(
                    &equipment,
                    &wear,
                    &combat,
                    intrinsic,
                    herd.body_mass,
                    drives_known,
                );
                crate::fauna::project_realized_hunt(
                    herd,
                    &fauna,
                    crate::fauna::kill_carry_rate(camp_kill, pricing.haul_rate),
                    &hunters,
                    output_multiplier,
                    take_hands,
                    ask.floor,
                    turns,
                    // A query answers between turns — the next thing that happens is a regrowth.
                    crate::fauna::ProjectionStart::BeforeRegrowth,
                )
                .provisions
            }
            Asked::Forage { patch, tile, take } => {
                let (seasonal, composition) = forage_ground(*tile);
                crate::forage::project_realized_forage(
                    patch,
                    &composition,
                    &labor.forage,
                    &flora,
                    pricing.forage_carry,
                    seasonal,
                    output_multiplier,
                    take_hands,
                    ask.floor,
                    take,
                    turns,
                    crate::fauna::ProjectionStart::BeforeRegrowth,
                )
            }
            // **A local working's steady rate** — its own projection at the whole crew. The carry
            // does cap it, like a hunt's: the crew's haul over the weight
            // ([`crate::extraction::CrewLift`]).
            Asked::Extract {
                working,
                ground,
                weight,
            } => crate::extraction::project_realized_deposit(
                working,
                take_hands,
                crate::extraction::CrewLift {
                    tools: deposit_gear_per_worker(working) * take_hands,
                    carry: crate::work_party::material_pack(pricing.haul_rate, *weight)
                        * take_hands,
                },
                ask.floor,
                ground,
                &extraction,
                &ladder,
                turns,
            ),
        }
    };
    let take_next_turn = take_at_the_source(NEXT_TURN_ONLY);
    // **THE SAME TAKE'S OTHER ACCOUNTS** — one projected turn at the source, its biomass routed
    // through the patch's fodder and material rates exactly as the labor arm credits them.
    if let Asked::Forage { patch, tile, take } = &asked {
        let (seasonal, composition) = forage_ground(*tile);
        let taken = crate::forage::ForageProjection::starting(
            patch,
            crate::fauna::ProjectionStart::BeforeRegrowth,
        )
        .step(
            &composition,
            &labor.forage,
            &flora,
            pricing.forage_carry,
            seasonal,
            output_multiplier,
            take_hands,
            ask.floor,
            take,
        )
        .map_or(NOTHING_TAKEN_ONCE_RAISED, |turn| turn.biomass);
        accounts.fodder = crate::forage::tended_take_fodder(
            taken,
            patch,
            &composition,
            &flora,
            &labor.forage,
            output_multiplier,
            take,
        );
        let mut by_material: std::collections::BTreeMap<String, f32> = Default::default();
        for row in crate::forage::patch_material_yields_taking(
            patch,
            &composition,
            &flora,
            &labor.forage,
            take,
        ) {
            *by_material.entry(row.material).or_default() +=
                taken * row.per_biomass * output_multiplier;
        }
        accounts.materials = by_material
            .into_iter()
            .filter(|(_, amount)| *amount > NOTHING_TAKEN_ONCE_RAISED)
            .map(
                |(material_id, amount)| sim_runtime::commands::MaterialPayoff {
                    material_id,
                    amount,
                },
            )
            .collect();
    }
    let Some((walk_tiles, walk_turns)) = walk else {
        // **Inside the apron: the ordinary local row's steady rate**, and nobody walks.
        let rate_home = take_at_the_source(horizon);
        return QueryReply::WorkPartyForecast(WorkPartyForecastReply {
            posts_a_party: false,
            rate_home,
            take_next_turn,
            keep_hands,
            ..WorkPartyForecastReply::default()
        });
    };
    // **The party to step from** — the band's standing posting on this source if it has one,
    // restamped for the asked crew, else one posted now.
    let mut party = allocation
        .assignments
        .iter()
        .find(|row| row.target.same_source(&target))
        .and_then(|row| row.party.clone())
        .unwrap_or_else(|| crate::WorkParty::posted(source_pos, walk_tiles, walk_turns));
    party.restamp(source_pos, ask.workers, walk_tiles, walk_turns);
    let forecast = match &asked {
        Asked::Hunt(herd) => {
            let hunters = pricing.hunters(
                &equipment,
                &wear,
                &combat,
                intrinsic,
                herd.body_mass,
                drives_known,
            );
            crate::work_party::forecast_hunt_caravan(
                &party,
                herd,
                &fauna,
                pricing.haul_rate,
                pricing.pack,
                &hunters,
                output_multiplier,
                ask.floor,
                keep_hands,
                crate::staffing::band_has_a_leader(world, band),
                horizon,
                &demographics.keeping,
                crate::snapshot::net_eat_without(
                    &cohort,
                    &allocation,
                    &demographics,
                    Some(&target),
                ),
                &world
                    .resource::<crate::materials_config::MaterialsConfigHandle>()
                    .get(),
            )
        }
        Asked::Forage { patch, tile, take } => {
            let (seasonal, composition) = forage_ground(*tile);
            crate::work_party::forecast_forage_caravan(
                &party,
                patch,
                &composition,
                &labor.forage,
                &flora,
                pricing.forage_carry,
                pricing.forage_hold,
                seasonal,
                output_multiplier,
                ask.floor,
                take,
                keep_hands,
                crate::staffing::band_has_a_leader(world, band),
                horizon,
                &demographics.keeping,
            )
        }
        Asked::Extract {
            working,
            ground,
            weight,
        } => crate::work_party::forecast_extract_caravan(
            &party,
            working,
            ground,
            &extraction,
            &ladder,
            crate::work_party::material_pack(pricing.pack, *weight),
            crate::work_party::material_pack(pricing.haul_rate, *weight),
            deposit_gear_per_worker(working),
            ask.floor,
            keep_hands,
            crate::staffing::band_has_a_leader(world, band),
            horizon,
        ),
    };
    // ⛔ **A FAR BASKET'S FODDER AND MATERIALS ARRIVE WITH ITS PACKS** (#706) — the forecast's
    // own home rates, the figures the assigned row will publish as `fodderRateHome` /
    // `materialsRateHome`.
    let fodder_rate_home = forecast.fodder_rate_home;
    let materials_rate_home = forecast
        .materials_rate_home
        .iter()
        .map(|payoff| sim_runtime::commands::MaterialPayoff {
            material_id: payoff.material.clone(),
            amount: payoff.amount,
        })
        .collect();
    QueryReply::WorkPartyForecast(WorkPartyForecastReply {
        posts_a_party: true,
        fodder_rate_home,
        materials_rate_home,
        rate_home: forecast.rate_home,
        spoiled_rate_home: forecast.spoiled_rate_home,
        eaten_fraction: forecast.eaten_fraction,
        transit_keeps_turns: forecast.transit_keeps_turns,
        walk_tiles,
        walk_turns,
        hunters_on_the_road: forecast.mean_on_the_road,
        first_load_turn: forecast.first_load_turn,
        take_next_turn,
        keep_hands,
    })
}

/// One turn of projection — the next turn's take ([`WorkPartyForecastReply::take_next_turn`]).
const NEXT_TURN_ONLY: u32 = 1;

/// A refusal, as its token. One constructor so the reply shape cannot drift between the seven
/// failure paths.
fn query_failure(reason: &str) -> QueryReply {
    QueryReply::Error(reason.to_string())
}

// ===========================================================================================
// THE DENIAL AXIS, rehomed from `snapshot::subsistence`
// ===========================================================================================
//
// **This used to be published, per herd, every frame.** It was the pre-launch denial table: one
// simulated raid per quoted party size, three quantiles deep, for every huntable herd on the map —
// and the client looked its answer up in it. Together with the hunt table beside it that was 46 ms
// of a 49 ms capture on a fully-revealed 80x52 map with 128 huntable herds.
//
// **Only `party_needed` survived the move, and only because it cannot be computed any other way.**
// The seeded party is the smallest quoted party whose *own row* succeeded, read off a forward
// simulation rather than off the closed form — see [`seeded_denial_party`] for why the closed form
// is a bound on the search and not the answer. So the search still runs; it just runs once, for one
// herd, when a player asks, instead of 128 times a turn for nobody.

/// **The party the launch sheet opens on** — the smallest party that genuinely drives this herd past
/// recovery, found by walking `1..=max_party_workers` and stopping at the first one that
/// **succeeds** (`docs/plan_denial_raid.md` §3.1).
///
/// # The test is success, not "not repelled"
///
/// [`crate::DenialOutcome::succeeded`] is `past_recovery` or `herd_lost`. Those two read the same as
/// `!= Repelled` on three of the four verdicts and differ on the one that matters: a
/// [`crate::DenialOutcome::Horizon`] result is a raid the projection ran to its whole length with the
/// herd still standing, so it demonstrates nothing the sim will vouch for. Seeding there quoted a
/// Wild Aurochs party of 5 under the verdict *"still standing when the forecast runs out"* — a
/// number presented as the answer, one short of one.
///
/// # There WAS a closed form, and it is gone — deleted rather than left beside this
///
/// `fauna::denial_party_needed` computed the requirement as
/// `floor(replacement_animals / (engage_rate × (1 − wariness))) + 1`, and it sized the sampled axis
/// this search replaced. It is **deleted**, not kept as a fast path or a starting hint: a `pub fn`
/// returning a *linear approximation* of a number the sim now answers exactly is an invitation to
/// call the wrong one. What it knew is worth keeping, because it is why this walks a projection.
///
/// **It erred in BOTH directions, which is what makes it unusable as an answer.**
///
/// - **Too low.** It is linear in the party, so it sees neither the whole-animal quantiser (a raid
///   kills whole animals, not fractions) nor the fight — a party has to *land* its strikes, and a
///   quarry's `defense` and `durability` decide how many turns each kill takes.
/// - **Too high.** It is also blind to [`crate::fauna::animals_engaged`]'s `max(1)` floor, which
///   lets a lone hunter reach **one** mammoth where the arithmetic reads `0.05` — the closed form
///   asks for a crowd against a quarry one person can in fact start working.
///
/// **And the number it divided is subtler than "the herd's regrowth".** The replacement a raid must
/// out-kill is the **peak on the path down**, not the rate where the herd stands now: the logistic
/// curve peaks at the food peak, so a herd above `K/2` regrows *faster* as the raid draws it down. A
/// party sized on a full herd's instantaneous regrowth — which is **zero** — reads *one hunter*,
/// drives the herd to `K/2`, and stalls there forever. Below `K/2` the current stock binds instead
/// and the raid accelerates as it works. The forward simulation gets all of this for free, because
/// it *is* the curve: each projected turn is the same `regrow_biomass` + take pair the live raid
/// runs.
///
/// **The rounding question disappears with it.** The closed form had to round, and had to round the
/// right way: `floor(x) + 1`, never `ceil(x)`, because a party whose kills exactly *tie* with the
/// replacement declines nothing, and `ceil` is wrong by one at precisely the round value a tuner is
/// most likely to author (the reported Red Deer: `2.91 / 0.35 = 8.3` hunters, so **nine**). A search
/// over whole parties never rounds — it asks each one whether it succeeded, and a tie does not.
///
/// # Contiguous, because it can afford to be
///
/// The retired form sampled: the shared `estimate_party_sizes` ladder plus a short run of
/// `deny.requirement_rows` parties around the closed form, so the seed could only be a **sampled**
/// party — either a ladder rung or one of the few rows near a requirement that was not the answer.
/// Both existed to bound a table the capture built for every huntable herd on every frame. A query
/// runs once, for one herd, when a player asks, so it walks every party.
///
/// **`max_party_workers` is the band's own idle workers**, which is also where the sheet's stepper
/// stops. Bounding there is what terminates the walk, and it changes what the sentinel means for the
/// better: [`NO_VIABLE_DENIAL_PARTY`] now says *"no party you can field drives this herd down"* —
/// something the player can act on — where the retired field could name a party the band had no
/// hope of raising and call that an answer.
///
/// **The walk is short in the case that matters and long only where it must be.** It stops at the
/// first success, so a deniable herd costs a handful of projections; a herd nothing can deny costs
/// the whole range, which is exactly the answer that has to be earned.
#[allow(clippy::too_many_arguments)] // one parameter per config the forecast reads
fn seeded_denial_party_for(
    herd: &Herd,
    fauna: &FaunaConfig,
    expedition: &ExpeditionConfig,
    // The pack the asking band's people carries.
    carry: &crate::carry::CarryConfig,
    // **The ASKING BAND's party**, at its own kit and its own wear — the whole difference between
    // this and the table it replaced, which quoted one default-kit party to every band on the map.
    party: &HuntingParty,
    // That same party's per-hunter haul tier.
    per_worker_haul: f32,
    // `combat_config.forecast_range_sigmas` — the reported band's width, a readout lever.
    range_sigmas: f32,
    // The largest party the asking band could field.
    max_party_workers: u32,
) -> u32 {
    (1..=max_party_workers)
        .find(|party_workers| {
            crate::systems::denial_forecast(
                *party_workers,
                herd,
                fauna,
                per_worker_haul,
                expedition,
                carry,
                party,
                range_sigmas,
            )
            .outcome
            .succeeded()
        })
        .unwrap_or(NO_VIABLE_DENIAL_PARTY)
}

/// **"No party this band can field drives this herd down"** — the `0` on
/// `DenialRaidForecastReply::party_needed`. Named because a bare `0` beside a party count reads as
/// *"send nobody"*, which is not what it means; the answered row's `outcome` carries the reason.
///
/// Three situations reach it and all three are honest: a quarry nothing can bring into contact
/// (`wariness >= 1`), a herd whose regrowth out-runs every party the band could raise, and a band
/// simply too small for this quarry. The client renders the verdict beside it, never a blank.
const NO_VIABLE_DENIAL_PARTY: u32 = 0;

/// **The wire's "this party never gets there"** — the `0` sentinel on
/// [`sim_runtime::commands::DenialRow::turns_to_collapse`] and its two range ends. Named because a
/// bare `0` beside
/// a turn count reads as *"immediately"*, which is the opposite of what it means; the row's `outcome`
/// carries the reason.
///
/// **It is horizon-relative** — `denial_projection_at` reads
/// `expedition_config.hunt.forecast_horizon_turns` — and the one published lever
/// `PopulationCohortState::expedition_forecast_horizon_turns` is the scale for this sentinel.
const NEVER_PAST_RECOVERY: u32 = 0;

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ladder_ids::shipped;
    use bevy::math::UVec2;
    use bevy::prelude::Entity;

    use crate::components::LocalStore;
    use crate::fauna::HuntDraw;
    use crate::fauna_config::SizeClass;
    use crate::scalar::{scalar_from_f32, scalar_one, scalar_zero};

    const FACTION: FactionId = FactionId(0);
    const BAND: u64 = 7;
    const HERD: &str = "game_query";
    /// The hunt job's shipped default — the kit both retired estimate tables were quoted at, so it
    /// is the kit the port-fidelity comparison has to use.
    const DEFAULT_HUNT_KIT: &str = "big_game";
    /// A **forage-only** roster entry, so naming it on a raid query is `kit_wrong_job` rather than
    /// `unknown_kit`. The two failures are different facts and the client renders them differently.
    const FORAGE_ONLY_KIT: &str = "gathering";
    const PARTY: u32 = 4;
    /// A floor mid-range, deliberately not a round rung — the point of the query is that it answers
    /// the floor it is asked for.
    const A_FLOOR: f32 = 0.30;
    /// **One worker against the one-unit reference ledger**, which is exactly covered — so the
    /// coverage below is a single fully-armed crew and the party it builds is `uniform`, the shape
    /// every fixture in this module assumed before the partly-equipped party landed. The party is
    /// scale-free (its crews carry *shares*), so quoting it at one worker and then projecting a
    /// party of four is the same party.
    const ONE_FULLY_ARMED_WORKER: f32 = 1.0;

    /// The coverage of a party whose gear reaches everybody — see [`ONE_FULLY_ARMED_WORKER`].
    fn fully_armed(
        equipment: &EquipmentConfig,
        kit: &crate::equipment_config::KitChoice,
        wear: &BandEquipment,
    ) -> crate::equipment_config::KitCoverage {
        equipment.coverage(kit, ONE_FULLY_ARMED_WORKER, wear)
    }

    /// Wild Boar's shipped shape, big enough that a party of four lands a real payload.
    fn test_herd() -> Herd {
        Herd::new(
            HERD.to_string(),
            "Wild Boar".to_string(),
            SizeClass::Big,
            vec![UVec2::new(1, 1)],
            900.0,
            1000.0,
            0.0,
            0.4,
            60.0,
            shipped::root_standing(shipped::animal()),
        )
    }

    /// A world carrying only what an answer reads: the six config handles and a herd registry.
    ///
    /// Deliberately **not** `build_headless_app` — the answering path touches no system, no
    /// schedule and no map, so a bare `World` is both faster and a statement about what the query
    /// actually depends on. A resource this forgets shows up as a panic naming the resource.
    fn test_world() -> World {
        let mut world = World::new();
        world.insert_resource(EquipmentConfigHandle::for_a_stocked_fixture());
        world.insert_resource(CreaturesConfigHandle::default());
        world.insert_resource(CombatConfigHandle::default());
        world.insert_resource(LaborConfigHandle::default());
        world.insert_resource(FaunaConfigHandle::default());
        world.insert_resource(ExpeditionConfigHandle::default());
        world.insert_resource(crate::intensification::LadderConfigHandle::default());
        world.insert_resource(HerdRegistry {
            herds: vec![test_herd()],
        });
        world
    }

    /// A band of `faction` carrying `band_id`, with a **fresh** (zero-wear) kit ledger — the
    /// condition the retired tables assumed of everyone.
    fn spawn_band(world: &mut World, faction: FactionId, band_id: u64) -> Entity {
        let home = world.spawn_empty().id();
        world
            .spawn((
                BandId(band_id),
                PopulationCohort {
                    home,
                    current_tile: home,
                    size: 30,
                    children: scalar_zero(),
                    working: scalar_from_f32(30.0),
                    elders: scalar_zero(),
                    stores: LocalStore::new(),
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
                    last_morale_cause: Default::default(),
                    last_morale_contributions: Default::default(),
                    last_fertility_factors: Default::default(),
                    last_breeding: Default::default(),
                    discontent_fraction: scalar_zero(),
                    grievance: scalar_zero(),
                    last_emigrated: 0,
                    last_immigrated: 0,
                    age_turns: 0,
                    generation: 0,
                    faction,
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
                },
                BandEquipment::start_stocked(&EquipmentConfig::builtin()),
            ))
            .id()
    }

    /// A world with one band and one herd — the ordinary case every error test perturbs by exactly
    /// one field.
    fn world_with_band() -> World {
        let mut world = test_world();
        spawn_band(&mut world, FACTION, BAND);
        world
    }

    fn denial_ask() -> DenialRaidForecastQuery {
        DenialRaidForecastQuery {
            faction_id: FACTION.0,
            band_id: BAND,
            herd_id: HERD.to_string(),
            kit_id: DEFAULT_HUNT_KIT.to_string(),
            party_workers: PARTY,
            max_party_workers: PARTY,
        }
    }

    fn error_token(reply: &QueryReply) -> &str {
        match reply {
            QueryReply::Error(reason) => reason.as_str(),
            other => panic!("expected a QueryError, got {other:?}"),
        }
    }

    // --- the refusals -----------------------------------------------------------------------

    /// One refusal case's edit to an otherwise-valid query. Named rather than written inline because
    /// the boxed closure's type is what a `Vec` of these needs, and spelling it at the binding is
    /// noise around the only thing the table is about — which field is broken, and which token that
    /// must produce.
    type Perturbation = Box<dyn Fn(&mut DenialRaidForecastQuery)>;

    /// **Every refusal path, one table.** They are cheap individually and worth having together:
    /// each is a distinct fact the client renders differently, and the failure mode this guards is a
    /// resolution step that answers the *wrong* token — "unknown_herd" for a kit typo sends a player
    /// looking at the map instead of at the picker.
    #[test]
    fn each_refusal_answers_its_own_token() {
        let cases: Vec<(&str, Perturbation)> = vec![
            (
                query_error::UNKNOWN_HERD,
                Box::new(|ask: &mut DenialRaidForecastQuery| ask.herd_id = "no_such_herd".into()),
            ),
            (
                query_error::UNKNOWN_BAND,
                Box::new(|ask: &mut DenialRaidForecastQuery| ask.band_id = BAND + 1),
            ),
            (
                query_error::UNKNOWN_KIT,
                Box::new(|ask: &mut DenialRaidForecastQuery| ask.kit_id = "no_such_kit".into()),
            ),
            (
                query_error::KIT_WRONG_JOB,
                Box::new(|ask: &mut DenialRaidForecastQuery| ask.kit_id = FORAGE_ONLY_KIT.into()),
            ),
            (
                query_error::INVALID_PARTY,
                Box::new(|ask: &mut DenialRaidForecastQuery| ask.party_workers = 0),
            ),
        ];

        for (expected, perturb) in cases {
            let mut world = world_with_band();
            let mut ask = denial_ask();
            perturb(&mut ask);
            let reply = answer_forecast_query(&mut world, &QueryPayload::DenialRaidForecast(ask));
            assert_eq!(
                error_token(&reply),
                expected,
                "the perturbation for '{expected}' answered the wrong token"
            );
        }
    }

    /// **A band of ANOTHER faction is `unknown_band`, not someone else's forecast.** The band id is
    /// real and resolves; only the ownership check stands between a player and a rival's readout.
    #[test]
    fn a_band_of_another_faction_does_not_resolve() {
        let mut world = test_world();
        spawn_band(&mut world, FactionId(FACTION.0 + 1), BAND);
        let reply =
            answer_forecast_query(&mut world, &QueryPayload::DenialRaidForecast(denial_ask()));
        assert_eq!(error_token(&reply), query_error::UNKNOWN_BAND);
    }

    /// **The denial answer carries the party it was asked for and the party the sheet should open
    /// on**, and those are two different numbers with two different meanings.
    #[test]
    fn a_denial_answer_carries_both_the_asked_party_and_the_seeded_one() {
        let mut world = world_with_band();
        let QueryReply::DenialRaidForecast(answer) =
            answer_forecast_query(&mut world, &QueryPayload::DenialRaidForecast(denial_ask()))
        else {
            panic!("a well-formed denial query is answered");
        };
        assert_eq!(answer.at_composed.party_workers, PARTY);
        assert!(
            !answer.at_composed.outcome.is_empty(),
            "every projection names its outcome — a blank verdict is the one thing the sheet \
             cannot render"
        );
    }

    // --- the lethality contract -------------------------------------------------------------

    /// **A quoted raid fights at the EXPEDITION's lethality**, which is the defect the estimate
    /// tables carried: they priced a detached party at resident-hunt severity, under-stating its
    /// casualties and so over-stating its take.
    ///
    /// Asserted **two ways on purpose**. Against `expedition_tuning()`, which is the seam
    /// `advance_expeditions` resolves the live raid through — so forecast and turn cannot diverge.
    /// And against a locally recomputed `tuning().lethality × expedition_danger_multiplier`, so the
    /// constructor cannot quietly stop meaning that: with one shared function the two call sites can
    /// no longer drift apart, and what is left to protect is that the multiply still happens exactly
    /// once and still says what we think it says.
    #[test]
    fn a_quoted_raid_fights_at_expedition_lethality() {
        let world = world_with_band();
        let equipment = world.resource::<EquipmentConfigHandle>().get();
        let combat = world.resource::<CombatConfigHandle>().get();
        let kit = equipment
            .resolve_kit_for_job(Some(DEFAULT_HUNT_KIT), KitJob::Hunt)
            .expect("the shipped default hunt kit resolves");

        let fresh = BandEquipment::start_stocked(&EquipmentConfig::builtin());
        let party = query_hunting_party(
            &world,
            &equipment,
            &fully_armed(&equipment, &kit, &fresh),
            &fresh,
            test_herd().body_mass,
            false,
        );

        assert_eq!(
            party.tuning,
            combat.expedition_tuning(),
            "the quoted party must fight at the same tuning `advance_expeditions` resolves the \
             live raid at"
        );
        let mut recomputed = combat.tuning();
        recomputed.lethality *= combat.expedition_danger_multiplier;
        assert_eq!(
            party.tuning, recomputed,
            "`expedition_tuning` no longer means `tuning` with lethality scaled by the danger \
             multiplier"
        );
        assert!(
            party.tuning.lethality > combat.tuning().lethality,
            "the shipped `expedition_danger_multiplier` is > 1, so a detached raid must be quoted \
             bloodier than a resident hunt — if this fails the test fixture has stopped \
             distinguishing the two cases at all"
        );
    }

    // --- THE HUNT TAKE CURVE ------------------------------------------------------------------

    /// The fight-bound quarry: `defense 6`, `durability 150`, `engage_rate 0.17`, `body 120`. A
    /// speared party's `w x (20 - 6) / 150` sits below its reach over most of the stepper's range,
    /// so this is where the FIGHT decides the take — and where the client's fight-blind arithmetic
    /// over-quoted by 2.3x.
    const AUROCHS: &str = "Wild Aurochs";
    /// The engagement-bound quarry, and the module's default fixture: `engage_rate 0.33` floors to
    /// **one** animal for every crew from 1 to 6, so six adjacent stepper positions all take the
    /// same 0.75 animals a turn. That flat run is `animals_engaged`'s `max(.., 1)`.
    const BOAR: &str = "Wild Boar";
    /// The engagement-bound quarry (`engage_rate 13`, undersized, `defense 1`): the roll lands near
    /// every swing against it, so at a crew of six the reach, not the fight, is what runs out. The
    /// boar was this fixture until the crowd scaled with the target's size (a boar is ringed by
    /// four, so its fight binds from the first hunter).
    const HARE: &str = "Snow Hare Warren";
    /// Far past every flat run and every binding flip on both fixtures, so a sweep sees the shape
    /// rather than one arm of it.
    const SWEEP_CREW: u32 = 24;

    /// A herd of `species` fat enough that the escapement room never binds at the swept floors —
    /// the point of these fixtures is the engagement and the fight, and a starved herd would hide
    /// both behind the room.
    /// Standing stock far above anything a party can take, so the escapement room never binds and
    /// the take is decided by the engagement and the fight — which is what most of these fixtures
    /// are about.
    const FAT_HERD: f32 = 90_000.0;

    /// A herd of `species` at a stated standing stock — [`FAT_HERD`] for the fixtures that want the
    /// engagement and the fight to decide the take, and a thin one for the fixture that wants the
    /// escapement room to.
    fn herd_of_biomass(species: &str, body_mass: f32, biomass: f32) -> Herd {
        Herd::new(
            HERD.to_string(),
            species.to_string(),
            SizeClass::Big,
            vec![UVec2::new(1, 1)],
            biomass,
            100_000.0,
            0.0,
            0.4,
            body_mass,
            shipped::root_standing(shipped::animal()),
        )
    }

    /// **The largest crew any fixture here fields**, and the size the band is stocked for.
    ///
    /// [`BandEquipment::start_stocked`] is *one unit of everything*, and
    /// [`EquipmentConfig::coverage`] spreads a kit over the party — so at a crew of six it arms one
    /// hunter and sends five out bare-handed, and bare hands (`attack 1`) cannot clear a Wild Boar's
    /// `defense 2`. A curve read off that band is all zeroes at every crew, and every assertion in
    /// this section would pass on them. Stocking for the whole sweep is what makes the fixtures say
    /// something.
    const FULLY_ARMED_CREW: u32 = 200;

    /// The fixture band's ledger — stocked for [`FULLY_ARMED_CREW`], so the kit reaches everybody at
    /// every crew size swept. Read by the world builder *and* by the two direct-call helpers, so the
    /// curve and the take it is compared against are quoted for the same gear.
    fn fixture_wear(equipment: &EquipmentConfig) -> BandEquipment {
        BandEquipment::start_stocked_for(equipment, FULLY_ARMED_CREW as f32)
    }

    /// A world with the fixture band (armed for the whole sweep) and one FAT herd of `species`.
    fn world_hunting(species: &str, body_mass: f32) -> World {
        world_hunting_biomass(species, body_mass, FAT_HERD)
    }

    /// [`world_hunting`] at a stated standing stock.
    fn world_hunting_biomass(species: &str, body_mass: f32, biomass: f32) -> World {
        let mut world = test_world();
        let band = spawn_band(&mut world, FACTION, BAND);
        let equipment = world.resource::<EquipmentConfigHandle>().get();
        world.entity_mut(band).insert(fixture_wear(&equipment));
        world.insert_resource(HerdRegistry {
            herds: vec![herd_of_biomass(species, body_mass, biomass)],
        });
        world
    }

    /// [`world_hunting`] with an **UNSTOCKED** band — an empty [`BandEquipment`] ledger, so
    /// [`EquipmentConfig::coverage`] arms nobody and the whole party fights at the intrinsic
    /// `attack 1`. The fixture for a crew that genuinely cannot hurt its quarry.
    fn world_hunting_bare_handed(species: &str, body_mass: f32) -> World {
        let mut world = test_world();
        let band = spawn_band(&mut world, FACTION, BAND);
        world.entity_mut(band).insert(BandEquipment::default());
        world.insert_resource(HerdRegistry {
            herds: vec![herd_of_biomass(species, body_mass, FAT_HERD)],
        });
        world
    }

    fn crew_ask(max_workers: u32, floor: f32) -> HuntCrewTakeQuery {
        HuntCrewTakeQuery {
            faction_id: FACTION.0,
            band_id: BAND,
            herd_id: HERD.to_string(),
            kit_id: DEFAULT_HUNT_KIT.to_string(),
            floor,
            max_workers,
            follow: false,
            assume_kit_held: false,
        }
    }

    fn crew_curve(world: &mut World, ask: &HuntCrewTakeQuery) -> Vec<HuntCrewTakeRow> {
        match answer_hunt_crew_take(world, ask) {
            QueryReply::HuntCrewTake(reply) => reply.per_crew,
            other => panic!("expected a crew-take curve, got {other:?}"),
        }
    }

    /// **The fixture band's party at a stated crew size**, resolved exactly as
    /// [`answer_hunt_crew_take`] resolves each row's: the shipped default hunt kit, this module's
    /// [`fixture_wear`] ledger, and the **resident** tuning rather than `expedition_tuning`.
    ///
    /// One helper, because every direct-call comparison below has to be quoted for the same gear the
    /// curve is or it compares two different parties and calls the difference a defect.
    ///
    /// `wear` is taken by the caller when it wants a bare-handed band ([`fixture_party_with_wear`]);
    /// this arm is the armed one every fixture but that test uses.
    fn fixture_party(world: &World, body_mass: f32, workers: u32) -> HuntingParty {
        let equipment = world.resource::<EquipmentConfigHandle>().get();
        fixture_party_with_wear(world, &fixture_wear(&equipment), body_mass, workers)
    }

    /// [`fixture_party`] over a **stated** wear ledger — the seam the bare-handed fixture needs, and
    /// the reason the two are split.
    fn fixture_party_with_wear(
        world: &World,
        wear: &BandEquipment,
        body_mass: f32,
        workers: u32,
    ) -> HuntingParty {
        let equipment = world.resource::<EquipmentConfigHandle>().get();
        let combat = world.resource::<CombatConfigHandle>().get();
        let intrinsic = world.resource::<CreaturesConfigHandle>().get().person();
        let kit = equipment
            .resolve_kit_for_job(Some(DEFAULT_HUNT_KIT), KitJob::Hunt)
            .expect("the shipped default hunt kit resolves");
        let coverage = equipment.coverage(&kit, workers as f32, wear);
        crate::fauna::PartyResolution {
            equipment: &equipment,
            coverage: &coverage,
            wear,
            intrinsic,
            // The RESIDENT band's tuning — the same one the curve is answered at, and deliberately
            // not `expedition_tuning`.
            tuning: combat.tuning(),
            hunt_injury_damage_per_animal: combat.hunt_injury_damage_per_animal,
            drives_known: false,
        }
        .party_against(crate::equipment_config::Quarry::Mass(body_mass))
    }

    /// **What the sim itself pays this crew, PER TURN OVER A RUN** — `systems::hunt_take` on a
    /// private clone of the fixture herd, at the same floor and the same party, **drawn live** — each
    /// turn at its own per-event retreat seed, exactly as the Hunt arm draws it — and averaged over
    /// [`SAMPLED_TURNS`]. Returns the mean and its standard error.
    ///
    /// # ⛔ It must DRAW, not read the draw's mean
    ///
    /// It used to resolve every turn at `HuntDraw::EXPECTED`, which hands the fight the retreat's
    /// *mean* head count. The fight clamps each blow to the bodies actually standing, and that clamp
    /// is concave, so the take at the mean head count is **not** the take's mean — a crew of one on
    /// Red Deer is `0.70` a turn at the mean and `~0.44` drawn. The curve publishes the take's mean
    /// (`fauna::expected_kill_over_retreat`), so the harness has to measure the thing the sim pays.
    ///
    /// It is the *whole* take (`AnimalTake::killed`), quantiser and all, so the comparison below is
    /// against the number the turn actually credits rather than against an intermediate the curve
    /// could trivially echo.
    ///
    /// # ⛔ It must be a RUN, and that is the whole defect this suite failed to catch
    ///
    /// A single turn's `killed` is floored to whole animals with the remainder **banked** on the
    /// quarry, so an aurochs crew of eight reads `0` on a turn while genuinely taking `0.75` a turn.
    /// Comparing the published curve against one turn compared zero to zero at eleven of the
    /// thirteen crews a stepper can reach, and passed on a curve that quoted the player nothing.
    ///
    /// **The stock is held level** between turns — the wound ledger carries (`hunt_take` writes it
    /// back), the biomass does not. These fixtures are about the engagement and the fight, so a herd
    /// that visibly drew down would be measuring the drawdown instead; the thin-herd fixture wants
    /// its escapement room *constant* for the same reason.
    ///
    /// # ⛔ Each turn REGROWS before it takes, because the sim's turn does
    ///
    /// `hunt_take` runs in Population, one whole stage after Logistics' [`regrow_biomass`], so a
    /// harness that called it on the raw fixture was pricing a turn the sim never runs — and the
    /// curve it was comparing against is asked between turns, about the take *after* the next
    /// regrowth. Both sides now stand at the same point in the turn, which is the only arrangement
    /// in which *"the curve reproduces the sim's own take"* is a statement about one quantity.
    ///
    /// Measured in play before the two were aligned: a Rabbit Warren's row published
    /// `actualYield 0.0216` — four rabbits — with a positive `arrivalSchedule` in all twenty slots,
    /// while the curve resolved at the same herd's *post-take* stock read **zero at every crew
    /// size**. This harness passed throughout, because it was reading the herd a turn early on both
    /// sides at once.
    fn sim_take(
        world: &World,
        species: &str,
        body_mass: f32,
        biomass: f32,
        workers: u32,
        floor: f32,
    ) -> SampledTake {
        let fauna = world.resource::<FaunaConfigHandle>().get();
        let party = fixture_party(world, body_mass, workers);
        let mut herd = herd_of_biomass(species, body_mass, biomass);
        let mut turns = Vec::with_capacity(SAMPLED_TURNS as usize);
        for tick in 0..u64::from(SAMPLED_TURNS) {
            // Logistics, then Population — the turn order the take actually runs in, so what is held
            // level between turns is the stock *before* the regrowth.
            crate::fauna::regrow_biomass(&mut herd, &fauna);
            let seed = crate::fauna::retreat_seed(crate::HARNESS_MAP_SEED, tick, &herd.id, workers);
            let killed = crate::systems::hunt_take(
                &mut herd,
                workers as f32,
                floor,
                RESIDENT_CARRY_PER_WORKER,
                &party,
                &fauna,
                // A resident band banks its whole take — the same `f32::INFINITY` the Hunt arm
                // passes.
                f32::INFINITY,
                // The Hunt arm's own per-event seed, so the run samples the draw the sim makes.
                HuntDraw::Seeded(seed),
            )
            .take
            .killed as f32;
            turns.push(killed);
            herd.biomass = biomass;
        }
        let mean = turns.iter().sum::<f32>() / turns.len() as f32;
        let variance =
            turns.iter().map(|k| (k - mean).powi(2)).sum::<f32>() / (turns.len() - 1) as f32;
        SampledTake {
            mean,
            standard_error: (variance / turns.len() as f32).sqrt(),
        }
    }

    /// A sampled take: its mean over the run and that mean's standard error.
    struct SampledTake {
        mean: f32,
        standard_error: f32,
    }

    /// Turns [`sim_take`] draws. A drawn take varies turn to turn by whole animals, so the run has to
    /// be long enough for its mean to resolve the retreat's concavity (~10–40% on these fixtures) to
    /// a few percent.
    const SAMPLED_TURNS: u32 = 2_000;

    /// **The tolerance on a sampled mean: three standard errors**, computed from the run itself.
    const SAMPLED_STANDARD_ERRORS: f32 = 3.0;

    /// A resident hunter's shipped haul tier, so `carryable` is a real bound rather than a
    /// convenient infinity — the curve has to survive the client's other two `min` arms being live.
    const RESIDENT_CARRY_PER_WORKER: f32 = 40.0;

    /// **THE CURVE REPRODUCES THE SIM'S OWN TAKE AT EVERY CREW IN ITS RANGE.**
    ///
    /// Swept, never sampled. On Wild Aurochs the binding term flips from the fight to the engagement
    /// and back *between* crews 8 and 12, so a spot-check at either end passes while a 28% error
    /// sits in the middle — which is exactly how this arc shipped a green suite over a broken take
    /// before.
    ///
    /// The client's remaining arithmetic is written out in full here (`affordable`, `carryable`,
    /// then the published row) because that composition **is** the contract: if the row needed any
    /// other treatment to land on the sim's number, this is where it would show.
    ///
    /// **Compared against the SUSTAINED take** ([`sim_take`]), not one turn's. The row is a rate, and
    /// one turn of the sim is a floored count that is `0` for most crews on most fixtures — so the
    /// single-turn form of this comparison passed identically on the curve that quoted every aurochs
    /// crew from 1 to 11 a flat zero.
    fn the_curve_reproduces_the_take(species: &str, body_mass: f32, biomass: f32, floor: f32) {
        let mut world = world_hunting_biomass(species, body_mass, biomass);
        let rows = crew_curve(&mut world, &crew_ask(SWEEP_CREW, floor));
        assert_eq!(
            rows.len(),
            SWEEP_CREW as usize,
            "one row per crew size, `1..=max_workers`"
        );
        // **THE CLIENT'S ROOM ARM IS NEXT TURN'S, and it is written that way here because that is
        // what the client does** — `SourceForecast.escapement_room_next_turn` regrows before it
        // subtracts the floor, for the same reason the curve does: the take being priced runs after
        // the next Logistics pass. Composing a *standing* room against a next-turn row would put the
        // two halves of one `min` a whole turn apart, which is the defect this suite now pins.
        let ceiling = {
            let fauna = world.resource::<FaunaConfigHandle>().get();
            crate::fauna::herd_take_room(
                &crate::fauna::next_turns_quarry(
                    &herd_of_biomass(species, body_mass, biomass),
                    &fauna,
                ),
                floor,
                &fauna,
            )
        };
        // **WHAT A FROZEN STOCK THROWS AWAY, NAMED AND BOUNDED** — the whole of the slack allowed
        // below, and `0` on every fixture whose room divides evenly into bodies.
        //
        // `sim_take` holds the herd's biomass level between turns so these fixtures measure the
        // engagement and the fight rather than a drawdown. That reset is also what discards the
        // **remainder**: in the sim a crew that may spare `3.9` bodies kills `3` and leaves `0.9`
        // standing, which joins next turn's room — the herd's own biomass is the accumulator, and
        // it is the reason the curve publishes an un-floored rate ([`fauna::animals_sparable`]). A
        // frozen stock cannot integrate that, so it pays `floor` every turn for ever, and the two
        // readings differ by exactly the fraction the floor drops, carried through the retreat.
        //
        // **The fight's remainder is NOT in this figure, and does not need to be**: `hunt_take`
        // writes `herd.wounds` back and the harness keeps it, so that quantum already integrates.
        // The room's was the one the harness dropped — the same asymmetry the curve itself had.
        let discarded_by_the_frozen_stock = {
            let sparable = ceiling / body_mass;
            let wariness = world
                .resource::<FaunaConfigHandle>()
                .get()
                .wariness_for(species);
            (sparable - sparable.floor())
                * fixture_party(&world, body_mass, 1).stay_fraction(wariness)
        };
        let mut saw_a_kill = false;
        for (index, row) in rows.iter().enumerate() {
            let workers = index as u32 + 1;
            assert_eq!(
                row.workers, workers,
                "rows ascend from 1 and echo their crew"
            );
            // The client's whole job: two caps it already holds, and the published row.
            // **THE ROOM ARM IS NOT FLOORED**, because the client does not floor it —
            // `DrawerComposeController._hunt_delivered_and_waste` composes `min(room / body,
            // haulable, brought_down)` and only the HAUL arm takes a `floor`. A `.floor()` here
            // modelled a client that does not exist.
            let sparable = ceiling / body_mass;
            let carryable = ((workers as f32 * RESIDENT_CARRY_PER_WORKER) / body_mass)
                .floor()
                .max(1.0);
            let composed = sparable.min(carryable).min(row.animals_likely);
            let sampled = sim_take(&world, species, body_mass, biomass, workers, floor);
            let paid = sampled.mean;
            let sampling = SAMPLED_STANDARD_ERRORS * sampled.standard_error;
            assert!(
                paid <= composed + SUSTAINED_RATE_EPSILON + sampling
                    && composed
                        <= paid + discarded_by_the_frozen_stock + SUSTAINED_RATE_EPSILON + sampling,
                "a crew of {workers} on {species}: the published curve, min'd against the two caps \
                 the client already derives, reads {composed}/turn where `hunt_take` sustains \
                 {paid}/turn drawn (a frozen stock may discard at most \
                 {discarded_by_the_frozen_stock}/turn; the draw's own error {sampling})"
            );
            saw_a_kill |= composed > 0.0;
        }
        assert!(
            saw_a_kill,
            "{species} must actually be killable somewhere in `1..={SWEEP_CREW}`, or every row \
             compared zero to zero and a broken curve would pass"
        );
    }

    #[test]
    fn the_curve_reproduces_the_take_where_the_fight_binds() {
        let world = world_hunting(AUROCHS, AUROCHS_BODY);
        // **THE PRECONDITION.** Without it the pair could pass with both sides collapsing onto the
        // engagement bound and the fight — the whole subject of this test — never entering.
        let (killed, stayed) = binding_terms(&world, AUROCHS, AUROCHS_BODY, FAT_HERD, 1);
        assert!(
            fight_binds(&world, AUROCHS, AUROCHS_BODY, 1),
            "the aurochs fixture must be FIGHT-bound at a crew of one ({killed} killed per turn \
             against {stayed} standing), or this test is not about the fight at all"
        );
        the_curve_reproduces_the_take(AUROCHS, AUROCHS_BODY, FAT_HERD, STRIP_IT_BARE);
    }

    /// **EVERY EXTRA HUNTER BUYS TAKE — THE ACCEPTANCE TEST for the un-floored reach.**
    ///
    /// The reach was `floor(w × engage_rate).max(1)`, so the shipped Wild Boar's `0.33` answered
    /// **one animal for every crew from 1 to 6**: four hunters took exactly what one took, and the
    /// row read `0.18 food/turn` either way. The run is now strictly increasing, and it is asserted
    /// on the *take* (the sustained kill rate the sim pays) rather than on the reach, because a cap
    /// that rises while the take does not is the defect wearing a different hat.
    #[test]
    fn the_curve_reproduces_the_take_where_engagement_binds() {
        let world = world_hunting(HARE, HARE_BODY);
        // **THE PRECONDITION** — the engagement really is the binding term on this fixture, so the
        // rise below is the reach's and not the fight's.
        assert!(
            !fight_binds(&world, HARE, HARE_BODY, 6),
            "the hare fixture must be ENGAGEMENT-bound at a crew of six, or this test is not about \
             the engagement"
        );
        let rising: Vec<f32> = (1..=6)
            .map(|workers| binding_terms(&world, HARE, HARE_BODY, FAT_HERD, workers).0)
            .collect();
        assert!(
            rising.windows(2).all(|pair| pair[1] > pair[0]) && rising[0] > 0.0,
            "each crew from 1 to 6 must take STRICTLY more boar than the crew below it ({rising:?})\
             — a flat run there is the retired `floor(w × engage_rate).max(1)`, under which four \
             hunters fed a band no better than one"
        );
        the_curve_reproduces_the_take(HARE, HARE_BODY, FAT_HERD, STRIP_IT_BARE);
    }

    /// **THE ROOM CLAMPS THE ENGAGEMENT, NOT THE OUTCOME** — the third regime, and the one whose
    /// *order* is easy to get wrong in a way no fat-herd fixture can see.
    ///
    /// The escapement room bounds what the party goes after **before** the retreat
    /// (`fauna::animals_affordable`), because restraint is free: a crew at its floor does not corner
    /// animals it will decline to kill. Clamping after the retreat instead would retreat a *bigger*
    /// party than the take does and over-quote every turn the room binds — a whole extra
    /// `1 / stay_fraction` of animals on a wary quarry.
    ///
    /// It needs a thin herd. On the fat fixtures above the room never binds at any crew, so this
    /// regime is invisible there and a mis-ordered clamp passes them all.
    #[test]
    fn the_curve_reproduces_the_take_where_the_room_binds() {
        /// Thin enough that the stock standing above the floor covers fewer deer than the crew can
        /// reach — the only condition under which the clamp's *position* is observable at all.
        const THIN_HERD: f32 = 70.0;

        let world = world_hunting_biomass(DEER, DEER_BODY, THIN_HERD);
        let fauna = world.resource::<FaunaConfigHandle>().get();
        // **THE PRECONDITIONS, and there are two**, because the mis-ordered clamp is only visible
        // where the room is the tightest term *and* the retreat is strong enough for the difference
        // between retreating four animals and retreating twenty-four to survive the whole-animal
        // floor. A calm quarry hides the defect; a fat herd hides it; the aurochs fixture above
        // hides it twice over, which is why this one is a Red Deer.
        let room = crate::fauna::herd_take_room(
            &herd_of_biomass(DEER, DEER_BODY, THIN_HERD),
            STRIP_IT_BARE,
            &fauna,
        );
        let affordable = crate::fauna::animals_affordable(room, DEER_BODY);
        let reach = crate::fauna::animals_engaged(SWEEP_CREW as f32, fauna.engage_rate_for(DEER));
        assert!(
            affordable > 0.0 && affordable < reach,
            "the thin fixture must let the ROOM bind at a crew of {SWEEP_CREW} ({affordable} \
             animals affordable against a reach of {reach}) while still affording a kill, or this \
             test is not about the room at all"
        );
        let stay = crate::fauna::stay_fraction(fauna.wariness_for(DEER), NEUTRAL_DISPERSION);
        assert!(
            stay < MOSTLY_BOLTS,
            "the fixture quarry must be WARY ({stay} stays), or clamping the room after the retreat \
             instead of before it moves nothing and this test cannot see the difference"
        );
        drop(fauna);

        // **AND THE ORDER ITSELF, asserted directly.** The reproduction sweep below compares the
        // curve against `hunt_take`, and the two share [`crate::fauna::resolve_hunt_engagement`] —
        // so a clamp moved on that seam moves *both* sides and the sweep cannot see it. This is the
        // half that can: clamping the room before the retreat means what stands can never exceed
        // `affordable x stay_fraction`, where clamping it after would leave the whole `affordable`
        // standing. The shipped suite guarded neither.
        let stayed = binding_terms(&world, DEER, DEER_BODY, THIN_HERD, SWEEP_CREW).1;
        assert!(
            stayed <= affordable * stay + LEDGER_AVERAGE_EPSILON,
            "{stayed} deer stood against {affordable} affordable at a {stay} stay — the escapement \
             room must clamp the ENGAGEMENT, before the retreat, or the party retreats a bigger \
             crowd than the take does and every room-bound turn is over-quoted"
        );

        the_curve_reproduces_the_take(DEER, DEER_BODY, THIN_HERD, STRIP_IT_BARE);
    }

    /// **A SOURCE HELD AT ITS FLOOR — the state a working crew keeps a herd in, and the one the
    /// standing-frame curve answered `0` for at every crew size.**
    ///
    /// The three fixtures above all stand well clear of their floor, so the curve's *frame* — which
    /// point in the turn it reads the herd at — cannot be seen in any of them: a fat herd's room is
    /// enormous either way. This one is the regime the game spends its time in. A crew working a
    /// source draws it back to the floor every turn, so at capture time
    ///
    /// - the escapement room is approximately **nothing** (the take just removed it), and
    /// - [`Herd::growth_this_turn`] is **zero**, because it is `biomass − biomass_before_regrowth`
    ///   and the take is subtracted from `biomass` after `regrow_biomass` stamps the pair — so the
    ///   growth-share backstop that exists to pay a source sitting at its floor is switched off by
    ///   exactly the harvesting that puts it there.
    ///
    /// Reported from play on a Rabbit Warren: the row published `actualYield 0.0216` — four rabbits —
    /// with a positive `arrivalSchedule` in all twenty slots, beside a compose sheet reading
    /// *"these hunters bring down ≈0 Rabbit Warren/turn"* and a `huntUsefulWorkers` of `0`.
    ///
    /// **The precondition is the falsification, and it is asserted rather than described**: the
    /// standing room here affords **zero whole animals**, so a curve that reads the herd as it stands
    /// is identically zero at every crew and every assertion below fails. Nothing else in this
    /// section stages that.
    #[test]
    fn the_curve_reproduces_the_take_on_a_herd_held_at_its_floor() {
        /// Exactly [`HELD_AT_THE_FLOOR`] of `herd_of_biomass`'s capacity — a herd a crew has drawn
        /// back to its floor and holds there.
        const ON_THE_FLOOR: f32 = 50_000.0;
        /// The floor that stock sits on.
        const HELD_AT_THE_FLOOR: f32 = 0.5;

        let mut world = world_hunting_biomass(DEER, DEER_BODY, ON_THE_FLOOR);
        let held = herd_of_biomass(DEER, DEER_BODY, ON_THE_FLOOR);
        {
            let fauna = world.resource::<FaunaConfigHandle>().get();
            assert_eq!(
                held.growth_this_turn(),
                0.0,
                "the fixture must stand as a WORKED source does — the take has already eaten this \
                 turn's growth, which is what silences the growth-share backstop"
            );
            let standing = crate::fauna::herd_take_room(&held, HELD_AT_THE_FLOOR, &fauna);
            assert_eq!(
                crate::fauna::animals_affordable(standing, DEER_BODY),
                0.0,
                "the standing room ({standing}) must afford NO whole animal, or the old frame \
                 answers the same number as the new one and this fixture proves nothing"
            );
            // Regrown HERE rather than through `fauna::next_turns_quarry`, deliberately: that is the
            // seam under test, and a precondition written in terms of it would go quiet in exactly
            // the sabotage this fixture exists to catch — leaving the reproduction assertion below to
            // report the failure instead of this one masking it.
            let mut grown = held.clone();
            crate::fauna::regrow_biomass(&mut grown, &fauna);
            let next = crate::fauna::herd_take_room(&grown, HELD_AT_THE_FLOOR, &fauna);
            assert!(
                crate::fauna::animals_affordable(next, DEER_BODY) > 0.0,
                "…while next turn's room ({next}) affords a real take — the whole of the gap this \
                 fixture exists to pin"
            );
        }

        // **AND THE PUBLISHED SCALAR AGREES WITH THE ROWS**, since both come out of the one producer
        // and the play report had them disagreeing by the whole of the answer: `huntUsefulWorkers`
        // read `NO_USEFUL_CREW` on a row that was feeding the band. Walked off the SOCKET rows rather
        // than by calling the curve again, so this is the two transports compared and not a function
        // compared with itself.
        let curve: Vec<crate::fauna::HuntCrewTake> =
            crew_curve(&mut world, &crew_ask(SWEEP_CREW, HELD_AT_THE_FLOOR))
                .iter()
                .map(|row| crate::fauna::HuntCrewTake {
                    workers: row.workers,
                    low: row.animals_low,
                    likely: row.animals_likely,
                    high: row.animals_high,
                })
                .collect();
        assert!(
            crate::fauna::hunt_useful_crew(&curve, crate::fauna::NO_MARGINAL_FLOOR) > crate::fauna::NO_USEFUL_CREW,
            "a herd paying a real take must publish a real useful-crew cap, not `no crew is useful \
             here`"
        );

        the_curve_reproduces_the_take(DEER, DEER_BODY, ON_THE_FLOOR, HELD_AT_THE_FLOOR);
    }

    /// **THE BINDING TERM FLIPS INSIDE THE STEPPER'S OWN RANGE**, which is why the sweep above is a
    /// sweep. Asserted directly so a retune that flattened the curve into something a scalar *could*
    /// carry fails here, loudly, rather than leaving the curve looking like over-engineering.
    ///
    /// # It is the ROOM that flips it, and after the un-floored reach it is the only thing that can
    ///
    /// The reach (`w × engage_rate × stay`) and the fight (`w × landed × damage / durability`) are
    /// **both linear in the crew**, so on a herd nobody can exhaust, whichever of them is smaller at
    /// one hunter is smaller at every hunter — the fight/engagement flip this test used to sweep for
    /// existed only because `floor(w × engage_rate).max(1)` made the reach a *staircase*, and a
    /// staircase crossing a line is an artefact of the rounding rather than a fact about hunting.
    ///
    /// What genuinely is not linear is the **escapement room**: it does not grow with the crew at
    /// all. So a thin herd is reach-bound at small crews and room-bound at large ones, the curve
    /// rises and then stops rising inside one stepper's range, and that plateau is precisely what no
    /// per-hunter scalar can carry. Read off the **published rows**, because that is the transport
    /// the client's stepper walks.
    #[test]
    fn the_binding_term_changes_within_one_stepper_range() {
        /// Thin enough that the stock standing above the floor covers fewer deer than a full crew
        /// can reach, and fat enough that a small crew is still the tighter term.
        const THIN_HERD: f32 = 70.0;

        let mut world = world_hunting_biomass(DEER, DEER_BODY, THIN_HERD);
        let rows = crew_curve(&mut world, &crew_ask(SWEEP_CREW, STRIP_IT_BARE));
        let plateau = crate::fauna::hunt_useful_crew(
            &rows
                .iter()
                .map(|row| crate::fauna::HuntCrewTake {
                    workers: row.workers,
                    low: row.animals_low,
                    likely: row.animals_likely,
                    high: row.animals_high,
                })
                .collect::<Vec<_>>(),
            crate::fauna::NO_MARGINAL_FLOOR,
        );
        let takes: Vec<f32> = rows.iter().map(|row| row.animals_likely).collect();
        assert!(
            plateau > 1 && plateau < SWEEP_CREW,
            "the curve must still be climbing at some crews and flat at others within \
             `1..={SWEEP_CREW}` (it plateaus at {plateau}: {takes:?}) — a single per-hunter rate \
             cannot express that, which is the whole reason this reply is a curve"
        );
    }

    /// **THE CREW OF ONE**, whose reach is a *fraction of one animal* — `1 × 0.17` of an aurochs.
    /// Pinned on its own because a sweep that started at two would never see it, and because this is
    /// the crew a rounding at either end of the pipeline silently deletes: the retired
    /// `max(.., 1)` used to hand it a whole animal it had not reached, and a bare `floor()` would
    /// hand it nothing, for ever.
    #[test]
    fn a_crew_of_one_reaches_one_animal_and_the_curve_says_so() {
        let world = world_hunting(AUROCHS, AUROCHS_BODY);
        let fauna = world.resource::<FaunaConfigHandle>().get();
        let rate = fauna.engage_rate_for(AUROCHS);
        let stay = crate::fauna::stay_fraction(fauna.wariness_for(AUROCHS), NEUTRAL_DISPERSION);
        assert!(
            rate < 1.0,
            "the fixture must have a FRACTIONAL engage_rate ({rate}) or this test is not about the \
             part body at all"
        );
        assert_eq!(
            crate::fauna::animals_engaged(1.0, rate),
            rate,
            "one hunter reaches its own rate — a part body, neither rounded up to one nor down to \
             nothing"
        );
        drop(fauna);

        let mut world = world;
        let rows = crew_curve(&mut world, &crew_ask(1, STRIP_IT_BARE));
        assert_eq!(rows.len(), 1);
        assert_eq!(rows[0].workers, 1);

        // **THE PART BODY SURVIVES THE RETREAT, stated as the difference it makes.** The retreat
        // draws whole bodies and keeps the remainder in closed form, so what stands in front of a
        // lone hunter is `rate × stay_fraction` of an animal — a re-floor at this stage would leave
        // it exactly zero and the fight nothing to bank.
        let (killed, stayed) = binding_terms(&world, AUROCHS, AUROCHS_BODY, FAT_HERD, 1);
        assert_eq!(
            stayed,
            rate * stay,
            "one hunter corners `engage_rate` of an animal and keeps `stay_fraction` of that"
        );
        assert!(
            stayed > 0.0 && stayed < 1.0,
            "the fixture must actually be a PART body ({stayed}), or it exercises neither rounding"
        );

        // **AND THE LONE HUNTER REALLY DOES GET ONE.** A single turn reads `0` here — a
        // 150-durability aurochs takes about sixteen hunter-turns and the damage is banked, not lost
        // — so asserting on turn one alone would be asserting on the pulse rather than on the reach.
        // That bank ([`crate::combat::DamageLedger`]) is what makes a sub-body reach a *cadence*
        // rather than a never.
        assert!(
            killed > 0.0,
            "a crew of one must bring an aurochs down eventually ({killed}/turn sustained); the \
             wound ledger is what carries its part body between turns"
        );
        let sampled = sim_take(&world, AUROCHS, AUROCHS_BODY, FAT_HERD, 1, STRIP_IT_BARE);
        let paid = sampled.mean;
        assert!(
            (rows[0].animals_likely - paid).abs()
                <= SUSTAINED_RATE_EPSILON + SAMPLED_STANDARD_ERRORS * sampled.standard_error,
            "and the published crew-of-one row ({}) is still what the turn pays, sustained \
             ({paid}/turn) — the row is a RATE, so it says `one aurochs about every eleven turns` \
             rather than the `0` a single floored turn reports",
            rows[0].animals_likely
        );
        assert!(
            rows[0].animals_likely > 0.0,
            "…and it is not zero, which is the answer the floored count gave the player"
        );
    }

    /// **`(sustained kills per turn, animals standing to be killed)` for one crew** — the pair whose
    /// comparison says which term is binding, read off the production seam
    /// ([`crate::fauna::resolve_hunt_engagement`]) rather than restated, so a precondition cannot
    /// quietly assert the thing it is guarding.
    ///
    /// **Averaged over [`LEDGER_TURNS`], because a single turn cannot answer the question.**
    /// `HuntFight::brought_down` is floored to WHOLE animals and the unfinished damage is banked on
    /// the quarry (`combat::DamageLedger`), so a party working a 150-durability aurochs reads `0` for
    /// several turns and then `1`. Reading turn one would call every big-game party fight-bound at a
    /// rate of zero. The average over a run with the ledger carrying is the party's real capacity —
    /// and, because the ledger also clamps each blow to what is standing, it is exactly
    /// `min(fight_rate, stayed)`, which is what makes the comparison below a decision procedure.
    fn binding_terms(
        world: &World,
        species: &str,
        body_mass: f32,
        biomass: f32,
        workers: u32,
    ) -> (f32, f32) {
        let fauna = world.resource::<FaunaConfigHandle>().get();
        let party = fixture_party(world, body_mass, workers);
        let mut herd = herd_of_biomass(species, body_mass, biomass);
        let mut killed = 0.0_f32;
        let mut stayed = 0.0_f32;
        for _ in 0..LEDGER_TURNS {
            let resolved = crate::fauna::resolve_hunt_engagement(
                &herd,
                &fauna,
                &party,
                workers as f32,
                STRIP_IT_BARE,
                HuntDraw::EXPECTED,
                crate::fauna::EngagementQuantum::WholeAnimals,
            );
            // The wounds carry, exactly as `hunt_take` carries them. The herd's biomass is left
            // alone: these fixtures stand far above every floor, so the room is constant and the
            // only thing moving between turns is the damage banked on the quarry.
            herd.wounds = resolved.fight.wounds;
            killed += resolved.fight.brought_down;
            stayed = resolved.stayed;
        }
        (killed / LEDGER_TURNS as f32, stayed)
    }

    /// Long enough that the slowest fixture kill (a 150-durability aurochs under one hunter, ~16
    /// turns a body) is averaged over many completed animals rather than over the accident of where
    /// the window ended.
    const LEDGER_TURNS: u32 = 400;

    /// **Does the FIGHT bind for this crew, or the engagement?**
    ///
    /// The ledger clamps each turn's blow to what is standing, so the sustained kill rate is exactly
    /// `min(fight_rate, stayed)`: strictly below what stood means the party could not finish what it
    /// cornered (the fight binds); level with it means it killed everything that stayed and wanted
    /// more animals (the engagement binds).
    fn fight_binds(world: &World, species: &str, body_mass: f32, workers: u32) -> bool {
        let (killed, stayed) = binding_terms(world, species, body_mass, FAT_HERD, workers);
        killed < stayed - LEDGER_AVERAGE_EPSILON
    }

    /// Slack for the float accumulation in [`binding_terms`]'s sum — an engagement-bound crew kills
    /// *exactly* what stands, so anything short of it by more than a rounding error is the fight.
    const LEDGER_AVERAGE_EPSILON: f32 = 1e-4;

    /// **The gap a FINITE run leaves between the published rate and a measured average**, and it is
    /// derived rather than tuned.
    ///
    /// At most one unfinished body is sitting on the quarry's wound ledger when the window closes,
    /// and it is never counted — so a [`LEDGER_TURNS`]-turn average of the floored take runs up to
    /// `1 / LEDGER_TURNS` animals a turn *below* the rate. Widening the window tightens the bound on
    /// its own, which is what stops this from becoming a number somebody nudges.
    const SUSTAINED_RATE_EPSILON: f32 = 1.0 / LEDGER_TURNS as f32;

    /// Take everything the herd can spare: these fixtures are about the engagement and the fight, so
    /// the floor is deliberately not a term in them.
    const STRIP_IT_BARE: f32 = 0.0;
    /// The shipped Wild Aurochs body — stated so `herd_of` and the client-side `affordable` /
    /// `carryable` arithmetic in the sweep divide by the same number the roster does.
    const AUROCHS_BODY: f32 = 120.0;
    /// The shipped Wild Boar body.
    const BOAR_BODY: f32 = 12.0;
    /// The shipped Snow Hare Warren body.
    const HARE_BODY: f32 = 0.6;
    /// The shipped mid-game quarry, and the *wary* one: `wariness 0.65`, so a party keeps barely a
    /// third of what it corners. That is what makes the room-clamp's position observable.
    const DEER: &str = "Red Deer";
    /// The shipped Red Deer body.
    const DEER_BODY: f32 = 15.0;
    /// A quarry that keeps less than half of what a party reaches — "wary enough that where the
    /// retreat sits in the order actually matters".
    const MOSTLY_BOLTS: f32 = 0.5;
    /// A kit that neither quietens nor advertises the party — the identity on the retreat, so the
    /// species' own `wariness` is the whole of it. The shipped spear kit declares no `dispersion`.
    const NEUTRAL_DISPERSION: f32 = 1.0;

    /// **THE BAND COLLAPSES TO A POINT, BIT-FOR-BIT, WHERE NOTHING IS STOCHASTIC** — the
    /// `actualYield*` invariant, on the curve.
    ///
    /// Both stochastic stages answer a *degenerate* distribution here: the retreat is held at
    /// `wariness 0` and the quarry is undefended with the lucky blow switched off, so every swing
    /// lands for a fixed weight and the swing law and `animals_that_stay` return their identities
    /// whatever quantile is asked for. (A DEFENDED quarry
    /// is never degenerate: the roll is a real binomial, see
    /// `the_band_narrows_per_hunter_as_the_crew_grows`.) `assert_eq!` on floats is therefore the
    /// correct assertion and not a tolerance waiting to be widened.
    #[test]
    fn the_band_collapses_to_a_point_when_nothing_is_stochastic() {
        let mut world = world_hunting(AUROCHS, AUROCHS_BODY);
        // **THE PRECONDITIONS**, both of them: a band that is open on either stage would make this
        // pass for the wrong reason, and a `forecast_range_sigmas` of zero would make it pass for no
        // reason at all.
        let combat = world.resource::<CombatConfigHandle>().get();
        assert!(
            combat.forecast_range_sigmas > 0.0,
            "a zero band width would collapse every quantile trivially and assert nothing"
        );
        // **No lucky blow either**: a landed blow downs a body outright with chance
        // `(blow / durability)^steepness`, a real spread even where every swing lands; a steepness
        // this high takes the chance to nothing for any blow under the body's durability.
        const NO_LUCKY_BLOW_STEEPNESS: f32 = 1.0e6;
        let mut luckless = (*combat).clone();
        luckless.lucky_steepness = NO_LUCKY_BLOW_STEEPNESS;
        world.insert_resource(CombatConfigHandle::new(std::sync::Arc::new(luckless)));
        let fauna = world.resource::<FaunaConfigHandle>().get();
        assert!(
            fauna.wariness_for(AUROCHS) > 0.0,
            "the shipped roster must be wary here, so holding it at zero below is a real change"
        );
        // **Undefended, so every swing lands**: the roll is `attack / (attack + defense)`, which is
        // exactly one against a defence of nothing.
        let mut undefended = fauna.without_retreat();
        for def in undefended.species.values_mut() {
            if def.display_name == AUROCHS {
                def.combat.defense = 0.0;
            }
        }
        world.insert_resource(FaunaConfigHandle::new(std::sync::Arc::new(undefended)));

        let rows = crew_curve(&mut world, &crew_ask(SWEEP_CREW, STRIP_IT_BARE));
        let mut saw_a_kill = false;
        for row in &rows {
            assert_eq!(
                (row.animals_low, row.animals_high),
                (row.animals_likely, row.animals_likely),
                "with no randomness in either stage, low/likely/high must be the SAME NUMBER at a \
                 crew of {} — not merely close",
                row.workers
            );
            saw_a_kill |= row.animals_likely > 0.0;
        }
        assert!(
            saw_a_kill,
            "the collapsed curve must still kill something, or three zeroes proved the invariant"
        );
    }

    /// **THE BAND IS `O(sqrt(w))`, AND A PER-HUNTER BAND WOULD BE `O(w)`** — the error a scalar
    /// shape would have shipped invisibly, because a band that is a point at some tuning would let no
    /// fixture catch it.
    ///
    /// A defended quarry's fight is a genuine binomial (the roll lands `attack / (attack + defense)`
    /// of the blows), so no staging is needed; asserted on the shape rather than on a number: quadrupling the crew must **less than double** the
    /// per-hunter spread away — under a linear band it would hold it exactly constant, and under any
    /// super-linear one it would grow.
    #[test]
    fn the_band_narrows_per_hunter_as_the_crew_grows() {
        /// Big enough that the whole-animal floor is not the dominant term in the spread — a crew
        /// whose whole band rounds into one body says nothing about its width.
        const SMALL_CREW: u32 = 40;
        const BIG_CREW: u32 = 160;

        let mut world = world_hunting(AUROCHS, AUROCHS_BODY);

        let rows = crew_curve(&mut world, &crew_ask(BIG_CREW, STRIP_IT_BARE));
        let spread = |workers: u32| {
            let row = &rows[workers as usize - 1];
            assert_eq!(row.workers, workers);
            row.animals_high - row.animals_low
        };
        let small = spread(SMALL_CREW);
        let big = spread(BIG_CREW);
        // **LIVENESS FIRST.** "The band narrows" is trivially true of two zeroes, and a fixture that
        // closed the band would assert exactly nothing.
        assert!(
            small > 0.0 && big > 0.0,
            "the roll must leave the band OPEN at both crews ({small} / {big}), or \
             this test proves nothing about its shape"
        );
        let ratio = big / small;
        assert!(
            ratio < 2.5,
            "quadrupling the crew widened the band {ratio}x. A `sqrt` band widens ~2x; a PER-HUNTER \
             band multiplied by the crew would widen 4x — which is the shape this reply refuses to \
             publish"
        );
        let per_hunter_big = big / BIG_CREW as f32;
        let per_hunter_small = small / SMALL_CREW as f32;
        assert!(
            per_hunter_big < per_hunter_small,
            "the per-hunter spread must NARROW as the crew grows ({} at {BIG_CREW} vs {} at \
             {SMALL_CREW}) — that is what makes the band unpublishable as a per-hunter scalar",
            per_hunter_big,
            per_hunter_small
        );
    }

    /// **A curve is answered at the RESIDENT tuning, never the expedition's.** The raid sheet beside
    /// it prices a detached raid at `expedition_danger_multiplier` (1.5x lethality as shipped), and
    /// borrowing those rows for the Assign Herders panel would over-quote the fight by half again.
    #[test]
    fn the_crew_curve_fights_at_resident_lethality_not_the_expeditions() {
        let mut world = world_hunting(AUROCHS, AUROCHS_BODY);
        let combat = world.resource::<CombatConfigHandle>().get();
        assert!(
            combat.expedition_danger_multiplier > 1.0,
            "the shipped multiplier must actually differ, or the two tunings are the same fixture"
        );
        let resident = crew_curve(&mut world, &crew_ask(SWEEP_CREW, STRIP_IT_BARE));

        // The same curve with the danger multiplier folded into the BASE tuning — i.e. what the rows
        // would read if the answer had been priced as a raid.
        let mut world_as_a_raid = world_hunting(AUROCHS, AUROCHS_BODY);
        let mut bloodier = (*combat).clone();
        bloodier.lethality *= combat.expedition_danger_multiplier;
        world_as_a_raid.insert_resource(CombatConfigHandle::new(std::sync::Arc::new(bloodier)));
        let as_a_raid = crew_curve(&mut world_as_a_raid, &crew_ask(SWEEP_CREW, STRIP_IT_BARE));

        assert!(
            resident
                .iter()
                .zip(&as_a_raid)
                .any(|(here, raid)| here.animals_likely < raid.animals_likely),
            "a resident crew must be quoted a SMALLER take than the same crew priced at expedition \
             lethality somewhere on the sweep — if the two curves are identical this test has \
             stopped distinguishing them"
        );
    }

    /// A crew cap of zero asks for nothing, and is answered with nothing — the same "0 scans
    /// nothing" contract `max_party_workers` already carries, so a panel with no assignable workers
    /// gets an empty curve rather than a refusal.
    #[test]
    fn a_band_that_can_field_nobody_gets_an_empty_curve() {
        let mut world = world_hunting(BOAR, BOAR_BODY);
        assert!(crew_curve(&mut world, &crew_ask(0, STRIP_IT_BARE)).is_empty());
    }

    // --- THE CURVE IS A RATE ---------------------------------------------------------------------

    /// **THE DEFECT, PINNED: a crew whose whole turn floors to zero must still read its rate.**
    ///
    /// Eight speared hunters on a Wild Aurochs deal `8 × (20 − 6) = 112` damage into a body worth
    /// `150`, and the `engage_rate 0.17` lets them corner exactly one animal of which `0.8` stays —
    /// so the blow is capped at `0.8 × 150 = 120` and `floor(112 / 150)` is **`0`**. The published
    /// curve read `0` there, and the panel printed *"≈0 WILD AUROCHS/TURN · 0.00 FOOD"* beside a work
    /// row quoting food from the very same take.
    ///
    /// The expectation is asserted against the **continuous form, rebuilt from the party and the
    /// quarry** rather than read back off `HuntFight` — a curve that echoed its own intermediate
    /// would satisfy any comparison against itself.
    #[test]
    fn a_crew_whose_turn_floors_to_zero_still_reads_its_rate() {
        /// The crew the defect was measured at: past the point where the fight binds, and far below
        /// the twelfth hunter where the engagement staircase finally steps.
        const ZERO_READING_CREW: u32 = 8;

        let mut world = world_hunting(AUROCHS, AUROCHS_BODY);
        let party = fixture_party(&world, AUROCHS_BODY, ZERO_READING_CREW);
        let fauna = world.resource::<FaunaConfigHandle>().get();
        let quarry = fauna.quarry_fight_for(AUROCHS);
        let engagement = crate::fauna::resolve_hunt_engagement(
            &herd_of_biomass(AUROCHS, AUROCHS_BODY, FAT_HERD),
            &fauna,
            &party,
            ZERO_READING_CREW as f32,
            STRIP_IT_BARE,
            HuntDraw::EXPECTED,
            crate::fauna::EngagementQuantum::WholeAnimals,
        );

        // **THE PRECONDITION, and without it this test cannot tell the defect from the fix.** The
        // single-turn floored count really must be zero here — on an un-hunted herd, which is the
        // state a query always answers from.
        assert_eq!(
            engagement.fight.brought_down, 0.0,
            "a crew of {ZERO_READING_CREW} must bring down NO whole aurochs in one turn, or the \
             fixture has stopped reproducing the defect and this test asserts nothing"
        );

        // The continuous form, rebuilt: every crew's landed damage over the quarry's durability,
        // capped by what stood there, **in expectation over the roll** (`E[min(D, cap)]`, the
        // concave clamp's true mean), struck per retreat outcome below because the crowd round the
        // herd depends on how many animals stayed.
        let expected_tuning = crate::combat::CombatTuning {
            draw: crate::combat::StrikeDraw::Quantile {
                sigmas: crate::combat::EXPECTED_STRIKES,
            },
            ..party.tuning
        };
        // **Capped by what stood, OUTCOME BY OUTCOME** — the blow is clamped to the bodies each draw
        // of the retreat leaves standing, so the rate is the average of the capped blows over the
        // retreat's distribution, not the blow capped at the retreat's mean.
        let wariness =
            crate::fauna::herd_wariness(&herd_of_biomass(AUROCHS, AUROCHS_BODY, FAT_HERD), &fauna);
        let continuous: f32 = party
            .stayer_outcomes(
                crate::fauna::Contact::unclamped(engagement.engaged),
                wariness,
            )
            .iter()
            .map(|outcome| {
                let cap = outcome.stayed * quarry.profile.durability / party.tuning.lethality;
                let laws = crate::fauna::party_swing_laws(
                    &party,
                    ZERO_READING_CREW as f32,
                    &quarry.profile,
                    outcome.stayed,
                    &expected_tuning,
                );
                outcome.probability
                    * crate::combat::expected_absorbed_damage(&laws, cap)
                    * party.tuning.lethality
                    / quarry.profile.durability
            })
            .sum();
        assert!(
            continuous > 0.0,
            "the fixture crew must actually be able to hurt the quarry, or `0 == 0` would pass"
        );
        drop(fauna);

        let rows = crew_curve(&mut world, &crew_ask(ZERO_READING_CREW, STRIP_IT_BARE));
        let published = rows[ZERO_READING_CREW as usize - 1].animals_likely;
        assert!(
            (published - continuous).abs() <= LEDGER_AVERAGE_EPSILON,
            "the curve published {published} aurochs/turn for a crew of {ZERO_READING_CREW} where \
             the fight's own arithmetic says {continuous} — the row is the RATE, not the turn's \
             floored body count"
        );
    }

    /// **THE PLATEAU, SWEPT** — the eleven adjacent stepper positions the floored curve read `0` at.
    ///
    /// Two claims over `1..=STEPPER_CREW`, and each catches a different way of getting this wrong:
    /// **non-zero wherever the crew can damage the quarry at all** (the defect), and **the useful crew
    /// is the curve's peak** — a row past the peak may be LOWER.
    ///
    /// # ⛔ The curve is NOT monotone in the crew, and that is the take's own shape
    ///
    /// The row is the take's mean over the retreat, and the retreat draws whole bodies while keeping
    /// the part body at its expectation. A crew whose reach crosses a whole body turns a certain part
    /// body into a lottery the fight then clamps: on this fixture five hunters take `0.467` aurochs a
    /// turn and six take `0.451`. That dip is what the live take pays, so no clamp or smoothing may
    /// hide it — and `fauna::hunt_useful_crew` reads the **last rise**, so the crew it publishes is
    /// the peak, which is the right thing to tell a player.
    #[test]
    fn the_curve_is_non_zero_and_rises_across_the_whole_plateau() {
        /// The stepper the panel that reported this actually shows — a thirteen-worker band.
        const STEPPER_CREW: u32 = 13;

        let mut world = world_hunting(AUROCHS, AUROCHS_BODY);
        let fauna = world.resource::<FaunaConfigHandle>().get();
        let quarry = fauna.quarry_fight_for(AUROCHS);
        // **Can this crew hurt the quarry at all** — the resolver's own gate, per crew, so a genuine
        // zero (no gear that clears `defense`) is never demanded to be non-zero below.
        let can_damage: Vec<bool> = (1..=STEPPER_CREW)
            .map(|workers| {
                fixture_party(&world, AUROCHS_BODY, workers)
                    .crews
                    .iter()
                    .any(|crew| {
                        crate::fauna::crew_worth_planning(
                            &crew.hunter,
                            crew.dispersion,
                            &quarry,
                            &crate::combat::CombatTuning::default(),
                        )
                    })
            })
            .collect();
        assert!(
            can_damage.iter().all(|able| *able),
            "the fully-armed fixture must clear the aurochs' defence at every crew in \
             `1..={STEPPER_CREW}` ({can_damage:?}), or the sweep below is asserting on a fixture \
             that cannot kill"
        );
        drop(fauna);

        let rows = crew_curve(&mut world, &crew_ask(STEPPER_CREW, STRIP_IT_BARE));
        for row in &rows {
            assert!(
                row.animals_likely > 0.0,
                "a crew of {} clears the quarry's defence, so it takes a NON-ZERO number of aurochs \
                 a turn — the whole curve read `0` across this plateau, at every equipment level",
                row.workers
            );
        }
        let takes: Vec<crate::fauna::HuntCrewTake> = rows
            .iter()
            .map(|row| crate::fauna::HuntCrewTake {
                workers: row.workers,
                low: row.animals_low,
                likely: row.animals_likely,
                high: row.animals_high,
            })
            .collect();
        let useful = crate::fauna::hunt_useful_crew(&takes, crate::fauna::NO_MARGINAL_FLOOR);
        let peak = rows
            .iter()
            .map(|row| row.animals_likely)
            .fold(0.0_f32, f32::max);
        let at_useful = rows[useful as usize - 1].animals_likely;
        assert!(
            at_useful >= peak / (1.0 + crate::fauna::CREW_TAKE_RISE_TOLERANCE),
            "the useful crew ({useful}, taking {at_useful}) must be the curve's peak ({peak}) — a \
             row past the peak may be lower, but the crew the board offers is the one that takes most"
        );
        assert!(
            rows.iter()
                .take(useful as usize)
                .all(|row| row.animals_likely <= at_useful * (1.0 + LEDGER_AVERAGE_EPSILON)),
            "no crew below the useful one may out-take it"
        );
    }

    /// **THE BAND BRACKETS ITS MEAN, ON EVERY SPECIES AND EVERY CREW.**
    ///
    /// `likely` is the take's mean over the retreat's outcomes; `low` / `high` are the take at the
    /// retreat's `∓sigmas` quantile draws. `high >= likely` follows from the take rising with the
    /// stayers. `low <= likely` does **not** follow by construction — a mean can sit below a lower
    /// quantile's take on a concave, skewed reading — so it is asserted here across the whole roster
    /// rather than assumed, and it is **not** clamped anywhere: a failure here is a finding to report.
    #[test]
    fn the_curve_band_brackets_its_mean_across_the_roster() {
        /// Slack for two independently-summed float readings of one take.
        const ORDER_EPSILON: f32 = 1e-4;

        let roster: Vec<(String, f32)> = FaunaConfig::builtin()
            .species
            .values()
            .map(|def| (def.display_name.clone(), def.body_mass))
            .collect();
        let mut out_of_order = Vec::new();
        let mut rows_checked = 0usize;
        for (species, body_mass) in &roster {
            let mut world = world_hunting(species, *body_mass);
            for row in crew_curve(&mut world, &crew_ask(SWEEP_CREW, STRIP_IT_BARE)) {
                rows_checked += 1;
                let (low, likely, high) = (row.animals_low, row.animals_likely, row.animals_high);
                let slack = ORDER_EPSILON * likely.max(1.0);
                if low > likely + slack || likely > high + slack {
                    out_of_order.push(format!(
                        "{species} crew {}: low {low} likely {likely} high {high}",
                        row.workers
                    ));
                }
            }
        }
        assert!(
            rows_checked >= roster.len(),
            "liveness: every species must publish a curve"
        );
        assert!(
            out_of_order.is_empty(),
            "the band must bracket its mean on every row — out of order:\n{}",
            out_of_order.join("\n")
        );
    }

    /// **THE CURVE AND `realized` ARE THE SAME TAKE, AND THE GAP BETWEEN THEM IS STATED.**
    ///
    /// The bug was two shipped surfaces disagreeing on one screen: the work row published a
    /// `SourceYield::realized` of ~`0.84` food while the compose panel, quoting the curve, said
    /// `0.00`. They are computed by genuinely different routes — the curve is one turn's expected
    /// rate at the herd's current stock, `project_realized_hunt` is a forward average over
    /// `forecast_horizon_turns` turns of regrow → take — so they cannot be asserted equal, and this
    /// pins the relationship instead.
    ///
    /// **`realized` runs at or below the curve by one unfinished body** spread over the horizon, plus
    /// [`REALIZED_DRAWDOWN_SLACK`]: it sums the *quantised* kills, so up to one body's damage is still
    /// on the wound ledger when the horizon ends and is never counted. The fixture is deliberately a
    /// fat herd at a near-stable stock, so that residual body is the whole of the difference.
    ///
    /// **Both sides are the take's mean over the retreat** (`fauna::expected_kill_over_retreat`) —
    /// neither hands the fight the retreat's mean head count — which is what lets the bound stay one
    /// body: before the curve averaged too, it sat ~14% above `realized` on this fixture, the retreat's
    /// concavity rather than any ledger remainder.
    #[test]
    fn the_curve_and_realized_agree_on_a_stable_stock() {
        /// The crew the defect was reported at, and the one whose two surfaces disagreed.
        const REPORTED_CREW: u32 = 8;

        let mut world = world_hunting(AUROCHS, AUROCHS_BODY);
        let horizon = world
            .resource::<ExpeditionConfigHandle>()
            .get()
            .hunt
            .forecast_horizon_turns;
        let rows = crew_curve(&mut world, &crew_ask(REPORTED_CREW, STRIP_IT_BARE));
        let published = rows[REPORTED_CREW as usize - 1].animals_likely;

        let fauna = world.resource::<FaunaConfigHandle>().get();
        let herd = herd_of_biomass(AUROCHS, AUROCHS_BODY, FAT_HERD);
        let party = fixture_party(&world, AUROCHS_BODY, REPORTED_CREW);
        let realized = crate::fauna::project_realized_hunt(
            &herd,
            &fauna,
            RESIDENT_CARRY_PER_WORKER,
            &party,
            NEUTRAL_OUTPUT,
            REPORTED_CREW as f32,
            STRIP_IT_BARE,
            horizon,
            crate::fauna::ProjectionStart::BeforeRegrowth,
        );
        // Animals to food. One conversion, the species' own (`HuntYield::apply`), so the comparison
        // is not two different readings of the roster.
        let curve_food = crate::fauna::herd_hunt_yield(&herd, &fauna)
            .apply(published * AUROCHS_BODY, NEUTRAL_OUTPUT)
            .provisions;

        // **LIVENESS FIRST** — two zeroes would satisfy every bound below, and two zeroes is exactly
        // what the defect published on one of the two sides.
        assert!(
            curve_food > 0.0 && realized.provisions > 0.0,
            "both surfaces must quote a real take ({curve_food} food from the curve, {} from \
             `realized`), or this test cannot see the disagreement it exists for",
            realized.provisions
        );
        assert!(
            realized.provisions <= curve_food + LEDGER_AVERAGE_EPSILON,
            "`realized` ({}) must not exceed the curve ({curve_food}): it sums the quantised kills \
             over a stock the crew is drawing down, so it can only lag",
            realized.provisions
        );
        let shortfall = (curve_food - realized.provisions) / curve_food;
        // **The bound is DERIVED, not tuned.** `project_realized_hunt` sums whole animals, so at
        // most one body's worth of damage is still banked on the quarry when the window closes and
        // is never counted — `1 / (rate × horizon)` of the total. Lengthening the horizon or arming
        // the crew tightens this on its own, which is what keeps it from becoming a number somebody
        // nudges whenever a retune moves the roster.
        let unfinished_body = 1.0 / (published * horizon as f32);
        assert!(
            shortfall <= unfinished_body + REALIZED_DRAWDOWN_SLACK,
            "`realized` ({}) trails the curve ({curve_food}) by {:.1}% — more than the one \
             unfinished body a {horizon}-turn window can leave on the ledger ({:.1}%) plus the \
             fixture's own drawdown, so the two have stopped being the same take",
            realized.provisions,
            shortfall * 100.0,
            unfinished_body * 100.0
        );
    }

    /// **What the herd itself moves under the crew across a `realized` window**, on top of the
    /// unfinished body the horizon leaves on the ledger.
    ///
    /// The fixture is deliberately a fat herd — the run takes a few percent of the standing stock
    /// and logistic regrowth returns most of it — so this is a small allowance rather than the term
    /// that dominates. On a herd the crew genuinely strips, the gap *is* the drawdown and no
    /// tolerance would make the two numbers agree; that is why [`answer_hunt_crew_take`]'s doc states
    /// them as two quantities rather than one.
    const REALIZED_DRAWDOWN_SLACK: f32 = 0.01;

    /// A band with no productivity bonus — the identity on `HuntYield::apply`, so the comparison
    /// above is about the take rather than about a multiplier.
    const NEUTRAL_OUTPUT: f32 = 1.0;

    /// **A CREW NOT WORTH SENDING READS A SLIVER, AND THE VIABILITY READING SAYS SO.** Bare hands are
    /// `attack 1` against a Wild Aurochs' `defense 6` - the roll still lands one blow in seven, so the
    /// curve quotes the true (tiny) expectation rather than a hard zero, and the crew is not worth
    /// planning around (`fauna::crew_worth_planning`, the viability reading the staffing and the kit
    /// picker share): no headcount is *sent* at it.
    ///
    /// The sliver must sit under the floor in food per hunter (`combat_config.min_viable_take`) at
    /// every crew on the sweep, and the liveness half is that it is positive: the fix must not become
    /// "never publish a number".
    #[test]
    fn a_crew_that_cannot_hurt_the_quarry_still_reads_zero() {
        let mut world = world_hunting_bare_handed(AUROCHS, AUROCHS_BODY);
        let fauna = world.resource::<FaunaConfigHandle>().get();
        let quarry = fauna.quarry_fight_for(AUROCHS);
        let tuning = crate::combat::CombatTuning::default();
        // **THE PRECONDITION**: the fixture band really is holding nothing worth sending at any
        // crew on the sweep. Without it a stocked band would pass this for some *other* reason.
        let bare = BandEquipment::default();
        for workers in 1..=SWEEP_CREW {
            let party = fixture_party_with_wear(&world, &bare, AUROCHS_BODY, workers);
            assert!(
                party
                    .crews
                    .iter()
                    .all(|crew| !crate::fauna::crew_worth_planning(
                        &crew.hunter,
                        crew.dispersion,
                        &quarry,
                        &tuning,
                    )),
                "a crew of {workers} from an unstocked band must fall under the viability floor on a \
                 `defense {}` aurochs, or this fixture is not the incapable one",
                quarry.profile.defense
            );
        }
        drop(fauna);

        let rows = crew_curve(&mut world, &crew_ask(SWEEP_CREW, STRIP_IT_BARE));
        for row in &rows {
            let food_per_hunter = row.animals_likely * quarry.food_per_body / row.workers as f32;
            assert!(
                row.animals_likely > 0.0 && food_per_hunter < tuning.min_viable_take,
                "a crew of {} that cannot clear the quarry's defence takes a positive sliver \
                 under the viability floor, not a hard zero and not a real take: {food_per_hunter} \
                 food per hunter against the floor {}",
                row.workers,
                tuning.min_viable_take
            );
        }
    }

    /// **`assume_kit_held` prices the kit as if the band held it.** A band holding nothing reads a
    /// curve under the viability floor for an aurochs the roster's spears clear; asked with `assume_kit_held` the
    /// same band reads what a band holding `max_workers` fresh units of the kit reads for the
    /// ordinary ask - the two curves are equal, row for row - so the outfitting window prices the
    /// outfit it is about to send out.
    #[test]
    fn an_assumed_kit_prices_the_curve_a_band_holding_it_reads() {
        let mut bare_world = world_hunting_bare_handed(AUROCHS, AUROCHS_BODY);
        let ordinary = crew_curve(&mut bare_world, &crew_ask(SWEEP_CREW, STRIP_IT_BARE));
        let aurochs_food = {
            let fauna = bare_world.resource::<FaunaConfigHandle>().get();
            fauna.quarry_fight_for(AUROCHS).food_per_body
        };
        let floor = crate::combat::CombatTuning::default().min_viable_take;
        assert!(
            ordinary
                .iter()
                .all(|row| row.animals_likely * aurochs_food / (row.workers as f32) < floor),
            "the precondition: a band holding nothing takes under the viability floor per hunter"
        );
        let mut assumed_ask = crew_ask(SWEEP_CREW, STRIP_IT_BARE);
        assumed_ask.assume_kit_held = true;
        let assumed = crew_curve(&mut bare_world, &assumed_ask);
        assert!(
            assumed
                .iter()
                .any(|row| row.animals_likely * aurochs_food / (row.workers as f32) >= floor),
            "the hypothetical kit must make the aurochs worth planning around"
        );

        // The same herd for a band that really holds `SWEEP_CREW` fresh units of the kit.
        let mut held_world = world_hunting_bare_handed(AUROCHS, AUROCHS_BODY);
        let equipment = held_world.resource::<EquipmentConfigHandle>().get();
        let kit = equipment
            .resolve_kit_for_job(Some(DEFAULT_HUNT_KIT), KitJob::Hunt)
            .expect("the shipped default hunt kit resolves");
        let mut held = BandEquipment::default();
        for item_id in kit.uses() {
            let tier = equipment
                .item(item_id)
                .expect("a kit names items the roster carries")
                .default_tier()
                .id
                .clone();
            held.stock(item_id, SWEEP_CREW, &tier, None);
        }
        let band = {
            let mut query = held_world.query::<(bevy::prelude::Entity, &BandId)>();
            query
                .iter(&held_world)
                .find(|(_, id)| id.0 == BAND)
                .map(|(entity, _)| entity)
                .expect("the fixture band")
        };
        held_world.entity_mut(band).insert(held);
        let real = crew_curve(&mut held_world, &crew_ask(SWEEP_CREW, STRIP_IT_BARE));
        assert_eq!(assumed, real);
    }

    /// The curve refuses on the same tokens the two older verbs do — it resolves the band, the herd
    /// and the kit through the one shared seam, and a floor outside `0..=1` is rejected rather than
    /// clamped.
    /// One refusal case's edit to an otherwise-valid crew-take query — the curve's twin of
    /// [`Perturbation`], named for the same reason: the boxed closure's type is what a `Vec` of
    /// these needs, and spelling it at the binding buries the only thing the table is about.
    type CrewPerturbation = Box<dyn Fn(&mut HuntCrewTakeQuery)>;

    /// **THE BOUND IS A CEILING, NOT A NARROWING** — the largest legal ask is still answered, so the
    /// refusal above cannot be satisfied by a validator that turned the query off.
    #[test]
    fn the_largest_legal_crew_is_still_answered() {
        let mut world = world_hunting(BOAR, BOAR_BODY);
        let ask = crew_ask(MAX_CREW_TAKE_WORKERS, A_FLOOR);
        let curve = crew_curve(&mut world, &ask);
        assert_eq!(
            curve.len(),
            MAX_CREW_TAKE_WORKERS as usize,
            "a crew exactly at the bound is a legal question with a full answer"
        );
    }

    /// ⛔ **A KEPT HERD'S CURVE QUOTES WHAT ITS CREW COLLECTS AFTER KEEPING**
    /// (`docs/plan_site_crews.md` §2.2), the deposit curve's rule. The row at crew `w` takes with
    /// `w − keep_hands`: the same herd with its bill stated at nothing is the unkept curve, and a
    /// bill of exactly [`KEEPING_HANDS`] shifts every row by that many hands — nothing while the
    /// crew is all keeping, then the unkept curve's row `w − KEEPING_HANDS`.
    /// **TAME THE WORLD'S HERD AND STATE ITS LIVE KEEPING BILL** — a quote prices the live bill at
    /// the state the next turn will find, never a stamp, so a test stating a bill states it through
    /// the ladder: the pastoral rung's `work_per_turn` scaled until the tamed herd's live
    /// `herd_upkeep_demand`, one regrowth on, reads `bill`.
    fn tame_with_live_bill(world: &mut World, bill: f32) {
        let ladder = world
            .resource::<crate::intensification::LadderConfigHandle>()
            .get();
        let fauna = world.resource::<FaunaConfigHandle>().get();
        let current = {
            let mut registry = world.resource_mut::<HerdRegistry>();
            let herd = &mut registry.herds[0];
            herd.tame_outright(FACTION, &ladder);
            // **Read where the quote reads it** — the herd as the next turn's take finds it.
            crate::fauna::herd_upkeep_demand(
                &crate::fauna::next_turns_quarry(herd, &fauna),
                &fauna,
                &ladder,
            )
        };
        let scaled = ladder.with_upkeep_scaled(shipped::animal_pastoral(), bill / current);
        world
            .resource_mut::<crate::intensification::LadderConfigHandle>()
            .replace(std::sync::Arc::new(scaled));
    }

    #[test]
    fn a_kept_herds_curve_nets_the_hands_its_crew_keeps_with() {
        /// Whole hands the stated bill costs.
        const KEEPING_HANDS: u32 = 2;
        /// A probe bill, to read the rate a keeping hand works at before stating the real one.
        const PROBE_BILL: f32 = 1.0;
        /// A bill of nothing — the same tamed herd, unkept.
        const NO_BILL: f32 = 0.0;
        /// Float slack on a curve struck at a keeping count off one division.
        const TOLERANCE: f32 = 1e-3;
        let curve_at = |bill: Option<f32>| {
            let mut world = world_hunting(DEER, DEER_BODY);
            tame_with_live_bill(&mut world, bill.unwrap_or(NO_BILL));
            crew_curve(
                &mut world,
                &crew_ask(SWEEP_CREW, crate::components::DEFAULT_ESCAPEMENT_FLOOR),
            )
        };
        // The rate one keeping hand works at, for this band's ledger — read off the seam itself.
        let rate = {
            let mut world = world_hunting(DEER, DEER_BODY);
            let equipment = world.resource::<EquipmentConfigHandle>().get();
            let wear = world
                .query::<&BandEquipment>()
                .iter(&world)
                .next()
                .cloned()
                .unwrap_or_default();
            let ladder = world
                .resource::<crate::intensification::LadderConfigHandle>()
                .get();
            let mut herd = world.resource::<HerdRegistry>().herds[0].clone();
            herd.tame_outright(FACTION, &ladder);
            let keeping = crate::fauna::CrewKeeping {
                rung: herd.standing().held,
                demand: PROBE_BILL,
            };
            PROBE_BILL / crate::fauna::crew_keep_hands(Some(keeping), &equipment, &wear, SWEEP_CREW)
        };
        let unkept = curve_at(Some(NO_BILL));
        let kept = curve_at(Some(KEEPING_HANDS as f32 * rate));
        assert!(
            unkept.iter().any(|row| row.animals_likely > 0.0),
            "liveness: the unkept curve must take something"
        );
        for row in &kept {
            let expected = row
                .workers
                .checked_sub(KEEPING_HANDS)
                .and_then(|take| take.checked_sub(1))
                .map_or(0.0, |index| unkept[index as usize].animals_likely);
            assert!(
                (row.animals_likely - expected).abs() < TOLERANCE,
                "crew {}: a kept herd's row is the unkept row {KEEPING_HANDS} hands smaller — {} \
                 against {expected}",
                row.workers,
                row.animals_likely
            );
        }
    }

    /// ⛔ **THE HUNT CURVE STATES THE HANDS EACH CREW KEEPS WITH, AND THEY RISE WITH THE BILL.**
    /// The same tamed herd at two live bills: each row's `keep_hands` is the split its take is
    /// struck on, so the dearer bill keeps with more hands wherever the crew is not all keeping.
    #[test]
    fn a_hunt_curves_keep_hands_rise_with_the_bill() {
        /// A bill a sweep crew covers with hands to spare.
        const LIGHT_BILL: f32 = 1.0;
        /// Twice that.
        const HEAVY_BILL: f32 = 2.0;
        let curve_at = |bill: f32| {
            let mut world = world_hunting(DEER, DEER_BODY);
            tame_with_live_bill(&mut world, bill);
            crew_curve(
                &mut world,
                &crew_ask(SWEEP_CREW, crate::components::DEFAULT_ESCAPEMENT_FLOOR),
            )
        };
        let light = curve_at(LIGHT_BILL);
        let heavy = curve_at(HEAVY_BILL);
        let last = light.len() - 1;
        assert!(
            light[last].keep_hands > 0.0,
            "liveness: a tamed herd's crew keeps it"
        );
        assert!(
            heavy[last].keep_hands > light[last].keep_hands,
            "a heavier bill keeps with more hands: {} against {}",
            heavy[last].keep_hands,
            light[last].keep_hands
        );
    }

    /// ⛔ **ONCE TAMED IS WHAT THIS CREW TAKES ON THE TAMED HERD, ITS KEEPING NETTED** — the hunt
    /// twin of the forage curve's `next_rung_take`. A wild herd owes nothing, so its rows keep with
    /// no hands; each row's next-rung figures must be the same crew's row on that herd once tamed —
    /// the pastoral bill re-struck and netted — never a crew-blind payoff.
    #[test]
    fn a_wild_herds_once_tamed_figure_is_the_tamed_herds_own_row() {
        /// Float slack on a curve struck twice through the same arithmetic.
        const TOLERANCE: f32 = 1e-4;
        let floor = crate::components::DEFAULT_ESCAPEMENT_FLOOR;
        let mut wild = world_hunting(DEER, DEER_BODY);
        let quoted = crew_curve(&mut wild, &crew_ask(SWEEP_CREW, floor));
        let mut tamed = world_hunting(DEER, DEER_BODY);
        {
            let ladder = tamed
                .resource::<crate::intensification::LadderConfigHandle>()
                .get();
            tamed.resource_mut::<HerdRegistry>().herds[0].tame_outright(FACTION, &ladder);
        }
        let on_the_tamed = crew_curve(&mut tamed, &crew_ask(SWEEP_CREW, floor));
        assert!(
            quoted.iter().any(|row| row.next_rung_keep_hands > 0.0),
            "liveness: the tamed herd owes keeping, so some crew keeps it once tamed"
        );
        for (row, tamed_row) in quoted.iter().zip(&on_the_tamed) {
            assert!(
                (row.next_rung_animals_likely - tamed_row.animals_likely).abs() < TOLERANCE,
                "crew {}: once tamed is the tamed herd's own row — {} against {}",
                row.workers,
                row.next_rung_animals_likely,
                tamed_row.animals_likely
            );
        }
    }

    #[test]
    fn the_crew_curve_refuses_on_the_shared_tokens() {
        let mut world = world_hunting(BOAR, BOAR_BODY);
        let cases: Vec<(&str, CrewPerturbation)> = vec![
            (
                query_error::UNKNOWN_HERD,
                Box::new(|ask: &mut HuntCrewTakeQuery| ask.herd_id = "no_such_herd".into()),
            ),
            (
                query_error::UNKNOWN_BAND,
                Box::new(|ask: &mut HuntCrewTakeQuery| ask.band_id = BAND + 1),
            ),
            (
                query_error::UNKNOWN_KIT,
                Box::new(|ask: &mut HuntCrewTakeQuery| ask.kit_id = "no_such_kit".into()),
            ),
            (
                query_error::KIT_WRONG_JOB,
                Box::new(|ask: &mut HuntCrewTakeQuery| ask.kit_id = FORAGE_ONLY_KIT.into()),
            ),
            (
                query_error::INVALID_FLOOR,
                Box::new(|ask: &mut HuntCrewTakeQuery| ask.floor = 1.5),
            ),
            // **The loop bound, which was the one unvalidated field on this ask.** `u32::MAX` is the
            // shape a client bug actually takes, and the curve would have tried to answer it.
            (
                query_error::INVALID_CREW,
                Box::new(|ask: &mut HuntCrewTakeQuery| ask.max_workers = u32::MAX),
            ),
        ];
        for (token, perturb) in cases {
            let mut ask = crew_ask(4, A_FLOOR);
            perturb(&mut ask);
            assert_eq!(
                error_token(&answer_hunt_crew_take(&mut world, &ask)),
                token,
                "the curve must refuse with its own token"
            );
        }
    }

    // --- the denial seed ---------------------------------------------------------------------

    /// **The seed's test is SUCCESS, not "not repelled"** — the reported Wild Aurochs defect
    /// (`docs/plan_denial_raid.md` §3.1), asserted on the predicate the search actually calls.
    ///
    /// The two readings agree on three of the four verdicts and differ on the one that matters. A
    /// [`crate::DenialOutcome::Horizon`] result is a raid the projection ran to its whole length
    /// with the herd still standing, so it demonstrates nothing the sim will vouch for; seeding
    /// there quoted a party of 5 under its own verdict line *"still standing when the forecast runs
    /// out"* — a number offered as the answer while being one short of one.
    ///
    /// This used to be asserted by handing `seeded_denial_party` an array of rows with a `horizon`
    /// row sitting below a success row. There is no array now — the search walks parties and stops
    /// at the first success — so the claim is made where it lives: on the verdict itself.
    #[test]
    fn only_a_raid_that_finished_the_herd_counts_as_a_success() {
        use crate::DenialOutcome;

        assert!(DenialOutcome::PastRecovery.succeeded());
        assert!(DenialOutcome::HerdLost.succeeded());
        assert!(
            !DenialOutcome::Horizon.succeeded(),
            "a raid still running when the projection ended proves nothing — seeding there is the \
             defect this predicate exists to prevent"
        );
        assert!(!DenialOutcome::Repelled.succeeded());
    }

    /// **The seed is the FIRST party that works, and every party below it does not** — the whole
    /// contract of a contiguous upward search, asserted without pinning a number a retune would
    /// have to chase.
    ///
    /// It is derived rather than hardcoded on purpose: the test computes the seed, then re-runs the
    /// projection at every party below it and at the seed itself. That is a statement about the
    /// **search**, so it holds whatever the fixture herd's requirement happens to be — and it is
    /// exactly what a sampled axis could not promise, because the smallest *sampled* success is not
    /// the smallest success.
    #[test]
    fn the_seed_is_the_smallest_party_that_actually_drives_the_herd_down() {
        /// Well past the fixture boar's requirement, so the search has room to find one.
        const BAND_CAN_FIELD: u32 = 40;

        let world = world_with_band();
        let herd = test_herd();
        let equipment = world.resource::<EquipmentConfigHandle>().get();
        let fauna = world.resource::<FaunaConfigHandle>().get();
        let expedition = world.resource::<ExpeditionConfigHandle>().get();
        let combat = world.resource::<CombatConfigHandle>().get();
        let kit = equipment
            .resolve_kit_for_job(Some(DEFAULT_HUNT_KIT), KitJob::Hunt)
            .expect("the shipped default hunt kit resolves");
        let fresh = BandEquipment::start_stocked(&EquipmentConfig::builtin());
        let party = query_hunting_party(
            &world,
            &equipment,
            &fully_armed(&equipment, &kit, &fresh),
            &fresh,
            herd.body_mass,
            false,
        );
        let per_worker_haul = query_per_worker_haul(
            &equipment,
            &fully_armed(&equipment, &kit, &fresh),
            &fresh,
            &crate::expedition_config::ExpeditionConfig::builtin().carry,
        );
        let range_sigmas = combat.forecast_range_sigmas;

        let succeeds = |party_workers: u32| {
            crate::systems::denial_forecast(
                party_workers,
                &herd,
                &fauna,
                per_worker_haul,
                &expedition,
                &expedition.carry,
                &party,
                range_sigmas,
            )
            .outcome
            .succeeded()
        };

        let seed = seeded_denial_party_for(
            &herd,
            &fauna,
            &expedition,
            &expedition.carry,
            &party,
            per_worker_haul,
            range_sigmas,
            BAND_CAN_FIELD,
        );

        assert_ne!(
            seed, NO_VIABLE_DENIAL_PARTY,
            "the fixture must be deniable by a party of {BAND_CAN_FIELD} or this test asserts \
             nothing about the search"
        );
        assert!(
            succeeds(seed),
            "the seeded party {seed} must itself drive the herd past recovery"
        );
        for smaller in 1..seed {
            assert!(
                !succeeds(smaller),
                "a party of {smaller} is below the seed {seed} and must NOT succeed — the seed is \
                 the smallest party that works, not merely one that does"
            );
        }
    }

    /// **The sentinel is reached by searching and finding nothing, not by refusing to search.**
    ///
    /// A band that can field one hunter against a herd nothing that small can dent must read
    /// [`NO_VIABLE_DENIAL_PARTY`], and so must a band that can field nobody at all. Paired with the
    /// test above, which is what stops "answer 0 always" from passing.
    #[test]
    fn a_party_the_band_cannot_raise_seeds_the_sentinel() {
        let world = world_with_band();
        let herd = test_herd();
        let equipment = world.resource::<EquipmentConfigHandle>().get();
        let fauna = world.resource::<FaunaConfigHandle>().get();
        let expedition = world.resource::<ExpeditionConfigHandle>().get();
        let combat = world.resource::<CombatConfigHandle>().get();
        let kit = equipment
            .resolve_kit_for_job(Some(DEFAULT_HUNT_KIT), KitJob::Hunt)
            .expect("the shipped default hunt kit resolves");
        let fresh = BandEquipment::start_stocked(&EquipmentConfig::builtin());
        let party = query_hunting_party(
            &world,
            &equipment,
            &fully_armed(&equipment, &kit, &fresh),
            &fresh,
            herd.body_mass,
            false,
        );
        let per_worker_haul = query_per_worker_haul(
            &equipment,
            &fully_armed(&equipment, &kit, &fresh),
            &fresh,
            &crate::expedition_config::ExpeditionConfig::builtin().carry,
        );

        let seed_at = |max_party_workers: u32| {
            seeded_denial_party_for(
                &herd,
                &fauna,
                &expedition,
                &expedition.carry,
                &party,
                per_worker_haul,
                combat.forecast_range_sigmas,
                max_party_workers,
            )
        };

        assert_eq!(
            seed_at(0),
            NO_VIABLE_DENIAL_PARTY,
            "a band that can field nobody has no party to open on"
        );
        assert_eq!(
            seed_at(1),
            NO_VIABLE_DENIAL_PARTY,
            "…and one hunter cannot deny a full boar range, so the sentinel is the honest answer \
             rather than a party the player could send and watch fail"
        );
    }

    // --- the contiguous useful cap -------------------------------------------------------------

    /// **THE SEEDED ROW'S BAND IS MADE OF OUTCOMES THE TAKE CAN PRODUCE** —
    /// `fauna::forecast_take_range`, the band the assign-time row publishes, over the whole roster,
    /// three wound levels and every crew up to [`SWEEP_CREW`]. What holds of a whole-body band:
    ///
    /// - `low <= high`;
    /// - each edge **is** the take of some retreat outcome (`fauna::forecast_take_outcomes` at that
    ///   edge's fight draw) — never a head count between two of them;
    /// - the mean lies within the span of the outcomes' takes.
    ///
    /// **What does NOT hold is `low <= likely <= high`, and it must not be asserted.** An edge is a
    /// quantile and `likely` is a mean, so where one outcome carries more than `Φ(sigmas)` of the
    /// mass both edges sit on it and the mean, which still weighs in the rarer outcomes, sits outside
    /// the band. On a fresh Wild Aurochs herd a crew of eighteen engages `3.06`; all three whole
    /// bodies break off together with probability `0.2³ = 0.008`, and every other outcome — `0.992`
    /// of the mass, above `Φ(2) ≈ 0.977` — brings down exactly one aurochs. The band is `7.2`–`7.2`
    /// food and the mean `7.1424`: both edges correct quantiles, the mean correctly below them.
    ///
    /// The wound levels are there because the row reads next turn's take in whole bodies off the
    /// herd's own wound ledger, so a herd already carrying part of a body is a different
    /// distribution from a fresh one.
    #[test]
    fn the_seeded_band_edges_are_outcomes_and_its_mean_lies_within_them() {
        /// Slack for two independently-summed float readings of one take.
        const ORDER_EPSILON: f32 = 1e-4;
        /// Damage already banked on the quarry, in bodies: an un-hunted herd, one half-way through
        /// a body, and one a blow away from finishing it.
        const WOUNDS_IN_BODIES: [f32; 3] = [0.0, 0.5, 0.9];

        let roster: Vec<(String, f32)> = FaunaConfig::builtin()
            .species
            .values()
            .map(|def| (def.display_name.clone(), def.body_mass))
            .collect();
        let mut violations = Vec::new();
        let mut rows_checked = 0usize;
        let mut rows_with_a_spread = 0usize;
        for (species, body_mass) in &roster {
            let world = world_hunting(species, *body_mass);
            let fauna = world.resource::<FaunaConfigHandle>().get();
            let sigmas = world
                .resource::<CombatConfigHandle>()
                .get()
                .forecast_range_sigmas;
            let profile = fauna.quarry_fight_for(species).profile;
            for wounds in WOUNDS_IN_BODIES {
                let mut herd = herd_of_biomass(species, *body_mass, FAT_HERD);
                herd.wounds.bank_units(wounds, &profile);
                for crew in 1..=SWEEP_CREW {
                    let party = fixture_party(&world, *body_mass, crew);
                    let forecast = crate::fauna::hunt_forecast(
                        &herd,
                        &fauna,
                        RESIDENT_CARRY_PER_WORKER,
                        &party,
                        NEUTRAL_OUTPUT,
                    );
                    let Some(axis) = forecast.ratio_axis() else {
                        continue;
                    };
                    rows_checked += 1;
                    let range = crate::fauna::forecast_take_range(
                        &forecast,
                        crew as f32,
                        STRIP_IT_BARE,
                        sigmas,
                    );
                    let (low, likely, high) = (
                        range.low.component(axis),
                        range.likely.component(axis),
                        range.high.component(axis),
                    );
                    let takes_at = |draw_sigmas: f32| -> Vec<f32> {
                        crate::fauna::forecast_take_outcomes(
                            &forecast,
                            crew as f32,
                            STRIP_IT_BARE,
                            HuntDraw::Quantile {
                                sigmas: draw_sigmas,
                            },
                        )
                        .iter()
                        .map(|outcome| outcome.actual.component(axis))
                        .collect()
                    };
                    let slack = ORDER_EPSILON * likely.max(1.0);
                    let is_an_outcome =
                        |edge: f32, takes: &[f32]| takes.iter().any(|t| (t - edge).abs() <= slack);
                    let row = format!(
                        "{species} wounds {wounds} crew {crew}: low {low} likely {likely} high {high}"
                    );
                    if low > high + slack {
                        violations.push(format!("{row} — low above high"));
                    }
                    if !is_an_outcome(low, &takes_at(-sigmas)) {
                        violations.push(format!("{row} — low is no outcome's take"));
                    }
                    if !is_an_outcome(high, &takes_at(sigmas)) {
                        violations.push(format!("{row} — high is no outcome's take"));
                    }
                    let expected = takes_at(crate::combat::EXPECTED_STRIKES);
                    let least = expected.iter().copied().fold(f32::INFINITY, f32::min);
                    let most = expected.iter().copied().fold(f32::NEG_INFINITY, f32::max);
                    if likely < least - slack || likely > most + slack {
                        violations.push(format!(
                            "{row} — mean outside the outcomes' span [{least}, {most}]"
                        ));
                    }
                    if high > low + slack {
                        rows_with_a_spread += 1;
                    }
                }
            }
        }
        assert!(
            rows_checked >= roster.len(),
            "liveness: every species must publish a range"
        );
        assert!(
            rows_with_a_spread > 0,
            "liveness: some row must carry a real band, or every assertion above is about points"
        );
        assert!(
            violations.is_empty(),
            "the seeded band must be made of outcomes:\n{}",
            violations.join("\n")
        );
    }

    // -----------------------------------------------------------------------------------------
    // Another hunter never lowers the take: each crew retreats at its own dispersion.
    // -----------------------------------------------------------------------------------------

    /// Wild Fowl: `engage_rate 10`, `wariness 0.65`, `defense 0` - the quarry on which a trap line
    /// (`dispersion 0`) keeps every animal it reaches and a bare hand keeps 35% of its own.
    const FOWL: &str = "Wild Fowl";
    const FOWL_BODY: f32 = 0.13;
    /// The widest crew the partly-armed sweep fields: past the one trap, every extra hand is bare.
    const PARTLY_ARMED_SWEEP: u32 = 8;
    /// A room-bound herd: a full herd held to a floor at 96.7% of its capacity leaves ~250 animals of
    /// room, so from the fourth hunter on the escapement room - not the reach - binds, and the
    /// quietest-first fill of that room is what is under test.
    const FOWL_ROOM_BOUND_BIOMASS: f32 = 940.0;
    const FOWL_ROOM_BOUND_CAPACITY: f32 = 940.0;
    const FOWL_ROOM_BOUND_FLOOR: f32 = 0.967;
    /// The floor the unbound fixtures hunt at.
    const FOWL_DEFAULT_FLOOR: f32 = 0.5;
    /// A fat fowl herd whose room never binds at the sweep's crews.
    const FOWL_FAT_BIOMASS: f32 = 90_000.0;
    const FOWL_FAT_CAPACITY: f32 = 100_000.0;
    const TRAPPING_KIT: &str = "trapping";
    /// Trap units the control band holds - enough to arm every hand of the sweep.
    const CONTROL_TRAP_UNITS: u32 = 64;

    fn fowl_herd(biomass: f32, capacity: f32) -> Herd {
        Herd::new(
            HERD.to_string(),
            FOWL.to_string(),
            SizeClass::Small,
            vec![UVec2::new(1, 1)],
            biomass,
            capacity,
            0.0,
            0.4,
            FOWL_BODY,
            shipped::root_standing(shipped::animal()),
        )
    }

    /// The band's ledger holding `traps` units of traps and one sled.
    fn trapping_ledger(traps: u32) -> BandEquipment {
        let mut wear = BandEquipment::default();
        wear.stock("traps", traps, "plain", None);
        wear.stock("sled", 1, "plain", None);
        wear
    }

    /// `(curve likely, real mean take, its standard error)` per crew `1..=PARTLY_ARMED_SWEEP`, for a
    /// band holding `traps` trap units against a fowl herd at `biomass` / `capacity`.
    fn fowl_trapping_rows(
        traps: u32,
        biomass: f32,
        capacity: f32,
        floor: f32,
    ) -> Vec<(f32, f32, f32)> {
        let wear = trapping_ledger(traps);
        let mut world = test_world();
        let band = spawn_band(&mut world, FACTION, BAND);
        world.entity_mut(band).insert(wear.clone());
        world.insert_resource(HerdRegistry {
            herds: vec![fowl_herd(biomass, capacity)],
        });
        let mut ask = crew_ask(PARTLY_ARMED_SWEEP, floor);
        ask.kit_id = TRAPPING_KIT.into();
        let curve = crew_curve(&mut world, &ask);
        let equipment = world.resource::<EquipmentConfigHandle>().get();
        let fauna = world.resource::<FaunaConfigHandle>().get();
        let combat = world.resource::<CombatConfigHandle>().get();
        let intrinsic = world.resource::<CreaturesConfigHandle>().get().person();
        let kit = equipment
            .resolve_kit_for_job(Some(TRAPPING_KIT), KitJob::Hunt)
            .expect("the trapping kit resolves");
        (1..=PARTLY_ARMED_SWEEP)
            .map(|workers| {
                let coverage = equipment.coverage(&kit, workers as f32, &wear);
                let party = crate::fauna::PartyResolution {
                    equipment: &equipment,
                    coverage: &coverage,
                    wear: &wear,
                    intrinsic,
                    tuning: combat.tuning(),
                    hunt_injury_damage_per_animal: combat.hunt_injury_damage_per_animal,
                    drives_known: false,
                }
                .party_against(crate::equipment_config::Quarry::Mass(FOWL_BODY));
                let mut herd = fowl_herd(biomass, capacity);
                let mut turns = Vec::with_capacity(SAMPLED_TURNS as usize);
                for tick in 0..u64::from(SAMPLED_TURNS) {
                    crate::fauna::regrow_biomass(&mut herd, &fauna);
                    let seed = crate::fauna::retreat_seed(
                        crate::HARNESS_MAP_SEED,
                        tick,
                        &herd.id,
                        workers,
                    );
                    let killed = crate::systems::hunt_take(
                        &mut herd,
                        workers as f32,
                        floor,
                        RESIDENT_CARRY_PER_WORKER,
                        &party,
                        &fauna,
                        f32::INFINITY,
                        HuntDraw::Seeded(seed),
                    )
                    .take
                    .killed as f32;
                    turns.push(killed);
                    herd.biomass = biomass;
                }
                let mean = turns.iter().sum::<f32>() / turns.len() as f32;
                let variance = turns.iter().map(|k| (k - mean).powi(2)).sum::<f32>()
                    / (turns.len() - 1) as f32;
                (
                    curve[workers as usize - 1].animals_likely,
                    mean,
                    (variance / turns.len() as f32).sqrt(),
                )
            })
            .collect()
    }

    /// **ADDING A HUNTER - ARMED OR BARE - NEVER LOWERS THE TAKE**, on the curve AND on the real
    /// seeded take, and the curve still reproduces that take.
    ///
    /// The playtest: a Wild Fowl herd, one Trapping kit held, read `10` a turn for one hunter and
    /// `6.95` for two. The retreat used one party-wide dispersion (the MAX across the crews), so the
    /// second, bare hunter made the trapper loud too. Each crew now retreats at its own dispersion.
    /// Three fixtures: one trap among bare hands (the report), a control armed throughout, and a
    /// room-bound herd where the escapement room - not the reach - decides, which is what the
    /// quietest-first fill of the room protects.
    #[test]
    fn another_hunter_never_lowers_the_take() {
        for (name, traps, biomass, capacity, floor) in [
            (
                "one trap",
                1,
                FOWL_FAT_BIOMASS,
                FOWL_FAT_CAPACITY,
                FOWL_DEFAULT_FLOOR,
            ),
            (
                "fully armed",
                CONTROL_TRAP_UNITS,
                FOWL_FAT_BIOMASS,
                FOWL_FAT_CAPACITY,
                FOWL_DEFAULT_FLOOR,
            ),
            (
                "one trap, room-bound",
                1,
                FOWL_ROOM_BOUND_BIOMASS,
                FOWL_ROOM_BOUND_CAPACITY,
                FOWL_ROOM_BOUND_FLOOR,
            ),
        ] {
            let rows = fowl_trapping_rows(traps, biomass, capacity, floor);
            for (index, window) in rows.windows(2).enumerate() {
                let (before, after) = (window[0], window[1]);
                assert!(
                    after.0 + f32::EPSILON >= before.0,
                    "{name}: the curve fell from crew {} ({}) to crew {} ({})",
                    index + 1,
                    before.0,
                    index + 2,
                    after.0
                );
                let slack = SAMPLED_STANDARD_ERRORS * (before.2 + after.2);
                assert!(
                    after.1 + slack >= before.1,
                    "{name}: the real take fell from crew {} ({}) to crew {} ({})",
                    index + 1,
                    before.1,
                    index + 2,
                    after.1
                );
            }
            for (index, (curve, real, error)) in rows.iter().enumerate() {
                assert!(
                    (curve - real).abs() <= SAMPLED_STANDARD_ERRORS * error + 0.05,
                    "{name}: crew {} - the curve reads {curve} and the real take pays {real} \
                     (+/- {error})",
                    index + 1
                );
            }
            // Liveness: the fixture must actually take something, or `0 >= 0` would pass.
            assert!(rows[0].0 > 0.0, "{name}: a crew of one takes nothing");
        }
    }

    /// The sheet's own report, pinned: a second, bare hunter beside the one trapper takes at least
    /// what the trapper took alone.
    #[test]
    fn a_bare_hunter_beside_a_trapper_adds_to_the_take() {
        let rows = fowl_trapping_rows(1, FOWL_FAT_BIOMASS, FOWL_FAT_CAPACITY, FOWL_DEFAULT_FLOOR);
        assert!(
            rows[1].0 > rows[0].0,
            "crew 2 ({}) must take more than the trapper alone ({})",
            rows[1].0,
            rows[0].0
        );
    }
}
