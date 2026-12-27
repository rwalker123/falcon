//! **Warn-off state: what a people has been told to leave, promised, and paid for**
//! (`docs/plan_warn_off.md`; `.claude/rules/core_sim/warn-off.md`).
//!
//! Three books, all `BTreeMap`-backed `SimState` resources (no `Entity`, no config), plus the ONE
//! question every reader asks: [`works_source`] - does this people work that source?

use std::collections::BTreeMap;

use bevy::prelude::*;
use serde::{Deserialize, Serialize};

use crate::components::{BandId, LaborAllocation, LaborTarget, PopulationCohort, ResidentBand};
use crate::dealings::GoodsLines;
use crate::fauna::HerdRegistry;
use crate::forage::ForageRegistry;
use crate::orders::FactionId;
use crate::tile_improvement::TileImprovementRegistry;

/// **A place a people works that a demand can name**: a tile (a patch, a working, a tile
/// improvement) or a herd by id. Ordered, so a book keyed by it iterates in one order.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub enum SourceRef {
    Tile { x: u32, y: u32 },
    Herd { id: String },
}

impl SourceRef {
    pub fn tile(tile: UVec2) -> Self {
        Self::Tile {
            x: tile.x,
            y: tile.y,
        }
    }

    /// The source a labor row works: its tile, or the herd it hunts. `None` for a band-wide role,
    /// a road or a band improvement, which are not sources a demand can name.
    pub fn of_target(target: &LaborTarget) -> Option<Self> {
        match target {
            LaborTarget::Forage { tile, .. }
            | LaborTarget::Extract { tile, .. }
            | LaborTarget::Tile { tile, .. } => Some(Self::tile(*tile)),
            LaborTarget::Hunt { fauna_id, .. } => Some(Self::Herd {
                id: fauna_id.clone(),
            }),
            _ => None,
        }
    }

    /// The source a declared build raises: its tile, or the herd it tames. A road is no source.
    pub fn of_build(source: &crate::components::BuildSource) -> Option<Self> {
        use crate::components::BuildSource;
        match source {
            BuildSource::Patch(tile)
            | BuildSource::Deposit { tile, .. }
            | BuildSource::Tile { tile, .. } => Some(Self::tile(*tile)),
            BuildSource::Herd(id) => Some(Self::Herd { id: id.clone() }),
            BuildSource::Road(_) | BuildSource::Band { .. } => None,
        }
    }

    /// The source a take-source key names (`f:x,y`, `d:<material>:x,y` or `h:<herd id>`, as
    /// `keep_on_hand::source_key` writes them): the tile of a patch or working, or the herd. `None`
    /// for any other key.
    pub fn of_key(key: &str) -> Option<Self> {
        if let Some(id) = key.strip_prefix("h:") {
            return Some(Self::Herd { id: id.to_string() });
        }
        if key.starts_with("f:") || key.starts_with("d:") {
            let (x, y) = key.rsplit_once(':')?.1.split_once(',')?;
            return Some(Self::Tile {
                x: x.parse().ok()?,
                y: y.parse().ok()?,
            });
        }
        None
    }

    /// **The source as a phrase for a feed line** (the one place player-facing text names a source): a
    /// tile as `tile (x, y)`, a herd by its species name, never its internal id (`the Wild Boar herd`),
    /// and a herd that no longer exists as `a herd`.
    pub fn describe(&self, names: &HerdNames) -> String {
        match self {
            Self::Tile { x, y } => format!("tile ({x}, {y})"),
            Self::Herd { id } => names.phrase(id),
        }
    }
}

/// How a feed line names a herd that is no longer in the registry.
const UNKNOWN_HERD_PHRASE: &str = "a herd";

/// **Herd id -> species name, for feed text.** Built once from the registry before a line is
/// written, so a writer holding the event log mutably still has the names (the log and the registry
/// are never borrowed together).
#[derive(Debug, Default, Clone)]
pub struct HerdNames(std::collections::BTreeMap<String, String>);

impl HerdNames {
    /// The names of every herd the registry holds; none when the world has no registry.
    pub fn from_registry(herds: Option<&HerdRegistry>) -> Self {
        Self(
            herds
                .map(|registry| {
                    registry
                        .herds
                        .iter()
                        .map(|herd| (herd.id.clone(), herd.species.clone()))
                        .collect()
                })
                .unwrap_or_default(),
        )
    }

    /// The names of every herd in `world`.
    pub fn of(world: &World) -> Self {
        Self::from_registry(world.get_resource::<HerdRegistry>())
    }

    /// `the <species> herd`, or `a herd` when the herd is gone.
    pub fn phrase(&self, id: &str) -> String {
        self.0.get(id).map_or_else(
            || UNKNOWN_HERD_PHRASE.to_string(),
            |species| format!("the {species} herd"),
        )
    }
}

/// **Does `faction` work `source`?** The one answer every reader of "works a source" asks.
///
/// A people works a source when EITHER a resident band of it holds a labor row on the source with
/// hands staffed on it (a row held at zero hands is not work), OR it owns the improvement there
/// (`ForagePatch::owner`, `Herd::owner`, a tile improvement's `faction`). A road is not a source.
pub fn works_source(world: &mut World, faction: FactionId, source: &SourceRef) -> bool {
    let mut bands =
        world.query_filtered::<(&PopulationCohort, &LaborAllocation), With<ResidentBand>>();
    let staffed = bands
        .iter(world)
        .filter(|(cohort, _)| cohort.faction == faction)
        .any(|(_, allocation)| {
            allocation.assignments.iter().any(|row| {
                row.workers > 0
                    && match (&row.target, source) {
                        (
                            LaborTarget::Forage { tile, .. }
                            | LaborTarget::Extract { tile, .. }
                            | LaborTarget::Tile { tile, .. },
                            SourceRef::Tile { x, y },
                        ) => tile.x == *x && tile.y == *y,
                        (LaborTarget::Hunt { fauna_id, .. }, SourceRef::Herd { id }) => {
                            fauna_id == id
                        }
                        _ => false,
                    }
            })
        });
    if staffed {
        return true;
    }
    owns_source(world, faction, source)
}

/// Whether `faction` owns an improvement on `source`, hands or no hands.
pub fn owns_source(world: &World, faction: FactionId, source: &SourceRef) -> bool {
    match source {
        SourceRef::Tile { x, y } => {
            let tile = UVec2::new(*x, *y);
            let patch = world
                .get_resource::<ForageRegistry>()
                .and_then(|registry| registry.patches.get(&tile))
                .is_some_and(|patch| patch.owner == Some(faction));
            // A tile improvement's faction is not optional, so one a people promised to leave stays
            // its own on paper but no longer counts as that people working the tile.
            let promised = world
                .get_resource::<LeavePromises>()
                .is_some_and(|promises| promises.promised_by(faction, source));
            let improved = !promised
                && world
                    .get_resource::<TileImprovementRegistry>()
                    .is_some_and(|registry| {
                        registry
                            .iter()
                            .any(|found| found.tile == tile && found.faction == faction)
                    });
            patch || improved
        }
        SourceRef::Herd { id } => world.get_resource::<HerdRegistry>().is_some_and(|herds| {
            herds
                .herds
                .iter()
                .any(|herd| herd.id == *id && herd.owner == Some(faction))
        }),
    }
}

/// **Demands a people refused or ignored**, keyed `(demander, refuser, source)` -> the turn.
#[derive(Resource, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct RefusedDemands {
    entries: BTreeMap<(FactionId, FactionId, SourceRef), u64>,
}

impl RefusedDemands {
    pub fn record(
        &mut self,
        demander: FactionId,
        refuser: FactionId,
        source: SourceRef,
        turn: u64,
    ) {
        self.entries.insert((demander, refuser, source), turn);
    }

    pub fn contains(&self, demander: FactionId, refuser: FactionId, source: &SourceRef) -> bool {
        self.entries
            .contains_key(&(demander, refuser, source.clone()))
    }

    pub fn iter(&self) -> impl Iterator<Item = (FactionId, FactionId, &SourceRef, u64)> {
        self.entries
            .iter()
            .map(|((demander, refuser, source), turn)| (*demander, *refuser, source, *turn))
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    /// Keep only the entries `keep` answers true for.
    pub fn retain(&mut self, mut keep: impl FnMut(FactionId, FactionId, &SourceRef) -> bool) {
        self.entries
            .retain(|(demander, refuser, source), _| keep(*demander, *refuser, source));
    }
}

/// **Promises to leave a source**, keyed `(promiser, to, source)` -> the turn it was made.
#[derive(Resource, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct LeavePromises {
    entries: BTreeMap<(FactionId, FactionId, SourceRef), u64>,
}

impl LeavePromises {
    pub fn record(&mut self, promiser: FactionId, to: FactionId, source: SourceRef, turn: u64) {
        self.entries.insert((promiser, to, source), turn);
    }

    pub fn contains(&self, promiser: FactionId, to: FactionId, source: &SourceRef) -> bool {
        self.entries.contains_key(&(promiser, to, source.clone()))
    }

    pub fn remove(&mut self, promiser: FactionId, to: FactionId, source: &SourceRef) -> bool {
        self.entries
            .remove(&(promiser, to, source.clone()))
            .is_some()
    }

    /// **Is `source` promised away by `faction` to anyone?** The one predicate every automatic path
    /// asks before it opens, staffs or builds on a source.
    pub fn promised_by(&self, faction: FactionId, source: &SourceRef) -> bool {
        self.entries
            .keys()
            .any(|(promiser, _, promised)| *promiser == faction && promised == source)
    }

    pub fn iter(&self) -> impl Iterator<Item = (FactionId, FactionId, &SourceRef, u64)> {
        self.entries
            .iter()
            .map(|((promiser, to, source), turn)| (*promiser, *to, source, *turn))
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    pub fn retain(&mut self, mut keep: impl FnMut(FactionId, FactionId, &SourceRef) -> bool) {
        self.entries
            .retain(|(promiser, to, source), _| keep(*promiser, *to, source));
    }
}

/// Where a pay-to-stay contract stands.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub enum StayState {
    /// Agreed; the payer's party is walking the goods over.
    AwaitingPayment { party: BandId },
    /// Paid; the demander leaves the payer alone until `ends_turn`.
    Running { ends_turn: u64 },
}

/// **A pay-to-stay contract**: `payer` pays `goods` to `demander` to be left alone on `source`
/// for `turns`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct StayContract {
    pub payer: FactionId,
    pub demander: FactionId,
    pub source: SourceRef,
    pub goods: GoodsLines,
    pub turns: u32,
    pub state: StayState,
}

impl StayContract {
    /// Whether the contract is between these two peoples, in either role.
    pub fn between(&self, a: FactionId, b: FactionId) -> bool {
        (self.payer == a && self.demander == b) || (self.payer == b && self.demander == a)
    }
}

/// **Every stay contract**, by id.
#[derive(Resource, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct StayContracts {
    next_id: u64,
    items: BTreeMap<u64, StayContract>,
}

impl StayContracts {
    pub fn add(&mut self, contract: StayContract) -> u64 {
        let id = self.next_id;
        self.next_id += 1;
        self.items.insert(id, contract);
        id
    }

    pub fn get(&self, id: u64) -> Option<&StayContract> {
        self.items.get(&id)
    }

    pub fn get_mut(&mut self, id: u64) -> Option<&mut StayContract> {
        self.items.get_mut(&id)
    }

    pub fn remove(&mut self, id: u64) -> Option<StayContract> {
        self.items.remove(&id)
    }

    pub fn iter(&self) -> impl Iterator<Item = (u64, &StayContract)> {
        self.items.iter().map(|(id, contract)| (*id, contract))
    }

    pub fn len(&self) -> usize {
        self.items.len()
    }

    pub fn is_empty(&self) -> bool {
        self.items.is_empty()
    }

    /// Whether a contract binds `demander` to leave `payer` alone on `source`, in any state. A
    /// contract binds the demander toward the payer only: the payer may still demand of the demander.
    pub fn covers(&self, demander: FactionId, payer: FactionId, source: &SourceRef) -> bool {
        self.items.values().any(|contract| {
            contract.demander == demander && contract.payer == payer && contract.source == *source
        })
    }

    /// The id of the running contract of this payer, demander and source, when one stands.
    pub fn running_between(
        &self,
        payer: FactionId,
        demander: FactionId,
        source: &SourceRef,
    ) -> Option<u64> {
        self.items
            .iter()
            .find(|(_, contract)| {
                contract.payer == payer
                    && contract.demander == demander
                    && contract.source == *source
                    && matches!(contract.state, StayState::Running { .. })
            })
            .map(|(id, _)| *id)
    }

    /// The id the next added contract will take.
    pub fn next_id(&self) -> u64 {
        self.next_id
    }

    /// Remove every contract between two peoples; returns what was removed.
    pub fn drop_between(&mut self, a: FactionId, b: FactionId) -> Vec<StayContract> {
        let ids: Vec<u64> = self
            .items
            .iter()
            .filter(|(_, contract)| contract.between(a, b))
            .map(|(id, _)| *id)
            .collect();
        ids.into_iter()
            .filter_map(|id| self.items.remove(&id))
            .collect()
    }
}

/// **Is `source` off limits to `faction`'s automatic paths?** Promised away by it, or held against it
/// by soldiers ([`crate::warn_soldiers::held_against`]). The world-reading twin of the labor pass's
/// [`crate::source_holders::SourceHolders`] set, for the proposal candidates.
pub fn promised_or_held(world: &World, faction: FactionId, source: &SourceRef) -> bool {
    world
        .get_resource::<LeavePromises>()
        .is_some_and(|promises| promises.promised_by(faction, source))
        || crate::warn_soldiers::held_against(world, faction, source).is_some()
}
