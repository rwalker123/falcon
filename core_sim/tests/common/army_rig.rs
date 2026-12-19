//! **A people with a guard, for tests that need a Squad at home.** A Squad exists only inside a
//! tribe's guard, so a test that sends "a unit from home" founds a two-band tribe first: the helper
//! splits a small kin band off the parent, gives the parent a leader, founds the tribe through the
//! scenario seam (`found_scenario_tribe`) and syncs the order of battle, which makes the guard
//! (a size-0 guard is itself the Squad) with the larger band as its home.

use std::collections::BTreeSet;

use bevy::prelude::*;
use core_sim::army::orders::apply_unit_resize;
use core_sim::army::{sync_order_of_battle_world, OrderOfBattle, UnitId, UnitKind};
use core_sim::{
    found_scenario_tribe, split_band_from_parent, BandId, BandLeader, BandLeadership, FactionId,
    LaborAllocation, LaborAssignment, LaborTarget, LeaderKind, PopulationCohort, SettleConfig,
    SourcePriority, TribeId,
};

/// Workers the kin band is founded with: few, so the parent stays the tribe's largest band.
const KIN_FOUNDERS: u32 = 2;

/// A Warrior row of `n` actual soldiers on a band, replacing any row it had.
pub fn set_soldiers(world: &mut World, band: Entity, n: u32) {
    let mut allocation = world.get_mut::<LaborAllocation>(band).unwrap();
    allocation
        .assignments
        .retain(|row| row.target != LaborTarget::Warrior);
    allocation.assignments.push(LaborAssignment {
        party: None,
        muster_crew: 0,
        planned_crew: 0,
        scouting_range: 0,
        scouting_reach: 0,
        for_tribe: None,
        scouting_stretch: 1.0,
        max_workers: Some(n),
        staffing: Default::default(),
        target: LaborTarget::Warrior,
        workers: n,
        kit: None,
        priority: SourcePriority::default(),
    });
}

/// Found a two-band tribe of `faction` around `parent` (it splits a kin band off) and return its id.
pub fn found_tribe(world: &mut World, faction: FactionId, parent: Entity, at: UVec2) -> TribeId {
    let parent_id = *world.get::<BandId>(parent).unwrap();
    let settle = SettleConfig {
        min_founding_workers: 1,
        parent_min_workers: 0,
    };
    let kin = split_band_from_parent(world, parent, KIN_FOUNDERS, &settle)
        .expect("the parent splits a kin band");
    if let Some(mut leadership) = world.get_mut::<BandLeadership>(parent) {
        leadership.leader = Some(BandLeader {
            name: "Orrin".to_owned(),
            kind: LeaderKind::Chief,
            since_turn: 0,
        });
    }
    let members: BTreeSet<BandId> = [parent_id, kin.band].into_iter().collect();
    let tribe = found_scenario_tribe(world, faction, &members, at).expect("the tribe is founded");
    sync_order_of_battle_world(world);
    tribe
}

/// The Squad a faction's guard is (a size-0 guard), with `soldiers` asked of it and `soldiers`
/// actually standing on its home band's Warrior row.
pub fn raise_squad(world: &mut World, faction: FactionId, soldiers: u32) -> UnitId {
    sync_order_of_battle_world(world);
    let (squad, home) = {
        let oob = world.resource::<OrderOfBattle>();
        let squad = oob
            .units
            .values()
            .find(|u| u.faction == faction && u.kind == UnitKind::Guard && u.holds_soldiers())
            .expect("the faction's guard");
        (squad.id, squad.band.expect("a home band"))
    };
    apply_unit_resize(world, faction, squad.0, soldiers).expect("the Squad is resized");
    let mut query = world.query::<(Entity, &BandId, &PopulationCohort)>();
    let band = query
        .iter(world)
        .find(|(_, id, _)| **id == home)
        .map(|(entity, _, _)| entity)
        .expect("the home band");
    set_soldiers(world, band, soldiers);
    squad
}

/// Working hands of a watcher's camp: it only has to stand somewhere and see.
const WATCHER_WORKERS: u32 = 5;

/// **A camp of another people set down at `at`** (split off `parent`), so that people's sight is a
/// real vision source the turn's sweep keeps lit - a mark written into the ledger by hand is cleared
/// by the next turn's sweep before a battle can read it.
pub fn plant_camp_of(app: &mut App, parent: Entity, people: FactionId, at: UVec2) {
    let settle = SettleConfig {
        min_founding_workers: 1,
        parent_min_workers: 0,
    };
    let split = split_band_from_parent(&mut app.world, parent, WATCHER_WORKERS, &settle)
        .expect("the parent band can split");
    let tile = app
        .world
        .resource::<core_sim::TileRegistry>()
        .index(at.x, at.y)
        .expect("a tile on the map");
    let mut query = app.world.query::<(&BandId, &mut PopulationCohort)>();
    let (_, mut cohort) = query
        .iter_mut(&mut app.world)
        .find(|(id, _)| **id == split.band)
        .expect("the new camp");
    cohort.faction = people;
    cohort.current_tile = tile;
    cohort.home = tile;
    sync_order_of_battle_world(&mut app.world);
}
