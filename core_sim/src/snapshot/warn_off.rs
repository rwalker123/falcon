use super::*;

use std::collections::{BTreeMap, BTreeSet};

use crate::{
    components::LaborAllocation,
    forage::ForageRegistry,
    hostility::Hostilities,
    orders::FactionId,
    tile_improvement::TileImprovementRegistry,
    warn_off::{LeavePromises, RefusedDemands, SourceRef, StayContracts, StayState},
};
use sim_runtime::{
    ForeignWorkingState, HeldSourceState, HostilityState, LeavePromiseState, RefusedDemandState,
    StayContractState, WarnOffState, WarnSourceState, STAY_STATE_AWAITING_PAYMENT,
    STAY_STATE_RUNNING, WARN_SOURCE_HERD, WARN_SOURCE_NONE, WARN_SOURCE_TILE,
};

/// **A source on the wire**: a tile by its coordinates, a herd by its id.
pub(crate) fn source_state(source: &SourceRef) -> WarnSourceState {
    match source {
        SourceRef::Tile { x, y } => WarnSourceState {
            kind: WARN_SOURCE_TILE,
            x: *x,
            y: *y,
            herd_id: String::new(),
        },
        SourceRef::Herd { id } => WarnSourceState {
            kind: WARN_SOURCE_HERD,
            herd_id: id.clone(),
            ..Default::default()
        },
    }
}

/// **The sources soldiers hold that the viewer's people is a side of**: its own units' holds and
/// the holds against it. A third people's are theirs to know.
pub(crate) fn held_source_states(
    oob: &crate::army::OrderOfBattle,
    viewer: FactionId,
) -> Vec<HeldSourceState> {
    crate::warn_soldiers::held_sources(oob)
        .into_iter()
        .filter(|held| held.holder == viewer || held.against == viewer)
        .map(|held| HeldSourceState {
            holder: held.holder.0,
            against: held.against.0,
            source: source_state(&held.source),
            unit: held.unit.0,
            since_turn: held.since_turn,
        })
        .collect()
}

/// The "no source" reading a peace dealing carries.
pub(crate) fn no_source() -> WarnSourceState {
    WarnSourceState {
        kind: WARN_SOURCE_NONE,
        ..Default::default()
    }
}

/// **The books one viewer's frame carries** (`docs/plan_warn_off.md`): the hostilities, refused
/// demands, leave promises and stay contracts the viewer's people is PARTY TO. Another pair's are
/// theirs to know. Every list is in the book's own (key) order, so the section is stable frame to
/// frame and diffs out when nothing moved.
pub(crate) fn book_states(
    viewer: FactionId,
    hostilities: Option<&Hostilities>,
    refused: Option<&RefusedDemands>,
    promises: Option<&LeavePromises>,
    contracts: Option<&StayContracts>,
    stay_default_turns: u32,
) -> WarnOffState {
    WarnOffState {
        hostilities: hostilities
            .into_iter()
            .flat_map(|book| book.iter())
            .filter_map(|((low, high), found)| {
                let other = if low == viewer {
                    high
                } else if high == viewer {
                    low
                } else {
                    return None;
                };
                Some(HostilityState {
                    other_faction: other.0,
                    since_turn: found.since_turn,
                    last_attack_turn: found.last_attack_turn,
                    started_by: found.started_by.0,
                    war_leader: found
                        .war_leader
                        .as_ref()
                        .map(|leader| leader.name.clone())
                        .unwrap_or_default(),
                })
            })
            .collect(),
        refused_demands: refused
            .into_iter()
            .flat_map(|book| book.iter())
            .filter(|(demander, refuser, ..)| *demander == viewer || *refuser == viewer)
            .map(|(demander, refuser, source, turn)| RefusedDemandState {
                demander: demander.0,
                refuser: refuser.0,
                source: source_state(source),
                turn,
            })
            .collect(),
        leave_promises: promises
            .into_iter()
            .flat_map(|book| book.iter())
            .filter(|(promiser, to, ..)| *promiser == viewer || *to == viewer)
            .map(|(promiser, to, source, turn)| LeavePromiseState {
                promiser: promiser.0,
                to: to.0,
                source: source_state(source),
                turn,
            })
            .collect(),
        stay_contracts: contracts
            .into_iter()
            .flat_map(|book| book.iter())
            .filter(|(_, contract)| contract.payer == viewer || contract.demander == viewer)
            .map(|(id, contract)| StayContractState {
                id,
                payer: contract.payer.0,
                demander: contract.demander.0,
                source: source_state(&contract.source),
                goods: crate::snapshot::dealings::lines_state(&contract.goods),
                turns: contract.turns,
                state: match contract.state {
                    StayState::AwaitingPayment { .. } => STAY_STATE_AWAITING_PAYMENT,
                    StayState::Running { .. } => STAY_STATE_RUNNING,
                }
                .to_string(),
                ends_turn: match contract.state {
                    StayState::Running { ends_turn } => ends_turn,
                    StayState::AwaitingPayment { .. } => 0,
                },
            })
            .collect(),
        foreign_workings: Vec::new(),
        held_sources: Vec::new(),
        on_the_way: Vec::new(),
        stay_default_turns,
    }
}

/// The band-side facts the foreign-working pass reads: every resident band's people, durable id and
/// labor rows.
pub(crate) struct WorkingBand<'a> {
    pub faction: FactionId,
    pub band: Option<BandId>,
    pub allocation: &'a LaborAllocation,
}

/// **What the viewer can see another people working, right now** (`docs/plan_warn_off.md` §3).
///
/// One pass over the bands' rows and the owners, never `works_source` per tile: a source is worked
/// by a people when a resident band of it holds a row on the source with hands on it, or it owns the
/// improvement there (`ForagePatch::owner`, `Herd::owner`, a tile improvement's faction unless the
/// people promised to leave it). Only a source the viewer has in sight NOW (the tile, or the tile a
/// herd stands on) is stated, and only its source, tile and people: never hands, rungs, progress or
/// yields. `band` names the working band only when that band's own row is already published to the
/// viewer (`published_bands`), else `0`.
#[allow(clippy::too_many_arguments)]
pub(crate) fn foreign_working_states<'a>(
    viewer: FactionId,
    bands: impl Iterator<Item = WorkingBand<'a>>,
    forage: &ForageRegistry,
    herds: &HerdRegistry,
    improvements: &TileImprovementRegistry,
    promises: Option<&LeavePromises>,
    published_bands: &BTreeSet<u64>,
    in_sight: impl Fn(UVec2) -> bool,
) -> Vec<ForeignWorkingState> {
    // The tile a herd stands on, by id, for the sight test and the tile the row states.
    let herd_tiles: BTreeMap<&str, UVec2> = herds
        .herds
        .iter()
        .map(|herd| (herd.id.as_str(), herd.position()))
        .collect();
    let tile_of = |source: &SourceRef| -> Option<UVec2> {
        match source {
            SourceRef::Tile { x, y } => Some(UVec2::new(*x, *y)),
            SourceRef::Herd { id } => herd_tiles.get(id.as_str()).copied(),
        }
    };
    // (source, people) -> the lowest published working band, `0` while none is.
    let mut found: BTreeMap<(SourceRef, FactionId), u64> = BTreeMap::new();
    let mut note = |source: SourceRef, faction: FactionId, band: u64| {
        if faction == viewer {
            return;
        }
        let Some(tile) = tile_of(&source) else {
            return;
        };
        if !in_sight(tile) {
            return;
        }
        let slot = found.entry((source, faction)).or_insert(0);
        if band != 0 && (*slot == 0 || band < *slot) {
            *slot = band;
        }
    };
    // What the viewer's own people works or owns, so a row can say it works the place too
    // (`works_source`'s two halves read off the same registries, never asked per tile).
    let mut ours: BTreeSet<SourceRef> = BTreeSet::new();
    for working in bands {
        if working.faction == viewer {
            for row in &working.allocation.assignments {
                if row.workers > 0 {
                    ours.extend(SourceRef::of_target(&row.target));
                }
            }
            continue;
        }
        let published = working
            .band
            .filter(|id| published_bands.contains(&id.0))
            .map_or(0, |id| id.0);
        for row in &working.allocation.assignments {
            if row.workers == 0 {
                continue;
            }
            if let Some(source) = SourceRef::of_target(&row.target) {
                note(source, working.faction, published);
            }
        }
    }
    for (tile, patch) in &forage.patches {
        if patch.owner == Some(viewer) {
            ours.insert(SourceRef::tile(*tile));
        }
        if let Some(owner) = patch.owner {
            note(SourceRef::tile(*tile), owner, 0);
        }
    }
    for herd in &herds.herds {
        if herd.owner == Some(viewer) {
            ours.insert(SourceRef::Herd {
                id: herd.id.clone(),
            });
        }
        if let Some(owner) = herd.owner {
            note(
                SourceRef::Herd {
                    id: herd.id.clone(),
                },
                owner,
                0,
            );
        }
    }
    for improvement in improvements.iter() {
        let source = SourceRef::tile(improvement.tile);
        if improvement.faction == viewer
            && !promises.is_some_and(|book| book.promised_by(viewer, &source))
        {
            ours.insert(source.clone());
        }
        // A promised-away improvement stays its own on paper and no longer counts as working.
        if promises.is_some_and(|book| book.promised_by(improvement.faction, &source)) {
            continue;
        }
        note(source, improvement.faction, 0);
    }
    found
        .into_iter()
        .map(|((source, faction), band)| {
            let tile = tile_of(&source).unwrap_or_default();
            ForeignWorkingState {
                ours_too: ours.contains(&source),
                source: source_state(&source),
                x: tile.x,
                y: tile.y,
                faction: faction.0,
                band,
            }
        })
        .collect()
}

/// **The viewer's own envoys still walking with a demand or a stay offer** (the receiving people
/// learns nothing before arrival, so another people's rows never ride). `parties` is every
/// detached party as `(its people, band id, party)`.
pub(crate) fn on_the_way_states<'a>(
    viewer: FactionId,
    parties: impl Iterator<Item = (FactionId, BandId, &'a crate::components::Expedition)>,
) -> Vec<sim_schema::WarnOnTheWayState> {
    crate::warn_dealings::envoys_on_the_way(parties)
        .into_iter()
        .filter(|row| row.from == viewer)
        .map(|row| sim_schema::WarnOnTheWayState {
            from: row.from.0,
            to: row.to.0,
            kind: row.kind.as_str().to_string(),
            source: source_state(&row.source),
            party: row.party.0,
            returning: row.returning,
        })
        .collect()
}
