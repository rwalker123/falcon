//! **A tribe on paper, for a test that asks only "does this people have one?"** (#844). Who may talk
//! about a place or make a treaty is `has_tribe`, a tribe or a city of that people in the registries; a
//! test of a gate on it needs the registry row and nothing a real tribe earns over turns (points
//! banks, a guard, works). The row is inserted as the scenario seam leaves a founded one, and a turn
//! of `advance_tribes` dissolves it again, so a test gives it just before the call it exercises.

use bevy::prelude::World;
use core_sim::city::{CityLeader, CityLeaderKind};
use core_sim::{
    BandId, City, CityId, CityRegistry, FactionId, LeaderId, LevyCeiling, Tribe, TribeId,
    TribeLeader, TribeLeaderKind, TribeRegistry,
};

/// Give `faction` a city of the one ward `band` with no tribe behind it, as a lone chiefed band founds.
pub fn give_lone_city(world: &mut World, faction: FactionId, band: BandId) {
    world.resource_mut::<CityRegistry>().insert(City {
        id: CityId(STUB_CITY_ID + u64::from(faction.0)),
        faction,
        name: format!("stub city {}", faction.0),
        seat: band,
        tribe: None,
        wards: std::iter::once(band).collect(),
        ward_tiles: Default::default(),
        ward_people: Default::default(),
        mayor: CityLeader {
            id: STUB_LEADER,
            name: "Stub".to_string(),
            kind: CityLeaderKind::Mayor,
            since_turn: 0,
            band,
        },
        since_turn: 0,
        failing_turns: 0,
        stage: 0,
        short_of: 0,
        focus: Default::default(),
    });
}

/// A leader the registry does not hold: the stub is a government on paper.
const STUB_LEADER: LeaderId = LeaderId(900);

/// The city's own id: `0` is the wire's "in no city".
const STUB_CITY_ID: u64 = 900;

/// The tribe's own id: `0` is the wire's "in no tribe".
const STUB_TRIBE_ID: u64 = 900;

/// Give `faction` a tribe of one band `band`, unless it has one already. Returns whether it was added.
pub fn give_tribe(world: &mut World, faction: FactionId, band: BandId) -> bool {
    let mut registry = world.resource_mut::<TribeRegistry>();
    if registry.has_tribe(faction) {
        return false;
    }
    let id = TribeId(STUB_TRIBE_ID + u64::from(faction.0));
    registry.insert(Tribe {
        id,
        faction,
        name: format!("stub tribe {}", faction.0),
        members: std::iter::once(band).collect(),
        seat: band,
        leader: TribeLeader {
            id: STUB_LEADER,
            name: "Stub".to_string(),
            kind: TribeLeaderKind::ParamountChief,
            since_turn: 0,
            acting: false,
        },
        practice: 0.0,
        leaders_earned: 0,
        banks: Default::default(),
        civic_help: 0.0,
        since_turn: 0,
        works: Vec::new(),
        levy: LevyCeiling::default(),
        scouting_range: 0,
        carriers: Vec::new(),
    });
    true
}
