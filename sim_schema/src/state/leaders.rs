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
    pub civic_experience: f32,
    pub military_experience: f32,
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
}
