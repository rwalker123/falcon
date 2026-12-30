//! **Soldiers sent at a source** (`docs/plan_warn_off.md` §3; `.claude/rules/core_sim/warn-off.md`
//! -> "Soldiers at a source").
//!
//! A unit marching on a source ([`crate::army::MarchTarget::Source`]) halts ON it, scatters the
//! crew of the people it was sent against ([`scatter`]) and then holds it
//! ([`crate::army::MarchPhase::HoldingSource`]). While it holds, that people cannot put anyone back
//! ([`held_against`]); the unit may raze or take what stands there ([`raze_source`],
//! [`take_source`]).
//!
//! The order gate ([`scatter_reason`]), the held-source question and the arrival body live here;
//! the order verbs are `army::source`; the walking is `war.rs`.

use std::collections::BTreeSet;

use bevy::prelude::*;

use crate::army::{OrderOfBattle, UnitId};
use crate::components::{BandId, LaborAllocation, PopulationCohort, ResidentBand, Tile};
use crate::fauna::HerdRegistry;
use crate::forage::ForageRegistry;
use crate::hostility::{open_hostility, Hostilities, HostilityCause};
use crate::orders::FactionId;
use crate::resources::{CommandEventEntry, CommandEventKind, CommandEventLog, SimulationTick};
use crate::warn_off::{HerdNames, RefusedDemands, SourceRef, StayContracts};

/// Why soldiers may be sent at a people's source.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ScatterReason {
    /// The people refused (or ignored) the sender's demand on that source. A broken promise to leave
    /// is recorded as one.
    RefusedDemand,
    /// The two peoples are hostile.
    Hostile,
    /// The people is there under a pay-to-stay contract with the sender, in either state.
    Contract,
    /// The sender has no tribe and works the same place: a people that cannot talk about it may
    /// fight for it. Asked last, so a refusal, a hostility or a contract keeps precedence.
    SameGround,
}

/// **Does a reason stand for the sender to scatter `people`'s crew on `source`?** The one gate both
/// verbs ask when the order is given and the arrival asks again.
pub fn scatter_reason(
    world: &mut World,
    sender: FactionId,
    people: FactionId,
    source: &SourceRef,
) -> Option<ScatterReason> {
    if world
        .get_resource::<RefusedDemands>()
        .is_some_and(|demands| demands.contains(sender, people, source))
    {
        return Some(ScatterReason::RefusedDemand);
    }
    if world
        .get_resource::<Hostilities>()
        .is_some_and(|hostilities| hostilities.is_hostile(sender, people))
    {
        return Some(ScatterReason::Hostile);
    }
    if world
        .get_resource::<StayContracts>()
        .is_some_and(|contracts| contracts.covers(sender, people, source))
    {
        return Some(ScatterReason::Contract);
    }
    if !crate::tribe::has_tribe(world, sender)
        && crate::warn_off::works_source(world, sender, source)
    {
        return Some(ScatterReason::SameGround);
    }
    None
}

/// What a people with no tribe reads when it sends soldiers at a place it does not work itself.
pub const NOT_WORKED_BY_YOU: &str = "your people don't work there";

/// The refusal a march on a source with no reason reads.
pub const NO_REASON: &str = "you have no reason to send soldiers there; ask them to leave first";

/// **Where a source stands now**: the tile, or the tile a herd stands on (`None` for a herd that is
/// gone).
pub fn source_tile(world: &World, source: &SourceRef) -> Option<UVec2> {
    match source {
        SourceRef::Tile { x, y } => Some(UVec2::new(*x, *y)),
        SourceRef::Herd { id } => world
            .get_resource::<HerdRegistry>()?
            .herds
            .iter()
            .find(|herd| herd.id == *id)
            .map(|herd| herd.position()),
    }
}

/// Whether any resident band of `people` has its camp on `tile`.
pub fn camp_of_people_at(world: &mut World, people: FactionId, tile: UVec2) -> bool {
    let mut bands = world.query_filtered::<&PopulationCohort, With<ResidentBand>>();
    let tiles: Vec<(FactionId, Entity)> = bands
        .iter(world)
        .map(|cohort| (cohort.faction, cohort.current_tile))
        .collect();
    tiles.into_iter().any(|(faction, at)| {
        faction == people && world.get::<Tile>(at).is_some_and(|t| t.position == tile)
    })
}

// ------------------------------------------------------------------------------------------------
// What is held
// ------------------------------------------------------------------------------------------------

/// One source a unit holds against a people.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HeldSource {
    /// The people whose unit stands on the source.
    pub holder: FactionId,
    /// The people held off it.
    pub against: FactionId,
    pub source: SourceRef,
    pub unit: UnitId,
    pub since_turn: u64,
    /// What the scattered crew was doing, when the unit remembers it (it picks the row a take opens).
    pub crew: Option<crate::army::ScatteredCrew>,
}

/// **Every source a unit stands on** ([`crate::army::MarchPhase::HoldingSource`]), in unit order.
pub fn held_sources(oob: &OrderOfBattle) -> Vec<HeldSource> {
    oob.units
        .values()
        .filter_map(|unit| {
            let march = unit.march.as_ref()?;
            let crate::army::MarchPhase::HoldingSource { since_turn } = march.phase else {
                return None;
            };
            let (against, source) = march.target.source()?;
            Some(HeldSource {
                holder: unit.faction,
                against,
                source: source.clone(),
                unit: unit.id,
                since_turn,
                crew: march.crew.clone(),
            })
        })
        .collect()
}

/// **Who holds `source` against `faction`**, off an order of battle: the holder's people.
pub fn held_against_in(
    oob: &OrderOfBattle,
    faction: FactionId,
    source: &SourceRef,
) -> Option<FactionId> {
    held_sources(oob)
        .into_iter()
        .find(|held| held.against == faction && held.source == *source)
        .map(|held| held.holder)
}

/// **Is `source` held against `faction`?** True while a unit that is `HoldingSource` of a target
/// naming that people stands on it; the holder's people. That people cannot put anyone back.
pub fn held_against(world: &World, faction: FactionId, source: &SourceRef) -> Option<FactionId> {
    held_against_in(world.get_resource::<OrderOfBattle>()?, faction, source)
}

/// **The refusal a player's order reads when soldiers hold the source it would work**, naming the
/// soldiers' people and the place. `None` when nobody holds it.
pub fn held_refusal(world: &World, faction: FactionId, source: &SourceRef) -> Option<String> {
    let names = HerdNames::of(world);
    held_against(world, faction, source).map(|holder| {
        format!(
            "soldiers of Faction {} hold {}; you cannot work it until they leave.",
            holder.0,
            source.describe(&names)
        )
    })
}

// ------------------------------------------------------------------------------------------------
// The scatter
// ------------------------------------------------------------------------------------------------

/// The token a source rides a feed line's detail as.
pub fn source_token(source: &SourceRef) -> String {
    match source {
        SourceRef::Tile { x, y } => format!("tile:{x},{y}"),
        SourceRef::Herd { id } => format!("herd:{id}"),
    }
}

/// **Is anyone of `people` there?** A staffed row, a party or a declared build on the source, in any
/// resident band of the people.
pub fn crew_present(world: &mut World, people: FactionId, source: &SourceRef) -> bool {
    let mut bands =
        world.query_filtered::<(&PopulationCohort, &LaborAllocation), With<ResidentBand>>();
    bands
        .iter(world)
        .filter(|(cohort, _)| cohort.faction == people)
        .any(|(_, allocation)| {
            allocation.assignments.iter().any(|row| {
                SourceRef::of_target(&row.target).as_ref() == Some(source)
                    && (row.workers > 0 || row.party.is_some())
            }) || allocation
                .builds
                .iter()
                .any(|entry| SourceRef::of_build(&entry.source).as_ref() == Some(source))
        })
}

/// **The row of `people` on `source` with the most hands**, as the assign order that reopens it
/// (ties to the lowest band, then row order).
fn main_crew(
    world: &mut World,
    people: FactionId,
    source: &SourceRef,
) -> Option<crate::army::ScatteredCrew> {
    use crate::components::LaborTarget;
    let mut bands = world
        .query_filtered::<(&BandId, &PopulationCohort, &LaborAllocation), With<ResidentBand>>();
    let mut best: Option<(u32, std::cmp::Reverse<u64>, crate::army::ScatteredCrew)> = None;
    for (id, cohort, allocation) in bands.iter(world) {
        if cohort.faction != people {
            continue;
        }
        for row in allocation
            .assignments
            .iter()
            .filter(|row| SourceRef::of_target(&row.target).as_ref() == Some(source))
        {
            let crew = match &row.target {
                LaborTarget::Forage { species, .. } => crate::army::ScatteredCrew {
                    role: "forage".to_string(),
                    species: species.clone(),
                },
                LaborTarget::Hunt { .. } => crate::army::ScatteredCrew {
                    role: "hunt".to_string(),
                    species: None,
                },
                LaborTarget::Extract { material, .. } => crate::army::ScatteredCrew {
                    role: "extract".to_string(),
                    species: Some(material.clone()),
                },
                LaborTarget::Tile { branch, .. } => crate::army::ScatteredCrew {
                    role: "tile".to_string(),
                    species: Some(branch.to_string()),
                },
                _ => continue,
            };
            let key = (row.workers, std::cmp::Reverse(id.0));
            if best
                .as_ref()
                .is_none_or(|(hands, band, _)| key > (*hands, *band))
            {
                best = Some((key.0, key.1, crew));
            }
        }
    }
    best.map(|(_, _, crew)| crew)
}

/// The unit's resolved name, for a feed line.
pub fn unit_label(world: &World, unit: UnitId) -> String {
    let army_cfg = world
        .get_resource::<crate::army_config::ArmyConfigHandle>()
        .map(|handle| handle.get())
        .unwrap_or_default();
    // The band names the snapshot publishes a unit by: a war party reads `<band name> war party`.
    // A band that is gone reads by its number (`ArmyNames::band_name`'s fallback).
    let bands = world
        .iter_entities()
        .filter_map(|entity| {
            let band = world.get::<BandId>(entity.id())?;
            let name = world.get::<crate::components::BandName>(entity.id())?;
            Some((*band, name.0.clone()))
        })
        .collect();
    let names = crate::army::ArmyNames::new(
        &army_cfg,
        world.get_resource::<crate::faction_names::FactionNames>(),
        bands,
    );
    world.resource::<OrderOfBattle>().unit_name(unit, &names)
}

fn push_source_line(
    world: &mut World,
    kind: CommandEventKind,
    told: FactionId,
    label: String,
    detail: String,
) {
    let tick = world.resource::<SimulationTick>().0;
    world
        .resource_mut::<CommandEventLog>()
        .push(CommandEventEntry::new(
            tick,
            kind,
            told,
            label,
            Some(detail),
        ));
}

/// **The scatter** (`docs/plan_warn_off.md` §3): the unit has reached the source with its reason
/// standing. Every row of the people on it ends (hands kept, nobody hurt, no battle), the load lying
/// at the source is lost, declared builds and tribe works on it are dropped and the bands are
/// restaffed. A crew under a pay-to-stay contract was promised to be left alone: the sender's word
/// drops as for a broken treaty, before the hostility ends the contract. Then the attack is opened
/// ([`HostilityCause::Scatter`], once, with the unit's war leader).
///
/// **No promise is recorded, ownership stays and no `complied_demand` is charged.** Nobody there is
/// no attack: no hostility, no goodwill. Returns whether a crew was scattered.
pub fn scatter(
    world: &mut World,
    unit: UnitId,
    sender: FactionId,
    people: FactionId,
    source: &SourceRef,
) -> bool {
    let tick = world.resource::<SimulationTick>().0;
    let present = crew_present(world, people, source);
    let names = HerdNames::of(world);
    let name = unit_label(world, unit);
    let token = source_token(source);
    let detail = |status: &str| {
        format!(
            "status={status} unit={} source={token} faction={} against={}",
            unit.0, sender.0, people.0
        )
    };
    if !present {
        // Rows held at zero hands are not a crew, but they keep nothing on the source either.
        let affected = crate::warn_dealings::end_rows_on_source(world, people, source, true);
        for band in affected {
            crate::yield_seed::restaff_and_reseed(world, band);
        }
        push_source_line(
            world,
            CommandEventKind::SourceScattered,
            sender,
            format!(
                "{name} holds {}: nobody of theirs was there",
                source.describe(&names)
            ),
            detail("empty"),
        );
        return false;
    }
    if world
        .get_resource::<StayContracts>()
        .is_some_and(|contracts| contracts.covers(sender, people, source))
    {
        crate::warn_dealings::break_word(world, sender, people, tick);
    }
    // What the biggest crew was doing, so a `take` reopens that row and not another on the tile.
    if let Some(crew) = main_crew(world, people, source) {
        if let Some(march) = world
            .resource_mut::<OrderOfBattle>()
            .units
            .get_mut(&unit)
            .and_then(|u| u.march.as_mut())
        {
            march.crew = Some(crew);
        }
    }
    let affected = crate::warn_dealings::end_rows_on_source(world, people, source, true);
    let oob = world.resource::<OrderOfBattle>().clone();
    let leader = crate::hostility::leader_of_unit(world, &oob, unit);
    open_hostility(world, sender, people, leader, HostilityCause::Scatter);
    let bands = affected.len();
    for band in affected {
        crate::yield_seed::restaff_and_reseed(world, band);
    }
    push_source_line(
        world,
        CommandEventKind::SourceScattered,
        sender,
        format!(
            "{name} scattered the crew of Faction {} on {}",
            people.0,
            source.describe(&names)
        ),
        format!("{} bands={bands}", detail("scattered")),
    );
    push_source_line(
        world,
        CommandEventKind::SourceScattered,
        people,
        format!(
            "Soldiers of Faction {} scattered your crew on {}",
            sender.0,
            source.describe(&names)
        ),
        format!("{} bands={bands}", detail("scattered")),
    );
    true
}

/// **Tell both peoples a holding unit left the source.** `reason` is one of `food` (the food no
/// longer covers the walk home), `gone` (the source is gone), `peace` (the two peoples made peace),
/// `recalled` (`unit_recall` or `recall_expedition`) or `ordered` (the unit was sent elsewhere).
pub fn tell_hold_ended(
    world: &mut World,
    unit: UnitId,
    sender: FactionId,
    people: FactionId,
    source: &SourceRef,
    reason: &str,
) {
    let name = unit_label(world, unit);
    let names = HerdNames::of(world);
    let token = source_token(source);
    let detail = format!(
        "status=left reason={reason} unit={} source={token} faction={} against={}",
        unit.0, sender.0, people.0
    );
    let label = match reason {
        REASON_FOOD => format!("{name} left {} for want of food", source.describe(&names)),
        _ => format!("{name} left {}", source.describe(&names)),
    };
    push_source_line(
        world,
        CommandEventKind::SourceHoldEnded,
        sender,
        label,
        detail.clone(),
    );
    push_source_line(
        world,
        CommandEventKind::SourceHoldEnded,
        people,
        format!(
            "Soldiers of Faction {} left {}",
            sender.0,
            source.describe(&names)
        ),
        detail,
    );
}

/// The reason word of a hold that ended because the food no longer covered the walk home.
pub const REASON_FOOD: &str = "food";
/// The reason word of a hold that ended because the source was gone.
pub const REASON_GONE: &str = "gone";
/// The reason word of a hold that ended because the unit was recalled.
pub const REASON_RECALLED: &str = "recalled";
/// The reason word of a hold that ended because the unit was sent somewhere else.
pub const REASON_ORDERED: &str = "ordered";

/// **A hold that ends by order is told**: when `unit` is holding a source, tell both peoples why it
/// ends, before its phase changes. A unit that is only marching, or holding nothing, tells nothing;
/// `keeping` names the target an order leaves it on (re-sending a unit at the source it holds is no
/// end).
pub fn tell_hold_ended_by_order(
    world: &mut World,
    unit: UnitId,
    reason: &str,
    keeping: Option<&crate::army::MarchTarget>,
) {
    let held = world
        .resource::<OrderOfBattle>()
        .units
        .get(&unit)
        .and_then(|found| {
            let march = found.march.as_ref()?;
            let crate::army::MarchTarget::Source { faction, source } = &march.target else {
                return None;
            };
            (march.phase.is_holding_source() && keeping != Some(&march.target))
                .then(|| (found.faction, *faction, source.clone()))
        });
    if let Some((sender, people, source)) = held {
        tell_hold_ended(world, unit, sender, people, &source, reason);
    }
}

// ------------------------------------------------------------------------------------------------
// Raze and take
// ------------------------------------------------------------------------------------------------

/// What stands on a source that a raze or a take acts on.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Built {
    Patch(UVec2),
    Deposit(UVec2, String),
    TileImprovement(UVec2, crate::BranchId),
    Herd(String),
}

/// **What is built on `source` that the scattered people owns or that stands unowned** - never a
/// third people's, and not the unit's own people's. A patch counts while its owner is the people, a
/// herd while it is owned by them, a tile improvement while it is theirs and a deposit working once
/// it has been raised and no other people works it (a working has no owner).
pub fn built_on(world: &mut World, people: FactionId, source: &SourceRef) -> Vec<Built> {
    let mut bands =
        world.query_filtered::<(&PopulationCohort, &LaborAllocation), With<ResidentBand>>();
    let shared = deposits_worked_by_others(
        bands
            .iter(world)
            .map(|(cohort, allocation)| (cohort.faction, allocation)),
        people,
    );
    built_on_registries(
        world.get_resource::<ForageRegistry>(),
        world.get_resource::<crate::extraction::DepositRegistry>(),
        world.get_resource::<crate::TileImprovementRegistry>(),
        world.get_resource::<HerdRegistry>(),
        &shared,
        people,
        source,
    )
}

/// **The deposits (tile, material) a people other than `people` has a staffed row or a party on.**
/// A working has no owner, so a raised one that someone else works is theirs to keep: it is neither
/// razed nor taken, and the wire does not offer it. One function for the verb and the capture.
pub fn deposits_worked_by_others<'a>(
    bands: impl IntoIterator<Item = (FactionId, &'a LaborAllocation)>,
    people: FactionId,
) -> std::collections::HashSet<(UVec2, String)> {
    bands
        .into_iter()
        .filter(|(faction, _)| *faction != people)
        .flat_map(|(_, allocation)| {
            allocation
                .assignments
                .iter()
                .filter_map(|row| match &row.target {
                    crate::components::LaborTarget::Extract { tile, material, .. }
                        if row.workers > 0 || row.party.is_some() =>
                    {
                        Some((*tile, material.clone()))
                    }
                    _ => None,
                })
        })
        .collect()
}

/// [`built_on`] over the registries themselves, so the snapshot capture (which holds them as
/// resources, not a `World`) asks the same question the verb does.
pub fn built_on_registries(
    patches: Option<&ForageRegistry>,
    deposits: Option<&crate::extraction::DepositRegistry>,
    improvements: Option<&crate::TileImprovementRegistry>,
    herds: Option<&HerdRegistry>,
    shared_deposits: &std::collections::HashSet<(UVec2, String)>,
    people: FactionId,
    source: &SourceRef,
) -> Vec<Built> {
    let mut found = Vec::new();
    match source {
        SourceRef::Tile { x, y } => {
            let tile = UVec2::new(*x, *y);
            if patches
                .and_then(|registry| registry.patches.get(&tile))
                .is_some_and(|patch| patch.owner == Some(people))
            {
                found.push(Built::Patch(tile));
            }
            if let Some(deposits) = deposits {
                for working in deposits
                    .sources
                    .values()
                    .filter(|working| working.tile == tile)
                {
                    if working.ladder_position() > crate::intensification::RUNG_UNSTARTED
                        && !shared_deposits.contains(&(tile, working.material.clone()))
                    {
                        found.push(Built::Deposit(tile, working.material.clone()));
                    }
                }
            }
            if let Some(registry) = improvements {
                for improvement in registry.iter().filter(|found| found.tile == tile) {
                    if improvement.faction == people {
                        found.push(Built::TileImprovement(tile, improvement.branch));
                    }
                }
            }
        }
        SourceRef::Herd { id } => {
            if herds.is_some_and(|herds| {
                herds
                    .herds
                    .iter()
                    .any(|herd| herd.id == *id && herd.owner == Some(people))
            }) {
                found.push(Built::Herd(id.clone()));
            }
        }
    }
    found
}

/// **Wreck one thing to wild ground**: the per-source body of a razed camp's improvements
/// (`army::victory::raze`) and of `unit_source raze`. A patch drops to unstarted and its owner
/// lapses with it; a herd is loose and unowned; a working goes back to unstarted; a tile
/// improvement is removed.
pub fn wreck(world: &mut World, built: &Built) {
    let ladder = world.resource::<crate::LadderConfigHandle>().get();
    match built {
        Built::Patch(tile) => crate::army::victory::wreck_patch(world, *tile, None),
        Built::Herd(id) => crate::army::victory::wreck_herd(world, id, None),
        Built::Deposit(tile, material) => {
            let config = world
                .resource::<crate::extraction_config::ExtractionConfigHandle>()
                .get();
            let branch = crate::extraction::deposit_branch(&config, material);
            if let (Some(branch), Some(working)) = (
                branch,
                world
                    .resource_mut::<crate::extraction::DepositRegistry>()
                    .source_mut(*tile, material),
            ) {
                working.set_ladder_position(
                    crate::intensification::RUNG_UNSTARTED,
                    &ladder,
                    branch,
                );
            }
        }
        Built::TileImprovement(tile, branch) => {
            world
                .resource_mut::<crate::TileImprovementRegistry>()
                .remove(*tile, *branch);
        }
    }
}

/// **Make one thing the unit's people's**, rung and build progress as they stand.
fn transfer(world: &mut World, built: &Built, to: FactionId) {
    match built {
        Built::Patch(tile) => {
            if let Some(patch) = world.resource_mut::<ForageRegistry>().patch_mut(*tile) {
                patch.owner = Some(to);
                patch.builder_band = None;
            }
        }
        Built::Herd(id) => {
            if let Some(herd) = world
                .resource_mut::<HerdRegistry>()
                .herds
                .iter_mut()
                .find(|herd| herd.id == *id)
            {
                herd.owner = Some(to);
                herd.builder_band = None;
            }
        }
        Built::TileImprovement(tile, branch) => {
            if let Some(improvement) = world
                .resource_mut::<crate::TileImprovementRegistry>()
                .get_mut(*tile, *branch)
            {
                improvement.faction = to;
                improvement.set_owner(None);
            }
        }
        // A working has no owner: it is the new crew's by working it.
        Built::Deposit(..) => {}
    }
}

/// The crew a `take` opens a never-renewing dig with when the verb refuses a dig with no count.
const NEVER_RENEWING_DIG_CREW: u32 = 1;

/// How a `take` went.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Taken {
    /// How many things changed hands.
    pub transferred: usize,
    /// The band that holds the row now (`None`: no band could take it).
    pub band: Option<BandId>,
    /// Whether a new row was opened (false when another band of the people already worked it).
    pub opened: bool,
    /// Why no row opened, when none did and no band holds one.
    pub refusal: Option<String>,
}

/// **The ordinary player rows a take may open**, best first: the row the scattered crew worked (when
/// it is remembered), else what is built there (a tile improvement, a patch now the taker's, a raised
/// deposit), then a wild patch, then any deposit. `take_source` opens the first the verb accepts.
fn row_orders_for(
    world: &World,
    to: FactionId,
    source: &SourceRef,
    crew: Option<&crate::army::ScatteredCrew>,
) -> Vec<crate::labor_commands::AssignLaborOrder> {
    row_orders_in(
        world.get_resource::<ForageRegistry>(),
        world.get_resource::<crate::extraction::DepositRegistry>(),
        world.get_resource::<crate::TileImprovementRegistry>(),
        &[to],
        source,
        crew,
    )
}

/// [`row_orders_for`] over the registries themselves, so the snapshot capture (which holds them as
/// resources, not a `World`) asks the same question the verb does. `owned_by` is the peoples whose
/// patch counts as the taker's: the taker after the take, and also the people it is taken from
/// before it (the take makes it the taker's).
pub fn row_orders_in(
    patches: Option<&ForageRegistry>,
    deposits: Option<&crate::extraction::DepositRegistry>,
    improvements: Option<&crate::TileImprovementRegistry>,
    owned_by: &[FactionId],
    source: &SourceRef,
    crew: Option<&crate::army::ScatteredCrew>,
) -> Vec<crate::labor_commands::AssignLaborOrder> {
    let blank = |role: &str| crate::labor_commands::AssignLaborOrder {
        role: role.to_string(),
        workers: 0,
        target_x: None,
        target_y: None,
        fauna_id: None,
        species: None,
        floor: None,
        kit_id: None,
        take_species: Vec::new(),
        move_with_herd: false,
        leave_kill: false,
    };
    let (x, y) = match source {
        SourceRef::Herd { id } => {
            return vec![crate::labor_commands::AssignLaborOrder {
                fauna_id: Some(id.clone()),
                ..blank("hunt")
            }];
        }
        SourceRef::Tile { x, y } => (*x, *y),
    };
    let tile = UVec2::new(x, y);
    let at = |role: &str, species: Option<String>| crate::labor_commands::AssignLaborOrder {
        target_x: Some(x),
        target_y: Some(y),
        species,
        ..blank(role)
    };
    let mut orders = Vec::new();
    if let Some(crew) = crew {
        orders.push(at(&crew.role, crew.species.clone()));
    }
    if let Some(improvement) =
        improvements.and_then(|registry| registry.iter().find(|found| found.tile == tile))
    {
        orders.push(at("tile", Some(improvement.branch.to_string())));
    }
    let patch = patches.and_then(|registry| registry.patches.get(&tile));
    if patch.is_some_and(|patch| patch.owner.is_some_and(|owner| owned_by.contains(&owner))) {
        orders.push(at("forage", None));
    }
    let workings: Vec<(String, bool)> = deposits
        .map(|deposits| {
            deposits
                .sources
                .values()
                .filter(|working| working.tile == tile)
                .map(|working| {
                    (
                        working.material.clone(),
                        working.ladder_position() > crate::intensification::RUNG_UNSTARTED,
                    )
                })
                .collect()
        })
        .unwrap_or_default();
    for (material, _) in workings.iter().filter(|(_, raised)| *raised) {
        orders.push(at("extract", Some(material.clone())));
    }
    if patch.is_some() {
        orders.push(at("forage", None));
    }
    for (material, _) in workings.iter().filter(|(_, raised)| !*raised) {
        orders.push(at("extract", Some(material.clone())));
    }
    orders
}

/// **What kind of work a row is**, as far as a take cares: the same source can carry a forage row, a
/// dig of one material, a tile improvement's crew of one branch, or a hunt.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum WorkKind {
    Forage,
    Hunt,
    Extract(String),
    Tile(String),
}

impl WorkKind {
    /// The kind a labor row is, `None` for a band-wide role.
    fn of_target(target: &crate::components::LaborTarget) -> Option<Self> {
        use crate::components::LaborTarget;
        match target {
            LaborTarget::Forage { .. } => Some(Self::Forage),
            LaborTarget::Hunt { .. } => Some(Self::Hunt),
            LaborTarget::Extract { material, .. } => Some(Self::Extract(material.clone())),
            LaborTarget::Tile { branch, .. } => Some(Self::Tile(branch.to_string())),
            _ => None,
        }
    }

    /// The kind an order opens: its role, with the material (a dig) or branch (a tile row) it names.
    fn of_order(order: &crate::labor_commands::AssignLaborOrder) -> Option<Self> {
        match order.role.as_str() {
            "forage" => Some(Self::Forage),
            "hunt" => Some(Self::Hunt),
            "extract" => order.species.clone().map(Self::Extract),
            "tile" => order.species.clone().map(Self::Tile),
            _ => None,
        }
    }
}

/// One row a band holds on a source, as a take reads it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HeldRow {
    pub source: SourceRef,
    pub kind: WorkKind,
    /// Whether the row has hands on it now.
    pub staffed: bool,
}

/// **Every source row of a band**, for [`works_what_a_take_opens`].
pub fn held_rows(allocation: &LaborAllocation) -> Vec<HeldRow> {
    allocation
        .assignments
        .iter()
        .filter_map(|row| {
            Some(HeldRow {
                source: SourceRef::of_target(&row.target)?,
                kind: WorkKind::of_target(&row.target)?,
                staffed: row.workers > 0,
            })
        })
        .collect()
}

/// **The work a take would open on `source`**: the first order [`row_orders_in`] names.
pub fn wanted_work(orders: &[crate::labor_commands::AssignLaborOrder]) -> Option<WorkKind> {
    orders.first().and_then(WorkKind::of_order)
}

/// **Does this band already work what a take would open?** The one answer the verb and the wire's
/// `takeBand` both ask. Only a staffed row doing the same work counts: the same kind (and the same
/// material for a dig, the same branch for a tile row). An empty row, or a row of another kind on
/// the tile, does not. A hunt row on the herd counts staffed or not: a hunt by need stands with no
/// hands and musters by itself.
pub fn works_what_a_take_opens(
    rows: &[HeldRow],
    source: &SourceRef,
    wanted: Option<&WorkKind>,
) -> bool {
    rows.iter().any(|row| {
        row.source == *source
            && match (&row.kind, wanted) {
                (WorkKind::Hunt, _) => true,
                (kind, Some(wanted)) => kind == wanted && row.staffed,
                (_, None) => false,
            }
    })
}

/// **The band a take opens its row for**: one that already works the source keeps it (the lowest
/// `BandId`), else the band named, else the one whose camp is nearest (ties to the lowest id). The
/// verb and the wire's `takeBand` both ask this one function; each candidate is `(band, camp,
/// works the source)`.
pub fn pick_take_band(
    candidates: impl IntoIterator<Item = (BandId, UVec2, bool)>,
    at: UVec2,
    grid_width: u32,
    wrap: bool,
) -> Option<BandId> {
    let candidates: Vec<(BandId, UVec2, bool)> = candidates.into_iter().collect();
    candidates
        .iter()
        .filter(|(_, _, works)| *works)
        .map(|(id, _, _)| *id)
        .min_by_key(|id| id.0)
        .or_else(|| {
            candidates
                .iter()
                .map(|(id, camp, _)| {
                    (
                        crate::grid_utils::hex_distance_wrapped(*camp, at, grid_width, wrap),
                        id.0,
                        *id,
                    )
                })
                .min()
                .map(|(_, _, id)| id)
        })
}

/// **Take what stands on the source** for `to` (the unit's people), then open the ordinary player row
/// on it for `band` (default: [`pick_take_band`]), restaffed. Another band of `to` that already works
/// the source keeps it and no second row opens. `crew` is what the scattered crew was doing, so the
/// row opened is that one.
pub fn take_source(
    world: &mut World,
    to: FactionId,
    from: FactionId,
    source: &SourceRef,
    band: Option<BandId>,
    crew: Option<&crate::army::ScatteredCrew>,
) -> Taken {
    let built = built_on(world, from, source);
    for item in &built {
        transfer(world, item, to);
    }
    let mut taken = Taken {
        transferred: built.len(),
        band: None,
        opened: false,
        refusal: None,
    };
    let at = source_tile(world, source);
    let (width, wrap) = {
        let config = world.resource::<crate::resources::SimulationConfig>();
        (config.grid_size.x, config.map_topology.wrap_horizontal)
    };
    let orders = row_orders_for(world, to, source, crew);
    let wanted = wanted_work(&orders);
    let candidates = take_candidates(world, to, source, wanted.as_ref());
    let working = candidates
        .iter()
        .filter(|(_, _, works)| *works)
        .map(|(id, _, _)| *id)
        .min_by_key(|id| id.0);
    if let Some(holder) = working {
        taken.band = Some(holder);
        return taken;
    }
    let chosen = band.or_else(|| at.and_then(|at| pick_take_band(candidates, at, width, wrap)));
    let Some(chosen) = chosen else {
        taken.refusal = Some("no band of yours could take it".to_string());
        return taken;
    };
    if orders.is_empty() {
        taken.refusal = Some("there is nothing there a crew could work".to_string());
        return taken;
    }
    for order in orders {
        // A dig on ground that never renews is refused with no count: ask again with the smallest
        // crew it accepts, which the player raises as they like.
        let retry = (order.role == "extract").then(|| crate::labor_commands::AssignLaborOrder {
            workers: NEVER_RENEWING_DIG_CREW,
            ..order.clone()
        });
        for attempt in std::iter::once(order).chain(retry) {
            let mut result = crate::labor_commands::apply_assign_labor(
                world,
                to,
                Some(chosen.0),
                attempt.clone(),
            );
            // A row the band's chief keeps is his: hand that ONE row over, as the player's "Crew it
            // yourself" does, and ask again. The kind stays the chief's.
            if result.is_err() && release_chiefs_row(world, to, chosen, &attempt) {
                result =
                    crate::labor_commands::apply_assign_labor(world, to, Some(chosen.0), attempt);
            }
            match result {
                Ok(()) => {
                    taken.band = Some(chosen);
                    taken.opened = true;
                    taken.refusal = None;
                    return taken;
                }
                Err(refusal) => taken.refusal = Some(refusal.to_string()),
            }
        }
    }
    taken
}

/// **Hand the chief's listed row for this order's source to the player** (`band_order <kind> release
/// <x> <y> | <herd>`). True when the band's chief listed it and it was released.
fn release_chiefs_row(
    world: &mut World,
    people: FactionId,
    band: BandId,
    order: &crate::labor_commands::AssignLaborOrder,
) -> bool {
    use sim_runtime::{BandOrderAction, BandOrderRow};
    let (key, row) = match (
        order.role.as_str(),
        order.target_x,
        order.target_y,
        &order.fauna_id,
    ) {
        ("forage", Some(x), Some(y), _) => (format!("f:{x},{y}"), BandOrderRow::Tile { x, y }),
        ("hunt", _, _, Some(id)) => (format!("h:{id}"), BandOrderRow::Herd { id: id.clone() }),
        ("extract", Some(x), Some(y), _) => match &order.species {
            Some(material) => (
                crate::keep_on_hand::dig_key(material, x, y),
                BandOrderRow::Tile { x, y },
            ),
            None => return false,
        },
        _ => return false,
    };
    let kind = {
        let mut bands = world.query::<(&BandId, &LaborAllocation)>();
        bands
            .iter(world)
            .find(|(id, _)| **id == band)
            .and_then(|(_, allocation)| allocation.order_rows.get(&key).cloned())
    };
    let Some(kind) = kind else {
        return false;
    };
    crate::labor_commands::apply_band_order(
        world,
        people,
        band.0,
        &kind,
        BandOrderAction::Release,
        Some(row),
    )
    .is_ok()
}

/// Every resident band of `people` as a [`pick_take_band`] candidate for `source`: whether it works
/// what the take would open ([`works_what_a_take_opens`]).
fn take_candidates(
    world: &mut World,
    people: FactionId,
    source: &SourceRef,
    wanted: Option<&WorkKind>,
) -> Vec<(BandId, UVec2, bool)> {
    let mut bands = world
        .query_filtered::<(&BandId, &PopulationCohort, &LaborAllocation), With<ResidentBand>>();
    let found: Vec<(BandId, Entity, bool)> = bands
        .iter(world)
        .filter(|(_, cohort, _)| cohort.faction == people)
        .map(|(id, cohort, allocation)| {
            (
                *id,
                cohort.current_tile,
                works_what_a_take_opens(&held_rows(allocation), source, wanted),
            )
        })
        .collect();
    found
        .into_iter()
        .filter_map(|(id, tile, works)| Some((id, world.get::<Tile>(tile)?.position, works)))
        .collect()
}

/// **Raze everything built on the source** that the scattered people owns or that stands unowned.
/// Returns how many things were wrecked.
pub fn raze_source(world: &mut World, from: FactionId, source: &SourceRef) -> usize {
    let built = built_on(world, from, source);
    for item in &built {
        wreck(world, item);
    }
    built.len()
}

/// **Every gate an order at a source passes**, by either verb when the order is given (arrival asks
/// only [`scatter_reason`] and whether a camp of that people stands on the tile, `war::arrive_at_source`): another people's;
/// on the map; not the hex of one of their camps (that is a march on the camp); a reason
/// ([`scatter_reason`]); and, unless the reason is a refused demand on a tile, the source in the
/// sender's sight now and worked by that people (the one refusal [`crate::warn_dealings::NOBODY_THERE`],
/// so nothing leaks). A herd must always be in sight.
pub fn gate_source_order(
    world: &mut World,
    sender: FactionId,
    people: FactionId,
    source: &SourceRef,
    verb: &str,
) -> Result<UVec2, String> {
    use crate::warn_dealings::{sees_source_now, NOBODY_THERE};
    if people == sender {
        return Err(format!("{verb}: that band is one of your own people's."));
    }
    let sim = world.resource::<crate::resources::SimulationConfig>();
    let (width, height) = (sim.grid_size.x, sim.grid_size.y);
    if let SourceRef::Tile { x, y } = source {
        if *x >= width || *y >= height {
            return Err(format!("{verb}: that hex is off the map."));
        }
    }
    let Some(reason) = scatter_reason(world, sender, people, source) else {
        // A people with no tribe can only fight for a place it works too.
        if !crate::tribe::has_tribe(world, sender)
            && !crate::warn_off::works_source(world, sender, source)
        {
            return Err(format!("{verb}: {NOT_WORKED_BY_YOU}."));
        }
        return Err(format!("{verb}: {NO_REASON}."));
    };
    let unseen_ok =
        reason == ScatterReason::RefusedDemand && matches!(source, SourceRef::Tile { .. });
    if !unseen_ok
        && !(sees_source_now(world, sender, source)
            && crate::warn_off::works_source(world, people, source))
    {
        return Err(format!("{verb}: {NOBODY_THERE}."));
    }
    let Some(tile) = source_tile(world, source) else {
        return Err(format!("{verb}: {NOBODY_THERE}."));
    };
    if camp_of_people_at(world, people, tile) {
        return Err(format!(
            "{verb}: their camp stands there; march on the camp."
        ));
    }
    Ok(tile)
}

/// **Peace sends home every unit of either people that is marching on, or holding, a source of the
/// other.** Told to both peoples as a hold that ended.
pub fn send_home_between(world: &mut World, a: FactionId, b: FactionId) {
    let marching: Vec<(UnitId, FactionId, FactionId, SourceRef, bool)> = world
        .resource::<OrderOfBattle>()
        .units
        .values()
        .filter_map(|unit| {
            let march = unit.march.as_ref()?;
            let (against, source) = march.target.source()?;
            let between =
                (unit.faction == a && against == b) || (unit.faction == b && against == a);
            (between && march.phase != crate::army::MarchPhase::Returning).then(|| {
                (
                    unit.id,
                    unit.faction,
                    against,
                    source.clone(),
                    march.phase.is_holding_source(),
                )
            })
        })
        .collect();
    for (unit, sender, against, source, holding) in marching {
        crate::army::march::send_home(world, unit);
        if holding {
            tell_hold_ended(world, unit, sender, against, &source, REASON_PEACE);
        }
    }
}

/// The reason word of a hold that ended because the two peoples made peace.
pub const REASON_PEACE: &str = "peace";

/// **No row of a people stands on a source it promised to leave, or one soldiers hold against it**
/// (`docs/plan_warn_off.md` §2, §4). A band that changes people can bring a player row onto one;
/// those rows end quietly: the crew walks home, no promise is broken and the word is not touched.
pub fn end_rows_on_barred_sources(world: &mut World) {
    let barred: BTreeSet<(FactionId, SourceRef)> = {
        let mut set: BTreeSet<(FactionId, SourceRef)> = world
            .get_resource::<crate::warn_off::LeavePromises>()
            .map(|promises| {
                promises
                    .iter()
                    .map(|(promiser, _, source, _)| (promiser, source.clone()))
                    .collect()
            })
            .unwrap_or_default();
        if let Some(oob) = world.get_resource::<OrderOfBattle>() {
            set.extend(
                held_sources(oob)
                    .into_iter()
                    .map(|held| (held.against, held.source)),
            );
        }
        set
    };
    for (people, source) in barred {
        if !has_row_on(world, people, &source) {
            continue;
        }
        let affected = crate::warn_dealings::end_rows_on_source(world, people, &source, false);
        for band in affected {
            crate::yield_seed::restaff_and_reseed(world, band);
        }
    }
}

/// Whether any resident band of `people` has a row or a declared build on `source`.
fn has_row_on(world: &mut World, people: FactionId, source: &SourceRef) -> bool {
    let mut bands =
        world.query_filtered::<(&PopulationCohort, &LaborAllocation), With<ResidentBand>>();
    bands
        .iter(world)
        .filter(|(cohort, _)| cohort.faction == people)
        .any(|(_, allocation)| {
            allocation
                .assignments
                .iter()
                .any(|row| SourceRef::of_target(&row.target).as_ref() == Some(source))
                || allocation
                    .builds
                    .iter()
                    .any(|entry| SourceRef::of_build(&entry.source).as_ref() == Some(source))
        })
}

/// File one feed line to each of two peoples about a source act (the actor's, then the people acted
/// on), the same detail on both.
pub fn file_source_lines(
    world: &mut World,
    kind: CommandEventKind,
    actor: FactionId,
    against: FactionId,
    actor_label: String,
    other_label: String,
    detail: String,
) {
    push_source_line(world, kind, actor, actor_label, detail.clone());
    push_source_line(world, kind, against, other_label, detail);
}

/// Whether `band` is a resident band of `faction`.
pub fn is_resident_band_of(world: &mut World, faction: FactionId, band: BandId) -> bool {
    let mut bands = world.query_filtered::<(&BandId, &PopulationCohort), With<ResidentBand>>();
    bands
        .iter(world)
        .any(|(id, cohort)| *id == band && cohort.faction == faction)
}
