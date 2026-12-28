//! **Keeping the order of battle in step with the tribes** - the pure [`OrderOfBattle::sync`], the
//! system that runs it each turn and the world-level seam every command calls first.

use std::collections::{BTreeMap, BTreeSet};

use bevy::prelude::*;

use super::{OrderOfBattle, Unit, UnitId, UnitKind};
use crate::army_config::{ArmyConfig, ArmyConfigHandle};
use crate::city::CityRegistry;
use crate::components::{BandId, PopulationCohort, ResidentBand};
use crate::faction_names::FactionNames;
use crate::orders::FactionId;
use crate::resources::SimulationConfig;
use crate::start_profile::ActiveStartProfile;
use crate::tribe::{TribeId, TribeRegistry};

/// What the sync reads of one resident band.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BandFacts {
    pub band: BandId,
    pub faction: FactionId,
    /// Working-age people who can work: what picks a new Squad's home band.
    pub working: u32,
}

impl BandFacts {
    pub fn of(band: BandId, cohort: &PopulationCohort) -> Self {
        Self {
            band,
            faction: cohort.faction,
            working: cohort.work_pool(),
        }
    }
}

/// What the sync reads of one tribe.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TribeFacts {
    pub id: TribeId,
    pub faction: FactionId,
    /// The tribe's name ("<band> tribe").
    pub name: String,
    /// The city standing on the tribe (its wards are the tribe's bands), by name.
    pub city: Option<String>,
    pub members: BTreeSet<BandId>,
}

/// **The words a unit's derived name is built from**: the config's ladders and words, the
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

/// **A guard's derived name**: `<city> City Guard` when the tribe's bands are a city's wards, else
/// `<tribe> Guard`.
fn guard_title(tribe: &TribeFacts, config: &ArmyConfig) -> String {
    match &tribe.city {
        Some(city) => format!("{city} {} {}", config.city_word, config.guard_word),
        None => format!("{} {}", tribe.name, config.guard_word),
    }
}

impl OrderOfBattle {
    pub(crate) fn create(
        &mut self,
        faction: FactionId,
        parent: Option<UnitId>,
        kind: UnitKind,
        level: u8,
        band: Option<BandId>,
    ) -> UnitId {
        let id = self.mint();
        self.units.insert(
            id,
            Unit {
                id,
                faction,
                parent,
                kind,
                level,
                band,
                tribe: None,
                title: String::new(),
                city: false,
                name: None,
                warriors: 0,
                sent: 0,
                orders: None,
                requested: BTreeMap::new(),
                march: None,
                last_battle: None,
                left_home_turn: 0,
                station: None,
                station_walk: None,
                headquarters: None,
                military_points: 0.0,
                deeds: Default::default(),
                military_leaders: 0,
                left_behind: 0,
                lost_leader: false,
            },
        );
        id
    }

    /// **Make sure a unit above Squad size holds a child**, down to a Squad homed at `home`: the
    /// tree never holds a non-Squad unit with nothing in it.
    pub(crate) fn fill_chain(&mut self, id: UnitId, home: Option<BandId>) {
        let Some(unit) = self.units.get(&id) else {
            return;
        };
        if unit.level == 0 || !self.children(id).is_empty() {
            return;
        }
        let (faction, level) = (unit.faction, unit.level - 1);
        let kind = if level == 0 {
            UnitKind::Squad
        } else {
            UnitKind::Unit
        };
        let child = self.create(
            faction,
            Some(id),
            kind,
            level,
            if level == 0 { home } else { None },
        );
        self.fill_chain(child, home);
    }

    /// **Grow a guard one size** by inserting a unit of its old size between it and what it holds.
    /// A size-0 guard (itself the Squad) hands its soldiers, want, home band and requests to the new
    /// `1st Squad`. Returns whether it grew (a size-0 guard that is away waits to be home).
    fn grow_guard(&mut self, guard: UnitId) -> bool {
        let Some(old) = self.units.get(&guard).cloned() else {
            return false;
        };
        if old.level == 0 && old.is_away() {
            return false;
        }
        let kind = if old.level == 0 {
            UnitKind::Squad
        } else {
            UnitKind::Unit
        };
        let child = self.create(old.faction, Some(guard), kind, old.level, None);
        if old.level == 0 {
            if let Some(squad) = self.units.get_mut(&child) {
                squad.band = old.band;
                squad.warriors = old.warriors;
                squad.requested = old.requested.clone();
                squad.last_battle = old.last_battle;
                squad.left_home_turn = old.left_home_turn;
                squad.station = old.station;
                squad.station_walk = old.station_walk;
                squad.military_points = old.military_points;
                squad.deeds = old.deeds;
                squad.military_leaders = old.military_leaders;
            }
            if let Some(unit) = self.units.get_mut(&guard) {
                unit.band = None;
                unit.warriors = 0;
                unit.requested.clear();
                unit.last_battle = None;
                unit.left_home_turn = 0;
                unit.station = None;
                unit.station_walk = None;
                unit.military_points = 0.0;
                unit.deeds = Default::default();
                unit.military_leaders = 0;
            }
        } else {
            for other in self.units.values_mut() {
                if other.parent == Some(guard) && other.id != child {
                    other.parent = Some(child);
                }
            }
        }
        if let Some(unit) = self.units.get_mut(&guard) {
            unit.level += 1;
        }
        true
    }

    /// **Bring the tree in step with the tribes** (see the module doc). `ladder_for` names a
    /// faction's ladder the first time its root appears.
    pub fn sync(
        &mut self,
        bands: &[BandFacts],
        tribes: &[TribeFacts],
        config: &ArmyConfig,
        ladder_for: &dyn Fn(FactionId) -> String,
        plan: &super::StationPlan,
    ) {
        let live: BTreeMap<BandId, &BandFacts> =
            bands.iter().map(|facts| (facts.band, facts)).collect();
        let factions: BTreeSet<FactionId> = bands.iter().map(|facts| facts.faction).collect();
        let tribe_facts: BTreeMap<TribeId, &TribeFacts> =
            tribes.iter().map(|tribe| (tribe.id, tribe)).collect();

        // Roots of peoples with no band left, with everything under them.
        let dead_roots: Vec<UnitId> = self
            .units
            .values()
            .filter(|unit| unit.kind == UnitKind::Root && !factions.contains(&unit.faction))
            .map(|unit| unit.id)
            .collect();
        for root in dead_roots {
            self.remove_subtree(root);
        }
        // Guards of tribes that dissolved: their soldiers go back to work with the levy rows.
        let gone: Vec<UnitId> = self
            .units
            .values()
            .filter(|unit| {
                unit.kind == UnitKind::Guard
                    && unit
                        .tribe
                        .is_none_or(|tribe| !tribe_facts.contains_key(&tribe))
            })
            .map(|unit| unit.id)
            .collect();
        for guard in gone {
            self.remove_subtree(guard);
        }
        // A war party whose home band is gone has no one to fold home to.
        let orphans: Vec<UnitId> = self
            .units
            .values()
            .filter(|unit| {
                unit.kind == UnitKind::WarParty && unit.band.is_none_or(|b| !live.contains_key(&b))
            })
            .map(|unit| unit.id)
            .collect();
        for unit in orphans {
            self.remove_subtree(unit);
        }
        // A Squad whose home band left its tribe (or vanished) is disbanded.
        let leavers: Vec<UnitId> = self
            .units
            .values()
            .filter(|unit| unit.kind == UnitKind::Squad)
            .filter(|unit| {
                let member = self
                    .guard_above(unit.id)
                    .and_then(|guard| self.units.get(&guard))
                    .and_then(|guard| guard.tribe)
                    .and_then(|tribe| tribe_facts.get(&tribe))
                    .zip(unit.band)
                    .is_some_and(|(tribe, band)| tribe.members.contains(&band));
                !member
            })
            .map(|unit| unit.id)
            .collect();
        for unit in leavers {
            self.remove_subtree(unit);
        }
        self.prune_empty_units();

        for &faction in &factions {
            self.ladders
                .entry(faction)
                .or_insert_with(|| ladder_for(faction));
            if self.root_of(faction).is_none() {
                self.create(faction, None, UnitKind::Root, 0, None);
            }
        }

        for tribe in tribes {
            let Some(root) = self.root_of(tribe.faction) else {
                continue;
            };
            let home = best_home(tribe, &live);
            let guard = match self.guard_of(tribe.id) {
                Some(guard) => guard,
                None => {
                    let guard = self.create(tribe.faction, Some(root), UnitKind::Guard, 0, home);
                    if let Some(unit) = self.units.get_mut(&guard) {
                        unit.tribe = Some(tribe.id);
                    }
                    guard
                }
            };
            if let Some(unit) = self.units.get_mut(&guard) {
                unit.title = guard_title(tribe, config);
                unit.city = tribe.city.is_some();
                unit.parent = Some(root);
                // A size-0 guard is itself the Squad: it keeps a home band in the tribe.
                if unit.level == 0 && unit.band.is_none_or(|band| !tribe.members.contains(&band)) {
                    unit.band = home;
                }
            }
            // The guard's size: what the people has learned, under its government's cap.
            let ladder = self
                .ladders
                .get(&tribe.faction)
                .cloned()
                .unwrap_or_default();
            let cap = config.guard_cap(&ladder, tribe.city.is_some());
            let learned = self.learned.get(&tribe.faction).copied().unwrap_or(0);
            let size = learned.min(cap);
            while self.units.get(&guard).is_some_and(|unit| unit.level < size) {
                if !self.grow_guard(guard) {
                    break;
                }
            }
            // A guard with no Squad left under it is given an empty one; an empty unit goes.
            self.fill_chain(guard, home);
        }
        self.prune_empty_units();
        self.advance_stations(&live, &tribe_facts, plan);
        self.sync_headquarters(&tribe_facts, plan);
    }

    /// Remove every non-guard unit above Squad size that holds nothing, until none is left.
    fn prune_empty_units(&mut self) {
        loop {
            let empty: Vec<UnitId> = self
                .units
                .values()
                .filter(|unit| unit.kind == UnitKind::Unit && self.children(unit.id).is_empty())
                .map(|unit| unit.id)
                .collect();
            if empty.is_empty() {
                return;
            }
            for id in empty {
                self.units.remove(&id);
            }
        }
    }
}

/// **A new Squad's home band**: the tribe's member with the most working-age workers, ties to the
/// lowest band id.
pub(crate) fn best_home(tribe: &TribeFacts, live: &BTreeMap<BandId, &BandFacts>) -> Option<BandId> {
    tribe
        .members
        .iter()
        .filter_map(|band| live.get(band))
        .max_by_key(|facts| (facts.working, std::cmp::Reverse(facts.band)))
        .map(|facts| facts.band)
}

/// What a sync reads that is not the bands.
struct SyncInputs {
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

/// The tribes as the sync reads them: each with the city standing on it, if any.
pub fn tribe_facts(tribes: &TribeRegistry, cities: Option<&CityRegistry>) -> Vec<TribeFacts> {
    tribes
        .iter()
        .map(|tribe| TribeFacts {
            id: tribe.id,
            faction: tribe.faction,
            name: tribe.name.clone(),
            city: cities
                .and_then(|cities| cities.city_of_tribe(tribe.id))
                .map(|city| city.name.clone()),
            members: tribe.members.clone(),
        })
        .collect()
}

/// The per-turn system: sync the tree to the tribes.
#[allow(clippy::too_many_arguments)]
pub fn sync_order_of_battle(
    mut oob: ResMut<OrderOfBattle>,
    bands: Query<(&BandId, &PopulationCohort), With<ResidentBand>>,
    sim: Res<SimulationConfig>,
    army: Option<Res<ArmyConfigHandle>>,
    profile: Option<Res<ActiveStartProfile>>,
    tribes: Option<Res<TribeRegistry>>,
    cities: Option<Res<CityRegistry>>,
    tick: Res<crate::resources::SimulationTick>,
    labor: Option<Res<crate::labor_config::LaborConfigHandle>>,
    tiles: Query<&crate::components::Tile>,
    command: Option<Res<crate::command_config::CommandConfigHandle>>,
    mut leaders: Option<ResMut<crate::leaders::LeaderRegistry>>,
) {
    let army = army.map(|handle| handle.get()).unwrap_or_default();
    let inputs = SyncInputs::new(&sim, profile.as_deref(), &army);
    let facts: Vec<BandFacts> = bands
        .iter()
        .map(|(band, cohort)| BandFacts::of(*band, cohort))
        .collect();
    let tribes = tribes
        .map(|registry| tribe_facts(&registry, cities.as_deref()))
        .unwrap_or_default();
    let plan = super::StationPlan {
        tick: tick.0,
        tiles: bands
            .iter()
            .filter_map(|(band, cohort)| {
                tiles
                    .get(cohort.current_tile)
                    .ok()
                    .map(|tile| (*band, tile.position))
            })
            .collect(),
        grid_width: sim.grid_size.x,
        wrap: sim.map_topology.wrap_horizontal,
        tiles_per_turn: labor.map_or(1, |handle| handle.get().band_move_tiles_per_turn),
        headquarters_people: command
            .map(|handle| handle.get())
            .unwrap_or_default()
            .headquarters_people
            .clone(),
    };
    oob.sync(
        &facts,
        &tribes,
        &army,
        &|faction| inputs.ladder_for(faction),
        &plan,
    );
    if let Some(leaders) = leaders.as_deref_mut() {
        crate::leaders::reconcile_units(leaders, &oob);
    }
}

/// **The same sync, from a bare `World`** - what every command body calls before it reads the tree,
/// so a command issued before the turn's own sync sees units for the tribes it names.
pub fn sync_order_of_battle_world(world: &mut World) {
    // A hand-rolled world that never inserted the tree gets an empty one.
    world.init_resource::<OrderOfBattle>();
    let facts: Vec<BandFacts> = world
        .query_filtered::<(&BandId, &PopulationCohort), With<ResidentBand>>()
        .iter(world)
        .map(|(band, cohort)| BandFacts::of(*band, cohort))
        .collect();
    let plan = super::StationPlan::of_world(world);
    let army = world
        .get_resource::<ArmyConfigHandle>()
        .map(|handle| handle.get())
        .unwrap_or_default();
    let tribes = world
        .get_resource::<TribeRegistry>()
        .map(|registry| tribe_facts(registry, world.get_resource::<CityRegistry>()))
        .unwrap_or_default();
    let Some(sim) = world.get_resource::<SimulationConfig>() else {
        return;
    };
    let inputs = SyncInputs::new(sim, world.get_resource::<ActiveStartProfile>(), &army);
    let Some(mut oob) = world.get_resource_mut::<OrderOfBattle>() else {
        return;
    };
    oob.sync(
        &facts,
        &tribes,
        &army,
        &|faction| inputs.ladder_for(faction),
        &plan,
    );
    crate::leaders::reconcile_units_world(world);
}

#[cfg(test)]
mod tests {
    use super::*;

    const FACTION: FactionId = FactionId(0);

    fn band(id: u64, working: u32) -> BandFacts {
        BandFacts {
            band: BandId(id),
            faction: FACTION,
            working,
        }
    }

    fn tribe(id: u64, members: &[u64], city: Option<&str>) -> TribeFacts {
        TribeFacts {
            id: TribeId(id),
            faction: FACTION,
            name: "Kestrel tribe".to_string(),
            city: city.map(str::to_string),
            members: members.iter().map(|b| BandId(*b)).collect(),
        }
    }

    fn sync(oob: &mut OrderOfBattle, bands: &[BandFacts], tribes: &[TribeFacts]) {
        oob.sync(
            bands,
            tribes,
            &ArmyConfig::default(),
            &|_| "modern".to_string(),
            &super::super::StationPlan::default(),
        );
    }

    #[test]
    fn a_band_in_no_tribe_has_a_root_and_no_units() {
        let mut oob = OrderOfBattle::default();
        sync(&mut oob, &[band(1, 10)], &[]);
        assert_eq!(oob.units.len(), 1);
        assert!(oob.root_of(FACTION).is_some());
    }

    #[test]
    fn a_tribe_that_forms_gets_a_guard_that_is_one_empty_squad_and_one_that_dissolves_loses_it() {
        let mut oob = OrderOfBattle::default();
        let bands = [band(1, 10), band(2, 14), band(3, 14)];
        sync(&mut oob, &bands, &[tribe(1, &[1, 2, 3], None)]);
        let guard = oob.guard_of(TribeId(1)).expect("the guard");
        let unit = oob.get(guard).unwrap();
        assert_eq!(unit.level, 0);
        assert!(unit.holds_soldiers());
        assert_eq!(unit.warriors, 0);
        assert_eq!(
            unit.band,
            Some(BandId(2)),
            "most workers, lowest id on a tie"
        );
        let config = ArmyConfig::default();
        let names = ArmyNames::new(&config, None, BTreeMap::new());
        assert_eq!(oob.unit_name(guard, &names), "Kestrel tribe Guard");
        let before = oob.clone();
        sync(&mut oob, &bands, &[tribe(1, &[1, 2, 3], None)]);
        assert_eq!(oob, before, "idempotent");
        sync(&mut oob, &bands, &[]);
        assert!(oob.guard_of(TribeId(1)).is_none());
        assert_eq!(oob.units.len(), 1);
    }

    #[test]
    fn a_citys_guard_is_named_for_the_city() {
        let mut oob = OrderOfBattle::default();
        let bands = [band(1, 10), band(2, 10)];
        sync(&mut oob, &bands, &[tribe(1, &[1, 2], Some("Rushford"))]);
        let guard = oob.guard_of(TribeId(1)).unwrap();
        let config = ArmyConfig::default();
        let names = ArmyNames::new(&config, None, BTreeMap::new());
        assert_eq!(oob.unit_name(guard, &names), "Rushford City Guard");
    }

    #[test]
    fn a_people_learns_a_size_after_the_battles_and_its_guard_grows_squad_to_platoon() {
        let config = ArmyConfig::default();
        let mut oob = OrderOfBattle::default();
        let bands = [band(1, 10), band(2, 10)];
        let tribes = [tribe(1, &[1, 2], None)];
        sync(&mut oob, &bands, &tribes);
        let guard = oob.guard_of(TribeId(1)).unwrap();
        {
            let unit = oob.units.get_mut(&guard).unwrap();
            unit.warriors = 6;
        }
        for _ in 0..config.battles_per_size - 1 {
            oob.register_battle(FACTION, &config);
        }
        assert_eq!(oob.learned.get(&FACTION).copied().unwrap_or(0), 0);
        oob.register_battle(FACTION, &config);
        assert_eq!(oob.learned.get(&FACTION).copied(), Some(1));
        sync(&mut oob, &bands, &tribes);
        let unit = oob.get(guard).unwrap();
        assert_eq!(unit.level, 1, "the guard is a Platoon now");
        assert_eq!(unit.warriors, 0);
        assert_eq!(unit.band, None);
        let kids = oob.children(guard);
        assert_eq!(kids.len(), 1);
        let squad = oob.get(kids[0]).unwrap();
        assert_eq!(
            (squad.kind, squad.level, squad.warriors),
            (UnitKind::Squad, 0, 6)
        );
        assert_eq!(squad.band, Some(BandId(1)));
        let names = ArmyNames::new(&config, None, BTreeMap::new());
        assert_eq!(oob.unit_name(kids[0], &names), "1st Squad");
    }

    #[test]
    fn a_tribes_guard_stops_at_its_cap_and_a_city_goes_one_size_further() {
        let config = ArmyConfig::default();
        let mut oob = OrderOfBattle::default();
        let bands = [band(1, 10), band(2, 10)];
        oob.ladders.insert(FACTION, "modern".to_string());
        oob.learned.insert(FACTION, 6);
        sync(&mut oob, &bands, &[tribe(1, &[1, 2], None)]);
        let guard = oob.guard_of(TribeId(1)).unwrap();
        assert_eq!(oob.get(guard).unwrap().level, config.guard_cap_tribe);
        sync(&mut oob, &bands, &[tribe(1, &[1, 2], Some("Rushford"))]);
        assert_eq!(oob.get(guard).unwrap().level, config.guard_cap_city);
        let mut at = guard;
        while let Some(child) = oob.children(at).first().copied() {
            let (parent, child_unit) = (oob.get(at).unwrap(), oob.get(child).unwrap());
            assert_eq!(child_unit.level + 1, parent.level);
            at = child;
        }
        assert_eq!(oob.get(at).unwrap().kind, UnitKind::Squad);
    }

    #[test]
    fn a_squad_whose_home_band_leaves_the_tribe_is_disbanded_and_the_guard_keeps_one() {
        let mut oob = OrderOfBattle::default();
        oob.ladders.insert(FACTION, "modern".to_string());
        oob.learned.insert(FACTION, 1);
        let bands = [band(1, 10), band(2, 10), band(3, 10)];
        sync(&mut oob, &bands, &[tribe(1, &[1, 2, 3], None)]);
        let guard = oob.guard_of(TribeId(1)).unwrap();
        let first = oob.children(guard)[0];
        let second = oob.create(FACTION, Some(guard), UnitKind::Squad, 0, Some(BandId(3)));
        sync(&mut oob, &bands, &[tribe(1, &[1, 2], None)]);
        assert!(oob.get(second).is_none(), "its home band left");
        assert!(oob.get(first).is_some());
    }

    /// A plan with each band's camp on its own tile along the first row, one hex a turn.
    fn plan_at(tick: u64, camps: &[(u64, u32)]) -> super::super::StationPlan {
        super::super::StationPlan {
            tick,
            tiles: camps
                .iter()
                .map(|(band, x)| (BandId(*band), UVec2::new(*x, 0)))
                .collect(),
            grid_width: 64,
            wrap: false,
            tiles_per_turn: 1,
            headquarters_people: Vec::new(),
        }
    }

    fn sync_with(
        oob: &mut OrderOfBattle,
        bands: &[BandFacts],
        tribes: &[TribeFacts],
        plan: &super::super::StationPlan,
    ) {
        oob.sync(
            bands,
            tribes,
            &ArmyConfig::default(),
            &|_| "modern".to_string(),
            plan,
        );
    }

    fn the_squad(oob: &OrderOfBattle) -> UnitId {
        oob.guard_of(TribeId(1)).expect("the guard")
    }

    #[test]
    fn a_walk_lands_on_the_turn_it_arrives_and_not_before() {
        use super::super::StationWalk;
        let mut oob = OrderOfBattle::default();
        let bands = [band(1, 10), band(2, 14), band(3, 12)];
        let tribes = [tribe(1, &[1, 2, 3], None)];
        sync_with(
            &mut oob,
            &bands,
            &tribes,
            &plan_at(0, &[(1, 0), (2, 1), (3, 4)]),
        );
        let squad = the_squad(&oob);
        oob.units.get_mut(&squad).unwrap().station_walk = Some(StationWalk {
            from: BandId(2),
            to: BandId(3),
            since_turn: 0,
            arrives_turn: 3,
        });
        sync_with(
            &mut oob,
            &bands,
            &tribes,
            &plan_at(2, &[(1, 0), (2, 1), (3, 4)]),
        );
        assert_eq!(oob.get(squad).unwrap().stands_at(), None, "still walking");
        sync_with(
            &mut oob,
            &bands,
            &tribes,
            &plan_at(3, &[(1, 0), (2, 1), (3, 4)]),
        );
        let unit = oob.get(squad).unwrap();
        assert_eq!(unit.station, Some(BandId(3)));
        assert_eq!(unit.station_walk, None);
        assert_eq!(unit.stands_at(), Some(BandId(3)));
        assert_eq!(unit.band, Some(BandId(2)), "the home band never changes");
    }

    #[test]
    fn a_station_that_left_the_tribe_sends_the_unit_back_to_the_best_home() {
        let mut oob = OrderOfBattle::default();
        let bands = [band(1, 10), band(2, 14), band(3, 12)];
        let plan = plan_at(0, &[(1, 0), (2, 1), (3, 4)]);
        sync_with(&mut oob, &bands, &[tribe(1, &[1, 2, 3], None)], &plan);
        let squad = the_squad(&oob);
        assert_eq!(oob.get(squad).unwrap().band, Some(BandId(2)));
        oob.units.get_mut(&squad).unwrap().station = Some(BandId(3));
        // Band 3 leaves the tribe: its station is gone, and the best home is the home band itself.
        sync_with(&mut oob, &bands, &[tribe(1, &[1, 2], None)], &plan);
        let unit = oob.get(squad).unwrap();
        assert_eq!(
            unit.station, None,
            "it no longer stands at a band outside the tribe"
        );
        assert_eq!(unit.stands_at(), Some(BandId(2)));
        // Band 1 now has the most workers: a unit stationed at band 3 walks to it from band 3's camp.
        let bands = [band(1, 30), band(2, 14), band(3, 12)];
        oob.units.get_mut(&squad).unwrap().station = Some(BandId(3));
        sync_with(&mut oob, &bands, &[tribe(1, &[1, 2], None)], &plan);
        let unit = oob.get(squad).unwrap();
        let walk = unit.station_walk.expect("it walks to the best home");
        assert_eq!(walk.to, BandId(1), "the band with the most workers");
        assert_eq!(unit.stands_at(), None, "walking defends no camp");
    }

    #[test]
    fn a_walk_whose_target_left_the_tribe_is_re_pointed() {
        use super::super::StationWalk;
        let mut oob = OrderOfBattle::default();
        let bands = [band(1, 10), band(2, 14), band(3, 12)];
        let plan = plan_at(0, &[(1, 0), (2, 1), (3, 4)]);
        sync_with(&mut oob, &bands, &[tribe(1, &[1, 2, 3], None)], &plan);
        let squad = the_squad(&oob);
        oob.units.get_mut(&squad).unwrap().station_walk = Some(StationWalk {
            from: BandId(2),
            to: BandId(3),
            since_turn: 0,
            arrives_turn: 9,
        });
        sync_with(&mut oob, &bands, &[tribe(1, &[1, 2], None)], &plan);
        let unit = oob.get(squad).unwrap();
        assert_ne!(
            unit.station_walk.map(|walk| walk.to),
            Some(BandId(3)),
            "the walk no longer heads for a band outside the tribe"
        );
    }
}
