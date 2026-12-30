//! Data-driven tuning for the logistics pass (`docs/plan_logistics.md`, slice L1).
//!
//! Loaded from `data/logistics_config.json` (env override `LOGISTICS_CONFIG_PATH`). Reach is **not**
//! here: who is in reach of whom is today's link rule ([`crate::supply::bands_link`]) and its
//! `supply_network_config.json` levers. This file holds what a band *decides*: how far ahead it
//! looks, how much slack it keeps, and the defaults a goal falls back to.

use std::{
    collections::BTreeMap,
    fs, io,
    path::{Path, PathBuf},
    sync::Arc,
};

use crate::config_load::{load_config_from_env, ConfigLoadError};
use bevy::prelude::Resource;
use serde::{Deserialize, Serialize};
use thiserror::Error;

pub const BUILTIN_LOGISTICS_CONFIG: &str = include_str!("data/logistics_config.json");

/// **The safety buffer per good group, in turns of use** — what a band keeps beyond what it will
/// use inside the look-ahead before it counts itself short.
#[derive(Debug, Clone, Deserialize)]
#[serde(default)]
pub struct SafetyTurns {
    pub food: f32,
    pub fodder: f32,
    pub material: f32,
}

impl Default for SafetyTurns {
    fn default() -> Self {
        Self {
            food: 2.0,
            fodder: 2.0,
            material: 1.0,
        }
    }
}

/// **WHY A BAND ASKS FOR A GOOD** - what the goods are for. The tiers in [`PurposeTiers`] order
/// asks of equal survival standing; a smaller tier is served first.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum Purpose {
    /// Gear a band's own work crews use, and every food, fodder and material ask that is not a build's.
    WorkGear,
    /// The warriors' weapons.
    ArmyGear,
    /// Goods or gear only a declared build wants.
    Build,
    /// Kit that is only wearing out: nobody is without it yet.
    ComingUp,
    /// **The weapons the band's militia draw** (#1077): one per militiaman.
    MilitiaGear,
}

/// **The tier of each [`Purpose`], smaller first**, read by the craft suggestions' ranking and the
/// ask order alike.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(default)]
pub struct PurposeTiers {
    /// Tier of gear for the band's work crews.
    pub work_gear: u8,
    /// Tier of the warriors' weapons.
    pub army_gear: u8,
    /// Tier of a declared build's goods and gear.
    pub build: u8,
    /// Tier of the weapons the militia draw.
    pub militia_gear: u8,
    /// Tier of kit that is only coming up short.
    pub coming_up: u8,
}

impl Default for PurposeTiers {
    fn default() -> Self {
        Self {
            work_gear: 0,
            army_gear: 0,
            build: 1,
            militia_gear: 2,
            coming_up: 3,
        }
    }
}

impl PurposeTiers {
    /// The tier a purpose ranks at.
    pub fn of(&self, purpose: Purpose) -> u8 {
        match purpose {
            Purpose::WorkGear => self.work_gear,
            Purpose::ArmyGear => self.army_gear,
            Purpose::Build => self.build,
            Purpose::MilitiaGear => self.militia_gear,
            Purpose::ComingUp => self.coming_up,
        }
    }
}

/// **WHEN A STOCK READS AS RUNNING OUT**, in turns until it is empty. Published for the client to
/// mark rows with; no sim rule reads it.
#[derive(Debug, Clone, Copy, PartialEq, Deserialize)]
pub struct StockWarning {
    /// This many turns or fewer is danger.
    pub danger_turns: f32,
    /// This many turns or fewer is a warning.
    pub warn_turns: f32,
    /// The span a countdown ring is drawn over.
    pub ring_turns: f32,
}

impl StockWarning {
    /// What a config naming no `stock_warning` reads: a value [`LogisticsConfig::validate`] refuses,
    /// so the levers are required.
    fn unset() -> Self {
        Self {
            danger_turns: 0.0,
            warn_turns: 0.0,
            ring_turns: 0.0,
        }
    }
}

impl Default for StockWarning {
    fn default() -> Self {
        Self {
            danger_turns: 2.0,
            warn_turns: 6.0,
            ring_turns: 12.0,
        }
    }
}

/// **HOW LONG GOODS LAST LYING IN THE OPEN** (#1077, `docs/plan_logistics.md` §5.1): the speed at
/// which spare gear and materials a band leaves lying about wear out, per turn. A good under a
/// storehouse's roof does not wear.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct WeatheringConfig {
    /// **Turns a SPARE unit of gear lasts in the open.** A spare unit loses `durability / this` of
    /// condition each turn, so ten spare spears lose about one every six turns at the opening 60.
    /// Finite and `>= 0`; `0` is gear that never weathers.
    pub gear_open_life_turns: f32,
    /// **Turns an IDLE bench tool lasts in the open** (a loom, a tanning frame, a bone awl, a billet,
    /// a carpenter's bench: any item a craft's bench is bounded by). Longer than gear: a tool is
    /// kept, never stored, so what lies idle wears at this pace. Finite and `>= 0`; `0` never wears.
    pub bench_tool_open_life_turns: f32,
    /// **Turns a material lasts in the open**, per material id. A stock of `n` loses `n / life` a
    /// turn, off its batches in proportion. **Every material in the roster is named, and nothing
    /// else** (`validate_weathering`); finite and `>= 0`, `0` meaning it never wears out (stone).
    pub material_open_life_turns: BTreeMap<String, f32>,
}

impl WeatheringConfig {
    /// The open life of `material`, in turns. `None` for a material the config does not name
    /// (boot validation makes that unreachable for any roster material); `Some(0)` is never.
    pub fn material_life(&self, material: &str) -> Option<f32> {
        self.material_open_life_turns.get(material).copied()
    }

    /// **The weathering table reconciles with the materials roster**: every roster id is named, no
    /// unknown id is, every life finite and `>= 0`, and the gear life finite and `>= 0`. Run at boot
    /// where both configs are in scope.
    pub fn validate_against(
        &self,
        materials: &crate::materials_config::MaterialsConfig,
    ) -> Result<(), String> {
        if !self.gear_open_life_turns.is_finite() || self.gear_open_life_turns < 0.0 {
            return Err(format!(
                "weathering.gear_open_life_turns ({}) must be finite and >= 0",
                self.gear_open_life_turns
            ));
        }
        if !self.bench_tool_open_life_turns.is_finite() || self.bench_tool_open_life_turns < 0.0 {
            return Err(format!(
                "weathering.bench_tool_open_life_turns ({}) must be finite and >= 0",
                self.bench_tool_open_life_turns
            ));
        }
        for (id, life) in &self.material_open_life_turns {
            if !materials.materials.contains_key(id) {
                return Err(format!(
                    "weathering.material_open_life_turns names '{id}', which is not in the \
                     materials roster"
                ));
            }
            if !life.is_finite() || *life < 0.0 {
                return Err(format!(
                    "weathering.material_open_life_turns['{id}'] ({life}) must be finite and >= 0"
                ));
            }
        }
        for id in materials.materials.keys() {
            if !self.material_open_life_turns.contains_key(id) {
                return Err(format!(
                    "weathering.material_open_life_turns does not name roster material '{id}'"
                ));
            }
        }
        Ok(())
    }
}

/// The builtin file's `weathering` block, so the struct's `Default` states no second copy of its
/// numbers.
fn builtin_weathering() -> WeatheringConfig {
    let mut root: serde_json::Value = serde_json::from_str(BUILTIN_LOGISTICS_CONFIG)
        .expect("builtin logistics config should parse");
    serde_json::from_value(root["weathering"].take())
        .expect("builtin logistics config carries a weathering block")
}

/// Root logistics configuration.
#[derive(Debug, Clone, Deserialize)]
#[serde(default)]
pub struct LogisticsConfig {
    /// **The forecast horizon**, in turns: `forecast = stock + net x this`.
    pub look_ahead_turns: u32,
    /// **The survival floor**: food that runs out within this many turns is *going hungry*.
    pub starving_turns: u32,
    /// The safety buffer, in turns of use, per good group.
    pub safety_turns: SafetyTurns,
    /// A material with no order has a goal of `use x this` (whole units, at least 1).
    pub default_goal_turns_material: u32,
    /// A kit's default goal is `hands + ceil(hands x this x bench_lead_turns)`.
    pub kit_wear_per_turn: f32,
    /// The bench lead a kit's default goal covers, in turns.
    pub bench_lead_turns: u32,
    /// How long a "Not now" on a chief's ask hides it.
    pub not_now_turns: u32,
    /// The tier of each purpose (smaller first): the craft suggestions' order and the asks' order.
    pub purpose_tiers: PurposeTiers,
    /// When a stock reads as running out. Required.
    #[serde(default = "StockWarning::unset")]
    pub stock_warning: StockWarning,
    /// **How goods left in the open wear out** (#1077). Required in the shipped file.
    #[serde(default = "builtin_weathering")]
    pub weathering: WeatheringConfig,
}

impl Default for LogisticsConfig {
    fn default() -> Self {
        Self {
            look_ahead_turns: 5,
            starving_turns: 2,
            safety_turns: SafetyTurns::default(),
            default_goal_turns_material: 5,
            kit_wear_per_turn: 0.05,
            bench_lead_turns: 5,
            not_now_turns: 20,
            purpose_tiers: PurposeTiers::default(),
            stock_warning: StockWarning::default(),
            weathering: builtin_weathering(),
        }
    }
}

impl LogisticsConfig {
    pub fn builtin() -> Arc<Self> {
        Arc::new(
            serde_json::from_str(BUILTIN_LOGISTICS_CONFIG)
                .expect("builtin logistics config should parse"),
        )
    }

    pub fn from_json_str(json: &str) -> Result<Self, serde_json::Error> {
        let config: Self = serde_json::from_str(json)?;
        Ok(config)
    }

    pub fn from_file(path: &Path) -> Result<Self, LogisticsConfigError> {
        let contents = fs::read_to_string(path).map_err(|source| LogisticsConfigError::Read {
            path: path.to_path_buf(),
            source,
        })?;
        let config = Self::from_json_str(&contents)?;
        config.validate()?;
        Ok(config)
    }

    /// Every lever must leave the pass able to move something: a zero look-ahead forecasts nothing,
    /// a negative buffer or wear would make a band short of less than it uses.
    pub fn validate(&self) -> Result<(), LogisticsConfigError> {
        if self.look_ahead_turns < 1 {
            return Err(LogisticsConfigError::Invalid(
                "look_ahead_turns must be >= 1: a forecast needs a horizon".to_string(),
            ));
        }
        if self.default_goal_turns_material < 1 {
            return Err(LogisticsConfigError::Invalid(
                "default_goal_turns_material must be >= 1: a goal is at least one unit".to_string(),
            ));
        }
        if self.not_now_turns < 1 {
            return Err(LogisticsConfigError::Invalid(
                "not_now_turns must be >= 1: a snooze that lasts no turn is no snooze".to_string(),
            ));
        }
        let safety = &self.safety_turns;
        for (name, value) in [
            ("safety_turns.food", safety.food),
            ("safety_turns.fodder", safety.fodder),
            ("safety_turns.material", safety.material),
            ("kit_wear_per_turn", self.kit_wear_per_turn),
        ] {
            if !value.is_finite() || value < 0.0 {
                return Err(LogisticsConfigError::Invalid(format!(
                    "{name} ({value}) must be finite and >= 0"
                )));
            }
        }
        let StockWarning {
            danger_turns,
            warn_turns,
            ring_turns,
        } = self.stock_warning;
        let turns = [danger_turns, warn_turns, ring_turns];
        if !turns.iter().all(|value| value.is_finite() && *value > 0.0)
            || !turns.windows(2).all(|pair| pair[0] < pair[1])
        {
            return Err(LogisticsConfigError::Invalid(format!(
                "stock_warning (danger_turns {danger_turns}, warn_turns {warn_turns}, ring_turns \
                 {ring_turns}) must be finite, > 0 and ascending"
            )));
        }
        Ok(())
    }
}

#[derive(Debug, Error)]
pub enum LogisticsConfigError {
    #[error("failed to read logistics config from {path:?}: {source}")]
    Read {
        path: PathBuf,
        #[source]
        source: io::Error,
    },
    #[error("failed to parse logistics config: {0}")]
    Parse(#[from] serde_json::Error),
    #[error("invalid logistics config: {0}")]
    Invalid(String),
}

impl ConfigLoadError for LogisticsConfigError {
    fn is_not_found(&self) -> bool {
        matches!(self, Self::Read { source, .. } if source.kind() == io::ErrorKind::NotFound)
    }
}

#[derive(Resource, Debug, Clone)]
pub struct LogisticsConfigHandle(pub Arc<LogisticsConfig>);

impl LogisticsConfigHandle {
    pub fn new(config: Arc<LogisticsConfig>) -> Self {
        Self(config)
    }

    pub fn get(&self) -> Arc<LogisticsConfig> {
        Arc::clone(&self.0)
    }

    pub fn replace(&mut self, config: Arc<LogisticsConfig>) {
        self.0 = config;
    }
}

impl Default for LogisticsConfigHandle {
    fn default() -> Self {
        Self(LogisticsConfig::builtin())
    }
}

#[derive(Resource, Debug, Clone, Default)]
pub struct LogisticsConfigMetadata {
    path: Option<PathBuf>,
}

impl LogisticsConfigMetadata {
    pub fn new(path: Option<PathBuf>) -> Self {
        Self { path }
    }

    pub fn path(&self) -> Option<&PathBuf> {
        self.path.as_ref()
    }
}

pub fn load_logistics_config_from_env() -> (Arc<LogisticsConfig>, LogisticsConfigMetadata) {
    let (config, source) = load_config_from_env(
        "LOGISTICS_CONFIG_PATH",
        "logistics_config",
        "src/data/logistics_config.json",
        LogisticsConfig::builtin,
        LogisticsConfig::from_file,
    );
    (config, LogisticsConfigMetadata::new(source))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builtin_config_parses_and_validates() {
        let config = LogisticsConfig::builtin();
        config.validate().expect("the shipped levers are valid");
        assert_eq!(config.look_ahead_turns, 5);
        assert_eq!(config.safety_turns.food, 2.0);
    }

    #[test]
    fn stock_warning_is_required_positive_and_ascending() {
        let refused = |danger_turns, warn_turns, ring_turns| {
            let config = LogisticsConfig {
                stock_warning: StockWarning {
                    danger_turns,
                    warn_turns,
                    ring_turns,
                },
                ..LogisticsConfig::default()
            };
            config.validate().is_err()
        };
        assert!(!refused(2.0, 6.0, 12.0));
        assert!(refused(0.0, 6.0, 12.0), "zero");
        assert!(refused(6.0, 6.0, 12.0), "not ascending");
        assert!(refused(2.0, 13.0, 12.0), "not ascending");
        assert!(refused(2.0, 6.0, f32::INFINITY), "not finite");
        assert!(refused(f32::NAN, 6.0, 12.0), "not a number");
        let without = LogisticsConfig::from_json_str("{}").expect("parses");
        assert!(without.validate().is_err(), "a file naming none is refused");
    }

    #[test]
    fn a_zero_look_ahead_is_refused() {
        let config = LogisticsConfig {
            look_ahead_turns: 0,
            ..LogisticsConfig::default()
        };
        assert!(config.validate().is_err());
    }
}
