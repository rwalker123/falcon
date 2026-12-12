//! **Keeping the order of battle in step with the bands** - the pure [`OrderOfBattle::sync`], the
//! system that runs it each turn and the world-level seam every command calls first.

use std::collections::{BTreeMap, BTreeSet};

use bevy::prelude::*;

use super::{OrderOfBattle, Unit, UnitId, UnitKind};
use crate::army_config::{ArmyConfig, ArmyConfigHandle};
use crate::components::{BandId, LaborAllocation, LaborTarget, PopulationCohort, ResidentBand};
use crate::faction_names::FactionNames;
use crate::leader_names::{LeaderNameCatalog, LeaderNameCatalogHandle};
use crate::orders::FactionId;
use crate::resources::SimulationConfig;
use crate::start_profile::ActiveStartProfile;

/// What the sync reads of one resident band.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BandFacts {
    pub band: BandId,
    pub faction: FactionId,
    /// The Warrior row's count.
    pub warriors: u32,
}

impl BandFacts {
    pub fn of(band: BandId, cohort: &PopulationCohort, allocation: &LaborAllocation) -> Self {
        Self {
            band,
            faction: cohort.faction,
            warriors: allocation.workers_on(&LaborTarget::Warrior),
        }
    }
}

/// **The words a unit's derived name is built from**: the config's ladders and Home name, the
/// factions' names and the bands' names.
pub struct ArmyNames<'a> {
    pub config: &'a ArmyConfig,
    pub factions: BTreeMap<FactionId, String>,
    pub bands: BTreeMap<BandId, String>,
}

impl<'a> ArmyNames<'a> {
    pub fn new(
        config: &'a ArmyConfig,
        faction_names: Option<&FactionNames>,
        bands: BTreeMap<BandId, String>,
    ) -> Self {
        let factions = faction_names
            .map(|names| {
                names
                    .iter()
                    .map(|(faction, name)| (faction, name.to_string()))
                    .collect()
            })
            .unwrap_or_default();
        Self {
            config,
            factions,
            bands,
        }
    }

    pub fn faction_name(&self, faction: FactionId) -> String {
        self.factions
            .get(&faction)
            .cloned()
            .unwrap_or_else(|| format!("Faction {}", faction.0))
    }

    pub fn band_name(&self, band: BandId) -> String {
        self.bands
            .get(&band)
            .cloned()
            .unwrap_or_else(|| crate::band_label(band))
    }
}

/// The leader a unit is minted with (the closure the sync takes, named for the command bodies).
pub fn drafted_leader_name(catalog: &LeaderNameCatalog, map_seed: u64, unit: UnitId) -> String {
    catalog.name_for_unit(map_seed, unit)
}

impl OrderOfBattle {
    pub(crate) fn create(
        &mut self,
        faction: FactionId,
        parent: Option<UnitId>,
        kind: UnitKind,
        band: Option<BandId>,
        leader_for: &dyn Fn(UnitId) -> String,
    ) -> UnitId {
        let id = self.mint();
        self.units.insert(
            id,
            Unit {
                id,
                faction,
                parent,
                kind,
                band,
                name: None,
                leader: leader_for(id),
                warriors: 0,
                orders: None,
                requested: BTreeMap::new(),
                march: None,
            },
        );
        id
    }

    /// **Take a Drafted unit out of the tree**: its Drafted children move up to its parent.
    pub fn remove_drafted(&mut self, id: UnitId) {
        let Some(removed) = self.units.remove(&id) else {
            return;
        };
        for unit in self.units.values_mut() {
            if unit.parent == Some(id) {
                unit.parent = removed.parent;
            }
        }
    }

    /// **Bring the tree in step with the bands** (see the module doc). `bands` need not be sorted;
    /// everything runs in `BandId` order. `ladder_for` names a faction's ladder the first time its
    /// root appears; `leader_for` mints a new unit's leader.
    pub fn sync(
        &mut self,
        bands: &[BandFacts],
        ladder_for: &dyn Fn(FactionId) -> String,
        leader_for: &dyn Fn(UnitId) -> String,
    ) {
        let mut bands: Vec<&BandFacts> = bands.iter().collect();
        bands.sort_by_key(|facts| facts.band);
        let live: BTreeSet<BandId> = bands.iter().map(|facts| facts.band).collect();
        let factions: BTreeSet<FactionId> = bands.iter().map(|facts| facts.faction).collect();

        // Units of bands that no longer exist (their Drafted units with them), and roots of peoples
        // with no band left.
        self.units
            .retain(|_, unit| unit.band.is_none_or(|band| live.contains(&band)));
        self.units
            .retain(|_, unit| unit.kind != UnitKind::Army || factions.contains(&unit.faction));

        for &faction in &factions {
            self.ladders
                .entry(faction)
                .or_insert_with(|| ladder_for(faction));
            if self.root_of(faction).is_none() {
                self.create(faction, None, UnitKind::Army, None, leader_for);
            }
        }

        for facts in bands {
            let root = self
                .root_of(facts.faction)
                .expect("every faction with a band has a root");
            let band_unit = match self.band_unit(facts.band, UnitKind::Band) {
                Some(id) => id,
                None => self.create(
                    facts.faction,
                    Some(root),
                    UnitKind::Band,
                    Some(facts.band),
                    leader_for,
                ),
            };
            // A band that changed people takes its whole subtree to the new root.
            let moved = self
                .units
                .get(&band_unit)
                .is_some_and(|unit| unit.faction != facts.faction || unit.parent != Some(root));
            if moved {
                if let Some(unit) = self.units.get_mut(&band_unit) {
                    unit.parent = Some(root);
                }
                for unit in self.units.values_mut() {
                    if unit.band == Some(facts.band) {
                        unit.faction = facts.faction;
                    }
                }
            }
            if self.band_unit(facts.band, UnitKind::Home).is_none() {
                self.create(
                    facts.faction,
                    Some(band_unit),
                    UnitKind::Home,
                    Some(facts.band),
                    leader_for,
                );
            }
            // The Warrior row fell below what the Drafted units hold: the newest give way first.
            let mut excess = self
                .drafted_total(facts.band)
                .saturating_sub(facts.warriors);
            for id in self.drafted_home_of(facts.band).into_iter().rev() {
                if excess == 0 {
                    break;
                }
                let Some(unit) = self.units.get_mut(&id) else {
                    continue;
                };
                let cut = unit.warriors.min(excess);
                unit.warriors -= cut;
                excess -= cut;
                if unit.warriors == 0 {
                    self.remove_drafted(id);
                }
            }
        }
    }
}

/// What a sync reads that is not the bands.
struct SyncInputs {
    map_seed: u64,
    archetype_ladders: Vec<String>,
    assignment: crate::start_profile::StartArchetypeAssignment,
    fallback_ladder: String,
}

impl SyncInputs {
    fn new(
        sim: &SimulationConfig,
        profile: Option<&ActiveStartProfile>,
        army: &ArmyConfig,
    ) -> Self {
        let fallback_ladder = army.ladders.keys().next().cloned().unwrap_or_default();
        let archetype_ladders = profile
            .map(|profile| {
                profile
                    .profile()
                    .overrides()
                    .archetypes
                    .iter()
                    .map(|archetype| archetype.unit_ladder.clone())
                    .collect()
            })
            .unwrap_or_default();
        Self {
            map_seed: sim.map_seed,
            archetype_ladders,
            assignment: sim.start_archetype_assignment.clone(),
            fallback_ladder,
        }
    }

    /// **A faction's ladder: its start archetype's.** A hand-built world with no assignment or no
    /// profile reads the first ladder in id order.
    fn ladder_for(&self, faction: FactionId) -> String {
        self.archetype_ladders
            .get(self.assignment.archetype_index(faction))
            .cloned()
            .unwrap_or_else(|| self.fallback_ladder.clone())
    }
}

/// The per-turn system: sync the tree to the resident bands.
#[allow(clippy::too_many_arguments)]
pub fn sync_order_of_battle(
    mut oob: ResMut<OrderOfBattle>,
    bands: Query<(&BandId, &PopulationCohort, &LaborAllocation), With<ResidentBand>>,
    sim: Res<SimulationConfig>,
    army: Option<Res<ArmyConfigHandle>>,
    profile: Option<Res<ActiveStartProfile>>,
    leaders: Option<Res<LeaderNameCatalogHandle>>,
) {
    let army = army.map(|handle| handle.get()).unwrap_or_default();
    let leaders = leaders
        .map(|handle| handle.get())
        .unwrap_or_else(LeaderNameCatalog::builtin);
    let inputs = SyncInputs::new(&sim, profile.as_deref(), &army);
    let facts: Vec<BandFacts> = bands
        .iter()
        .map(|(band, cohort, allocation)| BandFacts::of(*band, cohort, allocation))
        .collect();
    let map_seed = inputs.map_seed;
    oob.sync(&facts, &|faction| inputs.ladder_for(faction), &|unit| {
        leaders.name_for_unit(map_seed, unit)
    });
}

/// **The same sync, from a bare `World`** - what every command body calls before it reads the tree,
/// so a command issued before the turn's own sync sees units for the bands it names.
pub fn sync_order_of_battle_world(world: &mut World) {
    // A hand-rolled world that never inserted the tree gets an empty one.
    world.init_resource::<OrderOfBattle>();
    let facts: Vec<BandFacts> = world
        .query_filtered::<(&BandId, &PopulationCohort, &LaborAllocation), With<ResidentBand>>()
        .iter(world)
        .map(|(band, cohort, allocation)| BandFacts::of(*band, cohort, allocation))
        .collect();
    let army = world
        .get_resource::<ArmyConfigHandle>()
        .map(|handle| handle.get())
        .unwrap_or_default();
    let leaders = world
        .get_resource::<LeaderNameCatalogHandle>()
        .map(|handle| handle.get())
        .unwrap_or_else(LeaderNameCatalog::builtin);
    let Some(sim) = world.get_resource::<SimulationConfig>() else {
        return;
    };
    let inputs = SyncInputs::new(sim, world.get_resource::<ActiveStartProfile>(), &army);
    let map_seed = inputs.map_seed;
    let Some(mut oob) = world.get_resource_mut::<OrderOfBattle>() else {
        return;
    };
    oob.sync(&facts, &|faction| inputs.ladder_for(faction), &|unit| {
        leaders.name_for_unit(map_seed, unit)
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    fn facts(band: u64, faction: u32, warriors: u32) -> BandFacts {
        BandFacts {
            band: BandId(band),
            faction: FactionId(faction),
            warriors,
        }
    }

    fn sync(oob: &mut OrderOfBattle, bands: &[BandFacts]) {
        oob.sync(bands, &|_| "decimal".to_string(), &|unit| {
            format!("Leader {}", unit.0)
        });
    }

    #[test]
    fn a_band_gets_a_band_unit_and_a_home_unit_under_its_peoples_root() {
        let mut oob = OrderOfBattle::default();
        sync(&mut oob, &[facts(1, 0, 5), facts(2, 0, 3)]);
        assert_eq!(oob.units.len(), 5);
        let root = oob.root_of(FactionId(0)).unwrap();
        let band = oob.band_unit(BandId(1), UnitKind::Band).unwrap();
        assert_eq!(oob.get(band).unwrap().parent, Some(root));
        let home = oob.band_unit(BandId(1), UnitKind::Home).unwrap();
        assert_eq!(oob.get(home).unwrap().parent, Some(band));
        assert_eq!(oob.level_of(home), 0);
        assert_eq!(oob.level_of(root), 2);
        // Idempotent.
        let before = oob.clone();
        sync(&mut oob, &[facts(1, 0, 5), facts(2, 0, 3)]);
        assert_eq!(oob, before);
    }

    #[test]
    fn drafted_units_shrink_newest_first_when_the_warriors_fall() {
        let mut oob = OrderOfBattle::default();
        sync(&mut oob, &[facts(1, 0, 10)]);
        let band = oob.band_unit(BandId(1), UnitKind::Band).unwrap();
        for held in [4, 4] {
            let id = oob.create(
                FactionId(0),
                Some(band),
                UnitKind::Drafted,
                Some(BandId(1)),
                &|_| String::new(),
            );
            oob.units.get_mut(&id).unwrap().warriors = held;
        }
        sync(&mut oob, &[facts(1, 0, 6)]);
        let drafted = oob.drafted_of(BandId(1));
        assert_eq!(drafted.len(), 2, "both units stand");
        assert_eq!(
            oob.get(drafted[0]).unwrap().warriors,
            4,
            "the oldest is whole"
        );
        assert_eq!(
            oob.get(drafted[1]).unwrap().warriors,
            2,
            "the newest gave the excess"
        );
        sync(&mut oob, &[facts(1, 0, 3)]);
        assert_eq!(oob.drafted_total(BandId(1)), 3);
        assert_eq!(
            oob.drafted_of(BandId(1)).len(),
            1,
            "the newest unit gave way entirely"
        );
    }
}
