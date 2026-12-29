//! **How fast a party goes** — its [`Traveller`], its pace, the pursuit comparison and the record of
//! the turn's walks (`.claude/rules/core_sim/travel.md`). The path and the walk itself are
//! [`crate::travel`]'s.

use std::collections::BTreeMap;

use sim_runtime::TerrainTags;

use bevy::{
    math::UVec2,
    prelude::{Entity, Resource, World},
};

use crate::{
    components::{
        BandEquipment, Expedition, ExpeditionMission, PopulationCohort, ShipmentTerms, Tile,
    },
    equipment_config::{EquipmentConfig, EquipmentConfigHandle},
    grid_utils::hex_distance_wrapped,
    movement_config::{MovementConfig, MovementConfigHandle, TRAVEL_UNITS_PER_HEX},
    orders::FactionId,
    travel::{Goal, Ground, PathOutcome, TravelGrounds, Traveller, WalkedHex},
};

/// What a player is told when there is no way to where a party was sent.
pub const NO_WAY_THROUGH: &str = "There is no way through to there.";
/// The `reason=` token of a feed line or refusal that says [`NO_WAY_THROUGH`].
pub const NO_WAY_REASON: &str = "no_way_through";

/// What is moving.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Mover {
    /// People on foot, at [`MovementTuning::people_on_foot`].
    People,
    /// A beast, at its species' own `speed` (hexes a turn).
    Beast { speed: f32 },
}

/// The map a distance is measured on.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MovementGrid {
    pub width: u32,
    pub wrap: bool,
}

/// [`group_pace`] of the party standing on `entity`, read off a bare world.
pub fn party_pace(world: &World, entity: Entity) -> u32 {
    let movement = world.resource::<MovementConfigHandle>().get();
    let equipment = world.resource::<EquipmentConfigHandle>().get();
    group_pace(
        traveller_for(world.get::<Expedition>(entity)),
        &movement,
        &equipment,
        world
            .get::<Expedition>(entity)
            .and_then(|_| world.get::<BandEquipment>(entity)),
        world
            .get::<PopulationCohort>(entity)
            .map_or(0, PopulationCohort::work_pool),
    )
}

/// **Whether a mover standing on `at` counts as at `target`**: on it, or on land beside it when
/// nobody can stand on it (water, or closed to the class `ground` was built for).
pub fn at_target(ground: &Ground, at: UVec2, target: UVec2) -> bool {
    let shape = ground.shape();
    let grid = MovementGrid {
        width: shape.width,
        wrap: shape.wrap,
    };
    counts_as_at(
        grid,
        at,
        target,
        ground.is_water(target) || ground.is_closed(target),
        ground.is_water(at),
    )
}

/// [`at_target`] for a fighting party, read off the two tiles by a system that holds no ground.
pub fn at_target_tiles(
    movement: &MovementConfig,
    grid: MovementGrid,
    at: &Tile,
    target: &Tile,
) -> bool {
    let mode = Traveller::FightingParty.class().mode(movement);
    let water = |tile: &Tile| tile.terrain_tags.contains(TerrainTags::WATER);
    counts_as_at(
        grid,
        at.position,
        target.position,
        water(target) || mode.closes(target.terrain, target.terrain_tags),
        water(at),
    )
}

fn counts_as_at(
    grid: MovementGrid,
    at: UVec2,
    target: UVec2,
    nobody_stands_on_target: bool,
    at_water: bool,
) -> bool {
    at == target
        || (nobody_stands_on_target
            && !at_water
            && hex_distance_wrapped(at, target, grid.width, grid.wrap) == 1)
}

/// [`at_target`] for a holder of `&World`.
pub fn at_target_in(
    world: &World,
    faction: FactionId,
    traveller: Traveller,
    at: UVec2,
    target: UVec2,
) -> bool {
    at_target(
        &TravelGrounds::in_world(world).ground(faction, traveller.class()),
        at,
        target,
    )
}

/// Whether `faction` KNOWS there is no way from `from` to `goal`: the order is refused. Ground it
/// has not seen counts as open, so an order onto it is taken. A hex the player picked is
/// [`Goal::Hex`]; a thing to get to is [`Goal::Reach`].
pub fn known_sealed(
    world: &World,
    faction: FactionId,
    traveller: Traveller,
    from: UVec2,
    goal: Goal,
) -> bool {
    matches!(
        TravelGrounds::in_world(world)
            .path(faction, traveller.class(), from, goal)
            .as_ref(),
        PathOutcome::NoWayThrough { .. }
    )
}

/// The pace a pursuit compares against: `movement_config.json` -> `pace.on_foot`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MovementTuning {
    /// Travel time people on foot gain each turn.
    pub people_on_foot: u32,
}

impl MovementTuning {
    pub fn from_config(config: &MovementConfig) -> Self {
        Self {
            people_on_foot: Traveller::Band.pace(config),
        }
    }
}

/// Hexes a turn as travel time.
fn pace_units(hexes_per_turn: f32) -> u32 {
    (hexes_per_turn.max(0.0) * TRAVEL_UNITS_PER_HEX as f32).round() as u32
}

/// A group of movers goes at its slowest member's pace; an empty one does not move.
fn slowest(group: &[Mover], tuning: MovementTuning) -> u32 {
    group
        .iter()
        .map(|mover| match *mover {
            Mover::People => tuning.people_on_foot,
            Mover::Beast { speed } => pace_units(speed),
        })
        .min()
        .unwrap_or(0)
}

/// **Whether `chaser` gets to a fleeing `quarry`** - the chasing group must be faster than the
/// fleeing one, each at its slowest member's pace on open ground. The one comparison a pursuit
/// makes, so that a faster fleeing side is simply never caught.
pub fn outpaces(chaser: &[Mover], quarry: &[Mover], tuning: MovementTuning) -> bool {
    slowest(chaser, tuning) > slowest(quarry, tuning)
}

/// **What a mover is**, from what it was sent to do. `None` is a band on the move. This is the one
/// mapping from a party to its pace and to what ground is open to it.
pub fn traveller_for(expedition: Option<&Expedition>) -> Traveller {
    let Some(expedition) = expedition else {
        return Traveller::Band;
    };
    match &expedition.mission {
        ExpeditionMission::Attack { .. } => Traveller::FightingParty,
        ExpeditionMission::Scout => Traveller::Scout,
        ExpeditionMission::Trade {
            terms: ShipmentTerms::Envoy { .. },
            ..
        }
        | ExpeditionMission::Station { .. } => Traveller::Envoy,
        ExpeditionMission::Trade { .. } => Traveller::Trader,
    }
}

/// **The pace a party of `members` goes at**: the slowest member's. A member whose issued gear
/// carries a `pace` travels at it, every other at the traveller's own.
pub fn group_pace(
    traveller: Traveller,
    movement: &MovementConfig,
    equipment: &EquipmentConfig,
    issued: Option<&BandEquipment>,
    members: u32,
) -> u32 {
    let own = traveller.pace(movement);
    let mut geared: Option<u32> = None;
    let mut holders = 0u32;
    for (item, batches) in issued.into_iter().flat_map(BandEquipment::batches) {
        let Some(definition) = equipment.item(item) else {
            continue;
        };
        let Some(pace) = definition.pace else {
            continue;
        };
        let held: u32 = batches.iter().map(|batch| batch.count).sum();
        if held == 0 {
            continue;
        }
        holders = holders.saturating_add(held.saturating_mul(definition.workers_per_unit));
        geared = Some(geared.map_or(pace_units(pace), |slow| slow.min(pace_units(pace))));
    }
    match geared {
        None => own,
        Some(geared) if holders >= members => geared,
        Some(geared) => geared.min(own),
    }
}

/// One party's walk this turn.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Walked {
    pub start: UVec2,
    /// The hexes entered, in order.
    pub hexes: Vec<WalkedHex>,
    /// The travel time the party gained this turn, which [`WalkedHex::at`] is a share of.
    pub pace: u32,
    /// The walk ended with no way through: the party stands as near as it can get.
    pub blocked: bool,
}

impl Walked {
    /// The start and every hex entered, in order.
    pub fn tiles(&self) -> Vec<UVec2> {
        std::iter::once(self.start)
            .chain(self.hexes.iter().map(|hex| hex.tile))
            .collect()
    }
}

/// **The walks of this turn**, by party: written by `advance_band_movement` (which clears it first)
/// and the march, read by the contact replay, the recon skirmish and the sight sweep. Rewritten
/// every turn and never saved.
#[derive(Resource, Debug, Clone, Default)]
pub struct TurnWalks(pub BTreeMap<Entity, Walked>);
