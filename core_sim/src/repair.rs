//! **A FINISHED RUNG THAT SLIPS IS REPAIRED BY THE SIM** (`docs/plan_standing_upkeep.md` §2.4,
//! `.claude/rules/core_sim/intensification.md` -> "A slipped rung is repaired").
//!
//! The pass runs in Logistics after every decay pass. A source is *slipped* when it was once
//! finished at a rung (`peak_rung`, raised only when a rung completes and lowered by a loss) and
//! now holds a rung beneath it: the meter is below the finished rung's top but above its base. Its
//! repair is declared on the band the slip line names (the largest crew on the site, ties to the
//! lowest `BandId`; a road's keeper; a band improvement's own band) as a marked declaration
//! ([`LaborAllocation::declare_repair`]), unless a build is already declared there or the player
//! stopped the repair. A source that was never finished has no peak above what it holds and is left
//! alone. The declaration ends by the ordinary "already built" retirement once the rung is back at
//! its top; staffing deals it like any build. **A repair is declared only on a turn the site's keeping
//! was met in full** (`Slipped::kept`), and a standing one is withdrawn while the keeping is short.

use bevy::prelude::{Entity, Query, Res};

use crate::components::{BandId, BuildJob, BuildSource, LaborAllocation, PopulationCohort};
use crate::extraction::DepositRegistry;
use crate::forage::ForageRegistry;
use crate::intensification::{
    LadderConfig, LadderConfigHandle, RungId, RungStanding, NEGLECT_NONE,
};
use crate::orders::FactionId;
use crate::routes::RoadRegistry;
use crate::tile_improvement::{StoreOwner, TileImprovementRegistry};

/// One slipped source: whose it is, what it is, the rung it was finished at and, where the source
/// itself names the band, that band.
struct Slipped {
    faction: Option<FactionId>,
    source: BuildSource,
    rung: RungId,
    band: Option<BandId>,
    /// Whether the site's keeping was met in full this turn: the neglect counter the decay pass
    /// just wrote is back at [`NEGLECT_NONE`], which its one `keeping_is_short` test (work and
    /// materials alike) leaves there only when nothing was short.
    kept: bool,
}

/// **IS THIS SOURCE SLIPPED** - finished at `peak` once, and holding a rung beneath it now.
pub fn is_slipped(
    ladder: &LadderConfig,
    peak: Option<RungId>,
    standing: &RungStanding,
) -> Option<RungId> {
    peak.filter(|&peak| peak != standing.held && ladder.at_or_above(peak, standing.held))
}

/// The declaration pass; see the module header.
pub fn declare_repairs(
    forage: Res<ForageRegistry>,
    roads: Res<RoadRegistry>,
    tiles: Res<TileImprovementRegistry>,
    deposits: Res<DepositRegistry>,
    ladder: Res<LadderConfigHandle>,
    mut bands: Query<(Entity, &BandId, &PopulationCohort, &mut LaborAllocation)>,
) {
    let ladder = ladder.get();
    let mut slipped: Vec<Slipped> = Vec::new();
    for (tile, patch) in &forage.patches {
        if let Some(rung) = is_slipped(&ladder, patch.peak_rung, &patch.standing()) {
            slipped.push(Slipped {
                faction: patch.owner,
                source: BuildSource::Patch(*tile),
                rung,
                band: None,
                kept: patch.neglect_turns == NEGLECT_NONE,
            });
        }
    }
    for (tile, road) in roads.iter() {
        let Some(keeper) = road.keeper else { continue };
        if let Some(rung) = is_slipped(&ladder, road.peak_rung, &road.standing()) {
            slipped.push(Slipped {
                faction: Some(keeper.faction),
                source: BuildSource::Road(tile),
                rung,
                band: Some(keeper.band),
                kept: road.neglect_turns == NEGLECT_NONE,
            });
        }
    }
    for improvement in tiles.iter() {
        if let Some(rung) = is_slipped(&ladder, improvement.peak_rung, &improvement.standing()) {
            slipped.push(Slipped {
                faction: Some(improvement.faction),
                source: BuildSource::Tile {
                    tile: improvement.tile,
                    branch: improvement.branch,
                },
                rung,
                // A store its owner left is repaired by nobody: only an owning band, or the hands
                // that already work a tribe's, take it on.
                band: improvement.owner.and_then(StoreOwner::band),
                kept: improvement.neglect_turns == NEGLECT_NONE,
            });
        }
    }
    for improvement in tiles.bands().iter() {
        if let Some(rung) = is_slipped(&ladder, improvement.peak_rung, &improvement.standing()) {
            slipped.push(Slipped {
                faction: None,
                source: BuildSource::Band {
                    band: improvement.band,
                    branch: improvement.branch,
                },
                rung,
                band: Some(improvement.band),
                kept: improvement.neglect_turns == NEGLECT_NONE,
            });
        }
    }
    for working in deposits.sources.values() {
        if let Some(rung) = is_slipped(&ladder, working.peak_rung, working.standing()) {
            slipped.push(Slipped {
                faction: None,
                source: BuildSource::Deposit {
                    tile: working.tile,
                    material: working.material.clone(),
                },
                rung,
                band: None,
                kept: working.neglect_turns == NEGLECT_NONE,
            });
        }
    }

    // A stop the player made holds only while the rung stays slipped.
    for (_, _, _, mut allocation) in &mut bands {
        if allocation.repairs_stopped.is_empty() {
            continue;
        }
        let kept: Vec<BuildSource> = allocation
            .repairs_stopped
            .iter()
            .filter(|source| slipped.iter().any(|entry| &entry.source == *source))
            .cloned()
            .collect();
        if kept.len() != allocation.repairs_stopped.len() {
            allocation.repairs_stopped = kept;
        }
    }

    for entry in &slipped {
        if !entry.kept {
            // **Upkeep stays the price of holding**: while the keeping is short no repair is
            // declared, and one the sim declared earlier is withdrawn. A withdrawal is not a stop
            // (`stop_build`, not `stop_build_by_order`), so the repair comes back when the keeping
            // is met; a build the player ordered is not a repair and is left alone.
            for (_, _, _, mut allocation) in &mut bands {
                if allocation.is_repair(&entry.source) {
                    allocation.stop_build(&entry.source);
                }
            }
            continue;
        }
        let Some(chosen) = chosen_band(entry, &bands) else {
            continue;
        };
        let declared_by_its_people = bands.iter().any(|(_, _, cohort, allocation)| {
            allocation.has_build(&entry.source) && Some(cohort.faction) == Some(chosen.1)
        });
        if declared_by_its_people {
            continue;
        }
        if let Ok((_, _, _, mut allocation)) = bands.get_mut(chosen.0) {
            allocation.declare_repair(entry.source.clone(), BuildJob::Climb(entry.rung));
        }
    }
}

/// The band that repairs `entry`: the named band, else the one of the source's people with the
/// largest crew on it (ties to the lowest `BandId`).
fn chosen_band(
    entry: &Slipped,
    bands: &Query<(Entity, &BandId, &PopulationCohort, &mut LaborAllocation)>,
) -> Option<(Entity, FactionId)> {
    let mut best: Option<(u32, BandId, Entity, FactionId)> = None;
    for (entity, id, cohort, allocation) in bands.iter() {
        if entry
            .faction
            .is_some_and(|faction| faction != cohort.faction)
        {
            continue;
        }
        if entry.band.is_some_and(|band| band != *id) {
            continue;
        }
        let crew: u32 = allocation
            .assignments
            .iter()
            .filter(|row| entry.source.names(&row.target))
            .map(|row| row.workers)
            .sum();
        let works_it = allocation
            .assignments
            .iter()
            .any(|row| entry.source.names(&row.target));
        if entry.band.is_none() && !works_it {
            continue;
        }
        let better = best.as_ref().is_none_or(|(held_crew, held_id, _, _)| {
            crew > *held_crew || (crew == *held_crew && id.0 < held_id.0)
        });
        if better {
            best = Some((crew, *id, entity, cohort.faction));
        }
    }
    best.map(|(_, _, entity, faction)| (entity, faction))
}
