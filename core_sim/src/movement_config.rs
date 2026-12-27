//! Data-driven tuning for travel time: how fast a party walks, what unseen ground is believed to
//! cost, what a river crossing adds, and which hexes each travel mode may not enter
//! (`docs/plan_terrain_movement.md`).
//!
//! Loaded from `data/movement_config.json`. **The JSON is the sole source of these numbers**: every
//! field is required, unknown keys are rejected, and `MovementConfig::default()` parses
//! [`BUILTIN_MOVEMENT_CONFIG`]. The file states hexes of open ground; the parsed config holds
//! whole thousandths of one ([`TRAVEL_UNITS_PER_HEX`]), converted once here so that no float
//! reaches the search. Key meanings: `.claude/rules/core_sim/travel.md`.

use std::{
    fs, io,
    path::{Path, PathBuf},
    sync::Arc,
};

use bevy::prelude::Resource;
use serde::Deserialize;
use sim_runtime::{TerrainTags, TerrainType};
use thiserror::Error;

use crate::config_load::{load_config_from_env, ConfigLoadError};
use crate::terrain::MovementProfile;

pub const BUILTIN_MOVEMENT_CONFIG: &str = include_str!("data/movement_config.json");

/// Travel time is whole thousandths of the time an open-ground hex of cost 1.0 takes.
pub const TRAVEL_UNITS_PER_HEX: u32 = 1000;

/// The largest value any lever may state, in open-ground hexes. It keeps a whole path's time well
/// inside `u32`.
const MAX_LEVER_HEXES: f32 = 1000.0;

/// The terrain tags a mode's `closed_tags` may name.
const TAG_NAMES: [(&str, TerrainTags); 12] = [
    ("WATER", TerrainTags::WATER),
    ("FRESHWATER", TerrainTags::FRESHWATER),
    ("COASTAL", TerrainTags::COASTAL),
    ("WETLAND", TerrainTags::WETLAND),
    ("FERTILE", TerrainTags::FERTILE),
    ("ARID", TerrainTags::ARID),
    ("POLAR", TerrainTags::POLAR),
    ("HIGHLAND", TerrainTags::HIGHLAND),
    ("VOLCANIC", TerrainTags::VOLCANIC),
    ("HAZARDOUS", TerrainTags::HAZARDOUS),
    ("SUBSURFACE", TerrainTags::SUBSURFACE),
    ("HYDROTHERMAL", TerrainTags::HYDROTHERMAL),
];

/// Which column of the terrain's [`MovementProfile`] a mode pays.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CostColumn {
    Foot,
    Pack,
    Mechanized,
    Naval,
}

impl CostColumn {
    pub fn read(self, profile: &MovementProfile) -> f32 {
        match self {
            Self::Foot => profile.foot,
            Self::Pack => profile.pack,
            Self::Mechanized => profile.mechanized,
            Self::Naval => profile.naval,
        }
    }
}

/// One travel mode: what it pays and what is closed to it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TravelMode {
    pub cost_column: CostColumn,
    /// A hex carrying any of these tags is closed.
    pub closed_tags: TerrainTags,
    /// A hex of any of these terrains is closed.
    pub closed_terrain: Vec<TerrainType>,
}

impl TravelMode {
    pub fn closes(&self, terrain: TerrainType, tags: TerrainTags) -> bool {
        tags.bits() & self.closed_tags.bits() != 0 || self.closed_terrain.contains(&terrain)
    }
}

/// Travel time a party gains each turn, by what it is doing.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PaceConfig {
    pub on_foot: u32,
    pub scouts: u32,
}

/// Time a river side adds to entering a hex across it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RiverCrossingConfig {
    pub minor: u32,
    pub major: u32,
}

/// The modes that exist. A new mode is a new field and a new `TravelClass` reading of it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TravelModes {
    pub foot: TravelMode,
}

/// Root movement configuration, every time in [`TRAVEL_UNITS_PER_HEX`] units.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MovementConfig {
    pub pace: PaceConfig,
    /// What a hex a people has not seen is believed to cost to enter.
    pub unseen_cost: u32,
    pub river_crossing: RiverCrossingConfig,
    pub modes: TravelModes,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RawConfig {
    pace: RawPace,
    unseen_cost: f32,
    river_crossing: RawRiverCrossing,
    modes: RawModes,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RawPace {
    on_foot: f32,
    scouts: f32,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RawRiverCrossing {
    minor: f32,
    major: f32,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RawModes {
    foot: RawMode,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RawMode {
    cost_column: CostColumn,
    closed_tags: Vec<String>,
    closed_terrain: Vec<TerrainType>,
}

/// A lever in hexes, as whole units. `positive` refuses a value that rounds to nothing.
fn units(field: &str, value: f32, positive: bool) -> Result<u32, String> {
    if !(value.is_finite() && (0.0..=MAX_LEVER_HEXES).contains(&value)) {
        return Err(format!(
            "{field} must be finite and within 0..={MAX_LEVER_HEXES}, got {value}"
        ));
    }
    let units = (f64::from(value) * f64::from(TRAVEL_UNITS_PER_HEX)).round() as u32;
    if positive && units == 0 {
        return Err(format!(
            "{field} must be at least one thousandth of a hex, got {value}"
        ));
    }
    Ok(units)
}

fn mode(field: &str, raw: RawMode) -> Result<TravelMode, String> {
    let mut closed_tags = TerrainTags::empty();
    for name in &raw.closed_tags {
        let (_, tag) = TAG_NAMES
            .iter()
            .find(|(known, _)| known == name)
            .ok_or_else(|| format!("{field}.closed_tags: unknown terrain tag {name:?}"))?;
        closed_tags |= *tag;
    }
    Ok(TravelMode {
        cost_column: raw.cost_column,
        closed_tags,
        closed_terrain: raw.closed_terrain,
    })
}

impl TryFrom<RawConfig> for MovementConfig {
    type Error = String;

    fn try_from(raw: RawConfig) -> Result<Self, Self::Error> {
        Ok(Self {
            pace: PaceConfig {
                on_foot: units("pace.on_foot", raw.pace.on_foot, true)?,
                scouts: units("pace.scouts", raw.pace.scouts, true)?,
            },
            unseen_cost: units("unseen_cost", raw.unseen_cost, true)?,
            river_crossing: RiverCrossingConfig {
                minor: units("river_crossing.minor", raw.river_crossing.minor, false)?,
                major: units("river_crossing.major", raw.river_crossing.major, false)?,
            },
            modes: TravelModes {
                foot: mode("modes.foot", raw.modes.foot)?,
            },
        })
    }
}

/// The **only** `Default`: it parses the builtin JSON.
impl Default for MovementConfig {
    fn default() -> Self {
        Self::from_json_str(BUILTIN_MOVEMENT_CONFIG)
            .expect("builtin movement config should parse and validate")
    }
}

impl MovementConfig {
    pub fn builtin() -> Arc<Self> {
        Arc::new(Self::default())
    }

    /// Parse **and validate** - every load path runs the checks here.
    pub fn from_json_str(json: &str) -> Result<Self, MovementConfigError> {
        let raw: RawConfig = serde_json::from_str(json)?;
        Self::try_from(raw).map_err(MovementConfigError::Invalid)
    }

    pub fn from_file(path: &Path) -> Result<Self, MovementConfigError> {
        let contents = fs::read_to_string(path).map_err(|source| MovementConfigError::Read {
            path: path.to_path_buf(),
            source,
        })?;
        Self::from_json_str(&contents)
    }
}

#[derive(Debug, Error)]
pub enum MovementConfigError {
    #[error("failed to read movement config from {path:?}: {source}")]
    Read {
        path: PathBuf,
        #[source]
        source: io::Error,
    },
    #[error("failed to parse movement config: {0}")]
    Parse(#[from] serde_json::Error),
    #[error("invalid movement config: {0}")]
    Invalid(String),
}

impl ConfigLoadError for MovementConfigError {
    fn is_not_found(&self) -> bool {
        match self {
            Self::Read { source, .. } => source.kind() == io::ErrorKind::NotFound,
            Self::Parse(_) | Self::Invalid(_) => false,
        }
    }
}

/// Handle for accessing the movement configuration.
#[derive(Resource, Debug, Clone)]
pub struct MovementConfigHandle(pub Arc<MovementConfig>);

impl MovementConfigHandle {
    pub fn new(config: Arc<MovementConfig>) -> Self {
        Self(config)
    }

    pub fn get(&self) -> Arc<MovementConfig> {
        Arc::clone(&self.0)
    }

    pub fn replace(&mut self, config: Arc<MovementConfig>) {
        self.0 = config;
    }
}

impl Default for MovementConfigHandle {
    fn default() -> Self {
        Self(MovementConfig::builtin())
    }
}

/// Metadata about the movement configuration source.
#[derive(Resource, Debug, Clone, Default)]
pub struct MovementConfigMetadata {
    path: Option<PathBuf>,
}

impl MovementConfigMetadata {
    pub fn new(path: Option<PathBuf>) -> Self {
        Self { path }
    }

    pub fn path(&self) -> Option<&PathBuf> {
        self.path.as_ref()
    }
}

/// Load movement config from environment (`MOVEMENT_CONFIG_PATH`) or the default data path. Only
/// an absent *default* path falls back to the builtin - see [`crate::config_load::resolve_config`].
pub fn load_movement_config_from_env() -> (Arc<MovementConfig>, MovementConfigMetadata) {
    let (config, source) = load_config_from_env(
        "MOVEMENT_CONFIG_PATH",
        "movement_config",
        "src/data/movement_config.json",
        MovementConfig::builtin,
        MovementConfig::from_file,
    );
    (config, MovementConfigMetadata::new(source))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn with_patch(
        pointer: &str,
        value: serde_json::Value,
    ) -> Result<MovementConfig, MovementConfigError> {
        let mut json: serde_json::Value = serde_json::from_str(BUILTIN_MOVEMENT_CONFIG).unwrap();
        *json.pointer_mut(pointer).expect("pointer") = value;
        MovementConfig::from_json_str(&json.to_string())
    }

    #[test]
    fn the_shipped_paces_and_empty_closures_are_pinned() {
        let config = MovementConfig::builtin();
        assert_eq!(config.pace.on_foot, 1500);
        assert_eq!(config.pace.scouts, 2000);
        assert_eq!(config.unseen_cost, 1300);
        assert_eq!(config.river_crossing.minor, 250);
        assert_eq!(config.river_crossing.major, 1000);
        assert_eq!(config.modes.foot.cost_column, CostColumn::Foot);
        assert_eq!(config.modes.foot.closed_tags, TerrainTags::empty());
        assert!(config.modes.foot.closed_terrain.is_empty());
    }

    #[test]
    fn closures_parse_by_name() {
        let config = with_patch("/modes/foot/closed_tags", serde_json::json!(["WATER"])).unwrap();
        assert!(config
            .modes
            .foot
            .closes(TerrainType::InlandSea, TerrainTags::WATER));
        let config = with_patch(
            "/modes/foot/closed_terrain",
            serde_json::json!(["AlpineMountain", "ActiveVolcanoSlope"]),
        )
        .unwrap();
        assert!(config
            .modes
            .foot
            .closes(TerrainType::AlpineMountain, TerrainTags::HIGHLAND));
    }

    #[test]
    fn unusable_levers_are_refused() {
        use serde_json::json;
        assert!(with_patch("/pace/on_foot", json!(0.0)).is_err());
        assert!(with_patch("/pace/scouts", json!(-1.0)).is_err());
        assert!(with_patch("/pace/on_foot", json!(0.0001)).is_err());
        assert!(with_patch("/unseen_cost", json!(0.0)).is_err());
        assert!(with_patch("/river_crossing/minor", json!(-0.1)).is_err());
        assert!(with_patch("/modes/foot/closed_tags", json!(["SWAMPY"])).is_err());
        assert!(with_patch("/modes/foot/closed_terrain", json!(["Lava"])).is_err());
        assert!(with_patch("/pace", json!({"on_foot": 1.5})).is_err());
        assert!(with_patch("/pace", json!({"on_foot": 1.5, "scouts": 2.0, "x": 1})).is_err());
    }
}
