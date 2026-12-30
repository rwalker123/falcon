//! **THE TRIBE LEADER PROPOSES TRIBE WORKS; THE PLAYER ANSWERS** (#863). The paramount chief never adds a
//! work himself: [`refresh_tribe_proposals`] offers **one** candidate per tribe and the player answers
//! `tribe_proposal <f> <b> approve <key>` or `defer <key>` ("Not now").
//!
//! The candidates are ranked storage, then monument, then roads (stock is lost every turn a store is
//! missing, and a member offers no store itself, so a monument left unanswered must never hide it):
//!
//! * a **monument** at the members' shared gathering place (the leader band's `belief_anchor`), on the
//!   rungs `belief_config.json -> improvement_belief` lists, through the gate `tribe_work` itself runs
//!   (`build_gates::validate_tile_verb`);
//! * a **storage pit** for each member with no food store of its own or its tribe's in reach and whose
//!   food rots at least `labor.band_orders.storage_build_min_saved` a turn (the chief's own
//!   `storageSaves` reading, [`crate::chief_proposals::band_spoilage_for`]), on that band's camp, then a
//!   **storehouse** for each member with no goods store of either kind in reach whose spare goods wear
//!   out at least `storehouse_build_min_saved` a turn;
//! * **roads** between member camps: a minimum spanning tree over wrap-aware hex distance, each edge
//!   without a standing link proposed as one road (one `route` work per tile still below grade), only
//!   when `tribe_levy`'s road gate accepts every tile.
//!
//! He proposes only for a tribe whose levy ceiling is above `none`, and only while every tribe build that
//! can progress holds its full crew (the band chief's "waits until the builds underway are full", at tribe
//! scope). The engine names no rung: every rung is read off the ladder or a config list.
//!
//! Rules: `.claude/rules/core_sim/leadership.md` -> "The tribe leader proposes tribe works".

use std::collections::BTreeMap;

use bevy::prelude::*;
use serde::{Deserialize, Serialize};
use sim_schema::TribeProposalState;

use crate::{
    chief_proposals::{band_spoilage_for, proposal_phrase, BandView},
    components::{BandId, BandName, BuildSource, LaborAllocation, PopulationCohort},
    demographics_config::StoreHolds,
    grid_utils::hex_distance_wrapped,
    intensification::{RungId, SourceKind},
    labor_config::LaborConfigHandle,
    ladder_ids::BranchId,
    orders::FactionId,
    resources::SimulationTick,
    tribe::{LevyCeiling, Tribe, TribeId, TribeRegistry},
    tribe_levy::{
        is_road_branch, pass_scene, refuse, resident_members, road_work_gate, tribe_of_band,
        tribe_work, Member, TribeRefusal,
    },
};

/// The `kind` token of a monument proposal.
pub const KIND_MONUMENT: &str = "monument";
/// The `kind` token of a storage-pit proposal.
pub const KIND_STORAGE: &str = "storage";
/// The `kind` token of a road proposal.
pub const KIND_ROAD: &str = "road";
/// What a road proposal says the tribe does (the rung's own phrase belongs to a band's one tile).
const ROAD_PHRASE: &str = "build a road";
/// The title and the ask of a road offer (it has no rung of its own: a road is many tiles).
const ROAD_TITLE: &str = "Road";
const ROAD_ASK: &str = "Build it?";
/// What a monument is for: no band's, the tribe's.
const PURPOSE_WHOLE_TRIBE: &str = "For the whole tribe";
/// What a food store and a goods store hold, in the words of "For Millstone's food".
const FOOD_WORD: &str = "food";
const GOODS_WORD: &str = "goods";
/// The verb of a rung with no `proposal_phrase` and no `verb`.
const DEFAULT_ASK_VERB: &str = "build";
/// The refusal token for a key that is no longer the tribe's proposal.
pub const NO_SUCH_PROPOSAL: &str = "no_such_proposal";

/// One tribe's proposal state. Saved.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct TribeProposals {
    /// "Not now": proposal key -> the tick it comes back at.
    pub deferred: BTreeMap<String, u64>,
    /// The proposal on offer now (zero or one).
    pub current: Option<TribeProposalState>,
}

/// Every tribe's proposal state (`SimState`, saved).
#[derive(Resource, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct TribeProposalBook {
    pub tribes: BTreeMap<TribeId, TribeProposals>,
}

impl TribeProposalBook {
    /// The proposal on offer to `tribe`, if any.
    pub fn current(&self, tribe: TribeId) -> Option<&TribeProposalState> {
        self.tribes
            .get(&tribe)
            .and_then(|state| state.current.as_ref())
    }
}

/// One work an approval adds.
struct WorkSpec {
    tile: UVec2,
    branch: BranchId,
    rung: RungId,
}

/// One proposal the leader could make now.
struct Candidate {
    key: String,
    kind: &'static str,
    /// What the tribe agrees to, for the feed line on approval ("build a storehouse for Duskmere at
    /// (17, 11)"): no leader, no tribe name.
    action: String,
    /// What is offered: the rung's own name, or "Road".
    title: String,
    /// What it is for ("For Duskmere's goods", "For the whole tribe", "From A to B").
    purpose: String,
    /// The short ask the offer reads as ("Build it at (17, 11)?").
    text: String,
    tile: UVec2,
    for_band: u64,
    works: Vec<WorkSpec>,
}

fn band_name(world: &World, entity: Entity, band: BandId) -> String {
    world
        .get::<BandName>(entity)
        .map_or_else(|| crate::systems::band_label(band), |name| name.0.clone())
}

/// The monument candidates: the leader band's gathering place.
fn monument_candidates(world: &World, tribe: &Tribe, members: &[Member]) -> Vec<Candidate> {
    let Some(leader) = members.iter().find(|m| m.band == tribe.seat) else {
        return Vec::new();
    };
    let Some(cohort) = world.get::<PopulationCohort>(leader.entity) else {
        return Vec::new();
    };
    let Some(anchor) = cohort.belief_anchor else {
        return Vec::new();
    };
    let ladder = world.resource::<crate::LadderConfigHandle>().get();
    let belief = world
        .resource::<crate::belief_config::BeliefConfigHandle>()
        .get();
    let improvements = world.resource::<crate::tile_improvement::TileImprovementRegistry>();
    let mut found = Vec::new();
    for source in &belief.improvement_belief {
        let rung = source.rung;
        let branch = rung.branch;
        if ladder.source_kind(branch) != Some(SourceKind::Tile) {
            continue;
        }
        if improvements
            .get(anchor, branch)
            .is_some_and(|held| ladder.at_or_above(held.held_rung(), rung))
        {
            continue;
        }
        if tribe
            .works
            .iter()
            .any(|work| work.same_site(anchor, branch))
        {
            continue;
        }
        let def = ladder.rung(rung);
        let allowed = crate::build_gates::with_scene(world, |scene| {
            crate::build_gates::validate_tile_verb(scene, tribe.faction, anchor, branch, def)
        });
        if allowed.is_err() {
            continue;
        }
        found.push(Candidate {
            key: format!("{KIND_MONUMENT}@{},{}", anchor.x, anchor.y),
            kind: KIND_MONUMENT,
            action: format!("{} at ({}, {})", proposal_phrase(def), anchor.x, anchor.y),
            title: def.label.clone(),
            purpose: PURPOSE_WHOLE_TRIBE.to_string(),
            text: ask_at(def, anchor),
            tile: anchor,
            for_band: 0,
            works: vec![WorkSpec {
                tile: anchor,
                branch,
                rung,
            }],
        });
    }
    found
}

/// Whether `band` owns a store that holds `holds` (an improvement holding a fixed-store rung of that
/// kind).
fn owns_a_store(world: &World, band: BandId, faction: FactionId, holds: StoreHolds) -> bool {
    let ladder = world.resource::<crate::LadderConfigHandle>().get();
    let keeping = world
        .resource::<crate::demographics_config::DemographicsConfigHandle>()
        .get();
    world
        .resource::<crate::tile_improvement::TileImprovementRegistry>()
        .iter()
        .any(|improvement| {
            improvement.owner_band() == Some(band)
                && improvement.faction == faction
                && keeping
                    .keeping
                    .store_spec(&ladder, improvement.held_rung())
                    .is_some_and(|spec| spec.holds == holds)
        })
}

/// The supply reach and the map's shape, read once: what every "within reach of the camp" test needs.
struct Reach {
    /// A band's own reach (`reach_tiles`): where a new store may be sited for a member.
    reach: u32,
    /// A tribe's store's reach for a member (`fixed_store::StoreReach`).
    tribe_reach: u32,
    width: u32,
    height: u32,
    wrap: bool,
}

fn reach_of(world: &World) -> Option<Reach> {
    let supply = world
        .get_resource::<crate::SupplyNetworkConfigHandle>()?
        .get();
    let store_reach = crate::fixed_store::StoreReach::of(&supply);
    let registry = world.resource::<crate::TileRegistry>();
    Some(Reach {
        reach: store_reach.serving(false),
        tribe_reach: store_reach.serving(true),
        width: registry.width,
        height: registry.height,
        wrap: world
            .resource::<crate::SimulationConfig>()
            .map_topology
            .wrap_horizontal,
    })
}

/// Whether the tribe owns a **standing store with room left** that holds `holds` within the supply
/// reach of `camp`: a member there has a store of its tribe's to put into, so it is offered none. A
/// full one does not count - the member's goods still lie in the open (goods) or its food still
/// rots (food), and the tribe proposes the next store.
fn tribe_store_with_room_in_reach(
    world: &World,
    tribe: &Tribe,
    camp: UVec2,
    holds: StoreHolds,
) -> bool {
    let Some(reach) = reach_of(world) else {
        return false;
    };
    let one_unit = crate::fixed_store::room_for_one_unit(world, tribe.faction, holds);
    crate::fixed_store::tribe_store_sites_in_world(world)
        .iter()
        .any(|site| {
            site.tribe == tribe.id
                && site.spec.holds == holds
                && site.room >= one_unit
                && hex_distance_wrapped(camp, site.tile, reach.width, reach.wrap)
                    <= reach.tribe_reach
        })
}

/// **WHETHER A TRIBE STORE THAT HOLDS `holds` IS ALREADY UNDER WAY within reach of `camp`**: a tribe
/// work toward a store rung of that kind the tile has not reached yet. A tribe-owned record with no work
/// on it (stopped before it stood, or fully fallen in) is not under way: records are never removed, so
/// it would hide the offer for ever. The leader proposes no second one meanwhile.
fn tribe_store_under_way(world: &World, tribe: &Tribe, camp: UVec2, holds: StoreHolds) -> bool {
    let Some(reach) = reach_of(world) else {
        return false;
    };
    let ladder = world.resource::<crate::LadderConfigHandle>().get();
    let keeping = world
        .resource::<crate::demographics_config::DemographicsConfigHandle>()
        .get();
    let improvements = world.resource::<crate::tile_improvement::TileImprovementRegistry>();
    let near = |tile: UVec2| {
        hex_distance_wrapped(camp, tile, reach.width, reach.wrap) <= reach.tribe_reach
    };
    let is_store_branch = |branch: BranchId| {
        keeping
            .keeping
            .fixed_stores
            .iter()
            .any(|store| store.holds == holds && store.rung.branch == branch)
    };
    tribe.works.iter().any(|work| {
        if !is_store_branch(work.branch) || !near(work.tile) {
            return false;
        }
        let held = improvements.get(work.tile, work.branch);
        match work.target_rung {
            Some(target) => !held.is_some_and(|held| ladder.at_or_above(held.held_rung(), target)),
            None => held.is_some_and(|held| {
                crate::fixed_store::store_view(&keeping.keeping, &ladder, held).is_none()
            }),
        }
    })
}

/// **WHETHER A MEMBER BAND OF THE TRIBE IS ALREADY BUILDING A STORE THAT HOLDS `holds`** within reach
/// of `member`'s camp: a build declared on a store branch of that kind by any member, so approving the
/// tribe's offer would take that band's build. The leader offers `member` no store of that kind
/// meanwhile. **Read off the orders, never off the improvement on the ground**: a record stays when its
/// build is dropped or the store has fully fallen in, and would hide the offer for ever.
fn member_store_build_under_way(
    world: &World,
    members: &[Member],
    member: &Member,
    holds: StoreHolds,
) -> bool {
    let Some(reach) = reach_of(world) else {
        return false;
    };
    let keeping = world
        .resource::<crate::demographics_config::DemographicsConfigHandle>()
        .get();
    let near = |tile: UVec2| {
        hex_distance_wrapped(member.camp, tile, reach.width, reach.wrap) <= reach.tribe_reach
    };
    let is_store_branch = |branch: BranchId| {
        keeping
            .keeping
            .fixed_stores
            .iter()
            .any(|store| store.holds == holds && store.rung.branch == branch)
    };
    members.iter().any(|other| {
        world
            .get::<crate::components::LaborAllocation>(other.entity)
            .is_some_and(|allocation| {
                allocation.builds.iter().any(|entry| {
                    matches!(
                        &entry.source,
                        crate::components::BuildSource::Tile { tile, branch }
                            if is_store_branch(*branch) && near(*tile)
                    )
                })
            })
    })
}

/// **WHERE THE TRIBE WOULD RAISE `rung` FOR `member`**: its camp hex, else the nearest hex within the
/// supply reach of the camp that the verb's gate allows and nothing blocks (ties by row, then column).
/// A hex is free when the tribe has no work on it and its branch holds nothing there - or holds the
/// tribe's own store that `rung` raises (a granary on the tribe's pit). The `bool` is `true` for
/// that upgrade of a standing tribe store.
fn store_site(
    world: &World,
    tribe: &Tribe,
    member: &Member,
    ladder: &crate::intensification::LadderConfig,
    rung: RungId,
) -> Option<(UVec2, bool)> {
    let reach = reach_of(world)?;
    let improvements = world.resource::<crate::tile_improvement::TileImprovementRegistry>();
    let mut tiles = crate::grid_utils::hex_range_tiles(
        member.camp,
        reach.reach,
        reach.width,
        reach.height,
        reach.wrap,
    );
    tiles.sort_by_key(|tile| {
        (
            hex_distance_wrapped(member.camp, *tile, reach.width, reach.wrap),
            tile.y,
            tile.x,
        )
    });
    tiles.into_iter().find_map(|tile| {
        let held = improvements.get(tile, rung.branch);
        let upgrade = held
            .is_some_and(|held| held.owner_tribe() == Some(tribe.id) && held.held_rung() != rung);
        let free = held.is_none_or(|held| {
            held.owner_tribe() == Some(tribe.id)
                || ladder
                    .root_of(rung.branch)
                    .is_some_and(|root| held.held_rung() == root.rung_id())
        });
        (free
            && !tribe
                .works
                .iter()
                .any(|work| work.same_site(tile, rung.branch))
            && !crate::warn_off::promised_or_held(
                world,
                tribe.faction,
                &crate::warn_off::SourceRef::tile(tile),
            )
            && crate::build_gates::with_scene(world, |scene| {
                crate::build_gates::validate_tile_verb(
                    scene,
                    tribe.faction,
                    tile,
                    rung.branch,
                    ladder.rung(rung),
                )
            })
            .is_ok())
        .then_some((tile, upgrade))
    })
}

/// The storage candidates, member by member: a food store (a pit, or a granary on the tribe's own
/// full pit) for each member whose food rots at least `storage_build_min_saved` a turn and that has
/// no food store of its own or a tribe's with room left in reach; then a storehouse for each member
/// whose goods still lie in the open after all shelter and lose at least `storehouse_build_min_saved`
/// a turn (the chief's own `storageSaves` reading for both). None for a kind while one is under way
/// within the member's reach. The site is the member's camp, else the nearest free hex in reach.
fn storage_candidates(world: &World, tribe: &Tribe, members: &[Member]) -> Vec<Candidate> {
    let ladder = world.resource::<crate::LadderConfigHandle>().get();
    let orders = world
        .resource::<LaborConfigHandle>()
        .get()
        .band_orders
        .clone();
    let mut pits = Vec::new();
    let mut houses = Vec::new();
    for member in members {
        let view = BandView {
            entity: member.entity,
            id: member.band,
            faction: tribe.faction,
            forage_rows: Vec::new(),
        };
        let Some(spoilage) = band_spoilage_for(world, &view) else {
            continue;
        };
        let has_food_store = owns_a_store(world, member.band, tribe.faction, StoreHolds::Food)
            || tribe_store_with_room_in_reach(world, tribe, member.camp, StoreHolds::Food)
            || tribe_store_under_way(world, tribe, member.camp, StoreHolds::Food)
            || member_store_build_under_way(world, members, member, StoreHolds::Food);
        // The food store is the tile-kind store rung the band's own `storageSaves` quotes the most for;
        // a raise of the tribe's own store comes before a second one.
        let mut best: Option<(bool, f32, RungId, UVec2)> = None;
        if !has_food_store {
            for row in spoilage
                .actionable(orders.storage_build_min_saved)
                .filter(|row| row.tile_kept)
            {
                let Ok(rung) = row.rung.parse::<RungId>() else {
                    continue;
                };
                let Some((site, upgrade)) = store_site(world, tribe, member, &ladder, rung) else {
                    continue;
                };
                if best.is_none_or(|(was_upgrade, saved, ..)| {
                    (upgrade, row.food_saved) > (was_upgrade, saved)
                }) {
                    best = Some((upgrade, row.food_saved, rung, site));
                }
            }
        }
        if let Some((_, _, rung, site)) = best {
            pits.extend(storage_candidate(world, tribe, member, &ladder, rung, site));
        }
        // The storehouse: the goods still lying in the open after every shelter, own and tribe's.
        let wears = spoilage
            .storehouse_anywhere
            .as_ref()
            .filter(|row| row.lesson_known && row.goods_saved >= orders.storehouse_build_min_saved);
        if let Some(row) = wears {
            if !tribe_store_under_way(world, tribe, member.camp, StoreHolds::Goods)
                && !member_store_build_under_way(world, members, member, StoreHolds::Goods)
            {
                if let Ok(rung) = row.rung.parse::<RungId>() {
                    if let Some((site, _)) = store_site(world, tribe, member, &ladder, rung) {
                        houses.extend(storage_candidate(world, tribe, member, &ladder, rung, site));
                    }
                }
            }
        }
    }
    let mut seen = std::collections::BTreeSet::new();
    pits.extend(houses);
    pits.retain(|candidate| seen.insert(candidate.key.clone()));
    pits
}

/// The candidate for `rung` on `site` for `member`.
fn storage_candidate(
    world: &World,
    tribe: &Tribe,
    member: &Member,
    ladder: &crate::intensification::LadderConfig,
    rung: RungId,
    site: UVec2,
) -> Option<Candidate> {
    if tribe
        .works
        .iter()
        .any(|work| work.same_site(site, rung.branch))
    {
        return None;
    }
    let name = band_name(world, member.entity, member.band);
    Some(Candidate {
        key: format!("{KIND_STORAGE}:{}@{},{}", rung.wire_key(), site.x, site.y),
        kind: KIND_STORAGE,
        action: format!(
            "{} for {name} at ({}, {})",
            proposal_phrase(ladder.rung(rung)),
            site.x,
            site.y
        ),
        title: ladder.rung(rung).label.clone(),
        purpose: format!("For {name}'s {}", store_kind_word(world, rung)),
        text: ask_at(ladder.rung(rung), site),
        tile: site,
        for_band: member.band.0,
        works: vec![WorkSpec {
            tile: site,
            branch: rung.branch,
            rung,
        }],
    })
}

/// The member pairs of a minimum spanning tree over wrap-aware hex distance between camps (Kruskal;
/// ties broken by the lower `BandId` pair), each pair lower id first, in pair order.
fn spanning_pairs(members: &[Member], width: u32, wrap: bool) -> Vec<(usize, usize)> {
    let mut edges: Vec<(u32, BandId, BandId, usize, usize)> = Vec::new();
    for (i, a) in members.iter().enumerate() {
        for (j, b) in members.iter().enumerate().skip(i + 1) {
            let (low, high) = if a.band <= b.band { (a, b) } else { (b, a) };
            let (li, hi) = if a.band <= b.band { (i, j) } else { (j, i) };
            edges.push((
                hex_distance_wrapped(low.camp, high.camp, width, wrap),
                low.band,
                high.band,
                li,
                hi,
            ));
        }
    }
    edges.sort();
    let mut parent: Vec<usize> = (0..members.len()).collect();
    fn root(parent: &mut [usize], mut node: usize) -> usize {
        while parent[node] != node {
            parent[node] = parent[parent[node]];
            node = parent[node];
        }
        node
    }
    let mut tree = Vec::new();
    for (_, _, _, a, b) in edges {
        let (ra, rb) = (root(&mut parent, a), root(&mut parent, b));
        if ra != rb {
            parent[ra] = rb;
            tree.push((a, b));
        }
    }
    tree.sort_by_key(|&(a, b)| (members[a].band, members[b].band));
    tree
}

/// The road candidates over the members' camps.
fn road_candidates(
    world: &mut World,
    id: TribeId,
    tribe: &Tribe,
    members: &[Member],
) -> Vec<Candidate> {
    let Some(scene) = pass_scene(world) else {
        return Vec::new();
    };
    let ladder = scene.ladder.clone();
    let first_built = crate::routes::first_built_rung(&ladder).clone();
    let floor = world
        .resource::<crate::diplomacy_config::DiplomacyConfigHandle>()
        .get()
        .offers
        .standing_link_floor(&ladder);
    let mut found = Vec::new();
    for (a, b) in spanning_pairs(members, scene.grid.0, scene.wrap) {
        let (from, to) = (&members[a], &members[b]);
        let (standing, tiles) = {
            let roads = world.resource::<crate::routes::RoadRegistry>();
            let standing = crate::routes::standing_link(
                roads,
                from.camp,
                to.camp,
                scene.grid.0,
                scene.grid.1,
                scene.wrap,
                floor,
            );
            let tiles: Vec<UVec2> = crate::routes::trace_path(
                from.camp,
                to.camp,
                scene.grid.0,
                scene.grid.1,
                scene.wrap,
                roads,
            )
            .into_iter()
            .filter(|tile| {
                !roads
                    .road(*tile)
                    .is_some_and(|road| ladder.at_or_above(road.held_rung(), first_built.rung_id()))
            })
            .filter(|tile| {
                !tribe
                    .works
                    .iter()
                    .any(|work| work.same_site(*tile, first_built.branch))
            })
            .collect();
            (standing, tiles)
        };
        if standing || tiles.is_empty() {
            continue;
        }
        let accepted = tiles
            .iter()
            .all(|tile| road_work_gate(world, id, tribe.faction, *tile, &first_built).is_ok());
        if !accepted {
            continue;
        }
        let from_name = band_name(world, from.entity, from.band);
        let to_name = band_name(world, to.entity, to.band);
        found.push(Candidate {
            key: format!("{KIND_ROAD}:{}-{}", from.band.0, to.band.0),
            kind: KIND_ROAD,
            action: format!("{ROAD_PHRASE} from {from_name} to {to_name}"),
            title: ROAD_TITLE.to_string(),
            purpose: format!("From {from_name} to {to_name}"),
            text: ROAD_ASK.to_string(),
            tile: tiles[0],
            for_band: 0,
            works: tiles
                .iter()
                .map(|tile| WorkSpec {
                    tile: *tile,
                    branch: first_built.branch,
                    rung: first_built.rung_id(),
                })
                .collect(),
        });
    }
    found
}

/// Every proposal the leader could make now, ranked: storage, monument, roads.
fn candidates(world: &mut World, id: TribeId) -> Vec<Candidate> {
    let Some(tribe) = world.resource::<TribeRegistry>().get(id).cloned() else {
        return Vec::new();
    };
    let members = resident_members(world, &tribe.members);
    let mut found = storage_candidates(world, &tribe, &members);
    found.extend(monument_candidates(world, &tribe, &members));
    // The monument and the pits are works on a tile; a tile the tribe's people promised to leave is
    // no ground to propose on (`docs/plan_warn_off.md` §2). A road is no source and stays.
    found.retain(|candidate| {
        !crate::warn_off::promised_or_held(
            world,
            tribe.faction,
            &crate::warn_off::SourceRef::tile(candidate.tile),
        )
    });
    found.extend(road_candidates(world, id, &tribe, &members));
    found
}

/// Whether every declared tribe build that **can progress** holds its full crew: the builders summed
/// across the work's carriers reach the crew's cap (`BuildCrew::cap`). A build that cannot progress (a
/// refusing gate, a materials stall) is never short.
fn builds_are_full(world: &World, tribe: &Tribe, members: &[Member]) -> bool {
    let ladder = world.resource::<crate::LadderConfigHandle>().get();
    let levied = crate::tribe_levy::tribe_levied_builds(tribe, &ladder);
    for (index, work) in tribe.works.iter().enumerate() {
        if work.target_rung.is_none() {
            continue;
        }
        let source = if is_road_branch(&ladder, work.branch) {
            BuildSource::Road(work.tile)
        } else {
            BuildSource::Tile {
                tile: work.tile,
                branch: work.branch,
            }
        };
        let mut total = 0u32;
        let mut cap = 0u32;
        for carrier in tribe.carriers.get(index).into_iter().flatten() {
            let Some(member) = members.iter().find(|m| m.band == carrier.band) else {
                continue;
            };
            let Some(allocation) = world.get::<LaborAllocation>(member.entity) else {
                continue;
            };
            // Only the work's own build counts: a member's climb above the target is the band's.
            let own_build = match &source {
                BuildSource::Tile { .. } => {
                    crate::tribe_levy::tile_build_is_levied(&levied.tile_works, allocation, &source)
                }
                _ => true,
            };
            let Some(crew) = allocation.build_crew(&source).filter(|_| own_build) else {
                continue;
            };
            total += crew.total();
            if crate::staffing::band_build_can_progress(world, member.entity, &source) {
                cap = cap.max(crew.cap);
            }
        }
        if total < cap {
            return false;
        }
    }
    true
}

/// **The short ask of a tile offer**: "Dig it at (x, y)?", with the rung's own verb - the first word of its
/// proposal phrase ("dig a storage pit", "build a granary", "raise a monument"), else its verb. The leader,
/// the elders and the tribe are never named: the title and the purpose say what the offer is.
fn ask_at(rung: &crate::intensification::RungDef, at: UVec2) -> String {
    let phrase = proposal_phrase(rung);
    let verb = phrase.split_whitespace().next().unwrap_or(DEFAULT_ASK_VERB);
    let mut letters = verb.chars();
    let verb: String = letters
        .next()
        .map(|first| first.to_uppercase().chain(letters).collect())
        .unwrap_or_default();
    format!("{verb} it at ({}, {})?", at.x, at.y)
}

/// "food" for a rung that is a food store, "goods" for a goods store.
fn store_kind_word(world: &World, rung: RungId) -> &'static str {
    let keeping = world
        .resource::<crate::demographics_config::DemographicsConfigHandle>()
        .get();
    let holds = keeping
        .keeping
        .fixed_stores
        .iter()
        .find(|store| store.rung == rung)
        .map(|store| store.holds);
    match holds {
        Some(StoreHolds::Goods) => GOODS_WORD,
        _ => FOOD_WORD,
    }
}

/// The proposal one tribe makes now: the first ranked candidate whose key is not deferred.
fn proposal_for(
    world: &mut World,
    id: TribeId,
    deferred: &BTreeMap<String, u64>,
) -> Option<TribeProposalState> {
    let tribe = world.resource::<TribeRegistry>().get(id).cloned()?;
    if tribe.levy == LevyCeiling::None {
        return None;
    }
    let members = resident_members(world, &tribe.members);
    if !builds_are_full(world, &tribe, &members) {
        return None;
    }
    let candidate = candidates(world, id)
        .into_iter()
        .find(|candidate| !deferred.contains_key(&candidate.key))?;
    Some(TribeProposalState {
        text: candidate.text,
        title: candidate.title,
        purpose: candidate.purpose,
        key: candidate.key,
        kind: candidate.kind.to_string(),
        tile_x: candidate.tile.x,
        tile_y: candidate.tile.y,
        for_band: candidate.for_band,
    })
}

/// **THE PASS**: re-derive every tribe's proposal, drop the deferrals whose time is up and the state of
/// tribes that no longer exist. Run after `advance_tribe_levy` (it reads the fresh levy) and after every
/// command that changes the works or the ceiling.
pub fn refresh_tribe_proposals(world: &mut World) {
    refresh_tribe_proposals_for(world, None);
}

/// [`refresh_tribe_proposals`] for the tribes of the named peoples alone (`None` is every people);
/// the turn's own pass runs for all.
pub fn refresh_tribe_proposals_for(
    world: &mut World,
    only: Option<&std::collections::BTreeSet<FactionId>>,
) {
    let tick = world.resource::<SimulationTick>().0;
    let all: Vec<(TribeId, FactionId)> = world
        .resource::<TribeRegistry>()
        .iter()
        .map(|tribe| (tribe.id, tribe.faction))
        .collect();
    world
        .resource_mut::<TribeProposalBook>()
        .tribes
        .retain(|id, _| all.iter().any(|(tribe, _)| tribe == id));
    let ids = all
        .into_iter()
        .filter(|(_, faction)| only.is_none_or(|peoples| peoples.contains(faction)))
        .map(|(id, _)| id);
    for id in ids {
        let mut deferred = world
            .resource::<TribeProposalBook>()
            .tribes
            .get(&id)
            .map(|state| state.deferred.clone())
            .unwrap_or_default();
        deferred.retain(|_, until| *until > tick);
        let current = proposal_for(world, id, &deferred);
        let mut book = world.resource_mut::<TribeProposalBook>();
        let state = book.tribes.entry(id).or_default();
        state.deferred = deferred;
        state.current = current;
    }
}

/// The Population-chain system: see the module documentation.
pub fn advance_tribe_proposals(world: &mut World) {
    refresh_tribe_proposals(world);
}

/// **`tribe_proposal <faction> <band> approve <key>`**: re-derive the candidates, match the key against the
/// tribe's current proposal and add each of its works through `tribe_levy::tribe_work` at the default
/// priority, exactly as the player's `tribe_work` would.
pub fn approve_tribe_proposal(
    world: &mut World,
    faction: FactionId,
    band: BandId,
    key: &str,
) -> Result<String, TribeRefusal> {
    let id = tribe_of_band(world, faction, band)?;
    let on_offer = world
        .resource::<TribeProposalBook>()
        .current(id)
        .is_some_and(|current| current.key == key);
    let candidate = if on_offer {
        candidates(world, id)
            .into_iter()
            .find(|candidate| candidate.key == key)
    } else {
        None
    };
    let Some(candidate) = candidate else {
        return refuse(NO_SUCH_PROPOSAL, "The tribe leader is not proposing that.");
    };
    for work in &candidate.works {
        tribe_work(
            world,
            faction,
            band,
            work.branch.as_str(),
            work.tile,
            Some(&work.rung.wire_key()),
            None,
        )?;
    }
    let name = world
        .resource::<TribeRegistry>()
        .get(id)
        .map(|tribe| tribe.name.clone())
        .unwrap_or_default();
    refresh_tribe_proposals(world);
    Ok(format!("The {name} agrees to {}.", candidate.action))
}

/// **`tribe_proposal <faction> <band> defer <key>`**: hide that proposal for
/// `labor.band_orders.proposal_not_now_turns` turns.
pub fn defer_tribe_proposal(
    world: &mut World,
    faction: FactionId,
    band: BandId,
    key: &str,
) -> Result<String, TribeRefusal> {
    let id = tribe_of_band(world, faction, band)?;
    let tick = world.resource::<SimulationTick>().0;
    let turns = u64::from(
        world
            .resource::<LaborConfigHandle>()
            .get()
            .band_orders
            .proposal_not_now_turns,
    );
    world
        .resource_mut::<TribeProposalBook>()
        .tribes
        .entry(id)
        .or_default()
        .deferred
        .insert(key.to_string(), tick + turns);
    let name = world
        .resource::<TribeRegistry>()
        .get(id)
        .map(|tribe| tribe.name.clone())
        .unwrap_or_default();
    refresh_tribe_proposals(world);
    Ok(format!("The {name} puts that off for now."))
}
