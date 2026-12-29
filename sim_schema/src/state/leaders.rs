//! The viewer's people's leaders: one pool, and the posts they hold.
//!
//! **Viewer-scoped**: a frame carries the viewer's own people only, in leader-id order.

use serde::{Deserialize, Serialize};

/// `LeaderState::home_kind`.
pub const LEADER_HOME_BAND: u8 = 1;
pub const LEADER_HOME_TRIBE: u8 = 2;
pub const LEADER_HOME_CITY: u8 = 3;
pub const LEADER_HOME_UNIT: u8 = 4;

/// `LeaderState::post_kind`: waiting in the pool, leading a band, leading a tribe.
pub const LEADER_POST_POOL: u8 = 0;
pub const LEADER_POST_BAND: u8 = 1;
pub const LEADER_POST_TRIBE: u8 = 2;
pub const LEADER_POST_UNIT: u8 = 3;

/// **One kind of a leader's experience.**
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct LeaderExperienceState {
    pub specialty: String,
    pub specialty_word: String,
    pub points: f32,
    /// This leader's own work help for the kind, away from and at home; `0` for military.
    pub help: f32,
    pub help_at_home: f32,
}

/// **One configured leader statistic.**
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct LeaderStatisticDef {
    pub id: String,
    pub name: String,
    pub description: String,
}

/// **A leader's standing in one statistic.**
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct LeaderStatisticState {
    pub id: String,
    /// `0` to `1` of a full bar.
    pub fill: f32,
}

/// **What a leader gives away from home as the leader of a unit.**
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct LeaderArmyState {
    /// The general help, added to attack and defence.
    pub help: f32,
    pub attacking: f32,
    pub defending: f32,
    pub hold: f32,
    /// Whole hexes added to their headquarters' command range, and whole units it handles more.
    pub range_hexes: u32,
    pub units: u32,
}

/// **One leader of the viewer's own people.**
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct LeaderState {
    pub id: u64,
    pub name: String,
    pub specialty: String,
    /// How the specialty is said ("Civic Leader").
    pub specialty_word: String,
    /// Total experience across specialties.
    pub experience: f32,
    /// The kinds with points above `0`, in kind order.
    pub experience_by_kind: Vec<LeaderExperienceState>,
    /// `LEADER_HOME_*`.
    pub home_kind: u8,
    pub home_id: u64,
    pub home_name: String,
    /// `LEADER_POST_*`.
    pub post_kind: u8,
    pub post_id: u64,
    pub post_name: String,
    pub earned_turn: u64,
    /// The turn the post was taken; `0` in the pool.
    pub since_turn: u64,
    /// The stage of life: `young_adult`, `middle_aged` or `old`.
    pub stage: String,
    /// One row per configured statistic for a Military Leader and anyone with deeds, else empty.
    pub statistics: Vec<LeaderStatisticState>,
    pub army: LeaderArmyState,
}
