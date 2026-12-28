//! Levers for military leaders, what a leader gives, headquarters and command range
//! (`data/command_config.json`; `.claude/rules/core_sim/leadership.md`, `battles.md`).
//!
//! Strict: every key required, unknown keys refused, and the shared boot seam
//! ([`crate::config_load`]) panics on a file that is there and wrong.

use std::{
    collections::{BTreeMap, BTreeSet},
    fs, io,
    path::{Path, PathBuf},
    sync::Arc,
};

use bevy::prelude::Resource;
use serde::Deserialize;
use thiserror::Error;

use crate::config_load::{load_config_from_env, ConfigLoadError};
use crate::leaders::Deeds;

pub const BUILTIN_COMMAND_CONFIG: &str = include_str!("data/command_config.json");

/// **One way word travels.** The best one a people knows is used.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CommandMedium {
    pub id: String,
    /// The word a player reads.
    pub word: String,
    /// Multiplies the command range.
    pub range_multiplier: f32,
    /// The knowledge a people needs to use it (a ladder lesson name); `null` = everyone has it.
    pub knowledge: Option<String>,
}

/// Slack before a figure is floored to whole hexes or units, so a product that lands a rounding
/// error under a whole number still counts it.
const WHOLE_SLACK: f64 = 1e-9;

/// **What a leader's statistics give**, and, per point of a statistic, what one gives.
#[derive(Debug, Clone, Copy, Default, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct StatisticGifts {
    /// Share added to a unit's attack while its group is on the attacking side.
    pub attacking: f64,
    /// Share added to its defence while its group defends.
    pub defending: f64,
    /// Share its break point is raised by.
    pub hold: f64,
    /// Hexes added to their own headquarters' command range.
    pub range_hexes: f64,
    /// Units added to what their own headquarters handles.
    pub units: f64,
}

impl StatisticGifts {
    /// `range_hexes` as whole hexes.
    pub fn whole_range_hexes(&self) -> u32 {
        (self.range_hexes + WHOLE_SLACK).floor().max(0.0) as u32
    }

    /// `units` as whole units.
    pub fn whole_units(&self) -> u32 {
        (self.units + WHOLE_SLACK).floor().max(0.0) as u32
    }

    fn figures(&self) -> [(&'static str, f64); 5] {
        [
            ("attacking", self.attacking),
            ("defending", self.defending),
            ("hold", self.hold),
            ("range_hexes", self.range_hexes),
            ("units", self.units),
        ]
    }
}

/// **One leader statistic**: what it is read from and what a point of it gives.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Statistic {
    pub name: String,
    pub description: String,
    /// The weight of each deed in the statistic's value.
    pub grows_from: Deeds,
    /// What each point of the value gives.
    pub gives: StatisticGifts,
}

impl Statistic {
    /// The statistic's value for somebody with these deeds.
    pub fn value(&self, deeds: &Deeds) -> f64 {
        deeds.weighted(&self.grows_from)
    }
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CommandConfig {
    /// Military points a unit (or a band's militia) banks from a battle it fought in: held and won.
    pub military_points_won: f64,
    /// Lost, but did not break.
    pub military_points_lost: f64,
    /// Broke.
    pub military_points_broke: f64,
    /// A unit leader's chance of dying in a turn's rounds is the share of the unit killed times this
    /// (1 = a soldier's own risk). A unit wiped out loses its leader whatever this says.
    pub leader_exposure: f32,
    /// What a unit whose leader died fights at, less, for the rest of that battle.
    pub shaken_penalty: f32,
    /// Help a point of a leader's experience gives.
    pub help_per_experience: f64,
    /// What a point of experience of another kind is worth against a military one.
    pub other_kind_share: f64,
    /// Multiplier on a leader's help when at home.
    pub home_bonus: f32,
    /// Share of a leader's help that reaches each level further down.
    pub level_share: f32,
    /// Headquarters people by unit level, level 1 first, besides the leader.
    pub headquarters_people: Vec<u32>,
    /// A headquarters leader's chance of dying when it is overrun.
    pub headquarters_leader_death: f32,
    /// Command range in hexes of word travel at level 1.
    pub range_first: f32,
    /// Growth of the range per level.
    pub range_growth: f32,
    /// Help fades evenly to nothing at this multiple of the range.
    pub range_fade_multiple: f32,
    /// What a step between two hexes of a kept built road costs word (an open hex costs 1).
    pub road_hex_cost: f32,
    /// An unguarded headquarters with an enemy in sight this near reads as exposed.
    pub exposed_tiles: u32,
    pub media: Vec<CommandMedium>,
    /// Units a headquarters handles before its leader's help thins, without statistics.
    pub headquarters_units: u32,
    /// What each unit past that many is worth of one within it.
    pub over_units_share: f32,
    /// The statistic value that reads as a full bar.
    pub statistic_full: f64,
    /// The leader statistics by id. A map, so an override can address one number of one.
    pub statistics: BTreeMap<String, Statistic>,
}

impl Default for CommandConfig {
    fn default() -> Self {
        Self::from_json_str(BUILTIN_COMMAND_CONFIG)
            .expect("builtin command config should parse and validate")
    }
}

impl CommandConfig {
    pub fn builtin() -> Arc<Self> {
        Arc::new(Self::default())
    }

    /// Parse **and validate**.
    pub fn from_json_str(json: &str) -> Result<Self, CommandConfigError> {
        let config: Self = serde_json::from_str(json)?;
        config.validate().map_err(CommandConfigError::Invalid)?;
        Ok(config)
    }

    pub fn from_file(path: &Path) -> Result<Self, CommandConfigError> {
        let contents = fs::read_to_string(path).map_err(|source| CommandConfigError::Read {
            path: path.to_path_buf(),
            source,
        })?;
        Self::from_json_str(&contents)
    }

    fn validate(&self) -> Result<(), String> {
        let at_least_zero = [
            ("military_points_won", self.military_points_won),
            ("military_points_lost", self.military_points_lost),
            ("military_points_broke", self.military_points_broke),
            ("leader_exposure", f64::from(self.leader_exposure)),
            ("help_per_experience", self.help_per_experience),
            ("other_kind_share", self.other_kind_share),
        ];
        for (name, value) in at_least_zero {
            if !(value.is_finite() && value >= 0.0) {
                return Err(format!(
                    "{name} must be finite and at least 0 (was {value})"
                ));
            }
        }
        for (name, value) in [
            ("shaken_penalty", self.shaken_penalty),
            ("level_share", self.level_share),
            ("headquarters_leader_death", self.headquarters_leader_death),
            ("road_hex_cost", self.road_hex_cost),
        ] {
            if !(0.0..=1.0).contains(&value) {
                return Err(format!("{name} must lie in [0, 1] (was {value})"));
            }
        }
        if self.road_hex_cost <= 0.0 {
            return Err("road_hex_cost must be above 0".to_string());
        }
        for (name, value) in [
            ("home_bonus", f64::from(self.home_bonus)),
            ("range_growth", f64::from(self.range_growth)),
            ("range_first", f64::from(self.range_first)),
            ("statistic_full", self.statistic_full),
        ] {
            if !(value.is_finite() && value > 0.0) {
                return Err(format!("{name} must be finite and above 0 (was {value})"));
            }
        }
        if !(self.range_fade_multiple.is_finite() && self.range_fade_multiple >= 1.0) {
            return Err("range_fade_multiple must be at least 1".to_string());
        }
        if self.headquarters_units < 1 {
            return Err("headquarters_units must be at least 1".to_string());
        }
        if !(self.over_units_share > 0.0 && self.over_units_share <= 1.0) {
            return Err(format!(
                "over_units_share must lie in (0, 1] (was {})",
                self.over_units_share
            ));
        }
        for (id, statistic) in &self.statistics {
            if id.trim().is_empty()
                || statistic.name.trim().is_empty()
                || statistic.description.trim().is_empty()
            {
                return Err(format!(
                    "statistic `{id}` needs an id, a name and a description"
                ));
            }
            let weights = &statistic.grows_from;
            let figures = [
                ("grows_from.attacked", weights.attacked),
                ("grows_from.defended", weights.defended),
                ("grows_from.commanded", weights.commanded),
            ];
            for (name, value) in figures.into_iter().chain(statistic.gives.figures()) {
                if !(value.is_finite() && value >= 0.0) {
                    return Err(format!(
                        "statistic `{id}`: {name} must be finite and at least 0 (was {value})"
                    ));
                }
            }
        }
        if self.headquarters_people.is_empty() {
            return Err("headquarters_people must list at least level 1".to_string());
        }
        if self.media.is_empty() {
            return Err("media must list at least one row".to_string());
        }
        if !self.media.iter().any(|medium| medium.knowledge.is_none()) {
            return Err("media must hold a row everyone has (knowledge null)".to_string());
        }
        let mut seen = BTreeSet::new();
        for medium in &self.media {
            if medium.id.trim().is_empty() || medium.word.trim().is_empty() {
                return Err("a medium needs an id and a word".to_string());
            }
            if !seen.insert(medium.id.as_str()) {
                return Err(format!("medium `{}` is listed twice", medium.id));
            }
            if !(medium.range_multiplier.is_finite() && medium.range_multiplier > 0.0) {
                return Err(format!("medium `{}` needs a multiplier above 0", medium.id));
            }
        }
        Ok(())
    }

    /// **What a leader with these deeds gets from the statistics**: each statistic's value times
    /// what a point of it gives, summed.
    pub fn gifts(&self, deeds: &Deeds) -> StatisticGifts {
        let mut out = StatisticGifts::default();
        for statistic in self.statistics.values() {
            let value = statistic.value(deeds);
            let gives = &statistic.gives;
            out.attacking += value * gives.attacking;
            out.defending += value * gives.defending;
            out.hold += value * gives.hold;
            out.range_hexes += value * gives.range_hexes;
            out.units += value * gives.units;
        }
        out
    }

    /// The share of a full bar a statistic's `value` reads as.
    pub fn statistic_fill(&self, value: f64) -> f32 {
        (value / self.statistic_full).min(1.0) as f32
    }

    /// The headquarters people of a unit of `level` (0 for a Squad; a level past the list reads the
    /// last entry).
    pub fn headquarters_people_at(&self, level: u8) -> u32 {
        let Some(index) = usize::from(level).checked_sub(1) else {
            return 0;
        };
        let last = self.headquarters_people.len() - 1;
        self.headquarters_people[index.min(last)]
    }
}

#[derive(Debug, Error)]
pub enum CommandConfigError {
    #[error("failed to read command config from {path:?}: {source}")]
    Read {
        path: PathBuf,
        #[source]
        source: io::Error,
    },
    #[error("failed to parse command config: {0}")]
    Parse(#[from] serde_json::Error),
    #[error("invalid command config: {0}")]
    Invalid(String),
}

impl ConfigLoadError for CommandConfigError {
    fn is_not_found(&self) -> bool {
        match self {
            Self::Read { source, .. } => source.kind() == io::ErrorKind::NotFound,
            Self::Parse(_) | Self::Invalid(_) => false,
        }
    }
}

/// Handle for accessing the command configuration.
#[derive(Resource, Debug, Clone)]
pub struct CommandConfigHandle(pub Arc<CommandConfig>);

impl CommandConfigHandle {
    pub fn new(config: Arc<CommandConfig>) -> Self {
        Self(config)
    }

    pub fn get(&self) -> Arc<CommandConfig> {
        Arc::clone(&self.0)
    }
}

impl Default for CommandConfigHandle {
    fn default() -> Self {
        Self(CommandConfig::builtin())
    }
}

/// Metadata about the command configuration source.
#[derive(Resource, Debug, Clone, Default)]
pub struct CommandConfigMetadata {
    path: Option<PathBuf>,
}

impl CommandConfigMetadata {
    pub fn new(path: Option<PathBuf>) -> Self {
        Self { path }
    }

    pub fn path(&self) -> Option<&PathBuf> {
        self.path.as_ref()
    }
}

/// Load from the environment (`COMMAND_CONFIG_PATH`) or the default data path.
pub fn load_command_config_from_env() -> (Arc<CommandConfig>, CommandConfigMetadata) {
    let (config, source) = load_config_from_env(
        "COMMAND_CONFIG_PATH",
        "command_config",
        "src/data/command_config.json",
        CommandConfig::builtin,
        CommandConfig::from_file,
    );
    (config, CommandConfigMetadata::new(source))
}
