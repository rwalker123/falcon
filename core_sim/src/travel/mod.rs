//! **Travel time**: what a hex costs to enter, the one path search over it, and a turn's walk
//! (`docs/plan_terrain_movement.md`; rationale in `.claude/rules/core_sim/travel.md`).
//!
//! All time is whole thousandths of an open-ground hex ([`TRAVEL_UNITS_PER_HEX`]).

mod cache;
mod ground;
mod search;
mod walk;

use bevy::prelude::UVec2;

use crate::movement_config::{MovementConfig, TravelMode};

pub use crate::movement_config::TRAVEL_UNITS_PER_HEX;
pub(crate) use cache::Sources;
pub use cache::{PathSource, Travel, TravelGrounds, WorldTravel};
pub use ground::{Ground, MapShape, RoadFact, TileFacts};
pub use search::{find_path, flood, hexes_within, FieldHex, Goal, PathOutcome, TravelField};
pub use walk::{turns_for, walk_one_turn, TravelProgress, TurnWalk, WalkOutcome, WalkedHex};

/// The quickest way found: the hexes to enter in order (the start hex is **not** in `tiles`), the
/// time from the start at which each is reached, and the whole time (`0` for a mover already there).
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct TravelPath {
    pub tiles: Vec<UVec2>,
    pub reached_at: Vec<u32>,
    pub total: u32,
}

/// What a mover is and was sent to do. The class that decides what is open to it comes from this
/// and never from its head-count.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Traveller {
    Scout,
    WorkParty,
    Trader,
    Envoy,
    Runner,
    /// A whole band on the move.
    Band,
    /// A party or army sent to fight.
    FightingParty,
    /// A unit posted to a station.
    StationedUnit,
}

/// Who may cross what. A [`Ground`] is built for one class.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum TravelClass {
    SmallParty,
    Everyone,
}

impl TravelClass {
    /// How this class travels. Both go on foot and are closed to the same hexes.
    pub(crate) fn mode(self, config: &MovementConfig) -> &TravelMode {
        match self {
            Self::SmallParty | Self::Everyone => &config.modes.foot,
        }
    }
}

impl Traveller {
    pub fn class(self) -> TravelClass {
        match self {
            Self::Scout | Self::WorkParty | Self::Trader | Self::Envoy | Self::Runner => {
                TravelClass::SmallParty
            }
            Self::Band | Self::FightingParty | Self::StationedUnit => TravelClass::Everyone,
        }
    }

    /// Travel time this mover gains each turn.
    pub fn pace(self, config: &MovementConfig) -> u32 {
        match self {
            Self::Scout => config.pace.scouts,
            _ => config.pace.on_foot,
        }
    }
}

#[cfg(test)]
mod tests;
