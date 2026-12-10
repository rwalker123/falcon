//! Battle state: the fights at the viewer's camps and the Warrior card's muster readout
//! (`docs/plan_battles.md`).
//!
//! **Viewer-scoped**: a frame carries battles at the viewer's own bands only. A settled battle rides
//! the frame of the turn it ended on and is gone the next.

use serde::{Deserialize, Serialize};

/// **One row of the Warrior card's toe** - how many fighters of one stance hold one weapon, priced as a
/// battle would price them. `item` is empty for bare hands.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BattleToeRowState {
    /// `"defence"` or `"attack"`.
    pub stance: String,
    pub item: String,
    pub count: f32,
    pub attack: f32,
    pub defense: f32,
}

/// One block of a group's fighters: one weapon at one tier in one stance.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BattleContingentState {
    pub weapon: String,
    pub tier: String,
    pub stance: String,
    pub standing: f32,
    pub attack: f32,
    pub defense: f32,
}

/// **One side's group in a battle.**
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BattleGroupState {
    /// `"army"`, `"militia"` or `"pack"`.
    pub kind: String,
    pub start_count: f32,
    pub standing: f32,
    pub killed: f32,
    pub wounded: f32,
    pub broken: bool,
    /// `"hold"`, `"regroup"` or `"retreat"`.
    pub order: String,
    /// Whether the group chases a broken enemy it can outpace.
    pub pursue: bool,
    pub contingents: Vec<BattleContingentState>,
    /// The loss share of `start_count` at which the group breaks (the engine's own figure).
    #[serde(default)]
    pub break_point: f32,
}

/// **One battle at one of the viewer's camps.**
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BattleState {
    pub id: u64,
    /// The camp's `BandId`.
    pub camp: u64,
    /// The attacking herd's id.
    pub attacker: String,
    /// The attacker's species name (empty if the herd is no longer on the map).
    pub species: String,
    pub started_turn: u64,
    pub rounds_fought: u32,
    /// Empty while the fighting goes on, else `"camp_held"`, `"camp_taken"` or `"spared"`.
    pub outcome: String,
    pub groups: Vec<BattleGroupState>,
}
