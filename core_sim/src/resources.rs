use std::{
    collections::{BTreeMap, HashMap, HashSet},
    env, fs, io,
    net::SocketAddr,
    path::{Path, PathBuf},
    str::FromStr,
    sync::Arc,
};

use bevy::{math::UVec2, prelude::*};
use serde::{Deserialize, Serialize};
use sim_runtime::{CorruptionLedger, CorruptionSubsystem, FloatRasterState};
use thiserror::Error;

use crate::config_load::{load_config_from_env, ConfigLoadError};
use crate::{
    culture::CultureTensionRecord,
    orders::FactionId,
    scalar::{scalar_from_f32, Scalar},
    start_profile::{StartArchetypeAssignment, StartProfileOverrides},
    FoodModule, FoodSiteKind,
};
use bitflags::bitflags;

/// Per-map hydrology levers, each overriding the active preset's `river_*` key (overrides > preset
/// > default). Every field is documented on `MapPreset`.
#[derive(Debug, Clone, Default)]
pub struct HydrologyOverrides {
    /// How wet the map reads: a multiplier on the channel-extraction threshold.
    pub river_density: Option<f32>,
    /// The noise gate, in hexes.
    pub min_length: Option<usize>,
    /// The depression fill's drainage gradient across flats.
    pub fill_epsilon: Option<f32>,
    /// Elevation tie-break amplitude on flats.
    pub flat_jitter: Option<f32>,
    /// Per-hex runoff floor.
    pub base_runoff: Option<f32>,
    /// How hard rainfall drives discharge.
    pub moisture_weight: Option<f32>,
    /// Discharge at which a corner becomes a channel (the network-extraction threshold).
    pub channel_min_discharge: Option<f32>,
    /// Discharge at which a river edge becomes `Major`.
    pub class_major_min_discharge: Option<f32>,
    /// Discharge at which a river becomes a `NavigableRiver` hex chain.
    pub class_navigable_min_discharge: Option<f32>,
    /// Kill switch for navigable rivers.
    pub navigable_enabled: Option<bool>,
    /// The shortest navigable hex chain that still reads as a river; below this it is demoted to the
    /// river's edge (`Major`) form.
    pub navigable_min_hexes: Option<usize>,
}

/// Configuration for map topology (wrapping behavior).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct MapTopology {
    /// Whether the map wraps horizontally (east-west edges connect).
    pub wrap_horizontal: bool,
    /// Whether the map wraps vertically (north-south edges connect). Reserved for future use.
    pub wrap_vertical: bool,
}

/// Latitude + elevation climate model levers. Tile temperature is
/// `latitude_base(y) − elevation_lapse(elev) + element_jitter(element)` (see `systems::climate_temperature`),
/// replacing the old `(x+y)%4` element checkerboard. Stored as `f32` because the climate math is
/// pure floating-point and only the final temperature is converted to `Scalar`.
#[derive(Debug, Clone, Copy)]
pub struct ClimateConfig {
    /// Temperature (°) at the equator (center row).
    pub equator_temp: f32,
    /// Temperature (°) at the poles (top/bottom rows).
    pub polar_temp: f32,
    /// How much colder (°) a full-height mountain is than sea level at the same latitude.
    pub elevation_lapse_span: f32,
    /// Multiplier applied to the element's `thermal_bias` to keep it a small local jitter (~±1.5°)
    /// rather than the temperature driver.
    pub element_jitter_scale: f32,
    /// **Climate band ladder cut points** (`docs/plan_climate_authority.md` §8.1) — the inclusive
    /// upper bound of each band, read through the single seam
    /// [`crate::climate::climate_band_for_temperature`]. Since this arc these decide **biome
    /// eligibility**, not merely a client label, so they are worldgen levers: moving one moves the
    /// map. See that module for why the ladder has four rungs rather than one polar cut point.
    ///
    /// Polar: at or below freezing. Ice, tundra, glacier — the cold ladder's core.
    pub polar_max_temp: f32,
    /// Boreal: the taiga/subarctic fringe. Cold enough for the cold biome ladder, above freezing.
    pub boreal_max_temp: f32,
    /// Temperate: Köppen's classic temperate/tropical boundary. Above it a tile is tropical.
    pub temperate_max_temp: f32,
}

/// Global configuration parameters for the headless simulation prototype.
#[derive(Resource, Debug, Clone)]
pub struct SimulationConfig {
    pub grid_size: UVec2,
    pub map_topology: MapTopology,
    pub map_preset_id: String,
    pub map_seed: u64,
    pub start_profile_id: String,
    pub start_profile_overrides: StartProfileOverrides,
    /// **Which archetype each roster id is** - transient and config-side, rebuilt by every
    /// world-build path from the per-archetype counts the world was asked for, and read only by
    /// worldgen. Not part of the checkpoint. See [`StartArchetypeAssignment`].
    pub start_archetype_assignment: StartArchetypeAssignment,
    pub hydrology: HydrologyOverrides,
    pub ambient_temperature: Scalar,
    pub temperature_lerp: Scalar,
    /// Latitude + elevation climate model levers (see `ClimateConfig`).
    pub climate: ClimateConfig,
    pub population_growth_rate: Scalar,
    pub temperature_morale_penalty: Scalar,
    /// Dead-band (°) around `ambient_temperature` within which climate contributes **zero** morale
    /// drain — only the excess beyond this tolerance is penalized.
    pub temperature_morale_tolerance: Scalar,
    pub population_cluster_stride: u32,
    pub population_cap: u32,
    pub power_adjust_rate: Scalar,
    pub max_power_generation: Scalar,
    pub max_power_efficiency: Scalar,
    pub min_power_influence: f32,
    pub max_power_influence: f32,
    pub power_generation_adjust_rate: f32,
    pub power_demand_adjust_rate: f32,
    pub power_storage_stability_bonus: f32,
    pub power_line_capacity: Scalar,
    pub power_storage_efficiency: Scalar,
    pub power_storage_bleed: Scalar,
    pub power_instability_warn: Scalar,
    pub power_instability_critical: Scalar,

    pub migration_fragment_scaling: Scalar,
    pub corruption_military_penalty: Scalar,
    /// Host and **base port** of the server's port block. Slot 0 itself is
    /// **reserved and never bound** — it carried the retired bincode snapshot
    /// socket (#388) — so this field names where the block starts, not a
    /// listener: the bound sockets are `command_bind` (+1), `snapshot_flat_bind`
    /// (+2) and `log_bind` (+3). `port_alloc::allocate` reads the base from
    /// here.
    pub port_base_bind: SocketAddr,
    pub snapshot_flat_bind: SocketAddr,
    pub command_bind: SocketAddr,
    pub log_bind: SocketAddr,
    pub crisis_auto_seed: bool,
    /// Fog of war master switch — the SINGLE authority for it, and deliberately server-owned. It
    /// gates both the herd display list (`herd_snapshot_entries`) and the visibility raster, so the
    /// two cannot disagree; a client-local render flag could not do the first, because unseen herds
    /// are already dropped from the payload. Not part of `WorldSnapshot`, so it survives a rollback.
    pub fog_enabled: bool,
    /// How many turns of world events the [`CommandEventLog`] keeps (and therefore how far back the
    /// client's event dock can scroll without a resync). Long enough to answer "what happened while
    /// I was away", short enough to bound a full snapshot. Published as
    /// `CampaignSection.commandEventsRetentionTurns` so the client can say how much history exists.
    pub command_events_retention_turns: u64,
    /// **How often the autosave slot is rewritten, in turns.** `0` switches autosave off.
    ///
    /// A lever rather than "every turn" because writing one is not free: measured on a 160x104
    /// world, `encode_save` is ~118 ms against a ~30 ms turn, so autosaving every turn would make
    /// one turn cost five. Turns are human-paced and a save is a cadence thing, so the honest shape
    /// is "how often", decided here rather than assumed in the hook.
    pub autosave_interval_turns: u64,
    /// **How long an open turn waits for an OCCUPIED seat that has gone silent**, in seconds, before
    /// the server submits `end_turn` on its behalf and resolves.
    ///
    /// Waiting is the default and this is the only thing that ends a wait early: one mechanism for a
    /// wedged AI process and for a human who walked away (`docs/plan_multiplayer_seats.md` §4.2). It
    /// is a **live-loop scheduling** lever and never a rule inside the resolve, which is also the
    /// replay path and must not consult a clock.
    ///
    /// A *vacant* seat is not waited for at all, so this value has no effect on a single-human game:
    /// see `.claude/rules/core_sim/factions.md` → "Waiting is the default".
    pub seat_turn_timeout_seconds: f32,
}

#[derive(Resource, Debug, Clone, Default, Serialize, Deserialize)]
pub struct MoistureRaster {
    pub width: u32,
    pub height: u32,
    pub values: Vec<f32>,
}

impl MoistureRaster {
    pub fn new(width: u32, height: u32, values: Vec<f32>) -> Self {
        Self {
            width,
            height,
            values,
        }
    }

    pub fn from_state(state: &FloatRasterState) -> Self {
        Self {
            width: state.width,
            height: state.height,
            values: state.samples.clone(),
        }
    }

    pub fn as_state(&self) -> FloatRasterState {
        FloatRasterState {
            width: self.width,
            height: self.height,
            samples: self.values.clone(),
        }
    }
}

pub const BUILTIN_SIMULATION_CONFIG: &str = include_str!("data/simulation_config.json");

impl Default for SimulationConfig {
    fn default() -> Self {
        SimulationConfig::builtin()
    }
}

impl SimulationConfig {
    pub fn builtin() -> Self {
        SimulationConfig::from_json_str(BUILTIN_SIMULATION_CONFIG)
            .expect("builtin simulation config should parse")
    }

    pub fn from_json_str(json: &str) -> Result<Self, SimulationConfigError> {
        let data: SimulationConfigData = serde_json::from_str(json)?;
        data.into_config()
    }

    pub fn from_file(path: &Path) -> Result<Self, SimulationConfigError> {
        let contents =
            fs::read_to_string(path).map_err(|source| SimulationConfigError::ReadFailed {
                path: path.to_path_buf(),
                source,
            })?;
        let config = SimulationConfig::from_json_str(&contents)?;
        Ok(config)
    }
}

#[derive(Debug, Error)]
pub enum SimulationConfigError {
    #[error("failed to parse simulation config: {0}")]
    Parse(#[from] serde_json::Error),
    #[error("invalid socket address for `{field}`: {source}")]
    InvalidSocket {
        field: &'static str,
        #[source]
        source: std::net::AddrParseError,
    },
    #[error("failed to read simulation config from {path:?}: {source}")]
    ReadFailed {
        path: PathBuf,
        #[source]
        source: io::Error,
    },
    #[error(
        "`command_events_retention_turns` must be at least 1: it is published as \
         `CampaignSection.commandEventsRetentionTurns`, where 0 is the FlatBuffers default and the \
         client reads it as \"the sim did not state a window\" — so a configured 0 would leave the \
         sim and the event dock silently running different windows"
    )]
    ZeroCommandEventsRetentionTurns,
    #[error(
        "`seat_turn_timeout_seconds` must be a positive, finite number of seconds: it is how long an \
         open turn waits for an occupied seat that has gone silent, and 0 would auto-submit for a \
         live player the instant anyone else was ready - which is not a short wait, it is no waiting \
         at all"
    )]
    NonPositiveSeatTurnTimeout,
}

impl ConfigLoadError for SimulationConfigError {
    /// Only a genuinely absent file is a benign absence; every other variant is a file that is
    /// there and wrong, which the boot loader refuses to paper over with the builtin.
    fn is_not_found(&self) -> bool {
        matches!(self, Self::ReadFailed { source, .. } if source.kind() == io::ErrorKind::NotFound)
    }
}

#[derive(Debug, Deserialize, Default)]
struct MapTopologyData {
    #[serde(default)]
    wrap_horizontal: bool,
    #[serde(default)]
    wrap_vertical: bool,
}

#[derive(Debug, Deserialize)]
struct SimulationConfigData {
    grid_size: GridSizeData,
    #[serde(default)]
    map_topology: MapTopologyData,
    #[serde(default = "default_map_preset_id")]
    map_preset_id: String,
    #[serde(default)]
    map_seed: u64,
    #[serde(default = "default_start_profile_id")]
    start_profile_id: String,
    #[serde(default)]
    hydrology: Option<HydrologyOverridesData>,
    ambient_temperature: f32,
    temperature_lerp: f32,
    #[serde(default)]
    climate: ClimateConfigData,
    population_growth_rate: f32,
    temperature_morale_penalty: f32,
    #[serde(default = "default_temperature_morale_tolerance")]
    temperature_morale_tolerance: f32,
    population_cluster_stride: u32,
    population_cap: u32,
    power_adjust_rate: f32,
    max_power_generation: f32,
    max_power_efficiency: f32,
    min_power_influence: f32,
    max_power_influence: f32,
    power_generation_adjust_rate: f32,
    power_demand_adjust_rate: f32,
    power_storage_stability_bonus: f32,
    power_line_capacity: f32,
    power_storage_efficiency: f32,
    power_storage_bleed: f32,
    power_instability_warn: f32,
    power_instability_critical: f32,
    migration_fragment_scaling: f32,
    corruption_military_penalty: f32,
    port_base_bind: String,
    snapshot_flat_bind: String,
    command_bind: String,
    log_bind: String,
    #[serde(default)]
    crisis_auto_seed: bool,
    /// Defaulted through a function rather than `#[serde(default)]`, which would yield `false` for a
    /// bool — fog of war is ON unless a config or the `set_fog` command says otherwise.
    #[serde(default = "default_fog_enabled")]
    fog_enabled: bool,
    #[serde(default = "default_command_events_retention_turns")]
    command_events_retention_turns: u64,
    #[serde(default = "default_autosave_interval_turns")]
    autosave_interval_turns: u64,
    #[serde(default = "default_seat_turn_timeout_seconds")]
    seat_turn_timeout_seconds: f32,
}

#[derive(Debug, Deserialize)]
struct GridSizeData {
    x: u32,
    y: u32,
}

#[derive(Debug, Deserialize)]
struct ClimateConfigData {
    #[serde(default = "default_equator_temp")]
    equator_temp: f32,
    #[serde(default = "default_polar_temp")]
    polar_temp: f32,
    #[serde(default = "default_elevation_lapse_span")]
    elevation_lapse_span: f32,
    #[serde(default = "default_element_jitter_scale")]
    element_jitter_scale: f32,
    #[serde(default = "default_polar_max_temp")]
    polar_max_temp: f32,
    #[serde(default = "default_boreal_max_temp")]
    boreal_max_temp: f32,
    #[serde(default = "default_temperate_max_temp")]
    temperate_max_temp: f32,
}

impl Default for ClimateConfigData {
    fn default() -> Self {
        Self {
            equator_temp: default_equator_temp(),
            polar_temp: default_polar_temp(),
            elevation_lapse_span: default_elevation_lapse_span(),
            element_jitter_scale: default_element_jitter_scale(),
            polar_max_temp: default_polar_max_temp(),
            boreal_max_temp: default_boreal_max_temp(),
            temperate_max_temp: default_temperate_max_temp(),
        }
    }
}

impl ClimateConfigData {
    fn into_config(self) -> ClimateConfig {
        ClimateConfig {
            equator_temp: self.equator_temp,
            polar_temp: self.polar_temp,
            elevation_lapse_span: self.elevation_lapse_span,
            element_jitter_scale: self.element_jitter_scale,
            polar_max_temp: self.polar_max_temp,
            boreal_max_temp: self.boreal_max_temp,
            temperate_max_temp: self.temperate_max_temp,
        }
    }
}

fn default_equator_temp() -> f32 {
    30.0
}

fn default_polar_temp() -> f32 {
    -5.0
}

fn default_elevation_lapse_span() -> f32 {
    12.0
}

fn default_element_jitter_scale() -> f32 {
    0.25
}

/// Freezing. A tile at or below 0° carries the polar ladder wherever it sits — which is what makes
/// alpine tundra expressible (`docs/plan_climate_authority.md` §5.3).
fn default_polar_max_temp() -> f32 {
    0.0
}

/// The taiga/subarctic fringe — the top of the **cold ladder**, so this is the boundary that
/// decides whether a tile may carry a `POLAR`-tagged biome at all.
///
/// Boreal exists as its own rung because `BorealTaiga` was 1,601 of the 4,397 measured warm-polar
/// tiles — a boreal-band failure a single polar cut point cannot express (§8.1).
///
/// **The value is 3.0 because that is the client's retired `cool_min`** — the temperature below
/// which a tile card already read as cold
/// (`clients/godot_thin_client/src/config/tile_climate_config.json`). §5.2 requires the sim's biome
/// gate and the client's `Climate:` band to be the *same* boundary, or the tile card can still show
/// a biome and a climate that disagree — the exact defect this arc removes. Ceding the number to
/// the client's existing one means the sim now owns it (§8.3) without silently relabelling every
/// tile the player has already learned to read.
fn default_boreal_max_temp() -> f32 {
    3.0
}

/// Köppen's classic temperate/tropical boundary (coldest-month 18°).
fn default_temperate_max_temp() -> f32 {
    18.0
}

fn default_temperature_morale_tolerance() -> f32 {
    9.0
}

#[derive(Debug, Deserialize, Default)]
struct HydrologyOverridesData {
    river_density: Option<f32>,
    min_length: Option<usize>,
    river_fill_epsilon: Option<f32>,
    river_flat_jitter: Option<f32>,
    river_base_runoff: Option<f32>,
    river_moisture_weight: Option<f32>,
    river_channel_min_discharge: Option<f32>,
    river_class_major_min_discharge: Option<f32>,
    river_class_navigable_min_discharge: Option<f32>,
    river_navigable_enabled: Option<bool>,
    navigable_min_hexes: Option<usize>,
}

impl HydrologyOverridesData {
    fn into_overrides(self) -> HydrologyOverrides {
        HydrologyOverrides {
            river_density: self.river_density,
            min_length: self.min_length,
            fill_epsilon: self.river_fill_epsilon,
            flat_jitter: self.river_flat_jitter,
            base_runoff: self.river_base_runoff,
            moisture_weight: self.river_moisture_weight,
            channel_min_discharge: self.river_channel_min_discharge,
            class_major_min_discharge: self.river_class_major_min_discharge,
            class_navigable_min_discharge: self.river_class_navigable_min_discharge,
            navigable_enabled: self.river_navigable_enabled,
            navigable_min_hexes: self.navigable_min_hexes,
        }
    }
}

impl SimulationConfigData {
    fn into_config(self) -> Result<SimulationConfig, SimulationConfigError> {
        // A parsed-but-incoherent config counts as broken (see `config-loading.md`): boot panics
        // through the `config_load.rs` seam, hot reload warns and keeps the live config. Both
        // enter here, which is why the check lives at this seam and not at either call site.
        if self.command_events_retention_turns == 0 {
            return Err(SimulationConfigError::ZeroCommandEventsRetentionTurns);
        }
        if !self.seat_turn_timeout_seconds.is_finite() || self.seat_turn_timeout_seconds <= 0.0 {
            return Err(SimulationConfigError::NonPositiveSeatTurnTimeout);
        }
        Ok(SimulationConfig {
            grid_size: UVec2::new(self.grid_size.x, self.grid_size.y),
            map_topology: MapTopology {
                wrap_horizontal: self.map_topology.wrap_horizontal,
                wrap_vertical: self.map_topology.wrap_vertical,
            },
            map_preset_id: self.map_preset_id,
            map_seed: self.map_seed,
            start_profile_id: self.start_profile_id,
            start_profile_overrides: StartProfileOverrides::default(),
            start_archetype_assignment: StartArchetypeAssignment::default(),
            hydrology: self
                .hydrology
                .map(|d| d.into_overrides())
                .unwrap_or_default(),
            ambient_temperature: scalar_from_f32(self.ambient_temperature),
            temperature_lerp: scalar_from_f32(self.temperature_lerp),
            climate: self.climate.into_config(),
            population_growth_rate: scalar_from_f32(self.population_growth_rate),
            temperature_morale_penalty: scalar_from_f32(self.temperature_morale_penalty),
            temperature_morale_tolerance: scalar_from_f32(self.temperature_morale_tolerance),
            population_cluster_stride: self.population_cluster_stride,
            population_cap: self.population_cap,
            power_adjust_rate: scalar_from_f32(self.power_adjust_rate),
            max_power_generation: scalar_from_f32(self.max_power_generation),
            max_power_efficiency: scalar_from_f32(self.max_power_efficiency),
            min_power_influence: self.min_power_influence,
            max_power_influence: self.max_power_influence,
            power_generation_adjust_rate: self.power_generation_adjust_rate,
            power_demand_adjust_rate: self.power_demand_adjust_rate,
            power_storage_stability_bonus: self.power_storage_stability_bonus,
            power_line_capacity: scalar_from_f32(self.power_line_capacity),
            power_storage_efficiency: scalar_from_f32(self.power_storage_efficiency),
            power_storage_bleed: scalar_from_f32(self.power_storage_bleed),
            power_instability_warn: scalar_from_f32(self.power_instability_warn),
            power_instability_critical: scalar_from_f32(self.power_instability_critical),
            migration_fragment_scaling: scalar_from_f32(self.migration_fragment_scaling),
            corruption_military_penalty: scalar_from_f32(self.corruption_military_penalty),
            port_base_bind: parse_socket(self.port_base_bind, "port_base_bind")?,
            snapshot_flat_bind: parse_socket(self.snapshot_flat_bind, "snapshot_flat_bind")?,
            command_bind: parse_socket(self.command_bind, "command_bind")?,
            log_bind: parse_socket(self.log_bind, "log_bind")?,
            crisis_auto_seed: self.crisis_auto_seed,
            fog_enabled: self.fog_enabled,
            command_events_retention_turns: self.command_events_retention_turns,
            autosave_interval_turns: self.autosave_interval_turns,
            seat_turn_timeout_seconds: self.seat_turn_timeout_seconds,
        })
    }
}

fn default_fog_enabled() -> bool {
    true
}

/// 20 turns of world events: long enough that a player returning from a few quick turns can read
/// what happened, short enough that a full snapshot's event list stays small. The single source of
/// the number — [`CommandEventLog::default`] reads it too, so an untouched config and an absent key
/// cannot disagree.
fn default_command_events_retention_turns() -> u64 {
    20
}

/// Every 10th turn. At 160x104 that is ~118 ms of encode amortised over ten ~30 ms turns — the
/// autosave costs one turn in ten roughly five times its usual price, which a human-paced game
/// absorbs, rather than every turn paying it.
fn default_autosave_interval_turns() -> u64 {
    10
}

/// **Two minutes.** The wait is a wedge-breaker, not a chess clock: a turn in a strategy game is
/// legitimately minutes of a human's thinking, so a snug value would end turns players were still
/// taking — and the cost of being generous is only that a genuinely dead process holds the others up
/// once, for this long, before the world moves on without it.
fn default_seat_turn_timeout_seconds() -> f32 {
    120.0
}

fn default_map_preset_id() -> String {
    "earthlike".to_string()
}

fn default_start_profile_id() -> String {
    "late_forager_tribe".to_string()
}

fn parse_socket(value: String, field: &'static str) -> Result<SocketAddr, SimulationConfigError> {
    SocketAddr::from_str(&value)
        .map_err(|source| SimulationConfigError::InvalidSocket { field, source })
}

#[derive(Resource, Debug, Clone)]
pub struct SimulationConfigMetadata {
    path: Option<PathBuf>,
    seed_random: bool,
}

impl SimulationConfigMetadata {
    pub fn new(path: Option<PathBuf>, seed_random: bool) -> Self {
        Self { path, seed_random }
    }

    pub fn path(&self) -> Option<&PathBuf> {
        self.path.as_ref()
    }

    pub fn set_path(&mut self, path: Option<PathBuf>) {
        self.path = path;
    }

    pub fn seed_random(&self) -> bool {
        self.seed_random
    }

    pub fn set_seed_random(&mut self, value: bool) {
        self.seed_random = value;
    }
}

/// Port offsets from the `SIM_PORT_BASE` base for each listen socket, preserving
/// the historical 41000-based layout (base = 41000 reproduces today's ports).
/// **Slot 0 has no constant because nothing binds it** — it held the retired
/// bincode snapshot socket (#388) and stays reserved so these three keep the
/// numbers every client default and `ports.json` already names.
pub const COMMAND_PORT_OFFSET: u16 = 1;
pub const SNAPSHOT_FLAT_PORT_OFFSET: u16 = 2;
pub const LOG_PORT_OFFSET: u16 = 3;

/// Lowest accepted `SIM_PORT_BASE`. Slot 0 is never bound, so a base of 0 no
/// longer means an ephemeral bind — it is rejected because the base is *stored*
/// in `port_base_bind`'s port and re-read from there (`bin/server.rs`), and 0 is
/// `SocketAddr`'s "let the OS choose" wildcard, indistinguishable from a base
/// nobody configured. The block it would name (bound ports 1-3) is privileged
/// anyway. `scripts/run_stack.sh` applies the same floor.
const MIN_PORT_BASE: u16 = 1;

/// Overrides each bind's port with `base + <offset>`, preserving the host.
/// Returns false (and leaves `config` unchanged) if `base` is below
/// `MIN_PORT_BASE` (0 is the wildcard-port sentinel, not a block) or
/// `base + LOG_PORT_OFFSET` would overflow u16.
pub fn apply_port_base(config: &mut SimulationConfig, base: u16) -> bool {
    if base < MIN_PORT_BASE || base.checked_add(LOG_PORT_OFFSET).is_none() {
        return false;
    }
    config.port_base_bind.set_port(base);
    config.command_bind.set_port(base + COMMAND_PORT_OFFSET);
    config
        .snapshot_flat_bind
        .set_port(base + SNAPSHOT_FLAT_PORT_OFFSET);
    config.log_bind.set_port(base + LOG_PORT_OFFSET);
    true
}

/// Reads and validates the optional `SIM_PORT_BASE` env override. Returns
/// `None` (with a warning) when unset, unparseable, or out of range, so a
/// stray value can't take the server down. A `Some` result also means the
/// operator chose the base *explicitly*, which suppresses port auto-bumping
/// in `port_alloc::allocate`.
pub fn port_base_override() -> Option<u16> {
    let raw = env::var("SIM_PORT_BASE").ok()?;
    match raw.trim().parse::<u16>() {
        Ok(base) if base >= MIN_PORT_BASE && base.checked_add(LOG_PORT_OFFSET).is_some() => {
            Some(base)
        }
        Ok(base) => {
            tracing::warn!(target: "shadow_scale::config", base, "sim_port_base.out_of_range=ignored");
            None
        }
        Err(_) => {
            tracing::warn!(target: "shadow_scale::config", value = %raw, "sim_port_base.invalid=ignored");
            None
        }
    }
}

/// Applies the optional `SIM_PORT_BASE` env override to `config`'s four binds.
/// Leaves `config` unchanged when the override is absent or invalid.
pub fn apply_port_base_override(config: &mut SimulationConfig) {
    let Some(base) = port_base_override() else {
        return;
    };
    if apply_port_base(config, base) {
        tracing::info!(
            target: "shadow_scale::config",
            base,
            command = config.command_bind.port(),
            snapshot_flat = config.snapshot_flat_bind.port(),
            log = config.log_bind.port(),
            "sim_port_base.applied"
        );
    } else {
        tracing::warn!(target: "shadow_scale::config", base, "sim_port_base.out_of_range=ignored");
    }
}

/// Only an absent *default* path falls back to the builtin; a present-but-broken file, or a
/// `SIM_CONFIG_PATH` that names a missing or broken file, is a boot panic — see
/// [`crate::config_load::resolve_config`].
pub fn load_simulation_config_from_env() -> (SimulationConfig, SimulationConfigMetadata) {
    let (loaded, source) = load_config_from_env(
        "SIM_CONFIG_PATH",
        "simulation_config",
        "src/data/simulation_config.json",
        || Arc::new(SimulationConfig::builtin()),
        SimulationConfig::from_file,
    );
    // The helper hands back an `Arc` so it can stay generic; this is the sole reference, so the
    // unwrap is a move, not a copy.
    let mut config = Arc::try_unwrap(loaded).unwrap_or_else(|shared| (*shared).clone());
    apply_port_base_override(&mut config);
    let random_seed = config.map_seed == 0;
    (config, SimulationConfigMetadata::new(source, random_seed))
}

/// The [`SimulationConfig`] a **freshly built world** starts from: whatever would load right now,
/// with the fields the *running process* owns carried over from `outgoing` (the config of the world
/// being replaced).
///
/// Loading afresh is the point. A staged tuning override lives in the load registry
/// (`crate::config_override`), and the only mechanism by which it ever reaches a world is that a New
/// Game re-reads every config — so a rebuild that clones the outgoing world's `SimulationConfig`
/// instead makes every `simulation` lever the client's tuning panel exposes inert.
///
/// Carrying a field is the other half, and the rule is narrow: **the file is the authority at world
/// start; only what the file CANNOT know gets carried.** Anything the file *could* have said is a
/// tunable, and a tunable that is carried is permanently un-overridable — staging it on the tuning
/// panel would install, log, and do nothing, which is precisely the bug this function was written to
/// fix. So the carried set is a consequence of that principle, not a list of conveniences.
///
/// The carried set itself is [`carry_runtime_owned_fields`], because a **load** needs the same set
/// against a config it did not obtain here (`handle_load_game` gets its fresh config from
/// `build_headless_app`), and a carried-field list written at two sites is a list that will disagree.
///
/// **`crisis_auto_seed` is deliberately NOT carried**, though `set_crisis_auto_seed` writes it at
/// runtime: it lives in `simulation_config.json` alongside exactly the levers the tuning panel
/// exists to change, so the file is its authority at world start. The cost is re-issuing one debug
/// command after a New Game; the command still works within a world.
///
/// `start_profile_id` / `start_profile_overrides` are runtime-owned too, but deliberately **not**
/// carried: the new-game path re-applies the profile its command names (`apply_start_profile`) after
/// this config is installed, so a carried value would be dead. The caller likewise supplies
/// `grid_size` / `map_preset_id` / `map_seed`, which are arguments of the rebuild command.
pub fn load_simulation_config_for_new_world(outgoing: &SimulationConfig) -> SimulationConfig {
    let (mut config, _metadata) = load_simulation_config_from_env();
    carry_runtime_owned_fields(&mut config, outgoing);
    config
}

/// **Copy the fields the running process owns from `outgoing` onto a freshly loaded `config`.**
///
/// The one home of the carried set, for the reason stated in
/// [`load_simulation_config_for_new_world`]: the rule is narrow — *the file is the authority at
/// world start; only what the file CANNOT know gets carried* — and it is only a rule while there is
/// exactly one list.
///
/// | Carried field | Why the file cannot know it |
/// |---|---|
/// | `fog_enabled` | Not a tunable at all: a **player preference** with its own persisted home in the client (`.claude/rules/client/fog-of-war.md`), pushed to the server as a `set_fog` command. It would never appear on the tuning panel, and resetting it every New Game would be a visible regression. |
/// | the four bind addresses | `crate::port_alloc::allocate` at boot — port allocation auto-bumps on a collision, so after a bump these are *not* what the file says and a fresh load could never reproduce them. The in-world config must describe the ports the process actually holds. |
///
/// **Both callers are world *replacements***: `new_game` / `ResetMap` through
/// [`load_simulation_config_for_new_world`], and `load_game`, which builds its replacement app from
/// `build_headless_app` and therefore arrives holding the file's values for both rows — the fog the
/// player switched off would come back on in the reveal frame, and a process whose port block
/// auto-bumped would start naming sockets it does not hold.
pub fn carry_runtime_owned_fields(config: &mut SimulationConfig, outgoing: &SimulationConfig) {
    config.fog_enabled = outgoing.fog_enabled;
    config.port_base_bind = outgoing.port_base_bind;
    config.snapshot_flat_bind = outgoing.snapshot_flat_bind;
    config.command_bind = outgoing.command_bind;
    config.log_bind = outgoing.log_bind;
}

/// **Copy the RUNNING WORLD's identity from `outgoing` onto a hot-reloaded `config`** — for
/// `reload_config` (simulation) only, never for a world build.
///
/// A hot reload retunes the world that exists; it does not replace it. These fields do not tune
/// that world, they *describe* it — they were chosen by the `new_game` / `load_game` that built it,
/// and the tiles, the power topology, every seeded derivation and the next save's header all
/// assume them. The file names the world a fresh boot would build, which is a different question.
///
/// | Carried field | Why the file must not win |
/// |---|---|
/// | `grid_size` | The tiles exist at this size. A save written after a reload recorded the file's grid over this world's tiles, and its load indexed `PowerTopology::from_grid` past the tile count |
/// | `map_topology` | Every hex distance on the live map is measured under this wrap |
/// | `map_preset_id` | Written into the save header; the load re-derives the biome palette from it |
/// | `map_seed` | Worldgen writes the resolved seed back here, and it is then the seed's source of truth — flora realization, band-name minting, `export_map`. The shipped file's `0` means "random", which is no seed at all |
/// | `start_profile_id` / `start_profile_overrides` / `start_archetype_assignment` | The campaign this world was started on (`apply_start_profile`) and who was seated in it, not the file's default |
/// | `fog_enabled` | The player's preference, the same row [`carry_runtime_owned_fields`] carries |
///
/// **Deliberately NOT [`carry_runtime_owned_fields`]' list**, which is shared with the world-build
/// paths: a New Game takes its grid, preset and seed from the command, so carrying the old world's
/// there would be wrong. And the four binds are left to the reload's own `apply_port_base`, so a file
/// that moves a socket's host still trips `socket_changed=restart_required`.
pub fn carry_world_identity(config: &mut SimulationConfig, outgoing: &SimulationConfig) {
    config.grid_size = outgoing.grid_size;
    config.map_topology = outgoing.map_topology;
    config.map_preset_id = outgoing.map_preset_id.clone();
    config.map_seed = outgoing.map_seed;
    config.start_profile_id = outgoing.start_profile_id.clone();
    config.start_profile_overrides = outgoing.start_profile_overrides.clone();
    config.start_archetype_assignment = outgoing.start_archetype_assignment.clone();
    config.fog_enabled = outgoing.fog_enabled;
}

/// Tracks total simulation ticks elapsed.
#[derive(Resource, Default, Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct SimulationTick(pub u64);

/// Monotonic world-build counter, identical for every snapshot within one world and incremented on
/// every world (re)build (`new_game` / `ResetMap`). It lives OUTSIDE the app (the server `main`
/// loop, like `world_active`), because each rebuild constructs a brand-new [`bevy::prelude::App`];
/// the server inserts the current value into each fresh app so `capture_snapshot` can stamp it onto
/// the snapshot header. A client compares it to tell a freshly-generated world from a stale one the
/// snapshot server replays to reconnecting subscribers. The idle boot app carries `0`.
#[derive(Resource, Default, Debug, Clone, Copy, PartialEq, Eq)]
pub struct WorldEpoch(pub u32);

/// Hands out [`crate::components::BandId`]s, and is **checkpoint state in its own right**.
///
/// A monotonic counter is only an identity source if it is restored with the world it numbered.
/// Restore the bands but not the counter and the next band spawned after a rollback re-issues an
/// id that a living band already holds, which is worse than the entity churn this replaces —
/// duplicate ids alias silently rather than failing to resolve.
///
/// Starts at 1 so `BandId(0)` is available as an unmistakable "unset".
#[derive(Resource, Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct BandIdAllocator {
    next: u64,
}

impl Default for BandIdAllocator {
    fn default() -> Self {
        Self {
            next: FIRST_BAND_ID,
        }
    }
}

/// First id handed out; `BandId(0)` is reserved for "unset".
const FIRST_BAND_ID: u64 = 1;

impl BandIdAllocator {
    /// The next unused id.
    pub fn allocate(&mut self) -> crate::components::BandId {
        let id = crate::components::BandId(self.next);
        self.next = self.next.saturating_add(1);
        id
    }

    /// The counter's current position, for the checkpoint.
    pub fn peek(&self) -> u64 {
        self.next
    }

    /// Restore the counter, refusing to move it backwards.
    ///
    /// A checkpoint is the authority on where the counter was, but a rollback must never lower it
    /// below an id already alive in this process — that is the aliasing case above, and clamping is
    /// cheaper than trusting every caller to restore in the right order.
    pub fn restore(&mut self, next: u64) {
        self.next = self.next.max(next).max(FIRST_BAND_ID);
    }
}

/// Hands out [`crate::components::BandName`]s, and is **checkpoint state in its own right** for the
/// same reason [`BandIdAllocator`] is.
///
/// It holds one counter per faction: how many names that faction has already minted. Minting takes
/// the faction's next slot `k` and resolves it through
/// [`crate::band_names::BandNameCatalog::name_for_slot`], a per-faction permutation of the name pool
/// seeded from the map seed. That buys two properties with no probing and no collision check:
///
/// - **Deterministic** — the name depends only on `(map_seed, faction, k)`, so the same map seed and
///   the same founding order always spell the same names. A save, a reload and a replay agree.
/// - **Unique within a faction** — `k` is strictly increasing per faction, and
///   `(k / len, permutation[k % len])` recovers `k`, so no two of a faction's bands are ever handed
///   the same string. Past the end of the pool the name repeats with a cycle suffix
///   (`Ashfell II`), so exhaustion stays correct rather than colliding.
///
/// **[`BTreeMap`], not [`HashMap`]** — the map is serialized into the checkpoint, and a hash map's
/// iteration order is unstable, so a replay's bytes would differ from the capture's for no reason in
/// the world.
#[derive(Resource, Debug, Clone, Default, Serialize, Deserialize)]
pub struct BandNameAllocator {
    minted: BTreeMap<FactionId, u32>,
}

impl BandNameAllocator {
    /// Take `faction`'s next name slot and resolve it.
    pub fn mint(
        &mut self,
        faction: FactionId,
        map_seed: u64,
        catalog: &crate::band_names::BandNameCatalog,
    ) -> crate::components::BandName {
        let slot = self.minted.entry(faction).or_insert(FIRST_NAME_SLOT);
        let taken = *slot;
        *slot = slot.saturating_add(1);
        crate::components::BandName(catalog.name_for_slot(faction, map_seed, taken))
    }

    /// How many names `faction` has minted — equivalently, the slot the next mint would take.
    pub fn peek(&self, faction: FactionId) -> u32 {
        self.minted
            .get(&faction)
            .copied()
            .unwrap_or(FIRST_NAME_SLOT)
    }

    /// Every faction's counter, for the checkpoint.
    pub fn counters(&self) -> &BTreeMap<FactionId, u32> {
        &self.minted
    }
}

/// First name slot handed to a faction. Unlike a band id there is no reserved "unset" slot — slot 0
/// is a faction's first band, and an *absent* [`crate::components::BandName`] is what "unset" looks
/// like.
const FIRST_NAME_SLOT: u32 = 0;

bitflags! {
    #[derive(Resource, Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
    pub struct CapabilityFlags: u32 {
        const ALWAYS_ON = 1 << 0;
        const CONSTRUCTION = 1 << 1;
        const INDUSTRY_T1 = 1 << 2;
        const INDUSTRY_T2 = 1 << 3;
        const POWER = 1 << 4;
        const NAVAL_OPS = 1 << 5;
        const AIR_OPS = 1 << 6;
        const ESPIONAGE_T2 = 1 << 7;
        const MEGAPROJECTS = 1 << 8;
    }
}

impl Default for CapabilityFlags {
    fn default() -> Self {
        CapabilityFlags::ALWAYS_ON
    }
}

/// **Where each faction's campaign began** — one tile per faction, filed under the faction it
/// belongs to.
///
/// Per-faction rather than global because worldgen places every registered faction, at its own
/// start (`systems::worldgen`): a single marker would name one people's ground and leave the rest
/// homeless, and [`Self::relocate`] would let a rival's new settlement move your marker.
///
/// **`BTreeMap`, not `HashMap`** — this is checkpointed state (`WorldStatics`), so the iteration
/// order has to be an order and not an accident.
///
/// `Default` is the **empty** map, which is what a hand-rolled test `World` inserts as scaffolding:
/// no faction has a start until worldgen picks one.
#[derive(Resource, Debug, Clone, Default, Serialize, Deserialize)]
pub struct StartLocation {
    positions: BTreeMap<FactionId, UVec2>,
}

impl StartLocation {
    pub fn new(positions: BTreeMap<FactionId, UVec2>) -> Self {
        Self { positions }
    }

    /// Where `faction` started, or `None` if this world never placed it.
    pub fn position_for(&self, faction: FactionId) -> Option<UVec2> {
        self.positions.get(&faction).copied()
    }

    /// **The map's anchor start — the lowest-id faction's.**
    ///
    /// For readers that are asking about *the world* rather than about a people, and so have no
    /// faction to ask with: where the first people were put is a property of the terrain that
    /// scored best, and a one-faction world's anchor is its only start. Used by the migratory-herd
    /// anchor (`fauna::spawn_initial_herds`) and by the worldgen suites that assert on the map.
    pub fn anchor_position(&self) -> Option<UVec2> {
        self.positions.values().next().copied()
    }

    /// Move `faction`'s marker — and only that faction's. A settlement founded by one people says
    /// nothing about where another people began.
    pub fn relocate(&mut self, faction: FactionId, position: UVec2) {
        self.positions.insert(faction, position);
    }

    /// Every placed start, in faction-id order.
    pub fn iter(&self) -> impl Iterator<Item = (FactionId, UVec2)> + '_ {
        self.positions.iter().map(|(faction, pos)| (*faction, *pos))
    }

    pub fn len(&self) -> usize {
        self.positions.len()
    }

    pub fn is_empty(&self) -> bool {
        self.positions.is_empty()
    }
}

/// Authoritative sentiment axis bias values applied across factions.
///
/// Sentiment is composed of three categories of forces:
/// - **Policy levers** (`policy`): long-lived adjustments driven by enacted reforms or manual tweaks.
/// - **Incident deltas** (`incidents`): short-lived shocks produced by exposed scandals, crises, etc.
/// - **Influencer output** (`influencer`): procedurally generated contributions from the influencer roster.
#[derive(Resource, Debug, Clone, Serialize, Deserialize)]
pub struct SentimentAxisBias {
    policy: [Scalar; 4],
    incidents: [Scalar; 4],
    influencer: [Scalar; 4],
}

impl Default for SentimentAxisBias {
    fn default() -> Self {
        Self {
            policy: [Scalar::zero(); 4],
            incidents: [Scalar::zero(); 4],
            influencer: [Scalar::zero(); 4],
        }
    }
}

impl SentimentAxisBias {
    pub fn set_policy_axis(&mut self, axis: usize, value: Scalar) {
        if let Some(slot) = self.policy.get_mut(axis) {
            *slot = value;
        }
    }

    pub fn set_policy_axes(&mut self, values: [Scalar; 4]) {
        self.policy = values;
    }

    pub fn policy_values(&self) -> [Scalar; 4] {
        self.policy
    }

    pub fn set_influencer(&mut self, deltas: [Scalar; 4]) {
        self.influencer = deltas;
    }

    pub fn influencer_values(&self) -> [Scalar; 4] {
        self.influencer
    }

    pub fn incident_values(&self) -> [Scalar; 4] {
        self.incidents
    }

    pub fn apply_incident_delta(&mut self, axis: usize, delta: Scalar) {
        if let Some(slot) = self.incidents.get_mut(axis) {
            *slot = (*slot + delta).clamp(Scalar::from_f32(-2.0), Scalar::from_f32(2.0));
        }
    }

    pub fn reset_incidents(&mut self) {
        self.incidents = [Scalar::zero(); 4];
    }

    pub fn manual_environment(&self) -> [Scalar; 4] {
        let mut result = self.policy;
        for (idx, incident) in self.incidents.iter().enumerate() {
            result[idx] += *incident;
        }
        result
    }

    pub fn combined(&self) -> [Scalar; 4] {
        let mut result = self.manual_environment();
        for (idx, delta) in self.influencer.iter().enumerate() {
            result[idx] += *delta;
        }
        result
    }

    pub fn as_raw(&self) -> [i64; 4] {
        self.combined().map(Scalar::raw)
    }

    pub fn reset_to_state(&mut self, policy: [Scalar; 4], incidents: [Scalar; 4]) {
        self.policy = policy;
        self.incidents = incidents;
        self.influencer = [Scalar::zero(); 4];
    }
}

/// Index of tile entities for reuse by other systems.
#[derive(Resource, Debug, Clone)]
pub struct TileRegistry {
    pub tiles: Vec<Entity>,
    pub width: u32,
    pub height: u32,
}

impl TileRegistry {
    pub fn index(&self, x: u32, y: u32) -> Option<Entity> {
        if x < self.width && y < self.height {
            let idx = (y * self.width + x) as usize;
            self.tiles.get(idx).cloned()
        } else {
            None
        }
    }
}

/// Tracks corruption intensity across subsystems for snapshot export.
#[derive(Resource, Debug, Clone, Default, Serialize, Deserialize)]
pub struct CorruptionLedgers {
    ledger: CorruptionLedger,
}

impl CorruptionLedgers {
    pub fn ledger(&self) -> &CorruptionLedger {
        &self.ledger
    }

    pub fn ledger_mut(&mut self) -> &mut CorruptionLedger {
        &mut self.ledger
    }

    pub fn total_intensity(&self, subsystem: CorruptionSubsystem) -> i64 {
        self.ledger
            .entries
            .iter()
            .filter(|entry| entry.subsystem == subsystem)
            .map(|entry| entry.intensity.max(0))
            .sum()
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct CorruptionExposureRecord {
    pub incident_id: u64,
    pub subsystem: CorruptionSubsystem,
    pub intensity: i64,
    pub trust_delta: i64,
}

#[derive(Resource, Debug, Clone, Default, Serialize, Deserialize)]
pub struct CorruptionTelemetry {
    pub active_incidents: usize,
    pub exposures_this_turn: Vec<CorruptionExposureRecord>,
    pub exposures_total: u64,
}

impl CorruptionTelemetry {
    pub fn reset_turn(&mut self) {
        self.exposures_this_turn.clear();
    }

    pub fn record_exposure(&mut self, record: CorruptionExposureRecord) {
        self.exposures_this_turn.push(record);
        self.exposures_total += 1;
    }
}

#[derive(Resource, Debug, Clone, Default)]
pub struct DiplomacyLeverage {
    pub recent: Vec<CorruptionExposureRecord>,
    pub max_entries: usize,
    pub culture_signals: Vec<CultureTensionRecord>,
    pub great_discoveries: Vec<(FactionId, u16)>,
}

impl DiplomacyLeverage {
    pub fn push(&mut self, record: CorruptionExposureRecord) {
        if self.max_entries == 0 {
            self.max_entries = 16;
        }
        self.recent.push(record);
        if self.recent.len() > self.max_entries {
            let overflow = self.recent.len() - self.max_entries;
            self.recent.drain(0..overflow);
        }
    }

    pub fn push_culture_signal(&mut self, record: CultureTensionRecord) {
        if self.max_entries == 0 {
            self.max_entries = 16;
        }
        self.culture_signals.push(record);
        if self.culture_signals.len() > self.max_entries {
            let overflow = self.culture_signals.len() - self.max_entries;
            self.culture_signals.drain(0..overflow);
        }
    }

    pub fn push_great_discovery(&mut self, faction: FactionId, discovery_id: u16) {
        if self.max_entries == 0 {
            self.max_entries = 16;
        }
        self.great_discoveries.push((faction, discovery_id));
        if self.great_discoveries.len() > self.max_entries {
            let overflow = self.great_discoveries.len() - self.max_entries;
            self.great_discoveries.drain(0..overflow);
        }
    }
}

#[derive(Resource, Debug, Clone, Default, Serialize, Deserialize)]
pub struct PendingCrisisSeeds {
    pub seeds: Vec<(FactionId, u16)>,
}

impl PendingCrisisSeeds {
    pub fn push(&mut self, faction: FactionId, discovery_id: u16) {
        self.seeds.push((faction, discovery_id));
    }

    pub fn drain(&mut self) -> Vec<(FactionId, u16)> {
        std::mem::take(&mut self.seeds)
    }
}

#[derive(Resource, Debug, Clone, Default, Serialize, Deserialize)]
pub struct PendingCrisisSpawns {
    pub spawns: Vec<(FactionId, String)>,
}

impl PendingCrisisSpawns {
    pub fn push<S: Into<String>>(&mut self, faction: FactionId, archetype_id: S) {
        self.spawns.push((faction, archetype_id.into()));
    }

    pub fn drain(&mut self) -> Vec<(FactionId, String)> {
        std::mem::take(&mut self.spawns)
    }
}

#[derive(Resource, Debug, Clone, Default, Serialize, Deserialize)]
pub struct DiscoveryProgressLedger {
    pub progress: HashMap<FactionId, HashMap<u32, Scalar>>,
}

impl DiscoveryProgressLedger {
    pub fn add_progress(&mut self, faction: FactionId, discovery_id: u32, delta: Scalar) -> Scalar {
        let faction_entry = self.progress.entry(faction).or_default();
        let entry = faction_entry
            .entry(discovery_id)
            .or_insert_with(Scalar::zero);
        *entry = (*entry + delta).clamp(Scalar::zero(), Scalar::one());
        *entry
    }

    pub fn get_progress(&self, faction: FactionId, discovery_id: u32) -> Scalar {
        self.progress
            .get(&faction)
            .and_then(|map| map.get(&discovery_id))
            .copied()
            .unwrap_or_else(Scalar::zero)
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TradeDiffusionRecord {
    pub tick: u64,
    pub from: FactionId,
    pub to: FactionId,
    pub discovery_id: u32,
    pub delta: Scalar,
    pub via_migration: bool,
    pub herd_density: f32,
}

/// **Hospitality — each people's one faction-wide say over who may join it**
/// (`docs/plan_band_fission.md` §Defection).
///
/// Open (the default for every faction), another people's leavers may settle into this people's
/// bands — the wellbeing trickle's cross-people move (`advance_population_migration`) and a
/// defecting party (`advance_party_defection`). Closed, none of this people's bands is ever a
/// destination for another people; leavers with nowhere open to go stay, and the trickle's
/// *trapped* rule makes their grievance grow faster. A people's OWN bands never ask this — moving
/// between your own camps is not crossing a boundary.
///
/// Seeded from the roster beside the other per-faction resources (`FactionSecurityPolicies`'s
/// seat) and checkpointed in `SimState`; the player sets it with `set_hospitality`. AI factions
/// keep the default — nothing drives it for them.
#[derive(Resource, Debug, Clone, Default, Serialize, Deserialize)]
pub struct FactionHospitality {
    open: BTreeMap<FactionId, bool>,
    /// **A people's setting toward ONE other people**, `(host, from)` → open: it overrides the
    /// default `open` row for that people and nothing else (`docs/plan_early_diplomacy.md` §3). Set
    /// by `set_hospitality … <other faction>`; read only through [`Self::admits`].
    overrides: BTreeMap<(FactionId, FactionId), bool>,
    /// **The standing answer to a gift from one's own people** (`docs/plan_early_diplomacy.md` §1):
    /// whether a shipment of the sender's own people lands on arrival without waiting to be
    /// answered. On by default for every people, so a parent supplying its splinter is unchanged;
    /// off, the same gift becomes a pending dealing like any other. It lives here because this is
    /// the per-people policy resource the roster seeds, checkpoints and re-seeds on a runtime
    /// break-away, and a second resource would owe all three again.
    accept_own_gifts: BTreeMap<FactionId, bool>,
}

impl FactionHospitality {
    /// Every faction on the roster, open.
    pub fn new(factions: &[FactionId]) -> Self {
        let mut policies = Self::default();
        for faction in factions {
            policies.seed_faction(*faction);
        }
        policies
    }

    /// **Seed one faction, open** — every people starts with its hospitality open. The one statement of
    /// a fresh faction's row, shared by [`Self::new`] and the runtime roster path. A faction already
    /// seeded keeps its setting.
    pub fn seed_faction(&mut self, faction: FactionId) {
        self.open.entry(faction).or_insert(true);
        self.accept_own_gifts.entry(faction).or_insert(true);
    }

    /// Whether `faction`'s standing answer takes a gift from its own people on arrival. A faction
    /// with no row reads **on**, the seeded value — see [`Self::contains`].
    pub fn accepts_own_gifts(&self, faction: FactionId) -> bool {
        self.accept_own_gifts.get(&faction).copied().unwrap_or(true)
    }

    pub fn set_accept_own_gifts(&mut self, faction: FactionId, accept: bool) {
        self.accept_own_gifts.insert(faction, accept);
    }

    /// **A people's general setting** — the default row [`Self::admits`] falls back to, and the one
    /// value the frame publishes beside the overrides. A faction with no row reads **open**, which
    /// is the seeded value — see [`Self::contains`] for telling the two apart.
    ///
    /// ⛔ **Nothing decides admission from this alone.** It is the last rung of [`Self::admits`]; a
    /// reader that asked it directly would ignore a treaty's hospitality term and a per-people
    /// override.
    pub fn default_open(&self, faction: FactionId) -> bool {
        self.open.get(&faction).copied().unwrap_or(true)
    }

    pub fn set_open(&mut self, faction: FactionId, open: bool) {
        self.open.insert(faction, open);
    }

    /// `host`'s setting toward `from` alone, when one was set.
    pub fn override_for(&self, host: FactionId, from: FactionId) -> Option<bool> {
        self.overrides.get(&(host, from)).copied()
    }

    /// Set `host`'s setting toward the one people `from`. A same-people pair stores nothing.
    pub fn set_override(&mut self, host: FactionId, from: FactionId, open: bool) {
        if host != from {
            self.overrides.insert((host, from), open);
        }
    }

    /// `host`'s overrides, as `(other people, open)` in the other's id order.
    pub fn overrides_of(&self, host: FactionId) -> Vec<(FactionId, bool)> {
        self.overrides
            .range((host, FactionId(0))..=(host, FactionId(u32::MAX)))
            .map(|((_, from), open)| (*from, *open))
            .collect()
    }

    /// ⛔ **ONE QUESTION, ONE ANSWER: DOES `host`'s PEOPLE TAKE IN `from`'s?** — defection intake, a
    /// party going whole, a stationed party's post and the breeding shed's destinations all ask
    /// here and nowhere else (`docs/plan_early_diplomacy.md` §3). In order:
    ///
    /// 1. **own people — yes.** A people's own bands never ask (`factions.md`: moving between your
    ///    own camps is not crossing a boundary);
    /// 2. **a hospitality treaty term — yes**, whatever the setting below says;
    /// 3. **the override for that people**, if `host` set one;
    /// 4. **the default.**
    pub fn admits(
        &self,
        treaties: &crate::treaties::Treaties,
        host: FactionId,
        from: FactionId,
    ) -> bool {
        host == from
            || treaties.hospitality(host, from)
            || self
                .override_for(host, from)
                .unwrap_or_else(|| self.default_open(host))
    }

    /// Whether this faction was **seeded a row of its own**. [`Self::default_open`]'s fallback *is* the
    /// seeded value, so a forgotten faction reads exactly like a seeded one there; the seeding paths
    /// are asserted through this instead (`FactionSecurityPolicies::contains`'s reason).
    pub fn contains(&self, faction: FactionId) -> bool {
        self.open.contains_key(&faction)
    }
}

#[derive(Resource, Debug, Clone, Default, Serialize, Deserialize)]
pub struct TradeTelemetry {
    pub tech_diffusion_applied: u32,
    pub migration_transfers: u32,
    pub records: Vec<TradeDiffusionRecord>,
}

impl TradeTelemetry {
    pub fn reset_turn(&mut self) {
        self.tech_diffusion_applied = 0;
        self.migration_transfers = 0;
        self.records.clear();
    }

    pub fn push_record(&mut self, record: TradeDiffusionRecord) {
        self.records.push(record);
    }
}

/// Per-faction stockpile of abstracted inventory items granted by start profiles.
///
/// **Start-profile only.** Nothing in the turn loop credits or reads it: `seed_starting_inventory`
/// writes `StartProfileOverrides::inventory` here at worldgen and the Startup-only
/// `apply_trade_goods_bonus` drains the `TRADE_GOODS` grant into the opening trade-link openness
/// bonus. Ongoing production banks into the producing band's [`crate::LocalStore`] instead.
#[derive(Resource, Debug, Clone, Default, Serialize, Deserialize)]
pub struct FactionInventory {
    stockpiles: HashMap<FactionId, HashMap<String, i64>>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct FoodSiteEntry {
    pub position: UVec2,
    pub module: FoodModule,
    pub kind: FoodSiteKind,
    pub seasonal_weight: f32,
}

/// **THE GATHERING SITES — the ground a people can actually work.**
///
/// Curated once during worldgen against a latitude-band + spatial-bucket quota with a minimum
/// spacing, sized as a **share of land** and biased toward fresh water (`spawn_initial_world`,
/// #466) — 130–134 markers on a standard map — and thereafter only *reconciled* against repainted
/// terrain, never re-curated. So the set is fixed for the life of a world.
///
/// **This is the plant branch's scarcity, and since the ladder's site rule it is a live gameplay
/// rule rather than a map decoration** (`RungSiteRequirement::requires_gathering_site`): rungs 1–3
/// may only stand on a site, so *which* site a band can reach is the early game's real decision.
/// Do not confuse it with `FoodModuleTag`, which sits on ~every land tile and says only which food
/// web the ground belongs to.
/// **Only `sites` is encoded**, via [`FoodSiteRegistrySaved`]. `positions` is a pure function of it
/// — an index rebuilt by both writers below — so encoding it would spend bytes on a derived value
/// AND make the save non-reproducible, because a `HashSet` serializes as an array whose order is a
/// per-process property. `#[serde(from/into)]` reconstructs the index on decode, which keeps
/// `is_site` correct without a post-decode fixup anyone could forget to call.
#[derive(Resource, Debug, Clone, Default, Serialize, Deserialize)]
#[serde(from = "FoodSiteRegistrySaved", into = "FoodSiteRegistrySaved")]
pub struct FoodSiteRegistry {
    sites: Vec<FoodSiteEntry>,
    /// The positions of `sites`, for the per-command `is_site` test. Rebuilt with the vec by the two
    /// writers below, so it cannot drift out of step with the list it indexes.
    positions: HashSet<UVec2>,
}

/// The encoded form of [`FoodSiteRegistry`]: the curated list, and nothing derived from it.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FoodSiteRegistrySaved {
    sites: Vec<FoodSiteEntry>,
}

impl From<FoodSiteRegistrySaved> for FoodSiteRegistry {
    fn from(saved: FoodSiteRegistrySaved) -> Self {
        Self::new(saved.sites)
    }
}

impl From<FoodSiteRegistry> for FoodSiteRegistrySaved {
    fn from(registry: FoodSiteRegistry) -> Self {
        Self {
            sites: registry.sites,
        }
    }
}

/// **What the fresh-water bias pass actually did to the curated marker list** (issue #466).
///
/// The pass is a relocation, so its effect is invisible in any single map: "the markers are where
/// they are" is true whether the pass ran, was switched off, or silently stopped working. This
/// resource is the pass's own report, which is what lets a test assert the *kill switch* rather than
/// mere reproducibility — at `fresh_water_site_weight = 0.0` the claim is `moved == 0`, and there is
/// no "build the world without the pass" arm available to compare against instead.
///
/// Every field is written on **every** run of the pass, including the zero-weight early return: a
/// stale count left over from a previous build would defeat the assertion it exists to support.
#[derive(Resource, Debug, Clone, Default, Serialize, Deserialize)]
pub struct FoodSiteWaterBiasReport {
    /// Markers relocated to a higher-scoring hex in their own bucket.
    pub moved: usize,
    /// Relocated markers whose destination classified to a different food module than their origin,
    /// so the entry's `module`/`kind` were re-authored by the terrain.
    pub relabelled: usize,
    /// Markers sitting on or beside fresh water **after** the pass — the outcome the bias is for.
    pub watered: usize,
    /// Markers in the registry. Constant across the pass by construction (it never adds or drops).
    pub total: usize,
}

impl FoodSiteRegistry {
    pub fn new(entries: Vec<FoodSiteEntry>) -> Self {
        let positions = entries.iter().map(|entry| entry.position).collect();
        Self {
            sites: entries,
            positions,
        }
    }

    /// **Make `position` a gathering site if it is not one** - for a fixture that stages a worked
    /// patch on a tile the curated registry does not hold (wild gathering is site-bound, so a crew on
    /// any other ground takes nothing). The entry is a plain savanna track at full season; it adds no
    /// terrain and the tile's own food module is untouched.
    pub fn ensure_site(&mut self, position: UVec2) {
        if self.is_site(position) {
            return;
        }
        let mut entries = std::mem::take(&mut self.sites);
        entries.push(FoodSiteEntry {
            position,
            module: crate::FoodModule::SavannaGrassland,
            kind: FoodSiteKind::SavannaTrack,
            seasonal_weight: 1.0,
        });
        self.set_sites(entries);
    }

    pub fn set_sites(&mut self, entries: Vec<FoodSiteEntry>) {
        self.positions = entries.iter().map(|entry| entry.position).collect();
        self.sites = entries;
    }

    /// **Is this tile a gathering site?** The one test the plant ladder's site rule asks of the map.
    pub fn is_site(&self, position: UVec2) -> bool {
        self.positions.contains(&position)
    }

    pub fn sites(&self) -> &[FoodSiteEntry] {
        &self.sites
    }

    pub fn iter(&self) -> impl Iterator<Item = &FoodSiteEntry> {
        self.sites.iter()
    }
}

impl FactionInventory {
    pub fn add_stockpile<S: Into<String>>(&mut self, faction: FactionId, item: S, quantity: i64) {
        if quantity == 0 {
            return;
        }
        let entry = self.stockpiles.entry(faction).or_default();
        *entry.entry(item.into()).or_insert(0) += quantity;
    }

    pub fn take_stockpile(&mut self, faction: FactionId, item: &str, quantity: i64) -> i64 {
        if quantity <= 0 {
            return 0;
        }
        let Some(entry) = self.stockpiles.get_mut(&faction) else {
            return 0;
        };
        let (removable, cleanup_faction) = {
            let Some(slot) = entry.get_mut(item) else {
                return 0;
            };
            let removable = (*slot).min(quantity);
            *slot -= removable;
            if *slot == 0 {
                entry.remove(item);
            }
            (removable, entry.is_empty())
        };
        if cleanup_faction {
            self.stockpiles.remove(&faction);
        }
        removable
    }

    pub fn stockpile(&self, faction: FactionId) -> Option<&HashMap<String, i64>> {
        self.stockpiles.get(&faction)
    }

    pub fn iter(&self) -> impl Iterator<Item = (&FactionId, &HashMap<String, i64>)> {
        self.stockpiles.iter()
    }
}

/// **WHAT KIND OF THING HAPPENED** — the vocabulary of the player-facing event feed.
///
/// ⛔ **A NEW VARIANT IS APPENDED AT THE END, NEVER INSERTED.** `CommandEventLog` rides
/// [`crate::sim_state::SimState::command_events`], which is part of the **save payload**, and
/// bincode encodes a fieldless enum as its **declaration index**. Inserting a variant therefore
/// shifts every variant after it and silently re-reads an old blob's events as the wrong kinds —
/// a save-format break with no version to catch it, because the enum is not where
/// [`crate::save::SAVE_FORMAT_VERSION`] is bumped and nothing in the encoding notices.
/// Appending costs nothing and cannot break: an index nobody has written cannot be misread.
///
/// The wire spelling is [`Self::as_str`] and is keyed by **name**, so the declaration order is a
/// pure serialization fact and no reader depends on it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum CommandEventKind {
    Scout,
    FollowHerd,
    CampaignFounded,
    CampaignMilestone,
    CampaignVictory,
    Forage,
    Hunt,
    /// The animal rung-2 verb (`tame`) — the whole taming life: the command, and the meter
    /// completing. Replaces the retired `Domesticate` early-claim's kind.
    Tame,
    Cultivate,
    /// The plant rung-3 verb (`sow`) — the whole life of a Field: the command, and the build meter
    /// completing. Its own kind rather than `Cultivate`'s, because a Field and a tended patch are
    /// different rungs the player chooses between (the animal side's `Tame` set the precedent).
    Sow,
    Corral,
    /// **THE ROUTE BRANCH'S TWO TILE VERBS** — `grade` and `pave`, and the whole life of a road tile:
    /// the command, the build meter completing, and the entry retiring.
    ///
    /// **One kind for both verbs**, unlike the plant web's `Cultivate`/`Sow` split, because the
    /// player is looking at *one road on one tile* climbing its branch — the same reading
    /// [`Self::Corral`] takes for a pen and its rings. The verb itself rides the detail
    /// (`action=grade`), which is where the two are told apart.
    ///
    /// The wire field is already a string, so the feed renders it generically — no schema change.
    /// **The client's `RUNG_BY_KIND` does not carry `road`**, so it falls to that map's default rung
    /// exactly as `craft` does; giving the branch its own importance is the event dock's to decide.
    Road,
    /// **THE TWO DEPOSIT BRANCHES' WHOLE LIFE** — `fell`, `coppice` and `quarry`, the working's
    /// build meter completing, and its entry retiring (`docs/plan_extraction.md`).
    ///
    /// **One kind for all three verbs and both branches**, on [`Self::Road`]'s reading rather than
    /// the plant web's `Cultivate`/`Sow` split: the player is looking at *one working on one tile*
    /// climbing its ladder, and which verb it was rides the detail (`action=quarry`). Splitting it
    /// by branch would also make the client's importance map ask a question the sim answers better —
    /// which ladder this deposit is on is the **deposit's**, not the event's.
    ///
    /// The wire field is already a string, so the feed renders it generically — no schema change.
    Extraction,
    /// **The crafting bench** (`docs/plan_crafting_and_materials.md` §5) — a recipe put on it, taken
    /// off it, or re-crewed. One kind for the bench's whole life, the way [`Self::Corral`] is one
    /// kind for the pen's: the player is looking at one bench, not at three verbs.
    ///
    /// The wire field is already a string, so the feed renders it generically — no schema or client
    /// change (see [`Self::NarrativeBeat`]).
    Craft,
    /// **A KIT ITEM IS RUNNING DOWN** — `equipment.json`'s `life_readout` seams finally reaching the
    /// player (`docs/plan_standing_upkeep.md` §4.9 item 12). Those two fractions shipped with
    /// *"nothing in the sim branches on either"*, and the `danger` seam was deliberately set inside a
    /// kit item's rebuild time, so the warning is actionable rather than a post-mortem.
    ///
    /// **One kind, two rungs, resolved client-side.** The sim publishes only a `kind` string and a
    /// detail; the Alert/Notable/Routine ladder is `RUNG_BY_KIND`'s, so the severity rides the
    /// **detail** (`severity=warn|danger`) and never a field of its own.
    ///
    /// **It reuses `snapshot::crafting`'s own three-way answer** rather than re-deriving the
    /// thresholds — one home for the seams, and the dock and the ledger cannot disagree about when a
    /// spear is nearly out.
    KitLife,
    /// **A MATERIAL THE STANDING BILLS EAT FASTER THAN IT ARRIVES** — the alert that replaces the
    /// faction `Gear` row's `⚠ 1 band` discovery path (`docs/plan_standing_upkeep.md` §4.9 item 12).
    ///
    /// **It NAMES THE BAND**, because the bill is a band's: a faction-level line would tell the
    /// player something is wrong and not where. Driven off the standing bill the same turn publishes
    /// (`LaborAllocation::last_material_need` against `LaborAllocation::material_income`, which is
    /// the `material_upkeep_income` row's own producer — bench included), so the event and the
    /// disclosure row cannot describe different turns **or different inflows**.
    MaterialShortfall,
    /// **A MATERIAL THE BENCH'S QUEUE WILL RUN SHORT OF** (`docs/plan_crafting_and_materials.md` §7,
    /// "Queue"). Looks past one pass: the stock on hand against every pass still to draw across the
    /// whole queue (`systems::queue_material_shortfalls`, the one function the wire's
    /// `BenchOrder.shortToFinish` reads too), so a band hears it before the bench stalls.
    ///
    /// **Edge-gated per band per material** on `LaborAllocation::bench_short_warned`, and fired
    /// whether or not the bench is staffed — a short queue is short either way. It names the band,
    /// and the detail carries `status=bench_short material= short= held=`.
    BenchMaterialShort,
    /// A **dangerous hunt** produced band casualties (Predators Phase 0, `docs/plan_predators.md`). The
    /// hunt-danger combat resolution pushes this whenever hunting an animal that fights back
    /// (`attack × ferocity > 0` — mammoth, ox) costs the party casualties (killed and/or wounded; the
    /// event fires on `killed + wounded > 0`, so a wound-only hunt narrates too). The hunting party
    /// answers the danger with its own hunters — **Warriors do NOT mitigate a hunt**.
    HuntDanger,
    /// **A hunt happened, and these are its facts** (`docs/plan_hunt_through_combat.md` §6.6) —
    /// animals engaged, how many fled before contact, animals killed, hunters lost or wounded,
    /// **which bound ran out first** (engagement / the floor / carry / the fight), and what came home
    /// (carried) against what the pack could not seat (wasted).
    ///
    /// **Facts, never a composed judgement.** Issue #272's notification system owns importance and
    /// phrasing; the hunt owns what happened. Every number rides the `key=value` detail so a consumer
    /// reads the resolution rather than this arc's guess at an importance ladder — which is also why
    /// the label names only the species and the count, and asserts nothing about whether the turn
    /// went well.
    ///
    /// **It is the visibility half of §11's first open question**: for most species the escapement
    /// floor binds long before engagement does, so an `engage_rate` authored too low silently becomes
    /// a *second* floor. `bound=engagement` is what makes that legible instead of mysterious.
    ///
    /// Gated on the hunt having *happened* (`engaged > 0`) and on nothing else — a fact gate, not an
    /// importance one. It is deliberately **not** the wounded-only twin of [`Self::HuntDanger`]: that
    /// line stays gated on a death, and this carries `hunters_wounded` on every hunt instead.
    HuntReport,
    /// **A pack reached a camp and a battle began** (`docs/plan_battles.md`). Detail carries the
    /// opening headcounts of the army, the militia and the pack.
    BattleStarted,
    /// **One turn's rounds at a camp** - what the fight cost both sides. Notable.
    BattleRound,
    /// **A group broke** - the warriors, the militia or the pack.
    BattleGroupBroke,
    /// **A battle settled** - the camp held, fell, or was spared. Alert-worthy.
    BattleEnded,
    /// **Part of the militia the call raised found no weapon** and did not muster. Notable.
    MilitiaShort,
    CancelOrder,
    SiteDiscovered,
    /// **Two bands met after having no live tie** - a gathering (`docs/plan_civilization_steps.md`
    /// section "The gathering is detected, not commanded"). One row per participating people,
    /// tagged with that people's band; the detail names both bands and the tile.
    GatheringHeld,
    ExpeditionSent,
    ExpeditionArrived,
    ExpeditionRecalled,
    ExpeditionReturned,
    /// **A shipment landed in another band's camp** — a trade expedition reached its destination and
    /// handed its cargo over (`docs/plan_contact_and_logistics.md` §Q5, arc #527).
    ///
    /// **Its own kind rather than one of the expedition lines around it**, because it is the one
    /// expedition event that happens somewhere *other people* live: goods crossing from one people
    /// to another is a beat, where a party reaching a waypoint is progress. It is also, deliberately,
    /// not gated on the two bands sharing a faction — faction is a property of the endpoint, so this
    /// line reads the same for a lifeline to your own splinter and for a first exchange with
    /// strangers.
    TradeDelivered,
    /// **A band split in two where it stood** — the `split_band` verb
    /// (`docs/plan_band_fission.md`). It is also the failure channel for a refused split, so a band
    /// that cannot split says why on the same kind the success would have used.
    ///
    /// Rare, player-initiated and irreversible, which is what separates it from the
    /// expedition lines around it: those report a party's ordinary progress, this reports the map
    /// gaining a second band.
    BandFounded,
    /// A narrative beat from The Telling (`core_sim::telling`). The wire field is already a
    /// string, so the feed renders new kinds generically — no schema or client change.
    NarrativeBeat,
    /// A **fork** from The Telling was answered (by the player, or by the expiry valve resolving
    /// it to its defer choice). The chosen line joins the story record rather than the decision
    /// being a silent state change.
    NarrativeFork,
    /// A managed herd **became under-contained** (neglect-escape slice 2,
    /// `docs/plan_fauna_neglect_escape.md` §4): too few herders to hold all its animals, so it is
    /// shedding whole animals into the wild web. Edge-gated (fires once on the transition, not every
    /// turn), distinct from the pen-*lost* (`Corral`) and pen-*starving* (`Corral`) edges — this is the
    /// herder-shortfall edge, and it applies to pastoral herds too.
    HerdUnderHerded,
    /// **A whole child was born** into a band (`systems::population`). Births are a per-turn *rate*
    /// (`working × fertility`), so this fires when the band's birth accumulator crosses a whole
    /// person — never once per turn, and never rounded per turn. See
    /// [`crate::components::DemographicFlowAccumulator`].
    Born,
    /// **Whole people died** in one age bracket, with the dominant cause (hunger or cold) recorded
    /// on the turn the accumulator crossed. The cause is carried on the event rather than
    /// re-derived later: post-turn state no longer knows which term killed them.
    Died,
    /// **A child reached working age** — the maturation accumulator crossed a whole person, which is
    /// a new pair of hands rather than merely a bigger head-count.
    CameOfAge,
    /// **People left or joined a band** through discontent-driven migration. Whole counts already
    /// (`PopulationCohort::last_emigrated` / `last_immigrated`), so this kind needs no accumulator.
    Migrated,
    /// **Workers reached elderhood** — the aging accumulator crossed a whole person. The twin of
    /// [`CommandEventKind::CameOfAge`] at the other end of a working life: it moves nobody in or
    /// out of the band, but it is a pair of hands the player no longer has, which is why the
    /// workforce shrinking is announced rather than merely happening.
    Aged,
    /// **A WHOLE BAND CHANGED FACTION** — a cross-people move left the remnant too small to staff
    /// itself and it went over with its leavers (`advance_population_migration`,
    /// `docs/plan_band_fission.md` §"A whole band goes over only in the extreme").
    ///
    /// **One kind, pushed TWICE — once under the faction that lost the band, once under the faction
    /// that gained it** — because `snapshot::campaign::command_events_to_state` files a frame's feed
    /// by `entry.faction == viewer`, so a single entry would reach exactly one of the two players
    /// who need to know. Which side of the handover a row describes rides the detail
    /// (`side=lost|gained`), on [`Self::Road`]'s reading: the player is looking at *one band
    /// changing hands*, not at two unrelated events.
    ///
    /// **Appended last, on the rule stated at the top of this enum**: it arrived after [`Self::Aged`]
    /// and sits after it, so no shipped variant's bincode index moved.
    BandChangedHands,
    /// **A detached party left its people and joined another's band**
    /// (`systems::advance_party_defection`, `docs/plan_band_fission.md` §"Scouts: a party goes
    /// whole").
    ///
    /// **Pushed twice, and deliberately NOT symmetric.** The losing people is told one generic line
    /// — *"Your scouting party has left your control."* — whose detail carries only `side=lost` and
    /// the `expedition=` handle of the marker that vanished: no reason, no place, no destination,
    /// because out of communication range they have no way to know why their people did not come
    /// back. The receiving people's line names the band the party joined (`band=`, `count=`,
    /// `from=<faction>`, `side=gained`), the same tokens a migration arrival carries.
    ///
    /// **Appended last**, after [`Self::BandChangedHands`], so no shipped variant's bincode index
    /// moved.
    PartyDefected,
    /// **An opening loadout was refused** — the `set_starting_loadout` verb
    /// (`core_sim::starting_loadout`) turned the whole order down, and the detail is the reason.
    ///
    /// **A refusal has to be said on the feed because nothing else moves.** Populations ship as
    /// diffs, and a refused order leaves the band's row exactly as it stood, so without this line the
    /// client keeps its optimistic picks on screen with no word that the sim never took them. The
    /// entry names the refused band ([`CommandEventEntry::band`]) so the outfitting card can find its
    /// own refusal. An accepted loadout pushes nothing: the band's republished row is the
    /// confirmation.
    ///
    /// **Appended last**, after [`Self::PartyDefected`], so no shipped variant's bincode index moved.
    StartingLoadout,
    /// **A cut-off, aggrieved group of bands became a people of its own**
    /// (`systems::independence`, `docs/plan_band_fission.md` §Independence, #284).
    ///
    /// **Pushed twice per band, once per side** — [`Self::BandChangedHands`]' shape and for its
    /// reason (the feed is per-faction on the wire). The people left behind is told the band *"no
    /// longer answers to us"* and the new people is told it *"broke away"*; both rows carry
    /// `band=/from=/to=` and `side=lost|gained`. Its own kind rather than a `band_changed_hands`
    /// row because nobody was joined: the receiving people did not exist a turn earlier.
    ///
    /// **Appended last**, after [`Self::StartingLoadout`], so no shipped variant's bincode index
    /// moved.
    BandBrokeAway,
    /// **A people lost its last live tie to one of its own bands** — the band went from in touch
    /// with its people's heart to cut off this turn (`systems::independence`). Edge-gated: fired on
    /// the transition, never while the band stays out of touch. Filed under the band's own people
    /// only; detail `band=`.
    ///
    /// **Appended last**, after [`Self::BandBrokeAway`].
    LostTouch,
    /// **Another people's culture began pulling one of the owner's bands** — the pair entered
    /// phase Pulled or above from no entry (`systems::culture_pressure`). Edge-gated: fired on
    /// entry only, never while the pull stands and never on a later phase change. Filed under the
    /// band's owner; detail `band=<id> faction=<pulling people's id>`.
    ///
    /// **Appended last**, after [`Self::LostTouch`].
    CulturePull,
    /// **A pending dealing's life** (`crate::dealings`, `docs/plan_early_diplomacy.md` §1): an offer
    /// arriving, and its being accepted, refused, expired or withdrawn. One kind for the whole life,
    /// [`Self::Road`]'s reading — the player is looking at *one dealing* — with the stage in the
    /// detail's `status=`.
    ///
    /// **Pushed once per side**, [`Self::BandChangedHands`]' shape and for its reason (the feed is
    /// per-faction on the wire): the sender's row carries `destination=<band>`, the receiver's
    /// `sender=<band>` and `from=<faction>`, and both carry `dealing=<id>`. Band ids ride as tokens so
    /// a client swaps in its own label.
    ///
    /// **Appended last**, after [`Self::CulturePull`], so no shipped variant's bincode index moved.
    Dealing,
    /// **A treaty's life** (`crate::treaties`): put in force, amended, ended (a breach) or lapsed
    /// when a people is no more. Pushed once per people, [`Self::Dealing`]'s shape; the detail's
    /// `status=` carries the stage and `with=<faction>` names the other people. Appended last.
    Treaty,
    /// **A band accepted a leader** (`crate::leadership`) -- directed work that succeeded often
    /// enough made a chief, or an elders' council, emerge. Fired once per band, ever. Filed under
    /// the band's own people; detail `kind=chief|elder_council name=<name>`, and the entry carries
    /// the band (`with_band`). Appended last, after [`Self::Treaty`].
    LeaderEmerged,
    /// **Linked bands that share a gathering place became a tribe** (`crate::tribe`). Filed under
    /// the tribe's people against its largest band (`with_band`); detail
    /// `tribe=<id> kind=paramount_chief|council_of_chiefs leader=<name>`.
    /// Appended last, after [`Self::LeaderEmerged`].
    TribeFormed,
    /// **A band joined a tribe**: against that band; label "Band <id> joins the <tribe>", detail `tribe=<id> band=<BandId>`.
    TribeBandJoined,
    /// **A band left a tribe** (its link broke or it took another place): against that band, the
    /// [`Self::TribeBandJoined`] shape. A band that died is not announced.
    TribeBandLeft,
    /// **A tribe dissolved**: against its largest former band still standing; detail
    /// `tribe=<id>`.
    TribeDissolved,
    /// **A settlement reached a stage it was not at the turn before**, told only for the CITY row
    /// (the stage the config flags `announce`): the first turn a settlement (a tribe, or a lone
    /// band in none) newly meets it. Edge-gated on `SettlementStages`' stored stage, so it fires
    /// once per rising crossing (`.claude/rules/core_sim/campaign.md` -> "Settlements").
    SettlementStageReached,
    /// **A city's layer came off** (`crate::city`): its wards missed the city row for the grace, or
    /// no ward kept a leader. Against the seat band; detail `city=<id>`. Appended last.
    CityFell,
    /// **A band became a ward of a city**: against that band; detail `city=<id> band=<BandId>`.
    WardJoined,
    /// **A ward was cut off from its city** (its link broke): the [`Self::WardJoined`] shape.
    WardLeft,
    /// **A winning unit raided a camp** (`army::victory`): pushed once per side, `BandChangedHands`'
    /// shape - `band=<id> from=<faction> to=<faction> side=lost|gained`, plus `captives=<n>`.
    /// Appended after [`Self::WardLeft`].
    CampRaided,
    /// **A winning unit razed a camp** - the raid, then the burn and the wrecked improvements. Same shape.
    CampRazed,
    /// **A winning unit conquered a camp** - the band changed people. Same shape.
    CampConquered,
    /// **Another people's away army came into the owner's sight** (`army::sighting`): edge-gated on
    /// the sighted set, so it fires on entry and again after the army left sight and returned.
    /// Detail `unit=<id> faction=<id> x= y= size= near_unit=<id>|near_band=<id> near_name=
    /// distance= direction=`. Appended after [`Self::CampConquered`].
    ArmySighted,
    /// **An army that is closing on one of the viewer's camps came into sight, or changed status**
    /// (`army::sighting`): the Alert twin of [`Self::ArmySighted`], same detail plus `toward_band=
    /// toward_name= hexes_away= turns_to_reach=`. Appended after [`Self::ArmySighted`].
    ArmyClosing,
    /// **A unit marching on a camp halted at its gates** (`war`, `war.standoff_turns`): one row to
    /// the camp's people and one to the unit's. Detail `unit= faction= band= standoff_turns=`.
    ArmyAtGates,
    /// **Another people's recon party came into the owner's sight** (`army::sighting`, kind
    /// `scouts`): a Notable line, edge-gated like [`Self::ArmySighted`]. Detail
    /// `unit=<key> faction= x= y= size= kind=scouts near_...`; `unit` is the key `unit_attack`
    /// takes to chase it. Appended after [`Self::ArmyAtGates`].
    ScoutsSighted,
    /// **A wild carnivore pack came into the owner's sight** (`army::pack_sighting`): a Notable
    /// line, edge-gated on the people's `SightedPacks`. Detail `herd= species= x= y= band=
    /// band_name= distance=` (the nearest own camp). Appended after [`Self::ScoutsSighted`].
    PredatorSighted,
    /// **A sighted pack has set off for one of the owner's camps** (`army::pack_sighting`): the Alert
    /// twin of [`Self::PredatorSighted`], same detail, `band=` the camp it is closing on. Appended
    /// after [`Self::PredatorSighted`].
    PredatorClosing,
    /// **A winning unit withdrew from a camp** (`army::victory`, the `Withdraw` order): the camp
    /// outcome rows' shape with `captives=0` and no goods tokens. Appended after
    /// [`Self::PredatorClosing`].
    CampWithdrawn,
    /// **A battle between two other peoples that this people watched** (`battle::witness`): one
    /// informational line per onlooker the turn the battle settles, no band on it. Appended after
    /// [`Self::CampWithdrawn`].
    BattleWitnessed,
    /// A later leader earned by a band or a tribe joined the pool (#956).
    LeaderRose,
    /// A leader took a post, or began acting for a tribe (#956).
    LeaderPosted,
    /// A unit's leader died in battle (#956).
    LeaderDied,
    /// A headquarters was overrun; both peoples get one (#956).
    HeadquartersOverrun,
    /// A leader has grown old (`crate::leaders::old_entry`), told once.
    LeaderOld,
    /// **Two peoples became hostile, or stopped being** (`hostility`): one line per people,
    /// `status=opened|cooled|peace`. Appended after [`Self::BattleWitnessed`].
    Hostility,
    /// **Soldiers reached a source** (`warn_soldiers::scatter`): the crew of the people sent against
    /// was scattered, or nobody was there. One line to each people (the sender's alone when nobody
    /// was there), detail `status=scattered|empty unit= source= faction= against= [bands=]`.
    /// Appended after [`Self::Hostility`].
    SourceScattered,
    /// **A unit left the source it held** (`warn_soldiers::tell_hold_ended`): detail `status=left
    /// reason=food|recalled|... unit= source= faction= against=`, told to both peoples. Appended after
    /// [`Self::SourceScattered`].
    SourceHoldEnded,
    /// **A holding unit razed what stood on its source** (`unit_source raze`): detail `status=razed
    /// unit= source= faction= against= count=`, told to both peoples. Appended after
    /// [`Self::SourceHoldEnded`].
    SourceRazed,
    /// **A holding unit took what stood on its source** (`unit_source take`): detail `status=taken
    /// unit= source= faction= against= count= band= opened=`, told to both peoples. Appended after
    /// [`Self::SourceRazed`].
    SourceTaken,
    /// **The army a unit was chasing got away** (`war::tell_chases_lost`): the chased army folded
    /// home or is gone, and the chase ends. One line to the chaser's people, detail
    /// `status=fell_back|gone unit= enemy_unit= against= fought=0|1 next=home|camp [camp=] x= y=
    /// enemy_name= unit_name=` (names with spaces as underscores). Appended after
    /// [`Self::SourceTaken`].
    ArmyGotAway,
}

impl CommandEventKind {
    pub fn as_str(&self) -> &'static str {
        match self {
            CommandEventKind::Scout => "scout",
            CommandEventKind::FollowHerd => "follow_herd",
            CommandEventKind::CampaignFounded => "campaign_founded",
            CommandEventKind::CampaignMilestone => "campaign_milestone",
            CommandEventKind::CampaignVictory => "campaign_victory",
            CommandEventKind::Forage => "forage",
            CommandEventKind::Hunt => "hunt",
            CommandEventKind::Tame => "tame",
            CommandEventKind::Cultivate => "cultivate",
            CommandEventKind::Sow => "sow",
            CommandEventKind::Corral => "corral",
            CommandEventKind::Road => "road",
            CommandEventKind::Extraction => "extraction",
            CommandEventKind::Craft => "craft",
            CommandEventKind::KitLife => "kit_life",
            CommandEventKind::MaterialShortfall => "material_shortfall",
            CommandEventKind::BenchMaterialShort => "bench_material_short",
            CommandEventKind::HuntDanger => "hunt_danger",
            CommandEventKind::HuntReport => "hunt_report",
            CommandEventKind::BattleStarted => "battle_started",
            CommandEventKind::BattleRound => "battle_round",
            CommandEventKind::BattleGroupBroke => "battle_group_broke",
            CommandEventKind::BattleEnded => "battle_ended",
            CommandEventKind::MilitiaShort => "militia_short",
            CommandEventKind::CancelOrder => "cancel_order",
            CommandEventKind::SiteDiscovered => "site_discovered",
            CommandEventKind::GatheringHeld => "gathering_held",
            CommandEventKind::ExpeditionSent => "expedition_sent",
            CommandEventKind::ExpeditionArrived => "expedition_arrived",
            CommandEventKind::ExpeditionRecalled => "expedition_recalled",
            CommandEventKind::ExpeditionReturned => "expedition_returned",
            CommandEventKind::TradeDelivered => "trade_delivered",
            CommandEventKind::BandFounded => "band_founded",
            CommandEventKind::NarrativeBeat => "narrative_beat",
            CommandEventKind::NarrativeFork => "narrative_fork",
            CommandEventKind::HerdUnderHerded => "herd_under_herded",
            CommandEventKind::Born => "born",
            CommandEventKind::Died => "died",
            CommandEventKind::CameOfAge => "came_of_age",
            CommandEventKind::Migrated => "migrated",
            CommandEventKind::BandChangedHands => "band_changed_hands",
            CommandEventKind::PartyDefected => "party_defected",
            CommandEventKind::Aged => "aged",
            CommandEventKind::StartingLoadout => "starting_loadout",
            CommandEventKind::BandBrokeAway => "band_broke_away",
            CommandEventKind::LostTouch => "lost_touch",
            CommandEventKind::CulturePull => "culture_pull",
            CommandEventKind::Dealing => "dealing",
            CommandEventKind::Treaty => "treaty",
            CommandEventKind::LeaderEmerged => "leader_emerged",
            CommandEventKind::TribeFormed => "tribe_formed",
            CommandEventKind::TribeBandJoined => "tribe_band_joined",
            CommandEventKind::TribeBandLeft => "tribe_band_left",
            CommandEventKind::TribeDissolved => "tribe_dissolved",
            CommandEventKind::SettlementStageReached => "settlement_stage_reached",
            CommandEventKind::CityFell => "city_fell",
            CommandEventKind::WardJoined => "ward_joined",
            CommandEventKind::WardLeft => "ward_left",
            CommandEventKind::CampRaided => "camp_raided",
            CommandEventKind::CampRazed => "camp_razed",
            CommandEventKind::CampConquered => "camp_conquered",
            CommandEventKind::CampWithdrawn => "camp_withdrawn",
            CommandEventKind::ArmySighted => "army_sighted",
            CommandEventKind::ArmyClosing => "army_closing",
            CommandEventKind::ArmyAtGates => "army_at_gates",
            CommandEventKind::ScoutsSighted => "scouts_sighted",
            CommandEventKind::PredatorSighted => "predator_sighted",
            CommandEventKind::PredatorClosing => "predator_closing",
            CommandEventKind::BattleWitnessed => "battle_witnessed",
            CommandEventKind::LeaderRose => "leader_rose",
            CommandEventKind::LeaderPosted => "leader_posted",
            CommandEventKind::LeaderDied => "leader_died",
            CommandEventKind::HeadquartersOverrun => "headquarters_overrun",
            CommandEventKind::LeaderOld => "leader_old",
            CommandEventKind::Hostility => "hostility",
            CommandEventKind::SourceScattered => "source_scattered",
            CommandEventKind::SourceHoldEnded => "source_hold_ended",
            CommandEventKind::SourceRazed => "source_razed",
            CommandEventKind::SourceTaken => "source_taken",
            CommandEventKind::ArmyGotAway => "army_got_away",
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CommandEventEntry {
    pub tick: u64,
    pub kind: CommandEventKind,
    pub faction: FactionId,
    pub label: String,
    pub detail: Option<String>,
    /// Monotonic publication sequence, assigned by [`CommandEventLog::push`] and **never reused**,
    /// so the delta path can ship only the rows appended since a client's cursor
    /// (`snapshot::diff_appended`).
    ///
    /// **One-based**, and that is load-bearing: a cursor is compared with `seq > cursor`, so `0`
    /// has to mean *no event* — a zeroth event would be permanently unsendable to a client whose
    /// cursor starts at `0`. Every `new` leaves it `0` for the same reason: an unpushed entry
    /// carries the "no sequence" value, and the log is the only writer.
    pub seq: u64,
    /// **The one band this event is about**, or [`NO_EVENT_BAND`] when it is not about a single
    /// band. Set with [`Self::with_band`]; every `new` leaves it unset.
    ///
    /// It exists so a client can file a line against the band it concerns without parsing the
    /// detail — today, so the outfitting card finds a refused `starting_loadout` for *its* band.
    /// The raw `u64` rather than a [`crate::components::BandId`] because `0` is the wire's
    /// "no band" and [`BandIdAllocator`] never issues it.
    pub band: u64,
}

impl CommandEventEntry {
    pub fn new<S: Into<String>>(
        tick: u64,
        kind: CommandEventKind,
        faction: FactionId,
        label: S,
        detail: Option<String>,
    ) -> Self {
        Self {
            tick,
            kind,
            faction,
            label: label.into(),
            detail,
            // The real value is stamped by `CommandEventLog::push` — the log owns the sequence, so
            // no call site can hand out a number the log has already issued. `0` is the
            // never-pushed value; real sequences start at 1.
            seq: 0,
            band: NO_EVENT_BAND,
        }
    }

    /// Name the band this event is about — see [`Self::band`].
    pub fn with_band(mut self, band: crate::components::BandId) -> Self {
        self.band = band.0;
        self
    }
}

/// [`CommandEventEntry::band`]'s "not about one band" value. Zero because [`BandIdAllocator`] starts
/// at [`FIRST_BAND_ID`], so no real band can hold it — the same value the client reads as no band.
pub const NO_EVENT_BAND: u64 = 0;

/// Hard cap on how many entries the log will hold **regardless of the turn window**.
///
/// The window is the real bound; this is the backstop that stops one pathological turn (a
/// crisis firing an event per band per source) from growing the log — and therefore the resync
/// snapshot — without limit. Reaching it means events from *within* the window are dropped, so it
/// is set well above a normal turn's traffic rather than at it.
const MAX_RETAINED_EVENTS: usize = 512;

/// The first sequence a log issues. **Not zero** — a delta ships the rows whose `seq` exceeds the
/// client's cursor, and a fresh cursor is `0`, so a zeroth event could never be sent.
const FIRST_COMMAND_EVENT_SEQ: u64 = 1;

/// The player-facing feed of resolved commands and world events, bounded by a **turn window**.
///
/// It used to keep the newest 32 entries. Once the sim reports births, deaths and coming-of-age
/// per band, a count-bounded ring evicts a wolf raid within two turns — the bound would eat exactly
/// what it exists to preserve. A turn window drops whole turns off the back instead, which is the
/// unit the player (and the client's grouped log) thinks in.
#[derive(Resource, Debug, Clone, Serialize, Deserialize)]
pub struct CommandEventLog {
    entries: Vec<CommandEventEntry>,
    retention_turns: u64,
    next_seq: u64,
}

impl Default for CommandEventLog {
    fn default() -> Self {
        Self::with_retention_turns(default_command_events_retention_turns())
    }
}

impl CommandEventLog {
    pub fn with_retention_turns(retention_turns: u64) -> Self {
        Self {
            entries: Vec::new(),
            retention_turns,
            // One-based — see `CommandEventEntry::seq`.
            next_seq: FIRST_COMMAND_EVENT_SEQ,
        }
    }

    /// Append an event, stamping it with the next sequence number, then drop every entry that has
    /// fallen out of the turn window.
    ///
    /// The newest entry's tick is the window's anchor: pushes are monotonic in tick (a turn
    /// resolves before the next one starts, and a rollback replaces the whole log), so the entry
    /// just pushed is the latest turn the log knows about.
    pub fn push(&mut self, mut entry: CommandEventEntry) {
        entry.seq = self.next_seq;
        self.next_seq = self.next_seq.saturating_add(1);
        let anchor = entry.tick;
        self.entries.push(entry);
        self.evict(anchor);
    }

    pub fn iter(&self) -> impl Iterator<Item = &CommandEventEntry> {
        self.entries.iter()
    }

    /// How many **distinct turns** the window keeps, counting the newest one — see [`Self::evict`].
    pub fn retention_turns(&self) -> u64 {
        self.retention_turns
    }

    /// Re-window the log (a `simulation_config.json` reload), pruning immediately so the live log
    /// matches the number the snapshot is about to publish.
    pub fn set_retention_turns(&mut self, retention_turns: u64) {
        self.retention_turns = retention_turns;
        if let Some(anchor) = self.entries.last().map(|entry| entry.tick) {
            self.evict(anchor);
        }
    }

    /// The sequence the **next** push will claim — i.e. one past the highest issued.
    pub fn next_seq(&self) -> u64 {
        self.next_seq
    }

    /// Every retained entry appended after `cursor`, oldest first. The delta path's whole reason
    /// for the sequence: a client holding `cursor` needs exactly these rows.
    pub fn appended_since(&self, cursor: u64) -> impl Iterator<Item = &CommandEventEntry> {
        self.entries.iter().filter(move |entry| entry.seq > cursor)
    }

    /// Drop everything older than the window anchored at `anchor_tick`, then apply the backstop.
    ///
    /// The window is **inclusive of the anchor turn**, so `retention_turns` of N keeps ticks
    /// `anchor − (N − 1) ..= anchor` — exactly N distinct turns, which is what the config key's
    /// name promises and what the client's own prune keeps. (It used to reach back N turns *past*
    /// the anchor and so kept N+1, shipping one turn the dock immediately discarded.)
    ///
    /// The `N − 1` leans on `retention_turns` never being zero:
    /// [`SimulationConfigError::ZeroCommandEventsRetentionTurns`] rejects a configured `0` at parse
    /// time, which is also what makes the number representable on the wire. `saturating_sub` keeps
    /// a hand-built zero-turn log (only reachable through [`Self::with_retention_turns`]) at the
    /// anchor turn alone rather than underflowing into "keep everything" — but the config guard is
    /// the invariant, so restore it before removing it.
    fn evict(&mut self, anchor_tick: u64) {
        let turns_before_anchor = self.retention_turns.saturating_sub(1);
        let oldest_kept = anchor_tick.saturating_sub(turns_before_anchor);
        let stale = self
            .entries
            .iter()
            .take_while(|entry| entry.tick < oldest_kept)
            .count();
        if stale > 0 {
            self.entries.drain(0..stale);
        }
        if self.entries.len() > MAX_RETAINED_EVENTS {
            let overflow = self.entries.len() - MAX_RETAINED_EVENTS;
            self.entries.drain(0..overflow);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::config_load::{clear_override_paths, lock_config_registry_for_test};
    use crate::config_override::install_config_override;
    use sim_runtime::commands::ConfigOverrideKind;
    use std::net::Ipv4Addr;

    /// A climate value the shipped `simulation_config.json` does not carry, so "the staged override
    /// decided this" cannot be confused with "the file did".
    const STAGED_EQUATOR_TEMP: f32 = 33.5;
    /// What the *outgoing* world was running on. Distinct from both the shipped and the staged
    /// value, so a config cloned from the old world is unmistakable in the assertion.
    const OUTGOING_EQUATOR_TEMP: f32 = 11.25;
    /// Stands in for a port block that auto-bumped at boot: a base the file never named, which the
    /// running process nonetheless holds.
    const BUMPED_PORT_BASE: u16 = 41530;

    /// **A staged `simulation` override must reach the world the next New Game builds, and only what
    /// the file cannot know may survive that rebuild.**
    ///
    /// The rebuild used to clone the *outgoing* world's `SimulationConfig`, so every lever the
    /// client's tuning panel exposes under the `simulation` kind installed, logged, and then did
    /// nothing at all. Reloading afresh is only half the answer, though: `fog_enabled` and the bound
    /// ports exist nowhere on disk, and a New Game that took the file's word for them would silently
    /// undo a `set_fog` and start claiming ports the process never bound.
    ///
    /// `crisis_auto_seed` is the counter-example, and it is asserted here for that reason: it is an
    /// ordinary lever in `simulation_config.json`, so carrying it would make it permanently
    /// un-overridable — the exact failure the fresh load exists to fix, one field over.
    #[test]
    fn a_new_world_config_takes_the_file_and_keeps_only_what_the_file_cannot_know() {
        // The override registry is process-global; this is the guard that serializes every test
        // that stages into it.
        let _guard = lock_config_registry_for_test();
        clear_override_paths();

        let dir = std::env::temp_dir().join(format!(
            "shadow_scale_new_world_config_{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&dir);
        install_config_override(
            ConfigOverrideKind::Simulation,
            &format!(r#"{{"climate": {{"equator_temp": {STAGED_EQUATOR_TEMP}}}}}"#),
            &dir,
        )
        .expect("an equator temperature inside its range is valid");

        let shipped = SimulationConfig::builtin();
        assert_ne!(
            shipped.climate.equator_temp, STAGED_EQUATOR_TEMP,
            "the staged value must differ from the shipped one or this test proves nothing"
        );

        let mut outgoing = shipped.clone();
        outgoing.climate.equator_temp = OUTGOING_EQUATOR_TEMP;
        outgoing.fog_enabled = !shipped.fog_enabled;
        // Negated so the outgoing value is unmistakably not the file's: whichever of the two the
        // rebuild ends up with, the assertions below can tell which.
        outgoing.crisis_auto_seed = !shipped.crisis_auto_seed;
        assert!(apply_port_base(&mut outgoing, BUMPED_PORT_BASE));

        let rebuilt = load_simulation_config_for_new_world(&outgoing);

        // Whatever the assertions below find, nothing else in this process may keep loading the
        // staged file.
        clear_override_paths();

        assert_eq!(
            rebuilt.climate.equator_temp, STAGED_EQUATOR_TEMP,
            "the new world must boot on the staged override, not on the outgoing world's config"
        );
        assert_eq!(
            rebuilt.fog_enabled, outgoing.fog_enabled,
            "a New Game must not undo `set_fog`"
        );
        assert_eq!(
            rebuilt.crisis_auto_seed, shipped.crisis_auto_seed,
            "`crisis_auto_seed` is a file lever, so a New Game must take the file's value and not \
             the outgoing world's — carrying it would make it un-overridable"
        );
        for (rebuilt_bind, carried) in [
            (rebuilt.port_base_bind, outgoing.port_base_bind),
            (rebuilt.command_bind, outgoing.command_bind),
            (rebuilt.snapshot_flat_bind, outgoing.snapshot_flat_bind),
            (rebuilt.log_bind, outgoing.log_bind),
        ] {
            assert_eq!(
                rebuilt_bind, carried,
                "the rebuilt config must describe the ports the process actually holds"
            );
        }
    }

    #[test]
    fn apply_port_base_overrides_ports_and_preserves_hosts() {
        let mut config = SimulationConfig::builtin();
        let base: u16 = 42000;
        assert!(apply_port_base(&mut config, base));

        assert_eq!(config.port_base_bind.port(), base);
        assert_eq!(config.command_bind.port(), base + COMMAND_PORT_OFFSET);
        assert_eq!(
            config.snapshot_flat_bind.port(),
            base + SNAPSHOT_FLAT_PORT_OFFSET
        );
        assert_eq!(config.log_bind.port(), base + LOG_PORT_OFFSET);

        for bind in [
            config.port_base_bind,
            config.command_bind,
            config.snapshot_flat_bind,
            config.log_bind,
        ] {
            assert_eq!(bind.ip(), Ipv4Addr::LOCALHOST);
        }
    }

    #[test]
    fn apply_port_base_rejects_overflow_and_leaves_ports_unchanged() {
        let mut config = SimulationConfig::builtin();
        let before = (
            config.port_base_bind.port(),
            config.command_bind.port(),
            config.snapshot_flat_bind.port(),
            config.log_bind.port(),
        );

        // 65533 + LOG_PORT_OFFSET (3) overflows u16.
        assert!(!apply_port_base(&mut config, 65533));

        assert_eq!(
            (
                config.port_base_bind.port(),
                config.command_bind.port(),
                config.snapshot_flat_bind.port(),
                config.log_bind.port(),
            ),
            before
        );
    }

    #[test]
    fn apply_port_base_rejects_zero_and_leaves_ports_unchanged() {
        let mut config = SimulationConfig::builtin();
        let before = (
            config.port_base_bind.port(),
            config.command_bind.port(),
            config.snapshot_flat_bind.port(),
            config.log_bind.port(),
        );

        // base 0 is the wildcard-port sentinel, not a block; below MIN_PORT_BASE.
        assert!(!apply_port_base(&mut config, 0));

        assert_eq!(
            (
                config.port_base_bind.port(),
                config.command_bind.port(),
                config.snapshot_flat_bind.port(),
                config.log_bind.port(),
            ),
            before
        );
    }

    fn event(tick: u64) -> CommandEventEntry {
        CommandEventEntry::new(
            tick,
            CommandEventKind::Born,
            FactionId(0),
            format!("tick {tick}"),
            None,
        )
    }

    /// The sequence numbers a log currently holds, oldest first.
    fn seqs(log: &CommandEventLog) -> Vec<u64> {
        log.iter().map(|entry| entry.seq).collect()
    }

    /// The window drops whole TURNS, which is the point of replacing the 32-entry ring: a turn that
    /// fires twenty events must not evict the previous turn's.
    #[test]
    fn the_turn_window_evicts_by_tick_not_by_count() {
        let mut log = CommandEventLog::with_retention_turns(2);
        for tick in 0..=1u64 {
            for _ in 0..20 {
                log.push(event(tick));
            }
        }
        assert_eq!(log.iter().count(), 40, "two turns inside a 2-turn window");

        log.push(event(2));
        assert!(
            log.iter().all(|entry| entry.tick >= 1),
            "tick 0 fell out of the window whole: {:?}",
            log.iter().map(|entry| entry.tick).collect::<Vec<_>>()
        );
        assert_eq!(
            log.iter().filter(|entry| entry.tick == 1).count(),
            20,
            "…and the turns still inside it are untouched"
        );
    }

    /// **`retention_turns` of N keeps N turns, not N+1.** The key is named for a count of turns and
    /// the client prunes to exactly that many, so an off-by-one here ships a turn the dock discards
    /// on ingest — and makes the expanded log's "showing N of M retained turns" foot describe a
    /// frame that carried M+1.
    #[test]
    fn the_window_keeps_exactly_retention_turns_distinct_turns() {
        for retention_turns in 1..=5u64 {
            let mut log = CommandEventLog::with_retention_turns(retention_turns);
            for tick in 0..20u64 {
                log.push(event(tick));
            }
            let ticks: Vec<u64> = log.iter().map(|entry| entry.tick).collect();
            let expected: Vec<u64> = (20 - retention_turns..20).collect();
            assert_eq!(
                ticks, expected,
                "a {retention_turns}-turn window anchored at tick 19"
            );
        }
    }

    /// Eviction never rewinds the sequence: a client's cursor is a statement about what it has
    /// SEEN, so a reissued number would silently suppress a real event.
    #[test]
    fn the_sequence_is_monotonic_across_eviction() {
        // Two turns, so more than one row survives and the contiguity assertion below has
        // something to measure.
        let mut log = CommandEventLog::with_retention_turns(2);
        for tick in 0..10u64 {
            log.push(event(tick));
        }
        let held = seqs(&log);
        assert!(
            held.windows(2).all(|pair| pair[1] == pair[0] + 1),
            "held sequence is contiguous and rising: {held:?}"
        );
        assert_eq!(
            log.next_seq(),
            11,
            "ten pushes issued ten numbers, one-based"
        );
        assert_eq!(
            *held.last().expect("a retained entry"),
            10,
            "the newest entry carries the newest number, not a recycled one"
        );
    }

    /// The backstop bounds one pathological turn. Everything here shares a tick, so the window
    /// evicts nothing and only `MAX_RETAINED_EVENTS` can.
    #[test]
    fn the_backstop_holds_when_one_turn_floods_the_window() {
        let mut log = CommandEventLog::default();
        for _ in 0..(MAX_RETAINED_EVENTS + 50) {
            log.push(event(7));
        }
        assert_eq!(log.iter().count(), MAX_RETAINED_EVENTS);
        assert_eq!(
            log.iter().next().expect("a retained entry").seq,
            51,
            "the backstop drains from the FRONT — the oldest 50 went, not the newest"
        );
    }

    /// A fresh cursor is `0` and the first event is `1`, so the very first event is sendable. A
    /// zero-based sequence would have made it permanently invisible to every new client.
    #[test]
    fn the_first_event_is_above_a_fresh_cursor() {
        let mut log = CommandEventLog::default();
        log.push(event(0));
        assert_eq!(log.appended_since(0).count(), 1);
    }

    /// `appended_since` answers about the client's cursor, not about the log's own indices, so an
    /// eviction between two frames must not resurrect rows the client already holds.
    #[test]
    fn appended_since_is_correct_across_an_eviction() {
        let mut log = CommandEventLog::with_retention_turns(2);
        for tick in 0..3u64 {
            log.push(event(tick));
        }
        let cursor = log
            .iter()
            .map(|entry| entry.seq)
            .max()
            .expect("three entries");
        assert!(
            log.appended_since(cursor).next().is_none(),
            "a caught-up cursor is owed nothing"
        );

        // Two more turns: the window drops ticks 1 and 2 while two new rows arrive.
        log.push(event(3));
        log.push(event(4));
        let owed: Vec<u64> = log.appended_since(cursor).map(|entry| entry.tick).collect();
        assert_eq!(
            owed,
            vec![3, 4],
            "only the genuinely new rows, and the evicted ones are simply gone"
        );
        assert_eq!(
            log.iter().count(),
            2,
            "the window kept ticks 3..=4 and dropped everything before them"
        );
    }

    /// The window is a config lever, so re-windowing prunes immediately rather than waiting for the
    /// next push — otherwise the published retention and the published rows would disagree.
    #[test]
    fn narrowing_the_window_prunes_immediately() {
        let mut log = CommandEventLog::with_retention_turns(20);
        for tick in 0..=20u64 {
            log.push(event(tick));
        }
        assert_eq!(
            log.iter().count(),
            20,
            "ticks 1..=20 — twenty turns, not 21"
        );

        log.set_retention_turns(2);
        assert_eq!(log.retention_turns(), 2);
        assert_eq!(
            log.iter().map(|entry| entry.tick).collect::<Vec<_>>(),
            vec![19, 20]
        );
    }

    /// **A zero-turn window is rejected at parse time.** Server-side `0` is coherent (the log would
    /// keep the current turn alone), but it is unrepresentable on the wire: it is the FlatBuffers
    /// default for `CampaignSection.commandEventsRetentionTurns` and both client decoders read a
    /// `0` as "the sim did not state a window", falling back to their own default. That divergence
    /// is silent, so the config never gets to express it.
    #[test]
    fn a_zero_retention_window_is_refused_by_the_config() {
        let json = BUILTIN_SIMULATION_CONFIG.replace(
            "\"command_events_retention_turns\": 20",
            "\"command_events_retention_turns\": 0",
        );
        assert!(
            json != BUILTIN_SIMULATION_CONFIG,
            "the builtin config still carries the key this test rewrites"
        );

        let err = SimulationConfig::from_json_str(&json)
            .expect_err("a zero-turn window must not parse into a config");
        assert!(
            matches!(err, SimulationConfigError::ZeroCommandEventsRetentionTurns),
            "rejected for the right reason: {err}"
        );
        assert!(
            !err.is_not_found(),
            "an incoherent value is a file that is there and wrong, so boot must panic rather \
             than fall back to the builtin"
        );
    }

    /// How many full passes over the name pool the uniqueness guard drives.
    const NAME_CYCLES_UNDER_TEST: usize = 3;
    /// ...plus a few more, so the guard also covers a partial cycle.
    const NAME_MINTS_INTO_NEXT_CYCLE: usize = 5;
    /// Enough names to compare two orderings without minting the whole pool.
    const NAMES_PER_RUN: usize = 12;
    /// An arbitrary fixed map seed; the orderings below are properties of it, not of a real world.
    const TEST_MAP_SEED: u64 = 0x1234_5678_9ABC_DEF0;
    /// A second seed, which must produce a different ordering.
    const OTHER_TEST_MAP_SEED: u64 = 0x0FED_CBA9_8765_4321;

    /// **The uniqueness guarantee, past the end of the pool.** `3 × len + 5` mints exercise three
    /// full cycles of the permutation plus a partial fourth, so the roman-suffix arm is on the hook
    /// too: a suffix that failed to distinguish a cycle would collide here and nowhere else.
    #[test]
    fn a_factions_names_are_all_distinct_even_past_the_end_of_the_pool() {
        let catalog = crate::band_names::BandNameCatalog::builtin();
        let mut allocator = BandNameAllocator::default();
        let faction = FactionId(0);
        let mints = catalog.len() * NAME_CYCLES_UNDER_TEST + NAME_MINTS_INTO_NEXT_CYCLE;

        let mut seen: HashSet<String> = HashSet::with_capacity(mints);
        for _ in 0..mints {
            let name = allocator.mint(faction, TEST_MAP_SEED, catalog.as_ref());
            assert!(
                !name.0.is_empty(),
                "a minted name is never blank; blank is what an ABSENT component publishes"
            );
            assert!(
                seen.insert(name.0.clone()),
                "two of one faction's bands were handed {:?}",
                name.0
            );
        }
        assert_eq!(
            allocator.peek(faction),
            mints as u32,
            "the counter advances once per mint"
        );
    }

    /// A save, a reload and a replay must spell the same names, which is only true if the sequence
    /// is a pure function of `(map_seed, faction, slot)`.
    #[test]
    fn the_same_seed_and_faction_replay_the_same_sequence() {
        let catalog = crate::band_names::BandNameCatalog::builtin();
        let faction = FactionId(3);
        let mint_run = |seed: u64| {
            let mut allocator = BandNameAllocator::default();
            (0..NAMES_PER_RUN)
                .map(|_| allocator.mint(faction, seed, catalog.as_ref()).0)
                .collect::<Vec<_>>()
        };

        assert_eq!(
            mint_run(TEST_MAP_SEED),
            mint_run(TEST_MAP_SEED),
            "two fresh allocators on one seed must agree"
        );
        assert_ne!(
            mint_run(TEST_MAP_SEED),
            mint_run(OTHER_TEST_MAP_SEED),
            "a different world must not reuse the first world's naming order"
        );
    }

    /// **What the permutation actually guarantees is uniqueness WITHIN a faction**, so that is what
    /// is asserted: each faction's own run is internally distinct, and the two runs are not the same
    /// ordering of the pool. Two factions *may* legitimately hold the same name — they are different
    /// peoples — so nothing here claims otherwise.
    #[test]
    fn each_factions_sequence_is_its_own() {
        let catalog = crate::band_names::BandNameCatalog::builtin();
        let mint_run = |faction: FactionId| {
            let mut allocator = BandNameAllocator::default();
            (0..NAMES_PER_RUN)
                .map(|_| allocator.mint(faction, TEST_MAP_SEED, catalog.as_ref()).0)
                .collect::<Vec<_>>()
        };
        let first = mint_run(FactionId(0));
        let second = mint_run(FactionId(1));

        for run in [&first, &second] {
            let unique: HashSet<&String> = run.iter().collect();
            assert_eq!(
                unique.len(),
                run.len(),
                "a faction's own run must be distinct"
            );
        }
        assert_ne!(
            first, second,
            "a faction's permutation must depend on its id, or every faction founds the same band \
             first"
        );
    }

    /// One allocator, two factions: the counters advance independently, so one faction's founding
    /// never moves another faction's next slot.
    #[test]
    fn counters_are_per_faction() {
        let catalog = crate::band_names::BandNameCatalog::builtin();
        let mut allocator = BandNameAllocator::default();
        allocator.mint(FactionId(0), TEST_MAP_SEED, catalog.as_ref());
        allocator.mint(FactionId(0), TEST_MAP_SEED, catalog.as_ref());
        allocator.mint(FactionId(1), TEST_MAP_SEED, catalog.as_ref());

        assert_eq!(allocator.peek(FactionId(0)), 2);
        assert_eq!(allocator.peek(FactionId(1)), 1);
        assert_eq!(
            allocator.peek(FactionId(7)),
            0,
            "a faction that has founded nothing sits at its first slot"
        );
    }
}

#[cfg(test)]
mod hospitality_admission_tests {
    use super::*;
    use crate::treaties::{Treaties, TreatyTerms};

    const HOST: FactionId = FactionId(0);
    const GUEST: FactionId = FactionId(1);
    const THIRD: FactionId = FactionId(2);

    fn world_of_three() -> (FactionHospitality, Treaties) {
        (
            FactionHospitality::new(&[HOST, GUEST, THIRD]),
            Treaties::default(),
        )
    }

    fn treaty(treaties: &mut Treaties, road_rights: bool, hospitality: bool) {
        treaties.set(
            HOST,
            GUEST,
            TreatyTerms {
                road_rights,
                hospitality,
                ..Default::default()
            },
            1,
        );
    }

    /// **`admits(host, from)` is ONE function and its precedence is a table**: own people, then an
    /// hospitality treaty term, then the host's override for that people, then its default.
    #[test]
    fn admission_resolves_own_people_then_treaty_then_override_then_default() {
        let (mut policies, mut treaties) = world_of_three();
        assert!(
            policies.admits(&treaties, HOST, GUEST),
            "the seeded default is open"
        );

        policies.set_open(HOST, false);
        assert!(
            !policies.admits(&treaties, HOST, GUEST),
            "a closed default shuts everyone out"
        );
        assert!(
            policies.admits(&treaties, HOST, HOST),
            "a people's own bands never ask: own people are always admitted"
        );

        policies.set_override(HOST, GUEST, true);
        assert!(
            policies.admits(&treaties, HOST, GUEST),
            "an open override beats a closed default"
        );
        assert!(
            !policies.admits(&treaties, HOST, THIRD),
            "and applies to that people alone"
        );

        policies.set_open(HOST, true);
        policies.set_override(HOST, GUEST, false);
        assert!(
            !policies.admits(&treaties, HOST, GUEST),
            "a closed override beats an open default"
        );
        assert!(policies.admits(&treaties, HOST, THIRD));

        treaty(&mut treaties, true, false);
        assert!(
            !policies.admits(&treaties, HOST, GUEST),
            "road rights alone do not open hospitality"
        );

        treaty(&mut treaties, false, true);
        assert!(
            policies.admits(&treaties, HOST, GUEST),
            "a hospitality term beats a closed override"
        );
        policies.set_open(HOST, false);
        assert!(
            policies.admits(&treaties, HOST, GUEST),
            "and a closed default"
        );
        assert!(
            !policies.admits(&treaties, HOST, THIRD),
            "the term opens hospitality to its partner only"
        );

        // The term is mutual: the guest's own closed hospitality admits the host too.
        policies.set_open(GUEST, false);
        policies.set_override(GUEST, HOST, false);
        assert!(policies.admits(&treaties, GUEST, HOST));

        // A people never overrides itself.
        policies.set_override(HOST, HOST, false);
        assert_eq!(policies.override_for(HOST, HOST), None);
        assert!(policies.admits(&treaties, HOST, HOST));
        assert_eq!(policies.overrides_of(HOST), vec![(GUEST, false)]);
    }
}
