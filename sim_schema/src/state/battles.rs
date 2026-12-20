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
    /// The block's standing-weighted mean tiredness, `0` fresh to `1`.
    #[serde(default)]
    pub tiredness: f32,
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
    /// `"strike_hard"` or `"wear_down"`.
    #[serde(default)]
    pub front_order: String,
    /// The group's standing-weighted mean tiredness, `0` fresh to `1`.
    #[serde(default)]
    pub tiredness: f32,
    /// The group's skill level (`0` for a pack).
    #[serde(default)]
    pub skill: f32,
    /// `"raw"`, `"trained"`, `"seasoned"` or `"veteran"`.
    #[serde(default)]
    pub skill_tier: String,
    /// The unit that fights as this group (`0` = none).
    #[serde(default)]
    pub unit_id: u64,
    /// The unit's own resolved name (empty for an army or militia group).
    #[serde(default)]
    pub unit_name: String,
    /// The unit's people (`0` for an army or militia group; read with `unit_id != 0`).
    #[serde(default)]
    pub unit_faction: u32,
    /// The group's standing soldiers' Strength (skill excluded). Appended last.
    #[serde(default)]
    pub strength: u32,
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
    /// The camp's side was caught unready when the battle opened.
    #[serde(default)]
    pub surprised_defence: bool,
    /// The attacking side was caught unready when the battle opened.
    #[serde(default)]
    pub surprised_attack: bool,
    /// `"pack"` or `"unit"`.
    #[serde(default)]
    pub attacker_kind: String,
    /// The attacking unit's people (meaningful when `has_attacker_faction`).
    #[serde(default)]
    pub attacker_faction: u32,
    #[serde(default)]
    pub has_attacker_faction: bool,
    /// The attacking unit's id (`0` for a pack).
    #[serde(default)]
    pub attacker_unit: u64,
    /// The unit's resolved name, or the pack's species display.
    #[serde(default)]
    pub attacker_name: String,
    /// `"camp"` or `"field"` (a battle in the open: `camp` reads `0`).
    #[serde(default)]
    pub site_kind: String,
    /// The hex of a field battle (`0, 0` for a camp battle).
    #[serde(default)]
    pub field_x: u32,
    #[serde(default)]
    pub field_y: u32,
    /// Every round of the battle, oldest first, each stamped with its turn, for the replay. An
    /// earlier row may hold fewer groups than a later one (groups are only appended). Appended last.
    #[serde(default)]
    pub round_log: Vec<BattleRoundState>,
    /// The camp's hidden people killed over the battle's life (whole, cumulative; `0` on a field battle).
    #[serde(default)]
    pub hidden_killed: f32,
    /// The camp's hidden people wounded over the battle's life.
    #[serde(default)]
    pub hidden_wounded: f32,
    /// The camp band's people (meaningful when `has_camp_faction`; a field battle has none).
    #[serde(default)]
    pub camp_faction: u32,
    #[serde(default)]
    pub has_camp_faction: bool,
    /// The camp band's name (empty for a field battle).
    #[serde(default)]
    pub camp_name: String,
    /// The camp band's tile (`0, 0` for a field battle, whose hex is `field_x` / `field_y`).
    #[serde(default)]
    pub camp_x: u32,
    #[serde(default)]
    pub camp_y: u32,
    /// A pack's one animal ("grey wolf"), from the species' fauna config; empty for a unit attacker.
    #[serde(default)]
    pub attacker_animal: String,
    /// A pack's animals ("grey wolves"), from the species' fauna config; empty for a unit attacker.
    #[serde(default)]
    pub attacker_animals: String,
}

/// **One round of a battle**: its number (cumulative across turns) and every group's ledger after it, in `groups` order.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BattleRoundState {
    pub round: u32,
    pub groups: Vec<BattleRoundGroupState>,
    /// The battle's hidden dead, cumulative after this round.
    pub hidden_killed: f32,
    /// The battle's hidden wounded, cumulative after this round.
    pub hidden_wounded: f32,
    /// The turn the round was fought on, the clock `started_turn` uses.
    #[serde(default)]
    pub turn: u64,
}

/// One group's ledger after a round.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BattleRoundGroupState {
    pub standing: f32,
    pub killed: f32,
    pub wounded: f32,
    pub broken: bool,
}
