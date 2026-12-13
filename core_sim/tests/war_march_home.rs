//! **A party sent home by a fight walks home on the very next turn** (#977), driven on the real
//! schedule through the shipped `war_playtest` scenario: the rival's war party marches on the
//! player's camp, a battle settles, and the party must step toward its home band on the next
//! movement step, then fold home.

mod common;

use bevy::prelude::*;
use common::war_playtest::load_world;
use core_sim::army::march::{apply_war_party, find_party};
use core_sim::army::{MarchPhase, OrderOfBattle, UnitId};
use core_sim::battle::{BattleOutcome, Battles};
use core_sim::grid_utils::hex_distance_wrapped;
use core_sim::{
    run_turn, BandId, FactionId, PopulationCohort, ResidentBand, SimulationConfig, Tile,
};

const FILE: &str = include_str!("../scenarios/war_playtest.json");
const PLAYER: FactionId = FactionId(0);
const RIVAL: FactionId = FactionId(1);
/// A bound on the turns the march, the fight and the walk home may take.
const MAX_TURNS: u32 = 30;
/// Militia the rival's war party is made of, for a fight it is likely to lose.
const SMALL_PARTY: u32 = 2;
/// Militia for a fight both sides are likely to break in.
const FULL_PARTY: u32 = 8;

struct War {
    app: App,
    unit: UnitId,
    rival_home: Entity,
}

fn war(count: u32) -> War {
    let mut app = load_world(FILE);
    let mut ids = (None, None, None);
    {
        let mut q = app
            .world
            .query_filtered::<(Entity, &BandId, &PopulationCohort), With<ResidentBand>>();
        for (entity, id, cohort) in q.iter(&app.world) {
            if cohort.faction == PLAYER {
                ids.0 = Some(*id);
            }
            if cohort.faction == RIVAL {
                ids.1 = Some(*id);
                ids.2 = Some(entity);
            }
        }
    }
    let (human, rival, rival_home) = (ids.0.unwrap(), ids.1.unwrap(), ids.2.unwrap());
    let unit = apply_war_party(&mut app.world, RIVAL, rival.0, count, human.0, None)
        .expect("the war party goes out")
        .unit;
    War {
        app,
        unit,
        rival_home,
    }
}

impl War {
    fn tile(&self, entity: Entity) -> UVec2 {
        let tile = self
            .app
            .world
            .get::<PopulationCohort>(entity)
            .unwrap()
            .current_tile;
        self.app.world.get::<Tile>(tile).unwrap().position
    }

    fn hexes(&self, a: UVec2, b: UVec2) -> u32 {
        let sim = self.app.world.resource::<SimulationConfig>();
        hex_distance_wrapped(a, b, sim.grid_size.x, sim.map_topology.wrap_horizontal)
    }

    /// Hexes from the party to its home band, `None` once it has folded away.
    fn distance_home(&mut self) -> Option<u32> {
        let party = find_party(&mut self.app.world, self.unit)?;
        Some(self.hexes(self.tile(party), self.tile(self.rival_home)))
    }

    fn phase(&self) -> Option<MarchPhase> {
        self.app
            .world
            .resource::<OrderOfBattle>()
            .units
            .get(&self.unit)
            .and_then(|u| u.march.as_ref())
            .map(|m| m.phase)
    }

    /// The outcome of the battle the unit fought, once settled.
    fn outcome(&self) -> Option<BattleOutcome> {
        self.app
            .world
            .resource::<Battles>()
            .by_id
            .values()
            .find_map(|b| b.outcome)
    }

    /// Run turns until the turn a battle settles and sends the unit home; returns the outcome and
    /// the party's distance from home at that frame.
    fn until_sent_home(&mut self) -> (BattleOutcome, u32) {
        for _ in 0..MAX_TURNS {
            run_turn(&mut self.app);
            if let (Some(outcome), Some(MarchPhase::Returning)) = (self.outcome(), self.phase()) {
                let d = self.distance_home().expect("the party is still out");
                return (outcome, d);
            }
        }
        panic!("no battle sent the unit home");
    }

    /// The turn after the fight: the party is strictly nearer its home band (or already folded in).
    fn assert_steps_home(&mut self, at_fight: u32) {
        run_turn(&mut self.app);
        // A party already folded in has nothing left to be nearer.
        if let Some(now) = self.distance_home() {
            assert!(
                now < at_fight,
                "the turn after the fight the party is {now} hexes from home, was {at_fight}"
            );
        }
    }

    /// Keep walking: every turn is nearer than the last until the party folds into its band.
    fn assert_folds(&mut self, mut last: u32) {
        for _ in 0..MAX_TURNS {
            run_turn(&mut self.app);
            match self.distance_home() {
                Some(now) => {
                    assert!(now < last, "stalled at {now} hexes from home");
                    last = now;
                }
                None => {
                    run_turn(&mut self.app);
                    assert!(self.phase().is_none(), "the unit reads home again");
                    return;
                }
            }
        }
        panic!("the party never folded home");
    }
}

#[test]
fn a_party_from_a_fight_both_sides_broke_in_steps_home_at_once() {
    let mut war = war(FULL_PARTY);
    let (outcome, at_fight) = war.until_sent_home();

    assert_eq!(outcome, BattleOutcome::Spared);
    assert!(at_fight > 0);
    war.assert_steps_home(at_fight);
    war.assert_folds(at_fight);
}

#[test]
fn a_party_that_broke_attacking_steps_home_at_once() {
    let mut war = war(SMALL_PARTY);
    let (outcome, at_fight) = war.until_sent_home();

    assert_eq!(outcome, BattleOutcome::CampHeld);
    assert!(at_fight > 0);
    war.assert_steps_home(at_fight);
    war.assert_folds(at_fight);
}
