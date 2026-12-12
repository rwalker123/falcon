//! **The order of battle** - a people's army as a tree of units (`docs/plan_battles.md`, "rival
//! bands"; `.claude/rules/core_sim/battles.md` -> "The order of battle").
//!
//! The tree is `SimState`: [`OrderOfBattle`] rides the checkpoint and the save, and holds no `Entity`
//! (a band is named by its [`BandId`]). It is **kept in step with the bands** by [`OrderOfBattle::sync`]
//! (the `sync_order_of_battle` system, and every command that changes bands or units):
//!
//! - a faction with a resident band has one [`UnitKind::Army`] root; each of its bands has one
//!   [`UnitKind::Band`] unit under the root and one [`UnitKind::Home`] unit under that;
//! - the player drafts [`UnitKind::Drafted`] units out of a band's warriors.
//!
//! **Nothing derivable is stored**: a unit's level, its warriors (a Home unit holds what the Drafted
//! units leave), its resolved name and its effective orders are all functions of the tree.

pub mod march;
pub mod orders;
pub mod requested;
pub mod sighting;
pub mod system;
pub mod victory;

use std::collections::BTreeMap;

use bevy::prelude::Resource;
use serde::{Deserialize, Serialize};

use crate::army_config::ArmyConfig;
use crate::battle::{FrontOrder, Pursuit};
use crate::combat_config::BattleConfig;
use crate::components::BandId;
use crate::orders::FactionId;

pub use system::{sync_order_of_battle, sync_order_of_battle_world, ArmyNames};

/// A unit's identity. Never `0`, so a zero on the wire reads as "no unit".
#[derive(
    Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize, Default,
)]
pub struct UnitId(pub u64);

/// The first id [`OrderOfBattle::mint`] hands out.
const FIRST_UNIT_ID: u64 = 1;

/// What a unit is.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
pub enum UnitKind {
    /// A faction's root; holds no band.
    Army,
    /// A resident band's warriors, under the root.
    Band,
    /// The band's home guard, under its Band unit: the warriors not drafted.
    Home,
    /// A unit the player drafted out of the band's warriors.
    Drafted,
}

/// **A whole set of orders** - the unit follows these or an ancestor's, never a mix.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct UnitOrders {
    /// Share of the unit's fighters on defence, `0..=1`.
    pub defence_share: f32,
    pub front: FrontOrder,
    pub pursue: Pursuit,
}

impl UnitOrders {
    /// The orders the root gives when nobody has set any: the levers and the enums' defaults.
    pub fn opening(battle: &BattleConfig) -> Self {
        Self {
            defence_share: battle.opening_defence_share,
            front: FrontOrder::default(),
            pursue: Pursuit::default(),
        }
    }
}

/// **One unit of an army.**
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Unit {
    pub id: UnitId,
    pub faction: FactionId,
    pub parent: Option<UnitId>,
    pub kind: UnitKind,
    pub band: Option<BandId>,
    /// The player's name for it; `None` = the derived one ([`OrderOfBattle::unit_name`]).
    pub name: Option<String>,
    pub leader: String,
    /// What a [`UnitKind::Drafted`] unit holds itself; read through [`OrderOfBattle::warriors_of`]
    /// for every kind.
    pub warriors: u32,
    pub orders: Option<UnitOrders>,
    /// The player's overrides, per item id; the default is not stored.
    pub requested: BTreeMap<String, u32>,
    /// **Away**: the unit has been sent against another band (`army::march`). Its warriors left the
    /// band as an expedition party (`ExpeditionMission::Attack`), so they are in no band's Warrior row
    /// until they come home. `None` = at home.
    pub march: Option<UnitMarch>,
    /// **A sally**: a Drafted unit made when a Home unit was sent at a sighted army
    /// (`unit_attack`), carrying the home guard's whole strength. When its party folds home its
    /// warriors go back to the Warrior row and the unit is removed, so the home guard is whole again.
    pub sally: bool,
    /// **Strength when last mustered** (a Drafted unit: what it was drafted or resized to; a sally:
    /// the home guard it carried). The OOB readout's "of N". Home/Band units read their live counts.
    pub full_strength: u32,
    /// The last battle this unit fought in (its own group's ledger), for the OOB readout.
    pub last_battle: Option<LastBattle>,
}

/// What a unit's group lost in the last battle it fought in.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct LastBattle {
    pub turn: u64,
    /// Whole warriors killed over the battle.
    pub fallen: u32,
}

/// Where an away unit is in its march. Mirrors the party's [`crate::ExpeditionPhase`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum MarchPhase {
    /// Walking to the target band.
    Marching,
    /// Standing within `war.assault_radius` of the target; the battle between peoples opens from here.
    Arrived,
    /// Walking home.
    Returning,
    /// **Halted at the gates**: within `war.standoff_radius` of the target camp, waiting out
    /// `war.standoff_turns` before the battle opens. `since_turn` is the turn it halted. Not a
    /// holding phase: the party re-reads the camp every turn and follows it if it moves.
    AtGates { since_turn: u64 },
    /// In the battle at the target's camp (`battle::resolve_battles` opened it): the party stays put.
    Engaged,
    /// The camp fell to this unit and the party stands at it, waiting for the order that settles
    /// the victory; `since_turn` is the turn the camp fell.
    AwaitingVictory { since_turn: u64 },
    /// In a battle in the open with a unit of another people: the party stays put. `returning` is
    /// whether the unit was walking home when it met them (a winner resumes that walk, else it
    /// resumes marching on its target).
    Meeting { returning: bool },
}

impl MarchPhase {
    /// Whether the party is held at the target's camp by a battle or its aftermath: it neither
    /// steps nor re-reports `Arrived`.
    pub fn is_holding(self) -> bool {
        matches!(
            self,
            MarchPhase::Engaged | MarchPhase::AwaitingVictory { .. } | MarchPhase::Meeting { .. }
        )
    }

    /// The wire word of the unit's status while away.
    pub fn as_str(self) -> &'static str {
        match self {
            MarchPhase::Marching => "marching",
            MarchPhase::Arrived => "arrived",
            MarchPhase::AtGates { .. } => "at_gates",
            MarchPhase::Returning => "returning",
            MarchPhase::Engaged | MarchPhase::Meeting { .. } => "engaged",
            MarchPhase::AwaitingVictory { .. } => "awaiting_victory",
        }
    }
}

/// **What an away unit is sent at**: a rival band's camp, or another people's army it sighted.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum MarchTarget {
    /// A band, by durable id; the party walks to the camp's current tile.
    Band(BandId),
    /// Another people's away unit, chased at its CURRENT tile each turn (`army::sighting`).
    Army { faction: FactionId, unit: UnitId },
    /// Another people's recon party (a scout party following an army), chased at its CURRENT tile
    /// each turn. `party` is the party's durable `BandId`.
    Recon { faction: FactionId, party: BandId },
}

impl MarchTarget {
    /// The band this march is against, when it is against one.
    pub fn band(self) -> Option<BandId> {
        match self {
            MarchTarget::Band(band) => Some(band),
            MarchTarget::Army { .. } | MarchTarget::Recon { .. } => None,
        }
    }

    /// The enemy unit this march chases, when it chases one.
    pub fn army_unit(self) -> Option<UnitId> {
        match self {
            MarchTarget::Army { unit, .. } => Some(unit),
            MarchTarget::Band(_) | MarchTarget::Recon { .. } => None,
        }
    }

    /// The recon party this march chases, when it chases one.
    pub fn recon_party(self) -> Option<BandId> {
        match self {
            MarchTarget::Recon { party, .. } => Some(party),
            _ => None,
        }
    }
}

/// **What an away unit is doing.** The party that carries it is found by its mission
/// (`ExpeditionMission::Attack { unit, .. }`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct UnitMarch {
    pub target: MarchTarget,
    /// The target's name as the sender knew it at launch.
    pub target_name: String,
    pub phase: MarchPhase,
}

impl Unit {
    /// Whether the unit is away from its band.
    pub fn is_away(&self) -> bool {
        self.march.is_some()
    }
}

/// **Every army in the world** and the counters that name them.
#[derive(Resource, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct OrderOfBattle {
    pub next_id: u64,
    pub units: BTreeMap<UnitId, Unit>,
    /// Each faction's naming-ladder id (`army_config.json`), fixed when its root first appears:
    /// its start archetype's, or its parent people's for a breakaway.
    pub ladders: BTreeMap<FactionId, String>,
}

impl OrderOfBattle {
    /// Hand out the next unit id.
    pub fn mint(&mut self) -> UnitId {
        let id = self.next_id.max(FIRST_UNIT_ID);
        self.next_id = id + 1;
        UnitId(id)
    }

    pub fn get(&self, id: UnitId) -> Option<&Unit> {
        self.units.get(&id)
    }

    /// The units whose parent is `id`, in id order.
    pub fn children(&self, id: UnitId) -> Vec<UnitId> {
        self.units
            .values()
            .filter(|unit| unit.parent == Some(id))
            .map(|unit| unit.id)
            .collect()
    }

    /// The faction's root unit.
    pub fn root_of(&self, faction: FactionId) -> Option<UnitId> {
        self.units
            .values()
            .find(|unit| unit.kind == UnitKind::Army && unit.faction == faction)
            .map(|unit| unit.id)
    }

    /// The band's unit of `kind` (`Band` or `Home`).
    pub fn band_unit(&self, band: BandId, kind: UnitKind) -> Option<UnitId> {
        self.units
            .values()
            .find(|unit| unit.kind == kind && unit.band == Some(band))
            .map(|unit| unit.id)
    }

    /// The band's Drafted units, in id order.
    pub fn drafted_of(&self, band: BandId) -> Vec<UnitId> {
        self.units
            .values()
            .filter(|unit| unit.kind == UnitKind::Drafted && unit.band == Some(band))
            .map(|unit| unit.id)
            .collect()
    }

    /// The band's Drafted units that are at home, in id order.
    pub fn drafted_home_of(&self, band: BandId) -> Vec<UnitId> {
        self.drafted_of(band)
            .into_iter()
            .filter(|id| self.units.get(id).is_some_and(|unit| !unit.is_away()))
            .collect()
    }

    /// What the band's Drafted units **at home** hold between them; an away unit's warriors are not
    /// in the band.
    pub fn drafted_total(&self, band: BandId) -> u32 {
        self.drafted_home_of(band)
            .iter()
            .filter_map(|id| self.units.get(id))
            .map(|unit| unit.warriors)
            .sum()
    }

    /// **A unit's level, derived**: a leaf is `0`, a parent is one more than its deepest child.
    pub fn level_of(&self, id: UnitId) -> u32 {
        self.children(id)
            .into_iter()
            .map(|child| self.level_of(child) + 1)
            .max()
            .unwrap_or(0)
    }

    /// **A unit's warriors, derived.** A Drafted unit's own men plus every unit under it; the Home
    /// unit holds the band's warriors less what its Drafted units hold (never below 0); a Band unit
    /// or a root is the sum of its children. `band_warriors` is the Warrior row's count per band.
    pub fn warriors_of(&self, id: UnitId, band_warriors: &BTreeMap<BandId, u32>) -> u32 {
        let Some(unit) = self.units.get(&id) else {
            return 0;
        };
        let below: u32 = self
            .children(id)
            .into_iter()
            .map(|child| self.warriors_of(child, band_warriors))
            .sum();
        match unit.kind {
            UnitKind::Drafted => unit.warriors + below,
            UnitKind::Home => unit
                .band
                .map(|band| self.home_warriors(band, band_warriors))
                .unwrap_or(0),
            UnitKind::Army | UnitKind::Band => below,
        }
    }

    /// What the band's Home unit holds: the Warrior row's count less the Drafted units' men.
    pub fn home_warriors(&self, band: BandId, band_warriors: &BTreeMap<BandId, u32>) -> u32 {
        band_warriors
            .get(&band)
            .copied()
            .unwrap_or(0)
            .saturating_sub(self.drafted_total(band))
    }

    /// **The orders a unit acts on and whose they are**: its own set, else the nearest ancestor's;
    /// at the root with none, the levers. The source is the unit whose set it is (the root for the
    /// levers).
    pub fn effective_orders(&self, id: UnitId, battle: &BattleConfig) -> (UnitOrders, UnitId) {
        let mut at = id;
        loop {
            let Some(unit) = self.units.get(&at) else {
                return (UnitOrders::opening(battle), id);
            };
            if let Some(orders) = unit.orders {
                return (orders, at);
            }
            match unit.parent {
                Some(parent) => at = parent,
                None => return (UnitOrders::opening(battle), at),
            }
        }
    }

    /// **A people born at runtime names its units on its parent's ladder.** A parent whose root has
    /// not appeared yet leaves the child to its archetype's.
    pub fn inherit_ladder(&mut self, child: FactionId, parent: FactionId) {
        if let Some(ladder) = self.ladders.get(&parent).cloned() {
            self.ladders.entry(child).or_insert(ladder);
        }
    }

    /// **The Home unit's effective orders for a band** - what a battle at its camp musters with.
    pub fn home_orders(&self, band: BandId, battle: &BattleConfig) -> UnitOrders {
        self.band_unit(band, UnitKind::Home)
            .map(|id| self.effective_orders(id, battle).0)
            .unwrap_or_else(|| UnitOrders::opening(battle))
    }

    /// Whether `ancestor` is `id` or lies above it.
    pub fn is_within(&self, id: UnitId, ancestor: UnitId) -> bool {
        let mut at = Some(id);
        while let Some(current) = at {
            if current == ancestor {
                return true;
            }
            at = self.units.get(&current).and_then(|unit| unit.parent);
        }
        false
    }

    /// **A unit's resolved name**: the player's, else the derived one (`ArmyNames` carries the words).
    pub fn unit_name(&self, id: UnitId, names: &ArmyNames) -> String {
        let Some(unit) = self.units.get(&id) else {
            return String::new();
        };
        if unit.kind != UnitKind::Home {
            if let Some(name) = &unit.name {
                return name.clone();
            }
        }
        let word = self.level_word(id, names.config);
        match unit.kind {
            UnitKind::Army => format!("{word} of {}", names.faction_name(unit.faction)),
            UnitKind::Band => format!(
                "{} {word}",
                unit.band
                    .map_or_else(String::new, |band| names.band_name(band))
            ),
            UnitKind::Home => names.config.home_unit_name.clone(),
            UnitKind::Drafted => {
                let earlier = self
                    .units
                    .values()
                    .filter(|other| {
                        other.kind == UnitKind::Drafted
                            && other.parent == unit.parent
                            && other.id < unit.id
                    })
                    .count();
                format!("{} {word}", ordinal(earlier as u32 + 1))
            }
        }
    }

    /// The naming-ladder word for a unit's level, off its faction's ladder.
    pub fn level_word<'a>(&self, id: UnitId, config: &'a ArmyConfig) -> &'a str {
        let Some(unit) = self.units.get(&id) else {
            return "";
        };
        let ladder = self.ladders.get(&unit.faction).map_or("", String::as_str);
        config.level_word(ladder, self.level_of(id))
    }
}

/// `1` -> `1st`, `2` -> `2nd`, `11` -> `11th`.
pub fn ordinal(n: u32) -> String {
    let suffix = match (n % 100, n % 10) {
        (11..=13, _) => "th",
        (_, 1) => "st",
        (_, 2) => "nd",
        (_, 3) => "rd",
        _ => "th",
    };
    format!("{n}{suffix}")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ordinals_read_naturally() {
        assert_eq!(ordinal(1), "1st");
        assert_eq!(ordinal(2), "2nd");
        assert_eq!(ordinal(3), "3rd");
        assert_eq!(ordinal(4), "4th");
        assert_eq!(ordinal(11), "11th");
        assert_eq!(ordinal(12), "12th");
        assert_eq!(ordinal(21), "21st");
    }
}
