//! **A tribe's and a city's own name** (`.claude/rules/core_sim/band-names.md` -> "Tribe and city
//! names"): the pool it is drawn from, the one world-wide counter that walks it, and the
//! `tribe_rename` verb's sim half.
//!
//! A tribe is named "`<X>` tribe" and the city that grows from it "`<X>`". `X` is its own name,
//! never a member band's. The catalog is the faction pool's shape: loaded from
//! `data/tribe_names.json` on the shared boot seam ([`crate::config_load`]) with a
//! `TRIBE_NAMES_PATH` override, validated and permuted by the band pool's own primitives.

use std::{
    collections::BTreeSet,
    fs, io,
    path::{Path, PathBuf},
    sync::Arc,
};

use bevy::ecs::system::SystemParam;
use bevy::prelude::*;
use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::{
    band_names::{permuted_name, validate_name_pool, NamePoolFault},
    city::{CityId, CityRegistry},
    components::{BandId, BandName, PopulationCohort, ResidentBand},
    config_load::{load_config_from_env, ConfigLoadError},
    hashing::splitmix64,
    leadership_config::LeadershipConfigHandle,
    orders::FactionId,
    resources::SimulationConfig,
    tribe::{TribeId, TribeRegistry},
    tribe_levy::{refuse, TribeRefusal},
};

pub const BUILTIN_TRIBE_NAMES: &str = include_str!("data/tribe_names.json");

/// XOR sub-seed salt for the world's tribe-name permutation (`map_seed ^ TRIBE_NAME_SALT`), on the
/// repo's domain-subseed convention (cf. [`crate::band_names::BAND_NAME_SALT`]).
pub const TRIBE_NAME_SALT: u64 = 0x7A1B_E5C3_94D0_2F6B;

/// The suffix a tribe's name carries after its own name.
const TRIBE_NAME_SUFFIX: &str = " tribe";

/// The word a city's name is shown with ("Velmar City"); a player who types it in a rename means
/// the bare name.
pub(crate) const CITY_NAME_SUFFIX: &str = " City";

/// "`<bare>` tribe".
pub fn tribe_label(bare: &str) -> String {
    format!("{bare}{TRIBE_NAME_SUFFIX}")
}

/// A tribe's own name without its " tribe" suffix: what its city is called.
pub fn bare_name(tribe_name: &str) -> &str {
    tribe_name
        .strip_suffix(TRIBE_NAME_SUFFIX)
        .unwrap_or(tribe_name)
}

/// A typed name as the bare name it means: spaces collapsed, one trailing " tribe" or " City"
/// (any case) dropped.
fn typed_bare_name(raw: &str) -> String {
    let collapsed = raw.split_whitespace().collect::<Vec<_>>().join(" ");
    let lower = collapsed.to_lowercase();
    for suffix in [TRIBE_NAME_SUFFIX, CITY_NAME_SUFFIX] {
        if lower == suffix.trim_start().to_lowercase() {
            return String::new();
        }
        if lower.ends_with(&suffix.to_lowercase()) {
            let kept = collapsed.chars().count() - suffix.chars().count();
            return collapsed.chars().take(kept).collect();
        }
    }
    collapsed
}

/// Whether two names are one name to a player.
fn same_name(a: &str, b: &str) -> bool {
    a.to_lowercase() == b.to_lowercase()
}

/// The curated pool of tribe names, in file order. **File order is an index space, not a
/// ranking.**
#[derive(Resource, Debug, Clone, Deserialize)]
pub struct TribeNameCatalog {
    names: Vec<String>,
}

impl TribeNameCatalog {
    pub fn builtin() -> Arc<Self> {
        Arc::new(
            Self::from_json_str(BUILTIN_TRIBE_NAMES).expect("builtin tribe names should be valid"),
        )
    }

    /// Parse **and validate**: an empty or repeating pool is refused, on the band pool's rule.
    pub fn from_json_str(json: &str) -> Result<Self, TribeNamesError> {
        let catalog: Self = serde_json::from_str(json)?;
        validate_name_pool(&catalog.names).map_err(|fault| match fault {
            NamePoolFault::Empty => TribeNamesError::Empty,
            NamePoolFault::Duplicate(name) => TribeNamesError::Duplicate(name),
        })?;
        Ok(catalog)
    }

    pub fn from_file(path: &Path) -> Result<Self, TribeNamesError> {
        let contents = fs::read_to_string(path).map_err(|source| TribeNamesError::Read {
            path: path.to_path_buf(),
            source,
        })?;
        Self::from_json_str(&contents)
    }

    pub fn names(&self) -> &[String] {
        &self.names
    }

    pub fn len(&self) -> usize {
        self.names.len()
    }

    pub fn is_empty(&self) -> bool {
        self.names.is_empty()
    }

    /// The `slot`th name of the world generated from `map_seed`.
    pub fn name_for_slot(&self, map_seed: u64, slot: u32) -> String {
        permuted_name(
            &self.names,
            splitmix64(map_seed ^ TRIBE_NAME_SALT),
            slot as usize,
        )
    }
}

#[derive(Debug, Error)]
pub enum TribeNamesError {
    #[error("failed to read tribe names from {path:?}: {source}")]
    Read {
        path: PathBuf,
        #[source]
        source: io::Error,
    },
    #[error("failed to parse tribe names: {0}")]
    Parse(#[from] serde_json::Error),
    #[error("tribe name catalog is empty; every tribe would be nameless")]
    Empty,
    #[error("tribe name catalog repeats {0:?}; two tribes could share a name")]
    Duplicate(String),
}

impl ConfigLoadError for TribeNamesError {
    /// Only a genuinely absent file is a benign absence.
    fn is_not_found(&self) -> bool {
        matches!(self, Self::Read { source, .. } if source.kind() == io::ErrorKind::NotFound)
    }
}

/// Handle for accessing the tribe name catalog.
#[derive(Resource, Debug, Clone)]
pub struct TribeNameCatalogHandle(pub Arc<TribeNameCatalog>);

impl TribeNameCatalogHandle {
    pub fn new(catalog: Arc<TribeNameCatalog>) -> Self {
        Self(catalog)
    }

    pub fn get(&self) -> Arc<TribeNameCatalog> {
        Arc::clone(&self.0)
    }
}

impl Default for TribeNameCatalogHandle {
    fn default() -> Self {
        Self(TribeNameCatalog::builtin())
    }
}

/// Metadata about the tribe name catalog source.
#[derive(Resource, Debug, Clone, Default)]
pub struct TribeNameCatalogMetadata {
    path: Option<PathBuf>,
}

impl TribeNameCatalogMetadata {
    pub fn new(path: Option<PathBuf>) -> Self {
        Self { path }
    }

    pub fn path(&self) -> Option<&PathBuf> {
        self.path.as_ref()
    }
}

/// Load the tribe name catalog from the environment (`TRIBE_NAMES_PATH`) or the default data path.
/// Only an absent *default* path falls back to the builtin.
pub fn load_tribe_names_from_env() -> (Arc<TribeNameCatalog>, TribeNameCatalogMetadata) {
    let (catalog, source) = load_config_from_env(
        "TRIBE_NAMES_PATH",
        "tribe_names",
        "src/data/tribe_names.json",
        TribeNameCatalog::builtin,
        TribeNameCatalog::from_file,
    );
    (catalog, TribeNameCatalogMetadata::new(source))
}

/// **The world's one tribe-name counter** - one for every people, so two peoples never share a
/// tribe or city name. Checkpoint state (`SimState::tribe_names`).
#[derive(Resource, Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct TribeNameAllocator {
    next_slot: u32,
    /// Every name a tribe or city has ever held, lower-cased: minting passes over them, so a
    /// dissolved tribe's name (minted, typed or from a scenario) is never handed out again.
    taken: BTreeSet<String>,
}

impl TribeNameAllocator {
    /// The next name of the pool no tribe or city has held. Terminates: slots spell distinct
    /// names and the taken set is finite.
    pub fn mint(&mut self, map_seed: u64, catalog: &TribeNameCatalog) -> String {
        loop {
            let name = catalog.name_for_slot(map_seed, self.next_slot);
            self.next_slot += 1;
            if self.take(&name) {
                return name;
            }
        }
    }

    /// Record `name` as held. `false` when it already was.
    pub fn take(&mut self, name: &str) -> bool {
        self.taken.insert(name.to_lowercase())
    }
}

/// What a system needs to mint a tribe or city name.
#[derive(SystemParam)]
pub struct TribeNaming<'w> {
    names: ResMut<'w, TribeNameAllocator>,
    catalog: Option<Res<'w, TribeNameCatalogHandle>>,
    sim: Res<'w, SimulationConfig>,
}

impl TribeNaming<'_> {
    /// Mint one bare name.
    pub fn mint(&mut self) -> String {
        let catalog = self
            .catalog
            .as_ref()
            .map(|handle| handle.get())
            .unwrap_or_else(TribeNameCatalog::builtin);
        self.names.mint(self.sim.map_seed, &catalog)
    }
}

/// [`TribeNaming::mint`] from a whole `World`.
pub(crate) fn mint_in_world(world: &mut World) -> String {
    let map_seed = world.resource::<SimulationConfig>().map_seed;
    let catalog = world
        .get_resource::<TribeNameCatalogHandle>()
        .map(TribeNameCatalogHandle::get)
        .unwrap_or_else(TribeNameCatalog::builtin);
    world
        .resource_mut::<TribeNameAllocator>()
        .mint(map_seed, &catalog)
}

/// **May the tribe / city `own_tribe` / `own_city` of `faction` be called `raw`?** Returns the
/// bare name, or the refusal. The one check the verb and a scenario's `name` share.
pub fn check_new_name(
    world: &mut World,
    faction: FactionId,
    own_tribe: Option<TribeId>,
    own_city: Option<CityId>,
    raw: &str,
) -> Result<String, TribeRefusal> {
    let name = typed_bare_name(raw);
    if name.is_empty() {
        return refuse("empty_name", "Give a name.");
    }
    let max = world
        .resource::<LeadershipConfigHandle>()
        .get()
        .tribe_name_max_chars as usize;
    if name.chars().count() > max {
        return refuse(
            "name_too_long",
            format!("A name is at most {max} characters."),
        );
    }
    let another_tribe = world.resource::<TribeRegistry>().iter().any(|tribe| {
        Some(tribe.id) != own_tribe && same_name(bare_name(&tribe.name), name.as_str())
    });
    let another_city = world
        .resource::<CityRegistry>()
        .iter()
        .any(|city| Some(city.id) != own_city && same_name(&city.name, &name));
    if another_tribe || another_city {
        return refuse(
            "name_taken",
            format!("Another tribe or city is already called {name}."),
        );
    }
    let a_band = world
        .query::<(&PopulationCohort, &BandName)>()
        .iter(world)
        .any(|(cohort, band)| cohort.faction == faction && same_name(&band.0, &name));
    if a_band {
        return refuse(
            "name_is_a_band",
            format!("{name} is already the name of one of your bands."),
        );
    }
    Ok(name)
}

/// **`tribe_rename <faction> <band> <name...>`'s sim half**: rename the band's tribe and, when the
/// band is a ward, its city - together, so the two always share a name. A guard title derived
/// from them follows at once; a unit the player named keeps its name. Returns the feed line.
pub fn rename_tribe(
    world: &mut World,
    faction: FactionId,
    band: BandId,
    raw: &str,
) -> Result<String, TribeRefusal> {
    let band_name = world
        .query_filtered::<(&BandId, &PopulationCohort, Option<&BandName>), With<ResidentBand>>()
        .iter(world)
        .find(|(id, cohort, _)| **id == band && cohort.faction == faction)
        .map(|(_, _, name)| {
            name.map(|n| n.0.clone())
                .unwrap_or_else(|| crate::systems::band_label(band))
        });
    let Some(band_name) = band_name else {
        return refuse(
            "no_such_band",
            format!(
                "{} is not one of your bands.",
                crate::systems::band_label(band)
            ),
        );
    };
    let tribes = world.resource::<TribeRegistry>();
    let cities = world.resource::<CityRegistry>();
    let band_tribe = tribes.tribe_of(band).map(|tribe| tribe.id);
    let city_id = cities
        .city_of(band)
        .or_else(|| band_tribe.and_then(|tribe| cities.city_of_tribe(tribe)))
        .map(|city| city.id);
    let tribe_id = band_tribe.or_else(|| {
        city_id
            .and_then(|id| cities.get(id)?.tribe)
            .filter(|tribe| tribes.get(*tribe).is_some())
    });
    if tribe_id.is_none() && city_id.is_none() {
        return refuse(
            "band_not_in_tribe",
            format!("{band_name} is in no tribe or city."),
        );
    }
    let name = check_new_name(world, faction, tribe_id, city_id, raw)?;

    let old_city = city_id.and_then(|id| {
        let mut cities = world.resource_mut::<CityRegistry>();
        let city = cities.get_mut(id)?;
        Some(std::mem::replace(&mut city.name, name.clone()))
    });
    let old_tribe = tribe_id.and_then(|id| {
        let mut tribes = world.resource_mut::<TribeRegistry>();
        let tribe = tribes.get_mut(id)?;
        Some(std::mem::replace(&mut tribe.name, tribe_label(&name)))
    });
    world.resource_mut::<TribeNameAllocator>().take(&name);
    crate::army::sync_order_of_battle_world(world);

    Ok(match (old_tribe, old_city) {
        (_, Some(old)) => format!("{old}{CITY_NAME_SUFFIX} is now {name}{CITY_NAME_SUFFIX}"),
        (old, None) => format!(
            "The {} is now the {}",
            old.unwrap_or_default(),
            tribe_label(&name)
        ),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;

    const TEST_MAP_SEED: u64 = 0x1029_3847_5665_7483;

    /// The fewest names the shipped pool holds.
    const SHIPPED_POOL_FLOOR: usize = 120;

    #[test]
    fn builtin_pool_is_single_words_and_disjoint_from_the_other_pools() {
        let catalog = TribeNameCatalog::builtin();
        assert!(catalog.len() >= SHIPPED_POOL_FLOOR);
        let others: HashSet<String> = crate::band_names::BandNameCatalog::builtin()
            .names()
            .iter()
            .chain(crate::faction_names::FactionNameCatalog::builtin().names())
            .map(|name| name.to_lowercase())
            .collect();
        for name in catalog.names() {
            assert!(
                !name.is_empty() && name.chars().all(char::is_alphabetic),
                "{name:?} must be one word of letters"
            );
            assert!(
                !others.contains(&name.to_lowercase()),
                "{name:?} is also a band or faction name"
            );
        }
    }

    #[test]
    fn a_duplicate_or_an_empty_pool_is_refused() {
        let dup = TribeNameCatalog::from_json_str(r#"{"names": ["Velmar", "Velmar"]}"#)
            .expect_err("a repeated name must not load");
        assert!(matches!(&dup, TribeNamesError::Duplicate(n) if n == "Velmar"));
        let empty = TribeNameCatalog::from_json_str(r#"{"names": []}"#)
            .expect_err("an empty pool must not load");
        assert!(matches!(empty, TribeNamesError::Empty));
    }

    #[test]
    fn minting_past_the_pool_stays_distinct_and_passes_over_a_taken_name() {
        let catalog = TribeNameCatalog::builtin();
        let mut allocator = TribeNameAllocator::default();
        let held = catalog.name_for_slot(TEST_MAP_SEED, 0);
        allocator.take(&held);
        let minted: Vec<String> = (0..catalog.len() * 2)
            .map(|_| allocator.mint(TEST_MAP_SEED, &catalog))
            .collect();
        let unique: HashSet<&str> = minted.iter().map(String::as_str).collect();
        assert_eq!(unique.len(), minted.len());
        assert!(!minted.contains(&held));
    }

    #[test]
    fn a_typed_name_loses_its_suffix() {
        for raw in ["Oskar", "  Oskar  tribe ", "Oskar City", "Oskar TRIBE"] {
            assert_eq!(typed_bare_name(raw), "Oskar", "{raw:?}");
        }
        for raw in ["   ", " City", "tribe"] {
            assert_eq!(typed_bare_name(raw), "", "{raw:?}");
        }
    }
}
