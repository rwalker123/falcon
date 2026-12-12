//! The order of battle: the viewer's own army as a tree of units (`docs/plan_battles.md`, "rival
//! bands").
//!
//! **Viewer-scoped**: a frame carries the viewer's own faction's units only, in unit-id order.

use serde::{Deserialize, Serialize};

/// **One item row of a unit's Equipment tab.** `requested` is what the unit asks for (`is_default`
/// says whether it is the stance default or a player override); `has` is what it holds.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct UnitItemState {
    pub item: String,
    pub requested: u32,
    pub is_default: bool,
    pub has: u32,
}

/// **One unit of the viewer's own army.**
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct UnitState {
    pub id: u64,
    /// The unit above this one; `0` for the army's root.
    pub parent: u64,
    /// `"army"`, `"band"`, `"home"` or `"drafted"`.
    pub kind: String,
    /// `0` for a leaf, else one more than the deepest unit below.
    pub level: u32,
    /// The faction's naming-ladder word for the level.
    pub level_word: String,
    /// The resolved name: the player's, else the derived one.
    pub name: String,
    pub leader: String,
    /// The resident band's id (meaningful when `has_band`).
    pub band: u64,
    pub has_band: bool,
    pub warriors: u32,
    /// The unit holds its own orders (else it follows `orders_from`).
    pub own_orders: bool,
    /// The unit whose orders apply (this unit's id when `own_orders`).
    pub orders_from: u64,
    pub defence_share: f32,
    /// `"strike_hard"` or `"wear_down"`.
    pub front_order: String,
    pub pursue: bool,
    pub requested: Vec<UnitItemState>,
    /// `"home"`, `"marching"`, `"arrived"` or `"returning"`.
    pub status: String,
    /// The band the unit is sent against; `0` when at home.
    pub target_band: u64,
    pub target_name: String,
    /// Turns of food the unit holds at its people's upkeep (`0` at home).
    pub food_turns: f32,
    /// Whether an away unit holds any food (`false` at home).
    pub in_supply: bool,
    /// The battle the unit is in (`0` = none).
    #[serde(default)]
    pub battle: u64,
    /// `1` steady .. `0` at its break point; `1` out of battle.
    #[serde(default)]
    pub morale: f32,
    /// Its group's mean tiredness (`0` out of battle).
    #[serde(default)]
    pub fatigue: f32,
    /// Its group broke.
    #[serde(default)]
    pub routed: bool,
    /// The enemy unit an away unit is chasing (`unit_attack`); `0` for a band target or at home.
    /// `target_name` then holds that army's name. Appended last.
    #[serde(default)]
    pub target_unit: u64,
    /// The hex the unit stands on: its party's tile while away, its band's camp tile at home
    /// (`0, 0` for the army root, which has no band). Appended last.
    #[serde(default)]
    pub x: u32,
    #[serde(default)]
    pub y: u32,
    /// Strength when last mustered (drafted: its size; the home guard: the band's warrior setting).
    #[serde(default)]
    pub full_strength: u32,
    /// Warriors of the unit's last battle killed over it (`0` before any).
    #[serde(default)]
    pub fallen_last_battle: u32,
    /// The turn of the unit's last battle (`0` before any; see `has_battle`).
    #[serde(default)]
    pub last_battle_turn: u64,
    /// Whether the unit has fought a battle (`last_battle_turn` may be turn 0).
    #[serde(default)]
    pub has_battle: bool,
    /// The loss share at which the unit's group breaks, from its defence/attack mix.
    #[serde(default)]
    pub break_point: f32,
    /// Warriors of the unit out of the fight while they heal. Appended last.
    #[serde(default)]
    pub wounded: u32,
}

/// **One of the viewer's camps held by an enemy unit** awaiting its victory order.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, Default)]
pub struct OccupationState {
    pub band: u64,
    pub band_name: String,
    pub faction: u32,
    pub unit: u64,
    pub unit_name: String,
    pub people_name: String,
    pub since_turn: u64,
    /// The turn the unit raids by itself.
    pub decide_by_turn: u64,
}

/// **One army of another people the viewer's people has sighted** (`army::sighting`). Viewer-scoped:
/// the viewer's own people's sighted set only. Appended to `ArmySection`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct SightedArmyState {
    /// The enemy unit's id.
    pub unit: u64,
    /// The enemy unit's people.
    pub faction: u32,
    /// The unit's resolved name.
    pub unit_name: String,
    /// The people's name.
    pub people_name: String,
    pub x: u32,
    pub y: u32,
    /// Its warriors, as the viewer sees them.
    pub size: u32,
    /// The turn it entered the viewer's sighting.
    pub first_seen_turn: u64,
    /// The unit's level index (as `UnitState.level`). Appended.
    #[serde(default)]
    pub level: u32,
    /// Its people's naming-ladder word for that level (as `UnitState.level_word`).
    #[serde(default)]
    pub level_word: String,
    /// Its status word (as `UnitState.status`).
    #[serde(default)]
    pub status: String,
    /// The hex it stood on last turn (equal to `x`/`y` if it did not move).
    #[serde(default)]
    pub prev_x: u32,
    #[serde(default)]
    pub prev_y: u32,
    /// In sight now; `false` is a last-seen entry at its last known hex, never a target.
    #[serde(default)]
    pub in_sight: bool,
    /// The turn it was last in sight.
    #[serde(default)]
    pub last_seen_turn: u64,
    /// The viewer's camp it is closing on (`toward_band_name` empty = not closing).
    #[serde(default)]
    pub toward_band: u64,
    #[serde(default)]
    pub toward_band_name: String,
    /// Hexes from the army to that camp.
    #[serde(default)]
    pub hexes_away: u32,
    /// Turns to reach it at the army's march pace.
    #[serde(default)]
    pub turns_to_reach: u32,
    /// What was sighted: `"army"` or `"scouts"` (a recon party).
    #[serde(default)]
    pub kind: String,
}
