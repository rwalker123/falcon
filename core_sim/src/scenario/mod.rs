//! **Scenarios: a recipe for a world, not a world** (`docs/plan_scenarios.md`).
//!
//! A scenario file says *generate this seed, put a band of 150 here*, and the current code carries
//! the instructions out, so the file never goes stale the way a save does. Loading has two passes:
//!
//! 1. [`parse_scenario`] parses the file and resolves every name against the loaded configs, with no
//!    world built. **It collects every refusal**, so one load lists all of a file's faults.
//! 2. The server builds a candidate world with the setup installed before `Startup`
//!    ([`ScenarioSetup`]: worldgen spawns the scenario's bands in place of the profile's), then
//!    [`finish_scenario`] replays the file's command entries through [`crate::command_seam`].
//!
//! **Fail closed and whole**: any refusal drops the candidate and the previous world stays.
//!
//! Each section of the file is its own module (`bands`, `roads`), so two worktrees adding two sections
//! touch two files.

pub mod bands;
pub mod bench;
pub mod deposits;
pub mod herds;
pub mod labor;
pub mod pens;
pub mod rivals;
pub mod roads;
pub mod rungs;
pub mod tiles;
pub mod tribes;

use std::collections::{BTreeMap, BTreeSet};
use std::fmt;
use std::path::{Component, Path, PathBuf};
use std::sync::Arc;

use bevy::prelude::*;
use serde::{Deserialize, Serialize};
use sim_runtime::ConfigOverrideKind;

pub use bands::{
    Ages, BandEntry, FactionSection, FactionSetup, LarderEntry, Outfit, PoolLeader, ScenarioSetup,
    AGES_SUM_TOLERANCE,
};
pub use bench::BenchEntry;
pub use deposits::DepositEntry;
pub use herds::{HerdEntry, HerdOrigin, ScenarioHerdSetup};
pub use labor::LaborEntry;
pub use pens::PenEntry;
pub use rivals::RivalEntry;
pub use tiles::TileOverride;

use crate::command_seam::{
    apply_assign_labor, apply_band_order, apply_set_auto_craft, apply_set_starting_loadout,
    apply_work_priority, AssignLaborOrder,
};
use crate::components::BandId;
use crate::demographics_config::{DemographicsConfig, DemographicsConfigHandle};
use crate::equipment_config::{EquipmentConfig, EquipmentConfigHandle};
use crate::extraction_config::{ExtractionConfig, ExtractionConfigHandle};
use crate::fauna_config::{FaunaConfig, FaunaConfigHandle};
use crate::flora_config::{FloraConfig, FloraConfigHandle};
use crate::intensification::{LadderConfig, LadderConfigHandle};
use crate::labor_commands::BuildSourceRef;
use crate::map_preset::{MapPresets, MapPresetsHandle};
use crate::materials_config::{MaterialsConfig, MaterialsConfigHandle};
use crate::orders::FactionId;
use crate::recipes_config::{RecipesConfig, RecipesConfigHandle};
use crate::resources::SimulationConfig;
use crate::run_turn;
use crate::source_holders::ScenarioLaborReservations;
use crate::start_profile::{
    StartProfile, StartProfileKnowledgeTags, StartProfileKnowledgeTagsHandle, StartProfileLookup,
    StartProfiles, StartProfilesHandle,
};
use crate::starting_loadout::{
    KitAllocation, LoadoutSupply, LoadoutWindow, MaterialAllocation, StartingLoadout,
};
use crate::telling::{BeatCatalogHandle, BeatLedger};
use crate::world_roster::{apply_start_profile, seed_faction_roster};
use crate::{faction_start_land_fraction, granted_archetype_counts};

/// The path a refusal carries for the config layer as a whole (the per-kind refusals are
/// `config.<kind>`).
pub const CONFIG_REFUSAL_PATH: &str = "config";

/// The path a refusal carries when the file itself could not be read.
pub const FILE_REFUSAL_PATH: &str = "<file>";

/// The directory the Workbench's scenario verbs (`list_scenarios`, `read_scenario`,
/// `write_scenario`) work in, relative to the server's working directory (`run_stack.sh` runs the
/// server from the repo root). `load_scenario` takes any readable path and is not bound by it.
pub const SCENARIO_DIR: &str = "core_sim/scenarios";

/// The extension a scenario file must carry.
pub const SCENARIO_EXTENSION: &str = "json";

/// **The path the editor verbs accept, resolved lexically.** The path is read against `base` (the
/// server's working directory); `.` and `..` are folded without touching the disk, and the result
/// must be a file directly inside `base/SCENARIO_DIR` named `*.json`. Anything else is refused at
/// [`FILE_REFUSAL_PATH`] with the sentence the editor shows. Returns the path to open.
pub fn resolve_scenario_path(base: &Path, path: &str) -> Result<PathBuf, ScenarioRefusal> {
    let refuse = |why: String| ScenarioRefusal::new(FILE_REFUSAL_PATH, why);
    let dir = lexical_normalize(Path::new(SCENARIO_DIR)).ok_or_else(|| {
        refuse(format!(
            "the scenario directory '{SCENARIO_DIR}' is malformed"
        ))
    })?;
    let requested = Path::new(path);
    let relative = if requested.is_absolute() {
        requested
            .strip_prefix(base)
            .map_err(|_| {
                refuse(format!(
                    "'{path}' is outside the scenario directory '{SCENARIO_DIR}'"
                ))
            })?
            .to_path_buf()
    } else {
        requested.to_path_buf()
    };
    let normal = lexical_normalize(&relative).ok_or_else(|| {
        refuse(format!(
            "'{path}' climbs out of the scenario directory '{SCENARIO_DIR}'"
        ))
    })?;
    if normal.parent() != Some(dir.as_path()) {
        return Err(refuse(format!(
            "'{path}' is not a file directly inside the scenario directory '{SCENARIO_DIR}'"
        )));
    }
    if normal.extension().and_then(|ext| ext.to_str()) != Some(SCENARIO_EXTENSION) {
        return Err(refuse(format!(
            "'{path}' is not a scenario file: it must end in '.{SCENARIO_EXTENSION}'"
        )));
    }
    Ok(base.join(normal))
}

/// **The path `read_scenario` accepts: the fixture directory's, or the export directory's.**
/// `export_dir` is where `export_scenario` writes (the server resolves it from `SIM_SCENARIO_DIR`),
/// relative to `base` or absolute. A path that fits neither is refused with the fixture
/// directory's sentence. `write_scenario` does NOT use this: it takes [`resolve_scenario_path`]
/// alone, because an export is trimmed in the editor and saved as a reviewed fixture.
pub fn resolve_scenario_read_path(
    base: &Path,
    export_dir: &Path,
    path: &str,
) -> Result<PathBuf, ScenarioRefusal> {
    resolve_scenario_path(base, path)
        .or_else(|refusal| resolve_export_path(base, export_dir, path).ok_or(refusal))
}

/// `path` as a `*.json` file directly inside `export_dir`, both read against `base` and folded
/// lexically. `None` when it is anywhere else.
fn resolve_export_path(base: &Path, export_dir: &Path, path: &str) -> Option<PathBuf> {
    let dir = normalize_rooted(&base.join(export_dir))?;
    let file = normalize_rooted(&base.join(path))?;
    let in_dir = file.parent() == Some(dir.as_path());
    let is_scenario = file.extension().and_then(|ext| ext.to_str()) == Some(SCENARIO_EXTENSION);
    (in_dir && is_scenario).then_some(file)
}

/// Like [`lexical_normalize`] but keeps a root or drive prefix, for a path that may be absolute.
fn normalize_rooted(path: &Path) -> Option<PathBuf> {
    let mut out = PathBuf::new();
    for component in path.components() {
        match component {
            Component::CurDir => {}
            Component::ParentDir => {
                if !out.pop() {
                    return None;
                }
            }
            Component::Normal(part) => out.push(part),
            Component::RootDir | Component::Prefix(_) => out.push(component.as_os_str()),
        }
    }
    Some(out)
}

/// The `*.json` files directly in the export directory, sorted, each spelled `<export_dir>/<name>`
/// (as the server was configured, so it is a path [`resolve_scenario_read_path`] accepts). A
/// directory that is absent or unreadable lists nothing.
pub fn list_export_files(base: &Path, export_dir: &Path) -> Vec<String> {
    let Ok(entries) = std::fs::read_dir(base.join(export_dir)) else {
        return Vec::new();
    };
    let mut names: Vec<String> = entries
        .filter_map(Result::ok)
        .filter(|entry| entry.file_type().is_ok_and(|kind| kind.is_file()))
        .filter_map(|entry| entry.file_name().into_string().ok())
        .filter(|name| {
            Path::new(name).extension().and_then(|ext| ext.to_str()) == Some(SCENARIO_EXTENSION)
        })
        .collect();
    names.sort();
    names
        .into_iter()
        .map(|name| export_dir.join(name).to_string_lossy().into_owned())
        .collect()
}

/// Fold `.` and `..` out of a relative path without touching the disk. `None` when a `..` would
/// climb above the path's own start, or the path is rooted.
fn lexical_normalize(path: &Path) -> Option<PathBuf> {
    let mut out = PathBuf::new();
    for component in path.components() {
        match component {
            Component::CurDir => {}
            Component::ParentDir => {
                if !out.pop() {
                    return None;
                }
            }
            Component::Normal(part) => out.push(part),
            Component::RootDir | Component::Prefix(_) => return None,
        }
    }
    Some(out)
}

/// **The scenario files the editor can open**: every `*.json` directly in `base/SCENARIO_DIR`,
/// sorted, spelled `SCENARIO_DIR/<name>` so each is a path `read_scenario` and `write_scenario`
/// accept. A directory that cannot be read lists nothing.
pub fn list_scenario_files(base: &Path) -> Vec<String> {
    let Ok(entries) = std::fs::read_dir(base.join(SCENARIO_DIR)) else {
        return Vec::new();
    };
    let mut names: Vec<String> = entries
        .filter_map(Result::ok)
        .filter(|entry| entry.file_type().is_ok_and(|kind| kind.is_file()))
        .filter_map(|entry| entry.file_name().into_string().ok())
        .filter(|name| {
            Path::new(name).extension().and_then(|ext| ext.to_str()) == Some(SCENARIO_EXTENSION)
        })
        .collect();
    names.sort();
    names
        .into_iter()
        .map(|name| format!("{SCENARIO_DIR}/{name}"))
        .collect()
}

/// The scheme a public (built-in) scenario's path carries: `public:<file>.json`. It is a scheme,
/// never a filesystem path, so it can neither read nor escape the disk.
pub const PUBLIC_PATH_PREFIX: &str = "public:";

/// One built-in scenario: its file name and its text.
pub type PublicScenario = (&'static str, &'static str);

/// **The scenarios that ship in every build**, `core_sim/scenarios/public/*.json` sorted by file
/// name, built into the server by `build.rs` (a shipped server has no repo on disk).
pub fn public_scenarios() -> &'static [PublicScenario] {
    include!(concat!(env!("OUT_DIR"), "/public_scenarios.rs"))
}

/// The `public:<file>` path of a built-in scenario's file name.
pub fn public_scenario_path(file_name: &str) -> String {
    format!("{PUBLIC_PATH_PREFIX}{file_name}")
}

/// **Resolve a `public:` path against `table`.** `None` when `path` is not a `public:` path (the
/// caller reads it from disk); `Some(Ok(text))` for a built-in scenario; `Some(Err)` for a
/// `public:` name the table does not hold, refused at [`FILE_REFUSAL_PATH`]. The table is a
/// parameter so a test can drive it with a fixture table.
pub fn resolve_public_scenario<'a>(
    table: &'a [PublicScenario],
    path: &str,
) -> Option<Result<&'a str, ScenarioRefusal>> {
    let name = path.strip_prefix(PUBLIC_PATH_PREFIX)?;
    Some(
        table
            .iter()
            .find(|(file_name, _)| *file_name == name)
            .map(|(_, text)| *text)
            .ok_or_else(|| {
                ScenarioRefusal::new(FILE_REFUSAL_PATH, format!("no built-in scenario '{name}'"))
            }),
    )
}

/// **The menu's label for a scenario file**: its top-level `name` and `note` keys, or the file stem
/// and no note when the text does not parse or a key is absent. A deliberately lenient peek through
/// a plain `serde_json::Value`: the strict-loading rules (`deny_unknown_fields`, pass 1) belong to
/// `load_scenario`, which reports the file's real refusals when it is loaded.
pub fn scenario_label(text: &str, file_stem: &str) -> (String, String) {
    let value: Option<serde_json::Value> = serde_json::from_str(text).ok();
    let key = |key: &str| {
        value
            .as_ref()
            .and_then(|value| value.get(key))
            .and_then(|value| value.as_str())
            .map(str::to_string)
    };
    (
        key("name").unwrap_or_else(|| file_stem.to_string()),
        key("note").unwrap_or_default(),
    )
}

/// The file stem of `name` (`a.json` -> `a`), or `name` itself when it has none.
pub fn scenario_file_stem(name: &str) -> String {
    Path::new(name)
        .file_stem()
        .map(|stem| stem.to_string_lossy().into_owned())
        .unwrap_or_else(|| name.to_string())
}

/// **The scenario file's JSON Schema, generated from the structs `parse_scenario` deserializes**
/// (so a key added to any section appears here with no further edit). Subschemas are inlined: a
/// client walks one tree and resolves no `$ref`. Every object is `additionalProperties: false`
/// (`deny_unknown_fields`); `required` lists the keys the loader needs (an `Option` key may be
/// omitted or `null`). Pick extensions: `x-pick: "tile" | "band" | "herd"` on a value, and
/// `x-pick-tile: [x_key, y_key]` on an object whose tile is a key pair.
pub fn scenario_schema() -> serde_json::Value {
    let settings = schemars::generate::SchemaSettings::draft2020_12().with(|s| {
        s.inline_subschemas = true;
    });
    let schema = settings
        .into_generator()
        .into_root_schema_for::<ScenarioFile>();
    serde_json::to_value(schema).expect("a schema is JSON")
}

/// **One reason a scenario was refused**, named by where in the file it is.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ScenarioRefusal {
    /// `factions[0].bands[1].outfit.kits.big_gam`, `world.seed`, ...
    pub path: String,
    pub reason: String,
}

impl ScenarioRefusal {
    pub fn new(path: impl Into<String>, reason: impl Into<String>) -> Self {
        Self {
            path: path.into(),
            reason: reason.into(),
        }
    }
}

impl fmt::Display for ScenarioRefusal {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}: {}", self.path, self.reason)
    }
}

/// The scenario file.
#[derive(Debug, Clone, Deserialize, Serialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct ScenarioFile {
    pub name: String,
    pub note: String,
    pub world: WorldSection,
    pub factions: Vec<FactionSection>,
    /// The tile overrides, applied as a worldgen input. A required key: `[]` for none.
    pub tiles: Vec<tiles::TileOverride>,
    /// Wild herds placed or set. Required: an empty list is fine, an absent key is not.
    pub herds: Vec<HerdEntry>,
    /// World state, not a faction's: a deposit has no owner.
    pub deposits: Vec<DepositEntry>,
    /// The seats a dev launcher plays with an AI (`run_stack.sh --scenario`); the sim only checks
    /// them and applies nothing. A required key: `[]` for none.
    pub rivals: Vec<RivalEntry>,
    /// Config tuners this scenario's world is built on: a `ConfigOverrideKind` name (`settlement_stage`,
    /// `leadership`, ...) to a **sparse patch** object, the shape `set_config_override` takes. A
    /// required key: `{}` for none. Applied only to the world this file builds, never to the next
    /// `new_game` (see [`ScenarioPlan::with_config_layer`]).
    #[serde(deserialize_with = "unique_config_kinds")]
    #[schemars(with = "BTreeMap<String, serde_json::Map<String, serde_json::Value>>")]
    pub config: BTreeMap<String, serde_json::Value>,
    /// Optional, default `true` (the game's own new-game opening). `false` = the scenario opens
    /// mid-game: no band holds an open outfitting window, and the Telling's game-opening beats (the
    /// ones its catalog marks `opening`) never fire. A band `outfit` stated alongside it is exactly what that
    /// band set out with (replayed while the build's window is still open, then closed with the rest).
    #[serde(default = "default_opening", skip_serializing_if = "is_true")]
    pub opening: bool,
}

/// **`config` as a map that refuses a repeated kind**, for the reason `bands::unique_keys` exists:
/// serde_json's own map keeps the last of two equal keys without a word.
fn unique_config_kinds<'de, D>(
    deserializer: D,
) -> Result<BTreeMap<String, serde_json::Value>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    struct UniqueKinds;
    impl<'de> serde::de::Visitor<'de> for UniqueKinds {
        type Value = BTreeMap<String, serde_json::Value>;

        fn expecting(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
            f.write_str("an object of config kind to patch")
        }

        fn visit_map<A>(self, mut access: A) -> Result<Self::Value, A::Error>
        where
            A: serde::de::MapAccess<'de>,
        {
            let mut map = BTreeMap::new();
            while let Some((key, value)) = access.next_entry::<String, serde_json::Value>()? {
                if map.contains_key(&key) {
                    return Err(serde::de::Error::custom(format!("'{key}' is listed twice")));
                }
                map.insert(key, value);
            }
            Ok(map)
        }
    }
    deserializer.deserialize_map(UniqueKinds)
}

/// **The `config` patches the live world was built from**, kept so `export_scenario` writes them back.
/// Not part of `SimState`, a save or a snapshot (like [`ScenarioSetup`]): a save never carries
/// config, only its fingerprint, so a world loaded from a save has none and exports `config: {}`.
#[derive(Resource, Debug, Clone, Default)]
pub struct ScenarioConfigPatches(pub BTreeMap<String, serde_json::Value>);

/// The default of [`ScenarioFile::opening`]: a scenario opens like a new game.
fn default_opening() -> bool {
    true
}

fn is_true(value: &bool) -> bool {
    *value
}

/// The `new_game` arguments, every one required.
#[derive(Debug, Clone, Deserialize, Serialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct WorldSection {
    pub preset: String,
    pub width: u32,
    pub height: u32,
    /// Never `0`: `new_game` reads `0` as "pick a random seed", and a scenario names a real one.
    pub seed: u64,
    pub profile: String,
    #[serde(deserialize_with = "bands::unique_keys")]
    #[schemars(with = "BTreeMap<String, u32>")]
    pub archetypes: BTreeMap<String, u32>,
}

/// **The configs pass 1 resolves names against.**
pub struct ScenarioContext {
    pub presets: Arc<MapPresets>,
    pub profiles: Arc<StartProfiles>,
    pub tags: Arc<StartProfileKnowledgeTags>,
    pub demographics: Arc<DemographicsConfig>,
    pub equipment: Arc<EquipmentConfig>,
    pub materials: Arc<MaterialsConfig>,
    pub recipes: Arc<RecipesConfig>,
    pub ladder: Arc<LadderConfig>,
    pub flora: Arc<FloraConfig>,
    pub extraction: Arc<ExtractionConfig>,
    pub fauna: Arc<FaunaConfig>,
    pub carry: crate::carry::CarryConfig,
}

impl ScenarioContext {
    /// The configs the world holds now.
    pub fn from_world(world: &World) -> Self {
        Self {
            presets: world.resource::<MapPresetsHandle>().get(),
            profiles: world.resource::<StartProfilesHandle>().get(),
            tags: world.resource::<StartProfileKnowledgeTagsHandle>().get(),
            demographics: world.resource::<DemographicsConfigHandle>().get(),
            equipment: world.resource::<EquipmentConfigHandle>().get(),
            materials: world.resource::<MaterialsConfigHandle>().get(),
            recipes: world.resource::<RecipesConfigHandle>().get(),
            ladder: world.resource::<LadderConfigHandle>().get(),
            flora: world.resource::<FloraConfigHandle>().get(),
            extraction: world.resource::<ExtractionConfigHandle>().get(),
            fauna: world.resource::<FaunaConfigHandle>().get(),
            carry: world
                .resource::<crate::expedition_config::ExpeditionConfigHandle>()
                .get()
                .carry
                .clone(),
        }
    }
}

/// **A scenario that passed pass 1**: the file, and the start profile its `world` names.
#[derive(Debug, Clone)]
pub struct ScenarioPlan {
    pub file: ScenarioFile,
    pub profile: StartProfile,
    /// The archetype counts the `world` section asks for, in catalog order, before the grid clamps
    /// them: a listed id takes its count, an unlisted one its unattended count.
    pub requested_counts: Vec<u32>,
    /// Each `config` entry merged into its kind's effective JSON and validated by pass 1, ready to
    /// be written as the scenario layer.
    pub config_layers: Vec<(ConfigOverrideKind, String)>,
}

impl ScenarioPlan {
    /// **Run `build` with this scenario's `config` live on this thread, and on no other.**
    ///
    /// The layer is thread-local and ends when `build` returns (the guard drops, the scratch files go),
    /// so a parallel test, a later `new_game` and a `load_game` all boot on the Workbench-staged or
    /// shipped config as before. Wrap the WHOLE candidate build: every `load_*_from_env`
    /// (`build_headless_app`, `load_simulation_config_for_new_world`) must run inside `build`.
    pub fn with_config_layer<R>(
        &self,
        build: impl FnOnce() -> R,
    ) -> Result<R, Vec<ScenarioRefusal>> {
        let specs: Vec<(&'static str, &'static str, &str)> = self
            .config_layers
            .iter()
            .map(|(kind, text)| {
                (
                    crate::config_override::spec_for(*kind).env_var,
                    kind.as_str(),
                    text.as_str(),
                )
            })
            .collect();
        let _guard = crate::config_load::enter_scenario_layer(&specs).map_err(|err| {
            vec![ScenarioRefusal::new(
                CONFIG_REFUSAL_PATH,
                format!("could not write the scenario's config layer: {err}"),
            )]
        })?;
        Ok(build())
    }

    /// The setup worldgen reads while it spawns.
    pub fn setup(&self) -> ScenarioSetup {
        ScenarioSetup::from_sections(&self.file.factions, &self.file.tiles)
    }
}

/// **Pass 1: parse the file and resolve every name, building nothing.**
///
/// A parse error is the one refusal there is (serde cannot go on past it). Past it, every fault is
/// collected.
pub fn parse_scenario(
    text: &str,
    ctx: &ScenarioContext,
) -> Result<ScenarioPlan, Vec<ScenarioRefusal>> {
    let file: ScenarioFile = match serde_json::from_str(text) {
        Ok(file) => file,
        Err(err) => {
            return Err(vec![ScenarioRefusal::new(
                format!("line {}, column {}", err.line(), err.column()),
                err.to_string(),
            )]);
        }
    };
    let mut refusals = Vec::new();
    let world = &file.world;
    if world.seed == 0 {
        refusals.push(ScenarioRefusal::new(
            "world.seed",
            "a scenario must name a seed (0 means a random one to new_game)",
        ));
    }
    if world.width == 0 {
        refusals.push(ScenarioRefusal::new("world.width", "the map needs a width"));
    }
    if world.height == 0 {
        refusals.push(ScenarioRefusal::new(
            "world.height",
            "the map needs a height",
        ));
    }
    if ctx.presets.get(&world.preset).is_none() {
        refusals.push(ScenarioRefusal::new(
            "world.preset",
            format!("'{}' is not a map preset", world.preset),
        ));
    }
    // **No `resolve_active_profile` here**: it falls back silently on an unknown id, and a scenario
    // that names a profile that is not there must be refused, not given another one.
    let profile = ctx.profiles.get(&world.profile).cloned();
    if profile.is_none() {
        refusals.push(ScenarioRefusal::new(
            "world.profile",
            format!("'{}' is not a start profile", world.profile),
        ));
    }
    let mut requested_counts = Vec::new();
    if let Some(profile) = &profile {
        let archetypes = &profile.overrides().archetypes;
        let mut picked = Vec::new();
        for (id, count) in &world.archetypes {
            if archetypes.iter().any(|archetype| &archetype.id == id) {
                picked.push(sim_runtime::ArchetypeCount {
                    id: id.clone(),
                    count: *count,
                });
            } else {
                refusals.push(ScenarioRefusal::new(
                    format!("world.archetypes.{id}"),
                    format!("'{id}' is not an archetype of the '{}' profile", profile.id),
                ));
            }
        }
        // The shared resolver `new_game` uses; every id was checked above, so it cannot refuse.
        if let Ok(counts) = crate::requested_archetype_counts(&picked, archetypes) {
            requested_counts = counts;
        }
    }
    let config_layers = check_config(&file.config, &mut refusals);
    bands::check(&file.factions, ctx, &mut refusals);
    bench::check(&file.factions, ctx, &mut refusals);
    tribes::check(&file.factions, ctx, &mut refusals);
    rungs::check(&file.factions, &file.herds, ctx, &mut refusals);
    labor::check(&file.factions, &file.herds, &file.world, ctx, &mut refusals);
    pens::check(&file.factions, &file.herds, &mut refusals);
    roads::check(&file.factions, &file.world, ctx, &mut refusals);
    tiles::check(
        &file.tiles,
        (file.world.width, file.world.height),
        ctx,
        &mut refusals,
    );
    let declared_bands: BTreeSet<&str> = file
        .factions
        .iter()
        .flat_map(|section| section.bands.iter().map(|band| band.id.as_str()))
        .collect();
    herds::check(
        &file.herds,
        &declared_bands,
        &file.world,
        ctx,
        &mut refusals,
    );
    deposits::check(&file.deposits, ctx, &mut refusals);
    rivals::check(&file.rivals, &file.factions, &mut refusals);
    match profile {
        Some(profile) if refusals.is_empty() => Ok(ScenarioPlan {
            file,
            profile,
            requested_counts,
            config_layers,
        }),
        _ => Err(refusals),
    }
}

/// **Pass 1 of the `config` section**: every entry names a [`ConfigOverrideKind`], is a JSON object,
/// and merges into that kind's current effective JSON into something the kind's own `from_json_str`
/// accepts (the body `set_config_override` runs). Each fault is a refusal at `config.<kind>`.
fn check_config(
    config: &BTreeMap<String, serde_json::Value>,
    refusals: &mut Vec<ScenarioRefusal>,
) -> Vec<(ConfigOverrideKind, String)> {
    let mut layers = Vec::new();
    for (name, patch) in config {
        let path = format!("{CONFIG_REFUSAL_PATH}.{name}");
        let Some(kind) = ConfigOverrideKind::from_wire_str(name) else {
            let known: Vec<&str> = ConfigOverrideKind::ALL.iter().map(|k| k.as_str()).collect();
            refusals.push(ScenarioRefusal::new(
                path,
                format!(
                    "'{name}' is not a config kind (one of: {})",
                    known.join(", ")
                ),
            ));
            continue;
        };
        match crate::config_override::merge_and_validate(kind, patch) {
            Ok(text) => layers.push((kind, text)),
            Err(err) => refusals.push(ScenarioRefusal::new(path, err.to_string())),
        }
    }
    layers
}

/// **Build the candidate world for a scenario that passed pass 1, and finish it: the ONE body the
/// server's `load_scenario` and the tests both run.**
///
/// `app` is a freshly built headless app with no Startup run yet. In order: the `world` section's
/// grid, preset and seed go into its config; the profile the file names is applied
/// ([`apply_start_profile`]); the roster is seated from the `world.archetypes` counts, clamped to
/// what the grid seats ([`granted_archetype_counts`]) and re-seeded everywhere the boot path derives
/// from it ([`seed_faction_roster`]); the [`ScenarioSetup`] is installed before Startup; the build
/// turn runs; and [`finish_scenario`] collects the refusals and replays the command entries. The
/// caller owns what follows (the swap-in).
pub fn build_scenario_world(
    app: &mut App,
    plan: &ScenarioPlan,
) -> Result<ScenarioApplied, Vec<ScenarioRefusal>> {
    // A `config` section only takes effect on a world whose configs loaded inside
    // `ScenarioPlan::with_config_layer`; an app built outside it would silently ignore the file's
    // tuning, so that is refused rather than built.
    if !plan.config_layers.is_empty() && !crate::config_load::scenario_layer_active() {
        return Err(vec![ScenarioRefusal::new(
            CONFIG_REFUSAL_PATH,
            "this scenario sets config, so its app must be built inside \
             ScenarioPlan::with_config_layer",
        )]);
    }
    app.insert_resource(ScenarioConfigPatches(plan.file.config.clone()));
    let world = &plan.file.world;
    let grid_size = UVec2::new(world.width, world.height);
    let land_fraction = {
        let presets = app.world.resource::<MapPresetsHandle>().get();
        faction_start_land_fraction(&presets, &world.preset)
    };
    {
        let mut config = app.world.resource_mut::<SimulationConfig>();
        config.grid_size = grid_size;
        config.map_preset_id = world.preset.clone();
        config.map_seed = world.seed;
    }
    let granted_counts = granted_archetype_counts(
        &plan.requested_counts,
        &plan.profile.overrides().archetypes,
        grid_size,
        land_fraction,
    );
    apply_start_profile(app, &plan.profile);
    seed_faction_roster(app, &granted_counts);
    app.insert_resource(plan.setup());
    app.insert_resource(ScenarioHerdSetup {
        herds: plan.file.herds.clone(),
    });
    // **A mid-game scenario never tells the opening.** The beats are retired in the ledger BEFORE the
    // build turn, because the Telling runs on that turn; a ledger entry also survives a save.
    if !plan.file.opening {
        let catalog = app.world.resource::<BeatCatalogHandle>().get();
        app.world
            .resource_mut::<BeatLedger>()
            .retire_opening_beats(&catalog);
    }
    run_turn(app);
    let applied = finish_scenario(&mut app.world, &plan.file.deposits)?;
    // The build pass opened the spawned bands' windows (and committed their default outfits); a
    // mid-game scenario closes them as the first turn advance would.
    if !plan.file.opening {
        app.world.resource_mut::<StartingLoadout>().close_all();
    }
    Ok(applied)
}

/// **How many decimal places an exported float keeps** (ages, larders, a herd's stock, a floor).
/// One constant for every float the export writes, so an exported value is already at the precision
/// the file holds it at and a second export of the reloaded world writes the same number.
pub const EXPORT_FLOAT_DECIMALS: i32 = 4;

/// The base the export's decimal rounding scales by.
const DECIMAL_BASE: f64 = 10.0;

/// A band's scenario id is `f<faction>_band<n>`: these are its two literal parts.
const BAND_ID_FACTION_PREFIX: &str = "f";
const BAND_ID_INDEX_INFIX: &str = "_band";
/// A herd's scenario id is `herd<n>`.
const HERD_ID_PREFIX: &str = "herd";

/// **Round an exported float to [`EXPORT_FLOAT_DECIMALS`] places.**
pub(crate) fn round_export(value: f32) -> f32 {
    let scale = DECIMAL_BASE.powi(EXPORT_FLOAT_DECIMALS);
    ((f64::from(value) * scale).round() / scale) as f32
}

/// The smallest positive value an exported float can hold: one unit of the last kept decimal place.
pub(crate) fn export_float_unit() -> f32 {
    DECIMAL_BASE.powi(-EXPORT_FLOAT_DECIMALS) as f32
}

/// **What `export_scenario` produced**: the file, and the lines naming what the live world holds that
/// the file cannot say.
#[derive(Debug, Clone)]
pub struct ScenarioExport {
    pub file: ScenarioFile,
    /// One line per thing left out. The same lines, joined, are `file.note`.
    pub notes: Vec<String>,
}

/// **One resident band the export saw**, with the id the file will name it by.
#[derive(Debug, Clone)]
pub(crate) struct ExportedBand {
    pub entity: Entity,
    /// `f<faction>_band<n>`, `n` the band's index among its faction's bands in ascending `BandId`
    /// order: the order a reload spawns them in, so the lowest id comes back first.
    pub scenario_id: String,
}

/// **The ids every section names a band or a herd by.** Positional, so an export of a reloaded
/// world writes the same ids: a runtime `BandId` or herd id does not survive a regeneration.
#[derive(Debug, Clone, Default)]
pub(crate) struct ExportIds {
    /// The exported factions' bands, in ascending `BandId` order.
    pub faction_bands: BTreeMap<FactionId, Vec<ExportedBand>>,
    /// Runtime `BandId` to its scenario id.
    pub bands: BTreeMap<BandId, String>,
    /// Runtime herd id to its scenario id (`herd<n>`).
    pub herds: BTreeMap<String, String>,
}

impl ExportIds {
    pub(crate) fn band(&self, band: BandId) -> Option<&str> {
        self.bands.get(&band).map(String::as_str)
    }

    pub(crate) fn herd(&self, runtime_id: &str) -> Option<&str> {
        self.herds.get(runtime_id).map(String::as_str)
    }

    /// The lowest exported faction: the one a road nobody keeps is filed under.
    pub(crate) fn first_faction(&self) -> Option<FactionId> {
        self.faction_bands.keys().next().copied()
    }
}

/// The scenario id of a faction's `index`-th band.
pub(crate) fn band_scenario_id(faction: FactionId, index: usize) -> String {
    format!(
        "{BAND_ID_FACTION_PREFIX}{}{BAND_ID_INDEX_INFIX}{index}",
        faction.0
    )
}

/// The scenario id of the `index`-th herd of the export order.
pub(crate) fn herd_scenario_id(index: usize) -> String {
    format!("{HERD_ID_PREFIX}{index}")
}

/// The one line the `tiles` section's export says: the live world does not remember its overrides.
const TILES_NOT_EXPORTED_NOTE: &str = "tile overrides are not exported";
/// The line a world holding a tribe writes: the file founds one only from its `tribes` section.
const TRIBES_NOT_EXPORTED_NOTE: &str =
    "tribes are not exported (nor the soldiers of their guards): a reload earns them again, or name them in a `tribes` section and each band's `soldiers`";

/// **The `world` section of the live game**: the arguments it was built from, read off the config the
/// build wrote them into.
fn export_world(world: &World) -> WorldSection {
    let config = world.resource::<SimulationConfig>();
    let archetypes = config
        .start_profile_overrides
        .archetypes
        .iter()
        .zip(
            config
                .start_archetype_assignment
                .counts(config.start_profile_overrides.archetypes.len()),
        )
        .map(|(archetype, count)| (archetype.id.clone(), count))
        .collect();
    WorldSection {
        preset: config.map_preset_id.clone(),
        width: config.grid_size.x,
        height: config.grid_size.y,
        seed: config.map_seed,
        profile: world.resource::<StartProfileLookup>().id.clone(),
        archetypes,
    }
}

/// **Walk the live world and write the scenario that rebuilds it** (`docs/plan_scenarios.md`
/// section 2.10).
///
/// Each section module's `export` writes what its keys can say and puts the rest in `notes`; nothing
/// live is dropped without a line. `name` is the file's stem. The world is not changed (it is `&mut`
/// only so the herd section can build the placement query its habitat check reads).
pub fn export_scenario(world: &mut World, name: &str) -> ScenarioExport {
    let mut notes: Vec<String> = Vec::new();
    let (mut herd_entries, herd_ids) = herds::export(world, &mut notes);
    let raid_targets: BTreeMap<String, BandId> = world
        .resource::<crate::HerdRegistry>()
        .herds
        .iter()
        .filter_map(|herd| Some((herd_ids.get(&herd.id)?.clone(), herd.raid_target?)))
        .collect();
    let world: &World = world;
    let world_section = export_world(world);
    let mut ids = bands::export_ids(world, &mut notes);
    ids.herds = herd_ids;
    for entry in &mut herd_entries {
        entry.raid_target = raid_targets
            .get(&entry.id)
            .and_then(|band| ids.band(*band))
            .map(str::to_string);
    }
    let mut factions = bands::export(world, &ids, &mut notes);
    let first_faction = ids.first_faction();
    let exported_factions: BTreeSet<FactionId> = factions
        .iter()
        .map(|section| FactionId(section.faction))
        .collect();
    for section in &mut factions {
        let faction = FactionId(section.faction);
        section.bench = bench::export(world, faction, &ids);
        section.labor = labor::export(world, faction, &ids, &mut notes);
        let mut rungs = rungs::export_held(world, faction, &ids, &mut notes);
        let (builds, pens) = rungs::export_builds_and_pens(world, faction, &ids, &mut notes);
        rungs.extend(builds);
        section.rungs = rungs;
        section.pens = pens;
        section.roads = roads::export(
            world,
            faction,
            first_faction == Some(faction),
            &exported_factions,
            &ids,
            &mut notes,
        );
    }
    let deposits = deposits::export(world);
    bands::export_unexpressed_leaders(world, &ids, &mut notes);
    bands::export_unexpressed(world, &mut notes);
    notes.push(TILES_NOT_EXPORTED_NOTE.to_string());
    if !world.resource::<crate::TribeRegistry>().is_empty() {
        notes.push(TRIBES_NOT_EXPORTED_NOTE.to_string());
    }
    let file = ScenarioFile {
        name: name.to_string(),
        note: notes.join("\n"),
        world: world_section,
        factions,
        tiles: Vec::new(),
        herds: herd_entries,
        deposits,
        rivals: Vec::new(),
        config: world
            .get_resource::<ScenarioConfigPatches>()
            .map(|patches| patches.0.clone())
            .unwrap_or_default(),
        opening: true,
    };
    ScenarioExport { file, notes }
}

/// **What a successful load built**: the scenario ids of the bands, for the sections that name one.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ScenarioApplied {
    pub bands: BTreeMap<String, BandId>,
    /// Scenario herd id to the runtime herd id, for placed and worldgen herds alike.
    pub herds: BTreeMap<String, String>,
}

/// **Pass 2, after the candidate's first turn has built the world: collect what worldgen could not
/// place, replay the command entries, and remove the setup.**
///
/// The replayed `outfit` goes through [`apply_set_starting_loadout`], the function the server's own
/// handler calls, so it replaces the default committed on the world-build pass under the carry cap,
/// and a refusal (`OverCarry` and the rest) names its entry with the handler's own reason.
pub fn finish_scenario(
    world: &mut World,
    deposits: &[DepositEntry],
) -> Result<ScenarioApplied, Vec<ScenarioRefusal>> {
    let Some(mut setup) = world.remove_resource::<ScenarioSetup>() else {
        return Ok(ScenarioApplied::default());
    };
    let herd_setup = world.remove_resource::<ScenarioHerdSetup>();
    let mut refusals = setup.take_refusals();
    // **Belief a tile stands with** (the `tiles` section's `belief`): added through the registry's
    // one seam (as the dead's stock, the source a standing cemetery is), before any band's anchor is
    // read.
    {
        let mut registry = world.resource_mut::<crate::BeliefRegistry>();
        for entry in &setup.tiles {
            for (source, amount) in entry.staged_belief() {
                if let Some(amount) = amount {
                    registry.add(
                        bevy::math::UVec2::new(entry.at[0], entry.at[1]),
                        source,
                        amount,
                    );
                }
            }
        }
    }
    // **A band opens at exactly what the file says.** The build turn fed, aged and buried the bands
    // the Startup seeding made, so each one's head-count, age shape and larder are stamped again from
    // the file, through the seeding's own body, before anything reads them (the outfit's carry counts
    // the larder).
    {
        let demographics = world.resource::<DemographicsConfigHandle>().get();
        let mut bands = world.query::<(&BandId, &mut crate::components::PopulationCohort)>();
        for (id, mut cohort) in bands.iter_mut(world) {
            if let Some(entry) = setup.band_entry(*id) {
                crate::systems::seed_scenario_band(&demographics, &mut cohort, entry);
            }
        }
    }
    // **A band the file says is led starts the leader afresh.** A big band can bank the practice for
    // a chief on the build turn, and that chief's first pass lists every source nobody holds yet,
    // ahead of the file's own labor rows (which would then be refused "already hunts"). So a
    // `leader: true` band's build-turn leadership is reset to the default and the chief's orders and
    // the rows they listed are dropped; `bands::apply_leaders` then appoints it where the labor
    // replay can see it. A band without the key keeps whatever the build turn gave it.
    {
        let mut bands = world.query::<(
            &BandId,
            &mut crate::leadership::BandLeadership,
            &mut crate::components::LaborAllocation,
        )>();
        let mut dismissed = Vec::new();
        for (id, mut leadership, mut allocation) in bands.iter_mut(world) {
            let led_by_file = setup
                .band_entry(*id)
                .is_some_and(|entry| entry.leader == Some(true));
            if !led_by_file || leadership.leader.is_none() {
                continue;
            }
            dismissed.push(leadership.clone());
            *leadership = crate::leadership::BandLeadership::default();
            let listed: Vec<_> = allocation
                .assignments
                .iter()
                .filter(|row| allocation.order_of_row(&row.target).is_some())
                .map(|row| row.target.clone())
                .collect();
            for target in &listed {
                allocation.drop_source_row(target);
            }
            allocation.orders.clear();
            allocation.order_rows.clear();
            allocation.adopt_pending.clear();
            allocation.handed_rows.clear();
            allocation.keep_shares.clear();
            allocation.keep_sustainable.clear();
            allocation.unannounced_takeover.clear();
        }
        let mut registry = world.resource_mut::<crate::leaders::LeaderRegistry>();
        for leadership in &dismissed {
            crate::leaders::dismiss_band_leader(&mut registry, leadership);
        }
    }
    // Herds are a setter (before the outfit replay). Every fit refusal is collected before any herd
    // or deposit is applied, so a refused file changes nothing.
    let (fitted, herd_refusals) = match &herd_setup {
        Some(herd_setup) => herds::fit(world, &herd_setup.herds, &setup.spawned),
        None => (Vec::new(), Vec::new()),
    };
    refusals.extend(herd_refusals);
    deposits::fit(world, deposits, &mut refusals);
    if !refusals.is_empty() {
        return Err(refusals);
    }
    let herds = herds::apply(world, fitted);
    deposits::apply(world, deposits, &mut refusals);
    // **Held rungs (the setters, plan section 2.8 step 5)**, faction order then file order, BEFORE
    // the outfit replay. Every refusal is collected; a refused entry does not stop the others.
    // A held working's rung and a deposit's stock both open the working through
    // `DepositRegistry::open`, so they compose in either order.
    for faction_setup in &setup.factions {
        rungs::apply_held(world, faction_setup, &herds, &mut refusals);
    }
    // Held roads are setters too: a keeper's labor row (`labor`) is replayed after them.
    roads::apply(world, &setup, &mut refusals);
    if !refusals.is_empty() {
        return Err(refusals);
    }
    for faction_setup in &setup.factions {
        let faction = faction_setup.faction;
        for (j, entry) in faction_setup.bands.iter().enumerate() {
            let Some(outfit) = &entry.outfit else {
                continue;
            };
            let Some(band) = setup.spawned.get(&entry.id).copied() else {
                continue;
            };
            // **Every scenario band that states an outfit has a window to state it in.** The game
            // opens one Grant window per faction (its lowest band); a band the file outfits beyond
            // that gets one of the same kind (its own carry, read live), opened here and nowhere
            // else, so the carry gate is the window's own.
            {
                let mut loadout = world.resource_mut::<StartingLoadout>();
                if !loadout.window(band).is_some_and(|window| window.open) {
                    loadout.open(
                        band,
                        LoadoutWindow::opened(LoadoutSupply::Grant { carry_budget: None }),
                    );
                }
            }
            let kits: Vec<KitAllocation> = outfit
                .kits
                .iter()
                .map(|(kit_id, count)| KitAllocation {
                    kit_id: kit_id.clone(),
                    count: *count,
                })
                .collect();
            let materials: Vec<MaterialAllocation> = outfit
                .materials
                .iter()
                .map(|(material_id, units)| MaterialAllocation {
                    material_id: material_id.clone(),
                    units: *units,
                })
                .collect();
            if let Err(refusal) =
                apply_set_starting_loadout(world, faction, band, &kits, &materials)
            {
                refusals.push(ScenarioRefusal::new(
                    format!("factions[{}].bands[{j}].outfit", faction_setup.file_index),
                    refusal.to_string(),
                ));
            }
        }
    }
    // **Settled stock after every outfit window, before auto-craft**: written straight into the
    // inventory, outside the carry cap, so it lands whether or not a window was ever open.
    bands::apply_stock(world, &setup);
    // **Auto-craft after the outfit, before labor**: the bench fills from the gear the outfit left.
    if !refusals.is_empty() {
        return Err(refusals);
    }
    for faction_setup in &setup.factions {
        for (j, entry) in faction_setup.bands.iter().enumerate() {
            if entry.auto_craft != Some(true) {
                continue;
            }
            let Some(band) = setup.spawned.get(&entry.id).copied() else {
                continue;
            };
            if let Err(refusal) = apply_set_auto_craft(world, faction_setup.faction, band.0, true) {
                refusals.push(ScenarioRefusal::new(
                    format!(
                        "factions[{}].bands[{j}].auto_craft",
                        faction_setup.file_index
                    ),
                    refusal.to_string(),
                ));
                return Err(refusals);
            }
        }
    }
    // **Leaders are a setter** (a `band_order` entry needs one), applied after the outfit and auto-craft
    // replays and immediately before labor: each of those restaffs its band, and a led band's restaff
    // runs its chief's managing pass, which lists every source no band holds yet, ahead of the file's
    // labor rows that hold them.
    //
    // **Reserve the sources the file's labor rows name** from here to the end of the labor replay, so
    // no chief's managing pass (a leader's appointment, a restaff, a row) lists a source a later
    // band's own row holds. The reservation is removed whichever way the replay ends.
    world.insert_resource(labor::reservations(&setup, &herds));
    bands::apply_leaders(world, &setup, &mut refusals);
    bands::apply_leader_pool(world, &setup);
    bands::apply_militia(world, &setup);
    if refusals.is_empty() {
        tribes::apply(world, &setup, &mut refusals);
    }
    if refusals.is_empty() {
        bands::apply_army_learning(world, &setup);
        bands::apply_soldiers(world, &setup, &mut refusals);
        bands::apply_wounded_soldiers(world, &setup, &mut refusals);
    }
    let labor_replay: Result<(), ()> = 'labor: {
        // **Labor after every faction's outfit** (plan section 2.8 step 6): the outfit is an ordinary
        // revision of the opening window, and a work row's gear is read against the outfit it ends up with.
        if !refusals.is_empty() {
            break 'labor Err(());
        }
        for faction_setup in &setup.factions {
            let faction = faction_setup.faction;
            for (k, entry) in faction_setup.labor.iter().enumerate() {
                let path = format!("factions[{}].labor[{k}]", faction_setup.file_index);
                let Some(band) = setup.spawned.get(entry.band()).copied() else {
                    refusals.push(ScenarioRefusal::new(
                        path,
                        format!("'{}' is not a band this scenario spawned", entry.band()),
                    ));
                    break 'labor Err(());
                };
                // The file names a herd by its scenario id; the verbs read the runtime one.
                let Some(entry) = labor::with_runtime_herd(entry, &herds) else {
                    refusals.push(ScenarioRefusal::new(
                        path,
                        "the herd this entry names was not applied",
                    ));
                    break 'labor Err(());
                };
                let entry = &entry;
                let result = match entry {
                    LaborEntry::AssignLabor(order) => apply_assign_labor(
                        world,
                        faction,
                        Some(band.0),
                        AssignLaborOrder {
                            role: order.role.clone(),
                            workers: order.workers,
                            target_x: order.target_x,
                            target_y: order.target_y,
                            fauna_id: order.fauna_id.clone(),
                            species: order.species.clone(),
                            floor: order.floor,
                            kit_id: order.kit_id.clone(),
                            take_species: order.take_species.clone(),
                            move_with_herd: order.move_with_herd,
                            leave_kill: order.leave_kill,
                        },
                    ),
                    LaborEntry::WorkPriority(order) => apply_work_priority(
                        world,
                        faction,
                        band.0,
                        BuildSourceRef {
                            target_x: order.target_x,
                            target_y: order.target_y,
                            herd_id: order.herd_id.clone(),
                            material: order.material.clone(),
                            branch: order.branch.clone(),
                        },
                        order.level.clone(),
                    ),
                    LaborEntry::BandOrder(order) => {
                        let Some((action, row)) = labor::band_order_wire(order) else {
                            refusals.push(ScenarioRefusal::new(
                                path,
                                "this band_order names no complete action",
                            ));
                            break 'labor Err(());
                        };
                        apply_band_order(world, faction, band.0, &order.kind, action, row)
                            .map(|_label| ())
                    }
                };
                if let Err(refusal) = result {
                    // **A refused entry stops the load there**: later rows may stand on this one.
                    refusals.push(ScenarioRefusal::new(path, refusal.to_string()));
                    break 'labor Err(());
                }
            }
        }
        Ok(())
    };
    world.remove_resource::<ScenarioLaborReservations>();
    if labor_replay.is_err() {
        return Err(refusals);
    }
    // **Builds after labor** (plan section 2.8 step 6): a declared build needs a band already
    // working its source, which the labor rows put there. A refused build stops the load there.
    for faction_setup in &setup.factions {
        rungs::apply_builds(world, faction_setup, &setup.spawned, &herds, &mut refusals);
        if !refusals.is_empty() {
            return Err(refusals);
        }
    }
    // **Pens after builds** (plan section 2.8 step 6): a ring or a commitment needs a keeper, which
    // the labor rows put on the herd, and a pen the held rungs or a queued Corral made. A refused
    // entry stops the load there, with the verb's own reason.
    for faction_setup in &setup.factions {
        pens::apply(world, faction_setup, &herds, &mut refusals);
        if !refusals.is_empty() {
            return Err(refusals);
        }
    }
    // **Bench after pens** (plan section 2.8 step 6: outfit, labor, builds, pens, bench, splits). A
    // refused entry stops the load there, with the verb's own reason.
    if let Err(refusal) = bench::apply(world, &setup) {
        refusals.push(refusal);
        return Err(refusals);
    }
    // **Banked leadership practice last**: the stage it marks paid is read off the finished world.
    bands::apply_leadership_practice(world, &setup);
    crate::leader_work::refresh_leader_work_world(world);
    // **Resolve the settlements once more on the finished world**: the tribes, the held rungs and the
    // builds were applied after the build turn's own pass, so the stages and the progress toward the
    // next one the load frame publishes would otherwise read the world before the file's setup.
    bevy::ecs::system::RunSystemOnce::run_system_once(
        world,
        crate::settlement::advance_settlements,
    );
    Ok(ScenarioApplied {
        bands: setup.spawned,
        herds,
    })
}
