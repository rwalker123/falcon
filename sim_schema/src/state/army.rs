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

/// One leader's help to a unit, the unit's own leader or one above it.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct UnitHelperState {
    pub unit: u64,
    pub leader_id: u64,
    pub percent: f32,
    /// `"in"`, `"fading"` or `"out"`.
    pub reach: String,
}

/// **One unit of the viewer's own army.**
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct UnitState {
    pub id: u64,
    /// The unit above this one; `0` for the army's root.
    pub parent: u64,
    /// `"root"`, `"guard"`, `"unit"`, `"squad"` or `"war_party"`.
    pub kind: String,
    /// `0` for a leaf, else one more than the deepest unit below.
    pub level: u32,
    /// The faction's naming-ladder word for the level.
    pub level_word: String,
    /// The resolved name: the player's, else the derived one.
    pub name: String,
    pub leader: String,
    /// The band a Squad lives at / a war party is drawn from (meaningful when `has_home_band`).
    pub home_band: u64,
    pub has_home_band: bool,
    /// The unit's actual soldiers, aggregated over everything below it.
    pub warriors: u32,
    /// The unit's want (what the levy is asked for), aggregated the same way.
    #[serde(default)]
    pub soldiers_want: u32,
    /// The tribe a guard serves (meaningful when `has_tribe`).
    #[serde(default)]
    pub tribe: u64,
    #[serde(default)]
    pub has_tribe: bool,
    /// The guard's government word (empty on every other unit).
    #[serde(default)]
    pub government: String,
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
    /// Warriors of the unit's last battle killed over it (`0` before any).
    #[serde(default)]
    pub fallen_last_battle: u32,
    /// The turn of the unit's last battle (`0` before any; see `has_battle`).
    #[serde(default)]
    pub last_battle_turn: u64,
    /// The tick the unit's current (or latest) trip away began (`0` = never left); kept once home.
    #[serde(default)]
    pub left_home_turn: u64,
    /// The source the unit marches on or holds (`kind` 0 = none).
    #[serde(default)]
    pub target_source: crate::state::warn_off::WarnSourceState,
    /// The people whose crew is scattered at `target_source` (valid when `has_target_source_faction`).
    #[serde(default)]
    pub target_source_faction: u32,
    #[serde(default)]
    pub has_target_source_faction: bool,
    /// Whether `unit_source raze` would be accepted now.
    #[serde(default)]
    pub can_raze: bool,
    /// Whether `unit_source take` would be accepted now.
    #[serde(default)]
    pub can_take: bool,
    /// The band `unit_source take` defaults to (`0` = none).
    #[serde(default)]
    pub take_band: u64,
    /// Whether the unit has fought a battle (`last_battle_turn` may be turn 0).
    #[serde(default)]
    pub has_battle: bool,
    /// The loss share at which the unit's group breaks, from its defence/attack mix.
    #[serde(default)]
    pub break_point: f32,
    /// Warriors of the unit out of the fight while they heal. Appended last.
    #[serde(default)]
    pub wounded: u32,
    /// Warriors the unit fielded going into its last battle, before casualties (`0` before any).
    #[serde(default)]
    pub strength_last_battle: u32,
    /// Strength on the roll (wounded included, armed best-first, skill not counted). Appended.
    #[serde(default)]
    pub strength: u32,
    /// Share of the Strength it could field today, `0..=1`. Appended.
    #[serde(default)]
    pub readiness: f32,
    /// `"fresh"`, `"worn"` or `"battered"`. Appended.
    #[serde(default)]
    pub readiness_word: String,
    /// In a battle and morale under `war.near_breaking_morale`. Appended.
    #[serde(default)]
    pub near_breaking: bool,
    /// The band the unit's soldiers stand at (`has_station`). Appended last.
    #[serde(default)]
    pub station_band: u64,
    /// The band the unit is walking to (`0` = not walking). Appended last.
    #[serde(default)]
    pub walking_to: u64,
    /// Turns until the walk ends (`0` = not walking). Appended last.
    #[serde(default)]
    pub walk_turns_left: u32,
    /// Whether `station_band` is set (band id `0` is real). Appended last.
    #[serde(default)]
    pub has_station: bool,
    /// The unit is gathering first: the hex (`muster_x`, `muster_y`) it marches to and waits at.
    /// Appended last.
    pub has_muster: bool,
    pub muster_x: u32,
    pub muster_y: u32,
    /// Units of its muster group (same hex, same target) standing on the hex now, and the group's size.
    pub muster_in: u32,
    pub muster_of: u32,
    // The unit's leader, what he gives, and its headquarters (#956). Appended last.
    #[serde(default)]
    pub leader_id: u64,
    /// Military points banked toward the unit's next leader, and that leader's price.
    #[serde(default)]
    pub leader_points: f32,
    #[serde(default)]
    pub leader_price: f32,
    /// What leaders add to its attack and defence now, in percent (soldier units).
    #[serde(default)]
    pub help_percent: f32,
    /// A soldier unit's leaders, its own first; a headquarters' leaders above it, `percent` 0.
    #[serde(default)]
    pub helpers: Vec<UnitHelperState>,
    /// Its leader died in the battle it is in.
    #[serde(default)]
    pub shaken: bool,
    #[serde(default)]
    pub has_headquarters: bool,
    #[serde(default)]
    pub hq_people: u32,
    #[serde(default)]
    pub hq_want: u32,
    #[serde(default)]
    pub hq_x: u32,
    #[serde(default)]
    pub hq_y: u32,
    #[serde(default)]
    pub hq_goal_kind: String,
    #[serde(default)]
    pub hq_goal_band: u64,
    #[serde(default)]
    pub hq_goal_unit: u64,
    #[serde(default)]
    pub hq_goal_x: u32,
    #[serde(default)]
    pub hq_goal_y: u32,
    #[serde(default)]
    pub hq_turns_left: u32,
    /// Command range in hexes of word travel, and the medium's word.
    #[serde(default)]
    pub command_range: u32,
    #[serde(default)]
    pub command_medium: String,
    /// An enemy is in sight close by and nothing guards the headquarters; `hq_enemy_distance` then.
    #[serde(default)]
    pub hq_exposed: bool,
    #[serde(default)]
    pub hq_enemy_distance: u32,
    /// Its leader died in the post and nobody has taken it since.
    #[serde(default)]
    pub lost_leader: bool,
    /// An enemy in sight is near its headquarters, `hq_enemy_distance` hexes away, guarded or not.
    #[serde(default)]
    pub hq_enemy_near: bool,
    /// The units directly under its headquarters that have soldiers, and how many its leader
    /// handles; both `0` for a unit with no headquarters.
    #[serde(default)]
    pub hq_units: u32,
    #[serde(default)]
    pub hq_units_limit: u32,
}

/// **One walk between two member bands of a tribe**: the turns a unit takes to go from `from_band`
/// to `to_band`. Viewer-scoped; rides `ArmySection`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, Default)]
pub struct StationWalkState {
    pub from_band: u64,
    pub to_band: u64,
    /// `0` = the unit arrives at once.
    pub turns: u32,
}

/// **One walk from one of the viewer's units to a sighted army in sight now**: the turns `unit` takes
/// to reach `enemy_unit`'s present tile (an estimate: the army moves). Viewer-scoped; rides
/// `ArmySection`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, Default)]
pub struct AttackWalkState {
    /// The viewer's own soldier-holding unit (level 0, not in a battle).
    pub unit: u64,
    /// The sighted army's unit id, the one `unit_attack` takes.
    pub enemy_unit: u64,
    /// `0` = the unit stands on the army's hex.
    pub turns: u32,
}

/// **One muster point of the viewer's people**: a hex it named to gather units at. Viewer-scoped;
/// rides `ArmySection`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, Default)]
pub struct MusterPointState {
    /// Faction-unique, never reused, never 0.
    pub id: u32,
    pub name: String,
    pub x: u32,
    pub y: u32,
    /// Whether the send bar starts on this point.
    pub is_default: bool,
}

/// **One walk from one of the viewer's units to one of its muster points**, in turns (`0` = the
/// unit stands on the hex). Viewer-scoped; rides `ArmySection`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, Default)]
pub struct MusterWalkState {
    pub unit: u64,
    pub point: u32,
    pub turns: u32,
}

/// **What the viewer's people has learned of unit sizes** and how far it is from the next.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, Default)]
pub struct ArmyLearningState {
    /// The biggest unit size learned (a ladder index; `0` = Squad only).
    pub learned_level: u32,
    pub learned_word: String,
    /// The word of the size learned next (empty at the top of the ladder).
    pub next_word: String,
    pub battles_fought: u32,
    /// Battles until the next size (`0` at the top).
    pub battles_to_next: u32,
    /// The largest size (a ladder index) a tribe's guard grows to. Appended last.
    #[serde(default)]
    pub guard_cap_tribe: u32,
    /// The largest size (a ladder index) a city's guard grows to. Appended last.
    #[serde(default)]
    pub guard_cap_city: u32,
    /// The viewer's people's naming ladder, every word in level order. Appended last.
    #[serde(default)]
    pub ladder: Vec<String>,
    /// Battles your people fight to learn each next size (`army_config.json` `battles_per_size`).
    pub battles_per_size: u32,
    /// Tiles a weapons read reaches (`war.intel_weapons_tiles`). Appended last.
    #[serde(default)]
    pub intel_weapons_tiles: u32,
    /// Tiles a wounded read reaches (`war.intel_wounded_tiles`). Appended last.
    #[serde(default)]
    pub intel_wounded_tiles: u32,
    /// Readiness at and above which a force reads "fresh" (`war.readiness_fresh_at`). Appended last.
    #[serde(default)]
    pub readiness_fresh_at: f32,
    /// Readiness at and above which a force reads "worn" (`war.readiness_worn_at`). Appended last.
    #[serde(default)]
    pub readiness_worn_at: f32,
    /// Morale under which a unit in a battle is flagged near breaking (`war.near_breaking_morale`). Appended last.
    #[serde(default)]
    pub near_breaking_morale: f32,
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
    /// The count range the viewer's people publishes of its size (the true count lies inside; equal
    /// at full certainty). The exact size is never on the wire.
    #[serde(default)]
    pub size_low: u32,
    #[serde(default)]
    pub size_high: u32,
    /// How well the viewer's people knows it, `0..=1`.
    #[serde(default)]
    pub certainty: f32,
    /// The weapons last read (valid when `has_weapons`) and the turn they were read.
    #[serde(default)]
    pub weapons: Vec<SightedWeaponState>,
    #[serde(default)]
    pub has_weapons: bool,
    #[serde(default)]
    pub weapons_seen_turn: u64,
    /// Its wounded last read (valid when `has_wounded`) and the turn.
    #[serde(default)]
    pub wounded: u32,
    #[serde(default)]
    pub has_wounded: bool,
    #[serde(default)]
    pub wounded_seen_turn: u64,
    /// Sweeps a recon party of the viewer's has followed it.
    #[serde(default)]
    pub followed_turns: u32,
    /// Its stance (defence share), valid when `has_stance`.
    #[serde(default)]
    pub has_stance: bool,
    #[serde(default)]
    pub defence_share: f32,
    /// Its front order word (as `UnitState.front_order`), valid when `has_front`.
    #[serde(default)]
    pub has_front: bool,
    #[serde(default)]
    pub front_order: String,
    /// Whether it pursues a broken group, valid when `has_pursue`.
    #[serde(default)]
    pub has_pursue: bool,
    #[serde(default)]
    pub pursue: bool,
    /// The turn its orders were last read.
    #[serde(default)]
    pub orders_seen_turn: u64,
    /// The Strength range learned from the weapons seen, valid when `has_strength`. Appended.
    #[serde(default)]
    pub has_strength: bool,
    #[serde(default)]
    pub strength_low: u32,
    #[serde(default)]
    pub strength_high: u32,
    /// Readiness read from right beside it, valid when `has_readiness`, with its word and mean tiredness.
    #[serde(default)]
    pub has_readiness: bool,
    #[serde(default)]
    pub readiness: f32,
    #[serde(default)]
    pub readiness_word: String,
    #[serde(default)]
    pub fatigue: f32,
    /// Made out at `war.intel_units_certainty`: `chain` is published (nearest leader first). Appended.
    #[serde(default)]
    pub made_out: bool,
    #[serde(default)]
    pub chain: Vec<SightedLeaderState>,
}

/// **One leader above a sighted army's unit** in its chain of command.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct SightedLeaderState {
    pub unit: u64,
    pub name: String,
    pub level: u32,
    pub level_word: String,
}

/// **One weapon item a sighted army was read to hold.**
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct SightedWeaponState {
    /// The equipment item id.
    pub item: String,
    /// Its display name.
    pub name: String,
    pub count: u32,
}
