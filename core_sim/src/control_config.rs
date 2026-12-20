//! Data-driven tuning for **control**, how firmly a people holds each hex (`control.rs`).
//!
//! Loaded from `data/control_config.json`. Every weight and radius of the formula is a lever here,
//! so a playtest tunes control from the Workbench with no code change. The per-lever rationale and
//! the formula live in `.claude/rules/core_sim/borders.md`.
//!
//! **The JSON is the sole source of control tuning**: every field is required, unknown keys are
//! rejected, and `ControlConfig::default()` parses [`BUILTIN_CONTROL_CONFIG`].

use std::{
    fs, io,
    path::{Path, PathBuf},
    sync::Arc,
};

use bevy::prelude::Resource;
use serde::Deserialize;
use thiserror::Error;

use crate::config_load::{load_config_from_env, ConfigLoadError};

pub const BUILTIN_CONTROL_CONFIG: &str = include_str!("data/control_config.json");

/// The builtin JSON text, for a test that edits one lever of the shipped numbers.
pub fn control_config_builtin_json() -> &'static str {
    BUILTIN_CONTROL_CONFIG
}

/// How much each of the five terms counts toward a hex's control. Each term is in `[0, 1]`.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ControlWeights {
    /// A resident band's own radiance.
    pub presence: f32,
    /// The band's ancestors' reach region.
    pub reach: f32,
    /// Hexes the people works or has built on.
    #[serde(rename = "use")]
    pub use_: f32,
    /// A unit stationed on or beside the hex.
    pub force: f32,
    /// One hex beyond where the people stands.
    pub watch: f32,
}

/// How far a band's presence radiates.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ControlPresence {
    /// Radius in hexes of a band of no people.
    pub base_radius: f32,
    /// Hexes of radius added per person in the band.
    pub radius_per_person: f32,
    /// The widest a band's presence radiates, whatever its size and Influence.
    pub max_radius: f32,
}

/// Heritage strengthens presence near home.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ControlHeritage {
    /// Presence is multiplied by `1 + near_home_gain × heritage / 100`.
    pub near_home_gain: f32,
}

/// Influence extends how far control reaches.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ControlInfluence {
    /// Hexes of radius a full-score (100) Influence adds.
    pub radius_bonus: f32,
}

/// What a stationed unit holds.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ControlForce {
    /// The share of the unit's full hold its camp's six neighbours take, in `[0, 1]`.
    pub neighbor_share: f32,
}

/// Root control configuration.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ControlConfig {
    pub weights: ControlWeights,
    pub presence: ControlPresence,
    pub heritage: ControlHeritage,
    pub influence: ControlInfluence,
    pub force: ControlForce,
}

/// The **only** `Default`: it parses the builtin JSON, so `default()` and the shipped tuning are the
/// same numbers by construction.
impl Default for ControlConfig {
    fn default() -> Self {
        Self::from_json_str(BUILTIN_CONTROL_CONFIG)
            .expect("builtin control config should parse and validate")
    }
}

impl ControlConfig {
    pub fn builtin() -> Arc<Self> {
        Arc::new(Self::default())
    }

    /// Parse **and validate** - every load path (builtin, file, override, staged patch) runs the
    /// range checks here.
    pub fn from_json_str(json: &str) -> Result<Self, ControlConfigError> {
        let config: Self = serde_json::from_str(json)?;
        config.validate().map_err(ControlConfigError::Invalid)?;
        Ok(config)
    }

    pub fn from_file(path: &Path) -> Result<Self, ControlConfigError> {
        let contents = fs::read_to_string(path).map_err(|source| ControlConfigError::Read {
            path: path.to_path_buf(),
            source,
        })?;
        Self::from_json_str(&contents)
    }

    /// Every lever finite; weights, radii, gains non-negative; `max_radius >= base_radius`;
    /// `neighbor_share` in `[0, 1]`.
    fn validate(&self) -> Result<(), String> {
        for (name, value) in [
            ("weights.presence", self.weights.presence),
            ("weights.reach", self.weights.reach),
            ("weights.use", self.weights.use_),
            ("weights.force", self.weights.force),
            ("weights.watch", self.weights.watch),
            ("presence.base_radius", self.presence.base_radius),
            (
                "presence.radius_per_person",
                self.presence.radius_per_person,
            ),
            ("presence.max_radius", self.presence.max_radius),
            ("heritage.near_home_gain", self.heritage.near_home_gain),
            ("influence.radius_bonus", self.influence.radius_bonus),
        ] {
            if !(value.is_finite() && value >= 0.0) {
                return Err(format!("{name} must be finite and >= 0, got {value}"));
            }
        }
        if self.presence.max_radius < self.presence.base_radius {
            return Err(format!(
                "presence.max_radius ({}) must be >= presence.base_radius ({})",
                self.presence.max_radius, self.presence.base_radius
            ));
        }
        let share = self.force.neighbor_share;
        if !(share.is_finite() && (0.0..=1.0).contains(&share)) {
            return Err(format!(
                "force.neighbor_share must be finite and in [0, 1], got {share}"
            ));
        }
        Ok(())
    }
}

#[derive(Debug, Error)]
pub enum ControlConfigError {
    #[error("failed to read control config from {path:?}: {source}")]
    Read {
        path: PathBuf,
        #[source]
        source: io::Error,
    },
    #[error("failed to parse control config: {0}")]
    Parse(#[from] serde_json::Error),
    #[error("invalid control config: {0}")]
    Invalid(String),
}

impl ConfigLoadError for ControlConfigError {
    /// Only a genuinely absent file is a benign absence; every other variant is a file that is
    /// there and wrong, which the boot loader refuses to paper over with the builtin.
    fn is_not_found(&self) -> bool {
        match self {
            Self::Read { source, .. } => source.kind() == io::ErrorKind::NotFound,
            Self::Parse(_) | Self::Invalid(_) => false,
        }
    }
}

/// Handle for accessing the control configuration.
#[derive(Resource, Debug, Clone)]
pub struct ControlConfigHandle(pub Arc<ControlConfig>);

impl ControlConfigHandle {
    pub fn new(config: Arc<ControlConfig>) -> Self {
        Self(config)
    }

    pub fn get(&self) -> Arc<ControlConfig> {
        Arc::clone(&self.0)
    }

    pub fn replace(&mut self, config: Arc<ControlConfig>) {
        self.0 = config;
    }
}

impl Default for ControlConfigHandle {
    fn default() -> Self {
        Self(ControlConfig::builtin())
    }
}

/// Metadata about the control configuration source.
#[derive(Resource, Debug, Clone, Default)]
pub struct ControlConfigMetadata {
    path: Option<PathBuf>,
}

impl ControlConfigMetadata {
    pub fn new(path: Option<PathBuf>) -> Self {
        Self { path }
    }

    pub fn path(&self) -> Option<&PathBuf> {
        self.path.as_ref()
    }
}

/// Load control config from environment (`CONTROL_CONFIG_PATH`) or the default data path. Only an
/// absent *default* path falls back to the builtin - see [`crate::config_load::resolve_config`].
pub fn load_control_config_from_env() -> (Arc<ControlConfig>, ControlConfigMetadata) {
    let (config, source) = load_config_from_env(
        "CONTROL_CONFIG_PATH",
        "control_config",
        "src/data/control_config.json",
        ControlConfig::builtin,
        ControlConfig::from_file,
    );
    (config, ControlConfigMetadata::new(source))
}
