//! **The order of battle** - a people's full-time soldiers as a tree of units
//! (`docs/plan_battles.md`, "Governments raise soldiers"; `.claude/rules/core_sim/battles.md` ->
//! "The order of battle").
//!
//! The tree is `SimState`: [`OrderOfBattle`] rides the checkpoint and the save, and holds no `Entity`
//! (a band is named by its [`BandId`], a tribe by its [`TribeId`]). It is **kept in step with the
//! tribes** by [`OrderOfBattle::sync`] (the `sync_order_of_battle` system, and every command that
//! changes units):
//!
//! - a faction with a resident band has one [`UnitKind::Root`], the people's box;
//! - each tribe has one [`UnitKind::Guard`] under the root, a city's guard being its tribe's;
//! - a [`UnitKind::Squad`] (or a guard of size 0) is the only unit holding soldiers, homed at one band;
//! - a [`UnitKind::WarParty`] is a temporary unit a band's militia raids with, under the root.
//!
//! A unit's **size** (`level`) is stored: a child is always one below its parent.

pub mod headquarters;
pub mod march;
pub mod muster;
pub mod orders;
pub mod pack_sighting;
pub mod requested;
pub mod sighting;
pub mod station;
pub mod system;
pub mod victory;

use std::collections::BTreeMap;

use bevy::math::UVec2;
use bevy::prelude::Resource;
use serde::{Deserialize, Serialize};

use crate::army_config::ArmyConfig;
use crate::battle::{FrontOrder, Pursuit};
use crate::combat_config::BattleConfig;
use crate::components::BandId;
use crate::orders::FactionId;
use crate::tribe::TribeId;

pub use headquarters::{Headquarters, HeadquartersGoal};
pub use station::StationPlan;
pub use system::{sync_order_of_battle, sync_order_of_battle_world, ArmyNames};

/// A unit's identity. Never `0`, so a zero on the wire reads as "no unit".
#[derive(
    Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize, Default,
)]
pub struct UnitId(pub u64);

/// The first id [`OrderOfBattle::mint`] hands out.
const FIRST_UNIT_ID: u64 = 1;

/// The wire word of a tribe's government.
pub const GOVERNMENT_TRIBE: &str = "tribe";
/// The wire word of a city's government.
pub const GOVERNMENT_CITY: &str = "city";

/// What a unit is.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
pub enum UnitKind {
    /// A faction's root: the people's box. Holds no soldiers and is no unit size.
    Root,
    /// **A tribe's (or city's) guard**, one under the root. Its size is `level`; at size 0 it is
    /// itself the one Squad and holds soldiers.
    Guard,
    /// A unit above Squad size inside a guard.
    Unit,
    /// A Squad inside a guard: the only unit that holds soldiers (besides a size-0 guard).
    Squad,
    /// **A war party**: workers drawn from a band's militia to raid; temporary, under the root,
    /// and removed when it folds home.
    WarParty,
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
    /// **The unit's size**, an index into its people's naming ladder (`0` = Squad). Stored: a child
    /// is always `parent.level - 1`.
    pub level: u8,
    /// The home band: where a Squad (or a size-0 guard) lives, eats, defends and marches out from;
    /// a war party's band. `None` for every other unit.
    pub band: Option<BandId>,
    /// The tribe a guard serves; `None` for every other unit.
    pub tribe: Option<TribeId>,
    /// A guard's derived name (`<tribe> Guard` / `<city> City Guard`), refreshed by every sync.
    pub title: String,
    /// Whether the guard serves a city (else a tribe), refreshed by every sync.
    pub city: bool,
    /// The player's name for it; `None` = the derived one ([`OrderOfBattle::unit_name`]).
    pub name: Option<String>,
    /// What the player set: a Squad's **want** (its soldiers asked of the levy), a war party's
    /// head count asked for. `0` on every unit that holds no soldiers.
    pub warriors: u32,
    /// The heads in the unit's party while it is away (kept in step by the war system).
    pub sent: u32,
    pub orders: Option<UnitOrders>,
    /// The player's overrides, per item id; the default is not stored.
    pub requested: BTreeMap<String, u32>,
    /// **Away**: the unit has been sent against another band (`army::march`). Its soldiers left the
    /// band as an expedition party (`ExpeditionMission::Attack`).
    pub march: Option<UnitMarch>,
    /// The last battle this unit fought in (its own group's ledger), for the OOB readout.
    pub last_battle: Option<LastBattle>,
    /// The tick the unit's current (or latest) trip away began: stamped when `march` is set, the
    /// earliest non-home state (assembling or mustering included), and kept once it is home. `0` =
    /// never left. A battle was fought on this trip when `last_battle.turn >= left_home_turn`.
    pub left_home_turn: u64,
    /// **Where it stands** when that is not its home band: the band whose camp it defends. `None` =
    /// at home. Only a unit that holds soldiers carries one. While a walk is under way this is
    /// where the unit stood before it set out.
    pub station: Option<BandId>,
    /// **A walk to a new station** under way; the unit defends no camp until it lands.
    pub station_walk: Option<StationWalk>,
    /// **The headquarters of a unit above Squad size**, from the moment it exists; `None` for every
    /// unit that holds soldiers itself, the root and a war party.
    pub headquarters: Option<Headquarters>,
    /// Military points banked toward this unit's next leader (`battle::aftermath`).
    pub military_points: f64,
    /// What the unit did to earn them, by side; goes wherever `military_points` goes.
    pub deeds: crate::leaders::Deeds,
    /// Military leaders this unit has raised; prices the next.
    pub military_leaders: u32,
    /// Soldiers of an away Squad left on its band's levy row when it set out (its wounded), until
    /// the levy next restates the row: they are not headquarters people.
    pub left_behind: u32,
    /// Its leader died in the post and nobody has taken it since.
    pub lost_leader: bool,
}

/// **A unit on its way to a new station**: the band whose camp it set out from, the band it is
/// walking to and where it has got to.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct StationWalk {
    pub from: BandId,
    pub to: BandId,
    /// The hex it stands on.
    pub at: UVec2,
    /// The travel time and remembered closed hexes of the walk.
    pub progress: crate::travel::TravelProgress,
    /// The turn it last walked, so a turn moves it once.
    pub moved_turn: Option<u64>,
}

/// What a unit's group lost in the last battle it fought in.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct LastBattle {
    pub turn: u64,
    /// Whole warriors killed over the battle.
    pub fallen: u32,
    /// Whole warriors the group fielded going in (its `start_count`), before any casualties.
    pub strength: u32,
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
    /// **Assembling in its own camp**: a unit is raised, outfitted and fed in camp for its first
    /// turn before it sets out (`war::ASSEMBLING_TURNS`). `since_turn` is the tick it was raised.
    /// The party stands on its home camp's tile and nothing moves it; its people may see it
    /// there (`army_sighted`, status `assembling`). Not a holding phase: it is not in a battle.
    Assembling { since_turn: u64 },
    /// **Holding a source** (`docs/plan_warn_off.md` §3): the unit stands ON the source it scattered
    /// a crew from. `since_turn` is the turn it began to hold. Not `is_holding()` (a battle or its
    /// aftermath): a holding unit eats, can be recalled or retargeted, and is in contact with other
    /// peoples' armies like any unit in the field.
    HoldingSource { since_turn: u64 },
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

    /// Whether an away unit in this phase may be pointed at a new target (`unit_attack`'s retarget):
    /// every phase but a fight or the wait on a victory order.
    pub fn can_be_retargeted(self) -> bool {
        matches!(
            self,
            MarchPhase::Marching
                | MarchPhase::Assembling { .. }
                | MarchPhase::Arrived
                | MarchPhase::AtGates { .. }
                | MarchPhase::Returning
                | MarchPhase::HoldingSource { .. }
        )
    }

    /// Whether the unit stands on the source it holds.
    pub fn is_holding_source(self) -> bool {
        matches!(self, MarchPhase::HoldingSource { .. })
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
            MarchPhase::Assembling { .. } => "assembling",
            MarchPhase::HoldingSource { .. } => STATUS_HOLDING,
        }
    }
}

/// The wire word of a unit that holds a source.
pub const STATUS_HOLDING: &str = "holding";

/// **What an away unit is sent at**: a rival band's camp, another people's army it sighted, or a
/// source another people works.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub enum MarchTarget {
    /// A band, by durable id; the party walks to the camp's current tile.
    Band(BandId),
    /// Another people's away unit, chased at its CURRENT tile each turn (`army::sighting`).
    Army { faction: FactionId, unit: UnitId },
    /// Another people's recon party (a scout party following an army), chased at its CURRENT tile
    /// each turn. `party` is the party's durable `BandId`.
    Recon { faction: FactionId, party: BandId },
    /// Another people's headquarters, walked to at its CURRENT hex each turn.
    Headquarters { faction: FactionId, unit: UnitId },
    /// **A source another people works** (`docs/plan_warn_off.md` §3): `faction` is the people whose
    /// crew is to be scattered. The unit halts ON the source (a herd's current tile) and holds it.
    Source {
        faction: FactionId,
        source: crate::warn_off::SourceRef,
    },
}

impl MarchTarget {
    /// The band this march is against, when it is against one.
    pub fn band(&self) -> Option<BandId> {
        match self {
            MarchTarget::Band(band) => Some(*band),
            MarchTarget::Army { .. }
            | MarchTarget::Recon { .. }
            | MarchTarget::Headquarters { .. }
            | MarchTarget::Source { .. } => None,
        }
    }

    /// The enemy unit this march chases, when it chases one.
    pub fn army_unit(&self) -> Option<UnitId> {
        match self {
            MarchTarget::Army { unit, .. } => Some(*unit),
            MarchTarget::Band(_)
            | MarchTarget::Recon { .. }
            | MarchTarget::Headquarters { .. }
            | MarchTarget::Source { .. } => None,
        }
    }

    /// The recon party this march chases, when it chases one.
    pub fn recon_party(&self) -> Option<BandId> {
        match self {
            MarchTarget::Recon { party, .. } => Some(*party),
            _ => None,
        }
    }

    /// The people and source this march is against, when it is against a source.
    pub fn source(&self) -> Option<(FactionId, &crate::warn_off::SourceRef)> {
        match self {
            MarchTarget::Source { faction, source } => Some((*faction, source)),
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
    /// **The camp this unit was marching on before it turned aside** to chase an army or a recon
    /// party, with its name as the sender knew it. Taken back when the chase target is gone and the
    /// camp is still an enemy's; `None` for a unit launched at its chase target, and cleared by a
    /// new camp order or a recall.
    pub resume: Option<(MarchTarget, String)>,
    /// **The hex this unit gathers at before it marches on its target** (`muster=<x>,<y>` on its
    /// order), until every unit of its group stands there (`muster::group_of`). The order carries the
    /// hex, never the muster point it was picked from.
    pub muster: Option<UVec2>,
    /// **Heading for where the target was last reported** (`sighting::last_reported_tile`): set when a
    /// mustered group sets off for an army that is out of sight, cleared the turn it is in sight again.
    pub by_report: bool,
    /// The travel time and remembered closed hexes of the walk out. A party on its way home
    /// carries them on its `BandTravel` instead.
    pub progress: crate::travel::TravelProgress,
    /// **What the crew this unit scattered at its source was doing** (the ended row with the most
    /// hands), so a `take` opens that row and not whatever else the tile holds. Set by the scatter,
    /// kept across a field fight's resume, cleared by a new order.
    #[serde(default)]
    pub crew: Option<ScatteredCrew>,
}

/// **The row a scattered crew worked**, as the assign order that would reopen it: the role and, for
/// a deposit its material, for a tile improvement its branch, for a patch its committed species.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ScatteredCrew {
    pub role: String,
    pub species: Option<String>,
}

/// The wire word of a unit that is gathering at its muster hex (walking there or waiting).
pub const STATUS_MUSTERING: &str = "mustering";

impl UnitMarch {
    /// **The unit's status word**: `mustering` while it gathers (walking to the hex or waiting on
    /// it), else its phase's.
    pub fn status_word(&self) -> &'static str {
        if self.muster.is_some() && self.phase == MarchPhase::Marching {
            STATUS_MUSTERING
        } else {
            self.phase.as_str()
        }
    }
}

impl Unit {
    /// Whether the unit is away from its band.
    pub fn is_away(&self) -> bool {
        self.march.is_some()
    }

    /// **Whether the unit holds soldiers itself**: a Squad, or a guard of size 0 (which is one).
    pub fn holds_soldiers(&self) -> bool {
        self.level == 0 && matches!(self.kind, UnitKind::Squad | UnitKind::Guard)
    }

    /// **Whether this kind of unit can be sent at an army** (`unit_attack`): a unit that holds
    /// soldiers itself, or a war party.
    pub fn can_be_sent_at_army(&self) -> bool {
        self.holds_soldiers() || self.kind == UnitKind::WarParty
    }

    /// **The band whose camp this unit defends right now**: its station, else its home band; `None`
    /// while it walks to a new station or is away.
    pub fn stands_at(&self) -> Option<BandId> {
        if self.station_walk.is_some() || self.is_away() {
            return None;
        }
        self.station.or(self.band)
    }

    /// **The band the unit stands at, or last stood at**: its station, else its home band.
    pub fn station_or_home(&self) -> Option<BandId> {
        self.station.or(self.band)
    }
}

/// **Every army in the world** and the counters that name and grow them.
#[derive(Resource, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct OrderOfBattle {
    pub next_id: u64,
    pub units: BTreeMap<UnitId, Unit>,
    /// Each faction's naming-ladder id (`army_config.json`), fixed when its root first appears:
    /// its start archetype's, or its parent people's for a breakaway.
    pub ladders: BTreeMap<FactionId, String>,
    /// **The unit sizes each people has learned** (a ladder index; `0` = Squad only).
    pub learned: BTreeMap<FactionId, u8>,
    /// **Battles each people's soldiers or war parties have fought in**, which teach it sizes.
    pub battles_fought: BTreeMap<FactionId, u32>,
    /// **Each people's muster points** and its default (`army::muster`), saved with the tree.
    pub muster: BTreeMap<FactionId, muster::MusterBook>,
}

impl OrderOfBattle {
    /// **The camp an enemy army stands at the gates of**: the band its march targets while it is
    /// `AtGates`, or `Arrived` with no battle opened yet (the battle pass opens it the turn it
    /// arrives). `None` for any other army.
    pub fn camp_besieged_by(&self, enemy: UnitId) -> Option<BandId> {
        let march = self.units.get(&enemy)?.march.as_ref()?;
        matches!(
            march.phase,
            MarchPhase::AtGates { .. } | MarchPhase::Arrived
        )
        .then(|| march.target.band())
        .flatten()
    }

    /// **The camp a chaser goes to defend**: the camp besieged by the army it chases
    /// ([`Self::camp_besieged_by`]). A unit that stands at that camp (its station, else
    /// its home band: [`Unit::station_or_home`]) is exempt: it is the garrison, and sent at the army
    /// it sorties and fights it in the open. The caller checks the camp is of the chaser's own
    /// people.
    pub fn camp_besieged_by_target_of(&self, chaser: UnitId) -> Option<BandId> {
        let unit = self.units.get(&chaser)?;
        let enemy = unit.march.as_ref()?.target.army_unit()?;
        self.camp_besieged_by(enemy)
            .filter(|camp| unit.station_or_home() != Some(*camp))
    }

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
            .find(|unit| unit.kind == UnitKind::Root && unit.faction == faction)
            .map(|unit| unit.id)
    }

    /// The guard a tribe raised.
    pub fn guard_of(&self, tribe: TribeId) -> Option<UnitId> {
        self.units
            .values()
            .find(|unit| unit.kind == UnitKind::Guard && unit.tribe == Some(tribe))
            .map(|unit| unit.id)
    }

    /// The guard a unit stands in (itself when it is one), `None` for the root and a war party.
    pub fn guard_above(&self, id: UnitId) -> Option<UnitId> {
        let mut at = Some(id);
        while let Some(current) = at {
            let unit = self.units.get(&current)?;
            if unit.kind == UnitKind::Guard {
                return Some(current);
            }
            at = unit.parent;
        }
        None
    }

    /// **The Squads homed at `band` that are at home**, in id order: what its camp musters.
    pub fn home_squads(&self, band: BandId) -> Vec<UnitId> {
        self.units
            .values()
            .filter(|unit| unit.holds_soldiers() && unit.band == Some(band) && !unit.is_away())
            .map(|unit| unit.id)
            .collect()
    }

    /// **The soldier-holding units that defend `band`'s camp**, in id order: not away, not walking,
    /// standing there (their station, else their home band). What the camp musters.
    pub fn stationed_squads(&self, band: BandId) -> Vec<UnitId> {
        self.units
            .values()
            .filter(|unit| unit.holds_soldiers() && unit.stands_at() == Some(band))
            .map(|unit| unit.id)
            .collect()
    }

    /// **The soldier-holding units at or under `id`** (itself when it holds soldiers), in id order.
    pub fn soldier_units_under(&self, id: UnitId) -> Vec<UnitId> {
        self.units
            .values()
            .filter(|unit| unit.holds_soldiers() && self.is_within(unit.id, id))
            .map(|unit| unit.id)
            .collect()
    }

    /// **The government word of the guard that levies a band**: `"city"` or `"tribe"`, from the
    /// guard above the band's first home Squad; `None` when it has none.
    pub fn levy_government(&self, band: BandId) -> Option<&'static str> {
        let squad = *self.home_squads(band).first()?;
        let guard = self.units.get(&self.guard_above(squad)?)?;
        Some(if guard.city {
            GOVERNMENT_CITY
        } else {
            GOVERNMENT_TRIBE
        })
    }

    /// **What the band's levy row is asked for**: the sum of its home Squads' wants.
    pub fn want_at(&self, band: BandId) -> u32 {
        self.home_squads(band)
            .iter()
            .filter_map(|id| self.units.get(id))
            .map(|unit| unit.warriors)
            .sum()
    }

    /// The soldiers `band`'s away Squads left on its levy row when they set out (their wounded).
    pub fn left_at_home(&self, band: BandId) -> u32 {
        self.units
            .values()
            .filter(|unit| unit.band == Some(band) && unit.is_away())
            .map(|unit| unit.left_behind)
            .sum()
    }

    /// **Each home Squad's actual soldiers**: the band's WHOLE staffed levy row (`rows`), less its
    /// headquarters people and what its away Squads left on it, dealt to its home Squads in unit-id
    /// order, each up to its want. An away Squad holds its party's heads.
    pub fn squad_actuals(&self, rows: &BTreeMap<BandId, u32>) -> BTreeMap<UnitId, u32> {
        let mut actuals = BTreeMap::new();
        let bands: std::collections::BTreeSet<BandId> = self
            .units
            .values()
            .filter(|unit| unit.holds_soldiers())
            .filter_map(|unit| unit.band)
            .collect();
        for band in bands {
            let row = rows.get(&band).copied().unwrap_or(0);
            let mut left = self
                .soldier_row(band, row)
                .saturating_sub(self.left_at_home(band));
            for id in self.home_squads(band) {
                let want = self.units.get(&id).map_or(0, |unit| unit.warriors);
                let given = want.min(left);
                left -= given;
                actuals.insert(id, given);
            }
        }
        for unit in self.units.values().filter(|unit| unit.is_away()) {
            actuals.insert(unit.id, unit.sent);
        }
        actuals
    }

    /// **The band's wounded dealt to its home Squads** in unit-id order, each up to its soldiers
    /// (`actuals`). The one deal the snapshot's readings and the launch's "fit" check share.
    ///
    /// The wounded of Squads that are away, left home when only their fit soldiers went, are not
    /// dealt to the Squads still at home. They are `left_at_home`, or the row's heads beyond the home
    /// Squads' summed wants where the levy has restated the row and not yet restaffed it.
    pub fn deal_wounded(
        &self,
        band: BandId,
        band_wounded: u32,
        row_soldiers: u32,
        actuals: &BTreeMap<UnitId, u32>,
    ) -> Vec<(UnitId, u32)> {
        let away_wounded = self
            .soldier_row(band, row_soldiers)
            .saturating_sub(self.want_at(band))
            .max(self.left_at_home(band));
        let mut left = band_wounded.saturating_sub(away_wounded);
        self.home_squads(band)
            .into_iter()
            .map(|squad| {
                let given = actuals.get(&squad).copied().unwrap_or(0).min(left);
                left -= given;
                (squad, given)
            })
            .collect()
    }

    /// **A unit's soldiers, aggregated**: a Squad's actual heads, a war party's party, and the sum
    /// over everything below a bigger unit.
    pub fn soldiers_of(&self, id: UnitId, actuals: &BTreeMap<UnitId, u32>) -> u32 {
        let own = actuals.get(&id).copied().unwrap_or(0);
        own + self
            .children(id)
            .into_iter()
            .map(|child| self.soldiers_of(child, actuals))
            .sum::<u32>()
    }

    /// **A unit's want, aggregated**: the wants of every Squad under it.
    pub fn want_of(&self, id: UnitId) -> u32 {
        let own = self.units.get(&id).map_or(0, |unit| unit.warriors);
        own + self
            .children(id)
            .into_iter()
            .map(|child| self.want_of(child))
            .sum::<u32>()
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

    /// **The unit whose orders a camp musters its soldiers with**: the lowest unit containing every
    /// Squad standing there (one Squad: itself). `None` for a band with no home Squad.
    pub fn camp_unit(&self, band: BandId) -> Option<UnitId> {
        let squads = self.stationed_squads(band);
        let (&first, rest) = squads.split_first()?;
        let mut common = first;
        for squad in rest {
            while !self.is_within(*squad, common) {
                match self.units.get(&common).and_then(|unit| unit.parent) {
                    Some(parent) => common = parent,
                    None => break,
                }
            }
        }
        Some(common)
    }

    /// **The orders a camp musters its soldiers with**: the effective orders of [`Self::camp_unit`];
    /// the levers with no Squad at home.
    pub fn camp_orders(&self, band: BandId, battle: &BattleConfig) -> UnitOrders {
        self.camp_unit(band).map_or_else(
            || UnitOrders::opening(battle),
            |unit| self.effective_orders(unit, battle).0,
        )
    }

    /// **A people born at runtime names its units on its parent's ladder.** A parent whose root has
    /// not appeared yet leaves the child to its archetype's.
    pub fn inherit_ladder(&mut self, child: FactionId, parent: FactionId) {
        if let Some(ladder) = self.ladders.get(&parent).cloned() {
            self.ladders.entry(child).or_insert(ladder);
        }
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
        if let Some(name) = &unit.name {
            return name.clone();
        }
        match unit.kind {
            UnitKind::Root => names.faction_name(unit.faction),
            UnitKind::Guard => unit.title.clone(),
            UnitKind::WarParty => format!(
                "{} {}",
                unit.band
                    .map_or_else(String::new, |band| names.band_name(band)),
                names.config.war_party_word
            ),
            UnitKind::Unit | UnitKind::Squad => {
                let earlier = self
                    .units
                    .values()
                    .filter(|other| {
                        matches!(other.kind, UnitKind::Unit | UnitKind::Squad)
                            && other.parent == unit.parent
                            && other.id < unit.id
                    })
                    .count();
                format!(
                    "{} {}",
                    ordinal(earlier as u32 + 1),
                    self.level_word(id, names.config)
                )
            }
        }
    }

    /// The naming-ladder word for a unit's size, off its faction's ladder (`""` for the root, which
    /// is no unit size).
    pub fn level_word<'a>(&self, id: UnitId, config: &'a ArmyConfig) -> &'a str {
        let Some(unit) = self.units.get(&id) else {
            return "";
        };
        if unit.kind == UnitKind::Root {
            return "";
        }
        let ladder = self.ladders.get(&unit.faction).map_or("", String::as_str);
        config.level_word(ladder, u32::from(unit.level))
    }

    /// **A people fought a battle**: it counts toward the next size it learns
    /// (`army.battles_per_size`), up to the top of its ladder.
    pub fn register_battle(&mut self, faction: FactionId, config: &ArmyConfig) {
        let fought = self.battles_fought.entry(faction).or_insert(0);
        *fought += 1;
        let fought = *fought;
        let ladder = self.ladders.get(&faction).map_or("", String::as_str);
        let top = config.top_level(ladder);
        let learned = self.learned.entry(faction).or_insert(0);
        if fought.is_multiple_of(config.battles_per_size) && *learned < top {
            *learned += 1;
        }
    }

    /// **Take a unit and everything under it out of the tree.**
    pub fn remove_subtree(&mut self, id: UnitId) {
        let mut doomed = vec![id];
        let mut at = 0;
        while at < doomed.len() {
            let next = self.children(doomed[at]);
            doomed.extend(next);
            at += 1;
        }
        for id in doomed {
            self.units.remove(&id);
        }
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
